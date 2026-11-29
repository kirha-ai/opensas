//! PROC CAUSALMED (SAS/STAT 15.4 ch.38, STAT-CAUSALMED-001): PROC statement
//! options and their documented value ranges, the statement declarations
//! (CLASS / MEDIATOR / MODEL / COVAR / EVALUATE / BY / FREQ / WEIGHT) with
//! their roles and ordering rules, and the observation selection of
//! "Number of Observations Read / Used" (missing analysis variables, FREQ and
//! WEIGHT rules, BY groups).
//!
//! Guide (one-based physical PDF pages): PROC statement pp.2373-2379, BY
//! pp.2381-2382, FREQ p.2388, WEIGHT pp.2391-2392.
//!
//! The listing (Model Information, observation counts, Class Level
//! Information, response / mediator / treatment profiles, Summary of Effects,
//! the DECOMP tables and EVALUATE summaries) is implemented for the default
//! binary-logit path: CLASS binary outcome, mediator and treatment, main-effect
//! CLASS or continuous covariates, CLASS /DESCENDING, DECOMP, NOPRINT, FREQ,
//! WEIGHT, BY and EVALUATE with a mediator level (cycle blocker: the parts of
//! STAT-CAUSALMED-002/-003/-004/-005/-007 the chapter's default example needs;
//! those tickets stay open). Effects: causalmed_effects.zig.
//!
//! ponytail: every other model, option or display (continuous or multi-level
//! roles, other DIST=/LINK=, CLASS options, PALL/PSHORT..., ALPHA=, DECOMP=2|3,
//! CASECONTROL, BOOTSTRAP, STD, other EVALUATE assignments) ends in a loud
//! D-009 gap before anything is printed.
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
pub const Vardef = enum { df, n, wdf, weight };
/// p.2378 Table 38.3.
pub const Dist = enum { binary, negbin, normal, poisson };
/// p.2378 Table 38.4.
pub const Link = enum { identity, log, logit };

pub const Spec = struct {
    input: proc.ProcInput,
    alpha: f64 = 0.05,
    casecontrol: bool = false,
    /// DECOMP<=i>: null = no decomposition; 4 = DECOMP without i (all, p.2374).
    decomp: ?u8 = null,
    descending: bool = false,
    namelen: usize = 20,
    order: Order = .formatted,
    rorder: Order = .formatted,
    vardef: Vardef = .df,
    noprint: bool = false,
    pall: bool = false,
    pmedmod: bool = false,
    poutcomemod: bool = false,
    pshort: bool = false,
    psummary: bool = false,
    singular: ?f64 = null,
    threads: usize = 0,
    class: []const usize = &.{},
    outcome: usize = 0,
    treatment: usize = 0,
    mediator: usize = 0,
    /// MODEL effects contain T*M (T | M or T M T*M), p.2377.
    interaction: bool = false,
    dist: ?Dist = null,
    link: ?Link = null,
    /// Distinct variables of the COVAR effects, first-appearance order.
    covars: []const usize = &.{},
    evaluate: usize = 0,
    evaluations: []const Evaluate = &.{},
    /// CLASS /DESCENDING (global option).
    class_desc: bool = false,
    /// CLASS options per CLASS variable (parallel to `class`), with the
    /// global options already merged in (pp.2382-2383; individual options
    /// override global ones).
    class_opts: []const ClassOpt = &.{},
    /// CLASS /TRUNCATE[=n] (p.2383; 16 without n).
    class_truncate: ?usize = null,
    /// COVAR effects (p.2384) after bar expansion: each is a list of
    /// variables (a main effect has one).
    covar_effects: []const []const usize = &.{},
    /// First unsupported construct seen while parsing (reported as a gap
    /// when the step runs, after the user-error checks).
    unsupported: ?Unsupported = null,
    freq: ?usize = null,
    weight: ?usize = null,
    by_cols: []const usize = &.{},
    by_desc: []const bool = &.{},
    notsorted: bool = false,
};

/// EVALUATE 'label' with a controlled mediator level (p.2384-2388, Table
/// 38.5); other assignments and options are STAT-CAUSALMED-007 gaps.
pub const MStar = union(enum) { default, first, last, level: []const u8 };
pub const Evaluate = struct { label: []const u8, mstar: MStar = .default, mstar_key: ?[]const u8 = null, nodecomp: bool = false, line: usize = 0 };
pub const Unsupported = struct { line: usize, what: []const u8 };
/// REF= (p.2383): the reference level is moved to the end of the ordered
/// levels (SAS 9.4 probe 2026-11-29: Class Level Information lists g(ref='2')
/// as 3 1 2 and ref=FIRST of 1 2 3 as 2 3 1; for a binary role the first
/// ordered level stays the modeled event, so yy(ref=first) models yy='1').
pub const Ref = union(enum) { last, first, level: []const u8 };
pub const ClassOpt = struct { desc: bool = false, order: ?Order = null, ref: Ref = .last, missing: bool = false };
fn unsupported(s: *Spec, l: usize, what: []const u8) void {
    if (s.unsupported == null) s.unsupported = .{ .line = l, .what = what };
}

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
    return cx.diags.fail(error.ParseError, line(t, i), "PROC CAUSALMED: invalid statement or token {s}", .{if (i < t.len and t[i].text.len > 0) t[i].text else "<end or operator>"});
}
fn userErr(cx: proc.ProcCtx, l: usize, comptime fmt: []const u8, args: anytype) diag.Error {
    return cx.diags.fail(error.ParseError, l, "PROC CAUSALMED: " ++ fmt, args);
}
fn gap(cx: proc.ProcCtx, l: usize, comptime fmt: []const u8, args: anytype) diag.Error {
    return proc.failGap(cx.diags, l, "PROC CAUSALMED: " ++ fmt, args);
}
fn column(cx: proc.ProcCtx, ds: *const Dataset, tok: Token, role: []const u8) diag.Error!usize {
    return ds.indexOf(tok.text) orelse cx.diags.fail(error.ParseError, tok.line, "Variable {s} in the {s} statement is not found.", .{ tok.text, role });
}
fn number(cx: proc.ProcCtx, t: []const Token, i: usize) diag.Error!f64 {
    if (!at(t, i, .number)) return invalid(cx, t, i);
    return std.fmt.parseFloat(f64, t[i].text) catch invalid(cx, t, i);
}
fn orderValue(cx: proc.ProcCtx, t: []const Token, i: usize) diag.Error!Order {
    inline for (.{ "data", "formatted", "freq", "internal" }, .{ Order.data, Order.formatted, Order.freq, Order.internal }) |w, v| {
        if (kw(t, i, w)) return v;
    }
    return userErr(cx, line(t, i), "ORDER= and RORDER= must be DATA, FORMATTED, FREQ or INTERNAL", .{});
}
/// CLASS variable options `( ... )` or global options after `/`
/// (pp.2382-2383) in t[i..end]. CPREFIX=/LPREFIX= only name design variables,
/// which this listing never shows (SAS 9.4 probe: no visible change).
fn classOptions(cx: proc.ProcCtx, s: *Spec, t: []const Token, start: usize, end: usize, o: *ClassOpt, set_order: *bool, set_ref: *bool, global: bool, name: []const u8) diag.Error!void {
    var j = start;
    const l = line(t, start);
    while (j < end) {
        if (kw(t, j, "descending") or kw(t, j, "desc")) {
            o.desc = true;
            j += 1;
        } else if (kw(t, j, "missing")) {
            o.missing = true;
            j += 1;
        } else if (kw(t, j, "order") and at(t, j + 1, .eq)) {
            o.order = try orderValue(cx, t, j + 2);
            set_order.* = true;
            j += 3;
        } else if (kw(t, j, "ref") and at(t, j + 1, .eq)) {
            if (at(t, j + 2, .string)) {
                if (global) return userErr(cx, l, "REF='level' cannot be specified as a global CLASS option", .{});
                o.ref = .{ .level = t[j + 2].text };
            } else if (kw(t, j + 2, "first")) o.ref = .first else if (kw(t, j + 2, "last")) o.ref = .last else return invalid(cx, t, j + 2);
            set_ref.* = true;
            j += 3;
        } else if ((kw(t, j, "cprefix") or kw(t, j, "lprefix")) and at(t, j + 1, .eq)) {
            const v = try number(cx, t, j + 2);
            if (!(v >= 0 and v == @floor(v))) return invalid(cx, t, j + 2);
            j += 3;
        } else if (kw(t, j, "truncate")) {
            if (!global) return userErr(cx, l, "TRUNCATE is available only as a global CLASS option", .{});
            if (at(t, j + 1, .eq)) {
                const v = try number(cx, t, j + 2);
                if (!(v >= 1 and v == @floor(v))) return invalid(cx, t, j + 2);
                s.class_truncate = @intFromFloat(v);
                j += 3;
            } else {
                s.class_truncate = 16;
                j += 1;
            }
        } else return invalid(cx, t, j);
    }
    _ = name;
}
fn appendDistinct(a: A, list: *std.ArrayList(usize), v: usize) !void {
    if (!has(list.items, v)) try list.append(a, v);
}

/// NLOPTIONS(...) suboptions, p.2375-2377 (validated, then a gap: the fitting
/// these steer belongs to STAT-CAUSALMED-002).
const nlo_options = [_][]const u8{ "absconv", "abstol", "absfconv", "absftol", "absgconv", "absgtol", "fconv", "ftol", "gconv", "gtol", "maxfunc", "maxfu", "maxiter", "maxit", "maxtime", "technique", "tech" };

pub fn parse(cx: proc.ProcCtx, t: []const Token) diag.Error!Spec {
    const a = cx.arena;
    var s: Spec = .{ .input = undefined };
    var name: ?[]const u8 = null;
    var qualified: ?usize = null;
    var i: usize = 2;
    while (i < t.len and !at(t, i, .semicolon) and !at(t, i, .eof)) {
        if (!at(t, i, .name)) return invalid(cx, t, i);
        const l = t[i].line;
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
        } else if (eq(w, "alpha") and valued) {
            // p.2374 says p > 1 is read as a percentage, but SAS 9.4 (verified,
            // ALPHA=10) rejects it: the verified behaviour wins.
            const v = try number(cx, t, i + 2);
            if (!(v > 0 and v < 1)) return cx.diags.fail(error.ParseError, l, "The parameter value {s} is not within the required range of 0 and 1.", .{t[i + 2].text});
            s.alpha = v;
            i += 3;
        } else if (eq(w, "decomp")) {
            if (valued) {
                const v = try number(cx, t, i + 2);
                if (!(v == 2 or v == 3 or v == 4)) return userErr(cx, l, "DECOMP= must be 2, 3 or 4", .{});
                s.decomp = @intFromFloat(v);
                i += 3;
            } else {
                s.decomp = 4;
                i += 1;
            }
        } else if ((eq(w, "namelength") or eq(w, "namelen")) and valued) {
            const v = try number(cx, t, i + 2);
            // SAS 9.4 (verified, NAMELEN=19) message.
            if (!(v >= 20 and v <= 128 and v == @floor(v))) return cx.diags.fail(error.ParseError, l, "The parameter value {s} is not within the required range of 20 and 128.", .{t[i + 2].text});
            s.namelen = @intFromFloat(v);
            i += 3;
        } else if ((eq(w, "order") or eq(w, "rorder") or eq(w, "resporder")) and valued) {
            const v = try orderValue(cx, t, i + 2);
            if (eq(w, "order")) s.order = v else s.rorder = v;
            i += 3;
        } else if (eq(w, "vardef") and valued) {
            if (kw(t, i + 2, "df")) s.vardef = .df else if (kw(t, i + 2, "n")) s.vardef = .n else if (kw(t, i + 2, "wdf")) s.vardef = .wdf else if (kw(t, i + 2, "weight") or kw(t, i + 2, "wgt")) s.vardef = .weight else return userErr(cx, l, "VARDEF= must be DF, N, WDF, WEIGHT or WGT", .{});
            i += 3;
        } else if (eq(w, "singular") and valued) {
            const v = try number(cx, t, i + 2);
            if (!(v > 0 and v < 1)) return userErr(cx, l, "SINGULAR= must be between 0 and 1", .{});
            s.singular = v;
            i += 3;
        } else if ((eq(w, "threads") or eq(w, "nthreads")) and valued) {
            const v = try number(cx, t, i + 2);
            if (!(v >= 0 and v == @floor(v))) return userErr(cx, l, "THREADS= must be a nonnegative integer", .{});
            s.threads = @intFromFloat(v);
            i += 3;
        } else if (eq(w, "nloptions")) {
            if (!at(t, i + 1, .lparen)) return invalid(cx, t, i + 1);
            var j = i + 2;
            while (j < t.len and !at(t, j, .rparen)) {
                var known = false;
                for (nlo_options) |o| known = known or kw(t, j, o);
                if (!known or !at(t, j + 1, .eq) or j + 2 >= t.len) return userErr(cx, line(t, j), "invalid NLOPTIONS suboption {s}", .{t[j].text});
                j += 3;
            }
            if (!at(t, j, .rparen)) return invalid(cx, t, j);
            return gap(cx, l, "NLOPTIONS is not implemented (model fitting: STAT-CAUSALMED-002)", .{});
        } else if (valued) {
            return invalid(cx, t, i);
        } else {
            if (eq(w, "casecontrol")) s.casecontrol = true else if (eq(w, "descending") or eq(w, "descend") or eq(w, "desc")) s.descending = true else if (eq(w, "noprint")) s.noprint = true else if (eq(w, "pall") or eq(w, "all")) s.pall = true else if (eq(w, "pmedmod")) s.pmedmod = true else if (eq(w, "poutcomemod")) s.poutcomemod = true else if (eq(w, "pshort")) s.pshort = true else if (eq(w, "psummary")) s.psummary = true else return invalid(cx, t, i);
            i += 1;
        }
    }
    if (!at(t, i, .semicolon)) return invalid(cx, t, i);
    const raw = (if (name) |n| cx.lib.find(n) else proc.lastDataset(cx.lib)) orelse return userErr(cx, line(t, 0), "input data set not found", .{});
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
    var class_opts: std.ArrayList(ClassOpt) = .empty;
    var covar_effects: std.ArrayList([]const usize) = .empty;
    var covars: std.ArrayList(usize) = .empty;
    var model_seen = false;
    var mediator_seen = false;
    var covar_seen = false;
    var model_effects: std.ArrayList(usize) = .empty;
    var model_terms: std.ArrayList([]const usize) = .empty;
    var evals: std.ArrayList(Evaluate) = .empty;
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
            // p.2381: only the last BY statement is used.
            var j = i;
            try bys.read(a, t, &j);
        } else if (eq(word, "class")) {
            // p.2372, p.2382: CLASS must precede MODEL, MEDIATOR and COVAR.
            if (model_seen or mediator_seen or covar_seen) return userErr(cx, l, "the CLASS statement must precede the MODEL, MEDIATOR and COVAR statements", .{});
            var j = i + 1;
            const first_new = class.items.len;
            const ClassTmp = struct { col: usize, o: ClassOpt, set_order: bool, set_ref: bool };
            var tmp: std.ArrayList(ClassTmp) = .empty;
            while (j < end and !at(t, j, .slash)) {
                if (!at(t, j, .name)) return invalid(cx, t, j);
                const col = try column(cx, ds, t[j], "CLASS");
                j += 1;
                var o: ClassOpt = .{};
                var so = false;
                var sr = false;
                if (at(t, j, .lparen)) {
                    const close_i = proc.skipParen(t, j) - 1;
                    try classOptions(cx, &s, t, j + 1, close_i, &o, &so, &sr, false, ds.columns.items[col].name);
                    j = close_i + 1;
                }
                try tmp.append(a, .{ .col = col, .o = o, .set_order = so, .set_ref = sr });
            }
            var g: ClassOpt = .{};
            var g_order = false;
            var g_ref = false;
            if (at(t, j, .slash)) try classOptions(cx, &s, t, j + 1, end, &g, &g_order, &g_ref, true, "");
            if (g.desc) s.class_desc = true;
            _ = first_new;
            for (tmp.items) |ct| {
                var o = ct.o;
                o.desc = o.desc or g.desc;
                o.missing = o.missing or g.missing;
                if (!ct.set_order and g_order) o.order = g.order;
                if (!ct.set_ref and g_ref) o.ref = g.ref;
                if (has(class.items, ct.col)) {
                    class_opts.items[std.mem.indexOfScalar(usize, class.items, ct.col).?] = o;
                } else {
                    try class.append(a, ct.col);
                    try class_opts.append(a, o);
                }
            }
        } else if (eq(word, "mediator")) {
            // p.2388: exactly one MEDIATOR mediator=treatment.
            if (mediator_seen) return userErr(cx, l, "only one MEDIATOR statement is allowed", .{});
            mediator_seen = true;
            if (end != i + 4 or !at(t, i + 1, .name) or !at(t, i + 2, .eq) or !at(t, i + 3, .name)) return userErr(cx, l, "the MEDIATOR statement must have the form MEDIATOR mediator=treatment", .{});
            s.mediator = try column(cx, ds, t[i + 1], "MEDIATOR");
            s.treatment = try column(cx, ds, t[i + 3], "MEDIATOR");
            if (s.mediator == s.treatment) return userErr(cx, l, "the mediator and treatment variables must differ", .{});
        } else if (eq(word, "model")) {
            if (model_seen) return userErr(cx, l, "only one MODEL statement is allowed", .{});
            model_seen = true;
            if (!at(t, i + 1, .name) or !at(t, i + 2, .eq)) return userErr(cx, l, "the MODEL statement must have the form MODEL outcome=effects", .{});
            s.outcome = try column(cx, ds, t[i + 1], "MODEL");
            var j = i + 3;
            // Terms: name ((* | '|') name)*; a bar term A|B expands to A, B,
            // A*B (p.2389: T | M equals T M T*M).
            while (j < end and !at(t, j, .slash)) {
                if (!at(t, j, .name)) return invalid(cx, t, j);
                var vars: std.ArrayList(usize) = .empty;
                var bar = false;
                while (true) {
                    if (!at(t, j, .name)) return invalid(cx, t, j);
                    try vars.append(a, try column(cx, ds, t[j], "MODEL"));
                    j += 1;
                    if (at(t, j, .star) or at(t, j, .pipe)) {
                        if (at(t, j, .pipe)) bar = true;
                        j += 1;
                        continue;
                    }
                    break;
                }
                if (bar) {
                    for (vars.items) |v| try model_terms.append(a, try a.dupe(usize, &.{v}));
                    if (vars.items.len == 2) try model_terms.append(a, vars.items) else unsupported(&s, l, "a MODEL bar effect of more than two variables");
                } else try model_terms.append(a, vars.items);
            }
            if (at(t, j, .slash)) {
                j += 1;
                while (j < end) {
                    if (!at(t, j + 1, .eq) or !at(t, j + 2, .name)) return invalid(cx, t, j);
                    const v = t[j + 2].text;
                    if (kw(t, j, "dist") or kw(t, j, "distribution")) {
                        s.dist = if (eq(v, "bin") or eq(v, "b") or eq(v, "binary") or eq(v, "binomial")) .binary else if (eq(v, "negbin") or eq(v, "nb")) .negbin else if (eq(v, "normal") or eq(v, "nor") or eq(v, "n")) .normal else if (eq(v, "poisson") or eq(v, "poi") or eq(v, "p")) .poisson else return userErr(cx, l, "DIST= must be BIN, NEGBIN, NORMAL or POISSON", .{});
                    } else if (kw(t, j, "link")) {
                        s.link = if (eq(v, "identity") or eq(v, "id")) .identity else if (eq(v, "log")) .log else if (eq(v, "logit")) .logit else return userErr(cx, l, "LINK= must be IDENTITY, LOG or LOGIT", .{});
                    } else return invalid(cx, t, j);
                    j += 3;
                }
            }
        } else if (eq(word, "covar")) {
            covar_seen = true;
            var j = i + 1;
            // Effects (p.2384, GLM "Specification of Effects"): main effects,
            // crossed A*B and bar A|B (expanded in GLM order). Nested A(B)
            // and the @ operator stay gaps.
            while (j < end) {
                if (!at(t, j, .name)) {
                    if (at(t, j, .star) or at(t, j, .pipe) or at(t, j, .lparen) or at(t, j, .rparen) or at(t, j, .at) or at(t, j, .number)) {
                        unsupported(&s, l, "nested COVAR effects and the @ operator (STAT-CAUSALMED-003)");
                        j += 1;
                        continue;
                    }
                    return invalid(cx, t, j);
                }
                // One term: name ((* | '|') name)*.
                var factors: std.ArrayList([]const usize) = .empty; // bar-separated groups of crossed vars
                var cur: std.ArrayList(usize) = .empty;
                while (true) {
                    if (!at(t, j, .name)) return invalid(cx, t, j);
                    const c = try column(cx, ds, t[j], "COVAR");
                    try appendDistinct(a, &covars, c);
                    try cur.append(a, c);
                    j += 1;
                    if (at(t, j, .lparen)) {
                        unsupported(&s, l, "nested COVAR effects and the @ operator (STAT-CAUSALMED-003)");
                        j = proc.skipParen(t, j);
                    }
                    if (at(t, j, .star)) {
                        j += 1;
                        continue;
                    }
                    if (at(t, j, .pipe)) {
                        try factors.append(a, try cur.toOwnedSlice(a));
                        j += 1;
                        continue;
                    }
                    break;
                }
                try factors.append(a, try cur.toOwnedSlice(a));
                if (at(t, j, .at)) unsupported(&s, l, "nested COVAR effects and the @ operator (STAT-CAUSALMED-003)");
                // Bar expansion: A|B|C -> A B A*B C A*C B*C A*B*C.
                var terms: std.ArrayList([]const usize) = .empty;
                for (factors.items) |f| {
                    const nprev = terms.items.len;
                    try terms.append(a, f);
                    for (terms.items[0..nprev]) |prev| {
                        const comb = try a.alloc(usize, prev.len + f.len);
                        @memcpy(comb[0..prev.len], prev);
                        @memcpy(comb[prev.len..], f);
                        try terms.append(a, comb);
                    }
                }
                for (terms.items) |term| {
                    // A term repeating a variable (x*x) and duplicate terms
                    // are not verified.
                    for (term, 0..) |v, k| if (std.mem.indexOfScalar(usize, term[0..k], v) != null) unsupported(&s, l, "a COVAR effect that repeats a variable (STAT-CAUSALMED-003)");
                    try covar_effects.append(a, term);
                }
            }
        } else if (eq(word, "evaluate")) {
            // Assignments and options are STAT-CAUSALMED-007.
            if (!at(t, i + 1, .string)) return userErr(cx, l, "the EVALUATE statement requires a quoted label", .{});
            s.evaluate += 1;
            var ev: Evaluate = .{ .label = t[i + 1].text, .line = l };
            var j = i + 2;
            while (j < end and !at(t, j, .slash)) {
                // Only a mediator-level assignment (vname / _MEDIATOR / _MSTAR).
                if (at(t, j, .name) and at(t, j + 1, .eq) and j + 2 < end) {
                    if (ev.mstar_key != null) unsupported(&s, l, "more than one EVALUATE assignment (STAT-CAUSALMED-007)");
                    ev.mstar_key = t[j].text;
                    if (at(t, j + 2, .string)) ev.mstar = .{ .level = t[j + 2].text } else if (kw(t, j + 2, "first")) ev.mstar = .first else if (kw(t, j + 2, "last")) ev.mstar = .last else unsupported(&s, l, "EVALUATE mediator values other than 'level', FIRST or LAST (STAT-CAUSALMED-007)");
                    j += 3;
                } else {
                    unsupported(&s, l, "EVALUATE assignments other than the mediator level (STAT-CAUSALMED-007)");
                    break;
                }
            }
            if (at(t, j, .slash)) {
                j += 1;
                while (j < end) : (j += 1) {
                    if (kw(t, j, "nodecomp")) ev.nodecomp = true else unsupported(&s, l, "EVALUATE options other than NODECOMP (STAT-CAUSALMED-007)");
                }
            }
            try evals.append(a, ev);
        } else if (eq(word, "freq") or eq(word, "weight")) {
            const is_freq = eq(word, "freq");
            if (end != i + 2 or !at(t, i + 1, .name)) return userErr(cx, l, "the {s} statement takes exactly one variable", .{word});
            // SAS 9.4 (verified): "Only one FREQ statement is allowed." and
            // "Only one WEIGHT statement is allowed." (probe 2026-11-29).
            if (is_freq and s.freq != null) return cx.diags.fail(error.ParseError, l, "Only one FREQ statement is allowed.", .{});
            if (!is_freq and s.weight != null) return cx.diags.fail(error.ParseError, l, "Only one WEIGHT statement is allowed.", .{});
            const role: []const u8 = if (is_freq) "FREQ" else "WEIGHT";
            const ci = try column(cx, ds, t[i + 1], role);
            if (ds.columns.items[ci].type != .num) return cx.diags.fail(error.ParseError, l, "Variable {s} in the {s} statement must be numeric.", .{ t[i + 1].text, role });
            if (is_freq) s.freq = ci else s.weight = ci;
        } else if (eq(word, "std")) {
            return gap(cx, l, "the STD statement is not implemented (STAT-CAUSALMED-005)", .{});
        } else if (eq(word, "bootstrap")) {
            return gap(cx, l, "the BOOTSTRAP statement is not implemented (STAT-CAUSALMED-006)", .{});
        } else if (eq(word, "where")) {
            // Applied by procInputObs above.
        } else if (parser.isMidStepSkippable(word)) {
            try parser.noteUnexecuted(cx.diags, t[i..end]);
        } else return invalid(cx, t, i);
        i = end + 1;
    }
    const l0 = line(t, 0);
    // p.2388, p.2389: MEDIATOR and MODEL are required.
    if (!mediator_seen) return userErr(cx, l0, "a MEDIATOR statement is required", .{});
    if (!model_seen) return userErr(cx, l0, "a MODEL statement is required", .{});
    // p.2389: the MODEL effects are the treatment and the mediator, consistent
    // with the MEDIATOR statement; covariates belong in COVAR.
    // SAS 9.4 messages (probe 2026-11-29): another variable, an interaction
    // without both main effects (checked before the main effects), a missing
    // mediator main effect.
    const dcols = ds.columns.items;
    var main_t = false;
    var main_m = false;
    for (model_terms.items) |term| {
        for (term) |ci| {
            try model_effects.append(a, ci);
            if (ci != s.treatment and ci != s.mediator)
                return cx.diags.fail(error.ParseError, l0, "You can specify either the main effects of treatment ({s}), mediator ({s}), or their interaction on the outcome variable ({s}) in the MODEL statement. Effects of other covariates should be specified in the COVAR statement.", .{ dcols[s.treatment].name, dcols[s.mediator].name, dcols[s.outcome].name });
        }
        if (term.len == 1) {
            if (term[0] == s.treatment) main_t = true else main_m = true;
        } else if (term.len == 2 and term[0] != term[1]) {
            s.interaction = true;
        } else unsupported(&s, l0, "a MODEL effect that repeats a variable or crosses more than two variables");
    }
    if (s.interaction and !(main_t and main_m))
        return cx.diags.fail(error.ParseError, l0, "You cannot specify a model that has an interaction effect between the treatment and mediator variables without also specifying the corresponding main effects in the MODEL statement.", .{});
    if (!main_m) return cx.diags.fail(error.ParseError, l0, "The main effect of the mediator variable, {s}, is expected to be specified in the MODEL statement.", .{dcols[s.mediator].name});
    // ponytail: wording mirrors the SAS mediator message (the treatment case
    // was not probed).
    if (!main_t) return cx.diags.fail(error.ParseError, l0, "The main effect of the treatment variable, {s}, is expected to be specified in the MODEL statement.", .{dcols[s.treatment].name});
    if (s.outcome == s.treatment or s.outcome == s.mediator) return userErr(cx, l0, "the outcome variable must differ from the treatment and mediator variables", .{});
    for (covars.items) |ci| if (ci == s.outcome or ci == s.treatment or ci == s.mediator)
        return if (ci == s.mediator)
            cx.diags.fail(error.ParseError, l0, "You cannot specify the mediator variable, {s}, in the COVAR statement.", .{ds.columns.items[ci].name})
        else
            userErr(cx, l0, "COVAR variable {s} is also the outcome, treatment or mediator variable", .{ds.columns.items[ci].name});
    const pb = try bys.resolve(a, ds, cx.diags);
    const cols = try a.alloc(usize, pb.names.len);
    for (pb.names, 0..) |n, k| cols[k] = ds.indexOf(n).?;
    s.by_cols = cols;
    s.by_desc = pb.desc;
    s.notsorted = pb.notsorted;
    s.class = class.items;
    s.class_opts = class_opts.items;
    s.covar_effects = covar_effects.items;
    s.covars = covars.items;
    s.evaluations = evals.items;
    return s;
}

/// The "Number of Observations Read/Used", "Sum of Frequencies Read/Used" and
/// "Sum of Weights Read/Used" quantities of one BY group.
pub const Counts = struct { read: usize = 0, used: usize = 0, freq_read: f64 = 0, freq_used: f64 = 0, weight_read: f64 = 0, weight_used: f64 = 0 };

/// Observation selection of one BY group: an observation is used when the
/// outcome, treatment, mediator and every COVAR variable are nonmissing
/// (CLASS MISSING is STAT-CAUSALMED-003), its FREQ value is nonmissing and
/// >= 1 (truncated, p.2388) and its WEIGHT is nonmissing and nonnegative
/// (p.2391; a zero weight is used). SAS 9.4 (verified with invented data, BY,
/// FREQ and WEIGHT together): the two "Read" sums cover the observations whose
/// FREQ and WEIGHT values are both valid, and the weight sums are plain sums
/// of the weights (not multiplied by the frequencies).
/// A missing value drops the observation unless the variable is a CLASS
/// variable with the MISSING option (p.2382: then it is a valid level; SAS
/// 9.4 probe 2026-11-29: gm(missing) used 400 of 400, without it 383).
fn dropMissing(s: *const Spec, row: []const Value, ci: usize) bool {
    if (!selection.missing(row[ci])) return false;
    if (std.mem.indexOfScalar(usize, s.class, ci)) |k| if (k < s.class_opts.len and s.class_opts[k].missing) return false;
    return true;
}
pub fn select(s: *const Spec, rows: []const []const Value) Counts {
    var c: Counts = .{ .read = rows.len };
    for (rows) |row| {
        var ok = !dropMissing(s, row, s.outcome) and !dropMissing(s, row, s.treatment) and !dropMissing(s, row, s.mediator);
        for (s.covars) |ci| ok = ok and !dropMissing(s, row, ci);
        var f: f64 = 1;
        var fw_ok = true;
        if (s.freq) |fc| {
            const v = row[fc].num;
            if (std.math.isNan(v) or v < 1) fw_ok = false else f = @trunc(v);
        }
        var w: f64 = 1;
        if (s.weight) |wc| {
            const v = row[wc].num;
            if (std.math.isNan(v) or v < 0) fw_ok = false else w = v;
        }
        if (!fw_ok) continue;
        c.freq_read += f;
        c.weight_read += w;
        if (ok) {
            c.used += 1;
            c.freq_used += f;
            c.weight_used += w;
        }
    }
    return c;
}


// ── Fits, effects and listing (binary outcome and mediator, logit links) ──

const levels = @import("class_levels.zig");
const logit = @import("logistic_fit.zig");
const eff = @import("causalmed_effects.zig");

fn fixed(a: A, x: f64, decimals: usize) ![]const u8 {
    const text = try std.fmt.allocPrint(a, "{d:.[1]}", .{ x, decimals });
    if (text[0] == '-' and std.mem.indexOfAny(u8, text, "123456789") == null) return text[1..];
    return text;
}
/// The D-style estimate / standard error / limit columns. SAS 9.4 reference
/// (this ticket's listings and the 2026-11-29 probe): four significant digits
/// below 1 (0.03432, 0.08810, -0.04688), four decimals in [1, 100) (48.7165,
/// -30.7615), two decimals in [100, 1000) (167.58, -397.04, -374.60).
fn dfmt(cx: proc.ProcCtx, x: f64) diag.Error![]const u8 {
    const ax = @abs(x);
    // SAS 9.4 probe 2026-11-29: -7.549E-5 prints -0.00008 (width-limited).
    // ponytail: other values below 0.001 (positive ones, or negatives below
    // 0.000005), |x| >= 1000 and 0 are not verified against SAS.
    if (x < 0 and ax < 0.001 and ax >= 0.000005) return fixed(cx.arena, x, 5);
    // SAS 9.4 probe 2026-11-29 (STAT-CAUSALMED-003): 1000 <= |x| < 10000
    // prints two decimals (3513.41, -6344.57, -1209.20, 1042.82).
    if (!(ax >= 0.001 and ax < 9999.995)) return gap(cx, 0, "displaying an effect estimate, standard error or limit of {d} (outside 0.001 <= |x| < 10000) is not verified", .{x});
    if (ax >= 99.99995) return fixed(cx.arena, x, 2);
    if (ax >= 0.99995) return fixed(cx.arena, x, 4);
    var d: usize = if (ax >= 0.1) 4 else if (ax >= 0.01) 5 else 6;
    if (d > 4) {
        const lim = std.math.pow(f64, 10, -@as(f64, @floatFromInt(d - 4)));
        const r = @round(ax * std.math.pow(f64, 10, @floatFromInt(d))) / std.math.pow(f64, 10, @floatFromInt(d));
        if (r >= lim) d -= 1;
    }
    // SAS 9.4 probe 2026-11-29: -0.007263 prints -0.00726 (an 8-wide value).
    if (x < 0 and d == 6) d = 5;
    return fixed(cx.arena, x, d);
}
fn pvalue(a: A, p: f64) ![]const u8 {
    if (p < 0.0001) return "<.0001";
    return fixed(a, p, 4);
}
fn pad(a: A, out: *Out, text: []const u8, w: usize, right: bool) !void {
    if (right) try out.appendNTimes(a, ' ', w -| text.len);
    try out.appendSlice(a, text);
    if (!right) try out.appendNTimes(a, ' ', w -| text.len);
}
fn endLine(a: A, out: *Out) !void {
    while (out.items.len > 0 and out.items[out.items.len - 1] == ' ') out.items.len -= 1;
    try out.append(a, '\n');
}
/// Centre `text` over `width`; `up` rounds an odd slack up (both occur in the
/// SAS 9.4 reference, per table).
fn centered(a: A, out: *Out, text: []const u8, width: usize, up: bool) !void {
    try out.appendNTimes(a, ' ', (width + @intFromBool(up) -| text.len) / 2);
    try out.appendSlice(a, text);
    try out.append(a, '\n');
}
fn dsName(a: A, ds: *const Dataset) ![]const u8 {
    const upper = try std.ascii.allocUpperString(a, ds.name);
    if (std.mem.indexOfScalar(u8, upper, '.') != null) return upper;
    return std.fmt.allocPrint(a, "WORK.{s}", .{upper});
}
fn levelLabel(l: levels.Level) []const u8 {
    return std.mem.trim(u8, l.label, " ");
}
fn numText(a: A, v: f64) ![]const u8 {
    if (v == @floor(v) and @abs(v) < 1e15) return std.fmt.allocPrint(a, "{d}", .{@as(i64, @intFromFloat(v))});
    return std.fmt.allocPrint(a, "{d}", .{v});
}
fn byLine(a: A, out: *Out, ds: *const Dataset, row: []const Value, cols: []const usize) !void {
    var tmp: Out = .empty;
    try by.appendLine(a, &tmp, @constCast(ds), row, cols);
    try out.append(a, '\n');
    try out.appendSlice(a, std.mem.trimStart(u8, std.mem.trim(u8, tmp.items, "\n"), " "));
    try out.append(a, '\n');
}

/// Profile column heading of a variable name. SAS 9.4 reference: names of up
/// to 7 characters stay on one line (Death, Smoking); LowBirthWgt is split at
/// its lower-to-upper case boundaries (Low / Birth / Wgt). Other lengths are
/// not verified.
fn headingPieces(cx: proc.ProcCtx, name: []const u8) diag.Error![]const []const u8 {
    const a = cx.arena;
    if (name.len <= 7) return a.dupe([]const u8, &.{name});
    var pieces: std.ArrayList([]const u8) = .empty;
    var start: usize = 0;
    for (1..name.len) |k| if (std.ascii.isLower(name[k - 1]) and std.ascii.isUpper(name[k])) {
        try pieces.append(a, name[start..k]);
        start = k;
    };
    try pieces.append(a, name[start..]);
    if (name.len < 11 or pieces.items.len < 2) return gap(cx, 0, "the profile column heading for variable {s} is not verified", .{name});
    return pieces.items;
}

const Role = struct { lv: levels.Levels, weight: []const f64 };

fn renderProfile(cx: proc.ProcCtx, out: *Out, title: []const u8, name: []const u8, r: Role, weighted: bool, note: ?[]const u8) diag.Error!void {
    const a = cx.arena;
    const pieces = try headingPieces(cx, name);
    var vw: usize = 0;
    for (pieces) |p| vw = @max(vw, p.len);
    for (r.lv.levels) |l| vw = @max(vw, levelLabel(l).len);
    const width = 8 + 4 + vw + 4 + 9 + @as(usize, if (weighted) 12 else 0);
    try out.appendSlice(a, "\n\n");
    try centered(a, out, title, width, true);
    try out.appendSlice(a, " \n");
    // Heading rows bottom-aligned: the last piece sits on the "Value" row.
    const rows_n = @max(pieces.len, 2);
    for (0..rows_n) |row| {
        const from_bottom = rows_n - 1 - row;
        try pad(a, out, if (from_bottom == 1) "Ordered" else if (from_bottom == 0) "Value" else "", 8, true);
        try out.appendNTimes(a, ' ', 4);
        const piece: []const u8 = if (from_bottom < pieces.len) pieces[pieces.len - 1 - from_bottom] else "";
        try pad(a, out, piece, vw, false);
        try out.appendNTimes(a, ' ', 4);
        try pad(a, out, if (from_bottom == 1) "Total" else if (from_bottom == 0) "Frequency" else "", 9, true);
        if (weighted) try pad(a, out, if (from_bottom == 1) "Total" else if (from_bottom == 0) "Weight" else "", 12, true);
        try endLine(a, out);
    }
    try out.append(a, '\n');
    for (r.lv.levels, 0..) |l, k| {
        try pad(a, out, try numText(a, @floatFromInt(k + 1)), 8, true);
        try out.appendNTimes(a, ' ', 4);
        try pad(a, out, levelLabel(l), vw, false);
        try out.appendNTimes(a, ' ', 4);
        try pad(a, out, try numText(a, l.frequency), 9, true);
        if (weighted) try pad(a, out, try numText(a, r.weight[k]), 12, true);
        try endLine(a, out);
    }
    if (note) |n| {
        try out.append(a, '\n');
        try out.appendSlice(a, n);
        try out.append(a, '\n');
    }
}

/// Start-of-page marker in the listing body: the caller (src/main.zig)
/// replaces it with a blank line plus the TITLE lines, or removes it when no
/// title is set. SAS 9.4 (probe 2026-11-29, titled steps) repeats the titles
/// at the top of every CAUSALMED page.
pub const page_mark = "\x0c";
fn heading(a: A, out: *Out) !void {
    try out.appendSlice(a, "\nThe CAUSALMED Procedure\n\n");
}

const Stat = struct { est: f64, se: f64, null_value: f64 };

fn statRow(cx: proc.ProcCtx, out: *Out, st: Stat, z_crit: f64, pct: bool) diag.Error!void {
    const a = cx.arena;
    const lo = st.est - z_crit * st.se;
    const hi = st.est + z_crit * st.se;
    if (!(st.se > 0) or !std.math.isFinite(st.est)) return gap(cx, 0, "an effect with a zero or undefined standard error is not verified", .{});
    const z = (st.est - st.null_value) / st.se;
    const p = logit.chiTail(z * z, 1);
    if (pct) {
        for ([_]f64{ st.est, st.se, lo, hi }, [_]usize{ 11, 12, 11, 11 }) |v, w| {
            if (!(@abs(v) < 9999.995)) return gap(cx, 0, "a percentage of {d} is not verified", .{v});
            try pad(a, out, try fixed(a, v, 2), w, true);
        }
    } else {
        for ([_]f64{ st.est, st.se, lo, hi }) |v| try pad(a, out, try dfmt(cx, v), 12, true);
    }
    if (!(@abs(z) < 9999.995)) return gap(cx, 0, "a Z statistic of {d} is not verified", .{z});
    try pad(a, out, try fixed(a, z, 2), 11, true);
    try pad(a, out, try pvalue(a, p), 12, true);
    try endLine(a, out);
}

const comp_rows = [_]struct { []const u8, []const u8, eff.Comp }{
    .{ "NDE+NIE", "Natural Direct", .nde },
    .{ "", "Natural Indirect", .nie },
    .{ "CDE+PE", "Controlled Direct", .cde },
    .{ "", "Portion Eliminated", .pe },
    .{ "TDE+PIE", "Total Direct", .tde },
    .{ "", "Pure Indirect", .pie },
    .{ "NDE+PIE+IMD", "Natural Direct", .nde },
    .{ "", "Pure Indirect", .pie },
    .{ "", "Mediated Interaction", .imd },
    .{ "CDE+PIE+PAI", "Controlled Direct", .cde },
    .{ "", "Pure Indirect", .pie },
    .{ "", "Portion Due to Interaction", .pai },
    .{ "Four-Way", "Controlled Direct", .cde },
    .{ "", "Reference Interaction", .irf },
    .{ "", "Mediated Interaction", .imd },
    .{ "", "Pure Indirect", .pie },
};
const decomp_note = "Note: NDE=CDE+IRF, NIE=PIE+IMD, PAI=IRF+IMD, PE=PAI+PIE, TDE=CDE+PAI.";

/// Summary of Effects, then (with decompositions) the two decomposition
/// tables, each on its own page.
fn renderEffects(cx: proc.ProcCtx, out: *Out, s: *const Spec, ds: *const Dataset, by_row: ?[]const Value, q: [eff.n_params]f64, cov: [eff.n_params * eff.n_params]f64, design: eff.Design, mstar: f64, label: ?[]const u8, decomp: bool, kind: Kind) diag.Error!void {
    const a = cx.arena;
    const scale: eff.Scale = if (kind == .normal) .difference else .ratio;
    const v = eff.computeDesign(q, design, mstar, scale);
    const flat = v.flat();
    const se = eff.standardErrorsDesign(q, design, mstar, cov, scale);
    // Row labels (SAS 9.4 probe 2026-11-29): the Poisson outcome reads
    // "Mean Ratio" / "Excess Mean Ratio"; the normal outcome has seven rows.
    const labels: []const []const u8 = switch (kind) {
        .binary => &eff.summary_labels,
        .normal => &eff.difference_labels,
        .poisson => &mean_ratio_labels,
    };
    var lw: usize = 0;
    for (labels) |lb| lw = @max(lw, lb.len);
    const zc = zCritical(s.alpha);
    const wald = try std.fmt.allocPrint(a, "Wald {d}% ", .{@as(i64, @intFromFloat(@round(100 * (1 - s.alpha))))});
    const suffix: []const u8 = if (label) |l| try std.fmt.allocPrint(a, ": {s}", .{l}) else "";
    try out.appendSlice(a, page_mark);
    if (by_row) |row| try byLine(a, out, ds, row, s.by_cols);
    try heading(a, out);
    try centered(a, out, try std.fmt.allocPrint(a, "Summary of Effects{s}", .{suffix}), lw + 71, false);
    try out.appendSlice(a, " \n");
    try out.appendNTimes(a, ' ', lw + 16);
    try out.appendSlice(a, "Standard          ");
    try out.appendSlice(a, wald);
    try out.append(a, '\n');
    try out.appendNTimes(a, ' ', lw + 4);
    try out.appendSlice(a, "Estimate       Error      Confidence Limits           Z    Pr > |Z|\n\n");
    for (labels, 0..) |lb, k| {
        try pad(a, out, lb, lw, false);
        // No T*M term on the difference scale: the interaction percentage
        // is exactly 0 and SAS prints it without inference (probe).
        if (scale == .difference and !s.interaction and k == 5) {
            try out.appendSlice(a, "           0           .           .           .        .         .");
            try endLine(a, out);
            continue;
        }
        try statRow(cx, out, .{ .est = flat[k], .se = se[k], .null_value = if (kind == .normal) 0 else eff.nullValue(k) }, zc, false);
    }
    if (!decomp) return;
    try out.appendSlice(a, page_mark);
    if (by_row) |row| try byLine(a, out, ds, row, s.by_cols);
    try heading(a, out);
    try centered(a, out, try std.fmt.allocPrint(a, "Decompositions of Total Excess Relative Risk{s}", .{suffix}), 114, true);
    try out.appendSlice(a, "                                                           Standard          ");
    try out.appendSlice(a, wald);
    try out.append(a, '\n');
    try out.appendSlice(a, "Decomposition    Excess Relative Risk          Estimate       Error      Confidence Limits           Z    Pr > |Z|\n\n");
    for (comp_rows) |cr| {
        const k = @intFromEnum(cr[2]);
        try pad(a, out, cr[0], 17, false);
        try pad(a, out, cr[1], 26, false);
        try statRow(cx, out, .{ .est = flat[11 + k], .se = se[11 + k], .null_value = 0 }, zc, false);
    }
    const te = @intFromEnum(eff.Comp.te);
    try pad(a, out, "Total", 17, false);
    try pad(a, out, "Excess Relative Risk", 26, false);
    try statRow(cx, out, .{ .est = flat[11 + te], .se = se[11 + te], .null_value = 0 }, zc, false);
    try out.append(a, '\n');
    try centered(a, out, decomp_note, 114, false);

    try out.appendSlice(a, page_mark);
    if (by_row) |row| try byLine(a, out, ds, row, s.by_cols);
    try heading(a, out);
    try centered(a, out, try std.fmt.allocPrint(a, "Percentage Decompositions of Total Excess Relative Risk{s}", .{suffix}), 111, true);
    try out.appendSlice(a, " \n");
    try out.appendSlice(a, "                                                          Standard         ");
    try out.appendSlice(a, wald);
    try out.append(a, '\n');
    try out.appendSlice(a, "Decomposition    Excess Relative Risk          Percent       Error     Confidence Limits          Z    Pr > |Z|\n\n");
    for (comp_rows) |cr| {
        const k = @intFromEnum(cr[2]);
        try pad(a, out, cr[0], 17, false);
        try pad(a, out, cr[1], 26, false);
        try statRow(cx, out, .{ .est = flat[11 + eff.n_comp + k], .se = se[11 + eff.n_comp + k], .null_value = 0 }, zc, true);
    }
    try out.append(a, '\n');
    try centered(a, out, decomp_note, 111, false);
}

/// One row's selection under the rules of `select` (kept in step with it).
fn rowUsed(s: *const Spec, row: []const Value) struct { used: bool, f: f64, w: f64 } {
    var ok = !dropMissing(s, row, s.outcome) and !dropMissing(s, row, s.treatment) and !dropMissing(s, row, s.mediator);
    for (s.covars) |ci| ok = ok and !dropMissing(s, row, ci);
    var f: f64 = 1;
    if (s.freq) |fc| {
        const v = row[fc].num;
        if (std.math.isNan(v) or v < 1) ok = false else f = @trunc(v);
    }
    var w: f64 = 1;
    if (s.weight) |wc| {
        const v = row[wc].num;
        if (std.math.isNan(v) or v < 0) ok = false else w = v;
    }
    return .{ .used = ok, .f = f, .w = w };
}

/// Two-sided normal critical value z(1 - alpha/2) by bisection on the
/// chi-square(1) tail (1.959963984540054 at alpha = 0.05).
fn zCritical(alpha: f64) f64 {
    var lo: f64 = 0;
    var hi: f64 = 40;
    for (0..200) |_| {
        const mid = (lo + hi) / 2;
        if (logit.chiTail(mid * mid, 1) > alpha) lo = mid else hi = mid;
    }
    return (lo + hi) / 2;
}
fn levelOrder(o: Order) levels.Order {
    return switch (o) {
        .data => .data,
        .formatted => .formatted,
        .freq => .freq,
        .internal => .internal,
    };
}
/// Indices of the covariate columns (n x nc, row-major) that are linearly
/// independent of the first `nb` base columns (n x nbt) and of the kept
/// covariate columns before them, under the weights f*w: an incremental
/// Cholesky of the cross-product matrix, a column being dependent when its
/// residual sum of squares is at most 1E-9 of its own (GLM-style sweep).
pub fn independentColumns(a: A, base: []const f64, nbt: usize, nb: usize, cov: []const f64, nc: usize, n: usize, f: []const f64, w: []const f64) ![]usize {
    const kept = try a.alloc(usize, nb + nc);
    const lmat = try a.alloc(f64, (nb + nc) * (nb + nc));
    @memset(lmat, 0);
    var nk: usize = 0;
    var out: std.ArrayList(usize) = .empty;
    const colv = struct {
        fn get(bs: []const f64, nbt_: usize, nb_: usize, cv: []const f64, nc_: usize, r: usize, j: usize) f64 {
            return if (j < nb_) bs[r * nbt_ + j] else cv[r * nc_ + (j - nb_)];
        }
    }.get;
    const z = try a.alloc(f64, nb + nc);
    for (0..nb + nc) |j| {
        // g_k = <x_kept[k], x_j>, gjj = <x_j, x_j>
        var gjj: f64 = 0;
        for (0..n) |r| {
            const v = colv(base, nbt, nb, cov, nc, r, j);
            gjj += f[r] * w[r] * v * v;
        }
        for (0..nk) |k| {
            var g: f64 = 0;
            for (0..n) |r| g += f[r] * w[r] * colv(base, nbt, nb, cov, nc, r, kept[k]) * colv(base, nbt, nb, cov, nc, r, j);
            var acc = g;
            for (0..k) |q| acc -= lmat[k * (nb + nc) + q] * z[q];
            z[k] = acc / lmat[k * (nb + nc) + k];
        }
        var res = gjj;
        for (0..nk) |k| res -= z[k] * z[k];
        if (!(gjj > 0) or res <= 1e-9 * gjj) continue;
        for (0..nk) |k| lmat[nk * (nb + nc) + k] = z[k];
        lmat[nk * (nb + nc) + nk] = @sqrt(res);
        kept[nk] = j;
        nk += 1;
        if (j >= nb) try out.append(a, j - nb);
    }
    return out.items;
}
/// Moves level `idx` to the end of the ordered levels (REF=, p.2383).
fn moveToEnd(a: A, lv: *levels.Levels, idx: usize) !void {
    const n = lv.levels.len;
    const sorted = try a.alloc(levels.Level, n);
    const pos = try a.alloc(usize, n);
    var k: usize = 0;
    for (0..n) |j| if (j != idx) {
        sorted[k] = lv.levels[j];
        pos[j] = k;
        k += 1;
    };
    sorted[n - 1] = lv.levels[idx];
    pos[idx] = n - 1;
    const map = try a.alloc(?usize, lv.row_to_level.len);
    for (lv.row_to_level, 0..) |rl, j| map[j] = if (rl) |x| pos[x] else null;
    lv.levels = sorted;
    lv.row_to_level = map;
}
fn freqAscending(a: A, lv: *levels.Levels) !void {
    const n = lv.levels.len;
    const idx = try a.alloc(usize, n);
    for (idx, 0..) |*x, j| x.* = j;
    std.sort.insertion(usize, idx, lv.levels, struct {
        fn lt(ls: []const levels.Level, x: usize, y: usize) bool {
            return ls[x].frequency < ls[y].frequency;
        }
    }.lt);
    const sorted = try a.alloc(levels.Level, n);
    const pos = try a.alloc(usize, n);
    for (idx, 0..) |old, k| {
        sorted[k] = lv.levels[old];
        pos[old] = k;
    }
    const map = try a.alloc(?usize, lv.row_to_level.len);
    for (lv.row_to_level, 0..) |rl, j| map[j] = if (rl) |x| pos[x] else null;
    lv.levels = sorted;
    lv.row_to_level = map;
}
fn reversed(a: A, lv: *levels.Levels) !void {
    const n = lv.levels.len;
    const sorted = try a.alloc(levels.Level, n);
    for (0..n) |j| sorted[j] = lv.levels[n - 1 - j];
    const map = try a.alloc(?usize, lv.row_to_level.len);
    for (lv.row_to_level, 0..) |rl, j| map[j] = if (rl) |x| n - 1 - x else null;
    lv.levels = sorted;
    lv.row_to_level = map;
}
/// The Model Information table.
fn modelInfo(a: A, out: *Out, s: *const Spec, ds: *const Dataset, kind: Kind) !void {
    const cols = ds.columns.items;
    var labels: std.ArrayList([]const u8) = .empty;
    var values: std.ArrayList([]const u8) = .empty;
    try labels.appendSlice(a, &.{ "Data Set", "Outcome Variable", "Treatment Variable", "Mediator Variable" });
    try values.appendSlice(a, &.{ try dsName(a, ds), cols[s.outcome].name, cols[s.treatment].name, cols[s.mediator].name });
    if (s.freq) |fc| {
        try labels.append(a, "Frequency Variable");
        try values.append(a, cols[fc].name);
    }
    if (s.weight) |wc| {
        try labels.append(a, "Weight Variable");
        try values.append(a, cols[wc].name);
    }
    try labels.appendSlice(a, &.{ "Outcome Distribution", "Outcome Link Function", "Mediator Distribution", "Mediator Link Function" });
    const od: [2][]const u8 = switch (kind) {
        .binary => .{ "Binomial", "Logit" },
        .normal => .{ "Normal", "Identity" },
        .poisson => .{ "Poisson", "Log" },
    };
    const md: [2][]const u8 = if (classIndex(s, s.mediator) == null) .{ "Normal", "Identity" } else .{ "Binomial", "Logit" };
    try values.appendSlice(a, &.{ od[0], od[1], md[0], md[1] });
    var lw: usize = 0;
    var vw: usize = 0;
    for (labels.items, values.items) |lb, v| {
        lw = @max(lw, lb.len);
        vw = @max(vw, v.len);
    }
    try centered(a, out, "Model Information", lw + 4 + vw, false);
    try out.append(a, '\n');
    for (labels.items, values.items) |lb, v| {
        try pad(a, out, lb, lw + 4, false);
        try pad(a, out, v, vw, true);
        try endLine(a, out);
    }
}
/// Outcome model (p.2389, Table 38.3/38.4): CLASS outcome = binary logit;
/// otherwise DIST= (default NORMAL) with its default link.
const Kind = enum { binary, normal, poisson };

const mean_ratio_labels = [_][]const u8{
    "Mean Ratio Total Effect",
    "Mean Ratio Controlled Direct Effect (CDE)",
    "Mean Ratio Natural Direct Effect (NDE)",
    "Mean Ratio Natural Indirect Effect (NIE)",
    "Total Excess Mean Ratio",
    "Excess Mean Ratio Due to CDE",
    "Excess Mean Ratio Due to NDE",
    "Excess Mean Ratio Due to NIE",
    "Percentage Mediated",
    "Percentage Due to Interaction",
    "Percentage Eliminated",
};

fn outcomeKind(cx: proc.ProcCtx, s: *const Spec, l0: usize) diag.Error!Kind {
    const name = s.input.ds.columns.items[s.outcome].name;
    const link_msg = "The specified link function in the MODEL statement is not currently supported for the distribution family specified.";
    if (classIndex(s, s.outcome) != null) {
        // SAS 9.4 messages (probe 2026-11-29).
        if (s.dist != null and s.dist.? != .binary) return cx.diags.fail(error.ParseError, l0, "Because you declare {s} as a classification variable in the CLASS statement, the DISTRIBUTION= option you specify must be either BINARY or BINOMIAL.", .{name});
        if (s.link != null and s.link.? == .identity) return gap(cx, l0, "LINK=IDENTITY for a binary outcome is not verified (STAT-CAUSALMED-004)", .{});
        if (s.link != null and s.link.? == .log) return gap(cx, l0, "LINK=LOG for a binary outcome (risk ratio scale) is not implemented (STAT-CAUSALMED-004)", .{});
        return .binary;
    }
    switch (s.dist orelse .normal) {
        .normal => {
            // SAS 9.4 probe: LINK=LOG and LINK=LOGIT with NORMAL are errors.
            if (s.link != null and s.link.? != .identity) return cx.diags.fail(error.ParseError, l0, link_msg, .{});
            return .normal;
        },
        .poisson => {
            if (s.link != null and s.link.? != .log) return gap(cx, l0, "DIST=POISSON with a link other than LOG is not verified (STAT-CAUSALMED-004)", .{});
            return .poisson;
        },
        .binary => return gap(cx, l0, "DIST=BIN for an outcome that is not a CLASS variable is not implemented (STAT-CAUSALMED-004)", .{}),
        .negbin => return gap(cx, l0, "DIST=NEGBIN is not implemented (STAT-CAUSALMED-004)", .{}),
    }
}

const OFit = struct { coefficients: []const f64, covariance: []const f64, converged: bool = true };

/// Inverse of the symmetric positive definite p x p matrix `m` (Gauss-Jordan
/// with partial pivoting); null when singular.
fn invert(a: A, m: []const f64, p: usize) !?[]f64 {
    const w = try a.alloc(f64, p * 2 * p);
    for (0..p) |i| for (0..2 * p) |j| {
        w[i * 2 * p + j] = if (j < p) m[i * p + j] else if (j - p == i) 1 else 0;
    };
    var scale: f64 = 0;
    for (0..p) |i| scale = @max(scale, @abs(m[i * p + i]));
    for (0..p) |c| {
        var piv = c;
        for (c + 1..p) |r| if (@abs(w[r * 2 * p + c]) > @abs(w[piv * 2 * p + c])) {
            piv = r;
        };
        if (!(@abs(w[piv * 2 * p + c]) > 1e-12 * @max(scale, 1e-300))) return null;
        if (piv != c) for (0..2 * p) |j| std.mem.swap(f64, &w[c * 2 * p + j], &w[piv * 2 * p + j]);
        const d = w[c * 2 * p + c];
        for (0..2 * p) |j| w[c * 2 * p + j] /= d;
        for (0..p) |r| if (r != c) {
            const f = w[r * 2 * p + c];
            if (f != 0) for (0..2 * p) |j| {
                w[r * 2 * p + j] -= f * w[c * 2 * p + j];
            };
        };
    }
    const inv = try a.alloc(f64, p * p);
    for (0..p) |i| for (0..p) |j| {
        inv[i * p + j] = w[i * 2 * p + p + j];
    };
    return inv;
}

/// Normal-identity outcome model: least squares with frequency weights;
/// covariance sigma^2 (X'FX)^-1 with the ML variance sigma^2 = SSE / sum f.
pub fn fitNormal(a: A, x: []const f64, y: []const f64, n: usize, p: usize, f: []const f64, vardef_n: bool) !?OFit {
    const xtx = try a.alloc(f64, p * p);
    const xty = try a.alloc(f64, p);
    @memset(xtx, 0);
    @memset(xty, 0);
    var fs: f64 = 0;
    for (0..n) |r| {
        const xr = x[r * p ..][0..p];
        fs += f[r];
        for (0..p) |i| {
            xty[i] += f[r] * xr[i] * y[r];
            for (0..p) |j| xtx[i * p + j] += f[r] * xr[i] * xr[j];
        }
    }
    const inv = (try invert(a, xtx, p)) orelse return null;
    const b = try a.alloc(f64, p);
    for (0..p) |i| {
        b[i] = 0;
        for (0..p) |j| b[i] += inv[i * p + j] * xty[j];
    }
    var sse: f64 = 0;
    for (0..n) |r| {
        var e = y[r];
        for (0..p) |j| e -= x[r * p + j] * b[j];
        sse += f[r] * e * e;
    }
    // SAS 9.4 probe 2026-11-29: the standard errors match the maximum
    // likelihood variance SSE / sum f (the CDE SE ratio to the DF version is
    // sqrt((n - p) / n) in both probe models), not SSE / (n - p).
    // ponytail: `vardef_n` false (the documented VARDEF=DF default) still
    // takes the ML variance; VARDEF= other than DF stays a gap in `run`.
    _ = vardef_n;
    const df = fs;
    if (!(df > 0)) return null;
    const s2 = sse / df;
    for (inv) |*c| c.* *= s2;
    return .{ .coefficients = b, .covariance = inv };
}

/// Poisson-log outcome model: Newton-Raphson maximum likelihood with
/// frequency weights; covariance = inverse information at the MLE.
pub fn fitPoisson(a: A, x: []const f64, y: []const f64, n: usize, p: usize, f: []const f64) !?OFit {
    const b = try a.alloc(f64, p);
    @memset(b, 0);
    var ys: f64 = 0;
    var fs: f64 = 0;
    for (0..n) |r| {
        ys += f[r] * y[r];
        fs += f[r];
    }
    if (!(ys > 0)) return null;
    b[0] = @log(ys / fs);
    const h = try a.alloc(f64, p * p);
    const g = try a.alloc(f64, p);
    var it: usize = 0;
    while (it < 200) : (it += 1) {
        @memset(h, 0);
        @memset(g, 0);
        for (0..n) |r| {
            const xr = x[r * p ..][0..p];
            var eta: f64 = 0;
            for (0..p) |j| eta += xr[j] * b[j];
            const mu = @exp(eta);
            for (0..p) |i| {
                g[i] += f[r] * (y[r] - mu) * xr[i];
                for (0..p) |j| h[i * p + j] += f[r] * mu * xr[i] * xr[j];
            }
        }
        const inv = (try invert(a, h, p)) orelse return null;
        var maxstep: f64 = 0;
        for (0..p) |i| {
            var d: f64 = 0;
            for (0..p) |j| d += inv[i * p + j] * g[j];
            b[i] += d;
            maxstep = @max(maxstep, @abs(d) / @max(1, @abs(b[i])));
        }
        if (!std.math.isFinite(maxstep)) return null;
        if (maxstep < 1e-13) {
            // Information at the converged estimate.
            @memset(h, 0);
            for (0..n) |r| {
                const xr = x[r * p ..][0..p];
                var eta: f64 = 0;
                for (0..p) |j| eta += xr[j] * b[j];
                const mu = @exp(eta);
                for (0..p) |i| for (0..p) |j| {
                    h[i * p + j] += f[r] * mu * xr[i] * xr[j];
                };
            }
            return .{ .coefficients = b, .covariance = (try invert(a, h, p)) orelse return null };
        }
    }
    return null;
}

fn classIndex(s: *const Spec, col: usize) ?usize {
    return std.mem.indexOfScalar(usize, s.class, col);
}

pub fn run(cx: proc.ProcCtx, out: *Out, toks: []const Token) diag.Error!void {
    const a = cx.arena;
    const s = try parse(cx, toks);
    const ds = s.input.ds;
    const cols = ds.columns.items;
    const l0 = line(toks, 0);
    // BY sorting is checked (an unsorted input is a user error) before any gap.
    const groups = try by.checkedSlices(a, ds, s.by_cols, s.by_desc, s.notsorted, cx.diags);
    var total: Counts = .{};
    for (groups) |grp| {
        const c = select(&s, grp.rows);
        total.read += c.read;
        total.used += c.used;
    }
    // SAS 9.4 (verified, WHERE selecting nothing): this error and no output.
    if (total.used == 0) return cx.diags.fail(error.ParseError, l0, "No valid observations due to invalid or missing values in the outcome, mediator, treatment, explanatory, weight, or frequency variable.", .{});

    // Implemented path: binary CLASS outcome / mediator / treatment, logit
    // links, main-effect covariates, the default PROC options plus DECOMP and
    // NOPRINT, EVALUATE with a mediator level. Everything else stays loud.
    const kind = try outcomeKind(cx, &s, l0);
    if (s.unsupported) |u| return gap(cx, u.line, "{s} is not implemented", .{u.what});
    const conf = 100 * (1 - s.alpha);
    if (@abs(conf - @round(conf)) > 1e-9) return gap(cx, l0, "a confidence level {d}% that is not a whole percentage is not verified", .{conf});
    if (s.decomp != null and s.decomp.? != 4) return gap(cx, l0, "DECOMP=2 and DECOMP=3 are not implemented (STAT-CAUSALMED-005)", .{});
    if (s.casecontrol) return gap(cx, l0, "CASECONTROL is not implemented (STAT-CAUSALMED-005)", .{});
    if (s.pall or s.pmedmod or s.poutcomemod or s.pshort or s.psummary) return gap(cx, l0, "the PALL, PMEDMOD, POUTCOMEMOD, PSHORT and PSUMMARY displays are not implemented (STAT-CAUSALMED-008)", .{});
    // VARDEF= (variances of continuous models), SINGULAR= (rank tolerance)
    // and NAMELEN= (effect names of the parameter tables) do not change the
    // binary-logit listing (SAS 9.4 probe 2026-11-29: VARDEF=N SINGULAR=1E-10
    // NAMELEN=40 gave the default listing).
    if (kind != .binary) {
        if (cols[s.outcome].type != .num) return gap(cx, l0, "a character outcome variable that is not a CLASS variable is not verified", .{});
        if (s.freq != null or s.weight != null) return gap(cx, l0, "FREQ or WEIGHT with a continuous or count outcome is not verified (STAT-CAUSALMED-004)", .{});
        if (kind == .normal and s.vardef != .df) return gap(cx, l0, "VARDEF= other than DF with a continuous outcome is not verified (STAT-CAUSALMED-004)", .{});
        if (s.decomp != null) return gap(cx, l0, "DECOMP with a continuous or count outcome is not implemented (STAT-CAUSALMED-004)", .{});
        if (s.evaluations.len > 0) return gap(cx, l0, "EVALUATE with a continuous or count outcome is not implemented (STAT-CAUSALMED-004/-007)", .{});
    }
    // Continuous mediator (normal-identity mediator model, p.2388) and
    // continuous treatment (t1/t0 = mean +- 0.5, p.2389): verified against
    // SAS 9.4 (probe 2026-11-29) with the plain PROC statement only.
    const m_cont = classIndex(&s, s.mediator) == null;
    const t_cont = classIndex(&s, s.treatment) == null;
    if (m_cont or t_cont) {
        for ([_]usize{ s.mediator, s.treatment }) |ci| if (classIndex(&s, ci) == null and cols[ci].type != .num)
            return gap(cx, l0, "a character mediator or treatment variable ({s}) that is not a CLASS variable is not verified", .{cols[ci].name});
        if (kind == .poisson) return gap(cx, l0, "a continuous mediator or treatment with a Poisson outcome is not verified (STAT-CAUSALMED-003)", .{});
        if (s.freq != null or s.weight != null) return gap(cx, l0, "FREQ or WEIGHT with a continuous mediator or treatment is not verified (STAT-CAUSALMED-003)", .{});
        if (s.decomp != null) return gap(cx, l0, "DECOMP with a continuous mediator or treatment is not verified (STAT-CAUSALMED-003/-005)", .{});
        if (s.evaluations.len > 0) return gap(cx, l0, "EVALUATE with a continuous mediator or treatment is not implemented (STAT-CAUSALMED-007)", .{});
        if (s.vardef != .df) return gap(cx, l0, "VARDEF= other than DF with a continuous mediator or treatment is not verified (STAT-CAUSALMED-003)", .{});
    }
    for (s.covars) |ci| if (classIndex(&s, ci) == null and cols[ci].type != .num)
        return cx.diags.fail(error.ParseError, l0, "Variable {s} in the COVAR statement must be numeric or a CLASS variable.", .{cols[ci].name});
    for (s.evaluations) |ev| if (ev.mstar_key) |key| {
        const is_med = if (ds.indexOf(key)) |ci| ci == s.mediator else false;
        if (!is_med and !eq(key, "_mediator") and !eq(key, "_mstar")) return gap(cx, ev.line, "EVALUATE assignments other than the mediator level are not implemented (STAT-CAUSALMED-007)", .{});
    };

    for (groups) |grp| {
        const rows = grp.rows;
        const used = try a.alloc(bool, rows.len);
        const freq = try a.alloc(f64, rows.len);
        const wts = try a.alloc(f64, rows.len);
        for (rows, 0..) |row, r| {
            const u = rowUsed(&s, row);
            used[r] = u.used;
            freq[r] = if (u.used) u.f else 0;
            wts[r] = u.w;
        }
        const counts = select(&s, rows);
        if (counts.used == 0) {
            // SAS 9.4 (probe 2026-11-29, BY group whose outcome is all
            // missing) prints self-contradictory tables (0 outcome levels yet
            // 200 observations used) and then stops with "ERROR: Insufficient
            // memory to complete the CAUSALMED procedure.". That output is not
            // reproduced: the step stops loudly here instead (rc 2 as in SAS).
            return gap(cx, l0, "a BY group without valid observations is not supported (SAS 9.4 itself stops with an insufficient-memory error)", .{});
        }
        // CLASS levels over the used observations, FORMATTED order, then
        // reversed by CLASS /DESCENDING.
        const class_lv = try a.alloc(levels.Levels, s.class.len);
        for (s.class, 0..) |ci, k| {
            // ORDER= (RORDER= for the outcome, p.2378), then CLASS /DESCENDING;
            // the PROC DESCENDING option reverses the outcome and mediator
            // again (SAS 9.4 probe 2026-11-29: both listed 1 0, the treatment
            // and covariates kept 0 1 / 1 2 3).
            // CLASS ORDER= overrides PROC ORDER=; then DESCENDING (variable or
            // global), then REF= moves the reference level to the end.
            const co = s.class_opts[k];
            if (co.order != null and ci == s.outcome) return gap(cx, l0, "a CLASS ORDER= option for the outcome variable (with RORDER=) is not verified", .{});
            const ord = co.order orelse if (ci == s.outcome) s.rorder else s.order;
            var lv = try levels.build(a, ds, rows, ci, .{ .order = levelOrder(ord), .include_rows = used, .frequencies = freq, .missing = if (co.missing) .include else .exclude });
            // TRUNCATE only changes levels whose formatted value is longer
            // than n characters; that merging is not implemented.
            if (s.class_truncate) |tn| for (lv.levels) |l| if (levelLabel(l).len > tn) return gap(cx, l0, "CLASS TRUNCATE= with a formatted value longer than {d} characters is not implemented", .{tn});
            // DESCENDING with ORDER=FREQ (SAS 9.4 probes 2026-11-29): ascending
            // frequency with tied levels kept in ascending internal order
            // (counts 133/134/133 for 1/2/3 list 1 3 2; four tied levels
            // list 1 2 3 4 with and without DESCENDING).
            if (co.desc) {
                if (ord == .freq) try freqAscending(a, &lv) else try reversed(a, &lv);
            }
            if (s.descending and (ci == s.outcome or ci == s.mediator)) {
                if (co.ref != .last) return gap(cx, l0, "PROC DESCENDING together with a CLASS REF= option on the outcome or mediator is not verified", .{});
                try reversed(a, &lv);
            }
            if (!co.missing) for (lv.levels) |l| if (l.value == .num and std.math.isNan(l.value.num)) return gap(cx, l0, "missing CLASS levels without the MISSING option are not verified", .{});
            switch (co.ref) {
                .last => {},
                .first => try moveToEnd(a, &lv, 0),
                .level => |want| {
                    var found: ?usize = null;
                    for (lv.levels, 0..) |l, j| if (std.mem.eql(u8, levelLabel(l), std.mem.trim(u8, want, " "))) {
                        found = j;
                    };
                    // SAS 9.4 probe 2026-11-29 (g(ref='9')).
                    if (found == null) return cx.diags.fail(error.ParseError, l0, "Invalid reference value for {s}.", .{cols[ci].name});
                    try moveToEnd(a, &lv, found.?);
                },
            }
            class_lv[k] = lv;
        }
        const roles = [_]usize{ s.outcome, s.mediator, s.treatment };
        var role_w: [3][]f64 = undefined;
        for (roles, 0..) |ci, k| {
            if ((k == 0 and kind != .binary) or (k == 1 and m_cont) or (k == 2 and t_cont)) {
                role_w[k] = &.{};
                continue;
            }
            const lv = class_lv[classIndex(&s, ci).?];
            // SAS 9.4 (probe 2026-11-29) prints Model Information and Class
            // Level Information before these errors; only the error is kept.
            const role_name = [_][]const u8{ "response", "mediator", "treatment" };
            if (lv.levels.len > 2) return cx.diags.fail(error.ParseError, l0, "PROC CAUSALMED does not support categorical {s} variable ({s}) with more than 2 class levels.", .{ role_name[k], cols[ci].name });
            if (lv.levels.len != 2) return gap(cx, l0, "a {s} variable with {d} levels is not implemented (only binary roles: STAT-CAUSALMED-002/-003)", .{ cols[ci].name, lv.levels.len });
            role_w[k] = try a.alloc(f64, 2);
            @memset(role_w[k], 0);
            for (rows, 0..) |_, r| if (used[r]) {
                role_w[k][lv.row_to_level[r].?] += wts[r];
            };
        }
        // Covariate means c0 (p.2387): weighted by FREQ x WEIGHT (SAS 9.4
        // probe 2026-11-29: unweighted means missed the WEIGHT run in the
        // fourth digit; FREQ*WEIGHT means match every digit).
        // Design: event indicators (first level = event / treatment t1, p.2389),
        // then the covariates (CLASS: reference coding, last level dropped; the
        // fitted values and every effect are coding-invariant).
        // Covariate design (p.2384): every COVAR effect in GLM coding (a
        // CLASS variable contributes one indicator per level, crossed effects
        // the products), then columns linearly dependent on the preceding
        // ones are dropped per model, as the GLM sweep does. For main
        // effects this is reference coding with the last level dropped; the
        // fitted values and every effect depend only on the column span.
        var n_fit: usize = 0;
        for (rows, 0..) |_, r| if (used[r] and wts[r] > 0) {
            n_fit += 1;
        };
        var nc: usize = 0;
        for (s.covar_effects) |term| {
            var w: usize = 1;
            for (term) |ci| if (classIndex(&s, ci)) |k| {
                w *= class_lv[k].levels.len;
            };
            nc += w;
        }
        const cfull = try a.alloc(f64, n_fit * nc);
        const lo: levels.Levels = if (kind == .binary) class_lv[classIndex(&s, s.outcome).?] else undefined;
        const lm: levels.Levels = if (m_cont) undefined else class_lv[classIndex(&s, s.mediator).?];
        const lt: levels.Levels = if (t_cont) undefined else class_lv[classIndex(&s, s.treatment).?];
        const nbo: usize = if (s.interaction) 4 else 3;
        const bo = try a.alloc(f64, n_fit * nbo);
        const yo = try a.alloc(f64, n_fit);
        const ym = try a.alloc(f64, n_fit);
        const ff = try a.alloc(f64, n_fit);
        const ww = try a.alloc(f64, n_fit);
        var fsum: f64 = 0;
        {
            var n: usize = 0;
            for (rows, 0..) |row, r| {
                if (!used[r] or !(wts[r] > 0)) continue;
                const y: f64 = if (kind != .binary) row[s.outcome].num else if (lo.row_to_level[r].? == 0) 1 else 0;
                if (kind == .poisson and y < 0) return gap(cx, l0, "a negative Poisson response value (outside the support) is not verified", .{});
                const m: f64 = if (m_cont) row[s.mediator].num else if (lm.row_to_level[r].? == 0) 1 else 0;
                const t: f64 = if (t_cont) row[s.treatment].num else if (lt.row_to_level[r].? == 0) 1 else 0;
                const b = bo[n * nbo ..][0..nbo];
                b[0] = 1;
                b[1] = t;
                b[2] = m;
                if (s.interaction) b[3] = t * m;
                const cr = cfull[n * nc ..][0..nc];
                var c: usize = 0;
                for (s.covar_effects) |term| {
                    // Columns of this term: the CLASS levels in mixed radix
                    // (first variable slowest) times the continuous values.
                    var width: usize = 1;
                    var cont: f64 = 1;
                    var cell: usize = 0;
                    for (term) |ci| {
                        if (classIndex(&s, ci)) |k| {
                            const nl = class_lv[k].levels.len;
                            width *= nl;
                            cell = cell * nl + class_lv[k].row_to_level[r].?;
                        } else cont *= row[ci].num;
                    }
                    for (0..width) |j| cr[c + j] = if (j == cell) cont else 0;
                    c += width;
                }
                fsum += freq[r] * wts[r];
                yo[n] = y;
                ym[n] = m;
                ff[n] = freq[r];
                ww[n] = wts[r];
                n += 1;
            }
        }
        const keep_o = try independentColumns(a, bo, nbo, nbo, cfull, nc, n_fit, ff, ww);
        const keep_m = try independentColumns(a, bo, nbo, 2, cfull, nc, n_fit, ff, ww);
        const po: usize = nbo + keep_o.len;
        const pm: usize = 2 + keep_m.len;
        const xo = try a.alloc(f64, n_fit * po);
        const xm = try a.alloc(f64, n_fit * pm);
        const cbar = try a.alloc(f64, keep_m.len);
        @memset(cbar, 0);
        for (0..n_fit) |r| {
            const b = bo[r * nbo ..][0..nbo];
            const cr = cfull[r * nc ..][0..nc];
            const ro = xo[r * po ..][0..po];
            const rm = xm[r * pm ..][0..pm];
            @memcpy(ro[0..nbo], b);
            rm[0] = 1;
            rm[1] = b[1];
            for (keep_o, 0..) |j, k| ro[nbo + k] = cr[j];
            for (keep_m, 0..) |j, k| {
                rm[2 + k] = cr[j];
                cbar[k] += ff[r] * ww[r] * cr[j];
            }
        }
        for (cbar) |*c| c.* /= fsum;
        // The listing needs the fully converged MLE: SAS 9.4 matches it to
        // every displayed digit (BIRTHWGT and the invented-data runs), while
        // stopping at GCONV=1E-8 or 1E-12 moved the poorly determined T*M
        // coefficient enough to change the fifth significant digit of the
        // interaction percentages. Iterate until the GCONV metric is at the
        // floating-point floor.
        const opts: logit.Options = .{ .gconv = 1e-20, .max_iterations = 100, .return_incomplete = true };
        const fo: OFit = switch (kind) {
            .binary => blk: {
                const f = logit.fitWeighted(a, xo, yo, n_fit, po, ff, if (s.weight != null) ww else null, opts) catch |err| switch (err) {
                    error.OutOfMemory => return error.OutOfMemory,
                    else => return gap(cx, l0, "an outcome model that cannot be fitted (singular or separated) is not verified", .{}),
                };
                break :blk .{ .coefficients = f.coefficients, .covariance = f.covariance, .converged = f.converged or f.stop.metric < 1e-12 };
            },
            .normal => (try fitNormal(a, xo, yo, n_fit, po, ff, false)) orelse return gap(cx, l0, "an outcome model that cannot be fitted (singular) is not verified", .{}),
            .poisson => (try fitPoisson(a, xo, yo, n_fit, po, ff)) orelse return gap(cx, l0, "a Poisson outcome model that cannot be fitted (singular or not converged) is not verified", .{}),
        };
        const fm: logit.Fit = if (m_cont) blk: {
            const f = (try fitNormal(a, xm, ym, n_fit, pm, ff, false)) orelse return gap(cx, l0, "a mediator model that cannot be fitted (singular) is not verified", .{});
            break :blk .{ .coefficients = f.coefficients, .covariance = f.covariance, .probabilities = &.{}, .log_likelihood = 0, .null_log_likelihood = 0, .score_test = 0, .iterations = 0 };
        } else logit.fitWeighted(a, xm, ym, n_fit, pm, ff, if (s.weight != null) ww else null, opts) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return gap(cx, l0, "a mediator model that cannot be fitted (singular or separated) is not verified", .{}),
        };
        // Treatment levels (p.2389) and the controlled mediator level
        // (p.2389: the sample mean of a continuous mediator); the residual
        // variance of a continuous mediator (ML, SSE / n) for the
        // rare-outcome formulas.
        var design: eff.Design = .{ .mcont = m_cont };
        var mstar0: f64 = 0;
        {
            var tsum: f64 = 0;
            var msum: f64 = 0;
            var sse: f64 = 0;
            for (0..n_fit) |r| {
                tsum += ff[r] * xm[r * pm + 1];
                msum += ff[r] * ym[r];
                if (m_cont) {
                    var e = ym[r];
                    for (0..pm) |j| e -= xm[r * pm + j] * fm.coefficients[j];
                    sse += ff[r] * e * e;
                }
            }
            if (t_cont) {
                design.t1 = tsum / fsum + 0.5;
                design.t0 = tsum / fsum - 0.5;
            }
            if (m_cont) {
                mstar0 = msum / fsum;
                // SAS 9.4 probe 2026-11-29: the ML variance SSE / n with
                // Var = 2 s2^2 / n matched every token of two binary-outcome
                // runs; SSE / (n - p) or a fixed s2 did not.
                design.s2 = sse / fsum;
                design.var_s2 = 2 * design.s2 * design.s2 / fsum;
            }
        }
        const close = struct {
            fn f(r: logit.Fit) bool {
                return r.converged or r.stop.metric < 1e-12;
            }
        }.f;
        if (!fo.converged or !close(fm)) return gap(cx, l0, "a mediator or outcome model that does not converge is not verified", .{});
        // q = (theta_t, theta_m, theta_tm, eta0, beta_t); eta0 = beta0 + beta_c'cbar.
        var q: [eff.n_params]f64 = .{ fo.coefficients[1], fo.coefficients[2], if (s.interaction) fo.coefficients[3] else 0, 0, fm.coefficients[1] };
        var lvec = try a.alloc(f64, pm);
        @memset(lvec, 0);
        lvec[0] = 1;
        for (cbar, 0..) |c, j| lvec[2 + j] = c;
        for (0..pm) |j| q[3] += lvec[j] * fm.coefficients[j];
        var cov = [_]f64{0} ** (eff.n_params * eff.n_params);
        const oi = [_]usize{ 1, 2, 3 };
        const no: usize = if (s.interaction) 3 else 2;
        for (0..no) |i| for (0..no) |j| {
            cov[i * eff.n_params + j] = fo.covariance[oi[i] * po + oi[j]];
        };
        // Cov(eta0, eta0), Cov(eta0, beta_t), Var(beta_t).
        var v00: f64 = 0;
        var v01: f64 = 0;
        for (0..pm) |i| {
            for (0..pm) |j| v00 += lvec[i] * fm.covariance[i * pm + j] * lvec[j];
            v01 += lvec[i] * fm.covariance[i * pm + 1];
        }
        cov[3 * eff.n_params + 3] = v00;
        cov[3 * eff.n_params + 4] = v01;
        cov[4 * eff.n_params + 3] = v01;
        cov[4 * eff.n_params + 4] = fm.covariance[1 * pm + 1];

        if (kind == .binary) try cx.diags.note(l0, "PROC CAUSALMED is modeling the probability that {s}='{s}' in the outcome model.", .{ cols[s.outcome].name, levelLabel(lo.levels[0]) });
        if (!m_cont) try cx.diags.note(l0, "PROC CAUSALMED is modeling the probability that {s}='{s}' in the mediator model.", .{ cols[s.mediator].name, levelLabel(lm.levels[0]) });
        if (s.noprint) continue;
        const by_row: ?[]const Value = if (s.by_cols.len > 0) rows[0] else null;

        // Page 1: Model Information, counts, Class Level Information, profiles.
        try out.appendSlice(a, page_mark);
        if (by_row) |row| try byLine(a, out, ds, row, s.by_cols);
        try heading(a, out);
        try modelInfo(a, out, &s, ds, kind);
        try out.appendSlice(a, "\n\n");
        var count_rows: std.ArrayList(struct { []const u8, f64 }) = .empty;
        try count_rows.appendSlice(a, &.{ .{ "Number of Observations Read", @floatFromInt(counts.read) }, .{ "Number of Observations Used", @floatFromInt(counts.used) } });
        if (s.freq != null) try count_rows.appendSlice(a, &.{ .{ "Sum of Frequencies Read", counts.freq_read }, .{ "Sum of Frequencies Used", counts.freq_used } });
        if (s.weight != null) try count_rows.appendSlice(a, &.{ .{ "Sum of Weights Read", counts.weight_read }, .{ "Sum of Weights Used", counts.weight_used } });
        for (count_rows.items) |cr| {
            if (cr[1] != @floor(cr[1])) return gap(cx, l0, "a fractional frequency or weight sum display is not verified", .{});
            try pad(a, out, cr[0], 27, false);
            try pad(a, out, try numText(a, cr[1]), 12, true);
            try endLine(a, out);
        }
        // Class Level Information: every CLASS variable, CLASS order.
        var nw: usize = 5;
        var valw: usize = 6;
        const texts = try a.alloc([]const u8, s.class.len);
        for (s.class, 0..) |ci, k| {
            nw = @max(nw, cols[ci].name.len);
            var b: Out = .empty;
            for (class_lv[k].levels, 0..) |l, j| {
                if (j > 0) try b.append(a, ' ');
                try b.appendSlice(a, levelLabel(l));
            }
            texts[k] = b.items;
            // SAS 9.4 reference: the Values column is one wider than the
            // longest list ("White Native Hispanic Black Asian ").
            valw = @max(valw, b.items.len + 1);
        }
        if (s.class.len > 0) {
            try out.appendSlice(a, "\n\n");
            try centered(a, out, "Class Level Information", nw + 4 + 8 + 4 + valw, false);
            try out.appendSlice(a, " \n");
            try pad(a, out, "Class", nw + 4, false);
            try pad(a, out, "Levels", 8, true);
            try out.appendSlice(a, "    Values\n\n");
        }
        for (s.class, 0..) |ci, k| {
            try pad(a, out, cols[ci].name, nw + 4, false);
            try pad(a, out, try numText(a, @floatFromInt(class_lv[k].levels.len)), 8, true);
            try out.appendNTimes(a, ' ', 4);
            try pad(a, out, texts[k], valw, false);
            try out.append(a, '\n');
        }
        const weighted = s.weight != null;
        if (kind == .binary) try renderProfile(cx, out, "Response Profile", cols[s.outcome].name, .{ .lv = lo, .weight = role_w[0] }, weighted, try std.fmt.allocPrint(a, "Outcome probability modeled is {s}='{s}'.", .{ cols[s.outcome].name, levelLabel(lo.levels[0]) }));
        if (!m_cont) try renderProfile(cx, out, "Mediator Profile", cols[s.mediator].name, .{ .lv = lm, .weight = role_w[1] }, weighted, try std.fmt.allocPrint(a, "Mediator probability modeled is {s}='{s}'.", .{ cols[s.mediator].name, levelLabel(lm.levels[0]) }));
        if (!t_cont) try renderProfile(cx, out, "Treatment Profile", cols[s.treatment].name, .{ .lv = lt, .weight = role_w[2] }, weighted, null);

        // p.2389: the default controlled mediator level is the last level
        // (indicator 0).
        const decomp = s.decomp != null;
        try renderEffects(cx, out, &s, ds, by_row, q, cov, design, mstar0, null, decomp, kind);
        for (s.evaluations) |ev| {
            const mstar: f64 = switch (ev.mstar) {
                .default, .last => 0,
                .first => 1,
                .level => |want| blk: {
                    for (lm.levels, 0..) |l, k| if (std.mem.eql(u8, levelLabel(l), std.mem.trimEnd(u8, want, " "))) break :blk if (k == 0) 1 else 0;
                    return gap(cx, ev.line, "an EVALUATE mediator level '{s}' that is not a level of {s} is not verified", .{ want, cols[s.mediator].name });
                },
            };
            try renderEffects(cx, out, &s, ds, by_row, q, cov, design, mstar, ev.label, decomp and !ev.nodecomp, kind);
        }
    }
}
