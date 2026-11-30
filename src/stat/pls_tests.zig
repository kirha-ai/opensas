//! STAT-PLS-001 permanent checks: PROC PLS declarations, defaults, loud
//! boundaries, BY/ID and missing-value rules (S154 ch.95, physical
//! pp.7686-7696, 7704). All data are invented; every expected number is
//! hand-derived in the comment beside it, never copied from a run; the
//! listings, the user errors and the default-NFAC NOTE were also confirmed
//! on SAS 9.4 (one batched run, 2026-11-28).
const std = @import("std");
const t = std.testing;
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const lex = @import("../lexer.zig");
const pls = @import("pls.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Value = @import("../value.zig").Value;
const Library = @import("../exec.zig").Library;
const M = std.math.nan(f64);

fn table(a: std.mem.Allocator, name: []const u8, comptime names: []const []const u8, rows: []const [names.len]f64) !*Dataset {
    const ds = try a.create(Dataset);
    ds.* = Dataset.init(a, name);
    for (names) |column| _ = try ds.addColumn(column, .num);
    for (rows) |values| {
        var cells: [names.len]Value = undefined;
        for (values, &cells) |v, *cell| cell.* = if (std.math.isNan(v)) Value.missing else .{ .num = v };
        try ds.appendRow(&cells);
    }
    return ds;
}
const Env = struct {
    lib: Library,
    diags: diag.Diagnostics,
    fn cx(self: *Env, a: std.mem.Allocator) proc.ProcCtx {
        return .{ .arena = a, .lib = &self.lib, .diags = &self.diags };
    }
};
fn env(a: std.mem.Allocator, ds: *Dataset) !*Env {
    const e = try a.create(Env);
    e.* = .{ .lib = Library.init(a), .diags = diag.Diagnostics.init(a) };
    try e.lib.put(ds.name, ds);
    return e;
}
fn listing(a: std.mem.Allocator, ds: *Dataset, text: []const u8) ![]const u8 {
    const e = try env(a, ds);
    var out: std.ArrayList(u8) = .empty;
    try pls.run(e.cx(a), &out, try lex.tokenize(a, text, &e.diags));
    try t.expect(!e.diags.hasErrors());
    return out.items;
}
/// Exit class under the captured reporter: 0 clean, 1 user error, 2 D-009
/// gap. Never spawns a process.
fn exitOf(a: std.mem.Allocator, ds: *Dataset, text: []const u8) !u8 {
    const e = try env(a, ds);
    diag.resetGap();
    defer diag.resetGap();
    var out: std.ArrayList(u8) = .empty;
    const failed = if (pls.run(e.cx(a), &out, try lex.tokenize(a, text, &e.diags))) |_| false else |_| true;
    const code = diag.exitCode(diag.gapHit(), e.diags.hasErrors());
    if (failed) try t.expect(code != 0);
    if (code != 0) try t.expectEqual(@as(usize, 0), out.items.len);
    return code;
}
fn has(text: []const u8, needle: []const u8) !void {
    if (std.mem.indexOf(u8, text, needle) == null) {
        std.debug.print("missing <{s}> in:\n{s}\n", .{ needle, text });
        return error.TestExpectedEqual;
    }
}
fn squash(a: std.mem.Allocator, text: []const u8) ![]const u8 {
    var o: std.ArrayList(u8) = .empty;
    var it = std.mem.tokenizeAny(u8, text, " \n");
    while (it.next()) |w| {
        if (o.items.len > 0) try o.append(a, ' ');
        try o.appendSlice(a, w);
    }
    return o.items;
}

// x centered -1.5,-.5,.5,1.5; y centered -1.5,.5,-.5,1.5: Sxy=4, Sxx=Syy=5,
// r=0.8. One factor carries all of X (100%) and r^2 = 64% of Y.
const simple = [_][2]f64{ .{ 1, 1 }, .{ 2, 3 }, .{ 3, 2 }, .{ 4, 4 } };

test "STAT-PLS-001 default listing, one predictor: 100% of X and r^2 of Y" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const ds = try table(a, "s", &.{ "x", "y" }, &simple);
    const text = try squash(a, try listing(a, ds, "proc pls data=s; model y = x; run;"));
    // Default NFAC = min(15, p=1, N=4) = 1 (p.7690).
    try has(text, "The PLS Procedure Data Set WORK.S Factor Extraction Method Partial Least Squares PLS Algorithm NIPALS Number of Response Variables 1 Number of Predictor Parameters 1 Missing Value Handling Exclude Number of Factors 1 Number of Observations Read 4 Number of Observations Used 4");
    try has(text, "Current Total 1 100.0000 100.0000 64.0000 64.0000");
}

// Orthogonal standardized predictors (x1'x2 = 0, both centered): R = I, so
// w is r_xy/|r_xy|, factor 1 carries |Rw|^2/(w'Rw)/2 = 50% of X and all of
// the OLS R^2 = r1^2 + r2^2 of Y. y centered -1,-2,1,0,2 (Syy=10):
// r1 = 8/sqrt(10*10) = 0.8, r2 = 2/sqrt(14*10): R^2 = 0.64 + 4/140 = 0.668571...
const ortho = [_][3]f64{ .{ -2, 2, 1 }, .{ -1, -1, 0 }, .{ 0, -2, 3 }, .{ 1, -1, 2 }, .{ 2, 2, 4 } };

test "STAT-PLS-001 orthogonal predictors: first factor shares X evenly and takes OLS R^2" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const ds = try table(a, "o", &.{ "x1", "x2", "y" }, &ortho);
    const text = try squash(a, try listing(a, ds, "proc pls data=o nfac=1 method=pls missing=none; model y = x1 x2; run;"));
    try has(text, "Number of Predictor Parameters 2 Missing Value Handling Exclude Number of Factors 1");
    try has(text, "Current Total 1 50.0000 50.0000 66.8571 66.8571");
    // The second factor would be built on an exactly zero X'Y: loud.
    try t.expectEqual(@as(u8, 2), try exitOf(a, ds, "proc pls data=o nfac=2; model y = x1 x2; run;"));
}

test "STAT-PLS-001 missing values exclude the observation; counts read/used" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // p.7704: a missing predictor or response excludes the row; the
    // remaining rows are `simple`, so the fit is unchanged (64%).
    const rows = [_][2]f64{ .{ 1, 1 }, .{ M, 5 }, .{ 2, 3 }, .{ 3, 2 }, .{ 7, M }, .{ 4, 4 } };
    const ds = try table(a, "m", &.{ "x", "y" }, &rows);
    const text = try squash(a, try listing(a, ds, "proc pls data=m; model y = x; run;"));
    try has(text, "Number of Observations Read 6 Number of Observations Used 4");
    try has(text, "1 100.0000 100.0000 64.0000 64.0000");
}

test "STAT-PLS-001 BY groups are analysed separately in order; ID and NOPRINT" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // Group 1 is `simple` (r^2 = 64%); group 2 has y = 2x exactly (100%).
    const rows = [_][3]f64{ .{ 1, 1, 1 }, .{ 1, 2, 3 }, .{ 1, 3, 2 }, .{ 1, 4, 4 }, .{ 2, 1, 2 }, .{ 2, 2, 4 }, .{ 2, 3, 6 } };
    const ds = try table(a, "b", &.{ "g", "x", "y" }, &rows);
    const text = try squash(a, try listing(a, ds, "proc pls data=b; by g; id x; model y = x; run;"));
    try has(text, "g=1 The PLS Procedure Data Set WORK.B");
    try has(text, "Read 4 Number of Observations Used 4 g=1 The PLS Procedure");
    try has(text, "1 100.0000 100.0000 64.0000 64.0000 g=2 The PLS Procedure");
    try has(text, "Read 3 Number of Observations Used 3 g=2 The PLS Procedure");
    try has(text, "1 100.0000 100.0000 100.0000 100.0000");
    // p.7693: only the last BY statement is used.
    try has(try squash(a, try listing(a, ds, "proc pls data=b; by x; by g; model y = x; run;")), "g=2");
    try t.expectEqual(@as(usize, 0), (try listing(a, ds, "proc pls data=b noprint; by g; model y = x; run;")).len);
    // Unsorted BY data is a user error.
    const unsorted = [_][3]f64{ .{ 2, 1, 2 }, .{ 2, 2, 4 }, .{ 1, 1, 1 }, .{ 1, 2, 3 } };
    const us = try table(a, "u", &.{ "g", "x", "y" }, &unsorted);
    try t.expectEqual(@as(u8, 1), try exitOf(a, us, "proc pls data=u; by g; model y = x; run;"));
}

test "STAT-PLS-001 parse defaults, explicit options and the default-NFAC note" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const ds = try table(a, "o", &.{ "x1", "x2", "y" }, &ortho);
    const e = try env(a, ds);
    const d = try pls.parse(e.cx(a), try lex.tokenize(a, "proc pls; model y = x1-x2; id y; run;", &e.diags));
    try t.expect(d.nfac == null and !d.noprint);
    try t.expectEqualSlices(usize, &.{ 0, 1 }, d.predictors);
    try t.expectEqualSlices(usize, &.{2}, d.responses);
    try t.expectEqualSlices(usize, &.{2}, d.ids);
    const d2 = try pls.parse(e.cx(a), try lex.tokenize(a, "proc pls data=o NFAC=1 NoPrint; model y = x1 x2; run;", &e.diags));
    try t.expect(d2.nfac.? == 1 and d2.noprint);
    var out: std.ArrayList(u8) = .empty;
    const before = e.diags.count();
    try pls.run(e.cx(a), &out, try lex.tokenize(a, "proc pls data=o nfac=1; model y = x1 x2; run;", &e.diags));
    try t.expectEqual(before, e.diags.count()); // explicit NFAC: no NOTE
}

test "STAT-PLS-001 user errors and loud gaps under the captured reporter" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const ds = try table(a, "o", &.{ "x1", "x2", "y" }, &ortho);
    const user = [_][]const u8{
        "proc pls data=o; run;", // MODEL required (p.7686)
        "proc pls data=o; model y x1; run;",
        "proc pls data=o; model y = nope; run;",
        "proc pls data=o; model = x1; run;",
        "proc pls data=o nfac=-1; model y = x1; run;",
        "proc pls data=o nfac=1.5; model y = x1; run;",
        "proc pls data=o bogus; model y = x1; run;",
        "proc pls data=nothere; model y = x1; run;",
        "proc pls data=o; model y = x1; by nope; run;",
        "proc pls data=o nfac=0; model y = x1; run;", // SAS: minimum allowed value of 1
    };
    for (user) |src| try t.expectEqual(@as(u8, 1), try exitOf(a, ds, src));
    const gaps = [_][]const u8{
        "proc pls data=o cv=one; model y = x1; run;", // STAT-PLS-005
        "proc pls data=o cv=split cvtest(seed=1); model y = x1; run;",
        "proc pls data=o nocvstdize; model y = x1; run;",
        "proc pls data=o method=pcr; model y = x1; run;", // STAT-PLS-004
        "proc pls data=o method=pls(algorithm=svd); model y = x1; run;",
        "proc pls data=o method=simpls; model y = x1; run;",
        "proc pls data=o missing=avg; model y = x1; run;",
        "proc pls data=o missing=em; model y = x1; run;",
        "proc pls data=o noscale; model y = x1; run;",
        "proc pls data=o nocenter; model y = x1; run;",
        "proc pls data=o varscale; model y = x1; run;",
        "proc pls data=o censcale; model y = x1; run;",
        "proc pls data=o details; model y = x1; run;", // STAT-PLS-007
        "proc pls data=o varss; model y = x1; run;",
        "proc pls data=o plots=none; model y = x1; run;", // STAT-PLS-008
        "proc pls data=o plot=corrload(nfac=3); model y = x1; run;",
        "proc pls data=o; model y = x1; output out=p p=py; run;", // STAT-PLS-006
        "proc pls data=o; class x1; model y = x1; run;", // STAT-PLS-003
        "proc pls data=o; effect s = poly(x1/degree=2); model y = s; run;",
        "proc pls data=o; model y = x1 / solution; run;",
        "proc pls data=o; model y = x1*x2; run;",
        "proc pls data=o; model y = x1; model y = x2; run;",
        "proc pls data=o nfac=1 nfac=1; model y = x1; run;",
        "proc pls data=o nfac=3; model y = x1 x2; run;", // more than min(p, N-1)
        "proc pls data=o; model y = y x1; run;",
    };
    for (gaps) |src| {
        const code = try exitOf(a, ds, src);
        if (code != 2) std.debug.print("expected gap: {s}\n", .{src});
        try t.expectEqual(@as(u8, 2), code);
    }
    // SAS 9.4 (verified): an unknown ID variable is an ERROR, the statement
    // is deleted and the listing is still printed.
    {
        const e = try env(a, ds);
        var out: std.ArrayList(u8) = .empty;
        try pls.run(e.cx(a), &out, try lex.tokenize(a, "proc pls data=o; id nope; model y = x1; run;", &e.diags));
        try t.expect(e.diags.hasErrors());
        try has(try squash(a, out.items), "1 100.0000 100.0000 64.0000 64.0000");
    }
    // SAS 9.4 (verified): an empty data set is "No valid observations." (rc 1).
    const none = try table(a, "z", &.{ "x", "y" }, &[_][2]f64{});
    try t.expectEqual(@as(u8, 1), try exitOf(a, none, "proc pls data=z; model y = x; run;"));
    // A constant predictor cannot be scaled: loud, never a silent fit.
    const flat = [_][2]f64{ .{ 1, 1 }, .{ 1, 2 }, .{ 1, 3 } };
    try t.expectEqual(@as(u8, 2), try exitOf(a, try table(a, "f", &.{ "x", "y" }, &flat), "proc pls data=f; model y = x; run;"));
    // A character predictor needs CLASS (STAT-PLS-003).
    const cs = try a.create(Dataset);
    cs.* = Dataset.init(a, "c");
    _ = try cs.addColumn("c", .char);
    _ = try cs.addColumn("y", .num);
    try cs.appendRow(&.{ .{ .str = "a" }, .{ .num = 1 } });
    try cs.appendRow(&.{ .{ .str = "b" }, .{ .num = 2 } });
    try t.expectEqual(@as(u8, 2), try exitOf(a, cs, "proc pls data=c; model y = c; run;"));
}
