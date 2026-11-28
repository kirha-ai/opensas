//! STAT-HPPLS-001 permanent checks: PROC HPPLS declarations, defaults, loud
//! boundaries, BY/ID and missing-value rules (S154 ch.64, physical
//! pp.4916-4920, 4931). Data are invented; expected numbers are hand-derived
//! in the comment beside them or are SAS 9.4 / STAT 15.4 listing values
//! (batched run 2026-11-28), never copied from an opensas run.
const std = @import("std");
const t = std.testing;
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const lex = @import("../lexer.zig");
const hppls = @import("hppls.zig");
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
    try hppls.run(e.cx(a), &out, try lex.tokenize(a, text, &e.diags));
    try t.expect(!e.diags.hasErrors());
    return out.items;
}
/// Exit class under the captured reporter: 0 clean, 1 user error, 2 D-009
/// gap. Never spawns a process. A gap must print nothing.
fn exitOf(a: std.mem.Allocator, ds: *Dataset, text: []const u8) !u8 {
    const e = try env(a, ds);
    diag.resetGap();
    defer diag.resetGap();
    var out: std.ArrayList(u8) = .empty;
    const failed = if (hppls.run(e.cx(a), &out, try lex.tokenize(a, text, &e.diags))) |_| false else |_| true;
    const code = diag.exitCode(diag.gapHit(), e.diags.hasErrors());
    if (failed) try t.expect(code != 0);
    if (code == 2) try t.expectEqual(@as(usize, 0), out.items.len);
    return code;
}
fn has(text: []const u8, needle: []const u8) !void {
    if (std.mem.indexOf(u8, text, needle) == null) {
        std.debug.print("missing <{s}> in:\n{s}\n", .{ needle, text });
        return error.TestExpectedEqual;
    }
}

// x centered -1.5,-.5,.5,1.5; y centered -1.5,.5,-.5,1.5: Sxy=4, Sxx=Syy=5,
// r=0.8. One factor carries all of X (100%) and r^2 = 64% of Y.
const simple = [_][2]f64{ .{ 1, 1 }, .{ 2, 3 }, .{ 3, 2 }, .{ 4, 4 } };

test "STAT-HPPLS-001 default listing, NFAC default and hand-derived percentages" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const ds = try table(a, "s", &.{ "x", "y" }, &simple);
    const out = try listing(a, ds, "proc hppls data=s; model y = x; run;");
    try has(out, "Execution Mode       Single-Machine\nNumber of Threads    1");
    try has(out, "WORK.S    V9        Input    On Client");
    try has(out, "Validation Method           None");
    try has(out, "Number of Observations Read           4\nNumber of Observations Used           4");
    // p.4917: default NFAC = min(15, p=1, N=4) = 1.
    try has(out, "Number of Factors                        1");
    try has(out, "        1      100.00000      100.00000       64.00000       64.00000\n");
}

test "STAT-HPPLS-001 missing values, NOPRINT, repeated option, too many factors" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // p.4931: a missing response or predictor excludes the observation.
    const ds = try table(a, "s", &.{ "x", "y" }, &[_][2]f64{ simple[0], simple[1], simple[2], simple[3], .{ M, 5 }, .{ 6, M } });
    const out = try listing(a, ds, "proc hppls data=s nfac=1; model y = x; id x; run;");
    try has(out, "Number of Observations Read           6\nNumber of Observations Used           4");
    try has(out, "64.00000");
    // NOPRINT: no listing.
    try t.expectEqual(@as(usize, 0), (try listing(a, ds, "proc hppls data=s noprint; model y = x; run;")).len);
    // SAS 9.4: a repeated option, last wins; NFAC= above min(p,N) extracts
    // min(p,N) and the Dimensions table keeps the request.
    const two = try listing(a, ds, "proc hppls data=s nfac=1 nfac=3; model y = x; run;");
    try has(two, "Number of Factors                        3");
    try t.expect(std.mem.indexOf(u8, two, "\n        2 ") == null);
}

test "STAT-HPPLS-001 NIPALS stops where SAS stops (SAS 9.4 listing values)" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // Four observations, two responses: SAS prints 66.79030 / 21.65989; the
    // exact fixed point would round to 66.79032 / 21.65988.
    const x = [_]f64{ 3, 4, 5, 5, 3, 2, 2, 6, 1, 7, 1, 3 };
    const y = [_]f64{ 1, 2, 2, 1, 3, 5, 4, 3 };
    const fit = try hppls.nipals(a, &x, &y, 4, 3, 2, 1);
    try t.expectEqualStrings("66.79030", try std.fmt.allocPrint(a, "{d:.5}", .{fit.x_pct[0]}));
    try t.expectEqualStrings("21.65989", try std.fmt.allocPrint(a, "{d:.5}", .{fit.y_pct[0]}));
}

test "STAT-HPPLS-001 documented user errors (SAS 9.4 wording)" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const ds = try table(a, "s", &.{ "x", "z", "y" }, &[_][3]f64{ .{ 1, 2, 1 }, .{ 2, 1, 3 }, .{ 3, 5, 2 }, .{ 4, 3, 4 } });
    const cases = [_][]const u8{
        "proc hppls data=s; run;",
        "proc hppls data=s nfac=0; model y = x; run;",
        "proc hppls data=s namelen=10; model y = x; run;",
        "proc hppls data=s; model y = x; model y = z; run;",
        "proc hppls data=s; model y = y x; run;",
        "proc hppls data=s; model y = nosuch; run;",
        "proc hppls data=s; model y = x; id nosuch; run;",
        "proc hppls data=s bogus; model y = x; run;",
    };
    for (cases) |c| try t.expectEqual(@as(u8, 1), try exitOf(a, ds, c));
}

test "STAT-HPPLS-001 later-ticket features are loud gaps" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const ds = try table(a, "s", &.{ "x", "z", "y" }, &[_][3]f64{ .{ 1, 2, 1 }, .{ 2, 1, 3 }, .{ 3, 5, 2 }, .{ 4, 3, 4 } });
    const cases = [_][]const u8{
        "proc hppls data=s cvtest; model y = x; run;",
        "proc hppls data=s nocvstdize; model y = x; run;",
        "proc hppls data=s nocenter; model y = x; run;",
        "proc hppls data=s noscale; model y = x; run;",
        "proc hppls data=s censcale; model y = x; run;",
        "proc hppls data=s details; model y = x; run;",
        "proc hppls data=s varss; model y = x; run;",
        "proc hppls data=s noclprint; model y = x; run;",
        "proc hppls data=s method=simpls; model y = x; run;",
        "proc hppls data=s method=pls(algorithm=svd); model y = x; run;",
        "proc hppls data=s; class x; model y = x; run;",
        "proc hppls data=s; model y = x / intercept; run;",
        "proc hppls data=s; model y = x*z; run;",
        "proc hppls data=s; model y = x; partition fraction(test=0.5); run;",
        "proc hppls data=s; model y = x; output out=o pred=p; run;",
        "proc hppls data=s; model y = x; performance nthreads=2; run;",
    };
    for (cases) |c| try t.expectEqual(@as(u8, 2), try exitOf(a, ds, c));
    // METHOD=PLS and PERFORMANCE NTHREADS=1 are accepted.
    try t.expectEqual(@as(u8, 0), try exitOf(a, ds, "proc hppls data=s method=pls nfac=1; model y = x; performance nthreads=1; run;"));
}

test "STAT-HPPLS-001 BY groups: per-group counts and listing" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const ds = try table(a, "s", &.{ "g", "x", "y" }, &[_][3]f64{
        .{ 1, 1, 1 }, .{ 1, 2, 3 }, .{ 1, 3, 2 }, .{ 1, 4, 4 },
        .{ 2, 1, 1 }, .{ 2, 2, 3 }, .{ 2, 3, 2 }, .{ 2, 4, 4 }, .{ 2, M, 9 },
    });
    const out = try listing(a, ds, "proc hppls data=s nfac=1; by g; model y = x; run;");
    try has(out, "\ng=1\n\nThe HPPLS Procedure\n\n");
    try has(out, "\ng=2\n\nThe HPPLS Procedure\n\n");
    try has(out, "Number of Observations Read           5\nNumber of Observations Used           4");
    // Unsorted BY data stop the step (user error).
    const bad = try table(a, "u", &.{ "g", "x", "y" }, &[_][3]f64{ .{ 2, 1, 1 }, .{ 2, 2, 3 }, .{ 1, 3, 2 }, .{ 1, 4, 4 } });
    try t.expectEqual(@as(u8, 1), try exitOf(a, bad, "proc hppls data=u nfac=1; by g; model y = x; run;"));
}
