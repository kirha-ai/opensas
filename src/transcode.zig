//! Transcoding between the session encoding (UTF-8, D-038) and the encodings
//! SAS names WLATIN1 and LATIN1. The ONE place for it: KCVT (functions.zig)
//! and the ENCODING= option of INFILE, FILE and FILENAME (FEAT-encodingopt,
//! GH#142) share these tables.
//!
//! Everything here is measured on real SAS 9.4 M9 (Linux, UTF-8 session):
//!
//!   - SAS's LATIN1 is NOT ISO-8859-1 in 0x80-0x9F. `infile ... encoding="latin1"`
//!     over the bytes 80..FF gives exactly what `encoding="wlatin1"` gives
//!     (80 -> E2 82 AC, the euro sign), `file ... encoding="latin1"` writes the
//!     euro sign as 80, and KCVT('80'x,'latin1','utf-8') is E282AC. Both names
//!     are Windows-1252 with the five bytes Windows-1252 leaves undefined
//!     (81 8D 8F 90 9D) mapped to the C1 controls U+0081 ... of the same value.
//!   - To Windows-1252, a character with no byte there (U+0080, U+0085, U+009F,
//!     U+65E5, an emoji ...) becomes ONE substitution byte 1A.
//!   - Bytes that are not UTF-8 become 1A too: a lead byte takes the
//!     continuation bytes that follow it, up to the count it announces, and the
//!     group is one 1A when it is incomplete, overlong or a surrogate
//!     ('a' E2 82 'z' -> 61 1A 7A, 'a' C0 AF 'z' -> 61 1A 7A); a continuation
//!     byte with no lead is one 1A each ('a' A9 A9 'z' -> 61 1A 1A 7A).
const std = @import("std");

/// An encoding opensas converts to or from the session encoding.
pub const Encoding = enum { utf8, cp1252 };

/// What an encoding NAME is: one opensas converts, one SAS accepts and opensas
/// does not convert (a named gap, rc 2), or one SAS itself rejects ("ERROR
/// 24-2: Invalid value for the ENCODING option.", rc 1).
pub const Lookup = union(enum) { enc: Encoding, gap, invalid };

// Names are exact aliases, compared without case: SAS accepts "iso_8859-1"
// and rejects "utf_8", so nothing is normalised. Each alias below was read
// back through INFILE ENCODING= on real SAS with the result its group names.
const utf8_names = [_][]const u8{ "utf-8", "utf8" };
const cp1252_names = [_][]const u8{
    "wlatin1", "cp1252",     "windows-1252", "win1252",  "1252",
    "latin1",  "iso-8859-1", "iso8859-1",    "iso88591", "iso_8859-1",
    "l1",      "cp819",
};

/// Encoding names SAS 9.4 M9 accepts on INFILE ENCODING= that opensas does not
/// convert. ponytail: a probed sample of the names in the SAS National
/// Language Support reference (which is not among the volumes we hold), not
/// its whole table: a valid name missing here is refused as an invalid value
/// (rc 1) instead of as a gap (rc 2). Loud either way; add the name here.
const gap_names = [_][]const u8{
    "ansi", "any", "arabic", "ascii", "asciiany", "big5", "cp-1252", "cp037", "cp1250", "cp1251",
    "cp437", "cp850", "cp932", "cp936", "cp949", "cp950", "csisolatin1", "cyrillic", "dec-cn",
    "dec-jp", "dec-tw", "ebcdic037", "ebcdic1025", "ebcdic1026", "ebcdic1047", "ebcdic1112",
    "ebcdic1122", "ebcdic1130", "ebcdic1137", "ebcdic1140", "ebcdic1141", "ebcdic1142",
    "ebcdic1143", "ebcdic1144", "ebcdic1145", "ebcdic1146", "ebcdic1147", "ebcdic1148",
    "ebcdic1149", "ebcdic1153", "ebcdic1154", "ebcdic1155", "ebcdic1156", "ebcdic1157",
    "ebcdic1158", "ebcdic1160", "ebcdic1164", "ebcdic273", "ebcdic275", "ebcdic277", "ebcdic278",
    "ebcdic280", "ebcdic284", "ebcdic285", "ebcdic297", "ebcdic424", "ebcdic425", "ebcdic500",
    "ebcdic838", "ebcdic870", "ebcdic875", "ebcdicany", "euc-cn", "euc-jp", "euc-kr", "euc-tw",
    "fujitsu-cn", "fujitsu-jp", "fujitsu-ko", "fujitsu-tw", "gb18030", "gb2312", "gbk", "greek",
    "greek8", "hebrew", "hp15-tw", "ibm-037", "ibm-1047", "ibm-819", "ibm-930", "ibm-933",
    "ibm-935", "ibm-937", "ibm-939", "ibm-942", "ibm-949", "ibm037", "ibm437", "ibm819", "ibm850",
    "iso-2022-cn", "iso-2022-jp", "iso-2022-kr", "iso-8859-15", "iso-8859-2", "iso-8859-5",
    "iso-8859-7", "iso-8859-9", "iso-ir-100", "iso8859_1", "latin10", "latin2", "latin3", "latin4",
    "latin5", "latin6", "latin7", "latin8", "latin9", "macarabic", "maccyrillic", "macgreek",
    "machebrew", "maciceland", "macos-1", "macos-2", "macroman", "macromania", "macthai",
    "macturkish", "macukraine", "ms-932", "ms-936", "ms-949", "ms-950", "msdos720", "msdos737",
    "msdos775", "open_ed-037", "open_ed-1025", "open_ed-1026", "open_ed-1047", "open_ed-1112",
    "open_ed-1122", "open_ed-1130", "open_ed-1140", "open_ed-1141", "open_ed-1142", "open_ed-1143",
    "open_ed-1144", "open_ed-1145", "open_ed-1146", "open_ed-1147", "open_ed-1148", "open_ed-1149",
    "open_ed-1153", "open_ed-1154", "open_ed-1155", "open_ed-1156", "open_ed-1157", "open_ed-1158",
    "open_ed-1160", "open_ed-1164", "open_ed-273", "open_ed-275", "open_ed-277", "open_ed-278",
    "open_ed-280", "open_ed-284", "open_ed-285", "open_ed-297", "open_ed-424", "open_ed-425",
    "open_ed-500", "open_ed-838", "open_ed-870", "open_ed-875", "pcoem1129", "pcoem437",
    "pcoem850", "pcoem852", "pcoem857", "pcoem858", "pcoem860", "pcoem862", "pcoem863", "pcoem864",
    "pcoem865", "pcoem866", "pcoem869", "pcoem874", "pcoem921", "pcoem922", "roman8", "scsu",
    "session", "shift-jis", "thai", "tis-620", "unicode", "unicodebig", "unicodelittle",
    "us-ascii", "utf-16", "utf-16be", "utf-16le", "utf-32", "utf-32be", "utf-32le", "warabic",
    "wbaltic", "wcyrillic", "wgreek", "whebrew", "windows-1250", "windows-1251", "windows-1253",
    "windows-1254", "windows-1255", "windows-1256", "windows-1257", "windows-1258", "windows-874",
    "windows-932", "windows-936", "windows-949", "windows-950", "wlatin2", "wturkish",
    "wvietnamese",
};

fn inList(list: []const []const u8, name: []const u8) bool {
    for (list) |n| if (std.ascii.eqlIgnoreCase(n, name)) return true;
    return false;
}

pub fn lookup(name: []const u8) Lookup {
    if (inList(&utf8_names, name)) return .{ .enc = .utf8 };
    if (inList(&cp1252_names, name)) return .{ .enc = .cp1252 };
    if (inList(&gap_names, name)) return .gap;
    return .invalid;
}

/// The byte SAS writes for a character the target encoding cannot hold.
pub const substitute: u8 = 0x1A;

/// Windows-1252 bytes 0x80..0x9F as code points. 81 8D 8F 90 9D have no
/// character there; SAS maps them to the C1 control of the same value.
const cp1252_high = [32]u16{
    0x20AC, 0x0081, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021,
    0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0x008D, 0x017D, 0x008F,
    0x0090, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014,
    0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0x009D, 0x017E, 0x0178,
};

/// Windows-1252 (SAS WLATIN1 and LATIN1) -> UTF-8. Every byte has a code
/// point, so this direction cannot fail.
pub fn cp1252ToUtf8(a: std.mem.Allocator, s: []const u8) std.mem.Allocator.Error![]const u8 {
    for (s) |b| {
        if (b >= 0x80) break;
    } else return s; // ASCII only: the same bytes
    var out: std.ArrayList(u8) = .empty;
    try out.ensureTotalCapacity(a, s.len + s.len / 2);
    var buf: [4]u8 = undefined;
    for (s) |b| {
        const cp: u21 = if (b >= 0x80 and b <= 0x9F) cp1252_high[b - 0x80] else b;
        const n = std.unicode.utf8Encode(cp, &buf) catch unreachable; // a BMP non-surrogate
        try out.appendSlice(a, buf[0..n]);
    }
    return out.items;
}

fn cp1252Byte(cp: u21) ?u8 {
    if (cp < 0x80 or (cp >= 0xA0 and cp <= 0xFF)) return @intCast(cp);
    for (cp1252_high, 0..) |h, i| if (h == cp) return @intCast(0x80 + i);
    return null;
}

/// UTF-8 -> Windows-1252. `lossy` is set (never cleared) when a substitution
/// byte was written: FILE warns then ("A character that could not be
/// transcoded was encountered."), KCVT says nothing.
pub fn utf8ToCp1252(a: std.mem.Allocator, s: []const u8, lossy: *bool) std.mem.Allocator.Error![]const u8 {
    for (s) |b| {
        if (b >= 0x80) break;
    } else return s; // ASCII only: the same bytes
    var out: std.ArrayList(u8) = .empty;
    try out.ensureTotalCapacity(a, s.len);
    var i: usize = 0;
    while (i < s.len) {
        const b0 = s[i];
        if (b0 < 0x80) {
            out.appendAssumeCapacity(b0);
            i += 1;
            continue;
        }
        const want: usize = if (b0 >= 0xC0 and b0 <= 0xDF) 2 else if (b0 >= 0xE0 and b0 <= 0xEF) 3 else if (b0 >= 0xF0 and b0 <= 0xF7) 4 else 1;
        var end = i + 1;
        while (end < s.len and end < i + want and s[end] & 0xC0 == 0x80) end += 1;
        const byte: ?u8 = blk: {
            if (want == 1 or end - i != want) break :blk null; // stray or incomplete
            const cp = std.unicode.utf8Decode(s[i..end]) catch break :blk null; // overlong, surrogate
            break :blk cp1252Byte(cp);
        };
        if (byte == null) lossy.* = true;
        out.appendAssumeCapacity(byte orelse substitute);
        i = end;
    }
    return out.items;
}

test "FEAT-encodingopt: encoding names are the aliases SAS 9.4 M9 accepts" {
    const t = std.testing;
    // Real SAS, INFILE ENCODING=<name>: each of these ran clean.
    for ([_][]const u8{ "utf-8", "UTF8", "Utf-8" }) |n| try t.expectEqual(Lookup{ .enc = .utf8 }, lookup(n));
    for ([_][]const u8{ "wlatin1", "WLATIN1", "cp1252", "windows-1252", "1252", "latin1", "iso-8859-1", "iso88591", "l1" }) |n|
        try t.expectEqual(Lookup{ .enc = .cp1252 }, lookup(n));
    // Accepted by SAS, not converted here.
    for ([_][]const u8{ "latin9", "wlatin2", "utf-16le", "shift-jis", "open_ed-1047", "us-ascii", "any" }) |n| try t.expectEqual(Lookup.gap, lookup(n));
    // "ERROR 24-2: Invalid value for the ENCODING option." on real SAS.
    for ([_][]const u8{ "bogus", "", "utf_8", "wlatin 1", "ms-ansi", "ibm-1252", "sasutf8", "latin-1" }) |n| try t.expectEqual(Lookup.invalid, lookup(n));
}

test "FEAT-encodingopt: Windows-1252 both ways, bytes from SAS 9.4 M9" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // `infile ... encoding="wlatin1"` (and "latin1") over 80 81 85 8D 93 9D A4 E9 41.
    try t.expectEqualStrings("\xE2\x82\xAC\xC2\x81\xE2\x80\xA6\xC2\x8D\xE2\x80\x9C\xC2\x9D\xC2\xA4\xC3\xA9A", try cp1252ToUtf8(a, "\x80\x81\x85\x8D\x93\x9D\xA4\xE9A"));
    // Every byte 80..FF comes back through the other direction...
    var all: [128]u8 = undefined;
    for (&all, 0..) |*b, i| b.* = @intCast(0x80 + i);
    var lossy = false;
    try t.expectEqualStrings(&all, try utf8ToCp1252(a, try cp1252ToUtf8(a, &all), &lossy));
    try t.expect(!lossy);
    // ...and `file ... encoding="wlatin1"` over U+0080..U+00FF wrote 1A for
    // every C1 control but 81 8D 8F 90 9D.
    var c1: std.ArrayList(u8) = .empty;
    var buf: [4]u8 = undefined;
    for (0x80..0xA0) |cp| try c1.appendSlice(a, buf[0..try std.unicode.utf8Encode(@intCast(cp), &buf)]);
    try t.expectEqualStrings("\x1A\x81" ++ "\x1A" ** 11 ++ "\x8D\x1A\x8F\x90" ++ "\x1A" ** 12 ++ "\x9D\x1A\x1A", try utf8ToCp1252(a, c1.items, &lossy));
    try t.expect(lossy);
    // FILE probes w2, w5, m1..m8: what cannot be written is ONE 1A per
    // character or per malformed group.
    const cases = [_][2][]const u8{
        .{ "a\xE6\x97\xA5z", "a\x1Az" }, // U+65E5
        .{ "a\xE2\x80\x9C\xE2\x80\x9D\xC5\xB8\xF0\x9F\x98\x80z", "a\x93\x94\x9F\x1Az" },
        .{ "a\xE9z", "a\x1Az" },
        .{ "a\xC3z", "a\x1Az" },
        .{ "a\xE2\x82z", "a\x1Az" },
        .{ "a\xE2\xC3\xA9z", "a\x1A\xE9z" },
        .{ "a\xA9\xA9z", "a\x1A\x1Az" },
        .{ "a\xC0\xAFz", "a\x1Az" },
        .{ "a\xED\xA0\x80z", "a\x1Az" },
        .{ "a\xF0\x9F\x98z", "a\x1Az" },
        .{ "a\xC3", "a\x1A" },
    };
    for (cases) |c| {
        var l = false;
        try t.expectEqualStrings(c[1], try utf8ToCp1252(a, c[0], &l));
        try t.expect(l);
    }
}
