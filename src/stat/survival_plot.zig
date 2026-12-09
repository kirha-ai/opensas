//! Native SVG of PROC LIFETEST's default product-limit survival plot
//! (`SurvivalPlot`, template Stat.Lifetest.Graphics.ProductLimitSurvival).
//!
//! One step function per stratum from (0, 1) through every event time, carried on to
//! the largest time when that observation is censored; a plus mark at each
//! censored observation; the survival axis fixed to 0..1; the time axis from 0
//! with the ticks of `timeAxis`; time formats and TITLE statements do not
//! appear in the graph. Colours and layout are opensas's own.
const std = @import("std");
const svg = @import("graphics_svg.zig");
const A = std.mem.Allocator;
const W = std.Io.Writer;

pub const Point = struct { time: f64, survival: f64 };
/// `steps` starts at (0, 1); the estimate holds from each point to the next.
pub const Curve = struct { label: []const u8, steps: []const Point, censored: []const Point };
pub const Plot = struct {
    curves: []const Curve,
    time_label: []const u8,
    /// A STRATA analysis has the plural heading and a legend below the graph.
    stratified: bool,
    /// Legend title: the STRATA variable; null with several variables.
    legend_title: ?[]const u8 = null,
    /// A WEIGHT analysis is headed "Adjusted Product-Limit".
    weighted: bool = false,
};

pub const Axis = struct { step: f64, ticks: usize, decimals: usize, high: f64 };

/// The time axis for a largest time `top`: the
/// tick step is 1, 2, 2.5 or 5 times a power of ten chosen from top/6, and one
/// more tick is added when it lies within 0.3 of a step beyond the data. Null
/// outside the supported range.
pub fn timeAxis(top: f64) ?Axis {
    if (!(top >= 0.005 and top <= 1.8e7)) return null;
    const raw = top / 6;
    var exponent: f64 = @floor(std.math.log10(raw));
    var unit = std.math.pow(f64, 10, exponent);
    const m = raw / unit;
    const slack = 1e-9;
    var mantissa: f64 = if (m <= 1 + slack) 1 else if (m < 2) 2 else if (m <= 2.5 + slack) 2.5 else if (m <= 5 + slack) 5 else 10;
    // A largest time of exactly 12 times a power of ten: SAS takes 2.5 steps
    // for some and 2 steps for others, so only the supported cases are drawn.
    if (@abs(m - 2) <= slack) {
        mantissa = for ([_]f64{ 0.012, 12, 120, 1200, 12000, 120000, 12000000 }) |v| {
            if (top == v) break 2.5;
        } else if (top == 0.12 or top == 1.2) 2 else return null;
    }
    if (mantissa == 10) {
        mantissa = 1;
        exponent += 1;
        unit *= 10;
    }
    const step = mantissa * unit;
    var count = @floor(top / step + slack);
    var high = top;
    if (top - count * step > slack * step and (count + 1) * step - top <= 0.3 * step * (1 + slack)) {
        count += 1;
        high = count * step;
    }
    const places = -exponent + @as(f64, if (mantissa == 2.5) 1 else 0);
    return .{ .step = step, .ticks = @as(usize, @intFromFloat(count)) + 1, .decimals = @intFromFloat(@max(places, 0)), .high = high };
}

const colors = [_][]const u8{ "#445694", "#a23a2e", "#01665e", "#543005", "#9d3cdb", "#7f8e1f", "#2597fa", "#b26084", "#d17800", "#47a82a", "#b38ef3", "#f9da04" };
const dashes = [_][]const u8{ "", "6 3", "2 2", "9 3 2 3" };

fn textWidth(s: []const u8) f64 {
    return 7 * @as(f64, @floatFromInt(std.unicode.utf8CountCodepoints(s) catch s.len));
}

const left: f64 = 72;
const right: f64 = 620;
const top_edge: f64 = 40;
const bottom: f64 = 392;
const pad: f64 = 8;

const Scale = struct {
    high: f64,
    fn x(s: Scale, time: f64) f64 {
        const origin = left + 0.05 * (right - left);
        return origin + (right - pad - origin) * time / s.high;
    }
    fn y(_: Scale, survival: f64) f64 {
        return bottom - pad - (bottom - top_edge - 2 * pad) * survival;
    }
};

/// Whether any curve or censoring mark enters the box.
fn occupied(p: Plot, s: Scale, x0: f64, x1: f64, y0: f64, y1: f64) bool {
    for (p.curves) |c| {
        for (c.censored) |m| {
            const x = s.x(m.time);
            const y = s.y(m.survival);
            if (x + 4 >= x0 and x - 4 <= x1 and y + 4 >= y0 and y - 4 <= y1) return true;
        }
        for (c.steps[1..], c.steps[0 .. c.steps.len - 1]) |next, prior| {
            // The horizontal run, then the drop at its end.
            const a = s.x(prior.time);
            const b = s.x(next.time);
            const level = s.y(prior.survival);
            if (b >= x0 and a <= x1 and level >= y0 and level <= y1) return true;
            if (b >= x0 and b <= x1 and s.y(next.survival) >= y0 and level <= y1) return true;
        }
    }
    return false;
}

fn draw(a: A, w: *W, p: Plot, axis: Axis) !void {
    const s: Scale = .{ .high = axis.high };
    const heading = try std.fmt.allocPrint(a, "{s}Product-Limit Survival Estimate{s}", .{ if (p.weighted) "Adjusted " else "", if (p.stratified) "s" else "" });
    // Legend entries below the axis, as many columns as the widest one allows.
    var entry: f64 = 0;
    for (p.curves) |c| entry = @max(entry, textWidth(c.label) + 52);
    const title_width: f64 = if (p.legend_title) |t| textWidth(t) + 16 else 0;
    const width: f64 = @max(640, title_width + entry + 40);
    const per_row: usize = @max(1, @as(usize, @intFromFloat((width - 40 - title_width) / @max(entry, 1))));
    const rows: usize = if (p.stratified) (p.curves.len + per_row - 1) / per_row else 0;
    const height: f64 = 440 + (if (rows > 0) 18 * @as(f64, @floatFromInt(rows)) + 14 else 0);
    try w.print("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"{d}\" height=\"{d}\" viewBox=\"0 0 {d} {d}\" role=\"img\" aria-labelledby=\"title\" data-kind=\"survivalplot\">\n<title id=\"title\">{s}</title>\n", .{ width, height, width, height, heading });
    try w.writeAll("<style>text{font-family:system-ui,sans-serif;fill:#1d2935;font-size:12px}.heading{font-size:15px;font-weight:600}.axes path{stroke:#75808a;fill:none}.step,.censor,.key{fill:none;stroke-width:1.4}.box{fill:white;stroke:#c5cbd1}</style>\n");
    try w.print("<rect width=\"100%\" height=\"100%\" fill=\"white\"/><text class=\"heading\" x=\"{d}\" y=\"24\" text-anchor=\"middle\">{s}</text>\n", .{ width / 2, heading });
    try w.print("<g class=\"axes\"><path d=\"M{d} {d}V{d}H{d}V{d}Z\"/>\n", .{ left, top_edge, bottom, right, top_edge });
    for (0..axis.ticks) |i| {
        const t = @as(f64, @floatFromInt(i)) * axis.step;
        try w.print("<path d=\"M{d:.2} {d}v5\"/><text class=\"tick-x\" x=\"{d:.2}\" y=\"{d}\" text-anchor=\"middle\">{d:.[5]}</text>\n", .{ s.x(t), bottom, s.x(t), bottom + 19, t, axis.decimals });
    }
    for (0..6) |i| {
        const v = @as(f64, @floatFromInt(i)) / 5;
        try w.print("<path d=\"M{d} {d:.2}h-5\"/><text class=\"tick-y\" x=\"{d}\" y=\"{d:.2}\" text-anchor=\"end\">{d:.1}</text>\n", .{ left, s.y(v), left - 8, s.y(v) + 4, v });
    }
    try w.print("</g>\n<text class=\"axis-x\" x=\"{d}\" y=\"{d}\" text-anchor=\"middle\">", .{ (left + right) / 2, bottom + 38 });
    try svg.escaped(w, p.time_label);
    try w.print("</text>\n<text class=\"axis-y\" transform=\"translate(22 {d}) rotate(-90)\" text-anchor=\"middle\">Survival Probability</text>\n", .{(top_edge + bottom) / 2});
    var marked = false;
    for (p.curves, 0..) |c, k| {
        const color = colors[k % colors.len];
        const dash = dashes[(k / colors.len) % dashes.len];
        try w.print("<g class=\"stratum\" data-stratum=\"{d}\" data-label=\"", .{k + 1});
        try svg.escaped(w, c.label);
        try w.print("\" stroke=\"{s}\">\n<path class=\"step\" stroke-dasharray=\"{s}\" data-points=\"", .{ color, dash });
        for (c.steps, 0..) |q, i| try w.print("{s}{d},{d}", .{ if (i == 0) "" else " ", q.time, q.survival });
        try w.print("\" d=\"M{d:.2} {d:.2}", .{ s.x(c.steps[0].time), s.y(c.steps[0].survival) });
        for (c.steps[1..]) |q| try w.print("H{d:.2}V{d:.2}", .{ s.x(q.time), s.y(q.survival) });
        try w.writeAll("\"/>\n");
        for (c.censored) |m| {
            marked = true;
            try w.print("<path class=\"censor\" data-x=\"{d}\" data-y=\"{d}\" d=\"M{d:.2} {d:.2}h8m-4 -4v8\"/>\n", .{ m.time, m.survival, s.x(m.time) - 4, s.y(m.survival) });
        }
        try w.writeAll("</g>\n");
    }
    if (marked) {
        // Top right, or bottom left when the curves are in the way there.
        const box_width: f64 = 86;
        const upper = !occupied(p, s, right - box_width - 6, right, top_edge, top_edge + 28) or occupied(p, s, left, left + box_width + 6, bottom - 28, bottom);
        const bx = if (upper) right - box_width - 5 else left + 5;
        const by = if (upper) top_edge + 5 else bottom - 25;
        try w.print("<g class=\"censored-key\" data-position=\"{s}\"><rect class=\"box\" x=\"{d}\" y=\"{d}\" width=\"{d}\" height=\"20\"/><text x=\"{d}\" y=\"{d}\">+ Censored</text></g>\n", .{ if (upper) "topright" else "bottomleft", bx, by, box_width, bx + 8, by + 14 });
    }
    if (p.stratified) {
        const block = title_width + entry * @as(f64, @floatFromInt(@min(per_row, p.curves.len)));
        const start = (width - block) / 2;
        try w.writeAll("<g class=\"legend\">");
        try w.print("<rect class=\"box\" x=\"{d:.2}\" y=\"442\" width=\"{d:.2}\" height=\"{d}\"/>", .{ start - 8, block + 16, 18 * rows + 6 });
        if (p.legend_title) |t| {
            try w.print("<text class=\"legend-title\" x=\"{d:.2}\" y=\"457\">", .{start});
            try svg.escaped(w, t);
            try w.writeAll("</text>");
        }
        for (p.curves, 0..) |c, k| {
            const x = start + title_width + entry * @as(f64, @floatFromInt(k % per_row));
            const y = 457 + 18 * @as(f64, @floatFromInt(k / per_row));
            try w.print("<path class=\"key\" stroke=\"{s}\" stroke-dasharray=\"{s}\" d=\"M{d:.2} {d}h30\"/><text class=\"legend-entry\" x=\"{d:.2}\" y=\"{d}\">", .{ colors[k % colors.len], dashes[(k / colors.len) % dashes.len], x, y - 4, x + 36, y });
            try svg.escaped(w, c.label);
            try w.writeAll("</text>");
        }
        try w.writeAll("</g>\n");
    }
    try w.writeAll("</svg>\n");
}

/// `axis` is `timeAxis` of the largest time of the plot.
pub fn render(a: A, p: Plot, axis: Axis) error{OutOfMemory}![]const u8 {
    var out: W.Allocating = .init(a);
    draw(a, &out.writer, p, axis) catch return error.OutOfMemory;
    return out.written();
}

/// The ODS identity of the `SurvivalPlot` object: a STRATA
/// analysis has one per step or BY group, a one-sample analysis files it under
/// Stratum1. `by` is the 1-based BY group.
pub fn object(a: A, stratified: bool, by: ?usize) !svg.graph_ods.Object {
    const group = if (by) |n| try std.fmt.allocPrint(a, ".ByGroup{d}", .{n}) else "";
    return .{
        .name = .SurvivalPlot,
        .label = if (stratified) "Survival Curves" else "Survival Curve",
        .template = "Stat.Lifetest.Graphics.ProductLimitSurvival",
        .path = try std.fmt.allocPrint(a, "Lifetest{s}{s}.SurvivalPlot", .{ group, if (stratified) "" else ".Stratum1" }),
    };
}

test "survival plot time axis: the steps and extra ticks SAS draws" {
    const cases = [_]struct { top: f64, step: f64, ticks: usize, high: f64 }{
        .{ .top = 5, .step = 1, .ticks = 6, .high = 5 },
        .{ .top = 5.8, .step = 1, .ticks = 7, .high = 6 },
        .{ .top = 6.1, .step = 2, .ticks = 4, .high = 6.1 },
        .{ .top = 7.3, .step = 2, .ticks = 4, .high = 7.3 },
        .{ .top = 7.4, .step = 2, .ticks = 5, .high = 8 },
        .{ .top = 11.999, .step = 2, .ticks = 7, .high = 12 },
        .{ .top = 12, .step = 2.5, .ticks = 6, .high = 12.5 },
        .{ .top = 13, .step = 2.5, .ticks = 6, .high = 13 },
        .{ .top = 15, .step = 2.5, .ticks = 7, .high = 15 },
        .{ .top = 15.2, .step = 5, .ticks = 4, .high = 15.2 },
        .{ .top = 18.4, .step = 5, .ticks = 4, .high = 18.4 },
        .{ .top = 18.5, .step = 5, .ticks = 5, .high = 20 },
        .{ .top = 30, .step = 5, .ticks = 7, .high = 30 },
        .{ .top = 30.5, .step = 10, .ticks = 4, .high = 30.5 },
        .{ .top = 61, .step = 20, .ticks = 4, .high = 61 },
        .{ .top = 1.2, .step = 0.2, .ticks = 7, .high = 1.2 },
        .{ .top = 1.201, .step = 0.25, .ticks = 6, .high = 1.25 },
        .{ .top = 365, .step = 100, .ticks = 4, .high = 365 },
        .{ .top = 9999, .step = 2000, .ticks = 6, .high = 10000 },
        .{ .top = 6172835, .step = 2000000, .ticks = 4, .high = 6172835 },
    };
    for (cases) |c| {
        const axis = timeAxis(c.top).?;
        errdefer std.debug.print("top {d}: {any}\n", .{ c.top, axis });
        try std.testing.expectApproxEqRel(c.step, axis.step, 1e-12);
        try std.testing.expectEqual(c.ticks, axis.ticks);
        try std.testing.expectApproxEqRel(c.high, axis.high, 1e-12);
    }
    try std.testing.expectEqual(@as(usize, 1), timeAxis(13).?.decimals);
    try std.testing.expectEqual(@as(usize, 2), timeAxis(1.5).?.decimals);
    try std.testing.expectEqual(@as(usize, 0), timeAxis(125).?.decimals);
    try std.testing.expectEqual(@as(usize, 4), timeAxis(0.012).?.decimals);
    // Largest times 0.006, 12 million and 18 million (SAS graphs).
    try std.testing.expectEqual(@as(usize, 7), timeAxis(0.006).?.ticks);
    try std.testing.expectEqual(@as(usize, 3), timeAxis(0.006).?.decimals);
    try std.testing.expectEqual(@as(f64, 2.5e6), timeAxis(12e6).?.step);
    try std.testing.expectEqual(@as(usize, 6), timeAxis(12e6).?.ticks);
    try std.testing.expectEqual(@as(f64, 5e6), timeAxis(1.8e7).?.step);
    try std.testing.expectEqual(@as(usize, 4), timeAxis(1.8e7).?.ticks);
    // Unsupported: no times above zero, tiny or huge times, other exact 12s.
    for ([_]f64{ 0, 0.001, 0.0049, 1.9e7, 1200000, std.math.nan(f64) }) |top| try std.testing.expectEqual(@as(?Axis, null), timeAxis(top));
}

test "survival plot draws steps, censoring marks and an escaped legend" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const p: Plot = .{ .stratified = true, .time_label = "Months <x>", .legend_title = "Arm", .curves = &.{
        .{ .label = "A&B", .steps = &.{ .{ .time = 0, .survival = 1 }, .{ .time = 2, .survival = 0.5 }, .{ .time = 8, .survival = 0.5 } }, .censored = &.{.{ .time = 8, .survival = 0.5 }} },
        .{ .label = "C", .steps = &.{ .{ .time = 0, .survival = 1 }, .{ .time = 4, .survival = 0 } }, .censored = &.{} },
    } };
    const bytes = try render(a, p, timeAxis(8).?);
    for ([_][]const u8{ "data-points=\"0,1 2,0.5 8,0.5\"", "class=\"censor\" data-x=\"8\" data-y=\"0.5\"", "data-label=\"A&amp;B\"", "Months &lt;x&gt;", "Product-Limit Survival Estimates</title>", "data-position=\"topright\"" }) |want|
        try std.testing.expect(std.mem.indexOf(u8, bytes, want) != null);
    // A curve that stays at 1 up to the right edge moves the key out of its way.
    const flat: Plot = .{ .stratified = false, .weighted = true, .time_label = "t", .curves = &.{.{ .label = "", .steps = &.{ .{ .time = 0, .survival = 1 }, .{ .time = 8, .survival = 1 } }, .censored = &.{.{ .time = 8, .survival = 1 }} }} };
    const moved = try render(a, flat, timeAxis(8).?);
    try std.testing.expect(std.mem.indexOf(u8, moved, "data-position=\"bottomleft\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, moved, "Adjusted Product-Limit Survival Estimate</title>") != null);
    try std.testing.expect(std.mem.indexOf(u8, moved, "class=\"legend\"") == null);
}
