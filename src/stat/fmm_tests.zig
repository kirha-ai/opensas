//! STAT-FMM-001 permanent checks: declarations, defaults, roles, observation
//! selection (FREQ p.2996, WEIGHT p.3015, EXCLUSION=ALL p.2963), BY
//! boundaries, the two estimation-independent tables and the execution
//! boundary (gap before any listing). Data are invented, except the published
//! yeast counts of the chapter's Getting Started, whose tables are checked
//! against the SAS 9.4 reference listing of this ticket. Expected counts for
//! the invented `probe` data come from a batched SAS 9.4 run (2026-11-28).
const std = @import("std");
const diag = @import("../diag.zig");
const lex = @import("../lexer.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Library = @import("../exec.zig").Library;
const fmm = @import("fmm.zig");
const A = std.mem.Allocator;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const nan = std.math.nan(f64);

/// Columns y count n f w g (invented).
fn probe(a: A) !*Dataset {
    const ds = try a.create(Dataset);
    ds.* = Dataset.init(a, "a");
    for ([_][]const u8{ "y", "count", "n", "f", "w" }) |c| _ = try ds.addColumn(c, .num);
    _ = try ds.addColumn("g", .char);
    const rows = [_]struct { f64, f64, f64, f64, f64, []const u8 }{
        .{ 1.2, 0, 5, 2, 1, "A" },
        .{ 2.5, 1, 5, 1, 2, "A" },
        .{ nan, 2, 5, 1, 1, "B" }, // missing y
        .{ 3.1, 3, 5, nan, 1, "B" }, // missing FREQ
        .{ 4.0, 4, 5, 0.5, 1, "A" }, // FREQ truncates to 0
        .{ 2.2, 6, 5, 1.7, 1, "B" }, // events > trials; FREQ 1
        .{ 5.5, 2, nan, 1, 1, "A" }, // missing trials
        .{ 1.1, 1, 5, 1, 0, "B" }, // zero weight
        .{ 0.7, 1, 5, 1, nan, "A" }, // missing weight
        .{ 3.3, -1, 5, 1, -2, "B" }, // negative events/count, weight
        .{ 2.9, 2, 0, 3, 1, "A" }, // zero trials
        .{ 1.5, 2, 5, 2, 1, "B" },
    };
    for (rows) |r| try ds.appendRow(&.{ .{ .num = r[0] }, .{ .num = r[1] }, .{ .num = r[2] }, .{ .num = r[3] }, .{ .num = r[4] }, .{ .str = r[5] } });
    return ds;
}

/// Yeast counts, SAS/STAT 15.4 FMM Getting Started (published sample), with
/// `b` duplicating the rows into two BY groups as the statement_by case does.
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
        fmm.run(self.cx(&d), &out, try lex.tokenize(self.a(), source, &d)) catch |err| {
            try expectEqual(error.ParseError, err);
            failed = true;
        };
        const rc = diag.exitCode(diag.gapHit(), d.hasErrors());
        try expectEqual(failed, rc != 0);
        return .{ .rc = rc, .out = out.items, .log = try d.render() };
    }
    fn spec(self: *Fixture, d: *diag.Diagnostics, source: []const u8) !fmm.Spec {
        return fmm.parse(self.cx(d), try lex.tokenize(self.a(), source, d));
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

test "STAT-FMM-001 declarations defaults and explicit settings" {
    var fx = newFixture();
    defer fx.arena.deinit();
    try fx.init(&.{probe});
    var d = diag.Diagnostics.init(fx.a());
    const plain = try fx.spec(&d, "proc fmm; model y = ;");
    try expectEqual(@as(usize, 0), plain.model.response);
    try expect(plain.model.trials == null and plain.model.dist == null);
    try expectEqual(fmm.Distribution.normal, plain.model.distribution());
    try expectEqual(@as(usize, 1), plain.model.k);
    try expect(plain.frequency == null and plain.weight == null and plain.seed == null and plain.partial == null);
    try expectEqual(fmm.Exclusion.all, plain.exclusion);
    try expectEqual(fmm.Order.formatted, plain.order);
    try expectEqual(fmm.Technique.quanew, plain.technique);
    try expectEqual(fmm.Criterion.bic, plain.criterionValue());
    try expectEqual(fmm.ParmStyle.label, plain.parmStyle());
    try expectEqual(@as(f64, 20), plain.namelen);
    try expectEqual(@as(f64, 200), plain.maxIter());
    try expectEqual(@as(f64, 500), plain.maxFunc());
    try expectEqual(@as(f64, 1e-8), plain.gconv);
    try expectEqual(@as(f64, 1e-5), plain.absgconv);
    try expectEqual(@as(f64, 0), plain.absfconv);
    try expectEqual(@as(f64, 0), plain.miniter);
    try expectEqual(@as(f64, -1e20), plain.invalidlogl);
    try expectEqualStrings("WORK.A", plain.data_name);
    try expect(!plain.noprint and !plain.noitprint and !plain.noclprint and !plain.nocenter and !plain.itdetails);

    const full = try fx.spec(&d,
        \\proc fmm data=a seed=314159 exclude=any namelen=40 order=freqdata crit=ll tech=newrap parmstyle=effect
        \\  cinfo corr cov covi fitdetails itdetails noclprint=5 noitprint noprint nocenter plots=none
        \\  abstol=-1e10 absftol=1e-3 absgtol=1e-4 ftol=1e-6 ftol2=1e-7 gtol=1e-9 maxit=7 maxfu=9 minit=2 maxtime=30
        \\  invalidlogl=-1e10 singchol=1e-10 singres=1e-11 singular=1e-9 zeroprob=1e-6;
        \\model count/n = / k=2 dist=binomial; freq f; weight w; id g y; id n; by g; by descending g notsorted;
    );
    try expectEqual(@as(?usize, 2), full.model.trials);
    try expectEqual(@as(usize, 2), full.model.k);
    try expectEqual(@as(?usize, 3), full.frequency);
    try expectEqual(@as(?usize, 4), full.weight);
    try std.testing.expectEqualSlices(usize, &.{ 5, 0, 2 }, full.id);
    try expectEqual(@as(?f64, 314159), full.seed);
    try expectEqual(fmm.Exclusion.any, full.exclusion);
    try expectEqual(@as(f64, 40), full.namelen);
    try expectEqual(fmm.Order.freqdata, full.order);
    try expectEqual(fmm.Criterion.logl, full.criterionValue());
    try expectEqual(fmm.Technique.newrap, full.technique);
    try expectEqual(fmm.ParmStyle.effect, full.parmStyle());
    try expect(full.componentinfo and full.corr and full.cov and full.covi and full.fitdetails and full.itdetails);
    try expect(full.noclprint and full.noitprint and full.noprint and full.nocenter and full.plots and full.notsorted);
    try expectEqual(@as(?f64, 5), full.noclprint_levels);
    try expectEqual(@as(?f64, -1e10), full.absconv);
    try expectEqual(@as(f64, 1e-3), full.absfconv);
    try expectEqual(@as(f64, 1e-4), full.absgconv);
    try expectEqual(@as(?f64, 1e-6), full.fconv);
    try expectEqual(@as(?f64, 1e-7), full.fconv2);
    try expectEqual(@as(f64, 1e-9), full.gconv);
    try expectEqual(@as(f64, 7), full.maxIter());
    try expectEqual(@as(f64, 9), full.maxFunc());
    try expectEqual(@as(f64, 2), full.miniter);
    try expectEqual(@as(?f64, 30), full.maxtime);
    try expectEqual(@as(f64, -1e10), full.invalidlogl);
    try expectEqual(@as(?f64, 1e-10), full.singchol);
    try expectEqual(@as(?f64, 1e-11), full.singres);
    try expectEqual(@as(?f64, 1e-9), full.singular);
    try expectEqual(@as(?f64, 1e-6), full.zeroprob);
    // Only the last BY statement is used (p.2995).
    try std.testing.expectEqualSlices(usize, &.{5}, full.by_cols);
    try std.testing.expectEqualSlices(bool, &.{true}, full.by_desc);

    // Technique-dependent defaults (p.2964) and other aliases.
    const nm = try fx.spec(&d, "proc fmm technique=nmsimp exclusion=ALL criterion=aicc; model count = / dist=poisson k=3;");
    try expectEqual(@as(f64, 1000), nm.maxIter());
    try expectEqual(@as(f64, 3000), nm.maxFunc());
    try expectEqual(fmm.Distribution.poisson, nm.model.distribution());
    try expectEqual(fmm.Criterion.aicc, nm.criterionValue());
    const cg = try fx.spec(&d, "proc fmm tech=congra seed=0; model count/n=;");
    try expectEqual(@as(f64, 400), cg.maxIter());
    try expectEqual(@as(f64, 1000), cg.maxFunc());
    try expectEqual(fmm.Distribution.binomial, cg.model.distribution());
    // p.2972: SEED=0 takes the clock.
    try expect(cg.seed == null);
    try expectEqual(@as(f64, 50), (try fx.spec(&d, "proc fmm tech=trureg; model y=;")).maxIter());
    try expect(!d.hasErrors());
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

fn expectEqualStrings(x: []const u8, y: []const u8) !void {
    return std.testing.expectEqualStrings(x, y);
}

test "STAT-FMM-001 invalid declarations stop the step (rc 1)" {
    var fx = newFixture();
    defer fx.arena.deinit();
    try fx.init(&.{ probe, empty });
    // Messages from the batched SAS 9.4 run of 2026-11-28.
    try fx.expectFailure("proc fmm data=a seed=1 namelen=10; model y = / k=2; run;", 1, "The parameter value 10 is not within the required range of 20 and 200.");
    try fx.expectFailure("proc fmm data=a exclusion=foo; model y=; run;", 1, "expecting one of the following: ALL, ANY, NONE.");
    try fx.expectFailure("proc fmm data=a seed=1; model y = / k=2; freq g; run;", 1, "The variable g in the FREQ statement must be numeric.");
    try fx.expectFailure("proc fmm data=a seed=1; run;", 1, "Invalid or missing MODEL statement.");
    try fx.expectFailure("proc fmm data=e seed=1; model y = / k=2; run;", 1, "No observations in input data set WORK.E.DATA.");
    // SAS 9.4 probes X1/X3 (2026-11-29): rows that are all excluded, or an
    // input emptied by (obs=0), give "No valid observations present.".
    try fx.expectFailure("proc fmm data=a(obs=0) noitprint; model count/n = / k=1; run;", 1, "Aborting calculations because of problems with input data.");
    try fx.expectFailure("proc fmm data=a(where=(n=0)) noitprint; model count/n = / k=1; run;", 1, "Aborting calculations because of problems with input data.");
    try fx.expectFailure("proc fmm data=a; model y = / k=0; run;", 1, "K= must be a positive integer");
    try fx.expectFailure("proc fmm data=a zeroprob=2; model y=; run;", 1, "ZEROPROB= must be between 0 and 1");
    try fx.expectFailure("proc fmm data=a maxiter=-1; model y=; run;", 1, "MAXITER= must be a nonnegative integer");
    try fx.expectFailure("proc fmm data=a bogus; model y=; run;", 1, "invalid statement or token bogus");
    try fx.expectFailure("proc fmm data=a; model nope=; run;", 1, "Variable nope not found.");
    try fx.expectFailure("proc fmm data=a; model y=; weight g; run;", 1, "The variable g in the WEIGHT statement must be numeric.");
    try fx.expectFailure("proc fmm data=a; model y=; id nope; run;", 1, "Variable nope not found.");
    // Both duplicates: SAS logs the WEIGHT message first, then FREQ.
    const both = try fx.outcome("proc fmm data=a seed=1; model y = / k=2; freq f; freq n; weight w; weight f; run;");
    try expectEqual(@as(u8, 1), both.rc);
    const w = std.mem.indexOf(u8, both.log, "Only one WEIGHT statement can be specified.").?;
    const f = std.mem.indexOf(u8, both.log, "Only one FREQ statement can be specified.").?;
    try expect(w < f);
    try fx.expectFailure("proc fmm data=a; model y=; weight w; weight f; run;", 1, "Only one WEIGHT statement can be specified.");
}

test "STAT-FMM-001 valid but unimplemented features gap visibly (rc 2)" {
    var fx = newFixture();
    defer fx.arena.deinit();
    try fx.init(&.{probe});
    try fx.expectFailure("proc fmm data=a; class g; model y = g; run;", 2, "CLASS statement (STAT-FMM-003)");
    try fx.expectFailure("proc fmm data=a; model y = count; run;", 2, "MODEL effects (STAT-FMM-003/004)");
    try fx.expectFailure("proc fmm data=a; model y = / k=1; model y = / k=1; run;", 2, "several MODEL statements");
    try fx.expectFailure("proc fmm data=a; model y = / dist=gamma; run;", 2, "MODEL DIST=gamma");
    try fx.expectFailure("proc fmm data=a; model y = / link=log; run;", 2, "MODEL option link");
    try fx.expectFailure("proc fmm data=a; model y = ; bayes; run;", 2, "BAYES statement (STAT-FMM-009)");
    try fx.expectFailure("proc fmm data=a; model y = ; output out=o; run;", 2, "OUTPUT statement (STAT-FMM-010)");
    try fx.expectFailure("proc fmm data=a; model y = ; performance nthreads=1; run;", 2, "PERFORMANCE statement (STAT-FMM-013)");
    try fx.expectFailure("proc fmm data=a; model y = ; probmodel count; run;", 2, "PROBMODEL statement (STAT-FMM-003)");
    try fx.expectFailure("proc fmm data=a; model y = ; randstart; run;", 2, "RANDSTART statement (STAT-FMM-005)");
    try fx.expectFailure("proc fmm data=a; model y = / k=2; restrict int 1 (1) -1 (2); run;", 2, "RESTRICT statement (STAT-FMM-008)");
    try fx.expectFailure("proc fmm data=a exclusion=none; model count/n = / k=2; run;", 2, "EXCLUSION=NONE");
    try fx.expectFailure("proc fmm data=a partial=f; model y = / k=2; run;", 2, "PARTIAL= component membership");
    try fx.expectFailure("proc fmm data=a; model y(descending) = ; run;", 2, "MODEL response options");
    try fx.expectFailure("proc fmm data=a; model y = / dist=binomial; run;", 2, "response syntax and distribution");
    try fx.expectFailure("proc fmm data=a; model g = ; run;", 2, "a character response");
    // The default listing needs the dual quasi-Newton Iteration History.
    try fx.expectFailure("proc fmm data=a seed=1; model count/n = / k=2; freq f; run;", 2, "the Iteration History of SAS's dual quasi-Newton optimizer");
    try fx.expectFailure("proc fmm data=a seed=1 noitprint itdetails; model count/n = / k=2; freq f; run;", 2, "ITDETAILS with maximum likelihood");
    try fx.expectFailure("proc fmm data=a noitprint gconv=1e-6; model count/n = / k=2; run;", 2, "convergence criteria with maximum likelihood");
    try fx.expectFailure("proc fmm data=a noitprint plots=none; model count/n = / k=2; run;", 2, "PLOTS= (ODS graphics, STAT-FMM-012)");
    // SAS 9.4 probes W1/W5 (2026-11-29): a weighted K=1 fit's convergence
    // line follows the undocumented optimizer path; FREQ = WEIGHT variable
    // has an unexplained -2 Log Likelihood.
    try fx.expectFailure("proc fmm data=a noitprint; model count/n = / k=1 dist=binomial; weight w; run;", 2, "weighted single-component fit");
    try fx.expectFailure("proc fmm data=a noitprint; model count/n = / k=2; weight w; freq w; run;", 2, "the same variable in the FREQ and WEIGHT");
    try fx.expectFailure("proc fmm data=a noitprint; model count = / dist=poisson; run;", 2, "DIST=poisson");
    try fx.expectFailure("proc fmm data=a noitprint; model y = / k=2; run;", 2, "DIST=normal");
    try fx.expectFailure("proc fmm data=a noitprint; model count/n = / k=3; run;", 2, "starting values for K=3");
    try fx.expectFailure("proc fmm data=a noitprint maxiter=5; model count/n = / k=2; run;", 2, "iteration limits with maximum likelihood");
}

fn groupsOf(fx: *Fixture, source: []const u8) ![]fmm.Selected {
    var d = diag.Diagnostics.init(fx.a());
    const s = try fx.spec(&d, source);
    return fmm.plan(fx.cx(&d), s);
}

test "STAT-FMM-001 observation selection matches SAS counts" {
    var fx = newFixture();
    defer fx.arena.deinit();
    try fx.init(&.{probe});
    // P1 events/trials + FREQ: 12 read, 6 used, frequencies 14/8, 9 events, 40 trials.
    const p1 = (try groupsOf(&fx, "proc fmm data=a seed=1; model count/n = / k=2; freq f;"))[0];
    try expectEqual(@as(usize, 12), p1.read);
    try expectEqual(@as(usize, 6), p1.used);
    try expectEqual(@as(f64, 14), p1.freq_read);
    try expectEqual(@as(f64, 8), p1.freq_used);
    try expectEqual(@as(f64, 9), p1.events);
    try expectEqual(@as(f64, 40), p1.trials);
    // P2 normal + FREQ + WEIGHT: 6 used, frequencies 14/10.
    const p2 = (try groupsOf(&fx, "proc fmm data=a seed=1; model y = / k=2; freq f; weight w;"))[0];
    try expectEqual(@as(usize, 6), p2.used);
    try expectEqual(@as(f64, 14), p2.freq_read);
    try expectEqual(@as(f64, 10), p2.freq_used);
    // P3 WEIGHT only: 8 used. P4 default: 11 used. P13 Poisson: 11 used.
    try expectEqual(@as(usize, 8), (try groupsOf(&fx, "proc fmm data=a seed=1; model y = / k=2; weight w; id g;"))[0].used);
    try expectEqual(@as(usize, 11), (try groupsOf(&fx, "proc fmm data=a; model y = ;"))[0].used);
    try expectEqual(@as(usize, 11), (try groupsOf(&fx, "proc fmm data=a seed=1; model count = / dist=poisson k=2;"))[0].used);
    // P8 BY g NOTSORTED: ten groups follow the data (A A | B B | A | B | ...).
    const p8 = try groupsOf(&fx, "proc fmm data=a seed=1; by g notsorted; model y = / k=2;");
    try expectEqual(@as(usize, 10), p8.len);
    const read = [_]usize{ 2, 2, 1, 1, 1, 1, 1, 1, 1, 1 };
    const used = [_]usize{ 2, 1, 1, 1, 1, 1, 1, 1, 1, 1 };
    for (p8, read, used) |g, r, u| {
        try expectEqual(r, g.read);
        try expectEqual(u, g.used);
    }
    // Unsorted BY without NOTSORTED is the documented BY error.
    var d = diag.Diagnostics.init(fx.a());
    const s = try fx.spec(&d, "proc fmm data=a; by g; model y=;");
    try std.testing.expectError(error.ParseError, fmm.plan(fx.cx(&d), s));
    try expect(d.hasErrors());
}

test "STAT-FMM-001 Model Information and Number of Observations tables" {
    var fx = newFixture();
    defer fx.arena.deinit();
    try fx.init(&.{ yeast, probe });
    var d = diag.Diagnostics.init(fx.a());
    // Text of documented_feature.expected.txt (SAS 9.4), trailing blanks kept.
    const s = try fx.spec(&d, "proc fmm data=yeast seed=314159; by b; model count/n = / k=2; freq f;");
    const groups = try fmm.plan(fx.cx(&d), s);
    try expectEqual(@as(usize, 2), groups.len);
    for (groups) |g| {
        var out: std.ArrayList(u8) = .empty;
        try fmm.renderModelInfo(fx.a(), &out, s);
        try out.appendSlice(fx.a(), "\n\n");
        try fmm.renderNObs(fx.a(), &out, s, g);
        // Every Model Information line is padded to the table width 49, as
        // in the reference listing.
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
            \\Number of Observations Read           6
            \\Number of Observations Used           6
            \\Sum of Frequencies Read             400
            \\Sum of Frequencies Used             400
            \\Number of Events                    273
            \\Number of Trials                   2000
            \\
        , try rstrip(fx.a(), out.items));
    }
    // P4 and P2 of the batched SAS run.
    const p4 = try fx.spec(&d, "proc fmm data=a; model y = ;");
    var out: std.ArrayList(u8) = .empty;
    try fmm.renderModelInfo(fx.a(), &out, p4);
    try fmm.renderNObs(fx.a(), &out, p4, (try fmm.plan(fx.cx(&d), p4))[0]);
    try expectEqualStrings(
        \\              Model Information
        \\
        \\Data Set             WORK.A
        \\Response Variable    y
        \\Type of Model        Generalized Linear (GLM)
        \\Distribution         Normal
        \\Components           1
        \\Link Function        Identity
        \\Estimation Method    Maximum Likelihood
        \\Number of Observations Read          12
        \\Number of Observations Used          11
        \\
    , try rstrip(fx.a(), out.items));
    const p2 = try fx.spec(&d, "proc fmm data=a seed=1; model y = / k=2; freq f; weight w;");
    out = .empty;
    try fmm.renderModelInfo(fx.a(), &out, p2);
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
        \\
    , try rstrip(fx.a(), out.items));
    // SAS 9.4 probe (2026-11-29, P5): a mixture without SEED= has no seed
    // row, since maximum likelihood draws no random numbers.
    const noseed = try fx.spec(&d, "proc fmm data=a; model count/n = / k=2;");
    out = .empty;
    try fmm.renderModelInfo(fx.a(), &out, noseed);
    try expect(std.mem.indexOf(u8, out.items, "Random Number Seed") == null);
    try expect(std.mem.indexOf(u8, out.items, "Homogeneous Mixture") != null);
    try expect(!d.hasErrors());
}
