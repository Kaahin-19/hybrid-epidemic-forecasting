#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$SCRIPT_DIR"
MATLAB_BIN="${MATLAB_BIN:-/home/kaahin/MATLAB/R2025b/bin/matlab}"
LOG_ROOT="$REPO_ROOT/results/partC/logs"
WHO_DATASET_FILE="$REPO_ROOT/data/partC/raw/WHO-COVID-19-global-daily-data.csv"
WHO_METADATA_FILE="$REPO_ROOT/data/partC/raw/dataset_metadata.txt"
CONFIGURED_SOURCE_LINE='cfg.source.file = fullfile(repoRoot, "data", "partC", "raw", "WHO-COVID-19-global-daily-data.csv");'
WHO_DATASET_SHA256=""
RUN_ID=""
RUN_LOG_DIR=""
PIPELINE_LOG=""
MANIFEST_FILE=""
PIPELINE_STARTED_AT=""
PIPELINE_STARTED_EPOCH=""

show_help() {
  cat <<'EOF'
Usage:
  ./run_partC_pipeline.sh
  ./run_partC_pipeline.sh --fresh
  ./run_partC_pipeline.sh --help

Description:
  Runs the Part C empirical forecasting pipeline:

    1. scripts/partC/partC_01_prepare_data.m
    2. scripts/partC/partC_02_select_local_orders.m
    3. scripts/partC/partC_03_run_forecasts.m
    4. scripts/partC/partC_04_evaluate_forecasts.m
    5. scripts/partC/partC_05_generate_figures.m

  The pipeline prepares the Swedish WHO COVID-19 incidence series and
  reconstructs the SIRS states and effective Rt of the calibration period by
  causal inversion, and selects empirical model orders at the weekly origins
  of the calibration period, independently of the orders transferred from
  Part A. It then forecasts at weekly origins with expanding estimation
  windows: the transferred-order hybrid models and the calibration-free
  references over the full period, and the models of empirically selected
  order after the calibration period. The forecasts are evaluated against
  reported incidence and reconstructed Rt, separately for the full period and
  for the matched post-calibration origins, and the Part C figures are
  generated. Each stage reads the artifacts saved by the preceding stages, and
  the pipeline stops at the first failed stage.

  The pipeline expects the WHO dataset and its provenance metadata:
    data/partC/raw/WHO-COVID-19-global-daily-data.csv
    data/partC/raw/dataset_metadata.txt

  Before any other step, including --fresh cleanup, the pipeline confirms
  that config/partC_config.m reads this CSV and that the SHA-256 of the CSV
  equals the checksum recorded in the metadata. If the CSV or metadata is
  missing, or the checksums differ, the pipeline stops without changing
  anything. The pipeline never downloads or replaces the dataset.

  Each invocation creates a timestamped run folder under:
    results/partC/logs/<run_id>/

  The folder contains run metadata, the pipeline log, per-stage MATLAB logs,
  and a manifest file. The run metadata includes the dataset metadata and the
  verified checksum.

  The terminal reports stage starts and outcomes. Full MATLAB output is
  recorded in the stage logs.

Options:
  --fresh     Clear the generated Part C prepared data and all Part C results,
              including model selections and earlier logs, before execution.
              The WHO CSV and dataset metadata under data/partC/raw/ are
              preserved.
  --help, -h  Show this help message.
EOF
}

die() {
  printf 'Error: %s\n' "$1" >&2
  exit 1
}

timestamp_now() {
  date '+%Y-%m-%d %H:%M:%S'
}

log_status() {
  local message="$1"
  local line="[$(timestamp_now)] $message"

  if [[ -n "${PIPELINE_LOG:-}" ]]; then
    printf '%s\n' "$line" >> "$PIPELINE_LOG"
  fi
}

format_duration() {
  local total_secs="$1"
  local hours=$(( total_secs / 3600 ))
  local minutes=$(( (total_secs % 3600) / 60 ))
  local seconds=$(( total_secs % 60 ))

  if (( hours > 0 )); then
    printf '%dh %02dm %02ds' "$hours" "$minutes" "$seconds"
  elif (( minutes > 0 )); then
    printf '%dm %02ds' "$minutes" "$seconds"
  else
    printf '%ds' "$seconds"
  fi
}

# Prints Git provenance for the launch state. Called before --fresh so the
# tracked Part C artifacts it deletes do not appear as working-tree changes.
capture_git_provenance() {
  local git_status
  local source_changes

  if ! git -C "$REPO_ROOT" rev-parse --git-dir >/dev/null 2>&1; then
    printf 'Git metadata unavailable: %s is not a readable Git work tree.\n' "$REPO_ROOT"
    return 0
  fi

  git_status="$(git -C "$REPO_ROOT" status --porcelain 2>/dev/null || true)"
  source_changes="$(printf '%s\n' "$git_status" | grep -Ev '^.. (data|results)/|^$' || true)"

  printf 'Commit: %s\n' "$(git -C "$REPO_ROOT" rev-parse HEAD 2>/dev/null || printf 'unavailable')"
  printf 'Branch: %s\n' "$(git -C "$REPO_ROOT" symbolic-ref --short -q HEAD || printf 'detached HEAD')"

  if [[ -z "$git_status" ]]; then
    printf 'Working tree: clean\n'
  else
    printf 'Working tree: modified\n'
  fi

  if [[ -n "$source_changes" ]]; then
    printf 'WARNING: uncommitted changes outside data/ and results/; the run cannot be reconstructed exactly from the commit alone.\n'
  fi

  printf '\nModified and untracked files (git status --porcelain):\n%s\n' "${git_status:-(none)}"
  printf '\nSubmodules (git submodule status; leading + = checkout differs from recorded commit, - = not initialised):\n%s\n' \
    "$(git -C "$REPO_ROOT" submodule status --recursive 2>/dev/null || printf 'unavailable')"
}

# Prints the Linux distribution from os-release without sourcing the file.
# /usr/lib/os-release is the fallback defined by the os-release specification.
capture_os_release() {
  local os_release=""
  local candidate
  local key
  local value

  for candidate in /etc/os-release /usr/lib/os-release; do
    if [[ -r "$candidate" ]]; then
      os_release="$candidate"
      break
    fi
  done

  if [[ -z "$os_release" ]]; then
    printf 'os-release: unavailable (neither /etc/os-release nor /usr/lib/os-release is readable)\n'
    return 0
  fi

  printf 'Source: %s\n' "$os_release"
  for key in PRETTY_NAME NAME VERSION VERSION_ID ID; do
    value="$(sed -n "/^${key}=/{s/^${key}=//p;q;}" "$os_release")"
    value="${value#[\"\']}"
    value="${value%[\"\']}"
    printf '%s: %s\n' "$key" "${value:-unavailable}"
  done
}

initialize_run_logging() {
  RUN_ID="$(date '+%Y%m%d_%H%M%S')"
  RUN_LOG_DIR="$LOG_ROOT/$RUN_ID"
  PIPELINE_LOG="$RUN_LOG_DIR/pipeline.log"
  MANIFEST_FILE="$RUN_LOG_DIR/manifest.tsv"

  mkdir -p "$RUN_LOG_DIR"
  : > "$PIPELINE_LOG"
  printf 'Timestamp\tStep\tStatus\tLogFile\tDetails\n' > "$MANIFEST_FILE"
}

append_manifest() {
  local step_name="$1"
  local status="$2"
  local log_path="$3"
  local details="${4:-}"

  printf '%s\t%s\t%s\t%s\t%s\n' \
    "$(timestamp_now)" \
    "$step_name" \
    "$status" \
    "$log_path" \
    "$details" >> "$MANIFEST_FILE"
}

# Checks that the Part C configuration reads the retained WHO CSV and that the
# CSV matches the SHA-256 recorded in its dataset metadata.
# Called before --fresh so a failed check leaves all Part C artifacts intact.
verify_who_dataset() {
  local recorded_sha256

  [[ -f "$WHO_DATASET_FILE" ]] \
    || die "WHO dataset not found: $WHO_DATASET_FILE"
  [[ -f "$WHO_METADATA_FILE" ]] \
    || die "Dataset metadata not found: $WHO_METADATA_FILE"
  grep -qxF "$CONFIGURED_SOURCE_LINE" "$REPO_ROOT/config/partC_config.m" \
    || die "config/partC_config.m does not read $WHO_DATASET_FILE; the dataset verification would not cover the Part C input."

  recorded_sha256="$(sed -n 's/^SHA-256: //p' "$WHO_METADATA_FILE")"
  [[ "$recorded_sha256" =~ ^[0-9a-f]{64}$ ]] \
    || die "Dataset metadata does not record exactly one valid SHA-256 checksum: $WHO_METADATA_FILE"

  WHO_DATASET_SHA256="$(sha256sum "$WHO_DATASET_FILE" | cut -d' ' -f1)"
  [[ "$WHO_DATASET_SHA256" == "$recorded_sha256" ]] \
    || die "WHO dataset checksum mismatch: $WHO_METADATA_FILE records $recorded_sha256, but $WHO_DATASET_FILE has $WHO_DATASET_SHA256."
}

# Writes results/partC/logs/<run_id>/run_metadata.txt once per pipeline run.
write_run_metadata() {
  local git_provenance="$1"
  local metadata_file="$RUN_LOG_DIR/run_metadata.txt"
  local matlab_root
  local version_xml
  local ver_output
  local ver_exit=0

  matlab_root="$(cd "$(dirname "$(readlink -f "$MATLAB_BIN")")/.." && pwd)"
  version_xml="$matlab_root/VersionInfo.xml"

  # Run `ver` outside the repository so MATLAB does not auto-run startup.m.
  ver_output="$(cd "$RUN_LOG_DIR" && "$MATLAB_BIN" -batch "ver" 2>&1)" || ver_exit=$?

  {
    printf '== Execution ==\n'
    printf 'Run ID: %s\n' "$RUN_ID"
    printf 'Started: %s\n' "$PIPELINE_STARTED_AT"
    printf 'Repository: %s\n' "$REPO_ROOT"
    printf 'Command: %s\n' "$(printf '%q ' "$0" "${args[@]}")"
    printf 'Fresh (--fresh): %s\n' "$([[ "$fresh_run" -eq 1 ]] && printf 'yes' || printf 'no')"

    printf '\n== Git provenance (captured before cleanup) ==\n%s\n' "$git_provenance"

    printf '\n== Dataset provenance (verified before cleanup) ==\n'
    printf 'Dataset file: %s\n' "$WHO_DATASET_FILE"
    printf 'Metadata file: %s\n' "$WHO_METADATA_FILE"
    printf 'Verified SHA-256: %s\n' "$WHO_DATASET_SHA256"
    printf 'Integrity verification: passed (SHA-256 of the dataset file equals the recorded SHA-256)\n'
    printf '\nRecorded dataset metadata (dataset_metadata.txt):\n'
    cat "$WHO_METADATA_FILE"

    printf '\n== Operating system ==\n'
    capture_os_release

    printf '\n== MATLAB environment ==\n'
    printf 'Executable: %s\n' "$MATLAB_BIN"
    printf 'MATLAB root: %s\n' "$matlab_root"
    if [[ -f "$version_xml" ]]; then
      printf 'VersionInfo.xml release: %s\n' "$(sed -n 's:.*<release>\(.*\)</release>.*:\1:p' "$version_xml")"
      printf 'VersionInfo.xml version: %s\n' "$(sed -n 's:.*<version>\(.*\)</version>.*:\1:p' "$version_xml")"
      printf 'VersionInfo.xml update: %s\n' "$(sed -n 's:.*<description>\(.*\)</description>.*:\1:p' "$version_xml")"
    else
      printf 'VersionInfo.xml: unavailable (%s not found)\n' "$version_xml"
    fi

    if [[ "$ver_exit" -eq 0 ]]; then
      printf '\nInstalled products (MATLAB ver; license number omitted):\n'
      printf '%s\n' "$ver_output" | grep -v 'License Number' || true
    else
      printf '\nMATLAB ver unavailable (exit %d).\n' "$ver_exit"
    fi
  } > "$metadata_file"
}

remove_partC_contents() {
  printf 'Clearing generated Part C prepared data and result artifacts...\n'

  rm -rf \
    "$REPO_ROOT/data/partC/prepared" \
    "$REPO_ROOT/results/partC"
}

run_matlab_script() {
  local stage_index="$1"
  local step_name="$2"
  local label="$3"
  local description="$4"
  local log_path="$RUN_LOG_DIR/${step_name}.log"

  local matlab_code
  local start_epoch
  local elapsed_secs
  local exit_code

  matlab_code="addpath(genpath('third_party')); startup; ${step_name};"

  log_status "Starting ${description}"
  append_manifest "$step_name" "started" "$log_path" "$description"

  start_epoch="$(date +%s)"
  printf '[%d/5] %s\n' "$stage_index" "$label"

  if "$MATLAB_BIN" -batch "$matlab_code" > "$log_path" 2>&1; then
    elapsed_secs=$(( $(date +%s) - start_epoch ))
    printf '  completed (%s)\n' "$(format_duration "$elapsed_secs")"
    log_status "Completed ${description} in ${elapsed_secs}s"
    append_manifest "$step_name" "completed" "$log_path" "${elapsed_secs}s"
  else
    exit_code=$?
    elapsed_secs=$(( $(date +%s) - start_epoch ))
    log_status "Failed ${description} after ${elapsed_secs}s (exit ${exit_code}). Log: ${log_path}"
    append_manifest "$step_name" "failed" "$log_path" "exit=${exit_code}; elapsed=${elapsed_secs}s"

    printf '\nPipeline failed.\n'
    printf 'Finished: %s\n' "$(timestamp_now)"
    printf 'Log: %s\n' "$log_path"
    printf '\nLast log lines:\n' >&2
    tail -n 30 "$log_path" >&2 || true

    return "$exit_code"
  fi
}

fresh_run=0
args=("$@")

while [[ "$#" -gt 0 ]]; do
  case "$1" in
    --fresh)
      fresh_run=1
      ;;

    --help|-h)
      show_help
      exit 0
      ;;

    *)
      die "Unknown argument: $1. Use --help for usage."
      ;;
  esac

  shift
done

if [[ ! -f "$REPO_ROOT/startup.m" ]] || [[ ! -d "$REPO_ROOT/scripts" ]]; then
  die "Run this script from the repository root: $REPO_ROOT"
fi

[[ -x "$MATLAB_BIN" ]] || die "MATLAB binary not found or not executable: $MATLAB_BIN"

verify_who_dataset

GIT_PROVENANCE="$(capture_git_provenance)"

cd "$REPO_ROOT"

if [[ "$fresh_run" -eq 1 ]]; then
  remove_partC_contents
fi

initialize_run_logging

PIPELINE_STARTED_AT="$(timestamp_now)"
PIPELINE_STARTED_EPOCH="$(date +%s)"

log_status "Run ID: ${RUN_ID}"
log_status "Running Part C empirical forecasting pipeline"
log_status "Pipeline started"

printf 'Part C empirical forecasting pipeline\n'
printf 'Run: %s\n' "$RUN_ID"
printf 'Started: %s\n' "$PIPELINE_STARTED_AT"
printf 'Metadata: results/partC/logs/%s/run_metadata.txt\n\n' "$RUN_ID"
write_run_metadata "$GIT_PROVENANCE"

run_matlab_script \
  1 \
  "partC_01_prepare_data" \
  "Prepare data and calibration history" \
  "Preparing Part C data and calibration history"

run_matlab_script \
  2 \
  "partC_02_select_local_orders" \
  "Select empirical model orders" \
  "Selecting Part C empirical model orders"

run_matlab_script \
  3 \
  "partC_03_run_forecasts" \
  "Generate weekly forecasts" \
  "Generating Part C weekly forecasts"

run_matlab_script \
  4 \
  "partC_04_evaluate_forecasts" \
  "Evaluate forecasts" \
  "Evaluating Part C forecasts"

run_matlab_script \
  5 \
  "partC_05_generate_figures" \
  "Generate figures" \
  "Generating Part C figures"

PIPELINE_FINISHED_AT="$(timestamp_now)"
PIPELINE_ELAPSED_SECS=$(( $(date +%s) - PIPELINE_STARTED_EPOCH ))

log_status "Part C empirical forecasting pipeline completed successfully in ${PIPELINE_ELAPSED_SECS}s"
log_status "Figures generated under: $REPO_ROOT/results/partC/figures"
log_status "Run logs saved to: ${RUN_LOG_DIR}"

printf '\nPipeline completed successfully.\n'
printf 'Finished: %s\n\n' "$PIPELINE_FINISHED_AT"
printf 'Figures: results/partC/figures\n'
printf 'Logs:    results/partC/logs/%s\n' "$RUN_ID"
