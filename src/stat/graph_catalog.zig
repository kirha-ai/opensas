//! SAS/GRAPH catalog entries for traditional graphics (GOUT=, Statistical
//! Procedures pp.302, 423-424). A traditional graph is saved as a GRSEG entry;
//! this build keeps the entry's identity so DICTIONARY.CATALOGS reports it.
//!
//! With ODS Graphics off, PROC UNIVARIATE GOUT= is the explicit request for a
//! traditional histogram: the native SVG stands in for the device output and
//! the graph is recorded as a GRSEG entry (name, type, description). Entry
//! contents, PROC GREPLAY and GOPTIONS devices are not modelled; without
//! GOUT= nothing is drawn.
//!
//! Entry naming follows SAS 9.4M9 (FEAT-base-stat-graphics probes): the default
//! name is UNIVAR; a NAME= value is upper-cased, a character that is not valid
//! in a SAS name becomes an underscore and a leading digit gains one; a name
//! already in the catalog takes the first free numeric suffix within eight
//! characters (THIST1, ABCDEFG1, UNIVAR2), with a NOTE when NAME= was changed.
const std = @import("std");
const diag = @import("../diag.zig");
const proc = @import("../proc.zig");
const Library = @import("../exec.zig").Library;
const Token = @import("../lexer.zig").Token;
const A = std.mem.Allocator;

pub const Catalog = struct {
    libname: []const u8,
    memname: []const u8,

    /// GOUT=<libref.>catalog; the libref defaults to WORK.
    pub fn parse(a: A, d: *diag.Diagnostics, t: []const Token, i: *usize) diag.Error!Catalog {
        if (t[i.*].tag != .name) return d.fail(error.ParseError, t[i.*].line, "GOUT= requires a catalog name", .{});
        var libname: []const u8 = "WORK";
        var memname = t[i.*].text;
        i.* += 1;
        if (t[i.*].tag == .dot and t[i.* + 1].tag == .name) {
            libname = memname;
            memname = t[i.* + 1].text;
            i.* += 2;
        } else if (std.mem.indexOfScalar(u8, memname, '.')) |dot| {
            libname = memname[0..dot];
            memname = memname[dot + 1 ..];
        }
        return .{ .libname = try std.ascii.allocUpperString(a, libname), .memname = try std.ascii.allocUpperString(a, memname) };
    }
};

fn taken(lib: *const Library, catalog: Catalog, name: []const u8) bool {
    for (lib.catalogs.items) |entry| {
        if (std.mem.eql(u8, entry.libname, catalog.libname) and std.mem.eql(u8, entry.memname, catalog.memname) and std.mem.eql(u8, entry.objname, name)) return true;
    }
    return false;
}

/// Save one GRSEG entry and return the name it was given.
pub fn save(a: A, d: *diag.Diagnostics, lib: *Library, catalog: Catalog, requested: ?[]const u8, description: []const u8) diag.Error![]const u8 {
    var base: []const u8 = "UNIVAR";
    if (requested) |text| {
        const trimmed = std.mem.trim(u8, text, " ");
        // SAS 9.4M9 keeps a longer NAME= as the ODS name while the catalog
        // truncates it, and numbers a repeat inconsistently between the two.
        if (trimmed.len == 0 or trimmed.len > 8) return proc.failGap(d, 0, "NAME='{s}' is not supported; specify one to eight characters", .{text});
        var fixed: std.ArrayList(u8) = .empty;
        if (std.ascii.isDigit(trimmed[0])) try fixed.append(a, '_');
        for (trimmed) |c| try fixed.append(a, if (std.ascii.isAlphanumeric(c) or c == '_') std.ascii.toUpper(c) else '_');
        if (fixed.items.len > 8) return proc.failGap(d, 0, "NAME='{s}' is not supported; it does not fit eight characters as a SAS name", .{text});
        base = fixed.items;
    }
    var name = base;
    var suffix: usize = 0;
    while (taken(lib, catalog, name)) {
        suffix += 1;
        const digits = try std.fmt.allocPrint(a, "{d}", .{suffix});
        name = try std.fmt.allocPrint(a, "{s}{s}", .{ base[0..@min(base.len, 8 - digits.len)], digits });
    }
    if (requested) |text| {
        const original = try std.ascii.allocUpperString(a, std.mem.trim(u8, text, " "));
        if (!std.mem.eql(u8, original, name))
            try d.note(0, "Graph's name, {s}, changed to {s}. {s} is already used or not a valid SAS name.", .{ original, name, original });
    }
    const owned_name = try lib.arena.dupe(u8, name);
    try lib.catalogs.append(lib.arena, .{
        .libname = try lib.arena.dupe(u8, catalog.libname),
        .memname = try lib.arena.dupe(u8, catalog.memname),
        .objname = owned_name,
        .objtype = "GRSEG",
        .objdesc = try lib.arena.dupe(u8, description),
    });
    return owned_name;
}

test "GRSEG entry names follow SAS 9.4M9" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var d = diag.Diagnostics.init(a);
    var lib = Library.init(a);
    const cat: Catalog = .{ .libname = "WORK", .memname = "HISTCAT" };
    // SAS 9.4M9 catalog WORK.MYCAT4 / WORK.HISTCAT listings.
    const cases = [_]struct { ?[]const u8, []const u8 }{
        .{ "thist", "THIST" },       .{ null, "UNIVAR" },           .{ null, "UNIVAR1" },
        .{ "thist", "THIST1" },      .{ "a b", "A_B" },             .{ "1abc", "_1ABC" },
        .{ "abcdefgh", "ABCDEFGH" }, .{ "abcdefgh", "ABCDEFG1" },   .{ "abcdefgh", "ABCDEFG2" },
        .{ null, "UNIVAR2" },
    };
    for (cases) |case| try std.testing.expectEqualStrings(case[1], try save(a, &d, &lib, cat, case[0], "Histogram for x"));
    try std.testing.expectEqual(@as(usize, 10), lib.catalogs.items.len);
    try std.testing.expectError(error.ParseError, save(a, &d, &lib, cat, "abcdefghij", ""));
}
