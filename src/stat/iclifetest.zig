//! PROC ICLIFETEST declarations, variable roles and observation selection,
//! SAS/STAT 15.4 physical pp.5157-5166 (PROC, BY, FREQ, STRATA, TEST
//! statements), p.5170 (TIME statement selection rules) and p.5184 (Missing
//! Values). STAT-ICLIFETEST-001 establishes the parsed specification and the
//! per-BY-group selection with the censoring classification behind the
//! "Number of Censored and Uncensored Values" summary.
//!
//! Nothing is listed yet: every analysis needs the EMICM/Turnbull estimate
//! (STAT-ICLIFETEST-002/003) and its imputation or bootstrap standard errors,
//! which SAS draws from a random stream opensas has not verified. `run`
//! therefore raises a D-009 gap (rc 2) after the specification and the data
//! rules have been checked, before any listing text is produced.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const parser = @import("../parser.zig");
const lex = @import("../lexer.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Value = @import("../value.zig").Value;
const by = @import("by_groups.zig");
const selection = @import("data_selection.zig");
const A = std.mem.Allocator;
const eq = std.ascii.eqlIgnoreCase;
const Out = std.ArrayList(u8);

pub const Method = enum { emicm, icm, turnbull };
pub const ConfType = enum { loglog, asinsqrt, linear, log, logit };

pub const Spec = struct {
    input: proc.ProcInput,
    left: usize,
    right: usize,
    strata: []const usize = &.{},
    test_var: ?usize = null,
    frequency: ?usize = null,
    by_cols: []const usize = &.{},
    by_desc: []const bool = &.{},
    notsorted: bool = false,
    missing: bool = false,
    noprint: bool = false,
    nosummary: bool = false,
    showti: bool = false,
    ithistory: bool = false,
    bootstrap: bool = false,
    method: Method = .emicm,
    conftype: ConfType = .loglog,
    alpha: f64 = 0.05,
    alphaqt: f64 = 0.05,
    /// Defaults by method (p.5159): 200 for EMICM/ICM, 500 for Turnbull.
    maxiter: ?f64 = null,
    /// Defaults by method (p.5164): 1e-10 for EMICM/ICM, 1e-8 for Turnbull.
    tollike: ?f64 = null,
    nimse: f64 = 1000,
    nimtest: f64 = 1000,
    nboot: f64 = 1000,
    seed: ?f64 = null,

    pub fn maxIter(self: Spec) f64 {
        return self.maxiter orelse if (self.method == .turnbull) 500 else 200;
    }
    pub fn tolLike(self: Spec) f64 {
        return self.tollike orelse if (self.method == .turnbull) 1e-8 else 1e-10;
    }
};

fn at(t: []const lex.Token, i: usize, tag: lex.Tag) bool {
    return i < t.len and t[i].tag == tag;
}
fn kw(t: []const lex.Token, i: usize, text: []const u8) bool {
    return at(t, i, .name) and eq(t[i].text, text);
}
fn lineOf(t: []const lex.Token, i: usize) usize {
    return if (i < t.len) t[i].line else 0;
}
fn invalid(cx: proc.ProcCtx, t: []const lex.Token, i: usize) diag.Error {
    return cx.diags.fail(error.ParseError, lineOf(t, i), "PROC ICLIFETEST: invalid statement or token {s}", .{if (i < t.len) t[i].text else "<end>"});
}
fn gap(cx: proc.ProcCtx, line: usize, comptime text: []const u8, args: anytype) diag.Error {
    return proc.failGap(cx.diags, line, "PROC ICLIFETEST: " ++ text, args);
}
fn oneOf(name: []const u8, list: []const []const u8) bool {
    for (list) |v| if (eq(name, v)) return true;
    return false;
}
fn column(cx: proc.ProcCtx, ds: *const Dataset, t: []const lex.Token, i: usize) diag.Error!usize {
    if (!at(t, i, .name)) return invalid(cx, t, i);
    return ds.indexOf(t[i].text) orelse cx.diags.fail(error.ParseError, t[i].line, "Variable {s} not found.", .{t[i].text});
}
fn numericColumn(cx: proc.ProcCtx, ds: *const Dataset, t: []const lex.Token, i: usize, role: []const u8) diag.Error!usize {
    const c = try column(cx, ds, t, i);
    if (ds.columns.items[c].type != .num) return cx.diags.fail(error.ParseError, t[i].line, "PROC ICLIFETEST: {s} variable {s} must be numeric", .{ role, t[i].text });
    return c;
}
/// `name = number` at t[i]; advances past the number.
fn number(cx: proc.ProcCtx, t: []const lex.Token, i: *usize) diag.Error!f64 {
    if (!at(t, i.* + 1, .eq) or !at(t, i.* + 2, .number)) return invalid(cx, t, i.* + 1);
    const x = std.fmt.parseFloat(f64, t[i.* + 2].text) catch return invalid(cx, t, i.* + 2);
    i.* += 3;
    return x;
}
fn positiveInt(cx: proc.ProcCtx, t: []const lex.Token, i: *usize) diag.Error!f64 {
    const line = lineOf(t, i.*);
    const word = t[i.*].text;
    const x = try number(cx, t, i);
    if (!(x >= 1 and x == @trunc(x))) return cx.diags.fail(error.ParseError, line, "PROC ICLIFETEST: {s}= must be a positive integer", .{word});
    return x;
}
fn level(cx: proc.ProcCtx, t: []const lex.Token, i: *usize) diag.Error!f64 {
    const line = lineOf(t, i.*);
    const word = t[i.*].text;
    const x = try number(cx, t, i);
    if (!(x > 0 and x < 1)) return cx.diags.fail(error.ParseError, line, "PROC ICLIFETEST: {s}= must be between 0 and 1", .{word});
    return x;
}

/// IMPUTE(NIMSE= NIMTEST= SEED=) or BOOTSTRAP(NBOOT= SEED=), p.5158-5159.
fn suboptions(cx: proc.ProcCtx, s: *Spec, t: []const lex.Token, i: *usize, boot: bool) diag.Error!void {
    i.* += 1;
    if (!at(t, i.*, .lparen)) return;
    i.* += 1;
    while (!at(t, i.*, .rparen)) {
        if (!at(t, i.*, .name)) return invalid(cx, t, i.*);
        const w = t[i.*].text;
        if (eq(w, "seed")) {
            const line = lineOf(t, i.*);
            const x = try number(cx, t, i);
            if (x != @trunc(x)) return cx.diags.fail(error.ParseError, line, "PROC ICLIFETEST: SEED= must be an integer", .{});
            s.seed = x;
        } else if (!boot and eq(w, "nimse")) {
            s.nimse = try positiveInt(cx, t, i);
        } else if (!boot and eq(w, "nimtest")) {
            s.nimtest = try positiveInt(cx, t, i);
        } else if (boot and eq(w, "nboot")) {
            s.nboot = try positiveInt(cx, t, i);
        } else return invalid(cx, t, i.*);
    }
    i.* += 1;
}

pub fn parse(cx: proc.ProcCtx, t: []const lex.Token) diag.Error!Spec {
    var s: Spec = .{ .input = undefined, .left = undefined, .right = undefined };
    var name: ?[]const u8 = null;
    var qualified: ?usize = null;
    var i: usize = 2;
    while (i < t.len and !at(t, i, .semicolon) and !at(t, i, .eof)) {
        if (!at(t, i, .name)) return invalid(cx, t, i);
        const word = t[i].text;
        if (eq(word, "data") and at(t, i + 1, .eq)) {
            if (name != null) return invalid(cx, t, i);
            i += 2;
            const first = i;
            if (!at(t, i, .name)) return invalid(cx, t, i);
            name = t[i].text;
            i += 1;
            if (at(t, i, .dot)) {
                if (!at(t, i + 1, .name)) return invalid(cx, t, i + 1);
                name = try std.fmt.allocPrint(cx.arena, "{s}.{s}", .{ name.?, t[i + 1].text });
                i += 2;
                qualified = first;
            }
            if (at(t, i, .lparen)) i = proc.skipParen(t, i);
        } else if (eq(word, "missing")) {
            s.missing = true;
            i += 1;
        } else if (eq(word, "noprint")) {
            s.noprint = true;
            i += 1;
        } else if (eq(word, "nosummary")) {
            s.nosummary = true;
            i += 1;
        } else if (eq(word, "showti")) {
            s.showti = true;
            i += 1;
        } else if (eq(word, "ithistory")) {
            s.ithistory = true;
            i += 1;
        } else if (eq(word, "impute") or eq(word, "im")) {
            try suboptions(cx, &s, t, &i, false);
        } else if (eq(word, "bootstrap") or eq(word, "boot")) {
            s.bootstrap = true;
            try suboptions(cx, &s, t, &i, true);
        } else if (eq(word, "method") and at(t, i + 1, .eq)) {
            if (!at(t, i + 2, .name)) return invalid(cx, t, i + 2);
            const m = t[i + 2].text;
            s.method = if (eq(m, "emicm")) .emicm else if (eq(m, "icm")) .icm else if (eq(m, "turnbull") or eq(m, "em")) .turnbull else return invalid(cx, t, i + 2);
            i += 3;
        } else if (eq(word, "conftype") and at(t, i + 1, .eq)) {
            if (!at(t, i + 2, .name)) return invalid(cx, t, i + 2);
            s.conftype = std.meta.stringToEnum(ConfType, std.ascii.lowerString(try cx.arena.alloc(u8, t[i + 2].text.len), t[i + 2].text)) orelse return invalid(cx, t, i + 2);
            i += 3;
        } else if (eq(word, "alpha")) {
            s.alpha = try level(cx, t, &i);
        } else if (eq(word, "alphaqt")) {
            s.alphaqt = try level(cx, t, &i);
        } else if (eq(word, "maxiter") or eq(word, "maxit")) {
            s.maxiter = try positiveInt(cx, t, &i);
        } else if (eq(word, "tollike")) {
            const line = t[i].line;
            const x = try number(cx, t, &i);
            if (!(x > 0)) return cx.diags.fail(error.ParseError, line, "PROC ICLIFETEST: TOLLIKE= must be positive", .{});
            s.tollike = x;
        } else if (eq(word, "singular") or eq(word, "maxtime")) {
            // Owned by TEST (STAT-ICLIFETEST-004) and ODS Graphics
            // (STAT-ICLIFETEST-007); both feed only paths that gap below.
            _ = try number(cx, t, &i);
        } else if (eq(word, "plots") or eq(word, "plot")) {
            // ponytail: PLOTS= only selects ODS graphs (STAT-ICLIFETEST-007),
            // which never reach the listing; the requests are skipped
            // unvalidated because the analysis itself gaps below.
            i += 1;
            if (at(t, i, .lparen)) i = proc.skipParen(t, i);
            if (!at(t, i, .eq)) return invalid(cx, t, i);
            i += 1;
            if (at(t, i, .lparen)) i = proc.skipParen(t, i) else {
                if (!at(t, i, .name)) return invalid(cx, t, i);
                i += 1;
                if (at(t, i, .lparen)) i = proc.skipParen(t, i);
            }
        } else if ((eq(word, "outsurv") or eq(word, "outs")) and at(t, i + 1, .eq)) {
            return gap(cx, t[i].line, "OUTSURV= data set is not implemented", .{});
        } else return invalid(cx, t, i);
    }
    if (!at(t, i, .semicolon)) return invalid(cx, t, i);
    const raw = (if (name) |n| cx.lib.find(n) else proc.lastDataset(cx.lib)) orelse return cx.diags.fail(error.ParseError, 0, "PROC ICLIFETEST: input dataset not found", .{});
    var folded: std.ArrayList(lex.Token) = .empty;
    if (qualified) |q| {
        try folded.appendSlice(cx.arena, t[0..q]);
        try folded.append(cx.arena, .{ .tag = .name, .text = name.?, .line = t[q].line });
        try folded.appendSlice(cx.arena, t[q + 3 ..]);
    }
    s.input = try proc.procInputObs(cx.arena, raw, if (qualified != null) folded.items else t, cx.diags);
    const ds = s.input.ds;
    var bys: by.Statements = .{};
    var time_seen = false;
    var test_seen = false;
    i += 1;
    while (i < t.len and !at(t, i, .eof)) {
        if (at(t, i, .semicolon)) {
            i += 1;
            continue;
        }
        var end = i;
        while (end < t.len and !at(t, end, .semicolon) and !at(t, end, .eof)) end += 1;
        if (!at(t, end, .semicolon)) return invalid(cx, t, i);
        if (kw(t, i, "time")) {
            // TIME (left, right); p.5170. SAS 9.4 also accepts the boundaries
            // without the comma, and with several TIME statements warns and
            // keeps the first (batched SAS run, 2026-11-28).
            if (!at(t, i + 1, .lparen)) return invalid(cx, t, i + 1);
            const left = try numericColumn(cx, ds, t, i + 2, "TIME");
            const k: usize = if (at(t, i + 3, .comma)) i + 4 else i + 3;
            const right = try numericColumn(cx, ds, t, k, "TIME");
            if (!at(t, k + 1, .rparen)) return invalid(cx, t, k + 1);
            if (end != k + 2) return invalid(cx, t, k + 2);
            if (time_seen) {
                try cx.diags.warn(t[i].line, "Multiple TIME statements specified. The first one is used.", .{});
            } else {
                s.left = left;
                s.right = right;
            }
            time_seen = true;
        } else if (kw(t, i, "strata")) {
            // Several STRATA statements accumulate their variables, and a
            // repeated variable stays a separate key (SAS run, 2026-11-28:
            // `strata g; strata h;` crosses g*h, `strata g g;` lists g twice).
            var cols: std.ArrayList(usize) = .empty;
            try cols.appendSlice(cx.arena, s.strata);
            var j = i + 1;
            while (j < end) : (j += 1) {
                // p.5165: the ICLIFETEST STRATA statement has no options; SAS
                // reports a syntax error at the slash.
                if (at(t, j, .slash) or at(t, j, .lparen)) return cx.diags.fail(error.ParseError, t[j].line, "PROC ICLIFETEST: syntax error in STRATA statement: the statement takes no options", .{});
                try cols.append(cx.arena, try column(cx, ds, t, j));
            }
            if (end == i + 1) return invalid(cx, t, end);
            s.strata = cols.items;
        } else if (kw(t, i, "freq")) {
            if (end != i + 2) return invalid(cx, t, i + 2);
            const c = try numericColumn(cx, ds, t, i + 1, "FREQ");
            // A second FREQ statement is ignored without a message (SAS run,
            // 2026-11-28: "Frequency Variable" names the first).
            if (s.frequency == null) s.frequency = c;
        } else if (kw(t, i, "test")) {
            // p.5166: exactly one variable; options after the slash belong
            // to STAT-ICLIFETEST-004.
            const c = try column(cx, ds, t, i + 1);
            if (end != i + 2 and !at(t, i + 2, .slash)) return invalid(cx, t, i + 2);
            if (test_seen) {
                try cx.diags.warn(t[i].line, "Multiple TEST statements specified. The first one is used.", .{});
            } else s.test_var = c;
            test_seen = true;
        } else if (kw(t, i, "by")) {
            var j = i;
            try bys.read(cx.arena, t, &j);
        } else if (kw(t, i, "format")) {
            return gap(cx, t[i].line, "FORMAT statement (formatted strata and group values) is not implemented", .{});
        } else if (at(t, i, .name) and !kw(t, i, "x") and parser.isMidStepSkippable(t[i].text)) {
            try parser.noteUnexecuted(cx.diags, t[i..end]);
        } else if (!kw(t, i, "where")) return invalid(cx, t, i);
        i = end + 1;
    }
    if (!time_seen) return cx.diags.fail(error.ParseError, 0, "PROC ICLIFETEST: TIME statement required", .{});
    // Only the last BY statement is used (p.5164).
    const pb = try bys.resolve(cx.arena, ds, cx.diags);
    const cols = try cx.arena.alloc(usize, pb.names.len);
    for (pb.names, 0..) |n, k| cols[k] = ds.indexOf(n).?;
    s.by_cols = cols;
    s.by_desc = pb.desc;
    s.notsorted = pb.notsorted;
    return s;
}

pub const Censoring = enum { left, interval, right, exact };
pub const Exclusion = enum { both_missing, bad_bounds, missing_frequency, small_frequency, missing_stratum, missing_group };
pub const Status = union(enum) {
    used: Censoring,
    excluded: Exclusion,
};

pub const Obs = struct {
    row: usize,
    /// A missing left boundary is 0 (p.5170 left censoring); a missing right
    /// boundary is +infinity.
    lower: f64,
    upper: f64,
    kind: Censoring,
    stratum: usize = 0,
    freq: f64 = 1,
};

pub const Selected = struct {
    status: []const Status,
    obs: []const Obs,
    /// One representative row per STRATA x TEST level, ascending by
    /// unformatted value (missing first); empty when neither is given.
    levels: []const []const Value,
    read: usize,
    by_row: ?[]const Value = null,

    /// "Number of Observations Used": rows, not FREQ replicates (SAS run,
    /// 2026-11-28: FREQ 2.9 on one row leaves the count at 7 while the
    /// censoring summary totals 8).
    pub fn usedCount(self: Selected) usize {
        return self.obs.len;
    }
    /// FREQ-expanded total, the "Total" of the censoring summary (p.5165).
    pub fn frequencyTotal(self: Selected) f64 {
        var n: f64 = 0;
        for (self.obs) |o| n += o.freq;
        return n;
    }
    /// FREQ-weighted count of `kind` in level `k` (null: all levels).
    pub fn censored(self: Selected, kind: Censoring, k: ?usize) f64 {
        var n: f64 = 0;
        for (self.obs) |o| if (o.kind == kind and (k == null or o.stratum == k.?)) {
            n += o.freq;
        };
        return n;
    }
};

fn missingNum(v: Value) bool {
    return v.isMissing();
}

/// Row status under pp.5165, 5170 and 5184, first failing rule recorded:
/// both boundaries missing; FREQ missing or (integer part) below one; a
/// missing STRATA or TEST value unless MISSING.
pub fn classifyRow(s: Spec, row: []const Value) Status {
    const l = row[s.left];
    const r = row[s.right];
    if (missingNum(l) and missingNum(r)) return .{ .excluded = .both_missing };
    if (s.frequency) |c| {
        if (missingNum(row[c])) return .{ .excluded = .missing_frequency };
        if (@trunc(row[c].num) < 1) return .{ .excluded = .small_frequency };
    }
    if (!s.missing) {
        for (s.strata) |c| if (selection.missing(row[c])) return .{ .excluded = .missing_stratum };
        if (s.test_var) |c| if (selection.missing(row[c])) return .{ .excluded = .missing_group };
    }
    // p.5170: only nonnegative boundaries with Left <= Right are used; SAS
    // drops the others without a message, and a missing Left with Right = 0
    // is an exact event at 0 (SAS run, 2026-11-28: rows (5,3) and (-1,3)
    // dropped, (.,0) counted Uncensored).
    if (missingNum(r)) return if (l.num < 0) .{ .excluded = .bad_bounds } else .{ .used = .right };
    const lower: f64 = if (missingNum(l)) 0 else l.num;
    if (lower < 0 or r.num < 0 or lower > r.num) return .{ .excluded = .bad_bounds };
    if (lower == r.num) return .{ .used = .exact };
    if (lower == 0) return .{ .used = .left };
    return .{ .used = .interval };
}

fn valueLess(x: Value, y: Value) bool {
    return switch (x) {
        .num => |xv| blk: {
            const yv = y.num;
            if (std.math.isNan(xv)) break :blk !std.math.isNan(yv);
            if (std.math.isNan(yv)) break :blk false;
            break :blk xv < yv;
        },
        .str => |xs| std.mem.lessThan(u8, std.mem.trimEnd(u8, xs, " "), std.mem.trimEnd(u8, y.str, " ")),
    };
}
fn levelOrder(cols: []const usize, x: []const Value, y: []const Value) std.math.Order {
    for (cols) |c| {
        if (valueLess(x[c], y[c])) return .lt;
        if (valueLess(y[c], x[c])) return .gt;
    }
    return .eq;
}
fn levelLess(cols: []const usize, x: []const Value, y: []const Value) bool {
    return levelOrder(cols, x, y) == .lt;
}

pub fn select(a: A, s: Spec, rows: []const []const Value) !Selected {
    const status = try a.alloc(Status, rows.len);
    var obs: std.ArrayList(Obs) = .empty;
    for (rows, status, 0..) |row, *st, k| {
        st.* = classifyRow(s, row);
        if (st.* != .used) continue;
        const l = row[s.left];
        const r = row[s.right];
        try obs.append(a, .{
            .row = k,
            .lower = if (l.isMissing()) 0 else l.num,
            .upper = if (r.isMissing()) std.math.inf(f64) else r.num,
            .kind = st.used,
            .freq = if (s.frequency) |c| @trunc(row[c].num) else 1,
        });
    }
    var keys: std.ArrayList(usize) = .empty;
    try keys.appendSlice(a, s.strata);
    if (s.test_var) |c| if (std.mem.indexOfScalar(usize, keys.items, c) == null) try keys.append(a, c);
    var levels: std.ArrayList([]const Value) = .empty;
    if (keys.items.len > 0) {
        const sorted = try a.alloc([]const Value, obs.items.len);
        for (obs.items, sorted) |o, *x| x.* = rows[o.row];
        std.mem.sort([]const Value, sorted, keys.items, levelLess);
        for (sorted) |row| if (levels.items.len == 0 or levelOrder(keys.items, levels.items[levels.items.len - 1], row) != .eq) try levels.append(a, row);
        for (obs.items) |*o| {
            for (levels.items, 0..) |lv, k| if (levelOrder(keys.items, lv, rows[o.row]) == .eq) {
                o.stratum = k;
            };
        }
    }
    return .{ .status = status, .obs = obs.items, .levels = levels.items, .read = rows.len };
}

/// Per-BY-group selections; raises the documented BY ordering errors.
pub fn plan(cx: proc.ProcCtx, s: Spec) diag.Error![]Selected {
    const slices = try by.checkedSlices(cx.arena, s.input.ds, s.by_cols, s.by_desc, s.notsorted, cx.diags);
    const groups = try cx.arena.alloc(Selected, slices.len);
    for (slices, groups) |slice, *group| {
        group.* = try select(cx.arena, s, slice.rows);
        group.by_row = slice.rep;
    }
    return groups;
}

/// "Data and Methods Information" (ODS DataInfo) for the default EMICM
/// imputation path: labels left, values right-aligned in a column as wide as
/// the widest value, four spaces apart; the title is centred over the table
/// (floor). Layout from the SAS 9.4 listings of this ticket (BCS, widths 53
/// and 57) and of the 2026-11-28 batched run (width 51). Rows that no listing
/// shows yet (bootstrap, non-EMICM method names, random seeds) are refused
/// with error.Unverified for the caller to gap on.
pub fn renderDataInfo(a: A, out: *Out, s: Spec, data_name: []const u8, ds: *const Dataset, read: usize, used: usize, weight_function: ?[]const u8) error{ OutOfMemory, Unverified }!void {
    if (s.bootstrap or s.method != .emicm or s.seed == null) return error.Unverified;
    const Row = struct { []const u8, []const u8 };
    var rows: std.ArrayList(Row) = .empty;
    try rows.append(a, .{ "Data Set", data_name });
    try rows.append(a, .{ "Left Boundary", ds.columns.items[s.left].name });
    try rows.append(a, .{ "Right Boundary", ds.columns.items[s.right].name });
    if (s.frequency) |c| try rows.append(a, .{ "Frequency Variable", ds.columns.items[c].name });
    try rows.append(a, .{ "Estimation Method", "EMICM" });
    try rows.append(a, .{ "Number of Observations Read", try std.fmt.allocPrint(a, "{d}", .{read}) });
    try rows.append(a, .{ "Number of Observations Used", try std.fmt.allocPrint(a, "{d}", .{used}) });
    try rows.append(a, .{ "Number of Imputations for Standard Errors", try std.fmt.allocPrint(a, "{d}", .{s.nimse}) });
    if (s.test_var != null) try rows.append(a, .{ "Number of Imputations for Testing", try std.fmt.allocPrint(a, "{d}", .{s.nimtest}) });
    try rows.append(a, .{ "Imputation Seed", try std.fmt.allocPrint(a, "{d}", .{s.seed.?}) });
    if (weight_function) |w| try rows.append(a, .{ "Weight Function for Generalized Log-Rank Test", w });
    var lw: usize = 0;
    var vw: usize = 0;
    for (rows.items) |r| {
        lw = @max(lw, r[0].len);
        vw = @max(vw, r[1].len);
    }
    const width = lw + 4 + vw;
    const title = "Data and Methods Information";
    try out.appendNTimes(a, ' ', (width - title.len) / 2);
    try out.print(a, "{s}\n\n", .{title});
    for (rows.items) |r| {
        try out.appendSlice(a, r[0]);
        try out.appendNTimes(a, ' ', width - r[0].len - r[1].len);
        try out.print(a, "{s}\n", .{r[1]});
    }
}

pub fn run(cx: proc.ProcCtx, out: *Out, t: []const lex.Token) diag.Error!void {
    _ = out;
    const s = try parse(cx, t);
    if (s.test_var != null) return gap(cx, 0, "TEST statement (generalized log-rank test, STAT-ICLIFETEST-004) is not implemented", .{});
    const groups = try plan(cx, s);
    // SAS: "NOTE: No observations in data set ..." and the step stops "because
    // of errors"; the exit status of that path is not verified.
    if (s.input.ds.rows.items.len == 0) return gap(cx, 0, "the result for an empty input data set is not verified", .{});
    for (groups) |g| if (g.obs.len == 0) return gap(cx, 0, "a BY group or data set without used observations is not verified", .{});
    // Every listing starts with the survival estimates of STAT-ICLIFETEST-002,
    // whose standard errors need SAS's imputation/bootstrap random stream.
    return gap(cx, 0, "nonparametric survival estimation ({s} with {s} standard errors, STAT-ICLIFETEST-002) is not implemented", .{ @tagName(s.method), if (s.bootstrap) "bootstrap" else "imputation" });
}

test {
    _ = @import("iclifetest_tests.zig");
}
