//! STAT-ICLIFETEST-001 permanent checks: declarations, defaults, roles,
//! observation selection (TIME p.5170, FREQ p.5165, Missing Values p.5184),
//! level ordering, BY boundaries and the execution boundary (gap before any
//! listing). Data are invented, except the published breast-cancer sample of
//! the chapter's Getting Started (BCS), whose censoring counts are checked
//! against the SAS 9.4 "Number of Censored and Uncensored Values" listing.
const std = @import("std");
const diag = @import("../diag.zig");
const lex = @import("../lexer.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Library = @import("../exec.zig").Library;
const icl = @import("iclifetest.zig");
const A = std.mem.Allocator;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const nan = std.math.nan(f64);

/// Columns l r g f b t. Row comments name the rule each row exercises.
fn roles(a: A) !*Dataset {
    const ds = try a.create(Dataset);
    ds.* = Dataset.init(a, "sample");
    _ = try ds.addColumn("l", .num);
    _ = try ds.addColumn("r", .num);
    _ = try ds.addColumn("g", .char);
    _ = try ds.addColumn("f", .num);
    _ = try ds.addColumn("b", .num);
    _ = try ds.addColumn("t", .num);
    const rows = [_]struct { f64, f64, []const u8, f64, f64, f64 }{
        .{ 2, 5, "B", 2.9, 1, 1 }, // interval, FREQ truncates to 2
        .{ nan, 4, "A", 1, 1, 1 }, // missing left: left-censored
        .{ 0, 3, "A", 1, 1, 2 }, // zero left: left-censored
        .{ 6, nan, "A", 1, 1, 2 }, // right-censored
        .{ 3, 3, "B", 1, 2, 1 }, // exact
        .{ nan, nan, "A", 1, 2, 1 }, // both missing: dropped
        .{ 1, 2, "", 1, 2, 1 }, // missing stratum
        .{ 1, 2, "A", 0.9, 2, 2 }, // FREQ truncates to 0: dropped
        .{ 1, 2, "B", nan, 2, 2 }, // missing FREQ: dropped
        .{ 1, 2, "A", 1, 2, nan }, // missing TEST value
    };
    for (rows) |r| try ds.appendRow(&.{ .{ .num = r[0] }, .{ .num = r[1] }, .{ .str = r[2] }, .{ .num = r[3] }, .{ .num = r[4] }, .{ .num = r[5] } });
    return ds;
}

/// BCS, SAS/STAT 15.4 Getting Started (published sample): 46 RT then 48 RCT.
fn bcs(a: A) !*Dataset {
    const ds = try a.create(Dataset);
    ds.* = Dataset.init(a, "bcs");
    _ = try ds.addColumn("lTime", .num);
    _ = try ds.addColumn("rTime", .num);
    _ = try ds.addColumn("trt", .char);
    const rt = [_]f64{ 45, nan, 25, 37, 37, nan, 6, 10, 46, nan, 0, 5, 0, 7, 26, 40, 18, nan, 46, nan, 46, nan, 24, nan, 46, nan, 27, 34, 36, nan, 7, 16, 36, 44, 5, 11, 17, nan, 46, nan, 19, 35, 7, 14, 36, 48, 17, 25, 37, 44, 37, nan, 24, nan, 0, 8, 40, nan, 32, nan, 4, 11, 17, 25, 33, nan, 15, nan, 46, nan, 19, 26, 11, 15, 11, 18, 37, nan, 22, nan, 38, nan, 34, nan, 46, nan, 5, 12, 36, nan, 46, nan };
    const rct = [_]f64{ 8, 12, 0, 5, 30, 34, 0, 22, 5, 8, 13, nan, 24, 31, 12, 20, 10, 17, 17, 27, 11, nan, 8, 21, 17, 23, 33, 40, 4, 9, 24, 30, 31, nan, 11, nan, 16, 24, 13, 39, 14, 19, 13, nan, 19, 32, 4, 8, 11, 13, 34, nan, 34, nan, 16, 20, 13, nan, 30, 36, 18, 25, 16, 24, 18, 24, 17, 26, 35, nan, 16, 60, 32, nan, 15, 22, 35, 39, 23, nan, 11, 17, 21, nan, 44, 48, 22, 32, 11, 20, 14, 17, 10, 35, 48, nan };
    var k: usize = 0;
    while (k < rt.len) : (k += 2) try ds.appendRow(&.{ .{ .num = rt[k] }, .{ .num = rt[k + 1] }, .{ .str = " RT" } });
    k = 0;
    while (k < rct.len) : (k += 2) try ds.appendRow(&.{ .{ .num = rct[k] }, .{ .num = rct[k + 1] }, .{ .str = "RCT" } });
    return ds;
}

const Fixture = struct {
    arena: std.heap.ArenaAllocator,
    lib: Library = undefined,
    fn a(self: *Fixture) A {
        return self.arena.allocator();
    }
    fn init(self: *Fixture, comptime build: fn (A) anyerror!*Dataset) !void {
        self.lib = Library.init(self.a());
        const ds = try build(self.a());
        try self.lib.put(ds.name, ds);
    }
    fn cx(self: *Fixture, d: *diag.Diagnostics) @import("../proc.zig").ProcCtx {
        return .{ .arena = self.a(), .lib = &self.lib, .diags = d };
    }
    /// Exit code under D-009, the listing and the rendered log, via the
    /// captured reporter.
    fn outcome(self: *Fixture, source: []const u8) !struct { rc: u8, out: []const u8, log: []const u8 } {
        diag.resetGap();
        defer diag.resetGap();
        var d = diag.Diagnostics.init(self.a());
        var out: std.ArrayList(u8) = .empty;
        var failed = false;
        icl.run(self.cx(&d), &out, try lex.tokenize(self.a(), source, &d)) catch |err| {
            try expectEqual(error.ParseError, err);
            failed = true;
        };
        const rc = diag.exitCode(diag.gapHit(), d.hasErrors());
        try expectEqual(failed, rc != 0);
        return .{ .rc = rc, .out = out.items, .log = try d.render() };
    }
    fn spec(self: *Fixture, d: *diag.Diagnostics, source: []const u8) !icl.Spec {
        return icl.parse(self.cx(d), try lex.tokenize(self.a(), source, d));
    }
};

test "STAT-ICLIFETEST-001 declarations defaults and explicit settings" {
    var fx: Fixture = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer fx.arena.deinit();
    try fx.init(roles);
    var d = diag.Diagnostics.init(fx.a());
    const plain = try fx.spec(&d, "proc iclifetest; time (l, r);");
    try expectEqual(@as(usize, 0), plain.left);
    try expectEqual(@as(usize, 1), plain.right);
    try expect(plain.frequency == null and plain.test_var == null and plain.seed == null);
    try expect(!plain.missing and !plain.noprint and !plain.nosummary and !plain.showti and !plain.ithistory and !plain.bootstrap);
    try expectEqual(icl.Method.emicm, plain.method);
    try expectEqual(icl.ConfType.loglog, plain.conftype);
    try expectEqual(@as(f64, 0.05), plain.alpha);
    try expectEqual(@as(f64, 0.05), plain.alphaqt);
    try expectEqual(@as(f64, 1000), plain.nimse);
    try expectEqual(@as(f64, 1000), plain.nimtest);
    try expectEqual(@as(f64, 200), plain.maxIter());
    try expectEqual(@as(f64, 1e-10), plain.tolLike());
    try expectEqual(@as(usize, 0), plain.strata.len + plain.by_cols.len);

    const full = try fx.spec(&d, "proc iclifetest data=sample missing noprint nosummary showti ithistory method=turnbull conftype=ASINSQRT alpha=0.1 alphaqt=0.2 tollike=1e-6 impute(nimse=50 nimtest=60 seed=1234) plots(only)=(survival(cl) logsurv) maxtime=40 singular=1e-8; time (l, r); strata g b; freq f; test t; by b; by descending b notsorted;");
    try std.testing.expectEqualSlices(usize, &.{ 2, 4 }, full.strata);
    try expectEqual(@as(?usize, 3), full.frequency);
    try expectEqual(@as(?usize, 5), full.test_var);
    try expect(full.missing and full.noprint and full.nosummary and full.showti and full.ithistory and full.notsorted);
    try expectEqual(icl.Method.turnbull, full.method);
    try expectEqual(icl.ConfType.asinsqrt, full.conftype);
    try expectEqual(@as(f64, 0.1), full.alpha);
    try expectEqual(@as(f64, 0.2), full.alphaqt);
    try expectEqual(@as(f64, 500), full.maxIter());
    try expectEqual(@as(f64, 1e-6), full.tolLike());
    try expectEqual(@as(f64, 50), full.nimse);
    try expectEqual(@as(f64, 60), full.nimtest);
    try expectEqual(@as(?f64, 1234), full.seed);
    // Only the last BY statement is used (p.5164).
    try std.testing.expectEqualSlices(usize, &.{4}, full.by_cols);
    try std.testing.expectEqualSlices(bool, &.{true}, full.by_desc);

    const alias = try fx.spec(&d, "proc iclifetest method=EM maxit=7 boot(nboot=20 seed=5) im; time (l,r);");
    try expectEqual(icl.Method.turnbull, alias.method);
    try expectEqual(@as(f64, 7), alias.maxIter());
    try expect(alias.bootstrap);
    try expectEqual(@as(f64, 20), alias.nboot);
    try expectEqual(@as(?f64, 5), alias.seed);
    try expectEqual(icl.Method.icm, (try fx.spec(&d, "proc iclifetest method=icm; time (l, r);")).method);
    try expect(!d.hasErrors());
}

test "STAT-ICLIFETEST-001 invalid declarations are user errors and unimplemented ones are gaps" {
    var fx: Fixture = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer fx.arena.deinit();
    try fx.init(roles);
    const Case = struct { []const u8, u8 };
    for ([_]Case{
        .{ "proc iclifetest; strata g;", 1 }, // TIME required
        .{ "proc iclifetest bogus; time (l, r);", 1 },
        .{ "proc iclifetest data=nosuch; time (l, r);", 1 },
        .{ "proc iclifetest method=km; time (l, r);", 1 },
        .{ "proc iclifetest conftype=xx; time (l, r);", 1 },
        .{ "proc iclifetest alpha=1; time (l, r);", 1 },
        .{ "proc iclifetest alphaqt=0; time (l, r);", 1 },
        .{ "proc iclifetest maxiter=0; time (l, r);", 1 },
        .{ "proc iclifetest maxiter=2.5; time (l, r);", 1 },
        .{ "proc iclifetest tollike=0; time (l, r);", 1 },
        .{ "proc iclifetest impute(nboot=3); time (l, r);", 1 },
        .{ "proc iclifetest bootstrap(nimse=3); time (l, r);", 1 },
        .{ "proc iclifetest impute(seed=1.5); time (l, r);", 1 },
        .{ "proc iclifetest; time l;", 1 },
        .{ "proc iclifetest; time (l, nosuch);", 1 },
        .{ "proc iclifetest; time (g, r);", 1 }, // character boundary
        .{ "proc iclifetest; time (l, r) / x;", 1 },
        .{ "proc iclifetest; time (l, r); strata;", 1 },
        .{ "proc iclifetest; time (l, r); strata g / group=b;", 1 }, // no STRATA options in ICLIFETEST
        .{ "proc iclifetest; time (l, r); freq g;", 1 },
        .{ "proc iclifetest; time (l, r); freq f b;", 1 },
        .{ "proc iclifetest; time (l, r); test g b;", 1 }, // one TEST variable only
        .{ "proc iclifetest; time (l, r); bogus g;", 1 },
        .{ "proc iclifetest; time (l, r); by nosuch;", 1 },
        .{ "proc iclifetest; time (l, r); by b;", 2 }, // sorted: reaches the estimation gap
        .{ "proc iclifetest; time (l, r); by f;", 1 }, // not sorted by f
        .{ "proc iclifetest data=sample(where=(l > 100)); time (l, r);", 2 }, // no used observations
        .{ "proc iclifetest; time (l, r); test g / weight=fay;", 2 },
        .{ "proc iclifetest; time (l, r); format g $8.;", 2 },
        .{ "proc iclifetest outsurv=o; time (l, r);", 2 },
        .{ "proc iclifetest; time (l, r);", 2 },
        .{ "proc iclifetest noprint; time (l, r);", 2 },
    }) |case| {
        const got = try fx.outcome(case[0]);
        std.testing.expectEqual(case[1], got.rc) catch |err| {
            std.debug.print("case: {s}\n", .{case[0]});
            return err;
        };
        // Nothing is ever listed: a partial page cannot pass for an analysis.
        try expectEqual(@as(usize, 0), got.out.len);
    }
    const est = try fx.outcome("proc iclifetest impute(seed=1234); time (l, r); strata g;");
    try expect(std.mem.indexOf(u8, est.log, "PROC ICLIFETEST: nonparametric survival estimation (emicm with imputation standard errors, STAT-ICLIFETEST-002) is not implemented") != null);
    const tst = try fx.outcome("proc iclifetest; time (l, r); test g;");
    try expect(std.mem.indexOf(u8, tst.log, "TEST statement (generalized log-rank test, STAT-ICLIFETEST-004) is not implemented") != null);
}

test "STAT-ICLIFETEST-001 duplicate declarations follow SAS 9.4" {
    // Batched SAS 9.4 run (2026-11-28): TIME without a comma is accepted;
    // repeated TIME / TEST warn and keep the first; a second FREQ is ignored
    // silently; STRATA statements accumulate, a repeated variable included.
    var fx: Fixture = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer fx.arena.deinit();
    try fx.init(roles);
    var d = diag.Diagnostics.init(fx.a());
    const nc = try fx.spec(&d, "proc iclifetest; time (l r);");
    try expectEqual(@as(usize, 0), nc.left);
    try expectEqual(@as(usize, 1), nc.right);
    try expect(!d.hasErrors() and d.count() == 0);
    const dup = try fx.spec(&d, "proc iclifetest; time (l, r); time (b, t); strata g; strata b g; freq f; freq t; test g; test t;");
    try expectEqual(@as(usize, 0), dup.left);
    try expectEqual(@as(usize, 1), dup.right);
    try std.testing.expectEqualSlices(usize, &.{ 2, 4, 2 }, dup.strata);
    try expectEqual(@as(?usize, 3), dup.frequency);
    try expectEqual(@as(?usize, 2), dup.test_var);
    const log = try d.render();
    try expect(std.mem.indexOf(u8, log, "WARNING(L1): Multiple TIME statements specified. The first one is used.") != null);
    try expect(std.mem.indexOf(u8, log, "WARNING(L1): Multiple TEST statements specified. The first one is used.") != null);
    try expect(!d.hasErrors());
}

test "STAT-ICLIFETEST-001 observation selection, censoring types and FREQ" {
    var fx: Fixture = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer fx.arena.deinit();
    try fx.init(roles);
    var d = diag.Diagnostics.init(fx.a());
    const ds = fx.lib.find("sample").?;
    const s = try fx.spec(&d, "proc iclifetest; time (l, r); strata g; freq f;");
    const sel = try icl.select(fx.a(), s, ds.rows.items);
    const St = icl.Status;
    try std.testing.expectEqualDeep(&[_]St{
        .{ .used = .interval },            .{ .used = .left },                .{ .used = .left },
        .{ .used = .right },               .{ .used = .exact },               .{ .excluded = .both_missing },
        .{ .excluded = .missing_stratum }, .{ .excluded = .small_frequency }, .{ .excluded = .missing_frequency },
        .{ .used = .interval },
    }, sel.status);
    try expectEqual(@as(usize, 10), sel.read);
    // Seven rows used; FREQ 2.9 counts twice in the FREQ-expanded total. The
    // TEST value only matters with a TEST statement.
    try expectEqual(@as(usize, 6), sel.usedCount());
    try expectEqual(@as(f64, 7), sel.frequencyTotal());
    try expectEqual(@as(f64, 0), sel.obs[1].lower); // missing left is 0
    try expect(std.math.isInf(sel.obs[3].upper));
    // Levels ascend by unformatted value: A then B.
    try expectEqual(@as(usize, 2), sel.levels.len);
    try std.testing.expectEqualStrings("A", sel.levels[0][2].str);
    try expectEqual(@as(usize, 1), sel.obs[0].stratum);
    try expectEqual(@as(f64, 2), sel.censored(.interval, 1));
    try expectEqual(@as(f64, 2), sel.censored(.left, 0));
    try expectEqual(@as(f64, 1), sel.censored(.exact, null));

    // MISSING keeps the blank stratum (first level) and the missing TEST
    // value; without FREQ only the both-missing row is dropped.
    const m = try fx.spec(&d, "proc iclifetest missing; time (l, r); strata g; test t;");
    const msel = try icl.select(fx.a(), m, ds.rows.items);
    try expectEqual(@as(usize, 9), msel.usedCount());
    try std.testing.expectEqualStrings("", msel.levels[0][2].str);
    // Without MISSING a missing TEST value drops the row.
    const tsel = try icl.select(fx.a(), try fx.spec(&d, "proc iclifetest; time (l, r); test t;"), ds.rows.items);
    try expectEqual(St{ .excluded = .missing_group }, tsel.status[9]);
    try expectEqual(@as(usize, 2), tsel.levels.len);

    // BY b: rows 1-4 then 5-10, each selected independently.
    const groups = try icl.plan(fx.cx(&d), try fx.spec(&d, "proc iclifetest; time (l, r); by b;"));
    try expectEqual(@as(usize, 2), groups.len);
    try expectEqual(@as(usize, 4), groups[0].read);
    try expectEqual(@as(usize, 6), groups[1].read);
    try expectEqual(@as(f64, 1), groups[0].by_row.?[4].num);
    try expectEqual(@as(f64, 2), groups[1].by_row.?[4].num);
    try expectEqual(@as(usize, 4), groups[0].usedCount());
    // Group 2 drops only the both-missing row: without STRATA, FREQ or TEST
    // those roles select nothing.
    try expectEqual(@as(usize, 5), groups[1].usedCount());
    try expect(!d.hasErrors());
}

test "STAT-ICLIFETEST-001 invalid boundaries are dropped" {
    var fx: Fixture = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer fx.arena.deinit();
    try fx.init(roles);
    var d = diag.Diagnostics.init(fx.a());
    const s = try fx.spec(&d, "proc iclifetest; time (l, r);");
    const row = struct {
        fn of(l: f64, r: f64) [6]@import("../value.zig").Value {
            return .{ .{ .num = l }, .{ .num = r }, .{ .str = "A" }, .{ .num = 1 }, .{ .num = 1 }, .{ .num = 1 } };
        }
    };
    // p.5170 plus the SAS run: Left > Right and negative boundaries drop.
    for ([_][2]f64{ .{ 5, 3 }, .{ -1, 3 }, .{ -1, nan }, .{ 2, -1 } }) |p| {
        const r = row.of(p[0], p[1]);
        try expectEqual(icl.Status{ .excluded = .bad_bounds }, icl.classifyRow(s, &r));
    }
    // A missing Left with Right = 0 is an exact event at 0 (SAS: Uncensored).
    const at0 = row.of(nan, 0);
    try expectEqual(icl.Status{ .used = .exact }, icl.classifyRow(s, &at0));
    const ok = row.of(0, nan);
    try expectEqual(icl.Status{ .used = .right }, icl.classifyRow(s, &ok));
    const zero = row.of(0, 0);
    try expectEqual(icl.Status{ .used = .exact }, icl.classifyRow(s, &zero));
}

test "STAT-ICLIFETEST-001 BCS censoring summary and BY boundaries match SAS" {
    var fx: Fixture = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer fx.arena.deinit();
    try fx.init(bcs);
    var d = diag.Diagnostics.init(fx.a());
    const s = try fx.spec(&d, "proc iclifetest data=bcs impute(seed=1234); strata trt; time (lTime, rTime);");
    const groups = try icl.plan(fx.cx(&d), s);
    try expectEqual(@as(usize, 1), groups.len);
    const g = groups[0];
    // SAS listing: Number of Observations Read/Used 94/94; stratum 1 ' RT'.
    try expectEqual(@as(usize, 94), g.read);
    try expectEqual(@as(usize, 94), g.usedCount());
    try expectEqual(@as(f64, 94), g.frequencyTotal());
    try std.testing.expectEqualStrings(" RT", g.levels[0][2].str);
    try std.testing.expectEqualStrings("RCT", g.levels[1][2].str);
    // Left / Interval / Right / Uncensored per stratum: 3 18 25 0; 2 33 13 0.
    const want = [_][4]f64{ .{ 3, 18, 25, 0 }, .{ 2, 33, 13, 0 } };
    for (want, 0..) |w, k| {
        try expectEqual(w[0], g.censored(.left, k));
        try expectEqual(w[1], g.censored(.interval, k));
        try expectEqual(w[2], g.censored(.right, k));
        try expectEqual(w[3], g.censored(.exact, k));
    }
    try expectEqual(@as(f64, 5), g.censored(.left, null));
    try expectEqual(@as(f64, 51), g.censored(.interval, null));
    try expectEqual(@as(f64, 38), g.censored(.right, null));
    try expect(!d.hasErrors());
}

test "STAT-ICLIFETEST-001 Data and Methods Information matches the SAS listings" {
    var fx: Fixture = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer fx.arena.deinit();
    try fx.init(bcs);
    var d = diag.Diagnostics.init(fx.a());
    const ds = fx.lib.find("bcs").?;
    var out: std.ArrayList(u8) = .empty;
    const strata = try fx.spec(&d, "proc iclifetest data=bcs impute(seed=1234); strata trt; time (lTime, rTime);");
    try icl.renderDataInfo(fx.a(), &out, strata, "WORK.BCS", ds, 94, 94, null);
    // documented_feature.expected.txt, first procedure.
    try std.testing.expectEqualStrings(
        \\            Data and Methods Information
        \\
        \\Data Set                                     WORK.BCS
        \\Left Boundary                                   lTime
        \\Right Boundary                                  rTime
        \\Estimation Method                               EMICM
        \\Number of Observations Read                        94
        \\Number of Observations Used                        94
        \\Number of Imputations for Standard Errors        1000
        \\Imputation Seed                                  1234
        \\
    , out.items);
    out = .empty;
    const tested = try fx.spec(&d, "proc iclifetest data=bcs impute(seed=1234); time (lTime, rTime); test trt;");
    try icl.renderDataInfo(fx.a(), &out, tested, "WORK.BCS", ds, 94, 94, "SUN");
    // documented_feature.expected.txt, second procedure (TEST adds two rows).
    try std.testing.expectEqualStrings(
        \\              Data and Methods Information
        \\
        \\Data Set                                         WORK.BCS
        \\Left Boundary                                       lTime
        \\Right Boundary                                      rTime
        \\Estimation Method                                   EMICM
        \\Number of Observations Read                            94
        \\Number of Observations Used                            94
        \\Number of Imputations for Standard Errors            1000
        \\Number of Imputations for Testing                    1000
        \\Imputation Seed                                      1234
        \\Weight Function for Generalized Log-Rank Test         SUN
        \\
    , out.items);
    // Unverified rows refuse rather than guess.
    const boot = try fx.spec(&d, "proc iclifetest data=bcs bootstrap(seed=3); time (lTime, rTime);");
    try std.testing.expectError(error.Unverified, icl.renderDataInfo(fx.a(), &out, boot, "WORK.BCS", ds, 94, 94, null));
    const noseed = try fx.spec(&d, "proc iclifetest data=bcs; time (lTime, rTime);");
    try std.testing.expectError(error.Unverified, icl.renderDataInfo(fx.a(), &out, noseed, "WORK.BCS", ds, 94, 94, null));
}

test "STAT-ICLIFETEST-001 Data and Methods Information with FREQ (SAS run)" {
    // SAS 9.4 batched run 2026-11-28, `proc iclifetest data=d
    // impute(nimse=10 seed=1); time (l, r); freq f;` on ten rows with the
    // same selection shape as `roles` (one both-missing row, FREQ 0.9, a
    // missing FREQ, FREQ 2.9): 10 read, 7 used (rows, not frequencies).
    var fx: Fixture = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer fx.arena.deinit();
    try fx.init(roles);
    var d = diag.Diagnostics.init(fx.a());
    const ds = fx.lib.find("sample").?;
    const s = try fx.spec(&d, "proc iclifetest impute(nimse=10 seed=1); time (l, r); freq f;");
    const groups = try icl.plan(fx.cx(&d), s);
    try expectEqual(@as(usize, 7), groups[0].usedCount());
    var out: std.ArrayList(u8) = .empty;
    try icl.renderDataInfo(fx.a(), &out, s, "WORK.D", ds, groups[0].read, groups[0].usedCount(), null);
    try std.testing.expectEqualStrings(
        \\           Data and Methods Information
        \\
        \\Data Set                                     WORK.D
        \\Left Boundary                                     l
        \\Right Boundary                                    r
        \\Frequency Variable                                f
        \\Estimation Method                             EMICM
        \\Number of Observations Read                      10
        \\Number of Observations Used                       7
        \\Number of Imputations for Standard Errors        10
        \\Imputation Seed                                   1
        \\
    , out.items);
}
