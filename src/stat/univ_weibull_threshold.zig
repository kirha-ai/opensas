//! WEIBULL(THETA=EST): threshold estimate on the profile likelihood.
//!
//! The manual documents only "maximum likelihood estimate" (Base SAS 9.4
//! Procedures Guide: Statistical Procedures, p. 372). SAS 9.4 M9 iterates in
//! (theta, log sigma, 1/c) with a ridge and a line search, from
//! theta = minimum - |minimum|/2, keeps theta <= minimum - 0.001, and after 50
//! iterations prints whatever point it has reached. Its starting scale and
//! shape and its ridge schedule are not identified, so its path is not
//! reproduced here. This module returns the point that iteration converges
//! to when it converges, by the properties confirmed on several hundred M9
//! fits:
//!   - the search starts at theta = minimum - |minimum|/2 and climbs the
//!     profile likelihood (scale and shape at their conditional estimates);
//!   - the first stationary point uphill is the estimate;
//!   - when the likelihood still rises at theta = minimum - 0.001 the
//!     estimate is that bound with the conditional scale and shape;
//!   - when the likelihood rises without limit away from the data (the shape
//!     grows indefinitely) there is no estimate.
//! Every returned interior point satisfies the three likelihood equations.
//! ponytail: M9 prints unconverged iterates where this returns the
//! stationary point or nothing; replace with the M9 iteration when its start
//! is identified.
//! Measured against M9 on 239 invented samples with nothing supplied
//! (relative difference of theta/range, sigma, c): where M9 is stationary or
//! on the bound (176), below 1e-6 in 149, below 1e-3 in 21, different in 6
//! (the other of two local maxima, or a loose stop on a flat likelihood);
//! where M9 prints an unconverged iterate (63, typically data far from zero
//! relative to their range), a fit of higher likelihood in 48 and no curve in
//! 15. With C= supplied 95 of 100 identical; with SIGMA= supplied 73 of 100,
//! 19 different (two local maxima).
//!
//! Accepted differences (user ruling: a completely wrong result must be
//! fixed, a small deviation may stay with a warning; policy: docs/decisions.md
//! D-034). Where M9 prints an unconverged iterate this module gives a better
//! fit or no curve, and the choice between two local maxima can differ. These
//! are not open defects: do not reopen them without a new user decision;
//! replaying the M9 path is not pursued. Every request logs "WARNING:
//! WEIBULL(THETA=EST): the estimates may differ from SAS 9.4." (`fitThreshold`
//! in univ_distribution_fit.zig); no curve is a WARNING and a NOTE, rc 0.
//! Do NOT pick between two maxima by tuning to samples, and do NOT print an
//! unconverged point or the last point of a search.
//! Check: tests/corpus/stat_univ_fit_weibull_threshold_profile.sas.
const std = @import("std");

pub const Status = enum { interior, bound, no_maximum, failed };
pub const Outcome = struct { status: Status, theta: f64 = 0, sigma: f64 = 0, c: f64 = 0 };
pub const Fixed = struct { sigma: ?f64 = null, c: ?f64 = null };

const theta_margin = 0.001;
/// Largest distance below the minimum, in sample ranges, searched for a
/// stationary point. Far beyond the largest M9 interior fit observed (under
/// two ranges); at this distance the fitted shape is already in the thousands.
const distance_cap = 1e4;
const scan_ratio = 1.05;

const Conditional = struct { sigma: f64, c: f64, score: f64 };

/// Scale and shape maximizing the likelihood at a threshold, and the
/// threshold score there (the slope of the profile likelihood).
fn conditional(x: []const f64, theta: f64, fixed: Fixed) ?Conditional {
    const n: f64 = @floatFromInt(x.len);
    const reference = fixed.sigma orelse (x[x.len - 1] - theta);
    if (!(x[0] > theta) or !(reference > 0)) return null;
    var c: f64 = 1;
    if (fixed.c) |supplied| {
        c = supplied;
    } else {
        var mean_log: f64 = 0;
        for (x) |v| mean_log += @log((v - theta) / reference) / n;
        var lower: f64 = 0;
        var upper = std.math.inf(f64);
        var iteration: usize = 0;
        while (true) : (iteration += 1) {
            if (iteration == 500 or c > 1e8) return null;
            var s0: f64 = 0;
            var s1: f64 = 0;
            var s2: f64 = 0;
            for (x) |v| {
                const l = @log((v - theta) / reference);
                const w = @exp(c * l);
                s0 += w;
                s1 += w * l;
                s2 += w * l * l;
            }
            // The likelihood equation for c is strictly decreasing, so its
            // sign brackets the root when a Newton step leaves the bracket.
            var value: f64 = -1;
            var slope: f64 = 0;
            if (std.math.isFinite(s2)) {
                if (fixed.sigma != null) {
                    value = 1 / c + mean_log - s1 / n;
                    slope = -1 / (c * c) - s2 / n;
                } else {
                    value = 1 / c + mean_log - s1 / s0;
                    slope = -1 / (c * c) - s2 / s0 + (s1 / s0) * (s1 / s0);
                }
            }
            if (value > 0) lower = c else upper = c;
            var next = if (slope < 0) c - value / slope else -1;
            if (!(next > lower and next < upper)) next = if (std.math.isFinite(upper)) (lower + upper) / 2 else 2 * c;
            const done = @abs(next - c) <= 1e-13 * c;
            c = next;
            if (done) break;
        }
    }
    var s0: f64 = 0;
    for (x) |v| s0 += @exp(c * @log((v - theta) / reference));
    if (!std.math.isFinite(s0) or !(s0 > 0)) return null;
    const sigma = fixed.sigma orelse reference * std.math.pow(f64, s0 / n, 1 / c);
    const weight = if (fixed.sigma != null) 1 else n / s0;
    var score: f64 = 0;
    for (x) |v| {
        const y = v - theta;
        score += (c * weight * @exp(c * @log(y / reference)) - (c - 1)) / y;
    }
    if (!std.math.isFinite(score) or !std.math.isFinite(sigma) or !(sigma > 0)) return null;
    return .{ .sigma = sigma, .c = c, .score = score };
}

pub fn fit(x: []const f64, fixed: Fixed) Outcome {
    const failed: Outcome = .{ .status = .failed };
    const minimum = x[0];
    const range = x[x.len - 1] - minimum;
    const start = @max(@abs(minimum) / 2, theta_margin);
    const first = conditional(x, minimum - start, fixed) orelse return failed;
    // Distances below the minimum bracketing the stationary point: the
    // profile likelihood rises toward the data at `far` and away at `near`.
    var near: f64 = undefined;
    var far: f64 = undefined;
    if (first.score > 0) {
        var distance = start;
        while (true) {
            if (distance <= theta_margin) {
                const edge = conditional(x, minimum - theta_margin, fixed) orelse return failed;
                return .{ .status = .bound, .theta = minimum - theta_margin, .sigma = edge.sigma, .c = edge.c };
            }
            const previous = distance;
            distance = @max(distance / scan_ratio, theta_margin);
            const at = conditional(x, minimum - distance, fixed) orelse return failed;
            if (at.score <= 0) {
                near = distance;
                far = previous;
                break;
            }
        }
    } else {
        var distance = start;
        while (true) {
            const previous = distance;
            distance *= scan_ratio;
            if (distance > distance_cap * range) return .{ .status = .no_maximum };
            const at = conditional(x, minimum - distance, fixed) orelse return failed;
            if (at.score >= 0) {
                near = previous;
                far = distance;
                break;
            }
        }
    }
    for (0..200) |_| {
        const middle = near / 2 + far / 2;
        if (middle == near or middle == far) break;
        const at = conditional(x, minimum - middle, fixed) orelse return failed;
        if (at.score > 0) far = middle else near = middle;
    }
    const theta = minimum - (near / 2 + far / 2);
    const at = conditional(x, theta, fixed) orelse return failed;
    return .{ .status = .interior, .theta = theta, .sigma = at.sigma, .c = at.c };
}

test "Weibull threshold fits match SAS M9 where its iteration converges" {
    // Invented samples. SAS 9.4 M9 ParameterEstimates (binary64) for
    // HISTOGRAM / WEIBULL(THETA=EST).
    const interior = [_]f64{ 0.505607, 0.531709, 0.53733, 0.56044, 0.564625, 0.570839, 0.570969, 0.571899, 0.573781, 0.57685, 0.578251, 0.583829, 0.58896, 0.594938, 0.599449, 0.613631, 0.622053, 0.640695, 0.671904, 0.707914 };
    const a = fit(&interior, .{});
    try std.testing.expectEqual(Status.interior, a.status);
    try std.testing.expectApproxEqRel(@as(f64, 0.49333002980202023), a.theta, 1e-7);
    try std.testing.expectApproxEqRel(@as(f64, 0.10700037059292532), a.sigma, 1e-6);
    try std.testing.expectApproxEqRel(@as(f64, 2.1745352894641385), a.c, 1e-6);
    // The likelihood still rises at minimum - 0.001: M9 reports that bound.
    const edge = [_]f64{ -0.268876, -0.266069, -0.264348, -0.25427, -0.238201, -0.216156, -0.210719, -0.210316, -0.199502, -0.192605, -0.181476, -0.155621 };
    const b = fit(&edge, .{});
    try std.testing.expectEqual(Status.bound, b.status);
    try std.testing.expectEqual(@as(f64, -0.269876), b.theta);
    try std.testing.expectApproxEqRel(@as(f64, 0.04918329424402349), b.sigma, 1e-7);
    try std.testing.expectApproxEqRel(@as(f64, 1.053523461160469), b.c, 1e-7);
    // The profile likelihood rises all the way out: no estimate. M9 prints
    // its 50th iterate here (theta = -0.00868, c = 32.2, still moving); the
    // former likelihood scan printed theta = -3.58 and c = 17838.
    const open = [_]f64{ -0.00276946, -0.00244497, -0.00231999, -0.00225443, -0.00214774, -0.00206982, -0.00200327, -0.00190428 };
    try std.testing.expectEqual(Status.no_maximum, fit(&open, .{}).status);
}
