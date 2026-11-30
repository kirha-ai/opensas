//! STAT-ODSSEL-001: ODS SELECT/EXCLUDE routing of the PROC GENMOD listing.
//! The renderers mark where each output object starts; `apply` keeps the
//! accepted objects. Rules from real SAS 9.4 runs (2026-11-29, invented data):
//! the procedure title prints once before the first kept object, kept objects
//! are concatenated with their usual two blank lines between them, and the
//! listing ends right after the last kept object's last line. Object names are
//! the SAS 9.4 GENMOD names (paths Genmod.<name>).
const std = @import("std");
const Listing = @import("../ods_listing.zig").Listing;
const A = std.mem.Allocator;
const Out = std.ArrayList(u8);

pub const names = [_][]const u8{ "ModelInfo", "NObs", "ClassLevels", "ResponseProfile", "ModelFit", "ConvergenceStatus", "ParameterEstimates", "LagrangeStatistics" };

pub fn known(name: []const u8) bool {
    for (names) |n| if (std.ascii.eqlIgnoreCase(n, name)) return true;
    return false;
}

pub const Mark = struct { name: []const u8, at: usize };

pub const Marks = struct {
    items: std.ArrayList(Mark) = .empty,
    /// End of the "The GENMOD Procedure" header.
    header_end: usize = 0,

    pub fn mark(self: *Marks, a: A, out: *const Out, name: []const u8) !void {
        try self.items.append(a, .{ .name = name, .at = out.items.len });
    }
};

/// A SELECT or EXCLUDE list of object names is active (not ALL/NONE alone).
pub fn named(l: ?*const Listing) bool {
    const sel = l orelse return false;
    return sel.named();
}

pub fn selecting(l: ?*const Listing) bool {
    const sel = l orelse return false;
    return sel.overall == .select or sel.destination == .select;
}

pub fn accepts(l: ?*const Listing, a: A, name: []const u8) !bool {
    const sel = l orelse return true;
    return sel.accepts(try std.fmt.allocPrint(a, "Genmod.{s}", .{name}));
}

/// Keeps the accepted objects of the listing written at out[start..].
pub fn apply(a: A, out: *Out, start: usize, marks: Marks, l: ?*const Listing) !void {
    const sel = l orelse return;
    if (!sel.filtered()) return;
    const body = try a.dupe(u8, out.items[start..]);
    const base = start;
    out.shrinkRetainingCapacity(start);
    var kept = false;
    for (marks.items.items, 0..) |m, i| {
        if (!try accepts(sel, a, m.name)) continue;
        const end = if (i + 1 < marks.items.items.len) marks.items.items[i + 1].at else base + body.len;
        if (!kept) try out.appendSlice(a, body[0 .. marks.header_end - base]);
        kept = true;
        try out.appendSlice(a, body[m.at - base .. end - base]);
    }
    if (!kept) return;
    while (out.items.len > start and out.items[out.items.len - 1] == '\n') out.items.len -= 1;
    try out.append(a, '\n');
}

test "STAT-ODSSEL-001 GENMOD routing keeps the selected objects and trims the end" {
    const a = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(a);
    defer arena.deinit();
    const aa = arena.allocator();
    var out: Out = .empty;
    try out.appendSlice(aa, "\nThe GENMOD Procedure\n\n");
    var marks: Marks = .{ .header_end = out.items.len };
    try marks.mark(aa, &out, "ModelInfo");
    try out.appendSlice(aa, "MI\n\n\n");
    try marks.mark(aa, &out, "ClassLevels");
    try out.appendSlice(aa, "CL\n\n\n");
    try marks.mark(aa, &out, "ParameterEstimates");
    try out.appendSlice(aa, "PE\n");
    var listing: Listing = .{ .overall = .{ .select = &.{ "ClassLevels", "Genmod.ParameterEstimates" } } };
    try apply(aa, &out, 0, marks, &listing);
    try std.testing.expectEqualStrings("\nThe GENMOD Procedure\n\nCL\n\n\nPE\n", out.items);
    listing.overall = .{ .select = &.{"ClassLevels"} };
    var two: Out = .empty;
    try two.appendSlice(aa, "\nThe GENMOD Procedure\n\nMI\n\n\nCL\n\n\nPE\n");
    try apply(aa, &two, 0, marks, &listing);
    try std.testing.expectEqualStrings("\nThe GENMOD Procedure\n\nCL\n", two.items);
    listing.overall = .none;
    var three: Out = .empty;
    try three.appendSlice(aa, "\nThe GENMOD Procedure\n\nMI\n\n\nCL\n\n\nPE\n");
    try apply(aa, &three, 0, marks, &listing);
    try std.testing.expectEqualStrings("", three.items);
}
