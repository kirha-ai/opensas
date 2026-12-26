//! ODS OUTPUT Dendrogram= of PROC CLUSTER and PROC VARCLUS (SAS 9.4 runs, with
//! and without BY; corpus stat_ods_output_dendrogram_data): the BY variables,
//! then Name, Parent (blank for the root) and the height of the node, one row
//! per node, labelled "Horizontal Dendrogram of Cluster Analysis Results".
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const ods = @import("../ods.zig");
const ods_table = @import("ods_table.zig");
const dendrogram = @import("dendrogram.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Value = @import("../value.zig").Value;
const A = std.mem.Allocator;

pub const Node = struct { name: []const u8, parent: []const u8, height: f64 };

pub const Layout = struct {
    /// "Observation" (CLUSTER) or "Variable" (VARCLUS).
    leaf: []const u8,
    /// Name and label of the height column.
    value: []const u8,
    value_label: []const u8,
    /// Length of Name and Parent; SAS never goes below 8.
    len: usize,
};

pub fn publish(cx: proc.ProcCtx, capture: *ods.Capture, source: *const Dataset, by_cols: []const usize, rep: []const Value, nodes: []const Node, lay: Layout) diag.Error!void {
    const a = cx.arena;
    var t = try ods_table.Builder.init(a, source, by_cols, rep);
    t.ds.label = "Horizontal Dendrogram of Cluster Analysis Results";
    try t.char("Name", @max(8, lay.len));
    t.ds.setLabel("Name", try std.fmt.allocPrint(a, "Name of {s} or Cluster", .{lay.leaf}));
    try t.char("Parent", @max(8, lay.len));
    t.ds.setLabel("Parent", try std.fmt.allocPrint(a, "Parent of {s} or Cluster", .{lay.leaf}));
    try t.num(lay.value, null);
    t.ds.setLabel(lay.value, lay.value_label);
    for (nodes) |n| try t.row(&.{ .{ .str = n.name }, .{ .str = n.parent }, .{ .num = n.height } });
    try capture.publish(a, cx.diags, "Dendrogram", &t.ds);
}

/// The nodes of an agglomerative history that ends in one cluster: the two
/// children of each join in history order (a leaf has height 0, a cluster the
/// height of its own join), then the root. The join that leaves g clusters is
/// named CLg.
pub fn clusterNodes(a: A, tree: dendrogram.Tree) error{OutOfMemory}![]const Node {
    const n = tree.leaves.len;
    std.debug.assert(tree.joins.len == n - 1);
    const names = try a.alloc([]const u8, n + tree.joins.len);
    for (tree.leaves, 0..) |l, i| names[i] = l;
    for (0..tree.joins.len) |j| names[n + j] = try std.fmt.allocPrint(a, "CL{d}", .{n - 1 - j});
    var out: std.ArrayList(Node) = .empty;
    for (tree.joins, 0..) |join, j| for (join.children) |child|
        try out.append(a, .{ .name = names[child], .parent = names[n + j], .height = if (child < n) 0 else tree.joins[child - n].height });
    try out.append(a, .{ .name = "CL1", .parent = "", .height = tree.joins[tree.joins.len - 1].height });
    return out.items;
}

test "CLUSTER dendrogram nodes list the children of each join, then the root" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const tree: dendrogram.Tree = .{ .leaves = &.{ "a", "b", "c" }, .joins = &.{
        .{ .children = &.{ 1, 2 }, .height = 0.25 },
        .{ .children = &.{ 0, 3 }, .height = 1.5 },
    } };
    const nodes = try clusterNodes(arena.allocator(), tree);
    const want = [_]Node{
        .{ .name = "b", .parent = "CL2", .height = 0 },
        .{ .name = "c", .parent = "CL2", .height = 0 },
        .{ .name = "a", .parent = "CL1", .height = 0 },
        .{ .name = "CL2", .parent = "CL1", .height = 0.25 },
        .{ .name = "CL1", .parent = "", .height = 1.5 },
    };
    try std.testing.expectEqual(want.len, nodes.len);
    for (want, nodes) |w, g| {
        try std.testing.expectEqualStrings(w.name, g.name);
        try std.testing.expectEqualStrings(w.parent, g.parent);
        try std.testing.expectEqual(w.height, g.height);
    }
}
