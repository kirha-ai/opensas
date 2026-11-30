//! STAT-VARIOGRAM-001 permanent tests: PROC VARIOGRAM options, statement
//! roles, defaults, missing-value rules, loud gaps, and the pair
//! distribution / semivariance kernels against hand mathematics. Data are
//! invented (D-011).
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const lex = @import("../lexer.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Value = @import("../value.zig").Value;
const Library = @import("../exec.zig").Library;
const vg = @import("variogram.zig");
const A = std.mem.Allocator;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const approx = std.testing.expectApproxEqAbs;
const nan = std.math.nan(f64);

fn num(v: f64) Value {
    return .{ .num = v };
}

fn put(a: A, lib: *Library, name: []const u8, cols: []const []const u8, rows: []const []const Value) !void {
    const ds = try a.create(Dataset);
    ds.* = Dataset.init(a, name);
    for (cols) |c| _ = try ds.addColumn(c, if (c[0] == '$') .char else .num);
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
        // The invented points of the SAS 9.4 reference run used for the
        // corpus fixtures (z missing in row 4, w missing in row 2).
        try put(a, &self.lib, "pts", &.{ "x", "y", "z", "w", "g" }, &.{
            &.{ num(0), num(0), num(1), num(5), num(1) },
            &.{ num(1), num(0), num(2), num(nan), num(1) },
            &.{ num(0), num(2), num(4), num(7), num(1) },
            &.{ num(3), num(1), num(nan), num(2), num(1) },
            &.{ num(2), num(2), num(3), num(1), num(2) },
            &.{ num(5), num(1), num(5), num(5), num(2) },
            &.{ num(4), num(4), num(6), num(3), num(2) },
        });
        try put(a, &self.lib, "badxy", &.{ "x", "y", "z" }, &.{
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
    fn parse(self: *Env, source: []const u8) !vg.Spec {
        return vg.parse(self.cx(), try self.toks(source));
    }
    fn run(self: *Env, source: []const u8) ![]const u8 {
        var out: std.ArrayList(u8) = .empty;
        try vg.run(self.cx(), &out, try self.toks(source));
        return out.items;
    }
    fn lastMessage(self: *Env) []const u8 {
        const l = self.diags.list.items;
        return if (l.len > 0) l[l.len - 1].message else "";
    }
};

fn has(hay: []const u8, needle: []const u8) bool {
    return std.mem.indexOf(u8, hay, needle) != null;
}

test "STAT-VARIOGRAM-001 defaults, aliases and explicit options" {
    var e: Env = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer e.arena.deinit();
    try e.init();
    const d = try e.parse("proc variogram data=pts; compute novariogram; coord xc=x yc=y; run;");
    try expectEqual(@as(usize, 10), d.nhc); // p.10769 printed: NHCLASSES=10
    try expect(d.lagd == null and d.maxlag == null and d.lagtol == null);
    try approx(@as(f64, 0.05), d.alpha, 0);
    try expect(!d.robust and !d.cl and !d.noprint);
    // Without VAR: every numeric variable not in COORDINATES (x, y excluded).
    try expectEqual(@as(usize, 3), d.var_cols.len);
    const s = try e.parse("proc variogram data=pts noprint idglobal idnum; compute lagdist=2 maxl=3 lagt=0.5 deps=1e-6 alpha=0.1 cl robust; coordinates xcoord=(x) ycoord=(y); var z; id w; by g; run;");
    try expect(s.noprint and s.idglobal and s.idnum and s.cl and s.robust);
    try approx(@as(f64, 2), s.lagd.?, 0);
    try expectEqual(@as(usize, 3), s.maxlag.?);
    try approx(@as(f64, 0.5), s.lagtol.?, 0);
    try approx(@as(f64, 0.1), s.alpha, 0);
    try expectEqual(@as(usize, 1), s.var_cols.len);
    try expect(s.id_col != null);
    try expectEqual(@as(usize, 1), s.by_cols.len);
    const t = try e.parse("proc variogram data=pts plots(only)=pairs(thr=3); compute novariogram nhc=4; coordinates x=x y=y; var z; run;");
    try expectEqual(@as(usize, 4), t.nhc);
    try approx(@as(f64, 3), t.threshold.?, 0);
    try expect(t.plots_requested);
    const n = try e.parse("proc variogram data=pts plots=none; compute novariogram; coordinates xc=x yc=y; var z; run;");
    try expect(n.plots_none and !n.plots_requested);
}

test "STAT-VARIOGRAM-001 user errors and documented conflicts" {
    var e: Env = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer e.arena.deinit();
    try e.init();
    const cases = [_][2][]const u8{
        .{ "proc variogram data=pts; coordinates xc=x yc=y; var z; run;", "COMPUTE statement is required" },
        .{ "proc variogram data=pts; compute novariogram; var z; run;", "COORDINATES statement is required" },
        .{ "proc variogram data=pts; compute novariogram; coordinates xc=x yc=y; coordinates xc=x yc=y; run;", "only one COORDINATES" },
        .{ "proc variogram data=pts; compute novariogram; coordinates xc=x; run;", "both XC= and YC=" },
        .{ "proc variogram data=pts; compute lagd=1; coordinates xc=x yc=y; var z; run;", "MAXLAG= must be specified for variogram calculation." },
        .{ "proc variogram data=pts; compute maxlag=2; coordinates xc=x yc=y; var z; run;", "LAGDISTANCE= must be specified" },
        .{ "proc variogram data=pts; compute lagd=0 maxlag=2; coordinates xc=x yc=y; run;", "LAGDISTANCE= must be positive" },
        .{ "proc variogram data=pts; compute lagd=1 maxlag=2 alpha=1; coordinates xc=x yc=y; run;", "ALPHA= must be between 0 and 1" },
        .{ "proc variogram data=pts; compute novariogram nhc=0; coordinates xc=x yc=y; run;", "positive integer" },
        .{ "proc variogram data=pts; compute novariogram; coordinates xc=x yc=y; var nosuch; run;", "variable nosuch not found" },
        .{ "proc variogram data=pts; compute novariogram; coordinates xc=x yc=y; id z w; run;", "exactly one variable" },
        .{ "proc variogram data=nosuch; compute novariogram; coordinates xc=x yc=y; run;", "not found" },
        .{ "proc variogram data=pts bogus; compute novariogram; coordinates xc=x yc=y; run;", "invalid statement or token bogus" },
        // VARIOGRAM has no FREQ or WEIGHT statement (ch.131 syntax): user errors.
        .{ "proc variogram data=pts; compute novariogram; coordinates xc=x yc=y; weight z; run;", "invalid statement or token weight" },
        .{ "proc variogram data=pts; compute novariogram; coordinates xc=x yc=y; freq z; run;", "invalid statement or token freq" },
    };
    for (cases) |c| {
        try std.testing.expectError(error.ParseError, e.parse(c[0]));
        if (!has(e.lastMessage(), c[1])) {
            std.debug.print("case {s}: got {s}\n", .{ c[0], e.lastMessage() });
            return error.TestUnexpectedResult;
        }
    }
    // Reference run (SAS 9.4): a missing coordinate is an error.
    try std.testing.expectError(error.ExecError, e.run("proc variogram data=badxy; compute novariogram; coordinates xc=x yc=y; var z; run;"));
    try expect(has(e.lastMessage(), "Missing values not allowed for coordinate variables."));
    // Reference run (SAS 9.4): LAGTOLERANCE= above LAGD/2 warns and resets.
    const s = try e.parse("proc variogram data=pts; compute lagd=1 maxlag=3 lagtol=0.6; coordinates xc=x yc=y; var z; run;");
    try approx(@as(f64, 0.5), s.lagtol.?, 0);
    try expect(has(e.lastMessage(), "LAGTOLERANCE value of 0.60 is greater than half the LAGDISTANCE value .5*1.00=0.50. LAGTOLERANCE is reset to .5*LAGDISTANCE=0.50"));
}

test "STAT-VARIOGRAM-001 valid but unimplemented features fail loudly" {
    var e: Env = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer e.arena.deinit();
    try e.init();
    const gaps = [_][2][]const u8{
        .{ "proc variogram data=pts outv=o; compute lagd=1 maxlag=2; coordinates xc=x yc=y; var z; run;", "STAT-VARIOGRAM-014" },
        .{ "proc variogram data=pts outpair=o; compute novariogram; coordinates xc=x yc=y; var z; run;", "STAT-VARIOGRAM-014" },
        .{ "proc variogram data=pts; compute lagd=1 maxlag=2 autocorr(assum=random); coordinates xc=x yc=y; var z; run;", "STAT-VARIOGRAM-012" },
        .{ "proc variogram data=pts; compute lagd=1 maxlag=2 ndir=3; coordinates xc=x yc=y; var z; run;", "STAT-VARIOGRAM-004" },
        .{ "proc variogram data=pts; compute lagd=1 maxlag=2; directions 0(22.5); coordinates xc=x yc=y; var z; run;", "STAT-VARIOGRAM-004" },
        .{ "proc variogram data=pts; compute lagd=1 maxlag=2; coordinates xc=x yc=y; model form=gau; var z; run;", "STAT-VARIOGRAM-003" },
        .{ "proc variogram data=pts; store out=s; compute lagd=1 maxlag=2; coordinates xc=x yc=y; var z; run;", "STAT-VARIOGRAM-013" },
        .{ "proc variogram data=pts; compute lagd=1 maxlag=2; coordinates xc=x yc=y; nloptions tech=nrridg; var z; run;", "STAT-VARIOGRAM-011" },
    };
    for (gaps) |c| {
        try std.testing.expectError(error.ParseError, e.run(c[0]));
        if (!has(e.lastMessage(), c[1])) {
            std.debug.print("case {s}: got {s}\n", .{ c[0], e.lastMessage() });
            return error.TestUnexpectedResult;
        }
    }
    try std.testing.expectError(error.ParseError, e.run("proc variogram data=pts; by g; compute lagd=1 maxlag=2; coordinates xc=x yc=y; run;"));
    try expect(has(e.lastMessage(), "more than one analysis variable"));
}

test "STAT-VARIOGRAM-001 kernels against hand mathematics" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // Unit right triangle (0,0),(1,0),(0,1): distances 1, 1, sqrt 2.
    const pts = [_]vg.Point{ .{ .x = 0, .y = 0, .z = 0 }, .{ .x = 1, .y = 0, .z = 1 }, .{ .x = 0, .y = 1, .z = 4 } };
    // hb = sqrt 2, NHC=2 -> h0 = sqrt2/2; d=1 -> floor(1/0.7071+0.5)=1;
    // d=sqrt2 -> floor(2.5)=2.
    const d = try vg.distribution(a, &pts, 2, 1e-10);
    try approx(std.math.sqrt2, d.hb, 1e-15);
    try expectEqual(@as(usize, 0), d.counts[0]);
    try expectEqual(@as(usize, 2), d.counts[1]);
    try expectEqual(@as(usize, 1), d.counts[2]);
    try expectEqual(@as(usize, 3), d.total);
    // LAGD=1 MAXLAG=1: lag 1 holds both unit pairs (diffs 1 and 4); the
    // sqrt2 pair is lag floor(1.914)=1 too -> diffs 1, 4, 3.
    const lags = try vg.semivariogram(a, &pts, 1, 1, null, 1e-10);
    try expectEqual(@as(usize, 3), lags[1].n);
    try approx(@as(f64, (1.0 + 16.0 + 9.0) / 6.0), lags[1].classical, 1e-15);
    try approx(@as(f64, (2.0 + std.math.sqrt2) / 3.0), lags[1].dist, 1e-15);
    const psi = (1.0 + 2.0 + @sqrt(3.0)) / 3.0;
    try approx(psi * psi * psi * psi / (2 * (0.457 + 0.494 / 3.0)), lags[1].robust, 1e-12);
    // LAGTOLERANCE=0.25 drops the sqrt2 pair (|1.414-1| >= 0.25).
    const tol = try vg.semivariogram(a, &pts, 1, 1, 0.25, 1e-10);
    try expectEqual(@as(usize, 2), tol[1].n);
    try approx(@as(f64, 17.0 / 4.0), tol[1].classical, 1e-15);
}
