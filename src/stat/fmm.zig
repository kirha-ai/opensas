//! PROC FMM declarations, variable roles and observation selection,
//! SAS/STAT 15.4 physical pp.2972-2986 (PROC FMM statement), pp.2995-2997
//! (BY, FREQ, ID), p.3015 (WEIGHT) and p.3019 (Model Information, Number of
//! Observations). STAT-FMM-001 establishes the parsed specification, the
//! per-BY-group selection behind the "Number of Observations" table and the
//! renderers for the two estimation-independent tables.
//!
//! Nothing is listed yet: every listing continues with the maximum likelihood
//! iteration history of SAS's dual quasi-Newton optimizer started from
//! seed-dependent values (STAT-FMM-002), which opensas does not reproduce.
//! `run` therefore raises a D-009 gap (rc 2) after the specification and the
//! data rules have been checked, before any listing text is produced.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const parser = @import("../parser.zig");
const lex = @import("../lexer.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Value = @import("../value.zig").Value;
const by = @import("by_groups.zig");
const A = std.mem.Allocator;
const eq = std.ascii.eqlIgnoreCase;
const Out = std.ArrayList(u8);

pub const Exclusion = enum { all, any, none };
pub const Order = enum { formatted, data, freq, internal, freqdata, freqformatted, freqinternal };
pub const Criterion = enum { aic, aicc, bic, gradient, logl, pearson, dic };
pub const Technique = enum { quanew, congra, dbldog, newrap, nmsimp, none, nrridg, trureg };
pub const ParmStyle = enum { effect, label };
pub const Distribution = enum { normal, binomial, poisson };

pub const Model = struct {
    /// Single response, or the events variable of events/trials.
    response: usize,
    trials: ?usize = null,
    /// Explicit DIST=; null is the documented default (binomial for
    /// events/trials, normal otherwise).
    dist: ?Distribution = null,
    k: usize = 1,

    pub fn distribution(self: Model) Distribution {
        return self.dist orelse if (self.trials != null) .binomial else .normal;
    }
};

pub const Spec = struct {
    input: proc.ProcInput,
    data_name: []const u8 = "",
    model: Model = undefined,
    frequency: ?usize = null,
    weight: ?usize = null,
    id: []const usize = &.{},
    partial: ?usize = null,
    by_cols: []const usize = &.{},
    by_desc: []const bool = &.{},
    notsorted: bool = false,
    exclusion: Exclusion = .all,
    namelen: f64 = 20,
    order: Order = .formatted,
    seed: ?f64 = null,
    criterion: ?Criterion = null,
    technique: Technique = .quanew,
    parmstyle: ?ParmStyle = null,
    componentinfo: bool = false,
    corr: bool = false,
    cov: bool = false,
    covi: bool = false,
    fitdetails: bool = false,
    itdetails: bool = false,
    noclprint: bool = false,
    noclprint_levels: ?f64 = null,
    noitprint: bool = false,
    noprint: bool = false,
    nocenter: bool = false,
    plots: bool = false,
    absconv: ?f64 = null,
    absfconv: f64 = 0,
    absgconv: f64 = 1e-5,
    fconv: ?f64 = null,
    fconv2: ?f64 = null,
    gconv: f64 = 1e-8,
    maxiter: ?f64 = null,
    maxfunc: ?f64 = null,
    maxtime: ?f64 = null,
    miniter: f64 = 0,
    invalidlogl: f64 = -1e20,
    singchol: ?f64 = null,
    singres: ?f64 = null,
    singular: ?f64 = null,
    zeroprob: ?f64 = null,

    /// p.2964 MAXITER= defaults by technique.
    pub fn maxIter(self: Spec) f64 {
        return self.maxiter orelse switch (self.technique) {
            .trureg, .nrridg, .newrap => 50,
            .quanew, .dbldog => 200,
            .congra => 400,
            .nmsimp => 1000,
            .none => 0,
        };
    }
    /// p.2964 MAXFUNC= defaults by technique.
    pub fn maxFunc(self: Spec) f64 {
        return self.maxfunc orelse switch (self.technique) {
            .trureg, .nrridg, .newrap => 125,
            .quanew, .dbldog => 500,
            .congra => 1000,
            .nmsimp => 3000,
            .none => 0,
        };
    }
    /// p.2962: CRITERION=BIC for maximum likelihood.
    pub fn criterionValue(self: Spec) Criterion {
        return self.criterion orelse .bic;
    }
    /// p.2969: LABEL style for homogeneous mixtures without effects.
    pub fn parmStyle(self: Spec) ParmStyle {
        return self.parmstyle orelse .label;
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
    return cx.diags.fail(error.ParseError, lineOf(t, i), "PROC FMM: invalid statement or token {s}", .{if (i < t.len) t[i].text else "<end>"});
}
fn gap(cx: proc.ProcCtx, line: usize, comptime text: []const u8, args: anytype) diag.Error {
    return proc.failGap(cx.diags, line, "PROC FMM: " ++ text, args);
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
    // SAS 9.4 (batched run, 2026-11-28): "The variable g in the FREQ
    // statement must be numeric."
    if (ds.columns.items[c].type != .num) return cx.diags.fail(error.ParseError, t[i].line, "The variable {s} in the {s} statement must be numeric.", .{ t[i].text, role });
    return c;
}
/// `name = number` at t[i]; advances past the number. A leading minus is
/// accepted (ABSCONV=, INVALIDLOGL=).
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
fn nonnegativeInt(cx: proc.ProcCtx, t: []const lex.Token, i: *usize) diag.Error!f64 {
    const line = lineOf(t, i.*);
    const word = try std.ascii.allocUpperString(cx.arena, t[i.*].text);
    const x = try number(cx, t, i);
    if (!(x >= 0 and x == @trunc(x))) return cx.diags.fail(error.ParseError, line, "PROC FMM: {s}= must be a nonnegative integer", .{word});
    return x;
}
fn positive(cx: proc.ProcCtx, t: []const lex.Token, i: *usize) diag.Error!f64 {
    const line = lineOf(t, i.*);
    const word = try std.ascii.allocUpperString(cx.arena, t[i.*].text);
    const x = try number(cx, t, i);
    if (!(x > 0)) return cx.diags.fail(error.ParseError, line, "PROC FMM: {s}= must be positive", .{word});
    return x;
}
fn keyword(comptime E: type, cx: proc.ProcCtx, t: []const lex.Token, i: *usize, expecting: []const u8) diag.Error!E {
    if (!at(t, i.* + 1, .eq) or !at(t, i.* + 2, .name)) return invalid(cx, t, i.* + 1);
    const text = t[i.* + 2].text;
    const lower = try std.ascii.allocLowerString(cx.arena, text);
    const v = std.meta.stringToEnum(E, lower) orelse
        // SAS 9.4 (batched run, 2026-11-28) for EXCLUSION=foo:
        // "ERROR 22-322: Syntax error, expecting one of the following: ALL, ANY, NONE."
        return cx.diags.fail(error.ParseError, t[i.* + 2].line, "Syntax error, expecting one of the following: {s}.", .{expecting});
    i.* += 3;
    return v;
}

pub fn parse(cx: proc.ProcCtx, t: []const lex.Token) diag.Error!Spec {
    var s: Spec = .{ .input = undefined };
    var name: ?[]const u8 = null;
    var qualified: ?usize = null;
    var partial_tok: ?usize = null;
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
        } else if (oneOf(word, &.{ "exclusion", "exclude" })) {
            s.exclusion = try keyword(Exclusion, cx, t, &i, "ALL, ANY, NONE");
        } else if (eq(word, "namelen")) {
            const line = t[i].line;
            const x = try number(cx, t, &i);
            // SAS 9.4 (batched run, 2026-11-28): NAMELEN=10 gives "The
            // parameter value 10 is not within the required range of 20 and
            // 200." and stops the step.
            if (!(x >= 20 and x <= 200)) return cx.diags.fail(error.ParseError, line, "The parameter value {d} is not within the required range of 20 and 200.", .{x});
            s.namelen = @trunc(x);
        } else if (eq(word, "order")) {
            s.order = try keyword(Order, cx, t, &i, "DATA, FORMATTED, FREQ, FREQDATA, FREQFORMATTED, FREQINTERNAL, INTERNAL");
        } else if (eq(word, "seed")) {
            const line = t[i].line;
            const x = try number(cx, t, &i);
            if (x != @trunc(x) or x > 2147483647) return cx.diags.fail(error.ParseError, line, "PROC FMM: SEED= must be an integer not above 2**31-1", .{});
            // p.2972: a value <= 0 takes the seed from the clock.
            s.seed = if (x > 0) x else null;
        } else if (oneOf(word, &.{ "componentinfo", "compinfo", "cinfo" })) {
            s.componentinfo = true;
            i += 1;
        } else if (eq(word, "corr")) {
            s.corr = true;
            i += 1;
        } else if (eq(word, "cov")) {
            s.cov = true;
            i += 1;
        } else if (eq(word, "covi")) {
            s.covi = true;
            i += 1;
        } else if (eq(word, "fitdetails")) {
            s.fitdetails = true;
            i += 1;
        } else if (eq(word, "itdetails")) {
            s.itdetails = true;
            i += 1;
        } else if (eq(word, "noclprint")) {
            s.noclprint = true;
            if (at(t, i + 1, .eq)) s.noclprint_levels = try nonnegativeInt(cx, t, &i) else i += 1;
        } else if (eq(word, "noitprint")) {
            s.noitprint = true;
            i += 1;
        } else if (eq(word, "noprint")) {
            s.noprint = true;
            i += 1;
        } else if (eq(word, "nocenter")) {
            s.nocenter = true;
            i += 1;
        } else if (eq(word, "parmstyle")) {
            s.parmstyle = try keyword(ParmStyle, cx, t, &i, "EFFECT, LABEL");
        } else if (oneOf(word, &.{ "criterion", "crit" })) {
            if (at(t, i + 2, .name) and eq(t[i + 2].text, "ll")) {
                s.criterion = .logl;
                i += 3;
            } else s.criterion = try keyword(Criterion, cx, t, &i, "AIC, AICC, BIC, DIC, GRADIENT, LOGL, PEARSON");
        } else if (oneOf(word, &.{ "technique", "tech" })) {
            s.technique = try keyword(Technique, cx, t, &i, "CONGRA, DBLDOG, NEWRAP, NMSIMP, NONE, NRRIDG, QUANEW, TRUREG");
        } else if (oneOf(word, &.{ "partial", "membership" })) {
            if (!at(t, i + 1, .eq)) return invalid(cx, t, i + 1);
            partial_tok = i + 2;
            i += 3;
        } else if (oneOf(word, &.{ "plots", "plot" })) {
            // ponytail: PLOTS= only selects ODS graphs (STAT-FMM-012), which
            // never reach the listing; the requests are skipped unvalidated
            // because the analysis itself gaps in `run`.
            s.plots = true;
            i += 1;
            if (at(t, i, .lparen)) i = proc.skipParen(t, i);
            if (at(t, i, .eq)) {
                i += 1;
                if (at(t, i, .lparen)) i = proc.skipParen(t, i) else {
                    if (!at(t, i, .name)) return invalid(cx, t, i);
                    i += 1;
                    if (at(t, i, .lparen)) i = proc.skipParen(t, i);
                }
            }
        } else if (oneOf(word, &.{ "absconv", "abstol" })) {
            s.absconv = try number(cx, t, &i);
        } else if (oneOf(word, &.{ "absfconv", "absftol" })) {
            s.absfconv = try number(cx, t, &i);
        } else if (oneOf(word, &.{ "absgconv", "absgtol" })) {
            s.absgconv = try number(cx, t, &i);
        } else if (oneOf(word, &.{ "fconv", "ftol" })) {
            s.fconv = try number(cx, t, &i);
        } else if (oneOf(word, &.{ "fconv2", "ftol2" })) {
            s.fconv2 = try number(cx, t, &i);
        } else if (oneOf(word, &.{ "gconv", "gtol" })) {
            s.gconv = try number(cx, t, &i);
        } else if (oneOf(word, &.{ "maxiter", "maxit" })) {
            s.maxiter = try nonnegativeInt(cx, t, &i);
        } else if (oneOf(word, &.{ "maxfunc", "maxfu" })) {
            s.maxfunc = try nonnegativeInt(cx, t, &i);
        } else if (oneOf(word, &.{ "miniter", "minit" })) {
            s.miniter = try nonnegativeInt(cx, t, &i);
        } else if (eq(word, "maxtime")) {
            s.maxtime = try positive(cx, t, &i);
        } else if (eq(word, "invalidlogl")) {
            s.invalidlogl = try number(cx, t, &i);
        } else if (eq(word, "singchol")) {
            s.singchol = try positive(cx, t, &i);
        } else if (eq(word, "singres")) {
            s.singres = try positive(cx, t, &i);
        } else if (eq(word, "singular")) {
            s.singular = try positive(cx, t, &i);
        } else if (eq(word, "zeroprob")) {
            const line = t[i].line;
            const x = try number(cx, t, &i);
            if (!(x > 0 and x < 1)) return cx.diags.fail(error.ParseError, line, "PROC FMM: ZEROPROB= must be between 0 and 1", .{});
            s.zeroprob = x;
        } else return invalid(cx, t, i);
    }
    if (!at(t, i, .semicolon)) return invalid(cx, t, i);
    const raw = (if (name) |n| cx.lib.find(n) else proc.lastDataset(cx.lib)) orelse return cx.diags.fail(error.ParseError, 0, "PROC FMM: input dataset not found", .{});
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
    if (partial_tok) |p| s.partial = try column(cx, ds, t, p);

    var bys: by.Statements = .{};
    var model_seen = false;
    var freq_twice = false;
    var weight_twice = false;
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
        if (kw(t, i, "model")) {
            // Several MODEL statements (heterogeneous mixtures) and the
            // `MODEL +` form belong to STAT-FMM-003.
            if (model_seen) return gap(cx, line, "several MODEL statements (STAT-FMM-003) are not implemented", .{});
            s.model = try parseModel(cx, ds, t, i + 1, end);
            model_seen = true;
        } else if (kw(t, i, "freq")) {
            if (end != i + 2) return invalid(cx, t, i + 2);
            const c = try numericColumn(cx, ds, t, i + 1, "FREQ");
            if (s.frequency != null) freq_twice = true else s.frequency = c;
        } else if (kw(t, i, "weight")) {
            if (end != i + 2) return invalid(cx, t, i + 2);
            const c = try numericColumn(cx, ds, t, i + 1, "WEIGHT");
            if (s.weight != null) weight_twice = true else s.weight = c;
        } else if (kw(t, i, "id")) {
            // p.2997: ID variables only feed OUTPUT OUT= (STAT-FMM-010).
            var cols: std.ArrayList(usize) = .empty;
            try cols.appendSlice(cx.arena, s.id);
            var j = i + 1;
            if (j == end) return invalid(cx, t, end);
            while (j < end) : (j += 1) try cols.append(cx.arena, try column(cx, ds, t, j));
            s.id = cols.items;
        } else if (kw(t, i, "by")) {
            var j = i;
            try bys.read(cx.arena, t, &j);
        } else if (kw(t, i, "class")) {
            return gap(cx, line, "CLASS statement (STAT-FMM-003) is not implemented", .{});
        } else if (kw(t, i, "probmodel")) {
            return gap(cx, line, "PROBMODEL statement (STAT-FMM-003) is not implemented", .{});
        } else if (kw(t, i, "bayes")) {
            return gap(cx, line, "BAYES statement (STAT-FMM-009) is not implemented", .{});
        } else if (kw(t, i, "output")) {
            return gap(cx, line, "OUTPUT statement (STAT-FMM-010) is not implemented", .{});
        } else if (kw(t, i, "performance")) {
            return gap(cx, line, "PERFORMANCE statement (STAT-FMM-013) is not implemented", .{});
        } else if (kw(t, i, "randstart")) {
            return gap(cx, line, "RANDSTART statement (STAT-FMM-005) is not implemented", .{});
        } else if (kw(t, i, "restrict")) {
            return gap(cx, line, "RESTRICT statement (STAT-FMM-008) is not implemented", .{});
        } else if (kw(t, i, "format")) {
            return gap(cx, line, "FORMAT statement is not implemented", .{});
        } else if (at(t, i, .name) and !kw(t, i, "x") and parser.isMidStepSkippable(t[i].text)) {
            try parser.noteUnexecuted(cx.diags, t[i..end]);
        } else if (!kw(t, i, "where")) return invalid(cx, t, i);
        i = end + 1;
    }
    // SAS 9.4 (batched run, 2026-11-28): `freq f; freq n; weight w; weight f;`
    // logs the WEIGHT message, then the FREQ message, and stops the step.
    if (weight_twice and freq_twice) try cx.diags.report(.err, 0, "Only one WEIGHT statement can be specified.", .{});
    if (freq_twice) return cx.diags.fail(error.ParseError, 0, "Only one FREQ statement can be specified.", .{});
    if (weight_twice) return cx.diags.fail(error.ParseError, 0, "Only one WEIGHT statement can be specified.", .{});
    if (!model_seen) return cx.diags.fail(error.ParseError, 0, "Invalid or missing MODEL statement.", .{});
    if (s.partial != null) return gap(cx, 0, "PARTIAL= component membership (STAT-FMM-005) is not implemented", .{});
    // p.2963: EXCLUSION=ANY equals ALL for a homogeneous mixture; NONE keeps
    // support violations, whose counting SAS shows but opensas has not
    // established.
    if (s.exclusion == .none) return gap(cx, 0, "EXCLUSION=NONE (support violations kept in the analysis) is not implemented", .{});
    // Only the last BY statement is used (p.2995).
    const pb = try bys.resolve(cx.arena, ds, cx.diags);
    const cols = try cx.arena.alloc(usize, pb.names.len);
    for (pb.names, 0..) |n, k| cols[k] = ds.indexOf(n).?;
    s.by_cols = cols;
    s.by_desc = pb.desc;
    s.notsorted = pb.notsorted;
    return s;
}

/// MODEL response = / options;  or  MODEL events/trials = / options;
/// (p.2997). Effects, response options and model options other than K= and
/// DIST= (normal, binomial, poisson) belong to STAT-FMM-003/004.
fn parseModel(cx: proc.ProcCtx, ds: *const Dataset, t: []const lex.Token, start: usize, end: usize) diag.Error!Model {
    var i = start;
    if (at(t, i, .plus)) return gap(cx, t[i].line, "MODEL + (additional components, STAT-FMM-003) is not implemented", .{});
    var m: Model = .{ .response = try numericModelVar(cx, ds, t, i) };
    i += 1;
    if (at(t, i, .slash)) {
        m.trials = try numericModelVar(cx, ds, t, i + 1);
        i += 2;
    } else if (at(t, i, .lparen)) {
        return gap(cx, t[i].line, "MODEL response options (STAT-FMM-003) are not implemented", .{});
    }
    if (!at(t, i, .eq)) return invalid(cx, t, i);
    i += 1;
    if (i < end and !at(t, i, .slash)) return gap(cx, t[i].line, "MODEL effects (STAT-FMM-003/004) are not implemented", .{});
    if (at(t, i, .slash)) {
        i += 1;
        while (i < end) {
            if (!at(t, i, .name)) return invalid(cx, t, i);
            const w = t[i].text;
            if (eq(w, "k") or eq(w, "nc") or eq(w, "ncomp")) {
                const line = t[i].line;
                const x = try number(cx, t, &i);
                if (!(x >= 1 and x == @trunc(x))) return cx.diags.fail(error.ParseError, line, "PROC FMM: K= must be a positive integer", .{});
                m.k = @intFromFloat(x);
            } else if (eq(w, "dist") or eq(w, "distribution") or eq(w, "d")) {
                if (!at(t, i + 1, .eq) or !at(t, i + 2, .name)) return invalid(cx, t, i + 1);
                const d = t[i + 2].text;
                m.dist = if (oneOf(d, &.{ "normal", "gaussian", "gauss", "norm" })) .normal else if (oneOf(d, &.{ "binomial", "bin", "b" })) .binomial else if (oneOf(d, &.{ "poisson", "poi" })) .poisson else return gap(cx, t[i + 2].line, "MODEL DIST={s} (STAT-FMM-003) is not implemented", .{d});
                i += 3;
            } else return gap(cx, t[i].line, "MODEL option {s} (STAT-FMM-003) is not implemented", .{w});
        }
    }
    if ((m.trials != null) != (m.distribution() == .binomial)) return gap(cx, t[start].line, "this response syntax and distribution combination (STAT-FMM-003) is not implemented", .{});
    return m;
}

fn numericModelVar(cx: proc.ProcCtx, ds: *const Dataset, t: []const lex.Token, i: usize) diag.Error!usize {
    const c = try column(cx, ds, t, i);
    if (ds.columns.items[c].type != .num) return gap(cx, t[i].line, "a character response (STAT-FMM-003) is not implemented", .{});
    return c;
}

pub const Reason = enum { missing_response, support, missing_frequency, small_frequency, bad_weight };
pub const Status = union(enum) {
    used: f64,
    excluded: Reason,
};

pub const Selected = struct {
    read: usize = 0,
    used: usize = 0,
    freq_read: f64 = 0,
    freq_used: f64 = 0,
    events: f64 = 0,
    trials: f64 = 0,
    by_row: ?[]const Value = null,
};

fn missingNum(v: Value) bool {
    return v.isMissing();
}

/// Row status under FREQ (p.2996), WEIGHT (p.3015), missing responses and the
/// EXCLUSION=ALL support rule (p.2963); `used` carries the integer frequency.
/// Verified by the batched SAS 9.4 run of 2026-11-28: FREQ 1.7 counts 1,
/// FREQ 0.5 or missing drops the row, WEIGHT 0, negative or missing drops
/// it, binomial rows with trials <= 0, events < 0 or events > trials and
/// Poisson rows with negative counts are support violations.
pub fn classifyRow(s: Spec, row: []const Value) error{Unverified}!Status {
    const m = s.model;
    const y = row[m.response];
    if (missingNum(y)) return .{ .excluded = .missing_response };
    if (m.trials) |c| if (missingNum(row[c])) return .{ .excluded = .missing_response };
    var f: f64 = 1;
    if (s.frequency) |c| {
        if (missingNum(row[c])) return .{ .excluded = .missing_frequency };
        f = @trunc(row[c].num);
        if (f < 1) return .{ .excluded = .small_frequency };
    }
    if (s.weight) |c| if (missingNum(row[c]) or !(row[c].num > 0)) return .{ .excluded = .bad_weight };
    switch (m.distribution()) {
        .normal => {},
        .poisson => {
            if (y.num < 0) return .{ .excluded = .support };
            if (y.num != @trunc(y.num)) return error.Unverified;
        },
        .binomial => {
            const n = row[m.trials.?].num;
            if (y.num != @trunc(y.num) or n != @trunc(n)) return error.Unverified;
            if (n <= 0 or y.num < 0 or y.num > n) return .{ .excluded = .support };
        },
    }
    return .{ .used = f };
}

pub fn select(s: Spec, rows: []const []const Value) error{Unverified}!Selected {
    var g: Selected = .{ .read = rows.len };
    for (rows) |row| {
        // "Sum of Frequencies Read" adds every integer frequency of at least
        // one, whatever else excludes the row (SAS run: 14 of 12 rows).
        if (s.frequency) |c| if (!missingNum(row[c]) and @trunc(row[c].num) >= 1) {
            g.freq_read += @trunc(row[c].num);
        };
        switch (try classifyRow(s, row)) {
            .excluded => {},
            .used => |f| {
                g.used += 1;
                g.freq_used += f;
                if (s.model.trials) |c| {
                    g.events += f * row[s.model.response].num;
                    g.trials += f * row[c].num;
                }
            },
        }
    }
    return g;
}

/// Per-BY-group selections; raises the documented BY ordering errors.
pub fn plan(cx: proc.ProcCtx, s: Spec) diag.Error![]Selected {
    const slices = try by.checkedSlices(cx.arena, s.input.ds, s.by_cols, s.by_desc, s.notsorted, cx.diags);
    const groups = try cx.arena.alloc(Selected, slices.len);
    for (slices, groups) |slice, *group| {
        group.* = select(s, slice.rows) catch return gap(cx, 0, "a non-integer count response (support rule not verified) is not implemented", .{});
        group.by_row = slice.rep;
    }
    return groups;
}

/// Labels left in a column four spaces wider than the longest label, values
/// left-aligned and padded to the widest value; the title is centred (floor).
/// Layout from the SAS 9.4 listings of this ticket and the batched run of
/// 2026-11-28 (widths 49 and 45).
fn labelTable(a: A, out: *Out, title: []const u8, rows: []const [2][]const u8) !void {
    var lw: usize = 0;
    var vw: usize = 0;
    for (rows) |r| {
        lw = @max(lw, r[0].len);
        vw = @max(vw, r[1].len);
    }
    const width = lw + 4 + vw;
    try out.appendNTimes(a, ' ', (width - title.len) / 2);
    try out.print(a, "{s}\n\n", .{title});
    for (rows) |r| {
        try out.appendSlice(a, r[0]);
        try out.appendNTimes(a, ' ', lw + 4 - r[0].len);
        try out.appendSlice(a, r[1]);
        try out.appendNTimes(a, ' ', vw - r[1].len);
        try out.append(a, '\n');
    }
}

/// "Model Information" (ODS ModelInfo), p.3019. Rows that no SAS listing
/// shows yet (a mixture without SEED=, whose clock seed is machine-specific,
/// or a single component with SEED=) are refused with error.Unverified.
pub fn renderModelInfo(a: A, out: *Out, s: Spec) error{ OutOfMemory, Unverified }!void {
    const m = s.model;
    if ((m.k > 1) != (s.seed != null)) return error.Unverified;
    const ds = s.input.ds;
    var rows: std.ArrayList([2][]const u8) = .empty;
    try rows.append(a, .{ "Data Set", s.data_name });
    if (m.trials) |c| {
        try rows.append(a, .{ "Response Variable (Events)", ds.columns.items[m.response].name });
        try rows.append(a, .{ "Response Variable (Trials)", ds.columns.items[c].name });
    } else try rows.append(a, .{ "Response Variable", ds.columns.items[m.response].name });
    if (s.weight) |c| try rows.append(a, .{ "Weight Variable", ds.columns.items[c].name });
    if (s.frequency) |c| try rows.append(a, .{ "Frequency Variable", ds.columns.items[c].name });
    try rows.append(a, .{ "Type of Model", if (m.k > 1) "Homogeneous Mixture" else "Generalized Linear (GLM)" });
    const dist = m.distribution();
    try rows.append(a, .{ "Distribution", switch (dist) {
        .normal => "Normal",
        .binomial => "Binomial",
        .poisson => "Poisson",
    } });
    try rows.append(a, .{ "Components", try std.fmt.allocPrint(a, "{d}", .{m.k}) });
    try rows.append(a, .{ "Link Function", switch (dist) {
        .normal => "Identity",
        .binomial => "Logit",
        .poisson => "Log",
    } });
    try rows.append(a, .{ "Estimation Method", "Maximum Likelihood" });
    if (s.seed) |seed| try rows.append(a, .{ "Random Number Seed", try std.fmt.allocPrint(a, "{d}", .{seed}) });
    try labelTable(a, out, "Model Information", rows.items);
}

/// "Number of Observations" (ODS NObs), p.3019: values right-aligned in a
/// column of eight, four spaces after the longest label (SAS listings).
pub fn renderNObs(a: A, out: *Out, s: Spec, g: Selected) !void {
    const Row = struct { []const u8, f64 };
    var rows: std.ArrayList(Row) = .empty;
    try rows.append(a, .{ "Number of Observations Read", @floatFromInt(g.read) });
    try rows.append(a, .{ "Number of Observations Used", @floatFromInt(g.used) });
    if (s.frequency != null) {
        try rows.append(a, .{ "Sum of Frequencies Read", g.freq_read });
        try rows.append(a, .{ "Sum of Frequencies Used", g.freq_used });
    }
    if (s.model.trials != null) {
        try rows.append(a, .{ "Number of Events", g.events });
        try rows.append(a, .{ "Number of Trials", g.trials });
    }
    var lw: usize = 0;
    for (rows.items) |r| lw = @max(lw, r[0].len);
    for (rows.items) |r| {
        const v = try std.fmt.allocPrint(a, "{d}", .{r[1]});
        try out.appendSlice(a, r[0]);
        try out.appendNTimes(a, ' ', (lw + 4 + @max(8, v.len)) - r[0].len - v.len);
        try out.print(a, "{s}\n", .{v});
    }
}

pub fn run(cx: proc.ProcCtx, out: *Out, t: []const lex.Token) diag.Error!void {
    _ = out;
    const s = try parse(cx, t);
    // SAS 9.4 (batched run, 2026-11-28): an empty input stops the step with
    // "ERROR: No observations in input data set WORK.E.DATA."
    if (s.input.ds.rows.items.len == 0) return cx.diags.fail(error.ParseError, 0, "No observations in input data set {s}.DATA.", .{s.data_name});
    _ = try plan(cx, s);
    // Every listing continues after "Number of Observations" with the
    // optimization of STAT-FMM-002, started from seed-dependent values.
    return gap(cx, 0, "maximum likelihood estimation of the mixture model (STAT-FMM-002) is not implemented", .{});
}

test {
    _ = @import("fmm_tests.zig");
}
