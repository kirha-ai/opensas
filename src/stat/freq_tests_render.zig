//! Rendering of typed FREQ results; no computation or table construction.
const std = @import("std");
const k = @import("freq_tests.zig");
const parse = @import("freq_tests_parse.zig");
const A = std.mem.Allocator;
const Out = std.ArrayList(u8);
const Error = @import("../diag.zig").Error;
const ods_marks = @import("../ods_listing.zig");
fn text(a: A, out: *Out, s: []const u8) Error!void {
    try out.appendSlice(a, s);
}
fn number(a: A, value: ?f64) Error![]const u8 {
    return if (value) |v| (if (std.math.isFinite(v)) try std.fmt.allocPrint(a, "{d:.4}", .{v}) else ".") else ".";
}
fn probability(a: A, value: ?f64) Error![]const u8 {
    return if (value) |v| (if (v < 0.0001) "<.0001" else try number(a, v)) else ".";
}
fn pad(a: A, out: *Out, s: []const u8, width: usize, right: bool) Error!void {
    const n = width - @min(width, s.len);
    if (right) try out.appendNTimes(a, ' ', n);
    try text(a, out, s);
    if (!right) try out.appendNTimes(a, ' ', n);
}
fn pair(a: A, out: *Out, label: []const u8, value: ?f64, p: bool) Error!void {
    try pad(a, out, label, 25, false);
    const rendered = if ((std.mem.eql(u8, label, "DF") or std.mem.eql(u8, label, "Cell (1,1) Frequency (F)")) and value != null) try std.fmt.allocPrint(a, "{d}", .{value.?}) else if (p) try probability(a, value) else try number(a, value);
    try pad(a, out, rendered, 9, true);
    try text(a, out, "\n");
}
pub fn sparseWarning(a: A, percent: ?u8, location: []const u8) Error![]const u8 {
    const subject = if (percent) |v| try std.fmt.allocPrint(a, "{d}% of the cells", .{v}) else "The table cells";
    return std.fmt.allocPrint(a, "{s} have expected counts less than 5{s}. Chi-Square may not be a valid test.", .{ subject, location });
}
fn warningFootnote(a: A, out: *Out, percent: ?u8, exact_comparison: bool) Error!void {
    try text(a, out, "\nWARNING: ");
    // SAS sample 34979 retains the ordinary warning. The explicit exact
    // chi-square comparison in S154 Example 47.5 qualifies it as asymptotic.
    if (!exact_comparison) {
        try text(a, out, try sparseWarning(a, percent, ""));
        try out.append(a, '\n');
        return;
    }
    const subject = if (percent) |v| try std.fmt.allocPrint(a, "{d}% of the cells", .{v}) else "The table cells";
    try text(a, out, try std.fmt.allocPrint(a, "{s} have expected counts less than 5.\n         (Asymptotic) Chi-Square may not be a valid test.", .{subject}));
    try out.append(a, '\n');
}

/// Exact p-value rows of a one-way chi-square test, already formatted with
/// the PFORMAT= of the EXACT statement.
/// `p` is null for a Monte Carlo test: the table names its p-value
/// "Asymptotic" and `estimates` follow it as the table `<name>MC`.
pub const ExactRows = struct { p: ?[]const u8, point: ?[]const u8 = null, midp: ?[]const u8 = null, estimates: []const u8 = "" };
fn oneWayTest(a: A, out: *Out, result: k.Test, exact: ?ExactRows) Error!void {
    try pair(a, out, "Chi-Square", result.statistic, false);
    try pair(a, out, "DF", result.df, false);
    const rows = exact orelse return pair(a, out, "Pr > ChiSq", result.p, true);
    // SAS 9.4 M9 lists the exact p-value in the table of the asymptotic test.
    try pair(a, out, if (rows.p == null) "Asymptotic Pr > ChiSq" else "Asymptotic Pr >  ChiSq", result.p, true);
    inline for (.{ "Exact      Pr >= ChiSq", "Exact      Pr  = ChiSq", "Exact Mid p-Value" }, .{ rows.p, rows.point, rows.midp }) |label, value| if (value) |v| {
        try pad(a, out, label, 25, false);
        try pad(a, out, v, 9, true);
        try text(a, out, "\n");
    };
}
pub fn goodnessOfFit(a: A, out: *Out, result: k.GoodnessOfFit, opts: parse.Options, exact_comparison: bool, exact_pearson: ?ExactRows, exact_lr: ?ExactRows) Error!void {
    const hypothesis: []const u8 = switch (opts.expected) {
        .equal => "Equal Proportions",
        .proportions, .proportion_dataset => "Specified Proportions",
        .frequencies, .frequency_dataset => "Specified Frequencies",
    };
    try text(a, out, try std.fmt.allocPrint(a, "\nChi-Square Test\nfor {s}\n\n", .{hypothesis}));
    try oneWayTest(a, out, result.pearson, exact_pearson);
    // The warning is a footnote of the Pearson table; it says "(Asymptotic)"
    // when that table carries the exact p-value (SAS 9.4 M9, six steps).
    if (result.sparse and opts.warn.display) try warningFootnote(a, out, result.small_percent, if (opts.lrchi) exact_pearson != null else exact_comparison);
    if (opts.lrchi) {
        try ods_marks.object(a, out, "OneWayChiSq");
        try simulated(a, out, exact_pearson, "OneWayChiSqMC");
        try text(a, out, try std.fmt.allocPrint(a, "\nLikelihood Ratio Chi-Square Test\nfor {s}\n\n", .{hypothesis}));
        try oneWayTest(a, out, result.likelihood_ratio, exact_lr);
        try ods_marks.object(a, out, "OneWayLRChiSq");
        return simulated(a, out, exact_lr, "OneWayLRChiSqMC");
    }
    try ods_marks.object(a, out, "OneWayChiSq");
    try simulated(a, out, exact_pearson, "OneWayChiSqMC");
}
fn simulated(a: A, out: *Out, rows: ?ExactRows, object: []const u8) Error!void {
    const r = rows orelse return;
    if (r.estimates.len == 0) return;
    try text(a, out, r.estimates);
    try ods_marks.object(a, out, object);
}
fn chiRow(a: A, out: *Out, label: []const u8, result: k.Test) Error!void {
    try pad(a, out, label, 30, false);
    try pad(a, out, try std.fmt.allocPrint(a, "{d}", .{result.df}), 4, true);
    try pad(a, out, try number(a, result.statistic), 12, true);
    try pad(a, out, try probability(a, result.p), 10, true);
    try text(a, out, "\n");
}
fn coefficient(a: A, out: *Out, label: []const u8, value: f64) Error!void {
    try pad(a, out, label, 34, false);
    try pad(a, out, try number(a, value), 12, true);
    try text(a, out, "\n");
}
pub fn contingency(a: A, out: *Out, result: k.ChiSquare, opts: parse.Options, first_cell: f64, exact_comparison: bool) Error!void {
    try text(a, out, "\nStatistic                     DF       Value      Prob\n------------------------------------------------------\n");
    try chiRow(a, out, "Chi-Square", result.pearson);
    try chiRow(a, out, "Likelihood Ratio Chi-Square", result.likelihood_ratio);
    if (result.continuity) |r| try chiRow(a, out, "Continuity Adj. Chi-Square", r);
    if (result.mantel_haenszel) |r| try chiRow(a, out, switch (opts.score_type) {
        .table => "Mantel-Haenszel Chi-Square",
        .rank => "MH Chi-Square (Rank Scores)",
        .ridit => "MH Chi-Square (Ridit Scores)",
        .modridit => "MH Chi-Square (Mod. Ridits)",
    }, r);
    try coefficient(a, out, "Phi Coefficient", result.phi);
    try coefficient(a, out, "Contingency Coefficient", result.contingency);
    try coefficient(a, out, "Cramer's V", result.cramer_v);
    if (result.sparse and opts.warn.display) try warningFootnote(a, out, result.small_percent, exact_comparison);
    try ods_marks.object(a, out, "ChiSq");
    if (result.fisher) |f| try fisher(a, out, f, first_cell);
}
pub fn fisher(a: A, out: *Out, f: k.Fisher, first_cell: f64) Error!void {
    try text(a, out, "\nFisher's Exact Test\n----------------------------------\n");
    try pair(a, out, "Cell (1,1) Frequency (F)", first_cell, false);
    try pair(a, out, "Left-sided Pr <= F", f.left, true);
    try pair(a, out, "Right-sided Pr >= F", f.right, true);
    try pair(a, out, "Table Probability (P)", f.probability, true);
    try pair(a, out, "Two-sided Pr <= P", f.two_sided, true);
    try ods_marks.object(a, out, "FishersExact");
}
fn measureRow(a: A, out: *Out, label: []const u8, m: k.Measure, cl: bool) Error!void {
    try pad(a, out, label, 36, false);
    try pad(a, out, try number(a, m.estimate), 10, true);
    try pad(a, out, try number(a, m.ase), 10, true);
    if (cl) {
        try pad(a, out, try number(a, m.lower), 11, true);
        try pad(a, out, try number(a, m.upper), 11, true);
    }
    try text(a, out, "\n");
}
/// `object` is the ODS name of the estimate table (Gamma, TauB, PlCorr); the
/// test that follows it is `<object>Test`.
/// Titles and row labels are those of SAS 9.4 M9: `row` names the estimate
/// ("Tau-b", "Correlation"; "Tau-b (t)" when an exact test follows) and `h0`
/// the hypothesis ("Test of H0: Tau-b = 0"). `end` receives the offset where
/// the test table ends, `object_end` the one after its ODS object.
fn testMeasure(a: A, out: *Out, label: []const u8, row: []const u8, h0: []const u8, object: []const u8, m: k.Measure, alpha: f64, poly: bool, lr: ?k.Test, end: ?*?usize, object_end: ?*?usize) Error!void {
    try text(a, out, try std.fmt.allocPrint(a, "\n{s}\n----------------------------------\n", .{label}));
    try pair(a, out, row, m.estimate, false);
    try pair(a, out, "ASE", m.ase, false);
    try pair(a, out, try std.fmt.allocPrint(a, "{d}% Lower Conf Limit", .{100 * (1 - alpha)}), m.lower, false);
    try pair(a, out, try std.fmt.allocPrint(a, "{d}% Upper Conf Limit", .{100 * (1 - alpha)}), m.upper, false);
    // A 2x2 table reports the tetrachoric correlation under the same name.
    if (poly) try ods_marks.objectLabeled(a, out, object, label) else try ods_marks.object(a, out, object);
    try text(a, out, try std.fmt.allocPrint(a, "\nTest of H0: {s} = 0\n\n", .{h0}));
    if (!poly) try pair(a, out, "ASE under H0", m.null_se, false);
    try pair(a, out, "Z", m.z, false);
    try pair(a, out, if ((m.z orelse 0) > 0) "One-sided Pr > Z" else "One-sided Pr < Z", m.p_one, true);
    try pair(a, out, "Two-sided Pr > |Z|", m.p_two, true);
    if (poly) {
        try pair(a, out, "LR Chi-Square", if (lr) |v| v.statistic else null, false);
        try pair(a, out, "Pr > ChiSq", if (lr) |v| v.p else null, true);
    }
    if (end) |e| e.* = out.items.len;
    const test_object = try std.fmt.allocPrint(a, "{s}Test", .{object});
    if (poly) try ods_marks.objectLabeled(a, out, test_object, try std.fmt.allocPrint(a, "{s} Test", .{label})) else try ods_marks.object(a, out, test_object);
    if (object_end) |e| e.* = out.items.len;
}
pub fn correlationNonconvergence(two: bool) []const u8 {
    return if (two) "Tetrachoric correlation computations did not converge." else "Polychoric correlation computations did not converge.";
}
pub fn measures(a: A, out: *Out, ordinal: k.Association, nominal: k.Nominal, poly: ?k.Polychoric, two: bool, opts: parse.Options, tests: parse.Tests, test_ends: ?*[7]?usize, object_ends: ?*[7]?usize, exact: [7]bool) Error!void {
    if (opts.cl) try text(a, out, try std.fmt.allocPrint(a, "\nStatistic                              Value       ASE     {d}% Confidence Limits\n", .{100 * (1 - opts.alpha)})) else try text(a, out, "\nStatistic                              Value       ASE\n");
    try text(a, out, "----------------------------------------------------------------------------\n");
    const pearson_name: []const u8 = switch (opts.score_type) {
        .table => "Pearson Correlation",
        .rank => "Pearson Correlation (Rank Scores)",
        .ridit => "Pearson Correlation (Ridit Scores)",
        .modridit => "Pearson Correlation (Mod. Ridits)",
    };
    const names = [_][]const u8{ "Gamma", "Kendall's Tau-b", "Stuart's Tau-c", "Somers' D C|R", "Somers' D R|C", pearson_name, "Spearman Correlation" };
    const ms = [_]k.Measure{ ordinal.gamma, ordinal.tau_b, ordinal.tau_c, ordinal.somers_cr, ordinal.somers_rc, ordinal.pearson, ordinal.spearman };
    const selected = [_]bool{ tests.gamma, tests.tau_b, tests.tau_c, tests.somers_cr, tests.somers_rc, tests.pearson, tests.spearman };
    for (names, ms) |name, m| try measureRow(a, out, name, m, opts.cl);
    const poly_name = if (two) "Tetrachoric Correlation" else "Polychoric Correlation";
    if (poly) |p| try measureRow(a, out, poly_name, p.coefficient, opts.cl);
    const nominal_names = [_][]const u8{ "Lambda Asymmetric C|R", "Lambda Asymmetric R|C", "Lambda Symmetric", "Uncertainty Coefficient C|R", "Uncertainty Coefficient R|C", "Uncertainty Coefficient Symmetric" };
    const ns = [_]k.Measure{ nominal.lambda_cr, nominal.lambda_rc, nominal.lambda_symmetric, nominal.uncertainty_cr, nominal.uncertainty_rc, nominal.uncertainty_symmetric };
    for (nominal_names, ns) |name, m| try measureRow(a, out, name, m, opts.cl);
    // ODS order in SAS 9.4 M9: Measures, then an estimate table and a test
    // table for each TEST statement measure (Gamma, GammaTest, ...).
    try ods_marks.object(a, out, "Measures");
    const objects = [_][]const u8{ "Gamma", "TauB", "TauC", "SomersDCR", "SomersDRC", "PearsonCorr", "SpearmanCorr" };
    var last_test: ?[]const u8 = null;
    // The correlations are titled "... Coefficient", with the score type
    // of the Pearson correlation on a second title line.
    const titles = [_][]const u8{ "Gamma", "Kendall's Tau-b", "Stuart's Tau-c", "Somers' D C|R", "Somers' D R|C", switch (opts.score_type) {
        .table => "Pearson Correlation Coefficient",
        .rank => "Pearson Correlation Coefficient\n(Rank Scores)",
        .ridit => "Pearson Correlation Coefficient\n(Ridit Scores)",
        .modridit => "Pearson Correlation Coefficient\n(Modified Ridit Scores)",
    }, "Spearman Correlation Coefficient" };
    const rows = [_][]const u8{ "Gamma", "Tau-b", "Tau-c", "Somers' D C|R", "Somers' D R|C", "Correlation", "Correlation" };
    const symbols = [_][]const u8{ "", " (t)", " (t)", "", "", " (r)", " (r)" };
    for (titles, rows, symbols, objects, ms, selected, 0..) |title, row, symbol, object, m, selected_test, i| if (selected_test) {
        try testMeasure(a, out, title, if (exact[i]) try std.fmt.allocPrint(a, "{s}{s}", .{ row, symbol }) else row, row, object, m, opts.alpha, false, null, if (test_ends) |ends| &ends[i] else null, if (object_ends) |ends| &ends[i] else null);
        last_test = object;
    };
    if (poly) |p| {
        if (tests.polychoric) try testMeasure(a, out, poly_name, "Correlation", "Correlation", "PlCorr", p.coefficient, opts.alpha, true, p.likelihood_ratio, null, null);
        if (!p.converged) {
            try out.append(a, '\n');
            try text(a, out, correlationNonconvergence(two));
            try out.append(a, '\n');
            // The message continues the table listed just before it.
            if (tests.polychoric) try ods_marks.objectLabeled(a, out, "PlCorrTest", try std.fmt.allocPrint(a, "{s} Test", .{poly_name})) else if (last_test) |object| try ods_marks.object(a, out, try std.fmt.allocPrint(a, "{s}Test", .{object})) else try ods_marks.object(a, out, "Measures");
        }
    }
}
pub fn risks(a: A, out: *Out, r: k.Risks, alpha: f64) Error!void {
    try text(a, out, try std.fmt.allocPrint(a, "\nOdds Ratio and Relative Risks\n\nStatistic                        Value       {d}% Confidence Limits\n------------------------------------------------------------------\n", .{100 * (1 - alpha)}));
    const names = [_][]const u8{ "Odds Ratio", "Relative Risk (Column 1)", "Relative Risk (Column 2)" };
    const rs = [_]k.Risk{ r.odds_ratio, r.column1, r.column2 };
    var missing = false;
    for (names, rs) |name, result| {
        if (result.estimate == null) {
            missing = true;
            continue;
        }
        try pad(a, out, name, 28, false);
        try pad(a, out, try number(a, result.estimate), 10, true);
        try pad(a, out, try number(a, result.lower), 14, true);
        try pad(a, out, try number(a, result.upper), 14, true);
        try text(a, out, "\n");
    }
    if (missing) try text(a, out, "\nOne or more statistics not computed -- zero cell.\n");
    try ods_marks.object(a, out, "RelativeRisks");
}

test "FEAT-freq-tests renderer retains automatic Fisher and requested TEST output" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const m = k.CountMatrix{ .rows = 2, .cols = 2, .counts = &.{ 1, 9, 11, 3 } };
    var out: Out = .empty;
    try contingency(a, &out, try k.contingency(a, m, null), .{ .chisq = true }, 1, false);
    try measures(a, &out, try k.association(a, m, 0.05), try k.nominal(a, m, 0.05), try k.polychoric(a, m, .{}), true, .{ .measures = true, .cl = true }, .{ .gamma = true, .polychoric = true }, null, null, @splat(false));
    try risks(a, &out, try k.risks(m.counts, 0.05), 0.05);
    for ([_][]const u8{ "Fisher's Exact Test", "Two-sided Pr <= P", "ASE under H0", "Tetrachoric Correlation", "LR Chi-Square", "Uncertainty Coefficient Symmetric", "Relative Risk (Column 2)" }) |needle| try std.testing.expect(std.mem.indexOf(u8, out.items, needle) != null);
}

pub const ScoreDisplay = struct {
    row_name: []const u8,
    col_name: []const u8,
    row_labels: []const []const u8,
    col_labels: []const []const u8,
};
/// Display the supplied score arrays verbatim through SAS BEST8 formatting.
/// Labels are prepared by the table layer; do not derive scores from labels.
/// `heading` is the table reference, "Table of a by b" or, for a stratum,
/// "Table 1 of a by b\nControlling for s=1".
pub fn scores(a: A, out: *Out, m: k.CountMatrix, display: ScoreDisplay, kind: parse.ScoreType, heading: []const u8) Error!void {
    const rs = m.row_scores orelse return error.ExecError;
    const cs = m.col_scores orelse return error.ExecError;
    if (rs.len != display.row_labels.len or cs.len != display.col_labels.len) return error.ExecError;
    try text(a, out, try std.fmt.allocPrint(a, "\nScores for {s}\nScore Type = {s}\n", .{
        heading,
        switch (kind) {
            .table => "TABLE",
            .rank => "RANK",
            .ridit => "RIDIT",
            .modridit => "MODRIDIT",
        },
    }));
    try ods_marks.mark(a, out, .note, "");
    try scoreRows(a, out, "Row Scores", display.row_name, display.row_labels, rs);
    try ods_marks.object(a, out, "RowScores");
    try scoreRows(a, out, "Column Scores", display.col_name, display.col_labels, cs);
    try ods_marks.object(a, out, "ColScores");
}
fn scoreRows(a: A, out: *Out, title: []const u8, variable: []const u8, labels: []const []const u8, values: []const f64) Error!void {
    var width = variable.len;
    for (labels) |label| width = @max(width, label.len);
    try text(a, out, try std.fmt.allocPrint(a, "\n{s}\n\n", .{title}));
    try pad(a, out, variable, width, true);
    try pad(a, out, "Score", 12, true);
    try text(a, out, "\n");
    try out.appendNTimes(a, '-', width + 12);
    try text(a, out, "\n");
    for (labels, values) |label, value| {
        try pad(a, out, label, width, true);
        const formatted = try @import("../format.zig").apply(a, .{ .num = value }, "best8.");
        try pad(a, out, std.mem.trim(u8, formatted, " "), 12, true);
        try text(a, out, "\n");
    }
}
