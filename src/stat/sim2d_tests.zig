//! STAT-SIM2D-001 permanent tests: PROC SIM2D options, statement roles,
//! defaults, BY / ID, missing-value rules, loud gaps, and the conditional
//! simulation against SAS 9.4 best16. dumps of the same invented data
//! (pts below; seed 123, scale 2, range 1, mean 3, grid (0.5,0.5),(2,0.5)).
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const lex = @import("../lexer.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Value = @import("../value.zig").Value;
const Library = @import("../exec.zig").Library;
const s2 = @import("sim2d.zig");
const A = std.mem.Allocator;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const nan = std.math.nan(f64);

fn num(v: f64) Value {
    return .{ .num = v };
}

fn put(a: A, lib: *Library, name: []const u8, cols: []const []const u8, rows: []const []const Value) !void {
    const ds = try a.create(Dataset);
    ds.* = Dataset.init(a, name);
    for (cols) |c| _ = try ds.addColumn(c, .num);
    for (rows) |r| try ds.appendRow(r);
    try lib.put(name, ds);
}

const Env = struct {
    arena: std.heap.ArenaAllocator,
    lib: Library = undefined,
    diags: diag.Diagnostics = undefined,
    fn init(self: *Env) !void {
        const a = self.arena.allocator();
        self.lib = Library.init(a);
        self.diags = diag.Diagnostics.init(a);
        try put(a, &self.lib, "pts", &.{ "g", "x", "y", "z", "lab" }, &.{
            &.{ num(1), num(0), num(0), num(1), num(1) },
            &.{ num(1), num(1), num(0), num(2), num(2) },
            &.{ num(1), num(0), num(1), num(3), num(3) },
            &.{ num(1), num(1), num(1), num(4), num(4) },
            &.{ num(1), num(2), num(2), num(5), num(5) },
            &.{ num(2), num(0), num(0), num(5), num(6) },
            &.{ num(2), num(2), num(0), num(7), num(7) },
            &.{ num(2), num(1), num(1), num(nan), num(8) },
            &.{ num(2), num(3), num(1), num(6), num(9) },
        });
        try put(a, &self.lib, "mc", &.{ "x", "y", "z" }, &.{
            &.{ num(0), num(0), num(1) },
            &.{ num(nan), num(1), num(2) },
        });
    }
    fn cx(self: *Env) proc.ProcCtx {
        return .{ .arena = self.arena.allocator(), .lib = &self.lib, .diags = &self.diags };
    }
    fn toks(self: *Env, source: []const u8) ![]const lex.Token {
        return lex.tokenize(self.arena.allocator(), source, &self.diags);
    }
    fn parse(self: *Env, source: []const u8) !s2.Spec {
        return s2.parse(self.cx(), try self.toks(source));
    }
    fn run(self: *Env, source: []const u8) ![]const u8 {
        var out: std.ArrayList(u8) = .empty;
        try s2.run(self.cx(), &out, try self.toks(source));
        return out.items;
    }
    fn lastMsg(self: *Env, sev: anytype) []const u8 {
        var i = self.diags.list.items.len;
        while (i > 0) {
            i -= 1;
            if (self.diags.list.items[i].severity == sev) return self.diags.list.items[i].message;
        }
        return "";
    }
    fn countMsg(self: *Env, needle: []const u8) usize {
        var n: usize = 0;
        for (self.diags.list.items) |m| if (has(m.message, needle)) {
            n += 1;
        };
        return n;
    }
};

fn has(hay: []const u8, needle: []const u8) bool {
    return std.mem.indexOf(u8, hay, needle) != null;
}

const base = " coordinates xc=x yc=y; simulate var=z numreal=2 seed=123 scale=2 range=1 form=gauss; mean 3; grid x=0.5,2 y=0.5; run;";

/// Relative tolerance for comparing against 15-16 significant digit
/// best16. dumps: 1e-12 allows the different (but exact-in-theory) order
/// of floating-point operations in the solves, far below display precision.
fn close(want: f64, got: f64) bool {
    return @abs(want - got) <= 1e-12 * @max(1.0, @abs(want));
}

test "STAT-SIM2D-001 defaults, aliases and explicit options" {
    var e: Env = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer e.arena.deinit();
    try e.init();
    const d = try e.parse("proc sim2d;" ++ base);
    try expect(!d.noprint and !d.narrow and d.outsim == null and d.model.nugget == 0 and d.id_col == null);
    try expect(d.numreal == 2 and d.seed == 123 and d.mean == 3);
    const s = try e.parse("proc sim2d data=work.pts outsim=o narrow noprint idnum idglobal plots=none; coord xcoord=(x) ycoord=(y); sim var=(z) nr=3 seed=9 scale=2 range=1 form=gaussian nugget=0.5; mean -1.5; grid x=0 to 1 by 0.5 y=0,1; id lab; by g; run;");
    try expect(s.noprint and s.narrow and s.idnum and std.mem.eql(u8, s.outsim.?, "o"));
    try expect(s.numreal == 3 and s.seed == 9 and s.model.nugget == 0.5 and s.mean == -1.5 and s.id_col.? == 4);
    try expectEqual(@as(usize, 3), s.gx.len);
    try expectEqual(@as(usize, 2), s.gy.len);
    try expectEqual(@as(usize, 1), s.by_cols.len);
    const r = try e.parse("proc sim2d data=pts; coordinates xc=x yc=y; simulate var=z numr=1 seed=1 scale=1 range=1 form=gau; mean 0; grid x=1 to 5 y=-1; run;");
    try expectEqual(@as(usize, 5), r.gx.len);
    try expectEqual(@as(f64, -1), r.gy[0]);
}

test "STAT-SIM2D-001 invalid input is a user error" {
    const cases = [_]struct { src: []const u8, msg: []const u8 }{
        .{ .src = "proc sim2d data=nope;" ++ base, .msg = "not found" },
        .{ .src = "proc sim2d data=pts bogus;" ++ base, .msg = "invalid" },
        .{ .src = "proc sim2d data=pts; coordinates xc=x; simulate var=z numreal=1 seed=1 scale=2 range=1 form=gau; mean 3; grid x=0 y=0; run;", .msg = "both XC= and YC=" },
        .{ .src = "proc sim2d data=pts; coordinates xc=x yc=y; coordinates xc=x yc=y; simulate var=z numreal=1 seed=1 scale=2 range=1 form=gau; mean 3; grid x=0 y=0; run;", .msg = "only one COORDINATES" },
        .{ .src = "proc sim2d data=pts; coordinates xc=x yc=y; mean 3; simulate var=z numreal=1 seed=1 scale=2 range=1 form=gau; grid x=0 y=0; run;", .msg = "must follow a SIMULATE" },
        .{ .src = "proc sim2d data=pts; coordinates xc=x yc=y; simulate var=z numreal=1 seed=1 scale=2 form=gau; mean 3; grid x=0 y=0; run;", .msg = "requires SCALE=, RANGE=" },
        .{ .src = "proc sim2d data=pts; coordinates xc=x yc=y; simulate var=z numreal=1 seed=1 scale=2 range=1 form=bogus; mean 3; grid x=0 y=0; run;", .msg = "unknown FORM=" },
        .{ .src = "proc sim2d data=pts; coordinates xc=x yc=y; simulate var=z numreal=1 seed=1 scale=-2 range=1 form=gau; mean 3; grid x=0 y=0; run;", .msg = "must be positive" },
        .{ .src = "proc sim2d data=pts; coordinates xc=x yc=y; simulate var=z numreal=0 seed=1 scale=2 range=1 form=gau; mean 3; grid x=0 y=0; run;", .msg = "positive integer" },
        .{ .src = "proc sim2d data=pts; coordinates xc=x yc=y; simulate var=z numreal=1 seed=1 scale=2 range=1 form=gau nugget=-1; mean 3; grid x=0 y=0; run;", .msg = "nonnegative" },
        .{ .src = "proc sim2d data=pts; coordinates xc=x yc=y; simulate var=z numreal=1 seed=1 scale=2 range=1 form=gau; mean 3; grid x=0; run;", .msg = "both X= and Y=" },
        .{ .src = "proc sim2d data=pts; coordinates xc=x yc=y; simulate var=z numreal=1 seed=1 scale=2 range=1 form=gau; mean 3; run;", .msg = "GRID statement is required" },
        .{ .src = "proc sim2d data=pts; coordinates xc=x yc=y; mean 3; grid x=0 y=0; run;", .msg = "must follow a SIMULATE" },
        .{ .src = "proc sim2d data=pts; coordinates xc=x yc=y; simulate var=q numreal=1 seed=1 scale=2 range=1 form=gau; mean 3; grid x=0 y=0; run;", .msg = "not found" },
        .{ .src = "proc sim2d data=pts;" ++ base ++ " id lab g;", .msg = "exactly one variable" },
    };
    for (cases) |c| {
        var e: Env = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
        defer e.arena.deinit();
        try e.init();
        diag.resetGap();
        try std.testing.expectError(error.ParseError, e.parse(c.src));
        try expect(has(e.lastMsg(.err), c.msg));
        try expect(!diag.gapHit());
    }
}

test "STAT-SIM2D-001 valid but unimplemented features are loud gaps" {
    const sim = " simulate var=z numreal=1 seed=1 scale=2 range=1 form=gau;";
    const cases = [_][]const u8{
        "proc sim2d data=pts plots=sim;" ++ base,
        "proc sim2d data=pts outsim=o(keep=svalue);" ++ base,
        "proc sim2d data=pts; coordinates xc=x yc=y; simulate numreal=1 seed=1 scale=2 range=1 form=gau; mean 3; grid x=0 y=0; run;",
        "proc sim2d data=pts; coordinates xc=x yc=y; simulate var=z seed=1 scale=2 range=1 form=gau; mean 3; grid x=0 y=0; run;",
        "proc sim2d data=pts; coordinates xc=x yc=y; simulate var=z numreal=1 scale=2 range=1 form=gau; mean 3; grid x=0 y=0; run;",
        "proc sim2d data=pts; coordinates xc=x yc=y; simulate var=z numreal=1 seed=1 scale=2 range=1 form=exp; mean 3; grid x=0 y=0; run;",
        "proc sim2d data=pts; coordinates xc=x yc=y; simulate var=z numreal=1 seed=1 scale=2 range=1 form=gau angle=30; mean 3; grid x=0 y=0; run;",
        "proc sim2d data=pts; coordinates xc=x yc=y; simulate var=z numreal=1 seed=1 mdata=m; mean 3; grid x=0 y=0; run;",
        "proc sim2d data=pts; coordinates xc=x yc=y; simulate var=z numreal=1 seed=1 scale=(1,2) range=(1,2) form=(gau,exp); mean 3; grid x=0 y=0; run;",
        "proc sim2d data=pts; coordinates xc=x yc=y;" ++ sim ++ " grid x=0 y=0; run;",
        "proc sim2d data=pts; coordinates xc=x yc=y;" ++ sim ++ " mean 1 + 2*x; grid x=0 y=0; run;",
        "proc sim2d data=pts; coordinates xc=x yc=y;" ++ sim ++ " mean qdata=q; grid x=0 y=0; run;",
        "proc sim2d data=pts; coordinates xc=x yc=y;" ++ sim ++ " mean 3;" ++ sim ++ " mean 3; grid x=0 y=0; run;",
        "proc sim2d data=pts; coordinates xc=x yc=y; g1:" ++ sim ++ " mean 3; grid x=0 y=0; run;",
        "proc sim2d data=pts; coordinates xc=x yc=y;" ++ sim ++ " mean 3; grid x=0,1 y=0,1 npts=all; run;",
        "proc sim2d data=pts; coordinates xc=x yc=y;" ++ sim ++ " mean 3; grid gdata=gg xc=x yc=y; run;",
        "proc sim2d data=pts; coordinates xc=x yc=y;" ++ sim ++ " mean 3; grid x=0 y=0; restore in=st; run;",
        "proc sim2d data=pts;" ++ sim ++ " mean 3; grid x=0 y=0; run;",
    };
    for (cases) |src| {
        var e: Env = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
        defer e.arena.deinit();
        try e.init();
        diag.resetGap();
        try std.testing.expectError(error.ParseError, e.parse(src));
        try expect(diag.gapHit());
    }
}

test "STAT-SIM2D-001 BY groups, missing VAR=, stream continuity and OUTSIM= against SAS" {
    var e: Env = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer e.arena.deinit();
    try e.init();
    const out = try e.run("proc sim2d data=pts outsim=s1; coordinates xc=x yc=y; simulate var=z numreal=2 seed=123 scale=2 range=1 form=gauss; mean 3; grid x=0.5,2 y=0.5; by g; id lab; run;");
    // SAS 9.4: group 2 reads 4 and uses 3 (one missing z, one WARNING).
    try expect(has(out, "Number of Observations Read           4\nNumber of Observations Used           3\n"));
    try expect(has(out, "Effective Range    1.7320508\n"));
    try expectEqual(@as(usize, 1), e.countMsg("contains 1 missing value(s)"));
    const o = e.lib.find("s1").?;
    try expectEqual(@as(usize, 7), o.columns.items.len);
    try expect(std.mem.eql(u8, o.columns.items[6].name, "g"));
    // SAS 9.4 best16. dump; the stream continues from group 1 into group 2.
    const want = [_]f64{ 2.07014278812383, 5.35590038264798, 2.45159197620164, 2.50437130051162, 5.34608932850023, 6.07570042666346, 4.4492980371925, 5.9149806237343 };
    try expectEqual(want.len, o.rows.items.len);
    for (want, o.rows.items) |w, row| try expect(close(w, row[5].num));
    try expectEqual(@as(f64, 2), o.rows.items[2][2].num);
}

test "STAT-SIM2D-001 nugget, NARROW and IDNUM note against SAS" {
    var e: Env = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer e.arena.deinit();
    try e.init();
    _ = try e.run("proc sim2d data=pts outsim=s3 idnum narrow noprint; coordinates xc=x yc=y; simulate var=z numreal=1 seed=123 scale=2 range=1 form=gauss nugget=0.5; mean 3; grid x=0.5,2 y=0.5; by g; run;");
    try expectEqual(@as(usize, 1), e.countMsg("IDNUM option in the PROC SIM2D statement is ignored"));
    const o = e.lib.find("s3").?;
    try expectEqual(@as(usize, 5), o.columns.items.len);
    try expect(std.mem.eql(u8, o.columns.items[0].name, "_ITER_"));
    const want = [_]f64{ 2.03647912932686, 5.57731242045633, 4.54691300738808, 5.26649108942802 };
    for (want, o.rows.items) |w, row| try expect(close(w, row[3].num));
}

test "STAT-SIM2D-001 documented invalid data: missing coordinate, singular data, empty input" {
    {
        var e: Env = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
        defer e.arena.deinit();
        try e.init();
        try std.testing.expectError(error.ExecError, e.run("proc sim2d data=mc; coordinates xc=x yc=y; simulate var=z numreal=1 seed=1 scale=2 range=1 form=gau; mean 3; grid x=0 y=0; run;"));
        try expect(has(e.lastMsg(.err), "missing value(s) were found for the XC= and/or YC="));
    }
    {
        // Without BY, (0,0) appears twice: SAS's singular (Data-Data) ERROR.
        var e: Env = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
        defer e.arena.deinit();
        try e.init();
        try std.testing.expectError(error.ExecError, e.run("proc sim2d data=pts outsim=s2 narrow; coordinates xc=x yc=y; simulate var=z numreal=1 seed=123 scale=2 range=1 form=gauss; mean 3; grid x=0.5,2 y=0.5; run;"));
        try expect(has(e.lastMsg(.err), "singular (Data-Data) covariance matrix"));
    }
    {
        var e: Env = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
        defer e.arena.deinit();
        try e.init();
        try std.testing.expectError(error.ExecError, e.run("proc sim2d data=pts; coordinates xc=x yc=y; simulate var=z numreal=1 seed=5 scale=2 range=1 form=gauss; mean 1; grid x=0 y=0; by g; where g=3; run;"));
    }
}
