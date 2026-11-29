//! PROC CALIS multiple-group analysis (STAT-CALIS-003), SAS/STAT 15.4
//! Chapter 33: classes of statements (pp.1484-1487), single-group and
//! multiple-group multiple-model syntax (pp.1487-1488), GROUP statement
//! (pp.1565-1568).
//!
//! Entered from calis.run when the step has a GROUP statement. Implemented
//! (reference runs 2026-11-29, invented data, plus the ticket's Example
//! 33.21 reference listing):
//!   - `GROUP i < / DATA= NOBS= LABEL=|NAME= >`, its range ERROR and the
//!     duplicate-number ERROR; the scope of a GROUP statement (FREQ twice in
//!     one group: SAS's ERROR; a group VAR naming the model variables);
//!   - `MODEL i / GROUPS= i j ...` (space or comma lists), the "not fitted
//!     by any model" and "fitted by more than one model" ERRORs, BY with
//!     GROUP (ERROR);
//!   - ONE model fitting every group, saturated MSTRUCT (with or without
//!     VAR=; without a MODEL statement the single implicit model), i.e. the
//!     test of equal covariance matrices: Sigma = sum n_g S_g / n, n_g =
//!     N_g - 1, F = log|Sigma| - sum (n_g/n) log|S_g|, chi-square n F,
//!     df (G-1) p(p+1)/2, CHICORRECT=EQCOVMAT Box's factor
//!     1 - (2p^2+3p-1)/(6(p+1)(G-1)) (sum 1/n_g - 1/n);
//!   - the listing tables ModelingInfo, MSTRUCTVariables, MSTRUCTCovInit and
//!     Fit (FITINDEX NOINDEXTYPE ON(ONLY)=[CHISQ DF PROBCHI]) under an ODS
//!     SELECT list naming only those tables.
//!
//! Everything else is a loud D-009 gap: the full listing (descriptive
//! statistics, optimization history, estimates; STAT-CALIS-011/-017/-029),
//! other model types and several models (STAT-CALIS-002/-006/-011),
//! FREQ/WEIGHT use, missing values, other options (feature tickets).
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const lex = @import("../lexer.zig");
const calis = @import("calis.zig");
const logit = @import("logistic_fit.zig");
const A = std.mem.Allocator;
const Out = std.ArrayList(u8);
const eq = std.ascii.eqlIgnoreCase;

fn at(t: []const lex.Token, i: usize, tag: lex.Tag) bool {
    return i < t.len and t[i].tag == tag;
}
fn kw(t: []const lex.Token, i: usize, text: []const u8) bool {
    return at(t, i, .name) and eq(t[i].text, text);
}
fn invalid(cx: proc.ProcCtx, t: []const lex.Token, i: usize) diag.Error {
    return cx.diags.fail(error.ParseError, if (i < t.len) t[i].line else 0, "PROC CALIS: invalid statement or token {s}", .{if (i < t.len) t[i].text else "<end>"});
}
fn gap(cx: proc.ProcCtx, line: usize, comptime text: []const u8, args: anytype) diag.Error {
    return proc.failGap(cx.diags, line, "PROC CALIS: " ++ text, args);
}

const table_names = [_][]const u8{ "ModelingInfo", "MSTRUCTVariables", "MSTRUCTCovInit", "Fit" };
/// ODS SELECT/EXCLUDE names of the tables this module produces.
pub fn known(name: []const u8) bool {
    for (table_names) |n| if (eq(n, name)) return true;
    return false;
}

/// True when the PROC CALIS step (tokens from PROC) has a GROUP statement.
pub fn hasGroup(t: []const lex.Token) bool {
    var i: usize = 0;
    var start = true;
    while (i < t.len and !at(t, i, .eof)) : (i += 1) {
        if (start and kw(t, i, "group") and !at(t, i + 1, .eq)) return true;
        start = at(t, i, .semicolon);
    }
    return false;
}

const GroupDef = struct {
    num: u32,
    line: usize,
    data: ?[]const u8 = null,
    nobs: ?f64 = null,
    label: ?[]const u8 = null,
    /// Group-scope VAR variable names (null: the global VAR).
    vars: ?[]const []const u8 = null,
    freq: bool = false,
    model: ?usize = null,
};
const ModelDef = struct {
    num: u32,
    groups: []const u32 = &.{},
    mstruct: bool = false,
    mvars: ?[]const []const u8 = null,
};

/// Group or model number (p.1565 / p.1605): integer 1..9999; SAS's range
/// ERROR (reference runs `group 0`, `model 0`).
fn number(cx: proc.ProcCtx, t: []const lex.Token, i: usize) diag.Error!u32 {
    if (!at(t, i, .number)) return invalid(cx, t, i);
    const v = std.fmt.parseFloat(f64, t[i].text) catch return invalid(cx, t, i);
    if (v != @trunc(v)) return gap(cx, t[i].line, "a fractional GROUP or MODEL number is not verified", .{});
    if (v < 1 or v > 9999) return cx.diags.fail(error.ParseError, t[i].line, "The parameter value {s} is not within the required range of 1 and 9999.", .{t[i].text});
    return @intFromFloat(v);
}

fn names(cx: proc.ProcCtx, t: []const lex.Token, from: usize, end: usize) diag.Error![]const []const u8 {
    var l: std.ArrayList([]const u8) = .empty;
    for (from..end) |j| {
        if (!at(t, j, .name)) return gap(cx, t[j].line, "variable lists are not implemented in this multiple-group statement", .{});
        for (l.items) |n| if (eq(n, t[j].text)) return gap(cx, t[j].line, "a repeated variable is not verified", .{});
        try l.append(cx.arena, t[j].text);
    }
    if (l.items.len == 0) return invalid(cx, t, end);
    return l.items;
}

fn sameSet(x: []const []const u8, y: []const []const u8) bool {
    if (x.len != y.len) return false;
    for (x) |n| {
        for (y) |m| {
            if (eq(n, m)) break;
        } else return false;
    }
    return true;
}

const Fitx = struct { only: bool = false, noindextype: bool = false, eqcov: bool = false, seen: bool = false };

/// `FITINDEX NOINDEXTYPE ON(ONLY)=[CHISQ DF PROBCHI] CHICORRECT=` (the forms
/// in the reference runs); other FITINDEX options belong to STAT-CALIS-023.
fn parseFitindex(cx: proc.ProcCtx, t: []const lex.Token, start: usize, end: usize, f: *Fitx) diag.Error!void {
    if (f.seen) return gap(cx, t[start].line, "a second FITINDEX statement is not verified (STAT-CALIS-023)", .{});
    f.seen = true;
    var i = start + 1;
    while (i < end) {
        if (kw(t, i, "noindextype")) {
            f.noindextype = true;
            i += 1;
        } else if (kw(t, i, "on") and at(t, i + 1, .lparen) and kw(t, i + 2, "only") and at(t, i + 3, .rparen) and at(t, i + 4, .eq) and at(t, i + 5, .lbrace)) {
            const want = [_][]const u8{ "chisq", "df", "probchi" };
            var j = i + 6;
            for (want) |w| {
                if (!kw(t, j, w)) return gap(cx, t[i].line, "FITINDEX ON(ONLY)= lists other than [CHISQ DF PROBCHI] are not implemented (STAT-CALIS-023)", .{});
                j += 1;
            }
            if (!at(t, j, .rbrace)) return gap(cx, t[i].line, "FITINDEX ON(ONLY)= lists other than [CHISQ DF PROBCHI] are not implemented (STAT-CALIS-023)", .{});
            f.only = true;
            i = j + 1;
        } else if (kw(t, i, "chicorrect") and at(t, i + 1, .eq) and kw(t, i + 2, "eqcovmat")) {
            f.eqcov = true;
            i += 3;
        } else return gap(cx, t[i].line, "FITINDEX option {s} is not implemented (STAT-CALIS-023)", .{t[i].text});
    }
}

const Parsed = struct {
    groups: []GroupDef,
    models: []ModelDef,
    global_vars: ?[]const []const u8,
    fitx: Fitx,
    noprint: bool,
};

fn parse(cx: proc.ProcCtx, t: []const lex.Token) diag.Error!Parsed {
    var i: usize = 2;
    var noprint = false;
    while (i < t.len and !at(t, i, .semicolon) and !at(t, i, .eof)) {
        if (kw(t, i, "noprint")) {
            noprint = true;
            i += 1;
        } else return gap(cx, t[i].line, "PROC CALIS statement option {s} with GROUP statements is not implemented (later STAT-CALIS tickets)", .{t[i].text});
    }
    if (!at(t, i, .semicolon)) return invalid(cx, t, i);
    i += 1;
    var groups: std.ArrayList(GroupDef) = .empty;
    var models: std.ArrayList(ModelDef) = .empty;
    var global_vars: ?[]const []const u8 = null;
    var fitx: Fitx = .{};
    var has_by = false;
    // Scope (p.1488): the latest GROUP or MODEL statement.
    const Scope = enum { proc, group, model };
    var scope: Scope = .proc;
    var implicit: ModelDef = .{ .num = 1 };
    var main_outside = false;
    while (i < t.len and !at(t, i, .eof)) {
        if (at(t, i, .semicolon)) {
            i += 1;
            continue;
        }
        var end = i;
        while (end < t.len and !at(t, end, .semicolon) and !at(t, end, .eof)) end += 1;
        if (!at(t, end, .semicolon)) return invalid(cx, t, i);
        const line = t[i].line;
        // ODS statements inside the step are applied by main.zig.
        if (kw(t, i, "run") or kw(t, i, "quit") or kw(t, i, "ods")) {} else if (kw(t, i, "group")) {
            const num = try number(cx, t, i + 1);
            // Reference run `group 1; group 1;`: this ERROR, no listing.
            for (groups.items) |g| if (g.num == num) return cx.diags.fail(error.ParseError, line, "Group {d}. Multiple definitions. Use a distinct number for each group.", .{num});
            var g: GroupDef = .{ .num = num, .line = line };
            var j = i + 2;
            if (j < end) {
                if (!at(t, j, .slash)) return invalid(cx, t, j);
                j += 1;
            }
            while (j < end) {
                if (!at(t, j, .name)) return invalid(cx, t, j);
                const o = t[j].text;
                if (eq(o, "data") and at(t, j + 1, .eq) and at(t, j + 2, .name)) {
                    if (at(t, j + 3, .dot) or at(t, j + 3, .lparen)) return gap(cx, line, "a two-level name or data set options on GROUP DATA= are not verified", .{});
                    g.data = t[j + 2].text;
                    j += 3;
                } else if (eq(o, "nobs") and at(t, j + 1, .eq) and at(t, j + 2, .number)) {
                    g.nobs = std.fmt.parseFloat(f64, t[j + 2].text) catch return invalid(cx, t, j + 2);
                    if (g.nobs.? < 2 or g.nobs.? != @trunc(g.nobs.?)) return gap(cx, line, "a GROUP NOBS= value below 2 or fractional is not verified", .{});
                    j += 3;
                } else if ((eq(o, "label") or eq(o, "name")) and at(t, j + 1, .eq) and (at(t, j + 2, .name) or at(t, j + 2, .string))) {
                    if (t[j + 2].text.len > 256) return gap(cx, line, "a GROUP label longer than 256 characters is not verified", .{});
                    g.label = t[j + 2].text;
                    j += 3;
                } else return gap(cx, t[j].line, "GROUP statement option {s} is not implemented (later STAT-CALIS tickets)", .{o});
            }
            try groups.append(cx.arena, g);
            scope = .group;
        } else if (kw(t, i, "model")) {
            var m: ModelDef = .{ .num = try number(cx, t, i + 1) };
            var j = i + 2;
            if (j < end) {
                if (!at(t, j, .slash)) return invalid(cx, t, j);
                j += 1;
            }
            while (j < end) {
                if ((kw(t, j, "groups") or kw(t, j, "group")) and at(t, j + 1, .eq)) {
                    j += 2;
                    var l: std.ArrayList(u32) = .empty;
                    while (j < end and (at(t, j, .number) or at(t, j, .comma))) : (j += 1) {
                        if (at(t, j, .comma)) continue;
                        try l.append(cx.arena, try number(cx, t, j));
                    }
                    // Reference run `groups=1-2`: a SAS syntax ERROR.
                    if (at(t, j, .minus)) return invalid(cx, t, j);
                    if (l.items.len == 0) return invalid(cx, t, j);
                    m.groups = l.items;
                } else return gap(cx, t[j].line, "MODEL statement option {s} in a multiple-group analysis is not implemented (later STAT-CALIS tickets)", .{t[j].text});
            }
            for (models.items) |o| if (o.num == m.num) return gap(cx, line, "a repeated MODEL number is not verified", .{});
            try models.append(cx.arena, m);
            scope = .model;
        } else if (kw(t, i, "mstruct")) {
            var mv: ?[]const []const u8 = null;
            var j = i + 1;
            if (j < end) {
                if (!(kw(t, j, "var") and at(t, j + 1, .eq))) return gap(cx, line, "MSTRUCT options other than VAR= are not implemented (STAT-CALIS-011)", .{});
                j += 2;
                if (at(t, j, .lbrace)) return gap(cx, line, "MSTRUCT VAR=[...] is not implemented (STAT-CALIS-011)", .{});
                mv = try names(cx, t, j, end);
            }
            const target: *ModelDef = if (scope == .model) &models.items[models.items.len - 1] else blk: {
                main_outside = true;
                break :blk &implicit;
            };
            if (target.mstruct) return gap(cx, line, "a second main model statement in one model is not verified", .{});
            target.mstruct = true;
            target.mvars = mv;
        } else if (kw(t, i, "var")) {
            const vs = try names(cx, t, i + 1, end);
            switch (scope) {
                .proc => {
                    if (global_vars != null) return cx.diags.fail(error.ParseError, line, "You cannot specify the VAR statement more than once without defining a new group using the GROUP statement.", .{});
                    global_vars = vs;
                },
                .group => {
                    const g = &groups.items[groups.items.len - 1];
                    if (g.vars != null) return gap(cx, line, "a second VAR statement in one group is not verified", .{});
                    g.vars = vs;
                },
                .model => return gap(cx, line, "a VAR statement in the scope of a MODEL statement is not verified", .{}),
            }
        } else if (kw(t, i, "freq") or kw(t, i, "weight")) {
            if (scope == .group and kw(t, i, "freq")) {
                const g = &groups.items[groups.items.len - 1];
                // Reference run `group 1; freq a; freq b;`: this ERROR.
                if (g.freq) return cx.diags.fail(error.ParseError, line, "Group {d}. You cannot specify the FREQ statement more than once in the group.", .{g.num});
                g.freq = true;
            } else return gap(cx, line, "the {s} statement in a multiple-group analysis is not verified", .{t[i].text});
        } else if (kw(t, i, "by")) {
            has_by = true;
        } else if (kw(t, i, "fitindex")) {
            try parseFitindex(cx, t, i, end, &fitx);
        } else {
            return gap(cx, line, "the {s} statement in a multiple-group analysis is not implemented (later STAT-CALIS tickets)", .{t[i].text});
        }
        i = end + 1;
    }
    // Reference run: BY with GROUP statements -> this ERROR, no listing.
    if (has_by) return cx.diags.fail(error.ParseError, 0, "PROC CALIS does not support the simultaneous use of the BY statement and the GROUP statement.", .{});
    for (groups.items) |g| if (g.freq) return gap(cx, g.line, "the FREQ statement in a multiple-group analysis is not verified", .{});
    if (models.items.len == 0) {
        // Reference run: GROUP statements and MSTRUCT without MODEL -> one
        // model fitting every group, no `Model 1.` prefixes.
        if (!implicit.mstruct) return gap(cx, 0, "GROUP statements without a model statement are not verified", .{});
        implicit.num = 0;
        const gs = try cx.arena.alloc(u32, groups.items.len);
        for (groups.items, 0..) |g, k| gs[k] = g.num;
        implicit.groups = gs;
        try models.append(cx.arena, implicit);
    } else if (main_outside) return gap(cx, 0, "a main model statement before the first MODEL statement is not verified", .{});
    for (models.items) |m| if (m.groups.len == 0) return gap(cx, 0, "a MODEL statement without GROUPS= in a multiple-group analysis is not verified", .{});
    // Reference runs (groups 1 and 2; `groups=1`, `groups=1,3`, model 1
    // groups=1,2 + model 2 groups=2): the first group in definition order
    // without exactly one model gets this ERROR, no listing.
    for (groups.items) |*g| {
        for (models.items, 0..) |m, mi| for (m.groups) |gn| if (gn == g.num) {
            if (g.model != null) return cx.diags.fail(error.ParseError, 0, "Group {d} is fitted by more than one model.", .{g.num});
            g.model = mi;
        };
        if (g.model == null) return cx.diags.fail(error.ParseError, 0, "Group {d} is not fitted by any model.", .{g.num});
    }
    for (models.items) |m| for (m.groups) |gn| {
        for (groups.items) |g| {
            if (g.num == gn) break;
        } else return gap(cx, 0, "MODEL GROUPS= naming an undefined group is not verified", .{});
    };
    if (models.items.len > 1) return gap(cx, 0, "several models in a multiple-group analysis are not implemented (STAT-CALIS-006/-011)", .{});
    if (!models.items[0].mstruct) return gap(cx, 0, "a model other than a saturated MSTRUCT model in a multiple-group analysis is not implemented (STAT-CALIS-002/-011)", .{});
    if (groups.items.len < 2) return gap(cx, 0, "a single GROUP statement is not verified", .{});
    return .{ .groups = groups.items, .models = models.items, .global_vars = global_vars, .fitx = fitx, .noprint = noprint };
}

/// Which of the four implemented tables an ODS SELECT list asks for; any
/// other listing state is a gap (the full listing is not implemented).
const Tables = struct { info: bool, vars: bool, init: bool, fit: bool };
fn selected(cx: proc.ProcCtx) diag.Error!Tables {
    const full = "the full multiple-group listing (descriptive statistics, optimization, estimates) is not implemented (STAT-CALIS-011/-017/-029); only ODS SELECT of ModelingInfo, MSTRUCTVariables, MSTRUCTCovInit and Fit is";
    const l = cx.listing orelse return gap(cx, 0, full, .{});
    if (l.trace != null) return gap(cx, 0, "ODS TRACE of PROC CALIS tables is not implemented (STAT-CALIS-029)", .{});
    const nothing: Tables = .{ .info = false, .vars = false, .init = false, .fit = false };
    // ODS LISTING CLOSE / SELECT NONE / EXCLUDE ALL: nothing is listed.
    if (!l.open or (!l.named() and !l.accepts("Calis"))) return nothing;
    var any_select = false;
    inline for (.{ "overall", "destination" }) |field| switch (@field(l, field)) {
        .all, .none => {},
        .select => |pats| {
            any_select = true;
            for (pats) |p| {
                const last = if (std.mem.lastIndexOfScalar(u8, p, '.')) |d| p[d + 1 ..] else p;
                if (!known(last)) return gap(cx, 0, "ODS SELECT of PROC CALIS table {s} in a multiple-group analysis is not implemented (STAT-CALIS-029)", .{p});
            }
        },
        .exclude => return gap(cx, 0, "ODS EXCLUDE in a multiple-group PROC CALIS analysis is not implemented (STAT-CALIS-029)", .{}),
    };
    if (!any_select) return gap(cx, 0, full, .{});
    return .{ .info = l.accepts("Calis.ModelingInfo"), .vars = l.accepts("Calis.MSTRUCTVariables"), .init = l.accepts("Calis.MSTRUCTCovInit"), .fit = l.accepts("Calis.Fit") };
}

const Data = struct { name: []const u8, typed: bool, read: usize, used: usize, nobs: f64, data_n: f64, cov: []const f64 };

fn readGroup(cx: proc.ProcCtx, g: GroupDef, vars: []const []const u8) diag.Error!Data {
    const dname = g.data orelse return gap(cx, g.line, "a GROUP statement without DATA= is not verified", .{});
    const ds = cx.lib.find(dname) orelse {
        const upper = try std.ascii.allocUpperString(cx.arena, dname);
        return cx.diags.fail(error.ParseError, g.line, "File WORK.{s}.DATA does not exist.", .{upper});
    };
    const cols = try cx.arena.alloc(usize, vars.len);
    for (vars, 0..) |v, k| {
        const c = ds.indexOf(v) orelse return cx.diags.fail(error.ParseError, g.line, "Variable {s} not found.", .{v});
        if (ds.columns.items[c].type != .num) return cx.diags.fail(error.ParseError, g.line, "Variable {s} in list does not match type prescribed for this list.", .{v});
        cols[k] = c;
    }
    var s: calis.Spec = .{ .input = .{ .ds = ds }, .data_name = dname, .y = cols[0], .xs = cols[1..], .nobs = g.nobs };
    var typed = false;
    if (ds.ds_type) |ty| {
        if (!eq(ty, "cov")) return gap(cx, g.line, "TYPE={s} group data sets are not verified in a multiple-group analysis", .{ty});
        typed = true;
        s.typed = true;
        s.kind = .cov;
    }
    const rows = ds.rows.items;
    const m = if (typed) try calis.typedMoments(cx, s, rows) else try calis.moments(cx, s, rows);
    if (m.missing > 0 or m.dropped > 0) return gap(cx, g.line, "omitted observations in a multiple-group analysis are not verified", .{});
    var nobs = m.nobs;
    var data_n = m.nobs;
    if (g.nobs) |v| {
        if (typed and !m.no_n and v != m.nobs) return gap(cx, g.line, "GROUP NOBS= with a TYPE=COV _TYPE_=N row is not verified", .{});
        nobs = v;
        if (m.no_n) data_n = v;
    }
    if (!typed and m.used < 2) return gap(cx, g.line, "a group with fewer than 2 observations is not verified", .{});
    return .{ .name = try std.fmt.allocPrint(cx.arena, "WORK.{s}", .{try std.ascii.allocUpperString(cx.arena, dname)}), .typed = typed, .read = m.read, .used = m.used, .nobs = nobs, .data_n = data_n, .cov = m.cov };
}

/// log determinant of a symmetric positive definite p x p matrix
/// (Cholesky), null when not positive definite.
fn logdet(a: A, m: []const f64, p: usize) !?f64 {
    const l = try a.dupe(f64, m);
    var s: f64 = 0;
    for (0..p) |j| {
        var d = l[j * p + j];
        for (0..j) |k| d -= l[j * p + k] * l[j * p + k];
        if (!(d > 1e-12 * @abs(m[j * p + j]))) return null;
        const r = @sqrt(d);
        l[j * p + j] = r;
        s += 2 * @log(r);
        for (j + 1..p) |i| {
            var x = l[i * p + j];
            for (0..j) |k| x -= l[i * p + k] * l[j * p + k];
            l[i * p + j] = x / r;
        }
    }
    return s;
}

pub const Test = struct { chisq: f64, df: usize, prob: f64 };

/// Equal-covariance test of G groups (one saturated MSTRUCT model fitting
/// every group, maximum likelihood): see the module comment.
pub fn equalCov(a: A, covs: []const []const f64, ns: []const f64, p: usize, box: bool) !?Test {
    var n: f64 = 0;
    for (ns) |x| n += x;
    const pooled = try a.alloc(f64, p * p);
    @memset(pooled, 0);
    for (covs, ns) |c, x| for (pooled, c) |*d, v| {
        d.* += x * v / n;
    };
    var f = (try logdet(a, pooled, p)) orelse return null;
    for (covs, ns) |c, x| f -= x / n * ((try logdet(a, c, p)) orelse return null);
    var chi = n * f;
    const G: f64 = @floatFromInt(covs.len);
    const pf: f64 = @floatFromInt(p);
    if (box) {
        var inv: f64 = 0;
        for (ns) |x| inv += 1 / x;
        chi *= 1 - (2 * pf * pf + 3 * pf - 1) / (6 * (pf + 1) * (G - 1)) * (inv - 1 / n);
    }
    const df = (covs.len - 1) * p * (p + 1) / 2;
    return .{ .chisq = chi, .df = df, .prob = logit.chiTail(chi, df) };
}

fn padTo(a: A, out: *Out, text: []const u8, w: usize, right: bool) !void {
    if (right) try out.appendNTimes(a, ' ', w -| text.len);
    try out.appendSlice(a, text);
    if (!right) try out.appendNTimes(a, ' ', w -| text.len);
}

fn page(cx: proc.ProcCtx, out: *Out, first: *bool, subtitle: []const u8) !void {
    const a = cx.arena;
    if (!first.*) if (cx.listing_titles) |titles| {
        const before = out.items.len;
        try titles.emitTitles(a, out);
        if (out.items.len > before) try out.insert(a, before, '\n');
    };
    first.* = false;
    try out.print(a, "\nThe CALIS Procedure\nCovariance Structure Analysis: {s}\n\n", .{subtitle});
}

pub fn run(cx: proc.ProcCtx, out: *Out, t: []const lex.Token) diag.Error!void {
    const a = cx.arena;
    const ps = try parse(cx, t);
    const model = ps.models[0];
    const prefix: []const u8 = if (model.num == 0) "" else try std.fmt.allocPrint(a, "Model {d}. ", .{model.num});
    // Model variables: MSTRUCT VAR=, else the global VAR list (reference
    // run: the VAR= NOTE, the variables in global VAR order).
    if (model.mvars) |mv| if (ps.global_vars) |gv| {
        // Reference run: VAR a b c with MSTRUCT VAR=a b c.
        if (mv.len != gv.len) return gap(cx, 0, "MSTRUCT VAR= different from the VAR statement is not verified", .{});
        for (mv, gv) |x, y| if (!eq(x, y)) return gap(cx, 0, "MSTRUCT VAR= different from the VAR statement is not verified", .{});
    };
    const vars = model.mvars orelse ps.global_vars orelse return gap(cx, 0, "MSTRUCT without VAR= or a VAR statement (all numeric variables) is not verified", .{});
    if (model.mvars == null) {
        if (model.num == 0) return gap(cx, 0, "MSTRUCT without VAR= and without a MODEL statement is not verified", .{});
        try cx.diags.note(0, "Model {d}. Because the VAR= option is not provided in the MSTRUCT statement, all numerical variables specified in the associated groups are analyzed in the model.", .{model.num});
    }
    for (ps.groups) |g| if (g.vars) |gv| if (!sameSet(gv, vars)) return gap(cx, g.line, "a group VAR list other than the model variables is not verified", .{});
    const tables = try selected(cx);
    try cx.diags.note(0, "{s}All lower triangular elements in the _COV_ matrix are parameters.", .{prefix});
    const p = vars.len;
    const data = try a.alloc(Data, ps.groups.len);
    for (ps.groups, 0..) |g, k| {
        data[k] = try readGroup(cx, g, vars);
        if (!data[k].typed and data[k].nobs != data[k].data_n) try cx.diags.note(0, "Group {d}. The number of observations ({d}) specified in the NOBS= or EDF= option is different from the number of observations ({d}) in the input data set. The value specified in the NOBS= or EDF= option is used in computing the model fit chi-square statistic.", .{ g.num, data[k].nobs, data[k].data_n });
    }
    for (data[1..]) |d| if (d.typed != data[0].typed) return gap(cx, 0, "raw and TYPE=COV groups together are not verified", .{});
    var any_label = false;
    for (ps.groups) |g| any_label = any_label or g.label != null;
    for (ps.groups) |g| if (any_label and g.label == null) return gap(cx, g.line, "labels on some groups only are not verified", .{});
    const covs = try a.alloc([]const f64, data.len);
    const ns = try a.alloc(f64, data.len);
    for (data, 0..) |d, k| {
        covs[k] = d.cov;
        ns[k] = d.nobs - 1;
    }
    const res = (try equalCov(a, covs, ns, p, ps.fitx.eqcov)) orelse return gap(cx, 0, "a group covariance matrix that is not positive definite is not verified", .{});
    if (tables.fit and !(ps.fitx.only and ps.fitx.noindextype)) return gap(cx, 0, "the multiple-group Fit Summary other than FITINDEX NOINDEXTYPE ON(ONLY)=[CHISQ DF PROBCHI] is not implemented (STAT-CALIS-023)", .{});
    if (!ps.noprint) {
        var first = true;
        if (tables.info or tables.vars or tables.init) try page(cx, out, &first, "Model and Initial Values");
        if (tables.info) try modelingInfo(cx, out, ps, data, model.num != 0);
        if (tables.vars) {
            if (tables.info) try out.appendSlice(a, "\n\n");
            try out.print(a, "{s}Variables in the Model\n\n", .{prefix});
            var line: Out = .empty;
            for (vars, 0..) |v, k| {
                if (k > 0) try line.appendSlice(a, "  ");
                try line.appendSlice(a, v);
            }
            const count = try std.fmt.allocPrint(a, "Number of Variables = {d}", .{p});
            const title_len = prefix.len + "Variables in the Model".len;
            // ponytail: a names line wider than the title (centering) was
            // not in the reference runs.
            if (line.items.len > title_len) return gap(cx, 0, "a Variables in the Model line wider than its title is not verified", .{});
            try padTo(a, out, line.items, count.len, false);
            try out.print(a, "\n\n{s}\n", .{count});
        }
        if (tables.init) {
            if (tables.info or tables.vars) try out.appendSlice(a, "\n\n");
            var lw: usize = 0;
            for (vars) |v| lw = @max(lw, v.len);
            const w = lw + 16 * p;
            const title = try std.fmt.allocPrint(a, "{s}Initial MSTRUCT _COV_ Matrix", .{prefix});
            try out.appendNTimes(a, ' ', (w -| title.len) / 2);
            try out.print(a, "{s}\n \n", .{title});
            try out.appendNTimes(a, ' ', lw);
            for (vars) |v| try padTo(a, out, v, 16, true);
            try out.append(a, '\n');
            for (vars, 0..) |v, r| {
                try out.append(a, '\n');
                try padTo(a, out, v, lw, false);
                for (0..p) |_| try padTo(a, out, ".", 16, true);
                try out.append(a, '\n');
                try out.appendNTimes(a, ' ', lw);
                for (0..p) |c| {
                    // _Add numbering: lower triangle by rows (reference).
                    const hi = @max(r, c);
                    const lo = @min(r, c);
                    try padTo(a, out, try std.fmt.allocPrint(a, "[_Add{d}]", .{hi * (hi + 1) / 2 + lo + 1}), 16, true);
                }
                try out.append(a, '\n');
            }
        }
        if (tables.fit) {
            try page(cx, out, &first, "Maximum Likelihood Estimation");
            try out.appendSlice(a, "         Fit Summary\n\n");
            try out.print(a, "Chi-Square     {s: >14}\n", .{try std.fmt.allocPrint(a, "{d:.4}", .{res.chisq})});
            try out.print(a, "Chi-Square DF  {d: >14}\n", .{res.df});
            const pv = if (res.prob < 0.0001) "<.0001" else try std.fmt.allocPrint(a, "{d:.4}", .{res.prob});
            try out.print(a, "Pr > Chi-Square{s: >14}\n", .{pv});
        }
    }
    try cx.diags.note(0, "Convergence criterion (ABSGCONV=0.00001) satisfied.", .{});
}

/// Modeling Information (reference runs): Group, Label (when labelled),
/// Data Set, --Data Records-- N Read / N Used (raw data), N Obs (or N Obs
/// Data / N Obs Used when a NOBS= value differs), Model (with MODEL
/// statements; otherwise the Type header is `Model` over `Type`), Type,
/// Analysis; columns separated by 4 blanks; the two title lines centered
/// rounding up.
fn modelingInfo(cx: proc.ProcCtx, out: *Out, ps: Parsed, data: []const Data, with_model: bool) !void {
    const a = cx.arena;
    const raw = !data[0].typed;
    var labelled = false;
    var lw: usize = 5;
    for (ps.groups) |g| if (g.label) |l| {
        labelled = true;
        lw = @max(lw, l.len);
    };
    var dw: usize = 8;
    for (data) |d| dw = @max(dw, d.name.len);
    var two_n = false;
    for (data) |d| two_n = two_n or d.nobs != d.data_n;
    if (two_n and !raw) return gap(cx, 0, "N Obs Data / N Obs Used columns for TYPE=COV groups are not verified", .{});
    const model_name = try std.fmt.allocPrint(a, "Model {d}", .{ps.models[0].num});
    const mw = @max(5, model_name.len);
    // Column widths after Data Set.
    var w: usize = 5 + 4 + (if (labelled) lw + 4 else 0) + dw;
    const records_at = w + 4;
    if (raw) w += 20;
    const nobs_at = w;
    w += if (two_n) 20 else 10;
    const model_at = w + 4;
    if (with_model) w += 4 + mw;
    w += 4 + 7 + 4 + 11;
    for ([_][]const u8{ "Modeling Information", "Maximum Likelihood Estimation" }) |title| {
        try out.appendNTimes(a, ' ', (w -| title.len + 1) / 2);
        try out.print(a, "{s}\n", .{title});
    }
    try out.appendSlice(a, " \n");
    // Header line 1.
    var h1: Out = .empty;
    if (raw) {
        try h1.appendNTimes(a, ' ', records_at);
        try h1.appendSlice(a, "--Data Records--");
    }
    if (two_n) {
        try padTo(a, &h1, "", nobs_at - h1.items.len, false);
        try h1.appendSlice(a, "     N Obs     N Obs");
    }
    if (!with_model) {
        try padTo(a, &h1, "", model_at - h1.items.len, false);
        try h1.appendSlice(a, "Model");
    }
    if (h1.items.len > 0) try out.print(a, "{s}\n", .{h1.items});
    try out.appendSlice(a, "Group    ");
    if (labelled) try padTo(a, out, "Label", lw + 4, false);
    try padTo(a, out, "Data Set", dw, false);
    if (raw) try out.appendSlice(a, "    N Read    N Used");
    try out.appendSlice(a, if (two_n) "      Data      Used" else "     N Obs");
    if (with_model) {
        try out.appendSlice(a, "    ");
        try padTo(a, out, "Model", mw, false);
    }
    try out.appendSlice(a, "    Type       Analysis\n\n");
    for (ps.groups, data) |g, d| {
        try out.print(a, "{d: >5}    ", .{g.num});
        if (labelled) try padTo(a, out, g.label.?, lw + 4, false);
        try padTo(a, out, d.name, dw, false);
        if (raw) try out.print(a, "    {d: >6}    {d: >6}", .{ d.read, d.used });
        if (two_n) try out.print(a, "    {d: >6}    {d: >6}", .{ d.data_n, d.nobs }) else try out.print(a, "    {d: >6}", .{d.nobs});
        if (with_model) {
            try out.appendSlice(a, "    ");
            try padTo(a, out, model_name, mw, false);
        }
        try out.appendSlice(a, "    MSTRUCT    Covariances\n");
    }
}

test "STAT-CALIS-003 equal-covariance test matches the SAS reference chi-squares" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // Example 33.21 (SAS/STAT 15.4 p.2055 data): expert N=20, novice N=18;
    // reference Fit Summary 2.4924, df 6, p 0.8693 with CHICORRECT=EQCOVMAT.
    const e = [_]f64{ 5.88, 2.88, 3.12, 2.88, 7.16, 4.44, 3.12, 4.44, 8.14 };
    const n = [_]f64{ 6.42, 1.24, 4.26, 1.24, 8.25, 2.75, 4.26, 2.75, 7.99 };
    const r = (try equalCov(a, &.{ &e, &n }, &.{ 19, 17 }, 3, true)).?;
    try std.testing.expectEqualStrings("2.4924", try std.fmt.allocPrint(a, "{d:.4}", .{r.chisq}));
    try std.testing.expectEqual(@as(usize, 6), r.df);
    try std.testing.expectEqualStrings("0.8693", try std.fmt.allocPrint(a, "{d:.4}", .{r.prob}));
    // Without the correction the uncorrected chi-square is n F, F = the
    // reference final objective 0.076134699 (n = 36).
    const u = (try equalCov(a, &.{ &e, &n }, &.{ 19, 17 }, 3, false)).?;
    try std.testing.expectApproxEqAbs(@as(f64, 36 * 0.076134699), u.chisq, 1e-6);
}

test "STAT-CALIS-003 GROUP statement detection" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var diags = diag.Diagnostics.init(arena.allocator());
    const t1 = try lex.tokenize(arena.allocator(), "proc calis; group 1 / data=a; run;", &diags);
    try std.testing.expect(hasGroup(t1));
    const t2 = try lex.tokenize(arena.allocator(), "proc calis; model 1 / group=1; path y <=== x; run;", &diags);
    try std.testing.expect(!hasGroup(t2));
}

fn lastError(d: *diag.Diagnostics) []const u8 {
    var i = d.list.items.len;
    while (i > 0) {
        i -= 1;
        if (d.list.items[i].severity == .err) return d.list.items[i].message;
    }
    return "";
}

// Error texts are the SAS 9.4 log lines of the 2026-11-29 reference run
// (invented data): each step stops with this ERROR and lists nothing.
test "STAT-CALIS-003 GROUP and MODEL scoping errors match the SAS log" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var d = diag.Diagnostics.init(a);
    var lib = @import("../exec.zig").Library.init(a);
    const cx: proc.ProcCtx = .{ .arena = a, .lib = &lib, .diags = &d };
    const errs = [_][2][]const u8{
        .{ "group 1 / data=g1; group 1 / data=g2; model 1 / groups=1; mstruct var=a b c;", "Group 1. Multiple definitions. Use a distinct number for each group." },
        .{ "group 0 / data=g1; model 1 / groups=1; mstruct var=a b c;", "The parameter value 0 is not within the required range of 1 and 9999." },
        .{ "group 1 / data=g1; group 2 / data=g2; model 1 / groups=1,3; mstruct var=a b c;", "Group 2 is not fitted by any model." },
        .{ "group 1 / data=g1; group 2 / data=g2; model 1 / groups=1; mstruct var=a b c;", "Group 2 is not fitted by any model." },
        .{ "by a; group 1 / data=g1; group 2 / data=g2; model 1 / groups=1,2; mstruct var=a b c;", "PROC CALIS does not support the simultaneous use of the BY statement and the GROUP statement." },
        .{ "group 1 / data=g1; freq a; freq b; group 2 / data=g2; model 1 / groups=1,2; mstruct var=a b c;", "Group 1. You cannot specify the FREQ statement more than once in the group." },
        .{ "group 1 / data=g1; group 2 / data=g2; model 1 / groups=1,2; mstruct var=a b c; model 2 / groups=2; mstruct var=a b c;", "Group 2 is fitted by more than one model." },
    };
    for (errs) |e| {
        const src = try std.fmt.allocPrint(a, "proc calis; {s} run;", .{e[0]});
        try std.testing.expectError(error.ParseError, parse(cx, try lex.tokenize(a, src, &d)));
        try std.testing.expectEqualStrings(e[1], lastError(&d));
    }
    // Reference run `groups=1-2`: a syntax ERROR (rc 1).
    try std.testing.expectError(error.ParseError, parse(cx, try lex.tokenize(a, "proc calis; group 1 / data=g1; group 2 / data=g2; model 1 / groups=1-2; mstruct var=a; run;", &d)));
    // The verified shapes parse: space and comma GROUPS= lists, the
    // implicit model without a MODEL statement.
    const ok = try parse(cx, try lex.tokenize(a, "proc calis; var a b; group 1 / data=g1 nobs=30 label=\"One\"; group 2 / data=g2; var b a; model 1 / groups=1 2; mstruct; fitindex noindextype on(only)=[chisq df probchi] chicorrect=eqcovmat; run;", &d));
    try std.testing.expectEqual(@as(usize, 2), ok.groups.len);
    try std.testing.expectEqual(@as(?f64, 30), ok.groups[0].nobs);
    try std.testing.expectEqualStrings("One", ok.groups[0].label.?);
    try std.testing.expectEqual(@as(usize, 2), ok.groups[1].vars.?.len);
    try std.testing.expect(ok.fitx.eqcov and ok.fitx.only and ok.fitx.noindextype);
    const implicit = try parse(cx, try lex.tokenize(a, "proc calis; group 1 / data=g1; group 2 / data=g2; mstruct var=a b c; run;", &d));
    try std.testing.expectEqual(@as(u32, 0), implicit.models[0].num);
    try std.testing.expectEqual(@as(usize, 2), implicit.models[0].groups.len);
}

test "STAT-CALIS-003 three-group and NOBS= chi-squares match the SAS reference runs" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // Invented raw data of tests/corpus/stat_calis003_groups.sas; moments by
    // hand (divisor N - 1) and the reference Fit Summary values.
    const g1 = [_][3]f64{ .{ 1, 2, 3 }, .{ 2, 4, 1 }, .{ 3, 3, 5 }, .{ 4, 6, 2 }, .{ 5, 5, 6 }, .{ 6, 8, 4 }, .{ 7, 6, 9 }, .{ 8, 9, 7 } };
    const g2 = [_][3]f64{ .{ 2, 1, 4 }, .{ 3, 5, 2 }, .{ 1, 2, 2 }, .{ 5, 4, 6 }, .{ 4, 7, 3 }, .{ 6, 6, 8 }, .{ 8, 5, 5 } };
    const g3 = [_][3]f64{ .{ 3, 3, 1 }, .{ 1, 4, 2 }, .{ 4, 2, 5 }, .{ 6, 7, 3 }, .{ 2, 5, 4 }, .{ 7, 8, 8 }, .{ 5, 3, 6 }, .{ 9, 6, 7 }, .{ 8, 9, 9 } };
    const H = struct {
        fn cov(al: A, rows: []const [3]f64, vars: []const usize) ![]f64 {
            const p = vars.len;
            const m = try al.alloc(f64, p * p);
            const mu = try al.alloc(f64, p);
            const nf: f64 = @floatFromInt(rows.len);
            for (vars, 0..) |v, k| {
                mu[k] = 0;
                for (rows) |r| mu[k] += r[v] / nf;
            }
            for (vars, 0..) |u, i| for (vars, 0..) |v, j| {
                var s: f64 = 0;
                for (rows) |r| s += (r[u] - mu[i]) * (r[v] - mu[j]);
                m[i * p + j] = s / (nf - 1);
            };
            return m;
        }
    };
    const all = [_]usize{ 0, 1, 2 };
    const c1 = try H.cov(a, &g1, &all);
    const c2 = try H.cov(a, &g2, &all);
    const c3 = try H.cov(a, &g3, &all);
    const r3 = (try equalCov(a, &.{ c1, c2, c3 }, &.{ 7, 6, 8 }, 3, true)).?;
    try std.testing.expectEqualStrings("18.4191", try std.fmt.allocPrint(a, "{d:.4}", .{r3.chisq}));
    try std.testing.expectEqual(@as(usize, 12), r3.df);
    try std.testing.expectEqualStrings("0.1035", try std.fmt.allocPrint(a, "{d:.4}", .{r3.prob}));
    const r2 = (try equalCov(a, &.{ c1, c2 }, &.{ 7, 6 }, 3, false)).?;
    try std.testing.expectEqualStrings("19.3717", try std.fmt.allocPrint(a, "{d:.4}", .{r2.chisq}));
    try std.testing.expectEqualStrings("0.0036", try std.fmt.allocPrint(a, "{d:.4}", .{r2.prob}));
    // NOBS=30 on group 1 (n = 29), variables a b.
    const ab = [_]usize{ 0, 1 };
    const n1 = (try equalCov(a, &.{ try H.cov(a, &g1, &ab), try H.cov(a, &g2, &ab) }, &.{ 29, 6 }, 2, false)).?;
    try std.testing.expectEqualStrings("4.6085", try std.fmt.allocPrint(a, "{d:.4}", .{n1.chisq}));
    try std.testing.expectEqual(@as(usize, 3), n1.df);
    try std.testing.expectEqualStrings("0.2028", try std.fmt.allocPrint(a, "{d:.4}", .{n1.prob}));
}
