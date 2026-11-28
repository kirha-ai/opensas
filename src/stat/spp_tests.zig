//! STAT-SPP-001 permanent checks: PROC SPP declarations, user errors and
//! loud boundaries (S154 ch.114, physical pp.9391-9398, 9404-9410). Data are
//! invented; every error text and listing value below was produced by SAS
//! 9.4 on the same program (batched runs, 2026-11-28), and the quadrat
//! statistics are also hand-derived in the comments.
const std = @import("std");
const t = std.testing;
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const lex = @import("../lexer.zig");
const spp = @import("spp.zig");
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

/// The invented probe data (x, y, ev, cov) of the SAS 9.4 runs.
fn probe(a: std.mem.Allocator) !*Dataset {
    return table(a, "p1", &.{ "x", "y", "ev", "zzz" }, &.{
        .{ 1, 1, 1, M },  .{ 2, 3, 1, M },  .{ 6, 7, 1, M },  .{ 6, 7, 1, M },
        .{ 5, 5, 1, M },  .{ 10, 10, 1, M }, .{ 0, 0, 1, M }, .{ 11, 2, 1, M },
        .{ M, 3, 1, M },  .{ 3, M, 1, M },  .{ 4, 4, M, M },  .{ 4, 6, 2, M },
        .{ 7, 2, 0, 5 },  .{ 8, 8, 0, M },  .{ 1, 9, 0, 3 },  .{ 1, 9, 0, 4 },
        .{ M, 2, 0, 6 },  .{ 3, 3, 1, 7 },
    });
}

const Run = struct { code: u8, out: []const u8, diags: *diag.Diagnostics };
fn run(a: std.mem.Allocator, ds: *Dataset, text: []const u8) !Run {
    var lib = Library.init(a);
    try lib.put(ds.name, ds);
    const d = try a.create(diag.Diagnostics);
    d.* = diag.Diagnostics.init(a);
    diag.resetGap();
    defer diag.resetGap();
    var out: std.ArrayList(u8) = .empty;
    const cx: proc.ProcCtx = .{ .arena = a, .lib = &lib, .diags = d };
    const failed = if (spp.run(cx, &out, try lex.tokenize(a, text, d))) |_| false else |_| true;
    const code = diag.exitCode(diag.gapHit(), d.hasErrors());
    if (failed) try t.expect(code != 0);
    return .{ .code = code, .out = out.items, .diags = d };
}
fn has(d: *diag.Diagnostics, needle: []const u8) bool {
    for (d.list.items) |m| if (std.mem.indexOf(u8, m.message, needle) != null) return true;
    return false;
}
fn expectError(text: []const u8, message: []const u8) !void {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const r = try run(a, try probe(a), text);
    try t.expectEqual(@as(u8, 1), r.code);
    try t.expect(has(r.diags, message));
}
fn expectGap(text: []const u8, message: []const u8) !void {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const r = try run(a, try probe(a), text);
    try t.expectEqual(@as(u8, 2), r.code);
    try t.expect(has(r.diags, message));
    try t.expectEqual(@as(usize, 0), r.out.len);
}

test "STAT-SPP-001 SAS 9.4 user errors" {
    try expectError("proc spp data=p1; run;", "A PROCESS statement is required.");
    try expectError("proc spp data=p1; process p = (x, y / area=(0,0,10,10) event=ev); process q = (x, y / area=(0,0,10,10) event=ev); run;", "Only one PROCESS statement allowed.");
    try expectError("proc spp; process p = (x, y / area=(0,0,10,10) event=ev); run;", "No data set open to look up variables.");
    try expectError("proc spp data=p1; process p = (x, y / area=(0,0,10,10) event=ev); trend c = field(y,y,zzz); run;", "All TREND statements must use the same coordinates as the PROCESS statement.");
    try expectError("proc spp data=p1; process p = (x, zz / area=(0,0,10,10)); run;", "Variable ZZ not found.");
    try expectError("proc spp data=p1 edgecorr=maybe; process p = (x, y / area=(0,0,10,10) event=ev); run;", "Syntax error, expecting one of the following: OFF, ON.");
    try expectError("proc spp data=p1 nodup=maybe; process p = (x, y / area=(0,0,10,10) event=ev); run;", "Syntax error, expecting one of the following: FALSE, TRUE.");
    try expectError("proc spp data=p1; process p = (x, y / area=(10,0,0,10) event=ev); run;", "The study area coordinate parameters are incorrectly specified. The window upper boundary in every direction must be larger than the corresponding lower boundary.");
    try expectError("proc spp data=p1 seed=1.5; process p = (x, y / area=(0,0,10,10) event=ev); run;", "Expecting an integer constant.");
    try expectError("proc spp data=p1; process p = (x, y / area=(0,0,10) event=ev); run;", "Expecting a ','.");
    try expectError("proc spp data=p1; process p = (x, y / area=(0,0,10,10) event=ev) / quadrat(0,2); run;", "The parameter value 0 is not within the required range of 1 and 32767.");
}

test "STAT-SPP-001 loud gaps for valid but unimplemented SPP features" {
    try expectGap("proc spp data=p1; process p = (x, y / event=ev); run;", "Ripley-Rasson");
    try expectGap("proc spp data=p1; process p = (x, y / area=(0,0,10,10) event=ev); trend c = field(x,y,zzz); model p = c; run;", "STAT-SPP-003");
    try expectGap("proc spp data=p1; process p = (x, y / area=(0,0,10,10) event=ev); covtest p = c; run;", "STAT-SPP-009");
    try expectGap("proc spp data=p1; process p = (x, y / area=(0,0,10,10) event=ev) / quadrat(2,2/details); run;", "DETAILS");
    try expectGap("proc spp data=p1; process p = (x, y / area=(0,0,10,10) event=ev) / k; run;", "STAT-SPP-005");
    try expectGap("proc spp data=p1; process p = (x, y / area=(0,0,10,10) event=ev) / kernel; run;", "STAT-SPP-006");
    try expectGap("proc spp data=p1; process p = (x, y / area=(0,0,10,10) event=ev mark=zzz); run;", "MARK=");
    try expectGap("proc spp data=p1 plots=observations; process p = (x, y / area=(0,0,10,10) event=ev); run;", "STAT-SPP-014");
    try expectGap("proc spp data=p1 nodup=false; process p = (x, y / area=(0,0,10,10) event=ev); trend c = field(x,y,zzz); run;", "NODUP=FALSE");
}

test "STAT-SPP-001 default listing and missing/duplicate/window rules (SAS 9.4 P01 counts)" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // SAS 9.4 (same data, field variable named cov there): Read 18, Used 13,
    // Duplicate Event 1, Event Read/Used 8, Covariate Read 4 / Used 3; 8 in
    // window. QUADRAT(2,2): counts 5,0,1,2 (x=5 joins the lower quadrat),
    // expected 2, chi-square (9+4+1+0)/2 = 7.00 on 3 DF, index 7/3.
    const r = try run(a, try probe(a), "proc spp data=p1 plots=none; process p = (x, y / area=(0,0,10,10) event=ev) / quadrat(2,2); trend c = field(x,y,zzz); run;");
    try t.expectEqual(@as(u8, 0), r.code);
    for ([_][]const u8{
        "Observations Read                     18\n",
        "Observations Used                     13\n",
        "Duplicate Event Observations           1\n",
        "Event Observations Read                8\n",
        "zzz Observations Read                  4\n",
        "zzz Observations Used                  3\n",
        "Observations in Window    8 ",
        "Average Intensity         0.08 ",
        "        2        3        2.3333          7.00    0.0719\n",
    }) |needle| if (std.mem.indexOf(u8, r.out, needle) == null) {
        std.debug.print("missing {s}\n{s}\n", .{ needle, r.out });
        return error.TestUnexpectedResult;
    };
    try t.expect(has(r.diags, "An observation with one or more missing coordinate values was found in the DATA= data set. Skipping such observations."));
    try t.expect(has(r.diags, "1 event observation(s) with duplicate coordinates excluded from analysis."));
    try t.expect(has(r.diags, "1 event observation in the data is outside the specified study area and is excluded from analysis."));
}
