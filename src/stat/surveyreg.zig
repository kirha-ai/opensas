//! PROC SURVEYREG declarations, variable roles, observation selection and the
//! default listing (Data Summary, Design Summary, Fit Statistics, Class Level
//! Information, Stratum Information, Tests of Model Effects, Estimated
//! Regression Coefficients), SAS/STAT 15.4 chapter 123, physical
//! pp.10113-10143. Weighted least squares with a sweep generalized inverse and
//! the Taylor-series (linearization) sandwich variance of survey_design.zig.
//! Every documented feature whose result or layout has not been checked
//! against a reference is a D-009 gap (rc 2) raised before any listing text.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const parser = @import("../parser.zig");
const lex = @import("../lexer.zig");
const format = @import("../format.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Value = @import("../value.zig").Value;
const by = @import("by_groups.zig");
const ods_table = @import("ods_table.zig");
const design = @import("survey_design.zig");
const means = @import("surveymeans.zig");
const reg_fit = @import("reg_fit.zig");
const A = std.mem.Allocator;
const eq = std.ascii.eqlIgnoreCase;
const Out = std.ArrayList(u8);

pub const Spec = struct {
    input: proc.ProcInput,
    plots_none: bool = false,
    dependent: usize = 0,
    /// MODEL effects in order: each a single variable (main effects only).
    effects: []const usize = &.{},
    classes: []const usize = &.{},
    solution: bool = false,
    weight: ?usize = null,
    strata: []const usize = &.{},
    clusters: []const usize = &.{},
    list: bool = false,
    by_cols: []const usize = &.{},
    by_desc: []const bool = &.{},
    notsorted: bool = false,
    missing: bool = false,
    alpha: f64 = 0.05,
    population: means.Population = .none,
    /// RATE=SAS-data-set: stratum variables plus `_RATE_`.
    rate_data: ?*Dataset = null,
    /// ORDER= for CLASS levels (default FORMATTED, physical p.10114).
    order: Order = .formatted,
    nomcar: bool = false,
    truncate: bool = false,
    /// FORMAT statement entries (over the attached formats).
    formats: []const proc.VarSpec = &.{},
};

pub const Order = enum { formatted, internal, data, freq };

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
    return cx.diags.fail(error.ParseError, lineOf(t, i), "PROC SURVEYREG: invalid statement or token {s}", .{if (i < t.len) t[i].text else "<end>"});
}
fn gap(cx: proc.ProcCtx, line: usize, comptime text: []const u8, args: anytype) diag.Error {
    return proc.failGap(cx.diags, line, "PROC SURVEYREG: " ++ text, args);
}
fn oneOf(name: []const u8, list: []const []const u8) bool {
    for (list) |v| if (eq(name, v)) return true;
    return false;
}

/// PROC statement options owned by later SURVEYREG tickets (physical
/// pp.10113-10124).
/// (DF= and NOSPARSE are not SURVEYREG options: SAS 9.4 rejects them with
/// ERROR 22-322, so they fall through to the rc 1 syntax error.)
const later_options = [_][]const u8{ "plots", "plot", "namelen" };
/// Statements documented for SURVEYREG that later tickets implement.
const later_statements = [_][]const u8{ "domain", "contrast", "effect", "estimate", "lsmeans", "lsmestimate", "output", "slice", "store", "test", "freq" };
/// MODEL options (physical pp.10130-10136) owned by later tickets.
const later_model_options = [_][]const u8{ "adjrsq", "anova", "clparm", "covb", "deff", "df", "i", "inverse", "noint", "parmlabel", "vadjust", "xpx", "corrb", "clm" };

fn syntaxError(cx: proc.ProcCtx, t: []const lex.Token, i: usize) diag.Error {
    return cx.diags.fail(error.ParseError, lineOf(t, i), "PROC SURVEYREG: Syntax error at {s}.", .{if (i < t.len) t[i].text else "<end>"});
}

fn merged(a: A, old: []const usize, new: []const usize) ![]const usize {
    var list: std.ArrayList(usize) = .empty;
    try list.appendSlice(a, old);
    for (new) |c| if (std.mem.indexOfScalar(usize, list.items, c) == null) try list.append(a, c);
    return list.items;
}

fn number(cx: proc.ProcCtx, t: []const lex.Token, i: usize) diag.Error!f64 {
    if (!at(t, i, .number)) return invalid(cx, t, i);
    return std.fmt.parseFloat(f64, t[i].text) catch invalid(cx, t, i);
}

fn columns(cx: proc.ProcCtx, ds: *const Dataset, t: []const lex.Token, start: usize, end: usize, stop: *usize) diag.Error![]const usize {
    var cols: std.ArrayList(usize) = .empty;
    var j = start;
    while (j < end and !at(t, j, .slash)) : (j += 1) {
        if (!at(t, j, .name)) {
            if (at(t, j, .minus) or at(t, j, .colon)) return gap(cx, t[j].line, "variable list shorthand is not implemented", .{});
            if (at(t, j, .star) or at(t, j, .lparen) or at(t, j, .at) or at(t, j, .pipe)) return gap(cx, t[j].line, "crossed, nested or bar effects are not implemented", .{});
            return invalid(cx, t, j);
        }
        if (oneOf(t[j].text, &.{ "_numeric_", "_character_", "_all_" })) return gap(cx, t[j].line, "variable list shorthand is not implemented", .{});
        const c = ds.indexOf(t[j].text) orelse return cx.diags.fail(error.ParseError, t[j].line, "Variable {s} not found.", .{t[j].text});
        if (std.mem.indexOfScalar(usize, cols.items, c) == null) try cols.append(cx.arena, c);
    }
    stop.* = j;
    return cols.items;
}

pub fn parse(cx: proc.ProcCtx, t: []const lex.Token) diag.Error!Spec {
    var s: Spec = .{ .input = undefined };
    var name: ?[]const u8 = null;
    var qualified: ?usize = null;
    var total_name: ?[]const u8 = null;
    var total_line: usize = 0;
    var rate_named = false;
    var i: usize = 2;
    while (i < t.len and !at(t, i, .semicolon) and !at(t, i, .eof)) {
        if (!at(t, i, .name)) return invalid(cx, t, i);
        const word = t[i].text;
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
        } else if ((eq(word, "total") or eq(word, "n")) and at(t, i + 1, .eq)) {
            if (s.population != .none or total_name != null) return cx.diags.fail(error.ParseError, t[i].line, "PROC SURVEYREG: only one of TOTAL= and RATE= may be specified", .{});
            if (at(t, i + 2, .lparen) or at(t, i + 3, .number)) return syntaxError(cx, t, i + 2);
            if (at(t, i + 2, .name)) {
                total_name = t[i + 2].text;
                total_line = t[i].line;
                i += 3;
                if (at(t, i, .dot)) {
                    if (!at(t, i + 1, .name)) return invalid(cx, t, i + 1);
                    total_name = try std.fmt.allocPrint(cx.arena, "{s}.{s}", .{ total_name.?, t[i + 1].text });
                    i += 2;
                }
            } else {
                const x = try number(cx, t, i + 2);
                if (!(x > 0)) return cx.diags.fail(error.ParseError, t[i].line, "PROC SURVEYREG: TOTAL= must be positive", .{});
                s.population = .{ .total = x };
                i += 3;
            }
        } else if ((eq(word, "rate") or eq(word, "r")) and at(t, i + 1, .eq)) {
            if (s.population != .none or total_name != null) return cx.diags.fail(error.ParseError, t[i].line, "PROC SURVEYREG: only one of TOTAL= and RATE= may be specified", .{});
            // SAS 9.4: RATE=(list) is ERROR 22-322 (value or data set only).
            if (at(t, i + 2, .lparen) or at(t, i + 3, .number)) return syntaxError(cx, t, i + 2);
            if (at(t, i + 2, .name)) {
                total_name = t[i + 2].text;
                total_line = t[i].line;
                rate_named = true;
                i += 3;
                if (at(t, i, .dot)) {
                    if (!at(t, i + 1, .name)) return invalid(cx, t, i + 1);
                    total_name = try std.fmt.allocPrint(cx.arena, "{s}.{s}", .{ total_name.?, t[i + 1].text });
                    i += 2;
                }
                continue;
            }
            const x = try number(cx, t, i + 2);
            // A proportion in (0,1), or a percentage in (1,100]. SAS reads 1
            // as 100% (p.10106): a zero fpc whose listing is not verified.
            if (x == 1) return gap(cx, t[i].line, "RATE=1 (a 100% sampling rate) is not verified", .{});
            if (!(x > 0 and x <= 100)) return cx.diags.fail(error.ParseError, t[i].line, "PROC SURVEYREG: RATE= must be a positive proportion or percentage", .{});
            s.population = .{ .rate = if (x < 1) x else x / 100 };
            i += 3;
        } else if (eq(word, "alpha") and at(t, i + 1, .eq)) {
            const x = try number(cx, t, i + 2);
            if (!(x > 0 and x < 1)) return cx.diags.fail(error.ParseError, t[i].line, "PROC SURVEYREG: ALPHA= must be between 0 and 1", .{});
            s.alpha = x;
            i += 3;
        } else if (eq(word, "missing")) {
            s.missing = true;
            i += 1;
        } else if (eq(word, "nomcar")) {
            s.nomcar = true;
            i += 1;
        } else if (eq(word, "truncate")) {
            s.truncate = true;
            i += 1;
        } else if (eq(word, "order") and at(t, i + 1, .eq)) {
            if (!at(t, i + 2, .name)) return syntaxError(cx, t, i + 2);
            const v = t[i + 2].text;
            s.order = if (eq(v, "formatted")) .formatted else if (eq(v, "internal")) .internal else if (eq(v, "data")) .data else if (eq(v, "freq")) .freq else return syntaxError(cx, t, i + 2);
            i += 3;
        } else if ((eq(word, "varmethod") or eq(word, "method")) and at(t, i + 1, .eq)) {
            if (!at(t, i + 2, .name)) return syntaxError(cx, t, i + 2);
            const v = t[i + 2].text;
            if (eq(v, "taylor")) {
                // SAS 9.4: TAYLOR takes no method-options (ERROR 22-322).
                if (at(t, i + 3, .lparen)) return syntaxError(cx, t, i + 3);
            } else if (eq(v, "brr")) {
                return gap(cx, t[i].line, "VARMETHOD=BRR (STAT-SURVEYREG-008) is not implemented", .{});
            } else if (eq(v, "jackknife") or eq(v, "jk")) {
                return gap(cx, t[i].line, "VARMETHOD=JACKKNIFE (STAT-SURVEYREG-009) is not implemented", .{});
            } else if (eq(v, "bootstrap")) {
                return gap(cx, t[i].line, "VARMETHOD=BOOTSTRAP (STAT-SURVEYREG-011) is not implemented", .{});
            } else return syntaxError(cx, t, i + 2);
            i += 3;
        } else if (oneOf(word, &.{ "plots", "plot" }) and proc.plotsNone(t, i) != null) {
            // SAS 9.4 run: PLOTS=NONE draws no graph and changes no table;
            // with ODS Graphics off it says nothing.
            s.plots_none = true;
            i = proc.plotsNone(t, i).?;
        } else if (oneOf(word, &later_options)) {
            return gap(cx, t[i].line, "option {s} is not implemented", .{word});
        } else return invalid(cx, t, i);
    }
    if (!at(t, i, .semicolon)) return invalid(cx, t, i);
    const raw = (if (name) |n| cx.lib.find(n) else proc.lastDataset(cx.lib)) orelse return cx.diags.fail(error.ParseError, 0, "PROC SURVEYREG: input dataset not found", .{});
    if (total_name) |n| {
        const found = cx.lib.find(n) orelse return cx.diags.fail(error.ParseError, total_line, "PROC SURVEYREG: {s}= data set {s} not found", .{ if (rate_named) "RATE" else "TOTAL", n });
        if (rate_named) s.rate_data = found else s.population = .{ .total_data = found };
    }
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
    var formats: std.ArrayList(proc.VarSpec) = .empty;
    i += 1;
    while (i < t.len and !at(t, i, .eof)) {
        if (at(t, i, .semicolon)) {
            i += 1;
            continue;
        }
        var end = i;
        while (end < t.len and !at(t, end, .semicolon) and !at(t, end, .eof)) end += 1;
        if (!at(t, end, .semicolon)) return invalid(cx, t, i);
        var stop: usize = end;
        if (kw(t, i, "model")) {
            if (model_seen) return gap(cx, t[i].line, "more than one MODEL statement is not implemented", .{});
            model_seen = true;
            if (!at(t, i + 1, .name) or !at(t, i + 2, .eq)) return invalid(cx, t, i + 1);
            const dep = ds.indexOf(t[i + 1].text) orelse return cx.diags.fail(error.ParseError, t[i].line, "Variable {s} not found.", .{t[i + 1].text});
            if (ds.columns.items[dep].type != .num) return cx.diags.fail(error.ParseError, t[i].line, "PROC SURVEYREG: the dependent variable {s} must be numeric", .{t[i + 1].text});
            s.dependent = dep;
            s.effects = try columns(cx, ds, t, i + 3, end, &stop);
            if (s.effects.len == 0) return gap(cx, t[i].line, "an intercept-only MODEL is not implemented", .{});
            if (stop != end) {
                var j = stop + 1;
                while (j < end) : (j += 1) {
                    if (kw(t, j, "solution") or kw(t, j, "s")) {
                        s.solution = true;
                    } else if (at(t, j, .name) and oneOf(t[j].text, &later_model_options)) {
                        return gap(cx, t[j].line, "MODEL option {s} is not implemented", .{t[j].text});
                    } else return invalid(cx, t, j);
                }
            }
        } else if (kw(t, i, "class")) {
            const cols = try columns(cx, ds, t, i + 1, end, &stop);
            if (stop != end) return gap(cx, t[stop].line, "CLASS statement options are not implemented", .{});
            if (cols.len == 0) return invalid(cx, t, stop);
            for (cols) |c| if (std.mem.indexOfScalar(usize, classes.items, c) == null) try classes.append(cx.arena, c);
        } else if (kw(t, i, "weight")) {
            if (s.weight != null) {
                // SAS 9.4 (verified): only the first WEIGHT statement counts.
                try cx.diags.warn(t[i].line, "Multiple WEIGHT statements. Only the first WEIGHT statement will be used.", .{});
                i = end + 1;
                continue;
            }
            if (end != i + 2 or !at(t, i + 1, .name)) return invalid(cx, t, i + 1);
            const c = ds.indexOf(t[i + 1].text) orelse return cx.diags.fail(error.ParseError, t[i].line, "Variable {s} not found.", .{t[i + 1].text});
            if (ds.columns.items[c].type != .num) return cx.diags.fail(error.ParseError, t[i].line, "PROC SURVEYREG: WEIGHT variable {s} must be numeric", .{t[i + 1].text});
            s.weight = c;
        } else if (kw(t, i, "strata") or kw(t, i, "stratum")) {
            // Several STRATA statements accumulate (p.10128, SAS-verified).
            const cols = try columns(cx, ds, t, i + 1, end, &stop);
            if (cols.len == 0) return invalid(cx, t, stop);
            s.strata = try merged(cx.arena, s.strata, cols);
            if (stop != end) {
                var j = stop + 1;
                if (j == end) return invalid(cx, t, j);
                while (j < end) : (j += 1) {
                    if (kw(t, j, "list")) s.list = true else if (kw(t, j, "nocollapse")) return gap(cx, t[j].line, "STRATA option NOCOLLAPSE is not implemented", .{}) else return invalid(cx, t, j);
                }
            }
        } else if (kw(t, i, "cluster") or kw(t, i, "clusters")) {
            // Several CLUSTER statements accumulate (p.10114, SAS-verified).
            const cols = try columns(cx, ds, t, i + 1, end, &stop);
            if (stop != end or cols.len == 0) return invalid(cx, t, stop);
            s.clusters = try merged(cx.arena, s.clusters, cols);
        } else if (kw(t, i, "by")) {
            var j = i;
            try bys.read(cx.arena, t, &j);
        } else if (kw(t, i, "format")) {
            var j = i;
            try proc.parseProcFormat(cx.arena, t[0 .. end + 1], &j, &formats);
        } else if (kw(t, i, "repweights")) {
            return gap(cx, t[i].line, "REPWEIGHTS statement (replication variance estimation, STAT-SURVEYREG-008/-009/-011) is not implemented", .{});
        } else if (at(t, i, .name) and oneOf(t[i].text, &later_statements)) {
            return gap(cx, t[i].line, "{s} statement is not implemented", .{t[i].text});
        } else if (at(t, i, .name) and !kw(t, i, "x") and parser.isMidStepSkippable(t[i].text)) {
            try parser.noteUnexecuted(cx.diags, t[i..end]);
        } else if (!kw(t, i, "where")) return invalid(cx, t, i);
        i = end + 1;
    }
    if (!model_seen) return cx.diags.fail(error.ParseError, 0, "PROC SURVEYREG: a MODEL statement is required", .{});
    const pb = try bys.resolve(cx.arena, ds, cx.diags);
    const by_cols = try cx.arena.alloc(usize, pb.names.len);
    for (pb.names, 0..) |n, k| by_cols[k] = ds.indexOf(n).?;
    s.by_cols = by_cols;
    s.by_desc = pb.desc;
    s.notsorted = pb.notsorted;
    s.formats = formats.items;
    s.classes = classes.items;
    for (s.effects) |c| {
        if (std.mem.indexOfScalar(usize, s.classes, c) == null and ds.columns.items[c].type != .num)
            return cx.diags.fail(error.ParseError, 0, "PROC SURVEYREG: variable {s} in the MODEL statement must be numeric or a CLASS variable", .{ds.columns.items[c].name});
    }
    return s;
}

fn isMissing(v: Value) bool {
    return switch (v) {
        .num => |x| std.math.isNan(x),
        .str => |text| std.mem.trim(u8, text, " ").len == 0,
    };
}

/// Sweep generalized inverse (in column order) of a symmetric p x p matrix,
/// in place. A pivot at most 1e-9 times its original diagonal marks the
/// column as aliased: its row and column become zero (the G2 inverse GLM uses).
pub fn sweepInverse(a: A, m: []f64, p: usize, aliased: []bool) !void {
    const orig = try a.alloc(f64, p);
    defer a.free(orig);
    for (0..p) |k| orig[k] = m[k * p + k];
    for (0..p) |k| {
        const d = m[k * p + k];
        if (!(@abs(d) > 1e-9 * @abs(orig[k])) or orig[k] == 0) {
            aliased[k] = true;
            for (0..p) |j| {
                m[k * p + j] = 0;
                m[j * p + k] = 0;
            }
            continue;
        }
        aliased[k] = false;
        for (0..p) |j| if (j != k) {
            m[k * p + j] /= d;
        };
        for (0..p) |i| {
            if (i == k) continue;
            const b = m[i * p + k];
            if (b == 0) continue;
            for (0..p) |j| if (j != k) {
                m[i * p + j] -= b * m[k * p + j];
            };
            m[i * p + k] = -b / d;
        }
        m[k * p + k] = 1 / d;
    }
}

const Column = struct {
    /// Model effect index; null is the intercept.
    effect: ?usize,
    label: []const u8,
    /// CLASS level index for a dummy column.
    level: ?usize = null,
};

/// Decimals of the Estimate column: every estimate fits 10 characters, so
/// the widest integer part (plus its sign) fixes the decimals for the whole
/// column: -26.084677 (6) and 0.73333333 (8) in the SAS listings.
/// ponytail: verified for widths 1 and 2+sign; |b| >= 1000 is gapped upstream.
fn estimateDecimals(b: []const f64, aliased: []const bool) usize {
    var need: usize = 1;
    for (b, aliased) |x, al| {
        if (al) continue;
        var digits: usize = 1;
        var m = @floor(@abs(x));
        while (m >= 10) : (m = @floor(m / 10)) digits += 1;
        need = @max(need, digits + @intFromBool(x < 0));
    }
    return 9 - need;
}

test "STAT-SURVEYREG-001 estimate column decimals follow the widest estimate" {
    try std.testing.expectEqual(@as(usize, 6), estimateDecimals(&.{ -26.08, 0.77, 0 }, &.{ false, false, true }));
    try std.testing.expectEqual(@as(usize, 8), estimateDecimals(&.{ 0.73, 1.17 }, &.{ false, false }));
}

const Test = struct { label: []const u8, df: usize, f: f64 };

fn fixed(a: A, x: f64, decimals: usize) ![]const u8 {
    return std.fmt.allocPrint(a, "{d:.[1]}", .{ x, decimals });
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
    if (text.len < width) try out.appendNTimes(a, ' ', (width - text.len) / 2);
    try out.appendSlice(a, text);
    try out.append(a, '\n');
}
fn count(a: A, n: usize) ![]const u8 {
    return std.fmt.allocPrint(a, "{d}", .{n});
}
fn levelText(a: A, v: Value) ![]const u8 {
    return std.mem.trim(u8, try proc.cellText(a, v), " ");
}
fn pvalue(a: A, p: f64) ![]const u8 {
    return std.mem.trim(u8, try format.apply(a, .{ .num = p }, "PVALUE6.4"), " ");
}
/// Two-column label/value table (Data, Design Summary, Fit Statistics).
fn summary(a: A, out: *Out, title: []const u8, labels: []const []const u8, values: []const []const u8, value_width: usize) !void {
    var lw: usize = 0;
    for (labels) |l| lw = @max(lw, l.len);
    try out.appendSlice(a, "\n\n");
    try centered(a, out, title, lw + value_width);
    try out.append(a, '\n');
    for (labels, values) |l, v| {
        try left(a, out, l, lw);
        try right(a, out, v, value_width);
        try out.append(a, '\n');
    }
}

/// Solve the q x q system by a full inverse; null when L V L' is singular.
fn waldF(a: A, lrows: []const []const f64, b: []const f64, v: []const f64, p: usize) !?f64 {
    const q = lrows.len;
    const lb = try a.alloc(f64, q);
    for (lrows, lb) |l, *x| {
        x.* = 0;
        for (l, b) |c, bb| x.* += c * bb;
    }
    const m = try a.alloc(f64, q * q);
    for (lrows, 0..) |li, r| for (lrows, 0..) |lj, c| {
        var acc: f64 = 0;
        for (0..p) |x| for (0..p) |y| {
            acc += li[x] * v[x * p + y] * lj[y];
        };
        m[r * q + c] = acc;
    };
    const al = try a.alloc(bool, q);
    try sweepInverse(a, m, q, al);
    for (al) |x| if (x) return null;
    var stat: f64 = 0;
    for (0..q) |r| for (0..q) |c| {
        stat += lb[r] * m[r * q + c] * lb[c];
    };
    return stat / @as(f64, @floatFromInt(q));
}

/// One BY group (or the whole input): design, fit, listing, ODS.
fn analyze(cx: proc.ProcCtx, out: *Out, s: Spec, rows: []const []const Value, rep: ?[]const Value) diag.Error!void {
    const a = cx.arena;
    const ds = s.input.ds;
    // Formatted STRATA / CLUSTER values define the strata and clusters
    // (p.10114, p.10128; SAS-verified: `value stf 1-2='all'` gives one stratum).
    const coded = try codeDesignRows(cx, s, rows);
    const sel = try means.select(a, .{ .input = s.input, .weight = s.weight, .strata = s.strata, .clusters = s.clusters, .missing = s.missing }, coded);
    // Observations with a missing model variable (dependent, regressor or
    // CLASS value): excluded (MCAR), or under NOMCAR kept in the design as
    // the out-of-domain part (p.10130). SAS-verified both ways.
    var design_rows: std.ArrayList([]const Value) = .empty;
    var in_domain: std.ArrayList(bool) = .empty;
    var n_used: usize = 0;
    for (sel.rows) |row| {
        var complete = !isMissing(row[s.dependent]);
        for (s.effects) |c| if (std.mem.indexOfScalar(usize, s.classes, c) == null) {
            complete = complete and !isMissing(row[c]);
        };
        // MISSING: a missing CLASS value is a level (sorted first; SAS-verified
        // `.` for numeric and a blank level for character variables).
        for (s.classes) |c| if (isMissing(row[c]) and !s.missing) {
            complete = false;
        };
        if (!complete and !s.nomcar) continue;
        try design_rows.append(a, row);
        try in_domain.append(a, complete);
        if (complete) n_used += 1;
    }
    const dom = in_domain.items;
    const n = design_rows.items.len;
    if (n_used == 0) return gap(cx, 0, "the result for an input without usable observations is not verified", .{});
    var nonpositive: usize = 0;
    if (s.weight) |w| for (rows) |row| {
        if (!(row[w].num > 0)) nonpositive += 1;
    };
    if (s.nomcar) {
        // SAS-verified: NOMCAR without excluded observations, with a WEIGHT
        // statement and no nonpositive weights, with CLASS, LIST and MISSING.
    } else if (n_used != sel.read) {
        // ponytail: the "or non-positive weights" wording is SAS-verified with
        // nonpositive weights present; used whenever a WEIGHT statement is.
        try cx.diags.note(0, "In data set {s}, total {d} observations read, {d} observations with missing values{s} are omitted.", .{ try memberName(a, ds.name), sel.read, sel.read - n_used, if (s.weight != null) " or non-positive weights" else "" });
    }

    // Design: strata ascending, sampling units inside strata.
    const order = try a.alloc(usize, n);
    for (order, 0..) |*o, k| o.* = k;
    const Keys = struct {
        rows: []const []const Value,
        strata: []const usize,
        clusters: []const usize,
        fn compare(self: @This(), x: usize, y: usize, with_clusters: bool) std.math.Order {
            for (self.strata) |c| {
                const o = proc.cmpValue(self.rows[x][c], self.rows[y][c]);
                if (o != .eq) return o;
            }
            if (with_clusters) for (self.clusters) |c| {
                const o = proc.cmpValue(self.rows[x][c], self.rows[y][c]);
                if (o != .eq) return o;
            };
            return .eq;
        }
        fn less(self: @This(), x: usize, y: usize) bool {
            return self.compare(x, y, true) == .lt;
        }
    };
    const keys: Keys = .{ .rows = design_rows.items, .strata = s.strata, .clusters = s.clusters };
    std.mem.sort(usize, order, keys, Keys.less);
    const stratum = try a.alloc(usize, n);
    const cluster = try a.alloc(usize, n);
    const weight = try a.alloc(f64, n);
    var stratum_rep: std.ArrayList(usize) = .empty;
    var n_clusters: usize = 0;
    for (order, 0..) |row_ix, k| {
        const new_stratum = k == 0 or keys.compare(order[k - 1], row_ix, false) != .eq;
        if (new_stratum) try stratum_rep.append(a, row_ix);
        if (s.clusters.len == 0 or new_stratum or keys.compare(order[k - 1], row_ix, true) != .eq) n_clusters += 1;
        stratum[row_ix] = stratum_rep.items.len - 1;
        cluster[row_ix] = n_clusters - 1;
        weight[row_ix] = if (s.weight) |w| design_rows.items[row_ix][w].num else 1;
    }
    const n_strata = stratum_rep.items.len;
    const units = try a.alloc(usize, n_strata);
    const obs = try a.alloc(usize, n_strata);
    @memset(units, 0);
    @memset(obs, 0);
    {
        const seen = try a.alloc(bool, n_clusters);
        @memset(seen, false);
        for (stratum, cluster) |h, c| {
            obs[h] += 1;
            if (!seen[c]) {
                seen[c] = true;
                units[h] += 1;
            }
        }
    }
    for (units) |u| if (u < 2) return gap(cx, 0, "variance estimation with a single sampling unit in a stratum is not implemented", .{});

    var totals: ?[]f64 = null;
    var rates: ?[]f64 = null;
    if (s.rate_data) |rd| rates = try secondaryValues(cx, s, rd, "_rate_", stratum_rep.items, design_rows.items, n_strata, rep);
    switch (s.population) {
        .none => {},
        .rate => |r| {
            rates = try a.alloc(f64, n_strata);
            @memset(rates.?, r);
        },
        .total => |x| {
            totals = try a.alloc(f64, n_strata);
            @memset(totals.?, x);
        },
        .total_data => |td| totals = try secondaryValues(cx, s, td, "_total_", stratum_rep.items, design_rows.items, n_strata, rep),
    }
    if (totals) |list| {
        rates = try a.alloc(f64, n_strata);
        for (list, units, rates.?) |x, u, *r| {
            const sample: f64 = @floatFromInt(u);
            if (!(x >= sample)) return cx.diags.fail(error.ParseError, 0, "PROC SURVEYREG: a population total is missing or less than the number of sampling units", .{});
            r.* = sample / x;
        }
    }
    const d: design.Design = .{ .stratum = stratum, .cluster = cluster, .weight = weight, .n_strata = n_strata, .n_clusters = n_clusters, .rate = rates };
    const df_f = d.df();
    if (!(df_f > 0)) return gap(cx, 0, "tests without positive design degrees of freedom are not implemented", .{});
    const df: usize = @intFromFloat(df_f);

    // Design columns: intercept, then per effect one numeric column or one
    // dummy per CLASS level (levels in ORDER= order, formatted texts).
    var cols: std.ArrayList(Column) = .empty;
    try cols.append(a, .{ .effect = null, .label = "Intercept" });
    const ClassInfo = struct { col: usize, levels: []const []const u8 };
    var class_info: std.ArrayList(ClassInfo) = .empty;
    // Per effect: the level index of each design row (CLASS effects only).
    const level_of = try a.alloc([]const usize, s.effects.len);
    for (s.effects, 0..) |c, e| {
        const cname = ds.columns.items[c].name;
        if (std.mem.indexOfScalar(usize, s.classes, c) == null) {
            try cols.append(a, .{ .effect = e, .label = cname });
            continue;
        }
        const cl = try classLevels(cx, s, c, design_rows.items, dom, n_used != sel.read);
        level_of[e] = cl.of_row;
        for (cl.names, 0..) |text, lv| {
            if (s.truncate and text.len > 16) return gap(cx, 0, "TRUNCATE with a CLASS level longer than 16 characters is not implemented", .{});
            try cols.append(a, .{ .effect = e, .label = try std.fmt.allocPrint(a, "{s} {s}", .{ cname, text }), .level = lv });
        }
        try class_info.append(a, .{ .col = c, .levels = cl.names });
    }
    // CLASS variables that are not model effects still get a level table in
    // SAS; that layout is not verified.
    for (s.classes) |c| if (std.mem.indexOfScalar(usize, s.effects, c) == null) return gap(cx, 0, "a CLASS variable that is not a MODEL effect is not verified", .{});
    const p = cols.items.len;
    const x = try a.alloc(f64, n * p);
    const y = try a.alloc(f64, n);
    for (design_rows.items, 0..) |row, k| {
        // Out-of-domain (NOMCAR) rows: zero rows, so they enter only the
        // design (strata, clusters, n) of the variance.
        y[k] = if (dom[k]) row[s.dependent].num else 0;
        for (cols.items, 0..) |col, j| {
            x[k * p + j] = if (!dom[k]) 0 else if (col.effect) |e| blk: {
                const c = s.effects[e];
                if (col.level) |lv| break :blk if (level_of[e][k] == lv) 1 else 0;
                break :blk row[c].num;
            } else 1;
        }
    }
    const ginv = try a.alloc(f64, p * p);
    @memset(ginv, 0);
    const xwy = try a.alloc(f64, p);
    @memset(xwy, 0);
    for (0..n) |k| for (0..p) |i| {
        xwy[i] += weight[k] * x[k * p + i] * y[k];
        for (0..p) |j| ginv[i * p + j] += weight[k] * x[k * p + i] * x[k * p + j];
    };
    const aliased = try a.alloc(bool, p);
    try sweepInverse(a, ginv, p, aliased);
    // Only the reference-level aliasing of main-effect CLASS dummies (the last
    // level of each CLASS effect) has a verified Type III test layout.
    var rank: usize = 0;
    for (cols.items, aliased, 0..) |col, al, j| {
        if (!al) {
            rank += 1;
            continue;
        }
        const last_level = col.level != null and (j + 1 == p or cols.items[j + 1].effect != col.effect);
        if (!last_level) return gap(cx, 0, "a model with aliased parameters other than the last CLASS level is not implemented", .{});
    }
    if (n_used <= rank) return gap(cx, 0, "a model with no fewer parameters than observations is not implemented", .{});
    const b = try a.alloc(f64, p);
    for (0..p) |i| {
        b[i] = 0;
        for (0..p) |j| b[i] += ginv[i * p + j] * xwy[j];
    }
    const resid = try a.alloc(f64, n);
    var sum_w: f64 = 0;
    var sum_wy: f64 = 0;
    var sum_y: f64 = 0;
    for (0..n) |k| {
        if (!dom[k]) {
            resid[k] = 0;
            continue;
        }
        var fit: f64 = 0;
        for (0..p) |j| fit += x[k * p + j] * b[j];
        resid[k] = y[k] - fit;
        sum_w += weight[k];
        sum_wy += weight[k] * y[k];
        sum_y += y[k];
    }
    const ybar = sum_wy / sum_w;
    var sse: f64 = 0;
    var sst: f64 = 0;
    for (0..n) |k| if (dom[k]) {
        sse += weight[k] * resid[k] * resid[k];
        sst += weight[k] * (y[k] - ybar) * (y[k] - ybar);
    };
    const nf: f64 = @floatFromInt(n);
    const rf: f64 = @floatFromInt(rank);
    const r_square = 1 - sse / sst;
    // MSE = n/(n-p) * sum(w r^2) / sum(w) (chapter 123, Fit Statistics); for
    // unit weights this is the ordinary SSE/(n-p).
    const root_mse = @sqrt(nf / (nf - rf) * sse / sum_w);

    // Sandwich: V = (n-1)/(n-p) (X'WX)^- G (X'WX)^-.
    const meat = try design.taylorRegressionMeat(a, d, x, resid, p);
    const adjust = (nf - 1) / (nf - rf);
    const tmp = try a.alloc(f64, p * p);
    const v = try a.alloc(f64, p * p);
    for (0..p) |i| for (0..p) |j| {
        var acc: f64 = 0;
        for (0..p) |k| acc += ginv[i * p + k] * meat[k * p + j];
        tmp[i * p + j] = acc;
    };
    for (0..p) |i| for (0..p) |j| {
        var acc: f64 = 0;
        for (0..p) |k| acc += tmp[i * p + k] * ginv[k * p + j];
        v[i * p + j] = adjust * acc;
    };

    // Type III Wald F tests for main effects: the intercept averages over
    // CLASS levels; a CLASS effect contrasts each level with the last.
    var tests: std.ArrayList(Test) = .empty;
    var model_rows: std.ArrayList([]const f64) = .empty;
    var effect_rows: std.ArrayList([]const []const f64) = .empty;
    {
        const l = try a.alloc(f64, p);
        @memset(l, 0);
        l[0] = 1;
        for (s.effects, 0..) |c, e| {
            if (std.mem.indexOfScalar(usize, s.classes, c) == null) continue;
            var levels: f64 = 0;
            for (cols.items) |col| if (col.effect == e) {
                levels += 1;
            };
            for (cols.items, 0..) |col, j| if (col.effect == e) {
                l[j] = 1 / levels;
            };
        }
        try effect_rows.append(a, try a.dupe([]const f64, &.{l}));
    }
    for (s.effects, 0..) |c, e| {
        var rows_e: std.ArrayList([]const f64) = .empty;
        if (std.mem.indexOfScalar(usize, s.classes, c) == null) {
            const l = try a.alloc(f64, p);
            @memset(l, 0);
            for (cols.items, 0..) |col, j| if (col.effect == e) {
                l[j] = 1;
            };
            try rows_e.append(a, l);
        } else {
            var last: usize = 0;
            for (cols.items, 0..) |col, j| if (col.effect == e) {
                last = j;
            };
            for (cols.items, 0..) |col, j| if (col.effect == e and j != last) {
                const l = try a.alloc(f64, p);
                @memset(l, 0);
                l[j] = 1;
                l[last] = -1;
                try rows_e.append(a, l);
            };
        }
        if (rows_e.items.len == 0) return gap(cx, 0, "a CLASS effect with a single level is not implemented", .{});
        try model_rows.appendSlice(a, rows_e.items);
        try effect_rows.append(a, rows_e.items);
    }
    {
        const f = (try waldF(a, model_rows.items, b, v, p)) orelse return gap(cx, 0, "a singular Wald test covariance is not implemented", .{});
        try tests.append(a, .{ .label = "Model", .df = model_rows.items.len, .f = f });
    }
    for (effect_rows.items, 0..) |rows_e, k| {
        const f = (try waldF(a, rows_e, b, v, p)) orelse return gap(cx, 0, "a singular Wald test covariance is not implemented", .{});
        try tests.append(a, .{ .label = if (k == 0) "Intercept" else ds.columns.items[s.effects[k - 1]].name, .df = rows_e.len, .f = f });
    }
    // ponytail: the 10.6 / 10.8 / 7.2 displays are verified for moderate
    // magnitudes only.
    for (b, 0..) |bb, j| {
        if (!std.math.isFinite(bb) or !std.math.isFinite(v[j * p + j])) return gap(cx, 0, "non-finite estimates are not verified", .{});
        if (@abs(bb) >= 1000 or @sqrt(v[j * p + j]) >= 10) return gap(cx, 0, "display of estimates of this magnitude is not verified", .{});
    }
    for ([_]f64{ ybar, sum_w, sum_wy, sum_y }) |val| if ((try summaryNumber(a, val)) == null) return gap(cx, 0, "display of Data Summary values of this magnitude is not verified", .{});
    for ([_]f64{ r_square, root_mse }) |val| if ((try fitNumber(a, val)) == null) return gap(cx, 0, "display of Fit Statistics values of this magnitude is not verified", .{});
    if (s.list) {
        if (s.strata.len != 1 or effectiveFormat(s, s.strata[0]) != null) return gap(cx, 0, "STRATA / LIST for other than one unformatted stratum variable is not implemented", .{});
        if (rates != null and ds.columns.items[s.strata[0]].type != .num) return gap(cx, 0, "STRATA / LIST for a character stratum variable with TOTAL= or RATE= is not verified", .{});
        if (rates) |list| for (list) |r| if (!(r > 0 and r < 1)) return gap(cx, 0, "STRATA / LIST display of a zero or 100% sampling rate is not verified", .{});
        if (ds.columns.items[s.strata[0]].type == .num and ds.columns.items[s.strata[0]].name.len > 12) return gap(cx, 0, "STRATA / LIST with a long stratum variable name is not verified", .{});
        if (totals) |list| for (list) |tot| if (tot != @round(tot)) return gap(cx, 0, "display of a fractional population total is not verified", .{});
    }
    const show_coefficients = s.solution or s.classes.len == 0;
    const est_decimals = estimateDecimals(b, aliased);

    var body: Out = .empty;
    try body.appendSlice(a, "\nThe SURVEYREG Procedure\n \n");
    if (rep != null) try body.appendSlice(a, " \n \n");
    try body.print(a, "Regression Analysis for Dependent Variable {s}\n", .{ds.columns.items[s.dependent].name});
    const dep_name = ds.columns.items[s.dependent].name;
    {
        // ponytail: decimals fitted to the reference listing (the ODS
        // template's D-style column): unweighted mean and sum with 5
        // decimals; weighted sum of weights and weighted sum with 1, the
        // weighted mean with 5.
        var labels: std.ArrayList([]const u8) = .empty;
        var values: std.ArrayList([]const u8) = .empty;
        try labels.append(a, "Number of Observations");
        if (s.nomcar) {
            // SAS-verified NOMCAR rows: read, used (the nonmissing domain)
            // and, with a WEIGHT statement, the nonpositive-weight count.
            // Without excluded observations only the read count (SAS-verified),
            // and the nonpositive row only when there are some.
            try values.append(a, try count(a, sel.read));
            if (n_used != sel.read or nonpositive > 0) {
                try labels.append(a, "Number of Observations Used");
                try values.append(a, try count(a, n_used));
            }
            if (s.weight != null and nonpositive > 0) {
                try labels.append(a, "Number of Obs with Nonpositive Weights");
                try values.append(a, try count(a, nonpositive));
            }
        } else try values.append(a, try count(a, n_used));
        if (s.weight != null) {
            try labels.append(a, "Sum of Weights");
            try values.append(a, (try summaryNumber(a, sum_w)).?);
            try labels.append(a, try std.fmt.allocPrint(a, "Weighted Mean of {s}", .{dep_name}));
            try values.append(a, (try summaryNumber(a, ybar)).?);
            try labels.append(a, try std.fmt.allocPrint(a, "Weighted Sum of {s}", .{dep_name}));
            try values.append(a, (try summaryNumber(a, sum_wy)).?);
        } else {
            try labels.append(a, try std.fmt.allocPrint(a, "Mean of {s}", .{dep_name}));
            try values.append(a, (try summaryNumber(a, ybar)).?);
            try labels.append(a, try std.fmt.allocPrint(a, "Sum of {s}", .{dep_name}));
            try values.append(a, (try summaryNumber(a, sum_y)).?);
        }
        // The first table follows the heading with one blank line only.
        try body.appendSlice(a, "\n");
        var lw: usize = 0;
        for (labels.items) |l| lw = @max(lw, l.len);
        try centered(a, &body, "Data Summary", lw + 14);
        try body.append(a, '\n');
        for (labels.items, values.items) |l, val| {
            try left(a, &body, l, lw);
            try right(a, &body, val, 14);
            try body.append(a, '\n');
        }
    }
    if (s.strata.len > 0 or s.clusters.len > 0) {
        var labels: std.ArrayList([]const u8) = .empty;
        var values: std.ArrayList([]const u8) = .empty;
        if (s.strata.len > 0) {
            try labels.append(a, "Number of Strata");
            try values.append(a, try count(a, n_strata));
        }
        if (s.clusters.len > 0) {
            try labels.append(a, "Number of Clusters");
            try values.append(a, try count(a, n_clusters));
        }
        try summary(a, &body, "Design Summary", labels.items, values.items, 14);
    }
    try summary(a, &body, "Fit Statistics", &.{ "R-Square", "Root MSE", "Denominator DF" }, &.{ (try fitNumber(a, r_square)).?, (try fitNumber(a, root_mse)).?, try count(a, df) }, 12);
    // NOMCAR with MISSING adds the Missing Levels row (SAS-verified; values
    // right-aligned in the widest value plus four).
    if (s.nomcar) {
        if (s.missing)
            try summary(a, &body, "Variance Estimation", &.{ "Method", "Missing Levels", "Missing Values" }, &.{ "Taylor Series", "Included (MISSING)", "NOMCAR" }, 22)
        else
            try summary(a, &body, "Variance Estimation", &.{ "Method", "Missing Values" }, &.{ "Taylor Series", "NOMCAR" }, 17);
    }
    if (class_info.items.len > 0) {
        var vw: usize = 8;
        var widest: usize = 0;
        for (class_info.items) |ci| {
            vw = @max(vw, ds.columns.items[ci.col].name.len);
            // SAS-verified: each level takes the longest level plus one
            // (`1.20 1.40 9.00 10.00` is 24 wide), at least the header's 6.
            var longest: usize = 0;
            for (ci.levels) |text| longest = @max(longest, text.len);
            widest = @max(widest, ci.levels.len * (longest + 1));
        }
        widest = @max(widest, 6);
        try body.appendSlice(a, "\n\n");
        try centered(a, &body, "Class Level Information", vw + 16 + widest);
        try body.appendSlice(a, " \nCLASS\n");
        try left(a, &body, "Variable", vw);
        try body.appendSlice(a, "      Levels    Values\n\n");
        for (class_info.items) |ci| {
            try left(a, &body, ds.columns.items[ci.col].name, vw);
            try right(a, &body, try count(a, ci.levels.len), 12);
            try body.appendSlice(a, "    ");
            for (ci.levels) |text| try body.print(a, "{s} ", .{text});
            try body.append(a, '\n');
        }
    }
    if (s.list) {
        // SAS-verified columns: Index, the stratum variable (right, 12),
        // N Obs (12), Clusters (12, with CLUSTER), Population Total (16, with
        // TOTAL=), Sampling Rate (12).
        // Without TOTAL= / RATE= no rate column; a character stratum
        // variable is left-aligned from column 12 in its widest value or
        // name (SAS-verified).
        const sc = s.strata[0];
        const with_clusters = s.clusters.len > 0;
        const with_totals = totals != null;
        const with_rates = rates != null;
        const is_char = ds.columns.items[sc].type != .num;
        var cw: usize = ds.columns.items[sc].name.len;
        if (is_char) for (stratum_rep.items) |row_ix| {
            cw = @max(cw, (try levelText(a, design_rows.items[row_ix][sc])).len);
        };
        const var_w: usize = if (is_char) 11 + cw else 19;
        const width: usize = var_w + 12 + @as(usize, if (with_clusters) 12 else 0) + @as(usize, if (with_totals) 16 else 0) + @as(usize, if (with_rates) 12 else 0);
        try body.appendSlice(a, "\n\n");
        try centered(a, &body, "Stratum Information", width);
        try body.appendSlice(a, " \n");
        if (with_rates) {
            try left(a, &body, "Stratum", width - if (with_totals) @as(usize, 22) else 8);
            if (with_totals) try body.appendSlice(a, "Population    ");
            try body.appendSlice(a, "Sampling\n Index ");
        } else try body.appendSlice(a, "Stratum\n Index ");
        if (is_char) {
            try body.appendSlice(a, "    ");
            try left(a, &body, ds.columns.items[sc].name, cw);
        } else try right(a, &body, ds.columns.items[sc].name, 12);
        try body.appendSlice(a, "       N Obs");
        if (with_clusters) try body.appendSlice(a, "    Clusters");
        if (with_totals) try body.appendSlice(a, "           Total");
        try body.appendSlice(a, if (with_rates) "        Rate\n\n" else "\n\n");
        for (stratum_rep.items, 0..) |row_ix, h| {
            try right(a, &body, try count(a, h + 1), 4);
            try body.appendSlice(a, "   ");
            const text = try levelText(a, design_rows.items[row_ix][sc]);
            if (is_char) {
                try body.appendSlice(a, "    ");
                try left(a, &body, text, cw);
            } else try right(a, &body, text, 12);
            try right(a, &body, try count(a, obs[h]), 12);
            if (with_clusters) try right(a, &body, try count(a, units[h]), 12);
            if (with_totals) try right(a, &body, try fixed(a, totals.?[h], 0), 16);
            if (with_rates) {
                try right(a, &body, try rateText(a, rates.?[h]), 11);
                try body.appendSlice(a, " \n");
            } else try body.append(a, '\n');
        }
    }
    {
        var ew: usize = 9;
        for (tests.items) |tt| ew = @max(ew, tt.label.len);
        try body.appendSlice(a, "\n\n");
        try centered(a, &body, "Tests of Model Effects", ew + 31);
        try body.appendSlice(a, " \n");
        try left(a, &body, "Effect", ew);
        try body.appendSlice(a, "    Num DF    F Value    Pr > F\n\n");
        for (tests.items) |tt| {
            try left(a, &body, tt.label, ew);
            try right(a, &body, try count(a, tt.df), 10);
            try right(a, &body, try fixed(a, tt.f, 2), 11);
            try right(a, &body, try pvalue(a, reg_fit.fProbability(tt.f, tt.df, df)), 10);
            try body.append(a, '\n');
        }
        try body.print(a, "\nNOTE: The denominator degrees of freedom for the F tests is {d}.\n", .{df});
    }
    var any_aliased = false;
    for (aliased) |al| any_aliased = any_aliased or al;
    if (show_coefficients) {
        var pw: usize = 9;
        for (cols.items) |col| pw = @max(pw, col.label.len);
        try body.appendSlice(a, "\n\n");
        try centered(a, &body, "Estimated Regression Coefficients", pw + 51);
        try body.appendSlice(a, " \n");
        try body.appendNTimes(a, ' ', pw + 20);
        try body.appendSlice(a, "Standard\n");
        try left(a, &body, "Parameter", pw);
        try body.appendSlice(a, "      Estimate         Error    t Value    Pr > |t|\n\n");
        for (cols.items, aliased, 0..) |col, al, j| {
            try left(a, &body, col.label, pw);
            if (al) {
                try right(a, &body, try fixed(a, 0, est_decimals), 14);
                try right(a, &body, try fixed(a, 0, 8), 14);
                // SAS-verified: the missing Pr > |t| sits two places further
                // right under ODS GRAPHICS ON (the SAS default) than OFF.
                try body.appendSlice(a, if (graphicsOff(cx)) "        .         .    \n" else "        .           .    \n");
                continue;
            }
            const se = @sqrt(v[j * p + j]);
            const tv = b[j] / se;
            try right(a, &body, try fixed(a, b[j], est_decimals), 14);
            try right(a, &body, try fixed(a, se, 8), 14);
            try right(a, &body, try fixed(a, tv, 2), 11);
            try right(a, &body, try pvalue(a, reg_fit.tProbability(tv, df)), 12);
            try body.append(a, '\n');
        }
        try body.print(a, "\nNOTE: The degrees of freedom for the t tests is {d}.\n", .{df});
        if (any_aliased) try body.appendSlice(a, "      Matrix X'X is singular and a generalized inverse was used to solve the normal equations.  Estimates are not unique.\n");
    }
    if (rep) |r| try by.appendLine(a, out, ds, r, s.by_cols);
    try out.appendSlice(a, body.items);

    if (cx.capture) |capture| if (capture.wants("ParameterEstimates")) {
        var pw: usize = 1;
        for (cols.items) |col| pw = @max(pw, col.label.len);
        var table = try ods_table.Builder.init(a, ds, s.by_cols, rep);
        try table.char("Parameter", pw);
        try table.num("Estimate", "12.6");
        try table.num("StdErr", "12.8");
        try table.num("DenDF", "8.");
        try table.num("tValue", "9.2");
        try table.num("Probt", "PVALUE8.4");
        const nan = std.math.nan(f64);
        for (cols.items, aliased, 0..) |col, al, j| {
            const se = if (al) 0 else @sqrt(v[j * p + j]);
            const tv = if (al) nan else b[j] / se;
            try table.row(&.{ ods_table.s(col.label), ods_table.n(if (al) 0 else b[j]), ods_table.n(se), ods_table.n(@floatFromInt(df)), ods_table.n(tv), ods_table.n(if (al) nan else reg_fit.tProbability(tv, df)) });
        }
        try capture.publish(a, cx.diags, "ParameterEstimates", &table.ds);
    };
}

fn graphicsOff(cx: proc.ProcCtx) bool {
    return cx.graphsOff();
}

/// Data Summary means and sums (SAS-verified): five decimals below 1000
/// (24.00000, 153.00000, 350.00000), one from 4000 to 1e5 (4000.0,
/// 36565.2); the range between and larger values are not verified.
/// Data Summary number: the D10.4-style column (SAS 9.4 runs): exact zero
/// `0`; magnitude 10^e with e in -2..2 five decimals, -4..-3 seven, 3..6
/// one, 7..9 none; the rounded value picks the group (999.9999999 → 1000.0).
/// ponytail: other magnitudes and long negatives are gaps (null).
fn summaryNumber(a: A, x: f64) error{OutOfMemory}!?[]const u8 {
    if (x == 0) return "0";
    if (!std.math.isFinite(x)) return null;
    var e: i32 = @intFromFloat(@floor(std.math.log10(@abs(x))));
    var tries: usize = 0;
    while (tries < 2) : (tries += 1) {
        if (x < 0 and (e <= -3 or e >= 7)) return null;
        const d: usize = switch (e) {
            -2...2 => 5,
            -4...-3 => 7,
            3...6 => 1,
            7...9 => 0,
            else => return null,
        };
        const text = try fixed(a, x, d);
        const r = @abs(std.fmt.parseFloat(f64, text) catch return null);
        const e2: i32 = if (r == 0) e else @intFromFloat(@floor(std.math.log10(r)));
        if (e2 == e or (r != 0 and groupOf(e2) == groupOf(e))) return text;
        e = e2;
    }
    return null;
}
/// R-Square / Root MSE (SAS 9.4 runs: 0.000484, 0.001463, 0.01585, 0.1006,
/// 2.0363, 28.4605, 352.42, 1092.19, 28460): 10^e with e in -4..-3 six
/// decimals, -2 five, -1..1 four, 2..3 two, 4 none. ponytail: other
/// magnitudes are gaps.
fn fitNumber(a: A, x: f64) error{OutOfMemory}!?[]const u8 {
    if (x == 0) return "0";
    if (!std.math.isFinite(x) or x < 0) return null;
    const dec = struct {
        fn of(e: i32) ?usize {
            return switch (e) {
                -4...-3 => 6,
                -2 => 5,
                -1...1 => 4,
                2...3 => 2,
                4 => 0,
                else => null,
            };
        }
    };
    const e: i32 = @intFromFloat(@floor(std.math.log10(x)));
    const d = dec.of(e) orelse return null;
    const text = try fixed(a, x, d);
    const r = std.fmt.parseFloat(f64, text) catch return null;
    const e2: i32 = @intFromFloat(@floor(std.math.log10(r)));
    if (e2 != e and dec.of(e2) != d) return null;
    return text;
}
fn groupOf(e: i32) i32 {
    return if (e >= 7) 3 else if (e >= 3) 2 else if (e >= -2) 1 else 0;
}

/// Sampling rate in percent, five characters wide: two decimals below 10%,
/// one from 10% (SAS-verified: 0.88%, 1.10%, 10.0%, 20.0%, 40.0%).
fn rateText(a: A, r: f64) ![]const u8 {
    const pct = 100 * r;
    return if (pct < 10) std.fmt.allocPrint(a, "{d:.2}%", .{pct}) else std.fmt.allocPrint(a, "{d:.1}%", .{pct});
}

/// SAS log member name: the upper-cased name without the WORK library.
fn memberName(a: A, name: []const u8) ![]const u8 {
    const bare = if (std.ascii.startsWithIgnoreCase(name, "work.")) name[5..] else name;
    return std.ascii.allocUpperString(a, bare);
}

/// The format of a variable: the FORMAT statement's over the attached one.
fn effectiveFormat(s: Spec, c: usize) ?[]const u8 {
    const info = s.input.ds.columns.items[c];
    var spec: ?[]const u8 = info.format;
    for (s.formats) |f| if (eq(f.name, info.name)) {
        spec = if (f.spec.len == 0) null else f.spec;
    };
    return spec;
}

/// Rows whose formatted STRATA / CLUSTER values replace the internal ones
/// (missing values stay missing).
fn codeDesignRows(cx: proc.ProcCtx, s: Spec, rows: []const []const Value) diag.Error![]const []const Value {
    const a = cx.arena;
    var any = false;
    for ([_][]const usize{ s.strata, s.clusters }) |list| for (list) |c| {
        if (effectiveFormat(s, c) != null) any = true;
    };
    if (!any) return rows;
    const out = try a.alloc([]const Value, rows.len);
    for (rows, out) |row, *o| {
        const copy = try a.dupe(Value, row);
        for ([_][]const usize{ s.strata, s.clusters }) |list| for (list) |c| {
            const spec = effectiveFormat(s, c) orelse continue;
            if (isMissing(row[c])) continue;
            const text = std.mem.trim(u8, try format.apply(a, row[c], spec), " ");
            if (s.truncate and text.len > 16) return gap(cx, 0, "TRUNCATE with a formatted STRATA or CLUSTER value longer than 16 characters is not implemented", .{});
            copy[c] = .{ .str = text };
        };
        o.* = copy;
    }
    return out;
}

/// Per-stratum values of a RATE= or TOTAL= secondary data set (`_RATE_`
/// converted to a proportion). Without STRATA a one-observation data set
/// applies to the whole sample (SAS-verified for TOTAL=).
fn secondaryValues(cx: proc.ProcCtx, s: Spec, sd: *Dataset, comptime var_name: []const u8, reps: []const usize, rows: []const []const Value, n_strata: usize, by_rep: ?[]const Value) diag.Error![]f64 {
    const a = cx.arena;
    const ds = s.input.ds;
    const is_rate = comptime std.mem.eql(u8, var_name, "_rate_");
    const opt = if (is_rate) "RATE" else "TOTAL";
    const col = sd.indexOf(var_name) orelse return cx.diags.fail(error.ParseError, 0, "PROC SURVEYREG: the " ++ opt ++ "= data set {s} has no " ++ var_name ++ " variable", .{sd.name});
    if (sd.columns.items[col].type != .num) return cx.diags.fail(error.ParseError, 0, "PROC SURVEYREG: " ++ var_name ++ " must be numeric", .{});
    // With BY, the secondary data set must carry the BY variables and only
    // its observations of the current BY group count (SAS-verified, both the
    // ERROR text and the per-group values).
    var srows: []const []const Value = sd.rows.items;
    if (s.by_cols.len > 0) {
        const bym = try a.alloc(usize, s.by_cols.len);
        for (s.by_cols, bym) |c, *m| {
            const info = ds.columns.items[c];
            m.* = sd.indexOf(info.name) orelse std.math.maxInt(usize);
            if (m.* == std.math.maxInt(usize) or sd.columns.items[m.*].type != info.type)
                return cx.diags.fail(error.ParseError, 0, "Not all BY variables from data set {s} are present in data set {s}; or some BY variables have different attributes in these two data sets.", .{ try memberName(a, ds.name), try memberName(a, sd.name) });
        }
        var kept: std.ArrayList([]const Value) = .empty;
        for (sd.rows.items) |trow| {
            var same = true;
            for (s.by_cols, bym) |c, m| same = same and proc.cmpValue(by_rep.?[c], trow[m]) == .eq;
            if (same) try kept.append(a, trow);
        }
        if (kept.items.len == 0) return gap(cx, 0, opt ++ "= data set without observations for a BY group is not verified", .{});
        srows = kept.items;
    }
    const out = try a.alloc(f64, n_strata);
    if (s.strata.len == 0) {
        if (srows.len != 1) return gap(cx, 0, opt ++ "= data set with several observations and no STRATA statement is not verified", .{});
        out[0] = srows[0][col].num;
    } else {
        const match = try a.alloc(usize, s.strata.len);
        for (s.strata, match) |c, *m| {
            const nm = ds.columns.items[c].name;
            if (effectiveFormat(s, c) != null) return gap(cx, 0, opt ++ "= data set with formatted STRATA variables is not implemented", .{});
            m.* = sd.indexOf(nm) orelse return cx.diags.fail(error.ParseError, 0, "PROC SURVEYREG: the " ++ opt ++ "= data set {s} has no stratum variable {s}", .{ sd.name, nm });
            if (sd.columns.items[m.*].type != ds.columns.items[c].type) return cx.diags.fail(error.ParseError, 0, "PROC SURVEYREG: stratum variable {s} has different types in the " ++ opt ++ "= data set", .{nm});
        }
        for (reps, out) |row_ix, *slot| {
            var found: ?f64 = null;
            // The first observation of a stratum counts (p.10131).
            for (srows) |trow| {
                var same = true;
                for (s.strata, match) |c, m| same = same and proc.cmpValue(rows[row_ix][c], trow[m]) == .eq;
                if (same) {
                    found = trow[col].num;
                    break;
                }
            }
            slot.* = found orelse return cx.diags.fail(error.ParseError, 0, "PROC SURVEYREG: the " ++ opt ++ "= data set {s} has no value for a stratum of the input data", .{sd.name});
        }
    }
    if (is_rate) for (out) |*r| {
        if (std.math.isNan(r.*) or r.* < 0 or r.* > 100) return cx.diags.fail(error.ParseError, 0, "PROC SURVEYREG: _RATE_ values must be nonnegative proportions or percentages", .{});
        if (r.* == 0 or r.* == 1) return gap(cx, 0, "a sampling rate of 0 or 1 (100%) is not verified", .{});
        if (r.* > 1) r.* /= 100;
    };
    return out;
}

const ClassLevels = struct { names: []const []const u8, of_row: []const usize };

/// CLASS levels over the domain rows: formatted texts (width-less user VALUE
/// formats), ordered by ORDER= (SAS-verified: FORMATTED sorts formatted
/// texts and unformatted numbers by value, INTERNAL by internal value, DATA
/// by first appearance, FREQ by descending count).
fn classLevels(cx: proc.ProcCtx, s: Spec, c: usize, rows: []const []const Value, dom: []const bool, excluded: bool) diag.Error!ClassLevels {
    const a = cx.arena;
    const info = s.input.ds.columns.items[c];
    const spec = effectiveFormat(s, c);
    var right_aligned = false;
    if (spec) |text| {
        const ps = format.parseSpec(text);
        var user = false;
        for (format.userFormats()) |uf| if (eq(uf.name, ps.name) and uf.is_char == ps.is_char and !uf.is_picture) {
            user = true;
        };
        // SAS-verified families: VALUE formats with or without a width,
        // w.d / Fw.d, BESTw., DATEw., MONYYw. and $w. (levels are the
        // formatted texts; the untrimmed text orders them, so right-aligned
        // numbers sort by magnitude: `9 10 1.2 1.4` under BEST4.).
        const builtin = if (ps.is_char) ps.name.len == 0 else (ps.name.len == 0 or oneOf(ps.name, &.{ "f", "best", "date", "monyy" }));
        // ponytail: a spec without a name or width (`.2`) is what the shared
        // FORMAT-statement scan makes of `comma8.2` / `z8.2` (lexed as a name
        // and the number `.2`); never treat it as w.d.
        if (!user and ps.w == 0) return gap(cx, 0, "CLASS variable {s} with format {s} is not implemented", .{ info.name, text });
        if (!user and !builtin) return gap(cx, 0, "CLASS variable {s} with format {s} is not implemented (verified: VALUE, w.d, BEST, DATE, MONYY, $w. formats)", .{ info.name, text });
        if ((info.type != .num) != ps.is_char) return cx.diags.fail(error.ParseError, 0, "PROC SURVEYREG: format {s} does not match the type of variable {s}", .{ text, info.name });
        right_aligned = builtin and !ps.is_char;
    }
    // ORDER=DATA / FREQ over the used observations only (SAS-verified: a
    // level first seen in an excluded observation, counts without them).
    _ = excluded;
    const Lv = struct { text: []const u8, key: []const u8, rep: Value, first: usize, count: usize, distinct: bool };
    var levels: std.ArrayList(Lv) = .empty;
    const of_row = try a.alloc(usize, rows.len);
    for (rows, 0..) |row, k| {
        if (!dom[k]) {
            of_row[k] = std.math.maxInt(usize);
            continue;
        }
        const v = row[c];
        if (spec != null and isMissing(v)) return gap(cx, 0, "a formatted CLASS variable with missing levels under MISSING is not verified", .{});
        const key = if (spec) |f| std.mem.trimEnd(u8, try format.apply(a, v, f), " ") else "";
        const text = if (spec != null) std.mem.trim(u8, key, " ") else try levelText(a, v);
        var found: ?usize = null;
        for (levels.items, 0..) |l, li| {
            const same = if (spec == null and info.type == .num) proc.cmpValue(l.rep, v) == .eq else std.mem.eql(u8, l.text, text);
            if (same) {
                found = li;
                break;
            }
        }
        if (found) |li| {
            const l = &levels.items[li];
            l.count += 1;
            if (proc.cmpValue(v, l.rep) != .eq) l.distinct = true;
            if (proc.cmpValue(v, l.rep) == .lt) l.rep = v;
            of_row[k] = li;
        } else {
            of_row[k] = levels.items.len;
            try levels.append(a, .{ .text = text, .key = if (right_aligned) key else text, .rep = v, .first = k, .count = 1, .distinct = false });
        }
    }
    for (levels.items) |l| if (s.truncate and l.text.len > 16) return gap(cx, 0, "TRUNCATE with a CLASS level longer than 16 characters is not implemented", .{});
    if (s.order == .internal) for (levels.items) |l| if (l.distinct) return gap(cx, 0, "ORDER=INTERNAL with a format grouping several values is not verified", .{});
    const perm = try a.alloc(usize, levels.items.len);
    for (perm, 0..) |*q, k| q.* = k;
    const Ctx = struct {
        lv: []const Lv,
        order: Order,
        by_text: bool,
        fn less(self: @This(), x: usize, y: usize) bool {
            const p = self.lv[x];
            const q = self.lv[y];
            return switch (self.order) {
                .data => p.first < q.first,
                // Ties in the formatted order (SAS-verified).
                .freq => p.count > q.count or (p.count == q.count and (if (self.by_text) std.mem.order(u8, p.key, q.key) == .lt else proc.cmpValue(p.rep, q.rep) == .lt)),
                .internal => proc.cmpValue(p.rep, q.rep) == .lt,
                .formatted => if (self.by_text) std.mem.order(u8, p.key, q.key) == .lt else proc.cmpValue(p.rep, q.rep) == .lt,
            };
        }
    };
    std.mem.sort(usize, perm, Ctx{ .lv = levels.items, .order = s.order, .by_text = spec != null }, Ctx.less);
    const rank = try a.alloc(usize, perm.len);
    const names = try a.alloc([]const u8, perm.len);
    for (perm, 0..) |old, new| {
        rank[old] = new;
        names[new] = levels.items[old].text;
    }
    for (of_row) |*o| if (o.* != std.math.maxInt(usize)) {
        o.* = rank[o.*];
    };
    return .{ .names = names, .of_row = of_row };
}

pub fn run(cx: proc.ProcCtx, out: *Out, t: []const lex.Token) diag.Error!void {
    const s = try parse(cx, t);
    const ds = s.input.ds;
    if (s.by_cols.len == 0) {
        try analyze(cx, out, s, ds.rows.items, null);
        return defaultGraph(cx, s);
    }
    const groups = try by.checkedSlices(cx.arena, ds, s.by_cols, s.by_desc, s.notsorted, cx.diags);
    // Nothing is printed unless every BY group can be analysed.
    var body: Out = .empty;
    for (groups, 0..) |group, k| {
        if (k > 0) {
            try body.append(cx.arena, '\n');
            if (cx.listing_titles) |titles| try titles.emitTitles(cx.arena, &body);
        }
        try analyze(cx, &body, s, group.rows, group.rep.?);
    }
    try out.appendSlice(cx.arena, body.items);
    try defaultGraph(cx, s);
}

/// (S154 p. 10097): FitPlot is drawn by default when the
/// model has exactly one continuous regressor, with or without CLASS effects.
fn defaultGraph(cx: proc.ProcCtx, s: Spec) diag.Error!void {
    var first: ?usize = null;
    for (s.effects) |ci| {
        if (std.mem.indexOfScalar(usize, s.classes, ci) != null) continue;
        if (first != null and first.? != ci) return;
        first = ci;
    }
    if (first != null and !s.plots_none and cx.graphsOn()) try proc.missingDefaultGraphNamed(cx, 0, &.{"FitPlot"}, "PROC SURVEYREG: the default fit plot under ODS GRAPHICS ON is not implemented; use PLOTS=NONE or ODS GRAPHICS OFF", .{});
}

test "STAT-SURVEYREG-001 sweep generalized inverse zeroes an aliased column" {
    // X'X of columns 1, x, x (third aliased): [[3,6,6],[6,14,14],[6,14,14]].
    var m = [_]f64{ 3, 6, 6, 6, 14, 14, 6, 14, 14 };
    var al = [_]bool{ false, false, false };
    try sweepInverse(std.testing.allocator, &m, 3, &al);
    try std.testing.expect(!al[0] and !al[1] and al[2]);
    // Inverse of [[3,6],[6,14]] = [[14,-6],[-6,3]] / 6.
    try std.testing.expectApproxEqAbs(@as(f64, 14.0 / 6.0), m[0], 1e-12);
    try std.testing.expectApproxEqAbs(@as(f64, -1), m[1], 1e-12);
    try std.testing.expectApproxEqAbs(@as(f64, 0.5), m[4], 1e-12);
    for ([_]usize{ 2, 5, 6, 7, 8 }) |k| try std.testing.expectEqual(@as(f64, 0), m[k]);
}

test {
    _ = design;
}

/// Exit code (D-009) of one PROC SURVEYREG step over a small invented data
/// set, through the captured diagnostics reporter.
fn testRc(source: []const u8) !u8 {
    const Library = @import("../exec.zig").Library;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var lib = Library.init(a);
    const ds = try a.create(Dataset);
    ds.* = Dataset.init(a, "d");
    for ([_][]const u8{ "h", "c", "w", "x", "y" }) |nm| _ = try ds.addColumn(nm, .num);
    const rows = [_][5]f64{ .{ 1, 1, 2, 1, 3 }, .{ 1, 1, 2, 2, 5 }, .{ 1, 2, 3, 3, 4 }, .{ 1, 2, 3, 4, 7 }, .{ 2, 3, 1, 5, 9 }, .{ 2, 3, 1, 6, 6 }, .{ 2, 4, 2, 7, 8 }, .{ 2, 4, 2, 8, 12 } };
    for (rows) |r| try ds.appendRow(&.{ .{ .num = r[0] }, .{ .num = r[1] }, .{ .num = r[2] }, .{ .num = r[3] }, .{ .num = r[4] } });
    try lib.put("d", ds);
    diag.resetGap();
    defer diag.resetGap();
    var d = diag.Diagnostics.init(a);
    var out: Out = .empty;
    run(.{ .arena = a, .lib = &lib, .diags = &d }, &out, try lex.tokenize(a, source, &d)) catch |err| {
        try std.testing.expectEqual(error.ParseError, err);
        try std.testing.expectEqual(@as(usize, 0), out.items.len);
    };
    return diag.exitCode(diag.gapHit(), d.hasErrors());
}

test "STAT-SURVEYREG-001 PROC options: SAS syntax errors are rc 1, replication methods are gaps" {
    // SAS 9.4 rejects these with ERROR 22-322 (batched SAS run).
    for ([_][]const u8{
        "proc surveyreg data=d varmethod=taylor(reps=3); model y=x; run;",
        "proc surveyreg data=d nosparse; model y=x; run;",
        "proc surveyreg data=d df=5; model y=x; run;",
        "proc surveyreg data=d rate=(0.1 0.2); strata h; model y=x; run;",
        "proc surveyreg data=d total=(10 20); strata h; model y=x; run;",
        "proc surveyreg data=d order=bogus; model y=x; run;",
        "proc surveyreg data=d rate=nosuch; strata h; model y=x; run;",
    }) |src| {
        const rc = try testRc(src);
        std.testing.expectEqual(@as(u8, 1), rc) catch |e| {
            std.debug.print("expected rc 1: {s}\n", .{src});
            return e;
        };
    }
    for ([_][]const u8{
        "proc surveyreg data=d varmethod=brr; strata h; model y=x; run;",
        "proc surveyreg data=d varmethod=jk; model y=x; run;",
        "proc surveyreg data=d varmethod=bootstrap; model y=x; run;",
        "proc surveyreg data=d; repweights x y; model y=x; run;",
        "proc surveyreg data=d rate=1; model y=x; run;",
        "proc surveyreg data=d; strata h / nocollapse; model y=x; run;",
        "proc surveyreg data=d namelen=50; model y=x; run;",
    }) |src| {
        const rc = try testRc(src);
        std.testing.expectEqual(@as(u8, 2), rc) catch |e| {
            std.debug.print("expected rc 2: {s}\n", .{src});
            return e;
        };
    }
    try std.testing.expectEqual(@as(u8, 0), try testRc("proc surveyreg data=d varmethod=taylor truncate order=internal; strata h; strata h; cluster c; weight w; model y=x; run;"));
}

test "STAT-SURVEYREG-001 sampling rate and Data Summary number displays" {
    const a = std.testing.allocator;
    for ([_]struct { f64, []const u8 }{ .{ 0.0088, "0.88%" }, .{ 0.011, "1.10%" }, .{ 0.1, "10.0%" }, .{ 0.4, "40.0%" } }) |c| {
        const text = try rateText(a, c[0]);
        defer a.free(text);
        try std.testing.expectEqualStrings(c[1], text);
    }
    var arena = std.heap.ArenaAllocator.init(a);
    defer arena.deinit();
    try std.testing.expectEqualStrings("153.00000", (try summaryNumber(arena.allocator(), 153)).?);
    try std.testing.expectEqualStrings("4000.0", (try summaryNumber(arena.allocator(), 3999.9999999)).?);
    try std.testing.expectEqualStrings("36565.2", (try summaryNumber(arena.allocator(), 36565.2)).?);
    try std.testing.expectEqualStrings("2000.0", (try summaryNumber(arena.allocator(), 2000)).?);
    try std.testing.expectEqualStrings("1000.0", (try summaryNumber(arena.allocator(), 999.9999999)).?);
    try std.testing.expectEqualStrings("0.0015780", (try summaryNumber(arena.allocator(), 0.001578)).?);
    try std.testing.expectEqualStrings("0.01262", (try summaryNumber(arena.allocator(), 0.0126183333)).?);
    try std.testing.expectEqualStrings("67037034", (try summaryNumber(arena.allocator(), 67037034)).?);
    try std.testing.expectEqualStrings("3703703673", (try summaryNumber(arena.allocator(), 3703703673)).?);
    try std.testing.expectEqualStrings("-2500.0", (try summaryNumber(arena.allocator(), -2500)).?);
    try std.testing.expectEqualStrings("0", (try summaryNumber(arena.allocator(), 0)).?);
    try std.testing.expectEqualStrings("0.000484", (try fitNumber(arena.allocator(), 0.00048402)).?);
    try std.testing.expectEqualStrings("0.01585", (try fitNumber(arena.allocator(), 0.015851)).?);
    try std.testing.expectEqualStrings("0.1006", (try fitNumber(arena.allocator(), 0.10061)).?);
    try std.testing.expectEqualStrings("352.42", (try fitNumber(arena.allocator(), 352.4211)).?);
    try std.testing.expectEqualStrings("1.0000", (try fitNumber(arena.allocator(), 0.99999999)).?);
    try std.testing.expectEqualStrings("28.4605", (try fitNumber(arena.allocator(), 28.46049)).?);
    try std.testing.expectEqualStrings("28460", (try fitNumber(arena.allocator(), 28460.49)).?);
    try std.testing.expect((try fitNumber(arena.allocator(), 4.837e-6)) == null);
    try std.testing.expect((try fitNumber(arena.allocator(), 2.5e5)) == null);
    try std.testing.expect((try summaryNumber(arena.allocator(), 1.5e10)) == null);
    try std.testing.expect((try summaryNumber(arena.allocator(), 1.5e-5)) == null);
}
