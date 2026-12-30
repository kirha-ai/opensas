//! A Dataset — an ordered list of observations with a named column schema.
//!
//! Where the PDV (pdv.zig) is the *one* row the executor is currently building,
//! a `Dataset` is the persisted result: the rows an `output` produced, or the
//! prior table a `set` reads back. The schema is an ordered `Column` list (name
//! + type); every row is a `[]Value` aligned to that schema by index.
//!
//! Ownership is the point of this type. A row snapshotted from a PDV must not
//! alias the PDV's cells — the next iteration overwrites them. So `appendRow`
//! copies: numerics by value, char bytes duped into the Dataset's arena. After
//! `appendRow` the row is fully independent of whatever produced it.
//!
//! Arena-backed and read-mostly: build it by adding columns then appending
//! rows; read it via `columns`/`rows` (or the `indexOf`/`row` accessors). A
//! *library* of named datasets (for `set a b;`) is the executor's map, not this
//! type — one `Dataset` is one table.

const std = @import("std");
const Value = @import("value.zig").Value;
const VarType = @import("pdv.zig").VarType;

/// `format` is the display format a `format` statement attached to this
/// variable (null = default rendering); PROC PRINT applies it. Optional +
/// defaulted so it's backward-compatible with the frozen M0.3 contract.
pub const Column = struct { name: []const u8, type: VarType, format: ?[]const u8 = null, informat: ?[]const u8 = null, label: ?[]const u8 = null, len: ?usize = null };

pub const SortedKey = struct { name: []const u8, desc: bool };

pub const Dataset = struct {
    arena: std.mem.Allocator,
    name: []const u8,
    columns: std.ArrayList(Column),
    rows: std.ArrayList([]const Value),
    label: ?[]const u8 = null, // dataset label (PROC DATASETS MODIFY (LABEL=)) — BUG-datasetsstrip
    /// Data set TYPE= attribute (STAT-DATASET-001, S154 pp.10880-10881), stored
    /// uppercase; null = an ordinary data set (ATTRC TYPE and the CONTENTS
    /// "Data Set Type" are blank). Set by the TYPE= output data set option or by
    /// a procedure writing a special data set; a DATA step SET never copies it.
    ds_type: ?[]const u8 = null,
    /// Set when an output encryption request reached a writer path that cannot
    /// honor it. The member must not be written (neither encrypted nor plain).
    write_blocked: bool = false,
    sortseq_linguistic: ?bool = null, // PROC SORT collation for later BY verification; null = unknown/use current system default
    /// The sort record PROC SORT or PROC SQL (`querySort`) left on the member
    /// (CONTENTS OUT= SORTED, SORTEDBY, NODUPKEY, NODUPREC): the keys in order,
    /// null when there is none. A DATA step copy never has it; PROC APPEND and
    /// a PROC SQL INSERT that adds rows clear it.
    sorted_by: ?[]const SortedKey = null,
    sorted_nodupkey: bool = false,
    sorted_noduprec: bool = false,
    /// CONTENTS CRDATE/MODATE as SAS datetimes: stamped when the object first
    /// enters a library (`stamp`); an in-place change moves only MODATE
    /// (`touch`), PROC SORT in place starts both again.
    /// ponytail: a member read from disk is stamped at load, not with the
    /// file's own times.
    crdate: ?f64 = null,
    modate: ?f64 = null,
    /// True when loaded read-only from a disk libref (not persisted unless replaced).
    /// A step that changes the member IN PLACE (PROC SQL INSERT/UPDATE/DELETE/
    /// ALTER, BUG-sqldisklibwriteback, or in-place SORT/APPEND/MODIFY/CHANGE)
    /// clears it so the end-of-run write-back rewrites the files; a member that
    /// was only read keeps it and is left alone.
    read_only_loaded: bool = false,
    /// Optional per-dataset backing arena (GH#123): when set, `deinit()` frees
    /// this dataset's entire memory immediately upon replacement or deletion.
    /// Null for caller-arena datasets in standalone unit tests.
    owned_arena: ?*std.heap.ArenaAllocator = null,
    backing: ?std.mem.Allocator = null,
    /// Intrusive link for `Library`'s zero-allocation retirement queues
    /// (`step_retired` and `deferred_frees`). Null when live in the library.
    next_retired: ?*Dataset = null,

    /// Allocate a self-owned `Dataset` whose rows, schema, and metadata all live
    /// in a dedicated arena that `deinit()` releases immediately.
    pub fn createOwned(backing: std.mem.Allocator, name: []const u8) std.mem.Allocator.Error!*Dataset {
        const oa = try backing.create(std.heap.ArenaAllocator);
        oa.* = std.heap.ArenaAllocator.init(backing);
        errdefer {
            oa.deinit();
            backing.destroy(oa);
        }
        const a = oa.allocator();
        const ds = try a.create(Dataset);
        ds.* = Dataset.init(a, try a.dupe(u8, name));
        ds.owned_arena = oa;
        ds.backing = backing;
        return ds;
    }

    /// Deep-copy `src` into a fresh self-owned `Dataset` so it shares no memory
    /// with `src` or any step scratch arena.
    pub fn cloneOwned(backing: std.mem.Allocator, src: *const Dataset, name: []const u8) std.mem.Allocator.Error!*Dataset {
        const ds = try createOwned(backing, name);
        errdefer ds.deinit();
        const a = ds.arena;
        ds.label = if (src.label) |l| try a.dupe(u8, l) else null;
        ds.ds_type = if (src.ds_type) |t| try a.dupe(u8, t) else null;
        ds.write_blocked = src.write_blocked;
        ds.sortseq_linguistic = src.sortseq_linguistic;
        ds.sorted_nodupkey = src.sorted_nodupkey;
        ds.sorted_noduprec = src.sorted_noduprec;
        ds.crdate = src.crdate;
        ds.modate = src.modate;
        ds.read_only_loaded = src.read_only_loaded;
        if (src.sorted_by) |keys| {
            const kcopy = try a.alloc(SortedKey, keys.len);
            for (keys, 0..) |k, i| kcopy[i] = .{ .name = try a.dupe(u8, k.name), .desc = k.desc };
            ds.sorted_by = kcopy;
        }
        try ds.columns.ensureTotalCapacity(a, src.columns.items.len);
        for (src.columns.items) |c| {
            const idx = try ds.addColumn(c.name, c.type);
            if (c.format) |f| ds.columns.items[idx].format = try a.dupe(u8, f);
            if (c.informat) |inf| ds.columns.items[idx].informat = try a.dupe(u8, inf);
            if (c.label) |l| ds.columns.items[idx].label = try a.dupe(u8, l);
            ds.columns.items[idx].len = c.len;
        }
        try ds.rows.ensureTotalCapacity(a, src.rows.items.len);
        for (src.rows.items) |r| try ds.appendRow(r);
        return ds;
    }

    /// Adopt an externally created arena (e.g. a `.sas7bdat` read buffer plus its
    /// zero-copy parsed `Dataset`) so `deinit()` frees both together.
    pub fn adoptOwnedArena(self: *Dataset, oa: *std.heap.ArenaAllocator, backing: std.mem.Allocator) void {
        self.owned_arena = oa;
        self.backing = backing;
    }

    /// Release this dataset's owned arena if it has one (no-op otherwise).
    pub fn deinit(self: *Dataset) void {
        const oa = self.owned_arena orelse return;
        const bk = self.backing orelse return;
        // Copy handles to stack before deinit because `self` may reside in `oa`.
        oa.deinit();
        bk.destroy(oa);
    }

    pub fn stamp(self: *Dataset) void {
        const now = nowDatetime();
        if (self.crdate == null) {
            self.crdate = now;
            self.modate = now;
        } else if (self.modate == null) self.modate = now;
    }

    pub fn touch(self: *Dataset) void {
        self.modate = nowDatetime();
    }

    fn nowDatetime() f64 {
        const f = @import("functions.zig");
        return @floatFromInt(f.currentSasDate() * 86400 + f.currentSecondOfDay());
    }

    pub fn init(arena: std.mem.Allocator, name: []const u8) Dataset {
        return .{ .arena = arena, .name = name, .columns = .empty, .rows = .empty };
    }

    /// Append a column to the schema (order = column order). Returns its index.
    pub fn addColumn(self: *Dataset, name: []const u8, t: VarType) !usize {
        const owned = try self.arena.dupe(u8, name);
        try self.columns.append(self.arena, .{ .name = owned, .type = t });
        return self.columns.items.len - 1;
    }

    /// Append a column copying `src`'s attributes (format/informat/label/len)
    /// under `name` — which may differ from `src.name` (e.g. a SQL join
    /// requalification). Keeps an output column's attached format alive across
    /// the copy (GH#49). Returns its index.
    pub fn addColumnLike(self: *Dataset, name: []const u8, src: Column) !usize {
        const idx = try self.addColumn(name, src.type);
        if (src.format) |f| self.columns.items[idx].format = try self.arena.dupe(u8, f);
        if (src.informat) |inf| self.columns.items[idx].informat = try self.arena.dupe(u8, inf);
        if (src.label) |l| self.columns.items[idx].label = try self.arena.dupe(u8, l);
        self.columns.items[idx].len = src.len;
        return idx;
    }

    /// Attach a display `format` to a column by name (no-op if absent).
    /// Dupes into `self.arena` so metadata never dangles across step arenas.
    pub fn setFormat(self: *Dataset, name: []const u8, fmt: []const u8) void {
        if (self.indexOf(name)) |i| self.columns.items[i].format = self.arena.dupe(u8, fmt) catch return;
    }

    /// Attach a read `informat` to a column by name (no-op if absent).
    /// Dupes into `self.arena` so metadata never dangles across step arenas.
    pub fn setInformat(self: *Dataset, name: []const u8, inf: []const u8) void {
        if (self.indexOf(name)) |i| self.columns.items[i].informat = self.arena.dupe(u8, inf) catch return;
    }

    /// Attach a variable `label` to a column by name (no-op if absent).
    /// Dupes into `self.arena` so metadata never dangles across step arenas.
    pub fn setLabel(self: *Dataset, name: []const u8, label: []const u8) void {
        if (self.indexOf(name)) |i| self.columns.items[i].label = self.arena.dupe(u8, label) catch return;
    }

    /// Record a char column's declared length (LENGTH statement) by name.
    pub fn setLen(self: *Dataset, name: []const u8, len: usize) void {
        if (self.indexOf(name)) |i| self.columns.items[i].len = len;
    }

    /// Index of a column by case-insensitive name, or null.
    pub fn indexOf(self: *const Dataset, name: []const u8) ?usize {
        for (self.columns.items, 0..) |c, i| {
            if (std.ascii.eqlIgnoreCase(c.name, name)) return i;
        }
        return null;
    }

    /// Append one observation. `values` must align to the schema (one per
    /// column, in order); char bytes are duped so the row outlives its source.
    pub fn appendRow(self: *Dataset, values: []const Value) !void {
        std.debug.assert(values.len == self.columns.items.len);
        const cells = try self.arena.alloc(Value, values.len);
        for (values, 0..) |v, i| {
            cells[i] = switch (v) {
                .num => v,
                .str => |s| .{ .str = try self.arena.dupe(u8, s) },
            };
        }
        try self.rows.append(self.arena, cells);
    }

    pub fn rowCount(self: *const Dataset) usize {
        return self.rows.items.len;
    }

    /// The i-th observation, aligned to `columns`.
    pub fn row(self: *const Dataset, i: usize) []const Value {
        return self.rows.items[i];
    }
};

test "build schema, append rows, read back" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var ds = Dataset.init(arena.allocator(), "work.people");

    _ = try ds.addColumn("Name", .char);
    _ = try ds.addColumn("Age", .num);
    try std.testing.expectEqual(@as(usize, 1), ds.indexOf("age").?); // case-insensitive

    try ds.appendRow(&.{ .{ .str = "Ann" }, .{ .num = 30 } });
    try ds.appendRow(&.{ .{ .str = "Bo" }, Value.missing });

    try std.testing.expectEqual(@as(usize, 2), ds.rowCount());
    try std.testing.expectEqualStrings("Ann", ds.row(0)[ds.indexOf("Name").?].str);
    try std.testing.expectEqual(@as(f64, 30), ds.row(0)[1].num);
    try std.testing.expect(ds.row(1)[1].isMissing());
}

test "appended row owns its char bytes (survives source mutation)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var ds = Dataset.init(a, "work.t");
    _ = try ds.addColumn("s", .char);

    // a mutable buffer standing in for a PDV cell that gets overwritten
    var buf = [_]u8{ 'h', 'i' };
    try ds.appendRow(&.{.{ .str = &buf }});
    buf = [_]u8{ 'y', 'o' }; // clobber the source after snapshotting

    try std.testing.expectEqualStrings("hi", ds.row(0)[0].str); // dataset kept its own copy
}
