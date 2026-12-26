//! PROC LOESS (STAT-LOESS-001): declarations, variable roles, BY / ID / WEIGHT
//! and missing values, with the one computational path that is established:
//! one dependent and one independent variable, DEGREE=1, explicit SMOOTH=
//! values, kd-tree fitting points with linear blending (S154 Chapter 78,
//! PDF pp. 5770-5785; "k-d Trees and Blending", p. 5777).
//!
//! Established (reference listing + batched SAS 9.4 runs, independent hand
//! computation in tests/corpus/stat_loess001_*.sas):
//!   * q = floor(n*s) local points, tricube weights w_i*(1-(d/d_q)^3)^3 where
//!     d_q is the q-th smallest distance from the fitting point (d >= d_q
//!     gets weight 0), local linear fit evaluated at the fitting point.
//!   * kd tree on the sorted x: bucket size floor(n*s/5); a cell with more
//!     points than the bucket splits at x of the lower median point
//!     (m = (l+u)/2, 1-based); a split value equal to a cell bound ends the
//!     cell. Fitting points are the vertices (data min/max, no expansion) and
//!     every split value; observations are linearly interpolated.
//!   * WEIGHT: observations with a missing or nonpositive weight are
//!     excluded; weights multiply the local weights; the residual sum of
//!     squares is weighted.
//!   * Missing dependent/independent values exclude the observation; Output
//!     Statistics numbers the used observations 1..n.
//! Everything else is a loud gap naming the owning ticket.
const std = @import("std");
const proc = @import("../proc.zig");
const lex = @import("../lexer.zig");
const diag = @import("../diag.zig");
const format = @import("../format.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Value = @import("../value.zig").Value;
const by = @import("by_groups.zig");
const A = std.mem.Allocator;
const Out = std.ArrayList(u8);
const eq = std.ascii.eqlIgnoreCase;

pub const Spec = struct {
    input: proc.ProcInput,
    plots_none: bool = false,
    dep: usize,
    indep: usize,
    smooth: []const f64,
    residual: bool = false,
    output_statistics: bool = false,
    weight: ?usize = null,
    ids: []const usize = &.{},
    by_cols: []const usize = &.{},
    by_desc: []const bool = &.{},
    notsorted: bool = false,
    line: usize = 0,
};

fn at(t: []const lex.Token, i: usize, tag: lex.Tag) bool {
    return i < t.len and t[i].tag == tag;
}
fn kw(t: []const lex.Token, i: usize, name: []const u8) bool {
    return at(t, i, .name) and eq(t[i].text, name);
}
fn ln(t: []const lex.Token, i: usize) usize {
    return if (i < t.len) t[i].line else if (t.len > 0) t[t.len - 1].line else 0;
}
fn gap(cx: proc.ProcCtx, line: usize, comptime fmt: []const u8, args: anytype) diag.Error {
    return proc.failGap(cx.diags, line, "PROC LOESS: " ++ fmt, args);
}
fn invalid(cx: proc.ProcCtx, t: []const lex.Token, i: usize) diag.Error {
    return cx.diags.fail(error.ParseError, ln(t, i), "Syntax error, statement or option not valid in PROC LOESS: {s}", .{if (i < t.len) t[i].text else "end of step"});
}

fn numVar(cx: proc.ProcCtx, ds: *const Dataset, tok: lex.Token) diag.Error!usize {
    const ci = ds.indexOf(tok.text) orelse return cx.diags.fail(error.ParseError, tok.line, "Variable {s} not found.", .{try std.ascii.allocUpperString(cx.arena, tok.text)});
    // Verified (SAS 9.4): a character MODEL variable.
    if (ds.columns.items[ci].type != .num) return cx.diags.fail(error.ParseError, tok.line, "Variable {s} in list does not match type prescribed for this list.", .{ds.columns.items[ci].name});
    return ci;
}

pub fn parse(cx: proc.ProcCtx, t: []const lex.Token) diag.Error!Spec {
    const a = cx.arena;
    if (!kw(t, 0, "proc") or !kw(t, 1, "loess")) return cx.diags.fail(error.ParseError, ln(t, 0), "PROC LOESS: invalid procedure header", .{});
    var i: usize = 2;
    var name: ?[]const u8 = null;
    var plots_none = false;
    while (!at(t, i, .semicolon)) {
        if (i >= t.len or at(t, i, .eof)) return invalid(cx, t, i);
        if (kw(t, i, "data") and at(t, i + 1, .eq) and at(t, i + 2, .name)) {
            i += 3;
            name = t[i - 1].text;
            if (at(t, i, .dot) and at(t, i + 1, .name)) {
                name = try std.fmt.allocPrint(a, "{s}.{s}", .{ name.?, t[i + 1].text });
                i += 2;
            }
            // Dataset options are applied by procInputObs below.
            if (at(t, i, .lparen)) {
                var depth: usize = 0;
                while (i < t.len and !at(t, i, .eof)) : (i += 1) {
                    if (at(t, i, .lparen)) depth += 1;
                    if (at(t, i, .rparen)) {
                        depth -= 1;
                        if (depth == 0) {
                            i += 1;
                            break;
                        }
                    }
                }
            }
        } else if ((kw(t, i, "plots") or kw(t, i, "plot")) and proc.plotsNone(t, i) != null) {
            // SAS 9.4 runs: PLOTS=NONE (PLOT=NONE) draws no graph and changes
            // no table; with ODS Graphics off it says nothing.
            plots_none = true;
            i = proc.plotsNone(t, i).?;
        } else return gap(cx, ln(t, i), "procedure option {s} is not implemented (PLOTS= is STAT-LOESS-012)", .{t[i].text});
    }
    const raw = (if (name) |n| cx.lib.find(n) else proc.lastDataset(cx.lib)) orelse return cx.diags.fail(error.ParseError, ln(t, 0), "PROC LOESS: input data set {s} not found", .{name orelse "_LAST_"});
    const input = try proc.procInputObs(a, raw, t, cx.diags);
    const ds = input.ds;
    var s: Spec = .{ .input = input, .dep = 0, .indep = 0, .smooth = &.{}, .line = ln(t, 0), .plots_none = plots_none };
    var bys: by.Statements = .{};
    var model_seen = false;
    var ids: std.ArrayList(usize) = .empty;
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
        } else if (eq(word, "where")) {
            // Applied by procInputObs.
        } else if (eq(word, "by")) {
            var j = i;
            try bys.read(a, t, &j);
        } else if (eq(word, "id")) {
            if (end == i + 1) return invalid(cx, t, end);
            for (t[i + 1 .. end]) |tok| {
                if (tok.tag != .name) return gap(cx, l, "ID variable lists are not implemented", .{});
                const ci = ds.indexOf(tok.text) orelse return cx.diags.fail(error.ParseError, tok.line, "Variable {s} not found.", .{try std.ascii.allocUpperString(a, tok.text)});
                if (ds.columns.items[ci].type != .num) return gap(cx, l, "character ID variables are not verified", .{});
                try ids.append(a, ci);
            }
        } else if (eq(word, "weight")) {
            if (end != i + 2 or !at(t, i + 1, .name)) return invalid(cx, t, i + 1);
            if (s.weight != null) return gap(cx, l, "repeated WEIGHT statements are not verified", .{});
            const ci = ds.indexOf(t[i + 1].text) orelse return cx.diags.fail(error.ParseError, l, "Variable {s} not found.", .{try std.ascii.allocUpperString(a, t[i + 1].text)});
            if (ds.columns.items[ci].type != .num) return gap(cx, l, "a character WEIGHT variable is not verified", .{});
            s.weight = ci;
        } else if (eq(word, "model")) {
            if (model_seen) return gap(cx, l, "multiple MODEL statements are not implemented (STAT-LOESS-003)", .{});
            model_seen = true;
            try parseModel(cx, ds, t[i + 1 .. end], l, &s);
        } else if (eq(word, "score") or eq(word, "output")) {
            return gap(cx, l, "the {s} statement is not implemented (STAT-LOESS-009/010)", .{word});
        } else if (eq(word, "ods")) {
            return gap(cx, l, "ODS statements inside PROC LOESS (ODS OUTPUT) are not implemented (STAT-LOESS-011)", .{});
        } else if (eq(word, "format") or eq(word, "label") or eq(word, "attrib")) {
            return gap(cx, l, "the {s} statement inside PROC LOESS is not implemented", .{word});
        } else return invalid(cx, t, i);
        i = end;
    }
    if (!model_seen) return cx.diags.fail(error.ParseError, s.line, "PROC LOESS: a MODEL statement is required.", .{});
    if (bys.lists.items.len > 0) {
        const pb = try bys.resolve(a, ds, cx.diags);
        const cols = try a.alloc(usize, pb.names.len);
        for (pb.names, cols) |n, *c| c.* = ds.indexOf(n).?;
        s.by_cols = cols;
        s.by_desc = pb.desc;
        s.notsorted = pb.notsorted;
    }
    s.ids = ids.items;
    return s;
}

fn parseModel(cx: proc.ProcCtx, ds: *const Dataset, m: []const lex.Token, l: usize, s: *Spec) diag.Error!void {
    const a = cx.arena;
    var j: usize = 0;
    if (!at(m, 0, .name)) return cx.diags.fail(error.ParseError, l, "PROC LOESS: MODEL needs dependent=independent", .{});
    if (!at(m, 1, .eq)) return gap(cx, l, "more than one dependent variable is not implemented (STAT-LOESS-003)", .{});
    s.dep = try numVar(cx, ds, m[0]);
    j = 2;
    if (!at(m, j, .name)) return cx.diags.fail(error.ParseError, l, "PROC LOESS: MODEL needs at least one independent variable", .{});
    s.indep = try numVar(cx, ds, m[j]);
    j += 1;
    if (j < m.len and !at(m, j, .slash)) return gap(cx, l, "more than one independent variable is not implemented (STAT-LOESS-003/004)", .{});
    var smooth: std.ArrayList(f64) = .empty;
    if (at(m, j, .slash)) j += 1;
    while (j < m.len) {
        if (!at(m, j, .name)) return cx.diags.fail(error.ParseError, m[j].line, "Syntax error in MODEL options near {s}", .{m[j].text});
        const o = m[j].text;
        if (eq(o, "smooth") and at(m, j + 1, .eq)) {
            j += 2;
            if (smooth.items.len > 0) return gap(cx, l, "repeated SMOOTH= options are not verified", .{});
            while (at(m, j, .number)) : (j += 1) {
                const v = std.fmt.parseFloat(f64, m[j].text) catch return cx.diags.fail(error.ParseError, l, "PROC LOESS: invalid SMOOTH= value {s}", .{m[j].text});
                if (!(v > 0 and v <= 1)) return gap(cx, l, "SMOOTH= value {s} outside (0,1] is not verified", .{m[j].text});
                try smooth.append(a, v);
            }
            if (smooth.items.len == 0) return cx.diags.fail(error.ParseError, l, "PROC LOESS: SMOOTH= needs a value list", .{});
        } else if (eq(o, "degree") and at(m, j + 1, .eq) and at(m, j + 2, .number)) {
            if (!std.mem.eql(u8, m[j + 2].text, "1")) return gap(cx, l, "DEGREE={s} is not implemented (STAT-LOESS-005)", .{m[j + 2].text});
            j += 3;
        } else if (eq(o, "residual") or eq(o, "r")) {
            s.residual = true;
            j += 1;
        } else if (eq(o, "details") and at(m, j + 1, .lparen) and kw(m, j + 2, "outputstatistics") and at(m, j + 3, .rparen)) {
            s.output_statistics = true;
            j += 4;
        } else return gap(cx, l, "MODEL option {s} is not implemented (STAT-LOESS-003..011)", .{o});
    }
    if (smooth.items.len == 0) return gap(cx, l, "automatic smoothing parameter selection (no SMOOTH=) is not implemented (STAT-LOESS-008)", .{});
    if (s.output_statistics and smooth.items.len > 1) return gap(cx, l, "DETAILS(OutputStatistics) with several SMOOTH= values is not verified", .{});
    s.smooth = smooth.items;
}

// ---------------------------------------------------------------- fitting

pub const Fit = struct {
    vertices: usize,
    bucket: usize,
    q: usize,
    rss: f64,
    pred: []f64,
};

/// floor(v) for a product that must not sit within rounding of an integer;
/// such ties are a gap because SAS's own rounding of n*s is not established.
fn safeFloor(v: f64) ?usize {
    const r = @round(v);
    if (v != r and @abs(v - r) <= 1e-9 * @max(1.0, @abs(v))) return null;
    return @intFromFloat(@floor(v));
}

/// Local linear fit at c; returns null when the local SSCP matrix is
/// singular (fewer than two points with positive weight) or badly
/// conditioned. ponytail: the conditioning screen only refuses; SAS's
/// singular-point handling is a gap (reference WARNING at SMOOTH=0.1).
fn localFit(a: A, x: []const f64, y: []const f64, w: []const f64, q: usize, c: f64) !?f64 {
    const d = try a.alloc(f64, x.len);
    for (x, d) |xi, *di| di.* = @abs(xi - c);
    std.mem.sort(f64, d, {}, std.sort.asc(f64));
    const h = d[q - 1];
    if (!(h > 0)) return null;
    var s0: f64 = 0;
    var s1: f64 = 0;
    var s2: f64 = 0;
    var t0: f64 = 0;
    var t1: f64 = 0;
    var positive: usize = 0;
    for (x, y, w) |xi, yi, wi| {
        const dist = @abs(xi - c);
        if (dist >= h) continue;
        const r = dist / h;
        const u = 1 - r * r * r;
        const lw = wi * u * u * u;
        if (!(lw > 0)) continue;
        positive += 1;
        const dx = xi - c;
        s0 += lw;
        s1 += lw * dx;
        s2 += lw * dx * dx;
        t0 += lw * yi;
        t1 += lw * dx * yi;
    }
    if (positive < 2) return null;
    const det = s0 * s2 - s1 * s1;
    if (!(det > 1e-10 * s0 * s2)) return null;
    return (s2 * t0 - s1 * t1) / det;
}

pub const FitError = error{ OutOfMemory, Singular, Unestablished };

/// x must be free of ties (checked by the caller).
pub fn fit(a: A, x: []const f64, y: []const f64, w: []const f64, smooth: f64) FitError!Fit {
    const n = x.len;
    const nf: f64 = @floatFromInt(n);
    const q = safeFloor(nf * smooth) orelse return error.Unestablished;
    // Verified (reference, SMOOTH=0.1 with n=37): floor(n*s/5) = 0 lists bucket size 1.
    const bucket = @max(1, safeFloor(nf * smooth / 5) orelse return error.Unestablished);
    if (q < 2) return error.Unestablished;
    const xs = try a.dupe(f64, x);
    std.mem.sort(f64, xs, {}, std.sort.asc(f64));
    var verts: std.ArrayList(f64) = .empty;
    try verts.append(a, xs[0]);
    try verts.append(a, xs[n - 1]);
    const Cell = struct { l: usize, u: usize, lo: f64, hi: f64 };
    var cells: std.ArrayList(Cell) = .empty;
    try cells.append(a, .{ .l = 1, .u = n, .lo = xs[0], .hi = xs[n - 1] });
    var p: usize = 0;
    while (p < cells.items.len) : (p += 1) {
        const cl = cells.items[p];
        if (cl.u - cl.l + 1 <= bucket) continue;
        const m = (cl.l + cl.u) / 2;
        const v = xs[m - 1];
        if (v == cl.lo or v == cl.hi) continue;
        try verts.append(a, v);
        try cells.append(a, .{ .l = cl.l, .u = m, .lo = cl.lo, .hi = v });
        try cells.append(a, .{ .l = m + 1, .u = cl.u, .lo = v, .hi = cl.hi });
    }
    std.mem.sort(f64, verts.items, {}, std.sort.asc(f64));
    const vfit = try a.alloc(f64, verts.items.len);
    for (verts.items, vfit) |v, *f| f.* = (try localFit(a, x, y, w, q, v)) orelse return error.Singular;
    const pred = try a.alloc(f64, n);
    var rss: f64 = 0;
    for (x, y, w, pred) |xi, yi, wi, *pi| {
        // Linear blending between the enclosing vertices.
        var k: usize = 0;
        while (k + 2 < verts.items.len and verts.items[k + 1] < xi) k += 1;
        const v0 = verts.items[k];
        const v1 = verts.items[k + 1];
        const tt = (xi - v0) / (v1 - v0);
        pi.* = if (xi == v0) vfit[k] else if (xi == v1) vfit[k + 1] else (1 - tt) * vfit[k] + tt * vfit[k + 1];
        rss += wi * (yi - pi.*) * (yi - pi.*);
    }
    return .{ .vertices = verts.items.len, .bucket = bucket, .q = q, .rss = rss, .pred = pred };
}

// ---------------------------------------------------------------- listing

fn fmtWidth(spec: []const u8) ?usize {
    var k: usize = 0;
    while (k < spec.len and std.ascii.isAlphabetic(spec[k])) k += 1;
    var e = k;
    while (e < spec.len and std.ascii.isDigit(spec[e])) e += 1;
    if (e == k) return null;
    return std.fmt.parseInt(usize, spec[k..e], 10) catch null;
}

/// Verified unformatted rendering: five decimals in width 11, zero as "0",
/// missing as ".". Tiny or wide values use SAS's D-style rules, which are
/// not established, so they refuse.
fn num5(cx: proc.ProcCtx, v: f64) diag.Error![]const u8 {
    if (std.math.isNan(v)) return ".";
    if (v == 0) return "0";
    if (@abs(v) < 1e-3 or @abs(v) >= 1e5) return gap(cx, 0, "rendering of the value {e} is not verified", .{v});
    return try std.fmt.allocPrint(cx.arena, "{d:.5}", .{v});
}

const Col = struct { width: usize, fmt: ?[]const u8 };

fn column(cx: proc.ProcCtx, ds: *const Dataset, ci: usize, header: []const u8) diag.Error!Col {
    const info = ds.columns.items[ci];
    if (info.format) |f| {
        const wdt = fmtWidth(f) orelse return gap(cx, 0, "the format {s} of {s} has no width; its rendering is not verified", .{ f, info.name });
        if (header.len > wdt) return gap(cx, 0, "a variable name longer than its format width is not verified", .{});
        return .{ .width = wdt, .fmt = f };
    }
    if (header.len > 11) return gap(cx, 0, "a variable name longer than 11 characters is not verified", .{});
    return .{ .width = 11, .fmt = null };
}

fn cell(cx: proc.ProcCtx, col: Col, v: f64) diag.Error![]const u8 {
    if (col.fmt) |f| {
        const txt = std.mem.trim(u8, format.apply(cx.arena, .{ .num = v }, f) catch return gap(cx, 0, "format {s} is not supported here", .{f}), " ");
        if (txt.len > col.width) return gap(cx, 0, "formatted value wider than its format", .{});
        return txt;
    }
    return num5(cx, v);
}

fn pad(a: A, out: *Out, n: usize) !void {
    try out.appendNTimes(a, ' ', n);
}
fn right(a: A, out: *Out, text: []const u8, width: usize) !void {
    if (text.len < width) try pad(a, out, width - text.len);
    try out.appendSlice(a, text);
}
fn endLine(a: A, out: *Out) !void {
    while (out.items.len > 0 and out.items[out.items.len - 1] == ' ') out.items.len -= 1;
    try out.append(a, '\n');
}

fn pageStart(cx: proc.ProcCtx, out: *Out, first: *bool, byline: []const u8) !void {
    const a = cx.arena;
    if (!first.*) if (cx.listing_titles) |titles| try titles.emitTitles(a, out);
    first.* = false;
    try out.append(a, '\n');
    if (byline.len > 0) try out.print(a, "{s}\n\n", .{byline});
    try out.appendSlice(a, "The LOESS Procedure\n");
}

fn scaling(cx: proc.ProcCtx, out: *Out, ds: *const Dataset, ci: usize, lo: f64, hi: f64) diag.Error!void {
    const a = cx.arena;
    const name = ds.columns.items[ci].name;
    const col = try column(cx, ds, ci, name);
    const width = 13 + 17 + col.width;
    const title = "Independent Variable Scaling";
    const applied = "Scaling applied: None";
    try out.append(a, '\n');
    try pad(a, out, (width - title.len) / 2);
    try out.print(a, "{s}\n \n", .{title});
    try pad(a, out, (width - applied.len) / 2);
    try out.print(a, "{s}\n \n", .{applied});
    try out.appendSlice(a, "Statistic");
    try right(a, out, name, width - 9);
    try out.appendSlice(a, "\n\nMinimum Value");
    try right(a, out, try cell(cx, col, lo), width - 13);
    try out.appendSlice(a, "\nMaximum Value");
    try right(a, out, try cell(cx, col, hi), width - 13);
    try out.append(a, '\n');
}

fn smoothText(a: A, v: f64) ![]const u8 {
    return std.fmt.allocPrint(a, "{d}", .{v});
}

fn fitSummary(cx: proc.ProcCtx, out: *Out, n: usize, smooth: f64, f: Fit) diag.Error!void {
    const a = cx.arena;
    const labels = [_][]const u8{ "Fit Method", "Blending", "Number of Observations", "Number of Fitting Points", "kd Tree Bucket Size", "Degree of Local Polynomials", "Smoothing Parameter", "Points in Local Neighborhood", "Residual Sum of Squares" };
    const values = [_][]const u8{
        "kd Tree",                                         "Linear",
        try std.fmt.allocPrint(a, "{d}", .{n}),            try std.fmt.allocPrint(a, "{d}", .{f.vertices}),
        try std.fmt.allocPrint(a, "{d}", .{f.bucket}),     "1",
        try std.fmt.allocPrint(a, "{d:.5}", .{smooth}),    try std.fmt.allocPrint(a, "{d}", .{f.q}),
        if (f.rss == 0) "0" else try num5(cx, f.rss),
    };
    const lw = 28;
    const width = lw + 15;
    try out.append(a, '\n');
    try pad(a, out, (width - 11) / 2);
    try out.appendSlice(a, "Fit Summary\n\n");
    for (labels, values) |l, v| {
        try out.appendSlice(a, l);
        try right(a, out, v, width - l.len);
        try out.append(a, '\n');
    }
}

fn outputStatistics(cx: proc.ProcCtx, out: *Out, s: Spec, ds: *const Dataset, rows: []const []const Value, pred: []const f64) diag.Error!void {
    const a = cx.arena;
    var cols: std.ArrayList(usize) = .empty;
    try cols.appendSlice(a, s.ids);
    try cols.append(a, s.indep);
    try cols.append(a, s.dep);
    const specs = try a.alloc(Col, cols.items.len);
    var width: usize = 8;
    for (cols.items, specs) |ci, *c| {
        c.* = try column(cx, ds, ci, ds.columns.items[ci].name);
        width += 4 + c.width;
    }
    const dep_name = ds.columns.items[s.dep].name;
    if (dep_name.len > 11) return gap(cx, 0, "a dependent variable name longer than 11 characters is not verified", .{});
    width += 15;
    if (s.residual) width += 15;
    const title = "Output Statistics";
    try out.append(a, '\n');
    // Verified: an odd excess rounds up here (ID table, width 68: 26
    // spaces), unlike Fit Summary (width 46: 17 spaces).
    try pad(a, out, (width - title.len + 1) / 2);
    try out.print(a, "{s}\n \n", .{title});
    try pad(a, out, width - 15 - (if (s.residual) @as(usize, 15) else 0));
    try right(a, out, "Predicted", 15);
    try endLine(a, out);
    try right(a, out, "Obs", 8);
    for (cols.items, specs) |ci, c| try right(a, out, ds.columns.items[ci].name, 4 + c.width);
    try right(a, out, dep_name, 15);
    if (s.residual) try right(a, out, "Residual", 15);
    try out.appendSlice(a, "\n\n");
    for (rows, pred, 1..) |row, p, k| {
        try right(a, out, try std.fmt.allocPrint(a, "{d}", .{k}), 8);
        for (cols.items, specs) |ci, c| try right(a, out, try cell(cx, c, row[ci].num), 4 + c.width);
        try right(a, out, try num5(cx, p), 15);
        if (s.residual) try right(a, out, try num5(cx, row[s.dep].num - p), 15);
        try out.append(a, '\n');
    }
}

pub fn run(cx: proc.ProcCtx, out: *Out, t: []const lex.Token) diag.Error!void {
    const a = cx.arena;
    const s = try parse(cx, t);
    const ds = s.input.ds;
    const groups = try by.checkedSlices(a, ds, s.by_cols, s.by_desc, s.notsorted, cx.diags);
    // Everything is computed and rendered before anything is listed, so a
    // gap never leaves a partial listing behind.
    var body: Out = .empty;
    var first = true;
    for (groups) |grp| {
        var byline: []const u8 = "";
        if (s.by_cols.len > 0) if (grp.rep) |rep| {
            var tmp: Out = .empty;
            try by.appendLine(a, &tmp, ds, rep, s.by_cols);
            byline = std.mem.trim(u8, tmp.items, " \n");
        };
        var used: std.ArrayList([]const Value) = .empty;
        var xv: std.ArrayList(f64) = .empty;
        var yv: std.ArrayList(f64) = .empty;
        var wv: std.ArrayList(f64) = .empty;
        for (grp.rows) |row| {
            const xx = row[s.indep].num;
            const yy = row[s.dep].num;
            if (std.math.isNan(xx) or std.math.isNan(yy)) continue;
            var ww: f64 = 1;
            if (s.weight) |wc| {
                ww = row[wc].num;
                // Verified (SAS 9.4): missing, zero and negative weights drop the observation.
                if (std.math.isNan(ww) or !(ww > 0)) continue;
            }
            if (!std.math.isFinite(xx) or !std.math.isFinite(yy) or !std.math.isFinite(ww)) return cx.diags.fail(error.ExecError, s.line, "PROC LOESS: nonfinite input value", .{});
            try used.append(a, row);
            try xv.append(a, xx);
            try yv.append(a, yy);
            try wv.append(a, ww);
        }
        // Verified (SAS 9.4) message for an input without usable observations.
        if (used.items.len == 0) return cx.diags.fail(error.ExecError, s.line, "No fit is being done as the number of fitting points is less than the number of predictors.", .{});
        const sorted = try a.dupe(f64, xv.items);
        std.mem.sort(f64, sorted, {}, std.sort.asc(f64));
        for (sorted[1..], sorted[0 .. sorted.len - 1]) |b, c| if (b == c) return gap(cx, s.line, "tied independent-variable values (kd-tree tie handling) are not verified (STAT-LOESS-004)", .{});
        try pageStart(cx, &body, &first, byline);
        try scaling(cx, &body, ds, s.indep, sorted[0], sorted[sorted.len - 1]);
        for (s.smooth) |sm| {
            const f = fit(a, xv.items, yv.items, wv.items, sm) catch |e| switch (e) {
                error.OutOfMemory => return error.OutOfMemory,
                error.Singular => return gap(cx, s.line, "a numerically singular local SSCP matrix at smoothing parameter {d} is not implemented (STAT-LOESS-005)", .{sm}),
                error.Unestablished => return gap(cx, s.line, "smoothing parameter {d} gives a neighborhood or bucket size whose SAS rounding is not established (STAT-LOESS-004)", .{sm}),
            };
            const sub = try std.fmt.allocPrint(a, "Smoothing Parameter: {s}\nDependent Variable: {s}\n", .{ try smoothText(a, sm), ds.columns.items[s.dep].name });
            if (s.output_statistics) {
                try pageStart(cx, &body, &first, byline);
                try body.appendSlice(a, sub);
                try outputStatistics(cx, &body, s, ds, used.items, f.pred);
            }
            try pageStart(cx, &body, &first, byline);
            try body.appendSlice(a, sub);
            try fitSummary(cx, &body, used.items.len, sm, f);
        }
    }
    try out.appendSlice(a, body.items);
    // Every LOESS fit draws by default (SAS 9.4 ODS TRACE: three graphs for
    // each SMOOTH= value, two more that compare several values).
    if (!s.plots_none and cx.graphsOn()) try proc.missingDefaultGraphNamed(cx, 0, if (s.smooth.len > 1) &.{ "FitPlot", "ResidualPlot", "DiagnosticsPanel", "FitPanel", "ResidualsBySmooth" } else &.{ "FitPlot", "ResidualPlot", "DiagnosticsPanel" }, "PROC LOESS: the default fit and residual plots under ODS GRAPHICS ON are not implemented; use PLOTS=NONE or ODS GRAPHICS OFF", .{});
}

// ---------------------------------------------------------------- tests

const testing = std.testing;

fn melanoma(a: A) !*Dataset {
    const ds = try a.create(Dataset);
    ds.* = Dataset.init(a, "melanoma");
    _ = try ds.addColumn("Year", .num);
    _ = try ds.addColumn("Incidences", .num);
    const y = [_]f64{ 0.9, 0.8, 0.8, 1.3, 1.4, 1.2, 1.7, 1.8, 1.6, 1.5, 1.5, 2.0, 2.5, 2.7, 2.9, 2.5, 3.1, 2.4, 2.2, 2.9, 2.5, 2.6, 3.2, 3.8, 4.2, 3.9, 3.7, 3.3, 3.7, 3.9, 4.1, 3.8, 4.7, 4.4, 4.8, 4.8, 4.8 };
    for (y, 0..) |yy, k| try ds.appendRow(&.{ .{ .num = 1936 + @as(f64, @floatFromInt(k)) }, .{ .num = yy } });
    return ds;
}

test "STAT-LOESS-001 kd-tree fit reproduces the SAS Fit Summary values" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const ds = try melanoma(a);
    var x: [37]f64 = undefined;
    var y: [37]f64 = undefined;
    var w: [37]f64 = undefined;
    for (ds.rows.items, 0..) |r, k| {
        x[k] = r[0].num;
        y[k] = r[1].num;
        w[k] = 1;
    }
    // Reference listing (SAS 9.4): fitting points, bucket, q and RSS.
    const cases = [_]struct { s: f64, v: usize, b: usize, q: usize, rss: f64 }{
        .{ .s = 0.25, .v = 37, .b = 1, .q = 9, .rss = 2.03105 },
        .{ .s = 0.4, .v = 22, .b = 2, .q = 14, .rss = 3.38741 },
        .{ .s = 0.6, .v = 14, .b = 4, .q = 22, .rss = 4.09821 },
        .{ .s = 15.5 / 37.0, .v = 17, .b = 3, .q = 15, .rss = 3.42229 },
        .{ .s = 25.5 / 37.0, .v = 9, .b = 5, .q = 25, .rss = 4.05838 },
    };
    for (cases) |c| {
        const f = try fit(a, &x, &y, &w, c.s);
        try testing.expectEqual(c.v, f.vertices);
        try testing.expectEqual(c.b, f.bucket);
        try testing.expectEqual(c.q, f.q);
        // Half a unit in the fifth printed decimal.
        try testing.expect(@abs(f.rss - c.rss) <= 0.5e-5);
    }
    const f = try fit(a, &x, &y, &w, 0.25);
    try testing.expect(@abs(f.pred[0] - 0.76235) <= 0.5e-5);
    try testing.expect(@abs(f.pred[36] - 4.91602) <= 0.5e-5);
    try testing.expectError(error.Singular, fit(a, &x, &y, &w, 0.1));
}

test "STAT-LOESS-001 weights multiply local weights and weight the RSS" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const ds = try melanoma(a);
    var x: [37]f64 = undefined;
    var y: [37]f64 = undefined;
    var w: [37]f64 = undefined;
    for (ds.rows.items, 0..) |r, k| {
        x[k] = r[0].num;
        y[k] = r[1].num;
        w[k] = 1 + @as(f64, @floatFromInt((k + 1) % 3));
    }
    // SAS 9.4 batched run: w = 1 + mod(_n_,3), SMOOTH=0.4.
    const f = try fit(a, &x, &y, &w, 0.4);
    try testing.expect(@abs(f.rss - 6.78104) <= 0.5e-5);
    try testing.expect(@abs(f.pred[0] - 0.83654) <= 0.5e-5);
    try testing.expect(@abs(f.pred[36] - 4.91561) <= 0.5e-5);
}

test "STAT-LOESS-001 declarations: gaps and user errors are captured" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var lib = @import("../exec.zig").Library.init(a);
    try lib.put("melanoma", try melanoma(a));
    for ([_][]const u8{
        "proc loess data=melanoma; model incidences=year; run;",
        "proc loess data=melanoma plots=all; model incidences=year / smooth=0.4; run;",
        "proc loess data=melanoma; model incidences=year / smooth=0.4 degree=2; run;",
        "proc loess data=melanoma; model incidences=year / smooth=0.4 clm; run;",
        "proc loess data=melanoma; model incidences=year / smooth=0.4 details(ModelSummary); run;",
        "proc loess data=melanoma; model incidences=year / smooth=0.4; output out=o; run;",
        "proc loess data=melanoma; model incidences=year / smooth=0.4; model year=incidences / smooth=0.4; run;",
        "proc loess data=melanoma; model incidences=year / smooth=0.1; run;",
        "proc loess data=melanoma; model incidences=year / smooth=0.4 0.6 details(OutputStatistics); run;",
        "proc loess data=melanoma; model incidences=year / smooth=1.5; run;",
        "proc loess data=melanoma; model incidences year=year / smooth=0.4; run;",
    }) |src| {
        var d = diag.Diagnostics.init(a);
        var out: Out = .empty;
        const cx = proc.ProcCtx{ .arena = a, .diags = &d, .lib = &lib };
        try testing.expectError(error.ParseError, run(cx, &out, try lex.tokenize(a, src, &d)));
        try testing.expect(d.hasErrors());
        try testing.expectEqual(@as(usize, 0), out.items.len);
    }
    for ([_][]const u8{
        "proc loess data=melanoma; run;",
        "proc loess data=melanoma; model incidences=absent / smooth=0.4; run;",
        "proc loess data=melanoma; model incidences=year / smooth=0.4; weight absent; run;",
        "proc loess data=nothere; model incidences=year / smooth=0.4; run;",
    }) |src| {
        var d = diag.Diagnostics.init(a);
        var out: Out = .empty;
        const cx = proc.ProcCtx{ .arena = a, .diags = &d, .lib = &lib };
        try testing.expectError(error.ParseError, run(cx, &out, try lex.tokenize(a, src, &d)));
        try testing.expect(d.hasErrors());
    }
}
