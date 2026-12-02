//! HISTOGRAM statement options that reshape the ODS graph: HANGING, STATREF=
//! with its labels, CLIPCURVES, BARFILL=, OVERLAY, HREFLABPOS=, VREFLABPOS=
//! and CONTENTS= (Statistical Procedures Table 4.8 and pp.399-407). The rules
//! that the manual leaves open (which combinations are ignored and with what
//! message, where the labels go, what a label substitution prints) are those
//! of SAS 9.4M9, read from ODS OUTPUT Histogram= and the graph dynamics.
const std = @import("std");
const diag = @import("../diag.zig");
const proc = @import("../proc.zig");
const Token = @import("../lexer.zig").Token;
const drawing = @import("univ_histogram_svg.zig");
const parse = @import("univ_distribution_parse.zig");
const h = proc.UnivariateHelpers;
const A = std.mem.Allocator;
const eq = std.ascii.eqlIgnoreCase;

pub const Statistic = drawing.Statistic;

fn string(d: *diag.Diagnostics, t: []const Token, i: *usize, key: []const u8) diag.Error![]const u8 {
    if (t[i.*].tag != .eq or t[i.* + 1].tag != .string) return d.fail(error.ParseError, t[i.*].line, "UNIVARIATE: {s}= requires a quoted string", .{key});
    i.* += 2;
    return t[i.* - 1].text;
}

/// Consume one of these options; `key` was just read and `i` is the token
/// after it. False for any other keyword.
pub fn consume(a: A, d: *diag.Diagnostics, t: []const Token, i: *usize, key: []const u8, layout: *drawing.Layout) diag.Error!bool {
    if (eq(key, "hanging") or eq(key, "hang")) {
        layout.hanging = true;
    } else if (eq(key, "clipcurves")) {
        layout.clipcurves = true;
    } else if (eq(key, "overlay")) {
        layout.overlay = true;
    } else if (eq(key, "hreflabpos") or eq(key, "vreflabpos")) {
        const horizontal = std.ascii.toLower(key[0]) == 'h';
        if (t[i.*].tag != .eq or t[i.* + 1].tag != .number) return d.fail(error.ParseError, t[i.*].line, "UNIVARIATE: {s}= requires a position number", .{key});
        const text = t[i.* + 1].text;
        i.* += 2;
        const position = std.fmt.parseInt(u8, text, 10) catch 0;
        if (position < 1 or position > @as(u8, if (horizontal) 4 else 2)) return d.fail(error.ParseError, 0, "UNIVARIATE: invalid {s}={s}", .{ key, text });
        // HREFLABPOS=3 puts the labels along the bottom; 2 and 4 (staggered)
        // are not supported for ODS Graphics and leave them along the top.
        // VREFLABPOS=2 puts the labels at the right.
        if (horizontal) layout.href_bottom = position == 3 else layout.vref_right = position == 2;
    } else if (eq(key, "contents")) {
        const text = try string(d, t, i, key);
        // The lexer keeps an empty literal as one blank.
        layout.contents = if (t[i.* - 1].empty_quoted_literal) "" else text;
    } else if (eq(key, "statrefsubchar")) {
        const text = try string(d, t, i, key);
        if (text.len != 1) return d.fail(error.ParseError, 0, "UNIVARIATE: STATREFSUBCHAR= requires one character", .{});
        layout.statref_subchar = text[0];
    } else if (eq(key, "statreflabels") or eq(key, "statreflabel") or eq(key, "statreflab")) {
        if (t[i.*].tag != .eq) return d.fail(error.ParseError, t[i.*].line, "UNIVARIATE: {s}= requires quoted labels", .{key});
        i.* += 1;
        var labels: std.ArrayList([]const u8) = .empty;
        while (t[i.*].tag == .string) : (i.* += 1) try labels.append(a, t[i.*].text);
        if (labels.items.len == 0) return d.fail(error.ParseError, t[i.*].line, "UNIVARIATE: {s}= requires quoted labels", .{key});
        layout.statref_labels = labels.items;
    } else if (eq(key, "statref")) {
        if (t[i.*].tag != .eq) return d.fail(error.ParseError, t[i.*].line, "UNIVARIATE: STATREF= requires statistic keywords", .{});
        i.* += 1;
        var list: std.ArrayList(Statistic) = .empty;
        while (true) {
            if (t[i.*].tag == .number or t[i.*].tag == .minus or t[i.*].tag == .plus) {
                // factor STD
                const factor = try parse.numeric(d, t, i);
                if (t[i.*].tag != .name or !eq(t[i.*].text, "std")) return d.fail(error.ParseError, t[i.*].line, "UNIVARIATE: a STATREF= factor must be followed by STD", .{});
                i.* += 1;
                try list.append(a, .{ .std = factor });
                continue;
            }
            if (t[i.*].tag != .name) break;
            const word = t[i.*].text;
            const found: Statistic = if (eq(word, "max")) .max else if (eq(word, "mean")) .mean else if (eq(word, "median") or eq(word, "q2")) .median else if (eq(word, "min")) .min else if (eq(word, "mode")) .mode else if (eq(word, "q1")) .q1 else if (eq(word, "q3")) .q3 else if (eq(word, "p") and t[i.* + 1].tag == .number) blk: {
                // P p: the percentile is a separate number (P90 is a syntax error in SAS).
                i.* += 1;
                const p = std.fmt.parseFloat(f64, t[i.*].text) catch -1;
                if (!(p >= 0 and p <= 100)) return d.fail(error.ParseError, t[i.*].line, "UNIVARIATE: a STATREF= percentile must be between 0 and 100", .{});
                break :blk .{ .percentile = p };
            } else break;
            i.* += 1;
            try list.append(a, found);
        }
        if (list.items.len == 0) return d.fail(error.ParseError, t[i.*].line, "UNIVARIATE: STATREF= requires statistic keywords", .{});
        layout.statref = list.items;
    } else if (eq(key, "barfill")) {
        // BARFILL=(variable-list); SAS requires the parentheses.
        if (t[i.*].tag != .eq or t[i.* + 1].tag != .lparen) return d.fail(error.ParseError, t[i.*].line, "UNIVARIATE: BARFILL= requires a variable list in parentheses", .{});
        i.* += 2;
        var names: std.ArrayList([]const u8) = .empty;
        while (t[i.*].tag == .name) : (i.* += 1) try names.append(a, t[i.*].text);
        if (t[i.*].tag != .rparen or names.items.len == 0) return d.fail(error.ParseError, t[i.*].line, "UNIVARIATE: BARFILL= requires a variable list in parentheses", .{});
        i.* += 1;
        layout.barfill = names.items;
    } else return false;
    return true;
}

/// Statement-level rules that hold whether or not a graph is drawn. Returns
/// the layout with the options that SAS ignores switched off.
pub fn resolve(d: *diag.Diagnostics, given: drawing.Layout, curves: usize, kernels: usize, other_tables: bool) diag.Error!drawing.Layout {
    var layout = given;
    if (layout.hanging) {
        if (kernels > 0) return d.fail(error.ParseError, 0, "The HANGING option cannot be used with the KERNEL option.", .{});
        if (layout.overlay) {
            try d.report(.warning, 0, "The HANGING option is ignored because the OVERLAY option is specified.", .{});
            layout.hanging = false;
        } else if (curves == 0) {
            try d.report(.warning, 0, "A distribution must be specified when the HANGING option is specified in a HISTOGRAM statement.  The HANGING option will be ignored.", .{});
            layout.hanging = false;
        } else if (curves > 1) {
            try d.report(.warning, 0, "Only one distribution may be specified when the HANGING option is specified in a HISTOGRAM statement.  The HANGING option will be ignored.", .{});
            layout.hanging = false;
        }
    }
    if (layout.barfill.len > 0 and layout.overlay) {
        try d.report(.warning, 0, "The BARFILL= option is ignored because the OVERLAY option is specified.", .{});
        layout.barfill = &.{};
    }
    // A label count that differs from the line count drops the lines and
    // their labels (SAS 9.4M9: these WARNINGs, VREF= before HREF= before
    // STATREF=, once for the statement).
    inline for (.{ "vref", "href" }, .{ "VREF", "HREF" }) |field, name| {
        const refs = &@field(layout, field);
        if (refs.labels.len > 0 and refs.labels.len != refs.values.len) {
            try d.report(.warning, 0, "The number of " ++ name ++ "LABEL= labels must match the number of " ++ name ++ "= values.", .{});
            try d.report(.warning, 0, "The " ++ name ++ "= and " ++ name ++ "LABEL= options are not applied.", .{});
            refs.* = .{};
        }
    }
    if (layout.statref_labels.len > 0 and layout.statref_labels.len != layout.statref.len) {
        try d.report(.warning, 0, "The number of STATREFLABEL= labels must match the number of STATREF= values.", .{});
        try d.report(.warning, 0, "The STATREF= and STATREFLABEL= options are not applied.", .{});
        layout.statref = &.{};
        layout.statref_labels = &.{};
    }
    for (layout.statref_labels) |label| {
        if (label.len > 16) return proc.failGap(d, 0, "UNIVARIATE: a STATREFLABELS= label longer than 16 characters is not supported", .{});
    }
    // CONTENTS='' removes the grouping level from the ODS paths of the graph
    // and of the fitted-curve tables; the paths of the bin and iteration
    // tables without it are not established.
    if (layout.contents) |text| if (text.len == 0 and other_tables)
        return proc.failGap(d, 0, "UNIVARIATE: CONTENTS='' with MIDPERCENTS, ITPRINT or OPTPRINT tables is not supported", .{});
    return layout;
}

/// One STATREF= statistic of a sorted sample; null when it does not exist
/// (the mode of a sample without a repeated value).
pub fn statistic(a: A, sorted: []const f64, which: Statistic, pctldef: u8, vardef_n: bool) !?f64 {
    if (sorted.len == 0) return null;
    const n: f64 = @floatFromInt(sorted.len);
    var sum: f64 = 0;
    for (sorted) |v| sum += v;
    const mean = sum / n;
    switch (which) {
        .max => return sorted[sorted.len - 1],
        .min => return sorted[0],
        .mean => return mean,
        .std => |factor| {
            // The VARDEF= divisor: n - 1 for DF and WDF, n for N and WGT
            // (no WEIGHT statement beside HISTOGRAM). SAS 9.4M9, with and
            // without FREQ and CLASS.
            if (!vardef_n and sorted.len < 2) return null;
            var css: f64 = 0;
            for (sorted) |v| css += (v - mean) * (v - mean);
            return mean + factor * @sqrt(css / if (vardef_n) n else n - 1);
        },
        .mode => {
            // The smallest of the most frequent values, as the Basic
            // Statistical Measures table reports it.
            var best: ?f64 = null;
            var best_count: usize = 1;
            var first: usize = 0;
            while (first < sorted.len) {
                var next = first + 1;
                while (next < sorted.len and sorted[next] == sorted[first]) next += 1;
                if (next - first > best_count) {
                    best_count = next - first;
                    best = sorted[first];
                }
                first = next;
            }
            return best;
        },
        .median, .q1, .q3, .percentile => {
            const p: f64 = switch (which) {
                .median => 50,
                .q1 => 25,
                .q3 => 75,
                .percentile => |v| v,
                else => unreachable,
            };
            const pairs = try a.alloc(h.XW, sorted.len);
            for (sorted, pairs) |v, *pair| pair.* = .{ .x = v, .w = 1 };
            return h.univPercentile(pairs, p, pctldef);
        },
    }
}

/// The STATREF= lines of one cell. A label shows the statistic, written
/// BEST8. and right-aligned in eight columns, in place of the first
/// STATREFSUBCHAR= character.
pub fn references(a: A, d: *diag.Diagnostics, layout: drawing.Layout, sorted: []const f64, pctldef: u8, vardef_n: bool) diag.Error!drawing.References {
    if (layout.statref.len == 0) return .{};
    var values: std.ArrayList(f64) = .empty;
    var labels: std.ArrayList([]const u8) = .empty;
    for (layout.statref, 0..) |which, index| {
        const value = (try statistic(a, sorted, which, pctldef, vardef_n)) orelse continue;
        try values.append(a, value);
        if (layout.statref_labels.len == 0) {
            // Without STATREFLABELS=, SAS 9.4M9 gives every STATREF= line the
            // last HREFLABELS= label (ODS OUTPUT Histogram= column HRefLabel).
            if (layout.href.labels.len > 0) try labels.append(a, layout.href.labels[layout.href.labels.len - 1]);
            continue;
        }
        var label = layout.statref_labels[index];
        if (layout.statref_subchar) |char| if (std.mem.indexOfScalar(u8, label, char)) |at| {
            const shown = try @import("../format.zig").apply(a, .{ .num = value }, "BEST8.");
            label = try std.fmt.allocPrint(a, "{s}{s}{s}", .{ label[0..at], shown, label[at + 1 ..] });
            if (label.len > 16) return proc.failGap(d, 0, "UNIVARIATE: a STATREFLABELS= label longer than 16 characters after substitution is not supported", .{});
        };
        try labels.append(a, label);
    }
    return .{ .values = values.items, .labels = labels.items };
}

/// BARFILL= and OVERLAY act on the cells of a comparative histogram; both
/// are without effect when there is no CLASS statement. `variable` is the
/// position of the analysis variable among those of the statement, which
/// selects its BARFILL= variable.
pub fn arrange(a: A, d: *diag.Diagnostics, layout: drawing.Layout, panels: []drawing.Panel, classes: usize, variable: usize) diag.Error![]drawing.Panel {
    if (classes == 0) return panels;
    if (variable < layout.barfill.len) {
        const name = layout.barfill[variable];
        var levels = std.StringHashMap(usize).init(a);
        for (panels) |*panel| {
            const keys = panel.keys[panel.keys.len - classes ..];
            // A variable outside the CLASS statement colors each cell by its
            // value in the cell's first observation (SAS 9.4M9 ODS OUTPUT
            // Histogram= column BarFill, one and two CLASS variables).
            const level = for (keys) |key| {
                if (eq(key.column.name, name)) break key.display;
            } else panel.fill_value orelse return d.fail(error.ParseError, 0, "UNIVARIATE: BARFILL= variable {s} is not in the input data set", .{name});
            const entry = try levels.getOrPut(level);
            if (!entry.found_existing) entry.value_ptr.* = levels.count() - 1;
            panel.fill = .{ .index = entry.value_ptr.*, .value = level };
        }
    }
    if (!layout.overlay) return panels;
    // The levels of the last CLASS variable are overlaid: one graph for one
    // CLASS variable, one cell per level of the first for two.
    var merged: std.ArrayList(drawing.Panel) = .empty;
    var members: std.ArrayList(std.ArrayList(drawing.Panel)) = .empty;
    // SAS 9.4M9 draws no inset on an overlaid histogram.
    var inset_given = false;
    for (panels) |*panel| {
        inset_given = inset_given or panel.inset.lines.len > 0;
        panel.inset = .{};
    }
    if (inset_given) try d.report(.warning, 0, "INSET statements are ignored when the OVERLAY option is specified.", .{});
    for (panels) |panel| {
        const cell = panel.keys[0 .. panel.keys.len - 1];
        const at = for (merged.items, 0..) |existing, index| {
            if (existing.keys.len != cell.len) continue;
            for (existing.keys, cell) |x, y| {
                if (!std.mem.eql(u8, x.display, y.display)) break;
            } else break index;
        } else blk: {
            var lead = panel;
            lead.keys = cell;
            try merged.append(a, lead);
            try members.append(a, .empty);
            break :blk merged.items.len - 1;
        };
        try members.items[at].append(a, panel);
    }
    for (merged.items, members.items) |*lead, list| lead.overlays = list.items;
    return merged.items;
}

test "STATREF statistics of a sample" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // The 22 values of tests/corpus/stat_graphics_univ_hist_statref.sas;
    // expected values are the HRefValue column of SAS 9.4M9.
    const x = [_]f64{ 4.1, 4.9, 5.1, 5.1, 5.3, 5.5, 5.8, 6.0, 6.1, 6.4, 6.6, 6.9, 7.1, 7.2, 7.5, 7.7, 7.9, 8.1, 8.1, 8.3, 8.8, 9.0 };
    const cases = [_]struct { Statistic, f64 }{ .{ .mean, 6.7045454545 }, .{ .median, 6.75 }, .{ .q1, 5.5 }, .{ .q3, 7.9 }, .{ .{ .percentile = 90 }, 8.3 }, .{ .{ .std = 2 }, 9.4644469523 }, .{ .{ .std = -1 }, 5.3245947057 }, .{ .mode, 5.1 }, .{ .max, 9 }, .{ .min, 4.1 } };
    for (cases) |case| try std.testing.expectApproxEqAbs(case[1], (try statistic(a, &x, case[0], 5, false)).?, 5e-11);
    try std.testing.expectEqual(@as(?f64, null), try statistic(a, &.{ 1, 2, 3 }, .mode, 5, false));
    // VARDEF=N (and WGT): SAS 9.4M9 HRefValue 9.40099245871242 and 5.35632195246197.
    try std.testing.expectApproxEqAbs(@as(f64, 9.40099245871242), (try statistic(a, &x, .{ .std = 2 }, 5, true)).?, 5e-14);
    try std.testing.expectApproxEqAbs(@as(f64, 5.35632195246197), (try statistic(a, &x, .{ .std = -1 }, 5, true)).?, 5e-14);
}
