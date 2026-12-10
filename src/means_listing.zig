//! GAP-meanslisting: the PROC MEANS / PROC SUMMARY listing layout. Rules
//! from batched SAS 9.4 runs (invented data, LINESIZE=80, 86, 120, 132 and
//! 200, CENTER and NOCENTER), never from opensas output:
//! - every column has a data width; columns are separated by 4 blanks, or 3
//!   or 2 when 4 would make the table wider than LINESIZE; a table that does
//!   not fit with 2 is split into panels, each repeating the key columns
//!   (CLASS variables, N Obs, Variable, Label) and taking as many statistic
//!   columns as fit with 2-blank gutters; the gutters after the keys are the
//!   same in every panel, those between statistics are set per panel;
//! - a header wider than its column wraps onto several lines, bottom-aligned
//!   (statistic headers at fixed points, `Coeff of` / `Variation`; CLASS
//!   variable labels word by word into the longer of the data width and the
//!   longest word);
//! - the single-variable title `Analysis Variable : x ` is centred over the
//!   table, the odd blank on the left unless the first column is
//!   left-aligned, then a lone-blank line; under CENTER every table is
//!   shifted as a block by (LINESIZE - width) / 2;
//! - CLASS levels are separated by a blank line.
//! The caller builds the cells; this file places them.
const std = @import("std");
const format = @import("format.zig");
const Layout = @import("listing_center.zig").Layout;

const A = std.mem.Allocator;
const Out = std.ArrayList(u8);

pub const Col = struct {
    /// Header lines, top to bottom.
    head: []const []const u8,
    width: usize,
    right: bool,
    /// One cell per row.
    cells: []const []const u8,
};

pub const Table = struct {
    /// Repeated on every panel.
    keys: []const Col,
    stats: []const Col,
    /// Rows preceded by a blank line (the first row of every CLASS level but
    /// the first).
    blank_before: []const bool,
    /// The single-variable title; without a label it ends in one blank
    /// (`Analysis Variable : x `), which counts in its centring.
    title: ?[]const u8 = null,
};

/// A column for a statistic header `text` whose data are `data_w` wide: the
/// header stays on one line when it fits, else it breaks at SAS's fixed
/// point; a header without one widens the column (`Pr > |t|` over PVALUE6.4).
pub fn statHead(a: A, text: []const u8, data_w: usize) !struct { head: []const []const u8, width: usize } {
    if (text.len <= data_w) return .{ .head = try one(a, text), .width = data_w };
    const splits = [_][2][]const u8{
        .{ "N Miss", "N" },               .{ "N Obs", "N" },
        .{ "Coeff of Variation", "Coeff of" }, .{ "Lower Quartile", "Lower" },
        .{ "Upper Quartile", "Upper" },   .{ "Quartile Range", "Quartile" },
    };
    for (splits) |sp| if (std.mem.eql(u8, text, sp[0])) {
        const lines = try a.alloc([]const u8, 2);
        lines[0] = sp[1];
        lines[1] = text[sp[1].len + 1 ..];
        return .{ .head = lines, .width = @max(data_w, @max(lines[0].len, lines[1].len)) };
    };
    // `Lower 95% CL for Mean` / `Upper 90% CL for Mean`: two lines before CL.
    if (std.mem.indexOf(u8, text, " CL for Mean")) |at| {
        const lines = try a.alloc([]const u8, 2);
        lines[0] = text[0..at];
        lines[1] = text[at + 1 ..];
        return .{ .head = lines, .width = @max(data_w, @max(lines[0].len, lines[1].len)) };
    }
    return .{ .head = try one(a, text), .width = text.len };
}

/// A CLASS variable header (its label, else its name): word-wrapped into the
/// longer of the data width and the longest word (SAS runs: `Group label`
/// over a $3 column is `Group` / `label`; a 31-character label over a
/// 12-wide numeric column breaks after `Numeric` and `class with a`).
pub fn wrapHead(a: A, text: []const u8, data_w: usize) !struct { head: []const []const u8, width: usize } {
    if (text.len <= data_w) return .{ .head = try one(a, text), .width = data_w };
    var w = data_w;
    var words = std.mem.tokenizeScalar(u8, text, ' ');
    while (words.next()) |word| w = @max(w, word.len);
    var lines: std.ArrayList([]const u8) = .empty;
    var line: Out = .empty;
    words.reset();
    while (words.next()) |word| {
        if (line.items.len > 0 and line.items.len + 1 + word.len > w) {
            try lines.append(a, line.items);
            line = .empty;
        }
        if (line.items.len > 0) try line.append(a, ' ');
        try line.appendSlice(a, word);
    }
    if (line.items.len > 0) try lines.append(a, line.items);
    return .{ .head = lines.items, .width = w };
}

fn one(a: A, text: []const u8) ![]const []const u8 {
    const lines = try a.alloc([]const u8, 1);
    lines[0] = text;
    return lines;
}

fn roundTo(x: f64, d: u6) f64 {
    const s = std.math.pow(f64, 10, @floatFromInt(d));
    return @round(x * s) / s;
}

/// A decimal statistic in its 12-wide column. MAXDEC=d prints 12.d; by
/// default the decimals follow the magnitude (SAS runs over 1E-12 to
/// 5E19): 0 prints `0`; below 1E-5 BEST12.; below 0.001 nine decimals; below
/// 1000 (after rounding) seven; below 1E8 two; below 1E12 none; BEST12.
/// beyond.
pub fn decimalText(a: A, x: f64, maxdec: ?u8) ![]const u8 {
    if (!std.math.isFinite(x)) return ".";
    if (maxdec) |d| return std.mem.trim(u8, try format.apply(a, .{ .num = x }, try std.fmt.allocPrint(a, "12.{d}", .{d})), " ");
    if (x == 0) return "0";
    const ax = @abs(x);
    const d: ?u8 = if (ax < 1e-5) null else if (ax < 0.001) 9 else if (roundTo(ax, 7) < 1000) 7 else if (roundTo(ax, 2) < 1e8) 2 else if (@round(ax) < 1e12) 0 else null;
    const spec = if (d) |n| try std.fmt.allocPrint(a, "20.{d}", .{n}) else "BEST12.";
    return std.mem.trim(u8, try format.apply(a, .{ .num = x }, spec), " ");
}

/// Width of a panel: `kgap` blanks after each key column, `sgap` between
/// statistic columns.
fn panelWidth(keys: []const Col, stats: []const Col, kgap: usize, sgap: usize) usize {
    var w: usize = 0;
    for (keys) |c| w += c.width + kgap;
    for (stats) |c| w += c.width;
    return w + sgap * (stats.len - 1);
}

/// Append the table's panels; each starts with a blank line.
pub fn render(a: A, out: *Out, lay: Layout, t: Table) !void {
    // Panels: as many statistics as fit with 2-blank gutters.
    var ends: std.ArrayList(usize) = .empty;
    var start: usize = 0;
    while (start < t.stats.len) {
        var end = start + 1;
        while (end < t.stats.len and panelWidth(t.keys, t.stats[start .. end + 1], 2, 2) <= lay.ls) end += 1;
        try ends.append(a, end);
        start = end;
    }
    // The gutters after the key columns are the widest that fit every panel;
    // between statistics each panel takes the widest that would fit it with
    // the key gutters as wide (SAS runs: a CLASS table split at LINESIZE=80
    // keeps 2 blanks after its keys, and 4 between the statistics of a later
    // panel only when all its gutters could be 4).
    var kgap: usize = 4;
    start = 0;
    for (ends.items) |end| {
        while (kgap > 2 and panelWidth(t.keys, t.stats[start..end], kgap, kgap) > lay.ls) kgap -= 1;
        start = end;
    }
    start = 0;
    for (ends.items) |end| {
        const stats = t.stats[start..end];
        var sgap: usize = 4;
        while (sgap > 2 and panelWidth(t.keys, stats, sgap, sgap) > lay.ls) sgap -= 1;
        try panel(a, out, lay, t, stats, kgap, sgap);
        start = end;
    }
}

fn panel(a: A, out: *Out, lay: Layout, t: Table, stats: []const Col, kgap: usize, sgap: usize) !void {
    const width = panelWidth(t.keys, stats, kgap, sgap);
    const off = lay.offset(width);
    try out.append(a, '\n');
    if (t.title) |title| {
        const len = title.len;
        // Centred over the table; the odd blank goes left, or right when the
        // first column is left-aligned (SAS runs: a character CLASS column).
        // A title wider than the table is centred in LINESIZE (CENTER) or
        // starts the line.
        const first_left = t.keys.len > 0 and !t.keys[0].right;
        const toff = if (width > len) off + (width - len + @as(usize, if (first_left) 0 else 1)) / 2 else lay.offset(len);
        try out.appendNTimes(a, ' ', toff);
        try out.appendSlice(a, title);
        try out.appendSlice(a, "\n \n");
    }
    var nhead: usize = 0;
    for (t.keys) |c| nhead = @max(nhead, c.head.len);
    for (stats) |c| nhead = @max(nhead, c.head.len);
    for (0..nhead) |l| {
        var line: Out = .empty;
        for (t.keys, 0..) |c, k| try cell(a, &line, c, if (l + c.head.len >= nhead) c.head[l + c.head.len - nhead] else "", if (k > 0) kgap else 0);
        for (stats, 0..) |c, k| try cell(a, &line, c, if (l + c.head.len >= nhead) c.head[l + c.head.len - nhead] else "", if (k > 0) sgap else if (t.keys.len > 0) kgap else 0);
        try emitLine(a, out, off, line.items);
    }
    try rule(a, out, off, width);
    for (t.blank_before, 0..) |blank, r| {
        if (blank) try out.append(a, '\n');
        var line: Out = .empty;
        for (t.keys, 0..) |c, k| try cell(a, &line, c, c.cells[r], if (k > 0) kgap else 0);
        for (stats, 0..) |c, k| try cell(a, &line, c, c.cells[r], if (k > 0) sgap else if (t.keys.len > 0) kgap else 0);
        try emitLine(a, out, off, line.items);
    }
    try rule(a, out, off, width);
}

fn cell(a: A, line: *Out, c: Col, text: []const u8, gutter: usize) !void {
    try line.appendNTimes(a, ' ', gutter);
    const pad = if (text.len < c.width) c.width - text.len else 0;
    if (c.right) try line.appendNTimes(a, ' ', pad);
    try line.appendSlice(a, text);
    if (!c.right) try line.appendNTimes(a, ' ', pad);
}

fn emitLine(a: A, out: *Out, off: usize, text: []const u8) !void {
    const trimmed = std.mem.trimEnd(u8, text, " ");
    if (trimmed.len > 0) try out.appendNTimes(a, ' ', off);
    try out.appendSlice(a, trimmed);
    try out.append(a, '\n');
}

fn rule(a: A, out: *Out, off: usize, width: usize) !void {
    try out.appendNTimes(a, ' ', off);
    try out.appendNTimes(a, '-', width);
    try out.append(a, '\n');
}

test "GAP-meanslisting default decimals follow the magnitude (SAS runs)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const cases = [_]struct { f64, []const u8 }{
        .{ 4.2002468, "4.2002468" },       .{ 0.001234, "0.0012340" },
        .{ -123.3, "-123.3000000" },      .{ 999.99999999, "1000.00" },
        .{ 123456.7, "123456.70" },       .{ -12345678.91, "-12345678.91" },
        .{ 99999999.995, "100000000" },   .{ 123456789012, "123456789012" },
        .{ 1234567890123, "1.2345679E12" }, .{ 0.0001234, "0.000123400" },
        .{ 0.00099999999, "0.001000000" }, .{ 1.234e-6, "1.234E-6" },
        .{ 0, "0" },                      .{ 1e-8, "1E-8" },
    };
    for (cases) |c| try std.testing.expectEqualStrings(c[1], try decimalText(a, c[0], null));
    try std.testing.expectEqualStrings("2000024693.7", try decimalText(a, 2000024693.7, 3));
    try std.testing.expectEqualStrings("4.20", try decimalText(a, 4.2002468, 2));
}

test "GAP-meanslisting headers wrap at SAS's points" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const cv = try statHead(a, "Coeff of Variation", 12);
    try std.testing.expectEqual(@as(usize, 12), cv.width);
    try std.testing.expectEqualStrings("Variation", cv.head[1]);
    const lclm = try statHead(a, "Lower 95% CL for Mean", 12);
    try std.testing.expectEqualStrings("Lower 95%", lclm.head[0]);
    try std.testing.expectEqual(@as(usize, 8), (try statHead(a, "Pr > |t|", 6)).width);
    const lab = try wrapHead(a, "Numeric class with a long label", 12);
    try std.testing.expectEqual(@as(usize, 3), lab.head.len);
    try std.testing.expectEqualStrings("class with a", lab.head[1]);
    const words = try wrapHead(a, "A long label text here", 2);
    try std.testing.expectEqual(@as(usize, 5), words.head.len);
}
