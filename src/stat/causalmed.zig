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
//! ponytail: no listing yet. Every table of the default listing depends on the
//! mediator / outcome model fits and the effect estimation (STAT-CAUSALMED-002,
//! -003, -004, -007), so after a complete parse and observation selection the
//! step ends in a loud D-009 gap and prints NOTHING; no partial or approximate
//! numbers are ever displayed.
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
    freq: ?usize = null,
    weight: ?usize = null,
    by_cols: []const usize = &.{},
    by_desc: []const bool = &.{},
    notsorted: bool = false,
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
    var covars: std.ArrayList(usize) = .empty;
    var model_seen = false;
    var mediator_seen = false;
    var covar_seen = false;
    var model_effects: std.ArrayList(usize) = .empty;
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
            while (j < end and !at(t, j, .slash)) {
                if (!at(t, j, .name)) return invalid(cx, t, j);
                try appendDistinct(a, &class, try column(cx, ds, t[j], "CLASS"));
                j += 1;
                if (at(t, j, .lparen)) j = proc.skipParen(t, j);
            }
            // CLASS options (pp.2382-2383) are parsed by STAT-CAUSALMED-003;
            // their effect is reached only through the fits, which gap below.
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
            var prev_op = true;
            while (j < end and !at(t, j, .slash)) {
                if (at(t, j, .name)) {
                    try model_effects.append(a, try column(cx, ds, t[j], "MODEL"));
                    prev_op = false;
                } else if ((at(t, j, .star) or at(t, j, .pipe)) and !prev_op) {
                    s.interaction = true;
                    prev_op = true;
                } else return invalid(cx, t, j);
                j += 1;
            }
            if (prev_op) return invalid(cx, t, j);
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
            while (j < end) {
                if (at(t, j, .name)) {
                    try appendDistinct(a, &covars, try column(cx, ds, t[j], "COVAR"));
                } else if (!(at(t, j, .star) or at(t, j, .pipe) or at(t, j, .lparen) or at(t, j, .rparen) or at(t, j, .at) or at(t, j, .number))) return invalid(cx, t, j);
                j += 1;
            }
        } else if (eq(word, "evaluate")) {
            // Assignments and options are STAT-CAUSALMED-007.
            if (!at(t, i + 1, .string)) return userErr(cx, l, "the EVALUATE statement requires a quoted label", .{});
            s.evaluate += 1;
        } else if (eq(word, "freq") or eq(word, "weight")) {
            const is_freq = eq(word, "freq");
            if (end != i + 2 or !at(t, i + 1, .name)) return userErr(cx, l, "the {s} statement takes exactly one variable", .{word});
            // SAS 9.4 (verified): "Only one FREQ statement is allowed."; a
            // second WEIGHT statement is not verified.
            if (is_freq and s.freq != null) return cx.diags.fail(error.ParseError, l, "Only one FREQ statement is allowed.", .{});
            if (!is_freq and s.weight != null) return gap(cx, l, "a second WEIGHT statement is not verified", .{});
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
    for (model_effects.items) |ci| if (ci != s.treatment and ci != s.mediator)
        return userErr(cx, l0, "MODEL effect {s} is neither the treatment nor the mediator variable", .{ds.columns.items[ci].name});
    if (!has(model_effects.items, s.treatment) or !has(model_effects.items, s.mediator))
        return userErr(cx, l0, "the MODEL effects must contain the treatment and mediator variables of the MEDIATOR statement", .{});
    if (s.outcome == s.treatment or s.outcome == s.mediator) return userErr(cx, l0, "the outcome variable must differ from the treatment and mediator variables", .{});
    for (covars.items) |ci| if (ci == s.outcome or ci == s.treatment or ci == s.mediator)
        return userErr(cx, l0, "COVAR variable {s} is also the outcome, treatment or mediator variable", .{ds.columns.items[ci].name});
    const pb = try bys.resolve(a, ds, cx.diags);
    const cols = try a.alloc(usize, pb.names.len);
    for (pb.names, 0..) |n, k| cols[k] = ds.indexOf(n).?;
    s.by_cols = cols;
    s.by_desc = pb.desc;
    s.notsorted = pb.notsorted;
    s.class = class.items;
    s.covars = covars.items;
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
pub fn select(s: *const Spec, rows: []const []const Value) Counts {
    var c: Counts = .{ .read = rows.len };
    for (rows) |row| {
        var ok = !selection.missing(row[s.outcome]) and !selection.missing(row[s.treatment]) and !selection.missing(row[s.mediator]);
        for (s.covars) |ci| ok = ok and !selection.missing(row[ci]);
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

pub fn run(cx: proc.ProcCtx, out: *Out, toks: []const Token) diag.Error!void {
    _ = out;
    const a = cx.arena;
    const s = try parse(cx, toks);
    const ds = s.input.ds;
    const l0 = line(toks, 0);
    // BY sorting is checked (an unsorted input is a user error) before the gap.
    const groups = try by.checkedSlices(a, ds, s.by_cols, s.by_desc, s.notsorted, cx.diags);
    var total: Counts = .{};
    for (groups) |grp| {
        const c = select(&s, grp.rows);
        total.read += c.read;
        total.used += c.used;
        if (c.used == 0 and s.by_cols.len > 0) return gap(cx, l0, "a BY group without valid observations is not verified", .{});
    }
    // SAS 9.4 (verified, WHERE selecting nothing): this error and no output.
    if (total.used == 0) return cx.diags.fail(error.ParseError, l0, "No valid observations due to invalid or missing values in the outcome, mediator, treatment, explanatory, weight, or frequency variable.", .{});
    return gap(cx, l0, "causal mediation model fitting and effect estimation are not implemented (STAT-CAUSALMED-002/-003/-004/-007); {d} observations read, {d} used in {d} BY group(s); no output is printed", .{ total.read, total.used, groups.len });
}
