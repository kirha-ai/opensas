//! PROC PSMATCH (SAS/STAT 15.4 ch.101, STAT-PSMATCH-001): PROC statement
//! (DATA=, REGION=ALLOBS|CS|TREATED with suboptions), CLASS / PSMODEL / MATCH / ASSESS / OUTPUT / BY / FREQ /
//! ID declarations and roles, the binary logistic propensity score fit, the
//! extended common support region, greedy nearest neighbor matching without
//! replacement (deterministic ORDER=DESCENDING|ASCENDING, K=1) and the default
//! listing (Data Information, Propensity Score Information, Matching
//! Information, Standardized Mean Differences) plus OUT(OBS=MATCH)=.
//!
//! Formulas (pp.8203-8204, 8213-8218, verified against the SAS listing):
//! - PS = fitted P(treated) of the PSMODEL logit model (STAT-PSMATCH-003:
//!   crossed, nested, bar and polynomial effects; CLASS effects EFFECT-coded,
//!   nesting variables as indicators; / WEIGHT=; TREATED='v'|FIRST|LAST),
//!   Newton-Raphson stopped at relative gradient 2e-12 (see `analyze`).
//! - Observations with a missing treatment, PSMODEL or CLASS value are not
//!   used; each BY group (missing BY values included) is its own analysis.
//! - Pooled SD = sqrt((var_treated + var_control) / 2), n-1 divisors, over all
//!   observations; CS = [max(min_t, min_c), min(max_t, max_c)] in LPS,
//!   extended by 0.25 * pooled SD(LPS) at each end (EXTEND default).
//!   REGION=TREATED (default with MATCH) uses [min_t, max_t]; EXTEND(DISTANCE=PS)
//!   works on the PS scale, MULT=ONE drops the SD factor, LOWER=/UPPER= replace
//!   p at one end; REGION=ALLOBS is [min PS, max PS] or [PSMIN, PSMAX]. All
//!   verified against a batched SAS 9.4 run (tests/corpus/stat_psmatch001_region*).
//! - Caliper = r * pooled SD(LPS) (MULT=STDDEV default); treated units in the
//!   region in descending PS order each take the nearest available control in
//!   LPS (ties: first in data order) when |difference| <= caliper.
//! - Standardized difference = mean difference / pooled SD of All; percent
//!   reduction = 100 * (1 - |d| / |d_All|), floored at 0; variance ratio.
//! Everything else the cited pages define is a loud D-009 gap.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const parser = @import("../parser.zig");
const lex = @import("../lexer.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Value = @import("../value.zig").Value;
const by = @import("by_groups.zig");
const lfit = @import("logistic_fit.zig");
const levels = @import("class_levels.zig");
const format = @import("../format.zig");
const A = std.mem.Allocator;
const Out = std.ArrayList(u8);
const eq = std.ascii.eqlIgnoreCase;
const nan = std.math.nan(f64);

pub const Order = enum { descending, ascending };
pub const ObsSel = enum { all, region, match };

/// REGION= (pp. 8202-8204). Default REGION=TREATED with MATCH.
pub const RegionKind = enum { allobs, cs, treated };
pub const Region = struct {
    kind: RegionKind = .treated,
    /// EXTEND=p, LOWER=pl, UPPER=pu (null: p).
    extend: f64 = 0.25,
    lower: ?f64 = null,
    upper: ?f64 = null,
    ps_dist: bool = false,
    mult_one: bool = false,
    /// REGION=ALLOBS(PSMIN= PSMAX=); `bounded` when either is given.
    psmin: f64 = 0,
    psmax: f64 = 1,
    bounded: bool = false,
};

pub const Pick = enum { label, first, last };
/// One PSMODEL effect `a*b*x(c d)`: continuous factors (repeats kept, `x*x`),
/// crossed and nesting CLASS variables.
pub const Term = struct { cont: []const usize = &.{}, crossed: []const usize = &.{}, nested: []const usize = &.{} };

pub const Spec = struct {
    input: proc.ProcInput,
    data_name: []const u8 = "",
    class_cols: []const usize = &.{},
    treat: ?usize = null,
    treated_text: []const u8 = "",
    /// PSMODEL treatvar(TREATED='level'|FIRST|LAST) (p.8221); default FIRST.
    treated_pick: Pick = .first,
    /// Every variable named in a PSMODEL effect (complete-case selection).
    covs: []const usize = &.{},
    /// PSMODEL effects (STAT-PSMATCH-003), coded in `design`.
    terms: []const Term = &.{},
    /// PSMODEL / WEIGHT= (p.8221): weights the logistic fit only.
    weight: ?usize = null,
    match: bool = false,
    k: usize = 1,
    order: Order = .descending,
    caliper: f64 = 0.25,
    region: Region = .{},
    assess: bool = false,
    assess_lps: bool = false,
    assess_plots_none: bool = false,
    assess_vars: []const usize = &.{},
    out: ?[]const u8 = null,
    out_obs: ObsSel = .all,
    ps_name: []const u8 = "_PS_",
    weight_name: []const u8 = "_MATCHWGT_",
    matchid_name: ?[]const u8 = null,
    freq: ?usize = null,
    /// ID variables (p.8223): they only label NMATCHMOST=/NLARGESTWGT= tables.
    id: []const usize = &.{},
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
fn line(t: []const lex.Token, i: usize) usize {
    return if (i < t.len) t[i].line else if (t.len > 0) t[t.len - 1].line else 0;
}
fn has(list: []const usize, v: usize) bool {
    return std.mem.indexOfScalar(usize, list, v) != null;
}
fn invalid(cx: proc.ProcCtx, t: []const lex.Token, i: usize) diag.Error {
    return cx.diags.fail(error.ParseError, line(t, i), "PROC PSMATCH: invalid statement or token {s}", .{if (i < t.len and t[i].text.len > 0) t[i].text else "<end or operator>"});
}
fn number(t: []const lex.Token, i: usize, into: *f64) ?usize {
    var j = i;
    var sign: f64 = 1;
    if (at(t, j, .minus)) {
        sign = -1;
        j += 1;
    } else if (at(t, j, .plus)) j += 1;
    if (!at(t, j, .number)) return null;
    into.* = sign * (std.fmt.parseFloat(f64, t[j].text) catch return null);
    return j + 1;
}
fn column(cx: proc.ProcCtx, ds: *const Dataset, tok: lex.Token, role: []const u8) diag.Error!usize {
    return ds.indexOf(tok.text) orelse cx.diags.fail(error.ParseError, tok.line, "PROC PSMATCH: variable {s} in the {s} statement is not on the input data set", .{ tok.text, role });
}
fn oneVar(cx: proc.ProcCtx, ds: *const Dataset, t: []const lex.Token, i: usize, end: usize, role: []const u8, numeric: bool) diag.Error!usize {
    if (end != i + 2 or !at(t, i + 1, .name)) return invalid(cx, t, @min(i + 1, end));
    const ci = try column(cx, ds, t[i + 1], role);
    if (numeric and ds.columns.items[ci].type != .num) return cx.diags.fail(error.ParseError, t[i].line, "PROC PSMATCH: variable {s} in the {s} statement must be numeric", .{ t[i + 1].text, role });
    return ci;
}

/// REGION=ALLOBS<(PSMIN= PSMAX=)> | CS|TREATED<(EXTEND<(DISTANCE= MULT=)>=p<(LOWER= UPPER=)>)>.
/// Returns the index after the option.
fn parseRegion(cx: proc.ProcCtx, t: []const lex.Token, start: usize, r: *Region) diag.Error!usize {
    const gap = proc.failGap;
    const l = line(t, start);
    var i = start;
    if (kw(t, i, "allobs")) r.kind = .allobs else if (kw(t, i, "cs")) r.kind = .cs else if (kw(t, i, "treated")) r.kind = .treated else return cx.diags.fail(error.ParseError, l, "PROC PSMATCH: REGION= must be ALLOBS, CS or TREATED", .{});
    i += 1;
    if (!at(t, i, .lparen)) return i;
    i += 1;
    if (r.kind == .allobs) {
        var min_seen = false;
        var max_seen = false;
        while (!at(t, i, .rparen)) {
            const is_min = kw(t, i, "psmin");
            if (!(is_min or kw(t, i, "psmax")) or !at(t, i + 1, .eq)) return invalid(cx, t, i);
            if ((is_min and min_seen) or (!is_min and max_seen)) return gap(cx.diags, l, "PROC PSMATCH: a repeated REGION=ALLOBS suboption is not verified", .{});
            var v: f64 = 0;
            i = number(t, i + 2, &v) orelse return invalid(cx, t, i + 2);
            if (v < 0 or v > 1) return cx.diags.fail(error.ParseError, l, "PROC PSMATCH: PSMIN= and PSMAX= must lie between 0 and 1", .{});
            if (is_min) {
                r.psmin = v;
                min_seen = true;
            } else {
                r.psmax = v;
                max_seen = true;
            }
        }
        // ponytail: only both bounds together are SAS-verified ("PS Bounded Obs").
        if (!(min_seen and max_seen)) return gap(cx.diags, l, "PROC PSMATCH: REGION=ALLOBS with only one of PSMIN=/PSMAX= is not verified", .{});
        if (r.psmin > r.psmax) return cx.diags.fail(error.ParseError, l, "PROC PSMATCH: PSMIN= must not exceed PSMAX=", .{});
        r.bounded = true;
        return i + 1;
    }
    if (!kw(t, i, "extend")) return invalid(cx, t, i);
    i += 1;
    if (at(t, i, .lparen)) {
        i += 1;
        var d_seen = false;
        var m_seen = false;
        while (!at(t, i, .rparen)) {
            if (kw(t, i, "distance") and at(t, i + 1, .eq) and !d_seen) {
                d_seen = true;
                if (kw(t, i + 2, "ps")) r.ps_dist = true else if (!kw(t, i + 2, "lps")) return cx.diags.fail(error.ParseError, l, "PROC PSMATCH: EXTEND DISTANCE= must be LPS or PS", .{});
            } else if (kw(t, i, "mult") and at(t, i + 1, .eq) and !m_seen) {
                m_seen = true;
                if (kw(t, i + 2, "one")) r.mult_one = true else if (!kw(t, i + 2, "stddev")) return cx.diags.fail(error.ParseError, l, "PROC PSMATCH: EXTEND MULT= must be ONE or STDDEV", .{});
            } else return invalid(cx, t, i);
            i += 3;
        }
        i += 1;
    }
    if (!at(t, i, .eq)) return invalid(cx, t, i);
    i = number(t, i + 1, &r.extend) orelse return invalid(cx, t, i + 1);
    if (r.extend < 0) return cx.diags.fail(error.ParseError, l, "PROC PSMATCH: EXTEND= must be nonnegative", .{});
    if (at(t, i, .lparen)) {
        i += 1;
        while (!at(t, i, .rparen)) {
            const is_lo = kw(t, i, "lower");
            if (!(is_lo or kw(t, i, "upper")) or !at(t, i + 1, .eq)) return invalid(cx, t, i);
            if ((is_lo and r.lower != null) or (!is_lo and r.upper != null)) return gap(cx.diags, l, "PROC PSMATCH: a repeated LOWER=/UPPER= suboption is not verified", .{});
            var v: f64 = 0;
            i = number(t, i + 2, &v) orelse return invalid(cx, t, i + 2);
            if (v < 0) return cx.diags.fail(error.ParseError, l, "PROC PSMATCH: LOWER= and UPPER= must be nonnegative", .{});
            if (is_lo) r.lower = v else r.upper = v;
        }
        i += 1;
    }
    if (!at(t, i, .rparen)) return invalid(cx, t, i);
    const lo = r.lower orelse r.extend;
    const hi = r.upper orelse r.extend;
    // ponytail: the unextended TREATED label is not SAS-verified.
    if (r.kind == .treated and lo == 0 and hi == 0) return gap(cx.diags, l, "PROC PSMATCH: REGION=TREATED without an extension is not verified", .{});
    if (r.kind == .cs and lo == 0 and hi == 0 and (r.lower != null or r.upper != null)) return gap(cx.diags, l, "PROC PSMATCH: REGION=CS with LOWER=0 UPPER=0 is not verified", .{});
    return i + 1;
}

fn appendDistinct(a: A, list: *std.ArrayList(usize), v: usize) !void {
    if (!has(list.items, v)) try list.append(a, v);
}
/// One crossed/nested effect `a*b*x(c d)` (p.8220: variables, main effects,
/// interactions and nested effects).
fn oneTerm(cx: proc.ProcCtx, ds: *const Dataset, class: []const usize, t: []const lex.Token, i: *usize, end: usize) diag.Error!Term {
    const a = cx.arena;
    var cont: std.ArrayList(usize) = .empty;
    var crossed: std.ArrayList(usize) = .empty;
    var nested: std.ArrayList(usize) = .empty;
    while (true) {
        if (i.* >= end or !at(t, i.*, .name)) return invalid(cx, t, i.*);
        const ci = try column(cx, ds, t[i.*], "PSMODEL");
        if (has(class, ci)) {
            if (has(crossed.items, ci)) return proc.failGap(cx.diags, t[i.*].line, "PROC PSMATCH: a CLASS variable repeated within one PSMODEL effect is not verified", .{});
            try crossed.append(a, ci);
        } else {
            // Verified (SAS 9.4; SAS adds "Either the PSMODEL or PSDATA statement must be specified.").
            if (ds.columns.items[ci].type != .num) return cx.diags.fail(error.ParseError, t[i.*].line, "Variable {s} should be either numeric or specified in the CLASS statement.", .{t[i.*].text});
            try cont.append(a, ci);
        }
        i.* += 1;
        if (at(t, i.*, .lparen)) {
            i.* += 1;
            while (i.* < end and at(t, i.*, .name)) : (i.* += 1) {
                const ni = try column(cx, ds, t[i.*], "PSMODEL");
                if (!has(class, ni)) return proc.failGap(cx.diags, t[i.*].line, "PROC PSMATCH: a nesting variable outside the CLASS statement is not verified", .{});
                try appendDistinct(a, &nested, ni);
            }
            if (nested.items.len == 0 or !at(t, i.*, .rparen)) return invalid(cx, t, i.*);
            i.* += 1;
            if (at(t, i.*, .star)) return proc.failGap(cx.diags, t[i.*].line, "PROC PSMATCH: crossing after a nested PSMODEL effect is not implemented", .{});
            // The coding of a CLASS effect within CLASS levels is unverified.
            if (crossed.items.len > 0) return proc.failGap(cx.diags, t[i.*].line, "PROC PSMATCH: a CLASS variable nested within CLASS variables is not verified", .{});
            break;
        }
        if (!at(t, i.*, .star)) break;
        i.* += 1;
    }
    for (nested.items) |ni| if (has(crossed.items, ni)) return proc.failGap(cx.diags, line(t, i.*), "PROC PSMATCH: a variable nested within itself is not verified", .{});
    return .{ .cont = cont.items, .crossed = crossed.items, .nested = nested.items };
}
fn cross(a: A, x: Term, y: Term) !Term {
    var cont: std.ArrayList(usize) = .empty;
    try cont.appendSlice(a, x.cont);
    try cont.appendSlice(a, y.cont);
    var crossed: std.ArrayList(usize) = .empty;
    try crossed.appendSlice(a, x.crossed);
    for (y.crossed) |c| try appendDistinct(a, &crossed, c);
    return .{ .cont = cont.items, .crossed = crossed.items, .nested = x.nested };
}
/// PSMODEL effects up to `/` or the end of the statement. The bar operator
/// `a|b` (a b a*b) is accepted by SAS 9.4 (verified listing); `@n` and nested
/// effects inside a bar are loud gaps. An empty list is intercept-only.
fn effects(cx: proc.ProcCtx, ds: *const Dataset, class: []const usize, t: []const lex.Token, i: *usize, end: usize, vars: *std.ArrayList(usize)) diag.Error![]const Term {
    const a = cx.arena;
    var list: std.ArrayList(Term) = .empty;
    while (i.* < end and !at(t, i.*, .slash)) {
        if (!at(t, i.*, .name)) {
            if (at(t, i.*, .minus) or at(t, i.*, .colon)) return proc.failGap(cx.diags, t[i.*].line, "PROC PSMATCH: variable lists in the PSMODEL statement are not implemented", .{});
            return invalid(cx, t, i.*);
        }
        const first = try oneTerm(cx, ds, class, t, i, end);
        if (!at(t, i.*, .pipe)) {
            try list.append(a, first);
            continue;
        }
        if (first.nested.len > 0) return proc.failGap(cx.diags, line(t, i.*), "PROC PSMATCH: nested effects in a PSMODEL bar expression are not implemented", .{});
        var bar: std.ArrayList(Term) = .empty;
        try bar.append(a, first);
        while (at(t, i.*, .pipe)) {
            i.* += 1;
            const next = try oneTerm(cx, ds, class, t, i, end);
            if (next.nested.len > 0) return proc.failGap(cx.diags, line(t, i.*), "PROC PSMATCH: nested effects in a PSMODEL bar expression are not implemented", .{});
            const prior = bar.items.len;
            try bar.append(a, next);
            for (0..prior) |k| try bar.append(a, try cross(a, bar.items[k], next));
        }
        if (at(t, i.*, .at)) return proc.failGap(cx.diags, t[i.*].line, "PROC PSMATCH: the @n bar modifier in PSMODEL is not verified", .{});
        try list.appendSlice(a, bar.items);
    }
    for (list.items) |term| {
        for (term.cont) |c| try appendDistinct(a, vars, c);
        for (term.crossed) |c| try appendDistinct(a, vars, c);
        for (term.nested) |c| try appendDistinct(a, vars, c);
    }
    return list.items;
}

pub fn parse(cx: proc.ProcCtx, t: []const lex.Token) diag.Error!Spec {
    const a = cx.arena;
    const gap = proc.failGap;
    var s: Spec = .{ .input = undefined };
    var name: ?[]const u8 = null;
    var region_seen = false;
    var i: usize = 2;
    while (i < t.len and !at(t, i, .semicolon) and !at(t, i, .eof)) {
        if (!at(t, i, .name)) return invalid(cx, t, i);
        const l = t[i].line;
        if (kw(t, i, "data") and at(t, i + 1, .eq)) {
            if (name != null) return gap(cx.diags, l, "PROC PSMATCH: repeated DATA= option is not verified", .{});
            if (!at(t, i + 2, .name)) return invalid(cx, t, i + 2);
            var j = i + 3;
            name = t[i + 2].text;
            // Verified (SAS 9.4): DATA=WORK.PATIENTS lists "WORK.PATIENTS".
            if (at(t, j, .dot)) {
                if (!at(t, j + 1, .name)) return invalid(cx, t, j + 1);
                name = try std.fmt.allocPrint(a, "{s}.{s}", .{ name.?, t[j + 1].text });
                j += 2;
            }
            if (at(t, j, .lparen)) return gap(cx.diags, l, "PROC PSMATCH: data set options on DATA= are not verified", .{});
            i = j;
        } else if (kw(t, i, "region") and at(t, i + 1, .eq)) {
            if (region_seen) return gap(cx.diags, l, "PROC PSMATCH: repeated REGION= option is not verified", .{});
            region_seen = true;
            i = try parseRegion(cx, t, i + 2, &s.region);
        } else return invalid(cx, t, i);
    }
    if (!at(t, i, .semicolon)) return invalid(cx, t, i);
    const raw = (if (name) |n| cx.lib.find(n) else proc.lastDataset(cx.lib)) orelse return cx.diags.fail(error.ParseError, line(t, 0), "PROC PSMATCH: input data set not found", .{});
    s.data_name = name orelse raw.name;
    s.input = try proc.procInputObs(a, raw, t, cx.diags);
    const ds = s.input.ds;

    var bys: by.Statements = .{};
    var formats: std.ArrayList(proc.VarSpec) = .empty;
    var classes: std.ArrayList(usize) = .empty;
    var covs: std.ArrayList(usize) = .empty;
    var avars: std.ArrayList(usize) = .empty;
    var class_seen = false;
    var model_seen = false;
    var match_seen = false;
    var output_seen = false;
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
            var j = i;
            try bys.read(a, t, &j);
        } else if (eq(word, "class")) {
            // Verified (SAS 9.4): repeated CLASS statements accumulate (union)
            // and a variable listed twice is one CLASS variable.
            class_seen = true;
            if (end == i + 1) return invalid(cx, t, end);
            for (t[i + 1 .. end]) |tok| {
                if (tok.tag != .name) return gap(cx.diags, l, "PROC PSMATCH: CLASS variable options are not implemented", .{});
                const ci = try column(cx, ds, tok, "CLASS");
                if (!has(classes.items, ci)) try classes.append(a, ci);
            }
        } else if (eq(word, "psmodel")) {
            if (model_seen) return gap(cx.diags, l, "PROC PSMATCH: more than one PSMODEL statement is not verified", .{});
            model_seen = true;
            // p.8202: the CLASS statement must precede the PSMODEL statement.
            if (!class_seen) return cx.diags.fail(error.ParseError, l, "PROC PSMATCH: the CLASS statement must precede the PSMODEL statement", .{});
            var j = i + 1;
            if (!at(t, j, .name)) return invalid(cx, t, j);
            const tci = try column(cx, ds, t[j], "PSMODEL");
            // Verified (SAS 9.4, STAT-PSMATCH-003 batch).
            if (!has(classes.items, tci)) return cx.diags.fail(error.ParseError, l, "The response variable is not in the CLASS statement.", .{});
            s.treat = tci;
            j += 1;
            if (at(t, j, .lparen)) {
                if (!kw(t, j + 1, "treated") or !at(t, j + 2, .eq) or !at(t, j + 4, .rparen)) return invalid(cx, t, j + 1);
                if (at(t, j + 3, .string) or at(t, j + 3, .number)) {
                    s.treated_pick = .label;
                    s.treated_text = t[j + 3].text;
                } else if (kw(t, j + 3, "first")) s.treated_pick = .first else if (kw(t, j + 3, "last")) s.treated_pick = .last else return invalid(cx, t, j + 3);
                j += 5;
            }
            if (!at(t, j, .eq)) return invalid(cx, t, j);
            j += 1;
            s.terms = try effects(cx, ds, classes.items, t, &j, end, &covs);
            if (at(t, j, .slash)) {
                j += 1;
                if (!kw(t, j, "weight") or !at(t, j + 1, .eq) or !at(t, j + 2, .name) or j + 3 != end) return invalid(cx, t, j);
                const wi = try column(cx, ds, t[j + 2], "PSMODEL WEIGHT=");
                // Verified (SAS 9.4): a character WEIGHT= variable.
                if (ds.columns.items[wi].type != .num) return cx.diags.fail(error.ParseError, l, "Variable {s} in list does not match type prescribed for this list.", .{t[j + 2].text});
                s.weight = wi;
                j = end;
            }
            if (j != end) return invalid(cx, t, j);
        } else if (eq(word, "match")) {
            if (match_seen) return gap(cx.diags, l, "PROC PSMATCH: more than one MATCH statement is not verified", .{});
            match_seen = true;
            s.match = true;
            var method_greedy = false;
            var j = i + 1;
            while (j < end) {
                if (kw(t, j, "method") and at(t, j + 1, .eq)) {
                    if (!kw(t, j + 2, "greedy")) return gap(cx.diags, l, "PROC PSMATCH: METHOD={s} is not implemented; only METHOD=GREEDY is (STAT-PSMATCH-004)", .{t[@min(j + 2, end)].text});
                    method_greedy = true;
                    j += 3;
                    if (at(t, j, .lparen)) {
                        j += 1;
                        while (!at(t, j, .rparen)) {
                            if (j >= end) return invalid(cx, t, j);
                            if (kw(t, j, "k") and at(t, j + 1, .eq)) {
                                var v: f64 = 0;
                                j = number(t, j + 2, &v) orelse return cx.diags.fail(error.ParseError, l, "PROC PSMATCH: K= must be a positive integer", .{});
                                if (!(v >= 1) or v != @floor(v)) return cx.diags.fail(error.ParseError, l, "PROC PSMATCH: K= must be a positive integer", .{});
                                if (v != 1) return gap(cx.diags, l, "PROC PSMATCH: greedy matching with K > 1 is not verified (STAT-PSMATCH-004)", .{});
                            } else if (kw(t, j, "order") and at(t, j + 1, .eq)) {
                                if (kw(t, j + 2, "descending")) s.order = .descending else if (kw(t, j + 2, "ascending")) s.order = .ascending else if (kw(t, j + 2, "random")) {
                                    return gap(cx.diags, l, "PROC PSMATCH: ORDER=RANDOM (SAS pseudo-random stream) is not implemented", .{});
                                } else return cx.diags.fail(error.ParseError, l, "PROC PSMATCH: ORDER= must be ASCENDING, DESCENDING or RANDOM", .{});
                                j += 3;
                            } else return invalid(cx, t, j);
                        }
                        j += 1;
                    }
                } else if (kw(t, j, "distance") and at(t, j + 1, .eq)) {
                    if (!kw(t, j + 2, "lps")) return gap(cx.diags, l, "PROC PSMATCH: DISTANCE= other than LPS is not implemented (STAT-PSMATCH-004)", .{});
                    j += 3;
                } else if (kw(t, j, "caliper")) {
                    if (at(t, j + 1, .lparen)) return gap(cx.diags, l, "PROC PSMATCH: CALIPER suboptions are not implemented (STAT-PSMATCH-004)", .{});
                    if (!at(t, j + 1, .eq)) return invalid(cx, t, j + 1);
                    if (at(t, j + 2, .dot)) return gap(cx.diags, l, "PROC PSMATCH: CALIPER=. is not verified", .{});
                    var v: f64 = 0;
                    j = number(t, j + 2, &v) orelse return cx.diags.fail(error.ParseError, l, "PROC PSMATCH: CALIPER= must be a number", .{});
                    if (!(v > 0)) return cx.diags.fail(error.ParseError, l, "PROC PSMATCH: CALIPER= must be missing or greater than 0", .{});
                    s.caliper = v;
                } else if (at(t, j, .name) and (at(t, j + 1, .eq) or at(t, j + 1, .lparen))) {
                    return gap(cx.diags, l, "PROC PSMATCH: the MATCH {s}= option is not implemented (STAT-PSMATCH-004)", .{t[j].text});
                } else return invalid(cx, t, j);
            }
            // p.8215: the default METHOD=OPTIMAL needs a network-flow solver.
            if (!method_greedy) return gap(cx.diags, l, "PROC PSMATCH: the default METHOD=OPTIMAL is not implemented; specify METHOD=GREEDY (STAT-PSMATCH-004)", .{});
        } else if (eq(word, "assess")) {
            if (s.assess) return gap(cx.diags, l, "PROC PSMATCH: more than one ASSESS statement is not verified", .{});
            s.assess = true;
            var j = i + 1;
            while (j < end) {
                if (kw(t, j, "lps")) {
                    s.assess_lps = true;
                    j += 1;
                } else if (kw(t, j, "var") and at(t, j + 1, .eq) and at(t, j + 2, .lparen)) {
                    j += 3;
                    while (!at(t, j, .rparen)) {
                        if (j >= end or !at(t, j, .name)) return invalid(cx, t, j);
                        const ci = try column(cx, ds, t[j], "ASSESS");
                        if (has(classes.items, ci)) return gap(cx.diags, l, "PROC PSMATCH: assessing a CLASS variable is not implemented (STAT-PSMATCH-005)", .{});
                        if (ds.columns.items[ci].type != .num) return cx.diags.fail(error.ParseError, l, "PROC PSMATCH: variable {s} in the ASSESS statement must be numeric", .{t[j].text});
                        if (has(avars.items, ci)) return gap(cx.diags, l, "PROC PSMATCH: a variable listed twice in VAR= is not verified", .{});
                        try avars.append(a, ci);
                        j += 1;
                    }
                    j += 1;
                } else if (at(t, j, .slash) and (kw(t, j + 1, "plots") or kw(t, j + 1, "plot")) and proc.plotsNone(t, j + 1) == end) {
                    // SAS 9.4 runs: PLOTS=NONE draws no graph and changes no
                    // table; with ODS Graphics off it warns.
                    s.assess_plots_none = true;
                    if (!cx.graphsOn()) try cx.diags.warn(l, "You must enable ODS graphics before requesting plots.", .{});
                    j = end;
                } else if (kw(t, j, "ps") or kw(t, j, "allcov") or at(t, j, .slash)) {
                    return gap(cx.diags, l, "PROC PSMATCH: the ASSESS {s} request is not implemented (STAT-PSMATCH-005)", .{t[j].text});
                } else return invalid(cx, t, j);
            }
            if (!s.assess_lps and avars.items.len == 0) return gap(cx.diags, l, "PROC PSMATCH: the default ASSESS PS request is not implemented (STAT-PSMATCH-005)", .{});
        } else if (eq(word, "output")) {
            if (output_seen) return gap(cx.diags, l, "PROC PSMATCH: more than one OUTPUT statement is not verified", .{});
            output_seen = true;
            var j = i + 1;
            if (!kw(t, j, "out")) return cx.diags.fail(error.ParseError, l, "PROC PSMATCH: the OUTPUT statement requires OUT=", .{});
            j += 1;
            if (at(t, j, .lparen)) {
                if (!kw(t, j + 1, "obs") or !at(t, j + 2, .eq) or !at(t, j + 4, .rparen)) return invalid(cx, t, j + 1);
                if (kw(t, j + 3, "all")) s.out_obs = .all else if (kw(t, j + 3, "region")) s.out_obs = .region else if (kw(t, j + 3, "match")) s.out_obs = .match else return cx.diags.fail(error.ParseError, l, "PROC PSMATCH: OBS= must be ALL, REGION or MATCH", .{});
                j += 5;
            }
            if (!at(t, j, .eq) or !at(t, j + 1, .name)) return invalid(cx, t, j);
            if (at(t, j + 2, .dot) or at(t, j + 2, .lparen)) return gap(cx.diags, l, "PROC PSMATCH: a two-level or option-bearing OUT= name is not verified", .{});
            s.out = t[j + 1].text;
            j += 2;
            while (j < end) {
                if (!at(t, j, .name) or !at(t, j + 1, .eq) or !at(t, j + 2, .name)) return invalid(cx, t, j);
                const v = t[j + 2].text;
                if (kw(t, j, "ps")) s.ps_name = v else if (kw(t, j, "matchid")) s.matchid_name = v else if (kw(t, j, "weight")) s.weight_name = v else if (kw(t, j, "lps") or kw(t, j, "strata")) {
                    return gap(cx.diags, l, "PROC PSMATCH: the OUTPUT {s}= keyword is not implemented (STAT-PSMATCH-006)", .{t[j].text});
                } else return invalid(cx, t, j);
                j += 3;
            }
        } else if (eq(word, "freq")) {
            if (s.freq != null) return gap(cx.diags, l, "PROC PSMATCH: more than one FREQ statement is not verified", .{});
            s.freq = try oneVar(cx, ds, t, i, end, "FREQ", true);
        } else if (eq(word, "id")) {
            if (s.id.len > 0) return gap(cx.diags, l, "PROC PSMATCH: more than one ID statement is not verified", .{});
            if (end == i + 1) return invalid(cx, t, end);
            var ids: std.ArrayList(usize) = .empty;
            for (t[i + 1 .. end]) |tok| {
                if (tok.tag != .name) return invalid(cx, t, i + 1);
                try ids.append(a, try column(cx, ds, tok, "ID"));
            }
            s.id = ids.items;
        } else if (eq(word, "strata") or eq(word, "psweight") or eq(word, "psdata")) {
            return gap(cx.diags, l, "PROC PSMATCH: the {s} statement is not implemented (STAT-PSMATCH-002/007)", .{word});
        } else if (eq(word, "format")) {
            var j = i;
            try proc.parseProcFormat(a, t, &j, &formats);
        } else if (eq(word, "where")) {
            // Applied by procInputObs above.
        } else if (parser.isMidStepSkippable(word)) {
            try parser.noteUnexecuted(cx.diags, t[i..end]);
        } else return invalid(cx, t, i);
        i = end + 1;
    }
    // p.8202: CLASS and PSMODEL (or PSDATA) are required.
    if (!class_seen) return cx.diags.fail(error.ParseError, line(t, 0), "PROC PSMATCH: a CLASS statement is required", .{});
    if (!model_seen) return cx.diags.fail(error.ParseError, line(t, 0), "PROC PSMATCH: a PSMODEL or PSDATA statement is required", .{});
    // p.8211: MATCH is not allowed with FREQ.
    if (s.match and s.freq != null) return cx.diags.fail(error.ParseError, line(t, 0), "PROC PSMATCH: the MATCH statement is not allowed if a FREQ statement is specified", .{});
    if (!s.match) return gap(cx.diags, line(t, 0), "PROC PSMATCH: analysis without a MATCH statement (weighting, stratification) is not implemented (STAT-PSMATCH-002/007)", .{});
    if (!s.assess) return gap(cx.diags, line(t, 0), "PROC PSMATCH: a MATCH analysis without an ASSESS statement is not verified", .{});
    if (s.out != null and s.out_obs != .match) return gap(cx.diags, line(t, 0), "PROC PSMATCH: OUTPUT OUT(OBS=ALL|REGION)= with MATCH is not verified (STAT-PSMATCH-006)", .{});
    const pb = try bys.resolve(a, ds, cx.diags);
    const cols = try a.alloc(usize, pb.names.len);
    for (pb.names, 0..) |n, k| cols[k] = ds.indexOf(n).?;
    s.by_cols = cols;
    s.by_desc = pb.desc;
    s.notsorted = pb.notsorted;
    // FORMAT statement: CLASS levels, TREATED= and labels use formatted values
    // (verified, SAS 9.4: a format merging levels fits the merged design).
    if (formats.items.len > 0 and s.out != null) return gap(cx.diags, line(t, 0), "PROC PSMATCH: a FORMAT statement together with OUTPUT is not verified", .{});
    s.input.ds = try by.withFormats(a, s.input.ds, formats.items);
    s.class_cols = classes.items;
    s.covs = covs.items;
    s.assess_vars = avars.items;
    return s;
}

const Stats = struct { n: usize = 0, w: f64 = 0, mean: f64 = nan, sd: f64 = nan, variance: f64 = nan, min: f64 = nan, max: f64 = nan };

fn stats(values: []const f64, sel: []const bool) Stats {
    var s: Stats = .{};
    var sum: f64 = 0;
    for (values, sel) |v, k| if (k) {
        s.n += 1;
        sum += v;
        s.min = if (s.n == 1) v else @min(s.min, v);
        s.max = if (s.n == 1) v else @max(s.max, v);
    };
    if (s.n == 0) return s;
    s.w = @floatFromInt(s.n);
    s.mean = sum / s.w;
    var ss: f64 = 0;
    for (values, sel) |v, k| if (k) {
        ss += (v - s.mean) * (v - s.mean);
    };
    if (s.n > 1) {
        s.variance = ss / (s.w - 1);
        s.sd = @sqrt(s.variance);
    }
    return s;
}

pub const Sets = enum(u2) { all, region, matched };

/// The result of one analysis (one BY group).
pub const Group = struct {
    ps: []f64,
    lps: []f64,
    treated: []bool,
    used: []bool,
    in_region: []bool,
    matched: []bool,
    match_id: []usize,
    lower: f64,
    upper: f64,
    caliper: f64,
    n_sets: usize,
    total_diff: f64,
    short_controls: bool,
    caliper_unmatched: usize = 0,
    /// Two available controls with different LPS tied (to rounding) for the
    /// nearest one, or (`tie_same`) with bit-identical LPS.
    tie: bool = false,
    tie_same: bool = false,
    /// Formatted label of the control level.
    control_label: []const u8 = "",
    /// Formatted label of the treated level (TREATED=FIRST|LAST resolved).
    treated_label: []const u8 = "",
};


/// Matching on already computed propensity scores (`used` marks analysed
/// rows). Exposed for unit tests.
pub fn matchGreedy(a: A, ps: []f64, treated: []const bool, used: []const bool, caliper_r: f64, order: Order, g: *Group) Fail!void {
    return matchGreedyIn(a, ps, treated, used, caliper_r, order, .{ .kind = .cs }, g);
}

/// Greedy matching inside the REGION= support region (pp. 8203-8204).
pub fn matchGreedyIn(a: A, ps: []f64, treated: []const bool, used: []const bool, caliper_r: f64, order: Order, reg: Region, g: *Group) Fail!void {
    const n = ps.len;
    const lps = try a.alloc(f64, n);
    for (ps, 0..) |p, r| lps[r] = if (used[r]) @log(p / (1 - p)) else nan;
    g.lps = lps;
    const selt = try a.alloc(bool, n);
    const selc = try a.alloc(bool, n);
    for (0..n) |r| {
        selt[r] = used[r] and treated[r];
        selc[r] = used[r] and !treated[r];
    }
    const st = stats(lps, selt);
    const sc = stats(lps, selc);
    if (st.n < 2 or sc.n < 2) return error.Degenerate;
    const sd = @sqrt((st.variance + sc.variance) / 2);
    g.caliper = caliper_r * sd;
    // The region is an interval on the EXTEND DISTANCE= scale (LPS or PS).
    const xs = if (reg.ps_dist or reg.kind == .allobs) ps else lps;
    var lo: f64 = undefined;
    var hi: f64 = undefined;
    switch (reg.kind) {
        .allobs => {
            const sa = stats(ps, used);
            lo = if (reg.bounded) reg.psmin else sa.min;
            hi = if (reg.bounded) reg.psmax else sa.max;
        },
        .cs, .treated => {
            const xt = stats(xs, selt);
            const xc = stats(xs, selc);
            lo = if (reg.kind == .cs) @max(xt.min, xc.min) else xt.min;
            hi = if (reg.kind == .cs) @min(xt.max, xc.max) else xt.max;
            const m = if (reg.mult_one) 1 else @sqrt((xt.variance + xc.variance) / 2);
            lo -= (reg.lower orelse reg.extend) * m;
            hi += (reg.upper orelse reg.extend) * m;
        },
    }
    g.lower = if (xs.ptr == ps.ptr) lo else lfit.probability(lo);
    g.upper = if (xs.ptr == ps.ptr) hi else lfit.probability(hi);
    const in_region = try a.alloc(bool, n);
    for (0..n) |r| in_region[r] = used[r] and xs[r] >= lo and xs[r] <= hi;
    g.in_region = in_region;
    // Treated units in the region, ordered by PS (stable: data order on ties).
    var order_rows: std.ArrayList(usize) = .empty;
    for (0..n) |r| if (in_region[r] and treated[r]) try order_rows.append(a, r);
    const Ctx = struct {
        ps: []const f64,
        desc: bool,
        fn lt(c: @This(), x: usize, y: usize) bool {
            return if (c.desc) c.ps[x] > c.ps[y] else c.ps[x] < c.ps[y];
        }
    };
    std.sort.insertion(usize, order_rows.items, Ctx{ .ps = ps, .desc = order == .descending }, Ctx.lt);
    const matched = try a.alloc(bool, n);
    const ids = try a.alloc(usize, n);
    @memset(matched, false);
    @memset(ids, 0);
    g.caliper_unmatched = 0;
    g.tie = false;
    g.tie_same = false;
    var sets: usize = 0;
    var total: f64 = 0;
    var short = false;
    for (order_rows.items) |tr| {
        var best: ?usize = null;
        var bd: f64 = std.math.inf(f64);
        var tied = false;
        var same = false;
        for (0..n) |c| {
            if (!in_region[c] or treated[c] or matched[c]) continue;
            const d = @abs(lps[tr] - lps[c]);
            // Mathematically equal distances differ here only by rounding
            // (~1e-16 for O(1) logits); 1e-12 is far above that and far
            // below any real distance gap.
            if (best != null and @abs(d - bd) <= 1e-12) {
                if (lps[c] == lps[best.?]) same = true else tied = true;
            }
            if (d < bd) {
                if (bd - d > 1e-12) {
                    tied = false;
                    same = false;
                }
                bd = d;
                best = c;
            }
        }
        const c = best orelse {
            short = true;
            continue;
        };
        if (tied and bd <= g.caliper) {
            g.tie = true;
            break;
        }
        if (same and bd <= g.caliper) g.tie_same = true;
        if (bd > g.caliper) {
            g.caliper_unmatched += 1;
            continue;
        }
        sets += 1;
        matched[tr] = true;
        matched[c] = true;
        ids[tr] = sets;
        ids[c] = sets;
        total += bd;
    }
    g.matched = matched;
    g.match_id = ids;
    g.n_sets = sets;
    g.total_diff = total;
    g.short_controls = short;
}

pub const Fail = error{ OutOfMemory, NotConverged, Unmatched, Degenerate, NotBinary, BadTreated, NoMle, Indistinguishable, AllAliased };

/// Design of the PSMODEL effects. Verified (SAS 9.4, STAT-PSMATCH-003): a
/// crossed CLASS variable is EFFECT-coded (L-1 columns, the last sorted
/// formatted level -1), as PROC LOGISTIC's default PARAM=EFFECT: the
/// non-hierarchical `gender*bmi age` reproduces SAS only that way (GLM and
/// reference coding give other scores). Nesting variables are GLM indicators
/// (age(gender), bmi(grp) verified). Columns that are linear combinations of
/// earlier ones are dropped (modified Gram-Schmidt): fitted scores depend only
/// on the column space.
const Built = struct { x: []f64, p: usize };
/// Design value of level `li` (of `nlev`) in column `col` of one CLASS
/// factor: EFFECT coding (last level -1) or a GLM indicator.
pub fn codeValue(effect: bool, li: usize, col: usize, nlev: usize) f64 {
    if (li == col) return 1;
    if (effect and li == nlev - 1) return -1;
    return 0;
}
fn design(a: A, s: Spec, rows: []const []const Value, used: []const bool, n: usize, class_lv: []const levels.Levels) !Built {
    var cols: std.ArrayList([]f64) = .empty;
    const one = try a.alloc(f64, n);
    @memset(one, 1);
    try cols.append(a, one);
    for (s.terms) |term| {
        // Per factor: number of columns, and the level index of the row.
        var radix: std.ArrayList(usize) = .empty;
        var lvs: std.ArrayList(levels.Levels) = .empty;
        var effect: std.ArrayList(bool) = .empty;
        for (term.nested) |ci| {
            const lv = class_lv[std.mem.indexOfScalar(usize, s.class_cols, ci).?];
            try lvs.append(a, lv);
            try radix.append(a, lv.levels.len);
            try effect.append(a, false);
        }
        for (term.crossed) |ci| {
            const lv = class_lv[std.mem.indexOfScalar(usize, s.class_cols, ci).?];
            try lvs.append(a, lv);
            try radix.append(a, lv.levels.len - 1);
            try effect.append(a, true);
        }
        var dim: usize = 1;
        for (radix.items) |r| dim *= r;
        if (dim > 100000) return error.OutOfMemory;
        const digits = try a.alloc(usize, radix.items.len);
        for (0..dim) |c| {
            var rest = c;
            var f = radix.items.len;
            while (f > 0) {
                f -= 1;
                digits[f] = rest % radix.items[f];
                rest /= radix.items[f];
            }
            const col = try a.alloc(f64, n);
            var r_used: usize = 0;
            for (rows, 0..) |row, r| {
                if (!used[r]) continue;
                var v: f64 = 1;
                for (term.cont) |ci| v *= row[ci].num;
                for (lvs.items, 0..) |lv, k| {
                    v *= codeValue(effect.items[k], lv.row_to_level[r].?, digits[k], lv.levels.len);
                }
                col[r_used] = v;
                r_used += 1;
            }
            try cols.append(a, col);
        }
    }
    var kept: std.ArrayList([]f64) = .empty;
    var basis: std.ArrayList([]f64) = .empty;
    for (cols.items) |c| {
        var norm0: f64 = 0;
        for (c) |v| norm0 += v * v;
        if (norm0 == 0) continue;
        const qv = try a.dupe(f64, c);
        for (basis.items) |b| {
            var dd: f64 = 0;
            for (qv, b) |u, w| dd += u * w;
            for (qv, b) |*u, w| u.* -= dd * w;
        }
        var norm: f64 = 0;
        for (qv) |v| norm += v * v;
        if (norm <= 1e-18 * norm0) continue;
        const inv = 1 / @sqrt(norm);
        for (qv) |*v| v.* *= inv;
        try basis.append(a, qv);
        try kept.append(a, c);
    }
    const p = kept.items.len;
    const x = try a.alloc(f64, n * p);
    for (kept.items, 0..) |c, j| for (0..n) |r| {
        x[r * p + j] = c[r];
    };
    return .{ .x = x, .p = p };
}

fn analyze(a: A, ds: *const Dataset, rows: []const []const Value, s: Spec) Fail!Group {
    const n = rows.len;
    const treat = s.treat.?;
    var g: Group = undefined;
    const used = try a.alloc(bool, n);
    const treated = try a.alloc(bool, n);
    for (rows, 0..) |row, r| {
        // Verified (SAS 9.4): a missing value in any CLASS variable excludes
        // the observation, even when the variable is not a PSMODEL effect.
        var ok = !row[treat].isMissing();
        for (s.covs) |ci| if (row[ci].isMissing()) {
            ok = false;
        };
        for (s.class_cols) |ci| if (row[ci].isMissing()) {
            ok = false;
        };
        used[r] = ok;
    }
    // Treatment levels are formatted values (verified, SAS 9.4: with a
    // format, TREATED= names the formatted level; TREATED=1 against a
    // formatted 0/1 variable is the ERROR below).
    const tl = levels.build(a, ds, rows, treat, .{ .include_rows = used }) catch return error.Degenerate;
    if (tl.levels.len != 2) return error.NotBinary;
    // Verified (SAS 9.4): FIRST/LAST follow the sorted formatted levels.
    const choice: levels.Reference = switch (s.treated_pick) {
        .label => .{ .label = s.treated_text },
        .first => .first,
        .last => .last,
    };
    const tref = tl.reference(choice) orelse return error.BadTreated;
    for (0..n) |r| treated[r] = used[r] and tl.row_to_level[r].? == tref;
    const control_label = tl.levels[1 - tref].label;
    var class_lv: std.ArrayList(levels.Levels) = .empty;
    for (s.class_cols) |ci| {
        const lv = levels.build(a, ds, rows, ci, .{ .include_rows = used }) catch return error.Degenerate;
        try class_lv.append(a, lv);
    }
    var m: usize = 0;
    for (used) |u| if (u) {
        m += 1;
    };
    const d = try design(a, s, rows, used, m, class_lv.items);
    const p = d.p;
    const y = try a.alloc(f64, m);
    const wts = try a.alloc(f64, m);
    var k: usize = 0;
    var fit_rows: usize = 0;
    for (rows, 0..) |row, r| if (used[r]) {
        y[k] = if (treated[r]) 1 else 0;
        // Verified (SAS 9.4): a missing, zero or negative WEIGHT= value
        // leaves the observation in the analysis (it gets a propensity score)
        // but out of the fit.
        wts[k] = if (s.weight) |wi| (if (row[wi].isMissing() or !(row[wi].num > 0)) 0 else row[wi].num) else 1;
        if (wts[k] > 0) fit_rows += 1;
        k += 1;
    };
    // Verified (SAS 9.4): an intercept-only PSMODEL is this ERROR.
    if (p == 1 and s.terms.len > 0) return error.AllAliased;
    if (p == 1) return error.Indistinguishable;
    // The fit runs on the rows with a positive weight; the scores of the
    // others come from the fitted coefficients.
    const fx = try a.alloc(f64, fit_rows * p);
    const fy = try a.alloc(f64, fit_rows);
    const fw = try a.alloc(f64, fit_rows);
    var q: usize = 0;
    for (0..m) |r| if (wts[r] > 0) {
        @memcpy(fx[q * p ..][0..p], d.x[r * p ..][0..p]);
        fy[q] = y[r];
        fw[q] = wts[r];
        q += 1;
    };
    // ponytail: Newton-Raphson from the intercept-only start, stopped by the
    // relative gradient criterion g'H^-1 g / (|logL| + 1e-6) at 2e-12 (not
    // LOGISTIC's 1e-8). Inferred from SAS 9.4 _PS_ printed in HEX16. on 14
    // fits (tests/corpus/stat_psmatch001_by.sas, _conv.sas): SAS stopped at
    // criteria 4.2e-13, 1.3e-12 and 1.8e-12 and took another step at 2.2e-12,
    // 3.0e-12 ... 2.9e-11, so the cut lies in (1.78e-12, 2.21e-12).
    // The shared kernel refuses separated data (no finite MLE): SAS then
    // WARNs and continues from its last iteration (STAT-PSMATCH-003 gap).
    const f = lfit.fitWeighted(a, fx, fy, fit_rows, p, null, if (s.weight != null) fw else null, .{ .gconv = 2e-12, .max_iterations = 50 }) catch return error.NoMle;
    if (!f.converged) return error.NotConverged;
    const probs = try a.alloc(f64, m);
    for (0..m) |r| {
        var eta: f64 = 0;
        for (0..p) |c| eta += d.x[r * p + c] * f.coefficients[c];
        probs[r] = lfit.probability(eta);
    }
    // Unweighted fits keep the kernel's own probabilities (bit-identical to
    // the STAT-PSMATCH-001 references).
    if (s.weight == null) @memcpy(probs, f.probabilities);
    const ps = try a.alloc(f64, n);
    k = 0;
    for (0..n) |r| {
        if (used[r]) {
            ps[r] = probs[k];
            k += 1;
        } else ps[r] = nan;
    }
    g.ps = ps;
    g.control_label = control_label;
    g.treated_label = tl.levels[tref].label;
    g.treated = treated;
    g.used = used;
    try matchGreedyIn(a, ps, treated, used, s.caliper, s.order, s.region, &g);
    return g;
}

fn fixed(a: A, v: f64, d: usize) ![]const u8 {
    if (std.math.isNan(v)) return ".";
    return switch (d) {
        0 => std.fmt.allocPrint(a, "{d:.0}", .{v}),
        1 => std.fmt.allocPrint(a, "{d:.1}", .{v}),
        2 => std.fmt.allocPrint(a, "{d:.2}", .{v}),
        3 => std.fmt.allocPrint(a, "{d:.3}", .{v}),
        4 => std.fmt.allocPrint(a, "{d:.4}", .{v}),
        5 => std.fmt.allocPrint(a, "{d:.5}", .{v}),
        else => std.fmt.allocPrint(a, "{d:.6}", .{v}),
    };
}
/// BEST8. for a nonnegative value below 1e6: as many decimals as eight
/// characters allow (at most six), trailing zeros dropped (SAS prints 0.36401,
/// 0.4, caliper 0.15212, 15.57929, total 14.28315); verified below 100.
fn best8(a: A, d: *diag.Diagnostics, v: f64) ![]const u8 {
    var int_digits: usize = 1;
    var m = @abs(v);
    while (m >= 10) : (m /= 10) int_digits += 1;
    if (int_digits > 2 or v < 0) return proc.failGap(d, 0, "PROC PSMATCH: a Data/Matching Information value of this magnitude is not verified against SAS output", .{});
    var txt = try fixed(a, v, if (int_digits >= 6) 1 else @min(6, 7 - int_digits));
    while (txt.len > 1 and txt[txt.len - 1] == '0') txt = txt[0 .. txt.len - 1];
    if (txt.len > 1 and txt[txt.len - 1] == '.') txt = txt[0 .. txt.len - 1];
    return txt;
}

/// Decimal places of an eight-character numeric column: one character for a
/// minus sign anywhere in the column, the integer digits of the largest
/// magnitude, the point; at most six decimals. ponytail: verified only for
/// magnitudes below 100 (five and six decimals).
const D8 = struct {
    neg: bool = false,
    max: f64 = 0,
    fn add(self: *D8, v: f64) void {
        if (std.math.isNan(v)) return;
        if (v < 0 and std.math.round(v * 1e6) != 0) self.neg = true;
        self.max = @max(self.max, @abs(v));
    }
    /// Null for a magnitude not seen in a SAS listing (caller gaps).
    fn decimals(self: D8) ?usize {
        var int_digits: usize = 1;
        var m = self.max;
        while (m >= 10) : (m /= 10) int_digits += 1;
        // Verified (SAS 9.4): integer digits 1-7 without a negative value
        // except 6, and 1-4 and 6 with one (2 to 6 decimals, 0 at 8 chars).
        const seen = if (self.neg) int_digits <= 4 or int_digits == 6 else int_digits <= 5 or int_digits == 7;
        if (!seen) return null;
        const used = int_digits + 1 + @as(usize, if (self.neg) 1 else 0);
        return if (used >= 8) 0 else @min(6, 8 - used);
    }
};

fn spaces(a: A, out: *Out, n: usize) !void {
    try out.appendNTimes(a, ' ', n);
}
fn left(a: A, out: *Out, text: []const u8, w: usize) !void {
    try out.appendSlice(a, text);
    if (text.len < w) try spaces(a, out, w - text.len);
}
fn right(a: A, out: *Out, text: []const u8, w: usize) !void {
    if (text.len < w) try spaces(a, out, w - text.len) else try out.append(a, ' ');
    try out.appendSlice(a, text);
}
fn centered(a: A, out: *Out, text: []const u8, w: usize) !void {
    if (text.len < w) try spaces(a, out, (w - text.len) / 2);
    try out.appendSlice(a, text);
    try out.append(a, '\n');
}

const Pair = struct { []const u8, []const u8 };
fn keyValue(a: A, out: *Out, title: []const u8, rows: []const Pair) !void {
    var lw: usize = 0;
    var vw: usize = 0;
    for (rows) |r| {
        lw = @max(lw, r[0].len);
        vw = @max(vw, r[1].len);
    }
    try centered(a, out, title, lw + 4 + vw);
    try out.append(a, '\n');
    for (rows) |r| {
        try left(a, out, r[0], lw);
        try right(a, out, r[1], vw + 4);
        try out.append(a, '\n');
    }
    try out.appendSlice(a, "\n\n");
}

fn pick(a: A, g: Group, set: Sets, treated: bool) ![]bool {
    const v = try a.alloc(bool, g.ps.len);
    for (v, 0..) |*b, r| {
        const base = g.used[r] and g.treated[r] == treated;
        b.* = base and switch (set) {
            .all => true,
            .region => g.in_region[r],
            .matched => g.matched[r],
        };
    }
    return v;
}

fn upperName(a: A, n: []const u8) ![]const u8 {
    const u = try std.ascii.allocUpperString(a, n);
    return if (std.mem.indexOfScalar(u8, n, '.') == null) std.fmt.allocPrint(a, "WORK.{s}", .{u}) else u;
}

/// Page header after a page break: titles and the BY line (verified).
fn pageHeader(cx: proc.ProcCtx, out: *Out, ds: *const Dataset, s: Spec, rows: []const []const Value) !void {
    if (cx.listing_titles) |titles| try titles.emitTitles(cx.arena, out);
    if (s.by_cols.len > 0) try by.appendLine(cx.arena, out, @constCast(ds), rows[0], s.by_cols);
}

/// Verified (SAS 9.4): an ASSESS VAR= variable outside PSMODEL/CLASS with a
/// missing value is dropped with a WARNING. ponytail: "missing" is checked
/// over all observations of the analysis (BY group), not only the used ones.
fn assessDropped(s: Spec, rows: []const []const Value, ci: usize) bool {
    if (has(s.covs, ci) or has(s.class_cols, ci)) return false;
    for (rows) |row| if (row[ci].isMissing()) return true;
    return false;
}

fn render(cx: proc.ProcCtx, out: *Out, ds: *const Dataset, s: Spec, g: Group, rows: []const []const Value) !void {
    const a = cx.arena;
    const tname = ds.columns.items[s.treat.?].name;
    const control_text = g.control_label;
    const cnt = struct {
        fn f(v: []const bool) usize {
            var c: usize = 0;
            for (v) |b| if (b) {
                c += 1;
            };
            return c;
        }
    }.f;
    const ta = try pick(a, g, .all, true);
    const ca = try pick(a, g, .all, false);
    const tr = try pick(a, g, .region, true);
    const cr = try pick(a, g, .region, false);
    const tm = try pick(a, g, .matched, true);
    const cm = try pick(a, g, .matched, false);
    try out.appendSlice(a, "\nThe PSMATCH Procedure\n\n");
    var info: std.ArrayList(Pair) = .empty;
    try info.append(a, .{ "Data Set", try upperName(a, s.data_name) });
    if (s.out) |o| try info.append(a, .{ "Output Data Set", try upperName(a, o) });
    try info.append(a, .{ "Treatment Variable", tname });
    try info.append(a, .{ "Treated Group", g.treated_label });
    try info.append(a, .{ "All Obs (Treated)", try std.fmt.allocPrint(a, "{d}", .{cnt(ta)}) });
    try info.append(a, .{ "All Obs (Control)", try std.fmt.allocPrint(a, "{d}", .{cnt(ca)}) });
    const reg = s.region;
    const extended = (reg.lower orelse reg.extend) != 0 or (reg.upper orelse reg.extend) != 0;
    try info.append(a, .{ "Support Region", switch (reg.kind) {
        .allobs => if (reg.bounded) "PS Bounded Obs" else "All Obs",
        .cs => if (extended) "Extended Common Support" else "Common Support",
        .treated => "Extended Treated Group",
    } });
    try info.append(a, .{ "Lower PS Support", try best8(a, cx.diags, g.lower) });
    try info.append(a, .{ "Upper PS Support", try best8(a, cx.diags, g.upper) });
    try info.append(a, .{ "Support Region Obs (Treated)", try std.fmt.allocPrint(a, "{d}", .{cnt(tr)}) });
    try info.append(a, .{ "Support Region Obs (Control)", try std.fmt.allocPrint(a, "{d}", .{cnt(cr)}) });
    try keyValue(a, out, "Data Information", info.items);

    // Propensity Score Information (fixed 151-column layout).
    const tlabel = try std.fmt.allocPrint(a, "Treated ({s} = {s})", .{ tname, g.treated_label });
    const clabel = try std.fmt.allocPrint(a, "Control ({s} = {s})", .{ tname, control_text });
    try centered(a, out, "Propensity Score Information", 151);
    try out.appendSlice(a, " \n");
    try spaces(a, out, 142);
    try out.appendSlice(a, "Treated -\n");
    try spaces(a, out, 16);
    for ([_][]const u8{ tlabel, clabel }) |lab| {
        const fill = 58 - lab.len;
        try spaces(a, out, 3);
        // Verified (SAS 9.4): an odd fill puts the extra dash on the left.
        try out.appendNTimes(a, '-', fill - fill / 2);
        try out.appendSlice(a, lab);
        try out.appendNTimes(a, '-', fill / 2);
    }
    try out.appendSlice(a, "     Control\n");
    try spaces(a, out, 49);
    try out.appendSlice(a, "Standard");
    try spaces(a, out, 53);
    try out.appendSlice(a, "Standard");
    try spaces(a, out, 29);
    try out.appendSlice(a, "Mean\n");
    try out.appendSlice(a, "Observations            N     Weight     Mean   Deviation   Minimum   Maximum        N     Weight     Mean   Deviation   Minimum   Maximum   Difference\n\n");
    const labels = [_][]const u8{ "All", "Region", "Matched", "Weighted Matched" };
    const tsets = [_][]bool{ ta, tr, tm, tm };
    const csets = [_][]bool{ ca, cr, cm, cm };
    // Verified (SAS 9.4): the difference column keeps six characters, so a
    // negative difference anywhere drops it to three decimals.
    var diff_dec: usize = 4;
    for (0..4) |li| {
        const dlt = stats(g.ps, tsets[li]).mean - stats(g.ps, csets[li]).mean;
        if (dlt < 0) diff_dec = 3;
    }
    for (labels, 0..) |lab, li| {
        try left(a, out, lab, 16);
        const st = stats(g.ps, tsets[li]);
        const sc = stats(g.ps, csets[li]);
        for ([_]Stats{ st, sc }) |x| {
            try right(a, out, try std.fmt.allocPrint(a, "{d}", .{x.n}), 9);
            try right(a, out, if (li == 3) try fixed(a, x.w, 2) else "", 11);
            try right(a, out, try fixed(a, x.mean, 4), 9);
            try right(a, out, try fixed(a, x.sd, 4), 12);
            try right(a, out, try fixed(a, x.min, 4), 10);
            try right(a, out, try fixed(a, x.max, 4), 10);
        }
        try right(a, out, try fixed(a, st.mean - sc.mean, diff_dec), 13);
        try out.append(a, '\n');
    }
    try out.appendSlice(a, "\n\n");
    var mi: std.ArrayList(Pair) = .empty;
    try mi.append(a, .{ "Distance Metric", "Logit of Propensity Score" });
    try mi.append(a, .{ "Method", "Greedy Matching" });
    try mi.append(a, .{ "Control/Treated Ratio", "1" });
    try mi.append(a, .{ "Order", if (s.order == .descending) "Descending" else "Ascending" });
    try mi.append(a, .{ "Caliper (Logit PS)", try best8(a, cx.diags, g.caliper) });
    try mi.append(a, .{ "Matched Sets", try std.fmt.allocPrint(a, "{d}", .{g.n_sets}) });
    try mi.append(a, .{ "Matched Obs (Treated)", try std.fmt.allocPrint(a, "{d}", .{cnt(tm)}) });
    try mi.append(a, .{ "Matched Obs (Control)", try std.fmt.allocPrint(a, "{d}", .{cnt(cm)}) });
    try mi.append(a, .{ "Total Absolute Difference", try best8(a, cx.diags, g.total_diff) });
    // Drop the trailing blank pair: the next page header follows directly.
    try keyValue(a, out, "Matching Information", mi.items);
    out.items.len -= 1;

    // Standardized Mean Differences (104-column layout).
    try pageHeader(cx, out, ds, s, rows);
    try out.appendSlice(a, "The PSMATCH Procedure\n\n");
    try centered(a, out, "Standardized Mean Differences (Treated - Control)", 104);
    try out.appendSlice(a, " \n");
    try out.appendSlice(a, "                                              Mean     Standard    Standardized      Percent    Variance\n");
    try out.appendSlice(a, "Variable            Observations        Difference    Deviation      Difference    Reduction       Ratio\n\n");
    var vars: std.ArrayList(struct { []const u8, []const f64 }) = .empty;
    if (s.assess_lps) try vars.append(a, .{ "Logit Prop Score", g.lps });
    for (s.assess_vars) |ci| {
        if (assessDropped(s, rows, ci)) continue;
        const v = try a.alloc(f64, rows.len);
        for (rows, 0..) |row, r| v[r] = row[ci].num;
        try vars.append(a, .{ ds.columns.items[ci].name, v });
    }
    // Verified (SAS 9.4): each of the three columns, separately, keeps eight
    // characters: 0.797270 next to 12.97146, -13.6692, 129.7146, -136692.
    var dec = [3]D8{ .{}, .{}, .{} };
    for (vars.items) |vv| {
        const st0 = stats(vv[1], ta);
        const sc0 = stats(vv[1], ca);
        const sd = @sqrt((st0.variance + sc0.variance) / 2);
        dec[1].add(sd);
        for (0..4) |li| {
            const md = stats(vv[1], tsets[li]).mean - stats(vv[1], csets[li]).mean;
            dec[0].add(md);
            dec[2].add(md / sd);
        }
    }
    var dd: [3]usize = undefined;
    for (dec, 0..) |c, k| dd[k] = c.decimals() orelse return proc.failGap(cx.diags, 0, "PROC PSMATCH: a standardized mean difference column of this magnitude is not verified against SAS output", .{});
    for (vars.items) |vv| {
        const st0 = stats(vv[1], ta);
        const sc0 = stats(vv[1], ca);
        const sd = @sqrt((st0.variance + sc0.variance) / 2);
        const d0 = (st0.mean - sc0.mean) / sd;
        for (labels, 0..) |lab, li| {
            const st = stats(vv[1], tsets[li]);
            const sc = stats(vv[1], csets[li]);
            const d = (st.mean - sc.mean) / sd;
            try left(a, out, if (li == 0) vv[0] else "", 20);
            try left(a, out, lab, 16);
            try right(a, out, try fixed(a, st.mean - sc.mean, dd[0]), 14);
            try right(a, out, if (li == 0) try fixed(a, sd, dd[1]) else "", 13);
            try right(a, out, try fixed(a, d, dd[2]), 16);
            try right(a, out, if (li == 0) "" else try fixed(a, @max(0, 100 * (1 - @abs(d) / @abs(d0))), 2), 13);
            try right(a, out, try fixed(a, st.variance / sc.variance, 4), 12);
            try out.append(a, '\n');
        }
    }
    try out.append(a, '\n');
    try centered(a, out, "Standard deviation of All observations used to compute standardized differences", 104);
}

pub fn run(cx: proc.ProcCtx, out: *Out, t: []const lex.Token) diag.Error!void {
    const a = cx.arena;
    const gap = proc.failGap;
    const s = try parse(cx, t);
    const ds = s.input.ds;
    const l0 = line(t, 0);
    // Order is checked group by group below (SAS names the offending pair).
    const groups = try by.checkedSlices(a, ds, s.by_cols, s.by_desc, true, cx.diags);
    // Verified (SAS 9.4): an empty input prints nothing and only notes it.
    if (groups.len == 0 or ds.rows.items.len == 0) return cx.diags.note(l0, "No observations in data set {s}.", .{try upperName(a, s.data_name)});
    var o: ?*Dataset = null;
    if (s.out) |_| {
        const d = try a.create(Dataset);
        d.* = Dataset.init(a, s.out.?);
        for (ds.columns.items) |col| _ = try d.addColumnLike(col.name, col);
        for ([_]?[]const u8{ s.ps_name, s.weight_name, s.matchid_name }) |nm| if (nm) |x| {
            if (d.indexOf(x) != null) return gap(cx.diags, l0, "PROC PSMATCH: an output variable named like an input variable is not verified", .{});
            _ = try d.addColumn(x, .num);
        };
        // Labels verified with PROC CONTENTS on the SAS output data set.
        d.setLabel(s.ps_name, "Propensity Score");
        d.setLabel(s.weight_name, "Matched obs ATT weight");
        if (s.matchid_name) |x| d.setLabel(x, "Matched ID number");
        o = d;
    }
    // Verified (SAS 9.4): without a positive NMATCHMOST= (a gap) the ID
    // statement has no effect and SAS says so.
    if (s.id.len > 0) try cx.diags.warn(l0, "The ID statement is not applicable if a positive NMATCHMOST= value is not specified.", .{});
    for (groups, 0..) |grp, gi| {
        // Verified (SAS 9.4): the group before an out-of-order boundary is not
        // analysed; the message names the BY variable that breaks the order.
        if (!s.notsorted and gi + 1 < groups.len) {
            if (proc.byOrderViolation(groups[gi + 1].rep.?, grp.rep.?, s.by_cols, s.by_desc, ds.sortseq_linguistic orelse @import("../io.zig").global_sortseq_linguistic)) |k| {
                const info = ds.columns.items[s.by_cols[k]];
                const txt = struct {
                    fn f(al: A, col: anytype, v: Value) ![]const u8 {
                        const raw = if (col.format) |spec| try format.apply(al, v, spec) else try proc.cellText(al, v);
                        return std.mem.trim(u8, raw, " ");
                    }
                }.f;
                return cx.diags.fail(error.ParseError, l0, "Data set {s} is not sorted in {s} sequence. The current BY group has {s} = {s} and the next BY group has {s} = {s}.", .{ try upperName(a, s.data_name), if (s.by_desc[k]) @as([]const u8, "descending") else "ascending", info.name, try txt(a, info, grp.rep.?[s.by_cols[k]]), info.name, try txt(a, info, groups[gi + 1].rep.?[s.by_cols[k]]) });
            }
        }
        for (s.assess_vars) |ci| if (assessDropped(s, grp.rows, ci))
            try cx.diags.warn(l0, "The variable {s} in the ASSESS statement is not used because it is not listed in other statements and it also contains missing values.", .{ds.columns.items[ci].name});
        const g = analyze(a, ds, grp.rows, s) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            // Verified (SAS 9.4): a BY group whose treatment variable has one
            // level gets this ERROR and its BY note; the other groups run.
            error.NotBinary => {
                if (s.by_cols.len == 0) return cx.diags.fail(error.ExecError, l0, "The response variable is not a binary variable.", .{});
                try cx.diags.recoverableErr(l0, "The response variable is not a binary variable.", .{});
                try by.reportNote(a, cx.diags, ds, grp.rows[0], s.by_cols);
                continue;
            },
            error.BadTreated => return cx.diags.fail(error.ExecError, l0, "TREATED={s} is not a valid response level for the response variable.", .{s.treated_text}),
            // Verified (SAS 9.4).
            error.Indistinguishable => return cx.diags.fail(error.ExecError, l0, "The propensity scores are indistinguishable for observations in the support region.", .{}),
            // Verified (SAS 9.4) WARNING text; what follows depends on SAS's
            // last iteration ("The support region does not exist." when the
            // groups separate completely, last-iterate scores otherwise).
            error.NoMle => {
                try cx.diags.warn(l0, "The maximum likelihood estimates for the logistic regression model might not exist. The maximum likelihood estimates are based on the last maximum likelihood iteration.", .{});
                return gap(cx.diags, l0, "PROC PSMATCH: continuing after a propensity score fit without maximum likelihood estimates (separation) is not implemented (STAT-PSMATCH-003)", .{});
            },
            error.AllAliased => return gap(cx.diags, l0, "PROC PSMATCH: a PSMODEL whose effects all vanish (one-level CLASS covariates) is not verified", .{}),
            error.NotConverged => return gap(cx.diags, l0, "PROC PSMATCH: a propensity score model that does not converge is not verified", .{}),
            error.Degenerate => return gap(cx.diags, l0, "PROC PSMATCH: a degenerate propensity score fit (fewer than two treated or control observations) is not verified", .{}),
            error.Unmatched => return gap(cx.diags, l0, "PROC PSMATCH: treated units left unmatched by the caliper are not verified", .{}),
        };
        // A SAS 9.4 run picked the later, lower-PS one of two exactly tied
        // controls (one tie only: rule not established).
        // Controls with identical LPS give the same listing whichever is taken
        // (verified on a stacked copy of the data), but not the same OUT= rows.
        if (g.tie) return gap(cx.diags, l0, "PROC PSMATCH: two available controls tied for the nearest match; the SAS tie rule is not verified", .{});
        if (g.tie_same and s.out != null) return gap(cx.diags, l0, "PROC PSMATCH: OUTPUT with controls of identical propensity score tied for a match is not verified", .{});
        // Verified (SAS 9.4): the warning is issued whenever a treated unit in
        // the region stays unmatched, by the caliper or by exhausted controls.
        if (g.short_controls or g.caliper_unmatched > 0) {
            try cx.diags.warnStatus(l0, "Some treated units do not have matched controls because there are not enough available controls for these treated units.", .{});
            if (s.by_cols.len > 0) try by.reportNote(a, cx.diags, ds, grp.rows[0], s.by_cols);
        }
        var page: Out = .empty;
        try pageHeader(cx, &page, ds, s, grp.rows);
        try render(cx, &page, ds, s, g, grp.rows);
        try out.appendSlice(a, page.items);
        if (o) |d| for (grp.rows, 0..) |row, r| {
            if (!g.matched[r]) continue;
            const values = try a.alloc(Value, d.columns.items.len);
            @memcpy(values[0..row.len], row);
            var c = row.len;
            values[c] = .{ .num = g.ps[r] };
            c += 1;
            values[c] = .{ .num = 1 };
            c += 1;
            if (s.matchid_name != null) values[c] = .{ .num = @floatFromInt(g.match_id[r]) };
            try d.appendRow(values);
        };
    }
    if (o) |d| {
        try cx.lib.put(s.out.?, d);
        try cx.diags.note(0, "The data set {s} has {d} observations and {d} variables.", .{ try upperName(a, s.out.?), d.rows.items.len, d.columns.items.len });
    }
    // (S154 Table 101.11): ASSESS draws the
    // standardized mean differences plot by default.
    // SAS 9.4 run: PLOTS=NONE in the ASSESS statement draws none.
    if (s.assess and !s.assess_plots_none and cx.graphsOn()) try proc.missingDefaultGraphNamed(cx, l0, &.{"StdDiffPlot"}, "PROC PSMATCH: the default standardized mean differences plot under ODS GRAPHICS ON is not implemented; use ASSESS / PLOTS=NONE or ODS GRAPHICS OFF", .{});
}

test {
    _ = @import("psmatch_tests.zig");
}
