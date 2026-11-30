//! Independent small constrained least-squares cases for STAT-REG-007.
const std = @import("std");
const reg = @import("reg.zig");
const restrictions = @import("reg_restrict.zig");
const diag = @import("../diag.zig");
const proc = @import("../proc.zig");
const lex = @import("../lexer.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Library = @import("../exec.zig").Library;
const A = std.mem.Allocator;

fn fixture(a: A, lib: *Library) !void {
    const ds = try a.create(Dataset);
    ds.* = Dataset.init(a, "sample");
    for ([_][]const u8{ "x", "z", "y" }) |name| _ = try ds.addColumn(name, .num);
    const x = [_]f64{ -2, -1, 1, 2 };
    const z = [_]f64{ -1, -2, 2, 1 };
    const y = [_]f64{ 6, 8, 10, 16 };
    for (x, z, y) |u, v, response| try ds.appendRow(&.{ .{ .num = u }, .{ .num = v }, .{ .num = response } });
    try lib.put("sample", ds);
}
fn parse(cx: proc.ProcCtx, source: []const u8) !reg.Spec {
    return reg.parse(cx, try lex.tokenize(cx.arena, source, cx.diags));
}
fn run(cx: proc.ProcCtx, source: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    try reg.run(cx, &out, try lex.tokenize(cx.arena, source, cx.diags));
    return out.items;
}
fn number(ds: *Dataset, row: usize, name: []const u8) f64 {
    return ds.rows.items[row][ds.indexOf(name).?].num;
}

test "REG007 restriction parser linear equations chains accumulation and model scope" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var lib = Library.init(a);
    var d = diag.Diagnostics.init(a);
    try fixture(a, &lib);
    const cx: proc.ProcCtx = .{ .arena = a, .lib = &lib, .diags = &d };
    const spec = try parse(cx, "proc reg data=sample; first: model y=x z; restrict 2*x-z=intercept+3, x=z=0; second: model y=x z; restrict x; restrict z=1; third: model y=x; run;");
    try std.testing.expectEqual(@as(usize, 3), spec.models.len);
    const first = spec.models[0].restrictions;
    try std.testing.expectEqual(@as(usize, 3), first.len);
    try std.testing.expectEqualSlices(f64, &.{ -1, 2, -1 }, first[0].coefficients);
    try std.testing.expectEqual(@as(f64, 3), first[0].rhs);
    try std.testing.expectEqualSlices(f64, &.{ 0, 1, -1 }, first[1].coefficients);
    try std.testing.expectEqualSlices(f64, &.{ 0, 0, 1 }, first[2].coefficients);
    // SAS 9.4 accumulates RESTRICT statements after one MODEL within a RUN
    // group (verified against real SAS; the guide's "replaces" wording is
    // not what the product does): x=0 then z=1 are both active.
    const second = spec.models[1].restrictions;
    try std.testing.expectEqual(@as(usize, 2), second.len);
    try std.testing.expectEqualSlices(f64, &.{ 0, 1, 0 }, second[0].coefficients);
    try std.testing.expectEqual(@as(f64, 0), second[0].rhs);
    try std.testing.expectEqualSlices(f64, &.{ 0, 0, 1 }, second[1].coefficients);
    try std.testing.expectEqual(@as(f64, 1), second[1].rhs);
    try std.testing.expectEqual(@as(usize, 0), spec.models[2].restrictions.len);
    try std.testing.expect(!d.hasErrors());
}

test "REG007 constrained projection covariance objective and beta multiplier inference" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const x = [_]f64{ 1, -2, -1, 1, -1, -2, 1, 1, 2, 1, 2, 1 };
    const y = [_]f64{ 6, 8, 10, 16 };
    var fit = try @import("reg_fit.zig").fit(a, &x, &y, 4, 3, null);
    const result = try restrictions.apply(a, &fit, &x, &y, &.{ 1, 1, 1, 1 }, &.{.{ .coefficients = &.{ 0, 0, 1 }, .rhs = 0 }});
    // G slopes=[[5/18,-2/9],[-2/9,5/18]], beta=(10,3,-1).
    // With z=0, beta=(10,11/5,0), SSE=38/5, DF=2, MSE=19/5.
    for (fit.coefficients, [_]f64{ 10, 11.0 / 5.0, 0 }) |actual, expected| try std.testing.expectApproxEqAbs(expected, actual, 1e-13);
    try std.testing.expectEqual(@as(f64, 0), fit.coefficients[2]);
    try std.testing.expectEqual(@as(f64, 0), fit.se[2]);
    try std.testing.expect(std.math.isNan(fit.coefficientT(2)));
    try std.testing.expectEqual(@as(usize, 2), fit.rank);
    try std.testing.expectEqual(@as(usize, 2), fit.df_error);
    try std.testing.expectApproxEqAbs(@as(f64, 38.0 / 5.0), fit.sse, 1e-12);
    try std.testing.expectApproxEqAbs(@as(f64, 19.0 / 5.0), fit.mse, 1e-13);
    const kernel = [_]f64{ 0.25, 0, 0, 0, 0.1, 0, 0, 0, 0 };
    for (fit.covariance_unscaled, fit.covariance, kernel) |base, cov, expected| {
        try std.testing.expectApproxEqAbs(expected, base, 1e-13);
        try std.testing.expectApproxEqAbs(expected * 19.0 / 5.0, cov, 1e-13);
    }
    for (fit.leverage, [_]f64{ 0.65, 0.35, 0.35, 0.65 }) |h, expected| try std.testing.expectApproxEqAbs(expected, h, 1e-13);
    try std.testing.expectEqual(@as(usize, 1), result.len);
    const multiplier = result[0];
    try std.testing.expectApproxEqAbs(@as(f64, -18.0 / 5.0), multiplier.estimate, 1e-13);
    try std.testing.expectApproxEqAbs(@sqrt(@as(f64, 342)) / 5, multiplier.se, 1e-13);
    try std.testing.expectApproxEqAbs(-@sqrt(@as(f64, 18.0 / 19.0)), multiplier.t, 1e-13);
    // For DF_R=2, Beta(1/2,1/2) has CDF 2 asin(sqrt(z))/pi.
    const probability = 1 - 2 * std.math.asin(@sqrt(@as(f64, 9.0 / 19.0))) / std.math.pi;
    try std.testing.expectApproxEqAbs(probability, multiplier.probability, 1e-13);
    // Among all z=0 vectors, perturbing either free coefficient increases SSE.
    for ([_][3]f64{ .{ 10.25, 2.2, 0 }, .{ 10, 2.45, 0 }, .{ 9.75, 1.95, 0 } }) |candidate| {
        var sse: f64 = 0;
        for (y, 0..) |response, i| {
            const residual = response - candidate[0] - candidate[1] * x[3 * i + 1];
            sse += residual * residual;
        }
        try std.testing.expect(sse > fit.sse);
    }
}

test "REG007 typed OUTEST preserves restricted estimates covariance and multiple models" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var lib = Library.init(a);
    var d = diag.Diagnostics.init(a);
    try fixture(a, &lib);
    const cx: proc.ProcCtx = .{ .arena = a, .lib = &lib, .diags = &d };
    const listing = try run(cx, "proc reg data=sample outest=est covout; first: model y=x z; restrict z=0; second: model y=x z; run;");
    const est = lib.find("est").?;
    try std.testing.expectEqual(@as(usize, 8), est.rows.items.len);
    for ([_][]const u8{ "Intercept", "x", "z" }, [_]f64{ 10, 2.2, 0 }) |name, expected| try std.testing.expectApproxEqAbs(expected, number(est, 0, name), 1e-13);
    try std.testing.expectApproxEqAbs(@as(f64, 0.95), number(est, 1, "Intercept"), 1e-13);
    try std.testing.expectApproxEqAbs(@as(f64, 0.38), number(est, 2, "x"), 1e-13);
    try std.testing.expectApproxEqAbs(@as(f64, 0), number(est, 3, "z"), 1e-13);
    try std.testing.expectApproxEqAbs(@as(f64, 3), number(est, 4, "x"), 1e-13);
    try std.testing.expectApproxEqAbs(@as(f64, -1), number(est, 4, "z"), 1e-13);
    try std.testing.expectEqual(@as(usize, 1), std.mem.count(u8, listing, "NOTE: Restrictions have been applied to parameter estimates."));
    try std.testing.expectEqual(@as(usize, 1), std.mem.count(u8, listing, "RESTRICT -1"));
    try std.testing.expect(std.mem.indexOf(u8, listing, "* Probability computed using beta distribution.") != null);
    try std.testing.expect(!d.hasErrors());
}

test "REG007 nonzero and multiple constraints satisfy KKT and constrained covariance" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const x = [_]f64{ 1, -2, -1, 1, -1, -2, 1, 1, 2, 1, 2, 1 };
    const y = [_]f64{ 6, 8, 10, 16 };
    const constraint = [_]restrictions.Constraint{
        .{ .coefficients = &.{ 1, 0, 0 }, .rhs = 10 },
        .{ .coefficients = &.{ 0, 1, -1 }, .rhs = 0 },
    };
    var fit = try @import("reg_fit.zig").fit(a, &x, &y, 4, 3, null);
    const result = try restrictions.apply(a, &fit, &x, &y, &.{ 1, 1, 1, 1 }, &constraint);
    for (fit.coefficients, [_]f64{ 10, 1, 1 }) |actual, expected| try std.testing.expectApproxEqAbs(expected, actual, 1e-13);
    try std.testing.expectApproxEqAbs(@as(f64, 20), fit.sse, 1e-12);
    try std.testing.expectEqual(@as(usize, 3), fit.df_error);
    for (constraint) |r| {
        var actual: f64 = 0;
        for (fit.coefficients, r.coefficients) |beta, coefficient| actual += beta * coefficient;
        try std.testing.expectApproxEqAbs(r.rhs, actual, 1e-13);
        for (0..3) |j| {
            var covariance: f64 = 0;
            for (r.coefficients, 0..) |coefficient, k| covariance += coefficient * fit.covariance[k * 3 + j];
            try std.testing.expectApproxEqAbs(@as(f64, 0), covariance, 1e-13);
        }
    }
    // Stationarity: X'(y-X beta_R)=R'lambda. Check every coefficient.
    for (0..3) |j| {
        var left: f64 = 0;
        var right: f64 = 0;
        for (fit.residuals, 0..) |residual, i| left += x[i * 3 + j] * residual;
        for (constraint, result) |r, multiplier| right += r.coefficients[j] * multiplier.estimate;
        try std.testing.expectApproxEqAbs(left, right, 1e-12);
    }
}

test "REG007 restrictions are ignored for RIDGE and PCOMIT as documented" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var lib = Library.init(a);
    var d = diag.Diagnostics.init(a);
    try fixture(a, &lib);
    const cx: proc.ProcCtx = .{ .arena = a, .lib = &lib, .diags = &d };
    _ = try run(cx, "proc reg data=sample ridge=0 outest=r noprint; model y=x z; restrict z=0; run;");
    _ = try run(cx, "proc reg data=sample pcomit=0 outest=p noprint; model y=x z; restrict z=0; run;");
    for ([_][]const u8{ "r", "p" }) |name| {
        const ds = lib.find(name).?;
        try std.testing.expectApproxEqAbs(@as(f64, 3), number(ds, 1, "x"), 1e-13);
        try std.testing.expectApproxEqAbs(@as(f64, -1), number(ds, 1, "z"), 1e-13);
    }
    try std.testing.expect(!d.hasErrors());
}

test "REG007 malformed restrictions and unsupported singular systems fail visibly" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var lib = Library.init(a);
    try fixture(a, &lib);
    for ([_][]const u8{
        "proc reg data=sample; restrict x=0; model y=x z; run;",
        "proc reg data=sample; model y=x z; restrict unknown=0; run;",
        "proc reg data=sample; model y=x z; restrict x*z=0; run;",
        "proc reg data=sample; model y=x z; restrict x=; run;",
        "proc reg data=sample; model y=x z; restrict x=0,; run;",
        "proc reg data=sample; model y=x z; restrict ; run;",
    }) |source| {
        var d = diag.Diagnostics.init(a);
        diag.resetGap();
        defer diag.resetGap();
        try std.testing.expectError(error.ParseError, run(.{ .arena = a, .lib = &lib, .diags = &d }, source));
        try std.testing.expect(d.hasErrors());
        try std.testing.expectEqual(@as(u8, 1), diag.exitCode(diag.gapHit(), d.hasErrors()));
    }
    try aliasColumns(a, &lib);
    for ([_][]const u8{
        // Probe P1: x=0 resolves only one of the aliases w=x+z, u=x-z.
        "proc reg data=sample outest=bad; model y=x z w u; restrict x=0; run;",
    }) |source| {
        var d = diag.Diagnostics.init(a);
        diag.resetGap();
        defer diag.resetGap();
        try std.testing.expectError(error.ParseError, run(.{ .arena = a, .lib = &lib, .diags = &d }, source));
        try std.testing.expect(d.hasErrors());
        try std.testing.expectEqual(@as(u8, 2), diag.exitCode(diag.gapHit(), d.hasErrors()));
        try std.testing.expect(lib.find("bad") == null);
    }
}

fn aliasColumns(a: A, lib: *Library) !void {
    const ds = lib.find("sample").?;
    if (ds.indexOf("w") != null) return;
    _ = try ds.addColumn("w", .num);
    _ = try ds.addColumn("u", .num);
    for (ds.rows.items, 0..) |old, i| {
        const row = try a.alloc(@import("../value.zig").Value, 5);
        @memcpy(row[0..3], old);
        row[3] = .{ .num = old[0].num + old[1].num };
        row[4] = .{ .num = old[0].num - old[1].num };
        ds.rows.items[i] = row;
    }
}

test "REG007 aliased model restrictions solve the bordered system and NOINT fits note R-Square" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var lib = Library.init(a);
    var d = diag.Diagnostics.init(a);
    try fixture(a, &lib);
    try aliasColumns(a, &lib);
    // w=x+z. With x=0 the restricted design (1, z, w) is full rank; by hand
    // z'z=10, z'w=18, w'w=36, z'y=14, w'y=36 (all centred), so bz=-4, bw=3,
    // intercept 10, residuals (1,-1,-1,1), SSE 4 on 1 DF (SAS probe C8).
    const listing = try run(.{ .arena = a, .lib = &lib, .diags = &d }, "proc reg data=sample outest=est; model y=x z w; restrict x=0; run;");
    try std.testing.expect(!d.hasErrors());
    const est = lib.find("est").?;
    try std.testing.expectEqual(@as(f64, 0), number(est, 0, "x"));
    try std.testing.expectApproxEqAbs(@as(f64, 10), number(est, 0, "Intercept"), 1e-12);
    try std.testing.expectApproxEqAbs(@as(f64, -4), number(est, 0, "z"), 1e-12);
    try std.testing.expectApproxEqAbs(@as(f64, 3), number(est, 0, "w"), 1e-12);
    try std.testing.expectApproxEqAbs(@as(f64, 2), number(est, 0, "_RMSE_"), 1e-12);
    // No rank note; the non-estimable equation's multiplier is identically 0.
    try std.testing.expect(std.mem.indexOf(u8, listing, "not full rank") == null);
    try std.testing.expect(std.mem.indexOf(u8, listing, "RESTRICT -1 0 . . .\n") != null);
    // Equations on aliased parameters only are not applied (probe P3).
    const unapplied = try run(.{ .arena = a, .lib = &lib, .diags = &d }, "proc reg data=sample; model y=x z w; restrict w=1; run;");
    try std.testing.expect(std.mem.indexOf(u8, unapplied, "RESTRICT 0 0 0 . .\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, unapplied, "w 0 0 . . .\n") != null);
    // Fully constrained NOINT: x=2, z=0 gives residuals y-2x=(10,10,8,12),
    // SSE 408 on 4 DF, Model DF 0 and the NOINT note (SAS probe D6 shape).
    const noint = try run(.{ .arena = a, .lib = &lib, .diags = &d }, "proc reg data=sample; model y=x z / noint; restrict x=2, z=0; run;");
    try std.testing.expect(!d.hasErrors());
    try std.testing.expect(std.mem.indexOf(u8, noint, "NOTE: No intercept in model. R-Square is redefined.") != null);
    try std.testing.expect(std.mem.indexOf(u8, noint, "Model 0 ") != null);
    try std.testing.expect(std.mem.indexOf(u8, noint, "Error 4 408.00000 102.00000") != null);
}

test "REG007 precision weights and replicated frequencies rescale restricted covariance correctly" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var lib = Library.init(a);
    var d = diag.Diagnostics.init(a);
    try fixture(a, &lib);
    const ds = lib.find("sample").?;
    _ = try ds.addColumn("two", .num);
    for (ds.rows.items, 0..) |old, i| {
        const row = try a.alloc(@import("../value.zig").Value, 4);
        @memcpy(row[0..3], old);
        row[3] = .{ .num = 2 };
        ds.rows.items[i] = row;
    }
    const cx: proc.ProcCtx = .{ .arena = a, .lib = &lib, .diags = &d };
    _ = try run(cx, "proc reg data=sample outest=w covout noprint; model y=x z; restrict z=0; weight two; run;");
    _ = try run(cx, "proc reg data=sample outest=f covout noprint; model y=x z; restrict z=0; freq two; run;");
    const weight = lib.find("w").?;
    const freq = lib.find("f").?;
    // WEIGHT doubles SSE and halves G, but keeps N=4/DF=2. FREQ doubles
    // N to 8, giving restricted DF=6 and one-third the weighted covariance.
    try std.testing.expectApproxEqAbs(@sqrt(@as(f64, 38.0 / 5.0)), number(weight, 0, "_RMSE_"), 1e-13);
    try std.testing.expectApproxEqAbs(@sqrt(@as(f64, 38.0 / 15.0)), number(freq, 0, "_RMSE_"), 1e-13);
    for ([_][]const u8{ "Intercept", "x", "z" }, [_]f64{ 0.95, 0.38, 0 }, 0..) |name, expected, i| {
        try std.testing.expectApproxEqAbs(expected, number(weight, i + 1, name), 1e-13);
        try std.testing.expectApproxEqAbs(expected / 3, number(freq, i + 1, name), 1e-13);
    }
    try std.testing.expect(!d.hasErrors());
}

// Real SAS 9.4 listings for the 4-row fixture (REG-007 probe, 2026-11-28).
// Hand check: x=z=0 leaves the mean model, SSE=SST=56, df 3, MSE 56/3; the
// multipliers solve X'(y-Xb)=R'lambda: X'r=(0,22,14), so lambda=(22,14),
// var(lambda)=MSE*(R G R')^-1 = (56/3)*diag(10,10) -> SE sqrt(560/3)=13.66260.
test "REG007 two RESTRICT statements after one MODEL both apply" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var lib = Library.init(a);
    var d = diag.Diagnostics.init(a);
    try fixture(a, &lib);
    const cx: proc.ProcCtx = .{ .arena = a, .lib = &lib, .diags = &d };
    const listing = try run(cx, "proc reg data=sample outest=est; model y=x z; restrict x=0; restrict z=0; run;");
    const est = lib.find("est").?;
    for ([_][]const u8{ "Intercept", "x", "z" }, [_]f64{ 10, 0, 0 }) |name, expected| try std.testing.expectApproxEqAbs(expected, number(est, 0, name), 1e-13);
    try std.testing.expectApproxEqAbs(@sqrt(@as(f64, 56) / 3), number(est, 0, "_RMSE_"), 1e-12);
    for ([_][]const u8{ "RESTRICT -1 22.00000 13.66260 1.61 0.0703*", "RESTRICT -1 14.00000 13.66260 1.02 0.4084*", "Error 3 56.00000 18.66667" }) |row| {
        try std.testing.expect(std.mem.indexOf(u8, try normalized(a, listing), row) != null);
    }
    try std.testing.expect(!d.hasErrors());
}

// SAS lists a redundant (x=0, 2*x=0) or inconsistent (x=0, x=1) later
// equation as `RESTRICT 0 0 0 . .` and fits with the first one only:
// z=7/5 from X'X slopes [[10,8],[8,10]], X'y slopes (22,14) -> 14/10.
test "REG007 redundant and inconsistent equations are listed unapplied with zero DF" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var lib = Library.init(a);
    try fixture(a, &lib);
    for ([_][]const u8{ "x=0, 2*x=0", "x=0, x=1", "x=0; restrict x=1" }) |equations| {
        var d = diag.Diagnostics.init(a);
        const cx: proc.ProcCtx = .{ .arena = a, .lib = &lib, .diags = &d };
        const source = try std.fmt.allocPrint(a, "proc reg data=sample outest=est; model y=x z; restrict {s}; run;", .{equations});
        const listing = try normalized(a, try run(cx, source));
        const est = lib.find("est").?;
        for ([_][]const u8{ "Intercept", "x", "z" }, [_]f64{ 10, 0, 1.4 }) |name, expected| try std.testing.expectApproxEqAbs(expected, number(est, 0, name), 1e-13);
        for ([_][]const u8{ "Model 1 19.60000 19.60000 1.08 0.4084", "RESTRICT -1 10.80000 8.09444 1.33 0.2151*\nRESTRICT 0 0 0 . .\n" }) |row| {
            try std.testing.expect(std.mem.indexOf(u8, listing, row) != null);
        }
        try std.testing.expect(!d.hasErrors());
    }
}

fn normalized(a: A, text: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        var words = std.mem.tokenizeAny(u8, line, " \t");
        var first = true;
        while (words.next()) |word| {
            if (!first) try out.append(a, ' ');
            try out.appendSlice(a, word);
            first = false;
        }
        try out.append(a, '\n');
    }
    return out.items;
}

// SAS 9.4 probe C9/C7 on the 4-row fixture: an INTERCEPT restriction gives
// the uncorrected ANOVA. Hand check C7 (intercept=10, x=2, z=0): fitted
// 10+2x, residuals (0,0,-2,2), SSE=8, DF_E=4, USS=456, R2=1-8/456=0.9825.
// C9 (intercept=100): SSE=32404 > USS=456, so model SS/R2 are missing.
test "REG007 INTERCEPT restrictions use the uncorrected ANOVA and fixed parameters show Infty" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var lib = Library.init(a);
    try fixture(a, &lib);
    var d = diag.Diagnostics.init(a);
    const cx: proc.ProcCtx = .{ .arena = a, .lib = &lib, .diags = &d };
    const full = try normalized(a, try run(cx, "proc reg data=sample; model y=x z; restrict intercept=10, x=2, z=0; run;"));
    for ([_][]const u8{ "NOTE: Restrictions on intercept. R-Square is redefined.", "Model 0 448.00000 . . .", "Error 4 8.00000 2.00000", "Uncorrected Total 4 456.00000", "R-Square 0.9825", "Adj R-Sq 0.9825", "Intercept 1 10.00000 0 Infty <.0001", "x 1 2.00000 0 Infty <.0001", "RESTRICT -1 0 2.82843 0.00 1.0000*" }) |row| {
        try std.testing.expect(std.mem.indexOf(u8, full, row) != null);
    }
    const negative = try normalized(a, try run(cx, "proc reg data=sample; model y=x z; restrict intercept=100; run;"));
    for ([_][]const u8{ "Model 2 . . . .", "Error 2 32404 16202", "Uncorrected Total 4 456.00000", "R-Square .", "Adj R-Sq .", "RESTRICT -1 -360.00000 254.57415 -1.41 0.0071*" }) |row| {
        try std.testing.expect(std.mem.indexOf(u8, negative, row) != null);
    }
    try std.testing.expect(!d.hasErrors());
}
