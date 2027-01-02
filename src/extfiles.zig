//! Directory handles and FCOPY (FEAT-filenamezip, GH#139): DOPEN, DNUM, DREAD,
//! DCLOSE and FCOPY. They are the functions that need a fileref's DEVICE, not
//! just its path, so they resolve names through `fileref_info_fn` (main.zig's
//! FILENAME registry) and share one directory-handle table.
//!
//! Scope: a ZIP fileref (the member list of the archive, FCOPY of one member
//! out to a file) and a DISK fileref (the members of a directory, FCOPY
//! between two files). Every rule below is from real SAS 9.4M9 (Linux x64,
//! UTF-8 session, sasrun, 2026-12-31); the corpus fixtures `zip_*.sas` pin
//! them end to end.
//!
//! Named gaps (ERROR, rc 2): FCOPY INTO a ZIP member, FCOPY through a fileref
//! declared with a converting ENCODING=, and any archive zip.zig
//! refuses (Zip64, an encrypted member, a compression method other than
//! stored and deflate, a damaged archive). FCOPY is the record (text) copy
//! only: RECFM=N is refused at its FILENAME statement, so the byte-for-byte
//! form is not reachable.
//!
//! No `Io` here: file access goes through io.zig's raw leaves, which fail
//! where the host has no file system (the wasm demo). There DOPEN returns 0
//! and FCOPY a nonzero code, which are their documented failure results.

const std = @import("std");
const diag = @import("diag.zig");
const eval = @import("eval.zig");
const functions = @import("functions.zig");
const sio = @import("io.zig");
const zip = @import("zip.zig");
const Value = @import("value.zig").Value;

/// What the FILENAME registry knows about a fileref.
pub const FilerefInfo = struct {
    path: []const u8,
    /// FILENAME … ZIP: `path` is the archive.
    zip: bool = false,
    /// MEMBER= of a ZIP fileref.
    member: ?[]const u8 = null,
    /// LRECL= from the FILENAME statement.
    lrecl: ?usize = null,
    /// The fileref carries an ENCODING= that needs converting (anything but
    /// UTF-8; FEAT-encodingopt). Only INFILE and FILE convert.
    converting: bool = false,
};

/// The run's fileref lookup (main.zig installs it; null in unit tests and
/// wherever no FILENAME registry exists, so every name is unassigned).
pub var fileref_info_fn: ?*const fn ([]const u8) ?FilerefInfo = null;

/// Set by the macro processor around a %SYSFUNC call. Real SAS keeps two
/// separate sets of directory ids:
///   - a directory opened in a DATA step is closed when the step ends
///     (`dnum(&id)` in the next step is "Argument 1 … is invalid" and a new
///     DOPEN gets the same id again);
///   - one opened through %SYSFUNC stays open until its DCLOSE, across steps,
///     and a DATA step cannot see it: with macro id 1 open, a step's own
///     DOPEN is ALSO id 1, and the macro's id 1 still answers afterwards.
pub var in_macro: bool = false;

const Handle = struct {
    arena: std.heap.ArenaAllocator,
    names: []const []const u8,
};

// ponytail: 64 directory handles at once in each set. SAS has no documented
// ceiling; a program holding more is a leak, and the 65th DOPEN fails loud
// (rc 2).
const max_handles = 64;
var step_handles: [max_handles]?Handle = @splat(null);
var macro_handles: [max_handles]?Handle = @splat(null);

fn table() *[max_handles]?Handle {
    return if (in_macro) &macro_handles else &step_handles;
}

fn release(slot: *?Handle) void {
    if (slot.*) |*h| h.arena.deinit();
    slot.* = null;
}

/// Drop every handle: a new interpretation starts with none.
pub fn reset() void {
    for (&step_handles) |*slot| release(slot);
    for (&macro_handles) |*slot| release(slot);
    in_macro = false;
}

/// A DATA step ended: the directories it opened and did not close are closed.
/// (Real SAS additionally keeps such a fileref "in use" — see the follow-up
/// note in docs/sas-functions.md; opensas does not model that.)
pub fn closeStepHandles() void {
    for (&step_handles) |*slot| release(slot);
}

fn slotOf(id: f64) ?*?Handle {
    if (!(id >= 1 and id <= max_handles) or id != @floor(id)) return null;
    const slot = &table()[@as(usize, @intFromFloat(id)) - 1];
    return if (slot.* == null) null else slot;
}

fn handleOf(id: f64) ?*Handle {
    const slot = slotOf(id) orelse return null;
    return &slot.*.?;
}

/// The fileref a function was handed: trailing blanks are padding, case does
/// not matter, a leading blank is part of the name (dopen(' z') is 0), and a
/// name over 8 characters is cut to 8 with a NOTE.
fn refName(ev: *eval.Evaluator, comptime routine: []const u8, v: Value) eval.Error![]const u8 {
    const raw = std.mem.trimEnd(u8, try functions.toStr(ev, v), " ");
    if (raw.len <= 8) return raw;
    functions.note(ev, "In a call to the " ++ routine ++ " routine, the fileref {s} exceeds 8 characters, and will be truncated.", .{raw});
    return raw[0..8];
}

fn lookup(name: []const u8) ?FilerefInfo {
    const f = fileref_info_fn orelse return null;
    return f(name);
}

fn unassigned(ev: *eval.Evaluator, name: []const u8) eval.Error![]const u8 {
    const up = try ev.arena.dupe(u8, name);
    _ = std.ascii.upperString(up, name);
    return std.fmt.allocPrint(ev.arena, "ERROR: No logical assign for filename {s}.", .{up});
}

/// An archive zip.zig will not read: a named gap, never a guess at its bytes.
fn zipGap(ev: *eval.Evaluator, path: []const u8, err: zip.Error) eval.Error {
    const what = zip.describe(err) orelse return error.OutOfMemory;
    diag.markGap();
    return ev.diags.fail(error.ExecError, 0, "ZIP archive {s}: {s}", .{ path, what });
}

fn notZipMessage(a: std.mem.Allocator, path: []const u8) ![]const u8 {
    // SAS's own wording, two blanks after the period included.
    return std.fmt.allocPrint(a, "ERROR: The file \"{s}\" exists and is not a zip file.  The output file must be a zip file.", .{path});
}

/// DOPEN(fileref) → a directory id (1, 2, … — the lowest one free), or 0.
///   - unassigned fileref: 0, SYSMSG "ERROR: No logical assign for filename X.";
///   - a ZIP fileref: the archive's members in archive order, directory
///     entries (`meta/`) included; MEMBER= on the fileref does not narrow it.
///     An archive that does not exist: 0 and "NOTE: List Handle Creation
///     Failed." in the log; a file that is not a ZIP: 0, nothing in the log;
///   - a DISK fileref: the directory's members (io.listDirRaw). A path that
///     does not exist or is not a directory: 0, the reason in SYSMSG only;
///   - a second DOPEN of the same fileref is a second, independent id.
/// None of these sets _ERROR_.
pub fn dopen(ev: *eval.Evaluator, args: []const Value) eval.Error!Value {
    if (args.len != 1) return functions.badArity(ev, "dopen", "1", args.len);
    const name = try refName(ev, "DOPEN", args[0]);
    const info = lookup(name) orelse {
        ev.fetch_message = try unassigned(ev, name);
        return functions.numVal(0);
    };
    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    errdefer arena.deinit();
    const a = arena.allocator();
    var names: []const []const u8 = &.{};
    if (info.zip) {
        // The archive bytes are only needed while listing: read them into the
        // caller's arena, copy the names out.
        const bytes = sio.readFileRaw(ev.arena, info.path) orelse {
            functions.note(ev, "List Handle Creation Failed.", .{});
            ev.fetch_message = "ERROR: Logical name is not available.";
            arena.deinit();
            return functions.numVal(0);
        };
        const list = zip.entries(ev.arena, bytes) catch |e| switch (e) {
            error.NotZip => {
                ev.fetch_message = try notZipMessage(ev.arena, info.path);
                arena.deinit();
                return functions.numVal(0);
            },
            else => return zipGap(ev, info.path, e),
        };
        const out = try a.alloc([]const u8, list.len);
        for (list, out) |e, *o| o.* = try a.dupe(u8, e.name);
        names = out;
    } else switch (sio.pathKindRaw(info.path)) {
        .missing => {
            ev.fetch_message = try std.fmt.allocPrint(ev.arena, "ERROR: Physical file does not exist, {s}.", .{info.path});
            arena.deinit();
            return functions.numVal(0);
        },
        .file => {
            ev.fetch_message = try std.fmt.allocPrint(ev.arena, "ERROR: A component of {s} is not a directory.", .{info.path});
            arena.deinit();
            return functions.numVal(0);
        },
        .directory => names = (try sio.listDirRaw(a, info.path)) orelse {
            ev.fetch_message = try std.fmt.allocPrint(ev.arena, "ERROR: Physical file does not exist, {s}.", .{info.path});
            arena.deinit();
            return functions.numVal(0);
        },
    }
    for (table(), 1..) |*slot, id| if (slot.* == null) {
        slot.* = .{ .arena = arena, .names = names };
        ev.fetch_message = "";
        return functions.numVal(@floatFromInt(id));
    };
    diag.markGap();
    return ev.diags.fail(error.ExecError, 0, "DOPEN: more than {d} directories are open at once", .{max_handles});
}

/// DNUM(id) → the member count. An id that is not open (never opened, closed,
/// or opened by a DATA step that has ended): missing, _ERROR_=1 and a NOTE.
pub fn dnum(ev: *eval.Evaluator, args: []const Value) eval.Error!Value {
    if (args.len != 1) return functions.badArity(ev, "dnum", "1", args.len);
    const h = handleOf(functions.toNum(args[0])) orelse {
        functions.note(ev, "Argument 1 to function DNUM is invalid.", .{});
        try ev.setError();
        return Value.missing;
    };
    return functions.numVal(@floatFromInt(h.names.len));
}

/// DREAD(id, n) → the n-th member name, blank when there is none.
///   - an id that is not open: blank, _ERROR_=1, NOTE on argument 1;
///   - n missing or below 1 (0, -1, 0.6): blank, _ERROR_=1, NOTE on argument 2;
///   - n above DNUM: blank, no message, _ERROR_ stays 0;
///   - a fractional n rounds UP (1.5 reads member 2; 2.4, 2.5 and 2.6 all read
///     member 3) — real SAS, a 12-member archive.
pub fn dread(ev: *eval.Evaluator, args: []const Value) eval.Error!Value {
    if (args.len != 2) return functions.badArity(ev, "dread", "2", args.len);
    const h = handleOf(functions.toNum(args[0])) orelse {
        functions.note(ev, "Argument 1 to function DREAD is invalid.", .{});
        try ev.setError();
        return .{ .str = "" };
    };
    const n = functions.toNum(args[1]);
    if (functions.isMiss(n) or n < 1) {
        functions.note(ev, "Argument 2 to function DREAD is invalid.", .{});
        try ev.setError();
        return .{ .str = "" };
    }
    const k = @ceil(n);
    if (k > @as(f64, @floatFromInt(h.names.len))) return .{ .str = "" };
    return .{ .str = try ev.arena.dupe(u8, h.names[@as(usize, @intFromFloat(k)) - 1]) };
}

/// DCLOSE(id) → 0, or 70021 for an id that is not open (no message, _ERROR_
/// stays 0 — real SAS, also for a second DCLOSE of the same id).
pub fn dclose(ev: *eval.Evaluator, args: []const Value) eval.Error!Value {
    if (args.len != 1) return functions.badArity(ev, "dclose", "1", args.len);
    release(slotOf(functions.toNum(args[0])) orelse return functions.numVal(70021));
    return functions.numVal(0);
}

/// FCOPY's warning return code when a record was truncated (real SAS 9.4M9).
const fcopy_truncated: f64 = -7440230;

fn fcopyFail(ev: *eval.Evaluator, rc: f64, comptime fmt: []const u8, args: anytype) eval.Error!Value {
    ev.fetch_message = try std.fmt.allocPrint(ev.arena, fmt, args);
    return functions.numVal(rc);
}

/// FCOPY('from', 'to') → 0, a positive code on an error, a negative one on a
/// warning; SYSMSG() has the text. It copies RECORDS (real SAS, hex dumps of
/// the copies):
///   - a record ends at LF; a CR before it is dropped (`p,q<CR><LF>` copies as
///     `p,q<LF>`), and every record is written with LF — so a last record
///     without a line end gains one, and an empty source makes an empty file;
///   - a ZIP member's bytes are otherwise copied as they are, a leading UTF-8
///     byte order mark INCLUDED (the mark is dropped later, when a DISK INFILE
///     opens the copy). A DISK source loses its mark, as a DISK INFILE does;
///   - trailing blanks and tabs in a record are kept;
///   - a record longer than the source's LRECL (FILENAME LRECL=, else the
///     LRECL system option, 32767) is cut there, and one longer than the
///     target's LRECL is cut on writing: the copy is made, the code is
///     -7440230 and SYSMSG() counts both;
///   - an existing target is replaced.
/// Failures (code, SYSMSG; only the missing member also writes to the log):
///   - either fileref unassigned: 20004 "No logical assign for filename X.";
///   - a ZIP fileref without MEMBER=: 20029 "Insufficient authorization …";
///   - the archive cannot be opened: 10005 "Open failure for …"; a file that
///     is not a ZIP: 10005 `The file "<path>" exists and is not a zip file. …`;
///   - the member is not in the archive: 20006 "Physical file does not exist,
///     <member>." plus the log's "ERROR: Entry <member> in zip file <path>
///     does not exist."; the target is not created;
///   - a DISK source that does not exist: 20006; a directory: 20002;
///   - the target cannot be written: 20006 "Physical file does not exist, …".
pub fn fcopy(ev: *eval.Evaluator, args: []const Value) eval.Error!Value {
    if (args.len != 2) return functions.badArity(ev, "fcopy", "2", args.len);
    const a = ev.arena;
    const from_name = try refName(ev, "FCOPY", args[0]);
    const to_name = try refName(ev, "FCOPY", args[1]);
    const from = lookup(from_name) orelse {
        ev.fetch_message = try unassigned(ev, from_name);
        return functions.numVal(20004);
    };
    const to = lookup(to_name) orelse {
        ev.fetch_message = try unassigned(ev, to_name);
        return functions.numVal(20004);
    };
    if (from.converting or to.converting) {
        // FCOPY here copies bytes record by record; what SAS writes through
        // a fileref declared with a converting ENCODING= was not run.
        diag.markGap();
        return ev.diags.fail(error.ExecError, 0, "FCOPY through a fileref declared with a converting ENCODING= is not supported (the records are not converted)", .{});
    }
    if (to.zip) {
        // Real SAS writes the member (rc 0); opensas has no ZIP writer.
        diag.markGap();
        return ev.diags.fail(error.ExecError, 0, "FCOPY into a ZIP fileref is not supported (the ZIP access method is read-only)", .{});
    }
    var text: []const u8 = undefined;
    if (from.zip) {
        const member = from.member orelse
            return fcopyFail(ev, 20029, "ERROR: Insufficient authorization to access {s}.", .{from.path});
        const bytes = sio.readFileRaw(a, from.path) orelse
            return fcopyFail(ev, 10005, "ERROR: Open failure for {s} during attempt to create a local file handle.", .{from.path});
        const list = zip.entries(a, bytes) catch |e| switch (e) {
            error.NotZip => {
                ev.fetch_message = try notZipMessage(a, from.path);
                return functions.numVal(10005);
            },
            else => return zipGap(ev, from.path, e),
        };
        const entry = zip.find(list, member) orelse {
            // rcErr: SAS's own log ERROR for a condition the program is
            // expected to test through the return code.
            try ev.diags.rcErr(0, "Entry {s} in zip file {s} does not exist.", .{ member, from.path });
            return fcopyFail(ev, 20006, "ERROR: Physical file does not exist, {s}.", .{member});
        };
        text = zip.extract(a, bytes, entry) catch |e| return zipGap(ev, from.path, e);
    } else switch (sio.pathKindRaw(from.path)) {
        .missing => return fcopyFail(ev, 20006, "ERROR: Physical file does not exist, {s}.", .{from.path}),
        .directory => return fcopyFail(ev, 20002, "ERROR: Invalid file, {s}.", .{from.path}),
        .file => text = sio.stripUtf8Bom(sio.readFileRaw(a, from.path) orelse
            return fcopyFail(ev, 20006, "ERROR: Physical file does not exist, {s}.", .{from.path})),
    }
    const in_lrecl = from.lrecl orelse sio.global_lrecl;
    const out_lrecl = to.lrecl orelse sio.global_lrecl;
    var out: std.ArrayList(u8) = .empty;
    try out.ensureTotalCapacity(a, text.len + 1);
    var cut_in: usize = 0;
    var cut_out: usize = 0;
    var rest = text;
    while (rest.len > 0) {
        const nl = std.mem.indexOfScalar(u8, rest, '\n');
        var rec = if (nl) |i| rest[0..i] else rest;
        rest = if (nl) |i| rest[i + 1 ..] else "";
        if (rec.len > 0 and rec[rec.len - 1] == '\r') rec = rec[0 .. rec.len - 1];
        if (rec.len > in_lrecl) {
            rec = rec[0..in_lrecl];
            cut_in += 1;
        }
        if (rec.len > out_lrecl) {
            rec = rec[0..out_lrecl];
            cut_out += 1;
        }
        try out.appendSlice(a, rec);
        try out.append(a, '\n');
    }
    if (!sio.writeFileRaw(to.path, out.items))
        return fcopyFail(ev, 20006, "ERROR: Physical file does not exist, {s}.", .{to.path});
    if (cut_in + cut_out > 0) {
        const up_from = try a.dupe(u8, from_name);
        const up_to = try a.dupe(u8, to_name);
        _ = std.ascii.upperString(up_from, from_name);
        _ = std.ascii.upperString(up_to, to_name);
        return fcopyFail(ev, fcopy_truncated, "WARNING: {d} records were truncated when the FCOPY function read from fileref {s}. {d} records were truncated when the FCOPY function wrote to fileref {s}. To prevent the truncation of records in future operations, you can increase the amount of space needed to accommodate the records by using the LRECL= system option or the LRECL= option in the FILENAME statement.", .{ cut_in, up_from, cut_out, up_to });
    }
    ev.fetch_message = "";
    return functions.numVal(0);
}

// ── tests ────────────────────────────────────────────────────────────────

const t = std.testing;
const Pdv = @import("pdv.zig").Pdv;

const TestRefs = struct {
    var out_path: []const u8 = "";
    fn find(name: []const u8) ?FilerefInfo {
        const eqi = std.ascii.eqlIgnoreCase;
        if (eqi(name, "z")) return .{ .path = "tests/corpus/includes/zip_main.zip", .zip = true };
        if (eqi(name, "zm")) return .{ .path = "tests/corpus/includes/zip_main.zip", .zip = true, .member = "crlf.csv" };
        if (eqi(name, "zbom")) return .{ .path = "tests/corpus/includes/zip_main.zip", .zip = true, .member = "bom.csv" };
        if (eqi(name, "zno")) return .{ .path = "tests/corpus/includes/zip_main.zip", .zip = true, .member = "nosuch.csv" };
        if (eqi(name, "znl")) return .{ .path = "tests/corpus/includes/zip_main.zip", .zip = true, .member = "nonl.txt", .lrecl = 3 };
        if (eqi(name, "zx")) return .{ .path = "tests/corpus/includes/no_such_archive.zip", .zip = true, .member = "a.csv" };
        if (eqi(name, "zn")) return .{ .path = "tests/corpus/includes/zip_notzip.zip", .zip = true };
        if (eqi(name, "z64")) return .{ .path = "tests/corpus/includes/zip_zip64.zip", .zip = true, .member = "a.csv" };
        if (eqi(name, "zenc")) return .{ .path = "tests/corpus/includes/zip_encrypted.zip", .zip = true, .member = "a.csv" };
        if (eqi(name, "zbz")) return .{ .path = "tests/corpus/includes/zip_bzip2.zip", .zip = true, .member = "a.csv" };
        if (eqi(name, "out")) return .{ .path = out_path };
        if (eqi(name, "dir")) return .{ .path = "tests/corpus/includes" };
        if (eqi(name, "nodir")) return .{ .path = "tests/corpus/includes/no_such_dir" };
        return null;
    }
};

const Harness = struct {
    arena: std.heap.ArenaAllocator,
    pdv: Pdv = undefined,
    diags: diag.Diagnostics = undefined,
    ev: eval.Evaluator = undefined,
    fn init(self: *Harness) void {
        const a = self.arena.allocator();
        self.pdv = Pdv.init(a);
        self.diags = diag.Diagnostics.init(a);
        self.ev = .{ .arena = a, .pdv = &self.pdv, .diags = &self.diags, .call_fn = &functions.dispatch };
        reset();
        fileref_info_fn = TestRefs.find;
    }
    fn deinit(self: *Harness) void {
        reset();
        fileref_info_fn = null;
        diag.resetGap();
        self.arena.deinit();
    }
    fn log(self: *Harness) []const u8 {
        var buf: std.ArrayList(u8) = .empty;
        for (self.diags.list.items) |d| {
            buf.appendSlice(self.arena.allocator(), d.message) catch {};
            buf.append(self.arena.allocator(), '\n') catch {};
        }
        return buf.items;
    }
};

fn num(x: f64) Value {
    return .{ .num = x };
}
fn str(s: []const u8) Value {
    return .{ .str = s };
}

test "FEAT-filenamezip: DOPEN/DNUM/DREAD/DCLOSE list a ZIP archive in archive order; bad ids and positions follow SAS" {
    var h: Harness = .{ .arena = std.heap.ArenaAllocator.init(t.allocator) };
    h.init();
    defer h.deinit();
    const ev = &h.ev;
    const id = (try dopen(ev, &.{str("z  ")})).num; // trailing blanks are padding
    try t.expectEqual(@as(f64, 1), id);
    try t.expectEqual(@as(f64, 12), (try dnum(ev, &.{num(id)})).num);
    try t.expectEqualStrings("z_last.txt", (try dread(ev, &.{ num(id), num(1) })).str);
    try t.expectEqualStrings("meta/", (try dread(ev, &.{ num(id), num(3) })).str);
    try t.expectEqualStrings("my file.txt", (try dread(ev, &.{ num(id), num(6) })).str);
    try t.expectEqualStrings("a.csv", (try dread(ev, &.{ num(id), num(1.5) })).str); // rounds up
    try t.expectEqualStrings("meta/", (try dread(ev, &.{ num(id), num(2.4) })).str);
    try t.expectEqualStrings("", (try dread(ev, &.{ num(id), num(13) })).str); // silent
    try t.expectEqualStrings("", (try dread(ev, &.{ num(id), num(12.4) })).str);
    try t.expectEqual(@as(usize, 0), h.diags.list.items.len);
    try t.expectEqualStrings("", (try dread(ev, &.{ num(id), num(0) })).str);
    try t.expectEqualStrings("", (try dread(ev, &.{ num(id), num(0.6) })).str);
    try t.expectEqualStrings("", (try dread(ev, &.{ num(id), Value.missing })).str);
    try t.expectEqual(@as(usize, 3), h.diags.list.items.len);
    try t.expect(std.mem.indexOf(u8, h.log(), "Argument 2 to function DREAD is invalid.") != null);
    // a second DOPEN is a second id; the lowest free id is reused
    try t.expectEqual(@as(f64, 2), (try dopen(ev, &.{str("Z")})).num);
    try t.expectEqual(@as(f64, 0), (try dclose(ev, &.{num(1)})).num);
    try t.expectEqual(@as(f64, 70021), (try dclose(ev, &.{num(1)})).num);
    try t.expect(functions.isMiss((try dnum(ev, &.{num(1)})).num));
    try t.expectEqualStrings("", (try dread(ev, &.{ num(1), num(1) })).str);
    try t.expectEqual(@as(f64, 1), (try dopen(ev, &.{str("zm")})).num); // MEMBER= does not narrow the list
    try t.expectEqual(@as(f64, 12), (try dnum(ev, &.{num(1)})).num);
    try t.expectEqual(@as(f64, 70021), (try dclose(ev, &.{num(99)})).num);
    try t.expectEqual(@as(f64, 70021), (try dclose(ev, &.{Value.missing})).num);
    try t.expectEqual(@as(f64, 70021), (try dclose(ev, &.{num(0)})).num);
}

test "FEAT-filenamezip: DOPEN failures return 0 with SAS's SYSMSG text; step handles close at step end, %SYSFUNC handles stay" {
    var h: Harness = .{ .arena = std.heap.ArenaAllocator.init(t.allocator) };
    h.init();
    defer h.deinit();
    const ev = &h.ev;
    try t.expectEqual(@as(f64, 0), (try dopen(ev, &.{str("undefd")})).num);
    try t.expectEqualStrings("ERROR: No logical assign for filename UNDEFD.", ev.fetch_message);
    try t.expectEqual(@as(f64, 0), (try dopen(ev, &.{str(" z")})).num); // a leading blank is part of the name
    try t.expectEqual(@as(usize, 0), h.diags.list.items.len);
    try t.expectEqual(@as(f64, 0), (try dopen(ev, &.{str("zx")})).num);
    try t.expectEqualStrings("ERROR: Logical name is not available.", ev.fetch_message);
    try t.expectEqualStrings("List Handle Creation Failed.\n", h.log());
    try t.expectEqual(@as(f64, 0), (try dopen(ev, &.{str("zn")})).num);
    try t.expectEqualStrings("ERROR: The file \"tests/corpus/includes/zip_notzip.zip\" exists and is not a zip file.  The output file must be a zip file.", ev.fetch_message);
    try t.expectEqual(@as(usize, 1), h.diags.list.items.len);
    try t.expectEqual(@as(f64, 0), (try dopen(ev, &.{str("nodir")})).num);
    try t.expectEqualStrings("ERROR: Physical file does not exist, tests/corpus/includes/no_such_dir.", ev.fetch_message);
    // a name over 8 characters is cut to 8, with a NOTE
    try t.expectEqual(@as(f64, 0), (try dopen(ev, &.{str("nosuchref")})).num);
    try t.expectEqualStrings("ERROR: No logical assign for filename NOSUCHRE.", ev.fetch_message);
    try t.expect(std.mem.indexOf(u8, h.log(), "In a call to the DOPEN routine, the fileref nosuchref exceeds 8 characters, and will be truncated.") != null);
    // Zip64: a named gap, not a member list
    try t.expectError(error.ExecError, dopen(ev, &.{str("z64")}));
    try t.expect(std.mem.indexOf(u8, h.log(), "Zip64 archives are not supported") != null);
    try t.expect(diag.stepGapHit());

    // a DISK directory: names sorted, dot-files left out
    const d = (try dopen(ev, &.{str("dir")})).num;
    try t.expectEqual(@as(f64, 1), d);
    const n = (try dnum(ev, &.{num(d)})).num;
    try t.expect(n >= 8);
    var prev: []const u8 = "";
    var k: f64 = 1;
    while (k <= n) : (k += 1) {
        const m = (try dread(ev, &.{ num(d), num(k) })).str;
        try t.expect(m.len > 0 and m[0] != '.');
        try t.expect(std.mem.lessThan(u8, prev, m));
        prev = m;
    }
    // two id sets: the macro's id 1 and the step's id 1 are different
    // directories; the step's goes at the step's end, the macro's stays
    in_macro = true;
    const mid = (try dopen(ev, &.{str("z")})).num;
    in_macro = false;
    try t.expectEqual(@as(f64, 1), mid);
    try t.expectEqual(n, (try dnum(ev, &.{num(1)})).num); // the step sees its own id 1
    closeStepHandles();
    try t.expect(functions.isMiss((try dnum(ev, &.{num(d)})).num));
    try t.expectEqual(@as(f64, 1), (try dopen(ev, &.{str("zm")})).num);
    in_macro = true;
    try t.expectEqual(@as(f64, 12), (try dnum(ev, &.{num(mid)})).num);
    try t.expectEqual(@as(f64, 0), (try dclose(ev, &.{num(mid)})).num);
    try t.expectEqual(@as(f64, 70021), (try dclose(ev, &.{num(mid)})).num);
    in_macro = false;
}

test "FEAT-filenamezip: FCOPY copies a member's records out to a file; failures carry SAS's code and SYSMSG" {
    var h: Harness = .{ .arena = std.heap.ArenaAllocator.init(t.allocator) };
    h.init();
    defer h.deinit();
    const ev = &h.ev;
    const a = h.arena.allocator();
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    TestRefs.out_path = try std.fs.path.join(a, &.{ try tmp.dir.realPathFileAlloc(t.io, ".", a), "copy.out" });

    // CRLF records are written with LF (real SAS: 702C710A352C360A372C380A)
    try t.expectEqual(@as(f64, 0), (try fcopy(ev, &.{ str("zm"), str("out") })).num);
    try t.expectEqualStrings("", ev.fetch_message);
    try t.expectEqualStrings("p,q\n5,6\n7,8\n", sio.readFileRaw(a, TestRefs.out_path).?);
    // a member's byte order mark is copied (real SAS: EFBBBF6B2C6E0A…)
    try t.expectEqual(@as(f64, 0), (try fcopy(ev, &.{ str("zbom"), str("out") })).num);
    try t.expectEqualStrings("\xEF\xBB\xBFk,n\none,1\ntwo,2\n", sio.readFileRaw(a, TestRefs.out_path).?);
    // LRECL=3 on the source cuts both records, the last gains its line end
    try t.expectEqual(fcopy_truncated, (try fcopy(ev, &.{ str("znl"), str("out") })).num);
    try t.expectEqualStrings("fir\nlas\n", sio.readFileRaw(a, TestRefs.out_path).?);
    try t.expect(std.mem.startsWith(u8, ev.fetch_message, "WARNING: 2 records were truncated when the FCOPY function read from fileref ZNL. 0 records were truncated when the FCOPY function wrote to fileref OUT. To prevent"));
    // DISK to DISK: the same file onto itself keeps its records
    try t.expectEqual(@as(f64, 0), (try fcopy(ev, &.{ str("out"), str("out") })).num);
    try t.expectEqualStrings("fir\nlas\n", sio.readFileRaw(a, TestRefs.out_path).?);

    try t.expectEqual(@as(f64, 20004), (try fcopy(ev, &.{ str("zm"), str("nodst") })).num);
    try t.expectEqualStrings("ERROR: No logical assign for filename NODST.", ev.fetch_message);
    try t.expectEqual(@as(f64, 20004), (try fcopy(ev, &.{ str("nosrc"), str("out") })).num);
    try t.expectEqualStrings("ERROR: No logical assign for filename NOSRC.", ev.fetch_message);
    try t.expectEqual(@as(f64, 20029), (try fcopy(ev, &.{ str("z"), str("out") })).num);
    try t.expectEqualStrings("ERROR: Insufficient authorization to access tests/corpus/includes/zip_main.zip.", ev.fetch_message);
    try t.expectEqual(@as(f64, 10005), (try fcopy(ev, &.{ str("zx"), str("out") })).num);
    try t.expectEqualStrings("ERROR: Open failure for tests/corpus/includes/no_such_archive.zip during attempt to create a local file handle.", ev.fetch_message);
    try t.expectEqual(@as(f64, 20002), (try fcopy(ev, &.{ str("dir"), str("out") })).num);
    try t.expectEqual(@as(f64, 20006), (try fcopy(ev, &.{ str("nodir"), str("out") })).num);
    try t.expectEqual(@as(usize, 0), h.diags.list.items.len);
    // the missing member is the one failure that also writes to the log
    try t.expectEqual(@as(f64, 20006), (try fcopy(ev, &.{ str("zno"), str("out") })).num);
    try t.expectEqualStrings("ERROR: Physical file does not exist, nosuch.csv.", ev.fetch_message);
    try t.expectEqualStrings("Entry nosuch.csv in zip file tests/corpus/includes/zip_main.zip does not exist.\n", h.log());
    try t.expect(!diag.stepGapHit());

    // refused, never copied wrongly: an encrypted member, bzip2, Zip64, a ZIP target
    try t.expectError(error.ExecError, fcopy(ev, &.{ str("zenc"), str("out") }));
    try t.expectError(error.ExecError, fcopy(ev, &.{ str("zbz"), str("out") }));
    try t.expectError(error.ExecError, fcopy(ev, &.{ str("z64"), str("out") }));
    try t.expectError(error.ExecError, fcopy(ev, &.{ str("out"), str("zm") }));
    const log = h.log();
    try t.expect(std.mem.indexOf(u8, log, "encrypted members are not supported") != null);
    try t.expect(std.mem.indexOf(u8, log, "compression method is not supported") != null);
    try t.expect(std.mem.indexOf(u8, log, "Zip64 archives are not supported") != null);
    try t.expect(std.mem.indexOf(u8, log, "FCOPY into a ZIP fileref is not supported") != null);
    try t.expect(diag.stepGapHit());
    try t.expectEqualStrings("fir\nlas\n", sio.readFileRaw(a, TestRefs.out_path).?); // the target was not touched
}
