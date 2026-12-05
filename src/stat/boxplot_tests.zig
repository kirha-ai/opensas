//! STAT-BOXPLOT-001 permanent checks. Data are invented; expected values come
//! from a SAS 9.4 run of the same data (OUTBOX= listing, log messages) or from
//! hand arithmetic noted beside them.
const std = @import("std");
const t = std.testing;
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const lex = @import("../lexer.zig");
const boxplot = @import("boxplot.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Value = @import("../value.zig").Value;
const Library = @import("../exec.zig").Library;
const M = std.math.nan(f64);

const Env = struct { lib: Library, diags: diag.Diagnostics, session: proc.native_graphics.Session };

/// g y z c — the invented data of the SAS verification run.
fn data(a: std.mem.Allocator) !*Dataset {
    const ds = try a.create(Dataset);
    ds.* = Dataset.init(a, "a");
    _ = try ds.addColumn("g", .num);
    _ = try ds.addColumn("y", .num);
    _ = try ds.addColumn("z", .num);
    _ = try ds.addColumn("c", .char);
    const rows = [_]struct { f64, f64, f64, []const u8 }{ .{ 1, 5, 1, "a" }, .{ 1, 3, 2, "a" }, .{ 2, 7, 3, "b" }, .{ M, 9, 4, "b" }, .{ 2, M, 5, "c" }, .{ 1, 4, 6, "c" }, .{ 3, M, 7, "d" }, .{ 3, M, 8, "d" } };
    for (rows) |r| try ds.appendRow(&[_]Value{ .{ .num = r[0] }, .{ .num = r[1] }, .{ .num = r[2] }, .{ .str = r[3] } });
    return ds;
}

fn env(a: std.mem.Allocator, enabled: ?bool) !*Env {
    const e = try a.create(Env);
    e.* = .{ .lib = Library.init(a), .diags = diag.Diagnostics.init(a), .session = undefined };
    e.session = .{ .arena = a, .io = t.io, .diags = &e.diags, .ods = .of(enabled) };
    const ds = try data(a);
    try e.lib.put(ds.name, ds);
    return e;
}

const Result = struct { code: u8, e: *Env };
fn runText(a: std.mem.Allocator, enabled: ?bool, text: []const u8) !Result {
    const e = try env(a, enabled);
    diag.resetGap();
    defer diag.resetGap();
    var out: std.ArrayList(u8) = .empty;
    const cx: proc.ProcCtx = .{ .arena = a, .lib = &e.lib, .diags = &e.diags, .graphics = &e.session };
    const failed = if (boxplot.run(cx, &out, try lex.tokenize(a, text, &e.diags))) |_| false else |_| true;
    try t.expectEqual(@as(usize, 0), out.items.len);
    const code = diag.exitCode(diag.gapHit(), e.diags.hasErrors());
    if (failed) try t.expect(code != 0);
    return .{ .code = code, .e = e };
}
fn logHas(e: *Env, needle: []const u8) !void {
    for (e.diags.list.items) |m| if (std.mem.indexOf(u8, m.message, needle) != null) return;
    std.debug.print("missing log text: {s}\n", .{needle});
    return error.TestExpectedLog;
}
fn close(expected: f64, actual: f64) !void {
    try t.expectApproxEqAbs(expected, actual, 1e-12 * @max(1, @abs(expected)));
}

test "STAT-BOXPLOT-001 PCTLDEF=5 kernel" {
    // n=5: np=1.25 -> x2; np=2.5 -> x3; np=3.75 -> x4. n=4: np=1 -> (x1+x2)/2.
    const five = [_]f64{ 1, 2, 3, 4, 5 };
    try close(2, boxplot.pctl5(&five, 0.25));
    try close(3, boxplot.pctl5(&five, 0.5));
    try close(4, boxplot.pctl5(&five, 0.75));
    const four = [_]f64{ 1, 2, 3, 10 };
    try close(1.5, boxplot.pctl5(&four, 0.25));
    try close(2.5, boxplot.pctl5(&four, 0.5));
    try close(6.5, boxplot.pctl5(&four, 0.75));
    const one = [_]f64{7};
    try close(7, boxplot.pctl5(&one, 0.25));
}

test "STAT-BOXPLOT-001 group statistics, missing values and level order match SAS OUTBOX=" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const ds = try data(a);
    // SAS: plot y*c / outbox= — a: N 2 MIN 3 Q1 3 MEAN 4 MEDIAN 4 Q3 5 MAX 5
    // STDDEV 1.41421; b: 2 7 7 8 8 9 9 1.41421 (the missing g does not
    // matter, the missing y is dropped); c: 1 4 4 4 4 4 4 .; d (all y
    // missing) has no box.
    const c = try boxplot.chart(a, ds, ds.rows.items, 1, 3);
    const boxes = c.boxes;
    try t.expectEqual(@as(usize, 3), boxes.len);
    try t.expectEqualStrings("a", boxes[0].label);
    try t.expectEqualStrings("b", boxes[1].label);
    try t.expectEqualStrings("c", boxes[2].label);
    const want = [_][8]f64{ .{ 2, 3, 3, 4, 4, 5, 5, std.math.sqrt2 }, .{ 2, 7, 7, 8, 8, 9, 9, std.math.sqrt2 }, .{ 1, 4, 4, 4, 4, 4, 4, M } };
    for (boxes, want) |b, w| {
        try t.expectEqual(@as(usize, @intFromFloat(w[0])), b.n);
        try close(w[1], b.min);
        try close(w[2], b.q1);
        try close(w[3], b.mean);
        try close(w[4], b.median);
        try close(w[5], b.q3);
        try close(w[6], b.max);
        if (std.math.isNan(w[7])) try t.expect(std.math.isNan(b.std)) else try close(w[7], b.std);
    }
    // Group g decreases (2 then 1) after skipping the missing g: unsorted.
    try t.expect((try boxplot.chart(a, ds, ds.rows.items, 1, 0)) == .unsorted);
    // Rows 7-8 (g=3, y missing) alone: no nonmissing data.
    try t.expect((try boxplot.chart(a, ds, ds.rows.items[6..8], 1, 0)) == .empty);
}

test "STAT-BOXPLOT-001 graph identity, BY boundaries and skeletal statistics" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const r = try runText(a, true, "proc boxplot data=a; plot (y z)*c; by g notsorted; run;");
    // BY g notsorted: groups 1,1 | 2 | . | 2 | 1 | 3,3 -> 6 BY groups.
    try t.expectEqual(@as(u8, 0), r.code);
    // y in BY group 6 (g=3) has only missing values (SAS warning); z boxes everywhere.
    try logHas(r.e, "A chart has not been completed for y due to insufficient nonmissing data.");
    try logHas(r.e, "Processing started for the BY group g=1.");
    try logHas(r.e, "Processing beginning for PLOT statement number 1.");
    var kinds: usize = 0;
    for (r.e.session.prepared.items) |p| {
        try t.expectEqualStrings("boxplot", p.kind);
        kinds += 1;
    }
    // y: 4 BY groups with values (group 3 g=. has y=9; groups 4 and 6 none); z: 6.
    try t.expectEqual(@as(usize, 4 + 6), kinds);
    const first = r.e.session.prepared.items[0].bytes;
    // BY group g=1 rows (1,5,a) (1,3,a): one box a: min 3 q1 3 median 4 mean 4 q3 5 max 5.
    try t.expect(std.mem.indexOf(u8, first, "data-n=\"2\" data-min=\"3\" data-q1=\"3\" data-median=\"4\" data-mean=\"4\" data-q3=\"5\" data-max=\"5\"><title>a</title>") != null);
    try t.expect(std.mem.indexOf(u8, first, "data-boxstyle=\"skeletal\"") != null);
}

test "STAT-BOXPLOT-001 documented and verified diagnostics" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var r = try runText(a, true, "proc boxplot data=a; run;");
    try t.expectEqual(@as(u8, 1), r.code);
    try logHas(r.e, "At least one chart statement must be given.");
    r = try runText(a, true, "proc boxplot data=a; plot nope*g; run;");
    try t.expectEqual(@as(u8, 1), r.code);
    try logHas(r.e, "The variable NOPE is not in the DATA= data set.");
    r = try runText(a, true, "proc boxplot data=a; plot c*g; run;");
    try t.expectEqual(@as(u8, 1), r.code);
    try logHas(r.e, "The variable c in the DATA= data set should be a numeric variable.");
    r = try runText(a, true, "proc boxplot data=a; plot y*g; id nope; run;");
    try t.expectEqual(@as(u8, 1), r.code);
    try logHas(r.e, "Variable NOPE not found.");
    // Unsorted group values: ERROR + NOTE, the next PLOT statement still runs.
    r = try runText(a, true, "proc boxplot data=a; plot y*g; plot z*c; run;");
    try t.expectEqual(@as(u8, 1), r.code);
    try logHas(r.e, "The values of the group variable g are not sorted in increasing order in the data set A.");
    try logHas(r.e, "Recommended practice is to sort the data by the group variable");
    try logHas(r.e, "Processing beginning for PLOT statement number 2.");
    try t.expectEqual(@as(usize, 1), r.e.session.prepared.items.len);
    // Of repeated BY statements the last is used (BY g: unsorted at g=2 -> .).
    r = try runText(a, true, "proc boxplot data=a; plot y*c; by z; by g; run;");
    try t.expectEqual(@as(u8, 1), r.code);
    try logHas(r.e, "not sorted in ascending sequence");
    // A second input data set reference is ignored with a WARNING.
    r = try runText(a, true, "proc boxplot data=a box=a; plot z*c; run;");
    try t.expectEqual(@as(u8, 0), r.code);
    try logHas(r.e, "Ignoring second data set reference.");
}

test "STAT-BOXPLOT-001 unimplemented features are loud gaps" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const cases = [_][]const u8{
        "proc boxplot data=a; plot z*c; run;", // ODS Graphics off: traditional graphics
        "proc boxplot box=a; plot z*c; run;",
        "proc boxplot data=a; plot z*c / boxstyle=schematic; run;",
        "proc boxplot data=a; plot z*c (g); run;",
        "proc boxplot data=a; plot z*c = g; run;",
        "proc boxplot data=a; plot z*c; inset mean; run;",
    };
    for (cases, 0..) |text, k| {
        const r = try runText(a, if (k == 0) false else true, text);
        try t.expectEqual(@as(u8, 2), r.code);
        try t.expectEqual(@as(usize, 0), r.e.session.prepared.items.len);
    }
}

/// SASHELP.CARS MPG_City by Origin (public SAS sample data, exported from
/// SAS 9.4 M9; the full rows are in tests/corpus/stat_boxplot001_cars.sas)
/// as {value, count} pairs. Box statistics are order-invariant.
const asia = [_][2]f64{ .{ 13, 3 }, .{ 14, 3 }, .{ 15, 5 }, .{ 16, 5 }, .{ 17, 12 }, .{ 18, 26 }, .{ 19, 10 }, .{ 20, 15 }, .{ 21, 18 }, .{ 22, 6 }, .{ 23, 5 }, .{ 24, 11 }, .{ 25, 8 }, .{ 26, 10 }, .{ 28, 2 }, .{ 29, 4 }, .{ 31, 1 }, .{ 32, 7 }, .{ 33, 1 }, .{ 35, 2 }, .{ 36, 1 }, .{ 46, 1 }, .{ 59, 1 }, .{ 60, 1 } };
const europe = [_][2]f64{ .{ 12, 3 }, .{ 13, 3 }, .{ 14, 4 }, .{ 15, 4 }, .{ 16, 13 }, .{ 17, 9 }, .{ 18, 24 }, .{ 19, 15 }, .{ 20, 24 }, .{ 21, 9 }, .{ 22, 6 }, .{ 23, 1 }, .{ 24, 5 }, .{ 25, 1 }, .{ 28, 1 }, .{ 38, 1 } };
const usa = [_][2]f64{ .{ 10, 2 }, .{ 12, 1 }, .{ 13, 6 }, .{ 14, 6 }, .{ 15, 8 }, .{ 16, 13 }, .{ 17, 20 }, .{ 18, 19 }, .{ 19, 12 }, .{ 20, 18 }, .{ 21, 11 }, .{ 22, 6 }, .{ 23, 1 }, .{ 24, 6 }, .{ 26, 12 }, .{ 27, 1 }, .{ 28, 2 }, .{ 29, 3 } };

test "STAT-BOXPLOT-001 oracle case: SASHELP.CARS MPG_City*Origin boxes equal the SAS MEANS reference" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const ds = try a.create(Dataset);
    ds.* = Dataset.init(a, "cars");
    _ = try ds.addColumn("Origin", .char);
    _ = try ds.addColumn("MPG_City", .num);
    for ([_][]const u8{ "Asia", "Europe", "USA" }, [_][]const [2]f64{ &asia, &europe, &usa }) |origin, pairs|
        for (pairs) |p| for (0..@intFromFloat(p[1])) |_| try ds.appendRow(&[_]Value{ .{ .str = origin }, .{ .num = p[0] } });
    const boxes = (try boxplot.chart(a, ds, ds.rows.items, 1, 0)).boxes;
    // Reference listing (PROC MEANS, QNTLDEF=5): N Mean Min Q1 Median Q3 Max.
    const want = [_][7]f64{ .{ 158, 22.0126582, 13, 18, 20.5, 24, 60 }, .{ 123, 18.7317073, 12, 17, 19, 20, 38 }, .{ 147, 19.0748299, 10, 17, 18, 21, 29 } };
    const sd = [_]f64{ 6.7333066, 3.2895093, 3.9829920 };
    try t.expectEqual(@as(usize, 3), boxes.len);
    for (boxes, want, sd) |b, w, s| {
        try t.expectEqual(@as(usize, @intFromFloat(w[0])), b.n);
        try t.expectApproxEqAbs(w[1], b.mean, 5e-8);
        try close(w[2], b.min);
        try close(w[3], b.q1);
        try close(w[4], b.median);
        try close(w[5], b.q3);
        try close(w[6], b.max);
        try t.expectApproxEqAbs(s, b.std, 5e-8);
    }
    try t.expectEqualStrings("Europe", boxes[1].label);
}

/// The SAS OUTHISTORY= / OUTBOX= data of `plot y*g` on g y = 1 5, 1 3, 1 4,
/// 2 7, 2 9, 3 1 (SAS 9.4 listing): HISTORY= and BOX= input reproduce it.
fn summaries(a: std.mem.Allocator, e: *Env) !void {
    const h = try a.create(Dataset);
    h.* = Dataset.init(a, "h");
    for ([_][]const u8{ "g", "yL", "y1", "yX", "yM", "y3", "yH", "yS", "yN" }) |n| _ = try h.addColumn(n, .num);
    for ([_][9]f64{ .{ 1, 3, 3, 4, 4, 5, 5, 1, 3 }, .{ 2, 7, 7, 8, 8, 9, 9, std.math.sqrt2, 2 }, .{ 3, 1, 1, 1, 1, 1, 1, M, 1 } }) |r| {
        var cells: [9]Value = undefined;
        for (r, &cells) |v, *c| c.* = .{ .num = v };
        try h.appendRow(&cells);
    }
    try e.lib.put(h.name, h);
    const b = try a.create(Dataset);
    b.* = Dataset.init(a, "b");
    _ = try b.addColumn("g", .num);
    _ = try b.addColumn("_VAR_", .char);
    _ = try b.addColumn("_TYPE_", .char);
    _ = try b.addColumn("_VALUE_", .num);
    const types = [_][]const u8{ "N", "MIN", "Q1", "MEAN", "MEDIAN", "Q3", "MAX", "STDDEV" };
    const vals = [_][8]f64{ .{ 3, 3, 3, 4, 4, 5, 5, 1 }, .{ 2, 7, 7, 8, 8, 9, 9, std.math.sqrt2 }, .{ 1, 1, 1, 1, 1, 1, 1, M } };
    for (vals, 1..) |row, g| for (types, row) |ty, v| try b.appendRow(&[_]Value{ .{ .num = @floatFromInt(g) }, .{ .str = "y" }, .{ .str = ty }, .{ .num = v } });
    try e.lib.put(b.name, b);
}
fn runSummary(a: std.mem.Allocator, text: []const u8, edit: ?*const fn (std.mem.Allocator, *Env) anyerror!void) !Result {
    const e = try env(a, true);
    try summaries(a, e);
    if (edit) |f| try f(a, e);
    diag.resetGap();
    defer diag.resetGap();
    var out: std.ArrayList(u8) = .empty;
    const cx: proc.ProcCtx = .{ .arena = a, .lib = &e.lib, .diags = &e.diags, .graphics = &e.session };
    const failed = if (boxplot.run(cx, &out, try lex.tokenize(a, text, &e.diags))) |_| false else |_| true;
    const code = diag.exitCode(diag.gapHit(), e.diags.hasErrors());
    if (failed) try t.expect(code != 0);
    return .{ .code = code, .e = e };
}
fn firstBoxes(r: Result) []const u8 {
    return r.e.session.prepared.items[0].bytes;
}
const g1 = "data-n=\"3\" data-min=\"3\" data-q1=\"3\" data-median=\"4\" data-mean=\"4\" data-q3=\"5\" data-max=\"5\"><title>1</title>";
const g3 = "data-n=\"1\" data-min=\"1\" data-q1=\"1\" data-median=\"1\" data-mean=\"1\" data-q3=\"1\" data-max=\"1\"><title>3</title>";

test "STAT-BOXPLOT-001 HISTORY= and BOX= input data sets" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var r = try runSummary(a, "proc boxplot history=h; plot y*g; run;", null);
    try t.expectEqual(@as(u8, 0), r.code);
    try t.expectEqual(@as(usize, 1), r.e.session.prepared.items.len);
    try t.expect(std.mem.indexOf(u8, firstBoxes(r), g1) != null);
    try t.expect(std.mem.indexOf(u8, firstBoxes(r), g3) != null);
    r = try runSummary(a, "proc boxplot box=b; plot y*g; run;", null);
    try t.expectEqual(@as(u8, 0), r.code);
    try t.expect(std.mem.indexOf(u8, firstBoxes(r), g1) != null);
    try t.expect(std.mem.indexOf(u8, firstBoxes(r), g3) != null);
    // Verified messages.
    r = try runSummary(a, "proc boxplot history=h; plot nope*g; run;", null);
    try t.expectEqual(@as(u8, 1), r.code);
    try logHas(r.e, "No average variable NOPEX was found in the HISTORY= data set corresponding to the analysis variable prefix NOPE.");
    r = try runSummary(a, "proc boxplot box=b; plot nope*g; run;", null);
    try t.expectEqual(@as(u8, 0), r.code);
    try t.expectEqual(@as(usize, 0), r.e.session.prepared.items.len);
    try logHas(r.e, "No match between the values of _VAR_ in B and one or more analysis variable names.");
    r = try runSummary(a, "proc boxplot history=h; plot y*g; run;", struct {
        fn f(a2: std.mem.Allocator, e: *Env) anyerror!void {
            const h = e.lib.find("h").?;
            const row = try a2.dupe(Value, h.rows.items[1]);
            row[0] = .{ .num = 1 }; // groups 1 1 3: not unique
            h.rows.items[1] = row;
        }
    }.f);
    try t.expectEqual(@as(u8, 1), r.code);
    try logHas(r.e, "The values of the group variable g are not unique, or they are not sorted in increasing order.");
    r = try runSummary(a, "proc boxplot box=b; plot y*g; run;", struct {
        fn f(_: std.mem.Allocator, e: *Env) anyerror!void {
            const b = e.lib.find("b").?;
            _ = b.rows.orderedRemove(4); // g=1 MEDIAN
        }
    }.f);
    try t.expectEqual(@as(u8, 0), r.code);
    try logHas(r.e, "Missing value(s) encountered for group summary statistic; observation(s) not processed.");
    try t.expect(std.mem.indexOf(u8, firstBoxes(r), "<title>1</title>") == null);
    try t.expect(std.mem.indexOf(u8, firstBoxes(r), g3) != null);
    // A missing summary value in HISTORY= is unverified: loud gap.
    r = try runSummary(a, "proc boxplot history=h; plot y*g; run;", struct {
        fn f(a2: std.mem.Allocator, e: *Env) anyerror!void {
            const h = e.lib.find("h").?;
            const row = try a2.dupe(Value, h.rows.items[1]);
            row[4] = .{ .num = M };
            h.rows.items[1] = row;
        }
    }.f);
    try t.expectEqual(@as(u8, 2), r.code);
    try t.expectEqualStrings("yS", try boxplot.summaryName(a, "y", 'S'));
    try t.expectEqualStrings("abcdefghijklmnop" ++ "rstuvwxyz012345" ++ "M", try boxplot.summaryName(a, "abcdefghijklmnopqrstuvwxyz012345", 'M'));
}

/// STAT-DATASET-002: the BOX= layout (_VAR_, _TYPE_, _VALUE_) of the SAS 9.4
/// verification run (invented data: g=1 y 3,4,5; g=2 y 7,9) under a TYPE=.
fn boxData(a: std.mem.Allocator, name: []const u8, ty: ?[]const u8) !*Dataset {
    const ds = try a.create(Dataset);
    ds.* = Dataset.init(a, name);
    ds.ds_type = ty;
    _ = try ds.addColumn("g", .num);
    _ = try ds.addColumn("_VAR_", .char);
    _ = try ds.addColumn("_TYPE_", .char);
    _ = try ds.addColumn("_VALUE_", .num);
    const feats = [_][]const u8{ "N", "MIN", "Q1", "MEAN", "MEDIAN", "Q3", "MAX" };
    const vals = [_][7]f64{ .{ 3, 3, 3, 4, 4, 5, 5 }, .{ 2, 7, 7, 8, 8, 9, 9 } };
    for (vals, 0..) |v, gi| for (feats, 0..) |f, k|
        try ds.appendRow(&[_]Value{ .{ .num = @floatFromInt(gi + 1) }, .{ .str = "y" }, .{ .str = f }, .{ .num = v[k] } });
    return ds;
}

/// The HISTORY= layout of the same run (yL y1 yX yM y3 yH yS yN).
fn historyData(a: std.mem.Allocator, name: []const u8, ty: ?[]const u8) !*Dataset {
    const ds = try a.create(Dataset);
    ds.* = Dataset.init(a, name);
    ds.ds_type = ty;
    for ([_][]const u8{ "g", "yL", "y1", "yX", "yM", "y3", "yH", "yS", "yN" }) |c| _ = try ds.addColumn(c, .num);
    try ds.appendRow(&[_]Value{ .{ .num = 1 }, .{ .num = 3 }, .{ .num = 3 }, .{ .num = 4 }, .{ .num = 4 }, .{ .num = 5 }, .{ .num = 5 }, .{ .num = 1 }, .{ .num = 3 } });
    try ds.appendRow(&[_]Value{ .{ .num = 2 }, .{ .num = 7 }, .{ .num = 7 }, .{ .num = 8 }, .{ .num = 8 }, .{ .num = 9 }, .{ .num = 9 }, .{ .num = 1.4142135623730951 }, .{ .num = 2 } });
    return ds;
}

test "STAT-DATASET-002 TYPE=BOXPLOT input contract (SAS 9.4 verified)" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const Case = struct { text: []const u8, code: u8, warn: ?[]const u8, graphs: usize };
    const cases = [_]Case{
        // BOX= of TYPE=BOXPLOT: read silently (the untyped layout).
        .{ .text = "proc boxplot box=bb; plot y*g; run;", .code = 0, .warn = null, .graphs = 1 },
        // BOX= of another type: WARNING, then read.
        .{ .text = "proc boxplot box=bc; plot y*g; run;", .code = 0, .warn = "The TYPE designation of the BOX= data set is not BOXPLOT.", .graphs = 1 },
        // HISTORY= of a type other than CHARTSUM: WARNING, then read.
        .{ .text = "proc boxplot history=hb; plot y*g; run;", .code = 0, .warn = "The TYPE designation of the HISTORY= data set is not CHARTSUM.", .graphs = 1 },
        .{ .text = "proc boxplot history=hc; plot y*g; run;", .code = 0, .warn = "The TYPE designation of the HISTORY= data set is not CHARTSUM.", .graphs = 1 },
        // DATA= of TYPE=BOXPLOT or CORR: raw observations, no message.
        .{ .text = "proc boxplot data=bb; plot _value_*g; run;", .code = 0, .warn = null, .graphs = 1 },
        .{ .text = "proc boxplot data=bc; plot _value_*g; run;", .code = 0, .warn = null, .graphs = 1 },
        // Unverified types stay loud (CHARTSUM belongs to STAT-DATASET-003).
        .{ .text = "proc boxplot history=hs; plot y*g; run;", .code = 2, .warn = null, .graphs = 0 },
        .{ .text = "proc boxplot box=bf; plot y*g; run;", .code = 2, .warn = null, .graphs = 0 },
    };
    for (cases) |c| {
        const e = try env(a, true);
        try e.lib.put("bb", try boxData(a, "bb", "BOXPLOT"));
        try e.lib.put("bc", try boxData(a, "bc", "CORR"));
        try e.lib.put("bf", try boxData(a, "bf", "FACTOR"));
        try e.lib.put("hb", try historyData(a, "hb", "BOXPLOT"));
        try e.lib.put("hc", try historyData(a, "hc", "CORR"));
        try e.lib.put("hs", try historyData(a, "hs", "CHARTSUM"));
        diag.resetGap();
        defer diag.resetGap();
        var out: std.ArrayList(u8) = .empty;
        const cx: proc.ProcCtx = .{ .arena = a, .lib = &e.lib, .diags = &e.diags, .graphics = &e.session };
        boxplot.run(cx, &out, try lex.tokenize(a, c.text, &e.diags)) catch {};
        try t.expectEqual(@as(usize, 0), out.items.len);
        // A WARNING is not an error: the D-009 code stays 0 (SAS rc 1 comes from
        // the warning itself, checked by text); gaps give 2.
        try t.expectEqual(c.code, diag.exitCode(diag.gapHit(), e.diags.hasErrors()));
        if (c.warn) |w| try logHas(e, w) else for (e.diags.list.items) |m|
            try t.expect(std.mem.indexOf(u8, m.message, "TYPE designation") == null);
        try t.expectEqual(c.graphs, e.session.prepared.items.len);
        if (c.graphs == 1 and std.mem.indexOf(u8, c.text, "data=") != null) {
            // DATA=: the seven feature rows of group 1 are raw values 3 3 3 4 4 5 5.
            const bytes = e.session.prepared.items[0].bytes;
            try t.expect(std.mem.indexOf(u8, bytes, "data-n=\"7\" data-min=\"3\" data-q1=\"3\" data-median=\"4\"") != null);
        } else if (c.graphs == 1) {
            // Group 1 of the BOX= and HISTORY= layouts: n 3, min 3, q1 3, median 4, mean 4, q3 5, max 5.
            const bytes = e.session.prepared.items[0].bytes;
            try t.expect(std.mem.indexOf(u8, bytes, "data-n=\"3\" data-min=\"3\" data-q1=\"3\" data-median=\"4\" data-mean=\"4\" data-q3=\"5\" data-max=\"5\"") != null);
        }
    }
}

test "BUG-boxplottypeinput DATA= with a TYPE= override reads the raw observations, as SAS does" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const e = try env(a, true);
    const ds = try a.create(Dataset);
    ds.* = Dataset.init(a, "raw");
    _ = try ds.addColumn("g", .num);
    _ = try ds.addColumn("y", .num);
    for ([_][2]f64{ .{ 1, 2 }, .{ 1, 5 }, .{ 1, 3 }, .{ 2, 4 }, .{ 2, 7 }, .{ 2, 6 } }) |r|
        try ds.appendRow(&[_]Value{ .{ .num = r[0] }, .{ .num = r[1] } });
    try e.lib.put(ds.name, ds);
    diag.resetGap();
    defer diag.resetGap();
    var out: std.ArrayList(u8) = .empty;
    const cx: proc.ProcCtx = .{ .arena = a, .lib = &e.lib, .diags = &e.diags, .graphics = &e.session };
    try boxplot.run(cx, &out, try lex.tokenize(a, "proc boxplot data=raw(type=corr); plot y*g; run;", &e.diags));
    // SAS 9.4 run of the same invented data: no message, syserr 0, and OUTBOX=
    // has the raw statistics: g=1 N 3 MIN 2 Q1 2 MEAN 3.33333 MEDIAN 3 Q3 5
    // MAX 5; g=2 3 4 4 5.66667 6 7 7.
    try t.expectEqual(@as(u8, 0), diag.exitCode(diag.gapHit(), e.diags.hasErrors()));
    for (e.diags.list.items) |m| try t.expect(m.severity != .warning and m.severity != .err);
    try t.expectEqual(@as(usize, 1), e.session.prepared.items.len);
    const bytes = e.session.prepared.items[0].bytes;
    try t.expect(std.mem.indexOf(u8, bytes, "data-n=\"3\" data-min=\"2\" data-q1=\"2\" data-median=\"3\" data-mean=\"3.3333333333333335\" data-q3=\"5\" data-max=\"5\"") != null);
    try t.expect(std.mem.indexOf(u8, bytes, "data-n=\"3\" data-min=\"4\" data-q1=\"4\" data-median=\"6\" data-mean=\"5.666666666666667\" data-q3=\"7\" data-max=\"7\"") != null);
}
