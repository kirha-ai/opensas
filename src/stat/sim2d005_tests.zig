//! STAT-SIM2D-005 permanent tests: SIM2D Theoretical Development and
//! Computational Details (SAS/STAT 15.4 ch.112, pp.9338-9342).
//!  - LU (Cholesky) method: Z = mu~ + L W with L L' = C~, computed once and
//!    reused for every realization (p.9338-9341): checked against closed-form
//!    hand mathematics (one datum, two grid points) and by Monte Carlo
//!    moments (analytic mean / variance / covariance within 4.5 standard
//!    errors), conditional and unconditional; fixed-seed reproducibility.
//!  - Computational Details (p.9341): the data-data solve declares the
//!    singular (Data-Data) ERROR when an elimination pivot is below
//!    SINGULAR= (default 1E-8) times C_z(0). Edge from batched SAS 9.4 runs
//!    on invented two/three-point data (hex16. dumps below).
//! Data: invented.
const std = @import("std");
const s2 = @import("sim2d.zig");
const expect = std.testing.expect;

fn hex(h: u64) f64 {
    return @bitCast(h);
}

const Case = struct { h: f64, scale: f64, third: bool, sas: ?[4]u64, singular: f64 = 1e-8 };

// SAS 9.4: data (0,0) z=1 [, (50,0) z=1.5], (h,0) z=2; GAUSS range=30,
// MEAN 1.2, grid (10,0),(10,1), NUMREAL=2 SEED=5. null = SAS printed
// "For SIM1, simulation is not possible due to singular (Data-Data)
// covariance matrix." and wrote no OUTSIM= rows. pivot/C_z(0) of the near
// pair = 1 - exp(-2 h^2 / 900).
const cases = [_]Case{
    .{ .h = 2.0e-3, .scale = 2, .third = false, .sas = null }, // 8.89E-9
    .{ .h = 2.1e-3, .scale = 2, .third = false, .sas = null }, // 9.80E-9
    .{ .h = 2.15e-3, .scale = 2, .third = false, .sas = .{ 0x40B0433642FCA824, 0x40B03E96D98FC376, 0x40B04347F2159D21, 0x40B03EA11ECBAB31 } }, // 1.027E-8
    .{ .h = 2.25e-3, .scale = 2, .third = false, .sas = .{ 0x40AF1476E619940A, 0x40AF0BA13FE9CAE9, 0x40AF149A4436116C, 0x40AF0BB5CA4C33E0 } }, // 1.125E-8
    .{ .h = 1e-5, .scale = 2, .third = false, .sas = null },
    .{ .h = 2.1e-3, .scale = 200, .third = false, .sas = null }, // relative, not absolute
    .{ .h = 2.15e-3, .scale = 200, .third = false, .sas = .{ 0x40B043A53AC9568C, 0x40B03F03D25B6F07, 0x40B0445611C31351, 0x40B03F6A86B2A6EE } },
    .{ .h = 2.0e-3, .scale = 2, .third = true, .sas = null },
    .{ .h = 2.25e-3, .scale = 2, .third = true, .sas = .{ 0x40AE825369AB8F84, 0x40AE79A74F1027C4, 0x40AE827470E77B4D, 0x40AE79B9833C3FE7 } },
    // SIMULATE SINGULAR=1E-6 (scaled by C_z(0) the same way).
    .{ .h = 1.5e-2, .scale = 2, .third = false, .sas = null, .singular = 1e-6 }, // 5.0E-7
    .{ .h = 2.5e-2, .scale = 2, .third = false, .sas = .{ 0x407671AADF3A773B, 0x40766B4B95CC7E1B, 0x407672C5373CF544, 0x40766BEF5029CF1F }, .singular = 1e-6 }, // 1.39E-6
};

test "STAT-SIM2D-005 singular (Data-Data) criterion: pivot < SINGULAR= (1E-8) * C_z(0)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const grid = [_][2]f64{ .{ 10, 0 }, .{ 10, 1 } };
    for (cases) |cs| {
        const m: s2.Model = .{ .scale = cs.scale, .range = 30, .singular = cs.singular };
        var pts: [3]s2.Point = undefined;
        var n: usize = 0;
        pts[n] = .{ .x = 0, .y = 0, .z = 1 };
        n += 1;
        if (cs.third) {
            pts[n] = .{ .x = 50, .y = 0, .z = 1.5 };
            n += 1;
        }
        pts[n] = .{ .x = cs.h, .y = 0, .z = 2 };
        n += 1;
        const c = try s2.conditional(a, m, 1.2, pts[0..n], &grid);
        const want = cs.sas orelse {
            try expect(c == null);
            continue;
        };
        try expect(c != null);
        // The near pair makes C_dd ill-conditioned: kappa(2x2) =
        // (1+rho)/(1-rho), rho = exp(-h^2/900). First-order forward error of
        // a backward-stable solve is u*kappa relative; doubled for SAS and
        // opensas, x1.25 for the weakly coupled third datum (rho13 = 0.062).
        const rho = @exp(-(cs.h * cs.h) / 900);
        const tol = 2 * 1.25 * (std.math.floatEps(f64) / 2) * (1 + rho) / (1 - rho);
        var st: u64 = 5;
        for (0..2) |r| {
            const v = try s2.realize(a, c.?, &st);
            for (0..2) |k| {
                const w = hex(want[2 * r + k]);
                try expect(@abs(v[k] - w) <= tol * @abs(w));
            }
        }
    }
}

test "STAT-SIM2D-005 conditional distribution matches closed-form hand mathematics" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // One datum s~ = (0,0), z~ = 3, mean 1; grid g1 = (0.5,0), g2 = (0,1).
    // Gaussian C(h) = 2 exp(-h^2), C0 = 2. Searle (p.9340):
    // mu~_i = mu + C(g_i)/C0 (z~ - mu), C~_ij = C(g_i - g_j) - C(g_i)C(g_j)/C0.
    const m: s2.Model = .{ .scale = 2, .range = 1 };
    const pts = [_]s2.Point{.{ .x = 0, .y = 0, .z = 3 }};
    const grid = [_][2]f64{ .{ 0.5, 0 }, .{ 0, 1 } };
    const c = (try s2.conditional(a, m, 1, &pts, &grid)).?;
    const c1: f64 = 2 * @exp(-0.25);
    const c2: f64 = 2 * @exp(-1.0);
    const c12: f64 = 2 * @exp(-1.25);
    const mu = [_]f64{ 1 + c1 / 2 * 2, 1 + c2 / 2 * 2 };
    const cv = [_]f64{ 2 - c1 * c1 / 2, c12 - c1 * c2 / 2, 2 - c2 * c2 / 2 };
    try expect(@abs(c.mean[0] - mu[0]) <= 1e-14);
    try expect(@abs(c.mean[1] - mu[1]) <= 1e-14);
    // L L' reproduces C~ (L lower, 2x2 row-major).
    const l = c.chol;
    try expect(l[1] == 0);
    try expect(@abs(l[0] * l[0] - cv[0]) <= 1e-14);
    try expect(@abs(l[2] * l[0] - cv[1]) <= 1e-14);
    try expect(@abs(l[2] * l[2] + l[3] * l[3] - cv[2]) <= 1e-14);

    // Monte Carlo: n realizations from one stream (L computed once).
    // Means within 4.5 SE = 4.5 sqrt(var/n); variances within
    // 4.5 sqrt(2/n) var (normal 4th moment); covariance within
    // 4.5 sqrt((v1 v2 + c^2)/n).
    const n = 20000;
    var st: u64 = 20051;
    var s = [_]f64{ 0, 0 };
    var ss = [_]f64{ 0, 0, 0 };
    for (0..n) |_| {
        const v = try s2.realize(a, c, &st);
        s[0] += v[0];
        s[1] += v[1];
        ss[0] += (v[0] - mu[0]) * (v[0] - mu[0]);
        ss[1] += (v[0] - mu[0]) * (v[1] - mu[1]);
        ss[2] += (v[1] - mu[1]) * (v[1] - mu[1]);
    }
    const fn_: f64 = n;
    try expect(@abs(s[0] / fn_ - mu[0]) <= 4.5 * @sqrt(cv[0] / fn_));
    try expect(@abs(s[1] / fn_ - mu[1]) <= 4.5 * @sqrt(cv[2] / fn_));
    try expect(@abs(ss[0] / fn_ - cv[0]) <= 4.5 * @sqrt(2 / fn_) * cv[0]);
    try expect(@abs(ss[2] / fn_ - cv[2]) <= 4.5 * @sqrt(2 / fn_) * cv[2]);
    try expect(@abs(ss[1] / fn_ - cv[1]) <= 4.5 * @sqrt((cv[0] * cv[2] + cv[1] * cv[1]) / fn_));

    // Fixed-seed reproducibility: the same seed gives bit-identical draws.
    var sa: u64 = 777;
    var sb: u64 = 777;
    for (0..3) |_| {
        const x = try s2.realize(a, c, &sa);
        const y = try s2.realize(a, c, &sb);
        try expect(x[0] == y[0] and x[1] == y[1]);
    }
}

test "STAT-SIM2D-005 unconditional zero-mean case: E(Z) = 0, Var(Z) = C" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // No data: Z = L W, L L' = C_z (p.9339). Gaussian scale 3 range 2,
    // grid (0,0),(1,0): C0 = 3, C(1) = 3 exp(-1/4).
    const m: s2.Model = .{ .scale = 3, .range = 2 };
    const grid = [_][2]f64{ .{ 0, 0 }, .{ 1, 0 } };
    const c = (try s2.conditional(a, m, 0, &.{}, &grid)).?;
    const c01: f64 = 3 * @exp(-0.25);
    try expect(c.mean[0] == 0 and c.mean[1] == 0);
    try expect(@abs(c.chol[0] * c.chol[0] - 3) <= 1e-14);
    try expect(@abs(c.chol[2] * c.chol[0] - c01) <= 1e-14);
    const n = 20000;
    const fn_: f64 = n;
    var st: u64 = 4242;
    var s0: f64 = 0;
    var v0: f64 = 0;
    var cv: f64 = 0;
    for (0..n) |_| {
        const v = try s2.realize(a, c, &st);
        s0 += v[0];
        v0 += v[0] * v[0];
        cv += v[0] * v[1];
    }
    try expect(@abs(s0 / fn_) <= 4.5 * @sqrt(3 / fn_));
    try expect(@abs(v0 / fn_ - 3) <= 4.5 * @sqrt(2 / fn_) * 3);
    try expect(@abs(cv / fn_ - c01) <= 4.5 * @sqrt((9 + c01 * c01) / fn_));
}

// Close-out SAS 9.4 runs (invented data, GAUSS RANGE=30, MEAN 1.2, grid
// (10,0), NUMREAL=1 SEED=5, z = 1 + 0.1 * row). lo/hi = min/max_i of
// 1/(C^-1)_ii over SCALE (60-digit decimal arithmetic, independent).
const Exp = union(enum) { singular, gap, value: u64 };
const Close = struct { pts: []const [2]f64, scale: f64, nugget: f64 = 0, singular: f64 = 1e-8, lo: f64, sas: Exp };

fn six(comptime o: [3][2]f64) []const [2]f64 {
    return &[_][2]f64{ .{ 50, 0 }, o[0], o[1], o[2], .{ 0, 50 }, .{ 50, 50 } };
}

const closes = [_]Close{
    // A = (0,0), B = (h,0), C = (2h,0) among three far points; SAS outcome
    // per data order. h = 0.15: SAS errors in all orders, opensas gap
    // (lo 1.17E-9 < tol, no pair below tol); h = 0.22: SAS errors for ABC
    // and BCA but simulates ACB and CAB (not data-order pivots), opensas gap;
    // h = 0.3: lo = 1.87E-8 >= tol, SAS simulates every order.
    .{ .pts = six(.{ .{ 0, 0 }, .{ 0.15, 0 }, .{ 0.3, 0 } }), .scale = 2, .lo = 1.1718e-9, .sas = .gap }, // SAS: ERROR
    .{ .pts = six(.{ .{ 0, 0 }, .{ 0.3, 0 }, .{ 0.15, 0 } }), .scale = 2, .lo = 1.1718e-9, .sas = .gap }, // SAS: ERROR
    .{ .pts = six(.{ .{ 0, 0 }, .{ 0.22, 0 }, .{ 0.44, 0 } }), .scale = 2, .lo = 5.4184e-9, .sas = .gap }, // SAS: ERROR
    .{ .pts = six(.{ .{ 0, 0 }, .{ 0.44, 0 }, .{ 0.22, 0 } }), .scale = 2, .lo = 5.4184e-9, .sas = .gap }, // SAS: 0xC06FD230253E1265
    .{ .pts = six(.{ .{ 0.22, 0 }, .{ 0.44, 0 }, .{ 0, 0 } }), .scale = 2, .lo = 5.4184e-9, .sas = .gap }, // SAS: ERROR
    .{ .pts = six(.{ .{ 0.44, 0 }, .{ 0, 0 }, .{ 0.22, 0 } }), .scale = 2, .lo = 5.4184e-9, .sas = .gap }, // SAS: 0xC07028A4C602FCCB
    .{ .pts = six(.{ .{ 0, 0 }, .{ 0.3, 0 }, .{ 0.6, 0 } }), .scale = 2, .lo = 1.8721e-8, .sas = .{ .value = 0x401067AA40F4FC7A } },
    .{ .pts = six(.{ .{ 0, 0 }, .{ 0.6, 0 }, .{ 0.3, 0 } }), .scale = 2, .lo = 1.8721e-8, .sas = .{ .value = 0xC060BCFE7706A372 } },
    .{ .pts = six(.{ .{ 0.3, 0 }, .{ 0.6, 0 }, .{ 0, 0 } }), .scale = 2, .lo = 1.8721e-8, .sas = .{ .value = 0x40610A3F5243CF45 } },
    .{ .pts = six(.{ .{ 0.6, 0 }, .{ 0, 0 }, .{ 0.3, 0 } }), .scale = 2, .lo = 1.8721e-8, .sas = .{ .value = 0xC061199B5C32B73E } },
    // Nugget: duplicates simulate (nugget on the diagonal only) and the
    // criterion scales by SCALE, not SCALE + NUGGET (pivot/SCALE 0.45:
    // SINGULAR=0.4 and 0.35 simulate, 0.5 errors; pivot/SCALE 1.5 with
    // SCALE=NUGGET=1: 0.7 and 0.8 both simulate).
    .{ .pts = &.{ .{ 0, 0 }, .{ 0, 0 }, .{ 50, 0 } }, .scale = 1, .nugget = 1, .singular = 0.7, .lo = 1.4995, .sas = .{ .value = 0x3FF647F588C92F24 } },
    .{ .pts = &.{ .{ 0, 0 }, .{ 0, 0 }, .{ 50, 0 } }, .scale = 1, .nugget = 1, .singular = 0.8, .lo = 1.4995, .sas = .{ .value = 0x3FF647F588C92F24 } },
    .{ .pts = &.{ .{ 0, 0 }, .{ 0.5, 0 }, .{ 50, 0 } }, .scale = 1, .nugget = 1, .singular = 0.8, .lo = 1.4997, .sas = .{ .value = 0x3FF645A0699A890F } },
    .{ .pts = &.{ .{ 0, 0 }, .{ 0, 0 }, .{ 50, 0 } }, .scale = 2, .nugget = 0.9e-8, .lo = 9.0e-9, .sas = .singular },
    .{ .pts = &.{ .{ 0, 0 }, .{ 0, 0 }, .{ 50, 0 } }, .scale = 2, .nugget = 1.1e-8, .lo = 1.1e-8, .sas = .{ .value = 0x3FF359222D23C1DE } },
    .{ .pts = &.{ .{ 0, 0 }, .{ 0, 0 }, .{ 50, 0 } }, .scale = 1, .nugget = 0.25, .singular = 0.35, .lo = 0.44988, .sas = .{ .value = 0x3FF5C172C0C2051F } },
    .{ .pts = &.{ .{ 0, 0 }, .{ 0, 0 }, .{ 50, 0 } }, .scale = 1, .nugget = 0.25, .singular = 0.4, .lo = 0.44988, .sas = .{ .value = 0x3FF5C172C0C2051F } },
    .{ .pts = &.{ .{ 0, 0 }, .{ 0, 0 }, .{ 50, 0 } }, .scale = 1, .nugget = 0.25, .singular = 0.5, .lo = 0.44988, .sas = .singular },
    .{ .pts = &.{ .{ 0, 0 }, .{ 0.3, 0 }, .{ 50, 0 } }, .scale = 1, .nugget = 0.25, .singular = 0.4, .lo = 0.44999, .sas = .{ .value = 0x3FF5D166C16B3874 } },
};

test "STAT-SIM2D-005 close-out: nugget scaling, duplicates, elimination-order bracket" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const grid = [_][2]f64{.{ 10, 0 }};
    const zq = [_]f64{ 1, 1.4, 1.1 }; // the Q/R probe rows
    for (closes) |cs| {
        const n = cs.pts.len;
        const pts = try a.alloc(s2.Point, n);
        const qr = cs.nugget == 0.25;
        for (cs.pts, 0..) |p, i| pts[i] = .{ .x = p[0], .y = p[1], .z = if (qr) zq[i] else 1 + 0.1 * @as(f64, @floatFromInt(i)) };
        const m: s2.Model = .{ .scale = cs.scale, .range = 30, .nugget = cs.nugget, .singular = cs.singular };
        const r = s2.conditional(a, m, 1.2, pts, &grid);
        switch (cs.sas) {
            .gap => try std.testing.expectError(error.UnverifiedSingular, r),
            .singular => try expect((try r) == null),
            .value => |h| {
                const c = (try r).?;
                var st: u64 = 5;
                const v = try s2.realize(a, c, &st);
                // kappa(C) <= ||C|| ||C^-1|| <= n C0 * trace(C^-1) <= n^2 C0 / (lo S);
                // first-order forward error u*kappa, doubled for SAS + opensas.
                const c0 = cs.scale + cs.nugget;
                const nf: f64 = @floatFromInt(n);
                const tol = 2 * (std.math.floatEps(f64) / 2) * nf * nf * c0 / (cs.lo * cs.scale) + 1e-14;
                try expect(@abs(v[0] - hex(h)) <= tol * @abs(hex(h)));
            },
        }
    }
}

test "STAT-SIM2D-005 other covariance models: singularity outside the plain GAUSS evidence is a loud gap" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const grid = [_][2]f64{.{ 10, 0 }};
    // Single EXP structure (a nested Model in STAT-SIM2D-004 terms). Not
    // SAS-checked for the criterion: a duplicate pair (exactly singular)
    // and a near pair (pivot/C(0) ~ 2h/a = 1.3E-9) are gaps, never numbers
    // and never an unchecked ERROR; well-separated data still simulate.
    const exp1 = [_]s2.Struct{.{ .form = .exp, .scale = 2, .range = 30 }};
    const m: s2.Model = .{ .scale = 2, .range = 30, .nest = &exp1 };
    const dup = [_]s2.Point{ .{ .x = 0, .y = 0, .z = 1 }, .{ .x = 0, .y = 0, .z = 2 } };
    try std.testing.expectError(error.UnverifiedSingular, s2.conditional(a, m, 1.2, &dup, &grid));
    const near = [_]s2.Point{ .{ .x = 0, .y = 0, .z = 1 }, .{ .x = 2e-8, .y = 0, .z = 2 } };
    try std.testing.expectError(error.UnverifiedSingular, s2.conditional(a, m, 1.2, &near, &grid));
    const far = [_]s2.Point{ .{ .x = 0, .y = 0, .z = 1 }, .{ .x = 5, .y = 0, .z = 2 } };
    try expect((try s2.conditional(a, m, 1.2, &far, &grid)) != null);
    // Unconditional (no data): no Data-Data matrix, never a gap.
    try expect((try s2.conditional(a, m, 0, &.{}, &grid)) != null);
}
