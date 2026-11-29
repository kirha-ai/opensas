//! Exact two-sided one-sample and equal-allocation pooled two-sample t power.
//! One-sample S154 physical p.7887: F(1,N-1,N*(mean-nullmean)^2/sigma^2).
//! S154 physical pp.395-396: F ~ F(1,N-2, N*(difference/sigma)^2/4).
//! Use the complemented incomplete beta directly to avoid CDF cancellation.
const std = @import("std");
const f = @import("../functions.zig");
pub const solver = @import("power_solver.zig");
pub const Kind = enum { one_sample, two_sample };
pub const Design = struct {
    kind: Kind = .two_sample,
    difference: f64,
    sigma: f64,
    alpha: f64 = 0.05,
    /// Two-sample allocation: fraction of the total sample in group 1.
    /// Pooled t noncentrality is N*w1*w2*(difference/sigma)^2 (S154 physical
    /// p.7903, TEST=DIFF); w1=w2=1/2 gives the balanced N/4 factor exactly.
    weight1: f64 = 0.5,
    /// Multiple of the reduced integer group-weight sum that an executable
    /// total sample size must be (2 when balanced); one sample ignores it.
    multiple: f64 = 2,
    /// SIDES= code: 2 (two-sided F), 1 (direction of the effect), 3 = U,
    /// 4 = L; one-sided tests use the noncentral t(N-1, sqrt(N) effect/sigma)
    /// (S154 physical p.7887; one sample only, STAT-POWER-005).
    sides: f64 = 2,
    pub fn valid(d: Design) bool {
        return std.math.isFinite(d.difference) and std.math.isFinite(d.sigma) and d.sigma > 0 and std.math.isFinite(d.alpha) and d.alpha > 0 and d.alpha < 1 and d.weight1 > 0 and d.weight1 < 1 and d.multiple >= 2;
    }
    fn factor(d: Design) f64 {
        return if (d.kind == .one_sample) 1 else d.weight1 * (1 - d.weight1);
    }
    pub fn minimumN(d: Design) f64 {
        return if (d.kind == .one_sample) 2 else 4;
    }
    pub fn executable(d: Design, n: f64) f64 {
        return if (d.kind == .one_sample) @ceil(n) else d.multiple * @ceil(n / d.multiple);
    }
    pub fn power(d: Design, n: f64) f64 {
        if (!d.valid() or !std.math.isFinite(n) or n <= (if (d.kind == .one_sample) @as(f64, 1) else 2)) return std.math.nan(f64);
        // Under the null the rejection probability is exactly alpha; avoid
        // inferring monotonicity from large-df quantile roundoff on a plateau.
        if (d.difference == 0) return d.alpha;
        const df = n - (if (d.kind == .one_sample) @as(f64, 1) else 2);
        if (d.sides != 2) {
            const delta = @sqrt(n * d.factor()) * d.difference / d.sigma;
            const upper = if (d.sides == 1) delta > 0 else d.sides == 3;
            const t_critical = f.bisectCdf(.t, 1 - d.alpha, df, 0, -1e4, 1e4);
            return if (upper) 1 - f.noncentralTCdf(t_critical, df, delta) else f.noncentralTCdf(-t_critical, df, delta);
        }
        // The shared quantile solver has a fixed upper bracket. Verify it
        // contains the requested critical value before using its result.
        if (1 - d.alpha == 1 or f.betaI(df / (df + 1e7), df / 2, 0.5) > d.alpha) return std.math.nan(f64);
        const critical = f.bisectCdf(.f, 1 - d.alpha, 1, df, 0, 1e7);
        const nc = n * std.math.pow(f64, d.difference / d.sigma, 2) * d.factor();
        if (!std.math.isFinite(nc) or nc > 2e6) return std.math.nan(f64); // explicit numerical domain, never fabricated power=1
        const z = df / (df + critical);
        if (nc > 1000) return centred(z, df, nc / 2);
        if (nc == 0) return f.betaI(z, df / 2, 0.5);
        const lambda = nc / 2;
        var weight = @exp(-lambda);
        var total: f64 = 0;
        for (0..2000) |j| {
            const jf: f64 = @floatFromInt(j);
            total += weight * f.betaI(z, df / 2, 0.5 + jf);
            // Missing Poisson mass bounds absolute probability error. For
            // j past the mode the remaining geometric tail is an upper bound.
            const next = weight * lambda / (jf + 1);
            if (jf + 2 > lambda and next / (1 - lambda / (jf + 2)) < 1e-14) return @min(1, total);
            weight = next;
        }
        return std.math.nan(f64);
    }
    pub fn sampleSize(d: Design, target: f64) solver.Result {
        // SAS 9.4 searches fractional totals down to 0.9 error degrees of
        // freedom: a huge effect reports Fractional N Total 1.900000 (one
        // sample) or 2.900000 (two samples) (2026-11-29 runs). A target met
        // at this bound is `target_below_range` with x at the bound.
        const minimum: f64 = if (d.kind == .one_sample) 1.9 else 2.9;
        if (!d.valid() or !std.math.isFinite(target) or target <= 0 or target >= 1) return .{ .status = .invalid_input, .x = minimum, .value = std.math.nan(f64), .lower = minimum, .upper = minimum, .iterations = 0 };
        var upper: f64 = minimum;
        while (upper < 1e7 and d.power(upper) < target) upper *= 2;
        return solver.invert(d, Design.power, target, minimum, upper, .{});
    }
};
/// The same Poisson mixture summed outward from its mode, for noncentrality
/// whose leading weight exp(-lambda) underflows. Weights are evaluated in
/// logarithms; each direction stops when a weight falls below 1e-18 of the
/// modal weight, past which the neglected mass is below 1e-15.
fn centred(z: f64, df: f64, lambda: f64) f64 {
    const mode = @floor(lambda);
    const log_mode = -lambda + mode * @log(lambda) - f.lgammaOf(mode + 1);
    var total: f64 = 0;
    var j = mode;
    var weight = @exp(log_mode);
    const floor_weight = weight * 1e-18;
    while (weight > floor_weight) : (j += 1) {
        total += weight * f.betaI(z, df / 2, 0.5 + j);
        weight *= lambda / (j + 1);
    }
    j = mode;
    weight = @exp(log_mode);
    while (j >= 1 and weight > floor_weight) {
        weight *= j / lambda;
        j -= 1;
        total += weight * f.betaI(z, df / 2, 0.5 + j);
    }
    return @min(1, total);
}
pub fn executableN(continuous: f64) f64 {
    return 2 * @ceil(continuous / 2);
}

test "STAT-COMMON-018 exact power null, symmetry, continuous inversion and executable design" {
    const t = std.testing;
    const d: Design = .{ .difference = 2, .sigma = 3 };
    // SAS 15.4 original reference prints 0.910 at N=100 and 0.808 at N=74;
    // rounding bins are +/-0.0005, not tolerances chosen from our discrepancy.
    try t.expect(@abs(d.power(100) - 0.910) < 0.0005);
    try t.expect(@abs(d.power(74) - 0.808) < 0.0005);
    try t.expect(d.power(72) < 0.8);
    const root = d.sampleSize(0.8);
    try t.expectEqual(solver.Status.converged, root.status);
    try t.expect(root.x > 72 and root.x < 74);
    try t.expectApproxEqAbs(@as(f64, 0.8), d.power(root.x), 1e-10);
    try t.expectEqual(@as(f64, 74), executableN(root.x));
    try t.expectApproxEqAbs(d.power(100), (Design{ .difference = -2, .sigma = 3 }).power(100), 1e-14);
    try t.expectApproxEqAbs(@as(f64, 0.05), (Design{ .difference = 0, .sigma = 3 }).power(100), 1e-10);
    try t.expectEqual(solver.Status.target_above_range, (Design{ .difference = 0, .sigma = 3 }).sampleSize(0.8).status);
    try t.expectEqual(solver.Status.invalid_input, d.sampleSize(1).status);
    const below = d.sampleSize(d.power(4) / 2);
    try t.expectEqual(solver.Status.target_below_range, below.status);
    try t.expectEqual(@as(f64, 4), executableN(below.x));
    try t.expect(std.math.isNan((Design{ .difference = 2, .sigma = 0 }).power(100)));
}

// Independent validation: condition a noncentral t on X=sqrt(chi-square(df)).
// Integrate [Phi(delta-cX/sqrt(df)) + Phi(-delta-cX/sqrt(df))] f_chi(X)dX.
// This normal/chi quadrature has no Poisson or incomplete-beta terms.
fn conditionalPower(d: Design, n: f64, intervals: usize) f64 {
    const df = n - (if (d.kind == .one_sample) @as(f64, 1) else 2);
    const c = @sqrt(f.bisectCdf(.f, 1 - d.alpha, 1, df, 0, 1e7));
    const delta = @sqrt(n * d.factor()) * d.difference / d.sigma;
    const upper = @sqrt(df) + 12;
    const h = upper / @as(f64, @floatFromInt(intervals));
    var sum: f64 = if (df == 1) @sqrt(@as(f64, 2) / std.math.pi) else 0;
    for (1..intervals) |i| {
        const x = h * @as(f64, @floatFromInt(i));
        const density = @exp((df - 1) * @log(x) - x * x / 2 - (df / 2 - 1) * @log(@as(f64, 2)) - f.lgammaOf(df / 2));
        const probability = f.distCdf(.normal, delta - c * x / @sqrt(df), &.{}).? + f.distCdf(.normal, -delta - c * x / @sqrt(df), &.{}).?;
        sum += (if (i % 2 == 0) @as(f64, 2) else 4) * density * probability;
    }
    return h * sum / 3;
}
test "STAT-COMMON-018 noncentral F power agrees with independent normal chi integration" {
    const d: Design = .{ .difference = 2, .sigma = 3 };
    for ([_]f64{ 72, 74, 100 }) |n| {
        // chi tail above sqrt(df)+12 < exp(-72) by Gaussian norm
        // concentration. Halving Simpson spacing verifies discretization;
        // 2e-10 accommodates beta/normal special-function roundoff, far below
        // the reference listing's +/-0.0005 rounding interval.
        const coarse = conditionalPower(d, n, 4096);
        const fine = conditionalPower(d, n, 8192);
        try std.testing.expectApproxEqAbs(coarse, fine, 1e-11);
        try std.testing.expectApproxEqAbs(fine, d.power(n), 2e-10);
    }
}

test "STAT-POWER-002 one-sample default and independent small-sample power" {
    const t = std.testing;
    const Case = struct { mean: f64, sigma: f64, printed: f64 };
    // Entire scalar quantities from S154 Getting Started, physical pp.7737-7738.
    // Each three-decimal reference owns its +/-0.0005 rounding interval.
    for ([_]Case{ .{ .mean = 8, .sigma = 40, .printed = 0.682 }, .{ .mean = 5, .sigma = 30, .printed = 0.527 }, .{ .mean = 5, .sigma = 50, .printed = 0.229 }, .{ .mean = 10, .sigma = 30, .printed = 0.982 }, .{ .mean = 10, .sigma = 50, .printed = 0.682 } }) |c| {
        const d: Design = .{ .kind = .one_sample, .difference = c.mean, .sigma = c.sigma };
        try t.expect(@abs(d.power(150) - c.printed) < 0.0005);
        const independent = conditionalPower(d, 150, 8192);
        try t.expectApproxEqAbs(independent, d.power(150), 2e-10);
    }
    // At the null, a continuous exact level-alpha test rejects with alpha at
    // every valid N, including N=2. No sampled/golden numeric approximation.
    const null_design: Design = .{ .kind = .one_sample, .difference = 0, .sigma = 3 };
    try t.expectEqual(@as(f64, 0.05), null_design.power(2));
    try t.expectEqual(@as(f64, 0.05), null_design.power(3));
    try t.expect(std.math.isNan(null_design.power(1)));
    // F(1,1) has a heavy tail: at alpha=1e-8 the critical value exceeds
    // the 1e7 bracket. Report a numerical gap rather than capped power.
    try t.expect(std.math.isNan((Design{ .kind = .one_sample, .difference = 1, .sigma = 1, .alpha = 1e-8 }).power(2)));
    const small: Design = .{ .kind = .one_sample, .difference = 1, .sigma = 1 };
    const coarse = conditionalPower(small, 2, 32768);
    const fine = conditionalPower(small, 2, 65536);
    try t.expectApproxEqAbs(coarse, fine, 1e-11);
    try t.expectApproxEqAbs(fine, small.power(2), 2e-10);
}

test "STAT-POWER-002 one-sample inverse preserves executable rounding and direction symmetry" {
    const t = std.testing;
    const d: Design = .{ .kind = .one_sample, .difference = 8, .sigma = 40 };
    const root = d.sampleSize(0.8);
    try t.expectEqual(solver.Status.converged, root.status);
    try t.expectApproxEqAbs(@as(f64, 0.8), d.power(root.x), 1e-10);
    const n = d.executable(root.x);
    try t.expect(d.power(n) >= 0.8);
    try t.expect(d.power(n - 1) < 0.8);
    try t.expectEqual(@ceil(root.x), n);
    try t.expectApproxEqAbs(d.power(150), (Design{ .kind = .one_sample, .difference = -8, .sigma = 40 }).power(150), 1e-14);
    try t.expectApproxEqAbs(d.power(150), (Design{ .kind = .one_sample, .difference = 4, .sigma = 20 }).power(150), 1e-14);
}

test "STAT-POWER-002 small unequal-allocation and one-sample cases agree with independent integration" {
    const t = std.testing;
    // Smaller cases with a manual calculation that shares no code with the
    // noncentral F series: condition on the chi variate and integrate two
    // normal tails (conditionalPower). SAS 9.4 prints 0.537 for
    // twosamplemeans meandiff=2 stddev=1 groupweights=(1 3) ntotal=8 and
    // 0.179 for onesamplemeans mean=1 stddev=1 ntotal=3 (2026-11-29 run).
    const Case = struct { d: Design, n: f64, printed: f64 };
    for ([_]Case{
        .{ .d = .{ .difference = 2, .sigma = 1, .weight1 = 0.25, .multiple = 4 }, .n = 8, .printed = 0.537 },
        .{ .d = .{ .kind = .one_sample, .difference = 1, .sigma = 1 }, .n = 3, .printed = 0.179 },
        .{ .d = .{ .difference = 1, .sigma = 1.2, .weight1 = 1.0 / 3.0, .multiple = 3 }, .n = 30, .printed = 0.547 },
        .{ .d = .{ .difference = 1, .sigma = 1.2, .weight1 = 1.0 / 3.0, .multiple = 3 }, .n = 31.5, .printed = 0.569 },
    }) |c| {
        const coarse = conditionalPower(c.d, c.n, 16384);
        const fine = conditionalPower(c.d, c.n, 32768);
        try t.expectApproxEqAbs(coarse, fine, 1e-10);
        try t.expectApproxEqAbs(fine, c.d.power(c.n), 2e-10);
        try t.expect(@abs(c.d.power(c.n) - c.printed) < 0.0005);
    }
    // Allocation enters only through w1*w2: swapping the groups changes nothing,
    // and equal weights reproduce the balanced design bit for bit.
    const a: Design = .{ .difference = 1, .sigma = 1.2, .weight1 = 0.25 };
    const b: Design = .{ .difference = 1, .sigma = 1.2, .weight1 = 0.75 };
    try t.expectApproxEqAbs(a.power(40), b.power(40), 1e-14);
    try t.expectEqual((Design{ .difference = 2, .sigma = 3 }).power(100), (Design{ .difference = 2, .sigma = 3, .weight1 = 1.0 / (1.0 + 1.0) }).power(100));
    // Executable totals are multiples of the reduced weight sum.
    try t.expectEqual(@as(f64, 72), (Design{ .difference = 1, .sigma = 1.2, .weight1 = 1.0 / 3.0, .multiple = 3 }).executable(70.065711));
    try t.expectEqual(@as(f64, 84), (Design{ .difference = 1, .sigma = 1.2, .weight1 = 0.25, .multiple = 4 }).executable(82.665772));
    // Fractional solutions of the SAS 15.4 reference listing (six decimals).
    const root = (Design{ .difference = 1, .sigma = 1.2 }).sampleSize(0.9);
    try t.expectEqual(solver.Status.converged, root.status);
    try t.expect(@abs(root.x - 62.507429) < 5e-7);
    const unequal = (Design{ .difference = 1, .sigma = 1.2, .weight1 = 1.0 / 3.0 }).sampleSize(0.9);
    try t.expect(@abs(unequal.x - 70.065711) < 5e-7);
}

test "STAT-POWER-002 large noncentrality is summed from the Poisson mode and agrees across the switch" {
    const t = std.testing;
    // The two summation orders are the same series: compare them on both
    // sides of the nc=1000 switch against the independent integration.
    // N=2, alpha=0.01: noncentrality 2*effect^2 is 994.58 and 1003.52, and
    // the power is near P(|Z| < 31.6/63.66) = 0.38, far from both 0 and 1.
    for ([_]f64{ 22.3, 22.4 }) |effect| {
        const d: Design = .{ .kind = .one_sample, .difference = effect, .sigma = 1, .alpha = 0.01 };
        const direct = conditionalPower(d, 2, 65536);
        try t.expectApproxEqAbs(direct, d.power(2), 1e-9);
        try t.expect(d.power(2) > 0.3 and d.power(2) < 0.45);
    }
    const z: f64 = 0.3;
    var series: f64 = 0;
    var weight: f64 = @exp(-@as(f64, 40));
    for (0..400) |j| {
        const jf: f64 = @floatFromInt(j);
        series += weight * f.betaI(z, 4.5, 0.5 + jf);
        weight *= 40 / (jf + 1);
    }
    try t.expectApproxEqAbs(series, centred(z, 9, 40), 1e-13);
    // Huge effects: power is one to working precision, never NaN or a gap.
    try t.expect((Design{ .difference = 100, .sigma = 1 }).power(2.9) > 0.999);
    try t.expect((Design{ .kind = .one_sample, .difference = 100, .sigma = 1 }).power(1.9) > 0.999);
    try t.expect(std.math.isNan((Design{ .difference = 1e6, .sigma = 1 }).power(10)));
}
