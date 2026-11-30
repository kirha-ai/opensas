//! STAT-GAMPL-001 permanent checks: declarations, defaults, roles,
//! observation selection and the parametric normal listing. Data are
//! invented; every expected count, number, layout and message comes from a
//! batched SAS 9.4 run of PROC GAMPL on exactly these rows (2026-11-28),
//! never from opensas output.
const std = @import("std");
const diag = @import("../diag.zig");
const lex = @import("../lexer.zig");
const proc = @import("../proc.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Library = @import("../exec.zig").Library;
const gampl = @import("gampl.zig");
const A = std.mem.Allocator;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const expectEqualStrings = std.testing.expectEqualStrings;
const nan = std.math.nan(f64);

/// Columns y x f w c (same rows as the SAS run).
fn probe(a: A) !*Dataset {
    const ds = try a.create(Dataset);
    ds.* = Dataset.init(a, "d");
    for ([_][]const u8{ "y", "x", "f", "w" }) |c| _ = try ds.addColumn(c, .num);
    _ = try ds.addColumn("c", .char);
    const rows = [_]struct { f64, f64, f64, f64, []const u8 }{
        .{ 1, 1, 1, 1, "a" },   .{ 2, 2, 2, 1, "b" },    .{ 3, nan, 1, 1, "a" },  .{ nan, 4, 1, 1, "b" },
        .{ 4, 5, 0, 1, "a" },   .{ 5, 6, 1.7, 1, "b" },  .{ 6, 7, 1, 0, "a" },    .{ 7, 8, 1, 2, "b" },
        .{ 8, 9, nan, 1, "a" }, .{ 9, 10, 1, nan, "b" }, .{ 3, 11, 3, 0.5, "a" }, .{ 2, 12, 1, 1, "b" },
    };
    for (rows) |r| try ds.appendRow(&.{ .{ .num = r[0] }, .{ .num = r[1] }, .{ .num = r[2] }, .{ .num = r[3] }, .{ .str = r[4] } });
    return ds;
}

const Env = struct {
    diags: diag.Diagnostics,
    lib: Library,
    fn cx(self: *Env, a: A) proc.ProcCtx {
        return .{ .arena = a, .lib = &self.lib, .diags = &self.diags };
    }
};

fn env(a: A) !*Env {
    const e = try a.create(Env);
    e.* = .{ .diags = diag.Diagnostics.init(a), .lib = Library.init(a) };
    const p = try probe(a);
    try e.lib.put(p.name, p);
    return e;
}

fn runSrc(a: A, e: *Env, src: []const u8, out: *std.ArrayList(u8)) diag.Error!void {
    const toks = try lex.tokenize(a, src, &e.diags);
    return gampl.run(e.cx(a), out, toks);
}

fn hasError(e: *Env, text: []const u8) bool {
    for (e.diags.list.items) |d| if (d.severity == .err and std.mem.indexOf(u8, d.message, text) != null) return true;
    return false;
}

test "STAT-GAMPL-001 declarations defaults and explicit settings" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const e = try env(a);
    const d = try gampl.parse(e.cx(a), try lex.tokenize(a, "proc gampl data=d; model y = param(x); run;", &e.diags));
    try expectEqual(@as(f64, 0.05), d.alpha);
    try expectEqual(@as(f64, 20), d.namelen);
    try expect(d.seed == null and !d.noprint and d.frequency == null and d.weight == null);
    try expectEqualStrings("WORK.D", d.data_name);
    const s = try gampl.parse(e.cx(a), try lex.tokenize(a, "proc gampl data=work.d alpha=0.1 namelen=30 seed=7 noprint noclprint=3 singchol=1e-10 singsweep=1e-6 singular=1e-9 plots=none; model y = param(x) / dist=normal link=identity; freq f; weight w; id c x; performance nthreads=1; run;", &e.diags));
    try expectEqual(@as(f64, 0.1), s.alpha);
    try expectEqual(@as(f64, 30), s.namelen);
    try expectEqual(@as(f64, 7), s.seed.?);
    try expect(s.noprint and s.noclprint and s.plots);
    try expectEqual(@as(usize, 2), s.frequency.?);
    try expectEqual(@as(usize, 3), s.weight.?);
    try expectEqual(@as(usize, 2), s.ids.len);
    try expectEqual(@as(usize, 1), s.effects.len);
    // SEED=0 takes the clock (p.3347).
    const z = try gampl.parse(e.cx(a), try lex.tokenize(a, "proc gampl data=d seed=0; model y = ; run;", &e.diags));
    try expect(z.seed == null and z.effects.len == 0);
}

test "STAT-GAMPL-001 invalid declarations stop the step (rc 1) with SAS messages" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const cases = [_]struct { src: []const u8, msg: []const u8 }{
        .{ .src = "proc gampl data=d seed=1; by c; model y = param(x); run;", .msg = "Statement is not valid or it is used out of proper order." },
        .{ .src = "proc gampl data=d seed=1; model y = param(x); freq f; freq w; run;", .msg = "Only one FREQ statement can be specified." },
        .{ .src = "proc gampl data=d seed=1; model y = param(x); weight f; weight w; run;", .msg = "Only one WEIGHT statement can be specified." },
        .{ .src = "proc gampl data=d order=data; model y = param(x); run;", .msg = "Syntax error, expecting one of the following: ;, (, ALPHA, DATA, FMTLIBXML, ITDETAIL, ITDETAILS, NAMELEN, NOCLPRINT, NOPRINT, PLIKEOPTIONS, PLOTS, SEED, SINGCHOL, SINGSWEEP, SINGULAR, SMOOTHOPTIONS, XMLFORMAT." },
        .{ .src = "proc gampl data=d seed=1; model y = param(x); freq c; run;", .msg = "The variable 'c' from data source WORK.D.DATA has been specified in the FREQ statement but is not a numeric variable." },
        .{ .src = "proc gampl data=d seed=1; model y = param(x); weight c; run;", .msg = "The variable 'c' from data source WORK.D.DATA has been specified in the WEIGHT statement but is not a numeric variable." },
        .{ .src = "proc gampl data=d alpha=2; model y = param(x); run;", .msg = "The parameter value 2 is not within the required range of 0 and 1." },
        .{ .src = "proc gampl data=d namelen=10; model y = param(x); run;", .msg = "The parameter value 10 is not within the required range of 20 and 128." },
        .{ .src = "proc gampl data=d seed=1; run;", .msg = "Invalid or missing MODEL statement." },
        .{ .src = "proc gampl data=d seed=1; model y = param(x); freq f; freq x; weight f; weight x; run;", .msg = "Only one WEIGHT statement can be specified." },
        .{ .src = "proc gampl data=d seed=1; model y = param(x); model x = param(y); run;", .msg = "Only one MODEL statement can be specified." },
    };
    for (cases) |c| {
        const e = try env(a);
        diag.resetGap();
        var out: std.ArrayList(u8) = .empty;
        try std.testing.expectError(error.ParseError, runSrc(a, e, c.src, &out));
        try expect(!diag.gapHit());
        if (!hasError(e, c.msg)) {
            std.debug.print("missing message for {s}\n", .{c.src});
            return error.TestUnexpectedResult;
        }
        try expectEqual(@as(usize, 0), out.items.len);
    }
}

test "STAT-GAMPL-001 valid but unimplemented features gap visibly (rc 2)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const cases = [_][]const u8{
        "proc gampl data=d seed=1; model y = spline(x); run;",
        "proc gampl data=d seed=1; class c; model y = param(c); run;",
        "proc gampl data=d seed=1; model y = param(x); output out=o; run;",
        "proc gampl data=d seed=1 itdetails; model y = param(x); run;",
        "proc gampl data=d seed=1 plikeoptions(maxiter=5); model y = param(x); run;",
        "proc gampl data=d seed=1; model y = param(x) / dist=poisson; run;",
        "proc gampl data=d seed=1; model y = param(x*x); run;",
        "proc gampl data=d seed=1; model y/x = param(x); run;",
        "proc gampl data=d; model y = param(x); run;",
        "proc gampl data=d seed=1 fmtlibxml=f; model y = param(x); run;",
        "proc gampl data=d seed=1 singular=1e-9; model y = param(x); run;",
        "proc gampl data=d seed=1 xmlformat; model y = param(x); run;",
        "proc gampl data=d seed=1; model y = param(x); performance nthreads=4; run;",
    };
    for (cases) |src| {
        const e = try env(a);
        diag.resetGap();
        var out: std.ArrayList(u8) = .empty;
        try std.testing.expectError(error.ParseError, runSrc(a, e, src, &out));
        if (!diag.gapHit()) {
            std.debug.print("no gap for {s}\n", .{src});
            return error.TestUnexpectedResult;
        }
        try expectEqual(@as(usize, 0), out.items.len);
    }
    diag.resetGap();
}

test "STAT-GAMPL-001 observation selection matches SAS counts" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const e = try env(a);
    const s = try gampl.parse(e.cx(a), try lex.tokenize(a, "proc gampl data=d seed=1; model y = param(x); freq f; weight w; id c; run;", &e.diags));
    const rows = try a.alloc([]const @import("../value.zig").Value, s.input.ds.rows.items.len);
    for (s.input.ds.rows.items, rows) |r, *o| o.* = r;
    const g = try gampl.select(a, s, rows);
    // SAS: Read 12, Used 6, Sum of Frequencies Read 13, Used 9.
    try expectEqual(@as(usize, 12), g.read);
    try expectEqual(@as(usize, 6), g.used);
    try expectEqual(@as(f64, 13), g.freq_read);
    try expectEqual(@as(f64, 9), g.freq_used);
    // Intercept-only, no roles: only the missing response drops (Used 11).
    const s2 = try gampl.parse(e.cx(a), try lex.tokenize(a, "proc gampl data=d seed=1; model y = ; run;", &e.diags));
    const g2 = try gampl.select(a, s2, rows);
    try expectEqual(@as(usize, 11), g2.used);
}

const case1 =
    \\
    \\The GAMPL Procedure
    \\
    \\      Performance Information
    \\
    \\Execution Mode       Single-Machine
    \\Number of Threads    1
    \\
    \\
    \\       Data Access Information
    \\
    \\Data      Engine    Role     Path
    \\
    \\WORK.D    V9        Input    On Client
    \\
    \\
    \\                   Model Information
    \\
    \\Data Source                              WORK.D
    \\Response Variable                        y
    \\Frequency Variable                       f
    \\Weight Variable                          w
    \\Distribution                             Normal
    \\Link Function                            Identity
    \\Optimization Technique for Likelihood    Newton-Raphson
    \\Random Number Seed                       1
    \\
    \\
    \\Number of Observations Read              12
    \\Number of Observations Used               6
    \\Sum of Frequencies Read                  13
    \\Sum of Frequencies Used                   9
    \\
    \\        Convergence criterion (ABSGCONV=1E-7) satisfied.
    \\
    \\
    \\                   Fit Statistics
    \\
    \\Penalized Log Likelihood                    -19.61823
    \\Roughness Penalty                                   0
    \\Effective Degrees of Freedom                  3.00000
    \\Effective Degrees of Freedom for Error        6.00000
    \\AIC (smaller is better)                      45.23645
    \\AICC (smaller is better)                     50.03645
    \\BIC (smaller is better)                      45.82813
    \\
    \\
    \\                            Parameter Estimates
    \\
    \\                                        Standard
    \\Parameter     DF        Estimate           Error    Chi-Square    Pr > ChiSq
    \\
    \\Intercept      1        2.372083        1.300641        3.3262        0.0682
    \\x              1        0.186258        0.169838        1.2027        0.2728
    \\Dispersion     1        3.926294        1.850873
    \\
;

test "STAT-GAMPL-001 parametric normal listing with FREQ and WEIGHT matches SAS" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const e = try env(a);
    var out: std.ArrayList(u8) = .empty;
    try runSrc(a, e, "proc gampl data=d seed=1; model y = param(x); freq f; weight w; id c; run;", &out);
    // Thread count is opensas's truthful 1 (SAS printed its machine's 2).
    // Trailing blanks of the SAS lines are compared by the corpus fixture
    // stat_gampl001_param.txt (exact bytes); here per line without them.
    var want = std.mem.splitScalar(u8, case1, '\n');
    var got = std.mem.splitScalar(u8, out.items, '\n');
    while (want.next()) |w| try expectEqualStrings(std.mem.trimEnd(u8, w, " "), std.mem.trimEnd(u8, got.next() orelse return error.TestUnexpectedResult, " "));
    try expect(got.next() == null);
}

test "STAT-GAMPL-001 empty input lists the HP tables then errors (rc 1)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const e = try env(a);
    const ds = try a.create(Dataset);
    ds.* = Dataset.init(a, "e");
    for ([_][]const u8{ "y", "x" }) |c| _ = try ds.addColumn(c, .num);
    try e.lib.put(ds.name, ds);
    var out: std.ArrayList(u8) = .empty;
    try runSrc(a, e, "proc gampl data=e seed=1; model y = param(x); run;", &out);
    try expect(hasError(e, "Invalid or missing data."));
    try expectEqualStrings("\nThe GAMPL Procedure\n\n      Performance Information\n\nExecution Mode       Single-Machine\nNumber of Threads    1             \n\n\n" ++
        "       Data Access Information\n \nData      Engine    Role     Path\n\nWORK.E    V9        Input    On Client\n", out.items);
}

test "STAT-GAMPL-001 no usable observations: HP tables then the error, both messages for duplicate FREQ and WEIGHT" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const e = try env(a);
    // SAS run rows: y . . 3, x 1 2 ., f 1 1 1.
    const ds = try a.create(Dataset);
    ds.* = Dataset.init(a, "m");
    for ([_][]const u8{ "y", "x", "f" }) |c| _ = try ds.addColumn(c, .num);
    for ([_][3]f64{ .{ nan, 1, 1 }, .{ nan, 2, 1 }, .{ 3, nan, 1 } }) |r| try ds.appendRow(&.{ .{ .num = r[0] }, .{ .num = r[1] }, .{ .num = r[2] } });
    try e.lib.put(ds.name, ds);
    for ([_][]const u8{ "proc gampl data=m seed=1; model y = param(x); run;", "proc gampl data=m seed=1; model y = param(x); freq f; run;" }) |src| {
        var out: std.ArrayList(u8) = .empty;
        e.diags = diag.Diagnostics.init(a);
        try runSrc(a, e, src, &out);
        try expect(hasError(e, "Invalid or missing data."));
        try expectEqualStrings("\nThe GAMPL Procedure\n\n      Performance Information\n\nExecution Mode       Single-Machine\nNumber of Threads    1             \n\n\n" ++
            "       Data Access Information\n \nData      Engine    Role     Path\n\nWORK.M    V9        Input    On Client\n", out.items);
    }
    // WEIGHT message first, then FREQ (SAS log order).
    var out: std.ArrayList(u8) = .empty;
    e.diags = diag.Diagnostics.init(a);
    try std.testing.expectError(error.ParseError, runSrc(a, e, "proc gampl data=m seed=1; model y = param(x); freq f; freq x; weight f; weight x; run;", &out));
    var errs: std.ArrayList([]const u8) = .empty;
    for (e.diags.list.items) |d| if (d.severity == .err) try errs.append(a, d.message);
    try expectEqual(@as(usize, 2), errs.items.len);
    try expectEqualStrings("Only one WEIGHT statement can be specified.", errs.items[0]);
    try expectEqualStrings("Only one FREQ statement can be specified.", errs.items[1]);
}
