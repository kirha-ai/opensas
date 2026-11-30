//! STAT-SCORE-005 permanent tests: PROC SCORE "Computational Resources"
//! (S154 ch. 109, PDF p. 8912). The section documents no option: it gives
//! array-storage (8v(3 + v/b + s) bytes with BY, 8v(4 + v/s) without) and
//! time (vs to build the scoring matrix, nvs to score) approximations.
//! Those are SAS-internal estimates; opensas reports no resource figures and
//! these tests claim no timing or memory measurement. What is checked:
//!   - results stay equivalent at a nontrivial v x s x n size, with and
//!     without BY processing (the two storage modes the section names) and
//!     under a permuted VAR order (scoring-matrix construction order);
//!   - execution-mode requests that SAS 9.4 rejects for PROC SCORE (THREADS,
//!     NOTHREADS, CPUCOUNT= on the PROC statement, a PERFORMANCE statement)
//!     are visible user errors (rc 1), never silently ignored. Verified with
//!     one SAS 9.4 run: ERROR 22-322 "expecting one of the following: ;, (,
//!     DATA, NOSTD, OUT, PREDICT, RESIDUAL, SCORE, TYPE." for the options and
//!     ERROR 180-322 for PERFORMANCE. The global THREADS/NOTHREADS/CPUCOUNT=
//!     system options leave SAS results unchanged (corpus fixture
//!     stat_score005_resources.sas).
//! All data are invented (D-011). Expected values are exact integer hand
//! arithmetic (sum_k c_jk * x_k), never opensas output: every input and
//! coefficient is a small integer, so the double result is exact in any
//! summation order and strict equality is justified.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const lex = @import("../lexer.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Value = @import("../value.zig").Value;
const Library = @import("../exec.zig").Library;
const score = @import("score.zig");
const A = std.mem.Allocator;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

const V = 40; // variables used in computing scores
const S = 15; // new score variables
const N = 300; // observations
const G = 3; // BY groups (N / G observations each)

fn xval(r: usize, k: usize) i64 {
    return @as(i64, @intCast((r * 7 + k * 13 + (r * k) % 5) % 21)) - 10;
}
fn cval(j: usize, k: usize) i64 {
    return @as(i64, @intCast((j * 5 + k * 3 + (j * k) % 7) % 11)) - 5;
}
fn expected(r: usize, j: usize) f64 {
    var sum: i64 = 0;
    for (0..V) |k| sum += cval(j, k) * xval(r, k);
    return @floatFromInt(sum);
}

fn build(a: A, lib: *Library) !void {
    const raw = try a.create(Dataset);
    raw.* = Dataset.init(a, "big");
    _ = try raw.addColumn("g", .num);
    for (0..V) |k| _ = try raw.addColumn(try std.fmt.allocPrint(a, "x{d}", .{k + 1}), .num);
    for (0..N) |r| {
        const row = try a.alloc(Value, V + 1);
        row[0] = .{ .num = @floatFromInt(r / (N / G) + 1) };
        for (0..V) |k| row[k + 1] = .{ .num = @floatFromInt(xval(r, k)) };
        try raw.appendRow(row);
    }
    try lib.put("big", raw);
    // Plain coefficients (no BY variable) and the same coefficients repeated
    // in each BY group.
    for ([_]bool{ false, true }) |by| {
        const c = try a.create(Dataset);
        c.* = Dataset.init(a, if (by) "bcoef" else "coef");
        if (by) _ = try c.addColumn("g", .num);
        _ = try c.addColumn("_TYPE_", .char);
        _ = try c.addColumn("_NAME_", .char);
        for (0..V) |k| _ = try c.addColumn(try std.fmt.allocPrint(a, "x{d}", .{k + 1}), .num);
        const off: usize = if (by) 3 else 2;
        for (0..(if (by) G else 1)) |grp| for (0..S) |j| {
            const row = try a.alloc(Value, V + off);
            if (by) row[0] = .{ .num = @floatFromInt(grp + 1) };
            row[off - 2] = .{ .str = "SCORE" };
            row[off - 1] = .{ .str = try std.fmt.allocPrint(a, "S{d}", .{j + 1}) };
            for (0..V) |k| row[k + off] = .{ .num = @floatFromInt(cval(j, k)) };
            try c.appendRow(row);
        };
        try lib.put(c.name, c);
    }
}

fn runOk(a: A, lib: *Library, source: []const u8) !*Dataset {
    var d = diag.Diagnostics.init(a);
    var out: std.ArrayList(u8) = .empty;
    try score.run(.{ .arena = a, .lib = lib, .diags = &d }, &out, try lex.tokenize(a, source, &d));
    try expect(!d.hasErrors());
    try expectEqual(@as(usize, 0), out.items.len); // p.8911: no displayed output
    return lib.find("o").?;
}

fn checkScores(o: *Dataset) !void {
    try expectEqual(@as(usize, N), o.rows.items.len);
    for (0..S) |j| {
        var buf: [8]u8 = undefined;
        const ci = o.indexOf(try std.fmt.bufPrint(&buf, "S{d}", .{j + 1})).?;
        for (0..N) |r| try expectEqual(expected(r, j), o.rows.items[r][ci].num);
    }
}

test "STAT-SCORE-005 results stay equivalent across storage modes and VAR order (v=40, s=15, n=300)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var lib = Library.init(a);
    try build(a, &lib);
    // Without BY processing; default VAR list (all numeric SCORE= variables).
    var o = try runOk(a, &lib, "proc score data=big score=coef out=o; run;");
    try checkScores(o);
    try expectEqual(@as(usize, 1 + V + S), o.columns.items.len);
    // Explicit VAR range: same scores.
    o = try runOk(a, &lib, "proc score data=big score=coef out=o; var x1-x40; run;");
    try checkScores(o);
    // Reversed VAR order (the scoring matrix is built in another order).
    var src: std.ArrayList(u8) = .empty;
    try src.appendSlice(a, "proc score data=big score=coef out=o; var");
    var k: usize = V;
    while (k > 0) : (k -= 1) try src.appendSlice(a, try std.fmt.allocPrint(a, " x{d}", .{k}));
    try src.appendSlice(a, "; run;");
    o = try runOk(a, &lib, src.items);
    try checkScores(o);
    // With BY processing (b = s = 15 per group): identical scores, BY
    // variable kept, row order unchanged.
    o = try runOk(a, &lib, "proc score data=big score=bcoef out=o; by g; var x1-x40; run;");
    try checkScores(o);
    const gi = o.indexOf("g").?;
    try expectEqual(@as(f64, 1), o.rows.items[0][gi].num);
    try expectEqual(@as(f64, G), o.rows.items[N - 1][gi].num);
}

test "STAT-SCORE-005 execution-mode requests are visible user errors (SAS 9.4 verified)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var lib = Library.init(a);
    try build(a, &lib);
    const cases = [_][]const u8{
        "proc score data=big score=coef out=o threads; run;",
        "proc score data=big score=coef out=o nothreads; run;",
        "proc score data=big score=coef out=o cpucount=2; run;",
        "proc score data=big score=coef out=o cpucount=actual; run;",
        "proc score data=big score=coef out=o; performance threads; run;",
        "proc score data=big score=coef out=o; performance details; run;",
    };
    for (cases) |source| {
        diag.resetGap();
        defer diag.resetGap();
        var d = diag.Diagnostics.init(a);
        var out: std.ArrayList(u8) = .empty;
        const result = score.run(.{ .arena = a, .lib = &lib, .diags = &d }, &out, try lex.tokenize(a, source, &d));
        std.testing.expectError(error.ParseError, result) catch |err| {
            std.debug.print("unexpected result for: {s}\n", .{source});
            return err;
        };
        // A user error (rc 1), not a gap: SAS rejects these too.
        try expectEqual(@as(u8, 1), diag.exitCode(diag.gapHit(), d.hasErrors()));
        try expect(d.hasErrors());
        try expectEqual(@as(usize, 0), out.items.len);
        try expect(lib.find("o") == null);
    }
}
