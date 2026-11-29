//! PROC POWER PAIREDMEANS TEST=DIFF (normal, exact paired t), one scenario
//! per statement (S154 physical pp.7799-7808). The paired t test is the
//! one-sample t test on the differences: df N-1 and standard deviation
//! sigma_d = sqrt(s1^2 + s2^2 - 2 rho s1 s2) (S154 physical p.7899), so
//! the STAT-COMMON-018 one-sample kernel is reused with that sigma.
//! ponytail: scenario lists, TEST=RATIO/EQUIV_*, DIST=LOGNORMAL, CI=,
//! solving for effect/sd/corr, Invalid-input rows and the search-bound
//! solution are loud gaps (STAT-POWER-006 remainder, STAT-POWER-016).
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const lex = @import("../lexer.zig");
const means = @import("power_means.zig");
const lists = @import("power_lists.zig");
const render = @import("power_render.zig");
const eq = std.ascii.eqlIgnoreCase;

pub const Statement = struct {
    line: usize = 0,
    mean1: ?f64 = null,
    mean2: ?f64 = null,
    paired_means: bool = false,
    difference: ?f64 = null,
    effect_seen: bool = false,
    sigma: ?f64 = null,
    sigma1: ?f64 = null,
    sigma2: ?f64 = null,
    paired_sigmas: bool = false,
    sigma_seen: bool = false,
    corr: ?f64 = null,
    corr_seen: bool = false,
    npairs: ?f64 = null,
    n_seen: bool = false,
    power: ?f64 = null,
    power_seen: bool = false,
    alpha: f64 = 0.05,
    alpha_explicit: bool = false,
    sides: f64 = 2,
    sides_explicit: bool = false,
    null_difference: f64 = 0,
    null_explicit: bool = false,
    nfractional: bool = false,
};

fn at(t: []const lex.Token, i: usize, tag: lex.Tag) bool {
    return i < t.len and t[i].tag == tag;
}
fn invalid(cx: proc.ProcCtx, line: usize, comptime text: []const u8) diag.Error {
    return cx.diags.fail(error.ParseError, line, "PROC POWER: " ++ text, .{});
}
fn gap(cx: proc.ProcCtx, line: usize, comptime text: []const u8) diag.Error {
    return proc.failGap(cx.diags, line, "PROC POWER: PAIREDMEANS " ++ text ++ " is not implemented", .{});
}
fn listed(name: []const u8, names: []const []const u8) bool {
    for (names) |candidate| if (eq(name, candidate)) return true;
    return false;
}
fn scalar(cx: proc.ProcCtx, t: []const lex.Token, i: *usize, line: usize, seen: bool) diag.Error!?f64 {
    if (seen) return gap(cx, line, "scenario lists (a repeated option)");
    const values = try lists.numbers(cx, t, i);
    if (values.len != 1) return gap(cx, line, "scenario lists (several values for one option)");
    return values[0];
}
/// `(a b)` or the crossed form `a | b`, exactly one pair.
fn pair(cx: proc.ProcCtx, t: []const lex.Token, i: *usize, line: usize, seen: bool) diag.Error![2]f64 {
    if (seen) return gap(cx, line, "scenario lists (a repeated option)");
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
    if (values.items.len != 2) return invalid(cx, line, "a paired grouped-number-list must contain exactly 2 values");
    return .{ values.items[0], values.items[1] };
}

/// Parses PAIREDMEANS at `i.*` (the keyword) through its semicolon and
/// appends the listing of its single scenario.
pub fn statement(cx: proc.ProcCtx, out: *std.ArrayList(u8), t: []const lex.Token, i: *usize, plotonly: bool) diag.Error!void {
    var s: Statement = .{ .line = t[i.*].line };
    i.* += 1;
    while (i.* < t.len and !at(t, i.*, .semicolon) and !at(t, i.*, .eof)) {
        if (!at(t, i.*, .name)) {
            if (at(t, i.*, .comma)) return proc.failGap(cx.diags, t[i.*].line, "PROC POWER: comma-separated scenario lists are not implemented", .{});
            return invalid(cx, t[i.*].line, "unexpected analysis token");
        }
        const name = t[i.*].text;
        const line = t[i.*].line;
        i.* += 1;
        if (eq(name, "test") and !at(t, i.*, .eq)) continue;
        if (eq(name, "nfractional") or eq(name, "nfrac")) {
            if (at(t, i.*, .eq)) return invalid(cx, line, "NFRACTIONAL takes no value");
            s.nfractional = true;
            continue;
        }
        if (!at(t, i.*, .eq)) {
            if (listed(name, &.{ "ci", "lower", "upper", "halfwidth", "probwidth", "probtype", "outputorder" })) return proc.failGap(cx.diags, line, "PROC POWER: PAIREDMEANS option {s} is not implemented", .{name});
            return invalid(cx, line, "expected option=value");
        }
        i.* += 1;
        if (eq(name, "test") or eq(name, "dist")) {
            const choices = try lists.keywords(cx, t, &i.*);
            const implemented = if (eq(name, "test")) "diff" else "normal";
            for (choices) |choice| if (!eq(choice, implemented)) {
                if (listed(choice, if (eq(name, "test")) &.{ "diff_satt", "equiv_diff", "equiv_ratio", "ratio" } else &.{"lognormal"})) return gap(cx, line, "TEST=RATIO/EQUIV and DIST=LOGNORMAL");
                return invalid(cx, line, "unknown TEST or DIST value");
            };
            if (choices.len > 1) return gap(cx, line, "multiple TEST or DIST analyses");
            continue;
        }
        if (eq(name, "sides")) {
            if (s.sides_explicit) return gap(cx, line, "scenario lists (a repeated option)");
            const choices = try lists.keywords(cx, t, &i.*);
            if (choices.len != 1) return gap(cx, line, "SIDES lists");
            const choice = choices[0];
            if (!listed(choice, &.{ "1", "2", "u", "l" })) return invalid(cx, line, "invalid SIDES value");
            s.sides = if (eq(choice, "2")) 2 else if (eq(choice, "1")) 1 else if (eq(choice, "u")) 3 else 4;
            s.sides_explicit = true;
            continue;
        }
        if (eq(name, "pairedmeans") or eq(name, "pmeans")) {
            if (s.effect_seen) return invalid(cx, line, "The PAIREDMEANS and MEANDIFF options cannot be used simultaneously");
            const v = try pair(cx, t, &i.*, line, s.paired_means);
            s.mean1 = v[0];
            s.mean2 = v[1];
            s.paired_means = true;
            s.effect_seen = true;
            continue;
        }
        if (listed(name, &.{ "pairedstddevs", "pstddevs", "pairedstds", "pstds" })) {
            if (s.sigma_seen) return invalid(cx, line, "The PAIREDSTDDEVS and STDDEV options cannot be used simultaneously");
            const v = try pair(cx, t, &i.*, line, s.paired_sigmas);
            s.sigma1 = v[0];
            s.sigma2 = v[1];
            s.paired_sigmas = true;
            s.sigma_seen = true;
            continue;
        }
        if (eq(name, "meandiff")) {
            if (s.effect_seen) return invalid(cx, line, "The PAIREDMEANS and MEANDIFF options cannot be used simultaneously");
            s.difference = try scalar(cx, t, &i.*, line, false);
            s.effect_seen = true;
        } else if (eq(name, "stddev") or eq(name, "std")) {
            if (s.sigma_seen) return invalid(cx, line, "The PAIREDSTDDEVS and STDDEV options cannot be used simultaneously");
            s.sigma = try scalar(cx, t, &i.*, line, false);
            s.sigma_seen = true;
        } else if (eq(name, "corr")) {
            s.corr = try scalar(cx, t, &i.*, line, s.corr_seen);
            s.corr_seen = true;
        } else if (eq(name, "npairs")) {
            s.npairs = try scalar(cx, t, &i.*, line, s.n_seen);
            s.n_seen = true;
        } else if (eq(name, "power")) {
            s.power = try scalar(cx, t, &i.*, line, s.power_seen);
            s.power_seen = true;
        } else if (eq(name, "alpha")) {
            s.alpha = (try scalar(cx, t, &i.*, line, s.alpha_explicit)) orelse return gap(cx, line, "solving for ALPHA");
            s.alpha_explicit = true;
        } else if (eq(name, "nulldiff") or eq(name, "nulld")) {
            s.null_difference = (try scalar(cx, t, &i.*, line, s.null_explicit)) orelse return invalid(cx, line, "null difference must be nonmissing");
            s.null_explicit = true;
        } else if (listed(name, &.{ "cv", "pairedcvs", "pcvs", "meanratio", "nullratio", "nullr", "lower", "upper", "halfwidth", "probwidth", "ci", "outputorder" })) {
            return proc.failGap(cx.diags, line, "PROC POWER: PAIREDMEANS option {s} is not implemented", .{name});
        } else return invalid(cx, line, "unknown PAIREDMEANS option");
    }
    if (!at(t, i.*, .semicolon)) return invalid(cx, s.line, "missing statement semicolon");
    i.* += 1;
    const text = try evaluate(cx, s);
    if (!plotonly) try out.appendSlice(cx.arena, text);
}

pub const Result = struct { n: f64, power: f64, fractional: ?f64 = null, nominal: ?f64 = null };

fn sigmaD(s: Statement) f64 {
    const s1 = if (s.paired_sigmas) s.sigma1.? else s.sigma.?;
    const s2 = if (s.paired_sigmas) s.sigma2.? else s.sigma.?;
    return @sqrt(s1 * s1 + s2 * s2 - 2 * s.corr.? * s1 * s2);
}
fn effectOf(s: Statement) f64 {
    return (if (s.paired_means) s.mean2.? - s.mean1.? else s.difference.?) - s.null_difference;
}

pub fn compute(cx: proc.ProcCtx, s: Statement) diag.Error!Result {
    // SAS 9.4 (2026-11-29 run): "The CORR option is required for TEST=DIFF."
    if (!s.corr_seen) return invalid(cx, s.line, "The CORR option is required for TEST=DIFF.");
    if (!s.effect_seen or !s.sigma_seen or !s.power_seen or !s.n_seen) return invalid(cx, s.line, "PAIREDMEANS needs MEANDIFF or PAIREDMEANS, STDDEV or PAIREDSTDDEVS, CORR, NPAIRS and POWER");
    const effect_missing = !s.paired_means and s.difference == null;
    const sigma_missing = !s.paired_sigmas and s.sigma == null;
    if (effect_missing or sigma_missing or s.corr == null) {
        if ((s.power == null) or (s.npairs == null)) return invalid(cx, s.line, "exactly one option must be designated as the result");
        return gap(cx, s.line, "solving for the effect, standard deviation or correlation");
    }
    if (s.power == null and s.npairs == null) return invalid(cx, s.line, "exactly one option must be designated as the result");
    if (s.power != null and s.npairs != null) return invalid(cx, s.line, "No option designated as the result");
    const rho = s.corr.?;
    if (!(rho > -1 and rho < 1)) return proc.failGap(cx.diags, s.line, "PROC POWER: PAIREDMEANS correlation at or outside (-1, 1) (SAS prints a degenerate or invalid row) is not implemented", .{});
    const s1 = if (s.paired_sigmas) s.sigma1.? else s.sigma.?;
    const s2 = if (s.paired_sigmas) s.sigma2.? else s.sigma.?;
    if (s1 < 0 or s2 < 0) return invalid(cx, s.line, "standard deviations must be positive");
    if (s1 == 0 or s2 == 0) return proc.failGap(cx.diags, s.line, "PROC POWER: a zero standard deviation scenario (SAS prints a degenerate row with a WARNING) is not implemented", .{});
    if (!(s.alpha > 0 and s.alpha < 1)) return invalid(cx, s.line, "ALPHA must lie strictly between zero and one");
    const d: means.Design = .{ .kind = .one_sample, .difference = effectOf(s), .sigma = sigmaD(s), .alpha = s.alpha, .sides = s.sides };
    if (!d.valid()) return invalid(cx, s.line, "invalid PAIREDMEANS scenario");
    const opposite = (s.sides == 3 and d.difference < 0) or (s.sides == 4 and d.difference > 0);
    if (s.npairs) |given| {
        const n = if (s.nfractional) given else @floor(given);
        if (!(n > 1)) return invalidRow(cx, s.line);
        if (opposite) try cx.diags.warnStatus(s.line, "The effect is in the opposite direction from the alternative hypothesis in one of the scenarios in the output table.", .{});
        if (n != given) try cx.diags.note(s.line, "The input sample size is adjusted in one scenario in the output table.", .{});
        const p = d.power(n);
        if (!std.math.isFinite(p)) return proc.failGap(cx.diags, s.line, "PROC POWER: exact power is outside the implemented numerical domain", .{});
        return .{ .n = n, .power = p, .nominal = if (n != given) given else null };
    }
    const target = s.power.?;
    if (target < 0 or target > 1) return invalid(cx, s.line, "POWER must lie between zero and one");
    if (target == 0 or target == 1 or d.difference == 0 or opposite) return invalidRow(cx, s.line);
    const result = d.sampleSize(target);
    if (result.status == .target_below_range) return gap(cx, s.line, "sample size at the search bound");
    if (result.status != .converged) return proc.failGap(cx.diags, s.line, "PROC POWER: sample-size inversion did not converge ({s})", .{@tagName(result.status)});
    const n = @ceil(result.x);
    return .{ .n = n, .power = d.power(n), .fractional = if (s.nfractional) result.x else null };
}
fn invalidRow(cx: proc.ProcCtx, line: usize) diag.Error {
    return proc.failGap(cx.diags, line, "PROC POWER: an invalid-input scenario (SAS prints the row with Error = Invalid input and a WARNING) is not implemented", .{});
}

/// Fixed elements: supplied options first in SAS internal order (sides,
/// null difference, alpha, means, standard deviations, correlation, pairs,
/// power), then the defaults (SAS 9.4 runs of 2026-11-29).
pub fn evaluate(cx: proc.ProcCtx, s: Statement) diag.Error![]const u8 {
    const r = try compute(cx, s);
    const a = cx.arena;
    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(a, "The POWER Procedure\nPaired t Test for Mean Difference\n\nFixed Scenario Elements\n\nDistribution Normal\nMethod Exact\n");
    const sides_text: []const u8 = if (s.sides == 1) "1" else if (s.sides == 3) "U" else if (s.sides == 4) "L" else "2";
    for ([_]bool{ true, false }) |pass| {
        if (s.sides_explicit == pass) try field(a, &out, "Number of Sides", sides_text);
        if (s.null_explicit == pass) try number(a, &out, "Null Difference", s.null_difference);
        if (s.alpha_explicit == pass) try number(a, &out, "Alpha", s.alpha);
        if (!pass) continue;
        if (s.paired_means) {
            try number(a, &out, "Mean 1", s.mean1.?);
            try number(a, &out, "Mean 2", s.mean2.?);
        } else try number(a, &out, "Mean Difference", s.difference.?);
        if (s.paired_sigmas) {
            try number(a, &out, "Standard Deviation 1", s.sigma1.?);
            try number(a, &out, "Standard Deviation 2", s.sigma2.?);
        } else try number(a, &out, "Standard Deviation", s.sigma.?);
        try number(a, &out, "Correlation", s.corr.?);
        if (r.nominal) |nominal| {
            try number(a, &out, "Nominal Number of Pairs", nominal);
            try number(a, &out, "Actual Number of Pairs", r.n);
        } else if (s.npairs) |n| try number(a, &out, "Number of Pairs", n);
        if (s.power) |p| try number(a, &out, "Nominal Power", p);
    }
    try out.appendSlice(a, "\n");
    const p = try render.probability(a, r.power);
    if (s.npairs != null) {
        try out.appendSlice(a, try std.fmt.allocPrint(a, "Computed Power\n\nPower\n\n{s}\n\n", .{p}));
    } else if (r.fractional) |x| {
        try out.appendSlice(a, try std.fmt.allocPrint(a, "Computed Ceiling N Pairs\n\nFractional Actual Ceiling\nN Pairs Power N Pairs\n\n{d:.6} {s} {d:.0}\n\n", .{ x, p, r.n }));
    } else {
        try out.appendSlice(a, try std.fmt.allocPrint(a, "Computed N Pairs\n\nActual N\nPower Pairs\n\n{s} {d:.0}\n\n", .{ p, r.n }));
    }
    return out.toOwnedSlice(a);
}
fn field(a: std.mem.Allocator, out: *std.ArrayList(u8), label: []const u8, value: []const u8) !void {
    try out.appendSlice(a, try std.fmt.allocPrint(a, "{s} {s}\n", .{ label, value }));
}
fn number(a: std.mem.Allocator, out: *std.ArrayList(u8), label: []const u8, value: f64) !void {
    try out.appendSlice(a, try std.fmt.allocPrint(a, "{s} {d}\n", .{ label, value }));
}

/// Independent check: the paired t power equals a direct numerical
/// integral of P(T' > t_crit) with T' = (Z + delta) / sqrt(V/df), Z normal,
/// V chi-square(df), sharing no code with the noncentral F series.
fn quadraturePower(n: f64, effect: f64, sigma_d: f64, alpha: f64) f64 {
    const f = @import("../functions.zig");
    const df = n - 1;
    const delta = @sqrt(n) * effect / sigma_d;
    const crit = f.bisectCdf(.t, 1 - alpha / 2, df, 0, -1e4, 1e4);
    // Integrate over v ~ chi2(df) with the chi-square density.
    const steps: usize = 20000;
    const upper = df + 40 * @sqrt(2 * df);
    const h = upper / @as(f64, @floatFromInt(steps));
    var total: f64 = 0;
    for (0..steps) |k| {
        const v = (@as(f64, @floatFromInt(k)) + 0.5) * h;
        const log_density = (df / 2 - 1) * @log(v) - v / 2 - (df / 2) * @log(2.0) - f.lgammaOf(df / 2);
        const c = crit * @sqrt(v / df);
        const reject = normalUpper(c - delta) + normalUpper(c + delta);
        total += @exp(log_density) * reject * h;
    }
    return total;
}
fn normalUpper(x: f64) f64 {
    // erfc(z) = 1 - P(1/2, z^2): the regularized incomplete gamma.
    const p = @import("../functions.zig").gammaP(0.5, x * x / 2);
    return if (x >= 0) 0.5 * (1 - p) else 0.5 * (1 + p);
}

fn runText(a: std.mem.Allocator, source: []const u8, out: *std.ArrayList(u8), diagnostics: *diag.Diagnostics) !u8 {
    diag.resetGap();
    var lib = @import("../exec.zig").Library.init(a);
    const tokens = try lex.tokenize(a, source, diagnostics);
    @import("power.zig").run(.{ .arena = a, .lib = &lib, .diags = diagnostics }, out, tokens) catch {};
    const code = diag.exitCode(diag.gapHit(), diagnostics.hasErrors() or diagnostics.warning_status);
    diag.resetGap();
    return code;
}

test "STAT-POWER-006 paired t power matches SAS 9.4 and an independent quadrature" {
    const t = std.testing;
    // sigma_d = sqrt(2*25*(1-0.4)) = sqrt(30); SAS 9.4: 0.826 at 30 pairs.
    const d: means.Design = .{ .kind = .one_sample, .difference = 3, .sigma = @sqrt(30.0) };
    try t.expect(@abs(d.power(30) - 0.826) < 0.0005);
    try t.expect(@abs(d.power(30) - quadraturePower(30, 3, @sqrt(30.0), 0.05)) < 1e-6);
    // PAIREDSTDDEVS=(4 6) CORR=0.5: sigma_d^2 = 16+36-24 = 28; SAS 0.776.
    const e: means.Design = .{ .kind = .one_sample, .difference = 3, .sigma = @sqrt(28.0) };
    try t.expect(@abs(e.power(25) - 0.776) < 0.0005);
    try t.expect(@abs(e.power(25) - quadraturePower(25, 3, @sqrt(28.0), 0.05)) < 1e-6);
}

test "STAT-POWER-006 reversing pair order reverses one-sided direction" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var diagnostics = diag.Diagnostics.init(a);
    var forward: std.ArrayList(u8) = .empty;
    // (10 13) SIDES=U and (13 10) SIDES=L test the same direction: equal power.
    try std.testing.expectEqual(@as(u8, 0), try runText(a, "proc power; pairedmeans pairedmeans=(10 13) pairedstddevs=(4 6) corr=0.5 npairs=25 power=. sides=u; run;", &forward, &diagnostics));
    var mirrored: std.ArrayList(u8) = .empty;
    var d3 = diag.Diagnostics.init(a);
    try std.testing.expectEqual(@as(u8, 0), try runText(a, "proc power; pairedmeans pairedmeans=(13 10) pairedstddevs=(6 4) corr=0.5 npairs=25 power=. sides=l; run;", &mirrored, &d3));
    const tail = forward.items[std.mem.lastIndexOf(u8, forward.items, "Power\n\n").?..];
    try std.testing.expect(std.mem.endsWith(u8, mirrored.items, tail));
    var reversed: std.ArrayList(u8) = .empty;
    var d2 = diag.Diagnostics.init(a);
    // SAS 9.4: (13 10) (6 4) SIDES=U prints <.001 with the opposite-direction WARNING (rc 1).
    try std.testing.expectEqual(@as(u8, 1), try runText(a, "proc power; pairedmeans pairedmeans=(13 10) pairedstddevs=(6 4) corr=0.5 npairs=25 power=. sides=u; run;", &reversed, &d2));
    try std.testing.expect(std.mem.endsWith(u8, reversed.items, "Power\n\n<.001\n\n"));
}

test "STAT-POWER-006 PAIREDMEANS user errors and loud gaps via captured diagnostics" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const Case = struct { source: []const u8, code: u8 };
    for ([_]Case{
        .{ .source = "pairedmeans meandiff=3 stddev=5 npairs=30 power=.", .code = 1 },
        .{ .source = "pairedmeans meandiff=3 stddev=5 corr=0.4 npairs=30 power=.9", .code = 1 },
        .{ .source = "pairedmeans meandiff=3 stddev=5 corr=0.4 npairs=. power=.", .code = 1 },
        .{ .source = "pairedmeans meandif=3 stddev=5 corr=0.4 npairs=30 power=.", .code = 1 },
        .{ .source = "pairedmeans meandiff=3 4 stddev=5 corr=0.4 npairs=30 power=.", .code = 2 },
        .{ .source = "pairedmeans test=ratio meanratio=1.2 cv=0.3 corr=0.4 npairs=30 power=.", .code = 2 },
        .{ .source = "pairedmeans meandiff=. stddev=5 corr=0.4 npairs=30 power=.9", .code = 2 },
        .{ .source = "pairedmeans meandiff=3 stddev=5 corr=1 npairs=30 power=.", .code = 2 },
        .{ .source = "pairedmeans meandiff=3 stddev=5 corr=0.4 npairs=1 power=.", .code = 2 },
        .{ .source = "pairedmeans meandiff=0 stddev=5 corr=0.4 npairs=. power=.9", .code = 2 },
        .{ .source = "pairedmeans meandiff=3 stddev=5 corr=0.4 npairs=. power=.9 sides=l", .code = 2 },
    }) |c| {
        var diagnostics = diag.Diagnostics.init(a);
        var out: std.ArrayList(u8) = .empty;
        const source = try std.fmt.allocPrint(a, "proc power; {s}; run;", .{c.source});
        try std.testing.expectEqual(c.code, try runText(a, source, &out, &diagnostics));
        try std.testing.expectEqual(@as(usize, 0), out.items.len);
    }
}
