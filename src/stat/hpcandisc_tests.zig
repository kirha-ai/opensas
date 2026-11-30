//! STAT-HPCANDISC-001 unit tests (see hpcandisc.zig). Expected behaviour comes
//! from the chapter 57 text and SAS 9.4 / STAT 15.4 listings; nothing here is
//! regenerated from opensas output.
const std = @import("std");
const hpc = @import("hpcandisc.zig");
const candisc = @import("candisc.zig");
const diag = @import("../diag.zig");
const lex = @import("../lexer.zig");
const proc = @import("../proc.zig");
const Library = @import("../exec.zig").Library;
const Dataset = @import("../dataset.zig").Dataset;

/// Invented three-group data (D-011): g, x1, x2, w, f.
fn sample(a: std.mem.Allocator) !*Dataset {
    const ds = try a.create(Dataset);
    ds.* = Dataset.init(a, "t");
    _ = try ds.addColumn("g", .char);
    for ([_][]const u8{ "x1", "x2", "w", "f" }) |n| _ = try ds.addColumn(n, .num);
    const nan = std.math.nan(f64);
    const rows = [_]struct { []const u8, [4]f64 }{
        .{ "A", .{ 1, 2, 1, 1 } }, .{ "A", .{ 2, 3, 2, 2 } }, .{ "A", .{ 3, 5, 1, 1 } }, .{ "A", .{ 4, 4, 0, 1 } },
        .{ "B", .{ 5, 1, 1, 1 } }, .{ "B", .{ 6, 3, 3, 0.5 } }, .{ "B", .{ 7, 2, 1, 2.7 } }, .{ "B", .{ 8, 6, -1, 1 } },
        .{ "C", .{ 2, 7, 1, 1 } }, .{ "C", .{ 3, 8, nan, 1 } }, .{ "C", .{ 4, 9, 1, nan } }, .{ "C", .{ 5, 6, 2, 1 } },
    };
    for (rows) |r| try ds.appendRow(&.{ .{ .str = r[0] }, .{ .num = r[1][0] }, .{ .num = r[1][1] }, .{ .num = r[1][2] }, .{ .num = r[1][3] } });
    return ds;
}

const Fixture = struct {
    d: *diag.Diagnostics,
    cx: proc.ProcCtx,
    fn init(a: std.mem.Allocator) !Fixture {
        const d = try a.create(diag.Diagnostics);
        d.* = diag.Diagnostics.init(a);
        const lib = try a.create(Library);
        lib.* = Library.init(a);
        try lib.put("t", try sample(a));
        return .{ .d = d, .cx = .{ .arena = a, .lib = lib, .diags = d } };
    }
    fn parse(f: Fixture, src: []const u8) !hpc.Spec {
        return hpc.parse(f.cx, try lex.tokenize(f.cx.arena, src, f.d));
    }
};

test "STAT-HPCANDISC-001 roles: CLASS required, default VAR list excludes CLASS/FREQ/WEIGHT/ID, ID kept in order" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const f = try Fixture.init(arena.allocator());
    // p.4483: the CLASS statement is required.
    try std.testing.expectError(error.ParseError, f.parse("proc hpcandisc data=t; var x1 x2; run;"));
    // FREQ / WEIGHT must be numeric.
    try std.testing.expectError(error.ParseError, f.parse("proc hpcandisc data=t; class g; freq g; run;"));
    try std.testing.expectError(error.ParseError, f.parse("proc hpcandisc data=t; class g; weight g; run;"));
    // VAR variables must exist and be numeric.
    try std.testing.expectError(error.ParseError, f.parse("proc hpcandisc data=t; class g; var nope; run;"));
    try std.testing.expectError(error.ParseError, f.parse("proc hpcandisc data=t; class g; var x1 g; run;"));
    try std.testing.expect(f.d.hasErrors());
    // p.4488: without VAR, all numeric variables not listed in other statements.
    const s = try f.parse("proc hpcandisc data=t; class g; weight w; id x2; run;");
    try std.testing.expectEqualSlices(usize, &.{ 1, 4 }, s.base.vars);
    try std.testing.expectEqualSlices(usize, &.{2}, s.ids);
    try std.testing.expect(s.base.weight_positive);
    const all = try f.parse("proc hpcandisc data=t ncan=1 prefix=Z noprint short out=o; class g; id g x1 g; run;");
    try std.testing.expectEqualSlices(usize, &.{ 0, 1 }, all.ids);
    try std.testing.expectEqual(@as(?usize, 1), all.base.ncan);
    try std.testing.expectEqualStrings("Z", all.base.prefix);
    try std.testing.expect(all.base.noprint and all.base.short);
    try std.testing.expectEqualStrings("WORK.T", all.data_name);
    // p.4487: only the last BY statement is used.
    const b = try f.parse("proc hpcandisc data=t; by x1; by g; class g; var x1; run;");
    try std.testing.expectEqualSlices(usize, &.{0}, b.base.by_cols);
}

test "STAT-HPCANDISC-001 valid but unimplemented features fail loud (D-009 gap)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const f = try Fixture.init(arena.allocator());
    const gaps = [_][]const u8{
        "proc hpcandisc data=t outstat=s; class g; run;",
        "proc hpcandisc data=t singular=1e-6; class g; run;",
        "proc hpcandisc data=t ncan=0; class g; run;",
        "proc hpcandisc data=t simple; class g; run;",
        "proc hpcandisc data=t distance; class g; run;",
        "proc hpcandisc data=t out=o(keep=can1); class g; run;",
        "proc hpcandisc; class g; run;",
        "proc hpcandisc data=t; class g; performance nthreads=4; run;",
        "proc hpcandisc data=t; class g; performance details; run;",
        "proc hpcandisc data=t; class g; freq f; weight w; run;",
    };
    for (gaps) |src| {
        diag.resetGap();
        try std.testing.expectError(error.ParseError, f.parse(src));
        try std.testing.expect(diag.gapHit());
    }
    // A user error is not a gap.
    diag.resetGap();
    try std.testing.expectError(error.ParseError, f.parse("proc hpcandisc data=t bogus; class g; run;"));
    try std.testing.expect(!diag.gapHit());
    diag.resetGap();
    _ = try f.parse("proc hpcandisc data=t; class g; var x1 x2; performance nthreads=1; run;");
}

test "STAT-HPCANDISC-001 WEIGHT: nonpositive or missing weights exclude the observation (p.4489)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const f = try Fixture.init(a);
    const s = try f.parse("proc hpcandisc data=t; class g; var x1 x2; weight w; run;");
    const ds = f.cx.lib.find("t").?;
    const r = try candisc.analyze(a, s.base, ds.rows.items);
    // Rows with w = 0, -1 and missing are invalid: 12 - 3 = 9 used; weight
    // sum by hand: A 1+2+1, B 1+3+1, C 1+1+2 = 13.
    try std.testing.expectEqual(@as(usize, 9), r.n_used);
    try std.testing.expectEqual(@as(usize, 3), r.n_invalid);
    try std.testing.expectEqual(@as(f64, 13), r.wt_used);
    // CANDISC keeps the zero-weight row (its own documented rule).
    var classic = s.base;
    classic.weight_positive = false;
    const rc = try candisc.analyze(a, classic, ds.rows.items);
    try std.testing.expectEqual(@as(usize, 10), rc.n_used);
}

test "STAT-HPCANDISC-001 FREQ: truncated, below 1 or missing not used (pp.4487-4488)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const f = try Fixture.init(a);
    const s = try f.parse("proc hpcandisc data=t; class g; var x1 x2; freq f; run;");
    const ds = f.cx.lib.find("t").?;
    const r = try candisc.analyze(a, s.base, ds.rows.items);
    // f = 0.5 and missing are dropped; 2.7 counts 2. Hand sum: A 1+2+1+1,
    // B 1+2+1, C 1+1+1 = 12 over 10 observations.
    try std.testing.expectEqual(@as(usize, 10), r.n_used);
    try std.testing.expectEqual(@as(f64, 12), r.freq_used);
    try std.testing.expectEqual(@as(usize, 3), r.levels.len);
    try std.testing.expectEqualStrings("A", r.levels[0].text);
    try std.testing.expectEqual(@as(f64, 5), r.levels[0].freq);
}

test "STAT-HPCANDISC-001 OUT=: ID variables then the canonical scores, matching the SAS PROC PRINT values" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var d = diag.Diagnostics.init(a);
    var lib = Library.init(a);
    // The invented 15-row data of tests/corpus/stat_hpcandisc001_out_id.sas.
    const ds = try a.create(Dataset);
    ds.* = Dataset.init(a, "t");
    _ = try ds.addColumn("g", .char);
    for ([_][]const u8{ "x1", "x2", "x3" }) |n| _ = try ds.addColumn(n, .num);
    const nan = std.math.nan(f64);
    const rows = [_]struct { []const u8, [3]f64 }{
        .{ "A", .{ 1, 2, 3 } }, .{ "A", .{ 2, 3, 1 } }, .{ "A", .{ 3, 5, 4 } }, .{ "A", .{ 4, 4, 6 } },
        .{ "B", .{ 5, 1, 2 } }, .{ "B", .{ 6, 3, 3 } }, .{ "B", .{ 7, 2, 5 } }, .{ "B", .{ 8, 6, 1 } },
        .{ "C", .{ 2, 7, 7 } }, .{ "C", .{ 3, 8, 5 } }, .{ "C", .{ 4, 9, 9 } }, .{ "C", .{ 5, 6, 8 } },
        .{ "C", .{ 6, 9, 6 } }, .{ " ", .{ 3, 4, 5 } }, .{ "A", .{ nan, 4, 5 } },
    };
    for (rows) |r| try ds.appendRow(&.{ .{ .str = r[0] }, .{ .num = r[1][0] }, .{ .num = r[1][1] }, .{ .num = r[1][2] } });
    try lib.put("t", ds);
    const cx: proc.ProcCtx = .{ .arena = a, .lib = &lib, .diags = &d };
    var out: std.ArrayList(u8) = .empty;
    try hpc.run(cx, &out, try lex.tokenize(a, "proc hpcandisc data=t out=o3 ncan=2 prefix=Z noprint; class g; var x1 x2 x3; id g x1; run;", &d));
    try std.testing.expectEqual(@as(usize, 0), out.items.len);
    const o = lib.find("o3").?;
    try std.testing.expectEqual(@as(usize, 4), o.columns.items.len);
    for ([_][]const u8{ "g", "x1", "Z1", "Z2" }, o.columns.items) |want, col| try std.testing.expectEqualStrings(want, col.name);
    // SAS 9.4 / STAT 15.4 PROC PRINT of WORK.O3 (5 decimals printed, so the
    // tolerance is half a unit in the last printed place).
    const z = [_][2]f64{
        .{ -0.25345, -2.45921 }, .{ -1.14393, -2.05471 }, .{ 0.74023, -0.79859 },  .{ 0.10816, -0.11498 },
        .{ -4.41383, -0.56823 }, .{ -3.35935, 0.40470 },  .{ -3.99141, 1.08830 },  .{ -3.61017, 1.64053 },
        .{ 4.14693, -0.63058 },  .{ 3.25645, -0.22608 },  .{ 4.85498, 1.02799 },   .{ 1.57748, 0.99954 },
        .{ 2.08793, 1.69131 },   .{ 0.45460, -0.80063 },
    };
    try std.testing.expectEqual(@as(usize, 15), o.rows.items.len);
    for (z, o.rows.items[0..14]) |want, row| {
        try std.testing.expectApproxEqAbs(want[0], row[2].num, 5e-6);
        try std.testing.expectApproxEqAbs(want[1], row[3].num, 5e-6);
    }
    // The row with a missing x1 has missing scores.
    try std.testing.expect(std.math.isNan(o.rows.items[14][2].num) and std.math.isNan(o.rows.items[14][3].num));
}
