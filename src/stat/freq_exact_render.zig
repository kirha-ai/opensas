//! EXACT listing renderers. Results and resource status are supplied by the
//! execution adapter; this module never computes tests or selects reference sets.
const std = @import("std");
const fmt = @import("../format.zig");
const parse = @import("freq_exact_parse.zig");
const dist = @import("freq_exact_distribution.zig");
const strata = @import("freq_exact_strata.zig");
const Error = dist.Error;
const A = std.mem.Allocator;
const Out = std.ArrayList(u8);

fn rounded(p: f64, decimals: usize) f64 {
    if (decimals > 15) return p;
    const scale = std.math.pow(f64, 10, @floatFromInt(decimals));
    const x = p * scale;
    // SAS rounds positive decimal half ties upward. Exact probability sums
    // may arrive a few ulps below the tie (Barnard 37/128 at PFORMAT=8.6).
    return @floor(x + 0.5 + 16 * std.math.floatEps(f64) * @max(1, @abs(x))) / scale;
}

pub fn probability(a: A, value: ?f64, style: parse.ProbabilityFormat) Error![]const u8 {
    return std.mem.trim(u8, try probabilityCell(a, value, style), " ");
}
/// As `probability`, in the full width of a named PFORMAT= (the cValue text
/// of an ODS OUTPUT row keeps the leading blanks).
pub fn probabilityCell(a: A, value: ?f64, style: parse.ProbabilityFormat) Error![]const u8 {
    const p = value orelse return ".";
    if (!std.math.isFinite(p)) return ".";
    return switch (style) {
        .default => if (p < 0.0001) "<.0001" else try std.fmt.allocPrint(a, "{d:.4}", .{rounded(p, 4)}),
        .exact => std.mem.trim(u8, try fmt.apply(a, .{ .num = if (p < 0.001 and p > 0) p else rounded(p, 4) }, if (p < 0.001 and p > 0) "e10.3" else "6.4"), " "),
        .named => |name| blk: {
            const spec = fmt.parseSpec(name);
            const displayed = if (spec.name.len == 0 or std.ascii.eqlIgnoreCase(spec.name, "f")) rounded(p, spec.d) else p;
            break :blk try fmt.apply(a, .{ .num = displayed }, name);
        },
    };
}
/// Barnard's default PVALUE column distinguishes a representable value below
/// a four-decimal half tie from the tie itself. Explicit PFORMAT uses the
/// same named number formats as other EXACT tables.
pub fn barnardProbability(a: A, value: ?f64, style: parse.ProbabilityFormat) Error![]const u8 {
    const p = value orelse return ".";
    if (style != .default or p < 0.0001 or !std.math.isFinite(p)) return probability(a, p, style);
    const whole = @floor(p * 10000);
    const digit = if (@mulAdd(f64, p, 10000, -whole) >= 0.5) whole + 1 else whole;
    return std.fmt.allocPrint(a, "{d:.4}", .{digit / 10000});
}

fn line(a: A, out: *Out, label: []const u8, value: []const u8) Error!void {
    try out.appendSlice(a, label);
    try out.appendNTimes(a, ' ', @max(1, 34 -| label.len));
    try out.appendSlice(a, value);
    try out.append(a, '\n');
}
fn pLine(a: A, out: *Out, label: []const u8, value: ?f64, options: parse.Options) Error!void {
    try line(a, out, label, try probability(a, value, options.pformat));
}
fn nLine(a: A, out: *Out, label: []const u8, value: f64) Error!void {
    try line(a, out, label, if (std.math.isFinite(value)) try std.fmt.allocPrint(a, "{d:.4}", .{value}) else if (value == std.math.inf(f64)) "Infinity" else ".");
}

/// `exact_p` is null for a Monte Carlo test: the table then ends with the
/// asymptotic p-value and the estimates follow as a table of their own
/// (SAS 9.4 M9 objects PearsonChiSq and PearsonChiSqMC).
pub fn chiSquare(a: A, out: *Out, title: []const u8, asymptotic: @import("freq_tests.zig").Test, exact_p: ?dist.Probabilities, options: parse.Options) Error!void {
    try out.appendSlice(a, try std.fmt.allocPrint(a, "\n{s}\n----------------------------------\n", .{title}));
    try nLine(a, out, "Chi-Square", asymptotic.statistic);
    try line(a, out, "DF", try std.fmt.allocPrint(a, "{d}", .{asymptotic.df}));
    // PFORMAT controls exact probabilities, not the asymptotic comparison.
    try line(a, out, "Asymptotic Pr >  ChiSq", try probability(a, asymptotic.p, .default));
    const exact = exact_p orelse return;
    try pLine(a, out, "Exact      Pr >= ChiSq", exact.two_sided, options);
    // Row labels of SAS 9.4 M9 (Fisher's table says "Mid p-Value").
    if (options.point) try pLine(a, out, "Exact      Pr  = ChiSq", exact.point, options);
    if (options.midp) try pLine(a, out, "Exact Mid p-Value", @max(0, exact.two_sided - exact.point / 2), options);
}

pub fn oddsRatio(a: A, out: *Out, estimate: @import("freq_risk.zig").Ratio, exact: @import("freq_exact.zig").Interval, alpha: f64) Error!void {
    return ratioLimits(a, out, "Odds Ratio", "Odds Ratio", estimate, exact, alpha);
}
/// The estimate of an odds ratio or relative risk with its asymptotic and
/// exact limits (SAS 9.4 M9 OddsRatioExactCL, RelRisk1ExactCL).
pub fn ratioLimits(a: A, out: *Out, title: []const u8, name: []const u8, estimate: @import("freq_risk.zig").Ratio, exact: @import("freq_exact.zig").Interval, alpha: f64) Error!void {
    const level = try @import("freq_risk_render.zig").confidence(a, alpha);
    try out.appendSlice(a, try std.fmt.allocPrint(a, "\n{s}\n-----------------------------------\n", .{title}));
    try nLine(a, out, name, estimate.estimate orelse std.math.nan(f64));
    try out.appendSlice(a, "\nAsymptotic Conf Limits\n");
    try nLine(a, out, try std.fmt.allocPrint(a, "{s}% Lower Conf Limit", .{level}), estimate.limits.lower orelse std.math.nan(f64));
    try nLine(a, out, try std.fmt.allocPrint(a, "{s}% Upper Conf Limit", .{level}), estimate.limits.upper orelse std.math.nan(f64));
    try out.appendSlice(a, "\nExact Conf Limits\n");
    try nLine(a, out, try std.fmt.allocPrint(a, "{s}% Lower Conf Limit", .{level}), exact.lower);
    try nLine(a, out, try std.fmt.allocPrint(a, "{s}% Upper Conf Limit", .{level}), exact.upper);
}

/// Rows of a directional exact test listed inside the table of its
/// asymptotic test, under "Exact Test" (SAS 9.4 M9 objects TrendTest and
/// JTTest). `symbol` names the statistic and `two_sided` is the label of the
/// two-sided p-value.
pub fn inlineRows(a: A, p: dist.Probabilities, symbol: []const u8, two_sided: []const u8, options: parse.Options, label_width: usize, value_width: usize) Error![]const u8 {
    var out: Out = .empty;
    try out.appendSlice(a, "\nExact Test\n");
    const Row = struct { show: bool, label: []const u8, value: f64 };
    for ([_]Row{
        .{ .show = true, .label = try std.fmt.allocPrint(a, "One-sided Pr {s}  {s}", .{ if (p.right_sided) ">=" else "<=", symbol }), .value = p.one_sided },
        .{ .show = options.point, .label = try std.fmt.allocPrint(a, "Point     Pr  =  {s}", .{symbol}), .value = p.point },
        .{ .show = options.midp, .label = "Mid p-Value", .value = @max(0, p.one_sided - p.point / 2) },
        .{ .show = true, .label = two_sided, .value = p.two_sided },
    }) |row| if (row.show) {
        const value = try probability(a, row.value, options.pformat);
        try out.appendSlice(a, row.label);
        try out.appendNTimes(a, ' ', (label_width -| row.label.len) + (value_width -| value.len));
        try out.appendSlice(a, value);
        try out.append(a, '\n');
    };
    return out.items;
}
pub const Test = struct { statistic: ?f64 = null, probabilities: dist.Probabilities, directional: bool = false, right_sided: bool = false, two_doubled: bool = false };
pub const Result = union(enum) { complete: Test, exhausted, not_defined: ?bool };
pub fn testResult(a: A, out: *Out, title: []const u8, result: Result, options: parse.Options) Error!void {
    try out.appendSlice(a, try std.fmt.allocPrint(a, "\n{s}\n\n", .{title}));
    if (result == .not_defined) {
        const side = result.not_defined;
        try pLine(a, out, if (side) |right| (if (right) "One-sided Pr >= Statistic" else "One-sided Pr <= Statistic") else "Exact Pr >= Statistic", null, options);
        if (options.point) try pLine(a, out, "Point Pr = Statistic", null, options);
        if (options.midp) try pLine(a, out, "Mid p-Value", null, options);
        if (side != null) try pLine(a, out, "Two-sided Pr >= |Statistic|", null, options);
        return;
    }
    if (result == .exhausted) {
        try pLine(a, out, "Exact Pr >= Statistic", null, options);
        try out.appendSlice(a, "NOTE: Exact computation did not complete within the resource limit.\n");
        return;
    }
    const r = result.complete;
    if (r.statistic) |value| try nLine(a, out, "Statistic", value);
    if (r.two_doubled) {
        try pLine(a, out, if (r.right_sided) "One-sided Pr >=  P" else "One-sided Pr <=  P", r.probabilities.one_sided, options);
    } else if (r.directional) {
        try pLine(a, out, if (r.right_sided) "One-sided Pr >= Statistic" else "One-sided Pr <= Statistic", r.probabilities.one_sided, options);
    } else try pLine(a, out, "Exact Pr >= Statistic", r.probabilities.two_sided, options);
    if (options.point) try pLine(a, out, "Point Pr = Statistic", r.probabilities.point, options);
    if (options.midp) try pLine(a, out, "Mid p-Value", @max(0, (if (r.directional) r.probabilities.one_sided else r.probabilities.two_sided) - r.probabilities.point / 2), options);
    if (r.directional) try pLine(a, out, if (r.two_doubled) "Two-sided = 2 * One-sided" else "Two-sided Pr >= |Statistic|", r.probabilities.two_sided, options);
}

pub fn barnard(a: A, out: *Out, r: @import("freq_exact_execute.zig").Barnard, options: parse.Options) Error!void {
    try out.appendSlice(a, "\nBarnard's Exact Test\nRisk Difference\nH0: P1 - P2 = 0\n\n");
    try nLine(a, out, "Risk Difference", r.difference);
    try nLine(a, out, "ASE (H0)", r.se);
    try nLine(a, out, "Z", r.reportedZ());
    try line(a, out, if (r.difference > 0) "One-sided Pr >=  Z" else "One-sided Pr <=  Z", try barnardProbability(a, r.oneSided(), options.pformat));
    try line(a, out, "Two-sided Pr >= |Z|", try barnardProbability(a, r.twoSided(), options.pformat));
}

pub const Fisher = struct { first_cell: ?f64 = null, table_probability: f64, left: ?f64 = null, right: ?f64 = null, p: f64, point: f64 };
pub fn fisher(a: A, out: *Out, r: Fisher, options: parse.Options) Error!void {
    try out.appendSlice(a, "\nFisher's Exact Test\n----------------------------------\n");
    if (r.first_cell) |cell| {
        try line(a, out, "Cell (1,1) Frequency (F)", try std.fmt.allocPrint(a, "{d:.0}", .{cell}));
        try pLine(a, out, "Left-sided Pr <= F", r.left, options);
        try pLine(a, out, "Right-sided Pr >= F", r.right, options);
    }
    try pLine(a, out, "Table Probability (P)", r.table_probability, options);
    try pLine(a, out, if (r.first_cell != null) "Two-sided Pr <= P" else "Pr <= P", r.p, options);
    if (options.point) try pLine(a, out, "Point Pr = P", r.point, options);
    if (options.midp) try pLine(a, out, "Mid p-Value", @max(0, r.p - r.point / 2), options);
}

const Sample = dist.SampleReport;

fn simulationInterval(a: A, out: *Out, label: []const u8, est: ?dist.Estimate, level: []const u8, opt: parse.Options) Error!void {
    try pLine(a, out, label, if (est) |v| v.p else null, opt);
    try pLine(a, out, try std.fmt.allocPrint(a, "{s}% Lower Conf Limit", .{level}), if (est) |v| v.lower else null, opt);
    try pLine(a, out, try std.fmt.allocPrint(a, "{s}% Upper Conf Limit", .{level}), if (est) |v| v.upper else null, opt);
}

fn agreementSimulation(a: A, out: *Out, family: parse.Family, sample: Sample, seed: u64, level: []const u8, opt: parse.Options) Error!void {
    const symmetry = family == .symmetry;
    const name = switch (family) {
        .kappa => "Kappa",
        .wtkappa => "Weighted Kappa",
        .symmetry => "Symmetry",
        else => unreachable,
    };
    try out.appendSlice(a, try std.fmt.allocPrint(a, "\nMonte Carlo Exact {s} Test\n\nProbability    Estimate    {s}% Confidence Limits     Samples          Seed\n\n", .{ name, level }));
    for ([_]?dist.Estimate{ sample.one_sided, sample.two_sided }, 0..) |est, i| {
        if (symmetry and i == 0) continue;
        const label = if (symmetry) "Pr >= ChiSq" else if (i == 1) "Pr >= |K|" else if (sample.right_sided) "Pr >=  K" else "Pr <=  K";
        try out.appendSlice(a, try std.fmt.allocPrint(a, "{s:<12} {s:>10} {s:>10} {s:>14}", .{ label, try probability(a, if (est) |v| v.p else null, opt.pformat), try probability(a, if (est) |v| v.lower else null, opt.pformat), try probability(a, if (est) |v| v.upper else null, opt.pformat) }));
        if (symmetry or i == 0) try out.appendSlice(a, try std.fmt.allocPrint(a, " {d:>11} {d:>13}", .{ sample.samples, seed }));
        try out.append(a, '\n');
    }
}

/// The opening of the Fisher table of a Monte Carlo test: the estimates
/// follow as a table of their own (SAS 9.4 M9 FishersExact, FishersExactMC).
pub fn fisherSimulated(a: A, out: *Out, table_probability: ?f64, opt: parse.Options) Error!void {
    try out.appendSlice(a, "\nFisher's Exact Test\n----------------------------------\n");
    if (table_probability) |p| try pLine(a, out, "Table Probability (P)", p, opt);
}
/// The Monte Carlo estimates alone, as SAS 9.4 M9 lists them after the table
/// of the asymptotic test (objects `<name>MC`).
pub fn monteCarloTable(a: A, out: *Out, family: parse.Family, sample: Sample, seed: u64, opt: parse.Options, restore: bool) Error!void {
    if (!restore and (family == .kappa or family == .wtkappa or family == .symmetry))
        return agreementSimulation(a, out, family, sample, seed, try @import("freq_risk_render.zig").confidence(a, opt.alpha), opt);
    try out.append(a, '\n');
    try simulationRows(a, out, family, sample, seed, opt);
}
pub fn monteCarlo(a: A, out: *Out, family: parse.Family, title: []const u8, table_probability: ?f64, sample: ?Sample, seed: u64, opt: parse.Options, restore: bool) Error!void {
    const level = try @import("freq_risk_render.zig").confidence(a, opt.alpha);
    if (sample) |s| {
        if (!restore and (family == .kappa or family == .wtkappa or family == .symmetry))
            return agreementSimulation(a, out, family, s, seed, level, opt);
    }
    try out.appendSlice(a, try std.fmt.allocPrint(a, "\n{s}\n", .{title}));
    if (table_probability) |p| try pLine(a, out, "Table Probability (P)", p, opt);
    try simulationRows(a, out, family, sample, seed, opt);
}
fn simulationRows(a: A, out: *Out, family: parse.Family, sample: ?Sample, seed: u64, opt: parse.Options) Error!void {
    const level = try @import("freq_risk_render.zig").confidence(a, opt.alpha);
    const symbol_for_sample = if (sample != null) parse.directionalSymbol(family) else null;
    if (symbol_for_sample) |symbol| {
        const completed = sample.?;
        try out.appendSlice(a, "Monte Carlo Estimates for the Exact Test\n\n");
        try out.appendSlice(a, try std.fmt.allocPrint(a, "One-sided Pr {s}  {s}\n", .{ if (completed.right_sided) ">=" else "<=", symbol }));
        try simulationInterval(a, out, "Estimate", completed.one_sided, level, opt);
        try out.appendSlice(a, try std.fmt.allocPrint(a, "\nTwo-sided Pr >= |{s}|\n", .{symbol}));
        try simulationInterval(a, out, "Estimate", completed.two_sided, level, opt);
    } else {
        try out.appendSlice(a, "Monte Carlo Estimate for the Exact Test\n\n");
        const label = if (sample == null) "Estimated p-Value" else if (family == .fisher) "Pr <= P" else if (family == .symmetry) "Pr >= S" else "Pr >= ChiSq";
        try simulationInterval(a, out, label, if (sample) |s| s.two_sided else null, level, opt);
    }
    try out.append(a, '\n');
    try line(a, out, "Number of Samples", try std.fmt.allocPrint(a, "{d}", .{if (sample) |s| s.samples else 0}));
    try line(a, out, "Initial Seed", try std.fmt.allocPrint(a, "{d}", .{seed}));
    if (sample == null) try out.appendSlice(a, "NOTE: Monte Carlo computation did not complete within the resource limit.\n");
}

/// The Mantel-Haenszel estimate of the common odds ratio with its
/// asymptotic and exact limits (SAS 9.4 M9 CommonOddsRatioCL).
pub fn commonOddsLimits(a: A, out: *Out, r: strata.Common, estimate: f64, lower: ?f64, upper: ?f64, alpha: f64) Error!void {
    const level = try @import("freq_risk_render.zig").confidence(a, alpha);
    try out.appendSlice(a, "\nCommon Odds Ratio\n------------------------------------\n");
    try nLine(a, out, "Mantel-Haenszel Estimate", estimate);
    try out.appendSlice(a, "\nAsymptotic Conf Limits\n");
    try nLine(a, out, try std.fmt.allocPrint(a, "{s}% Lower Conf Limit", .{level}), lower orelse std.math.nan(f64));
    try nLine(a, out, try std.fmt.allocPrint(a, "{s}% Upper Conf Limit", .{level}), upper orelse std.math.nan(f64));
    try out.appendSlice(a, "\nExact Conf Limits\n");
    try nLine(a, out, try std.fmt.allocPrint(a, "{s}% Lower Conf Limit", .{level}), r.limits.lower);
    try nLine(a, out, try std.fmt.allocPrint(a, "{s}% Upper Conf Limit", .{level}), r.limits.upper);
}
pub fn commonOdds(a: A, out: *Out, r: strata.Common, alpha: f64, options: parse.Options) Error!void {
    try out.appendSlice(a, "\nCommon Odds Ratio\n\nExact Confidence Limits\n");
    try nLine(a, out, try std.fmt.allocPrint(a, "{d}% Lower Conf Limit", .{100 * (1 - alpha)}), r.limits.lower);
    try nLine(a, out, try std.fmt.allocPrint(a, "{d}% Upper Conf Limit", .{100 * (1 - alpha)}), r.limits.upper);
    try commonOddsTest(a, out, r, options);
}
/// The exact test of the common odds ratio (SAS 9.4 M9 CommonOddsRatioTest).
pub fn commonOddsTest(a: A, out: *Out, r: strata.Common, options: parse.Options) Error!void {
    try out.appendSlice(a, "\nExact Test of H0: Common Odds Ratio = 1\n\n");
    try nLine(a, out, "Cell (1,1) Sum (S)", @floatFromInt(r.observed));
    try nLine(a, out, "Mean of S under H0", r.expected);
    try pLine(a, out, if (r.right_sided) "One-sided Pr >= S" else "One-sided Pr <= S", r.one_sided, options);
    try pLine(a, out, "Point Pr = S", r.point, options);
    if (options.midp) try pLine(a, out, "Mid p-Value", @max(0, r.one_sided - r.point / 2), options);
    try out.appendSlice(a, "\nTwo-sided P-values\n");
    try pLine(a, out, "2 * One-sided", r.two_doubled, options);
    try pLine(a, out, "Sum <= Point", r.two_probability, options);
    try pLine(a, out, "Pr >= |S - Mean|", r.two_distance, options);
}

test "Fisher rendering distinguishes observed mass from tied POINT and missing resource results" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var out: Out = .empty;
    try fisher(a, &out, .{ .first_cell = 1, .table_probability = 0.00134607618791, .left = 0.00137972809261, .right = 0.9999663480953, .p = 0.00275945618522, .point = 0.00269215237582 }, .{ .point = true, .midp = true });
    try std.testing.expect(std.mem.indexOf(u8, out.items, "0.0013") != null);
    try std.testing.expect(std.mem.indexOf(u8, out.items, "0.0027") != null);
    try std.testing.expect(std.mem.indexOf(u8, out.items, "0.0014") != null);
    out.clearRetainingCapacity();
    try testResult(a, &out, "Exact Pearson", .exhausted, .{});
    try std.testing.expect(std.mem.indexOf(u8, out.items, "resource limit") != null);
    try std.testing.expect(std.mem.indexOf(u8, out.items, "0.0000") == null);
    try std.testing.expectEqualStrings("<.0001", try probability(a, 0.000001, .default));
    try std.testing.expectEqualStrings("0.123456", try probability(a, 0.123456, .{ .named = "8.6" }));
    try std.testing.expectEqualStrings("0.289063", try probability(a, 37.0 / 128.0, .{ .named = "8.6" }));
}

/// The rows Zelen's test adds to the homogeneity tests of the odds ratios
/// (SAS 9.4 M9 EqualOddsRatios).
pub fn zelenRows(a: A, out: *Out, r: strata.Zelen, options: parse.Options) Error!void {
    try pLine(a, out, "Zelen's Exact Test (P)", r.point, options);
    try pLine(a, out, "Exact Pr <= P", r.p, options);
}
pub fn zelen(a: A, out: *Out, r: strata.Zelen, options: parse.Options) Error!void {
    try out.appendSlice(a, "\nZelen's Exact Test for Equal Odds Ratios\n\n");
    try pLine(a, out, "Zelen's Exact Test (P)", r.point, options);
    try pLine(a, out, "Exact Pr <= P", r.p, options);
}
