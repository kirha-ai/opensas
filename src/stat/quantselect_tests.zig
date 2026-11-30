//! STAT-QUANTSELECT-001 permanent tests. Expected counts and table text come
//! from the invented data below by hand (observation exclusion rules of
//! p.8491) and from the layouts of a SAS 9.4 probe on the same data shape;
//! no test reads tests/STAT15.4-oracle/.
const std = @import("std");
const qs = @import("quantselect.zig");
const diag = @import("../diag.zig");
const lex = @import("../lexer.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Library = @import("../exec.zig").Library;
const A = std.mem.Allocator;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const expectEqualStrings = std.testing.expectEqualStrings;
const nan = std.math.nan(f64);

/// Rows: g, y, x1, x2, c, wt. Row 3 has weight 0, row 4 a negative weight,
/// row 5 a missing weight, row 8 a missing response, row 9 a blank CLASS level.
fn sample(a: A) !*Dataset {
    const ds = try a.create(Dataset);
    ds.* = Dataset.init(a, "w");
    for ([_][]const u8{ "g", "y", "x1", "x2" }) |name| _ = try ds.addColumn(name, .num);
    _ = try ds.addColumn("c", .char);
    _ = try ds.addColumn("wt", .num);
    const rows = [_]struct { f64, f64, f64, f64, []const u8, f64 }{
        .{ 1, 3, 1, 2, "a", 1 },   .{ 1, 5, 2, 1, "b", 2 },   .{ 1, 4, 3, 3, "a", 0 },  .{ 1, 7, 4, 5, "b", -1 },
        .{ 1, 6, 5, 4, "a", nan }, .{ 1, 8, 6, 7, "b", 1 },   .{ 1, 9, 7, 6, "a", 1 },  .{ 1, nan, 8, 9, "b", 1 },
        .{ 1, 10, 9, 8, " ", 1 },  .{ 1, 11, 10, 12, "a", 1 }, .{ 1, 12, 11, 10, "b", 1 }, .{ 2, 4, 1, 2, "a", 1 },
        .{ 2, 6, 2, 3, "b", 1 },   .{ 2, 5, 3, 1, "a", 1 },   .{ 2, 7, 4, 6, "b", 1 },
    };
    for (rows) |r| try ds.appendRow(&.{ .{ .num = r[0] }, .{ .num = r[1] }, .{ .num = r[2] }, .{ .num = r[3] }, .{ .str = r[4] }, .{ .num = r[5] } });
    return ds;
}

const Outcome = struct { rc: u8, out: []const u8, errors: []const u8 };
const Fixture = struct {
    arena: std.heap.ArenaAllocator,
    lib: Library = undefined,
    fn a(self: *Fixture) A {
        return self.arena.allocator();
    }
    fn init(self: *Fixture) !void {
        self.lib = Library.init(self.a());
        const ds = try sample(self.a());
        try self.lib.put(ds.name, ds);
    }
    /// Exit code under D-009, the listing and the error text, via the
    /// captured reporter.
    fn outcome(self: *Fixture, source: []const u8) !Outcome {
        diag.resetGap();
        defer diag.resetGap();
        var d = diag.Diagnostics.init(self.a());
        var out: std.ArrayList(u8) = .empty;
        var failed = false;
        qs.run(.{ .arena = self.a(), .lib = &self.lib, .diags = &d }, &out, try lex.tokenize(self.a(), source, &d)) catch |err| {
            try expectEqual(error.ParseError, err);
            failed = true;
        };
        const rc = diag.exitCode(diag.gapHit(), d.hasErrors());
        try expectEqual(failed, rc != 0);
        return .{ .rc = rc, .out = out.items, .errors = try d.render() };
    }
    fn spec(self: *Fixture, d: *diag.Diagnostics, source: []const u8) !qs.Spec {
        return qs.parse(.{ .arena = self.a(), .lib = &self.lib, .diags = d }, try lex.tokenize(self.a(), source, d));
    }
};

test "STAT-QUANTSELECT-001 declarations: defaults and explicit settings" {
    var fx: Fixture = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer fx.arena.deinit();
    try fx.init();
    var d = diag.Diagnostics.init(fx.a());
    const s = try fx.spec(&d, "proc quantselect data=w; model y = x1 x2; run;");
    try expectEqual(qs.Method.stepwise, s.method);
    try expectEqual(@as(usize, 20), s.namelen);
    try expectEqual(@as(usize, 100), s.maxmacro);
    try expectEqual(@as(usize, 0), s.quantiles.len);
    try expect(s.weight == null and !s.noint and !s.noprint);
    const e = try fx.spec(&d, "proc quantselect data=w namelen=30 maxmacro=5 seed=7 noprint algorithm=simplex; class c; weight wt; " ++
        "model y = x1 c / quantiles=0.1 0.9 noint selection=lasso(adaptive stop=aic choose=sbc sh=7); run;");
    try expectEqual(@as(usize, 30), e.namelen);
    try expectEqual(@as(usize, 5), e.maxmacro);
    try expect(e.noprint and e.noint and e.adaptive);
    try expectEqual(qs.Method.lasso, e.method);
    try expectEqual(qs.Criterion.aic, e.stop.?);
    try expectEqual(qs.Criterion.sbc, e.choose.?);
    try expectEqual(@as(f64, 7), e.sh.?);
    try expectEqual(@as(usize, 2), e.quantiles.len);
    try expectEqual(@as(usize, 5), e.weight.?);
    // p.8476: only the last BY statement is used.
    const b = try fx.spec(&d, "proc quantselect data=w; by x1; by descending g; model y = x1; run;");
    try expectEqual(@as(usize, 1), b.by_cols.len);
    try expectEqual(@as(usize, 0), b.by_cols[0]);
    try expect(b.by_desc[0]);
}

test "STAT-QUANTSELECT-001 Model Information rows per selection method" {
    var fx: Fixture = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer fx.arena.deinit();
    try fx.init();
    var d = diag.Diagnostics.init(fx.a());
    const cases = [_]struct { []const u8, []const []const u8 }{
        .{ "weight wt; model y = x1;", &.{ "Data Set=WORK.W", "Dependent Variable=y", "Weight=wt", "Selection Method=Stepwise", "Quantile Type=Single Level", "Select Criterion=SBC", "Stop Criterion=SBC", "Choose Criterion=SBC" } },
        .{ "model y = x1 / selection=lasso;", &.{ "Data Set=WORK.W", "Dependent Variable=y", "Selection Method=Standard LASSO", "Quantile Type=Single Level", "Stop Criterion=SBC", "Choose Criterion=SBC" } },
        .{ "model y = x1 / selection=none quantile=0.25;", &.{ "Data Set=WORK.W", "Dependent Variable=y", "Selection Method=None", "Quantile Type=Single Level" } },
        .{ "model y = x1 / selection=backward;", &.{ "Data Set=WORK.W", "Dependent Variable=y", "Selection Method=Backward", "Quantile Type=Single Level", "Select Criterion=SBC", "Stop Criterion=SBC", "Choose Criterion=SBC" } },
    };
    for (cases) |c| {
        const s = try fx.spec(&d, try std.fmt.allocPrint(fx.a(), "proc quantselect data=w; {s} run;", .{c[0]}));
        const rows = try qs.modelInfo(fx.a(), s);
        try expectEqual(c[1].len, rows.len);
        for (rows, c[1]) |r, want| try expectEqualStrings(want, try std.fmt.allocPrint(fx.a(), "{s}={s}", .{ r[0], r[1] }));
    }
}

test "STAT-QUANTSELECT-001 weighted listing: exclusion counts, class levels, dimensions, then a loud selection gap" {
    var fx: Fixture = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer fx.arena.deinit();
    try fx.init();
    const o = try fx.outcome("proc quantselect data=w; class c; weight wt; model y = x1 x2 c; run;");
    try expectEqual(@as(u8, 2), o.rc);
    // 15 read; rows 3,4,5 (weight 0/-1/.), 8 (missing y), 9 (blank c) dropped.
    const want =
        \\
        \\The QUANTSELECT Procedure
        \\
        \\        Model Information
        \\
        \\Data Set                    WORK.W
        \\Dependent Variable               y
        \\Weight                          wt
        \\Selection Method          Stepwise
        \\Quantile Type         Single Level
        \\Select Criterion               SBC
        \\Stop Criterion                 SBC
        \\Choose Criterion               SBC
        \\
        \\
        \\Number of Observations Read                       15
        \\Number of Observations Used                       10
        \\Number of Observations Used for Training          10
        \\
        \\
        \\  Class Level Information
        \\
    ++ " \n" ++
        \\Class      Levels    Values
        \\
        \\
    ++ "c               2    a b   \n" ++
        \\
        \\
        \\       Dimensions
        \\
        \\Number of Effects       4
        \\Number of Parameters    5
        \\
    ;
    try expectEqualStrings(want, o.out);
    try expect(std.mem.indexOf(u8, o.errors, "STAT-QUANTSELECT-002") != null);
}

test "STAT-QUANTSELECT-001 BY groups: Model Information once, then the first group's tables" {
    var fx: Fixture = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer fx.arena.deinit();
    try fx.init();
    const o = try fx.outcome("proc quantselect data=w; by g; class c; model y = x1 x2 c / selection=forward; run;");
    try expectEqual(@as(u8, 2), o.rc);
    // Group g=1: 11 read, rows 8 (missing y) and 9 (blank c) dropped; weight unused.
    try expect(std.mem.indexOf(u8, o.out, "Selection Method           Forward\n") != null);
    // The BY line follows the CENTER option (shared appendByLine).
    try expect(std.mem.indexOf(u8, o.out, "Choose Criterion               SBC\n\n") != null);
    try expect(std.mem.indexOf(u8, o.out, "g=1\n\nThe QUANTSELECT Procedure\n\nNumber of Observations Read                       11\nNumber of Observations Used                        9\n") != null);
    try expectEqual(@as(usize, 1), std.mem.count(u8, o.out, "Model Information"));
    try expect(std.mem.indexOf(u8, o.out, "g=2") == null);
}

test "STAT-QUANTSELECT-001 NOINT dimensions and an intercept-only model" {
    var fx: Fixture = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer fx.arena.deinit();
    try fx.init();
    const o = try fx.outcome("proc quantselect data=w; model y = x1 x2 / noint selection=none; run;");
    try expectEqual(@as(u8, 2), o.rc);
    try expect(std.mem.endsWith(u8, o.out, "Number of Effects       2\nNumber of Parameters    2\n"));
    const e = try fx.outcome("proc quantselect data=w; model y = ; run;");
    try expectEqual(@as(u8, 2), e.rc);
    try expect(std.mem.endsWith(u8, e.out, "Number of Effects       1\nNumber of Parameters    1\n"));
}

test "STAT-QUANTSELECT-001 all weights excluded is a user error after the tables" {
    var fx: Fixture = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer fx.arena.deinit();
    try fx.init();
    const o = try fx.outcome("proc quantselect data=w; where wt <= 0; weight wt; model y = x1; run;");
    try expectEqual(@as(u8, 1), o.rc);
    try expect(std.mem.indexOf(u8, o.out, "Number of Observations Used                        0\n") != null);
    try expect(std.mem.indexOf(u8, o.errors, "Selection aborted because there are no suitable observations for training.") != null);
}

test "STAT-QUANTSELECT-001 invalid input is a user error (rc 1) with no listing" {
    var fx: Fixture = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer fx.arena.deinit();
    try fx.init();
    const cases = [_]struct { []const u8, []const u8 }{
        .{ "proc quantselect data=w namelen=10; model y = x1; run;", "The parameter value 10 is not within the required range of 20 and 200." },
        .{ "proc quantselect data=w; model c = x1; run;", "Variable c in list does not match type prescribed for this list." },
        .{ "proc quantselect data=w; model y = x1 nosuch; run;", "Variable nosuch not found." },
        .{ "proc quantselect data=w; weight c; model y = x1; run;", "Variable c in list does not match type prescribed for this list." },
        .{ "proc quantselect data=w; model y = c; run;", "Variable c in list does not match type prescribed for this list." },
        .{ "proc quantselect data=w; model y = x1; class c; run;", "CLASS statement must precede the MODEL statement" },
        .{ "proc quantselect data=w; class c; run;", "a MODEL statement is required" },
        .{ "proc quantselect data=w; model y = x1 / selection=sideways; run;", "invalid statement or token sideways" },
        .{ "proc quantselect data=w; by x1; model y = x2; run;", "not sorted" },
    };
    for (cases) |c| {
        const o = try fx.outcome(c[0]);
        try expectEqual(@as(u8, 1), o.rc);
        try expectEqual(@as(usize, 0), o.out.len);
        try expect(std.mem.indexOf(u8, o.errors, c[1]) != null);
    }
}

test "STAT-QUANTSELECT-001 valid but unimplemented features fail loud (rc 2) before any listing" {
    var fx: Fixture = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer fx.arena.deinit();
    try fx.init();
    const cases = [_][]const u8{
        "proc quantselect data=w algorithm=smooth; model y = x1; run;",
        "proc quantselect data=w testdata=w; model y = x1; run;",
        "proc quantselect data=w; partition fraction(validate=0.3); model y = x1; run;",
        "proc quantselect data=w; model y = x1 / quantile=process; run;",
        "proc quantselect data=w; model y = x1*x2; run;",
        "proc quantselect data=w; class c(ref='a'); model y = c; run;",
        "proc quantselect data=w; model y = x1 / details=all; run;",
        "proc quantselect data=w; model y = x1 / selection=forward(select=sl); run;",
        "proc quantselect data=w; model y = x1 / selection=lasso(stop=aic); run;",
        "proc quantselect data=w; output out=o p=p; model y = x1; run;",
    };
    for (cases) |c| {
        const o = try fx.outcome(c);
        try expectEqual(@as(u8, 2), o.rc);
        try expectEqual(@as(usize, 0), o.out.len);
    }
}
