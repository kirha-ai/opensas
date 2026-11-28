//! PROC QUANTSELECT declarations, variable roles, observation selection and
//! the pre-selection listing (STAT-QUANTSELECT-001), SAS/STAT 15.4 physical
//! pp.8467-8476 (PROC statement), 8476 (BY), 8491 (WEIGHT) and the Displayed
//! Output section (Model Information, Number of Observations, Class Level
//! Information, Dimensions). Table layouts and the Model Information rows
//! were verified against the reference listing and a batched SAS 9.4 probe
//! (2026-11-28): Weight row, Selection Method names, default SBC criteria,
//! LASSO without a Select row, NONE without criteria, NOINT dimensions,
//! missing-BY group, weight exclusion counts, NAMELEN= range.
//!
//! The effect selection itself (Selection Summary, Fit Statistics, Parameter
//! Estimates) is owned by STAT-QUANTSELECT-002 and later tickets: after the
//! verified pre-selection tables of the first analysis, the step fails as a
//! D-009 gap (rc 2). Every other valid form whose pre-selection tables are not
//! verified is a gap raised before any listing text.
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

pub const Method = enum { forward, backward, stepwise, lasso, none };
pub const Criterion = enum { aic, aicc, sbc };

pub const Spec = struct {
    input: proc.ProcInput,
    data_name: []const u8 = "",
    noprint: bool = false,
    namelen: usize = 20,
    maxmacro: usize = 100,
    seed: ?f64 = null,
    /// PLOTS= other than NONE (graphs are not part of the text listing).
    plots: bool = false,
    response: usize = 0,
    effects: []const usize = &.{},
    classes: []const usize = &.{},
    weight: ?usize = null,
    noint: bool = false,
    /// QUANTILE= levels in MODEL order; empty means the default 0.5.
    quantiles: []const f64 = &.{},
    method: Method = .stepwise,
    adaptive: bool = false,
    select: ?Criterion = null,
    stop: ?Criterion = null,
    choose: ?Criterion = null,
    sh: ?f64 = null,
    by_cols: []const usize = &.{},
    by_desc: []const bool = &.{},
    notsorted: bool = false,
    /// First valid feature owned by a later ticket (raised before output).
    later: ?[]const u8 = null,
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
    return cx.diags.fail(error.ParseError, line(t, i), "PROC QUANTSELECT: invalid statement or token {s}", .{if (i < t.len) t[i].text else "<end>"});
}
fn gap(cx: proc.ProcCtx, l: usize, comptime text: []const u8, args: anytype) diag.Error {
    return proc.failGap(cx.diags, l, "PROC QUANTSELECT: " ++ text, args);
}
fn column(cx: proc.ProcCtx, ds: *const Dataset, t: []const lex.Token, i: usize) diag.Error!usize {
    if (!at(t, i, .name)) return invalid(cx, t, i);
    return ds.indexOf(t[i].text) orelse cx.diags.fail(error.ParseError, t[i].line, "Variable {s} not found.", .{t[i].text});
}
/// SAS 9.4 wording for a character variable in a numeric role (probe).
fn numericColumn(cx: proc.ProcCtx, ds: *const Dataset, t: []const lex.Token, i: usize) diag.Error!usize {
    const c = try column(cx, ds, t, i);
    if (ds.columns.items[c].type != .num) return cx.diags.fail(error.ParseError, t[i].line, "Variable {s} in list does not match type prescribed for this list.", .{t[i].text});
    return c;
}
fn memberName(cx: proc.ProcCtx, t: []const lex.Token, i: usize, into: *?[]const u8) diag.Error!usize {
    if (!at(t, i, .name)) return invalid(cx, t, i);
    if (at(t, i + 1, .dot) and at(t, i + 2, .name)) {
        into.* = try std.fmt.allocPrint(cx.arena, "{s}.{s}", .{ t[i].text, t[i + 2].text });
        return i + 3;
    }
    into.* = t[i].text;
    return i + 1;
}
fn criterion(cx: proc.ProcCtx, t: []const lex.Token, i: usize) diag.Error!Criterion {
    if (kw(t, i, "aic")) return .aic;
    if (kw(t, i, "aicc")) return .aicc;
    if (kw(t, i, "sbc")) return .sbc;
    // ADJR1, SL, VALIDATE, NONE and STOP=n: STAT-QUANTSELECT-004/005.
    if (at(t, i, .name) or at(t, i, .number)) return gap(cx, line(t, i), "criterion {s} is not implemented (STAT-QUANTSELECT-004)", .{t[i].text});
    return invalid(cx, t, i);
}

/// PROC statement options owned by later QUANTSELECT tickets.
const later_proc_options = [_][]const u8{ "outdesign", "parmlabelstyle", "testdata", "valdata" };
/// Statements owned by later QUANTSELECT tickets.
const later_statements = [_][]const u8{ "code", "effect", "output", "partition" };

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
        const option: []const u8 = if (eq(lower, "plot")) "plots" else lower;
        // The chapter states no rule for a repeated PROC option; do not guess one.
        if ((try seen.getOrPut(a, option)).found_existing) return gap(cx, t[i].line, "repeated PROC statement option {s} is not verified", .{t[i].text});
        const valued = at(t, i + 1, .eq);
        if (eq(option, "data") and valued) {
            const first = i + 2;
            i = try memberName(cx, t, first, &name);
            if (at(t, first + 1, .dot)) qualified = first;
            if (at(t, i, .lparen)) i = proc.skipParen(t, i);
        } else if (eq(option, "noprint")) {
            s.noprint = true;
            i += 1;
        } else if (eq(option, "namelen") and valued) {
            // SAS 9.4 rejects values outside 20..200 (probe), although the
            // chapter says a smaller value falls back to the default.
            const n = if (at(t, i + 2, .number)) std.fmt.parseInt(usize, t[i + 2].text, 10) catch null else null;
            if (n == null) return invalid(cx, t, i + 2);
            if (n.? < 20 or n.? > 200) return cx.diags.fail(error.ParseError, t[i].line, "The parameter value {d} is not within the required range of 20 and 200.", .{n.?});
            s.namelen = n.?;
            i += 3;
        } else if (eq(option, "maxmacro") and valued) {
            const n = if (at(t, i + 2, .number)) std.fmt.parseInt(usize, t[i + 2].text, 10) catch null else null;
            s.maxmacro = n orelse return invalid(cx, t, i + 2);
            i += 3;
        } else if (eq(option, "seed") and valued) {
            // SEED= drives only random partitioning (PARTITION, a gap).
            if (!at(t, i + 2, .number)) return invalid(cx, t, i + 2);
            s.seed = std.fmt.parseFloat(f64, t[i + 2].text) catch return invalid(cx, t, i + 2);
            i += 3;
        } else if (eq(option, "algorithm") and valued) {
            if (kw(t, i + 2, "smooth")) {
                s.later = s.later orelse "ALGORITHM=SMOOTH";
            } else if (!kw(t, i + 2, "simplex")) return cx.diags.fail(error.ParseError, line(t, i + 2), "PROC QUANTSELECT: ALGORITHM= must be SIMPLEX or SMOOTH", .{});
            i += 3;
        } else if (eq(option, "plots")) {
            // Graphs are not part of the listing; PLOTS=NONE draws nothing.
            i += 1;
            var none = false;
            if (at(t, i, .lparen)) i = proc.skipParen(t, i);
            if (at(t, i, .eq)) {
                i += 1;
                if (at(t, i, .lparen)) {
                    none = kw(t, i + 1, "none") and at(t, i + 2, .rparen);
                    i = proc.skipParen(t, i);
                } else if (at(t, i, .name)) {
                    none = eq(t[i].text, "none");
                    i += 1;
                    if (at(t, i, .lparen)) i = proc.skipParen(t, i);
                } else return invalid(cx, t, i);
            }
            s.plots = !none;
        } else if (oneOf(option, &later_proc_options)) {
            s.later = s.later orelse t[i].text;
            i += 1;
            if (at(t, i, .lparen)) i = proc.skipParen(t, i);
            if (at(t, i, .eq)) {
                i += 1;
                var dummy: ?[]const u8 = null;
                if (at(t, i, .name)) i = try memberName(cx, t, i, &dummy) else if (at(t, i, .string)) i += 1;
                if (at(t, i, .lparen)) i = proc.skipParen(t, i);
            }
        } else return invalid(cx, t, i);
    }
    if (!at(t, i, .semicolon)) return invalid(cx, t, i);
    const raw = (if (name) |n| cx.lib.find(n) else proc.lastDataset(cx.lib)) orelse return cx.diags.fail(error.ParseError, line(t, 0), "PROC QUANTSELECT: input data set not found", .{});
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
    // A _ROLE_ variable partitions the data (Number of Observations per role).
    if (ds.indexOf("_role_") != null) s.later = s.later orelse "_ROLE_ variable";

    var bys: by.Statements = .{};
    var classes: std.ArrayList(usize) = .empty;
    var effects: std.ArrayList(usize) = .empty;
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
            // p.8476: only the last BY statement is used.
            bys = .{};
            var j = i;
            try bys.read(a, t, &j);
        } else if (eq(word, "class")) {
            // p.8455: CLASS must precede MODEL.
            if (model_seen) return cx.diags.fail(error.ParseError, t[i].line, "PROC QUANTSELECT: the CLASS statement must precede the MODEL statement", .{});
            if (end == i + 1) return invalid(cx, t, end);
            var j = i + 1;
            while (j < end) : (j += 1) {
                if (at(t, j, .lparen) or at(t, j, .slash)) return gap(cx, t[j].line, "CLASS options are not implemented (STAT-QUANTSELECT-003)", .{});
                const ci = try column(cx, ds, t, j);
                if (!has(classes.items, ci)) try classes.append(a, ci);
            }
        } else if (eq(word, "model")) {
            if (model_seen) return gap(cx, t[i].line, "more than one MODEL statement is not verified", .{});
            model_seen = true;
            var j = i + 1;
            if (at(t, j, .name) and at(t, j + 1, .colon)) return gap(cx, t[j].line, "MODEL statement labels are not implemented (STAT-QUANTSELECT-003)", .{});
            s.response = try numericColumn(cx, ds, t, j);
            j += 1;
            if (!at(t, j, .eq)) return invalid(cx, t, j);
            j += 1;
            while (j < end and !at(t, j, .slash)) : (j += 1) {
                if (!at(t, j, .name)) {
                    if (at(t, j, .star) or at(t, j, .pipe) or at(t, j, .lparen) or at(t, j, .rparen) or at(t, j, .at) or at(t, j, .minus))
                        return gap(cx, t[j].line, "crossed, nested, bar, constructed effects and variable lists are not implemented (STAT-QUANTSELECT-003)", .{});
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
                    if (eq(opt, "quantile") or eq(opt, "quantiles")) {
                        if (!at(t, j, .eq)) return invalid(cx, t, j);
                        j += 1;
                        if (kw(t, j, "process")) return gap(cx, t[j].line, "QUANTILE=PROCESS is not implemented (STAT-QUANTSELECT-006)", .{});
                        const first = quantiles.items.len;
                        while (j < end and (at(t, j, .number) or at(t, j, .comma))) : (j += 1) {
                            if (at(t, j, .comma)) continue;
                            const q = std.fmt.parseFloat(f64, t[j].text) catch return invalid(cx, t, j);
                            if (!(q > 0 and q < 1)) return gap(cx, t[j].line, "QUANTILE= values outside (0,1) are not verified", .{});
                            try quantiles.append(a, q);
                        }
                        if (quantiles.items.len == first) return invalid(cx, t, j);
                        if (at(t, j, .lparen)) return gap(cx, t[j].line, "QUANTILE= suboptions are not implemented (STAT-QUANTSELECT-006)", .{});
                    } else if (eq(opt, "noint")) {
                        s.noint = true;
                    } else if (eq(opt, "selection")) {
                        if (!at(t, j, .eq) or !at(t, j + 1, .name)) return invalid(cx, t, j);
                        const m = t[j + 1].text;
                        s.method = if (eq(m, "forward")) .forward else if (eq(m, "backward")) .backward else if (eq(m, "stepwise")) .stepwise else if (eq(m, "lasso")) .lasso else if (eq(m, "none")) .none else return invalid(cx, t, j + 1);
                        j += 2;
                        if (at(t, j, .lparen)) {
                            const close = proc.skipParen(t, j) - 1;
                            var k = j + 1;
                            while (k < close) {
                                if (!at(t, k, .name)) return invalid(cx, t, k);
                                const sub = t[k].text;
                                if (eq(sub, "adaptive") and s.method == .lasso) {
                                    s.adaptive = true;
                                    k += 1;
                                } else if ((eq(sub, "stop") or eq(sub, "choose") or (eq(sub, "select") and s.method != .lasso)) and s.method != .none and at(t, k + 1, .eq)) {
                                    const c = try criterion(cx, t, k + 2);
                                    if (eq(sub, "stop")) s.stop = c else if (eq(sub, "choose")) s.choose = c else s.select = c;
                                    k += 3;
                                } else if (eq(sub, "sh") and s.method != .none and at(t, k + 1, .eq) and at(t, k + 2, .number)) {
                                    // SH= tunes the selection path only (STAT-QUANTSELECT-002).
                                    s.sh = std.fmt.parseFloat(f64, t[k + 2].text) catch return invalid(cx, t, k + 2);
                                    k += 3;
                                } else return gap(cx, t[k].line, "SELECTION= suboption {s} is not implemented (STAT-QUANTSELECT-004/005)", .{sub});
                            }
                            j = close + 1;
                        }
                    } else {
                        // DETAILS=, STATS=, SHOWPVALS, ... : later tickets.
                        return gap(cx, t[j - 1].line, "MODEL option {s} is not implemented (STAT-QUANTSELECT-004..011)", .{opt});
                    }
                }
            }
        } else if (eq(word, "weight")) {
            if (s.weight != null) return gap(cx, t[i].line, "more than one WEIGHT statement is not verified", .{});
            if (end != i + 2) return invalid(cx, t, @min(i + 2, end));
            s.weight = try numericColumn(cx, ds, t, i + 1);
        } else if (oneOf(word, &later_statements)) {
            s.later = s.later orelse word;
        } else if (eq(word, "format")) {
            return gap(cx, t[i].line, "a FORMAT statement inside the step is not implemented", .{});
        } else if (eq(word, "where")) {
            // Applied by procInputObs above.
        } else if (parser.isMidStepSkippable(word)) {
            try parser.noteUnexecuted(cx.diags, t[i..end]);
        } else return invalid(cx, t, i);
        i = end + 1;
    }
    if (!model_seen) return cx.diags.fail(error.ParseError, line(t, 0), "PROC QUANTSELECT: a MODEL statement is required", .{});
    if (has(classes.items, s.response)) return cx.diags.fail(error.ParseError, line(t, 0), "PROC QUANTSELECT: the response variable cannot be a CLASS variable", .{});
    if (has(effects.items, s.response)) return gap(cx, line(t, 0), "the response variable as a MODEL effect is not verified", .{});
    s.classes = classes.items;
    s.effects = effects.items;
    s.quantiles = quantiles.items;
    const pb = try bys.resolve(a, ds, cx.diags);
    const cols = try a.alloc(usize, pb.names.len);
    for (pb.names, 0..) |n, k| cols[k] = ds.indexOf(n).?;
    s.by_cols = cols;
    s.by_desc = pb.desc;
    s.notsorted = pb.notsorted;
    return s;
}

/// One analysis (BY group) before selection.
pub const Group = struct {
    read: usize,
    used: usize,
    /// Sorted level labels per CLASS variable, in CLASS statement order.
    levels: []const []const []const u8,
    parameters: usize,
};

/// Observation selection (p.8491 and the probe): an observation with a
/// missing response, a missing MODEL variable, a missing CLASS level, or a
/// missing, zero or negative weight is not used.
pub fn prepare(cx: proc.ProcCtx, s: Spec, rows: []const []const Value) diag.Error!Group {
    const a = cx.arena;
    const keep = try a.alloc(bool, rows.len);
    var used: usize = 0;
    for (rows, keep) |row, *k| {
        var ok = !selection.missing(row[s.response]);
        for (s.effects) |c| ok = ok and !selection.missing(row[c]);
        for (s.classes) |c| ok = ok and !selection.missing(row[c]);
        if (s.weight) |c| ok = ok and !std.math.isNan(row[c].num) and row[c].num > 0;
        k.* = ok;
        if (ok) used += 1;
    }
    const levels = try a.alloc([]const []const u8, s.classes.len);
    for (s.classes, levels) |c, *out| {
        const built = try class_levels.build(a, s.input.ds, rows, c, .{ .include_rows = keep });
        const labels = try a.alloc([]const u8, built.levels.len);
        for (built.levels, labels) |lv, *l| l.* = lv.label;
        out.* = labels;
    }
    var parameters: usize = if (s.noint) 0 else 1;
    for (s.effects) |c| {
        parameters += if (std.mem.indexOfScalar(usize, s.classes, c)) |k| levels[k].len else 1;
    }
    return .{ .read = rows.len, .used = used, .levels = levels, .parameters = parameters };
}

fn right(a: A, out: *Out, text: []const u8, width: usize) !void {
    if (text.len < width) try out.appendNTimes(a, ' ', width - text.len);
    try out.appendSlice(a, text);
}
fn left(a: A, out: *Out, text: []const u8, width: usize) !void {
    try out.appendSlice(a, text);
    if (text.len < width) try out.appendNTimes(a, ' ', width - text.len);
}
fn centered(a: A, out: *Out, text: []const u8, width: usize) !void {
    if (width > text.len) try out.appendNTimes(a, ' ', (width - text.len) / 2);
    try out.appendSlice(a, text);
    try out.append(a, '\n');
}
fn criterionName(c: Criterion) []const u8 {
    return switch (c) {
        .aic => "AIC",
        .aicc => "AICC",
        .sbc => "SBC",
    };
}

pub const Row = struct { []const u8, []const u8 };

/// Model Information rows (Output 104.1.5, 104.4.1 and the probe).
pub fn modelInfo(a: A, s: Spec) ![]const Row {
    var rows: std.ArrayList(Row) = .empty;
    try rows.append(a, .{ "Data Set", s.data_name });
    try rows.append(a, .{ "Dependent Variable", s.input.ds.columns.items[s.response].name });
    if (s.weight) |w| try rows.append(a, .{ "Weight", s.input.ds.columns.items[w].name });
    try rows.append(a, .{ "Selection Method", switch (s.method) {
        .forward => "Forward",
        .backward => "Backward",
        .stepwise => "Stepwise",
        .lasso => if (s.adaptive) "Adaptive LASSO" else "Standard LASSO",
        .none => "None",
    } });
    try rows.append(a, .{ "Quantile Type", "Single Level" });
    if (s.method != .none) {
        if (s.method != .lasso) try rows.append(a, .{ "Select Criterion", criterionName(s.select orelse .sbc) });
        try rows.append(a, .{ "Stop Criterion", criterionName(s.stop orelse .sbc) });
        try rows.append(a, .{ "Choose Criterion", criterionName(s.choose orelse .sbc) });
    }
    return rows.items;
}

fn renderModelInfo(a: A, out: *Out, s: Spec) !void {
    const rows = try modelInfo(a, s);
    var value_width: usize = 0;
    for (rows) |r| value_width = @max(value_width, r[1].len);
    const width = 18 + 4 + value_width;
    try out.appendSlice(a, "\nThe QUANTSELECT Procedure\n\n");
    try centered(a, out, "Model Information", width);
    try out.append(a, '\n');
    for (rows) |r| {
        try left(a, out, r[0], 18);
        try right(a, out, r[1], 4 + value_width);
        try out.append(a, '\n');
    }
}

fn renderGroup(a: A, out: *Out, s: Spec, g: Group) !void {
    try out.print(a, "\nNumber of Observations Read{d:>25}\nNumber of Observations Used{d:>25}\nNumber of Observations Used for Training{d:>12}\n", .{ g.read, g.used, g.used });
    if (s.classes.len > 0) {
        var name_width: usize = 5;
        var value_width: usize = 6;
        const values = try a.alloc([]const u8, s.classes.len);
        for (s.classes, g.levels, values) |c, levels, *text| {
            name_width = @max(name_width, s.input.ds.columns.items[c].name.len);
            var joined: Out = .empty;
            for (levels) |label| try joined.print(a, "{s} ", .{label});
            text.* = joined.items;
            value_width = @max(value_width, text.len);
        }
        try out.appendSlice(a, "\n\n");
        try centered(a, out, "Class Level Information", name_width + 16 + value_width);
        try out.appendSlice(a, " \n");
        try left(a, out, "Class", name_width);
        try out.appendSlice(a, "      Levels    Values\n\n");
        for (s.classes, g.levels, values) |c, levels, text| {
            try left(a, out, s.input.ds.columns.items[c].name, name_width);
            try out.print(a, "{d:>12}    ", .{levels.len});
            try left(a, out, text, value_width);
            try out.append(a, '\n');
        }
    }
    const effects = s.effects.len + @as(usize, if (s.noint) 0 else 1);
    const ew = std.fmt.count("{d}", .{effects});
    const pw = std.fmt.count("{d}", .{g.parameters});
    const vw = @max(ew, pw) + 4;
    try out.appendSlice(a, "\n\n");
    try centered(a, out, "Dimensions", 20 + vw);
    try out.appendSlice(a, "\nNumber of Effects   ");
    try right(a, out, try std.fmt.allocPrint(a, "{d}", .{effects}), vw);
    try out.appendSlice(a, "\nNumber of Parameters");
    try right(a, out, try std.fmt.allocPrint(a, "{d}", .{g.parameters}), vw);
    try out.append(a, '\n');
}

pub fn run(cx: proc.ProcCtx, out: *Out, t: []const lex.Token) diag.Error!void {
    const a = cx.arena;
    const s = try parse(cx, t);
    const ds = s.input.ds;
    const l0 = line(t, 0);
    if (s.later) |what| return gap(cx, l0, "{s} is not implemented (STAT-QUANTSELECT-003..014)", .{what});
    if (s.noint and s.classes.len > 0) return gap(cx, l0, "NOINT with CLASS effects is not verified", .{});
    for (s.classes) |c| {
        if (ds.columns.items[c].format != null) return gap(cx, l0, "formatted CLASS variables are not verified", .{});
        // Exclusion by a CLASS variable that is not a MODEL effect is not verified.
        if (!has(s.effects, c)) return gap(cx, l0, "a CLASS variable that is not a MODEL effect is not verified", .{});
    }
    // Partial explicit criteria: the default of the unnamed ones is not verified.
    const named = @as(u8, @intFromBool(s.select != null)) + @intFromBool(s.stop != null) + @intFromBool(s.choose != null);
    const needed: u8 = if (s.method == .lasso) 2 else 3;
    if (named != 0 and named != needed) return gap(cx, l0, "a partial SELECT=/STOP=/CHOOSE= specification is not verified (STAT-QUANTSELECT-004)", .{});
    const slices = try by.checkedSlices(a, ds, s.by_cols, s.by_desc, s.notsorted, cx.diags);
    if (slices.len == 0) return gap(cx, l0, "the result for an empty input data set is not verified", .{});
    const first = try prepare(cx, s, slices[0].rows);
    if (first.used == 0 and s.classes.len > 0) return gap(cx, l0, "CLASS tables with no usable observation are not verified", .{});
    if (!s.noprint) {
        var body: Out = .empty;
        try renderModelInfo(a, &body, s);
        if (s.by_cols.len > 0) {
            try by.appendLine(a, &body, ds, slices[0].rows[0], s.by_cols);
            try body.appendSlice(a, "\nThe QUANTSELECT Procedure\n");
        } else try body.append(a, '\n');
        try renderGroup(a, &body, s, first);
        try out.appendSlice(a, body.items);
    }
    if (first.used == 0) return cx.diags.fail(error.ParseError, l0, "Selection aborted because there are no suitable observations for training.", .{});
    return gap(cx, l0, "effect selection (Selection Summary, Fit Statistics, Parameter Estimates) is not implemented (STAT-QUANTSELECT-002)", .{});
}

test {
    _ = @import("quantselect_tests.zig");
}
