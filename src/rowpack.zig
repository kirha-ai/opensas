//! Row memory for a session's data sets: the live row heap, and the packed form
//! a data set has while no step reads it.
//!
//! A live cell is a 24-byte `Value` plus its text, and a program keeps every
//! WORK data set until it ends. A wide 400,000-row program with ten steps held
//! 19 GB that way. So before a step starts, when the heap is over its limit,
//! `Heap.park` packs every data set of the library by column (each distinct text
//! once, plus a 1/2/4-byte id per row) and frees the heap. `Heap.unpark` makes
//! the rows again when a step looks the data set up.
//!
//! The packed form is exact: every bit of a number (special missings live in
//! the NaN payload) and every byte of a text come back.
//!
//! A parked data set keeps its row COUNT, but its row pointer is invalid on
//! purpose: code that reads rows without `Library.find` crashes, and never
//! reads a wrong value.

const std = @import("std");
const Value = @import("value.zig").Value;
const ds_mod = @import("dataset.zig");
const Dataset = ds_mod.Dataset;
const Row = []const Value;

/// Live row memory above which the data sets are packed at the next step.
pub const default_limit: usize = 256 << 20;

/// Columns handled per pass over the rows: neighbours share cache lines, and
/// only this many columns need working memory at one time.
const group = 8;

const Ids = union(enum) { b1: []const u8, b2: []const u16, b4: []const u32 };

const Column = union(enum) {
    /// Every row holds this value.
    same: Value,
    num: []const f64,
    text: struct { distinct: []const []const u8, ids: Ids },
    /// Numbers and texts in one column (a type the schema does not promise).
    mixed: []const Value,
};

pub const Pack = struct {
    arena: std.heap.ArenaAllocator,
    nrows: usize,
    columns: []const Column = &.{},
    /// Rows of unequal width, kept as they are.
    ragged: ?[]const Row = null,

    /// Pack `rows`. `backing` supplies the pack and the working memory.
    pub fn create(backing: std.mem.Allocator, rows: []const Row) !*Pack {
        std.debug.assert(rows.len > 0);
        const self = try backing.create(Pack);
        self.* = .{ .arena = .init(backing), .nrows = rows.len };
        errdefer self.destroy();
        const a = self.arena.allocator();

        const width = rows[0].len;
        for (rows) |r| if (r.len != width) {
            const copy = try a.alloc(Row, rows.len);
            for (rows, copy) |from, *to| {
                const cells = try a.alloc(Value, from.len);
                for (from, cells) |v, *c| c.* = try own(a, v);
                to.* = cells;
            }
            self.ragged = copy;
            return self;
        };

        const columns = try a.alloc(Column, width);
        var work: std.heap.ArenaAllocator = .init(backing);
        defer work.deinit();
        var at: usize = 0;
        while (at < width) : (at += group) {
            const end = @min(at + group, width);
            try packColumns(a, work.allocator(), rows, at, columns[at..end]);
            _ = work.reset(.retain_capacity);
        }
        self.columns = columns;
        return self;
    }

    pub fn destroy(self: *Pack) void {
        const backing = self.arena.child_allocator;
        self.arena.deinit();
        backing.destroy(self);
    }

    /// The rows again, in `a`. Texts point into the pack.
    fn rowsIn(self: *const Pack, a: std.mem.Allocator) ![]Row {
        const rows = try a.alloc(Row, self.nrows);
        if (self.ragged) |r| {
            @memcpy(rows, r);
            return rows;
        }
        const width = self.columns.len;
        const cells = try a.alloc(Value, self.nrows * width);
        for (rows, 0..) |*r, i| r.* = cells[i * width ..][0..width];
        var at: usize = 0;
        while (at < width) : (at += group) {
            const end = @min(at + group, width);
            for (0..self.nrows) |i| {
                for (self.columns[at..end], cells[i * width + at ..][0 .. end - at]) |*c, *cell| cell.* = valueAt(c, i);
            }
        }
        return rows;
    }

    /// Whether `rows` are still what `rowsIn` made: a step that only read them
    /// leaves each number's bits and each text's address as they were.
    fn holds(self: *const Pack, rows: []const Row) bool {
        if (rows.len != self.nrows) return false;
        if (self.ragged) |kept| {
            for (kept, rows) |k, r| if (k.ptr != r.ptr or k.len != r.len) return false;
            return true;
        }
        for (rows, 0..) |r, i| {
            if (r.len != self.columns.len) return false;
            for (self.columns, r) |*c, v| if (!identical(valueAt(c, i), v)) return false;
        }
        return true;
    }
};

fn own(a: std.mem.Allocator, v: Value) !Value {
    return switch (v) {
        .num => v,
        .str => |s| .{ .str = try a.dupe(u8, s) },
    };
}

fn bits(x: f64) u64 {
    return @bitCast(x);
}

fn identical(x: Value, y: Value) bool {
    return switch (x) {
        .num => |n| y == .num and bits(n) == bits(y.num),
        .str => |s| y == .str and s.len == y.str.len and (s.len == 0 or s.ptr == y.str.ptr),
    };
}

fn valueAt(c: *const Column, i: usize) Value {
    return switch (c.*) {
        .same => |v| v,
        .num => |n| .{ .num = n[i] },
        .text => |t| .{ .str = t.distinct[
            switch (t.ids) {
                inline else => |ids| @as(usize, ids[i]),
            }
        ] },
        .mixed => |m| m[i],
    };
}

/// One column while it is packed. A number has no id: it sets `number`.
const Builder = struct {
    ids: []u32,
    nums: []f64,
    seen: std.StringHashMapUnmanaged(u32) = .empty,
    distinct: std.ArrayList([]const u8) = .empty,
    texts: usize = 0,
    nums_same: bool = true,

    const number = std.math.maxInt(u32);

    fn add(self: *Builder, a: std.mem.Allocator, work: std.mem.Allocator, i: usize, v: Value) !void {
        switch (v) {
            .num => |x| {
                if (self.ids.len > 0) self.ids[i] = number;
                if (self.nums.len == 0) self.nums = try work.alloc(f64, self.ids.len);
                self.nums[i] = x;
                if (bits(x) != bits(self.nums[0]) or self.texts > 0) self.nums_same = false;
            },
            .str => |s| {
                self.texts += 1;
                if (i > 0 and self.ids[i - 1] != number) {
                    const last = self.ids[i - 1];
                    if (std.mem.eql(u8, self.distinct.items[last], s)) {
                        self.ids[i] = last;
                        return;
                    }
                }
                const slot = try self.seen.getOrPut(work, s);
                if (!slot.found_existing) {
                    slot.value_ptr.* = @intCast(self.distinct.items.len);
                    slot.key_ptr.* = try a.dupe(u8, s);
                    try self.distinct.append(work, slot.key_ptr.*);
                }
                self.ids[i] = slot.value_ptr.*;
            },
        }
    }

    fn finish(self: *Builder, a: std.mem.Allocator) !Column {
        const n = self.ids.len;
        if (self.texts == 0) {
            if (self.nums_same) return .{ .same = .{ .num = self.nums[0] } };
            return .{ .num = try a.dupe(f64, self.nums) };
        }
        if (self.texts < n) {
            const cells = try a.alloc(Value, n);
            for (cells, self.ids, 0..) |*c, id, i| c.* = if (id == number) .{ .num = self.nums[i] } else .{ .str = self.distinct.items[id] };
            return .{ .mixed = cells };
        }
        const distinct = self.distinct.items;
        if (distinct.len == 1) return .{ .same = .{ .str = distinct[0] } };
        return .{ .text = .{
            .distinct = try a.dupe([]const u8, distinct),
            .ids = if (distinct.len <= 1 << 8)
                .{ .b1 = try narrow(u8, a, self.ids) }
            else if (distinct.len <= 1 << 16)
                .{ .b2 = try narrow(u16, a, self.ids) }
            else
                .{ .b4 = try a.dupe(u32, self.ids) },
        } };
    }
};

fn narrow(comptime T: type, a: std.mem.Allocator, ids: []const u32) ![]const T {
    const out = try a.alloc(T, ids.len);
    for (ids, out) |id, *o| o.* = @intCast(id);
    return out;
}

fn packColumns(a: std.mem.Allocator, work: std.mem.Allocator, rows: []const Row, first: usize, out: []Column) !void {
    std.debug.assert(rows.len < Builder.number);
    var builders: [group]Builder = undefined;
    for (builders[0..out.len]) |*b| b.* = .{ .ids = try work.alloc(u32, rows.len), .nums = &.{} };
    for (rows, 0..) |r, i| {
        for (builders[0..out.len], r[first..][0..out.len]) |*b, v| try b.add(a, work, i, v);
    }
    for (builders[0..out.len], out) |*b, *c| c.* = try b.finish(a);
}

/// The session's live rows and packs. One per run, owned by `main.interpret`.
pub const Heap = struct {
    live: std.heap.ArenaAllocator,
    packs: std.ArrayList(*Pack) = .empty,
    limit: usize = default_limit,

    pub fn init(backing: std.mem.Allocator) Heap {
        return .{ .live = .init(backing) };
    }

    pub fn deinit(self: *Heap) void {
        for (self.packs.items) |p| p.destroy();
        self.packs.deinit(self.live.child_allocator);
        self.live.deinit();
    }

    /// For rows, and for what only the current step needs.
    pub fn allocator(self: *Heap) std.mem.Allocator {
        return self.live.allocator();
    }

    pub fn overLimit(self: *const Heap) bool {
        return self.live.queryCapacity() > self.limit;
    }

    /// Pack every data set in `sets`, then free all live rows. Call it only
    /// between steps, when nothing else points at a row or at a text of one.
    /// `a` is the run arena, which takes the schema texts that a step may have
    /// taken from a row (a TRANSPOSE label, a file's column name).
    pub fn park(self: *Heap, a: std.mem.Allocator, sets: []const *Dataset) !void {
        const backing = self.live.child_allocator;
        for (sets) |ds| {
            if (ds.parked) continue;
            try ownSchema(a, ds);
            const rows = ds.rows.items;
            if (rows.len == 0) {
                ds.rows = .empty;
                ds.pack = null;
                continue;
            }
            if (ds.pack == null or !ds.pack.?.holds(rows)) {
                try self.packs.ensureUnusedCapacity(backing, 1);
                ds.pack = try .create(backing, rows);
                self.packs.appendAssumeCapacity(ds.pack.?);
            }
            ds.rows = .{ .items = invalidRows(rows.len), .capacity = rows.len };
            ds.parked = true;
        }
        var kept: usize = 0;
        for (self.packs.items) |p| {
            const used = for (sets) |ds| {
                if (ds.pack == p) break true;
            } else false;
            if (used) {
                self.packs.items[kept] = p;
                kept += 1;
            } else p.destroy();
        }
        self.packs.items.len = kept;
        _ = self.live.reset(.free_all);
    }

    pub fn unpark(self: *Heap, ds: *Dataset) !void {
        if (!ds.parked) return;
        const rows = try ds.pack.?.rowsIn(self.allocator());
        ds.rows = .{ .items = rows, .capacity = rows.len };
        ds.parked = false;
    }
};

/// `n` rows at an address that no process can read.
fn invalidRows(n: usize) []Row {
    const address: usize = if (@sizeOf(usize) == 8) 0x00f0 << 48 else 0xf000_0000;
    return @as([*]Row, @ptrFromInt(address))[0..n];
}

fn ownSchema(a: std.mem.Allocator, ds: *Dataset) !void {
    ds.name = try a.dupe(u8, ds.name);
    ds.label = try ownText(a, ds.label);
    ds.ds_type = try ownText(a, ds.ds_type);
    const columns = try a.dupe(ds_mod.Column, ds.columns.items);
    for (columns) |*c| {
        c.name = try a.dupe(u8, c.name);
        c.format = try ownText(a, c.format);
        c.informat = try ownText(a, c.informat);
        c.label = try ownText(a, c.label);
    }
    ds.columns = .{ .items = columns, .capacity = columns.len };
    if (ds.sorted_by) |keys| {
        const copy = try a.dupe(ds_mod.SortedKey, keys);
        for (copy) |*k| k.name = try a.dupe(u8, k.name);
        ds.sorted_by = copy;
    }
}

/// A data set read from a file in row memory, as a member that outlives it:
/// the rows stay where they are, all else moves to `a`.
pub fn keep(a: std.mem.Allocator, loaded: *const Dataset) !*Dataset {
    const ds = try a.create(Dataset);
    ds.* = loaded.*;
    ds.arena = a;
    try ownSchema(a, ds);
    return ds;
}

fn ownText(a: std.mem.Allocator, text: ?[]const u8) !?[]const u8 {
    return if (text) |t| try a.dupe(u8, t) else null;
}

const testing = std.testing;

fn expectSameRows(want: []const Row, got: []const Row) !void {
    try testing.expectEqual(want.len, got.len);
    for (want, got) |w, g| {
        try testing.expectEqual(w.len, g.len);
        for (w, g) |x, y| switch (x) {
            .num => |n| try testing.expectEqual(bits(n), bits(y.num)),
            .str => |s| try testing.expectEqualStrings(s, y.str),
        };
    }
}

test "pack and unpack give every bit back: missings, wide dictionaries, mixed and constant columns" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // Column 3 has over 65,536 distinct texts and column 4 between 257 and
    // 65,536, so each id width is used.
    const n = 70_000;
    const rows = try a.alloc(Row, n);
    for (rows, 0..) |*r, i| {
        const cells = try a.alloc(Value, 10);
        cells[0] = .{ .str = "same" };
        cells[1] = .{ .num = -0.0 };
        cells[2] = .{ .str = if (i % 3 == 0) "" else "x " };
        cells[3] = .{ .str = try std.fmt.allocPrint(a, "id{d}", .{i}) };
        cells[4] = .{ .str = try std.fmt.allocPrint(a, "{d}", .{i % 300}) };
        cells[5] = switch (i % 3) {
            0 => Value.missing,
            1 => Value.specialMissing('B'),
            else => .{ .num = @floatFromInt(i) },
        };
        cells[6] = if (i % 2 == 0) .{ .num = 0 } else .{ .str = "t" };
        cells[7] = if (i == 0) .{ .str = "first" } else .{ .num = 1 };
        cells[8] = if (i == n - 1) .{ .str = "last" } else .{ .num = 1 };
        cells[9] = .{ .num = if (i == n - 1) 0.0 else -0.0 };
        r.* = cells;
    }
    const pack = try Pack.create(testing.allocator, rows);
    defer pack.destroy();
    const back = try pack.rowsIn(a);
    try expectSameRows(rows, back);
    try testing.expect(pack.holds(back));
    try testing.expect(!pack.holds(rows)); // equal texts elsewhere: packed again, never trusted
    std.mem.swap(Row, &back[0], &back[1]);
    try testing.expect(!pack.holds(back));
}

test "rows of unequal width survive" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const rows = [_]Row{ &.{.{ .num = 1 }}, &.{ .{ .num = 2 }, .{ .str = "b" } } };
    const pack = try Pack.create(testing.allocator, &rows);
    defer pack.destroy();
    try expectSameRows(&rows, try pack.rowsIn(arena.allocator()));
}

test "park frees the live rows, keeps the count, and drops the pack of a replaced data set" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var heap = Heap.init(testing.allocator);
    defer heap.deinit();
    var ds = Dataset.init(a, "x");
    ds.row_arena = heap.allocator();
    _ = try ds.addColumn("s", .char);
    ds.setLabel("s", try heap.allocator().dupe(u8, "a label taken from a row"));
    for (0..100) |_| try ds.appendRow(&.{.{ .str = "abc" }});

    try heap.park(a, &.{&ds});
    try testing.expectEqual(@as(usize, 100), ds.rowCount());
    try testing.expectEqual(@as(usize, 0), heap.live.queryCapacity());
    try testing.expectEqualStrings("a label taken from a row", ds.columns.items[0].label.?);
    const first = ds.pack.?;

    // only read: the same pack serves again
    try heap.unpark(&ds);
    try testing.expectEqualStrings("abc", ds.row(99)[0].str);
    try heap.park(a, &.{&ds});
    try testing.expectEqual(first, ds.pack.?);

    // changed: a new pack, and the old one is gone
    try heap.unpark(&ds);
    try ds.appendRow(&.{.{ .str = "new" }});
    try heap.park(a, &.{&ds});
    try testing.expectEqual(@as(usize, 1), heap.packs.items.len);
    try heap.unpark(&ds);
    try testing.expectEqual(@as(usize, 101), ds.rowCount());
    try testing.expectEqualStrings("new", ds.row(100)[0].str);
}
