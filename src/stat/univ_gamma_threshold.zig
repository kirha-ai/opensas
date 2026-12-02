//! SAS 9.4 M9 iteration for GAMMA(THETA=EST) with estimated scale and shape.
//! The manual documents only maximum likelihood estimation (Base SAS 9.4
//! Procedures Guide: Statistical Procedures, p. 361), so the rules below are
//! those confirmed against M9 iterates exposed with ALPHAINITIAL= (known
//! start) and ALPHADELTA= (stops at successive iterates):
//!   - Newton steps on the profile likelihood in (theta, alpha), with
//!     sigma = mean(x - theta) / alpha, starting at theta = minimum - 0.1;
//!   - after at least one step, stop when the Newton decrement is at most
//!     ALPHADELTA |logL|; without ALPHADELTA= the tolerance is 1e-8;
//!   - theta is bounded by minimum - 1e-6; on that bound alpha takes
//!     one-parameter Newton steps;
//!   - failing to converge within MAXITER= (50 without the option) is the
//!     warning "Estimate of ALPHA may not be valid." and no curve.
//! Steps from points where the information is indefinite, and steps limited
//! by a bound, follow the rules verified for the beta scale iteration
//! (univ_beta_fit.zig); for gamma they are not confirmed step by step.
//!
//! Default start. Without ALPHAINITIAL= M9 starts from a shape 0.2 to
//! 0.9% above the conditional estimate, a function of the log-mean gap that
//! is not identified (not Thom, Greenwood-Durand or the exact estimate); the
//! caller passes Thom's value. The tolerance above is loose, so the start
//! shows in the results. Measured on 190 invented samples: of 143 M9 fits the
//! relative difference (largest of theta/range, sigma, alpha) is below 1e-6
//! in 24, below 1e-5 in 48 more, below 1e-4 in 41, below 1e-3 in 19, larger
//! in 8, and 3 get the warning instead; of 47 samples where M9 warns, 28 warn
//! here and 19 print a fit. ALPHADELTA= sweeps expose M9's successive iterates
//! and are the probe for identifying its start.
//!
//! Accepted difference (user decision; policy: docs/decisions.md D-034).
//! Every GAMMA(THETA=EST) request, whatever else is supplied, logs "WARNING:
//! GAMMA(THETA=EST): the estimates may differ from SAS 9.4." (`fitThreshold`
//! in univ_distribution_fit.zig); listing, values and rc are unchanged. Do NOT
//! tune the start or a tolerance to one sample. Keep the warning until the M9
//! default start and the unconfirmed step rules are identified, then replace
//! the `ponytail:` line in univ_distribution_fit.zig.
//! Check: tests/corpus/stat_univ_fit_gamma_threshold_iteration.sas.
const std = @import("std");
const f = @import("../functions.zig");

pub const Status = enum { converged, bound, failed };
pub const Outcome = struct { status: Status, theta: f64 = 0, sigma: f64 = 0, alpha: f64 = 0, iterations: usize = 0 };
pub const Controls = struct { tolerance: f64 = 1e-8, maxiter: usize = 50 };

const alpha_floor = 1e-6;
const theta_margin = 1e-6;

const Evaluation = struct { gt: f64, ga: f64, htt: f64, haa: f64, hta: f64, likelihood: f64, mean: f64 };

/// Scores and observed information of the profile log likelihood.
fn evaluate(x: []const f64, theta: f64, alpha: f64) ?Evaluation {
    if (!(theta < x[0]) or !(alpha > 0)) return null;
    const n: f64 = @floatFromInt(x.len);
    var mean: f64 = 0;
    var logs: f64 = 0;
    var reciprocal: f64 = 0;
    var squares: f64 = 0;
    for (x) |v| {
        const y = v - theta;
        mean += y / n;
        logs += @log(y);
        reciprocal += 1 / y;
        squares += 1 / (y * y);
    }
    const result: Evaluation = .{
        .gt = -(alpha - 1) * reciprocal + n * alpha / mean,
        .ga = logs - n * @log(mean / alpha) - n * digamma(alpha),
        .htt = (alpha - 1) * squares - n * alpha / (mean * mean),
        .haa = n * trigamma(alpha) - n / alpha,
        .hta = reciprocal - n / mean,
        .likelihood = (alpha - 1) * logs - n * alpha - n * alpha * @log(mean / alpha) - n * f.lgammaOf(alpha),
        .mean = mean,
    };
    return if (std.math.isFinite(result.likelihood) and std.math.isFinite(result.gt) and std.math.isFinite(result.ga)) result else null;
}

/// Digamma and trigamma to binary64 accuracy. The shared helpers in
/// functions.zig stop near 1e-10, which the loosely converged iteration
/// amplifies to the ninth digit of the SAS iterates.
fn digamma(value: f64) f64 {
    var x = value;
    var result: f64 = 0;
    while (x < 15) : (x += 1) result -= 1 / x;
    const q = 1 / (x * x);
    return result + @log(x) - 0.5 / x - q * (1.0 / 12.0 - q * (1.0 / 120.0 - q * (1.0 / 252.0 - q * (1.0 / 240.0 - q * (1.0 / 132.0)))));
}

fn trigamma(value: f64) f64 {
    var x = value;
    var result: f64 = 0;
    while (x < 15) : (x += 1) result += 1 / (x * x);
    const q = 1 / (x * x);
    return result + 1 / x + q / 2 + q / x * (1.0 / 6.0 - q * (1.0 / 30.0 - q * (1.0 / 42.0 - q * (1.0 / 30.0 - q * (5.0 / 66.0)))));
}

const Step = struct { theta: f64, alpha: f64 };

fn positive(e: Evaluation, ridge: f64) bool {
    const a = e.htt + ridge;
    const b = e.haa + ridge;
    return a > 0 and b > 0 and a * b - e.hta * e.hta > 0;
}

fn solve(e: Evaluation, ridge: f64) Step {
    const a = e.htt + ridge;
    const b = e.haa + ridge;
    const det = a * b - e.hta * e.hta;
    return .{ .theta = (b * e.gt - e.hta * e.ga) / det, .alpha = (a * e.ga - e.hta * e.gt) / det };
}

pub fn fit(x: []const f64, alpha_start: f64, controls: Controls) Outcome {
    const failed: Outcome = .{ .status = .failed };
    const upper = x[0] - theta_margin;
    var theta = x[0] - 0.1;
    var alpha = alpha_start;
    var at = evaluate(x, theta, alpha) orelse return failed;
    var active = false;
    for (0..controls.maxiter) |iteration| {
        if (active and at.gt < 0) active = false;
        const limit = controls.tolerance * @abs(at.likelihood);
        const done: Outcome = .{ .status = if (active) .bound else .converged, .theta = theta, .sigma = at.mean / alpha, .alpha = alpha, .iterations = iteration };
        var delta: Step = undefined;
        var definite: bool = undefined;
        if (active) {
            definite = at.haa > 0;
            if (definite and iteration > 0 and at.ga * at.ga / at.haa <= limit) return done;
            var ridge: f64 = 0;
            if (!(definite and @max(1, at.haa) <= 1e6 * @min(1, at.haa))) {
                ridge = @sqrt(at.haa * at.haa + 1) / 32;
                while (at.haa + ridge <= 0) ridge *= 4;
            }
            delta = .{ .theta = 0, .alpha = at.ga / (at.haa + ridge) };
        } else {
            definite = positive(at, 0);
            var regular = false;
            if (definite) {
                delta = solve(at, 0);
                if (iteration > 0 and at.gt * delta.theta + at.ga * delta.alpha <= limit) return done;
                const top = (at.htt + at.haa + std.math.hypot(at.htt - at.haa, 2 * at.hta)) / 2;
                regular = @max(1, top) <= 1e6 * @min(1, (at.htt * at.haa - at.hta * at.hta) / top);
            }
            if (!regular) {
                var ridge = @sqrt(at.htt * at.htt + at.haa * at.haa + at.hta * at.hta) / 32;
                var growth: usize = 0;
                while (!positive(at, ridge)) : (growth += 1) {
                    if (growth == 64 or !(ridge > 0)) return failed;
                    ridge *= 4;
                }
                delta = solve(at, ridge);
            }
        }
        if (!std.math.isFinite(delta.theta) or !std.math.isFinite(delta.alpha)) return failed;
        var fraction: f64 = 1;
        if (delta.alpha < 0) fraction = @min(fraction, 0.5 * (alpha - alpha_floor) / -delta.alpha);
        if (delta.theta > 0 and 0.5 * (upper - theta) / delta.theta < fraction) {
            const whole = (upper - theta) / delta.theta;
            fraction = 0.5 * whole;
            const edge = evaluate(x, upper, alpha + whole * delta.alpha);
            const half = evaluate(x, theta + fraction * delta.theta, alpha + fraction * delta.alpha);
            if (edge) |e| if (e.likelihood >= at.likelihood and (half == null or e.likelihood >= half.?.likelihood)) {
                const gain = e.likelihood - at.likelihood;
                const previous = at.likelihood;
                theta = upper;
                alpha += whole * delta.alpha;
                at = e;
                active = true;
                if (!definite and gain <= 1e-7 * @max(1, @abs(previous)))
                    return .{ .status = .bound, .theta = theta, .sigma = at.mean / alpha, .alpha = alpha, .iterations = iteration + 1 };
                continue;
            };
        }
        var next: Evaluation = undefined;
        var next_theta: f64 = undefined;
        var next_alpha: f64 = undefined;
        for (0..48) |_| {
            next_theta = theta + fraction * delta.theta;
            next_alpha = alpha + fraction * delta.alpha;
            if (next_theta == theta and next_alpha == alpha) return failed;
            if (next_theta <= upper) if (evaluate(x, next_theta, next_alpha)) |e| if (e.likelihood >= at.likelihood) {
                next = e;
                break;
            };
            fraction *= 0.5;
        } else return failed;
        const gain = next.likelihood - at.likelihood;
        const previous = at.likelihood;
        theta = next_theta;
        alpha = next_alpha;
        at = next;
        if (!definite and gain <= 1e-7 * @max(1, @abs(previous)))
            return .{ .status = if (active) .bound else .converged, .theta = theta, .sigma = at.mean / alpha, .alpha = alpha, .iterations = iteration + 1 };
    }
    return failed;
}

test "gamma threshold iteration reproduces SAS M9 iterates from a supplied starting shape" {
    // Invented sample. SAS 9.4 M9 ParameterEstimates (binary64) for
    // HISTOGRAM / GAMMA(THETA=EST ALPHAINITIAL=a MAXITER=100 ALPHADELTA=d):
    // each ALPHADELTA= stops the iteration at a later point.
    const x = [_]f64{ 100.015, 100.569, 100.66, 100.721, 101.009, 101.05, 101.794, 101.835, 102.153, 102.322, 102.863, 103.077, 103.194, 103.59, 103.889, 103.89, 104.16, 104.773, 105.077, 105.154, 105.323, 105.515, 105.715, 106.282, 106.326, 106.497, 106.739, 106.812, 107.769, 109.58 };
    const start = 1.7852870310880051;
    const Point = struct { alphadelta: f64, distance: f64, alpha: f64, sigma: f64 };
    const points = [_]Point{
        .{ .alphadelta = 100.0, .distance = 0.19033101782417816, .alpha = 2.0293334482664678, .sigma = 2.030435669083363 },
        .{ .alphadelta = 0.00316, .distance = 0.3353788219234275, .alpha = 2.3161875997944246, .sigma = 1.841594706016909 },
        .{ .alphadelta = 0.00178, .distance = 0.8949641707403373, .alpha = 3.312303160947662, .sigma = 1.4567097081053006 },
        .{ .alphadelta = 0.001, .distance = 1.3363645529650086, .alpha = 4.11857489130483, .sigma = 1.2787104015235 },
        .{ .alphadelta = 0.000316, .distance = 1.7992801388769664, .alpha = 5.0269726544125115, .sigma = 1.1397277313310827 },
        .{ .alphadelta = 0.0001, .distance = 2.134675028531035, .alpha = 5.7516725815720084, .sigma = 1.0544367647007904 },
        .{ .alphadelta = 1.78e-05, .distance = 2.311916601291969, .alpha = 6.1635909948899865, .sigma = 1.0127240121005756 },
        .{ .alphadelta = 1.78e-06, .distance = 2.3688546584779857, .alpha = 6.299969780425738, .sigma = 0.9998388687591946 },
        .{ .alphadelta = 1e-08, .distance = 2.37443629008591, .alpha = 6.313507704448397, .sigma = 0.9985790126847918 },
    };
    for (points) |point| {
        const result = fit(&x, start, .{ .tolerance = point.alphadelta, .maxiter = 100 });
        try std.testing.expectEqual(Status.converged, result.status);
        try std.testing.expectApproxEqRel(point.distance, x[0] - result.theta, 1e-9);
        try std.testing.expectApproxEqRel(point.alpha, result.alpha, 1e-9);
        try std.testing.expectApproxEqRel(point.sigma, result.sigma, 1e-9);
    }
}
