//! STAT-DATASET-008: TYPE=UCOV data sets (S154 Appendix A, PDF p. 10893).
//!
//! A TYPE=UCOV set is a TYPE=COV set whose covariances are uncorrected for
//! the mean (UCOV = X'X/n, Definitional Formulas p. 10894); `_TYPE_='UCOV'`.
//! Every procedure that reads TYPE=COV reads it, except CANDISC, DISCRIM and
//! STEPDISC. SAS 9.4 runs settled what those three do: they do not stop, they
//! log the warnings below and analyse the rows as an ordinary data set.
//! REG's moment reader lives in reg_typed.zig (kind .ucov).
const std = @import("std");
const diag = @import("../diag.zig");
const Dataset = @import("../dataset.zig").Dataset;

/// The SAS 9.4 warnings for a TYPE=UCOV DATA= set given to CANDISC, DISCRIM
/// or STEPDISC; the caller then reads the rows as raw observations.
pub fn treatAsOrdinary(d: *diag.Diagnostics, line: usize, ds: *const Dataset) error{OutOfMemory}!void {
    try d.warnStatus(line, "The input TYPE=UCOV DATA= data set is treated as an ordinary SAS data set.", .{});
    for ([_][]const u8{ "_TYPE_", "_NAME_" }) |name| if (ds.indexOf(name) != null)
        try d.warnStatus(line, "Variable {s} is included in the ordinary SAS DATA= data set.", .{name});
}

test "STAT-DATASET-008 TYPE=UCOV given to CANDISC/DISCRIM/STEPDISC is read as ordinary data with SAS warnings" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var d = diag.Diagnostics.init(a);
    var ds = Dataset.init(a, "u");
    _ = try ds.addColumn("_TYPE_", .char);
    _ = try ds.addColumn("x", .num);
    try treatAsOrdinary(&d, 1, &ds);
    try std.testing.expectEqual(@as(usize, 2), d.list.items.len);
    try std.testing.expect(std.mem.indexOf(u8, d.list.items[0].message, "TYPE=UCOV DATA= data set is treated as an ordinary") != null);
    try std.testing.expect(std.mem.indexOf(u8, d.list.items[1].message, "Variable _TYPE_ is included") != null);
    try std.testing.expect(d.warning_status);
}

test "STAT-DATASET-008 DISCRIM and CANDISC parse a TYPE=UCOV member as ordinary rows" {
    const discrim = @import("discrim.zig");
    const candisc = @import("candisc.zig");
    const lex = @import("../lexer.zig");
    const proc = @import("../proc.zig");
    const Library = @import("../exec.zig").Library;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var d = diag.Diagnostics.init(a);
    var lib = Library.init(a);
    const ds = try a.create(Dataset);
    ds.* = Dataset.init(a, "u");
    _ = try ds.addColumn("_TYPE_", .char);
    _ = try ds.addColumn("g", .char);
    _ = try ds.addColumn("x", .num);
    const rows = [_]struct { []const u8, f64 }{ .{ "A", 1 }, .{ "A", 2 }, .{ "A", 3 }, .{ "B", 5 }, .{ "B", 6 }, .{ "B", 7 }, .{ "B", 10 } };
    for (rows) |r| try ds.appendRow(&.{ .{ .str = "UCOV" }, .{ .str = r[0] }, .{ .num = r[1] } });
    ds.ds_type = "UCOV";
    try lib.put("u", ds);
    const cx: proc.ProcCtx = .{ .arena = a, .lib = &lib, .diags = &d };
    const s = try discrim.parse(cx, try lex.tokenize(a, "proc discrim data=u; class g; var x; run;", &d));
    // Pooled within SS 16 on 5 DF (hand: means 2 and 7), exactly as raw data.
    const r = try discrim.analyze(a, s, s.ds.rows.items);
    try std.testing.expectApproxEqAbs(@as(f64, @log(3.2)), r.log_det, 1e-12);
    try std.testing.expect(std.mem.indexOf(u8, d.list.items[0].message, "TYPE=UCOV DATA= data set is treated as an ordinary") != null);
    try std.testing.expect(std.mem.indexOf(u8, d.list.items[1].message, "Variable _TYPE_ is included") != null);
    _ = try candisc.parse(cx, try lex.tokenize(a, "proc candisc data=u; class g; var x; run;", &d));
    try std.testing.expectEqual(@as(usize, 4), d.list.items.len);
    // The member keeps its TYPE= (the warning path never rewrites it).
    try std.testing.expectEqualStrings("UCOV", lib.find("u").?.ds_type.?);
}

test "STAT-DATASET-008 REG expands TYPE=UCOV to n*UCOV - n*mean*mean' and exact zero means without MEAN" {
    const typed = @import("reg_typed.zig");
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var d = diag.Diagnostics.init(a);
    var ds = Dataset.init(a, "u");
    _ = try ds.addColumn("_TYPE_", .char);
    _ = try ds.addColumn("_NAME_", .char);
    _ = try ds.addColumn("x", .num);
    _ = try ds.addColumn("y", .num);
    // Raw x = 1..4, y = 2,3,5,6 (hand): X'X/n = [30/4 47/4; 47/4 74/4], means 2.5, 4.
    try ds.appendRow(&.{ .{ .str = "MEAN" }, .{ .str = "" }, .{ .num = 2.5 }, .{ .num = 4 } });
    try ds.appendRow(&.{ .{ .str = "N" }, .{ .str = "" }, .{ .num = 4 }, .{ .num = 4 } });
    try ds.appendRow(&.{ .{ .str = "UCOV" }, .{ .str = "x" }, .{ .num = 7.5 }, .{ .num = 11.75 } });
    try ds.appendRow(&.{ .{ .str = "UCOV" }, .{ .str = "y" }, .{ .num = 11.75 }, .{ .num = 18.5 } });
    try std.testing.expectEqual(typed.Kind.ucov, typed.kindOf("ucov").?);
    const out = try typed.expand(a, &d, 1, &ds, .ucov, .{});
    try std.testing.expectEqual(@as(usize, 4), out.rowCount());
    var sx: f64 = 0;
    var sy: f64 = 0;
    var sxx: f64 = 0;
    var sxy: f64 = 0;
    for (out.rows.items) |r| {
        sx += r[0].num;
        sy += r[1].num;
        sxx += r[0].num * r[0].num;
        sxy += r[0].num * r[1].num;
    }
    try std.testing.expectApproxEqAbs(@as(f64, 10), sx, 1e-9);
    try std.testing.expectApproxEqAbs(@as(f64, 16), sy, 1e-9);
    try std.testing.expectApproxEqAbs(@as(f64, 30), sxx, 1e-9);
    try std.testing.expectApproxEqAbs(@as(f64, 47), sxy, 1e-9);
    // Without MEAN (SAS 9.4 run: means 0): uncorrected = corrected = n*UCOV,
    // and every column sums to exactly 0.
    _ = ds.rows.orderedRemove(0);
    const z = try typed.expand(a, &d, 1, &ds, .ucov, .{});
    sx = 0;
    sy = 0;
    sxx = 0;
    for (z.rows.items) |r| {
        sx += r[0].num;
        sy += r[1].num;
        sxx += r[0].num * r[0].num;
    }
    try std.testing.expectEqual(@as(f64, 0), sx);
    try std.testing.expectEqual(@as(f64, 0), sy);
    try std.testing.expectApproxEqAbs(@as(f64, 30), sxx, 1e-9);
}
