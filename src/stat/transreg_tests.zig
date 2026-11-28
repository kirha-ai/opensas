//! STAT-TRANSREG-001 permanent tests: PROC/MODEL parsing, roles, selection
//! counts and loud gaps. Invented data (D-011); expected values come from a
//! SAS 9.4 run of the same data (the FREQ/WEIGHT probe in
//! tests/corpus/stat_transreg_freq_weight.sas), never from opensas output.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const lex = @import("../lexer.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Library = @import("../exec.zig").Library;
const transreg = @import("transreg.zig");
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

const Env = struct {
    arena: std.heap.ArenaAllocator,
    lib: Library = undefined,
    diags: diag.Diagnostics = undefined,
    fn init(self: *Env) !void {
        const a = self.arena.allocator();
        self.lib = Library.init(a);
        self.diags = diag.Diagnostics.init(a);
        const ds = try a.create(Dataset);
        ds.* = Dataset.init(a, "a");
        _ = try ds.addColumn("y", .num);
        _ = try ds.addColumn("x1", .char);
        _ = try ds.addColumn("f", .num);
        const nan = std.math.nan(f64);
        const rows = [_]struct { y: f64, x: []const u8, f: f64 }{
            .{ .y = 1, .x = "a", .f = 1 }, .{ .y = 2, .x = "a", .f = 2.9 }, .{ .y = 3, .x = "b", .f = 0 },
            .{ .y = nan, .x = "b", .f = 1 }, .{ .y = 5, .x = "", .f = 1 },  .{ .y = 6, .x = "b", .f = nan },
            .{ .y = 7, .x = "b", .f = 1 },
        };
        for (rows) |r| try ds.appendRow(&.{ .{ .num = r.y }, .{ .str = r.x }, .{ .num = r.f } });
        try self.lib.put("a", ds);
    }
    fn cx(self: *Env) proc.ProcCtx {
        return .{ .arena = self.arena.allocator(), .lib = &self.lib, .diags = &self.diags };
    }
    fn parse(self: *Env, src: []const u8) !transreg.Spec {
        return transreg.parse(self.cx(), try lex.tokenize(self.arena.allocator(), src, &self.diags));
    }
    fn has(self: *Env, text: []const u8) bool {
        for (self.diags.list.items) |x| if (std.mem.indexOf(u8, x.message, text) != null) return true;
        return false;
    }
};

test "STAT-TRANSREG-001 defaults, explicit options and MODEL declaration errors" {
    var e: Env = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer e.arena.deinit();
    try e.init();
    const s = try e.parse("proc transreg; model identity(y) = class(x1); run;");
    try expect(!s.ss2);
    try expectEqual(transreg.Coding.reference, s.coding);
    try expectEqual(@as(usize, 0), s.dep);
    const s2 = try e.parse("proc transreg data=a ss2; model ide(y) = cla(x1 / effects); freq f; id x1; run;");
    try expect(s2.ss2);
    try expectEqual(transreg.Coding.effects, s2.coding);
    try expectEqual(@as(?usize, 2), s2.freq);
    // Verified SAS 9.4 ERROR for no MODEL and for two MODEL statements.
    try std.testing.expectError(error.ParseError, e.parse("proc transreg data=a; run;"));
    try std.testing.expectError(error.ParseError, e.parse("proc transreg data=a; model identity(y)=class(x1); model identity(y)=class(x1); run;"));
    try expect(e.has("A single MODEL statement with at least one dependent variable"));
    try std.testing.expectError(error.ParseError, e.parse("proc transreg data=a; model identity(x1)=class(x1); run;"));
    try expect(e.has("The IDENTITY variable x1 must be numeric."));
}

test "STAT-TRANSREG-001 selection: missing, truncated and nonpositive frequencies" {
    var e: Env = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer e.arena.deinit();
    try e.init();
    const s = try e.parse("proc transreg data=a ss2; model identity(y) = class(x1); freq f; run;");
    const sel = try transreg.select(e.arena.allocator(), s, e.lib.find("a").?.rows.items);
    // Hand count: rows 4 (y missing) and 5 (blank class) are missing; rows 3
    // (f=0) and 6 (f missing) have nonpositive frequencies; 2.9 truncates to 2.
    try expectEqual(@as(usize, 3), sel.used);
    try expectEqual(@as(usize, 2), sel.missing);
    try expectEqual(@as(usize, 2), sel.nfreq);
    try expectEqual(@as(f64, 6), sel.freq_read);
    try expectEqual(@as(f64, 4), sel.freq_used);
}

test "STAT-TRANSREG-001 unimplemented features fail loudly" {
    var e: Env = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer e.arena.deinit();
    try e.init();
    const cases = [_][]const u8{
        "proc transreg data=a solve; model identity(y) = class(x1); run;",
        "proc transreg data=a; model identity(y) = spline(y); run;",
        "proc transreg data=a; model identity(y) = class(x1 / zero=last); run;",
        "proc transreg data=a; model identity(y) = class(x1); output; run;",
        "proc transreg data=a plots=none; model identity(y) = class(x1); run;",
    };
    for (cases) |c| {
        e.diags = diag.Diagnostics.init(e.arena.allocator());
        try expect(std.meta.isError(e.parse(c)));
        try expect(e.has("not implemented"));
    }
}
