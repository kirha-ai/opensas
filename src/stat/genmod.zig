//! PROC GENMOD (SAS/STAT 15.4 ch.51) — STAT-GENMOD-001: PROC statement options,
//! variable roles (BY/CLASS/MODEL/FREQ/WEIGHT/STRATA) and observation selection.
//! Physical PDF pp.3509–3514 (PROC options), 3525 (BY), 3541 (FREQ), 3565–3567
//! (STRATA, WEIGHT), 3616 (Missing Values).
//!
//! STAT-GENMOD-002 adds the default listing for the Normal model with an
//! identity or log link and ML scale (kernel in genmod_fit.zig).
//!
//! STAT-GENMOD-003 adds the events/trials binomial-logit model with CLASS main
//! effects and LRCI/WALDCI (genmod_logit.zig, kernel genmod_binomial.zig) and
//! the MODEL option table (unknown option: user error; documented: gap).
//!
//! STAT-GENMOD-001 close-out: FREQ and WEIGHT in the Normal fit, the
//! "Missing Values" line, and the SAS 9.4 rules for repeated declarations,
//! STRATA without EXACT and empty / no-valid inputs (verified against SAS).
//!
//! ponytail: every other valid step (other DIST=/LINK=, CLASS designs, FREQ/WEIGHT
//! with OUTPUT or the binomial model, MODEL options, unfinished OUTPUT keywords and all later statements) still ends in a
//! D-009 gap (exit 2) with NOTHING printed, so a GENMOD step can never
//! silently succeed. `parse` and `prepare` are the parameter object and
//! selected-observation interface later tickets build on.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const parser = @import("../parser.zig");
const lex = @import("../lexer.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Value = @import("../value.zig").Value;
const by = @import("by_groups.zig");
const classes = @import("class_levels.zig");
const selection = @import("data_selection.zig");
const fit = @import("genmod_fit.zig");
const output = @import("genmod_output.zig");
const logit = @import("genmod_logit.zig");
const kernel = @import("genmod_binomial.zig");
const genmod_ods = @import("genmod_ods.zig");
const chiTail = @import("logistic_fit.zig").chiTail;
const format = @import("../format.zig");
const io = @import("../io.zig");
const effectplot = @import("effectplot.zig");
const A = std.mem.Allocator;
const Out = std.ArrayList(u8);
const eq = std.ascii.eqlIgnoreCase;

pub const Stratum = struct { column: usize, missing: bool = false };
/// STAT-GENMOD-003 CLASS options (pp.3514–3516) in effect for one CLASS
/// variable, after the variable options have overridden the global ones.
/// GLM: REF= puts the level last. REFERENCE/EFFECT (full rank, SAS 9.4
/// verified 2026-11-29): the level order is kept and the reference level
/// codes 0 (REFERENCE) or -1 (EFFECT) in every design column.
pub const Param = enum { glm, reference, effect, ordinal, poly, orthpoly, orthref, ortheffect, orthordinal };
/// STAT-GENMOD-003 decimal codings (ORDINAL/THERMOMETER, POLYNOMIAL,
/// ORTHPOLY; SAS 9.4 verified 2026-11-29): `x` is levels*m row-major, one
/// row per level; `labels` name the m parameters.
pub const Coding = struct { m: usize, x: []const f64, labels: []const []const u8 };
pub const ClassOption = struct {
    order: ?classes.Order = null,
    param: ?Param = null,
    descending: bool = false,
    ref: ?classes.Reference = null,
    /// MISSING: blank (character) values form a level (SAS 9.4 verified).
    missing: bool = false,
};
pub const Check = enum { covariates, none, all };

pub const Spec = struct {
    input: proc.ProcInput,
    /// Input data set name as written (or the last data set), for Model Information.
    data_name: []const u8 = "",
    /// Data set options on DATA= (where they may filter rows) and a WHERE statement.
    data_options: bool = false,
    where_statement: bool = false,
    /// Constant OBS=/FIRSTOBS= values among the DATA= options (null: absent);
    /// any other data set option that may filter rows sets `other_filter`.
    obs_option: ?usize = null,
    firstobs_option: ?usize = null,
    other_filter: bool = false,
    /// Observations in the DATA= member before any filter.
    raw_rows: usize = 0,
    /// A FORMAT statement in the step names a variable other than a CLASS one.
    format_nonclass: bool = false,
    /// RORDER= written on the PROC statement (it draws a NOTE when unused).
    rorder_given: bool = false,
    // PROC statement (p.3509): defaults are the documented ones.
    descending: bool = false,
    exact_only: bool = false,
    namelen: usize = 20,
    order: classes.Order = .formatted,
    rorder: classes.Order = .formatted,
    /// STAT-GENMOD-004 response variable options (p.3545): MODEL y(DESCENDING),
    /// y(EVENT='c'), y(REF='c'). The quoted category is the formatted value.
    response_descending: bool = false,
    response_event: ?classes.Reference = null,
    response_ref: ?classes.Reference = null,
    /// STAT-GENMOD-003 response option ORDER= (overrides RORDER=).
    response_order: ?classes.Order = null,
    // Roles.
    by_cols: []const usize = &.{},
    by_desc: []const bool = &.{},
    notsorted: bool = false,
    class: []const usize = &.{},
    /// One entry per `class` variable (STAT-GENMOD-003).
    class_options: []const ClassOption = &.{},
    /// MODEL option NOINT (p.3551, STAT-GENMOD-003).
    noint: bool = false,
    response: usize = 0,
    trials: ?usize = null,
    effects: []const usize = &.{},
    dist: ?[]const u8 = null,
    link: ?[]const u8 = null,
    /// MODEL options other than DIST=/LINK=, by name, in source order.
    model_options: []const []const u8 = &.{},
    frequency: ?usize = null,
    weight: ?usize = null,
    strata: []const Stratum = &.{},
    strata_check: Check = .covariates,
    strata_nosummary: bool = false,
    strata_info: bool = false,
    exact: bool = false,
    /// Variables of earlier (ignored) MODEL statements: SAS 9.4 still drops
    /// observations missing on them (verified, STAT-GENMOD-001 close-out).
    earlier_model: []const usize = &.{},
    /// Statements owned by later GENMOD tickets, by name, in source order.
    later: []const []const u8 = &.{},
    /// STAT-COMMON-024: EFFECTPLOT statements in source order.
    effectplots: []const effectplot.Spec = &.{},
    /// OUTPUT statement (p.3555): OUT= member and keyword=name requests in source order.
    output: ?output.Request = null,
};

/// One BY group's selected observations. `rows` indexes the supplied slice.
pub const Selection = struct {
    read: usize,
    used: usize,
    /// Truncated FREQ totals (equal to the counts when there is no FREQ).
    frequency_read: f64,
    frequency_used: f64,
    /// Observations dropped for a missing response/trials/effect/CLASS/STRATA value.
    missing: usize,
    /// Observations dropped for a FREQ value that is missing or less than 1.
    bad_frequency: usize,
    /// Observations dropped for a WEIGHT value that is missing or not positive.
    bad_weight: usize,
    rows: []const usize,
    frequency: []const f64,
    weight: []const f64,
    /// One entry per CLASS variable, levelized over the used observations.
    levels: []const classes.Levels,
    /// Per CLASS variable: the reference level index under a full-rank
    /// PARAM= (REFERENCE, EFFECT), null under GLM.
    refs: []const ?usize = &.{},
    /// Per CLASS variable: the decimal coding (ORDINAL, POLY, ORTHPOLY), else null.
    codings: []const ?Coding = &.{},
};

/// The decimal coding of one CLASS variable (SAS 9.4 verified 2026-11-29):
/// ORDINAL/THERMOMETER: level l has 1 in columns 0..l-1 (the first level is
/// all zeros; parameters named by levels 2..n). POLY: column j holds v^(j+1),
/// v the numeric value of a numeric CLASS variable, else the level index
/// 1..n (parameters POLYj). ORTHPOLY: the polynomials in v orthogonal over the
/// levels (equal weights), monic three-term recurrence, each column scaled
/// to a sum of squares n (parameters OPOLYj).
fn decimalCoding(a: A, l: classes.Levels, param: Param, numeric: bool) !Coding {
    const n = l.levels.len;
    const m = n - 1;
    const x = try a.alloc(f64, n * m);
    const labels = try a.alloc([]const u8, m);
    const v = try a.alloc(f64, n);
    for (v, 0..) |*vi, k| vi.* = if (numeric) l.levels[k].value.num else @floatFromInt(k + 1);
    switch (param) {
        .ordinal => {
            for (0..n) |r| for (0..m) |j| {
                x[r * m + j] = if (r > j) 1 else 0;
            };
            for (labels, 1..) |*lab, k| lab.* = std.mem.trim(u8, l.levels[k].label, " ");
        },
        .poly => {
            for (0..n) |r| {
                var pw: f64 = 1;
                for (0..m) |j| {
                    pw *= v[r];
                    x[r * m + j] = pw;
                }
            }
            for (labels, 1..) |*lab, k| lab.* = try std.fmt.allocPrint(a, "POLY{d}", .{k});
        },
        .orthpoly => {
            const prev = try a.alloc(f64, n);
            const cur = try a.alloc(f64, n);
            const next = try a.alloc(f64, n);
            @memset(prev, 0);
            @memset(cur, 1);
            var prev_ss: f64 = 0;
            var cur_ss: f64 = @floatFromInt(n);
            for (0..m) |j| {
                var num: f64 = 0;
                for (0..n) |r| num += v[r] * cur[r] * cur[r];
                const alpha = num / cur_ss;
                const beta = if (j == 0) 0 else cur_ss / prev_ss;
                var ss: f64 = 0;
                for (0..n) |r| {
                    next[r] = (v[r] - alpha) * cur[r] - beta * prev[r];
                    ss += next[r] * next[r];
                }
                const scale = @sqrt(@as(f64, @floatFromInt(n)) / ss);
                for (0..n) |r| x[r * m + j] = next[r] * scale;
                @memcpy(prev, cur);
                @memcpy(cur, next);
                prev_ss = cur_ss;
                cur_ss = ss;
            }
            for (labels, 1..) |*lab, k| lab.* = try std.fmt.allocPrint(a, "OPOLY{d}", .{k});
        },
        .orthref, .ortheffect, .orthordinal => {
            // SAS 9.4 (verified 2026-11-29, 5 levels): the REFERENCE (last
            // level), EFFECT (last level -1) or ORDINAL coding, Gram-Schmidt
            // orthogonalized over the levels after the intercept, each column
            // scaled to a sum of squares n. ORTHOTHERM equals ORTHORDINAL.
            for (0..n) |r| for (0..m) |j| {
                x[r * m + j] = switch (param) {
                    .orthref => if (r == j) 1 else 0,
                    .ortheffect => if (r == j) 1 else if (r == n - 1) -1 else 0,
                    else => if (r > j) 1 else 0,
                };
            };
            const basis = try a.alloc(f64, n * (m + 1)); // column-major, column 0 = intercept
            for (0..n) |r| basis[r] = 1;
            for (0..m) |j| {
                const col = basis[(j + 1) * n ..][0..n];
                for (0..n) |r| col[r] = x[r * m + j];
                for (0..j + 1) |prev| {
                    const q = basis[prev * n ..][0..n];
                    var dot: f64 = 0;
                    var qq: f64 = 0;
                    for (0..n) |r| {
                        dot += col[r] * q[r];
                        qq += q[r] * q[r];
                    }
                    for (0..n) |r| col[r] -= dot / qq * q[r];
                }
                var ss: f64 = 0;
                for (col) |v2| ss += v2 * v2;
                const scale = @sqrt(@as(f64, @floatFromInt(n)) / ss);
                for (0..n) |r| {
                    col[r] *= scale;
                    x[r * m + j] = col[r];
                }
            }
            const prefix: []const u8 = switch (param) {
                .orthref => "OREF",
                .ortheffect => "OEFF",
                else => "OORD",
            };
            for (labels, 1..) |*lab, k| lab.* = try std.fmt.allocPrint(a, "{s}{d}", .{ prefix, k });
        },
        else => unreachable,
    }
    return .{ .m = m, .x = x, .labels = labels };
}

const later_statements = [_][]const u8{ "assess", "assessment", "bayes", "code", "contrast", "deviance", "estimate", "exactoptions", "fwdlink", "invlink", "lsmeans", "lsmestimate", "repeated", "slice", "store", "variance", "zeromodel" };

fn oneOf(name: []const u8, list: []const []const u8) bool {
    for (list) |v| if (eq(name, v)) return true;
    return false;
}
fn at(t: []const lex.Token, i: usize, tag: lex.Tag) bool {
    return i < t.len and t[i].tag == tag;
}
fn kw(t: []const lex.Token, i: usize, text: []const u8) bool {
    return at(t, i, .name) and eq(t[i].text, text);
}
fn line(t: []const lex.Token, i: usize) usize {
    return if (i < t.len) t[i].line else 0;
}
fn invalid(cx: proc.ProcCtx, t: []const lex.Token, i: usize) diag.Error {
    return cx.diags.fail(error.ParseError, line(t, i), "PROC GENMOD: invalid statement or token {s}", .{if (i < t.len and t[i].text.len > 0) t[i].text else "<end or operator>"});
}
fn orderValue(cx: proc.ProcCtx, t: []const lex.Token, i: usize) diag.Error!classes.Order {
    if (kw(t, i, "data")) return .data;
    if (kw(t, i, "formatted")) return .formatted;
    if (kw(t, i, "freq")) return .freq;
    if (kw(t, i, "internal")) return .internal;
    return cx.diags.fail(error.ParseError, line(t, i), "PROC GENMOD: ORDER=/RORDER= must be DATA, FORMATTED, FREQ or INTERNAL", .{});
}
/// One CLASS option at `i` (p.3514): DESCENDING, ORDER=, REF= and, as a
/// global option, PARAM=GLM. The other documented options are loud gaps;
/// anything else is a syntax error. Returns the index after the option.
fn classOption(cx: proc.ProcCtx, t: []const lex.Token, i: usize, item: *ClassOption, global: bool) diag.Error!usize {
    if (!at(t, i, .name)) return invalid(cx, t, i);
    const option = t[i].text;
    if (eq(option, "descending") or eq(option, "desc")) {
        item.descending = true;
        return i + 1;
    }
    if (eq(option, "order") and at(t, i + 1, .eq)) {
        item.order = try orderValue(cx, t, i + 2);
        return i + 3;
    }
    if (eq(option, "ref") and at(t, i + 1, .eq)) {
        if (at(t, i + 2, .string)) {
            // p.3516: a level value only as a variable option.
            if (global) return invalid(cx, t, i + 2);
            item.ref = .{ .label = std.mem.trimEnd(u8, t[i + 2].text, " ") };
        } else if (kw(t, i + 2, "first")) item.ref = .first else if (kw(t, i + 2, "last")) item.ref = .last else {
            // SAS 9.4 (verified 2026-11-29, `drug(ref=C)`): a syntax error.
            try cx.diags.numberedError("22-322", "Syntax error, expecting one of the following: a quoted string, FIRST, LAST.");
            try cx.diags.numberedError("202-322", "The option or parameter is not recognized and will be ignored.");
            return error.ParseError;
        }
        return i + 3;
    }
    if (eq(option, "param") and at(t, i + 1, .eq)) {
        if (kw(t, i + 2, "glm")) item.param = .glm else if (kw(t, i + 2, "ref") or kw(t, i + 2, "reference")) item.param = .reference else if (kw(t, i + 2, "effect")) item.param = .effect else if (kw(t, i + 2, "ordinal") or kw(t, i + 2, "thermometer")) item.param = .ordinal else if (kw(t, i + 2, "poly") or kw(t, i + 2, "polynomial")) item.param = .poly else if (kw(t, i + 2, "orthpoly")) item.param = .orthpoly else if (kw(t, i + 2, "orthref")) item.param = .orthref else if (kw(t, i + 2, "ortheffect")) item.param = .ortheffect else if (kw(t, i + 2, "orthordinal") or kw(t, i + 2, "orthotherm")) item.param = .orthordinal else return invalid(cx, t, i + 2);
        return i + 3;
    }
    if (eq(option, "missing")) {
        item.missing = true;
        return i + 1;
    }
    if (oneOf(option, &.{ "truncate", "cprefix", "lprefix" }))
        return proc.failGap(cx.diags, t[i].line, "PROC GENMOD: the CLASS option {s} is not implemented (STAT-GENMOD-003)", .{option});
    return invalid(cx, t, i);
}

fn column(cx: proc.ProcCtx, ds: *const Dataset, t: []const lex.Token, i: usize, role: []const u8) diag.Error!usize {
    if (!at(t, i, .name)) return invalid(cx, t, i);
    return ds.indexOf(t[i].text) orelse cx.diags.fail(error.ParseError, t[i].line, "PROC GENMOD: variable {s} in the {s} statement is not on the input data set", .{ t[i].text, role });
}
fn numericColumn(cx: proc.ProcCtx, ds: *const Dataset, t: []const lex.Token, i: usize, role: []const u8) diag.Error!usize {
    const ci = try column(cx, ds, t, i, role);
    if (ds.columns.items[ci].type != .num) return cx.diags.fail(error.ParseError, t[i].line, "PROC GENMOD: variable {s} in the {s} statement must be numeric", .{ t[i].text, role });
    return ci;
}
fn has(list: []const usize, v: usize) bool {
    return std.mem.indexOfScalar(usize, list, v) != null;
}

/// OUTPUT <OUT=data-set> <keyword=name ...> (p.3555). Unknown keywords and
/// malformed syntax are user errors; documented shapes that are not computed
/// (and rules the section does not state) are loud gaps.
fn parseOutput(cx: proc.ProcCtx, t: []const lex.Token, start: usize, end: usize, repeated: bool) diag.Error!output.Request {
    const a = cx.arena;
    if (repeated) return proc.failGap(cx.diags, t[start].line, "PROC GENMOD: more than one OUTPUT statement is not verified", .{});
    var request: output.Request = .{ .name = "" };
    var items: std.ArrayList(output.Item) = .empty;
    var out_seen = false;
    var j = start + 1;
    while (j < end) {
        if (!at(t, j, .name) or !at(t, j + 1, .eq)) return invalid(cx, t, j);
        const word = t[j].text;
        j += 2;
        if (j >= end) return invalid(cx, t, j - 1);
        if (eq(word, "out")) {
            if (out_seen) return proc.failGap(cx.diags, t[j].line, "PROC GENMOD: a repeated OUTPUT OUT= is not verified", .{});
            out_seen = true;
            if (!at(t, j, .name)) return invalid(cx, t, j);
            request.name = t[j].text;
            j += 1;
            if (j < end and at(t, j, .dot)) {
                if (j + 1 >= end or !at(t, j + 1, .name)) return invalid(cx, t, j);
                request.name = try std.fmt.allocPrint(a, "{s}.{s}", .{ request.name, t[j + 1].text });
                j += 2;
            }
            if (j < end and at(t, j, .lparen)) return proc.failGap(cx.diags, t[j].line, "PROC GENMOD: data set options on OUTPUT OUT= are not implemented (STAT-GENMOD-018)", .{});
            continue;
        }
        const k = output.kind(word) orelse {
            if (output.documentedGap(word)) return proc.failGap(cx.diags, t[j].line, "PROC GENMOD: OUTPUT keyword {s}= is not implemented (STAT-GENMOD-018)", .{word});
            return cx.diags.fail(error.ParseError, t[j].line, "PROC GENMOD: {s} is not a valid OUTPUT statement keyword", .{word});
        };
        // p.3556: only the DFBETA family takes a parenthesized list or _ALL_.
        if (!at(t, j, .name)) return invalid(cx, t, j);
        for (items.items) |item| {
            if (item.kind == k) return proc.failGap(cx.diags, t[j].line, "PROC GENMOD: a repeated OUTPUT keyword {s}= is not verified", .{word});
            if (eq(item.name, t[j].text)) return proc.failGap(cx.diags, t[j].line, "PROC GENMOD: OUTPUT variable name {s} used twice is not verified", .{t[j].text});
        }
        try items.append(a, .{ .kind = k, .name = t[j].text });
        j += 1;
    }
    if (!out_seen) return proc.failGap(cx.diags, t[start].line, "PROC GENMOD: OUTPUT without OUT= (DATAn naming) is not implemented; specify OUT=", .{});
    if (eq(request.name, "_null_")) return proc.failGap(cx.diags, t[start].line, "PROC GENMOD: OUTPUT OUT=_NULL_ is not verified", .{});
    request.items = items.items;
    return request;
}

pub fn parse(cx: proc.ProcCtx, t: []const lex.Token) diag.Error!Spec {
    const a = cx.arena;
    var s: Spec = .{ .input = undefined };
    var name: ?[]const u8 = null;
    var qualified: ?usize = null;
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    var i: usize = 2;
    while (i < t.len and !at(t, i, .semicolon) and !at(t, i, .eof)) {
        if (!at(t, i, .name)) return invalid(cx, t, i);
        const option = try std.ascii.allocLowerString(a, t[i].text);
        const canonical: []const u8 = if (eq(option, "descend") or eq(option, "desc")) "descending" else option;
        // SAS documents no rule for a repeated PROC option. Verified against
        // SAS 9.4 (STAT-GENMOD-001 close-out): a second DATA= is ignored with a
        // WARNING, a repeated DESCENDING is harmless, and a repeated NAMELEN=,
        // ORDER= or RORDER= is accepted silently with the LAST value in effect
        // (ORDER=DATA ORDER=INTERNAL orders CLASS levels internally and the
        // reverse by data; NAMELEN=30 NAMELEN=22 truncates names to 22).
        // A repeated PLOTS= stays with PLOTS (STAT-GENMOD-020).
        const repeated = (try seen.getOrPut(a, canonical)).found_existing;
        if (repeated and eq(canonical, "data") and at(t, i + 1, .eq) and at(t, i + 2, .name)) {
            try cx.diags.warn(t[i].line, "Ignoring second data set reference.", .{});
            i += 3;
            if (at(t, i, .dot) and at(t, i + 1, .name)) i += 2;
            if (at(t, i, .lparen)) i = proc.skipParen(t, i);
            continue;
        }
        if (repeated and !oneOf(canonical, &.{ "descending", "exactonly", "namelen", "order", "rorder" })) return proc.failGap(cx.diags, t[i].line, "PROC GENMOD: repeated PROC statement option {s} is not verified", .{t[i].text});
        if (eq(canonical, "data") and at(t, i + 1, .eq)) {
            i += 2;
            const first = i;
            if (!at(t, i, .name)) return invalid(cx, t, i);
            name = t[i].text;
            i += 1;
            if (at(t, i, .dot)) {
                if (!at(t, i + 1, .name)) return invalid(cx, t, i + 1);
                name = try std.fmt.allocPrint(a, "{s}.{s}", .{ name.?, t[i + 1].text });
                i += 2;
                qualified = first;
            }
            if (at(t, i, .lparen)) {
                const close = proc.skipParen(t, i);
                // Only a WHERE= option is verified to give "No observations were
                // selected"; constant OBS=/FIRSTOBS= are recorded for the
                // empty-input rules in `run`.
                for (t[i..close], i..) |tok, k| if (tok.tag == .name) {
                    if (eq(tok.text, "obs") or eq(tok.text, "firstobs")) {
                        s.data_options = true;
                        const v = if (at(t, k + 1, .eq) and at(t, k + 2, .number)) std.fmt.parseInt(usize, t[k + 2].text, 10) catch null else null;
                        if (v == null) s.other_filter = true;
                        if (eq(tok.text, "obs")) s.obs_option = v else s.firstobs_option = v;
                    }
                    if (eq(tok.text, "where")) s.where_statement = true;
                };
                i = close;
            }
        } else if (eq(canonical, "descending")) {
            s.descending = true;
            i += 1;
        } else if (eq(canonical, "exactonly")) {
            s.exact_only = true;
            i += 1;
        } else if (eq(canonical, "namelen") and at(t, i + 1, .eq)) {
            const n = if (at(t, i + 2, .number)) std.fmt.parseInt(usize, t[i + 2].text, 10) catch null else null;
            if (n == null or n.? < 20 or n.? > 200) return cx.diags.fail(error.ParseError, t[i].line, "PROC GENMOD: NAMELEN= must be an integer between 20 and 200", .{});
            s.namelen = n.?;
            i += 3;
        } else if ((eq(canonical, "order") or eq(canonical, "rorder")) and at(t, i + 1, .eq)) {
            const value = try orderValue(cx, t, i + 2);
            if (eq(canonical, "order")) s.order = value else {
                s.rorder = value;
                s.rorder_given = true;
            }
            i += 3;
        } else if (eq(canonical, "plots") or eq(canonical, "plot")) {
            return proc.failGap(cx.diags, t[i].line, "PROC GENMOD: PLOTS is not implemented (STAT-GENMOD-020)", .{});
        } else if (eq(canonical, "trace")) {
            return proc.failGap(cx.diags, t[i].line, "PROC GENMOD: the undocumented TRACE option is not implemented", .{});
        } else if (!at(t, i + 1, .eq) or eq(canonical, "data") or eq(canonical, "namelen") or eq(canonical, "order") or eq(canonical, "rorder")) {
            // Unknown option names (NOPRINT included, p.3514): SAS 9.4's own
            // syntax errors (verified). Malformed known options stay generic.
            if (eq(canonical, "data") or eq(canonical, "namelen") or eq(canonical, "order") or eq(canonical, "rorder")) return invalid(cx, t, i);
            try cx.diags.numberedError("22-322", "Syntax error, expecting one of the following: ;, (, DATA, DESC, DESCEND, DESCENDING, EXACTONLY, NAMELEN, ORDER, PLOT, PLOTS, RORDER, TRACE.");
            try cx.diags.numberedError("202-322", "The option or parameter is not recognized and will be ignored.");
            return error.ParseError;
        } else return invalid(cx, t, i);
    }
    if (!at(t, i, .semicolon)) return invalid(cx, t, i);
    const raw = (if (name) |n| cx.lib.find(n) else proc.lastDataset(cx.lib)) orelse return cx.diags.fail(error.ParseError, line(t, 0), "PROC GENMOD: input data set not found", .{});
    var folded: std.ArrayList(lex.Token) = .empty;
    if (qualified) |q| {
        try folded.appendSlice(a, t[0..q]);
        try folded.append(a, .{ .tag = .name, .text = name.?, .line = t[q].line });
        try folded.appendSlice(a, t[q + 3 ..]);
    }
    s.data_name = name orelse raw.name;
    s.raw_rows = raw.rows.items.len;
    s.input = try proc.procInputObs(a, raw, if (qualified != null) folded.items else t, cx.diags);
    const ds = s.input.ds;

    var bys: by.Statements = .{};
    var class: std.ArrayList(usize) = .empty;
    var class_local: std.ArrayList(ClassOption) = .empty;
    var class_global: ClassOption = .{};
    var effects: std.ArrayList(usize) = .empty;
    var model_options: std.ArrayList([]const u8) = .empty;
    var strata: std.ArrayList(Stratum) = .empty;
    var later: std.ArrayList([]const u8) = .empty;
    var plots: std.ArrayList(effectplot.Spec) = .empty;
    var strata_missing_all = false;
    var earlier: std.ArrayList(usize) = .empty;
    var model_seen = false;
    var model_line: usize = 0;
    var formats: std.ArrayList(proc.VarSpec) = .empty;
    var format_line: usize = 0;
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
        } else if (eq(word, "by")) {
            var j = i;
            try bys.read(a, t, &j);
        } else if (eq(word, "class")) {
            // p.3526: "The CLASS statement must precede the MODEL statement."
            if (model_seen) return cx.diags.fail(error.ParseError, t[i].line, "CLASS statement must precede the MODEL statement.", .{});
            if (end == i + 1) return invalid(cx, t, end);
            var j = i + 1;
            while (j < end and !at(t, j, .slash)) {
                const ci = try column(cx, ds, t, j, "CLASS");
                j += 1;
                var item: ClassOption = .{};
                var given = false;
                if (at(t, j, .lparen)) {
                    j += 1;
                    while (j < end and !at(t, j, .rparen)) {
                        j = try classOption(cx, t, j, &item, false);
                        given = true;
                    }
                    if (!at(t, j, .rparen)) return invalid(cx, t, j);
                    j += 1;
                }
                if (has(class.items, ci)) {
                    if (given) return proc.failGap(cx.diags, t[j - 1].line, "PROC GENMOD: options on a repeated CLASS variable are not verified (STAT-GENMOD-003)", .{});
                    continue;
                }
                try class.append(a, ci);
                try class_local.append(a, item);
            }
            if (at(t, j, .slash)) {
                j += 1;
                if (j >= end) return invalid(cx, t, j);
                while (j < end) j = try classOption(cx, t, j, &class_global, true);
            }
        } else if (eq(word, "model")) {
            // SAS 9.4: "WARNING: Only the last MODEL statement is used."
            if (model_seen) {
                try cx.diags.warn(t[i].line, "Only the last MODEL statement is used.", .{});
                try earlier.append(a, s.response);
                if (s.trials) |ci| try earlier.append(a, ci);
                try earlier.appendSlice(a, effects.items);
                s.trials = null;
                s.noint = false;
                s.dist = null;
                s.link = null;
                effects.clearRetainingCapacity();
                model_options.clearRetainingCapacity();
            }
            model_seen = true;
            model_line = t[i].line;
            var j = i + 1;
            s.response = try column(cx, ds, t, j, "MODEL");
            j += 1;
            if (at(t, j, .slash)) {
                s.trials = try numericColumn(cx, ds, t, j + 1, "MODEL");
                if (ds.columns.items[s.response].type != .num) return cx.diags.fail(error.ParseError, t[j].line, "PROC GENMOD: the events variable in events/trials syntax must be numeric", .{});
                j += 2;
            }
            // p.3544: MODEL response <(variable-options)> = ...
            // SAS 9.4 (verified, STAT-GENMOD-004 and STAT-GENMOD-003 runs of
            // 2026-11-29): DESCENDING, ORDER=, EVENT= and REF= with a quoted
            // level or FIRST/LAST, several together. A repeated option and
            // EVENT= with REF= stay gaps.
            s.response_descending = false;
            s.response_event = null;
            s.response_ref = null;
            s.response_order = null;
            if (at(t, j, .lparen)) {
                if (s.trials != null) return proc.failGap(cx.diags, t[j].line, "PROC GENMOD: response variable options with events/trials syntax are not verified (STAT-GENMOD-004)", .{});
                j += 1;
                var seen_desc = false;
                while (j < end and !at(t, j, .rparen)) {
                    if (!at(t, j, .name)) return invalid(cx, t, j);
                    const option = t[j].text;
                    if (eq(option, "descending") or eq(option, "desc")) {
                        if (seen_desc) return proc.failGap(cx.diags, t[j].line, "PROC GENMOD: a repeated response variable option is not verified (STAT-GENMOD-003)", .{});
                        seen_desc = true;
                        s.response_descending = true;
                        j += 1;
                    } else if (eq(option, "event") or eq(option, "ref")) {
                        if (!at(t, j + 1, .eq)) return invalid(cx, t, j + 1);
                        const value: classes.Reference = if (at(t, j + 2, .string)) .{ .label = std.mem.trimEnd(u8, t[j + 2].text, " ") } else if (kw(t, j + 2, "first")) .first else if (kw(t, j + 2, "last")) .last else return invalid(cx, t, j + 2);
                        if (s.response_event != null or s.response_ref != null) return proc.failGap(cx.diags, t[j].line, "PROC GENMOD: several EVENT=/REF= response options are not verified (STAT-GENMOD-003)", .{});
                        if (eq(option, "event")) s.response_event = value else s.response_ref = value;
                        j += 3;
                    } else if (eq(option, "order") and at(t, j + 1, .eq)) {
                        if (s.response_order != null) return proc.failGap(cx.diags, t[j].line, "PROC GENMOD: a repeated response variable option is not verified (STAT-GENMOD-003)", .{});
                        s.response_order = try orderValue(cx, t, j + 2);
                        j += 3;
                    } else return invalid(cx, t, j);
                }
                if (!at(t, j, .rparen)) return invalid(cx, t, j);
                j += 1;
            }
            if (!at(t, j, .eq)) return invalid(cx, t, j);
            j += 1;
            while (j < end and !at(t, j, .slash)) : (j += 1) {
                if (!at(t, j, .name)) {
                    if (at(t, j, .star) or at(t, j, .pipe) or at(t, j, .lparen) or at(t, j, .rparen) or at(t, j, .at) or at(t, j, .number))
                        return proc.failGap(cx.diags, t[j].line, "PROC GENMOD: crossed, nested and bar effects are not implemented (STAT-GENMOD-004)", .{});
                    return invalid(cx, t, j);
                }
                const ci = try column(cx, ds, t, j, "MODEL");
                if (ds.columns.items[ci].type != .num and !has(class.items, ci))
                    return cx.diags.fail(error.ParseError, t[j].line, "PROC GENMOD: character variable {s} in the MODEL statement must be a CLASS variable", .{t[j].text});
                try effects.append(a, ci);
            }
            if (at(t, j, .slash)) {
                j += 1;
                while (j < end) {
                    if (!at(t, j, .name)) return invalid(cx, t, j);
                    const option = t[j].text;
                    j += 1;
                    var value: ?[]const u8 = null;
                    if (at(t, j, .eq)) {
                        j += 1;
                        if (j >= end) return invalid(cx, t, j);
                        const first = j;
                        if (at(t, j, .lparen)) j = proc.skipParen(t, j) else {
                            j += 1;
                            if (at(t, j, .lparen)) j = proc.skipParen(t, j);
                        }
                        if (j == first + 1 and (t[first].tag == .name or t[first].tag == .number)) value = t[first].text;
                    }
                    const is_dist = oneOf(option, &.{ "dist", "d", "error", "err" });
                    if (is_dist or eq(option, "link")) {
                        const v = value orelse return proc.failGap(cx.diags, line(t, j - 1), "PROC GENMOD: MODEL {s}= with a parenthesized or missing value is not implemented (STAT-GENMOD-003)", .{option});
                        // SAS 9.4: a repeated DIST=/LINK= takes the last value.
                        if (is_dist) s.dist = v else s.link = v;
                    } else {
                        if (eq(option, "noint") and value == null) s.noint = true;
                        try model_options.append(a, option);
                    }
                }
            }
        } else if (eq(word, "freq") or eq(word, "frequency")) {
            if (end != i + 2) return invalid(cx, t, @min(i + 2, end));
            // SAS 9.4: with several FREQ statements the first one is used, silently.
            const ci = try numericColumn(cx, ds, t, i + 1, "FREQ");
            if (s.frequency == null) s.frequency = ci;
        } else if (eq(word, "weight") or eq(word, "scwgt")) {
            if (end != i + 2) return invalid(cx, t, @min(i + 2, end));
            // SAS 9.4: with several WEIGHT statements the first one is used, silently.
            const ci = try numericColumn(cx, ds, t, i + 1, "WEIGHT");
            if (s.weight == null) s.weight = ci;
        } else if (eq(word, "strata")) {
            // p.3565: several STRATA statements equal one with all variables.
            var j = i + 1;
            var count: usize = 0;
            while (j < end and !at(t, j, .slash)) {
                const ci = try column(cx, ds, t, j, "STRATA");
                j += 1;
                var item: Stratum = .{ .column = ci };
                if (at(t, j, .lparen)) {
                    if (!kw(t, j + 1, "missing") or !at(t, j + 2, .rparen)) return invalid(cx, t, j + 1);
                    item.missing = true;
                    j += 3;
                }
                count += 1;
                var known = false;
                for (strata.items) |*old| if (old.column == ci) {
                    old.missing = old.missing or item.missing;
                    known = true;
                };
                if (!known) try strata.append(a, item);
            }
            if (count == 0) return invalid(cx, t, j); // "At least one variable must be specified"
            if (at(t, j, .slash)) {
                j += 1;
                while (j < end) {
                    if (kw(t, j, "missing")) {
                        strata_missing_all = true;
                        j += 1;
                    } else if (kw(t, j, "nosummary")) {
                        s.strata_nosummary = true;
                        j += 1;
                    } else if (kw(t, j, "info")) {
                        s.strata_info = true;
                        j += 1;
                    } else if ((kw(t, j, "checkdependency") or kw(t, j, "check")) and at(t, j + 1, .eq)) {
                        s.strata_check = if (kw(t, j + 2, "none")) .none else if (kw(t, j + 2, "covariates")) .covariates else if (kw(t, j + 2, "all")) .all else return invalid(cx, t, j + 2);
                        j += 3;
                    } else return invalid(cx, t, j);
                }
            }
        } else if (eq(word, "exact")) {
            // SAS 9.4 (verified): "ERROR: The EXACT statement must follow a MODEL statement."
            if (!model_seen) return cx.diags.fail(error.ParseError, t[i].line, "The EXACT statement must follow a MODEL statement.", .{});
            s.exact = true;
        } else if (eq(word, "output")) {
            s.output = try parseOutput(cx, t, i, end, s.output != null);
        } else if (eq(word, "effectplot")) {
            try plots.append(a, try effectplot.parse(a, cx.diags, t[i..end], &effectplot.genmod_types));
        } else if (oneOf(word, &later_statements)) {
            try later.append(a, try std.ascii.allocLowerString(a, word));
        } else if (eq(word, "format")) {
            var j = i;
            try proc.parseProcFormat(a, t, &j, &formats);
            if (format_line == 0) format_line = t[i].line;
        } else if (eq(word, "where")) {
            // Applied by procInputObs above.
            s.where_statement = true;
        } else if (parser.isMidStepSkippable(word)) {
            try parser.noteUnexecuted(cx.diags, t[i..end]);
        } else return invalid(cx, t, i);
        i = end + 1;
    }
    if (!model_seen) return cx.diags.fail(error.ParseError, line(t, 0), "PROC GENMOD: a MODEL statement is required", .{});
    if (strata_missing_all) for (strata.items) |*item| {
        item.missing = true;
    };
    s.class = class.items;
    // p.3514: global options of any CLASS statement apply to all CLASS
    // variables; variable options override them.
    for (class_local.items) |*item| {
        if (item.order == null) item.order = class_global.order;
        if (item.ref == null) item.ref = class_global.ref;
        if (item.param == null) item.param = class_global.param;
        item.descending = item.descending or class_global.descending;
        item.missing = item.missing or class_global.missing;
    }
    s.class_options = class_local.items;
    s.effects = effects.items;
    s.model_options = model_options.items;
    s.strata = strata.items;
    s.later = later.items;
    s.effectplots = plots.items;
    s.earlier_model = earlier.items;
    if (s.strata.len > 0 and !s.exact) {
        // SAS 9.4 (verified): the statement is ignored with this WARNING, so
        // its variables take no part in observation selection.
        try cx.diags.warn(model_line, "The STRATA statement is valid only for an exact analysis specified with an EXACT statement. The statement is ignored.", .{});
        s.strata = &.{};
    }
    // p.3566 calls these statements "not available with a STRATA statement",
    // but SAS 9.4 (verified) runs the step: OUTPUT and ESTIMATE only draw
    // "NOTE: The following statements have no effect on exact analyses:...",
    // while REPEATED is an ERROR. Exact analysis is a gap (STAT-GENMOD-010) in
    // `run`, so only the verified ERROR is reported here.
    if (s.exact) for (s.later) |statement| if (eq(statement, "repeated"))
        return cx.diags.fail(error.ParseError, model_line, "The following statements are not allowed with exact analyses:REPEATED.", .{});
    const pb = try bys.resolve(a, ds, cx.diags);
    const cols = try a.alloc(usize, pb.names.len);
    for (pb.names, 0..) |n, k| cols[k] = ds.indexOf(n).?;
    s.by_cols = cols;
    s.by_desc = pb.desc;
    s.notsorted = pb.notsorted;
    if (formats.items.len > 0) try applyFormats(cx, &s, formats.items, format_line);
    return s;
}

/// FORMAT inside the step (step-local, like every PROC): SAS 9.4 (verified,
/// STAT-GENMOD-001 close-out) orders and prints CLASS levels by the step's
/// format (`format drug $dfmt.;` under ORDER=FORMATTED prints vE wD xC yB zA),
/// and formats on a Normal model's response and regressor change nothing in
/// the listing. Other combinations are not verified and stay loud gaps.
fn applyFormats(cx: proc.ProcCtx, s: *Spec, specs: []const proc.VarSpec, l: usize) diag.Error!void {
    const a = cx.arena;
    if (s.by_cols.len > 0 or s.output != null or s.effectplots.len > 0)
        return proc.failGap(cx.diags, l, "PROC GENMOD: a FORMAT statement with BY, OUTPUT or EFFECTPLOT is not verified", .{});
    const src = s.input.ds;
    const copy = try a.create(Dataset);
    copy.* = src.*;
    copy.columns = .empty;
    try copy.columns.appendSlice(a, src.columns.items);
    for (specs) |spec| {
        const ci = src.indexOf(spec.name) orelse return proc.failGap(cx.diags, l, "PROC GENMOD: FORMAT for a variable not in the data set ({s}) is not verified", .{spec.name});
        const role_ok = has(s.class, ci) or ci == s.response or has(s.effects, ci);
        if (!role_ok) return proc.failGap(cx.diags, l, "PROC GENMOD: FORMAT for {s}, which is not a CLASS, response or MODEL variable, is not verified", .{spec.name});
        if (!has(s.class, ci)) s.format_nonclass = true;
        if (spec.spec.len == 0) return proc.failGap(cx.diags, l, "PROC GENMOD: FORMAT removing the format of {s} is not verified", .{spec.name});
        copy.columns.items[ci].format = spec.spec;
    }
    s.input.ds = copy;
}

/// Observation selection for one BY group (pp.3541, 3567, 3616):
/// an observation is used only if the response, trials, every MODEL effect
/// variable and every CLASS variable are nonmissing, the FREQ value truncates
/// to at least 1, and the WEIGHT value is positive. FREQ is truncated here.
/// CLASS MISSING is in effect for column `ci` (a CLASS variable).
fn classMissing(s: Spec, ci: usize) bool {
    const k = std.mem.indexOfScalar(usize, s.class, ci) orelse return false;
    return s.class_options.len > k and s.class_options[k].missing;
}

/// p.3514–3516: DESCENDING reverses the ORDER= order; with the GLM
/// parameterization REF= then moves the reference level to the end.
fn reorderLevels(cx: proc.ProcCtx, l: classes.Levels, o: ClassOption, name: []const u8) diag.Error!classes.Levels {
    const n = l.levels.len;
    const glm = (o.param orelse .glm) == .glm;
    if (!o.descending and (o.ref == null or !glm)) return l;
    const a = cx.arena;
    const perm = try a.alloc(usize, n); // perm[new] = old
    for (perm, 0..) |*p, k| p.* = if (o.descending) n - 1 - k else k;
    if (o.ref) |ref| if (n > 0 and glm) {
        const ordered: classes.Levels = .{ .levels = try a.alloc(classes.Level, n), .row_to_level = &.{}, .storage = l.storage };
        for (@constCast(ordered.levels), perm) |*lv, old| lv.* = l.levels[old];
        const k = ordered.reference(ref) orelse
            return proc.failGap(cx.diags, 0, "PROC GENMOD: a CLASS REF= value that is not a level of {s} is not verified (STAT-GENMOD-003)", .{name});
        const moved = perm[k];
        std.mem.copyForwards(usize, perm[k .. n - 1], perm[k + 1 .. n]);
        perm[n - 1] = moved;
    };
    const new_levels = try a.alloc(classes.Level, n);
    const inverse = try a.alloc(usize, n);
    for (perm, 0..) |old, new| {
        new_levels[new] = l.levels[old];
        inverse[old] = new;
    }
    const map = try a.alloc(?usize, l.row_to_level.len);
    for (l.row_to_level, map) |v, *m| m.* = if (v) |old| inverse[old] else null;
    return .{ .levels = new_levels, .row_to_level = map, .storage = l.storage };
}

pub fn prepare(cx: proc.ProcCtx, s: Spec, rows: []const []const Value) diag.Error!Selection {
    const a = cx.arena;
    var out: Selection = .{ .read = rows.len, .used = 0, .frequency_read = 0, .frequency_used = 0, .missing = 0, .bad_frequency = 0, .bad_weight = 0, .rows = &.{}, .frequency = &.{}, .weight = &.{}, .levels = &.{} };
    var kept: std.ArrayList(usize) = .empty;
    var freqs: std.ArrayList(f64) = .empty;
    var weights: std.ArrayList(f64) = .empty;
    const mask = try a.alloc(bool, rows.len);
    const mask_freq = try a.alloc(f64, rows.len);
    for (rows, 0..) |row, k| {
        mask[k] = false;
        mask_freq[k] = 0;
        var f: f64 = 1;
        var f_ok = true;
        if (s.frequency) |ci| {
            const x = row[ci].num;
            f_ok = !std.math.isNan(x) and x >= 1;
            f = if (f_ok) @floor(x) else 0;
        }
        var w: f64 = 1;
        var w_ok = true;
        if (s.weight) |ci| {
            w = row[ci].num;
            w_ok = !std.math.isNan(w) and w > 0;
        }
        // SAS 9.4 (verified with FREQ and WEIGHT together): an observation
        // with an invalid weight does not count in Sum of Frequencies Read.
        if (w_ok) out.frequency_read += f;
        var miss = selection.missing(row[s.response]);
        if (s.trials) |ci| miss = miss or selection.missing(row[ci]);
        for (s.effects) |ci| miss = miss or (!classMissing(s, ci) and selection.missing(row[ci]));
        for (s.class) |ci| miss = miss or (!classMissing(s, ci) and selection.missing(row[ci]));
        for (s.earlier_model) |ci| miss = miss or selection.missing(row[ci]);
        for (s.strata) |item| miss = miss or (!item.missing and selection.missing(row[item.column]));
        if (miss) out.missing += 1;
        if (!f_ok) out.bad_frequency += 1;
        if (!w_ok) out.bad_weight += 1;
        if (miss or !f_ok or !w_ok) continue;
        mask[k] = true;
        mask_freq[k] = f;
        out.frequency_used += f;
        try kept.append(a, k);
        try freqs.append(a, f);
        try weights.append(a, w);
    }
    out.used = kept.items.len;
    out.rows = kept.items;
    out.frequency = freqs.items;
    out.weight = weights.items;
    const levels = try a.alloc(classes.Levels, s.class.len);
    const refs = try a.alloc(?usize, s.class.len);
    const codings = try a.alloc(?Coding, s.class.len);
    for (s.class, 0..) |ci, k| {
        const o: ClassOption = if (s.class_options.len > k) s.class_options[k] else .{};
        if (o.missing) {
            // Only blank character levels are verified (their label prints as one blank).
            if (s.input.ds.columns.items[ci].type == .num) for (kept.items) |ri| if (selection.missing(rows[ri][ci]))
                return proc.failGap(cx.diags, 0, "PROC GENMOD: CLASS MISSING with a missing numeric value is not verified (STAT-GENMOD-003)", .{});
        }
        levels[k] = try classes.build(a, s.input.ds, rows, ci, .{ .order = o.order orelse s.order, .missing = if (o.missing) .include else .exclude, .include_rows = mask, .frequencies = mask_freq, .freq_ties = .shell_formatted });
        levels[k] = try reorderLevels(cx, levels[k], o, s.input.ds.columns.items[ci].name);
        // Full rank (SAS 9.4 verified: REF=FIRST, REF='C', default LAST,
        // after DESCENDING): the reference keeps its place in the order.
        const param = o.param orelse .glm;
        codings[k] = null;
        if (param == .ordinal or param == .poly or param == .orthpoly or param == .orthref or param == .ortheffect or param == .orthordinal) {
            // SAS 9.4 verified: REF=LAST changes nothing for ORDINAL; other
            // REF= values, DESCENDING and single-level variables are unverified.
            if ((o.ref != null and !(param == .ordinal and o.ref.? == .last)) or o.descending or levels[k].levels.len < 3)
                return proc.failGap(cx.diags, 0, "PROC GENMOD: CLASS PARAM= ORDINAL/POLY/ORTHPOLY with REF=, DESCENDING or fewer than three levels is not verified (STAT-GENMOD-003)", .{});
            codings[k] = try decimalCoding(a, levels[k], param, s.input.ds.columns.items[ci].type == .num);
            refs[k] = null;
            continue;
        }
        refs[k] = if (param == .glm) null else levels[k].reference(o.ref orelse .last) orelse
            return proc.failGap(cx.diags, 0, "PROC GENMOD: a CLASS REF= value that is not a level of {s} is not verified (STAT-GENMOD-003)", .{s.input.ds.columns.items[ci].name});
    }
    out.levels = levels;
    out.refs = refs;
    out.codings = codings;
    return out;
}

fn padLeft(a: A, out: *Out, text: []const u8, width: usize) !void {
    if (text.len < width) try out.appendNTimes(a, ' ', width - text.len);
    try out.appendSlice(a, text);
}
fn padRight(a: A, out: *Out, text: []const u8, width: usize) !void {
    try out.appendSlice(a, text);
    if (text.len < width) try out.appendNTimes(a, ' ', width - text.len);
}
fn number(a: A, out: *Out, x: f64, decimals: usize, width: usize) !void {
    try padLeft(a, out, try std.fmt.allocPrint(a, "{d:.[1]}", .{ x, decimals }), width);
}
fn centered(a: A, out: *Out, title: []const u8, width: usize) !void {
    if (title.len < width) try out.appendNTimes(a, ' ', (width - title.len) / 2);
    try out.appendSlice(a, title);
    try out.append(a, '\n');
}

/// NAMELEN= (p.3511, default 20): SAS 9.4 truncates effect names in the
/// parameter table to this length (verified: a 25-character name prints its
/// first 20, NAMELEN=22 its first 22).
pub fn paramName(s: Spec, name: []const u8) []const u8 {
    return name[0..@min(name.len, s.namelen)];
}

/// Names longer than NAMELEN= outside the parameter table (Model Information,
/// Class Level Information, CLASS effects) are not verified: loud gap.
fn namelenGap(cx: proc.ProcCtx, s: Spec, l0: usize) diag.Error!void {
    const cols = s.input.ds.columns.items;
    var long = cols[s.response].name.len > s.namelen;
    if (s.trials) |ci| long = long or cols[ci].name.len > s.namelen;
    if (s.frequency) |ci| long = long or cols[ci].name.len > s.namelen;
    if (s.weight) |ci| long = long or cols[ci].name.len > s.namelen;
    for (s.class) |ci| long = long or cols[ci].name.len > s.namelen;
    if (long) return proc.failGap(cx.diags, l0, "PROC GENMOD: a response, CLASS, FREQ or WEIGHT name longer than NAMELEN= ({d}) is not verified", .{s.namelen});
}

fn modelDataName(a: A, s: Spec) ![]const u8 {
    const upper = try std.ascii.allocUpperString(a, s.data_name);
    return if (std.mem.indexOfScalar(u8, upper, '.') == null) try std.fmt.allocPrint(a, "WORK.{s}", .{upper}) else upper;
}

/// Two-sided 95% standard normal quantile, PROBIT(0.975) (ALPHA= is a gap).
const z95: f64 = 1.959963984540054;

/// One BY group's listing: Model Information, Number of Observations,
/// Criteria For Assessing Goodness Of Fit, the convergence line and Analysis
/// Of Maximum Likelihood Parameter Estimates (Getting Started, pp.3489–3508).
/// STAT-GENMOD-003: the GLM CLASS design of a Normal fit (aliased columns print DF 0).
const ClassFit = struct {
    full: logit.Design,
    alias: []const bool,
    reduced: []const usize,
    /// NOINT without a CLASS effect: the Lagrange multiplier statistic
    /// (null: not positive, printed ".").
    lm: ?f64 = null,
};

/// SAS 9.4 (verified 2026-11-29, six NOINT fits with 1 or 2 covariates: 19.48,
/// 4.0593, 1.1792 and three "."): the score statistic for the intercept,
/// U' J^-1 U, with U = (sum e / s2, 0, ..., 0) and J the OBSERVED information
/// of (intercept, coefficients, sigma) at the NOINT ML fit, whose
/// intercept-sigma entry 2 sum e / s^3 does not vanish. A statistic that is
/// not positive prints ".". Null on a singular J (not verified).
fn nointLagrange(a: A, x: []const f64, y: []const f64, q: usize, beta: []const f64, sigma: f64) !??f64 {
    const n = y.len;
    const k = q + 2; // intercept, q coefficients, sigma
    const j = try a.alloc(f64, k * (k + 1));
    @memset(j, 0);
    const s2 = sigma * sigma;
    var sum_e: f64 = 0;
    var sse: f64 = 0;
    const z = try a.alloc(f64, q + 1);
    for (0..n) |i| {
        var fitted: f64 = 0;
        for (0..q) |m| fitted += x[i * q + m] * beta[m];
        const e = y[i] - fitted;
        sum_e += e;
        sse += e * e;
        z[0] = 1;
        for (0..q) |m| z[m + 1] = x[i * q + m];
        for (0..q + 1) |r| {
            for (0..q + 1) |c| j[r * (k + 1) + c] += z[r] * z[c] / s2;
            j[r * (k + 1) + q + 1] += 2 * z[r] * e / (s2 * sigma);
            j[(q + 1) * (k + 1) + r] += 2 * z[r] * e / (s2 * sigma);
        }
    }
    const nf: f64 = @floatFromInt(n);
    j[(q + 1) * (k + 1) + q + 1] = -nf / s2 + 3 * sse / (s2 * s2);
    // Right-hand side U in the augmented column.
    for (0..k) |r| j[r * (k + 1) + k] = if (r == 0) sum_e / s2 else 0;
    // Gaussian elimination with partial pivoting.
    for (0..k) |c| {
        var piv = c;
        for (c + 1..k) |r| if (@abs(j[r * (k + 1) + c]) > @abs(j[piv * (k + 1) + c])) {
            piv = r;
        };
        if (!(@abs(j[piv * (k + 1) + c]) > 1e-12)) return null;
        if (piv != c) for (0..k + 1) |m| std.mem.swap(f64, &j[c * (k + 1) + m], &j[piv * (k + 1) + m]);
        for (0..k) |r| if (r != c) {
            const f = j[r * (k + 1) + c] / j[c * (k + 1) + c];
            for (c..k + 1) |m| j[r * (k + 1) + m] -= f * j[c * (k + 1) + m];
        };
    }
    const v0 = j[k] / j[0];
    const stat = (sum_e / s2) * v0;
    return if (stat > 0) stat else @as(?f64, null);
}

fn render(a: A, out: *Out, s: Spec, sel: Selection, link: fit.Link, r: fit.Fit, marks: *genmod_ods.Marks, cls: ?ClassFit) !void {
    const ds = s.input.ds;
    try out.appendSlice(a, "\nThe GENMOD Procedure\n\n");
    marks.header_end = out.items.len;
    try marks.mark(a, out, "ModelInfo");
    const data_name = try modelDataName(a, s);
    var info: std.ArrayList([2][]const u8) = .empty;
    try info.appendSlice(a, &.{
        .{ "Data Set", data_name },
        .{ "Distribution", "Normal" },
        .{ "Link Function", if (link == .log) "Log" else "Identity" },
        .{ "Dependent Variable", ds.columns.items[s.response].name },
    });
    // SAS 9.4 listing order (verified): Scale Weight, then Frequency Weight.
    if (s.weight) |ci| try info.append(a, .{ "Scale Weight Variable", ds.columns.items[ci].name });
    if (s.frequency) |ci| try info.append(a, .{ "Frequency Weight Variable", ds.columns.items[ci].name });
    var value_width: usize = 0;
    var label_width: usize = 0;
    for (info.items) |row| {
        value_width = @max(value_width, row[1].len);
        label_width = @max(label_width, row[0].len);
    }
    try centered(a, out, "Model Information", label_width + 4 + value_width);
    try out.append(a, '\n');
    for (info.items) |row| {
        try padRight(a, out, row[0], label_width);
        try padLeft(a, out, row[1], value_width + 4);
        try out.append(a, '\n');
    }
    try out.appendSlice(a, "\n\n");
    try marks.mark(a, out, "NObs");
    try out.print(a, "Number of Observations Read{d:>12}\nNumber of Observations Used{d:>12}\n", .{ sel.read, sel.used });
    // Verified against SAS 9.4: the FREQ sums, the WEIGHT sum (BEST12.) and,
    // when any observation was dropped, "Missing Values" = read - used.
    if (s.frequency != null) try out.print(a, "Sum of Frequencies Read{d:>16}\nSum of Frequencies Used{d:>16}\n", .{ sel.frequency_read, sel.frequency_used });
    if (s.weight != null) {
        var total: f64 = 0;
        for (sel.weight) |w| total += w;
        try padRight(a, out, "Sum of Weights", 27);
        try padLeft(a, out, try format.bestNum(a, total), 12);
        try out.append(a, '\n');
    }
    if (sel.used < sel.read) try out.print(a, "Missing Values{d:>25}\n", .{sel.read - sel.used});
    try out.appendSlice(a, "\n\n");
    if (s.class.len > 0) try logit.classTable(a, out, s, sel, marks);

    const p: f64 = @floatFromInt(r.p);
    const df = r.n - p;
    const variance = r.scale * r.scale;
    try marks.mark(a, out, "ModelFit");
    try centered(a, out, "Criteria For Assessing Goodness Of Fit", 64);
    try out.appendSlice(a, " \nCriterion                     DF           Value        Value/DF\n\n");
    // Normal: unit variance function, so Pearson chi-square equals the deviance.
    for ([_][]const u8{ "Deviance", "Scaled Deviance", "Pearson Chi-Square", "Scaled Pearson X2" }, [_]f64{ r.deviance, r.deviance / variance, r.deviance, r.deviance / variance }) |label, value| {
        try padRight(a, out, label, 24);
        try number(a, out, df, 0, 8);
        try number(a, out, value, 4, 16);
        try number(a, out, value / df, 4, 16);
        try out.append(a, '\n');
    }
    // p+1 parameters: the regression coefficients and the ML scale.
    const k = p + 1;
    const aic = -2 * r.loglik + 2 * k;
    // Normal: the full log likelihood has no extra data-only term.
    for ([_][]const u8{ "Log Likelihood", "Full Log Likelihood", "AIC (smaller is better)", "AICC (smaller is better)", "BIC (smaller is better)" }, [_]f64{ r.loglik, r.loglik, aic, aic + 2 * k * (k + 1) / (r.n - k - 1), -2 * r.loglik + k * @log(r.n) }) |label, value| {
        try padRight(a, out, label, 32);
        try number(a, out, value, 4, 16);
        try out.appendNTimes(a, ' ', 16);
        try out.append(a, '\n');
    }
    try out.appendSlice(a, "\n\n");
    try marks.mark(a, out, "ConvergenceStatus");
    try padRight(a, out, "Algorithm converged.", 75);
    try out.appendSlice(a, "\n\n\n");

    var name_width: usize = 9;
    for (s.effects) |ci| name_width = @max(name_width, paramName(s, ds.columns.items[ci].name).len);
    // With CLASS effects: a 4-blank gap and the level column (as in the binomial listing).
    var level_width: usize = 0;
    if (cls) |c| for (c.full.columns) |col| if (col.level) |level| {
        const ck = std.mem.indexOfScalar(usize, s.class, s.effects[col.effect]).?;
        level_width = @max(level_width, std.mem.trim(u8, sel.levels[ck].levels[level].label, " ").len);
    };
    const lead = name_width + (if (level_width > 0) 4 + level_width else 0);
    const extra = lead - 9;
    // SAS 9.4 (verified, 20-character parameter names): the title centres over
    // the whole table, name column included.
    try marks.mark(a, out, "ParameterEstimates");
    try centered(a, out, "Analysis Of Maximum Likelihood Parameter Estimates", lead + 82);
    try out.appendSlice(a, " \n");
    try out.appendNTimes(a, ' ', extra);
    try out.appendSlice(a, "                               Standard     Wald 95% Confidence          Wald\n");
    try padRight(a, out, "Parameter", lead);
    try out.appendSlice(a, "    DF    Estimate       Error           Limits           Chi-Square    Pr > ChiSq\n\n");
    const rows_printed = if (cls) |c| c.full.p else r.p;
    for (0..rows_printed) |row_j| {
        var j = row_j;
        var label: []const u8 = "";
        var name: []const u8 = "Intercept";
        if (cls) |c| {
            if (row_j > 0) {
                const col = c.full.columns[row_j - 1];
                name = paramName(s, ds.columns.items[s.effects[col.effect]].name);
                if (col.level) |level| label = std.mem.trim(u8, sel.levels[std.mem.indexOfScalar(usize, s.class, s.effects[col.effect]).?].levels[level].label, " ");
            }
            j = c.reduced[row_j];
        } else if (row_j > 0) name = paramName(s, ds.columns.items[s.effects[row_j - 1]].name);
        try padRight(a, out, name, name_width);
        if (level_width > 0) {
            try out.appendSlice(a, "    ");
            try padRight(a, out, label, level_width);
        }
        if (cls) |c| if (c.alias[row_j]) {
            try out.appendSlice(a, "     0      0.0000      0.0000      0.0000      0.0000           .           .    \n");
            continue;
        };
        const se = @sqrt(r.cov[j * r.p + j]);
        const chi = (r.beta[j] / se) * (r.beta[j] / se);
        const pv = chiTail(chi, 1);
        try out.appendSlice(a, "     1");
        try number(a, out, r.beta[j], 4, 12);
        try number(a, out, se, 4, 12);
        try number(a, out, r.beta[j] - z95 * se, 4, 12);
        try number(a, out, r.beta[j] + z95 * se, 4, 12);
        try number(a, out, chi, 2, 14);
        if (pv < 0.0001) try padLeft(a, out, "<.0001", 14) else try number(a, out, pv, 4, 14);
        try out.append(a, '\n');
    }
    // Scale limits are Wald limits for log(sigma), back-transformed.
    const spread = @exp(z95 * r.scale_se / r.scale);
    try padRight(a, out, "Scale", lead);
    try out.appendSlice(a, "     1");
    try number(a, out, r.scale, 4, 12);
    try number(a, out, r.scale_se, 4, 12);
    try number(a, out, r.scale / spread, 4, 12);
    try number(a, out, r.scale * spread, 4, 12);
    try out.appendNTimes(a, ' ', 28);
    try out.appendSlice(a, "\n\nNOTE: The scale parameter was estimated by maximum likelihood.\n");
    if (s.noint) {
        // With a GLM CLASS main effect the indicators sum to the intercept
        // column and the statistic prints missing (SAS 9.4 verified).
        try out.appendSlice(a, "\n\n");
        try marks.mark(a, out, "LagrangeStatistics");
        try out.appendSlice(a, "    Lagrange Multiplier Statistics\n \nParameter     Chi-Square    Pr > ChiSq\n\nIntercept");
        if (cls.?.lm) |v| {
            try number(a, out, v, 4, 15);
            const pv = chiTail(v, 1);
            if (pv < 0.0001) try padLeft(a, out, "<.0001", 14) else try number(a, out, pv, 4, 14);
            try out.append(a, '\n');
        } else try out.appendSlice(a, "          .             .    \n");
    }
}

pub fn run(cx: proc.ProcCtx, out: *Out, t: []const lex.Token) diag.Error!void {
    // STAT-ODSSEL-001: GENMOD routes its listing objects itself (genmod_ods.zig);
    // object metadata for ODS TRACE is not implemented.
    if (cx.listing) |l| if (l.open and l.trace != null and l.overall != .none and l.destination != .none) return proc.failGap(cx.diags, 0, "ODS TRACE: object metadata is not implemented for PROC genmod", .{});
    const a = cx.arena;
    const s = try parse(cx, t);
    const ds = s.input.ds;
    const l0 = line(t, 0);
    // STAT-COMMON-024 (SAS 9.4, verified): an unknown EFFECTPLOT variable is a
    // step error before anything is printed.
    for (s.effectplots) |spec| for (try spec.variables(a)) |v| if (ds.indexOf(v) == null)
        return cx.diags.fail(error.ParseError, spec.line, "Variable {s} not found.", .{v});
    if (s.effectplots.len > 0 and (s.by_cols.len > 0 or s.trials != null or s.frequency != null or s.weight != null or s.link != null))
        return proc.failGap(cx.diags, l0, "PROC GENMOD: EFFECTPLOT with BY, events/trials, FREQ, WEIGHT or an explicit LINK= is not verified (STAT-GENMOD-020)", .{});
    if (s.effectplots.len > 0 and graphicsOn(cx)) try effectPlotGaps(cx, s);
    const groups = try by.checkedSlices(a, ds, s.by_cols, s.by_desc, s.notsorted, cx.diags);
    const selections = try a.alloc(Selection, groups.len);
    const format_error_before = format.g_fmt_error;
    format.g_fmt_error = false;
    for (groups, selections) |group, *sel| sel.* = try prepare(cx, s, group.rows);
    // A format that cannot be loaded (its ERROR is logged while CLASS levels
    // are built) stops the step before any table is printed.
    if (format.g_fmt_error) return cx.diags.fail(error.ParseError, l0, "PROC GENMOD: the step stops because a CLASS format could not be applied", .{});
    format.g_fmt_error = format_error_before;
    // SAS 9.4 (verified, STAT-GENMOD-001): tied ORDER=FREQ levels follow the
    // unstable Shell sort in class_levels (`freq_ties = .shell_formatted`).
    if (s.later.len > 0) return proc.failGap(cx.diags, l0, "PROC GENMOD: the {s} statement is not implemented", .{s.later[0]});
    if (s.exact or s.exact_only or s.strata.len > 0) return proc.failGap(cx.diags, l0, "PROC GENMOD: exact analysis is not implemented (STAT-GENMOD-010)", .{});
    // STAT-GENMOD-003: an option outside Table 51.7 is a user error everywhere.
    for (s.model_options) |name| if (logit.modelOption(name) == null)
        return cx.diags.fail(error.ParseError, l0, "PROC GENMOD: {s} is not a valid MODEL statement option", .{name});
    // STAT-GENMOD-003: events/trials binomial-logit model with CLASS main effects.
    if (s.trials != null and s.dist != null) {
        if (groups.len != 1) return proc.failGap(cx.diags, l0, "PROC GENMOD: BY groups or an empty input with a binomial model are not verified (STAT-GENMOD-003 remaining gap)", .{});
        // The binomial listing's "Missing Values" line placement is not verified.
        if (selections[0].used < selections[0].read) return proc.failGap(cx.diags, l0, "PROC GENMOD: dropped observations (Missing Values line) with a binomial model are not verified (STAT-GENMOD-003 remaining gap)", .{});
        try namelenGap(cx, s, l0);
        if (s.format_nonclass) return proc.failGap(cx.diags, l0, "PROC GENMOD: FORMAT on a non-CLASS variable with a binomial model is not verified", .{});
        // SAS 9.4 (verified): RORDER= with an events/trials response draws this NOTE.
        if (s.rorder_given) try cx.diags.note(l0, "The RORDER= option is appropriate only for the multinomial distribution with ordinal response or the binomial distribution with binary response. The option is not used.", .{});
        var body: Out = .empty;
        try logit.run(cx, &body, s, selections[0], groups[0].rows, l0);
        return out.appendSlice(a, body.items);
    }
    // STAT-GENMOD-004: binary response with DIST=BINOMIAL (Response Level Ordering).
    if (s.trials == null) if (s.dist) |d| if (eq(d, "binomial") or eq(d, "bin") or eq(d, "b")) {
        if (groups.len != 1) return proc.failGap(cx.diags, l0, "PROC GENMOD: BY groups or an empty input with a binary response are not verified (STAT-GENMOD-004 remaining gap)", .{});
        if (selections[0].used == 0) return proc.failGap(cx.diags, l0, "PROC GENMOD: a binary response without valid observations is not verified (STAT-GENMOD-004 remaining gap)", .{});
        if (selections[0].used < selections[0].read) return proc.failGap(cx.diags, l0, "PROC GENMOD: dropped observations (Missing Values line) with a binary response are not verified (STAT-GENMOD-004 remaining gap)", .{});
        try namelenGap(cx, s, l0);
        if (s.format_nonclass) return proc.failGap(cx.diags, l0, "PROC GENMOD: FORMAT on a non-CLASS variable (or the response) with a binary response is not verified (STAT-GENMOD-004)", .{});
        var body: Out = .empty;
        try logit.runBinary(cx, &body, s, selections[0], groups[0].rows, l0);
        return out.appendSlice(a, body.items);
    };
    if (s.response_descending or s.response_event != null or s.response_ref != null or s.response_order != null)
        return proc.failGap(cx.diags, l0, "PROC GENMOD: response variable options outside the binary binomial model are not verified (STAT-GENMOD-004)", .{});
    // STAT-GENMOD-002 fits the Normal model with an identity or log link.
    // Everything else stays a loud gap: nothing is printed for the step.
    if (s.dist) |d| if (!eq(d, "normal") and !eq(d, "nor") and !eq(d, "n"))
        return proc.failGap(cx.diags, l0, "PROC GENMOD: DIST={s} estimation is not implemented (only DIST=NORMAL; STAT-GENMOD-005)", .{d});
    const link: fit.Link = if (s.link) |v| (if (eq(v, "log")) .log else if (eq(v, "identity") or eq(v, "id")) .identity else return proc.failGap(cx.diags, l0, "PROC GENMOD: LINK={s} is not implemented for DIST=NORMAL (STAT-GENMOD-005)", .{v})) else .identity;
    // STAT-GENMOD-003 (SAS 9.4 verified 2026-11-29): NOINT with a GLM CLASS
    // main effect (the intercept lies in its span; Lagrange row "."). NOINT
    // with covariates only prints a statistic whose rule is not established.
    for (s.model_options) |name| {
        if (!eq(name, "noint")) return proc.failGap(cx.diags, l0, "PROC GENMOD: MODEL option {s} is not implemented (STAT-GENMOD-003)", .{name});
        var glm_class = false;
        for (s.effects) |ci| glm_class = glm_class or has(s.class, ci);
        if (!glm_class and (s.by_cols.len > 0 or s.frequency != null or s.weight != null or s.output != null or link != .identity or s.effectplots.len > 0))
            return proc.failGap(cx.diags, l0, "PROC GENMOD: NOINT in a Normal model with BY, FREQ, WEIGHT, OUTPUT, EFFECTPLOT or LINK=LOG is not verified (STAT-GENMOD-003)", .{});
    }
    // STAT-GENMOD-003 (SAS 9.4 verified 2026-11-29): CLASS main effects in
    // the GLM parameterization with the identity link; other combinations
    // have no replayed listing and stay loud.
    if (s.class.len > 0) {
        for (s.class_options) |o| if ((o.param orelse .glm) != .glm)
            return proc.failGap(cx.diags, l0, "PROC GENMOD: a full-rank CLASS PARAM= with DIST=NORMAL is not verified (STAT-GENMOD-003)", .{});
        // SAS 9.4 (2026-11-29): ORDER=FREQ with DESCENDING orders tied
        // frequencies by a rule not reproduced (A D C B E for 3,4,4,3,4).
        for (s.class_options) |o| if (o.descending and (o.order orelse s.order) == .freq)
            return proc.failGap(cx.diags, l0, "PROC GENMOD: CLASS ORDER=FREQ with DESCENDING in the Normal model is not verified (STAT-GENMOD-003)", .{});
        for (s.class) |ci| if (!has(s.effects, ci))
            return proc.failGap(cx.diags, l0, "PROC GENMOD: a CLASS variable that is not in the MODEL with DIST=NORMAL is not verified (STAT-GENMOD-003)", .{});
        if (s.by_cols.len > 0 or s.frequency != null or s.weight != null or s.output != null or link != .identity or s.effectplots.len > 0)
            return proc.failGap(cx.diags, l0, "PROC GENMOD: CLASS effects in a Normal model with BY, FREQ, WEIGHT, OUTPUT, EFFECTPLOT or LINK=LOG are not verified (STAT-GENMOD-003)", .{});
    }
    if (s.trials != null) return proc.failGap(cx.diags, l0, "PROC GENMOD: events/trials responses are not implemented (STAT-GENMOD-005)", .{});
    if ((s.frequency != null or s.weight != null) and s.output != null) return proc.failGap(cx.diags, l0, "PROC GENMOD: OUTPUT with FREQ or WEIGHT is not verified against SAS output (STAT-GENMOD-018)", .{});
    if (ds.columns.items[s.response].type != .num) return cx.diags.fail(error.ParseError, l0, "PROC GENMOD: the response variable must be numeric for DIST=NORMAL", .{});
    if (s.rorder_given and s.descending) return proc.failGap(cx.diags, l0, "PROC GENMOD: RORDER= together with DESCENDING for DIST=NORMAL is not verified", .{});
    try namelenGap(cx, s, l0);
    for (s.effects, 0..) |ci, j| if (has(s.effects[0..j], ci))
        return proc.failGap(cx.diags, l0, "PROC GENMOD: a repeated MODEL effect is not verified", .{});

    // SAS 9.4 (verified): an input with no observations ends the step with
    // this NOTE and no listing; the exit status is unaffected.
    // SAS 9.4 (verified): a WHERE statement or WHERE= option that selects no
    // row gives this NOTE and no listing.
    // SAS 9.4 (verified, STAT-GENMOD-001 close-out): an input emptied by a
    // constant OBS= or FIRSTOBS= data set option, or by `options obs=0`, gives
    // the plain "No observations in data set" NOTE (rc 0); FIRSTOBS= past the
    // end first draws its WARNING; FIRSTOBS= > OBS= is an ERROR pair and the
    // step stops. Mixed filters and a global FIRSTOBS= stay gaps.
    if (ds.rows.items.len == 0 and s.input.srcobs != null) {
        const dn = try modelDataName(a, s);
        if (s.where_statement and !s.data_options and !io.globalObsActive()) return cx.diags.note(l0, "No observations were selected from data set {s}.", .{dn});
        if (s.where_statement or s.other_filter)
            return proc.failGap(cx.diags, l0, "PROC GENMOD: an input emptied by WHERE together with OBS=/FIRSTOBS= or by other data set options is not verified", .{});
        if (s.data_options) {
            const first = s.firstobs_option orelse 1;
            if (s.obs_option) |o| if (first > o and o > 0) {
                try cx.diags.recoverableErr(l0, "FIRSTOBS option > OBS option - no data to read from file {s}.", .{dn});
                return cx.diags.fail(error.ParseError, l0, "No data set open to look up variables.", .{});
            };
            if (first > s.raw_rows) try cx.diags.warn(l0, "FIRSTOBS option > number of observations in {s}.", .{dn});
            return cx.diags.note(l0, "No observations in data set {s}.", .{dn});
        }
        if (io.global_firstobs > 1) return proc.failGap(cx.diags, l0, "PROC GENMOD: an input emptied by the FIRSTOBS= system option is not verified", .{});
        return cx.diags.note(l0, "No observations in data set {s}.", .{dn});
    }
    if (ds.rows.items.len == 0) return cx.diags.note(l0, "No observations in data set {s}.", .{try modelDataName(a, s)});
    const no_valid = "No valid observations due to invalid or missing values in the response, explanatory, offset, frequency, or weight variable.";
    var valid_groups: usize = 0;
    for (selections) |sel| valid_groups += @intFromBool(sel.used > 0);
    if (valid_groups == 0 and s.by_cols.len == 0) return cx.diags.fail(error.ParseError, l0, no_valid, .{});
    // SAS 9.4 (verified): a BY group without valid observations prints
    // nothing, logs this ERROR with its BY note, and the other groups run.
    if (valid_groups < groups.len and s.output != null) return proc.failGap(cx.diags, l0, "PROC GENMOD: OUTPUT with a BY group that has no valid observations is not verified", .{});
    // SAS 9.4 (verified): with BY, every group without valid observations
    // gets the ERROR and its BY note; nothing is printed if none has any.
    if (valid_groups == 0) {
        for (groups) |group| {
            try cx.diags.recoverableErr(0, no_valid, .{});
            try by.reportNote(a, cx.diags, ds, group.rows[0], s.by_cols);
        }
        return error.ParseError;
    }
    // SAS 9.4 (verified): DESCENDING with DIST=NORMAL only draws this NOTE.
    if (s.descending) try cx.diags.note(l0, "The DESCENDING option applies only to the multinomial distribution with ordinal response.", .{});
    // SAS 9.4 (verified, STAT-GENMOD-004): RORDER= with DIST=NORMAL only draws this NOTE.
    if (s.rorder_given) try cx.diags.note(l0, "The RORDER= option is appropriate only for the multinomial distribution with ordinal response or the binomial distribution with binary response. The option is not used.", .{});

    const p = s.effects.len + 1;
    var result: ?*Dataset = null;
    if (s.output) |request| {
        if (cx.lib.readonlyOut(request.name)) return cx.lib.failReadonly(request.name);
        // The section does not say what happens when a statistic takes the
        // name of an input variable; do not guess.
        for (request.items) |item| if (ds.indexOf(item.name) != null)
            return proc.failGap(cx.diags, l0, "PROC GENMOD: OUTPUT variable {s} already exists in the input data set; replacement is not verified", .{item.name});
        const created = try a.create(Dataset);
        created.* = Dataset.init(a, request.name);
        for (ds.columns.items) |c| _ = try created.addColumnLike(c.name, c);
        for (request.items) |item| _ = try created.addColumn(item.name, .num);
        result = created;
    }
    var body: Out = .empty;
    const Message = struct { row: []const Value, valid: bool = true };
    var messages: std.ArrayList(Message) = .empty;
    var last_fit: ?fit.Fit = null;
    for (groups, selections) |group, sel| {
        if (sel.used == 0) {
            try messages.append(a, .{ .row = group.rows[0], .valid = false });
            continue;
        }
        var cls: ?ClassFit = null;
        var q = p;
        if (s.class.len > 0 or s.noint) {
            const full = try logit.design(a, s, sel, group.rows);
            const alias = try kernel.aliased(a, full.x, sel.used, full.p, kernel.singular_default);
            // Only the documented GLM dependence (the last level of each CLASS
            // main effect, given the intercept) is verified.
            // NOINT (SAS 9.4 verified): the intercept is aliased and the
            // first CLASS main effect keeps all its levels.
            var first_class: ?usize = null;
            for (full.columns) |col| if (col.level != null) {
                first_class = col.effect;
                break;
            };
            for (alias, 0..) |flag, j| {
                var expected = j == 0 and s.noint;
                if (j > 0) if (full.columns[j - 1].level) |level| {
                    const k = std.mem.indexOfScalar(usize, s.class, s.effects[full.columns[j - 1].effect]).?;
                    expected = level + 1 == sel.levels[k].levels.len and !(s.noint and first_class == full.columns[j - 1].effect);
                };
                if (flag != expected) return proc.failGap(cx.diags, l0, "PROC GENMOD: linearly dependent model columns beyond the CLASS reference levels are not implemented (STAT-GENMOD-004)", .{});
            }
            const reduced = try a.alloc(usize, full.p);
            q = 0;
            for (alias, 0..) |flag, j| {
                reduced[j] = q;
                if (!flag) q += 1;
            }
            cls = .{ .full = full, .alias = alias, .reduced = reduced };
        }
        // The printed layouts for these boundaries are not verified against SAS.
        if (sel.used <= q + 2) return proc.failGap(cx.diags, l0, "PROC GENMOD: a fit with {d} usable observations for {d} parameters is not verified", .{ sel.used, q + 1 });
        const x = try a.alloc(f64, sel.used * q);
        const y = try a.alloc(f64, sel.used);
        for (sel.rows, 0..) |ri, i| {
            const row = group.rows[ri];
            y[i] = row[s.response].num;
            if (cls) |c| {
                for (c.alias, 0..) |flag, j| {
                    if (!flag) x[i * q + c.reduced[j]] = c.full.x[i * c.full.p + j];
                }
                continue;
            }
            x[i * p] = 1;
            for (s.effects, 1..) |ci, j| x[i * p + j] = row[ci].num;
        }
        const r = fit.fitNormalWeighted(a, x, y, sel.frequency, if (s.weight != null) sel.weight else null, q, link) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.Singular => return proc.failGap(cx.diags, l0, "PROC GENMOD: linearly dependent model columns (aliased parameters) are not implemented (STAT-GENMOD-004)", .{}),
            error.NotConverged => return proc.failGap(cx.diags, l0, "PROC GENMOD: the fit did not converge; nonconvergence reporting is not implemented", .{}),
            error.InvalidStart => return proc.failGap(cx.diags, l0, "PROC GENMOD: the log link needs a positive mean response for initial values; other starts are not implemented", .{}),
        };
        if (!(r.deviance > 0)) return proc.failGap(cx.diags, l0, "PROC GENMOD: a perfect fit (zero scale) is not verified", .{});
        last_fit = r;
        if (s.noint) {
            var class_effect = false;
            for (s.effects) |ci| class_effect = class_effect or has(s.class, ci);
            if (!class_effect) cls.?.lm = (try nointLagrange(a, x, y, q, r.beta, r.scale)) orelse
                return proc.failGap(cx.diags, l0, "PROC GENMOD: a singular information matrix for the NOINT Lagrange statistic is not verified", .{});
        }
        // STAT-ODSSEL-001: BY lines under an ODS SELECT/EXCLUDE list are not verified.
        if (s.by_cols.len > 0 and genmod_ods.named(cx.listing)) return proc.failGap(cx.diags, l0, "PROC GENMOD: ODS SELECT/EXCLUDE with BY groups is not verified", .{});
        if (s.by_cols.len > 0) try by.appendLine(a, &body, ds, group.rows[0], s.by_cols);
        var marks: genmod_ods.Marks = .{};
        const render_start = body.items.len;
        try render(a, &body, s, sel, link, r, &marks, cls);
        try genmod_ods.apply(a, &body, render_start, marks, cx.listing);
        if (result) |created| {
            const request = s.output.?;
            const h = (try output.leverages(a, x, r.mu, p, link)) orelse return proc.failGap(cx.diags, l0, "PROC GENMOD: OUTPUT leverages for a singular weighted cross-product matrix are not verified", .{});
            for (h) |hv| if (!(hv < 1)) return proc.failGap(cx.diags, l0, "PROC GENMOD: OUTPUT standardized residuals at leverage 1 are not verified", .{});
            // p.3556: every input observation gets a row. XBETA, STDXBETA and
            // the predicted value with its limits need only the covariates;
            // residuals and leverage need an observation used in the fit.
            var used: usize = 0;
            for (group.rows, 0..) |row, ri| {
                const fitted = used < sel.rows.len and sel.rows[used] == ri;
                var design: ?[]f64 = try a.alloc(f64, p);
                design.?[0] = 1;
                for (s.effects, 1..) |ci, j| {
                    if (selection.missing(row[ci])) {
                        design = null;
                        break;
                    }
                    design.?[j] = row[ci].num;
                }
                const cells = try a.alloc(Value, created.columns.items.len);
                @memcpy(cells[0..row.len], row);
                for (request.items, row.len..) |item, ci|
                    cells[ci] = .{ .num = output.value(item.kind, .{ .x = design, .y = row[s.response].num, .h = if (fitted) h[used] else null }, r, link, z95) };
                if (fitted) used += 1;
                try created.appendRow(cells);
            }
        }
        try messages.append(a, .{ .row = group.rows[0] });
    }
    for (messages.items) |m| {
        if (!m.valid) {
            try cx.diags.recoverableErr(0, no_valid, .{});
            try by.reportNote(a, cx.diags, ds, m.row, s.by_cols);
            continue;
        }
        try cx.diags.note(0, "Algorithm converged.", .{});
        try cx.diags.note(0, "The scale parameter was estimated by maximum likelihood.", .{});
        if (s.by_cols.len > 0) try by.reportNote(a, cx.diags, ds, m.row, s.by_cols);
    }
    if (result) |created| {
        const member = s.output.?.name;
        try cx.lib.put(member, created);
        // Reference log: "NOTE: The data set WORK.RESIDUALS has 16 observations and 9 variables."
        // ponytail: a one-level name is reported under WORK (no USER libref lookup).
        const upper = try std.ascii.allocUpperString(a, member);
        const prefix: []const u8 = if (std.mem.indexOfScalar(u8, member, '.') == null) "WORK." else "";
        try cx.diags.note(0, "The data set {s}{s} has {d} observations and {d} variables.", .{ prefix, upper, created.rows.items.len, created.columns.items.len });
    }
    if (s.effectplots.len > 0) effectPlots(cx, s, groups[0].rows, selections[0], last_fit.?) catch |e| {
        // SAS 9.4 (verified): EFFECTPLOT applicability errors come after the
        // listing is printed.
        try out.appendSlice(a, body.items);
        return e;
    };
    try out.appendSlice(a, body.items);
}

/// STAT-COMMON-024: EFFECTPLOT for the single-group Normal identity fit.
/// With ODS Graphics off SAS 9.4 only warns (once per step, verified). With
/// it on, the applicability checks run and the FIT data is computed, but no
/// graph is rendered: that stays a D-009 gap (STAT-GENMOD-020).
fn graphicsOn(cx: proc.ProcCtx) bool {
    return if (cx.graphics) |g| g.enabled == true else false;
}

fn covariateNames(cx: proc.ProcCtx, s: Spec) ![]const []const u8 {
    const names = try cx.arena.alloc([]const u8, s.effects.len);
    for (s.effects, names) |ci, *n| n.* = s.input.ds.columns.items[ci].name;
    return names;
}

/// Unimplemented EFFECTPLOT requests end the step before anything is printed,
/// unless SAS would report an applicability ERROR after the listing.
fn effectPlotGaps(cx: proc.ProcCtx, s: Spec) diag.Error!void {
    const names = try covariateNames(cx, s);
    for (s.effectplots) |spec| {
        if (effectplot.violation(spec, .{ .continuous = names }) != null) continue;
        const pt = spec.plot_type orelse effectplot.defaultType(0, names.len) orelse
            return proc.failGap(cx.diags, spec.line, "PROC GENMOD: EFFECTPLOT without a Table 20.16 default plot-type is not verified", .{});
        if (pt != .fit) return proc.failGap(cx.diags, spec.line, "PROC GENMOD: EFFECTPLOT {s} is not implemented (STAT-GENMOD-020)", .{@tagName(pt)});
        if (spec.unimplemented.len > 0) return proc.failGap(cx.diags, spec.line, "PROC GENMOD: EFFECTPLOT option {s} is not implemented (STAT-GENMOD-020)", .{spec.unimplemented[0]});
        if (spec.x.len == 0 and names.len != 1) return proc.failGap(cx.diags, spec.line, "PROC GENMOD: EFFECTPLOT FIT without X= in a model with several covariates is not verified", .{});
        const xname = if (spec.x.len > 0) spec.x[0] else names[0];
        for (spec.at) |item| {
            if (eq(item.name, xname)) return proc.failGap(cx.diags, spec.line, "PROC GENMOD: EFFECTPLOT AT for the X= variable is not verified", .{});
            if (item.value == .numbers and item.value.numbers.len > 1) return proc.failGap(cx.diags, spec.line, "PROC GENMOD: EFFECTPLOT with several AT values (paneled plots) is not implemented (STAT-GENMOD-020)", .{});
            var known = false;
            for (names) |n| known = known or eq(n, item.name);
            if (!known) return proc.failGap(cx.diags, spec.line, "PROC GENMOD: EFFECTPLOT AT for a variable outside the model is not verified", .{});
        }
    }
}

fn effectPlots(cx: proc.ProcCtx, s: Spec, rows: []const []const Value, sel: Selection, r: fit.Fit) diag.Error!void {
    const a = cx.arena;
    if (!graphicsOn(cx)) return cx.diags.warnStatus(0, "You must enable ODS graphics before requesting plots.", .{});
    const names = try covariateNames(cx, s);
    for (s.effectplots) |spec| try effectplot.check(cx.diags, spec, .{ .continuous = names });
    for (s.effectplots) |spec| {
        const pt = spec.plot_type orelse effectplot.defaultType(0, names.len) orelse
            return proc.failGap(cx.diags, spec.line, "PROC GENMOD: EFFECTPLOT without a Table 20.16 default plot-type is not verified", .{});
        if (pt != .fit) return proc.failGap(cx.diags, spec.line, "PROC GENMOD: EFFECTPLOT {s} is not implemented (STAT-GENMOD-020)", .{@tagName(pt)});
        if (spec.unimplemented.len > 0) return proc.failGap(cx.diags, spec.line, "PROC GENMOD: EFFECTPLOT option {s} is not implemented (STAT-GENMOD-020)", .{spec.unimplemented[0]});
        if (spec.x.len == 0 and names.len != 1) return proc.failGap(cx.diags, spec.line, "PROC GENMOD: EFFECTPLOT FIT without X= in a model with several covariates is not verified", .{});
        const xname = if (spec.x.len > 0) spec.x[0] else names[0];
        const p = names.len + 1;
        const base = try a.alloc(f64, p);
        base[0] = 1;
        var xcol: usize = 0;
        var xmin: f64 = 0;
        var xmax: f64 = 0;
        for (s.effects, names, 1..) |ci, n, j| {
            var sum: f64 = 0;
            var lo = std.math.inf(f64);
            var hi = -std.math.inf(f64);
            for (sel.rows) |ri| {
                const v = rows[ri][ci].num;
                sum += v;
                lo = @min(lo, v);
                hi = @max(hi, v);
            }
            if (eq(n, xname)) {
                xcol = j;
                xmin = lo;
                xmax = hi;
                base[j] = 0;
                continue;
            }
            base[j] = effectplot.fixedValue(spec, n, sum / @as(f64, @floatFromInt(sel.rows.len)), lo, hi) orelse
                return proc.failGap(cx.diags, spec.line, "PROC GENMOD: EFFECTPLOT with several AT values (paneled plots) is not implemented (STAT-GENMOD-020)", .{});
        }
        for (spec.at) |item| if (eq(item.name, xname))
            return proc.failGap(cx.diags, spec.line, "PROC GENMOD: EFFECTPLOT AT for the X= variable is not verified", .{});
        _ = try effectplot.fitRows(a, spec, r.beta, r.cov, base, xcol, xmin, xmax);
    }
    return proc.failGap(cx.diags, s.effectplots[0].line, "PROC GENMOD: the EFFECTPLOT FitPlot graph and its ODS OUTPUT data are not rendered (ODS Graphics output; STAT-GENMOD-020)", .{});
}

test {
    _ = @import("genmod_tests.zig");
    _ = @import("genmod_fit.zig");
    _ = @import("genmod_binomial.zig");
}
