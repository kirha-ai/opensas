//! PsfAndPsTSqPlot of PROC CLUSTER ("Criteria for the Number of Clusters"),
//! SAS/STAT 15.4 ch.40 "ODS Graphics".
//!
//! Verified against SAS 9.4 ODS TRACE, ODS OUTPUT of the plot data, the graph
//! template and SVG output (invented data): drawn before the Dendrogram when
//! PSEUDO is in effect; the data are the generations with a nonmissing pseudo
//! F; two panels share the integer axis "Number of Clusters", pseudo F above
//! pseudo t-squared, both value axes from zero, a line through the nonmissing
//! values in axis order; a panel without values is an empty frame; without any
//! pseudo F SAS warns and draws no graph. Above 200 clusters SAS warns about
//! MAXCLUS= and still plots every generation.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const svg = @import("graphics_svg.zig");
const A = std.mem.Allocator;
const W = std.Io.Writer;

const title = "Criteria for the Number of Clusters";
const template = "Stat.Cluster.Graphics.PsfAndPsTSqPlot";
/// p.2493 MAXCLUS=.
const max_clusters = 200;

/// One generation of the cluster history; `t2` is NaN where missing.
pub const Point = struct { ncl: usize, f: f64, t2: f64 };

/// The plot data of a history, in history order (number of clusters falling).
pub fn points(a: A, merges: anytype) error{OutOfMemory}![]const Point {
    var out: std.ArrayList(Point) = .empty;
    for (merges) |m| if (!std.math.isNan(m.f)) try out.append(a, .{ .ncl = m.ncl, .f = m.f, .t2 = m.t2 });
    return out.items;
}

/// A step of 1, 2, 5 or 2.5 times a power of ten giving at most about six
/// intervals.
fn step(span: f64, integer: bool) f64 {
    const raw = span / 6;
    if (integer and raw <= 1) return 1;
    const unit = std.math.pow(f64, 10, @floor(std.math.log10(raw)));
    for ([_]f64{ 1, 2, 2.5, 5 }) |m| {
        if (integer and m * unit != @floor(m * unit)) continue;
        if (raw <= m * unit * (1 + 1e-9)) return m * unit;
    }
    return 10 * unit;
}

fn ticks(a: A, w: *W, b: svg.Bounds, horizontal: bool) !void {
    const range = if (horizontal) b.x else b.y;
    const d = step(range.hi - range.lo, horizontal);
    // ponytail: ticks at multiples of the step inside the axis range; SAS pads
    // some axes by one more tick.
    const first = @ceil(range.lo / d - 1e-9);
    for (0..12) |i| {
        const v = (first + @as(f64, @floatFromInt(i))) * d;
        if (v > range.hi + d * 1e-9) break;
        try svg.tick(a, w, b, horizontal, v, v);
    }
}

fn draw(a: A, w: *W, data: []const Point) !void {
    var x: svg.Range = .{};
    for (data) |p| x.add(@floatFromInt(p.ncl));
    const margin = if (x.hi > x.lo) (x.hi - x.lo) * 0.01 else 1;
    x = .{ .lo = x.lo - margin, .hi = x.hi + margin };
    try w.print("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"700\" height=\"520\" viewBox=\"0 0 700 520\" role=\"img\" aria-labelledby=\"title\" data-kind=\"psfandpstsq\">\n<title id=\"title\">{s}</title>\n", .{title});
    try w.writeAll("<style>text{font-family:system-ui,sans-serif;fill:#1d2935;font-size:12px}.heading{font-size:15px;font-weight:600}.axes path{stroke:#75808a;fill:none}.series{stroke:#244f85;fill:none;stroke-width:1.2}.point{fill:#244f85}</style>\n");
    try w.print("<rect width=\"100%\" height=\"100%\" fill=\"white\"/><text class=\"heading\" x=\"350\" y=\"22\" text-anchor=\"middle\">{s}</text>\n", .{title});
    const panels = [_]struct { id: []const u8, label: []const u8, top: f64, bottom: f64 }{
        .{ .id = "psf", .label = "Pseudo F", .top = 40, .bottom = 250 },
        .{ .id = "pstsq", .label = "Pseudo T-Squared", .top = 262, .bottom = 462 },
    };
    for (panels, 0..) |panel, k| {
        var y: svg.Range = .{ .lo = 0, .hi = 0 };
        var count: usize = 0;
        for (data) |p| {
            const v = if (k == 0) p.f else p.t2;
            if (std.math.isNan(v)) continue;
            y.add(v);
            count += 1;
        }
        // ponytail: an axis of zeros only runs to one.
        if (y.hi == 0) y.hi = 1;
        y.hi *= 1.03;
        const b: svg.Bounds = .{ .x = x, .y = y, .top = panel.top, .bottom = panel.bottom };
        try w.print("<g class=\"panel\" data-panel=\"{s}\" data-points=\"{d}\">\n<g class=\"axes\"><path d=\"M{d} {d}V{d}H{d}V{d}Z\"/>\n", .{ panel.id, count, svg.Bounds.left, panel.top, panel.bottom, svg.Bounds.right, panel.top });
        if (k == 1) try ticks(a, w, b, true);
        if (count > 0) try ticks(a, w, b, false);
        try w.writeAll("</g>\n");
        if (count > 0) {
            try w.print("<text class=\"axis-y\" transform=\"translate(18 {d}) rotate(-90)\" text-anchor=\"middle\">{s}</text>\n<polyline class=\"series\" points=\"", .{ (panel.top + panel.bottom) / 2, panel.label });
            for (data) |p| {
                const v = if (k == 0) p.f else p.t2;
                if (!std.math.isNan(v)) try w.print("{d:.2},{d:.2} ", .{ b.px(@floatFromInt(p.ncl)), b.py(v) });
            }
            try w.writeAll("\"/>\n");
            for (data) |p| {
                const v = if (k == 0) p.f else p.t2;
                if (!std.math.isNan(v)) try w.print("<circle class=\"point\" r=\"1\" cx=\"{d:.2}\" cy=\"{d:.2}\" data-panel=\"{s}\" data-clusters=\"{d}\" data-value=\"{d}\"/>\n", .{ b.px(@floatFromInt(p.ncl)), b.py(v), panel.id, p.ncl, v });
            }
        }
        try w.writeAll("</g>\n");
    }
    try w.writeAll("<text class=\"axis-x\" x=\"374\" y=\"504\" text-anchor=\"middle\">Number of Clusters</text>\n</svg>\n");
}

pub fn render(a: A, data: []const Point) diag.Error![]const u8 {
    std.debug.assert(data.len > 0);
    var out: W.Allocating = .init(a);
    draw(a, &out.writer, data) catch return error.OutOfMemory;
    return out.written();
}

/// One BY group's graph (`group` is null without BY), or the warning SAS
/// writes instead. True when a warning was written.
pub fn graph(cx: proc.ProcCtx, l0: usize, data: []const Point, group: ?usize) diag.Error!bool {
    const a = cx.arena;
    if (data.len == 0) {
        try cx.diags.warnStatus(l0, "Insufficient data to produce '" ++ template ++ "' Graph.", .{});
        return true;
    }
    var most: usize = 0;
    for (data) |p| most = @max(most, p.ncl);
    if (most > max_clusters) try cx.diags.warnStatus(l0, "MAXCLUS option value {d} is less than the number of clusters ({d}). Plots may be right truncated to preserve resolution.", .{ max_clusters, most });
    const path = if (group) |g|
        try std.fmt.allocPrint(a, "Cluster.ByGroup{d}.PsfAndPsTSqPlot", .{g})
    else
        "Cluster.PsfAndPsTSqPlot";
    try cx.graphics.?.queue(group orelse 1, "psfandpstsq", try render(a, data), .{ .name = .PsfAndPsTSqPlot, .label = title, .template = template, .path = path });
    return most > max_clusters;
}

test "PsfAndPsTSqPlot plots the nonmissing values of each panel" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const nan = std.math.nan(f64);
    const data = try points(a, &[_]Point{
        .{ .ncl = 3, .f = 50, .t2 = nan },
        .{ .ncl = 2, .f = 20, .t2 = 8 },
        .{ .ncl = 1, .f = nan, .t2 = 20 },
    });
    try std.testing.expectEqual(@as(usize, 2), data.len);
    const bytes = try render(a, data);
    for ([_][]const u8{
        "data-panel=\"psf\" data-points=\"2\"",
        "data-panel=\"pstsq\" data-points=\"1\"",
        "data-panel=\"psf\" data-clusters=\"3\" data-value=\"50\"",
        "data-panel=\"psf\" data-clusters=\"2\" data-value=\"20\"",
        "data-panel=\"pstsq\" data-clusters=\"2\" data-value=\"8\"",
        ">Pseudo F</text>",
        ">Pseudo T-Squared</text>",
        ">Number of Clusters</text>",
    }) |want| try std.testing.expect(std.mem.indexOf(u8, bytes, want) != null);
    try std.testing.expect(std.mem.indexOf(u8, bytes, "data-clusters=\"1\"") == null);
    // A single generation without t-squared leaves the lower frame empty.
    const one = try render(a, data[0..1]);
    try std.testing.expect(std.mem.indexOf(u8, one, ">Pseudo T-Squared</text>") == null);
}
