//! PROC RMSTREG declarations, variable roles, observation selection and the
//! default pseudovalue-regression listing, SAS/STAT 15.4 Chapter 106
//! (physical pp.8735-8737 statement syntax, 8737 BY, 8742 FREQ, 8757 missing
//! values; the estimator itself pp.8749-8754). The restricted mean survival
//! time RMST(tau) is the area under the Kaplan-Meier curve up to tau; the
//! jackknife pseudovalues n*RMST - (n-1)*RMST(-i) are regressed with the
//! independence estimating equations (identity link: V=1; log link: V=mu)
//! and a sandwich variance I0^-1 I1 I0^-1. Everything whose displayed
//! result has not been proven against a SAS reference listing is a D-009 gap
//! (rc 2) raised before any listing text of the step is produced.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const parser = @import("../parser.zig");
const lex = @import("../lexer.zig");
const format = @import("../format.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Value = @import("../value.zig").Value;
const fns = @import("../functions.zig");
const by = @import("by_groups.zig");
const selection = @import("data_selection.zig");
const levels = @import("class_levels.zig");
const A = std.mem.Allocator;
const eq = std.ascii.eqlIgnoreCase;
const Out = std.ArrayList(u8);

pub const Link = enum { log, linear };
/// One MODEL effect: the product of its (continuous) variables, in written
/// order; a repeated variable gives a power (age*age).
pub const Term = struct {
    vars: []const usize,
    name: []const u8,
    /// CLASS factors crossed in the effect (indices into Spec.classes).
    classes: []const usize = &.{},
    /// CLASS factors the effect is nested within (indices into Spec.classes).
    nested: []const usize = &.{},
};
/// p.8739 PARAM= values; the last six are the "Other Parameterizations" of
/// Chapter 20 (PDF pp.418-420), coded per level in `design`.
pub const Param = enum { glm, ref, effect, ordinal, poly, orth_effect, orth_ordinal, orth_poly, orth_ref };
/// Parameterizations whose design values are tabulated per level (decimal
/// Class Level Information, generated parameter names).
fn tabulated(p: Param) bool {
    return @intFromEnum(p) >= @intFromEnum(Param.ordinal);
}
/// One CLASS variable with its resolved options (p.8738-8740).
pub const ClassVar = struct {
    column: usize,
    param: Param = .glm,
    ref: levels.Reference = .last,
    order: levels.Order = .formatted,
    desc: bool = false,
    /// REF= / ORDER= / DESC written for this variable (directly or globally).
    explicit_ref: bool = false,
    explicit_order: bool = false,
};

pub const Spec = struct {
    input: proc.ProcInput,
    data_name: []const u8 = "",
    alpha: f64 = 0.05,
    tau: ?f64 = null,
    noprint: bool = false,
    singular: f64 = 1e-9,
    namelen: usize = 20,
    time: usize = 0,
    censor: ?usize = null,
    censor_values: []const f64 = &.{},
    /// Distinct explanatory variables of the MODEL effects (missing-value rule).
    covariates: []const usize = &.{},
    /// MODEL effects: continuous regressors and their crossings (p.8750).
    terms: []const Term = &.{},
    classes: []const ClassVar = &.{},
    noint: bool = false,
    covb: bool = false,
    corrb: bool = false,
    nofit: bool = false,
    convh: f64 = 1e-4,
    link: Link = .log,
    converge: f64 = 1e-4,
    maxiter: usize = 50,
    frequency: ?usize = null,
    by_cols: []const usize = &.{},
    by_desc: []const bool = &.{},
    notsorted: bool = false,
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
    return cx.diags.fail(error.ParseError, lineOf(t, i), "PROC RMSTREG: invalid statement or token {s}", .{if (i < t.len and t[i].text.len > 0) t[i].text else "<end or operator>"});
}
fn gap(cx: proc.ProcCtx, line: usize, comptime text: []const u8, args: anytype) diag.Error {
    return proc.failGap(cx.diags, line, "PROC RMSTREG: " ++ text, args);
}
fn oneOf(name: []const u8, list: []const []const u8) bool {
    for (list) |v| if (eq(name, v)) return true;
    return false;
}
/// SAS 9.4 reference log for an out-of-range ALPHA=, SINGULAR= or NAMELEN=.
fn rangeError(cx: proc.ProcCtx, line: usize, x: f64, lo: f64, hi: f64) diag.Error {
    return cx.diags.fail(error.ParseError, line, "The parameter value {s} is not within the required range of {d} and {d}.", .{ try format.bestNum(cx.arena, x), lo, hi });
}
/// ALPHA= (PROC or MODEL): SAS 9.4 accepts the closed range [0, 1]; ALPHA=0
/// gives "100% Confidence" limits with z = probit(1 - 1e-15) (reference
/// listing, 4 decimals); ALPHA=1 gives "0% Confidence Limits" equal to the
/// estimate; ALPHA=1e-12 follows z = probit(1 - alpha/2) (7.13). Positive
/// values below 2e-15 are clamped like 0 (ALPHA=1e-16 reference).
fn alphaValue(cx: proc.ProcCtx, t: []const lex.Token, i: *usize) diag.Error!f64 {
    const x = try number(cx, t, i);
    const line = t[i.* - 1].line;
    if (!(x >= 0 and x <= 1)) return rangeError(cx, line, x, 0, 1);
    return x;
}
/// A signed numeric literal at `i.*`; advances past it.
fn number(cx: proc.ProcCtx, t: []const lex.Token, i: *usize) diag.Error!f64 {
    var sign: f64 = 1;
    if (at(t, i.*, .minus)) {
        sign = -1;
        i.* += 1;
    }
    if (!at(t, i.*, .number)) return invalid(cx, t, i.*);
    const x = std.fmt.parseFloat(f64, t[i.*].text) catch return invalid(cx, t, i.*);
    i.* += 1;
    return sign * x;
}
fn column(cx: proc.ProcCtx, ds: *const Dataset, t: []const lex.Token, i: usize) diag.Error!usize {
    if (!at(t, i, .name)) return invalid(cx, t, i);
    return ds.indexOf(t[i].text) orelse cx.diags.fail(error.ParseError, t[i].line, "Variable {s} not found.", .{t[i].text});
}
fn numericColumn(cx: proc.ProcCtx, ds: *const Dataset, t: []const lex.Token, i: usize, role: []const u8) diag.Error!usize {
    const c = try column(cx, ds, t, i);
    if (ds.columns.items[c].type != .num) return cx.diags.fail(error.ParseError, t[i].line, "PROC RMSTREG: {s} variable {s} must be numeric", .{ role, t[i].text });
    return c;
}

/// Statements owned by later RMSTREG tickets.
const later_statements = [_][]const u8{ "estimate", "lsmeans", "lsmestimate", "slice", "store", "test", "effectplot", "output" };

pub fn parse(cx: proc.ProcCtx, t: []const lex.Token) diag.Error!Spec {
    var s: Spec = .{ .input = undefined };
    var name: ?[]const u8 = null;
    var qualified: ?usize = null;
    var i: usize = 2;
    while (i < t.len and !at(t, i, .semicolon) and !at(t, i, .eof)) {
        if (!at(t, i, .name)) return invalid(cx, t, i);
        const word = t[i].text;
        const valued = at(t, i + 1, .eq);
        if (eq(word, "data") and valued) {
            i += 2;
            const first = i;
            if (!at(t, i, .name)) return invalid(cx, t, i);
            name = t[i].text;
            qualified = null;
            i += 1;
            if (at(t, i, .dot)) {
                if (!at(t, i + 1, .name)) return invalid(cx, t, i + 1);
                name = try std.fmt.allocPrint(cx.arena, "{s}.{s}", .{ name.?, t[i + 1].text });
                i += 2;
                qualified = first;
            }
            if (at(t, i, .lparen)) i = proc.skipParen(t, i);
        } else if (eq(word, "noprint")) {
            s.noprint = true;
            i += 1;
        } else if (eq(word, "alpha") and valued) {
            i += 2;
            s.alpha = try alphaValue(cx, t, &i);
        } else if (eq(word, "tau") and valued) {
            i += 2;
            const x = try number(cx, t, &i);
            // SAS 9.4 reference logs for TAU=-1 and TAU=0.
            if (x < 0) return cx.diags.fail(error.ParseError, t[i - 1].line, "The parameter value {s} is less than the minimum allowed value of 0.", .{try format.bestNum(cx.arena, x)});
            if (!(x > 0)) return cx.diags.fail(error.ParseError, t[i - 1].line, "The TAU= value must be positive.", .{});
            s.tau = x;
        } else if ((eq(word, "singular") or eq(word, "epsilon")) and valued) {
            i += 2;
            const x = try number(cx, t, &i);
            if (!(x >= 0 and x <= 1)) return rangeError(cx, t[i - 1].line, x, 0, 1);
            // SAS 9.4 reference: SINGULAR=0 fits normally; SINGULAR=1 makes
            // the design singular (a gap of the fitting stage below).
            s.singular = x;
        } else if (eq(word, "namelen") and valued) {
            i += 2;
            const x = try number(cx, t, &i);
            if (!(x >= 20 and x <= 200)) return rangeError(cx, t[i - 1].line, x, 20, 200);
            // SAS 9.4 reference log: ERROR 22-322.
            if (x != @trunc(x)) return cx.diags.fail(error.ParseError, t[i - 1].line, "Expecting an integer constant.", .{});
            s.namelen = @intFromFloat(x);
        } else if (eq(word, "ithistory")) {
            return gap(cx, t[i].line, "ITHISTORY (iteration history and last gradient) is not implemented", .{});
        } else if (eq(word, "outpv")) {
            return gap(cx, t[i].line, "OUTPV= output data set is not implemented", .{});
        } else if (eq(word, "plots") or eq(word, "plot")) {
            return gap(cx, t[i].line, "option {s} is not implemented", .{word});
        } else return invalid(cx, t, i);
    }
    if (!at(t, i, .semicolon)) return invalid(cx, t, i);
    const raw = (if (name) |n| cx.lib.find(n) else proc.lastDataset(cx.lib)) orelse return cx.diags.fail(error.ParseError, 0, "PROC RMSTREG: input dataset not found", .{});
    var folded: std.ArrayList(lex.Token) = .empty;
    if (qualified) |q| {
        try folded.appendSlice(cx.arena, t[0..q]);
        try folded.append(cx.arena, .{ .tag = .name, .text = name.?, .line = t[q].line });
        try folded.appendSlice(cx.arena, t[q + 3 ..]);
    }
    s.input = try proc.procInputObs(cx.arena, raw, if (qualified != null) folded.items else t, cx.diags);
    const upper = try std.ascii.allocUpperString(cx.arena, name orelse raw.name);
    // ponytail: a one-level name is reported under WORK (no USER libref lookup).
    s.data_name = if (std.mem.indexOfScalar(u8, upper, '.') == null) try std.fmt.allocPrint(cx.arena, "WORK.{s}", .{upper}) else upper;
    const ds = s.input.ds;
    var bys: by.Statements = .{};
    var model_seen = false;
    var class_list: ClassList = .{};
    i += 1;
    while (i < t.len and !at(t, i, .eof)) {
        if (at(t, i, .semicolon)) {
            i += 1;
            continue;
        }
        var end = i;
        while (end < t.len and !at(t, end, .semicolon) and !at(t, end, .eof)) end += 1;
        if (!at(t, end, .semicolon)) return invalid(cx, t, i);
        if (kw(t, i, "model")) {
            // The SAS 9.4 reference (two MODEL statements, no log message)
            // fits the first one.
            if (!model_seen) try model(cx, ds, t, i + 1, end, &s, class_list);
            model_seen = true;
        } else if (kw(t, i, "class")) {
            // p.8737: the CLASS statement must precede the MODEL statement.
            if (model_seen) return gap(cx, t[i].line, "a CLASS statement after the MODEL statement is not verified", .{});
            try classStatement(cx, ds, t, i + 1, end, &class_list);
        } else if (kw(t, i, "freq") or kw(t, i, "frequency")) {
            if (end != i + 2) return invalid(cx, t, i + 2);
            // SAS 9.4 reference: of two FREQ statements the first is used,
            // without a log message.
            const c = try column(cx, ds, t, i + 1);
            if (ds.columns.items[c].type != .num) return cx.diags.fail(error.ParseError, t[i + 1].line, "Variable {s} in list does not match type prescribed for this list.", .{t[i + 1].text});
            if (s.frequency == null) s.frequency = c;
        } else if (kw(t, i, "by")) {
            // Only the last BY statement is used (p.8737).
            bys = .{};
            var j = i;
            try bys.read(cx.arena, t, &j);
        } else if (kw(t, i, "weight")) {
            return invalid(cx, t, i);
        } else if (at(t, i, .name) and oneOf(t[i].text, &later_statements)) {
            return gap(cx, t[i].line, "{s} statement is not implemented", .{t[i].text});
        } else if (at(t, i, .name) and parser.isMidStepSkippable(t[i].text)) {
            try parser.noteUnexecuted(cx.diags, t[i..end]);
        } else if (!kw(t, i, "where")) return invalid(cx, t, i);
        i = end + 1;
    }
    if (!model_seen) return cx.diags.fail(error.ParseError, 0, "PROC RMSTREG: MODEL statement required", .{});
    for (s.classes) |c| {
        var used = false;
        for (s.terms) |term| for (term.classes) |k| {
            if (s.classes[k].column == c.column) used = true;
        };
        for (s.terms) |term| for (term.nested) |k| {
            if (s.classes[k].column == c.column) used = true;
        };
        if (!used) return gap(cx, 0, "a CLASS variable that no MODEL effect uses is not verified", .{});
    }
    const pb = try bys.resolve(cx.arena, ds, cx.diags);
    const cols = try cx.arena.alloc(usize, pb.names.len);
    for (pb.names, 0..) |n, k| cols[k] = ds.indexOf(n).?;
    s.by_cols = cols;
    s.by_desc = pb.desc;
    s.notsorted = pb.notsorted;
    return s;
}

const ClassOpts = struct { param: ?Param = null, ref: ?levels.Reference = null, order: ?levels.Order = null, desc: bool = false };
const ClassList = struct {
    vars: std.ArrayList(usize) = .empty,
    own: std.ArrayList(ClassOpts) = .empty,
    global: ClassOpts = .{},
};

fn classOption(cx: proc.ProcCtx, t: []const lex.Token, i: *usize, o: *ClassOpts, global: bool) diag.Error!void {
    const word = t[i.*].text;
    const valued = at(t, i.* + 1, .eq);
    if (eq(word, "desc") or eq(word, "descending")) {
        o.desc = true;
        i.* += 1;
    } else if (eq(word, "param") and valued) {
        if (!at(t, i.* + 2, .name)) return invalid(cx, t, i.* + 2);
        const v = t[i.* + 2].text;
        o.param = if (eq(v, "glm")) .glm else if (eq(v, "ref") or eq(v, "reference")) .ref else if (eq(v, "effect")) .effect else if (eq(v, "ordinal") or eq(v, "thermometer")) .ordinal else if (eq(v, "polynomial") or eq(v, "poly")) .poly else if (eq(v, "ortheffect")) .orth_effect else if (eq(v, "orthordinal") or eq(v, "orthotherm")) .orth_ordinal else if (eq(v, "orthpoly")) .orth_poly else if (eq(v, "orthref")) .orth_ref else
            return invalid(cx, t, i.* + 2);
        // p.8739: GLM "can be used only in a global option".
        if (o.param.? == .glm and !global) return invalid(cx, t, i.* + 2);
        i.* += 3;
    } else if (eq(word, "ref") and valued) {
        if (at(t, i.* + 2, .string)) {
            // p.8739: a level only for an individual variable REF= option.
            if (global) return invalid(cx, t, i.* + 2);
            o.ref = .{ .label = t[i.* + 2].text };
        } else if (kw(t, i.* + 2, "first")) o.ref = .first else if (kw(t, i.* + 2, "last")) o.ref = .last else return invalid(cx, t, i.* + 2);
        i.* += 3;
    } else if (eq(word, "order") and valued) {
        if (!at(t, i.* + 2, .name)) return invalid(cx, t, i.* + 2);
        const v = t[i.* + 2].text;
        o.order = if (eq(v, "data")) .data else if (eq(v, "formatted")) .formatted else if (eq(v, "freq")) .freq else if (eq(v, "internal")) .internal else return invalid(cx, t, i.* + 2);
        i.* += 3;
    } else if (oneOf(word, &.{ "missing", "truncate", "cprefix", "lprefix" })) {
        return gap(cx, t[i.*].line, "CLASS option {s} is not implemented", .{word});
    } else return invalid(cx, t, i.*);
}

/// `CLASS variable <(options)> ... </ global-options>` (pp.8737-8740). The
/// global options of every CLASS statement apply to all of them; individual
/// options override them.
fn classStatement(cx: proc.ProcCtx, ds: *const Dataset, t: []const lex.Token, start: usize, end: usize, list: *ClassList) diag.Error!void {
    const a = cx.arena;
    var i = start;
    while (i < end and !at(t, i, .slash)) {
        const c = try column(cx, ds, t, i);
        if (at(t, i + 1, .minus) or at(t, i + 1, .dollar)) return gap(cx, t[i].line, "CLASS variable lists are not implemented", .{});
        i += 1;
        var o: ClassOpts = .{};
        if (at(t, i, .lparen)) {
            i += 1;
            while (i < end and !at(t, i, .rparen)) {
                if (!at(t, i, .name)) return invalid(cx, t, i);
                try classOption(cx, t, &i, &o, false);
            }
            if (!at(t, i, .rparen)) return invalid(cx, t, i);
            i += 1;
        }
        if (std.mem.indexOfScalar(usize, list.vars.items, c)) |k| {
            _ = k;
            return gap(cx, t[i - 1].line, "a repeated CLASS variable is not verified", .{});
        }
        try list.vars.append(a, c);
        try list.own.append(a, o);
    }
    if (at(t, i, .slash)) {
        i += 1;
        while (i < end) {
            if (!at(t, i, .name)) return invalid(cx, t, i);
            try classOption(cx, t, &i, &list.global, true);
        }
    }
}

/// Resolution of the CLASS options (p.8739-8740): without any individual
/// PARAM= the default is GLM; with one, unspecified variables use the
/// global full-rank PARAM= or EFFECT, and a global GLM forces GLM for all.
fn resolveClasses(a: A, list: ClassList) ![]ClassVar {
    var individual = false;
    for (list.own.items) |o| if (o.param != null) {
        individual = true;
    };
    const out = try a.alloc(ClassVar, list.vars.items.len);
    for (list.vars.items, list.own.items, 0..) |c, o, k| {
        const g = list.global;
        const param: Param = if (g.param != null and g.param.? == .glm) .glm else if (o.param) |pp| pp else if (g.param) |pp| pp else if (individual) .effect else .glm;
        out[k] = .{ .column = c, .param = param, .ref = o.ref orelse g.ref orelse .last, .order = o.order orelse g.order orelse .formatted, .desc = o.desc or g.desc, .explicit_ref = o.ref != null or g.ref != null, .explicit_order = o.order != null or g.order != null or o.desc or g.desc };
    }
    return out;
}

/// `MODEL time <*censor(list)> = <effects> </ options>` (p.8733).
fn model(cx: proc.ProcCtx, ds: *const Dataset, t: []const lex.Token, start: usize, end: usize, s: *Spec, class_list: ClassList) diag.Error!void {
    s.classes = try resolveClasses(cx.arena, class_list);
    var i = start;
    if (at(t, i, .lparen)) return gap(cx, t[i].line, "counting-process or interval MODEL responses are not implemented", .{});
    s.time = try numericColumn(cx, ds, t, i, "time");
    i += 1;
    if (at(t, i, .star)) {
        s.censor = try numericColumn(cx, ds, t, i + 1, "censoring");
        i += 2;
        if (!at(t, i, .lparen)) return invalid(cx, t, i);
        i += 1;
        var values: std.ArrayList(f64) = .empty;
        while (i < end and !at(t, i, .rparen)) {
            if (at(t, i, .comma)) {
                i += 1;
                continue;
            }
            if (kw(t, i, "to") or kw(t, i, "by")) return gap(cx, t[i].line, "censoring value ranges are not implemented", .{});
            try values.append(cx.arena, try number(cx, t, &i));
        }
        if (!at(t, i, .rparen) or values.items.len == 0) return invalid(cx, t, i);
        s.censor_values = values.items;
        i += 1;
    }
    if (!at(t, i, .eq)) return invalid(cx, t, i);
    i += 1;
    const effects_end = blk: {
        var j = i;
        while (j < end and !at(t, j, .slash)) j += 1;
        break :blk j;
    };
    try effectList(cx, ds, t, i, effects_end, s);
    i = effects_end;
    if (at(t, i, .slash)) i += 1;
    while (i < end) {
        if (!at(t, i, .name)) return invalid(cx, t, i);
        const word = t[i].text;
        const valued = at(t, i + 1, .eq);
        if (eq(word, "noint")) {
            s.noint = true;
            i += 1;
        } else if (eq(word, "link") and valued) {
            if (!at(t, i + 2, .name)) return invalid(cx, t, i + 2);
            const v = t[i + 2].text;
            if (eq(v, "log")) s.link = .log else if (oneOf(v, &.{ "identity", "id", "linear" })) s.link = .linear else return invalid(cx, t, i + 2);
            i += 3;
        } else if (eq(word, "method") and valued) {
            if (!at(t, i + 2, .name)) return invalid(cx, t, i + 2);
            const v = t[i + 2].text;
            if (eq(v, "ipcw")) return gap(cx, t[i].line, "METHOD=IPCW is not implemented", .{});
            if (!eq(v, "pv")) return invalid(cx, t, i + 2);
            if (at(t, i + 3, .lparen)) return gap(cx, t[i].line, "METHOD= suboptions are not implemented", .{});
            i += 3;
        } else if (eq(word, "alpha") and valued) {
            i += 2;
            s.alpha = try alphaValue(cx, t, &i);
        } else if (eq(word, "converge") and valued) {
            i += 2;
            const x = try number(cx, t, &i);
            if (!(x > 0)) return cx.diags.fail(error.ParseError, t[i - 1].line, "PROC RMSTREG: CONVERGE= must be positive", .{});
            s.converge = x;
        } else if ((eq(word, "maxiter") or eq(word, "maxit")) and valued) {
            i += 2;
            const x = try number(cx, t, &i);
            if (!(x >= 0 and x == @trunc(x) and x < 1e6)) return cx.diags.fail(error.ParseError, t[i - 1].line, "PROC RMSTREG: MAXITER= must be a nonnegative integer", .{});
            s.maxiter = @intFromFloat(x);
        } else if (eq(word, "covb")) {
            s.covb = true;
            i += 1;
        } else if (eq(word, "corrb")) {
            s.corrb = true;
            i += 1;
        } else if (eq(word, "nofit")) {
            s.nofit = true;
            i += 1;
        } else if (eq(word, "convh") and valued) {
            i += 2;
            const x = try number(cx, t, &i);
            // p.8734: "The value of number must be between 0 and 1."
            if (!(x >= 0 and x <= 1)) return rangeError(cx, t[i - 1].line, x, 0, 1);
            s.convh = x;
        } else return invalid(cx, t, i);
    }
}

fn termLess(_: void, x: usize, y: usize) bool {
    return x < y;
}
fn sameVars(a: A, x: []const usize, y: []const usize) !bool {
    if (x.len != y.len) return false;
    const p = try a.dupe(usize, x);
    const q = try a.dupe(usize, y);
    std.mem.sort(usize, p, {}, termLess);
    std.mem.sort(usize, q, {}, termLess);
    return std.mem.eql(usize, p, q);
}

/// MODEL effects (Specification of Effects, p.8750): regressors X1, crossed
/// continuous variables X1*X2 (polynomial effects), and the bar operator
/// A|B|C with an optional @n bound. Bar expansion follows GLM: each new
/// operand is appended, then crossed with every effect generated before it
/// (A B A*B C A*C B*C A*B*C), and effects with more than n variables are
/// dropped. CLASS variables, nesting and variable lists are loud gaps.
fn classIndex(s: *const Spec, c: usize) ?usize {
    for (s.classes, 0..) |cv, k| if (cv.column == c) return k;
    return null;
}
const Operand = struct { vars: []const usize, classes: []const usize, nested: []const usize };

fn effectList(cx: proc.ProcCtx, ds: *const Dataset, t: []const lex.Token, start: usize, end: usize, s: *Spec) diag.Error!void {
    const a = cx.arena;
    var terms: std.ArrayList(Operand) = .empty;
    var i = start;
    while (i < end) {
        var operands: std.ArrayList(Operand) = .empty;
        while (true) {
            var vars: std.ArrayList(usize) = .empty;
            var cls: std.ArrayList(usize) = .empty;
            var nested: std.ArrayList(usize) = .empty;
            while (true) {
                if (!at(t, i, .name)) return gap(cx, lineOf(t, i), "MODEL effect syntax {s} is not implemented", .{if (i < t.len) t[i].text else ""});
                if (at(t, i + 1, .minus) or at(t, i + 1, .dollar)) return gap(cx, t[i].line, "MODEL variable lists are not implemented", .{});
                const c = try column(cx, ds, t, i);
                if (classIndex(s, c)) |k| {
                    if (std.mem.indexOfScalar(usize, cls.items, k) != null) return gap(cx, t[i].line, "a CLASS variable crossed with itself is not verified", .{});
                    try cls.append(a, k);
                } else {
                    if (ds.columns.items[c].type != .num) return cx.diags.fail(error.ParseError, t[i].line, "PROC RMSTREG: character variable {s} must be declared in the CLASS statement", .{t[i].text});
                    try vars.append(a, c);
                }
                i += 1;
                if (i < end and at(t, i, .star)) {
                    i += 1;
                    continue;
                }
                break;
            }
            if (i < end and at(t, i, .lparen)) {
                i += 1;
                while (i < end and !at(t, i, .rparen)) {
                    const c = try column(cx, ds, t, i);
                    const k = classIndex(s, c) orelse return cx.diags.fail(error.ParseError, t[i].line, "PROC RMSTREG: nesting variable {s} must be a CLASS variable", .{t[i].text});
                    if (std.mem.indexOfScalar(usize, cls.items, k) != null or std.mem.indexOfScalar(usize, nested.items, k) != null) return invalid(cx, t, i);
                    try nested.append(a, k);
                    i += 1;
                }
                if (!at(t, i, .rparen) or nested.items.len == 0) return invalid(cx, t, i);
                i += 1;
            }
            try operands.append(a, .{ .vars = vars.items, .classes = cls.items, .nested = nested.items });
            if (i < end and at(t, i, .pipe)) {
                i += 1;
                continue;
            }
            break;
        }
        var bound: ?usize = null;
        if (i < end and at(t, i, .at)) {
            if (operands.items.len < 2) return invalid(cx, t, i);
            i += 1;
            const x = try number(cx, t, &i);
            if (!(x >= 1 and x == @trunc(x) and x < 1e6)) return invalid(cx, t, i - 1);
            bound = @intFromFloat(x);
        }
        if (operands.items.len == 1) {
            try terms.append(a, operands.items[0]);
        } else {
            var generated: std.ArrayList(Operand) = .empty;
            for (operands.items) |op| {
                if (op.nested.len > 0) return gap(cx, lineOf(t, start), "the bar operator with nested effects is not verified", .{});
                const before = generated.items.len;
                try generated.append(a, op);
                for (generated.items[0..before]) |old| {
                    for (op.vars) |v| if (std.mem.indexOfScalar(usize, old.vars, v) != null)
                        return gap(cx, lineOf(t, start), "a bar expansion that crosses a variable with itself is not verified", .{});
                    for (op.classes) |v| if (std.mem.indexOfScalar(usize, old.classes, v) != null)
                        return gap(cx, lineOf(t, start), "a bar expansion that crosses a variable with itself is not verified", .{});
                    try generated.append(a, .{ .vars = try std.mem.concat(a, usize, &.{ old.vars, op.vars }), .classes = try std.mem.concat(a, usize, &.{ old.classes, op.classes }), .nested = &.{} });
                }
            }
            for (generated.items) |g| if (bound == null or g.vars.len + g.classes.len <= bound.?) try terms.append(a, g);
        }
    }
    var out: std.ArrayList(Term) = .empty;
    var covs: std.ArrayList(usize) = .empty;
    for (terms.items) |op| {
        if (op.vars.len > 0 and op.classes.len > 0) return gap(cx, lineOf(t, start), "effects crossing continuous and CLASS variables are not verified", .{});
        if (op.nested.len > 0 and op.classes.len > 0) return gap(cx, lineOf(t, start), "nested CLASS-by-CLASS effects are not verified", .{});
        for (1..@max(op.classes.len, 1)) |j| if (op.classes[j] < op.classes[j - 1])
            return gap(cx, lineOf(t, start), "a crossed effect written out of CLASS statement order is not verified", .{});
        for (1..@max(op.nested.len, 1)) |j| if (op.nested[j] < op.nested[j - 1])
            return gap(cx, lineOf(t, start), "a nesting list out of CLASS statement order is not verified", .{});
        for (out.items) |old| if (try sameVars(a, old.vars, op.vars) and std.mem.eql(usize, old.classes, op.classes) and std.mem.eql(usize, old.nested, op.nested))
            return gap(cx, lineOf(t, start), "repeated MODEL effect policy is not verified", .{});
        var name: std.ArrayList(u8) = .empty;
        for (op.vars) |v| {
            if (name.items.len > 0) try name.append(a, '*');
            try name.appendSlice(a, ds.columns.items[v].name);
            if (std.mem.indexOfScalar(usize, covs.items, v) == null) try covs.append(a, v);
        }
        for (op.classes) |k| {
            if (name.items.len > 0) try name.append(a, '*');
            try name.appendSlice(a, ds.columns.items[s.classes[k].column].name);
        }
        if (op.nested.len > 0) {
            try name.append(a, '(');
            for (op.nested, 0..) |k, j| {
                if (j > 0) try name.append(a, ' ');
                try name.appendSlice(a, ds.columns.items[s.classes[k].column].name);
            }
            try name.append(a, ')');
        }
        try out.append(a, .{ .vars = op.vars, .classes = op.classes, .nested = op.nested, .name = name.items });
    }
    s.terms = out.items;
    s.covariates = covs.items;
}

/// One used observation: FREQ count (truncated) and the design row.
pub const Unit = struct { time: f64, event: bool, freq: f64, x: []const f64, row: []const Value = &.{} };

pub const Selected = struct {
    units: []Unit,
    read: usize,
    freq_read: f64,
};

/// Observation selection, p.8757 and FREQ p.8742: a missing explanatory
/// value, a missing or negative time, a missing censoring value and a missing
/// or (after truncation) below-one frequency each drop the observation. The
/// SAS 9.4 reference counts FREQ totals read over the observations whose
/// frequency and explanatory variables are valid (a missing response still
/// counts as read).
pub fn select(a: A, s: Spec, rows: []const []const Value) !Selected {
    const p = s.terms.len + @intFromBool(!s.noint);
    var units: std.ArrayList(Unit) = .empty;
    var freq_read: f64 = 0;
    row_loop: for (rows) |row| {
        var f: f64 = 1;
        if (s.frequency) |c| {
            if (selection.missing(row[c])) continue;
            f = @trunc(row[c].num);
            if (!(f >= 1)) continue;
        }
        for (s.covariates) |c| if (selection.missing(row[c])) continue :row_loop;
        // p.8757: a missing CLASS value drops the observation (SAS 9.4
        // reference: 16 read, 15 used for one blank CLASS value).
        for (s.classes) |cv| if (selection.missing(row[cv.column])) continue :row_loop;
        freq_read += f;
        if (selection.missing(row[s.time]) or row[s.time].num < 0) continue;
        var event = true;
        if (s.censor) |c| {
            if (selection.missing(row[c])) continue;
            event = std.mem.indexOfScalar(f64, s.censor_values, row[c].num) == null;
        }
        const x = try a.alloc(f64, p);
        var k: usize = 0;
        if (!s.noint) {
            x[0] = 1;
            k = 1;
        }
        for (s.terms) |term| {
            var v: f64 = 1;
            for (term.vars) |c| v *= row[c].num;
            x[k] = v;
            k += 1;
        }
        try units.append(a, .{ .time = row[s.time].num, .event = event, .freq = f, .x = x, .row = row });
    }
    return .{ .units = units.items, .read = rows.len, .freq_read = freq_read };
}

fn unitLess(_: void, x: Unit, y: Unit) bool {
    return x.time < y.time;
}

/// Kaplan-Meier RMST(tau) (p.8749) over `sorted` (ascending time) with one
/// unit of observation `drop` removed: sum of S(t_{i-1})(t_i - t_{i-1}) over
/// the event times below tau plus S(t_N)(tau - t_N).
pub fn rmst(sorted: []const Unit, tau: f64, drop: ?usize) f64 {
    var at_risk: f64 = 0;
    for (sorted) |u| at_risk += u.freq;
    if (drop != null) at_risk -= 1;
    var s: f64 = 1;
    var previous: f64 = 0;
    var area: f64 = 0;
    var i: usize = 0;
    while (i < sorted.len) {
        const time = sorted[i].time;
        var d: f64 = 0;
        var c: f64 = 0;
        var j = i;
        while (j < sorted.len and sorted[j].time == time) : (j += 1) {
            const f = sorted[j].freq - @as(f64, if (drop != null and drop.? == j) 1 else 0);
            if (sorted[j].event) d += f else c += f;
        }
        if (time >= tau) break;
        if (d > 0) {
            area += s * (time - previous);
            s *= 1 - d / at_risk;
            previous = time;
        }
        at_risk -= d + c;
        i = j;
    }
    return area + s * (tau - previous);
}

/// Jackknife pseudovalues n*RMST - (n-1)*RMST(-i), one per used observation
/// (every unit of an observation shares it), in `sorted` order.
pub fn pseudovalues(a: A, sorted: []const Unit, tau: f64) ![]f64 {
    var n: f64 = 0;
    for (sorted) |u| n += u.freq;
    const full = rmst(sorted, tau, null);
    const pv = try a.alloc(f64, sorted.len);
    for (pv, 0..) |*v, k| v.* = n * full - (n - 1) * rmst(sorted, tau, k);
    return pv;
}

pub const Fit = struct {
    beta: []f64,
    cov: []f64,
    converged: bool,
    iterations: usize,
    /// Relative Hessian criterion g' H^-1 g at the final estimate (CONVH=).
    tc: f64 = 0,
};
pub const FitError = error{ OutOfMemory, Singular, Nonpositive };

/// Solves `m` (p x p, row major) x = b in place by Gauss-Jordan elimination
/// with partial pivoting; a pivot below `tol` times its original diagonal is
/// a singularity. Returns the inverse in `inv`.
fn invert(a: A, m: []const f64, p: usize, tol: f64) FitError![]f64 {
    const w = try a.dupe(f64, m);
    const inv = try a.alloc(f64, p * p);
    @memset(inv, 0);
    for (0..p) |k| inv[k * p + k] = 1;
    for (0..p) |c| {
        var best = c;
        for (c + 1..p) |r| if (@abs(w[r * p + c]) > @abs(w[best * p + c])) {
            best = r;
        };
        if (!(@abs(w[best * p + c]) > tol * @abs(m[c * p + c])) or w[best * p + c] == 0) return error.Singular;
        if (best != c) for (0..p) |j| {
            std.mem.swap(f64, &w[c * p + j], &w[best * p + j]);
            std.mem.swap(f64, &inv[c * p + j], &inv[best * p + j]);
        };
        const piv = w[c * p + c];
        for (0..p) |j| {
            w[c * p + j] /= piv;
            inv[c * p + j] /= piv;
        }
        for (0..p) |r| if (r != c) {
            const f = w[r * p + c];
            if (f != 0) for (0..p) |j| {
                w[r * p + j] -= f * w[c * p + j];
                inv[r * p + j] -= f * inv[c * p + j];
            };
        };
    }
    return inv;
}

/// Independence estimating equations on pseudovalues `y`, FREQ-weighted,
/// solved by Fisher scoring (exact in one step for the identity link), with
/// the sandwich covariance I0^-1 I1 I0^-1 (pp.8753-8754).
pub fn fit(a: A, units: []const Unit, y: []const f64, p: usize, intercept: bool, link: Link, converge: f64, maxiter: usize, tol: f64) FitError!Fit {
    const beta = try a.alloc(f64, p);
    @memset(beta, 0);
    const h = try a.alloc(f64, p * p);
    const g = try a.alloc(f64, p);
    var converged = link == .linear;
    var iterations: usize = 0;
    if (link == .log) {
        var total: f64 = 0;
        var n: f64 = 0;
        for (units, y) |u, v| {
            total += u.freq * v;
            n += u.freq;
        }
        if (!(total > 0)) return error.Nonpositive;
        // ponytail: the start is the intercept-only solution when there is an
        // intercept column; any start reaches the same root of the equations.
        if (intercept) beta[0] = @log(total / n);
    }
    while (true) {
        @memset(h, 0);
        @memset(g, 0);
        for (units, y) |u, v| {
            var eta: f64 = 0;
            for (u.x, beta) |xj, bj| eta += xj * bj;
            const mu = if (link == .log) @exp(eta) else eta;
            const w = if (link == .log) mu else 1;
            for (0..p) |j| {
                g[j] += u.freq * u.x[j] * (v - mu);
                for (0..p) |k| h[j * p + k] += u.freq * w * u.x[j] * u.x[k];
            }
        }
        const inv = try invert(a, h, p, tol);
        if (link == .linear and iterations == 1) break;
        if (link == .log and (converged or iterations >= maxiter)) break;
        var change: f64 = 0;
        for (0..p) |j| {
            var step: f64 = 0;
            for (0..p) |k| step += inv[j * p + k] * g[k];
            const old = beta[j];
            beta[j] += step;
            const diff = if (@abs(old) > 0.08) @abs(step / old) else @abs(step);
            change = @max(change, diff);
        }
        iterations += 1;
        if (link == .log and change < converge) converged = true;
    }
    // Sandwich at the final estimate.
    @memset(h, 0);
    const meat = try a.alloc(f64, p * p);
    @memset(meat, 0);
    @memset(g, 0);
    for (units, y) |u, v| {
        var eta: f64 = 0;
        for (u.x, beta) |xj, bj| eta += xj * bj;
        const mu = if (link == .log) @exp(eta) else eta;
        const w = if (link == .log) mu else 1;
        for (0..p) |j| g[j] += u.freq * u.x[j] * (v - mu);
        for (0..p) |j| for (0..p) |k| {
            h[j * p + k] += u.freq * w * u.x[j] * u.x[k];
            meat[j * p + k] += u.freq * (u.x[j] * (v - mu)) * (u.x[k] * (v - mu));
        };
    }
    const inv = try invert(a, h, p, tol);
    const cov = try a.alloc(f64, p * p);
    for (0..p) |r| for (0..p) |c| {
        var sum: f64 = 0;
        for (0..p) |j| for (0..p) |k| {
            sum += inv[r * p + j] * meat[j * p + k] * inv[k * p + c];
        };
        cov[r * p + c] = sum;
    };
    var tc: f64 = 0;
    for (0..p) |j| for (0..p) |k| {
        tc += g[j] * inv[j * p + k] * g[k];
    };
    return .{ .beta = beta, .cov = cov, .converged = converged, .iterations = iterations, .tc = @abs(tc) };
}

/// Upper-tail chi-square probability.
pub fn chiProbability(x: f64, df: f64) f64 {
    return 1 - fns.gammaP(df / 2, x / 2);
}
/// z with P(|Z| <= z) = 1 - alpha, from P(|Z| <= z) = P(1/2, z^2/2).
pub fn zCritical(alpha: f64) f64 {
    // SAS 9.4 references: ALPHA=0 and ALPHA=1e-16 both give 7.941.
    if (alpha < 1e-11) return upperNormalQuantile(@max(alpha / 2, 1e-15));
    var lo: f64 = 0;
    var hi: f64 = 40;
    for (0..200) |_| {
        const mid = (lo + hi) / 2;
        if (fns.gammaP(0.5, mid * mid / 2) < 1 - alpha) lo = mid else hi = mid;
    }
    return (lo + hi) / 2;
}

fn fixed(a: A, x: f64, decimals: usize) ![]const u8 {
    // A decimal tie computed a few ulps low rounds away from zero like SAS
    // (SAS 9.4 reference: a GLM cell-mean intercept of 67/32 prints 2.0938).
    const scale = std.math.pow(f64, 10, @floatFromInt(decimals));
    const scaled = x * scale;
    const frac = @abs(scaled - @trunc(scaled));
    const y = if (@abs(frac - 0.5) < 1e-9 * @max(1, @abs(scaled))) (@trunc(scaled) + std.math.sign(x)) / scale else x;
    const text = try std.fmt.allocPrint(a, "{d:.[1]}", .{ y, decimals });
    // SAS never prints a negative zero, but a small negative value keeps its
    // sign (SAS 9.4 reference: an age*age estimate of -0.0000).
    if (text[0] == '-' and x == 0) {
        for (text[1..]) |ch| if (ch != '0' and ch != '.') return text;
        return text[1..];
    }
    return text;
}
fn padRight(a: A, out: *Out, text: []const u8, width: usize) !void {
    if (text.len < width) try out.appendNTimes(a, ' ', width - text.len);
    try out.appendSlice(a, text);
}
fn padLeft(a: A, out: *Out, text: []const u8, width: usize) !void {
    try out.appendSlice(a, text);
    if (text.len < width) try out.appendNTimes(a, ' ', width - text.len);
}
fn pvalue(a: A, p: f64) ![]const u8 {
    return if (p < 0.0001) "<.0001" else fixed(a, p, 4);
}
/// A count as SAS prints it in BEST8: an integer here (FREQ truncates).
fn count(a: A, x: f64) ![]const u8 {
    return std.fmt.allocPrint(a, "{d}", .{@as(i64, @intFromFloat(x))});
}

/// Two-column table with its title centred over the table width.
fn infoTable(a: A, out: *Out, title: ?[]const u8, rows: []const [2][]const u8) !void {
    var lw: usize = 0;
    var vw: usize = 0;
    for (rows) |r| {
        lw = @max(lw, r[0].len);
        vw = @max(vw, r[1].len);
    }
    const width = lw + 4 + vw;
    if (title) |tt| {
        if (tt.len < width) try out.appendNTimes(a, ' ', (width - tt.len) / 2);
        try out.print(a, "{s}\n\n", .{tt});
    }
    for (rows) |r| {
        try padLeft(a, out, r[0], lw + 4);
        try padRight(a, out, r[1], vw);
        try out.append(a, '\n');
    }
}

fn headerField(a: A, body: *Out, text: []const u8, width: usize) !void {
    const lead = if (text.len == 0) 0 else 2 + (25 - text.len) / 2;
    try body.appendNTimes(a, ' ', lead);
    try body.appendSlice(a, text);
    try body.appendNTimes(a, ' ', width - lead - text.len);
}

/// SAS 9.4 reference log for an ascending single-variable BY out of order:
/// "Data set WORK.D is not sorted in ascending sequence. The current BY group
/// has g = 2 and the next BY group has g = 0."
fn byOrderError(cx: proc.ProcCtx, ds: *const Dataset, s: Spec, cur: []const Value, next: []const Value, k: usize) diag.Error {
    const a = cx.arena;
    const dir: []const u8 = if (s.by_desc[k]) "descending" else "ascending";
    // SAS 9.4 reference (BY x g, g out of order): only the variable that
    // breaks the order is named.
    const c = s.by_cols[k];
    const info = ds.columns.items[c];
    const fmtd = struct {
        fn text(al: A, col: anytype, v: Value) ![]const u8 {
            const raw = if (col.format) |f| try format.apply(al, v, f) else try proc.cellText(al, v);
            return std.mem.trim(u8, raw, " ");
        }
    };
    return cx.diags.fail(error.ParseError, 0, "Data set {s} is not sorted in {s} sequence. The current BY group has {s} = {s} and the next BY group has {s} = {s}.", .{ s.data_name, dir, info.name, try fmtd.text(a, info, cur[c]), info.name, try fmtd.text(a, info, next[c]) });
}

/// Model information, observation counts and the event/censored summary.
fn header(a: A, cx: proc.ProcCtx, body: *Out, s: Spec, ds: anytype, slice: anytype, sel: Selected, tau: f64, used: f64, events: f64) !void {
    // Model information.
    // Titles open every page (the CLI passes them; tests do not).
    if (cx.listing_titles) |titles| try titles.emitTitles(a, body);
    try body.append(a, '\n');
    if (s.by_cols.len > 0) {
        var tmp: Out = .empty;
        try by.appendLine(a, &tmp, ds, slice.rows[0], s.by_cols);
        try body.print(a, "{s}\n\n", .{std.mem.trim(u8, tmp.items, " \n")});
    }
    try body.appendSlice(a, "The RMSTREG Procedure\n\n");
    var info: std.ArrayList([2][]const u8) = .empty;
    try info.append(a, .{ "Data Set", s.data_name });
    try info.append(a, .{ "Time Variable", ds.columns.items[s.time].name });
    if (s.censor) |c| {
        try info.append(a, .{ "Censoring Variable", ds.columns.items[c].name });
        var values: Out = .empty;
        for (s.censor_values, 0..) |v, k| {
            if (k > 0) try values.appendSlice(a, "  ");
            try values.appendSlice(a, try format.bestNum(a, v));
        }
        try info.append(a, .{ "Censoring Value(s)", values.items });
    }
    if (s.frequency) |c| try info.append(a, .{ "Frequency Variable", ds.columns.items[c].name });
    try info.append(a, .{ "Link Function", if (s.link == .log) "Log" else "Linear" });
    try info.append(a, .{ "Estimation Method", "Pseudo Value" });
    try info.append(a, .{ "Tau Value", try format.bestNum(a, tau) });
    try infoTable(a, body, "Model Information", info.items);
    try body.appendSlice(a, "\n\n");
    var nobs: std.ArrayList([2][]const u8) = .empty;
    try nobs.append(a, .{ "Number of Observations Read", try count(a, @floatFromInt(sel.read)) });
    try nobs.append(a, .{ "Number of Observations Used", try count(a, @floatFromInt(sel.units.len)) });
    if (s.frequency != null) {
        try nobs.append(a, .{ "Sum of Frequencies Read", try count(a, sel.freq_read) });
        try nobs.append(a, .{ "Sum of Frequencies Used", try count(a, used) });
    }
    // ponytail: the count column is BEST8 wide in the reference.
    for (nobs.items) |*r| if (r[1].len < 8) {
        r[1] = try std.fmt.allocPrint(a, "{s: >8}", .{r[1]});
    };
    for (nobs.items) |r| try body.print(a, "{s: <27}    {s}\n", .{ r[0], r[1] });
    try body.appendSlice(a, "\n\nSummary of the Number of Event and Censored Values\n \n   Total       Event    Censored\n\n");
    try body.print(a, "{s: >8}    {s: >8}    {s: >8}\n", .{ try count(a, used), try count(a, events), try count(a, used - events) });
}

/// COVB / CORRB: row labels in a column two wider than the longest parameter
/// name ("Parameter" at least), then one 13-column right-aligned column per
/// parameter, 4 decimals, title centred over the table (SAS 9.4 reference).
fn matrixTable(a: A, cx: proc.ProcCtx, body: *Out, title: []const u8, names: []const []const u8, cov: []const f64, p: usize, corr: bool) diag.Error!void {
    var nw: usize = 9;
    for (names) |n| nw = @max(nw, n.len);
    nw += 2;
    for (names) |n| if (n.len > 12) return gap(cx, 0, "COVB/CORRB columns for names wider than 12 characters are not verified", .{});
    const width = nw + 13 * p;
    try body.appendSlice(a, "\n\n");
    try body.appendNTimes(a, ' ', (width - title.len) / 2);
    try body.print(a, "{s}\n \n", .{title});
    try padLeft(a, body, "Parameter", nw);
    for (names) |n| try padRight(a, body, n, 13);
    try body.appendSlice(a, "\n\n");
    for (0..p) |r| {
        try padLeft(a, body, names[r], nw);
        for (0..p) |c| {
            const v = if (corr) cov[r * p + c] / @sqrt(cov[r * p + r] * cov[c * p + c]) else cov[r * p + c];
            const text = try fixed(a, v, 4);
            if (text.len > 12) return gap(cx, 0, "COVB/CORRB values wider than the 13-column reference layout are not verified", .{});
            try padRight(a, body, text, 13);
        }
        try body.append(a, '\n');
    }
}

pub const Col = struct { term: ?usize, lv: []const ?usize };
pub const Dz = struct {
    cols: []const Col,
    aliased: []const bool,
    /// Per CLASS variable: level labels in their final order.
    labels: []const []const []const u8,
    /// Per CLASS variable: the reference position (full-rank coding).
    refs: []const usize,
    /// Per CLASS variable: design value of level i in column c, row-major
    /// over `width[k]` columns; columns index levels for GLM/REF/EFFECT.
    coding: []const []const f64,
    width: []const usize,
    /// Per CLASS variable: the name shown for column c in the parameter
    /// estimates (the level label, or POLY1, OPOLY1, ... p.8740).
    names: []const []const []const u8,
};

/// Gram-Schmidt orthogonalization (Chapter 20 PDF p.420) of the per-level
/// columns `base` (n levels x m) against the intercept and each other; each
/// result column is scaled to a sum of squares of n.
pub fn orthogonalize(a: A, base: []f64, n: usize, m: usize) ![]f64 {
    const q = try a.alloc(f64, n * (m + 1));
    for (0..n) |i| q[i * (m + 1)] = 1;
    for (0..m) |c| {
        for (0..n) |i| q[i * (m + 1) + c + 1] = base[i * m + c];
        for (0..c + 1) |d| {
            var num: f64 = 0;
            var den: f64 = 0;
            for (0..n) |i| {
                num += q[i * (m + 1) + c + 1] * q[i * (m + 1) + d];
                den += q[i * (m + 1) + d] * q[i * (m + 1) + d];
            }
            for (0..n) |i| q[i * (m + 1) + c + 1] -= num / den * q[i * (m + 1) + d];
        }
        var ss: f64 = 0;
        for (0..n) |i| ss += q[i * (m + 1) + c + 1] * q[i * (m + 1) + c + 1];
        const scale = @sqrt(@as(f64, @floatFromInt(n)) / ss);
        for (0..n) |i| q[i * (m + 1) + c + 1] *= scale;
    }
    const out = try a.alloc(f64, n * m);
    for (0..n) |i| for (0..m) |c| {
        out[i * m + c] = q[i * (m + 1) + c + 1];
    };
    return out;
}

fn code(cv: ClassVar, level: usize, col_level: usize, ref: usize) f64 {
    if (level == col_level) return 1;
    if (cv.param == .effect and level == ref) return -1;
    return 0;
}

/// The design matrix (pp.8738-8740, 8750-8751) written into every unit's
/// x: intercept, then per effect its columns. GLM coding keeps a column per
/// level (combination); nested factors vary slowest, the rightmost crossed
/// factor fastest. REF/EFFECT coding drops the reference level. Columns that
/// depend linearly on earlier columns (GLM) are flagged as aliased.
fn design(cx: proc.ProcCtx, s: Spec, ds: *const Dataset, units: []Unit) diag.Error!Dz {
    const a = cx.arena;
    const rank = try a.alloc([]usize, s.classes.len);
    const unit_level = try a.alloc([]usize, s.classes.len);
    const labels = try a.alloc([]const []const u8, s.classes.len);
    const refs = try a.alloc(usize, s.classes.len);
    const coding = try a.alloc([]const f64, s.classes.len);
    const width = try a.alloc(usize, s.classes.len);
    const cnames = try a.alloc([]const []const u8, s.classes.len);
    if (s.classes.len > 0) {
        const rows = try a.alloc([]const Value, units.len);
        for (units, rows) |u, *r| r.* = u.row;
        for (s.classes, 0..) |cv, k| {
            const map = levels.build(a, ds, rows, cv.column, .{ .order = cv.order }) catch return gap(cx, 0, "CLASS level construction failed", .{});
            const n = map.levels.len;
            const order = try a.alloc(usize, n); // final position -> sorted index
            for (order, 0..) |*o, j| o.* = if (cv.desc) n - 1 - j else j;
            if (tabulated(cv.param)) {
                // ponytail: only the default level order and reference are
                // verified for the tabulated codings (p.8739 ORDER= note).
                if (cv.explicit_order or cv.explicit_ref) return gap(cx, 0, "REF=, ORDER= or DESC with CLASS PARAM={s} are not verified", .{@tagName(cv.param)});
                // p.8739: POLY/ORTHPOLY order numeric levels by internal value.
                if ((cv.param == .poly or cv.param == .orth_poly) and ds.columns.items[cv.column].type == .num) {
                    const Ctx = struct {
                        lv: []const levels.Level,
                        fn lt(c: @This(), x: usize, y: usize) bool {
                            return c.lv[x].value.num < c.lv[y].value.num;
                        }
                    };
                    std.mem.sort(usize, order, Ctx{ .lv = map.levels }, Ctx.lt);
                }
            }
            const lab = try a.alloc([]const u8, n);
            for (order, 0..) |o, j| lab[j] = map.levels[o].label;
            var ref: usize = switch (cv.ref) {
                .first => 0,
                .last => n - 1,
                .label => |l| blk: {
                    for (lab, 0..) |x, j| if (std.mem.eql(u8, std.mem.trimEnd(u8, x, " "), std.mem.trimEnd(u8, l, " "))) break :blk j;
                    return cx.diags.fail(error.ParseError, 0, "PROC RMSTREG: REF='{s}' is not a level of {s}", .{ l, ds.columns.items[cv.column].name });
                },
            };
            if (cv.param == .glm and ref != n - 1) {
                // p.8739: under GLM the REF= level is put at the end.
                const o2 = try a.alloc(usize, n);
                var m: usize = 0;
                for (order, 0..) |o, j| if (j != ref) {
                    o2[m] = o;
                    m += 1;
                };
                o2[n - 1] = order[ref];
                @memcpy(order, o2);
                for (order, 0..) |o, j| lab[j] = map.levels[o].label;
                ref = n - 1;
            }
            if (n < 2 and cv.param != .glm) return gap(cx, 0, "a full-rank CLASS variable with one level is not verified", .{});
            const inv = try a.alloc(usize, n);
            for (order, 0..) |o, j| inv[o] = j;
            rank[k] = inv;
            labels[k] = lab;
            refs[k] = ref;
            const w = if (tabulated(cv.param)) n - 1 else n;
            const cm = try a.alloc(f64, n * w);
            const nm = try a.alloc([]const u8, w);
            if (!tabulated(cv.param)) {
                for (0..n) |i| for (0..n) |c| {
                    cm[i * n + c] = code(cv, i, c, ref);
                };
                @memcpy(nm, lab);
            } else {
                // Chapter 20 PDF pp.418-420, reference level last for the
                // EFFECT/REF bases, first level the baseline for ORDINAL.
                const base = try a.alloc(f64, n * w);
                for (0..n) |i| for (0..w) |c| {
                    base[i * w + c] = switch (cv.param) {
                        .ordinal, .orth_ordinal => if (i >= c + 1) 1 else 0,
                        .poly, .orth_poly => blk: {
                            const x: f64 = if (ds.columns.items[cv.column].type == .num) map.levels[order[i]].value.num else @floatFromInt(i + 1);
                            break :blk std.math.pow(f64, x, @floatFromInt(c + 1));
                        },
                        .orth_effect => if (i == c) 1 else if (i == n - 1) -1 else 0,
                        else => if (i == c) 1 else 0, // orth_ref
                    };
                };
                @memcpy(cm, if (cv.param == .ordinal or cv.param == .poly) base else try orthogonalize(a, base, n, w));
                // Gram-Schmidt residues of exact zeros: SAS 9.4 prints 0 for
                // ORTHEFFECT/ORTHORDINAL but a residue (29E-17) for the
                // theoretical zero of every ORTHREF design (level 1, column
                // 2), which this arithmetic does not reproduce.
                if (cv.param == .orth_ref) return gap(cx, 0, "CLASS PARAM=ORTHREF is not implemented: the Gram-Schmidt residue SAS prints in Class Level Information is not reproduced", .{});
                for (cm) |*x| if (@abs(x.*) < 1e-12) {
                    x.* = 0;
                };
                const prefix = switch (cv.param) {
                    .poly => "POLY",
                    .orth_effect => "OEFF",
                    .orth_ordinal => "OORD",
                    .orth_poly => "OPOLY",
                    .orth_ref => "OREF",
                    else => "",
                };
                for (nm, 0..) |*x, c| x.* = if (cv.param == .ordinal) lab[c + 1] else try std.fmt.allocPrint(a, "{s}{d}", .{ prefix, c + 1 });
            }
            coding[k] = cm;
            width[k] = w;
            cnames[k] = nm;
            const ul = try a.alloc(usize, units.len);
            for (ul, 0..) |*x, i| x.* = inv[map.row_to_level[i].?];
            unit_level[k] = ul;
        }
    }
    var cols: std.ArrayList(Col) = .empty;
    const none = try a.alloc(?usize, s.classes.len);
    @memset(none, null);
    if (!s.noint) try cols.append(a, .{ .term = null, .lv = none });
    for (s.terms, 0..) |te, ti| {
        const factors = try std.mem.concat(a, usize, &.{ te.nested, te.classes });
        if (factors.len == 0) {
            try cols.append(a, .{ .term = ti, .lv = none });
            continue;
        }
        var glm = true;
        for (factors) |k| if (s.classes[k].param != .glm) {
            glm = false;
        };
        if (!glm and te.nested.len > 0) return gap(cx, 0, "nested effects under full-rank CLASS coding are not verified", .{});
        if (factors.len > 1) for (factors) |k| if (tabulated(s.classes[k].param)) return gap(cx, 0, "interactions with CLASS PARAM={s} are not verified", .{@tagName(s.classes[k].param)});
        // Positions each factor contributes, then the radix product.
        const choices = try a.alloc([]const usize, factors.len);
        for (factors, choices) |k, *ch| {
            var list: std.ArrayList(usize) = .empty;
            if (tabulated(s.classes[k].param)) {
                for (0..width[k]) |j| try list.append(a, j);
            } else for (0..labels[k].len) |j| if (s.classes[k].param == .glm or j != refs[k]) try list.append(a, j);
            ch.* = list.items;
        }
        var total: usize = 1;
        for (choices) |ch| total *= ch.len;
        for (0..total) |combo| {
            const lv = try a.alloc(?usize, s.classes.len);
            @memset(lv, null);
            var rem = combo;
            var f = factors.len;
            while (f > 0) {
                f -= 1;
                lv[factors[f]] = choices[f][rem % choices[f].len];
                rem /= choices[f].len;
            }
            if (glm) {
                var seen = false;
                for (0..units.len) |i| {
                    var match = true;
                    for (factors) |k| if (unit_level[k][i] != lv[k].?) {
                        match = false;
                    };
                    if (match) {
                        seen = true;
                        break;
                    }
                }
                // p.8751 "Missing Level Combinations": no parameter for the
                // unobserved combination (SAS 9.4 reference: the row is
                // absent from the parameter estimates).
                if (!seen) continue;
            }
            try cols.append(a, .{ .term = ti, .lv = lv });
        }
    }
    const p = cols.items.len;
    for (units, 0..) |*u, i| {
        const x = try a.alloc(f64, p);
        for (cols.items, 0..) |col, j| {
            var v: f64 = 1;
            if (col.term) |ti| {
                for (s.terms[ti].vars) |c| v *= u.row[c].num;
                for (col.lv, 0..) |l, k| if (l) |li| {
                    v *= coding[k][unit_level[k][i] * width[k] + li];
                };
            }
            x[j] = v;
        }
        u.x = x;
    }
    // Sequential dependency check on X'X (FREQ-weighted).
    const aliased = try a.alloc(bool, p);
    @memset(aliased, false);
    // The check also runs for full-rank coding: unobserved level
    // combinations make interaction columns dependent (SAS 9.4 reference:
    // PARAM=REF g|h with an empty cell prints the dependent column DF 0).
    if (s.classes.len > 0) {
        const g = try a.alloc(f64, p * p);
        @memset(g, 0);
        for (units) |u| for (0..p) |j| for (0..p) |k| {
            g[j * p + k] += u.freq * u.x[j] * u.x[k];
        };
        var kept: std.ArrayList(usize) = .empty;
        for (0..p) |j| {
            const m = kept.items.len;
            var r = g[j * p + j];
            if (m > 0) {
                const sub = try a.alloc(f64, m * m);
                for (kept.items, 0..) |x, xi| for (kept.items, 0..) |y, yi| {
                    sub[xi * m + yi] = g[x * p + y];
                };
                const inv = invert(a, sub, m, 1e-12) catch return gap(cx, 0, "a singular design is not verified", .{});
                for (kept.items, 0..) |x, xi| for (kept.items, 0..) |y, yi| {
                    r -= g[j * p + x] * inv[xi * m + yi] * g[y * p + j];
                };
            }
            if (!(r > 1e-9 * @max(g[j * p + j], 1e-300))) aliased[j] = true else try kept.append(a, j);
        }
    }
    return .{ .cols = cols.items, .aliased = aliased, .labels = labels, .refs = refs, .coding = coding, .width = width, .names = cnames };
}

/// "Class Level Information" (SAS 9.4 references): Class and Value columns
/// as wide as their longest entry (at least 5) plus 5 blanks; design values
/// in 7-column fields, right-justified in an area at least 9 wide; the
/// "Design Variables" header is one line when the area is 16 wide and two
/// lines ("Design" centred over "Variables") when it is 9 wide.
fn classTable(a: A, cx: proc.ProcCtx, body: *Out, s: Spec, ds: *const Dataset, dz: Dz) diag.Error!void {
    var nw: usize = 5;
    var vw: usize = 5;
    var k_max: usize = 0;
    var n_tab: usize = 0;
    for (s.classes) |cv| {
        if (tabulated(cv.param)) n_tab += 1;
    }
    if (n_tab > 0) return decimalClassTable(a, cx, body, s, ds, dz, n_tab);
    for (s.classes, 0..) |cv, k| {
        nw = @max(nw, ds.columns.items[cv.column].name.len);
        for (dz.labels[k]) |l| vw = @max(vw, l.len);
        const kc = if (cv.param == .glm) dz.labels[k].len else dz.labels[k].len - 1;
        k_max = @max(k_max, kc);
    }
    nw += 5;
    vw += 5;
    const fields = 7 * k_max - 5;
    if (fields != 2 and fields != 9 and fields != 16) return gap(cx, 0, "a Class Level Information table with {d} design columns is not verified", .{k_max});
    const area = @max(fields, 9);
    const width = nw + vw + area;
    const title = "Class Level Information";
    try body.appendSlice(a, "\n\n");
    try body.appendNTimes(a, ' ', (width - title.len) / 2);
    try body.print(a, "{s}\n \n", .{title});
    if (area == 16) {
        try padLeft(a, body, "Class", nw);
        try padLeft(a, body, "Value", vw);
        try body.appendSlice(a, "Design Variables\n\n");
    } else {
        try body.appendNTimes(a, ' ', nw + vw + (area - 6 + 1) / 2);
        try body.appendSlice(a, "Design\n");
        try padLeft(a, body, "Class", nw);
        try padLeft(a, body, "Value", vw);
        try body.appendSlice(a, "Variables\n\n");
    }
    for (s.classes, 0..) |cv, k| {
        for (dz.labels[k], 0..) |l, j| {
            try padLeft(a, body, if (j == 0) ds.columns.items[cv.column].name else "", nw);
            try padLeft(a, body, l, vw);
            try body.appendNTimes(a, ' ', area - fields);
            var first = true;
            for (0..dz.labels[k].len) |c| {
                if (cv.param != .glm and c == dz.refs[k]) continue;
                const v = code(cv, j, c, dz.refs[k]);
                const text = try std.fmt.allocPrint(a, "{d}", .{@as(i64, @intFromFloat(v))});
                try padRight(a, body, text, if (first) 2 else 7);
                first = false;
            }
            try body.append(a, '\n');
        }
    }
}

/// Design value cell of the tabulated codings (SAS 9.4 references): an
/// exact 0 prints "0", otherwise four significant digits in at most five
/// characters plus the sign (1.000, 25.00, -0.981).
fn decimalCell(a: A, cx: proc.ProcCtx, v: f64) diag.Error![]const u8 {
    if (v == 0) return "0";
    const m = @abs(v);
    // ponytail: E-notation noise (SAS prints e.g. 29E-17 for a Gram-Schmidt
    // residue) and values of 100 or more are not reproduced.
    if (m < 0.0005 or m >= 99.995) return gap(cx, 0, "a CLASS design value of {d} is not verified in Class Level Information", .{v});
    return fixed(a, v, if (m < 9.9995) 3 else 2);
}

/// "Class Level Information" when a CLASS variable uses a tabulated coding
/// (SAS 9.4 references, PARAM=ORDINAL/THERMOMETER/POLY/ORTH*): Class and
/// Value as wide as their longest entry (at least 5) plus 5 blanks,
/// then 6-column first and 11-column further design fields under a
/// one-line "Design Variables" header; only 2-column designs are verified.
fn decimalClassTable(a: A, cx: proc.ProcCtx, body: *Out, s: Spec, ds: *const Dataset, dz: Dz, n_tab: usize) diag.Error!void {
    if (n_tab != s.classes.len) return gap(cx, 0, "Class Level Information mixing PARAM=GLM/REF/EFFECT with tabulated codings is not verified", .{});
    var nw: usize = 5;
    var vw: usize = 5;
    var k_max: usize = 0;
    for (s.classes, 0..) |cv, k| {
        nw = @max(nw, ds.columns.items[cv.column].name.len);
        for (dz.labels[k]) |l| vw = @max(vw, l.len);
        k_max = @max(k_max, dz.width[k]);
    }
    if (k_max != 2) return gap(cx, 0, "a Class Level Information table with {d} tabulated design columns is not verified", .{k_max});
    nw += 5;
    vw += 5;
    const area: usize = 6 + 11 * (k_max - 1);
    const total = nw + vw + area;
    const title = "Class Level Information";
    try body.appendSlice(a, "\n\n");
    try body.appendNTimes(a, ' ', (total - title.len) / 2);
    try body.print(a, "{s}\n \n", .{title});
    try padLeft(a, body, "Class", nw);
    try padLeft(a, body, "Value", vw);
    try body.appendNTimes(a, ' ', (area - 16 + 1) / 2);
    try body.appendSlice(a, "Design Variables\n\n");
    for (s.classes, 0..) |cv, k| {
        for (dz.labels[k], 0..) |l, j| {
            try padLeft(a, body, if (j == 0) ds.columns.items[cv.column].name else "", nw);
            try padLeft(a, body, l, vw);
            for (0..k_max) |c| {
                const text = if (c < dz.width[k]) try decimalCell(a, cx, dz.coding[k][j * dz.width[k] + c]) else "";
                try padRight(a, body, text, if (c == 0) 6 else 11);
            }
            try body.append(a, '\n');
        }
    }
}

/// Wald chi-square of the fitted (non-aliased) parameters of each effect.
fn waldTests(a: A, cx: proc.ProcCtx, s: Spec, dz: Dz, beta: []const f64, cov: []const f64) diag.Error![]const [3]f64 {
    const p = dz.cols.len;
    const tests = try a.alloc([3]f64, s.terms.len);
    for (s.terms, 0..) |_, ti| {
        var idx: std.ArrayList(usize) = .empty;
        for (dz.cols, 0..) |col, j| if (col.term != null and col.term.? == ti and !dz.aliased[j]) try idx.append(a, j);
        const m = idx.items.len;
        if (m == 0) return gap(cx, 0, "an effect without estimable parameters is not verified", .{});
        const v = try a.alloc(f64, m * m);
        for (idx.items, 0..) |r, ri| for (idx.items, 0..) |c, ci| {
            v[ri * m + ci] = cov[r * p + c];
        };
        const vi = invert(a, v, m, 1e-12) catch return gap(cx, 0, "a singular effect covariance is not verified", .{});
        var chi: f64 = 0;
        for (idx.items, 0..) |r, ri| for (idx.items, 0..) |c, ci| {
            chi += beta[r] * vi[ri * m + ci] * beta[c];
        };
        tests[ti] = .{ @floatFromInt(m), chi, chiProbability(chi, @floatFromInt(m)) };
    }
    return tests;
}

/// Type 3 tests under PARAM=GLM when CLASS effects are contained in others
/// (p.8751, STAT-RMSTREG-003 remainder). With no missing cells and a
/// hierarchical model of CLASS crossings, the Type III hypothesis of an
/// effect is equal marginal means, i.e. the joint test of the same model in
/// EFFECT coding (p.8751 "Type 3 Tests and Joint Tests"); the Wald test is
/// invariant to that reparameterization of the same column space, so the
/// model is refitted in EFFECT coding (SAS 9.4 reference: GLM g|h Type 3 =
/// EFFECT g|h joint tests to 4 decimals). Missing cells, nesting and other
/// designs need the general Type III estimable functions and stay a gap.
fn glmType3(a: A, cx: proc.ProcCtx, s: Spec, ds: *const Dataset, units: []const Unit, dz: Dz, y: []const f64) diag.Error![]const [3]f64 {
    const why = "Type 3 tests of CLASS effects contained in other effects under PARAM=GLM are not implemented for this design (nesting, missing cells, continuous-by-CLASS or non-hierarchical effects need Type III estimable functions)";
    for (s.terms) |te| {
        if (te.nested.len > 0 or (te.classes.len > 0 and te.vars.len > 0)) return gap(cx, 0, why, .{});
        if (te.classes.len < 2) continue;
        // Hierarchy: every sub-crossing of the effect is in the model.
        const n_sub = (@as(usize, 1) << @intCast(te.classes.len)) - 1;
        for (1..n_sub) |mask| {
            var found = false;
            for (s.terms) |o| {
                if (o.vars.len > 0 or o.nested.len > 0 or o.classes.len != @popCount(mask)) continue;
                var all = true;
                for (te.classes, 0..) |k, bit| if (mask >> @intCast(bit) & 1 == 1 and std.mem.indexOfScalar(usize, o.classes, k) == null) {
                    all = false;
                };
                if (all) found = true;
            }
            if (!found) return gap(cx, 0, why, .{});
        }
    }
    // No missing cells: every term has a GLM column per level combination.
    for (s.terms, 0..) |te, ti| {
        var want: usize = 1;
        for (te.classes) |k| want *= dz.labels[k].len;
        var got: usize = 0;
        for (dz.cols) |col| if (col.term != null and col.term.? == ti) {
            got += 1;
        };
        if (got != want) return gap(cx, 0, why, .{});
    }
    var s2 = s;
    const classes = try a.dupe(ClassVar, s.classes);
    for (classes) |*cv| cv.param = .effect;
    s2.classes = classes;
    const copy = try a.dupe(Unit, units);
    const dz2 = try design(cx, s2, ds, copy);
    for (dz2.aliased) |al| if (al) return gap(cx, 0, why, .{});
    const r = fit(a, copy, y, dz2.cols.len, !s.noint, s.link, s.converge, s.maxiter, s.singular) catch return gap(cx, 0, why, .{});
    if (!r.converged) return gap(cx, 0, why, .{});
    return waldTests(a, cx, s2, dz2, r.beta, r.cov);
}

const Group = struct { sel: Selected, rep: ?[]const Value };

/// z with upper-tail probability q (tiny q): bisection on the asymptotic
/// Mills-ratio series Q(z) = phi(z)/z (1 - 1/z^2 + 3/z^4 - 15/z^6 + 105/z^8),
/// accurate to ~1e-6 relative for z > 7.
fn upperNormalQuantile(q: f64) f64 {
    var lo: f64 = 7;
    var hi: f64 = 40;
    for (0..200) |_| {
        const z = (lo + hi) / 2;
        const r = 1 / (z * z);
        const tail = @exp(-z * z / 2) / (z * @sqrt(2 * std.math.pi)) * (1 - r + 3 * r * r - 15 * r * r * r + 105 * r * r * r * r);
        if (tail > q) lo = z else hi = z;
    }
    return (lo + hi) / 2;
}

/// Per-BY-group fit and listing; nothing is written until every group of
/// the step has been checked against the execution boundary.
pub fn run(cx: proc.ProcCtx, out: *Out, t: []const lex.Token) diag.Error!void {
    const a = cx.arena;
    const s = try parse(cx, t);
    const ds = s.input.ds;
    if (cx.capture) |c| for ([_][]const u8{ "ModelInfo", "NObs", "ConvergenceStatus", "Type3Test", "ParameterEstimates" }) |tbl| {
        if (c.wants(tbl)) return gap(cx, 0, "ODS OUTPUT {s}= is not implemented", .{tbl});
    };
    // The BY order is checked group by group below: the SAS 9.4 reference
    // keeps the pages of the groups before an out-of-order boundary.
    const slices = try by.checkedSlices(a, ds, s.by_cols, s.by_desc, true, cx.diags);
    // SAS 9.4 reference: an input data set without observations is a NOTE,
    // no listing, and the step continues with rc 0.
    if (slices.len == 0 or (slices.len == 1 and slices[0].rows.len == 0)) {
        // SAS 9.4 reference log for a WHERE statement that selects nothing.
        if (s.input.srcobs != null) return cx.diags.note(0, "No observations were selected from data set {s}.", .{s.data_name});
        return cx.diags.note(0, "No observations in data set {s}.", .{s.data_name});
    }
    const p0 = s.terms.len + @intFromBool(!s.noint);
    if (p0 == 0 and !s.nofit) return gap(cx, 0, "a model without parameters (NOINT and no effects) is not verified", .{});
    const z = zCritical(s.alpha);
    var body: Out = .empty;
    for (slices, 0..) |slice, gi| {
        // SAS 9.4 reference: the "current" group before an out-of-order
        // boundary is not analysed; the groups before it keep their pages.
        if (!s.notsorted and gi + 1 < slices.len) {
            if (proc.byOrderViolation(slices[gi + 1].rep.?, slice.rep.?, s.by_cols, s.by_desc, ds.sortseq_linguistic orelse @import("../io.zig").global_sortseq_linguistic)) |k| {
                try out.appendSlice(a, body.items);
                return byOrderError(cx, ds, s, slice.rep.?, slices[gi + 1].rep.?, k);
            }
        }
        const sel = try select(a, s, slice.rows);
        if (sel.units.len == 0) {
            // SAS 9.4 reference: the groups before keep their pages.
            try out.appendSlice(a, body.items);
            const err = cx.diags.fail(error.ParseError, 0, "No valid observations due to invalid or missing values in the response, explanatory, or frequency variable.", .{});
            if (s.by_cols.len > 0) try by.reportNote(a, cx.diags, ds, slice.rows[0], s.by_cols);
            return err;
        }
        std.mem.sort(Unit, sel.units, {}, unitLess);
        var events: f64 = 0;
        var used: f64 = 0;
        var last_event: ?f64 = null;
        var first_event: ?f64 = null;
        var largest: f64 = 0;
        for (sel.units) |u| {
            used += u.freq;
            largest = @max(largest, u.time);
            if (u.event) {
                events += u.freq;
                last_event = u.time;
                if (first_event == null) first_event = u.time;
            }
        }
        // Without any event time the SAS 9.4 reference uses the largest
        // observed time (all-censored data: "Tau Value 6.517").
        const tau = s.tau orelse last_event orelse largest;
        if (!(tau > 0)) return gap(cx, 0, "a nonpositive default TAU= (largest event time) is not verified", .{});
        if (s.tau != null and tau > largest) try cx.diags.warn(0, "The specified TAU= value is greater than the largest observed time.", .{});
        // SAS 9.4 reference log (the fit that follows is degenerate, which
        // the estimation stage below reports as a gap).
        if (s.tau != null and first_event != null and tau < first_event.?) try cx.diags.warn(0, "The specified TAU= value is less than the smallest event time.", .{});
        if (s.nofit and s.classes.len > 0) return gap(cx, 0, "NOFIT with a CLASS statement is not verified", .{});
        if (s.classes.len > 0 and s.by_cols.len > 0) return gap(cx, 0, "CLASS levels across BY groups are not verified", .{});
        if (s.classes.len > 0 and (s.covb or s.corrb)) return gap(cx, 0, "COVB/CORRB with CLASS parameters are not verified", .{});
        const dz = try design(cx, s, ds, sel.units);
        const p = dz.cols.len;
        if (s.nofit) {
            // p.8735: NOFIT suppresses model fitting; the SAS 9.4 reference
            // stops after the event/censored summary (no convergence note).
            if (s.by_cols.len > 0) try by.reportNote(a, cx.diags, ds, slice.rows[0], s.by_cols);
            if (s.noprint) continue;
            try header(a, cx, &body, s, ds, slice, sel, tau, used, events);
            continue;
        }
        const y = try pseudovalues(a, sel.units, tau);
        // Columns linearly dependent on preceding ones (GLM coding) are
        // fitted as zero with DF 0 (p.8751); the rest are fitted.
        var kept: std.ArrayList(usize) = .empty;
        for (0..p) |j| if (!dz.aliased[j]) try kept.append(a, j);
        const q = kept.items.len;
        const reduced = try a.alloc(Unit, sel.units.len);
        for (sel.units, reduced) |u, *r| {
            const x = try a.alloc(f64, q);
            for (kept.items, 0..) |j, m| x[m] = u.x[j];
            r.* = u;
            r.x = x;
        }
        const small = fit(a, reduced, y, q, !s.noint, s.link, s.converge, s.maxiter, s.singular) catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            error.Singular => return gap(cx, 0, "a singular design or Hessian is not verified", .{}),
            error.Nonpositive => return gap(cx, 0, "LINK=LOG with a nonpositive mean pseudovalue is not verified", .{}),
        };
        var result = small;
        result.beta = try a.alloc(f64, p);
        result.cov = try a.alloc(f64, p * p);
        @memset(result.beta, 0);
        @memset(result.cov, 0);
        for (kept.items, 0..) |j, m| {
            result.beta[j] = small.beta[m];
            for (kept.items, 0..) |k2, m2| result.cov[j * p + k2] = small.cov[m * q + m2];
        }
        if (!result.converged) return gap(cx, 0, "the listing for estimates that did not converge (MAXITER= exceeded) is not verified", .{});
        // p.8734 CONVH=: tc = g' H^-1 g at the converged estimate.
        if (result.tc > s.convh) return gap(cx, 0, "the relative Hessian convergence warning (tc = {d} > CONVH=) is not verified", .{result.tc});
        // Effect tests: Wald chi-square of the fitted parameters of each
        // effect. Under GLM coding this is the Type 3 test only when no
        // other effect contains the effect's CLASS factors; under full-rank
        // coding such models print "Joint Tests" (SAS 9.4 references).
        var full_rank = false;
        for (s.classes) |cv| if (cv.param != .glm) {
            full_rank = true;
        };
        var contained = false;
        for (s.terms, 0..) |te, ti| {
            if (te.classes.len + te.nested.len == 0) continue;
            for (s.terms, 0..) |other, oi| {
                if (oi == ti) continue;
                var all = true;
                for (te.classes) |k| if (std.mem.indexOfScalar(usize, other.classes, k) == null and std.mem.indexOfScalar(usize, other.nested, k) == null) {
                    all = false;
                };
                for (te.nested) |k| if (std.mem.indexOfScalar(usize, other.classes, k) == null and std.mem.indexOfScalar(usize, other.nested, k) == null) {
                    all = false;
                };
                if (all and other.classes.len + other.nested.len > te.classes.len + te.nested.len) contained = true;
            }
            if (te.nested.len > 0) contained = contained or false;
        }
        const tests = if (contained and !full_rank)
            try glmType3(a, cx, s, ds, sel.units, dz, y)
        else
            try waldTests(a, cx, s, dz, result.beta, result.cov);
        try cx.diags.note(0, "Algorithm converged.", .{});
        if (s.by_cols.len > 0) try by.reportNote(a, cx.diags, ds, slice.rows[0], s.by_cols);
        if (s.noprint) continue;

        try header(a, cx, &body, s, ds, slice, sel, tau, used, events);
        if (s.classes.len > 0) try classTable(a, cx, &body, s, ds, dz);
        try body.appendSlice(a, "\n\n                       Convergence Status\n\n                      Algorithm converged.                      \n\n\n");

        // Effect and parameter names, truncated to NAMELEN=.
        const names = try a.alloc([]const u8, p);
        for (dz.cols, 0..) |col, j| {
            const n = if (col.term) |ti| s.terms[ti].name else "Intercept";
            names[j] = n[0..@min(n.len, s.namelen)];
        }
        const se = try a.alloc(f64, p);
        for (se, 0..) |*e, j| e.* = @sqrt(result.cov[j * p + j]);
        if (s.terms.len > 0) {
            var ew: usize = 6;
            for (s.terms) |te| ew = @max(ew, @min(te.name.len, s.namelen));
            const width = ew + 36;
            const joint = full_rank and contained;
            const title = if (joint) "Joint Tests" else "Type 3 Analysis of Effects";
            try body.appendNTimes(a, ' ', (width - title.len) / 2);
            try body.print(a, "{s}\n \n", .{title});
            try padLeft(a, &body, "Effect", ew);
            try body.appendSlice(a, "      DF    Chi-Square    Pr > ChiSq\n\n");
            for (s.terms, tests) |te, tst| {
                try padLeft(a, &body, te.name[0..@min(te.name.len, s.namelen)], ew);
                try padRight(a, &body, try std.fmt.allocPrint(a, "{d}", .{@as(usize, @intFromFloat(tst[0]))}), 8);
                const chi_text = try fixed(a, tst[1], 4);
                if (chi_text.len > 13) return gap(cx, 0, "effect chi-square wider than the reference layout is not verified", .{});
                try padRight(a, &body, chi_text, 14);
                try padRight(a, &body, try pvalue(a, tst[2]), 14);
                try body.append(a, '\n');
            }
            // SAS 9.4 reference listing (LINESIZE=160).
            if (joint) try body.appendSlice(a, "\nNOTE: Under full-rank parameterizations, Type 3 effect tests are replaced by joint tests.  The joint test for an effect is a test that all of the parameters \n      associated with that effect are zero.  Such joint tests might not be equivalent to Type 3 effect tests under GLM parameterization.\n");
        }
        try body.appendSlice(a, "\n\n");
        var pw: usize = 9;
        for (names) |n| pw = @max(pw, n.len);
        // One column per CLASS variable: the widest level label shown, after
        // four blanks (SAS 9.4 references).
        const lw = try a.alloc(usize, s.classes.len);
        @memset(lw, 0);
        for (dz.cols) |col| for (col.lv, 0..) |l, k| if (l) |li2| {
            lw[k] = @max(lw[k], dz.names[k][li2].len);
        };
        var cw: usize = 0;
        for (lw) |w| cw += 4 + w;
        const lead = pw + cw;
        const width = lead + 79;
        const title = "Analysis of Parameter Estimates";
        try body.appendNTimes(a, ' ', (width - title.len) / 2);
        try body.print(a, "{s}\n \n", .{title});
        const level = try format.bestNum(a, 100 * (1 - s.alpha));
        try body.appendNTimes(a, ' ', lead + 22);
        try body.appendSlice(a, "Standard");
        // SAS 9.4 references (ALPHA= 0.05, 0, 1, 1e-12, 0.00001234): the
        // label "<level>% Confidence Limits" is word-wrapped greedily at 20
        // columns onto the two header lines (one line: the second), each
        // line placed at 2 + floor((25 - len) / 2) after "Standard"/"Error".
        const words = [_][]const u8{ try std.fmt.allocPrint(a, "{s}%", .{level}), "Confidence", "Limits" };
        var lines = [2]Out{ .empty, .empty };
        var li: usize = 0;
        for (words) |w| {
            if (lines[li].items.len > 0 and lines[li].items.len + 1 + w.len > 20) {
                if (li == 1) return gap(cx, 0, "confidence label for ALPHA={s} wider than the reference header is not verified", .{try format.bestNum(a, s.alpha)});
                li = 1;
            }
            if (lines[li].items.len > 0) try lines[li].append(a, ' ');
            try lines[li].appendSlice(a, w);
        }
        const head = if (li == 0) [2][]const u8{ "", lines[0].items } else [2][]const u8{ lines[0].items, lines[1].items };
        try headerField(a, &body, head[0], 31);
        try body.appendSlice(a, "Chi-\n");
        try padLeft(a, &body, "Parameter", lead);
        try body.appendSlice(a, "    DF    Estimate       Error");
        try headerField(a, &body, head[1], 29);
        try body.appendSlice(a, "Square    Pr > ChiSq\n\n");
        for (0..p) |j| {
            try padLeft(a, &body, names[j], pw);
            for (dz.cols[j].lv, 0..) |l, k| {
                try body.appendSlice(a, "    ");
                try padLeft(a, &body, if (l) |li2| dz.names[k][li2] else "", lw[k]);
            }
            if (dz.aliased[j]) {
                try body.appendSlice(a, "     0      0.0000\n");
                continue;
            }
            const b = result.beta[j];
            const chi = b * b / result.cov[j * p + j];
            const cells = [_][]const u8{ try fixed(a, b, 4), try fixed(a, se[j], 4), try fixed(a, b - z * se[j], 4), try fixed(a, b + z * se[j], 4) };
            for (cells) |cell| if (cell.len > 8) return gap(cx, 0, "parameter display wider than the 8-column reference layout is not verified", .{});
            const chi_text = try fixed(a, chi, 2);
            if (chi_text.len > 7) return gap(cx, 0, "chi-square display wider than the reference layout is not verified", .{});
            try body.appendSlice(a, "     1");
            for (cells) |cell| try padRight(a, &body, cell, 12);
            try padRight(a, &body, chi_text, 11);
            try padRight(a, &body, try pvalue(a, chiProbability(chi, 1)), 14);
            try body.append(a, '\n');
        }
        // COVB then CORRB (SAS 9.4 reference with both options), after the
        // parameter estimates regardless of the option order.
        if (s.covb) try matrixTable(a, cx, &body, "Estimated Covariance Matrix", names, result.cov, p, false);
        if (s.corrb) try matrixTable(a, cx, &body, "Estimated Correlation Matrix", names, result.cov, p, true);
    }
    try out.appendSlice(a, body.items);
}

test {
    _ = @import("rmstreg_tests.zig");
}
