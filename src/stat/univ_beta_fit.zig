//! SAS 9.4 M9 likelihood iteration for a beta fit with a supplied threshold,
//! a supplied second shape and an estimated scale (first shape supplied or
//! estimated). The procedure documents only "maximum likelihood estimates"
//! (Base SAS 9.4 Procedures Guide: Statistical Procedures, p. 359), so every
//! rule below is the one that reproduces M9 ParameterEstimates to binary64
//! precision on several hundred independent fits:
//!   - Newton steps in the data units, on the observed information;
//!   - a ridge of ||H||/32 (packed upper triangle, supplied parameters have a
//!     unit diagonal), quadrupled until positive definite, whenever the
//!     information is indefinite or its condition number exceeds 1e6;
//!   - a step may cover at most half the distance to a parameter bound, but
//!     the scale moves onto its lower bound when that point is at least as
//!     likely as the half step;
//!   - convergence when the Newton decrement is at most 1e-8 max(1,|logL|);
//!     after a step from an indefinite point, when the gain is at most 1e-7.
const std = @import("std");
const f = @import("../functions.zig");

pub const Point = struct { sigma: f64, alpha: f64 };

pub const Start = struct {
    sigma: f64,
    alpha: f64,
    /// Lower bound of the scale. It can lie below the largest observation.
    floor: f64,
    estimate_alpha: bool,
};

pub const Status = enum { converged, bound, failed };
pub const Outcome = struct { status: Status, point: Point = .{ .sigma = 0, .alpha = 0 }, log_likelihood: f64 = 0, iterations: usize = 0 };

const alpha_floor = 0.001;
const max_iterations = 50;

const Evaluation = struct {
    gs: f64,
    ga: f64,
    hs: f64,
    ha: f64,
    hc: f64,
    likelihood: f64,
};

const Sample = struct {
    x: []const f64,
    theta: f64,
    beta: f64,
    mean_log: f64,

    fn init(x: []const f64, theta: f64, beta: f64) Sample {
        var log_sum: f64 = 0;
        for (x) |v| log_sum += @log(v - theta);
        return .{ .x = x, .theta = theta, .beta = beta, .mean_log = log_sum / @as(f64, @floatFromInt(x.len)) };
    }

    /// Scores and observed information (minus the Hessian) of the log likelihood.
    fn evaluate(self: Sample, p: Point) Evaluation {
        const n: f64 = @floatFromInt(self.x.len);
        const log_scale = @log(p.sigma);
        var odds: f64 = 0;
        var squares: f64 = 0;
        var log_tail: f64 = 0;
        for (self.x) |value| {
            const x = value - self.theta;
            const ratio = x / (p.sigma - x);
            odds += ratio;
            squares += (1 + ratio) * (1 + ratio);
            log_tail += std.math.log1p(-x / p.sigma);
        }
        const log_beta = f.lgammaOf(p.alpha) + f.lgammaOf(self.beta) - f.lgammaOf(p.alpha + self.beta);
        return .{
            .gs = ((self.beta - 1) * odds - n * p.alpha) / p.sigma,
            .ga = n * (f.digammaOf(p.alpha + self.beta) - f.digammaOf(p.alpha) + self.mean_log - log_scale),
            .hs = ((self.beta - 1) * squares - n * (p.alpha + self.beta - 1)) / (p.sigma * p.sigma),
            .ha = n * (f.trigammaOf(p.alpha) - f.trigammaOf(p.alpha + self.beta)),
            .hc = n / p.sigma,
            .likelihood = n * (-log_beta - log_scale + (p.alpha - 1) * (self.mean_log - log_scale)) + (self.beta - 1) * log_tail,
        };
    }

    fn likelihood(self: Sample, p: Point) f64 {
        const maximum = self.x[self.x.len - 1] - self.theta;
        if (!(p.sigma > maximum) or !(p.alpha > 0)) return -std.math.inf(f64);
        const value = self.evaluate(p).likelihood;
        return if (std.math.isNan(value)) -std.math.inf(f64) else value;
    }
};

/// Information restricted to the parameters that move in this iteration.
/// Every other parameter of the four-parameter family has a unit diagonal.
const Reduced = struct {
    scale: bool,
    shape: bool,
    hs: f64,
    ha: f64,
    hc: f64,

    fn positive(self: Reduced, ridge: f64) bool {
        if (self.scale and self.shape) {
            const a = self.hs + ridge;
            const b = self.ha + ridge;
            return a > 0 and b > 0 and a * b - self.hc * self.hc > 0;
        }
        return (if (self.scale) self.hs else self.ha) + ridge > 0;
    }

    fn regular(self: Reduced) bool {
        if (!self.positive(0)) return false;
        if (self.scale and self.shape) {
            const top = (self.hs + self.ha + std.math.hypot(self.hs - self.ha, 2 * self.hc)) / 2;
            return @max(1, top) <= 1e6 * @min(1, (self.hs * self.ha - self.hc * self.hc) / top);
        }
        const h = if (self.scale) self.hs else self.ha;
        return @max(1, h) <= 1e6 * @min(1, h);
    }

    fn firstRidge(self: Reduced) f64 {
        if (self.scale and self.shape) return @sqrt(self.hs * self.hs + self.ha * self.ha + self.hc * self.hc + 2) / 32;
        const h = if (self.scale) self.hs else self.ha;
        return @sqrt(h * h + 3) / 32;
    }

    fn solve(self: Reduced, ridge: f64, gs: f64, ga: f64) Point {
        if (self.scale and self.shape) {
            const a = self.hs + ridge;
            const b = self.ha + ridge;
            const det = a * b - self.hc * self.hc;
            return .{ .sigma = (b * gs - self.hc * ga) / det, .alpha = (a * ga - self.hc * gs) / det };
        }
        if (self.scale) return .{ .sigma = gs / (self.hs + ridge), .alpha = 0 };
        return .{ .sigma = 0, .alpha = ga / (self.ha + ridge) };
    }
};

fn tolerance(scale: f64, likelihood: f64) f64 {
    return scale * @max(1, @abs(likelihood));
}

pub fn fitScale(x: []const f64, theta: f64, beta: f64, start: Start) Outcome {
    const sample = Sample.init(x, theta, beta);
    const maximum = x[x.len - 1] - theta;
    var current: Point = .{ .sigma = start.sigma, .alpha = start.alpha };
    if (!(current.sigma > maximum) or !(current.alpha > 0) or !std.math.isFinite(current.sigma)) return .{ .status = .failed };
    var at = sample.evaluate(current);
    if (!std.math.isFinite(at.likelihood)) return .{ .status = .failed };
    var active = false;
    for (0..max_iterations) |iteration| {
        if (active and at.gs > 0) active = false;
        const done: Outcome = .{ .status = if (active) .bound else .converged, .point = current, .log_likelihood = at.likelihood, .iterations = iteration };
        const h: Reduced = .{ .scale = !active, .shape = start.estimate_alpha, .hs = at.hs, .ha = at.ha, .hc = at.hc };
        if (!h.scale and !h.shape) return done;
        const definite = h.positive(0);
        if (definite) {
            const newton = h.solve(0, at.gs, at.ga);
            const decrement = (if (h.scale) at.gs * newton.sigma else 0) + (if (h.shape) at.ga * newton.alpha else 0);
            if (decrement <= tolerance(1e-8, at.likelihood)) return done;
        }
        var ridge: f64 = 0;
        if (!h.regular()) {
            ridge = h.firstRidge();
            var growth: usize = 0;
            while (!h.positive(ridge)) : (growth += 1) {
                if (growth == 64) return .{ .status = .failed };
                ridge *= 4;
            }
        }
        const delta = h.solve(ridge, at.gs, at.ga);
        if (!std.math.isFinite(delta.sigma) or !std.math.isFinite(delta.alpha)) return .{ .status = .failed };
        var fraction: f64 = 1;
        if (h.shape and delta.alpha < 0) fraction = @min(fraction, 0.5 * (current.alpha - alpha_floor) / -delta.alpha);
        if (h.scale and delta.sigma < 0 and 0.5 * (current.sigma - start.floor) / -delta.sigma < fraction) {
            const whole = (current.sigma - start.floor) / -delta.sigma;
            fraction = 0.5 * whole;
            const edge: Point = .{ .sigma = start.floor, .alpha = current.alpha + whole * delta.alpha };
            const edge_likelihood = sample.likelihood(edge);
            const half: Point = .{ .sigma = current.sigma + fraction * delta.sigma, .alpha = current.alpha + fraction * delta.alpha };
            if (std.math.isFinite(edge_likelihood) and edge_likelihood >= at.likelihood and edge_likelihood >= sample.likelihood(half)) {
                const gain = edge_likelihood - at.likelihood;
                current = edge;
                at = sample.evaluate(current);
                active = true;
                if (!definite and gain <= tolerance(1e-7, edge_likelihood - gain))
                    return .{ .status = .bound, .point = current, .log_likelihood = at.likelihood, .iterations = iteration + 1 };
                continue;
            }
        }
        var next: Point = undefined;
        var next_likelihood: f64 = undefined;
        for (0..48) |_| {
            next = .{ .sigma = current.sigma + fraction * delta.sigma, .alpha = current.alpha + fraction * delta.alpha };
            if (next.sigma == current.sigma and next.alpha == current.alpha) return .{ .status = .failed };
            next_likelihood = sample.likelihood(next);
            if (next_likelihood >= at.likelihood) break;
            fraction *= 0.5;
        } else return .{ .status = .failed };
        const gain = next_likelihood - at.likelihood;
        const previous = at.likelihood;
        current = next;
        at = sample.evaluate(current);
        if (!definite and gain <= tolerance(1e-7, previous))
            return .{ .status = if (active) .bound else .converged, .point = current, .log_likelihood = at.likelihood, .iterations = iteration + 1 };
    }
    return .{ .status = .failed };
}

test "analytic ridge step matches a native beta fit with two supplied parameters" {
    // Independent M9 sample. With a slightly perturbed fixed second shape the
    // fitted table moves one step from its four-moment point.
    const x = [_]f64{ 2382491.7585883369, 3132717.8363576713, 4310010.6986129349, 4348565.6111373138, 4356538.8245248143, 4955022.7257061666, 5712152.2197101284, 5778974.9748990936, 6107213.4094476709, 6420941.8453887142, 7838634.4924343238, 10483582.1883725, 11088842.405083138 };
    const pilot: Point = .{ .sigma = 15360678.061462434, .alpha = 1.1412472380168814 };
    var sum: f64 = 0;
    for (x) |v| sum += @log(v);
    const sample: Sample = .{ .x = &x, .theta = 0, .beta = 1.2999490566300864, .mean_log = sum / @as(f64, x.len) };
    const at = sample.evaluate(pilot);
    const h: Reduced = .{ .scale = true, .shape = true, .hs = at.hs, .ha = at.ha, .hc = at.hc };
    try std.testing.expect(!h.regular());
    const d = h.solve(h.firstRidge(), at.gs, at.ga);
    try std.testing.expectApproxEqAbs(@as(f64, 1.1413344007780701), pilot.alpha + d.alpha, 2e-10);
    try std.testing.expectApproxEqAbs(@as(f64, 15360678.061460283), pilot.sigma + d.sigma, 5e-8);
}
