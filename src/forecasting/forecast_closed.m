function [ensemble_paths, fit_info] = forecast_closed(model_type, params, Rt_past, U_past, sirs_state, num_exo, num_draws, horizon, exo_mode, base_stepper, resample_seed, epidemic_base_seed, vary_epidemic_seed)

%FORECAST_CLOSED Bootstrap forecast ensemble for models with exogenous inputs (num_exo > 0).
%
%   Syntax:
%       [ensemble_paths, fit_info] = forecast_closed(model_type, params,
%           Rt_past, U_past, sirs_state, num_exo, num_draws, horizon, exo_mode,
%           base_stepper, resample_seed, epidemic_base_seed, vary_epidemic_seed)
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
%       ARX draws are propagated together, lead by lead. The first SIRS
%       advance is identical for all draws under the deterministic solver and
%       is computed once; every later advance integrates the complete
%       ensemble in one SIRS_STEP call. When any draw violates a forecast or
%       susceptible-domain condition, the draws are propagated one at a time
%       in draw order, so that the first failing draw determines the reported
%       failure and no draw is affected by the integration of another.
%       State-space draws are propagated individually.
%
%   Inputs:
%       model_type         - "ARX", "N4SID", or "SSEST".
%       params             - [na, nb, nk] for ARX; [n] for state-space.
%       Rt_past            - T×1 historical Rt values.
%       U_past             - T×num_exo historical exogenous covariate matrix.
%       sirs_state         - 3×1 [S; I; R] epidemic state at the forecast origin.
%       num_exo            - Number of exogenous inputs (> 0).
%       num_draws          - Number of Monte Carlo draws.
%       horizon            - Forecast horizon in steps.
%       exo_mode           - "S", "I", or "Both" (controls covariate extraction).
%       base_stepper       - Prebuilt SIRS stepper from sirs_init, reused across all
%                            draws and windows (the caller builds it once, e.g. once
%                            per parallel worker). Its model_params supplies pop_size
%                            and min_susceptible for closed-loop propagation.
%                            ARX models require the deterministic uds solver.
%       resample_seed      - Integer seed for the residual resample RNG.
%       epidemic_base_seed - Integer base seed for the per-draw SIRS epidemic seeds
%                            of state-space models; not used by ARX models.
%       vary_epidemic_seed - Logical; if true, each state-space draw receives a
%                            distinct epidemic seed.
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
%            PARTC_03_RUN_FORECASTS, FORECAST_OPEN, SIRS_STEP.
%
% A. M. Kaahin 2026-06-15
% Modified: 2026-12-04

%% 1. Forecast Setup
y = log(Rt_past);
Rt_origin_driver = Rt_past(end);

%% 2. Model-Specific Forecast
switch model_type
    case "ARX"
        [ensemble_paths, fit_info] = local_arx(y, U_past, params, num_exo, num_draws, horizon, exo_mode, base_stepper, sirs_state, Rt_origin_driver, resample_seed);
    case {"N4SID", "SSEST"}
        [ensemble_paths, fit_info] = local_ss_closed(model_type, y, U_past, params(1), num_exo, num_draws, horizon, exo_mode, base_stepper, sirs_state, Rt_origin_driver, resample_seed, epidemic_base_seed, vary_epidemic_seed);
    otherwise
        error('FORECAST_CLOSED:UnknownModel', 'Unsupported model type: %s', model_type);
end
end

%% 3. Local Functions

function [ensemble, fit_info] = local_arx(y, U_past, params, num_exo, num_draws, ...
    horizon, exo_mode, base_stepper, sirs_state, Rt_origin_driver, resample_seed)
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

innovations = local_resample(residuals, horizon, num_draws, resample_seed);

try
    ensemble = local_propagate_arx(a_vals, b_vals, nk, max_lag, y, U_past, innovations, 1:num_draws, exo_mode, base_stepper, sirs_state, Rt_origin_driver);
catch ME
    propagation_failures = ["FORECAST_CLOSED:InvalidForecastDraw", "EPIDEMIC:SusceptibleBelowThreshold", "EPIDEMIC:InvalidBeta", "EPIDEMIC:InvalidState"];
    if ~any(ME.identifier == propagation_failures)
        rethrow(ME);
    end

    ensemble = zeros(horizon, num_draws);
    for d = 1:num_draws
        ensemble(:, d) = local_propagate_arx(a_vals, b_vals, nk, max_lag, y, U_past, innovations(:, d), d, exo_mode, base_stepper, sirs_state, Rt_origin_driver);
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

function ensemble = local_propagate_arx(a_vals, b_vals, nk, max_lag, y, U_past, ...
    innovations, draw_indices, exo_mode, base_stepper, sirs_state, Rt_origin_driver)
%LOCAL_PROPAGATE_ARX Propagate the closed-loop ARX paths of the given draws together, lead by lead.
[horizon, num_paths] = size(innovations);
na              = numel(a_vals);
nb              = numel(b_vals{1});
num_exo         = size(U_past, 2);
pop_size        = base_stepper.model_params.pop_size;
min_susceptible = base_stepper.model_params.min_susceptible;

history_y = [repmat(y(end - max_lag + 1 : end), 1, num_paths); zeros(horizon, num_paths)];
history_U = [repmat(permute(U_past(end - max_lag + 1 : end, :), [1, 3, 2]), 1, num_paths); zeros(horizon, num_paths, num_exo)];

ensemble = zeros(horizon, num_paths);
for h = 1:horizon
    row   = max_lag + h;
    y_hat = zeros(1, num_paths);
    for lag = 1:na
        y_hat = y_hat - a_vals(lag) * history_y(row - lag, :);
    end
    for j = 1:num_exo
        for k = 1:nb
            input_lag = nk + k - 1;
            y_hat = y_hat + b_vals{j}(k) * history_U(row - input_lag, :, j);
        end
    end
    y_next  = y_hat + innovations(h, :);
    Rt_next = exp(y_next);

    invalid_path = find(~isfinite(Rt_next) | Rt_next <= 0, 1);
    if ~isempty(invalid_path)
        error('FORECAST_CLOSED:InvalidForecastDraw', 'Bootstrap draw %d produced a non-finite or non-positive Rt at lead %d.', draw_indices(invalid_path), h);
    end

    if h == 1
        states = repmat(sirs_step(base_stepper, sirs_state, Rt_origin_driver), 1, num_paths);
    else
        states = sirs_step(base_stepper, states, Rt_driver);
    end

    crossed_path = find(states(1, :) <= min_susceptible, 1);
    if ~isempty(crossed_path)
        error('EPIDEMIC:SusceptibleBelowThreshold', 'Forecasted SIRS state of draw %d crossed the susceptible-domain threshold at lead %d.', draw_indices(crossed_path), h);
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
