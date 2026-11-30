//! PROC GAM (SAS/STAT 15.4 ch.48, STAT-GAM-001): the PROC GAM statement
//! options (DATA=, DESCENDING, ORDER=, PLOTS), the statement declarations and
//! their documented ordering/duplicate rules (CLASS before MODEL, one MODEL,
//! one FREQ, the last BY), the MODEL structure (dependent or events/trials,
//! PARAM() effects, SPLINE/LOESS/SPLINE2 smoothing effects, response and model
//! options with their documented ranges), and the observation selection that
//! the "Summary of Input Data Set" reports (Missing Values, FREQ, BY groups).
//!
//! Guide (one-based physical PDF pages): syntax and PROC GAM statement
//! pp.3296-3298, BY pp.3298-3299, CLASS pp.3299-3300, FREQ p.3300, MODEL
//! pp.3300-3305, Missing Values p.3307. Messages quoted below were verified
//! against SAS 9.4 / STAT 15.4 with invented data (batched probe 2026-11-28).
//!
//! ponytail: no listing yet. Every table of the default listing after the
//! input summary depends on the backfitting / smoothing-spline fit (default
//! fitting STAT-GAM-002, backfitting and smoothers STAT-GAM-005, families
//! STAT-GAM-006, GCV STAT-GAM-007), so after a complete parse and observation
//! selection the step ends in a loud D-009 gap and prints NOTHING; no partial
//! or approximate numbers are ever displayed. The selected counts are carried
//! in the gap message and asserted by gam_tests.zig.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const parser = @import("../parser.zig");
const lex = @import("../lexer.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Value = @import("../value.zig").Value;
const by = @import("by_groups.zig");
const selection = @import("data_selection.zig");
const A = std.mem.Allocator;
const Out = std.ArrayList(u8);
const eq = std.ascii.eqlIgnoreCase;
const Token = lex.Token;

pub const Order = enum { data, formatted, freq, internal };
/// p.3304 Table 48.5.
pub const Dist = enum { gaussian, binomial, poisson, gamma, igaussian };
pub const Anodev = enum { refit, norefit, none };
pub const SmoothKind = enum { spline, loess, spline2 };

pub const Smooth = struct {
    kind: SmoothKind,
    vars: []const usize,
    /// DF=number (must be positive); null = default DF=4 unless METHOD=GCV.
    df: ?f64 = null,
};

pub const Plots = struct {
    unpack: bool = false,
    all: bool = false,
    none: bool = false,
    components: bool = false,
    additive: bool = false,
    clm: bool = false,
    commonaxes: bool = false,
    component_unpack: bool = false,
};

pub const Spec = struct {
    input: proc.ProcInput,
    descending: bool = false,
    order: Order = .formatted,
    plots: ?Plots = null,
    class: []const usize = &.{},
    dependent: usize = 0,
    /// MODEL events/trials form: the trials variable.
    trials: ?usize = null,
    resp_descending: bool = false,
    resp_order: ?Order = null,
    /// EVENT='category' text, or FIRST/LAST keyword (default FIRST, p.3302).
    event: ?[]const u8 = null,
    reference: ?[]const u8 = null,
    /// Distinct variables named inside PARAM(), first-appearance order.
    param_vars: []const usize = &.{},
    smooths: []const Smooth = &.{},
    alpha: f64 = 0.05,
    anodev: Anodev = .refit,
    dist: ?Dist = null,
    epsilon: f64 = 1e-8,
    epsscore: f64 = 1e-8,
    itprint: bool = false,
    maxiter: usize = 50,
    maxitscore: usize = 100,
    method_gcv: bool = false,
    offset: ?usize = null,
    freq: ?usize = null,
    score: usize = 0,
    output: bool = false,
    by_cols: []const usize = &.{},
    by_desc: []const bool = &.{},
    notsorted: bool = false,

    /// Every variable whose missing value excludes an observation (p.3307):
    /// dependent, trials, explanatory (PARAM and smoothing) and offset.
    pub fn modelColumns(self: *const Spec, a: A) ![]const usize {
        var list: std.ArrayList(usize) = .empty;
        try addDistinct(a, &list, self.dependent);
        if (self.trials) |c| try addDistinct(a, &list, c);
        for (self.param_vars) |c| try addDistinct(a, &list, c);
        for (self.smooths) |sm| for (sm.vars) |c| try addDistinct(a, &list, c);
        if (self.offset) |c| try addDistinct(a, &list, c);
        return list.items;
    }
};

fn at(t: []const Token, i: usize, tag: lex.Tag) bool {
    return i < t.len and t[i].tag == tag;
}
fn kw(t: []const Token, i: usize, text: []const u8) bool {
    return at(t, i, .name) and eq(t[i].text, text);
}
fn line(t: []const Token, i: usize) usize {
    return if (i < t.len) t[i].line else if (t.len > 0) t[t.len - 1].line else 0;
}
fn has(list: []const usize, v: usize) bool {
    return std.mem.indexOfScalar(usize, list, v) != null;
}
fn addDistinct(a: A, list: *std.ArrayList(usize), v: usize) !void {
    if (!has(list.items, v)) try list.append(a, v);
}
fn invalid(cx: proc.ProcCtx, t: []const Token, i: usize) diag.Error {
    return cx.diags.fail(error.ParseError, line(t, i), "PROC GAM: invalid statement or token {s}", .{if (i < t.len and t[i].text.len > 0) t[i].text else "<end or operator>"});
}
fn userErr(cx: proc.ProcCtx, l: usize, comptime fmt: []const u8, args: anytype) diag.Error {
    return cx.diags.fail(error.ParseError, l, fmt, args);
}
fn gap(cx: proc.ProcCtx, l: usize, comptime fmt: []const u8, args: anytype) diag.Error {
    return proc.failGap(cx.diags, l, "PROC GAM: " ++ fmt, args);
}
fn column(cx: proc.ProcCtx, ds: *const Dataset, tok: Token) diag.Error!usize {
    // SAS 9.4 (verified, FREQ nosuch): "Variable NOSUCH not found."
    return ds.indexOf(tok.text) orelse cx.diags.fail(error.ParseError, tok.line, "Variable {s} not found.", .{try std.ascii.allocUpperString(cx.arena, tok.text)});
}
fn numeric(cx: proc.ProcCtx, ds: *const Dataset, tok: Token) diag.Error!usize {
    const ci = try column(cx, ds, tok);
    // SAS 9.4 (verified, character FREQ variable).
    if (ds.columns.items[ci].type != .num) return userErr(cx, tok.line, "Variable {s} in list does not match type prescribed for this list.", .{tok.text});
    return ci;
}
fn number(cx: proc.ProcCtx, t: []const Token, i: usize) diag.Error!f64 {
    var j = i;
    var sign: f64 = 1;
    if (at(t, j, .minus)) {
        sign = -1;
        j += 1;
    }
    if (!at(t, j, .number)) return invalid(cx, t, i);
    return sign * (std.fmt.parseFloat(f64, t[j].text) catch return invalid(cx, t, j));
}
/// Width of a number token (1, or 2 with a leading minus).
fn numberLen(t: []const Token, i: usize) usize {
    return if (at(t, i, .minus)) 2 else 1;
}
fn orderValue(cx: proc.ProcCtx, t: []const Token, i: usize) diag.Error!Order {
    inline for (.{ "data", "formatted", "freq", "internal" }, .{ Order.data, Order.formatted, Order.freq, Order.internal }) |w, v| {
        if (kw(t, i, w)) return v;
    }
    // SAS 9.4 (verified, ORDER=bogus).
    return userErr(cx, line(t, i), "Syntax error, expecting one of the following: DATA, FORMATTED, FREQ, INTERNAL.", .{});
}

/// PLOTS<(global)><=request | =(request ...)>, p.3297-3298. Returns the index
/// after the option.
fn parsePlots(cx: proc.ProcCtx, t: []const Token, start: usize, p: *Plots) diag.Error!usize {
    var i = start + 1;
    if (at(t, i, .lparen)) {
        i += 1;
        while (!at(t, i, .rparen)) {
            if (kw(t, i, "unpack")) p.unpack = true else return userErr(cx, line(t, i), "PLOTS global option {s} is not recognized; UNPACK is the documented global option", .{if (i < t.len) t[i].text else ""});
            i += 1;
        }
        i += 1;
    }
    if (!at(t, i, .eq)) return i;
    i += 1;
    const grouped = at(t, i, .lparen);
    if (grouped) i += 1;
    while (true) {
        if (kw(t, i, "all")) {
            p.all = true;
            i += 1;
        } else if (kw(t, i, "none")) {
            p.none = true;
            i += 1;
        } else if (kw(t, i, "components") or kw(t, i, "component")) {
            p.components = true;
            i += 1;
            if (at(t, i, .lparen)) {
                i += 1;
                while (!at(t, i, .rparen)) {
                    if (kw(t, i, "additive")) p.additive = true else if (kw(t, i, "clm")) p.clm = true else if (kw(t, i, "commonaxes")) p.commonaxes = true else if (kw(t, i, "unpack")) p.component_unpack = true else return userErr(cx, line(t, i), "COMPONENTS plot option {s} is not recognized; expecting ADDITIVE, CLM, COMMONAXES or UNPACK", .{if (i < t.len) t[i].text else ""});
                    i += 1;
                }
                i += 1;
            }
        } else return userErr(cx, line(t, i), "PLOTS request {s} is not recognized; expecting ALL, NONE or COMPONENTS", .{if (i < t.len) t[i].text else ""});
        if (!grouped) return i;
        if (at(t, i, .rparen)) return i + 1;
    }
}

/// PARAM(effects): GLM effect syntax (p.3300) — names joined by * or |,
/// nesting parentheses and @n. Collects the distinct variables.
fn parseParam(cx: proc.ProcCtx, ds: *const Dataset, t: []const Token, open: usize, vars: *std.ArrayList(usize)) diag.Error!usize {
    var depth: usize = 0;
    var i = open;
    while (i < t.len and !at(t, i, .semicolon)) : (i += 1) {
        if (at(t, i, .lparen)) {
            depth += 1;
        } else if (at(t, i, .rparen)) {
            depth -= 1;
            if (depth == 0) return i + 1;
        } else if (at(t, i, .name)) {
            try addDistinct(cx.arena, vars, try column(cx, ds, t[i]));
        } else if (at(t, i, .number)) {
            if (!at(t, i - 1, .at)) return invalid(cx, t, i);
        } else if (!(at(t, i, .star) or at(t, i, .pipe) or at(t, i, .at))) return invalid(cx, t, i);
    }
    return invalid(cx, t, i);
}

/// SPLINE(v<,DF=n>) / LOESS(v<,DF=n>) / SPLINE2(v1,v2<,DF=n>), p.3301.
fn parseSmooth(cx: proc.ProcCtx, ds: *const Dataset, t: []const Token, head: usize, kind: SmoothKind, class: []const usize) diag.Error!struct { Smooth, usize } {
    const nvars: usize = if (kind == .spline2) 2 else 1;
    var vars = try cx.arena.alloc(usize, nvars);
    var i = head + 2; // past name and '('
    for (0..nvars) |k| {
        if (k > 0) {
            if (!at(t, i, .comma)) return invalid(cx, t, i);
            i += 1;
        }
        if (!at(t, i, .name)) return invalid(cx, t, i);
        const ci = try column(cx, ds, t[i]);
        // p.3300: only continuous variables can be specified in smoothing effects.
        if (ds.columns.items[ci].type != .num or has(class, ci)) return userErr(cx, t[i].line, "Only continuous variables can be specified in smoothing effects; {s} is not continuous.", .{t[i].text});
        vars[k] = ci;
        i += 1;
    }
    var sm: Smooth = .{ .kind = kind, .vars = vars };
    if (at(t, i, .comma)) {
        if (!kw(t, i + 1, "df") or !at(t, i + 2, .eq)) return invalid(cx, t, i + 1);
        const v = try number(cx, t, i + 3);
        // p.3301: the DF= number must be positive.
        if (!(v > 0)) return userErr(cx, line(t, i + 3), "The number specified in the DF= option must be positive.", .{});
        sm.df = v;
        i += 3 + numberLen(t, i + 3);
    }
    if (!at(t, i, .rparen)) return invalid(cx, t, i);
    return .{ sm, i + 1 };
}

fn distValue(v: []const u8) ?Dist {
    inline for (.{ "gaussian", "gaus", "norm" }) |w| if (eq(v, w)) return .gaussian;
    inline for (.{ "binomial", "logi", "bin" }) |w| if (eq(v, w)) return .binomial;
    inline for (.{ "poisson", "pois", "logl" }) |w| if (eq(v, w)) return .poisson;
    inline for (.{ "gamma", "gamm" }) |w| if (eq(v, w)) return .gamma;
    inline for (.{ "igaussian", "igau", "invg" }) |w| if (eq(v, w)) return .igaussian;
    return null;
}

fn eventValue(cx: proc.ProcCtx, t: []const Token, i: usize) diag.Error![]const u8 {
    if (at(t, i, .string)) return t[i].text;
    if (kw(t, i, "first") or kw(t, i, "last")) return try std.ascii.allocUpperString(cx.arena, t[i].text);
    return userErr(cx, line(t, i), "EVENT= and REFERENCE= take a quoted category or FIRST or LAST", .{});
}

fn parseModel(cx: proc.ProcCtx, ds: *const Dataset, t: []const Token, start: usize, end: usize, s: *Spec, class: []const usize) diag.Error!void {
    const a = cx.arena;
    var i = start + 1;
    if (!at(t, i, .name)) return invalid(cx, t, i);
    s.dependent = try column(cx, ds, t[i]);
    i += 1;
    if (at(t, i, .slash)) {
        if (!at(t, i + 1, .name)) return invalid(cx, t, i + 1);
        s.trials = try numeric(cx, ds, t[i + 1]);
        i += 2;
    }
    if (at(t, i, .lparen)) {
        i += 1;
        while (!at(t, i, .rparen)) {
            if (i >= end) return invalid(cx, t, i);
            if (kw(t, i, "descending") or kw(t, i, "desc")) {
                s.resp_descending = true;
                i += 1;
            } else if (kw(t, i, "order") and at(t, i + 1, .eq)) {
                s.resp_order = try orderValue(cx, t, i + 2);
                i += 3;
            } else if (kw(t, i, "event") and at(t, i + 1, .eq)) {
                s.event = try eventValue(cx, t, i + 2);
                i += 3;
            } else if ((kw(t, i, "reference") or kw(t, i, "ref")) and at(t, i + 1, .eq)) {
                s.reference = try eventValue(cx, t, i + 2);
                i += 3;
            } else return invalid(cx, t, i);
        }
        i += 1;
    }
    if (!at(t, i, .eq)) return invalid(cx, t, i);
    i += 1;
    var params: std.ArrayList(usize) = .empty;
    var smooths: std.ArrayList(Smooth) = .empty;
    while (i < end and !at(t, i, .slash)) {
        if (kw(t, i, "param") and at(t, i + 1, .lparen)) {
            i = try parseParam(cx, ds, t, i + 1, &params);
        } else if ((kw(t, i, "spline") or kw(t, i, "loess") or kw(t, i, "spline2")) and at(t, i + 1, .lparen)) {
            const kind: SmoothKind = if (kw(t, i, "spline")) .spline else if (kw(t, i, "loess")) .loess else .spline2;
            const r = try parseSmooth(cx, ds, t, i, kind, class);
            try smooths.append(a, r[0]);
            i = r[1];
        } else if (at(t, i, .name)) {
            // SAS 9.4 (verified, MODEL y = x).
            return userErr(cx, t[i].line, "Syntax error, expecting one of the following: ;, /, LOESS, PARAM, SPLINE, SPLINE2.", .{});
        } else return invalid(cx, t, i);
    }
    s.param_vars = params.items;
    s.smooths = smooths.items;
    if (at(t, i, .slash)) {
        i += 1;
        while (i < end) {
            const l = t[i].line;
            const valued = at(t, i + 1, .eq);
            if (kw(t, i, "itprint")) {
                s.itprint = true;
                i += 1;
                continue;
            }
            if (!valued) return invalid(cx, t, i);
            if (kw(t, i, "alpha")) {
                const v = try number(cx, t, i + 2);
                if (!(v > 0 and v < 1)) return userErr(cx, l, "ALPHA= must be between 0 and 1.", .{});
                s.alpha = v;
                i += 2 + numberLen(t, i + 2);
            } else if (kw(t, i, "anodev")) {
                s.anodev = if (kw(t, i + 2, "refit")) .refit else if (kw(t, i + 2, "norefit")) .norefit else if (kw(t, i + 2, "none")) .none else return userErr(cx, l, "ANODEV= must be REFIT, NOREFIT or NONE.", .{});
                i += 3;
            } else if (kw(t, i, "dist") or kw(t, i, "link")) {
                s.dist = if (at(t, i + 2, .name)) distValue(t[i + 2].text) else null;
                if (s.dist == null) return userErr(cx, l, "DIST= must be GAUSSIAN, BINOMIAL, POISSON, GAMMA or IGAUSSIAN.", .{});
                i += 3;
            } else if (kw(t, i, "epsilon") or kw(t, i, "epsscore")) {
                const v = try number(cx, t, i + 2);
                if (!(v > 0)) return userErr(cx, l, "{s}= must be positive.", .{try std.ascii.allocUpperString(cx.arena, t[i].text)});
                if (kw(t, i, "epsilon")) s.epsilon = v else s.epsscore = v;
                i += 2 + numberLen(t, i + 2);
            } else if (kw(t, i, "maxiter") or kw(t, i, "maxitscore")) {
                const v = try number(cx, t, i + 2);
                if (!(v >= 1 and v == @floor(v))) return userErr(cx, l, "{s}= must be a positive integer.", .{try std.ascii.allocUpperString(cx.arena, t[i].text)});
                if (kw(t, i, "maxiter")) s.maxiter = @intFromFloat(v) else s.maxitscore = @intFromFloat(v);
                i += 2 + numberLen(t, i + 2);
            } else if (kw(t, i, "method")) {
                if (!kw(t, i + 2, "gcv")) return userErr(cx, l, "METHOD= must be GCV.", .{});
                s.method_gcv = true;
                i += 3;
            } else if (kw(t, i, "offset")) {
                if (!at(t, i + 2, .name)) return invalid(cx, t, i + 2);
                s.offset = try numeric(cx, ds, t[i + 2]);
                i += 3;
            } else return invalid(cx, t, i);
        }
    }
}

pub fn parse(cx: proc.ProcCtx, t: []const Token) diag.Error!Spec {
    const a = cx.arena;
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
            name = t[first].text;
            var j = first + 1;
            if (at(t, j, .dot)) {
                if (!at(t, j + 1, .name)) return invalid(cx, t, j + 1);
                name = try std.fmt.allocPrint(a, "{s}.{s}", .{ t[first].text, t[j + 1].text });
                qualified = first;
                j += 2;
            }
            if (at(t, j, .lparen)) j = proc.skipParen(t, j);
            i = j;
        } else if (eq(w, "order") and valued) {
            s.order = try orderValue(cx, t, i + 2);
            i += 3;
        } else if (eq(w, "plots") or eq(w, "plot")) {
            var p: Plots = .{};
            i = try parsePlots(cx, t, i, &p);
            s.plots = p;
        } else if (!valued and (eq(w, "descending") or eq(w, "desc"))) {
            s.descending = true;
            i += 1;
        } else {
            // SAS 9.4 (verified, unknown option FOO).
            return userErr(cx, t[i].line, "Syntax error, expecting one of the following: ;, (, DATA, DESC, DESCENDING, ORDER, PLOT, PLOTS.", .{});
        }
    }
    if (!at(t, i, .semicolon)) return invalid(cx, t, i);
    const raw = (if (name) |n| cx.lib.find(n) else proc.lastDataset(cx.lib)) orelse {
        // SAS 9.4 (verified, DATA=nosuch).
        const shown = if (name) |n| (if (std.mem.indexOfScalar(u8, n, '.') != null) n else try std.fmt.allocPrint(a, "WORK.{s}", .{n})) else "_LAST_";
        return userErr(cx, line(t, 0), "File {s}.DATA does not exist.", .{try std.ascii.allocUpperString(a, shown)});
    };
    var folded: std.ArrayList(Token) = .empty;
    if (qualified) |q| {
        try folded.appendSlice(a, t[0..q]);
        try folded.append(a, .{ .tag = .name, .text = name.?, .line = t[q].line });
        try folded.appendSlice(a, t[q + 3 ..]);
    }
    s.input = try proc.procInputObs(a, raw, if (qualified != null) folded.items else t, cx.diags);
    const ds = s.input.ds;

    var bys: by.Statements = .{};
    var class: std.ArrayList(usize) = .empty;
    var model_seen = false;
    var freq_seen = false;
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
            // p.3298: only the last BY statement is used (SAS 9.4 verified).
            var j = i;
            try bys.read(a, t, &j);
        } else if (eq(word, "class")) {
            // SAS 9.4 (verified) message; p.3296 CLASS must precede MODEL.
            if (model_seen) return userErr(cx, l, "CLASS statement must precede the MODEL statement.", .{});
            var j = i + 1;
            while (j < end and !at(t, j, .slash)) {
                if (!at(t, j, .name)) return invalid(cx, t, j);
                try addDistinct(a, &class, try column(cx, ds, t[j]));
                j += 1;
                if (at(t, j, .lparen)) j = proc.skipParen(t, j);
            }
            // CLASS options and level ordering (pp.3299-3300) are STAT-GAM-003;
            // they are reached only through the fit, which gaps below.
        } else if (eq(word, "model")) {
            // SAS 9.4 (verified) message.
            if (model_seen) return userErr(cx, l, "Only one MODEL statement is permitted.", .{});
            model_seen = true;
            try parseModel(cx, ds, t, i, end, &s, class.items);
        } else if (eq(word, "freq")) {
            // SAS 9.4 (verified): a second FREQ statement stops the step.
            if (freq_seen) return userErr(cx, l, "Incorrect FREQ information.", .{});
            freq_seen = true;
            if (end != i + 2 or !at(t, i + 1, .name)) return userErr(cx, l, "The FREQ statement takes exactly one variable.", .{});
            s.freq = try numeric(cx, ds, t[i + 1]);
        } else if (eq(word, "score")) {
            s.score += 1;
        } else if (eq(word, "output")) {
            if (s.output) return userErr(cx, l, "Only one OUTPUT statement is permitted.", .{});
            s.output = true;
        } else if (eq(word, "where")) {
            // Applied by procInputObs above.
        } else if (parser.isMidStepSkippable(word)) {
            try parser.noteUnexecuted(cx.diags, t[i..end]);
        } else return invalid(cx, t, i);
        i = end + 1;
    }
    const l0 = line(t, 0);
    // SAS 9.4 (verified) message; p.3296 PROC GAM and MODEL are required.
    if (!model_seen) return userErr(cx, l0, "A MODEL statement is required.", .{});
    if (s.offset) |c| if (has(class.items, c) or c == s.dependent or has(s.param_vars, c))
        return userErr(cx, l0, "The OFFSET= variable cannot appear in the CLASS statement or elsewhere in the MODEL statement.", .{});
    // p.3300: the FREQ statement is not available with a loess smoother.
    if (s.freq != null) for (s.smooths) |sm| if (sm.kind == .loess)
        return userErr(cx, l0, "The FREQ statement is not available when a loess smoother is included in the model.", .{});
    const pb = try bys.resolve(a, ds, cx.diags);
    const cols = try a.alloc(usize, pb.names.len);
    for (pb.names, 0..) |n, k| cols[k] = ds.indexOf(n).?;
    s.by_cols = cols;
    s.by_desc = pb.desc;
    s.notsorted = pb.notsorted;
    s.class = class.items;
    return s;
}

/// "Summary of Input Data Set" counts of one BY group.
pub const Counts = struct {
    /// Number of Observations: sum of truncated FREQ values of the used rows.
    observations: f64 = 0,
    /// Number of Missing Observations: rows with a missing model variable or a
    /// missing / < 1 FREQ value.
    missing: usize = 0,
    used_rows: usize = 0,
    truncated: bool = false,
};

/// Observation selection (p.3307, p.3300). SAS 9.4 verified with invented data
/// (gam_tests.zig rows): an observation with a missing dependent, trials,
/// explanatory or offset value is excluded and counted as missing; so is one
/// whose FREQ value is missing or less than 1; a non-integer FREQ is truncated
/// (one warning); "Number of Observations" is the FREQ-weighted used count,
/// while "Number of Missing Observations" counts rows, not frequencies (SAS
/// verified: a missing response with FREQ 3 adds 1).
pub fn select(model_cols: []const usize, freq: ?usize, rows: []const []const Value) Counts {
    var c: Counts = .{};
    for (rows) |row| {
        var ok = true;
        for (model_cols) |ci| ok = ok and !selection.missing(row[ci]);
        var f: f64 = 1;
        if (freq) |fc| {
            const v = row[fc].num;
            if (std.math.isNan(v) or v < 1) ok = false else {
                f = @trunc(v);
                if (ok and f != v) c.truncated = true;
            }
        }
        if (!ok) {
            c.missing += 1;
            continue;
        }
        c.used_rows += 1;
        c.observations += f;
    }
    return c;
}

pub fn run(cx: proc.ProcCtx, out: *Out, toks: []const Token) diag.Error!void {
    _ = out;
    const a = cx.arena;
    const s = try parse(cx, toks);
    const ds = s.input.ds;
    const l0 = line(toks, 0);
    // Specific statements owned by later tickets fail loud before any work.
    if (s.score > 0) return gap(cx, l0, "the SCORE statement is not implemented (STAT-GAM-009)", .{});
    if (s.output) return gap(cx, l0, "the OUTPUT statement is not implemented (STAT-GAM-010)", .{});
    const groups = try by.checkedSlices(a, ds, s.by_cols, s.by_desc, s.notsorted, cx.diags);
    const model_cols = try s.modelColumns(a);
    var used_groups: usize = 0;
    var total: Counts = .{};
    for (groups) |grp| {
        const c = select(model_cols, s.freq, grp.rows);
        total.observations += c.observations;
        total.missing += c.missing;
        total.used_rows += c.used_rows;
        total.truncated = total.truncated or c.truncated;
        // SAS 9.4 (verified): a BY group whose observations are all excluded
        // prints nothing and logs nothing; the other groups are analysed.
        if (c.used_rows > 0) used_groups += 1;
    }
    if (total.truncated) try cx.diags.warn(l0, "At least one FREQ has been truncated because of a non-integer value.", .{});
    // SAS 9.4 (verified, WHERE selecting only missing responses, with and
    // without BY): no usable observation at all is this user error.
    // ponytail: SAS adds a BY-group NOTE naming the group; not reproduced.
    if (total.used_rows == 0) return userErr(cx, l0, "Not enough observations in the input data set.", .{});
    return gap(cx, l0, "generalized additive model fitting (backfitting, smoothing splines, loess, local scoring) is not implemented (STAT-GAM-002/-005/-006/-007); {d} BY group(s) analysable, {d} observations used, {d} missing; no output is printed", .{ used_groups, total.observations, total.missing });
}
