//! ZIP archive reader — the ONE central-directory parser in the tree. Two
//! consumers: PROC IMPORT DBMS=XLSX (proc.zig; an .xlsx is a ZIP of XML) and
//! the FILENAME ZIP access method (FEAT-filenamezip, GH#139: INFILE on a
//! member, DOPEN/DREAD's member list, FCOPY of a member).
//!
//! Read side only, over an archive already held in memory.
//! ponytail: the whole archive is one slice (io.readFileRaw) — no streaming.
//! Fine for the downloads this serves; a multi-gigabyte archive needs a
//! seeking reader, which is also where Zip64 support would start.
//!
//! Fail LOUD: reading the wrong bytes out of an archive silently is the worst
//! outcome, so everything this reader cannot read EXACTLY is a named error
//! that every caller reports — Zip64 sizes/offsets, an encrypted member, a
//! compression method other than stored (0) and deflate (8), any offset or
//! length that leaves the archive, and a member whose CRC-32 or inflated
//! length disagrees with its directory entry.

const std = @import("std");

pub const Error = error{
    /// No end-of-central-directory record: not a ZIP archive at all.
    NotZip,
    /// The archive uses Zip64 records (64-bit sizes, offsets or entry count).
    Zip64,
    /// The member is encrypted (general-purpose flag bit 0).
    Encrypted,
    /// The member's compression method is neither stored nor deflate.
    Method,
    /// A record points outside the archive, a signature is wrong, or the
    /// extracted bytes fail their length or CRC-32 check.
    Corrupt,
    OutOfMemory,
};

/// One central-directory entry. `name` is the member name exactly as stored
/// (a directory entry ends in `/`) and aliases the archive bytes.
pub const Entry = struct {
    name: []const u8,
    method: u16,
    flags: u16,
    crc32: u32,
    compressed_size: usize,
    size: usize,
    /// Offset of the member's local file header.
    header_offset: usize,
};

const eocd_sig = [_]u8{ 'P', 'K', 5, 6 };
const eocd64_locator_sig = [_]u8{ 'P', 'K', 6, 7 };
const central_sig = [_]u8{ 'P', 'K', 1, 2 };
const local_sig = [_]u8{ 'P', 'K', 3, 4 };

fn rd16(b: []const u8, o: usize) u16 {
    return std.mem.readInt(u16, b[o..][0..2], .little);
}
fn rd32(b: []const u8, o: usize) u32 {
    return std.mem.readInt(u32, b[o..][0..4], .little);
}

/// The archive's members in ARCHIVE order (the order of the central
/// directory, which is the order real SAS 9.4M9 DREAD returns), directory
/// entries included.
pub fn entries(arena: std.mem.Allocator, zip: []const u8) Error![]Entry {
    // End-of-central-directory: scan back for its signature (a trailing
    // archive comment may follow the 22-byte record).
    if (zip.len < 22) return error.NotZip;
    var p: usize = zip.len - 22;
    while (!std.mem.eql(u8, zip[p..][0..4], &eocd_sig)) {
        if (p == 0) return error.NotZip;
        p -= 1;
    }
    const count = rd16(zip, p + 10);
    const cd_size = rd32(zip, p + 12);
    const cd_offset = rd32(zip, p + 16);
    // Zip64: a locator record sits just before this one, and the 16/32-bit
    // fields that overflowed hold all-ones.
    if (p >= 20 and std.mem.eql(u8, zip[p - 20 ..][0..4], &eocd64_locator_sig)) return error.Zip64;
    if (count == 0xFFFF or cd_size == 0xFFFF_FFFF or cd_offset == 0xFFFF_FFFF) return error.Zip64;

    var list: std.ArrayList(Entry) = .empty;
    var cd: usize = cd_offset;
    var e: usize = 0;
    while (e < count) : (e += 1) {
        if (cd > zip.len or zip.len - cd < 46) return error.Corrupt;
        if (!std.mem.eql(u8, zip[cd..][0..4], &central_sig)) return error.Corrupt;
        const name_len: usize = rd16(zip, cd + 28);
        const extra_len: usize = rd16(zip, cd + 30);
        const comment_len: usize = rd16(zip, cd + 32);
        const next = cd + 46 + name_len + extra_len + comment_len;
        if (next > zip.len) return error.Corrupt;
        const ent: Entry = .{
            .name = zip[cd + 46 ..][0..name_len],
            .flags = rd16(zip, cd + 8),
            .method = rd16(zip, cd + 10),
            .crc32 = rd32(zip, cd + 16),
            .compressed_size = rd32(zip, cd + 20),
            .size = rd32(zip, cd + 24),
            .header_offset = rd32(zip, cd + 42),
        };
        if (ent.compressed_size == 0xFFFF_FFFF or ent.size == 0xFFFF_FFFF or ent.header_offset == 0xFFFF_FFFF)
            return error.Zip64;
        try list.append(arena, ent);
        cd = next;
    }
    return list.items;
}

/// The entry named exactly `name` — member names are case-sensitive and are
/// not normalized (real SAS 9.4M9: `A.CSV` and `./a.csv` do not find `a.csv`).
pub fn find(list: []const Entry, name: []const u8) ?Entry {
    for (list) |e| if (std.mem.eql(u8, e.name, name)) return e;
    return null;
}

/// The member's bytes, decompressed and checked against the directory's
/// length and CRC-32. A stored member aliases the archive.
pub fn extract(arena: std.mem.Allocator, zip: []const u8, e: Entry) Error![]const u8 {
    if (e.flags & 1 != 0) return error.Encrypted;
    if (e.method != 0 and e.method != 8) return error.Method;
    // The local header carries its own (independent) name and extra lengths;
    // the sizes come from the central directory, which is authoritative even
    // when the local header defers them to a data descriptor.
    const lho = e.header_offset;
    if (lho > zip.len or zip.len - lho < 30) return error.Corrupt;
    if (!std.mem.eql(u8, zip[lho..][0..4], &local_sig)) return error.Corrupt;
    const start = lho + 30 + @as(usize, rd16(zip, lho + 26)) + @as(usize, rd16(zip, lho + 28));
    if (start > zip.len or zip.len - start < e.compressed_size) return error.Corrupt;
    const data = zip[start..][0..e.compressed_size];
    const out: []const u8 = if (e.method == 0) blk: {
        if (e.compressed_size != e.size) return error.Corrupt;
        break :blk data;
    } else try inflateRaw(arena, data, e.size);
    if (std.hash.Crc32.hash(out) != e.crc32) return error.Corrupt;
    return out;
}

/// One member by exact name, decompressed; null when the archive has no such
/// member.
pub fn member(arena: std.mem.Allocator, zip: []const u8, name: []const u8) Error!?[]const u8 {
    const e = find(try entries(arena, zip), name) orelse return null;
    return try extract(arena, zip, e);
}

/// Inflate a raw deflate stream that must produce exactly `expected` bytes.
fn inflateRaw(arena: std.mem.Allocator, comp: []const u8, expected: usize) Error![]u8 {
    const out = try arena.alloc(u8, expected);
    var in: std.Io.Reader = .fixed(comp);
    var window: [std.compress.flate.max_window_len]u8 = undefined;
    var dc: std.compress.flate.Decompress = .init(&in, .raw, &window);
    var w: std.Io.Writer = .fixed(out);
    const n = dc.reader.streamRemaining(&w) catch return error.Corrupt;
    if (n != expected) return error.Corrupt;
    return out;
}

/// What a caller says about an archive it cannot read: the words after
/// "ZIP archive <path>: ". Null for `OutOfMemory`.
pub fn describe(err: Error) ?[]const u8 {
    return switch (err) {
        error.NotZip => "not a ZIP archive",
        error.Zip64 => "Zip64 archives are not supported",
        error.Encrypted => "encrypted members are not supported",
        error.Method => "the member's compression method is not supported (stored and deflate only)",
        error.Corrupt => "the archive is damaged (a record, length or CRC-32 does not check)",
        error.OutOfMemory => null,
    };
}

// ── tests ────────────────────────────────────────────────────────────────
// The archives are the committed FEAT-filenamezip fixtures under
// tests/corpus/includes/ (invented data, built with Python's zipfile by a
// script kept outside the repo); `zig build test` runs from the repo root.

const t = std.testing;
const fixture_dir = "tests/corpus/includes/";
fn fixture(a: std.mem.Allocator, comptime name: []const u8) ![]const u8 {
    return std.Io.Dir.cwd().readFileAlloc(std.Io.Threaded.global_single_threaded.io(), fixture_dir ++ name, a, .limited(1 << 20));
}

test "FEAT-filenamezip: the central directory lists members in archive order, directory entries included" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const main_zip = try fixture(arena.allocator(), "zip_main.zip");
    const list = try entries(arena.allocator(), main_zip);
    const want = [_][]const u8{ "z_last.txt", "a.csv", "meta/", "meta/b.txt", "deep/er/c.csv", "my file.txt", "empty.txt", "bom.csv", "crlf.csv", "nonl.txt", "Upper.CSV", "metadata.txt" };
    try t.expectEqual(want.len, list.len);
    for (want, list) |w, e| try t.expectEqualStrings(w, e.name);
}

test "FEAT-filenamezip: stored and deflated members extract byte-exact; names match exactly" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const main_zip = try fixture(a, "zip_main.zip");
    try t.expectEqualStrings("x,y\n1,2\n3,4\n", (try member(a, main_zip, "a.csv")).?); // deflate
    try t.expectEqualStrings("hello\n", (try member(a, main_zip, "meta/b.txt")).?); // stored
    try t.expectEqualStrings("", (try member(a, main_zip, "empty.txt")).?);
    try t.expectEqualStrings("", (try member(a, main_zip, "meta/")).?);
    try t.expectEqualStrings("\xEF\xBB\xBFk,n\none,1\ntwo,2\n", (try member(a, main_zip, "bom.csv")).?);
    try t.expectEqualStrings("p,q\r\n5,6\r\n7,8\r\n", (try member(a, main_zip, "crlf.csv")).?);
    try t.expect(try member(a, main_zip, "A.CSV") == null);
    try t.expect(try member(a, main_zip, "./a.csv") == null);
    try t.expect(try member(a, main_zip, "meta") == null);
}

test "FEAT-filenamezip: Zip64, encrypted, unsupported-method, damaged and non-ZIP archives are each refused by name" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const main_zip = try fixture(a, "zip_main.zip");
    try t.expectError(error.NotZip, entries(a, try fixture(a, "zip_notzip.zip")));
    try t.expectError(error.NotZip, entries(a, ""));
    try t.expectError(error.Zip64, entries(a, try fixture(a, "zip_zip64.zip")));
    try t.expectError(error.Encrypted, member(a, try fixture(a, "zip_encrypted.zip"), "a.csv"));
    try t.expectError(error.Method, member(a, try fixture(a, "zip_bzip2.zip"), "a.csv"));
    // the listing of an encrypted / bzip2 archive is still exact (real SAS
    // lists them too: DNUM is 1 for each)
    try t.expectEqual(@as(usize, 1), (try entries(a, try fixture(a, "zip_bzip2.zip"))).len);
    try t.expectEqual(@as(usize, 0), (try entries(a, try fixture(a, "zip_empty.zip"))).len);
    // one flipped data byte: the CRC-32 check catches a stored member, and
    // the inflater or the CRC a deflated one
    const bad = try a.dupe(u8, main_zip);
    const at = std.mem.indexOf(u8, bad, "hello").?;
    bad[at] = 'j';
    try t.expectError(error.Corrupt, member(a, bad, "meta/b.txt"));
    try t.expectEqualStrings("x,y\n1,2\n3,4\n", (try member(a, bad, "a.csv")).?);
    // a truncated archive loses its directory
    try t.expectError(error.NotZip, entries(a, main_zip[0 .. main_zip.len - 30]));
}
