function cfg = partC_config()

%PARTC_CONFIG Configure Part C empirical forecasting experiments.
%
%   Syntax:
%       cfg = partC_config()
%
%   Description:
%       Defines the observed-data source, study period, observation scale,
%       historical SIRS reconstruction, expanding-window forecast schedule,
%       model-order selection, forecast methods, evaluation assessments, paired
%       comparisons, and figure settings for Part C. Epidemic rates, inversion
%       settings, and the forecast protocol shared with the synthetic
%       experiments are taken from the Part B configuration.
%
%   Inputs:
%       None.
%
%   Outputs:
%       cfg - Structure containing:
%           .source         : Observed-data source and CSV interpretation.
%           .study          : Study-period and calibration boundaries.
%           .sirs           : SIRS parameters and stepping guard.
%           .observation    : Scale between reported cases and model persons.
%           .reconstruction : Initial-state proxy and SIRS-inversion settings.
%           .forecast       : Forecast protocol, seed policy, and origin schedule.
%           .calibration    : Forecast origins of the model-order selection.
%           .selection      : Parsimony tolerance and candidate families.
%           .evaluation     : Forecast methods and evaluation assessments.
%           .comparisons    : C-by-3 [group, candidate, reference] method pairs.
%           .visualization  : Figure settings.
%           .output         : Part C output paths.
%           .snapshot       : Experiment settings recorded with artifacts.
%
%   See also PARTC_01_PREPARE_DATA, PARTC_02_SELECT_LOCAL_ORDERS,
%            PARTC_03_RUN_FORECASTS, PARTC_04_EVALUATE_FORECASTS,
%            PARTC_05_GENERATE_FIGURES, PARTB_CONFIG.
%
% A. M. Kaahin 2026-07-27
% Modified: 2026-12-29

%% 1. Configuration Initialization
cfg = struct();
partB_cfg = partB_config();

thisDir = fileparts(mfilename('fullpath'));
repoRoot = fileparts(thisDir);

%% 2. Observed-Data Source
cfg.source.file = fullfile(repoRoot, "data", "partC", "raw", "WHO-COVID-19-global-daily-data.csv");
cfg.source.sha256 = "a9e9174c5b2c2a75674dcd64e164f2361b7293cfc5552071ca0e8b15cba554b9";
cfg.source.date_column = "Date_reported";
cfg.source.date_format = "yyyy-MM-dd";
cfg.source.incidence_column = "New_cases";
cfg.source.country_column = "Country_code";
cfg.source.country_code = "SE";
cfg.source.series_name = "Sweden";

%% 3. Study Period
cfg.study.start_date = datetime(2020, 3, 3);
cfg.study.calibration_end_date = datetime(2020, 12, 31);
cfg.study.end_date = datetime(2021, 6, 14);

%% 4. Epidemic Model and Observation Scale
cfg.sirs.gamma = partB_cfg.sirs.gamma;
cfg.sirs.xi = partB_cfg.sirs.xi;
cfg.sirs.pop_size = partB_cfg.sirs.pop_size;
cfg.sirs.min_susceptible = partB_cfg.sirs.min_susceptible;

cfg.observation.reference_population = 10379295;
cfg.observation.reporting_fraction = 1;
cfg.observation.cases_per_model_person = cfg.observation.reference_population * cfg.observation.reporting_fraction / cfg.sirs.pop_size;

%% 5. Historical Reconstruction
cfg.reconstruction.initial_state_date = datetime(2020, 4, 6);

cfg.reconstruction.proxy = struct("reference_population", cfg.observation.reference_population, "reporting_fraction", cfg.observation.reporting_fraction, "effective_population", cfg.sirs.pop_size, "gamma", cfg.sirs.gamma, "xi", cfg.sirs.xi, "min_susceptible", cfg.sirs.min_susceptible, "initial_susceptible", cfg.sirs.pop_size, "initial_infectious", 0, "initial_recovered", 0, "conservation_tolerance", partB_cfg.partB.estimation.conservation_tolerance);

cfg.reconstruction.inversion = rmfield(partB_cfg.partB.estimation, "initial_state");
cfg.reconstruction.inversion.abs_tol = cfg.sirs.pop_size / (cfg.observation.reference_population * cfg.observation.reporting_fraction);

%% 6. Forecast Protocol
cfg.forecast.horizon = partB_cfg.forecast.horizon;
cfg.forecast.min_window = partB_cfg.forecast.min_window;
cfg.forecast.step_size = partB_cfg.forecast.step_size;
cfg.forecast.num_draws = partB_cfg.intervals.num_draws;
cfg.forecast.wis_alphas = partB_cfg.forecast.wis_alphas;
cfg.forecast.infeasibility_ids = [partB_cfg.forecast.infeasibility_ids; "EPIDEMIC:InvalidBeta"];

cfg.forecast.base_seed = partB_cfg.run.seed;
cfg.forecast.seed_reference_date = datetime(2020, 5, 25);
cfg.forecast.seed_policy = "Every model and candidate at a forecast origin uses residual-resampling seed base_seed + 1 + days(origin_date - seed_reference_date).";

%% 7. Forecast Origins
first_origin_date = cfg.reconstruction.initial_state_date + caldays(cfg.forecast.min_window);
last_origin_date = cfg.study.end_date - caldays(cfg.forecast.horizon);

cfg.forecast.origin_dates = (first_origin_date:caldays(cfg.forecast.step_size):last_origin_date).';
cfg.calibration.origin_dates = cfg.forecast.origin_dates(cfg.forecast.origin_dates + caldays(cfg.forecast.horizon) <= cfg.study.calibration_end_date);

post_calibration_dates = cfg.forecast.origin_dates(cfg.forecast.origin_dates > cfg.study.calibration_end_date);

%% 8. Output Paths
cfg.output.prepared_artifact_dir = fullfile(repoRoot, "data", "partC", "prepared");
cfg.output.prepared_artifact_path = fullfile(cfg.output.prepared_artifact_dir, "partC_01_prepared_data.mat");

cfg.output.root_dir = fullfile(repoRoot, "results", "partC");
cfg.output.model_selection_dir = fullfile(cfg.output.root_dir, "model_selection");
cfg.output.forecast_dir = fullfile(cfg.output.root_dir, "forecasts");
cfg.output.forecast_artifact_path = fullfile(cfg.output.forecast_dir, "partC_03_evaluation_forecasts.mat");
cfg.output.evaluation_dir = fullfile(cfg.output.root_dir, "evaluation");
cfg.output.evaluation_artifact_path = fullfile(cfg.output.evaluation_dir, "partC_04_evaluation_results.mat");
cfg.output.table_dir = fullfile(cfg.output.root_dir, "tables");
cfg.output.fig_dir = fullfile(cfg.output.root_dir, "figures");

%% 9. Model-Order Selection
[na, nb, nk] = ndgrid(1:14, 1:2, 1:2);
arx_grid = [na(:), nb(:), nk(:)];
arx_grid = arx_grid(arx_grid(:, 1) >= arx_grid(:, 3) + arx_grid(:, 2) - 1, :);

cfg.selection.tolerance = 0.05;
cfg.selection.families = struct("family_id", {"hybrid_AR"; "hybrid_ARX"; "direct_AR"}, "model_type", {"AR"; "ARX"; "AR"}, "exo_mode", {"None"; "I"; "None"}, "forecast_quantity", {"reproduction_number"; "reproduction_number"; "reported_incidence"}, "score_name", {"WIS"; "WIS"; "MAE"}, "candidate_grid", {(1:14).'; arx_grid; (1:14).'}, "transferred_artifact_path", {partB_cfg.partB.ar.selection_artifact; partB_cfg.partB.arx.selection_artifact; ""}, "selection_artifact_path", {fullfile(cfg.output.model_selection_dir, "partC_02_local_orders_hybrid_AR.mat"); fullfile(cfg.output.model_selection_dir, "partC_02_local_orders_hybrid_ARX.mat"); fullfile(cfg.output.model_selection_dir, "partC_02_local_orders_direct_AR.mat")});

%% 10. Forecast Methods and Assessments
cfg.evaluation.week_length = 7;
cfg.evaluation.assessments = struct("assessment_id", {"full_period"; "post_calibration"}, "assessment_name", {"Full empirical assessment"; "Post-calibration assessment"}, "origin_dates", {cfg.forecast.origin_dates; post_calibration_dates});

cfg.evaluation.methods = struct("method_id", {"hybrid_AR_transferred"; "hybrid_ARX_transferred"; "hybrid_AR_selected"; "hybrid_ARX_selected"; "daily_persistence"; "weekly_persistence"; "seasonal_naive"; "direct_AR"}, "method_name", {"Hybrid AR, transferred order"; "Hybrid ARX, transferred order"; "Hybrid AR, empirically selected order"; "Hybrid ARX, empirically selected order"; "Daily persistence"; "Weekly-average persistence"; "Seasonal-naive incidence"; "Direct incidence AR"}, "forecast_type", {"hybrid"; "hybrid"; "hybrid"; "hybrid"; "persistence"; "persistence"; "direct"; "direct"}, "family_id", {"hybrid_AR"; "hybrid_ARX"; "hybrid_AR"; "hybrid_ARX"; ""; ""; ""; "direct_AR"}, "order_source", {"transferred"; "transferred"; "selected"; "selected"; ""; ""; ""; "selected"}, "first_origin_date", {first_origin_date; first_origin_date; post_calibration_dates(1); post_calibration_dates(1); first_origin_date; first_origin_date; first_origin_date; post_calibration_dates(1)});

%% 11. Paired Comparisons
cfg.comparisons = ["forecasting_reference", "hybrid_AR_transferred", "daily_persistence"; "forecasting_reference", "hybrid_ARX_transferred", "daily_persistence"; "forecasting_reference", "hybrid_AR_selected", "daily_persistence"; "forecasting_reference", "hybrid_ARX_selected", "daily_persistence"; "forecasting_reference", "hybrid_AR_transferred", "weekly_persistence"; "forecasting_reference", "hybrid_ARX_transferred", "weekly_persistence"; "forecasting_reference", "hybrid_AR_selected", "weekly_persistence"; "forecasting_reference", "hybrid_ARX_selected", "weekly_persistence"; "forecasting_reference", "hybrid_AR_transferred", "seasonal_naive"; "forecasting_reference", "hybrid_ARX_transferred", "seasonal_naive"; "forecasting_reference", "hybrid_AR_selected", "seasonal_naive"; "forecasting_reference", "hybrid_ARX_selected", "seasonal_naive"; "forecasting_reference", "hybrid_AR_transferred", "direct_AR"; "forecasting_reference", "hybrid_ARX_transferred", "direct_AR"; "forecasting_reference", "hybrid_AR_selected", "direct_AR"; "forecasting_reference", "hybrid_ARX_selected", "direct_AR"; "model_family", "hybrid_ARX_transferred", "hybrid_AR_transferred"; "model_family", "hybrid_ARX_selected", "hybrid_AR_selected"; "model_order", "hybrid_AR_selected", "hybrid_AR_transferred"; "model_order", "hybrid_ARX_selected", "hybrid_ARX_transferred"];

%% 12. Visualization
cfg.visualization.fixed_leads = [7; 14];

%% 13. Artifact Provenance Snapshots
cfg.snapshot.preparation = struct("source", rmfield(cfg.source, "file"), "study", cfg.study, "sirs", cfg.sirs, "observation", cfg.observation, "reconstruction", cfg.reconstruction);
cfg.snapshot.selection = struct("preparation", cfg.snapshot.preparation, "forecast", cfg.forecast, "calibration", cfg.calibration, "tolerance", cfg.selection.tolerance);
cfg.snapshot.forecasting = struct("preparation", cfg.snapshot.preparation, "forecast", cfg.forecast, "evaluation", cfg.evaluation);

end
