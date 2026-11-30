//! PROC BGLIMM declarations, basic options, variable roles, observation
//! selection and the execution boundary, SAS/STAT 15.4 Chapter 31 physical
//! pp.1275-1284 (PROC BGLIMM statement, Table 31.1; BY statement), p.1315
//! (Models with Missing Values) and p.1323 (Missing Data). STAT-BGLIMM-001.
//!
//! What is implemented: every Table 31.1 option is recognised with its
//! documented default; CLASS / MODEL (single response or events/trials,
//! main effects, NOINT) / RANDOM (effects, SUBJECT=) / BY are read with their
//! variables checked; observations are selected per BY group under
//! MISSING=CCMODELY (default) and MISSING=CC; "Model Information", "Class
//! Level Information", "Number of Observations" and the two prior tables
//! render in the SAS layout for the configurations verified against SAS 9.4
//! (the ticket reference listing and live probes of 2026-11-28).
//!
//! What is NOT: every listing continues with posterior summaries drawn from
//! the SAS random stream (Gamerman / conjugate sampling, later BGLIMM
//! tickets and STAT-MCMC), which opensas does not reproduce. `run` therefore
//! raises a D-009 gap (rc 2) once the specification, the selection and the
//! BY order have been checked; the dispatcher drops the body, so no partial
//! listing and no approximate estimate is ever printed.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const parser = @import("../parser.zig");
const lex = @import("../lexer.zig");
const Value = @import("../value.zig").Value;
const Dataset = @import("../dataset.zig").Dataset;
const by = @import("by_groups.zig");
const levels = @import("class_levels.zig");
const missing = @import("data_selection.zig").missing;
const A = std.mem.Allocator;
const eq = std.ascii.eqlIgnoreCase;
const Out = std.ArrayList(u8);

pub const Missing = enum { ccmodely, cc };

pub const Random = struct {
    intercept: bool = false,
    effects: []const usize = &.{},
    subject: ?usize = null,
};

/// Table 31.1 options with the documented defaults (pp.1275-1283).
pub const Spec = struct {
    input: proc.ProcInput,
    data_name: []const u8 = "",
    nbi: f64 = 500,
    nmc: f64 = 5000,
    thin: f64 = 1,
    /// p.1279: default 1; -1 is the machine's hyperthreaded core count.
    nthreads: f64 = 1,
    /// p.1282: absent or <= 0 takes the clock seed (null here). A SAS 9.4
    /// probe shows SEED=2147483648 is also accepted with a clock seed.
    seed: ?f64 = null,
    samebyseed: bool = false,
    outpost: ?[]const u8 = null,
    noclprint: bool = false,
    /// p.1278: NOCLPRINT=200 by default.
    noclprint_levels: f64 = 200,
    noclprint_explicit: bool = false,
    diagnostics: bool = false,
    dic: bool = false,
    plots: bool = false,
    statistics: bool = false,
    logpost: bool = false,
    missing: Missing = .ccmodely,
    /// p.1282: 1E4 times machine epsilon.
    singchol: f64 = 1e4 * std.math.floatEps(f64),
    singular: f64 = 1e4 * std.math.floatEps(f64),

    class_cols: []const usize = &.{},
    response: usize = 0,
    trials: ?usize = null,
    /// MODEL main effects (one column each), in order.
    effects: []const usize = &.{},
    noint: bool = false,
    randoms: []const Random = &.{},
    by_cols: []const usize = &.{},
    by_desc: []const bool = &.{},
    notsorted: bool = false,

    pub fn binomial(self: Spec) bool {
        return self.trials != null;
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
    return cx.diags.fail(error.ParseError, lineOf(t, i), "PROC BGLIMM: invalid statement or token {s}", .{if (i < t.len) t[i].text else "<end>"});
}
fn gap(cx: proc.ProcCtx, line: usize, comptime text: []const u8, args: anytype) diag.Error {
    return proc.failGap(cx.diags, line, "PROC BGLIMM: " ++ text, args);
}
fn oneOf(name: []const u8, list: []const []const u8) bool {
    for (list) |v| if (eq(name, v)) return true;
    return false;
}
fn column(cx: proc.ProcCtx, ds: *const Dataset, t: []const lex.Token, i: usize) diag.Error!usize {
    if (!at(t, i, .name)) return invalid(cx, t, i);
    return ds.indexOf(t[i].text) orelse cx.diags.fail(error.ParseError, t[i].line, "Variable {s} not found.", .{t[i].text});
}
fn number(cx: proc.ProcCtx, t: []const lex.Token, i: *usize) diag.Error!f64 {
    if (!at(t, i.* + 1, .eq)) return invalid(cx, t, i.* + 1);
    var j = i.* + 2;
    var sign: f64 = 1;
    if (at(t, j, .minus)) {
        sign = -1;
        j += 1;
    }
    if (!at(t, j, .number)) return invalid(cx, t, j);
    const x = std.fmt.parseFloat(f64, t[j].text) catch return invalid(cx, t, j);
    i.* = j + 1;
    return sign * x;
}
/// Iteration counts: below `min` is the SAS 9.4 error (live probe:
/// "The parameter value 0 is less than the minimum allowed value of 1.");
/// a non-integer value has no verified SAS reaction and stays a gap.
fn iterations(cx: proc.ProcCtx, t: []const lex.Token, i: *usize, min: f64) diag.Error!f64 {
    const line = lineOf(t, i.*);
    const word = t[i.*].text;
    const x = try number(cx, t, i);
    if (x < min) return cx.diags.fail(error.ParseError, line, "The parameter value {d} is less than the minimum allowed value of {d}.", .{ x, min });
    if (x != @trunc(x)) return gap(cx, line, "a non-integer {s}= value is not verified against SAS", .{word});
    return x;
}
/// `name<(...)>< = value | (list)>` — options that only steer the posterior
/// output (PLOTS=, DIAGNOSTICS=, STATISTICS=); every run that would use them
/// gaps at sampling in `run`.
fn skipRequest(t: []const lex.Token, i: usize) usize {
    var j = i + 1;
    if (at(t, j, .lparen)) j = proc.skipParen(t, j);
    if (at(t, j, .eq)) {
        j += 1;
        if (at(t, j, .lparen)) j = proc.skipParen(t, j) else if (at(t, j, .name)) {
            j += 1;
            if (at(t, j, .lparen)) j = proc.skipParen(t, j);
        }
    }
    return j;
}

pub fn parse(cx: proc.ProcCtx, t: []const lex.Token) diag.Error!Spec {
    var s: Spec = .{ .input = undefined };
    var name: ?[]const u8 = null;
    var qualified: ?usize = null;
    var i: usize = 2;
    while (i < t.len and !at(t, i, .semicolon) and !at(t, i, .eof)) {
        if (!at(t, i, .name)) return invalid(cx, t, i);
        const word = t[i].text;
        const line = t[i].line;
        if (eq(word, "data") and at(t, i + 1, .eq)) {
            // The SAS reaction to a repeated DATA= is not verified.
            if (name != null) return gap(cx, line, "a repeated DATA= option is not verified against SAS", .{});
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
        } else if (eq(word, "nbi")) {
            s.nbi = try iterations(cx, t, &i, 0);
        } else if (eq(word, "nmc")) {
            s.nmc = try iterations(cx, t, &i, 1);
        } else if (oneOf(word, &.{ "thin", "nthin" })) {
            s.thin = try iterations(cx, t, &i, 1);
        } else if (oneOf(word, &.{ "nthreads", "nthread" })) {
            const x = try number(cx, t, &i);
            if (x != @trunc(x) or (x < 1 and x != -1)) return gap(cx, line, "NTHREADS={d} is not verified against SAS", .{x});
            s.nthreads = x;
        } else if (eq(word, "seed")) {
            const x = try number(cx, t, &i);
            if (x != @trunc(x)) return gap(cx, line, "a non-integer SEED= is not verified against SAS", .{});
            s.seed = if (x > 0 and x <= 2147483647) x else null;
        } else if (eq(word, "samebyseed")) {
            s.samebyseed = true;
            i += 1;
        } else if (eq(word, "outpost")) {
            if (!at(t, i + 1, .eq) or !at(t, i + 2, .name)) return invalid(cx, t, i + 1);
            s.outpost = t[i + 2].text;
            i += 3;
            if (at(t, i, .dot)) i += 2;
            if (at(t, i, .lparen)) i = proc.skipParen(t, i);
        } else if (eq(word, "noclprint")) {
            s.noclprint = true;
            if (at(t, i + 1, .eq)) {
                s.noclprint_levels = try number(cx, t, &i);
                s.noclprint_explicit = true;
                if (s.noclprint_levels != @trunc(s.noclprint_levels) or s.noclprint_levels < 0) return gap(cx, line, "this NOCLPRINT= value is not verified against SAS", .{});
            } else i += 1;
        } else if (oneOf(word, &.{ "diagnostics", "diag" })) {
            s.diagnostics = true;
            i = skipRequest(t, i);
        } else if (eq(word, "dic")) {
            s.dic = true;
            i += 1;
        } else if (oneOf(word, &.{ "plots", "plot" })) {
            s.plots = true;
            i = skipRequest(t, i);
        } else if (oneOf(word, &.{ "statistics", "stats" })) {
            s.statistics = true;
            i = skipRequest(t, i);
        } else if (eq(word, "logpost")) {
            s.logpost = true;
            i += 1;
        } else if (oneOf(word, &.{ "missing", "miss" })) {
            if (!at(t, i + 1, .eq)) return invalid(cx, t, i + 1);
            const v = if (at(t, i + 2, .name)) t[i + 2].text else "";
            if (oneOf(v, &.{ "cc", "completecase" })) s.missing = .cc else if (eq(v, "ccmodely")) s.missing = .ccmodely else
            // SAS 9.4 probe: ERROR 22-322 with this expectation list.
            return cx.diags.fail(error.ParseError, lineOf(t, i + 2), "Syntax error, expecting one of the following: CCMODELY, COMPLETECASE.", .{});
            i += 3;
        } else if (oneOf(word, &.{ "singchol", "singular" })) {
            const x = try number(cx, t, &i);
            if (!(x > 0)) return gap(cx, line, "a non-positive {s}= is not verified against SAS", .{word});
            if (eq(word, "singchol")) s.singchol = x else s.singular = x;
        } else return cx.diags.fail(error.ParseError, line, "Syntax error, expecting one of the following: ;, DATA, DIAGNOSTICS, DIC, LOGPOST, MISSING, NBI, NMC, NOCLPRINT, NTHREADS, OUTPOST, PLOTS, SAMEBYSEED, SEED, SINGCHOL, SINGULAR, STATISTICS, STATS, THIN.", .{});
    }
    if (!at(t, i, .semicolon)) return invalid(cx, t, i);
    const raw = (if (name) |n| cx.lib.find(n) else proc.lastDataset(cx.lib)) orelse return cx.diags.fail(error.ParseError, 0, "PROC BGLIMM: input dataset not found", .{});
    var folded: std.ArrayList(lex.Token) = .empty;
    if (qualified) |q| {
        try folded.appendSlice(cx.arena, t[0..q]);
        try folded.append(cx.arena, .{ .tag = .name, .text = name.?, .line = t[q].line });
        try folded.appendSlice(cx.arena, t[q + 3 ..]);
    }
    s.input = try proc.procInputObs(cx.arena, raw, if (qualified != null) folded.items else t, cx.diags);
    const ds = s.input.ds;
    const upper = try std.ascii.allocUpperString(cx.arena, name orelse raw.name);
    s.data_name = if (std.mem.indexOfScalar(u8, upper, '.') == null) try std.fmt.allocPrint(cx.arena, "WORK.{s}", .{upper}) else upper;

    var bys: by.Statements = .{};
    var classes: std.ArrayList(usize) = .empty;
    var randoms: std.ArrayList(Random) = .empty;
    var model_seen = false;
    i += 1;
    while (i < t.len and !at(t, i, .eof)) {
        if (at(t, i, .semicolon)) {
            i += 1;
            continue;
        }
        var end = i;
        while (end < t.len and !at(t, end, .semicolon) and !at(t, end, .eof)) end += 1;
        if (!at(t, end, .semicolon)) return invalid(cx, t, i);
        const line = t[i].line;
        if (kw(t, i, "class")) {
            // p.1284: CLASS must precede MODEL; the SAS reaction otherwise is
            // not verified.
            if (model_seen) return gap(cx, line, "a CLASS statement after MODEL is not implemented", .{});
            var j = i + 1;
            while (j < end and !at(t, j, .slash)) {
                try classes.append(cx.arena, try column(cx, ds, t, j));
                j += 1;
                // CLASS options (ORDER=, DESC, REF=, MISSING, ...) change level
                // order and missing handling: not implemented here.
                if (at(t, j, .lparen)) return gap(cx, line, "CLASS variable options are not implemented", .{});
            }
            if (at(t, j, .slash)) return gap(cx, line, "CLASS global options are not implemented", .{});
        } else if (kw(t, i, "model")) {
            if (model_seen) return gap(cx, line, "a second MODEL statement is not verified against SAS", .{});
            s.class_cols = classes.items;
            try parseModel(cx, ds, t, i + 1, end, &s);
            model_seen = true;
        } else if (kw(t, i, "random")) {
            try randoms.append(cx.arena, try parseRandom(cx, ds, t, i + 1, end));
        } else if (kw(t, i, "by")) {
            var j = i;
            try bys.read(cx.arena, t, &j);
        } else if (kw(t, i, "repeated") or kw(t, i, "estimate")) {
            return gap(cx, line, "the {s} statement is not implemented", .{t[i].text});
        } else if (kw(t, i, "freq") or kw(t, i, "weight") or kw(t, i, "effect")) {
            // Chapter 31 has no FREQ/WEIGHT/EFFECT statement; SAS 9.4 probe
            // for FREQ: ERROR 180-322.
            return cx.diags.fail(error.ParseError, line, "Statement is not valid or it is used out of proper order.", .{});
        } else if (at(t, i, .name) and !kw(t, i, "x") and parser.isMidStepSkippable(t[i].text)) {
            try parser.noteUnexecuted(cx.diags, t[i..end]);
        } else if (!kw(t, i, "where")) return invalid(cx, t, i);
        i = end + 1;
    }
    // SAS 9.4 probe wording.
    if (!model_seen) return cx.diags.fail(error.ParseError, 0, "Invalid or missing MODEL statement.", .{});
    if (classes.items.len != s.class_cols.len) return gap(cx, 0, "a CLASS statement after MODEL is not implemented", .{});
    s.randoms = randoms.items;
    for (s.randoms) |r| {
        for (r.effects) |c| if (std.mem.indexOfScalar(usize, s.class_cols, c) == null) return gap(cx, 0, "a continuous RANDOM effect is not implemented", .{});
        if (r.subject) |c| if (std.mem.indexOfScalar(usize, s.class_cols, c) == null) return gap(cx, 0, "a SUBJECT= variable that is not a CLASS variable is not implemented", .{});
    }
    // Only the last BY statement is used (p.1283).
    const pb = try bys.resolve(cx.arena, ds, cx.diags);
    const cols = try cx.arena.alloc(usize, pb.names.len);
    for (pb.names, 0..) |n, k| cols[k] = ds.indexOf(n).?;
    s.by_cols = cols;
    s.by_desc = pb.desc;
    s.notsorted = pb.notsorted;
    return s;
}

/// MODEL response = effects / options;  MODEL events/trials = effects / options;
fn parseModel(cx: proc.ProcCtx, ds: *const Dataset, t: []const lex.Token, start: usize, end: usize, s: *Spec) diag.Error!void {
    var i = start;
    s.response = try column(cx, ds, t, i);
    i += 1;
    if (at(t, i, .slash)) {
        s.trials = try column(cx, ds, t, i + 1);
        i += 2;
    }
    if (ds.columns.items[s.response].type != .num or (s.trials != null and ds.columns.items[s.trials.?].type != .num))
        return gap(cx, t[start].line, "a character response is not implemented", .{});
    if (at(t, i, .lparen)) return gap(cx, t[i].line, "MODEL response options are not implemented", .{});
    if (!at(t, i, .eq)) return invalid(cx, t, i);
    i += 1;
    var effects: std.ArrayList(usize) = .empty;
    while (i < end and !at(t, i, .slash)) : (i += 1) {
        if (!at(t, i, .name) or at(t, i + 1, .star) or at(t, i + 1, .lparen) or at(t, i + 1, .pipe) or at(t, i + 1, .at))
            return gap(cx, t[i].line, "MODEL effects other than main effects are not implemented", .{});
        try effects.append(cx.arena, try column(cx, ds, t, i));
    }
    s.effects = effects.items;
    if (at(t, i, .slash)) i += 1;
    while (i < end) : (i += 1) {
        if (kw(t, i, "noint")) {
            s.noint = true;
        } else return gap(cx, lineOf(t, i), "MODEL option {s} is not implemented", .{t[i].text});
    }
}

/// RANDOM effects < / SUBJECT=variable >; other options belong to the
/// random-effects tickets.
fn parseRandom(cx: proc.ProcCtx, ds: *const Dataset, t: []const lex.Token, start: usize, end: usize) diag.Error!Random {
    var r: Random = .{};
    var effects: std.ArrayList(usize) = .empty;
    var i = start;
    if (i == end or at(t, i, .slash)) return invalid(cx, t, i);
    while (i < end and !at(t, i, .slash)) : (i += 1) {
        if (oneOf(t[i].text, &.{ "int", "intercept" }) and at(t, i, .name)) {
            r.intercept = true;
        } else {
            if (!at(t, i, .name) or at(t, i + 1, .star) or at(t, i + 1, .lparen))
                return gap(cx, lineOf(t, i), "RANDOM effects other than main effects are not implemented", .{});
            try effects.append(cx.arena, try column(cx, ds, t, i));
        }
    }
    r.effects = effects.items;
    if (at(t, i, .slash)) i += 1;
    while (i < end) {
        if (oneOf(t[i].text, &.{ "subject", "sub" }) and at(t, i + 1, .eq)) {
            r.subject = try column(cx, ds, t, i + 2);
            i += 3;
            if (i < end and !at(t, i, .name)) return gap(cx, lineOf(t, i), "a SUBJECT= effect that is not a single variable is not implemented", .{});
        } else return gap(cx, lineOf(t, i), "RANDOM option {s} is not implemented", .{t[i].text});
    }
    return r;
}

/// One CLASS variable's levels in one BY group.
pub const ClassInfo = struct { col: usize, labels: []const []const u8 };

/// One BY group after observation selection.
pub const Selected = struct {
    read: usize = 0,
    used: usize = 0,
    events: f64 = 0,
    trials: f64 = 0,
    /// Used observations whose response is missing (modelled under CCMODELY).
    missing_responses: usize = 0,
    /// Observations dropped for an invalid events/trials response.
    invalid: usize = 0,
    include: []const bool = &.{},
    classes: []const ClassInfo = &.{},
};

/// Covariates: MODEL effects, RANDOM effects and SUBJECT= variables
/// (p.1278: observations with missing covariates are discarded).
fn covariates(a: A, s: Spec) ![]const usize {
    var cols: std.ArrayList(usize) = .empty;
    try cols.appendSlice(a, s.effects);
    for (s.randoms) |r| {
        try cols.appendSlice(a, r.effects);
        if (r.subject) |c| try cols.append(a, c);
    }
    return cols.items;
}

/// Observation selection, verified against SAS 9.4 probes (2026-11-28):
/// a missing covariate drops the row silently; missing or invalid trials
/// (<= 0, below the events, or negative events) drop it with the SAS
/// warning; a missing response is kept and modelled under CCMODELY (counted
/// as used, not in the event/trial sums) and dropped under MISSING=CC.
/// A missing value of a CLASS variable that no effect uses has no verified
/// rule: error.Unverified.
pub fn select(a: A, s: Spec, rows: []const []const Value) error{ OutOfMemory, Unverified }!Selected {
    var g: Selected = .{ .read = rows.len };
    const cov = try covariates(a, s);
    const include = try a.alloc(bool, rows.len);
    for (rows, include) |r, *inc| {
        inc.* = false;
        for (s.class_cols) |c| if (missing(r[c]) and std.mem.indexOfScalar(usize, cov, c) == null) return error.Unverified;
        var drop = false;
        for (cov) |c| if (missing(r[c])) {
            drop = true;
        };
        if (drop) continue;
        const y = r[s.response];
        if (s.trials) |tc| {
            const n = r[tc];
            if (missing(n) or n.num <= 0 or (!missing(y) and (y.num < 0 or y.num > n.num))) {
                g.invalid += 1;
                continue;
            }
        }
        if (missing(y)) {
            if (s.missing == .cc) continue;
            g.missing_responses += 1;
        } else if (s.trials) |tc| {
            g.events += y.num;
            g.trials += r[tc].num;
        }
        inc.* = true;
        g.used += 1;
    }
    g.include = include;
    return g;
}

/// Per-BY-group selections and class levels; raises the documented BY
/// ordering error and the SAS empty-input error.
pub fn plan(cx: proc.ProcCtx, s: Spec) diag.Error![]Selected {
    // SAS 9.4 probe wording for an input data set with no observations.
    if (s.input.ds.rows.items.len == 0) return cx.diags.fail(error.ParseError, 0, "No observations exist in the input data set.", .{});
    const slices = try by.checkedSlices(cx.arena, s.input.ds, s.by_cols, s.by_desc, s.notsorted, cx.diags);
    const groups = try cx.arena.alloc(Selected, slices.len);
    for (slices, groups) |slice, *group| {
        group.* = select(cx.arena, s, slice.rows) catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            error.Unverified => return gap(cx, 0, "a missing value of a CLASS variable that no effect uses is not implemented", .{}),
        };
        if (group.invalid > 0) {
            try cx.diags.warn(0, "Some observations with invalid response values have been deleted. Either the number of trials was less than or equal to zero or less than the number of events, or the number of events was negative.", .{});
            if (s.by_cols.len > 0) try by.reportNote(cx.arena, cx.diags, s.input.ds, slice.rows[0], s.by_cols);
        }
        if (group.used == 0) return gap(cx, 0, "a BY group without usable observations is not verified against SAS", .{});
        const infos = try cx.arena.alloc(ClassInfo, s.class_cols.len);
        for (s.class_cols, infos) |c, *info| {
            const lv = try levels.build(cx.arena, s.input.ds, slice.rows, c, .{ .include_rows = group.include });
            const labels = try cx.arena.alloc([]const u8, lv.levels.len);
            for (lv.levels, labels) |l, *out| out.* = std.mem.trim(u8, l.label, " ");
            info.* = .{ .col = c, .labels = labels };
        }
        group.classes = infos;
    }
    return groups;
}

fn row2(a: A, out: *Out, label: []const u8, value: []const u8) !void {
    try out.appendSlice(a, label);
    try out.appendNTimes(a, ' ', 29 - label.len);
    try out.appendSlice(a, value);
    try out.appendNTimes(a, ' ', 25 - value.len);
    try out.append(a, '\n');
}

/// "Model Information": label column 29 wide, value column 25 wide, title
/// centred by floor; a value wider than 25 wraps after its last comma that
/// fits. Verified: binomial logit (events/trials), SEED= given, one thread,
/// the first BY group or SAMEBYSEED (later groups continue the SAS stream).
pub fn renderModelInfo(a: A, out: *Out, s: Spec, g: Selected, group_index: usize) error{ OutOfMemory, Unverified }!void {
    if (!s.binomial() or s.seed == null or s.nthreads != 1) return error.Unverified;
    if (group_index > 0 and !s.samebyseed) return error.Unverified;
    const random = s.randoms.len > 0;
    if (random and !(s.randoms.len == 1 and s.randoms[0].intercept and s.randoms[0].effects.len == 0)) return error.Unverified;
    if (s.effects.len == 0) return error.Unverified;
    const modelled = g.missing_responses > 0;
    const algorithm: []const u8 = if (random and modelled) "Gamerman, Conjugate, Direct" else if (random) "Gamerman, Conjugate" else if (modelled) "Gamerman, Direct" else return error.Unverified;
    const title = "Model Information";
    try out.appendNTimes(a, ' ', (29 + 25 - title.len) / 2);
    try out.print(a, "{s}\n\n", .{title});
    if (s.data_name.len > 25) return error.Unverified;
    try row2(a, out, "Data Set", s.data_name);
    try row2(a, out, "Response Variable", s.input.ds.columns.items[s.response].name);
    try row2(a, out, "Distribution", "Binomial");
    try row2(a, out, "Link Function", "Logit");
    try row2(a, out, "Fixed Effects Included", "Yes");
    try row2(a, out, "Random Effects Included", if (random) "Yes" else "No");
    if (algorithm.len > 25) {
        const cut = std.mem.lastIndexOf(u8, algorithm[0..25], ", ").? + 1;
        try row2(a, out, "Sampling Algorithm", algorithm[0..cut]);
        try row2(a, out, "", algorithm[cut + 1 ..]);
    } else try row2(a, out, "Sampling Algorithm", algorithm);
    try row2(a, out, "Burn-In Size", try std.fmt.allocPrint(a, "{d}", .{s.nbi}));
    try row2(a, out, "Simulation Size", try std.fmt.allocPrint(a, "{d}", .{s.nmc}));
    try row2(a, out, "Thinning", try std.fmt.allocPrint(a, "{d}", .{s.thin}));
    try row2(a, out, "Random Number Seed", try std.fmt.allocPrint(a, "{d}", .{s.seed.?}));
    try row2(a, out, "Number of Threads", "1");
}

/// "Class Level Information": Class column as wide as the longest name (at
/// least 5), Levels right-aligned in 10, Values left-aligned after 4 blanks
/// and padded to the widest, title centred by floor, then a one-blank line.
/// NOCLPRINT alone suppresses the table (renders nothing); NOCLPRINT=n and
/// variables at or above the default 200 levels are not verified.
pub fn renderClassLevels(a: A, out: *Out, s: Spec, g: Selected) error{ OutOfMemory, Unverified }!void {
    if (s.noclprint and !s.noclprint_explicit) return;
    if (s.noclprint_explicit or g.classes.len == 0) return error.Unverified;
    var name_w: usize = 5;
    var values_w: usize = 6;
    const values = try a.alloc([]const u8, g.classes.len);
    for (g.classes, values) |c, *v| {
        if (@as(f64, @floatFromInt(c.labels.len)) >= s.noclprint_levels) return error.Unverified;
        name_w = @max(name_w, s.input.ds.columns.items[c.col].name.len);
        v.* = try std.mem.join(a, " ", c.labels);
        values_w = @max(values_w, v.*.len);
    }
    const title = "Class Level Information";
    const total = name_w + 10 + 4 + values_w;
    if (total > title.len) try out.appendNTimes(a, ' ', (total - title.len) / 2);
    try out.print(a, "{s}\n \n", .{title});
    try out.appendSlice(a, "Class");
    try out.appendNTimes(a, ' ', name_w - 5);
    try out.appendSlice(a, "    Levels    Values");
    try out.appendSlice(a, "\n\n");
    for (g.classes, values) |c, v| {
        const n = s.input.ds.columns.items[c.col].name;
        const k = try std.fmt.allocPrint(a, "{d}", .{c.labels.len});
        try out.appendSlice(a, n);
        try out.appendNTimes(a, ' ', name_w - n.len + 10 - k.len);
        try out.print(a, "{s}    {s}", .{ k, v });
        try out.appendNTimes(a, ' ', values_w - v.len);
        try out.append(a, '\n');
    }
}

/// "Number of Observations": values right-aligned 12 columns past the
/// longest label, title centred by floor; events/trials rows for binomial.
pub fn renderNObs(a: A, out: *Out, s: Spec, g: Selected) error{ OutOfMemory, Unverified }!void {
    if (!s.binomial()) return error.Unverified;
    const labels = [_][]const u8{ "Number of Observations Read", "Number of Observations Used", "Number of Events", "Number of Trials" };
    const vals = [_]f64{ @floatFromInt(g.read), @floatFromInt(g.used), g.events, g.trials };
    const width = labels[0].len + 12;
    const title = "Number of Observations";
    try out.appendNTimes(a, ' ', (width - title.len) / 2);
    try out.print(a, "{s}\n\n", .{title});
    for (labels, vals) |l, x| {
        if (x != @trunc(x)) return error.Unverified;
        const v = try std.fmt.allocPrint(a, "{d}", .{x});
        if (v.len > 11) return error.Unverified;
        try out.appendSlice(a, l);
        try out.appendNTimes(a, ' ', width - l.len - v.len);
        try out.print(a, "{s}\n", .{v});
    }
}

fn twoColumn(a: A, out: *Out, title: []const u8, rows: []const [2][]const u8) !void {
    var w0: usize = "Parameter".len;
    var w1: usize = "Prior".len;
    for (rows) |r| {
        w0 = @max(w0, r[0].len);
        w1 = @max(w1, r[1].len);
    }
    const total = w0 + 4 + w1;
    if (total > title.len) try out.appendNTimes(a, ' ', (total - title.len) / 2);
    try out.print(a, "{s}\n \n", .{title});
    try out.appendSlice(a, "Parameter");
    try out.appendNTimes(a, ' ', w0 - 9 + 4);
    try out.appendSlice(a, "Prior");
    try out.appendSlice(a, "\n\n");
    for (rows) |r| {
        try out.appendSlice(a, r[0]);
        try out.appendNTimes(a, ' ', w0 - r[0].len + 4);
        try out.appendSlice(a, r[1]);
        try out.appendNTimes(a, ' ', w1 - r[1].len);
        try out.append(a, '\n');
    }
}

/// "Priors for Fixed Effects" and, with one RANDOM intercept, "Priors for
/// Scale and Covariance Parameters". Verified: NOINT main effects (a CLASS
/// effect names one parameter per level, "Group A"; a continuous one its
/// variable), the default constant prior, and the default inverse gamma
/// (shape 2, scale 2) of a single random intercept.
pub fn renderPriors(a: A, out: *Out, s: Spec, g: Selected) error{ OutOfMemory, Unverified }!void {
    if (!s.noint) return error.Unverified;
    var rows: std.ArrayList([2][]const u8) = .empty;
    for (s.effects) |c| {
        const n = s.input.ds.columns.items[c].name;
        for (g.classes) |info| {
            if (info.col != c) continue;
            for (info.labels) |l| try rows.append(a, .{ try std.fmt.allocPrint(a, "{s} {s}", .{ n, l }), "Constant" });
            break;
        } else try rows.append(a, .{ n, "Constant" });
    }
    try twoColumn(a, out, "Priors for Fixed Effects", rows.items);
    if (s.randoms.len == 0) return;
    if (!(s.randoms.len == 1 and s.randoms[0].intercept and s.randoms[0].effects.len == 0)) return error.Unverified;
    try out.appendSlice(a, "\n\n");
    try twoColumn(a, out, "Priors for Scale and Covariance Parameters", &.{.{ "Random Var", "Inverse Gamma (Shape=2, Scale=2)" }});
}

pub fn run(cx: proc.ProcCtx, out: *Out, t: []const lex.Token) diag.Error!void {
    _ = out;
    const s = try parse(cx, t);
    _ = try plan(cx, s);
    if (s.outpost != null) return gap(cx, 0, "OUTPOST= (posterior samples data set) is not implemented", .{});
    // Every listing continues after the start tables with posterior
    // summaries and diagnostics drawn from the SAS random stream.
    return gap(cx, 0, "posterior sampling (SAS random stream) is not implemented; no estimates are printed", .{});
}

test {
    _ = @import("bglimm_tests.zig");
}
