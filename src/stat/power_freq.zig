//! PROC POWER TWOSAMPLEFREQ TEST=PCHI (asymptotic normal, normal
//! approximation), one scenario per statement (S154 physical pp.7813-7820,
//! formulas p.7891-7892): one-sided power
//!   Phi( [ (p2-p1-p0) sqrt(N w1 w2) - z(1-a) sqrt(pbar(1-pbar)) ] /
//!        sqrt(w2 p1(1-p1) + w1 p2(1-p2)) ),  pbar = w1 p1 + w2 p2,
//! two-sided = upper + lower at alpha/2; N is inverted numerically and
//! rounded up to a multiple of the weight sum.
//! ponytail: TEST=FISHER/FM/FM_RR/LRCHI, scenario lists, solving for
//! proportions, Invalid-input rows and search-bound solutions stay loud gaps.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const lex = @import("../lexer.zig");
const lists = @import("power_lists.zig");
const render = @import("power_render.zig");
const solver = @import("power_solver.zig");
const fns = @import("../functions.zig");
const eq = std.ascii.eqlIgnoreCase;

const Effect = enum { none, groups, diff, odds, risk };
const Size = enum { none, total, per_group, group_ns };
pub const Test = enum { pchi, fisher, lrchi };
pub const Statement = struct {
    line: usize = 0,
    effect: Effect = .none,
    p1: ?f64 = null,
    value: ?f64 = null,
    ref_seen: bool = false,
    size: Size = .none,
    n: ?f64 = null,
    n1: f64 = 0,
    n2: f64 = 0,
    weight1: f64 = 1,
    weight2: f64 = 1,
    weights_explicit: bool = false,
    power: ?f64 = null,
    power_seen: bool = false,
    alpha: f64 = 0.05,
    alpha_explicit: bool = false,
    sides: f64 = 2,
    sides_explicit: bool = false,
    null_difference: f64 = 0,
    null_explicit: bool = false,
    nfractional: bool = false,
    test_kind: Test = .pchi,
};

fn at(t: []const lex.Token, i: usize, tag: lex.Tag) bool {
    return i < t.len and t[i].tag == tag;
}
fn invalid(cx: proc.ProcCtx, line: usize, comptime text: []const u8) diag.Error {
    return cx.diags.fail(error.ParseError, line, "PROC POWER: " ++ text, .{});
}
fn gap(cx: proc.ProcCtx, line: usize, comptime text: []const u8) diag.Error {
    return proc.failGap(cx.diags, line, "PROC POWER: TWOSAMPLEFREQ " ++ text ++ " is not implemented", .{});
}
fn listed(name: []const u8, names: []const []const u8) bool {
    for (names) |candidate| if (eq(name, candidate)) return true;
    return false;
}
fn scalar(cx: proc.ProcCtx, t: []const lex.Token, i: *usize, line: usize) diag.Error!?f64 {
    const values = try lists.numbers(cx, t, i);
    if (values.len != 1) return gap(cx, line, "scenario lists (several values for one option)");
    return values[0];
}
fn pair(cx: proc.ProcCtx, t: []const lex.Token, i: *usize, line: usize) diag.Error![2]f64 {
    var values: std.ArrayList(f64) = .empty;
    if (at(t, i.*, .lparen)) {
        i.* += 1;
        while (!at(t, i.*, .rparen)) {
            if (at(t, i.*, .comma)) i.* += 1;
            if (at(t, i.*, .dot)) return gap(cx, line, "solving for a member of a grouped-number-list");
            if (!at(t, i.*, .number) and !at(t, i.*, .minus) and !at(t, i.*, .plus)) return invalid(cx, line, "expected numbers in a parenthesized group");
            const v = try lists.numbers(cx, t, i);
            for (v) |x| try values.append(cx.arena, x.?);
            if (at(t, i.*, .comma)) i.* += 1;
        }
        i.* += 1;
        if (at(t, i.*, .lparen)) return gap(cx, line, "scenario lists (several parenthesized groups)");
    } else {
        while (true) {
            if (at(t, i.*, .dot)) return gap(cx, line, "solving for a member of a grouped-number-list");
            const v = try lists.numbers(cx, t, i);
            if (v.len != 1) return gap(cx, line, "scenario lists (several values in a crossed group)");
            try values.append(cx.arena, v[0].?);
            if (!at(t, i.*, .pipe)) break;
            i.* += 1;
        }
    }
    if (values.items.len != 2) return invalid(cx, line, "a two-group grouped-number-list must contain exactly 2 values");
    return .{ values.items[0], values.items[1] };
}

pub fn statement(cx: proc.ProcCtx, out: *std.ArrayList(u8), t: []const lex.Token, i: *usize, plotonly: bool) diag.Error!void {
    var s: Statement = .{ .line = t[i.*].line };
    var test_pchi = false;
    i.* += 1;
    while (i.* < t.len and !at(t, i.*, .semicolon) and !at(t, i.*, .eof)) {
        if (!at(t, i.*, .name)) {
            if (at(t, i.*, .comma)) return proc.failGap(cx.diags, t[i.*].line, "PROC POWER: comma-separated scenario lists are not implemented", .{});
            return invalid(cx, t[i.*].line, "unexpected analysis token");
        }
        const name = t[i.*].text;
        const line = t[i.*].line;
        i.* += 1;
        if (eq(name, "nfractional") or eq(name, "nfrac")) {
            if (at(t, i.*, .eq)) return invalid(cx, line, "NFRACTIONAL takes no value");
            s.nfractional = true;
            continue;
        }
        if (!at(t, i.*, .eq)) return invalid(cx, line, "expected option=value");
        i.* += 1;
        if (eq(name, "test")) {
            const choices = try lists.keywords(cx, t, i);
            if (choices.len > 1) return gap(cx, line, "multiple TEST analyses");
            const choice = choices[0];
            if (listed(choice, &.{ "fm", "fm_rr" })) return gap(cx, line, "TEST=FM/FM_RR");
            if (!listed(choice, &.{ "pchi", "fisher", "lrchi" })) return invalid(cx, line, "unknown TEST value");
            s.test_kind = if (eq(choice, "pchi")) .pchi else if (eq(choice, "fisher")) .fisher else .lrchi;
            test_pchi = true;
            continue;
        }
        if (eq(name, "sides")) {
            if (s.sides_explicit) return gap(cx, line, "scenario lists (a repeated option)");
            const choices = try lists.keywords(cx, t, i);
            if (choices.len != 1) return gap(cx, line, "SIDES lists");
            if (!listed(choices[0], &.{ "1", "2", "u", "l" })) return invalid(cx, line, "invalid SIDES value");
            s.sides = if (eq(choices[0], "2")) 2 else if (eq(choices[0], "1")) 1 else if (eq(choices[0], "u")) 3 else 4;
            s.sides_explicit = true;
            continue;
        }
        if (eq(name, "groupproportions") or eq(name, "gproportions") or eq(name, "gprops") or eq(name, "groupps") or eq(name, "gps")) {
            if (s.effect != .none or s.ref_seen) return gap(cx, line, "repeated or combined effect options");
            const v = try pair(cx, t, i, line);
            s.p1 = v[0];
            s.value = v[1];
            s.effect = .groups;
            continue;
        }
        if (eq(name, "groupweights") or eq(name, "gweights")) {
            if (s.weights_explicit) return gap(cx, line, "scenario lists (a repeated option)");
            const v = try pair(cx, t, i, line);
            s.weight1 = v[0];
            s.weight2 = v[1];
            s.weights_explicit = true;
            continue;
        }
        if (eq(name, "groupns") or eq(name, "gns")) {
            if (s.size != .none) return gap(cx, line, "repeated or combined sample-size options");
            const v = try pair(cx, t, i, line);
            s.n1 = v[0];
            s.n2 = v[1];
            s.size = .group_ns;
            continue;
        }
        if (eq(name, "refproportion") or eq(name, "refp")) {
            if (s.ref_seen or s.effect == .groups) return gap(cx, line, "repeated or combined effect options");
            s.p1 = (try scalar(cx, t, i, line)) orelse return gap(cx, line, "solving for the reference proportion");
            s.ref_seen = true;
            continue;
        }
        const kind: ?Effect = if (eq(name, "proportiondiff") or eq(name, "pdiff")) .diff else if (eq(name, "oddsratio") or eq(name, "or")) .odds else if (eq(name, "relativerisk") or eq(name, "rr")) .risk else null;
        if (kind) |k| {
            if (s.effect != .none) return gap(cx, line, "repeated or combined effect options");
            s.value = (try scalar(cx, t, i, line)) orelse return gap(cx, line, "solving for the effect");
            s.effect = k;
            continue;
        }
        if (eq(name, "ntotal") or eq(name, "npergroup") or eq(name, "nperg")) {
            if (s.size != .none) return gap(cx, line, "repeated or combined sample-size options");
            s.n = try scalar(cx, t, i, line);
            s.size = if (eq(name, "ntotal")) .total else .per_group;
        } else if (eq(name, "power")) {
            if (s.power_seen) return gap(cx, line, "scenario lists (a repeated option)");
            s.power = try scalar(cx, t, i, line);
            s.power_seen = true;
        } else if (eq(name, "alpha")) {
            if (s.alpha_explicit) return gap(cx, line, "scenario lists (a repeated option)");
            s.alpha = (try scalar(cx, t, i, line)) orelse return gap(cx, line, "solving for ALPHA");
            s.alpha_explicit = true;
        } else if (eq(name, "nullproportiondiff") or eq(name, "nullpdiff") or eq(name, "nullpd")) {
            if (s.null_explicit) return gap(cx, line, "scenario lists (a repeated option)");
            s.null_difference = (try scalar(cx, t, i, line)) orelse return invalid(cx, line, "null proportion difference must be nonmissing");
            s.null_explicit = true;
        } else if (listed(name, &.{ "nulloddsratio", "nullor", "nullrelativerisk", "nullrr", "outputorder", "dist", "method" })) {
            return proc.failGap(cx.diags, line, "PROC POWER: TWOSAMPLEFREQ option {s} is not implemented", .{name});
        } else return invalid(cx, line, "unknown TWOSAMPLEFREQ option");
    }
    if (!at(t, i.*, .semicolon)) return invalid(cx, s.line, "missing statement semicolon");
    i.* += 1;
    // S154 physical p.7818: a nonzero NULLPROPORTIONDIFF= makes TEST=FM the default.
    if (!test_pchi and s.null_difference != 0) return gap(cx, s.line, "default TEST=FM (nonzero null proportion difference)");
    // p0 is constrained to 0 for LRCHI and FISHER (S154 physical p.7889).
    if (s.test_kind != .pchi and s.null_explicit) return gap(cx, s.line, "NULLPROPORTIONDIFF= with TEST=FISHER or LRCHI");
    const text = try evaluate(cx, s);
    if (!plotonly) try out.appendSlice(cx.arena, text);
}

fn phi(x: f64) f64 {
    const p = fns.gammaP(0.5, x * x / 2);
    return if (x >= 0) 0.5 * (1 + p) else 0.5 * (1 - p);
}
fn quantile(p: f64) f64 {
    var lo: f64 = -40;
    var hi: f64 = 40;
    for (0..200) |_| {
        const mid = lo / 2 + hi / 2;
        if (phi(mid) < p) lo = mid else hi = mid;
    }
    return lo / 2 + hi / 2;
}
const Design = struct {
    p1: f64,
    p2: f64,
    p0: f64,
    w1: f64,
    alpha: f64,
    sides: f64,
    test_kind: Test = .pchi,
    /// LRCHI / FISHER (S154 physical pp.7892-7893): z ~ N(delta, 1).
    fn delta(d: Design, n: f64) f64 {
        const w2 = 1 - d.w1;
        if (d.test_kind == .lrchi) {
            const pbar = d.w1 * d.p1 + w2 * d.p2;
            var sum: f64 = 0;
            for ([_]f64{ d.w1, w2 }, [_]f64{ d.p1, d.p2 }) |w, p| sum += w * p * @log(p / pbar) + w * (1 - p) * @log((1 - p) / (1 - pbar));
            const sign: f64 = if (d.p2 < d.p1) -1 else 1;
            return @sqrt(n) * sign * @sqrt(2 * sum);
        }
        const s2: f64 = if (d.p2 < d.p1) 1 else if (d.p2 > d.p1) -1 else 0;
        const s1: f64 = -s2;
        return @sqrt(4 * n * d.w1 * w2) * (std.math.asin(@sqrt(d.p2 + s2 / (2 * n * w2))) - std.math.asin(@sqrt(d.p1 + s1 / (2 * n * d.w1))));
    }
    fn oneSided(d: Design, n: f64, alpha: f64, upper: bool) f64 {
        const w2 = 1 - d.w1;
        const pbar = d.w1 * d.p1 + w2 * d.p2;
        const effect = (d.p2 - d.p1 - d.p0) * @sqrt(n * d.w1 * w2);
        const z = quantile(1 - alpha);
        const sd = @sqrt(w2 * d.p1 * (1 - d.p1) + d.w1 * d.p2 * (1 - d.p2));
        return phi(((if (upper) effect else -effect) - z * @sqrt(pbar * (1 - pbar))) / sd);
    }
    pub fn power(d: Design, n: f64) f64 {
        if (d.test_kind != .pchi) {
            const delta_n = d.delta(n);
            if (d.sides == 2) {
                const z = quantile(1 - d.alpha / 2);
                return phi(delta_n - z) + phi(-delta_n - z);
            }
            const z = quantile(1 - d.alpha);
            const upper = if (d.sides == 1) d.p2 > d.p1 else d.sides == 3;
            return phi((if (upper) delta_n else -delta_n) - z);
        }
        if (d.sides == 2) return d.oneSided(n, d.alpha / 2, true) + d.oneSided(n, d.alpha / 2, false);
        const upper = if (d.sides == 1) d.p2 - d.p1 - d.p0 > 0 else d.sides == 3;
        return d.oneSided(n, d.alpha, upper);
    }
};

pub const Result = struct { n: f64, power: f64, fractional: ?f64 = null, nominal: ?f64 = null };

pub fn compute(cx: proc.ProcCtx, s: Statement) diag.Error!Result {
    if (s.effect == .none or (s.effect != .groups and !s.ref_seen) or (s.ref_seen and s.effect == .none)) return invalid(cx, s.line, "TWOSAMPLEFREQ needs GROUPPROPORTIONS=, or REFPROPORTION= with PROPORTIONDIFF=, ODDSRATIO= or RELATIVERISK=");
    if (s.size == .none or !s.power_seen) return invalid(cx, s.line, "TWOSAMPLEFREQ needs NTOTAL=, NPERGROUP= or GROUPNS=, and POWER=");
    if (s.size == .group_ns and s.weights_explicit) return invalid(cx, s.line, "The GROUPNS and GROUPWEIGHTS options cannot be used simultaneously");
    if (s.size == .per_group and s.weights_explicit) return invalid(cx, s.line, "The NPERGROUP and GROUPWEIGHTS options cannot be used simultaneously");
    const n_missing = s.size != .group_ns and s.n == null;
    if (n_missing == (s.power == null)) return invalid(cx, s.line, "exactly one of POWER or the sample size must be missing");
    if (s.size == .group_ns and s.power != null) return invalid(cx, s.line, "POWER must be missing with GROUPNS");
    const p1 = s.p1.?;
    const p2 = switch (s.effect) {
        .groups => s.value.?,
        .diff => p1 + s.value.?,
        .odds => s.value.? * p1 / (1 - p1 + s.value.? * p1),
        .risk => s.value.? * p1,
        .none => unreachable,
    };
    if (!(p1 > 0 and p1 < 1 and p2 > 0 and p2 < 1) or !(s.alpha > 0 and s.alpha < 1)) return proc.failGap(cx.diags, s.line, "PROC POWER: an invalid-input scenario (SAS prints the row with Error = Invalid input and a WARNING) is not implemented", .{});
    if (!(s.weight1 > 0 and s.weight2 > 0)) return proc.failGap(cx.diags, s.line, "PROC POWER: an invalid-input scenario (SAS prints the row with Error = Invalid input and a WARNING) is not implemented", .{});
    if (!s.nfractional and (@floor(s.weight1) != s.weight1 or @floor(s.weight2) != s.weight2)) return invalid(cx, s.line, "Group weights must be integers, unless the NFRACTIONAL option is used");
    var d: Design = .{ .p1 = p1, .p2 = p2, .p0 = s.null_difference, .w1 = s.weight1 / (s.weight1 + s.weight2), .alpha = s.alpha, .sides = s.sides, .test_kind = s.test_kind };
    const diff = p2 - p1 - s.null_difference;
    const opposite = (s.sides == 3 and diff < 0) or (s.sides == 4 and diff > 0);
    const multiple = if (s.size == .per_group) @as(f64, 2) else s.weight1 + s.weight2;
    if (s.size == .group_ns or s.n != null) {
        var n: f64 = undefined;
        var nominal: ?f64 = null;
        if (s.size == .group_ns) {
            if (!s.nfractional and (@floor(s.n1) != s.n1 or @floor(s.n2) != s.n2)) return gap(cx, s.line, "GROUPNS rounding");
            if (!(s.n1 >= 2 and s.n2 >= 2)) return gap(cx, s.line, "small group sample sizes");
            n = s.n1 + s.n2;
            d.w1 = s.n1 / n;
        } else if (s.size == .per_group) {
            if (!s.nfractional and @floor(s.n.?) != s.n.?) return gap(cx, s.line, "NPERGROUP rounding");
            n = 2 * s.n.?;
        } else {
            n = if (s.nfractional) s.n.? else multiple * @floor(s.n.? / multiple);
            if (n != s.n.?) nominal = s.n.?;
        }
        if (!(n * d.w1 >= 2 and n * (1 - d.w1) >= 2)) return gap(cx, s.line, "small group sample sizes");
        // The Walters approximation is valid only for N >= 1/(2 w1 w2 |p1-p2|).
        if (s.test_kind == .fisher and n < 1 / (2 * d.w1 * (1 - d.w1) * @abs(p1 - p2))) return gap(cx, s.line, "TEST=FISHER below the validity bound of the Walters approximation");
        if (opposite) try cx.diags.warnStatus(s.line, "The effect is in the opposite direction from the alternative hypothesis in one of the scenarios in the output table.", .{});
        if (nominal != null) try cx.diags.note(s.line, "The input sample size is adjusted in one scenario in the output table.", .{});
        return .{ .n = n, .power = d.power(n), .nominal = nominal };
    }
    const target = s.power.?;
    if (target < 0 or target > 1) return invalid(cx, s.line, "POWER must lie between zero and one");
    if (target == 0 or target == 1 or diff == 0 or opposite or target <= (if (s.sides == 2) s.alpha else s.alpha)) return proc.failGap(cx.diags, s.line, "PROC POWER: an invalid-input scenario (SAS prints the row with Error = Invalid input and a WARNING) is not implemented", .{});
    const lower: f64 = if (s.test_kind == .fisher) @max(4, 1 / (2 * d.w1 * (1 - d.w1) * @abs(p1 - p2))) else 4;
    var upper: f64 = lower;
    while (upper < 1e9 and d.power(upper) < target) upper *= 2;
    const r = solver.invert(d, Design.power, target, lower, upper, .{});
    if (r.status == .target_below_range) return gap(cx, s.line, "sample size at the search bound");
    if (r.status != .converged) return proc.failGap(cx.diags, s.line, "PROC POWER: sample-size inversion did not converge ({s})", .{@tagName(r.status)});
    if (s.size == .per_group) {
        const per = if (s.nfractional) return gap(cx, s.line, "NFRACTIONAL with NPERGROUP") else @ceil(r.x / 2);
        return .{ .n = per, .power = d.power(2 * per) };
    }
    if (s.nfractional) {
        const n = @ceil(r.x);
        return .{ .n = n, .power = d.power(n), .fractional = r.x };
    }
    const n = multiple * @ceil(r.x / multiple);
    return .{ .n = n, .power = d.power(n) };
}

/// Fixed elements: supplied options first in SAS internal order (sides,
/// null difference, alpha, proportions/effect, weights or group sizes,
/// sample size, power), then defaults (SAS 9.4 runs of 2026-11-29).
pub fn evaluate(cx: proc.ProcCtx, s: Statement) diag.Error![]const u8 {
    const r = try compute(cx, s);
    const a = cx.arena;
    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(a, switch (s.test_kind) {
        .pchi => "The POWER Procedure\nPearson Chi-square Test for Proportion Difference\n\nFixed Scenario Elements\n\nDistribution Asymptotic normal\nMethod Normal approximation\n",
        .lrchi => "The POWER Procedure\nLikelihood Ratio Chi-square Test for Two Proportions\n\nFixed Scenario Elements\n\nDistribution Asymptotic normal\nMethod Normal approximation\n",
        .fisher => "The POWER Procedure\nFisher's Exact Conditional Test for Two Proportions\n\nFixed Scenario Elements\n\nDistribution Exact conditional\nMethod Walters normal approximation\n",
    });
    const sides_text: []const u8 = if (s.sides == 1) "1" else if (s.sides == 3) "U" else if (s.sides == 4) "L" else "2";
    const null_label: []const u8 = switch (s.effect) {
        .odds => "Null Odds Ratio",
        .risk => "Null Relative Risk",
        else => "Null Proportion Difference",
    };
    const null_value: f64 = if (s.effect == .odds or s.effect == .risk) 1 else s.null_difference;
    const weights_shown = s.size == .total;
    for ([_]bool{ true, false }) |pass| {
        if (s.sides_explicit == pass) try field(a, &out, "Number of Sides", sides_text);
        if (s.null_explicit == pass and s.test_kind == .pchi) try number(a, &out, null_label, null_value);
        if (s.alpha_explicit == pass) try number(a, &out, "Alpha", s.alpha);
        if (pass) {
            if (s.effect == .groups) {
                try number(a, &out, "Group 1 Proportion", s.p1.?);
                try number(a, &out, "Group 2 Proportion", s.value.?);
            } else {
                try number(a, &out, "Reference (Group 1) Proportion", s.p1.?);
                try number(a, &out, switch (s.effect) {
                    .diff => "Proportion Difference",
                    .odds => "Odds Ratio",
                    else => "Relative Risk",
                }, s.value.?);
            }
            if (s.size == .group_ns) {
                try number(a, &out, "Group 1 Sample Size", s.n1);
                try number(a, &out, "Group 2 Sample Size", s.n2);
            }
            if (weights_shown and s.weights_explicit) try weights(a, &out, s);
            if (s.n) |n| switch (s.size) {
                .total => if (r.nominal) |nominal| {
                    try number(a, &out, "Nominal Total Sample Size", nominal);
                    try number(a, &out, "Actual Total Sample Size", r.n);
                } else try number(a, &out, "Total Sample Size", n),
                .per_group => try number(a, &out, "Sample Size per Group", n),
                else => {},
            };
            if (s.power) |p| try number(a, &out, "Nominal Power", p);
        } else if (weights_shown and !s.weights_explicit) try weights(a, &out, s);
    }
    try out.appendSlice(a, "\n");
    const p = try render.probability(a, r.power);
    if (s.power == null) {
        try out.appendSlice(a, try std.fmt.allocPrint(a, "Computed Power\n\nPower\n\n{s}\n\n", .{p}));
    } else if (s.size == .per_group) {
        try out.appendSlice(a, try std.fmt.allocPrint(a, "Computed N per Group\n\nActual N per\nPower Group\n\n{s} {d:.0}\n\n", .{ p, r.n }));
    } else if (r.fractional) |x| {
        try out.appendSlice(a, try std.fmt.allocPrint(a, "Computed Ceiling N Total\n\nFractional Actual Ceiling\nN Total Power N Total\n\n{d:.6} {s} {d:.0}\n\n", .{ x, p, r.n }));
    } else {
        try out.appendSlice(a, try std.fmt.allocPrint(a, "Computed N Total\n\nActual N\nPower Total\n\n{s} {d:.0}\n\n", .{ p, r.n }));
    }
    return out.toOwnedSlice(a);
}
fn weights(a: std.mem.Allocator, out: *std.ArrayList(u8), s: Statement) !void {
    try number(a, out, "Group 1 Weight", s.weight1);
    try number(a, out, "Group 2 Weight", s.weight2);
}
fn field(a: std.mem.Allocator, out: *std.ArrayList(u8), label: []const u8, value: []const u8) !void {
    try out.appendSlice(a, try std.fmt.allocPrint(a, "{s} {s}\n", .{ label, value }));
}
fn number(a: std.mem.Allocator, out: *std.ArrayList(u8), label: []const u8, value: f64) !void {
    try out.appendSlice(a, try std.fmt.allocPrint(a, "{s} {d}\n", .{ label, value }));
}

test "STAT-POWER-006 PCHI normal-approximation power by hand and SAS 9.4" {
    const t = std.testing;
    // p1=.3 p2=.5 N=100 balanced: sqrt(N w1 w2)=5, effect 1.0, pbar=.4,
    // sd=sqrt(.23); upper = Phi((1 - 1.959964*sqrt(.24))/sqrt(.23)) = Phi(0.08277).
    const d: Design = .{ .p1 = 0.3, .p2 = 0.5, .p0 = 0, .w1 = 0.5, .alpha = 0.05, .sides = 2 };
    const upper = phi((1 - 1.959963984540054 * @sqrt(0.24)) / @sqrt(0.23));
    const lower = phi((-1 - 1.959963984540054 * @sqrt(0.24)) / @sqrt(0.23));
    try t.expect(@abs(d.power(100) - (upper + lower)) < 1e-9);
    try t.expect(@abs(d.power(100) - 0.533) < 0.0005); // SAS 9.4
    try t.expect(@abs(quantile(0.975) - 1.959963984540054) < 1e-9);
    // One-sided closed form (S154 p.7891): N = [z_a sqrt(pbar qbar) + z_b sqrt(w2 p1q1 + w1 p2q2)]^2 / (w1 w2 d^2).
    const za = quantile(0.95);
    const zb = quantile(0.8);
    const closed = std.math.pow(f64, za * @sqrt(0.24) + zb * @sqrt(0.23), 2) / (0.25 * 0.04);
    try t.expect(@abs(closed - 146.273975) < 5e-7); // SAS 9.4 Fractional N Total
}

test "STAT-POWER-006 LRCHI and FISHER approximations by hand and SAS 9.4" {
    const t = std.testing;
    // LRCHI p1=.3 p2=.5 N=100: pbar=.4, sum = .5[.3 ln(.75) + .7 ln(7/6)] + .5[.5 ln(1.25) + .5 ln(5/6)].
    const sum = 0.5 * (0.3 * @log(0.75) + 0.7 * @log(7.0 / 6.0)) + 0.5 * (0.5 * @log(1.25) + 0.5 * @log(5.0 / 6.0));
    const lr_delta = 10 * @sqrt(2 * sum);
    const z = 1.959963984540054;
    const lr: Design = .{ .p1 = 0.3, .p2 = 0.5, .p0 = 0, .w1 = 0.5, .alpha = 0.05, .sides = 2, .test_kind = .lrchi };
    try t.expect(@abs(lr.power(100) - (phi(lr_delta - z) + phi(-lr_delta - z))) < 1e-9);
    try t.expect(@abs(lr.power(100) - 0.536) < 0.0005); // SAS 9.4
    // FISHER (Walters): delta = sqrt(100) [asin(sqrt(.49)) - asin(sqrt(.31))].
    const fd = 10 * (std.math.asin(@as(f64, 0.7)) - std.math.asin(@sqrt(@as(f64, 0.31))));
    const fisher: Design = .{ .p1 = 0.3, .p2 = 0.5, .p0 = 0, .w1 = 0.5, .alpha = 0.05, .sides = 2, .test_kind = .fisher };
    try t.expect(@abs(fisher.power(100) - (phi(fd - z) + phi(-fd - z))) < 1e-9);
    try t.expect(@abs(fisher.power(100) - 0.456) < 0.0005); // SAS 9.4
    // At the validity bound N = 1/(2 w1 w2 |p1-p2|) = 10 the corrected
    // arcsines coincide: power = alpha (SAS 9.4 prints 0.050).
    try t.expect(@abs(fisher.power(10) - 0.05) < 1e-9);
}
