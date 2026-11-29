//! PROC FMM maximum likelihood for the homogeneous binomial model without
//! effects (`MODEL events/trials = / K=1|2`), SAS/STAT 15.4 ch.46: the
//! log likelihood of p.3019-3026 (binomial with the log binomial coefficient),
//! the mixing probabilities on the logit scale (p.3010), the "Fit Statistics"
//! (p.3020; AICC and BIC use the sum of frequencies) and the Wald tables of
//! the "Parameter Estimates" (inverse of the observed information).
//!
//! Starting values (undocumented "data-dependent algorithm", p.2997) were
//! settled on batched SAS 9.4 runs (2026-11-29, invented data plus the yeast
//! counts): they do not depend on SEED= (SYSRANEND equals SYSRANDOM) and are
//! the pooled logit b = logit(events/trials) shifted by fixed offsets,
//! component 1 at b + 0.38386586448174 and component 2 at
//! b + 0.47382110217574 (scaled by 0.001 when b is exactly zero), with the
//! first mixing logit at logit(0.6180339887). They matter only for which
//! optimum is reached; the iteration path itself (SAS's dual quasi-Newton line
//! search) is not reproduced, so callers never print an "Iteration History".
const std = @import("std");
const A = std.mem.Allocator;

/// `w` is the WEIGHT value: it multiplies each component log likelihood
/// (p.3008, l(mu; y, w) = w l(mu; y)) inside the mixture, and the Pearson
/// term (SAS 9.4 probes W2/W3, 2026-11-29).
pub const Obs = struct { y: f64, n: f64, f: f64, w: f64 = 1, lc: f64 };
pub const max_k = 2;
pub const P = max_k * 2 - 1;

/// ponytail: offsets fitted to SAS 9.4 starting values (see the module
/// comment); K >= 3 offsets are not established.
pub const start_offset = [max_k]f64{ 0.38386586448174, 0.47382110217574 };
pub const start_mix: f64 = 0.6180339887;

pub const Fit = struct {
    k: usize,
    x: [P]f64,
    cov: [P][P]f64,
    m2ll: f64,
    pearson: f64,
    nparm: usize,
};

pub const Failure = error{ OutOfMemory, NoConvergence, Singular, Boundary };

fn logistic(x: f64) f64 {
    return 1 / (1 + @exp(-x));
}
pub fn logit(p: f64) f64 {
    return @log(p / (1 - p));
}

/// log C(n, y) by lgamma.
pub fn logChoose(n: f64, y: f64) f64 {
    return lgamma(n + 1) - lgamma(y + 1) - lgamma(n - y + 1);
}
fn lgamma(x: f64) f64 {
    return std.math.lgamma(f64, x);
}

/// Component log densities log f(y | p_j) at logit b_j.
fn logDens(o: Obs, b: f64) f64 {
    // log p = -log(1+e^-b), log(1-p) = -log(1+e^b), stable for large |b|.
    const lp = -softplus(-b);
    const lq = -softplus(b);
    return o.lc + o.y * lp + (o.n - o.y) * lq;
}
fn softplus(x: f64) f64 {
    return if (x > 0) x + std.math.log1p(@exp(-x)) else std.math.log1p(@exp(x));
}

/// Negative log likelihood and its gradient (the SAS objective function).
pub fn objective(k: usize, data: []const Obs, x: []const f64, g: ?[]f64) f64 {
    if (g) |gg| @memset(gg, 0);
    var f: f64 = 0;
    for (data) |o| {
        if (k == 1) {
            f -= o.f * o.w * logDens(o, x[0]);
            if (g) |gg| gg[0] -= o.f * o.w * (o.y - o.n * logistic(x[0]));
            continue;
        }
        const w = logistic(x[2]);
        const l1 = @log(w) + o.w * logDens(o, x[0]);
        const l2 = @log(1 - w) + o.w * logDens(o, x[1]);
        const mx = @max(l1, l2);
        const lse = mx + @log(@exp(l1 - mx) + @exp(l2 - mx));
        f -= o.f * lse;
        if (g) |gg| {
            const r1 = @exp(l1 - lse);
            const r2 = 1 - r1;
            gg[0] -= o.f * o.w * r1 * (o.y - o.n * logistic(x[0]));
            gg[1] -= o.f * o.w * r2 * (o.y - o.n * logistic(x[1]));
            gg[2] -= o.f * (r1 - w);
        }
    }
    return f;
}

pub fn startValues(k: usize, events: f64, trials: f64) error{Boundary}![P]f64 {
    if (!(events > 0 and events < trials)) return error.Boundary;
    const b = logit(events / trials);
    const scale: f64 = if (b == 0) 0.001 else 1;
    var x: [P]f64 = @splat(0);
    for (0..k) |j| x[j] = b + start_offset[j] * scale;
    if (k == 2) x[2] = logit(start_mix);
    return x;
}

fn solve(comptime n: usize, m: usize, a_in: [n][n]f64, b_in: [n]f64) ?[n]f64 {
    var a = a_in;
    var b = b_in;
    for (0..m) |i| {
        var p = i;
        for (i + 1..m) |r| if (@abs(a[r][i]) > @abs(a[p][i])) {
            p = r;
        };
        if (a[p][i] == 0) return null;
        std.mem.swap([n]f64, &a[i], &a[p]);
        std.mem.swap(f64, &b[i], &b[p]);
        for (0..m) |r| if (r != i) {
            const c = a[r][i] / a[i][i];
            for (i..m) |cc| a[r][cc] -= c * a[i][cc];
            b[r] -= c * b[i];
        };
    }
    var out: [n]f64 = @splat(0);
    for (0..m) |i| out[i] = b[i] / a[i][i];
    return out;
}

/// Hessian of the objective by central differences of the analytic gradient.
fn hessian(k: usize, data: []const Obs, x: [P]f64) [P][P]f64 {
    const m: usize = if (k == 1) 1 else P;
    var h: [P][P]f64 = @splat(@splat(0));
    for (0..m) |i| {
        const step = 1e-5 * @max(1, @abs(x[i]));
        var xp = x;
        var xm = x;
        xp[i] += step;
        xm[i] -= step;
        var gp: [P]f64 = undefined;
        var gm: [P]f64 = undefined;
        _ = objective(k, data, xp[0..m], gp[0..m]);
        _ = objective(k, data, xm[0..m], gm[0..m]);
        for (0..m) |j| h[j][i] = (gp[j] - gm[j]) / (2 * step);
    }
    for (0..m) |i| for (0..i) |j| {
        const v = (h[i][j] + h[j][i]) / 2;
        h[i][j] = v;
        h[j][i] = v;
    };
    return h;
}

/// BFGS (initial Hessian max|g0|/5 times the identity, as SAS's first
/// direction shows) with a backtracking quadratic line search until the
/// GCONV=1E-8 relative gradient criterion, then Newton steps on the
/// finite-difference Hessian to the stationary point. ponytail: SAS stops at
/// GCONV; polishing moves the estimates by far less than their printed
/// precision (yeast: 6E-6 on the logit scale).
pub fn fit(k: usize, data: []const Obs, events: f64, trials: f64, sumfreq: f64) Failure!Fit {
    const m: usize = if (k == 1) 1 else P;
    var x = try startValues(k, events, trials);
    var g: [P]f64 = @splat(0);
    var f = objective(k, data, x[0..m], g[0..m]);
    var gmax: f64 = 0;
    for (0..m) |i| gmax = @max(gmax, @abs(g[i]));
    var hm: [P][P]f64 = @splat(@splat(0));
    for (0..m) |i| hm[i][i] = @max(gmax / 5, 1e-8);
    var iter: usize = 0;
    var converged = false;
    while (iter < 200) : (iter += 1) {
        const dneg = solve(P, m, hm, g) orelse return error.Singular;
        var gd: f64 = 0;
        for (0..m) |i| gd -= g[i] * dneg[i];
        // GCONV: g' H^-1 g / |f| (p.2965).
        if (-gd / @max(@abs(f), 1e-6) <= 1e-8) {
            converged = true;
            break;
        }
        if (gd >= 0) return error.NoConvergence;
        var alpha: f64 = 1;
        var dmax: f64 = 0;
        for (0..m) |i| dmax = @max(dmax, @abs(dneg[i]));
        if (alpha * dmax > 0.5 and iter == 0) alpha = 0.5 / dmax;
        var xn = x;
        var gn: [P]f64 = @splat(0);
        var fn_: f64 = 0;
        var tries: usize = 0;
        while (true) : (tries += 1) {
            for (0..m) |i| xn[i] = x[i] - alpha * dneg[i];
            fn_ = objective(k, data, xn[0..m], gn[0..m]);
            if (std.math.isFinite(fn_) and fn_ <= f + 1e-4 * alpha * gd) break;
            if (tries > 60) return error.NoConvergence;
            const q = -gd * alpha * alpha / (2 * (fn_ - f - gd * alpha));
            alpha = if (std.math.isFinite(q)) std.math.clamp(q, 0.1 * alpha, 0.5 * alpha) else 0.5 * alpha;
        }
        var s: [P]f64 = @splat(0);
        var yv: [P]f64 = @splat(0);
        var ys: f64 = 0;
        for (0..m) |i| {
            s[i] = xn[i] - x[i];
            yv[i] = gn[i] - g[i];
            ys += yv[i] * s[i];
        }
        if (ys > 1e-12) {
            var hs: [P]f64 = @splat(0);
            var shs: f64 = 0;
            for (0..m) |i| {
                for (0..m) |j| hs[i] += hm[i][j] * s[j];
                shs += s[i] * hs[i];
            }
            for (0..m) |i| for (0..m) |j| {
                hm[i][j] += yv[i] * yv[j] / ys - hs[i] * hs[j] / shs;
            };
        }
        x = xn;
        g = gn;
        f = fn_;
    }
    if (!converged) return error.NoConvergence;
    // Newton polish to the stationary point.
    var h = hessian(k, data, x);
    for (0..20) |_| {
        const step = solve(P, m, h, g) orelse return error.Singular;
        var big: f64 = 0;
        for (0..m) |i| {
            x[i] -= step[i];
            big = @max(big, @abs(step[i]));
        }
        f = objective(k, data, x[0..m], g[0..m]);
        h = hessian(k, data, x);
        if (big < 1e-12) break;
    }
    var cov: [P][P]f64 = @splat(@splat(0));
    for (0..m) |c| {
        var e: [P]f64 = @splat(0);
        e[c] = 1;
        const col = solve(P, m, h, e) orelse return error.Singular;
        for (0..m) |r| cov[r][c] = col[r];
    }
    for (0..m) |i| if (!(cov[i][i] > 0)) return error.Singular;
    // A mixing probability at the boundary changes the effective counts.
    if (k == 2) {
        const w = logistic(x[2]);
        if (w < 1e-6 or w > 1 - 1e-6) return error.Boundary;
    }
    _ = sumfreq;
    return .{ .k = k, .x = x, .cov = cov, .m2ll = 2 * f, .pearson = pearson(k, data, x), .nparm = m };
}

/// Pearson statistic: sum f (y - E y)^2 / Var y under the mixture.
pub fn pearson(k: usize, data: []const Obs, x: [P]f64) f64 {
    var total: f64 = 0;
    for (data) |o| {
        var mean: f64 = 0;
        var m2: f64 = 0;
        for (0..k) |j| {
            const p = logistic(x[j]);
            const w = if (k == 1) 1 else if (j == 0) logistic(x[2]) else 1 - logistic(x[2]);
            const mu = o.n * p;
            mean += w * mu;
            m2 += w * (o.n * p * (1 - p) + mu * mu);
        }
        const v = m2 - mean * mean;
        total += o.f * o.w * (o.y - mean) * (o.y - mean) / v;
    }
    return total;
}

pub fn inverseLink(x: f64) f64 {
    return logistic(x);
}

test "STAT-FMM-001 binomial mixture estimates match the SAS 9.4 yeast listing" {
    const ys = [_]f64{ 0, 1, 2, 3, 4, 5 };
    const fs = [_]f64{ 213, 128, 37, 18, 3, 1 };
    var data: [6]Obs = undefined;
    for (&data, ys, fs) |*o, y, f| o.* = .{ .y = y, .n = 5, .f = f, .lc = logChoose(5, y) };
    // Starting values as SAS's ITDETAILS iteration 0 prints them.
    const x0 = try startValues(2, 273, 2000);
    try std.testing.expectApproxEqAbs(-1.4608034184799, x0[0], 1e-11);
    try std.testing.expectApproxEqAbs(-1.3708481807859, x0[1], 1e-11);
    try std.testing.expectApproxEqAbs(0.48121182484825, x0[2], 1e-11);
    try std.testing.expectApproxEqAbs(482.37956781178, objective(2, &data, &x0, null), 1e-8);
    const r = try fit(2, &data, 273, 2000, 400);
    // SAS ODS output (best16.): estimates, standard errors, -2LL, Pearson.
    // SAS stops at GCONV with max gradient 2.6E-4, opensas at the stationary
    // point: the mixing logit differs by 2E-5 (printed 1.9913 in both).
    try std.testing.expectApproxEqAbs(-2.2315698134911, r.x[0], 2e-5);
    try std.testing.expectApproxEqAbs(-0.2973766274804, r.x[1], 2e-5);
    try std.testing.expectApproxEqAbs(1.99130191951064, r.x[2], 5e-5);
    // Standard errors at the two (slightly different) points agree to 1E-5.
    try std.testing.expectApproxEqAbs(0.15220343466205, @sqrt(r.cov[0][0]), 1e-5);
    try std.testing.expectApproxEqAbs(0.36546592723034, @sqrt(r.cov[1][1]), 1e-5);
    try std.testing.expectApproxEqAbs(0.57253947970196, @sqrt(r.cov[2][2]), 1e-5);
    try std.testing.expectApproxEqAbs(891.216908228291, r.m2ll, 1e-6);
    try std.testing.expectApproxEqAbs(396.681087285963, r.pearson, 1e-3);
    // K=1: SAS starts at the same component-1 value (478.6793054).
    const r1 = try fit(1, &data, 273, 2000, 400);
    try std.testing.expectApproxEqAbs(@log(273.0 / 1727.0), r1.x[0], 1e-9);
    try std.testing.expectApproxEqAbs(919.2778607916, r1.m2ll, 1e-6);
    try std.testing.expectApproxEqAbs(550.9, r1.pearson, 0.05);
}

test "STAT-FMM-001 held-out invented data reach the SAS 9.4 optimum" {
    // Data H of the 2026-11-29 probe (n=6, FREQ) and G (varying trials).
    const hy = [_]f64{ 0, 1, 2, 3, 4, 5, 6 };
    const hf = [_]f64{ 30, 40, 25, 10, 12, 15, 9 };
    var h: [7]Obs = undefined;
    for (&h, hy, hf) |*o, y, f| o.* = .{ .y = y, .n = 6, .f = f, .lc = logChoose(6, y) };
    const rh = try fit(2, &h, 297, 846, 141);
    try std.testing.expectApproxEqAbs(-1.4818587398677, rh.x[0], 2e-5);
    try std.testing.expectApproxEqAbs(1.28706709012587, rh.x[1], 2e-5);
    try std.testing.expectApproxEqAbs(0.95829475028783, rh.x[2], 2e-5);
    try std.testing.expectApproxEqAbs(0.12794736792, @sqrt(rh.cov[0][0]), 1e-6);
    try std.testing.expectApproxEqAbs(0.22034417277255, @sqrt(rh.cov[1][1]), 1e-6);
    try std.testing.expectApproxEqAbs(2 * 254.545042338535, rh.m2ll, 1e-6);
    const gy = [_]f64{ 0, 1, 3, 2, 5 };
    const gn = [_]f64{ 4, 6, 7, 2, 9 };
    var g: [5]Obs = undefined;
    for (&g, gy, gn) |*o, y, n| o.* = .{ .y = y, .n = n, .f = 1, .lc = logChoose(n, y) };
    const rg = try fit(2, &g, 11, 28, 5);
    try std.testing.expectApproxEqAbs(-2.1233, rg.x[0], 1e-4);
    try std.testing.expectApproxEqAbs(-0.04731, rg.x[1], 1e-5);
    try std.testing.expectApproxEqAbs(-0.9102, rg.x[2], 1e-4);
    try std.testing.expectApproxEqAbs(16.5642, rg.m2ll, 1e-4);
    try std.testing.expectApproxEqAbs(6.0193, rg.pearson, 1e-4);
}
