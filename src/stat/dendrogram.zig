//! Native horizontal dendrogram (PROC CLUSTER and PROC VARCLUS default graph).
//!
//! Layout verified against SAS 9.4 ODS SVG output (invented data): the leaves
//! sit evenly on the vertical axis, a node sits midway between its first and
//! last child, and each child is drawn from its own height to its parent's
//! height. The procedures decide the tree, the order of the children (first
//! child lowest) and the height axis.
const std = @import("std");
const svg = @import("graphics_svg.zig");
const A = std.mem.Allocator;
const W = std.Io.Writer;

/// `children` are node ids: below the leaf count a leaf, otherwise
/// `leaf count + index` of an earlier join.
pub const Join = struct { children: []const usize, height: f64 };
/// The last join is the root.
pub const Tree = struct { leaves: []const []const u8, joins: []const Join };

pub const Axis = struct {
    label: []const u8,
    /// Height of the leaves, drawn at the left end; the axis runs from it to
    /// the join height farthest from it (so it may decrease to the right).
    leaf: f64,
};

/// p.2493 / p.10694 MAXPOINTS=: above it SAS draws no dendrogram.
pub const max_points = 200;

pub const Placed = struct {
    /// Vertical position of each node in leaf units, 0 the lowest leaf.
    position: []f64,
    /// Leaf ids from the lowest to the highest.
    order: []usize,
};

pub fn place(a: A, tree: Tree) !Placed {
    const n = tree.leaves.len;
    const position = try a.alloc(f64, n + tree.joins.len);
    var order: std.ArrayList(usize) = .empty;
    // Depth first, children in order; an explicit stack keeps a chain of 200
    // joins off the call stack.
    const Frame = struct { id: usize, next: usize };
    var stack: std.ArrayList(Frame) = .empty;
    try stack.append(a, .{ .id = n + tree.joins.len - 1, .next = 0 });
    while (stack.items.len > 0) {
        const top = &stack.items[stack.items.len - 1];
        if (top.id < n) {
            position[top.id] = @floatFromInt(order.items.len);
            try order.append(a, top.id);
            _ = stack.pop();
            continue;
        }
        const children = tree.joins[top.id - n].children;
        if (top.next < children.len) {
            const child = children[top.next];
            top.next += 1;
            try stack.append(a, .{ .id = child, .next = 0 });
            continue;
        }
        position[top.id] = (position[children[0]] + position[children[children.len - 1]]) / 2;
        _ = stack.pop();
    }
    return .{ .position = position, .order = order.items };
}

/// The join height farthest from the leaves; null when the heights give no
/// axis (a missing or infinite height, or every join at the leaf height up to
/// rounding).
pub fn farthest(tree: Tree, leaf: f64) ?f64 {
    var far = leaf;
    for (tree.joins) |j| {
        if (!std.math.isFinite(j.height)) return null;
        if (@abs(j.height - leaf) > @abs(far - leaf)) far = j.height;
    }
    return if (@abs(far - leaf) <= 1e-9 * @abs(leaf)) null else far;
}

fn step(span: f64) f64 {
    const raw = span / 6;
    const unit = std.math.pow(f64, 10, @floor(std.math.log10(raw)));
    for ([_]f64{ 1, 2, 2.5, 5 }) |m| if (raw <= m * unit * (1 + 1e-9)) return m * unit;
    return 10 * unit;
}

fn head(w: *W, width: f64, height: f64) !void {
    try w.print("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"{d}\" height=\"{d}\" viewBox=\"0 0 {d} {d}\" role=\"img\" aria-labelledby=\"title\" data-kind=\"dendrogram\">\n<title id=\"title\">Cluster Analysis</title>\n", .{ width, height, width, height });
    try w.writeAll("<style>text{font-family:system-ui,sans-serif;fill:#1d2935;font-size:12px}.heading{font-size:15px;font-weight:600}.axes path{stroke:#75808a;fill:none}.branch{stroke:#244f85;fill:none;stroke-width:1.2}</style>\n");
    try w.print("<rect width=\"100%\" height=\"100%\" fill=\"white\"/><text class=\"heading\" x=\"{d}\" y=\"22\" text-anchor=\"middle\">Cluster Analysis</text>\n", .{width / 2});
}

/// The graph SAS leaves when it refuses the node identifiers: the title only.
pub fn empty(a: A) error{OutOfMemory}![]const u8 {
    var out: W.Allocating = .init(a);
    head(&out.writer, 640, 480) catch return error.OutOfMemory;
    out.writer.writeAll("</svg>\n") catch return error.OutOfMemory;
    return out.written();
}

fn draw(a: A, w: *W, tree: Tree, axis: Axis, far: f64) !void {
    const n = tree.leaves.len;
    const placed = try place(a, tree);
    var longest: usize = 0;
    for (tree.leaves) |l| longest = @max(longest, std.unicode.utf8CountCodepoints(l) catch l.len);
    const left = @max(40, 7 * @as(f64, @floatFromInt(longest)) + 22);
    const width = @max(640, left + 420);
    // p.2493 COMPUTEHEIGHT=: max(100 + 12n, 480) pixels.
    const height: f64 = @floatFromInt(@max(100 + 12 * n, 480));
    const right = width - 28;
    const top: f64 = 42;
    const bottom = height - 58;
    const pitch = (bottom - top - 10) / @as(f64, @floatFromInt(n - 1));
    const Scale = struct {
        left: f64,
        right: f64,
        leaf: f64,
        far: f64,
        bottom: f64,
        pitch: f64,
        fn x(s: @This(), h: f64) f64 {
            return s.left + (s.right - s.left) * (h - s.leaf) / (s.far - s.leaf);
        }
        fn y(s: @This(), position: f64) f64 {
            return s.bottom - 5 - s.pitch * position;
        }
    };
    const s: Scale = .{ .left = left, .right = right, .leaf = axis.leaf, .far = far, .bottom = bottom, .pitch = pitch };
    try head(w, width, height);
    try w.print("<g class=\"axes\"><path d=\"M{d:.2} {d:.2}V{d:.2}H{d:.2}V{d:.2}Z\"/>\n", .{ left, top, bottom, right, top });
    const lo = @min(axis.leaf, far);
    const hi = @max(axis.leaf, far);
    const d = step(hi - lo);
    // ponytail: ticks at multiples of a 1/2/2.5/5 step inside the data range;
    // SAS pads a few axes by one more tick.
    const first = @ceil(lo / d - 1e-9);
    for (0..12) |i| {
        const k = first + @as(f64, @floatFromInt(i));
        if (k * d > hi + d * 1e-9) break;
        const x = s.x(k * d);
        try w.print("<path d=\"M{d:.2} {d:.2}v5\"/><text class=\"tick\" x=\"{d:.2}\" y=\"{d:.2}\" text-anchor=\"middle\">{s}</text>\n", .{ x, bottom, x, bottom + 19, try svg.label(a, @round(k * d * 1e9) / 1e9) });
    }
    for (placed.order) |id| {
        const y = s.y(placed.position[id]);
        try w.print("<path d=\"M{d:.2} {d:.2}h-5\"/><text class=\"leaf\" x=\"{d:.2}\" y=\"{d:.2}\" text-anchor=\"end\" data-position=\"{d}\">", .{ left, y, left - 8, y + 4, placed.position[id] });
        try svg.escaped(w, std.mem.trim(u8, tree.leaves[id], " "));
        try w.writeAll("</text>\n");
    }
    try w.writeAll("</g>\n");
    for (tree.joins) |j| {
        const parent = (placed.position[j.children[0]] + placed.position[j.children[j.children.len - 1]]) / 2;
        for (j.children) |child| {
            const from = if (child < n) axis.leaf else tree.joins[child - n].height;
            const y = placed.position[child];
            try w.print("<path class=\"branch\" data-from=\"{d}\" data-to=\"{d}\" data-position=\"{d}\" data-parent=\"{d}\" d=\"M{d:.2} {d:.2}H{d:.2}V{d:.2}\"/>\n", .{ from, j.height, y, parent, s.x(from), s.y(y), s.x(j.height), s.y(parent) });
        }
    }
    try w.print("<text class=\"axis-x\" x=\"{d:.2}\" y=\"{d:.2}\" text-anchor=\"middle\">", .{ (left + right) / 2, height - 16 });
    try svg.escaped(w, axis.label);
    try w.writeAll("</text>\n</svg>\n");
}

/// At least two leaves and an axis (`farthest`).
pub fn render(a: A, tree: Tree, axis: Axis, far: f64) error{OutOfMemory}![]const u8 {
    std.debug.assert(tree.leaves.len > 1 and tree.joins.len > 0);
    var out: W.Allocating = .init(a);
    draw(a, &out.writer, tree, axis, far) catch return error.OutOfMemory;
    return out.written();
}

/// Queue a procedure's `Dendrogram` object (selection and ODS identity apply).
pub fn queue(a: A, session: *svg.Session, order: usize, procedure: enum { Cluster, Varclus }, by: ?usize, bytes: []const u8) !void {
    const root = @tagName(procedure);
    const path = if (by) |group|
        try std.fmt.allocPrint(a, "{s}.ByGroup{d}.Dendrogram", .{ root, group })
    else
        try std.fmt.allocPrint(a, "{s}.Dendrogram", .{root});
    try session.queue(order, "dendrogram", bytes, .{ .name = .Dendrogram, .label = "Dendrogram", .template = try std.fmt.allocPrint(a, "Stat.{s}.Graphics.Dendrogram", .{root}), .path = path });
}

test "dendrogram nodes sit midway between their first and last child" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // ((b e) (c f)) with a beside (b e), then d: leaf order a b e c f d.
    const tree: Tree = .{ .leaves = &.{ "a", "b", "c", "d", "e", "f" }, .joins = &.{
        .{ .children = &.{ 1, 4 }, .height = 1 },
        .{ .children = &.{ 2, 5 }, .height = 3 },
        .{ .children = &.{ 0, 6 }, .height = 10 },
        .{ .children = &.{ 8, 7 }, .height = 25 },
        .{ .children = &.{ 9, 3 }, .height = 80 },
    } };
    const p = try place(a, tree);
    try std.testing.expectEqualSlices(usize, &.{ 0, 1, 4, 2, 5, 3 }, p.order);
    try std.testing.expectEqualSlices(f64, &.{ 1.5, 3.5, 0.75, 2.125, 3.5625 }, p.position[6..]);
    try std.testing.expectEqual(@as(?f64, 80), farthest(tree, 0));
    const bytes = try render(a, tree, .{ .label = "Distance <x>", .leaf = 0 }, 80);
    try std.testing.expect(std.mem.indexOf(u8, bytes, "data-from=\"10\" data-to=\"25\" data-position=\"0.75\" data-parent=\"2.125\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, bytes, "Distance &lt;x&gt;") != null);
}

test "dendrogram axis: descending leaves and heights that give no axis" {
    const down: Tree = .{ .leaves = &.{ "x", "y" }, .joins = &.{.{ .children = &.{ 0, 1 }, .height = 0.4 }} };
    try std.testing.expectEqual(@as(?f64, 0.4), farthest(down, 1));
    try std.testing.expectEqual(@as(?f64, null), farthest(down, 0.4));
    // Two identical variables: a split at a proportion of one within rounding.
    try std.testing.expectEqual(@as(?f64, null), farthest(down, 0.4 + 1e-16));
    const bad: Tree = .{ .leaves = &.{ "x", "y" }, .joins = &.{.{ .children = &.{ 0, 1 }, .height = std.math.nan(f64) }} };
    try std.testing.expectEqual(@as(?f64, null), farthest(bad, 0));
}
