//! BETA(THETA=EST): the SAS 9.4 M9 likelihood iteration in (theta, sigma,
//! alpha, beta), each of the last three supplied or estimated.
//! The same iteration with the threshold supplied serves beta fits with
//! scale and second shape estimated, and power function fits (second shape
//! held at one) with the scale estimated.
//!
//! The manual documents only "maximum likelihood estimates" (Base SAS 9.4
//! Procedures Guide: Statistical Procedures, p. 359). The rules are those of
//! the beta scale iteration (univ_beta_fit.zig) with the threshold added;
//! with the start below they reproduce M9 ParameterEstimates to nine digits
//! in about half of several hundred invented samples M9 fits, and M9's
//! "cannot be estimated" outcome in most samples it does not fit:
//!   - starting shapes: the supplied values, else the four-moment values;
//!   - starting scale: the supplied value, else the four-moment width when
//!     it exceeds the sample range, else the range + 0.1;
//!   - lower scale bound: range + min(0.002, a tenth of the excess of the
//!     four-moment width over the range), or range + 0.002 without an excess;
//!   - starting threshold: mean - sigma*alpha/(alpha+beta) when it lies
//!     between maximum - sigma and the minimum, else the midpoint of the two;
//!   - upper threshold bound: minimum - min(0.001, a tenth of the distance
//!     from that first-moment threshold to the minimum), or minimum - 0.001
//!     when the first-moment threshold is not below the minimum;
//!   - Newton steps on the observed information; a ridge of ||H||/32 (packed
//!     upper triangle, a unit diagonal for each parameter not iterated),
//!     quadrupled until positive definite, when the information is indefinite
//!     or its condition number exceeds 1e6;
//!   - a step covers at most half the distance to a bound, but a parameter
//!     moves onto its bound when that point is at least as likely;
//!   - a threshold or scale resting on its bound leaves it when its score
//!     points inward, unless the step would then point outward again: it
//!     stays held and the step is solved without it;
//!   - convergence when the Newton decrement is at most 1e-8 max(1,|logL|),
//!     or the gain of a step from an indefinite point is at most 1e-7 of it
//!     and no score of an iterated parameter exceeds 0.003 (inferred);
//!   - no estimate after 50 iterations or when no step improves.
//! Two rules are inferred from M9's outcomes, not from its iterates:
//!   - a small-gain stop with the upper endpoint on the largest observation
//!     (to rounding) is the likelihood pole of a second shape below one, not
//!     an estimate: M9 printed no curve in all 88 such samples;
//!   - ponytail: when the first-moment threshold is not below the
//!     minimum and the iteration from the midpoint does not end at a
//!     Newton-converged point or on a bound, M9 reports the upper threshold
//!     bound (25 of 27 such samples); how it gets there is not identified, so
//!     the iteration is repeated from that bound.
//!
//! Accepted difference (user ruling as for the Weibull threshold fit; policy:
//! docs/decisions.md D-034). All eight THETA=EST masks, and a supplied
//! threshold with scale and second shape estimated, go through this module,
//! not the simplex search. M9 printouts that are not stationary points are
//! reproduced, not improved. Inferred from outcomes: the likelihood-pole rule
//! (`pole_margin`), the restart from the upper threshold bound, and the 0.003
//! score bound (`small_gain_score`, a stand-in for M9's unknown test). Do NOT
//! tune or move a constant for a sample; replace an inferred rule only with
//! measured M9 behaviour. Every request logs "WARNING: BETA(THETA=EST): the
//! estimates may differ from SAS 9.4." (univ_distribution_fit.zig); no curve
//! is M9's WARNING and NOTE, rc 0; an observation on or outside a supplied
//! endpoint is M9's ERROR for that curve only.
//! Check: tests/corpus/stat_univ_fit_beta_*.sas,
//! stat_univ_fit_endpoint_support.sas.
//!
//! Power function. POWER(THETA=v SIGMA=EST [ALPHA=v]) and BETA(THETA=v
//! SIGMA=EST BETA=1) run this iteration with the same start and bounds and
//! log "WARNING: POWER(SIGMA=EST): the estimates may differ from SAS 9.4."
//! (BETA(SIGMA=EST) for the beta spelling). Do NOT bring back the range-based
//! scale rule (scale = range + min(0.002, excess/10)) for a single sample: it
//! omitted 58 of 211 M9 fits. PARETO(THETA= SIGMA=v) takes ridge steps, with
//! no simplex fallback.
//! Check: tests/corpus/stat_univ_fit_power_theta_supplied.sas;
//! univ_endpoint_fit.zig tests (testdata/univ_endpoint_power_dev3_cases.txt).
const std = @import("std");
const f = @import("../functions.zig");

pub const Status = enum { converged, bound, failed };
pub const Outcome = struct {
    status: Status,
    theta: f64 = 0,
    sigma: f64 = 0,
    alpha: f64 = 0,
    beta: f64 = 0,
    log_likelihood: f64 = 0,
    iterations: usize = 0,
    /// Stopped on the Newton decrement, not on a small gain.
    newton: bool = false,
};

pub const Request = struct {
    /// Supplied threshold, or null to estimate it. Supplied together with an
    /// estimated scale and second shape it runs the same iteration with the
    /// threshold held; `sigma` must then be null.
    theta: ?f64 = null,
    /// Supplied scale, or null to estimate it.
    sigma: ?f64,
    /// Four-moment width; used only when the scale is estimated.
    width: f64 = 0,
    /// Supplied shape, or the four-moment starting value.
    alpha: f64,
    beta: f64,
    estimate_alpha: bool,
    estimate_beta: bool,
};

const shape_floor = 0.001;
const theta_margin = 0.001;
const max_iterations = 50;
/// A small-gain stop with the upper endpoint this close to the largest
/// observation, in sample ranges, is the iteration running into that endpoint.
/// Measured on M9 "no curve" samples: such stops end below 1e-10 (second shape
/// under one) or near 1e-7 (second shape one, flat likelihood); stops M9
/// prints are above 1e-2. The value is the middle of that gap.
const pole_margin = 1e-6;

/// A small-gain stop is an estimate only when the scores of the iterated
/// parameters are small too. Measured on M9: where it prints exactly such a
/// stop the largest score is at most 0.0023 (53 samples, all with data of
/// the order 1e6); at such stops where it prints no curve or goes on, 0.0037
/// or more (mostly 0.01..25, tiny steps under a ridge of 1e3..1e8). The value
/// is the middle of that gap, inferred, not documented.
const small_gain_score = 0.003;

const Vec = [4]f64;
const Mat = [4][4]f64;

const Evaluation = struct { g: Vec, h: Mat, likelihood: f64 };

/// Scores and observed information (minus the Hessian) in
/// (theta, sigma, alpha, beta).
fn evaluate(x: []const f64, p: Vec) ?Evaluation {
    const n: f64 = @floatFromInt(x.len);
    const theta = p[0];
    const sigma = p[1];
    const a = p[2];
    const b = p[3];
    if (!(x[0] - theta > 0) or !(theta + sigma - x[x.len - 1] > 0) or !(a > 0) or !(b > 0) or !(sigma > 0)) return null;
    var lu: f64 = 0;
    var lv: f64 = 0;
    var iu: f64 = 0;
    var iv: f64 = 0;
    var iu2: f64 = 0;
    var iv2: f64 = 0;
    for (x) |value| {
        const u = value - theta;
        const v = theta + sigma - value;
        lu += @log(u / sigma);
        lv += @log(v / sigma);
        iu += 1 / u;
        iv += 1 / v;
        iu2 += 1 / (u * u);
        iv2 += 1 / (v * v);
    }
    const tab = f.trigammaOf(a + b);
    const dab = f.digammaOf(a + b);
    const likelihood = (a - 1) * lu + (b - 1) * lv - n * @log(sigma) - n * (f.lgammaOf(a) + f.lgammaOf(b) - f.lgammaOf(a + b));
    if (!std.math.isFinite(likelihood)) return null;
    var h: Mat = undefined;
    h[0][0] = (a - 1) * iu2 + (b - 1) * iv2;
    h[0][1] = (b - 1) * iv2;
    h[0][2] = iu;
    h[0][3] = -iv;
    h[1][1] = (b - 1) * iv2 - n * (a + b - 1) / (sigma * sigma);
    h[1][2] = n / sigma;
    h[1][3] = -iv + n / sigma;
    h[2][2] = n * (f.trigammaOf(a) - tab);
    h[2][3] = -n * tab;
    h[3][3] = n * (f.trigammaOf(b) - tab);
    for (0..4) |i| {
        for (0..i) |j| h[i][j] = h[j][i];
    }
    return .{
        .g = .{ -(a - 1) * iu + (b - 1) * iv, (b - 1) * iv - n * (a + b - 1) / sigma, lu + n * (dab - f.digammaOf(a)), lv + n * (dab - f.digammaOf(b)) },
        .h = h,
        .likelihood = likelihood,
    };
}

/// Symmetric system of the parameters that move in this iteration.
const Reduced = struct {
    k: usize,
    h: Mat,
    g: Vec,

    fn cholesky(self: Reduced, ridge: f64) ?Mat {
        var l: Mat = std.mem.zeroes(Mat);
        for (0..self.k) |i| {
            for (0..i + 1) |j| {
                var v = self.h[i][j] + (if (i == j) ridge else 0);
                for (0..j) |q| v -= l[i][q] * l[j][q];
                if (i == j) {
                    if (!(v > 0)) return null;
                    l[i][j] = @sqrt(v);
                } else l[i][j] = v / l[j][j];
            }
        }
        return l;
    }

    fn solve(self: Reduced, l: Mat) Vec {
        var y: Vec = .{ 0, 0, 0, 0 };
        for (0..self.k) |i| {
            var v = self.g[i];
            for (0..i) |q| v -= l[i][q] * y[q];
            y[i] = v / l[i][i];
        }
        var d: Vec = .{ 0, 0, 0, 0 };
        var i = self.k;
        while (i > 0) {
            i -= 1;
            var v = y[i];
            for (i + 1..self.k) |q| v -= l[q][i] * d[q];
            d[i] = v / l[i][i];
        }
        return d;
    }

    /// Smallest and largest eigenvalue (cyclic Jacobi).
    fn spectrum(self: Reduced) [2]f64 {
        var a = self.h;
        const k = self.k;
        for (0..100) |_| {
            var off: f64 = 0;
            var diagonal: f64 = 0;
            for (0..k) |i| {
                diagonal += a[i][i] * a[i][i];
                for (0..i) |j| off += a[i][j] * a[i][j];
            }
            if (off <= 1e-300 or off <= 1e-32 * diagonal) break;
            for (0..k) |p| {
                for (p + 1..k) |q| {
                    if (a[p][q] == 0) continue;
                    const theta = (a[q][q] - a[p][p]) / (2 * a[p][q]);
                    const t = if (theta != 0) std.math.copysign(@as(f64, 1), theta) / (@abs(theta) + @sqrt(theta * theta + 1)) else 1;
                    const c = 1 / @sqrt(t * t + 1);
                    const s = t * c;
                    for (0..k) |r| {
                        const arp = a[r][p];
                        const arq = a[r][q];
                        a[r][p] = c * arp - s * arq;
                        a[r][q] = s * arp + c * arq;
                    }
                    for (0..k) |r| {
                        const apr = a[p][r];
                        const aqr = a[q][r];
                        a[p][r] = c * apr - s * aqr;
                        a[q][r] = s * apr + c * aqr;
                    }
                }
            }
        }
        var low = a[0][0];
        var high = a[0][0];
        for (1..k) |i| {
            low = @min(low, a[i][i]);
            high = @max(high, a[i][i]);
        }
        return .{ low, high };
    }

    fn firstRidge(self: Reduced) f64 {
        var sum: f64 = @floatFromInt(4 - self.k);
        for (0..self.k) |i| {
            for (i..self.k) |j| sum += self.h[i][j] * self.h[i][j];
        }
        return @sqrt(sum) / 32;
    }
};

fn tolerance(scale: f64, likelihood: f64) f64 {
    return scale * @max(1, @abs(likelihood));
}

const Bounds = struct {
    /// Upper threshold bound.
    upper: f64,
    /// The pole maximum - sigma below the threshold, for a supplied scale.
    lower: ?f64,
    /// Lower bound of an estimated scale.
    floor: f64,
};

fn step(p: Vec, t: f64, delta: Vec) Vec {
    var q: Vec = undefined;
    for (0..4) |i| q[i] = p[i] + t * delta[i];
    return q;
}

fn outcome(status: Status, p: Vec, likelihood: f64, iterations: usize, newton: bool) Outcome {
    return .{ .status = status, .theta = p[0], .sigma = p[1], .alpha = p[2], .beta = p[3], .log_likelihood = likelihood, .iterations = iterations, .newton = newton };
}

fn iterate(x: []const f64, start: Vec, bounds: Bounds, free: [4]bool) Outcome {
    const failed: Outcome = .{ .status = .failed };
    var p = start;
    var at = evaluate(x, p) orelse return failed;
    // A parameter resting on its bound; it leaves when its score points inward.
    var on_theta = free[0] and p[0] == bounds.upper and at.g[0] > 0;
    var on_sigma = false;
    for (0..max_iterations) |iteration| {
        if (on_theta and at.g[0] < 0) on_theta = false;
        if (on_sigma and at.g[1] > 0) on_sigma = false;
        var delta: Vec = undefined;
        var definite = false;
        var moving: [4]bool = undefined;
        while (true) {
            var index: [4]usize = undefined;
            var system: Reduced = .{ .k = 0, .h = undefined, .g = undefined };
            for (0..4) |i| if (free[i] and !(i == 0 and on_theta) and !(i == 1 and on_sigma)) {
                index[system.k] = i;
                system.k += 1;
            };
            if (system.k == 0) return outcome(.bound, p, at.likelihood, iteration, true);
            for (0..system.k) |i| {
                system.g[i] = at.g[index[i]];
                for (0..system.k) |j| system.h[i][j] = at.h[index[i]][index[j]];
            }
            var reduced: Vec = undefined;
            var regular = false;
            var converged = false;
            const plain = system.cholesky(0);
            definite = plain != null;
            if (plain) |l| {
                reduced = system.solve(l);
                var decrement: f64 = 0;
                for (0..system.k) |i| decrement += system.g[i] * reduced[i];
                converged = decrement <= tolerance(1e-8, at.likelihood);
                const ends = system.spectrum();
                regular = @max(1, ends[1]) <= 1e6 * @min(1, ends[0]);
            }
            if (!regular and !converged) {
                var ridge = system.firstRidge();
                var growth: usize = 0;
                const l = while (true) : (growth += 1) {
                    if (system.cholesky(ridge)) |l| break l;
                    if (growth == 64) return failed;
                    ridge *= 4;
                };
                reduced = system.solve(l);
            }
            delta = .{ 0, 0, 0, 0 };
            for (0..system.k) |i| {
                if (!std.math.isFinite(reduced[i])) return failed;
                delta[index[i]] = reduced[i];
            }
            // A parameter resting on its bound whose step points outward
            // stays there, and the step is taken again without it.
            var held = false;
            if (free[0] and !on_theta and p[0] == bounds.upper and delta[0] > 0) {
                on_theta = true;
                held = true;
            }
            if (free[1] and !on_sigma and p[1] == bounds.floor and delta[1] < 0) {
                on_sigma = true;
                held = true;
            }
            if (held) continue;
            moving = .{ false, false, false, false };
            for (index[0..system.k]) |i| moving[i] = true;
            if (converged) return outcome(if (on_theta or on_sigma) .bound else .converged, p, at.likelihood, iteration, true);
            break;
        }
        var fraction: f64 = 1;
        for (2..4) |i| {
            if (delta[i] < 0) fraction = @min(fraction, 0.5 * (p[i] - shape_floor) / -delta[i]);
        }
        // The bound a full step would cross first, if half the way to it is
        // shorter than the step.
        var edge: ?usize = null;
        var edge_value: f64 = 0;
        var whole: f64 = 0;
        if (delta[0] > 0 and 0.5 * (bounds.upper - p[0]) / delta[0] < fraction) {
            edge = 0;
            edge_value = bounds.upper;
            whole = (bounds.upper - p[0]) / delta[0];
            fraction = 0.5 * whole;
        }
        if (bounds.lower) |lower| if (delta[0] < 0 and 0.5 * (p[0] - lower) / -delta[0] < fraction) {
            // The pole is a limit, not a point the threshold can rest on.
            edge = null;
            fraction = 0.5 * (p[0] - lower) / -delta[0];
        };
        if (delta[1] < 0 and 0.5 * (p[1] - bounds.floor) / -delta[1] < fraction) {
            edge = 1;
            edge_value = bounds.floor;
            whole = (p[1] - bounds.floor) / -delta[1];
            fraction = 0.5 * whole;
        }
        if (edge) |axis| {
            var on = step(p, whole, delta);
            on[axis] = edge_value;
            if (evaluate(x, on)) |there| {
                const half_likelihood = if (evaluate(x, step(p, fraction, delta))) |h| h.likelihood else -std.math.inf(f64);
                if (there.likelihood >= at.likelihood and there.likelihood >= half_likelihood) {
                    // No small-gain stop here: after moving onto a bound M9
                    // goes on to fit the remaining parameters (unlike the
                    // scale iteration of univ_beta_fit.zig).
                    p = on;
                    at = there;
                    if (axis == 0) on_theta = true else on_sigma = true;
                    continue;
                }
            }
        }
        var next: Vec = undefined;
        var there: Evaluation = undefined;
        for (0..48) |_| {
            next = step(p, fraction, delta);
            if (std.mem.eql(f64, &next, &p)) return failed;
            if (evaluate(x, next)) |e| if (e.likelihood >= at.likelihood) {
                there = e;
                break;
            };
            fraction *= 0.5;
        } else return failed;
        const gain = there.likelihood - at.likelihood;
        const previous = at.likelihood;
        p = next;
        at = there;
        var score: f64 = 0;
        for (0..4) |i| if (moving[i]) {
            score = @max(score, @abs(at.g[i]));
        };
        if (!definite and gain <= tolerance(1e-7, previous) and score <= small_gain_score) return outcome(if (on_theta or on_sigma) .bound else .converged, p, at.likelihood, iteration + 1, false);
    }
    return failed;
}

pub fn fit(x: []const f64, r: Request) Outcome {
    const failed: Outcome = .{ .status = .failed };
    const n: f64 = @floatFromInt(x.len);
    var mean: f64 = 0;
    for (x) |v| mean += v;
    mean /= n;
    const minimum = x[0];
    const maximum = x[x.len - 1];
    const range = maximum - minimum;
    var sigma: f64 = undefined;
    var floor: f64 = 0;
    if (r.sigma) |supplied| {
        sigma = supplied;
    } else if (r.width > range) {
        sigma = r.width;
        floor = range + @min(2 * theta_margin, 0.1 * (r.width - range));
    } else {
        sigma = range + 0.1;
        floor = range + 2 * theta_margin;
    }
    if (r.theta) |theta| {
        // Supplied threshold: the scale must also cover the largest offset
        // (the start of the scale iteration, univ_beta_fit.zig).
        const offset = maximum - theta;
        if (!(sigma > offset)) sigma = @max(range, offset) + 0.1;
        const bounds: Bounds = .{ .upper = theta, .lower = null, .floor = floor };
        const result = iterate(x, .{ theta, sigma, r.alpha, r.beta }, bounds, .{ false, true, r.estimate_alpha, r.estimate_beta });
        if (result.status == .converged and !result.newton and result.theta + result.sigma - maximum <= pole_margin * range) return failed;
        return result;
    }
    const pole = maximum - sigma;
    const location = mean - sigma * r.alpha / (r.alpha + r.beta);
    const above = !(minimum - location > 0);
    const inside = !above and location - pole > 0;
    const upper = minimum - (if (above) theta_margin else @min(theta_margin, 0.1 * (minimum - location)));
    var theta = if (inside) location else (pole + minimum) / 2;
    if (theta > upper) theta = upper;
    if (!(pole < theta)) return failed;
    const bounds: Bounds = .{ .upper = upper, .lower = if (r.sigma != null) pole else null, .floor = floor };
    const free: [4]bool = .{ true, r.sigma == null, r.estimate_alpha, r.estimate_beta };
    var result = iterate(x, .{ theta, sigma, r.alpha, r.beta }, bounds, free);
    if (above and theta != upper and (result.status == .failed or (result.status == .converged and !result.newton)))
        result = iterate(x, .{ upper, sigma, r.alpha, r.beta }, bounds, free);
    if (result.status == .converged and !result.newton and result.theta + result.sigma - maximum <= pole_margin * range) return failed;
    return result;
}

test "beta threshold iteration: supplied shapes, bound and pole" {
    // SAS 9.4 M9, HISTOGRAM / BETA(THETA=EST SIGMA=92.87571 ALPHA=1.5 BETA=1.5)
    // on an invented sample: theta = 4.796446092671546. The cases with
    // four-moment starts are in univ_endpoint_fit.zig.
    const x = [_]f64{ 5.32748, 6.446688, 16.50433, 24.36919, 56.33121, 61.55058, 97.28363 };
    const interior = fit(&x, .{ .sigma = 92.87571, .alpha = 1.5, .beta = 1.5, .estimate_alpha = false, .estimate_beta = false });
    try std.testing.expectEqual(Status.converged, interior.status);
    try std.testing.expectApproxEqRel(@as(f64, 4.796446092671546), interior.theta, 1e-9);
    // A scale too short to leave room below the upper threshold bound.
    try std.testing.expectEqual(Status.failed, fit(&x, .{ .sigma = 91.9565, .alpha = 1.5, .beta = 1.5, .estimate_alpha = false, .estimate_beta = false }).status);
}
