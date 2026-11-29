//! PROC POWER ONESAMPLEFREQ (S154 physical pp.7772-7780; analyses pp.7869-7875):
//! TEST=EXACT, TEST=Z and TEST=ADJZ with METHOD=EXACT (binomial enumeration
//! with the test's critical values) or METHOD=NORMAL (the normal
//! approximations of p.7870-7875), VAREST=NULL|SAMPLE, SIDES=1|2|U|L;
//! forward power, and inverse NTOTAL for METHOD=NORMAL (smallest whole N).
//! Listing layout and the fixed-element order (supplied before defaults in
//! the internal order VAREST, SIDES, NULLP, ALPHA, P, NTOTAL, POWER, after
//! Method) follow a batched SAS 9.4 run of 20 scenarios (2026-11-29).
//! ponytail: equivalence tests (TEST=EQUIV_*), CI= precision analyses,
//! MARGIN=, NFRACTIONAL, OUTPUTORDER=, lists outside POWER=/NTOTAL= and
//! SIDES=1 with a zero effect under an exact method stay loud gaps.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const lex = @import("../lexer.zig");
const f = @import("../functions.zig");
const lists = @import("power_lists.zig");
const render = @import("power_render.zig");
const eq = std.ascii.eqlIgnoreCase;

pub const Test = enum { exact, z, adjz };
pub const Sides = enum { two, upper, lower };

fn phi(x: f64) f64 {
    const p = f.gammaP(0.5, x * x / 2);
    return if (x >= 0) 0.5 * (1 + p) else 0.5 * (1 - p);
}
fn density(x: f64) f64 {
    return @exp(-x * x / 2) / @sqrt(2 * std.math.pi);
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

/// P(X >= c), X ~ Bin(n, p) (Johnson-Kotz-Kemp 3.20 via the beta function).
pub fn upperTail(n: f64, p: f64, c: f64) f64 {
    if (c <= 0) return 1;
    if (c > n) return 0;
    return f.betaI(p, c, n - c + 1);
}
/// P(X <= c).
pub fn lowerTail(n: f64, p: f64, c: f64) f64 {
    if (c < 0) return 0;
    if (c >= n) return 1;
    return 1 - f.betaI(p, c + 1, n - c);
}

pub const Design = struct {
    test_: Test = .exact,
    normal: bool = false,
    sample_var: bool = false,
    sides: Sides = .two,
    alpha: f64 = 0.05,
    p0: f64,
    p: f64,

    /// Test statistic at C successes (S154 p.7870-7873).
    fn stat(d: Design, n: f64, c: f64) f64 {
        const np0 = n * d.p0;
        var num = c - np0;
        if (d.test_ == .adjz) {
            if (c < np0) num += 0.5;
            if (c > np0) num -= 0.5;
        }
        const v = if (d.sample_var) c * (1 - c / n) else np0 * (1 - d.p0);
        return num / @sqrt(v);
    }
    pub const Critical = struct { lower: ?f64 = null, upper: ?f64 = null };
    /// Critical values: max C in the lower rejection set, min C in the upper one.
    pub fn critical(d: Design, n: f64) Critical {
        var r: Critical = .{};
        const a = if (d.sides == .two) d.alpha / 2 else d.alpha;
        var c: f64 = 0;
        while (c <= n) : (c += 1) {
            const lower_in = if (d.test_ == .exact) lowerTail(n, d.p0, c) <= a else d.stat(n, c) <= quantile(a);
            const upper_in = if (d.test_ == .exact) upperTail(n, d.p0, c) <= a else d.stat(n, c) >= quantile(1 - a);
            if (d.sides != .upper and lower_in) r.lower = c;
            if (d.sides != .lower and upper_in and r.upper == null) r.upper = c;
        }
        return r;
    }
    fn rejection(n: f64, p: f64, cv: Critical) f64 {
        var total: f64 = 0;
        if (cv.lower) |c| total += lowerTail(n, p, c);
        if (cv.upper) |c| total += upperTail(n, p, c);
        return total;
    }
    pub fn exactPower(d: Design, n: f64, cv: Critical) f64 {
        return rejection(n, d.p, cv);
    }
    pub fn actualAlpha(d: Design, n: f64, cv: Critical) f64 {
        return rejection(n, d.p0, cv);
    }
    /// METHOD=NORMAL approximate power (S154 p.7870-7875).
    pub fn normalPower(d: Design, n: f64) f64 {
        const p = d.p;
        const p0 = d.p0;
        var mu: f64 = undefined;
        var sd: f64 = undefined;
        if (d.test_ == .z) {
            if (d.sample_var) {
                mu = @sqrt(n) * (p - p0) / @sqrt(p * (1 - p));
                sd = 1;
            } else {
                mu = @sqrt(n) * (p - p0) / @sqrt(p0 * (1 - p0));
                sd = @sqrt(p * (1 - p) / (p0 * (1 - p0)));
            }
        } else {
            const k = 1 / (2 * @sqrt(n * (if (d.sample_var) p * (1 - p) else p0 * (1 - p0))));
            const npq = n * p * (1 - p);
            const dd = (n * p0 - n * p) / @sqrt(npq);
            const cd = phi(dd);
            mu = k * (2 * n * p - 2 * n * p0 + 2 * cd - 1);
            sd = @sqrt(4 * k * k * (npq + cd * (1 - cd) - 2 * @sqrt(npq) * density(dd)));
        }
        return switch (d.sides) {
            .upper => phi((quantile(d.alpha) + mu) / sd),
            .lower => phi((quantile(d.alpha) - mu) / sd),
            .two => phi((quantile(d.alpha / 2) + mu) / sd) + phi((quantile(d.alpha / 2) - mu) / sd),
        };
    }
};

const Statement = struct {
    line: usize,
    test_: ?Test = null,
    normal: ?bool = null,
    sample_var: ?bool = null,
    sides: ?[]const u8 = null,
    alpha: ?f64 = null,
    p0: ?f64 = null,
    p: ?f64 = null,
    ntotal: ?[]const ?f64 = null,
    power: ?[]const ?f64 = null,
};

fn at(t: []const lex.Token, i: usize, tag: lex.Tag) bool {
    return i < t.len and t[i].tag == tag;
}
fn invalid(cx: proc.ProcCtx, line: usize, comptime text: []const u8) diag.Error {
    return cx.diags.fail(error.ParseError, line, "PROC POWER: " ++ text, .{});
}
fn gap(cx: proc.ProcCtx, line: usize, comptime text: []const u8) diag.Error {
    return proc.failGap(cx.diags, line, "PROC POWER: " ++ text ++ " is not implemented", .{});
}
fn scalar(cx: proc.ProcCtx, t: []const lex.Token, i: *usize, line: usize) diag.Error!f64 {
    const values = try lists.numbers(cx, t, i);
    if (values.len != 1) return gap(cx, line, "ONESAMPLEFREQ scenario lists outside POWER= and NTOTAL=");
    return values[0] orelse invalid(cx, line, "ONESAMPLEFREQ solves only for POWER or NTOTAL (this option must be nonmissing)");
}
fn keyword(cx: proc.ProcCtx, t: []const lex.Token, i: *usize, line: usize) diag.Error![]const u8 {
    const c = try lists.keywords(cx, t, i);
    if (c.len != 1) return gap(cx, line, "ONESAMPLEFREQ keyword lists");
    return c[0];
}

/// Parses ONESAMPLEFREQ at `i.*` through its semicolon and appends the listing.
pub fn statement(cx: proc.ProcCtx, out: *std.ArrayList(u8), t: []const lex.Token, i: *usize, plotonly: bool) diag.Error!void {
    var s: Statement = .{ .line = t[i.*].line };
    i.* += 1;
    while (i.* < t.len and !at(t, i.*, .semicolon) and !at(t, i.*, .eof)) {
        if (!at(t, i.*, .name)) {
            if (at(t, i.*, .comma)) return gap(cx, t[i.*].line, "comma-separated scenario lists");
            return invalid(cx, t[i.*].line, "unexpected token in the analysis statement");
        }
        const name = t[i.*].text;
        const line = t[i.*].line;
        i.* += 1;
        if (eq(name, "nfractional") or eq(name, "nfrac")) return gap(cx, line, "ONESAMPLEFREQ NFRACTIONAL");
        if (eq(name, "ci") or eq(name, "halfwidth") or eq(name, "probwidth")) return gap(cx, line, "ONESAMPLEFREQ confidence interval precision (CI=)");
        if (eq(name, "margin") or eq(name, "equivbounds") or eq(name, "lower") or eq(name, "upper")) return gap(cx, line, "ONESAMPLEFREQ margins and equivalence bounds");
        if (eq(name, "outputorder")) return gap(cx, line, "OUTPUTORDER=");
        if (eq(name, "test") and !at(t, i.*, .eq)) {
            s.test_ = .exact;
            continue;
        }
        if (!at(t, i.*, .eq)) return invalid(cx, line, "expected option=value");
        i.* += 1;
        if (eq(name, "test")) {
            const c = try keyword(cx, t, i, line);
            if (eq(c, "exact")) s.test_ = .exact else if (eq(c, "z")) s.test_ = .z else if (eq(c, "adjz")) s.test_ = .adjz else if (eq(c, "equiv_exact") or eq(c, "equiv_z") or eq(c, "equiv_adjz")) return gap(cx, line, "ONESAMPLEFREQ equivalence tests (TEST=EQUIV_*)") else return invalid(cx, line, "invalid TEST= value");
        } else if (eq(name, "method")) {
            const c = try keyword(cx, t, i, line);
            if (eq(c, "exact")) s.normal = false else if (eq(c, "normal")) s.normal = true else return invalid(cx, line, "METHOD= must be EXACT or NORMAL");
        } else if (eq(name, "varest")) {
            const c = try keyword(cx, t, i, line);
            if (eq(c, "null")) s.sample_var = false else if (eq(c, "sample")) s.sample_var = true else return invalid(cx, line, "VAREST= must be NULL or SAMPLE");
        } else if (eq(name, "sides")) {
            const c = try keyword(cx, t, i, line);
            if (!(eq(c, "1") or eq(c, "2") or eq(c, "u") or eq(c, "l"))) return invalid(cx, line, "invalid SIDES value");
            s.sides = c;
        } else if (eq(name, "alpha")) {
            s.alpha = try scalar(cx, t, i, line);
        } else if (eq(name, "nullproportion") or eq(name, "nullp")) {
            s.p0 = try scalar(cx, t, i, line);
        } else if (eq(name, "proportion") or eq(name, "p")) {
            s.p = try scalar(cx, t, i, line);
        } else if (eq(name, "ntotal")) {
            s.ntotal = try lists.numbers(cx, t, i);
        } else if (eq(name, "power")) {
            s.power = try lists.numbers(cx, t, i);
        } else return invalid(cx, line, "unknown ONESAMPLEFREQ option");
    }
    if (!at(t, i.*, .semicolon)) return invalid(cx, s.line, "missing statement semicolon");
    i.* += 1;
    const text = try evaluate(cx, s);
    if (!plotonly) try out.appendSlice(cx.arena, text);
}

fn field(a: std.mem.Allocator, out: *std.ArrayList(u8), label: []const u8, value: f64) !void {
    try out.appendSlice(a, try std.fmt.allocPrint(a, "{s} {d}\n", .{ label, value }));
}

pub fn evaluate(cx: proc.ProcCtx, s: Statement) diag.Error![]const u8 {
    const a = cx.arena;
    const test_ = s.test_ orelse .exact;
    // TEST=EXACT is always exact; METHOD= selects only for Z and ADJZ.
    const normal = test_ != .exact and (s.normal orelse false);
    if (test_ == .exact and s.normal == true) return invalid(cx, s.line, "METHOD=NORMAL is not available for TEST=EXACT");
    const powers = s.power orelse return invalid(cx, s.line, "The POWER option is required");
    const ntotal = s.ntotal orelse return invalid(cx, s.line, "NTOTAL= is required");
    const p0 = s.p0 orelse return invalid(cx, s.line, "NULLPROPORTION= is required");
    const p = s.p orelse return invalid(cx, s.line, "PROPORTION= is required");
    const solving = ntotal.len == 1 and ntotal[0] == null;
    if (solving == (powers.len == 1 and powers[0] == null)) return invalid(cx, s.line, "exactly one of POWER= and NTOTAL= must be missing");
    if (solving and !normal) return if (test_ == .exact) invalid(cx, s.line, "NTOTAL is not available as a result option for TEST=EXACT") else invalid(cx, s.line, "NTOTAL is not available as a result option for METHOD=EXACT");
    if (ntotal.len > 1 and powers.len > 1) return gap(cx, s.line, "ONESAMPLEFREQ scenario lists in several options");
    for (ntotal) |v| if (!solving and v == null) return invalid(cx, s.line, "NTOTAL= values must be nonmissing");
    for (powers) |v| if (solving and v == null) return invalid(cx, s.line, "POWER= values must be nonmissing");
    const alpha = s.alpha orelse 0.05;
    if (!(alpha > 0 and alpha < 1)) return invalid(cx, s.line, "ALPHA must lie strictly between zero and one");
    if (!(p0 > 0 and p0 < 1)) return invalid(cx, s.line, "NULLPROPORTION must lie strictly between zero and one");
    if (!(p > 0 and p < 1)) return invalid(cx, s.line, "PROPORTION must lie strictly between zero and one");
    const sides_text = s.sides orelse "2";
    var sides: Sides = if (eq(sides_text, "u")) .upper else if (eq(sides_text, "l")) .lower else .two;
    if (eq(sides_text, "1")) {
        if (p == p0 and !normal) return gap(cx, s.line, "SIDES=1 with a zero effect under an exact method");
        sides = if (p >= p0) .upper else .lower;
    }
    const d: Design = .{ .test_ = test_, .normal = normal, .sample_var = s.sample_var orelse false, .sides = sides, .alpha = alpha, .p0 = p0, .p = p };

    const Row = struct { n: f64, power: f64, nominal: f64 = 0, cv: Design.Critical = .{}, actual: f64 = 0 };
    var rows: std.ArrayList(Row) = .empty;
    const count = if (solving) powers.len else ntotal.len;
    for (0..count) |j| {
        var row: Row = undefined;
        if (!solving) {
            const n = ntotal[j].?;
            if (@floor(n) != n) return gap(cx, s.line, "a fractional NTOTAL (sample-size adjustment, STAT-POWER-010)");
            if (n < 1) return gap(cx, s.line, "a total below one (SAS prints Error = Invalid input)");
            if (!normal and n > 1e6) return gap(cx, s.line, "exact enumeration beyond one million trials");
            if (normal) {
                row = .{ .n = n, .power = d.normalPower(n) };
            } else {
                const cv = d.critical(n);
                row = .{ .n = n, .power = d.exactPower(n, cv), .cv = cv, .actual = d.actualAlpha(n, cv) };
            }
        } else {
            const target = powers[j].?;
            if (!(target > 0 and target < 1)) return gap(cx, s.line, "a target power of 0 or 1 (SAS prints Error = Invalid input)");
            if (p == p0 or (sides == .upper and p < p0) or (sides == .lower and p > p0)) return gap(cx, s.line, "an unsolvable sample-size scenario (SAS prints Error = Invalid input)");
            // Smallest whole N meeting the target: doubling, then bisection
            // (the approximate power increases with N toward the effect).
            if (d.normalPower(1) >= target) return gap(cx, s.line, "a sample-size solution at N = 1 (search bound)");
            var lo: f64 = 1;
            var hi: f64 = 2;
            while (d.normalPower(hi) < target) {
                lo = hi;
                hi *= 2;
                if (hi > 1e9) return gap(cx, s.line, "a sample-size solution beyond the search bound");
            }
            while (hi - lo > 1) {
                const mid = @floor((lo + hi) / 2);
                if (d.normalPower(mid) >= target) hi = mid else lo = mid;
            }
            row = .{ .n = hi, .power = d.normalPower(hi), .nominal = target };
        }
        if (!std.math.isFinite(row.power)) return gap(cx, s.line, "a power outside the implemented numerical domain");
        try rows.append(a, row);
    }

    // SAS 9.4 (2026-11-29 run): these forward scenarios print the power plus
    // a WARNING (rc 1).
    if (!solving and ((sides == .upper and p < p0) or (sides == .lower and p > p0)))
        try cx.diags.warnStatus(s.line, "The effect is in the opposite direction from the alternative hypothesis in one of the scenarios in the output table.", .{});
    if (!solving and p == p0)
        try cx.diags.warnStatus(s.line, "The magnitude of the effect is zero in one of the scenarios in the output table.", .{});

    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(a, "The POWER Procedure\n");
    try out.appendSlice(a, switch (test_) {
        .exact => "Exact Test for Binomial Proportion\n",
        .z => "Z Test for Binomial Proportion\n",
        .adjz => "Z Test for Binomial Proportion with Continuity Adjustment\n",
    });
    try out.appendSlice(a, "\nFixed Scenario Elements\n\n");
    try out.appendSlice(a, if (normal) "Method Normal approximation\n" else "Method Exact\n");
    const list = count > 1;
    for ([_]bool{ true, false }) |pass| {
        if (test_ != .exact and (s.sample_var != null) == pass) try out.appendSlice(a, if (d.sample_var) "Variance Estimate Sample Variance\n" else "Variance Estimate Null Variance\n");
        if ((s.sides != null) == pass) try out.appendSlice(a, try std.fmt.allocPrint(a, "Number of Sides {s}\n", .{if (eq(sides_text, "u")) "U" else if (eq(sides_text, "l")) "L" else sides_text}));
        if (pass) try field(a, &out, "Null Proportion", p0);
        if ((s.alpha != null) == pass) try field(a, &out, if (normal) "Alpha" else "Nominal Alpha", alpha);
        if (pass) {
            try field(a, &out, "Binomial Proportion", p);
            if (!solving and !list) try field(a, &out, "Total Sample Size", ntotal[0].?);
            if (solving and !list) try field(a, &out, "Nominal Power", powers[0].?);
        }
    }
    try out.appendSlice(a, "\n");
    try out.appendSlice(a, if (solving) "Computed N Total\n\n" else "Computed Power\n\n");
    // Column headers, in the token order of the SAS 9.4 listing.
    if (!normal) {
        try out.appendSlice(a, if (list) "Lower Upper\nN Crit Crit Actual\nIndex Total Val Val Alpha Power\n\n" else "Lower Upper\nCrit Crit Actual\nVal Val Alpha Power\n\n");
    } else if (solving) {
        try out.appendSlice(a, if (list) "Nominal Actual N\nIndex Power Power Total\n\n" else "Actual N\nPower Total\n\n");
    } else {
        try out.appendSlice(a, if (list) "N\nIndex Total Power\n\n" else "Power\n\n");
    }
    for (rows.items, 1..) |r, j| {
        var line: std.ArrayList(u8) = .empty;
        if (list) try line.appendSlice(a, try std.fmt.allocPrint(a, "{d} ", .{j}));
        if (list and solving) try line.appendSlice(a, try std.fmt.allocPrint(a, "{d} ", .{r.nominal}));
        if (list and !solving) try line.appendSlice(a, try std.fmt.allocPrint(a, "{d} ", .{r.n}));
        if (!normal) {
            for ([_]?f64{ r.cv.lower, r.cv.upper }) |c| {
                if (c) |v| try line.appendSlice(a, try std.fmt.allocPrint(a, "{d} ", .{v})) else try line.appendSlice(a, ". ");
            }
            // Four decimals, trailing zeros dropped (the ONECORR Actual Alpha
            // column prints 0.05 in SAS 9.4).
            try line.appendSlice(a, try std.fmt.allocPrint(a, "{d} ", .{@round(r.actual * 10000) / 10000}));
        }
        try line.appendSlice(a, try render.probability(a, r.power));
        if (solving) try line.appendSlice(a, try std.fmt.allocPrint(a, " {d}", .{r.n}));
        try out.appendSlice(a, try std.fmt.allocPrint(a, "{s}\n", .{line.items}));
    }
    try out.appendSlice(a, "\n");
    return out.items;
}

test "STAT-POWER-012 exact binomial power against the SAS 9.4 Example 96.2 sawtooth" {
    const t = std.testing;
    // S154 Example 96.2 PlotContent (SAS 9.4 reference listing): one-sided
    // (lower) exact test, p0 0.3, p 0.2, alpha 0.05.
    const d: Design = .{ .sides = .lower, .p0 = 0.3, .p = 0.2 };
    const Ref = struct { n: f64, c: f64, alpha: f64, power: f64 };
    for ([_]Ref{
        .{ .n = 110, .c = 24, .alpha = 0.0356, .power = 0.729 },
        .{ .n = 112, .c = 25, .alpha = 0.0446, .power = 0.771 },
        .{ .n = 118, .c = 26, .alpha = 0.0341, .power = 0.752 },
        .{ .n = 119, .c = 27, .alpha = 0.0478, .power = 0.804 },
        .{ .n = 129, .c = 29, .alpha = 0.0359, .power = 0.794 },
        .{ .n = 140, .c = 32, .alpha = 0.0374, .power = 0.830 },
    }) |r| {
        const cv = d.critical(r.n);
        try t.expectEqual(@as(?f64, r.c), cv.lower);
        try t.expectEqual(@as(?f64, null), cv.upper);
        try t.expect(@abs(d.actualAlpha(r.n, cv) - r.alpha) < 0.00005);
        try t.expect(@abs(d.exactPower(r.n, cv) - r.power) < 0.0005);
    }
}

test "STAT-POWER-012 binomial tails and normal approximations against hand values" {
    const t = std.testing;
    // Bin(4, 0.5): P(X >= 3) = 5/16, P(X <= 1) = 5/16; tails at the ends.
    try t.expectApproxEqAbs(@as(f64, 5.0 / 16.0), upperTail(4, 0.5, 3), 1e-12);
    try t.expectApproxEqAbs(@as(f64, 5.0 / 16.0), lowerTail(4, 0.5, 1), 1e-12);
    try t.expectEqual(@as(f64, 1), upperTail(4, 0.3, 0));
    try t.expectEqual(@as(f64, 1), lowerTail(4, 0.3, 4));
    // Two-sided exact, N 4, p0 0.5, alpha 0.2: each tail <= 0.1 holds only
    // for X = 0 (1/16) and X = 4; actual alpha 1/8; power at p 0.3 is
    // 0.7^4 + 0.3^4.
    const tiny: Design = .{ .p0 = 0.5, .p = 0.3, .alpha = 0.2 };
    const cv = tiny.critical(4);
    try t.expectEqual(@as(?f64, 0), cv.lower);
    try t.expectEqual(@as(?f64, 4), cv.upper);
    try t.expectApproxEqAbs(@as(f64, 0.125), tiny.actualAlpha(4, cv), 1e-12);
    try t.expectApproxEqAbs(0.7 * 0.7 * 0.7 * 0.7 + 0.3 * 0.3 * 0.3 * 0.3, tiny.exactPower(4, cv), 1e-12);
    // Normal z test at a zero effect rejects with probability alpha.
    const flat: Design = .{ .test_ = .z, .normal = true, .p0 = 0.3, .p = 0.3 };
    try t.expectApproxEqAbs(@as(f64, 0.05), flat.normalPower(50), 1e-9);
    // Upper one-sided null-variance z power = Phi((z_alpha + sqrt(N) delta /
    // sqrt(p0 q0)) / sqrt(p q / (p0 q0))): N 100, p0 0.5, p 0.6, alpha 0.05:
    // (-1.6448536 + 2) / sqrt(0.96) = 0.3624655 -> Phi = 0.6414994.
    const up: Design = .{ .test_ = .z, .normal = true, .sides = .upper, .p0 = 0.5, .p = 0.6 };
    try t.expectApproxEqAbs(@as(f64, 0.6414994), up.normalPower(100), 2e-6);
    // Two-sided = upper + lower at alpha/2.
    const two: Design = .{ .test_ = .adjz, .normal = true, .p0 = 0.5, .p = 0.6 };
    var u = two;
    u.sides = .upper;
    u.alpha = 0.025;
    var l = u;
    l.sides = .lower;
    try t.expectApproxEqAbs(two.normalPower(80), u.normalPower(80) + l.normalPower(80), 1e-12);
}
