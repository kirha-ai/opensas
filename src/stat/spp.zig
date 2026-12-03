//! PROC SPP (SAS/STAT 15.4 ch.114, STAT-SPP-001): the PROC statement
//! options DATA= / EDGECORR= / NODUP= / NOPRINT / PLOTS= / SEED= (physical
//! pp.9391-9398), BY (p.9398), the PROCESS point-pattern definition with a
//! user AREA= window and EVENT= role, TREND FIELD() covariate roles, and the
//! default listing of a user-window pattern: the observation counts, the
//! Summary of Point Pattern and the default (or QUADRAT(nx,ny)) Pearson
//! chi-square quadrat test for CSR (p.9410).
//!
//! Every rule below that the guide does not state was established on SAS 9.4
//! in two batched runs on invented data:
//! - an event is a row whose EVENT= value is non-missing and non-zero; with
//!   no EVENT= every row is an event;
//! - a row with a missing coordinate is skipped (one WARNING);
//! - Observations Used counts rows with both coordinates that are events
//!   (duplicates and rows outside the window included) or carry a
//!   non-missing trend field value;
//! - NODUP=TRUE (default) drops all but one of each set of collocated events
//!   (and, per covariate, collocated field values); the Duplicate Event
//!   Observations line shows the number of extra records whenever it is > 0;
//! - Event Observations Read/Used (shown only with a TREND) count the events
//!   left inside the window; a covariate's Read counts its rows with
//!   coordinates and a value, Used drops duplicates and rows outside;
//! - the window is closed; a quadrat column is ceil((x-xmin)/w)-1, clamped
//!   to the first column, so a point on an inner boundary belongs to the
//!   lower quadrat (and likewise in y).
//! Anything else documented (MODEL, COVTEST, PARMS, NLOPTIONS, distance
//! functions, KERNEL, MARK=, a Ripley-Rasson window, QUADRAT DETAILS, plots)
//! is a loud D-009 gap naming its owning ticket.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const parser = @import("../parser.zig");
const lex = @import("../lexer.zig");
const format = @import("../format.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Value = @import("../value.zig").Value;
const by = @import("by_groups.zig");
const chiTail = @import("logistic_fit.zig").chiTail;
const A = std.mem.Allocator;
const Out = std.ArrayList(u8);
const eq = std.ascii.eqlIgnoreCase;

pub const Trend = struct { name: []const u8, col: usize };

pub const Spec = struct {
    input: proc.ProcInput,
    noprint: bool = false,
    nodup: bool = true,
    /// PLOTS= given with a request other than NONE.
    plots: bool = false,
    plots_none: bool = false,
    process: []const u8 = "",
    xcol: usize = 0,
    ycol: usize = 0,
    event: ?usize = null,
    area: [4]f64 = .{ 0, 0, 0, 0 },
    qx: usize = 10,
    qy: usize = 10,
    trends: []const Trend = &.{},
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
fn invalid(cx: proc.ProcCtx, t: []const lex.Token, i: usize) diag.Error {
    return cx.diags.fail(error.ParseError, line(t, i), "PROC SPP: invalid statement or token {s}", .{if (i < t.len and t[i].text.len > 0) t[i].text else "<end or operator>"});
}
fn word(t: []const lex.Token, i: usize, w: []const u8) bool {
    return at(t, i, .name) and eq(t[i].text, w);
}

/// A signed numeric literal at t[i]; advances i.
fn number(t: []const lex.Token, i: *usize) ?f64 {
    var neg = false;
    var j = i.*;
    if (at(t, j, .minus)) {
        neg = true;
        j += 1;
    }
    if (!at(t, j, .number)) return null;
    const v = std.fmt.parseFloat(f64, t[j].text) catch return null;
    i.* = j + 1;
    return if (neg) -v else v;
}

fn column(cx: proc.ProcCtx, ds: *Dataset, t: []const lex.Token, i: usize) diag.Error!usize {
    if (!at(t, i, .name)) return invalid(cx, t, i);
    const ci = ds.indexOf(t[i].text) orelse return cx.diags.fail(error.ParseError, t[i].line, "Variable {s} not found.", .{try std.ascii.allocUpperString(cx.arena, t[i].text)}); // SAS 9.4 wording
    if (ds.columns.items[ci].type != .num) return proc.failGap(cx.diags, t[i].line, "PROC SPP: a character variable {s} in this role is not verified", .{t[i].text});
    return ci;
}

const Pending = struct { name: []const u8, x: []const u8, y: []const u8, v: usize, line: usize };

pub fn parse(cx: proc.ProcCtx, t: []const lex.Token) diag.Error!Spec {
    const a = cx.arena;
    const gap = proc.failGap;
    var s: Spec = .{ .input = undefined };
    var name: ?[]const u8 = null;
    var qualified: ?usize = null;
    var i: usize = 2;
    while (i < t.len and !at(t, i, .semicolon) and !at(t, i, .eof)) {
        if (!at(t, i, .name)) return invalid(cx, t, i);
        const w = t[i].text;
        const valued = at(t, i + 1, .eq);
        if (eq(w, "data") and valued) {
            const first = i + 2;
            if (!at(t, first, .name)) return invalid(cx, t, first);
            var j = first + 1;
            name = t[first].text;
            if (at(t, j, .dot)) {
                if (!at(t, j + 1, .name)) return invalid(cx, t, j + 1);
                name = try std.fmt.allocPrint(a, "{s}.{s}", .{ t[first].text, t[j + 1].text });
                qualified = first;
                j += 2;
            }
            if (at(t, j, .lparen)) j = proc.skipParen(t, j);
            i = j;
        } else if (eq(w, "edgecorr") and valued) {
            // p.9391: EDGECORR=ON|OFF. It acts only on distance functions and
            // kernel estimates (both gaps here), so it is validated only.
            if (!(word(t, i + 2, "on") or word(t, i + 2, "off"))) return cx.diags.fail(error.ParseError, line(t, i + 2), "Syntax error, expecting one of the following: OFF, ON.", .{}); // SAS 9.4 wording
            i += 3;
        } else if (eq(w, "nodup") and valued) {
            // p.9391-9392: NODUP=TRUE<(KEEP=AVG|ONE)> | FALSE. KEEP= changes
            // only retained mark/covariate values, which no output here uses.
            if (word(t, i + 2, "false")) {
                s.nodup = false;
                i += 3;
            } else if (word(t, i + 2, "true")) {
                i += 3;
                if (at(t, i, .lparen)) {
                    if (!(word(t, i + 1, "keep") and at(t, i + 2, .eq) and (word(t, i + 3, "one") or word(t, i + 3, "avg")) and at(t, i + 4, .rparen))) return invalid(cx, t, i + 1);
                    i += 5;
                }
            } else return cx.diags.fail(error.ParseError, line(t, i + 2), "Syntax error, expecting one of the following: FALSE, TRUE.", .{}); // SAS 9.4 wording
        } else if (eq(w, "noprint") and !valued) {
            s.noprint = true;
            i += 1;
        } else if (eq(w, "plots") or eq(w, "plot")) {
            // p.9392-9398: validated only by shape; producing any plot is
            // STAT-SPP-014 (gapped at run time under ODS GRAPHICS ON).
            var j = i + 1;
            if (at(t, j, .lparen)) j = proc.skipParen(t, j);
            if (at(t, j, .eq)) {
                j += 1;
                if (word(t, j, "none") and !at(t, j + 1, .lparen)) {
                    s.plots_none = true;
                    j += 1;
                } else if (at(t, j, .lparen)) {
                    j = proc.skipParen(t, j);
                    s.plots = true;
                } else if (at(t, j, .name)) {
                    j += 1;
                    if (at(t, j, .lparen)) j = proc.skipParen(t, j);
                    s.plots = true;
                } else return invalid(cx, t, j);
            } else s.plots = true;
            i = j;
        } else if (eq(w, "seed") and valued) {
            // p.9398: the SEED= value has to be an integer (no random draws
            // are made by the implemented path).
            var j = i + 2;
            const v = number(t, &j) orelse return invalid(cx, t, i + 2);
            if (v != @floor(v)) return cx.diags.fail(error.ParseError, t[i].line, "Expecting an integer constant.", .{}); // SAS 9.4 wording
            i = j;
        } else return invalid(cx, t, i);
    }
    if (!at(t, i, .semicolon)) return invalid(cx, t, i);
    // SAS 9.4: PROC SPP does not fall back to _LAST_ (p.9391: no default).
    const n = name orelse return cx.diags.fail(error.ParseError, line(t, 0), "No data set open to look up variables.", .{});
    const raw = cx.lib.find(n) orelse return cx.diags.fail(error.ParseError, line(t, 0), "File {s} does not exist.", .{try std.ascii.allocUpperString(a, n)});
    var folded: std.ArrayList(lex.Token) = .empty;
    if (qualified) |q| {
        try folded.appendSlice(a, t[0..q]);
        try folded.append(a, .{ .tag = .name, .text = n, .line = t[q].line });
        try folded.appendSlice(a, t[q + 3 ..]);
    }
    s.input = try proc.procInputObs(a, raw, if (qualified != null) folded.items else t, cx.diags);
    const ds = s.input.ds;

    var bys: by.Statements = .{};
    var trends: std.ArrayList(Pending) = .empty;
    var process_seen = false;
    i += 1;
    while (i < t.len and !at(t, i, .eof)) {
        if (at(t, i, .semicolon)) {
            i += 1;
            continue;
        }
        var end = i;
        while (end < t.len and !at(t, end, .semicolon) and !at(t, end, .eof)) end += 1;
        if (!at(t, i, .name)) return invalid(cx, t, i);
        const w = t[i].text;
        if (eq(w, "run") or eq(w, "quit")) {
            if (end != i + 1) return invalid(cx, t, i + 1);
        } else if (eq(w, "by")) {
            var j = i;
            try bys.read(a, t, &j);
        } else if (eq(w, "process")) {
            // p.9404: only one PROCESS statement.
            if (process_seen) return cx.diags.fail(error.ParseError, t[i].line, "Only one PROCESS statement allowed.", .{}); // SAS 9.4 wording
            process_seen = true;
            try parseProcess(cx, ds, t[0..end], i, &s);
        } else if (eq(w, "trend")) {
            // p.9409: TREND name = FIELD(X-variable, Y-variable, field-variable).
            if (!(at(t, i + 1, .name) and at(t, i + 2, .eq) and word(t, i + 3, "field") and at(t, i + 4, .lparen) and at(t, i + 5, .name) and at(t, i + 6, .comma) and at(t, i + 7, .name) and at(t, i + 8, .comma) and at(t, i + 10, .rparen) and i + 11 == end)) return invalid(cx, t, i + 1);
            for ([_]usize{ i + 5, i + 7 }) |k| _ = try column(cx, ds, t, k);
            const v = try column(cx, ds, t, i + 9);
            for (trends.items) |p| if (eq(p.name, t[i + 1].text)) return gap(cx.diags, t[i].line, "PROC SPP: a repeated TREND name is not verified", .{});
            // SAS 9.4 printed a field variable named cov as "Covariate"; that
            // naming rule is not established.
            if (eq(ds.columns.items[v].name, "cov")) return gap(cx.diags, t[i].line, "PROC SPP: the displayed name of a field variable named COV is not verified (STAT-SPP-013)", .{});
            try trends.append(a, .{ .name = t[i + 1].text, .x = t[i + 5].text, .y = t[i + 7].text, .v = v, .line = t[i].line });
        } else if (eq(w, "model")) {
            return gap(cx.diags, t[i].line, "PROC SPP: the MODEL statement is not implemented (STAT-SPP-003)", .{});
        } else if (eq(w, "covtest")) {
            return gap(cx.diags, t[i].line, "PROC SPP: the COVTEST statement is not implemented (STAT-SPP-009)", .{});
        } else if (eq(w, "parms") or eq(w, "nloptions")) {
            return gap(cx.diags, t[i].line, "PROC SPP: the {s} statement is not implemented (STAT-SPP-008)", .{w});
        } else if (eq(w, "where")) {
            // Applied by procInputObs above.
        } else if (parser.isMidStepSkippable(w)) {
            try parser.noteUnexecuted(cx.diags, t[i..end]);
        } else return invalid(cx, t, i);
        i = end + 1;
    }
    if (!process_seen) return cx.diags.fail(error.ParseError, line(t, 0), "A PROCESS statement is required.", .{}); // SAS 9.4 wording
    const xname = ds.columns.items[s.xcol].name;
    const yname = ds.columns.items[s.ycol].name;
    var tr: std.ArrayList(Trend) = .empty;
    for (trends.items) |p| {
        if (!eq(p.x, xname) or !eq(p.y, yname)) return cx.diags.fail(error.ParseError, p.line, "All TREND statements must use the same coordinates as the PROCESS statement.", .{}); // SAS 9.4 wording
        try tr.append(a, .{ .name = p.name, .col = p.v });
    }
    s.trends = tr.items;
    if (s.trends.len > 0 and s.event == null) return gap(cx.diags, line(t, 0), "PROC SPP: TREND covariates without EVENT= are not verified (p.9391 requires EVENT=)", .{});
    if (s.trends.len > 0 and !s.nodup) return gap(cx.diags, line(t, 0), "PROC SPP: NODUP=FALSE with TREND covariates is not verified", .{});
    // p.9398: only the last BY statement is used.
    if (bys.lists.items.len > 1) bys.lists.items = bys.lists.items[bys.lists.items.len - 1 ..];
    const pb = try bys.resolve(a, ds, cx.diags);
    const cols = try a.alloc(usize, pb.names.len);
    for (pb.names, 0..) |nm, k| cols[k] = ds.indexOf(nm).?;
    s.by_cols = cols;
    s.by_desc = pb.desc;
    s.notsorted = pb.notsorted;
    return s;
}

fn parseProcess(cx: proc.ProcCtx, ds: *Dataset, t: []const lex.Token, start: usize, s: *Spec) diag.Error!void {
    const gap = proc.failGap;
    var i = start + 1;
    if (!(at(t, i, .name) and at(t, i + 1, .eq) and at(t, i + 2, .lparen))) return invalid(cx, t, i);
    s.process = t[i].text;
    i += 3;
    s.xcol = try column(cx, ds, t, i);
    if (!at(t, i + 1, .comma)) return invalid(cx, t, i + 1);
    s.ycol = try column(cx, ds, t, i + 2);
    i += 3;
    var area = false;
    if (at(t, i, .slash)) {
        i += 1;
        while (i < t.len and !at(t, i, .rparen)) {
            if (word(t, i, "area") and at(t, i + 1, .eq) and at(t, i + 2, .lparen)) {
                i += 3;
                for (0..4) |k| {
                    if (k > 0) {
                        if (!at(t, i, .comma)) return cx.diags.fail(error.ParseError, line(t, i), "Expecting a ','.", .{}); // SAS 9.4 wording
                        i += 1;
                    }
                    s.area[k] = number(t, &i) orelse return invalid(cx, t, i);
                }
                if (!at(t, i, .rparen)) return invalid(cx, t, i);
                i += 1;
                area = true;
            } else if (word(t, i, "event") and at(t, i + 1, .eq)) {
                s.event = try column(cx, ds, t, i + 2);
                i += 3;
            } else if (word(t, i, "mark") and at(t, i + 1, .eq)) {
                return gap(cx.diags, t[i].line, "PROC SPP: the MARK= pattern option is not implemented (STAT-SPP-005)", .{});
            } else return invalid(cx, t, i);
        }
    }
    if (!at(t, i, .rparen)) return invalid(cx, t, i);
    i += 1;
    if (at(t, i, .slash)) {
        i += 1;
        while (i < t.len) {
            if (word(t, i, "quadrat")) {
                i += 1;
                if (at(t, i, .lparen)) {
                    i += 1;
                    if (at(t, i, .number) or at(t, i, .minus)) {
                        var dims: [2]usize = undefined;
                        for (0..2) |k| {
                            if (k == 1) {
                                if (!at(t, i, .comma)) return invalid(cx, t, i);
                                i += 1;
                            }
                            const l = line(t, i);
                            const v = number(t, &i) orelse return invalid(cx, t, i);
                            if (v != @floor(v)) return invalid(cx, t, i - 1);
                            if (!(v >= 1 and v <= 32767)) return cx.diags.fail(error.ParseError, l, "The parameter value {d} is not within the required range of 1 and 32767.", .{v}); // SAS 9.4 wording
                            dims[k] = @intFromFloat(v);
                        }
                        s.qx = dims[0];
                        s.qy = dims[1];
                    }
                    if (at(t, i, .slash)) return gap(cx.diags, t[i].line, "PROC SPP: QUADRAT(/DETAILS) is not implemented (STAT-SPP-009)", .{});
                    if (!at(t, i, .rparen)) return invalid(cx, t, i);
                    i += 1;
                }
            } else if (at(t, i, .name)) {
                const w = t[i].text;
                for ([_][2][]const u8{ .{ "f", "STAT-SPP-004" }, .{ "g", "STAT-SPP-004" }, .{ "j", "STAT-SPP-004" }, .{ "k", "STAT-SPP-005" }, .{ "l", "STAT-SPP-005" }, .{ "pcf", "STAT-SPP-005" }, .{ "kernel", "STAT-SPP-006" }, .{ "outsim", "STAT-SPP-012" } }) |o|
                    if (eq(w, o[0])) return gap(cx.diags, t[i].line, "PROC SPP: the PROCESS option {s} is not implemented ({s})", .{ w, o[1] });
                return invalid(cx, t, i);
            } else return invalid(cx, t, i);
        }
    } else if (i < t.len) return invalid(cx, t, i);
    if (!area) return gap(cx.diags, t[start].line, "PROC SPP: the Ripley-Rasson window (PROCESS without AREA=) is not implemented (STAT-SPP-006)", .{});
}

/// SAS 9.4 printed these values as plain integers in every verified run;
/// other values have an unverified display.
fn integral(cx: proc.ProcCtx, l: usize, v: f64) diag.Error![]const u8 {
    if (v != @round(v) or @abs(v) >= 1e15) return proc.failGap(cx.diags, l, "PROC SPP: a non-integer window bound or size is displayed with an unverified format", .{});
    return std.fmt.allocPrint(cx.arena, "{d}", .{@as(i64, @intFromFloat(v))});
}

/// Dispersion Index display (SAS 9.4: 33.222, 2.3333, 0.9192, 1.8000):
/// six characters with at most four decimals.
fn dispersion(cx: proc.ProcCtx, l: usize, v: f64) diag.Error![]const u8 {
    const a = cx.arena;
    if (!(v >= 0 and v < 9999.95)) return proc.failGap(cx.diags, l, "PROC SPP: a dispersion index of {d} has an unverified display", .{v});
    var dec: usize = 4;
    while (dec > 0) : (dec -= 1) {
        const txt = try std.fmt.allocPrint(a, "{d:.[1]}", .{ v, dec });
        if (txt.len <= 6) return txt;
    }
    return std.fmt.allocPrint(a, "{d:.0}", .{v});
}

fn pvalue(a: A, p: f64) ![]const u8 {
    if (p < 0.0001) return "<.0001";
    return std.fmt.allocPrint(a, "{d:.4}", .{p});
}

fn padTo(a: A, out: *Out, n: usize) !void {
    for (0..n) |_| try out.append(a, ' ');
}

const Key = struct { x: u64, y: u64 };
fn key(x: f64, y: f64) Key {
    return .{ .x = @bitCast(x + 0.0), .y = @bitCast(y + 0.0) };
}
fn inside(s: Spec, x: f64, y: f64) bool {
    return x >= s.area[0] and x <= s.area[2] and y >= s.area[1] and y <= s.area[3];
}

pub fn run(cx: proc.ProcCtx, out: *Out, t: []const lex.Token) diag.Error!void {
    const a = cx.arena;
    const s = try parse(cx, t);
    const ds = s.input.ds;
    const l0 = line(t, 0);
    const gap = proc.failGap;
    if (!(s.area[2] > s.area[0] and s.area[3] > s.area[1])) return cx.diags.fail(error.ParseError, l0, "The study area coordinate parameters are incorrectly specified. The window upper boundary in every direction must be larger than the corresponding lower boundary.", .{}); // SAS 9.4 wording
    if (cx.capture) |c| for ([_][]const u8{ "Summary", "QuadratTest", "NObs" }) |tbl| {
        if (c.wants(tbl)) return gap(cx.diags, l0, "PROC SPP: ODS OUTPUT {s}= is not implemented (STAT-SPP-013)", .{tbl});
    };
    const graphics_on = cx.graphsOn();
    // p.9392: plots are ODS Graphics output (STAT-SPP-014); NOPRINT disables ODS.
    if (!s.noprint and graphics_on and !s.plots_none) {
        if (s.plots) return gap(cx.diags, l0, "PROC SPP: PLOTS= graphs are not implemented (STAT-SPP-014); specify PLOTS=NONE", .{});
        try proc.missingDefaultGraph(cx.diags, l0, "PROC SPP: plots under ODS GRAPHICS ON are not implemented (STAT-SPP-014); specify PLOTS=NONE", .{});
    }
    // SAS 9.4 warns "You must enable ODS graphics before requesting plots."
    // but its listing for that case was not captured, so it is not verified.
    if (!graphics_on and s.plots) return gap(cx.diags, l0, "PROC SPP: PLOTS= requests under ODS GRAPHICS OFF are not verified (STAT-SPP-014)", .{});
    if (ds.rows.items.len == 0) return gap(cx.diags, l0, "PROC SPP: an empty input data set is not verified", .{});
    const groups = try by.checkedSlices(a, ds, s.by_cols, s.by_desc, s.notsorted, cx.diags);
    const W = s.area[2] - s.area[0];
    const H = s.area[3] - s.area[1];
    const area = W * H;
    for (groups) |group| {
        var missing = false;
        var used: usize = 0;
        var events: std.AutoArrayHashMapUnmanaged(Key, usize) = .empty;
        var event_rows: usize = 0;
        var cov_read = try a.alloc(usize, s.trends.len);
        @memset(cov_read, 0);
        var cov_keys = try a.alloc(std.AutoArrayHashMapUnmanaged(Key, usize), s.trends.len);
        for (cov_keys) |*m| m.* = .empty;
        var pts: std.ArrayList([2]f64) = .empty;
        for (group.rows) |row| {
            const xv = row[s.xcol];
            const yv = row[s.ycol];
            if (xv.isMissing() or yv.isMissing()) {
                missing = true;
                continue;
            }
            const x = xv.num;
            const y = yv.num;
            const is_event = if (s.event) |e| !row[e].isMissing() and row[e].num != 0 else true;
            var any_cov = false;
            for (s.trends, 0..) |tr, k| if (!row[tr.col].isMissing()) {
                any_cov = true;
                cov_read[k] += 1;
                const g = try cov_keys[k].getOrPut(a, key(x, y));
                if (!g.found_existing) g.value_ptr.* = 0;
                g.value_ptr.* += 1;
            };
            if (is_event or any_cov) used += 1;
            if (!is_event) continue;
            event_rows += 1;
            const g = try events.getOrPut(a, key(x, y));
            if (!g.found_existing) g.value_ptr.* = 0;
            g.value_ptr.* += 1;
            if (!s.nodup or !g.found_existing) try pts.append(a, .{ x, y });
        }
        const dups = event_rows - events.count();
        // A duplicate set outside the window: whether SAS counts it before
        // or after the window filter is not established.
        for (events.keys(), events.values()) |k, c| if (c > 1 and !inside(s, @bitCast(k.x), @bitCast(k.y)))
            return gap(cx.diags, l0, "PROC SPP: duplicate event coordinates outside the window are not verified", .{});
        var cov_used = try a.alloc(usize, s.trends.len);
        var cov_dups = try a.alloc(usize, s.trends.len);
        for (cov_keys, 0..) |m, k| {
            cov_used[k] = 0;
            cov_dups[k] = cov_read[k] - m.count();
            for (m.keys(), m.values()) |kk, c| {
                const inw = inside(s, @bitCast(kk.x), @bitCast(kk.y));
                if (c > 1 and !inw) return gap(cx.diags, l0, "PROC SPP: duplicate covariate coordinates outside the window are not verified", .{});
                if (inw) cov_used[k] += 1;
            }
        }
        var n: usize = 0;
        var outside: usize = 0;
        for (pts.items) |p| {
            if (inside(s, p[0], p[1])) n += 1 else outside += 1;
        }
        // SAS 9.4 log notes, in SAS order.
        if (missing) try cx.diags.warn(l0, "An observation with one or more missing coordinate values was found in the DATA= data set. Skipping such observations.", .{});
        if (dups > 0) {
            if (!s.nodup)
                try cx.diags.note(l0, "The data set contains {d} event observation(s) with duplicate coordinates.", .{dups})
            else if (s.event != null)
                try cx.diags.note(l0, "{d} event observation(s) with duplicate coordinates excluded from analysis.", .{dups})
            else
                try cx.diags.note(l0, "{d} observation(s) with duplicate coordinates excluded from analysis.", .{dups});
        }
        for (s.trends, cov_dups) |tr, d| if (d > 0) try cx.diags.note(l0, "For the covariate {s}, {d} observation(s) with duplicate coordinates excluded from analysis.", .{ ds.columns.items[tr.col].name, d });
        if (event_rows == 0) {
            // SAS 9.4: the group is skipped with an ERROR; later groups run.
            try cx.diags.recoverableErr(l0, "No event records specified in the DATA= data set.", .{});
            if (s.by_cols.len > 0) try by.reportNote(a, cx.diags, ds, group.rows[0], s.by_cols);
            continue;
        }
        if (n < 2) return gap(cx.diags, l0, "PROC SPP: a pattern with fewer than two events in the window is not verified", .{});
        if (outside > 0) try cx.diags.note(l0, "{d} event observation in the data is outside the specified study area and is excluded from analysis.", .{outside});
        // p.9410: quadrat counts, expected n/m, Pearson chi-square on m-1 DF.
        const m = s.qx * s.qy;
        if (m < 2) return gap(cx.diags, l0, "PROC SPP: a single quadrat (0 DF) is not verified", .{});
        const counts = try a.alloc(f64, m);
        @memset(counts, 0);
        const qw = W / @as(f64, @floatFromInt(s.qx));
        const qh = H / @as(f64, @floatFromInt(s.qy));
        for (pts.items) |p| if (inside(s, p[0], p[1])) {
            const cxi = cell(p[0] - s.area[0], qw, s.qx);
            const cyi = cell(p[1] - s.area[1], qh, s.qy);
            counts[cyi * s.qx + cxi] += 1;
        };
        const nf: f64 = @floatFromInt(n);
        const e = nf / @as(f64, @floatFromInt(m));
        var chi: f64 = 0;
        for (counts) |c| chi += (c - e) * (c - e) / e;
        const df = m - 1;
        const disp = chi / @as(f64, @floatFromInt(df));
        const p = chiTail(chi, df);
        if (e < 5) try cx.diags.note(l0, "Quadrat expected count smaller than 5. If possible, reduce number of quadrats to increase the expected count.", .{});
        if (m <= 6) try cx.diags.note(l0, "To make the Pearson criterion a good approximation of the chi square distribution you need more than 6 quadrats (currently: {d}) and the product of average intensity and study area to be larger than 1 (currently: {d}).", .{ m, n });
        if (s.by_cols.len > 0) try by.reportNote(a, cx.diags, ds, group.rows[0], s.by_cols);
        if (s.noprint) continue;

        const e8 = try format.bestNumW(a, e, 8);
        if (!std.mem.eql(u8, e8, try format.bestNumW(a, e, 12))) return gap(cx.diags, l0, "PROC SPP: an expected quadrat frequency of {d} has an unverified display", .{e});
        const intensity = try format.bestNumW(a, nf / area, 8);
        const disp_txt = try dispersion(cx, l0, disp);

        if (s.by_cols.len > 0) {
            var tmp: Out = .empty;
            try by.appendLine(a, &tmp, ds, group.rows[0], s.by_cols);
            const trimmed = std.mem.trim(u8, tmp.items, " \n");
            // SAS 9.4 listing: a later group's BY line follows the previous
            // table's trailing blank line directly.
            if (trimmed.len > 0) try out.print(a, "{s}{s}\n", .{ if (out.items.len == 0) "\n" else "", trimmed });
        }
        try out.appendSlice(a, "\nThe SPP Procedure\n\n");
        // Observation counts: labels padded to the longest, values right
        // aligned in a 12-column field (SAS 9.4 listing).
        var labels: std.ArrayList([]const u8) = .empty;
        var values: std.ArrayList(usize) = .empty;
        try labels.append(a, "Observations Read");
        try values.append(a, group.rows.len);
        try labels.append(a, "Observations Used");
        try values.append(a, used);
        if (dups > 0) {
            try labels.append(a, "Duplicate Event Observations");
            try values.append(a, dups);
        }
        if (s.trends.len > 0) {
            try labels.append(a, "Event Observations Read");
            try values.append(a, n);
            try labels.append(a, "Event Observations Used");
            try values.append(a, n);
            for (s.trends, cov_read, cov_used) |tr, r, u| {
                const vn = ds.columns.items[tr.col].name;
                try labels.append(a, try std.fmt.allocPrint(a, "{s} Observations Read", .{vn}));
                try values.append(a, r);
                try labels.append(a, try std.fmt.allocPrint(a, "{s} Observations Used", .{vn}));
                try values.append(a, u);
            }
        }
        var lw: usize = 0;
        for (labels.items) |l| lw = @max(lw, l.len);
        for (labels.items, values.items) |l, v| {
            const vt = try std.fmt.allocPrint(a, "{d}", .{v});
            try out.appendSlice(a, l);
            try padTo(a, out, lw - l.len + 12 -| vt.len);
            try out.print(a, "{s}\n", .{vt});
        }
        // Summary of Point Pattern.
        const rows = [_][2][]const u8{
            .{ "Data Type", "Point Pattern" },
            .{ "Pattern Name", s.process },
            .{ "Region Type", "User Defined Window" },
            .{ "Region X Range", try std.fmt.allocPrint(a, "[{s},{s}] Units", .{ try integral(cx, l0, s.area[0]), try integral(cx, l0, s.area[2]) }) },
            .{ "Region Y Range", try std.fmt.allocPrint(a, "[{s},{s}] Units", .{ try integral(cx, l0, s.area[1]), try integral(cx, l0, s.area[3]) }) },
            .{ "Region X Size", try std.fmt.allocPrint(a, "{s} Units", .{try integral(cx, l0, W)}) },
            .{ "Region Y Size", try std.fmt.allocPrint(a, "{s} Units", .{try integral(cx, l0, H)}) },
            .{ "Region Area", try std.fmt.allocPrint(a, "{s} Square Units", .{try integral(cx, l0, area)}) },
            .{ "Observations in Window", try std.fmt.allocPrint(a, "{d}", .{n}) },
            .{ "Average Intensity", intensity },
            // p.9405-9406: the default 50 x 50 reference grid (no MODEL GRID).
            .{ "Grid Nodes in X", "50" },
            .{ "Grid Nodes in Y", "50" },
            .{ "Grid Nodes in Window", "2500" },
            .{ "Quadrat Dimension in X", try std.fmt.allocPrint(a, "{d}", .{s.qx}) },
            .{ "Quadrat Dimension in Y", try std.fmt.allocPrint(a, "{d}", .{s.qy}) },
        };
        var vw: usize = 0;
        for (rows) |r| vw = @max(vw, r[1].len);
        const title = "Summary of Point Pattern";
        try out.appendSlice(a, "\n\n");
        try padTo(a, out, (26 + vw -| title.len) / 2);
        try out.print(a, "{s}\n\n", .{title});
        for (rows) |r| {
            try out.appendSlice(a, r[0]);
            try padTo(a, out, 26 - r[0].len);
            try out.appendSlice(a, r[1]);
            try padTo(a, out, vw - r[1].len);
            try out.append(a, '\n');
        }
        // SAS 9.4 listing: the line under the title holds one space, and a
        // blank line follows the table.
        try out.appendSlice(a, "\n\n             Pearson Chi-Square Test for CSR\n \nExpected              Dispersion                    Pr >\nFrequency       DF         Index    Chi-Square     ChiSq\n\n");
        try out.print(a, "{s:>9}{d:>9}{s:>14}{d:>14.2}{s:>10}\n\n", .{ e8, df, disp_txt, chi, try pvalue(a, p) });
    }
}

/// Quadrat index of offset d in cells of width w: ceil(d/w)-1, clamped.
fn cell(d: f64, w: f64, nc: usize) usize {
    const c = @ceil(d / w) - 1;
    if (!(c > 0)) return 0;
    const i: usize = @intFromFloat(c);
    return @min(i, nc - 1);
}

test "STAT-SPP-001 quadrat cell: inner boundary belongs to the lower quadrat" {
    // SAS 9.4 (QUADRAT(2,2) on [0,10]^2): x=5 is in the first column, x=0 and
    // x=10 are in the first and last columns.
    try std.testing.expectEqual(@as(usize, 0), cell(5, 5, 2));
    try std.testing.expectEqual(@as(usize, 0), cell(0, 5, 2));
    try std.testing.expectEqual(@as(usize, 1), cell(10, 5, 2));
    try std.testing.expectEqual(@as(usize, 1), cell(5.5, 5, 2));
}
