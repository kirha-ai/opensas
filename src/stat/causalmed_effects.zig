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

/// `mstar` is the controlled mediator level (0 or 1) of the CDE.
pub fn compute(q: [n_params]f64, mstar: f64) Values {
    return computeScaled(q, mstar, .ratio);
}

/// Difference scale: outcome mean differences of the linear outcome model
/// (theta_a a + theta_m m + theta_am a m; intercept and covariates cancel)
/// with the mediator distributed as under the mediator logit model.
fn computeDifference(q: [n_params]f64, mstar: f64) Values {
    const ta = q[0];
    const tm = q[1];
    const tam = q[2];
    const pm = [2]f64{ expit(q[3]), expit(q[3] + q[4]) };
    const E = struct {
        fn f(qa: f64, qm: f64, qam: f64, a: f64, m: f64) f64 {
            return qa * a + qm * m + qam * a * m;
        }
    };
    var r: [2][2]f64 = undefined;
    for (0..2) |ai| for (0..2) |aj| {
        const a: f64 = @floatFromInt(ai);
        r[ai][aj] = E.f(ta, tm, tam, a, 0) * (1 - pm[aj]) + E.f(ta, tm, tam, a, 1) * pm[aj];
    };
    const te = r[1][1] - r[0][0];
    const nde = r[1][0] - r[0][0];
    const nie = r[1][1] - r[1][0];
    const cde = ta + tam * mstar;
    const pie = r[0][1] - r[0][0];
    const imd = nie - pie;
    const irf = nde - cde;
    const pai = irf + imd;
    const pe = te - cde;
    const tde = te - pie;
    var v: Values = undefined;
    v.summary = .{ te, cde, nde, nie, 100 * nie / te, 100 * pai / te, 100 * pe / te, 0, 0, 0, 0 };
    v.comp = .{ nde, nie, cde, pe, tde, pie, imd, pai, irf, te };
    for (v.comp, 0..) |c, k| v.pct[k] = 100 * c / te;
    return v;
}

pub fn computeScaled(q: [n_params]f64, mstar: f64, scale: Scale) Values {
    if (scale == .difference) return computeDifference(q, mstar);
    const ta = q[0];
    const tm = q[1];
    const tam = q[2];
    const e0 = q[3];
    const ba = q[4];
    // Relative outcome odds (rare-outcome scale) at treatment a, mediator m.
    const E = struct {
        fn f(qa: f64, qm: f64, qam: f64, a: f64, m: f64) f64 {
            return @exp(qa * a + qm * m + qam * a * m);
        }
    };
    const pm = [2]f64{ expit(e0), expit(e0 + ba) };
    // R(a, a'): mean relative odds at treatment a with the mediator
    // distributed as under treatment a'.
    var r: [2][2]f64 = undefined;
    for (0..2) |ai| for (0..2) |aj| {
        const a: f64 = @floatFromInt(ai);
        r[ai][aj] = E.f(ta, tm, tam, a, 0) * (1 - pm[aj]) + E.f(ta, tm, tam, a, 1) * pm[aj];
    };
    const or_te = r[1][1] / r[0][0];
    const or_nde = r[1][0] / r[0][0];
    const or_nie = r[1][1] / r[1][0];
    const or_cde = @exp(ta + tam * mstar);
    const te = or_te - 1;
    const cde = (E.f(ta, tm, tam, 1, mstar) - E.f(ta, tm, tam, 0, mstar)) / r[0][0];
    const nde = or_nde - 1;
    const nie = or_te - or_nde;
    const pie = r[0][1] / r[0][0] - 1;
    const imd = nie - pie;
    const irf = nde - cde;
    const pai = irf + imd;
    const pe = te - cde;
    const tde = te - pie;
    var v: Values = undefined;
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
    var grad: [n_params][Values.len]f64 = undefined;
    for (0..n_params) |j| {
        const h = 1e-5 * @max(1, @abs(q[j]));
        var up = q;
        var dn = q;
        up[j] += h;
        dn[j] -= h;
        const fu = computeScaled(up, mstar, scale).flat();
        const fd = computeScaled(dn, mstar, scale).flat();
        for (0..Values.len) |k| grad[j][k] = (fu[k] - fd[k]) / (2 * h);
    }
    var se: [Values.len]f64 = undefined;
    for (0..Values.len) |k| {
        var s: f64 = 0;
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
