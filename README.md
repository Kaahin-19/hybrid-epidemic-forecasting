# Hybrid Epidemic Forecasting

This repository contains a MATLAB framework that combines mechanistic SIR models with statistical time-series methods to infer and forecast the effective reproduction number ($R_t$). The project evaluates whether forecasting $R_t$ improves short-term epidemic predictions relative to holding the latest available $R_t$ estimate constant.

---

## Project Progress

The implementation is divided into three major phases as outlined in the project plan.

| Phase      | Scope / Description                 | Current Status | Last Revised | Supervisor Validated | Validation Date |
| :--------- | :---------------------------------- | :------------- | :----------- | :------------------- | :-------------- |
| **Part A** | Reproduction-Number Model Design    | Completed      | 2026-11-17   | [ ] Pending          | -               |
| **Part B** | Synthetic Epidemic Forecasting      | Completed      | 2026-11-18   | [ ] Pending          | -               |
| **Part C** | Real-Data Application               | Completed      | 2026-10-12   | [ ] Pending          | -               |

---

## Directory Structure

* **`config/`**: Stores central configuration functions for Part A synthetic model design, Part B infectious-population forecasting, and Part C real-data adaptation.
* **`data/`**: Contains the Part A development, refinement, and assessment SIRS datasets under `data/partA/`, synthetic truth, incidence observations, and historical estimates under `data/partB/`, and WHO COVID-19 raw inputs and dataset provenance metadata under `data/partC/raw/` with prepared real-data artifacts under `data/partC/prepared/`.
* **`docs/`**: Contains the computational provenance record of the retained experimental results and figures.
* **`results/`**: Stores generated outputs, with Part A artifacts under `results/partA/` including `model_selection/`, `forecasts/`, `evaluation/`, `figures/`, `tables/`, and `logs/`; Part B artifacts include `forecasts/`, `evaluation/`, `figures/`, `tables/`, and `logs/`; Part C artifacts additionally include local model selections under `results/partC/model_selection/`.
* **`scripts/`**: Contains high-level execution scripts, with the five-stage Part A pipeline under `scripts/partA/`, the four-stage Part B pipeline under `scripts/partB/`, and the five-stage Part C pipeline under `scripts/partC/`.
* **`src/`**: Core functional modules, separated into `scenarios/` (prescribed $R_t$ signal generation), `epidemic/` (SIRS/SEIRS stepping, incidence-based inversion, renewal estimation, and state reconstruction), `forecasting/` (expanding-window construction and bootstrap forecasting), `scoring/` (forecast metrics and diagnostics), and `visualization/` (reusable plotting and styling helpers).

---

## Active Files Summary

### Root & Configuration

* **`startup.m`**: Adds the project configuration, scripts, and source folders to the MATLAB path and creates the directories used by Parts A, B and C.
* **`run_partA_pipeline.sh`**: Orchestrates the Part A synthetic-validation pipeline for the selected model/input combinations and writes artifacts under `data/partA/` and `results/partA/`.
* **`run_partB_pipeline.sh`**: Orchestrates the Part B infectious-population forecasting pipeline using the Part A-selected AR/None and ARX/I configurations and writes artifacts under `data/partB/` and `results/partB/`.
* **`run_partC_pipeline.sh`**: Verifies the WHO dataset integrity, records dataset and execution provenance, and orchestrates the five-stage Part C Swedish COVID-19 real-data adaptation pipeline, writing artifacts under `data/partC/` and `results/partC/`.
* **`config/partA_config.m`**: Defines the Part A synthetic scenarios, SIRS parameters, dataset design, model configurations, forecasting and selection protocols, and output settings.
* **`config/partB_config.m`**: Extends the Part A configuration with the Part B robustness conditions, SEIR/SEIRS truth parameters, historical-estimation settings, forecast methods, evaluation sets, and output settings.
* **`config/partC_config.m`**: Defines the Part C data source, study period, $R_t$ estimation, state reconstruction, local selection, held-out forecasting, evaluation, and output settings.

### Documentation

* **`docs/computational-provenance.md`**: Records the executions, source revisions, computational environment and external data behind the retained results and figures, and the extent to which they can be reconstructed.

### Execution Scripts

* **`scripts/partA/partA_01_generate_truth.m`**: Generates or reuses the development, refinement, and assessment SIRS trajectories and lists them in a dataset manifest.
* **`scripts/partA/partA_02_select_hyperparameters.m`**: Selects the hyperparameters of one model/input combination through preliminary identification, cross-scenario validation, and final refinement. Saves the selection evidence with the final configuration, or records that no candidate is feasible.
* **`scripts/partA/partA_03_run_forecasts.m`**: Generates probabilistic $R_t$ forecasts of the final configuration on the independent assessment trajectories, with corresponding SIRS infectious-population projections.
* **`scripts/partA/partA_04_evaluate_forecasts.m`**: Scores the validation and assessment forecasts against an $R_t$ persistence reference, evaluates the infectious-population projections, and exports accuracy, selection, and feasibility summaries.
* **`scripts/partA/partA_05_generate_figures.m`**: Generates the Part A thesis figures from saved dataset, forecast, and evaluation artifacts.
* **`scripts/partB/partB_01_prepare_datasets.m`**: Generates synthetic SIRS/SEIRS truth and incidence observations for each robustness condition and reconstructs historical epidemic states and $R_t$ from the observations.
* **`scripts/partB/partB_02_run_forecasts.m`**: Generates infectious-population forecasts from estimated SIRS states using persistence, exact future $R_t$ (oracle), and the Part A-selected AR/None and ARX/I models.
* **`scripts/partB/partB_03_evaluate_forecasts.m`**: Scores the infectious-population forecasts on matched forecast windows and exports accuracy, paired-comparison, degradation, and execution-support summaries.
* **`scripts/partB/partB_04_generate_figures.m`**: Generates the Part B thesis figures from saved dataset, forecast, and evaluation artifacts.
* **`scripts/partC/partC_01_prepare_data.m`**: Reads the configured WHO incidence series, estimates operational $R_t$, reconstructs causal reported-case SIRS state proxies, and saves the prepared artifact.
* **`scripts/partC/partC_02_select_local_orders.m`**: Evaluates limited AR/None and ARX/I order neighbourhoods on the calibration block and saves one local-selection artifact per configuration.
* **`scripts/partC/partC_03_run_forecasts.m`**: Generates held-out AR/None and ARX/I forecasts under global online, local online, and global fixed-fit transfer strategies.
* **`scripts/partC/partC_04_evaluate_forecasts.m`**: Scores the held-out forecasts, builds strategy and interval summaries, and exports the Part C evaluation artifact and tables.
* **`scripts/partC/partC_05_generate_figures.m`**: Generates the Part C thesis figures from prepared-data, held-out forecast, and evaluation artifacts.

### Source Code (`src/`)

#### **Scenario functions (`src/scenarios/`)**

* **`generate_rt_signal.m`**: Evaluates the prescribed periodic, seasonal, sigmoid-intervention, and multi-wave effective $R_t$ signals used by Parts A and B.

#### **Epidemic functions (`src/epidemic/`)**

* **`estimate_rt_renewal.m`**: Estimates an operational effective reproduction-number series from incidence and renewal weights.
* **`estimate_sirs_history_from_incidence.m`**: Reconstructs historical SIRS states and effective $R_t$ from daily incidence through causal numerical inversion.
* **`reconstruct_sirs_states_from_incidence.m`**: Reconstructs causal susceptible, infectious, and recovered state proxies from reported incidence.
* **`seirs_init.m`**: Prepares a reusable one-day URDME SEIRS stepper for Part B structural-mismatch truth, with optional incidence tracking.
* **`seirs_step.m`**: Advances one SEIRS realisation by one day under its effective $R_t$ driver, with optional incidence tracking.
* **`serial_interval_weights.m`**: Constructs normalized discrete lognormal serial-interval weights from configured moments.
* **`sirs_init.m`**: Prepares a reusable one-day URDME SIRS stepper for truth simulation, historical inversion, and forecasting, with optional incidence tracking.
* **`sirs_step.m`**: Advances one or multiple independent SIRS realisations by one day under their effective $R_t$ drivers, with optional incidence tracking.

#### **Forecasting functions (`src/forecasting/`)**

* **`build_forecast_windows.m`**: Builds expanding-window forecast entries with matching $R_t$, exogenous-history, SIRS-state, and truth data.
* **`forecast_closed.m`**: Fits exogenous-input ARX or state-space models and generates closed-loop bootstrap $R_t$ forecasts with SIRS feedback.
* **`forecast_open.m`**: Fits output-only AR or state-space models and generates bootstrap $R_t$ forecasts.

#### **Scoring functions (`src/scoring/`)**

* **`compute_interval_diagnostics.m`**: Computes per-horizon and per-interval coverage, width, calibration, and interval-score diagnostics.
* **`compute_point_error.m`**: Computes pointwise forecast errors together with RMSE and MAE.
* **`compute_stratified_mean.m`**: Computes the equal-stratum-weight mean of trajectory-level scores and its standard error.
* **`compute_wis.m`**: Computes per-horizon weighted interval scores and their optional components.

#### **Visualization functions (`src/visualization/`)**

* **`apply_panel_style.m`**: Applies shared thesis panel styling to caller-supplied axes.
* **`plot_distribution.m`**: Draws grouped boxchart distributions and applies shared panel styling.
* **`plot_series.m`**: Draws ordered line, interval-ribbon, and reference series and applies shared panel styling.
