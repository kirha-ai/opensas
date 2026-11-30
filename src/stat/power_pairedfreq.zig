//! PROC POWER PAIREDFREQ (S154 physical pp.7779-7786; analyses pp.7892-7895):
//! the conditional McNemar test, DIST=EXACT_COND and DIST=NORMAL with
//! METHOD=EXACT (unconditional power averaged over nD ~ Bin(N, p10+p01) of
//! the one-sample exact or null-variance z test of p01/(p01+p10) against
//! DPR0/(1+DPR0)), METHOD=CONNOR and METHOD=MIETTINEN (closed forms, forward
//! power and inverse NPAIRS, smallest whole N). All nine effect
//! parameterizations of p.7784 are converted to (p10, p01).
//! Listing layout and fixed-element order (supplied options first in the
//! internal order of p.7782, then defaults) follow a batched SAS 9.4 run of
//! 26 scenarios (2026-11-29).
//! ponytail: scenario lists, NFRACTIONAL with a supplied NPAIRS, OUTPUTORDER=, SIDES=1 with a zero
//! effect, and NULLDISCPROPRATIO= with CONNOR/MIETTINEN stay loud.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const lex = @import("../lexer.zig");
const f = @import("../functions.zig");
const lists = @import("power_lists.zig");
const render = @import("power_render.zig");
const onefreq = @import("power_onefreq.zig");
const eq = std.ascii.eqlIgnoreCase;

pub const Method = enum { exact, connor, miettinen };
pub const Sides = enum { two, upper, lower };

fn phi(x: f64) f64 {
    const p = f.gammaP(0.5, x * x / 2);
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

pub const Design = struct {
    normal: bool = false,
    method: Method = .exact,
    sides: Sides = .two,
    alpha: f64 = 0.05,
    null_ratio: f64 = 1,
    p10: f64,
    p01: f64,

    pub const Result = struct { power: f64, actual: f64 = 0 };

    /// METHOD=EXACT (S154 p.7894): sum over nD of P(nD) times the
    /// conditional rejection probability of the one-sample test.
    pub fn exact(d: Design, n: f64) Result {
        const pd = d.p10 + d.p01;
        const p1 = d.p01 / pd;
        const p0 = d.null_ratio / (1 + d.null_ratio);
        const a = if (d.sides == .two) d.alpha / 2 else d.alpha;
        const zl = quantile(a);
        const zu = quantile(1 - a);
        var power: f64 = 0;
        var actual: f64 = 0;
        var lchoose: f64 = 0; // log C(n, k), accumulated
        var k: f64 = 0;
        while (k <= n) : (k += 1) {
            if (k > 0) lchoose += @log((n - k + 1) / k);
            const w = if (pd >= 1) (if (k == n) @as(f64, 1) else 0) else @exp(lchoose + k * @log(pd) + (n - k) * @log(1 - pd));
            if (k > 0 and w > 0) {
                var lower: ?f64 = null;
                var upper: ?f64 = null;
                var c: f64 = 0;
                while (c <= k) : (c += 1) {
                    const z = (c - k * p0) / @sqrt(k * p0 * (1 - p0));
                    const lower_in = if (d.normal) z <= zl else onefreq.lowerTail(k, p0, c) <= a;
                    const upper_in = if (d.normal) z >= zu else onefreq.upperTail(k, p0, c) <= a;
                    if (d.sides != .upper and lower_in) lower = c;
                    if (d.sides != .lower and upper_in and upper == null) upper = c;
                }
                var rp: f64 = 0;
                var ra: f64 = 0;
                if (lower) |lc| {
                    rp += onefreq.lowerTail(k, p1, lc);
                    ra += onefreq.lowerTail(k, p0, lc);
                }
                if (upper) |uc| {
                    rp += onefreq.upperTail(k, p1, uc);
                    ra += onefreq.upperTail(k, p0, uc);
                }
                power += w * rp;
                actual += w * ra;
            }
        }
        return .{ .power = power, .actual = actual };
    }

    /// One-sided upper approximate power at level `a` (p.7894-7895); the
    /// lower side is the same with the effect negated.
    fn approxSide(d: Design, n: f64, a: f64, sign: f64) f64 {
        const pd = d.p10 + d.p01;
        const delta = sign * (d.p01 - d.p10);
        const z = quantile(1 - a);
        return switch (d.method) {
            .connor => phi((delta * @sqrt(n) - z * @sqrt(pd)) / @sqrt(pd - delta * delta)),
            .miettinen => phi((delta * @sqrt(n * pd) - z * pd) / @sqrt(pd * pd - delta * delta * (3 + pd) / 4)),
            .exact => unreachable,
        };
    }
    pub fn approx(d: Design, n: f64) f64 {
        return switch (d.sides) {
            .upper => d.approxSide(n, d.alpha, 1),
            .lower => d.approxSide(n, d.alpha, -1),
            .two => d.approxSide(n, d.alpha / 2, 1) + d.approxSide(n, d.alpha / 2, -1),
        };
    }
};

const Opt = enum { sides, null_ratio, alpha, paired_ps, pdiff, odds_ratio, rel_risk, corr, discps, disc_diff, total_disc, ref_p, disc_ratio, npairs, power };

const Statement = struct {
    line: usize,
    normal: ?bool = null,
    method: ?Method = null,
    sides: ?[]const u8 = null,
    values: [@typeInfo(Opt).@"enum".fields.len]?f64 = .{null} ** @typeInfo(Opt).@"enum".fields.len,
    seen: [@typeInfo(Opt).@"enum".fields.len]bool = .{false} ** @typeInfo(Opt).@"enum".fields.len,
    nfractional: bool = false,
    second: ?f64 = null, // second member of DISCPROPORTIONS= / PAIREDPROPORTIONS=
};

fn at(t: []const lex.Token, i: usize, tag: lex.Tag) bool {
    return i < t.len and t[i].tag == tag;
}
fn invalid(cx: proc.ProcCtx, line: usize, comptime text: []const u8) diag.Error {
    return cx.diags.fail(error.ParseError, line, "PROC POWER: " ++ text, .{});
}
fn gap(cx: proc.ProcCtx, line: usize, comptime text: []const u8) diag.Error {
    return proc.failGap(cx.diags, line, "PROC POWER: " ++ text ++ " is not implemented", .{});
}
fn single(cx: proc.ProcCtx, values: []const ?f64, line: usize) diag.Error!?f64 {
    if (values.len != 1) return gap(cx, line, "PAIREDFREQ scenario lists");
    return values[0];
}

fn optionOf(name: []const u8) ?Opt {
    const Alias = struct { []const u8, Opt };
    for ([_]Alias{
        .{ "alpha", .alpha },          .{ "corr", .corr },                .{ "discproportions", .discps },
        .{ "discps", .discps },        .{ "discpropdiff", .disc_diff },   .{ "discpdiff", .disc_diff },
        .{ "discpropratio", .disc_ratio }, .{ "discpratio", .disc_ratio }, .{ "npairs", .npairs },
        .{ "nulldiscpropratio", .null_ratio }, .{ "nulldiscpratio", .null_ratio }, .{ "nullratio", .null_ratio },
        .{ "nullr", .null_ratio },     .{ "oddsratio", .odds_ratio },     .{ "or", .odds_ratio },
        .{ "pairedproportions", .paired_ps }, .{ "pproportions", .paired_ps }, .{ "pairedps", .paired_ps },
        .{ "pps", .paired_ps },        .{ "power", .power },              .{ "proportiondiff", .pdiff },
        .{ "pdiff", .pdiff },          .{ "refproportion", .ref_p },      .{ "refp", .ref_p },
        .{ "relativerisk", .rel_risk }, .{ "rr", .rel_risk },             .{ "totalpropdisc", .total_disc },
        .{ "totalpdisc", .total_disc }, .{ "pdisc", .total_disc },
    }) |entry| if (eq(name, entry[0])) return entry[1];
    return null;
}

/// Parses PAIREDFREQ at `i.*` through its semicolon and appends the listing.
pub fn statement(cx: proc.ProcCtx, out: *std.ArrayList(u8), t: []const lex.Token, i: *usize, plotonly: bool) diag.Error!void {
    var s: Statement = .{ .line = t[i.*].line };
    i.* += 1;
    while (i.* < t.len and !at(t, i.*, .semicolon) and !at(t, i.*, .eof)) {
        if (!at(t, i.*, .name)) {
            if (at(t, i.*, .comma)) return gap(cx, t[i.*].line, "comma-separated scenario lists");
            return invalid(cx, t[i.*].line, "unexpected token in the analysis statement");
        }
        const name = t[i.*].text;
        const line = t[i.*].line;
        i.* += 1;
        if (eq(name, "nfractional") or eq(name, "nfrac")) {
            if (at(t, i.*, .eq)) return invalid(cx, line, "NFRACTIONAL takes no value");
            s.nfractional = true;
            continue;
        }
        if (eq(name, "outputorder")) return gap(cx, line, "OUTPUTORDER=");
        if (eq(name, "test") and !at(t, i.*, .eq)) continue; // TEST alone = MCNEMAR
        if (!at(t, i.*, .eq)) return invalid(cx, line, "expected option=value");
        i.* += 1;
        if (eq(name, "test") or eq(name, "dist") or eq(name, "method") or eq(name, "sides")) {
            const words = try lists.keywords(cx, t, i);
            if (words.len != 1) return gap(cx, line, "PAIREDFREQ keyword lists");
            const c = words[0];
            if (eq(name, "test")) {
                if (!eq(c, "mcnemar")) return invalid(cx, line, "TEST= must be MCNEMAR");
            } else if (eq(name, "dist")) {
                if (eq(c, "exact_cond")) s.normal = false else if (eq(c, "normal")) s.normal = true else return invalid(cx, line, "DIST= must be EXACT_COND or NORMAL");
            } else if (eq(name, "method")) {
                s.method = if (eq(c, "exact")) .exact else if (eq(c, "connor")) .connor else if (eq(c, "miettinen")) .miettinen else return invalid(cx, line, "METHOD= must be CONNOR, EXACT or MIETTINEN");
            } else {
                if (!(eq(c, "1") or eq(c, "2") or eq(c, "u") or eq(c, "l"))) return invalid(cx, line, "invalid SIDES value");
                s.sides = c;
                s.seen[@intFromEnum(Opt.sides)] = true;
            }
            continue;
        }
        const opt = optionOf(name) orelse return invalid(cx, line, "unknown PAIREDFREQ option");
        const k = @intFromEnum(opt);
        if (opt == .discps or opt == .paired_ps) {
            const g = try lists.groups(cx, t, i);
            if (g.first.len != 1 or g.second.len != 1) return gap(cx, line, "PAIREDFREQ scenario lists");
            s.values[k] = g.first[0] orelse return invalid(cx, line, "proportions must be nonmissing");
            s.second = g.second[0] orelse return invalid(cx, line, "proportions must be nonmissing");
        } else {
            s.values[k] = try single(cx, try lists.numbers(cx, t, i), line);
            if (s.values[k] == null and opt != .npairs and opt != .power) return invalid(cx, line, "PAIREDFREQ solves only for POWER or NPAIRS (this option must be nonmissing)");
        }
        s.seen[k] = true;
    }
    if (!at(t, i.*, .semicolon)) return invalid(cx, s.line, "missing statement semicolon");
    i.* += 1;
    const text = try evaluate(cx, s);
    if (!plotonly) try out.appendSlice(cx.arena, text);
}

fn has(s: Statement, o: Opt) bool {
    return s.seen[@intFromEnum(o)];
}
fn val(s: Statement, o: Opt) f64 {
    return s.values[@intFromEnum(o)].?;
}

/// Converts the supplied parameterization to (p10, p01) (S154 p.7784, p.7892).
fn proportions(cx: proc.ProcCtx, s: Statement) diag.Error![2]f64 {
    const disc = has(s, .discps);
    const dd = has(s, .disc_diff);
    const dr = has(s, .disc_ratio);
    const td = has(s, .total_disc);
    const rp = has(s, .ref_p);
    const pp = has(s, .paired_ps);
    const pdf = has(s, .pdiff);
    const orr = has(s, .odds_ratio);
    const rr = has(s, .rel_risk);
    const cr = has(s, .corr);
    const count = @as(u8, @intFromBool(disc)) + @intFromBool(dd) + @intFromBool(dr) + @intFromBool(pp) + @intFromBool(pdf) + @intFromBool(orr) + @intFromBool(rr);
    if (count != 1) return invalid(cx, s.line, "specify exactly one PAIREDFREQ effect parameterization (p.7784)");
    if (disc) {
        if (td or rp or cr) return invalid(cx, s.line, "DISCPROPORTIONS= cannot be combined with TOTALPROPDISC=, REFPROPORTION= or CORR=");
        return .{ val(s, .discps), s.second.? };
    }
    if (dd or dr) {
        if (cr or td == rp) return invalid(cx, s.line, "DISCPROPDIFF= and DISCPROPRATIO= need exactly one of TOTALPROPDISC= and REFPROPORTION=");
        if (dd) {
            const diff = val(s, .disc_diff);
            if (td) return .{ (val(s, .total_disc) - diff) / 2, (val(s, .total_disc) + diff) / 2 };
            return .{ val(s, .ref_p), val(s, .ref_p) + diff };
        }
        const ratio = val(s, .disc_ratio);
        if (td) return .{ val(s, .total_disc) / (1 + ratio), val(s, .total_disc) * ratio / (1 + ratio) };
        return .{ val(s, .ref_p), val(s, .ref_p) * ratio };
    }
    if (!cr or td) return invalid(cx, s.line, "paired-proportion parameterizations need CORR= (and no TOTALPROPDISC=)");
    var p1: f64 = undefined;
    var p2: f64 = undefined;
    if (pp) {
        if (rp) return invalid(cx, s.line, "PAIREDPROPORTIONS= cannot be combined with REFPROPORTION=");
        p1 = val(s, .paired_ps);
        p2 = s.second.?;
    } else {
        if (!rp) return invalid(cx, s.line, "PROPORTIONDIFF=, ODDSRATIO= and RELATIVERISK= need REFPROPORTION=");
        p1 = val(s, .ref_p);
        if (pdf) p2 = p1 + val(s, .pdiff) else if (rr) p2 = p1 * val(s, .rel_risk) else {
            const odds = val(s, .odds_ratio) * p1 / (1 - p1);
            p2 = odds / (1 + odds);
        }
    }
    if (!(p1 > 0 and p1 < 1 and p2 > 0 and p2 < 1)) return invalid(cx, s.line, "paired proportions must lie strictly between zero and one");
    const p01 = (1 - p1) * p2 - val(s, .corr) * @sqrt(p1 * (1 - p1) * p2 * (1 - p2));
    return .{ p01 + p1 - p2, p01 };
}

pub fn evaluate(cx: proc.ProcCtx, s: Statement) diag.Error![]const u8 {
    const a = cx.arena;
    const normal = s.normal orelse false;
    const method = s.method orelse .exact;
    if (!normal and method != .exact) return invalid(cx, s.line, "METHOD=CONNOR and METHOD=MIETTINEN are valid only for DIST=NORMAL");
    if (!has(s, .power)) return invalid(cx, s.line, "The POWER option is required");
    if (!has(s, .npairs)) return invalid(cx, s.line, "NPAIRS= is required");
    const solving = s.values[@intFromEnum(Opt.npairs)] == null;
    if (solving == (s.values[@intFromEnum(Opt.power)] == null)) return invalid(cx, s.line, "exactly one of POWER= and NPAIRS= must be missing");
    if (solving and method == .exact) return invalid(cx, s.line, "NPAIRS is not available as a result option for METHOD=EXACT");
    if (s.nfractional and method == .exact) return invalid(cx, s.line, "NFRACTIONAL cannot be used with METHOD=EXACT");
    if (s.nfractional and !solving) return gap(cx, s.line, "PAIREDFREQ NFRACTIONAL with a supplied NPAIRS");
    if (has(s, .null_ratio) and method != .exact) {
        if (val(s, .null_ratio) != 1) return invalid(cx, s.line, "NULLDISCPROPRATIO= other than 1 is not available for METHOD=CONNOR or METHOD=MIETTINEN");
        return gap(cx, s.line, "NULLDISCPROPRATIO= with METHOD=CONNOR or METHOD=MIETTINEN");
    }
    const alpha = if (has(s, .alpha)) val(s, .alpha) else 0.05;
    if (!(alpha > 0 and alpha < 1)) return invalid(cx, s.line, "ALPHA must lie strictly between zero and one");
    const null_ratio = if (has(s, .null_ratio)) val(s, .null_ratio) else 1;
    if (!(null_ratio > 0)) return invalid(cx, s.line, "NULLDISCPROPRATIO must be positive");
    const p = try proportions(cx, s);
    if (!(p[0] > 0 and p[1] > 0 and p[0] + p[1] <= 1)) return invalid(cx, s.line, "discordant proportions must be positive with a sum of at most one");
    // The effect is DPR = p01/p10 against DPR0 (upper: DPR > DPR0).
    const ratio = p[1] / p[0];
    const sides_text = s.sides orelse "2";
    var sides: Sides = if (eq(sides_text, "u")) .upper else if (eq(sides_text, "l")) .lower else .two;
    if (eq(sides_text, "1")) {
        if (ratio == null_ratio) return gap(cx, s.line, "SIDES=1 with a zero effect");
        sides = if (ratio > null_ratio) .upper else .lower;
    }
    const d: Design = .{ .normal = normal, .method = method, .sides = sides, .alpha = alpha, .null_ratio = null_ratio, .p10 = p[0], .p01 = p[1] };

    var n: f64 = undefined;
    var result: Design.Result = undefined;
    var nominal: f64 = 0;
    var fractional: f64 = 0;
    if (!solving) {
        n = val(s, .npairs);
        if (@floor(n) != n) return gap(cx, s.line, "a fractional NPAIRS (sample-size adjustment, STAT-POWER-010)");
        if (n < 1) return gap(cx, s.line, "a number of pairs below one (SAS prints Error = Invalid input)");
        if (method == .exact) {
            if (n > 5000) return gap(cx, s.line, "exact enumeration beyond 5000 pairs");
            result = d.exact(n);
        } else result = .{ .power = d.approx(n) };
    } else {
        nominal = val(s, .power);
        if (!(nominal > 0 and nominal < 1)) return gap(cx, s.line, "a target power of 0 or 1 (SAS prints Error = Invalid input)");
        if (ratio == null_ratio or (sides == .upper and ratio < null_ratio) or (sides == .lower and ratio > null_ratio)) return gap(cx, s.line, "an unsolvable sample-size scenario (SAS prints Error = Invalid input)");
        if (d.approx(1) >= nominal) return gap(cx, s.line, "a sample-size solution at N = 1 (search bound)");
        var lo: f64 = 1;
        var hi: f64 = 2;
        while (d.approx(hi) < nominal) {
            lo = hi;
            hi *= 2;
            if (hi > 1e9) return gap(cx, s.line, "a sample-size solution beyond the search bound");
        }
        while (hi - lo > 1) {
            const mid = @floor((lo + hi) / 2);
            if (d.approx(mid) >= nominal) hi = mid else lo = mid;
        }
        n = hi;
        result = .{ .power = d.approx(hi) };
        if (s.nfractional) {
            // Continuous root in (hi - 1, hi]; the power increases with N.
            var flo = hi - 1;
            var fhi = hi;
            for (0..200) |_| {
                const mid = flo / 2 + fhi / 2;
                if (d.approx(mid) >= nominal) fhi = mid else flo = mid;
            }
            fractional = fhi;
        }
    }
    if (!std.math.isFinite(result.power)) return gap(cx, s.line, "a power outside the implemented numerical domain");
    if (!solving and ((sides == .upper and ratio < null_ratio) or (sides == .lower and ratio > null_ratio)))
        try cx.diags.warnStatus(s.line, "The effect is in the opposite direction from the alternative hypothesis in one of the scenarios in the output table.", .{});
    if (!solving and ratio == null_ratio)
        try cx.diags.warnStatus(s.line, "The magnitude of the effect is zero in one of the scenarios in the output table.", .{});

    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(a, "The POWER Procedure\n");
    try out.appendSlice(a, if (normal) "McNemar Normal Approximation Test\n" else "McNemar Exact Conditional Test\n");
    try out.appendSlice(a, "\nFixed Scenario Elements\n\n");
    try out.appendSlice(a, if (normal) "Distribution Asymptotic normal\n" else "Distribution Exact conditional\n");
    try out.appendSlice(a, switch (method) {
        .exact => "Method Exact\n",
        .connor => "Method Connor normal approximation\n",
        .miettinen => "Method Miettinen normal approximation\n",
    });
    const disc_ref = has(s, .disc_diff) or has(s, .disc_ratio);
    for ([_]bool{ true, false }) |pass| {
        for (std.enums.values(Opt)) |o| {
            if (has(s, o) != pass) continue;
            const default_row = o == .sides or o == .alpha or (o == .null_ratio and method == .exact);
            if (!pass and !default_row) continue;
            const v = s.values[@intFromEnum(o)];
            switch (o) {
                .sides => try out.appendSlice(a, try std.fmt.allocPrint(a, "Number of Sides {s}\n", .{if (eq(sides_text, "u")) "U" else if (eq(sides_text, "l")) "L" else sides_text})),
                .null_ratio => try field(a, &out, "Null Ratio of Discordant Proportions", null_ratio),
                .alpha => try field(a, &out, if (method == .exact) "Nominal Alpha" else "Alpha", alpha),
                .paired_ps => {
                    try field(a, &out, "Proportion 1", v.?);
                    try field(a, &out, "Proportion 2", s.second.?);
                },
                .discps => {
                    try field(a, &out, "Success-Failure Proportion", v.?);
                    try field(a, &out, "Failure-Success Proportion", s.second.?);
                },
                .pdiff => try field(a, &out, "Proportion Difference", v.?),
                .odds_ratio => try field(a, &out, "Odds Ratio", v.?),
                .rel_risk => try field(a, &out, "Relative Risk", v.?),
                .corr => try field(a, &out, "Correlation", v.?),
                .disc_diff => try field(a, &out, "Discordant Proportion Difference", v.?),
                .total_disc => try field(a, &out, "Total Proportion Discordant", v.?),
                .ref_p => try field(a, &out, if (disc_ref) "Success-Failure Proportion" else "Reference Proportion", v.?),
                .disc_ratio => try field(a, &out, "Ratio of Discordant Proportions", v.?),
                .npairs => if (v) |x| try field(a, &out, "Number of Pairs", x),
                .power => if (v) |x| try field(a, &out, "Nominal Power", x),
            }
        }
    }
    try out.appendSlice(a, "\n");
    if (solving and s.nfractional) {
        try out.appendSlice(a, try std.fmt.allocPrint(a, "Computed Ceiling N Pairs\n\nFractional Actual Ceiling\nN Pairs Power N Pairs\n\n{d:.6} {s} {d}\n", .{ fractional, try render.probability(a, result.power), n }));
    } else if (solving) {
        try out.appendSlice(a, try std.fmt.allocPrint(a, "Computed N Pairs\n\nActual N\nPower Pairs\n\n{s} {d}\n", .{ try render.probability(a, result.power), n }));
    } else if (method == .exact) {
        // Actual Alpha: four decimals, trailing zeros dropped (as ONESAMPLEFREQ).
        try out.appendSlice(a, try std.fmt.allocPrint(a, "Computed Power\n\nActual\nAlpha Power\n\n{d} {s}\n", .{ @round(result.actual * 10000) / 10000, try render.probability(a, result.power) }));
    } else {
        try out.appendSlice(a, try std.fmt.allocPrint(a, "Computed Power\n\nPower\n\n{s}\n", .{try render.probability(a, result.power)}));
    }
    try out.appendSlice(a, "\n");
    return out.items;
}

fn field(a: std.mem.Allocator, out: *std.ArrayList(u8), label: []const u8, value: f64) !void {
    try out.appendSlice(a, try std.fmt.allocPrint(a, "{s} {d}\n", .{ label, value }));
}

test "STAT-POWER-013 McNemar exact and approximate power against SAS 9.4 and hand values" {
    const t = std.testing;
    // SAS 9.4 (2026-11-29 batch, C01): p10 .15, p01 .45, N 80 -> 0.0366 / 0.936.
    const c01 = (Design{ .p10 = 0.15, .p01 = 0.45 }).exact(80);
    try t.expect(@abs(c01.actual - 0.0366) < 0.00005);
    try t.expect(@abs(c01.power - 0.936) < 0.0005);
    // Connor two-sided by hand (C12): (0.3 sqrt(40) - 1.959964 sqrt(.6)) /
    // sqrt(.6 - .09) = 0.53101 -> Phi 0.7024 (+ a lower tail ~ 1e-9).
    const connor: Design = .{ .normal = true, .method = .connor, .p10 = 0.15, .p01 = 0.45 };
    try t.expectApproxEqAbs(@as(f64, 0.70231), connor.approx(40), 2e-4);
    // Reversing the pair order mirrors the direction: upper on (a, b)
    // equals lower on (b, a), for the exact and the approximate methods.
    const up: Design = .{ .sides = .upper, .p10 = 0.1, .p01 = 0.3 };
    var down = up;
    down.sides = .lower;
    down.p10 = 0.3;
    down.p01 = 0.1;
    try t.expectApproxEqAbs(up.exact(30).power, down.exact(30).power, 1e-12);
    try t.expectApproxEqAbs(up.exact(30).actual, down.exact(30).actual, 1e-12);
    var mu = up;
    mu.normal = true;
    mu.method = .miettinen;
    var md = down;
    md.normal = true;
    md.method = .miettinen;
    try t.expectApproxEqAbs(mu.approx(50), md.approx(50), 1e-12);
    // Zero effect: the exact power equals the actual alpha.
    const flat = (Design{ .sides = .upper, .p10 = 0.2, .p01 = 0.2 }).exact(30);
    try t.expectApproxEqAbs(flat.actual, flat.power, 1e-12);
    // N = 1: one discordant pair can never reject at alpha .05 (exact test).
    try t.expectEqual(@as(f64, 0), (Design{ .p10 = 0.2, .p01 = 0.4 }).exact(1).power);
}
