//! STAT-CONTENTS-001: the PROC CONTENTS `Position` output object ("Variables
//! in Creation Order") as SAS 9.4 lists it when an ODS SELECT/EXCLUDE list
//! routes the CONTENTS listing. Layout rules come from batched SAS 9.4M9 runs
//! (2026-11-29), never from opensas output:
//! - columns #, Variable, Type, Len always; Format / Informat / Label only when
//!   at least one variable carries one; # and Len right-aligned, others left;
//!   each column as wide as its widest cell or heading; 4-blank gutters, or
//!   3 or 2 when only that fits LINESIZE (SAS narrows them; both verified);
//! - the table title is centred over the table width, rounding the left margin
//!   up; a one-blank line follows it; the heading row ends at its last word,
//!   data rows keep the padded width of the last column;
//! - every member (DATA=_ALL_) is its own page with the titles repeated;
//!   a blank line ends each page.
//! - OPTIONS CENTER (the SAS default; batched SAS 9.4M9 runs, 2026-11-29):
//!   every title, the procedure title and the table start at
//!   floor((LINESIZE - width) / 2), a title's leading blanks counted in its
//!   width; the table title is centred over the table as above, the blank
//!   line after it stays one blank; an unset TITLEn below a later title is a
//!   line of floor(LINESIZE / 2) blanks. An unset LINESIZE is SAS 9.4's batch
//!   startup value 132 (`getoption('linesize','startupvalue')`).
//! ponytail: with no title set, SAS's blank lines before the procedure title
//! differ by context (one after a titled page, two after an untitled Position
//! page); only the NOCENTER form pinned by stat_glmmod004_layouts is kept, and
//! CENTER without a title fails loud.
//! ponytail: gutters below 2 or folded columns, a title wider than LINESIZE,
//! page breaks and footnote padding to PAGESIZE are not verified, so the
//! caller fails loud on them (`blocker`).
const std = @import("std");
const Dataset = @import("dataset.zig").Dataset;
const io = @import("io.zig");
const Titles = @import("sql.zig").Titles;

pub const path = "Contents.DataSet.Position";

/// Other CONTENTS objects opensas cannot list in SAS layout. A selection that
/// accepts any of them must fail loud instead of printing a partial listing.
pub const other_paths = [_][]const u8{
    "Contents.DataSet.Attributes", "Contents.DataSet.EngineHost",
    "Contents.DataSet.Variables",  "Contents.DataSet.Varlist",
    "Contents.DataSet.Sortedby",   "Contents.DataSet.Indexes",
    "Contents.DataSet.IntegrityConstraints", "Contents.Directory",
    "Contents.Members",
};

const title = "Variables in Creation Order";

const Table = struct {
    cols: [7][]const []const u8 = undefined, // cell texts per column, heading first
    right: [7]bool = undefined,
    w: [7]usize = undefined,
    n: usize = 0,
    width: usize = 0,
    gutter: usize = 4,
};

fn build(a: std.mem.Allocator, ds: *const Dataset, lens: []const usize, gutter: usize) !Table {
    const cols = ds.columns.items;
    var any_fmt = false;
    var any_inf = false;
    var any_lbl = false;
    for (cols) |c| {
        any_fmt = any_fmt or (c.format != null and c.format.?.len > 0);
        any_inf = any_inf or (c.informat != null and c.informat.?.len > 0);
        any_lbl = any_lbl or (c.label != null and c.label.?.len > 0);
    }
    var t: Table = .{ .gutter = gutter };
    const Kind = enum { num, name, type, len, fmt, inf, lbl };
    var kinds: [7]Kind = undefined;
    for ([_]Kind{ .num, .name, .type, .len, .fmt, .inf, .lbl }) |k| {
        if ((k == .fmt and !any_fmt) or (k == .inf and !any_inf) or (k == .lbl and !any_lbl)) continue;
        kinds[t.n] = k;
        t.n += 1;
    }
    for (kinds[0..t.n], 0..) |k, j| {
        const cells = try a.alloc([]const u8, cols.len + 1);
        cells[0] = switch (k) {
            .num => "#",
            .name => "Variable",
            .type => "Type",
            .len => "Len",
            .fmt => "Format",
            .inf => "Informat",
            .lbl => "Label",
        };
        for (cols, 0..) |c, ci| cells[ci + 1] = switch (k) {
            .num => try std.fmt.allocPrint(a, "{d}", .{ci + 1}),
            .name => c.name,
            .type => if (c.type == .num) "Num" else "Char",
            .len => try std.fmt.allocPrint(a, "{d}", .{lens[ci]}),
            .fmt => try std.ascii.allocUpperString(a, c.format orelse ""),
            .inf => try std.ascii.allocUpperString(a, c.informat orelse ""),
            .lbl => c.label orelse "",
        };
        t.cols[j] = cells;
        t.right[j] = k == .num or k == .len;
        var w: usize = 0;
        for (cells) |s| w = @max(w, s.len);
        t.w[j] = w;
        t.width += w + (if (j > 0) gutter else 0);
    }
    return t;
}

/// LINESIZE in effect; unset = SAS 9.4's batch startup value 132.
fn lineSize() usize {
    return if (io.global_linesize == 0) 132 else io.global_linesize;
}

/// The widest gutter (4, then 3, then 2) whose table fits LINESIZE.
fn fit(a: std.mem.Allocator, ds: *const Dataset, lens: []const usize) !?Table {
    const ls = lineSize();
    var g: usize = 4;
    while (g >= 2) : (g -= 1) {
        const t = try build(a, ds, lens, g);
        if (t.width <= ls) return t;
    }
    return null;
}

fn lineCount(ds: *const Dataset, titles: ?*const Titles) usize {
    var n: usize = 0;
    if (titles) |g| for (g.titles) |ln| {
        if (ln != null) n += 1;
    };
    if (io.global_center) n = centeredTitleLines(titles);
    return n + 7 + ds.columns.items.len;
}

/// Title lines SAS prints under CENTER: every slot up to the last set one.
fn centeredTitleLines(titles: ?*const Titles) usize {
    var n: usize = 0;
    if (titles) |g| for (g.titles, 0..) |ln, i| {
        if (ln != null) n = i + 1;
    };
    return n;
}

fn centered(a: std.mem.Allocator, out: *std.ArrayList(u8), text: []const u8, ls: usize) !void {
    try out.appendNTimes(a, ' ', (ls -| text.len) / 2);
    try out.appendSlice(a, text);
    try out.append(a, '\n');
}

/// The step's titles under CENTER. When `replace`, the left-aligned copy the
/// caller already stamped ends `out` and is swapped for the centred lines.
fn centerTitles(a: std.mem.Allocator, out: *std.ArrayList(u8), titles: ?*const Titles, replace: bool) !void {
    const g = titles orelse return;
    if (replace) {
        var plain: std.ArrayList(u8) = .empty;
        try g.emitTitles(a, &plain);
        // ponytail: the left-aligned titles are stamped by main.zig just
        // before the procedure runs; anything else at the tail is a bug.
        std.debug.assert(std.mem.endsWith(u8, out.items, plain.items));
        out.shrinkRetainingCapacity(out.items.len - plain.items.len);
    }
    const ls = lineSize();
    for (g.titles[0..centeredTitleLines(titles)]) |ln| try centered(a, out, ln orelse "", ls);
}

/// Why this listing cannot be produced in SAS layout, or null when it can.
pub fn blocker(a: std.mem.Allocator, ds: *const Dataset, lens: []const usize, titles: ?*const Titles) !?[]const u8 {
    if (io.global_center and centeredTitleLines(titles) == 0)
        return "under OPTIONS CENTER with no title (the page-start blank lines are not settled)";
    if (io.global_center) if (titles) |g| for (g.titles) |ln| if (ln) |t| if (t.len > lineSize())
        return "under OPTIONS CENTER with a title wider than LINESIZE (folding is not verified)";
    if (titles) |g| for (g.footnotes) |ln| if (ln != null) return "with an active FOOTNOTE (page padding is not verified)";
    if (try fit(a, ds, lens) == null) return "wider than LINESIZE even with 2-blank gutters (folding is not verified)";
    const ps = if (io.global_pagesize == 0) 15 else io.global_pagesize;
    if (lineCount(ds, titles) > ps) return "longer than PAGESIZE (page breaks are not verified)";
    return null;
}

fn row(a: std.mem.Allocator, out: *std.ArrayList(u8), t: Table, r: usize, trim: bool, margin: usize) !void {
    const start = out.items.len;
    try out.appendNTimes(a, ' ', margin);
    for (0..t.n) |j| {
        if (j > 0) try out.appendNTimes(a, ' ', t.gutter);
        const s = t.cols[j][r];
        const pad = t.w[j] - s.len;
        if (t.right[j]) try out.appendNTimes(a, ' ', pad);
        try out.appendSlice(a, s);
        if (!t.right[j]) try out.appendNTimes(a, ' ', pad);
    }
    if (trim) out.shrinkRetainingCapacity(start + std.mem.trimEnd(u8, out.items[start..], " ").len);
    try out.append(a, '\n');
}

/// One member's page. `first` = the step already printed the titles.
pub fn render(a: std.mem.Allocator, out: *std.ArrayList(u8), ds: *const Dataset, lens: []const usize, titles: ?*const Titles, first: bool) !void {
    const center = io.global_center;
    const ls = lineSize();
    if (center) try centerTitles(a, out, titles, first) else if (!first) if (titles) |g| try g.emitTitles(a, out);
    const t = (try fit(a, ds, lens)).?; // `blocker` ran first
    const margin = if (center) (ls - t.width) / 2 else 0;
    try out.append(a, '\n');
    if (center) try centered(a, out, "The CONTENTS Procedure", ls) else try out.appendSlice(a, "The CONTENTS Procedure\n");
    try out.append(a, '\n');
    try out.appendNTimes(a, ' ', margin + (t.width - title.len + 1) / 2);
    try out.appendSlice(a, title ++ "\n \n");
    try row(a, out, t, 0, true, margin);
    try out.append(a, '\n');
    for (1..ds.columns.items.len + 1) |r| try row(a, out, t, r, false, margin);
    try out.append(a, '\n'); // the blank line SAS prints before the next page
}

test "STAT-CONTENTS-001 Position layout drops empty Format/Informat/Label columns" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var ds = Dataset.init(a, "d2");
    _ = try ds.addColumn("a", .num);
    _ = try ds.addColumn("b", .char);
    var out: std.ArrayList(u8) = .empty;
    const saved = io.global_center;
    defer io.global_center = saved;
    io.global_center = false;
    try render(a, &out, &ds, &.{ 8, 1 }, null, true);
    // SAS 9.4M9: `data d2; a=1; b='x'; run;` VARNUM + ODS SELECT POSITION.
    try std.testing.expectEqualStrings(
        "\nThe CONTENTS Procedure\n\n Variables in Creation Order\n \n#    Variable    Type    Len\n\n1    a           Num       8\n2    b           Char      1\n\n",
        out.items,
    );
}

test "STAT-CONTENTS-001 Position layout under OPTIONS CENTER" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var ds = Dataset.init(a, "d2");
    _ = try ds.addColumn("a", .num);
    _ = try ds.addColumn("b", .char);
    const saved = .{ io.global_center, io.global_linesize };
    defer {
        io.global_center = saved[0];
        io.global_linesize = saved[1];
    }
    io.global_center = true;
    io.global_linesize = 99;
    var g: Titles = .{};
    g.titles[0] = "C03 ls99 d2 odd";
    g.titles[2] = "t3";
    var out: std.ArrayList(u8) = .empty;
    try g.emitTitles(a, &out); // what main.zig stamps before the procedure
    try render(a, &out, &ds, &.{ 8, 1 }, &g, true);
    // SAS 9.4M9, OPTIONS CENTER LINESIZE=99 (output/c001 probes): margins
    // floor((99 - w) / 2); the unset TITLE2 is a line of 49 blanks.
    const m = " " ** 35;
    try std.testing.expectEqualStrings(
        (" " ** 42) ++ "C03 ls99 d2 odd\n" ++ (" " ** 49) ++ "\n" ++ (" " ** 48) ++ "t3\n\n" ++
            (" " ** 38) ++ "The CONTENTS Procedure\n\n" ++ (" " ** 36) ++ "Variables in Creation Order\n \n" ++
            m ++ "#    Variable    Type    Len\n\n" ++ m ++ "1    a           Num       8\n" ++ m ++ "2    b           Char      1\n\n",
        out.items,
    );
}
