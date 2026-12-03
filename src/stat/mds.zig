//! PROC MDS statements, roles and the metric LEVEL=ABSOLUTE path, SAS/STAT
//! 15.4 Chapter 81 (PROC MDS statement pp.6383-6393, BY pp.6393-6394, ID
//! p.6394, VAR p.6395, WEIGHT p.6395, Formulas pp.6395-6397, Missing Values
//! p.6400, Displayed Output pp.6401-6402).
//!
//! `parse` records every documented declaration and role; `run` validates
//! the model options and every BY group's matrix (SAS 9.4 message texts for
//! the documented invalid inputs), then stops with a D-009 gap (rc 2): the
//! iteration history is not printed because SAS's initial configuration is
//! not established for general data (STAT-MDS-002).
//!
//! `fit` / `history` hold the kernel proven on the SAS reference runs for
//! one matrix, LEVEL=ABSOLUTE, COEF=IDENTITY, DIMENSION=2, FIT=1, FORMULA=1,
//! SHAPE=TRIANGLE: classical (Torgerson) initial coordinates (equal to SAS
//! only on near-Euclidean data such as SASHELP.MILEAGES), one
//! Levenberg-Marquardt step (J'J + ridge*diag(J'J)) d = J'r, and the
//! listing text. Everything else documented (ORDINAL and the other levels,
//! COEF=DIAGONAL, several matrices, weights, missing data, output data sets,
//! the optional tables, the default plots under ODS GRAPHICS) is a loud gap.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const lex = @import("../lexer.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Value = @import("../value.zig").Value;
const by = @import("by_groups.zig");
const lists = @import("variable_lists.zig");
const princomp = @import("princomp.zig");
const A = std.mem.Allocator;
const eq = std.ascii.eqlIgnoreCase;
const Out = std.ArrayList(u8);

pub const Level = enum { absolute, ratio, interval, loginterval, ordinal };

pub const Spec = struct {
    ds: *Dataset,
    data_name: []const u8,
    level: ?Level = null,
    shape: ?[]const u8 = null,
    condition: ?[]const u8 = null,
    coef: ?[]const u8 = null,
    dims: ?[]const f64 = null,
    formula: ?f64 = null,
    fit: ?f64 = null,
    gconverge: f64 = 0.01,
    maxiter: f64 = 100,
    over: f64 = 1,
    ridge: f64 = 1e-4,
    mincrit: f64 = 1e-6,
    epsilon: f64 = 1e-12,
    singular: f64 = 1e-8,
    nophist: bool = false,
    plots_none: bool = false,
    vars: []const usize = &.{},
    var_given: bool = false,
    weights: []const usize = &.{},
    id: ?usize = null,
    by_cols: []const usize = &.{},
    by_desc: []const bool = &.{},
    notsorted: bool = false,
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
    return cx.diags.fail(error.ParseError, lineOf(t, i), "PROC MDS: invalid statement or token {s}", .{if (i < t.len) t[i].text else "<end>"});
}
fn user(cx: proc.ProcCtx, line: usize, comptime text: []const u8, args: anytype) diag.Error {
    return cx.diags.fail(error.ParseError, line, "PROC MDS: " ++ text, args);
}
fn gap(cx: proc.ProcCtx, line: usize, comptime text: []const u8, args: anytype) diag.Error {
    return proc.failGap(cx.diags, line, "PROC MDS: " ++ text, args);
}
fn anyOf(word: []const u8, names: []const []const u8) bool {
    for (names) |n| if (eq(word, n)) return true;
    return false;
}

/// Documented PROC MDS options (Table 81.2) that are not implemented.
const unimplemented = [_][]const u8{
    "alternate", "alt",      "cutoff",    "inav",     "initial",   "in",       "mconverge", "mconv",
    "negative",  "nonorm",   "noulb",     "random",   "similar",   "sim",      "untie",     "ocoef",
    "oconfig",   "ocrit",    "oiter",     "outiter",  "otrans",    "out",      "outfit",    "outres",
    "decimals",  "dec",      "pcoef",     "pconfig",  "pdata",     "pfinal",   "pfit",      "pfitrow",
    "pinavdata", "pineigval", "pineigvec", "pinin",   "pinit",     "piter",    "ptrans",
};

fn dsName(a: A, cx: proc.ProcCtx, t: []const lex.Token, i: *usize) diag.Error![]const u8 {
    if (!at(t, i.*, .name)) return invalid(cx, t, i.*);
    var name = t[i.*].text;
    i.* += 1;
    if (at(t, i.*, .dot)) {
        if (!at(t, i.* + 1, .name)) return invalid(cx, t, i.* + 1);
        name = try std.fmt.allocPrint(a, "{s}.{s}", .{ name, t[i.* + 1].text });
        i.* += 2;
    }
    return name;
}

fn number(cx: proc.ProcCtx, t: []const lex.Token, i: usize) diag.Error!f64 {
    var k = i;
    var sign: f64 = 1;
    if (at(t, k, .minus)) {
        sign = -1;
        k += 1;
    }
    if (!at(t, k, .number)) return invalid(cx, t, k);
    return sign * (std.fmt.parseFloat(f64, t[k].text) catch return invalid(cx, t, k));
}
fn numberLen(t: []const lex.Token, i: usize) usize {
    return if (at(t, i, .minus)) 2 else 1;
}

fn keyword(cx: proc.ProcCtx, t: []const lex.Token, i: usize, groups: []const []const []const u8, canon: []const []const u8) diag.Error![]const u8 {
    if (!at(t, i, .name)) return invalid(cx, t, i);
    for (groups, canon) |g, c| if (anyOf(t[i].text, g)) return c;
    return invalid(cx, t, i);
}

pub fn parse(cx: proc.ProcCtx, t: []const lex.Token) diag.Error!Spec {
    const a = cx.arena;
    var data: ?[]const u8 = null;
    var s: Spec = .{ .ds = undefined, .data_name = "" };
    var i: usize = 2;
    const l0 = lineOf(t, 0);
    while (i < t.len and !at(t, i, .semicolon) and !at(t, i, .eof)) {
        if (!at(t, i, .name)) return invalid(cx, t, i);
        const word = t[i].text;
        const line = t[i].line;
        const valued = at(t, i + 1, .eq);
        if (eq(word, "data") and valued) {
            if (data != null) return user(cx, line, "DATA= is specified more than once", .{});
            i += 2;
            data = try dsName(a, cx, t, &i);
            if (at(t, i, .lparen)) {
                // Data set options are applied by procInput below.
                var depth: usize = 0;
                while (i < t.len and !at(t, i, .eof)) : (i += 1) {
                    if (at(t, i, .lparen)) depth += 1;
                    if (at(t, i, .rparen)) {
                        depth -= 1;
                        if (depth == 0) break;
                    }
                }
                if (!at(t, i, .rparen)) return invalid(cx, t, i);
                i += 1;
            }
        } else if (eq(word, "level") and valued) {
            const c = try keyword(cx, t, i + 2, &.{ &.{ "absolute", "abs", "a" }, &.{ "ratio", "rat", "r" }, &.{ "interval", "int", "i" }, &.{ "loginterval", "log", "l" }, &.{ "ordinal", "ord", "o" } }, &.{ "absolute", "ratio", "interval", "loginterval", "ordinal" });
            s.level = std.meta.stringToEnum(Level, c).?;
            i += 3;
        } else if (eq(word, "shape") and valued) {
            s.shape = try keyword(cx, t, i + 2, &.{ &.{ "triangular", "triangle", "tri", "t" }, &.{ "square", "squ", "s" } }, &.{ "TRIANGLE", "SQUARE" });
            i += 3;
        } else if ((eq(word, "condition") or eq(word, "cond")) and valued) {
            s.condition = try keyword(cx, t, i + 2, &.{ &.{ "un", "u" }, &.{ "matrix", "mat", "m", "subject", "sub", "s" }, &.{ "row", "r" } }, &.{ "UN", "MATRIX", "ROW" });
            i += 3;
        } else if (eq(word, "coef") and valued) {
            s.coef = try keyword(cx, t, i + 2, &.{ &.{ "identity", "iden", "i" }, &.{ "diagonal", "diag", "d" } }, &.{ "IDENTITY", "DIAGONAL" });
            i += 3;
        } else if (anyOf(word, &.{ "dimension", "dimens", "dim" }) and valued) {
            i += 2;
            const lo = try number(cx, t, i);
            i += numberLen(t, i);
            if (kw(t, i, "to")) return gap(cx, line, "a DIMENSION=n TO m list is not implemented", .{});
            if (lo != @floor(lo) or lo < 1) return user(cx, line, "DIMENSION= must be a positive integer", .{});
            const d = try a.alloc(f64, 1);
            d[0] = lo;
            s.dims = d;
        } else if ((eq(word, "formula") or eq(word, "for")) and valued) {
            if (at(t, i + 2, .number)) {
                s.formula = try number(cx, t, i + 2);
                if (s.formula.? != 0 and s.formula.? != 1 and s.formula.? != 2) return user(cx, line, "FORMULA= must be 0, 1 or 2", .{});
            } else {
                const c = try keyword(cx, t, i + 2, &.{ &.{ "ols", "o" }, &.{ "uss", "u" }, &.{ "css", "c" } }, &.{ "0", "1", "2" });
                s.formula = std.fmt.parseFloat(f64, c) catch unreachable;
            }
            i += 3;
        } else if (eq(word, "fit") and valued) {
            if (at(t, i + 2, .number) or at(t, i + 2, .minus)) {
                s.fit = try number(cx, t, i + 2);
                i += 2 + numberLen(t, i + 2);
            } else {
                const c = try keyword(cx, t, i + 2, &.{ &.{ "distance", "dis", "d" }, &.{ "squared", "squ", "s" }, &.{ "log", "l" } }, &.{ "1", "2", "0" });
                s.fit = std.fmt.parseFloat(f64, c) catch unreachable;
                i += 3;
            }
        } else if (anyOf(word, &.{ "converge", "conv", "gconverge", "gconv" }) and valued) {
            const p = try number(cx, t, i + 2);
            if (!(p >= 0 and p <= 1)) return user(cx, line, "{s}= must be between 0 and 1", .{try std.ascii.allocUpperString(a, word)});
            // CONVERGE= also sets MCONVERGE=, used only by LEVEL=ORDINAL.
            s.gconverge = p;
            i += 2 + numberLen(t, i + 2);
        } else if ((eq(word, "maxiter") or eq(word, "iter")) and valued) {
            const n = try number(cx, t, i + 2);
            if (n != @floor(n) or n < 0) return user(cx, line, "MAXITER= must be a nonnegative integer", .{});
            s.maxiter = n;
            i += 2 + numberLen(t, i + 2);
        } else if (eq(word, "over") and valued) {
            const n = try number(cx, t, i + 2);
            if (!(n >= 1)) return user(cx, line, "OVER= must be at least 1", .{});
            s.over = n;
            i += 2 + numberLen(t, i + 2);
        } else if (eq(word, "ridge") and valued) {
            const n = try number(cx, t, i + 2);
            if (!(n >= 0)) return user(cx, line, "RIDGE= must be nonnegative", .{});
            s.ridge = n;
            i += 2 + numberLen(t, i + 2);
        } else if ((eq(word, "mincrit") or eq(word, "critmin")) and valued) {
            const n = try number(cx, t, i + 2);
            if (!(n >= 0)) return user(cx, line, "MINCRIT= must be nonnegative", .{});
            s.mincrit = n;
            i += 2 + numberLen(t, i + 2);
        } else if ((eq(word, "epsilon") or eq(word, "eps")) and valued) {
            const n = try number(cx, t, i + 2);
            if (!(n > 0 and n < 1)) return user(cx, line, "EPSILON= must be between 0 and 1", .{});
            s.epsilon = n;
            i += 2 + numberLen(t, i + 2);
        } else if (eq(word, "singular") and valued) {
            const n = try number(cx, t, i + 2);
            if (!(n >= 0 and n <= 1)) return user(cx, line, "SINGULAR= must be between 0 and 1", .{});
            s.singular = n;
            i += 2 + numberLen(t, i + 2);
        } else if (anyOf(word, &.{ "nophist", "noprint", "nop" })) {
            s.nophist = true;
            i += 1;
        } else if (eq(word, "plots") or eq(word, "plot")) {
            // PLOTS=NONE is the only plot request with a verified effect: no plots.
            if (valued and kw(t, i + 2, "none") and (at(t, i + 3, .semicolon) or at(t, i + 3, .name))) {
                s.plots_none = true;
                i += 3;
            } else return gap(cx, line, "PLOTS= requests other than PLOTS=NONE are not implemented (STAT-MDS-008)", .{});
        } else {
            for (unimplemented) |u| if (eq(word, u))
                return gap(cx, line, "the {s} option is not implemented (STAT-MDS-002..007)", .{try std.ascii.allocUpperString(a, word)});
            return invalid(cx, t, i);
        }
    }
    if (!at(t, i, .semicolon)) return invalid(cx, t, i);
    const raw = if (data) |name|
        cx.lib.find(name) orelse return user(cx, l0, "input data set {s} not found", .{name})
    else
        proc.lastDataset(cx.lib) orelse return user(cx, l0, "there is no default input data set (_LAST_ is _NULL_)", .{});
    s.data_name = try qualified(a, data orelse raw.name);
    s.ds = try proc.procInput(a, raw, t, cx.diags);

    var bys: by.Statements = .{};
    var by_seen = false;
    var weight_line: usize = 0;
    i += 1;
    while (i < t.len and !at(t, i, .eof)) {
        if (at(t, i, .semicolon)) {
            i += 1;
            continue;
        }
        var end = i;
        while (end < t.len and !at(t, end, .semicolon) and !at(t, end, .eof)) end += 1;
        if (!at(t, end, .semicolon)) return invalid(cx, t, i);
        if (kw(t, i, "var") or kw(t, i, "weight")) {
            const is_var = kw(t, i, "var");
            if (if (is_var) s.var_given else s.weights.len > 0) return gap(cx, t[i].line, "more than one {s} statement is not verified", .{if (is_var) @as([]const u8, "VAR") else "WEIGHT"});
            if (end == i + 1) return invalid(cx, t, end);
            if (!is_var) weight_line = t[i].line;
            var cols: std.ArrayList(usize) = .empty;
            var j = i + 1;
            while (j < end) {
                const line = t[j].line;
                const names = try lists.next(a, s.ds, t[0..end], &j, cx.diags);
                for (names) |n| {
                    const c = s.ds.indexOf(n) orelse return cx.diags.fail(error.ParseError, line, "Variable {s} not found.", .{try std.ascii.allocUpperString(a, n)});
                    if (s.ds.columns.items[c].type != .num) return cx.diags.fail(error.ParseError, line, "Variable {s} in list does not match type prescribed for this list.", .{s.ds.columns.items[c].name});
                    try cols.append(a, c);
                }
            }
            if (is_var) {
                s.var_given = true;
                s.vars = cols.items;
            } else s.weights = cols.items;
        } else if (kw(t, i, "id") or kw(t, i, "object") or kw(t, i, "obj")) {
            if (end != i + 2 or !at(t, i + 1, .name)) return user(cx, t[i].line, "the ID statement takes exactly one variable", .{});
            if (s.id != null) return gap(cx, t[i].line, "more than one ID statement is not verified", .{});
            s.id = s.ds.indexOf(t[i + 1].text) orelse return cx.diags.fail(error.ParseError, t[i + 1].line, "Variable {s} not found.", .{try std.ascii.allocUpperString(a, t[i + 1].text)});
        } else if (kw(t, i, "by")) {
            // "If you specify more than one BY statement, only the last one
            // specified is used" (p.6393).
            by_seen = true;
            bys = .{};
            var j = i;
            try bys.read(a, t, &j);
        } else if (kw(t, i, "matrix") or kw(t, i, "mat") or kw(t, i, "subject") or kw(t, i, "sub") or kw(t, i, "invar")) {
            return gap(cx, t[i].line, "the {s} statement is not implemented (STAT-MDS-003)", .{try std.ascii.allocUpperString(a, t[i].text)});
        } else if (kw(t, i, "run") or kw(t, i, "quit") or kw(t, i, "where")) {
            // Step boundaries; WHERE is applied by procInput.
        } else if (kw(t, i, "format") or kw(t, i, "label") or kw(t, i, "attrib") or kw(t, i, "freq")) {
            return gap(cx, t[i].line, "the {s} statement is not implemented", .{try std.ascii.allocUpperString(a, t[i].text)});
        } else return invalid(cx, t, i);
        i = end + 1;
    }
    if (by_seen) {
        const resolved = try bys.resolve(a, s.ds, cx.diags);
        const cols = try a.alloc(usize, resolved.names.len);
        for (resolved.names, cols) |n, *c| c.* = s.ds.indexOf(n).?;
        s.by_cols = cols;
        s.by_desc = resolved.desc;
        s.notsorted = resolved.notsorted;
    }
    const cols = s.ds.columns.items;
    if (!s.var_given) {
        // "If the VAR statement is omitted, all numeric variables that are
        // not specified in another statement are used" (p.6395).
        var vs: std.ArrayList(usize) = .empty;
        for (cols, 0..) |c, k| {
            if (c.type != .num) continue;
            if (std.mem.indexOfScalar(usize, s.by_cols, k) != null) continue;
            if (std.mem.indexOfScalar(usize, s.weights, k) != null) continue;
            if (s.id == k) continue;
            try vs.append(a, k);
        }
        s.vars = vs.items;
    }
    if (s.vars.len == 0) return user(cx, l0, "there are no numeric VAR variables", .{});
    // "The number of WEIGHT variables must be the same as the number of VAR
    // variables" (p.6395).
    if (s.weights.len > 0 and s.weights.len != s.vars.len)
        return cx.diags.fail(error.ParseError, weight_line, "The number of WEIGHT variables ({d}) must equal the number of VAR variables ({d}).", .{ s.weights.len, s.vars.len });
    return s;
}

fn qualified(a: A, name: []const u8) ![]const u8 {
    const up = try std.ascii.allocUpperString(a, name);
    return if (std.mem.indexOfScalar(u8, name, '.') == null) try std.fmt.allocPrint(a, "WORK.{s}", .{up}) else up;
}

/// Model checks that do not depend on the data: what is not the proven path
/// is a gap (or a documented user error).
pub fn checkModel(cx: proc.ProcCtx, s: Spec) diag.Error!void {
    const level = s.level orelse return gap(cx, 0, "the default LEVEL=ORDINAL (nonmetric) fit is not implemented (STAT-MDS-002); only LEVEL=ABSOLUTE is", .{});
    if (level != .absolute) return gap(cx, 0, "LEVEL={s} is not implemented (STAT-MDS-002); only LEVEL=ABSOLUTE is", .{try std.ascii.allocUpperString(cx.arena, @tagName(level))});
    if (s.coef) |c| if (!eq(c, "IDENTITY")) return gap(cx, 0, "COEF=DIAGONAL is not implemented (STAT-MDS-002)", .{});
    if (s.condition) |c| if (!eq(c, "MATRIX")) return gap(cx, 0, "CONDITION={s} is not implemented (STAT-MDS-002)", .{c});
    if (s.shape) |c| if (!eq(c, "TRIANGLE")) return gap(cx, 0, "SHAPE=SQUARE is not implemented (STAT-MDS-002)", .{});
    if (s.fit) |f| if (f != 1) return gap(cx, 0, "FIT={d} is not implemented (STAT-MDS-002); only FIT=1 is", .{f});
    if (s.formula) |f| if (f != 1) return gap(cx, 0, "FORMULA={d} is not implemented (STAT-MDS-002); only FORMULA=1 is", .{f});
    if (s.dims) |d| if (d[0] != 2) return gap(cx, 0, "DIMENSION={d} is not verified (STAT-MDS-002); only DIMENSION=2 is", .{d[0]});
    if (s.over != 1) return gap(cx, 0, "OVER= other than 1 is not implemented (STAT-MDS-002)", .{});
    if (s.ridge == 0) return gap(cx, 0, "RIDGE=0 (Gauss-Newton steps) is not implemented (STAT-MDS-002)", .{});
    if (s.maxiter == 0) return gap(cx, 0, "MAXITER=0 is not verified (STAT-MDS-002)", .{});
    if (s.weights.len > 0) return gap(cx, 0, "the WEIGHT statement is not implemented: SAS also weights the initial configuration by a rule that is not established (STAT-MDS-002)", .{});
    if (!s.plots_none and cx.graphsOn())
        try proc.missingDefaultGraph(cx.diags, 0, "PROC MDS: the default fit and configuration plots under ODS GRAPHICS are not implemented (STAT-MDS-008); use ODS GRAPHICS OFF or PLOTS=NONE", .{});
}

pub const Step = struct { crit: f64, change: ?f64, measure: f64, measure_alt: ?f64 = null };

pub const Fit = struct {
    initial: Step,
    lm: Step,
};

pub const FitError = error{ OutOfMemory, Degenerate };

/// Symmetric dissimilarities (n*n, NaN = missing) -> the iteration history
/// rows of the proven LEVEL=ABSOLUTE, FIT=1, FORMULA=1, two-dimensional path.
pub fn fit(a: A, o: []const f64, n: usize, dim: usize, ridge: f64, epsilon: f64, singular: f64) FitError!Fit {
    // Classical scaling: B = -1/2 J D^2 J, top `dim` eigenpairs.
    const b = try a.alloc(f64, n * n);
    const rm = try a.alloc(f64, n);
    var gm: f64 = 0;
    for (0..n) |i| {
        var sum: f64 = 0;
        for (0..n) |j| sum += o[i * n + j] * o[i * n + j];
        rm[i] = sum / @as(f64, @floatFromInt(n));
        gm += rm[i];
    }
    gm /= @as(f64, @floatFromInt(n));
    for (0..n) |i| for (0..n) |j| {
        b[i * n + j] = -0.5 * (o[i * n + j] * o[i * n + j] - rm[i] - rm[j] + gm);
    };
    const e = try princomp.eigenSym(a, b, n);
    const x = try a.alloc(f64, n * dim);
    for (0..dim) |k| {
        if (!(e.values[k] > 0)) return error.Degenerate;
        const sc = @sqrt(e.values[k]);
        for (0..n) |i| x[i * dim + k] = e.vectors[i * n + k] * sc;
    }
    // EPSILON (p.6387): n times the mean squared distance of the initial
    // configuration is added to every squared distance.
    const npair = n * (n - 1) / 2;
    var msq: f64 = 0;
    for (0..n) |i| for (0..i) |j| {
        msq += sqdist(x, dim, i, j);
    };
    const eps = epsilon * msq / @as(f64, @floatFromInt(npair));
    var ss: f64 = 0;
    for (0..n) |i| for (0..i) |j| {
        ss += o[i * n + j] * o[i * n + j];
    };
    const s0 = try stats(a, o, n, x, dim, eps, ss, singular, ridge);
    // Levenberg-Marquardt: (J'J + ridge*diag(J'J)) d = J'r.
    const p = n * dim;
    const m = try a.dupe(f64, s0.jtj);
    for (0..p) |k| m[k * p + k] += ridge * s0.jtj[k * p + k];
    const d = try a.dupe(f64, s0.jtr);
    if (!solve(m, d, p)) return error.Degenerate;
    for (x, d) |*xi, di| xi.* += di;
    // After a successful step SAS lowers the ridge before the measure; the
    // reference runs fix it only to "ridge/10 or less" (RIDGE=0.001 run:
    // 0.005826 needs lambda <= 1e-4, not 1e-3). Both bounds are computed and
    // the caller gaps when they would print or decide differently.
    const s1 = try stats(a, o, n, x, dim, eps, ss, singular, ridge / 10);
    const s1z = try stats(a, o, n, x, dim, eps, ss, singular, 0);
    return .{
        .initial = .{ .crit = s0.crit, .change = null, .measure = s0.measure },
        .lm = .{ .crit = s1.crit, .change = s0.crit - s1.crit, .measure = s1.measure, .measure_alt = s1z.measure },
    };
}

fn sqdist(x: []const f64, dim: usize, i: usize, j: usize) f64 {
    var q: f64 = 0;
    for (0..dim) |k| {
        const df = x[i * dim + k] - x[j * dim + k];
        q += df * df;
    }
    return q;
}

const Stats = struct { crit: f64, measure: f64, jtj: []f64, jtr: []f64 };

/// Criterion sqrt(sum R^2 / sum O^2) over the lower triangle, the Jacobian
/// products of the standardized residuals, and the gradient convergence
/// measure, the uncorrected multiple correlation of J with r (p.6388) taken
/// through the ridged normal matrix as the SAS reference runs show it:
/// sqrt(r'J (J'J + lambda diag(J'J))^-1 J'r / r'r) (RIDGE=1E-4 and 1E-3
/// initial measures 0.8562 / 0.8559; the plain multiple correlation would
/// give 0.8562 for both). lambda = 0 uses the generalized inverse.
fn stats(a: A, o: []const f64, n: usize, x: []const f64, dim: usize, eps: f64, ss: f64, singular: f64, lambda: f64) !Stats {
    const p = n * dim;
    const jtj = try a.alloc(f64, p * p);
    const jtr = try a.alloc(f64, p);
    @memset(jtj, 0);
    @memset(jtr, 0);
    const w = 1 / @sqrt(ss);
    var rr: f64 = 0;
    const g = try a.alloc(f64, dim);
    for (0..n) |i| for (0..i) |j| {
        const dist = @sqrt(sqdist(x, dim, i, j) + eps);
        const r = w * (o[i * n + j] - dist);
        rr += r * r;
        for (0..dim) |k| g[k] = w * (x[i * dim + k] - x[j * dim + k]) / dist;
        // Row of J: +g at (i,k), -g at (j,k).
        for (0..dim) |k| {
            jtr[i * dim + k] += g[k] * r;
            jtr[j * dim + k] -= g[k] * r;
            for (0..dim) |l| {
                const v = g[k] * g[l];
                jtj[(i * dim + k) * p + i * dim + l] += v;
                jtj[(j * dim + k) * p + j * dim + l] += v;
                jtj[(i * dim + k) * p + j * dim + l] -= v;
                jtj[(j * dim + k) * p + i * dim + l] -= v;
            }
        }
    };
    // ponytail: the generalized inverse drops eigenvalues at or below
    // SINGULAR times the largest; the null space of J'J here is exactly the
    // translations and rotation (eigenvalues ~1e-16 relative), so the measure
    // does not depend on where in (1e-15, 1e-3) the cut falls.
    if (lambda > 0) {
        const mm = try a.dupe(f64, jtj);
        for (0..p) |k| mm[k * p + k] += lambda * jtj[k * p + k];
        const sol = try a.dupe(f64, jtr);
        if (!solve(mm, sol, p)) return error.Degenerate;
        var q: f64 = 0;
        for (sol, jtr) |u, v| q += u * v;
        return .{ .crit = @sqrt(rr), .measure = if (rr > 0) @sqrt(q / rr) else 0, .jtj = jtj, .jtr = jtr };
    }
    const e = try princomp.eigenSym(a, jtj, p);
    const top = e.values[0];
    var proj: f64 = 0;
    for (0..p) |k| {
        if (!(e.values[k] > singular * top)) continue;
        var tk: f64 = 0;
        for (0..p) |l| tk += e.vectors[l * p + k] * jtr[l];
        proj += tk * tk / e.values[k];
    }
    return .{ .crit = @sqrt(rr), .measure = if (rr > 0) @sqrt(proj / rr) else 0, .jtj = jtj, .jtr = jtr };
}

/// Gaussian elimination with partial pivoting; false when singular.
fn solve(m: []f64, b: []f64, p: usize) bool {
    for (0..p) |c| {
        var piv = c;
        for (c + 1..p) |r| if (@abs(m[r * p + c]) > @abs(m[piv * p + c])) {
            piv = r;
        };
        if (m[piv * p + c] == 0) return false;
        if (piv != c) {
            for (0..p) |k| std.mem.swap(f64, &m[c * p + k], &m[piv * p + k]);
            std.mem.swap(f64, &b[c], &b[piv]);
        }
        for (c + 1..p) |r| {
            const f = m[r * p + c] / m[c * p + c];
            if (f == 0) continue;
            for (c..p) |k| m[r * p + k] -= f * m[c * p + k];
            b[r] -= f * b[c];
        }
    }
    var r = p;
    while (r > 0) {
        r -= 1;
        var v = b[r];
        for (r + 1..p) |k| v -= m[r * p + k] * b[k];
        b[r] = v / m[r * p + r];
    }
    return true;
}

/// Iteration-history number text as the SAS 9.4 reference listings show it:
/// [0.01,1) four decimals, [0.0001,0.01) six, [0.00001,0.0001) seven, and
/// below that d.ddddE-n. Anything else is unverified (null).
pub fn histText(a: A, v: f64) !?[]const u8 {
    if (!(v > 0) or v >= 1) return null;
    const Band = struct { lo: f64, hi: f64, dec: usize };
    const bands = [_]Band{ .{ .lo = 0.01, .hi = 1, .dec = 4 }, .{ .lo = 0.0001, .hi = 0.01, .dec = 6 }, .{ .lo = 0.00001, .hi = 0.0001, .dec = 7 } };
    for (bands) |bd| if (v >= bd.lo and v < bd.hi) {
        const txt = try std.fmt.allocPrint(a, "{d:.[1]}", .{ v, bd.dec });
        const back = std.fmt.parseFloat(f64, txt) catch return null;
        // A value that rounds onto the band edge is not verified.
        if (back >= bd.hi or back < bd.lo) return null;
        return txt;
    };
    if (v < 1e-99) return null;
    var ex: i32 = @intFromFloat(@floor(std.math.log10(v)));
    var mant = v / std.math.pow(f64, 10, @floatFromInt(ex));
    mant = @round(mant * 10000) / 10000;
    if (mant >= 10) {
        mant /= 10;
        ex += 1;
    }
    if (ex >= -5) return null;
    return try std.fmt.allocPrint(a, "{d:.4}E{d}", .{ mant, ex });
}

fn header(a: A, out: *Out, s: Spec) !void {
    try out.print(a, "\nMultidimensional Scaling:  Data={s}.DATA\n", .{s.data_name});
    try out.appendSlice(a, "Shape=TRIANGLE Condition=MATRIX Level=ABSOLUTE\n");
    try out.appendSlice(a, "Coef=IDENTITY Dimension=2 Formula=1 Fit=1\n\n");
    try out.print(a, " Gconverge={d} Maxiter={d} Over={d} Ridge={d}\n\n\n", .{ s.gconverge, s.maxiter, s.over, s.ridge });
}

fn row(a: A, out: *Out, iter: usize, kind: []const u8, st: Step) !bool {
    const crit = (try histText(a, st.crit)) orelse return false;
    const change = if (st.change) |c| ((try histText(a, c)) orelse return false) else ".";
    const meas = (try histText(a, st.measure)) orelse return false;
    try out.print(a, "{d: >7}      {s: <7}{s: >14}{s: >13}{s: >15}\n", .{ iter, kind, crit, change, meas });
    return true;
}

/// Header-option values print with `{d}`; only plain decimal forms were
/// compared with SAS (0.01, 0.02, 0.0001, 0.001, 100, 50, 1).
fn headerValueOk(v: f64) bool {
    return v == 0 or (v >= 0.0001 and v < 1e7);
}

pub fn run(cx: proc.ProcCtx, out: *Out, t: []const lex.Token) diag.Error!void {
    const a = cx.arena;
    const s = try parse(cx, t);
    try checkModel(cx, s);
    for ([_]f64{ s.gconverge, s.maxiter, s.ridge }) |v| if (!headerValueOk(v))
        return gap(cx, 0, "the listing form of the header value {d} is not verified", .{v});
    if (s.ds.ds_type) |ty| if (!eq(ty, "data"))
        return gap(cx, 0, "an input data set of TYPE={s} is not verified", .{ty});
    const n = s.vars.len;
    if (n < 3) return gap(cx, 0, "fewer than three objects (DIMENSION=1 only) is not implemented", .{});
    if (s.ds.rows.items.len == 0) return gap(cx, 0, "an input data set with no observations is not verified", .{});
    const slices = try by.checkedSlices(a, s.ds, s.by_cols, s.by_desc, s.notsorted, cx.diags);

    // Compute every group before any listing text (fail loud, no partial page).
    var mats: std.ArrayList([]const f64) = .empty;
    for (slices) |slice| {
        const rows = slice.rows;
        if (rows.len != n) {
            // "Each matrix must have exactly the same number of observations
            // as the number of variables" (p.6386); SAS 9.4 message text.
            if (rows.len % n != 0)
                return cx.diags.fail(error.ParseError, 0, "The number of observations must be an exact multiple of the number of variables. There are {d} extra observation(s).", .{rows.len % n});
            return gap(cx, 0, "{d} data matrices in one BY group are not implemented (STAT-MDS-002); only one matrix is", .{rows.len / n});
        }
        const o = try a.alloc(f64, n * n);
        @memset(o, 0);
        for (0..n) |i| {
            const dv = rows[i][s.vars[i]].num;
            // Nonmissing diagonals that exceed the off-diagonals make SAS
            // treat the data as similarities (p.6386); only zero or missing
            // diagonals are proven dissimilarity input.
            if (!std.math.isNan(dv) and dv != 0) return gap(cx, 0, "a nonzero diagonal value (possible similarity data) is not implemented (STAT-MDS-002)", .{});
            for (0..i) |j| {
                const lo = rows[i][s.vars[j]].num;
                const hi = rows[j][s.vars[i]].num;
                // Both triangles present: SAS fits their average (p.6393) but
                // its initial configuration for unequal triangles is not
                // the classical scaling of that average (reference run:
                // initial 0.007412 vs 0.007810); equal triangles are proven.
                if (!std.math.isNan(lo) and !std.math.isNan(hi) and lo != hi)
                    return gap(cx, 0, "unequal upper and lower triangles are not implemented (initial configuration, STAT-MDS-002)", .{});
                const v = if (std.math.isNan(lo)) hi else lo;
                // Missing data: SAS estimates them for the initial
                // configuration from Rabinowitz bounds (p.6390); not established.
                if (std.math.isNan(v)) return gap(cx, 0, "missing dissimilarities are not implemented (initial estimation, STAT-MDS-002)", .{});
                // CUTOFF=0 makes negative data missing (p.6386).
                if (v < 0) return gap(cx, 0, "negative dissimilarities (missing under CUTOFF=0) are not implemented", .{});
                o[i * n + j] = v;
                o[j * n + i] = v;
            }
        }
        try mats.append(a, o);
    }
    // The fit is not reachable: on non-Euclidean data the SAS initial
    // configuration is not the classical scaling used by `fit` (reference
    // run, perturbed mileages: SAS initial criterion 0.0145, classical
    // 0.0160, best uniform rescale 0.0148), so no history is printed.
    // NOPHIST is gapped too: SAS still fits (and may fail) silently.
    _ = out;
    std.debug.assert(mats.items.len == slices.len);
    return gap(cx, 0, "the iteration history is not implemented: the SAS initial configuration is not established for general data (STAT-MDS-002)", .{});
}

/// Verdict of `history`: the rendered group, or why it is not verified.
pub const History = union(enum) { text: []const u8, gap: []const u8 };

/// The iteration history of one matrix on the proven path (initial row, one
/// Lev-Mar row, convergence line), or the reason it is not verified. Matches
/// the SAS 9.4 reference listings when `o` is a reference data set; kept for
/// STAT-MDS-002, which owns establishing the initial configuration.
pub fn history(a: A, s: Spec, o: []const f64, n: usize) !History {
    var bb: Out = .empty;
    const b = &bb;
    const f = fit(a, o, n, 2, s.ridge, s.epsilon, s.singular) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Degenerate => return .{ .gap = "a degenerate initial configuration is not implemented" },
    };
    // ponytail: a measure within 1e-8 relative of the criterion would make
    // the stopping decision depend on rounding (the measure carries ~1e-13
    // relative error from double-precision sums over at most n^2 terms).
    const close = struct {
        fn near(m: f64, c: f64) bool {
            return @abs(m - c) <= 1e-8 * c;
        }
    }.near;
    if (f.initial.crit <= s.mincrit or close(f.initial.measure, s.gconverge) or f.initial.measure < s.gconverge)
        return .{ .gap = "termination at the initial configuration is not verified" };
    if (!(f.lm.crit < f.initial.crit)) return .{ .gap = "a Levenberg-Marquardt step that does not reduce the criterion (ridge increase) is not implemented" };
    if (f.lm.crit <= s.mincrit) return .{ .gap = "termination by MINCRIT= is not verified" };
    if (close(f.lm.measure, s.gconverge) or close(f.lm.measure_alt.?, s.gconverge)) return .{ .gap = "a convergence measure this close to GCONVERGE= is not decided" };
    if ((f.lm.measure < s.gconverge) != (f.lm.measure_alt.? < s.gconverge))
        return .{ .gap = "the convergence decision depends on the post-step ridge, which is not established (STAT-MDS-002)" };
    {
        const t1 = try histText(a, f.lm.measure);
        const t2 = try histText(a, f.lm.measure_alt.?);
        if (t1 == null or t2 == null or !std.mem.eql(u8, t1.?, t2.?))
            return .{ .gap = "the printed convergence measure depends on the post-step ridge, which is not established (STAT-MDS-002)" };
    }
    if (f.lm.measure >= s.gconverge) {
        if (s.maxiter == 1) return .{ .gap = "termination by MAXITER= is not verified" };
        return .{ .gap = "iterations after the first Levenberg-Marquardt step are not implemented: the SAS ridge-update rule is not established (STAT-MDS-002)" };
    }
    try header(a, b, s);
    try b.appendSlice(a, "                          Badness-\n");
    try b.appendSlice(a, "                            of-Fit    Change in    Convergence\n");
    try b.appendSlice(a, "Iteration    Type        Criterion    Criterion        Measure\n");
    try b.appendSlice(a, "--------------------------------------------------------------\n");
    if (!try row(a, b, 0, "Initial", f.initial) or !try row(a, b, 1, "Lev-Mar", f.lm))
        return .{ .gap = "the listing form of an iteration-history value is not verified" };
    try b.appendSlice(a, "\n\nConvergence criterion is satisfied.                             \n");
    return .{ .text = bb.items };
}

test {
    _ = @import("mds_tests.zig");
}
