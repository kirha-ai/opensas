//! STAT-REGTYPED-001: PROC REG fitted directly from the moments of a
//! TYPE=CORR/COV set, for the shapes the observation expansion of
//! reg_typed.zig cannot represent: non-integer N, N below the number of
//! variables plus one, an indefinite (pairwise) matrix, and zero means with
//! N = 2k whose anchored mean is inexact. A separate path: reg_fit.zig and
//! every set the expansion handles are untouched (user decision 2026-11-29).
//!
//! With CSSCP S, means m and N (SAS 9.4 runs, STAT-REG-001 close-out
//! evidence b4 S1/S5/S5b): b = Sxx^-1 Sxy, b0 = m_y - b'm_x, SSR = b'Sxy,
//! SST = Syy, SSE = SST - SSR, DF total N-1, model p, error N-1-p (7.5 for
//! N=10.5). Error DF 0: SSE printed, MSE/Root MSE/F/Adj R-Sq/Coeff Var and
//! every SE `.`, R-Square SSR/SST printed. SSE < 0 (indefinite matrix): SSE,
//! MSE, F, Root MSE, R-Square, Adj R-Sq, Coeff Var and every SE `.`, Model SS
//! and MS printed, and "WARNING: R-Square is computed incorrectly. The
//! SINGULAR= value may be too small.".
//! ponytail: only a plain MODEL (intercept, no options) on a step without
//! FREQ/WEIGHT/ID/OUTEST=/OUTSSCP=/RIDGE=/PCOMIT=/TEST/MTEST/CODE/interactive
//! statements is fitted; everything else, an aliased Sxx, negative error DF,
//! an N with more than one decimal and an indefinite matrix whose SSE stays
//! nonnegative are unverified and fail loudly.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const parse = @import("reg_parse.zig");
const typed = @import("reg_typed.zig");
const fns = @import("../functions.zig");
const nan = std.math.nan(f64);

fn gap(cx: proc.ProcCtx, comptime what: []const u8) diag.Error {
    return proc.failGap(cx.diags, 0, "PROC REG: TYPE= input fitted from moments (non-integer or small N, indefinite matrix, inexact zero means) with " ++ what ++ " is not implemented", .{});
}

fn plainModel(model: parse.Model) bool {
    return model.intercept and !model.residual and !model.clm and !model.cli and !model.tol and !model.vif and !model.influence and !model.dw and !model.lackfit and !model.hcc and !model.acov and !model.collin and !model.collinoint and model.restrictions.len == 0 and model.selection.method == .none and model.regressors.len > 0;
}

pub fn execute(cx: proc.ProcCtx, out: *std.ArrayList(u8), spec: parse.Spec, prepared: bool) diag.Error!void {
    if (prepared) return gap(cx, "interactive statements");
    if (spec.code != null or spec.mtests.len > 0 or spec.tests.len > 0) return gap(cx, "CODE, TEST or MTEST");
    if (spec.freq != null or spec.weight != null or spec.typed_role != null or spec.row_weights != null or spec.ids.len > 0) return gap(cx, "FREQ, WEIGHT or ID");
    if (spec.outest != null or spec.outsscp != null or spec.ridge.len > 0 or spec.pcomit.len > 0 or spec.covout) return gap(cx, "OUTEST=, OUTSSCP=, RIDGE= or PCOMIT=");
    for (spec.models) |model| if (!plainModel(model)) return gap(cx, "NOINT, model options, RESTRICT or selection");
    const groups = try @import("by_groups.zig").checkedSlices(cx.arena, spec.ds, spec.by, spec.descending, spec.notsorted, cx.diags);
    if (groups.len != spec.moments.len) return cx.diags.fail(error.ExecError, 0, "PROC REG: inconsistent moment groups", .{});
    for (groups, spec.moments) |group, m| {
        if (group.rep) |rep| if (!spec.noprint) {
            try @import("by_groups.zig").appendLine(cx.arena, out, spec.ds, rep, spec.by);
        };
        for (spec.models) |model| {
            const r = try fit(cx, model, m);
            if (!spec.noprint) try @import("reg_render.zig").render(cx.arena, out, spec, model, 0, 0, r);
        }
    }
}

fn fit(cx: proc.ProcCtx, model: parse.Model, m: typed.Moment) diag.Error!@import("reg_render.zig").Result {
    const a = cx.arena;
    const k = m.mean.len;
    if (@round(m.n * 10) != m.n * 10) return gap(cx, "an N with more than one decimal");
    const index = struct {
        fn of(col: usize, mm: typed.Moment, kk: usize) ?usize {
            if (col < mm.offset or col >= mm.offset + kk) return null;
            return col - mm.offset;
        }
    };
    const y = index.of(model.dependent, m, k) orelse return gap(cx, "a variable outside the matrix");
    const p = model.regressors.len;
    const xs = try a.alloc(usize, p);
    for (model.regressors, xs) |c, *j| j.* = index.of(c, m, k) orelse return gap(cx, "a variable outside the matrix");
    const s = m.cssp;
    // Gauss-Jordan inverse of Sxx with partial pivoting.
    const inv = try a.alloc(f64, p * p);
    const work = try a.alloc(f64, p * p);
    for (0..p) |i| for (0..p) |j| {
        work[i * p + j] = s[xs[i] * k + xs[j]];
        inv[i * p + j] = if (i == j) 1 else 0;
    };
    for (0..p) |col| {
        var best = col;
        for (col + 1..p) |row| if (@abs(work[row * p + col]) > @abs(work[best * p + col])) {
            best = row;
        };
        const scale = @abs(s[xs[col] * k + xs[col]]);
        if (!(@abs(work[best * p + col]) > model.singular * @max(scale, 1e-300))) return gap(cx, "a singular (aliased) regressor matrix");
        if (best != col) for (0..p) |j| {
            std.mem.swap(f64, &work[col * p + j], &work[best * p + j]);
            std.mem.swap(f64, &inv[col * p + j], &inv[best * p + j]);
        };
        const pivot = work[col * p + col];
        for (0..p) |j| {
            work[col * p + j] /= pivot;
            inv[col * p + j] /= pivot;
        }
        for (0..p) |row| {
            if (row == col) continue;
            const f = work[row * p + col];
            if (f == 0) continue;
            for (0..p) |j| {
                work[row * p + j] -= f * work[col * p + j];
                inv[row * p + j] -= f * inv[col * p + j];
            }
        }
    }
    const b = try a.alloc(f64, p);
    var ssr: f64 = 0;
    for (0..p) |i| {
        var v: f64 = 0;
        for (0..p) |j| v += inv[i * p + j] * s[xs[j] * k + y];
        b[i] = v;
    }
    for (0..p) |i| ssr += b[i] * s[xs[i] * k + y];
    var b0 = m.mean[y];
    for (0..p) |i| b0 -= b[i] * m.mean[xs[i]];
    const sst = s[y * k + y];
    const sse = sst - ssr;
    const pf: f64 = @floatFromInt(p);
    const df_total = m.n - 1;
    const df_error = df_total - pf;
    if (df_error < 0) return gap(cx, "negative error DF");
    const negative = sse < 0;
    if (!m.definite and !negative) return gap(cx, "an indefinite matrix whose SSE is nonnegative");
    if (negative) try cx.diags.warnStatus(0, "R-Square is computed incorrectly. The SINGULAR= value may be too small.", .{});
    const inference = !negative and df_error > 0;
    const mse = if (inference) sse / df_error else nan;
    const ms_model = ssr / pf;
    const f = if (inference) ms_model / mse else nan;
    const r2 = if (negative) nan else ssr / sst;
    const estimates = try a.alloc(f64, p + 1);
    const errors = try a.alloc(f64, p + 1);
    const ts = try a.alloc(f64, p + 1);
    const probs = try a.alloc(f64, p + 1);
    estimates[0] = b0;
    @memcpy(estimates[1..], b);
    // Intercept variance: MSE (1/N + m_x' Sxx^-1 m_x).
    var q: f64 = 1 / m.n;
    for (0..p) |i| for (0..p) |j| {
        q += m.mean[xs[i]] * inv[i * p + j] * m.mean[xs[j]];
    };
    errors[0] = if (inference) @sqrt(mse * q) else nan;
    for (0..p) |i| errors[i + 1] = if (inference) @sqrt(mse * inv[i * p + i]) else nan;
    for (estimates, errors, ts, probs) |e, se, *t, *pr| {
        t.* = if (inference) e / se else nan;
        pr.* = if (inference) fns.betaI(df_error / (df_error + t.* * t.*), df_error / 2, 0.5) else nan;
    }
    const flags = try a.alloc(bool, p + 1);
    @memset(flags, false);
    const root = @sqrt(mse);
    return .{
        .n = m.n,
        .rank = p + 1,
        .df_model = pf,
        .df_error = df_error,
        .df_total = df_total,
        .ss_model = ssr,
        .ss_error = if (negative) nan else sse,
        .ss_total = sst,
        .ms_model = ms_model,
        .ms_error = mse,
        .f = f,
        .p = if (inference) fns.betaI(1 / (1 + f * (pf / df_error)), df_error / 2, pf / 2) else nan,
        .root_mse = root,
        .mean = m.mean[y],
        .cv = if (inference) 100 * root / m.mean[y] else nan,
        .r_square = r2,
        .adj_r_square = if (inference) 1 - (1 - r2) * df_total / df_error else nan,
        .aliased = flags,
        .biased = flags,
        .dependencies = "",
        .estimates = estimates,
        .errors = errors,
        .t = ts,
        .probabilities = probs,
    };
}

test "STAT-REGTYPED-001 moment fit: fractional DF, zero error DF, indefinite matrix" {
    // Hand moments (independent arithmetic): x, y with Sxx=10, Sxy=20,
    // Syy=50, means 1 and 3: b=2, b0=1, SSR=40, SSE=10.
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var d = diag.Diagnostics.init(a);
    var lib = @import("../exec.zig").Library.init(a);
    const cx: proc.ProcCtx = .{ .arena = a, .lib = &lib, .diags = &d };
    const model: parse.Model = .{ .label = "MODEL1", .dependent = 1, .regressors = &.{0} };
    const eps = 1e-12;
    // N=10.5: DF total 9.5, error 8.5, MSE 10/8.5, F 34, R2 0.8.
    const r = try fit(cx, model, .{ .n = 10.5, .offset = 0, .mean = &.{ 1, 3 }, .cssp = &.{ 10, 20, 20, 50 }, .definite = true });
    try std.testing.expectApproxEqAbs(@as(f64, 8.5), r.df_error, eps);
    try std.testing.expectApproxEqAbs(@as(f64, 9.5), r.df_total, eps);
    try std.testing.expectApproxEqAbs(@as(f64, 10), r.ss_error, eps);
    try std.testing.expectApproxEqAbs(@as(f64, 34), r.f, 1e-9);
    try std.testing.expectApproxEqAbs(@as(f64, 0.8), r.r_square, eps);
    try std.testing.expectApproxEqAbs(1 - 0.2 * 9.5 / 8.5, r.adj_r_square, eps);
    try std.testing.expectApproxEqAbs(@as(f64, 1), r.estimates[0], eps);
    try std.testing.expectApproxEqAbs(@as(f64, 2), r.estimates[1], eps);
    try std.testing.expectApproxEqAbs(@sqrt(10.0 / 8.5 / 10.0), r.errors[1], eps);
    try std.testing.expectApproxEqAbs(@sqrt(10.0 / 8.5 * (1.0 / 10.5 + 1.0 / 10.0)), r.errors[0], eps);
    // N=2: error DF 0, SSE printed, MSE and SE missing, R2 printed.
    const z = try fit(cx, model, .{ .n = 2, .offset = 0, .mean = &.{ 1, 3 }, .cssp = &.{ 10, 20, 20, 50 }, .definite = true });
    try std.testing.expectEqual(@as(f64, 0), z.df_error);
    try std.testing.expectApproxEqAbs(@as(f64, 10), z.ss_error, eps);
    try std.testing.expect(std.math.isNan(z.ms_error) and std.math.isNan(z.errors[1]) and std.math.isNan(z.adj_r_square));
    try std.testing.expectApproxEqAbs(@as(f64, 0.8), z.r_square, eps);
    // Indefinite (Sxy=30): SSR=90 > SST=50, SSE and R2 missing, WARNING.
    const n = try fit(cx, model, .{ .n = 5, .offset = 0, .mean = &.{ 1, 3 }, .cssp = &.{ 10, 30, 30, 50 }, .definite = false });
    try std.testing.expect(std.math.isNan(n.ss_error) and std.math.isNan(n.r_square) and std.math.isNan(n.f));
    try std.testing.expectApproxEqAbs(@as(f64, 90), n.ss_model, eps);
    try std.testing.expect(d.warning_status);
    // Unverified: indefinite with nonnegative SSE, N with two decimals.
    try std.testing.expectError(error.ParseError, fit(cx, model, .{ .n = 5, .offset = 0, .mean = &.{ 1, 3 }, .cssp = &.{ 10, 20, 20, 50 }, .definite = false }));
    diag.resetGap();
    try std.testing.expectError(error.ParseError, fit(cx, model, .{ .n = 5.25, .offset = 0, .mean = &.{ 1, 3 }, .cssp = &.{ 10, 20, 20, 50 }, .definite = true }));
    diag.resetGap();
}
