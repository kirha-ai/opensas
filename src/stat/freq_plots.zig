//! Graphics consumers of FREQ's ordered weighted tables. SAS Statistical
//! Procedures pp. 127–140; Bangdiwala and Bryan (1987), agreement chart.
const std = @import("std");
const diag = @import("../diag.zig");
const proc = @import("../proc.zig");
const freq = @import("freq.zig");
const tm = @import("freq_table.zig");
const stat = @import("freq_tests.zig");
const lex = @import("../lexer.zig");
const svg = @import("graphics_svg.zig");
const risk = @import("freq_risk.zig");
const strat = @import("freq_stratified.zig");
const common_risk = @import("freq_stratified_risk.zig");
const exact = @import("freq_exact.zig");
const unconditional = @import("freq_exact_unconditional.zig");
const A = std.mem.Allocator;
const W = std.Io.Writer;
const eq = std.ascii.eqlIgnoreCase;
const Kind = enum { freqplot, cumfreqplot, deviationplot, mosaicplot, agreeplot, relriskplot, oddsratioplot, riskdiffplot, kappaplot, wtkappaplot };
pub const LogBase = enum { none, two, e, ten };
const Order = enum { table, ascending, descending };
/// CL= limit types (pp.135-136). Which of them a plot accepts depends on its
/// statistic: see `limitsAllowed`.
pub const Limits = enum { wald, waldmodified, score, lr, exact, midp, ac, ha, mn, newcombe };
const ErrorBars = enum { serif, line, serifarrow, linearrow, bar };
const Layout = enum { cluster, groupvertical, grouphorizontal, stacked };
const Scale = enum { freq, percent, grouppercent };
const Plot = struct { npanel_given: bool = false, kind: Kind, scale: Scale = .freq, layout: Layout = .groupvertical, dot: bool = false, horizontal: bool = false, byrow: bool = false, nostat: bool = false, legend: bool = true, partial: bool = true, showscale: bool = true, square: bool = false, stats: bool = false, second_column: bool = false, common: bool = true, logbase: LogBase = .none, order: Order = .table, limits: Limits = .wald, column_given: bool = false, error_bars: ErrorBars = .serif, bar_width: ?f64 = null, range_lo: ?f64 = null, range_hi: ?f64 = null, clip: bool = false, npanelpos: i64 = 0 };
pub const Options = struct {
    plots: []const Plot = &.{},
    only: bool = false,
    /// PLOTS=ALL: also the frequency, cumulative frequency and mosaic plots (p.129).
    all: bool = false,
    /// Global plot options, applied to the default plots where they are drawn.
    globals: []const Global = &.{},
    tokens: []const lex.Token = &.{},
};
fn token(t: []const lex.Token, i: usize, tag: lex.Tag) bool {
    return i < t.len and t[i].tag == tag;
}
fn tagOf(comptime E: type, v: []const u8) ?E {
    inline for (std.meta.tags(E)) |tag| if (eq(v, @tagName(tag))) return tag;
    return null;
}
/// One global-plot-option of PLOTS(...): its keyword and the token after it.
const Global = struct { key: []const u8, at: usize };

/// The plot-options that are also global-plot-options (p.134), and the plots
/// each is available for (Tables 3.12-3.17). A global option "applies to all
/// plots for which the option is available unless it is altered by an
/// individual plot-option".
fn globalAvailable(kind: Kind, key: []const u8) bool {
    const cart = kind == .freqplot or kind == .cumfreqplot or kind == .deviationplot;
    if (eq(key, "stats")) return isSummary(kind) or kind == .agreeplot;
    if (eq(key, "cldisplay") or eq(key, "common") or eq(key, "order") or eq(key, "range")) return isSummary(kind);
    if (eq(key, "npanelpos")) return isSummary(kind) or kind == .freqplot;
    if (eq(key, "column")) return kind == .relriskplot or kind == .riskdiffplot;
    if (eq(key, "logbase")) return kind == .relriskplot or kind == .oddsratioplot;
    if (eq(key, "exact")) return isRatio(kind);
    if (eq(key, "orient") or eq(key, "type")) return cart;
    if (eq(key, "scale")) return kind == .freqplot or kind == .cumfreqplot;
    return false;
}
const global_keys = [_][]const u8{ "cldisplay", "column", "common", "exact", "logbase", "npanelpos", "order", "orient", "range", "scale", "stats", "type" };

/// One plot-option of plot `name`; `key` was just read.
fn plotOption(d: *diag.Diagnostics, t: []const lex.Token, i: *usize, p: *Plot, orientation: *?bool, name: []const u8, key: []const u8) diag.Error!void {
    if (isSummary(p.kind)) return ratioOption(d, t, i, p, name, key);
    if (p.kind == .deviationplot and eq(key, "nostat")) {
        p.nostat = true;
        return;
    }
    if (p.kind == .mosaicplot and eq(key, "square")) {
        p.square = true;
        return;
    }
    if (p.kind == .agreeplot and eq(key, "stats")) {
        p.stats = true;
        return;
    }
    if (p.kind == .freqplot and eq(key, "npanelpos")) {
        if (!token(t, i.*, .eq)) return d.fail(error.ParseError, 0, "PROC FREQ: invalid {s} plot option {s}", .{ name, key });
        i.* += 1;
        const value = try signedNumber(d, t, i, name, key);
        if (value != @trunc(value) or @abs(value) > 1e6) return d.fail(error.ParseError, 0, "PROC FREQ: invalid {s} plot option NPANELPOS=", .{name});
        p.npanelpos = @intFromFloat(value);
        p.npanel_given = true;
        return;
    }
    if (!token(t, i.*, .eq) or !token(t, i.* + 1, .name)) return d.fail(error.ParseError, 0, "PROC FREQ: invalid {s} plot option", .{key});
    const v = t[i.* + 1].text;
    i.* += 2;
    const cart = p.kind == .freqplot or p.kind == .cumfreqplot or p.kind == .deviationplot;
    if (cart and eq(key, "orient") and (eq(v, "horizontal") or eq(v, "vertical"))) orientation.* = eq(v, "horizontal") else if (cart and eq(key, "type") and (eq(v, "dotplot") or eq(v, "barchart"))) p.dot = eq(v, "dotplot") else if ((p.kind == .freqplot or p.kind == .cumfreqplot) and eq(key, "scale")) p.scale = tagOf(Scale, v) orelse return proc.failGap(d, 0, "PROC FREQ: unsupported plot scale {s}", .{v}) else if (p.kind == .freqplot and eq(key, "twoway")) p.layout = tagOf(Layout, v) orelse return d.fail(error.ParseError, 0, "PROC FREQ: invalid TWOWAY={s}", .{v}) else if (p.kind == .freqplot and eq(key, "groupby") and (eq(v, "row") or eq(v, "column"))) p.byrow = eq(v, "row") else if (p.kind == .agreeplot and (eq(v, "yes") or eq(v, "no"))) {
        if (eq(key, "legend")) p.legend = eq(v, "yes") else if (eq(key, "partial")) p.partial = eq(v, "yes") else if (eq(key, "showscale")) p.showscale = eq(v, "yes") else return proc.failGap(d, 0, "PROC FREQ: unsupported AGREEPLOT option {s}", .{key});
    } else return proc.failGap(d, 0, "PROC FREQ: unsupported {s} plot option {s}={s}", .{ name, key, v });
}

/// A plot request: the global options available for it, then its own
/// options from `at` (the token after its name, null for a default plot).
fn plotRequest(d: *diag.Diagnostics, t: []const lex.Token, globals: []const Global, kind: Kind, at: ?*usize) diag.Error!Plot {
    const name = @tagName(kind);
    var orientation: ?bool = null;
    var p = Plot{ .kind = kind };
    for (globals) |global| {
        if (!globalAvailable(kind, global.key)) continue;
        var j = global.at;
        try plotOption(d, t, &j, &p, &orientation, name, global.key);
    }
    if (at) |i| if (token(t, i.*, .lparen)) {
        i.* += 1;
        while (!token(t, i.*, .rparen)) {
            if (!token(t, i.*, .name)) return d.fail(error.ParseError, 0, "PROC FREQ: expected plot option", .{});
            const key = t[i.*].text;
            i.* += 1;
            try plotOption(d, t, i, &p, &orientation, name, key);
        }
        i.* += 1;
    };
    p.horizontal = orientation orelse p.dot;
    if (p.dot and p.layout == .cluster) return d.fail(error.ParseError, 0, "PROC FREQ: CLUSTER is unavailable for dot plots", .{});
    return p;
}

pub fn parse(a: A, d: *diag.Diagnostics, t: []const lex.Token, i: *usize) diag.Error!Options {
    var opt = Options{ .tokens = t };
    var list: std.ArrayList(Plot) = .empty;
    var globals: std.ArrayList(Global) = .empty;
    i.* += 1;
    if (token(t, i.*, .lparen)) {
        i.* += 1;
        while (!token(t, i.*, .rparen)) {
            if (!token(t, i.*, .name)) return d.fail(error.ParseError, 0, "PROC FREQ: expected a global plot option", .{});
            const key = t[i.*].text;
            i.* += 1;
            if (eq(key, "only")) {
                opt.only = true;
                continue;
            }
            for (global_keys) |known| {
                if (eq(key, known)) break;
            } else return d.fail(error.ParseError, 0, "PROC FREQ: {s} is not a global plot option", .{key});
            try globals.append(a, .{ .key = key, .at = i.* });
            // Step over the value: a parenthesized list, or one signed
            // token (CLDISPLAY=BAR takes a width after it).
            if (!token(t, i.*, .eq)) continue;
            i.* += 1;
            if (token(t, i.*, .lparen)) {
                while (!token(t, i.*, .rparen)) : (i.* += 1) {
                    if (i.* >= t.len or t[i.*].tag == .semicolon) return d.fail(error.ParseError, 0, "PROC FREQ: unclosed global plot option {s}=", .{key});
                }
                i.* += 1;
                continue;
            }
            if (token(t, i.*, .minus) or token(t, i.*, .plus)) i.* += 1;
            if (!token(t, i.*, .name) and !token(t, i.*, .number)) return d.fail(error.ParseError, 0, "PROC FREQ: invalid global plot option {s}=", .{key});
            i.* += 1;
            if (eq(key, "cldisplay") and token(t, i.*, .number)) i.* += 1;
        }
        i.* += 1;
    }
    opt.globals = globals.items;
    // PLOTS(global-plot-options) alone keeps the default plots.
    if (!token(t, i.*, .eq)) {
        if (globals.items.len == 0 and !opt.only) return d.fail(error.ParseError, 0, "PROC FREQ: expected = in plot request", .{});
        return opt;
    }
    i.* += 1;
    const grouped = token(t, i.*, .lparen);
    if (grouped) i.* += 1;
    while (true) {
        if (!token(t, i.*, .name)) return d.fail(error.ParseError, 0, "PROC FREQ: expected plot name", .{});
        const name = t[i.*].text;
        i.* += 1;
        if (eq(name, "none")) {
            opt.only = true;
            opt.all = false;
            list.clearRetainingCapacity();
        } else if (eq(name, "all")) {
            opt.all = true;
        } else try list.append(a, try plotRequest(d, t, globals.items, tagOf(Kind, name) orelse return d.fail(error.ParseError, 0, "PROC FREQ: unknown plot request {s}", .{name}), i));
        if (!grouped) break;
        if (token(t, i.*, .rparen)) {
            i.* += 1;
            break;
        }
    }
    opt.plots = list.items;
    return opt;
}

fn isRatio(kind: Kind) bool {
    return kind == .relriskplot or kind == .oddsratioplot or kind == .riskdiffplot;
}
fn isKappa(kind: Kind) bool {
    return kind == .kappaplot or kind == .wtkappaplot;
}
/// Plots of one statistic per stratum of a multiway table, with limits.
fn isSummary(kind: Kind) bool {
    return isRatio(kind) or isKappa(kind);
}
/// The CL= types of each plot (pp.135-136).
fn limitsAllowed(kind: Kind, limits: Limits) bool {
    return switch (kind) {
        .oddsratioplot => switch (limits) {
            .wald, .waldmodified, .score, .lr, .exact, .midp => true,
            else => false,
        },
        .relriskplot => switch (limits) {
            .wald, .waldmodified, .score, .lr, .exact => true,
            else => false,
        },
        .riskdiffplot => switch (limits) {
            .wald, .ac, .exact, .ha, .mn, .newcombe => true,
            else => false,
        },
        else => false,
    };
}
/// Plot options of S154 Table 47.17 (physical p.3136). Documented options
/// without a renderer are loud gaps; anything else is a user error.
fn ratioOption(d: *diag.Diagnostics, t: []const lex.Token, i: *usize, p: *Plot, name: []const u8, key: []const u8) diag.Error!void {
    if (eq(key, "stats")) {
        p.stats = true;
        return;
    }
    if (eq(key, "exact") and isRatio(p.kind)) {
        // EXACT is CL=EXACT (p.137).
        p.limits = .exact;
        return;
    }
    if (!token(t, i.*, .eq)) return d.fail(error.ParseError, 0, "PROC FREQ: invalid {s} plot option {s}", .{ name, key });
    i.* += 1;
    if (eq(key, "range")) {
        // RANGE=(<min> <, max>) | CLIP
        if (token(t, i.*, .name) and eq(t[i.*].text, "clip")) {
            p.clip = true;
            i.* += 1;
            return;
        }
        if (!token(t, i.*, .lparen)) return d.fail(error.ParseError, 0, "PROC FREQ: invalid {s} plot option RANGE=", .{name});
        i.* += 1;
        var upper = false;
        while (!token(t, i.*, .rparen)) {
            if (token(t, i.*, .comma)) {
                if (upper) return d.fail(error.ParseError, 0, "PROC FREQ: invalid {s} plot option RANGE=", .{name});
                upper = true;
                i.* += 1;
                continue;
            }
            const value = try signedNumber(d, t, i, name, key);
            if (upper) p.range_hi = value else if (p.range_lo == null) {
                p.range_lo = value;
            } else return d.fail(error.ParseError, 0, "PROC FREQ: invalid {s} plot option RANGE=", .{name});
        }
        i.* += 1;
        if (p.range_lo != null and p.range_hi != null and !(p.range_lo.? < p.range_hi.?)) return d.fail(error.ParseError, 0, "PROC FREQ: {s} RANGE= minimum must be less than its maximum", .{name});
        return;
    }
    if (eq(key, "npanelpos")) {
        const value = try signedNumber(d, t, i, name, key);
        if (value != @trunc(value) or @abs(value) > 1e6) return d.fail(error.ParseError, 0, "PROC FREQ: invalid {s} plot option NPANELPOS=", .{name});
        p.npanelpos = @intFromFloat(value);
        return;
    }
    if (!token(t, i.*, .name) and !token(t, i.*, .number)) return d.fail(error.ParseError, 0, "PROC FREQ: invalid {s} plot option {s}", .{ name, key });
    const v = t[i.*].text;
    i.* += 1;
    if (eq(key, "cldisplay")) {
        p.error_bars = tagOf(ErrorBars, v) orelse return d.fail(error.ParseError, 0, "PROC FREQ: invalid {s} plot option CLDISPLAY={s}", .{ name, v });
        if (p.error_bars == .bar and token(t, i.*, .number)) {
            const width = std.fmt.parseFloat(f64, t[i.*].text) catch 0;
            if (!(width > 0 and width <= 1)) return d.fail(error.ParseError, 0, "PROC FREQ: CLDISPLAY=BAR width must be greater than 0 and at most 1", .{});
            p.bar_width = width;
            i.* += 1;
        }
    } else if (eq(key, "column") and (p.kind == .relriskplot or p.kind == .riskdiffplot) and (eq(v, "1") or eq(v, "2"))) {
        p.second_column = eq(v, "2");
        p.column_given = true;
    } else if (eq(key, "logbase") and (p.kind == .relriskplot or p.kind == .oddsratioplot) and (eq(v, "2") or eq(v, "e") or eq(v, "10"))) {
        p.logbase = if (eq(v, "2")) .two else if (eq(v, "e")) .e else .ten;
    } else if (eq(key, "order") and (eq(v, "ascending") or eq(v, "descending"))) {
        p.order = if (eq(v, "ascending")) .ascending else .descending;
    } else if (eq(key, "common") and (eq(v, "yes") or eq(v, "no"))) {
        p.common = eq(v, "yes");
    } else if (eq(key, "cl") and tagOf(Limits, v) != null and limitsAllowed(p.kind, tagOf(Limits, v).?)) {
        p.limits = tagOf(Limits, v).?;
    } else return d.fail(error.ParseError, 0, "PROC FREQ: invalid {s} plot option {s}={s}", .{ name, key, v });
}
fn signedNumber(d: *diag.Diagnostics, t: []const lex.Token, i: *usize, name: []const u8, key: []const u8) diag.Error!f64 {
    var sign: f64 = 1;
    if (token(t, i.*, .minus) or token(t, i.*, .plus)) {
        if (t[i.*].tag == .minus) sign = -1;
        i.* += 1;
    }
    if (!token(t, i.*, .number)) return d.fail(error.ParseError, 0, "PROC FREQ: invalid {s} plot option {s}=", .{ name, key });
    const value = std.fmt.parseFloat(f64, t[i.*].text) catch return d.fail(error.ParseError, 0, "PROC FREQ: invalid {s} plot option {s}=", .{ name, key });
    i.* += 1;
    return sign * value;
}

const palette = [_][]const u8{ "#829dc5", "#d89883", "#81b0a3", "#c9ad66", "#ad97bd", "#a0a19c" };
fn text(w: *W, x: f64, y: f64, value: []const u8, anchor: []const u8) !void {
    try w.print("<text x=\"{d:.2}\" y=\"{d:.2}\" text-anchor=\"{s}\">", .{ x, y, anchor });
    try svg.escaped(w, value);
    try w.writeAll("</text>");
}
fn title(w: *W, kind: Kind, heading: []const u8, subtitle: []const u8, width: f64, height: f64) !void {
    try w.print("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"{d}\" height=\"{d}\" viewBox=\"0 0 {d} {d}\" role=\"img\" data-kind=\"{s}\"><title>", .{ width, height, width, height, @tagName(kind) });
    try svg.escaped(w, heading);
    try w.writeAll("</title><style>text{font:12px system-ui,sans-serif;fill:#1d2935}.heading{font-size:18px;font-weight:600}.axes path{stroke:#84909c;fill:none}.grid{stroke:#dde3e8}.bar,.tile{stroke:#677c90;stroke-width:.75}.dot{stroke:white;stroke-width:1}</style>");
    try w.print("<rect width=\"100%\" height=\"100%\" fill=\"white\"/><text class=\"heading\" text-anchor=\"middle\" x=\"{d}\" y=\"23\">", .{width / 2});
    try svg.escaped(w, heading);
    try w.writeAll("</text>");
    if (subtitle.len > 0) try text(w, width / 2, 42, subtitle, "middle");
}
fn level(a: A, l: tm.Level) ![]const u8 {
    return switch (l.value) {
        .str => |v| std.mem.trimEnd(u8, v, " "),
        .num => |v| if (std.math.isNan(v)) "." else try svg.label(a, v),
    };
}
fn subheading(a: A, by: []const u8, tab: *const tm.Table, stratum: usize) ![]const u8 {
    var out: W.Allocating = .init(a);
    try out.writer.writeAll(by);
    const n = tab.dimensions.len;
    if (n <= 2) return out.written();
    const key = stratum * tab.dimensions[n - 2].levels.len * tab.dimensions[n - 1].levels.len;
    for (tab.dimensions[0 .. n - 2], 0..) |dim, i| {
        if (out.written().len > 0) try out.writer.writeAll("    ");
        try out.writer.print("{s} = {s}", .{ dim.name, try level(a, tab.level(key, i)) });
    }
    return out.written();
}
const Rect = struct { x: f64, y: f64, w: f64, h: f64 };
fn rect(w: *W, r: Rect, class: []const u8, color: []const u8, count: f64, value: f64) !void {
    try w.print("<rect class=\"{s}\" x=\"{d:.2}\" y=\"{d:.2}\" width=\"{d:.2}\" height=\"{d:.2}\" fill=\"{s}\" data-count=\"{d}\" data-value=\"{d}\"/>", .{ class, r.x, r.y, @max(0, r.w), @max(0, r.h), color, count, value });
}
fn mark(w: *W, r: Rect, from: f64, to: f64, index: f64, spacing: f64, range: svg.Range, dot: bool, horizontal: bool, color: []const u8, count: f64, value: f64) !void {
    const lo = (from - range.lo) / (range.hi - range.lo);
    const hi = (to - range.lo) / (range.hi - range.lo);
    const x = if (horizontal) r.x + r.w * hi else r.x + index * r.w;
    const y = if (horizontal) r.y + r.h * (1 - index) else r.y + r.h * (1 - hi);
    if (dot) try w.print("<circle class=\"dot\" cx=\"{d:.2}\" cy=\"{d:.2}\" r=\"4\" fill=\"{s}\" data-count=\"{d}\" data-value=\"{d}\"/>", .{ x, y, color, count, value }) else {
        const bar = if (horizontal) Rect{ .x = r.x + r.w * @min(lo, hi), .y = y - r.h * spacing / 2, .w = r.w * @abs(hi - lo), .h = r.h * spacing } else Rect{ .x = x - r.w * spacing / 2, .y = r.y + r.h * (1 - @max(lo, hi)), .w = r.w * spacing, .h = r.h * @abs(hi - lo) };
        try rect(w, bar, "bar", color, count, value);
    }
}
fn tickStep(range: svg.Range) f64 {
    const ideal = (range.hi - range.lo) / 5;
    const decade = std.math.pow(f64, 10, @floor(@log10(ideal)));
    const scale = ideal / decade;
    return decade * @as(f64, if (scale < 1.5) 1 else if (scale < 3) 2 else if (scale < 7) 5 else 10);
}
fn roundedRange(range: svg.Range) svg.Range {
    const step = tickStep(range);
    return .{ .lo = @floor(range.lo / step) * step, .hi = @ceil(range.hi / step) * step };
}
fn axes(a: A, w: *W, r: Rect, yr: svg.Range, horizontal: bool) !void {
    try w.print("<g class=\"axes\"><path d=\"M{d} {d}v{d}h{d}\"/>", .{ r.x, r.y, r.h, r.w });
    const step = tickStep(yr);
    const first = @ceil(yr.lo / step) * step;
    for (0..12) |i| {
        const v = first + @as(f64, @floatFromInt(i)) * step;
        if (v > yr.hi + step * 1e-10) break;
        const u = (v - yr.lo) / (yr.hi - yr.lo);
        const x = if (horizontal) r.x + u * r.w else r.x;
        const y = if (horizontal) r.y + r.h else r.y + r.h * (1 - u);
        try w.print("<line class=\"grid\" x1=\"{d:.2}\" y1=\"{d:.2}\" x2=\"{d:.2}\" y2=\"{d:.2}\"/>", .{ x, y, if (horizontal) x else x + r.w, if (horizontal) y - r.h else y });
        try text(w, if (horizontal) x else x - 7, if (horizontal) y + 16 else y + 4, try svg.label(a, v), if (horizontal) "middle" else "end");
    }
    try w.writeAll("</g>");
}
fn standardHeading(a: A, kind: Kind, rows: tm.Dimension, columns: ?tm.Dimension) ![]const u8 {
    const lead: []const u8 = switch (kind) {
        .freqplot, .mosaicplot => "Distribution of",
        .cumfreqplot => "Cumulative Distribution of",
        .deviationplot => "Deviations of",
        .agreeplot => "Agreement of",
        .relriskplot, .oddsratioplot, .riskdiffplot, .kappaplot, .wtkappaplot => unreachable,
    };
    if (columns) |col| return std.fmt.allocPrint(a, "{s} {s} {s} {s}", .{ lead, rows.name, if (kind == .agreeplot) "and" else "by", col.name });
    return std.fmt.allocPrint(a, "{s} {s}", .{ lead, rows.name });
}
fn category(w: *W, r: Rect, pos: f64, s: []const u8, horizontal: bool) !void {
    try text(w, if (horizontal) r.x - 8 else r.x + r.w * pos, if (horizontal) r.y + r.h * (1 - pos) + 4 else r.y + r.h + 18, s, if (horizontal) "end" else "middle");
}
fn axisTitles(w: *W, r: Rect, x: []const u8, y: []const u8) !void {
    try text(w, r.x + r.w / 2, r.y + r.h + 45, x, "middle");
    try w.print("<text transform=\"translate(19 {d}) rotate(-90)\" text-anchor=\"middle\">", .{r.y + r.h / 2});
    try svg.escaped(w, y);
    try w.writeAll("</text>");
}
fn one(a: A, tab: *const tm.Table, req: freq.Request, p: Plot, sc: tm.ScoredMatrix, sub: []const u8) ![]const u8 {
    const counts = sc.matrix.counts;
    var total: f64 = 0;
    for (counts) |c| total += c;
    const values = try a.alloc(f64, counts.len);
    var cum: f64 = 0;
    var yr = svg.Range{ .lo = 0, .hi = 0 };
    const gof = if (p.kind == .deviationplot) try stat.goodnessOfFit(counts, req.resolved_expected, req.statistics.df) else null;
    const factor = if (gof != null) try stat.expectedFactor(counts.len, total, req.resolved_expected) else 1;
    for (counts, values, 0..) |c, *v, i| {
        cum += c;
        v.* = if (gof != null) blk: {
            const e = switch (req.resolved_expected) {
                .equal => total / @as(f64, @floatFromInt(counts.len)),
                .proportions, .frequencies => |list| list[i] * factor,
            };
            break :blk (c - e) / e;
        } else (if (p.kind == .cumfreqplot) cum else c) * (if (p.scale == .percent) 100 / total else 1);
        yr.add(v.*);
    }
    if (yr.hi == yr.lo) yr.hi = yr.lo + 1;
    yr = roundedRange(yr);
    var out: W.Allocating = .init(a);
    const w = &out.writer;
    const dim = tab.dimensions[0];
    try title(w, p.kind, try standardHeading(a, p.kind, dim, null), sub, 690, 454);
    const r = Rect{ .x = 91, .y = 62, .w = 555, .h = 310 };
    try axes(a, w, r, yr, p.horizontal);
    const n = if (req.maxlevels) |max| if (p.kind == .freqplot) @min(max, counts.len) else counts.len else counts.len;
    for (values[0..n], counts[0..n], sc.row_levels[0..n], 0..) |v, c, l, i| {
        const k = @as(f64, @floatFromInt(n));
        const pos = (@as(f64, @floatFromInt(i)) + 0.5) / k;
        try category(w, r, pos, try level(a, l), p.horizontal);
        try mark(w, r, 0, v, pos, 0.78 / k, yr, p.dot, p.horizontal, palette[0], c, v);
    }
    const quantity: []const u8 = if (gof != null) "Relative Deviation" else if (p.scale == .percent) "Percent" else "Frequency";
    const dim_name = dim.label orelse dim.name;
    try axisTitles(w, r, if (p.horizontal) quantity else dim_name, if (p.horizontal) dim_name else quantity);
    if (gof) |g| if (!p.nostat and std.math.isFinite(g.pearson.p)) {
        const prob = try @import("../format.zig").apply(a, .{ .num = g.pearson.p }, "PVALUE6.4");
        try text(w, 91, 442, try std.fmt.allocPrint(a, "Pr > ChiSq   {s}", .{std.mem.trim(u8, prob, " ")}), "start");
    };
    try w.writeAll("</svg>");
    return out.written();
}

const Grid = struct {
    sc: tm.ScoredMatrix,
    rows: []const f64,
    cols: []const f64,
    total: f64,
    fn init(a: A, sc: tm.ScoredMatrix) !Grid {
        const m = sc.matrix;
        const rows = try a.alloc(f64, m.rows);
        const cols = try a.alloc(f64, m.cols);
        @memset(rows, 0);
        @memset(cols, 0);
        var total: f64 = 0;
        for (0..m.rows) |r| for (0..m.cols) |c| {
            const value = m.counts[r * m.cols + c];
            rows[r] += value;
            cols[c] += value;
            total += value;
        };
        return .{ .sc = sc, .rows = rows, .cols = cols, .total = total };
    }
    fn at(g: Grid, r: usize, c: usize) f64 {
        return g.sc.matrix.counts[r * g.sc.matrix.cols + c];
    }
    fn v(g: Grid, r: usize, c: usize, p: Plot) f64 {
        const count = g.at(r, c);
        const denom = if (p.byrow) g.rows[r] else g.cols[c];
        return switch (p.scale) {
            .freq => count,
            .percent => count / g.total * 100,
            .grouppercent => if (denom > 0) count / denom * 100 else 0,
        };
    }
};
// A vertical panel layout puts the table's row levels on the Y axis.
// Turning each graph cell horizontally exchanges category and panel roles.
/// Whether the row levels run along the category axis, the column levels
/// then being the sections (cells) of the plot. SAS 9.4M9 sections, from the
/// panel counts of 20 layouts of a 3 x 6 table: the GROUPBY= variable (the
/// column variable by default), except in the vertical bar chart of the
/// GROUPVERTICAL layout, where it is the other variable.
fn rowsOnAxis(p: Plot) bool {
    // TWOWAY=CLUSTER and STACKED have one panel and no sections.
    if (p.layout == .cluster or p.layout == .stacked) return p.byrow;
    const vertical_bars = !p.dot and !p.horizontal and p.layout == .groupvertical;
    return p.byrow == vertical_bars;
}
fn twoFrequency(a: A, p: Plot, g: Grid, row: tm.Dimension, col: tm.Dimension, subtitle: []const u8, start: usize, nfacets: usize) ![]const u8 {
    const rows_on_axis = rowsOnAxis(p);
    const cats = if (rows_on_axis) g.sc.row_levels else g.sc.col_levels;
    const series = if (rows_on_axis) g.sc.col_levels else g.sc.row_levels;
    const dim = if (rows_on_axis) row else col;
    const other = if (rows_on_axis) col else row;
    const panels = p.layout == .groupvertical or p.layout == .grouphorizontal;
    const npc = if (panels) nfacets else 1;
    const across = p.layout == .grouphorizontal;
    const width: f64 = if (across) 110 + @as(f64, @floatFromInt(npc)) * 235 else 690;
    const height: f64 = if (panels and !across) 113 + @as(f64, @floatFromInt(npc)) * 165 else 465;
    var out: W.Allocating = .init(a);
    const w = &out.writer;
    try title(w, p.kind, try standardHeading(a, p.kind, row, col), subtitle, width, height);
    var max: f64 = 0;
    for (0..cats.len) |i| {
        var sum: f64 = 0;
        for (0..series.len) |j| {
            const v = g.v(if (rows_on_axis) i else j, if (rows_on_axis) j else i, p);
            max = @max(max, v);
            sum += v;
        }
        if (p.layout == .stacked and !p.dot) max = @max(max, sum);
    }
    const yr = roundedRange(.{ .lo = 0, .hi = if (max > 0) max else 1 });
    const categorical = dim.label orelse dim.name;
    const quantity: []const u8 = if (p.scale == .freq) "Frequency" else "Percent";
    for (0..npc) |pi| {
        const rect_ = Rect{ .x = if (across) 85 + 235 * @as(f64, @floatFromInt(pi)) else 89, .y = if (panels and !across) 78 + 165 * @as(f64, @floatFromInt(pi)) else 72, .w = if (across) 210 else 550, .h = if (panels and !across) 120 else 285 };
        try w.writeAll("<g class=\"panel\">");
        if (panels) try text(w, rect_.x, rect_.y - 7, try std.fmt.allocPrint(a, "{s} = {s}", .{ other.name, try level(a, series[start + pi]) }), "start");
        try axes(a, w, rect_, yr, p.horizontal);
        for (cats, 0..) |l, i| {
            const nc = @as(f64, @floatFromInt(cats.len));
            const middle = (@as(f64, @floatFromInt(i)) + 0.5) / nc;
            try category(w, rect_, middle, try level(a, l), p.horizontal);
            const from = if (panels) start + pi else 0;
            const end = if (panels) from + 1 else series.len;
            var base: f64 = 0;
            for (from..end) |j| {
                const rr = if (rows_on_axis) i else j;
                const cc = if (rows_on_axis) j else i;
                const v = g.v(rr, cc, p);
                const ns = @as(f64, @floatFromInt(series.len));
                const pos = if (p.layout == .cluster) middle + ((@as(f64, @floatFromInt(j)) + 0.5) / ns - 0.5) * 0.86 / nc else middle;
                const band = 0.86 / nc / (if (p.layout == .cluster) ns else 1);
                try mark(w, rect_, base, base + v, pos, band, yr, p.dot, p.horizontal, palette[j % palette.len], g.at(rr, cc), v);
                if (p.layout == .stacked and !p.dot) base += v;
            }
        }
        if (pi + 1 == npc) try axisTitles(w, rect_, if (p.horizontal) quantity else categorical, if (p.horizontal) categorical else quantity);
        try w.writeAll("</g>");
    }
    if (!panels) {
        const spacing = (width - 100) / @as(f64, @floatFromInt(series.len));
        for (series, 0..) |l, j| {
            const x = 60 + @as(f64, @floatFromInt(j)) * spacing;
            try w.print("<rect x=\"{d:.2}\" y=\"{d}\" width=\"9\" height=\"9\" fill=\"{s}\"/>", .{ x, height - 25, palette[j % palette.len] });
            try text(w, x + 12, height - 17, try std.fmt.allocPrint(a, "{s} = {s}", .{ other.name, try level(a, l) }), "start");
        }
    }
    try w.writeAll("</svg>");
    return out.written();
}
fn mosaic(a: A, p: Plot, g: Grid, row: tm.Dimension, col: tm.Dimension, sub: []const u8) ![]const u8 {
    const r = Rect{ .x = 90, .y = 58, .w = if (p.square) 390 else 545, .h = 390 };
    const width = r.w + 145;
    var out: W.Allocating = .init(a);
    const w = &out.writer;
    try title(w, p.kind, try standardHeading(a, p.kind, row, col), sub, width, 515);
    var begin_x: f64 = 0;
    for (g.cols, g.sc.col_levels, 0..) |margin, l, c| {
        if (margin == 0) continue;
        const panel_w = r.w * margin / g.total;
        const x = r.x + begin_x / g.total * r.w;
        var begin_y: f64 = 0;
        for (g.rows, 0..) |_, i| {
            const n = g.at(i, c);
            const height = r.h * n / margin;
            if (n > 0) try rect(w, .{ .x = x + 1, .y = r.y + begin_y / margin * r.h + 1, .w = @max(0, panel_w - 2), .h = @max(0, height - 2) }, "tile", palette[(g.rows.len - 1 - i) % palette.len], n, n / g.total);
            if (c == 0 and n > 0) try text(w, r.x - 6, r.y + (begin_y + n / 2) / margin * r.h + 4, try level(a, g.sc.row_levels[i]), "end");
            begin_y += n;
        }
        try text(w, x + panel_w / 2, r.y + r.h + 20, try level(a, l), "middle");
        begin_x += margin;
    }
    try axisTitles(w, r, col.label orelse col.name, row.label orelse row.name);
    try w.writeAll("</svg>");
    return out.written();
}
/// AGREEPLOT(STATS): the statistics SAS template Base.Freq.Graphics.AgreePlot
/// writes into the plot: B_N, Kappa and Wt Kappa in 6.4, N in BEST7.; the
/// weighted kappa only for more than two levels.
const AgreeStats = struct { bn: f64, kappa: ?f64, weighted: ?f64, n: f64 };

/// Bangdiwala's B_N: the squared diagonal counts over the sum of the
/// products of the row and column totals (SAS 9.4M9 ODS table BnMeasure:
/// 0.41397849462366 for the 3 x 3 table of the fixture).
fn bangdiwala(g: Grid) f64 {
    var agree: f64 = 0;
    var area: f64 = 0;
    for (g.rows, g.cols, 0..) |rows, cols, i| {
        agree += g.at(i, i) * g.at(i, i);
        area += rows * cols;
    }
    return agree / area;
}

fn agreement(a: A, p: Plot, g: Grid, row: tm.Dimension, col: tm.Dimension, sub: []const u8, stats: ?AgreeStats) ![]const u8 {
    const r = Rect{ .x = 102, .y = 64, .w = 400, .h = 400 };
    var out: W.Allocating = .init(a);
    const w = &out.writer;
    try title(w, p.kind, try standardHeading(a, p.kind, row, col), sub, 620, 549);
    const scale = r.w / g.total;
    var row0: f64 = 0;
    var col0: f64 = 0;
    try w.print("<rect class=\"frame\" x=\"{d}\" y=\"{d}\" width=\"{d}\" height=\"{d}\" fill=\"none\" stroke=\"#86909a\"/>", .{ r.x, r.y, r.w, r.h });
    for (g.rows, g.cols, 0..) |rows, cols, i| {
        // Successive agreement bands are nested rectangles of row and
        // column counts within a given distance of the diagonal cell.
        var band = if (p.partial) g.rows.len else @as(usize, 1);
        while (band > 0) {
            band -= 1;
            var left = row0;
            var bottom = col0;
            var wide: f64 = 0;
            var high: f64 = 0;
            for (0..g.rows.len) |j| {
                if (j + band < i) {
                    left += g.at(i, j);
                    bottom += g.at(j, i);
                }
                if (j + band >= i and j <= i + band) {
                    wide += g.at(i, j);
                    high += g.at(j, i);
                }
            }
            const shade: []const u8 = if (band == 0) "#8eafcf" else if (band == 1) "#d0e2ee" else "#eff5f9";
            try rect(w, .{ .x = r.x + left * scale, .y = r.y + r.h - (bottom + high) * scale, .w = wide * scale, .h = high * scale }, if (band == 0) "exact" else "partial", shade, g.at(i, i), wide * high);
        }
        try w.print("<rect class=\"margin\" x=\"{d:.2}\" y=\"{d:.2}\" width=\"{d:.2}\" height=\"{d:.2}\" fill=\"none\" stroke=\"#6989a8\"/>", .{ r.x + row0 * scale, r.y + r.h - (col0 + cols) * scale, rows * scale, cols * scale });
        try text(w, r.x + (row0 + rows / 2) * scale, r.y + r.h + 18, try level(a, g.sc.row_levels[i]), "middle");
        try text(w, r.x - 7, r.y + r.h - (col0 + cols / 2) * scale + 3, try level(a, g.sc.col_levels[i]), "end");
        row0 += rows;
        col0 += cols;
    }
    try w.print("<path class=\"diagonal\" d=\"M{d} {d}l{d} -{d}\" stroke=\"#899fb7\"/>", .{ r.x, r.y + r.h, r.w, r.h });
    if (p.showscale) {
        for (0..5) |i| {
            const t = @as(f64, @floatFromInt(i)) / 4;
            try text(w, r.x + r.w + 7, r.y + r.h * (1 - t) + 4, try svg.label(a, t * g.total), "start");
        }
        try w.print("<text text-anchor=\"middle\" transform=\"translate(557 {d}) rotate(-90)\">Cumulative Frequency</text>", .{r.y + r.h / 2});
    }
    try axisTitles(w, r, row.label orelse row.name, col.label orelse col.name);
    if (stats) |v| {
        const fmt = @import("../format.zig");
        try w.print("<g class=\"stats\" data-bn=\"{d}\" data-n=\"{d}\">", .{ v.bn, v.n });
        var y: f64 = r.y + 16;
        const lines = [_]struct { []const u8, ?f64, []const u8 }{ .{ "B_N", v.bn, "6.4" }, .{ "Kappa", v.kappa, "6.4" }, .{ "Wt Kappa", v.weighted, "6.4" }, .{ "N", v.n, "BEST7." } };
        for (lines) |line| {
            const value = line[1] orelse continue;
            try text(w, r.x + 8, y, line[0], "start");
            try text(w, r.x + 118, y, std.mem.trim(u8, try fmt.apply(a, .{ .num = value }, line[2]), " "), "end");
            y += 15;
        }
        try w.writeAll("</g>");
    }
    if (p.legend) {
        try text(w, 125, 536, "Exact agreement", "start");
        try w.writeAll("<rect x=\"106\" y=\"526\" width=\"11\" height=\"11\" fill=\"#8eafcf\"/>");
        if (p.partial) {
            try text(w, 290, 536, "Partial agreement", "start");
            try w.writeAll("<rect x=\"270\" y=\"526\" width=\"11\" height=\"11\" fill=\"#d0e2ee\"/>");
        }
    }
    try w.writeAll("</svg>");
    return out.written();
}
fn applicable(kind: Kind, req: freq.Request, n: usize) bool {
    return switch (kind) {
        .freqplot => true,
        .cumfreqplot => n == 1,
        .deviationplot => n == 1 and req.statistics.chisq,
        .mosaicplot => n >= 2,
        .agreeplot => n >= 2 and req.stratified.agreement.enabled,
        // Summary graphs: one per multiway table, never per stratum.
        .relriskplot, .oddsratioplot, .riskdiffplot, .kappaplot, .wtkappaplot => false,
    };
}
pub const RatioRow = struct { label: []const u8, value: ?f64 = null, lower: ?f64 = null, upper: ?f64 = null, common: bool = false };
/// The strata of one multiway table, in table order.
pub const Strata = struct {
    labels: []const []const u8,
    matrices: []const strat.Matrix,
    /// Whether the column levels of each stratum give valid kappa weights.
    scores_valid: []const bool,
};
fn exactCells(d: *diag.Diagnostics, m: strat.Matrix) diag.Error![4]u32 {
    var cells: [4]u32 = undefined;
    for (m.counts[0..4], &cells) |v, *cell| {
        if (!(std.math.isFinite(v) and v >= 0 and v <= std.math.maxInt(u32) and v == @floor(v))) return proc.failGap(d, 0, "PROC FREQ: exact confidence limits in a plot need integer cell counts", .{});
        cell.* = @intFromFloat(v);
    }
    return cells;
}
/// A plot of exact limits needs the EXACT statement that computes them
/// (pp.135-137); the messages are those of SAS 9.4M9.
fn requireExact(d: *diag.Diagnostics, p: Plot, req: freq.Request) diag.Error!void {
    const families = req.exact.expanded(false);
    const number: u8 = if (p.second_column) '2' else '1';
    switch (p.kind) {
        .oddsratioplot => if (!families.contains(.oddsratio)) return d.fail(error.ExecError, 0, "To display exact confidence limits in an Odds Ratio Plot, you must also specify the OR option in the EXACT statement.", .{}),
        .relriskplot => {
            const column = req.exact.relrisk.column orelse .first;
            const covered = families.contains(.relrisk) and (column == .both or (column == .second) == p.second_column);
            if (!covered) return d.fail(error.ExecError, 0, "To display exact confidence limits for column {c} relative risks in a Relative Risk Plot, you must also specify the RELRISK{s} option in the EXACT statement.", .{ number, if (p.second_column) "(COLUMN=2)" else "" });
        },
        .riskdiffplot => {
            const column = req.exact.riskdiff.column orelse .both;
            const covered = families.contains(.riskdiff) and (column == .both or (column == .second) == p.second_column);
            if (!covered) return d.fail(error.ExecError, 0, "To display exact confidence limits for column {c} risk differences in a Risk Difference Plot, you must also specify the RISKDIFF or RISKDIFF{c} option in the EXACT statement.", .{ number, number });
        },
        else => unreachable,
    }
}
fn exactRiskLimits(cx: proc.ProcCtx, table: risk.Table2x2, column: risk.Column, family: unconditional.Family, method: unconditional.Method, alpha: f64) diag.Error!risk.Interval {
    const result = try unconditional.riskLimitsSas(table, column, family, method, alpha, .{ .allocator = cx.arena });
    const interval = switch (result) {
        .complete => |v| v,
        .exhausted => return proc.failGap(cx.diags, 0, "PROC FREQ: exact confidence limit resource budget exhausted in a plot", .{}),
    };
    // SAS 9.4M9 plots an unbounded exact limit on an axis whose extent has no
    // documented rule; such a plot is not drawn here.
    for ([_]?f64{ interval.lower, interval.upper }) |limit| if (limit) |v| {
        if (!std.math.isFinite(v)) return proc.failGap(cx.diags, 0, "PROC FREQ: an unbounded exact confidence limit is not supported in a plot", .{});
    };
    return .{ .lower = interval.lower, .upper = interval.upper };
}
/// One row per stratum plus, optionally, the common (overall) statistic.
/// Every value comes unchanged from the kernel that the listing uses (S154
/// physical pp.3204-3207, 3234-3236; exact limits pp.189, 201, 204; kappa
/// pp.216-219); no estimate is recomputed here.
pub fn ratioRows(cx: proc.ProcCtx, p: Plot, strata: Strata, req: freq.Request, with_common: bool) diag.Error![]RatioRow {
    const a = cx.arena;
    const alpha = req.statistics.alpha;
    var rows: std.ArrayList(RatioRow) = .empty;
    const column: risk.Column = if (p.second_column) .second else .first;
    if (isRatio(p.kind) and p.limits == .exact) try requireExact(cx.diags, p, req);
    var kappas: std.ArrayList(?strat.Estimate) = .empty;
    for (strata.labels, strata.matrices, strata.scores_valid) |name, m, scores_valid| {
        var row = RatioRow{ .label = name };
        if (isKappa(p.kind)) {
            if (m.rows != m.cols or m.rows < 2) return error.ExecError;
            const weight: strat.KappaWeight = if (p.kind == .kappaplot) .simple else req.stratified.agreement.weight;
            var result: ?strat.Kappa = null;
            if (p.kind == .kappaplot) {
                result = try strat.kappa(a, m, .simple, alpha, 0);
            } else if (scores_valid) {
                // As the listing: no weighted kappa without valid weights.
                const weights = strat.agreementWeights(a, m, weight) catch |err| blk: {
                    if (err == error.OutOfMemory) return err;
                    break :blk strat.AgreementWeights{ .values = &.{}, .valid = false };
                };
                if (weights.valid) result = try strat.kappa(a, m, weight, alpha, 0);
            }
            if (result) |v| {
                row.value = v.coefficient.value;
                // The limits are those of the listing, which keeps them in [-1, 1].
                row.lower = @max(-1, v.coefficient.lower);
                row.upper = @min(1, v.coefficient.upper);
            }
            try kappas.append(a, if (result) |v| v.coefficient else null);
            try rows.append(a, row);
            continue;
        }
        if (m.rows != 2 or m.cols != 2) return error.ExecError;
        const table = risk.Table2x2{ .cells = m.counts[0..4].* };
        if (p.kind == .riskdiffplot) {
            // RISKDIFF(CORRECT) applies to the Wald and Newcombe limits, as in the listing.
            const correct = if (req.risk.difference) |difference| difference.correct else false;
            if (risk.difference(table, column, alpha, correct)) |v| {
                if (v.estimate) |e| if (std.math.isFinite(e)) {
                    row.value = e;
                    const limits: risk.Interval = switch (p.limits) {
                        .wald => v.limits,
                        .exact => blk: {
                            _ = try exactCells(cx.diags, m);
                            // The listing derives the column 2 limits from column 1 unless
                            // EXACT RISKDIFF(COLUMN=2) asks for column 2 alone.
                            const direct = req.exact.riskdiff.column == .second or !p.second_column;
                            const found = try exactRiskLimits(cx, table, if (direct) column else .first, .difference, req.exact.riskdiff.method, alpha);
                            break :blk if (direct) found else .{ .lower = if (found.upper) |u| -u else null, .upper = if (found.lower) |l| -l else null };
                        },
                        .ac => try risk.differenceLimits(table, column, alpha, .agresti_caffo, correct, true),
                        .ha => try risk.differenceLimits(table, column, alpha, .hauck_anderson, correct, true),
                        .mn => try risk.differenceLimits(table, column, alpha, .miettinen_nurminen, correct, true),
                        .newcombe => try risk.differenceLimits(table, column, alpha, .newcombe, correct, true),
                        .waldmodified, .score, .lr, .midp => unreachable,
                    };
                    row.lower = limits.lower;
                    row.upper = limits.upper;
                };
            } else |_| {}
            try rows.append(a, row);
            continue;
        }
        const kind: risk.RatioKind = if (p.kind == .oddsratioplot) .odds_ratio else .relative_risk;
        // The plotted statistic is the unmodified ratio whatever the limit
        // type (SAS 9.4M9 plot data with CL=WALDMODIFIED).
        if (risk.ratio(table, column, kind, alpha, .wald, true)) |plain| {
            if (plain.estimate) |e| if (std.math.isFinite(e)) {
                // Limits as the listing computes them (score limits bias-corrected).
                const limits: ?risk.Interval = switch (p.limits) {
                    .wald => plain.limits,
                    .waldmodified => if (risk.ratio(table, column, kind, alpha, .wald_modified, true)) |v| v.limits else |_| null,
                    .score => if (risk.ratio(table, column, kind, alpha, .score, true)) |v| v.limits else |_| null,
                    .lr => if (risk.ratio(table, column, kind, alpha, .likelihood_ratio, true)) |v| v.limits else |_| null,
                    .exact, .midp => if (kind == .odds_ratio) blk: {
                        const interval = switch (try exact.oddsRatio(try exactCells(cx.diags, m), alpha, p.limits == .midp, 1000000)) {
                            .complete => |v| v,
                            .exhausted => return proc.failGap(cx.diags, 0, "PROC FREQ: exact confidence limit resource budget exhausted in a plot", .{}),
                        };
                        break :blk risk.Interval{ .lower = interval.lower, .upper = interval.upper };
                    } else blk: {
                        _ = try exactCells(cx.diags, m);
                        break :blk try exactRiskLimits(cx, table, column, .relative_risk, req.exact.relrisk.method, alpha);
                    },
                    .ac, .ha, .mn, .newcombe => unreachable,
                };
                if (limits) |v| {
                    row.value = e;
                    row.lower = v.lower;
                    row.upper = v.upper;
                }
            };
        } else |_| {}
        try rows.append(a, row);
    }
    if (p.order != .table) std.mem.sort(RatioRow, rows.items, p.order, struct {
        fn before(order: Order, x: RatioRow, y: RatioRow) bool {
            const u = x.value orelse return false;
            const v = y.value orelse return true;
            return if (order == .ascending) u < v else u > v;
        }
    }.before);
    if (!with_common) return rows.toOwnedSlice(a);
    if (isKappa(p.kind)) {
        if (try strat.poolKappa(kappas.items, alpha)) |pooled| try rows.append(a, .{ .label = "Overall", .value = pooled.coefficient.value, .lower = pooled.coefficient.lower, .upper = pooled.coefficient.upper, .common = true });
    } else if (p.kind == .riskdiffplot) {
        // SAS 9.4M9 (graph dynamic _COMMONTEXT): Mantel-Haenszel limits beside
        // Wald, Agresti-Caffo and Hauck-Anderson stratum limits, summary score
        // beside score, Newcombe beside Newcombe, none beside exact.
        if (commonMethod(p.limits)) |method| {
            const tables = try a.alloc(risk.Table2x2, strata.matrices.len);
            for (tables, strata.matrices) |*table, m| table.* = .{ .cells = m.counts[0..4].* };
            if (try common_risk.commonDifference(a, tables, method, .{ .column = column, .alpha = alpha })) |v| try rows.append(a, .{ .label = "Common", .value = v.value, .lower = v.limits.lower, .upper = v.limits.upper, .common = true });
        }
    } else if (p.limits == .wald) {
        const mh = try strat.mantelHaenszelRatios(strata.matrices, alpha);
        const common = if (p.kind == .oddsratioplot) mh.odds else if (p.second_column) mh.column2 else mh.column1;
        if (common) |v| try rows.append(a, .{ .label = "Common", .value = v.value, .lower = v.lower, .upper = v.upper, .common = true });
    }
    return rows.toOwnedSlice(a);
}
fn commonMethod(limits: Limits) ?common_risk.Method {
    return switch (limits) {
        .wald, .ac, .ha => .mantel_haenszel,
        .mn => .summary_score,
        .newcombe => .newcombe,
        else => null,
    };
}
fn axisValue(v: f64, base: LogBase) f64 {
    return switch (base) {
        .none => v,
        .two => @log2(v),
        .e => @log(v),
        .ten => @log10(v),
    };
}
/// The values the plot must show (SAS dynamics _ORMIN and _ORMAX): every
/// statistic and confidence limit, the statistics alone under RANGE=CLIP,
/// and a RANGE=(min, max) bound wherever one is given.
pub const Display = struct { lo: f64, hi: f64 };
pub fn ratioDisplay(p: Plot, rows: []const RatioRow) Display {
    var range = svg.Range{};
    for (rows) |row| for ([_]?f64{ row.value, if (p.clip) null else row.lower, if (p.clip) null else row.upper }) |item| {
        const v = item orelse continue;
        if (std.math.isFinite(v)) range.add(v);
    };
    return .{ .lo = p.range_lo orelse range.lo, .hi = p.range_hi orelse range.hi };
}
/// Axis extent in axis units: data units, or exponents on a LOGBASE= axis.
/// Without RANGE= the null value one is inside the extent, which is rounded
/// outward; a RANGE= bound is the extent on its side.
pub fn ratioRange(p: Plot, rows: []const RatioRow) svg.Range {
    const base = p.logbase;
    // A kappa plot has no null value to keep in view.
    var range = svg.Range{};
    if (nullValue(p.kind)) |v| range.add(axisValue(v, base));
    for (rows) |row| for ([_]?f64{ row.value, if (p.clip) null else row.lower, if (p.clip) null else row.upper }) |item| {
        const v = item orelse continue;
        if (!std.math.isFinite(v) or (base != .none and v <= 0)) continue;
        range.add(axisValue(v, base));
    };
    if (!(range.hi >= range.lo)) range = .{ .lo = 0, .hi = 1 };
    if (base == .none) {
        if (!isKappa(p.kind)) range.lo = @min(range.lo, 0);
        if (range.hi == range.lo) range.hi = range.lo + 1;
        range = roundedRange(range);
    } else {
        range = .{ .lo = @floor(range.lo), .hi = @ceil(range.hi) };
        if (range.hi == range.lo) range.hi += 1;
    }
    if (p.range_lo) |v| range.lo = axisValue(v, base);
    if (p.range_hi) |v| range.hi = axisValue(v, base);
    return range;
}
fn nullValue(kind: Kind) ?f64 {
    return if (isKappa(kind)) null else if (kind == .riskdiffplot) 0 else 1;
}
/// Fraction of the axis length at which a ratio is drawn.
pub fn ratioPosition(v: f64, range: svg.Range, base: LogBase) f64 {
    if (base != .none and v <= 0) return 0;
    return std.math.clamp((axisValue(v, base) - range.lo) / (range.hi - range.lo), 0, 1);
}
const ratio_row_height: f64 = 34;
fn ratioRect(p: Plot, count: usize) Rect {
    return .{ .x = 150, .y = 62, .w = if (p.stats) 300 else 490, .h = ratio_row_height * @as(f64, @floatFromInt(@max(count, 1))) };
}
fn limitsName(limits: Limits) []const u8 {
    // SAS 9.4M9 graph titles (dynamic _TITLE).
    return switch (limits) {
        .wald => "Wald",
        .waldmodified => "Wald Modified",
        .score => "Score",
        .lr => "Likelihood Ratio",
        .exact => "Exact",
        .midp => "Mid-p",
        .ac, .ha, .mn, .newcombe => unreachable,
    };
}
/// Risk difference limit types as SAS 9.4M9 names them beside the plot
/// (graph dynamic _STRATATEXT); the graph title names no type.
fn differenceLimitsName(limits: Limits, method: unconditional.Method) []const u8 {
    return switch (limits) {
        .wald => "Wald",
        .ac => "Agresti-Caffo",
        .ha => "Hauck-Anderson",
        .mn => "Score (MN)",
        .newcombe => "Newcombe",
        .exact => if (method == .noscore) "Exact" else "Exact (Score)",
        else => unreachable,
    };
}
pub fn ratioSvg(a: A, p: Plot, rows: []const RatioRow, all: []const RatioRow, sub: []const u8, alpha: f64, exact_method: unconditional.Method) ![]const u8 {
    const odds = p.kind == .oddsratioplot;
    const difference = p.kind == .riskdiffplot;
    const statistic: []const u8 = switch (p.kind) {
        .oddsratioplot => "Odds Ratio",
        .riskdiffplot => "Risk Difference",
        .relriskplot => "Relative Risk",
        .kappaplot => "Kappa Coefficient",
        .wtkappaplot => "Weighted Kappa Coefficient",
        else => unreachable,
    };
    const percent = try svg.label(a, 100 * (1 - alpha));
    const r = ratioRect(p, rows.len);
    // Every panel of one plot shares the axis of all its statistics.
    const range = ratioRange(p, all);
    const display = ratioDisplay(p, all);
    var out: W.Allocating = .init(a);
    const w = &out.writer;
    // SAS 9.4M9 graph titles (dynamic _TITLE); the risk difference and kappa titles name no limit type.
    try title(w, p.kind, if (difference or isKappa(p.kind)) try std.fmt.allocPrint(a, "{s}s with {s}% Confidence Limits", .{ statistic, percent }) else try std.fmt.allocPrint(a, "{s}s with {s}% {s} Confidence Limits", .{ statistic, percent, limitsName(p.limits) }), sub, 690, r.y + r.h + 70);
    try w.print("<g class=\"axes\" data-scale=\"{s}\" data-range-min=\"{d}\" data-range-max=\"{d}\" data-cldisplay=\"{s}\"><path d=\"M{d} {d}v{d}h{d}\"/>", .{ if (p.logbase == .none) "linear" else @tagName(p.logbase), display.lo, display.hi, @tagName(p.error_bars), r.x, r.y, r.h, r.w });
    const step: f64 = if (p.logbase == .none) tickStep(range) else @max(1, @ceil((range.hi - range.lo) / 8));
    var tick = @ceil(range.lo / step - 1e-10) * step;
    while (tick <= range.hi + step * 1e-10) : (tick += step) {
        const x = r.x + r.w * (tick - range.lo) / (range.hi - range.lo);
        const shown = switch (p.logbase) {
            .none => tick,
            .two => std.math.pow(f64, 2, tick),
            .e => @exp(tick),
            .ten => std.math.pow(f64, 10, tick),
        };
        try w.print("<line class=\"grid\" x1=\"{d:.2}\" y1=\"{d:.2}\" x2=\"{d:.2}\" y2=\"{d:.2}\"/>", .{ x, r.y, x, r.y + r.h });
        try text(w, x, r.y + r.h + 16, try svg.label(a, if (@abs(shown) < step * 1e-10) 0 else shown), "middle");
    }
    try w.writeAll("</g>");
    const inside = struct {
        fn of(v: f64, extent: svg.Range, base: LogBase) bool {
            if (base != .none and v <= 0) return false;
            const u = axisValue(v, base);
            const slack = 1e-9 * (extent.hi - extent.lo);
            return u >= extent.lo - slack and u <= extent.hi + slack;
        }
    }.of;
    if (nullValue(p.kind)) |null_value| if (inside(null_value, range, p.logbase)) {
        const one_x = r.x + r.w * ratioPosition(null_value, range, p.logbase);
        try w.print("<line class=\"reference\" data-value=\"{d}\" x1=\"{d:.2}\" y1=\"{d:.2}\" x2=\"{d:.2}\" y2=\"{d:.2}\" stroke=\"#84909c\" stroke-dasharray=\"4 3\"/>", .{ null_value, one_x, r.y, one_x, r.y + r.h });
    };
    if (p.stats) {
        try text(w, r.x + r.w + 62, r.y - 8, statistic, "end");
        try text(w, r.x + r.w + 200, r.y - 8, try std.fmt.allocPrint(a, "{s}% Confidence Limits", .{percent}), "end");
    }
    const serifs = p.error_bars == .serif or p.error_bars == .serifarrow;
    const arrows = p.error_bars == .serifarrow or p.error_bars == .linearrow;
    for (rows, 0..) |row, i| {
        const y = r.y + ratio_row_height * (@as(f64, @floatFromInt(i)) + 0.5);
        try text(w, r.x - 8, y + 4, row.label, "end");
        try w.print("<g class=\"{s}\" data-label=\"", .{if (row.common) "estimate common" else "estimate"});
        try svg.escaped(w, row.label);
        try w.writeAll("\"");
        if (row.value) |v| try w.print(" data-value=\"{d}\"", .{v});
        if (row.lower) |v| try w.print(" data-lower=\"{d}\"", .{v});
        if (row.upper) |v| try w.print(" data-upper=\"{d}\"", .{v});
        try w.writeAll(">");
        if (row.lower != null and row.upper != null) {
            // An error bar is cut where RANGE= ends the axis: the cut end
            // loses its serif and, with an ARROW display, gains an arrowhead.
            // A bar wholly outside the axis leaves only an arrowhead that
            // points toward the statistic (p.136).
            const edge = struct {
                fn of(v: f64, base: LogBase) f64 {
                    return if (base != .none and v <= 0) -std.math.inf(f64) else axisValue(v, base);
                }
            }.of;
            const low = edge(row.lower.?, p.logbase);
            const high = edge(row.upper.?, p.logbase);
            const slack = 1e-9 * (range.hi - range.lo);
            const low_in = low >= range.lo - slack;
            const high_in = high <= range.hi + slack;
            const visible = high >= range.lo - slack and low <= range.hi + slack;
            const lo = r.x + r.w * ratioPosition(row.lower.?, range, p.logbase);
            const hi = r.x + r.w * ratioPosition(row.upper.?, range, p.logbase);
            if (visible) {
                if (p.error_bars == .bar) {
                    const half = 4 * (p.bar_width orelse 1);
                    try w.print("<rect class=\"limits\" data-clipped=\"{s}\" x=\"{d:.2}\" y=\"{d:.2}\" width=\"{d:.2}\" height=\"{d:.2}\" fill=\"#c5d2e3\" stroke=\"#445b73\"/>", .{ clipName(low_in, high_in), lo, y - half, hi - lo, 2 * half });
                } else {
                    try w.print("<path class=\"limits\" data-clipped=\"{s}\" d=\"M{d:.2} {d:.2}H{d:.2}", .{ clipName(low_in, high_in), lo, y, hi });
                    if (serifs and low_in) try w.print("M{d:.2} {d:.2}v10", .{ lo, y - 5 });
                    if (serifs and high_in) try w.print("M{d:.2} {d:.2}v10", .{ hi, y - 5 });
                    try w.writeAll("\" stroke=\"#445b73\" fill=\"none\"/>");
                }
            }
            if (arrows and !low_in and low <= range.hi + slack) try w.print("<path class=\"arrow\" data-points=\"lower\" d=\"M{d:.2} {d:.2}l7 -4v8z\" fill=\"#445b73\"/>", .{ r.x, y });
            if (arrows and !high_in and high >= range.lo - slack) try w.print("<path class=\"arrow\" data-points=\"upper\" d=\"M{d:.2} {d:.2}l-7 -4v8z\" fill=\"#445b73\"/>", .{ r.x + r.w, y });
            if (arrows and low > range.hi + slack) try w.print("<path class=\"arrow\" data-points=\"upper\" d=\"M{d:.2} {d:.2}l-7 -4v8z\" fill=\"#445b73\"/>", .{ r.x + r.w, y });
            if (arrows and high < range.lo - slack) try w.print("<path class=\"arrow\" data-points=\"lower\" d=\"M{d:.2} {d:.2}l7 -4v8z\" fill=\"#445b73\"/>", .{ r.x, y });
        }
        if (row.value) |v| if (inside(v, range, p.logbase)) {
            const x = r.x + r.w * ratioPosition(v, range, p.logbase);
            if (row.common) try w.print("<path class=\"diamond\" d=\"M{d:.2} {d:.2}l6 6l-6 6l-6 -6z\" fill=\"{s}\"/>", .{ x, y - 6, palette[1] }) else try w.print("<circle class=\"dot\" cx=\"{d:.2}\" cy=\"{d:.2}\" r=\"4\" fill=\"{s}\"/>", .{ x, y, palette[0] });
        };
        try w.writeAll("</g>");
        if (p.stats) for ([_]?f64{ row.value, row.lower, row.upper }, [_]f64{ 62, 130, 200 }) |item, dx| if (item) |v| {
            try w.print("<text class=\"stat\" x=\"{d:.2}\" y=\"{d:.2}\" text-anchor=\"end\">{d:.4}</text>", .{ r.x + r.w + dx, y + 4, v });
        };
    }
    try text(w, r.x + r.w / 2, r.y + r.h + 45, if (odds or isKappa(p.kind)) statistic else if (difference) (if (p.second_column) "Risk Difference (Column 2)" else "Risk Difference (Column 1)") else if (p.second_column) "Relative Risk (Column 2)" else "Relative Risk (Column 1)", "middle");
    if (difference) {
        // The limit types of the stratum and common rows (_STRATATEXT, _COMMONTEXT).
        try w.writeAll("<g class=\"limit-types\">");
        try text(w, r.x, r.y + r.h + 62, try std.fmt.allocPrint(a, "{s} Confidence Limits", .{differenceLimitsName(p.limits, exact_method)}), "start");
        if (all.len > 0 and all[all.len - 1].common) try text(w, r.x + r.w, r.y + r.h + 62, try std.fmt.allocPrint(a, "Common: {s} Confidence Limits", .{switch (commonMethod(p.limits).?) {
            .summary_score => "Summary Score",
            .newcombe => "Newcombe",
            else => "Mantel-Haenszel",
        }}), "end");
        try w.writeAll("</g>");
    }
    try w.writeAll("</svg>");
    return out.written();
}
fn clipName(low_in: bool, high_in: bool) []const u8 {
    return if (low_in and high_in) "none" else if (low_in) "upper" else if (high_in) "lower" else "both";
}
/// NPANELPOS=n: at most |n| stratum statistics per panel, the panels balanced
/// when n is positive (p.137). Returns the number of strata in each panel.
pub fn panelSizes(a: A, count: usize, npanelpos: i64) ![]usize {
    const most: usize = @intCast(@abs(npanelpos));
    if (most == 0 or most >= count) return a.dupe(usize, &.{count});
    const panels = (count + most - 1) / most;
    const sizes = try a.alloc(usize, panels);
    for (sizes, 0..) |*size, k| {
        size.* = if (npanelpos > 0) count / panels + @intFromBool(k < count % panels) else @min(most, count - k * most);
    }
    return sizes;
}
/// A ratio plot with CL=type also lists that limit type for each stratum, as
/// RELRISK(CL=type) or OR(CL=type) would (SAS 9.4M9 adds the RelativeRiskCLs
/// table to the plain RELRISK listing). An explicit request is left alone.
pub fn impliedRisk(a: A, cx: proc.ProcCtx, req: freq.Request) !@import("freq_risk_parse.zig").Options {
    const parse_risk = @import("freq_risk_parse.zig");
    var options = req.risk;
    const session = cx.graphics orelse return options;
    if (session.enabled == false) return options;
    const measures = req.statistics.measures and !req.statistics.measures_only_implied;
    for (req.plots.plots) |p| {
        // Exact limits are listed by the EXACT statement that computes them.
        if (!isRatio(p.kind) or p.limits == .wald or p.limits == .exact) continue;
        const method: parse_risk.Method = switch (p.limits) {
            .wald, .exact => unreachable,
            .waldmodified => .waldmodified,
            .score, .mn => .mn,
            .lr => .lr,
            .midp => .midp,
            .ac => .ac,
            .ha => .ha,
            .newcombe => .newcombe,
        };
        const cls = try a.dupe(parse_risk.CL, &.{.{ .method = method }});
        if (p.kind == .riskdiffplot) {
            // SAS 9.4M9: the PdiffCLs table of the plotted column follows
            // that column's risk table, as RISKDIFF(CL=type) would list it.
            var request = options.difference orelse continue;
            if (request.cls.len != 0) continue;
            const plotted: usize = if (p.column_given) @intFromBool(p.second_column) else request.column;
            // A test of the other column keeps RISKDIFF's own column.
            if (plotted != request.column and (request.tests() or request.both_columns)) continue;
            request.cls = cls;
            request.column = plotted;
            options.difference = request;
        } else if (p.kind == .relriskplot) {
            // PRINTALL keeps the default table beside the limits.
            var request = options.relative_risk orelse if (measures) parse_risk.Request{ .family = .relative_risk, .null_value = 1 } else continue;
            if (request.cls.len != 0 or request.tests()) continue;
            request.cls = cls;
            request.printall = true;
            request.column = if (p.second_column) 1 else 0;
            options.relative_risk = request;
        } else if (options.odds_ratio == null and (measures or options.relative_risk != null)) {
            options.odds_ratio = .{ .family = .odds_ratio, .cls = cls };
        }
    }
    return options;
}
/// S154 Table 47.23 (physical p.3257): one summary graph per multiway table,
/// only with the TABLES option that computes its statistic. Ratio and risk
/// difference plots need h x 2 x 2 tables, kappa plots square tables and
/// weighted kappa plots more than two levels. SAS 9.4M9 draws them after the
/// stratum graphs in this order whatever the order of the requests.
/// Where a finished graph goes: the session's queue, and in route mode the
/// list of ODS TRACE records the listing router places among the tables.
const Sink = struct {
    session: *svg.Session,
    traces: ?*std.ArrayList(GraphTrace),
    request: usize,
    fn put(self: Sink, a: A, kind: []const u8, bytes: []const u8, object: svg.graph_ods.Object, stratum: usize, after_table: bool) !void {
        const list = self.traces orelse return self.session.queue(0, kind, bytes, object);
        if (!try self.session.queueUntraced(0, kind, bytes, object)) return;
        const scope = if (stratum == 0) try std.fmt.allocPrint(a, "Table{d}", .{self.request}) else try std.fmt.allocPrint(a, "Table{d}of{d}", .{ stratum, self.request });
        try list.append(a, .{ .request = self.request, .scope = scope, .after_table = after_table, .name = @tagName(object.name), .label = object.label, .template = object.template, .path = object.path });
    }
};
pub const GraphTrace = @import("../ods_listing.zig").GraphTrace;

/// 1-based number of stratum `id` among the strata the listing shows (those
/// with a missing control level are hidden without MISSING or MISSPRINT).
fn stratumNumber(tab: *const tm.Table, req: freq.Request, id: usize) usize {
    const n = tab.dimensions.len;
    const size = tab.dimensions[n - 1].levels.len * tab.dimensions[n - 2].levels.len;
    var number: usize = 0;
    for (0..id + 1) |stratum| {
        const hidden = for (0..n - 2) |d| {
            if (!req.missing and !req.missprint and tab.level(stratum * size, d).missing) break true;
        } else false;
        if (!hidden) number += 1;
    }
    return number;
}

fn ratioGraphs(cx: proc.ProcCtx, sink: Sink, tab: *tm.Table, req: freq.Request, plots: []const Plot, strata: []const usize, by: []const u8, by_number: ?usize, table_number: usize) diag.Error!void {
    const a = cx.arena;
    const n = tab.dimensions.len;
    if (n < 3) return;
    const measures = req.statistics.measures and !req.statistics.measures_only_implied;
    var labels: std.ArrayList([]const u8) = .empty;
    var matrices: std.ArrayList(strat.Matrix) = .empty;
    var scores_valid: std.ArrayList(bool) = .empty;
    var binary = true;
    var square = true;
    var levels: usize = 0;
    const size = tab.dimensions[n - 1].levels.len * tab.dimensions[n - 2].levels.len;
    for (strata) |id| {
        const sc = (try tab.matrix(a, id)) orelse continue;
        var total: f64 = 0;
        for (sc.matrix.counts) |c| total += c;
        if (!(total > 0)) continue;
        if (sc.matrix.rows != 2 or sc.matrix.cols != 2) binary = false;
        if (sc.matrix.rows != sc.matrix.cols or sc.matrix.rows < 2) square = false;
        levels = @max(levels, sc.matrix.rows);
        var name: W.Allocating = .init(a);
        for (0..n - 2) |j| {
            if (j > 0) name.writer.writeByte(' ') catch return error.OutOfMemory;
            name.writer.writeAll(level(a, tab.level(id * size, j)) catch return error.OutOfMemory) catch return error.OutOfMemory;
        }
        try labels.append(a, name.written());
        try matrices.append(a, sc.matrix);
        try scores_valid.append(a, tab.score_kind != .table or tm.validNumericScores(sc.col_levels));
    }
    if (matrices.items.len == 0) return;
    const source = Strata{ .labels = labels.items, .matrices = matrices.items, .scores_valid = scores_valid.items };
    for ([_]Kind{ .riskdiffplot, .oddsratioplot, .relriskplot, .kappaplot, .wtkappaplot }) |kind| for (plots) |requested| {
        var p = requested;
        if (p.kind != kind) continue;
        const odds = p.kind == .oddsratioplot;
        var with_common = p.common;
        if (isKappa(p.kind)) {
            if (!req.stratified.agreement.enabled or !square or (p.kind == .wtkappaplot and levels < 3)) continue;
        } else if (!binary) {
            continue;
        } else if (p.kind == .riskdiffplot) {
            // Needs the RISKDIFF option, whose COLUMN= is the plot's default
            // column (p.136). The common difference needs RISKDIFF(COMMON) or
            // COMMONRISKDIFF.
            const difference = req.risk.difference orelse continue;
            if (!p.column_given) p.second_column = difference.column == 1 and !difference.both_columns;
            with_common = with_common and req.stratified.common.enabled;
        } else {
            if (!(measures or req.risk.relative_risk != null or (odds and req.risk.odds_ratio != null))) continue;
            // COMMON needs CMH (physical p.3137).
            with_common = with_common and req.stratified.cmh > 0;
        }
        const rows = try ratioRows(cx, p, source, req, with_common);
        if (p.logbase != .none) for ([_]?f64{ p.range_lo, p.range_hi }) |bound| if (bound) |v| {
            if (!(v > 0)) return proc.failGap(cx.diags, 0, "PROC FREQ: a RANGE= bound that is not positive is not supported on a LOGBASE= axis", .{});
        };
        const extent = ratioRange(p, rows);
        if (!(extent.hi > extent.lo)) return cx.diags.fail(error.ParseError, 0, "PROC FREQ: the RANGE= bounds leave nothing to display", .{});
        const common: []const RatioRow = if (rows.len > 0 and rows[rows.len - 1].common) rows[rows.len - 1 ..] else &.{};
        const strata_rows = rows[0 .. rows.len - common.len];
        const sizes = try panelSizes(a, strata_rows.len, p.npanelpos);
        var first: usize = 0;
        for (sizes, 1..) |shown_count, panel| {
            var shown: std.ArrayList(RatioRow) = .empty;
            try shown.appendSlice(a, strata_rows[first .. first + shown_count]);
            try shown.appendSlice(a, common);
            first += shown_count;
            const bytes = ratioSvg(a, p, shown.items, rows, by, req.statistics.alpha, req.exact.riskdiff.method) catch return error.OutOfMemory;
            var object = try svg.graph_ods.freq(a, switch (p.kind) {
                .oddsratioplot => .ORPlot,
                .riskdiffplot => .RiskDiffPlot,
                .relriskplot => .RelRiskPlot,
                .kappaplot => .KappaPlot,
                .wtkappaplot => .WtKappaPlot,
                else => unreachable,
            }, by_number, table_number, 0, .{});
            if (sizes.len > 1) {
                // SAS 9.4M9 ODS TRACE of a paneled plot.
                object.label = try std.fmt.allocPrint(a, "Panel {d}", .{panel});
                object.path = try std.fmt.allocPrint(a, "{s}.{s}", .{ object.path, @tagName(object.name) });
            }
            try sink.put(a, @tagName(p.kind), bytes, object, 0, false);
        }
    };
}
/// `traces` (route mode) receives the ODS TRACE records of the graphs for
/// the listing router; without it each graph is traced as it is queued.
pub fn execute(cx: proc.ProcCtx, tab: *tm.Table, req: freq.Request, by: []const u8, by_number: ?usize, table_number: usize, traces: ?*std.ArrayList(GraphTrace)) diag.Error!void {
    const opt = req.plots;
    const n = tab.dimensions.len;
    const session = cx.graphics orelse {
        if (opt.plots.len > 0) return proc.failGap(cx.diags, 0, "PROC FREQ: PLOTS requires a graphics consumer", .{});
        return;
    };
    if (session.enabled == false or tab.negative or !(tab.total > 0)) return;
    var requested: std.ArrayList(Plot) = .empty;
    try requested.appendSlice(cx.arena, opt.plots);
    // Without ONLY every plot of a requested analysis is drawn (p.127; the
    // summary plots confirmed on SAS 9.4M9), and PLOTS=ALL adds the frequency,
    // cumulative frequency and mosaic plots. A summary plot whose analysis
    // was not requested is skipped where it is drawn.
    const defaults = [_]Kind{ .freqplot, .cumfreqplot, .mosaicplot, .deviationplot, .agreeplot, .riskdiffplot, .oddsratioplot, .relriskplot, .kappaplot, .wtkappaplot };
    for (defaults, 0..) |kind, index| {
        if (if (index < 3) !opt.all else opt.only and !opt.all) continue;
        if (!isSummary(kind) and !applicable(kind, req, n)) continue;
        for (requested.items) |p| {
            if (p.kind == kind) break;
        } else try requested.append(cx.arena, try plotRequest(cx.diags, opt.tokens, opt.globals, kind, null));
    }
    // SAS 9.4M9 draws the plots in this order whatever the order of the
    // requests (ODS TRACE: RiskDiffPlot, ORPlot, RelRiskPlot, KappaPlot).
    std.mem.sort(Plot, requested.items, {}, struct {
        fn position(kind: Kind) usize {
            return std.mem.indexOfScalar(Kind, &defaults, kind) orelse defaults.len;
        }
        fn before(_: void, l: Plot, r: Plot) bool {
            return position(l.kind) < position(r.kind);
        }
    }.before);
    // TABLES NOPRINT, which suppresses the frequency table, suppresses its
    // frequency, cumulative frequency and mosaic plots too (SAS 9.4M9).
    if (req.noprint) {
        var kept: usize = 0;
        for (requested.items) |p| {
            if (p.kind == .freqplot or p.kind == .cumfreqplot or p.kind == .mosaicplot) continue;
            requested.items[kept] = p;
            kept += 1;
        }
        requested.items.len = kept;
    }
    if (requested.items.len == 0) return;
    if (n >= 2 and (tab.dimensions[n - 1].levels.len == 0 or tab.dimensions[n - 2].levels.len == 0)) return;
    const a = cx.arena;
    const sink: Sink = .{ .session = session, .traces = traces, .request = table_number };
    const strata = if (n <= 2) @as([]const usize, &.{0}) else try freq.analysisStrata(a, tab);
    for (strata) |id| {
        if (n > 2 and tab.excluded(id * tab.dimensions[n - 1].levels.len * tab.dimensions[n - 2].levels.len)) {
            var skip = false;
            const key = id * tab.dimensions[n - 1].levels.len * tab.dimensions[n - 2].levels.len;
            for (0..n - 2) |j| if (!tab.include_missing and tab.level(key, j).missing) {
                skip = true;
                break;
            };
            if (skip) continue;
        }
        const sc = (try tab.matrix(a, id)) orelse continue;
        if (sc.matrix.rows == 0 or sc.matrix.cols == 0) continue;
        const g = try Grid.init(a, sc);
        if (!(g.total > 0)) continue;
        const sub = subheading(a, by, tab, id) catch return error.OutOfMemory;
        for (requested.items) |p| {
            if (!applicable(p.kind, req, n)) continue;
            const name: svg.graph_ods.Name = switch (p.kind) {
                .freqplot => .FreqPlot,
                .cumfreqplot => .CumFreqPlot,
                .mosaicplot => .MosaicPlot,
                .agreeplot => .AgreePlot,
                .deviationplot => .DeviationPlot,
                .relriskplot, .oddsratioplot, .riskdiffplot, .kappaplot, .wtkappaplot => unreachable,
            };
            // SAS 9.4M9 ODS TRACE: a stratum's graphs are Freq.Table1of2.<name>.
            const stratum = if (n > 2) stratumNumber(tab, req, id) else 0;
            const object = try svg.graph_ods.freq(a, name, by_number, table_number, stratum, .{ .one = n == 1, .dot = p.dot, .stacked = p.layout == .cluster or p.layout == .stacked, .percent = p.scale != .freq, .horizontal_groups = p.layout == .grouphorizontal });
            if (n == 1) {
                if (p.scale == .grouppercent) return cx.diags.fail(error.ParseError, 0, "PROC FREQ: GROUPPERCENT requires a two-way table", .{});
                const bytes = one(a, tab, req, p, sc, sub) catch |e| return if (e == error.ExecError) error.ExecError else error.OutOfMemory;
                try sink.put(a, @tagName(p.kind), bytes, object, 0, p.kind != .deviationplot);
                continue;
            }
            const row = tab.dimensions[n - 2];
            const col = tab.dimensions[n - 1];
            const kind = @tagName(p.kind);
            switch (p.kind) {
                .freqplot => {
                    const facets = if (p.layout == .groupvertical or p.layout == .grouphorizontal) (if (rowsOnAxis(p)) g.cols.len else g.rows.len) else 1;
                    // NPANELPOS=n: at most |n| sections per panel, balanced
                    // for n > 0; 4 by default, 0 for one panel (p.137).
                    const sizes = try panelSizes(a, facets, if (p.npanel_given) p.npanelpos else 4);
                    var first: usize = 0;
                    for (sizes, 1..) |size, panel| {
                        const bytes = twoFrequency(a, p, g, row, col, sub, first, size) catch return error.OutOfMemory;
                        first += size;
                        var panel_object = object;
                        if (sizes.len > 1) {
                            // SAS 9.4M9 ODS TRACE of a paneled frequency plot.
                            panel_object.name = .FreqPlotPanel;
                            panel_object.label = try std.fmt.allocPrint(a, "Panel {d}", .{panel});
                            panel_object.path = try std.fmt.allocPrint(a, "{s}.FreqPlotPanel", .{object.path});
                        }
                        try sink.put(a, kind, bytes, panel_object, stratum, true);
                    }
                },
                .mosaicplot => try sink.put(a, kind, mosaic(a, p, g, row, col, sub) catch return error.OutOfMemory, object, stratum, true),
                .agreeplot => if (g.rows.len == g.cols.len) {
                    var stats: ?AgreeStats = null;
                    if (p.stats) {
                        const alpha = req.statistics.alpha;
                        const simple = strat.kappa(a, sc.matrix, .simple, alpha, 0) catch |e| return if (e == error.OutOfMemory) error.OutOfMemory else error.ExecError;
                        var weighted: ?f64 = null;
                        if (g.rows.len > 2 and (tab.score_kind != .table or tm.validNumericScores(sc.col_levels))) {
                            // As the listing: no weighted kappa without valid weights.
                            const weight = req.stratified.agreement.weight;
                            const weights = strat.agreementWeights(a, sc.matrix, weight) catch |e| blk: {
                                if (e == error.OutOfMemory) return error.OutOfMemory;
                                break :blk strat.AgreementWeights{ .values = &.{}, .valid = false };
                            };
                            if (weights.valid) if (strat.kappa(a, sc.matrix, weight, alpha, 0) catch |e| return if (e == error.OutOfMemory) error.OutOfMemory else error.ExecError) |v| {
                                weighted = v.coefficient.value;
                            };
                        }
                        stats = .{ .bn = bangdiwala(g), .kappa = if (simple) |v| v.coefficient.value else null, .weighted = weighted, .n = g.total };
                    }
                    try sink.put(a, kind, agreement(a, p, g, row, col, sub, stats) catch return error.OutOfMemory, object, stratum, false);
                },
                else => {},
            }
        }
    }
    try ratioGraphs(cx, sink, tab, req, requested.items, strata, by, by_number, table_number);
}
