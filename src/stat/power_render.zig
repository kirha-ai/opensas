//! POWER listing fields preserve supplied/default order and Cartesian rows.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const engine = @import("power.zig");
const Scenario = engine.Scenario;
const Result = engine.Result;
const lists = @import("power_lists.zig");
const D = lists.Dimension;
fn label(s: Scenario, dimension: D) []const u8 {
    return switch (dimension) {
        .sides => "Number of Sides",
        .null_value => if (s.kind == .one_sample) "Null Mean" else "Null Difference",
        .alpha => "Alpha",
        .mean1 => "Group 1 Mean",
        .effect => if (s.kind == .one_sample) "Mean" else if (s.group_means) "Group 2 Mean" else "Mean Difference",
        .sigma => "Standard Deviation",
        .weight1 => if (s.group_ns) "Group 1 Sample Size" else "Group 1 Weight",
        .weight2 => if (s.group_ns) "Group 2 Sample Size" else "Group 2 Weight",
        .n => "Total Sample Size",
        .power => "Nominal Power",
    };
}
fn fixedValue(s: Scenario, dimension: D) ?f64 {
    return switch (dimension) {
        .sides => 2,
        .null_value => s.null_difference,
        .alpha => s.alpha,
        .mean1 => if (s.group_means) s.mean1 else null,
        .effect => s.difference,
        .sigma => s.sigma,
        .weight1 => if (s.kind == .two_sample) s.weight1 else null,
        .weight2 => if (s.kind == .two_sample) s.weight2 else null,
        .n => if (s.group_ns) null else s.n,
        .power => s.power,
    };
}
fn supplied(s: Scenario, dimension: D) bool {
    return switch (dimension) {
        .sides => s.sides_explicit,
        .null_value => s.null_explicit,
        .alpha => s.alpha_explicit,
        .weight1, .weight2 => s.weights_explicit or s.group_ns,
        else => true,
    };
}
/// Fixed elements list supplied parameters before defaults, each in the
/// documented internal order (S154 physical pp.7824 and 7855; SAS 9.4 runs
/// place supplied group weights between STDDEV and NTOTAL/POWER).
/// `adjust` describes rounded-down input totals (S154 physical p.7853): the
/// supplied value becomes Nominal Total Sample Size and the actual total is
/// either one fixed element or an `Actual N Total` column (SAS 9.4 runs of
/// 2026-11-29: a column whenever NTOTAL varies or the actual totals differ).
const Adjust = struct { any: bool = false, column: bool = false, actual: f64 = 0 };
fn adjustment(results: []const Result, varying: [lists.dimension_count]bool) Adjust {
    var a: Adjust = .{};
    for (results) |r| a.any = a.any or r.nominal != null;
    if (!a.any) return a;
    a.actual = results[0].sample_size;
    a.column = varying[@intFromEnum(D.n)];
    for (results) |r| a.column = a.column or r.sample_size != a.actual;
    return a;
}
fn fixed(cx: proc.ProcCtx, out: *std.ArrayList(u8), s: Scenario, varying: [lists.dimension_count]bool, adjust: Adjust) diag.Error!void {
    try out.appendSlice(cx.arena, "The POWER Procedure\n");
    try out.appendSlice(cx.arena, if (s.kind == .one_sample) "One-Sample t Test for Mean\n" else "Two-Sample t Test for Mean Difference\n");
    try out.appendSlice(cx.arena, "\nFixed Scenario Elements\n\nDistribution Normal\nMethod Exact\n");
    for ([_]bool{ true, false }) |pass| for (0..lists.dimension_count) |j| {
        const dimension: D = @enumFromInt(j);
        if (varying[j] or supplied(s, dimension) != pass) continue;
        if (dimension == .sides) {
            const code: []const u8 = if (s.sides == 1) "1" else if (s.sides == 3) "U" else if (s.sides == 4) "L" else "2";
            try out.appendSlice(cx.arena, try std.fmt.allocPrint(cx.arena, "{s} {s}\n", .{ label(s, dimension), code }));
            continue;
        }
        const v = fixedValue(s, dimension) orelse continue;
        // Rounded GROUPNS (scalar only): both nominal sizes, then both actual.
        if (s.group_ns and adjust.any and (dimension == .weight1 or dimension == .weight2)) {
            if (dimension == .weight2) continue;
            try out.appendSlice(cx.arena, try std.fmt.allocPrint(cx.arena, "Nominal Group 1 Sample Size {d}\nNominal Group 2 Sample Size {d}\n", .{ s.weight1, s.weight2 }));
            if (!s.nfractional) try out.appendSlice(cx.arena, try std.fmt.allocPrint(cx.arena, "Actual Group 1 Sample Size {d}\nActual Group 2 Sample Size {d}\n", .{ @floor(s.weight1), @floor(s.weight2) }));
            continue;
        }
        if (dimension == .n and adjust.any) {
            try out.appendSlice(cx.arena, try std.fmt.allocPrint(cx.arena, "Nominal Total Sample Size {d}\n", .{v}));
            if (!adjust.column) try out.appendSlice(cx.arena, try std.fmt.allocPrint(cx.arena, "Actual Total Sample Size {d}\n", .{adjust.actual}));
            continue;
        }
        try out.appendSlice(cx.arena, try std.fmt.allocPrint(cx.arena, "{s} {d}\n", .{ label(s, dimension), v }));
    };
    try out.appendSlice(cx.arena, "\n");
}
/// SAS 9.4 prints powers outside [0.001, 0.999] as bounds (2026-11-29 runs):
/// one-sample mean=1 stddev=1 gives 0.999 at N=27 and >.999 at N=28, whose
/// exact power still rounds to 0.999, so the comparison is on the unrounded
/// value; at the null, alpha=0.0005 gives <.001 and alpha=0.0012 gives 0.001.
pub fn probability(a: std.mem.Allocator, p: f64) ![]const u8 {
    if (p > 0.999) return ">.999";
    if (p < 0.001) return "<.001";
    return std.fmt.allocPrint(a, "{d:.3}", .{p});
}

fn precision(values: []const ?f64) usize {
    var scale: f64 = 1;
    for (0..7) |digits| {
        var fits = true;
        for (values) |optional| if (optional) |x| {
            if (@abs(@round(x * scale) / scale - x) > 8 * std.math.floatEps(f64) * @abs(x)) fits = false;
        };
        if (fits) return digits;
        scale *= 10;
    }
    return 7;
}
fn numeric(a: std.mem.Allocator, x: ?f64, digits: usize) ![]const u8 {
    const v = x orelse return ".";
    return switch (digits) {
        0 => std.fmt.allocPrint(a, "{d:.0}", .{v}),
        1 => std.fmt.allocPrint(a, "{d:.1}", .{v}),
        2 => std.fmt.allocPrint(a, "{d:.2}", .{v}),
        3 => std.fmt.allocPrint(a, "{d:.3}", .{v}),
        4 => std.fmt.allocPrint(a, "{d:.4}", .{v}),
        5 => std.fmt.allocPrint(a, "{d:.5}", .{v}),
        6 => std.fmt.allocPrint(a, "{d:.6}", .{v}),
        else => std.fmt.allocPrint(a, "{d}", .{v}),
    };
}
/// One listing for one analysis statement: scalar when nothing varies.
pub fn listing(cx: proc.ProcCtx, out: *std.ArrayList(u8), rows: []const Scenario, results: []const Result, grid: lists.Grid) diag.Error!void {
    const varying = grid.varying();
    const s = rows[0];
    var table = false;
    for (varying) |v| table = table or v;
    const adjust = adjustment(results, varying);
    try fixed(cx, out, s, varying, adjust);
    const inverse = s.n == null;
    const fractional = inverse and s.nfractional;
    try out.appendSlice(cx.arena, if (fractional) "Computed Ceiling N Total\n\n" else if (inverse) "Computed N Total\n\n" else "Computed Power\n\n");
    const upper = [lists.dimension_count][]const u8{ "", "Null", "", "", if (s.kind == .one_sample or s.group_means) "" else "Mean", "Std", "", "", if (adjust.any) "Nominal" else "N", "Nominal" };
    const lower = [lists.dimension_count][]const u8{ "Sides", if (s.kind == .one_sample) "Mean" else "Diff", "Alpha", "Mean1", if (s.kind == .one_sample) "Mean" else if (s.group_means) "Mean2" else "Diff", "Dev", if (s.group_ns) "N1" else "Weight1", if (s.group_ns) "N2" else "Weight2", if (adjust.any) "N Total" else "Total", "Power" };
    // The three-line `Actual / N / Total` header sits above the other stacks.
    if (adjust.column) try out.appendSlice(cx.arena, "Actual\n");
    for (varying, 0..) |include, j| if (include and upper[j].len > 0) {
        try out.appendSlice(cx.arena, upper[j]);
        try out.appendSlice(cx.arena, " ");
    };
    if (inverse) try out.appendSlice(cx.arena, if (fractional) "Fractional Actual Ceiling" else "Actual N");
    if (adjust.column) try out.appendSlice(cx.arena, "N");
    try out.appendSlice(cx.arena, "\n");
    if (table) try out.appendSlice(cx.arena, "Index ");
    for (varying, 0..) |include, j| if (include) {
        try out.appendSlice(cx.arena, lower[j]);
        try out.appendSlice(cx.arena, " ");
    };
    if (adjust.column) try out.appendSlice(cx.arena, "Total ");
    try out.appendSlice(cx.arena, if (fractional) "N Total Power N Total\n\n" else if (inverse) "Power Total\n\n" else "Power\n\n");
    var digits: [lists.dimension_count]usize = undefined;
    for (grid.axes, 0..) |axis, j| digits[j] = precision(axis);
    for (results, 0..) |result, index| {
        if (table) try out.appendSlice(cx.arena, try std.fmt.allocPrint(cx.arena, "{d} ", .{index + 1}));
        const row = grid.row(index);
        for (varying, 0..) |include, j| if (include) {
            try out.appendSlice(cx.arena, try numeric(cx.arena, row[j], digits[j]));
            try out.appendSlice(cx.arena, " ");
        };
        if (adjust.column) try out.appendSlice(cx.arena, try std.fmt.allocPrint(cx.arena, "{d:.0} ", .{result.sample_size}));
        if (result.fractional) |x| try out.appendSlice(cx.arena, try std.fmt.allocPrint(cx.arena, "{d:.6} ", .{x}));
        try out.appendSlice(cx.arena, try probability(cx.arena, result.power));
        if (inverse) try out.appendSlice(cx.arena, try std.fmt.allocPrint(cx.arena, " {d:.0}", .{result.sample_size}));
        try out.appendSlice(cx.arena, "\n");
    }
    try out.appendSlice(cx.arena, "\n");
}

test "STAT-POWER-008 numeric column precision preserves decimal scenario values" {
    const t = std.testing;
    try t.expectEqual(@as(usize, 1), precision(&.{ 1, 1.5, 2 }));
    try t.expectEqual(@as(usize, 0), precision(&.{ 30, 50, 70, 100 }));
    const text = try numeric(t.allocator, 1, precision(&.{ 1, 1.5, 2 }));
    defer t.allocator.free(text);
    try t.expectEqualStrings("1.0", text);
}

test "STAT-POWER-008 tiny signed scenario values survive mixed zero columns" {
    const t = std.testing;
    const values = [_]?f64{ 0, 1e-20, -1e-20 };
    const digits = precision(&values);
    try t.expectEqual(@as(usize, 7), digits);
    for (values) |value| {
        const text = try numeric(t.allocator, value, digits);
        defer t.allocator.free(text);
        const restored = try std.fmt.parseFloat(f64, text);
        try t.expectEqual(value.?, restored);
        if (value.? != 0) try t.expect(restored != 0);
    }
}

test "STAT-POWER-002 probabilities outside the three-decimal range print as bounds" {
    const t = std.testing;
    const means = @import("power_means.zig");
    const d: means.Design = .{ .kind = .one_sample, .difference = 1, .sigma = 1 };
    // SAS 9.4 listing: N=27 0.999, N=28 >.999 (exact value below 0.9995).
    try t.expect(d.power(27) <= 0.999 and d.power(27) >= 0.9985);
    try t.expect(d.power(28) > 0.999 and d.power(28) < 0.9995);
    const Case = struct { p: f64, text: []const u8 };
    for ([_]Case{ .{ .p = d.power(27), .text = "0.999" }, .{ .p = d.power(28), .text = ">.999" }, .{ .p = 1, .text = ">.999" }, .{ .p = 0.0005, .text = "<.001" }, .{ .p = 0.0012, .text = "0.001" }, .{ .p = 0.05, .text = "0.050" } }) |c| {
        var arena = std.heap.ArenaAllocator.init(t.allocator);
        defer arena.deinit();
        try t.expectEqualStrings(c.text, try probability(arena.allocator(), c.p));
    }
}
