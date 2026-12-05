//! PROC GAMPL declarations, variable roles and observation selection,
//! SAS/STAT 15.4 Chapter 49 physical pp.3356-3362 (PROC GAMPL statement),
//! p.3363 (FREQ, ID), p.3374 (WEIGHT, Missing Values). STAT-GAMPL-001.
//!
//! Verified against a batched SAS 9.4 run of invented data
//! (recorded in gampl_tests.zig):
//!   - the option list of ERROR 22-322, the ALPHA= / NAMELEN= range messages,
//!     the FREQ/WEIGHT type and duplicate messages, "Only one MODEL statement
//!     can be specified.", "Invalid or missing MODEL statement." and BY as an
//!     invalid statement (ERROR 180-322: GAMPL has no BY statement, p.3344);
//!   - the selection counts: an observation is dropped for a missing
//!     response, PARAM() variable, frequency or weight, a frequency below 1
//!     (non-integer values truncated) or a weight <= 0;
//!   - the listing of a parametric normal model (MODEL y = PARAM(x...)):
//!     Performance / Data Access / Model Information / Number of Observations,
//!     the convergence line, Fit Statistics and Parameter Estimates;
//!   - an empty input, or one without usable observations, prints the two
//!     HP tables, then "ERROR: Invalid or missing data." (rc 1).
//!
//! The parametric normal-identity model is the closed-form weighted least
//! squares maximum likelihood fit (dispersion = weighted RSS / sum of
//! frequencies, p.3366 "Dispersion Parameter", SCALE=MLE default): SAS's
//! Newton-Raphson reaches the same optimum, so printed digits agree.
//! Everything else is a D-009 gap before any listing text: SPLINE() effects
//! and their estimation (STAT-GAMPL-002/004/005), CLASS and other MODEL forms
//! (STAT-GAMPL-003), other distributions and links, OUTPUT (STAT-GAMPL-008),
//! ITDETAILS (STAT-GAMPL-009), ODS graphics (STAT-GAMPL-010), PLIKEOPTIONS /
//! SMOOTHOPTIONS (STAT-GAMPL-005/006), explicit SINGCHOL=/SINGSWEEP=/
//! SINGULAR= and the clock seed of a run without SEED=.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const parser = @import("../parser.zig");
const lex = @import("../lexer.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Value = @import("../value.zig").Value;
const by = @import("by_groups.zig");
const hp = @import("hp_shared.zig");
const chiTail = @import("logistic_fit.zig").chiTail;
const A = std.mem.Allocator;
const eq = std.ascii.eqlIgnoreCase;
const Out = std.ArrayList(u8);

pub const Spec = struct {
    input: proc.ProcInput,
    data_name: []const u8,
    response: usize = 0,
    /// PARAM() main effects in statement order.
    effects: []const usize = &.{},
    frequency: ?usize = null,
    weight: ?usize = null,
    ids: []const usize = &.{},
    alpha: f64 = 0.05,
    namelen: f64 = 20,
    seed: ?f64 = null,
    noprint: bool = false,
    noclprint: bool = false,
    plots: bool = false,
    plots_none: bool = false,
    singchol: ?f64 = null,
    singsweep: ?f64 = null,
    singular: ?f64 = null,
    perf: hp.Performance = .{},
};

/// SAS 9.4 ERROR 22-322 text for an unknown PROC GAMPL option (batched run,
/// `order=data`).
const proc_options_expected = "Syntax error, expecting one of the following: ;, (, ALPHA, DATA, FMTLIBXML, ITDETAIL, ITDETAILS, NAMELEN, NOCLPRINT, NOPRINT, PLIKEOPTIONS, " ++
    "PLOTS, SEED, SINGCHOL, SINGSWEEP, SINGULAR, SMOOTHOPTIONS, XMLFORMAT.";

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
    return cx.diags.fail(error.ParseError, lineOf(t, i), "PROC GAMPL: invalid statement or token {s}", .{if (i < t.len) t[i].text else "<end>"});
}
fn gap(cx: proc.ProcCtx, line: usize, comptime text: []const u8, args: anytype) diag.Error {
    return proc.failGap(cx.diags, line, "PROC GAMPL: " ++ text, args);
}
fn oneOf(name: []const u8, list: []const []const u8) bool {
    for (list) |v| if (eq(name, v)) return true;
    return false;
}
fn column(cx: proc.ProcCtx, ds: *const Dataset, t: []const lex.Token, i: usize) diag.Error!usize {
    if (!at(t, i, .name)) return invalid(cx, t, i);
    return ds.indexOf(t[i].text) orelse cx.diags.fail(error.ParseError, t[i].line, "Variable {s} not found.", .{t[i].text});
}
fn numericColumn(cx: proc.ProcCtx, data_name: []const u8, ds: *const Dataset, t: []const lex.Token, i: usize, role: []const u8) diag.Error!usize {
    const c = try column(cx, ds, t, i);
    // SAS 9.4 message.
    if (ds.columns.items[c].type != .num) return cx.diags.fail(error.ParseError, t[i].line, "The variable '{s}' from data source {s}.DATA has been specified in the {s} statement but is not a numeric variable.", .{ t[i].text, data_name, role });
    return c;
}
fn number(cx: proc.ProcCtx, t: []const lex.Token, i: *usize) diag.Error!f64 {
    if (!at(t, i.* + 1, .eq)) return invalid(cx, t, i.* + 1);
    var j = i.* + 2;
    var sign: f64 = 1;
    if (at(t, j, .minus)) {
        sign = -1;
        j += 1;
    }
    if (!at(t, j, .number)) return invalid(cx, t, j);
    const x = std.fmt.parseFloat(f64, t[j].text) catch return invalid(cx, t, j);
    i.* = j + 1;
    return sign * x;
}
fn positive(cx: proc.ProcCtx, t: []const lex.Token, i: *usize) diag.Error!f64 {
    const line = lineOf(t, i.*);
    const word = try std.ascii.allocUpperString(cx.arena, t[i.*].text);
    const x = try number(cx, t, i);
    if (!(x > 0)) return cx.diags.fail(error.ParseError, line, "PROC GAMPL: {s}= must be positive", .{word});
    return x;
}

pub fn parse(cx: proc.ProcCtx, t: []const lex.Token) diag.Error!Spec {
    var name: ?[]const u8 = null;
    var qualified: ?usize = null;
    var s: Spec = .{ .input = undefined, .data_name = "" };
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
        } else if (eq(word, "alpha")) {
            const x = try number(cx, t, &i);
            // SAS 9.4 (batched run, ALPHA=2): the range message below.
            if (x < 0 or x > 1) return cx.diags.fail(error.ParseError, line, "The parameter value {d} is not within the required range of 0 and 1.", .{x});
            if (x == 0 or x == 1) return gap(cx, line, "ALPHA= at the boundary 0 or 1 is not verified", .{});
            s.alpha = x;
        } else if (eq(word, "namelen")) {
            const x = try number(cx, t, &i);
            // SAS 9.4 (batched run, NAMELEN=10).
            if (!(x >= 20 and x <= 128)) return cx.diags.fail(error.ParseError, line, "The parameter value {d} is not within the required range of 20 and 128.", .{x});
            s.namelen = @trunc(x);
        } else if (eq(word, "seed")) {
            const x = try number(cx, t, &i);
            if (x != @trunc(x) or x > 2147483647) return cx.diags.fail(error.ParseError, line, "PROC GAMPL: SEED= must be an integer not above 2**31-1", .{});
            // p.3347: a value <= 0 takes the seed from the clock.
            s.seed = if (x > 0) x else null;
        } else if (eq(word, "noprint")) {
            s.noprint = true;
            i += 1;
        } else if (eq(word, "noclprint")) {
            // Only affects the Class Level Information table (CLASS gaps).
            s.noclprint = true;
            if (at(t, i + 1, .eq)) _ = try number(cx, t, &i) else i += 1;
        } else if (oneOf(word, &.{ "itdetails", "itdetail" })) {
            return gap(cx, line, "ITDETAILS (Iteration History table, STAT-GAMPL-009) is not implemented", .{});
        } else if (oneOf(word, &.{ "plots", "plot" })) {
            // ponytail: PLOTS= only selects ODS graphs (STAT-GAMPL-010), which
            // never reach the listing; graphics themselves gap in `run`.
            s.plots = true;
            i += 1;
            if (at(t, i, .lparen)) i = proc.skipParen(t, i);
            if (at(t, i, .eq)) {
                i += 1;
                if (at(t, i, .name) and std.ascii.eqlIgnoreCase(t[i].text, "none")) s.plots_none = true;
                if (at(t, i, .lparen)) i = proc.skipParen(t, i) else {
                    if (!at(t, i, .name)) return invalid(cx, t, i);
                    i += 1;
                    if (at(t, i, .lparen)) i = proc.skipParen(t, i);
                }
            }
        } else if (oneOf(word, &.{ "plikeoptions", "smoothoptions" })) {
            return gap(cx, line, "{s} optimization parameters (STAT-GAMPL-005/006) are not implemented", .{word});
        } else if (eq(word, "singchol")) {
            s.singchol = try positive(cx, t, &i);
        } else if (eq(word, "singsweep")) {
            s.singsweep = try positive(cx, t, &i);
        } else if (eq(word, "singular")) {
            s.singular = try positive(cx, t, &i);
        } else if (eq(word, "fmtlibxml")) {
            return gap(cx, line, "FMTLIBXML= (formatted levels of the HP procedures) is not implemented", .{});
        } else if (eq(word, "xmlformat")) {
            // Accepted by SAS 9.4 (ERROR 22-322 list), not documented in Chapter 49.
            return gap(cx, line, "the undocumented option XMLFORMAT is not implemented", .{});
        } else return cx.diags.fail(error.ParseError, line, proc_options_expected, .{});
    }
    if (!at(t, i, .semicolon)) return invalid(cx, t, i);
    const raw = (if (name) |n| cx.lib.find(n) else proc.lastDataset(cx.lib)) orelse return cx.diags.fail(error.ParseError, 0, "PROC GAMPL: input dataset not found", .{});
    var folded: std.ArrayList(lex.Token) = .empty;
    if (qualified) |q| {
        try folded.appendSlice(cx.arena, t[0..q]);
        try folded.append(cx.arena, .{ .tag = .name, .text = name.?, .line = t[q].line });
        try folded.appendSlice(cx.arena, t[q + 3 ..]);
    }
    s.input = try proc.procInputObs(cx.arena, raw, if (qualified != null) folded.items else t, cx.diags);
    const ds = s.input.ds;
    const upper = try std.ascii.allocUpperString(cx.arena, name orelse raw.name);
    s.data_name = if (std.mem.indexOfScalar(u8, upper, '.') == null) try std.fmt.allocPrint(cx.arena, "WORK.{s}", .{upper}) else upper;

    var model_seen = false;
    var model_twice = false;
    var freq_twice = false;
    var weight_twice = false;
    var ids: std.ArrayList(usize) = .empty;
    i += 1;
    while (i < t.len and !at(t, i, .eof)) {
        if (at(t, i, .semicolon)) {
            i += 1;
            continue;
        }
        var end = i;
        while (end < t.len and !at(t, end, .semicolon) and !at(t, end, .eof)) end += 1;
        if (!at(t, end, .semicolon)) return invalid(cx, t, i);
        const line = t[i].line;
        if (kw(t, i, "model")) {
            if (model_seen) model_twice = true else try parseModel(cx, ds, t, i + 1, end, &s);
            model_seen = true;
        } else if (kw(t, i, "freq")) {
            if (end != i + 2) return invalid(cx, t, i + 2);
            const c = try numericColumn(cx, s.data_name, ds, t, i + 1, "FREQ");
            if (s.frequency != null) freq_twice = true else s.frequency = c;
        } else if (kw(t, i, "weight")) {
            if (end != i + 2) return invalid(cx, t, i + 2);
            const c = try numericColumn(cx, s.data_name, ds, t, i + 1, "WEIGHT");
            if (s.weight != null) weight_twice = true else s.weight = c;
        } else if (kw(t, i, "id")) {
            // p.3363: ID variables only feed OUTPUT OUT= (STAT-GAMPL-008).
            if (i + 1 == end) return invalid(cx, t, end);
            for (i + 1..end) |j| try ids.append(cx.arena, try column(cx, ds, t, j));
        } else if (kw(t, i, "performance")) {
            try hp.parsePerformance(cx.diags, "GAMPL", t, i, end, &s.perf);
        } else if (kw(t, i, "class")) {
            return gap(cx, line, "CLASS statement (STAT-GAMPL-003) is not implemented", .{});
        } else if (kw(t, i, "output")) {
            return gap(cx, line, "OUTPUT statement (STAT-GAMPL-008) is not implemented", .{});
        } else if (kw(t, i, "where")) {
            // procInputObs applied it.
        } else if (at(t, i, .name) and !kw(t, i, "x") and !kw(t, i, "by") and parser.isMidStepSkippable(t[i].text)) {
            try parser.noteUnexecuted(cx.diags, t[i..end]);
        } else {
            // SAS 9.4 (batched run): BY, like any statement GAMPL does not
            // have (p.3344), is ERROR 180-322 and stops the step.
            try cx.diags.numberedError("180-322", "Statement is not valid or it is used out of proper order.");
            return error.ParseError;
        }
        i = end + 1;
    }
    s.ids = ids.items;
    // SAS 9.4 (batched run): `freq f; freq x; weight f; weight x;` logs the
    // WEIGHT message, then the FREQ message, and stops the step.
    if (weight_twice and freq_twice) try cx.diags.report(.err, 0, "Only one WEIGHT statement can be specified.", .{});
    if (freq_twice) return cx.diags.fail(error.ParseError, 0, "Only one FREQ statement can be specified.", .{});
    if (weight_twice) return cx.diags.fail(error.ParseError, 0, "Only one WEIGHT statement can be specified.", .{});
    if (model_twice) return cx.diags.fail(error.ParseError, 0, "Only one MODEL statement can be specified.", .{});
    if (!model_seen) return cx.diags.fail(error.ParseError, 0, "Invalid or missing MODEL statement.", .{});
    return s;
}

/// MODEL response = <PARAM(variables)>... </ DIST=NORMAL LINK=IDENTITY>;
/// Every other form belongs to STAT-GAMPL-002/003/004 and gaps.
fn parseModel(cx: proc.ProcCtx, ds: *const Dataset, t: []const lex.Token, start: usize, end: usize, s: *Spec) diag.Error!void {
    var i = start;
    const r = try column(cx, ds, t, i);
    if (ds.columns.items[r].type != .num) return gap(cx, t[i].line, "a character (binary) response (STAT-GAMPL-003) is not implemented", .{});
    s.response = r;
    i += 1;
    if (at(t, i, .slash)) return gap(cx, t[i].line, "the events/trials response (STAT-GAMPL-003) is not implemented", .{});
    if (at(t, i, .lparen)) return gap(cx, t[i].line, "MODEL response options (STAT-GAMPL-003) are not implemented", .{});
    if (!at(t, i, .eq)) return invalid(cx, t, i);
    i += 1;
    var effects: std.ArrayList(usize) = .empty;
    while (i < end and !at(t, i, .slash)) {
        if (kw(t, i, "spline")) return gap(cx, t[i].line, "SPLINE() effects and their penalized likelihood estimation (STAT-GAMPL-002/004) are not implemented", .{});
        if (!kw(t, i, "param") or !at(t, i + 1, .lparen)) return gap(cx, t[i].line, "this MODEL effect form (STAT-GAMPL-003) is not implemented", .{});
        const close = proc.skipParen(t, i + 1) - 1;
        var j = i + 2;
        while (j < close) : (j += 1) {
            if (!at(t, j, .name) or (j + 1 < close and !at(t, j + 1, .name))) return gap(cx, t[j].line, "PARAM() effects other than continuous main effects (STAT-GAMPL-003) are not implemented", .{});
            const c = try column(cx, ds, t, j);
            if (ds.columns.items[c].type != .num) return gap(cx, t[j].line, "a character PARAM() variable without CLASS (STAT-GAMPL-003) is not implemented", .{});
            if (c == s.response or std.mem.indexOfScalar(usize, effects.items, c) != null) return gap(cx, t[j].line, "a repeated MODEL effect is not verified", .{});
            try effects.append(cx.arena, c);
        }
        i = close + 1;
    }
    s.effects = effects.items;
    if (at(t, i, .slash)) {
        i += 1;
        while (i < end) {
            if (!at(t, i, .name)) return invalid(cx, t, i);
            const w = t[i].text;
            const v = if (at(t, i + 1, .eq) and at(t, i + 2, .name)) t[i + 2].text else "";
            if (oneOf(w, &.{ "distribution", "dist" }) and oneOf(v, &.{ "normal", "gaussian" })) {
                i += 3;
            } else if (eq(w, "link") and oneOf(v, &.{ "identity", "id" })) {
                i += 3;
            } else return gap(cx, t[i].line, "MODEL option {s} (STAT-GAMPL-003/004/005/006) is not implemented", .{w});
        }
    }
}

pub const Selection = struct {
    read: usize = 0,
    used: usize = 0,
    freq_read: f64 = 0,
    freq_used: f64 = 0,
    rows: []const usize = &.{},
    /// Frequency (truncated) of each used row.
    freqs: []const f64 = &.{},
    weights: []const f64 = &.{},
};

fn isMissing(v: Value) bool {
    return switch (v) {
        .num => |x| !std.math.isFinite(x),
        .str => |text| std.mem.trim(u8, text, " ").len == 0,
    };
}

/// Observation selection (p.3363 FREQ, p.3374 WEIGHT / Missing Values),
/// counts checked against the SAS run.
pub fn select(a: A, s: Spec, rows: []const []const Value) !Selection {
    var used: std.ArrayList(usize) = .empty;
    var freqs: std.ArrayList(f64) = .empty;
    var weights: std.ArrayList(f64) = .empty;
    var g: Selection = .{ .read = rows.len };
    rows: for (rows, 0..) |row, r| {
        var f: f64 = 1;
        if (s.frequency) |c| {
            const v = row[c].num;
            f = if (std.math.isFinite(v)) @trunc(v) else 0;
            if (f >= 1) g.freq_read += f;
            if (f < 1) continue;
        }
        var w: f64 = 1;
        if (s.weight) |c| {
            w = row[c].num;
            if (!(std.math.isFinite(w) and w > 0)) continue;
        }
        if (isMissing(row[s.response])) continue;
        for (s.effects) |c| if (isMissing(row[c])) continue :rows;
        try used.append(a, r);
        try freqs.append(a, f);
        try weights.append(a, w);
        g.freq_used += f;
    }
    g.used = used.items.len;
    g.rows = used.items;
    g.freqs = freqs.items;
    g.weights = weights.items;
    return g;
}

pub const Fit = struct {
    beta: []f64,
    se: []f64,
    phi: f64,
    phi_se: f64,
    loglik: f64,
    n: f64,
    k: f64,
};

/// Weighted least squares = normal-identity maximum likelihood. Returns null
/// for a singular X'WX (aliased effects gap).
pub fn fitNormal(a: A, s: Spec, rows: []const []const Value, g: Selection) !?Fit {
    const p = s.effects.len + 1;
    const xtx = try a.alloc(f64, p * p);
    const xty = try a.alloc(f64, p);
    @memset(xtx, 0);
    @memset(xty, 0);
    const x = try a.alloc(f64, p);
    var n: f64 = 0;
    var sumlogw: f64 = 0;
    for (g.rows, g.freqs, g.weights) |r, f, w| {
        x[0] = 1;
        for (s.effects, 1..) |c, j| x[j] = rows[r][c].num;
        const y = rows[r][s.response].num;
        for (0..p) |j| {
            xty[j] += f * w * x[j] * y;
            for (0..p) |k| xtx[j * p + k] += f * w * x[j] * x[k];
        }
        n += f;
        sumlogw += f * @log(w);
    }
    // Gauss-Jordan inverse with partial pivoting.
    const inv = try a.alloc(f64, p * p);
    @memset(inv, 0);
    for (0..p) |j| inv[j * p + j] = 1;
    var scale: f64 = 0;
    for (0..p) |j| scale = @max(scale, @abs(xtx[j * p + j]));
    for (0..p) |col| {
        var piv = col;
        for (col + 1..p) |r| if (@abs(xtx[r * p + col]) > @abs(xtx[piv * p + col])) {
            piv = r;
        };
        if (@abs(xtx[piv * p + col]) <= 1e-10 * scale) return null;
        if (piv != col) for (0..p) |k| {
            std.mem.swap(f64, &xtx[piv * p + k], &xtx[col * p + k]);
            std.mem.swap(f64, &inv[piv * p + k], &inv[col * p + k]);
        };
        const d = xtx[col * p + col];
        for (0..p) |k| {
            xtx[col * p + k] /= d;
            inv[col * p + k] /= d;
        }
        for (0..p) |r| if (r != col) {
            const m = xtx[r * p + col];
            if (m != 0) for (0..p) |k| {
                xtx[r * p + k] -= m * xtx[col * p + k];
                inv[r * p + k] -= m * inv[col * p + k];
            };
        };
    }
    const beta = try a.alloc(f64, p);
    for (0..p) |j| {
        beta[j] = 0;
        for (0..p) |k| beta[j] += inv[j * p + k] * xty[k];
    }
    var rss: f64 = 0;
    for (g.rows, g.freqs, g.weights) |r, f, w| {
        var mu = beta[0];
        for (s.effects, 1..) |c, j| mu += beta[j] * rows[r][c].num;
        const e = rows[r][s.response].num - mu;
        rss += f * w * e * e;
    }
    const phi = rss / n;
    const se = try a.alloc(f64, p);
    for (0..p) |j| se[j] = @sqrt(phi * inv[j * p + j]);
    return .{
        .beta = beta,
        .se = se,
        .phi = phi,
        .phi_se = phi * @sqrt(2 / n),
        .loglik = -n / 2 * (@log(2 * std.math.pi * phi) + 1) + sumlogw / 2,
        .n = n,
        .k = @floatFromInt(p + 1),
    };
}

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
fn title(a: A, out: *Out, text: []const u8, width: usize, spaced: bool) !void {
    if (width > text.len) try out.appendNTimes(a, ' ', (width - text.len) / 2);
    try out.appendSlice(a, text);
    try out.appendSlice(a, if (spaced) "\n \n" else "\n\n");
}
fn inRange(v: f64, lo: f64, hi: f64) bool {
    return @abs(v) >= lo and @abs(v) < hi;
}

const Stats = struct { aic: f64, aicc: f64, bic: f64, edf: f64, edf_error: f64 };
fn stats(f: Fit) Stats {
    const m2 = -2 * f.loglik;
    return .{
        .aic = m2 + 2 * f.k,
        .aicc = m2 + 2 * f.k + 2 * f.k * (f.k + 1) / (f.n - f.k - 1),
        .bic = m2 + f.k * @log(f.n),
        .edf = f.k,
        .edf_error = f.n - f.k,
    };
}

/// Display boundary: shapes outside the verified listing gap before any text.
pub fn check(cx: proc.ProcCtx, s: Spec, f: Fit) diag.Error!void {
    const ds = s.input.ds;
    for (s.effects) |c| if (ds.columns.items[c].name.len > 20) return gap(cx, 0, "parameter names longer than 20 characters (NAMELEN=) are not implemented", .{});
    if (!(f.n - f.k - 1 > 0)) return gap(cx, 0, "fit criteria without enough degrees of freedom are not verified", .{});
    const x = stats(f);
    for ([_]f64{ f.loglik, x.aic, x.aicc, x.bic, x.edf, x.edf_error }) |v| if (!(@abs(v) < 10000)) return gap(cx, 0, "display of fit statistics of magnitude 10000 or more is not verified", .{});
    for (f.beta, f.se) |b, se| {
        const chi = (b / se) * (b / se);
        if (!((b == 0 or inRange(b, 0.001, 1000)) and inRange(se, 0.001, 1000) and chi < 1000)) return gap(cx, 0, "display of parameter estimates outside the verified range is not implemented", .{});
    }
    if (!(inRange(f.phi, 0.001, 1000) and inRange(f.phi_se, 0.001, 1000))) return gap(cx, 0, "display of the dispersion outside the verified range is not implemented", .{});
}

pub fn renderOpening(a: A, out: *Out, s: Spec) !void {
    try out.appendSlice(a, "\nThe GAMPL Procedure\n\n");
    try hp.performanceInfo(a, out);
    try hp.dataAccessInfo(a, out, s.data_name);
}

/// Model Information and Number of Observations (SAS run layout).
pub fn renderCounts(a: A, out: *Out, s: Spec, g: Selection) !void {
    const ds = s.input.ds;
    var rows: std.ArrayList([2][]const u8) = .empty;
    try rows.append(a, .{ "Data Source", s.data_name });
    try rows.append(a, .{ "Response Variable", ds.columns.items[s.response].name });
    if (s.frequency) |c| try rows.append(a, .{ "Frequency Variable", ds.columns.items[c].name });
    if (s.weight) |c| try rows.append(a, .{ "Weight Variable", ds.columns.items[c].name });
    try rows.append(a, .{ "Distribution", "Normal" });
    try rows.append(a, .{ "Link Function", "Identity" });
    try rows.append(a, .{ "Optimization Technique for Likelihood", "Newton-Raphson" });
    try rows.append(a, .{ "Random Number Seed", try std.fmt.allocPrint(a, "{d}", .{s.seed.?}) });
    var lw: usize = 0;
    var vw: usize = 0;
    for (rows.items) |r| {
        lw = @max(lw, r[0].len);
        vw = @max(vw, r[1].len);
    }
    try title(a, out, "Model Information", lw + 4 + vw, false);
    for (rows.items) |r| {
        try left(a, out, r[0], lw + 4);
        try left(a, out, r[1], vw);
        try out.append(a, '\n');
    }
    try out.print(a, "\n\nNumber of Observations Read{d:>16}\nNumber of Observations Used{d:>16}\n", .{ g.read, g.used });
    if (s.frequency != null) try out.print(a, "Sum of Frequencies Read    {d:>16}\nSum of Frequencies Used    {d:>16}\n", .{ g.freq_read, g.freq_used });
}

pub fn renderFit(a: A, out: *Out, s: Spec, f: Fit) !void {
    const ds = s.input.ds;
    try out.appendSlice(a, "\n        Convergence criterion (ABSGCONV=1E-7) satisfied.        \n\n\n");
    try out.appendSlice(a, "                   Fit Statistics\n\n");
    const x = stats(f);
    const lines = [_]struct { []const u8, f64 }{
        .{ "Penalized Log Likelihood", f.loglik },
        .{ "Roughness Penalty", 0 },
        .{ "Effective Degrees of Freedom", x.edf },
        .{ "Effective Degrees of Freedom for Error", x.edf_error },
        .{ "AIC (smaller is better)", x.aic },
        .{ "AICC (smaller is better)", x.aicc },
        .{ "BIC (smaller is better)", x.bic },
    };
    for (lines) |line| {
        try left(a, out, line[0], 42);
        try right(a, out, if (line[1] == 0) "0" else try fixed(a, line[1], 5), 11);
        try out.append(a, '\n');
    }
    try out.appendSlice(a, "\n\n");
    var pw: usize = 10;
    for (s.effects) |c| pw = @max(pw, ds.columns.items[c].name.len);
    try title(a, out, "Parameter Estimates", pw + 66, true);
    try out.appendNTimes(a, ' ', pw + 30);
    try out.appendSlice(a, "Standard\n");
    try left(a, out, "Parameter", pw);
    try out.appendSlice(a, "    DF        Estimate           Error    Chi-Square    Pr > ChiSq\n\n");
    for (f.beta, f.se, 0..) |b, se, j| {
        try left(a, out, if (j == 0) "Intercept" else ds.columns.items[s.effects[j - 1]].name, pw);
        const chi = (b / se) * (b / se);
        const pv = chiTail(chi, 1);
        try out.appendSlice(a, "     1");
        try right(a, out, try fixed(a, b, 6), 16);
        try right(a, out, try fixed(a, se, 6), 16);
        try right(a, out, try fixed(a, chi, 4), 14);
        try right(a, out, if (pv < 0.0001) "<.0001" else try fixed(a, pv, 4), 14);
        try out.append(a, '\n');
    }
    try left(a, out, "Dispersion", pw);
    try out.appendSlice(a, "     1");
    try right(a, out, try fixed(a, f.phi, 6), 16);
    try right(a, out, try fixed(a, f.phi_se, 6), 16);
    try out.appendNTimes(a, ' ', 28);
    try out.append(a, '\n');
}

pub fn run(cx: proc.ProcCtx, out: *Out, t: []const lex.Token) diag.Error!void {
    const a = cx.arena;
    const s = try parse(cx, t);
    // The fixed relative pivot tolerance of `fitNormal` is not SAS's
    // singularity rule, so an explicit criterion would be silently ignored.
    if (s.singchol != null or s.singsweep != null or s.singular != null) return gap(cx, 0, "explicit SINGCHOL= / SINGSWEEP= / SINGULAR= singularity criteria are not implemented", .{});
    // SAS 9.4 ODS TRACE runs: GAMPL draws only when PLOTS asks (chapter 49
    // calls the panel a default, SAS does not produce it without PLOTS).
    if (cx.graphsOn() and !s.noprint and !s.plots_none and s.plots) return gap(cx, 0, "PLOTS= graphs (STAT-GAMPL-010) are not implemented", .{});
    try hp.noteSingleMachine(cx.diags, "GAMPL");
    const ds = s.input.ds;
    const slices = try by.checkedSlices(a, ds, &.{}, &.{}, false, cx.diags);
    const rows: []const []const Value = if (slices.len == 0) &.{} else slices[0].rows;
    const g = try select(a, s, rows);
    if (g.used == 0) {
        // SAS 9.4 (batched run): an empty input, or one whose every row is
        // dropped (with or without FREQ), lists the two HP tables, then the
        // error (rc 1). NOPRINT with no usable rows is not verified.
        if (s.noprint) return gap(cx, 0, "NOPRINT without usable observations is not verified against SAS output", .{});
        try renderOpening(a, out, s);
        try cx.diags.report(.err, 0, "Invalid or missing data.", .{});
        return;
    }
    if (s.seed == null) return gap(cx, 0, "Model Information without SEED= (a clock seed) is not implemented", .{});
    const f = (try fitNormal(a, s, rows, g)) orelse return gap(cx, 0, "linearly dependent PARAM() effects are not implemented", .{});
    if (!s.noprint) try check(cx, s, f);
    try cx.diags.note(0, "Convergence criterion (ABSGCONV=1E-7) satisfied.", .{});
    if (s.noprint) return;
    var body: Out = .empty;
    try renderOpening(a, &body, s);
    try body.appendSlice(a, "\n\n");
    try renderCounts(a, &body, s, g);
    try renderFit(a, &body, s, f);
    try out.appendSlice(a, body.items);
}

test {
    _ = @import("gampl_tests.zig");
}
