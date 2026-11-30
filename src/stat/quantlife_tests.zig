//! STAT-QUANTLIFE-001 permanent checks: declarations, defaults, documented
//! range errors, duplicate statements, variable roles, observation selection,
//! BY boundaries, and the preliminary listing tables compared with SAS 9.4 /
//! SAS/STAT 15.4 reference listings. Data are invented: the default case
//! rebuilds the reference program's deterministic roles (drug=mod(id,2),
//! age=25+mod(id*7,40), status=(mod(id,5) ne 0)); its random survival times
//! do not enter these tables, so a deterministic positive time stands in.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const lex = @import("../lexer.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Library = @import("../exec.zig").Library;
const ql = @import("quantlife.zig");
const A = std.mem.Allocator;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const nan = std.math.nan(f64);

fn survival(a: A) !*Dataset {
    const ds = try a.create(Dataset);
    ds.* = Dataset.init(a, "survival");
    for ([_][]const u8{ "id", "drug", "age", "time", "status" }) |name| _ = try ds.addColumn(name, .num);
    for (1..81) |k| {
        const id: f64 = @floatFromInt(k);
        try ds.appendRow(&.{ .{ .num = id }, .{ .num = @mod(id, 2) }, .{ .num = 25 + @mod(id * 7, 40) }, .{ .num = 5 + id / 8 }, .{ .num = if (@mod(id, 5) != 0) 1 else 0 } });
    }
    return ds;
}

/// The invented probe data of the reference runs (columns g y c x w k).
fn probe(a: A) !*Dataset {
    const ds = try a.create(Dataset);
    ds.* = Dataset.init(a, "d");
    _ = try ds.addColumn("g", .char);
    for ([_][]const u8{ "y", "c", "x", "w" }) |name| _ = try ds.addColumn(name, .num);
    _ = try ds.addColumn("k", .char);
    const rows = [_]struct { []const u8, f64, f64, f64, f64, []const u8 }{
        .{ "A", 5, 1, 1, 1, "p" },     .{ "A", 7, 0, 2, 2.5, "q" },
        .{ "A", 3, 1, 3, 1, "p" },     .{ "A", 9, 1, nan, 1, "q" }, // missing explanatory
        .{ "A", nan, 1, 2, 1, "p" }, // missing response
        .{ "A", 4, nan, 2, 1, "q" }, // missing censoring value
        .{ "A", 6, 1, 4, 0, "p" }, // zero weight
        .{ "A", 8, 0, 5, nan, "q" }, // missing weight
        .{ "A", 2, 1, 6, 1.5, "p" },   .{ "A", 10, 1, 7, 1, "q" },
        .{ "A", 11, 0, 3, 1, "p" },    .{ "A", 12, 1, 1, 1, "q" },
        .{ "B", 4, 1, 2, 1, "r" },     .{ "B", 6, 1, 3, 1, "p" },
        .{ "B", 8, 0, 4, 2, "r" },     .{ "B", 5, 1, 5, 1, "p" },
        .{ "B", 9, 1, 6, 1, "r" },     .{ "B", 7, 0, 1, 1, "p" },
        .{ "B", 3, 1, 2, 1, "r" },     .{ "B", 12, 1, 8, 1, "p" },
    };
    for (rows) |r| try ds.appendRow(&.{ .{ .str = r[0] }, .{ .num = r[1] }, .{ .num = r[2] }, .{ .num = r[3] }, .{ .num = r[4] }, .{ .str = r[5] } });
    return ds;
}

const Outcome = struct { rc: u8, out: []const u8, log: []const u8 };
const Fixture = struct {
    arena: std.heap.ArenaAllocator,
    lib: Library = undefined,
    fn a(self: *Fixture) A {
        return self.arena.allocator();
    }
    fn init(self: *Fixture) !void {
        self.lib = Library.init(self.a());
        const s = try survival(self.a());
        try self.lib.put(s.name, s);
        const p = try probe(self.a());
        try self.lib.put(p.name, p);
    }
    fn outcome(self: *Fixture, source: []const u8) !Outcome {
        diag.resetGap();
        defer diag.resetGap();
        var d = diag.Diagnostics.init(self.a());
        var out: std.ArrayList(u8) = .empty;
        var failed = false;
        ql.run(.{ .arena = self.a(), .lib = &self.lib, .diags = &d }, &out, try lex.tokenize(self.a(), source, &d)) catch |err| {
            try expectEqual(error.ParseError, err);
            failed = true;
        };
        const rc = diag.exitCode(diag.gapHit(), d.hasErrors());
        try expectEqual(failed, rc != 0);
        return .{ .rc = rc, .out = out.items, .log = try d.render() };
    }
    fn cx(self: *Fixture, d: *diag.Diagnostics) proc.ProcCtx {
        return .{ .arena = self.a(), .lib = &self.lib, .diags = d };
    }
    fn spec(self: *Fixture, d: *diag.Diagnostics, source: []const u8) !ql.Spec {
        return ql.parse(self.cx(d), try lex.tokenize(self.a(), source, d));
    }
    /// The preliminary tables of every BY group, BY line as SAS prints it.
    fn tables(self: *Fixture, source: []const u8) ![]const u8 {
        var d = diag.Diagnostics.init(self.a());
        const s = try self.spec(&d, source);
        const groups = try ql.plan(self.cx(&d), s);
        var out: std.ArrayList(u8) = .empty;
        for (groups) |g| {
            try expect(ql.unverifiedListing(s, g) == null);
            var by_line: std.ArrayList(u8) = .empty;
            if (s.by_cols.len > 0) try by_line.print(self.a(), "\n{s}={s}\n", .{ s.input.ds.columns.items[s.by_cols[0]].name, std.mem.trim(u8, g.first.?[s.by_cols[0]].str, " ") });
            try ql.renderPreliminary(self.a(), &out, s, g, by_line.items);
        }
        return out.items;
    }
};

fn has(text: []const u8, part: []const u8) !void {
    if (std.mem.indexOf(u8, text, part) == null) {
        std.debug.print("missing: {s}\nin: {s}\n", .{ part, text });
        return error.TestExpectedEqual;
    }
}

test "STAT-QUANTLIFE-001 defaults and explicit PROC and MODEL settings" {
    var fx: Fixture = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer fx.arena.deinit();
    try fx.init();
    var d = diag.Diagnostics.init(fx.a());
    const plain = try fx.spec(&d, "proc quantlife data=survival; model time = drug;");
    try expectEqual(@as(f64, 0.05), plain.alpha);
    try expect(plain.ci == .ew and plain.method == .km and !plain.log and !plain.noint and !plain.process);
    try expectEqual(@as(usize, 20), plain.namelen);
    try expectEqual(@as(usize, 200), plain.nrep);
    try expectEqual(@as(usize, 1000), plain.maxit);
    try expectEqual(@as(f64, 0.99995), plain.kappa);
    try expectEqual(@as(f64, 1e-8), plain.tolerance);
    try expect(plain.seed == null and plain.censor == null and plain.weight == null);
    try expectEqual(@as(usize, 0), plain.quantiles.len + plain.by_cols.len + plain.classes.len);

    const full = try fx.spec(&d, "proc quantlife data=work.d alpha=0.1 ci=pw log method=na namelen=40 nrep=30 seed=7 gridsize=0.01 inittau=0.05 kappa=0.9 maxit=50 nthreads=2 tolerance=1e-6; by g; class k; model y*c(0, 9)=x k / noint quantile=0.25 0.5; weight w;");
    try expectEqual(@as(f64, 0.1), full.alpha);
    try expect(full.ci == .pw and full.method == .na and full.log and full.noint);
    try expectEqual(@as(usize, 40), full.namelen);
    try expectEqual(@as(usize, 30), full.nrep);
    try expectEqual(@as(?u64, 7), full.seed);
    try expectEqual(@as(?f64, 0.01), full.gridsize);
    try expectEqual(@as(?f64, 0.05), full.inittau);
    try expectEqual(@as(usize, 50), full.maxit);
    try expectEqual(@as(usize, 2), full.nthreads);
    try std.testing.expectEqualSlices(f64, &.{ 0, 9 }, full.censor_values);
    try std.testing.expectEqualSlices(f64, &.{ 0.25, 0.5 }, full.quantiles);
    try std.testing.expectEqualSlices(usize, &.{ 3, 5 }, full.effects);
    try std.testing.expectEqualSlices(usize, &.{5}, full.classes);
    try expectEqual(@as(?usize, 4), full.weight);
    try std.testing.expectEqualSlices(usize, &.{0}, full.by_cols);
    try std.testing.expectEqualStrings("work.d", full.data_name);
    const none = try fx.spec(&d, "proc quantlife ci=none; model y = x / quantile=process;");
    try expect(none.ci == .none and none.process);
}

test "STAT-QUANTLIFE-001 documented range errors and duplicate statements" {
    var fx: Fixture = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer fx.arena.deinit();
    try fx.init();
    // SAS: "ERROR: The parameter value 1.5 is not within the required range
    // of 0 and 1." and "... 10 ... of 20 and 200." (reference runs).
    var o = try fx.outcome("proc quantlife data=d alpha=1.5 seed=1; model y*c(0)=x;");
    try expectEqual(@as(u8, 1), o.rc);
    try has(o.log, "The parameter value 1.5 is not within the required range of 0 and 1.");
    o = try fx.outcome("proc quantlife data=d namelen=10 seed=1; model y*c(0)=x;");
    try expectEqual(@as(u8, 1), o.rc);
    try has(o.log, "The parameter value 10 is not within the required range of 20 and 200.");
    o = try fx.outcome("proc quantlife data=d seed=1; class k;");
    try expectEqual(@as(u8, 1), o.rc);
    try has(o.log, "A MODEL statement is required.");
    // The censoring variable must be numeric (p.8337).
    o = try fx.outcome("proc quantlife data=d seed=1; model y*k(0)=x;");
    try expectEqual(@as(u8, 1), o.rc);
    o = try fx.outcome("proc quantlife data=d seed=1; model y*c(0)=nosuch;");
    try expectEqual(@as(u8, 1), o.rc);
    o = try fx.outcome("proc quantlife data=d seed=1 method=xx; model y*c(0)=x;");
    try expectEqual(@as(u8, 1), o.rc);
    // A character effect must be a CLASS variable.
    o = try fx.outcome("proc quantlife data=d seed=1; model y*c(0)=k;");
    try expectEqual(@as(u8, 1), o.rc);
    // Unsorted BY data is a user error.
    o = try fx.outcome("proc quantlife data=d seed=1; by k; model y*c(0)=x;");
    try expectEqual(@as(u8, 1), o.rc);
    try expectEqual(@as(usize, 0), o.out.len);

    var d = diag.Diagnostics.init(fx.a());
    // Two MODEL statements: WARNING, the last is used, nothing of the first.
    const two = try fx.spec(&d, "proc quantlife data=d seed=1; model y*c(0)=x / noint quantile=0.3; model y=x;");
    try expect(two.censor == null and !two.noint and two.quantiles.len == 0);
    try has(try d.render(), "There is more than one MODEL statement. The last one is used.");
    // Two WEIGHT statements: SAS keeps the first.
    const ws = try fx.spec(&d, "proc quantlife data=d seed=1; model y*c(0)=x; weight w; weight x;");
    try expectEqual(@as(?usize, 4), ws.weight);
    // Two BY statements: the last is used (p.8335).
    const bs = try fx.spec(&d, "proc quantlife data=d seed=1; by k; by g; model y*c(0)=x;");
    try std.testing.expectEqualSlices(usize, &.{0}, bs.by_cols);
    // QUANTILE= outside (0,1): WARNING, ignored; none valid means the median.
    var d2 = diag.Diagnostics.init(fx.a());
    const q = try fx.spec(&d2, "proc quantlife data=d seed=1; model y*c(0)=x / quantile=1.2 0.4;");
    try std.testing.expectEqualSlices(f64, &.{0.4}, q.quantiles);
    try has(try d2.render(), "Specified 1-th quantile is not valid. It is ignored.");
    o = try fx.outcome("proc quantlife data=d seed=1; model y*c(0)=x;");
    try has(o.log, "No valid quantiles are specified. PROC QUANTLIFE computes median regression.");
}

test "STAT-QUANTLIFE-001 valid but unimplemented features fail loud" {
    var fx: Fixture = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer fx.arena.deinit();
    try fx.init();
    const cases = [_][]const u8{
        // The fit itself (STAT-QUANTLIFE-002): the reference default program.
        "proc quantlife data=survival seed=1268; class drug; model time*status(0)=drug age / quantile=0.5; run;",
        "proc quantlife data=d seed=1 plots=survival; model y*c(0)=x;",
        "proc quantlife data=d seed=1 outbootest=bo; model y*c(0)=x;",
        "proc quantlife data=d seed=1; model y*c(0)=x; baseline out=b;",
        "proc quantlife data=d seed=1; model y*c(0)=x; output out=o p=p;",
        "proc quantlife data=d seed=1; model y*c(0)=x; t1: test x;",
        "proc quantlife data=d seed=1; model y*c(0)=x; test x;",
        "proc quantlife data=d seed=1; effect s=spline(x); model y*c(0)=x;",
        "proc quantlife data=d seed=1; class k / truncate; model y*c(0)=k;",
        "proc quantlife data=d seed=1; class k; model y*c(0)=x*k;",
        "proc quantlife data=d seed=1; model y*c(0)=x / quantile=process;",
        "proc quantlife data=d; model y*c(0)=x;",
        "proc quantlife data=d seed=1 method=na; model y*c(0)=x;",
        "proc quantlife data=d seed=1; model y*c(0)=x; format x 5.1;",
    };
    for (cases) |source| {
        const o = try fx.outcome(source);
        if (o.rc != 2) std.debug.print("not a gap: {s}\n{s}\n", .{ source, o.log });
        try expectEqual(@as(u8, 2), o.rc);
        try has(o.log, "PROC QUANTLIFE:");
    }
}

test "STAT-QUANTLIFE-001 observation selection and BY boundaries" {
    var fx: Fixture = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer fx.arena.deinit();
    try fx.init();
    var d = diag.Diagnostics.init(fx.a());
    const s = try fx.spec(&d, "proc quantlife data=d seed=7; by g; class k; model y*c(0)=x k; weight w;");
    const groups = try ql.plan(fx.cx(&d), s);
    try expectEqual(@as(usize, 2), groups.len);
    try expectEqual(@as(usize, 12), groups[0].read);
    try expectEqual(@as(usize, 7), groups[0].used);
    try expectEqual(@as(usize, 5), groups[0].events);
    try expectEqual(@as(usize, 2), groups[0].censored);
    const st = groups[0].status;
    try expect(st[3].excluded == .missing_explanatory and st[4].excluded == .missing_response and st[5].excluded == .missing_censor);
    try expect(st[6].excluded == .nonpositive_weight and st[7].excluded == .nonpositive_weight);
    try expect(st[1] == .right_censored and st[0] == .event);
    try expectEqual(@as(usize, 8), groups[1].used);
    try std.testing.expectEqualStrings("r", groups[1].classes[0].labels[1]);
    // Without WEIGHT the zero and missing weights are used observations.
    const nw = try ql.plan(fx.cx(&d), try fx.spec(&d, "proc quantlife data=d seed=1; model y*c(0)=x;"));
    try expectEqual(@as(usize, 1), nw.len);
    try expectEqual(@as(usize, 17), nw[0].used);
    // Empty input: one group, nothing read.
    const empty = try fx.a().create(Dataset);
    empty.* = Dataset.init(fx.a(), "e");
    for ([_][]const u8{ "y", "c", "x" }) |n| _ = try empty.addColumn(n, .num);
    try fx.lib.put(empty.name, empty);
    const o = try fx.outcome("proc quantlife data=e seed=1; model y*c(0)=x;");
    try expectEqual(@as(u8, 2), o.rc);
}

test "STAT-QUANTLIFE-001 preliminary tables match the SAS reference listings" {
    var fx: Fixture = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer fx.arena.deinit();
    try fx.init();
    try std.testing.expectEqualStrings(reference_default, try fx.tables("proc quantlife data=survival seed=1268; class drug; model time*status(0)=drug age / quantile=0.5;"));
    const bw = try fx.tables("proc quantlife data=d seed=7 alpha=0.1 nrep=30; by g; class k; model y*c(0)=x k; weight w;");
    try std.testing.expectEqualStrings(by_weight_a, bw[0..by_weight_a.len]);
    try std.testing.expectEqualStrings(by_weight_b, bw[by_weight_a.len..]);
    try std.testing.expectEqualStrings(log_uncensored, try fx.tables("proc quantlife data=d seed=3 method=na ci=none log; model y=x / quantile=0.25 0.5;"));
    try std.testing.expectEqualStrings(censor_list, try fx.tables("proc quantlife data=d seed=5 ci=pw; model y*c(0,9)=x / quantile=0.5;"));
}

// Expected text: SAS 9.4 / SAS/STAT 15.4 listings (the ticket's reference
// program and the batched reference runs of this ticket), up to the
// Parameter Estimates table.
const reference_default =
    \\
    \\The QUANTLIFE Procedure
    \\
    \\                Model Information
    \\
    \\Data Set                            WORK.SURVIVAL
    \\Dependent Variable                           time
    \\Censoring Variable                         status
    \\Censoring Value(s)                              0
    \\Number of Observations                         80
    \\Method                               Kaplan-Meier
    \\Replications                                  200
    \\Seed for Random Number Generator             1268
    \\
    \\
    \\Number of Observations Read          80
    \\Number of Observations Used          80
    \\
    \\
    \\ Class Level Information
    \\ 
    \\Name      Levels    Values
    \\
    \\drug           2    0 1   
    \\
    \\
    \\Summary of the Number of Event and Censored Values
    \\ 
    \\                                     Percent
    \\   Total       Event    Censored    Censored
    \\
    \\      80          64          16       20.00
++ "\n";
const by_weight_a =
    \\
    \\g=A
    \\
    \\The QUANTLIFE Procedure
    \\
    \\               Model Information
    \\
    \\Data Set                                  WORK.D
    \\Dependent Variable                             y
    \\Censoring Variable                             c
    \\Censoring Value(s)                             0
    \\Weight Variable                                w
    \\Number of Observations                         7
    \\Method                              Kaplan-Meier
    \\Replications                                  30
    \\Seed for Random Number Generator               7
    \\
    \\
    \\Number of Observations Read          12
    \\Number of Observations Used           7
    \\Missing Values                        5
    \\
    \\
    \\g=A
    \\
    \\ Class Level Information
    \\ 
    \\Name      Levels    Values
    \\
    \\k              2    p q   
    \\
    \\
    \\Summary of the Number of Event and Censored Values
    \\ 
    \\                                     Percent
    \\   Total       Event    Censored    Censored
    \\
    \\       7           5           2       28.57
++ "\n";
const by_weight_b =
    \\
    \\g=B
    \\
    \\The QUANTLIFE Procedure
    \\
    \\               Model Information
    \\
    \\Data Set                                  WORK.D
    \\Dependent Variable                             y
    \\Censoring Variable                             c
    \\Censoring Value(s)                             0
    \\Weight Variable                                w
    \\Number of Observations                         8
    \\Method                              Kaplan-Meier
    \\Replications                                  30
    \\Seed for Random Number Generator               7
    \\
    \\
    \\Number of Observations Read           8
    \\Number of Observations Used           8
    \\
    \\
    \\g=B
    \\
    \\ Class Level Information
    \\ 
    \\Name      Levels    Values
    \\
    \\k              2    p r   
    \\
    \\
    \\Summary of the Number of Event and Censored Values
    \\ 
    \\                                     Percent
    \\   Total       Event    Censored    Censored
    \\
    \\       8           6           2       25.00
++ "\n";
const log_uncensored =
    \\
    \\The QUANTLIFE Procedure
    \\
    \\               Model Information
    \\
    \\Data Set                                  WORK.D
    \\Dependent Variable                        Log(y)
    \\Number of Observations                        18
    \\Method                              Kaplan-Meier
    \\Replications                                 200
    \\Seed for Random Number Generator               3
    \\
    \\
    \\Number of Observations Read          20
    \\Number of Observations Used          18
    \\Missing Values                        2
    \\
    \\
    \\Summary of the Number of Event and Censored Values
    \\ 
    \\                                     Percent
    \\   Total       Event    Censored    Censored
    \\
    \\      18          18           0        0.00
++ "\n";
const censor_list =
    \\
    \\The QUANTLIFE Procedure
    \\
    \\               Model Information
    \\
    \\Data Set                                  WORK.D
    \\Dependent Variable                             y
    \\Censoring Variable                             c
    \\Censoring Value(s)                           0 9
    \\Number of Observations                        17
    \\Method                              Kaplan-Meier
    \\Replications                                 200
    \\Seed for Random Number Generator               5
    \\
    \\
    \\Number of Observations Read          20
    \\Number of Observations Used          17
    \\Missing Values                        3
    \\
    \\
    \\Summary of the Number of Event and Censored Values
    \\ 
    \\                                     Percent
    \\   Total       Event    Censored    Censored
    \\
    \\      17          12           5       29.41
++ "\n";
