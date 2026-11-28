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
        // Close-out SAS 9.4 runs: "one" = pts group 1's first three rows;
        // "p3" = invented groups in the order 2, 1, 3; "p3d" = p3 sorted
        // BY DESCENDING g (stable).
        try put(a, &self.lib, "one", &.{ "x", "y", "z" }, &.{
            &.{ num(0), num(0), num(1) },
            &.{ num(1), num(0), num(2) },
            &.{ num(0), num(1), num(3) },
        });
        const p3 = [_][]const Value{
            &.{ num(2), num(0), num(0), num(1) }, &.{ num(2), num(1), num(0), num(2) },
            &.{ num(2), num(0), num(1), num(3) }, &.{ num(1), num(0), num(0), num(5) },
            &.{ num(1), num(2), num(0), num(7) }, &.{ num(1), num(3), num(1), num(6) },
            &.{ num(3), num(1), num(1), num(4) }, &.{ num(3), num(2), num(2), num(2) },
        };
        try put(a, &self.lib, "p3", &.{ "g", "x", "y", "z" }, &p3);
        try put(a, &self.lib, "p3d", &.{ "g", "x", "y", "z" }, &.{ p3[6], p3[7], p3[0], p3[1], p3[2], p3[3], p3[4], p3[5] });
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
        // SAS 9.4 runs: ERROR 22-322 / "No NUMREAL= value was given."
        .{ .src = "proc sim2d data=pts; coordinates xc=x yc=y; simulate var=z numreal=1 seed=1.5 scale=2 range=1 form=gau; mean 3; grid x=0 y=0; run;", .msg = "integer constant" },
        .{ .src = "proc sim2d data=pts; coordinates xc=x yc=y; simulate var=z seed=1 scale=2 range=1 form=gau; mean 3; grid x=0 y=0; run;", .msg = "No NUMREAL= value was given." },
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
        "proc sim2d data=pts; coordinates xc=x yc=y; simulate var=z numreal=-1 seed=1 scale=2 range=1 form=gau; mean 3; grid x=0 y=0; run;",
        "proc sim2d data=pts; coordinates xc=x yc=y; simulate var=z numreal=1 seed=2147483647 scale=2 range=1 form=gau; mean 3; grid x=0 y=0; run;",
        "proc sim2d data=pts; coordinates xc=x yc=y; simulate var=z numreal=1 seed=1 scale=2 range=1 form=exp; mean 3; grid x=0 y=0; run;",
        "proc sim2d data=pts; coordinates xc=x yc=y; simulate var=z numreal=1 seed=1 scale=2 range=1 form=gau angle=30; mean 3; grid x=0 y=0; run;",
        "proc sim2d data=pts; coordinates xc=x yc=y; simulate var=z numreal=1 seed=1 mdata=m; mean 3; grid x=0 y=0; run;",
        "proc sim2d data=pts; coordinates xc=x yc=y; simulate var=z numreal=1 seed=1 scale=(1,2) range=(1,2) form=(gau,exp); mean 3; grid x=0 y=0; run;",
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

/// SVALUE column (the last before any BY variable) of OUTSIM= `name`.
fn svalues(e: *Env, name: []const u8) ![]f64 {
    const o = e.lib.find(name).?;
    const k = e.lib.find(name).?.indexOf("SVALUE").?;
    const v = try e.arena.allocator().alloc(f64, o.rows.items.len);
    for (o.rows.items, v) |row, *x| x.* = row[k].num;
    return v;
}

fn expectRun(src: []const u8, name: []const u8, want: []const f64) !void {
    return expectRunTol(src, name, want, 1e-12);
}

fn expectRunTol(src: []const u8, name: []const u8, want: []const f64, tol: f64) !void {
    var e: Env = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer e.arena.deinit();
    try e.init();
    _ = try e.run(src);
    const got = try svalues(&e, name);
    try expectEqual(want.len, got.len);
    for (want, got) |w, g| try expect(@abs(w - g) <= tol * @max(1.0, @abs(w)));
}

const g1 = " coordinates xc=x yc=y; simulate var=z scale=2 range=1 form=gauss";

test "STAT-SIM2D-001 close-out defaults against SAS: NUMREAL=, SEED=, omitted MEAN" {
    // SAS 9.4 best16.: no MEAN statement == MEAN 0 (bit-identical runs).
    try expectRun("proc sim2d data=one outsim=c noprint;" ++ g1 ++ " numreal=2 seed=123; grid x=0.5,2 y=0.5; run;", "c", &.{ 2.24770486787787, 2.67473411212284, 2.69532377232712, -0.1967386462525 });
    try expectRun("proc sim2d data=one outsim=c noprint;" ++ g1 ++ " numreal=2 seed=123; mean 0; grid x=0.5,2 y=0.5; run;", "c", &.{ 2.24770486787787, 2.67473411212284, 2.69532377232712, -0.1967386462525 });
    // NUMREAL=1.5 is one realization with SEED=5's stream; 0 and 0.5 none.
    try expectRun("proc sim2d data=one outsim=c noprint;" ++ g1 ++ " numreal=1.5 seed=5; mean 3; grid x=0.5,2 y=0.5; run;", "c", &.{ 2.17432952257692, 2.85727002465761 });
    try expectRun("proc sim2d data=one outsim=c noprint;" ++ g1 ++ " numreal=0.5 seed=5; mean 3; grid x=0.5,2 y=0.5; run;", "c", &.{});
    {
        var e: Env = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
        defer e.arena.deinit();
        try e.init();
        const out = try e.run("proc sim2d data=one outsim=c;" ++ g1 ++ " numreal=0 seed=5; mean 3; grid x=0.5,2 y=0.5; run;");
        try expect(has(out, "Number of Realizations              0\n"));
        try expectEqual(@as(usize, 0), e.lib.find("c").?.rows.items.len);
    }
    // No SEED=, SEED=0 and SEED=-5 take a clock seed (successive SAS runs
    // differ); only its range is deterministic.
    for ([_][]const u8{ "", " seed=0", " seed=-5" }) |sd| {
        var e: Env = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
        defer e.arena.deinit();
        try e.init();
        const src = try std.fmt.allocPrint(e.arena.allocator(), "proc sim2d data=one;{s} numreal=1{s}; mean 3; grid x=0.5 y=0.5; run;", .{ g1, sd });
        const sp = try e.parse(src);
        try expect(sp.seed >= 1 and sp.seed <= 2147483646);
    }
}

test "STAT-SIM2D-001 close-out zero conditional variance and grid lists against SAS" {
    // Grid points on data (0,0)=1 and (0,1)=3 keep the datum; the draws for
    // them are still consumed (the other points match SAS bit for bit).
    try expectRun("proc sim2d data=one outsim=d noprint;" ++ g1 ++ " numreal=2 seed=123; mean 3; grid x=0,0.5 y=0,1; run;", "d", &.{ 1, 3, 1.41519270802284, 2.53149157872219, 1, 3, 1.28143602702738, 2.30343901767243 });
    // Blank-separated list; 1e-7 from a datum is zero variance, 3e-6 is not.
    try expectRun("proc sim2d data=one outsim=d noprint;" ++ g1 ++ " numreal=2 seed=123; mean 3; grid x=0 0.5 y=0; run;", "d", &.{ 1, 2.02580653741137, 1, 1.02750092988304 });
    try expectRun("proc sim2d data=one outsim=d noprint;" ++ g1 ++ " numreal=2 seed=123; mean 3; grid x=0.0000001 0.5 y=0; run;", "d", &.{ 0.99999997751526, 2.02580653741137, 0.99999997751526, 1.02750092988304 });
    // Near a datum the conditional covariance is ill-conditioned: rounding
    // grows like eps/h^2, so SAS and opensas (both exact in theory) agree to
    // ~1e-8 at h=1e-4 and ~1e-5 at h=3e-6. What these SAS runs pin is that
    // such points are NOT zeroed: their value differs between realizations.
    try expectRunTol("proc sim2d data=one outsim=d noprint;" ++ g1 ++ " numreal=2 seed=123; mean 3; grid x=0.0001 0.5 y=0; run;", "d", &.{ 0.99992339724378, 1.4500176222108, 1.00002046943491, 1.29636692876796 }, 1e-7);
    try expectRunTol("proc sim2d data=one outsim=d noprint;" ++ g1 ++ " numreal=2 seed=123; mean 3; grid x=0.000003 0.5 y=0; run;", "d", &.{ 0.99999770132894, 1.45007697834208, 1.00000061362343, 1.29634331459274 }, 1e-5);
    {
        var e: Env = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
        defer e.arena.deinit();
        try e.init();
        _ = try e.run("proc sim2d data=one outsim=d noprint;" ++ g1 ++ " numreal=2 seed=123; mean 3; grid x=0.000003 0.5 y=0; run;");
        const v = try svalues(&e, "d");
        // SAS: 0.99999770132894 vs 1.00000061362343 (the near point varies).
        try expect(@abs(0.99999770132894 - v[0]) < 1e-10);
        try expect(@abs(1.00000061362343 - v[2]) < 1e-10);
    }
    // Repeated values are dropped; the given order is kept.
    try expectRun("proc sim2d data=one outsim=d noprint;" ++ g1 ++ " numreal=1 seed=123; mean 3; grid x=0.5,0.5,2 y=0.5,0.5; run;", "d", &.{ 1.74638354319533, 4.99531953005914 });
    try expectRun("proc sim2d data=one outsim=d noprint;" ++ g1 ++ " numreal=1 seed=123; mean 3; grid x=2,0.5 y=0.5; run;", "d", &.{ 2.45302623540681, 3.18819084676972 });
}

test "STAT-SIM2D-001 close-out BY DESCENDING and NOTSORTED against SAS" {
    try expectRun("proc sim2d data=p3d outsim=e noprint;" ++ g1 ++ " numreal=1 seed=123; mean 3; grid x=0.5 y=0.5; by descending g; run;", "e", &.{ 3.32289313226462, 3.17497228580178, 4.76412149272148 });
    try expectRun("proc sim2d data=p3 outsim=e noprint;" ++ g1 ++ " numreal=1 seed=123; mean 3; grid x=0.5 y=0.5; by g notsorted; run;", "e", &.{ 1.74638354319533, 6.20132488571238, 3.97867947636508 });
    var e: Env = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer e.arena.deinit();
    try e.init();
    // SAS 9.4: "Data set WORK.PTS is not sorted in ascending sequence."
    try std.testing.expectError(error.ParseError, e.run("proc sim2d data=p3 outsim=e;" ++ g1 ++ " numreal=1 seed=123; mean 3; grid x=0.5 y=0.5; by g; run;"));
    try expect(has(e.lastMsg(.err), "not sorted in ascending sequence"));
}
