//! PROC UNIVARIATE PLOTS option (Statistical Procedures pp.303-305, 421-422).
//! With ODS Graphics the panel is one native SVG (horizontal histogram, box
//! plot, normal probability plot). Otherwise it is the legacy line printer
//! panel: stem-and-leaf plot or horizontal bar chart, box plot and normal
//! probability plot.
//!
//! The manual describes the line printer panel only in outline. Its layout
//! rules below were established on SAS 9.4M9 listings (FEAT-base-stat-graphics):
//! 2,079 integer samples (n = 2..1000, ranges 2..64), 72 scaled and shifted
//! samples, 64 skewed samples, 1,617 PLOTSIZE= runs (8..200) and PAGESIZE=
//! 15..45 all reproduce byte for byte. Each rule cites the evidence it rests on.
const std = @import("std");
const diag = @import("../diag.zig");
const proc = @import("../proc.zig");
const format = @import("../format.zig");
const f = @import("../functions.zig");
const Token = @import("../lexer.zig").Token;
const Column = @import("../dataset.zig").Column;
const svg = @import("graphics_svg.zig");
const ann = @import("univ_graph_annotations.zig");
const values = @import("univ_distribution_values.zig");
const A = std.mem.Allocator;
const W = std.Io.Writer;
const eq = std.ascii.eqlIgnoreCase;

pub const Request = struct {
    requested: bool = false,
    plotsize: ?usize = null,
    nobyplot: bool = false,
    title: ann.Title = .default,
    title2: ?[]const u8 = null,
    footnote: ?[]const u8 = null,
    footnote2: ?[]const u8 = null,
    side_title: ?[]const u8 = null,
    side_title2: ?[]const u8 = null,
    side_footnote: ?[]const u8 = null,
    side_footnote2: ?[]const u8 = null,
    /// One-based BY group of the block being listed; null without BY.
    by_number: ?usize = null,

    /// PLOTS | PLOT <(plot-options)>, PLOTSIZE=n and NOBYPLOT.
    pub fn parse(self: *Request, d: *diag.Diagnostics, t: []const Token, i: *usize) diag.Error!bool {
        const key = t[i.*].text;
        if (eq(key, "nobyplot")) {
            self.nobyplot = true;
            i.* += 1;
            return true;
        }
        if (eq(key, "plotsize")) {
            if (t[i.* + 1].tag != .eq or t[i.* + 2].tag != .number) return d.fail(error.ParseError, t[i.*].line, "PROC UNIVARIATE: PLOTSIZE= requires a number of rows", .{});
            self.plotsize = std.fmt.parseInt(usize, t[i.* + 2].text, 10) catch return d.fail(error.ParseError, t[i.*].line, "PROC UNIVARIATE: PLOTSIZE= requires a nonnegative integer", .{});
            i.* += 3;
            return true;
        }
        if (!eq(key, "plots") and !eq(key, "plot")) return false;
        self.requested = true;
        i.* += 1;
        if (t[i.*].tag != .lparen) return true;
        i.* += 1;
        while (t[i.*].tag != .rparen) {
            if (t[i.*].tag != .name) return d.fail(error.ParseError, t[i.*].line, "PROC UNIVARIATE: expected a PLOTS option", .{});
            const option = t[i.*].text;
            // SSPLOT(plot-options) titles the side-by-side box plots only;
            // the options outside it never reach that plot (SAS 9.4M9).
            if (eq(option, "ssplot")) {
                if (t[i.* + 1].tag != .lparen) return d.fail(error.ParseError, t[i.*].line, "PROC UNIVARIATE: SSPLOT requires options in parentheses", .{});
                i.* += 2;
                while (t[i.*].tag != .rparen) {
                    if (t[i.*].tag != .name or t[i.* + 1].tag != .eq) return d.fail(error.ParseError, t[i.*].line, "PROC UNIVARIATE: expected an SSPLOT option", .{});
                    const side = t[i.*].text;
                    const value = t[i.* + 2];
                    const slot: *?[]const u8 = if (eq(side, "odstitle")) &self.side_title else if (eq(side, "odstitle2")) &self.side_title2 else if (eq(side, "odsfootnote")) &self.side_footnote else if (eq(side, "odsfootnote2")) &self.side_footnote2 else return d.fail(error.ParseError, t[i.*].line, "PROC UNIVARIATE: unknown SSPLOT option {s}", .{side});
                    // TITLE, NONE, DEFAULT and the FOOTNOTE keywords name
                    // global statements or defaults not carried here.
                    if (value.tag != .string) return proc.failGap(d, value.line, "PROC UNIVARIATE: SSPLOT {s}={s} is not supported; specify a quoted string", .{ side, value.text });
                    slot.* = value.text;
                    i.* += 3;
                }
                i.* += 1;
                continue;
            }
            if (t[i.* + 1].tag != .eq) return d.fail(error.ParseError, t[i.*].line, "PROC UNIVARIATE: PLOTS option {s} requires a value", .{option});
            const value = t[i.* + 2];
            if (eq(option, "odstitle")) {
                self.title = try ann.Title.parse(d, value);
            } else if (eq(option, "odstitle2") or eq(option, "odsfootnote") or eq(option, "odsfootnote2")) {
                // TITLE2/FOOTNOTE/FOOTNOTE1/FOOTNOTE2 name global statements
                // this procedure context does not carry.
                if (value.tag != .string) return proc.failGap(d, value.line, "PROC UNIVARIATE: {s}={s} is not supported; specify a quoted string", .{ option, value.text });
                if (eq(option, "odstitle2")) self.title2 = value.text else if (eq(option, "odsfootnote")) self.footnote = value.text else self.footnote2 = value.text;
            } else return d.fail(error.ParseError, t[i.*].line, "PROC UNIVARIATE: unknown PLOTS option {s}", .{option});
            i.* += 3;
        }
        i.* += 1;
        return true;
    }
};

/// One analysis cell: nonmissing values in ascending order (FREQ expanded)
/// with the statistics the listing already reports for it.
pub const Sample = struct {
    sorted: []const f64,
    mean: f64,
    std_dev: f64,
    q1: f64,
    median: f64,
    q3: f64,
    /// WEIGHT statement: the weight of each sorted value (zero for a
    /// nonpositive one). The statistics above are then the weighted ones.
    weights: ?[]const f64 = null,
    /// Slope of the weighted probability plot's reference line (p.422):
    /// the standard deviation for VARDEF=WDF and WEIGHT, the standard
    /// deviation over the root of the average weight for DF and N.
    slope: ?f64 = null,

    fn drawable(self: Sample) bool {
        return self.sorted.len >= 2 and self.sorted[0] < self.sorted[self.sorted.len - 1];
    }
};

/// Round to the nearest integer, exact halves to the even one ("a variable
/// value of 3.15 has a stem value of 3 and a leaf value of 2", p.422).
fn roundHalfEven(x: f64) f64 {
    const lo = @floor(x);
    const frac = x - lo;
    if (@abs(frac - 0.5) < 1e-9) return if (@mod(lo, 2) == 0) lo else lo + 1;
    return if (frac > 0.5) lo + 1 else lo;
}

fn normalQuantile(p: f64) f64 {
    return f.distQuantile(.normal, p, &.{}).?;
}

fn best(a: A, x: f64, comptime spec: []const u8) ![]const u8 {
    return std.mem.trim(u8, try format.apply(a, .{ .num = x }, spec), " ");
}

/// Row scale of the line printer panel. Rows are `step` wide; a stem-and-leaf
/// row holds the leaf integers L (value / leaf_unit, rounded half-even) whose
/// magnitude falls in one `step_leaves` block, negative values mirrored below
/// a separate "-0" row.
const Scale = struct {
    step: f64,
    leaf_unit: f64,
    step_leaves: f64,
    /// Power of ten of the stem unit ("Multiply Stem.Leaf by 10**e").
    exponent: i32,

    /// The smallest step in 1, 2, 5 x 10**j whose range/step does not exceed
    /// rows - 1. A step of 5 x 10**j splits each stem of 10**(j+1) into two
    /// rows; a step of 2 x 10**j joins two stems of 10**j into one row.
    fn choose(range: f64, max_rows: usize) Scale {
        const limit = @as(f64, @floatFromInt(max_rows - 1)) + 1e-9;
        var j: i32 = @as(i32, @intFromFloat(@floor(@log10(range)))) - 3;
        while (true) : (j += 1) {
            const decade = std.math.pow(f64, 10, @floatFromInt(j));
            for ([_]f64{ 1, 2, 5 }) |m| {
                if (range / (m * decade) > limit) continue;
                if (m == 5) return .{ .step = m * decade, .leaf_unit = decade, .step_leaves = 5, .exponent = j + 1 };
                return .{ .step = m * decade, .leaf_unit = decade / 10, .step_leaves = if (m == 2) 20 else 10, .exponent = j };
            }
        }
    }

    fn leaf(self: Scale, v: f64) f64 {
        return roundHalfEven(@abs(v) / self.leaf_unit);
    }

    /// Row of the rounded leaf value: stems, box plot and bar chart-free panels.
    fn leafRow(self: Scale, v: f64) i64 {
        const block: i64 = @intFromFloat(@floor(self.leaf(v) / self.step_leaves));
        return if (v < 0) -1 - block else block;
    }

    /// Row of the unrounded value: [k step, (k + 1) step).
    fn rawRow(self: Scale, v: f64) i64 {
        var t = v / self.leaf_unit;
        if (@abs(t - @round(t)) < 1e-9 * @max(1, @abs(t))) t = @round(t);
        return @intFromFloat(@floor(t / self.step_leaves));
    }
};

const Glyph = [7]u8;

/// Rows between labelled axis ticks for `intervals` row intervals, or null
/// for an unlabelled axis. SAS labels every (intervals / m)-th row for the
/// first m in 10, 2, 5, 9, 3, 7, 1 that divides the intervals and leaves at
/// least two rows per tick (every interval count 1..28 and 60 larger ones up
/// to 195 observed; a two-row plot carries no label).
fn tickSpacing(intervals: usize) ?usize {
    for ([_]usize{ 10, 2, 5, 9, 3, 7, 1 }) |m| {
        if (intervals % m == 0 and intervals / m >= 2) return intervals / m;
    }
    return null;
}

fn pad(a: A, out: *std.ArrayList(u8), text: []const u8, width: usize, right: bool) !void {
    if (right) try out.appendNTimes(a, ' ', width -| text.len);
    try out.appendSlice(a, text);
    if (!right) try out.appendNTimes(a, ' ', width -| text.len);
}

fn ruler(a: A, out: *std.ArrayList(u8), width: usize) !void {
    for (0..width) |i| try out.append(a, if (i % 5 == 4) '+' else '-');
}

/// Largest row count the plots may use. PLOTSIZE=n (at least 8) leaves three
/// lines for the heading and axis; the default is half the sample size, kept
/// between 10 and 27. A page with fewer free lines (`pageRows`) lowers it.
fn rowLimit(n: usize, plotsize: ?usize, page_rows: ?usize) usize {
    const rows: usize = if (plotsize) |size| @max(size, 8) - 3 else std.math.clamp(n / 2, 10, 27);
    return if (page_rows) |free| @min(rows, free) else rows;
}

/// Lines of a page left for the plot rows, null when fewer than seven: SAS
/// then drops the titles with a WARNING. `titles` and `footnotes` are the
/// highest TITLEn and FOOTNOTEn in effect (unset lower ones print blank).
/// A page holds, besides the rows: five lines of its own, the titles and a
/// blank line, two BY lines (whatever the number of BY variables), and a
/// blank line and the footnotes. SAS 9.4M9, PAGESIZE 15..46 with 0-3 titles,
/// 0-9 footnotes, 0-2 BY variables, alone and combined.
fn pageRows(pagesize: usize, titles: usize, footnotes: usize, by: bool) ?usize {
    const used = 5 + (if (titles > 0) titles + 1 else 0) + (if (by) @as(usize, 2) else 0) + (if (footnotes > 0) footnotes + 1 else 0);
    const page = @max(pagesize, 15);
    return if (page < used + 7) null else page - used;
}

pub const Unsupported = enum { tiny_scale, magnitude, zero_weight };

/// Weighted count one star of the weighted bar chart stands for: the smallest
/// unit that draws the largest row in 45 stars. Units are 1, 2, 5 x 10**j up
/// to 1, every integer up to 10, then 1, 2, 5 x 10**j again, where a row of
/// exactly 45 stars is refused for 2 x 10**j (SAS 9.4M9, 105 largest rows
/// from 9E-7 to 9E13: 900 and 9000 take 50 and 500, 2250 takes 50).
fn starUnit(most: f64) f64 {
    const tolerance = 1e-12;
    var j: i32 = @as(i32, @intFromFloat(@floor(@log10(most / 45)))) - 1;
    while (true) : (j += 1) {
        const decade = std.math.pow(f64, 10, @floatFromInt(@abs(j)));
        for ([_]f64{ 1, 2, 5 }) |m| {
            if (j == 0 and m > 1) break;
            // m / 10**-j is the correctly rounded decimal fraction.
            const unit = if (j >= 0) m * decade else m / decade;
            if (if (m == 2 and j >= 1) most / unit < 45 * (1 - tolerance) else most / unit <= 45 * (1 + tolerance)) return unit;
        }
        if (j == 0) for (2..11) |k| {
            const unit: f64 = @floatFromInt(k);
            if (most / unit <= 45 * (1 + tolerance)) return unit;
        };
    }
}

pub const Panel = union(enum) {
    /// A single value or a constant sample: SAS creates no Plots table.
    none,
    text: struct { bytes: []const u8, rows: usize },
    unsupported: Unsupported,
};

/// The legacy line printer panel, each line ending in a newline.
pub fn linePrinter(a: A, sample: Sample, linesize: usize, page_rows: ?usize, plotsize: ?usize) !Panel {
    if (!sample.drawable()) return .none;
    const x = sample.sorted;
    const n = x.len;
    const scale = Scale.choose(x[n - 1] - x[0], rowLimit(n, plotsize, page_rows));
    // SAS 9.4M9 collapses the probability plot of a 1E-15-scale sample into
    // one row; the scale at which that starts is not established.
    if (scale.step < 1e-8) return .{ .unsupported = .tiny_scale };
    // Row boundaries then depend on the ninth significant digit, where SAS
    // 9.4M9 placed points of a negative 1.2E7-scale sample by rounding error.
    if (@max(@abs(x[0]), @abs(x[n - 1])) / scale.leaf_unit > 1e8) return .{ .unsupported = .magnitude };

    // A row with more than 48 leaves turns the stem-and-leaf plot into a
    // horizontal bar chart, which counts unrounded values. A weighted panel
    // always has the bar chart.
    const weights = sample.weights;
    var top = scale.leafRow(x[n - 1]);
    var bottom = @min(scale.leafRow(x[0]), scale.rawRow(x[0]));
    var bars = weights != null;
    {
        var run: usize = 0;
        var previous: ?i64 = null;
        for (x) |v| {
            const row = scale.leafRow(v);
            run = if (previous != null and previous.? == row) run + 1 else 1;
            previous = row;
            if (run > 48) bars = true;
        }
    }
    if (bars) {
        top = scale.rawRow(x[n - 1]);
        bottom = scale.rawRow(x[0]);
    }
    const count: usize = @intCast(top - bottom + 1);
    const Row = struct { leaves: std.ArrayList(u8) = .empty, n: usize = 0, weight: f64 = 0, box: Glyph = "       ".*, grid: [51]u8 = @splat(' ') };
    const rows = try a.alloc(Row, count);
    for (rows) |*row| row.* = .{};
    const at = struct {
        fn index(first: i64, row: i64) usize {
            return @intCast(first - row);
        }
    }.index;
    const boxRow = struct {
        fn of(s: Scale, as_bars: bool, v: f64) i64 {
            return if (as_bars) s.rawRow(v) else s.leafRow(v);
        }
    }.of;
    for (x, 0..) |v, k| {
        const row = &rows[at(top, boxRow(scale, bars, v))];
        row.n += 1;
        if (weights) |w| row.weight += w[k];
        if (!bars) try row.leaves.append(a, '0' + @as(u8, @intFromFloat(@mod(scale.leaf(v), 10))));
    }

    // Box plot. Fences lie 1.5 interquartile ranges beyond the box and are
    // inclusive; beyond them '0' marks a value within 3 ranges and '*' one
    // farther out; a row holding both kinds shows '0'.
    const iqr = sample.q3 - sample.q1;
    const slack = 1e-12 * @max(1, @max(@abs(sample.q1), @abs(sample.q3)));
    const low_fence = sample.q1 - 1.5 * iqr - slack;
    const high_fence = sample.q3 + 1.5 * iqr + slack;
    var low = x[0];
    var high = x[n - 1];
    for (x) |v| if (v >= low_fence) {
        low = v;
        break;
    };
    for (0..n) |k| if (x[n - 1 - k] <= high_fence) {
        high = x[n - 1 - k];
        break;
    };
    const q1_row = boxRow(scale, bars, sample.q1);
    const q3_row = boxRow(scale, bars, sample.q3);
    const median_row = boxRow(scale, bars, sample.median);
    const whisker_top = @max(boxRow(scale, bars, high), q3_row);
    var row = @max(boxRow(scale, bars, low), bottom);
    while (row <= @min(whisker_top, top)) : (row += 1) rows[at(top, row)].box[3] = '|';
    row = @max(q1_row, bottom);
    while (row <= @min(q3_row, top)) : (row += 1) rows[at(top, row)].box = "|     |".*;
    // The upper edge overprints a median in its row; the median overprints
    // the lower edge.
    for ([_]struct { i64, []const u8 }{ .{ q1_row, "+-----+" }, .{ median_row, "*-----*" }, .{ q3_row, "+-----+" } }) |edge| {
        if (edge[0] >= bottom and edge[0] <= top) rows[at(top, edge[0])].box = edge[1][0..7].*;
    }
    // A mean above the upper whisker is printed in the bottom row (SAS 9.4M9;
    // a mean below the lower whisker keeps its own row).
    var mean_row = boxRow(scale, bars, sample.mean);
    if (mean_row > whisker_top) mean_row = bottom;
    if (mean_row >= bottom and mean_row <= top) rows[at(top, mean_row)].box[3] = '+';
    {
        var marked: ?i64 = null;
        var mild = false;
        for (x) |v| {
            if (v >= low_fence and v <= high_fence) continue;
            const r = boxRow(scale, bars, v);
            if (marked == null or marked.? != r) mild = false;
            marked = r;
            if (!(v < sample.q1 - 3 * iqr - slack or v > sample.q3 + 3 * iqr + slack)) mild = true;
            rows[at(top, r)].box = if (mild) "   0   ".* else "   *   ".*;
        }
    }

    // Normal probability plot: 51 columns span -2.5..2.5 normal quantiles.
    // '+' traces mean + std z; '*' marks each ordered value at the quantile
    // of (i - 3/8) / (n + 1/4), in the row of its unrounded value.
    // A weighted plot (p.421) draws one point per distinct value, at the
    // quantile of (1 - 3/(8i)) W(i) / ((1 + 1/(4n)) W) for its last rank i
    // and the weight W(i) summed through it (SAS 9.4M9 ODS OUTPUT Plots=).
    for (0..51) |c| {
        const y = sample.mean + (sample.slope orelse sample.std_dev) * (@as(f64, @floatFromInt(c)) / 10 - 2.5);
        const r = scale.rawRow(y);
        if (r >= bottom and r <= top) rows[at(top, r)].grid[c] = '+';
    }
    var total_weight: f64 = 0;
    if (weights) |w| for (w) |v| {
        total_weight += v;
    };
    var through: f64 = 0;
    for (x, 1..) |v, rank| {
        var p = (@as(f64, @floatFromInt(rank)) - 0.375) / (@as(f64, @floatFromInt(n)) + 0.25);
        if (weights) |w| {
            through += w[rank - 1];
            if (rank < n and x[rank] == v) continue;
            p = (1 - 0.375 / @as(f64, @floatFromInt(rank))) * through / ((1 + 0.25 / @as(f64, @floatFromInt(n))) * total_weight);
            // No quantile exists for a smallest value of weight zero, or
            // when no weight is positive.
            if (!(p > 0)) return .{ .unsupported = .zero_weight };
        }
        const z = normalQuantile(p);
        const c: usize = @intFromFloat(std.math.clamp(roundHalfEven(10 * (z + 2.5)), 0, 50));
        rows[at(top, std.math.clamp(scale.rawRow(v), bottom, top))].grid[c] = '*';
    }

    // Left block: one heading line, the rows, the ruler and a footnote line.
    var left: std.ArrayList([]const u8) = .empty;
    const spacing = tickSpacing(count - 1);
    var width: usize = 20;
    var per_star: usize = 1;
    // Weighted bar chart: a star stands for `unit`; a row has the stars that
    // cover its weighted count, at most 45; the count is written BEST8. in
    // eight columns. The box plot stands two columns right of the wider of
    // the rows and the line that explains the star.
    var unit: f64 = 1;
    var note: []const u8 = "";
    var box_column: usize = 0;
    if (weights != null) {
        var most: f64 = 0;
        for (rows) |r| most = @max(most, r.weight);
        unit = starUnit(most);
        width = @max(width, @min(45, @as(usize, @intFromFloat(@ceil(most / unit)))));
        note = try std.fmt.allocPrint(a, "        * may represent up to a weighted count of {s}", .{try best(a, unit, "BEST8.")});
        box_column = @max(16 + width, note.len) + 2;
    } else if (bars) {
        var most: usize = 0;
        for (rows) |r| most = @max(most, r.n);
        per_star = (most + 47) / 48;
        width = @max(width, (most + per_star - 1) / per_star);
    } else for (rows) |r| {
        width = @max(width, r.leaves.items.len);
    }
    {
        var line: std.ArrayList(u8) = .empty;
        if (weights != null) {
            try line.appendNTimes(a, ' ', 7 + (width - 18) / 2);
            try line.appendSlice(a, "Weighted Histogram");
            try line.appendNTimes(a, ' ', 15 + width - line.items.len);
            try line.append(a, '#');
            try line.appendNTimes(a, ' ', box_column - line.items.len);
            try line.appendSlice(a, "Boxplot");
        } else {
            if (bars) {
                try line.appendNTimes(a, ' ', 7 + (width - 9) / 2);
                try line.appendSlice(a, "Histogram");
            } else try line.appendSlice(a, "   Stem Leaf");
            try line.appendNTimes(a, ' ', 13 + width - line.items.len);
            try line.appendSlice(a, "#  Boxplot");
        }
        try left.append(a, line.items);
    }
    for (rows, 0..) |r, k| {
        var line: std.ArrayList(u8) = .empty;
        const this: i64 = top - @as(i64, @intCast(k));
        if (bars) {
            if (spacing != null and k % spacing.? == 0) {
                try pad(a, &line, try best(a, (@as(f64, @floatFromInt(this)) + 0.5) * scale.step, "BEST8."), 7, true);
                try line.append(a, '+');
            } else try line.appendSlice(a, "       .");
            const before = line.items.len;
            try line.appendNTimes(a, '*', if (weights != null) @min(45, @as(usize, @intFromFloat(@ceil(r.weight / unit)))) else (r.n + per_star - 1) / per_star);
            try line.appendNTimes(a, ' ', width - (line.items.len - before));
        } else {
            const magnitude: f64 = @floatFromInt(if (this < 0) -this - 1 else this);
            const stem = @floor(magnitude * scale.step_leaves / 10);
            // Stems wider than the seven-column field print in BEST7.
            var text = try std.fmt.allocPrint(a, "{s}{d}", .{ if (this < 0) "-" else "", @as(i64, @intFromFloat(stem)) });
            if (text.len > 7) text = @constCast(try best(a, if (this < 0) -stem else stem, "BEST7."));
            try pad(a, &line, text, 7, true);
            try line.append(a, ' ');
            try pad(a, &line, r.leaves.items, width, false);
        }
        if (weights != null) {
            // A row without positive weight shows no count.
            try pad(a, &line, if (r.weight > 0) try best(a, r.weight, "BEST8.") else "", 8, true);
            try line.appendNTimes(a, ' ', box_column - line.items.len);
        } else {
            try pad(a, &line, if (r.n == 0) "" else try std.fmt.allocPrint(a, "{d}", .{r.n}), 6, true);
            try line.appendSlice(a, "  ");
        }
        try line.appendSlice(a, &r.box);
        try left.append(a, line.items);
    }
    {
        var line: std.ArrayList(u8) = .empty;
        try line.appendNTimes(a, ' ', 8);
        try ruler(a, &line, width);
        try left.append(a, line.items);
    }
    try left.append(a, if (weights != null)
        note
    else if (bars)
        try std.fmt.allocPrint(a, "        * may represent up to {d} counts", .{per_star})
    else if (scale.exponent != 0)
        try std.fmt.allocPrint(a, "    Multiply Stem.Leaf by 10**{s}{d}", .{ if (scale.exponent > 0) "+" else "", scale.exponent })
    else
        "");

    var right: std.ArrayList([]const u8) = .empty;
    try right.append(a, if (weights != null) (" " ** 18) ++ "Weighted Normal Probability Plot" else (" " ** 23) ++ "Normal Probability Plot");
    for (rows, 0..) |*r, k| {
        var line: std.ArrayList(u8) = .empty;
        const this: i64 = top - @as(i64, @intCast(k));
        if (spacing != null and k % spacing.? == 0) {
            try pad(a, &line, try best(a, (@as(f64, @floatFromInt(this)) + 0.5) * scale.step, "BEST8."), 8, true);
            try line.append(a, '+');
        } else try line.appendSlice(a, "        |");
        try line.appendSlice(a, &r.grid);
        try right.append(a, line.items);
    }
    try right.append(a, (" " ** 9) ++ ("+----" ** 10) ++ "+");
    try right.append(a, (" " ** 13) ++ "-2        -1         0        +1        +2");

    // The plots sit side by side when LINESIZE holds both (84 columns plus
    // the leaf field; a weighted probability plot starts in the second
    // column after the box plot), else the probability plot follows the
    // footnote line and one blank line.
    var out: std.ArrayList(u8) = .empty;
    const right_column = if (weights != null) box_column + 8 else 24 + width;
    const beside = linesize >= right_column + 60;
    for (left.items, 0..) |line, k| {
        var joined: std.ArrayList(u8) = .empty;
        try joined.appendSlice(a, line);
        if (beside) {
            try joined.appendNTimes(a, ' ', right_column -| line.len);
            try joined.appendSlice(a, right.items[k]);
        }
        try out.appendSlice(a, std.mem.trimEnd(u8, joined.items, " "));
        try out.append(a, '\n');
    }
    if (!beside) {
        try out.append(a, '\n');
        for (right.items) |line| {
            try out.appendSlice(a, std.mem.trimEnd(u8, line, " "));
            try out.append(a, '\n');
        }
    }
    return .{ .text = .{ .bytes = out.items, .rows = count } };
}

// ---- ODS Graphics panel ----

const Frame = struct {
    x0: f64,
    x1: f64,
    y0: f64,
    y1: f64,
    lo: f64,
    hi: f64,
    /// Position of a data value on the vertical axis.
    fn py(self: Frame, v: f64) f64 {
        return self.y1 - (self.y1 - self.y0) * (v - self.lo) / (self.hi - self.lo);
    }
};

fn niceStep(span: f64, target: f64) f64 {
    const raw = span / target;
    const decade = std.math.pow(f64, 10, @floor(@log10(raw)));
    for ([_]f64{ 1, 2, 5, 10 }) |m| if (m * decade >= raw) return m * decade;
    return 10 * decade;
}

fn valueTicks(a: A, w: *W, frame: Frame) !void {
    const step = niceStep(frame.hi - frame.lo, 6);
    var v = @ceil(frame.lo / step) * step;
    while (v <= frame.hi + 1e-9 * step) : (v += step) {
        const y = frame.py(v);
        try w.print("<path d=\"M{d:.2} {d:.2}h-5\"/><text x=\"{d:.2}\" y=\"{d:.2}\" text-anchor=\"end\">{s}</text>", .{ frame.x0, y, frame.x0 - 9, y + 4, try svg.label(a, if (@abs(v) < 1e-9 * step) 0 else v) });
    }
}

pub const Boxplot = struct {
    q1: f64,
    median: f64,
    q3: f64,
    mean: f64,
    low: f64,
    high: f64,
    outliers: []const f64,

    pub fn of(a: A, sample: Sample) !Boxplot {
        const x = sample.sorted;
        const iqr = sample.q3 - sample.q1;
        const slack = 1e-12 * @max(1, @max(@abs(sample.q1), @abs(sample.q3)));
        var result: Boxplot = .{ .q1 = sample.q1, .median = sample.median, .q3 = sample.q3, .mean = sample.mean, .low = x[0], .high = x[x.len - 1], .outliers = &.{} };
        var outliers: std.ArrayList(f64) = .empty;
        var seen_low = false;
        for (x) |v| {
            if (v < sample.q1 - 1.5 * iqr - slack or v > sample.q3 + 1.5 * iqr + slack) {
                try outliers.append(a, v);
                continue;
            }
            if (!seen_low) result.low = v;
            seen_low = true;
            result.high = v;
        }
        result.outliers = outliers.items;
        return result;
    }

    fn draw(self: Boxplot, w: *W, frame: Frame, centre: f64, half: f64) !void {
        try w.print("<g class=\"boxplot\" data-min=\"{d}\" data-q1=\"{d}\" data-median=\"{d}\" data-mean=\"{d}\" data-q3=\"{d}\" data-max=\"{d}\">", .{ self.low, self.q1, self.median, self.mean, self.q3, self.high });
        try w.print("<path class=\"whisker\" d=\"M{d:.2} {d:.2}V{d:.2}M{d:.2} {d:.2}V{d:.2}M{d:.2} {d:.2}h{d:.2}M{d:.2} {d:.2}h{d:.2}\"/>", .{ centre, frame.py(self.high), frame.py(self.q3), centre, frame.py(self.q1), frame.py(self.low), centre - half / 2, frame.py(self.high), half, centre - half / 2, frame.py(self.low), half });
        try w.print("<rect class=\"box\" x=\"{d:.2}\" y=\"{d:.2}\" width=\"{d:.2}\" height=\"{d:.2}\"/>", .{ centre - half, frame.py(self.q3), 2 * half, frame.py(self.q1) - frame.py(self.q3) });
        try w.print("<path class=\"median\" d=\"M{d:.2} {d:.2}h{d:.2}\"/>", .{ centre - half, frame.py(self.median), 2 * half });
        const my = frame.py(self.mean);
        try w.print("<path class=\"mean\" d=\"M{d:.2} {d:.2}l5 5l-5 5l-5 -5z\"/>", .{ centre, my - 5 });
        for (self.outliers) |v| try w.print("<circle class=\"outlier\" data-value=\"{d}\" cx=\"{d:.2}\" cy=\"{d:.2}\" r=\"2.5\"/>", .{ v, centre, frame.py(v) });
        try w.writeAll("</g>");
    }
};

const style = "<style>text{font:12px system-ui,sans-serif;fill:#1d2935}.heading{font-size:18px;font-weight:600}.axes path,.frame{stroke:#75808a;fill:none}.bar{fill:#dce9f5;stroke:#6d8298}.box{fill:#dce9f5;stroke:#355d88}.whisker,.median{stroke:#355d88;fill:none}.mean{fill:none;stroke:#355d88}.outlier,.point{fill:none;stroke:#355d88}.reference{stroke:#6d8298;stroke-width:1.8;fill:none}</style>";

fn heading(w: *W, kind: []const u8, title: []const u8, width: f64, height: f64, request: Request) !void {
    try w.print("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"{d}\" height=\"{d}\" viewBox=\"0 0 {d} {d}\" role=\"img\" data-kind=\"{s}\"><title>", .{ width, height, width, height, kind });
    try svg.escaped(w, title);
    try w.writeAll("</title>" ++ style);
    try w.print("<rect width=\"100%\" height=\"{d}\" fill=\"white\"/><text class=\"heading\" x=\"{d}\" y=\"25\" text-anchor=\"middle\">", .{ height, width / 2 });
    try svg.escaped(w, title);
    try w.writeAll("</text>");
    const notes = [_]struct { ?[]const u8, []const u8, f64 }{ .{ request.title2, "title2", 43 }, .{ request.footnote, "footnote", height - 20 }, .{ request.footnote2, "footnote2", height - 6 } };
    for (notes) |note| if (note[0]) |text| {
        try w.print("<text class=\"{s}\" x=\"{d}\" y=\"{d}\" text-anchor=\"{s}\">", .{ note[1], if (note[2] < 50) width / 2 else 12, note[2], if (note[2] < 50) "middle" else "start" });
        try svg.escaped(w, text);
        try w.writeAll("</text>");
    };
}

/// "Distribution and Probability Plot" (Output 4.5.1, p.478): the HISTOGRAM
/// statement's default bins drawn horizontally, a box plot on the same value
/// axis, and the ordered values against normal quantiles with the
/// mean + std z reference line.
pub fn panel(a: A, d: *diag.Diagnostics, column: Column, sample: Sample, request: Request, global_title: ?[]const u8) diag.Error![]const u8 {
    const binning = @import("univ_histogram_bins.zig");
    const histogram = @import("univ_histogram_output.zig");
    const x = sample.sorted;
    const plan = try binning.determine(a, d, &.{.{ .sorted = x }}, .{});
    const bins = try histogram.bins(a, d, x, plan.endpoints, .{ .bin_width = plan.width, .clipped = plan.clipped }, null);
    // Bar lengths: the observations of each bin, or their summed weights
    // (SAS 9.4M9 ODS OUTPUT Plots= column BinCount).
    const counts = try a.alloc(f64, bins.len);
    var taken: usize = 0;
    for (bins, counts) |bin, *count| {
        count.* = @floatFromInt(bin.count);
        if (sample.weights) |w| {
            if (taken + bin.count > w.len) return proc.failGap(d, 0, "PROC UNIVARIATE: the weighted histogram of {s} could not be binned", .{column.name});
            count.* = 0;
            for (w[taken .. taken + bin.count]) |weight| count.* += weight;
        }
        taken += bin.count;
    }
    if (sample.weights != null and taken != x.len) return proc.failGap(d, 0, "PROC UNIVARIATE: the weighted histogram of {s} could not be binned", .{column.name});
    const box = try Boxplot.of(a, sample);
    var out: W.Allocating = .init(a);
    // Points of the probability plot: every value at the quantile of its
    // rank, or (WEIGHT, p.421) every distinct value at the quantile of
    // (1 - 3/(8i)) W(i) / ((1 + 1/(4n)) W), i its last rank and W(i) the
    // weight summed through it (SAS 9.4M9 ODS OUTPUT Plots= column Quantile).
    var points: std.ArrayList([2]f64) = .empty;
    const n: f64 = @floatFromInt(x.len);
    var total: f64 = 0;
    if (sample.weights) |w| for (w) |weight| {
        total += weight;
    };
    var through: f64 = 0;
    for (x, 1..) |v, index| {
        const rank: f64 = @floatFromInt(index);
        var p = (rank - 0.375) / (n + 0.25);
        if (sample.weights) |w| {
            through += w[index - 1];
            if (index < x.len and x[index] == v) continue;
            p = (1 - 0.375 / rank) * through / ((1 + 0.25 / n) * total);
            if (!(p > 0)) return proc.failGap(d, 0, "PROC UNIVARIATE: the weighted probability plot of {s} is not supported when the smallest value has no positive weight", .{column.name});
        }
        try points.append(a, .{ normalQuantile(p), v });
    }
    draw(a, &out.writer, column, sample, request, global_title, bins, counts, points.items, box) catch return error.OutOfMemory;
    return out.written();
}

fn draw(a: A, w: *W, column: Column, sample: Sample, request: Request, global_title: ?[]const u8, bins: []const values.Bin, counts: []const f64, points: []const [2]f64, box: Boxplot) !void {
    const x = sample.sorted;
    const n = x.len;
    // Default titles of SAS template base.univariate.Graphics.Plots.
    const title = try request.title.value(a, global_title, if (sample.weights != null) "Weighted Distribution and Probability Plot" else "Distribution and Probability Plot", column);
    const axis_label = column.label orelse column.name;
    try heading(w, "summary", title, 700, 640, request);

    var range: svg.Range = .{};
    for (bins) |bin| {
        range.add(bin.lower);
        range.add(bin.upper);
    }
    range.add(x[0]);
    range.add(x[n - 1]);
    const padded = range.padded();
    var most: f64 = if (sample.weights != null) 0 else 1;
    for (counts) |count| most = @max(most, count);
    const count_step = if (sample.weights != null) niceStep(most, 5) else @max(1, niceStep(most, 5));
    const count_hi = @ceil(most / count_step) * count_step;

    // Horizontal histogram.
    const hist: Frame = .{ .x0 = 88, .x1 = 520, .y0 = 60, .y1 = 300, .lo = padded.lo, .hi = padded.hi };
    try w.writeAll("<g class=\"panel\" data-panel=\"histogram\">");
    try w.print("<rect class=\"frame\" x=\"{d}\" y=\"{d}\" width=\"{d}\" height=\"{d}\"/><g class=\"axes\">", .{ hist.x0, hist.y0, hist.x1 - hist.x0, hist.y1 - hist.y0 });
    try valueTicks(a, w, hist);
    var c: f64 = 0;
    while (c <= count_hi) : (c += count_step) {
        const px = hist.x0 + (hist.x1 - hist.x0) * c / (count_hi * 1.02);
        try w.print("<path d=\"M{d:.2} {d:.2}v5\"/><text x=\"{d:.2}\" y=\"{d:.2}\" text-anchor=\"middle\">{s}</text>", .{ px, hist.y1, px, hist.y1 + 19, try svg.label(a, c) });
    }
    try w.writeAll("</g>");
    for (bins, counts) |bin, count| {
        const length = (hist.x1 - hist.x0) * count / (count_hi * 1.02);
        try w.print("<rect class=\"bar\" data-midpoint=\"{d}\" data-count=\"{d}\" x=\"{d:.2}\" y=\"{d:.2}\" width=\"{d:.2}\" height=\"{d:.2}\"/>", .{ bin.midpoint, count, hist.x0, hist.py(bin.upper), length, hist.py(bin.lower) - hist.py(bin.upper) });
    }
    try w.print("<text class=\"axis-x\" text-anchor=\"middle\" x=\"{d}\" y=\"{d}\">Count</text><text class=\"axis-y\" text-anchor=\"middle\" transform=\"translate(22 {d}) rotate(-90)\">", .{ (hist.x0 + hist.x1) / 2, hist.y1 + 38, (hist.y0 + hist.y1) / 2 });
    try svg.escaped(w, axis_label);
    try w.writeAll("</text></g>");

    // Box plot on the histogram's value axis.
    try w.print("<g class=\"panel\" data-panel=\"boxplot\"><rect class=\"frame\" x=\"530\" y=\"{d}\" width=\"130\" height=\"{d}\"/>", .{ hist.y0, hist.y1 - hist.y0 });
    try box.draw(w, hist, 595, 16);
    try w.writeAll("</g>");

    // Normal probability plot.
    var prob_range: svg.Range = .{};
    prob_range.add(x[0]);
    prob_range.add(x[n - 1]);
    const prob_padded = prob_range.padded();
    const prob: Frame = .{ .x0 = 88, .x1 = 660, .y0 = 360, .y1 = 570, .lo = prob_padded.lo, .hi = prob_padded.hi };
    var widest: f64 = 0;
    for (points) |point| widest = @max(widest, @abs(point[0]));
    const reach = @max(2.2, @ceil(widest * 1.1 * 5) / 5);
    const slope = sample.slope orelse sample.std_dev;
    const qx = struct {
        fn at(frame: Frame, limit: f64, z: f64) f64 {
            return frame.x0 + (frame.x1 - frame.x0) * (z + limit) / (2 * limit);
        }
    }.at;
    try w.writeAll("<g class=\"panel\" data-panel=\"probplot\">");
    try w.print("<rect class=\"frame\" x=\"{d}\" y=\"{d}\" width=\"{d}\" height=\"{d}\"/><g class=\"axes\">", .{ prob.x0, prob.y0, prob.x1 - prob.x0, prob.y1 - prob.y0 });
    try valueTicks(a, w, prob);
    var z: f64 = -@floor(reach);
    while (z <= @floor(reach)) : (z += 1) {
        try w.print("<path d=\"M{d:.2} {d:.2}v5\"/><text x=\"{d:.2}\" y=\"{d:.2}\" text-anchor=\"middle\">{s}</text>", .{ qx(prob, reach, z), prob.y1, qx(prob, reach, z), prob.y1 + 19, try svg.label(a, z) });
    }
    try w.print("</g><clipPath id=\"probability\"><rect x=\"{d}\" y=\"{d}\" width=\"{d}\" height=\"{d}\"/></clipPath>", .{ prob.x0, prob.y0, prob.x1 - prob.x0, prob.y1 - prob.y0 });
    try w.print("<path class=\"reference\" clip-path=\"url(#probability)\" data-intercept=\"{d}\" data-slope=\"{d}\" d=\"M{d:.2} {d:.2}L{d:.2} {d:.2}\"/>", .{ sample.mean, slope, prob.x0, prob.py(sample.mean - reach * slope), prob.x1, prob.py(sample.mean + reach * slope) });
    for (points) |point| try w.print("<circle class=\"point\" data-quantile=\"{d:.5}\" data-value=\"{d}\" cx=\"{d:.2}\" cy=\"{d:.2}\" r=\"2.5\"/>", .{ point[0], point[1], qx(prob, reach, point[0]), prob.py(point[1]) });
    try w.print("<text class=\"axis-x\" text-anchor=\"middle\" x=\"{d}\" y=\"{d}\">Normal Quantiles</text><text class=\"axis-y\" text-anchor=\"middle\" transform=\"translate(22 {d}) rotate(-90)\">", .{ (prob.x0 + prob.x1) / 2, prob.y1 + 38, (prob.y0 + prob.y1) / 2 });
    try svg.escaped(w, axis_label);
    try w.writeAll("</text></g></svg>");
}

pub const Group = struct { label: []const u8, box: Boxplot };

/// Side-by-side box plots of one analysis variable across BY groups on a
/// common scale (p.422).
pub fn sideBySide(a: A, column: Column, by_label: []const u8, groups: []const Group, request: Request, weighted: bool) diag.Error![]const u8 {
    var out: W.Allocating = .init(a);
    drawSideBySide(a, &out.writer, column, by_label, groups, request, weighted) catch return error.OutOfMemory;
    return out.written();
}

fn drawSideBySide(a: A, w: *W, column: Column, by_label: []const u8, groups: []const Group, request: Request, weighted: bool) !void {
    // Default titles of SAS template base.univariate.Graphics.SSPlots.
    const title = request.side_title orelse try std.fmt.allocPrint(a, "{s} of {s} by BY Group", .{ if (weighted) "Weighted Distribution" else "Distribution", column.name });
    const width: f64 = @max(700, 140 + 70 * @as(f64, @floatFromInt(groups.len)));
    try heading(w, "ssplots", title, width, 420, .{ .title2 = request.side_title2, .footnote = request.side_footnote, .footnote2 = request.side_footnote2 });
    var range: svg.Range = .{};
    for (groups) |group| {
        range.add(group.box.low);
        range.add(group.box.high);
        range.add(group.box.mean);
        for (group.box.outliers) |v| range.add(v);
    }
    const padded = range.padded();
    const frame: Frame = .{ .x0 = 88, .x1 = width - 40, .y0 = 60, .y1 = 350, .lo = padded.lo, .hi = padded.hi };
    try w.print("<g class=\"panel\" data-panel=\"ssplots\"><rect class=\"frame\" x=\"{d}\" y=\"{d}\" width=\"{d}\" height=\"{d}\"/><g class=\"axes\">", .{ frame.x0, frame.y0, frame.x1 - frame.x0, frame.y1 - frame.y0 });
    try valueTicks(a, w, frame);
    try w.writeAll("</g>");
    const slot = (frame.x1 - frame.x0) / @as(f64, @floatFromInt(groups.len));
    for (groups, 0..) |group, k| {
        const centre = frame.x0 + slot * (@as(f64, @floatFromInt(k)) + 0.5);
        try w.print("<g class=\"group\" data-group=\"{d}\"><text class=\"group-label\" x=\"{d:.2}\" y=\"{d}\" text-anchor=\"middle\">", .{ k + 1, centre, frame.y1 + 19 });
        try svg.escaped(w, group.label);
        try w.writeAll("</text>");
        try group.box.draw(w, frame, centre, @min(22, slot / 4));
        try w.writeAll("</g>");
    }
    try w.print("<text class=\"axis-x\" text-anchor=\"middle\" x=\"{d}\" y=\"{d}\">", .{ (frame.x0 + frame.x1) / 2, frame.y1 + 40 });
    try svg.escaped(w, by_label);
    try w.print("</text><text class=\"axis-y\" text-anchor=\"middle\" transform=\"translate(22 {d}) rotate(-90)\">", .{(frame.y0 + frame.y1) / 2});
    try svg.escaped(w, column.label orelse column.name);
    try w.writeAll("</text></g></svg>");
}

pub const BoxRecord = struct { column: usize, by_number: usize, sample: Sample };

/// Emit the PLOTS panel of one analysis cell after its tables: an SVG when
/// ODS Graphics delivers to a plot consumer, else the line printer panel.
pub fn emit(cx: proc.ProcCtx, out: *std.ArrayList(u8), listing: @import("../ods_listing.zig").Tables, request: Request, column: Column, column_index: usize, sample: Sample, class_path: []const u8, class_count: usize, boxes: ?*std.ArrayList(BoxRecord)) diag.Error!void {
    const a = cx.arena;
    if (!request.requested or sample.sorted.len == 0) return;
    if (boxes) |list| if (request.by_number) |number| try list.append(a, .{ .column = column_index, .by_number = number, .sample = sample });
    const graphics = if (cx.univariate_plot_sink != null and cx.univariate_plot_sink.?.enabled) cx.graphics else null;
    const by_prefix = if (request.by_number) |number| try std.fmt.allocPrint(a, "Univariate.ByGroup{d}", .{number}) else "Univariate";
    const path = try std.fmt.allocPrint(a, "{s}.{s}{s}.Plots", .{ by_prefix, try @import("../ods_listing.zig").pathPart(a, column.name), class_path });
    if (listing.selection) |selection| if (!selection.accepts(path)) return;
    if (graphics) |session| {
        // SAS 9.4M9 creates no panel for a single or constant value.
        if (!sample.drawable()) return;
        const bytes = try panel(a, cx.diags, column, sample, request, cx.graph_title);
        // SAS 9.4M9 ODS TRACE: Name Plots, Label "Plots for <variable>".
        try session.queue(0, "summary", bytes, .{ .name = .Plots, .label = try std.fmt.allocPrint(a, "Plots for {s}", .{column.name}), .template = "base.univariate.Graphics.Plots", .path = path });
        return;
    }
    const linesize = if (@import("../io.zig").global_linesize == 0) 132 else @import("../io.zig").global_linesize;
    const pagesize = @import("../io.zig").global_pagesize;
    var page_rows: ?usize = null;
    if (pagesize != 0) {
        var titles: usize = 0;
        var footnotes: usize = 0;
        if (cx.page_titles) |page| {
            for (page.titles, 1..) |title, n| if (title != null) {
                titles = n;
            };
            for (page.footnotes, 1..) |note, n| if (note != null) {
                footnotes = n;
            };
        }
        page_rows = pageRows(pagesize, titles, footnotes, request.by_number != null) orelse
            return proc.failGap(cx.diags, 0, "PROC UNIVARIATE: PAGESIZE={d} leaves fewer than seven lines for the line printer plots beside the titles, footnotes and BY line, which is not supported", .{pagesize});
    }
    switch (try linePrinter(a, sample, linesize, page_rows, request.plotsize)) {
        .none => {},
        .unsupported => |why| return proc.failGap(cx.diags, 0, "PROC UNIVARIATE: line printer plots for {s} are not supported for {s}", .{ column.name, switch (why) {
            .tiny_scale => "a range below 1E-7",
            .magnitude => "values this large relative to their range",
            .zero_weight => "a smallest value without positive weight",
        } }),
        .text => |text| {
            // CLASS does not shorten the plot: each CLASS variable adds a
            // line above it, and SAS breaks the page inside a plot that no
            // longer fits (SAS 9.4M9, one and two CLASS variables).
            // The two lines that name the WEIGHT variable count likewise
            // (SAS 9.4M9, PAGESIZE 20..40).
            // Procedures write one continuous listing, so the break is a
            // loud gap. Do not add page breaks inside the plot code alone:
            // they are silently wrong after other tables. A page model for
            // every procedure's listing is a ticket of its own.
            // Check: tests/corpus/stat_univ_plots_*gap*.sas.
            const above = class_count + if (sample.weights != null) @as(usize, 2) else 0;
            if (page_rows) |free| if (text.rows + above > free)
                return proc.failGap(cx.diags, 0, "PROC UNIVARIATE: the line printer plots of {s} need a page break (PAGESIZE={d} with CLASS or WEIGHT), which is not supported; specify a longer page or enable ODS Graphics", .{ column.name, pagesize });
            try out.append(a, '\n');
            try out.appendSlice(a, text.bytes);
            if (listing.selection) |selection| if (selection.trace) |trace|
                try trace.plainLine(try std.fmt.allocPrint(a, "Output Added:\n-------------\nName:       Plots\nLabel:      Plots\nData Name:  BatchOutput\nPath:       {s}\n-------------", .{path}));
        },
    }
}

/// Side-by-side box plots collected over the BY groups: one SVG per analysis
/// variable with ODS Graphics, else the line printer schematic plots.
pub fn emitSideBySide(cx: proc.ProcCtx, out: *std.ArrayList(u8), request: Request, columns: []const Column, order: []const usize, by: []const Column, by_values: []const []const []const u8, boxes: []const BoxRecord) diag.Error!void {
    const a = cx.arena;
    const graphics = if (cx.univariate_plot_sink != null and cx.univariate_plot_sink.?.enabled) cx.graphics else null;
    const io = @import("../io.zig");
    var first = true;
    for (order) |column_index| {
        var samples: std.ArrayList(Sample) = .empty;
        var numbers: std.ArrayList(usize) = .empty;
        for (boxes) |record| if (record.column == column_index) {
            try samples.append(a, record.sample);
            try numbers.append(a, record.by_number);
        };
        if (samples.items.len == 0) continue;
        const column = columns[column_index];
        if (graphics) |session| {
            const groups = try a.alloc(Group, samples.items.len);
            for (groups, samples.items, numbers.items) |*group, sample, number| group.* = .{ .label = try std.mem.join(a, " ", by_values[number - 1]), .box = try Boxplot.of(a, sample) };
            var names: std.ArrayList([]const u8) = .empty;
            for (by) |by_column| try names.append(a, by_column.label orelse by_column.name);
            const bytes = try sideBySide(a, column, try std.mem.join(a, " ", names.items), groups, request, samples.items[0].weights != null);
            // SAS 9.4M9 ODS TRACE: Name SSPlots, Label "Panel 1", Path Univariate.SSPlots.
            try session.queue(1, "ssplots", bytes, .{ .name = .SSPlots, .label = "Panel 1", .template = "base.univariate.Graphics.SSPlots", .path = "Univariate.SSPlots" });
            continue;
        }
        // Page lines left for the plot: PAGESIZE less the title lines, the
        // footnote block (a blank line and the footnotes), the two heading
        // lines with their blanks, and one label line per BY variable (SAS
        // 9.4M9, PAGESIZE 38..47 with 1-3 titles, 0-2 footnotes, 1-2 BY
        // variables). An unset PAGESIZE is the SAS batch default of 60.
        var titles: usize = 1;
        var footnotes: usize = 0;
        if (cx.page_titles) |page| {
            for (page.titles, 1..) |title, n| if (title != null) {
                titles = n;
            };
            for (page.footnotes, 1..) |note, n| if (note != null) {
                footnotes = n + 1;
            };
        }
        const pagesize: usize = if (io.global_pagesize == 0) 60 else io.global_pagesize;
        const used = 5 + titles + footnotes + by.len;
        if (pagesize < used + 4) return proc.failGap(cx.diags, 0, "PROC UNIVARIATE: PAGESIZE={d} leaves no room for the side-by-side box plots", .{pagesize});
        const schematic_by = try a.alloc(SchematicBy, by.len);
        for (schematic_by, by, 0..) |*entry, by_column, k| {
            const values_of = try a.alloc([]const u8, numbers.items.len);
            for (values_of, numbers.items) |*value, number| value.* = by_values[number - 1][k];
            entry.* = .{ .name = by_column.name, .values = values_of };
            if (first) {
                // SAS notes any BY variable whose format is wider than eight.
                const width: usize = if (by_column.format) |spec| formatWidth(spec) else if (by_column.type == .num) 12 else by_column.len orelse 8;
                if (width > 8) try cx.diags.note(0, "Formatted values of BY variable {s} truncated to 8 characters in side-by-side box plots.", .{by_column.name});
            }
        }
        const linesize = if (io.global_linesize == 0) 132 else io.global_linesize;
        switch (try schematic(a, samples.items, schematic_by, pagesize - used, first, linesize)) {
            .unsupported => return proc.failGap(cx.diags, 0, "PROC UNIVARIATE: line printer side-by-side box plots of {s} are not supported for these data; specify NOBYPLOT", .{column.name}),
            .page_break => return proc.failGap(cx.diags, 0, "PROC UNIVARIATE: the line printer side-by-side box plots of {s} need a page break (PAGESIZE={d}, LINESIZE={d}), which is not supported; specify NOBYPLOT or enable ODS Graphics", .{ column.name, pagesize, linesize }),
            .text => |text| {
                const label = std.mem.trimEnd(u8, column.label orelse "", " ");
                try out.appendSlice(a, if (label.len > 0) try std.fmt.allocPrint(a, "\nVariable:  {s} ({s})\n\nSchematic Plots\n\n", .{ column.name, label }) else try std.fmt.allocPrint(a, "\nVariable:  {s}\n\nSchematic Plots\n\n", .{column.name}));
                try out.appendSlice(a, text);
                if (cx.listing) |selection| if (selection.trace) |trace|
                    try trace.plainLine("Output Added:\n-------------\nName:       SSPlots\nLabel:      Side-by-side Box Plots\nData Name:  BatchOutput\nPath:       Univariate.SSPlots\n-------------");
            },
        }
        first = false;
    }
}

fn formatWidth(spec: []const u8) usize {
    var end = spec.len;
    if (std.mem.lastIndexOfScalar(u8, spec, '.')) |dot| end = dot;
    var start = end;
    while (start > 0 and std.ascii.isDigit(spec[start - 1])) start -= 1;
    return std.fmt.parseInt(usize, spec[start..end], 10) catch 0;
}

// ---- Line printer side-by-side box plots ("Schematic Plots") ----

pub const SchematicBy = struct { name: []const u8, values: []const []const u8 };

pub const Schematic = union(enum) {
    text: []const u8,
    /// SAS starts a new page for the axis or for further groups; this build
    /// does not paginate procedure output.
    page_break,
    unsupported,
};

const Axis = struct { rows_per_tick: usize, intervals: usize, step: f64, top: f64 };

/// Vertical axis of the schematic plots for `available` plot lines. Ticks
/// sit three rows apart below 14 lines and four apart otherwise; the step is
/// the smallest of 1, 2, 2.5, 5 x 10**j whose ticks, covering the data to
/// within half a row, need no more lines than are available.
fn schematicAxis(low: f64, high: f64, available: usize) ?Axis {
    if (available < 4 or !(high > low)) return null;
    const per_tick: usize = if (available < 14) 3 else 4;
    const most = (available - 1) / per_tick;
    var j: i32 = @as(i32, @intFromFloat(@floor(@log10(high - low)))) - 3;
    while (j < 320) : (j += 1) {
        const decade = std.math.pow(f64, 10, @floatFromInt(j));
        for ([_]f64{ 1, 2, 2.5, 5 }) |m| {
            const step = m * decade;
            const half_row = step / @as(f64, @floatFromInt(per_tick)) / 2;
            const bottom = @floor((low + half_row) / step + 1e-9);
            const top = @ceil((high - half_row) / step - 1e-9);
            const intervals = top - bottom;
            if (intervals >= 1 and intervals <= @as(f64, @floatFromInt(most)))
                return .{ .rows_per_tick = per_tick, .intervals = @intFromFloat(intervals), .step = step, .top = top * step };
        }
    }
    return null;
}

/// Side-by-side box plots of one analysis variable over the BY groups, as
/// SAS 9.4M9 prints them after the last BY group. `capacity` is the number
/// of plot lines on the page: PAGESIZE less the title lines, the footnote
/// block, the procedure and variable headings and the BY label lines; SAS
/// keeps two of them back for every variable after the first. Layout rules
/// reproduce 149 SAS pages (PAGESIZE 16..110, nine scales) byte for byte.
pub fn schematic(a: A, groups: []const Sample, by: []const SchematicBy, capacity: usize, first: bool, linesize: usize) !Schematic {
    var low = std.math.inf(f64);
    var high = -std.math.inf(f64);
    for (groups) |group| {
        low = @min(low, group.sorted[0]);
        high = @max(high, group.sorted[group.sorted.len - 1]);
    }
    const available = if (first) capacity else capacity -| 2;
    const axis = schematicAxis(low, high, available) orelse return .unsupported;
    const rows = axis.rows_per_tick * axis.intervals + 1;
    const row_step = axis.step / @as(f64, @floatFromInt(axis.rows_per_tick));
    const top_line = available > rows;
    if (rows + @intFromBool(top_line) + 2 > capacity) return .page_break;
    if (linesize < 22 or groups.len > (linesize - 22) / 12) return .page_break;

    const width = 22 + 12 * groups.len;
    const grid = try a.alloc([]u8, rows);
    for (grid) |*line| {
        line.* = try a.alloc(u8, width);
        @memset(line.*, ' ');
    }
    const Draw = struct {
        grid: [][]u8,
        top: f64,
        row_step: f64,
        fn row(self: @This(), v: f64) i64 {
            return @intFromFloat(roundHalfEven((self.top - v) / self.row_step));
        }
        fn put(self: @This(), r: i64, centre: usize, glyph: []const u8) void {
            if (r < 0 or r >= self.grid.len) return;
            @memcpy(self.grid[@intCast(r)][centre - 3 ..][0..7], glyph);
        }
        fn mark(self: @This(), r: i64, centre: usize, c: u8) void {
            if (r < 0 or r >= self.grid.len) return;
            self.grid[@intCast(r)][centre] = c;
        }
    };
    const canvas: Draw = .{ .grid = grid, .top = axis.top, .row_step = row_step };
    for (groups, 0..) |group, g| {
        const centre = 22 + 12 * g;
        const box = try Boxplot.of(a, group);
        var r = canvas.row(box.high);
        while (r <= canvas.row(box.low)) : (r += 1) canvas.mark(r, centre, '|');
        r = canvas.row(box.q3);
        while (r <= canvas.row(box.q1)) : (r += 1) canvas.put(r, centre, "|     |");
        // Here the median overprints either edge of the box.
        canvas.put(canvas.row(box.q1), centre, "+-----+");
        canvas.put(canvas.row(box.q3), centre, "+-----+");
        canvas.put(canvas.row(box.median), centre, "*-----*");
        canvas.mark(canvas.row(box.mean), centre, '+');
        const iqr = box.q3 - box.q1;
        const slack = 1e-12 * @max(1, @max(@abs(box.q1), @abs(box.q3)));
        var marked: ?i64 = null;
        var mild = false;
        for (box.outliers) |v| {
            const at = canvas.row(v);
            if (marked == null or marked.? != at) mild = false;
            marked = at;
            const far = v < box.q1 - 3 * iqr - slack or v > box.q3 + 3 * iqr + slack;
            if (!far) mild = true;
            canvas.put(at, centre, if (mild) "   0   " else "   *   ");
        }
    }

    var out: std.ArrayList(u8) = .empty;
    if (top_line) try out.appendSlice(a, (" " ** 9) ++ "|\n");
    for (grid, 0..) |line, k| {
        var text: std.ArrayList(u8) = .empty;
        if (k % axis.rows_per_tick == 0) {
            var value = axis.top - @as(f64, @floatFromInt(k / axis.rows_per_tick)) * axis.step;
            if (@abs(value) < 1e-9 * axis.step) value = 0;
            try pad(a, &text, try best(a, value, "BEST8."), 8, true);
            try text.appendSlice(a, " +");
        } else try text.appendSlice(a, (" " ** 9) ++ "|");
        try text.appendSlice(a, line[10..]);
        try out.appendSlice(a, std.mem.trimEnd(u8, text.items, " "));
        try out.append(a, '\n');
    }
    try out.appendSlice(a, (" " ** 10) ++ ("-" ** 12) ++ "+");
    for (1..groups.len) |_| try out.appendSlice(a, ("-" ** 11) ++ "+");
    try out.appendSlice(a, ("-" ** 11) ++ "\n");
    // One label line per BY variable, the last BY variable first; a value
    // keeps its first eight characters.
    var index = by.len;
    while (index > 0) {
        index -= 1;
        var text: std.ArrayList(u8) = .empty;
        try pad(a, &text, by[index].name, 8, true);
        for (by[index].values, 0..) |value, g| {
            try text.appendNTimes(a, ' ', (18 + 12 * g) -| text.items.len);
            try pad(a, &text, value[0..@min(value.len, 8)], 8, true);
        }
        try out.appendSlice(a, std.mem.trimEnd(u8, text.items, " "));
        try out.append(a, '\n');
    }
    return .{ .text = out.items };
}

test "line printer panel reproduces SAS 9.4M9 stem, box and probability plots" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // SAS 9.4M9: proc univariate plots; var x; with x = 1..8, LINESIZE=96.
    const x = [_]f64{ 1, 2, 3, 4, 5, 6, 7, 8 };
    const got = try linePrinter(a, .{ .sorted = &x, .mean = 4.5, .std_dev = 2.4494897427831779, .q1 = 2.5, .median = 4.5, .q3 = 6.5 }, 96, null, null);
    try std.testing.expectEqualStrings(
        \\   Stem Leaf                     #  Boxplot
        \\      8 0                        1     |
        \\      7 0                        1     |
        \\      6 0                        1  +-----+
        \\      5 0                        1  |     |
        \\      4 0                        1  *--+--*
        \\      3 0                        1  |     |
        \\      2 0                        1  +-----+
        \\      1 0                        1     |
        \\        ----+----+----+----+
        \\
        \\
        \\                       Normal Probability Plot
        \\     8.5+                                       *++++
        \\        |                                  * ++++
        \\        |                              * ++++
        \\        |                           *++++
        \\        |                       *++++
        \\        |                   +*++
        \\        |               +*++
        \\     1.5+           *+++
        \\         +----+----+----+----+----+----+----+----+----+----+
        \\             -2        -1         0        +1        +2
        \\
    , got.text.bytes);
    // A single value and a constant sample create no Plots table.
    try std.testing.expect(try linePrinter(a, .{ .sorted = &.{ 5, 5, 5 }, .mean = 5, .std_dev = 0, .q1 = 5, .median = 5, .q3 = 5 }, 96, null, null) == .none);
}

test "tick spacing follows the observed SAS label rule" {
    // intervals -> rows per label, SAS 9.4M9 (FEAT-base-stat-graphics probes).
    const observed = [_]struct { usize, ?usize }{ .{ 1, null }, .{ 2, 2 }, .{ 3, 3 }, .{ 4, 2 }, .{ 9, 3 }, .{ 10, 5 }, .{ 15, 3 }, .{ 19, 19 }, .{ 20, 2 }, .{ 21, 7 }, .{ 25, 5 }, .{ 26, 13 }, .{ 27, 3 }, .{ 45, 9 }, .{ 49, 7 }, .{ 63, 7 }, .{ 105, 21 }, .{ 195, 39 } };
    for (observed) |case| try std.testing.expectEqual(case[1], tickSpacing(case[0]));
}

test "weighted star unit follows SAS 9.4M9" {
    // Largest weighted row -> "* may represent up to a weighted count of".
    const cases = [_][2]f64{
        .{ 0.0000009, 0.00000002 }, .{ 0.009, 0.0002 }, .{ 0.46, 0.02 }, .{ 1, 0.05 },    .{ 2.25, 0.05 }, .{ 2.26, 0.1 },
        .{ 9, 0.2 },                .{ 9.02, 0.5 },     .{ 22.6, 1 },    .{ 45, 1 },      .{ 45.1, 2 },    .{ 90, 2 },
        .{ 91, 3 },                 .{ 106, 3 },        .{ 136, 4 },     .{ 450, 10 },    .{ 451, 20 },    .{ 899, 20 },
        .{ 900, 50 },               .{ 2250, 50 },      .{ 2251, 100 },  .{ 4500, 100 },  .{ 4501, 200 },  .{ 9000, 500 },
        .{ 22500, 500 },            .{ 22501, 1000 },   .{ 9e6, 5e5 },   .{ 9e13, 5e12 },
    };
    for (cases) |case| try std.testing.expectEqual(case[1], starUnit(case[0]));
}

test "row limit follows PLOTSIZE, sample size and page size" {
    try std.testing.expectEqual(@as(usize, 10), rowLimit(8, null, null));
    try std.testing.expectEqual(@as(usize, 22), rowLimit(45, null, null));
    try std.testing.expectEqual(@as(usize, 27), rowLimit(1000, null, null));
    try std.testing.expectEqual(@as(usize, 5), rowLimit(1000, 3, null));
    try std.testing.expectEqual(@as(usize, 17), rowLimit(10, 20, null));
    try std.testing.expectEqual(@as(usize, 23), rowLimit(100, 50, pageRows(30, 1, 0, false)));
    try std.testing.expectEqual(@as(usize, 13), rowLimit(100, null, pageRows(20, 1, 0, false)));
    // SAS 9.4M9: a second title, a BY line and footnotes each take lines.
    try std.testing.expectEqual(@as(?usize, 12), pageRows(20, 2, 0, false));
    try std.testing.expectEqual(@as(?usize, 8), pageRows(23, 0, 9, false));
    try std.testing.expectEqual(@as(?usize, 8), pageRows(21, 2, 2, true));
    try std.testing.expectEqual(@as(?usize, null), pageRows(19, 2, 2, true));
    try std.testing.expectEqual(@as(?usize, 7), pageRows(16, 1, 0, true));
}
