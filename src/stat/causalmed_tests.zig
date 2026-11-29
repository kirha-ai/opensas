//! STAT-CAUSALMED-001 permanent tests: PROC CAUSALMED statement options and
//! defaults, declaration roles and ordering rules, documented duplicate rules,
//! user errors and loud gaps (asserted through the captured diagnostics), and
//! the BY / FREQ / WEIGHT / missing-value observation selection. Data are
//! invented (D-011); expected counts are hand counted from the rows below,
//! never opensas output. Guide pages are one-based physical PDF pages.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const lex = @import("../lexer.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Library = @import("../exec.zig").Library;
const by = @import("by_groups.zig");
const cm = @import("causalmed.zig");
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

const nan = std.math.nan(f64);
// columns: 0 g, 1 t, 2 m, 3 y, 4 c, 5 f, 6 w, 7 s. The 18 numeric rows are
// the invented data set of a batched SAS 9.4 probe (2026-11-28); the counts
// asserted below are that run's "Number of Observations" listing values.
const Row = struct { g: f64, t: f64, m: f64, y: f64, c: f64, f: f64, w: f64, s: []const u8 };
const sample = [_]Row{
    .{ .g = 1, .t = 1, .m = 1, .y = 1, .c = 3, .f = 2, .w = 1.5, .s = "a" },
    .{ .g = 1, .t = 0, .m = 0, .y = 0, .c = 4, .f = 1.9, .w = 0, .s = "b" }, // FREQ truncates to 1; zero weight used
    .{ .g = 1, .t = 1, .m = nan, .y = 1, .c = 5, .f = 1, .w = 2, .s = "a" }, // missing mediator
    .{ .g = 1, .t = 0, .m = 1, .y = 0, .c = nan, .f = 1, .w = 2, .s = "b" }, // missing covariate
    .{ .g = 1, .t = 1, .m = 0, .y = 1, .c = 1, .f = 1, .w = 1, .s = "a" },
    .{ .g = 1, .t = 0, .m = 1, .y = 1, .c = 2, .f = 1, .w = 1, .s = "b" },
    .{ .g = 1, .t = 1, .m = 0, .y = 0, .c = 2, .f = 1, .w = 1, .s = "a" },
    .{ .g = 1, .t = 0, .m = 0, .y = 1, .c = 7, .f = 1, .w = 1, .s = "b" },
    .{ .g = 2, .t = 1, .m = 0, .y = nan, .c = 1, .f = 1, .w = 2, .s = "a" }, // missing outcome
    .{ .g = 2, .t = 0, .m = 1, .y = 1, .c = 2, .f = 0.5, .w = 2, .s = "b" }, // FREQ < 1
    .{ .g = 2, .t = 1, .m = 1, .y = 0, .c = 2, .f = nan, .w = 2, .s = "a" }, // FREQ missing
    .{ .g = 2, .t = 0, .m = 0, .y = 1, .c = 2, .f = 3, .w = -1, .s = "b" }, // WEIGHT negative
    .{ .g = 2, .t = 1, .m = 0, .y = 1, .c = 2, .f = 1, .w = nan, .s = "a" }, // WEIGHT missing
    .{ .g = 2, .t = 0, .m = 1, .y = 0, .c = 6, .f = 4, .w = 0.25, .s = "b" },
    .{ .g = 2, .t = 1, .m = 1, .y = 1, .c = 3, .f = 1, .w = 1, .s = "a" },
    .{ .g = 2, .t = 0, .m = 0, .y = 0, .c = 4, .f = 2, .w = 1, .s = "b" },
    .{ .g = 2, .t = 1, .m = 0, .y = 1, .c = 5, .f = 1, .w = 1, .s = "a" },
    .{ .g = 2, .t = 0, .m = 1, .y = 0, .c = 1, .f = 1, .w = 1, .s = "b" },
};

const Env = struct {
    arena: std.heap.ArenaAllocator,
    lib: Library = undefined,
    diags: diag.Diagnostics = undefined,
    fn init(self: *Env) !void {
        const a = self.arena.allocator();
        self.lib = Library.init(a);
        self.diags = diag.Diagnostics.init(a);
        const ds = try a.create(Dataset);
        ds.* = Dataset.init(a, "s");
        for ([_][]const u8{ "g", "t", "m", "y", "c", "f", "w" }) |n| _ = try ds.addColumn(n, .num);
        _ = try ds.addColumn("s", .char);
        for (sample) |r| try ds.appendRow(&.{ .{ .num = r.g }, .{ .num = r.t }, .{ .num = r.m }, .{ .num = r.y }, .{ .num = r.c }, .{ .num = r.f }, .{ .num = r.w }, .{ .str = r.s } });
        try self.lib.put("s", ds);
    }
    fn cx(self: *Env) proc.ProcCtx {
        return .{ .arena = self.arena.allocator(), .lib = &self.lib, .diags = &self.diags };
    }
    fn parse(self: *Env, source: []const u8) !cm.Spec {
        self.diags = diag.Diagnostics.init(self.arena.allocator());
        diag.resetGap();
        return cm.parse(self.cx(), try lex.tokenize(self.arena.allocator(), source, &self.diags));
    }
    fn fails(self: *Env, source: []const u8, gap: bool) !void {
        if (self.parse(source)) |_| return error.TestExpectedError else |_| {}
        try expect(self.diags.hasErrors());
        try expectEqual(gap, diag.gapHit());
    }
    fn runFails(self: *Env, source: []const u8) !void {
        self.diags = diag.Diagnostics.init(self.arena.allocator());
        diag.resetGap();
        var out: std.ArrayList(u8) = .empty;
        if (cm.run(self.cx(), &out, try lex.tokenize(self.arena.allocator(), source, &self.diags))) |_| return error.TestExpectedError else |_| {}
        try expect(self.diags.hasErrors());
        try expect(!diag.gapHit());
    }
    fn runGap(self: *Env, source: []const u8) !void {
        self.diags = diag.Diagnostics.init(self.arena.allocator());
        diag.resetGap();
        var out: std.ArrayList(u8) = .empty;
        if (cm.run(self.cx(), &out, try lex.tokenize(self.arena.allocator(), source, &self.diags))) |_| return error.TestExpectedError else |_| {}
        try expect(diag.gapHit());
        try expectEqual(@as(usize, 0), out.items.len);
    }
};

fn hasMsg(env: *const Env, text: []const u8) bool {
    for (env.diags.list.items) |d| if (std.mem.indexOf(u8, d.message, text) != null) return true;
    return false;
}

const base = " mediator m=t; model y=t|m; covar c; run;";

test "STAT-CAUSALMED-001 PROC statement defaults and explicit options" {
    var env: Env = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer env.arena.deinit();
    try env.init();
    // Defaults, pp.2373-2379: ALPHA=0.05, no decomposition, NAMELEN=20,
    // ORDER=RORDER=FORMATTED, VARDEF=DF, THREADS from the host (0).
    const d = try env.parse("proc causalmed data=s;" ++ base);
    try expectEqual(@as(f64, 0.05), d.alpha);
    try expectEqual(@as(?u8, null), d.decomp);
    try expectEqual(@as(usize, 20), d.namelen);
    try expectEqual(cm.Order.formatted, d.order);
    try expectEqual(cm.Order.formatted, d.rorder);
    try expectEqual(cm.Vardef.df, d.vardef);
    try expect(!d.descending and !d.casecontrol and !d.noprint and !d.pall and d.singular == null);
    // Roles: MEDIATOR m=t, MODEL y=t|m (interaction), COVAR c.
    try expectEqual(@as(usize, 2), d.mediator);
    try expectEqual(@as(usize, 1), d.treatment);
    try expectEqual(@as(usize, 3), d.outcome);
    try expect(d.interaction);
    try std.testing.expectEqualSlices(usize, &.{4}, d.covars);
    try expectEqual(@as(?usize, null), d.freq);
    try expectEqual(@as(?usize, null), d.weight);
    // Explicit settings and documented aliases.
    const e = try env.parse("proc causalmed data=s alpha=0.1 decomp=3 desc namelength=40 order=freq resporder=data vardef=wgt casecontrol noprint all pmedmod poutcomemod pshort psummary singular=1e-9 nthreads=2;" ++ base);
    try expectEqual(@as(f64, 0.1), e.alpha);
    try expectEqual(@as(?u8, 3), e.decomp);
    try expectEqual(@as(usize, 40), e.namelen);
    try expectEqual(cm.Order.freq, e.order);
    try expectEqual(cm.Order.data, e.rorder);
    try expectEqual(cm.Vardef.weight, e.vardef);
    try expectEqual(@as(usize, 2), e.threads);
    try expect(e.descending and e.casecontrol and e.noprint and e.pall and e.pmedmod and e.poutcomemod and e.pshort and e.psummary);
    // DECOMP without i requests every decomposition (four-way), p.2374.
    try expectEqual(@as(?u8, 4), (try env.parse("proc causalmed data=s decomp descending;" ++ base)).decomp);
    // MODEL y=t m: no interaction; T M T*M equals T|M (p.2389).
    try expect(!(try env.parse("proc causalmed data=s; mediator m=t; model y=t m; run;")).interaction);
    try expect((try env.parse("proc causalmed data=s; mediator m=t; model y=m t m*t / dist=bin link=logit; run;")).interaction);
    const dl = try env.parse("proc causalmed data=s; mediator m=t; model y=t m / distribution=p link=log; run;");
    try expectEqual(@as(?cm.Dist, .poisson), dl.dist);
    try expectEqual(@as(?cm.Link, .log), dl.link);
    // Most recently created data set when DATA= is omitted (p.2374).
    try expectEqual(@as(usize, 3), (try env.parse("proc causalmed;" ++ base)).outcome);
}

test "STAT-CAUSALMED-001 declarations: roles, order, duplicates, invalid values" {
    var env: Env = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer env.arena.deinit();
    try env.init();
    // CLASS, BY, FREQ, WEIGHT roles; only the last BY statement is used (p.2381).
    const s = try env.parse("proc causalmed data=s; by s; by g; class t m y s / descending; freq f; weight w; mediator m=t; model y=t|m; covar c s c*s; evaluate 'x' m=1 / nodecomp; run;");
    try std.testing.expectEqualSlices(usize, &.{0}, s.by_cols);
    try std.testing.expectEqualSlices(usize, &.{ 1, 2, 3, 7 }, s.class);
    try std.testing.expectEqualSlices(usize, &.{ 4, 7 }, s.covars);
    try expectEqual(@as(?usize, 5), s.freq);
    try expectEqual(@as(?usize, 6), s.weight);
    try expectEqual(@as(usize, 1), s.evaluate);
    // User errors (rc 1): CLASS after MODEL/MEDIATOR/COVAR (p.2372).
    try env.fails("proc causalmed data=s; mediator m=t; class t; model y=t m; run;", false);
    try env.fails("proc causalmed data=s; covar c; class c; mediator m=t; model y=t m; run;", false);
    // Second MEDIATOR (p.2388) or MODEL; missing required statements.
    try env.fails("proc causalmed data=s; mediator m=t; mediator m=t; model y=t m; run;", false);
    try env.fails("proc causalmed data=s; mediator m=t; model y=t m; model y=t m; run;", false);
    try env.fails("proc causalmed data=s; model y=t m; run;", false);
    try env.fails("proc causalmed data=s; mediator m=t; run;", false);
    // MODEL effects must be the treatment and mediator only (p.2389).
    try env.fails("proc causalmed data=s; mediator m=t; model y=t m c; run;", false);
    try env.fails("proc causalmed data=s; mediator m=t; model y=t; run;", false);
    try env.fails("proc causalmed data=s; mediator m=t; model m=t m; run;", false);
    try env.fails("proc causalmed data=s; mediator m=m; model y=m; run;", false);
    try env.fails("proc causalmed data=s; mediator m=t; model y=t m; covar t; run;", false);
    // Unknown variables, character FREQ/WEIGHT, invalid option values.
    try env.fails("proc causalmed data=s; mediator m=nosuch; model y=t m; run;", false);
    try env.fails("proc causalmed data=s; freq s;" ++ base, false);
    try env.fails("proc causalmed data=s; weight s;" ++ base, false);
    try env.fails("proc causalmed data=s alpha=0;" ++ base, false);
    // SAS 9.4 (verified) rejects ALPHA=10 although p.2374 reads p > 1 as a percentage.
    try env.fails("proc causalmed data=s alpha=10;" ++ base, false);
    try expect(hasMsg(&env, "The parameter value 10 is not within the required range of 0 and 1."));
    try env.fails("proc causalmed data=s decomp=5;" ++ base, false);
    try env.fails("proc causalmed data=s namelen=19;" ++ base, false);
    try expect(hasMsg(&env, "The parameter value 19 is not within the required range of 20 and 128."));
    try env.fails("proc causalmed data=s namelen=129;" ++ base, false);
    try env.fails("proc causalmed data=s order=bogus;" ++ base, false);
    try env.fails("proc causalmed data=s vardef=bogus;" ++ base, false);
    try env.fails("proc causalmed data=s singular=1;" ++ base, false);
    try env.fails("proc causalmed data=s threads=-1;" ++ base, false);
    try env.fails("proc causalmed data=s bogus;" ++ base, false);
    try env.fails("proc causalmed data=nosuch;" ++ base, false);
    try env.fails("proc causalmed data=s; mediator m=t; model y=t m / dist=gamma; run;", false);
    try env.fails("proc causalmed data=s nloptions(bogus=1);" ++ base, false);
    try env.fails("proc causalmed data=s; evaluate m=1;" ++ base, false);
    // Valid but unimplemented (D-009 gap, rc 2).
    try env.fails("proc causalmed data=s nloptions(maxiter=10 tech=newrap);" ++ base, true);
    try env.fails("proc causalmed data=s; std c=1;" ++ base, true);
    try env.fails("proc causalmed data=s; bootstrap nboot=100;" ++ base, true);
    // SAS 9.4 (verified): a second FREQ statement is a user error; a second
    // WEIGHT statement is not verified (gap).
    try env.fails("proc causalmed data=s; freq f; freq w;" ++ base, false);
    try expect(hasMsg(&env, "Only one FREQ statement is allowed."));
    try env.fails("proc causalmed data=s; weight w; weight f;" ++ base, false);
    try expect(hasMsg(&env, "Only one WEIGHT statement is allowed."));
}

test "STAT-CAUSALMED-001 observation selection: missing, FREQ, WEIGHT, BY groups" {
    var env: Env = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer env.arena.deinit();
    try env.init();
    const a = env.arena.allocator();
    // SAS 9.4 listing: Read 18, Used 15 (missing m, c, y rows dropped).
    const plain = try env.parse("proc causalmed data=s;" ++ base);
    const rows = plain.input.ds.rows.items;
    const p = cm.select(&plain, rows);
    try expectEqual(@as(usize, 18), p.read);
    try expectEqual(@as(usize, 15), p.used);
    // FREQ: Used 13, Sum of Frequencies Read 23, Used 20 (p.2388, SAS 9.4).
    const fr = try env.parse("proc causalmed data=s; freq f;" ++ base);
    const f = cm.select(&fr, rows);
    try expectEqual(@as(usize, 18), f.read);
    try expectEqual(@as(usize, 13), f.used);
    try expectEqual(@as(f64, 23), f.freq_read);
    try expectEqual(@as(f64, 20), f.freq_used);
    // WEIGHT: Used 13, Sum of Weights Read 19.75, Used 13.75 (p.2391, SAS 9.4).
    const wt = try env.parse("proc causalmed data=s; weight w;" ++ base);
    const w = cm.select(&wt, rows);
    try expectEqual(@as(usize, 13), w.used);
    try expectEqual(@as(f64, 19.75), w.weight_read);
    try expectEqual(@as(f64, 13.75), w.weight_used);
    // BY g with FREQ and WEIGHT (SAS 9.4): g=1 Read 8 Used 6, frequencies 9/7,
    // weights 9.5/5.5; g=2 Read 10 Used 5, frequencies 10/9, weights 6.25/4.25.
    const g = try env.parse("proc causalmed data=s; by g; freq f; weight w;" ++ base);
    const groups = try by.checkedSlices(a, g.input.ds, g.by_cols, g.by_desc, g.notsorted, &env.diags);
    try expectEqual(@as(usize, 2), groups.len);
    const g1 = cm.select(&g, groups[0].rows);
    const g2 = cm.select(&g, groups[1].rows);
    try expectEqual(cm.Counts{ .read = 8, .used = 6, .freq_read = 9, .freq_used = 7, .weight_read = 9.5, .weight_used = 5.5 }, g1);
    try expectEqual(cm.Counts{ .read = 10, .used = 5, .freq_read = 10, .freq_used = 9, .weight_read = 6.25, .weight_used = 4.25 }, g2);
    // Empty input (WHERE selects nothing): SAS 9.4 prints nothing and errors
    // (user error, not a gap).
    env.diags = diag.Diagnostics.init(a);
    diag.resetGap();
    var out: std.ArrayList(u8) = .empty;
    try expect(std.meta.isError(cm.run(env.cx(), &out, try lex.tokenize(a, "proc causalmed data=s; where g > 5;" ++ base, &env.diags))));
    try expect(!diag.gapHit());
    try expectEqual(@as(usize, 0), out.items.len);
    try expect(hasMsg(&env, "No valid observations due to invalid or missing values in the outcome, mediator, treatment, explanatory, weight, or frequency variable."));
    // An unsorted BY variable is a user error before the gap (not rc 2).
    const us = try env.parse("proc causalmed data=s; by descending g;" ++ base);
    try expect(std.meta.isError(by.checkedSlices(a, us.input.ds, us.by_cols, us.by_desc, us.notsorted, &env.diags)));
    // A complete valid request still ends in the loud gap with no output.
    try env.runGap("proc causalmed data=s decomp; by g; class t m y; freq f; weight w;" ++ base);
}

test "STAT-CAUSALMED-001 SASHELP.BIRTHWGT observation counts of the chapter's default example" {
    // Reference listing (SAS 9.4, the chapter's Getting Started statements):
    // Number of Observations Read 100000, Used 93292 (blank Drinking, Smoking
    // or SomeCollege values drop an observation). BY with two identical
    // groups: the same counts per group.
    var env: Env = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer env.arena.deinit();
    try env.init();
    const a = env.arena.allocator();
    try env.lib.put("sashelp.birthwgt", try @import("../sashelp_tsv.zig").birthwgt(a));
    const stmts = " class LowBirthWgt Smoking Death AgeGroup Married Race Drinking SomeCollege /descending; mediator LowBirthWgt = Smoking; model Death = LowBirthWgt | Smoking; covar AgeGroup Married Race Drinking SomeCollege; evaluate 'Low Birth-Weight' LowBirthWgt='Yes' / nodecomp; evaluate 'Normal Birth-Weight' LowBirthWgt='No' / nodecomp; run;";
    const s = try env.parse("proc causalmed data=sashelp.birthwgt decomp;" ++ stmts);
    try expect(s.interaction and s.decomp.? == 4 and s.evaluate == 2);
    const c = cm.select(&s, s.input.ds.rows.items);
    try expectEqual(@as(usize, 100000), c.read);
    try expectEqual(@as(usize, 93292), c.used);
    // The full request now runs: lines of the SAS 9.4 reference listing.
    env.diags = diag.Diagnostics.init(a);
    diag.resetGap();
    var out: std.ArrayList(u8) = .empty;
    try cm.run(env.cx(), &out, try lex.tokenize(a, "proc causalmed data=sashelp.birthwgt decomp;" ++ stmts, &env.diags));
    try expect(!diag.gapHit());
    for ([_][]const u8{
        "Number of Observations Used       93292",
        "Race                  5    White Native Hispanic Black Asian ",
        "Odds Ratio Total Effect                        1.7071      0.2215      1.2729      2.1412       3.19      0.0014",
        "Percentage Due to Interaction                  8.1202     19.8380    -30.7615     47.0020       0.41      0.6823",
        "                 Portion Eliminated              0.3825      0.1556     0.07752      0.6874       2.46      0.0140",
        "Percentage Due to Interaction                -68.5853      167.58     -397.04      259.87      -0.41      0.6823",
        "                 Reference Interaction            5.38       13.14     -20.37      31.13       0.41      0.6824",
        "            Low\n Ordered    Birth        Total\n   Value    Wgt      Frequency\n",
    }) |want| if (std.mem.indexOf(u8, out.items, want) == null) {
        std.debug.print("missing: {s}\n", .{want});
        return error.TestUnexpectedResult;
    };
    try expect(hasMsg(&env, "PROC CAUSALMED is modeling the probability that Death='Yes' in the outcome model."));
}

test "STAT-CAUSALMED-001 paths outside the implemented binary-logit default stay loud gaps" {
    var env: Env = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer env.arena.deinit();
    try env.init();
    const tail = " mediator m=t; model y=t|m; covar c; run;";
    // Continuous treatment, CLASS variable options, PROC display options,
    // ALPHA=, DECOMP=2, CASECONTROL, non-default DIST=, EVALUATE covariate
    // assignments and options, COVAR interactions.
    // A continuous treatment is implemented by STAT-CAUSALMED-003 (SAS 9.4
    // probe 2026-11-29, binary outcome and mediator: every token matches);
    // with DECOMP it stays a gap.
    try env.runGap("proc causalmed data=s decomp; class m y;" ++ tail);
    // (CLASS variable options are implemented by STAT-CAUSALMED-003; PARAM=
    // is not a CAUSALMED CLASS option, pp.2382-2383.)
    try env.fails("proc causalmed data=s; class t m y / param=ref;" ++ tail, false);
    try env.runGap("proc causalmed data=s pall; class t m y;" ++ tail);
    try env.runGap("proc causalmed data=s alpha=0.025; class t m y;" ++ tail);
    try env.runGap("proc causalmed data=s decomp=2; class t m y;" ++ tail);
    try env.runGap("proc causalmed data=s casecontrol; class t m y;" ++ tail);
    // SAS 9.4 probe 2026-11-29 (STAT-CAUSALMED-004): a CLASS outcome with
    // DIST=NORMAL is a user error, not a gap.
    try env.runFails("proc causalmed data=s; class t m y; mediator m=t; model y=t|m / dist=normal; covar c; run;");
    try env.runGap("proc causalmed data=s; class t m y; mediator m=t; model y=t|m; covar c; evaluate 'x' c=2; run;");
    try env.runGap("proc causalmed data=s; class t m y; mediator m=t; model y=t|m; covar c; evaluate 'x' m='1' / pshort; run;");
    try env.runGap("proc causalmed data=s; class t m y; mediator m=t; model y=t|m; covar c*c; run;");
    // SAS 9.4 probe 2026-11-29 (STAT-CAUSALMED-004): a CLASS outcome with
    // more than two levels is a user error.
    try env.runFails("proc causalmed data=s; class t m c; mediator m=t; model c=t|m; run;");
}

test "STAT-CAUSALMED-003 CLASS options merge, COVAR bar expansion, invalid forms" {
    var env: Env = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer env.arena.deinit();
    try env.init();
    // Individual options override global ones (p.2382); DESC and MISSING
    // combine; CPREFIX=/LPREFIX= accepted; TRUNCATE (global) recorded.
    const s1 = try env.parse("proc causalmed data=s; class t(ref='0' order=data) m(desc) y g / ref=first order=freq missing cprefix=3 lprefix=4 truncate; mediator m=t; model y=t|m; covar g; run;");
    try expectEqual(@as(usize, 4), s1.class_opts.len);
    try expect(s1.class_opts[0].ref == .level and std.mem.eql(u8, s1.class_opts[0].ref.level, "0"));
    try expectEqual(cm.Order.data, s1.class_opts[0].order.?);
    try expect(s1.class_opts[1].ref == .first and s1.class_opts[1].desc and s1.class_opts[1].missing);
    try expectEqual(cm.Order.freq, s1.class_opts[2].order.?);
    try expect(!s1.class_opts[2].desc);
    try expectEqual(@as(?usize, 16), s1.class_truncate);
    try expect(s1.unsupported == null);
    // COVAR c|g|w -> c g c*g w c*w g*w c*g*w (GLM bar order), columns 4 0 6.
    const s2 = try env.parse("proc causalmed data=s; class t m y g; mediator m=t; model y=t|m; covar c|g|w; run;");
    const want = [_][]const usize{ &.{4}, &.{0}, &.{ 4, 0 }, &.{6}, &.{ 4, 6 }, &.{ 0, 6 }, &.{ 4, 0, 6 } };
    try expectEqual(want.len, s2.covar_effects.len);
    for (want, s2.covar_effects) |w, got| try std.testing.expectEqualSlices(usize, w, got);
    try std.testing.expectEqualSlices(usize, &.{ 4, 0, 6 }, s2.covars);
    // Invalid: REF='level' as a global option, TRUNCATE as a variable option,
    // an unknown option, the mediator in COVAR (SAS 9.4 message), a nested
    // effect stays a gap.
    try env.fails("proc causalmed data=s; class t m y / ref='1'; mediator m=t; model y=t|m; run;", false);
    try env.fails("proc causalmed data=s; class t(truncate) m y; mediator m=t; model y=t|m; run;", false);
    try env.fails("proc causalmed data=s; class t(bogus) m y; mediator m=t; model y=t|m; run;", false);
    try env.fails("proc causalmed data=s; class t m y; mediator m=t; model y=t|m; covar c m; run;", false);
    try expect(hasMsg(&env, "You cannot specify the mediator variable, m, in the COVAR statement."));
    try env.runGap("proc causalmed data=s; class t m y g; mediator m=t; model y=t|m; covar c(g); run;");
}

test "STAT-CAUSALMED-003 design columns: GLM coding with dependent columns dropped" {
    const a = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(a);
    defer arena.deinit();
    // Base [1, t] for 4 rows; covariates: indicator columns of a 2-level
    // CLASS variable (g=1, g=2; their sum equals the intercept, so the second
    // is dependent), then x (independent: 1, t, g1, x span all 4 rows), then
    // 2*x and g1*x (both dependent once the span is full).
    const base_cols = [_]f64{ 1, 0, 1, 1, 1, 0, 1, 1 };
    const g1 = [_]f64{ 1, 1, 0, 0 };
    const x = [_]f64{ 1, 2, 3, 5 };
    var cov: [4 * 5]f64 = undefined;
    for (0..4) |r| {
        cov[r * 5 + 0] = g1[r];
        cov[r * 5 + 1] = 1 - g1[r];
        cov[r * 5 + 2] = x[r];
        cov[r * 5 + 3] = 2 * x[r];
        cov[r * 5 + 4] = g1[r] * x[r];
    }
    const ones = [_]f64{ 1, 1, 1, 1 };
    const keep = try cm.independentColumns(arena.allocator(), &base_cols, 2, 2, &cov, 5, 4, &ones, &ones);
    try std.testing.expectEqualSlices(usize, &.{ 0, 2 }, keep);
    // Zero weights remove rows: rows 0 and 1 alone are spanned by [1, t]
    // (t = 0, 1), so every covariate column is dependent.
    const w2 = [_]f64{ 1, 1, 0, 0 };
    const keep2 = try cm.independentColumns(arena.allocator(), &base_cols, 2, 2, &cov, 5, 4, &ones, &w2);
    try std.testing.expectEqualSlices(usize, &.{}, keep2);
}

test "STAT-CAUSALMED-004 MODEL terms: SAS user errors and loud gaps" {
    var env: Env = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer env.arena.deinit();
    try env.init();
    // Accepted forms (p.2389): T M, M T, T M T*M, T|M, M|T.
    try expect(!(try env.parse("proc causalmed data=s; mediator m=t; model y=m t; run;")).interaction);
    try expect((try env.parse("proc causalmed data=s; mediator m=t; model y=t m t*m; run;")).interaction);
    try expect((try env.parse("proc causalmed data=s; mediator m=t; model y=m|t; run;")).interaction);
    // SAS 9.4 messages (probe 2026-11-29).
    try env.fails("proc causalmed data=s; mediator m=t; model y=t m*t; run;", false);
    try expect(hasMsg(&env, "You cannot specify a model that has an interaction effect between the treatment and mediator variables without also specifying the corresponding main effects in the MODEL statement."));
    try env.fails("proc causalmed data=s; mediator m=t; model y=t; run;", false);
    try expect(hasMsg(&env, "The main effect of the mediator variable, m, is expected to be specified in the MODEL statement."));
    try env.fails("proc causalmed data=s; mediator m=t; model y=t m c; run;", false);
    try expect(hasMsg(&env, "Effects of other covariates should be specified in the COVAR statement."));
    try env.runFails("proc causalmed data=s; class t m; mediator m=t; model y=t m / link=log; run;");
    try env.runFails("proc causalmed data=s; class t m; mediator m=t; model y=t m / dist=normal link=logit; run;");
    // Loud gaps: NEGBIN, binary LINK=LOG, DIST=BIN without CLASS, repeated
    // variables, DECOMP/EVALUATE/FREQ with a continuous outcome.
    try env.runGap("proc causalmed data=s; class t m; mediator m=t; model y=t m / dist=nb; run;");
    try env.runGap("proc causalmed data=s; class t m y; mediator m=t; model y=t m / link=log; run;");
    try env.runGap("proc causalmed data=s; class t m; mediator m=t; model y=t m / dist=bin; run;");
    try env.runGap("proc causalmed data=s; class t m; mediator m=t; model y=t m t*t; run;");
    try env.runGap("proc causalmed data=s decomp; class t m; mediator m=t; model y=t m; run;");
    try env.runGap("proc causalmed data=s; class t m; mediator m=t; model y=t m; evaluate 'a' m='1'; run;");
}
