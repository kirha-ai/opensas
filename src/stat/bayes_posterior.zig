//! STAT-COMMON-013 — shared Bayesian prior and posterior-summary contracts,
//! SAS/STAT 15.4 Chapter 8 (physical PDF pp.152–156 priors and inference,
//! pp.177–180 summary statistics).
//!
//! What lives here (procedure-independent):
//!   * `Prior` — a prior family with its support, properness and log density.
//!     Individual procedures own which families they accept and how their
//!     syntax maps onto these canonical parameters (ticket scope).
//!   * `summarize`, `equalTail`, `hpd` — the posterior summaries the guide
//!     defines over retained samples: mean, n−1 standard deviation, percentiles
//!     by definition 5 (p.178 "Sample percentiles are calculated using
//!     Definition 5"), the empirical equal-tail interval (p.179) and the
//!     Chen–Shao empirical HPD interval (p.179, steps 1–3).
//!   * `mcse` — Monte Carlo standard error σ/√ESS (p.178). The ESS itself
//!     (autocorrelation time cut-off, p.177) is a chain diagnostic owned by
//!     STAT-COMMON-014; for independent draws ESS = n.
//!   * `Posterior` — closed-form conjugate posteriors (normal/normal with known
//!     variance, beta/binomial, gamma/Poisson, inverse-gamma/normal variance,
//!     flat/normal) with exact mean, variance, quantiles, equal-tail and HPD
//!     intervals, used to verify the empirical summaries and to report sampling
//!     error (`meanZ`, `quantileSE`).
//!
//! What does NOT live here: drawing samples. Posterior sampling that has to
//! reproduce SAS output needs SAS's random-number stream; no substitute
//! generator is ever used (fail loud). PROC MCMC and the BAYES statements stay
//! gaps owned by their procedure tickets.
const std = @import("std");
const diag = @import("../diag.zig");
const fns = @import("../functions.zig");
const Value = @import("../value.zig").Value;

const inf = std.math.inf(f64);

// ── priors ───────────────────────────────────────────────────────────────────

pub const Family = enum {
    /// π(θ) ∝ 1 on the real line — improper (p.153).
    flat,
    /// a = mean, b = variance.
    normal,
    /// a = lower, b = upper; support [a, b].
    uniform,
    /// a = shape, b = scale: π(θ) ∝ θ^(a−1) e^(−θ/b), θ > 0.
    gamma,
    /// a = shape, b = scale: π(θ) ∝ θ^(−(a+1)) e^(−b/θ), θ > 0.
    igamma,
    /// a, b shape parameters; support (0, 1).
    beta,
};

pub const Prior = struct {
    family: Family,
    a: f64 = 0,
    b: f64 = 0,

    /// A flat prior is the only improper family here. Properness of the
    /// POSTERIOR is a separate question (`Posterior.flatNormal`).
    pub fn proper(self: Prior) bool {
        return self.family != .flat;
    }

    /// Hyperparameter check. Invalid hyperparameters are the user's program
    /// error (rc 1), reported through the captured diagnostics.
    pub fn validate(self: Prior, d: *diag.Diagnostics, line: usize, proc: []const u8) diag.Error!void {
        const finite = std.math.isFinite(self.a) and std.math.isFinite(self.b);
        const ok = switch (self.family) {
            .flat => true,
            .normal => finite and self.b > 0,
            .uniform => finite and self.a < self.b,
            .gamma, .igamma, .beta => finite and self.a > 0 and self.b > 0,
        };
        if (!ok) return d.fail(error.ExecError, line, "PROC {s}: invalid parameters ({d}, {d}) for the {s} prior distribution.", .{ proc, self.a, self.b, @tagName(self.family) });
    }

    pub fn inSupport(self: Prior, x: f64) bool {
        if (!std.math.isFinite(x)) return false;
        return switch (self.family) {
            .flat, .normal => true,
            .uniform => x >= self.a and x <= self.b,
            .gamma, .igamma => x > 0,
            .beta => x > 0 and x < 1,
        };
    }

    /// A parameter value (initial value or sample) outside the prior support
    /// has zero prior density: a user error, never silently clamped.
    pub fn checkSupport(self: Prior, d: *diag.Diagnostics, line: usize, proc: []const u8, name: []const u8, x: f64) diag.Error!void {
        if (!self.inSupport(x)) return d.fail(error.ExecError, line, "PROC {s}: the value {d} of parameter {s} is outside the support of its {s} prior distribution.", .{ proc, x, name, @tagName(self.family) });
    }

    /// Normalized log density (flat: 0, unnormalized); −∞ outside the support.
    pub fn logDensity(self: Prior, x: f64) f64 {
        if (!self.inSupport(x)) return -inf;
        return switch (self.family) {
            .flat => 0,
            .normal => -0.5 * @log(2 * std.math.pi * self.b) - (x - self.a) * (x - self.a) / (2 * self.b),
            .uniform => -@log(self.b - self.a),
            .gamma => (self.a - 1) * @log(x) - x / self.b - fns.lgammaOf(self.a) - self.a * @log(self.b),
            .igamma => self.a * @log(self.b) - fns.lgammaOf(self.a) - (self.a + 1) * @log(x) - self.b / x,
            .beta => (self.a - 1) * @log(x) + (self.b - 1) * @log(1 - x) - lbeta(self.a, self.b),
        };
    }
};

fn lbeta(a: f64, b: f64) f64 {
    return fns.lgammaOf(a) + fns.lgammaOf(b) - fns.lgammaOf(a + b);
}

// ── empirical posterior summaries ────────────────────────────────────────────

pub const Interval = struct { lower: f64, upper: f64 };

pub const Summary = struct {
    n: usize,
    mean: f64,
    /// Divisor n − 1 (p.178); NaN when n < 2.
    sd: f64,
    p25: f64,
    p50: f64,
    p75: f64,
};

/// Ascending copy of the retained samples. Samples are never missing: a NaN
/// here is an internal defect, not data, so it is rejected loudly.
pub fn sorted(arena: std.mem.Allocator, samples: []const f64) error{ OutOfMemory, MissingSample }![]f64 {
    for (samples) |x| if (std.math.isNan(x)) return error.MissingSample;
    const s = try arena.dupe(f64, samples);
    std.mem.sort(f64, s, {}, std.sort.asc(f64));
    return s;
}

/// Mean, sd and quartiles of ascending samples `s` (definition 5 percentiles).
pub fn summarize(s: []const f64) Summary {
    const n = s.len;
    if (n == 0) return .{ .n = 0, .mean = std.math.nan(f64), .sd = std.math.nan(f64), .p25 = std.math.nan(f64), .p50 = std.math.nan(f64), .p75 = std.math.nan(f64) };
    const cm = fns.cssMean(s);
    const sd = if (n < 2) std.math.nan(f64) else @sqrt(cm.css / @as(f64, @floatFromInt(n - 1)));
    return .{ .n = n, .mean = cm.mean, .sd = sd, .p25 = fns.pctlDef5(s, 25), .p50 = fns.pctlDef5(s, 50), .p75 = fns.pctlDef5(s, 75) };
}

/// 100(1−α)% equal-tail interval: the empirical α/2 and 1−α/2 percentiles
/// (p.179), by the same definition 5 as the other posterior percentiles.
pub fn equalTail(s: []const f64, alpha: f64) Interval {
    return .{ .lower = fns.pctlDef5(s, 100 * alpha / 2), .upper = fns.pctlDef5(s, 100 * (1 - alpha / 2)) };
}

/// Chen–Shao empirical 100(1−α)% HPD interval over ascending samples `s`
/// (p.179): R_j = (θ(j), θ(j+[(1−α)n])) for j = 1 … n−[(1−α)n]; the narrowest
/// wins. Null when no such interval exists (n−[(1−α)n] < 1).
/// ponytail: on equal widths the first (lowest) j is kept; the guide does not
/// state SAS's tie rule, and a tie needs exactly repeated sample spacings.
/// [·] is the integer part; the 1e-9 guard keeps e.g. 0.95·1000 at 950 when
/// the product lands a hair below the integer in binary.
pub fn hpd(s: []const f64, alpha: f64) ?Interval {
    const n = s.len;
    const k: usize = @intFromFloat(@floor((1 - alpha) * @as(f64, @floatFromInt(n)) + 1e-9));
    if (n == 0 or k >= n) return null;
    var best: usize = 0;
    var width = s[k] - s[0];
    var j: usize = 1;
    while (j + k < n) : (j += 1) {
        const w = s[j + k] - s[j];
        if (w < width) {
            width = w;
            best = j;
        }
    }
    return .{ .lower = s[best], .upper = s[best + k] };
}

/// Monte Carlo standard error σ/√m for effective sample size m (p.178).
pub fn mcse(sd: f64, ess: f64) f64 {
    return sd / @sqrt(ess);
}

// ── closed-form conjugate posteriors ─────────────────────────────────────────

pub const Posterior = union(enum) {
    normal: struct { mean: f64, variance: f64 },
    beta: struct { a: f64, b: f64 },
    gamma: struct { shape: f64, scale: f64 },
    igamma: struct { shape: f64, scale: f64 },

    /// Normal mean θ with prior N(m0, v0), y_i ~ N(θ, σ²) known σ²:
    /// precision 1/v0 + n/σ², mean (m0/v0 + Σy/σ²)/precision.
    pub fn normalNormal(prior: Prior, y: []const f64, sigma2: f64) Posterior {
        std.debug.assert(prior.family == .normal);
        var sum: f64 = 0;
        for (y) |v| sum += v;
        const prec = 1 / prior.b + @as(f64, @floatFromInt(y.len)) / sigma2;
        return .{ .normal = .{ .mean = (prior.a / prior.b + sum / sigma2) / prec, .variance = 1 / prec } };
    }

    /// Flat (improper) prior on a normal mean: posterior N(ȳ, σ²/n), proper
    /// only when n ≥ 1. With no data the posterior is improper and no
    /// inference is valid (p.153) — a user error, not a number.
    pub fn flatNormal(d: *diag.Diagnostics, line: usize, proc: []const u8, y: []const f64, sigma2: f64) diag.Error!Posterior {
        if (y.len == 0) return d.fail(error.ExecError, line, "PROC {s}: the flat prior with no observations gives an improper posterior distribution.", .{proc});
        var sum: f64 = 0;
        for (y) |v| sum += v;
        const n: f64 = @floatFromInt(y.len);
        return .{ .normal = .{ .mean = sum / n, .variance = sigma2 / n } };
    }

    /// Binomial probability with prior Beta(a, b): Beta(a + y, b + n − y).
    pub fn betaBinomial(d: *diag.Diagnostics, line: usize, proc: []const u8, prior: Prior, events: f64, trials: f64) diag.Error!Posterior {
        std.debug.assert(prior.family == .beta);
        if (!(events >= 0 and events <= trials and events == @floor(events) and trials == @floor(trials)))
            return d.fail(error.ExecError, line, "PROC {s}: binomial data ({d} of {d}) are outside the support of the likelihood.", .{ proc, events, trials });
        return .{ .beta = .{ .a = prior.a + events, .b = prior.b + trials - events } };
    }

    /// Poisson mean with prior Gamma(shape a, scale s): Gamma(a + Σy, s/(1 + n s)).
    pub fn gammaPoisson(d: *diag.Diagnostics, line: usize, proc: []const u8, prior: Prior, y: []const f64) diag.Error!Posterior {
        std.debug.assert(prior.family == .gamma);
        var sum: f64 = 0;
        for (y) |v| {
            if (!(v >= 0 and v == @floor(v))) return d.fail(error.ExecError, line, "PROC {s}: the count {d} is outside the support of the Poisson likelihood.", .{ proc, v });
            sum += v;
        }
        const n: f64 = @floatFromInt(y.len);
        return .{ .gamma = .{ .shape = prior.a + sum, .scale = prior.b / (1 + n * prior.b) } };
    }

    /// Normal variance with known mean μ and prior IGamma(a, b):
    /// IGamma(a + n/2, b + Σ(y − μ)²/2).
    pub fn igammaNormalVariance(prior: Prior, y: []const f64, mu: f64) Posterior {
        std.debug.assert(prior.family == .igamma);
        var ss: f64 = 0;
        for (y) |v| ss += (v - mu) * (v - mu);
        return .{ .igamma = .{ .shape = prior.a + @as(f64, @floatFromInt(y.len)) / 2, .scale = prior.b + ss / 2 } };
    }

    /// Null when the moment does not exist (inverse gamma with shape ≤ 1).
    pub fn mean(self: Posterior) ?f64 {
        return switch (self) {
            .normal => |p| p.mean,
            .beta => |p| p.a / (p.a + p.b),
            .gamma => |p| p.shape * p.scale,
            .igamma => |p| if (p.shape > 1) p.scale / (p.shape - 1) else null,
        };
    }

    /// Null when the moment does not exist (inverse gamma with shape ≤ 2).
    pub fn variance(self: Posterior) ?f64 {
        return switch (self) {
            .normal => |p| p.variance,
            .beta => |p| p.a * p.b / ((p.a + p.b) * (p.a + p.b) * (p.a + p.b + 1)),
            .gamma => |p| p.shape * p.scale * p.scale,
            .igamma => |p| if (p.shape > 2) p.scale * p.scale / ((p.shape - 1) * (p.shape - 1) * (p.shape - 2)) else null,
        };
    }

    pub fn pdf(self: Posterior, x: f64) f64 {
        const lp = switch (self) {
            .normal => |p| (Prior{ .family = .normal, .a = p.mean, .b = p.variance }).logDensity(x),
            .beta => |p| (Prior{ .family = .beta, .a = p.a, .b = p.b }).logDensity(x),
            .gamma => |p| (Prior{ .family = .gamma, .a = p.shape, .b = p.scale }).logDensity(x),
            .igamma => |p| (Prior{ .family = .igamma, .a = p.shape, .b = p.scale }).logDensity(x),
        };
        return @exp(lp);
    }

    /// Exact quantile, 0 < q < 1.
    pub fn quantile(self: Posterior, q: f64) f64 {
        return switch (self) {
            .normal => |p| fns.distQuantile(.normal, q, &num(p.mean, @sqrt(p.variance))).?,
            .beta => |p| fns.distQuantile(.beta, q, &num(p.a, p.b)).?,
            .gamma => |p| fns.distQuantile(.gamma, q, &num(p.shape, p.scale)).?,
            // X ~ IGamma(a, b) ⇔ 1/X ~ Gamma(a, scale 1/b).
            .igamma => |p| 1 / fns.distQuantile(.gamma, 1 - q, &num(p.shape, 1 / p.scale)).?,
        };
    }

    pub fn equalTail(self: Posterior, alpha: f64) Interval {
        return .{ .lower = self.quantile(alpha / 2), .upper = self.quantile(1 - alpha / 2) };
    }

    /// Exact HPD of a unimodal posterior: the narrowest [Q(p), Q(p + 1 − α)]
    /// over p ∈ (0, α), by golden-section search on the lower tail mass.
    pub fn hpd(self: Posterior, alpha: f64) Interval {
        if (self == .normal) return self.equalTail(alpha);
        const g: f64 = (@sqrt(5.0) - 1.0) / 2.0;
        var lo: f64 = 1e-12;
        var hi: f64 = alpha - 1e-12;
        var it: usize = 0;
        while (it < 200 and hi - lo > 1e-12) : (it += 1) {
            const p1 = hi - g * (hi - lo);
            const p2 = lo + g * (hi - lo);
            if (self.width(p1, alpha) < self.width(p2, alpha)) hi = p2 else lo = p1;
        }
        const p = (lo + hi) / 2;
        return .{ .lower = self.quantile(p), .upper = self.quantile(p + 1 - alpha) };
    }
    fn width(self: Posterior, p: f64, alpha: f64) f64 {
        return self.quantile(p + 1 - alpha) - self.quantile(p);
    }

    /// Sampling error of a sample mean against the exact posterior mean, in
    /// Monte Carlo standard errors: (x̄ − E[θ|y]) / (σ/√m).
    pub fn meanZ(self: Posterior, sample_mean: f64, sample_sd: f64, ess: f64) ?f64 {
        const m = self.mean() orelse return null;
        return (sample_mean - m) / mcse(sample_sd, ess);
    }

    /// Asymptotic standard error of the empirical q-quantile from m
    /// independent draws: √(q(1−q)/m) / f(Q(q)).
    pub fn quantileSE(self: Posterior, q: f64, ess: f64) f64 {
        return @sqrt(q * (1 - q) / ess) / self.pdf(self.quantile(q));
    }
};

/// Distribution arguments in the `functions.distQuantile` layout (two leading
/// slots are the name and probability; parameters start at index 2).
fn num(p1: f64, p2: f64) [4]Value {
    return .{ Value.missing, Value.missing, .{ .num = p1 }, .{ .num = p2 } };
}

// ── tests ────────────────────────────────────────────────────────────────────

const t = std.testing;

fn quasiSample(arena: std.mem.Allocator, post: Posterior, n: usize) ![]f64 {
    // Deterministic stratified "draws" Q((i − 0.5)/n): exercises the empirical
    // summaries against exact answers without any random stream.
    const s = try arena.alloc(f64, n);
    for (s, 0..) |*x, i| x.* = post.quantile((@as(f64, @floatFromInt(i)) + 0.5) / @as(f64, @floatFromInt(n)));
    return s;
}

test "STAT-COMMON-013 hand-calculated definition-5 percentiles, equal-tail and Chen-Shao HPD" {
    const s = [_]f64{ 1, 2, 3, 4, 10 };
    const sm = summarize(&s);
    try t.expectEqual(@as(usize, 5), sm.n);
    try t.expectApproxEqAbs(4.0, sm.mean, 1e-15);
    // Σ(x−4)² = 9+4+1+0+36 = 50; 50/4 = 12.5.
    try t.expectApproxEqAbs(@sqrt(12.5), sm.sd, 1e-14);
    // Def 5, n=5: 25% → np=1.25 → x(2)=2; 50% → 2.5 → x(3)=3; 75% → 3.75 → x(4)=4.
    try t.expectEqual(@as(f64, 2), sm.p25);
    try t.expectEqual(@as(f64, 3), sm.p50);
    try t.expectEqual(@as(f64, 4), sm.p75);
    // α=0.4: equal-tail = 20% (np=1, integer → (x1+x2)/2 = 1.5) and 80% (np=4 → (x4+x5)/2 = 7).
    const et = equalTail(&s, 0.4);
    try t.expectEqual(@as(f64, 1.5), et.lower);
    try t.expectEqual(@as(f64, 7), et.upper);
    // HPD α=0.4: [(0.6)(5)] = 3; R1 = (1,4) w3, R2 = (2,10) w8 → (1,4).
    const h = hpd(&s, 0.4).?;
    try t.expectEqual(@as(f64, 1), h.lower);
    try t.expectEqual(@as(f64, 4), h.upper);
    // Equal widths keep the first: {1,2,3,4}, α=0.5 → k=2, (1,3) and (2,4).
    const tie = hpd(&[_]f64{ 1, 2, 3, 4 }, 0.5).?;
    try t.expectEqual(@as(f64, 1), tie.lower);
    // [(0.95)(1000)] must be 950 (not 949): the interval spans 951 samples.
    var big: [1000]f64 = undefined;
    for (&big, 0..) |*x, i| x.* = @floatFromInt(i);
    const hb = hpd(&big, 0.05).?;
    try t.expectEqual(@as(f64, 950), hb.upper - hb.lower);
    // n=2, α=0.05: [(0.95)(2)] = 1 → only R1 = (x1, x2).
    const h2 = hpd(&[_]f64{ 1, 2 }, 0.05).?;
    try t.expect(h2.lower == 1 and h2.upper == 2);
    // No interval when n − [(1−α)n] < 1 (α = 0) or there are no samples.
    try t.expect(hpd(&[_]f64{ 1, 2 }, 0) == null);
    try t.expect(hpd(&[_]f64{}, 0.05) == null);
    try t.expectEqual(@as(f64, 0.5), mcse(2, 16));
}

test "STAT-COMMON-013 normal-normal conjugate posterior matches the hand formula and the SAS reference draws" {
    // Published-shape example: 12 invented observations, prior N(0, var=10000),
    // known variance 100 — the reference PROC MCMC program's model.
    const x = [_]f64{ 43, 90, 84, 87, 116, 95, 86, 99, 93, 92, 121, 71 };
    const prior: Prior = .{ .family = .normal, .a = 0, .b = 10000 };
    const post = Posterior.normalNormal(prior, &x, 100);
    // Σx = 1077; precision = 1e-4 + 0.12 = 0.1201; mean = 10.77/0.1201.
    try t.expectApproxEqAbs(89.6752706078268, post.mean().?, 1e-10);
    try t.expectApproxEqAbs(8.326394671107411, post.variance().?, 1e-12);
    // SAS 9.4 reference (seed 271828, 1000 conjugate draws): mean 89.6811,
    // sd 2.9942, 95% HPD (83.6713, 95.2243). Conjugate draws are independent
    // (ESS = n), so the sampling error is |z| ≈ 0.06 MCSE — consistent.
    const z = post.meanZ(89.6811, 2.9942, 1000).?;
    try t.expect(@abs(z) < 0.1);
    // Exact 95% interval 89.6753 ± 1.959964·2.885549 = (84.019698, 95.330843);
    // the reference endpoints lie within 2 quantile standard errors.
    const iv = post.hpd(0.05);
    try t.expectApproxEqAbs(84.019698, iv.lower, 1e-5);
    try t.expectApproxEqAbs(95.330843, iv.upper, 1e-5);
    const se_lo = post.quantileSE(0.025, 1000);
    try t.expect(@abs(83.6713 - iv.lower) < 2 * se_lo and @abs(95.2243 - iv.upper) < 2 * se_lo);
    // Empirical summaries over deterministic quasi-draws converge to the exact ones.
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const s = try sorted(arena.allocator(), try quasiSample(arena.allocator(), post, 4000));
    const sm = summarize(s);
    try t.expectApproxEqAbs(post.mean().?, sm.mean, 1e-6);
    try t.expectApproxEqAbs(@sqrt(post.variance().?), sm.sd, 5e-3);
    try t.expectApproxEqAbs(post.quantile(0.5), sm.p50, 1e-3);
    const eh = hpd(s, 0.05).?;
    try t.expectApproxEqAbs(iv.lower, eh.lower, 2e-2);
    try t.expectApproxEqAbs(iv.upper, eh.upper, 2e-2);
}

test "STAT-COMMON-013 beta-binomial, gamma-Poisson and inverse-gamma conjugate posteriors" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    var d = diag.Diagnostics.init(arena.allocator());
    // Beta(1,1) prior, 2 events in 10 trials → Beta(3, 9): mean 3/12, var 27/(144·13).
    const bb = try Posterior.betaBinomial(&d, 1, "TEST", .{ .family = .beta, .a = 1, .b = 1 }, 2, 10);
    try t.expectApproxEqAbs(0.25, bb.mean().?, 1e-15);
    try t.expectApproxEqAbs(27.0 / 1872.0, bb.variance().?, 1e-15);
    // Gamma(shape 2, scale 1), counts {3,1,4,1,5} → Gamma(16, 1/6): mean 8/3, var 4/9.
    const gp = try Posterior.gammaPoisson(&d, 1, "TEST", .{ .family = .gamma, .a = 2, .b = 1 }, &.{ 3, 1, 4, 1, 5 });
    try t.expectApproxEqAbs(8.0 / 3.0, gp.mean().?, 1e-14);
    try t.expectApproxEqAbs(4.0 / 9.0, gp.variance().?, 1e-14);
    // IGamma(3, 2), μ=0, y {1,−2,2} (Σy²=9) → IGamma(4.5, 6.5): mean 6.5/3.5, var 6.5²/(3.5²·2.5).
    const ig = Posterior.igammaNormalVariance(.{ .family = .igamma, .a = 3, .b = 2 }, &.{ 1, -2, 2 }, 0);
    try t.expectApproxEqAbs(6.5 / 3.5, ig.mean().?, 1e-14);
    try t.expectApproxEqAbs(42.25 / 30.625, ig.variance().?, 1e-14);
    try t.expect((Posterior{ .igamma = .{ .shape = 1, .scale = 1 } }).mean() == null);
    try t.expect((Posterior{ .igamma = .{ .shape = 2, .scale = 1 } }).variance() == null);
    for ([_]Posterior{ bb, gp, ig }) |post| {
        // Exact quantiles invert the CDF: equal-tail mass ≈ 0.95 by numerical integration of pdf.
        const et = post.equalTail(0.05);
        const h = post.hpd(0.05);
        // HPD of a skewed unimodal posterior is narrower and has equal density at its ends.
        try t.expect(h.upper - h.lower < et.upper - et.lower);
        try t.expectApproxEqRel(post.pdf(h.lower), post.pdf(h.upper), 1e-3);
        // Quantile round trip through Simpson integration of the density.
        try t.expectApproxEqAbs(0.95, simpson(post, et.lower, et.upper), 1e-6);
        try t.expectApproxEqAbs(0.95, simpson(post, h.lower, h.upper), 1e-6);
        // Empirical summaries of 4000 quasi-draws vs the exact posterior.
        const s = try sorted(arena.allocator(), try quasiSample(arena.allocator(), post, 4000));
        const sm = summarize(s);
        try t.expectApproxEqRel(post.mean().?, sm.mean, 1e-3);
        // Stratified draws truncate the tails: the inverse gamma (shape 4.5)
        // sd is 1.1% low at n = 4000, hence 2%.
        try t.expectApproxEqRel(@sqrt(post.variance().?), sm.sd, 2e-2);
        const ee = equalTail(s, 0.05);
        try t.expectApproxEqRel(et.lower, ee.lower, 1e-2);
        try t.expectApproxEqRel(et.upper, ee.upper, 1e-2);
        const eh = hpd(s, 0.05).?;
        try t.expectApproxEqRel(h.lower, eh.lower, 2e-2);
        try t.expectApproxEqRel(h.upper, eh.upper, 2e-2);
        // Sampling error is reported, in MCSE units, for the empirical mean.
        try t.expect(@abs(post.meanZ(sm.mean, sm.sd, 4000).?) < 1);
    }
    try t.expect(!d.hasErrors());
}

fn simpson(post: Posterior, a: f64, b: f64) f64 {
    const n: usize = 20000;
    const h = (b - a) / @as(f64, @floatFromInt(n));
    var s = post.pdf(a) + post.pdf(b);
    var i: usize = 1;
    while (i < n) : (i += 1) s += post.pdf(a + h * @as(f64, @floatFromInt(i))) * @as(f64, if (i % 2 == 1) 4 else 2);
    return s * h / 3;
}

test "STAT-COMMON-013 improper priors and support violations fail loud as user errors" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    diag.resetGap();
    const flat: Prior = .{ .family = .flat };
    try t.expect(!flat.proper());
    try t.expect((Prior{ .family = .normal, .a = 0, .b = 1 }).proper());
    try t.expectEqual(@as(f64, 0), flat.logDensity(1e300));
    // Flat prior on a normal mean: proper posterior N(ȳ, σ²/n) once n ≥ 1.
    var d = diag.Diagnostics.init(arena.allocator());
    const fp = try Posterior.flatNormal(&d, 1, "TEST", &.{ 1, 2, 6 }, 3);
    try t.expectEqual(@as(f64, 3), fp.mean().?);
    try t.expectEqual(@as(f64, 1), fp.variance().?);
    try t.expect(!d.hasErrors());
    // ... and an improper posterior with no data: an error, never a number.
    try t.expectError(error.ExecError, Posterior.flatNormal(&d, 2, "TEST", &.{}, 3));
    // Invalid hyperparameters.
    for ([_]Prior{
        .{ .family = .normal, .a = 0, .b = 0 },
        .{ .family = .uniform, .a = 1, .b = 1 },
        .{ .family = .gamma, .a = -1, .b = 1 },
        .{ .family = .igamma, .a = 1, .b = 0 },
        .{ .family = .beta, .a = 1, .b = std.math.inf(f64) },
    }) |p| try t.expectError(error.ExecError, p.validate(&d, 3, "TEST"));
    try (Prior{ .family = .beta, .a = 2, .b = 3 }).validate(&d, 3, "TEST");
    // Support: zero density (−∞ log) outside, and a loud error for a value there.
    const be: Prior = .{ .family = .beta, .a = 2, .b = 3 };
    try t.expect(!be.inSupport(0) and !be.inSupport(1) and be.inSupport(0.5));
    try t.expectEqual(-inf, be.logDensity(1.5));
    try t.expectError(error.ExecError, be.checkSupport(&d, 4, "TEST", "p", 1.5));
    const ga: Prior = .{ .family = .gamma, .a = 2, .b = 1 };
    try t.expect(!ga.inSupport(0) and !ga.inSupport(std.math.nan(f64)));
    const un: Prior = .{ .family = .uniform, .a = 0, .b = 2 };
    try t.expect(un.inSupport(0) and un.inSupport(2) and !un.inSupport(2.0001));
    try t.expectApproxEqAbs(-@log(2.0), un.logDensity(1), 1e-15);
    // Normalized densities integrate to 1 (Gamma(2,1) at x=1: e^-1; Beta(2,3) at 0.5: 12·0.5·0.25 = 1.5).
    try t.expectApproxEqAbs(@exp(-1.0), @exp(ga.logDensity(1)), 1e-14);
    try t.expectApproxEqAbs(1.5, @exp(be.logDensity(0.5)), 1e-13);
    // Likelihood support violations.
    try t.expectError(error.ExecError, Posterior.betaBinomial(&d, 5, "TEST", be, 11, 10));
    try t.expectError(error.ExecError, Posterior.gammaPoisson(&d, 6, "TEST", ga, &.{ 1, -1 }));
    try t.expectError(error.ExecError, Posterior.gammaPoisson(&d, 6, "TEST", ga, &.{1.5}));
    // Missing samples are a defect, rejected.
    try t.expectError(error.MissingSample, sorted(arena.allocator(), &.{ 1, std.math.nan(f64) }));
    // These are user errors (rc 1), not gaps.
    try t.expect(!diag.gapHit());
    try t.expectEqual(@as(u8, 1), diag.exitCode(diag.gapHit(), d.hasErrors()));
}
