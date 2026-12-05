//! Native scree and variance plot (PROC PRINCOMP default graph, object
//! ScreePlot, template Stat.Princomp.Graphics.ScreePlot2).
//!
//! Verified against SAS 9.4 ODS SVG output (invented data): two panels, the
//! eigenvalues on the left and the proportion (solid) and cumulative (dotted)
//! proportion of variance on the right, both against the component number;
//! the program TITLEs and BY lines are not part of the image. The axis rule
//! below reproduces the SAS ticks of those runs (2 to 14 components, and
//! two-variable correlations swept over the eigenvalue range).
const std = @import("std");
const svg = @import("graphics_svg.zig");
const A = std.mem.Allocator;
const W = std.Io.Writer;

pub const Axis = struct {
    lo: f64,
    hi: f64,
    /// Zero when every value is the same: one tick, in the middle.
    step: f64,
    decimals: usize,

    /// The step is the smallest of 1, 2, 2.5, 5 times a power of ten (1, 2, 5
    /// on the integer component axis) whose ticks around the data span at most
    /// six intervals; an axis end moves out to the next tick only when that
    /// tick is within 0.3 step of the data.
    pub fn of(values: []const f64, integer: bool) Axis {
        var r: svg.Range = .{};
        for (values) |v| r.add(v);
        if (r.hi - r.lo <= 1e-9 * @max(1, @abs(r.hi))) return .{ .lo = r.lo, .hi = r.lo, .step = 0, .decimals = 0 };
        var decade = std.math.pow(f64, 10, @floor(std.math.log10((r.hi - r.lo) / 6)));
        if (integer) decade = @max(1, decade);
        const fuzz = 1e-8;
        while (true) : (decade *= 10) for ([_]f64{ 1, 2, 2.5, 5 }) |m| {
            if (integer and m == 2.5) continue;
            const step = m * decade;
            const below = @floor(r.lo / step + fuzz);
            const above = @ceil(r.hi / step - fuzz);
            if (above - below > 6) continue;
            var decimals: usize = 0;
            var scaled = step;
            while (decimals < 12 and @abs(scaled - @round(scaled)) > 1e-6 * scaled) : (decimals += 1) scaled *= 10;
            return .{
                .lo = if (r.lo - below * step < 0.3 * step) @min(r.lo, below * step) else r.lo,
                .hi = if (above * step - r.hi < 0.3 * step) @max(r.hi, above * step) else r.hi,
                .step = step,
                .decimals = decimals,
            };
        };
    }
    fn fraction(x: Axis, v: f64) f64 {
        return if (x.step == 0) 0.5 else (v - x.lo) / (x.hi - x.lo);
    }
};

/// Below this eigenvalue step the SAS tick labels are not verified.
const finest_step = 0.001;

/// Null when the eigenvalues differ, but by too little for a verified axis.
pub fn render(a: A, eigenvalues: []const f64) error{OutOfMemory}!?[]const u8 {
    const p = eigenvalues.len;
    std.debug.assert(p > 0);
    var total: f64 = 0;
    for (eigenvalues) |v| total += v;
    const component = try a.alloc(f64, p);
    const value = try a.alloc(f64, p);
    const share = try a.alloc(f64, 2 * p);
    var cumulative: f64 = 0;
    for (eigenvalues, 0..) |v, k| {
        // A singular matrix leaves rounding noise around zero.
        value[k] = if (@abs(v) < 1e-12 * total) 0 else v;
        cumulative += value[k];
        component[k] = @floatFromInt(k + 1);
        share[k] = value[k] / total;
        share[p + k] = cumulative / total;
    }
    const y = Axis.of(value, false);
    if (y.step != 0 and y.step < finest_step * (1 - 1e-6)) return null;
    var out: W.Allocating = .init(a);
    draw(a, &out.writer, component, value, share, y) catch return error.OutOfMemory;
    return out.written();
}

const Panel = struct {
    left: f64,
    x: Axis,
    y: Axis,
    const width: f64 = 237;
    const top: f64 = 34;
    const bottom: f64 = 260;
    /// Room between the frame and the ends of the axes.
    const inset: f64 = 8;
    fn px(s: Panel, v: f64) f64 {
        return s.left + inset + (width - 2 * inset) * s.x.fraction(v);
    }
    fn py(s: Panel, v: f64) f64 {
        return bottom - inset - (bottom - top - 2 * inset) * s.y.fraction(v);
    }
};

fn tickText(a: A, axis: Axis, v: f64) ![]const u8 {
    if (axis.step == 0) return svg.label(a, v);
    return std.fmt.allocPrint(a, "{d:.[1]}", .{ v, axis.decimals });
}

fn ticks(a: A, w: *W, s: Panel, comptime which: enum { x, y }) !void {
    const axis = if (which == .x) s.x else s.y;
    var k = if (axis.step == 0) 0 else @ceil(axis.lo / axis.step - 1e-8);
    const last = if (axis.step == 0) 0 else @floor(axis.hi / axis.step + 1e-8);
    while (k <= last) : (k += 1) {
        // Adding zero turns the -0 of a rounded-up first tick into 0.
        const v = if (axis.step == 0) axis.lo else k * axis.step + 0.0;
        const text = try tickText(a, axis, v);
        if (which == .x) {
            try w.print("<path d=\"M{d:.2} {d:.2}v5\"/><text class=\"tick-x\" x=\"{d:.2}\" y=\"{d:.2}\" text-anchor=\"middle\">{s}</text>\n", .{ s.px(v), Panel.bottom, s.px(v), Panel.bottom + 19, text });
        } else {
            try w.print("<path d=\"M{d:.2} {d:.2}h-5\"/><text class=\"tick-y\" x=\"{d:.2}\" y=\"{d:.2}\" text-anchor=\"end\">{s}</text>\n", .{ s.left, s.py(v), s.left - 8, s.py(v) + 4, text });
        }
    }
}

fn frame(a: A, w: *W, s: Panel, heading: []const u8, axis_label: []const u8) !void {
    const middle = s.left + Panel.width / 2.0;
    try w.print("<text class=\"heading\" x=\"{d:.2}\" y=\"22\" text-anchor=\"middle\">{s}</text>\n", .{ middle, heading });
    try w.print("<g class=\"axes\"><path d=\"M{d:.2} {d:.2}h{d:.2}V{d:.2}H{d:.2}Z\"/>\n", .{ s.left, Panel.top, Panel.width, Panel.bottom, s.left });
    try ticks(a, w, s, .x);
    try ticks(a, w, s, .y);
    const mid = (Panel.top + Panel.bottom) / 2.0;
    try w.print("<text x=\"{d:.2}\" y=\"{d:.2}\" text-anchor=\"middle\" transform=\"rotate(-90 {d:.2} {d:.2})\">{s}</text>\n", .{ s.left - 44, mid, s.left - 44, mid, axis_label });
    try w.print("<text x=\"{d:.2}\" y=\"302\" text-anchor=\"middle\">Principal Component</text></g>\n", .{middle});
}

fn series(w: *W, s: Panel, class: []const u8, component: []const f64, values: []const f64) !void {
    try w.print("<path class=\"{s}\" d=\"", .{class});
    for (component, values, 0..) |c, v, k| try w.print("{s}{d:.2} {d:.2}", .{ if (k == 0) "M" else "L", s.px(c), s.py(v) });
    try w.writeAll("\"/>\n");
    for (component, values) |c, v| try w.print("<circle class=\"{s}\" cx=\"{d:.2}\" cy=\"{d:.2}\" r=\"2.5\" data-component=\"{d}\" data-value=\"{d}\"/>\n", .{ class, s.px(c), s.py(v), c, v });
}

fn draw(a: A, w: *W, component: []const f64, value: []const f64, share: []const f64, y: Axis) !void {
    const p = component.len;
    const x = Axis.of(component, true);
    const eigen: Panel = .{ .left = 66, .x = x, .y = y };
    const variance: Panel = .{ .left = 391, .x = x, .y = Axis.of(share, false) };
    try w.writeAll("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"640\" height=\"360\" viewBox=\"0 0 640 360\" role=\"img\" aria-labelledby=\"title\" data-kind=\"scree\">\n<title id=\"title\">Scree and Variance Plots</title>\n");
    try w.writeAll("<style>text{font-family:system-ui,sans-serif;fill:#1d2935;font-size:12px}.heading{font-size:14px;font-weight:600}.axes path{stroke:#75808a;fill:none}path.eigenvalue,path.proportion,path.cumulative{stroke:#244f85;fill:none}path.cumulative,path.cumulative-key{stroke-dasharray:1 3}circle{stroke:#244f85;fill:none}.key{stroke:#244f85;fill:none}</style>\n<rect width=\"100%\" height=\"100%\" fill=\"white\"/>\n");
    try frame(a, w, eigen, "Scree Plot", "Eigenvalue");
    try series(w, eigen, "eigenvalue", component, value);
    try frame(a, w, variance, "Variance Explained", "Proportion");
    try series(w, variance, "proportion", component, share[0..p]);
    try series(w, variance, "cumulative", component, share[p..]);
    try w.writeAll("<path class=\"key cumulative-key\" d=\"M447 325h46\"/><circle cx=\"470\" cy=\"325\" r=\"3\"/><text x=\"501\" y=\"329\">Cumulative</text>\n<path class=\"key\" d=\"M447 340h46\"/><circle cx=\"470\" cy=\"340\" r=\"3\"/><text x=\"501\" y=\"344\">Proportion</text>\n</svg>\n");
}

/// Queue the `ScreePlot` object (selection and ODS identity apply).
pub fn queue(a: A, session: *svg.Session, order: usize, by: ?usize, bytes: []const u8) !void {
    try session.queue(order, "scree", bytes, .{ .name = .ScreePlot, .label = "Scree and Variance Plots", .template = "Stat.Princomp.Graphics.ScreePlot2", .path = try path(a, by) });
}

pub fn path(a: A, by: ?usize) ![]const u8 {
    return if (by) |group| std.fmt.allocPrint(a, "Princomp.ByGroup{d}.ScreePlot", .{group}) else "Princomp.ScreePlot";
}

fn expectAxis(values: []const f64, integer: bool, lo: f64, hi: f64, step: f64) !void {
    const x = Axis.of(values, integer);
    errdefer std.debug.print("{any} -> {d} {d} {d}\n", .{ values, x.lo, x.hi, x.step });
    try std.testing.expectApproxEqAbs(lo, x.lo, 1e-9);
    try std.testing.expectApproxEqAbs(hi, x.hi, 1e-9);
    try std.testing.expectApproxEqAbs(step, x.step, 1e-12);
}

test "scree axes reproduce the SAS ranges and tick steps" {
    // Data extremes and the SAS 9.4 axis of each run.
    try expectAxis(&.{ 0.78815918, 1.21184082 }, false, 0.78815918, 1.21184082, 0.1);
    try expectAxis(&.{ 0.3941, 1 }, false, 0.3941, 1, 0.2);
    try expectAxis(&.{ 0.254, 1 }, false, 0.2, 1, 0.2);
    try expectAxis(&.{ 0.00045577, 2.24130886 }, false, 0, 2.24130886, 0.5);
    try expectAxis(&.{ 0, 2.95185234 }, false, 0, 3, 0.5);
    try expectAxis(&.{ 0, 4 }, false, 0, 4, 1);
    try expectAxis(&.{ 0.60841316, 1.60372419 }, false, 0.6, 1.60372419, 0.2);
    try expectAxis(&.{ 0.660092, 1.36660256 }, false, 0.660092, 1.4, 0.2);
    try expectAxis(&.{ 0.38, 1.62 }, false, 0.38, 1.62, 0.25);
    try expectAxis(&.{ 0.24, 1.76 }, false, 0.24, 1.76, 0.5);
    try expectAxis(&.{ 0.997, 1.003 }, false, 0.997, 1.003, 0.001);
    // Component axis: 1..7 by 1, 1..12 by 2, 1..13 from 0 by 5, 1..14 from 0 to 15.
    try expectAxis(&.{ 1, 2 }, true, 1, 2, 1);
    try expectAxis(&.{ 1, 7 }, true, 1, 7, 1);
    try expectAxis(&.{ 1, 8 }, true, 1, 8, 2);
    try expectAxis(&.{ 1, 12 }, true, 1, 12, 2);
    try expectAxis(&.{ 1, 13 }, true, 0, 13, 5);
    try expectAxis(&.{ 1, 14 }, true, 0, 15, 5);
    // One value, as for equal eigenvalues.
    try expectAxis(&.{ 1, 1.0000000000000002 }, false, 1, 1, 0);
}

test "scree plot data, tick labels and the axis that is not verified" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // A singular matrix: eigenvalues 2, 1 and rounding noise.
    const bytes = (try render(a, &.{ 2, 1, -3e-17 })).?;
    for ([_][]const u8{
        "class=\"eigenvalue\" cx=\"74.00\" cy=\"42.00\" r=\"2.5\" data-component=\"1\" data-value=\"2\"",
        "data-component=\"3\" data-value=\"0\"",
        "class=\"proportion\" cx=\"399.00\"",
        "data-component=\"2\" data-value=\"0.3333333333333333\"",
        "class=\"cumulative\" cx=\"620.00\" cy=\"42.00\" r=\"2.5\" data-component=\"3\" data-value=\"1\"",
        ">0.5</text>",
        ">2.0</text>",
        ">0.0</text>",
    }) |want| {
        errdefer std.debug.print("{s}\n{s}\n", .{ want, bytes });
        try std.testing.expect(std.mem.indexOf(u8, bytes, want) != null);
    }
    try std.testing.expect(std.mem.indexOf(u8, bytes, ">-0") == null);
    try std.testing.expect((try render(a, &.{ 1, 1, 1 })) != null);
    try std.testing.expectEqual(@as(?[]const u8, null), try render(a, &.{ 1.000001, 0.999999 }));
}
