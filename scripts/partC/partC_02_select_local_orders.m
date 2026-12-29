%PARTC_02_SELECT_LOCAL_ORDERS Select the Part C model orders on the calibration period.
%
%   Description:
%       Selects local model orders independently for the hybrid AR, hybrid ARX,
%       and direct incidence AR families. Every candidate is refitted at each
%       calibration origin using only the data available at that origin. Hybrid
%       candidates are scored on reconstructed effective Rt and direct
%       candidates on reported incidence, and the simplest feasible candidate
%       close to the minimum mean score is selected. A candidate with a
%       recognised forecast failure is infeasible and is not evaluated further.
%
%   Workflow:
%       1. Load the Part C configuration.
%       2. Build the calibration forecast windows.
%       3. Evaluate the candidates, select one configuration, and save the
%          selection artifact of each family.
%
%   See also PARTC_CONFIG, PARTC_01_PREPARE_DATA, FORECAST_OPEN,
%            FORECAST_CLOSED, SIRS_INIT, COMPUTE_WIS, COMPUTE_POINT_ERROR.
%
% A. M. Kaahin 2026-07-28
% Modified: 2026-12-29

%% 1. Initialization
clear; close all; clc;

fprintf('=== Part C Model-Order Selection ===\n');

cfg = partC_config();
families = cfg.selection.families;
stepper = sirs_init(cfg.sirs, struct('solver', 'uds', 'seed', cfg.forecast.base_seed), true);

%% 2. Calibration Forecast Windows
prepared = load(cfg.output.prepared_artifact_path, 'dates', 'incidence_reported', 'calibration', 'snapshot', 'created');

windows = struct();
windows.reproduction_number = local_build_reproduction_windows(prepared.calibration, cfg);
windows.reported_incidence = local_build_incidence_windows(prepared.dates, prepared.incidence_reported, cfg);

fprintf('Calibration origins: %s to %s (%d)\n', string(cfg.calibration.origin_dates(1)), string(cfg.calibration.origin_dates(end)), numel(cfg.calibration.origin_dates));

%% 3. Model-Order Selection
for family = families.'
    fprintf('\nFamily: %s (%s of %s forecasts)\n', family.family_id, family.score_name, family.forecast_quantity);

    family_timer = tic;
    family_windows = windows.(family.forecast_quantity);
    candidate_grid = family.candidate_grid;
    num_candidates = size(candidate_grid, 1);

    switch family.model_type
        case "AR"
            complexity = candidate_grid;
            max_lag = candidate_grid;
        case "ARX"
            complexity = candidate_grid(:, 1) + candidate_grid(:, 2);
            max_lag = max(candidate_grid(:, 1), candidate_grid(:, 3) + candidate_grid(:, 2) - 1);
    end

    evaluations = cell(num_candidates, 1);
    mean_score = nan(num_candidates, 1);

    for c = 1:num_candidates
        evaluations{c} = local_evaluate_candidate(family, candidate_grid(c, :), family_windows, stepper, cfg);
        mean_score(c) = mean(evaluations{c}.lead_score, 'all');

        fprintf('Candidate %d/%d %s: %d successful, %d failed, %d not evaluated | mean %s %.6g\n', c, num_candidates, mat2str(candidate_grid(c, :)), nnz(evaluations{c}.status == "ok"), nnz(evaluations{c}.status == "infeasible"), nnz(evaluations{c}.status == "not_evaluated"), family.score_name, mean_score(c));
    end

    evaluations = vertcat(evaluations{:});
    status = [evaluations.status].';
    selection = local_select_configuration(mean_score, all(status == "ok", 2), complexity, max_lag, cfg.selection.tolerance);

    selected_configuration = nan(1, size(candidate_grid, 2));

    if selection.outcome == "selected"
        selected_configuration = candidate_grid(selection.selected_index, :);
    end

    artifact = struct();
    artifact.family_id = family.family_id;
    artifact.model_type = family.model_type;
    artifact.exo_mode = family.exo_mode;
    artifact.forecast_quantity = family.forecast_quantity;
    artifact.score_name = family.score_name;
    artifact.selected_configuration = selected_configuration;
    artifact.transferred = local_load_transferred(family, selected_configuration);
    artifact.selection = selection;
    artifact.candidates = table((1:num_candidates).', candidate_grid, complexity, max_lag, sum(status == "ok", 2), sum(status == "infeasible", 2), sum(status == "not_evaluated", 2), mean_score, selection.eligible, 'VariableNames', {'Index', 'Configuration', 'Complexity', 'MaxLag', 'Successful', 'Failed', 'NotEvaluated', 'MeanScore', 'Eligible'});
    artifact.origin_dates = [family_windows.origin_date].';
    artifact.seeds = [family_windows.seed].';
    artifact.fit_dates = [family_windows.fit_dates].';
    artifact.target_dates = [family_windows.target_dates];
    artifact.targets = [family_windows.target];
    artifact.wis_alphas = cfg.forecast.wis_alphas;
    artifact.evaluations = evaluations;
    artifact.prepared_created = prepared.created;
    artifact.snapshot = cfg.snapshot.selection;
    artifact.created = string(datetime('now', 'Format', 'yyyy-MM-dd HH:mm:ss'));
    artifact.runtime_seconds = toc(family_timer);

    save(family.selection_artifact_path, '-struct', 'artifact');

    if selection.outcome == "selected"
        fprintf('Minimum %s %.6g at %s | threshold %.6g | eligible %d of %d feasible\n', family.score_name, selection.best_score, mat2str(candidate_grid(selection.best_index, :)), selection.threshold, nnz(selection.eligible), nnz(selection.feasible));
        fprintf('Selected configuration: %s | %s %.6g (%.2f%% above minimum)\n', mat2str(selected_configuration), family.score_name, selection.selected_score, 100 * selection.relative_difference);
    else
        fprintf('Selection outcome: no feasible candidate\n');
    end

    fprintf('Saved artifact: %s (%.1f s)\n', family.selection_artifact_path, artifact.runtime_seconds);
end

fprintf('\n=== Part C Model-Order Selection Complete ===\n\n');

%% 4. Local Functions
function windows = local_build_reproduction_windows(calibration, cfg)
%LOCAL_BUILD_REPRODUCTION_WINDOWS Reconstructed Rt histories, inputs, states, and targets at every calibration origin.
H = cfg.forecast.horizon;
origin_dates = cfg.calibration.origin_dates;
states = [calibration.S, calibration.I, calibration.R_removed].';
I_fraction = calibration.I / cfg.sirs.pop_size;

template = struct('origin_date', NaT, 'seed', NaN, 'fit_dates', NaT(2, 1), 'history', [], 'input_history', [], 'sirs_state', [], 'target_dates', [], 'target', []);
windows = repmat(template, numel(origin_dates), 1);

for w = 1:numel(origin_dates)
    iT = find(calibration.dates == origin_dates(w));
    r0 = find(~calibration.rt_valid_mask(1:iT - 1), 1, 'last') + 1;

    if isempty(r0)
        r0 = 1;
    end

    if iT - r0 < cfg.forecast.min_window || any(~calibration.rt_valid_mask(iT:iT + H - 1))
        error('PARTC_02:IncompleteReconstruction', 'The reconstructed Rt history or targets are incomplete at origin %s.', string(origin_dates(w)));
    end

    windows(w).origin_date = origin_dates(w);
    windows(w).seed = local_origin_seed(origin_dates(w), cfg);
    windows(w).fit_dates = calibration.dates([r0; iT - 1]);
    windows(w).history = calibration.Rt(r0:iT - 1);
    windows(w).input_history = I_fraction(r0:iT - 1);
    windows(w).sirs_state = states(:, iT - 1);
    windows(w).target_dates = calibration.dates(iT:iT + H - 1);
    windows(w).target = calibration.Rt(iT:iT + H - 1);
end
end

function windows = local_build_incidence_windows(dates, incidence_reported, cfg)
%LOCAL_BUILD_INCIDENCE_WINDOWS Reported-incidence histories and targets at every calibration origin.
H = cfg.forecast.horizon;
origin_dates = cfg.calibration.origin_dates;
in_calibration = dates <= cfg.study.calibration_end_date;
dates = dates(in_calibration);
incidence_reported = incidence_reported(in_calibration);

template = struct('origin_date', NaT, 'seed', NaN, 'fit_dates', NaT(2, 1), 'history', [], 'target_dates', [], 'target', []);
windows = repmat(template, numel(origin_dates), 1);

for w = 1:numel(origin_dates)
    iT = find(dates == origin_dates(w));

    windows(w).origin_date = origin_dates(w);
    windows(w).seed = local_origin_seed(origin_dates(w), cfg);
    windows(w).fit_dates = dates([1; iT]);
    windows(w).history = incidence_reported(1:iT);
    windows(w).target_dates = dates(iT + 1:iT + H);
    windows(w).target = incidence_reported(iT + 1:iT + H);
end
end

function seed = local_origin_seed(origin_date, cfg)
%LOCAL_ORIGIN_SEED Calendar-date residual-resampling seed shared by all candidates at one origin.
seed = cfg.forecast.base_seed + 1 + days(origin_date - cfg.forecast.seed_reference_date);
end

function evaluation = local_evaluate_candidate(family, configuration, windows, stepper, cfg)
%LOCAL_EVALUATE_CANDIDATE Refit and score one candidate at every origin until its first recognised failure.
H = cfg.forecast.horizon;
B = cfg.forecast.num_draws;
alphas = cfg.forecast.wis_alphas;
num_windows = numel(windows);

evaluation = struct('configuration', configuration, 'status', repmat("not_evaluated", num_windows, 1), 'error_id', "", 'error_message', "", 'spectral_radius', nan(num_windows, 1), 'forecast_median', nan(H, num_windows), 'lead_score', nan(H, num_windows));

if family.score_name == "WIS"
    evaluation.forecast_lower = nan(H, numel(alphas), num_windows);
    evaluation.forecast_upper = nan(H, numel(alphas), num_windows);
end

for w = 1:num_windows
    win = windows(w);

    try
        switch family.family_id
            case "hybrid_AR"
                [ensemble, fit_info] = forecast_open("AR", configuration, win.history, B, H, win.seed);
            case "hybrid_ARX"
                [ensemble, fit_info] = forecast_closed("ARX", configuration, win.history, win.input_history, win.sirs_state, 1, B, H, family.exo_mode, stepper, win.seed, win.seed, false);
            case "direct_AR"
                scale = exp(mean(log(win.history)));
                [ensemble_normalised, fit_info] = forecast_open("AR", configuration, win.history / scale, B, H, win.seed);
                ensemble = scale * ensemble_normalised;
        end
    catch ME
        if ~any(ME.identifier == cfg.forecast.infeasibility_ids)
            rethrow(ME);
        end

        evaluation.status(w) = "infeasible";
        evaluation.error_id = string(ME.identifier);
        evaluation.error_message = string(ME.message);
        fprintf('Infeasible %s candidate %s at %s: %s\n', family.family_id, mat2str(configuration), string(win.origin_date), ME.message);
        return;
    end

    forecast_median = median(ensemble, 2);

    switch family.score_name
        case "WIS"
            forecast_lower = quantile(ensemble, alphas.' / 2, 2);
            forecast_upper = quantile(ensemble, 1 - alphas.' / 2, 2);
            evaluation.forecast_lower(:, :, w) = forecast_lower;
            evaluation.forecast_upper(:, :, w) = forecast_upper;
            evaluation.lead_score(:, w) = compute_wis(win.target, forecast_median, forecast_lower, forecast_upper, alphas);
        case "MAE"
            point_error = compute_point_error(win.target, forecast_median);
            evaluation.lead_score(:, w) = point_error.absolute_error;
    end

    evaluation.status(w) = "ok";
    evaluation.spectral_radius(w) = fit_info.spectral_radius;
    evaluation.forecast_median(:, w) = forecast_median;
end
end

function selection = local_select_configuration(mean_score, feasible, complexity, max_lag, tolerance)
%LOCAL_SELECT_CONFIGURATION Select the simplest feasible candidate within the relative tolerance of the minimum score.
selection = struct('outcome', "no_feasible_candidate", 'feasible', feasible, 'tolerance', tolerance, 'best_index', NaN, 'best_score', NaN, 'threshold', NaN, 'eligible', false(size(feasible)), 'ranking', [], 'selected_index', NaN, 'selected_score', NaN, 'relative_difference', NaN);

if any(feasible)
    selection.outcome = "selected";
    [selection.best_score, selection.best_index] = min(mean_score);
    selection.threshold = (1 + tolerance) * selection.best_score;
    selection.eligible = feasible & mean_score <= selection.threshold;

    indices = find(selection.eligible);
    ranking = sortrows([complexity(indices), max_lag(indices), mean_score(indices), indices]);

    selection.ranking = ranking(:, 4);
    selection.selected_index = ranking(1, 4);
    selection.selected_score = ranking(1, 3);
    selection.relative_difference = selection.selected_score / selection.best_score - 1;
end
end

function transferred = local_load_transferred(family, selected_configuration)
%LOCAL_LOAD_TRANSFERRED Part A configuration of a hybrid family and its agreement with the local selection.
transferred = struct('configuration', [], 'artifact_name', "", 'selection_id', "", 'selection_stage', "", 'coincides_with_local', false);

if family.transferred_artifact_path ~= ""
    loaded = load(family.transferred_artifact_path, 'selected_configuration', 'selection_id', 'selection_stage');
    [~, name, extension] = fileparts(family.transferred_artifact_path);
    transferred = struct('configuration', loaded.selected_configuration, 'artifact_name', name + extension, 'selection_id', loaded.selection_id, 'selection_stage', loaded.selection_stage, 'coincides_with_local', isequal(loaded.selected_configuration, selected_configuration));
end
end
