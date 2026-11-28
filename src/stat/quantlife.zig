//! PROC QUANTLIFE declarations, variable roles, observation selection and the
//! preliminary listing tables (STAT-QUANTLIFE-001), SAS/STAT 15.4 physical
//! pp.8332-8336 and 8339. This ticket owns the parameter objects (`Spec`),
//! the per-BY-group selection result (`Selected`) and the renderers of the
//! tables that precede the fit: Model Information, the observation counts,
//! Class Level Information and the event/censoring summary. Their layout was
//! verified against SAS 9.4 / STAT 15.4 listings (default, BY + WEIGHT +
//! missing values, LOG without censoring, a censoring value list).
//!
//! The censored quantile regression fit (Portnoy's Kaplan-Meier-type
//! estimator, STAT-QUANTLIFE-002) and the resampling standard errors (SAS
//! random stream) are not implemented: a valid step ends in a D-009 gap
//! (rc 2) and the procedure body is discarded, so the preliminary tables are
//! never shown without the Parameter Estimates they belong to.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const parser = @import("../parser.zig");
const lex = @import("../lexer.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Value = @import("../value.zig").Value;
const by = @import("by_groups.zig");
const class_levels = @import("class_levels.zig");
const selection = @import("data_selection.zig");
const A = std.mem.Allocator;
const eq = std.ascii.eqlIgnoreCase;
const Out = std.ArrayList(u8);

pub const Method = enum { km, na };
pub const Ci = enum { ew, pw, none };

pub const Spec = struct {
    input: proc.ProcInput,
    /// Data set name as given (`DATA=` or the last created data set).
    data_name: []const u8 = "",
    time: usize = 0,
    censor: ?usize = null,
    censor_values: []const f64 = &.{},
    /// Main-effect explanatory variables, in MODEL order.
    effects: []const usize = &.{},
    classes: []const usize = &.{},
    weight: ?usize = null,
    by_cols: []const usize = &.{},
    by_desc: []const bool = &.{},
    notsorted: bool = false,
    // Documented defaults, Table 102.1 and pp.8332-8335.
    alpha: f64 = 0.05,
    ci: Ci = .ew,
    log: bool = false,
    method: Method = .km,
    namelen: usize = 20,
    nrep: usize = 200,
    seed: ?u64 = null,
    gridsize: ?f64 = null,
    inittau: ?f64 = null,
    kappa: f64 = 0.99995,
    maxit: usize = 1000,
    nthreads: usize = 0,
    tolerance: f64 = 1e-8,
    noint: bool = false,
    /// Valid QUANTILE= levels; empty means the default median regression.
    quantiles: []const f64 = &.{},
    process: bool = false,
};

fn at(t: []const lex.Token, i: usize, tag: lex.Tag) bool {
    return i < t.len and t[i].tag == tag;
}
fn kw(t: []const lex.Token, i: usize, text: []const u8) bool {
    return at(t, i, .name) and eq(t[i].text, text);
}
fn lineOf(t: []const lex.Token, i: usize) usize {
    return if (i < t.len) t[i].line else 0;
}
fn invalid(cx: proc.ProcCtx, t: []const lex.Token, i: usize) diag.Error {
    return cx.diags.fail(error.ParseError, lineOf(t, i), "PROC QUANTLIFE: invalid statement or token {s}", .{if (i < t.len) t[i].text else "<end>"});
}
fn gap(cx: proc.ProcCtx, line: usize, comptime text: []const u8, args: anytype) diag.Error {
    return proc.failGap(cx.diags, line, "PROC QUANTLIFE: " ++ text, args);
}
fn oneOf(name: []const u8, list: []const []const u8) bool {
    for (list) |v| if (eq(name, v)) return true;
    return false;
}

/// Documented statements owned by later QUANTLIFE tickets.
const later_statements = [_][]const u8{ "baseline", "effect", "output", "test" };

fn column(cx: proc.ProcCtx, ds: *const Dataset, t: []const lex.Token, i: usize) diag.Error!usize {
    if (!at(t, i, .name)) return invalid(cx, t, i);
    return ds.indexOf(t[i].text) orelse cx.diags.fail(error.ParseError, t[i].line, "Variable {s} not found.", .{t[i].text});
}
fn numericColumn(cx: proc.ProcCtx, ds: *const Dataset, t: []const lex.Token, i: usize, role: []const u8) diag.Error!usize {
    const c = try column(cx, ds, t, i);
    if (ds.columns.items[c].type != .num) return cx.diags.fail(error.ParseError, t[i].line, "PROC QUANTLIFE: {s} variable {s} must be numeric", .{ role, t[i].text });
    return c;
}

/// `name = number` at `t[i]`; returns the number and advances past it.
fn number(cx: proc.ProcCtx, t: []const lex.Token, i: *usize) diag.Error!f64 {
    if (!at(t, i.* + 1, .eq)) return invalid(cx, t, i.* + 1);
    var j = i.* + 2;
    var sign: f64 = 1;
    if (at(t, j, .minus)) {
        sign = -1;
        j += 1;
    }
    if (!at(t, j, .number)) return invalid(cx, t, j);
    const v = std.fmt.parseFloat(f64, t[j].text) catch return invalid(cx, t, j);
    i.* = j + 1;
    return sign * v;
}
/// The SAS message for a PROC option value outside its documented range.
fn range(cx: proc.ProcCtx, line: usize, v: f64, lo: f64, hi: f64, open: bool) diag.Error!void {
    const ok = if (open) v > lo and v < hi else v >= lo and v <= hi;
    if (!ok) return cx.diags.fail(error.ParseError, line, "The parameter value {d} is not within the required range of {d} and {d}.", .{ v, lo, hi });
}
fn whole(cx: proc.ProcCtx, t: []const lex.Token, i: usize, v: f64) diag.Error!usize {
    if (!(v >= 0) or v != @trunc(v) or v > 1e15) return invalid(cx, t, i);
    return @intFromFloat(v);
}

fn parseModel(cx: proc.ProcCtx, ds: *const Dataset, t: []const lex.Token, start: usize, end: usize, s: *Spec) diag.Error!void {
    var i = start + 1;
    if (at(t, i, .lparen)) return gap(cx, t[i].line, "a parenthesized MODEL response is not documented for QUANTLIFE", .{});
    s.time = try numericColumn(cx, ds, t, i, "response");
    i += 1;
    if (at(t, i, .star)) {
        s.censor = try numericColumn(cx, ds, t, i + 1, "censoring");
        if (!at(t, i + 2, .lparen)) return invalid(cx, t, i + 2);
        var values: std.ArrayList(f64) = .empty;
        var j = i + 3;
        while (j < end and !at(t, j, .rparen)) {
            if (at(t, j, .comma)) {
                j += 1;
                continue;
            }
            if (kw(t, j, "to") or kw(t, j, "by")) return gap(cx, t[j].line, "censoring value ranges are not implemented", .{});
            var sign: f64 = 1;
            if (at(t, j, .minus)) {
                sign = -1;
                j += 1;
            }
            if (!at(t, j, .number)) return invalid(cx, t, j);
            try values.append(cx.arena, sign * (std.fmt.parseFloat(f64, t[j].text) catch return invalid(cx, t, j)));
            j += 1;
        }
        if (!at(t, j, .rparen) or values.items.len == 0) return invalid(cx, t, j);
        s.censor_values = values.items;
        i = j + 1;
    }
    if (!at(t, i, .eq)) return invalid(cx, t, i);
    i += 1;
    var effects: std.ArrayList(usize) = .empty;
    while (i < end and !at(t, i, .slash)) : (i += 1) {
        if (at(t, i, .star) or at(t, i, .lparen) or at(t, i, .pipe) or at(t, i, .at)) return gap(cx, t[i].line, "interaction, nested and bar effects are not implemented (STAT-QUANTLIFE-003)", .{});
        const c = try column(cx, ds, t, i);
        if (std.mem.indexOfScalar(usize, effects.items, c) != null) return gap(cx, t[i].line, "repeated MODEL effect policy is not verified", .{});
        try effects.append(cx.arena, c);
    }
    s.effects = effects.items;
    if (at(t, i, .slash)) i += 1;
    while (i < end) {
        if (!at(t, i, .name)) return invalid(cx, t, i);
        const word = t[i].text;
        if (eq(word, "noint")) {
            s.noint = true;
            i += 1;
        } else if (eq(word, "quantile") or eq(word, "quantiles")) {
            if (!at(t, i + 1, .eq)) return invalid(cx, t, i + 1);
            i += 2;
            if (kw(t, i, "process")) {
                s.process = true;
                i += 1;
                continue;
            }
            var qs: std.ArrayList(f64) = .empty;
            var any = false;
            while (i < end and (at(t, i, .number) or at(t, i, .comma) or at(t, i, .minus))) {
                if (at(t, i, .comma)) {
                    i += 1;
                    continue;
                }
                var sign: f64 = 1;
                if (at(t, i, .minus)) {
                    sign = -1;
                    i += 1;
                    if (!at(t, i, .number)) return invalid(cx, t, i);
                }
                const q = sign * (std.fmt.parseFloat(f64, t[i].text) catch return invalid(cx, t, i));
                any = true;
                // SAS: "WARNING: Specified 1-th quantile is not valid. It is
                // ignored." for a level outside (0,1).
                if (q > 0 and q < 1) try qs.append(cx.arena, q) else try cx.diags.warn(t[i].line, "Specified {d}-th quantile is not valid. It is ignored.", .{qs.items.len + 1});
                i += 1;
            }
            if (!any) return invalid(cx, t, i);
            s.quantiles = qs.items;
        } else return invalid(cx, t, i);
    }
}

pub fn parse(cx: proc.ProcCtx, t: []const lex.Token) diag.Error!Spec {
    var s: Spec = .{ .input = undefined };
    var name: ?[]const u8 = null;
    var qualified: ?usize = null;
    var i: usize = 2;
    while (i < t.len and !at(t, i, .semicolon) and !at(t, i, .eof)) {
        if (!at(t, i, .name)) return invalid(cx, t, i);
        const word = t[i].text;
        const line = t[i].line;
        if (eq(word, "data") and at(t, i + 1, .eq)) {
            if (name != null) return invalid(cx, t, i);
            i += 2;
            const first = i;
            if (!at(t, i, .name)) return invalid(cx, t, i);
            name = t[i].text;
            i += 1;
            if (at(t, i, .dot)) {
                if (!at(t, i + 1, .name)) return invalid(cx, t, i + 1);
                name = try std.fmt.allocPrint(cx.arena, "{s}.{s}", .{ name.?, t[i + 1].text });
                i += 2;
                qualified = first;
            }
            if (at(t, i, .lparen)) i = proc.skipParen(t, i);
        } else if (eq(word, "log")) {
            s.log = true;
            i += 1;
        } else if (eq(word, "ci") and at(t, i + 1, .eq)) {
            const v = if (at(t, i + 2, .name)) t[i + 2].text else return invalid(cx, t, i + 2);
            s.ci = if (eq(v, "ew")) .ew else if (eq(v, "pw")) .pw else if (eq(v, "none")) .none else return invalid(cx, t, i + 2);
            i += 3;
        } else if (eq(word, "method") and at(t, i + 1, .eq)) {
            const v = if (at(t, i + 2, .name)) t[i + 2].text else return invalid(cx, t, i + 2);
            s.method = if (eq(v, "km")) .km else if (eq(v, "na")) .na else return invalid(cx, t, i + 2);
            i += 3;
        } else if (eq(word, "alpha")) {
            s.alpha = try number(cx, t, &i);
            try range(cx, line, s.alpha, 0, 1, true);
        } else if (eq(word, "namelen")) {
            const v = try number(cx, t, &i);
            try range(cx, line, v, 20, 200, false);
            s.namelen = try whole(cx, t, i - 1, v);
        } else if (eq(word, "nrep")) {
            const v = try number(cx, t, &i);
            s.nrep = try whole(cx, t, i - 1, v);
            if (s.nrep == 0) return invalid(cx, t, i - 1);
        } else if (eq(word, "seed")) {
            const v = try number(cx, t, &i);
            // "a positive integer" (p.8335).
            s.seed = try whole(cx, t, i - 1, v);
            if (s.seed.? == 0) return gap(cx, line, "SEED=0 (time-of-day seed) is not implemented", .{});
        } else if (eq(word, "gridsize") or eq(word, "inittau") or eq(word, "kappa")) {
            const v = try number(cx, t, &i);
            try range(cx, line, v, 0, 1, true);
            if (eq(word, "gridsize")) s.gridsize = v else if (eq(word, "inittau")) s.inittau = v else s.kappa = v;
        } else if (eq(word, "maxit")) {
            const v = try number(cx, t, &i);
            s.maxit = try whole(cx, t, i - 1, v);
        } else if (eq(word, "nthreads")) {
            const v = try number(cx, t, &i);
            s.nthreads = try whole(cx, t, i - 1, v);
        } else if (eq(word, "tolerance")) {
            s.tolerance = try number(cx, t, &i);
            if (!(s.tolerance > 0)) return invalid(cx, t, i - 1);
        } else if (eq(word, "outbootest")) {
            return gap(cx, line, "OUTBOOTEST= is not implemented (STAT-QUANTLIFE-007)", .{});
        } else if (eq(word, "plots") or eq(word, "plot")) {
            return gap(cx, line, "PLOTS= graphs are not implemented (STAT-QUANTLIFE-009)", .{});
        } else return invalid(cx, t, i);
    }
    if (!at(t, i, .semicolon)) return invalid(cx, t, i);
    const raw = (if (name) |n| cx.lib.find(n) else proc.lastDataset(cx.lib)) orelse return cx.diags.fail(error.ParseError, 0, "PROC QUANTLIFE: input dataset not found", .{});
    s.data_name = name orelse raw.name;
    var folded: std.ArrayList(lex.Token) = .empty;
    if (qualified) |q| {
        try folded.appendSlice(cx.arena, t[0..q]);
        try folded.append(cx.arena, .{ .tag = .name, .text = name.?, .line = t[q].line });
        try folded.appendSlice(cx.arena, t[q + 3 ..]);
    }
    s.input = try proc.procInputObs(cx.arena, raw, if (qualified != null) folded.items else t, cx.diags);
    const ds = s.input.ds;
    var bys: by.Statements = .{};
    var model_seen = false;
    var classes: std.ArrayList(usize) = .empty;
    i += 1;
    while (i < t.len and !at(t, i, .eof)) {
        if (at(t, i, .semicolon)) {
            i += 1;
            continue;
        }
        var end = i;
        while (end < t.len and !at(t, end, .semicolon) and !at(t, end, .eof)) end += 1;
        if (!at(t, end, .semicolon)) return invalid(cx, t, i);
        if (at(t, i, .name) and at(t, i + 1, .colon) and kw(t, i + 2, "test")) {
            return gap(cx, t[i].line, "TEST statement is not implemented (STAT-QUANTLIFE-006)", .{});
        } else if (kw(t, i, "model")) {
            // SAS: "WARNING: There is more than one MODEL statement. The last
            // one is used." Each MODEL replaces every MODEL-owned setting.
            if (model_seen) try cx.diags.warn(t[i].line, "There is more than one MODEL statement. The last one is used.", .{});
            model_seen = true;
            s.censor = null;
            s.censor_values = &.{};
            s.effects = &.{};
            s.noint = false;
            s.quantiles = &.{};
            s.process = false;
            try parseModel(cx, ds, t, i, end, &s);
        } else if (kw(t, i, "class")) {
            // "If you use the CLASS statement, it must appear before the
            // MODEL statement" (p.8336).
            if (model_seen) return gap(cx, t[i].line, "a CLASS statement after the MODEL statement is not verified", .{});
            if (end == i + 1) return invalid(cx, t, end);
            for (i + 1..end) |j| {
                if (at(t, j, .slash)) return gap(cx, t[j].line, "CLASS statement options (TRUNCATE) are not implemented (STAT-QUANTLIFE-003)", .{});
                const c = try column(cx, ds, t, j);
                if (std.mem.indexOfScalar(usize, classes.items, c) == null) try classes.append(cx.arena, c);
            }
        } else if (kw(t, i, "weight")) {
            if (end != i + 2) return invalid(cx, t, i + 2);
            const c = try numericColumn(cx, ds, t, i + 1, "WEIGHT");
            // SAS 9.4 keeps the first WEIGHT statement of the step (reference
            // run: `weight w; weight x;` lists Weight Variable w).
            if (s.weight == null) s.weight = c;
        } else if (kw(t, i, "by")) {
            var j = i;
            try bys.read(cx.arena, t, &j);
        } else if (kw(t, i, "format")) {
            return gap(cx, t[i].line, "FORMAT statement (formatted CLASS levels) is not implemented", .{});
        } else if (at(t, i, .name) and oneOf(t[i].text, &later_statements)) {
            return gap(cx, t[i].line, "{s} statement is not implemented (STAT-QUANTLIFE-003..008)", .{t[i].text});
        } else if (at(t, i, .name) and !kw(t, i, "x") and parser.isMidStepSkippable(t[i].text)) {
            try parser.noteUnexecuted(cx.diags, t[i..end]);
        } else if (!kw(t, i, "where")) return invalid(cx, t, i);
        i = end + 1;
    }
    if (!model_seen) return cx.diags.fail(error.ParseError, 0, "A MODEL statement is required.", .{});
    s.classes = classes.items;
    for (s.effects) |c| if (ds.columns.items[c].type != .num and std.mem.indexOfScalar(usize, s.classes, c) == null)
        return cx.diags.fail(error.ParseError, 0, "PROC QUANTLIFE: character variable {s} in the MODEL statement must be a CLASS variable", .{ds.columns.items[c].name});
    const pb = try bys.resolve(cx.arena, ds, cx.diags);
    const cols = try cx.arena.alloc(usize, pb.names.len);
    for (pb.names, 0..) |n, k| cols[k] = ds.indexOf(n).?;
    s.by_cols = cols;
    s.by_desc = pb.desc;
    s.notsorted = pb.notsorted;
    return s;
}

pub const Exclusion = enum { missing_response, missing_censor, missing_explanatory, nonpositive_weight };
pub const Status = union(enum) {
    event,
    right_censored,
    excluded: Exclusion,
};
pub const ClassVariable = struct {
    column: usize,
    labels: []const []const u8,
};
pub const Selected = struct {
    status: []const Status,
    read: usize,
    used: usize = 0,
    events: usize = 0,
    censored: usize = 0,
    classes: []const ClassVariable = &.{},
    /// First row of the group, for the BY line.
    first: ?[]const Value = null,
};

/// Observation selection, p.8339 and the reference runs: a missing response,
/// censoring value or MODEL explanatory value drops the observation, and so
/// does a missing or nonpositive WEIGHT ("do not contribute to the fit").
/// SAS counts every dropped observation, zero weights included, as
/// "Missing Values" (reference: 12 read, 7 used, 5 missing with one zero and
/// one missing weight). Counts are observation counts, never weight totals.
pub fn select(a: A, ds: *const Dataset, s: Spec, rows: []const []const Value) diag.Error!Selected {
    const status = try a.alloc(Status, rows.len);
    const mask = try a.alloc(bool, rows.len);
    var sel: Selected = .{ .status = status, .read = rows.len, .first = if (rows.len > 0) rows[0] else null };
    for (rows, status, mask) |row, *st, *keep| {
        st.* = blk: {
            if (selection.missing(row[s.time])) break :blk .{ .excluded = .missing_response };
            var censored = false;
            if (s.censor) |c| {
                if (selection.missing(row[c])) break :blk .{ .excluded = .missing_censor };
                for (s.censor_values) |v| if (row[c].num == v) {
                    censored = true;
                };
            }
            for (s.effects) |e| if (selection.missing(row[e])) break :blk .{ .excluded = .missing_explanatory };
            if (s.weight) |w| if (selection.missing(row[w]) or !(row[w].num > 0)) break :blk .{ .excluded = .nonpositive_weight };
            break :blk if (censored) .right_censored else .event;
        };
        keep.* = st.* != .excluded;
        switch (st.*) {
            .event => sel.events += 1,
            .right_censored => sel.censored += 1,
            .excluded => {},
        }
    }
    sel.used = sel.events + sel.censored;
    var classes: std.ArrayList(ClassVariable) = .empty;
    for (s.effects) |col| {
        if (std.mem.indexOfScalar(usize, s.classes, col) == null) continue;
        const levels = try class_levels.build(a, ds, rows, col, .{ .order = .formatted, .include_rows = mask });
        const labels = try a.alloc([]const u8, levels.levels.len);
        for (levels.levels, labels) |level, *label| label.* = std.mem.trim(u8, level.label, " ");
        try classes.append(a, .{ .column = col, .labels = labels });
    }
    sel.classes = classes.items;
    return sel;
}

pub fn plan(cx: proc.ProcCtx, s: Spec) diag.Error![]Selected {
    const slices = try by.checkedSlices(cx.arena, s.input.ds, s.by_cols, s.by_desc, s.notsorted, cx.diags);
    const groups = try cx.arena.alloc(Selected, slices.len);
    for (slices, groups) |slice, *group| group.* = try select(cx.arena, s.input.ds, s, slice.rows);
    return groups;
}

fn padRight(a: A, out: *Out, text: []const u8, width: usize) !void {
    try out.appendSlice(a, text);
    if (text.len < width) try out.appendNTimes(a, ' ', width - text.len);
}
fn padLeft(a: A, out: *Out, text: []const u8, width: usize) !void {
    if (text.len < width) try out.appendNTimes(a, ' ', width - text.len);
    try out.appendSlice(a, text);
}
fn centered(a: A, out: *Out, title: []const u8, width: usize) !void {
    if (title.len < width) try out.appendNTimes(a, ' ', (width - title.len) / 2);
    try out.appendSlice(a, title);
    try out.append(a, '\n');
}

/// Why a verified preliminary listing cannot be rendered for this step, or
/// null when it can. Each entry is a layout no reference run has settled.
pub fn unverifiedListing(s: Spec, sel: Selected) ?[]const u8 {
    if (s.seed == null) return "the time-of-day SEED= default";
    // With censoring present METHOD=NA is fitted as such; its Model
    // Information row was not observed (SAS reverts to Kaplan-Meier, with a
    // NOTE, only when nothing is censored).
    if (s.method == .na and sel.censored > 0) return "METHOD=NA";
    if (s.by_cols.len > 0 and sel.classes.len == 0) return "BY groups without CLASS effects";
    for (s.classes) |c| if (std.mem.indexOfScalar(usize, s.effects, c) == null) return "CLASS variables that the MODEL statement does not use";
    for (sel.classes) |cv| {
        var w: usize = 0;
        for (cv.labels) |l| w += l.len + 1;
        if (w > 50) return "wrapped Class Level Information values";
        if (cv.labels.len == 0) return "a CLASS variable without levels";
    }
    if (sel.used == 0) return "a group without used observations";
    return null;
}

/// The tables PROC QUANTLIFE prints before Parameter Estimates, for one BY
/// group (`by_line` is that group's BY line, empty without BY).
pub fn renderPreliminary(a: A, out: *Out, s: Spec, sel: Selected, by_line: []const u8) !void {
    const ds = s.input.ds;
    try out.appendSlice(a, by_line);
    try out.appendSlice(a, "\nThe QUANTLIFE Procedure\n\n");
    const data_name = blk: {
        const upper = try std.ascii.allocUpperString(a, s.data_name);
        break :blk if (std.mem.indexOfScalar(u8, upper, '.') == null) try std.fmt.allocPrint(a, "WORK.{s}", .{upper}) else upper;
    };
    var info: std.ArrayList([2][]const u8) = .empty;
    try info.append(a, .{ "Data Set", data_name });
    const y = ds.columns.items[s.time].name;
    try info.append(a, .{ "Dependent Variable", if (s.log) try std.fmt.allocPrint(a, "Log({s})", .{y}) else y });
    if (s.censor) |c| {
        try info.append(a, .{ "Censoring Variable", ds.columns.items[c].name });
        var vals: Out = .empty;
        for (s.censor_values, 0..) |v, k| {
            if (k > 0) try vals.append(a, ' ');
            try vals.print(a, "{d}", .{v});
        }
        try info.append(a, .{ "Censoring Value(s)", vals.items });
    }
    if (s.weight) |w| try info.append(a, .{ "Weight Variable", ds.columns.items[w].name });
    try info.append(a, .{ "Number of Observations", try std.fmt.allocPrint(a, "{d}", .{sel.used}) });
    // METHOD=NA without censored observations is fitted by Kaplan-Meier.
    try info.append(a, .{ "Method", "Kaplan-Meier" });
    try info.append(a, .{ "Replications", try std.fmt.allocPrint(a, "{d}", .{s.nrep}) });
    try info.append(a, .{ "Seed for Random Number Generator", try std.fmt.allocPrint(a, "{d}", .{s.seed.?}) });
    var label_width: usize = 0;
    var value_width: usize = 0;
    for (info.items) |row| {
        label_width = @max(label_width, row[0].len);
        value_width = @max(value_width, row[1].len);
    }
    try centered(a, out, "Model Information", label_width + 4 + value_width);
    try out.append(a, '\n');
    for (info.items) |row| {
        try padRight(a, out, row[0], label_width);
        try padLeft(a, out, row[1], value_width + 4);
        try out.append(a, '\n');
    }
    try out.print(a, "\n\nNumber of Observations Read{d:>12}\nNumber of Observations Used{d:>12}\n", .{ sel.read, sel.used });
    if (sel.read > sel.used) try out.print(a, "Missing Values             {d:>12}\n", .{sel.read - sel.used});
    try out.appendSlice(a, "\n\n");

    if (sel.classes.len > 0) {
        // SAS repeats the BY line above Class Level Information.
        if (by_line.len > 0) {
            try out.appendSlice(a, std.mem.trimStart(u8, by_line, "\n"));
            try out.append(a, '\n');
        }
        var name_width: usize = 4;
        var values_width: usize = 6;
        const texts = try a.alloc([]const u8, sel.classes.len);
        for (sel.classes, texts) |cv, *text| {
            name_width = @max(name_width, ds.columns.items[cv.column].name.len);
            text.* = try std.mem.join(a, " ", cv.labels);
            values_width = @max(values_width, text.len);
        }
        try centered(a, out, "Class Level Information", name_width + 16 + values_width);
        try out.appendSlice(a, " \n");
        try padRight(a, out, "Name", name_width);
        try out.appendSlice(a, "      Levels    ");
        try padRight(a, out, "Values", values_width);
        try out.append(a, '\n');
        try out.append(a, '\n');
        for (sel.classes, texts) |cv, text| {
            try padRight(a, out, ds.columns.items[cv.column].name, name_width);
            try out.print(a, "{d:>12}    ", .{cv.labels.len});
            try padRight(a, out, text, values_width);
            try out.append(a, '\n');
        }
        try out.appendSlice(a, "\n\n");
    }

    try out.appendSlice(a, "Summary of the Number of Event and Censored Values\n \n");
    try out.appendSlice(a, "                                     Percent\n   Total       Event    Censored    Censored\n\n");
    const pct = 100 * @as(f64, @floatFromInt(sel.censored)) / @as(f64, @floatFromInt(sel.used));
    try out.print(a, "{d:>8}{d:>12}{d:>12}{d:>12.2}\n", .{ sel.used, sel.events, sel.censored, pct });
}

pub fn run(cx: proc.ProcCtx, out: *Out, t: []const lex.Token) diag.Error!void {
    const s = try parse(cx, t);
    const groups = try plan(cx, s);
    if (s.quantiles.len == 0 and !s.process) try cx.diags.note(0, "No valid quantiles are specified. PROC QUANTLIFE computes median regression.", .{});
    if (s.process) return gap(cx, 0, "QUANTILE=PROCESS is not implemented (STAT-QUANTLIFE-004)", .{});
    for (groups) |g| {
        if (unverifiedListing(s, g)) |why| return gap(cx, 0, "{s} is not verified against SAS output", .{why});
        var by_line: Out = .empty;
        if (s.by_cols.len > 0) if (g.first) |row| try by.appendLine(cx.arena, &by_line, s.input.ds, row, s.by_cols);
        try renderPreliminary(cx.arena, out, s, g, by_line.items);
        // ponytail: the fit is the next ticket. The dispatcher discards the
        // body on error, so no preliminary table reaches the listing alone.
        return gap(cx, 0, "censored quantile regression (Parameter Estimates) is not implemented (STAT-QUANTLIFE-002); resampling standard errors need the SAS random stream", .{});
    }
    return gap(cx, 0, "censored quantile regression (Parameter Estimates) is not implemented (STAT-QUANTLIFE-002)", .{});
}

test {
    _ = @import("quantlife_tests.zig");
}
