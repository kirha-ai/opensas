//! PROC IRT (SAS/STAT 15.4 ch.72, STAT-IRT-001): the PROC IRT statement
//! options (Table 72.1) with their documented defaults and value checks, the
//! BY / FREQ / VAR / WEIGHT declarations and their duplicate rules, the
//! Missing Values and frequency/weight observation selection, the response
//! level ordering (RORDER=, DESCENDING) and the default response model per
//! item, i.e. everything the "Modeling Information" and "Item Information"
//! tables report.
//!
//! Guide (one-based physical PDF pages): PROC IRT statement pp.5302-5313, BY
//! pp.5313-5314, FREQ p.5332, VAR pp.5336-5337, WEIGHT pp.5339-5340, Missing
//! Values p.5351. Every quoted message and every table layout below was
//! verified against SAS 9.4 / STAT 15.4 with invented data (two batched probes,
//! 2026-11-28; the rows are in irt_tests.zig).
//!
//! ponytail: the two leading tables are rendered (renderInfo, asserted by
//! irt_tests.zig against the SAS listings) but every later table of the
//! default listing (polychoric eigenvalues, optimization, iteration history,
//! fit statistics, item parameter estimates) needs the marginal-likelihood fit
//! of STAT-IRT-002/-007/-008. The step therefore ends in a loud D-009 gap after
//! a complete parse, selection and level check; the dispatcher discards the
//! body on error, so no preliminary table reaches the listing alone and no
//! estimate is ever displayed.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const parser = @import("../parser.zig");
const lex = @import("../lexer.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Value = @import("../value.zig").Value;
const by = @import("by_groups.zig");
const selection = @import("data_selection.zig");
const levels_mod = @import("class_levels.zig");
const A = std.mem.Allocator;
const Out = std.ArrayList(u8);
const eq = std.ascii.eqlIgnoreCase;
const Token = lex.Token;

pub const Order = enum { data, formatted, freq, internal };
pub const Link = enum { logit, probit };
/// RESFUNC= values, p.5310.
pub const ResFunc = enum { onep, twop, threep, fourp, rasch, graded, gpc, nominal };
pub const Technique = enum { quanew, nrridg, congra, em, none };
pub const ScoreMethod = enum { map, ml, eap };

pub const Spec = struct {
    input: proc.ProcInput,
    data_name: []const u8,
    // Model options (pp.5303-5311); defaults as documented.
    descending: bool = false,
    rorder: Order = .formatted,
    link: Link = .logit,
    resfunc: ?ResFunc = null,
    nfactor: usize = 1,
    nfactor_set: bool = false,
    ceilprior: [2]f64 = .{ 0.9, 20 },
    guessprior: [2]f64 = .{ 0.2, 20 },
    slopeprior: [2]f64 = .{ 0, 1 },
    // Technical options.
    technique: Technique = .quanew,
    absfconv: f64 = 0,
    absgconv: f64 = 1e-5,
    abspconv: f64 = 1e-4,
    gconv: f64 = 1e-8,
    fconv: ?f64 = null,
    maxfunc: ?usize = null,
    maxiter: ?usize = null,
    maxmiter: usize = 1,
    noad: bool = false,
    qpoints: ?usize = null,
    // Analysis / display / rotation options.
    scoremethod: ScoreMethod = .map,
    itemfit: bool = false,
    itemstat: bool = false,
    noitprint: bool = false,
    noprint: bool = false,
    pinitial: bool = false,
    polychoric: bool = false,
    plots: bool = false,
    rotate: ?[]const u8 = null,
    out: ?[]const u8 = null,
    outmodel: ?[]const u8 = null,
    inmodel: ?[]const u8 = null,
    /// VAR items in VAR order; null = no VAR statement (all variables).
    items: []const usize = &.{},
    var_seen: bool = false,
    freq: ?usize = null,
    weight: ?usize = null,
    by_cols: []const usize = &.{},
    by_desc: []const bool = &.{},
    notsorted: bool = false,
    /// First statement owned by a later ticket (MODEL, FACTOR, ...).
    later: ?struct { word: []const u8, ticket: []const u8 } = null,

    /// MAXITER= default per TECHNIQUE=, p.5307.
    pub fn maxiterValue(self: Spec) usize {
        return self.maxiter orelse switch (self.technique) {
            .nrridg => 50,
            .quanew => 200,
            .congra => 400,
            .em => 500,
            .none => 0,
        };
    }
    /// MAXFUNC= default per TECHNIQUE=, p.5307 (not used by EM).
    pub fn maxfuncValue(self: Spec) usize {
        return self.maxfunc orelse switch (self.technique) {
            .nrridg => 125,
            .quanew => 500,
            .congra => 1000,
            .em, .none => 0,
        };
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
fn invalid(cx: proc.ProcCtx, t: []const Token, i: usize) diag.Error {
    return cx.diags.fail(error.ParseError, line(t, i), "PROC IRT: invalid statement or token {s}", .{if (i < t.len and t[i].text.len > 0) t[i].text else "<end or operator>"});
}
fn userErr(cx: proc.ProcCtx, l: usize, comptime fmt: []const u8, args: anytype) diag.Error {
    return cx.diags.fail(error.ParseError, l, fmt, args);
}
fn gap(cx: proc.ProcCtx, l: usize, comptime fmt: []const u8, args: anytype) diag.Error {
    return proc.failGap(cx.diags, l, "PROC IRT: " ++ fmt, args);
}
fn column(cx: proc.ProcCtx, ds: *const Dataset, tok: Token) diag.Error!usize {
    // SAS 9.4 (verified, VAR i1 nosuch).
    return ds.indexOf(tok.text) orelse cx.diags.fail(error.ParseError, tok.line, "Variable {s} not found.", .{try std.ascii.allocUpperString(cx.arena, tok.text)});
}
fn numeric(cx: proc.ProcCtx, ds: *const Dataset, tok: Token) diag.Error!usize {
    const ci = try column(cx, ds, tok);
    // SAS 9.4 (verified, character FREQ and WEIGHT variables).
    if (ds.columns.items[ci].type != .num) return userErr(cx, tok.line, "Variable {s} in list does not match type prescribed for this list.", .{ds.columns.items[ci].name});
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
fn numberLen(t: []const Token, i: usize) usize {
    return if (at(t, i, .minus)) 2 else 1;
}

/// The keyword list of SAS 9.4's ERROR 22-322 for an unknown PROC IRT option
/// (verified, PROC IRT FOO).
const option_list = "Syntax error, expecting one of the following: ;, (, ABSFCONV, ABSFTOL, ABSGCONV, ABSGTOL, ABSMFCONV, ABSMFTOL, ABSMGCONV, ABSMGTOL, ABSPCONV, ABSPTOL, ADQTOL, CEILINGPRIOR, CEILPRIOR, DATA, DESC, DESCENDING, FCONV, GCONV, GUESSINGPRIOR, GUESSPRIOR, INMODEL, ITEMFIT, ITEMSTAT, LINK, LOADINGPRIOR, MAXCY, MAXCYCLE, MAXFU, MAXFUNC, MAXIT, MAXITER, MAXMFN, MAXMFUNC, MAXMIT, MAXMITER, MFCONV, MGCONV, MTECH, NFACT, NFACTOR, NOAD, NOPRINT, NOTHREAD, NOTHREADS, NTHREADS, OMETHOD, OUT, OUTMODEL, PINITIAL, PLCORR, PLOTS, POLYCHORIC, QCHECK, QFAC, QMAX, QMIN, QPOINTS, QTOL, R, RCONV, RESFUNC, RESPONSE, RITER, RORDER, ROTATE, SCOREMETHOD, SLOPEPRIOR, TECH, TECHNIQUE, THREADS.";

fn isAny(w: []const u8, comptime names: anytype) bool {
    inline for (names) |n| if (eq(w, n)) return true;
    return false;
}

/// Positive integer option (SAS 9.4 verified range message for NFACTOR=0).
fn positiveInt(cx: proc.ProcCtx, t: []const Token, i: usize) diag.Error!usize {
    const v = try number(cx, t, i);
    if (!(v >= 1 and v <= 9999 and v == @floor(v))) return userErr(cx, line(t, i), "The parameter value {d} is not within the required range of 1 and 9999.", .{v});
    return @intFromFloat(v);
}

/// (<r1>, <r2>) prior pair; omitted members keep the default.
fn prior(cx: proc.ProcCtx, t: []const Token, i: usize, p: *[2]f64) diag.Error!usize {
    if (!at(t, i, .lparen)) return invalid(cx, t, i);
    var j = i + 1;
    var k: usize = 0;
    while (!at(t, j, .rparen)) {
        if (at(t, j, .comma)) {
            k += 1;
            j += 1;
            continue;
        }
        if (k > 1) return invalid(cx, t, j);
        p[k] = try number(cx, t, j);
        j += numberLen(t, j);
    }
    return j + 1;
}

/// SAS data set name after OUT=/OUTMODEL=/INMODEL=, one or two levels.
fn dsName(cx: proc.ProcCtx, t: []const Token, i: usize) diag.Error!struct { []const u8, usize } {
    if (!at(t, i, .name)) return invalid(cx, t, i);
    if (at(t, i + 1, .dot) and at(t, i + 2, .name)) return .{ try std.fmt.allocPrint(cx.arena, "{s}.{s}", .{ t[i].text, t[i + 2].text }), i + 3 };
    return .{ t[i].text, i + 1 };
}

fn resfuncValue(w: []const u8) ?ResFunc {
    if (eq(w, "onep")) return .onep;
    if (eq(w, "twop")) return .twop;
    if (eq(w, "threep")) return .threep;
    if (eq(w, "fourp")) return .fourp;
    if (eq(w, "rasch")) return .rasch;
    if (eq(w, "graded") or eq(w, "gr")) return .graded;
    if (eq(w, "gpc")) return .gpc;
    if (eq(w, "nominal") or eq(w, "nr")) return .nominal;
    return null;
}

/// VAR list: names and numbered ranges (item1-item5).
fn varList(cx: proc.ProcCtx, ds: *const Dataset, t: []const Token, start: usize, end: usize) diag.Error![]const usize {
    const a = cx.arena;
    var list: std.ArrayList(usize) = .empty;
    var i = start;
    while (i < end) {
        if (!at(t, i, .name)) {
            // ponytail: name lists (--, :, _NUMERIC_) are not parsed here.
            return gap(cx, line(t, i), "this VAR list form ({s}) is not implemented; list the items or use a numbered range", .{if (i < t.len) t[i].text else ""});
        }
        if (at(t, i + 1, .minus) and at(t, i + 2, .name)) {
            const lo = t[i].text;
            const hi = t[i + 2].text;
            const pa = std.mem.trimEnd(u8, lo, "0123456789");
            const pb = std.mem.trimEnd(u8, hi, "0123456789");
            if (!eq(pa, pb) or pa.len == lo.len or pb.len == hi.len) return invalid(cx, t, i + 1);
            const na = std.fmt.parseInt(usize, lo[pa.len..], 10) catch return invalid(cx, t, i);
            const nb = std.fmt.parseInt(usize, hi[pb.len..], 10) catch return invalid(cx, t, i + 2);
            if (nb < na) return invalid(cx, t, i + 2);
            var n = na;
            while (n <= nb) : (n += 1) {
                const nm = try std.fmt.allocPrint(a, "{s}{d}", .{ pa, n });
                try appendItem(cx, ds, &list, .{ .tag = .name, .text = nm, .line = t[i].line });
            }
            i += 3;
        } else {
            try appendItem(cx, ds, &list, t[i]);
            i += 1;
        }
    }
    return list.items;
}
fn appendItem(cx: proc.ProcCtx, ds: *const Dataset, list: *std.ArrayList(usize), tok: Token) diag.Error!void {
    const ci = try column(cx, ds, tok);
    // SAS 9.4 (verified, VAR i1 i1 i2).
    if (has(list.items, ci)) return userErr(cx, tok.line, "You cannot specify variable {s} in the VAR statement more than once.", .{ds.columns.items[ci].name});
    try list.append(cx.arena, ci);
}

pub fn parse(cx: proc.ProcCtx, t: []const Token) diag.Error!Spec {
    const a = cx.arena;
    var s: Spec = .{ .input = undefined, .data_name = "" };
    var name: ?[]const u8 = null;
    var qualified: ?usize = null;
    var i: usize = 2;
    while (i < t.len and !at(t, i, .semicolon) and !at(t, i, .eof)) {
        if (!at(t, i, .name)) return invalid(cx, t, i);
        const w = t[i].text;
        const l = t[i].line;
        const valued = at(t, i + 1, .eq);
        const v = i + 2;
        if (eq(w, "data") and valued) {
            if (!at(t, v, .name)) return invalid(cx, t, v);
            name = t[v].text;
            var j = v + 1;
            if (at(t, j, .dot)) {
                if (!at(t, j + 1, .name)) return invalid(cx, t, j + 1);
                name = try std.fmt.allocPrint(a, "{s}.{s}", .{ t[v].text, t[j + 1].text });
                qualified = v;
                j += 2;
            }
            if (at(t, j, .lparen)) j = proc.skipParen(t, j);
            i = j;
        } else if (!valued and isAny(w, .{ "descending", "desc" })) {
            s.descending = true;
            i += 1;
        } else if (eq(w, "rorder") and valued) {
            s.rorder = if (kw(t, v, "data")) .data else if (kw(t, v, "formatted")) .formatted else if (kw(t, v, "freq")) .freq else if (kw(t, v, "internal")) .internal else return userErr(cx, l, "Syntax error, expecting one of the following: DATA, FORMATTED, FREQ, INTERNAL.", .{});
            i += 3;
        } else if (eq(w, "link") and valued) {
            // SAS 9.4 (verified, LINK=foo and LINK=LOGISTIC).
            s.link = if (kw(t, v, "logit") or kw(t, v, "logistic")) .logit else if (kw(t, v, "probit")) .probit else return userErr(cx, l, "Syntax error, expecting one of the following: LOGISTIC, LOGIT, PROBIT.", .{});
            i += 3;
        } else if (eq(w, "resfunc") and valued) {
            s.resfunc = (if (at(t, v, .name)) resfuncValue(t[v].text) else null) orelse return userErr(cx, l, "RESFUNC= must be FOURP, GPC, GRADED, NOMINAL, ONEP, RASCH, THREEP or TWOP.", .{});
            i += 3;
        } else if (isAny(w, .{ "nfactor", "nfact" }) and valued) {
            s.nfactor = try positiveInt(cx, t, v);
            s.nfactor_set = true;
            i = v + numberLen(t, v);
        } else if (isAny(w, .{ "technique", "tech", "omethod" }) and valued) {
            s.technique = if (kw(t, v, "quanew")) .quanew else if (kw(t, v, "nrridg")) .nrridg else if (kw(t, v, "congra")) .congra else if (kw(t, v, "em")) .em else if (kw(t, v, "none")) .none else return userErr(cx, l, "TECHNIQUE= must be CONGRA, EM, NONE, NRRIDG or QUANEW.", .{});
            i += 3;
        } else if (eq(w, "scoremethod") and valued) {
            s.scoremethod = if (kw(t, v, "map")) .map else if (kw(t, v, "ml")) .ml else if (kw(t, v, "eap")) .eap else return userErr(cx, l, "SCOREMETHOD= must be ML, EAP or MAP.", .{});
            i += 3;
        } else if (isAny(w, .{ "ceilprior", "ceilingprior" }) and valued) {
            i = try prior(cx, t, v, &s.ceilprior);
        } else if (isAny(w, .{ "guessprior", "guessingprior" }) and valued) {
            i = try prior(cx, t, v, &s.guessprior);
        } else if (eq(w, "slopeprior") and valued) {
            i = try prior(cx, t, v, &s.slopeprior);
        } else if (valued and isAny(w, .{ "absfconv", "absftol", "absgconv", "absgtol", "abspconv", "absptol", "fconv", "ftol", "gconv", "gtol", "rconverge", "rconv" })) {
            const x = try number(cx, t, v);
            if (x < 0) return userErr(cx, l, "{s}= must be nonnegative.", .{try std.ascii.allocUpperString(a, w)});
            if (isAny(w, .{ "absfconv", "absftol" })) s.absfconv = x else if (isAny(w, .{ "absgconv", "absgtol" })) s.absgconv = x else if (isAny(w, .{ "abspconv", "absptol" })) s.abspconv = x else if (isAny(w, .{ "fconv", "ftol" })) s.fconv = x else if (isAny(w, .{ "gconv", "gtol" })) s.gconv = x;
            i = v + numberLen(t, v);
        } else if (valued and isAny(w, .{ "maxfunc", "maxfu", "maxiter", "maxit", "maxmiter", "maxmit", "qpoints", "riter" })) {
            const n = try positiveInt(cx, t, v);
            if (isAny(w, .{ "maxfunc", "maxfu" })) s.maxfunc = n else if (isAny(w, .{ "maxiter", "maxit" })) s.maxiter = n else if (isAny(w, .{ "maxmiter", "maxmit" })) s.maxmiter = n else if (eq(w, "qpoints")) s.qpoints = n;
            i = v + numberLen(t, v);
        } else if (isAny(w, .{ "rotate", "r" }) and valued) {
            if (!at(t, v, .name)) return invalid(cx, t, v);
            s.rotate = t[v].text;
            i += 3;
        } else if (eq(w, "out") and valued) {
            const r = try dsName(cx, t, v);
            s.out = r[0];
            i = r[1];
        } else if (eq(w, "outmodel") and valued) {
            const r = try dsName(cx, t, v);
            s.outmodel = r[0];
            i = r[1];
        } else if (eq(w, "inmodel")) {
            var j = i + 1;
            if (at(t, j, .lparen)) j = proc.skipParen(t, j);
            if (!at(t, j, .eq)) return invalid(cx, t, j);
            const r = try dsName(cx, t, j + 1);
            s.inmodel = r[0];
            i = r[1];
        } else if (!valued and eq(w, "itemstat")) {
            s.itemstat = true;
            i += 1;
            if (at(t, i, .lparen)) i = proc.skipParen(t, i);
        } else if (eq(w, "plots") or eq(w, "plot")) {
            // ponytail: PLOTS= requests are STAT-IRT-013; parsed structurally only.
            s.plots = true;
            i += 1;
            if (at(t, i, .lparen)) i = proc.skipParen(t, i);
            if (at(t, i, .eq)) {
                i += 1;
                if (at(t, i, .lparen)) i = proc.skipParen(t, i) else {
                    if (!at(t, i, .name)) return invalid(cx, t, i);
                    i += 1;
                    if (at(t, i, .lparen)) i = proc.skipParen(t, i);
                }
            }
        } else if (!valued and isAny(w, .{ "itemfit", "noad", "noitprint", "noprint", "pinitial", "polychoric", "plcorr" })) {
            if (eq(w, "itemfit")) s.itemfit = true else if (eq(w, "noad")) s.noad = true else if (eq(w, "noitprint")) s.noitprint = true else if (eq(w, "noprint")) s.noprint = true else if (eq(w, "pinitial")) s.pinitial = true else s.polychoric = true;
            i += 1;
        } else if (isAny(w, .{ "absmfconv", "absmftol", "absmgconv", "absmgtol", "adqtol", "loadingprior", "maxcy", "maxcycle", "maxmfn", "maxmfunc", "mfconv", "mgconv", "mtech", "nothread", "nothreads", "nthreads", "qcheck", "qfac", "qmax", "qmin", "qtol", "response", "threads" })) {
            // Accepted by SAS 9.4's PROC IRT grammar (verified option list) but
            // undocumented in the 15.4 guide: never silently ignored.
            return gap(cx, l, "the undocumented PROC IRT option {s} is not implemented", .{try std.ascii.allocUpperString(a, w)});
        } else return userErr(cx, l, option_list, .{});
    }
    if (!at(t, i, .semicolon)) return invalid(cx, t, i);
    const raw = (if (name) |n| cx.lib.find(n) else proc.lastDataset(cx.lib)) orelse {
        // SAS 9.4 (verified, DATA=nosuch).
        const shown = if (name) |n| (if (std.mem.indexOfScalar(u8, n, '.') != null) n else try std.fmt.allocPrint(a, "WORK.{s}", .{n})) else "_LAST_";
        return userErr(cx, line(t, 0), "File {s}.DATA does not exist.", .{try std.ascii.allocUpperString(a, shown)});
    };
    const nm = name orelse raw.name;
    const upper = try std.ascii.allocUpperString(a, nm);
    s.data_name = if (std.mem.indexOfScalar(u8, upper, '.') == null) try std.fmt.allocPrint(a, "WORK.{s}", .{upper}) else upper;
    var folded: std.ArrayList(Token) = .empty;
    if (qualified) |q| {
        try folded.appendSlice(a, t[0..q]);
        try folded.append(a, .{ .tag = .name, .text = name.?, .line = t[q].line });
        try folded.appendSlice(a, t[q + 3 ..]);
    }
    s.input = try proc.procInputObs(a, raw, if (qualified != null) folded.items else t, cx.diags);
    const ds = s.input.ds;

    var bys: by.Statements = .{};
    var weight_seen = false;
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
            // p.5313: only the last BY statement is used (SAS 9.4 verified).
            var j = i;
            try bys.read(a, t, &j);
        } else if (eq(word, "var")) {
            // SAS 9.4 (verified) message.
            if (s.var_seen) return userErr(cx, l, "You cannot specify the VAR statement more than once.", .{});
            s.var_seen = true;
            s.items = try varList(cx, ds, t, i + 1, end);
        } else if (eq(word, "freq") or eq(word, "weight")) {
            const is_freq = eq(word, "freq");
            const seen = if (is_freq) &freq_seen else &weight_seen;
            // SAS 9.4 (verified) messages.
            if (seen.*) return userErr(cx, l, "You cannot specify the {s} statement more than once.", .{if (is_freq) "FREQ" else "WEIGHT"});
            seen.* = true;
            if (end != i + 2 or !at(t, i + 1, .name)) return invalid(cx, t, if (end > i + 1) i + 2 else i + 1);
            const ci = try numeric(cx, ds, t[i + 1]);
            if (is_freq) s.freq = ci else s.weight = ci;
        } else if (eq(word, "where")) {
            // Applied by procInputObs above.
        } else if (isAny(word, .{ "model", "cov", "equality", "factor", "fixvalue", "fixed", "group", "mean", "variance" })) {
            if (s.later == null) s.later = .{ .word = try std.ascii.allocUpperString(a, word), .ticket = if (eq(word, "model")) "STAT-IRT-003" else if (isAny(word, .{ "cov", "equality", "factor" })) "STAT-IRT-004" else if (eq(word, "variance")) "STAT-IRT-014" else "STAT-IRT-005" };
        } else if (parser.isMidStepSkippable(word)) {
            try parser.noteUnexecuted(cx.diags, t[i..end]);
        } else return invalid(cx, t, i);
        i = end + 1;
    }
    const pb = try bys.resolve(a, ds, cx.diags);
    const cols = try a.alloc(usize, pb.names.len);
    for (pb.names, 0..) |n, k| cols[k] = ds.indexOf(n).?;
    s.by_cols = cols;
    s.by_desc = pb.desc;
    s.notsorted = pb.notsorted;
    if (!s.var_seen) {
        // SAS 9.4 (verified): without VAR every variable of the data set is an
        // item, character ones included.
        // ponytail: whether BY/FREQ/WEIGHT variables are then excluded is not
        // verified, so that combination is a loud gap.
        if (s.freq != null or s.weight != null or s.by_cols.len > 0) return gap(cx, line(t, 0), "the default item list (no VAR statement) together with BY, FREQ or WEIGHT is not verified against SAS", .{});
        const all = try a.alloc(usize, ds.columns.items.len);
        for (all, 0..) |*c, k| c.* = k;
        s.items = all;
    }
    return s;
}

/// Observation counts of one BY group (Modeling Information).
pub const Counts = struct {
    read: usize = 0,
    used: usize = 0,
    freq_read: f64 = 0,
    freq_used: f64 = 0,
    negative_freq: bool = false,
};

/// Observation selection, SAS 9.4 verified with invented data (irt_tests.zig):
/// an observation is used when at least one item is nonmissing (p.5351: the
/// nonmissing values of a partly missing observation still contribute), its
/// FREQ value is nonmissing and at least 1 (p.5332, integer part used) and its
/// WEIGHT value is nonmissing and greater than 0 (p.5339). "Sum of Frequencies
/// Read" adds the integer FREQ part of every observation read whose FREQ is at
/// least 1, including observations excluded for their items or weight.
pub fn select(a: A, items: []const usize, freq: ?usize, weight: ?usize, rows: []const []const Value) !struct { Counts, []const bool, []const f64 } {
    var c: Counts = .{};
    const mask = try a.alloc(bool, rows.len);
    const freqs = try a.alloc(f64, rows.len);
    for (rows, mask, freqs) |row, *m, *fr| {
        c.read += 1;
        var ok = false;
        for (items) |ci| ok = ok or !selection.missing(row[ci]);
        var f: f64 = 1;
        if (freq) |fc| {
            const v = row[fc].num;
            if (std.math.isNan(v) or v < 1) {
                if (!std.math.isNan(v) and v < 0) c.negative_freq = true;
                ok = false;
                f = 0;
            } else f = @trunc(v);
            c.freq_read += f;
        }
        if (weight) |wc| {
            const v = row[wc].num;
            if (std.math.isNan(v) or !(v > 0)) ok = false;
        }
        m.* = ok;
        fr.* = if (ok) f else 0;
        if (ok) {
            c.used += 1;
            c.freq_used += f;
        }
    }
    return .{ c, mask, freqs };
}

pub const ItemInfo = struct {
    column: usize,
    labels: []const []const u8,
    model: ResFunc,
};

/// Response levels of one item: RORDER= order, then reversed by DESCENDING
/// (p.5304). SAS 9.4 verified: RORDER=FREQ breaks frequency ties by ascending
/// internal value, and DESCENDING with RORDER=FREQ yields ascending frequency
/// with ties still in ascending internal order.
pub fn itemLevels(a: A, ds: *const Dataset, rows: []const []const Value, ci: usize, mask: []const bool, freqs: []const f64, s: Spec) ![]const []const u8 {
    const order: levels_mod.Order = switch (s.rorder) {
        .data => .data,
        .formatted => .formatted,
        .internal, .freq => .internal,
    };
    const lv = try levels_mod.build(a, ds, rows, ci, .{ .order = order, .include_rows = mask, .frequencies = if (s.freq != null) freqs else null });
    const n = lv.levels.len;
    const idx = try a.alloc(usize, n);
    for (idx, 0..) |*x, k| x.* = k;
    if (s.rorder == .freq) {
        const Ctx = struct {
            l: []const levels_mod.Level,
            asc: bool,
            fn lt(c: @This(), x: usize, y: usize) bool {
                const fx = c.l[x].frequency;
                const fy = c.l[y].frequency;
                if (fx == fy) return x < y;
                return if (c.asc) fx < fy else fx > fy;
            }
        };
        std.sort.insertion(usize, idx, Ctx{ .l = lv.levels, .asc = s.descending }, Ctx.lt);
    } else if (s.descending) std.mem.reverse(usize, idx);
    const labels = try a.alloc([]const u8, n);
    for (labels, idx) |*lab, k| lab.* = try a.dupe(u8, lv.levels[k].label);
    return labels;
}

/// Modeling Information row label of a common response model (SAS verified).
fn modelLong(m: ResFunc) []const u8 {
    return switch (m) {
        .onep => "One Parameter Model",
        .twop => "Two Parameter Model",
        .threep => "Three Parameter Model",
        .fourp => "Four Parameter Model",
        .rasch => "Rasch Model",
        .graded => "Graded Response Model",
        .gpc => "Generalized Partial Credit",
        .nominal => "Nominal Response Model",
    };
}

/// One analysable group: counts plus the per-item information, after the
/// documented level checks.
pub const Group = struct { counts: Counts, items: []const ItemInfo };

pub fn analyse(cx: proc.ProcCtx, s: Spec, rows: []const []const Value) diag.Error!Group {
    const a = cx.arena;
    const ds = s.input.ds;
    const l0: usize = 0;
    const sel = try select(a, s.items, s.freq, s.weight, rows);
    const c = sel[0];
    // ponytail: a negative FREQ value's contribution to Sum of Frequencies Read is unverified.
    if (c.negative_freq) return gap(cx, l0, "a negative FREQ value is not verified against SAS output", .{});
    // SAS 9.4 (verified: empty data set, all items missing).
    if (c.used == 0) return userErr(cx, l0, "No valid observations due either to missing values in the response, frequency, weight or group variable, or to invalid frequency or weight values.", .{});
    const infos = try a.alloc(ItemInfo, s.items.len);
    for (s.items, infos) |ci, *info| {
        const labels = try itemLevels(a, ds, rows, ci, sel[1], sel[2], s);
        const name = ds.columns.items[ci].name;
        // SAS 9.4 (verified) messages.
        if (labels.len < 2) return userErr(cx, l0, "The number of levels for variable {s} is smaller than 2.", .{name});
        // SAS verified: 15 levels is rejected; the guide gives 11 as the graded
        // limit (p.5311) and 19 as the VAR limit (p.5337), so 12-14 is unverified.
        if (labels.len >= 15) return userErr(cx, l0, "The number of levels for variable {s} is bigger than the maximum level allowed.", .{name});
        if (labels.len > 11) return gap(cx, l0, "an item with {d} levels (above the documented 11 for the graded model) is not verified against SAS", .{labels.len});
        const model: ResFunc = s.resfunc orelse if (labels.len == 2) .twop else .graded;
        if (labels.len > 2) switch (model) {
            .onep, .twop, .threep, .fourp, .rasch => {
                var upper: [8]u8 = undefined;
                return userErr(cx, l0, "You cannot specify {s} model to variable {s}, because it has more than two levels.", .{ std.ascii.upperString(&upper, @tagName(model)), name });
            },
            else => {},
        };
        info.* = .{ .column = ci, .labels = labels, .model = model };
    }
    return .{ .counts = c, .items = infos };
}

fn padRight(a: A, out: *Out, text: []const u8, width: usize) !void {
    try out.appendSlice(a, text);
    if (text.len < width) try out.appendNTimes(a, ' ', width - text.len);
}
fn centered(a: A, out: *Out, title: []const u8, width: usize) !void {
    if (width > title.len) try out.appendNTimes(a, ' ', (width - title.len) / 2);
    try out.appendSlice(a, title);
    try out.append(a, '\n');
}

/// "Modeling Information" and "Item Information" exactly as SAS 9.4 lists
/// them (verified layouts, single and mixed response models, FREQ/WEIGHT
/// rows). `by_line` is the BY line or empty.
pub fn renderInfo(a: A, out: *Out, s: Spec, g: Group, by_line: []const u8) !void {
    const ds = s.input.ds;
    if (by_line.len > 0) try out.print(a, "\n{s}\n", .{by_line});
    try out.appendSlice(a, "\nThe IRT Procedure\n\n");
    var mixed = false;
    for (g.items) |it| mixed = mixed or it.model != g.items[0].model;
    var rows: std.ArrayList([2][]const u8) = .empty;
    try rows.append(a, .{ "Data Set", s.data_name });
    if (s.freq) |f| try rows.append(a, .{ "Frequency Variable", ds.columns.items[f].name });
    if (s.weight) |w| try rows.append(a, .{ "Weight Variable", ds.columns.items[w].name });
    try rows.append(a, .{ "Link Function", if (s.link == .logit) "Logit" else "Probit" });
    if (!mixed) try rows.append(a, .{ "Response Model", modelLong(g.items[0].model) });
    try rows.append(a, .{ "Number of Items", try std.fmt.allocPrint(a, "{d}", .{g.items.len}) });
    try rows.append(a, .{ "Number of Factors", try std.fmt.allocPrint(a, "{d}", .{s.nfactor}) });
    try rows.append(a, .{ "Number of Observations Read", try std.fmt.allocPrint(a, "{d}", .{g.counts.read}) });
    try rows.append(a, .{ "Number of Observations Used", try std.fmt.allocPrint(a, "{d}", .{g.counts.used}) });
    if (s.freq != null) {
        try rows.append(a, .{ "Sum of Frequencies Read", try std.fmt.allocPrint(a, "{d}", .{g.counts.freq_read}) });
        try rows.append(a, .{ "Sum of Frequencies Used", try std.fmt.allocPrint(a, "{d}", .{g.counts.freq_used}) });
    }
    try rows.append(a, .{ "Estimation Method", if (s.technique == .none) "None" else "Marginal Maximum Likelihood" });
    var lw: usize = 0;
    var vw: usize = 0;
    for (rows.items) |r| {
        lw = @max(lw, r[0].len);
        vw = @max(vw, r[1].len);
    }
    try centered(a, out, "Modeling Information", lw + 4 + vw);
    try out.append(a, '\n');
    for (rows.items) |r| {
        try padRight(a, out, r[0], lw + 4);
        try padRight(a, out, r[1], vw);
        try out.append(a, '\n');
    }
    try out.appendSlice(a, "\n\n");
    // Item Information. Mixed models: items grouped by model, groups in order
    // of first appearance, VAR order within a group (SAS verified).
    const order = try a.alloc(usize, g.items.len);
    var n: usize = 0;
    for (g.items, 0..) |it, k| {
        var first = true;
        for (g.items[0..k]) |p| first = first and p.model != it.model;
        if (!first) continue;
        for (g.items, 0..) |q, m| if (q.model == it.model) {
            order[n] = m;
            n += 1;
        };
    }
    var iw: usize = 4;
    var valw: usize = 6;
    const texts = try a.alloc([]const u8, g.items.len);
    for (g.items, texts) |it, *tx| {
        iw = @max(iw, ds.columns.items[it.column].name.len);
        tx.* = try std.mem.join(a, " ", it.labels);
        valw = @max(valw, tx.len);
    }
    const mw: usize = if (mixed) 8 else 0;
    const pre: usize = if (mixed) mw + 4 else 0;
    try centered(a, out, "Item Information", pre + iw + 4 + 6 + 4 + valw);
    try out.appendSlice(a, " \n");
    if (mixed) try out.appendSlice(a, "Response\n");
    if (mixed) try padRight(a, out, "Model", pre);
    try padRight(a, out, "Item", iw);
    try out.appendSlice(a, "    Levels    ");
    try padRight(a, out, "Values", valw);
    try out.appendSlice(a, "\n\n");
    var prev: ?ResFunc = null;
    for (order) |k| {
        const it = g.items[k];
        if (mixed) {
            const lab: []const u8 = if (prev != null and prev.? == it.model) "" else switch (it.model) {
                .twop => "TwoP",
                .graded => "Graded",
                else => unreachable, // mixed only arises from the default per-item models
            };
            try padRight(a, out, lab, pre);
            prev = it.model;
        }
        try padRight(a, out, ds.columns.items[it.column].name, iw);
        try out.print(a, "    {d:>6}    ", .{it.labels.len});
        try padRight(a, out, texts[k], valw);
        try out.append(a, '\n');
    }
}

pub fn run(cx: proc.ProcCtx, out: *Out, toks: []const Token) diag.Error!void {
    const a = cx.arena;
    const s = try parse(cx, toks);
    const l0 = line(toks, 0);
    if (s.later) |lt| return gap(cx, l0, "the {s} statement is not implemented ({s})", .{ lt.word, lt.ticket });
    if (s.inmodel != null) return gap(cx, l0, "INMODEL= is not implemented (STAT-IRT-011)", .{});
    const groups = try by.checkedSlices(a, s.input.ds, s.by_cols, s.by_desc, s.notsorted, cx.diags);
    for (groups) |grp| {
        // ponytail: an empty BY group's SAS behaviour is unverified.
        const g = analyse(cx, s, grp.rows) catch |e| {
            if (s.by_cols.len > 0 and !diag.gapHit()) return gap(cx, l0, "an error inside one BY group is not verified against SAS (the other groups' behaviour is unknown)", .{});
            return e;
        };
        var by_line: Out = .empty;
        if (s.by_cols.len > 0) if (grp.rep) |row| try by.appendLine(a, &by_line, s.input.ds, row, s.by_cols);
        try renderInfo(a, out, s, g, std.mem.trim(u8, by_line.items, "\n"));
        return gap(cx, l0, "the item response model fit (polychoric eigenvalues, marginal-likelihood optimization, fit statistics, item parameter estimates) is not implemented (STAT-IRT-002/-007/-008); {d} items, {d} of {d} observations used", .{ g.items.len, g.counts.used, g.counts.read });
    }
    return userErr(cx, l0, "No valid observations due either to missing values in the response, frequency, weight or group variable, or to invalid frequency or weight values.", .{});
}

test {
    _ = @import("irt_tests.zig");
}
