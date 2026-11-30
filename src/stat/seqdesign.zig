//! PROC SEQDESIGN (SAS/STAT 15.4 ch.110): the PROC SEQDESIGN, `label:` DESIGN
//! and SAMPLESIZE statements, their documented options, defaults and
//! value sets (STAT-SEQDESIGN-001, "Syntax", pp.8927-8937 printed /
//! PDF pp.8939-8949).
//!
//! The procedure reads no input data set: every design parameter comes from
//! the statements, so the "input contract" is the statement contract. The
//! group sequential computation (boundaries by recursive multivariate normal
//! integration, sample sizes, every listing table and plot) is owned by
//! STAT-SEQDESIGN-002..013 and is a loud D-009 gap: a step that validates
//! cleanly still stops with rc 2 and prints nothing, never an approximate
//! boundary.
//!
//! Classification: valid SAS that is not implemented, or input whose SAS
//! behavior is not verified (a repeated option other than ALTREF=), is a gap
//! (rc 2); a missing required statement or
//! option, an unknown option and a value outside a documented value set or
//! range are user errors (rc 1).
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const lex = @import("../lexer.zig");
const Out = std.ArrayList(u8);
const eq = std.ascii.eqlIgnoreCase;
const T = []const lex.Token;

pub const Scale = enum { mle, score, stdz, pvalue };
pub const Alt = enum { lower, upper, twosided };
pub const Stop = enum { accept, reject, both };
pub const Key = enum { alpha, beta, both, none };
pub const Method = enum { whitehead, errfuncgamma, errfuncobf, errfuncpoc, errfuncpow, errspend, hp, obf, poc, pow, tri, uni };
/// The boundary a METHOD(boundary)= applies to (p.8935); REJECT/ACCEPT are
/// the documented synonyms of ALPHA/BETA.
pub const Which = enum { all, alpha, lower_alpha, upper_alpha, beta, lower_beta, upper_beta };
pub const Model = enum { inputnobs, inputnevents, onesamplemean, onesamplefreq, twosamplemean, twosamplefreq, twosamplesurvival, reg, logistic, phreg };
pub const Plot = enum { all, asn, boundary, combinedboundary, errspend, none, power };
pub const HScale = enum { info, samplesize, stage };

pub const MethodSpec = struct { which: Which, method: Method, has_args: bool };

pub const PlotReq = struct { plot: Plot, hscale: ?HScale = null, cref: ?[]const f64 = null };

pub const Design = struct {
    label: ?[]const u8 = null,
    line: usize = 0,
    nstages: ?usize = null,
    alpha: f64 = 0.05,
    alpha_lower: ?f64 = null,
    alpha_upper: ?f64 = null,
    alt: Alt = .twosided,
    beta: f64 = 0.10,
    beta_lower: ?f64 = null,
    beta_upper: ?f64 = null,
    betaoverlap_adjust: bool = true,
    /// null = the documented default, which depends on ALTREF=/MAXINFO= and
    /// the method (p.8933); resolved by the computation tickets.
    boundarykey: ?Key = null,
    /// null = INFO=EQUAL; otherwise the INFO=CUM( ) relative levels.
    info_cum: ?[]const f64 = null,
    methods: []const MethodSpec = &.{},
    stop: Stop = .reject,
    betaboundary_binding: bool = true,
};

pub const Spec = struct {
    altref: ?f64 = null,
    altref_lower: ?f64 = null,
    altref_upper: ?f64 = null,
    bscale: Scale = .stdz,
    maxinfo: ?f64 = null,
    errspend: bool = false,
    pss: ?[]const f64 = null,
    stopprob: ?[]const f64 = null,
    /// PLOTS= given; `plots_only` = PLOTS(ONLY); empty `plot_reqs` = default.
    plots: bool = false,
    plots_only: bool = false,
    plot_reqs: []const PlotReq = &.{},
    designs: []const Design = &.{},
    samplesize: ?Model = null,
    ceiladj_include: ?bool = null,
};

/// PSS/STOPPROB default CREF= list (p.8929).
pub const default_cref = [_]f64{ 0, 0.5, 1.0, 1.5 };

fn at(t: T, i: usize, tag: lex.Tag) bool {
    return i < t.len and t[i].tag == tag;
}
fn kw(t: T, i: usize, text: []const u8) bool {
    return at(t, i, .name) and eq(t[i].text, text);
}
fn line(t: T, i: usize) usize {
    return if (i < t.len) t[i].line else if (t.len > 0) t[t.len - 1].line else 0;
}
fn invalid(cx: proc.ProcCtx, t: T, i: usize) diag.Error {
    return cx.diags.fail(error.ParseError, line(t, i), "PROC SEQDESIGN: invalid option or token {s}", .{if (i < t.len and t[i].text.len > 0) t[i].text else "<end or operator>"});
}
fn badValue(cx: proc.ProcCtx, t: T, i: usize, comptime allowed: []const u8) diag.Error {
    return cx.diags.fail(error.ParseError, line(t, i), "PROC SEQDESIGN: {s}= must be " ++ allowed, .{t[i].text});
}
fn pick(comptime E: type, t: T, i: usize, names: []const struct { []const u8, E }) ?E {
    if (!at(t, i, .name)) return null;
    for (names) |p| if (eq(t[i].text, p[0])) return p[1];
    return null;
}
fn number(t: T, i: usize) ?struct { v: f64, next: usize } {
    var j = i;
    var sign: f64 = 1;
    if (at(t, j, .minus)) {
        sign = -1;
        j += 1;
    } else if (at(t, j, .plus)) j += 1;
    if (!at(t, j, .number)) return null;
    const v = std.fmt.parseFloat(f64, t[j].text) catch return null;
    return .{ .v = sign * v, .next = j + 1 };
}
/// One or more numbers (CREF=, INFO=CUM( )).
fn numbers(cx: proc.ProcCtx, t: T, i: usize, into: *std.ArrayList(f64)) diag.Error!usize {
    var j = i;
    while (number(t, j)) |r| {
        try into.append(cx.arena, r.v);
        j = r.next;
        if (at(t, j, .comma)) j += 1;
    }
    if (into.items.len == 0) return cx.diags.fail(error.ParseError, line(t, i), "PROC SEQDESIGN: a list of numbers is required", .{});
    return j;
}
/// Index just past the balanced parenthesis group opening at `i`.
fn skipParens(cx: proc.ProcCtx, t: T, i: usize) diag.Error!usize {
    var depth: usize = 0;
    var j = i;
    while (j < t.len and !at(t, j, .semicolon)) : (j += 1) {
        if (at(t, j, .lparen)) depth += 1;
        if (at(t, j, .rparen)) {
            depth -= 1;
            if (depth == 0) return j + 1;
        }
    }
    return cx.diags.fail(error.ParseError, line(t, i), "PROC SEQDESIGN: unbalanced parentheses", .{});
}
/// A probability strictly inside (0, 1).
fn prob(cx: proc.ProcCtx, t: T, i: usize, name: []const u8) diag.Error!struct { v: f64, next: usize } {
    const r = number(t, i) orelse return cx.diags.fail(error.ParseError, line(t, i), "PROC SEQDESIGN: {s}= requires a number", .{name});
    if (!(r.v > 0 and r.v < 1)) return cx.diags.fail(error.ParseError, line(t, i), "PROC SEQDESIGN: {s}= must be between 0 and 1", .{name});
    return .{ .v = r.v, .next = r.next };
}
/// `( <LOWER=x> <UPPER=y> )` after ALTREF=, ALPHA=, BETA=.
fn lowerUpper(cx: proc.ProcCtx, t: T, i: usize, name: []const u8, is_prob: bool, lo: *?f64, up: *?f64) diag.Error!usize {
    if (!at(t, i, .lparen)) return i;
    var j = i + 1;
    while (!at(t, j, .rparen)) {
        const target = if (kw(t, j, "lower")) lo else if (kw(t, j, "upper")) up else return invalid(cx, t, j);
        if (!at(t, j + 1, .eq)) return invalid(cx, t, j + 1);
        if (target.* != null) return proc.failGap(cx.diags, line(t, j), "PROC SEQDESIGN: {s}( ) {s}= given more than once is not verified", .{ name, t[j].text });
        if (is_prob) {
            const r = try prob(cx, t, j + 2, name);
            target.* = r.v;
            j = r.next;
        } else {
            const r = number(t, j + 2) orelse return invalid(cx, t, j + 2);
            target.* = r.v;
            j = r.next;
        }
    }
    return j + 1;
}
/// `(CREF= c1 c2 ...)`; values must be >= 0 (p.8929).
fn cref(cx: proc.ProcCtx, t: T, i: usize) diag.Error!struct { v: ?[]const f64, next: usize } {
    if (!at(t, i, .lparen)) return .{ .v = null, .next = i };
    if (!kw(t, i + 1, "cref") or !at(t, i + 2, .eq)) return invalid(cx, t, i + 1);
    var l: std.ArrayList(f64) = .empty;
    const j = try numbers(cx, t, i + 3, &l);
    for (l.items) |c| if (c < 0) return cx.diags.fail(error.ParseError, line(t, i), "PROC SEQDESIGN: CREF= values must be nonnegative", .{});
    if (!at(t, j, .rparen)) return invalid(cx, t, j);
    return .{ .v = l.items, .next = j + 1 };
}

fn seenOnce(cx: proc.ProcCtx, seen: *std.StringHashMapUnmanaged(void), l: usize, stmt: []const u8, canon: []const u8, shown: []const u8) diag.Error!void {
    const key = try std.ascii.allocLowerString(cx.arena, canon);
    if ((try seen.getOrPut(cx.arena, key)).found_existing)
        return proc.failGap(cx.diags, l, "PROC SEQDESIGN: repeated {s} option {s} is not verified", .{ stmt, shown });
}

fn plotRequest(cx: proc.ProcCtx, t: T, i: usize, reqs: *std.ArrayList(PlotReq)) diag.Error!usize {
    const p = pick(Plot, t, i, &.{ .{ "all", .all }, .{ "asn", .asn }, .{ "boundary", .boundary }, .{ "combinedboundary", .combinedboundary }, .{ "errspend", .errspend }, .{ "none", .none }, .{ "power", .power } }) orelse
        return cx.diags.fail(error.ParseError, line(t, i), "PROC SEQDESIGN: PLOTS= request must be ALL, ASN, BOUNDARY, COMBINEDBOUNDARY, ERRSPEND, NONE or POWER", .{});
    var r: PlotReq = .{ .plot = p };
    var j = i + 1;
    if (at(t, j, .lparen)) switch (p) {
        .asn, .power => {
            const c = try cref(cx, t, j);
            r.cref = c.v;
            j = c.next;
        },
        .boundary, .combinedboundary, .errspend => {
            if (!kw(t, j + 1, "hscale") or !at(t, j + 2, .eq) or !at(t, j + 4, .rparen)) return invalid(cx, t, j + 1);
            const h = pick(HScale, t, j + 3, &.{ .{ "info", .info }, .{ "samplesize", .samplesize }, .{ "stage", .stage } }) orelse return invalid(cx, t, j + 3);
            // p.8930-8931: BOUNDARY allows INFO|SAMPLESIZE, ERRSPEND allows INFO|STAGE.
            if ((p == .boundary and h == .stage) or (p == .errspend and h == .samplesize))
                return cx.diags.fail(error.ParseError, line(t, j + 3), "PROC SEQDESIGN: HSCALE={s} is not valid for PLOTS={s}", .{ t[j + 3].text, t[i].text });
            r.hscale = h;
            j += 5;
        },
        else => return invalid(cx, t, j),
    };
    try reqs.append(cx.arena, r);
    return j;
}

fn procOptions(cx: proc.ProcCtx, t: T, start: usize, s: *Spec) diag.Error!usize {
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    var reqs: std.ArrayList(PlotReq) = .empty;
    var i = start;
    while (!at(t, i, .semicolon)) {
        if (!at(t, i, .name)) return invalid(cx, t, i);
        const o = t[i].text;
        const l = t[i].line;
        // SAS 9.4 (verified): a repeated ALTREF= is accepted, the last one wins.
        if (!eq(o, "altref")) try seenOnce(cx, &seen, l, "PROC SEQDESIGN", if (eq(o, "bscale")) "boundaryscale" else o, o);
        const valued = at(t, i + 1, .eq);
        if (eq(o, "altref") and valued) {
            const r = number(t, i + 2) orelse return badValue(cx, t, i, "a number");
            s.altref = r.v;
            s.altref_lower = null;
            s.altref_upper = null;
            i = try lowerUpper(cx, t, r.next, "ALTREF", false, &s.altref_lower, &s.altref_upper);
        } else if ((eq(o, "boundaryscale") or eq(o, "bscale")) and valued) {
            s.bscale = pick(Scale, t, i + 2, &.{ .{ "mle", .mle }, .{ "score", .score }, .{ "stdz", .stdz }, .{ "pvalue", .pvalue } }) orelse return badValue(cx, t, i, "MLE, SCORE, STDZ or PVALUE");
            i += 3;
        } else if (eq(o, "maxinfo") and valued) {
            const r = number(t, i + 2) orelse return badValue(cx, t, i, "a number");
            if (!(r.v > 0)) return badValue(cx, t, i, "a positive number");
            s.maxinfo = r.v;
            i = r.next;
        } else if (eq(o, "errspend")) {
            s.errspend = true;
            i += 1;
        } else if (eq(o, "pss") or eq(o, "stopprob")) {
            const c = try cref(cx, t, i + 1);
            const v = c.v orelse &default_cref;
            if (eq(o, "pss")) s.pss = v else s.stopprob = v;
            i = c.next;
        } else if (eq(o, "plots")) {
            s.plots = true;
            var j = i + 1;
            if (at(t, j, .lparen)) {
                if (!kw(t, j + 1, "only") or !at(t, j + 2, .rparen)) return invalid(cx, t, j + 1);
                s.plots_only = true;
                j += 3;
            }
            if (at(t, j, .eq)) {
                if (at(t, j + 1, .lparen)) {
                    j += 2;
                    while (!at(t, j, .rparen)) {
                        if (at(t, j, .semicolon) or j >= t.len) return invalid(cx, t, j);
                        j = try plotRequest(cx, t, j, &reqs);
                    }
                    j += 1;
                } else j = try plotRequest(cx, t, j + 1, &reqs);
            }
            i = j;
        } else if (eq(o, "data")) {
            // The procedure has no input data set (p.8927); SAS 9.4 reports
            // ERROR 22-322 / 202-322 here (verified).
            return cx.diags.fail(error.ParseError, l, "Syntax error, expecting one of the following: ;, ALTREF, BOUNDARYSCALE, ERRSPEND, MAXINFO, PLOTS, PSS, STOPPROB. PROC SEQDESIGN reads no input data set (DATA= is not an option)", .{});
        } else return invalid(cx, t, i);
    }
    s.plot_reqs = reqs.items;
    return i + 1;
}

fn methodKeyword(t: T, i: usize) ?Method {
    return pick(Method, t, i, &.{
        .{ "whitehead", .whitehead },   .{ "errfuncgamma", .errfuncgamma }, .{ "errfuncobf", .errfuncobf },
        .{ "errfuncpoc", .errfuncpoc }, .{ "errfuncpow", .errfuncpow },     .{ "errspend", .errspend },
        .{ "hp", .hp },                 .{ "haybittle", .hp },              .{ "peto", .hp },
        .{ "obf", .obf },               .{ "obrienfleming", .obf },         .{ "poc", .poc },
        .{ "pocock", .poc },            .{ "pow", .pow },                   .{ "power", .pow },
        .{ "tri", .tri },               .{ "triangular", .tri },            .{ "uni", .uni },
        .{ "unified", .uni },
    });
}

fn designStmt(cx: proc.ProcCtx, t: T, start: usize, d: *Design) diag.Error!usize {
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    var methods: std.ArrayList(MethodSpec) = .empty;
    var i = start;
    while (!at(t, i, .semicolon)) {
        if (!at(t, i, .name)) return invalid(cx, t, i);
        const o = t[i].text;
        const l = t[i].line;
        const v = i + 2;
        if (eq(o, "method")) {
            var which: Which = .all;
            var j = i + 1;
            if (at(t, j, .lparen)) {
                which = pick(Which, t, j + 1, &.{
                    .{ "alpha", .alpha },             .{ "reject", .alpha },           .{ "loweralpha", .lower_alpha },
                    .{ "lowerreject", .lower_alpha }, .{ "upperalpha", .upper_alpha }, .{ "upperreject", .upper_alpha },
                    .{ "beta", .beta },               .{ "accept", .beta },            .{ "lowerbeta", .lower_beta },
                    .{ "loweraccept", .lower_beta },  .{ "upperbeta", .upper_beta },   .{ "upperaccept", .upper_beta },
                }) orelse return invalid(cx, t, j + 1);
                if (!at(t, j + 2, .rparen)) return invalid(cx, t, j + 2);
                j += 3;
            }
            if (!at(t, j, .eq)) return invalid(cx, t, j);
            for (methods.items) |m| if (m.which == which)
                return proc.failGap(cx.diags, l, "PROC SEQDESIGN: METHOD= for the same boundary given more than once is not verified", .{});
            if (which == .all and methods.items.len > 0 or which != .all and methods.items.len > 0 and methods.items[0].which == .all)
                return proc.failGap(cx.diags, l, "PROC SEQDESIGN: METHOD= combined with METHOD(boundary)= is not verified", .{});
            const m = methodKeyword(t, j + 1) orelse return cx.diags.fail(error.ParseError, line(t, j + 1), "PROC SEQDESIGN: unknown METHOD= value {s}", .{if (j + 1 < t.len) t[j + 1].text else ""});
            var k = j + 2;
            const has_args = at(t, k, .lparen);
            if (m == .errspend and !has_args) return cx.diags.fail(error.ParseError, l, "PROC SEQDESIGN: METHOD=ERRSPEND requires ( numbers )", .{});
            if (has_args) {
                const takes = switch (m) {
                    .whitehead, .errfuncgamma, .errfuncpow, .errspend, .hp, .pow, .tri, .uni => true,
                    else => false,
                };
                if (!takes) return invalid(cx, t, k);
                // ponytail: method suboptions are kept unparsed; their values
                // only feed the boundary computation, which is a gap.
                k = try skipParens(cx, t, k);
            }
            try methods.append(cx.arena, .{ .which = which, .method = m, .has_args = has_args });
            i = k;
            continue;
        }
        try seenOnce(cx, &seen, l, "DESIGN", if (eq(o, "overlap")) "betaoverlap" else o, o);
        if (!at(t, i + 1, .eq)) return invalid(cx, t, i);
        if (eq(o, "nstages")) {
            const r = number(t, v) orelse return badValue(cx, t, i, "an integer");
            // SAS 9.4 message text for NSTAGES > 25 (verified).
            if (r.v > 25) return cx.diags.fail(error.ParseError, l, "The specified NSTAGES= value is larger than the maximum number of stages, 25.", .{});
            if (r.v != @floor(r.v) or r.v < 1) return badValue(cx, t, i, "an integer from 1 to 25");
            d.nstages = @intFromFloat(r.v);
            i = r.next;
        } else if (eq(o, "alpha")) {
            const r = try prob(cx, t, v, "ALPHA");
            d.alpha = r.v;
            i = try lowerUpper(cx, t, r.next, "ALPHA", true, &d.alpha_lower, &d.alpha_upper);
        } else if (eq(o, "beta")) {
            const r = try prob(cx, t, v, "BETA");
            d.beta = r.v;
            i = try lowerUpper(cx, t, r.next, "BETA", true, &d.beta_lower, &d.beta_upper);
        } else if (eq(o, "alt")) {
            d.alt = pick(Alt, t, v, &.{ .{ "lower", .lower }, .{ "upper", .upper }, .{ "twosided", .twosided } }) orelse return badValue(cx, t, i, "LOWER, UPPER or TWOSIDED");
            i += 3;
        } else if (eq(o, "betaoverlap") or eq(o, "overlap")) {
            d.betaoverlap_adjust = if (kw(t, v, "adjust")) true else if (kw(t, v, "noadjust")) false else return badValue(cx, t, i, "ADJUST or NOADJUST");
            i += 3;
        } else if (eq(o, "boundarykey")) {
            d.boundarykey = pick(Key, t, v, &.{ .{ "alpha", .alpha }, .{ "beta", .beta }, .{ "both", .both }, .{ "none", .none } }) orelse return badValue(cx, t, i, "ALPHA, BETA, BOTH or NONE");
            i += 3;
        } else if (eq(o, "info")) {
            if (kw(t, v, "equal")) {
                i += 3;
            } else if (kw(t, v, "cum") and at(t, v + 1, .lparen)) {
                var l2: std.ArrayList(f64) = .empty;
                const j = try numbers(cx, t, v + 2, &l2);
                if (!at(t, j, .rparen)) return invalid(cx, t, j);
                for (l2.items, 0..) |x, k| if (!(x > 0) or (k > 0 and !(x > l2.items[k - 1])))
                    return cx.diags.fail(error.ParseError, l, "PROC SEQDESIGN: INFO=CUM( ) levels must be positive and increasing", .{});
                d.info_cum = l2.items;
                i = j + 1;
            } else return badValue(cx, t, i, "EQUAL or CUM( numbers )");
        } else if (eq(o, "stop")) {
            d.stop = pick(Stop, t, v, &.{ .{ "accept", .accept }, .{ "reject", .reject }, .{ "both", .both } }) orelse return badValue(cx, t, i, "ACCEPT, REJECT or BOTH");
            i += 3;
            if (at(t, i, .lparen)) {
                if (d.stop != .both or !kw(t, i + 1, "betaboundary") or !at(t, i + 2, .eq) or !at(t, i + 4, .rparen)) return invalid(cx, t, i);
                d.betaboundary_binding = if (kw(t, i + 3, "binding")) true else if (kw(t, i + 3, "nonbinding")) false else return invalid(cx, t, i + 3);
                i += 5;
            }
        } else return invalid(cx, t, i);
    }
    d.methods = methods.items;
    // p.8932: NSTAGES= is required; METHOD= is required when NSTAGES > 1.
    // SAS 9.4 message texts (verified).
    const n = d.nstages orelse return cx.diags.fail(error.ParseError, d.line, "The option NSTAGES= is required.", .{});
    if (n > 1 and d.methods.len == 0) return cx.diags.fail(error.ParseError, d.line, "The METHOD= option is required in the DESIGN statement if more than one stage is specified.", .{});
    // p.8932: LOWER=/UPPER= apply only to a two-sided design; SAS 9.4 accepts
    // them on a one-sided design without a message (verified), so they are
    // kept and ignored by the one-sided computation.
    if (d.alpha_lower != null and d.alpha_upper != null)
        return proc.failGap(cx.diags, d.line, "PROC SEQDESIGN: ALPHA=( ) with both LOWER= and UPPER= is not verified", .{});
    if ((d.alpha_lower orelse 0) >= d.alpha or (d.alpha_upper orelse 0) >= d.alpha)
        return cx.diags.fail(error.ParseError, d.line, "PROC SEQDESIGN: ALPHA=( ) LOWER= or UPPER= must be less than ALPHA=", .{});
    return i + 1;
}

fn samplesizeStmt(cx: proc.ProcCtx, t: T, start: usize, s: *Spec) diag.Error!usize {
    var i = start;
    var model: ?Model = null;
    while (!at(t, i, .semicolon)) {
        if (!kw(t, i, "model")) return invalid(cx, t, i);
        if (model != null) return proc.failGap(cx.diags, line(t, i), "PROC SEQDESIGN: repeated SAMPLESIZE option MODEL= is not verified", .{});
        var j = i + 1;
        if (at(t, j, .lparen)) {
            if (!kw(t, j + 1, "ceiladjdesign") or !at(t, j + 2, .eq) or !at(t, j + 4, .rparen)) return invalid(cx, t, j + 1);
            s.ceiladj_include = if (kw(t, j + 3, "include")) true else if (kw(t, j + 3, "exclude")) false else return invalid(cx, t, j + 3);
            j += 5;
        }
        if (!at(t, j, .eq)) return invalid(cx, t, j);
        model = pick(Model, t, j + 1, &.{
            .{ "inputnobs", .inputnobs },                 .{ "inputnevents", .inputnevents },   .{ "onesamplemean", .onesamplemean },
            .{ "onesamplefreq", .onesamplefreq },         .{ "twosamplemean", .twosamplemean }, .{ "twosamplefreq", .twosamplefreq },
            .{ "twosamplesurvival", .twosamplesurvival }, .{ "reg", .reg },                     .{ "logistic", .logistic },
            .{ "phreg", .phreg },
        }) orelse return cx.diags.fail(error.ParseError, line(t, j + 1), "PROC SEQDESIGN: unknown SAMPLESIZE MODEL= value {s}", .{if (j + 1 < t.len) t[j + 1].text else ""});
        j += 2;
        // ponytail: model suboptions are kept unparsed; they only feed the
        // sample size computation (STAT-SEQDESIGN-008/009), which is a gap.
        if (at(t, j, .lparen)) j = try skipParens(cx, t, j);
        i = j;
    }
    // SAMPLESIZE Statement (p.8937): the default is MODEL=TWOSAMPLEMEAN.
    s.samplesize = model orelse .twosamplemean;
    return i + 1;
}

pub fn parse(cx: proc.ProcCtx, t: T) diag.Error!Spec {
    var s: Spec = .{};
    var designs: std.ArrayList(Design) = .empty;
    var i = try procOptions(cx, t, 2, &s);
    var have_ss = false;
    while (i < t.len and !at(t, i, .eof)) {
        if (at(t, i, .semicolon)) {
            i += 1;
            continue;
        }
        if (kw(t, i, "run") or kw(t, i, "quit")) break;
        if (at(t, i, .name) and at(t, i + 1, .colon) and kw(t, i + 2, "design")) {
            // p.8927: the label must be a valid SAS name.
            const lab = t[i].text;
            if (lab.len > 32) return cx.diags.fail(error.ParseError, t[i].line, "PROC SEQDESIGN: design label {s} is longer than 32 characters", .{lab});
            // SAS 9.4 accepts a repeated label and runs both designs (verified).
            var d: Design = .{ .label = lab, .line = t[i].line };
            i = try designStmt(cx, t, i + 3, &d);
            try designs.append(cx.arena, d);
        } else if (kw(t, i, "design")) {
            var d: Design = .{ .line = t[i].line };
            i = try designStmt(cx, t, i + 1, &d);
            try designs.append(cx.arena, d);
        } else if (kw(t, i, "samplesize")) {
            // SAS 9.4 uses the first SAMPLESIZE statement and ignores later
            // ones without a message (verified); a later one is still
            // validated here (its own error behavior is not verified).
            if (have_ss) {
                var later: Spec = .{};
                i = try samplesizeStmt(cx, t, i + 1, &later);
            } else i = try samplesizeStmt(cx, t, i + 1, &s);
            have_ss = true;
        } else if (kw(t, i, "ods")) {
            // ODS statements inside the step are handled by the ODS layer.
            while (i < t.len and !at(t, i, .semicolon)) i += 1;
        } else return cx.diags.fail(error.ParseError, line(t, i), "PROC SEQDESIGN: statement {s} is not valid in PROC SEQDESIGN", .{if (i < t.len) t[i].text else ""});
    }
    s.designs = designs.items;
    // p.8927: the DESIGN statement is required.
    if (s.designs.len == 0) return cx.diags.fail(error.ParseError, line(t, 0), "The DESIGN statement is required.", .{});
    // p.8930-8931: HSCALE=SAMPLESIZE requires the SAMPLESIZE statement; SAS's
    // behavior without it under ODS GRAPHICS ON is not verified (with
    // graphics off it only warns that graphics are disabled).
    for (s.plot_reqs) |r| if (r.hscale == .samplesize and s.samplesize == null)
        return proc.failGap(cx.diags, line(t, 0), "PROC SEQDESIGN: PLOTS= HSCALE=SAMPLESIZE without a SAMPLESIZE statement is not verified", .{});
    return s;
}

pub fn run(cx: proc.ProcCtx, out: *Out, t: T) diag.Error!void {
    _ = out;
    const s = try parse(cx, t);
    // ponytail: the statements are fully validated; every listing table needs
    // the group sequential recursion (STAT-SEQDESIGN-002..011), so the step
    // stops here and prints nothing.
    _ = s;
    return proc.failGap(cx.diags, line(t, 0), "PROC SEQDESIGN: the group sequential boundary computation, sample sizes and the Design/Method/Boundary Information tables are not implemented (STAT-SEQDESIGN-002)", .{});
}

// ---------------------------------------------------------------------------
// Group sequential recursion kernel (Armitage, McPherson and Rowe 1969;
// Jennison and Turnbull 2000, ch.19). Interface for STAT-SEQDESIGN-002: it is
// NOT wired to any listing: it converges to the exact mathematics (unit tests
// against closed forms), but SAS's printed values for the chapter's 4-stage
// O'Brien-Fleming design differ from that in the last printed digit (see
// seqdesign_tests.zig), so SAS's own numerical procedure is not established.

const fns = @import("../functions.zig");

fn normCdf(x: f64) f64 {
    return fns.distCdf(.normal, x, &.{}).?;
}
fn normPdf(x: f64) f64 {
    return @exp(-x * x / 2) / @sqrt(2 * std.math.pi);
}
/// Φ⁻¹(p) by Newton iteration on the high-precision forward CDF.
pub fn normQuantile(p: f64) f64 {
    var x: f64 = 0;
    for (0..100) |_| {
        const step = (normCdf(x) - p) / normPdf(x);
        x -= step;
        if (@abs(step) < 1e-15) break;
    }
    return x;
}

/// Simpson nodes per unit of standard deviation of the score increment.
/// ponytail: fixed grid; the unit tests check that doubling it changes the
/// probabilities by less than 1e-10, far below SAS's printed precision.
pub const grid_per_sd: usize = 64;

/// Per-stage crossing probabilities of a two-sided continuation region.
pub const Crossing = struct { upper: []f64, lower: []f64 };

/// Crossing probabilities for standardized boundaries `lo[k] < hi[k]` at the
/// cumulative information levels `info[k]`, with drift θ (Z_k ~ N(θ√I_k, 1)
/// marginally). The last stage's continuation region is still evaluated, so
/// sum(upper+lower) is the probability of ever crossing.
pub fn crossing(a: std.mem.Allocator, info: []const f64, lo: []const f64, hi: []const f64, theta: f64, per_sd: usize) !Crossing {
    const K = info.len;
    const up = try a.alloc(f64, K);
    const dn = try a.alloc(f64, K);
    // Score scale S_k = Z_k √I_k; increments N(θΔ_k, Δ_k).
    var nodes: []f64 = &.{};
    var dens: []f64 = &.{};
    var wts: []f64 = &.{};
    for (0..K) |k| {
        const sq = @sqrt(info[k]);
        const a_s = lo[k] * sq;
        const b_s = hi[k] * sq;
        const d = info[k] - (if (k == 0) 0 else info[k - 1]);
        const sd = @sqrt(d);
        if (k == 0) {
            up[0] = 1 - normCdf((b_s - theta * d) / sd);
            dn[0] = normCdf((a_s - theta * d) / sd);
        } else {
            var pu: f64 = 0;
            var pl: f64 = 0;
            for (nodes, dens, wts) |u, g, w| {
                pu += w * g * (1 - normCdf((b_s - u - theta * d) / sd));
                pl += w * g * normCdf((a_s - u - theta * d) / sd);
            }
            up[k] = pu;
            dn[k] = pl;
        }
        if (k + 1 == K) break;
        // Density of S_k on its continuation region (a_s, b_s).
        var m: usize = @intFromFloat(@ceil((b_s - a_s) / @sqrt(info[k + 1] - info[k]) * @as(f64, @floatFromInt(per_sd))));
        if (m % 2 == 1) m += 1;
        if (m < 2) m = 2;
        const h = (b_s - a_s) / @as(f64, @floatFromInt(m));
        const nn = try a.alloc(f64, m + 1);
        const nd = try a.alloc(f64, m + 1);
        const nw = try a.alloc(f64, m + 1);
        for (0..m + 1) |j| {
            const s = a_s + h * @as(f64, @floatFromInt(j));
            nn[j] = s;
            nw[j] = h / 3 * @as(f64, if (j == 0 or j == m) 1 else if (j % 2 == 1) 4 else 2);
            if (k == 0) {
                nd[j] = normPdf((s - theta * d) / sd) / sd;
            } else {
                var g: f64 = 0;
                for (nodes, dens, wts) |u, gu, w| g += w * gu * normPdf((s - u - theta * d) / sd);
                nd[j] = g / sd;
            }
        }
        nodes = nn;
        dens = nd;
        wts = nw;
    }
    return .{ .upper = up, .lower = dn };
}

fn total(c: Crossing) f64 {
    var t: f64 = 0;
    for (c.upper, c.lower) |u, l| t += u + l;
    return t;
}

/// Two-sided symmetric O'Brien-Fleming constant C: boundaries ±C√(I_K/I_k)
/// with overall Type I error `alpha` under θ = 0 (bisection to 1e-12).
pub fn obfConstant(a: std.mem.Allocator, info: []const f64, alpha: f64, per_sd: usize) !f64 {
    const K = info.len;
    const hi = try a.alloc(f64, K);
    const lo = try a.alloc(f64, K);
    var l: f64 = 1;
    var r: f64 = 6;
    while (r - l > 1e-12) {
        const c = (l + r) / 2;
        for (0..K) |k| {
            hi[k] = c * @sqrt(info[K - 1] / info[k]);
            lo[k] = -hi[k];
        }
        if (total(try crossing(a, info, lo, hi, 0, per_sd)) > alpha) l = c else r = c;
    }
    return (l + r) / 2;
}

/// Drift θ√I_K giving overall rejection probability `power` for fixed
/// boundaries (info scaled so I_K = 1 inside).
pub fn driftFor(a: std.mem.Allocator, info: []const f64, lo: []const f64, hi: []const f64, power: f64, per_sd: usize) !f64 {
    const K = info.len;
    const rel = try a.alloc(f64, K);
    for (0..K) |k| rel[k] = info[k] / info[K - 1];
    var l: f64 = 0;
    var r: f64 = 10;
    while (r - l > 1e-12) {
        const d = (l + r) / 2;
        if (total(try crossing(a, rel, lo, hi, d, per_sd)) < power) l = d else r = d;
    }
    return (l + r) / 2;
}

/// Expected stopping information as a fraction of I_K.
pub fn expectedInfoFraction(c: Crossing, info: []const f64) f64 {
    const K = info.len;
    var e: f64 = 0;
    var stopped: f64 = 0;
    for (0..K - 1) |k| {
        const p = c.upper[k] + c.lower[k];
        e += p * info[k] / info[K - 1];
        stopped += p;
    }
    return e + (1 - stopped);
}

test {
    _ = @import("seqdesign_tests.zig");
}
