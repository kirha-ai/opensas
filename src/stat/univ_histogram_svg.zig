//! Draw the same histogram bins, parameter estimates and kernel grids supplied
//! to the procedure's numerical outputs. CLASS panels share axes.
const std = @import("std");
const svg = @import("graphics_svg.zig");
const ann = @import("univ_graph_annotations.zig");
const dist = @import("univ_distributions.zig");
const kernel = @import("univ_kernel.zig");
const values = @import("univ_distribution_values.zig");
const dist_render = @import("univ_distribution_render.zig");
const Value = @import("../value.zig").Value;
const A = std.mem.Allocator;
const W = std.Io.Writer;
pub const Curve = struct { distribution: dist.Distribution, fill: bool };
pub const Fill = struct { index: usize, value: []const u8 };
pub const Panel = struct {
    keys: []const @import("univ_plot_data.zig").Key,
    bins: []const values.Bin,
    curves: []const Curve,
    kernel_rows: []const []const Value,
    inset: ann.Box,
    n: usize,
    /// STATREF= lines of this cell.
    statref: References = .{},
    /// BARFILL=: the level of the fill variable that colors this cell's bars.
    fill: ?Fill = null,
    /// BARFILL= variable that is not a CLASS variable: its value in the
    /// first observation of the cell.
    fill_value: ?[]const u8 = null,
    /// OVERLAY: the cells drawn together in this one, itself included.
    overlays: []const Panel = &.{},

    fn members(self: *const Panel) []const Panel {
        return if (self.overlays.len > 0) self.overlays else @as(*const [1]Panel, self);
    }
    /// A hanging histogram needs the one fitted curve of its cell.
    fn hangs(self: Panel, layout: Layout) bool {
        return layout.hanging and self.curves.len == 1;
    }
};
/// STATREF= keywords (p.406).
pub const Statistic = union(enum) { max, mean, median, min, mode, q1, q3, percentile: f64, std: f64 };
pub const References = struct { values: []const f64 = &.{}, labels: []const []const u8 = &.{} };
pub const Layout = struct {
    href: References = .{},
    vref: References = .{},
    rows: ?usize = null,
    columns: ?usize = null,
    ticks: []const f64 = &.{},
    proportions: bool = false,
    /// CPROP=EMPTY: the proportion bars are outlines.
    proportions_empty: bool = false,
    traditional_spacing: ?f64 = null,
    /// General options that shape the ODS graph (Table 4.8).
    grid: bool = false,
    nobars: bool = false,
    nohlabel: bool = false,
    novlabel: bool = false,
    novtick: bool = false,
    nocurvelegend: bool = false,
    vaxis_label: ?[]const u8 = null,
    title2: ?[]const u8 = null,
    footnote: ?[]const u8 = null,
    footnote2: ?[]const u8 = null,
    /// See univ_histogram_options.zig.
    hanging: bool = false,
    clipcurves: bool = false,
    overlay: bool = false,
    href_bottom: bool = false,
    vref_right: bool = false,
    statref: []const Statistic = &.{},
    statref_labels: []const []const u8 = &.{},
    statref_subchar: ?u8 = null,
    barfill: []const []const u8 = &.{},
    contents: ?[]const u8 = null,

    pub fn flag(self: *Layout, key: []const u8) bool {
        inline for (.{ "grid", "nobars", "nohlabel", "novlabel", "novtick", "nocurvelegend" }) |name| {
            if (std.ascii.eqlIgnoreCase(key, name)) {
                @field(self, name) = true;
                return true;
            }
        }
        return false;
    }

    /// KEY='string' options; `i` is the value token.
    pub fn text(self: *Layout, d: *@import("../diag.zig").Diagnostics, t: []const @import("../lexer.zig").Token, i: *usize, key: []const u8) @import("../diag.zig").Error!bool {
        const eql = std.ascii.eqlIgnoreCase;
        const slot: *?[]const u8 = if (eql(key, "vaxislabel")) &self.vaxis_label else if (eql(key, "odstitle2")) &self.title2 else if (eql(key, "odsfootnote")) &self.footnote else if (eql(key, "odsfootnote2")) &self.footnote2 else return false;
        // TITLE2, FOOTNOTE, FOOTNOTE1 and FOOTNOTE2 name global statements
        // that are not carried to the graph.
        if (t[i.*].tag != .string) return @import("../proc.zig").failGap(d, t[i.*].line, "UNIVARIATE: {s}={s} is not supported; specify a quoted string", .{ key, t[i.*].text });
        slot.* = t[i.*].text;
        i.* += 1;
        return true;
    }
};
const Cell = struct { index: usize, row: usize, column: usize };
pub const Page = struct { block: [2]usize, cells: std.ArrayList(Cell) = .empty, rows: usize = 0, columns: usize = 0 };

fn levelIndex(levels: *std.StringHashMap(usize), value: []const u8) !usize {
    const entry = try levels.getOrPut(value);
    if (!entry.found_existing) entry.value_ptr.* = levels.count() - 1;
    return entry.value_ptr.*;
}
fn pageOrder(_: void, first: Page, second: Page) bool {
    if (first.block[0] != second.block[0]) return first.block[0] < second.block[0];
    return first.block[1] < second.block[1];
}

/// The first CLASS variable supplies rows and the second supplies columns.
/// Level order follows the key cell first, keeping columns aligned across rows.
pub fn paginate(a: A, panels: []const Panel, classes: usize, layout: Layout) ![]Page {
    const max_rows = @min(panels.len, layout.rows orelse 2);
    const max_cols = @min(panels.len, layout.columns orelse if (classes == 2) @as(usize, 2) else 1);
    var rows = std.StringHashMap(usize).init(a);
    var columns = std.StringHashMap(usize).init(a);
    const coords = try a.alloc(Cell, panels.len);
    for (panels, coords, 0..) |panel, *cell, i| {
        const keys = panel.keys;
        if (classes == 2) {
            cell.* = .{ .index = i, .row = try levelIndex(&rows, keys[keys.len - 2].display), .column = try levelIndex(&columns, keys[keys.len - 1].display) };
        } else cell.* = .{ .index = i, .row = i / max_cols, .column = i % max_cols };
    }
    var indices = std.AutoHashMap([2]usize, usize).init(a);
    var pages: std.ArrayList(Page) = .empty;
    for (coords) |c| {
        const block = [2]usize{ c.row / max_rows, c.column / max_cols };
        const at = try indices.getOrPut(block);
        if (!at.found_existing) {
            at.value_ptr.* = pages.items.len;
            try pages.append(a, .{ .block = block });
        }
        const page = &pages.items[at.value_ptr.*];
        const cell = Cell{ .index = c.index, .row = c.row % max_rows, .column = c.column % max_cols };
        try page.cells.append(a, cell);
        page.rows = @max(page.rows, cell.row + 1);
        page.columns = @max(page.columns, cell.column + 1);
    }
    std.mem.sort(Page, pages.items, {}, pageOrder);
    return pages.items;
}
pub const Options = struct {
    layout: Layout = .{},
    variable: @import("../dataset.zig").Column,
    title: []const u8,
    scale: kernel.VScale,
    barlabel: ?kernel.VScale,
    endpoint_labels: bool,
    endpoints: []const f64,
    bin_width: f64,
};

fn barHeight(bin: values.Bin, scale: kernel.VScale) f64 {
    return switch (scale) {
        .count => @floatFromInt(bin.count),
        .percent => bin.observed_percent,
        .proportion => bin.observed_percent / 100,
    };
}
fn fitted(c: Curve, v: f64, opt: Options, n: usize) f64 {
    return kernel.scaleDensity(@exp(c.distribution.logPdf(v)), opt.bin_width, n, opt.scale);
}
pub const Axes = struct { x: svg.Range, y: svg.Range, ticks: usize, step: f64, row_height: f64, total: f64, low_ticks: usize = 0 };
pub fn measure(panels: []const Panel, opt: Options) Axes {
    var x = svg.Range{};
    var maximum: f64 = 0;
    for (opt.endpoints) |v| x.add(v);
    for (opt.layout.href.values) |v| x.add(v);
    for (opt.layout.vref.values) |v| maximum = @max(maximum, v);
    var minimum: f64 = 0;
    for (panels) |*cell| for (cell.members()) |p| {
        for (p.statref.values) |v| x.add(v);
        for (p.bins) |b| {
            x.add(b.lower);
            x.add(b.upper);
            maximum = @max(maximum, barHeight(b, opt.scale));
            if (p.hangs(opt.layout)) {
                // A hanging bar ends its own height below the curve (ODS
                // OUTPUT columns HangYorigin and HangY).
                const origin = fitted(p.curves[0], b.midpoint, opt, p.n);
                if (std.math.isFinite(origin)) minimum = @min(minimum, origin - barHeight(b, opt.scale));
            }
        }
        for (p.kernel_rows) |row| {
            x.add(row[row.len - 3].num);
            // CLIPCURVES scales the axis by the bars alone (p.331).
            if (!opt.layout.clipcurves) maximum = @max(maximum, row[row.len - 2].num);
        }
    };
    if (!opt.layout.clipcurves) for (panels) |*cell| for (cell.members()) |p| for (p.curves) |c| for (0..257) |i| {
        const y = fitted(c, x.at(@as(f64, @floatFromInt(i)) / 256), opt, p.n);
        if (std.math.isFinite(y)) maximum = @max(maximum, y);
    };
    const row_height: f64 = if (panels.len == 1) 335 else 220;
    var headroom: f64 = if (opt.barlabel != null) 19 else 8;
    for (panels) |p| switch (p.inset.pos) {
        .nw, .n, .ne => if (p.inset.lines.len > 0) {
            const rows: f64 = @floatFromInt(p.inset.lines.len + @intFromBool(p.inset.header.len != 0));
            headroom = @max(headroom, 32 + 16 * rows);
        },
        else => {},
    };
    const required = if (maximum > 0) maximum / (1 - @min(0.75, headroom / (row_height - 45))) else 1;
    const base = std.math.pow(f64, 10, @floor(@log10(required / 5)));
    const decade = required / 5 / base;
    const tick_step = base * @as(f64, if (decade <= 1.5) 1 else if (decade <= 3) 2 else if (decade <= 7) 5 else 10);
    const y_ticks: usize = @intFromFloat(@ceil(required / tick_step));
    const low_ticks: usize = if (minimum < 0) @intFromFloat(@ceil(-minimum / tick_step)) else 0;
    const y_range = if (opt.layout.ticks.len > 0) svg.Range{ .lo = opt.layout.ticks[0], .hi = opt.layout.ticks[opt.layout.ticks.len - 1] } else svg.Range{ .lo = -@as(f64, @floatFromInt(low_ticks)) * tick_step, .hi = @as(f64, @floatFromInt(y_ticks)) * tick_step };
    var total: f64 = 0;
    for (panels) |p| total += @floatFromInt(p.n);
    return .{ .x = x, .y = y_range, .step = tick_step, .ticks = y_ticks, .row_height = row_height, .total = total, .low_ticks = if (opt.layout.ticks.len > 0) 0 else low_ticks };
}
fn draw(a: A, w: *W, panels: []const Panel, page: Page, opt: Options, axes: Axes) !void {
    const x = axes.x;
    const footer: f64 = if (opt.layout.footnote != null or opt.layout.footnote2 != null) 32 else 0;
    const height = 102 + footer + axes.row_height * @as(f64, @floatFromInt(page.rows));
    const width: f64 = 690 * @as(f64, @floatFromInt(page.columns));
    try w.print("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"{d}\" height=\"{d}\" viewBox=\"0 0 {d} {d}\" role=\"img\" data-kind=\"histogram\"><title>", .{ width, height, width, height });
    try svg.escaped(w, opt.title);
    // Bar fill matches the first overlay swatch (#829dc5): the old #dce9f5 washed
    // out on white so only the stroke read, and columns looked like they floated.
    try w.writeAll("</title><style>text{font:12px system-ui,sans-serif;fill:#1d2935}.heading{font-size:18px;font-weight:600}.facet{font-weight:600}.axes path{stroke:#75808a;fill:none}.bar{fill:#829dc5;stroke:#6d8298}.density,.kernel{stroke-width:1.8;fill:none}.bar-label{font-size:11px}</style>");
    try w.print("<rect width=\"100%\" height=\"{d}\" fill=\"white\"/><text class=\"heading\" x=\"{d}\" y=\"25\" text-anchor=\"middle\">", .{ height, width / 2 });
    try svg.escaped(w, opt.title);
    try w.writeAll("</text><text x=\"88\" y=\"45\">");
    try svg.keyText(w, panels[0].keys, false);
    try w.writeAll("</text>");
    const palette = [_][]const u8{ "#a25032", "#196b66", "#765b9e", "#355d88" };
    const fills = [_][]const u8{ "#829dc5", "#d89883", "#81b0a3", "#c9ad66", "#ad97bd", "#a0a19c" };
    for (page.cells.items) |cell| {
        const p = panels[cell.index];
        const top = 62 + @as(f64, if (opt.layout.proportions) 14 else 0) + axes.row_height * @as(f64, @floatFromInt(cell.row));
        const b = svg.Bounds{ .x = x, .y = axes.y, .top = top, .bottom = top + axes.row_height - 45 };
        try w.print("<g class=\"panel\" data-panel=\"{d}\" data-row=\"{d}\" data-column=\"{d}\" transform=\"translate({d} 0)\"><text class=\"facet\" x=\"88\" y=\"{d}\">", .{ cell.index + 1, cell.row + 1, cell.column + 1, 690 * cell.column, top - (if (opt.layout.proportions) @as(f64, 15) else 5) });
        try svg.keyText(w, p.keys, true);
        try w.writeAll("</text>");
        if (opt.layout.proportions) {
            const share = @as(f64, @floatFromInt(p.n)) / axes.total;
            try w.print("<rect class=\"proportion-bar\" data-proportion=\"{d}\" x=\"{d}\" y=\"{d}\" width=\"{d:.2}\" height=\"6\" fill=\"{s}\" stroke=\"#728ba5\"/>", .{ share, svg.Bounds.left, top - 9, (svg.Bounds.right - svg.Bounds.left) * share, if (opt.layout.proportions_empty) "none" else "#728ba5" });
        }
        try w.print("<g class=\"axes\"><path d=\"M{d} {d}V{d}H{d}\"/>", .{ svg.Bounds.left, top, b.bottom, svg.Bounds.right });
        var marks: std.ArrayList(f64) = .empty;
        if (opt.layout.ticks.len > 0) try marks.appendSlice(a, opt.layout.ticks) else for (0..axes.low_ticks + axes.ticks + 1) |i| try marks.append(a, (@as(f64, @floatFromInt(i)) - @as(f64, @floatFromInt(axes.low_ticks))) * axes.step);
        for (marks.items) |v| {
            if (!opt.layout.novtick) try svg.tick(a, w, b, false, v, v);
            if (opt.layout.grid) try w.print("<path class=\"grid\" data-value=\"{d}\" stroke=\"#dde3e8\" d=\"M{d} {d:.2}H{d}\"/>", .{ v, svg.Bounds.left, b.py(v), svg.Bounds.right });
        }
        const anchor = opt.endpoints[0] + if (opt.endpoint_labels) @as(f64, 0) else opt.bin_width / 2;
        const first_tick = @ceil((x.lo - anchor) / opt.bin_width);
        const last_tick = @floor((x.hi - anchor) / opt.bin_width);
        const stride = @max(1, @ceil((last_tick - first_tick) / 10));
        for (0..11) |i| {
            const at = first_tick + @as(f64, @floatFromInt(i)) * stride;
            if (at > last_tick) break;
            const v = anchor + at * opt.bin_width;
            if (std.math.isFinite(v)) try svg.tick(a, w, b, true, v, v);
        }
        try w.writeAll("</g>");
        try w.print("<clipPath id=\"hist{d}\"><rect x=\"{d}\" y=\"{d}\" width=\"{d}\" height=\"{d}\"/></clipPath><g clip-path=\"url(#hist{d})\">", .{ cell.index, svg.Bounds.left, top, svg.Bounds.right - svg.Bounds.left, b.bottom - top, cell.index });
        const group = panels[cell.index].members();
        const overlaid = panels[cell.index].overlays.len > 0;
        const base = if (axes.y.lo < 0) b.py(0) else b.bottom;
        if (axes.y.lo < 0) try w.print("<path class=\"zero\" stroke=\"#75808a\" d=\"M{d} {d:.2}H{d}\"/>", .{ svg.Bounds.left, base, svg.Bounds.right });
        var legends: std.ArrayList([]const u8) = .empty;
        for (group, 0..) |m, mi| {
            const level = if (overlaid) m.keys[m.keys.len - 1].display else "";
            for (m.bins) |bin| {
                if (opt.layout.nobars) break;
                const val = barHeight(bin, opt.scale);
                const y = b.py(val);
                if (m.hangs(opt.layout)) {
                    const origin = fitted(m.curves[0], bin.midpoint, opt, m.n);
                    if (!std.math.isFinite(origin)) continue;
                    try w.print("<path class=\"hang\" data-midpoint=\"{d}\" data-count=\"{d}\" data-origin=\"{d}\" data-end=\"{d}\" stroke=\"#6d8298\" stroke-width=\"3\" d=\"M{d:.2} {d:.2}V{d:.2}\"/>", .{ bin.midpoint, bin.count, origin, origin - val, b.px(bin.midpoint), b.py(origin), b.py(origin - val) });
                    if (opt.barlabel) |scale| try w.print("<text class=\"bar-label\" x=\"{d:.2}\" y=\"{d:.2}\" text-anchor=\"middle\">{s}</text>", .{ b.px(bin.midpoint), b.py(origin) - 5, try svg.label(a, barHeight(bin, scale)) });
                    continue;
                }
                try w.print("<rect class=\"bar\" data-lower=\"{d}\" data-upper=\"{d}\" data-count=\"{d}\" data-height=\"{d}\" x=\"{d:.2}\" width=\"{d:.2}\" y=\"{d:.2}\" height=\"{d:.2}\"", .{ bin.lower, bin.upper, bin.count, val, b.px(bin.lower), b.px(bin.upper) - b.px(bin.lower), y, base - y });
                if (overlaid) {
                    try w.print(" data-group=\"", .{});
                    try svg.escaped(w, level);
                    try w.print("\" style=\"fill:{s};fill-opacity:0.45\"", .{fills[mi % fills.len]});
                } else if (m.fill) |fill| {
                    try w.print(" data-barfill=\"", .{});
                    try svg.escaped(w, fill.value);
                    try w.print("\" style=\"fill:{s}\"", .{fills[fill.index % fills.len]});
                }
                try w.writeAll("/>");
                if (opt.barlabel) |scale| {
                    try w.print("<text class=\"bar-label\" x=\"{d:.2}\" y=\"{d:.2}\" text-anchor=\"middle\">{s}</text>", .{ b.px(bin.midpoint), y - 5, try svg.label(a, barHeight(bin, scale)) });
                }
            }
            for (m.curves, 0..) |c, i| {
                const color = palette[(if (overlaid) mi else i) % palette.len];
                const fill = c.fill and m.curves.len == 1 and m.kernel_rows.len == 0 and !overlaid;
                const family = dist_render.familyName(c.distribution.family);
                const name = if (overlaid) try std.fmt.allocPrint(a, "{s} {s}", .{ level, family }) else family;
                var points: W.Allocating = .init(a);
                for (0..257) |k| {
                    const v = x.at(@as(f64, @floatFromInt(k)) / 256);
                    const y = fitted(c, v, opt, m.n);
                    if (std.math.isFinite(y)) try points.writer.print("{s}{d:.2} {d:.2}", .{ if (points.written().len == 0) "M" else " L", b.px(v), b.py(y) });
                }
                if (fill) try w.print("<path class=\"density-fill\" fill=\"{s}\" fill-opacity=\"0.2\" d=\"{s} L{d} {d}H{d}Z\"/>", .{ color, points.written(), svg.Bounds.right, b.bottom, svg.Bounds.left });
                try w.print("<path class=\"density\" data-family=\"{s}\" stroke=\"{s}\" d=\"{s}\"/>", .{ family, color, points.written() });
                try legends.append(a, name);
            }
            var k: usize = 0;
            while (k < m.kernel_rows.len) {
                const first = m.kernel_rows[k];
                const at = first.len - 5;
                const name = try std.fmt.allocPrint(a, "{s}{s}{s} kernel (c={s})", .{ level, if (overlaid) " " else "", first[at].str, try svg.label(a, first[at + 1].num) });
                const color = palette[legends.items.len % palette.len];
                try legends.append(a, name);
                try w.print("<path class=\"kernel\" stroke=\"{s}\" d=\"", .{color});
                const start = k;
                while (k < m.kernel_rows.len) : (k += 1) {
                    const row = m.kernel_rows[k];
                    if (k > start and (row[at + 2].num <= m.kernel_rows[k - 1][at + 2].num or !std.mem.eql(u8, row[at].str, first[at].str) or row[at + 1].num != first[at + 1].num)) break;
                    try w.print("{s}{d:.2} {d:.2}", .{ if (k == start) "M" else " L", b.px(row[at + 2].num), b.py(row[at + 3].num) });
                }
                try w.writeAll("\"/>");
            }
            // STATREF= lines stand at the statistics of their own cell.
            for (m.statref.values, 0..) |value, index| {
                const px = b.px(value);
                try w.print("<path class=\"statref\" data-value=\"{d}\" stroke=\"#526b80\" stroke-dasharray=\"5 3\" d=\"M{d:.2} {d:.2}V{d:.2}\"/>", .{ value, px, b.top, b.bottom });
                if (m.statref.labels.len > 0) {
                    const align_end = px > svg.Bounds.right - 80;
                    try w.print("<text class=\"reference-label\" data-position=\"{s}\" text-anchor=\"{s}\" x=\"{d:.2}\" y=\"{d:.2}\" xml:space=\"preserve\">", .{ if (opt.layout.href_bottom) "min" else "max", if (align_end) "end" else "start", px + if (align_end) @as(f64, -3) else 3, if (opt.layout.href_bottom) b.bottom - 5 else b.top + 15 });
                    try svg.escaped(w, m.statref.labels[index]);
                    try w.writeAll("</text>");
                }
            }
        }
        for ([_]bool{ true, false }) |horizontal| {
            const refs = if (horizontal) opt.layout.href else opt.layout.vref;
            for (refs.values, 0..) |value, index| {
                const px = if (horizontal) b.px(value) else svg.Bounds.left;
                const py = if (horizontal) b.top else b.py(value);
                try w.print("<path class=\"{s}\" data-value=\"{d}\" stroke=\"#526b80\" stroke-dasharray=\"5 3\" d=\"M{d:.2} {d:.2}", .{ if (horizontal) "href" else "vref", value, px, py });
                if (horizontal) try w.print("V{d:.2}", .{b.bottom}) else try w.print("H{d:.2}", .{svg.Bounds.right});
                try w.writeAll("\"/>");
                if (refs.labels.len > 0) {
                    // HREFLABPOS=3 puts the labels along the bottom and
                    // VREFLABPOS=2 at the right (graph dynamics _HREFLABPOS
                    // and _VREFLABPOS: MAX or MIN).
                    const far = if (horizontal) opt.layout.href_bottom else opt.layout.vref_right;
                    const align_end = if (horizontal) px > svg.Bounds.right - 80 else far;
                    const lx = if (horizontal) px + if (align_end) @as(f64, -3) else 3 else if (far) svg.Bounds.right - 3 else px + 3;
                    try w.print("<text class=\"reference-label\"", .{});
                    if (far) try w.print(" data-position=\"{s}\"", .{if (horizontal) "min" else "max"});
                    try w.print(" text-anchor=\"{s}\" x=\"{d:.2}\" y=\"{d:.2}\">", .{ if (align_end) "end" else "start", lx, if (horizontal) (if (far) b.bottom - 5 else py + 15) else py - 3 });
                    try svg.escaped(w, refs.labels[index]);
                    try w.writeAll("</text>");
                }
            }
        }
        try w.writeAll("</g>");
        if (legends.items.len > 0 and !opt.layout.nocurvelegend) {
            try w.print("<text class=\"legend\" x=\"660\" y=\"{d}\" text-anchor=\"end\">", .{top - 5});
            for (legends.items, 0..) |name, i| {
                if (i != 0) try w.writeAll(" · ");
                try w.print("<tspan fill=\"{s}\">", .{palette[i % palette.len]});
                try svg.escaped(w, name);
                try w.writeAll("</tspan>");
            }
            try w.writeAll("</text>");
        }
        if (overlaid) {
            // The overlaid levels of the last CLASS variable (_GROUPLABEL, _GROUPn).
            const last = group[0].keys[group[0].keys.len - 1];
            try w.print("<text class=\"overlay-legend\" x=\"{d}\" y=\"{d}\">", .{ svg.Bounds.left, b.bottom + 38 });
            try svg.escaped(w, last.column.name);
            for (group, 0..) |m, mi| {
                try w.print("<tspan dx=\"10\" fill=\"{s}\">", .{fills[mi % fills.len]});
                try svg.escaped(w, m.keys[m.keys.len - 1].display);
                try w.writeAll("</tspan>");
            }
            try w.writeAll("</text>");
        }
        try svg.drawInset(w, p.inset, b);
        try w.writeAll("</g>");
    }
    if (!opt.layout.nohlabel) {
        try w.print("<text class=\"axis-x\" text-anchor=\"middle\" x=\"{d}\" y=\"{d}\">", .{ width / 2, height - footer - 13 });
        try svg.escaped(w, opt.variable.label orelse opt.variable.name);
        try w.writeAll("</text>");
    }
    if (!opt.layout.novlabel) {
        try w.print("<text class=\"axis-y\" text-anchor=\"middle\" transform=\"translate(18 {d}) rotate(-90)\">", .{(height - footer) / 2});
        try svg.escaped(w, opt.layout.vaxis_label orelse switch (opt.scale) {
            .percent => "Percent",
            .proportion => "Proportion",
            .count => "Count",
        });
        try w.writeAll("</text>");
    }
    const notes = [_]struct { ?[]const u8, []const u8, f64, f64 }{ .{ opt.layout.title2, "title2", width / 2, 43 }, .{ opt.layout.footnote, "footnote", 12, height - 20 }, .{ opt.layout.footnote2, "footnote2", 12, height - 6 } };
    for (notes) |note| if (note[0]) |words| {
        try w.print("<text class=\"{s}\" x=\"{d}\" y=\"{d}\" text-anchor=\"{s}\">", .{ note[1], note[2], note[3], if (note[3] < 50) "middle" else "start" });
        try svg.escaped(w, words);
        try w.writeAll("</text>");
    };
    try w.writeAll("</svg>");
}
pub fn render(a: A, panels: []const Panel, page: Page, opt: Options, axes: Axes) @import("../diag.zig").Error![]const u8 {
    var out: W.Allocating = .init(a);
    draw(a, &out.writer, panels, page, opt, axes) catch return error.OutOfMemory;
    return out.written();
}
