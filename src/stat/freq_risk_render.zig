//! Listing of typed risk reports. No inference, parsing, or dataset access.
const std = @import("std");
const Error = @import("../diag.zig").Error;
const ods = @import("../ods_listing.zig");
pub const Row = struct { label: []const u8, values: [5]?f64 = .{ null, null, null, null, null }, probability: [5]bool = .{ false, false, false, false, false } };
pub const Section = struct {
    title: []const u8,
    subtitle: []const u8 = "",
    columns: []const []const u8,
    rows: []const Row,
    note: []const u8 = "",
    confidence_label: ?[]const u8 = null,
    /// ODS object that ends with this section (RiskDiffCol1, RelativeRisks);
    /// empty when the section is not identified as an object.
    object: []const u8 = "",
    /// Listed after the odds ratio and relative risks of MEASURES (the odds
    /// ratio and relative risk limits and tests).
    late: bool = false,
    /// A second table of this name in the same crosstabulation.
    again: bool = false,
    /// A table rendered elsewhere (the exact limits of the odds ratio and
    /// the relative risk), listed in this place as it is.
    raw: []const u8 = "",
};
/// Label of a CL=EXACT row until the EXACT statement results fill it in
/// (`freq_exact_public.placeRiskLimits`), which every listed report passes.
pub const exact_row = "Exact";
pub const RiskColumn = struct {
    estimates: [4]@import("freq_risk.zig").Estimate,
    binomial_limits: [3]?@import("freq_risk.zig").Interval = @splat(null),
};
const inference = @import("freq_risk_inference.zig");
pub const BinomialAnalysis = struct { name: []const u8, null_value: f64, variance: inference.Variance, hypothesis: inference.Hypothesis, result: inference.Analysis, fallback: Section };
/// Exact p-values and limits of the noninferiority, superiority and
/// equivalence tests of a binomial proportion (EXACT BINOMIAL). SAS 9.4 M9
/// lists them in the tables of the asymptotic analyses (BinomialNoninf,
/// BinomialSup, BinomialEquivTest, BinomialEquivLimits).
pub const BinomialExact = struct {
    noninferiority: ?f64 = null,
    superiority: ?f64 = null,
    equivalence: ?[2]f64 = null,
    limits: @import("freq_risk.zig").Interval,
};
pub const Binomial = struct { event: []const u8, estimate: @import("freq_risk.zig").Estimate, alpha: f64, explicit_limits: bool, limits: []const Row, analyses: []const BinomialAnalysis,
    /// Rows of the exact binomial test, listed inside the test of H0: p = p0.
    exact_rows: []const u8 = "",
    exact_tests: ?BinomialExact = null };
pub const Report = struct { sections: []const Section = &.{}, sample_size: ?f64 = null, risk_columns: [2]?RiskColumn = @splat(null), binomial: ?Binomial = null };
pub fn confidence(a: std.mem.Allocator, alpha: f64) Error![]const u8 {
    return std.mem.trim(u8, try @import("../format.zig").apply(a, .{ .num = 100 * (1 - alpha) }, "best12."), " ");
}
fn pad(a: std.mem.Allocator, out: *std.ArrayList(u8), s: []const u8, width: usize, right: bool) Error!void {
    const n = width - @min(width, s.len);
    if (right) try out.appendNTimes(a, ' ', n);
    try out.appendSlice(a, s);
    if (!right) try out.appendNTimes(a, ' ', n);
}
pub fn render(a: std.mem.Allocator, out: *std.ArrayList(u8), report: Report) Error!void {
    try renderPart(a, out, report, false);
    try renderPart(a, out, report, true);
}
/// The sections before (`late` false) or after the place where MEASURES
/// lists its odds ratio and relative risks.
pub fn renderPart(a: std.mem.Allocator, out: *std.ArrayList(u8), report: Report, late: bool) Error!void {
    if (report.binomial) |bin| return if (late) {} else renderBinomial(a, out, bin);
    for (report.sections) |section| if (section.late == late) {
        try renderSection(a, out, section);
        if (section.object.len > 0) try (if (section.again) ods.objectAgain(a, out, section.object) else ods.object(a, out, section.object));
    };
}
fn renderSection(a: std.mem.Allocator, out: *std.ArrayList(u8), section: Section) Error!void {
    if (section.raw.len > 0) return out.appendSlice(a, section.raw);
    try out.appendSlice(a, try std.fmt.allocPrint(a, "\n{s}\n", .{section.title}));
    if (section.subtitle.len > 0) try out.appendSlice(a, try std.fmt.allocPrint(a, "{s}\n", .{section.subtitle}));
    try out.append(a, '\n');
    var label_width: usize = 28;
    for (section.rows) |row| label_width = @max(label_width, row.label.len + 2);
    if (section.confidence_label) |label| {
        try pad(a, out, "Statistic", label_width, false);
        try pad(a, out, "Value", 12, true);
        try pad(a, out, label, 28, true);
        try out.appendSlice(a, "\n------------------------------------------------------------------\n");
    } else if (section.columns.len > 1) {
        try pad(a, out, "Statistic / Method", label_width, false);
        for (section.columns) |column| try pad(a, out, column, @max(12, column.len + 2), true);
        try out.append(a, '\n');
    }
    for (section.rows) |row| {
        try pad(a, out, row.label, label_width, false);
        for (section.columns, 0..) |column, i| {
            const s = if (row.values[i]) |v| (if (std.math.isNan(v)) "." else if (std.math.isInf(v)) "Infinity" else if (row.probability[i] and v < 0.0001) "<.0001" else try std.fmt.allocPrint(a, "{d:.4}", .{v})) else ".";
            try pad(a, out, s, @max(12, column.len + 2), true);
        }
        try out.append(a, '\n');
    }
    if (section.note.len > 0) try out.appendSlice(a, try std.fmt.allocPrint(a, "\n{s}\n", .{section.note}));
}

fn number(a: std.mem.Allocator, value: ?f64, probability: bool) Error![]const u8 {
    const v = value orelse return ".";
    if (std.math.isNan(v)) return ".";
    if (std.math.isInf(v)) return "Infinity";
    return if (probability and v < 0.0001) "<.0001" else std.fmt.allocPrint(a, "{d:.4}", .{v});
}
fn pair(a: std.mem.Allocator, out: *std.ArrayList(u8), label: []const u8, value: ?f64, probability: bool) Error!void {
    try pad(a, out, label, 26, false);
    try pad(a, out, try number(a, value, probability), 12, true);
    try out.append(a, '\n');
}
fn renderBinomial(a: std.mem.Allocator, out: *std.ArrayList(u8), bin: Binomial) Error!void {
    const level = try confidence(a, bin.alpha);
    try out.appendSlice(a, try std.fmt.allocPrint(a, "\nBinomial Proportion\n{s}\n\n", .{bin.event}));
    try pair(a, out, if (bin.exact_rows.len > 0) "Proportion (P)" else "Proportion", bin.estimate.estimate, false);
    try pair(a, out, "ASE", bin.estimate.se, false);
    if (!bin.explicit_limits) {
        try pair(a, out, try std.fmt.allocPrint(a, "{s}% Lower Conf Limit", .{level}), bin.estimate.limits.lower, false);
        try pair(a, out, try std.fmt.allocPrint(a, "{s}% Upper Conf Limit", .{level}), bin.estimate.limits.upper, false);
        if (bin.limits.len > 0) {
            try out.appendSlice(a, "\nExact Conf Limits\n");
            try pair(a, out, try std.fmt.allocPrint(a, "{s}% Lower Conf Limit", .{level}), bin.limits[0].values[0], false);
            try pair(a, out, try std.fmt.allocPrint(a, "{s}% Upper Conf Limit", .{level}), bin.limits[0].values[1], false);
        }
        try ods.object(a, out, "Binomial");
    } else if (bin.limits.len > 0) {
        try ods.object(a, out, "Binomial");
        try out.appendSlice(a, try std.fmt.allocPrint(a, "\nConfidence Limits for the Binomial Proportion\nProportion = {s}\n\nType                       {s}% Confidence Limits\n", .{ try number(a, bin.estimate.estimate, false), level }));
        for (bin.limits) |row| {
            try pad(a, out, row.label, 27, false);
            try pad(a, out, try number(a, row.values[0], false), 12, true);
            try pad(a, out, try number(a, row.values[1], false), 14, true);
            try out.append(a, '\n');
        }
        try ods.object(a, out, "BinomialCLs");
    } else try ods.object(a, out, "Binomial");
    for (bin.analyses) |analysis| {
        // Ends the table that the remaining text of this analysis belongs to.
        var object: []const u8 = "BinomialTest";
        const result = analysis.result;
        const p0 = try @import("../format.zig").bestNumW(a, analysis.null_value, 12);
        if (analysis.hypothesis == .equality) {
            try out.appendSlice(a, try std.fmt.allocPrint(a, "\nTest of H0: Proportion = {s}\n\n", .{p0}));
            try pair(a, out, if (analysis.variance == .null_value) "ASE under H0" else "ASE (Sample)", result.lower.se, false);
            try pair(a, out, "Z", result.lower.z, false);
            const right = (result.lower.z orelse 0) > 0;
            try pair(a, out, if (right) "One-sided Pr >  Z" else "One-sided Pr <  Z", if (right) result.lower.right else result.lower.left, true);
            try pair(a, out, "Two-sided Pr > |Z|", result.p, true);
            try out.appendSlice(a, bin.exact_rows);
        } else if (analysis.hypothesis == .equivalence) {
            // VAR=NULL has the same three tables with the null standard
            // error, the larger of the two margins' (SAS 9.4 M9).
            const sample = analysis.variance == .sample;
            const upper_se = if (result.upper) |upper| upper.se orelse result.lower.se else result.lower.se;
            const shown_se: ?f64 = if (sample or result.lower.se == null) result.lower.se else @max(result.lower.se.?, upper_se.?);
            const bounds = analysis.hypothesis.equivalence;
            const format = @import("../format.zig");
            const exact_equivalence: ?[2]f64 = if (bin.exact_tests) |e| e.equivalence else null;
            try out.appendSlice(a, try std.fmt.allocPrint(a, "\nEquivalence Analysis\n\nH0: P - p0 <= Lower Margin or >= Upper Margin\nHa: Lower Margin < P - p0 < Upper Margin\n\np0 = {s}   Lower Margin = {s}   Upper Margin = {s}\n\n{s}    {s}\n\n", .{ p0, try format.bestNumW(a, bounds.lower - analysis.null_value, 12), try format.bestNumW(a, bounds.upper - analysis.null_value, 12), if (exact_equivalence != null) "Proportion (P)" else "Proportion", if (sample) "ASE (Sample)" else "ASE under H0" }));
            try out.appendSlice(a, try std.fmt.allocPrint(a, "{s}  {s}\n", .{ try number(a, bin.estimate.estimate, false), try number(a, shown_se, false) }));
            try ods.object(a, out, "BinomialEquiv");
            if (exact_equivalence) |tails| {
                // The exact p-values and limits are columns of the two tables.
                const exact = bin.exact_tests.?;
                try out.appendSlice(a, "\nTwo One-Sided Tests (TOST)\n\nTest                   Z        P-Value         Exact P-Value\n\n");
                try out.appendSlice(a, try std.fmt.allocPrint(a, "Lower Margin {s} Pr > Z {s} Pr >= P {s}\nUpper Margin {s} Pr < Z {s} Pr <= P {s}\nOverall {s} {s}\n", .{ try number(a, result.lower.z, false), try number(a, result.lower.right, true), try number(a, tails[0], true), try number(a, result.upper.?.z, false), try number(a, result.upper.?.left, true), try number(a, tails[1], true), try number(a, result.p, true), try number(a, @max(tails[0], tails[1]), true) }));
                try ods.object(a, out, "BinomialEquivTest");
                object = "BinomialEquivLimits";
                const tost_level = try confidence(a, 2 * bin.alpha);
                try out.appendSlice(a, try std.fmt.allocPrint(a, "\nEquivalence Limits    Asymptotic {s}% Confidence Limits    Exact {s}% Confidence Limits\n\n{s} {s} {s} {s} {s} {s}\n", .{ tost_level, tost_level, try number(a, bounds.lower, false), try number(a, bounds.upper, false), try number(a, result.limits.lower, false), try number(a, result.limits.upper, false), try number(a, exact.limits.lower, false), try number(a, exact.limits.upper, false) }));
            } else {
                try out.appendSlice(a, try std.fmt.allocPrint(a, "\nTwo One-Sided Tests (TOST)\n\nTest                   Z        P-Value\n\n", .{}));
                try out.appendSlice(a, try std.fmt.allocPrint(a, "Lower Margin {s} Pr > Z {s}\nUpper Margin {s} Pr < Z {s}\nOverall {s}\n", .{ try number(a, result.lower.z, false), try number(a, result.lower.right, true), try number(a, result.upper.?.z, false), try number(a, result.upper.?.left, true), try number(a, result.p, true) }));
                try ods.object(a, out, "BinomialEquivTest");
                object = "BinomialEquivLimits";
                try out.appendSlice(a, try std.fmt.allocPrint(a, "\nEquivalence Limits    {s}% Confidence Limits\n\n{s} {s} {s} {s}\n", .{ try confidence(a, 2 * bin.alpha), try number(a, bounds.lower, false), try number(a, bounds.upper, false), try number(a, result.limits.lower, false), try number(a, result.limits.upper, false) }));
            }
        } else {
            const noninferiority = std.mem.startsWith(u8, analysis.name, "Noninferiority");
            var section = analysis.fallback;
            const exact_p: ?f64 = if (analysis.hypothesis != .greater) null else if (bin.exact_tests) |e| (if (noninferiority) e.noninferiority else e.superiority) else null;
            if (exact_p) |p_value| {
                // The exact p-value follows the asymptotic one and the
                // exact limits the asymptotic limits.
                const exact = bin.exact_tests.?;
                const limit_level = try confidence(a, 2 * bin.alpha);
                var rows: std.ArrayList(Row) = .empty;
                for (section.rows) |row| {
                    var listed = row;
                    if (std.mem.eql(u8, row.label, "Proportion")) listed.label = "Proportion (P)";
                    try rows.append(a, listed);
                    if (std.mem.eql(u8, row.label, "Pr > Z")) try rows.append(a, .{ .label = "Exact Pr >= P", .values = .{ p_value, null, null, null, null }, .probability = .{ true, false, false, false, false } });
                }
                try rows.append(a, .{ .label = try std.fmt.allocPrint(a, "Exact {s}% Lower Conf Limit", .{limit_level}), .values = .{ exact.limits.lower, null, null, null, null } });
                try rows.append(a, .{ .label = try std.fmt.allocPrint(a, "Exact {s}% Upper Conf Limit", .{limit_level}), .values = .{ exact.limits.upper, null, null, null, null } });
                section.rows = rows.items;
            }
            try renderSection(a, out, section);
            if (analysis.hypothesis == .greater) try ods.object(a, out, if (std.mem.startsWith(u8, analysis.name, "Noninferiority")) "BinomialNoninf" else "BinomialSup");
            continue;
        }
        if (analysis.fallback.note.len > 0) try out.appendSlice(a, try std.fmt.allocPrint(a, "\n{s}\n", .{analysis.fallback.note}));
        try ods.object(a, out, object);
    }
}
