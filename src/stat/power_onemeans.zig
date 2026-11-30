//! PROC POWER ONESAMPLEMEANS TEST=T DIST=LOGNORMAL (S154 physical
//! pp.7887-7888): the t test on log-transformed data, delta =
//! sqrt(N) (log(mean) - log(nullmean)) / sigma*, sigma* = sqrt(log(CV^2+1)),
//! reusing the exact one-sample t power of `power_means.zig`. Forward power
//! and inverse NTOTAL (smallest whole N). Listing layout and fixed-element
//! order (supplied options first in the internal order SIDES, NULLMEAN,
//! ALPHA, MEAN, CV, NTOTAL, POWER, then defaults) follow a batched SAS 9.4
//! run (2026-11-29).
//! ponytail: TEST=EQUIV (Owen's Q), CI=T, lists, NFRACTIONAL, OUTPUTORDER=
//! and the default NULLMEAN= stay loud gaps.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const lex = @import("../lexer.zig");
const means = @import("power_means.zig");
const lists = @import("power_lists.zig");
const render = @import("power_render.zig");
const eq = std.ascii.eqlIgnoreCase;

fn at(t: []const lex.Token, i: usize, tag: lex.Tag) bool {
    return i < t.len and t[i].tag == tag;
}
fn invalid(cx: proc.ProcCtx, line: usize, comptime text: []const u8) diag.Error {
    return cx.diags.fail(error.ParseError, line, "PROC POWER: " ++ text, .{});
}
fn gap(cx: proc.ProcCtx, line: usize, comptime text: []const u8) diag.Error {
    return proc.failGap(cx.diags, line, "PROC POWER: ONESAMPLEMEANS " ++ text ++ " is not implemented", .{});
}

/// True when the ONESAMPLEMEANS statement at `i` names DIST=LOGNORMAL.
pub fn claims(t: []const lex.Token, i: usize) bool {
    var j = i + 1;
    while (j + 2 < t.len and !at(t, j, .semicolon) and !at(t, j, .eof)) : (j += 1) {
        if (at(t, j, .name) and eq(t[j].text, "dist") and at(t, j + 1, .eq) and at(t, j + 2, .name) and eq(t[j + 2].text, "lognormal")) return true;
    }
    return false;
}

const Opt = enum { sides, null_mean, alpha, mean, cv, ntotal, power };
const count = @typeInfo(Opt).@"enum".fields.len;

pub fn statement(cx: proc.ProcCtx, out: *std.ArrayList(u8), t: []const lex.Token, i: *usize, plotonly: bool) diag.Error!void {
    const stmt_line = t[i.*].line;
    var values: [count]?f64 = .{null} ** count;
    var seen: [count]bool = .{false} ** count;
    var sides_text: []const u8 = "2";
    i.* += 1;
    while (i.* < t.len and !at(t, i.*, .semicolon) and !at(t, i.*, .eof)) {
        if (!at(t, i.*, .name)) {
            if (at(t, i.*, .comma)) return gap(cx, t[i.*].line, "comma-separated scenario lists");
            return invalid(cx, t[i.*].line, "unexpected token in the analysis statement");
        }
        const name = t[i.*].text;
        const line = t[i.*].line;
        i.* += 1;
        if (eq(name, "nfractional") or eq(name, "nfrac")) return gap(cx, line, "DIST=LOGNORMAL NFRACTIONAL");
        if (eq(name, "test") and !at(t, i.*, .eq)) continue;
        if (!at(t, i.*, .eq)) return invalid(cx, line, "expected option=value");
        i.* += 1;
        if (eq(name, "test") or eq(name, "dist") or eq(name, "sides")) {
            const words = try lists.keywords(cx, t, i);
            if (words.len != 1) return gap(cx, line, "keyword lists");
            const c = words[0];
            if (eq(name, "test")) {
                if (eq(c, "equiv")) return gap(cx, line, "TEST=EQUIV with DIST=LOGNORMAL");
                if (!eq(c, "t")) return invalid(cx, line, "unknown TEST value");
            } else if (eq(name, "dist")) {
                if (!eq(c, "lognormal")) return invalid(cx, line, "DIST= is given twice");
            } else {
                if (!(eq(c, "1") or eq(c, "2") or eq(c, "u") or eq(c, "l"))) return invalid(cx, line, "invalid SIDES value");
                sides_text = c;
                seen[@intFromEnum(Opt.sides)] = true;
            }
            continue;
        }
        const opt: Opt = if (eq(name, "alpha")) .alpha else if (eq(name, "nullmean") or eq(name, "nullm")) .null_mean else if (eq(name, "mean")) .mean else if (eq(name, "cv")) .cv else if (eq(name, "ntotal")) .ntotal else if (eq(name, "power")) .power else {
            if (eq(name, "stddev") or eq(name, "std")) return invalid(cx, line, "STDDEV= is not valid with DIST=LOGNORMAL (use CV=)");
            return gap(cx, line, "DIST=LOGNORMAL option outside SIDES/NULLMEAN/ALPHA/MEAN/CV/NTOTAL/POWER");
        };
        const v = try lists.numbers(cx, t, i);
        if (v.len != 1) return gap(cx, line, "DIST=LOGNORMAL scenario lists");
        if (v[0] == null and opt != .ntotal and opt != .power) return invalid(cx, line, "ONESAMPLEMEANS DIST=LOGNORMAL solves only for POWER or NTOTAL (this option must be nonmissing)");
        values[@intFromEnum(opt)] = v[0];
        seen[@intFromEnum(opt)] = true;
    }
    if (!at(t, i.*, .semicolon)) return invalid(cx, stmt_line, "missing statement semicolon");
    i.* += 1;
    const text = try evaluate(cx, stmt_line, values, seen, sides_text);
    if (!plotonly) try out.appendSlice(cx.arena, text);
}

fn evaluate(cx: proc.ProcCtx, line: usize, values: [count]?f64, seen: [count]bool, sides_text: []const u8) diag.Error![]const u8 {
    const a = cx.arena;
    if (!seen[@intFromEnum(Opt.null_mean)]) return gap(cx, line, "DIST=LOGNORMAL with the default NULLMEAN=");
    if (!seen[@intFromEnum(Opt.mean)]) return invalid(cx, line, "MEAN= is required");
    if (!seen[@intFromEnum(Opt.cv)]) return invalid(cx, line, "CV= is required with DIST=LOGNORMAL");
    if (!seen[@intFromEnum(Opt.power)]) return invalid(cx, line, "The POWER option is required");
    if (!seen[@intFromEnum(Opt.ntotal)]) return invalid(cx, line, "NTOTAL= is required");
    const solving = values[@intFromEnum(Opt.ntotal)] == null;
    if (solving == (values[@intFromEnum(Opt.power)] == null)) return invalid(cx, line, "exactly one of POWER= and NTOTAL= must be missing");
    const null_mean = values[@intFromEnum(Opt.null_mean)].?;
    const mean = values[@intFromEnum(Opt.mean)].?;
    const cv = values[@intFromEnum(Opt.cv)].?;
    const alpha = values[@intFromEnum(Opt.alpha)] orelse 0.05;
    if (!(null_mean > 0 and mean > 0)) return invalid(cx, line, "geometric means must be positive with DIST=LOGNORMAL");
    if (!(cv > 0)) return invalid(cx, line, "CV must be positive");
    if (!(alpha > 0 and alpha < 1)) return invalid(cx, line, "ALPHA must lie strictly between zero and one");
    const diff = @log(mean) - @log(null_mean);
    const code: f64 = if (eq(sides_text, "u")) 3 else if (eq(sides_text, "l")) 4 else if (eq(sides_text, "1")) 1 else 2;
    if (diff == 0 and code != 2) return gap(cx, line, "DIST=LOGNORMAL one-sided test with a zero effect");
    if ((code == 3 and diff < 0) or (code == 4 and diff > 0)) return gap(cx, line, "DIST=LOGNORMAL one-sided test against the direction of the effect");
    const d: means.Design = .{ .kind = .one_sample, .difference = diff, .sigma = @sqrt(@log(cv * cv + 1)), .alpha = alpha, .sides = code };
    var n: f64 = undefined;
    var power: f64 = undefined;
    if (!solving) {
        n = values[@intFromEnum(Opt.ntotal)].?;
        if (@floor(n) != n) return gap(cx, line, "a fractional NTOTAL (sample-size adjustment, STAT-POWER-010)");
        if (n < 2) return gap(cx, line, "a total below two (SAS prints Error = Invalid input)");
        power = d.power(n);
    } else {
        const target = values[@intFromEnum(Opt.power)].?;
        if (!(target > 0 and target < 1)) return gap(cx, line, "a target power of 0 or 1 (SAS prints Error = Invalid input)");
        if (diff == 0) return gap(cx, line, "an unsolvable sample-size scenario (SAS prints Error = Invalid input)");
        if (d.power(2) >= target) return gap(cx, line, "a sample-size solution at N = 2 (search bound)");
        var lo: f64 = 2;
        var hi: f64 = 4;
        while (d.power(hi) < target) {
            lo = hi;
            hi *= 2;
            if (hi > 1e7) return gap(cx, line, "a sample-size solution beyond the search bound");
        }
        while (hi - lo > 1) {
            const mid = @floor((lo + hi) / 2);
            if (d.power(mid) >= target) hi = mid else lo = mid;
        }
        n = hi;
        power = d.power(hi);
    }
    if (!std.math.isFinite(power)) return gap(cx, line, "a power outside the implemented numerical domain");

    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(a, "The POWER Procedure\nOne-Sample t Test for Mean\n\nFixed Scenario Elements\n\nDistribution Lognormal\nMethod Exact\n");
    for ([_]bool{ true, false }) |pass| {
        for (std.enums.values(Opt)) |o| {
            if (seen[@intFromEnum(o)] != pass) continue;
            if (!pass and o != .sides and o != .alpha) continue;
            const v = values[@intFromEnum(o)];
            switch (o) {
                .sides => try out.appendSlice(a, try std.fmt.allocPrint(a, "Number of Sides {s}\n", .{if (eq(sides_text, "u")) "U" else if (eq(sides_text, "l")) "L" else sides_text})),
                .alpha => try field(a, &out, "Alpha", alpha),
                .null_mean => try field(a, &out, "Null Geometric Mean", v.?),
                .mean => try field(a, &out, "Geometric Mean", v.?),
                .cv => try field(a, &out, "Coefficient of Variation", v.?),
                .ntotal => if (v) |x| try field(a, &out, "Total Sample Size", x),
                .power => if (v) |x| try field(a, &out, "Nominal Power", x),
            }
        }
    }
    if (solving) {
        try out.appendSlice(a, try std.fmt.allocPrint(a, "\nComputed N Total\n\nActual N\nPower Total\n\n{s} {d}\n\n", .{ try render.probability(a, power), n }));
    } else {
        try out.appendSlice(a, try std.fmt.allocPrint(a, "\nComputed Power\n\nPower\n\n{s}\n\n", .{try render.probability(a, power)}));
    }
    return out.items;
}

fn field(a: std.mem.Allocator, out: *std.ArrayList(u8), label: []const u8, value: f64) !void {
    try out.appendSlice(a, try std.fmt.allocPrint(a, "{s} {d}\n", .{ label, value }));
}

test "STAT-POWER-013 lognormal one-sample t equals the normal t on the log scale" {
    const t = std.testing;
    // SAS 9.4 (2026-11-29, M01): GM 12 vs 10, CV 0.5, N 30 -> 0.533.
    const d: means.Design = .{ .kind = .one_sample, .difference = @log(12.0) - @log(10.0), .sigma = @sqrt(@log(1.25)) };
    try t.expect(@abs(d.power(30) - 0.533) < 0.0005);
    // Reversing the geometric means mirrors the effect: the same two-sided power.
    var r = d;
    r.difference = -d.difference;
    try t.expectApproxEqAbs(d.power(30), r.power(30), 1e-12);
}
