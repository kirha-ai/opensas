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
    /// CONTENTS "Validated": true when a sort made the record (PROC SORT, PROC
    /// SQL), false when the SORTEDBY= data set option asserted it — SAS then
    /// trusts it without looking at the rows (CONTENTS OUT= SORTED is 0, and
    /// PROC SORT by those keys copies the rows unsorted).
    sorted_validated: bool = true,
    sorted_nodupkey: bool = false,
    sorted_noduprec: bool = false,
    /// The word after `/` in an asserted `sortedby=g / nodupkey` (NODUPKEY,
    /// NODUPREC or a collating sequence name): CONTENTS lists it under
    /// "Collating Sequence", and PROC SORT then sorts instead of trusting the
    /// record. Only meaningful while the record is not validated.
    sorted_collate: ?[]const u8 = null,
    /// CONTENTS CRDATE/MODATE as SAS datetimes: stamped when the object first
    /// enters a library (`stamp`); an in-place change moves only MODATE
    /// (`touch`), PROC SORT in place starts both again.
    /// ponytail: a member read from disk is stamped at load, not with the
    /// file's own times.
    crdate: ?f64 = null,
    modate: ?f64 = null,
    /// GAP-viewsandouts: this member is a PROC SQL view. The rows are the last
    /// result of its query; `Library.find` runs the query again at every lookup,
    /// so they are never the stored state of anything.
    is_view: bool = false,
    /// The view's stored query, opaque here (sql.zig owns the type). It rides
    /// on the member, so a PROC DATASETS rename keeps it.
    view_def: ?*const anyopaque = null,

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
        self.columns.items[idx].format = src.format;
        self.columns.items[idx].informat = src.informat;
        self.columns.items[idx].label = src.label;
        self.columns.items[idx].len = src.len;
        return idx;
    }

    /// Attach a display `format` to a column by name (no-op if absent).
    pub fn setFormat(self: *Dataset, name: []const u8, fmt: []const u8) void {
        if (self.indexOf(name)) |i| self.columns.items[i].format = fmt;
    }

    /// Attach a read `informat` to a column by name (no-op if absent).
    pub fn setInformat(self: *Dataset, name: []const u8, inf: []const u8) void {
        if (self.indexOf(name)) |i| self.columns.items[i].informat = inf;
    }

    /// Attach a variable `label` to a column by name (no-op if absent).
    pub fn setLabel(self: *Dataset, name: []const u8, label: []const u8) void {
        if (self.indexOf(name)) |i| self.columns.items[i].label = label;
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
                // GAP-pdvpadmore: an observation never carries trailing blanks.
                // A data set value is fixed-width in SAS, so they are padding,
                // not data; UPCASE / LEFT / TRANSLATE &c. now return a variable's
                // full width and the listing procedures size a column from the
                // stored bytes. An all-blank value is kept as written.
                .str => |s| blk: {
                    const t = std.mem.trimEnd(u8, s, " ");
                    break :blk .{ .str = try self.arena.dupe(u8, if (t.len > 0) t else s) };
                },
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
