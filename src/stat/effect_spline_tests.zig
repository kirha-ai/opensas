//! STAT-COMMON-023 permanent tests: EFFECT SPLINE parsing, defaults,
//! applicability messages, knot placement and design columns.
//! Expected design values are the OUTDESIGN= rows of real SAS 9.4 PROC
//! GLMSELECT runs (`effect sp=spline(...)` on the invented 12-row data below,
//! printed with BEST16.; rows of tiny SAS evaluation noise such as 1.1E-41 or
//! 0.99999999999988 agree within 1e-12) plus independent rational hand checks
//! of S154 Chapter 20 pp.438-443. Nothing here reads tests/STAT15.4-oracle/.
const std = @import("std");
const lex = @import("../lexer.zig");
const diag = @import("../diag.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Value = @import("../value.zig").Value;
const es = @import("effect_spline.zig");
const t_ = std.testing;
const A = std.mem.Allocator;
const nan = std.math.nan(f64);

/// x = 1..12, z, y of the reference fixtures (invented data).
fn sample(a: A, extra: bool) !Dataset {
    var ds = Dataset.init(a, "s");
    for ([_][]const u8{ "x", "z", "y" }) |n| _ = try ds.addColumn(n, .num);
    const z = [_]f64{ 1, 1, 2, 1, 3, 2, 4, 3, 5, 3, 5, 4 };
    const y = [_]f64{ 4, 6, 7, 9, 13, 12, 17, 19, 20, 23, 25, 24 };
    for (0..12) |i| {
        const v = try a.alloc(Value, 3);
        v[0] = .{ .num = @floatFromInt(i + 1) };
        v[1] = .{ .num = z[i] };
        v[2] = .{ .num = y[i] };
        try ds.appendRow(v);
    }
    if (extra) {
        // `data m; set s end=e; output; if e then do; x=40; y=.; output; x=.; y=30; output; end;`
        for ([_][2]f64{ .{ 40, nan }, .{ nan, 30 } }) |r| {
            const v = try a.alloc(Value, 3);
            v[0] = .{ .num = r[0] };
            v[1] = .{ .num = 4 };
            v[2] = .{ .num = r[1] };
            try ds.appendRow(v);
        }
    }
    return ds;
}

fn parseSrc(a: A, d: *diag.Diagnostics, ds: *const Dataset, src: []const u8) !es.Spec {
    const toks = try lex.tokenize(a, src, d);
    return (try es.parse(a, d, ds, &.{}, &.{"earlier"}, toks[1..], 1)) orelse error.TestUnexpectedResult;
}

const Case = struct { case: []const u8, ds: []const u8, src: []const u8, rows: usize, names: []const []const u8, x: []const f64 };
/// Generated from the real-SAS OUTDESIGN= listings (Intercept and y dropped).
const sas_cases = [_]Case{
    .{ .case = "probe2:default", .ds = "s", .src = "effect sp=spline(x);", .rows = 12, .names = &.{ "sp 1", "sp 2", "sp 3", "sp 4", "sp 5", "sp 6", "sp 7" }, .x = &.{ 0.16666666666666, 0.66666666666667, 0.16666666666667, 1.0966836216E-41, 0, 0, 0, 0.04295016278487, 0.55847733533683, 0.39055847733534, 0.00801402454295, 0, 0, 0, 0.00338091660406, 0.33007763586275, 0.60242925118958, 0.06411219634361, 0, 0, 0, 0, 0.12521913348359, 0.65877786125719, 0.21587778612573, 0.00012521913348, 0, 0, 0, 0.02704733283246, 0.50701227147508, 0.45028800400702, 0.01565239168545, 0, 0, 0, 0.00100175306787, 0.27109942399198, 0.63661407463061, 0.09128474830954, 0, 0, 0, 0, 0.09128474830954, 0.63661407463061, 0.27109942399198, 0.00100175306787, 0, 0, 0, 0.01565239168545, 0.45028800400702, 0.50701227147508, 0.02704733283246, 0, 0, 0, 0.00012521913348, 0.21587778612573, 0.65877786125719, 0.12521913348359, 0, 0, 0, 0, 0.06411219634361, 0.60242925118958, 0.33007763586275, 0.00338091660406, 0, 0, 0, 0.00801402454295, 0.39055847733534, 0.55847733533683, 0.04295016278487, 0, 0, 0, 1.1232151533E-41, 0.16666666666667, 0.66666666666667, 0.16666666666666 } },
    .{ .case = "probe2:databoundary", .ds = "s", .src = "effect sp=spline(x / databoundary);", .rows = 12, .names = &.{ "sp 1", "sp 2", "sp 3", "sp 4", "sp 5", "sp 6", "sp 7" }, .x = &.{ 0.99999999999988, 1.2111523905E-13, 2.444816855E-27, 1.0966836216E-41, 0, 0, 0, 0.25770097670921, 0.58001502629603, 0.15426997245181, 0.00801402454295, 0, 0, 0, 0.02028549962434, 0.47483095416978, 0.44077134986227, 0.06411219634361, 0, 0, 0, 0, 0.18782870022539, 0.5961682945154, 0.21587778612573, 0.00012521913348, 0, 0, 0, 0.04057099924868, 0.49348860505885, 0.45028800400702, 0.01565239168545, 0, 0, 0, 0.0015026296018, 0.27059854745805, 0.63661407463061, 0.09128474830954, 0, 0, 0, 0, 0.09128474830954, 0.63661407463061, 0.27059854745805, 0.0015026296018, 0, 0, 0, 0.01565239168545, 0.45028800400702, 0.49348860505885, 0.04057099924868, 0, 0, 0, 0.00012521913348, 0.21587778612573, 0.5961682945154, 0.18782870022539, 0, 0, 0, 0, 0.06411219634361, 0.44077134986227, 0.47483095416978, 0.02028549962434, 0, 0, 0, 0.00801402454295, 0.15426997245181, 0.58001502629603, 0.25770097670921, 0, 0, 0, 1.1232151533E-41, 2.484090393E-27, 1.2208416096E-13, 0.99999999999988 } },
    .{ .case = "probe2:deg0", .ds = "s", .src = "effect sp=spline(x / degree=0);", .rows = 12, .names = &.{ "sp 1", "sp 2", "sp 3", "sp 4" }, .x = &.{ 1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 1 } },
    .{ .case = "probe2:deg1", .ds = "s", .src = "effect sp=spline(x / degree=1);", .rows = 12, .names = &.{ "sp 1", "sp 2", "sp 3", "sp 4", "sp 5" }, .x = &.{ 0.99999999999996, 4.037174635E-14, 0, 0, 0, 0.63636363636361, 0.36363636363639, 0, 0, 0, 0.27272727272726, 0.72727272727274, 0, 0, 0, 0, 0.90909090909091, 0.09090909090909, 0, 0, 0, 0.54545454545455, 0.45454545454545, 0, 0, 0, 0.18181818181818, 0.81818181818182, 0, 0, 0, 0, 0.81818181818182, 0.18181818181818, 0, 0, 0, 0.45454545454545, 0.54545454545455, 0, 0, 0, 0.09090909090909, 0.90909090909091, 0, 0, 0, 0, 0.72727272727274, 0.27272727272726, 0, 0, 0, 0.36363636363639, 0.63636363636361, 0, 0, 0, 4.0694720321E-14, 0.99999999999996 } },
    .{ .case = "probe2:deg2eq2", .ds = "s", .src = "effect sp=spline(x / degree=2 knotmethod=equal(2));", .rows = 12, .names = &.{ "sp 1", "sp 2", "sp 3", "sp 4", "sp 5" }, .x = &.{ 0.49999999999998, 0.50000000000002, 4.5840316032E-28, 0, 0, 0.26446280991735, 0.69834710743802, 0.03719008264463, 0, 0, 0.10330578512396, 0.74793388429751, 0.14876033057852, 0, 0, 0.01652892561983, 0.6487603305785, 0.33471074380166, 0, 0, 0, 0.41322314049586, 0.58264462809918, 0.00413223140496, 0, 0, 0.20247933884297, 0.73140495867769, 0.06611570247934, 0, 0, 0.06611570247934, 0.73140495867769, 0.20247933884297, 0, 0, 0.00413223140496, 0.58264462809918, 0.41322314049586, 0, 0, 0, 0.33471074380166, 0.6487603305785, 0.01652892561983, 0, 0, 0.14876033057852, 0.74793388429751, 0.10330578512396, 0, 0, 0.03719008264463, 0.69834710743802, 0.26446280991735, 0, 0, 4.6576694868E-28, 0.50000000000002, 0.49999999999999 } },
    .{ .case = "probe2:tpf", .ds = "s", .src = "effect sp=spline(x / basis=tpf);", .rows = 12, .names = &.{ "sp 1", "sp 2", "sp 3", "sp 4", "sp 5", "sp 6", "sp 7" }, .x = &.{ 1, 1, 1, 1, 0, 0, 0, 1, 2, 4, 8, 0, 0, 0, 1, 3, 9, 27, 0, 0, 0, 1, 4, 16, 64, 0.015625, 0, 0, 1, 5, 25, 125, 1.953125, 0, 0, 1, 6, 36, 216, 11.390625, 0, 0, 1, 7, 49, 343, 34.328125, 0.125, 0, 1, 8, 64, 512, 76.765625, 3.375, 0, 1, 9, 81, 729, 144.703125, 15.625, 0, 1, 10, 100, 1000, 244.140625, 42.875, 0.421875, 1, 11, 121, 1331, 381.078125, 91.125, 5.359375, 1, 12, 144, 1728, 561.515625, 166.375, 20.796875 } },
    .{ .case = "probe2:tpfnoint", .ds = "s", .src = "effect sp=spline(x / basis=tpf(noint));", .rows = 12, .names = &.{ "sp 1", "sp 2", "sp 3", "sp 4", "sp 5", "sp 6" }, .x = &.{ 1, 1, 1, 0, 0, 0, 2, 4, 8, 0, 0, 0, 3, 9, 27, 0, 0, 0, 4, 16, 64, 0.015625, 0, 0, 5, 25, 125, 1.953125, 0, 0, 6, 36, 216, 11.390625, 0, 0, 7, 49, 343, 34.328125, 0.125, 0, 8, 64, 512, 76.765625, 3.375, 0, 9, 81, 729, 144.703125, 15.625, 0, 10, 100, 1000, 244.140625, 42.875, 0.421875, 11, 121, 1331, 381.078125, 91.125, 5.359375, 12, 144, 1728, 561.515625, 166.375, 20.796875 } },
    .{ .case = "probe2:tpfnopow", .ds = "s", .src = "effect sp=spline(x / basis=tpf(nopowers) degree=2);", .rows = 12, .names = &.{ "sp 1", "sp 2", "sp 3" }, .x = &.{ 0, 0, 0, 0, 0, 0, 0, 0, 0, 0.0625, 0, 0, 1.5625, 0, 0, 5.0625, 0, 0, 10.5625, 0.25, 0, 18.0625, 2.25, 0, 27.5625, 6.25, 0, 39.0625, 12.25, 0.5625, 52.5625, 20.25, 3.0625, 68.0625, 30.25, 7.5625 } },
    .{ .case = "probe2:ncs", .ds = "s", .src = "effect sp=spline(x / naturalcubic);", .rows = 12, .names = &.{ "sp 1", "sp 2", "sp 3" }, .x = &.{ 1, 1, 0, 1, 2, 0, 1, 3, 0, 1, 4, 0.00284090909091, 1, 5, 0.35511363636364, 1, 6, 2.07102272727273, 1, 7, 6.19602272727273, 1, 8, 12.7301136363636, 1, 9, 20.6278409090909, 1, 10, 28.875, 1, 11, 37.125, 1, 12, 45.375 } },
    .{ .case = "probe2:ncs5", .ds = "s", .src = "effect sp=spline(x / naturalcubic knotmethod=equal(5));", .rows = 12, .names = &.{ "sp 1", "sp 2", "sp 3", "sp 4", "sp 5" }, .x = &.{ 1, 1, 0, 0, 0, 1, 2, 0, 0, 0, 1, 3, 0.00063131313131, 0, 0, 1, 4, 0.2165404040404, 0, 0, 1, 5, 1.38699494949495, 0.00673400673401, 0, 1, 6, 4.33017676767677, 0.43097643097643, 0, 1, 7, 9.86426767676768, 2.30976430976431, 0.03409090909091, 1, 8, 18.8074494949495, 6.73400673400674, 0.92045454545455, 1, 9, 31.8162878787879, 14.6329966329966, 4.09974747474748, 1, 10, 47.6685606060606, 25.0572390572391, 9.16792929292929, 1, 11, 64.1666666666667, 36.0555555555556, 14.6666666666667, 1, 12, 80.6666666666667, 47.0555555555556, 20.1666666666667 } },
    .{ .case = "probe2:ncsnoint", .ds = "s", .src = "effect sp=spline(x / naturalcubic basis=tpf(noint));", .rows = 12, .names = &.{ "sp 1", "sp 2" }, .x = &.{ 1, 0, 2, 0, 3, 0, 4, 0.00284090909091, 5, 0.35511363636364, 6, 2.07102272727273, 7, 6.19602272727273, 8, 12.7301136363636, 9, 20.6278409090909, 10, 28.875, 11, 37.125, 12, 45.375 } },
    .{ .case = "probe2:list", .ds = "s", .src = "effect sp=spline(x / knotmethod=list(3 5.5 9));", .rows = 12, .names = &.{ "sp 1", "sp 2", "sp 3", "sp 4", "sp 5", "sp 6", "sp 7" }, .x = &.{ 0.99999999999983, 1.6653345369E-13, 4.108650548E-27, 1.9006326827E-41, 0, 0, 0, 0.12499999999998, 0.6219135802469, 0.23919753086422, 0.01388888888889, 0, 0, 0, 0, 0.30864197530863, 0.58024691358025, 0.11111111111112, 0, 0, 0, 0, 0.06666666666666, 0.59166666666666, 0.33425925925927, 0.00740740740741, 0, 0, 0, 0.00246913580247, 0.3753086419753, 0.56296296296297, 0.05925925925926, 0, 0, 0, 0, 0.16071428571428, 0.64148351648352, 0.19695688926458, 0.00084530853762, 0, 0, 0, 0.04761904761905, 0.53764753764754, 0.39191008421777, 0.02282333051564, 0, 0, 0, 0.00595238095238, 0.34284696784697, 0.54553708399862, 0.10566356720203, 0, 0, 0, 0, 0.15384615384616, 0.55621301775148, 0.28994082840236, 0, 0, 0, 0, 0.04558404558405, 0.36993206223977, 0.54744685513915, 0.03703703703703, 0, 0, 0, 0.00569800569801, 0.12316458470306, 0.57484111330267, 0.29629629629626, 0, 0, 0, 7.9861077404E-42, 1.9267624202E-27, 1.1191048088E-13, 0.99999999999989 } },
    .{ .case = "probe2:lwb", .ds = "s", .src = "effect sp=spline(x / degree=2 knotmethod=listwithboundary(-1 0 3 6 9 13 14));", .rows = 12, .names = &.{ "sp 1", "sp 2", "sp 3", "sp 4", "sp 5", "sp 6" }, .x = &.{ 0.33333333333333, 0.61111111111111, 0.05555555555556, 0, 0, 0, 0.08333333333333, 0.69444444444444, 0.22222222222222, 0, 0, 0, 0, 0.5, 0.5, 0, 0, 0, 0, 0.22222222222222, 0.72222222222222, 0.05555555555556, 0, 0, 0, 0.05555555555556, 0.72222222222222, 0.22222222222222, 0, 0, 0, 0, 0.5, 0.5, 0, 0, 0, 0, 0.22222222222222, 0.73015873015873, 0.04761904761905, 0, 0, 0, 0.05555555555556, 0.75396825396825, 0.19047619047619, 0, 0, 0, 0, 0.57142857142857, 0.42857142857143, 0, 0, 0, 0, 0.32142857142857, 0.62857142857143, 0.05, 0, 0, 0, 0.14285714285714, 0.65714285714286, 0.2, 0, 0, 0, 0.03571428571429, 0.51428571428571, 0.45 } },
    .{ .case = "probe2:rangefr", .ds = "s", .src = "effect sp=spline(x / degree=1 knotmethod=rangefractions(.1 .5 .75));", .rows = 12, .names = &.{ "sp 1", "sp 2", "sp 3", "sp 4", "sp 5" }, .x = &.{ 0.9999999999999, 1.0092936588E-13, 0, 0, 0, 0.09090909090908, 0.90909090909092, 0, 0, 0, 0, 0.79545454545455, 0.20454545454545, 0, 0, 0, 0.56818181818182, 0.43181818181818, 0, 0, 0, 0.34090909090909, 0.65909090909091, 0, 0, 0, 0.11363636363636, 0.88636363636364, 0, 0, 0, 0, 0.81818181818182, 0.18181818181818, 0, 0, 0, 0.45454545454545, 0.54545454545455, 0, 0, 0, 0.09090909090909, 0.90909090909091, 0, 0, 0, 0, 0.72727272727274, 0.27272727272726, 0, 0, 0, 0.36363636363639, 0.63636363636361, 0, 0, 0, 4.0694720321E-14, 0.99999999999996 } },
    .{ .case = "probe2:pct", .ds = "s", .src = "effect sp=spline(x / degree=1 knotmethod=percentiles(3));", .rows = 12, .names = &.{ "sp 1", "sp 2", "sp 3", "sp 4", "sp 5" }, .x = &.{ 0.99999999999996, 4.4408920985E-14, 0, 0, 0, 0.59999999999997, 0.40000000000003, 0, 0, 0, 0.19999999999999, 0.80000000000001, 0, 0, 0, 0, 0.83333333333333, 0.16666666666667, 0, 0, 0, 0.5, 0.5, 0, 0, 0, 0.16666666666667, 0.83333333333333, 0, 0, 0, 0, 0.83333333333333, 0.16666666666667, 0, 0, 0, 0.5, 0.5, 0, 0, 0, 0.16666666666667, 0.83333333333333, 0, 0, 0, 0, 0.80000000000001, 0.19999999999999, 0, 0, 0, 0.40000000000003, 0.59999999999997, 0, 0, 0, 4.4764192353E-14, 0.99999999999996 } },
    .{ .case = "probe2:pctlist", .ds = "s", .src = "effect sp=spline(x / degree=1 knotmethod=percentilelist(10 50 90));", .rows = 12, .names = &.{ "sp 1", "sp 2", "sp 3", "sp 4", "sp 5" }, .x = &.{ 0.99999999999989, 1.1102230246E-13, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0.77777777777778, 0.22222222222222, 0, 0, 0, 0.55555555555556, 0.44444444444444, 0, 0, 0, 0.33333333333333, 0.66666666666667, 0, 0, 0, 0.11111111111111, 0.88888888888889, 0, 0, 0, 0, 0.88888888888889, 0.11111111111111, 0, 0, 0, 0.66666666666667, 0.33333333333333, 0, 0, 0, 0.44444444444444, 0.55555555555556, 0, 0, 0, 0.22222222222222, 0.77777777777778, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1.1191048088E-13, 0.99999999999989 } },
    .{ .case = "probe2:kminmax", .ds = "s", .src = "effect sp=spline(x / knotmin=-5 knotmax=20);", .rows = 12, .names = &.{ "sp 1", "sp 2", "sp 3", "sp 4", "sp 5", "sp 6", "sp 7" }, .x = &.{ 0.1503105590062, 0.66554621848739, 0.1841432225064, 1.0966836216E-41, 0, 0, 0, 0.03873517786561, 0.54681575109382, 0.40643504649762, 0.00801402454295, 0, 0, 0, 0.00304912478826, 0.32074449614556, 0.61209418272258, 0.06411219634361, 0, 0, 0, 0, 0.1215362177929, 0.66246077694789, 0.21587778612573, 0.00012521913348, 0, 0, 0, 0.02625182304327, 0.50780778126427, 0.45028800400702, 0.01565239168545, 0, 0, 0, 0.00097228974234, 0.27112888731751, 0.63661407463061, 0.09128474830954, 0, 0, 0, 0, 0.09128474830954, 0.63661407463061, 0.27123123360618, 0.00086994345368, 0, 0, 0, 0.01565239168545, 0.45028800400702, 0.51057113105829, 0.02348847324924, 0, 0, 0, 0.00012521913348, 0.21587778612573, 0.67525406303135, 0.10874293170944, 0, 0, 0, 0, 0.06411219634361, 0.64576166185562, 0.28801197689591, 0.00211416490486, 0, 0, 0, 0.00801402454295, 0.46278648453508, 0.50234176638983, 0.02685772453214, 0, 0, 0, 1.1232151533E-41, 0.24951267056531, 0.64626682986536, 0.10422049956933 } },
    .{ .case = "probe2:rep", .ds = "s", .src = "effect sp=spline(x / degree=2 knotmethod=list(4 4 8));", .rows = 12, .names = &.{ "sp 1", "sp 2", "sp 3", "sp 4", "sp 5", "sp 6" }, .x = &.{ 0.99999999999993, 7.4014868308E-14, 1.3695501827E-27, 0, 0, 0, 0.44444444444441, 0.44444444444446, 0.11111111111113, 0, 0, 0, 0.1111111111111, 0.44444444444444, 0.44444444444446, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0.5625, 0.40625, 0.03125, 0, 0, 0, 0.25, 0.625, 0.125, 0, 0, 0, 0.0625, 0.65625, 0.28125, 0, 0, 0, 0, 0.50000000000001, 0.49999999999999, 0, 0, 0, 0, 0.28125000000001, 0.65624999999999, 0.0625, 0, 0, 0, 0.12500000000001, 0.62500000000001, 0.24999999999999, 0, 0, 0, 0.03125000000001, 0.40625000000003, 0.56249999999997, 0, 0, 0, 3.913736166E-28, 5.5955240441E-14, 0.99999999999994 } },
    .{ .case = "probe2:twovar", .ds = "s", .src = "effect sp=spline(x z / degree=1 knotmethod=equal(1) details);", .rows = 3, .names = &.{ "sp x:1", "sp x:2", "sp x:3", "sp z:1", "sp z:2", "sp z:3" }, .x = &.{ 0.99999999999998, 2.0185873175E-14, 0, 0.99999999999994, 5.5511151231E-14, 0, 0.8181818181818, 0.1818181818182, 0, 0.99999999999994, 5.5511151231E-14, 0, 0.63636363636362, 0.36363636363638, 0, 0.49999999999997, 0.50000000000003, 0 } },
    .{ .case = "probe2:separate", .ds = "s", .src = "effect sp=spline(x z / separate degree=1 knotmethod=equal(1));", .rows = 12, .names = &.{ "sp_x 1", "sp_x 2", "sp_x 3", "sp_z 1", "sp_z 2", "sp_z 3" }, .x = &.{ 0.99999999999998, 2.0185873175E-14, 0, 0.99999999999994, 5.5511151231E-14, 0, 0.8181818181818, 0.1818181818182, 0, 0.99999999999994, 5.5511151231E-14, 0, 0.63636363636362, 0.36363636363638, 0, 0.49999999999997, 0.50000000000003, 0, 0.45454545454545, 0.54545454545455, 0, 0.99999999999994, 5.5511151231E-14, 0, 0.27272727272727, 0.72727272727273, 0, 0, 1, 0, 0.09090909090909, 0.90909090909091, 0, 0.49999999999997, 0.50000000000003, 0, 0, 0.90909090909091, 0.09090909090909, 0, 0.50000000000003, 0.49999999999997, 0, 0.72727272727273, 0.27272727272727, 0, 1, 0, 0, 0.54545454545455, 0.45454545454545, 0, 5.5511151231E-14, 0.99999999999994, 0, 0.36363636363638, 0.63636363636362, 0, 1, 0, 0, 0.1818181818182, 0.8181818181818, 0, 5.5511151231E-14, 0.99999999999994, 0, 2.034736016E-14, 0.99999999999998, 0, 0.50000000000003, 0.49999999999997 } },
    .{ .case = "probe2:split", .ds = "s", .src = "effect sp=spline(x / split degree=1 knotmethod=equal(1));", .rows = 12, .names = &.{ "sp:1", "sp:2", "sp:3" }, .x = &.{ 0.99999999999998, 2.0185873175E-14, 0, 0.8181818181818, 0.1818181818182, 0, 0.63636363636362, 0.36363636363638, 0, 0.45454545454545, 0.54545454545455, 0, 0.27272727272727, 0.72727272727273, 0, 0.09090909090909, 0.90909090909091, 0, 0, 0.90909090909091, 0.09090909090909, 0, 0.72727272727273, 0.27272727272727, 0, 0.54545454545455, 0.45454545454545, 0, 0.36363636363638, 0.63636363636362, 0, 0.1818181818182, 0.8181818181818, 0, 2.034736016E-14, 0.99999999999998 } },
    .{ .case = "probe2:eq0", .ds = "s", .src = "effect sp=spline(x / knotmethod=equal(0) degree=2);", .rows = 12, .names = &.{ "sp 1", "sp 2", "sp 3" }, .x = &.{ 0.5, 0.5, 5.093368448E-29, 0.41322314049587, 0.58264462809917, 0.00413223140496, 0.33471074380165, 0.64876033057851, 0.01652892561984, 0.26446280991736, 0.69834710743801, 0.03719008264463, 0.20247933884298, 0.73140495867768, 0.06611570247934, 0.14876033057851, 0.74793388429752, 0.10330578512397, 0.10330578512397, 0.74793388429752, 0.14876033057851, 0.06611570247934, 0.73140495867768, 0.20247933884298, 0.03719008264463, 0.69834710743801, 0.26446280991736, 0.01652892561984, 0.64876033057851, 0.33471074380165, 0.00413223140496, 0.58264462809917, 0.41322314049587, 5.1751883187E-29, 0.5, 0.5 } },
    .{ .case = "probe3:split2", .ds = "s", .src = "effect sp=spline(x z / split degree=1 knotmethod=equal(1));", .rows = 4, .names = &.{ "sp_x:1", "sp_x:2", "sp_x:3", "sp_z:1", "sp_z:2", "sp_z:3" }, .x = &.{ 0.99999999999998, 2.0185873175E-14, 0, 0.99999999999994, 5.5511151231E-14, 0, 0.8181818181818, 0.1818181818182, 0, 0.99999999999994, 5.5511151231E-14, 0, 0.63636363636362, 0.36363636363638, 0, 0.49999999999997, 0.50000000000003, 0, 0.45454545454545, 0.54545454545455, 0, 0.99999999999994, 5.5511151231E-14, 0 } },
    .{ .case = "probe3:sep1", .ds = "s", .src = "effect sp=spline(x / separate degree=1 knotmethod=equal(1));", .rows = 4, .names = &.{ "sp 1", "sp 2", "sp 3" }, .x = &.{ 0.99999999999998, 2.0185873175E-14, 0, 0.8181818181818, 0.1818181818182, 0, 0.63636363636362, 0.36363636363638, 0, 0.45454545454545, 0.54545454545455, 0 } },
    .{ .case = "probe3:tpfdb", .ds = "s", .src = "effect sp=spline(x / basis=tpf databoundary degree=1);", .rows = 4, .names = &.{ "sp 1", "sp 2", "sp 3", "sp 4", "sp 5" }, .x = &.{ 1, 1, 0, 0, 0, 1, 2, 0, 0, 0, 1, 3, 0, 0, 0, 1, 4, 0.25, 0, 0 } },
    .{ .case = "probe3:kmindb", .ds = "s", .src = "effect sp=spline(x / knotmin=-5 databoundary degree=1);", .rows = 4, .names = &.{ "sp 1", "sp 2", "sp 3", "sp 4", "sp 5" }, .x = &.{ 0.99999999999996, 4.037174635E-14, 0, 0, 0, 0.63636363636361, 0.36363636363639, 0, 0, 0, 0.27272727272726, 0.72727272727274, 0, 0, 0, 0, 0.90909090909091, 0.09090909090909, 0, 0 } },
    .{ .case = "probe3:kmin1", .ds = "s", .src = "effect sp=spline(x / knotmin=-5 degree=1);", .rows = 4, .names = &.{ "sp 1", "sp 2", "sp 3", "sp 4", "sp 5" }, .x = &.{ 0.31428571428571, 0.68571428571429, 0, 0, 0, 0.2, 0.8, 0, 0, 0, 0.08571428571429, 0.91428571428571, 0, 0, 0, 0, 0.90909090909091, 0.09090909090909, 0, 0 } },
    .{ .case = "probe3:kminlist", .ds = "s", .src = "effect sp=spline(x / knotmin=-5 knotmax=20 degree=2 knotmethod=list(5));", .rows = 4, .names = &.{ "sp 1", "sp 2", "sp 3", "sp 4" }, .x = &.{ 0.39999999999999, 0.60000000000001, 2.8013526464E-28, 0, 0.22499999999999, 0.75227272727273, 0.02272727272728, 0, 0.1, 0.80909090909091, 0.0909090909091, 0, 0.025, 0.77045454545454, 0.20454545454546, 0 } },
    .{ .case = "probe3:kminin", .ds = "s", .src = "effect sp=spline(x / knotmin=3 degree=2);", .rows = 4, .names = &.{ "sp 1", "sp 2", "sp 3", "sp 4", "sp 5", "sp 6" }, .x = &.{ 0.49999999999998, 0.50000000000002, 8.1493895167E-28, 0, 0, 0, 0.20247933884297, 0.73140495867768, 0.06611570247935, 0, 0, 0, 0.03719008264463, 0.698347107438, 0.26446280991737, 0, 0, 0, 0, 0.41322314049586, 0.58264462809918, 0.00413223140496, 0, 0 } },
    .{ .case = "probe3:ncsms", .ds = "s", .src = "effect sp=spline(x / naturalcubic knotmethod=multiscale);", .rows = 4, .names = &.{ "sp 1", "sp 2", "sp 3" }, .x = &.{ 1, 1, 0, 1, 2, 0, 1, 3, 0, 1, 4, 0.00284090909091 } },
    .{ .case = "probe3:tpfms", .ds = "s", .src = "effect sp=spline(x / basis=tpf knotmethod=multiscale(endscale=1) degree=1);", .rows = 4, .names = &.{ "sp 1", "sp 2", "sp 3", "sp 4", "sp 5" }, .x = &.{ 1, 1, 0, 0, 0, 1, 2, 0, 0, 0, 1, 3, 0, 0, 0, 1, 4, 0.25, 0, 0 } },
    .{ .case = "probe3:missing", .ds = "m", .src = "effect sp=spline(x / degree=1 knotmethod=equal(1) details);", .rows = 4, .names = &.{ "sp 1", "sp 2", "sp 3" }, .x = &.{ 0.99999999999999, 5.6934514083E-15, 0, 0.94871794871794, 0.05128205128206, 0, 0.89743589743589, 0.10256410256411, 0, 0.84615384615384, 0.15384615384616, 0 } },
    .{ .case = "probe3:unsorted", .ds = "s", .src = "effect sp=spline(x / degree=1 knotmethod=list(9 3));", .rows = 4, .names = &.{ "sp 1", "sp 2", "sp 3", "sp 4" }, .x = &.{ 0.99999999999994, 5.5511151231E-14, 0, 0, 0.49999999999997, 0.50000000000003, 0, 0, 0, 1, 0, 0, 0, 0.83333333333333, 0.16666666666667, 0 } },
    .{ .case = "probe3:reptoo", .ds = "s", .src = "effect sp=spline(x / degree=1 knotmethod=list(4 4 4));", .rows = 4, .names = &.{ "sp 1", "sp 2", "sp 3", "sp 4" }, .x = &.{ 0.99999999999996, 3.7007434154E-14, 0, 0, 0.66666666666664, 0.33333333333336, 0, 0, 0.33333333333332, 0.66666666666668, 0, 0, 0, 0, 1, 0 } },
    .{ .case = "probe3:ncslist", .ds = "s", .src = "effect sp=spline(x / naturalcubic knotmethod=list(2 5 8 11) details);", .rows = 4, .names = &.{ "sp 1", "sp 2", "sp 3", "sp 4" }, .x = &.{ 1, 1, 0, 0, 1, 2, 0, 0, 1, 3, 0.11111111111111, 0, 1, 4, 0.88888888888889, 0 } },
    .{ .case = "probe3:tpfrep", .ds = "s", .src = "effect sp=spline(x / basis=tpf degree=2 knotmethod=list(4 4 8));", .rows = 4, .names = &.{ "sp 1", "sp 2", "sp 3", "sp 4", "sp 5", "sp 6" }, .x = &.{ 1, 1, 1, 0, 0, 0, 1, 2, 4, 0, 0, 0, 1, 3, 9, 0, 0, 0, 1, 4, 16, 0, 0, 0 } },
    .{ .case = "probe3:deg0db", .ds = "s", .src = "effect sp=spline(x / degree=0 databoundary knotmethod=equal(1));", .rows = 4, .names = &.{ "sp 1", "sp 2" }, .x = &.{ 1, 0, 1, 0, 1, 0, 1, 0 } },
    .{ .case = "probe3:outside", .ds = "s", .src = "effect sp=spline(x / degree=1 knotmethod=listwithboundary(3 6 9));", .rows = 4, .names = &.{ "sp 1", "sp 2", "sp 3" }, .x = &.{ 1, 0, 0, 1, 0, 0, 1, 0, 0, 0.66666666666667, 0.33333333333333, 0 } },
    .{ .case = "probe3:knotmax0", .ds = "s", .src = "effect sp=spline(x / degree=1 knotmax=5);", .rows = 4, .names = &.{ "sp 1", "sp 2", "sp 3", "sp 4", "sp 5" }, .x = &.{ 0.99999999999996, 4.037174635E-14, 0, 0, 0, 0.63636363636361, 0.36363636363639, 0, 0, 0, 0.27272727272726, 0.72727272727274, 0, 0, 0, 0, 0.90909090909091, 0.09090909090909, 0, 0 } },
    .{ .case = "probe3:dup", .ds = "s", .src = "effect sp=spline(x / degree=1 degree=2);", .rows = 4, .names = &.{ "sp 1", "sp 2", "sp 3", "sp 4", "sp 5", "sp 6" }, .x = &.{ 0.49999999999998, 0.50000000000002, 8.1493895167E-28, 0, 0, 0, 0.20247933884297, 0.73140495867768, 0.06611570247935, 0, 0, 0, 0.03719008264463, 0.698347107438, 0.26446280991737, 0, 0, 0, 0, 0.41322314049586, 0.58264462809918, 0.00413223140496, 0, 0 } },
    .{ .case = "probe4:outside", .ds = "s", .src = "effect sp=spline(x / degree=2 knotmethod=listwithboundary(2 3 6 9 10));", .rows = 12, .names = &.{ "sp 1", "sp 2", "sp 3", "sp 4" }, .x = &.{ 0.75, 0.25, 0, 0, 0.75, 0.25, 0, 0, 0.75, 0.25, 0, 0, 0.33333333333333, 0.61111111111111, 0.05555555555556, 0, 0.08333333333333, 0.69444444444444, 0.22222222222222, 0, 0, 0.5, 0.5, 0, 0, 0.22222222222222, 0.69444444444444, 0.08333333333333, 0, 0.05555555555556, 0.61111111111111, 0.33333333333333, 0, 0, 0.25, 0.75, 0, 0, 0.25, 0.75, 0, 0, 0.25, 0.75, 0, 0, 0.25, 0.75 } },
    .{ .case = "probe4:tpfout", .ds = "s", .src = "effect sp=spline(x / basis=tpf degree=1 knotmethod=listwithboundary(3 6 9));", .rows = 2, .names = &.{ "sp 1", "sp 2", "sp 3", "sp 4", "sp 5" }, .x = &.{ 1, 1, 0, 0, 0, 1, 2, 0, 0, 0 } },
};

test "STAT-COMMON-023 design columns match real SAS OUTDESIGN for every basis and knot method" {
    var arena = std.heap.ArenaAllocator.init(t_.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const s = try sample(a, false);
    const m = try sample(a, true);
    for (sas_cases) |c| {
        var d = diag.Diagnostics.init(a);
        const ds = if (std.mem.eql(u8, c.ds, "m")) &m else &s;
        const spec = try parseSrc(a, &d, ds, c.src);
        const r = try es.build(a, &d, ds, ds.rows.items, spec.name, spec.spline, 1);
        const b = r.built;
        if (b.p != c.names.len) {
            std.debug.print("{s}: {d} columns, SAS {d}\n", .{ c.case, b.p, c.names.len });
            return error.TestExpectedEqual;
        }
        for (c.names, b.names) |w, g| t_.expectEqualStrings(w, g) catch |e| {
            std.debug.print("{s}\n", .{c.case});
            return e;
        };
        for (0..c.rows) |row| for (0..b.p) |col| {
            const w = c.x[row * b.p + col];
            const g = b.at(row, col);
            if (!(@abs(w - g) <= 1e-12 * @max(1, @abs(w)))) {
                std.debug.print("{s} row {d} col {d}: got {d}, SAS {d}\n", .{ c.case, row + 1, col + 1, g, w });
                return error.TestExpectedEqual;
            }
        };
    }
}

test "STAT-COMMON-023 knot tables match the real SAS DETAILS listings" {
    var arena = std.heap.ArenaAllocator.init(t_.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const s = try sample(a, false);
    const m = try sample(a, true);
    const K = struct { src: []const u8, left: []const f64, internal: []const f64, right: []const f64, missing: bool = false };
    const want = [_]K{
        // Default: 3 equal knots, boundary knots continue the spacing 2.75.
        .{ .src = "effect sp=spline(x);", .left = &.{ -4.5, -1.75, 1 }, .internal = &.{ 3.75, 6.5, 9.25 }, .right = &.{ 12, 14.75, 17.5 } },
        .{ .src = "effect sp=spline(x / databoundary);", .left = &.{ 1, 1, 1 }, .internal = &.{ 3.75, 6.5, 9.25 }, .right = &.{ 12, 12, 12 } },
        .{ .src = "effect sp=spline(x / degree=0);", .left = &.{}, .internal = &.{ 3.75, 6.5, 9.25 }, .right = &.{12} },
        .{ .src = "effect sp=spline(x / degree=1);", .left = &.{1}, .internal = &.{ 3.75, 6.5, 9.25 }, .right = &.{12} },
        .{ .src = "effect sp=spline(x / degree=2 knotmethod=equal(2));", .left = &.{ 1 - 11.0 / 3.0, 1 }, .internal = &.{ 1 + 11.0 / 3.0, 1 + 22.0 / 3.0 }, .right = &.{ 12, 12 + 11.0 / 3.0 } },
        .{ .src = "effect sp=spline(x / knotmethod=list(3 5.5 9));", .left = &.{ 1, 1, 1 }, .internal = &.{ 3, 5.5, 9 }, .right = &.{ 12, 12, 12 } },
        .{ .src = "effect sp=spline(x / degree=2 knotmethod=listwithboundary(-1 0 3 6 9 13 14));", .left = &.{ -1, 0 }, .internal = &.{ 3, 6, 9 }, .right = &.{ 13, 14 } },
        .{ .src = "effect sp=spline(x / degree=1 knotmethod=rangefractions(.1 .5 .75));", .left = &.{1}, .internal = &.{ 2.1, 6.5, 9.25 }, .right = &.{12} },
        .{ .src = "effect sp=spline(x / degree=1 knotmethod=percentiles(3));", .left = &.{1}, .internal = &.{ 3.5, 6.5, 9.5 }, .right = &.{12} },
        .{ .src = "effect sp=spline(x / degree=1 knotmethod=percentilelist(10 50 90));", .left = &.{1}, .internal = &.{ 2, 6.5, 11 }, .right = &.{12} },
        .{ .src = "effect sp=spline(x / knotmin=-5 knotmax=20);", .left = &.{ -5, -2, 1 }, .internal = &.{ 3.75, 6.5, 9.25 }, .right = &.{ 12, 16, 20 } },
        .{ .src = "effect sp=spline(x / degree=2 knotmethod=list(4 4 8));", .left = &.{ 1, 1 }, .internal = &.{ 4, 4, 8 }, .right = &.{ 12, 12 } },
        .{ .src = "effect sp=spline(x / basis=tpf);", .left = &.{}, .internal = &.{ 3.75, 6.5, 9.25 }, .right = &.{} },
        .{ .src = "effect sp=spline(x / naturalcubic knotmethod=equal(5));", .left = &.{}, .internal = &.{ 1 + 11.0 / 6.0, 1 + 22.0 / 6.0, 6.5, 1 + 44.0 / 6.0, 1 + 55.0 / 6.0 }, .right = &.{} },
        // PERCENTILELIST(0 50) and (1 99): SAS knots 1, 6.5 and 1, 12 (PCTLDEF=5).
        .{ .src = "effect sp=spline(x / degree=1 knotmethod=percentilelist(0 50));", .left = &.{1}, .internal = &.{ 1, 6.5 }, .right = &.{12} },
        .{ .src = "effect sp=spline(x / degree=1 knotmethod=percentilelist(1 99));", .left = &.{1}, .internal = &.{ 1, 12 }, .right = &.{12} },
        // Knots use every row with a nonmissing x, including x=40 whose y is missing.
        .{ .src = "effect sp=spline(x / degree=1 knotmethod=equal(1));", .left = &.{1}, .internal = &.{20.5}, .right = &.{40}, .missing = true },
    };
    for (want) |w| {
        var d = diag.Diagnostics.init(a);
        const ds = if (w.missing) &m else &s;
        const spec = try parseSrc(a, &d, ds, w.src);
        const ks = try es.knots(a, &d, ds, ds.rows.items, spec.name, spec.spline, 1);
        try t_.expectEqual(@as(usize, 1), ks.len);
        for ([_][2][]const f64{ .{ w.left, ks[0].left }, .{ w.internal, ks[0].internal }, .{ w.right, ks[0].right } }) |pair| {
            try t_.expectEqual(pair[0].len, pair[1].len);
            for (pair[0], pair[1]) |x, y| try t_.expectApproxEqAbs(x, y, 1e-12);
        }
    }
    // MULTISCALE(STARTSCALE=1 ENDSCALE=2): scale i has 2^i equal internal knots.
    var d = diag.Diagnostics.init(a);
    const spec = try parseSrc(a, &d, &s, "effect sp=spline(x / knotmethod=multiscale(startscale=1 endscale=2) degree=1);");
    const r = try es.build(a, &d, &s, s.rows.items, spec.name, spec.spline, 1);
    try t_.expectEqual(@as(usize, 2), r.knots.len);
    try t_.expectEqual(@as(?usize, 1), r.knots[0].scale);
    try t_.expectApproxEqAbs(1 + 11.0 / 3.0, r.knots[0].internal[0], 1e-12);
    try t_.expectEqual(@as(usize, 4), r.knots[1].internal.len);
    try t_.expectApproxEqAbs(3.2, r.knots[1].internal[0], 1e-12);
    // SAS: 3 effects, 11 parameters = Intercept + 4 (sp_S1) + 6 (sp_S2).
    try t_.expectEqual(@as(usize, 10), r.built.p);
    try t_.expectEqualStrings("sp_S1 1", r.built.names[0]);
    try t_.expectEqualStrings("sp_S2 6", r.built.names[9]);
    try t_.expectEqualStrings("sp_S2", r.built.effects[9]);
    // SAS row 2 (x=2): sp_S1 1..2 = 0.72727272727271, 0.27272727272729; sp_S2 1..2 = 0.54545454545452, 0.45454545454548.
    for ([_]f64{ 8.0 / 11.0, 3.0 / 11.0, 0, 0, 6.0 / 11.0, 5.0 / 11.0, 0, 0, 0, 0 }, 0..) |w, c| try t_.expectApproxEqAbs(w, r.built.at(1, c), 1e-12);
    const two = try parseSrc(a, &d, &s, "effect sp=spline(x z / knotmethod=multiscale(endscale=1) degree=1);");
    const r2 = try es.build(a, &d, &s, s.rows.items, two.name, two.spline, 1);
    // SAS: 5 effects, 15 parameters: sp_x_S0 (3), sp_x_S1 (4), sp_z_S0 (3), sp_z_S1 (4).
    try t_.expectEqual(@as(usize, 14), r2.built.p);
    try t_.expectEqualStrings("sp_x_S0 1", r2.built.names[0]);
    try t_.expectEqualStrings("sp_x_S1 4", r2.built.names[6]);
    try t_.expectEqualStrings("sp_z_S0 1", r2.built.names[7]);
    try t_.expectEqualStrings("sp_z_S1", r2.built.effects[13]);
    // SAS row 3 (x=3, z=2): sp_z_S1 1..2 = 0.24999999999998, 0.75000000000002.
    try t_.expectApproxEqAbs(0.25, r2.built.at(2, 10), 1e-12);
    try t_.expectApproxEqAbs(0.75, r2.built.at(2, 11), 1e-12);
    try t_.expectEqual(@as(usize, 0), d.count());
}

test "STAT-COMMON-023 natural cubic basis and least-squares fit: independent rational hand check" {
    // HTF (2001) natural cubic basis N1=1, N2=x, N3=d1-d2 with
    // d_k=((x-k_k)^3_+ - (x-k_3)^3_+)/(k_3-k_k), knots 15/4, 13/2, 37/4.
    // At x=10: d1 = (6.25^3 - 0.75^3)/5.5 = 44.3181818..., d2 = (3.5^3 - 0.75^3)/2.75 = 15.4375
    // -> 28.875 (the SAS OUTDESIGN value). Exact least squares on the reference
    // data (Fraction arithmetic) gives b = 1.28696443432802, 2.15644629062547,
    // -0.0302976385835011 and SSE 14.3085865355603: the reference listing's
    // 1.286964 / 2.156446 / -0.030298 and Error SS 14.30859.
    var arena = std.heap.ArenaAllocator.init(t_.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const s = try sample(a, false);
    var d = diag.Diagnostics.init(a);
    const spec = try parseSrc(a, &d, &s, "effect smooth=spline(x / naturalcubic);");
    try t_.expectEqual(es.Basis.naturalcubic, spec.spline.basis);
    const b = (try es.build(a, &d, &s, s.rows.items, spec.name, spec.spline, 1)).built;
    try t_.expectEqual(@as(usize, 3), b.p);
    try t_.expectApproxEqAbs(28.875, b.at(9, 2), 1e-12);
    // Normal equations of y on [1, x, N3] (column 1 duplicates the intercept).
    var xtx = [_]f64{0} ** 9;
    var xty = [_]f64{0} ** 3;
    for (s.rows.items, 0..) |row, r| for (0..3) |i| {
        xty[i] += b.at(r, i) * row[2].num;
        for (0..3) |j| xtx[i * 3 + j] += b.at(r, i) * b.at(r, j);
    };
    // Gauss-Jordan 3x3.
    var aug: [3][4]f64 = undefined;
    for (0..3) |i| {
        for (0..3) |j| aug[i][j] = xtx[i * 3 + j];
        aug[i][3] = xty[i];
    }
    for (0..3) |c| {
        for (0..3) |r| if (r != c) {
            const f = aug[r][c] / aug[c][c];
            for (0..4) |j| aug[r][j] -= f * aug[c][j];
        };
    }
    const beta = [_]f64{ aug[0][3] / aug[0][0], aug[1][3] / aug[1][1], aug[2][3] / aug[2][2] };
    try t_.expectApproxEqAbs(1.28696443432802, beta[0], 1e-9);
    try t_.expectApproxEqAbs(2.15644629062547, beta[1], 1e-9);
    try t_.expectApproxEqAbs(-0.0302976385835011, beta[2], 1e-9);
    var sse: f64 = 0;
    for (s.rows.items, 0..) |row, r| {
        var e = row[2].num;
        for (0..3) |i| e -= beta[i] * b.at(r, i);
        sse += e * e;
    }
    try t_.expectApproxEqAbs(14.3085865355603, sse, 1e-8);
}

test "STAT-COMMON-023 defaults, missing values and last-value-wins options" {
    var arena = std.heap.ArenaAllocator.init(t_.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const s = try sample(a, false);
    const m = try sample(a, true);
    var d = diag.Diagnostics.init(a);
    const def = (try parseSrc(a, &d, &s, "effect sp=spline(x);")).spline;
    try t_.expectEqual(es.Basis.bspline, def.basis);
    try t_.expectEqual(@as(usize, 3), def.degree);
    try t_.expectEqual(@as(usize, 3), def.method.equal);
    try t_.expect(!def.databoundary and !def.details and !def.separate and !def.split and !def.noint and !def.nopowers);
    try t_.expect(def.knotmin == null and def.knotmax == null);
    // Default: seven columns per variable (p.434).
    const two = try parseSrc(a, &d, &s, "effect sp=spline(x z);");
    try t_.expectEqual(@as(usize, 14), (try es.build(a, &d, &s, s.rows.items, two.name, two.spline, 1)).built.p);
    // Real SAS: DEGREE=1 DEGREE=2 builds the DEGREE=2 basis.
    try t_.expectEqual(@as(usize, 2), (try parseSrc(a, &d, &s, "effect sp=spline(x / degree=1 degree=2);")).spline.degree);
    try t_.expectEqual(@as(usize, 3), (try parseSrc(a, &d, &s, "effect sp=spline(x / knotmethod=equal);")).spline.method.equal);
    const pl = (try parseSrc(a, &d, &s, "effect spl=spline(x / knotmethod=percentilelist(5 to 95 by 22.5));")).spline;
    try t_.expectEqualSlices(f64, &.{ 5, 27.5, 50, 72.5, 95 }, pl.method.percentilelist);
    // A row with a missing x has missing columns.
    const ms = try parseSrc(a, &d, &m, "effect sp=spline(x / degree=1 knotmethod=equal(1));");
    const b = (try es.build(a, &d, &m, m.rows.items, ms.name, ms.spline, 1)).built;
    for (0..b.p) |c| try t_.expect(std.math.isNan(b.at(13, c)));
    try t_.expectApproxEqAbs(1, b.at(12, 2), 1e-12); // x=40 is the right extreme
    try t_.expectEqual(@as(usize, 0), d.count());
    // percentile helper, PCTLDEF=5.
    const xs = [_]f64{ 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12 };
    try t_.expectEqual(@as(f64, 3.5), es.percentile(&xs, 25));
    try t_.expectEqual(@as(f64, 2), es.percentile(&xs, 10));
    try t_.expectEqual(@as(f64, 1), es.percentile(&xs, 0));
    try t_.expectEqual(@as(f64, 12), es.percentile(&xs, 100));
}

fn rendered(d: *diag.Diagnostics) ![]const u8 {
    return d.render();
}
fn expectIn(text: []const u8, needle: []const u8) !void {
    if (std.mem.indexOf(u8, text, needle) == null) {
        std.debug.print("missing '{s}' in: {s}\n", .{ needle, text });
        return error.TestExpectedEqual;
    }
}

test "STAT-COMMON-023 applicability: SAS warnings, user errors (class 1) and loud gaps (class 2)" {
    var arena = std.heap.ArenaAllocator.init(t_.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var s = try sample(a, false);
    // Warnings with the real SAS 9.4 log texts; the option is then ignored.
    const warns = [_]struct { []const u8, []const u8 }{
        .{ "effect sp=spline(x / naturalcubic degree=2);", "The DEGREE=option in the EFFECT sp = SPLINE statement is ignored when you also specify the NATURALCUBIC option." },
        .{ "effect sp=spline(x / naturalcubic basis=bspline);", "The BASIS=BSPLINE option in the EFFECT sp = SPLINE statement is ignored when you also specify the NATURALCUBIC option." },
        .{ "effect sp=spline(x / naturalcubic databoundary);", "Spline EFFECT statement option DATABOUNDARY is ignored when BASIS=TPF is specified." },
        .{ "effect sp=spline(x / basis=tpf databoundary degree=1);", "Spline EFFECT statement option DATABOUNDARY is ignored when BASIS=TPF is specified." },
        .{ "effect sp=spline(x / basis=tpf knotmethod=multiscale(endscale=1) degree=1);", "Spline EFFECT statement option KNOTMETHOD=MULTISCALE is ignored when BASIS=TPF is specified." },
        .{ "effect sp=spline(x / knotmin=-5 databoundary degree=1);", "Spline EFFECT statement options KNOTMIN= and KNOTMAX= are ignored when the DATABOUNDARY option is specified." },
        .{ "effect sp=spline(x / basis=tpf degree=1 knotmethod=listwithboundary(3 6 9));", "Boundary knots are not used when BASIS=TPF is specified. KNOTMETHOD=LISTWITHBOUNDARY is being interpreted as KNOTMETHOD=LIST." },
    };
    for (warns) |w| {
        var d = diag.Diagnostics.init(a);
        const spec = try parseSrc(a, &d, &s, w[0]);
        _ = try es.build(a, &d, &s, s.rows.items, spec.name, spec.spline, 1);
        try t_.expect(!d.hasErrors());
        try expectIn(try rendered(&d), w[1]);
    }
    // Ignored-option results equal the plain forms (real SAS designs agree).
    {
        var d = diag.Diagnostics.init(a);
        const p1 = try parseSrc(a, &d, &s, "effect sp=spline(x / naturalcubic degree=2 knotmethod=multiscale);");
        try t_.expectEqual(@as(usize, 3), p1.spline.degree);
        try t_.expectEqual(@as(usize, 3), p1.spline.method.equal);
    }
    // KNOTMETHOD=LIST(4 4 4) with DEGREE=1: multiplicity capped at 2 with the SAS WARNING.
    {
        var d = diag.Diagnostics.init(a);
        const spec = try parseSrc(a, &d, &s, "effect sp=spline(x / degree=1 knotmethod=list(4 4 4));");
        const r = try es.build(a, &d, &s, s.rows.items, spec.name, spec.spline, 1);
        try t_.expectEqual(@as(usize, 4), r.built.p);
        try t_.expectEqualSlices(f64, &.{ 4, 4 }, r.knots[0].internal);
        try expectIn(try rendered(&d), "have multiplicity less than or equal to 2.");
        // SAS row 3 (x=3): 0.33333333333332, 0.66666666666668, 0, 0; row 4 (x=4): 0, 0, 1, 0.
        try t_.expectApproxEqAbs(1.0 / 3.0, r.built.at(2, 0), 1e-12);
        try t_.expectApproxEqAbs(1, r.built.at(3, 2), 1e-12);
    }
    const user = [_]struct { []const u8, []const u8 }{
        .{ "effect sp=spline(x / degree=-1);", "The parameter value -1 is less than the minimum allowed value of 0." },
        .{ "effect sp=spline(x / knotmethod=rangefractions(1.5));", "The parameter value 1.5 is not within the required range of 0 and 1." },
        .{ "effect sp=spline(x / degree=2 knotmethod=listwithboundary(1 2));", "Too few knots specified with KNOTMETHOD=LISTWITHBOUNDARY. For B-splines of degree 2, a minimum of 4 boundary knots are required." },
        .{ "effect sp=spline(x / bogus);", "invalid spline effect option" },
        .{ "effect sp=spline(x / basis=tpf(nope));", "BASIS=TPF accepts only NOINT and NOPOWERS" },
        .{ "effect sp=spline(x / knotmethod=random);", "KNOTMETHOD= requires EQUAL" },
        .{ "effect x=spline(z);", "cannot be the name of a variable" },
        .{ "effect earlier=spline(x);", "can appear in only one EFFECT statement" },
        .{ "effect sp=spline(nosuch);", "not found" },
    };
    _ = try s.addColumn("g", .char);
    for (s.rows.items) |*row| {
        const v = try a.alloc(Value, 4);
        @memcpy(v[0..3], row.*);
        v[3] = .{ .str = "a" };
        row.* = v;
    }
    const user_more = [_]struct { []const u8, []const u8 }{
        .{ "effect sp=spline(g);", "Variable g in list does not match type prescribed for this list." },
    };
    inline for (.{ user, user_more }) |list| for (list) |c| {
        diag.resetGap();
        var d = diag.Diagnostics.init(a);
        try t_.expectError(error.ParseError, parseSrc(a, &d, &s, c[0]));
        try t_.expectEqual(@as(u8, 1), diag.exitCode(diag.gapHit(), d.hasErrors()));
        try expectIn(try rendered(&d), c[1]);
    };
    // Build-time user errors.
    const build_user = [_]struct { []const u8, []const u8 }{
        .{ "effect sp=spline(x / degree=1 knotmethod=list(0 6 15));", "At least one knot on an EFFECT statement KNOTMETHOD=LIST option lies outside the data range for variable x." },
        .{ "effect sp=spline(x / naturalcubic knotmethod=list(3 3 8 10));", "Repeated knots specified in the EFFECT sp = SPLINE statement are not supported when you also specify the NATURALCUBIC option." },
    };
    for (build_user) |c| {
        diag.resetGap();
        var d = diag.Diagnostics.init(a);
        const spec = try parseSrc(a, &d, &s, c[0]);
        try t_.expectError(error.ParseError, es.build(a, &d, &s, s.rows.items, spec.name, spec.spline, 1));
        try t_.expectEqual(@as(u8, 1), diag.exitCode(diag.gapHit(), d.hasErrors()));
        try expectIn(try rendered(&d), c[1]);
    }
    const gaps = [_][]const u8{
        "effect sp=spline(x / knotmethod=multiscale);",
        "effect sp=spline(x z / separate split);",
        "effect sp=spline(x / knotmethod=multiscale(endscale=1) degree=1 split);",
        "effect sp=spline(x / degree=1 knotmethod=percentilelist(120));",
        "effect sp=spline(x / degree=1 knotmethod=percentilelist(0 100));",
        "effect sp=spline(x x);",
    };
    for (gaps) |src| {
        diag.resetGap();
        var d = diag.Diagnostics.init(a);
        try t_.expectError(error.ParseError, parseSrc(a, &d, &s, src));
        try t_.expectEqual(@as(u8, 2), diag.exitCode(diag.gapHit(), d.hasErrors()));
    }
    // A constant variable and KNOTMAX= beyond the maximum with DEGREE=1 (SAS
    // output not verified) are build-time gaps.
    {
        diag.resetGap();
        var d = diag.Diagnostics.init(a);
        const spec = try parseSrc(a, &d, &s, "effect sp=spline(x / knotmax=20 degree=1);");
        try t_.expectError(error.ParseError, es.build(a, &d, &s, s.rows.items, spec.name, spec.spline, 1));
        try t_.expectEqual(@as(u8, 2), diag.exitCode(diag.gapHit(), d.hasErrors()));
    }
    {
        diag.resetGap();
        defer diag.resetGap();
        var k = Dataset.init(a, "k");
        _ = try k.addColumn("x", .num);
        for (0..3) |_| {
            const v = try a.alloc(Value, 1);
            v[0] = .{ .num = 3 };
            try k.appendRow(v);
        }
        var d = diag.Diagnostics.init(a);
        const spec = try parseSrc(a, &d, &k, "effect sp=spline(x / degree=1);");
        try t_.expectError(error.ParseError, es.build(a, &d, &k, k.rows.items, spec.name, spec.spline, 1));
        try t_.expect(diag.gapHit());
    }
    // A non-spline effect type is left to the other constructed-effect parsers.
    var d = diag.Diagnostics.init(a);
    const toks = try lex.tokenize(a, "effect p=polynomial(x);", &d);
    try t_.expect((try es.parse(a, &d, &s, &.{}, &.{}, toks[1..], 1)) == null);
}
