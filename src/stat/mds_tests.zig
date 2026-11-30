//! STAT-MDS-001 unit tests: the LEVEL=ABSOLUTE initial configuration and
//! first Levenberg-Marquardt step against the SAS 9.4 reference listings
//! (published SASHELP.MILEAGES flying mileages, SAS/STAT 15.4 Figure 81.1).
const std = @import("std");
const m = @import("mds.zig");

const lower = [_][]const f64{
    &.{0},
    &.{ 587, 0 },
    &.{ 1212, 920, 0 },
    &.{ 701, 940, 879, 0 },
    &.{ 1936, 1745, 831, 1374, 0 },
    &.{ 604, 1188, 1726, 968, 2339, 0 },
    &.{ 748, 713, 1631, 1420, 2451, 1092, 0 },
    &.{ 2139, 1858, 949, 1645, 347, 2594, 2571, 0 },
    &.{ 2182, 1737, 1021, 1891, 959, 2734, 2408, 678, 0 },
    &.{ 543, 597, 1494, 1220, 2300, 923, 205, 2442, 2329, 0 },
};

fn matrix(a: std.mem.Allocator, objs: []const usize) ![]f64 {
    const n = objs.len;
    const o = try a.alloc(f64, n * n);
    for (objs, 0..) |r, i| for (objs, 0..) |c, j| {
        o[i * n + j] = if (r >= c) lower[r][c] else lower[c][r];
    };
    return o;
}

fn expectRow(a: std.mem.Allocator, st: m.Step, crit: []const u8, change: ?[]const u8, meas: []const u8) !void {
    try std.testing.expectEqualStrings(crit, (try m.histText(a, st.crit)).?);
    if (change) |c| try std.testing.expectEqualStrings(c, (try m.histText(a, st.change.?)).?) else try std.testing.expect(st.change == null);
    try std.testing.expectEqualStrings(meas, (try m.histText(a, st.measure)).?);
}

test "STAT-MDS-001 ten-city LEVEL=ABSOLUTE history matches Figure 81.1" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const o = try matrix(a, &.{ 0, 1, 2, 3, 4, 5, 6, 7, 8, 9 });
    const f = try m.fit(a, o, 10, 2, 1e-4, 1e-12, 1e-8);
    try expectRow(a, f.initial, "0.003273", null, "0.8562");
    try expectRow(a, f.lm, "0.001689", "0.001584", "0.005128");
    // The post-step measure is the same text for ridge/10 and for zero.
    try std.testing.expectEqualStrings("0.005128", (try m.histText(a, f.lm.measure_alt.?)).?);
    // RIDGE=0.001 (SAS 9.4 reference run with SHAPE=SQUARE, which stores
    // every pair twice; duplicating rows of J and r leaves criterion, step and
    // measure unchanged): 0.003273 / 0.8559, then 0.001689 0.001584 0.005826.
    const g = try m.fit(a, o, 10, 2, 1e-3, 1e-12, 1e-8);
    try expectRow(a, g.initial, "0.003273", null, "0.8559");
    try expectRow(a, g.lm, "0.001689", "0.001584", "0.005826");
    try std.testing.expectEqualStrings("0.005826", (try m.histText(a, g.lm.measure_alt.?)).?);
}

test "STAT-MDS-001 five-city subset (VAR list + WHERE) matches the SAS reference run" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const o = try matrix(a, &.{ 0, 1, 2, 3, 4 });
    const f = try m.fit(a, o, 5, 2, 1e-4, 1e-12, 1e-8);
    try expectRow(a, f.initial, "0.001023", null, "0.7683");
    try expectRow(a, f.lm, "0.000655", "0.000368", "0.000557");
}

test "STAT-MDS-001 iteration-history number bands" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // Forms seen in SAS 9.4 listings: 0.0179, 0.000776, 0.0000455, 5.6269E-6.
    try std.testing.expectEqualStrings("0.0179", (try m.histText(a, 0.017904)).?);
    try std.testing.expectEqualStrings("0.000776", (try m.histText(a, 0.00077612)).?);
    try std.testing.expectEqualStrings("0.0000455", (try m.histText(a, 0.000045504)).?);
    try std.testing.expectEqualStrings("5.6269E-6", (try m.histText(a, 5.62691e-6)).?);
    try std.testing.expectEqualStrings("2.2232E-8", (try m.histText(a, 2.22318e-8)).?);
    // Unverified: values of one or more, zero, a value rounding onto a band edge.
    try std.testing.expect((try m.histText(a, 1.5)) == null);
    try std.testing.expect((try m.histText(a, 0)) == null);
    try std.testing.expect((try m.histText(a, 0.0099999999)) == null);
}

test "STAT-MDS-001 history text equals the Figure 81.1 listing block" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const o = try matrix(a, &.{ 0, 1, 2, 3, 4, 5, 6, 7, 8, 9 });
    const s: m.Spec = .{ .ds = undefined, .data_name = "SASHELP.MILEAGES", .level = .absolute };
    const h = try m.history(a, s, o, 10);
    // SAS 9.4 reference listing (tests/STAT15.4-oracle/STAT-MDS-001), title omitted.
    const expected =
        \\
        \\Multidimensional Scaling:  Data=SASHELP.MILEAGES.DATA
        \\Shape=TRIANGLE Condition=MATRIX Level=ABSOLUTE
        \\Coef=IDENTITY Dimension=2 Formula=1 Fit=1
        \\
        \\ Gconverge=0.01 Maxiter=100 Over=1 Ridge=0.0001
        \\
        \\
        \\                          Badness-
        \\                            of-Fit    Change in    Convergence
        \\Iteration    Type        Criterion    Criterion        Measure
        \\--------------------------------------------------------------
        \\      0      Initial      0.003273            .         0.8562
        \\      1      Lev-Mar      0.001689     0.001584       0.005128
        \\
        \\
        \\Convergence criterion is satisfied.                             
        \\
    ;
    try std.testing.expectEqualStrings(expected, h.text);
    // GCONVERGE=0.0001 needs a second (Gau-New) iteration in SAS: a gap.
    var g = s;
    g.gconverge = 0.0001;
    try std.testing.expect((try m.history(a, g, o, 10)) == .gap);
}
