//! PROC SURVEYPHREG declarations, variable roles, observation selection and
//! the default listing of a Cox proportional hazards model with continuous
//! covariates under Taylor-series (linearization) variance estimation,
//! SAS/STAT 15.4 chapter 122, physical pp.10010-10042 (syntax), 10042-10058
//! (missing values, Taylor series linearization, degrees of freedom, global
//! tests, model fit): Model Information, observation counts and weights,
//! Design Summary, event/censoring summaries, Variance Estimation, fit
//! statistics, global tests (unadjusted and adjusted likelihood ratio, Wald)
//! and parameter estimates with t tests and hazard ratios; FREQ, BY groups
//! and the exclusion of observations with missing MODEL, WEIGHT, STRATA or
//! CLUSTER values (pp.10042-10043), all checked against SAS reference
//! listings. Every other documented feature is a D-009 gap (rc 2) raised
//! before any listing text.
//! ponytail: the design reuses surveyfreq_design (valid-observation rules,
//! PSUs nested in strata) and a self-contained weighted Breslow partial
//! likelihood; STAT-COMMON-016 owns unifying the survey kernels.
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
const reg = @import("reg_fit.zig");
const lifetest = @import("lifetest.zig");
pub const design = @import("surveyfreq_design.zig");
const A = std.mem.Allocator;
const eq = std.ascii.eqlIgnoreCase;
const Out = std.ArrayList(u8);

pub const Spec = struct {
    input: proc.ProcInput,
    data_name: []const u8 = "",
    roles: design.Roles = .{},
    time: ?usize = null,
    censor: ?usize = null,
    censor_values: []const f64 = &.{},
    covariates: []const usize = &.{},
    model_line: usize = 0,
    /// FREQ variable: each observation counts trunc(value) times (p.10024).
    freq: ?usize = null,
    by_cols: []const usize = &.{},
    by_desc: []const bool = &.{},
    by_notsorted: bool = false,
    /// NOPRINT suppresses every displayed table (p.10014); the fit still runs.
    noprint: bool = false,
    /// NOMCAR: rows with missing MODEL values stay in the design as a
    /// nonmissing-domain complement (p.10043); ATRISK prints the Risk Set
    /// Sum of Weights table (p.10012). SAS 9.4 runs fix both listings.
    nomcar: bool = false,
    atrisk: bool = false,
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
    return cx.diags.fail(error.ParseError, lineOf(t, i), "PROC SURVEYPHREG: invalid statement or token {s}", .{if (i < t.len) t[i].text else "<end>"});
}
fn gap(cx: proc.ProcCtx, line: usize, comptime text: []const u8, args: anytype) diag.Error {
    return proc.failGap(cx.diags, line, "PROC SURVEYPHREG: " ++ text, args);
}
fn oneOf(name: []const u8, list: []const []const u8) bool {
    for (list) |v| if (eq(name, v)) return true;
    return false;
}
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

/// Documented MODEL options (Table 122.7) owned by later SURVEYPHREG tickets.
const later_model_options = [_][]const u8{ "alpha", "clparm", "covb", "entrytime", "firth", "hess", "invhess", "risklimits", "rl", "seratio", "singular", "varratio" };

fn parseModel(cx: proc.ProcCtx, s: *Spec, ds: *const Dataset, t: []const lex.Token, start: usize, end: usize) diag.Error!void {
    var i = start;
    s.model_line = t[i].line;
    if (at(t, i, .lparen)) return gap(cx, t[i].line, "the counting process style of input MODEL (t1, t2) is not implemented", .{});
    const time = try column(cx, ds, t, i);
    if (ds.columns.items[time].type != .num) return cx.diags.fail(error.ParseError, t[i].line, "PROC SURVEYPHREG: the failure time variable {s} must be numeric", .{t[i].text});
    i += 1;
    var censor: ?usize = null;
    var values: std.ArrayList(f64) = .empty;
    if (at(t, i, .star)) {
        i += 1;
        const c = try column(cx, ds, t, i);
        // The censoring variable must be numeric (p.10017).
        if (ds.columns.items[c].type != .num) return cx.diags.fail(error.ParseError, t[i].line, "PROC SURVEYPHREG: the censoring variable {s} must be numeric", .{t[i].text});
        censor = c;
        i += 1;
        if (!at(t, i, .lparen)) return invalid(cx, t, i);
        i += 1;
        while (!at(t, i, .rparen)) {
            if (i >= end) return invalid(cx, t, i);
            if (at(t, i, .comma)) {
                i += 1;
                continue;
            }
            try values.append(cx.arena, try number(cx, t, &i));
        }
        if (values.items.len == 0) return invalid(cx, t, i);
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
            if (eq(o, "ties") and valued) {
                if (!eq(value, "breslow")) {
                    if (eq(value, "efron")) return gap(cx, t[i].line, "TIES=EFRON is not implemented", .{});
                    return invalid(cx, t, i + 2);
                }
                i += 3;
            } else if (eq(o, "vadjust") and valued) {
                if (!eq(value, "df")) {
                    if (oneOf(value, &.{ "none", "avgrepss" })) return gap(cx, t[i].line, "VADJUST={s} is not implemented", .{value});
                    return invalid(cx, t, i + 2);
                }
                i += 3;
            } else if (eq(o, "df") and valued) {
                if (!eq(value, "parmadj") or at(t, i + 3, .lparen)) {
                    if (at(t, i + 2, .number) or oneOf(value, &.{ "allreps", "design", "designadj", "none", "parmadj" })) return gap(cx, t[i].line, "DF= values other than the default PARMADJ are not implemented", .{});
                    return invalid(cx, t, i + 2);
                }
                i += 3;
            } else if (oneOf(o, &later_model_options)) {
                return gap(cx, t[i].line, "MODEL option {s} is not implemented", .{o});
            } else return invalid(cx, t, i);
        }
    }
    s.time = time;
    s.censor = censor;
    s.censor_values = values.items;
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
            // Data set options are applied by procInputObs (SAS 9.4 run:
            // WHERE=, FIRSTOBS=/OBS=, KEEP= give the subset's listing).
            if (at(t, i, .lparen)) {
                var depth: usize = 0;
                while (i < t.len and !at(t, i, .eof)) : (i += 1) {
                    if (at(t, i, .lparen)) depth += 1;
                    if (at(t, i, .rparen)) {
                        depth -= 1;
                        if (depth == 0) break;
                    }
                }
                if (!at(t, i, .rparen)) return invalid(cx, t, i);
                i += 1;
            }
        } else if (eq(word, "missing") and !valued) {
            s.roles.missing = true;
            i += 1;
        } else if (eq(word, "noprint") and !valued) {
            s.noprint = true;
            i += 1;
        } else if (eq(word, "namelen") and valued) {
            // NAMELEN=n, 20 <= n <= 200 (p.10013; SAS 9.4 run for the range
            // message). It only truncates effect names longer than n; names
            // wider than the verified Parameter column already fail loudly.
            i += 2;
            const v = try number(cx, t, &i);
            if (!(v >= 20 and v <= 200)) return cx.diags.fail(error.ParseError, t[i - 1].line, "The parameter value {d} is not within the required range of 20 and 200.", .{v});
        } else if (eq(word, "nomcar") and !valued) {
            s.nomcar = true;
            i += 1;
        } else if (eq(word, "atrisk") and !valued) {
            s.atrisk = true;
            i += 1;
        } else if (oneOf(word, &.{ "atrisk", "nomcar", "noprint", "namelen", "plots", "plot" })) {
            return gap(cx, t[i].line, "option {s} is not implemented", .{word});
        } else if (eq(word, "order") and valued) {
            if (!at(t, i + 2, .name)) return invalid(cx, t, i + 2);
            const v = t[i + 2].text;
            if (oneOf(v, &.{ "data", "freq" })) return gap(cx, t[i].line, "ORDER={s} is not implemented", .{v});
            // CLASS ordering only; without CLASS it changes nothing.
            if (!oneOf(v, &.{ "internal", "formatted" })) return invalid(cx, t, i + 2);
            i += 3;
        } else if (eq(word, "varmethod") and valued) {
            if (!at(t, i + 2, .name)) return invalid(cx, t, i + 2);
            const v = t[i + 2].text;
            if (oneOf(v, &.{ "brr", "jackknife", "jk", "bootstrap" })) return gap(cx, t[i].line, "VARMETHOD={s} is not implemented", .{v});
            if (!eq(v, "taylor")) return invalid(cx, t, i + 2);
            i += 3;
            if (at(t, i, .lparen)) return gap(cx, t[i].line, "VARMETHOD=TAYLOR method options are not implemented", .{});
        } else if (oneOf(word, &.{ "rate", "r", "total", "n" }) and valued) {
            return gap(cx, t[i].line, "the {s}= option (finite population correction) is not implemented", .{word});
        } else return invalid(cx, t, i);
    }
    if (!at(t, i, .semicolon)) return invalid(cx, t, i);
    const raw = (if (name) |n| cx.lib.find(n) else proc.lastDataset(cx.lib)) orelse return cx.diags.fail(error.ParseError, 0, "PROC SURVEYPHREG: input dataset not found", .{});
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
    var freq_seen = false;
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
            // Exactly one MODEL statement (p.10017).
            if (model_seen) return cx.diags.fail(error.ParseError, t[i].line, "PROC SURVEYPHREG: only one MODEL statement is allowed", .{});
            model_seen = true;
            if (end == i + 1) return invalid(cx, t, end);
            try parseModel(cx, &s, ds, t, i + 1, end);
        } else if (kw(t, i, "weight")) {
            if (weight_seen) return cx.diags.fail(error.ParseError, t[i].line, "PROC SURVEYPHREG: only one WEIGHT statement is allowed", .{});
            weight_seen = true;
            if (end != i + 2) return invalid(cx, t, i + 2);
            const c = try column(cx, ds, t, i + 1);
            if (ds.columns.items[c].type != .num) return cx.diags.fail(error.ParseError, t[i].line, "PROC SURVEYPHREG: WEIGHT variable {s} must be numeric", .{t[i + 1].text});
            s.roles.weight = c;
        } else if (kw(t, i, "freq")) {
            // The FREQ statement allows one frequency variable (p.10024);
            // what SAS does with a second statement is not verified.
            if (freq_seen) return gap(cx, t[i].line, "several FREQ statements are not implemented", .{});
            freq_seen = true;
            if (end != i + 2) return invalid(cx, t, i + 2);
            const c = try column(cx, ds, t, i + 1);
            if (ds.columns.items[c].type != .num) return cx.diags.fail(error.ParseError, t[i].line, "PROC SURVEYPHREG: FREQ variable {s} must be numeric", .{t[i + 1].text});
            s.freq = c;
        } else if (kw(t, i, "strata") or kw(t, i, "stratum")) {
            if (s.roles.strata.len > 0) return gap(cx, t[i].line, "several STRATA statements are not implemented", .{});
            s.roles.strata = try roleColumns(cx, ds, t, i + 1, end, "STRATA");
        } else if (kw(t, i, "cluster") or kw(t, i, "clusters")) {
            if (s.roles.clusters.len > 0) return gap(cx, t[i].line, "several CLUSTER statements are not implemented", .{});
            s.roles.clusters = try roleColumns(cx, ds, t, i + 1, end, "CLUSTER");
        } else if (kw(t, i, "by")) {
            var j = i;
            try bys.read(cx.arena, t, &j);
        } else if (at(t, i, .name) and oneOf(t[i].text, &.{ "repweights", "repweight", "class", "domain", "contrast", "effect", "estimate", "hazardratio", "lsmeans", "lsmestimate", "output", "slice", "store", "test", "format" })) {
            return gap(cx, t[i].line, "{s} statement is not implemented", .{t[i].text});
        } else if (at(t, i, .name) and !kw(t, i, "x") and parser.isMidStepSkippable(t[i].text)) {
            try parser.noteUnexecuted(cx.diags, t[i..end]);
        } else if (at(t, i, .name) and at(t, i + 1, .eq)) {
            return gap(cx, t[i].line, "programming statements (time-dependent covariates) are not implemented", .{});
        } else if (!kw(t, i, "where")) {
            return invalid(cx, t, i);
        }
        i = end + 1;
    }
    // The MODEL statement is required (p.10017).
    if (!model_seen) return cx.diags.fail(error.ParseError, 0, "PROC SURVEYPHREG: a MODEL statement is required", .{});
    const pb = try bys.resolve(cx.arena, ds, cx.diags);
    const cols = try cx.arena.alloc(usize, pb.names.len);
    for (pb.names, 0..) |n, k| cols[k] = ds.indexOf(n).?;
    s.by_cols = cols;
    s.by_desc = pb.desc;
    s.by_notsorted = pb.notsorted;
    return s;
}

/// Weighted Breslow partial likelihood at `beta` for n observations with
/// covariate rows `x` (n*p), times, event indicators and weights (p.10047):
///   log L = sum_i w_i d_i [b'z_i - log S0(t_i)],
///   S0(t) = sum_{t_j >= t} w_j exp(b'z_j).
/// Fills the score `u` (p) and the observed information `info` (p*p).
pub const Cox = struct {
    n: usize,
    p: usize,
    x: []const f64,
    time: []const f64,
    event: []const bool,
    weight: []const f64,

    pub fn evaluate(c: Cox, a: A, beta: []const f64, u: []f64, info: []f64) !f64 {
        const p = c.p;
        @memset(u, 0);
        @memset(info, 0);
        const s1 = try a.alloc(f64, p);
        const s2 = try a.alloc(f64, p * p);
        var ll: f64 = 0;
        for (0..c.n) |i| {
            if (!c.event[i]) continue;
            var s0: f64 = 0;
            @memset(s1, 0);
            @memset(s2, 0);
            for (0..c.n) |j| {
                if (c.time[j] < c.time[i]) continue;
                const r = c.weight[j] * @exp(dot(c.x[j * p ..][0..p], beta));
                s0 += r;
                for (0..p) |k| {
                    s1[k] += r * c.x[j * p + k];
                    for (0..p) |l| s2[k * p + l] += r * c.x[j * p + k] * c.x[j * p + l];
                }
            }
            const w = c.weight[i];
            ll += w * (dot(c.x[i * p ..][0..p], beta) - @log(s0));
            for (0..p) |k| {
                u[k] += w * (c.x[i * p + k] - s1[k] / s0);
                for (0..p) |l| info[k * p + l] += w * (s2[k * p + l] / s0 - s1[k] * s1[l] / (s0 * s0));
            }
        }
        return ll;
    }

    /// Score residuals L_j (p.10045, Breslow):
    ///   L_j = d_j (z_j - Zbar(t_j)) - sum_{events i, t_i <= t_j}
    ///         w_i exp(b'z_j) / S0(t_i) (z_j - Zbar(t_i)).
    pub fn scoreResiduals(c: Cox, a: A, beta: []const f64) ![]f64 {
        const p = c.p;
        const n = c.n;
        const s0 = try a.alloc(f64, n);
        const zbar = try a.alloc(f64, n * p);
        @memset(zbar, 0);
        for (0..n) |i| {
            var t0: f64 = 0;
            for (0..n) |j| {
                if (c.time[j] < c.time[i]) continue;
                const r = c.weight[j] * @exp(dot(c.x[j * p ..][0..p], beta));
                t0 += r;
                for (0..p) |k| zbar[i * p + k] += r * c.x[j * p + k];
            }
            s0[i] = t0;
            for (0..p) |k| zbar[i * p + k] /= t0;
        }
        const res = try a.alloc(f64, n * p);
        @memset(res, 0);
        for (0..n) |j| {
            const risk = @exp(dot(c.x[j * p ..][0..p], beta));
            if (c.event[j]) for (0..p) |k| {
                res[j * p + k] += c.x[j * p + k] - zbar[j * p + k];
            };
            for (0..n) |i| {
                if (!c.event[i] or c.time[i] > c.time[j]) continue;
                const f = c.weight[i] * risk / s0[i];
                for (0..p) |k| res[j * p + k] -= f * (c.x[j * p + k] - zbar[i * p + k]);
            }
        }
        return res;
    }
};

fn dot(x: []const f64, y: []const f64) f64 {
    var s: f64 = 0;
    for (x, y) |u, v| s += u * v;
    return s;
}

fn invert(a: A, m: []const f64, p: usize) ![]f64 {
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
        if (!(@abs(w[piv * 2 * p + col]) > 1e-300)) return error.Singular;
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

pub const Fit = struct { beta: []f64, ll: f64, ll0: f64, info: []f64, converged: bool, absgconv: bool = false };

/// Newton-Raphson with step halving to GCONV=1E-8 (relative gradient
/// criterion g' I^-1 g / |log L|); the optimum does not depend on the
/// ridging variant SAS uses (NRRIDG).
pub fn fit(a: A, c: Cox) !Fit {
    const p = c.p;
    const beta = try a.alloc(f64, p);
    @memset(beta, 0);
    const u = try a.alloc(f64, p);
    const info = try a.alloc(f64, p * p);
    const zero = try a.alloc(f64, p);
    @memset(zero, 0);
    const ll0 = try c.evaluate(a, zero, u, info);
    var ll = ll0;
    var converged = false;
    var iter: usize = 0;
    while (iter < 60) : (iter += 1) {
        ll = try c.evaluate(a, beta, u, info);
        // ABSGCONV=1E-5 (max |gradient|) stops at the current iterate
        // (SAS 9.4: invented 8-row data where it is met first reports the
        // estimate there, NOTE "Convergence criterion (ABSGCONV=0.00001)").
        var gmax: f64 = 0;
        for (u) |g| gmax = @max(gmax, @abs(g));
        if (!converged and gmax < 1e-5) {
            const f0: Fit = .{ .beta = beta, .ll = ll, .ll0 = ll0, .info = info, .converged = true, .absgconv = true };
            return f0;
        }
        const inv = invert(a, info, p) catch return error.Singular;
        var step = try a.alloc(f64, p);
        for (0..p) |r| step[r] = dot(inv[r * p ..][0..p], u);
        const gconv = dot(u, step) / @max(@abs(ll), 1e-6);
        // ponytail: GCONV=1E-8 decides convergence, but SAS's reported
        // estimate is the fully converged one (a reference BY group differs
        // in the fourth digit when stopping at 1E-8), so iterate on to the
        // rounding floor.
        converged = converged or gconv < 1e-8;
        if (gconv < 1e-20 or (converged and !(gconv > 0))) break;
        var scale: f64 = 1;
        const trial = try a.alloc(f64, p);
        while (true) {
            for (0..p) |r| trial[r] = beta[r] + scale * step[r];
            const lt = try c.evaluate(a, trial, try a.alloc(f64, p), try a.alloc(f64, p * p));
            if (lt >= ll or scale < 1e-6) break;
            scale /= 2;
        }
        @memcpy(beta, trial);
    }
    ll = try c.evaluate(a, beta, u, info);
    return .{ .beta = beta, .ll = ll, .ll0 = ll0, .info = info, .converged = converged };
}

/// G = (n-1)/(n-p) sum_h n_h (1-f_h)/(n_h-1) sum_i (e_hi+ - ebar_h)(...)',
/// e_hij = w_hij L_hij (p.10046).
pub fn meatMatrix(a: A, d: design.Design, res: []const f64, p: usize, units: f64) ![]f64 {
    const e = try a.alloc(f64, d.clusters() * p);
    @memset(e, 0);
    for (0..d.kept.len) |k| for (0..p) |j| {
        e[d.psu[k] * p + j] += d.weight[k] * res[k * p + j];
    };
    const mean = try a.alloc(f64, d.strata() * p);
    @memset(mean, 0);
    for (0..d.clusters()) |c| for (0..p) |j| {
        mean[d.psu_stratum[c] * p + j] += e[c * p + j];
    };
    for (0..d.strata()) |h| for (0..p) |j| {
        mean[h * p + j] /= @floatFromInt(d.stratum_psus[h]);
    };
    const g = try a.alloc(f64, p * p);
    @memset(g, 0);
    for (0..d.clusters()) |c| {
        const h = d.psu_stratum[c];
        const nh: f64 = @floatFromInt(d.stratum_psus[h]);
        const factor = if (nh > 1) nh * d.stratum_fpc[h] / (nh - 1) else 0;
        for (0..p) |r| for (0..p) |s| {
            g[r * p + s] += factor * (e[c * p + r] - mean[h * p + r]) * (e[c * p + s] - mean[h * p + s]);
        };
    }
    const pf: f64 = @floatFromInt(p);
    for (g) |*v| v.* *= (units - 1) / (units - pf);
    return g;
}

/// meatMatrix with each row repeated f times as separate PSUs; `res` holds
/// f L, so one copy's total is w L = w res / f.
fn meatExpanded(a: A, d: design.Design, res: []const f64, freq: []const f64, p: usize, units: f64) ![]f64 {
    const nh = try a.alloc(f64, d.strata());
    @memset(nh, 0);
    const mean = try a.alloc(f64, d.strata() * p);
    @memset(mean, 0);
    for (0..d.kept.len) |k| {
        const h = d.psu_stratum[d.psu[k]];
        nh[h] += freq[k];
        for (0..p) |j| mean[h * p + j] += d.weight[k] * res[k * p + j];
    }
    for (0..d.strata()) |h| for (0..p) |j| {
        mean[h * p + j] /= nh[h];
    };
    const g = try a.alloc(f64, p * p);
    @memset(g, 0);
    for (0..d.kept.len) |k| {
        const h = d.psu_stratum[d.psu[k]];
        if (nh[h] <= 1) continue;
        const factor = freq[k] * nh[h] * d.stratum_fpc[h] / (nh[h] - 1);
        for (0..p) |r| for (0..p) |c| {
            const er = d.weight[k] * res[k * p + r] / freq[k] - mean[h * p + r];
            const ec = d.weight[k] * res[k * p + c] / freq[k] - mean[h * p + c];
            g[r * p + c] += factor * er * ec;
        };
    }
    const pf: f64 = @floatFromInt(p);
    for (g) |*v| v.* *= (units - 1) / (units - pf);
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

pub const Result = struct {
    d: design.Design,
    /// Observations read and the sum of their valid (positive) weights.
    read: usize,
    sum_weights_read: f64,
    /// Observations used (rows of `d`), their frequency total and weighted
    /// frequency total; without FREQ the frequency is 1.
    n: usize,
    units: f64,
    weighted_units: f64,
    /// FREQ totals read: every row with a valid frequency, including rows
    /// excluded by MODEL values (SAS 9.4 run).
    freq_read: f64 = 0,
    wfreq_read: f64 = 0,
    /// Observations excluded for missing values (Variance Estimation note).
    excluded: bool,
    events: f64,
    weighted_events: f64,
    beta: []const f64,
    covariance: []const f64,
    neg2ll: f64,
    neg2ll_null: f64,
    df: usize,
    lr: f64,
    lr_adj: f64,
    wald: f64,
    /// Sum of the sampling weights of the rows in the fit (NOMCAR rows out).
    sum_weights_used: f64 = 0,
    /// Design Summary counts (see plan).
    n_strata: usize = 0,
    n_clusters: usize = 0,
    /// ATRISK rows: event time, weighted risk set, weighted events.
    risk: []const [3]f64 = &.{},
    /// A BY group without valid observations: its ERROR text; no listing.
    group_error: ?[]const u8 = null,
    /// The fit stopped on ABSGCONV=1E-5 rather than GCONV=1E-8.
    absgconv: bool = false,
};

fn isCensored(s: Spec, v: f64) bool {
    for (s.censor_values) |c| if (c == v) return true;
    return false;
}

/// Fit and inference for one validated design. `rows` are the rows given to
/// `design.build`; `freq` holds the truncated frequency of every kept row.
/// `ok[k]` is false for a design row kept only for NOMCAR (a missing MODEL
/// value): it is outside the fit, its residual is zero, and it still counts
/// in the strata, clusters and the (n-1)/(n-p) factor (p.10043, SAS 9.4 run).
pub fn analyze(cx: proc.ProcCtx, s: Spec, rows: []const []const Value, d: design.Design, freq: []const f64, ok: []const bool) diag.Error!Result {
    const a = cx.arena;
    var n: usize = 0;
    for (ok) |o| n += @intFromBool(o);
    const p = s.covariates.len;
    const x = try a.alloc(f64, n * p);
    const time = try a.alloc(f64, n);
    const event = try a.alloc(bool, n);
    // A frequency f repeats the observation f times inside its own PSU, so
    // it multiplies the sampling weight in every sum (p.10024).
    const wf = try a.alloc(f64, n);
    var events: f64 = 0;
    var wevents: f64 = 0;
    var units: f64 = 0;
    var wunits: f64 = 0;
    var design_units: f64 = 0;
    var sum_used: f64 = 0;
    var k: usize = 0;
    for (d.kept, 0..) |r, dk| {
        design_units += freq[dk];
        if (!ok[dk]) continue;
        for (s.covariates, 0..) |c, j| x[k * p + j] = rows[r][c].num;
        time[k] = rows[r][s.time.?].num;
        event[k] = if (s.censor) |c| !isCensored(s, rows[r][c].num) else true;
        wf[k] = d.weight[dk] * freq[dk];
        sum_used += d.weight[dk];
        units += freq[dk];
        wunits += wf[k];
        if (event[k]) {
            events += freq[dk];
            wevents += wf[k];
        }
        k += 1;
    }
    const risk = if (s.atrisk) try riskSet(a, time, event, wf) else &.{};
    if (p == 0) return .{ .d = d, .read = 0, .sum_weights_read = 0, .sum_weights_used = sum_used, .n = n, .units = units, .weighted_units = wunits, .excluded = false, .events = events, .weighted_events = wevents, .beta = &.{}, .covariance = &.{}, .neg2ll = 0, .neg2ll_null = 0, .df = 0, .lr = 0, .lr_adj = 0, .wald = 0, .risk = risk };
    if (events == 0) return gap(cx, s.model_line, "the listing for data without events is not implemented", .{});
    const cox: Cox = .{ .n = n, .p = p, .x = x, .time = time, .event = event, .weight = wf };
    const f = fit(a, cox) catch |e| switch (e) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return gap(cx, s.model_line, "the listing for a model with a singular information matrix is not implemented", .{}),
    };
    if (!f.converged) return gap(cx, s.model_line, "the listing for a model without convergence is not implemented", .{});
    const bread = invert(a, f.info, p) catch return gap(cx, s.model_line, "the listing for a model with a singular information matrix is not implemented", .{});
    const fitted = try cox.scoreResiduals(a, f.beta);
    // e_hij = w_hij f_hij L_hij: fold the frequency into the residual and
    // let meatMatrix apply the sampling weight; NOMCAR rows stay zero.
    const res = try a.alloc(f64, d.kept.len * p);
    @memset(res, 0);
    k = 0;
    for (0..d.kept.len) |dk| {
        if (!ok[dk]) continue;
        for (0..p) |j| res[dk * p + j] = fitted[k * p + j] * freq[dk];
        k += 1;
    }
    // Without CLUSTER every frequency copy is its own PSU: n_h and the
    // design df count frequencies (SAS 9.4 runs: df = sum(f) - strata).
    const expand = s.freq != null and s.roles.clusters.len == 0;
    const meat = if (expand) try meatExpanded(a, d, res, freq, p, design_units) else try meatMatrix(a, d, res, p, design_units);
    const cov = try sandwich(a, bread, meat, p);
    const df: usize = if (expand) @as(usize, @intFromFloat(design_units)) - d.strata() else d.clusters() - d.strata();
    const lr = 2 * (f.ll - f.ll0);
    // Generalized design effect (p.10055): V_srswr = I^-1 sum(w)/n; with one
    // parameter its single eigenvalue is V / V_srswr and a^2 = 0 (p.10057).
    const deff = cov[0] / (bread[0] * wunits / units);
    return .{
        .absgconv = f.absgconv,
        .d = d,
        .read = 0,
        .sum_weights_read = 0,
        .n = n,
        .units = units,
        .weighted_units = wunits,
        .excluded = false,
        .events = events,
        .weighted_events = wevents,
        .beta = f.beta,
        .covariance = cov,
        .neg2ll = -2 * f.ll,
        .neg2ll_null = -2 * f.ll0,
        .df = df,
        .lr = lr,
        .lr_adj = (units / wunits) * lr / deff,
        // DF=PARMADJ, p = 1: F = (d-p+1) Q/(p d) = Q with d-p+1 = d.
        .wald = f.beta[0] * f.beta[0] / cov[0],
        .sum_weights_used = sum_used,
        .risk = risk,
    };
}

/// Risk Set Sum of Weights (ATRISK): every distinct event time in ascending
/// order with the weighted size of its risk set (time >= t) and its weighted
/// events; FREQ multiplies the weight (SAS 9.4 runs).
fn riskSet(a: A, time: []const f64, event: []const bool, wf: []const f64) ![]const [3]f64 {
    var times: std.ArrayList(f64) = .empty;
    for (time, event) |t, e| if (e) try times.append(a, t);
    std.mem.sort(f64, times.items, {}, std.sort.asc(f64));
    var out: std.ArrayList([3]f64) = .empty;
    for (times.items, 0..) |t, i| {
        if (i > 0 and times.items[i - 1] == t) continue;
        var at_risk: f64 = 0;
        var ev: f64 = 0;
        for (time, event, wf) |u, e, w| {
            if (u >= t) at_risk += w;
            if (e and u == t) ev += w;
        }
        try out.append(a, .{ t, at_risk, ev });
    }
    return out.items;
}

/// Statement-level restrictions of the verified listing, raised before any
/// group is analyzed so a BY request never reports a group data error first.
fn checkSupported(cx: proc.ProcCtx, s: Spec) diag.Error!void {
    // Without covariates SAS 9.4 prints the tables up to the event summaries,
    // then ERROR "No nonsingular parameters to estimate." (see run).
    if (s.covariates.len > 1) return gap(cx, s.model_line, "models with more than one parameter (eigenvalue adjusted likelihood ratio and PARMADJ Wald tests) are not implemented", .{});
    // Without WEIGHT every weight is 1; without STRATA one stratum; without
    // CLUSTER every observation is its own PSU (p.10052).
}

/// A stratum with one cluster contributes no variance (meatMatrix) and SAS
/// warns per stratum, numbering the levels in sorted order (SAS 9.4 runs).
fn warnSinglePsu(cx: proc.ProcCtx, s: Spec, rows: []const []const Value, d: design.Design) diag.Error!void {
    // Levels are numbered in the sorted order of the STRATA values, the
    // first variable major; a missing value sorts first (SAS 9.4 runs with
    // numeric, character and two STRATA variables).
    var levels: std.ArrayList(usize) = .empty;
    for (d.stratum_psus, 0..) |n, h| {
        if (n != 1) continue;
        const v = rows[d.stratum_rep[h]];
        var level: usize = 1;
        for (d.stratum_rep) |o| {
            if (strataLess(s, rows[o], v)) level += 1;
        }
        try levels.append(cx.arena, level);
    }
    std.mem.sort(usize, levels.items, {}, std.sort.asc(usize));
    for (levels.items) |level| {
        try cx.diags.warn(0, "Stratum level {d} contains only a single cluster. Single-cluster strata are not included in the variance estimates.", .{level});
    }
}

fn strataLess(s: Spec, x: []const Value, y: []const Value) bool {
    for (s.roles.strata) |c| {
        const order: std.math.Order = switch (x[c]) {
            .num => |u| blk: {
                const v = y[c].num;
                if (std.math.isNan(u) and std.math.isNan(v)) break :blk .eq;
                if (std.math.isNan(u)) break :blk .lt;
                if (std.math.isNan(v)) break :blk .gt;
                break :blk std.math.order(u, v);
            },
            .str => |u| std.mem.order(u8, std.mem.trimEnd(u8, u, " "), std.mem.trimEnd(u8, y[c].str, " ")),
        };
        if (order != .eq) return order == .lt;
    }
    return false;
}

/// One analysis group (the whole input, or one BY group).
pub fn plan(cx: proc.ProcCtx, s: Spec, rows: []const []const Value) diag.Error!Result {
    const a = cx.arena;
    var sum_read: f64 = 0;
    var kept: std.ArrayList([]const Value) = .empty;
    var freq_of: std.ArrayList(f64) = .empty;
    var ok_of: std.ArrayList(bool) = .empty;
    var with_missing: std.ArrayList([]const Value) = .empty;
    var model_missing: usize = 0;
    var freq_bad: usize = 0;
    var freq_read: f64 = 0;
    var wfreq_read: f64 = 0;
    for (rows) |obs| {
        const w = if (s.roles.weight) |c| obs[c].num else 1;
        // Sum of Weights Read counts the positive weights only (SAS 9.4 run:
        // a negative weight is excluded and not read).
        if (w > 0) sum_read += w;
        if (obs[s.time.?].num < 0) return gap(cx, 0, "the listing for observations excluded by negative failure times is not verified", .{});
        // Missing MODEL values exclude the observation (p.10043).
        var bad = std.math.isNan(obs[s.time.?].num) or (if (s.censor) |c| std.math.isNan(obs[c].num) else false);
        for (s.covariates) |c| bad = bad or std.math.isNan(obs[c].num);
        var f: f64 = 1;
        if (s.freq) |c| {
            f = @trunc(obs[c].num);
            // A missing or nonpositive frequency excludes the observation
            // (p.10024); its weight is still read (SAS 9.4 run).
            if (!(f >= 1)) {
                freq_bad += 1;
                continue;
            }
            freq_read += f;
            // Like Sum of Weights Read: valid weights only (SAS 9.4 run).
            if (w > 0) wfreq_read += w * f;
        }
        if (bad) model_missing += 1;
        try with_missing.append(a, obs);
        // NOMCAR keeps the row in the design (p.10043); it stays out of
        // the fit and of every count of used observations (SAS 9.4 run).
        if (bad and !s.nomcar) continue;
        try kept.append(a, obs);
        try freq_of.append(a, f);
        try ok_of.append(a, !bad);
    }
    const d = try design.build(a, kept.items, s.roles);
    // Every observation excluded by its WEIGHT: "No nonmissing
    // observations."; excluded by MODEL, STRATA or CLUSTER values (also
    // under NOMCAR when no row has every MODEL value): "No valid
    // observations present." (SAS 9.4 runs). Without BY no listing at all;
    // in a BY group only that group is skipped, the others print.
    var used_rows: usize = 0;
    for (ok_of.items) |o| used_rows += @intFromBool(o);
    if (d.kept.len == 0 or used_rows == 0) {
        const msg = if (d.kept.len == 0 and d.bad_weight == rows.len) "No nonmissing observations." else "No valid observations present.";
        if (s.by_cols.len == 0) return cx.diags.fail(error.ParseError, 0, "PROC SURVEYPHREG: {s}", .{msg});
        return .{ .d = d, .read = rows.len, .sum_weights_read = 0, .n = 0, .units = 0, .weighted_units = 0, .excluded = true, .events = 0, .weighted_events = 0, .beta = &.{}, .covariance = &.{}, .neg2ll = 0, .neg2ll_null = 0, .df = 0, .lr = 0, .lr_adj = 0, .wald = 0, .group_error = msg };
    }
    const freq = try a.alloc(f64, d.kept.len);
    const ok = try a.alloc(bool, d.kept.len);
    var used: usize = 0;
    for (d.kept, 0..) |r, k| {
        freq[k] = freq_of.items[r];
        ok[k] = ok_of.items[r];
        used += @intFromBool(ok[k]);
    }
    const excluded = model_missing + d.bad_weight + d.bad_design + freq_bad;
    // Every exclusion (MODEL, WEIGHT, STRATA, CLUSTER, FREQ) gives the
    // "Missing Values Excluded" row (SAS 9.4 runs), NOMCAR its own row.
    // No WARNING without covariates (SAS 9.4 run: the step stops first).
    if (d.singlePsuStratum() and s.covariates.len > 0) try warnSinglePsu(cx, s, kept.items, d);
    // The Design Summary and the design df still count a CLUSTER whose every
    // row lacks a MODEL value when its stratum has used rows, while the
    // variance sums only the used rows. A stratum without used rows is not
    // counted, nor are its clusters; without CLUSTER only used rows count
    // (SAS 9.4 runs: "Number of Clusters 6", df 4 and the 5-cluster standard
    // error; an empty stratum gives 1 stratum, 3 clusters).
    var n_clusters = d.clusters();
    if (!s.nomcar and model_missing > 0 and s.roles.clusters.len > 0) {
        const all = try design.build(a, with_missing.items, s.roles);
        n_clusters = 0;
        for (all.stratum_rep, 0..) |o, h2| {
            for (d.stratum_rep) |u| {
                const x = with_missing.items[o];
                const y = kept.items[u];
                if (!strataLess(s, x, y) and !strataLess(s, y, x)) {
                    n_clusters += all.stratum_psus[h2];
                    break;
                }
            }
        }
    }
    if (d.clusters() == d.strata() and s.covariates.len > 0) return gap(cx, 0, "inference with zero design degrees of freedom is not implemented", .{});
    var r = try analyze(cx, s, kept.items, d, freq, ok);
    r.n_strata = d.strata();
    r.n_clusters = n_clusters;
    if (s.covariates.len > 0 and !(s.freq != null and s.roles.clusters.len == 0)) r.df = n_clusters - d.strata();
    r.read = rows.len;
    r.sum_weights_read = sum_read;
    r.freq_read = freq_read;
    r.wfreq_read = wfreq_read;
    r.excluded = excluded > 0;
    r.n = used;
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
fn pvalue(a: A, p: f64) ![]const u8 {
    if (p < 0.0001) return "<.0001";
    return fixed(a, p, 4);
}
fn count(a: A, v: usize) ![]const u8 {
    return std.fmt.allocPrint(a, "{d}", .{v});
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
    const cols = ds.columns.items;
    var b: Out = .empty;
    try b.appendSlice(a, "\nThe SURVEYPHREG Procedure\n\n");
    const upper = try std.ascii.allocUpperString(a, s.data_name);
    const dsname = if (std.mem.indexOfScalar(u8, upper, '.') == null) try std.fmt.allocPrint(a, "WORK.{s}", .{upper}) else upper;
    // Value column at least 8 wide (the reference's WORK.FQ / BRESLOW rows).
    var width: usize = @max(32, 24 + dsname.len);
    const fname = if (s.freq) |c| cols[c].name else "";
    const wname = if (s.roles.weight) |c| cols[c].name else "";
    const sname = if (s.roles.strata.len > 0) cols[s.roles.strata[0]].name else "";
    const cname = if (s.roles.clusters.len > 0) cols[s.roles.clusters[0]].name else "";
    const names = [_][]const u8{ cols[s.time.?].name, if (s.censor) |c| cols[c].name else "", wname, sname, cname, "BRESLOW", fname };
    for (names) |nm| width = @max(width, 24 + nm.len);
    var cvb: Out = .empty;
    for (s.censor_values, 0..) |v, k| {
        if (k > 0) try cvb.appendSlice(a, "  ");
        try cvb.appendSlice(a, try format.bestNum(a, v));
    }
    const cv = cvb.items;
    for (s.roles.strata) |c| width = @max(width, 24 + cols[c].name.len);
    for (s.roles.clusters) |c| width = @max(width, 24 + cols[c].name.len);
    width = @max(width, 24 + cv.len);
    try centered(a, &b, "Model Information", width);
    try b.append(a, '\n');
    try pair(cx, &b, "Data Set", dsname, 24, width);
    try pair(cx, &b, "Dependent Variable", names[0], 24, width);
    // Without a censoring variable every time is an event and both rows
    // are omitted (SAS 9.4 run).
    if (s.censor != null) {
        try pair(cx, &b, "Censoring Variable", names[1], 24, width);
        try pair(cx, &b, "Censoring Value(s)", cv, 24, width);
    }
    if (s.roles.weight != null) try pair(cx, &b, "Weight Variable", names[2], 24, width);
    if (s.freq != null) try pair(cx, &b, "Frequency Variable", fname, 24, width);
    // Several variables: plural label, one name per line (SAS 9.4 run).
    for (s.roles.strata, 0..) |c, k| try pair(cx, &b, if (k > 0) "" else if (s.roles.strata.len > 1) "Stratum Variables" else "Stratum Variable", cols[c].name, 24, width);
    for (s.roles.clusters, 0..) |c, k| try pair(cx, &b, if (k > 0) "" else if (s.roles.clusters.len > 1) "Cluster Variables" else "Cluster Variable", cols[c].name, 24, width);
    try pair(cx, &b, "Ties Handling", names[5], 24, width);
    try b.appendSlice(a, "\n\n");
    const sw = try format.bestNum(a, r.sum_weights_used);
    try row(cx, &b, 44, "Number of Observations Read", &.{try count(a, r.read)}, &.{44});
    try row(cx, &b, 44, "Number of Observations Used", &.{try count(a, r.n)}, &.{44});
    if (s.roles.weight != null) {
        try row(cx, &b, 44, "Sum of Weights Read", &.{try format.bestNum(a, r.sum_weights_read)}, &.{44});
        try row(cx, &b, 44, "Sum of Weights Used", &.{sw}, &.{44});
    }
    if (s.freq != null) {
        const fu = try format.bestNum(a, r.units);
        const wu = try format.bestNum(a, r.weighted_units);
        try row(cx, &b, 44, "Sum of Frequencies Read", &.{try format.bestNum(a, r.freq_read)}, &.{44});
        try row(cx, &b, 44, "Sum of Frequencies Used", &.{fu}, &.{44});
        // Without WEIGHT both weighted rows are omitted (SAS 9.4 run).
        if (s.roles.weight != null) {
            try row(cx, &b, 44, "Sum of Weighted Frequencies Read", &.{try format.bestNum(a, r.wfreq_read)}, &.{44});
            try row(cx, &b, 44, "Sum of Weighted Frequencies Used", &.{wu}, &.{44});
        }
    }
    // Design Summary (SAS 9.4 runs): both rows in 32 columns; a single row
    // is label + 14 columns wide; without STRATA and CLUSTER no table.
    const has_s = s.roles.strata.len > 0;
    const has_c = s.roles.clusters.len > 0;
    if (has_s and has_c) {
        try b.appendSlice(a, "\n\n         Design Summary\n\n");
        try row(cx, &b, 32, "Number of Strata", &.{try count(a, r.n_strata)}, &.{32});
        try row(cx, &b, 32, "Number of Clusters", &.{try count(a, r.n_clusters)}, &.{32});
    } else if (has_s) {
        try b.appendSlice(a, "\n\n        Design Summary\n\n");
        try row(cx, &b, 30, "Number of Strata", &.{try count(a, r.n_strata)}, &.{30});
    } else if (has_c) {
        try b.appendSlice(a, "\n\n         Design Summary\n\n");
        try row(cx, &b, 32, "Number of Clusters", &.{try count(a, r.n_clusters)}, &.{32});
    }
    try b.appendSlice(a, "\n\nSummary of the Number of Event and Censored Values\n \n                                     Percent\n   Total       Event    Censored    Censored\n\n");
    try row(cx, &b, 44, "", &.{ try format.bestNum(a, r.units), try format.bestNum(a, r.events), try format.bestNum(a, r.units - r.events), try fixed(a, 100 * (r.units - r.events) / r.units, 2) }, &.{ 8, 20, 32, 44 });
    const sumw = r.weighted_units;
    if (s.roles.weight != null) try b.appendSlice(a, "\n\nSummary of the Weighted Number of Event and Censored Values\n \n                                     Percent\n   Total       Event    Censored    Censored\n\n");
    if (s.roles.weight != null) try row(cx, &b, 44, "", &.{ try format.bestNum(a, sumw), try format.bestNum(a, r.weighted_events), try format.bestNum(a, sumw - r.weighted_events), try fixed(a, 100 * (sumw - r.weighted_events) / sumw, 2) }, &.{ 8, 20, 32, 44 });
    if (s.atrisk) {
        // Verified layout (SAS 9.4 runs): the time column is 9 wide with the
        // name right-aligned, then two 14-column fields; the title is
        // centered, rounding the left margin up. The name header follows
        // riskHeader (rule and evidence there); names outside its verified
        // domain are a loud gap.
        const tname = cols[s.time.?].name;
        const hd = riskHeader(tname) orelse return gap(cx, 0, "the Risk Set Sum of Weights header for time variable {s} is not verified ('__', a lowercase-to-uppercase change, or three or more '_' wrapping into three or more lines, in a name longer than 9)", .{tname});
        const tw = hd.width;
        try b.appendSlice(a, "\n\n");
        try b.appendNTimes(a, ' ', (tw + 28 - 23 + 1) / 2);
        try b.appendSlice(a, "Risk Set Sum of Weights\n \n");
        for (hd.lines[0..hd.n], 0..) |ln, k| {
            if (k > 0) try b.append(a, '\n');
            try b.appendNTimes(a, ' ', tw - ln.len);
            try b.appendSlice(a, ln);
        }
        try b.appendSlice(a, "       At Risk         Event\n\n");
        for (r.risk) |rs| try row(cx, &b, tw + 28, "", &.{ try format.bestNum(a, rs[0]), try format.bestNum(a, rs[1]), try format.bestNum(a, rs[2]) }, &.{ tw, tw + 14, tw + 28 });
    }
    if (s.covariates.len == 0) {
        try out.appendSlice(a, b.items);
        return;
    }
    if (s.nomcar) {
        try b.appendSlice(a, "\n\n      Variance Estimation\n\nMethod            Taylor Series\nMissing Values           NOMCAR\n\n\n");
    } else if (r.excluded) {
        try b.appendSlice(a, "\n\n      Variance Estimation\n\nMethod            Taylor Series\nMissing Values         Excluded\n\n\n");
    } else try b.appendSlice(a, "\n\n  Variance Estimation\n\nMethod    Taylor Series\n\n\n");
    try b.appendSlice(a, "         Model Fit Statistics\n \n                 Without           With\nCriterion     Covariates     Covariates\n\n");
    const pf: f64 = @floatFromInt(s.covariates.len);
    try row(cx, &b, 39, "-2 LOG L", &.{ try fixed(a, r.neg2ll_null, 3), try fixed(a, r.neg2ll, 3) }, &.{ 24, 39 });
    try row(cx, &b, 39, "AIC", &.{ try fixed(a, r.neg2ll_null, 3), try fixed(a, r.neg2ll + 2 * pf, 3) }, &.{ 24, 39 });
    try b.appendSlice(a, "\n\n                 Testing Global Null Hypothesis: BETA=0\n \n                                    Test       Num       Den\nTest                           Statistic        DF        DF     p-Value\n\n");
    const dfs = try count(a, r.df);
    try row(cx, &b, 72, "Likelihood Ratio (Unadj.)", &.{ try fixed(a, r.lr, 4), "1", "Infty", try pvalue(a, lifetest.chiProbability(r.lr, 1)) }, &.{ 40, 50, 60, 72 });
    try row(cx, &b, 72, "Likelihood Ratio (Adj.)", &.{ try fixed(a, r.lr_adj, 4), "1", "Infty", try pvalue(a, lifetest.chiProbability(r.lr_adj, 1)) }, &.{ 40, 50, 60, 72 });
    try row(cx, &b, 72, "Wald", &.{ try fixed(a, r.wald, 4), "1", dfs, try pvalue(a, reg.fProbability(r.wald, 1, r.df)) }, &.{ 40, 50, 60, 72 });
    try b.appendSlice(a, "\n\n                      Analysis of Maximum Likelihood Estimates\n \n                                          Standard                             Hazard\nParameter       DF        Estimate           Error    t Value    Pr > |t|       Ratio\n\n");
    const p = s.covariates.len;
    for (0..p) |j| {
        const se = @sqrt(r.covariance[j * p + j]);
        const tv = r.beta[j] / se;
        const hr = @exp(r.beta[j]);
        if (!(hr < 999.9995)) return gap(cx, 0, "hazard ratios of 1000 or more (>999.999 display) are not implemented", .{});
        try row(cx, &b, 85, cols[s.covariates[j]].name, &.{ dfs, try fixed(a, r.beta[j], 6), try fixed(a, se, 6), try fixed(a, tv, 2), try pvalue(a, reg.tProbability(tv, r.df)), try fixed(a, hr, 3) }, &.{ 18, 34, 50, 61, 73, 85 });
    }
    try out.appendSlice(a, b.items);
}

pub fn run(cx: proc.ProcCtx, out: *Out, t: []const lex.Token) diag.Error!void {
    const s = try parse(cx, t);
    try checkSupported(cx, s);
    const ds = s.input.ds;
    const slices = try by.checkedSlices(cx.arena, ds, s.by_cols, s.by_desc, s.by_notsorted, cx.diags);
    // An empty input without BY is a data error (SAS 9.4 run: ERROR, no
    // listing); empty BY input is not verified.
    if ((slices.len == 0 or slices[0].rows.len == 0) and s.by_cols.len == 0) return cx.diags.fail(error.ParseError, 0, "PROC SURVEYPHREG: No valid observations present.", .{});
    // An empty BY input prints nothing and is no error (SAS 9.4 run).
    if (slices.len == 0 or slices[0].rows.len == 0) return;
    // Every group is computed before any text exists.
    const results = try cx.arena.alloc(Result, slices.len);
    for (slices, results) |slice, *r| r.* = try plan(cx, s, slice.rows);
    // No covariates: each group's tables through the event summaries (and
    // ATRISK), then this ERROR once per group (SAS 9.4 runs).
    for (slices, results) |slice, r| {
        if (r.group_error) |msg| {
            try cx.diags.report(.err, s.model_line, "{s}", .{msg});
            continue;
        }
        if (!s.noprint) {
            if (s.by_cols.len > 0) try by.appendLine(cx.arena, out, ds, slice.rep.?, s.by_cols);
            try render(cx, out, s, r);
        }
        if (s.covariates.len == 0) {
            try cx.diags.report(.err, s.model_line, "No nonsingular parameters to estimate.", .{});
        } else if (r.absgconv) {
            try cx.diags.note(s.model_line, "Convergence criterion (ABSGCONV=0.00001) satisfied.", .{});
        } else try cx.diags.note(s.model_line, "Convergence criterion (GCONV=1E-8) satisfied.", .{});
    }
}

test "STAT-SURVEYPHREG-001 weighted Breslow partial likelihood and score residuals by hand" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // Three subjects, times 1, 2, 3, all events, z = 0, 1, 0, weights 1, 2, 1.
    // At b = 0: S0(1) = 4, S0(2) = 3, S0(3) = 1; log L0 = -log 4 - 2 log 3 - 0.
    const c: Cox = .{ .n = 3, .p = 1, .x = &.{ 0, 1, 0 }, .time = &.{ 1, 2, 3 }, .event = &.{ true, true, true }, .weight = &.{ 1, 2, 1 } };
    var u: [1]f64 = undefined;
    var info: [1]f64 = undefined;
    const ll = try c.evaluate(a, &.{0}, &u, &info);
    try std.testing.expectApproxEqAbs(-@log(4.0) - 2 * @log(3.0), ll, 1e-12);
    // Zbar(1) = 2/4, Zbar(2) = 2/3, Zbar(3) = 0. U = 1(0-1/2) + 2(1-2/3) + 0 = 1/6.
    try std.testing.expectApproxEqAbs(1.0 / 6.0, u[0], 1e-12);
    // I = 1(1/2 - 1/4) + 2(2/3 - 4/9) + 1(0) = 1/4 + 4/9.
    try std.testing.expectApproxEqAbs(0.25 + 4.0 / 9.0, info[0], 1e-12);
    const res = try c.scoreResiduals(a, &.{0});
    // L_1 = (0 - 1/2) - 1/4 (0 - 1/2) = -3/8.
    try std.testing.expectApproxEqAbs(-0.375, res[0], 1e-12);
    // L_2 = (1 - 2/3) - [1/4 (1 - 1/2) + 2/3 (1 - 2/3)] = 1/3 - 1/8 - 2/9.
    try std.testing.expectApproxEqAbs(1.0 / 3.0 - 0.125 - 2.0 / 9.0, res[1], 1e-12);
    // The weighted residuals sum to the score.
    try std.testing.expectApproxEqAbs(u[0], res[0] + 2 * res[1] + res[2], 1e-12);
}

test "STAT-SURVEYPHREG-001 fit reaches a zero score" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const c: Cox = .{ .n = 5, .p = 1, .x = &.{ 1, 3, 2, 5, 4 }, .time = &.{ 2, 1, 4, 3, 5 }, .event = &.{ true, true, false, true, true }, .weight = &.{ 1, 2, 1, 1.5, 1 } };
    const f = try fit(a, c);
    try std.testing.expect(f.converged);
    var u: [1]f64 = undefined;
    var info: [1]f64 = undefined;
    _ = try c.evaluate(a, f.beta, &u, &info);
    try std.testing.expectApproxEqAbs(@as(f64, 0), u[0], 1e-6);
    try std.testing.expect(f.ll >= f.ll0);
}

/// ATRISK time-column header: width and right-aligned lines of the time
/// variable name. Rule settled from SAS 9.4 runs of invented names: every
/// one-'_' name of length 10-32 at every '_' position plus 175 two-'_'
/// names (658); 130 held-out names (two mispredicted, which fixed the
/// two-piece choice below); then 120 further held-out names with one or two
/// '_' predicted before the run, all matching:
/// - a break may follow '_' at index p (never the last character) when
///   5*(p - s) > len, s = start of the current line;
/// - pieces: from s = 0, while more than 9 characters remain, cut at the
///   first allowed break; N = widest piece, column width C = max(9, N);
/// - two pieces: the earliest allowed break with first line >= second and
///   both <= C, else the last allowed break fitting C;
/// - three or more: greedy from the left, the last allowed break with
///   p - s <= N and p + 1 - s <= C, else the first allowed break.
/// Returns null (loud gap) for names longer than 9 with '__', with a
/// lowercase letter followed by an uppercase one (SAS also breaks before
/// such a capital; 155 held-out mixed-case names unmodelled), or with three
/// or more '_' that need three or more pieces (5 of 52 such SAS
/// observations mispredicted; all 71 with one or two pieces match).
const RiskHeader = struct { width: usize, lines: [3][]const u8 = undefined, n: usize = 1 };
fn riskHeader(t: []const u8) ?RiskHeader {
    const n = t.len;
    var h: RiskHeader = .{ .width = @max(9, n) };
    h.lines[0] = t;
    if (n <= 9) return h;
    if (std.mem.indexOf(u8, t, "__") != null) return null;
    for (t[1..], 1..) |ch, i| if (std.ascii.isUpper(ch) and std.ascii.isLower(t[i - 1])) return null;
    const allow = struct {
        fn f(x: []const u8, p: usize, s: usize) bool {
            return x[p] == '_' and p + 1 < x.len and 5 * (p - s) > x.len;
        }
    }.f;
    var s: usize = 0;
    var wide: usize = 0;
    var k: usize = 1;
    while (n - s > 9) {
        const p = for (s..n) |q| {
            if (allow(t, q, s)) break q;
        } else break;
        wide = @max(wide, p + 1 - s);
        s = p + 1;
        k += 1;
    }
    wide = @max(wide, n - s);
    const c = @max(9, wide);
    h.width = c;
    if (k == 1) return h;
    if (k >= 3 and std.mem.count(u8, t, "_") > 2) return null;
    if (k == 2) {
        var first_half: ?usize = null;
        var last: usize = 0;
        for (0..n) |p| if (allow(t, p, 0) and p + 1 <= c and n - p - 1 <= c) {
            if (first_half == null and 2 * (p + 1) >= n) first_half = p;
            last = p;
        };
        const q = first_half orelse last;
        h.lines[0] = t[0 .. q + 1];
        h.lines[1] = t[q + 1 ..];
        h.n = 2;
        return h;
    }
    s = 0;
    h.n = 0;
    while (n - s > wide) {
        var first: ?usize = null;
        var fits: ?usize = null;
        for (s..n) |p| if (allow(t, p, s)) {
            if (first == null) first = p;
            if (p - s <= wide and p + 1 - s <= c) fits = p;
        };
        const q = fits orelse first orelse break;
        if (h.n == 2) return null; // ponytail: more than three lines never arises with at most two '_'
        h.lines[h.n] = t[s .. q + 1];
        h.n += 1;
        s = q + 1;
    }
    h.lines[h.n] = t[s..];
    h.n += 1;
    return h;
}

fn expectHeader(name: []const u8, width: usize, lines: []const []const u8) !void {
    const h = riskHeader(name).?;
    try std.testing.expectEqual(width, h.width);
    try std.testing.expectEqual(lines.len, h.n);
    for (lines, 0..) |ln, k| try std.testing.expectEqualStrings(ln, h.lines[k]);
}

test "STAT-SURVEYPHREG-001 ATRISK time header wrapping matches SAS 9.4" {
    // Widths and lines read from SAS 9.4 listings of each name (invented
    // names; the last two were predicted wrongly by an earlier rule).
    try expectHeader("a_bcdefghi", 10, &.{ "a_bcdefghi" });
    try expectHeader("abc_defghi", 9, &.{ "abc_", "defghi" });
    try expectHeader("abcde_fghijklmnopqrst", 15, &.{ "abcde_", "fghijklmnopqrst" });
    try expectHeader("abcde_fghijklmnopqrstuvwx", 25, &.{ "abcde_fghijklmnopqrstuvwx" });
    try expectHeader("abcdef_ghijklmnopqrstuvwxyz012", 30, &.{ "abcdef_ghijklmnopqrstuvwxyz012" });
    try expectHeader("abcdefghijklmnopq_", 18, &.{ "abcdefghijklmnopq_" });
    try expectHeader("abcdefghijklmnopqr_s", 19, &.{ "abcdefghijklmnopqr_", "s" });
    try expectHeader("abcde_f_ghij", 9, &.{ "abcde_", "f_ghij" });
    try expectHeader("abc_defg_hij", 9, &.{ "abc_defg_", "hij" });
    try expectHeader("abcdefg_hi_jklmnopqrstuv", 16, &.{ "abcdefg_hi_", "jklmnopqrstuv" });
    try expectHeader("abc_defgh_ijkl", 9, &.{ "abc_", "defgh_", "ijkl" });
    try expectHeader("abcd_efg_hijklmno", 12, &.{ "abcd_efg_", "hijklmno" });
    try expectHeader("abcde_fghijklm_nopqrs", 9, &.{ "abcde_", "fghijklm_", "nopqrs" });
    try expectHeader("ufjt_yvi_zmd", 9, &.{ "ufjt_yvi_", "zmd" });
    try expectHeader("wcdv_o9_k2d", 9, &.{ "wcdv_o9_", "k2d" });
    // Outside the verified domain: loud gap.
    try std.testing.expect(riskHeader("x_y_z_w_v_u_t_s_r_q") == null);
    try std.testing.expect(riskHeader("abc__defghijkl") == null);
    try std.testing.expect(riskHeader("survTimeLong") == null);
    try expectHeader("abc_def_ghi_jkl", 9, &.{ "abc_def_", "ghi_jkl" });
    try expectHeader("t_a_very_long", 9, &.{ "t_a_very_", "long" });
    try std.testing.expect(riskHeader("ninechars").?.width == 9);
}

test "STAT-SURVEYPHREG-001 ATRISK risk set sums by hand" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    // Times 3, 1, 3, 2 (the 2 censored), weights 1, 2, 4, 8: event times 1
    // and 3; risk sets 15 and 5; weighted events 2 and 5.
    const r = try riskSet(arena.allocator(), &.{ 3, 1, 3, 2 }, &.{ true, true, true, false }, &.{ 1, 2, 4, 8 });
    try std.testing.expectEqual(@as(usize, 2), r.len);
    try std.testing.expectEqualSlices(f64, &.{ 1, 15, 2 }, &r[0]);
    try std.testing.expectEqualSlices(f64, &.{ 3, 5, 5 }, &r[1]);
}
