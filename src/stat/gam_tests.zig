//! STAT-GAM-001 permanent tests: PROC GAM statement options and defaults, the
//! declaration rules (CLASS before MODEL, one MODEL, one FREQ, last BY), the
//! MODEL structure and option ranges, user errors versus loud gaps (asserted
//! through the captured diagnostics), and the Missing Values / FREQ / BY
//! observation selection. Data are invented (D-011). The 16 rows below are the
//! data set of a batched SAS 9.4 / STAT 15.4 probe (2026-11-28); every count
//! asserted below is that run's "Summary of Input Data Set" listing value and
//! every quoted message is that run's log text, never opensas output. Guide
//! pages are one-based physical PDF pages of the SAS/STAT 15.4 User's Guide.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const lex = @import("../lexer.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Library = @import("../exec.zig").Library;
const by = @import("by_groups.zig");
const gam = @import("gam.zig");
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

const nan = std.math.nan(f64);
// columns: 0 id, 1 y, 2 x, 3 z, 4 f, 5 u, 6 c (char).
const Row = struct { id: f64, y: f64, x: f64, z: f64, f: f64, u: f64, c: []const u8 };
const sample = [_]Row{
    .{ .id = 1, .y = 1.2, .x = 1, .z = 3, .f = 2, .u = 1, .c = "a" },
    .{ .id = 2, .y = 2.3, .x = 2, .z = 1, .f = 0, .u = nan, .c = "b" }, // FREQ 0; u is not a model variable
    .{ .id = 3, .y = nan, .x = 3, .z = 4, .f = 1, .u = 1, .c = "a" }, // missing response
    .{ .id = 4, .y = 3.1, .x = 4, .z = 1, .f = nan, .u = 1, .c = "b" }, // missing FREQ
    .{ .id = 5, .y = 2.2, .x = nan, .z = 5, .f = 1, .u = 1, .c = "a" }, // missing PARAM variable
    .{ .id = 6, .y = 4.0, .x = 6, .z = 9, .f = 2.7, .u = 1, .c = "b" }, // FREQ truncated to 2
    .{ .id = 7, .y = 3.3, .x = 7, .z = nan, .f = 1, .u = 1, .c = "a" }, // missing smoothing variable
    .{ .id = 8, .y = 5.1, .x = 8, .z = 2, .f = 1, .u = 1, .c = "b" },
    .{ .id = 9, .y = 4.4, .x = 9, .z = 6, .f = 1, .u = 1, .c = "a" },
    .{ .id = 10, .y = 6.0, .x = 10, .z = 5, .f = -1, .u = 1, .c = "b" }, // negative FREQ
    .{ .id = 11, .y = 5.5, .x = 11, .z = 3, .f = 1, .u = 1, .c = "a" },
    .{ .id = 12, .y = 6.9, .x = 12, .z = 8, .f = 1, .u = 1, .c = "b" },
    .{ .id = 13, .y = 6.1, .x = 13, .z = 7, .f = 1, .u = 1, .c = "a" },
    .{ .id = 14, .y = 7.7, .x = 14, .z = 2, .f = 1, .u = 1, .c = "b" },
    .{ .id = 15, .y = 7.0, .x = 15, .z = 6, .f = 1, .u = 1, .c = "a" },
    .{ .id = 16, .y = 8.4, .x = 16, .z = 4, .f = 1, .u = 1, .c = "b" },
};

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
        for ([_][]const u8{ "id", "y", "x", "z", "f", "u" }) |n| _ = try ds.addColumn(n, .num);
        _ = try ds.addColumn("c", .char);
        for (sample) |r| try ds.appendRow(&.{ .{ .num = r.id }, .{ .num = r.y }, .{ .num = r.x }, .{ .num = r.z }, .{ .num = r.f }, .{ .num = r.u }, .{ .str = r.c } });
        try self.lib.put("a", ds);
    }
    fn cx(self: *Env) proc.ProcCtx {
        return .{ .arena = self.arena.allocator(), .lib = &self.lib, .diags = &self.diags };
    }
    fn parse(self: *Env, source: []const u8) !gam.Spec {
        self.diags = diag.Diagnostics.init(self.arena.allocator());
        diag.resetGap();
        return gam.parse(self.cx(), try lex.tokenize(self.arena.allocator(), source, &self.diags));
    }
    fn hasMessage(self: *Env, text: []const u8) bool {
        for (self.diags.list.items) |m| if (std.mem.indexOf(u8, m.message, text) != null) return true;
        return false;
    }
    /// A parse that must fail with `text` in an ERROR; `gap` = D-009 rc 2.
    fn fails(self: *Env, source: []const u8, gap: bool, text: []const u8) !void {
        if (self.parse(source)) |_| return error.TestExpectedError else |_| {}
        try expect(self.diags.hasErrors());
        try expectEqual(gap, diag.gapHit());
        try expect(self.hasMessage(text));
    }
    /// A run that must end in an error (gap or user error) printing nothing.
    fn runFails(self: *Env, source: []const u8, gap: bool, text: []const u8) !void {
        self.diags = diag.Diagnostics.init(self.arena.allocator());
        diag.resetGap();
        var out: std.ArrayList(u8) = .empty;
        if (gam.run(self.cx(), &out, try lex.tokenize(self.arena.allocator(), source, &self.diags))) |_| return error.TestExpectedError else |_| {}
        try expectEqual(gap, diag.gapHit());
        try expectEqual(@as(usize, 0), out.items.len);
        try expect(self.hasMessage(text));
    }
    fn counts(self: *Env, source: []const u8) !gam.Counts {
        const s = try self.parse(source);
        const cols = try s.modelColumns(self.arena.allocator());
        return gam.select(cols, s.freq, s.input.ds.rows.items);
    }
};

fn env() !Env {
    var e: Env = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    try e.init();
    return e;
}

test "STAT-GAM-001 PROC GAM statement defaults and explicit options" {
    var e = try env();
    defer e.arena.deinit();
    const d = try e.parse("proc gam data=a; model y = spline(z); run;");
    try expectEqual(gam.Order.formatted, d.order);
    try expect(!d.descending and d.plots == null and d.freq == null);
    // Model option defaults, pp.3302-3305.
    try expectEqual(@as(f64, 0.05), d.alpha);
    try expectEqual(gam.Anodev.refit, d.anodev);
    try expect(d.dist == null and !d.itprint and !d.method_gcv and d.offset == null);
    try expectEqual(@as(f64, 1e-8), d.epsilon);
    try expectEqual(@as(f64, 1e-8), d.epsscore);
    try expectEqual(@as(usize, 50), d.maxiter);
    try expectEqual(@as(usize, 100), d.maxitscore);
    try expectEqual(@as(usize, 1), d.smooths.len);
    try expect(d.smooths[0].df == null); // default DF=4 is applied by the fit
    // Explicit settings (SAS verified: ORDER=DATA DESCENDING is accepted).
    const s = try e.parse("proc gam data=a order=data descending plots(unpack)=components(commonaxes clm); model y(desc order=internal event='1') = param(x c) spline(z, df=3) loess(x) spline2(x, z, df=5) / alpha=0.1 anodev=norefit dist=pois epsilon=1e-6 epsscore=1e-5 itprint maxiter=20 maxitscore=30 method=gcv offset=u; run;");
    try expectEqual(gam.Order.data, s.order);
    try expect(s.descending and s.resp_descending);
    try expectEqual(gam.Order.internal, s.resp_order.?);
    try std.testing.expectEqualStrings("1", s.event.?);
    try expect(s.plots.?.unpack and s.plots.?.components and s.plots.?.commonaxes and s.plots.?.clm and !s.plots.?.additive);
    try expectEqual(@as(usize, 2), s.param_vars.len);
    try expectEqual(@as(usize, 3), s.smooths.len);
    try expectEqual(gam.SmoothKind.loess, s.smooths[1].kind);
    try expectEqual(@as(f64, 3), s.smooths[0].df.?);
    try expectEqual(@as(usize, 2), s.smooths[2].vars.len);
    try expectEqual(@as(f64, 5), s.smooths[2].df.?);
    try expectEqual(@as(f64, 0.1), s.alpha);
    try expectEqual(gam.Anodev.norefit, s.anodev);
    try expectEqual(gam.Dist.poisson, s.dist.?);
    try expect(s.itprint and s.method_gcv);
    try expectEqual(@as(usize, 20), s.maxiter);
    try expectEqual(@as(usize, 30), s.maxitscore);
    try expectEqual(@as(usize, 5), s.offset.?);
    // Aliases: PLOT, DESC, LINK=, the Table 48.5 short names.
    const b = try e.parse("proc gam desc plot=none; model y/x = param(x) / link=logi; run;");
    try expect(b.descending and b.plots.?.none);
    try expectEqual(gam.Dist.binomial, b.dist.?);
    try expectEqual(@as(usize, 2), b.trials.?);
    // Intercept-only model (p.3301): no effects.
    const io = try e.parse("proc gam data=a; model y = ; run;");
    try expect(io.param_vars.len == 0 and io.smooths.len == 0);
}

test "STAT-GAM-001 documented declaration rules and invalid input" {
    var e = try env();
    defer e.arena.deinit();
    // SAS 9.4 verified messages (probe 2026-11-28).
    try e.fails("proc gam data=a; model y = param(x) spline(z); class c; run;", false, "CLASS statement must precede the MODEL statement.");
    try e.fails("proc gam data=a; run;", false, "A MODEL statement is required.");
    try e.fails("proc gam data=a; model y = param(x); model y = spline(z); run;", false, "Only one MODEL statement is permitted.");
    try e.fails("proc gam data=a; model y = spline(z); freq f; freq f; run;", false, "Incorrect FREQ information.");
    try e.fails("proc gam data=a; model y = spline(z); freq c; run;", false, "Variable c in list does not match type prescribed for this list.");
    try e.fails("proc gam data=a; model y = param(x); freq nosuch; run;", false, "Variable NOSUCH not found.");
    try e.fails("proc gam data=a foo; model y = param(x); run;", false, "expecting one of the following: ;, (, DATA, DESC, DESCENDING, ORDER, PLOT, PLOTS.");
    try e.fails("proc gam data=a order=bogus; model y = param(x); run;", false, "expecting one of the following: DATA, FORMATTED, FREQ, INTERNAL.");
    try e.fails("proc gam data=nosuch; model y = param(x); run;", false, "File WORK.NOSUCH.DATA does not exist.");
    // Documented restrictions (guide pages), own wording.
    try e.fails("proc gam data=a; model y = spline(z, df=0); run;", false, "must be positive"); // p.3301
    try e.fails("proc gam data=a; model y = spline(c); run;", false, "Only continuous variables"); // p.3300
    try e.fails("proc gam data=a; class x; model y = spline(x); run;", false, "Only continuous variables");
    try e.fails("proc gam data=a; model y = loess(z); freq f; run;", false, "not available when a loess smoother"); // p.3300
    try e.fails("proc gam data=a; model y = param(x) / offset=x; run;", false, "OFFSET= variable cannot appear"); // p.3305
    try e.fails("proc gam data=a; model y = spline(z) / alpha=1; run;", false, "ALPHA=");
    try e.fails("proc gam data=a; model y = spline(z) / dist=weibull; run;", false, "DIST=");
    try e.fails("proc gam data=a; model y = spline(z) / method=aicc; run;", false, "METHOD=");
    try e.fails("proc gam data=a; model y = spline(z) / maxiter=0; run;", false, "MAXITER=");
    try e.fails("proc gam data=a plots=bogus; model y = spline(z); run;", false, "PLOTS request");
    // A bare effect outside PARAM() (SAS verified syntax error).
    try e.fails("proc gam data=a; model y = x; run;", false, "expecting one of the following: ;, /, LOESS, PARAM, SPLINE, SPLINE2.");
}

test "STAT-GAM-001 missing values and FREQ selection match SAS counts" {
    var e = try env();
    defer e.arena.deinit();
    // P1: no FREQ; rows 3, 5, 7 miss y, x, z. SAS: 13 used, 3 missing.
    var c = try e.counts("proc gam data=a; model y = param(x) spline(z); run;");
    try expectEqual(@as(f64, 13), c.observations);
    try expectEqual(@as(usize, 3), c.missing);
    // P14: u (not a model variable) missing on row 2 does not exclude it.
    c = try e.counts("proc gam data=a(where=(id not in (3,5,7))); model y = param(x) spline(z); run;");
    try expectEqual(@as(f64, 13), c.observations);
    try expectEqual(@as(usize, 0), c.missing);
    // P2: FREQ 0 / . / -1 rows are missing; 2.7 truncates. SAS: 12 and 3, warning.
    c = try e.counts("proc gam data=a(where=(id not in (3,5,7))); model y = param(x) spline(z); freq f; run;");
    try expectEqual(@as(f64, 12), c.observations);
    try expectEqual(@as(usize, 3), c.missing);
    try expect(c.truncated);
    // P3: both rules together. SAS: 12 and 6.
    c = try e.counts("proc gam data=a; model y = param(x) spline(z); freq f; run;");
    try expectEqual(@as(f64, 12), c.observations);
    try expectEqual(@as(usize, 6), c.missing);
    // P13: intercept-only model counts only the response. SAS: 15 and 1.
    c = try e.counts("proc gam data=a; model y = ; run;");
    try expectEqual(@as(f64, 15), c.observations);
    try expectEqual(@as(usize, 1), c.missing);
    // Q1 (second probe): a missing response with FREQ 3 is one missing row.
    const q = [_][]const @import("../value.zig").Value{
        &.{ .{ .num = nan }, .{ .num = 3 } },
        &.{ .{ .num = 1 }, .{ .num = 2 } },
    };
    const qc = gam.select(&.{0}, 1, &q);
    try expectEqual(@as(usize, 1), qc.missing);
    try expectEqual(@as(f64, 2), qc.observations);
    // P17 shape with x only. SAS: 14 and 2.
    c = try e.counts("proc gam data=a; model y = param(x); run;");
    try expectEqual(@as(f64, 14), c.observations);
    try expectEqual(@as(usize, 2), c.missing);
}

test "STAT-GAM-001 BY boundaries, last BY statement and empty input" {
    var e = try env();
    defer e.arena.deinit();
    // Last BY statement wins (p.3298, SAS verified with BY id; BY c).
    const s = try e.parse("proc gam data=a; by id; by c; model y = param(x); run;");
    try expectEqual(@as(usize, 1), s.by_cols.len);
    try expectEqual(@as(usize, 6), s.by_cols[0]);
    // Unsorted BY input is a user error (SAS verified: "not sorted in ascending sequence").
    try e.runFails("proc gam data=a; by c; model y = param(x) spline(z); run;", false, "is not sorted in ascending sequence");
    // Sorted single-row groups (BY id): the three groups whose only row misses
    // a model variable are empty and skipped silently (SAS verified, P15
    // shape: an all-excluded BY group prints and logs nothing).
    try e.runFails("proc gam data=a; by id; model y = param(x) spline(z); run;", true, "13 BY group(s) analysable, 13 observations used, 3 missing");
    // Every BY group empty: SAS verified (Q3) "Not enough observations".
    try e.runFails("proc gam data=a(where=(y=.)); by id; model y = param(x); run;", false, "Not enough observations in the input data set.");
    // P8: every observation excluded, no BY: SAS "Not enough observations".
    try e.runFails("proc gam data=a(where=(y=.)); model y = param(x) spline(z); run;", false, "Not enough observations in the input data set.");
    // Valid input reaches the fit and fails loud as a gap, printing nothing.
    try e.runFails("proc gam data=a; model y = param(x) spline(z); run;", true, "13 observations used, 3 missing");
    try e.runFails("proc gam data=a; model y = spline(z); score data=a out=b; run;", true, "SCORE");
    try e.runFails("proc gam data=a; model y = spline(z); output out=b; run;", true, "OUTPUT");
}
