%PARTC_03_RUN_FORECASTS Generate the Part C empirical forecasts.
%
%   Description:
%       Reconstructs the complete SIRS history and forecasts daily reported
%       incidence at weekly origins with expanding estimation windows. Methods
%       that need no empirical calibration start at the first eligible origin,
%       and models of empirically selected order after the calibration period.
%       Models of fixed order are refitted at each origin, and all mechanistic
%       methods share the same SIRS projection. Unavailable or failed forecasts
%       are recorded per method without substitution.
%
%   Workflow:
%       1. Load the Part C configuration.
%       2. Load the prepared data and the model orders.
%       3. Reconstruct the complete SIRS history.
%       4. Generate the scheduled forecasts of every method.
%       5. Assemble the evaluation targets.
%       6. Save the forecast artifact.
%
%   See also PARTC_CONFIG, PARTC_01_PREPARE_DATA,
%            PARTC_02_SELECT_LOCAL_ORDERS, FORECAST_OPEN, FORECAST_CLOSED,
%            ESTIMATE_SIRS_HISTORY_FROM_INCIDENCE, SIRS_INIT, SIRS_STEP.
%
% A. M. Kaahin 2026-08-06
% Modified: 2026-12-29

%% 1. Initialization
clear; close all; clc;

fprintf('=== Part C Forecast Generation ===\n');

run_timer = tic;
cfg = partC_config();

%% 2. Prepared Data and Model Orders
prepared = load(cfg.output.prepared_artifact_path, 'dates', 'incidence_reported', 'initial_state', 'created');
orders = local_load_orders(cfg.selection.families);

%% 3. Historical Reconstruction
in_history = prepared.dates >= cfg.reconstruction.initial_state_date;
incidence_scaled = prepared.incidence_reported(in_history) / (cfg.observation.reference_population * cfg.observation.reporting_fraction) * cfg.sirs.pop_size;

stepper = sirs_init(cfg.sirs, struct('solver', 'uds', 'seed', cfg.forecast.base_seed), true);

history = estimate_sirs_history_from_incidence([NaN; incidence_scaled(2:end)], prepared.initial_state, stepper, cfg.reconstruction.inversion);
history.dates = prepared.dates(in_history);
history.incidence_scaled = incidence_scaled;

fprintf('Reconstructed %s to %s: %d of %d transitions completed, %d valid Rt estimates\n', string(history.dates(1)), string(history.dates(end)), nnz(history.state_valid_mask) - 1, numel(history.dates) - 1, nnz(history.rt_valid_mask));

if ~isnan(history.failure_idx)
    fprintf('Reconstruction stopped on %s: %s\n', string(history.dates(history.failure_idx)), history.failure_message);
end

%% 4. Forecast Generation
windows = local_build_windows(prepared, history, cfg);
[methods, equivalent_methods] = local_distinct_methods(cfg.evaluation.methods, orders);
forecasts = local_initialise_forecasts(methods, orders, cfg);

fprintf('Forecast origins: %s to %s (%d)\n', string(windows(1).origin_date), string(windows(end).origin_date), numel(windows));

for equivalence = equivalent_methods.'
    fprintf('%s has the same order as %s and is not forecast separately\n', equivalence);
end

for m = 1:numel(forecasts)
    method_timer = tic;

    for w = find(forecasts(m).scheduled).'
        if forecasts(m).forecast_type == "direct"
            forecasts(m) = local_forecast_incidence(forecasts(m), w, windows(w), cfg);
        else
            forecasts(m) = local_forecast_reproduction_number(forecasts(m), w, windows(w), stepper, cfg);
            forecasts(m) = local_project_incidence(forecasts(m), w, windows(w), stepper, cfg);
        end
    end

    fprintf('%s [%s]: %d scheduled origins, %d Rt forecasts, %d incidence forecasts (%.1f s)\n', forecasts(m).method_id, num2str(forecasts(m).configuration), nnz(forecasts(m).scheduled), nnz(forecasts(m).rt_status == "ok"), nnz(forecasts(m).incidence_status == "ok"), toc(method_timer));
end

%% 5. Evaluation Targets
origin_dates = [windows.origin_date].';
driver_dates = origin_dates.' + days((0:cfg.forecast.horizon - 1).');
target_dates = origin_dates.' + days((1:cfg.forecast.horizon).');

[~, driver_index] = ismember(driver_dates, history.dates);
[~, target_index] = ismember(target_dates, prepared.dates);

targets = struct();
targets.Rt = history.Rt(driver_index);
targets.rt_valid_mask = history.rt_valid_mask(driver_index);
targets.incidence_reported = prepared.incidence_reported(target_index);

%% 6. Output Artifact
artifact = struct();
artifact.method_ids = [forecasts.method_id].';
artifact.origin_dates = origin_dates;
artifact.seeds = [windows.seed].';
artifact.driver_dates = driver_dates;
artifact.target_dates = target_dates;
artifact.wis_alphas = cfg.forecast.wis_alphas;
artifact.forecasts = forecasts;
artifact.targets = targets;
artifact.history = history;
artifact.orders = orders;
artifact.equivalent_methods = equivalent_methods;
artifact.prepared_created = prepared.created;
artifact.snapshot = cfg.snapshot.forecasting;
artifact.created = string(datetime('now', 'Format', 'yyyy-MM-dd HH:mm:ss'));
artifact.runtime_seconds = toc(run_timer);

save(cfg.output.forecast_artifact_path, '-struct', 'artifact');

fprintf('Forecast artifact saved to: %s (%.1f s)\n', cfg.output.forecast_artifact_path, artifact.runtime_seconds);
fprintf('=== Part C Forecast Generation Complete ===\n\n');

%% 7. Local Functions
function orders = local_load_orders(families)
%LOCAL_LOAD_ORDERS Transferred Part A order and empirically selected order of every model family.
orders = repmat(struct('family_id', "", 'selected', [], 'selected_created', "", 'transferred', [], 'transferred_artifact', "", 'transferred_selection_id', "", 'identical', false), numel(families), 1);

for f = 1:numel(families)
    selection = load(families(f).selection_artifact_path, 'selected_configuration', 'created');
    orders(f).family_id = families(f).family_id;
    orders(f).selected = selection.selected_configuration;
    orders(f).selected_created = selection.created;

    if families(f).transferred_artifact_path ~= ""
        transfer = load(families(f).transferred_artifact_path, 'selected_configuration', 'selection_id');
        [~, name, extension] = fileparts(families(f).transferred_artifact_path);
        orders(f).transferred = transfer.selected_configuration;
        orders(f).transferred_artifact = name + extension;
        orders(f).transferred_selection_id = transfer.selection_id;
        orders(f).identical = isequal(orders(f).transferred, orders(f).selected);
    end
end
end

function [methods, equivalent_methods] = local_distinct_methods(methods, orders)
%LOCAL_DISTINCT_METHODS Omit methods whose empirically selected order equals the transferred order of the family.
equivalent_methods = strings(0, 2);

for order = orders([orders.identical]).'
    in_family = [methods.family_id] == order.family_id;
    omitted = in_family & [methods.order_source] == "selected";
    equivalent_methods(end + 1, :) = [methods(omitted).method_id, methods(in_family & ~omitted).method_id];
    methods(omitted) = [];
end
end

function windows = local_build_windows(prepared, history, cfg)
%LOCAL_BUILD_WINDOWS Reported incidence, SIRS states, and Rt estimates available at every forecast origin.
origin_dates = cfg.forecast.origin_dates;
states = [history.S, history.I, history.R_removed].';

template = struct('origin_date', NaT, 'seed', NaN, 'incidence_dates', [], 'incidence_reported', [], 'driver_dates', [], 'Rt', [], 'rt_valid', [], 'states', [], 'origin_state_valid', false);
windows = repmat(template, numel(origin_dates), 1);

for w = 1:numel(origin_dates)
    iY = find(prepared.dates == origin_dates(w));
    iT = find(history.dates == origin_dates(w));

    windows(w).origin_date = origin_dates(w);
    windows(w).seed = cfg.forecast.base_seed + 1 + days(origin_dates(w) - cfg.forecast.seed_reference_date);
    windows(w).incidence_dates = prepared.dates(1:iY);
    windows(w).incidence_reported = prepared.incidence_reported(1:iY);
    windows(w).driver_dates = history.dates(1:iT - 1);
    windows(w).Rt = history.Rt(1:iT - 1);
    windows(w).rt_valid = history.rt_valid_mask(1:iT - 1);
    windows(w).states = states(:, 1:iT);
    windows(w).origin_state_valid = history.state_valid_mask(iT);
end
end

function forecasts = local_initialise_forecasts(methods, orders, cfg)
%LOCAL_INITIALISE_FORECASTS One empty forecast record per method with its fixed model order and scheduled origins.
H = cfg.forecast.horizon;
K = numel(cfg.forecast.wis_alphas);
W = numel(cfg.forecast.origin_dates);
forecasts = cell(numel(methods), 1);

for m = 1:numel(methods)
    forecast = methods(m);
    order = orders([orders.family_id] == forecast.family_id);
    forecast.configuration = [];

    if forecast.order_source ~= ""
        forecast.configuration = order.(forecast.order_source);
    end

    forecast.scheduled = cfg.forecast.origin_dates >= forecast.first_origin_date;
    forecast.history_dates = NaT(2, W);
    forecast.spectral_radius = nan(W, 1);
    forecast.rt_status = repmat("not_applicable", W, 1);
    forecast.rt_status(~forecast.scheduled) = "not_scheduled";
    forecast.rt_error_id = repmat("", W, 1);
    forecast.rt_error_message = repmat("", W, 1);
    forecast.rt_median = nan(H, W);
    forecast.rt_lower = nan(H, K, W);
    forecast.rt_upper = nan(H, K, W);
    forecast.incidence_status = repmat("not_evaluated", W, 1);
    forecast.incidence_status(~forecast.scheduled) = "not_scheduled";
    forecast.incidence_error_id = repmat("", W, 1);
    forecast.incidence_error_message = repmat("", W, 1);
    forecast.S_pred = nan(H, W);
    forecast.I_pred = nan(H, W);
    forecast.R_removed_pred = nan(H, W);
    forecast.incidence_scaled_pred = nan(H, W);
    forecast.incidence_reported_pred = nan(H, W);
    forecasts{m} = forecast;
end

forecasts = vertcat(forecasts{:});
end

function forecast = local_forecast_reproduction_number(forecast, w, window, stepper, cfg)
%LOCAL_FORECAST_REPRODUCTION_NUMBER Rt median and prediction intervals of one mechanistic method at one origin.
H = cfg.forecast.horizon;
B = cfg.forecast.num_draws;
alphas = cfg.forecast.wis_alphas;
last = numel(window.Rt);
status = "ok";

switch forecast.method_id
    case "daily_persistence"
        last = find(window.rt_valid, 1, 'last');
        first = last;

        if isempty(last)
            status = "estimation_unavailable";
        end
    case "weekly_persistence"
        first = last - cfg.evaluation.week_length + 1;

        if ~all(window.rt_valid(first:last))
            status = "estimation_unavailable";
        end
    otherwise
        first = max([0; find(~window.rt_valid, 1, 'last')]) + 1;

        if ~window.rt_valid(last)
            status = "estimation_unavailable";
        elseif last - first + 1 < cfg.forecast.min_window
            status = "insufficient_history";
        end
end

forecast.rt_status(w) = status;

if status ~= "ok"
    return;
end

Rt_past = window.Rt(first:last);
forecast.history_dates(:, w) = window.driver_dates([first; last]);

try
    switch forecast.family_id
        case "hybrid_AR"
            [ensemble, fit_info] = forecast_open("AR", forecast.configuration, Rt_past, B, H, window.seed);
            forecast.spectral_radius(w) = fit_info.spectral_radius;
        case "hybrid_ARX"
            I_fraction = window.states(2, first:last).' / cfg.sirs.pop_size;
            [ensemble, fit_info] = forecast_closed("ARX", forecast.configuration, Rt_past, I_fraction, window.states(:, last), 1, B, H, "I", stepper, window.seed, window.seed, false);
            forecast.spectral_radius(w) = fit_info.spectral_radius;
        otherwise
            ensemble = repmat(mean(Rt_past), H, 1);
    end
catch ME
    [forecast.rt_status(w), forecast.rt_error_id(w), forecast.rt_error_message(w)] = local_classify_failure(ME, cfg.forecast.infeasibility_ids);
    fprintf('%s Rt forecast unavailable at %s: %s\n', forecast.method_id, string(window.origin_date), ME.message);
    return;
end

forecast.rt_median(:, w) = median(ensemble, 2);
forecast.rt_lower(:, :, w) = quantile(ensemble, alphas.' / 2, 2);
forecast.rt_upper(:, :, w) = quantile(ensemble, 1 - alphas.' / 2, 2);
end

function forecast = local_project_incidence(forecast, w, window, stepper, cfg)
%LOCAL_PROJECT_INCIDENCE Reported incidence from the SIRS projection of the origin state along the median Rt.
if forecast.rt_status(w) ~= "ok"
    forecast.incidence_status(w) = "rt_forecast_unavailable";
    return;
elseif ~window.origin_state_valid
    forecast.incidence_status(w) = "estimation_unavailable";
    return;
end

H = cfg.forecast.horizon;
state = window.states(:, end);
states = nan(3, H);
incidence = nan(1, H);

try
    for h = 1:H
        [state, stepper, step_incidence] = sirs_step(stepper, state, forecast.rt_median(h, w));
        states(:, h) = state;
        incidence(h) = step_incidence;
    end
catch ME
    [forecast.incidence_status(w), forecast.incidence_error_id(w), forecast.incidence_error_message(w)] = local_classify_failure(ME, cfg.forecast.infeasibility_ids);
    fprintf('%s projection unavailable at %s: %s\n', forecast.method_id, string(window.origin_date), ME.message);
    return;
end

forecast.incidence_status(w) = "ok";
forecast.S_pred(:, w) = states(1, :);
forecast.I_pred(:, w) = states(2, :);
forecast.R_removed_pred(:, w) = states(3, :);
forecast.incidence_scaled_pred(:, w) = incidence;
forecast.incidence_reported_pred(:, w) = incidence * cfg.observation.cases_per_model_person;
end

function forecast = local_forecast_incidence(forecast, w, window, cfg)
%LOCAL_FORECAST_INCIDENCE Reported-incidence forecast of one direct method at one origin.
H = cfg.forecast.horizon;
Y_past = window.incidence_reported;
last = numel(Y_past);

switch forecast.method_id
    case "seasonal_naive"
        leads = (1:H).';
        first = last - cfg.evaluation.week_length + 1;
        forecast.history_dates(:, w) = window.incidence_dates([first; last]);
        incidence_reported_pred = Y_past(last + leads - cfg.evaluation.week_length * ceil(leads / cfg.evaluation.week_length));
    case "direct_AR"
        forecast.history_dates(:, w) = window.incidence_dates([1; last]);
        scale = exp(mean(log(Y_past)));

        try
            [ensemble_normalised, fit_info] = forecast_open("AR", forecast.configuration, Y_past / scale, cfg.forecast.num_draws, H, window.seed);
            ensemble = scale * ensemble_normalised;

            if any(~isfinite(ensemble) | ensemble <= 0, 'all')
                error('FORECAST_OPEN:InvalidForecastDraw', 'A bootstrap draw produced a non-finite or non-positive reported incidence.');
            end
        catch ME
            [forecast.incidence_status(w), forecast.incidence_error_id(w), forecast.incidence_error_message(w)] = local_classify_failure(ME, cfg.forecast.infeasibility_ids);
            fprintf('%s forecast unavailable at %s: %s\n', forecast.method_id, string(window.origin_date), ME.message);
            return;
        end

        forecast.spectral_radius(w) = fit_info.spectral_radius;
        incidence_reported_pred = median(ensemble, 2);
end

forecast.incidence_status(w) = "ok";
forecast.incidence_reported_pred(:, w) = incidence_reported_pred;
end

function [status, error_id, error_message] = local_classify_failure(ME, infeasibility_ids)
%LOCAL_CLASSIFY_FAILURE Map recognised forecasting failures to statuses; rethrow anything else.
error_id = string(ME.identifier);
error_message = string(ME.message);

if ~any(error_id == infeasibility_ids)
    rethrow(ME);
elseif startsWith(error_id, "EPIDEMIC:")
    status = "domain_failure";
else
    status = "forecast_failure";
end
end
