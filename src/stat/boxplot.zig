//! PROC BOXPLOT (SAS/STAT 15.4 ch.32): PROC statement input data sets, BY /
//! ID / PLOT variable roles, missing values and the default skeletal box plot
//! under ODS Graphics (STAT-BOXPLOT-001, PDF pp.1376-1378, 1411-1416).
//!
//! Rules verified against SAS 9.4 runs of invented data:
//! - DATA= names the raw data (default: the most recent data set). A second
//!   input data set option (BOX=/HISTORY= after DATA=, ...) gives "WARNING:
//!   Ignoring second data set reference." and the first one is used. BOX= and
//!   HISTORY= input (summary data sets) are a loud gap.
//! - Each PLOT statement is `analysis*group` or `(a1 a2 ...)*group`; at least
//!   one PLOT is required ("At least one chart statement must be given.").
//!   Block variables, =symbol and every PLOT option belong to later tickets
//!   and are loud gaps, as are the INSET/INSETGROUP statements.
//! - Of repeated BY statements the last one is used; ID variables must exist.
//! - p.1416: an observation with a missing group value is not analyzed; for an
//!   analysis variable an observation with a missing value is not analyzed. A
//!   group with no nonmissing value has no box; a chart without any value
//!   gives "WARNING: A chart has not been completed for y due to insufficient
//!   nonmissing data."
//! - Group values must be in increasing order (within BY groups); otherwise
//!   "ERROR: The values of the group variable g are not sorted in increasing
//!   order in the data set A." and the NOTE recommending PROC SORT; SAS then
//!   continues with the next BY group / PLOT statement (rc 1).
//! - Group statistics use PCTLDEF=5 (the default) and match the SAS OUTBOX=
//!   values N MIN Q1 MEAN MEDIAN Q3 MAX STDDEV (STDDEV missing for n = 1).
//! - ODS graph: name Boxplot, label "Panel 1", template
//!   Stat.Boxplot.Graphics.BoxPlot, path Boxplot[.ByGroupk].<var>.Boxplot.
//! ponytail: the drawing is the default skeletal style (whiskers to MIN/MAX,
//! mean marker); with ODS Graphics not enabled SAS draws traditional
//! graphics, which is a loud gap.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const parser = @import("../parser.zig");
const lex = @import("../lexer.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Value = @import("../value.zig").Value;
const format = @import("../format.zig");
const by = @import("by_groups.zig");
const lists = @import("variable_lists.zig");
const svg = @import("graphics_svg.zig");
const plots = @import("anova_plots.zig");
const A = std.mem.Allocator;
const Out = std.ArrayList(u8);
const eq = std.ascii.eqlIgnoreCase;
const W = std.Io.Writer;

pub const Plot = struct { analysis: []const usize, names: []const []const u8, group: usize, line: usize };
pub const Source = enum { data, box, history };
pub const Spec = struct {
    input: proc.ProcInput,
    source: Source = .data,
    plots: []const Plot,
    id: []const usize = &.{},
    by_cols: []const usize = &.{},
    by_desc: []const bool = &.{},
    notsorted: bool = false,
};

/// One box: the OUTBOX= summary of a group.
pub const Box = struct { label: []const u8, n: usize, min: f64, q1: f64, median: f64, mean: f64, q3: f64, max: f64, std: f64 };

fn at(t: []const lex.Token, i: usize, tag: lex.Tag) bool {
    return i < t.len and t[i].tag == tag;
}
fn line(t: []const lex.Token, i: usize) usize {
    return if (i < t.len) t[i].line else if (t.len > 0) t[t.len - 1].line else 0;
}
fn invalid(cx: proc.ProcCtx, t: []const lex.Token, i: usize) diag.Error {
    return cx.diags.fail(error.ParseError, line(t, i), "PROC BOXPLOT: invalid statement or token {s}", .{if (i < t.len and t[i].text.len > 0) t[i].text else "<end or operator>"});
}
fn gap(cx: proc.ProcCtx, l: usize, comptime fmt: []const u8, args: anytype) diag.Error {
    return proc.failGap(cx.diags, l, "PROC BOXPLOT: " ++ fmt, args);
}
fn upper(a: A, s: []const u8) ![]const u8 {
    return std.ascii.allocUpperString(a, s);
}

/// PCTLDEF=5 (p.1416): np = j + g; g = 0 averages x(j), x(j+1); else x(j+1).
pub fn pctl5(sorted: []const f64, p: f64) f64 {
    const n: f64 = @floatFromInt(sorted.len);
    const np = n * p;
    const j = @floor(np);
    const k: usize = @intFromFloat(j);
    if (np - j == 0) {
        if (k == 0) return sorted[0];
        if (k >= sorted.len) return sorted[sorted.len - 1];
        return (sorted[k - 1] + sorted[k]) / 2;
    }
    return sorted[@min(k, sorted.len - 1)];
}

pub fn summarize(a: A, label: []const u8, values: []f64) !Box {
    std.mem.sort(f64, values, {}, std.sort.asc(f64));
    var sum: f64 = 0;
    for (values) |v| sum += v;
    const n: f64 = @floatFromInt(values.len);
    const mean = sum / n;
    var ss: f64 = 0;
    for (values) |v| ss += (v - mean) * (v - mean);
    _ = a;
    return .{ .label = label, .n = values.len, .min = values[0], .q1 = pctl5(values, 0.25), .median = pctl5(values, 0.5), .mean = mean, .q3 = pctl5(values, 0.75), .max = values[values.len - 1], .std = if (values.len > 1) @sqrt(ss / (n - 1)) else std.math.nan(f64) };
}

pub fn parse(cx: proc.ProcCtx, t: []const lex.Token) diag.Error!Spec {
    const a = cx.arena;
    var name: ?[]const u8 = null;
    var input_seen = false;
    var source: Source = .data;
    var i: usize = 2;
    while (i < t.len and !at(t, i, .semicolon) and !at(t, i, .eof)) {
        if (!at(t, i, .name)) return invalid(cx, t, i);
        const l = t[i].line;
        const w = t[i].text;
        if (!at(t, i + 1, .eq)) return invalid(cx, t, i);
        const is_input = eq(w, "data") or eq(w, "box") or eq(w, "history") or eq(w, "hist");
        if (!(is_input or eq(w, "annotate") or eq(w, "anno") or eq(w, "gout"))) return invalid(cx, t, i);
        const first = i + 2;
        if (!at(t, first, .name)) return invalid(cx, t, first);
        var member = t[first].text;
        var j = first + 1;
        if (at(t, j, .dot)) {
            if (!at(t, j + 1, .name)) return invalid(cx, t, j + 1);
            member = try std.fmt.allocPrint(a, "{s}.{s}", .{ t[first].text, t[j + 1].text });
            j += 2;
        }
        if (at(t, j, .lparen)) j = proc.skipParen(t, j);
        if (is_input) {
            // Verified: the first input data set option is used.
            if (input_seen) {
                try cx.diags.warn(l, "Ignoring second data set reference.", .{});
            } else {
                input_seen = true;
                source = if (eq(w, "data")) .data else if (eq(w, "box")) .box else .history;
                name = member;
            }
        } else if (eq(w, "gout") or eq(w, "annotate") or eq(w, "anno")) {
            // pp.1376-1377: traditional graphics only, ignored under ODS Graphics.
            if (!graphicsOn(cx)) return gap(cx, l, "the {s}= option of traditional graphics is not implemented", .{try upper(a, w)});
        }
        i = j;
    }
    if (!at(t, i, .semicolon)) return invalid(cx, t, i);
    const raw = (if (name) |n| cx.lib.find(n) else proc.lastDataset(cx.lib)) orelse return cx.diags.fail(error.ParseError, line(t, 0), "PROC BOXPLOT: input data set not found", .{});
    const input = try proc.procInputObs(a, raw, t, cx.diags);
    const ds = input.ds;
    // STAT-DATASET-001: BOXPLOT reads TYPE=BOXPLOT/CHARTSUM input (S154 Table
    // A.1). STAT-DATASET-002 (TYPE=BOXPLOT, p.10871; SAS 9.4 runs): BOX= of
    // TYPE=BOXPLOT reads silently; BOX= of another type and HISTORY= of a type
    // other than CHARTSUM warn and are read as the untyped layout; DATA= reads
    // typed data as raw observations without a message. Verified for
    // TYPE=BOXPLOT and TYPE=CORR only; every other type (CHARTSUM: STAT-
    // DATASET-003) stays loud.
    if (ds.ds_type) |ty| {
        if (!(eq(ty, "boxplot") or eq(ty, "corr"))) return gap(cx, line(t, 0), "TYPE={s} input data sets are not verified", .{ty});
        switch (source) {
            .data => {},
            .box => if (!eq(ty, "boxplot")) try cx.diags.warn(line(t, 0), "The TYPE designation of the BOX= data set is not BOXPLOT.", .{}),
            .history => try cx.diags.warn(line(t, 0), "The TYPE designation of the HISTORY= data set is not CHARTSUM.", .{}),
        }
    }

    var bys: by.Statements = .{};
    var id: std.ArrayList(usize) = .empty;
    var plot_list: std.ArrayList(Plot) = .empty;
    i += 1;
    while (i < t.len and !at(t, i, .eof)) {
        if (at(t, i, .semicolon)) {
            i += 1;
            continue;
        }
        var end = i;
        while (end < t.len and !at(t, end, .semicolon) and !at(t, end, .eof)) end += 1;
        if (!at(t, i, .name)) return invalid(cx, t, i);
        const word = t[i].text;
        const l = t[i].line;
        if (eq(word, "run") or eq(word, "quit")) {
            if (end != i + 1) return invalid(cx, t, i + 1);
        } else if (eq(word, "by")) {
            var j = i;
            try bys.read(a, t, &j);
        } else if (eq(word, "id")) {
            if (end == i + 1) return invalid(cx, t, i + 1);
            // ponytail: ID values label schematic outliers only (BOXSTYLE=,
            // a later ticket); the roles are validated, repeated statements kept.
            const body = t[i + 1 .. end];
            var j: usize = 0;
            while (j < body.len) {
                const cl = body[j].line;
                if (body[j].tag == .name and ds.indexOf(body[j].text) == null and !(j + 1 < body.len and (body[j + 1].tag == .minus or body[j + 1].tag == .colon)))
                    return cx.diags.fail(error.ParseError, cl, "Variable {s} not found.", .{try upper(a, body[j].text)});
                for (try lists.next(a, ds, body, &j, cx.diags)) |n| {
                    const ci = ds.indexOf(n) orelse return cx.diags.fail(error.ParseError, cl, "Variable {s} not found.", .{try upper(a, n)});
                    try id.append(a, ci);
                }
            }
        } else if (eq(word, "plot")) {
            try plot_list.append(a, try parsePlot(cx, ds, source, t[i + 1 .. end], l));
        } else if (eq(word, "inset") or eq(word, "insetgroup")) {
            return gap(cx, l, "the {s} statement is not implemented", .{try upper(a, word)});
        } else if (eq(word, "where")) {
            // Applied by procInputObs above.
        } else if (eq(word, "format") or eq(word, "label") or eq(word, "attrib")) {
            return gap(cx, l, "a {s} statement inside the step is not implemented", .{word});
        } else if (parser.isMidStepSkippable(word)) {
            try parser.noteUnexecuted(cx.diags, t[i..end]);
        } else return invalid(cx, t, i);
        i = end + 1;
    }
    if (plot_list.items.len == 0) return cx.diags.fail(error.ParseError, line(t, 0), "At least one chart statement must be given.", .{});
    const pb = try bys.resolve(a, ds, cx.diags);
    const cols = try a.alloc(usize, pb.names.len);
    for (pb.names, 0..) |n, k| cols[k] = ds.indexOf(n).?;
    return .{ .input = input, .source = source, .plots = plot_list.items, .id = id.items, .by_cols = cols, .by_desc = pb.desc, .notsorted = pb.notsorted };
}

fn column(cx: proc.ProcCtx, ds: *const Dataset, tok: lex.Token) diag.Error!usize {
    // Verified message (unknown PLOT variable).
    return ds.indexOf(tok.text) orelse cx.diags.fail(error.ParseError, tok.line, "The variable {s} is not in the DATA= data set.", .{try upper(cx.arena, tok.text)});
}

fn parsePlot(cx: proc.ProcCtx, ds: *const Dataset, source: Source, b: []const lex.Token, l: usize) diag.Error!Plot {
    const a = cx.arena;
    var analysis: std.ArrayList(usize) = .empty;
    var names: std.ArrayList([]const u8) = .empty;
    var i: usize = 0;
    if (at(b, 0, .lparen)) {
        i = 1;
        while (i < b.len and !at(b, i, .rparen)) : (i += 1) {
            if (!at(b, i, .name)) return cx.diags.fail(error.ParseError, line(b, i), "PROC BOXPLOT: invalid PLOT request", .{});
            try names.append(a, b[i].text);
            if (source == .data) try analysis.append(a, try column(cx, ds, b[i]));
        }
        if (!at(b, i, .rparen) or names.items.len == 0) return cx.diags.fail(error.ParseError, l, "PROC BOXPLOT: invalid PLOT request", .{});
        i += 1;
    } else if (at(b, 0, .name)) {
        try names.append(a, b[0].text);
        if (source == .data) try analysis.append(a, try column(cx, ds, b[0]));
        i = 1;
    } else return cx.diags.fail(error.ParseError, l, "PROC BOXPLOT: invalid PLOT request", .{});
    if (!at(b, i, .star) or !at(b, i + 1, .name)) return cx.diags.fail(error.ParseError, l, "PROC BOXPLOT: a PLOT request needs analysis-variable*group-variable", .{});
    const group = try column(cx, ds, b[i + 1]);
    i += 2;
    if (at(b, i, .lparen)) return gap(cx, l, "block variables in the PLOT statement are not implemented", .{});
    if (at(b, i, .eq)) return gap(cx, l, "the =symbol-variable of the PLOT statement is not implemented", .{});
    if (at(b, i, .slash)) {
        const o = if (i + 1 < b.len) b[i + 1].text else "";
        return gap(cx, l, "PLOT statement options (here {s}) are not implemented", .{try upper(a, o)});
    }
    if (i != b.len) return cx.diags.fail(error.ParseError, line(b, i), "PROC BOXPLOT: invalid PLOT request", .{});
    // Verified: a character analysis variable is an error.
    for (analysis.items) |ci| if (ds.columns.items[ci].type != .num)
        return cx.diags.fail(error.ParseError, l, "The variable {s} in the DATA= data set should be a numeric variable.", .{ds.columns.items[ci].name});
    return .{ .analysis = analysis.items, .names = names.items, .group = group, .line = l };
}

fn graphicsOn(cx: proc.ProcCtx) bool {
    const g = cx.graphics orelse return false;
    return g.enabled == true;
}

fn missing(v: Value) bool {
    return switch (v) {
        .num => |x| std.math.isNan(x),
        .str => |s| std.mem.trim(u8, s, " ").len == 0,
    };
}

fn groupLabel(a: A, info: anytype, v: Value) ![]const u8 {
    const text = if (info.format) |fmt| try format.apply(a, v, fmt) else try proc.cellText(a, v);
    return std.mem.trim(u8, text, " ");
}

pub const Chart = union(enum) { boxes: []const Box, unsorted, empty, failed, failed_quiet };

/// The boxes of one analysis variable over `rows` (one BY group).
pub fn chart(a: A, ds: *const Dataset, rows: []const []const Value, analysis: usize, group: usize) !Chart {
    var boxes: std.ArrayList(Box) = .empty;
    var values: std.ArrayList(f64) = .empty;
    var current: ?Value = null;
    var label: []const u8 = "";
    const info = ds.columns.items[group];
    for (rows) |row| {
        const g = row[group];
        if (missing(g)) continue;
        if (current) |c| {
            switch (proc.cmpValue(g, c)) {
                .eq => {},
                .lt => return .unsorted,
                .gt => {
                    if (values.items.len > 0) try boxes.append(a, try summarize(a, label, try values.toOwnedSlice(a)));
                    values = .empty;
                    current = g;
                    label = try groupLabel(a, info, g);
                },
            }
        } else {
            current = g;
            label = try groupLabel(a, info, g);
        }
        const y = row[analysis].num;
        if (!std.math.isNan(y)) try values.append(a, y);
    }
    if (values.items.len > 0) try boxes.append(a, try summarize(a, label, try values.toOwnedSlice(a)));
    if (boxes.items.len == 0) return .empty;
    return .{ .boxes = boxes.items };
}

/// p.1414: HISTORY= summary variable names are the analysis name (a 32-character
/// name: its first 16 and last 15 characters) plus the suffix.
pub fn summaryName(a: A, name: []const u8, suffix: u8) ![]const u8 {
    if (name.len >= 32) return std.fmt.allocPrint(a, "{s}{s}{c}", .{ name[0..16], name[name.len - 15 ..], suffix });
    return std.fmt.allocPrint(a, "{s}{c}", .{ name, suffix });
}

/// HISTORY= input: one observation per group with the L 1 M X 3 H S N
/// summary variables (pp.1413-1414). Verified: a missing X variable is an
/// ERROR naming it; a missing S variable a WARNING (no standard deviation);
/// repeated or decreasing group values the "not unique" ERROR; a missing
/// group value skips the observation (p.1416).
pub fn historyChart(cx: proc.ProcCtx, ds: *const Dataset, rows: []const []const Value, name: []const u8, group: usize, l: usize) diag.Error!Chart {
    const a = cx.arena;
    const suffixes = "X" ++ "L1M3HN";
    var cols: [7]usize = undefined;
    for (suffixes, 0..) |sfx, k| {
        const nm = try summaryName(a, name, sfx);
        cols[k] = ds.indexOf(nm) orelse {
            if (k == 0) {
                try cx.diags.recoverableErr(l, "No average variable {s} was found in the HISTORY= data set corresponding to the analysis variable prefix {s}.", .{ try upper(a, nm), try upper(a, name) });
                return .failed;
            }
            return gap(cx, l, "a HISTORY= data set without the summary variable {s} is not verified against SAS", .{nm});
        };
        if (ds.columns.items[cols[k]].type != .num) return gap(cx, l, "a character HISTORY= summary variable ({s}) is not verified", .{nm});
    }
    const std_name = try summaryName(a, name, 'S');
    const std_col = ds.indexOf(std_name);
    if (std_col == null) try cx.diags.warnStatus(l, "No standard deviation variable {s} was found in the HISTORY= data set corresponding to the process variable prefix {s}.", .{ std_name, name });
    var boxes: std.ArrayList(Box) = .empty;
    var previous: ?Value = null;
    const info = ds.columns.items[group];
    for (rows) |row| {
        const g = row[group];
        if (missing(g)) continue;
        if (previous) |pv| if (proc.cmpValue(g, pv) != .gt) return .unsorted;
        previous = g;
        var v: [7]f64 = undefined;
        for (cols, 0..) |ci, k| {
            v[k] = row[ci].num;
            if (std.math.isNan(v[k])) return gap(cx, l, "a missing group summary statistic in a HISTORY= data set is not verified against SAS", .{});
        }
        if (v[6] < 1 or v[6] != @trunc(v[6])) return gap(cx, l, "a HISTORY= group size that is not a positive integer is not verified", .{});
        try boxes.append(a, .{ .label = try groupLabel(a, info, g), .n = @intFromFloat(v[6]), .mean = v[0], .min = v[1], .q1 = v[2], .median = v[3], .q3 = v[4], .max = v[5], .std = if (std_col) |sc| row[sc].num else std.math.nan(f64) });
    }
    if (boxes.items.len == 0) return .empty;
    return .{ .boxes = boxes.items };
}

const box_types = [_][]const u8{ "N", "MIN", "Q1", "MEDIAN", "MEAN", "Q3", "MAX", "STDDEV" };
const outlier_types = [_][]const u8{ "LOW", "HIGH", "LOWHISKR", "HIWHISKR", "FARLOW", "FARHIGH" };

/// BOX= input: _VAR_ / _TYPE_ / _VALUE_ observations, consecutive per group
/// (pp.1412-1413, Table 32.9). Verified: no _VAR_ value matching the
/// analysis variable gives a WARNING and no chart; a group without one of
/// the required features gives the "Missing value(s) ..." WARNING and is
/// not drawn. Outlier and whisker features belong to the schematic styles
/// (STAT-BOXPLOT-006) and are a loud gap.
pub fn boxChart(cx: proc.ProcCtx, ds: *const Dataset, rows: []const []const Value, name: []const u8, group: usize, l: usize, member: []const u8) diag.Error!Chart {
    const a = cx.arena;
    const var_ci = ds.indexOf("_var_") orelse return gap(cx, l, "a BOX= data set without _VAR_ is not verified against SAS", .{});
    const type_ci = ds.indexOf("_type_") orelse return gap(cx, l, "a BOX= data set without _TYPE_ is not verified against SAS", .{});
    const value_ci = ds.indexOf("_value_") orelse return gap(cx, l, "a BOX= data set without _VALUE_ is not verified against SAS", .{});
    if (ds.columns.items[var_ci].type != .char or ds.columns.items[type_ci].type != .char or ds.columns.items[value_ci].type != .num) return gap(cx, l, "BOX= _VAR_/_TYPE_/_VALUE_ variable types are not as documented", .{});
    var boxes: std.ArrayList(Box) = .empty;
    var matched = false;
    var warned = false;
    var current: ?Value = null;
    var label: []const u8 = "";
    var have: [8]?f64 = @splat(null);
    const info = ds.columns.items[group];
    var r: usize = 0;
    while (r <= rows.len) : (r += 1) {
        const row: ?[]const Value = if (r < rows.len) rows[r] else null;
        if (row) |rw| {
            if (!eq(std.mem.trim(u8, rw[var_ci].str, " "), name)) continue;
            matched = true;
            if (missing(rw[group])) continue;
        }
        const boundary = if (row) |rw| (if (current) |c| proc.cmpValue(rw[group], c) != .eq else false) else current != null;
        if (boundary) {
            if (row) |rw| if (proc.cmpValue(rw[group], current.?) == .lt) return .unsorted;
            var complete = true;
            for (have[0..7]) |h| if (h == null or std.math.isNan(h.?)) {
                complete = false;
            };
            if (!complete) {
                if (!warned) try cx.diags.warnStatus(l, "Missing value(s) encountered for group summary statistic; observation(s) not processed.", .{});
                warned = true;
            } else {
                const n = have[0].?;
                if (n < 1 or n != @trunc(n)) return gap(cx, l, "a BOX= group size that is not a positive integer is not verified", .{});
                try boxes.append(a, .{ .label = label, .n = @intFromFloat(n), .min = have[1].?, .q1 = have[2].?, .median = have[3].?, .mean = have[4].?, .q3 = have[5].?, .max = have[6].?, .std = have[7] orelse std.math.nan(f64) });
            }
            have = @splat(null);
        }
        const rw = row orelse break;
        if (current == null or boundary) {
            current = rw[group];
            label = try groupLabel(a, info, rw[group]);
        }
        const ty = std.mem.trim(u8, rw[type_ci].str, " ");
        for (outlier_types) |o| if (eq(ty, o)) return gap(cx, l, "BOX= outlier and whisker features (_TYPE_={s}) belong to the schematic box styles (STAT-BOXPLOT-006)", .{o});
        const slot = for (box_types, 0..) |bt, k| {
            if (eq(ty, bt)) break k;
        } else return gap(cx, l, "the BOX= _TYPE_ value {s} is not verified", .{ty});
        if (have[slot] != null) return gap(cx, l, "a repeated BOX= _TYPE_ value within a group is not verified", .{});
        have[slot] = rw[value_ci].num;
    }
    if (!matched) {
        try cx.diags.warnStatus(l, "No match between the values of _VAR_ in {s} and one or more analysis variable names.", .{member});
        return .failed_quiet;
    }
    if (boxes.items.len == 0) return .empty;
    return .{ .boxes = boxes.items };
}

fn axisLabel(ds: *const Dataset, ci: usize) []const u8 {
    return ds.columns.items[ci].label orelse ds.columns.items[ci].name;
}

/// Default skeletal box plot: whiskers to MIN and MAX, box Q1..Q3, median
/// line and mean marker; every box statistic is kept as data attributes.
pub fn boxSvg(a: A, boxes: []const Box, response: []const u8, class: []const u8) ![]const u8 {
    var range: svg.Range = .{};
    for (boxes) |b| {
        range.add(b.min);
        range.add(b.max);
    }
    const bd: svg.Bounds = .{ .x = .{ .lo = 0, .hi = 1 }, .y = range.padded(), .top = 40, .bottom = 420 };
    var out: W.Allocating = .init(a);
    errdefer out.deinit();
    const w = &out.writer;
    try w.writeAll("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"760\" height=\"510\" viewBox=\"0 0 760 510\" role=\"img\" data-kind=\"boxplot\" data-boxstyle=\"skeletal\"><title>Box Plot of ");
    try svg.escaped(w, response);
    try w.writeAll("</title><rect width=\"100%\" height=\"100%\" fill=\"white\"/><style>text{font:12px system-ui,sans-serif;fill:#243447}.axes path{stroke:#7d8995;fill:none}.whisker,.median{stroke:#245e9b;stroke-width:1.4}.box{fill:#dae2ed;stroke:#555}.mean{fill:none;stroke:#245e9b}</style>");
    try w.print("<g class=\"axes\"><path d=\"M88 {d}V{d}H660\"/>", .{ bd.top, bd.bottom });
    for (0..6) |i| {
        const tt = @as(f64, @floatFromInt(i)) / 5;
        try svg.tick(a, w, bd, false, bd.y.at(tt), bd.y.at(tt));
    }
    try w.writeAll("</g><text x=\"374\" y=\"465\" text-anchor=\"middle\">");
    try svg.escaped(w, class);
    try w.writeAll("</text><text transform=\"translate(20 240) rotate(-90)\" text-anchor=\"middle\">");
    try svg.escaped(w, response);
    try w.writeAll("</text>");
    const count: f64 = @floatFromInt(boxes.len);
    const half = @min(@as(f64, 28), 200 / count);
    for (boxes, 0..) |s, i| {
        const x = bd.px((@as(f64, @floatFromInt(i)) + 0.5) / count);
        try w.print("<g class=\"box-group\" data-group=\"{d}\" data-n=\"{d}\" data-min=\"{d}\" data-q1=\"{d}\" data-median=\"{d}\" data-mean=\"{d}\" data-q3=\"{d}\" data-max=\"{d}\"><title>", .{ i, s.n, s.min, s.q1, s.median, s.mean, s.q3, s.max });
        try svg.escaped(w, s.label);
        try w.writeAll("</title>");
        try w.print("<line class=\"whisker\" x1=\"{d:.2}\" x2=\"{d:.2}\" y1=\"{d:.2}\" y2=\"{d:.2}\"/><line class=\"whisker\" x1=\"{d:.2}\" x2=\"{d:.2}\" y1=\"{d:.2}\" y2=\"{d:.2}\"/><line class=\"whisker\" x1=\"{d:.2}\" x2=\"{d:.2}\" y1=\"{d:.2}\" y2=\"{d:.2}\"/>", .{ x, x, bd.py(s.min), bd.py(s.max), x - half / 2, x + half / 2, bd.py(s.min), bd.py(s.min), x - half / 2, x + half / 2, bd.py(s.max), bd.py(s.max) });
        try w.print("<rect class=\"box\" x=\"{d:.2}\" y=\"{d:.2}\" width=\"{d:.2}\" height=\"{d:.2}\"/><line class=\"median\" x1=\"{d:.2}\" x2=\"{d:.2}\" y1=\"{d:.2}\" y2=\"{d:.2}\"/>", .{ x - half, bd.py(s.q3), 2 * half, bd.py(s.q1) - bd.py(s.q3), x - half, x + half, bd.py(s.median), bd.py(s.median) });
        const y = bd.py(s.mean);
        try w.print("<path class=\"mean\" d=\"M{d:.2} {d:.2}L{d:.2} {d:.2}L{d:.2} {d:.2}L{d:.2} {d:.2}Z\"/>", .{ x, y - 5, x + 5, y, x, y + 5, x - 5, y });
        try w.print("<text x=\"{d:.2}\" y=\"441\" text-anchor=\"middle\">", .{x});
        try svg.escaped(w, s.label);
        try w.writeAll("</text></g>");
    }
    try w.writeAll("</svg>\n");
    return out.written();
}

pub fn run(cx: proc.ProcCtx, out: *Out, t: []const lex.Token) diag.Error!void {
    _ = out;
    const a = cx.arena;
    const s = try parse(cx, t);
    const ds = s.input.ds;
    const l0 = line(t, 0);
    const upper_name = try upper(a, ds.name);
    const member = if (std.mem.indexOfScalar(u8, upper_name, '.') == null) try std.fmt.allocPrint(a, "WORK.{s}", .{upper_name}) else upper_name;
    // Verified: an empty data set gives this NOTE and no chart (rc 0).
    if (ds.rows.items.len == 0) {
        try cx.diags.note(l0, "No observations in data set {s}.", .{member});
        return;
    }
    if (!graphicsOn(cx)) return gap(cx, l0, "box plots without ODS Graphics (traditional graphics) are not implemented; use ODS GRAPHICS ON", .{});
    const session = cx.graphics.?;
    var queued_order: usize = 0;
    var sorted = true;
    const groups = try by.checkedSlices(a, ds, s.by_cols, s.by_desc, s.notsorted, cx.diags);
    const short = if (std.mem.lastIndexOfScalar(u8, upper_name, '.')) |k| upper_name[k + 1 ..] else upper_name;
    for (s.plots, 1..) |p, number| {
        try cx.diags.note(p.line, "Processing beginning for PLOT statement number {d}.", .{number});
        for (groups, 1..) |grp, gi| {
            const by_index: ?usize = if (s.by_cols.len > 0) gi else null;
            if (by_index != null) try cx.diags.note(p.line, "Processing started for the BY group {s}.", .{try byKeys(a, ds, grp.rep.?, s.by_cols)});
            for (p.names, 0..) |name_tok, k| {
                const name = if (s.source == .data) ds.columns.items[p.analysis[k]].name else name_tok;
                const result: Chart = switch (s.source) {
                    .data => try chart(a, ds, grp.rows, p.analysis[k], p.group),
                    .history => try historyChart(cx, ds, grp.rows, name, p.group, p.line),
                    .box => try boxChart(cx, ds, grp.rows, name, p.group, p.line, short),
                };
                switch (result) {
                    .unsorted => {
                        sorted = false;
                        if (s.source == .history)
                            try cx.diags.recoverableErr(p.line, "The values of the group variable {s} are not unique, or they are not sorted in increasing order.", .{ds.columns.items[p.group].name})
                        else {
                            try cx.diags.recoverableErr(p.line, "The values of the group variable {s} are not sorted in increasing order in the data set {s}.", .{ ds.columns.items[p.group].name, short });
                            try cx.diags.note(p.line, "Recommended practice is to sort the data by the group variable (within BY groups if any) with PROC SORT.", .{});
                        }
                        break;
                    },
                    .failed => {
                        sorted = false;
                        break;
                    },
                    .failed_quiet => {},
                    .empty => try cx.diags.warnStatus(p.line, "A chart has not been completed for {s} due to insufficient nonmissing data.", .{name}),
                    .boxes => |boxes| {
                        const response = if (s.source == .data) axisLabel(ds, p.analysis[k]) else name;
                        const bytes = boxSvg(a, boxes, response, axisLabel(ds, p.group)) catch return error.OutOfMemory;
                        const path = if (by_index) |bk| try std.fmt.allocPrint(a, "Boxplot.ByGroup{d}.{s}.Boxplot", .{ bk, name }) else try std.fmt.allocPrint(a, "Boxplot.{s}.Boxplot", .{name});
                        try plots.queue(session, queued_order, .{ .name = "Boxplot", .label = "Panel 1", .template = "Stat.Boxplot.Graphics.BoxPlot", .path = path, .kind = "boxplot" }, bytes);
                        queued_order += 1;
                    },
                }
            }
            if (by_index != null) try by.reportNote(a, cx.diags, ds, grp.rep.?, s.by_cols);
        }
    }
    // Verified for complete runs; after the unsorted-group ERROR SAS counts
    // the observations read up to the stop, which is not reproduced.
    if (sorted) try cx.diags.note(l0, "There were {d} observations read from the data set {s}.", .{ ds.rows.items.len, member });
}

fn byKeys(a: A, ds: *const Dataset, row: []const Value, cols: []const usize) ![]const u8 {
    var keys: std.ArrayList(u8) = .empty;
    for (cols, 0..) |ci, j| {
        const info = ds.columns.items[ci];
        const text = if (info.format) |fmt| try format.apply(a, row[ci], fmt) else try proc.cellText(a, row[ci]);
        if (j > 0) try keys.append(a, ' ');
        try keys.print(a, "{s}={s}", .{ info.name, std.mem.trim(u8, text, " ") });
    }
    return keys.items;
}

test {
    _ = @import("boxplot_tests.zig");
}
