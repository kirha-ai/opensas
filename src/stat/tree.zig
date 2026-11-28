//! PROC TREE (SAS/STAT 15.4 ch.127): PROC statement data-set options, BY /
//! COPY / FREQ / ID roles, missing values and the OUT= cluster partition
//! (STAT-TREE-001, PDF pp.10575-10583).
//!
//! The tree comes from the _NAME_ / _PARENT_ variables of a CLUSTER or
//! VARCLUS OUTTREE= data set. Rules verified against SAS 9.4 runs of invented
//! trees and of the SASHELP.IRIS WARD tree (tests/corpus/stat_tree001_*.sas):
//! - OUT= has one row per leaf in input order: BY variables, the ID variable
//!   (default _NAME_, attributes kept), COPY variables (repeated COPY
//!   statements accumulate; one already written gives "WARNING: Variable x
//!   already exists on file ..."), CLUSTER (numbered by first appearance) and
//!   CLUSNAME (the cluster node's name, the length of the name variable).
//! - NCLUSTERS=n (truncated; n <= 0 counts as not given; the last of repeated
//!   NCLUSTERS= wins) splits nodes from the roots in _NCL_ order (or height
//!   order when _NCL_ is absent, with the documented WARNING), tied nodes
//!   together, and stops at the first partition with at least n undocked
//!   clusters; if none has n, the leaf partition is written.
//! - LEVEL=h cuts at height h: with dissimilarity heights the topmost node
//!   with height <= h, with similarity heights the topmost with height >= h.
//! - DOCK=n (and a nonpositive frequency) gives CLUSTER/CLUSNAME missing for a
//!   cluster of frequency <= n, which also does not count toward NCLUSTERS=;
//!   when every leaf is docked SAS warns "No clusters were written ...".
//! - Frequencies: FREQ variable, else _FREQ_, else 1 per leaf; a missing
//!   internal value is the sum of its children; a leaf with a missing value is
//!   left out of the tree.
//! - Missing NAME value: the row is omitted; missing PARENT value: the node
//!   is a root (several roots are several trees).
//! - Heights: HEIGHT= option, else _HEIGHT_, else _NCL_, else path length
//!   from the root; similarity/dissimilarity is inferred from parent/child
//!   order unless SIMILAR/DISSIMILAR is given.
//! Everything else is a loud D-009 gap: the tree diagram and its display
//! options (STAT-TREE-005), HEIGHT / NAME / PARENT statements (STAT-TREE-003),
//! ROOT=, missing heights, duplicate node names, a parent that is not found
//! (after the SAS WARNING) and empty input.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const parser = @import("../parser.zig");
const lex = @import("../lexer.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Value = @import("../value.zig").Value;
const by = @import("by_groups.zig");
const lists = @import("variable_lists.zig");
const A = std.mem.Allocator;
const Out = std.ArrayList(u8);
const eq = std.ascii.eqlIgnoreCase;

pub const HeightName = enum { default, height, length, mode, ncl, rsq };

pub const Spec = struct {
    input: proc.ProcInput,
    out: ?[]const u8 = null,
    nclusters: ?usize = null,
    level: ?f64 = null,
    dock: f64 = 0,
    noprint: bool = false,
    height: HeightName = .default,
    similar: ?bool = null, // true SIMILAR, false DISSIMILAR
    id: ?usize = null,
    copy: []const usize = &.{},
    freq: ?usize = null,
    by_cols: []const usize = &.{},
    by_desc: []const bool = &.{},
    notsorted: bool = false,
};

fn at(t: []const lex.Token, i: usize, tag: lex.Tag) bool {
    return i < t.len and t[i].tag == tag;
}
fn line(t: []const lex.Token, i: usize) usize {
    return if (i < t.len) t[i].line else if (t.len > 0) t[t.len - 1].line else 0;
}
fn has(list: []const usize, v: usize) bool {
    return std.mem.indexOfScalar(usize, list, v) != null;
}
fn isOne(list: []const []const u8, w: []const u8) bool {
    for (list) |x| if (eq(x, w)) return true;
    return false;
}
fn invalid(cx: proc.ProcCtx, t: []const lex.Token, i: usize) diag.Error {
    return cx.diags.fail(error.ParseError, line(t, i), "PROC TREE: invalid statement or token {s}", .{if (i < t.len and t[i].text.len > 0) t[i].text else "<end or operator>"});
}
fn gap(cx: proc.ProcCtx, l: usize, comptime fmt: []const u8, args: anytype) diag.Error {
    return proc.failGap(cx.diags, l, "PROC TREE: " ++ fmt, args);
}
fn number(t: []const lex.Token, i: usize, into: *f64) ?usize {
    var j = i;
    var sign: f64 = 1;
    if (at(t, j, .minus)) {
        sign = -1;
        j += 1;
    } else if (at(t, j, .plus)) j += 1;
    if (!at(t, j, .number)) return null;
    into.* = sign * (std.fmt.parseFloat(f64, t[j].text) catch return null);
    return j + 1;
}
fn memberName(cx: proc.ProcCtx, t: []const lex.Token, i: usize, into: *?[]const u8) diag.Error!usize {
    if (!at(t, i, .name)) return invalid(cx, t, i);
    var j = i + 1;
    var name = t[i].text;
    if (at(t, j, .dot)) {
        if (!at(t, j + 1, .name)) return invalid(cx, t, j + 1);
        name = try std.fmt.allocPrint(cx.arena, "{s}.{s}", .{ name, t[j + 1].text });
        j += 2;
    }
    if (at(t, j, .lparen)) return gap(cx, t[i].line, "data set options on the OUT= data set are not implemented", .{});
    into.* = name;
    return j;
}

/// Display options of the tree diagram (Table 127.1): STAT-TREE-005.
const display_valued = [_][]const u8{ "inc", "maxheight", "maxh", "minheight", "minh", "ntick", "cframe", "description", "des", "gout", "haxis", "hordisplay", "hpages", "lines", "name", "vaxis", "vpages", "pages", "pos", "spaces", "s", "tickpos", "fillchar", "fc", "joinchar", "jc", "leafchar", "lc", "treechar", "tc" };
const display_flags = [_][]const u8{ "lineprinter", "list", "horizontal", "hor", "sort", "descending", "des" };

pub fn parse(cx: proc.ProcCtx, t: []const lex.Token) diag.Error!Spec {
    const a = cx.arena;
    var s: Spec = .{ .input = undefined };
    var name: ?[]const u8 = null;
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    var i: usize = 2;
    while (i < t.len and !at(t, i, .semicolon) and !at(t, i, .eof)) {
        if (!at(t, i, .name)) return invalid(cx, t, i);
        const l = t[i].line;
        var option: []const u8 = try std.ascii.allocLowerString(a, t[i].text);
        if (eq(option, "ncl") or eq(option, "n")) option = "nclusters";
        if (eq(option, "h")) option = "height";
        if (eq(option, "sim")) option = "similar";
        if (eq(option, "dis")) option = "dissimilar";
        // Verified: of repeated NCLUSTERS= the last one is used.
        if ((try seen.getOrPut(a, option)).found_existing and !eq(option, "nclusters"))
            return gap(cx, l, "repeated PROC statement option {s} is not verified", .{t[i].text});
        const valued = at(t, i + 1, .eq);
        if (eq(option, "data") and valued) {
            const first = i + 2;
            if (!at(t, first, .name)) return invalid(cx, t, first);
            name = t[first].text;
            var j = first + 1;
            if (at(t, j, .dot)) {
                if (!at(t, j + 1, .name)) return invalid(cx, t, j + 1);
                name = try std.fmt.allocPrint(a, "{s}.{s}", .{ t[first].text, t[j + 1].text });
                j += 2;
            }
            if (at(t, j, .lparen)) j = proc.skipParen(t, j);
            i = j;
        } else if (eq(option, "out") and valued) {
            i = try memberName(cx, t, i + 2, &s.out);
        } else if ((eq(option, "nclusters") or eq(option, "level") or eq(option, "dock")) and valued) {
            var v: f64 = 0;
            i = number(t, i + 2, &v) orelse return cx.diags.fail(error.ParseError, l, "PROC TREE: {s}= must be a number", .{t[i].text});
            if (eq(option, "nclusters")) {
                // Verified: truncated; 0 and negative values count as not given.
                const n = @trunc(v);
                s.nclusters = if (n >= 1 and n < 1e9) @intFromFloat(n) else null;
            } else if (eq(option, "level")) s.level = v else s.dock = v;
        } else if (eq(option, "height") and valued) {
            if (!at(t, i + 2, .name)) return invalid(cx, t, i + 2);
            const w = t[i + 2].text;
            s.height = if (eq(w, "height") or eq(w, "h")) .height else if (eq(w, "length") or eq(w, "l")) .length else if (eq(w, "mode") or eq(w, "m")) .mode else if (eq(w, "ncl") or eq(w, "n")) .ncl else if (eq(w, "rsq") or eq(w, "r")) .rsq else return cx.diags.fail(error.ParseError, l, "PROC TREE: HEIGHT={s} is not a valid value (HEIGHT, LENGTH, MODE, NCL or RSQ)", .{w});
            i += 3;
        } else if (eq(option, "root") and valued) {
            return gap(cx, l, "the ROOT= option is not verified against SAS output", .{});
        } else if (valued and isOne(&display_valued, option)) {
            return gap(cx, l, "the {s}= display option of the tree diagram is not implemented (STAT-TREE-005)", .{t[i].text});
        } else if (valued) {
            return invalid(cx, t, i);
        } else if (eq(option, "noprint")) {
            s.noprint = true;
            i += 1;
        } else if (eq(option, "similar") or eq(option, "dissimilar")) {
            if (s.similar != null) return gap(cx, l, "SIMILAR together with DISSIMILAR is not verified", .{});
            s.similar = eq(option, "similar");
            i += 1;
        } else if (isOne(&display_flags, option)) {
            return gap(cx, l, "the {s} display option of the tree diagram is not implemented (STAT-TREE-005)", .{t[i].text});
        } else return invalid(cx, t, i);
    }
    if (!at(t, i, .semicolon)) return invalid(cx, t, i);
    // Verified SAS messages.
    if (s.nclusters != null and s.level != null) return cx.diags.fail(error.ParseError, line(t, 0), "PRUNE (LEVEL) and NCLUSTERS may not be used together.", .{});
    if (s.out != null and s.nclusters == null and s.level == null) return cx.diags.fail(error.ParseError, line(t, 0), "PRUNE (LEVEL) or NCLUSTERS must be specified with OUT=.", .{});
    const raw = (if (name) |n| cx.lib.find(n) else proc.lastDataset(cx.lib)) orelse return cx.diags.fail(error.ParseError, line(t, 0), "PROC TREE: input data set not found", .{});
    s.input = try proc.procInputObs(a, raw, t, cx.diags);
    const ds = s.input.ds;

    var bys: by.Statements = .{};
    var copy: std.ArrayList(usize) = .empty;
    var freq_seen = false;
    var id_seen = false;
    i += 1;
    while (i < t.len and !at(t, i, .eof)) {
        if (at(t, i, .semicolon)) {
            i += 1;
            continue;
        }
        var end = i;
        while (end < t.len and !at(t, end, .semicolon) and !at(t, end, .eof)) end += 1;
        if (!at(t, i, .name)) return invalid(cx, t, i);
        const word = t[i].text;
        const l = t[i].line;
        if (eq(word, "run") or eq(word, "quit")) {
            if (end != i + 1) return invalid(cx, t, i + 1);
        } else if (eq(word, "by")) {
            var j = i;
            try bys.read(a, t, &j);
        } else if (eq(word, "copy")) {
            // Verified: repeated COPY statements accumulate.
            if (end == i + 1) return cx.diags.fail(error.ParseError, l, "PROC TREE: the COPY statement needs at least one variable", .{});
            const body = t[i + 1 .. end];
            var j: usize = 0;
            while (j < body.len) {
                const cl = body[j].line;
                if (body[j].tag == .name and ds.indexOf(body[j].text) == null and !(j + 1 < body.len and (body[j + 1].tag == .minus or body[j + 1].tag == .colon)))
                    return cx.diags.fail(error.ParseError, cl, "Variable {s} not found.", .{try std.ascii.allocUpperString(a, body[j].text)});
                for (try lists.next(a, ds, body, &j, cx.diags)) |n| {
                    const ci = ds.indexOf(n) orelse return cx.diags.fail(error.ParseError, cl, "Variable {s} not found.", .{try std.ascii.allocUpperString(a, n)});
                    if (!has(copy.items, ci)) try copy.append(a, ci);
                }
            }
        } else if (eq(word, "freq") or eq(word, "id")) {
            const is_freq = eq(word, "freq");
            if ((is_freq and freq_seen) or (!is_freq and id_seen)) return gap(cx, l, "more than one {s} statement is not verified", .{word});
            if (end == i + 1 or !at(t, i + 1, .name)) return invalid(cx, t, i + 1);
            // Verified: a second variable is a syntax error ("Expecting ;").
            if (end != i + 2) return cx.diags.fail(error.ParseError, t[i + 2].line, "Expecting ;.", .{});
            const ci = ds.indexOf(t[i + 1].text) orelse return cx.diags.fail(error.ParseError, l, "Variable {s} not found.", .{try std.ascii.allocUpperString(a, t[i + 1].text)});
            if (is_freq) {
                if (ds.columns.items[ci].type != .num) return cx.diags.fail(error.ParseError, l, "Variable {s} in list does not match type prescribed for this list.", .{ds.columns.items[ci].name});
                s.freq = ci;
                freq_seen = true;
            } else {
                s.id = ci;
                id_seen = true;
            }
        } else if (eq(word, "height") or eq(word, "name") or eq(word, "parent")) {
            return gap(cx, l, "the {s} statement is not implemented (STAT-TREE-003)", .{word});
        } else if (eq(word, "where")) {
            // Applied by procInputObs above.
        } else if (eq(word, "format") or eq(word, "label") or eq(word, "attrib") or eq(word, "axis") or eq(word, "symbol") or eq(word, "pattern")) {
            return gap(cx, l, "a {s} statement inside the step is not implemented", .{word});
        } else if (parser.isMidStepSkippable(word)) {
            try parser.noteUnexecuted(cx.diags, t[i..end]);
        } else return invalid(cx, t, i);
        i = end + 1;
    }
    // p.10569: without a FREQ statement the _FREQ_ variable supplies frequencies.
    if (s.freq == null) if (ds.indexOf("_freq_")) |ci| {
        if (ds.columns.items[ci].type == .num) s.freq = ci;
    };
    const pb = try bys.resolve(a, ds, cx.diags);
    const cols = try a.alloc(usize, pb.names.len);
    for (pb.names, 0..) |n, k| cols[k] = ds.indexOf(n).?;
    s.by_cols = cols;
    s.by_desc = pb.desc;
    s.notsorted = pb.notsorted;
    s.copy = copy.items;
    // STAT-DATASET-001: PROC TREE accepts TYPE=TREE (S154 Table A.1); a member
    // of another special type is never read as a tree silently.
    if (ds.ds_type) |ty| if (!std.ascii.eqlIgnoreCase(ty, "TREE"))
        return gap(cx, line(t, 0), "TYPE={s} input data sets are not implemented", .{ty});
    return s;
}

/// One node of a BY group's tree.
pub const Node = struct {
    name: []const u8,
    row: usize, // index into the group's rows
    parent: ?usize = null,
    children: std.ArrayList(usize) = .empty,
    height: f64 = 0,
    ncl: ?f64 = null,
    freq: f64 = std.math.nan(f64),
};

pub const Tree = struct {
    nodes: []Node,
    roots: []const usize,
    similar: bool,
};

pub const BuildError = error{ OutOfMemory, Undetermined, Gap };

fn trimmed(v: Value) []const u8 {
    return std.mem.trimEnd(u8, v.str, " ");
}

/// Builds the tree of one BY group. `name_ci`/`parent_ci` are the NAME and
/// PARENT columns, `height_ci` the HEIGHT column (null: path length),
/// `ncl_ci` the _NCL_ column, `freq_ci` the frequency column.
pub fn build(a: A, d: *diag.Diagnostics, l0: usize, rows: []const []const Value, name_ci: usize, parent_ci: usize, height_ci: ?usize, ncl_ci: ?usize, freq_ci: ?usize, similar: ?bool) diag.Error!Tree {
    var nodes: std.ArrayList(Node) = .empty;
    var index: std.StringHashMapUnmanaged(usize) = .empty;
    for (rows, 0..) |row, r| {
        const nm = trimmed(row[name_ci]);
        if (nm.len == 0) continue; // p.10571: missing NAME value: omitted
        const key = try std.ascii.allocLowerString(a, nm);
        if ((try index.getOrPut(a, key)).found_existing) return proc.failGap(d, l0, "PROC TREE: duplicate node name {s} is not verified against SAS output", .{nm});
        index.getPtr(key).?.* = nodes.items.len;
        var n: Node = .{ .name = nm, .row = r };
        if (height_ci) |hc| {
            n.height = row[hc].num;
            if (std.math.isNan(n.height)) return proc.failGap(d, l0, "PROC TREE: missing values of the HEIGHT variable are not implemented", .{});
        }
        if (ncl_ci) |nc| n.ncl = row[nc].num;
        if (freq_ci) |fc| n.freq = row[fc].num;
        try nodes.append(a, n);
    }
    const ns = nodes.items;
    // Link parents.
    for (ns, 0..) |*n, k| {
        const p = trimmed(rows[n.row][parent_ci]);
        if (p.len == 0) continue;
        const key = try std.ascii.allocLowerString(a, p);
        const pk = index.get(key) orelse {
            // SAS 9.4 prints this WARNING and goes on; how it then places the
            // node is not verified.
            try d.warnStatus(l0, "Parent {s} of {s} not found.", .{ p, n.name });
            return proc.failGap(d, l0, "PROC TREE: a _PARENT_ value that names no node is not verified against SAS output", .{});
        };
        if (pk == k) return proc.failGap(d, l0, "PROC TREE: a node that is its own parent is not verified", .{});
        n.parent = pk;
    }
    // Cycle check: every chain must reach a root.
    for (ns, 0..) |_, k| {
        var c: ?usize = k;
        var steps: usize = 0;
        while (c) |x| : (steps += 1) {
            if (steps > ns.len) return proc.failGap(d, l0, "PROC TREE: a cyclic tree is not verified against SAS output", .{});
            c = ns[x].parent;
        }
    }
    // Leaves with a missing frequency are left out (verified, SAS 9.4).
    const dropped = try a.alloc(bool, ns.len);
    @memset(dropped, false);
    var any = true;
    while (any) {
        any = false;
        for (ns) |*n| n.children.clearRetainingCapacity();
        for (ns, 0..) |n, k| if (!dropped[k]) if (n.parent) |p| try ns[p].children.append(a, k);
        if (freq_ci != null) for (ns, 0..) |n, k| {
            if (!dropped[k] and n.children.items.len == 0 and std.math.isNan(n.freq)) {
                dropped[k] = true;
                any = true;
            }
        };
    }
    var roots: std.ArrayList(usize) = .empty;
    for (ns, 0..) |n, k| if (!dropped[k] and n.parent == null) try roots.append(a, k);
    // Frequencies: leaves 1 without a FREQ variable; missing internal values
    // are the sum of the children.
    for (roots.items) |r| _ = fillFreq(ns, r, freq_ci == null);
    // Path length from the root when no height variable exists.
    if (height_ci == null) for (roots.items) |r| depth(ns, r, 0);
    // Similarity inference (p.10565) from parent/child order.
    var up = false;
    var down = false;
    for (ns, 0..) |n, k| {
        if (dropped[k]) continue;
        if (n.parent) |p| {
            if (ns[p].height > n.height) up = true;
            if (ns[p].height < n.height) down = true;
        }
    }
    const sim = similar orelse blk: {
        if (up and down) return proc.failGap(d, l0, "PROC TREE: heights that are not monotonic in the tree are not verified against SAS output", .{});
        if (!up and !down) return d.fail(error.ParseError, l0, "Similarity or dissimilarity could not be determined.", .{});
        break :blk down;
    };
    // Mark dropped nodes as unreachable by clearing them from the slice.
    for (ns, 0..) |*n, k| if (dropped[k]) {
        n.children.clearRetainingCapacity();
        n.freq = -1;
        n.name = "";
    };
    return .{ .nodes = ns, .roots = roots.items, .similar = sim };
}

fn fillFreq(ns: []Node, k: usize, unit: bool) f64 {
    const n = &ns[k];
    var sum: f64 = 0;
    for (n.children.items) |c| sum += fillFreq(ns, c, unit);
    if (n.children.items.len == 0) {
        if (unit) n.freq = 1;
    } else if (std.math.isNan(n.freq)) n.freq = sum;
    return n.freq;
}

fn depth(ns: []Node, k: usize, dpt: f64) void {
    ns[k].height = dpt;
    for (ns[k].children.items) |c| depth(ns, c, dpt + 1);
}

/// The cluster node of every leaf: `cut[k]` for node k (leaves only used).
/// Returns the partition (list of cluster nodes).
pub fn partitionNcl(a: A, tr: Tree, n: usize, dock: f64) error{OutOfMemory}![]const usize {
    const ns = tr.nodes;
    // Split order: _NCL_ ascending, else similarity height ascending /
    // dissimilarity height descending.
    var internal: std.ArrayList(usize) = .empty;
    for (ns, 0..) |nd, k| if (nd.children.items.len > 0) try internal.append(a, k);
    const Ctx = struct {
        ns: []Node,
        sim: bool,
        fn key(c: @This(), k: usize) f64 {
            if (c.ns[k].ncl) |v| return v;
            return if (c.sim) c.ns[k].height else -c.ns[k].height;
        }
        fn lt(c: @This(), x: usize, y: usize) bool {
            return c.key(x) < c.key(y);
        }
    };
    const cx: Ctx = .{ .ns = ns, .sim = tr.similar };
    std.mem.sort(usize, internal.items, cx, Ctx.lt);
    var part: std.ArrayList(usize) = .empty;
    try part.appendSlice(a, tr.roots);
    var g: usize = 0;
    while (true) {
        var count: usize = 0;
        for (part.items) |k| {
            if (ns[k].freq > dock) count += 1;
        }
        if (count >= n or g >= internal.items.len) break;
        const kv = cx.key(internal.items[g]);
        var h = g;
        while (h < internal.items.len and cx.key(internal.items[h]) == kv) h += 1;
        const group = internal.items[g..h];
        var changed = true;
        while (changed) {
            changed = false;
            var next: std.ArrayList(usize) = .empty;
            for (part.items) |k| {
                if (has(group, k)) {
                    try next.appendSlice(a, ns[k].children.items);
                    changed = true;
                } else try next.append(a, k);
            }
            part = next;
        }
        g = h;
    }
    return part.items;
}

/// LEVEL=h: the topmost node on each leaf's path inside the level.
pub fn partitionLevel(a: A, tr: Tree, lvl: f64) error{OutOfMemory}![]const usize {
    const ns = tr.nodes;
    var part: std.ArrayList(usize) = .empty;
    for (ns, 0..) |nd, k| {
        if (nd.name.len == 0) continue;
        const inside = if (tr.similar) nd.height >= lvl else nd.height <= lvl;
        const pin = if (nd.parent) |p| (if (tr.similar) ns[p].height >= lvl else ns[p].height <= lvl) else false;
        if (inside and !pin) try part.append(a, k);
        if (!inside and nd.children.items.len == 0) try part.append(a, k);
    }
    return part.items;
}

/// cluster[k] = partition node containing node k (for every descendant).
fn assign(ns: []const Node, k: usize, c: usize, into: []?usize) void {
    into[k] = c;
    for (ns[k].children.items) |x| assign(ns, x, c, into);
}

pub fn run(cx: proc.ProcCtx, out: *Out, t: []const lex.Token) diag.Error!void {
    _ = out;
    const a = cx.arena;
    const s = try parse(cx, t);
    const ds = s.input.ds;
    const l0 = line(t, 0);
    // p.10571: _NAME_ and _PARENT_ are required (NAME/PARENT statements are STAT-TREE-003).
    const name_ci = ds.indexOf("_name_") orelse return cx.diags.fail(error.ParseError, l0, "Either NAME statement or _NAME_ variable required.", .{});
    const parent_ci = ds.indexOf("_parent_") orelse return cx.diags.fail(error.ParseError, l0, "Either PARENT statement or _PARENT_ variable required.", .{});
    if (ds.columns.items[name_ci].type != .char or ds.columns.items[parent_ci].type != .char) return gap(cx, l0, "numeric _NAME_ or _PARENT_ variables are not verified (STAT-TREE-003)", .{});
    if (!s.noprint) return gap(cx, l0, "the tree diagram is not implemented (STAT-TREE-005); use NOPRINT", .{});
    const ncl_ci: ?usize = if (ds.indexOf("_ncl_")) |c| (if (ds.columns.items[c].type == .num) c else null) else null;
    const height_ci: ?usize = switch (s.height) {
        .length => null,
        .default => ds.indexOf("_height_") orelse ncl_ci,
        .height, .mode, .ncl, .rsq => blk: {
            const nm: []const u8 = switch (s.height) {
                .height => "_height_",
                .mode => "_mode_",
                .ncl => "_ncl_",
                else => "_rsq_",
            };
            break :blk ds.indexOf(nm) orelse return gap(cx, l0, "HEIGHT= naming a variable ({s}) that is not on the data set is not verified", .{nm});
        },
    };
    if (height_ci) |hc| if (ds.columns.items[hc].type != .num) return gap(cx, l0, "a character height variable is not verified", .{});
    if (s.out == null) return; // Verified: NOPRINT without OUT= writes nothing.
    if (s.nclusters != null and ncl_ci == null) {
        if (height_ci) |hc|
            try cx.diags.warnStatus(l0, "The NCL option was specified but the _NCL_ variable was not found.  The HEIGHT value ({s}) will be used.", .{ds.columns.items[hc].name})
        else
            try cx.diags.warnStatus(l0, "The NCL option was specified but the _NCL_ variable was not found.  The HEIGHT value (path length from root) will be used.", .{});
    }
    const groups = try by.checkedSlices(a, ds, s.by_cols, s.by_desc, s.notsorted, cx.diags);
    if (groups.len == 0 or ds.rows.items.len == 0) return gap(cx, l0, "an input data set without observations is not verified against SAS output", .{});

    const d = try a.create(Dataset);
    d.* = Dataset.init(a, s.out.?);
    for (s.by_cols) |ci| _ = try d.addColumnLike(ds.columns.items[ci].name, ds.columns.items[ci]);
    const id_ci = s.id orelse name_ci;
    _ = try d.addColumnLike(ds.columns.items[id_ci].name, ds.columns.items[id_ci]);
    var copy_cols: std.ArrayList(usize) = .empty;
    const upper_out = try std.ascii.allocUpperString(a, s.out.?);
    const lib_prefix: []const u8 = if (std.mem.indexOfScalar(u8, s.out.?, '.') == null) "WORK." else "";
    for (s.copy) |ci| {
        if (d.indexOf(ds.columns.items[ci].name) != null) {
            try cx.diags.warnStatus(l0, "Variable {s} already exists on file {s}{s}.", .{ ds.columns.items[ci].name, lib_prefix, upper_out });
            continue;
        }
        _ = try d.addColumnLike(ds.columns.items[ci].name, ds.columns.items[ci]);
        try copy_cols.append(a, ci);
    }
    if (d.indexOf("CLUSTER") != null or d.indexOf("CLUSNAME") != null) return gap(cx, l0, "an input variable named CLUSTER or CLUSNAME is not verified", .{});
    _ = try d.addColumn("CLUSTER", .num);
    _ = try d.addColumn("CLUSNAME", .char);
    d.setLen("CLUSNAME", ds.columns.items[name_ci].len orelse 8);
    const dock = @max(s.dock, 0);
    var written: usize = 0;
    for (groups) |grp| {
        const tr = try build(a, cx.diags, l0, grp.rows, name_ci, parent_ci, height_ci, ncl_ci, s.freq, s.similar);
        const part = if (s.nclusters) |n| try partitionNcl(a, tr, n, dock) else try partitionLevel(a, tr, s.level.?);
        const of = try a.alloc(?usize, tr.nodes.len);
        @memset(of, null);
        for (part) |c| assign(tr.nodes, c, c, of);
        const number_of = try a.alloc(usize, tr.nodes.len);
        @memset(number_of, 0);
        var next: usize = 0;
        for (tr.nodes, 0..) |nd, k| {
            if (nd.name.len == 0 or nd.children.items.len > 0) continue;
            const row = grp.rows[nd.row];
            const values = try a.alloc(Value, d.columns.items.len);
            var c: usize = 0;
            for (s.by_cols) |ci| {
                values[c] = row[ci];
                c += 1;
            }
            values[c] = row[id_ci];
            c += 1;
            for (copy_cols.items) |ci| {
                values[c] = row[ci];
                c += 1;
            }
            const cl = of[k];
            if (cl != null and tr.nodes[cl.?].freq > dock and nd.freq > 0) {
                if (number_of[cl.?] == 0) {
                    next += 1;
                    number_of[cl.?] = next;
                }
                values[c] = .{ .num = @floatFromInt(number_of[cl.?]) };
                values[c + 1] = .{ .str = tr.nodes[cl.?].name };
                written += 1;
            } else {
                values[c] = Value.missing;
                values[c + 1] = .{ .str = "" };
            }
            try d.appendRow(values);
        }
    }
    if (written == 0) try cx.diags.warnStatus(l0, "No clusters were written on the output data set.", .{});
    try cx.lib.put(s.out.?, d);
    try cx.diags.note(0, "The data set {s}{s} has {d} observations and {d} variables.", .{ lib_prefix, upper_out, d.rows.items.len, d.columns.items.len });
}

test {
    _ = @import("tree_tests.zig");
}
