%PARTC_04_EVALUATE_FORECASTS Evaluate the Part C incidence and effective-Rt forecasts.
%
%   Description:
%       Scores the saved forecasts against daily reported incidence, seven-day
%       incidence totals, and the subsequently reconstructed effective Rt. The
%       full empirical and the post-calibration assessment are aggregated
%       separately, each on method-specific, pairwise matched, and common
%       matched origins, with separate availability for incidence and Rt.
%       Unavailable forecasts are counted and never replaced, and all paired
%       comparisons are descriptive.
%
%   Workflow:
%       1. Load the Part C configuration.
%       2. Load the forecast artifact.
%       3. Determine the matched origins of every assessment.
%       4. Score every evaluable forecast.
%       5. Build the summary tables.
%       6. Save the evaluation artifact and tables.
%
%   See also PARTC_CONFIG, PARTC_03_RUN_FORECASTS,
%            PARTC_05_GENERATE_FIGURES, COMPUTE_POINT_ERROR, COMPUTE_WIS,
%            COMPUTE_INTERVAL_DIAGNOSTICS.
%
% A. M. Kaahin 2026-08-06
% Modified: 2026-12-29

%% 1. Initialization
clear; close all; clc;

fprintf('=== Part C Forecast Evaluation ===\n');

cfg = partC_config();

%% 2. Forecast Artifact
artifact = load(cfg.output.forecast_artifact_path, 'method_ids', 'origin_dates', 'seeds', 'target_dates', 'driver_dates', 'wis_alphas', 'forecasts', 'targets', 'equivalent_methods', 'snapshot', 'created');
forecasts = artifact.forecasts;
targets = artifact.targets;
has_rt = [forecasts.forecast_type] ~= "direct";
is_probabilistic = [forecasts.forecast_type] == "hybrid";

%% 3. Evaluation Support
support = struct();
support.method_ids = artifact.method_ids;
support.origin_dates = artifact.origin_dates;
support.scheduled = [forecasts.scheduled];
support.incidence_forecast_available = [forecasts.incidence_status] == "ok";
support.incidence_targets_valid = all(isfinite(targets.incidence_reported), 1).';
support.incidence_evaluable = support.incidence_forecast_available & support.incidence_targets_valid;
support.rt_forecast_available = [forecasts.rt_status] == "ok";
support.rt_targets_valid = all(targets.rt_valid_mask, 1).';
support.rt_evaluable = support.rt_forecast_available & support.rt_targets_valid;

comparisons = local_distinct_comparisons(cfg.comparisons, artifact.equivalent_methods);
assessments = local_assessment_support(cfg.evaluation.assessments, forecasts, support, comparisons, has_rt);
support.assessments = assessments;

[support.comparisons, support.incidence_pairwise] = local_pairwise_support(assessments, support.incidence_evaluable, true(size(has_rt)), artifact.method_ids);
[support.rt_comparisons, support.rt_pairwise] = local_pairwise_support(assessments, support.rt_evaluable, has_rt, artifact.method_ids);

for assessment = assessments.'
    fprintf('%s: %d methods, %d intended origins | common matched origins: %d incidence, %d Rt\n', assessment.assessment_name, nnz(assessment.methods), nnz(assessment.origins), nnz(assessment.incidence_common), nnz(assessment.rt_common));
end

%% 4. Forecast Scores
incidence_pred = cat(3, forecasts.incidence_reported_pred);
weekly_observed = local_weekly_totals(targets.incidence_reported, cfg.evaluation.week_length);
weekly_pred = local_weekly_totals(incidence_pred, cfg.evaluation.week_length);

scores = struct();
scores.daily_incidence = local_score_points(targets.incidence_reported, incidence_pred, support.incidence_evaluable);
scores.weekly_incidence = local_score_points(weekly_observed, weekly_pred, support.incidence_evaluable);
scores.reproduction_number = local_score_points(targets.Rt, cat(3, forecasts.rt_median), support.rt_evaluable);
scores.reproduction_number = local_score_intervals(scores.reproduction_number, targets.Rt, forecasts, artifact.wis_alphas, support.rt_evaluable);

is_persistence = [forecasts.forecast_type] == "persistence";
degenerate_difference = scores.reproduction_number.lead_wis(:, :, is_persistence) - scores.reproduction_number.absolute_error(:, :, is_persistence);
scores.degenerate_wis_max_difference = max(abs(degenerate_difference), [], 'all');

fprintf('Largest difference between persistence WIS and absolute error: %.3g\n', scores.degenerate_wis_max_difference);

%% 5. Summary Tables
incidence_metrics = struct('MAE', @(s, origins, m) mean(s.mae(origins, m)), 'RMSE', @(s, origins, m) sqrt(mean(s.mse(origins, m))));
rt_metrics = struct('WIS', @(s, origins, m) mean(s.wis(origins, m)), 'MAE', @(s, origins, m) mean(s.mae(origins, m)), 'RMSE', @(s, origins, m) mean(s.rmse(origins, m)));

incidence_populations = local_populations(forecasts, assessments, support.incidence_evaluable, "incidence_common", true(size(has_rt)));
rt_populations = local_populations(forecasts, assessments, support.rt_evaluable, "rt_common", has_rt);
interval_populations = local_populations(forecasts, assessments, support.rt_evaluable, "rt_common", is_probabilistic);

weeks = struct('label', {"week_1"; "week_2"; "both_weeks"}, 'scores', {local_week_scores(scores.weekly_incidence, 1); local_week_scores(scores.weekly_incidence, 2); scores.weekly_incidence});
weekly_scores = cell(numel(weeks), 1);
weekly_comparisons = cell(numel(weeks), 1);

for k = 1:numel(weeks)
    weekly_scores{k} = local_label_rows(local_summarise(weeks(k).scores, incidence_populations, incidence_metrics), 'ForecastWeek', weeks(k).label);
    weekly_comparisons{k} = local_label_rows(local_compare(weeks(k).scores, support.comparisons, support.incidence_pairwise, artifact.method_ids, incidence_metrics), 'ForecastWeek', weeks(k).label);
end

tables = struct();
tables.availability_summary = local_availability_summary(forecasts, support, has_rt);
tables.evaluation_support = local_evaluation_support(forecasts, assessments, support, has_rt);
tables.forecast_failures = local_forecast_failures(forecasts, artifact.origin_dates);
tables.fit_diagnostics = local_fit_diagnostics(forecasts, artifact.origin_dates);
tables.daily_incidence_scores = local_summarise(scores.daily_incidence, incidence_populations, incidence_metrics);
tables.weekly_incidence_scores = vertcat(weekly_scores{:});
tables.reproduction_number_scores = local_summarise(scores.reproduction_number, rt_populations, rt_metrics);
tables.interval_diagnostics = local_interval_summary(scores.reproduction_number, interval_populations, artifact.wis_alphas);
tables.interval_diagnostics_by_lead = local_interval_lead_summary(scores.reproduction_number, interval_populations, artifact.wis_alphas);
tables.daily_incidence_by_lead = local_lead_summary(scores.daily_incidence, incidence_populations);
tables.reproduction_number_by_lead = local_lead_summary(scores.reproduction_number, rt_populations);
tables.daily_incidence_comparisons = local_compare(scores.daily_incidence, support.comparisons, support.incidence_pairwise, artifact.method_ids, incidence_metrics);
tables.weekly_incidence_comparisons = vertcat(weekly_comparisons{:});
tables.reproduction_number_comparisons = local_compare(scores.reproduction_number, support.rt_comparisons, support.rt_pairwise, artifact.method_ids, rt_metrics);
tables.origin_scores = local_origin_scores(artifact, support, scores);
tables.weekly_totals = local_weekly_table(artifact, weekly_observed, weekly_pred, scores.weekly_incidence, support.incidence_evaluable);
tables.paired_origins = [local_paired_origins("daily_incidence", scores.daily_incidence, support.comparisons, support.incidence_pairwise, artifact); local_paired_origins("weekly_incidence", scores.weekly_incidence, support.comparisons, support.incidence_pairwise, artifact); local_paired_origins("reproduction_number", scores.reproduction_number, support.rt_comparisons, support.rt_pairwise, artifact)];
tables.largest_errors = [local_largest_errors("daily_incidence", scores.daily_incidence, targets.incidence_reported, artifact.target_dates, incidence_populations, artifact); local_largest_errors("reproduction_number", scores.reproduction_number, targets.Rt, artifact.driver_dates, rt_populations, artifact)];

disp(tables.daily_incidence_scores(tables.daily_incidence_scores.Population == "common_matched", :));

%% 6. Output Artifact and Tables
evaluation = struct();
evaluation.support = support;
evaluation.scores = scores;
evaluation.tables = tables;
evaluation.wis_alphas = artifact.wis_alphas;
evaluation.equivalent_methods = artifact.equivalent_methods;
evaluation.forecasts_created = artifact.created;
evaluation.snapshot = struct("forecasting", artifact.snapshot, "comparisons", cfg.comparisons);
evaluation.created = string(datetime('now', 'Format', 'yyyy-MM-dd HH:mm:ss'));

save(cfg.output.evaluation_artifact_path, '-struct', 'evaluation');
fprintf('Evaluation artifact saved to: %s\n', cfg.output.evaluation_artifact_path);

for table_name = string(fieldnames(tables)).'
    table_path = fullfile(cfg.output.table_dir, "partC_04_" + table_name + ".csv");
    writetable(tables.(table_name), table_path);
    fprintf('Table saved to: %s (%d rows)\n', table_path, height(tables.(table_name)));
end

fprintf('=== Part C Forecast Evaluation Complete ===\n\n');

%% 7. Local Functions
function comparisons = local_distinct_comparisons(comparisons, equivalent_methods)
%LOCAL_DISTINCT_COMPARISONS Refer omitted methods to their identical counterpart and drop redundant comparisons.
for equivalence = equivalent_methods.'
    comparisons(comparisons == equivalence(1)) = equivalence(2);
end

comparisons = unique(comparisons(comparisons(:, 2) ~= comparisons(:, 3), :), 'rows', 'stable');
end

function assessments = local_assessment_support(assessments, forecasts, support, comparisons, has_rt)
%LOCAL_ASSESSMENT_SUPPORT Methods, origins, common matched origins, and applicable comparisons of every assessment.
for a = 1:numel(assessments)
    origins = ismember(support.origin_dates, assessments(a).origin_dates);
    methods = all(support.scheduled(origins, :), 1);

    assessments(a).origins = origins;
    assessments(a).methods = methods;
    assessments(a).incidence_common = origins & all(support.incidence_evaluable(:, methods), 2);
    assessments(a).rt_common = origins & all(support.rt_evaluable(:, methods & has_rt), 2);
    assessments(a).comparisons = comparisons(all(ismember(comparisons(:, 2:3), [forecasts(methods).method_id]), 2), :);
end
end

function [comparisons, pairwise] = local_pairwise_support(assessments, evaluable, included, method_ids)
%LOCAL_PAIRWISE_SUPPORT Comparisons between included methods and their pairwise matched origins in every assessment.
comparisons = cell(numel(assessments), 1);
pairwise = cell(1, numel(assessments));

for a = 1:numel(assessments)
    [~, methods] = ismember(assessments(a).comparisons(:, 2:3), method_ids);
    applicable = all(included(methods), 2);
    methods = methods(applicable, :);

    comparisons{a} = [repmat(assessments(a).assessment_id, nnz(applicable), 1), assessments(a).comparisons(applicable, :)];
    pairwise{a} = assessments(a).origins & evaluable(:, methods(:, 1)) & evaluable(:, methods(:, 2));
end

comparisons = vertcat(comparisons{:});
pairwise = horzcat(pairwise{:});
end

function totals = local_weekly_totals(daily, week_length)
%LOCAL_WEEKLY_TOTALS Sum daily counts over consecutive nonoverlapping weeks of the forecast horizon.
[H, W, M] = size(daily);
totals = reshape(sum(reshape(daily, week_length, H / week_length, W, M), 1), H / week_length, W, M);
end

function scores = local_score_points(truth, predictions, evaluable)
%LOCAL_SCORE_POINTS Pointwise and origin-level errors of every evaluable forecast.
[H, W, M] = size(predictions);
scores = struct('error', nan(H, W, M), 'absolute_error', nan(H, W, M), 'squared_error', nan(H, W, M), 'mae', nan(W, M), 'mse', nan(W, M), 'rmse', nan(W, M));

for m = 1:M
    for w = find(evaluable(:, m)).'
        point_error = compute_point_error(truth(:, w), predictions(:, w, m));

        scores.error(:, w, m) = point_error.error;
        scores.absolute_error(:, w, m) = point_error.absolute_error;
        scores.squared_error(:, w, m) = point_error.squared_error;
        scores.mae(w, m) = point_error.mae;
        scores.mse(w, m) = mean(point_error.squared_error);
        scores.rmse(w, m) = point_error.rmse;
    end
end
end

function scores = local_score_intervals(scores, truth, forecasts, alphas, evaluable)
%LOCAL_SCORE_INTERVALS Add WIS, interval coverage, and interval width of every evaluable Rt forecast.
[H, W, M] = size(scores.error);
K = numel(alphas);
scores.lead_wis = nan(H, W, M);
scores.wis = nan(W, M);
scores.coverage = nan(H, K, W, M);
scores.interval_width = nan(H, K, W, M);

for m = 1:M
    for w = find(evaluable(:, m)).'
        lower = forecasts(m).rt_lower(:, :, w);
        upper = forecasts(m).rt_upper(:, :, w);
        interval = compute_interval_diagnostics(truth(:, w), lower, upper, alphas);

        scores.lead_wis(:, w, m) = compute_wis(truth(:, w), forecasts(m).rt_median(:, w), lower, upper, alphas);
        scores.wis(w, m) = mean(scores.lead_wis(:, w, m));
        scores.coverage(:, :, w, m) = interval.coverage;
        scores.interval_width(:, :, w, m) = interval.interval_width;
    end
end
end

function scores = local_week_scores(scores, week)
%LOCAL_WEEK_SCORES Origin-level errors of the total of one forecast week.
scores.mae = permute(scores.absolute_error(week, :, :), [2, 3, 1]);
scores.mse = permute(scores.squared_error(week, :, :), [2, 3, 1]);
scores.rmse = scores.mae;
scores.error = scores.error(week, :, :);
end

function populations = local_populations(forecasts, assessments, evaluable, common_field, included)
%LOCAL_POPULATIONS Method-specific and common matched origins of every included method in every assessment.
populations = cell(numel(assessments), 2);

for a = 1:numel(assessments)
    methods = find(assessments(a).methods & included);

    for m = methods
        identity = @(population) table(assessments(a).assessment_id, forecasts(m).method_id, forecasts(m).method_name, population, 'VariableNames', {'Assessment', 'Method', 'MethodName', 'Population'});
        populations{a, 1}(end + 1, 1) = struct('method_index', m, 'identity', identity("method_specific"), 'origins', assessments(a).origins & evaluable(:, m));
        populations{a, 2}(end + 1, 1) = struct('method_index', m, 'identity', identity("common_matched"), 'origins', assessments(a).(common_field));
    end
end

populations = populations.';
populations = vertcat(populations{:});
end

function tbl = local_label_rows(tbl, name, value)
%LOCAL_LABEL_ROWS Insert a constant leading column.
tbl = addvars(tbl, repmat(value, height(tbl), 1), 'Before', 1, 'NewVariableNames', name);
end

function tbl = local_summarise(scores, populations, metrics)
%LOCAL_SUMMARISE Aggregate scores of every method and evaluation population.
rows = cell(numel(populations), 1);

for p = 1:numel(populations)
    origins = populations(p).origins;
    row = populations(p).identity;
    row.NumOrigins = nnz(origins);
    row.NumErrors = nnz(origins) * size(scores.error, 1);

    for metric = string(fieldnames(metrics)).'
        row.(metric) = metrics.(metric)(scores, origins, populations(p).method_index);
    end

    rows{p} = row;
end

tbl = vertcat(rows{:});
end

function tbl = local_lead_summary(scores, populations)
%LOCAL_LEAD_SUMMARY Errors of every method and evaluation population at each forecast lead.
H = size(scores.error, 1);
rows = cell(numel(populations), 1);

for p = 1:numel(populations)
    origins = populations(p).origins;
    m = populations(p).method_index;
    row = repmat(populations(p).identity, H, 1);
    row.Lead = (1:H).';
    row.NumOrigins = repmat(nnz(origins), H, 1);

    if isfield(scores, 'lead_wis')
        row.WIS = mean(scores.lead_wis(:, origins, m), 2);
    end

    row.MAE = mean(scores.absolute_error(:, origins, m), 2);
    row.RMSE = sqrt(mean(scores.squared_error(:, origins, m), 2));
    rows{p} = row;
end

tbl = vertcat(rows{:});
end

function tbl = local_interval_summary(scores, populations, alphas)
%LOCAL_INTERVAL_SUMMARY Empirical coverage and mean width of the Rt prediction intervals over all leads.
K = numel(alphas);
rows = cell(numel(populations), 1);

for p = 1:numel(populations)
    origins = populations(p).origins;
    m = populations(p).method_index;
    row = repmat(populations(p).identity, K, 1);
    row.NominalCoverage = 1 - alphas;
    row.NumOrigins = repmat(nnz(origins), K, 1);
    row.EmpiricalCoverage = mean(scores.coverage(:, :, origins, m), [1, 3]).';
    row.MeanIntervalWidth = mean(scores.interval_width(:, :, origins, m), [1, 3]).';
    rows{p} = row;
end

tbl = vertcat(rows{:});
end

function tbl = local_interval_lead_summary(scores, populations, alphas)
%LOCAL_INTERVAL_LEAD_SUMMARY Empirical coverage and mean width of the Rt prediction intervals at each lead.
[H, K, ~, ~] = size(scores.coverage);
[lead, level] = ndgrid(1:H, 1:K);
rows = cell(numel(populations), 1);

for p = 1:numel(populations)
    origins = populations(p).origins;
    m = populations(p).method_index;
    row = repmat(populations(p).identity, H * K, 1);
    row.NominalCoverage = 1 - alphas(level(:));
    row.Lead = lead(:);
    row.NumOrigins = repmat(nnz(origins), H * K, 1);
    row.EmpiricalCoverage = reshape(mean(scores.coverage(:, :, origins, m), 3), [], 1);
    row.MeanIntervalWidth = reshape(mean(scores.interval_width(:, :, origins, m), 3), [], 1);
    rows{p} = row;
end

tbl = vertcat(rows{:});
end

function tbl = local_compare(scores, comparisons, pairwise, method_ids, metrics)
%LOCAL_COMPARE Candidate and reference scores and paired improvements on identical origins.
rows = cell(size(comparisons, 1), 1);

for c = 1:size(comparisons, 1)
    origins = pairwise(:, c);
    candidate = method_ids == comparisons(c, 3);
    reference = method_ids == comparisons(c, 4);
    delta_mae = scores.mae(origins, reference) - scores.mae(origins, candidate);
    delta_rmse = scores.rmse(origins, reference) - scores.rmse(origins, candidate);

    row = table(comparisons(c, 1), comparisons(c, 2), comparisons(c, 3), comparisons(c, 4), nnz(origins), 'VariableNames', {'Assessment', 'Group', 'Candidate', 'Reference', 'NumMatchedOrigins'});

    for metric = string(fieldnames(metrics)).'
        candidate_score = metrics.(metric)(scores, origins, candidate);
        reference_score = metrics.(metric)(scores, origins, reference);
        row.("Candidate" + metric) = candidate_score;
        row.("Reference" + metric) = reference_score;
        row.(metric + "ImprovementPercent") = local_relative_improvement(candidate_score, reference_score);
    end

    row.MeanPairedMAEImprovement = mean(delta_mae);
    row.MedianPairedMAEImprovement = median(delta_mae);
    row.MeanPairedRMSEImprovement = mean(delta_rmse);
    row.MedianPairedRMSEImprovement = median(delta_rmse);
    row.CandidateLowerMAEShare = mean(delta_mae > 0);
    row.NumTies = nnz(delta_mae == 0);
    rows{c} = row;
end

tbl = vertcat(rows{:});
end

function improvement = local_relative_improvement(candidate_score, reference_score)
%LOCAL_RELATIVE_IMPROVEMENT Percentage by which the candidate score is below a nonzero reference score.
improvement = NaN;

if reference_score ~= 0
    improvement = 100 * (reference_score - candidate_score) / reference_score;
end
end

function tbl = local_paired_origins(endpoint, scores, comparisons, pairwise, artifact)
%LOCAL_PAIRED_ORIGINS Paired origin-level errors on the matched origins of every comparison.
rows = cell(size(comparisons, 1), 1);

for c = 1:size(comparisons, 1)
    origins = pairwise(:, c);
    candidate = artifact.method_ids == comparisons(c, 3);
    reference = artifact.method_ids == comparisons(c, 4);

    row = repmat(table(endpoint, comparisons(c, 1), comparisons(c, 2), comparisons(c, 3), comparisons(c, 4), 'VariableNames', {'Endpoint', 'Assessment', 'Group', 'Candidate', 'Reference'}), nnz(origins), 1);
    row.OriginDate = artifact.origin_dates(origins);
    row.CandidateMAE = scores.mae(origins, candidate);
    row.ReferenceMAE = scores.mae(origins, reference);
    row.MAEImprovement = row.ReferenceMAE - row.CandidateMAE;
    row.CandidateRMSE = scores.rmse(origins, candidate);
    row.ReferenceRMSE = scores.rmse(origins, reference);
    row.RMSEImprovement = row.ReferenceRMSE - row.CandidateRMSE;
    rows{c} = row;
end

tbl = vertcat(rows{:});
end

function tbl = local_availability_summary(forecasts, support, has_rt)
%LOCAL_AVAILABILITY_SUMMARY Intended, successful, and unsuccessful forecasts per method, apart from origins outside its schedule.
configurations = arrayfun(@(forecast) string(mat2str(forecast.configuration)), forecasts);
configurations(configurations == "[]") = "";
intended = sum(support.scheduled, 1).';

tbl = table(support.method_ids, [forecasts.method_name].', configurations, [forecasts.first_origin_date].', sum(~support.scheduled, 1).', intended, 'VariableNames', {'Method', 'MethodName', 'Configuration', 'FirstOriginDate', 'OriginsOutsideSchedule', 'IntendedOrigins'});
tbl.IncidenceForecastsSuccessful = sum(support.incidence_forecast_available, 1).';
tbl.IncidenceForecastsUnsuccessful = intended - tbl.IncidenceForecastsSuccessful;
tbl.RtForecastsSuccessful = sum(support.rt_forecast_available, 1).';
tbl.RtForecastsUnsuccessful = intended - tbl.RtForecastsSuccessful;
tbl{~has_rt, {'RtForecastsSuccessful', 'RtForecastsUnsuccessful'}} = NaN;
end

function tbl = local_evaluation_support(forecasts, assessments, support, has_rt)
%LOCAL_EVALUATION_SUPPORT Intended, evaluable, and common matched origins of every method in every assessment.
rows = cell(numel(assessments), 1);

for a = 1:numel(assessments)
    origins = assessments(a).origins;
    methods = find(assessments(a).methods).';
    M = numel(methods);

    row = table(repmat(assessments(a).assessment_id, M, 1), support.method_ids(methods), [forecasts(methods).method_name].', repmat(nnz(origins), M, 1), 'VariableNames', {'Assessment', 'Method', 'MethodName', 'IntendedOrigins'});
    row.IncidenceTargetsValid = repmat(nnz(support.incidence_targets_valid(origins)), M, 1);
    row.IncidenceEvaluable = sum(support.incidence_evaluable(origins, methods), 1).';
    row.IncidenceCommonMatched = repmat(nnz(assessments(a).incidence_common), M, 1);
    row.RtTargetsValid = repmat(nnz(support.rt_targets_valid(origins)), M, 1);
    row.RtEvaluable = sum(support.rt_evaluable(origins, methods), 1).';
    row.RtCommonMatched = repmat(nnz(assessments(a).rt_common), M, 1);
    row{~has_rt(methods), {'RtTargetsValid', 'RtEvaluable', 'RtCommonMatched'}} = NaN;
    rows{a} = row;
end

tbl = vertcat(rows{:});
end

function tbl = local_forecast_failures(forecasts, origin_dates)
%LOCAL_FORECAST_FAILURES Every intended forecast that is unavailable, with its stage and recognised error.
rows = cell(numel(forecasts), 2);

for m = 1:numel(forecasts)
    rt_failed = ~ismember(forecasts(m).rt_status, ["ok", "not_applicable", "not_scheduled"]);
    incidence_failed = ~ismember(forecasts(m).incidence_status, ["ok", "not_scheduled"]);
    rows{m, 1} = table(repmat(forecasts(m).method_id, nnz(rt_failed), 1), origin_dates(rt_failed), repmat("reproduction_number", nnz(rt_failed), 1), forecasts(m).rt_status(rt_failed), forecasts(m).rt_error_id(rt_failed), forecasts(m).rt_error_message(rt_failed), 'VariableNames', {'Method', 'OriginDate', 'Stage', 'Status', 'ErrorId', 'ErrorMessage'});
    rows{m, 2} = table(repmat(forecasts(m).method_id, nnz(incidence_failed), 1), origin_dates(incidence_failed), repmat("incidence", nnz(incidence_failed), 1), forecasts(m).incidence_status(incidence_failed), forecasts(m).incidence_error_id(incidence_failed), forecasts(m).incidence_error_message(incidence_failed), 'VariableNames', {'Method', 'OriginDate', 'Stage', 'Status', 'ErrorId', 'ErrorMessage'});
end

tbl = vertcat(rows{:});
end

function tbl = local_fit_diagnostics(forecasts, origin_dates)
%LOCAL_FIT_DIAGNOSTICS Spectral radii of the fitted statistical models over all successful fits.
fitted = forecasts([forecasts.family_id] ~= "");
rows = cell(numel(fitted), 1);

for m = 1:numel(fitted)
    radius = fitted(m).spectral_radius;
    [largest, w] = max(radius);
    rows{m} = table(fitted(m).method_id, string(mat2str(fitted(m).configuration)), nnz(isfinite(radius)), min(radius), median(radius, 'omitnan'), largest, origin_dates(w), nnz(radius >= 1), 'VariableNames', {'Method', 'Configuration', 'NumFits', 'MinSpectralRadius', 'MedianSpectralRadius', 'MaxSpectralRadius', 'MaxSpectralRadiusOrigin', 'NumSpectralRadiusAtLeastOne'});
end

tbl = vertcat(rows{:});
end

function tbl = local_origin_scores(artifact, support, scores)
%LOCAL_ORIGIN_SCORES Availability, support, scores, and fit diagnostic of every method and origin.
forecasts = artifact.forecasts;
W = numel(artifact.origin_dates);
rows = cell(numel(forecasts), 1);

for m = 1:numel(forecasts)
    row = table(repmat(forecasts(m).method_id, W, 1), artifact.origin_dates, artifact.seeds, forecasts(m).spectral_radius, forecasts(m).incidence_status, support.incidence_evaluable(:, m), 'VariableNames', {'Method', 'OriginDate', 'Seed', 'SpectralRadius', 'IncidenceStatus', 'IncidenceEvaluable'});
    row.DailyMAE = scores.daily_incidence.mae(:, m);
    row.DailyMSE = scores.daily_incidence.mse(:, m);
    row.DailyRMSE = scores.daily_incidence.rmse(:, m);
    row.WeeklyMAE = scores.weekly_incidence.mae(:, m);
    row.WeeklyMSE = scores.weekly_incidence.mse(:, m);
    row.WeeklyRMSE = scores.weekly_incidence.rmse(:, m);
    row.RtStatus = forecasts(m).rt_status;
    row.RtEvaluable = support.rt_evaluable(:, m);
    row.RtWIS = scores.reproduction_number.wis(:, m);
    row.RtMAE = scores.reproduction_number.mae(:, m);
    row.RtRMSE = scores.reproduction_number.rmse(:, m);
    rows{m} = row;
end

tbl = vertcat(rows{:});
end

function tbl = local_weekly_table(artifact, observed, predicted, scores, evaluable)
%LOCAL_WEEKLY_TABLE Predicted and observed seven-day totals of every evaluable incidence forecast.
[week, w, m] = ind2sub(size(predicted), find(repmat(permute(evaluable, [3, 1, 2]), size(predicted, 1), 1, 1)));
index = sub2ind(size(predicted), week, w, m);
last_lead = week * size(artifact.target_dates, 1) / size(predicted, 1);

tbl = table(artifact.method_ids(m), artifact.origin_dates(w), week, artifact.origin_dates(w) + days(last_lead), predicted(index), observed(sub2ind(size(observed), week, w)), scores.error(index), scores.absolute_error(index), scores.squared_error(index), 'VariableNames', {'Method', 'OriginDate', 'ForecastWeek', 'LastTargetDate', 'PredictedTotal', 'ObservedTotal', 'Error', 'AbsoluteError', 'SquaredError'});
end

function tbl = local_largest_errors(endpoint, scores, truth, dates, populations, artifact)
%LOCAL_LARGEST_ERRORS Five largest absolute lead errors of every method and assessment, with their origins and target dates.
num_errors = 5;
rows = cell(numel(populations), 1);

for p = 1:numel(populations)
    if populations(p).identity.Population ~= "method_specific" || ~any(populations(p).origins)
        continue;
    end

    m = populations(p).method_index;
    method_errors = scores.error(:, :, m);
    method_errors(:, ~populations(p).origins) = NaN;
    [~, index] = maxk(abs(method_errors(:)), num_errors);
    [lead, w] = ind2sub(size(truth), index);

    row = repmat(table(endpoint, populations(p).identity.Assessment, artifact.method_ids(m), 'VariableNames', {'Endpoint', 'Assessment', 'Method'}), num_errors, 1);
    row.OriginDate = artifact.origin_dates(w);
    row.Lead = lead;
    row.TargetDate = dates(index);
    row.Observed = truth(index);
    row.Predicted = truth(index) + method_errors(index);
    row.Error = method_errors(index);
    rows{p} = row;
end

tbl = vertcat(rows{:});
end
