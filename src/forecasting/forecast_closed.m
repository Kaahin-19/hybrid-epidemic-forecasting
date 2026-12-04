function [ensemble_paths, fit_info] = forecast_closed(model_type, params, Rt_past, U_past, sirs_state, num_exo, num_draws, horizon, exo_mode, base_stepper, resample_seed, epidemic_base_seed, vary_epidemic_seed, sirs_batch_size)

%FORECAST_CLOSED Bootstrap forecast ensemble for models with exogenous inputs (num_exo > 0).
%
%   Syntax:
%       [ensemble_paths, fit_info] = forecast_closed(model_type, params,
%           Rt_past, U_past, sirs_state, num_exo, num_draws, horizon, exo_mode,
%           base_stepper, resample_seed, epidemic_base_seed, vary_epidemic_seed)
%       [ensemble_paths, fit_info] = forecast_closed(..., vary_epidemic_seed,
%           sirs_batch_size)
%
%   Description:
%       Fits an ARX or state-space model with exogenous inputs to log(Rt_past),
%       computes one-step prediction residuals using estimated initial
%       conditions, maps the observed history to the forecast-origin state,
%       resamples centred residuals as innovations under resample_seed, and
%       propagates closed-loop bootstrap paths on the Rt scale. The last observed
%       Rt drives the first SIRS step; each forecast Rt drives the following step.
%       For state-space models, each advanced SIRS state supplies the exogenous
%       covariate for the matching future output and state transition.
%       The susceptible-domain threshold is enforced both on entry to sirs_step
%       (before beta is computed) and after each advance to guard the returned
%       state. Fails fast if the series is constant, the history is too short,
%       any bootstrap draw produces a non-finite or non-positive Rt, or the
%       forecasted SIRS state crosses the susceptible-domain threshold. Fit
%       diagnostics are returned without affecting the forecast.
%
%       By default every draw is propagated individually. With a positive
%       sirs_batch_size, ARX draws are propagated together: the first SIRS
%       advance, which is identical for all draws under the deterministic
%       solver, is computed once, and the later advances are integrated in
%       batches of independent epidemic realisations. An origin at which the
%       batched propagation violates any forecast or susceptible-domain
%       condition is propagated again draw by draw, and only that individual
%       propagation determines whether and why the forecast fails.
%
%   Inputs:
%       model_type         - "ARX", "N4SID", or "SSEST".
%       params             - [na, nb, nk] for ARX; [n] for state-space.
%       Rt_past            - T×1 historical Rt values.
%       U_past             - T×num_exo historical exogenous covariate matrix.
%       sirs_state         - [S, I, R] epidemic state at the forecast origin.
%       num_exo            - Number of exogenous inputs (> 0).
%       num_draws          - Number of Monte Carlo draws.
%       horizon            - Forecast horizon in steps.
%       exo_mode           - "S", "I", or "Both" (controls covariate extraction).
%       base_stepper       - Prebuilt SIRS stepper from sirs_init, reused across all
%                            draws and windows (the caller builds it once, e.g. once
%                            per parallel worker). Its model_params supplies pop_size
%                            and min_susceptible for closed-loop propagation.
%       resample_seed      - Integer seed for the residual resample RNG.
%       epidemic_base_seed - Integer base seed for per-draw SIRS epidemic seeds.
%       vary_epidemic_seed - Logical; if true, each draw receives a distinct seed.
%       sirs_batch_size    - Optional number of ARX draws per batched SIRS
%                            integration; requires the deterministic uds
%                            solver. 0 (default) propagates every draw
%                            individually. Not used by state-space models.
%
%   Outputs:
%       ensemble_paths - horizon×num_draws matrix of finite Rt bootstrap draws.
%       fit_info       - Struct with fields:
%           AICc                    - Corrected AIC of the fitted model.
%           spectral_radius         - Largest pole modulus of the fitted model
%                                     (>= 1 means an unstable model).
%           termination             - SSEST stopping reason; "non-iterative"
%                                     for ARX and N4SID.
%           iteration_limit_reached - True when SSEST stopped at its
%                                     iteration limit.
%
%   See also PARTA_02_SELECT_HYPERPARAMETERS, PARTA_03_RUN_FORECASTS,
%            PARTB_02_RUN_FORECASTS, PARTC_02_SELECT_LOCAL_ORDERS,
%            PARTC_03_RUN_FORECASTS, FORECAST_OPEN, SIRS_STEP,
%            SIRS_STEP_BATCH.
%
% A. M. Kaahin 2026-06-15
% Modified: 2026-12-04

%% 1. Forecast Setup
if nargin < 14
    sirs_batch_size = 0;
end

y = log(Rt_past);
Rt_origin_driver = Rt_past(end);

%% 2. Model-Specific Forecast
switch model_type
    case "ARX"
        [ensemble_paths, fit_info] = local_arx(y, U_past, params, num_exo, num_draws, horizon, exo_mode, base_stepper, sirs_state, Rt_origin_driver, resample_seed, epidemic_base_seed, vary_epidemic_seed, sirs_batch_size);
    case {"N4SID", "SSEST"}
        [ensemble_paths, fit_info] = local_ss_closed(model_type, y, U_past, params(1), num_exo, num_draws, horizon, exo_mode, base_stepper, sirs_state, Rt_origin_driver, resample_seed, epidemic_base_seed, vary_epidemic_seed);
    otherwise
        error('FORECAST_CLOSED:UnknownModel', 'Unsupported model type: %s', model_type);
end
end

%% 3. Local Functions

function [ensemble, fit_info] = local_arx(y, U_past, params, num_exo, num_draws, ...
    horizon, exo_mode, base_stepper, sirs_state, Rt_origin_driver, ...
    resample_seed, epidemic_base_seed, vary_epidemic_seed, sirs_batch_size)
%LOCAL_ARX Closed-loop ARX bootstrap ensemble on the log scale.
na = params(1);
nb = params(2);
nk = params(3);
T  = numel(y);

if std(y) < 1e-8
    error('FORECAST_CLOSED:ConstantSeries', 'log(Rt_past) is effectively constant (std < 1e-8); cannot fit ARX model.');
end

max_lag = max(na, nk + nb - 1);
if T - max_lag < 2
    error('FORECAST_CLOSED:InsufficientHistory', 'ARX history too short: T - max_lag = %d < 2.', T - max_lag);
end

nb_vec = repmat(nb, 1, num_exo);
nk_vec = repmat(nk, 1, num_exo);
sys      = arx(iddata(y, U_past, 1), [na, nb_vec, nk_vec]);
fit_info = struct('AICc', sys.Report.Fit.AICc, 'spectral_radius', max(abs(roots(sys.A))), 'termination', "non-iterative", 'iteration_limit_reached', false);
a_vals   = sys.A(2:end);
b_vals = local_extract_b(sys.B, nb, nk, num_exo);

residuals = local_arx_residuals(a_vals, b_vals, na, nb, nk, max_lag, y, U_past);
residuals = residuals(isfinite(residuals));

if numel(residuals) < 2
    error('FORECAST_CLOSED:InsufficientResiduals', 'Fewer than two finite ARX residuals available.');
end

innovations     = local_resample(residuals, horizon, num_draws, resample_seed);
pop_size        = base_stepper.model_params.pop_size;
min_susceptible = base_stepper.model_params.min_susceptible;

if sirs_batch_size > 0
    [ensemble, completed] = local_arx_batched(a_vals, b_vals, na, nb, nk, max_lag, y, U_past, innovations, exo_mode, base_stepper, sirs_state, Rt_origin_driver, sirs_batch_size);
    if completed
        return;
    end
end

rolling_y = [y;      zeros(horizon, 1)];
rolling_U = [U_past; zeros(horizon, num_exo)];

ensemble = zeros(horizon, num_draws);
for d = 1:num_draws
    draw_seed          = local_draw_seed(epidemic_base_seed, d, horizon, vary_epidemic_seed);
    stepper            = base_stepper;
    stepper.seed       = draw_seed;
    stepper.call_count = 0;
    state              = sirs_state;
    Rt_driver          = Rt_origin_driver;
    roll_y             = rolling_y;
    roll_U             = rolling_U;
    for h = 1:horizon
        y_hat   = local_arx_step(a_vals, b_vals, na, nb, nk, ...
            roll_y(1:T+h-1), roll_U(1:T+h-1, :));
        y_next  = y_hat + innovations(h, d);
        Rt_next = exp(y_next);
        if ~isfinite(Rt_next) || Rt_next <= 0
            error('FORECAST_CLOSED:InvalidForecastDraw', 'Bootstrap draw %d produced a non-finite or non-positive Rt at lead %d.', d, h);
        end
        [state, stepper] = sirs_step(stepper, state, Rt_driver);
        if state(1) <= min_susceptible
            error('EPIDEMIC:SusceptibleBelowThreshold', 'Forecasted SIRS state of draw %d crossed the susceptible-domain threshold at lead %d.', d, h);
        end
        ensemble(h, d)   = Rt_next;
        roll_y(T + h)    = y_next;
        roll_U(T + h, :) = local_exo_row(state, exo_mode, pop_size);
        Rt_driver        = Rt_next;
    end
end
end

function residuals = local_arx_residuals(a_vals, b_vals, na, nb, nk, max_lag, y, U_past)
%LOCAL_ARX_RESIDUALS One-step ARX residuals at every time with a complete lag history.
T     = numel(y);
y_hat = zeros(T - max_lag, 1);
for lag = 1:na
    y_hat = y_hat - a_vals(lag) * y(max_lag + 1 - lag : T - lag);
end
for j = 1:numel(b_vals)
    for k = 1:nb
        input_lag = nk + k - 1;
        y_hat = y_hat + b_vals{j}(k) * U_past(max_lag + 1 - input_lag : T - input_lag, j);
    end
end
residuals = y(max_lag + 1 : T) - y_hat;
end

function [ensemble, completed] = local_arx_batched(a_vals, b_vals, na, nb, nk, max_lag, y, U_past, ...
    innovations, exo_mode, base_stepper, sirs_state, Rt_origin_driver, sirs_batch_size)
%LOCAL_ARX_BATCHED Propagate all ARX draws lead by lead; not completed when any draw violates a forecast condition.
[horizon, num_draws] = size(innovations);
num_exo         = size(U_past, 2);
pop_size        = base_stepper.model_params.pop_size;
min_susceptible = base_stepper.model_params.min_susceptible;

% Histories hold the last max_lag observations and the forecast leads of
% every draw; row max_lag + h corresponds to lead h.
history_y = [repmat(y(end - max_lag + 1 : end), 1, num_draws); zeros(horizon, num_draws)];
history_U = [repmat(permute(U_past(end - max_lag + 1 : end, :), [1, 3, 2]), 1, num_draws); zeros(horizon, num_draws, num_exo)];

ensemble  = zeros(horizon, num_draws);
completed = false;
for h = 1:horizon
    row   = max_lag + h;
    y_hat = zeros(1, num_draws);
    for lag = 1:na
        y_hat = y_hat - a_vals(lag) * history_y(row - lag, :);
    end
    for j = 1:num_exo
        for k = 1:nb
            y_hat = y_hat + b_vals{j}(k) * history_U(row - (nk + k - 1), :, j);
        end
    end
    y_next  = y_hat + innovations(h, :);
    Rt_next = exp(y_next);
    if any(~isfinite(Rt_next) | Rt_next <= 0)
        return;
    end

    if h == 1
        states = repmat(sirs_step(base_stepper, sirs_state, Rt_origin_driver), 1, num_draws);
    else
        for first = 1:sirs_batch_size:num_draws
            batch = first:min(first + sirs_batch_size - 1, num_draws);
            [states(:, batch), batch_completed] = sirs_step_batch(base_stepper, states(:, batch), Rt_driver(batch));
            if ~batch_completed
                return;
            end
        end
    end
    if any(states(1, :) <= min_susceptible)
        return;
    end

    ensemble(h, :)    = Rt_next;
    history_y(row, :) = y_next;
    switch exo_mode
        case "S";    history_U(row, :, 1) = states(1, :) / pop_size;
        case "I";    history_U(row, :, 1) = states(2, :) / pop_size;
        case "Both"; history_U(row, :, :) = permute(states(1:2, :) / pop_size, [3, 2, 1]);
    end
    Rt_driver = Rt_next;
end
completed = true;
end

function [ensemble, fit_info] = local_ss_closed(model_type, y, U_past, n, ~, ...
    num_draws, horizon, exo_mode, base_stepper, sirs_state, Rt_origin_driver, ...
    resample_seed, epidemic_base_seed, vary_epidemic_seed)
%LOCAL_SS_CLOSED Closed-loop state-space bootstrap ensemble on the log scale.
if std(y) < 1e-8
    error('FORECAST_CLOSED:ConstantSeries', 'log(Rt_past) is effectively constant (std < 1e-8); cannot fit state-space model.');
end

data = iddata(y, U_past, 1);
switch model_type
    case "N4SID"
        sys = n4sid(data, n, n4sidOptions('Display', 'off'));
    case "SSEST"
        sys = ssest(data, n, 'Ts', data.Ts, ssestOptions('Display', 'off'));
end
[A, B, C, D, K_gain] = idssdata(sys);
fit_info = local_ss_fit_info(model_type, sys, A);

prediction_options = peOptions('InitialCondition', 'e');
prediction_errors  = pe(sys, data, 1, prediction_options);
residuals           = prediction_errors.OutputData;
x_origin            = data2state(sys, data);
residuals           = residuals(isfinite(residuals));

if numel(residuals) < 2
    error('FORECAST_CLOSED:InsufficientResiduals', 'Fewer than two finite state-space residuals available.');
end

innovations     = local_resample(residuals, horizon, num_draws, resample_seed);
pop_size        = base_stepper.model_params.pop_size;
min_susceptible = base_stepper.model_params.min_susceptible;

ensemble = zeros(horizon, num_draws);
for d = 1:num_draws
    draw_seed          = local_draw_seed(epidemic_base_seed, d, horizon, vary_epidemic_seed);
    stepper            = base_stepper;
    stepper.seed       = draw_seed;
    stepper.call_count = 0;
    x                  = x_origin;
    state              = sirs_state;
    Rt_driver          = Rt_origin_driver;
    for h = 1:horizon
        [state, stepper] = sirs_step(stepper, state, Rt_driver);
        if state(1) <= min_susceptible
            error('EPIDEMIC:SusceptibleBelowThreshold', 'Forecasted SIRS state of draw %d crossed the susceptible-domain threshold at lead %d.', d, h);
        end
        u_current = local_exo_col(state, exo_mode, pop_size);
        y_hat   = C * x + D * u_current;
        y_next  = y_hat + innovations(h, d);
        Rt_next = exp(y_next);
        if ~isfinite(Rt_next) || Rt_next <= 0
            error('FORECAST_CLOSED:InvalidForecastDraw', 'Bootstrap draw %d produced a non-finite or non-positive Rt at lead %d.', d, h);
        end
        x              = A * x + B * u_current + K_gain * innovations(h, d);
        ensemble(h, d) = Rt_next;
        Rt_driver      = Rt_next;
    end
end
end

function fit_info = local_ss_fit_info(model_type, sys, A)
%LOCAL_SS_FIT_INFO AICc, stability, and search-termination diagnostics of a state-space fit.
if model_type == "SSEST"
    termination             = string(sys.Report.Termination.WhyStop);
    iteration_limit_reached = sys.Report.Termination.Iterations >= sys.Report.OptionsUsed.SearchOptions.MaxIterations;
else
    termination             = "non-iterative";
    iteration_limit_reached = false;
end
fit_info = struct('AICc', sys.Report.Fit.AICc, 'spectral_radius', max(abs(eig(A))), 'termination', termination, 'iteration_limit_reached', iteration_limit_reached);
end

function b_vals = local_extract_b(B_property, nb, nk, num_exo)
%LOCAL_EXTRACT_B Extract active B coefficients from the ARX system polynomial.
b_vals = cell(1, num_exo);
if iscell(B_property)
    for j = 1:num_exo
        b_vals{j} = B_property{j}(nk + 1 : nk + nb);
    end
elseif num_exo == 1
    b_vals{1} = B_property(nk + 1 : nk + nb);
else
    for j = 1:num_exo
        b_vals{j} = B_property(j, nk + 1 : nk + nb);
    end
end
end

function y_hat = local_arx_step(a_vals, b_vals, na, nb, nk, log_hist, U_hist)
%LOCAL_ARX_STEP One-step ARX prediction from rolling log and exogenous history.
T     = numel(log_hist);
y_hat = 0;
for lag = 1:na
    y_hat = y_hat - a_vals(lag) * log_hist(T + 1 - lag);
end
for j = 1:numel(b_vals)
    for k = 1:nb
        input_lag = nk + k - 1;
        y_hat = y_hat + b_vals{j}(k) * U_hist(T + 1 - input_lag, j);
    end
end
end

function u = local_exo_row(state, exo_mode, pop_size)
%LOCAL_EXO_ROW Row-vector exogenous covariate from epidemic state.
switch exo_mode
    case "S";    u = state(1) / pop_size;
    case "I";    u = state(2) / pop_size;
    case "Both"; u = [state(1), state(2)] / pop_size;
end
end

function u = local_exo_col(state, exo_mode, pop_size)
%LOCAL_EXO_COL Column-vector exogenous covariate from epidemic state.
switch exo_mode
    case "S";    u = state(1) / pop_size;
    case "I";    u = state(2) / pop_size;
    case "Both"; u = [state(1); state(2)] / pop_size;
end
end

function seed = local_draw_seed(base, draw_index, horizon, vary)
%LOCAL_DRAW_SEED Per-draw epidemic seed derived from the base seed.
seed = base;
if vary
    seed = base + (draw_index - 1) * (horizon + 1);
end
end

function innovations = local_resample(residuals, horizon, num_draws, resample_seed)
%LOCAL_RESAMPLE Centred residual resample with isolated RNG state.
centered     = residuals - mean(residuals);
caller_state = rng;
cleanup      = onCleanup(@() rng(caller_state));
rng(resample_seed, 'twister');
idx         = randi(numel(centered), horizon, num_draws);
innovations = centered(idx);
clear cleanup;
end
