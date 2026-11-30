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

const diag = @import("../diag.zig");
const lex = @import("../lexer.zig");
const proc = @import("../proc.zig");
const Library = @import("../exec.zig").Library;
const Dataset = @import("../dataset.zig").Dataset;

fn sample006(a: std.mem.Allocator) !*Dataset {
    const ds = try a.create(Dataset);
    ds.* = Dataset.init(a, "sample");
    for ([_][]const u8{ "x", "z", "y" }) |n| _ = try ds.addColumn(n, .num);
    const rows = [_][3]f64{ .{ 1, 1, 4 }, .{ 2, 1, 6 }, .{ 3, 2, 7 }, .{ 4, 1, 9 }, .{ 5, 3, 13 }, .{ 6, 2, 12 } };
    for (rows) |r| try ds.appendRow(&.{ .{ .num = r[0] }, .{ .num = r[1] }, .{ .num = r[2] } });
    return ds;
}

fn lastMessage(d: *diag.Diagnostics, sev: diag.Severity) []const u8 {
    var i = d.list.items.len;
    while (i > 0) {
        i -= 1;
        if (d.list.items[i].severity == sev) return d.list.items[i].message;
    }
    return "";
}

// Error texts are the SAS 9.4 log lines of the 2026-11-29 reference runs
// (invented data); parameter names follow pp.1728-1729 and those runs.
test "STAT-CALIS-006 MODEL statement and PATH parameter names" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var d = diag.Diagnostics.init(a);
    var lib = Library.init(a);
    try lib.put("sample", try sample006(a));
    const cx: proc.ProcCtx = .{ .arena = a, .lib = &lib, .diags = &d };
    const P = struct {
        fn run(c: proc.ProcCtx, dd: *diag.Diagnostics, src: []const u8) !calis.Spec {
            return calis.parse(c, try lex.tokenize(c.arena, src, dd));
        }
    };
    // MODEL number and label.
    const m = try P.run(cx, &d, "proc calis data=sample; model 3 / label='My Model'; path y <=== x z; run;");
    try std.testing.expectEqual(@as(?u32, 3), m.model);
    try std.testing.expectEqualStrings("My Model", m.model_label.?);
    const n = try P.run(cx, &d, "proc calis data=sample; model 2 / name=abc; path y <=== x z; run;");
    try std.testing.expectEqualStrings("abc", n.model_label.?);
    const none = try P.run(cx, &d, "proc calis data=sample; path y <=== x z; run;");
    try std.testing.expectEqual(@as(?u32, null), none.model);
    // Parameter names: named, root__, __ and unnamed.
    const cases = [_]struct { []const u8, [2][]const u8 }{
        .{ "= b1 b2", .{ "b1", "b2" } },
        .{ "= g__ g__", .{ "g1", "g2" } },
        .{ "= __ __", .{ "_Parm1", "_Parm2" } },
        .{ "= g__ __", .{ "g1", "_Parm1" } },
        .{ "= __ b2", .{ "_Parm1", "b2" } },
        .{ "= y b2", .{ "y", "b2" } },
        .{ "", .{ "_Parm1", "_Parm2" } },
    };
    for (cases) |c| {
        const s = try P.run(cx, &d, try std.fmt.allocPrint(a, "proc calis data=sample; path y <=== x z {s}; run;", .{c[0]}));
        try std.testing.expectEqualStrings(c[1][0], s.path_names[0]);
        try std.testing.expectEqualStrings(c[1][1], s.path_names[1]);
    }
    const short = try P.run(cx, &d, "proc calis data=sample; path y <=== x z = b1; run;");
    try std.testing.expectEqualStrings("_Parm1", short.path_names[1]);
    try std.testing.expectEqualStrings("The parameter list is shorter than the path list that contains y <=== z in the PATH statement. The path y <=== z and all the remaining paths are free parameters.", lastMessage(&d, .note));
    // SAS ERRORs (rc 1).
    const errs = [_][2][]const u8{
        .{ "model 0; path y <=== x z;", "The parameter value 0 is not within the required range of 1 and 9999." },
        .{ "model 10000; path y <=== x z;", "The parameter value 10000 is not within the required range of 1 and 9999." },
        .{ "model 1; model 2; path y <=== x z;", "Too many models or mixtures are defined for the single-sample analysis." },
        .{ "model 1 / group=2; path y <=== x z;", "No unique model is defined for the analysis." },
        .{ "model 1 / group=1; path y <=== x z;", "No unique model is defined for the analysis." },
        .{ "path y <=== x z = abcdefghijabcdefghijabcdefghijabc b2;", "\"abcdefghijabcdefghijabcdefghijabc\" contains more than 32 characters." },
    };
    for (errs) |e| {
        try std.testing.expectError(error.ParseError, P.run(cx, &d, try std.fmt.allocPrint(a, "proc calis data=sample; {s} run;", .{e[0]})));
        try std.testing.expectEqualStrings(e[1], lastMessage(&d, .err));
    }
    try std.testing.expectError(error.ParseError, P.run(cx, &d, "proc calis data=sample; model 1; model 2; path y <=== x z; run;"));
    try std.testing.expectEqualStrings("Model 1. The input model is assumed to be an MSTRUCT model with a saturated covariance structure.", lastMessage(&d, .note));
}

// PVAR/PCOV parameter layout (pp.1638-1643) as in the SAS 9.4 reference
// runs of 2026-11-29: names, Optimization Start order, table rows.
test "STAT-CALIS-004 PVAR and PCOV parameter layout" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var d = diag.Diagnostics.init(a);
    var lib = Library.init(a);
    try lib.put("sample", try sample006(a));
    const cx: proc.ProcCtx = .{ .arena = a, .lib = &lib, .diags = &d };
    const P = struct {
        fn run(c: proc.ProcCtx, dd: *diag.Diagnostics, src: []const u8) !calis.Spec {
            return calis.parse(c, try lex.tokenize(c.arena, src, dd));
        }
        fn ordered(al: std.mem.Allocator, s: calis.Spec) ![]const u8 {
            var o: std.ArrayList(u8) = .empty;
            for (s.order) |q| try o.print(al, "{s} ", .{s.names[q]});
            return o.items;
        }
    };
    // Theta indices: paths 0..k-1, exogenous variances k.., error 2k,
    // covariance 2k+1 (k = 2).
    const cases = [_][2][]const u8{
        .{ "", "_Parm1 _Parm2 _Add1 _Add2 _Add3 _Add4 " },
        .{ "pvar y = ev, x = vx;", "_Parm1 _Parm2 ev vx _Add1 _Add2 " },
        .{ "pvar z x y;", "_Parm1 _Parm2 _Parm3 _Parm4 _Parm5 _Add1 " },
        .{ "pcov x z = cxz;", "_Parm1 _Parm2 _Add1 _Add2 _Add3 cxz " },
        .{ "pvar y x z; pcov x z;", "_Parm1 _Parm2 _Parm3 _Parm4 _Parm5 _Parm6 " },
        .{ "pvar x y = vx;", "_Parm1 _Parm2 vx _Parm3 _Add1 _Add2 " },
        .{ "pvar x z = v__;", "_Parm1 _Parm2 v1 _Parm3 _Add1 _Add2 " },
    };
    for (cases) |c| {
        const s = try P.run(cx, &d, try std.fmt.allocPrint(a, "proc calis data=sample; path y <=== x z; {s} run;", .{c[0]}));
        try std.testing.expectEqualStrings(c[1], try P.ordered(a, s));
    }
    // Variance rows: PVAR order first (`pvar y = ev, x = vx`: y, x, z).
    const v = try P.run(cx, &d, "proc calis data=sample; path y <=== x z; pvar y = ev, x = vx; run;");
    try std.testing.expectEqualSlices(usize, &.{ 4, 2, 3 }, v.var_rows);
    try std.testing.expectEqualStrings("The parameter list is shorter than the variable list that contains variable x in the PVAR statement. The remaining specifications are free parameters.", blk: {
        _ = try P.run(cx, &d, "proc calis data=sample; path y <=== x z; pvar x y = vx; run;");
        break :blk lastMessage(&d, .note);
    });
    // PCOV keeps the written order (Var1 z, Var2 x for `pcov z x`).
    const pc = try P.run(cx, &d, "proc calis data=sample; path y <=== x z; pcov z x; run;");
    try std.testing.expectEqualStrings("z", pc.input.ds.columns.items[pc.cov_rows[0].v1].name);
    try std.testing.expectEqualStrings("_Parm3", pc.names[pc.cov_rows[0].q]);
    try std.testing.expectError(error.ParseError, P.run(cx, &d, "proc calis data=sample; path y <=== x z; pvar y = ev; pvar x = vx; run;"));
    try std.testing.expectEqualStrings("You cannot use the PVAR statement more than once.", lastMessage(&d, .err));
}
