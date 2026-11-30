//! STAT-COMMON-024 permanent tests: EFFECTPLOT parser defaults, the SAS 9.4
//! user-error texts, Table 20.16 defaults, applicability checks, and FIT plot
//! data against SAS 9.4 ODS OUTPUT FitPlot= rows (PROC GENMOD DIST=NORMAL on
//! the invented 12-row sample below; values printed with BEST16.).
const std = @import("std");
const t_ = std.testing;
const diag = @import("../diag.zig");
const lex = @import("../lexer.zig");
const ep = @import("effectplot.zig");
const fit = @import("genmod_fit.zig");
const A = std.mem.Allocator;

const xs = [_]f64{ 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12 };
const zs = [_]f64{ 1, 1, 2, 1, 3, 2, 4, 3, 5, 3, 5, 4 };
const ys = [_]f64{ 4, 6, 7, 9, 13, 12, 17, 19, 20, 23, 25, 24 };

fn close(actual: f64, expected: f64) !void {
    if (!(@abs(actual - expected) <= 1e-9 * @max(1, @abs(expected)))) {
        std.debug.print("expected {d}, found {d}\n", .{ expected, actual });
        return error.TestExpectedApproxEqual;
    }
}

fn statement(a: A, d: *diag.Diagnostics, src: []const u8) ![]const lex.Token {
    const toks = try lex.tokenize(a, src, d);
    var n: usize = 0;
    while (toks[n].tag != .semicolon) n += 1;
    return toks[0..n];
}
fn parseSrc(a: A, d: *diag.Diagnostics, src: []const u8) !ep.Spec {
    return ep.parse(a, d, try statement(a, d, src), &ep.genmod_types);
}

/// y = b0 + b1 x (+ b2 z) under GENMOD's ML Normal fit.
fn model(a: A, with_z: bool) !fit.Fit {
    const p: usize = if (with_z) 3 else 2;
    const x = try a.alloc(f64, xs.len * p);
    for (0..xs.len) |i| {
        x[i * p] = 1;
        x[i * p + 1] = xs[i];
        if (with_z) x[i * p + 2] = zs[i];
    }
    const f = try a.alloc(f64, xs.len);
    @memset(f, 1);
    return fit.fitNormal(a, x, &ys, f, p, .identity);
}

const Row = [4]f64; // _LCLM, _UCLM, _XCONT1, _PREDICTED (SAS 9.4)
fn expectRows(got: []const ep.FitRow, want: []const Row, offset: usize) !void {
    for (want, 0..) |w, k| {
        const g = got[offset + k];
        try close(g.lclm, w[0]);
        try close(g.uclm, w[1]);
        try close(g.x, w[2]);
        try close(g.predicted, w[3]);
    }
}

test "STAT-COMMON-024 FIT data equals SAS ODS OUTPUT FitPlot rows" {
    var arena = std.heap.ArenaAllocator.init(t_.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var d = diag.Diagnostics.init(a);
    const r = try model(a, true);
    const zbar = 34.0 / 12.0;
    // effectplot fit(x=x): 200 points, z at its mean, 95% CLM.
    {
        const s = try parseSrc(a, &d, "effectplot fit(x=x);");
        const rows = try ep.fitRows(a, s, r.beta, r.cov, &.{ 1, 0, zbar }, 1, 1, 12);
        try t_.expectEqual(@as(usize, 200), rows.len);
        try expectRows(rows, &.{
            .{ 3.14712600901237, 6.69230901923623, 1, 4.9197175141243 },
            .{ 3.26357483341683, 6.77680389639041, 1.05527638190955, 5.02018936490362 },
            .{ 3.38000670190299, 6.86131572946289, 1.1105527638191, 5.12066121568294 },
        }, 0);
        try expectRows(rows, &.{
            .{ 22.9720176038705, 26.4533266314304, 11.889447236181, 24.7126721176505 },
            .{ 23.056529436943, 26.5697584999166, 11.9447236180905, 24.8131439684298 },
            .{ 23.1410243140972, 26.6862073243211, 12, 24.9136158192091 },
        }, 197);
    }
    // / gridsize=5 clm alpha=0.1
    {
        const s = try parseSrc(a, &d, "effectplot fit(x=x) / gridsize=5 clm alpha=0.1;");
        const rows = try ep.fitRows(a, s, r.beta, r.cov, &.{ 1, 0, zbar }, 1, 1, 12);
        try expectRows(rows, &.{
            .{ 3.43211182887445, 6.40732319937415, 1, 4.9197175141243 },
            .{ 9.06748339691302, 10.7689007838779, 3.75, 9.91819209039548 },
            .{ 14.4399240911682, 15.3934092421652, 6.5, 14.9166666666667 },
            .{ 19.0644325494554, 20.7658499364203, 9.25, 19.9151412429378 },
            .{ 23.4260101339592, 26.4012215044589, 12, 24.913615819209 },
        }, 0);
    }
    // fit(x=z) / gridsize=3 at(x=2): the AT number fixes x.
    {
        const s = try parseSrc(a, &d, "effectplot fit(x=z) / gridsize=3 at(x=2);");
        const fixed = ep.fixedValue(s, "x", 6.5, 1, 12).?;
        try close(fixed, 2);
        const rows = try ep.fitRows(a, s, r.beta, r.cov, &.{ 1, fixed, 0 }, 2, 1, 5);
        try expectRows(rows, &.{
            .{ 4.63462920562292, 6.55181147234318, 1, 5.59322033898305 },
            .{ 5.25543277733971, 8.42727908706708, 3, 6.8413559322034 },
            .{ 5.15408217170748, 11.02490087914, 5, 8.08949152542374 },
        }, 0);
    }
    // / gridsize=3 at(z=min)
    {
        const s = try parseSrc(a, &d, "effectplot fit(x=x) / gridsize=3 at(z=min);");
        const rows = try ep.fitRows(a, s, r.beta, r.cov, &.{ 1, 0, ep.fixedValue(s, "z", zbar, 1, 5).? }, 1, 1, 12);
        try expectRows(rows, &.{
            .{ 2.70630824362842, 4.84487819704955, 1, 3.77559322033898 },
            .{ 12.2840779936086, 15.2610067521541, 6.5, 13.7725423728814 },
            .{ 20.78177875129, 26.7572042995574, 12, 23.7694915254237 },
        }, 0);
    }
    // / gridsize=3 extend=0.5: the axis grows by EXTEND*range/2 each way.
    {
        const s = try parseSrc(a, &d, "effectplot fit(x=x) / gridsize=3 extend=0.5;");
        const rows = try ep.fitRows(a, s, r.beta, r.cov, &.{ 1, 0, zbar }, 1, 1, 12);
        try expectRows(rows, &.{
            .{ -2.6606742998558, 2.503160175562, -1.75, -0.0787570621469 },
            .{ 14.3485928499066, 15.4847404834267, 6.5, 14.9166666666667 },
            .{ 27.3301731577713, 32.4940076331891, 14.75, 29.9120903954802 },
        }, 0);
    }
    // model y=x; effectplot / gridsize=4: Table 20.16 picks FIT.
    {
        const r1 = try model(a, false);
        const s = try parseSrc(a, &d, "effectplot / gridsize=4;");
        try t_.expect(s.plot_type == null);
        try t_.expectEqual(ep.PlotType.fit, ep.defaultType(0, 1).?);
        const rows = try ep.fitRows(a, s, r1.beta, r1.cov, &.{ 1, 0 }, 1, 1, 12);
        try expectRows(rows, &.{
            .{ 2.56262023180378, 4.92455925537571, 1, 3.74358974358975 },
            .{ 10.4814475815845, 11.9031678030309, 4.66666666666667, 11.1923076923077 },
            .{ 17.9301655303025, 19.3518857517488, 8.33333333333333, 18.6410256410256 },
            .{ 24.9087740779576, 27.2707131015296, 12, 26.0897435897436 },
        }, 0);
    }
    try t_.expect(!d.hasErrors());
}

test "STAT-COMMON-024 parser defaults, Table 20.16 and unimplemented options" {
    var arena = std.heap.ArenaAllocator.init(t_.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var d = diag.Diagnostics.init(a);
    const s = try parseSrc(a, &d, "effectplot fit(x=x);");
    try t_.expectEqual(ep.PlotType.fit, s.plot_type.?);
    try t_.expectEqual(@as(?usize, null), s.gridsize);
    try t_.expectEqual(@as(f64, 0.05), s.alpha);
    try t_.expectEqual(@as(f64, 0), s.extend);
    try t_.expectEqual(ep.Stat.mean, s.at_default);
    try t_.expectEqual(@as(usize, 0), s.unimplemented.len);
    try t_.expectEqualStrings("x", s.x[0]);
    // Table 20.16 rows (continuous or binary response).
    try t_.expectEqual(ep.PlotType.interaction, ep.defaultType(1, 0).?);
    try t_.expectEqual(ep.PlotType.interaction, ep.defaultType(2, 0).?);
    try t_.expectEqual(ep.PlotType.contour, ep.defaultType(0, 2).?);
    try t_.expectEqual(ep.PlotType.slicefit, ep.defaultType(1, 1).?);
    try t_.expectEqual(@as(?ep.PlotType, null), ep.defaultType(0, 3));
    // Valid but uncomputed options are reported, never dropped.
    const u = try parseSrc(a, &d, "effectplot fit(x=x) / obs(jitter) cli ilink;");
    try t_.expectEqual(@as(usize, 3), u.unimplemented.len);
    try t_.expectEqualStrings("OBS", u.unimplemented[0]);
    const m = try parseSrc(a, &d, "effectplot fit(x=x) / at(z=1 4);");
    try t_.expectEqual(@as(?f64, null), ep.fixedValue(m, "z", 2, 1, 5));
    const ctr = try parseSrc(a, &d, "effectplot contour(x=x y=z) / gridsize=10;");
    try t_.expectEqual(ep.PlotType.contour, ctr.plot_type.?);
    try t_.expectEqualStrings("z", ctr.y.?);
    try t_.expect(!d.hasErrors());
}

test "STAT-COMMON-024 SAS 9.4 user errors and applicability checks" {
    var arena = std.heap.ArenaAllocator.init(t_.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const cases = [_]struct { []const u8, []const u8 }{
        .{ "effectplot bogus(x=x);", "ERROR 22-322: Syntax error, expecting one of the following: ;, /, BOX, CONTOUR, FIT, INTERACTION, SLICEFIT." },
        .{ "effectplot mosaic(x=x);", "ERROR 76-322: Syntax error, statement will be ignored." },
        .{ "effectplot fit(x=x) / bogus;", "ERROR 202-322: The option or parameter is not recognized and will be ignored." },
        .{ "effectplot fit(x=x z);", "ERROR 79-322: Expecting a *." },
        .{ "effectplot fit(x=x) / gridsize=0;", "The parameter value 0 is less than the minimum allowed value of 2." },
        .{ "effectplot fit(x=x) / gridsize=2.5;", "ERROR 22-322: Expecting an integer constant." },
        .{ "effectplot fit(x=x) / alpha=2;", "The parameter value 2 is not within the required range of 0 and 1." },
    };
    for (cases) |c| {
        var d = diag.Diagnostics.init(a);
        try t_.expectError(error.ParseError, parseSrc(a, &d, c[0]));
        const text = try d.render();
        if (std.mem.indexOf(u8, text, c[1]) == null) {
            std.debug.print("missing '{s}' in: {s}\n", .{ c[1], text });
            return error.TestExpectedEqual;
        }
    }
    const m: ep.Model = .{ .continuous = &.{ "x", "z" } };
    const checks = [_]struct { []const u8, []const u8 }{
        .{ "effectplot fit(x=group);", "The X= variable must be a continuous variable used in the model." },
        .{ "effectplot interaction(x=x);", "Continuous variables are not allowed in the X= option." },
        .{ "effectplot box(x=x) / gridsize=3;", "Continuous variables are not allowed in the X= option." },
    };
    for (checks) |c| {
        var d = diag.Diagnostics.init(a);
        const s = try parseSrc(a, &d, c[0]);
        try t_.expectError(error.ParseError, ep.check(&d, s, m));
        const text = try d.render();
        if (std.mem.indexOf(u8, text, c[1]) == null) {
            std.debug.print("missing '{s}' in: {s}\n", .{ c[1], text });
            return error.TestExpectedEqual;
        }
    }
    var d = diag.Diagnostics.init(a);
    try ep.check(&d, try parseSrc(a, &d, "effectplot fit(x=z);"), m);
    try t_.expect(!d.hasErrors());
}
