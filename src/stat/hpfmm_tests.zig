//! STAT-HPFMM-001 permanent checks: declarations, defaults, roles, observation
//! selection, BY boundaries, the estimation-independent tables and the
//! execution boundary. Data are invented, except the published yeast counts
//! of the Chapter 58 Getting Started, whose tables are checked against the SAS
//! 9.4 reference listing of this ticket. Expected counts, layouts and messages
//! for the invented `probe` data come from a batched SAS 9.4 run of PROC HPFMM
//! (2026-11-28).
const std = @import("std");
const diag = @import("../diag.zig");
const lex = @import("../lexer.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Library = @import("../exec.zig").Library;
const fmm = @import("fmm.zig");
const hpfmm = @import("hpfmm.zig");
const A = std.mem.Allocator;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const expectEqualStrings = std.testing.expectEqualStrings;
const nan = std.math.nan(f64);

/// Columns y count n f w g (invented; same rows as the SAS run).
fn probe(a: A) !*Dataset {
    const ds = try a.create(Dataset);
    ds.* = Dataset.init(a, "a");
    for ([_][]const u8{ "y", "count", "n", "f", "w" }) |c| _ = try ds.addColumn(c, .num);
    _ = try ds.addColumn("g", .char);
    const rows = [_]struct { f64, f64, f64, f64, f64, []const u8 }{
        .{ 1.2, 0, 5, 2, 1, "A" },
        .{ 2.5, 1, 5, 1, 2, "A" },
        .{ nan, 2, 5, 1, 1, "B" },
        .{ 3.1, 3, 5, nan, 1, "B" },
        .{ 4.0, 4, 5, 0.5, 1, "A" },
        .{ 2.2, 6, 5, 1.7, 1, "B" },
        .{ 5.5, 2, nan, 1, 1, "A" },
        .{ 1.1, 1, 5, 1, 0, "B" },
        .{ 0.7, 1, 5, 1, nan, "A" },
        .{ 3.3, -1, 5, 1, -2, "B" },
        .{ 2.9, 2, 0, 3, 1, "A" },
        .{ 1.5, 2, 5, 2, 1, "B" },
    };
    for (rows) |r| try ds.appendRow(&.{ .{ .num = r[0] }, .{ .num = r[1] }, .{ .num = r[2] }, .{ .num = r[3] }, .{ .num = r[4] }, .{ .str = r[5] } });
    return ds;
}

/// Yeast counts (published sample) duplicated into BY groups b=1,2 as the
/// statement_by reference case does.
fn yeast(a: A) !*Dataset {
    const ds = try a.create(Dataset);
    ds.* = Dataset.init(a, "yeast");
    for ([_][]const u8{ "count", "f", "n", "b" }) |c| _ = try ds.addColumn(c, .num);
    const rows = [_][2]f64{ .{ 0, 213 }, .{ 1, 128 }, .{ 2, 37 }, .{ 3, 18 }, .{ 4, 3 }, .{ 5, 1 } };
    for ([_]f64{ 1, 2 }) |b| for (rows) |r| try ds.appendRow(&.{ .{ .num = r[0] }, .{ .num = r[1] }, .{ .num = 5 }, .{ .num = b } });
    return ds;
}

fn empty(a: A) !*Dataset {
    const ds = try a.create(Dataset);
    ds.* = Dataset.init(a, "e");
    _ = try ds.addColumn("y", .num);
    _ = try ds.addColumn("f", .num);
    return ds;
}

const Fixture = struct {
    arena: std.heap.ArenaAllocator,
    lib: Library = undefined,
    fn a(self: *Fixture) A {
        return self.arena.allocator();
    }
    fn init(self: *Fixture, comptime builds: []const *const fn (A) anyerror!*Dataset) !void {
        self.lib = Library.init(self.a());
        inline for (builds) |build| {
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
        hpfmm.run(self.cx(&d), &out, try lex.tokenize(self.a(), source, &d)) catch |err| {
            try expectEqual(error.ParseError, err);
            failed = true;
        };
        const rc = diag.exitCode(diag.gapHit(), d.hasErrors());
        try expectEqual(failed, rc != 0);
        return .{ .rc = rc, .out = out.items, .log = try d.render() };
    }
    fn spec(self: *Fixture, d: *diag.Diagnostics, source: []const u8) !hpfmm.Spec {
        return hpfmm.parse(self.cx(d), try lex.tokenize(self.a(), source, d));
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
};

fn newFixture() Fixture {
    return .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
}

/// Trailing blanks of every line removed (multiline literals cannot keep them).
fn rstrip(a: A, text: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var lines = std.mem.splitScalar(u8, text, '\n');
    var first = true;
    while (lines.next()) |line| {
        if (!first) try out.append(a, '\n');
        first = false;
        try out.appendSlice(a, std.mem.trimEnd(u8, line, " "));
    }
    return out.items;
}

test "STAT-HPFMM-001 declarations defaults and explicit settings" {
    var fx = newFixture();
    defer fx.arena.deinit();
    try fx.init(&.{probe});
    var d = diag.Diagnostics.init(fx.a());
    const plain = (try fx.spec(&d, "proc hpfmm; model y = ;")).base;
    try expectEqual(@as(usize, 0), plain.model.response);
    try expectEqual(fmm.Distribution.normal, plain.model.distribution());
    try expectEqual(@as(usize, 1), plain.model.k);
    try expect(plain.frequency == null and plain.weight == null and plain.seed == null and plain.partial == null);
    try expectEqual(fmm.Exclusion.all, plain.exclusion);
    try expectEqual(fmm.Technique.quanew, plain.technique);
    try expectEqual(fmm.Criterion.bic, plain.criterionValue());
    try expectEqual(fmm.ParmStyle.label, plain.parmStyle());
    try expectEqual(@as(f64, 20), plain.namelen);
    try expectEqual(@as(f64, 200), plain.maxIter());
    try expectEqual(@as(f64, 500), plain.maxFunc());
    try expectEqual(@as(f64, 1e-8), plain.gconv);
    try expectEqual(@as(f64, 1e-5), plain.absgconv);
    try expectEqual(@as(f64, 0), plain.absfconv);
    try expectEqual(@as(f64, -1e20), plain.invalidlogl);
    try expectEqualStrings("WORK.A", plain.data_name);

    const fullh = try fx.spec(&d,
        \\proc hpfmm data=a seed=314159 exclude=any namelen=200 crit=grad tech=newrap parmstyle=effect hessian
        \\  cinfo corr cov covi fitdetails itdetail noclprint=5 noitprint noprint nocenter plots=none
        \\  abstol=-1e10 absftol=1e-3 absgtol=1e-4 ftol=1e-6 ftol2=1e-7 gtol=1e-9 maxit=7 maxfu=9 minit=2 maxtime=30
        \\  invalidlogl=-1e10 singchol=1e-10 singres=1e-11 singular=1e-9 zeroprob=1e-6;
        \\model count/n = / k=2 dist=binomial; freq f; weight w; id g y; id n; by g; by descending g notsorted;
        \\performance nthreads=1;
    );
    const full = fullh.base;
    try expect(fullh.hessian);
    try expectEqual(@as(?u32, 1), fullh.perf.nthreads);
    try expectEqual(@as(?usize, 2), full.model.trials);
    try expectEqual(@as(usize, 2), full.model.k);
    try expectEqual(@as(?usize, 3), full.frequency);
    try expectEqual(@as(?usize, 4), full.weight);
    try std.testing.expectEqualSlices(usize, &.{ 5, 0, 2 }, full.id);
    try expectEqual(@as(?f64, 314159), full.seed);
    try expectEqual(fmm.Exclusion.any, full.exclusion);
    try expectEqual(@as(f64, 200), full.namelen);
    try expectEqual(fmm.Criterion.gradient, full.criterionValue());
    try expectEqual(fmm.Technique.newrap, full.technique);
    try expectEqual(fmm.ParmStyle.effect, full.parmStyle());
    try expect(full.componentinfo and full.corr and full.cov and full.covi and full.fitdetails and full.itdetails);
    try expect(full.noclprint and full.noitprint and full.noprint and full.nocenter and full.plots and full.notsorted);
    try expectEqual(@as(?f64, 5), full.noclprint_levels);
    try expectEqual(@as(?f64, -1e10), full.absconv);
    try expectEqual(@as(f64, 7), full.maxIter());
    try expectEqual(@as(f64, 9), full.maxFunc());
    try expectEqual(@as(?f64, 1e-6), full.zeroprob);
    // Only the last BY statement is used (p.4553).
    try std.testing.expectEqualSlices(usize, &.{5}, full.by_cols);
    try std.testing.expectEqualSlices(bool, &.{true}, full.by_desc);

    const nm = (try fx.spec(&d, "proc hpfmm technique=nmsimp crit=ll; model count = / dist=poisson k=3;")).base;
    try expectEqual(@as(f64, 1000), nm.maxIter());
    try expectEqual(@as(f64, 3000), nm.maxFunc());
    try expectEqual(fmm.Criterion.logl, nm.criterionValue());
    const cg = (try fx.spec(&d, "proc hpfmm tech=congra seed=0; model count/n=;")).base;
    try expectEqual(@as(f64, 400), cg.maxIter());
    try expectEqual(fmm.Distribution.binomial, cg.model.distribution());
    try expect(cg.seed == null); // p.4530: SEED<=0 takes the clock
    try expect(!d.hasErrors());
}

test "STAT-HPFMM-001 invalid declarations stop the step (rc 1)" {
    var fx = newFixture();
    defer fx.arena.deinit();
    try fx.init(&.{probe});
    // Messages from the batched SAS 9.4 run of PROC HPFMM, 2026-11-28.
    try fx.expectFailure("proc hpfmm data=a seed=1; run;", 1, "Invalid or missing MODEL statement.");
    try fx.expectFailure("proc hpfmm data=a seed=1 namelen=10; model y = / k=2; run;", 1, "The parameter value 10 is not within the required range of 20 and 200.");
    try fx.expectFailure("proc hpfmm data=a seed=1 namelen=300; model y = ; run;", 1, "The parameter value 300 is not within the required range of 20 and 200.");
    try fx.expectFailure("proc hpfmm data=a seed=1; model y = / k=2; freq g; run;", 1, "The variable 'g' from data source WORK.A.DATA has been specified in the FREQ statement but is not a numeric variable.");
    try fx.expectFailure("proc hpfmm data=a; model y=; weight g; run;", 1, "The variable 'g' from data source WORK.A.DATA has been specified in the WEIGHT statement but is not a numeric variable.");
    try fx.expectFailure("proc hpfmm data=a exclusion=foo; model y=; run;", 1, "Syntax error, expecting one of the following: ALL, ANY, NONE.");
    try fx.expectFailure("proc hpfmm data=a order=data; model y=; run;", 1, "Syntax error, expecting one of the following: ;, (, ABSCONV, ABSFCONV,");
    try fx.expectFailure("proc hpfmm data=a criterion=dic; model y=; run;", 1, "Syntax error, expecting one of the following: AIC, AICC, BIC, GRAD, GRADIENT, LL, LOGL, PEARSON.");
    try fx.expectFailure("proc hpfmm data=a seed=1; model y = / k=2; weight w; weight f; run;", 1, "Only one WEIGHT statement can be specified.");
    const both = try fx.outcome("proc hpfmm data=a seed=1; model y = / k=2; freq f; freq n; weight w; weight f; run;");
    try expectEqual(@as(u8, 1), both.rc);
    const w = std.mem.indexOf(u8, both.log, "Only one WEIGHT statement can be specified.").?;
    const f = std.mem.indexOf(u8, both.log, "Only one FREQ statement can be specified.").?;
    try expect(w < f);
    // BY order error (SAS: "Data set WORK.A is not sorted in ascending sequence.").
    try fx.expectFailure("proc hpfmm data=a; by g; model y=; run;", 1, "is not sorted in ascending sequence.");
    // opensas-side validation of documented ranges.
    try fx.expectFailure("proc hpfmm data=a; model y = / k=0; run;", 1, "K= must be a positive integer");
    try fx.expectFailure("proc hpfmm data=a zeroprob=2; model y=; run;", 1, "ZEROPROB= must be between 0 and 1");
    try fx.expectFailure("proc hpfmm data=a; model nope=; run;", 1, "Variable nope not found.");
    try fx.expectFailure("proc hpfmm data=a; model y=; id nope; run;", 1, "Variable nope not found.");
    try fx.expectFailure("proc hpfmm data=a; model y=; performance bogus; run;", 1, "invalid PERFORMANCE option bogus");
}

test "STAT-HPFMM-001 valid but unimplemented features gap visibly (rc 2)" {
    var fx = newFixture();
    defer fx.arena.deinit();
    try fx.init(&.{probe});
    try fx.expectFailure("proc hpfmm data=a; class g; model y = g; run;", 2, "CLASS statement (STAT-HPFMM-003)");
    try fx.expectFailure("proc hpfmm data=a; model y = count; run;", 2, "MODEL effects (STAT-HPFMM-003/004)");
    try fx.expectFailure("proc hpfmm data=a; model y = ; model + ; run;", 2, "several MODEL statements");
    try fx.expectFailure("proc hpfmm data=a; model y = / kmax=3; run;", 2, "MODEL option kmax");
    try fx.expectFailure("proc hpfmm data=a; model y = / dist=gamma; run;", 2, "MODEL DIST=gamma");
    try fx.expectFailure("proc hpfmm data=a; model y = ; bayes; run;", 2, "BAYES statement (STAT-HPFMM-009)");
    try fx.expectFailure("proc hpfmm data=a; model y = ; output out=o; run;", 2, "OUTPUT statement (STAT-HPFMM-010)");
    try fx.expectFailure("proc hpfmm data=a; model y = ; probmodel count; run;", 2, "PROBMODEL statement (STAT-HPFMM-003)");
    try fx.expectFailure("proc hpfmm data=a; model y = / k=2; restrict int 1 (1) -1 (2); run;", 2, "RESTRICT statement (STAT-HPFMM-008)");
    try fx.expectFailure("proc hpfmm data=a; model y = ; performance nthreads=4; run;", 2, "PERFORMANCE nthreads=4 is not implemented");
    try fx.expectFailure("proc hpfmm data=a exclusion=none; model count/n = / k=2; run;", 2, "EXCLUSION=NONE");
    try fx.expectFailure("proc hpfmm data=a partial=f; model y = / k=2; run;", 2, "PARTIAL= component membership (STAT-HPFMM-005)");
    try fx.expectFailure("proc hpfmm data=a fmtlibxml=x; model y = ; run;", 2, "FMTLIBXML=");
    try fx.expectFailure("proc hpfmm data=a covb; model y = ; run;", 2, "undocumented option covb");
    try fx.expectFailure("proc hpfmm data=a; model y(descending) = ; run;", 2, "MODEL response options");
    try fx.expectFailure("proc hpfmm data=a; model g = ; run;", 2, "a character response");
    // The default path stops at estimation, before any listing.
    try fx.expectFailure("proc hpfmm data=a seed=1; model count/n = / k=2; freq f; run;", 2, "maximum likelihood estimation of the mixture model (STAT-HPFMM-002) is not implemented");
}

fn groupsOf(fx: *Fixture, source: []const u8) ![]fmm.Selected {
    var d = diag.Diagnostics.init(fx.a());
    const s = try fx.spec(&d, source);
    return hpfmm.plan(fx.cx(&d), s.base);
}

test "STAT-HPFMM-001 observation selection matches SAS counts" {
    var fx = newFixture();
    defer fx.arena.deinit();
    try fx.init(&.{probe});
    // P1: 12 read, 6 used, frequencies 14/8, 9 events, 40 trials.
    const p1 = (try groupsOf(&fx, "proc hpfmm data=a seed=1; model count/n = / k=2; freq f;"))[0];
    try expectEqual(@as(usize, 12), p1.read);
    try expectEqual(@as(usize, 6), p1.used);
    try expectEqual(@as(f64, 14), p1.freq_read);
    try expectEqual(@as(f64, 8), p1.freq_used);
    try expectEqual(@as(f64, 9), p1.events);
    try expectEqual(@as(f64, 40), p1.trials);
    // P2: 6 used, frequencies 14/10. P3: 8. P4: 11. P13 Poisson: 11.
    const p2 = (try groupsOf(&fx, "proc hpfmm data=a seed=1; model y = / k=2; freq f; weight w;"))[0];
    try expectEqual(@as(usize, 6), p2.used);
    try expectEqual(@as(f64, 14), p2.freq_read);
    try expectEqual(@as(f64, 10), p2.freq_used);
    try expectEqual(@as(usize, 8), (try groupsOf(&fx, "proc hpfmm data=a seed=1; model y = / k=2; weight w; id g;"))[0].used);
    try expectEqual(@as(usize, 11), (try groupsOf(&fx, "proc hpfmm data=a; model y = ;"))[0].used);
    try expectEqual(@as(usize, 11), (try groupsOf(&fx, "proc hpfmm data=a seed=1; model count = / dist=poisson k=2;"))[0].used);
    // P8 BY g NOTSORTED: ten groups in data order (A A | B B | A | B | ...).
    const p8 = try groupsOf(&fx, "proc hpfmm data=a seed=1 noitprint; by g notsorted; model y = ;");
    try expectEqual(@as(usize, 10), p8.len);
    const read = [_]usize{ 2, 2, 1, 1, 1, 1, 1, 1, 1, 1 };
    const used = [_]usize{ 2, 1, 1, 1, 1, 1, 1, 1, 1, 1 };
    for (p8, read, used) |g, r, u| {
        try expectEqual(r, g.read);
        try expectEqual(u, g.used);
    }
}

test "STAT-HPFMM-001 opening, Model Information and Number of Observations tables" {
    var fx = newFixture();
    defer fx.arena.deinit();
    try fx.init(&.{ yeast, probe });
    var d = diag.Diagnostics.init(fx.a());
    // Text of statement_by.expected.txt (SAS 9.4) per BY group; only the
    // machine-specific thread count differs (opensas: one thread, truthful).
    const s = (try fx.spec(&d, "proc hpfmm data=yeast seed=314159; by b; model count/n = / k=2; freq f;")).base;
    var out: std.ArrayList(u8) = .empty;
    try hpfmm.renderOpening(fx.a(), &out, s);
    try expectEqualStrings(
        \\
        \\The HPFMM Procedure
        \\
        \\      Performance Information
        \\
        \\Execution Mode       Single-Machine
        \\Number of Threads    1
        \\
        \\
        \\         Data Access Information
        \\
        \\Data          Engine    Role     Path
        \\
        \\WORK.YEAST    V9        Input    On Client
        \\
    , try rstrip(fx.a(), out.items));
    const groups = try hpfmm.plan(fx.cx(&d), s);
    try expectEqual(@as(usize, 2), groups.len);
    for (groups) |g| {
        out = .empty;
        try hpfmm.renderModelInfo(fx.a(), &out, s);
        try out.appendSlice(fx.a(), "\n\n");
        try hpfmm.renderNObs(fx.a(), &out, s, g);
        var lines = std.mem.splitScalar(u8, out.items, '\n');
        var k: usize = 0;
        while (lines.next()) |line| : (k += 1) if (k >= 2 and k <= 11) try expectEqual(@as(usize, 49), line.len);
        try expectEqualStrings(
            \\                Model Information
            \\
            \\Data Set                      WORK.YEAST
            \\Response Variable (Events)    count
            \\Response Variable (Trials)    n
            \\Frequency Variable            f
            \\Type of Model                 Homogeneous Mixture
            \\Distribution                  Binomial
            \\Components                    2
            \\Link Function                 Logit
            \\Estimation Method             Maximum Likelihood
            \\Random Number Seed            314159
            \\
            \\
            \\Number of Observations Read               6
            \\Number of Observations Used               6
            \\Sum of Frequencies Read                 400
            \\Sum of Frequencies Used                 400
            \\Number of Events                        273
            \\Number of Trials                       2000
            \\
        , try rstrip(fx.a(), out.items));
    }
    // P8 group 1 of the SAS run: K=1 with SEED= shows the seed.
    const p8 = (try fx.spec(&d, "proc hpfmm data=a seed=1 noitprint; by g notsorted; model y = ;")).base;
    out = .empty;
    try hpfmm.renderModelInfo(fx.a(), &out, p8);
    try hpfmm.renderNObs(fx.a(), &out, p8, (try hpfmm.plan(fx.cx(&d), p8))[1]);
    try expectEqualStrings(
        \\              Model Information
        \\
        \\Data Set              WORK.A
        \\Response Variable     y
        \\Type of Model         Generalized Linear (GLM)
        \\Distribution          Normal
        \\Components            1
        \\Link Function         Identity
        \\Estimation Method     Maximum Likelihood
        \\Random Number Seed    1
        \\Number of Observations Read               2
        \\Number of Observations Used               1
        \\
    , try rstrip(fx.a(), out.items));
    // P2 of the SAS run: WEIGHT row before FREQ row.
    const p2 = (try fx.spec(&d, "proc hpfmm data=a seed=1; model y = / k=2; freq f; weight w;")).base;
    out = .empty;
    try hpfmm.renderModelInfo(fx.a(), &out, p2);
    try hpfmm.renderNObs(fx.a(), &out, p2, (try hpfmm.plan(fx.cx(&d), p2))[0]);
    try expectEqualStrings(
        \\            Model Information
        \\
        \\Data Set              WORK.A
        \\Response Variable     y
        \\Weight Variable       w
        \\Frequency Variable    f
        \\Type of Model         Homogeneous Mixture
        \\Distribution          Normal
        \\Components            2
        \\Link Function         Identity
        \\Estimation Method     Maximum Likelihood
        \\Random Number Seed    1
        \\Number of Observations Read              12
        \\Number of Observations Used               6
        \\Sum of Frequencies Read                  14
        \\Sum of Frequencies Used                  10
        \\
    , try rstrip(fx.a(), out.items));
    // P4: K=1 without SEED= has no seed row. A mixture without SEED= prints a
    // clock seed: refused, not invented.
    const p4 = (try fx.spec(&d, "proc hpfmm data=a; model y = ;")).base;
    out = .empty;
    try hpfmm.renderModelInfo(fx.a(), &out, p4);
    try expect(std.mem.indexOf(u8, out.items, "Random Number Seed") == null);
    const clock = (try fx.spec(&d, "proc hpfmm data=a; model y = / k=2;")).base;
    try std.testing.expectError(error.Unverified, hpfmm.renderModelInfo(fx.a(), &out, clock));
    try expect(!d.hasErrors());
}

test "STAT-HPFMM-001 empty input lists the start tables and warns (rc 0)" {
    var fx = newFixture();
    defer fx.arena.deinit();
    try fx.init(&.{empty});
    // E5 of the SAS run (thread count truthful).
    const r = try fx.outcome("proc hpfmm data=e seed=1; model y = / k=2; run;");
    try expectEqual(@as(u8, 0), r.rc);
    try expectEqualStrings(
        \\
        \\The HPFMM Procedure
        \\
        \\      Performance Information
        \\
        \\Execution Mode       Single-Machine
        \\Number of Threads    1
        \\
        \\
        \\       Data Access Information
        \\
        \\Data      Engine    Role     Path
        \\
        \\WORK.E    V9        Input    On Client
        \\
        \\
        \\            Model Information
        \\
        \\Data Set              WORK.E
        \\Response Variable     y
        \\Type of Model         Homogeneous Mixture
        \\Distribution          Normal
        \\Components            2
        \\Link Function         Identity
        \\Estimation Method     Maximum Likelihood
        \\Random Number Seed    1
        \\
        \\
        \\Number of Observations Read               0
        \\Number of Observations Used               0
        \\
    , try rstrip(fx.a(), r.out));
    try expect(std.mem.indexOf(u8, r.log, "The HPFMM procedure is executing in single-machine mode.") != null);
    try expect(std.mem.indexOf(u8, r.log, "WARNING: There are no usable observations for this model. This might be caused by support violations of the observations.") != null);
    // Unestablished empty-input variants stay loud.
    try fx.expectFailure("proc hpfmm data=e seed=1; model y = / k=2; freq f; run;", 2, "without observations are not verified");
    try fx.expectFailure("proc hpfmm data=e seed=1; by y; model y = ; run;", 2, "BY processing of an input data set without observations");
}
