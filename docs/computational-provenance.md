# Computational Provenance

This document records which executions produced the retained numerical results
and figures of this repository, under which source revisions and computational
environment, and how far the original computational conditions can be
reconstructed. It accompanies Appendix A of the thesis *Hybrid Epidemic
Forecasting: Mechanistic SIR/SIRS Models and Time-Series Inference*.

Two kinds of information are distinguished throughout:

- **Recorded at execution:** written by the pipeline wrappers into the run
  directories under `results/partA/logs/`, `results/partB/logs/` and
  `results/partC/logs/`, or embedded in the artifacts themselves (MAT-file
  creation times, model-selection identifiers, PDF metadata).
- **Established afterwards:** determined by later inspection of the Git
  history, the retained artifacts and other records. Such findings are marked
  as established, together with their basis.

Revisions are abbreviated commits of this repository. Times are local
(CET, UTC+01:00) unless stated otherwise.

## 1. Execution records

Each execution of `run_partA_pipeline.sh`, `run_partB_pipeline.sh` or
`run_partC_pipeline.sh` creates a run directory `results/part*/logs/<run-id>/`,
named by its start time. At launch, `run_metadata.txt` records the command and
options, the selected configurations, the commit, branch and
`git status --porcelain` of this repository, the status of both submodules, and
the MATLAB release, version and installed products. `manifest.tsv`,
`pipeline.log` and one log per stage record the start, completion and duration
of each stage.

The records do not contain the contents of uncommitted source changes,
checksums of the generated artifacts or the compiler. Since commits `5f08f27`
and `1c1b2cf` (17 December 2026), the wrappers also record `PRETTY_NAME`,
`NAME`, `VERSION`, `VERSION_ID` and `ID` from `/etc/os-release`. Of the
retained runs, only the Part C run (`20261217_184515`) was executed with this
addition; the retained runs of Parts A and B record the kernel and
architecture but not the distribution.

The WHO dataset in `data/partC/raw/` is accompanied by
`data/partC/raw/dataset_metadata.txt`, which identifies its source version and
content: the source URL, the server-reported modification date (HTTP
`Last-Modified`) and ETag, the publisher MD5 checksum (`Content-MD5`, verified
at acquisition), the acquisition time, and the SHA-256 checksum and size of the
retained file. Git stores the file without line-ending conversion, so the
checksum also holds for checked-out copies. Before any cleanup or computation,
`run_partC_pipeline.sh` verifies the file against the recorded SHA-256, stops
if the dataset or its metadata is missing or inconsistent, and copies the
metadata and the verification result into `run_metadata.txt`. The retained
Part C run was executed with this verification: its `run_metadata.txt` records
the verified SHA-256 and a copy of the dataset metadata (Sections 3 and 5).

## 2. Computational environment

| Component | Value | Basis |
|---|---|---|
| MATLAB | R2025b Update 7 (25.2.0.3360999) | Recorded in every retained run and in the metadata of every retained figure |
| Toolboxes used | System Identification (`iddata`, `ar`, `arx`, `n4sid`, `ssest`, `pe`), Parallel Computing (process pool with four workers in the Part A order search; `getCurrentTask`), Statistics and Machine Learning (`poissrnd`, Part B) | Source code; `ver` output in the run metadata |
| Operating system | Ubuntu 24.04 LTS under Windows Subsystem for Linux 2, kernel `6.18.58.1-microsoft-standard-WSL2`, x86_64 | Kernel and architecture recorded in every retained run; distribution (Ubuntu 24.04.5 LTS) recorded in the Part C run and established afterwards for Parts A and B (see below) |
| Compiler of the URDME solver binaries | GCC 13.3.0 (`Ubuntu 13.3.0-6ubuntu2~24.04.1`) | Compiler string in the binaries under `build/urdme/` |
| Submodules | `third_party/urdme` at `f75526c` (tag `v1.5`), `third_party/stenglib` at `4e0183b` | Recorded in every retained run; `.gitmodules` |

The retained runs of Parts A and B record only the WSL2 kernel. Their
distribution was established on 17 December 2026 from the system itself:
`/etc/os-release` identifies Ubuntu 24.04.5 LTS, whose `base-files` package
(13ubuntu10.5) was installed on 11 October 2026 and not changed during the
execution period (26 November to 14 December 2026); the package history shows
only 24.04 updates in that period and no distribution upgrade. The compiler
string of the solver binaries agrees with this.

## 3. Retained experimental runs

| Part | Run | Started | Recorded revision | Working tree | Retained outputs | Outputs committed in |
|---|---|---|---|---|---|---|
| A | `20261126_100659` | 2026-11-26 10:06 | `048bb5d` | clean | The 36 synthetic trajectories and manifest in `data/partA/`, reused by all later Part A runs | `53d59af` |
| A | `20261204_132054` | 2026-12-04 13:20 | `f00cc73` | **modified** (Section 4) | ARX with the susceptible population (ARX/S): development, refinement and handover artifacts in `results/partA/model_selection/`, transfer and assessment forecasts in `results/partA/forecasts/` | `899f32a` |
| A | `20261204_134647` | 2026-12-04 13:46 | `f00cc73` | **modified** | The same artifacts for N4SID/S and SSEST/S | `899f32a` |
| A | `20261204_144540` | 2026-12-04 14:45 | `f00cc73` | **modified** | The same artifacts for AR without mechanistic inputs (AR/None) | `899f32a` |
| A | `20261204_172622` | 2026-12-04 17:26 | `e309e3f` | clean | ARX/I, ARX/Both, N4SID/I, SSEST/I, SSEST/Both; N4SID/Both without a feasible candidate | `b634855` |
| A | `20261204_194301` | 2026-12-04 19:43 | `b634855` | clean | N4SID/None and SSEST/None; the evaluation `results/partA/evaluation/partA_04_evaluation_results.mat` and the 14 tables in `results/partA/tables/`, over all twelve configurations | `f47e4f3` |
| B | `20261204_195558` | 2026-12-04 19:55 | `f47e4f3` | clean | The 128 datasets in `data/partB/`, the forecasts in `results/partB/forecasts/`, the evaluation and the 13 tables | `eb3eb83` |
| C | `20261217_184515` (`--fresh`) | 2026-12-17 18:45 | `0645425` | clean source; dataset and its metadata not yet committed (see below) | Prepared data, local order selections, forecasts, evaluation, tables and the eight figures of `results/partC/` | `ca80b12` |

"Working tree" refers to source files; modifications confined to `data/` and
`results/` are not counted. The artifacts were matched to the runs through the
creation times in the MAT-file headers, which fall within the corresponding
stages, and through the model-selection identifiers that each Part A selection
writes into all its artifacts, the evaluation and
`results/partA/tables/partA_04_configuration_status.csv`. No numerical artifact
of Parts A, B or C has changed since the commit in the last column.

Other run directories under `results/*/logs/` belong to earlier, interrupted or
superseded executions; none of them produced a retained artifact.

**Part C source state.** At the launch of run `20261217_184515`, `git status`
recorded the working tree as modified because of two input files only: the
WHO dataset (` M data/partC/raw/WHO-COVID-19-global-daily-data.csv`) and its
new metadata (`?? data/partC/raw/dataset_metadata.txt`). No source file was
modified. The wrapper verified the dataset checksum before the `--fresh`
cleanup, and the run completed all five stages between 18:45:22 and 18:47:04.
The verified dataset and its metadata were committed together with the
generated artifacts in `ca80b12`, which contains exactly the bytes recorded in
the run metadata (Section 5).

**Superseded Part C run.** Run `20261214_041955` (executed at `94a4c0b` with
the dataset of June 2026, outputs committed in `a512b08`) was the previous
retained Part C run; its records and outputs remain in the Git history up to
`0645425`. Between `94a4c0b` and `0645425`, no configuration, `src/` or
`scripts/partC/` file, `startup.m`, submodule or Part A handover artifact
changed; the other changes are the committed outputs of run
`20261214_041955`, the Part A and B figure scripts and figures, the three
pipeline wrappers, `.gitattributes` and documentation. The two runs produced
the same numerical results:

- the eight tables in `results/partC/tables/` are byte-identical;
- in the ten MAT-files (prepared data, two local order selections, six
  forecast files, evaluation), every stored variable, including the serialised
  MATLAB tables, dates and strings, is byte-identical after decompression;
  only the creation time in the file header differs;
- the eight figures render identically and have identical page content; they
  differ only in their creation date and in the object numbering of their
  embedded font subsets;
- the five stage logs are byte-identical.

**Dependencies between the parts.** Parts B and C read the orders selected in
Part A from two handover artifacts:

| Artifact | Selected order | Produced by | SHA-256 |
|---|---|---|---|
| `results/partA/model_selection/partA_02_global_hyperparameters_AR_None.mat` | 6 | `20261204_144540` (selection `20261204T144555.073_AR_None`) | `9f4342a15549e8b4baaf14fc83cdf2ee4905e1903f8fd07a103b33f495235255` |
| `results/partA/model_selection/partA_02_global_hyperparameters_ARX_I.mat` | (4, 1, 1) | `20261204_172622` (selection `20261204T172637.850_ARX_I`) | `e4b5eb7037ccb36a4ef2232c500cff99ef0dd188e681089124fea080a27104d7` |

Both selection identifiers are recorded in the Part B forecasting log of run
`20261204_195558`; Part C (`config/partC_config.m`) reads the same two files,
which were unchanged at `0645425`. The AR order used in Parts B and C therefore
comes from one of the runs described in Section 4.

## 4. Source state of the modified Part A runs

Runs `20261204_132054`, `20261204_134647` and `20261204_144540` were launched
from commit `f00cc73` with the same nine uncommitted source changes, recorded
in their metadata:

```text
 M README.md
 M config/partA_config.m
 M scripts/partA/partA_02_select_hyperparameters.m
 M scripts/partA/partA_03_run_forecasts.m
 M scripts/partC/partC_02_select_local_orders.m
 M scripts/partC/partC_03_run_forecasts.m
 M src/epidemic/sirs_step.m
 D src/epidemic/sirs_step_batch.m
 M src/forecasting/forecast_closed.m
```

The recorded commit therefore does not by itself identify the executed source.
The changes replaced the batched SIRS propagation of the ARX forecasts
(`sirs_step_batch.m` and the `sirs_batch_size` setting) with the single
propagation path of `sirs_step.m`, and removed the batch-size report from the
stage output.

**Established afterwards.** The executed source state corresponds to commit
`899f32a`, a direct child of `f00cc73` committed at 14:48:25, 23 seconds after
the last of the three runs had finished. The basis is:

1. A retained transcript of the editing session that made the changes records
   every edit applied after `f00cc73` and, at 12:14 (66 minutes before the
   first of the three runs), the working-tree difference from `f00cc73`. That
   difference lists exactly the nine files above, with the same per-file line
   counts as `git diff --stat f00cc73 899f32a`. Applying the recorded edits to
   `f00cc73` reproduces all nine files of `899f32a` byte for byte.
2. The transcript records no further edit before `899f32a` was committed, and
   the Git reflog records no operation between `f00cc73` (11:28) and `899f32a`.
3. The stage logs of the three runs print the configuration line in the format
   of `899f32a` (without the batch size printed by `f00cc73`). The MATLAB
   warning traces of run `20261204_134647` name the lines
   `forecast_closed.m:83`, `:222`, `:224` and
   `partA_02_select_hyperparameters.m:345`, which are the corresponding calls in
   `899f32a` but blank or comment lines in `f00cc73`. The development and
   refinement artifacts lack the `sirs_batch_size` field that `f00cc73` writes.

The source state at execution was not recorded by a checksum, so unrecorded
edits that were made and fully reverted between 12:14 and 14:48 cannot be
excluded; no evidence of such edits exists.

The selected orders and scores of these configurations agree with earlier runs
without source modifications (26–27 November 2026, committed in `eb17d6c`):
twelve of the fourteen Part A tables are byte-identical, and the other two
differ only in the selection identifiers and, for one unselected ARX/S
candidate, from the eleventh significant digit. This agreement supports the
results but does not establish byte-identical reproducibility.

## 5. External dataset

| Property | Value |
|---|---|
| Source | World Health Organization, statistical release *Daily frequency reporting of new COVID-19 cases and deaths by date reported to WHO*, WHO COVID-19 dashboard, <https://data.who.int/dashboards/covid19/data> |
| Download file | <https://srhdpeuwpubsa.blob.core.windows.net/whdh/COVID/WHO-COVID-19-global-daily-data.csv> |
| File | `data/partC/raw/WHO-COVID-19-global-daily-data.csv` (27 540 928 bytes, 605 281 lines, UTF-8 with byte-order mark, CRLF line endings as served) |
| SHA-256 | `a9e9174c5b2c2a75674dcd64e164f2361b7293cfc5552071ca0e8b15cba554b9` |
| Publisher MD5 | `qDhTQD+8d9trhJ8ike2dkA==` (HTTP `Content-MD5`; verified at acquisition and equal to the MD5 of the retained file) |
| Server-reported modification | 2026-12-16 10:43:54 UTC (HTTP `Last-Modified`); ETag `0x8DF5B617B22A26C` |
| Acquired | 2026-12-17 17:44:06 UTC |
| Content | Reporting dates 2020-01-04 to 2026-11-29 |
| Provenance record | `data/partC/raw/dataset_metadata.txt` (all properties above except the reporting dates); copied into `run_metadata.txt` of run `20261217_184515` |
| Repository history | Verified against the recorded SHA-256 at the launch of run `20261217_184515` (executed at `0645425`, before the file was committed) and committed in `ca80b12`; `.gitattributes` marks the file `-text`, so Git stores and checks out its bytes unchanged |
| Use | Part C selects `Country_code` `SE`, 3 March 2020 to 14 June 2021 (469 daily values), in `scripts/partC/partC_01_prepare_data.m`; the values equal `incidence_observed` in `data/partC/prepared/partC_01_prepared_data.mat` |

**Previous dataset.** The superseded run `20261214_041955` used the earlier
version of the same release, retained at
`data/partC/raw/WHO-COVID-19-global-daily-data.csv` from `ca23105` to
`0645425` (SHA-256
`1d5d65213591daed70d960950687a1f5789dd91abd8ba5070c3e22a5c7afffc1`, LF line
endings, reporting dates 2020-01-04 to 2026-05-17, server-reported
modification 4 June 2026, first committed on 5 June 2026; its acquisition time
was not recorded). The two versions agree in all 469 Swedish dates and
`New_cases` values of the study period; no row for `SE` differs between them at
any common date. Elsewhere, the later version adds 47 040 rows and revises
10 631 of the 558 240 earlier rows. The identical Swedish input explains the
identical numerical results of the two Part C runs (Section 3).

Because WHO revises previously reported values, neither file establishes which
values were available at the historical forecast origins.

## 6. Figures

The figures used in the thesis are the files below in `results/part*/figures/`;
the thesis repository holds byte-identical copies. The figures of Parts A and B
were generated by running only the figure scripts on the saved numerical
artifacts, outside the logged pipeline runs; the Part C figures were generated
by the retained Part C run. Every figure records MATLAB R2025b Update 7
(25.2.0.3360999) in its PDF metadata.

| Figures | Generated | Script and revision | Script SHA-256 (prefix) |
|---|---|---|---|
| Part A: `partA_05_rt_scenarios.pdf`; `partA_05_forecast_comparison_assessment_{AR_None,ARX_I,N4SID_None,N4SID_I}.pdf` | 2026-12-08 18:15–18:16 | `scripts/partA/partA_05_generate_figures.m` at `c62a984` | `9a97a7a12919` |
| Part A: `partA_05_coverage_summary_assessment.pdf`, `partA_05_feasibility_summary.pdf`, `partA_05_infected_projection_mae_by_horizon.pdf`, `partA_05_mean_wis_by_horizon_assessment.pdf`, `partA_05_model_wis_distribution_assessment.pdf` | 2026-12-16 19:38 | same script at `8e586d4` | `ff690a610a7b` |
| Part A: `partA_05_selection_diagnostics_development.pdf`, `partA_05_selection_diagnostics_refinement.pdf` | 2026-12-17 16:29 | same script at `951a01d` | `813f7b25979f` |
| Part B: `partB_04_mae_by_horizon_extended.pdf`, `partB_04_arx_improvement.pdf`, `partB_04_execution_support.pdf` | 2026-12-16 20:07–20:08 | `scripts/partB/partB_04_generate_figures.m` at `6573029` | `6adb78f25e95` |
| Part B: `partB_04_infectious_trajectories.pdf` | 2026-12-16 21:01 | same script at `c32cf71` | `20447ccb12f7` |
| Part C: `partC_05_data_overview.pdf`, `partC_05_sirs_proxy_states.pdf`, `partC_05_fixed_lead_forecasts_local_online.pdf`, `partC_05_performance_by_lead_time.pdf`, `partC_05_interval_diagnostics.pdf`, `partC_05_pairwise_wis_differences.pdf` | 2026-12-17 18:46–18:47 (run `20261217_184515`) | `scripts/partC/partC_05_generate_figures.m` at `0645425` | `eaaca5100aee` |

The generation times are the PDF creation times. Each figure of Parts A and B
was committed together with the script revision listed; the Part C figures
were committed in `ca80b12` with the other outputs of their run. For the generations of 16 and
17 December the script checksum was recorded when the figures were generated;
for the generation of 8 December the script state was established afterwards
from the retained transcript of that editing session, whose recorded edits
reproduce the script of `c62a984` exactly and end before the figures were
generated. The numerical artifacts read by the figure scripts have not changed
since the retained runs (Section 3).

Between successive figure versions the scripts changed only labels and
presentation (configuration, method, axis and legend labels); the plotted
quantities were not changed. Since `c62a984` the Part A script has otherwise
lost only a directory-creation statement, and its sections that draw the five
figures of 8 December are unchanged. Apart from the Part C run, the console
output of these figure generations is not retained in `results/*/logs/`.

## 7. Reconstructing the computations

- The source of every retained run is available as a commit: the recorded
  revision for the clean runs, and `899f32a` for the three runs of Section 4.
  The submodule revisions and the MATLAB release are recorded.
- Stochastic components use the fixed seeds and streams documented in
  Appendix A.5 of the thesis and in the configuration files.
- Part C has been executed twice under the same conditions apart from the
  dataset version: on 14 December 2026 at `94a4c0b` and on 17 December 2026
  at `0645425`, on the same system and with the same MATLAB release, from the
  same Swedish observations. The second run reproduced the numerical contents
  of the first exactly (Section 3). This establishes repeatability of Part C on
  this system; it does not establish byte-identical files, which differ in
  their embedded creation times, nor reproduction on other hardware, operating
  systems or MATLAB releases.
- No complete repeated execution of the retained runs of Parts A and B has
  been performed, so their exact reproduction is not established.
- `run_partC_pipeline.sh` verifies the SHA-256 of the WHO dataset against
  `data/partC/raw/dataset_metadata.txt` before any cleanup or computation and
  stops if they differ (Section 1).
- The figures can be regenerated from the saved artifacts without repeating
  simulation, model fitting, forecasting or evaluation:

  ```bash
  matlab -batch "addpath(genpath('third_party')); startup; partA_05_generate_figures"
  ```

  and likewise `partB_04_generate_figures` and `partC_05_generate_figures`.
  Regenerated files differ from the retained ones at least in their embedded
  creation times.
- Artifacts can be checked against this document with `sha256sum` and
  `git log -- <path>`.
