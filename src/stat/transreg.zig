//! PROC TRANSREG (SAS/STAT 15.4 ch.126), STAT-TRANSREG-001: the PROC
//! statement, MODEL / BY / FREQ / ID / WEIGHT roles, observation selection
//! (missing IDENTITY/CLASS values, nonpositive frequencies and weights) and
//! the listing of the one model family that needs no iteration: IDENTITY(y)
//! = CLASS(...) main effects with reference (default) or EFFECTS coding, full
//! rank. That model is an ordinary (weighted) least-squares fit, so the MORALS
//! algorithm converges at iteration 1. Every transformation, option and
//! output owned by a later TRANSREG ticket is a loud D-009 gap.
//! Layout, notes and the deletion-driven iteration history were verified
//! against SAS 9.4 runs on invented data (see tests/corpus/stat_transreg_*.sas).
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const parser = @import("../parser.zig");
const lex = @import("../lexer.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Value = @import("../value.zig").Value;
const by = @import("by_groups.zig");
const reg = @import("reg_fit.zig");
const A = std.mem.Allocator;
const Out = std.ArrayList(u8);
const eq = std.ascii.eqlIgnoreCase;

pub const Coding = enum { reference, effects, none };

pub const Spec = struct {
    input: proc.ProcInput,
    plots_none: bool = false,
    ss2: bool = false,
    dep: usize = 0,
    classes: []const usize = &.{},
    /// IDENTITY independents; verified only when listed before every CLASS term.
    idents: []const usize = &.{},
    coding: Coding = .reference,
    ids: []const usize = &.{},
    freq: ?usize = null,
    weight: ?usize = null,
    by_cols: []const usize = &.{},
    by_desc: []const bool = &.{},
    notsorted: bool = false,
};

fn at(t: []const lex.Token, i: usize, tag: lex.Tag) bool {
    return i < t.len and t[i].tag == tag;
}
fn line(t: []const lex.Token, i: usize) usize {
    return if (i < t.len) t[i].line else 0;
}
fn invalid(cx: proc.ProcCtx, t: []const lex.Token, i: usize) diag.Error {
    return cx.diags.fail(error.ParseError, line(t, i), "PROC TRANSREG: invalid statement or token {s}", .{if (i < t.len and t[i].text.len > 0) t[i].text else "<end or operator>"});
}
fn gap(cx: proc.ProcCtx, l: usize, comptime fmt: []const u8, args: anytype) diag.Error {
    return proc.failGap(cx.diags, l, fmt, args);
}
const model_error = "A single MODEL statement with at least one dependent variable, exactly one equal sign (unless DESIGN is specified), and at least one independent variable must be specified.";

fn column(cx: proc.ProcCtx, ds: *const Dataset, t: []const lex.Token, i: usize, role: []const u8) diag.Error!usize {
    if (!at(t, i, .name)) return invalid(cx, t, i);
    _ = role;
    return ds.indexOf(t[i].text) orelse cx.diags.fail(error.ParseError, t[i].line, "Variable {s} not found.", .{t[i].text});
}

/// transform(vars </ options>) at t[i]; returns the index after ')'.
fn transform(cx: proc.ProcCtx, ds: *const Dataset, t: []const lex.Token, i: usize, end: usize, dep: bool, s: *Spec, classes: *std.ArrayList(usize)) diag.Error!usize {
    if (!at(t, i, .name)) return invalid(cx, t, i);
    const name = t[i].text;
    if (!at(t, i + 1, .lparen)) return invalid(cx, t, i + 1);
    const close = proc.skipParen(t, i + 1) - 1;
    if (close >= end or !at(t, close, .rparen)) return invalid(cx, t, i + 1);
    if (at(t, close + 1, .star) or at(t, close + 1, .pipe) or at(t, close + 1, .at))
        return gap(cx, t[i].line, "PROC TRANSREG: interaction and crossed terms (*, |, @) are not implemented (STAT-TRANSREG-002)", .{});
    var stop = i + 2;
    while (stop < close and !at(t, stop, .slash)) stop += 1;
    const is_identity = eq(name, "identity") or eq(name, "ide");
    const is_class = eq(name, "class") or eq(name, "cla");
    if (dep and !is_identity) return gap(cx, t[i].line, "PROC TRANSREG: the {s} transformation of a dependent variable is not implemented (STAT-TRANSREG-002)", .{name});
    if (!dep and is_identity) {
        if (stop < close) return gap(cx, t[stop].line, "PROC TRANSREG: transformation options are not implemented (STAT-TRANSREG-002)", .{});
        if (classes.items.len > 0) return gap(cx, t[i].line, "PROC TRANSREG: an IDENTITY term after a CLASS term is not verified (STAT-TRANSREG-002)", .{});
        var j = i + 2;
        if (j == stop) return invalid(cx, t, j);
        while (j < stop) : (j += 1) {
            const ci = try column(cx, ds, t, j, name);
            if (ds.columns.items[ci].type != .num) return cx.diags.fail(error.ParseError, t[j].line, "The IDENTITY variable {s} must be numeric.", .{ds.columns.items[ci].name});
            if (ci == s.dep or std.mem.indexOfScalar(usize, s.idents, ci) != null) return gap(cx, t[j].line, "PROC TRANSREG: a variable used twice in MODEL is not verified (STAT-TRANSREG-002)", .{});
            s.idents = try std.mem.concat(cx.arena, usize, &.{ s.idents, &.{ci} });
        }
        return close + 1;
    }
    if (!dep and !is_class) return gap(cx, t[i].line, "PROC TRANSREG: the {s} expansion or transformation of an independent variable is not implemented (STAT-TRANSREG-002)", .{name});
    if (stop < close) {
        // t-options: only EFFECTS on CLASS (pp.10380-10395 own the rest).
        const effects = stop + 2 == close and at(t, stop + 1, .name) and (eq(t[stop + 1].text, "effects") or eq(t[stop + 1].text, "eff"));
        const none = stop + 4 == close and at(t, stop + 1, .name) and eq(t[stop + 1].text, "zero") and at(t, stop + 2, .eq) and at(t, stop + 3, .name) and eq(t[stop + 3].text, "none");
        if (!is_class or !(effects or none))
            return gap(cx, t[stop].line, "PROC TRANSREG: transformation options other than CLASS EFFECTS or ZERO=NONE are not implemented (STAT-TRANSREG-002)", .{});
        const want: Coding = if (effects) .effects else .none;
        if (classes.items.len > 0 and s.coding != want) return gap(cx, t[stop].line, "PROC TRANSREG: CLASS terms with different codings are not verified (STAT-TRANSREG-002)", .{});
        s.coding = want;
    }
    var j = i + 2;
    if (j == stop) return invalid(cx, t, j);
    while (j < stop) : (j += 1) {
        const ci = try column(cx, ds, t, j, name);
        const info = ds.columns.items[ci];
        if (dep) {
            if (info.type != .num) return cx.diags.fail(error.ParseError, t[j].line, "The IDENTITY variable {s} must be numeric.", .{info.name});
            if (j != i + 2) return gap(cx, t[j].line, "PROC TRANSREG: more than one dependent variable is not implemented (STAT-TRANSREG-002)", .{});
            s.dep = ci;
        } else {
            if (info.type != .char) return gap(cx, t[j].line, "PROC TRANSREG: a numeric CLASS variable is not implemented (STAT-TRANSREG-002)", .{});
            if (info.label != null) return gap(cx, t[j].line, "PROC TRANSREG: a labelled CLASS variable is not verified (STAT-TRANSREG-002)", .{});
            if (std.mem.indexOfScalar(usize, classes.items, ci) != null) return gap(cx, t[j].line, "PROC TRANSREG: a CLASS variable listed twice is not verified (STAT-TRANSREG-002)", .{});
            try classes.append(cx.arena, ci);
        }
    }
    return close + 1;
}

pub fn parse(cx: proc.ProcCtx, t: []const lex.Token) diag.Error!Spec {
    const a = cx.arena;
    var s: Spec = .{ .input = undefined };
    var name: ?[]const u8 = null;
    var i: usize = 2;
    while (i < t.len and !at(t, i, .semicolon) and !at(t, i, .eof)) {
        if (!at(t, i, .name)) return invalid(cx, t, i);
        if ((eq(t[i].text, "data")) and at(t, i + 1, .eq)) {
            if (!at(t, i + 2, .name)) return invalid(cx, t, i + 2);
            if (at(t, i + 3, .dot) or at(t, i + 3, .lparen)) return gap(cx, t[i].line, "PROC TRANSREG: a libref-qualified DATA= or data set options are not implemented (STAT-TRANSREG-001)", .{});
            name = t[i + 2].text;
            i += 3;
        } else if (eq(t[i].text, "ss2")) {
            s.ss2 = true;
            i += 1;
        } else if ((eq(t[i].text, "plots") or eq(t[i].text, "plot")) and proc.plotsNone(t, i) != null) {
            // SAS 9.4 run: PLOTS=NONE draws no graph and changes no table;
            // with ODS Graphics off it says nothing.
            s.plots_none = true;
            i = proc.plotsNone(t, i).?;
        } else {
            // Every other a-option (SOLVE, ADDITIVE, PLOTS=, METHOD=, OUTTEST=,
            // NOPRINT, ...) is owned by a later TRANSREG ticket.
            return gap(cx, t[i].line, "PROC TRANSREG: the {s} option is not implemented (STAT-TRANSREG-002..021)", .{t[i].text});
        }
    }
    if (!at(t, i, .semicolon)) return invalid(cx, t, i);
    const raw = (if (name) |n| cx.lib.find(n) else proc.lastDataset(cx.lib)) orelse return cx.diags.fail(error.ParseError, line(t, 0), "PROC TRANSREG: input data set not found", .{});
    s.input = try proc.procInputObs(a, raw, t, cx.diags);
    const ds = s.input.ds;
    // STAT-DATASET-001 (SAS 9.4 run): a special (TYPE=) data set is rejected, not read as raw data.
    if (ds.ds_type) |ty| if (!std.ascii.eqlIgnoreCase(ty, "DATA")) return cx.diags.fail(error.ParseError, line(t, 0), "TYPE={s} data sets are not valid. TYPE=DATA or a blank TYPE= data set must be specified.", .{ty});

    var bys: by.Statements = .{};
    var classes: std.ArrayList(usize) = .empty;
    var ids: std.ArrayList(usize) = .empty;
    var models: usize = 0;
    var model_ok = false;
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
        if (eq(word, "run") or eq(word, "quit")) {
            if (end != i + 1) return invalid(cx, t, i + 1);
        } else if (eq(word, "model")) {
            models += 1;
            if (models == 1) {
                var eqpos: ?usize = null;
                var depth: usize = 0;
                for (i + 1..end) |k| {
                    if (at(t, k, .lparen)) depth += 1;
                    if (at(t, k, .rparen) and depth > 0) depth -= 1;
                    if (depth == 0 and at(t, k, .eq)) {
                        if (eqpos != null) return cx.diags.fail(error.ParseError, t[i].line, model_error, .{});
                        eqpos = k;
                    }
                }
                const e = eqpos orelse return cx.diags.fail(error.ParseError, t[i].line, model_error, .{});
                var j = i + 1;
                if (j == e) return cx.diags.fail(error.ParseError, t[i].line, model_error, .{});
                j = try transform(cx, ds, t, j, e, true, &s, &classes);
                if (j != e) return gap(cx, t[j].line, "PROC TRANSREG: more than one dependent variable is not implemented (STAT-TRANSREG-002)", .{});
                j = e + 1;
                if (j == end) return cx.diags.fail(error.ParseError, t[i].line, model_error, .{});
                while (j < end) {
                    if (at(t, j, .slash)) return gap(cx, t[j].line, "PROC TRANSREG: MODEL statement a-options are not implemented (STAT-TRANSREG-002..021)", .{});
                    j = try transform(cx, ds, t, j, end, false, &s, &classes);
                }
                model_ok = true;
            }
        } else if (eq(word, "by")) {
            var j = i;
            try bys.read(a, t, &j);
        } else if (eq(word, "id")) {
            if (end == i + 1) return invalid(cx, t, end);
            for (i + 1..end) |k| try ids.append(a, try column(cx, ds, t, k, "ID"));
        } else if (eq(word, "freq") or eq(word, "weight")) {
            if (end != i + 2) return invalid(cx, t, @min(i + 2, end));
            const ci = try column(cx, ds, t, i + 1, word);
            if (ds.columns.items[ci].type != .num) return cx.diags.fail(error.ParseError, t[i].line, "PROC TRANSREG: the {s} variable {s} must be numeric", .{ word, t[i + 1].text });
            if (eq(word, "freq")) {
                if (s.freq != null) return gap(cx, t[i].line, "PROC TRANSREG: a second FREQ statement is not verified (STAT-TRANSREG-001)", .{});
                s.freq = ci;
            } else {
                if (s.weight != null) return gap(cx, t[i].line, "PROC TRANSREG: a second WEIGHT statement is not verified (STAT-TRANSREG-001)", .{});
                s.weight = ci;
            }
        } else if (eq(word, "where")) {
            // Applied by procInputObs above.
        } else if (eq(word, "output") or eq(word, "out")) {
            return gap(cx, t[i].line, "PROC TRANSREG: the OUTPUT statement is not implemented (STAT-TRANSREG-018)", .{});
        } else if (parser.isMidStepSkippable(word)) {
            try parser.noteUnexecuted(cx.diags, t[i..end]);
        } else return gap(cx, t[i].line, "PROC TRANSREG: the {s} statement is not implemented", .{word});
        i = end + 1;
    }
    // Verified SAS 9.4: no MODEL and two MODEL statements give the same ERROR.
    if (models != 1 or !model_ok) return cx.diags.fail(error.ParseError, line(t, 0), model_error, .{});
    const pb = try bys.resolve(a, ds, cx.diags);
    const cols = try a.alloc(usize, pb.names.len);
    for (pb.names, 0..) |n, k| cols[k] = ds.indexOf(n).?;
    s.by_cols = cols;
    s.by_desc = pb.desc;
    s.notsorted = pb.notsorted;
    s.classes = classes.items;
    s.ids = ids.items;
    return s;
}

pub const Status = enum { active, missing, freq, weight };
pub const Selection = struct {
    status: []const Status,
    freq: []const f64,
    wt: []const f64,
    used: usize = 0,
    missing: usize = 0,
    nfreq: usize = 0,
    nweight: usize = 0,
    freq_read: f64 = 0,
    freq_used: f64 = 0,
    wt_read: f64 = 0,
    wt_used: f64 = 0,
};

fn trimmed(v: Value) []const u8 {
    return std.mem.trim(u8, v.str, " ");
}

/// Verified SAS 9.4: a missing IDENTITY/CLASS value deletes the observation
/// (p.10474); FREQ values are truncated and below 1 (or missing) delete it;
/// a WEIGHT not positive (or missing) deletes it. "Sum of ... Read" counts
/// the valid frequencies/weights of every observation.
pub fn select(a: A, s: Spec, rows: []const []const Value) !Selection {
    const status = try a.alloc(Status, rows.len);
    const fr = try a.alloc(f64, rows.len);
    const wt = try a.alloc(f64, rows.len);
    var sel: Selection = .{ .status = status, .freq = fr, .wt = wt };
    for (rows, 0..) |row, ri| {
        var f: f64 = 1;
        if (s.freq) |ci| f = @floor(row[ci].num);
        if (!(f >= 1)) f = 0;
        var w: f64 = 1;
        if (s.weight) |ci| w = row[ci].num;
        if (!(w > 0)) w = 0;
        sel.freq_read += f;
        sel.wt_read += w;
        fr[ri] = f;
        wt[ri] = w;
        status[ri] = st: {
            if (std.math.isNan(row[s.dep].num)) break :st .missing;
            for (s.classes) |ci| if (trimmed(row[ci]).len == 0) break :st .missing;
            for (s.idents) |ci| if (std.math.isNan(row[ci].num)) break :st .missing;
            if (f == 0) break :st .freq;
            if (w == 0) break :st .weight;
            break :st .active;
        };
        switch (status[ri]) {
            .active => {
                sel.used += 1;
                sel.freq_used += f;
                sel.wt_used += w;
            },
            .missing => sel.missing += 1,
            .freq => sel.nfreq += 1,
            .weight => sel.nweight += 1,
        }
    }
    return sel;
}

fn lessStr(_: void, x: []const u8, y: []const u8) bool {
    return std.mem.order(u8, x, y) == .lt;
}

fn levelsOf(a: A, rows: []const []const Value, ci: usize, status: ?[]const Status) ![]const []const u8 {
    var list: std.ArrayList([]const u8) = .empty;
    for (rows, 0..) |row, ri| {
        if (status) |st| if (st[ri] != .active) continue;
        const v = trimmed(row[ci]);
        if (v.len == 0) continue;
        for (list.items) |x| {
            if (std.mem.eql(u8, x, v)) break;
        } else try list.append(a, v);
    }
    std.mem.sort([]const u8, list.items, {}, lessStr);
    return list.items;
}

pub const Result = struct {
    names: []const []const u8,
    labels: []const []const u8,
    coef: []const f64,
    ss2: []const f64,
    df_model: usize,
    df_error: usize,
    ss_model: f64,
    sse: f64,
    sst: f64,
    mean: f64,
    levels: []const []const []const u8,
};

/// Design (intercept + coded class columns), fit, and Type II SS per column
/// (the SSE increase when that one column is removed).
pub fn compute(cx: proc.ProcCtx, s: Spec, ds: *const Dataset, rows: []const []const Value, sel: Selection, all_rows: []const []const Value) diag.Error!Result {
    const a = cx.arena;
    const l0: usize = 0;
    const levels = try a.alloc([]const []const u8, s.classes.len);
    var names: std.ArrayList([]const u8) = .empty;
    var labels: std.ArrayList([]const u8) = .empty;
    const implicit = s.coding == .none;
    if (!implicit) {
        try names.append(a, "Intercept");
        try labels.append(a, "Intercept");
    }
    for (s.idents) |ci| {
        const info = ds.columns.items[ci];
        try names.append(a, try std.fmt.allocPrint(a, "Identity({s})", .{info.name}));
        try labels.append(a, info.label orelse info.name);
    }
    if (s.classes.len == 0) return gap(cx, l0, "PROC TRANSREG: a model without CLASS terms is not verified (STAT-TRANSREG-002)", .{});
    for (s.classes, levels) |ci, *lv| {
        lv.* = try levelsOf(a, rows, ci, sel.status);
        const everywhere = try levelsOf(a, all_rows, ci, null);
        if (everywhere.len != lv.len) return gap(cx, l0, "PROC TRANSREG: CLASS levels excluded from the analysis (missing in a BY group or only on deleted observations) are not implemented (STAT-TRANSREG-002)", .{});
        if (lv.len < 2) return gap(cx, l0, "PROC TRANSREG: a CLASS variable with fewer than two levels is not implemented (STAT-TRANSREG-002)", .{});
        const vname = ds.columns.items[ci].name;
        for (if (implicit) lv.* else lv.*[0 .. lv.len - 1]) |v| {
            try names.append(a, try std.fmt.allocPrint(a, "Class.{s}{s}", .{ vname, v }));
            try labels.append(a, try std.fmt.allocPrint(a, "{s} {s}", .{ vname, v }));
        }
    }
    const p = names.items.len;
    var n: usize = 0;
    for (sel.status, sel.freq) |st, f| if (st == .active) {
        n += @intFromFloat(f);
    };
    const x = try a.alloc(f64, n * p);
    const y = try a.alloc(f64, n);
    const w = try a.alloc(f64, n);
    var r: usize = 0;
    for (rows, sel.status, sel.freq, sel.wt) |row, st, f, wv| {
        if (st != .active) continue;
        var rep: usize = 0;
        while (rep < @as(usize, @intFromFloat(f))) : (rep += 1) {
            const xr = x[r * p .. (r + 1) * p];
            var c: usize = 0;
            if (!implicit) {
                xr[0] = 1;
                c = 1;
            }
            for (s.idents) |ci| {
                xr[c] = row[ci].num;
                c += 1;
            }
            for (s.classes, levels) |ci, lv| {
                const v = trimmed(row[ci]);
                const last = std.mem.eql(u8, v, lv[lv.len - 1]);
                for (if (implicit) lv else lv[0 .. lv.len - 1]) |lvl| {
                    xr[c] = if (std.mem.eql(u8, v, lvl)) 1 else if (last and s.coding == .effects) -1 else 0;
                    c += 1;
                }
            }
            y[r] = row[s.dep].num;
            w[r] = wv;
            r += 1;
        }
    }
    var full = try reg.fit(a, x, y, n, p, w);
    if (implicit and s.classes.len != 1) return gap(cx, l0, "PROC TRANSREG: ZERO=NONE with more than one CLASS variable is less than full rank, which is not implemented (STAT-TRANSREG-002)", .{});
    if (s.idents.len > 0 and !implicit) return gap(cx, l0, "PROC TRANSREG: IDENTITY independents with an explicit intercept are not verified (STAT-TRANSREG-002)", .{});
    if (full.rank < p) return gap(cx, l0, "PROC TRANSREG: a less than full rank model is not implemented (STAT-TRANSREG-002)", .{});
    if (full.df_error == 0) return gap(cx, l0, "PROC TRANSREG: a model with no error degrees of freedom is not implemented (STAT-TRANSREG-002)", .{});
    const ss2 = try a.alloc(f64, p);
    const xr = try a.alloc(f64, n * (p - 1));
    for (0..p) |drop| {
        for (0..n) |row| {
            var c: usize = 0;
            for (0..p) |k| if (k != drop) {
                xr[row * (p - 1) + c] = x[row * p + k];
                c += 1;
            };
        }
        const sub = try reg.fit(a, xr, y, n, p - 1, w);
        ss2[drop] = sub.sse - full.sse;
    }
    _ = &full;
    return .{
        .names = names.items,
        .labels = labels.items,
        .coef = full.coefficients,
        .ss2 = ss2,
        .df_model = p - 1,
        .df_error = full.df_error,
        .ss_model = full.sst - full.sse,
        .sse = full.sse,
        .sst = full.sst,
        .mean = full.y_mean,
        .levels = levels,
    };
}

fn pad(a: A, out: *Out, k: usize) !void {
    try out.appendNTimes(a, ' ', k);
}
fn centered(a: A, out: *Out, text: []const u8, width: usize) !void {
    if (width > text.len) try pad(a, out, (width - text.len) / 2);
    try out.appendSlice(a, text);
    try out.append(a, '\n');
}
fn right(a: A, out: *Out, text: []const u8, width: usize) !void {
    if (width > text.len) try pad(a, out, width - text.len);
    try out.appendSlice(a, text);
}
fn intDigits(v: f64) usize {
    var d: usize = 1;
    var m = @abs(v);
    while (m >= 10) : (m /= 10) d += 1;
    return d;
}
/// Column-wide decimals as SAS prints these tables (verified): width minus
/// the point, the integer digits of the largest value and a sign position
/// when any value is negative.
fn decimals(cx: proc.ProcCtx, vals: []const f64, width: usize) diag.Error!usize {
    var mx: f64 = 0;
    var neg = false;
    for (vals) |v| {
        mx = @max(mx, @abs(v));
        if (v < 0) neg = true;
    }
    const used = intDigits(mx) + 1 + @as(usize, if (neg) 1 else 0);
    if (used + 1 > width) return gap(cx, 0, "PROC TRANSREG: a value too large for the verified column formats is not implemented (STAT-TRANSREG-001)", .{});
    return width - used;
}
fn fixed(a: A, v: f64, d: usize) error{OutOfMemory}![]const u8 {
    // ponytail: -0 rounding prints as 0 (SAS prints 0.0000000 for zero coefficients).
    const x = if (v == 0) 0 else v;
    return std.fmt.allocPrint(a, "{d:.[1]}", .{ x, d });
}
fn pvalue(a: A, p: f64) error{OutOfMemory}![]const u8 {
    if (p < 0.0001) return "<.0001";
    return fixed(a, p, 4);
}

fn integerText(a: A, v: f64) ![]const u8 {
    if (v == @floor(v) and @abs(v) < 1e15) return std.fmt.allocPrint(a, "{d}", .{@as(i64, @intFromFloat(v))});
    return std.fmt.allocPrint(a, "{d}", .{v});
}

fn header(a: A, out: *Out, s: Spec, ds: *const Dataset, dep_name: []const u8) !void {
    try out.print(a, "\nThe TRANSREG Procedure\n\nDependent Variable {s}\n", .{dep_name});
    if (ds.columns.items[s.dep].label) |lab| try out.print(a, "{s}\n", .{lab});
}

pub fn render(cx: proc.ProcCtx, out: *Out, s: Spec, ds: *const Dataset, sel: Selection, res: Result, deleted: bool) diag.Error!void {
    const a = cx.arena;
    const dep_name = try std.fmt.allocPrint(a, "Identity({s})", .{ds.columns.items[s.dep].name});
    const r2 = 1 - res.sse / res.sst;
    if (!s.ss2) {
        // Verified: without SS2 only the iteration history prints, and only
        // when observations were deleted (none at all otherwise).
        if (!deleted) return;
        try out.appendSlice(a, "\nThe TRANSREG Procedure\n\n");
        try history(a, out, dep_name, r2);
        try out.append(a, '\n'); // verified: one blank line ends every page
        return;
    }
    try header(a, out, s, ds, dep_name);
    try out.appendSlice(a, "\n\n");
    // Class Level Information.
    var vw: usize = 6;
    var cw: usize = 5;
    const vals = try a.alloc([]const u8, s.classes.len);
    for (s.classes, res.levels, vals) |ci, lv, *v| {
        v.* = try std.mem.join(a, " ", lv);
        vw = @max(vw, v.len);
        cw = @max(cw, ds.columns.items[ci].name.len);
    }
    try centered(a, out, "Class Level Information", cw + 10 + 4 + vw);
    try out.appendSlice(a, " \n");
    try out.appendSlice(a, "Class");
    try pad(a, out, cw - 5);
    try out.appendSlice(a, "    Levels    Values\n");
    for (s.classes, res.levels, vals) |ci, lv, v| {
        const nm = ds.columns.items[ci].name;
        try out.print(a, "\n{s}", .{nm});
        try pad(a, out, cw - nm.len);
        try right(a, out, try std.fmt.allocPrint(a, "{d}", .{lv.len}), 10);
        try out.print(a, "    {s}", .{v});
        try pad(a, out, vw - v.len);
        try out.append(a, '\n');
    }
    try out.appendSlice(a, "\n\n");
    const counts = [_]struct { l: []const u8, v: ?f64 }{
        .{ .l = "Number of Observations Read", .v = @floatFromInt(sel.status.len) },
        .{ .l = "Number of Observations Used", .v = @floatFromInt(sel.used) },
        .{ .l = "Sum of Frequencies Read", .v = if (s.freq != null) sel.freq_read else null },
        .{ .l = "Sum of Frequencies Used", .v = if (s.freq != null) sel.freq_used else null },
        .{ .l = "Sum of Weights Read", .v = if (s.weight != null) sel.wt_read else null },
        .{ .l = "Sum of Weights Used", .v = if (s.weight != null) sel.wt_used else null },
    };
    for (counts) |c| if (c.v) |v| {
        if (v != @floor(v) and @abs(v * 10 - @round(v * 10)) > 1e-9) return gap(cx, 0, "PROC TRANSREG: a sum of weights with more than one decimal is not verified (STAT-TRANSREG-001)", .{});
        try out.appendSlice(a, c.l);
        try right(a, out, try integerText(a, v), 42 - c.l.len);
        try out.append(a, '\n');
    };
    if (s.coding == .none) {
        try out.appendSlice(a, "Implicit Intercept Model");
        try pad(a, out, 42 - 24);
        try out.append(a, '\n');
    }
    if (s.freq != null and s.weight != null) return gap(cx, 0, "PROC TRANSREG: FREQ and WEIGHT together are not verified (STAT-TRANSREG-001)", .{});
    try out.appendSlice(a, "\n\n");
    if (deleted) {
        try history(a, out, dep_name, r2);
        try out.appendSlice(a, "\n\n");
    }
    try out.print(a, "The TRANSREG Procedure Hypothesis Tests for {s}\n", .{dep_name});
    if (ds.columns.items[s.dep].label) |lab| try out.print(a, "{s}\n", .{lab});
    try out.appendSlice(a, "\n\n");

    // ANOVA (widths 15 | 8 | 4+8 | 4+8 | 4+7 | 4+6).
    const dfm: f64 = @floatFromInt(res.df_model);
    const dfe: f64 = @floatFromInt(res.df_error);
    const msm = res.ss_model / dfm;
    const mse = res.sse / dfe;
    const fval = msm / mse;
    const pf = reg.fProbability(fval, res.df_model, res.df_error);
    if (fval >= 9999.995) return gap(cx, 0, "PROC TRANSREG: an F value too large for the verified column format is not implemented (STAT-TRANSREG-001)", .{});
    const ssd = try decimals(cx, &.{ res.ss_model, res.sse, res.sst }, 8);
    const msd = try decimals(cx, &.{ msm, mse }, 8);
    try centered(a, out, "Univariate ANOVA Table Based on the Usual Degrees of Freedom", 68);
    try out.appendSlice(a, " \n                             Sum of        Mean\nSource               DF     Squares      Square    F Value    Pr > F\n\n");
    const rows3 = [_]struct { l: []const u8, df: usize, ss: f64, ms: ?f64 }{
        .{ .l = "Model", .df = res.df_model, .ss = res.ss_model, .ms = msm },
        .{ .l = "Error", .df = res.df_error, .ss = res.sse, .ms = mse },
        .{ .l = "Corrected Total", .df = res.df_model + res.df_error, .ss = res.sst, .ms = null },
    };
    for (rows3, 0..) |rw, k| {
        try out.appendSlice(a, rw.l);
        try pad(a, out, 15 - rw.l.len);
        try right(a, out, try std.fmt.allocPrint(a, "{d}", .{rw.df}), 8);
        try right(a, out, try fixed(a, rw.ss, ssd), 12);
        if (rw.ms) |ms| try right(a, out, try fixed(a, ms, msd), 12) else try pad(a, out, 12);
        if (k == 0) {
            try right(a, out, try fixed(a, fval, 2), 11);
            try right(a, out, try pvalue(a, pf), 10);
        } else try pad(a, out, 21);
        try out.append(a, '\n');
    }
    const rmse = @sqrt(mse);
    const cv = 100 * rmse / res.mean;
    const fd = try decimals(cx, &.{ rmse, res.mean, cv }, 8);
    try out.appendSlice(a, "\n\n");
    try out.print(a, "Root MSE      {s}    R-Square    {s}\n", .{ try padLeft(a, try fixed(a, rmse, fd), 12), try fixed(a, r2, 4) });
    try out.print(a, "Dependent Mean{s}    Adj R-Sq    {s}\n", .{ try padLeft(a, try fixed(a, res.mean, fd), 12), try fixed(a, 1 - (1 - r2) * (dfm + dfe) / dfe, 4) });
    try out.print(a, "Coeff Var     {s}                      \n\n\n", .{try padLeft(a, try fixed(a, cv, fd), 12)});

    // Regression table.
    var nw: usize = 11;
    var lw: usize = 5;
    for (res.names, res.labels) |nm, lb| {
        nw = @max(nw, nm.len);
        lw = @max(lw, lb.len);
    }
    const p = res.names.len;
    const ms2 = res.ss2; // 1 DF each: mean square equals the SS
    const cd = try decimals(cx, res.coef, 10);
    const sd = try decimals(cx, res.ss2, 7);
    const md = try decimals(cx, ms2, 7);
    const total = nw + 7 + 15 + 11 + 11 + 11 + 10 + 4 + lw;
    try centered(a, out, "Univariate Regression Table Based on the Usual Degrees of Freedom", total);
    try out.appendSlice(a, " \n");
    try pad(a, out, nw + 7 + 15 + 11 - 7);
    try out.appendSlice(a, "Type II\n");
    try pad(a, out, nw + 7 + 15 + 11 - 6);
    try out.appendSlice(a, "Sum of       Mean\nVariable");
    try pad(a, out, nw - 8);
    try out.appendSlice(a, "     DF    Coefficient    Squares     Square    F Value    Pr > F    Label\n\n");
    for (0..p) |j| {
        const fv = res.ss2[j] / mse;
        if (fv >= 9999.995) return gap(cx, 0, "PROC TRANSREG: an F value too large for the verified column format is not implemented (STAT-TRANSREG-001)", .{});
        try out.appendSlice(a, res.names[j]);
        try pad(a, out, nw - res.names[j].len);
        try right(a, out, "1", 7);
        try right(a, out, try fixed(a, res.coef[j], cd), 15);
        try right(a, out, try fixed(a, res.ss2[j], sd), 11);
        try right(a, out, try fixed(a, ms2[j], md), 11);
        try right(a, out, try fixed(a, fv, 2), 11);
        try right(a, out, try pvalue(a, reg.fProbability(fv, 1, res.df_error)), 10);
        try out.print(a, "    {s}", .{res.labels[j]});
        try pad(a, out, lw - res.labels[j].len);
        try out.append(a, '\n');
    }
    try out.append(a, '\n'); // verified: one blank line ends every page
}

fn padLeft(a: A, text: []const u8, width: usize) ![]const u8 {
    if (text.len >= width) return text;
    const buf = try a.alloc(u8, width);
    @memset(buf[0 .. width - text.len], ' ');
    @memcpy(buf[width - text.len ..], text);
    return buf;
}

fn history(a: A, out: *Out, dep_name: []const u8, r2: f64) !void {
    try centered(a, out, try std.fmt.allocPrint(a, "TRANSREG Univariate Algorithm Iteration History for {s}", .{dep_name}), 73);
    try out.appendSlice(a, " \nIteration    Average    Maximum                Criterion\n   Number     Change     Change    R-Square       Change    Note\n");
    try out.appendNTimes(a, '-', 73);
    try out.print(a, "\n        1    0.00000    0.00000     {s}                 Converged    \n\nAlgorithm converged.", .{try fixed(a, r2, 5)});
    try pad(a, out, 54);
    try out.appendSlice(a, "\n");
}

fn deletionNotes(cx: proc.ProcCtx, sel: Selection) !void {
    var reasons: usize = 0;
    const items = [_]struct { n: usize, why: []const u8 }{
        .{ .n = sel.missing, .why = "missing values" },
        .{ .n = sel.nfreq, .why = "nonpositive frequencies" },
        .{ .n = sel.nweight, .why = "nonpositive weights" },
    };
    for (items) |it| if (it.n > 0) {
        reasons += 1;
        try cx.diags.note(0, "{d} observations were deleted from the analysis due to {s}.", .{ it.n, it.why });
    };
    if (reasons > 1) try cx.diags.note(0, "A total of {d} observations were deleted.", .{sel.missing + sel.nfreq + sel.nweight});
}

pub fn run(cx: proc.ProcCtx, out: *Out, t: []const lex.Token) diag.Error!void {
    const a = cx.arena;
    const s = try parse(cx, t);
    const ds = s.input.ds;
    if (ds.rows.items.len == 0) {
        // Verified SAS 9.4 notes for an empty input data set; nothing prints.
        try cx.diags.note(0, "There are no valid observations.  Check the values of the _TYPE_ variable in the input data set and your TYPE= specification.  Normally, either there is no _TYPE_ variable or it has a value of 'SCORE' for the analysis observations.", .{});
        try cx.diags.note(0, "No observations in data set {s}.", .{try std.ascii.allocUpperString(a, if (std.mem.indexOfScalar(u8, ds.name, '.') == null) try std.fmt.allocPrint(a, "WORK.{s}", .{ds.name}) else ds.name)});
        return;
    }
    if (ds.indexOf("_TYPE_") != null) return gap(cx, line(t, 0), "PROC TRANSREG: an input _TYPE_ variable (TYPE= selection) is not implemented (STAT-TRANSREG-001)", .{});
    if (s.coding == .none) {
        // Verified SAS 9.4 notes.
        try cx.diags.note(0, "Since the model contains SMOOTH, BSPLINE, PBSPLINE, or a CLASS expansion with ZERO=NONE, a model with an implicit intercept is fit.", .{});
        try cx.diags.note(0, "All statistics are mean corrected.", .{});
    }
    const groups = try by.checkedSlices(a, ds, s.by_cols, s.by_desc, s.notsorted, cx.diags);
    // Validate and compute every group before anything prints.
    const sels = try a.alloc(Selection, groups.len);
    const results = try a.alloc(Result, groups.len);
    for (groups, sels, results) |group, *sel, *res| {
        sel.* = try select(a, s, group.rows);
        if (sel.used == 0) return gap(cx, line(t, 0), "PROC TRANSREG: a BY group or data set with no usable observations is not verified (STAT-TRANSREG-001)", .{});
        if (s.idents.len > 0 and sel.missing + sel.nfreq + sel.nweight == 0) return gap(cx, line(t, 0), "PROC TRANSREG: IDENTITY independents without deleted observations (iteration-history display) are not verified (STAT-TRANSREG-002)", .{});
        res.* = try compute(cx, s, ds, group.rows, sel.*, ds.rows.items);
    }
    for (groups, sels, results, 0..) |group, sel, res, g| {
        const deleted = sel.missing + sel.nfreq + sel.nweight > 0;
        if (s.by_cols.len > 0) {
            if (g > 0) if (cx.listing_titles) |titles| {
                try titles.emitTitles(a, out);
            };
            var tmp: Out = .empty;
            try by.appendLine(a, &tmp, @constCast(ds), group.rows[0], s.by_cols);
            var it = std.mem.splitScalar(u8, tmp.items, '\n');
            var first = true;
            while (it.next()) |l| {
                if (!first) try out.append(a, '\n');
                first = false;
                try out.appendSlice(a, std.mem.trimStart(u8, l, " "));
            }
        }
        try render(cx, out, s, ds, sel, res, deleted);
        try deletionNotes(cx, sel);
        if (deleted) try cx.diags.note(0, "Algorithm converged.", .{});
        if (s.by_cols.len > 0 and deleted) try by.reportNote(a, cx.diags, ds, group.rows[0], s.by_cols);
    }
    // FitPlot is drawn by default for exactly one
    // IDENTITY independent with at most one CLASS variable.
    if (s.idents.len == 1 and s.classes.len <= 1 and !s.plots_none and cx.graphsOn()) try proc.missingDefaultGraphNamed(cx, 0, &.{"FitPlot"}, "PROC TRANSREG: the default fit plot under ODS GRAPHICS ON is not implemented; use PLOTS=NONE or ODS GRAPHICS OFF", .{});
}

test {
    _ = @import("transreg_tests.zig");
}
