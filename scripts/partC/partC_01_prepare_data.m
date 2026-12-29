%PARTC_01_PREPARE_DATA Prepare reported incidence and reconstruct the calibration history.
%
%   Description:
%       Reads the configured epidemiological CSV source and retains the daily
%       reported counts of the study period without modification. An
%       incidence-driven SIRS proxy provides the initial state, from which
%       historical SIRS states and effective Rt are reconstructed by causal
%       inversion of the SIRS model. Only the calibration period is
%       reconstructed; later counts are stored for subsequent stages.
%
%   Workflow:
%       1. Load the Part C configuration.
%       2. Read and verify the configured incidence series.
%       3. Establish the initial SIRS state.
%       4. Reconstruct the calibration history.
%       5. Save the prepared data required by downstream Part C scripts.
%
%   See also PARTC_CONFIG, PARTC_02_SELECT_LOCAL_ORDERS,
%            RECONSTRUCT_SIRS_STATES_FROM_INCIDENCE,
%            ESTIMATE_SIRS_HISTORY_FROM_INCIDENCE, SIRS_INIT.
%
% A. M. Kaahin 2026-07-27
% Modified: 2026-12-29

%% 1. Initialization
clear; close all; clc;

fprintf('=== Part C Data Preparation and Historical Reconstruction ===\n');

cfg = partC_config();

%% 2. Observed-Data Ingestion
[hash_status, hash_output] = system(sprintf('sha256sum "%s"', cfg.source.file));

if hash_status ~= 0 || ~startsWith(string(hash_output), cfg.source.sha256)
    error('PARTC_01:SourceChecksumMismatch', 'The dataset does not match the configured SHA-256 checksum: %s.', cfg.source.file);
end

import_options = detectImportOptions(cfg.source.file, 'FileType', 'text', 'VariableNamingRule', 'preserve');
import_options = setvartype(import_options, [cfg.source.date_column, cfg.source.country_column], 'string');
import_options = setvartype(import_options, cfg.source.incidence_column, 'double');

source_table = readtable(cfg.source.file, import_options);
source_table = source_table(source_table.(cfg.source.country_column) == cfg.source.country_code, :);
source_dates = datetime(source_table.(cfg.source.date_column), 'InputFormat', cfg.source.date_format);

in_study = source_dates >= cfg.study.start_date & source_dates <= cfg.study.end_date;
dates = source_dates(in_study);
incidence_reported = source_table.(cfg.source.incidence_column)(in_study);

if ~isequal(dates, (cfg.study.start_date:caldays(1):cfg.study.end_date).')
    error('PARTC_01:IncompleteStudyPeriod', 'The source series must contain exactly one chronological observation per day from %s through %s.', string(cfg.study.start_date), string(cfg.study.end_date));
end

if any(~isfinite(incidence_reported) | incidence_reported <= 0 | incidence_reported ~= round(incidence_reported))
    error('PARTC_01:InvalidStudyIncidence', 'Study-period incidence must consist of positive integer counts.');
end

fprintf('%s study period: %s to %s (%d days)\n', cfg.source.series_name, string(dates(1)), string(dates(end)), numel(dates));

%% 3. Initial State
in_initialisation = dates <= cfg.reconstruction.initial_state_date;

initialisation = struct();
initialisation.dates = dates(in_initialisation);
[initialisation.S, initialisation.I, initialisation.R_removed] = reconstruct_sirs_states_from_incidence(incidence_reported(in_initialisation), cfg.reconstruction.proxy);

initial_state = [initialisation.S(end); initialisation.I(end); initialisation.R_removed(end)];

fprintf('Initial state on %s: S = %.6f, I = %.6f, R = %.6f\n', string(initialisation.dates(end)), initial_state);

%% 4. Calibration Reconstruction
in_calibration = dates >= cfg.reconstruction.initial_state_date & dates <= cfg.study.calibration_end_date;
incidence_scaled = incidence_reported(in_calibration) / (cfg.observation.reference_population * cfg.observation.reporting_fraction) * cfg.sirs.pop_size;

stepper = sirs_init(cfg.sirs, struct('solver', 'uds', 'seed', cfg.forecast.base_seed), true);

calibration = estimate_sirs_history_from_incidence([NaN; incidence_scaled(2:end)], initial_state, stepper, cfg.reconstruction.inversion);
calibration.dates = dates(in_calibration);
calibration.incidence_scaled = incidence_scaled;

fprintf('Reconstructed %s to %s: %d of %d transitions completed, %d valid Rt estimates\n', string(calibration.dates(1)), string(calibration.dates(end)), nnz(calibration.state_valid_mask) - 1, numel(calibration.dates) - 1, nnz(calibration.rt_valid_mask));
fprintf('Largest incidence residual: %.4f reported cases\n', max(abs(calibration.inversion_residual)) * cfg.observation.cases_per_model_person);

if ~isnan(calibration.failure_idx)
    fprintf('Reconstruction stopped on %s: %s\n', string(calibration.dates(calibration.failure_idx)), calibration.failure_message);
end

%% 5. Persistence
artifact = struct();
artifact.series_name = cfg.source.series_name;
artifact.dates = dates;
artifact.incidence_reported = incidence_reported;
artifact.initialisation = initialisation;
artifact.initial_state = initial_state;
artifact.calibration = calibration;
artifact.snapshot = cfg.snapshot.preparation;
artifact.created = string(datetime('now', 'Format', 'yyyy-MM-dd HH:mm:ss'));

save(cfg.output.prepared_artifact_path, '-struct', 'artifact');

fprintf('Prepared artifact saved to: %s\n', cfg.output.prepared_artifact_path);
fprintf('=== Part C Data Preparation and Historical Reconstruction Complete ===\n\n');
