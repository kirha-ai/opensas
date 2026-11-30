//! PROC POWER TWOSAMPLEWILCOXON TEST=WMW, O'Brien-Castelloe approximation
//! for ORDINAL distributions (S154 physical pp.7842-7847 statement,
//! pp.7915-7917 formulas). Values of both distributions are pooled into C
//! categories; with Rs/Rd the concordant/discordant-plus-half-tie
//! probabilities, WMWodds = Pc/Pd and
//!   SE(log odds) sqrt(N) = (2/Pd) sqrt(sum w_i p_ij (odds Rd_ij - Rs_ij)^2) / odds.
//! The null SE uses the pooled marginal w1 p1j + w2 p2j for both groups.
//! With delta* = log(odds)/(SE sqrt(N)) and r = SE_H0/SE, two-sided power
//! P(chi2(1, delta*^2 N) >= r^2 z^2) = Phi(s - r z) + Phi(-s - r z), s =
//! |delta*| sqrt(N); one-sided Phi(s - r z_{1-alpha}).
//! Parametric VARDIST= forms (STAT-POWER-015, p.7915): each is cut into
//! NBINS bins at its k/NBINS quantiles (discrete forms: smallest support
//! point with CDF >= k/NBINS); ORDINAL values are breakpoints themselves. The
//! pooled breakpoints form right-closed bins (b_{j-1}, b_j] plus a top bin,
//! bins with no mass in either group are dropped, and each distribution's
//! bin probabilities come from its CDF. Pooled counts 1999/1200/19/13/9/6/5
//! and SIDES=U/L match SAS 9.4 batched runs of 2026-11-29.
//! ponytail: zero-probability ordinal values, NBINS= lists, GROUPNS=,
//! NFRACTIONAL, forward NPERGROUP=, sample-size adjustment, identical
//! distributions ("No solution computed") and scenario lists stay loud gaps.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const lex = @import("../lexer.zig");
const lists = @import("power_lists.zig");
const render = @import("power_render.zig");
const fns = @import("../functions.zig");
const eq = std.ascii.eqlIgnoreCase;

const Form = enum { ordinal, beta, binomial, exponential, gamma, laplace, logistic, lognormal, normal, poisson, uniform };
const Dist = struct {
    label: []const u8,
    form: Form = .ordinal,
    par: [4]f64 = .{ 0, 1, 0, 1 },
    values: []const f64 = &.{},
    probs: []const f64 = &.{},

    fn discrete(d: Dist) bool {
        return d.form == .binomial or d.form == .poisson;
    }
    /// CDF in the SAS CDF-function parameterisation (S154 p.7833).
    fn cdf(d: Dist, x: f64) f64 {
        const p = d.par;
        return switch (d.form) {
            .ordinal => blk: {
                var acc: f64 = 0;
                for (d.values, d.probs) |v, q| if (v <= x) {
                    acc += q;
                };
                break :blk acc;
            },
            .normal => phi((x - p[0]) / p[1]),
            .lognormal => if (x <= 0) 0 else phi((@log(x) - p[0]) / p[1]),
            .logistic => 1 / (1 + @exp(-(x - p[0]) / p[1])),
            .laplace => if (x < p[0]) 0.5 * @exp((x - p[0]) / p[1]) else 1 - 0.5 * @exp(-(x - p[0]) / p[1]),
            .exponential => if (x <= 0) 0 else 1 - @exp(-x / p[0]),
            .gamma => if (x <= 0) 0 else fns.gammaP(p[0], x / p[1]),
            .beta => fns.betaI((x - p[2]) / (p[3] - p[2]), p[0], p[1]),
            .uniform => if (x <= p[0]) 0 else if (x >= p[1]) 1 else (x - p[0]) / (p[1] - p[0]),
            .binomial => if (x < 0) 0 else if (@floor(x) >= p[1]) 1 else fns.betaI(1 - p[0], p[1] - @floor(x), @floor(x) + 1),
            .poisson => if (x < 0) 0 else 1 - fns.gammaP(@floor(x) + 1, p[0]),
        };
    }
    fn quantile(d: Dist, q: f64) f64 {
        if (d.discrete()) {
            var k: f64 = 0;
            while (d.cdf(k) < q) k += 1;
            return k;
        }
        if (d.form == .uniform) return d.par[0] + q * (d.par[1] - d.par[0]);
        var lo: f64 = switch (d.form) {
            .beta => d.par[2],
            .exponential, .gamma, .lognormal => 0,
            else => -1,
        };
        var hi: f64 = if (d.form == .beta) d.par[3] else 1;
        while (d.cdf(lo) >= q) lo = lo * 2 - 1;
        while (d.cdf(hi) < q) hi = hi * 2 + 1;
        for (0..200) |_| {
            const mid = lo / 2 + hi / 2;
            if (mid == lo or mid == hi) break;
            if (d.cdf(mid) < q) lo = mid else hi = mid;
        }
        return hi;
    }
};

/// Pools both distributions into ordered bins (S154 p.7915) and returns
/// their bin probabilities.
fn pool(a: std.mem.Allocator, d1: Dist, d2: Dist, nbins: f64) !struct { p1: []f64, p2: []f64 } {
    var cuts: std.ArrayList(f64) = .empty;
    for ([_]Dist{ d1, d2 }) |d| {
        if (d.form == .ordinal) {
            try cuts.appendSlice(a, d.values);
        } else {
            const b: usize = @intFromFloat(nbins);
            for (1..b) |k| try cuts.append(a, d.quantile(@as(f64, @floatFromInt(k)) / nbins));
        }
    }
    std.mem.sort(f64, cuts.items, {}, std.sort.asc(f64));
    var uniq: std.ArrayList(f64) = .empty;
    for (cuts.items) |c| {
        if (uniq.items.len > 0) {
            const last = uniq.items[uniq.items.len - 1];
            if (c - last <= 1e-9 * @max(1, @abs(c))) continue;
        }
        try uniq.append(a, c);
    }
    var p1: std.ArrayList(f64) = .empty;
    var p2: std.ArrayList(f64) = .empty;
    var f1: f64 = 0;
    var f2: f64 = 0;
    for (0..uniq.items.len + 1) |j| {
        const g1 = if (j < uniq.items.len) d1.cdf(uniq.items[j]) else 1;
        const g2 = if (j < uniq.items.len) d2.cdf(uniq.items[j]) else 1;
        const m1 = @max(0, g1 - f1);
        const m2 = @max(0, g2 - f2);
        f1 = @max(f1, g1);
        f2 = @max(f2, g2);
        if (m1 + m2 <= 1e-15) continue;
        try p1.append(a, m1);
        try p2.append(a, m2);
    }
    return .{ .p1 = p1.items, .p2 = p2.items };
}

/// Returns log(odds)/(SE*sqrt(N)) and the null-to-alternative SE ratio.
pub fn effect(a: std.mem.Allocator, p1: []const f64, p2: []const f64, w1: f64, w2: f64) !struct { delta: f64, ratio: f64 } {
    const alt = stats(p1, p2, w1, w2);
    const q = try a.alloc(f64, p1.len);
    for (q, p1, p2) |*x, u, v| x.* = w1 * u + w2 * v;
    const nul = stats(q, q, w1, w2);
    return .{ .delta = @log(alt.odds) / alt.se_log, .ratio = nul.se_log / alt.se_log };
}
fn stats(p1: []const f64, p2: []const f64, w1: f64, w2: f64) struct { odds: f64, se_log: f64 } {
    const p = [2][]const f64{ p1, p2 };
    const w = [2]f64{ w1, w2 };
    const c = p1.len;
    var pc: f64 = 0;
    var pd: f64 = 0;
    for (0..2) |i| for (0..c) |j| {
        const r = cell(p, w, i, j);
        pc += w[i] * p[i][j] * r[0];
        pd += w[i] * p[i][j] * r[1];
    };
    const odds = pc / pd;
    var sum: f64 = 0;
    for (0..2) |i| for (0..c) |j| {
        const r = cell(p, w, i, j);
        const dev = odds * r[1] - r[0];
        sum += w[i] * p[i][j] * dev * dev;
    };
    return .{ .odds = odds, .se_log = 2 / pd * @sqrt(sum) / odds };
}
/// (Rs_ij, Rd_ij), S154 p.7916.
fn cell(p: [2][]const f64, w: [2]f64, i: usize, j: usize) [2]f64 {
    var rs: f64 = 0;
    var rd: f64 = 0;
    for (0..2) |g| for (0..p[0].len) |k| {
        const prod = (@as(f64, @floatFromInt(g)) - @as(f64, @floatFromInt(i))) * (@as(f64, @floatFromInt(k)) - @as(f64, @floatFromInt(j)));
        const tie: f64 = if (g != i and k == j) 0.5 else 0;
        const m = w[g] * p[g][k];
        rs += m * ((if (prod > 0) @as(f64, 1) else 0) + tie);
        rd += m * ((if (prod < 0) @as(f64, 1) else 0) + tie);
    };
    return .{ rs, rd };
}
pub fn power(delta: f64, ratio: f64, n_total: f64, sides: f64, alpha: f64) f64 {
    const s = @sqrt(n_total) * @abs(delta);
    if (sides == 1) return phi(s - ratio * quantile(1 - alpha));
    // SIDES=U (3) / L (4): signed effect; odds > 1 means group 2 larger.
    if (sides == 3) return phi(@sqrt(n_total) * delta - ratio * quantile(1 - alpha));
    if (sides == 4) return phi(-@sqrt(n_total) * delta - ratio * quantile(1 - alpha));
    const z = quantile(1 - alpha / 2);
    return phi(s - ratio * z) + phi(-s - ratio * z);
}
fn phi(x: f64) f64 {
    const p = fns.gammaP(0.5, x * x / 2);
    return if (x >= 0) 0.5 * (1 + p) else 0.5 * (1 - p);
}
fn quantile(p: f64) f64 {
    var lo: f64 = -40;
    var hi: f64 = 40;
    for (0..200) |_| {
        const mid = lo / 2 + hi / 2;
        if (phi(mid) < p) lo = mid else hi = mid;
    }
    return lo / 2 + hi / 2;
}

fn at(t: []const lex.Token, i: usize, tag: lex.Tag) bool {
    return i < t.len and t[i].tag == tag;
}
fn invalid(cx: proc.ProcCtx, line: usize, comptime text: []const u8) diag.Error {
    return cx.diags.fail(error.ParseError, line, "PROC POWER: TWOSAMPLEWILCOXON " ++ text, .{});
}
fn gap(cx: proc.ProcCtx, line: usize, comptime text: []const u8) diag.Error {
    return proc.failGap(cx.diags, line, "PROC POWER: TWOSAMPLEWILCOXON " ++ text ++ " is not implemented", .{});
}
fn listed(name: []const u8, names: []const []const u8) bool {
    for (names) |candidate| if (eq(name, candidate)) return true;
    return false;
}
fn scalar(cx: proc.ProcCtx, t: []const lex.Token, i: *usize, line: usize) diag.Error!?f64 {
    const values = try lists.numbers(cx, t, i);
    if (values.len != 1) return gap(cx, line, "scenario lists for this option");
    return values[0];
}
fn paren(cx: proc.ProcCtx, t: []const lex.Token, i: *usize, line: usize) diag.Error![]const f64 {
    if (!at(t, i.*, .lparen)) return invalid(cx, line, "expected ( in ORDINAL");
    i.* += 1;
    var out: std.ArrayList(f64) = .empty;
    while (!at(t, i.*, .rparen)) {
        if (at(t, i.*, .eof) or at(t, i.*, .semicolon)) return invalid(cx, line, "expected ) in ORDINAL");
        const v = try lists.numbers(cx, t, i);
        for (v) |x| try out.append(cx.arena, x orelse return invalid(cx, line, "ORDINAL values must be nonmissing"));
    }
    i.* += 1;
    return out.toOwnedSlice(cx.arena);
}
fn vardist(cx: proc.ProcCtx, t: []const lex.Token, i: *usize, line: usize) diag.Error!Dist {
    if (!at(t, i.*, .lparen) or !at(t, i.* + 1, .string) or !at(t, i.* + 2, .rparen) or !at(t, i.* + 3, .eq)) return invalid(cx, line, "VARDIST requires (\"label\")=distribution(parameters)");
    const label = t[i.* + 1].text;
    i.* += 4;
    if (!at(t, i.*, .name)) return invalid(cx, line, "expected a distribution name");
    const form = t[i.*].text;
    i.* += 1;
    if (!eq(form, "ordinal")) {
        const f = std.meta.stringToEnum(Form, std.ascii.allocLowerString(cx.arena, form) catch return error.OutOfMemory) orelse return invalid(cx, line, "unknown VARDIST= distribution");
        return parametric(cx, t, i, line, label, f);
    }
    if (!at(t, i.*, .lparen)) return invalid(cx, line, "expected ORDINAL((values):(probabilities))");
    i.* += 1;
    const values = try paren(cx, t, i, line);
    if (!at(t, i.*, .colon)) return invalid(cx, line, "expected : in ORDINAL");
    i.* += 1;
    const probs = try paren(cx, t, i, line);
    if (!at(t, i.*, .rparen)) return invalid(cx, line, "expected ) after ORDINAL");
    i.* += 1;
    if (values.len != probs.len or values.len == 0) return invalid(cx, line, "ORDINAL values and probabilities differ in number");
    var sum: f64 = 0;
    for (probs) |p| {
        if (!(p >= 0 and p <= 1)) return invalid(cx, line, "ORDINAL probabilities must lie in [0,1]");
        if (p == 0) return gap(cx, line, "zero ORDINAL probabilities");
        sum += p;
    }
    if (@abs(sum - 1) > 1e-9) return invalid(cx, line, "ORDINAL probabilities must sum to 1");
    for (values[1..], 0..) |v, k| for (values[0 .. k + 1]) |u| if (u == v) return invalid(cx, line, "ORDINAL values must be distinct");
    return .{ .label = label, .values = values, .probs = probs };
}

fn parametric(cx: proc.ProcCtx, t: []const lex.Token, i: *usize, line: usize, label: []const u8, f: Form) diag.Error!Dist {
    if (!at(t, i.*, .lparen)) return invalid(cx, line, "expected ( after the distribution name");
    i.* += 1;
    var ps: std.ArrayList(f64) = .empty;
    while (true) {
        const v = try lists.numbers(cx, t, i);
        if (v.len != 1) return invalid(cx, line, "distribution parameters must be single numbers");
        try ps.append(cx.arena, v[0] orelse return invalid(cx, line, "distribution parameters must be nonmissing"));
        if (at(t, i.*, .comma)) {
            i.* += 1;
            continue;
        }
        if (at(t, i.*, .rparen)) break;
        return invalid(cx, line, "expected , or ) in distribution parameters");
    }
    i.* += 1;
    const n = ps.items.len;
    const want: [2]usize = switch (f) {
        .exponential, .poisson => .{ 1, 1 },
        .beta => .{ 2, 4 },
        else => .{ 2, 2 },
    };
    if (n < want[0] or n > want[1] or n == 3) return invalid(cx, line, "wrong number of distribution parameters");
    var d: Dist = .{ .label = label, .form = f };
    for (ps.items, 0..) |v, k| d.par[k] = v;
    const p = d.par;
    const ok = switch (f) {
        .beta => p[0] > 0 and p[1] > 0 and p[2] < p[3],
        .binomial => p[0] > 0 and p[0] < 1 and p[1] >= 1 and p[1] == @floor(p[1]),
        .exponential, .poisson => p[0] > 0,
        .gamma => p[0] > 0 and p[1] > 0,
        .laplace, .logistic, .lognormal, .normal => p[1] > 0,
        .uniform => p[0] < p[1],
        .ordinal => unreachable,
    };
    if (!ok) return invalid(cx, line, "distribution parameters out of range");
    return d;
}

pub fn statement(cx: proc.ProcCtx, out: *std.ArrayList(u8), t: []const lex.Token, i: *usize, plotonly: bool) diag.Error!void {
    const line = t[i.*].line;
    i.* += 1;
    var dists: std.ArrayList(Dist) = .empty;
    var names: ?[2][]const u8 = null;
    var sides: f64 = 2;
    var sides_explicit = false;
    var alpha: f64 = 0.05;
    var alpha_explicit = false;
    var w1: f64 = 1;
    var w2: f64 = 1;
    var weights_explicit = false;
    var target: ?f64 = null;
    var power_seen = false;
    var n: ?f64 = null;
    var size_seen = false;
    var total = false;
    var nbins: f64 = 1000;
    var nbins_explicit = false;
    while (i.* < t.len and !at(t, i.*, .semicolon) and !at(t, i.*, .eof)) {
        if (!at(t, i.*, .name)) return invalid(cx, t[i.*].line, "unexpected token");
        const name = t[i.*].text;
        const l = t[i.*].line;
        i.* += 1;
        if (eq(name, "vardist")) {
            try dists.append(cx.arena, try vardist(cx, t, i, l));
            continue;
        }
        if (listed(name, &.{ "nfractional", "nfrac" })) return gap(cx, l, "option NFRACTIONAL");
        if (!at(t, i.*, .eq)) return invalid(cx, l, "expected option=value");
        i.* += 1;
        if (eq(name, "test")) {
            if (!at(t, i.*, .name) or !eq(t[i.*].text, "wmw")) return invalid(cx, l, "unknown TEST= value");
            i.* += 1;
        } else if (eq(name, "variables") or eq(name, "vars")) {
            if (!at(t, i.*, .string) or !at(t, i.* + 1, .pipe) or !at(t, i.* + 2, .string)) return gap(cx, l, "VARIABLES= forms other than \"a\" | \"b\"");
            names = .{ t[i.*].text, t[i.* + 2].text };
            i.* += 3;
            if (at(t, i.*, .string)) return gap(cx, l, "VARIABLES= lists");
        } else if (eq(name, "sides")) {
            if (at(t, i.*, .name) and (eq(t[i.*].text, "u") or eq(t[i.*].text, "l"))) {
                sides = if (eq(t[i.*].text, "u")) 3 else 4;
                sides_explicit = true;
                i.* += 1;
                if (at(t, i.*, .number) or (at(t, i.*, .name) and (eq(t[i.*].text, "u") or eq(t[i.*].text, "l")))) return gap(cx, l, "scenario lists for this option");
                continue;
            }
            const v = (try scalar(cx, t, i, l)) orelse return invalid(cx, l, "SIDES= must be nonmissing");
            if (v != 1 and v != 2) return invalid(cx, l, "SIDES= must be 1, 2, U or L");
            sides = v;
            sides_explicit = true;
        } else if (eq(name, "alpha")) {
            alpha = (try scalar(cx, t, i, l)) orelse return invalid(cx, l, "ALPHA= must be nonmissing");
            if (!(alpha > 0 and alpha < 1)) return invalid(cx, l, "ALPHA= must be between 0 and 1");
            alpha_explicit = true;
        } else if (eq(name, "groupweights") or eq(name, "gweights")) {
            const g = try lists.groups(cx, t, i);
            if (g.first.len != 1 or g.second.len != 1) return gap(cx, l, "GROUPWEIGHTS= scenario lists");
            w1 = g.first[0] orelse return invalid(cx, l, "weights must be nonmissing");
            w2 = g.second[0] orelse return invalid(cx, l, "weights must be nonmissing");
            if (!(w1 > 0 and w2 > 0)) return invalid(cx, l, "weights must be positive");
            if (w1 != @floor(w1) or w2 != @floor(w2)) return gap(cx, l, "fractional GROUPWEIGHTS=");
            weights_explicit = true;
        } else if (eq(name, "power")) {
            if (power_seen) return gap(cx, l, "repeated POWER=");
            target = try scalar(cx, t, i, l);
            power_seen = true;
        } else if (eq(name, "ntotal") or eq(name, "npergroup") or eq(name, "nperg")) {
            if (size_seen) return invalid(cx, l, "only one sample-size option is allowed");
            n = try scalar(cx, t, i, l);
            size_seen = true;
            total = eq(name, "ntotal");
        } else if (eq(name, "nbins")) {
            nbins = (try scalar(cx, t, i, l)) orelse return invalid(cx, l, "NBINS= must be nonmissing");
            if (!(nbins >= 1) or nbins != @floor(nbins)) return invalid(cx, l, "NBINS= must be a positive integer");
            if (nbins > 100000) return gap(cx, l, "NBINS= above 100000");
            nbins_explicit = true;
        } else if (listed(name, &.{ "groupns", "gns", "outputorder" })) {
            return proc.failGap(cx.diags, l, "PROC POWER: TWOSAMPLEWILCOXON option {s} is not implemented", .{name});
        } else return invalid(cx, l, "unknown option");
    }
    if (!at(t, i.*, .semicolon)) return invalid(cx, line, "missing statement semicolon");
    i.* += 1;
    const pair = names orelse return invalid(cx, line, "requires VARIABLES=");
    var d1: ?Dist = null;
    var d2: ?Dist = null;
    for (dists.items) |d| {
        if (std.mem.eql(u8, d.label, pair[0])) d1 = d;
        if (std.mem.eql(u8, d.label, pair[1])) d2 = d;
    }
    const a = d1 orelse return invalid(cx, line, "VARIABLES= names an undefined distribution");
    const b = d2 orelse return invalid(cx, line, "VARIABLES= names an undefined distribution");
    if (!power_seen or !size_seen) return invalid(cx, line, "requires POWER= and a sample-size option");
    if ((target == null) == (n == null)) return invalid(cx, line, "exactly one of POWER= and the sample size must be missing");
    if (!total and weights_explicit) return invalid(cx, line, "GROUPWEIGHTS= requires NTOTAL=");
    if (!total and n != null) return gap(cx, line, "forward power with NPERGROUP=");
    const multiple = w1 + w2;
    if (n) |v| {
        if (!(v >= 1) or v != @floor(v)) return invalid(cx, line, "sample sizes must be positive integers");
        if (@mod(v, multiple) != 0) return gap(cx, line, "sample-size adjustment to a multiple of the group weights");
    }
    if (target) |p| if (!(p > (if (sides == 2) alpha / 2 else alpha) and p < 1)) return invalid(cx, line, "POWER= must lie between alpha and 1");
    const pooled = try pool(cx.arena, a, b, nbins);
    const p1 = pooled.p1;
    const p2 = pooled.p2;
    if (std.mem.eql(f64, p1, p2)) return gap(cx, line, "identical or degenerate distributions");
    const e = try effect(cx.arena, p1, p2, w1 / multiple, w2 / multiple);
    if (!std.math.isFinite(e.delta) or e.delta == 0) return gap(cx, line, "identical or degenerate distributions");
    // Fixed elements: supplied options in internal order, the pooled bin
    // count, then defaults (SAS 9.4 runs of 2026-11-29).
    const al = cx.arena;
    var text: std.ArrayList(u8) = .empty;
    try text.appendSlice(al, "The POWER Procedure\nWilcoxon-Mann-Whitney Test\n\nFixed Scenario Elements\n\nMethod O'Brien-Castelloe approximation\n");
    if (sides_explicit) try sidesField(al, &text, sides);
    if (nbins_explicit) try field(al, &text, "NBins per Group", nbins);
    if (alpha_explicit) try field(al, &text, "Alpha", alpha);
    try text.appendSlice(al, try std.fmt.allocPrint(al, "Group 1 Variable {s}\nGroup 2 Variable {s}\n", .{ a.label, b.label }));
    if (weights_explicit) try weights(al, &text, w1, w2);
    if (n) |v| try field(al, &text, "Total Sample Size", v);
    if (target) |p| try field(al, &text, "Nominal Power", p);
    try field(al, &text, "Pooled Number of Bins", @floatFromInt(p1.len));
    if (!sides_explicit) try sidesField(al, &text, sides);
    if (!alpha_explicit) try field(al, &text, "Alpha", alpha);
    if (total and !weights_explicit) try weights(al, &text, w1, w2);
    if (!nbins_explicit) try field(al, &text, "NBins per Group", nbins);
    try text.appendSlice(al, "\n");
    if (target) |p| {
        var hi: f64 = multiple;
        while (power(e.delta, e.ratio, hi, sides, alpha) < p) : (hi *= 2) if (hi > 1e12) return gap(cx, line, "scenarios without a finite sample-size solution");
        var lo: f64 = 0;
        for (0..200) |_| {
            const mid = lo / 2 + hi / 2;
            if (power(e.delta, e.ratio, mid, sides, alpha) < p) lo = mid else hi = mid;
        }
        var size = multiple * @max(1, @ceil(hi / multiple - 1e-9));
        while (power(e.delta, e.ratio, size, sides, alpha) < p) size += multiple;
        const pw = try render.probability(al, power(e.delta, e.ratio, size, sides, alpha));
        if (total) {
            try text.appendSlice(al, try std.fmt.allocPrint(al, "Computed N Total\n\nActual N\nPower Total\n\n{s} {d}\n\n", .{ pw, size }));
        } else {
            try text.appendSlice(al, try std.fmt.allocPrint(al, "Computed N per Group\n\nActual N per\nPower Group\n\n{s} {d}\n\n", .{ pw, size / 2 }));
        }
    } else {
        try text.appendSlice(al, try std.fmt.allocPrint(al, "Computed Power\n\nPower\n\n{s}\n\n", .{try render.probability(al, power(e.delta, e.ratio, n.?, sides, alpha))}));
    }
    if (!plotonly) try out.appendSlice(al, text.items);
}
fn field(a: std.mem.Allocator, out: *std.ArrayList(u8), label: []const u8, value: f64) !void {
    try out.appendSlice(a, try std.fmt.allocPrint(a, "{s} {d}\n", .{ label, value }));
}
fn sidesField(a: std.mem.Allocator, out: *std.ArrayList(u8), sides: f64) !void {
    if (sides <= 2) return field(a, out, "Number of Sides", sides);
    try out.appendSlice(a, if (sides == 3) "Number of Sides U\n" else "Number of Sides L\n");
}
fn weights(a: std.mem.Allocator, out: *std.ArrayList(u8), w1: f64, w2: f64) !void {
    try field(a, out, "Group 1 Weight", w1);
    try field(a, out, "Group 2 Weight", w2);
}

test "STAT-POWER-007 WMW ordinal O'Brien-Castelloe power" {
    // Independent Python transcription of p.7915-7917 (scratch, not
    // opensas output); SAS 9.4 batched run of 2026-11-29 lists 0.670,
    // 93 per group (0.903) and 0.576 for weights 1:2 at N=90.
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const p1 = [_]f64{ 0.1, 0.3, 0.4, 0.2 };
    const p2 = [_]f64{ 0.25, 0.35, 0.3, 0.1 };
    const e = try effect(a, &p1, &p2, 0.5, 0.5);
    try std.testing.expectApproxEqAbs(@as(f64, 0.669979296674386), power(e.delta, e.ratio, 100, 2, 0.05), 1e-9);
    try std.testing.expectApproxEqAbs(@as(f64, 0.9025158970139383), power(e.delta, e.ratio, 186, 2, 0.05), 1e-9);
    try std.testing.expect(power(e.delta, e.ratio, 184, 2, 0.05) < 0.9);
    const u = try effect(a, &p1, &p2, 1.0 / 3.0, 2.0 / 3.0);
    try std.testing.expectApproxEqAbs(@as(f64, 0.5762284732570235), power(u.delta, u.ratio, 90, 2, 0.05), 1e-9);
    // Identical distributions: odds 1, no effect; power equals alpha.
    const z = try effect(a, &p1, &p1, 0.5, 0.5);
    try std.testing.expectApproxEqAbs(@as(f64, 0), z.delta, 1e-12);
    try std.testing.expectApproxEqAbs(@as(f64, 0.05), power(z.delta, z.ratio, 100, 2, 0.05), 1e-9);
}

test "STAT-POWER-015 WMW parametric binning and SIDES=U/L" {
    // Expected bin counts and powers from a SAS 9.4 batched run of
    // 2026-11-29 (NBINS=4/10 normals, binomial vs Poisson, ordinal vs
    // normal); the discrete binning is also hand-checked: binomial(.3,3)
    // quantiles at .2/.4/.6/.8 are 0 1 1 2, Poisson(2) 1 1 2 3, pooled
    // breakpoints {0,1,2,3} give 5 bins.
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const n0: Dist = .{ .label = "a", .form = .normal, .par = .{ 0, 1, 0, 1 } };
    const n1: Dist = .{ .label = "b", .form = .normal, .par = .{ 0.5, 1, 0, 1 } };
    const cases = [_]struct { b: f64, bins: usize, pw: f64 }{ .{ .b = 4, .bins = 7, .pw = 0.662 }, .{ .b = 10, .bins = 19, .pw = 0.681 } };
    for (cases) |c| {
        const pl = try pool(a, n0, n1, c.b);
        try std.testing.expectEqual(c.bins, pl.p1.len);
        const e = try effect(a, pl.p1, pl.p2, 0.5, 0.5);
        try std.testing.expectApproxEqAbs(c.pw, power(e.delta, e.ratio, 100, 2, 0.05), 0.0005);
    }
    const bi: Dist = .{ .label = "b", .form = .binomial, .par = .{ 0.3, 3, 0, 1 } };
    const po: Dist = .{ .label = "p", .form = .poisson, .par = .{ 2, 1, 0, 1 } };
    const pl = try pool(a, bi, po, 5);
    try std.testing.expectEqual(@as(usize, 5), pl.p1.len);
    try std.testing.expectApproxEqAbs(@as(f64, 0.343), pl.p1[0], 1e-12);
    try std.testing.expectApproxEqAbs(@as(f64, 0), pl.p1[4], 1e-12);
    const eb = try effect(a, pl.p1, pl.p2, 0.5, 0.5);
    try std.testing.expectApproxEqAbs(@as(f64, 0.992), power(eb.delta, eb.ratio, 100, 2, 0.05), 0.0005);
    const o1: Dist = .{ .label = "o1", .values = &.{ 0, 1, 2 }, .probs = &.{ 0.2, 0.3, 0.5 } };
    const nn: Dist = .{ .label = "n", .form = .normal, .par = .{ 1, 1, 0, 1 } };
    const pm = try pool(a, o1, nn, 4);
    try std.testing.expectEqual(@as(usize, 6), pm.p1.len);
    const em = try effect(a, pm.p1, pm.p2, 0.5, 0.5);
    try std.testing.expectApproxEqAbs(@as(f64, 0.084), power(em.delta, em.ratio, 100, 2, 0.05), 0.0005);
    // SIDES=U/L split the one-sided power by direction; o2 is stochastically
    // smaller, so U is below .001 and L is 0.784 (SAS).
    const o2: Dist = .{ .label = "o2", .values = &.{ 0, 1, 2 }, .probs = &.{ 0.4, 0.3, 0.3 } };
    const po2 = try pool(a, o1, o2, 1000);
    try std.testing.expectEqual(@as(usize, 3), po2.p1.len);
    const eo = try effect(a, po2.p1, po2.p2, 0.5, 0.5);
    try std.testing.expect(power(eo.delta, eo.ratio, 100, 3, 0.05) < 0.001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.784), power(eo.delta, eo.ratio, 100, 4, 0.05), 0.0005);
    try std.testing.expectApproxEqAbs(power(eo.delta, eo.ratio, 100, 1, 0.05), power(eo.delta, eo.ratio, 100, 4, 0.05), 1e-12);
    // Boundary: identical distributions collapse to no effect.
    const same = try pool(a, n0, n0, 10);
    try std.testing.expectEqual(@as(usize, 10), same.p1.len);
    const ez = try effect(a, same.p1, same.p2, 0.5, 0.5);
    try std.testing.expectApproxEqAbs(@as(f64, 0), ez.delta, 1e-9);
}
