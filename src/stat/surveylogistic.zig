//! PROC SURVEYLOGISTIC declarations, variable roles, observation selection and
//! the default listing of a binary logit model with continuous covariates
//! under Taylor-series (linearization) variance estimation, SAS/STAT 15.4
//! physical pp.9786-9790, 9803-9840 and 9843-9857: Model Information,
//! Variance Estimation, observation counts and weights, Response Profile,
//! convergence, fit statistics, global tests (first-order Rao-Scott
//! likelihood ratio, score, Wald), parameter estimates with t tests, odds
//! ratios and association statistics. Every other documented feature is a
//! D-009 gap (rc 2) raised before any listing text exists.
//! ponytail: the design reuses surveyfreq_design (valid-observation rules,
//! PSUs nested in strata); STAT-COMMON-016 owns unifying the survey kernels.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const parser = @import("../parser.zig");
const lex = @import("../lexer.zig");
const format = @import("../format.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Value = @import("../value.zig").Value;
const by = @import("by_groups.zig");
const lists = @import("variable_lists.zig");
const kernel = @import("logistic_fit.zig");
const reg = @import("reg_fit.zig");
pub const design = @import("surveyfreq_design.zig");
const A = std.mem.Allocator;
const eq = std.ascii.eqlIgnoreCase;
const Out = std.ArrayList(u8);

pub const Event = union(enum) {
    /// Default: the lowest Ordered Value is modeled.
    first,
    descending,
    /// EVENT='formatted value'.
    value: []const u8,
};

pub const Spec = struct {
    input: proc.ProcInput,
    data_name: []const u8 = "",
    roles: design.Roles = .{},
    alpha: f64 = 0.05,
    response: ?usize = null,
    event: Event = .first,
    covariates: []const usize = &.{},
    model_line: usize = 0,
    by_cols: []const usize = &.{},
    noprint: bool = false,
    freq: ?usize = null,
    by_desc: []const bool = &.{},
    notsorted: bool = false,
    /// NOMCAR (p.9806): observations with missing MODEL values stay in the
    /// variance design as the out-of-domain part.
    nomcar: bool = false,
    /// NOSORT (p.9806): accepted when the data are grouped by STRATA and
    /// CLUSTER, where it cannot change the result.
    nosort: bool = false,
    /// REPWEIGHTS variables (p.9834) and JKCOEFS= (one value for every
    /// replicate); VARMETHOD=JACKKNIFE is the default with replicate weights.
    repweights: []const usize = &.{},
    jkcoef: ?f64 = null,
    repweights_line: usize = 0,
    varmethod: enum { default, taylor, jackknife } = .default,
    /// REPWEIGHTS without WEIGHT: the analysis weight is the average of the
    /// replicate weights, carried as a virtual column at `roles.weight`.
    avg_weight: bool = false,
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
    return cx.diags.fail(error.ParseError, lineOf(t, i), "PROC SURVEYLOGISTIC: invalid statement or token {s}", .{if (i < t.len) t[i].text else "<end>"});
}
fn gap(cx: proc.ProcCtx, line: usize, comptime text: []const u8, args: anytype) diag.Error {
    return proc.failGap(cx.diags, line, "PROC SURVEYLOGISTIC: " ++ text, args);
}
fn oneOf(name: []const u8, list: []const []const u8) bool {
    for (list) |v| if (eq(name, v)) return true;
    return false;
}
fn number(cx: proc.ProcCtx, t: []const lex.Token, i: *usize) diag.Error!f64 {
    if (!at(t, i.*, .number)) return invalid(cx, t, i.*);
    const x = std.fmt.parseFloat(f64, t[i.*].text) catch return invalid(cx, t, i.*);
    i.* += 1;
    return x;
}
fn column(cx: proc.ProcCtx, ds: *const Dataset, t: []const lex.Token, i: usize) diag.Error!usize {
    if (!at(t, i, .name)) return invalid(cx, t, i);
    return ds.indexOf(t[i].text) orelse cx.diags.fail(error.ParseError, t[i].line, "Variable {s} not found.", .{t[i].text});
}
fn roleColumns(cx: proc.ProcCtx, ds: *const Dataset, t: []const lex.Token, start: usize, end: usize, what: []const u8) diag.Error![]const usize {
    var cols: std.ArrayList(usize) = .empty;
    var j = start;
    while (j < end) {
        if (at(t, j, .slash)) return gap(cx, t[j].line, "{s} statement options are not implemented", .{what});
        const line = t[j].line;
        const names = try lists.next(cx.arena, ds, t[0..end], &j, cx.diags);
        for (names) |n| try cols.append(cx.arena, ds.indexOf(n) orelse return cx.diags.fail(error.ParseError, line, "Variable {s} not found.", .{n}));
    }
    if (cols.items.len == 0) return invalid(cx, t, end);
    return cols.items;
}

/// Documented MODEL options (Table 120.6) owned by later SURVEYLOGISTIC tickets.
const later_model_options = [_][]const u8{ "absfconv", "fconv", "gconv", "xconv", "maxiter", "maxstep", "ridging", "singular", "corrb", "covb", "clodds", "clparm", "df", "expb", "itprint", "noint", "nodummyprint", "noodds", "offset", "parmlabel", "rsquare", "stb", "chisq", "alpha", "orpvalue", "rsq", "influence", "lackfit", "aggregate", "scale", "ctable", "pprob", "outroc", "roceps", "fast", "selection", "include", "start", "stop", "best", "sequential", "slentry", "slstay", "details" };

fn parseModel(cx: proc.ProcCtx, s: *Spec, ds: *const Dataset, t: []const lex.Token, start: usize, end: usize) diag.Error!void {
    var i = start;
    s.model_line = t[i].line;
    const response = try column(cx, ds, t, i);
    i += 1;
    if (at(t, i, .slash)) return gap(cx, t[i].line, "events/trials MODEL syntax is not implemented", .{});
    if (at(t, i, .lparen)) {
        i += 1;
        while (!at(t, i, .rparen)) {
            if (i >= end or !at(t, i, .name)) return invalid(cx, t, i);
            const o = t[i].text;
            if (oneOf(o, &.{ "descending", "desc" })) {
                if (s.event != .first) return cx.diags.fail(error.ParseError, t[i].line, "PROC SURVEYLOGISTIC: only one of the EVENT= and DESCENDING response options can be specified", .{});
                s.event = .descending;
                i += 1;
            } else if (eq(o, "event") and at(t, i + 1, .eq)) {
                if (s.event != .first) return cx.diags.fail(error.ParseError, t[i].line, "PROC SURVEYLOGISTIC: only one of the EVENT= and DESCENDING response options can be specified", .{});
                if (at(t, i + 2, .string) or at(t, i + 2, .number)) {
                    s.event = .{ .value = std.mem.trim(u8, t[i + 2].text, " ") };
                } else if (at(t, i + 2, .name) and oneOf(t[i + 2].text, &.{ "first", "last" })) {
                    return gap(cx, t[i].line, "EVENT={s} is not implemented", .{t[i + 2].text});
                } else return invalid(cx, t, i + 2);
                i += 3;
            } else if (eq(o, "order") and at(t, i + 1, .eq)) {
                if (!at(t, i + 2, .name)) return invalid(cx, t, i + 2);
                const v = t[i + 2].text;
                // Numeric unformatted responses order alike under both.
                if (!oneOf(v, &.{ "internal", "formatted" })) {
                    if (oneOf(v, &.{ "data", "freq" })) return gap(cx, t[i].line, "response option ORDER={s} is not implemented", .{v});
                    return invalid(cx, t, i + 2);
                }
                i += 3;
            } else if (oneOf(o, &.{ "reference", "ref" })) {
                return gap(cx, t[i].line, "response option {s}= is not implemented", .{o});
            } else return invalid(cx, t, i);
        }
        i += 1;
    }
    if (!at(t, i, .eq)) return invalid(cx, t, i);
    i += 1;
    var covs: std.ArrayList(usize) = .empty;
    while (i < end and !at(t, i, .slash)) {
        if (!at(t, i, .name)) {
            if (at(t, i, .star) or at(t, i, .pipe) or at(t, i, .at) or at(t, i, .lparen))
                return gap(cx, t[i].line, "interaction, nested and constructed MODEL effects are not implemented", .{});
            return invalid(cx, t, i);
        }
        if (at(t, i + 1, .minus) or at(t, i + 1, .colon) or at(t, i + 1, .star) or at(t, i + 1, .pipe) or at(t, i + 1, .at) or at(t, i + 1, .lparen))
            return gap(cx, t[i].line, "variable lists and interaction, nested or constructed MODEL effects are not implemented", .{});
        const c = try column(cx, ds, t, i);
        if (ds.columns.items[c].type != .num) return gap(cx, t[i].line, "character MODEL effects (CLASS variables) are not implemented", .{});
        try covs.append(cx.arena, c);
        i += 1;
    }
    if (at(t, i, .slash)) {
        i += 1;
        if (i == end) return invalid(cx, t, i);
        while (i < end) {
            if (!at(t, i, .name)) return invalid(cx, t, i);
            const o = t[i].text;
            const valued = at(t, i + 1, .eq);
            const value = if (valued and at(t, i + 2, .name)) t[i + 2].text else "";
            if (oneOf(o, &.{ "link", "l" }) and valued) {
                if (!oneOf(value, &.{ "logit", "logistic" })) {
                    if (oneOf(value, &.{ "probit", "normit", "cloglog", "cll", "glogit", "complementary" })) return gap(cx, t[i].line, "LINK={s} is not implemented", .{value});
                    return invalid(cx, t, i + 2);
                }
                i += 3;
            } else if (oneOf(o, &.{ "technique", "tech" }) and valued) {
                if (!oneOf(value, &.{ "fisher", "fisherscoring" })) {
                    if (oneOf(value, &.{ "newton", "nr", "newtonraphson" })) return gap(cx, t[i].line, "TECHNIQUE={s} is not implemented", .{value});
                    return invalid(cx, t, i + 2);
                }
                i += 3;
            } else if (eq(o, "vadjust") and valued) {
                if (!eq(value, "df")) {
                    if (oneOf(value, &.{ "morel", "none" })) return gap(cx, t[i].line, "VADJUST={s} is not implemented", .{value});
                    return invalid(cx, t, i + 2);
                }
                i += 3;
            } else if (oneOf(o, &later_model_options)) {
                return gap(cx, t[i].line, "MODEL option {s} is not implemented", .{o});
            } else return invalid(cx, t, i);
        }
    }
    s.response = response;
    s.covariates = covs.items;
}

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
            if (at(t, i, .lparen)) return gap(cx, t[i].line, "data set options on DATA= are not implemented", .{});
        } else if (eq(word, "missing") and !valued) {
            s.roles.missing = true;
            i += 1;
        } else if (eq(word, "alpha") and valued) {
            i += 2;
            const x = try number(cx, t, &i);
            if (!(x > 0 and x < 1)) return cx.diags.fail(error.ParseError, t[i - 1].line, "PROC SURVEYLOGISTIC: ALPHA= must be between 0 and 1", .{});
            s.alpha = x;
        } else if (eq(word, "noprint") and !valued) {
            s.noprint = true;
            i += 1;
        } else if (eq(word, "nomcar") and !valued) {
            s.nomcar = true;
            i += 1;
        } else if (eq(word, "nosort") and !valued) {
            s.nosort = true;
            i += 1;
        } else if (eq(word, "namelen") and valued) {
            // Effect names longer than n are truncated (p.9806); every name
            // this listing prints fits in 20 or the layout gap fires first.
            i += 2;
            const x = try number(cx, t, &i);
            if (!(x >= 20 and x <= 200 and x == @trunc(x))) return gap(cx, t[i - 1].line, "NAMELEN= values outside 20 to 200 are not verified", .{});
        } else if (oneOf(word, &.{ "nomcar", "nosort", "namelen", "inest", "noprint", "plots", "plot", "ordinal" })) {
            return gap(cx, t[i].line, "option {s} is not implemented", .{word});
        } else if (eq(word, "order") and valued) {
            if (!at(t, i + 2, .name)) return invalid(cx, t, i + 2);
            const v = t[i + 2].text;
            if (oneOf(v, &.{ "data", "freq" })) return gap(cx, t[i].line, "ORDER={s} is not implemented", .{v});
            // CLASS ordering only; numeric unformatted variables order alike.
            if (!oneOf(v, &.{ "internal", "formatted" })) return invalid(cx, t, i + 2);
            i += 3;
        } else if (eq(word, "varmethod") and valued) {
            if (!at(t, i + 2, .name)) return invalid(cx, t, i + 2);
            const v = t[i + 2].text;
            if (oneOf(v, &.{ "brr", "bootstrap" })) return gap(cx, t[i].line, "VARMETHOD={s} is not implemented", .{v});
            if (oneOf(v, &.{ "jackknife", "jk" })) {
                s.varmethod = .jackknife;
            } else if (eq(v, "taylor")) {
                s.varmethod = .taylor;
            } else return invalid(cx, t, i + 2);
            i += 3;
            if (at(t, i, .lparen)) return gap(cx, t[i].line, "VARMETHOD= method options are not implemented", .{});
        } else if (oneOf(word, &.{ "rate", "r", "total", "n" }) and valued) {
            const is_rate = eq(word[0..1], "r");
            if (s.roles.fpc != .none) return cx.diags.fail(error.ParseError, t[i].line, "PROC SURVEYLOGISTIC: only one of the RATE= and TOTAL= options can be specified", .{});
            if (at(t, i + 2, .name)) return gap(cx, t[i].line, "{s}=SAS-data-set (stratum-level values) is not implemented", .{word});
            i += 2;
            const x = try number(cx, t, &i);
            if (is_rate) {
                if (!(x > 0 and x <= 100)) return cx.diags.fail(error.ParseError, t[i - 1].line, "PROC SURVEYLOGISTIC: RATE= must be a positive number not above 100", .{});
                s.roles.fpc = .{ .rate = if (x == 1) 1 else if (x > 1) x / 100 else x };
            } else {
                if (!(x > 0)) return cx.diags.fail(error.ParseError, t[i - 1].line, "PROC SURVEYLOGISTIC: TOTAL= must be a positive number", .{});
                s.roles.fpc = .{ .total = x };
            }
        } else return invalid(cx, t, i);
    }
    if (!at(t, i, .semicolon)) return invalid(cx, t, i);
    const raw = (if (name) |n| cx.lib.find(n) else proc.lastDataset(cx.lib)) orelse return cx.diags.fail(error.ParseError, 0, "PROC SURVEYLOGISTIC: input dataset not found", .{});
    var folded: std.ArrayList(lex.Token) = .empty;
    if (qualified) |q| {
        try folded.appendSlice(cx.arena, t[0..q]);
        try folded.append(cx.arena, .{ .tag = .name, .text = name.?, .line = t[q].line });
        try folded.appendSlice(cx.arena, t[q + 3 ..]);
    }
    s.input = try proc.procInputObs(cx.arena, raw, if (qualified != null) folded.items else t, cx.diags);
    s.data_name = raw.name;
    const ds = s.input.ds;
    var bys: by.Statements = .{};
    var model_seen = false;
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
        if (kw(t, i, "model")) {
            // Only one MODEL statement is allowed (p.9790).
            if (model_seen) return cx.diags.fail(error.ParseError, t[i].line, "PROC SURVEYLOGISTIC: only one MODEL statement is allowed", .{});
            model_seen = true;
            try parseModel(cx, &s, ds, t, i + 1, end);
        } else if (kw(t, i, "weight")) {
            if (end != i + 2) return invalid(cx, t, i + 2);
            // Only the first WEIGHT statement is used; the rest are ignored (p.9827).
            if (weight_seen) {
                i = end + 1;
                continue;
            }
            weight_seen = true;
            const c = try column(cx, ds, t, i + 1);
            if (ds.columns.items[c].type != .num) return cx.diags.fail(error.ParseError, t[i].line, "PROC SURVEYLOGISTIC: WEIGHT variable {s} must be numeric", .{t[i + 1].text});
            s.roles.weight = c;
        } else if (kw(t, i, "freq")) {
            if (s.freq != null) return cx.diags.fail(error.ParseError, t[i].line, "PROC SURVEYLOGISTIC: only one FREQ statement is allowed", .{});
            if (end != i + 2) return invalid(cx, t, i + 2);
            const c = try column(cx, ds, t, i + 1);
            if (ds.columns.items[c].type != .num) return cx.diags.fail(error.ParseError, t[i].line, "PROC SURVEYLOGISTIC: FREQ variable {s} must be numeric", .{t[i + 1].text});
            s.freq = c;
        } else if (kw(t, i, "strata") or kw(t, i, "stratum")) {
            // Several STRATA statements accumulate (SAS 9.4 run).
            s.roles.strata = try std.mem.concat(cx.arena, usize, &.{ s.roles.strata, try roleColumns(cx, ds, t, i + 1, end, "STRATA") });
        } else if (kw(t, i, "cluster") or kw(t, i, "clusters")) {
            // Several CLUSTER statements accumulate (SAS 9.4 run).
            s.roles.clusters = try std.mem.concat(cx.arena, usize, &.{ s.roles.clusters, try roleColumns(cx, ds, t, i + 1, end, "CLUSTER") });
        } else if (kw(t, i, "by")) {
            var j = i;
            try bys.read(cx.arena, t, &j);
        } else if (kw(t, i, "repweights") or kw(t, i, "repweight")) {
            if (s.repweights.len > 0) return gap(cx, t[i].line, "several REPWEIGHTS statements are not implemented", .{});
            s.repweights_line = t[i].line;
            var stop = i + 1;
            while (stop < end and !at(t, stop, .slash)) stop += 1;
            s.repweights = try roleColumns(cx, ds, t, i + 1, stop, "REPWEIGHTS");
            for (s.repweights) |c| if (ds.columns.items[c].type != .num) return gap(cx, t[i].line, "character REPWEIGHTS variables are not verified", .{});
            if (stop < end) {
                var j = stop + 1;
                if (!(kw(t, j, "jkcoefs") or kw(t, j, "jkcoef")) or !at(t, j + 1, .eq) or !at(t, j + 2, .number) or j + 3 != end)
                    return gap(cx, t[i].line, "REPWEIGHTS options other than one JKCOEFS= value are not implemented", .{});
                j += 2;
                const x = try number(cx, t, &j);
                if (!(x > 0)) return gap(cx, t[i].line, "JKCOEFS= values that are not positive are not verified", .{});
                s.jkcoef = x;
            }
        } else if (oneOf(t[i].text, &.{ "class", "domain", "contrast", "effect", "estimate", "lsmeans", "lsmestimate", "output", "slice", "store", "test", "units", "format" }) and at(t, i, .name)) {
            return gap(cx, t[i].line, "{s} statement is not implemented", .{t[i].text});
        } else if (at(t, i, .name) and !kw(t, i, "x") and parser.isMidStepSkippable(t[i].text)) {
            try parser.noteUnexecuted(cx.diags, t[i..end]);
        } else if (!kw(t, i, "where")) {
            if (at(t, i + 1, .colon) or at(t, i, .string)) return gap(cx, t[i].line, "labeled TEST statements are not implemented", .{});
            return invalid(cx, t, i);
        }
        i = end + 1;
    }
    // The PROC SURVEYLOGISTIC and MODEL statements are required (p.9790).
    if (!model_seen) return cx.diags.fail(error.ParseError, 0, "PROC SURVEYLOGISTIC: a MODEL statement is required", .{});
    const pb = try bys.resolve(cx.arena, ds, cx.diags);
    const cols = try cx.arena.alloc(usize, pb.names.len);
    for (pb.names, 0..) |n, k| cols[k] = ds.indexOf(n).?;
    s.by_cols = cols;
    s.by_desc = pb.desc;
    s.notsorted = pb.notsorted;
    return s;
}

pub const Level = struct { value: f64, count: usize, weight: f64 };

/// Everything the listing shows, computed before any text exists.
pub const Result = struct {
    d: design.Design,
    levels: [2]Level,
    /// Index into `levels` of the modeled event (Ordered Value - 1 ordering).
    event: usize,
    n: usize,
    p: usize,
    coefficients: []const f64,
    /// Design (sandwich) covariance, p x p.
    covariance: []const f64,
    neg2ll: f64,
    neg2ll_null: f64,
    sum_weights: f64,
    /// Design degrees of freedom f.
    df: usize,
    lr_f: f64,
    correction: f64,
    score_f: f64,
    wald_f: f64,
    assoc: kernel.WeightedAssociation,
    /// Observations read (before any exclusion) and sum of valid weights read.
    read: usize = 0,
    sum_weights_read: f64 = 0,
    /// Exclusions reported by the listing notes (p.9839).
    missing_model: usize = 0,
    nonpositive_weight: usize = 0,
    /// Rao-Scott correction applies only with STRATA or CLUSTER (p.9854).
    rao_scott: bool = true,
    /// Sum of frequencies used (n without FREQ) and read.
    freq_total: f64 = 0,
    freq_read: f64 = 0,
};

fn invert(a: A, m: []const f64, p: usize) diag.Error![]f64 {
    // Gauss-Jordan with partial pivoting; p is the (small) parameter count.
    const w = try a.alloc(f64, p * 2 * p);
    for (0..p) |r| for (0..2 * p) |c| {
        w[r * 2 * p + c] = if (c < p) m[r * p + c] else if (c - p == r) 1 else 0;
    };
    for (0..p) |col| {
        var piv = col;
        for (col + 1..p) |r| if (@abs(w[r * 2 * p + col]) > @abs(w[piv * 2 * p + col])) {
            piv = r;
        };
        if (!(@abs(w[piv * 2 * p + col]) > 1e-300)) return error.ExecError;
        if (piv != col) for (0..2 * p) |c| std.mem.swap(f64, &w[piv * 2 * p + c], &w[col * 2 * p + c]);
        const d = w[col * 2 * p + col];
        for (0..2 * p) |c| w[col * 2 * p + c] /= d;
        for (0..p) |r| if (r != col) {
            const f = w[r * 2 * p + col];
            for (0..2 * p) |c| w[r * 2 * p + c] -= f * w[col * 2 * p + c];
        };
    }
    const inv = try a.alloc(f64, p * p);
    for (0..p) |r| for (0..p) |c| {
        inv[r * p + c] = w[r * 2 * p + p + c];
    };
    return inv;
}

/// G = (n-1)/(n-p) sum_h n_h (1-f_h)/(n_h-1) sum_i (e_hi - ebar_h)(e_hi - ebar_h)',
/// e_hi = sum_j w_hij (y_hij - mu_hij) x_hij (p.9844, binary logit).
/// `copies[c]` is the number of identical PSUs PSU c stands for: its FREQ
/// value without CLUSTER (every replicated observation its own PSU), else 1.
fn meatMatrix(a: A, d: design.Design, x: []const f64, y: []const f64, mu: []const f64, p: usize, ntot: f64, copies: []const f64) ![]f64 {
    const e = try a.alloc(f64, d.clusters() * p);
    @memset(e, 0);
    for (0..d.kept.len) |k| for (0..p) |j| {
        e[d.psu[k] * p + j] += d.weight[k] * (y[k] - mu[k]) * x[k * p + j] / copies[d.psu[k]];
    };
    const mean = try a.alloc(f64, d.strata() * p);
    @memset(mean, 0);
    const count = try a.alloc(f64, d.strata());
    @memset(count, 0);
    for (0..d.clusters()) |c| {
        count[d.psu_stratum[c]] += copies[c];
        for (0..p) |j| mean[d.psu_stratum[c] * p + j] += copies[c] * e[c * p + j];
    }
    for (0..d.strata()) |h| for (0..p) |j| {
        mean[h * p + j] /= count[h];
    };
    const g = try a.alloc(f64, p * p);
    @memset(g, 0);
    for (0..d.clusters()) |c| {
        const h = d.psu_stratum[c];
        const nh = count[h];
        // A single-PSU stratum is omitted from the variance (log NOTE).
        if (nh < 2) continue;
        const factor = copies[c] * nh * d.stratum_fpc[h] / (nh - 1);
        for (0..p) |r| for (0..p) |s| {
            g[r * p + s] += factor * (e[c * p + r] - mean[h * p + r]) * (e[c * p + s] - mean[h * p + s]);
        };
    }
    const n = ntot;
    const pf: f64 = @floatFromInt(p);
    for (g) |*v| v.* *= (n - 1) / (n - pf);
    return g;
}

/// Meat of the simple-random-sampling Taylor covariance:
/// n/(n-p) sum_i (e_i - ebar)(e_i - ebar)', e_i = w_i (y_i - mu_i) x_i.
fn srsMeat(a: A, w: []const f64, fq: []const f64, x: []const f64, y: []const f64, mu: []const f64, p: usize) ![]f64 {
    const n = w.len;
    var total: f64 = 0;
    for (fq) |f| total += f;
    const mean = try a.alloc(f64, p);
    @memset(mean, 0);
    for (0..n) |k| for (0..p) |j| {
        mean[j] += fq[k] * w[k] * (y[k] - mu[k]) * x[k * p + j] / total;
    };
    const g = try a.alloc(f64, p * p);
    @memset(g, 0);
    for (0..n) |k| for (0..p) |r| for (0..p) |c| {
        const er = w[k] * (y[k] - mu[k]) * x[k * p + r] - mean[r];
        const ec = w[k] * (y[k] - mu[k]) * x[k * p + c] - mean[c];
        g[r * p + c] += fq[k] * er * ec;
    };
    const nf = total;
    const pf: f64 = @floatFromInt(p);
    for (g) |*v| v.* *= nf / (nf - pf);
    return g;
}

fn sandwich(a: A, bread: []const f64, meat: []const f64, p: usize) ![]f64 {
    const tmp = try a.alloc(f64, p * p);
    const v = try a.alloc(f64, p * p);
    for (0..p) |r| for (0..p) |c| {
        var s: f64 = 0;
        for (0..p) |k| s += bread[r * p + k] * meat[k * p + c];
        tmp[r * p + c] = s;
    };
    for (0..p) |r| for (0..p) |c| {
        var s: f64 = 0;
        for (0..p) |k| s += tmp[r * p + k] * bread[k * p + c];
        v[r * p + c] = s;
    };
    return v;
}

/// Rank correlation categorizes the predicted mean score (for a binary
/// response, a predicted probability) into intervals of length 1/500
/// (p.9872); pairs in one interval are tied.
fn binned(a: A, probabilities: []const f64) ![]f64 {
    const out = try a.alloc(f64, probabilities.len);
    for (probabilities, out) |v, *o| o.* = @floor(v * 500);
    return out;
}

/// Fit and inference for one validated design. `rows` are the slice rows;
/// `dom` (NOMCAR) marks the rows in the analysis domain, the others only
/// keep their place in the variance design with zero contributions.
pub fn analyze(cx: proc.ProcCtx, s: Spec, rows: []const []const Value, d0: design.Design, dom: ?[]const bool) diag.Error!Result {
    const a = cx.arena;
    const n = d0.kept.len;
    // FREQ (p.9820): each observation counts f times, so the analysis weight
    // is w*f and every observation total is a frequency total.
    const fq = try a.alloc(f64, n);
    var d = d0;
    var ntot: f64 = @floatFromInt(n);
    if (s.freq) |fc| {
        const wf = try a.alloc(f64, n);
        ntot = 0;
        d.sum_weights = 0;
        for (d0.kept, d0.weight, fq, wf) |r, w, *f, *v| {
            f.* = @trunc(rows[r][fc].num);
            v.* = w * f.*;
            ntot += f.*;
            d.sum_weights += v.*;
        }
        d.weight = wf;
    } else @memset(fq, 1);
    const copies = try a.alloc(f64, d0.clusters());
    @memset(copies, 1);
    if (s.freq != null and s.roles.clusters.len == 0) for (d0.psu, fq) |c, f| {
        copies[c] = f;
    };
    const p = s.covariates.len + 1;
    const resp = s.response.?;
    const inside = try a.alloc(bool, n);
    for (d.kept, inside) |r, *v| v.* = if (dom) |m| m[r] else true;
    var levels: std.ArrayList(Level) = .empty;
    for (d.kept, d.weight, fq, inside) |r, w, f, in| {
        if (!in) continue;
        const v = rows[r][resp].num;
        const c: usize = @intFromFloat(f);
        for (levels.items) |*l| {
            if (l.value == v) {
                l.count += c;
                l.weight += w;
                break;
            }
        } else try levels.append(a, .{ .value = v, .count = c, .weight = w });
    }
    if (levels.items.len != 2) {
        if (levels.items.len > 2) return gap(cx, s.model_line, "response variables with more than two levels (cumulative logit model) are not implemented", .{});
        return cx.diags.fail(error.ParseError, s.model_line, "PROC SURVEYLOGISTIC: the response variable must have at least two levels", .{});
    }
    std.mem.sort(Level, levels.items, {}, struct {
        fn lt(_: void, l: Level, r: Level) bool {
            return l.value < r.value;
        }
    }.lt);
    var ordered = [2]Level{ levels.items[0], levels.items[1] };
    if (s.event == .descending) std.mem.swap(Level, &ordered[0], &ordered[1]);
    var event: usize = 0;
    switch (s.event) {
        .first, .descending => {},
        .value => |text| {
            var found: ?usize = null;
            for (ordered, 0..) |l, k| if (std.mem.eql(u8, std.mem.trim(u8, try format.bestNum(a, l.value), " "), text)) {
                found = k;
            };
            event = found orelse return cx.diags.fail(error.ParseError, s.model_line, "PROC SURVEYLOGISTIC: the response level {s} specified in the EVENT= option is not found", .{text});
        },
    }
    // Out-of-domain rows get x = y = mu = 0: no score contribution (p.9863).
    const x = try a.alloc(f64, n * p);
    const y = try a.alloc(f64, n);
    @memset(x, 0);
    @memset(y, 0);
    var nd: usize = 0;
    for (d.kept, inside, 0..) |r, in, k| {
        if (!in) continue;
        nd += 1;
        x[k * p] = 1;
        for (s.covariates, 1..) |c, j| x[k * p + j] = rows[r][c].num;
        y[k] = if (rows[r][resp].num == ordered[event].value) 1 else 0;
    }
    // The fit and every domain total use the in-domain rows only.
    const xd = try a.alloc(f64, nd * p);
    const yd = try a.alloc(f64, nd);
    const wd = try a.alloc(f64, nd);
    const fd = try a.alloc(f64, nd);
    var ndtot: f64 = 0;
    var sum_wd: f64 = 0;
    {
        var m: usize = 0;
        for (inside, 0..) |in, k| {
            if (!in) continue;
            @memcpy(xd[m * p .. (m + 1) * p], x[k * p .. (k + 1) * p]);
            yd[m] = y[k];
            wd[m] = d.weight[k];
            fd[m] = fq[k];
            ndtot += fq[k];
            sum_wd += d.weight[k];
            m += 1;
        }
    }
    const fit = kernel.fitWeighted(a, xd, yd, nd, p, null, wd, .{ .technique = .fisher }) catch
        return gap(cx, s.model_line, "the listing for a model whose maximum likelihood fit does not converge or has separated or singular data is not implemented", .{});
    if (!fit.converged) return gap(cx, s.model_line, "the listing for a model without convergence is not implemented", .{});
    const mu = try a.alloc(f64, n);
    @memset(mu, 0);
    {
        var m: usize = 0;
        for (inside, mu) |in, *v| if (in) {
            v.* = fit.probabilities[m];
            m += 1;
        };
    }
    const meat = try meatMatrix(a, d, x, y, mu, p, ntot, copies);
    const cov = try sandwich(a, fit.covariance, meat, p);
    const df = if (s.roles.clusters.len > 0) d.clusters() - d.strata() else @as(usize, @intFromFloat(ntot)) - d.strata();
    // Wald, one restriction: F = b^2 / V (p.9856, r = 1).
    const wald_f = fit.coefficients[1] * fit.coefficients[1] / cov[p + 1];
    // Likelihood ratio with normalized weights (p.9854): Q = (n / sum w) LR.
    const nf = ndtot;
    const lr = (nf / sum_wd) * 2 * (fit.log_likelihood - fit.null_log_likelihood);
    // Design effect of the slope (p.9854): V_rr / V_rr^srs, V^srs the
    // Taylor-series covariance of the same fit under simple random sampling
    // (one stratum, every observation its own PSU, no FPC). It reproduces the
    // reference correction; the inverse normalized information does not.
    const srs = try sandwich(a, fit.covariance, try srsMeat(a, d0.weight, fq, x, y, mu, p), p);
    const correction = cov[p + 1] / srs[p + 1];
    // Score at the intercept-only fit: g' G~^-1 g with g the weighted score
    // vector and G~ the design meat matrix, both evaluated at the null fit.
    var events: f64 = 0;
    for (y, d.weight) |v, w| events += v * w;
    const mu0 = try a.alloc(f64, n);
    for (inside, mu0) |in, *v| v.* = if (in) events / sum_wd else 0;
    const g = try a.alloc(f64, p);
    @memset(g, 0);
    for (0..n) |k| for (0..p) |j| {
        g[j] += d.weight[k] * (y[k] - mu0[k]) * x[k * p + j];
    };
    const meat0 = try invert(a, try meatMatrix(a, d, x, y, mu0, p, ntot, copies), p);
    var score: f64 = 0;
    for (0..p) |r| for (0..p) |c| {
        score += g[r] * meat0[r * p + c] * g[c];
    };
    var out: Result = .{
        .d = d,
        .levels = ordered,
        .event = event,
        .n = nd,
        .p = p,
        .coefficients = fit.coefficients,
        .covariance = cov,
        .neg2ll = -2 * fit.log_likelihood,
        .neg2ll_null = -2 * fit.null_log_likelihood,
        .sum_weights = sum_wd,
        .df = df,
        .lr_f = if (s.roles.strata.len > 0 or s.roles.clusters.len > 0) lr / correction else lr,
        .correction = correction,
        .score_f = score,
        .wald_f = wald_f,
        .assoc = kernel.associationWeighted(yd, try binned(a, fit.probabilities), fd),
        .freq_total = ndtot,
        .read = d.read,
        .sum_weights_read = sum_wd,
        .rao_scott = s.roles.strata.len > 0 or s.roles.clusters.len > 0,
    };
    if (s.repweights.len > 0) {
        // Jackknife with supplied replicate weights (pp.9861-9862): refit per
        // replicate, V = sum_r alpha_r (b_r - b)(b_r - b)', alpha_r = JKCOEFS=
        // or (R-1)/R, df = R. Score (p.9856): the slope gradient of each
        // replicate at that replicate's intercept-only fit gives its
        // replicate variance (the intercept component is zero there); this
        // reproduces two SAS 9.4 runs. One slope only (plan()).
        const rn = s.repweights.len;
        const rf: f64 = @floatFromInt(rn);
        const alpha = s.jkcoef orelse (rf - 1) / rf;
        const vrep = try a.alloc(f64, p * p);
        @memset(vrep, 0);
        var vg: f64 = 0;
        const wr = try a.alloc(f64, n);
        for (s.repweights) |rc| {
            for (d.kept, wr, fq) |k, *v, f| v.* = rows[k][rc].num * f;
            // A zero replicate weight drops the observation from that fit;
            // each replicate starts at the full-sample estimates (matches the
            // reference in the fourth decimal where a cold start does not).
            var xr: std.ArrayList(f64) = .empty;
            var yr: std.ArrayList(f64) = .empty;
            var wpos: std.ArrayList(f64) = .empty;
            for (wr, 0..) |w, k| if (w > 0) {
                try xr.appendSlice(a, x[k * p .. (k + 1) * p]);
                try yr.append(a, y[k]);
                try wpos.append(a, w);
            };
            const fr = kernel.fitWeighted(a, xr.items, yr.items, yr.items.len, p, null, wpos.items, .{ .technique = .fisher, .initial = fit.coefficients }) catch
                return gap(cx, s.repweights_line, "a replicate whose fit does not converge is not implemented", .{});
            if (!fr.converged) return gap(cx, s.repweights_line, "a replicate whose fit does not converge is not implemented", .{});
            for (0..p) |i| for (0..p) |j| {
                vrep[i * p + j] += alpha * (fr.coefficients[i] - fit.coefficients[i]) * (fr.coefficients[j] - fit.coefficients[j]);
            };
            var sw: f64 = 0;
            var ev: f64 = 0;
            for (wr, y) |w, v| {
                sw += w;
                ev += w * v;
            }
            var g1: f64 = 0;
            for (wr, y, 0..) |w, v, k| g1 += w * (v - ev / sw) * x[k * p + 1];
            vg += alpha * (g1 - g[1]) * (g1 - g[1]);
        }
        out.covariance = vrep;
        out.df = rn;
        out.wald_f = fit.coefficients[1] * fit.coefficients[1] / vrep[p + 1];
        out.score_f = g[1] * g[1] / vg;
        out.correction = vrep[p + 1] / srs[p + 1];
        out.lr_f = lr / out.correction;
        out.rao_scott = true;
    }
    return out;
}

pub fn plan(cx: proc.ProcCtx, s: Spec) diag.Error!void {
    const ds = s.input.ds;
    const resp = s.response.?;
    const rv = ds.columns.items[resp];
    if (rv.type != .num or rv.format != null) return gap(cx, s.model_line, "character or formatted response variables are not implemented", .{});
    if (s.covariates.len == 0) return gap(cx, s.model_line, "the intercept-only model listing is not implemented", .{});
    if (s.covariates.len > 1) return gap(cx, s.model_line, "global tests with more than one restriction (second-order Rao-Scott default) are not implemented", .{});
    if (s.repweights.len == 0 and s.varmethod == .jackknife) return gap(cx, 0, "VARMETHOD=JACKKNIFE without REPWEIGHTS (replicates constructed from the design) is not implemented", .{});
    if (s.repweights.len > 0) {
        const l = s.repweights_line;
        if (s.varmethod == .taylor) return gap(cx, l, "REPWEIGHTS with VARMETHOD=TAYLOR is not verified", .{});
        if (s.roles.fpc != .none or s.nomcar or s.roles.missing)
            return gap(cx, l, "REPWEIGHTS with RATE=/TOTAL=, NOMCAR or MISSING is not verified", .{});
        if (s.repweights.len < 2) return gap(cx, l, "a single replicate weight is not verified", .{});
    }
    if (s.roles.fpc == .total) return gap(cx, 0, "the listing with TOTAL= (finite population correction) is not verified", .{});
}

/// True when every stratum and every PSU occupies one contiguous run of the
/// valid observations, so NOSORT (no internal sort) cannot change the design.
fn grouped(d: design.Design) bool {
    // Strata and PSU ids are numbered by first appearance, so a run that is
    // left and later re-entered shows up as a decreasing id.
    var k: usize = 1;
    while (k < d.psu.len) : (k += 1) {
        if (d.psu[k] < d.psu[k - 1]) return false;
        if (d.psu_stratum[d.psu[k]] < d.psu_stratum[d.psu[k - 1]]) return false;
    }
    return true;
}

/// Fit one BY group (or the whole input). Every check runs before any text.
pub fn planGroup(cx: proc.ProcCtx, s: Spec, all: []const []const Value) diag.Error!Result {
    const a = cx.arena;
    const resp = s.response.?;
    if (all.len == 0) return cx.diags.fail(error.ParseError, 0, "No observations in the input data set.", .{});
    // Missing response or covariate values exclude the observation (p.9839);
    // the sum of weights read counts every valid weight.
    var rows: std.ArrayList([]const Value) = .empty;
    // Under NOMCAR: false for the out-of-domain rows (missing MODEL values).
    var dom: std.ArrayList(bool) = .empty;
    var missing_model: usize = 0;
    var sum_read: f64 = 0;
    var freq_read: f64 = 0;
    var bad_freq: usize = 0;
    for (all) |obs0| {
        var obs = obs0;
        if (s.avg_weight) {
            const ext = try a.alloc(Value, obs0.len + 1);
            @memcpy(ext[0..obs0.len], obs0);
            var sum: f64 = 0;
            for (s.repweights) |c| sum += obs0[c].num;
            ext[obs0.len] = .{ .num = sum / @as(f64, @floatFromInt(s.repweights.len)) };
            obs = ext;
        }
        // FREQ values are truncated; below 1 or missing excludes (p.9820).
        // The sums read count valid frequencies, and weights times valid
        // frequencies for positive weights (reference listing).
        var f: f64 = 1;
        var invalid_freq = false;
        if (s.freq) |fc| {
            f = @trunc(obs[fc].num);
            if (f >= 1) freq_read += f else invalid_freq = true;
        }
        const w: f64 = if (s.roles.weight) |wc| obs[wc].num else 1;
        const invalid_weight = !(w > 0);
        if (!invalid_freq and !invalid_weight) sum_read += w * f;
        var missing = std.math.isNan(obs[resp].num);
        for (s.covariates) |c| missing = missing or std.math.isNan(obs[c].num);
        // Each exclusion is counted once (two batched SAS runs): a missing
        // MODEL value first, then a nonpositive or missing FREQ or WEIGHT
        // value, then a missing STRATA/CLUSTER value (no note).
        if (missing) {
            missing_model += 1;
            // NOMCAR keeps it in the design when its weight is valid.
            if (s.nomcar and !invalid_freq and !invalid_weight) {
                try rows.append(a, obs);
                try dom.append(a, false);
            }
            continue;
        }
        if (invalid_freq) {
            bad_freq += 1;
            continue;
        }
        try rows.append(a, obs);
        try dom.append(a, true);
    }
    const d = try design.build(a, rows.items, s.roles);
    var used: usize = 0;
    for (d.kept) |k| used += @intFromBool(dom.items[k]);
    if (used == 0) return gap(cx, 0, "the result for an input without valid observations is not verified", .{});
    if (s.nosort and !grouped(d)) return gap(cx, 0, "NOSORT with data not grouped by the STRATA and CLUSTER variables is not verified", .{});
    if (d.singlePsuStratum()) {
        if (d.strata() < 2) return gap(cx, 0, "variance estimation without any stratum of two or more clusters is not implemented", .{});
        try cx.diags.note(0, "Only one cluster in a stratum. The estimate of variance will omit this stratum.", .{});
    }
    const df = if (s.roles.clusters.len > 0) d.clusters() - d.strata() else d.kept.len - d.strata();
    if (df == 0) return gap(cx, 0, "inference with zero design degrees of freedom is not implemented", .{});
    if (s.repweights.len > 0) {
        // ponytail: SAS prints the counts and Response Profile, then stops
        // with an ERROR (rc 1); that partial listing is not reproduced.
        for (all) |obs| for (s.repweights) |c| {
            const v = obs[c].num;
            if (!(v >= 0)) return gap(cx, s.repweights_line, "missing or negative replicate weights are not verified", .{});
        };
    }
    var r = try analyze(cx, s, rows.items, d, if (s.nomcar) dom.items else null);
    r.read = all.len;
    r.sum_weights_read = sum_read;
    r.freq_read = freq_read;
    r.missing_model = missing_model;
    r.nonpositive_weight = d.bad_weight + bad_freq;
    return r;
}

fn centered(a: A, out: *Out, text: []const u8, width: usize) !void {
    try out.appendNTimes(a, ' ', (width -| text.len) / 2);
    try out.appendSlice(a, text);
    try out.append(a, '\n');
}
fn fixed(a: A, x: f64, comptime decimals: u8) ![]const u8 {
    const text = try std.fmt.allocPrint(a, "{d:." ++ std.fmt.comptimePrint("{d}", .{decimals}) ++ "}", .{x});
    if (text[0] == '-' and std.mem.indexOfAny(u8, text, "123456789") == null) return text[1..];
    return text;
}
/// Estimate and Standard Error columns: four decimals, five for
/// 0.001 <= |x| < 0.01 (three significant digits; SAS 9.4 verified 0.00924,
/// -0.00910, -0.00199, 0.00374 against -0.0199, 0.0198).
fn estimate(cx: proc.ProcCtx, x: f64) diag.Error![]const u8 {
    const ax = @abs(x);
    if (ax >= 0.00995) return fixed(cx.arena, x, 4);
    if (ax < 0.000995) return gap(cx, 0, "displaying an estimate below 0.001 in magnitude is not verified", .{});
    return fixed(cx.arena, x, 5);
}
fn pvalue(a: A, p: f64) ![]const u8 {
    if (p < 0.0001) return "<.0001";
    return fixed(a, p, 4);
}
/// One row: left-aligned first text at column 1, then right-aligned fields.
fn row(cx: proc.ProcCtx, out: *Out, width: usize, first: []const u8, fields: []const []const u8, edges: []const usize) diag.Error!void {
    const a = cx.arena;
    const b = try proc.line(a, width);
    proc.putLeft(b, 1, first);
    var left = first.len;
    for (fields, edges) |text, edge| {
        // ponytail: fixed columns as in the reference; wider values need the
        // template's width rules.
        if (text.len + left >= edge) return gap(cx, 0, "listing columns for values wider than the verified layout are not implemented", .{});
        proc.putRight(b, edge, text);
        left = edge;
    }
    try out.appendSlice(a, b);
    try out.append(a, '\n');
}
fn pair(cx: proc.ProcCtx, out: *Out, label: []const u8, value: []const u8, label_width: usize, width: usize) diag.Error!void {
    const a = cx.arena;
    if (label.len > label_width or label_width + value.len > width) return gap(cx, 0, "Model Information values wider than the verified layout are not implemented", .{});
    try out.appendSlice(a, label);
    try out.appendNTimes(a, ' ', label_width - label.len);
    try out.appendSlice(a, value);
    try out.appendNTimes(a, ' ', width - label_width - value.len);
    try out.append(a, '\n');
}

pub fn render(cx: proc.ProcCtx, out: *Out, s: Spec, r: Result) diag.Error!void {
    const a = cx.arena;
    const ds = s.input.ds;
    const rname = ds.columns.items[s.response.?].name;
    var b: Out = .empty;
    try b.appendSlice(a, "\nThe SURVEYLOGISTIC Procedure\n\n");
    // With a finite population correction the labels widen (reference listing).
    const fpc = s.roles.fpc != .none;
    const lw: usize = if (fpc) 33 else 30;
    // Replicate weights: no Variance Adjustment row, so the table is as wide
    // as its labels plus "Fisher's Scoring" (reference listing).
    const replicated = s.repweights.len > 0;
    const mw: usize = if (fpc) 56 else if (s.avg_weight) 58 else if (replicated) 46 else 53;
    try centered(a, &b, "Model Information", mw);
    try b.append(a, '\n');
    const upper = try std.ascii.allocUpperString(a, s.data_name);
    const dsname = if (std.mem.indexOfScalar(u8, upper, '.') == null) try std.fmt.allocPrint(a, "WORK.{s}", .{upper}) else upper;
    const count = struct {
        fn f(al: A, v: usize) ![]const u8 {
            return std.fmt.allocPrint(al, "{d}", .{v});
        }
    }.f;
    try pair(cx, &b, "Data Set", dsname, lw, mw);
    try pair(cx, &b, "Response Variable", rname, lw, mw);
    try pair(cx, &b, "Number of Response Levels", "2", lw, mw);
    if (s.freq) |fc| try pair(cx, &b, "Frequency Variable", ds.columns.items[fc].name, lw, mw);
    if (s.roles.strata.len > 0) {
        // Several STRATA variables: "Stratum Variables", one name per line.
        for (s.roles.strata, 0..) |c, k| try pair(cx, &b, if (k > 0) "" else if (s.roles.strata.len > 1) "Stratum Variables" else "Stratum Variable", ds.columns.items[c].name, lw, mw);
        try pair(cx, &b, "Number of Strata", try count(a, r.d.strata()), lw, mw);
    }
    if (s.roles.clusters.len > 0) {
        // Several CLUSTER variables: "Cluster Variables", one name per line.
        for (s.roles.clusters, 0..) |c, k| try pair(cx, &b, if (k > 0) "" else if (s.roles.clusters.len > 1) "Cluster Variables" else "Cluster Variable", ds.columns.items[c].name, lw, mw);
        try pair(cx, &b, "Number of Clusters", try count(a, r.d.clusters()), lw, mw);
    }
    if (s.roles.weight) |wc| try pair(cx, &b, "Weight Variable", if (s.avg_weight) "Average of Replicate Weights" else ds.columns.items[wc].name, lw, mw);
    try pair(cx, &b, "Model", "Binary Logit", lw, mw);
    try pair(cx, &b, "Optimization Technique", "Fisher's Scoring", lw, mw);
    if (!replicated) try pair(cx, &b, "Variance Adjustment", "Degrees of Freedom (DF)", lw, mw);
    if (fpc) try pair(cx, &b, "Finite Population Correction", "Used", lw, mw);
    try b.appendSlice(a, "\n\n");
    if (replicated) {
        // The Variance Estimation table follows the Response Profile.
    } else if (fpc) {
        try centered(a, &b, "Variance Estimation", 55);
        try b.append(a, '\n');
        try b.appendSlice(a, "Method                                    Taylor Series\n");
        if (s.roles.missing) try b.appendSlice(a, "Missing Levels                       Included (MISSING)\n");
        if (s.nomcar) try b.appendSlice(a, "Missing Values                                   NOMCAR\n");
        try b.appendSlice(a, "Variance Adjustment             Degrees of Freedom (DF)\nFinite Population Correction                       Used\n\n\n");
    } else {
        try centered(a, &b, "Variance Estimation", 46);
        try b.append(a, '\n');
        try b.appendSlice(a, "Method                           Taylor Series\n");
        if (s.roles.missing) try b.appendSlice(a, "Missing Levels              Included (MISSING)\n");
        if (s.nomcar) try b.appendSlice(a, "Missing Values                          NOMCAR\n");
        try b.appendSlice(a, "Variance Adjustment    Degrees of Freedom (DF)\n\n\n");
    }
    try row(cx, &b, 39, "Number of Observations Read", &.{try count(a, r.read)}, &.{39});
    try row(cx, &b, 39, "Number of Observations Used", &.{try count(a, r.n)}, &.{39});
    if (s.freq != null) {
        try row(cx, &b, 39, "Sum of Frequencies Read", &.{try format.bestNum(a, r.freq_read)}, &.{39});
        try row(cx, &b, 39, "Sum of Frequencies Used", &.{try format.bestNum(a, r.freq_total)}, &.{39});
    }
    if (s.roles.weight != null) {
        try row(cx, &b, 39, "Sum of Weights Read", &.{try format.bestNum(a, r.sum_weights_read)}, &.{39});
        try row(cx, &b, 39, "Sum of Weights Used", &.{try format.bestNum(a, r.sum_weights)}, &.{39});
    }
    try b.appendSlice(a, "\n\n");
    if (s.roles.weight != null) {
        try centered(a, &b, "Response Profile", 52);
        try b.appendSlice(a, " \n Ordered                      Total            Total\n");
        try row(cx, &b, 52, "   Value", &.{ rname, "Frequency", "Weight" }, &.{ 21, 35, 52 });
        try b.append(a, '\n');
        for (r.levels, 0..) |l, k| try row(cx, &b, 52, "", &.{ try count(a, k + 1), try format.bestNum(a, l.value), try count(a, l.count), try fixed(a, l.weight, 5) }, &.{ 8, 21, 35, 52 });
    } else {
        try centered(a, &b, "Response Profile", 36);
        try b.appendSlice(a, " \n Ordered                      Total\n");
        try row(cx, &b, 35, "   Value", &.{ rname, "Frequency" }, &.{ 21, 35 });
        try b.append(a, '\n');
        for (r.levels, 0..) |l, k| try row(cx, &b, 35, "", &.{ try count(a, k + 1), try format.bestNum(a, l.value), try count(a, l.count) }, &.{ 8, 21, 35 });
    }
    try b.append(a, '\n');
    try b.print(a, "Probability modeled is {s}={s}.\n", .{ rname, try format.bestNum(a, r.levels[r.event].value) });
    // Under NOMCAR the missing-value deletions get no note (reference).
    if (r.missing_model == 1 and !s.nomcar) try b.appendSlice(a, "\nNOTE: 1 observation was deleted due to missing values for the response or explanatory variables.\n");
    if (r.missing_model > 1 and !s.nomcar) try b.print(a, "\nNOTE: {d} observations were deleted due to missing values for the response or explanatory variables.\n", .{r.missing_model});
    if (r.nonpositive_weight == 1) try b.appendSlice(a, "\nNOTE: 1 observation having nonpositive frequency or weight was excluded since it does not contribute to the analysis.\n");
    if (r.nonpositive_weight > 1) try b.print(a, "\nNOTE: {d} observations having nonpositive frequencies or weights were excluded since they do not contribute to the analysis.\n", .{r.nonpositive_weight});
    if (replicated) {
        try b.appendSlice(a, "\n\n");
        try centered(a, &b, "Variance Estimation", 34);
        try b.append(a, '\n');
        const member = try std.ascii.allocUpperString(a, s.data_name);
        if (std.mem.indexOfScalar(u8, member, '.') != null) return gap(cx, 0, "the Variance Estimation table for a two-level replicate weights data set name is not verified", .{});
        const items = [_]struct { []const u8, []const u8 }{
            .{ "Method", "Jackknife" },
            .{ "Replicate Weights", member },
            .{ "Number of Replicates", try count(a, s.repweights.len) },
        };
        for (items) |it| {
            // ponytail: values up to the width of "Jackknife" verified.
            if (it[1].len > 9) return gap(cx, 0, "Variance Estimation values wider than the verified layout are not implemented", .{});
            const ln = try proc.line(a, 34);
            proc.putLeft(ln, 1, it[0]);
            proc.putRight(ln, 34, it[1]);
            try b.appendSlice(a, ln);
            try b.append(a, '\n');
        }
    }
    try b.appendSlice(a, "\n\n");
    try centered(a, &b, "Model Convergence Status", 64);
    try b.append(a, '\n');
    try b.appendSlice(a, "         Convergence criterion (GCONV=1E-8) satisfied.          \n\n\n");
    try centered(a, &b, "Model Fit Statistics", 38);
    try b.appendSlice(a, " \n                             Intercept\n              Intercept            and\nCriterion          Only     Covariates\n\n");
    const pf: f64 = @floatFromInt(r.p);
    const lnw = @log(r.sum_weights);
    try row(cx, &b, 38, "AIC", &.{ try fixed(a, r.neg2ll_null + 2, 3), try fixed(a, r.neg2ll + 2 * pf, 3) }, &.{ 23, 38 });
    try row(cx, &b, 38, "SC", &.{ try fixed(a, r.neg2ll_null + lnw, 3), try fixed(a, r.neg2ll + pf * lnw, 3) }, &.{ 23, 38 });
    try row(cx, &b, 38, "-2 Log L", &.{ try fixed(a, r.neg2ll_null, 3), try fixed(a, r.neg2ll, 3) }, &.{ 23, 38 });
    try b.appendSlice(a, "\n\n");
    try centered(a, &b, "Testing Global Null Hypothesis: BETA=0", 65);
    try b.appendSlice(a, " \nTest                 F Value       Num DF       Den DF     Pr > F\n\n");
    const dfs = try count(a, r.df);
    const tests = [_]struct { []const u8, f64 }{ .{ "Likelihood Ratio", r.lr_f }, .{ "Score", r.score_f }, .{ "Wald", r.wald_f } };
    for (tests) |te| try row(cx, &b, 65, te[0], &.{ try fixed(a, te[1], 2), "1", dfs, try pvalue(a, reg.fProbability(te[1], 1, r.df)) }, &.{ 28, 41, 54, 65 });
    try b.append(a, '\n');
    if (r.rao_scott) {
        const corr = try fixed(a, r.correction, 4);
        if (corr.len != 6) return gap(cx, 0, "the Rao-Scott note for a design correction of 10 or more is not verified", .{});
        try centered(a, &b, "NOTE: First-order Rao-Scott design correction", 65);
        try centered(a, &b, try std.fmt.allocPrint(a, "{s} applied to the likelihood ratio test.", .{corr}), 65);
        try b.append(a, '\n');
    }
    try b.append(a, '\n');
    try centered(a, &b, "Analysis of Maximum Likelihood Estimates", 56);
    try b.appendSlice(a, " \n                         Standard\nParameter    Estimate       Error    t Value    Pr > |t|\n\n");
    for (0..r.p) |j| {
        const name = if (j == 0) "Intercept" else ds.columns.items[s.covariates[j - 1]].name;
        const se = @sqrt(r.covariance[j * r.p + j]);
        const tv = r.coefficients[j] / se;
        try row(cx, &b, 56, name, &.{ try estimate(cx, r.coefficients[j]), try estimate(cx, se), try fixed(a, tv, 2), try pvalue(a, reg.tProbability(tv, r.df)) }, &.{ 21, 33, 44, 56 });
    }
    try b.append(a, '\n');
    try centered(a, &b, try std.fmt.allocPrint(a, "NOTE: The degrees of freedom for the t tests is {d}.", .{r.df}), 56);
    try b.appendSlice(a, "\n\n");
    try centered(a, &b, "Odds Ratio Estimates", 42);
    const pct = try format.bestNum(a, 100 * (1 - s.alpha));
    if (pct.len != 2) return gap(cx, 0, "odds ratio confidence headers for ALPHA= levels other than two-digit percentages are not verified", .{});
    try b.print(a, "                     \n             Point       {s}% Confidence\nEffect    Estimate           Limits\n\n", .{pct});
    const tc = reg.tCritical(s.alpha, r.df);
    for (1..r.p) |j| {
        const se = @sqrt(r.covariance[j * r.p + j]);
        const est = r.coefficients[j];
        const ors = [_]f64{ @exp(est), @exp(est - tc * se), @exp(est + tc * se) };
        for (ors) |v| if (!(v < 999.9995)) return gap(cx, 0, "odds ratios of 1000 or more (>999.999 display) are not implemented", .{});
        try row(cx, &b, 42, ds.columns.items[s.covariates[j - 1]].name, &.{ try fixed(a, ors[0], 3), try fixed(a, ors[1], 3), try fixed(a, ors[2], 3) }, &.{ 18, 30, 42 });
    }
    try b.append(a, '\n');
    try centered(a, &b, "NOTE: The degrees of freedom in computing", 42);
    try centered(a, &b, try std.fmt.allocPrint(a, "the confidence limits is {d}.", .{r.df}), 42);
    try b.appendSlice(a, "\n\n");
    const as = r.assoc;
    const nf = r.freq_total;
    const gamma = if (as.concordant + as.discordant > 0) (as.concordant - as.discordant) / (as.concordant + as.discordant) else std.math.nan(f64);
    try b.appendSlice(a, "Association of Predicted Probabilities and Observed Responses\n\n");
    const lines = [_]struct { []const u8, []const u8, []const u8, []const u8 }{
        .{ "Percent Concordant", try fixed(a, 100 * as.concordant / as.pairs, 1), "Somers' D", try fixed(a, (as.concordant - as.discordant) / as.pairs, 3) },
        .{ "Percent Discordant", try fixed(a, 100 * as.discordant / as.pairs, 1), "Gamma", try fixed(a, gamma, 3) },
        .{ "Percent Tied", try fixed(a, 100 * as.tied / as.pairs, 1), "Tau-a", try fixed(a, 2 * (as.concordant - as.discordant) / (nf * (nf - 1)), 3) },
        .{ "Pairs", try format.bestNum(a, as.pairs), "c", try fixed(a, (as.concordant + 0.5 * as.tied) / as.pairs, 3) },
    };
    for (lines) |l| {
        const ln = try proc.line(a, 49);
        proc.putLeft(ln, 1, l[0]);
        if (l[1].len > 8) return gap(cx, 0, "association values wider than the verified layout are not implemented", .{});
        proc.putRight(ln, 27, l[1]);
        proc.putLeft(ln, 32, l[2]);
        proc.putRight(ln, 49, l[3]);
        try b.appendSlice(a, ln);
        try b.append(a, '\n');
    }
    try cx.diags.note(s.model_line, "PROC SURVEYLOGISTIC is modeling the probability that {s}={s}.", .{ rname, try format.bestNum(a, r.levels[r.event].value) });
    try cx.diags.note(s.model_line, "Convergence criterion (GCONV=1E-8) satisfied.", .{});
    try out.appendSlice(a, b.items);
}

pub fn run(cx: proc.ProcCtx, out: *Out, t: []const lex.Token) diag.Error!void {
    var s = try parse(cx, t);
    try plan(cx, s);
    if (s.repweights.len > 0) {
        // Replicate weights replace the design statements (SAS 9.4 log).
        if (s.varmethod == .default) try cx.diags.note(s.repweights_line, "When you specify a REPWEIGHTS statement, VARMETHOD=JACKKNIFE is used by default (unless you specify VARMETHOD=BRR or VARMETHOD=BOOTSTRAP).", .{});
        if (s.roles.strata.len > 0) try cx.diags.warn(s.repweights_line, "The STRATA statement is not used when there is a REPWEIGHTS statement.", .{});
        if (s.roles.clusters.len > 0) try cx.diags.warn(s.repweights_line, "The CLUSTER statement is not used when there is a REPWEIGHTS statement.", .{});
        s.roles.strata = &.{};
        s.roles.clusters = &.{};
        if (s.roles.weight == null) {
            s.avg_weight = true;
            s.roles.weight = s.input.ds.columns.items.len;
        }
    }
    const ds = s.input.ds;
    const groups = try by.checkedSlices(cx.arena, ds, s.by_cols, s.by_desc, s.notsorted, cx.diags);
    if (groups.len == 0) return cx.diags.fail(error.ParseError, 0, "No observations in the input data set.", .{});
    // Nothing is printed unless every BY group can be analysed.
    const results = try cx.arena.alloc(Result, groups.len);
    for (groups, results) |g, *r| r.* = try planGroup(cx, s, g.rows);
    if (s.noprint) return;
    var body: Out = .empty;
    for (groups, results, 0..) |g, r, k| {
        if (s.by_cols.len > 0) {
            // Each BY group starts a new page with the titles repeated; the
            // page-start blank line is not printed (as between steps).
            if (k > 0) if (cx.listing_titles) |titles| try titles.emitTitles(cx.arena, &body);
            // ponytail: the BY line starts at column 1 as under NOCENTER (the
            // verified layout, like this listing's tables).
            var tmp: Out = .empty;
            try by.appendLine(cx.arena, &tmp, ds, g.rep.?, s.by_cols);
            const text = std.mem.trimStart(u8, tmp.items, "\n");
            if (text.len > 0) {
                try body.append(cx.arena, '\n');
                try body.appendSlice(cx.arena, std.mem.trimStart(u8, text, " "));
            }
        }
        try render(cx, &body, s, r);
    }
    try out.appendSlice(cx.arena, body.items);
}

test {
    _ = @import("surveylogistic_tests.zig");
}
