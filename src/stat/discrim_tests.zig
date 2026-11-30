//! STAT-DISCRIM-001 unit tests (see discrim.zig). Expected values are hand
//! mathematics on an invented two-class data set; nothing here is
//! regenerated from opensas output.
const std = @import("std");
const discrim = @import("discrim.zig");
const diag = @import("../diag.zig");
const lex = @import("../lexer.zig");
const proc = @import("../proc.zig");
const Library = @import("../exec.zig").Library;
const Dataset = @import("../dataset.zig").Dataset;

/// Two classes, one variable: A = {1, 2, 3}, B = {5, 6, 7, 10}.
fn tiny(a: std.mem.Allocator) !*Dataset {
    const ds = try a.create(Dataset);
    ds.* = Dataset.init(a, "tiny");
    _ = try ds.addColumn("g", .char);
    _ = try ds.addColumn("x", .num);
    _ = try ds.addColumn("tag", .num);
    const rows = [_]struct { []const u8, f64 }{ .{ "A", 1 }, .{ "A", 2 }, .{ "A", 3 }, .{ "B", 5 }, .{ "B", 6 }, .{ "B", 7 }, .{ "B", 10 } };
    for (rows, 0..) |r, k| try ds.appendRow(&.{ .{ .str = r[0] }, .{ .num = r[1] }, .{ .num = @floatFromInt(k) } });
    return ds;
}

fn ctx(a: std.mem.Allocator, d: *diag.Diagnostics, lib: *Library) proc.ProcCtx {
    return .{ .arena = a, .lib = lib, .diags = d };
}

test "STAT-DISCRIM-001 pooled covariance, distance, linear function and resubstitution by hand" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const ds = try tiny(a);
    const s: discrim.Spec = .{ .ds = ds, .class = 0, .vars = &.{1} };
    const r = try discrim.analyze(a, s, ds.rows.items);
    // Means 2 and 7; within SS = 2 + (4+1+0+9) = 16; DF = 7-2 = 5; COV = 3.2.
    try std.testing.expectApproxEqAbs(@as(f64, @log(3.2)), r.log_det, 1e-12);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0 / 3.2), r.cov_inv[0], 1e-12);
    // D^2(A|B) = 25 / 3.2 = 7.8125, symmetric, zero diagonal.
    try std.testing.expectApproxEqAbs(@as(f64, 7.8125), r.dist[1], 1e-12);
    try std.testing.expectApproxEqAbs(@as(f64, 7.8125), r.dist[2], 1e-12);
    try std.testing.expectEqual(@as(f64, 0), r.dist[0]);
    // Constant -.5 * 4/3.2 = -0.625 (A), -.5*49/3.2 = -7.65625 (B); slope 2/3.2, 7/3.2.
    try std.testing.expectApproxEqAbs(@as(f64, -0.625), r.constant[0], 1e-12);
    try std.testing.expectApproxEqAbs(@as(f64, -7.65625), r.constant[1], 1e-12);
    try std.testing.expectApproxEqAbs(@as(f64, 0.625), r.coef[0], 1e-12);
    try std.testing.expectApproxEqAbs(@as(f64, 2.1875), r.coef[1], 1e-12);
    // Midpoint 4.5: every observation is classified into its own class.
    try std.testing.expectEqualSlices(f64, &.{ 3, 0, 0, 4 }, r.classified);
}

test "STAT-DISCRIM-001 FREQ multiplies the classification counts and degrees of freedom" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const ds = try tiny(a);
    _ = try ds.addColumn("f", .num);
    for (ds.rows.items) |*row| {
        const values = try a.alloc(@TypeOf(row.*[0]), row.len + 1);
        @memcpy(values[0..row.len], row.*);
        values[row.len] = .{ .num = 2 };
        row.* = values;
    }
    const s: discrim.Spec = .{ .ds = ds, .class = 0, .vars = &.{1}, .freq = 3 };
    const r = try discrim.analyze(a, s, ds.rows.items);
    // Within SS doubles (32), DF = 14 - 2 = 12: COV = 32/12.
    try std.testing.expectApproxEqAbs(@as(f64, @log(32.0 / 12.0)), r.log_det, 1e-12);
    try std.testing.expectEqualSlices(f64, &.{ 6, 0, 0, 8 }, r.classified);
}

test "STAT-DISCRIM-001 roles and options: CLASS required, VAR default, ID excluded, gaps loud" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var d = diag.Diagnostics.init(a);
    var lib = Library.init(a);
    try lib.put("tiny", try tiny(a));
    const cx = ctx(a, &d, &lib);
    // Missing CLASS statement: user error (rc 1, no gap).
    diag.resetGap();
    try std.testing.expectError(error.ParseError, discrim.parse(cx, try lex.tokenize(a, "proc discrim data=tiny; var x; run;", &d)));
    // Character FREQ variable: user error.
    try std.testing.expectError(error.ParseError, discrim.parse(cx, try lex.tokenize(a, "proc discrim data=tiny; class g; freq g; run;", &d)));
    // Unknown variable: user error.
    try std.testing.expectError(error.ParseError, discrim.parse(cx, try lex.tokenize(a, "proc discrim data=tiny; class g; var nope; run;", &d)));
    // Without VAR: all numeric variables not named elsewhere (ID excluded).
    const s = try discrim.parse(cx, try lex.tokenize(a, "proc discrim data=tiny method=normal pool=yes; class g; id tag; priors equal; run;", &d));
    try std.testing.expectEqual(@as(usize, 1), s.vars.len);
    try std.testing.expectEqual(@as(usize, 1), s.vars[0]);
    try std.testing.expectEqual(@as(?usize, 2), s.id);
    try std.testing.expect(!diag.gapHit());
    const all = try discrim.parse(cx, try lex.tokenize(a, "proc discrim data=tiny; class g; run;", &d));
    try std.testing.expectEqual(@as(usize, 2), all.vars.len);
    // Valid but unimplemented: D-009 gaps, never silent success.
    const gaps = [_][]const u8{
        "proc discrim data=tiny pool=no; class g; run;",
        "proc discrim data=tiny method=npar; class g; run;",
        "proc discrim data=tiny crossvalidate; class g; run;",
        "proc discrim data=tiny out=o; class g; run;",
        "proc discrim data=tiny; class g; priors proportional; run;",
        "proc discrim data=tiny; class g; testclass g; run;",
    };
    for (gaps) |src| {
        diag.resetGap();
        try std.testing.expectError(error.ParseError, discrim.parse(cx, try lex.tokenize(a, src, &d)));
        try std.testing.expect(diag.gapHit());
    }
    // A misspelled option stays a user error (rc 1), not a gap.
    diag.resetGap();
    try std.testing.expectError(error.ParseError, discrim.parse(cx, try lex.tokenize(a, "proc discrim data=tiny bogus; class g; run;", &d)));
    try std.testing.expect(!diag.gapHit());
    diag.resetGap();
}

test "STAT-DATASET-006 TYPE=QUAD/MIXED/LOGISMOD input to DISCRIM and CANDISC/STEPDISC" {
    // Expected diagnostics: SAS 9.4 runs (TYPE=QUAD/MIXED without _TYPE_ is
    // an ERROR; TYPE=LOGISMOD is analysed as ordinary data with a WARNING).
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var d = diag.Diagnostics.init(a);
    var lib = Library.init(a);
    const cx = ctx(a, &d, &lib);
    const candisc = @import("candisc.zig");
    for ([_][]const u8{ "QUAD", "MIXED", "LOGISMOD" }) |ty| {
        const ds = try tiny(a);
        ds.ds_type = ty;
        try lib.put("typed", ds);
        diag.resetGap();
        const before = d.count();
        if (std.mem.eql(u8, ty, "LOGISMOD")) {
            const s = try discrim.parse(cx, try lex.tokenize(a, "proc discrim data=typed; class g; var x; run;", &d));
            try std.testing.expectEqual(@as(usize, 1), s.vars.len);
            try std.testing.expectEqual(diag.Severity.warning, d.list.items[before].severity);
            try std.testing.expectEqualStrings("The input TYPE=LOGISMOD DATA= data set is treated as an ordinary SAS data set.", d.list.items[before].message);
            _ = try candisc.parse(cx, try lex.tokenize(a, "proc candisc data=typed; class g; var x; run;", &d));
            try std.testing.expectEqualStrings(d.list.items[before].message, d.list.items[before + 1].message);
        } else {
            try std.testing.expectError(error.ParseError, discrim.parse(cx, try lex.tokenize(a, "proc discrim data=typed; class g; var x; run;", &d)));
            try std.testing.expectEqualStrings("Variable _TYPE_ is not on file WORK.TYPED.", d.list.items[before].message);
            try std.testing.expectError(error.ParseError, candisc.parse(cx, try lex.tokenize(a, "proc candisc data=typed; class g; var x; run;", &d)));
            try std.testing.expectEqualStrings(try std.fmt.allocPrint(a, "TYPE={s} input data set is not allowed.", .{ty}), d.list.items[before + 1].message);
        }
        // User errors and warnings, never D-009 gaps.
        try std.testing.expect(!diag.gapHit());
    }
    diag.resetGap();
}

test "STAT-DISCRIM-001 duplicate declarations, TYPE=CSSCP input by hand, typed gaps" {
    // Duplicate-statement rules: SAS 9.4 runs (2026-11-29), see
    // tests/corpus/stat_discrim_close.sas. Typed arithmetic: the tiny data
    // as a TYPE=CSSCP set (N 3/4, MEAN 2/7, CSSCP 2/14) gives the raw rule.
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var d = diag.Diagnostics.init(a);
    var lib = Library.init(a);
    const raw = try tiny(a);
    _ = try raw.addColumn("w", .num);
    for (raw.rows.items, 0..) |*row, k| {
        const values = try a.alloc(@TypeOf(row.*[0]), row.len + 1);
        @memcpy(values[0..row.len], row.*);
        values[row.len] = .{ .num = @floatFromInt(k + 1) };
        row.* = values;
    }
    try lib.put("tiny", raw);
    const cx = ctx(a, &d, &lib);
    diag.resetGap();
    const dup = try discrim.parse(cx, try lex.tokenize(a, "proc discrim data=tiny; class g; class tag; var x; var w; freq w; freq tag; weight w; weight tag; id tag; id w; by tag; by w; run;", &d));
    try std.testing.expectEqual(@as(usize, 0), dup.class); // first CLASS
    try std.testing.expectEqualSlices(usize, &.{ 1, 3 }, dup.vars); // VAR accumulates
    try std.testing.expectEqual(@as(?usize, 3), dup.freq); // first FREQ
    try std.testing.expectEqual(@as(?usize, 3), dup.weight); // first WEIGHT
    try std.testing.expectEqual(@as(?usize, 2), dup.id); // first ID
    try std.testing.expectEqualSlices(usize, &.{3}, dup.by_cols); // last BY
    try std.testing.expect(!diag.gapHit());

    const ds = try a.create(Dataset);
    ds.* = Dataset.init(a, "cs");
    ds.ds_type = "CSSCP";
    _ = try ds.addColumn("g", .char);
    _ = try ds.addColumn("_type_", .char);
    _ = try ds.addColumn("_name_", .char);
    _ = try ds.addColumn("x", .num);
    const rows = [_]struct { []const u8, []const u8, []const u8, f64 }{
        .{ "A", "N", "", 3 },  .{ "A", "MEAN", "", 2 },  .{ "A", "CSSCP", "x", 2 },
        .{ "B", "N", "", 4 },  .{ "B", "MEAN", "", 7 },  .{ "B", "CSSCP", "x", 14 },
    };
    for (rows) |r| try ds.appendRow(&.{ .{ .str = r[0] }, .{ .str = r[1] }, .{ .str = r[2] }, .{ .num = r[3] } });
    try lib.put("cs", ds);
    const s = try discrim.parse(cx, try lex.tokenize(a, "proc discrim data=cs; class g; var x; run;", &d));
    try std.testing.expect(s.typed);
    const r = try discrim.analyzeTyped(a, s, ds.rows.items);
    try std.testing.expect(!r.resub);
    try std.testing.expectEqual(@as(f64, 7), r.base.nfreq);
    try std.testing.expectApproxEqAbs(@as(f64, @log(3.2)), r.log_det, 1e-12);
    try std.testing.expectApproxEqAbs(@as(f64, 7.8125), r.dist[1], 1e-12);
    try std.testing.expectApproxEqAbs(@as(f64, -7.65625), r.constant[1], 1e-12);
    // SAS 9.4 run (2026-11-29): without VAR the numeric variables are used;
    // FREQ is ignored with a WARNING. Without VAR together with FREQ: gap.
    diag.resetGap();
    const nv = try discrim.parse(cx, try lex.tokenize(a, "proc discrim data=cs; class g; run;", &d));
    try std.testing.expectEqualSlices(usize, &.{3}, nv.vars);
    const before = d.count();
    const fq = try discrim.parse(cx, try lex.tokenize(a, "proc discrim data=cs; class g; var x; freq x; run;", &d));
    try std.testing.expectEqual(@as(?usize, null), fq.freq);
    try std.testing.expectEqualStrings("FREQ statement is not allowed when DATA= data set is TYPE=CSSCP.", d.list.items[before].message);
    try std.testing.expect(!diag.gapHit());
    try std.testing.expectError(error.ParseError, discrim.parse(cx, try lex.tokenize(a, "proc discrim data=cs; class g; freq x; run;", &d)));
    try std.testing.expect(diag.gapHit());
    // TYPE=LINEAR calibration input (STAT-DISCRIM-006): loud gap.
    ds.ds_type = "LINEAR";
    diag.resetGap();
    try std.testing.expectError(error.ParseError, discrim.parse(cx, try lex.tokenize(a, "proc discrim data=cs; class g; var x; run;", &d)));
    try std.testing.expect(diag.gapHit());
    diag.resetGap();
}
