//! PROC FMM declarations, variable roles and observation selection,
//! SAS/STAT 15.4 physical pp.2972-2986 (PROC FMM statement), pp.2995-2997
//! (BY, FREQ, ID), p.3015 (WEIGHT) and p.3019 (Model Information, Number of
//! Observations). STAT-FMM-001 establishes the parsed specification, the
//! per-BY-group selection behind the "Number of Observations" table and the
//! renderers for the two estimation-independent tables.
//!
//! The homogeneous binomial model without effects (K=1 or 2, the shape of
//! the ticket's originals) is estimated by `fmm_fit.zig` and listed in the
//! SAS 9.4 layout when NOITPRINT is given. The default listing also carries
//! the "Iteration History" of SAS's dual quasi-Newton optimizer, whose line
//! search is undocumented and not reproduced: that listing is a D-009 gap
//! (rc 2) raised before any text, as is every other unverified path.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const parser = @import("../parser.zig");
const lex = @import("../lexer.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Value = @import("../value.zig").Value;
const by = @import("by_groups.zig");
const fit_ = @import("fmm_fit.zig");
const polychoric = @import("corr_polychoric.zig");
const format = @import("../format.zig");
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
    /// The DATA= member itself has no rows (as opposed to rows that options
    /// or the selection rules remove).
    raw_empty: bool = false,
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
    plots_none: bool = false,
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
    // SAS 9.4: "The variable g in the FREQ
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
        // SAS 9.4 for EXCLUSION=foo:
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
            i += 2;
            if (name != null) {
                // SAS 9.4 probe D3: `data=a data=b` keeps the
                // first and logs "WARNING: Ignoring second data set reference."
                try cx.diags.report(.warning, t[i - 2].line, "Ignoring second data set reference.", .{});
                if (at(t, i, .name)) i += 1;
                if (at(t, i, .dot) and at(t, i + 1, .name)) i += 2;
                if (at(t, i, .lparen)) i = proc.skipParen(t, i);
                continue;
            }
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
            // SAS 9.4: NAMELEN=10 gives "The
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
        } else if (oneOf(word, &.{ "plots", "plot" }) and proc.plotsNone(t, i) != null) {
            // SAS 9.4 run: PLOTS=NONE draws no graph and changes no table;
            // with ODS Graphics off it says nothing.
            s.plots_none = true;
            i = proc.plotsNone(t, i).?;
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
    s.raw_empty = raw.rows.items.len == 0;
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
    // SAS 9.4: `freq f; freq n; weight w; weight f;`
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
/// Verified by the batched SAS 9.4 run: FREQ 1.7 counts 1,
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
            // SAS 9.4 probe N1: non-integer events and trials
            // are used as they are (log C(n, y) by lgamma).
            const n = row[m.trials.?].num;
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
/// Layout from the SAS 9.4 listings of this ticket and the batched run
/// (widths 49 and 45).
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

/// "Model Information" (ODS ModelInfo), p.3019.
pub fn renderModelInfo(a: A, out: *Out, s: Spec) error{ OutOfMemory, Unverified }!void {
    const m = s.model;
    // SAS 9.4 probes: the seed row appears exactly when SEED= is
    // given (K=1 and K=2); maximum likelihood draws no random numbers.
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

/// "Optimization Information" (ODS OptInfo), p.3020. "Number of Threads" is
/// opensas's truthful single thread (SAS prints its machine's count).
pub fn renderOptInfo(a: A, out: *Out, k: usize) !void {
    var rows: std.ArrayList([2][]const u8) = .empty;
    try rows.append(a, .{ "Optimization Technique", "Dual Quasi-Newton" });
    try rows.append(a, .{ "Parameters in Optimization", try std.fmt.allocPrint(a, "{d}", .{2 * k - 1}) });
    try rows.append(a, .{ "Mean Function Parameters", try std.fmt.allocPrint(a, "{d}", .{k}) });
    try rows.append(a, .{ "Scale Parameters", "0" });
    if (k > 1) try rows.append(a, .{ "Mixing Prob Parameters", try std.fmt.allocPrint(a, "{d}", .{k - 1}) });
    try rows.append(a, .{ "Number of Threads", "1" });
    try labelTable(a, out, "Optimization Information", rows.items);
}

/// Estimates, standard errors and probabilities: four decimals, five below
/// 0.1 (four significant digits), as every SAS 9.4 FMM listing seen shows
/// (-2.2316, 0.09695, -0.04731, 0.06513). Other magnitudes are unverified.
fn est(a: A, v: f64) error{ OutOfMemory, Unverified }![]const u8 {
    const m = @abs(v);
    if (!(m < 100) or m < 0.01) return error.Unverified;
    return if (m >= 0.1) std.fmt.allocPrint(a, "{d:.4}", .{v}) else std.fmt.allocPrint(a, "{d:.5}", .{v});
}
fn pval(a: A, p: f64) ![]const u8 {
    return std.mem.trim(u8, try format.apply(a, .{ .num = p }, "pvalue6.4"), " ");
}
fn pad(a: A, out: *Out, text: []const u8, width: usize) !void {
    if (text.len < width) try out.appendNTimes(a, ' ', width - text.len);
    try out.appendSlice(a, text);
}

/// "Fit Statistics" (ODS FitStatistics), p.3020: one decimal when the
/// largest statistic is in [100,1000), four when it is in [10,100) (SAS 9.4
/// listings of the yeast, H and G probes); other magnitudes are unverified.
pub fn renderFitStats(a: A, out: *Out, r: fit_.Fit, n: f64) error{ OutOfMemory, Unverified }!void {
    const p: f64 = @floatFromInt(r.nparm);
    if (!(n - p - 1 > 0)) return error.Unverified;
    const vals = [_]f64{ r.m2ll, r.m2ll + 2 * p, r.m2ll + 2 * p * n / (n - p - 1), r.m2ll + p * @log(n), r.pearson };
    const labels = [_][]const u8{ "-2 Log Likelihood", "AIC  (Smaller is Better)", "AICC (Smaller is Better)", "BIC  (Smaller is Better)", "Pearson Statistic" };
    var big: f64 = 0;
    for (vals) |v| big = @max(big, @abs(v));
    const dec: usize = if (big >= 100 and big < 1000) 1 else if (big >= 10 and big < 100) 4 else return error.Unverified;
    const Row = struct { []const u8, []const u8 };
    var rows: std.ArrayList(Row) = .empty;
    for (labels, vals) |l, v| try rows.append(a, .{ l, try std.fmt.allocPrint(a, "{d:.[1]}", .{ v, dec }) });
    if (r.k > 1) {
        try rows.append(a, .{ "Effective Parameters", try std.fmt.allocPrint(a, "{d}", .{r.nparm}) });
        try rows.append(a, .{ "Effective Components", try std.fmt.allocPrint(a, "{d}", .{r.k}) });
    }
    try out.appendSlice(a, "           Fit Statistics\n\n");
    for (rows.items) |row| {
        try out.appendSlice(a, row[0]);
        try out.appendNTimes(a, ' ', 28 - row[0].len);
        try pad(a, out, row[1], 8);
        try out.append(a, '\n');
    }
}

/// "Parameter Estimates for Binomial Model" (ODS ParameterEstimates) and,
/// for a mixture, "Parameter Estimates for Mixing Probabilities" (ODS
/// MixingProbs), p.3021; column layout copied from the SAS 9.4 listings.
pub fn renderEstimates(a: A, out: *Out, r: fit_.Fit) error{ OutOfMemory, Unverified }!void {
    const Cells = struct { est: []const u8, se: []const u8, z: []const u8, p: []const u8 };
    const wald = struct {
        fn cells(al: A, x: f64, v: f64) error{ OutOfMemory, Unverified }!Cells {
            const se = @sqrt(v);
            const z = x / se;
            return .{ .est = try est(al, x), .se = try est(al, se), .z = try std.fmt.allocPrint(al, "{d:.2}", .{z}), .p = try pval(al, 2 * polychoric.normalTail(@abs(z))) };
        }
    };
    if (r.k == 1) {
        const c = try wald.cells(a, r.x[0], r.cov[0][0]);
        try out.appendSlice(a, "               Parameter Estimates for Binomial Model\n \n" ++
            "                                                             Inverse\n" ++
            "                         Standard                             Linked\n" ++
            "Effect       Estimate       Error    z Value    Pr > |z|    Estimate\n\n");
        try out.appendSlice(a, "Intercept");
        try pad(a, out, c.est, 12);
        try pad(a, out, c.se, 12);
        try pad(a, out, c.z, 11);
        try pad(a, out, c.p, 12);
        try pad(a, out, try est(a, fit_.inverseLink(r.x[0])), 12);
        try out.append(a, '\n');
        return;
    }
    try out.appendSlice(a, "                        Parameter Estimates for Binomial Model\n \n" ++
        "                                                                              Inverse\n" ++
        "                                          Standard                             Linked\n" ++
        "   Component    Parameter     Estimate       Error    z Value    Pr > |z|    Estimate\n\n");
    for (0..r.k) |j| {
        const c = try wald.cells(a, r.x[j], r.cov[j][j]);
        try pad(a, out, try std.fmt.allocPrint(a, "{d}", .{j + 1}), 12);
        try out.appendSlice(a, "    Intercept");
        try pad(a, out, c.est, 13);
        try pad(a, out, c.se, 12);
        try pad(a, out, c.z, 11);
        try pad(a, out, c.p, 12);
        try pad(a, out, try est(a, fit_.inverseLink(r.x[j])), 12);
        try out.append(a, '\n');
    }
    try out.appendSlice(a, "\n\n               Parameter Estimates for Mixing Probabilities\n \n" ++
        "                            -----------------Linked Scale-----------------\n" ++
        "                  Mixing                   Standard\n" ++
        "Component    Probability    Logit(Prob)       Error    z Value    Pr > |z|\n\n");
    const w = fit_.inverseLink(r.x[2]);
    const c = try wald.cells(a, r.x[2], r.cov[2][2]);
    try out.appendSlice(a, "        1");
    try pad(a, out, try est(a, w), 15);
    try pad(a, out, c.est, 15);
    try pad(a, out, c.se, 12);
    try pad(a, out, c.z, 11);
    try pad(a, out, c.p, 12);
    try out.appendSlice(a, "\n        2");
    try pad(a, out, try est(a, 1 - w), 15);
    try pad(a, out, try est(a, -r.x[2]), 15);
    try out.appendNTimes(a, ' ', 35);
    try out.append(a, '\n');
}

/// The first option of the PROC statement whose effect on the estimation
/// listing is not verified, if any.
fn unverifiedOption(s: Spec) ?[]const u8 {
    if (s.itdetails) return "ITDETAILS";
    if (s.componentinfo) return "COMPONENTINFO";
    if (s.corr) return "CORR";
    if (s.cov) return "COV";
    if (s.covi) return "COVI";
    if (s.fitdetails) return "FITDETAILS";
    if (s.plots) return "PLOTS= (ODS graphics, STAT-FMM-012)";
    if (s.parmstyle == .effect) return "PARMSTYLE=EFFECT";
    if (s.technique != .quanew) return "TECHNIQUE=";
    if (s.absconv != null or s.absfconv != 0 or s.absgconv != 1e-5 or s.fconv != null or s.fconv2 != null or s.gconv != 1e-8) return "convergence criteria";
    if (s.maxiter != null or s.maxfunc != null or s.maxtime != null or s.miniter != 0) return "iteration limits";
    if (s.invalidlogl != -1e20 or s.singchol != null or s.singres != null or s.singular != null or s.zeroprob != null) return "singularity tolerances";
    return null;
}

/// FMM listing per BY group: Model Information, Number of Observations,
/// Optimization Information, the convergence status, Fit Statistics and the
/// Wald tables (layout of the SAS 9.4 reference and probe listings).
///
/// The "Iteration History" (on unless NOITPRINT) is not reproduced: SAS's
/// dual quasi-Newton line search is undocumented, so the default listing is a
/// D-009 gap before anything is printed; with NOITPRINT the listing is the
/// SAS one.
pub fn run(cx: proc.ProcCtx, out: *Out, t: []const lex.Token) diag.Error!void {
    const s = try parse(cx, t);
    // SAS 9.4: an empty input stops the step with
    // "ERROR: No observations in input data set WORK.E.DATA."
    // An input that options leave empty (`(obs=0)`) is "No valid
    // observations present." instead, see below.
    if (s.raw_empty) return cx.diags.fail(error.ParseError, 0, "No observations in input data set {s}.DATA.", .{s.data_name});
    const groups = try plan(cx, s);
    const m = s.model;
    if (m.distribution() != .binomial) return gap(cx, 0, "maximum likelihood estimation for DIST={s} (STAT-FMM-002/006) is not implemented", .{@tagName(m.distribution())});
    if (m.k > fit_.max_k) return gap(cx, 0, "starting values for K={d} components (STAT-FMM-002/008) are not implemented", .{m.k});
    // SAS 9.4 probes W1-W8: a weight multiplies each component
    // log likelihood inside the mixture (p.3008), verified for K=2. For K=1
    // SAS starts the weighted fit elsewhere (iteration 0 at logit(events/
    // trials) without the offset) and its convergence line then varies
    // (ABSGCONV in W1/W4/W6, GCONV in W5/W7) with the undocumented line
    // search; the same variable in FREQ and WEIGHT gives a -2 Log
    // Likelihood no documented formula reproduces (W5).
    if (s.weight) |wc| {
        if (m.k == 1) return gap(cx, 0, "the convergence status of a weighted single-component fit (optimizer path undocumented; STAT-FMM-002) is not reproduced", .{});
        if (s.frequency == wc) return gap(cx, 0, "the same variable in the FREQ and WEIGHT statements (log likelihood constant not established) is not implemented", .{});
    }
    if (unverifiedOption(s)) |o| return gap(cx, 0, "{s} with maximum likelihood estimation is not implemented", .{o});
    if (!s.noitprint and !s.noprint) return gap(cx, 0, "the Iteration History of SAS's dual quasi-Newton optimizer (line search undocumented; STAT-FMM-002) is not reproduced; NOITPRINT suppresses it", .{});
    const a = cx.arena;
    const slices = try by.checkedSlices(a, s.input.ds, s.by_cols, s.by_desc, s.notsorted, cx.diags);
    var body: Out = .empty;
    for (slices, groups) |slice, g| {
        if (g.used == 0) {
            // SAS 9.4 probes X1-X3: earlier BY groups keep their
            // listing; the empty group stops the step.
            try out.appendSlice(a, body.items);
            try cx.diags.report(.err, 0, "No valid observations present.", .{});
            try cx.diags.report(.err, 0, "Aborting calculations because of problems with input data.", .{});
            if (s.by_cols.len > 0) try by.reportNote(a, cx.diags, s.input.ds, g.by_row.?, s.by_cols);
            return error.ParseError;
        }
        var data: std.ArrayList(fit_.Obs) = .empty;
        for (slice.rows) |row| switch (classifyRow(s, row) catch unreachable) {
            .excluded => {},
            .used => |f| {
                const y = row[m.response].num;
                const n = row[m.trials.?].num;
                const w = if (s.weight) |wc| row[wc].num else 1;
                try data.append(a, .{ .y = y, .n = n, .f = f, .w = w, .lc = fit_.logChoose(n, y) });
            },
        };
        const r = fit_.fit(m.k, data.items, g.events, g.trials, g.freq_used) catch |e| return switch (e) {
            error.OutOfMemory => error.OutOfMemory,
            error.Boundary => gap(cx, 0, "a BY group whose estimates or data lie on the parameter boundary is not implemented", .{}),
            else => gap(cx, 0, "the optimization did not converge (failure listing not implemented)", .{}),
        };
        if (s.noprint) continue;
        if (s.by_cols.len > 0) {
            var tmp: Out = .empty;
            try by.appendLine(a, &tmp, s.input.ds, g.by_row.?, s.by_cols);
            const text = std.mem.trim(u8, tmp.items, " \n");
            try body.print(a, "\n{s}\n", .{text});
        }
        try body.appendSlice(a, "\nThe FMM Procedure\n\n");
        renderModelInfo(a, &body, s) catch |e| return unverified(cx, e, "this Model Information table");
        try body.appendSlice(a, "\n\n");
        try renderNObs(a, &body, s, g);
        try body.appendSlice(a, "\n\n");
        try renderOptInfo(a, &body, m.k);
        try body.appendSlice(a, "\n         Convergence criterion (GCONV=1E-8) satisfied.          \n\n\n");
        renderFitStats(a, &body, r, g.freq_used) catch |e| return unverified(cx, e, "Fit Statistics of this magnitude");
        try body.appendSlice(a, "\n\n");
        renderEstimates(a, &body, r) catch |e| return unverified(cx, e, "estimates of this magnitude");
    }
    try out.appendSlice(a, body.items);
    // For events/trials data (the only fit here, and
    // without regressors): a mixture draws the density plot by default, a
    // single component draws none.
    if (!s.noprint and !s.plots_none and m.k >= 2 and cx.graphsOn()) try proc.missingDefaultGraphNamed(cx, 0, &.{"DensityPlot"}, "PROC FMM: the default density plot under ODS GRAPHICS ON is not implemented; use PLOTS=NONE or ODS GRAPHICS OFF", .{});
}

fn unverified(cx: proc.ProcCtx, e: error{ OutOfMemory, Unverified }, comptime what: []const u8) diag.Error {
    return switch (e) {
        error.OutOfMemory => error.OutOfMemory,
        error.Unverified => gap(cx, 0, "the listing layout of " ++ what ++ " is not verified", .{}),
    };
}

test {
    _ = @import("fmm_tests.zig");
    _ = @import("fmm_fit.zig");
}
