//! PROC HPCANDISC declarations, roles and the default listing, SAS/STAT 15.4
//! Chapter 57 (PROC HPCANDISC statement pp.4483-4487, BY/CLASS p.4487, FREQ
//! pp.4487-4488, ID/VAR p.4488, WEIGHT pp.4488-4489, Missing Values p.4489)
//! (STAT-HPCANDISC-001).
//!
//! The statistics reuse the PROC CANDISC kernel (candisc.analyze) read-only;
//! the HP rules that differ live here: a WEIGHT of zero excludes the
//! observation (p.4489), the OUT= data set holds only the ID variables and the
//! canonical scores (p.4486, p.4491), and the listing has the HP layout
//! (Performance / Data Access Information, "Class Levels", a Class Level
//! Information table without a Variable Name column, 15-column coefficient
//! tables). Layout widths come from the SAS 9.4 / STAT 15.4 reference
//! listings of the chapter's fish example. Everything else the cited pages
//! define is a loud D-009 gap raised before any listing text.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const lex = @import("../lexer.zig");
const format = @import("../format.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Value = @import("../value.zig").Value;
const by = @import("by_groups.zig");
const varlist = @import("variable_lists.zig");
const hp = @import("hp_shared.zig");
const io = @import("../io.zig");
const cd = @import("candisc.zig");
const A = std.mem.Allocator;
const eq = std.ascii.eqlIgnoreCase;
const Out = std.ArrayList(u8);

pub const Spec = struct {
    base: cd.Spec,
    data_name: []const u8 = "",
    ids: []const usize = &.{},
    perf: hp.Performance = .{},
};

fn at(t: []const lex.Token, i: usize, tag: lex.Tag) bool {
    return i < t.len and t[i].tag == tag;
}
fn kw(t: []const lex.Token, i: usize, text: []const u8) bool {
    return at(t, i, .name) and eq(t[i].text, text);
}
fn lineOf(t: []const lex.Token, i: usize) usize {
    return if (i < t.len) t[i].line else if (t.len > 0) t[t.len - 1].line else 0;
}
fn invalid(cx: proc.ProcCtx, t: []const lex.Token, i: usize) diag.Error {
    return cx.diags.fail(error.ParseError, lineOf(t, i), "PROC HPCANDISC: invalid statement or token {s}", .{if (i < t.len) t[i].text else "<end>"});
}
fn user(cx: proc.ProcCtx, line: usize, comptime text: []const u8, args: anytype) diag.Error {
    return cx.diags.fail(error.ParseError, line, text, args);
}
fn gap(cx: proc.ProcCtx, line: usize, comptime text: []const u8, args: anytype) diag.Error {
    return proc.failGap(cx.diags, line, "PROC HPCANDISC: " ++ text, args);
}

fn dataName(a: A, t: []const lex.Token, i: *usize) !?[]const u8 {
    if (!at(t, i.*, .name)) return null;
    var name = t[i.*].text;
    i.* += 1;
    if (at(t, i.*, .dot) and at(t, i.* + 1, .name)) {
        name = try std.fmt.allocPrint(a, "{s}.{s}", .{ name, t[i.* + 1].text });
        i.* += 2;
    }
    return name;
}

/// Display options of Table 57.1 that later HPCANDISC tickets own.
const display_gaps = [_][]const u8{ "all", "anova", "bcorr", "bcov", "bsscp", "distance", "mahalanobis", "pcorr", "pcov", "psscp", "simple", "stdmean", "tcorr", "tcov", "tsscp", "wcorr", "wcov", "wsscp" };

fn column(cx: proc.ProcCtx, ds: *const Dataset, tok: lex.Token) diag.Error!usize {
    return ds.indexOf(tok.text) orelse user(cx, tok.line, "Variable {s} not found.", .{try std.ascii.allocUpperString(cx.arena, tok.text)});
}

fn twoLevel(a: A, name: []const u8) ![]const u8 {
    const upper = try std.ascii.allocUpperString(a, name);
    if (std.mem.indexOfScalar(u8, name, '.') == null) return std.fmt.allocPrint(a, "WORK.{s}", .{upper});
    return upper;
}

pub fn parse(cx: proc.ProcCtx, t: []const lex.Token) diag.Error!Spec {
    const a = cx.arena;
    var s: Spec = .{ .base = .{ .ds = undefined, .weight_positive = true } };
    var data: ?[]const u8 = null;
    var i: usize = 2;
    while (i < t.len and !at(t, i, .semicolon) and !at(t, i, .eof)) {
        if (!at(t, i, .name)) return invalid(cx, t, i);
        const word = t[i].text;
        const valued = at(t, i + 1, .eq);
        if (eq(word, "data") and valued) {
            i += 2;
            data = (try dataName(a, t, &i)) orelse return invalid(cx, t, i);
            if (at(t, i, .lparen)) {
                // Data set options are applied by procInput from the PROC tokens.
                var depth: usize = 0;
                while (i < t.len) : (i += 1) {
                    if (at(t, i, .lparen)) depth += 1;
                    if (at(t, i, .rparen)) {
                        depth -= 1;
                        if (depth == 0) break;
                    }
                }
                i += 1;
            }
        } else if (eq(word, "out") and valued) {
            i += 2;
            s.base.out = (try dataName(a, t, &i)) orelse return invalid(cx, t, i);
            if (at(t, i, .lparen)) return gap(cx, t[i].line, "data set options on OUT= are not implemented (STAT-HPCANDISC-004)", .{});
        } else if (eq(word, "outstat") and valued) {
            return gap(cx, t[i].line, "OUTSTAT= is not implemented (STAT-HPCANDISC-004)", .{});
        } else if (eq(word, "ncan") and valued) {
            var j = i + 2;
            const negative = at(t, j, .minus);
            if (negative) j += 1;
            if (!at(t, j, .number)) return invalid(cx, t, j);
            const x = std.fmt.parseFloat(f64, t[j].text) catch return invalid(cx, t, j);
            if (negative or x == 0) return gap(cx, t[i].line, "NCAN= zero or negative (canonical analysis suppressed) is not implemented (STAT-HPCANDISC-003)", .{});
            if (x != @floor(x)) return invalid(cx, t, j);
            s.base.ncan = @intFromFloat(x);
            i = j + 1;
        } else if (eq(word, "prefix") and valued) {
            if (!at(t, i + 2, .name)) return invalid(cx, t, i + 2);
            s.base.prefix = t[i + 2].text;
            if (s.base.prefix.len > 30) return gap(cx, t[i + 2].line, "a PREFIX= truncated to fit 32 characters is not verified", .{});
            i += 3;
        } else if (eq(word, "singular") and valued) {
            return gap(cx, t[i].line, "SINGULAR= is not implemented (STAT-HPCANDISC-003)", .{});
        } else if (eq(word, "noprint")) {
            s.base.noprint = true;
            i += 1;
        } else if (eq(word, "short")) {
            s.base.short = true;
            i += 1;
        } else {
            for (display_gaps) |g| if (eq(word, g)) return gap(cx, t[i].line, "the {s} option is not implemented (STAT-HPCANDISC-005)", .{word});
            return invalid(cx, t, i);
        }
    }
    if (!at(t, i, .semicolon)) return invalid(cx, t, i);
    // p.4485: without DATA= the most recently created data set is used.
    const name = data orelse return gap(cx, lineOf(t, 0), "DATA= omitted (most recently created data set) is not implemented", .{});
    const raw = cx.lib.find(name) orelse return user(cx, lineOf(t, 0), "File {s} does not exist.", .{try std.ascii.allocUpperString(a, name)});
    s.data_name = try twoLevel(a, name);
    s.base.ds = try proc.procInput(a, raw, t[0..@min(t.len, i + 1)], cx.diags);
    // p.4485: "The data set can only be an ordinary SAS data set (raw data)."
    if (s.base.ds.ds_type) |ty| return gap(cx, lineOf(t, 0), "TYPE={s} input data sets are not verified", .{ty});
    const ds = s.base.ds;

    var bys: ?by.Statements = null;
    var class: ?usize = null;
    var var_names: ?std.ArrayList([]const u8) = null;
    var ids: std.ArrayList(usize) = .empty;
    var freq_seen = false;
    var weight_seen = false;
    i += 1;
    while (i < t.len and !at(t, i, .eof)) {
        if (at(t, i, .semicolon)) {
            i += 1;
            continue;
        }
        var end = i;
        while (end < t.len and !at(t, end, .semicolon) and !at(t, end, .eof)) end += 1;
        if (!at(t, end, .semicolon)) return invalid(cx, t, i);
        if (kw(t, i, "class")) {
            if (end != i + 2 or !at(t, i + 1, .name)) return user(cx, lineOf(t, i + 2), "Expecting ;.", .{});
            // SAS 9.4 / STAT 15.4 (invented data): a second CLASS statement is an error.
            if (class != null) return user(cx, t[i].line, "Only one CLASS statement can be specified.", .{});
            class = try column(cx, ds, t[i + 1]);
        } else if (kw(t, i, "var")) {
            if (var_names != null) return user(cx, t[i].line, "Only one VAR statement can be specified.", .{});
            var names: std.ArrayList([]const u8) = .empty;
            try varlist.append(a, ds, t[i + 1 .. end], &names, cx.diags);
            if (names.items.len == 0) return invalid(cx, t, end);
            var_names = names;
        } else if (kw(t, i, "id")) {
            var names: std.ArrayList([]const u8) = .empty;
            try varlist.append(a, ds, t[i + 1 .. end], &names, cx.diags);
            if (names.items.len == 0) return invalid(cx, t, end);
            for (names.items) |n| {
                const c = ds.indexOf(n) orelse return user(cx, t[i].line, "Variable {s} not found.", .{try std.ascii.allocUpperString(a, n)});
                if (std.mem.indexOfScalar(usize, ids.items, c) == null) try ids.append(a, c);
            }
        } else if (kw(t, i, "by")) {
            // "If you specify more than one BY statement, only the last one
            // specified is used" (p.4487).
            var fresh: by.Statements = .{};
            var j = i;
            try fresh.read(a, t, &j);
            bys = fresh;
        } else if (kw(t, i, "freq")) {
            if (freq_seen) return gap(cx, t[i].line, "more than one FREQ statement is not verified", .{});
            freq_seen = true;
            if (end != i + 2 or !at(t, i + 1, .name)) return invalid(cx, t, if (end == i + 1) end else i + 2);
            const c = try column(cx, ds, t[i + 1]);
            if (ds.columns.items[c].type != .num) return user(cx, t[i + 1].line, "Variable {s} in list does not match type prescribed for this list.", .{t[i + 1].text});
            s.base.freq = c;
        } else if (kw(t, i, "weight")) {
            if (weight_seen) return gap(cx, t[i].line, "more than one WEIGHT statement is not verified", .{});
            weight_seen = true;
            if (end != i + 2 or !at(t, i + 1, .name)) return invalid(cx, t, if (end == i + 1) end else i + 2);
            const c = try column(cx, ds, t[i + 1]);
            if (ds.columns.items[c].type != .num) return user(cx, t[i + 1].line, "Variable {s} in list does not match type prescribed for this list.", .{t[i + 1].text});
            s.base.weight = c;
        } else if (kw(t, i, "performance")) {
            try hp.parsePerformance(cx.diags, "HPCANDISC", t, i, end, &s.perf);
        } else if (kw(t, i, "run") or kw(t, i, "quit") or kw(t, i, "where") or (at(t, i, .name) and @import("../parser.zig").isMidStepSkippable(t[i].text))) {
            // Step boundaries; WHERE is applied by procInput; mid-step global
            // statements (ODS, TITLE, OPTIONS) were executed before the step.
        } else return invalid(cx, t, i);
        i = end + 1;
    }
    if (bys) |b| {
        const resolved = try b.resolve(a, ds, cx.diags);
        const cols = try a.alloc(usize, resolved.names.len);
        for (resolved.names, cols) |n, *c| c.* = ds.indexOf(n).?;
        s.base.by_cols = cols;
        s.base.by_desc = resolved.desc;
        s.base.notsorted = resolved.notsorted;
    }
    s.ids = ids.items;
    // p.4483: "a single CLASS statement [is] required".
    s.base.class = class orelse return user(cx, lineOf(t, 0), "A CLASS statement must be specified.", .{});
    // p.4487: levels are the formatted values; only unformatted levels are verified.
    if (ds.columns.items[s.base.class].format != null) return gap(cx, lineOf(t, 0), "a formatted CLASS variable is not implemented", .{});
    var vars: std.ArrayList(usize) = .empty;
    if (var_names) |names| {
        for (names.items) |n| {
            const c = ds.indexOf(n) orelse return user(cx, lineOf(t, 0), "Variable {s} not found.", .{try std.ascii.allocUpperString(a, n)});
            if (ds.columns.items[c].type != .num) return user(cx, lineOf(t, 0), "Variable {s} in list does not match type prescribed for this list.", .{n});
            if (std.mem.indexOfScalar(usize, vars.items, c) != null) return gap(cx, lineOf(t, 0), "a variable listed twice in the VAR statement is not verified", .{});
            try vars.append(a, c);
        }
    } else {
        // p.4488: "the analysis includes all numeric variables that are not
        // listed in other statements".
        for (ds.columns.items, 0..) |col, c| {
            if (col.type != .num or c == s.base.class or c == s.base.freq or c == s.base.weight) continue;
            if (std.mem.indexOfScalar(usize, s.base.by_cols, c) != null) continue;
            if (std.mem.indexOfScalar(usize, s.ids, c) != null) continue;
            try vars.append(a, c);
        }
    }
    if (vars.items.len == 0) return gap(cx, lineOf(t, 0), "an analysis without quantitative variables is not verified", .{});
    if (vars.items.len > 16) return gap(cx, lineOf(t, 0), "more than 16 quantitative variables are not implemented", .{});
    if (std.mem.indexOfScalar(usize, vars.items, s.base.class) != null) return gap(cx, lineOf(t, 0), "the CLASS variable in the VAR list is not verified", .{});
    if (s.base.freq != null and s.base.weight != null) return gap(cx, lineOf(t, 0), "FREQ and WEIGHT statements together are not verified against SAS output", .{});
    s.base.vars = vars.items;
    return s;
}

// ── Listing ─────────────────────────────────────────────────────────────────

const pad = cd.pad;
const fixed = cd.fixed;
const centered = cd.centered;

fn fmt(a: A, x: f64, spec: []const u8) ![]const u8 {
    return cd.fmt(a, x, spec);
}

fn accepts(cx: proc.ProcCtx, name: []const u8) bool {
    const l = cx.listing orelse return true;
    var buf: [96]u8 = undefined;
    const path = std.fmt.bufPrint(&buf, "HPCandisc.{s}", .{name}) catch return true;
    return l.accepts(path);
}

/// Data Access Information with the input row and, with OUT=, the output row
/// (reference listing: the Role column widens to "Output").
fn dataAccess(a: A, out: *Out, input: []const u8, output: ?[]const u8) !void {
    var dw: usize = @max(4, input.len);
    if (output) |o| dw = @max(dw, o.len);
    const rw: usize = if (output != null) 6 else 5;
    const width = dw + 4 + 6 + 4 + rw + 4 + 9;
    const head = "Data Access Information";
    try out.appendNTimes(a, ' ', (width - head.len) / 2);
    try out.appendSlice(a, head ++ "\n \n");
    try pad(a, out, "Data", dw, true);
    try out.appendSlice(a, "    Engine    ");
    try pad(a, out, "Role", rw, true);
    try out.appendSlice(a, "    Path\n\n");
    const rows = [_]struct { ?[]const u8, []const u8 }{ .{ input, "Input" }, .{ output, "Output" } };
    for (rows) |row| if (row[0]) |name| {
        try pad(a, out, name, dw, true);
        try out.appendSlice(a, "    V9        ");
        try pad(a, out, row[1], rw, true);
        try out.appendSlice(a, "    On Client\n");
    };
}

fn counts(a: A, out: *Out, r: cd.Result) !void {
    const c = r.levels.len;
    const n: f64 = r.nfreq;
    const left = [_]struct { []const u8, f64 }{ .{ "Total Sample Size", n }, .{ "Variables", @floatFromInt(r.p) }, .{ "Class Levels", @floatFromInt(c) } };
    const right = [_]struct { []const u8, f64 }{ .{ "DF Total", n - 1 }, .{ "DF Within Classes", n - @as(f64, @floatFromInt(c)) }, .{ "DF Between Classes", @floatFromInt(c - 1) } };
    for (left, right) |l, rr| {
        try pad(a, out, l[0], 17, true);
        try pad(a, out, try fmt(a, l[1], "best12."), 12, false);
        try out.appendNTimes(a, ' ', 4);
        try pad(a, out, rr[0], 18, true);
        try pad(a, out, try fmt(a, rr[1], "best12."), 12, false);
        try out.append(a, '\n');
    }
}

/// The "Read" sums of the reference listings (invented data, SAS 9.4): over
/// EVERY observation, a FREQ value truncated and counted 0 when below 1 or
/// missing; a WEIGHT value counted 0 when nonpositive or missing.
fn readSums(s: cd.Spec, rows: []const []const Value) [2]f64 {
    var f_read: f64 = 0;
    var w_read: f64 = 0;
    for (rows) |row| {
        if (s.freq) |fc| {
            const x = row[fc].num;
            if (!std.math.isNan(x) and x >= 1) f_read += @trunc(x);
        }
        if (s.weight) |wc| {
            const x = row[wc].num;
            if (!std.math.isNan(x) and x > 0) w_read += x;
        }
    }
    return .{ f_read, w_read };
}

fn nobs(a: A, out: *Out, s: cd.Spec, r: cd.Result, sums: [2]f64) !void {
    var rows: std.ArrayList(struct { []const u8, f64 }) = .empty;
    try rows.append(a, .{ "Number of Observations Read", @floatFromInt(r.n_read) });
    try rows.append(a, .{ "Number of Observations Used", @floatFromInt(r.n_used) });
    if (s.freq != null) {
        try rows.append(a, .{ "Sum of Frequencies Read", sums[0] });
        try rows.append(a, .{ "Sum of Frequencies Used", r.freq_used });
    }
    if (s.weight != null) {
        try rows.append(a, .{ "Sum of Weights Read", sums[1] });
        try rows.append(a, .{ "Sum of Weights Used", r.wt_used });
    }
    for (rows.items) |row| {
        const v = try fmt(a, row[1], "best12.");
        try pad(a, out, row[0], 42 - v.len, true);
        try out.appendSlice(a, v);
        try out.append(a, '\n');
    }
}

fn levelWidth(s: cd.Spec, r: cd.Result) usize {
    var w: usize = s.ds.columns.items[s.class].name.len;
    for (r.levels) |l| w = @max(w, l.text.len);
    return w;
}

fn levelsTable(a: A, out: *Out, s: cd.Spec, r: cd.Result) !void {
    const w = levelWidth(s, r);
    try centered(a, out, "Class Level Information", w + 13 + 15 + 15);
    try out.appendSlice(a, " \n");
    try pad(a, out, s.ds.columns.items[s.class].name, w, true);
    try pad(a, out, "Frequency", 13, false);
    try pad(a, out, "Weight", 15, false);
    try pad(a, out, "Proportion", 15, false);
    try out.appendSlice(a, "\n\n");
    for (r.levels) |l| {
        try pad(a, out, l.text, w, true);
        try pad(a, out, try fmt(a, l.freq, "best12."), 13, false);
        try pad(a, out, try fixed(a, l.weight, 5), 15, false);
        try pad(a, out, try fixed(a, l.freq / r.nfreq, 5), 15, false);
        try out.append(a, '\n');
    }
}

fn multStat(a: A, out: *Out, r: cd.Result) !void {
    const st = r.stats;
    const exact = st.s == 1;
    try centered(a, out, if (exact) "Multivariate Statistics and Exact F Statistics" else "Multivariate Statistics and F Approximations", 79);
    try out.appendSlice(a, " \n");
    try centered(a, out, try std.fmt.allocPrint(a, "S={d}  M={s}  N={s}", .{ st.s, try fmt(a, st.m, "best12."), try fmt(a, st.n, "best12.") }), 79);
    try out.appendSlice(a, " \nStatistic                        Value    F Value    Num DF    Den DF    Pr > F\n\n");
    const names = [_][]const u8{ "Wilks' Lambda", "Pillai's Trace", "Hotelling-Lawley Trace", "Roy's Greatest Root" };
    for (names, st.statistics) |name, row| {
        try pad(a, out, name, 22, true);
        try pad(a, out, try fixed(a, row.value, 6), 16, false);
        try pad(a, out, try fixed(a, row.f, 2), 11, false);
        try pad(a, out, try fmt(a, row.numerator_df, "best6."), 10, false);
        try pad(a, out, try fmt(a, row.denominator_df, "best6."), 10, false);
        try pad(a, out, try cd.pvalue(a, row.probability), 10, false);
        try out.append(a, '\n');
    }
    if (!exact) {
        try out.append(a, '\n');
        try centered(a, out, "NOTE: F Statistic for Roy's Greatest Root is an upper bound.", 79);
        if (st.statistics[0].inference == .exact_f) try centered(a, out, "NOTE: F Statistic for Wilks' Lambda is exact.", 79);
    }
}

/// ponytail: the coefficient cells. The reference listing prints 5 decimals
/// except that a value below 1E-3 in magnitude keeps 5 significant digits
/// (-0.00064851); the template's format is not documented, so any other
/// magnitude the reference does not show is reported as a gap by `cellsKnown`.
fn cell(a: A, x: f64) ![]const u8 {
    if (std.math.isNan(x)) return ".";
    const ax = @abs(x);
    if (ax != 0 and ax < 1e-3) {
        const e: i32 = @intFromFloat(@floor(std.math.log10(ax)));
        return fixed(a, x, @intCast(4 - e));
    }
    return fixed(a, x, 5);
}

/// Magnitudes the reference listings show: [1E-4, 1E-3) and [1E-3, 100).
fn cellsKnown(values: []const f64) bool {
    for (values) |v| {
        const ax = @abs(v);
        if (!(ax >= 1e-4 and ax < 100)) return false;
    }
    return true;
}

fn canHeader(a: A, out: *Out, s: cd.Spec, first: []const u8, w: usize, ncan: usize) !void {
    try pad(a, out, first, w, true);
    for (0..ncan) |k| try pad(a, out, try std.fmt.allocPrint(a, "{s}{d}", .{ s.prefix, k + 1 }), 15, false);
    try out.appendSlice(a, "\n\n");
}

fn page(a: A, cx: proc.ProcCtx, out: *Out, s: cd.Spec, rep: ?[]const Value) !void {
    if (cx.listing_titles) |titles| try titles.emitTitles(a, out);
    if (s.by_cols.len > 0) if (rep) |row| {
        var line: Out = .empty;
        try by.appendLine(a, &line, s.ds, row, s.by_cols);
        if (line.items.len > 0) {
            try out.append(a, '\n');
            try out.appendSlice(a, std.mem.trimStart(u8, line.items[1..], " "));
        }
    };
    try out.appendSlice(a, "\nThe HPCANDISC Procedure\n\n");
}

fn closePage(a: A, cx: proc.ProcCtx, out: *Out) !void {
    if (cx.listing_titles) |titles| try titles.emitFootnotes(a, out);
}

const Group = struct { r: cd.Result, rep: ?[]const Value };

/// Raw coefficients and class means, or a gap when a value lies outside the
/// magnitudes whose cell format the reference verifies.
fn coefPage(a: A, cx: proc.ProcCtx, pg: *Out, s: cd.Spec, r: cd.Result, ncan: usize) !void {
    const p = r.p;
    const raw = r.raw[0 .. p * ncan];
    const means = try a.alloc(f64, r.levels.len * ncan);
    for (r.levels, 0..) |l, li| for (0..ncan) |k| {
        var z: f64 = 0;
        for (0..p) |j| z += (l.mean[j] - r.grand[j]) * r.raw[k * p + j];
        means[li * ncan + k] = z;
    };
    const want_raw = accepts(cx, "CanonicalAnalysis.RawCoef");
    const want_means = accepts(cx, "CanonicalAnalysis.CanonicalMeans");
    if ((want_raw and !cellsKnown(raw)) or (want_means and !cellsKnown(means)))
        return gap(cx, 0, "a canonical coefficient or class mean outside the magnitudes verified against SAS output (1E-4 to 100) is not implemented (STAT-HPCANDISC-005)", .{});
    if (want_raw) {
        const w = cd.varWidth(s);
        if (w + 15 * ncan < 26) return gap(cx, 0, "a Raw Canonical Coefficients table narrower than its title is not verified against SAS output", .{});
        try centered(a, pg, "Raw Canonical Coefficients", w + 15 * ncan);
        try pg.appendSlice(a, " \n");
        try canHeader(a, pg, s, "Variable", w, ncan);
        for (s.vars, 0..) |c, j| {
            try pad(a, pg, s.ds.columns.items[c].name, w, true);
            for (0..ncan) |k| try pad(a, pg, try cell(a, raw[k * p + j]), 15, false);
            try pg.append(a, '\n');
        }
    }
    if (want_means) {
        if (pg.items.len > 0) try pg.appendSlice(a, "\n\n");
        const w = levelWidth(s, r);
        const tw = w + 15 * ncan;
        const title = "Class Means on Canonical Variables";
        if (title.len <= tw) {
            try centered(a, pg, title, tw);
        } else if (tw >= 24) {
            // Reference (invented data, width 31): the title wraps after "Canonical".
            try centered(a, pg, "Class Means on Canonical", tw);
            try centered(a, pg, "Variables", tw);
        } else return gap(cx, 0, "a Class Means table narrower than its wrapped title is not verified against SAS output", .{});
        try pg.appendSlice(a, " \n");
        try canHeader(a, pg, s, s.ds.columns.items[s.class].name, w, ncan);
        for (r.levels, 0..) |l, li| {
            try pad(a, pg, l.text, w, true);
            for (0..ncan) |k| try pad(a, pg, try cell(a, means[li * ncan + k]), 15, false);
            try pg.append(a, '\n');
        }
    }
}

/// Every listing page of one analysis (BY group), built before anything is
/// written so a gap leaves no partial listing.
fn groupPages(a: A, cx: proc.ProcCtx, s: cd.Spec, r: cd.Result, rows: []const []const Value) ![5]Out {
    var pages: [5]Out = .{ .empty, .empty, .empty, .empty, .empty };
    const ncan = @min(s.ncan orelse r.ncomp, r.ncomp);
    if (accepts(cx, "Counts")) try counts(a, &pages[0], r);
    if (accepts(cx, "NObs")) {
        if (pages[0].items.len > 0) try pages[0].appendSlice(a, "\n\n");
        try nobs(a, &pages[0], s, r, readSums(s, rows));
    }
    if (accepts(cx, "ClassLevels")) {
        if (pages[0].items.len > 0) try pages[0].appendSlice(a, "\n\n");
        try levelsTable(a, &pages[0], s, r);
    }
    if (accepts(cx, "MultStat")) try multStat(a, &pages[1], r);
    if (accepts(cx, "CanonicalAnalysis.CanCorr")) {
        // The one-panel CanCorr table is 158 columns wide; SAS splits it into
        // two panels at a narrower line size (default-LS SAS run), which is
        // not implemented.
        const ls: usize = if (io.global_linesize == 0) 132 else io.global_linesize;
        if (ls < 158) return gap(cx, 0, "the canonical correlation table at LINESIZE={d} (split into panels below 158 columns) is not implemented (STAT-HPCANDISC-005)", .{ls});
        try cd.canCorr(a, &pages[2], r);
    }
    if (!s.short) {
        // ponytail: the structure and standardized-coefficient tables
        // (TStruc, BStruc, PStruc, TCoef, PCoef) are not verified in the HP
        // layout; the reference excludes them, so they must be excluded.
        const structs = [_]struct { []const u8, []const u8, []const f64 }{
            .{ "TStruc", "Total Canonical Structure", r.t },
            .{ "BStruc", "Between Canonical Structure", r.h },
            .{ "PStruc", "Pooled Within Canonical Structure", r.e },
        };
        const w = cd.varWidth(s);
        for (structs) |st| if (accepts(cx, try std.fmt.allocPrint(a, "CanonicalAnalysis.{s}", .{st[0]}))) {
            // A title wider than the table wraps in the reference; only the
            // unwrapped form is verified.
            if (st[1].len > w + 15 * ncan) return gap(cx, 0, "the {s} table narrower than its title is not verified against SAS output", .{st[0]});
            const v = try cd.structure(a, r, st[2], ncan);
            if (pages[3].items.len > 0) try pages[3].appendSlice(a, "\n\n");
            try centered(a, &pages[3], st[1], w + 15 * ncan);
            try pages[3].appendSlice(a, " \n");
            try canHeader(a, &pages[3], s, "Variable", w, ncan);
            for (s.vars, 0..) |c, j| {
                try pad(a, &pages[3], s.ds.columns.items[c].name, w, true);
                for (0..ncan) |k| try pad(a, &pages[3], try fixed(a, v[k * r.p + j], 5), 15, false);
                try pages[3].append(a, '\n');
            }
        };
        const unverified = [_][]const u8{ "TCoef", "PCoef" };
        for (unverified) |name| {
            const path = try std.fmt.allocPrint(a, "CanonicalAnalysis.{s}", .{name});
            if (accepts(cx, path)) return gap(cx, 0, "the {s} table is not implemented in the HPCANDISC layout; exclude it with ODS EXCLUDE (STAT-HPCANDISC-005)", .{name});
        }
        try coefPage(a, cx, &pages[4], s, r, ncan);
    }
    return pages;
}

fn warnings(cx: proc.ProcCtx, r: cd.Result) !void {
    if (r.n_missing_vars > 0) try cx.diags.warnStatus(0, "{d} observations in DATA= data set or BY group will not be included in the analysis due to missing values.", .{r.n_missing_vars});
    if (r.n_missing_class > 0) try cx.diags.warnStatus(0, "{d} observations in DATA= data set or BY group are excluded from the development of the classification criterion due to missing values on CLASS variable.", .{r.n_missing_class});
    if (r.n_invalid > 0) try cx.diags.warnStatus(0, "{d} observations excluded due to invalid WEIGHT or FREQ variable values.", .{r.n_invalid});
    const excluded = r.n_missing_vars + r.n_missing_class + r.n_invalid;
    if (excluded > 0) try cx.diags.warnStatus(0, "A total of {d} of the {d} observations in the DATA= data set were excluded (frequency sum = {s}).", .{ excluded, r.n_read, std.mem.trim(u8, try format.apply(cx.arena, .{ .num = r.freq_used }, "best12."), " ") });
    for (r.levels) |l| if (l.freq == 1) return gap(cx, 0, "a CLASS level with a single observation is not verified against SAS output", .{});
}

pub fn run(cx: proc.ProcCtx, out: *Out, t: []const lex.Token) diag.Error!void {
    const a = cx.arena;
    const spec = try parse(cx, t);
    const s = spec.base;
    if (s.ds.rows.items.len == 0) {
        // SAS 9.4 / STAT 15.4 (invented data): the single-machine note, the
        // Performance and Data Access tables, then the error; no OUT= data set.
        if (s.by_cols.len > 0) return gap(cx, 0, "an empty input data set with a BY statement is not verified against SAS output", .{});
        if (s.out != null) return gap(cx, 0, "OUT= for an empty input data set is not verified against SAS output", .{});
        try hp.noteSingleMachine(cx.diags, "HPCANDISC");
        if (!s.noprint) {
            var head: Out = .empty;
            if (accepts(cx, "PerformanceInfo")) try hp.performanceInfo(a, &head);
            if (accepts(cx, "DataAccessInfo")) try dataAccess(a, &head, spec.data_name, null);
            if (head.items.len > 0) {
                try page(a, cx, out, s, null);
                try out.appendSlice(a, head.items);
                try closePage(a, cx, out);
            }
        }
        return user(cx, 0, "No observations in DATA= data set or BY group.", .{});
    }
    const slices = try by.checkedSlices(a, s.ds, s.by_cols, s.by_desc, s.notsorted, cx.diags);
    const groups = try a.alloc(Group, slices.len);
    for (slices, groups) |slice, *g| {
        g.rep = slice.rep;
        g.r = cd.analyze(a, s, slice.rows) catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            error.Empty => return gap(cx, 0, "a BY group or data set without usable observations is not verified", .{}),
            error.OneLevel => return gap(cx, 0, "a CLASS variable with fewer than two levels is not verified", .{}),
            error.NoDf => return gap(cx, 0, "an analysis without within-class degrees of freedom is not verified", .{}),
            error.Singular => return gap(cx, 0, "a singular within-class SSCP matrix is not implemented", .{}),
        };
    }
    // Build every page first so a gap prints nothing.
    const all = try a.alloc([5]Out, groups.len);
    for (groups, all, slices) |g, *pg, slice| pg.* = if (s.noprint) .{ .empty, .empty, .empty, .empty, .empty } else try groupPages(a, cx, s, g.r, slice.rows);
    var out_name: ?[]const u8 = null;
    if (s.out) |member| {
        out_name = try twoLevel(a, member);
        for (0..if (s.ncan) |n| @min(n, s.vars.len) else s.vars.len) |k| {
            const name = try std.fmt.allocPrint(a, "{s}{d}", .{ s.prefix, k + 1 });
            for (spec.ids) |c| if (eq(s.ds.columns.items[c].name, name)) return gap(cx, 0, "an ID variable named like canonical variable {s} is not verified", .{name});
        }
    }
    try hp.noteSingleMachine(cx.diags, "HPCANDISC");
    for (groups) |g| try warnings(cx, g.r);
    if (!s.noprint) {
        // Page 1: Performance and Data Access Information; without BY the
        // first analysis page continues it (reference listings).
        var head: Out = .empty;
        if (accepts(cx, "PerformanceInfo")) try hp.performanceInfo(a, &head);
        if (accepts(cx, "DataAccessInfo")) try dataAccess(a, &head, spec.data_name, out_name);
        for (groups, all, 0..) |g, *pages, gi| {
            // ponytail: from the second BY group on, the reference listing
            // (two BY groups, SAS 9.4) prints MultStat on the group's first
            // page instead of starting a new one; calibrated, not documented.
            if (gi > 0 and pages[0].items.len > 0 and pages[1].items.len > 0) {
                try pages[0].appendSlice(a, "\n\n");
                try pages[0].appendSlice(a, pages[1].items);
                pages[1] = .empty;
            }
            for (pages.*, 0..) |pg, k| {
                if (k == 0 and gi == 0 and s.by_cols.len == 0) {
                    if (head.items.len == 0 and pg.items.len == 0) continue;
                    try page(a, cx, out, s, null);
                    try out.appendSlice(a, head.items);
                    if (head.items.len > 0 and pg.items.len > 0) try out.appendSlice(a, "\n\n");
                    try out.appendSlice(a, pg.items);
                    try closePage(a, cx, out);
                    continue;
                }
                if (k == 0 and gi == 0 and head.items.len > 0) {
                    try page(a, cx, out, s, null);
                    try out.appendSlice(a, head.items);
                    try closePage(a, cx, out);
                }
                if (pg.items.len == 0) continue;
                try page(a, cx, out, s, g.rep);
                try out.appendSlice(a, pg.items);
                try closePage(a, cx, out);
            }
        }
    }
    if (s.out) |member| try writeOut(cx, spec, slices, groups, member, out_name.?);
}

/// OUT= (p.4486, p.4491): the ID variables and the canonical scores, one row
/// per input observation; without NCAN= v score variables of which the last
/// v-(c-1) are missing. Rows with a missing quantitative value get missing
/// scores; a missing CLASS value is scored (p.4489).
fn writeOut(cx: proc.ProcCtx, spec: Spec, slices: anytype, groups: []const Group, member: []const u8, full: []const u8) !void {
    const a = cx.arena;
    const s = spec.base;
    const p = s.vars.len;
    const nscore = if (s.ncan) |n| @min(n, p) else p;
    const o = try a.create(Dataset);
    o.* = Dataset.init(a, member);
    for (spec.ids) |c| _ = try o.addColumnLike(s.ds.columns.items[c].name, s.ds.columns.items[c]);
    for (0..nscore) |k| _ = try o.addColumn(try std.fmt.allocPrint(a, "{s}{d}", .{ s.prefix, k + 1 }), .num);
    for (slices, groups) |slice, g| for (slice.rows) |row| {
        const values = try a.alloc(Value, spec.ids.len + nscore);
        for (spec.ids, 0..) |c, k| values[k] = row[c];
        var complete = true;
        for (s.vars) |c| if (cd.missing(row[c])) {
            complete = false;
        };
        for (0..nscore) |k| {
            const slot = spec.ids.len + k;
            if (!complete or k >= g.r.ncomp) {
                values[slot] = Value.missing;
                continue;
            }
            var z: f64 = 0;
            for (s.vars, 0..) |c, j| z += (row[c].num - g.r.grand[j]) * g.r.raw[k * p + j];
            values[slot] = .{ .num = z };
        }
        try o.appendRow(values);
    };
    try cx.lib.put(member, o);
    try cx.diags.note(0, "The data set {s} has {d} observations and {d} variables.", .{ full, o.rows.items.len, o.columns.items.len });
}

test {
    _ = @import("hpcandisc_tests.zig");
}
