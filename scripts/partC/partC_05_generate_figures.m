%PARTC_05_GENERATE_FIGURES Generate the Part C empirical forecasting figures.
%
%   Description:
%       Exports the Part C thesis figures from the saved preparation, forecast,
%       and evaluation artifacts. The figures show the reported incidence with
%       the reconstructed effective Rt and, separately for the full empirical
%       and the post-calibration assessment, the forecast errors by lead on
%       common matched origins and the incidence forecasts issued a fixed number
%       of days ahead. Unavailable forecasts are left as gaps.
%
%   Workflow:
%       1. Initialize the configuration and shared styling.
%       2. Load the saved artifacts.
%       3. Generate the figures.
%
%   See also PARTC_CONFIG, PARTC_04_EVALUATE_FORECASTS, PLOT_SERIES,
%            APPLY_PANEL_STYLE.
%
% A. M. Kaahin 2026-08-06
% Modified: 2026-12-29

%% 1. Initialization
clear; close all; clc;

fprintf('=== Part C Figure Generation ===\n');

cfg = partC_config();
style = local_style();

%% 2. Saved Artifacts
prepared = load(cfg.output.prepared_artifact_path, 'dates', 'incidence_reported');
artifact = load(cfg.output.forecast_artifact_path, 'target_dates', 'forecasts', 'targets', 'history');
evaluation = load(cfg.output.evaluation_artifact_path, 'support', 'tables');
methods = local_method_style([artifact.forecasts.method_id].', [artifact.forecasts.method_name].');

%% 3. Figures
local_figure_history(prepared, artifact.history, evaluation.support.origin_dates(1), cfg.study, style, fullfile(cfg.output.fig_dir, 'partC_05_empirical_history.pdf'));

for assessment = evaluation.support.assessments.'
    if any(assessment.incidence_common) && any(assessment.rt_common)
        local_figure_lead_errors(evaluation.tables, assessment.assessment_id, methods, style, fullfile(cfg.output.fig_dir, sprintf('partC_05_errors_by_lead_%s.pdf', assessment.assessment_id)));
    else
        fprintf('%s: errors by lead not drawn, no common matched origins.\n', assessment.assessment_name);
    end

    for lead = cfg.visualization.fixed_leads.'
        local_figure_fixed_lead(artifact, assessment, evaluation.support.incidence_evaluable, lead, cfg.study.calibration_end_date, methods, style, fullfile(cfg.output.fig_dir, sprintf('partC_05_incidence_forecasts_%d_days_ahead_%s.pdf', lead, assessment.assessment_id)));
    end
end

fprintf('Figures saved to: %s\n', cfg.output.fig_dir);
fprintf('=== Part C Figure Generation Complete ===\n\n');

%% 4. Local Functions
function local_figure_history(prepared, history, first_origin_date, study, style, output_path)
%LOCAL_FIGURE_HISTORY Reported incidence and reconstructed effective Rt over the study period.
fig = figure('Visible', 'off', 'Units', 'centimeters', 'Position', [2, 2, 17.0, 11.0], 'Color', 'w');
tl = tiledlayout(fig, 2, 1, 'Padding', 'compact', 'TileSpacing', 'compact');

incidence = local_series(prepared.dates, prepared.incidence_reported, [0, 0, 0], style);
Rt = local_series(history.dates, history.Rt, [0.000, 0.447, 0.698], style);
threshold = local_series([study.start_date; study.end_date], [1; 1], [0.3, 0.3, 0.3], style);
threshold.type = "reference";
threshold.line_style = "--";
threshold.line_width = 0.8;

panels = {incidence, [threshold; Rt]};
y_labels = ["Reported cases per day", "Reconstructed {\itR}_t"];

for p = 1:numel(panels)
    ax = nexttile(tl);
    plot_series(ax, struct('series', panels{p}, 'style', local_panel_style("", y_labels(p), style)));
    xlim(ax, [study.start_date, study.end_date]);
    ylim(ax, [0, 1.15 * max(panels{p}(end).y)]);
    ax.YAxis.Exponent = 0;
    xticks(ax, datetime(2020, 4, 1):calmonths(2):study.end_date);
    xtickformat(ax, 'MMM yyyy');
    xline(ax, [first_origin_date, study.calibration_end_date], ':', 'Color', [0.3, 0.3, 0.3], 'LineWidth', 1.0, 'HandleVisibility', 'off');
    local_period_label(ax, study.start_date, first_origin_date, "Initial history", style);
    local_period_label(ax, first_origin_date, study.calibration_end_date, "Calibration period", style);
    local_period_label(ax, study.calibration_end_date, study.end_date, "Post-calibration period", style);
end

exportgraphics(fig, output_path, 'ContentType', 'vector');
close(fig);
end

function local_period_label(ax, first_date, last_date, label, style)
%LOCAL_PERIOD_LABEL Centre a period name at the top of its part of the date axis.
y_limits = ylim(ax);
text(ax, first_date + (last_date - first_date) / 2, y_limits(2) - 0.03 * diff(y_limits), label, 'HorizontalAlignment', 'center', 'VerticalAlignment', 'top', 'FontName', style.font_name, 'FontSize', style.tick_font_size, 'Color', [0.3, 0.3, 0.3]);
end

function local_figure_lead_errors(tables, assessment_id, methods, style, output_path)
%LOCAL_FIGURE_LEAD_ERRORS Incidence MAE and effective-Rt WIS by lead on the common matched origins of one assessment.
fig = figure('Visible', 'off', 'Units', 'centimeters', 'Position', [2, 2, 17.0, 10.0], 'Color', 'w');
tl = tiledlayout(fig, 1, 2, 'Padding', 'compact', 'TileSpacing', 'compact');

panels = struct('rows', {tables.daily_incidence_by_lead, tables.reproduction_number_by_lead}, 'metric', {"MAE", "WIS"}, 'title', {"Reported incidence", "Reconstructed {\itR}_t"}, 'y_label', {"MAE (cases per day, log scale)", "Mean WIS (log scale)"});

for p = 1:numel(panels)
    ax = nexttile(tl);
    rows = panels(p).rows(panels(p).rows.Assessment == assessment_id & panels(p).rows.Population == "common_matched", :);
    drawn = find(ismember([methods.method_id], unique(rows.Method)));
    series = repmat(local_series_template(), numel(drawn), 1);

    for k = 1:numel(drawn)
        method = methods(drawn(k));
        method_rows = sortrows(rows(rows.Method == method.method_id, :), 'Lead');
        series(k) = local_method_series(method_rows.Lead, method_rows.(panels(p).metric), method, style);
        series(k).marker = method.marker;
        series(k).marker_size = style.marker_size;
    end

    [handles, labels] = plot_series(ax, struct('series', series, 'style', local_panel_style("Forecast lead, {\ith} (days)", panels(p).y_label, style)));
    values = vertcat(series.y);
    set(ax, 'XTick', 2:2:14, 'YScale', 'log', 'YLim', [min(values) / 1.15, 1.15 * max(values)]);
    xlim(ax, [0.5, 14.5]);
    title(ax, panels(p).title, 'FontName', style.font_name, 'FontSize', style.panel_font_size, 'FontWeight', 'normal', 'Interpreter', 'tex');

    if p == 1
        lg = legend(ax, handles, labels, 'Interpreter', 'tex', 'FontName', style.font_name, 'FontSize', style.legend_font_size, 'Box', 'off', 'Orientation', 'horizontal', 'NumColumns', 2);
        lg.Layout.Tile = 'north';
    end
end

local_log_ticks(tl);
exportgraphics(fig, output_path, 'ContentType', 'vector');
close(fig);
end

function local_figure_fixed_lead(artifact, assessment, evaluable, lead, calibration_end_date, methods, style, output_path)
%LOCAL_FIGURE_FIXED_LEAD Incidence forecasts of one assessment issued a fixed number of days before every target date.
dates = artifact.target_dates(lead, assessment.origins).';
observed = artifact.targets.incidence_reported(lead, assessment.origins).';
incidence_pred = cat(3, artifact.forecasts.incidence_reported_pred);
predicted = permute(incidence_pred(lead, :, :), [2, 3, 1]);
predicted(~evaluable) = NaN;
predicted = predicted(assessment.origins, :);

is_hybrid = [artifact.forecasts.forecast_type] == "hybrid";
panels = {find(assessment.methods & is_hybrid), find(assessment.methods & ~is_hybrid)};
titles = ["Hybrid models", "Forecasting references"];
drawn = [observed; reshape(predicted(:, assessment.methods), [], 1)];
y_limits = [min(drawn) / 1.3, 1.3 * max(drawn)];

fig = figure('Visible', 'off', 'Units', 'centimeters', 'Position', [2, 2, 17.0, 15.0], 'Color', 'w');
tl = tiledlayout(fig, 2, 1, 'Padding', 'compact', 'TileSpacing', 'compact');

for p = 1:numel(panels)
    ax = nexttile(tl);
    series = repmat(local_series_template(), numel(panels{p}) + 1, 1);
    series(1) = local_series(dates, observed, [0, 0, 0], style);
    series(1).line_width = style.truth_line_width;
    series(1).label = "Reported incidence";

    for k = 1:numel(panels{p})
        m = panels{p}(k);
        series(k + 1) = local_method_series(dates, predicted(:, m), methods(m), style);
        series(k + 1).marker = methods(m).marker;
        series(k + 1).marker_size = style.fixed_lead_marker_size;
    end

    [handles, labels] = plot_series(ax, struct('series', series, 'style', local_panel_style("", "", style)));
    set(ax, 'YScale', 'log', 'YLim', y_limits);
    xlim(ax, [dates(1), dates(end)]);
    xtickformat(ax, 'MMM yyyy');
    xline(ax, calibration_end_date, ':', 'Color', [0.3, 0.3, 0.3], 'LineWidth', 1.0, 'HandleVisibility', 'off');
    legend(ax, handles, labels, 'Interpreter', 'tex', 'FontName', style.font_name, 'FontSize', style.legend_font_size, 'Box', 'off', 'Location', 'northoutside', 'Orientation', 'horizontal', 'NumColumns', 2);
    title(ax, titles(p), 'FontName', style.font_name, 'FontSize', style.panel_font_size, 'FontWeight', 'normal', 'Interpreter', 'tex');
end

xlabel(tl, "Target date", 'Interpreter', 'tex', 'FontName', style.font_name, 'FontSize', style.axis_font_size);
ylabel(tl, sprintf("Cases per day, forecast %d days ahead (log scale)", lead), 'Interpreter', 'tex', 'FontName', style.font_name, 'FontSize', style.axis_font_size);
local_log_ticks(tl);
exportgraphics(fig, output_path, 'ContentType', 'vector');
close(fig);
end

function local_log_ticks(tl)
%LOCAL_LOG_TICKS Label logarithmic axes with plain numbers at 1, 2, and 5 times the powers of ten.
candidates = reshape([1; 2; 5] * 10.^(-3:5), 1, []);

for ax = findobj(tl, 'Type', 'axes').'
    limits = ylim(ax);
    ticks = candidates(candidates >= limits(1) & candidates <= limits(2));
    set(ax, 'YTick', ticks, 'YTickLabel', compose("%g", ticks), 'YMinorTick', 'off', 'YMinorGrid', 'off');
end
end

function methods = local_method_style(method_ids, method_names)
%LOCAL_METHOD_STYLE Display name, colour, line style, and marker of every forecast method.
methods = repmat(struct('method_id', "", 'label', "", 'color', [], 'line_style', "-", 'marker', ""), numel(method_ids), 1);

for m = 1:numel(method_ids)
    switch method_ids(m)
        case "hybrid_AR_transferred"
            appearance = {[0.800, 0.475, 0.655], "--", "o"};
        case "hybrid_AR_selected"
            appearance = {[0.800, 0.475, 0.655], "-", "o"};
        case "hybrid_ARX_transferred"
            appearance = {[0.000, 0.620, 0.451], "--", "s"};
        case "hybrid_ARX_selected"
            appearance = {[0.000, 0.620, 0.451], "-", "s"};
        case "daily_persistence"
            appearance = {[0.902, 0.624, 0.000], "-", "^"};
        case "weekly_persistence"
            appearance = {[0.835, 0.369, 0.000], "-", "v"};
        case "seasonal_naive"
            appearance = {[0.337, 0.706, 0.914], "-", "d"};
        case "direct_AR"
            appearance = {[0.000, 0.447, 0.698], "-", "p"};
    end

    methods(m) = struct('method_id', method_ids(m), 'label', method_names(m), 'color', appearance{1}, 'line_style', appearance{2}, 'marker', appearance{3});
end
end

function series = local_method_series(x, y, method, style)
%LOCAL_METHOD_SERIES Line series in the fixed appearance of one forecast method.
series = local_series(x, y, method.color, style);
series.line_style = method.line_style;
series.label = method.label;
end

function series = local_series(x, y, color, style)
%LOCAL_SERIES Solid line series without a legend entry.
series = local_series_template();
series.x = x;
series.y = y;
series.color = color;
series.line_width = style.line_width;
end

function series = local_series_template()
%LOCAL_SERIES_TEMPLATE Return an empty plot-series struct.
series = struct('type', "line", 'x', [], 'y', [], 'lower', [], 'upper', [], 'color', [], 'line_style', "-", 'line_width', 1.0, 'marker', "none", 'marker_size', 4, 'face_color', [], 'face_alpha', 1, 'label', "");
end

function panel_style = local_panel_style(x_label, y_label, style)
%LOCAL_PANEL_STYLE Shared axis styling with the given axis labels.
panel_style = struct('grid', true, 'x_label', x_label, 'y_label', y_label, 'font_name', style.font_name, 'axis_font_size', style.axis_font_size, 'tick_font_size', style.tick_font_size);
end

function style = local_style()
%LOCAL_STYLE Return figure style constants using the shared palette.
style = struct();
style.font_name = "Arial";
style.axis_font_size = 9;
style.tick_font_size = 8;
style.legend_font_size = 8;
style.panel_font_size = 9;
style.line_width = 1.2;
style.truth_line_width = 1.3;
style.marker_size = 3.5;
style.fixed_lead_marker_size = 2.5;
end
