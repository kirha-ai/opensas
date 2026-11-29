//! STAT-CALIS-001 permanent checks: closed-form saturated path fit against
//! independent hand mathematics on the ticket's invented sample.
const std = @import("std");
const calis = @import("calis.zig");

test "STAT-CALIS-001 saturated path estimates and standard errors match hand algebra" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const x = [_]f64{ 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12 };
    const z = [_]f64{ 1, 1, 2, 1, 3, 2, 4, 3, 5, 3, 5, 4 };
    const y = [_]f64{ 4, 6, 7, 9, 13, 12, 17, 19, 20, 23, 25, 24 };
    // Hand moments, divisor N - 1 = 11, model order [y, x, z].
    const cols = [_][]const f64{ &y, &x, &z };
    var mean: [3]f64 = undefined;
    var cov: [9]f64 = undefined;
    for (cols, 0..) |c, i| {
        var s: f64 = 0;
        for (c) |v| s += v;
        mean[i] = s / 12;
    }
    for (0..3) |i| for (0..3) |j| {
        var s: f64 = 0;
        for (0..12) |r| s += (cols[i][r] - mean[i]) * (cols[j][r] - mean[j]);
        cov[i * 3 + j] = s / 11;
    };
    try std.testing.expectApproxEqAbs(13.0, cov[4], 1e-12); // var(1..12) = 13
    const g: calis.Group = .{ .read = 12, .used = 12, .nobs = 12, .n = 11, .mean = &mean, .cov = &cov };
    const f = (try calis.fit(a, g, 2)).?;
    // Cramer's rule for the two least-squares paths.
    const det = cov[4] * cov[8] - cov[5] * cov[5];
    const b1 = (cov[1] * cov[8] - cov[2] * cov[5]) / det;
    const b2 = (cov[4] * cov[2] - cov[5] * cov[1]) / det;
    const psi = cov[0] - b1 * cov[1] - b2 * cov[2];
    const tol = 1e-10; // double rounding of 3x3 / 6x6 eliminations, far below the 5-decimal listing
    try std.testing.expectApproxEqAbs(b1, f.theta[0], tol);
    try std.testing.expectApproxEqAbs(b2, f.theta[1], tol);
    try std.testing.expectApproxEqAbs(psi, f.theta[4], tol);
    try std.testing.expectApproxEqAbs(cov[5], f.theta[5], tol);
    // Normal-theory SEs: var(s_jj) = 2 s_jj^2 / n; var(b) = psi Sxx^-1 / n;
    // var(psi) = 2 psi^2 / n; var(s_xz) = (s_xx s_zz + s_xz^2) / n.
    const n = 11.0;
    try std.testing.expectApproxEqAbs(13.0 * @sqrt(2.0 / n), f.se[2], tol);
    try std.testing.expectApproxEqAbs(@sqrt(psi * cov[8] / det / n), f.se[0], tol);
    try std.testing.expectApproxEqAbs(@sqrt(psi * cov[4] / det / n), f.se[1], tol);
    try std.testing.expectApproxEqAbs(psi * @sqrt(2.0 / n), f.se[4], tol);
    try std.testing.expectApproxEqAbs(@sqrt((cov[4] * cov[8] + cov[5] * cov[5]) / n), f.se[5], tol);
    // Standardized values.
    try std.testing.expectApproxEqAbs(b1 * @sqrt(cov[4] / cov[0]), f.std[0], tol);
    try std.testing.expectApproxEqAbs(psi / cov[0], f.std[4], tol);
    try std.testing.expectApproxEqAbs(cov[5] / @sqrt(cov[4] * cov[8]), f.std[5], tol);
    // Standardized correlation SE: (1 - r^2) / sqrt(n) for bivariate normal.
    const r = f.std[5];
    try std.testing.expectApproxEqAbs((1 - r * r) / @sqrt(n), f.std_se[5], tol);
    try std.testing.expect(std.math.isNan(f.std_se[2]));
}

test "STAT-CALIS-001 fit multiplier n scales standard errors (VARDEF=N, NOBS=)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // Bivariate [y, x]: var y 60, var x 13, cov 25 (a TYPE=COV case).
    var mean = [_]f64{ 15, 6.5 };
    var cov = [_]f64{ 60, 25, 25, 13 };
    const g11: calis.Group = .{ .read = 12, .used = 12, .nobs = 12, .n = 11, .mean = &mean, .cov = &cov };
    const g12: calis.Group = .{ .read = 12, .used = 12, .nobs = 12, .n = 12, .mean = &mean, .cov = &cov };
    const f11 = (try calis.fit(a, g11, 1)).?;
    const f12 = (try calis.fit(a, g12, 1)).?;
    // Estimates do not depend on n; every SE scales with 1/sqrt(n).
    for (f11.theta, f12.theta) |x, y| try std.testing.expectEqual(x, y);
    for (f11.se, f12.se) |x, y| try std.testing.expectApproxEqRel(x * @sqrt(11.0 / 12.0), y, 1e-12);
    // var(s_xx) = 2 s_xx^2 / n (reference TYPE=COV VARDEF=N: SE of the
    // exogenous variance 13 * sqrt(2/12) = 5.30723).
    try std.testing.expectApproxEqAbs(13.0 * @sqrt(2.0 / 12.0), f12.se[1], 1e-12);
    // Path 25/13 and error variance 60 - 25^2/13.
    try std.testing.expectApproxEqAbs(25.0 / 13.0, f12.theta[0], 1e-12);
    try std.testing.expectApproxEqAbs(60.0 - 625.0 / 13.0, f12.theta[2], 1e-12);
}
