//! STAT-TREE-001 permanent tests: PROC TREE declarations, documented
//! invalid input and loud gaps, asserted through the captured diagnostics.
//! Data are invented (D-011). Every quoted message is the SAS 9.4 text of the
//! same request (SAS runs recorded in the ticket note); positive OUT= values
//! are covered by tests/corpus/stat_tree001_*.sas against SAS listings.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const lex = @import("../lexer.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Library = @import("../exec.zig").Library;
const tree = @import("tree.zig");
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

const nan = std.math.nan(f64);
const Row = struct { name: []const u8, parent: []const u8, ncl: f64, freq: f64, height: f64, x: f64, idv: []const u8 };
const sample = [_]Row{
    .{ .name = "a", .parent = "CL4", .ncl = 5, .freq = 1, .height = 0, .x = 11, .idv = "ia" },
    .{ .name = "b", .parent = "CL4", .ncl = 5, .freq = 1, .height = 0, .x = 12, .idv = "ib" },
    .{ .name = "c", .parent = "CL3", .ncl = 5, .freq = 1, .height = 0, .x = 13, .idv = "ic" },
    .{ .name = "d", .parent = "CL2", .ncl = 5, .freq = 1, .height = 0, .x = 14, .idv = "id" },
    .{ .name = "e", .parent = "CL3", .ncl = 5, .freq = 1, .height = 0, .x = 15, .idv = "ie" },
    .{ .name = "CL4", .parent = "CL2", .ncl = 4, .freq = 2, .height = 1, .x = nan, .idv = "" },
    .{ .name = "CL3", .parent = "CL1", .ncl = 3, .freq = 2, .height = 2, .x = nan, .idv = "" },
    .{ .name = "CL2", .parent = "CL1", .ncl = 2, .freq = 3, .height = 3, .x = nan, .idv = "" },
    .{ .name = "CL1", .parent = "", .ncl = 1, .freq = 5, .height = 4, .x = nan, .idv = "" },
};

const Env = struct {
    arena: std.heap.ArenaAllocator,
    lib: Library = undefined,
    diags: diag.Diagnostics = undefined,
    fn table(self: *Env, name: []const u8, rows: []const Row, cols: []const []const u8) !void {
        const a = self.arena.allocator();
        const ds = try a.create(Dataset);
        ds.* = Dataset.init(a, name);
        for (cols) |c| _ = try ds.addColumn(c, if (eqAny(c, &.{ "_name_", "_parent_", "idv" })) .char else .num);
        for (rows) |r| {
            const v = try a.alloc(@import("../value.zig").Value, cols.len);
            for (cols, 0..) |c, k| v[k] = if (std.mem.eql(u8, c, "_name_")) .{ .str = r.name } else if (std.mem.eql(u8, c, "_parent_")) .{ .str = r.parent } else if (std.mem.eql(u8, c, "idv")) .{ .str = r.idv } else if (std.mem.eql(u8, c, "_ncl_")) .{ .num = r.ncl } else if (std.mem.eql(u8, c, "_freq_")) .{ .num = r.freq } else if (std.mem.eql(u8, c, "_height_")) .{ .num = r.height } else .{ .num = r.x };
            try ds.appendRow(v);
        }
        try self.lib.put(name, ds);
    }
    fn eqAny(x: []const u8, list: []const []const u8) bool {
        for (list) |y| if (std.mem.eql(u8, x, y)) return true;
        return false;
    }
    fn init(self: *Env) !void {
        const a = self.arena.allocator();
        self.lib = Library.init(a);
        self.diags = diag.Diagnostics.init(a);
        const all = &.{ "_name_", "_parent_", "_ncl_", "_freq_", "_height_", "x", "idv" };
        try self.table("t", &sample, all);
        try self.table("noname", &sample, &.{ "_parent_", "_ncl_", "x" });
        try self.table("noparent", &sample, &.{ "_name_", "_ncl_", "x" });
        var one = [1]Row{sample[0]};
        one[0].parent = "";
        try self.table("one", &one, all);
        try self.table("empty", sample[0..0], all);
        var mh = sample;
        mh[6].height = nan;
        try self.table("mh", &mh, all);
        var orphan = sample;
        orphan[0].parent = "ZZ";
        try self.table("orphan", &orphan, all);
    }
    fn cx(self: *Env) proc.ProcCtx {
        return .{ .arena = self.arena.allocator(), .lib = &self.lib, .diags = &self.diags };
    }
    fn run(self: *Env, source: []const u8) !void {
        var out: std.ArrayList(u8) = .empty;
        try tree.run(self.cx(), &out, try lex.tokenize(self.arena.allocator(), source, &self.diags));
        try expectEqual(@as(usize, 0), out.items.len);
    }
    fn reset(self: *Env) void {
        self.diags = diag.Diagnostics.init(self.arena.allocator());
        diag.resetGap();
    }
    /// The step fails with `text` in an ERROR; `gap` tells D-009 gap (rc 2)
    /// from a user error.
    fn fails(self: *Env, source: []const u8, gap: bool, text: []const u8) !void {
        self.reset();
        if (self.run(source)) |_| return error.TestExpectedError else |_| {}
        try expect(self.diags.hasErrors());
        try expectEqual(gap, diag.gapHit());
        try expect(self.has(.err, text));
        try expect(self.lib.find("o") == null);
    }
    fn has(self: *Env, sev: anytype, text: []const u8) bool {
        for (self.diags.list.items) |m| if (m.severity == sev and std.mem.indexOf(u8, m.message, text) != null) return true;
        return false;
    }
};

test "STAT-TREE-001 PROC statement options and defaults" {
    var env: Env = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer env.arena.deinit();
    try env.init();
    const cx = env.cx();
    const d = try tree.parse(cx, try lex.tokenize(cx.arena, "proc tree data=t noprint; run;", &env.diags));
    try expectEqual(@as(?usize, null), d.nclusters);
    try expectEqual(@as(?f64, null), d.level);
    try expectEqual(@as(f64, 0), d.dock);
    try expectEqual(tree.HeightName.default, d.height);
    try expectEqual(@as(?bool, null), d.similar);
    // p.10569: _FREQ_ is the default frequency variable.
    try expectEqual(@as(?usize, 3), d.freq);
    // Aliases N= / NCL=, H=, SIM / DIS; repeated NCLUSTERS=: the last (SAS).
    const e = try tree.parse(cx, try lex.tokenize(cx.arena, "proc tree data=t n=2 ncl=4.9 h=rsq sim dock=2 out=o noprint; id idv; copy x; copy _ncl_ x; freq x; by idv; run;", &env.diags));
    try expectEqual(@as(?usize, 4), e.nclusters);
    try expectEqual(tree.HeightName.rsq, e.height);
    try expectEqual(@as(?bool, true), e.similar);
    try expectEqual(@as(f64, 2), e.dock);
    try expectEqual(@as(?usize, 6), e.id);
    try expectEqual(@as(?usize, 5), e.freq);
    try std.testing.expectEqualSlices(usize, &.{ 5, 2 }, e.copy);
    try std.testing.expectEqualSlices(usize, &.{6}, e.by_cols);
    // NCLUSTERS=0 counts as not given (SAS: the OUT= error below).
    const z = try tree.parse(cx, try lex.tokenize(cx.arena, "proc tree data=t nclusters=0 noprint; run;", &env.diags));
    try expectEqual(@as(?usize, null), z.nclusters);
}

test "STAT-TREE-001 documented invalid input (SAS 9.4 messages)" {
    var env: Env = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer env.arena.deinit();
    try env.init();
    try env.fails("proc tree data=t nclusters=2 level=0.5 out=o noprint; run;", false, "PRUNE (LEVEL) and NCLUSTERS may not be used together.");
    try env.fails("proc tree data=t out=o noprint; run;", false, "PRUNE (LEVEL) or NCLUSTERS must be specified with OUT=.");
    try env.fails("proc tree data=t nclusters=-2 out=o noprint; run;", false, "PRUNE (LEVEL) or NCLUSTERS must be specified with OUT=.");
    try env.fails("proc tree data=noname nclusters=3 out=o noprint; run;", false, "Either NAME statement or _NAME_ variable required.");
    try env.fails("proc tree data=noparent nclusters=3 out=o noprint; run;", false, "Either PARENT statement or _PARENT_ variable required.");
    try env.fails("proc tree data=t nclusters=3 out=o noprint; freq idv; run;", false, "Variable idv in list does not match type prescribed for this list.");
    try env.fails("proc tree data=t nclusters=3 out=o noprint; copy nosuch; run;", false, "Variable NOSUCH not found.");
    try env.fails("proc tree data=t nclusters=3 out=o noprint; id idv x; run;", false, "Expecting ;.");
    try env.fails("proc tree data=t nclusters=3 out=o noprint bogus; run;", false, "bogus");
    // A one-row group: SAS "Similarity or dissimilarity could not be determined."
    try env.fails("proc tree data=one nclusters=3 out=o noprint; run;", false, "Similarity or dissimilarity could not be determined.");
    // A parent that is not on the data set: the SAS WARNING, then a loud gap
    // (what SAS does with the node afterwards is not verified).
    try env.fails("proc tree data=orphan nclusters=1 out=o noprint; run;", true, "a _PARENT_ value that names no node");
    try expect(env.has(.warning, "Parent ZZ of a not found."));
}

test "STAT-TREE-001 valid but unimplemented requests fail loud" {
    var env: Env = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer env.arena.deinit();
    try env.init();
    try env.fails("proc tree data=t nclusters=3 out=o; run;", true, "tree diagram is not implemented (STAT-TREE-005)");
    try env.fails("proc tree data=t nclusters=3 out=o noprint list; run;", true, "STAT-TREE-005");
    try env.fails("proc tree data=t nclusters=3 out=o noprint lineprinter; run;", true, "STAT-TREE-005");
    try env.fails("proc tree data=t nclusters=3 out=o noprint horizontal; run;", true, "STAT-TREE-005");
    try env.fails("proc tree data=t nclusters=3 out=o noprint; height x; run;", true, "STAT-TREE-003");
    try env.fails("proc tree data=t nclusters=3 out=o noprint; name idv; run;", true, "STAT-TREE-003");
    try env.fails("proc tree data=t nclusters=3 out=o noprint; parent idv; run;", true, "STAT-TREE-003");
    try env.fails("proc tree data=t nclusters=3 out=o noprint root='CL2'; run;", true, "ROOT=");
    try env.fails("proc tree data=empty nclusters=3 out=o noprint; run;", true, "without observations");
    try env.fails("proc tree data=mh level=1 out=o noprint; run;", true, "missing values of the HEIGHT variable");
    try env.fails("proc tree data=t nclusters=3 out=o noprint; freq x; freq _ncl_; run;", true, "more than one freq statement");
}
