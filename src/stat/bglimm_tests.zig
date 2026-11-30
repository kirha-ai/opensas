//! STAT-BGLIMM-001 permanent checks: declarations, documented defaults
//! (Chapter 31 pp.1275-1283), variable roles, observation selection under
//! MISSING=CCMODELY / MISSING=CC (pp.1315, 1323), BY boundaries, the start
//! tables and the execution boundary. Expected listings are copied from the
//! SAS 9.4 reference listing of this ticket (MultiCenter, the published
//! Chapter 31 example data) and from SAS 9.4 probes run on 2026-11-28 on the
//! invented data below; error wording is the SAS 9.4 log wording. No opensas
//! output was used as an expected value.
const std = @import("std");
const diag = @import("../diag.zig");
const lex = @import("../lexer.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Library = @import("../exec.zig").Library;
const bglimm = @import("bglimm.zig");
const A = std.mem.Allocator;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const expectEqualStrings = std.testing.expectEqualStrings;
const nan = std.math.nan(f64);

/// Chapter 31 "Logistic Regression with Random Intercepts" data.
fn multicenter(a: A) !*Dataset {
    const ds = try a.create(Dataset);
    ds.* = Dataset.init(a, "MultiCenter");
    _ = try ds.addColumn("Center", .num);
    _ = try ds.addColumn("Group", .char);
    _ = try ds.addColumn("N", .num);
    _ = try ds.addColumn("SideEffect", .num);
    const rows = [_][5]f64{
        .{ 1, 32, 14, 33, 18 }, .{ 2, 30, 4, 28, 8 },  .{ 3, 23, 14, 24, 9 }, .{ 4, 22, 7, 22, 10 },
        .{ 5, 20, 6, 21, 12 },  .{ 6, 19, 1, 20, 3 },  .{ 7, 17, 2, 17, 6 },  .{ 8, 16, 7, 15, 9 },
        .{ 9, 13, 1, 14, 5 },   .{ 10, 13, 3, 13, 1 }, .{ 11, 11, 1, 12, 2 }, .{ 12, 10, 1, 9, 0 },
        .{ 13, 9, 2, 9, 6 },    .{ 14, 8, 1, 8, 1 },   .{ 15, 7, 1, 8, 0 },
    };
    for (rows) |r| {
        try ds.appendRow(&.{ .{ .num = r[0] }, .{ .str = "A" }, .{ .num = r[1] }, .{ .num = r[2] } });
        try ds.appendRow(&.{ .{ .num = r[0] }, .{ .str = "B" }, .{ .num = r[3] }, .{ .num = r[4] } });
    }
    return ds;
}

/// MultiCenter stacked twice under _oracle_by = 1, 2 (sorted), as in the
/// reference BY program.
fn stacked(a: A) !*Dataset {
    const base = try multicenter(a);
    const ds = try a.create(Dataset);
    ds.* = Dataset.init(a, "_oracle_input");
    for ([_][]const u8{ "Center", "Group", "N", "SideEffect" }, 0..) |c, k| _ = try ds.addColumn(c, if (k == 1) .char else .num);
    _ = try ds.addColumn("_oracle_by", .num);
    for ([_]f64{ 1, 2 }) |b| for (base.rows.items) |r| try ds.appendRow(&.{ r[0], r[1], r[2], r[3], .{ .num = b } });
    return ds;
}

/// Invented data with a missing covariate (row 3, x), a missing response
/// (row 4) and missing trials (row 7) in two BY groups g = 1, 2.
fn holes(a: A) !*Dataset {
    const ds = try a.create(Dataset);
    ds.* = Dataset.init(a, "mc");
    _ = try ds.addColumn("Center", .num);
    _ = try ds.addColumn("Group", .char);
    for ([_][]const u8{ "N", "SideEffect", "x", "g" }) |c| _ = try ds.addColumn(c, .num);
    const rows = [_]struct { f64, []const u8, f64, f64, f64, f64 }{
        .{ 1, "A", 32, 14, 1.0, 1 },  .{ 1, "B", 33, 18, 2.0, 1 }, .{ 2, "A", 30, 4, nan, 1 },
        .{ 2, "B", 28, nan, 1.5, 1 }, .{ 3, "A", 23, 14, 0.5, 1 }, .{ 3, "B", 24, 9, 0.7, 1 },
        .{ 4, "A", nan, 7, 0.2, 2 },  .{ 4, "B", 22, 10, 0.9, 2 }, .{ 5, "A", 20, 6, 1.1, 2 },
        .{ 5, "B", 21, 12, 1.3, 2 },
    };
    for (rows) |r| try ds.appendRow(&.{ .{ .num = r[0] }, .{ .str = r[1] }, .{ .num = r[2] }, .{ .num = r[3] }, .{ .num = r[4] }, .{ .num = r[5] } });
    return ds;
}

fn empty(a: A) !*Dataset {
    const ds = try a.create(Dataset);
    ds.* = Dataset.init(a, "e");
    _ = try ds.addColumn("Group", .char);
    _ = try ds.addColumn("N", .num);
    _ = try ds.addColumn("SideEffect", .num);
    return ds;
}

const Fixture = struct {
    arena: std.heap.ArenaAllocator,
    lib: Library = undefined,
    fn a(self: *Fixture) A {
        return self.arena.allocator();
    }
    fn init(self: *Fixture) !void {
        self.lib = Library.init(self.a());
        inline for (.{ multicenter, stacked, holes, empty }) |build| {
            const ds = try build(self.a());
            try self.lib.put(ds.name, ds);
        }
    }
    fn cx(self: *Fixture, d: *diag.Diagnostics) @import("../proc.zig").ProcCtx {
        return .{ .arena = self.a(), .lib = &self.lib, .diags = d };
    }
    fn outcome(self: *Fixture, source: []const u8) !struct { rc: u8, out: []const u8, log: []const u8 } {
        diag.resetGap();
        defer diag.resetGap();
        var d = diag.Diagnostics.init(self.a());
        var out: std.ArrayList(u8) = .empty;
        var failed = false;
        bglimm.run(self.cx(&d), &out, try lex.tokenize(self.a(), source, &d)) catch |err| {
            try expectEqual(error.ParseError, err);
            failed = true;
        };
        const rc = diag.exitCode(diag.gapHit(), d.hasErrors());
        try expectEqual(failed, rc != 0);
        return .{ .rc = rc, .out = out.items, .log = try d.render() };
    }
    fn spec(self: *Fixture, d: *diag.Diagnostics, source: []const u8) !bglimm.Spec {
        return bglimm.parse(self.cx(d), try lex.tokenize(self.a(), source, d));
    }
    fn expectFailure(self: *Fixture, source: []const u8, rc: u8, message: []const u8) !void {
        const r = try self.outcome(source);
        try expectEqual(rc, r.rc);
        try expectEqual(@as(usize, 0), r.out.len);
        if (std.mem.indexOf(u8, r.log, message) == null) {
            std.debug.print("log lacks '{s}':\n{s}\n", .{ message, r.log });
            return error.TestUnexpectedResult;
        }
    }
    /// Start tables of one BY group, joined by two blank lines as in SAS.
    fn tables(self: *Fixture, s: bglimm.Spec, g: bglimm.Selected, k: usize) ![]const u8 {
        const al = self.a();
        var out: std.ArrayList(u8) = .empty;
        try bglimm.renderModelInfo(al, &out, s, g, k);
        try out.appendSlice(al, "\n\n");
        const mark = out.items.len;
        try bglimm.renderClassLevels(al, &out, s, g);
        if (out.items.len > mark) try out.appendSlice(al, "\n\n");
        try bglimm.renderNObs(al, &out, s, g);
        try out.appendSlice(al, "\n\n");
        try bglimm.renderPriors(al, &out, s, g);
        return out.items;
    }
};

fn newFixture() Fixture {
    return .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
}

const reference_statement =
    \\proc bglimm data=MultiCenter nmc=1000 thin=2 seed=976352
    \\plots=all nbi=200;
    \\class Center Group;
    \\model SideEffect/N = Group / noint;
    \\random int / subject = Center;
    \\run;
;

// Copied from tests/STAT15.4-oracle/STAT-BGLIMM-001/documented_feature.expected.txt
// (everything before the posterior tables); the Data Set value is substituted
// per program.
fn referenceTables(comptime data_set: []const u8, comptime seed: []const u8) []const u8 {
    return "                  Model Information\n\n" ++
        "Data Set                     " ++ data_set ++ "\n" ++
        "Response Variable            SideEffect               \n" ++
        "Distribution                 Binomial                 \n" ++
        "Link Function                Logit                    \n" ++
        "Fixed Effects Included       Yes                      \n" ++
        "Random Effects Included      Yes                      \n" ++
        "Sampling Algorithm           Gamerman, Conjugate      \n" ++
        "Burn-In Size                 200                      \n" ++
        "Simulation Size              1000                     \n" ++
        "Thinning                     2                        \n" ++
        "Random Number Seed           " ++ seed ++ "\n" ++
        "Number of Threads            1                        \n" ++
        "\n\n" ++
        "                Class Level Information\n \n" ++
        "Class     Levels    Values\n\n" ++
        "Center        15    1 2 3 4 5 6 7 8 9 10 11 12 13 14 15\n" ++
        "Group          2    A B                                \n" ++
        "\n\n" ++
        "        Number of Observations\n\n" ++
        "Number of Observations Read          30\n" ++
        "Number of Observations Used          30\n" ++
        "Number of Events                    155\n" ++
        "Number of Trials                    503\n" ++
        "\n\n" ++
        "Priors for Fixed Effects\n \n" ++
        "Parameter    Prior\n\n" ++
        "Group A      Constant\n" ++
        "Group B      Constant\n" ++
        "\n\n" ++
        "  Priors for Scale and Covariance Parameters\n \n" ++
        "Parameter     Prior\n\n" ++
        "Random Var    Inverse Gamma (Shape=2, Scale=2)\n";
}

test "STAT-BGLIMM-001 documented defaults and explicit settings" {
    var fx = newFixture();
    defer fx.arena.deinit();
    try fx.init();
    var d = diag.Diagnostics.init(fx.a());
    // Defaults, pp.1275-1283.
    const plain = try fx.spec(&d, "proc bglimm data=mc; class Group; model SideEffect/N = Group; run;");
    try expectEqual(@as(f64, 500), plain.nbi);
    try expectEqual(@as(f64, 5000), plain.nmc);
    try expectEqual(@as(f64, 1), plain.thin);
    try expectEqual(@as(f64, 1), plain.nthreads);
    try expectEqual(@as(f64, 200), plain.noclprint_levels);
    try expectEqual(bglimm.Missing.ccmodely, plain.missing);
    try expectEqual(1e4 * std.math.floatEps(f64), plain.singchol);
    try expectEqual(1e4 * std.math.floatEps(f64), plain.singular);
    try expect(plain.seed == null and plain.outpost == null);
    try expect(!plain.samebyseed and !plain.dic and !plain.logpost and !plain.noclprint and !plain.plots and !plain.noint);
    try expectEqualStrings("WORK.MC", plain.data_name);
    try expectEqualStrings("SideEffect", plain.input.ds.columns.items[plain.response].name);
    try expectEqualStrings("N", plain.input.ds.columns.items[plain.trials.?].name);
    try expectEqual(@as(usize, 1), plain.effects.len);
    try expectEqual(@as(usize, 0), plain.randoms.len);
    try expectEqual(@as(usize, 0), plain.by_cols.len);

    // The reference statement.
    const ref = try fx.spec(&d, reference_statement);
    try expectEqualStrings("WORK.MULTICENTER", ref.data_name);
    try expectEqual(@as(f64, 200), ref.nbi);
    try expectEqual(@as(f64, 1000), ref.nmc);
    try expectEqual(@as(f64, 2), ref.thin);
    try expectEqual(@as(f64, 976352), ref.seed.?);
    try expect(ref.plots and ref.noint);
    try expectEqual(@as(usize, 2), ref.class_cols.len);
    try expectEqual(@as(usize, 1), ref.randoms.len);
    try expect(ref.randoms[0].intercept);
    try expectEqualStrings("Center", ref.input.ds.columns.items[ref.randoms[0].subject.?].name);

    // Explicit settings and aliases (NTHIN=, NTHREAD=, MISS=, DIAG=, STATS=).
    const x = try fx.spec(&d,
        \\proc bglimm data=mc nthin=3 nthread=-1 miss=completecase dic logpost samebyseed noclprint=5
        \\  singchol=1e-8 singular=1e-9 seed=-4 stats(alpha=0.1)=all diag=(ess geweke) plots(unpack)=trace;
        \\class Center Group; model SideEffect = Group x / noint; random int Group / subject=Center; random int / sub=Group; by g; run;
    );
    try expectEqual(@as(f64, 3), x.thin);
    try expectEqual(@as(f64, -1), x.nthreads);
    try expectEqual(bglimm.Missing.cc, x.missing);
    try expect(x.dic and x.logpost and x.samebyseed and x.noclprint and x.noclprint_explicit and x.statistics and x.diagnostics and x.plots);
    try expectEqual(@as(f64, 5), x.noclprint_levels);
    try expectEqual(@as(f64, 1e-8), x.singchol);
    try expectEqual(@as(f64, 1e-9), x.singular);
    try expect(x.seed == null); // p.1282: a seed <= 0 takes the clock
    try expect(x.trials == null);
    try expectEqual(@as(usize, 2), x.effects.len);
    try expectEqual(@as(usize, 2), x.randoms.len); // several RANDOM statements (p.1274)
    try expectEqual(@as(usize, 1), x.randoms[0].effects.len);
    try expectEqual(@as(usize, 1), x.by_cols.len);
    // SAS 9.4 probe: SEED=2147483648 is accepted and runs on a clock seed.
    const big = try fx.spec(&d, "proc bglimm data=mc seed=2147483648; class Group; model SideEffect/N = Group; run;");
    try expect(big.seed == null);
    const cc = try fx.spec(&d, "proc bglimm data=mc missing=cc; class Group; model SideEffect/N = Group; run;");
    try expectEqual(bglimm.Missing.cc, cc.missing);
    try expect(!d.hasErrors());
}

test "STAT-BGLIMM-001 invalid declarations are user errors with the SAS wording" {
    var fx = newFixture();
    defer fx.arena.deinit();
    try fx.init();
    const tail = " class Group; model SideEffect/N = Group; run;";
    const cases = [_][2][]const u8{
        .{ "proc bglimm data=mc nmc=0;", "The parameter value 0 is less than the minimum allowed value of 1." },
        .{ "proc bglimm data=mc thin=0;", "The parameter value 0 is less than the minimum allowed value of 1." },
        .{ "proc bglimm data=mc nbi=-1;", "The parameter value -1 is less than the minimum allowed value of 0." },
        .{ "proc bglimm data=mc missing=foo;", "Syntax error, expecting one of the following: CCMODELY, COMPLETECASE." },
        .{ "proc bglimm data=mc order=data;", "Syntax error, expecting one of the following: ;, DATA, DIAGNOSTICS, DIC, LOGPOST, MISSING, NBI, NMC, NOCLPRINT, NTHREADS, OUTPOST, PLOTS, SAMEBYSEED, SEED, SINGCHOL, SINGULAR, STATISTICS, STATS, THIN." },
        .{ "proc bglimm data=nosuch;", "input dataset not found" },
    };
    for (cases) |c| try fx.expectFailure(try std.fmt.allocPrint(fx.a(), "{s}{s}", .{ c[0], tail }), 1, c[1]);
    try fx.expectFailure("proc bglimm data=mc; class Group; run;", 1, "Invalid or missing MODEL statement.");
    try fx.expectFailure("proc bglimm data=mc; class Group; freq x; model SideEffect/N = Group; run;", 1, "Statement is not valid or it is used out of proper order.");
    try fx.expectFailure("proc bglimm data=e; class Group; model SideEffect/N = Group; run;", 1, "No observations exist in the input data set.");
    try fx.expectFailure("proc bglimm data=mc; by descending g; class Group; model SideEffect/N = Group; run;", 1, "not sorted in descending sequence");
    try fx.expectFailure("proc bglimm data=mc; class nosuch; model SideEffect/N = Group; run;", 1, "Variable nosuch not found.");
    try fx.expectFailure("proc bglimm data=mc; class Group; model SideEffect/nosuch = Group; run;", 1, "Variable nosuch not found.");
    try fx.expectFailure("proc bglimm data=mc; class Group; model SideEffect/N = Group; random int / subject=nosuch; run;", 1, "Variable nosuch not found.");
}

test "STAT-BGLIMM-001 valid but unimplemented features are loud gaps" {
    var fx = newFixture();
    defer fx.arena.deinit();
    try fx.init();
    // The unchanged reference statements stop at posterior sampling: rc 2,
    // no listing, no estimate.
    try fx.expectFailure(reference_statement, 2, "posterior sampling (SAS random stream) is not implemented");
    try fx.expectFailure(
        \\proc bglimm data=_oracle_input nmc=1000 thin=2 seed=976352 plots=all nbi=200;
        \\by _oracle_by; class Center Group; model SideEffect/N = Group / noint; random int / subject = Center; run;
    , 2, "posterior sampling");
    const tail = " class Center Group; model SideEffect/N = Group; run;";
    const options = [_][2][]const u8{
        .{ "proc bglimm data=mc outpost=post;", "OUTPOST=" },
        .{ "proc bglimm data=mc nmc=10.5;", "non-integer nmc=" },
        .{ "proc bglimm data=mc nthreads=0;", "NTHREADS=0" },
        .{ "proc bglimm data=mc seed=1.5;", "non-integer SEED=" },
        .{ "proc bglimm data=mc singular=0;", "non-positive singular=" },
        .{ "proc bglimm data=mc data=mc;", "repeated DATA=" },
    };
    for (options) |c| try fx.expectFailure(try std.fmt.allocPrint(fx.a(), "{s}{s}", .{ c[0], tail }), 2, c[1]);
    const stmts = [_][2][]const u8{
        .{ "class Group(ref='A'); model SideEffect/N = Group;", "CLASS variable options" },
        .{ "class Group / desc; model SideEffect/N = Group;", "CLASS global options" },
        .{ "class Group; model SideEffect/N = Group / dist=poisson;", "MODEL option dist" },
        .{ "class Group; model SideEffect(event='1') = Group;", "MODEL response options" },
        .{ "class Group Center; model SideEffect/N = Group*Center;", "other than main effects" },
        .{ "class Group; model SideEffect/N = Group; random int / subject=Center;", "SUBJECT= variable that is not a CLASS" },
        .{ "class Group Center; model SideEffect/N = Group; random int / subject=Center type=un;", "RANDOM option type" },
        .{ "class Group; model SideEffect/N = Group; random x;", "continuous RANDOM effect" },
        .{ "class Group; model SideEffect/N = Group; repeated Group;", "repeated statement" },
        .{ "class Group; model SideEffect/N = Group; estimate 'd' Group 1 -1;", "estimate statement" },
        .{ "model SideEffect/N = x; class Group;", "CLASS statement after MODEL" },
        .{ "class Group; model SideEffect/N = Group; model SideEffect/N = x;", "second MODEL" },
    };
    for (stmts) |c| try fx.expectFailure(try std.fmt.allocPrint(fx.a(), "proc bglimm data=mc; {s} run;", .{c[0]}), 2, c[1]);
}

test "STAT-BGLIMM-001 reference start tables and BY boundaries match SAS" {
    var fx = newFixture();
    defer fx.arena.deinit();
    try fx.init();
    var d = diag.Diagnostics.init(fx.a());
    const s = try fx.spec(&d, reference_statement);
    const groups = try bglimm.plan(fx.cx(&d), s);
    try expectEqual(@as(usize, 1), groups.len);
    try expectEqualStrings(referenceTables("WORK.MULTICENTER         ", "976352                   "), try fx.tables(s, groups[0], 0));

    // statement_by: two identical BY groups, the same counts and levels;
    // group 1 carries SEED=, group 2 a seed continued from the SAS stream
    // (1234740652 in the reference), which opensas cannot know.
    const b = try fx.spec(&d,
        \\proc bglimm data=_oracle_input nmc=1000 thin=2 seed=976352 plots=all nbi=200;
        \\by _oracle_by; class Center Group; model SideEffect/N = Group / noint; random int / subject = Center; run;
    );
    const bg = try bglimm.plan(fx.cx(&d), b);
    try expectEqual(@as(usize, 2), bg.len);
    try expectEqualStrings(referenceTables("WORK._ORACLE_INPUT       ", "976352                   "), try fx.tables(b, bg[0], 0));
    for (bg) |g| {
        try expectEqual(@as(usize, 30), g.read);
        try expectEqual(@as(usize, 30), g.used);
        try expectEqual(@as(f64, 155), g.events);
        try expectEqual(@as(f64, 503), g.trials);
    }
    var out: std.ArrayList(u8) = .empty;
    try std.testing.expectError(error.Unverified, bglimm.renderModelInfo(fx.a(), &out, b, bg[1], 1));
    // SAMEBYSEED (p.1282; SAS probe P11) repeats SEED= in every group.
    var same = b;
    same.samebyseed = true;
    try bglimm.renderModelInfo(fx.a(), &out, same, bg[1], 1);
    try expect(std.mem.indexOf(u8, out.items, "Random Number Seed           976352") != null);
    // Only the last BY statement is used (p.1283).
    const last = try fx.spec(&d, "proc bglimm data=mc; by Group; class Group; model SideEffect/N = Group; by g; run;");
    try expectEqualStrings("g", last.input.ds.columns.items[last.by_cols[0]].name);
    try expect(!d.hasErrors());
}

test "STAT-BGLIMM-001 missing values: CCMODELY and CC selection match SAS" {
    var fx = newFixture();
    defer fx.arena.deinit();
    try fx.init();
    var d = diag.Diagnostics.init(fx.a());
    const src = "proc bglimm data=mc nmc=10 nbi=0 seed=1 plots=none{s}; class Center Group; model SideEffect/N = Group x / noint; random int / subject=Center; run;";
    // SAS probe P1 (default MISSING=CCMODELY): missing x and missing N drop
    // rows 3 and 7; the missing response of row 4 is used and modelled
    // ("Direct" sampling) but not summed.
    const s = try fx.spec(&d, try std.fmt.allocPrint(fx.a(), src, .{""}));
    const g = (try bglimm.plan(fx.cx(&d), s))[0];
    try expectEqual(@as(usize, 1), g.invalid);
    try expectEqual(@as(usize, 1), g.missing_responses);
    try expectEqualStrings(
        "                  Model Information\n\n" ++
            "Data Set                     WORK.MC                  \n" ++
            "Response Variable            SideEffect               \n" ++
            "Distribution                 Binomial                 \n" ++
            "Link Function                Logit                    \n" ++
            "Fixed Effects Included       Yes                      \n" ++
            "Random Effects Included      Yes                      \n" ++
            "Sampling Algorithm           Gamerman, Conjugate,     \n" ++
            "                             Direct                   \n" ++
            "Burn-In Size                 0                        \n" ++
            "Simulation Size              10                       \n" ++
            "Thinning                     1                        \n" ++
            "Random Number Seed           1                        \n" ++
            "Number of Threads            1                        \n" ++
            "\n\n" ++
            "   Class Level Information\n \n" ++
            "Class     Levels    Values\n\n" ++
            "Center         5    1 2 3 4 5\n" ++
            "Group          2    A B      \n" ++
            "\n\n" ++
            "        Number of Observations\n\n" ++
            "Number of Observations Read          10\n" ++
            "Number of Observations Used           8\n" ++
            "Number of Events                     83\n" ++
            "Number of Trials                    175\n" ++
            "\n\n" ++
            "Priors for Fixed Effects\n \n" ++
            "Parameter    Prior\n\n" ++
            "Group A      Constant\n" ++
            "Group B      Constant\n" ++
            "x            Constant\n" ++
            "\n\n" ++
            "  Priors for Scale and Covariance Parameters\n \n" ++
            "Parameter     Prior\n\n" ++
            "Random Var    Inverse Gamma (Shape=2, Scale=2)\n",
        try fx.tables(s, g, 0),
    );
    // The SAS warning for the invalid trials row.
    const log = try d.render();
    try expect(std.mem.indexOf(u8, log, "Some observations with invalid response values have been deleted. Either the number of trials was less than or equal to zero or less than the number of events, or the number of events was negative.") != null);

    // SAS probe P2 (MISSING=CC): the missing response is dropped too.
    const c = try fx.spec(&d, try std.fmt.allocPrint(fx.a(), src, .{" missing=cc"}));
    const gc = (try bglimm.plan(fx.cx(&d), c))[0];
    try expectEqual(@as(usize, 10), gc.read);
    try expectEqual(@as(usize, 7), gc.used);
    try expectEqual(@as(f64, 83), gc.events);
    try expectEqual(@as(f64, 175), gc.trials);
    var out: std.ArrayList(u8) = .empty;
    try bglimm.renderModelInfo(fx.a(), &out, c, gc, 0);
    try expect(std.mem.indexOf(u8, out.items, "Sampling Algorithm           Gamerman, Conjugate      \n") != null);

    // SAS probe P11 (BY g, MISSING=CC, NOCLPRINT, SAMEBYSEED): 6/5 events
    // 59 trials 142; 4/3 events 28 trials 63; no class table.
    const b = try fx.spec(&d, "proc bglimm data=mc nmc=10 nbi=0 seed=5 plots=none noclprint samebyseed missing=cc; by g; class Center Group; model SideEffect/N = Group / noint; random int / subject=Center; run;");
    const bg = try bglimm.plan(fx.cx(&d), b);
    try expectEqual(@as(usize, 2), bg.len);
    try expectEqual(@as(usize, 6), bg[0].read);
    try expectEqual(@as(usize, 5), bg[0].used);
    try expectEqual(@as(f64, 59), bg[0].events);
    try expectEqual(@as(f64, 142), bg[0].trials);
    try expectEqual(@as(usize, 4), bg[1].read);
    try expectEqual(@as(usize, 3), bg[1].used);
    try expectEqual(@as(f64, 28), bg[1].events);
    try expectEqual(@as(f64, 63), bg[1].trials);
    out.clearRetainingCapacity();
    try bglimm.renderClassLevels(fx.a(), &out, b, bg[0]);
    try expectEqual(@as(usize, 0), out.items.len);
    try bglimm.renderNObs(fx.a(), &out, b, bg[1]);
    try expectEqualStrings(
        "        Number of Observations\n\n" ++
            "Number of Observations Read           4\n" ++
            "Number of Observations Used           3\n" ++
            "Number of Events                     28\n" ++
            "Number of Trials                     63\n",
        out.items,
    );
    // The BY-group note follows the warning (probe log, group g=2).
    try expect(std.mem.indexOf(u8, try d.render(), "The above message was for the following BY group:\n      g=2") != null);

    // SAS probe P13 (no RANDOM, intercept, missing response): 10 read,
    // 9 used, events 87, trials 205.
    const p = try fx.spec(&d, "proc bglimm data=mc nmc=10 plots=none; class Group; model SideEffect/N = Group; run;");
    const gp = (try bglimm.plan(fx.cx(&d), p))[0];
    try expectEqual(@as(usize, 9), gp.used);
    try expectEqual(@as(f64, 87), gp.events);
    try expectEqual(@as(f64, 205), gp.trials);
}
