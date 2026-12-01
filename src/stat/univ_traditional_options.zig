//! Appearance options of the UNIVARIATE plot statements that apply to
//! traditional (SAS/GRAPH) output only: "Options for Traditional Graphics
//! Output" and the color options for comparative plots in Statistical
//! Procedures Tables 4.3, 4.8, 4.12, 4.20 and 4.30. With ODS Graphics they
//! "have no effect" (p.423), so a statement that names one parses and draws
//! as if it were absent; a traditional graph that would need one is a gap.
const std = @import("std");
const diag = @import("../diag.zig");
const Token = @import("../lexer.zig").Token;
const eq = std.ascii.eqlIgnoreCase;

const flags = [_][]const u8{ "annokey", "clipref", "frontref", "noframe", "pctlminor", "turnvlabels" };
const valued = [_][]const u8{
    "annotate",   "anno",      "barwidth", "caxis",    "cbarline",  "cfill",   "cframe",   "cframeside", "cframetop",
    "cgrid",      "chref",     "cstatref", "ctext",    "ctextside", "ctexttop", "cvref",   "font",       "haxis",
    "height",     "hminor",    "hoffset",  "infont",   "inheight",  "interbar", "lgrid",   "lhref",      "lstatref",
    "lvref",      "pfill",     "vminor",   "voffset",  "waxis",     "wbarline", "wgrid",
};

/// HISTOGRAM options of Table 4.8 that this build parses nowhere: a program
/// that names one is valid SAS, so the refusal is a gap (rc 2), not a typo.
pub fn documentedHistogramGap(key: []const u8) bool {
    for ([_][]const u8{ "barfill", "clipcurves", "contents", "cprop", "hanging", "hreflabpos", "overlay", "statref", "statreflabel", "statreflabels", "statrefsubchar", "vreflabpos" }) |name| {
        if (eq(key, name)) return true;
    }
    return false;
}

/// Consume one traditional-only option whose keyword `key` was just read
/// (`i` is the token after it) and record its name. False for any other key.
pub fn consume(a: std.mem.Allocator, d: *diag.Diagnostics, t: []const Token, i: *usize, key: []const u8, seen: *std.ArrayList([]const u8)) diag.Error!bool {
    for (flags) |name| if (eq(key, name)) {
        try seen.append(a, name);
        return true;
    };
    for (valued) |name| {
        if (!eq(key, name)) continue;
        if (t[i.*].tag != .eq) return d.fail(error.ParseError, t[i.*].line, "UNIVARIATE: {s}= requires a value", .{key});
        i.* += 1;
        // A color, font, line type, AXIS name, number or data set name; a
        // list in parentheses is taken whole.
        if (t[i.*].tag == .lparen) {
            var depth: usize = 0;
            while (t[i.*].tag != .semicolon and t[i.*].tag != .eof) : (i.* += 1) {
                if (t[i.*].tag == .lparen) depth += 1;
                if (t[i.*].tag == .rparen) {
                    depth -= 1;
                    if (depth == 0) break;
                }
            }
            if (t[i.*].tag != .rparen) return d.fail(error.ParseError, t[i.*].line, "UNIVARIATE: unclosed {s}= value", .{key});
            i.* += 1;
        } else {
            if (t[i.*].tag == .minus or t[i.*].tag == .plus) i.* += 1;
            if (t[i.*].tag != .name and t[i.*].tag != .number and t[i.*].tag != .string) return d.fail(error.ParseError, t[i.*].line, "UNIVARIATE: {s}= requires a value", .{key});
            i.* += 1;
            if (t[i.*].tag == .dot and t[i.* + 1].tag == .name) i.* += 2;
        }
        try seen.append(a, name);
        return true;
    }
    return false;
}

test "traditional-only options are consumed with their values" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var d = diag.Diagnostics.init(a);
    const t = try @import("../lexer.zig").tokenize(a, "cfill=ligr annotate=work.anno height=3.5 font='Arial' noframe chref=(red blue) grid;", &d);
    var seen: std.ArrayList([]const u8) = .empty;
    var i: usize = 0;
    while (t[i].tag == .name) {
        const key = t[i].text;
        i += 1;
        if (!try consume(a, &d, t, &i, key, &seen)) break;
    }
    try std.testing.expectEqual(@as(usize, 6), seen.items.len);
    try std.testing.expectEqualStrings("grid", t[i - 1].text);
}
