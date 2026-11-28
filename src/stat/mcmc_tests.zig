//! STAT-MCMC-001 permanent checks: declarations, documented defaults
//! (Chapter 80 pp.6099-6117), variable roles, MISSING= selection, BY
//! boundaries and the execution boundary.
//!
//! Expected wording and counts come from a batched SAS 9.4 run of the
//! invented data set `d` below (2026-11-28): x y g = (1,2,A) (.,3,A) (2,.,A)
//! (3,4,A) (4,5,B) (5,.,B) (6,7,B) with `parms b 0; prior b ~
//! normal(0,var=100); model y ~ normal(b*x,var=1);`:
//!   default (CCMODELY): read 7, used 6, "1 observation is deleted ...",
//!     Missing Data Information: y, 2 missing (observations 3 6);
//!   MISSING=CC: read 7, used 4, "3 observations are deleted ...";
//!   MISSING=AC: read 7, used 7;
//!   MISSING=CC with BY g: group A read 4, used 2;
//!   BY DESCENDING g: "Data set WORK.D is not sorted in descending sequence."
//!   x all missing, MISSING=CC: "2 observations are deleted ..." and "All
//!     observations in the input data set contain missing values. ...";
//!   zero rows: "There are no observations in the input data set. ...".
//! No opensas output was used as an expected value.
const std = @import("std");
const diag = @import("../diag.zig");
const lex = @import("../lexer.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Library = @import("../exec.zig").Library;
const mcmc = @import("mcmc.zig");
const A = std.mem.Allocator;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const expectEqualStrings = std.testing.expectEqualStrings;
const nan = std.math.nan(f64);

fn probe(a: A) !*Dataset {
    const ds = try a.create(Dataset);
    ds.* = Dataset.init(a, "d");
    _ = try ds.addColumn("x", .num);
    _ = try ds.addColumn("y", .num);
    _ = try ds.addColumn("g", .char);
    const rows = [_]struct { f64, f64, []const u8 }{
        .{ 1, 2, "A" }, .{ nan, 3, "A" }, .{ 2, nan, "A" }, .{ 3, 4, "A" },
        .{ 4, 5, "B" }, .{ 5, nan, "B" }, .{ 6, 7, "B" },
    };
    for (rows) |r| try ds.appendRow(&.{ .{ .num = r[0] }, .{ .num = r[1] }, .{ .str = r[2] } });
    return ds;
}

fn allMissing(a: A) !*Dataset {
    const ds = try a.create(Dataset);
    ds.* = Dataset.init(a, "m");
    _ = try ds.addColumn("x", .num);
    _ = try ds.addColumn("y", .num);
    try ds.appendRow(&.{ .{ .num = nan }, .{ .num = 1 } });
    try ds.appendRow(&.{ .{ .num = nan }, .{ .num = 2 } });
    return ds;
}

fn empty(a: A) !*Dataset {
    const ds = try a.create(Dataset);
    ds.* = Dataset.init(a, "e");
    _ = try ds.addColumn("x", .num);
    _ = try ds.addColumn("y", .num);
    return ds;
}

/// The reference data of tests/STAT15.4-oracle/STAT-MCMC-001 (invented).
fn sample(a: A) !*Dataset {
    const ds = try a.create(Dataset);
    ds.* = Dataset.init(a, "sample");
    for ([_][]const u8{ "x", "y" }) |c| _ = try ds.addColumn(c, .num);
    _ = try ds.addColumn("group", .char);
    for ([_][]const u8{ "freq", "weight" }) |c| _ = try ds.addColumn(c, .num);
    const rows = [_]struct { f64, f64, []const u8, f64, f64 }{
        .{ 43, 40, "A", 1, 1 }, .{ 90, 84, "A", 2, 1 },   .{ 84, 88, "A", 1, 2 },
        .{ 87, 80, "A", 1, 1 }, .{ 116, 110, "A", 1, 1 }, .{ 95, 91, "A", 1, 2 },
        .{ 86, 79, "B", 1, 1 }, .{ 99, 101, "B", 2, 1 },  .{ 93, 90, "B", 1, 2 },
        .{ 92, 85, "B", 1, 1 }, .{ 121, 115, "B", 1, 1 }, .{ 71, 72, "B", 1, 2 },
    };
    for (rows) |r| try ds.appendRow(&.{ .{ .num = r[0] }, .{ .num = r[1] }, .{ .str = r[2] }, .{ .num = r[3] }, .{ .num = r[4] } });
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
        inline for (.{ probe, allMissing, empty, sample }) |build| {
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
        mcmc.run(self.cx(&d), &out, try lex.tokenize(self.a(), source, &d)) catch {
            failed = true;
        };
        const rc = diag.exitCode(diag.gapHit(), d.hasErrors());
        try expectEqual(failed, rc != 0);
        return .{ .rc = rc, .out = out.items, .log = try d.render() };
    }
    fn spec(self: *Fixture, d: *diag.Diagnostics, source: []const u8) !mcmc.Spec {
        return mcmc.parse(self.cx(d), try lex.tokenize(self.a(), source, d));
    }
    fn expectFailure(self: *Fixture, source: []const u8, rc: u8, messages: []const []const u8) !void {
        const r = try self.outcome(source);
        try expectEqual(rc, r.rc);
        try expectEqual(@as(usize, 0), r.out.len);
        for (messages) |m| if (std.mem.indexOf(u8, r.log, m) == null) {
            std.debug.print("log lacks '{s}':\n{s}\n", .{ m, r.log });
            return error.TestUnexpectedResult;
        };
    }
};

fn newFixture() !Fixture {
    var fx: Fixture = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    try fx.init();
    return fx;
}

const body = " parms b 0; prior b ~ normal(0,var=100); model y ~ normal(b*x,var=1); run;";

fn src(fx: *Fixture, head: []const u8) ![]const u8 {
    return std.fmt.allocPrint(fx.a(), "{s}{s}", .{ head, body });
}

test "STAT-MCMC-001 documented defaults and explicit settings" {
    var fx = try newFixture();
    defer fx.arena.deinit();
    var d = diag.Diagnostics.init(fx.a());
    // Defaults, pp.6100-6117.
    const plain = try fx.spec(&d, try src(&fx, "proc mcmc data=d;"));
    try expectEqual(@as(f64, 1000), plain.nbi);
    try expectEqual(@as(f64, 1000), plain.nmc);
    try expectEqual(@as(f64, 1), plain.thin);
    try expectEqual(@as(f64, 1), plain.nthreads);
    try expectEqual(@as(f64, 500), plain.ntu);
    try expectEqual(@as(f64, 0.075), plain.accepttol);
    try expectEqual(@as(f64, 24), plain.maxtune);
    try expectEqual(@as(f64, 2), plain.mintune);
    try expectEqual(@as(f64, 2.38), plain.scale);
    try expectEqual(@as(f64, 0.6), plain.targaccepti);
    try expectEqual(@as(f64, 0.75), plain.tunewt);
    try expectEqual(@as(f64, 1e-11), plain.singden);
    try expectEqual(mcmc.Missing.ccmodely, plain.missing);
    try expect(plain.seed == null and plain.targaccept == null and plain.outpost == null);
    try expectEqualStrings("WORK.D", plain.data_name);
    // Roles: y is the MODEL response, x a covariate, g unreferenced.
    try expectEqual(@as(usize, 1), plain.responses.len);
    try expectEqualStrings("y", plain.input.ds.columns.items[plain.responses[0]].name);
    try expectEqual(@as(usize, 1), plain.covariates.len);
    try expectEqualStrings("x", plain.input.ds.columns.items[plain.covariates[0]].name);
    try expectEqual(@as(usize, 1), plain.parms.len);
    try expectEqualStrings("b", plain.parms[0]);
    // Explicit settings and aliases (the reference statement plus others).
    const set = try fx.spec(&d, try src(&fx, "proc mcmc data=d seed=271828 nbi=100 nmc=1000 diag=none stats=none nthin=2 ntu=50 maxtune=10 mintune=3 scale=1.5 targaccept=0.3 tunewt=0.5 miss=cc nthreads=-1;"));
    try expectEqual(@as(f64, 271828), set.seed.?);
    try expectEqual(@as(f64, 100), set.nbi);
    try expectEqual(@as(f64, 2), set.thin);
    try expectEqual(@as(f64, 50), set.ntu);
    try expectEqual(@as(f64, 10), set.maxtune);
    try expectEqual(@as(f64, 3), set.mintune);
    try expectEqual(@as(f64, 1.5), set.scale);
    try expectEqual(@as(f64, 0.3), set.targaccept.?);
    try expectEqual(@as(f64, 0.5), set.tunewt);
    try expectEqual(@as(f64, -1), set.nthreads);
    try expectEqual(mcmc.Missing.completecase, set.missing);
    try expect(set.diag_none and set.stats_none);
    try expectEqual(mcmc.Missing.allcase, (try fx.spec(&d, try src(&fx, "proc mcmc data=d missing=allcase;"))).missing);
    try expectEqual(mcmc.Missing.acmodely, (try fx.spec(&d, try src(&fx, "proc mcmc data=d missing=acmodely;"))).missing);
    // p.6115: SEED=0 means the clock seed.
    try expect((try fx.spec(&d, try src(&fx, "proc mcmc data=d seed=0;"))).seed == null);
    // Without DATA= the last data set created is used (sample, created last).
    try expectEqualStrings("WORK.SAMPLE", (try fx.spec(&d, "proc mcmc; parms mu 90; prior mu ~ normal(0,var=10000); model x ~ normal(mu,var=100); run;")).data_name);
}

test "STAT-MCMC-001 invalid declarations are user errors with SAS wording" {
    var fx = try newFixture();
    defer fx.arena.deinit();
    // SAS 9.4 wording (batched run).
    try fx.expectFailure(try src(&fx, "proc mcmc data=d seed=1 bogus=3;"), 1, &.{ "ERROR 22-322: " ++ mcmc.proc_options_expected, "ERROR 76-322: Syntax error, statement will be ignored." });
    try fx.expectFailure(try src(&fx, "proc mcmc data=d seed=1 nmc=20 missing=foo;"), 1, &.{ "ERROR 22-322: " ++ mcmc.missing_expected, "ERROR 76-322: Syntax error, statement will be ignored." });
    try fx.expectFailure(try src(&fx, "proc mcmc data=d seed=1 nmc=0;"), 1, &.{"The parameter value 0 is less than the minimum allowed value of 1."});
    try fx.expectFailure("proc mcmc data=d seed=1 nmc=20; parms b 0; prior b ~ normal(0,var=100); run;", 1, &.{"The MODEL statement is invalid or missing."});
    try fx.expectFailure("proc mcmc data=d seed=1 nmc=20; parms b 0; model y ~ normal(b*x,var=1); run;", 1, &.{"The PRIOR statement is missing."});
    // Documented ranges (opensas wording).
    const cases = [_][2][]const u8{
        .{ "proc mcmc data=d targaccept=0.995;", "TARGACCEPT=" }, // 0.01..0.99
        .{ "proc mcmc data=d tunewt=1.5;", "TUNEWT=" }, // 0..1
        .{ "proc mcmc data=d targaccepti=2;", "TARGACCEPTI=" }, // 0..1
        .{ "proc mcmc data=d thin=1.5;", "THIN=" },
        .{ "proc mcmc data=d seed=2147483648;", "SEED=" },
        .{ "proc mcmc data=d mintune=30;", "MINTUNE=" },
        .{ "proc mcmc data=d data=d;", "data" },
        .{ "proc mcmc data=nosuch;", "input dataset not found" },
    };
    for (cases) |c| try fx.expectFailure(try src(&fx, c[0]), 1, &.{c[1]});
    try fx.expectFailure("proc mcmc data=d; by nosuch;" ++ body, 1, &.{"Variable NOSUCH not found."});
}

test "STAT-MCMC-001 missing values, variable roles and BY boundaries" {
    var fx = try newFixture();
    defer fx.arena.deinit();
    var d = diag.Diagnostics.init(fx.a());
    const rows = fx.lib.find("d").?.rows.items;
    const default = mcmc.select(try fx.spec(&d, try src(&fx, "proc mcmc data=d;")), rows);
    try expectEqual(mcmc.Selected{ .read = 7, .used = 6, .missing_responses = 2 }, default);
    const cc = mcmc.select(try fx.spec(&d, try src(&fx, "proc mcmc data=d missing=cc;")), rows);
    try expectEqual(@as(usize, 7), cc.read);
    try expectEqual(@as(usize, 4), cc.used);
    const ac = mcmc.select(try fx.spec(&d, try src(&fx, "proc mcmc data=d missing=ac;")), rows);
    try expectEqual(@as(usize, 7), ac.used);
    // The deletion note of the default run.
    var d1 = diag.Diagnostics.init(fx.a());
    _ = try mcmc.plan(fx.cx(&d1), try fx.spec(&d1, try src(&fx, "proc mcmc data=d;")));
    try expect(std.mem.indexOf(u8, try d1.render(), "1 observation is deleted due to missing values in the input data set.") != null);
    var d3 = diag.Diagnostics.init(fx.a());
    _ = try mcmc.plan(fx.cx(&d3), try fx.spec(&d3, try src(&fx, "proc mcmc data=d missing=cc;")));
    try expect(std.mem.indexOf(u8, try d3.render(), "3 observations are deleted due to missing values in the input data set.") != null);
    // BY g with MISSING=CC: group A reads 4 and uses 2 (SAS), B reads 3 and
    // uses 2 (same rule; SAS stopped after group A on an image error).
    var d2 = diag.Diagnostics.init(fx.a());
    const groups = try mcmc.plan(fx.cx(&d2), try fx.spec(&d2, "proc mcmc data=d missing=cc; by g;" ++ body));
    try expectEqual(@as(usize, 2), groups.len);
    try expectEqual(mcmc.Selected{ .read = 4, .used = 2 }, groups[0]);
    try expectEqual(mcmc.Selected{ .read = 3, .used = 2 }, groups[1]);
    // Only the last BY statement is used (p.6119).
    const last = try fx.spec(&d, "proc mcmc data=d; by x; by g;" ++ body);
    try expectEqual(@as(usize, 1), last.by_cols.len);
    try expectEqualStrings("g", last.input.ds.columns.items[last.by_cols[0]].name);
    // SAS: "Data set WORK.D is not sorted in descending sequence. ..."
    try fx.expectFailure("proc mcmc data=d; by descending g;" ++ body, 1, &.{"not sorted in descending sequence"});
    // The reference data: 12 read, 12 used (reference listing).
    const ref = try fx.spec(&d, "proc mcmc data=sample seed=271828 nbi=100 nmc=1000 diag=none; parms mu 90; prior mu ~ normal(0,var=10000); model x ~ normal(mu,var=100); run;");
    try expectEqual(mcmc.Selected{ .read = 12, .used = 12 }, mcmc.select(ref, ref.input.ds.rows.items));
    // Empty and all-missing inputs: the SAS errors.
    try fx.expectFailure(try src(&fx, "proc mcmc data=e seed=1 nmc=20;"), 1, &.{"There are no observations in the input data set. The log likelihood is not valid and the procedure will exit."});
    try fx.expectFailure(try src(&fx, "proc mcmc data=m seed=1 nmc=20 missing=cc;"), 1, &.{ "2 observations are deleted due to missing values in the input data set.", "All observations in the input data set contain missing values. The log likelihood is not valid and the procedure will exit." });
}

test "STAT-MCMC-001 valid but unimplemented features are loud gaps" {
    var fx = try newFixture();
    defer fx.arena.deinit();
    // The unchanged reference statement stops at posterior sampling: rc 2,
    // no listing, no estimate.
    try fx.expectFailure("proc mcmc data=sample seed=271828 nbi=100 nmc=1000 diag=none; parms mu 90; prior mu ~ normal(0,var=10000); model x ~ normal(mu,var=100); run;", 2, &.{"posterior sampling (STAT-MCMC-002"});
    try fx.expectFailure("proc mcmc data=d missing=cc; by g;" ++ body, 2, &.{"posterior sampling"});
    try fx.expectFailure(try src(&fx, "proc mcmc data=d outpost=post;"), 2, &.{"OUTPOST="});
    try fx.expectFailure(try src(&fx, "proc mcmc data=d missing=acmodely;"), 2, &.{"ACMODELY"});
    try fx.expectFailure("proc mcmc data=d; parms b 0; prior b ~ normal(0,var=100); random u ~ normal(0,var=1) subject=g; model y ~ normal(b*x+u,var=1); run;", 2, &.{"RANDOM statement"});
    try fx.expectFailure("proc mcmc data=d; parms b 0; prior b ~ normal(0,var=100); model general(0); run;", 2, &.{"without '~'"});
    try fx.expectFailure("proc mcmc data=d; parms b 0; prior b ~ normal(0,var=100); model y ~ normal(b*x,var=1); preddist outpred=p; run;", 2, &.{"PREDDIST"});
}
