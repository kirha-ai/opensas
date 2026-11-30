//! PROC CAUSALMED effect formulas for a binary outcome and a binary mediator,
//! both with logit links (SAS/STAT 15.4 ch.38 pp.2386-2387: Valeri and
//! VanderWeele 2013, VanderWeele 2014; odds ratio and excess relative risk
//! scales), with delta-method standard errors (p.2387).
//!
//! Parameters q = (theta_a, theta_m, theta_am, eta0, beta_a): the outcome
//! model's treatment, mediator and treatment*mediator coefficients, the
//! mediator model's linear predictor at the control level and the covariate
//! means (beta0 + beta_c'c0), and its treatment coefficient. The outcome
//! intercept and covariate terms cancel in every ratio. Treatment level t1 is
//! coded 1, control t0 is 0; the mediator event level is 1.
const std = @import("std");

pub const n_params = 5;

/// Summary of Effects rows (p.2410 Figure 38.4 order).
pub const summary_labels = [_][]const u8{
    "Odds Ratio Total Effect",
    "Odds Ratio Controlled Direct Effect (CDE)",
    "Odds Ratio Natural Direct Effect (NDE)",
    "Odds Ratio Natural Indirect Effect (NIE)",
    "Total Excess Relative Risk",
    "Excess Relative Risk Due to CDE",
    "Excess Relative Risk Due to NDE",
    "Excess Relative Risk Due to NIE",
    "Percentage Mediated",
    "Percentage Due to Interaction",
    "Percentage Eliminated",
};
/// The odds ratio rows test against 1, all others against 0 (SAS 9.4
/// reference: Z = (1.7071 - 1) / 0.2215 = 3.19).
pub fn nullValue(k: usize) f64 {
    return if (k < 4) 1 else 0;
}

/// Excess relative risk components, indices into `Values.comp`.
pub const Comp = enum(u8) { nde, nie, cde, pe, tde, pie, imd, pai, irf, te };
pub const n_comp = 10;

pub const Values = struct {
    summary: [11]f64,
    comp: [n_comp]f64,
    /// 100 * comp / TE (the TE entry is unused).
    pct: [n_comp]f64,

    pub const len = 11 + 2 * n_comp;
    pub fn flat(v: *const Values) [len]f64 {
        var out: [len]f64 = undefined;
        @memcpy(out[0..11], &v.summary);
        @memcpy(out[11..][0..n_comp], &v.comp);
        @memcpy(out[11 + n_comp ..][0..n_comp], &v.pct);
        return out;
    }
};

fn expit(x: f64) f64 {
    return if (x >= 0) 1 / (1 + @exp(-x)) else @exp(x) / (1 + @exp(x));
}

/// Effect scale of the outcome model (p.2386): a ratio scale for the
/// binary-logit (odds ratio) and Poisson-log (mean ratio) outcomes, the
/// difference scale for the normal-identity outcome (VanderWeele 2014; the
/// summary then has seven rows: TE, CDE, NDE, NIE and the three percentages).
pub const Scale = enum { ratio, difference };

/// Summary of Effects rows on the difference scale (SAS 9.4 probe
/// 2026-11-29, continuous outcome).
pub const difference_labels = [_][]const u8{
    "Total Effect",
    "Controlled Direct Effect (CDE)",
    "Natural Direct Effect (NDE)",
    "Natural Indirect Effect (NIE)",
    "Percentage Mediated",
    "Percentage Due to Interaction",
    "Percentage Eliminated",
};

/// Treatment levels and mediator type (p.2389). A binary CLASS treatment is
/// coded t1 = 1, t0 = 0; a continuous treatment uses t1 = mean + 0.5 and
/// t0 = mean - 0.5. A continuous mediator follows the normal-identity
/// mediator model M = eta0 + beta_a a + e, Var(e) = s2 (MEDIATOR, p.2388).
pub const Design = struct {
    t1: f64 = 1,
    t0: f64 = 0,
    mcont: bool = false,
    /// Residual variance of a continuous mediator and its variance (only the
    /// rare-outcome ratio scale uses it: Valeri and VanderWeele 2013).
    s2: f64 = 0,
    var_s2: f64 = 0,
};

/// `mstar` is the controlled mediator level of the CDE (0 or 1 for a binary
/// mediator, a value of M for a continuous one).
pub fn compute(q: [n_params]f64, mstar: f64) Values {
    return computeScaled(q, mstar, .ratio);
}

pub fn computeScaled(q: [n_params]f64, mstar: f64, scale: Scale) Values {
    return computeDesign(q, .{}, mstar, scale);
}

/// R(a, a'): the outcome mean (difference scale) or the relative outcome
/// odds / mean (ratio scale; intercept and covariates cancel) at treatment a
/// with the mediator distributed as under treatment a'. On the ratio scale a
/// normal mediator gives E exp(k M) = exp(k mu + k^2 s2 / 2) (rare outcome).
fn rFun(q: [n_params]f64, d: Design, scale: Scale, a: f64, ap: f64) f64 {
    const ta = q[0];
    const k = q[1] + q[2] * a;
    const lin = q[3] + q[4] * ap;
    if (d.mcont) return switch (scale) {
        .difference => ta * a + k * lin,
        .ratio => @exp(ta * a + k * lin + 0.5 * k * k * d.s2),
    };
    const p = expit(lin);
    return switch (scale) {
        .difference => ta * a + k * p,
        .ratio => @exp(ta * a) * ((1 - p) + @exp(k) * p),
    };
}

pub fn computeDesign(q: [n_params]f64, d: Design, mstar: f64, scale: Scale) Values {
    const ta = q[0];
    const tm = q[1];
    const tam = q[2];
    const at = [2]f64{ d.t0, d.t1 };
    var r: [2][2]f64 = undefined;
    for (0..2) |ai| for (0..2) |aj| {
        r[ai][aj] = rFun(q, d, scale, at[ai], at[aj]);
    };
    var v: Values = undefined;
    const dt = d.t1 - d.t0;
    if (scale == .difference) {
        const te = r[1][1] - r[0][0];
        const nde = r[1][0] - r[0][0];
        const nie = r[1][1] - r[1][0];
        const cde = (ta + tam * mstar) * dt;
        const pie = r[0][1] - r[0][0];
        const imd = nie - pie;
        const irf = nde - cde;
        const pai = irf + imd;
        const pe = te - cde;
        const tde = te - pie;
        v.summary = .{ te, cde, nde, nie, 100 * nie / te, 100 * pai / te, 100 * pe / te, 0, 0, 0, 0 };
        v.comp = .{ nde, nie, cde, pe, tde, pie, imd, pai, irf, te };
        for (v.comp, 0..) |c, k| v.pct[k] = 100 * c / te;
        return v;
    }
    const E = struct {
        fn f(qa: f64, qm: f64, qam: f64, a: f64, m: f64) f64 {
            return @exp(qa * a + qm * m + qam * a * m);
        }
    };
    const or_te = r[1][1] / r[0][0];
    const or_nde = r[1][0] / r[0][0];
    const or_nie = r[1][1] / r[1][0];
    const or_cde = @exp((ta + tam * mstar) * dt);
    const te = or_te - 1;
    const cde = (E.f(ta, tm, tam, d.t1, mstar) - E.f(ta, tm, tam, d.t0, mstar)) / r[0][0];
    const nde = or_nde - 1;
    const nie = or_te - or_nde;
    const pie = r[0][1] / r[0][0] - 1;
    const imd = nie - pie;
    const irf = nde - cde;
    const pai = irf + imd;
    const pe = te - cde;
    const tde = te - pie;
    v.summary = .{ or_te, or_cde, or_nde, or_nie, te, cde, nde, nie, 100 * nie / te, 100 * pai / te, 100 * pe / te };
    v.comp = .{ nde, nie, cde, pe, tde, pie, imd, pai, irf, te };
    for (v.comp, 0..) |c, k| v.pct[k] = 100 * c / te;
    return v;
}

/// Delta-method standard errors with a central-difference gradient (the
/// formulas are smooth; the step keeps the relative error near 1e-10, far
/// below the displayed precision). `cov` is the 5x5 covariance of q.
pub fn standardErrors(q: [n_params]f64, mstar: f64, cov: [n_params * n_params]f64) [Values.len]f64 {
    return standardErrorsScaled(q, mstar, cov, .ratio);
}

pub fn standardErrorsScaled(q: [n_params]f64, mstar: f64, cov: [n_params * n_params]f64, scale: Scale) [Values.len]f64 {
    return standardErrorsDesign(q, .{}, mstar, cov, scale);
}

/// The residual variance s2 of a continuous mediator enters as an extra
/// parameter independent of q (normal ML: block-diagonal information).
pub fn standardErrorsDesign(q: [n_params]f64, d: Design, mstar: f64, cov: [n_params * n_params]f64, scale: Scale) [Values.len]f64 {
    var grad: [n_params][Values.len]f64 = undefined;
    for (0..n_params) |j| {
        const h = 1e-5 * @max(1, @abs(q[j]));
        var up = q;
        var dn = q;
        up[j] += h;
        dn[j] -= h;
        const fu = computeDesign(up, d, mstar, scale).flat();
        const fd = computeDesign(dn, d, mstar, scale).flat();
        for (0..Values.len) |k| grad[j][k] = (fu[k] - fd[k]) / (2 * h);
    }
    var gs = [_]f64{0} ** Values.len;
    if (d.mcont and d.var_s2 > 0) {
        const h = 1e-5 * @max(1, @abs(d.s2));
        var du = d;
        var dd = d;
        du.s2 += h;
        dd.s2 -= h;
        const fu = computeDesign(q, du, mstar, scale).flat();
        const fd = computeDesign(q, dd, mstar, scale).flat();
        for (0..Values.len) |k| gs[k] = (fu[k] - fd[k]) / (2 * h);
    }
    var se: [Values.len]f64 = undefined;
    for (0..Values.len) |k| {
        var s: f64 = gs[k] * gs[k] * d.var_s2;
        for (0..n_params) |i| for (0..n_params) |j| {
            s += grad[i][k] * cov[i * n_params + j] * grad[j][k];
        };
        se[k] = @sqrt(@max(s, 0));
    }
    return se;
}

test "STAT-CAUSALMED-001 effects: no mediation path gives NIE = PIE = 0" {
    // beta_a = 0: the mediator does not depend on the treatment, so every
    // indirect component vanishes and TE = NDE (independent algebra).
    const v = compute(.{ 0.7, 1.1, 0.4, -0.5, 0 }, 0);
    try std.testing.expectApproxEqAbs(@as(f64, 0), v.comp[@intFromEnum(Comp.nie)], 1e-14);
    try std.testing.expectApproxEqAbs(@as(f64, 0), v.comp[@intFromEnum(Comp.pie)], 1e-14);
    try std.testing.expectApproxEqAbs(v.summary[0], v.summary[2], 1e-14);
    // No interaction and no indirect path: CDE = NDE = exp(theta_a).
    const w = compute(.{ 0.7, 1.1, 0, -0.5, 0 }, 0);
    try std.testing.expectApproxEqAbs(@exp(@as(f64, 0.7)), w.summary[1], 1e-14);
    // ERR_CDE is scaled by the baseline R(0,0) = (1 - p0) + exp(theta_m) p0.
    const p0 = 1 / (1 + @exp(@as(f64, 0.5)));
    try std.testing.expectApproxEqAbs((@exp(@as(f64, 0.7)) - 1) / ((1 - p0) + @exp(@as(f64, 1.1)) * p0), w.comp[@intFromEnum(Comp.cde)], 1e-14);
    // Four-way identity TE = CDE + IRF + IMD + PIE.
    const u = compute(.{ 0.3, 1.4, 0.6, -1.2, 0.9 }, 0);
    const c = u.comp;
    try std.testing.expectApproxEqAbs(c[@intFromEnum(Comp.te)], c[@intFromEnum(Comp.cde)] + c[@intFromEnum(Comp.irf)] + c[@intFromEnum(Comp.imd)] + c[@intFromEnum(Comp.pie)], 1e-13);
}

test "STAT-CAUSALMED-004 difference scale: hand algebra of the continuous outcome" {
    // theta = (1.5, 2, 0.5), mediator logit eta0 = 0 (p0 = 0.5), beta_a with
    // p1 = expit(ln 3) = 0.75. NDE = theta_a + theta_am p0 = 1.75; NIE =
    // (theta_m + theta_am)(p1 - p0) = 0.625; CDE(m*=0) = 1.5.
    const q = [n_params]f64{ 1.5, 2, 0.5, 0, @log(@as(f64, 3)) };
    const v = computeScaled(q, 0, .difference);
    try std.testing.expectApproxEqAbs(@as(f64, 2.375), v.summary[0], 1e-12);
    try std.testing.expectApproxEqAbs(@as(f64, 1.5), v.summary[1], 1e-12);
    try std.testing.expectApproxEqAbs(@as(f64, 1.75), v.summary[2], 1e-12);
    try std.testing.expectApproxEqAbs(@as(f64, 0.625), v.summary[3], 1e-12);
    try std.testing.expectApproxEqAbs(100 * 0.625 / 2.375, v.summary[4], 1e-10);
    // PE = TE - CDE; PAI = (NDE - CDE) + (NIE - PIE), PIE = theta_m (p1 - p0).
    try std.testing.expectApproxEqAbs(100 * 0.875 / 2.375, v.summary[6], 1e-10);
    try std.testing.expectApproxEqAbs(100 * (0.25 + (0.625 - 0.5)) / 2.375, v.summary[5], 1e-10);
    // CDE at m* = 1 adds the interaction.
    try std.testing.expectApproxEqAbs(@as(f64, 2), computeScaled(q, 1, .difference).summary[1], 1e-12);
}

test "STAT-CAUSALMED-003 continuous mediator and treatment: hand algebra" {
    // theta = (1, 2, 0.5), mediator mean eta0 + beta_a a = 1 + 3a.
    const q = [n_params]f64{ 1, 2, 0.5, 1, 3 };
    // Difference scale: NDE = theta_a + theta_am mu(0) = 1.5; NIE =
    // (theta_m + theta_am) beta_a = 7.5; CDE(m* = 2) = 1 + 0.5 * 2.
    const v = computeDesign(q, .{ .mcont = true }, 2, .difference);
    try std.testing.expectApproxEqAbs(@as(f64, 9), v.summary[0], 1e-12);
    try std.testing.expectApproxEqAbs(@as(f64, 2), v.summary[1], 1e-12);
    try std.testing.expectApproxEqAbs(@as(f64, 1.5), v.summary[2], 1e-12);
    try std.testing.expectApproxEqAbs(@as(f64, 7.5), v.summary[3], 1e-12);
    // Rare-outcome odds ratios (Valeri and VanderWeele 2013), s2 = 0.4:
    // OR_NDE = exp(theta_a + theta_am (eta0 + theta_m s2) + theta_am^2 s2 / 2)
    // = exp(1.95); OR_NIE = exp((theta_m + theta_am) beta_a) = exp(7.5).
    const w = computeDesign(q, .{ .mcont = true, .s2 = 0.4 }, 0, .ratio);
    try std.testing.expectApproxEqRel(@exp(@as(f64, 1.95)), w.summary[2], 1e-12);
    try std.testing.expectApproxEqRel(@exp(@as(f64, 7.5)), w.summary[3], 1e-12);
    // Continuous treatment: only t1 - t0 matters on the difference scale
    // without interaction; t1 = 3.5, t0 = 2.5 equals the 1/0 coding.
    const q0 = [n_params]f64{ 1, 2, 0, 1, 3 };
    const u = computeDesign(q0, .{ .mcont = true, .t1 = 3.5, .t0 = 2.5 }, 0, .difference);
    try std.testing.expectApproxEqAbs(@as(f64, 7), u.summary[0], 1e-12);
    try std.testing.expectApproxEqAbs(@as(f64, 6), u.summary[3], 1e-12);
}
