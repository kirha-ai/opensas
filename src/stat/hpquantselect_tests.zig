//! STAT-HPQUANTSELECT-001 permanent tests. Error wordings, the repeated
//! ALPHA= rule and the NAMELEN= range come from a batched SAS 9.4 probe
//! (2026-11-28) of invented data; defaults come from the chapter (pp.4985-
//! 4995). No test reads tests/STAT15.4-oracle/.
const std = @import("std");
const hpqs = @import("hpquantselect.zig");
const diag = @import("../diag.zig");
const lex = @import("../lexer.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Library = @import("../exec.zig").Library;
const A = std.mem.Allocator;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const nan = std.math.nan(f64);

/// Columns: g y x wt id (numeric), c (character). Invented rows: row 4 has
/// weight 0, row 5 weight -1, row 6 a missing response, row 7 a missing x,
/// row 9 a missing weight.
fn sample(a: A) !*Dataset {
    const ds = try a.create(Dataset);
    ds.* = Dataset.init(a, "d");
    for ([_][]const u8{ "g", "y", "x", "wt", "id" }) |name| _ = try ds.addColumn(name, .num);
    _ = try ds.addColumn("c", .char);
    const rows = [_][5]f64{
        .{ 1, 3, 1, 1, 1 },  .{ 1, 5, 2, 2, 2 },   .{ 1, 4, 3, 1, 3 },    .{ 1, 7, 4, 0, 4 },
        .{ 1, 6, 5, -1, 5 }, .{ 1, nan, 6, 1, 6 }, .{ 1, 8, nan, 1, 7 },  .{ 1, 10, 9, nan, 8 },
        .{ 2, 2, 1, 1, 9 },  .{ 2, 4, 2, 1, 10 },  .{ 2, 5, 3, 2, 11 },
    };
    for (rows, 0..) |r, k| try ds.appendRow(&.{ .{ .num = r[0] }, .{ .num = r[1] }, .{ .num = r[2] }, .{ .num = r[3] }, .{ .num = r[4] }, .{ .str = if (k % 2 == 0) "a" else "b" } });
    return ds;
}

const Outcome = struct { rc: u8, out: []const u8, diags: diag.Diagnostics };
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
    /// Exit code under D-009 and the listing, via the captured reporter.
    fn outcome(self: *Fixture, source: []const u8) !Outcome {
        diag.resetGap();
        defer diag.resetGap();
        var d = diag.Diagnostics.init(self.a());
        var out: std.ArrayList(u8) = .empty;
        var failed = false;
        hpqs.run(.{ .arena = self.a(), .lib = &self.lib, .diags = &d }, &out, try lex.tokenize(self.a(), source, &d)) catch |err| {
            try expectEqual(error.ParseError, err);
            failed = true;
        };
        const rc = diag.exitCode(diag.gapHit(), d.hasErrors());
        try expectEqual(failed, rc != 0);
        return .{ .rc = rc, .out = out.items, .diags = d };
    }
    fn spec(self: *Fixture, d: *diag.Diagnostics, source: []const u8) !hpqs.Spec {
        return hpqs.parse(.{ .arena = self.a(), .lib = &self.lib, .diags = d }, try lex.tokenize(self.a(), source, d));
    }
};

fn mentions(d: diag.Diagnostics, text: []const u8) bool {
    for (d.list.items) |m| if (std.mem.indexOf(u8, m.message, text) != null) return true;
    return false;
}

test "STAT-HPQUANTSELECT-001 declarations defaults and explicit settings" {
    var fx: Fixture = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer fx.arena.deinit();
    try fx.init();
    var d = diag.Diagnostics.init(fx.a());
    const plain = try fx.spec(&d, "proc hpquantselect; model y = x;");
    try std.testing.expectEqualStrings("WORK.D", plain.data_name);
    try expectEqual(@as(usize, 1), plain.response);
    try std.testing.expectEqualSlices(usize, &.{2}, plain.effects);
    // pp.4986, 4989: ALPHA=0.05, NAMELEN=20, MAXMACRO=100, median regression.
    try expect(plain.alpha == 0.05 and plain.namelen == 20 and plain.maxmacro == 100);
    try expect(plain.weight == null and plain.seed == null and !plain.noprint and !plain.noclprint and !plain.clb);
    try expectEqual(@as(usize, 0), plain.quantiles.len + plain.classes.len + plain.ids.len + plain.by_cols.len);
    const full = try fx.spec(&d, "proc hpquantselect data=work.d alpha=0.1 namelen=128 maxmacro=5 seed=7 noprint noclprint=3; class c; by x; by descending g notsorted; id id; id c; weight wt; performance nthreads=1; model Y = X c / quantile=0.25 clb;");
    try std.testing.expectEqualSlices(usize, &.{ 2, 5 }, full.effects);
    try std.testing.expectEqualSlices(usize, &.{5}, full.classes);
    try std.testing.expectEqualSlices(usize, &.{ 4, 5 }, full.ids);
    try std.testing.expectEqualSlices(f64, &.{0.25}, full.quantiles);
    try expectEqual(@as(?usize, 3), full.weight);
    try expectEqual(@as(?usize, 3), full.noclprint_n);
    try expectEqual(@as(?u32, 1), full.performance.nthreads);
    try expect(full.alpha == 0.1 and full.namelen == 128 and full.maxmacro == 5 and full.seed.? == 7);
    try expect(full.noprint and full.clb and full.notsorted);
    // p.4987: only the last BY statement is used.
    try std.testing.expectEqualSlices(usize, &.{0}, full.by_cols);
    try std.testing.expectEqualSlices(bool, &.{true}, full.by_desc);
    // Probe: a repeated ALPHA= takes the last value.
    const twice = try fx.spec(&d, "proc hpquantselect alpha=0.1 alpha=0.2; model y = x / clb;");
    try expect(twice.alpha == 0.2);
    try expect(!d.hasErrors());
}

test "STAT-HPQUANTSELECT-001 invalid declarations are user errors with SAS wording" {
    var fx: Fixture = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer fx.arena.deinit();
    try fx.init();
    const cases = [_]struct { src: []const u8, text: []const u8 }{
        .{ .src = "proc hpquantselect; model y = x; weight wt; weight id;", .text = "Only one WEIGHT statement can be specified." },
        .{ .src = "proc hpquantselect; model y = x; weight c;", .text = "The variable 'c' from data source WORK.D.DATA has been specified in the WEIGHT statement but is not a numeric variable." },
        .{ .src = "proc hpquantselect alpha=1.5; model y = x;", .text = "The parameter value 1.5 is not within the required range of 0 and 1." },
        .{ .src = "proc hpquantselect namelen=10; model y = x;", .text = "The parameter value 10 is not within the required range of 20 and 128." },
        .{ .src = "proc hpquantselect; model y = x; id nosuch;", .text = "Variable NOSUCH not found." },
        .{ .src = "proc hpquantselect bogus; model y = x;", .text = "invalid statement or token bogus" },
        .{ .src = "proc hpquantselect; weight wt;", .text = "a MODEL statement is required" },
        .{ .src = "proc hpquantselect; model y = x; class c;", .text = "must precede the MODEL statement" },
        .{ .src = "proc hpquantselect; model y = c;", .text = "does not match type prescribed" },
        .{ .src = "proc hpquantselect data=absent; model y = x;", .text = "input data set not found" },
        .{ .src = "proc hpquantselect; model y = x / bogus;", .text = "invalid statement or token bogus" },
    };
    for (cases) |c| {
        const r = try fx.outcome(c.src);
        try expectEqual(@as(u8, 1), r.rc);
        try expectEqual(@as(usize, 0), r.out.len);
        try expect(mentions(r.diags, c.text));
    }
}

test "STAT-HPQUANTSELECT-001 unimplemented valid features fail loud" {
    var fx: Fixture = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer fx.arena.deinit();
    try fx.init();
    // Gaps raised before any listing text.
    for ([_][]const u8{
        "proc hpquantselect; model y = x; selection method=forward;",
        "proc hpquantselect; model y = x; output out=o p=p;",
        "proc hpquantselect; model y = x; partition fraction(test=0.2);",
        "proc hpquantselect; model y = x; code file='x.sas';",
        "proc hpquantselect; model y = x; performance nthreads=4;",
        "proc hpquantselect; model y = x; performance details;",
        "proc hpquantselect fmtlibxml=f; model y = x;",
        "proc hpquantselect; model y = x / noint;",
        "proc hpquantselect; model y = x / sparsity(iid);",
        "proc hpquantselect; model y = x / quantile=0.25 0.75;",
        "proc hpquantselect; class c(ref='a'); model y = x c;",
        "proc hpquantselect; class c; model y = x;",
        "proc hpquantselect noclprint; class c; model y = x c;",
        "proc hpquantselect seed=1 seed=2; model y = x;",
        "proc hpquantselect; model y = x*x;",
        "proc hpquantselect; class c; by g; model y = x c; weight wt;",
    }) |src| {
        const r = try fx.outcome(src);
        try expectEqual(@as(u8, 2), r.rc);
        if (std.mem.indexOf(u8, src, "by g") == null) try expectEqual(@as(usize, 0), r.out.len);
    }
}

test "STAT-HPQUANTSELECT-001 pre-fit tables, selection counts and the fit gap" {
    var fx: Fixture = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer fx.arena.deinit();
    try fx.init();
    // Rows used: 1, 2, 3, 9, 10, 11 (zero, negative and missing weights and
    // missing response or regressor are excluded, p.4995 and the probe).
    const r = try fx.outcome("proc hpquantselect; model y = x; weight wt; id id; performance nthreads=1;");
    try expectEqual(@as(u8, 2), r.rc);
    try expect(std.mem.indexOf(u8, r.out, "Number of Observations Read              11\nNumber of Observations Used               6\n") != null);
    try expect(std.mem.indexOf(u8, r.out, "Weight Variable           wt      \nOptimization Algorithm    Interior\n") != null);
    try expect(std.mem.indexOf(u8, r.out, "Number of Threads    1") != null);
    try expect(std.mem.indexOf(u8, r.out, "Class Parameterization") == null);
    try expect(mentions(r.diags, "STAT-HPQUANTSELECT-002"));
    try expect(mentions(r.diags, "single-machine mode"));
    // NOPRINT prints nothing but the fit is still a gap (rc 2).
    const quiet = try fx.outcome("proc hpquantselect noprint; model y = x;");
    try expectEqual(@as(u8, 2), quiet.rc);
    try expectEqual(@as(usize, 0), quiet.out.len);
}
