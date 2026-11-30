//! STAT-HPSPLIT-001 permanent checks: declarations, defaults, explicit
//! settings, documented errors, variable roles (CLASS, ID, WEIGHT), missing
//! value rules and observation counts, compared with SAS 9.4 / SAS/STAT 15.4
//! logs and listings of the same invented probe data, plus the reference
//! program's counts on SASHELP.BASEBALL.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const lex = @import("../lexer.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Library = @import("../exec.zig").Library;
const by = @import("by_groups.zig");
const hs = @import("hpsplit.zig");
const A = std.mem.Allocator;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const nan = std.math.nan(f64);

/// Probe p (columns y x1 x2 c w id): row 3 missing y, row 4 missing x1,
/// row 5 blank c, rows 6-8 weights 0, -1 and missing.
fn probeP(a: A) !*Dataset {
    const ds = try a.create(Dataset);
    ds.* = Dataset.init(a, "p");
    _ = try ds.addColumn("y", .num);
    _ = try ds.addColumn("x1", .num);
    _ = try ds.addColumn("x2", .num);
    _ = try ds.addColumn("c", .char);
    _ = try ds.addColumn("w", .num);
    _ = try ds.addColumn("id", .num);
    const rows = [_]struct { f64, f64, f64, []const u8, f64 }{
        .{ 1, 1, 5, "a", 1 },     .{ 2, 2, 4, "b", 2 },   .{ nan, 3, 3, "a", 1 },
        .{ 4, nan, 2, "b", 1 },   .{ 5, 5, 1, "", 1 },    .{ 6, 6, 7, "a", 0 },
        .{ 7, 7, 8, "b", -1 },    .{ 8, 8, 9, "a", nan }, .{ 9, 9, 2, "b", 3 },
        .{ 10, 10, 3, "a", 1 },   .{ 11, 11, 4, "b", 1 }, .{ 12, 12, 6, "a", 2 },
        .{ 13, 13, 1, "b", 1 },   .{ 14, 14, 2, "a", 1 },
    };
    for (rows, 1..) |r, k| try ds.appendRow(&.{ .{ .num = r[0] }, .{ .num = r[1] }, .{ .num = r[2] }, .{ .str = r[3] }, .{ .num = r[4] }, .{ .num = @floatFromInt(k) } });
    return ds;
}

/// Probe q: ten complete rows, weight 1; the variants t1..t4 of the
/// reference runs are built by `variant`.
fn probeQ(a: A, name: []const u8, ymiss: bool, xmiss: bool, w0: bool, wmiss: bool) !*Dataset {
    return probeQAll(a, name, ymiss, xmiss, w0, wmiss, false, false);
}
fn probeQAll(a: A, name: []const u8, ymiss: bool, xmiss: bool, w0: bool, wmiss: bool, all_ymiss: bool, all_w0: bool) !*Dataset {
    const ds = try a.create(Dataset);
    ds.* = Dataset.init(a, name);
    for ([_][]const u8{ "y", "x1", "x2", "w" }) |n| _ = try ds.addColumn(n, .num);
    const x2 = [_]f64{ 5, 4, 3, 2, 1, 7, 8, 9, 2, 3 };
    for (0..10) |k| {
        const v: f64 = @floatFromInt(k + 1);
        const y = if (all_ymiss or (ymiss and k == 2)) nan else v;
        const x1 = if (xmiss and k == 3) nan else v;
        const w: f64 = if (all_w0 or (w0 and k == 4)) 0 else if (wmiss and k == 5) nan else 1;
        try ds.appendRow(&.{ .{ .num = y }, .{ .num = x1 }, .{ .num = x2[k] }, .{ .num = w } });
    }
    return ds;
}

const Outcome = struct { rc: u8, log: []const u8 };
const Fixture = struct {
    arena: std.heap.ArenaAllocator,
    lib: Library = undefined,
    fn a(self: *Fixture) A {
        return self.arena.allocator();
    }
    fn init(self: *Fixture) !void {
        self.lib = Library.init(self.a());
        const sets = [_]*Dataset{
            try probeP(self.a()),
            try probeQ(self.a(), "t1", true, false, false, false),
            try probeQ(self.a(), "t2", false, true, false, false),
            try probeQ(self.a(), "t4", true, true, true, false),
        };
        for (sets) |ds| try self.lib.put(ds.name, ds);
    }
    fn cx(self: *Fixture, d: *diag.Diagnostics) proc.ProcCtx {
        return .{ .arena = self.a(), .lib = &self.lib, .diags = d };
    }
    fn outcome(self: *Fixture, source: []const u8) !Outcome {
        diag.resetGap();
        defer diag.resetGap();
        var d = diag.Diagnostics.init(self.a());
        var out: std.ArrayList(u8) = .empty;
        var failed = false;
        hs.run(self.cx(&d), &out, try lex.tokenize(self.a(), source, &d)) catch |err| {
            try expectEqual(error.ParseError, err);
            failed = true;
        };
        // Nothing reaches the listing before the tree exists.
        try expectEqual(@as(usize, 0), out.items.len);
        const rc = diag.exitCode(diag.gapHit(), d.hasErrors());
        try expectEqual(failed, rc != 0);
        return .{ .rc = rc, .log = try d.render() };
    }
    fn spec(self: *Fixture, d: *diag.Diagnostics, source: []const u8) !hs.Spec {
        return hs.parse(self.cx(d), try lex.tokenize(self.a(), source, d));
    }
    /// Parse, check roles and select; returns the counts block as printed.
    fn counts(self: *Fixture, source: []const u8) ![]const u8 {
        var d = diag.Diagnostics.init(self.a());
        var s = try self.spec(&d, source);
        try hs.checkRoles(self.cx(&d), &s);
        const slices = try by.checkedSlices(self.a(), s.input.ds, &.{}, &.{}, false, &d);
        const sel = try hs.select(self.a(), s, slices[0].rows);
        try expect(hs.unverifiedCounts(s, sel) == null);
        var out: std.ArrayList(u8) = .empty;
        try hs.renderCounts(self.a(), &out, sel);
        return out.items;
    }
};

fn has(text: []const u8, part: []const u8) !void {
    if (std.mem.indexOf(u8, text, part) == null) {
        std.debug.print("missing: {s}\nin: {s}\n", .{ part, text });
        return error.TestExpectedEqual;
    }
}
fn lines(comptime read: []const u8, comptime used: []const u8) []const u8 {
    return "Number of Observations Read" ++ read ++ "\nNumber of Observations Used" ++ used ++ "\n";
}

test "STAT-HPSPLIT-001 defaults and explicit PROC settings" {
    var fx: Fixture = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer fx.arena.deinit();
    try fx.init();
    var d = diag.Diagnostics.init(fx.a());
    const plain = try fx.spec(&d, "proc hpsplit data=p; model y = x1 x2;");
    // Documented defaults, pp.5080-5085.
    try expectEqual(hs.AssignMissing.none, plain.missingRule());
    try expect(plain.assignmissing == null and plain.cv_folds == null and !plain.cv_none);
    try expectEqual(@as(usize, 100), plain.intervalbins);
    try expectEqual(@as(f64, 500000), plain.levthresh1);
    try expectEqual(@as(f64, 1000000), plain.levthresh2);
    try expectEqual(@as(usize, 2), plain.maxbranch);
    try expectEqual(@as(f64, 10), plain.maxDepth());
    try expectEqual(@as(f64, 1), plain.mincatsize);
    try expectEqual(@as(f64, 1), plain.minleafsize);
    try expectEqual(@as(f64, 1e-8), plain.minvariance);
    try expectEqual(@as(f64, 0), plain.nsurrogates);
    try expect(plain.nodes == .off and !plain.noprint and !plain.splitonce and !plain.cvcc and !plain.cvmodelfit and plain.seed == null);
    try expect(plain.has_model and plain.weight == null and plain.ids.len == 0);
    try std.testing.expectEqualSlices(usize, &.{ 1, 2 }, plain.predictors);

    const full = try fx.spec(&d, "proc hpsplit data=work.p assignmissing=similar cvcc cvmethod=random(5) cvmodelfit intervalbins=50 levthresh1=10 levthresh2=20 maxbranch=4 maxdepth=6 mincatsize=3 leafsize=2 minvariance=0.5 nodes=summary noprint nsurrogates=2 seed=123 splitonce; class c; model y = x1 c x1; id id; id w; weight w / unweightdf; performance nthreads=1;");
    try expectEqual(hs.AssignMissing.similar, full.missingRule());
    try expect(full.cvcc and full.cvmodelfit and full.noprint and full.splitonce and full.unweightdf);
    try expectEqual(@as(?usize, 5), full.cv_folds);
    try expectEqual(@as(usize, 50), full.intervalbins);
    try expectEqual(@as(f64, 10), full.levthresh1);
    try expectEqual(@as(f64, 20), full.levthresh2);
    try expectEqual(@as(usize, 4), full.maxbranch);
    try expectEqual(@as(f64, 6), full.maxDepth());
    try expectEqual(@as(f64, 3), full.mincatsize);
    try expectEqual(@as(f64, 2), full.minleafsize);
    try expectEqual(@as(f64, 0.5), full.minvariance);
    try expectEqual(hs.Nodes.summary, full.nodes);
    try expectEqual(@as(f64, 2), full.nsurrogates);
    try expectEqual(@as(?i64, 123), full.seed);
    try expectEqual(@as(?u32, 1), full.perf.nthreads);
    try std.testing.expectEqualSlices(usize, &.{ 1, 3 }, full.predictors);
    try std.testing.expectEqualSlices(usize, &.{3}, full.classes);
    try std.testing.expectEqualSlices(usize, &.{ 5, 4 }, full.ids);
    try expectEqual(@as(?usize, 4), full.weight);
    try std.testing.expectEqualStrings("work.p", full.data_name);
    // MAXDEPTH default ceil(10 / log2(b)) for MAXBRANCH=4 and 3.
    try expectEqual(@as(f64, 5), (try fx.spec(&d, "proc hpsplit data=p maxbranch=4; model y = x1;")).maxDepth());
    try expectEqual(@as(f64, 7), (try fx.spec(&d, "proc hpsplit data=p maxbranch=3; model y = x1;")).maxDepth());
    // NODES alone, CVMETHOD=NONE and RANDOM without k.
    try expectEqual(hs.Nodes.detail, (try fx.spec(&d, "proc hpsplit data=p nodes; model y = x1;")).nodes);
    try expect((try fx.spec(&d, "proc hpsplit data=p cvmethod=none; model y = x1;")).cv_none);
    try expectEqual(@as(?usize, 10), (try fx.spec(&d, "proc hpsplit data=p cvmethod=random; model y = x1;")).cv_folds);
    // Reference: MAXDEPTH=0 and NSURROGATES=-1 pass the option checks.
    _ = try fx.spec(&d, "proc hpsplit data=p maxdepth=0 nsurrogates=-1; model y = x1;");
    // The last created data set is the default DATA=.
    try std.testing.expect((try fx.spec(&d, "proc hpsplit; model y = x1;")).input.ds.columns.items.len > 0);
}

test "STAT-HPSPLIT-001 documented errors (SAS log text)" {
    var fx: Fixture = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer fx.arena.deinit();
    try fx.init();
    const cases = [_][2][]const u8{
        .{ "proc hpsplit data=p intervalbins=0; model y = x1;", "The parameter value 0 is not within the required range of 2 and 10000." },
        .{ "proc hpsplit data=p maxbranch=1; model y = x1;", "The parameter value 1 is not within the required range of 2 and 50." },
        .{ "proc hpsplit data=p seed=1.5; model y = x1;", "Expecting an integer constant." },
        .{ "proc hpsplit data=p minleafsize=0; model y = x1;", "LEAFSIZE must be greater than zero." },
        .{ "proc hpsplit data=p minvariance=-1; model y = x1;", "Minimum variance (MINVARIANCE= option) must be greater than or equal to 0." },
        .{ "proc hpsplit data=nosuch; model y = x1;", "File WORK.NOSUCH.DATA does not exist." },
        .{ "proc hpsplit data=p; model y = x1; id nosuch;", "Variable NOSUCH not found." },
        .{ "proc hpsplit data=p; model y = x1*x2;", "Syntax error, expecting one of the following: a name, ;, -, :, _ALL_, _CHARACTER_, _CHAR_, _NUMERIC_." },
        .{ "proc hpsplit data=p;", "A response variable must be specified either on a TARGET or MODEL statement." },
        .{ "proc hpsplit data=p; model y = x1 c;", "Character variable appeared on the MODEL statement without appearing on a CLASS statement." },
        .{ "proc hpsplit data=p; model y = x1 c;", "Unable to create a usable predictor variable set." },
        .{ "proc hpsplit data=p; model c = x1 x2;", "The response variable on the MODEL statement is not numeric but does not appear in a CLASS statement." },
        .{ "proc hpsplit data=p; class c; model y = x1; weight c;", "Unable to find nominal variable c from CLASS statement in MODEL statement." },
        .{ "proc hpsplit data=p; class c; model y = x1; weight c;", "The variable 'c' from data source WORK.P.DATA has been specified in the WEIGHT statement but is not a numeric variable." },
        .{ "proc hpsplit data=p; model y = x1; weight w / bogus;", "invalid statement or token bogus" },
        .{ "proc hpsplit data=p bogus=1; model y = x1;", "invalid statement or token bogus" },
        .{ "proc hpsplit data=p assignmissing=most; model y = x1;", "invalid statement or token most" },
        .{ "proc hpsplit data=p; by x2; model y = x1;", "invalid statement or token by" },
    };
    for (cases) |c| {
        const o = try fx.outcome(c[0]);
        try expectEqual(@as(u8, 1), o.rc);
        try has(o.log, c[1]);
    }
    // Start-up notes precede the role errors (reference order).
    const o = try fx.outcome("proc hpsplit data=p; model y = x1 c;");
    const note = std.mem.indexOf(u8, o.log, "The ASSIGNMISSING= option has not been specified.").?;
    try expect(note < std.mem.indexOf(u8, o.log, "Character variable appeared").?);
    try has(o.log, "The HPSPLIT procedure is executing in single-machine mode.");
    // An explicit ASSIGNMISSING= suppresses that note (reference S3).
    const p = try fx.outcome("proc hpsplit data=p assignmissing=popular; model y = x1;");
    try expect(std.mem.indexOf(u8, p.log, "ASSIGNMISSING= option has not") == null);
}

test "STAT-HPSPLIT-001 empty training set errors" {
    var fx: Fixture = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer fx.arena.deinit();
    try fx.init();
    const allm = try probeQAll(fx.a(), "allm", false, false, false, false, true, false);
    try fx.lib.put(allm.name, allm);
    const wz = try probeQAll(fx.a(), "wz", false, false, false, false, false, true);
    try fx.lib.put(wz.name, wz);
    const empty = "HPSPLIT stopped because the selected training set was empty. This is likely due to there not being any valid (i.e. non-missing, positive-weight) observations.";
    const a = try fx.outcome("proc hpsplit data=allm; model y = x1;");
    try expectEqual(@as(u8, 1), a.rc);
    try has(a.log, empty);
    const b = try fx.outcome("proc hpsplit data=wz; model y = x1; weight w;");
    try expectEqual(@as(u8, 1), b.rc);
    try has(b.log, empty);
    try has(b.log, "ERROR: HPSPLIT encountered 10 observations with a weight or frequency of 0 or less or were missing.");
    try expect(std.mem.indexOf(u8, b.log, empty).? < std.mem.indexOf(u8, b.log, "encountered 10").?);
}

test "STAT-HPSPLIT-001 observation counts match the SAS listings" {
    var fx: Fixture = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer fx.arena.deinit();
    try fx.init();
    // S1: missing y and missing x1 excluded under the default NONE.
    try std.testing.expectEqualStrings(lines("                     14", "                     12"), try fx.counts("proc hpsplit data=p cvmethod=none; model y = x1 x2;"));
    // S4 / S18: a blank CLASS predictor is missing; CLASS after MODEL is fine.
    try std.testing.expectEqualStrings(lines("                     14", "                     11"), try fx.counts("proc hpsplit data=p cvmethod=none; class c; model y = x1 c;"));
    try std.testing.expectEqualStrings(lines("                     14", "                     11"), try fx.counts("proc hpsplit data=p cvmethod=none; model y = x1 c; class c;"));
    // S19: ID variables do not select; two ID statements accumulate.
    try std.testing.expectEqualStrings(lines("                     14", "                     12"), try fx.counts("proc hpsplit data=p cvmethod=none; model y = x1; id id; id w;"));
    // S21: CLASS response; y is not a model variable here.
    try std.testing.expectEqualStrings(lines("                     14", "                     12"), try fx.counts("proc hpsplit data=p cvmethod=none; class c; model c = x1 x2;"));
    // T1 / T2: valid weights, missing y or x1.
    try std.testing.expectEqualStrings(lines("                     10", "                      9"), try fx.counts("proc hpsplit data=t1 cvmethod=none; model y = x1 x2; weight w;"));
    try std.testing.expectEqualStrings(lines("                     10", "                      9"), try fx.counts("proc hpsplit data=t2 cvmethod=none; model y = x1 x2; weight w;"));
    // T6 / T7: ASSIGNMISSING= other than NONE keeps missing predictors.
    try std.testing.expectEqualStrings(lines("                     10", "                      9"), try fx.counts("proc hpsplit data=t4 cvmethod=none assignmissing=similar; model y = x1 x2;"));
    try std.testing.expectEqualStrings(lines("                     10", "                      9"), try fx.counts("proc hpsplit data=t1 cvmethod=none assignmissing=popular; model y = x1 x2;"));
    // Reference program: SASHELP.BASEBALL, 322 read, 263 used.
    try fx.lib.put("sashelp.baseball", try @import("../sashelp.zig").baseball(fx.a()));
    try std.testing.expectEqualStrings(lines("                    322", "                    263"), try fx.counts("proc hpsplit data=sashelp.baseball seed=123; class league division; model logSalary = nAtBat nHits nHome nRuns nRBI nBB yrMajor crAtBat crHits crHome crRuns crRbi crBB league division nOuts nAssts nError;"));
}

test "STAT-HPSPLIT-001 invalid weights: warning, used count, unverified Read stays loud" {
    var fx: Fixture = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer fx.arena.deinit();
    try fx.init();
    var d = diag.Diagnostics.init(fx.a());
    // S2 / S3 / T4: Used excludes missing and nonpositive weights.
    const cases = [_]struct { src: []const u8, used: usize, bad: usize }{
        .{ .src = "proc hpsplit data=p; model y = x1 x2; weight w; id id;", .used = 9, .bad = 3 },
        .{ .src = "proc hpsplit data=p assignmissing=popular; model y = x1 x2; weight w;", .used = 10, .bad = 3 },
        .{ .src = "proc hpsplit data=t4 assignmissing=branch; model y = x1 x2; weight w;", .used = 8, .bad = 1 },
    };
    for (cases) |c| {
        var s = try fx.spec(&d, c.src);
        try hs.checkRoles(fx.cx(&d), &s);
        const slices = try by.checkedSlices(fx.a(), s.input.ds, &.{}, &.{}, false, &d);
        const sel = try hs.select(fx.a(), s, slices[0].rows);
        try expectEqual(c.used, sel.used);
        try expectEqual(c.bad, sel.invalid_weights);
        try expect(hs.unverifiedCounts(s, sel) != null);
    }
    const o = try fx.outcome("proc hpsplit data=p; model y = x1 x2; weight w;");
    try expectEqual(@as(u8, 2), o.rc);
    try has(o.log, "WARNING: HPSPLIT encountered 3 observations with a weight or frequency of 0 or less or were missing. These are assumed to be 0-weight and therefore ignored.");
    try has(o.log, "Number of Observations Read with missing or nonpositive WEIGHT values is not verified");
}

test "STAT-HPSPLIT-001 valid but unimplemented features are loud gaps" {
    var fx: Fixture = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer fx.arena.deinit();
    try fx.init();
    const cases = [_][2][]const u8{
        .{ "proc hpsplit data=p; model y = x1 x2;", "STAT-HPSPLIT-002" },
        .{ "proc hpsplit data=p; class c; model y = x1;", "STAT-HPSPLIT-002" },
        .{ "proc hpsplit data=p plots=all; model y = x1;", "STAT-HPSPLIT-013" },
        .{ "proc hpsplit data=p; model y = x1; output out=o;", "STAT-HPSPLIT-011" },
        .{ "proc hpsplit data=p; model y = x1; code file='x.sas';", "STAT-HPSPLIT-010" },
        .{ "proc hpsplit data=p; model y = x1; rules file='x.txt';", "STAT-HPSPLIT-004" },
        .{ "proc hpsplit data=p; model y = x1; grow variance;", "STAT-HPSPLIT-004" },
        .{ "proc hpsplit data=p; model y = x1; prune off;", "STAT-HPSPLIT-008" },
        .{ "proc hpsplit data=p; model y = x1; partition fraction(validate=0.3);", "STAT-HPSPLIT-008" },
        .{ "proc hpsplit data=p; target y; input x1;", "STAT-HPSPLIT-007" },
        .{ "proc hpsplit data=p; class c(ref='a'); model y = x1 c;", "STAT-HPSPLIT-003" },
        .{ "proc hpsplit data=p; class c; model c(event='a') = x1;", "STAT-HPSPLIT-003" },
        .{ "proc hpsplit data=p; model y = x1-x2;", "STAT-HPSPLIT-003" },
        .{ "proc hpsplit data=p; model y = x1; performance nthreads=4;", "STAT-HP-002" },
        .{ "proc hpsplit data=p; model y = x1; model y = x2;", "second MODEL statement" },
        .{ "proc hpsplit data=p; model y = x1; weight w; weight id;", "second WEIGHT statement" },
    };
    for (cases) |c| {
        const o = try fx.outcome(c[0]);
        try expectEqual(@as(u8, 2), o.rc);
        try has(o.log, c[1]);
    }
    // A CLASS variable outside the MODEL is a SAS ERROR (logged), the tree
    // gap still stops the step.
    const o = try fx.outcome("proc hpsplit data=p; class c; model y = x1;");
    try has(o.log, "ERROR: Unable to find nominal variable c from CLASS statement in MODEL statement.");
}
