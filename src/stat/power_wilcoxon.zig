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
//! ponytail: continuous/discrete parametric VARDIST= forms (NBINS binning),
//! zero-probability ordinal values, NBINS=, GROUPNS=, NFRACTIONAL, forward
//! NPERGROUP=, sample-size adjustment, scenario lists and U/L sides stay
//! loud gaps.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const lex = @import("../lexer.zig");
const lists = @import("power_lists.zig");
const render = @import("power_render.zig");
const fns = @import("../functions.zig");
const eq = std.ascii.eqlIgnoreCase;

const Dist = struct { label: []const u8, values: []const f64, probs: []const f64 };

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
        if (listed(form, &.{ "beta", "binomial", "exponential", "gamma", "laplace", "logistic", "lognormal", "normal", "poisson", "uniform" })) return gap(cx, line, "VARDIST= distributions other than ORDINAL");
        return invalid(cx, line, "unknown VARDIST= distribution");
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
            if (at(t, i.*, .name)) return gap(cx, l, "SIDES=U/L");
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
        } else if (listed(name, &.{ "groupns", "gns", "nbins", "outputorder" })) {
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
    if (target) |p| if (!(p > alpha / sides and p < 1)) return invalid(cx, line, "POWER= must lie between alpha and 1");
    // Pool both value sets into ordered categories.
    var pooled: std.ArrayList(f64) = .empty;
    for ([_][]const f64{ a.values, b.values }) |vs| for (vs) |v| {
        if (std.mem.indexOfScalar(f64, pooled.items, v) == null) try pooled.append(cx.arena, v);
    };
    std.mem.sort(f64, pooled.items, {}, std.sort.asc(f64));
    const p1 = try cx.arena.alloc(f64, pooled.items.len);
    const p2 = try cx.arena.alloc(f64, pooled.items.len);
    for (pooled.items, p1, p2) |v, *x, *y| {
        x.* = if (std.mem.indexOfScalar(f64, a.values, v)) |k| a.probs[k] else 0;
        y.* = if (std.mem.indexOfScalar(f64, b.values, v)) |k| b.probs[k] else 0;
    }
    const e = try effect(cx.arena, p1, p2, w1 / multiple, w2 / multiple);
    if (!std.math.isFinite(e.delta) or e.delta == 0) return gap(cx, line, "identical or degenerate distributions");
    // Fixed elements: supplied options in internal order, the pooled bin
    // count, then defaults (SAS 9.4 runs of 2026-11-29).
    const al = cx.arena;
    var text: std.ArrayList(u8) = .empty;
    try text.appendSlice(al, "The POWER Procedure\nWilcoxon-Mann-Whitney Test\n\nFixed Scenario Elements\n\nMethod O'Brien-Castelloe approximation\n");
    if (sides_explicit) try field(al, &text, "Number of Sides", sides);
    if (alpha_explicit) try field(al, &text, "Alpha", alpha);
    try text.appendSlice(al, try std.fmt.allocPrint(al, "Group 1 Variable {s}\nGroup 2 Variable {s}\n", .{ a.label, b.label }));
    if (weights_explicit) try weights(al, &text, w1, w2);
    if (n) |v| try field(al, &text, "Total Sample Size", v);
    if (target) |p| try field(al, &text, "Nominal Power", p);
    try field(al, &text, "Pooled Number of Bins", @floatFromInt(pooled.items.len));
    if (!sides_explicit) try field(al, &text, "Number of Sides", sides);
    if (!alpha_explicit) try field(al, &text, "Alpha", alpha);
    if (total and !weights_explicit) try weights(al, &text, w1, w2);
    try text.appendSlice(al, "NBins per Group 1000\n\n");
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
