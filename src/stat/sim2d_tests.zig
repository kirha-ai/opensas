//! STAT-SIM2D-001 / STAT-SIM2D-002 permanent tests: PROC SIM2D options, statement roles,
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
    try expect(!d.noprint and !d.narrow and d.outsim == null and d.sims[0].model.nugget == 0 and d.id_col == null);
    try expect(d.sims[0].numreal == 2 and d.sims[0].seed == 123 and d.sims[0].mean == 3);
    const s = try e.parse("proc sim2d data=work.pts outsim=o narrow noprint idnum idglobal plots=none; coord xcoord=(x) ycoord=(y); sim var=(z) nr=3 seed=9 scale=2 range=1 form=gaussian nugget=0.5; mean -1.5; grid x=0 to 1 by 0.5 y=0,1; id lab; by g; run;");
    try expect(s.noprint and s.narrow and s.idnum and std.mem.eql(u8, s.outsim.?, "o"));
    try expect(s.sims[0].numreal == 3 and s.sims[0].seed == 9 and s.sims[0].model.nugget == 0.5 and s.sims[0].mean == -1.5 and s.id_col.? == 4);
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
        // STAT-SIM2D-002, SAS 9.4 run: DATA= without COORDINATES.
        .{ .src = "proc sim2d data=pts; simulate numreal=1 seed=1 scale=2 range=1 form=gau; grid x=0 y=0; run;", .msg = "A COORDINATE statement is required." },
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
        "proc sim2d data=pts; coordinates xc=x yc=y; simulate var=z numreal=-1 seed=1 scale=2 range=1 form=gau; mean 3; grid x=0 y=0; run;",
        "proc sim2d data=pts; coordinates xc=x yc=y; simulate var=z numreal=1 seed=2147483647 scale=2 range=1 form=gau; mean 3; grid x=0 y=0; run;",
        "proc sim2d data=pts; coordinates xc=x yc=y; simulate var=z numreal=1 seed=1 scale=2 range=1 form=exp; mean 3; grid x=0 y=0; run;",
        "proc sim2d data=pts; coordinates xc=x yc=y; simulate var=z numreal=1 seed=1 scale=2 range=1 form=gau angle=30; mean 3; grid x=0 y=0; run;",
        "proc sim2d data=pts; coordinates xc=x yc=y; simulate var=z numreal=1 seed=1 mdata=m; mean 3; grid x=0 y=0; run;",
        "proc sim2d data=pts; coordinates xc=x yc=y; simulate var=z numreal=1 seed=1 scale=(1,2) range=(1,2) form=(gau,exp); mean 3; grid x=0 y=0; run;",
        "proc sim2d data=pts; coordinates xc=x yc=y;" ++ sim ++ " mean 1 + 2*x; grid x=0 y=0; run;",
        "proc sim2d data=pts; coordinates xc=x yc=y;" ++ sim ++ " mean qdata=q; grid x=0 y=0; run;",
        "proc sim2d data=pts; coordinates xc=x yc=y;" ++ sim ++ " mean 3; grid x=0,1,1 y=0,1,1 npts=3; run;",
        // STAT-SIM2D-002 remaining gaps: two MEANs for one SIMULATE, labels
        // on other statements or longer than 32 characters, all-missing
        // VAR= inside a BY group (run-time, see the 002 tests).
        "proc sim2d data=pts; coordinates xc=x yc=y;" ++ sim ++ " mean 3; mean 4; grid x=0 y=0; run;",
        "proc sim2d data=pts; coordinates xc=x yc=y; g1: mean 3;" ++ sim ++ " grid x=0 y=0; run;",
        "proc sim2d data=pts; coordinates xc=x yc=y; averyveryverylonglabelname32chars:" ++ sim ++ " grid x=0 y=0; run;",
        "proc sim2d data=pts; coordinates xc=x yc=y;" ++ sim ++ " mean 3; grid gdata=gg(keep=x y) xc=x yc=y; run;",
        "proc sim2d data=pts; coordinates xc=x yc=y;" ++ sim ++ " mean 3; grid x=0 y=0; restore in=st; run;",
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
        try expect(sp.sims[0].seed >= 1 and sp.sims[0].seed <= 2147483646);
    }
}

test "STAT-SIM2D-001 close-out zero conditional variance and grid lists against SAS" {
    // Grid points on data (0,0)=1 and (0,1)=3 keep the datum; the draws for
    // them are still consumed (the other points match SAS bit for bit).
    try expectRun("proc sim2d data=one outsim=d noprint;" ++ g1 ++ " numreal=2 seed=123; mean 3; grid x=0,0.5 y=0,1; run;", "d", &.{ 1, 3, 1.41519270802284, 2.53149157872219, 1, 3, 1.28143602702738, 2.30343901767243 });
    // Blank-separated list; 1e-7 from a datum is zero variance, 3e-6 is not.
    try expectRun("proc sim2d data=one outsim=d noprint;" ++ g1 ++ " numreal=2 seed=123; mean 3; grid x=0 0.5 y=0; run;", "d", &.{ 1, 2.02580653741137, 1, 1.02750092988304 });
    try expectRun("proc sim2d data=one outsim=d noprint;" ++ g1 ++ " numreal=2 seed=123; mean 3; grid x=0.0000001 0.5 y=0; run;", "d", &.{ 0.99999997751526, 2.02580653741137, 0.99999997751526, 1.02750092988304 });
    // Near (not on) a datum strict equality with SAS is FALSE: the
    // conditional variance is ill-conditioned, see nearDatum below.
    try nearDatum(0.0001, &.{ 0.99992339724378, 1.4500176222108, 1.00002046943491, 1.29636692876796 });
    try nearDatum(0.00001, &.{ 0.99999233790537, 1.45007247849115, 1.00000204552142, 1.29634510482372 });
    try nearDatum(0.000003, &.{ 0.99999770132894, 1.45007697834208, 1.00000061362343, 1.29634331459274 });
    try nearDatum(0.000001, &.{ 0.99999923377762, 1.45006200810151, 1.00000020453374, 1.29634927037767 });
    try nearDatum(0.00000065, &.{ 0.99999950193612, 1.45015002596115, 1.00000013296154, 1.29631425280642 });
    // The unverified band between the held and varying edges is loud: with
    // data "one", h = 6.03e-7 gives d ~ 9.995e-13 (d grows like h^2).
    {
        var e: Env = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
        defer e.arena.deinit();
        try e.init();
        diag.resetGap();
        try std.testing.expectError(error.ParseError, e.run("proc sim2d data=one outsim=d noprint;" ++ g1 ++ " numreal=2 seed=123; mean 3; grid x=0.000000603 0.5 y=0; run;"));
        try expect(diag.gapHit());
    }
    // Verified edges (SAS 9.4 runs): SCALE=2 h=6.02e-7 held (both
    // realizations equal), SCALE=200 h=4e-8 held, SCALE=200 h=1e-7 varies.
    try expectRun("proc sim2d data=one outsim=d noprint;" ++ g1 ++ " numreal=2 seed=123; mean 3; grid x=0.000000602 0.5 y=0; run;", "d", &.{ 0.99999986464241, 2.02580653741137, 0.99999986464241, 1.02750092988304 });
    try expectRun("proc sim2d data=one outsim=d noprint; coordinates xc=x yc=y; simulate var=z scale=200 range=1 form=gauss numreal=2 seed=123; mean 3; grid x=0.00000004 0.5 y=0; run;", "d", &.{ 0.9999999910061, 8.63048819883279, 0.9999999910061, -1.3525678764505 });
    {
        var e: Env = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
        defer e.arena.deinit();
        try e.init();
        _ = try e.run("proc sim2d data=one outsim=d noprint; coordinates xc=x yc=y; simulate var=z scale=200 range=1 form=gauss numreal=2 seed=123; mean 3; grid x=0.0000001 0.5 y=0; run;");
        const v = try svalues(&e, "d");
        // SAS: 0.9999994436941 / 1.00000040090237 (the point varies).
        try expect(v[0] != v[2]);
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


/// First-order forward-error bound (u = 2^-53) for the data "one", model
/// scale 2 / range 1, mean 3, seed 123, grid (h,0),(0.5,0), 2 realizations,
/// compared with SAS best16. values `want`. Strict equality is FALSE here.
/// Derivation: with n = 3 data, L the Cholesky factor of C_dd and
/// kappa = |L|_F |L^-1|_F, each conditional covariance entry
/// c_ij = C(h_ij) - sum_k v_ki v_kj (v = L^-1 c, |v|^2 <= C0) carries an
/// absolute error <= delta = u C0 (4 + 3n + 4 n kappa) (exp rounding, the
/// backward-stable triangular solve, the dot product). It propagates through
/// the 2 x 2 Cholesky l00 = sqrt(d0), l10 = c10 / l00, l11 = sqrt(c11 -
/// l10^2): dl00 = delta / (2 l00), dl10 = delta / l00 + |l10| delta /
/// (2 d0), dl11 = (delta + 2 |l10| dl10) / (2 l11); the kriging mean
/// mu + v.w (w = L^-1 (z - mu)) errs by <= u (4 + 3n + 4 n kappa) (|mu| +
/// sqrt(C0) |L^-1|_F |z - mu|). Value k of realization r errs by <= dm +
/// sum_j dl_kj |e_j|. SAS (assumed backward stable too) and opensas each
/// err by at most that, so the bound is twice it, plus 1e-14 |want| for the
/// best16. display. The near point's d0 grows like h^2, so the bound grows
/// like u / h^2: about 1e-8 at h = 1e-4 and 1e-5 at h = 6.5e-7.
fn nearDatum(h: f64, want: []const f64) !void {
    var ar = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer ar.deinit();
    const a = ar.allocator();
    const m: s2.Model = .{ .scale = 2, .range = 1 };
    const pts = [_]s2.Point{ .{ .x = 0, .y = 0, .z = 1 }, .{ .x = 1, .y = 0, .z = 2 }, .{ .x = 0, .y = 1, .z = 3 } };
    const n = pts.len;
    const c = (try s2.conditional(a, m, 3, &pts, &.{ .{ h, 0 }, .{ 0.5, 0 } })).?;
    // L of C_dd and its inverse (3 x 3, independent of the code under test).
    var l: [3][3]f64 = std.mem.zeroes([3][3]f64);
    for (0..n) |j| {
        var d = s2.cov(m, 0);
        for (0..j) |k| d -= l[j][k] * l[j][k];
        l[j][j] = @sqrt(d);
        for (j + 1..n) |r| {
            var sm = s2.cov(m, std.math.hypot(pts[r].x - pts[j].x, pts[r].y - pts[j].y));
            for (0..j) |k| sm -= l[r][k] * l[j][k];
            l[r][j] = sm / l[j][j];
        }
    }
    var li: [3][3]f64 = std.mem.zeroes([3][3]f64);
    for (0..n) |j| {
        li[j][j] = 1 / l[j][j];
        for (j + 1..n) |r| {
            var sm: f64 = 0;
            for (j..r) |k| sm -= l[r][k] * li[k][j];
            li[r][j] = sm / l[r][r];
        }
    }
    var fl: f64 = 0;
    var fi: f64 = 0;
    var zr: f64 = 0;
    for (0..n) |r| {
        zr += (pts[r].z - 3) * (pts[r].z - 3);
        for (0..n) |k| {
            fl += l[r][k] * l[r][k];
            fi += li[r][k] * li[r][k];
        }
    }
    const u = std.math.floatEps(f64) / 2;
    const c0 = s2.cov(m, 0);
    const kfac = 4 + 3 * @as(f64, n) + 4 * @as(f64, n) * @sqrt(fl) * @sqrt(fi);
    const delta = u * c0 * kfac;
    const dm = u * kfac * (3 + @sqrt(c0) * @sqrt(fi) * @sqrt(zr));
    const d0 = c.pivot[0];
    const l00 = c.chol[0];
    const l10 = c.chol[2];
    const l11 = c.chol[3];
    try expect(l00 > 0); // not zeroed: SAS's two realizations differ here
    const dl00 = delta / (2 * l00);
    const dl10 = delta / l00 + @abs(l10) * delta / (2 * d0);
    const dl11 = (delta + 2 * @abs(l10) * dl10) / (2 * l11);
    var st: u64 = 123;
    var sr: u64 = 123;
    for (0..2) |r| {
        const e0 = s2.normal(&st);
        const e1 = s2.normal(&st);
        const v = try s2.realize(a, c, &sr);
        const b0 = 2 * (dm + dl00 * @abs(e0)) + 1e-14 * @abs(want[2 * r]);
        const b1 = 2 * (dm + dl10 * @abs(e0) + dl11 * @abs(e1)) + 1e-14 * @abs(want[2 * r + 1]);
        try expect(@abs(v[0] - want[2 * r]) <= b0);
        try expect(@abs(v[1] - want[2 * r + 1]) <= b1);
    }
}

// ── STAT-SIM2D-002: unconditional and multiple SIMULATE statements ──────────
// Expected values: SAS 9.4 hex16./best16. dumps of the same invented data
// (data "one2" below = x,y,z rows (0,0,1),(3,1,2.5),(1,4,0.5) plus
// zlongername = 2z; "three" = two rows with z all missing; "four" = two BY
// groups), and an independent closed-form 2x2 hand calculation.

fn env002(e: *Env) !void {
    try e.init();
    const a = e.arena.allocator();
    try put(a, &e.lib, "one2", &.{ "x", "y", "z", "zlongername" }, &.{
        &.{ num(0), num(0), num(1), num(2) },
        &.{ num(3), num(1), num(2.5), num(5) },
        &.{ num(1), num(4), num(0.5), num(1) },
    });
    try put(a, &e.lib, "three", &.{ "x", "y", "z" }, &.{
        &.{ num(0), num(0), num(nan) },
        &.{ num(3), num(1), num(nan) },
    });
    try put(a, &e.lib, "four", &.{ "g", "x", "y", "z" }, &.{
        &.{ num(1), num(0), num(0), num(1) },
        &.{ num(1), num(3), num(1), num(2.5) },
        &.{ num(2), num(1), num(4), num(0.5) },
        &.{ num(2), num(2), num(2), num(3) },
    });
}

fn col(o: *const Dataset, name: []const u8) usize {
    return o.indexOf(name).?;
}

test "STAT-SIM2D-002 hand calculation: unconditional 2-point grid with nugget" {
    // Independent: C = [[s+n, c], [c, s+n]], c = s exp(-1/r^2) (h = 1),
    // L11 = sqrt(s+n), L21 = c/L11, L22 = sqrt(s+n - L21^2); the normals
    // from the Lehmer recurrence x' = 397204094 x mod (2^31-1), written out
    // here, two uniforms per draw, sqrt(-2 ln u1) cos(2 pi u2).
    var e: Env = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer e.arena.deinit();
    try env002(&e);
    _ = try e.run("proc sim2d data=one2 outsim=b noprint; coord xc=x yc=y; sim numreal=1 seed=4321 scale=2 range=3 form=gauss nugget=0.1; grid x=0 1 y=0; run;");
    var x: u64 = 4321;
    var u: [4]f64 = undefined;
    for (&u) |*v| {
        x = (397204094 * x) % 2147483647;
        v.* = @as(f64, @floatFromInt(x)) / 2147483647.0;
    }
    const e1 = @sqrt(-2 * @log(u[0])) * @cos(2 * std.math.pi * u[1]);
    const e2 = @sqrt(-2 * @log(u[2])) * @cos(2 * std.math.pi * u[3]);
    const l11 = @sqrt(2.1);
    const l21 = 2 * @exp(-1.0 / 9.0) / l11;
    const l22 = @sqrt(2.1 - l21 * l21);
    const o = e.lib.find("b").?;
    const sv = col(o, "SVALUE");
    try expect(close(l11 * e1, o.rows.items[0][sv].num));
    try expect(close(l21 * e1 + l22 * e2, o.rows.items[1][sv].num));
    // SAS 9.4 hex16. 3FAAF6E19AA8CD5D / 3FE0322623B2C032.
    try expect(close(0.05266480458195, o.rows.items[0][sv].num));
    try expect(close(0.50612170193018, o.rows.items[1][sv].num));
    // SAS 9.4 run: DATA= present -> VARNAME kept (blank), label Conditional.
    try expect(std.mem.eql(u8, o.rows.items[0][col(o, "VARNAME")].str, ""));
    try expect(std.mem.eql(u8, o.label.?, "PROC SIM2D OUTSIM=Data Set: Conditional"));
}

test "STAT-SIM2D-002 unconditional without DATA= against SAS" {
    var e: Env = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer e.arena.deinit();
    try env002(&e);
    // _LAST_ (four) exists and is ignored: SAS 9.4 run, no VARNAME column.
    const out = try e.run("proc sim2d outsim=a; sim numreal=2 seed=4321 scale=2 range=3 form=gauss; mean 1; grid x=0 to 2 y=0 1; run;");
    try expect(has(out, "Simulation: SIM1\n\n        Simulation Information\n\nSimulation Grid Points                6\nType                      Unconditional\n"));
    try expect(!has(out, "Observations"));
    const o = e.lib.find("a").?;
    try expectEqual(@as(usize, 5), o.columns.items.len);
    try expect(o.indexOf("VARNAME") == null);
    try expect(std.mem.eql(u8, o.label.?, "PROC SIM2D OUTSIM=Data Set:Unconditional"));
    try expectEqual(@as(usize, 4), o.columns.items[0].len);
    const want = [_]f64{ 1.05139558663334, 1.43005260541221, 1.06310519339455, 0.93943184405462, 0.57859297495886, -0.039973193028, 0.45385241628161, 0.95530948143405, 0.58587054307572, 1.00708909255316, 0.58136547089279, 1.03499519133177 };
    try expectEqual(want.len, o.rows.items.len);
    for (want, o.rows.items) |w, row| try expect(close(w, row[4].num));
}

test "STAT-SIM2D-002 all-missing VAR= is unconditional with a WARNING" {
    var e: Env = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer e.arena.deinit();
    try env002(&e);
    const out = try e.run("proc sim2d data=three outsim=c; coord xc=x yc=y; sim var=z numreal=1 seed=4321 scale=2 range=3 form=gauss; mean 1; grid x=0 1 y=0; run;");
    try expect(has(out, "Simulation: SIM1, Dependent Variable: z\n\nNumber of Observations Read           2\nNumber of Observations Used           0\n"));
    try expect(has(out, "Type                      Unconditional\n"));
    try expectEqual(@as(usize, 1), e.countMsg("Variable z has no nonmissing value. Simulation for this variable will be unconditional."));
    try expectEqual(@as(usize, 0), e.countMsg("missing value(s)."));
    const o = e.lib.find("c").?;
    try expect(std.mem.eql(u8, o.rows.items[0][col(o, "VARNAME")].str, ""));
    try expect(close(1.05139558663334, o.rows.items[0][col(o, "SVALUE")].num));
    try expect(close(1.43005260541221, o.rows.items[1][col(o, "SVALUE")].num));
    // All missing inside a BY group stays a loud gap (not verified).
    var e2: Env = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer e2.arena.deinit();
    try env002(&e2);
    diag.resetGap();
    try put(e2.arena.allocator(), &e2.lib, "fourm", &.{ "g", "x", "y", "z" }, &.{
        &.{ num(1), num(0), num(0), num(1) },
        &.{ num(2), num(1), num(4), num(nan) },
    });
    if (e2.run("proc sim2d data=fourm noprint; by g; coord xc=x yc=y; sim var=z numreal=1 seed=1 scale=2 range=3 form=gauss; grid x=0 y=0; run;")) |_| {
        return error.TestUnexpectedResult;
    } else |_| try expect(diag.gapHit());
}

test "STAT-SIM2D-002 labelled multiple SIMULATE, own streams, BY order, OUTSIM lengths" {
    var e: Env = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer e.arena.deinit();
    try env002(&e);
    const out = try e.run("proc sim2d data=one2 outsim=d; coord xc=x yc=y; first: sim var=z numreal=2 seed=4321 scale=2 range=3 form=gauss; mean 1; longerlabel: sim numreal=1 seed=99 scale=1 range=2 form=gau; grid x=0 1 y=0 1; run;");
    try expect(has(out, "Simulation: first, Dependent Variable: z\n"));
    try expect(has(out, "\n  Simulation Information for first\n"));
    try expect(has(out, "\nCovariance Model Information for first\n"));
    try expect(has(out, "The SIM2D Procedure\nSimulation: longerlabel\n\nSimulation Information for longerlabel\n"));
    const o = e.lib.find("d").?;
    try expectEqual(@as(usize, 11), o.columns.items[col(o, "LABEL")].len);
    try expectEqual(@as(usize, 8), o.columns.items[col(o, "VARNAME")].len);
    const want = [_]f64{ 1, 1.31194262487014, 1.4642394479007, 1.34664555505324, 1, 0.41105831424824, 1.37454257106024, 1.12986508552279, 1.48261910328973, 0.87877372621555, 2.18052459245042, 1.29169364043267 };
    try expectEqual(want.len, o.rows.items.len);
    const sv = col(o, "SVALUE");
    for (want, o.rows.items) |w, row| try expect(close(w, row[sv].num));
    try expect(std.mem.eql(u8, o.rows.items[8][col(o, "LABEL")].str, "longerlabel"));
    try expect(std.mem.eql(u8, o.rows.items[8][col(o, "VARNAME")].str, ""));
    try expect(std.mem.eql(u8, o.rows.items[0][col(o, "VARNAME")].str, "z"));

    // BY groups outer, SIMULATE inner; each stream continues across groups.
    _ = try e.run("proc sim2d data=four outsim=f noprint; by g; coord xc=x yc=y; sim var=z numreal=1 seed=777 scale=2 range=3 form=gauss; sim numreal=1 seed=55 scale=1 range=2 form=gau; mean 2; grid x=0 1 y=0; run;");
    const f = e.lib.find("f").?;
    const fw = [_]f64{ 1, 1.16943473189129, 0.85290588610091, 1.09736353199602, 3.35279854098488, 3.71718082163747, 1.68043843070969, 1.76595113824541 };
    const fl = [_][]const u8{ "SIM1", "SIM1", "SIM2", "SIM2", "SIM1", "SIM1", "SIM2", "SIM2" };
    try expectEqual(fw.len, f.rows.items.len);
    for (fw, fl, f.rows.items) |w, lb, row| {
        try expect(close(w, row[col(f, "SVALUE")].num));
        try expect(std.mem.eql(u8, lb, row[col(f, "LABEL")].str));
    }

    // Duplicate labels allowed; VARNAME length = longest VAR= name; LABEL 2.
    _ = try e.run("proc sim2d data=one2 outsim=j noprint; coord xc=x yc=y; aa: sim var=z numreal=1 seed=4321 scale=2 range=3 form=gauss; aa: sim var=zlongername numreal=1 seed=4321 scale=2 range=3 form=gauss; grid x=0 y=0; run;");
    const j = e.lib.find("j").?;
    try expectEqual(@as(usize, 2), j.columns.items[col(j, "LABEL")].len);
    try expectEqual(@as(usize, 11), j.columns.items[col(j, "VARNAME")].len);
    try expect(close(1, j.rows.items[0][col(j, "SVALUE")].num));
    try expect(close(2, j.rows.items[1][col(j, "SVALUE")].num));
    // Default label is SIM<position> even after a labelled statement.
    const sp = try e.parse("proc sim2d data=one2; coord xc=x yc=y; s1: sim var=z numreal=1 seed=1 scale=2 range=3 form=gauss; sim numreal=1 seed=1 scale=2 range=3 form=gauss; grid x=0 y=0; run;");
    try expect(std.mem.eql(u8, sp.sims[1].label, "SIM2") and sp.sims[1].var_col == null);
}

// STAT-SIM2D-003: one batched SAS 9.4 run (invented points, hex16. dumps of
// GXC / GYC / SVALUE): unconditional, numreal=1 seed=12345 scale=1 range=2
// nugget=0.1, gd3 = (1,1),(2,3),(0.5,4); gd2 = (2,8),(3,5); gdm = gd3 with
// the second x missing; gdup = (1,1),(2,2),(1,1). Coordinates bit-exact,
// SVALUE 1e-12 relative (the 001/002 convention).
const G3 = struct { grid: []const u8, want: []const [3]u64 };
const sim2d003_cases = [_]G3{
    // Second batched SAS 9.4 run (same model and seed): NPTS= corners;
    // gsame = (2,2),(2,2).
    .{ .grid = "griddata=gd3 xc=gx yc=gy npts=5", .want = &.{ .{ 0x3FF0000000000000, 0x3FF0000000000000, 0xBFA714874E9E4CE0 }, .{ 0x4000000000000000, 0x4008000000000000, 0xBFBCECEB28E6A506 }, .{ 0x3FE0000000000000, 0x4010000000000000, 0xBFD1DAA58345D5BC }, } },
    .{ .grid = "x=1,2,3 y=1,2,3 npts=5", .want = &.{ .{ 0x3FF0000000000000, 0x3FF0000000000000, 0xBFA714874E9E4CE0 }, .{ 0x3FF0000000000000, 0x4000000000000000, 0xBFBB212D70F82192 }, .{ 0x3FF0000000000000, 0x4008000000000000, 0xBFD05219332B01C4 }, .{ 0x4000000000000000, 0x3FF0000000000000, 0xBFC8D028F615A485 }, .{ 0x4000000000000000, 0x4000000000000000, 0xBFC34678C3B17B4A }, .{ 0x4000000000000000, 0x4008000000000000, 0x3FBBCE34AFB95A0A }, .{ 0x4008000000000000, 0x3FF0000000000000, 0xBFF34C8053499AFE }, .{ 0x4008000000000000, 0x4000000000000000, 0xBFC1BAAEEC90AF72 }, .{ 0x4008000000000000, 0x4008000000000000, 0x3FE1609CAF8CCD3E }, } },
    .{ .grid = "x=1,1 y=2,2 npts=4", .want = &.{ .{ 0x3FF0000000000000, 0x4000000000000000, 0xBFA714874E9E4CE0 }, } },
    .{ .grid = "x=1,1 y=2,2 npts=all", .want = &.{ .{ 0x3FF0000000000000, 0x4000000000000000, 0xBFA714874E9E4CE0 }, } },
    .{ .grid = "x=1,1,2 y=1,2 npts=all", .want = &.{ .{ 0x3FF0000000000000, 0x3FF0000000000000, 0xBFA714874E9E4CE0 }, .{ 0x3FF0000000000000, 0x4000000000000000, 0xBFBB212D70F82192 }, .{ 0x4000000000000000, 0x3FF0000000000000, 0xBFCC01870B8A00F4 }, .{ 0x4000000000000000, 0x4000000000000000, 0xBFD3CDD369A6844A }, } },
    .{ .grid = "griddata=gdm xc=gx yc=gy npts=5", .want = &.{ .{ 0x3FE0000000000000, 0x3FF0000000000000, 0xBFA714874E9E4CE0 }, .{ 0x3FE4000000000000, 0x3FFC000000000000, 0xBFB9A68DDBE77058 }, .{ 0x3FE8000000000000, 0x4004000000000000, 0xBFCEA90DB3CD38A5 }, .{ 0x3FEC000000000000, 0x400A000000000000, 0xBFD6561F551F5DEC }, .{ 0x3FF0000000000000, 0x4010000000000000, 0xBFCF9FEE7B205E87 }, } },
    .{ .grid = "griddata=gsame xc=gx yc=gy npts=3", .want = &.{ .{ 0x4000000000000000, 0x4000000000000000, 0xBFA714874E9E4CE0 }, } },
    .{ .grid = "x=5 y=3 npts=4", .want = &.{ .{ 0x4014000000000000, 0x4008000000000000, 0xBFA714874E9E4CE0 }, } },
    .{ .grid = "x=1,2,2 y=1,2,2 npts=all", .want = &.{ .{ 0x3FF0000000000000, 0x3FF0000000000000, 0xBFA714874E9E4CE0 }, .{ 0x4000000000000000, 0x4000000000000000, 0xBFBCC2741147E020 }, } },
        .{ .grid = "x=2,3 y=8,5 npts=8", .want = &.{ .{ 0x4000000000000000, 0x4014000000000000, 0xBFA714874E9E4CE0 }, .{ 0x4001249249249249, 0x4015B6DB6DB6DB6E, 0xBFB77DF1EDED655E }, .{ 0x4002492492492492, 0x40176DB6DB6DB6DB, 0xBFCAB217987BA1C6 }, .{ 0x40036DB6DB6DB6DB, 0x4019249249249249, 0xBFD36C3B04AB3690 }, .{ 0x4004924924924924, 0x401ADB6DB6DB6DB7, 0xBFCFA2F93384C700 }, .{ 0x4005B6DB6DB6DB6E, 0x401C924924924924, 0x3F8E591BB8EF0B80 }, .{ 0x4006DB6DB6DB6DB7, 0x401E492492492492, 0xBFE7DCBFA30EC3CC }, .{ 0x4008000000000000, 0x4020000000000000, 0xBFC1AD22E2811950 }, } },
        .{ .grid = "x=1 to 4 y=0,5,7,10 npts=all", .want = &.{ .{ 0x3FF0000000000000, 0x0000000000000000, 0xBFA714874E9E4CE0 }, .{ 0x4000000000000000, 0x4014000000000000, 0xBFBADCB22BF51436 }, .{ 0x4008000000000000, 0x401C000000000000, 0xBFD18734F0351B18 }, .{ 0x4010000000000000, 0x4024000000000000, 0xBFD023AB2F2FED08 }, } },
        .{ .grid = "x=1,2,3 y=1,2 npts=all", .want = &.{ .{ 0x3FF0000000000000, 0x3FF0000000000000, 0xBFA714874E9E4CE0 }, .{ 0x3FF0000000000000, 0x4000000000000000, 0xBFBB212D70F82192 }, .{ 0x4000000000000000, 0x3FF0000000000000, 0xBFCC01870B8A00F4 }, .{ 0x4000000000000000, 0x4000000000000000, 0xBFD3CDD369A6844A }, .{ 0x4008000000000000, 0x3FF0000000000000, 0xBFC5F9AC6E16D3DD }, .{ 0x4008000000000000, 0x4000000000000000, 0x3FA8EB462EF7D08C }, } },
        .{ .grid = "x=1,2 y=1,2 npts=all", .want = &.{ .{ 0x3FF0000000000000, 0x3FF0000000000000, 0xBFA714874E9E4CE0 }, .{ 0x4000000000000000, 0x4000000000000000, 0xBFBCC2741147E020 }, } },
        .{ .grid = "x=1,2 y=1,2 npts=2", .want = &.{ .{ 0x3FF0000000000000, 0x3FF0000000000000, 0xBFA714874E9E4CE0 }, .{ 0x4000000000000000, 0x4000000000000000, 0xBFBCC2741147E020 }, } },
        .{ .grid = "x=1,2,3 y=1,2 npts=4", .want = &.{ .{ 0x3FF0000000000000, 0x3FF0000000000000, 0xBFA714874E9E4CE0 }, .{ 0x3FF0000000000000, 0x4000000000000000, 0xBFBB212D70F82192 }, .{ 0x4000000000000000, 0x3FF0000000000000, 0xBFCC01870B8A00F4 }, .{ 0x4000000000000000, 0x4000000000000000, 0xBFD3CDD369A6844A }, .{ 0x4008000000000000, 0x3FF0000000000000, 0xBFC5F9AC6E16D3DD }, .{ 0x4008000000000000, 0x4000000000000000, 0x3FA8EB462EF7D08C }, } },
        .{ .grid = "griddata=gd3 xc=gx yc=gy", .want = &.{ .{ 0x3FF0000000000000, 0x3FF0000000000000, 0xBFA714874E9E4CE0 }, .{ 0x4000000000000000, 0x4008000000000000, 0xBFBCECEB28E6A506 }, .{ 0x3FE0000000000000, 0x4010000000000000, 0xBFD1DAA58345D5BC }, } },
        .{ .grid = "gdata=gd2 xcoord=gx ycoord=gy npts=5", .want = &.{ .{ 0x4000000000000000, 0x4014000000000000, 0xBFA714874E9E4CE0 }, .{ 0x4002000000000000, 0x4017000000000000, 0xBFB9DA8FC2CC7EF0 }, .{ 0x4004000000000000, 0x401A000000000000, 0xBFCEF241F7D9259C }, .{ 0x4006000000000000, 0x401D000000000000, 0xBFD68098445AFC2E }, .{ 0x4008000000000000, 0x4020000000000000, 0xBFCF258A51D67188 }, } },
        .{ .grid = "griddata=gd2 xc=gx yc=gy npts=all", .want = &.{ .{ 0x4000000000000000, 0x4020000000000000, 0xBFA714874E9E4CE0 }, .{ 0x4008000000000000, 0x4014000000000000, 0xBFBBA1F530792568 }, } },
        .{ .grid = "griddata=gd2 xc=gx yc=gy", .want = &.{ .{ 0x4000000000000000, 0x4020000000000000, 0xBFA714874E9E4CE0 }, .{ 0x4008000000000000, 0x4014000000000000, 0xBFBBA1F530792568 }, } },
        .{ .grid = "griddata=gdm xc=gx yc=gy", .want = &.{ .{ 0x3FF0000000000000, 0x3FF0000000000000, 0xBFA714874E9E4CE0 }, .{ 0x3FE0000000000000, 0x4010000000000000, 0xBFBBC6AF9B3AED45 }, } },
        .{ .grid = "griddata=gdup xc=gx yc=gy", .want = &.{ .{ 0x3FF0000000000000, 0x3FF0000000000000, 0xBFA714874E9E4CE0 }, .{ 0x4000000000000000, 0x4000000000000000, 0xBFBCC2741147E020 }, } },
        .{ .grid = "x=2,2 y=1,3 npts=all", .want = &.{ .{ 0x4000000000000000, 0x3FF0000000000000, 0xBFA714874E9E4CE0 }, .{ 0x4000000000000000, 0x4008000000000000, 0xBFBD28F033E76EEB }, } },
        .{ .grid = "x=2,2 y=1,3 npts=3", .want = &.{ .{ 0x4000000000000000, 0x3FF0000000000000, 0xBFA714874E9E4CE0 }, .{ 0x4000000000000000, 0x4000000000000000, 0xBFBB212D70F82192 }, .{ 0x4000000000000000, 0x4008000000000000, 0xBFD05219332B01C4 }, } },
        .{ .grid = "x=2,3 y=8,5 npts=3 / label=('a' 'b')", .want = &.{ .{ 0x4000000000000000, 0x4014000000000000, 0xBFA714874E9E4CE0 }, .{ 0x4004000000000000, 0x401A000000000000, 0xBFBD11ACB94F1F3E }, .{ 0x4008000000000000, 0x4020000000000000, 0xBFD1A095C2C79CBE }, } },
        .{ .grid = "x=2,3 y=8,5 npts=3 / label(all)=('a' 'b' 'c' 'd')", .want = &.{ .{ 0x4000000000000000, 0x4014000000000000, 0xBFA714874E9E4CE0 }, .{ 0x4004000000000000, 0x401A000000000000, 0xBFBD11ACB94F1F3E }, .{ 0x4008000000000000, 0x4020000000000000, 0xBFD1A095C2C79CBE }, } },
        .{ .grid = "x=3,2 y=5,8 npts=4", .want = &.{ .{ 0x4000000000000000, 0x4014000000000000, 0xBFA714874E9E4CE0 }, .{ 0x4002AAAAAAAAAAAB, 0x4018000000000000, 0xBFBB69F17DA115D7 }, .{ 0x4005555555555555, 0x401C000000000000, 0xBFD0819F71BC7A10 }, .{ 0x4008000000000000, 0x4020000000000000, 0xBFD72E0173EED376 }, } },
        .{ .grid = "x=5 y=3 to 9", .want = &.{ .{ 0x4014000000000000, 0x4008000000000000, 0xBFA714874E9E4CE0 }, .{ 0x4014000000000000, 0x4010000000000000, 0xBFBB212D70F82192 }, .{ 0x4014000000000000, 0x4014000000000000, 0xBFD05219332B01C4 }, .{ 0x4014000000000000, 0x4018000000000000, 0xBFD7257AD50BB497 }, .{ 0x4014000000000000, 0x401C000000000000, 0xBFCA59E74BD9E62A }, .{ 0x4014000000000000, 0x4020000000000000, 0x3FD1ADEDE5E43633 }, .{ 0x4014000000000000, 0x4022000000000000, 0xBFE76BC4C6DC750F }, } },
        .{ .grid = "x=5 y=3 npts=all", .want = &.{ .{ 0x4014000000000000, 0x4008000000000000, 0xBFA714874E9E4CE0 }, } },
};

fn bits(v: u64) f64 {
    return @bitCast(v);
}

fn sim2d003Env(e: *Env) !void {
    const a = e.arena.allocator();
    try put(a, &e.lib, "gd3", &.{ "gx", "gy" }, &.{ &.{ num(1), num(1) }, &.{ num(2), num(3) }, &.{ num(0.5), num(4) } });
    try put(a, &e.lib, "gd2", &.{ "gx", "gy" }, &.{ &.{ num(2), num(8) }, &.{ num(3), num(5) } });
    try put(a, &e.lib, "gdm", &.{ "gx", "gy" }, &.{ &.{ num(1), num(1) }, &.{ num(nan), num(3) }, &.{ num(0.5), num(4) } });
    try put(a, &e.lib, "gdup", &.{ "gx", "gy" }, &.{ &.{ num(1), num(1) }, &.{ num(2), num(2) }, &.{ num(1), num(1) } });
    try put(a, &e.lib, "gsame", &.{ "gx", "gy" }, &.{ &.{ num(2), num(2) }, &.{ num(2), num(2) } });
    try put(a, &e.lib, "gall", &.{ "gx", "gy" }, &.{ &.{ num(nan), num(1) }, &.{ num(2), num(nan) } });
}

fn expectGrid(e: *Env, src: []const u8, want: []const [3]u64) !void {
    _ = try e.run(src);
    const o = e.lib.find("o").?;
    try expectEqual(want.len, o.rows.items.len);
    const cx_ = o.indexOf("gxc").?;
    const cy = o.indexOf("gyc").?;
    const cv = o.indexOf("svalue").?;
    for (want, o.rows.items) |w, row| {
        try expectEqual(bits(w[0]), row[cx_].num);
        try expectEqual(bits(w[1]), row[cy].num);
        try expect(close(bits(w[2]), row[cv].num));
    }
}

test "STAT-SIM2D-003 GRID NPTS= / GRIDDATA= / LABEL= points against SAS" {
    for (sim2d003_cases) |c| {
        var e: Env = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
        defer e.arena.deinit();
        try e.init();
        try sim2d003Env(&e);
        diag.resetGap();
        const src = try std.fmt.allocPrint(e.arena.allocator(), "proc sim2d outsim=o noprint; simulate numreal=1 seed=12345 scale=1 range=2 form=gauss nugget=0.1; grid {s}; run;", .{c.grid});
        try expectGrid(&e, src, c.want);
        try expect(!diag.gapHit());
        // SAS 9.4 run: one WARNING for the skipped gdm row.
        try expectEqual(@as(usize, if (has(c.grid, "gdm")) 1 else 0), e.countMsg("GRID statement contains 1 missing value(s). Corresponding grid point(s) will be skipped."));
    }
    // SAS 9.4 run: PLOT= is accepted as an alias of PLOTS=.
    var e: Env = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer e.arena.deinit();
    try e.init();
    try expectGrid(&e, "proc sim2d outsim=o plot=none noprint; simulate numreal=1 seed=12345 scale=1 range=2 form=gauss; grid x=1 y=1; run;", &.{.{ 0x3FF0000000000000, 0x3FF0000000000000, 0xBFA6018F98B04BB5 }});
}

test "STAT-SIM2D-003 GRID user errors and loud gaps" {
    const sim = "proc sim2d outsim=o; simulate numreal=1 seed=1 scale=1 range=2 form=gau; grid ";
    // SAS 9.4 runs: each of these stops the step with an ERROR.
    const errs = [_]struct { g: []const u8, msg: []const u8 }{
        .{ .g = "x=1,2 y=1,2 npts=1", .msg = "The parameter value 1 is less than the minimum allowed value of 2." },
        .{ .g = "x=1,2 y=1,2 npts=0", .msg = "The parameter value 0 is less than the minimum allowed value of 2." },
        .{ .g = "x=1,2 y=1,2 npts=2.5", .msg = "integer constant or ALL" },
        .{ .g = "griddata=gd3 xc=(gx) yc=(gy)", .msg = "expects a variable name" },
        .{ .g = "griddata=gd3", .msg = "requires both XC= and YC=" },
        .{ .g = "griddata=gd2 xc=gx yc=gy x=1,2 y=1,2", .msg = "cannot be combined" },
        .{ .g = "griddata=nope xc=gx yc=gy", .msg = "not found" },
        .{ .g = "x=1 y=1 xc=gx", .msg = "require GRIDDATA=" },
        // SAS 9.4 run: WARNING "... contains 2 missing value(s) ..." then this ERROR.
        .{ .g = "griddata=gall xc=gx yc=gy", .msg = "No nonmissing values for the XC and/or YC variable(s) in the GDATA= data set." },
    };
    for (errs) |c| {
        var e: Env = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
        defer e.arena.deinit();
        try e.init();
        try sim2d003Env(&e);
        diag.resetGap();
        const src = try std.fmt.allocPrint(e.arena.allocator(), "{s}{s}; run;", .{ sim, c.g });
        try std.testing.expectError(error.ParseError, e.parse(src));
        try expect(has(e.lastMsg(.err), c.msg));
        try expect(!diag.gapHit());
    }
    // Unverified corners and RESTORE (needs PROC VARIOGRAM STORE,
    // STAT-VARIOGRAM-013) stay loud D-009 gaps.
    const gaps = [_][]const u8{
        "x=1,2,2 y=1,2,2 npts=5; run;",
        "griddata=gdup xc=gx yc=gy npts=3; run;",
        "griddata=gd2(where=(gx>2)) xc=gx yc=gy; run;",
        "x=1 y=1; restore in=st; run;",
        "x=1 y=1 / label=('a'); restore in=st / info; run;",
    };
    for (gaps) |g| {
        var e: Env = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
        defer e.arena.deinit();
        try e.init();
        try sim2d003Env(&e);
        diag.resetGap();
        const src = try std.fmt.allocPrint(e.arena.allocator(), "{s}{s}", .{ sim, g });
        try std.testing.expectError(error.ParseError, e.parse(src));
        try expect(diag.gapHit());
    }
}

/// Sample mean, variance and covariance of SVALUE at grid points p and q.
fn moments(o: *Dataset, npts: usize, p: usize, q: usize) [4]f64 {
    const cv = o.indexOf("svalue").?;
    const n = o.rows.items.len / npts;
    var sp: f64 = 0;
    var sq: f64 = 0;
    for (0..n) |r| {
        sp += o.rows.items[r * npts + p][cv].num;
        sq += o.rows.items[r * npts + q][cv].num;
    }
    const nf: f64 = @floatFromInt(n);
    const mp = sp / nf;
    const mq = sq / nf;
    var vp: f64 = 0;
    var cpq: f64 = 0;
    for (0..n) |r| {
        const a = o.rows.items[r * npts + p][cv].num - mp;
        const b = o.rows.items[r * npts + q][cv].num - mq;
        vp += a * a;
        cpq += a * b;
    }
    return .{ mp, vp / (nf - 1), cpq / (nf - 1), mq };
}

test "STAT-SIM2D-003 simulated moments on NPTS= / GRIDDATA= grids and fixed-seed reproducibility" {
    // Analytic targets (Gaussian model, p.9328 simple kriging): unconditional
    // N(mu, C) with C(h) = s exp(-h^2/r^2) + nugget at h = 0; conditional on
    // one datum z0 at the origin: mean mu + c(h)/C0 (z0 - mu), variance
    // C0 - c(h)^2/C0. Bounds: 4.5 standard errors for n = 4000 realizations
    // (SE mean = sqrt(var/n), SE var ~ var sqrt(2/n), SE cov ~ sqrt((v^2 + c^2)/n)).
    const n: f64 = 4000;
    const k = 4.5;
    {
        var e: Env = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
        defer e.arena.deinit();
        try e.init();
        const src = "proc sim2d outsim=o noprint; simulate numreal=4000 seed=777 scale=2 range=1 nugget=0.5 form=gauss; mean 3; grid x=0,1 y=0,0 npts=3; run;";
        _ = try e.run(src);
        const o = e.lib.find("o").?;
        try expectEqual(@as(usize, 12000), o.rows.items.len);
        const v: f64 = 2.5;
        for ([_][2]usize{ .{ 0, 1 }, .{ 0, 2 } }, [_]f64{ 2 * @exp(-0.25), 2 * @exp(-1.0) }) |pq, c| {
            const m = moments(o, 3, pq[0], pq[1]);
            try expect(@abs(m[0] - 3) <= k * @sqrt(v / n));
            try expect(@abs(m[1] - v) <= k * v * @sqrt(2 / n));
            try expect(@abs(m[2] - c) <= k * @sqrt((v * v + c * c) / n));
        }
        // Same SEED=, same grid: bit-identical realizations.
        const first = try e.arena.allocator().dupe([]const Value, o.rows.items);
        _ = try e.run(src);
        const again = e.lib.find("o").?;
        for (first, again.rows.items) |r1, r2| try expectEqual(r1[4].num, r2[4].num);
    }
    {
        var e: Env = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
        defer e.arena.deinit();
        try e.init();
        const a = e.arena.allocator();
        try put(a, &e.lib, "d1", &.{ "x", "y", "z" }, &.{&.{ num(0), num(0), num(5) }});
        try put(a, &e.lib, "gg", &.{ "gx", "gy" }, &.{ &.{ num(0.5), num(0) }, &.{ num(1), num(0) } });
        _ = try e.run("proc sim2d data=d1 outsim=o noprint; coordinates xc=x yc=y; simulate var=z numreal=4000 seed=4242 scale=2 range=1 form=gauss; mean 3; grid griddata=gg xc=gx yc=gy; run;");
        const o = e.lib.find("o").?;
        try expectEqual(@as(usize, 8000), o.rows.items.len);
        const c1: f64 = 2 * @exp(-0.25);
        const c2: f64 = 2 * @exp(-1.0);
        const mean = [2]f64{ 3 + c1 / 2 * 2, 3 + c2 / 2 * 2 };
        const vars = [2]f64{ 2 - c1 * c1 / 2, 2 - c2 * c2 / 2 };
        // Conditional covariance between the two grid points.
        const c12: f64 = 2 * @exp(-0.25) - c1 * c2 / 2;
        const m = moments(o, 2, 0, 1);
        try expect(@abs(m[0] - mean[0]) <= k * @sqrt(vars[0] / n));
        try expect(@abs(m[3] - mean[1]) <= k * @sqrt(vars[1] / n));
        try expect(@abs(m[1] - vars[0]) <= k * vars[0] * @sqrt(2 / n));
        try expect(@abs(m[2] - c12) <= k * @sqrt((vars[0] * vars[1] + c12 * c12) / n));
    }
}
