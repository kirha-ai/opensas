//! STAT-GLM-021 — S154 Computational Resources, physical pp.4161–4163:
//! X'X sizing by effect levels and the 32,767-level effect limit.
const std = @import("std");
const t = std.testing;
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Library = @import("../exec.zig").Library;
const glm = @import("glm.zig");
const design = glm.design;

fn levels(a: std.mem.Allocator, count: usize) ![]design.Level {
    const result = try a.alloc(design.Level, count);
    for (result) |*level| level.* = .{ .value = .{ .num = 0 }, .label = "", .frequency = 1, .first_row = 0 };
    return result;
}

test "STAT-GLM-021 effect levels reproduce the S154 X'X sizing example" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // A 20, B 4, C 3 levels, every combination observed (240 rows); columns
    // 3 and 4 are the continuous X1 X2. Hand count from p.4161.
    const n = 20 * 4 * 3;
    var rows: [3][]?usize = undefined;
    for (&rows) |*r| r.* = try a.alloc(?usize, n);
    for (0..n) |i| {
        rows[0][i] = i / 12;
        rows[1][i] = (i / 3) % 4;
        rows[2][i] = i % 3;
    }
    const counts = [_]usize{ 20, 4, 3 };
    var infos: [3]design.Class = undefined;
    for (&infos, 0..) |*info, k| info.* = .{ .column = k, .levels = try levels(a, counts[k]), .row_levels = rows[k] };
    const spec: glm.Spec = .{ .input = undefined, .responses = &.{ 5, 6, 7 }, .effects = &.{}, .classes = &.{ 0, 1, 2 } };
    const E = struct { vars: []const usize, expected: usize, abc: bool = false, ab: bool = false };
    const effects = [_]E{
        .{ .vars = &.{0}, .expected = 20 },
        .{ .vars = &.{1}, .expected = 4 },
        .{ .vars = &.{ 0, 1 }, .expected = 80, .ab = true },
        .{ .vars = &.{2}, .expected = 3 },
        .{ .vars = &.{ 0, 2 }, .expected = 60 },
        .{ .vars = &.{ 1, 2 }, .expected = 12 },
        .{ .vars = &.{ 0, 1, 2 }, .expected = 240, .abc = true },
        .{ .vars = &.{3}, .expected = 1 },
        .{ .vars = &.{4}, .expected = 1 },
    };
    var full: usize = 1 + spec.responses.len;
    var no_abc: usize = full;
    var no_abc_ab: usize = full;
    for (effects) |e| {
        const got = try design.effectLevels(a, spec, &infos, .{ .name = "", .variables = e.vars }, n);
        try t.expectEqual(e.expected, got);
        full += got;
        if (!e.abc) no_abc += got;
        if (!e.abc and !e.ab) no_abc_ab += got;
    }
    try t.expectEqual(@as(usize, 425), full);
    try t.expectEqual(@as(usize, 1_445_000), 8 * full * full);
    try t.expectEqual(@as(usize, 185), no_abc); // 8*185^2/1024 = 267.6 -> "268K"
    try t.expectEqual(@as(usize, 268), (8 * no_abc * no_abc + 1023) / 1024);
    try t.expectEqual(@as(usize, 105), no_abc_ab); // "86K"
    try t.expectEqual(@as(usize, 86), 8 * no_abc_ab * no_abc_ab / 1024);
}

test "STAT-GLM-021 interaction levels count observed combinations, not the product" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // 200x200 classes (product 40,000 > 32,767) but only 400 observed cells.
    const n = 400;
    const first = try a.alloc(?usize, n);
    const second = try a.alloc(?usize, n);
    for (0..n) |i| {
        first[i] = i % 200;
        second[i] = (i % 200 + i / 200) % 200;
    }
    const infos = [_]design.Class{
        .{ .column = 0, .levels = try levels(a, 200), .row_levels = first },
        .{ .column = 1, .levels = try levels(a, 200), .row_levels = second },
    };
    const spec: glm.Spec = .{ .input = undefined, .responses = &.{2}, .effects = &.{}, .classes = &.{ 0, 1 } };
    try t.expectEqual(@as(usize, 400), try design.effectLevels(a, spec, &infos, .{ .name = "a*b", .variables = &.{ 0, 1 } }, n));
}

test "STAT-GLM-021 effect over 32767 levels fails with the SAS ERROR after the preamble" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var ds = Dataset.init(a, "big");
    _ = try ds.addColumn("a", .num);
    _ = try ds.addColumn("b", .num);
    _ = try ds.addColumn("y", .num);
    for (1..183) |i| for (1..183) |j| {
        try ds.appendRow(&.{ .{ .num = @floatFromInt(i) }, .{ .num = @floatFromInt(j) }, .{ .num = @floatFromInt((i * 7 + j) % 13) } });
    };
    var lib = Library.init(a);
    try lib.put("big", &ds);
    for ([_]bool{ false, true }) |noprint| {
        var diagnostics = diag.Diagnostics.init(a);
        const cx: proc.ProcCtx = .{ .arena = a, .lib = &lib, .diags = &diagnostics };
        const source = if (noprint) "proc glm data=big noprint; class a b; model y=a*b; run;" else "proc glm data=big; class a b; model y=a*b; run;";
        var out: std.ArrayList(u8) = .empty;
        try t.expectError(error.ExecError, glm.run(cx, &out, try @import("../lexer.zig").tokenize(a, source, &diagnostics)));
        const last = diagnostics.list.items[diagnostics.list.items.len - 1];
        try t.expectEqual(diag.Severity.err, last.severity);
        try t.expectEqualStrings("Number of levels for some effects > 32767.", last.message);
        if (noprint) {
            try t.expectEqual(@as(usize, 0), out.items.len);
        } else {
            try t.expect(std.mem.indexOf(u8, out.items, "Class Levels Values") != null);
            try t.expect(std.mem.indexOf(u8, out.items, "Number of Observations Used 33124") != null);
        }
    }
}

test "STAT-GLM-021 dense design above the 1 GiB limit is a loud gap before allocation" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var ds = Dataset.init(a, "sp");
    _ = try ds.addColumn("a", .num);
    _ = try ds.addColumn("b", .num);
    _ = try ds.addColumn("y", .num);
    for (0..400) |i| try ds.appendRow(&.{ .{ .num = @floatFromInt(i % 200) }, .{ .num = @floatFromInt((i % 200 + i / 200) % 200) }, .{ .num = @floatFromInt(i % 13) } });
    var lib = Library.init(a);
    try lib.put("sp", &ds);
    var diagnostics = diag.Diagnostics.init(a);
    const cx: proc.ProcCtx = .{ .arena = a, .lib = &lib, .diags = &diagnostics };
    var out: std.ArrayList(u8) = .empty;
    try t.expectError(error.ParseError, glm.run(cx, &out, try @import("../lexer.zig").tokenize(a, "proc glm data=sp; class a b; model y=a b a*b; run;", &diagnostics)));
    const last = diagnostics.list.items[diagnostics.list.items.len - 1];
    try t.expect(std.mem.indexOf(u8, last.message, "40000 columns and 400 observations") != null);
    try t.expectEqual(@as(usize, 0), out.items.len);
}
