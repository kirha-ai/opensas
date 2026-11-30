//! PROC HPQUANTSELECT declarations, basic options, variable roles,
//! observation selection and the pre-fit listing (STAT-HPQUANTSELECT-001),
//! SAS/STAT 15.4 Chapter 66, physical pp.4985-4987 (PROC statement), 4987
//! (BY), 4988-4989 (ID), 4995 (WEIGHT). Table layouts (Performance
//! Information, Data Access Information, Model Information, Number of
//! Observations, Class Level Information, Dimensions) were verified against
//! the SAS 9.4 reference listing and a batched SAS 9.4 probe (2026-11-28).
//!
//! The quantile-regression fit itself (Fit Statistics, Parameter Estimates,
//! selected-effect macro variables) is owned by STAT-HPQUANTSELECT-002:
//! after the verified pre-fit tables of the first analysis the step fails as
//! a D-009 gap (rc 2). Valid forms whose pre-fit tables are not verified, and
//! statements owned by later tickets, gap before any listing text.
//!
//! Observation selection (p.4995 and the probe) reuses the QUANTSELECT rule:
//! a missing response, MODEL variable or CLASS level, or a missing, zero or
//! negative weight excludes the observation.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const parser = @import("../parser.zig");
const lex = @import("../lexer.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Value = @import("../value.zig").Value;
const by = @import("by_groups.zig");
const hp = @import("hp_shared.zig");
const qs = @import("quantselect.zig");
const A = std.mem.Allocator;
const eq = std.ascii.eqlIgnoreCase;
const Out = std.ArrayList(u8);

pub const Spec = struct {
    input: proc.ProcInput,
    data_name: []const u8 = "",
    noprint: bool = false,
    /// NOCLPRINT (true, no value) or NOCLPRINT=n.
    noclprint: bool = false,
    noclprint_n: ?usize = null,
    namelen: usize = 20,
    maxmacro: usize = 100,
    alpha: f64 = 0.05,
    seed: ?f64 = null,
    response: usize = 0,
    effects: []const usize = &.{},
    classes: []const usize = &.{},
    weight: ?usize = null,
    ids: []const usize = &.{},
    clb: bool = false,
    /// QUANTILE= levels in MODEL order; empty means the default 0.5.
    quantiles: []const f64 = &.{},
    by_cols: []const usize = &.{},
    by_desc: []const bool = &.{},
    notsorted: bool = false,
    performance: hp.Performance = .{},
};

fn at(t: []const lex.Token, i: usize, tag: lex.Tag) bool {
    return i < t.len and t[i].tag == tag;
}
fn kw(t: []const lex.Token, i: usize, text: []const u8) bool {
    return at(t, i, .name) and eq(t[i].text, text);
}
fn line(t: []const lex.Token, i: usize) usize {
    return if (i < t.len) t[i].line else if (t.len > 0) t[t.len - 1].line else 0;
}
fn oneOf(name: []const u8, list: []const []const u8) bool {
    for (list) |v| if (eq(name, v)) return true;
    return false;
}
fn has(list: []const usize, v: usize) bool {
    return std.mem.indexOfScalar(usize, list, v) != null;
}
fn invalid(cx: proc.ProcCtx, t: []const lex.Token, i: usize) diag.Error {
    return cx.diags.fail(error.ParseError, line(t, i), "PROC HPQUANTSELECT: invalid statement or token {s}", .{if (i < t.len) t[i].text else "<end>"});
}
fn gap(cx: proc.ProcCtx, l: usize, comptime text: []const u8, args: anytype) diag.Error {
    return proc.failGap(cx.diags, l, "PROC HPQUANTSELECT: " ++ text, args);
}
fn column(cx: proc.ProcCtx, ds: *const Dataset, t: []const lex.Token, i: usize) diag.Error!usize {
    if (!at(t, i, .name)) return invalid(cx, t, i);
    return ds.indexOf(t[i].text) orelse cx.diags.fail(error.ParseError, t[i].line, "Variable {s} not found.", .{t[i].text});
}
fn numericColumn(cx: proc.ProcCtx, ds: *const Dataset, t: []const lex.Token, i: usize) diag.Error!usize {
    const c = try column(cx, ds, t, i);
    if (ds.columns.items[c].type != .num) return cx.diags.fail(error.ParseError, t[i].line, "Variable {s} in list does not match type prescribed for this list.", .{t[i].text});
    return c;
}
fn number(cx: proc.ProcCtx, t: []const lex.Token, i: usize) diag.Error!f64 {
    if (!at(t, i, .number)) return invalid(cx, t, i);
    return std.fmt.parseFloat(f64, t[i].text) catch invalid(cx, t, i);
}

/// Statements owned by later HPQUANTSELECT tickets (CODE, OUTPUT, PARTITION:
/// -011..-013; SELECTION: -002/-004; EFFECT is not part of the chapter).
const later_statements = [_][]const u8{ "code", "output", "partition", "selection" };
/// MODEL options owned by STAT-HPQUANTSELECT-003 and later tickets.
const later_model_options = [_][]const u8{ "include", "noint", "orderselect", "sparsity", "start", "stb", "tol", "vif" };

pub fn parse(cx: proc.ProcCtx, t: []const lex.Token) diag.Error!Spec {
    const a = cx.arena;
    var s: Spec = .{ .input = undefined };
    var name: ?[]const u8 = null;
    var qualified: ?usize = null;
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    var i: usize = 2;
    while (i < t.len and !at(t, i, .semicolon) and !at(t, i, .eof)) {
        if (!at(t, i, .name)) return invalid(cx, t, i);
        const lower = try std.ascii.allocLowerString(a, t[i].text);
        // A repeated ALPHA= takes the last value (probe); other repeats are unverified.
        if ((try seen.getOrPut(a, lower)).found_existing and !eq(lower, "alpha")) return gap(cx, t[i].line, "repeated PROC statement option {s} is not verified", .{t[i].text});
        const valued = at(t, i + 1, .eq);
        if (eq(lower, "data") and valued) {
            const first = i + 2;
            if (!at(t, first, .name)) return invalid(cx, t, first);
            if (at(t, first + 1, .dot) and at(t, first + 2, .name)) {
                name = try std.fmt.allocPrint(a, "{s}.{s}", .{ t[first].text, t[first + 2].text });
                qualified = first;
                i = first + 3;
            } else {
                name = t[first].text;
                i = first + 1;
            }
            if (at(t, i, .lparen)) i = proc.skipParen(t, i);
        } else if (eq(lower, "noprint")) {
            s.noprint = true;
            i += 1;
        } else if (eq(lower, "noclprint")) {
            s.noclprint = true;
            i += 1;
            if (at(t, i, .eq)) {
                const v = try number(cx, t, i + 1);
                if (!(v >= 0 and v == @floor(v))) return invalid(cx, t, i + 1);
                s.noclprint_n = @intFromFloat(v);
                i += 2;
            }
        } else if (eq(lower, "namelen") and valued) {
            const v = try number(cx, t, i + 2);
            if (v != @floor(v) or v < 0) return invalid(cx, t, i + 2);
            // p.4986: the default and minimum value is 20; SAS 9.4 rejects
            // values outside 20..128 (probe).
            if (v < 20 or v > 128) return cx.diags.fail(error.ParseError, t[i + 2].line, "The parameter value {s} is not within the required range of 20 and 128.", .{t[i + 2].text});
            s.namelen = @intFromFloat(v);
            i += 3;
        } else if (eq(lower, "maxmacro") and valued) {
            const v = try number(cx, t, i + 2);
            if (v != @floor(v) or v < 0) return invalid(cx, t, i + 2);
            s.maxmacro = @intFromFloat(v);
            i += 3;
        } else if (eq(lower, "alpha") and valued) {
            const v = try number(cx, t, i + 2);
            // p.4986: the value must be between 0 and 1 (SAS 9.4 wording, probe).
            if (!(v > 0 and v < 1)) return cx.diags.fail(error.ParseError, t[i + 2].line, "The parameter value {s} is not within the required range of 0 and 1.", .{t[i + 2].text});
            s.alpha = v;
            i += 3;
        } else if (eq(lower, "seed") and valued) {
            // SEED= drives only random partitioning (PARTITION is a gap).
            s.seed = try number(cx, t, i + 2);
            i += 3;
        } else if (eq(lower, "fmtlibxml")) {
            return gap(cx, t[i].line, "FMTLIBXML= (user-defined format streams) is not implemented", .{});
        } else return invalid(cx, t, i);
    }
    if (!at(t, i, .semicolon)) return invalid(cx, t, i);
    const raw = (if (name) |n| cx.lib.find(n) else proc.lastDataset(cx.lib)) orelse return cx.diags.fail(error.ParseError, line(t, 0), "PROC HPQUANTSELECT: input data set not found", .{});
    const upper = try std.ascii.allocUpperString(a, raw.name);
    s.data_name = if (std.mem.indexOfScalar(u8, upper, '.') != null) upper else try std.fmt.allocPrint(a, "WORK.{s}", .{upper});
    var folded: std.ArrayList(lex.Token) = .empty;
    if (qualified) |q| {
        try folded.appendSlice(a, t[0..q]);
        try folded.append(a, .{ .tag = .name, .text = name.?, .line = t[q].line });
        try folded.appendSlice(a, t[q + 3 ..]);
    }
    s.input = try proc.procInputObs(a, raw, if (qualified != null) folded.items else t, cx.diags);
    const ds = s.input.ds;

    var bys: by.Statements = .{};
    var classes: std.ArrayList(usize) = .empty;
    var effects: std.ArrayList(usize) = .empty;
    var ids: std.ArrayList(usize) = .empty;
    var quantiles: std.ArrayList(f64) = .empty;
    var model_seen = false;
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
        if (eq(word, "run") or eq(word, "quit")) {
            if (end != i + 1) return invalid(cx, t, i + 1);
        } else if (eq(word, "by")) {
            // p.4987: only the last BY statement is used.
            bys = .{};
            var j = i;
            try bys.read(a, t, &j);
        } else if (eq(word, "class")) {
            // p.4985: CLASS must precede MODEL.
            if (model_seen) return cx.diags.fail(error.ParseError, t[i].line, "PROC HPQUANTSELECT: the CLASS statement must precede the MODEL statement", .{});
            if (end == i + 1) return invalid(cx, t, end);
            var j = i + 1;
            while (j < end) : (j += 1) {
                if (at(t, j, .lparen) or at(t, j, .slash)) return gap(cx, t[j].line, "CLASS options are not implemented (STAT-HPQUANTSELECT-003)", .{});
                const ci = try column(cx, ds, t, j);
                if (!has(classes.items, ci)) try classes.append(a, ci);
            }
        } else if (eq(word, "model")) {
            // p.4985: a single MODEL statement.
            if (model_seen) return gap(cx, t[i].line, "more than one MODEL statement is not verified", .{});
            model_seen = true;
            var j = i + 1;
            s.response = try numericColumn(cx, ds, t, j);
            j += 1;
            if (!at(t, j, .eq)) return invalid(cx, t, j);
            j += 1;
            while (j < end and !at(t, j, .slash)) : (j += 1) {
                if (!at(t, j, .name)) {
                    if (at(t, j, .star) or at(t, j, .pipe) or at(t, j, .lparen) or at(t, j, .rparen) or at(t, j, .at) or at(t, j, .minus))
                        return gap(cx, t[j].line, "crossed, nested, bar effects and variable lists are not implemented (STAT-HPQUANTSELECT-003)", .{});
                    return invalid(cx, t, j);
                }
                const ci = try column(cx, ds, t, j);
                if (ds.columns.items[ci].type != .num and !has(classes.items, ci))
                    return cx.diags.fail(error.ParseError, t[j].line, "Variable {s} in list does not match type prescribed for this list.", .{t[j].text});
                if (has(effects.items, ci)) return gap(cx, t[j].line, "a repeated MODEL effect is not verified", .{});
                try effects.append(a, ci);
            }
            if (at(t, j, .slash)) {
                j += 1;
                while (j < end) {
                    if (!at(t, j, .name)) return invalid(cx, t, j);
                    const opt = t[j].text;
                    j += 1;
                    if (eq(opt, "clb")) {
                        s.clb = true;
                    } else if (eq(opt, "quantile") or eq(opt, "quantiles")) {
                        if (!at(t, j, .eq)) return invalid(cx, t, j);
                        j += 1;
                        const first = quantiles.items.len;
                        while (j < end and (at(t, j, .number) or at(t, j, .comma))) : (j += 1) {
                            if (at(t, j, .comma)) continue;
                            const q = std.fmt.parseFloat(f64, t[j].text) catch return invalid(cx, t, j);
                            // p.4989: levels in (0,1); the response outside is not verified.
                            if (!(q > 0 and q < 1)) return gap(cx, t[j].line, "QUANTILE= values outside (0,1) are not verified", .{});
                            try quantiles.append(a, q);
                        }
                        if (quantiles.items.len == first) return invalid(cx, t, j);
                    } else if (oneOf(opt, &later_model_options)) {
                        return gap(cx, t[j - 1].line, "MODEL option {s} is not implemented (STAT-HPQUANTSELECT-003..010)", .{opt});
                    } else return invalid(cx, t, j - 1);
                }
            }
        } else if (eq(word, "weight")) {
            // SAS 9.4 wordings (probe).
            if (s.weight != null) return cx.diags.fail(error.ParseError, t[i].line, "Only one WEIGHT statement can be specified.", .{});
            if (end != i + 2) return invalid(cx, t, @min(i + 2, end));
            const c = try column(cx, ds, t, i + 1);
            if (ds.columns.items[c].type != .num) return cx.diags.fail(error.ParseError, t[i + 1].line, "The variable '{s}' from data source {s}.DATA has been specified in the WEIGHT statement but is not a numeric variable.", .{ t[i + 1].text, s.data_name });
            s.weight = c;
        } else if (eq(word, "id")) {
            // p.4988: ID variables are copied to output data sets only
            // (OUTPUT is a gap), so they are validated and recorded.
            if (end == i + 1) return invalid(cx, t, end);
            for (i + 1..end) |j| {
                if (!at(t, j, .name)) return invalid(cx, t, j);
                // SAS 9.4 names the missing ID variable in upper case (probe).
                const c = ds.indexOf(t[j].text) orelse return cx.diags.fail(error.ParseError, t[j].line, "Variable {s} not found.", .{try std.ascii.allocUpperString(a, t[j].text)});
                if (!has(ids.items, c)) try ids.append(a, c);
            }
        } else if (eq(word, "performance")) {
            // Shared single-machine PERFORMANCE contract (STAT-HP-001).
            try hp.parsePerformance(cx.diags, "HPQUANTSELECT", t, i, end, &s.performance);
        } else if (oneOf(word, &later_statements)) {
            return gap(cx, t[i].line, "the {s} statement is not implemented (STAT-HPQUANTSELECT-002..013)", .{word});
        } else if (eq(word, "format")) {
            return gap(cx, t[i].line, "a FORMAT statement inside the step is not implemented", .{});
        } else if (eq(word, "where")) {
            // Applied by procInputObs above.
        } else if (parser.isMidStepSkippable(word)) {
            try parser.noteUnexecuted(cx.diags, t[i..end]);
        } else return invalid(cx, t, i);
        i = end + 1;
    }
    if (!model_seen) return cx.diags.fail(error.ParseError, line(t, 0), "PROC HPQUANTSELECT: a MODEL statement is required", .{});
    if (has(classes.items, s.response)) return cx.diags.fail(error.ParseError, line(t, 0), "PROC HPQUANTSELECT: the response variable cannot be a CLASS variable", .{});
    if (has(effects.items, s.response)) return gap(cx, line(t, 0), "the response variable as a MODEL effect is not verified", .{});
    s.classes = classes.items;
    s.effects = effects.items;
    s.ids = ids.items;
    s.quantiles = quantiles.items;
    const pb = try bys.resolve(a, ds, cx.diags);
    const cols = try a.alloc(usize, pb.names.len);
    for (pb.names, 0..) |n, k| cols[k] = ds.indexOf(n).?;
    s.by_cols = cols;
    s.by_desc = pb.desc;
    s.notsorted = pb.notsorted;
    return s;
}

/// Observation counts and CLASS levels through the shared QUANTSELECT rule.
pub fn prepare(cx: proc.ProcCtx, s: Spec, rows: []const []const Value) diag.Error!qs.Group {
    const q: qs.Spec = .{ .input = s.input, .response = s.response, .effects = s.effects, .classes = s.classes, .weight = s.weight };
    return qs.prepare(cx, q, rows);
}

fn right(a: A, out: *Out, text: []const u8, width: usize) !void {
    if (text.len < width) try out.appendNTimes(a, ' ', width - text.len);
    try out.appendSlice(a, text);
}
fn left(a: A, out: *Out, text: []const u8, width: usize) !void {
    try out.appendSlice(a, text);
    if (text.len < width) try out.appendNTimes(a, ' ', width - text.len);
}
fn title(a: A, out: *Out, text: []const u8, width: usize, spaced: bool) !void {
    if (width > text.len) try out.appendNTimes(a, ' ', (width - text.len) / 2);
    try out.appendSlice(a, text);
    try out.appendSlice(a, if (spaced) "\n \n" else "\n\n");
}

pub const Row = struct { []const u8, []const u8 };

/// Model Information rows (reference listing and probe).
pub fn modelInfo(a: A, s: Spec) ![]const Row {
    const ds = s.input.ds;
    var rows: std.ArrayList(Row) = .empty;
    try rows.append(a, .{ "Data Source", s.data_name });
    try rows.append(a, .{ "Dependent Variable", ds.columns.items[s.response].name });
    if (s.weight) |w| try rows.append(a, .{ "Weight Variable", ds.columns.items[w].name });
    if (s.classes.len > 0) try rows.append(a, .{ "Class Parameterization", "GLM" });
    try rows.append(a, .{ "Optimization Algorithm", "Interior" });
    return rows.items;
}

fn header(a: A, out: *Out, s: Spec) !void {
    try out.appendSlice(a, "\nThe HPQUANTSELECT Procedure\n\n");
    // Shared single-machine tables (STAT-HP-001): one truthful thread.
    try hp.performanceInfo(a, out);
    try hp.dataAccessInfo(a, out, s.data_name);
    try out.appendSlice(a, "\n\n");
    const rows = try modelInfo(a, s);
    var lw: usize = 0;
    var vw: usize = 0;
    for (rows) |r| {
        lw = @max(lw, r[0].len);
        vw = @max(vw, r[1].len);
    }
    try title(a, out, "Model Information", lw + 4 + vw, false);
    for (rows) |r| {
        try left(a, out, r[0], lw + 4);
        try left(a, out, r[1], vw);
        try out.append(a, '\n');
    }
}

fn renderGroup(a: A, out: *Out, s: Spec, g: qs.Group) !void {
    const ds = s.input.ds;
    try out.print(a, "Number of Observations Read{d:>16}\nNumber of Observations Used{d:>16}\n", .{ g.read, g.used });
    if (s.classes.len > 0 and (!s.noclprint or s.noclprint_n != null)) {
        var name_width: usize = 5;
        var value_width: usize = 6;
        const values = try a.alloc([]const u8, s.classes.len);
        for (s.classes, g.levels, values) |c, levels, *text| {
            name_width = @max(name_width, ds.columns.items[c].name.len);
            var joined: Out = .empty;
            // NOCLPRINT=n (p.4986, probe): levels are listed only for a
            // variable with fewer than n levels.
            if (s.noclprint_n) |n| if (levels.len >= n) {
                try joined.appendSlice(a, "not printed");
            };
            if (joined.items.len == 0) for (levels) |label| try joined.print(a, "{s} ", .{label});
            text.* = joined.items;
            value_width = @max(value_width, text.len);
        }
        try out.appendSlice(a, "\n\n");
        try title(a, out, "Class Level Information", name_width + 14 + value_width, true);
        try left(a, out, "Class", name_width);
        try out.appendSlice(a, "    Levels    Values\n\n");
        for (s.classes, g.levels, values) |c, levels, text| {
            try left(a, out, ds.columns.items[c].name, name_width);
            try out.print(a, "{d:>10}    ", .{levels.len});
            try left(a, out, text, value_width);
            try out.append(a, '\n');
        }
    }
    try out.print(a, "\n\n           Dimensions\n\nNumber of Effects   {d:>12}\nNumber of Parameters{d:>12}\n", .{ s.effects.len + 1, g.parameters });
}

pub fn run(cx: proc.ProcCtx, out: *Out, t: []const lex.Token) diag.Error!void {
    const a = cx.arena;
    const s = try parse(cx, t);
    const ds = s.input.ds;
    const l0 = line(t, 0);
    if (cx.graphics) |graphics| if (graphics.enabled == true) return gap(cx, l0, "graphs under ODS GRAPHICS are not implemented", .{});
    // Bare NOCLPRINT with CLASS variables: the surrounding layout is not verified.
    if (s.noclprint and s.noclprint_n == null and s.classes.len > 0) return gap(cx, l0, "NOCLPRINT without a number together with CLASS variables is not verified", .{});
    for (s.classes) |c| {
        if (ds.columns.items[c].format != null) return gap(cx, l0, "formatted CLASS variables are not verified", .{});
        if (!has(s.effects, c)) return gap(cx, l0, "a CLASS variable that is not a MODEL effect is not verified", .{});
    }
    if (s.quantiles.len > 1) return gap(cx, l0, "several QUANTILE= levels are not verified (STAT-HPQUANTSELECT-002)", .{});
    const slices = try by.checkedSlices(a, ds, s.by_cols, s.by_desc, s.notsorted, cx.diags);
    try hp.noteSingleMachine(cx.diags, "HPQUANTSELECT");
    const first = if (slices.len == 0) qs.Group{ .read = 0, .used = 0, .levels = &.{}, .parameters = 1 + s.effects.len } else try prepare(cx, s, slices[0].rows);
    if (first.used == 0 and (s.classes.len > 0 or s.by_cols.len > 0)) return gap(cx, l0, "an analysis with no usable observation and CLASS or BY variables is not verified", .{});
    if (s.noclprint_n) |n| for (s.classes, first.levels) |c, levels| if (levels.len >= n)
        try cx.diags.warn(l0, "Class levels for {s} are not printed because of excessive size.", .{ds.columns.items[c].name});
    if (!s.noprint) {
        var body: Out = .empty;
        try header(a, &body, s);
        if (s.by_cols.len > 0) {
            // The first BY group starts a new page: titles repeat (probe).
            try body.append(a, '\n');
            if (cx.listing_titles) |titles| try titles.emitTitles(a, &body);
            try body.append(a, '\n');
            for (s.by_cols, 0..) |c, k| try body.print(a, "{s}{s}={s}", .{ if (k > 0) " " else "", ds.columns.items[c].name, try proc.cellText(a, slices[0].rows[0][c]) });
            try body.appendSlice(a, "\n\nThe HPQUANTSELECT Procedure\n\n");
        } else try body.appendSlice(a, "\n\n");
        try renderGroup(a, &body, s, first);
        try out.appendSlice(a, body.items);
    }
    // SAS 9.4 wording after the tables (probe: all weights zero, empty input).
    if (first.used == 0) return cx.diags.fail(error.ParseError, l0, "No valid observations due either to missing values in the response, explanatory, frequency, or weight variable, or to invalid frequency or weight values.", .{});
    return gap(cx, l0, "the quantile regression fit (Fit Statistics, Parameter Estimates) is not implemented (STAT-HPQUANTSELECT-002)", .{});
}

test {
    _ = @import("hpquantselect_tests.zig");
}
