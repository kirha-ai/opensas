//! PROC POWER TWOSAMPLESURVIVAL TEST=LOGRANK, Lakatos (1988) normal
//! approximation (S154 physical pp.7830-7842 statement, pp.7912-7915
//! formulas). With b sub-intervals per unit time, M = floor((T+tau) b) grid
//! points t_i = i/b carry expected numbers at risk per unit total N,
//!   N*_j(0) = w_j,  N*_j(i+1) = N*_j(i) (1 - h_j/b - Psi_j/b - 1{t_i>tau}/(b(T+tau-t_i))),
//! deaths D*_i = (h1 N*_1 + h2 N*_2)/b, phi_i = h2/h1, theta_i = N*_2/N*_1 and
//!   E* = sum D* [phi theta/(1+phi theta) - theta/(1+theta)] / sqrt(sum D* theta/(1+theta)^2);
//! two-sided power = Phi(sqrt(N) E* - z) + Phi(-sqrt(N) E* - z). A
//! single-point curve is exponential (h = -log S/X); a multipoint curve is
//! piecewise linear through (0,1) and the input points, its hazard taken at
//! t_i by linear interpolation. Loss curves are exponential from
//! GROUPMEDLOSSTIMES= (Psi = log 2 / m).
//! TEST=GEHAN/TARONEWARE use ranks N1+N2 / sqrt(N1+N2); GROUPMEDSURVTIMES=
//! gives exponential curves, REFSURVIVAL= with HAZARDRATIO= proportional hazards.
//! ponytail: GROUPNS=/GROUPWEIGHTS=/odd NTOTAL=, accrual
//! rates, event counts, GROUPSURVEXPHAZARDS=/REFSURVEXPHAZARD=, lists of
//! medians/ratios, TOTALTIME=, MAX keywords, loss curves other than
//! GROUPMEDLOSSTIMES=, several survival-curve pairs, loss times varying in
//! both groups and the TWOSAMPLEWILCOXON statement stay loud gaps.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const lex = @import("../lexer.zig");
const lists = @import("power_lists.zig");
const render = @import("power_render.zig");
const fns = @import("../functions.zig");
const eq = std.ascii.eqlIgnoreCase;

pub const Curve = struct {
    label: []const u8,
    times: []const f64 = &.{},
    surv: []const f64 = &.{},
    rate: ?f64 = null, // exponential hazard given directly (median form)
    ratio: f64 = 1, // proportional-hazards multiplier (HAZARDRATIO=)

    fn exponential(c: Curve) bool {
        return c.rate != null or c.times.len == 1;
    }
    /// Hazard at t (S154 p.7913); piecewise curves start at (0,1).
    pub fn hazard(c: Curve, t: f64) f64 {
        return c.ratio * c.base(t);
    }
    fn base(c: Curve, t: f64) f64 {
        if (c.rate) |r| return r;
        if (c.times.len == 1) return -@log(c.surv[0]) / c.times[0];
        var lo_t: f64 = 0;
        var lo_s: f64 = 1;
        for (c.times, c.surv) |x, s| {
            if (x <= t) {
                lo_t = x;
                lo_s = s;
                continue;
            }
            return (lo_s - s) / ((s - lo_s) * t + lo_s * x - s * lo_t);
        }
        unreachable; // checked: T + tau <= largest input time
    }
};

pub const Rank = enum { logrank, gehan, taroneware };
pub const Design = struct {
    curve1: Curve,
    curve2: Curve,
    accrual: f64,
    followup: f64,
    loss1: f64 = 0, // loss hazards
    loss2: f64 = 0,
    sub: f64 = 12,
    sides: f64 = 2,
    alpha: f64 = 0.05,
    rank: Rank = .logrank,

    /// E* per unit total sample size, balanced allocation.
    pub fn effect(d: Design) f64 {
        const total = d.accrual + d.followup;
        const m: usize = @intFromFloat(@floor(total * d.sub + 1e-9));
        var n1: f64 = 0.5;
        var n2: f64 = 0.5;
        var num: f64 = 0;
        var den: f64 = 0;
        for (0..m) |k| {
            const t = @as(f64, @floatFromInt(k)) / d.sub;
            const h1 = d.curve1.hazard(t);
            const h2 = d.curve2.hazard(t);
            const deaths = (h1 * n1 + h2 * n2) / d.sub;
            const ph = h2 / h1;
            const th = n2 / n1;
            // S154 p.7914 ranks; the N scale cancels between num and den.
            const r: f64 = switch (d.rank) {
                .logrank => 1,
                .gehan => n1 + n2,
                .taroneware => @sqrt(n1 + n2),
            };
            num += deaths * r * (ph * th / (1 + ph * th) - th / (1 + th));
            den += deaths * r * r * th / ((1 + th) * (1 + th));
            const censor: f64 = if (t > d.followup) 1 / (d.sub * (total - t)) else 0;
            n1 *= 1 - h1 / d.sub - d.loss1 / d.sub - censor;
            n2 *= 1 - h2 / d.sub - d.loss2 / d.sub - censor;
        }
        return num / @sqrt(den);
    }
    pub fn power(d: Design, e: f64, per_group: f64) f64 {
        const s = @sqrt(2 * per_group) * e;
        if (d.sides == 1) return phi(@abs(s) - quantile(1 - d.alpha));
        const z = quantile(1 - d.alpha / 2);
        return phi(s - z) + phi(-s - z);
    }
    /// Smallest integer n per group reaching the target power.
    pub fn solve(d: Design, e: f64, target: f64) ?f64 {
        if (e == 0 or !std.math.isFinite(e)) return null;
        var hi: f64 = 2;
        while (d.power(e, hi) < target) : (hi *= 2) if (hi > 1e12) return null;
        var lo: f64 = 0;
        for (0..200) |_| {
            const mid = lo / 2 + hi / 2;
            if (d.power(e, mid) < target) lo = mid else hi = mid;
        }
        var n = @max(1, @ceil(hi - 1e-9));
        while (d.power(e, n) < target) n += 1;
        return n;
    }
};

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

fn at(t: []const lex.Token, i: usize, tag: lex.Tag) bool {
    return i < t.len and t[i].tag == tag;
}
fn numeric(t: []const lex.Token, i: usize) bool {
    return at(t, i, .number) or at(t, i, .minus) or at(t, i, .plus);
}
fn invalid(cx: proc.ProcCtx, line: usize, comptime text: []const u8) diag.Error {
    return cx.diags.fail(error.ParseError, line, "PROC POWER: TWOSAMPLESURVIVAL " ++ text, .{});
}
fn gap(cx: proc.ProcCtx, line: usize, comptime text: []const u8) diag.Error {
    return proc.failGap(cx.diags, line, "PROC POWER: TWOSAMPLESURVIVAL " ++ text ++ " is not implemented", .{});
}
fn listed(name: []const u8, names: []const []const u8) bool {
    for (names) |candidate| if (eq(name, candidate)) return true;
    return false;
}
fn scalar(cx: proc.ProcCtx, t: []const lex.Token, i: *usize, line: usize) diag.Error!?f64 {
    if (at(t, i.*, .name) and eq(t[i.*].text, "max")) return gap(cx, line, "the MAX keyword");
    const values = try lists.numbers(cx, t, i);
    if (values.len != 1) return gap(cx, line, "scenario lists for this option");
    return values[0];
}
fn one(cx: proc.ProcCtx, t: []const lex.Token, i: *usize, line: usize) diag.Error!f64 {
    var sign: f64 = 1;
    if (at(t, i.*, .minus) or at(t, i.*, .plus)) {
        if (at(t, i.*, .minus)) sign = -1;
        i.* += 1;
    }
    if (!at(t, i.*, .number)) return invalid(cx, line, "expected a number in a curve point");
    const x = std.fmt.parseFloat(f64, t[i.*].text) catch return invalid(cx, line, "invalid number in a curve point");
    i.* += 1;
    return sign * x;
}
fn parenList(cx: proc.ProcCtx, t: []const lex.Token, i: *usize, line: usize) diag.Error![]const ?f64 {
    if (!at(t, i.*, .lparen)) return invalid(cx, line, "expected a parenthesized DOLIST in CURVE=");
    i.* += 1;
    const v = try lists.numbers(cx, t, i);
    if (!at(t, i.*, .rparen)) return invalid(cx, line, "expected ) in CURVE=");
    i.* += 1;
    return v;
}

/// CURVE("label")=points: `x:s` pairs and/or `(dolist):(dolist)` groups.
fn curve(cx: proc.ProcCtx, t: []const lex.Token, i: *usize, line: usize) diag.Error!Curve {
    if (!at(t, i.*, .lparen) or !at(t, i.* + 1, .string) or !at(t, i.* + 2, .rparen) or !at(t, i.* + 3, .eq)) return invalid(cx, line, "CURVE requires (\"label\")=points");
    const label = t[i.* + 1].text;
    i.* += 4;
    var times: std.ArrayList(f64) = .empty;
    var surv: std.ArrayList(f64) = .empty;
    while (numeric(t, i.*) or at(t, i.*, .lparen)) {
        if (at(t, i.*, .lparen)) {
            const xs = try parenList(cx, t, i, line);
            if (!at(t, i.*, .colon)) return invalid(cx, line, "expected : between time and survival lists");
            i.* += 1;
            const ss = try parenList(cx, t, i, line);
            if (xs.len != ss.len) return invalid(cx, line, "CURVE time and survival lists differ in length");
            for (xs, ss) |x, s| {
                try times.append(cx.arena, x orelse return invalid(cx, line, "curve points must be nonmissing"));
                try surv.append(cx.arena, s orelse return invalid(cx, line, "curve points must be nonmissing"));
            }
        } else {
            try times.append(cx.arena, try one(cx, t, i, line));
            if (!at(t, i.*, .colon)) return invalid(cx, line, "expected time:survival in CURVE=");
            i.* += 1;
            try surv.append(cx.arena, try one(cx, t, i, line));
        }
    }
    if (times.items.len == 0) return invalid(cx, line, "CURVE has no points");
    var last_t: f64 = 0;
    var last_s: f64 = 1;
    for (times.items, surv.items, 0..) |x, s, k| {
        if (!(x > 0) or !(s > 0) or s > 1) return invalid(cx, line, "curve points need time > 0 and 0 < survival <= 1");
        if (k > 0 and !(x > last_t)) return invalid(cx, line, "curve times must increase");
        if (s > last_s) return invalid(cx, line, "survival values must not increase");
        if (times.items.len == 1 and s == 1) return invalid(cx, line, "an exponential curve needs survival < 1");
        last_t = x;
        last_s = s;
    }
    return .{ .label = label, .times = try times.toOwnedSlice(cx.arena), .surv = try surv.toOwnedSlice(cx.arena) };
}

pub fn statement(cx: proc.ProcCtx, out: *std.ArrayList(u8), t: []const lex.Token, i: *usize, plotonly: bool) diag.Error!void {
    const line = t[i.*].line;
    i.* += 1;
    var curves: std.ArrayList(Curve) = .empty;
    var names: ?[2][]const u8 = null;
    var rank: Rank = .logrank;
    var medians: ?[2]f64 = null;
    var ref: ?[]const u8 = null;
    var hr: ?f64 = null;
    var accrual: ?f64 = null;
    var followup: ?f64 = null;
    var loss1: []const ?f64 = &.{};
    var loss2: []const ?f64 = &.{};
    var power_target: ?f64 = null;
    var power_seen = false;
    var n: ?f64 = null;
    var size_seen = false;
    var total = false;
    var d_sides: f64 = 2;
    var sides_explicit = false;
    var alpha: f64 = 0.05;
    var alpha_explicit = false;
    var sub: f64 = 12;
    var sub_explicit = false;
    while (i.* < t.len and !at(t, i.*, .semicolon) and !at(t, i.*, .eof)) {
        if (!at(t, i.*, .name)) return invalid(cx, t[i.*].line, "unexpected token");
        const name = t[i.*].text;
        const l = t[i.*].line;
        i.* += 1;
        if (eq(name, "curve")) {
            try curves.append(cx.arena, try curve(cx, t, i, l));
            continue;
        }
        if (listed(name, &.{ "nfractional", "nfrac" })) return gap(cx, l, "option NFRACTIONAL");
        if (!at(t, i.*, .eq)) return invalid(cx, l, "expected option=value");
        i.* += 1;
        if (eq(name, "test")) {
            // `curve(` may follow, so the keyword list ends before a name
            // that is not a test keyword.
            var count: usize = 0;
            while (at(t, i.*, .name) and listed(t[i.*].text, &.{ "logrank", "gehan", "taroneware" })) : (i.* += 1) {
                rank = if (eq(t[i.*].text, "gehan")) .gehan else if (eq(t[i.*].text, "taroneware")) .taroneware else .logrank;
                count += 1;
            }
            if (count == 0) return invalid(cx, l, "unknown TEST= value");
            if (count > 1) return gap(cx, l, "multiple TEST= analyses");
        } else if (eq(name, "groupsurvival") or eq(name, "gsurvival") or eq(name, "gsurv")) {
            if (!at(t, i.*, .string) or !at(t, i.* + 1, .pipe) or !at(t, i.* + 2, .string)) return gap(cx, l, "GROUPSURVIVAL= forms other than \"a\" | \"b\"");
            names = .{ t[i.*].text, t[i.* + 2].text };
            i.* += 3;
            if (at(t, i.*, .string)) return gap(cx, l, "GROUPSURVIVAL= curve lists");
        } else if (eq(name, "groupmedsurvtimes") or eq(name, "gmedsurvtimes") or eq(name, "gmedst")) {
            const g = try lists.groups(cx, t, i);
            if (g.first.len != 1 or g.second.len != 1) return gap(cx, l, "GROUPMEDSURVTIMES= scenario lists");
            const m1 = g.first[0] orelse return gap(cx, l, "solving for GROUPMEDSURVTIMES=");
            const m2 = g.second[0] orelse return gap(cx, l, "solving for GROUPMEDSURVTIMES=");
            if (!(m1 > 0 and m2 > 0)) return invalid(cx, l, "median survival times must be positive");
            medians = .{ m1, m2 };
        } else if (eq(name, "refsurvival") or eq(name, "refsurv")) {
            if (!at(t, i.*, .string)) return invalid(cx, l, "REFSURVIVAL= expects a curve label");
            ref = t[i.*].text;
            i.* += 1;
            if (at(t, i.*, .string)) return gap(cx, l, "REFSURVIVAL= curve lists");
        } else if (eq(name, "hazardratio") or eq(name, "hr")) {
            const v = (try scalar(cx, t, i, l)) orelse return gap(cx, l, "solving for HAZARDRATIO=");
            if (!(v > 0)) return invalid(cx, l, "HAZARDRATIO= must be positive");
            hr = v;
        } else if (eq(name, "accrualtime") or eq(name, "acctime")) {
            accrual = (try scalar(cx, t, i, l)) orelse return gap(cx, l, "solving for ACCRUALTIME=");
        } else if (eq(name, "followuptime") or eq(name, "futime")) {
            followup = (try scalar(cx, t, i, l)) orelse return gap(cx, l, "solving for FOLLOWUPTIME=");
        } else if (eq(name, "groupmedlosstimes") or eq(name, "gmedlosstimes") or eq(name, "gmedlosst")) {
            if (loss1.len != 0) return gap(cx, l, "repeated GROUPMEDLOSSTIMES=");
            const g = try lists.groups(cx, t, i);
            if (g.matched) return gap(cx, l, "matched (a b) GROUPMEDLOSSTIMES= groups");
            if (g.first.len > 1 and g.second.len > 1) return gap(cx, l, "GROUPMEDLOSSTIMES= varying in both groups");
            for ([_][]const ?f64{ g.first, g.second }) |side| for (side) |v| if (v == null or !(v.? > 0)) return invalid(cx, l, "median loss times must be positive");
            loss1 = g.first;
            loss2 = g.second;
        } else if (eq(name, "power")) {
            if (power_seen) return gap(cx, l, "repeated POWER=");
            power_target = try scalar(cx, t, i, l);
            power_seen = true;
        } else if (eq(name, "npergroup") or eq(name, "nperg") or eq(name, "ntotal")) {
            if (size_seen) return invalid(cx, l, "only one sample-size option is allowed");
            n = try scalar(cx, t, i, l);
            size_seen = true;
            total = eq(name, "ntotal");
        } else if (eq(name, "sides")) {
            const v = (try scalar(cx, t, i, l)) orelse return invalid(cx, l, "SIDES= must be nonmissing");
            if (v != 1 and v != 2) return invalid(cx, l, "SIDES= must be 1, 2, U or L");
            d_sides = v;
            sides_explicit = true;
        } else if (eq(name, "alpha")) {
            alpha = (try scalar(cx, t, i, l)) orelse return invalid(cx, l, "ALPHA= must be nonmissing");
            if (!(alpha > 0 and alpha < 1)) return invalid(cx, l, "ALPHA= must be between 0 and 1");
            alpha_explicit = true;
        } else if (eq(name, "nsubinterval") or eq(name, "nsubintervals") or eq(name, "nsub") or eq(name, "nsubs")) {
            sub = (try scalar(cx, t, i, l)) orelse return invalid(cx, l, "NSUBINTERVAL= must be nonmissing");
            if (!(sub >= 1) or sub != @floor(sub)) return invalid(cx, l, "NSUBINTERVAL= must be a positive integer");
            sub_explicit = true;
        } else if (listed(name, &.{ "accrualratepergroup", "accrualrate", "eventstotal", "eventtotal", "groupaccrualrates", "groupevents", "grouploss", "grouplossexphazards", "groupns", "gns", "groupsurvexphazards", "groupweights", "gweights", "outputorder", "refsurvexphazard", "totaltime" })) {
            return proc.failGap(cx.diags, l, "PROC POWER: TWOSAMPLESURVIVAL option {s} is not implemented", .{name});
        } else return invalid(cx, l, "unknown option");
    }
    if (!at(t, i.*, .semicolon)) return invalid(cx, line, "missing statement semicolon");
    i.* += 1;
    const forms: u8 = @as(u8, @intFromBool(names != null)) + @intFromBool(medians != null) + @intFromBool(ref != null or hr != null);
    if (forms != 1) return if (forms == 0) invalid(cx, line, "requires a survival curve specification") else invalid(cx, line, "conflicting survival curve specifications");
    if ((ref == null) != (hr == null)) return gap(cx, line, "REFSURVIVAL= or HAZARDRATIO= without its partner");
    const Form = enum { curves, medians, ratio };
    const form: Form = if (names != null) .curves else if (medians != null) .medians else .ratio;
    var curve1: Curve = undefined;
    var curve2: Curve = undefined;
    switch (form) {
        .curves => {
            var c1: ?Curve = null;
            var c2: ?Curve = null;
            for (curves.items) |c| {
                if (std.mem.eql(u8, c.label, names.?[0])) c1 = c;
                if (std.mem.eql(u8, c.label, names.?[1])) c2 = c;
            }
            curve1 = c1 orelse return invalid(cx, line, "GROUPSURVIVAL= names an undefined curve");
            curve2 = c2 orelse return invalid(cx, line, "GROUPSURVIVAL= names an undefined curve");
        },
        .medians => {
            curve1 = .{ .label = "", .rate = @log(2.0) / medians.?[0] };
            curve2 = .{ .label = "", .rate = @log(2.0) / medians.?[1] };
        },
        .ratio => {
            var c1: ?Curve = null;
            for (curves.items) |c| if (std.mem.eql(u8, c.label, ref.?)) {
                c1 = c;
            };
            curve1 = c1 orelse return invalid(cx, line, "REFSURVIVAL= names an undefined curve");
            curve2 = curve1;
            curve2.ratio = hr.?;
        },
    }
    const acc = accrual orelse return invalid(cx, line, "requires ACCRUALTIME=");
    const fu = followup orelse return invalid(cx, line, "requires FOLLOWUPTIME=");
    if (!(acc >= 0) or !(fu >= 0) or !(acc + fu > 0)) return invalid(cx, line, "accrual and follow-up times must be nonnegative with a positive total");
    for ([_]Curve{ curve1, curve2 }) |c| if (!c.exponential() and acc + fu > c.times[c.times.len - 1] + 1e-12)
        return invalid(cx, line, "accrual plus follow-up time exceeds the largest time of a piecewise linear curve");
    if (!power_seen or !size_seen) return invalid(cx, line, "requires POWER= and a sample-size option");
    if ((power_target == null) == (n == null)) return invalid(cx, line, "exactly one of POWER= and the sample size must be missing");
    if (power_target) |p| if (!(p > alpha / d_sides and p < 1)) return invalid(cx, line, "POWER= must lie between alpha and 1");
    if (n) |v| {
        if (!(v >= 1) or v != @floor(v)) return invalid(cx, line, "sample sizes must be positive integers");
        if (total and @mod(v, 2) != 0) return gap(cx, line, "an NTOTAL= that is not a multiple of the group weights (sample-size adjustment)");
    }
    // Fixed elements: supplied options in the documented OUTPUTORDER=INTERNAL
    // order, then defaults (sides, sub-intervals, loss hazards, alpha,
    // weights); SAS 9.4 runs of 2026-11-29.
    const a = cx.arena;
    var text: std.ArrayList(u8) = .empty;
    try text.appendSlice(a, switch (rank) {
        .logrank => "The POWER Procedure\nLog-Rank Test for Two Survival Curves\n\nFixed Scenario Elements\n\nMethod Lakatos normal approximation\n",
        .gehan => "The POWER Procedure\nGehan Rank Test for Two Survival Curves\n\nFixed Scenario Elements\n\nMethod Lakatos normal approximation\n",
        .taroneware => "The POWER Procedure\nTarone-Ware Rank Test for Two Survival Curves\n\nFixed Scenario Elements\n\nMethod Lakatos normal approximation\n",
    });
    // SAS 9.4 (2026-11-29 run) lists the exponential forms first for
    // GROUPMEDSURVTIMES=, as the derived elements precede supplied ones.
    if (form == .medians) try text.appendSlice(a, "Form of Survival Curve 1 Exponential\nForm of Survival Curve 2 Exponential\n");
    if (sides_explicit) try field(a, &text, "Number of Sides", d_sides);
    try field(a, &text, "Accrual Time", acc);
    try field(a, &text, "Follow-up Time", fu);
    if (sub_explicit) try field(a, &text, "Number of Time Sub-Intervals", sub);
    if (alpha_explicit) try field(a, &text, "Alpha", alpha);
    switch (form) {
        .curves => for ([_]Curve{ curve1, curve2 }, 1..) |c, k| {
            try text.appendSlice(a, try std.fmt.allocPrint(a, "Group {d} Survival Curve {s}\nForm of Survival Curve {d} {s}\n", .{ k, c.label, k, if (c.exponential()) "Exponential" else "Piecewise Linear" }));
        },
        .medians => try text.appendSlice(a, try std.fmt.allocPrint(a, "Group 1 Median Survival Time {d}\nGroup 2 Median Survival Time {d}\n", .{ medians.?[0], medians.?[1] })),
        .ratio => try text.appendSlice(a, try std.fmt.allocPrint(a, "Reference Survival Curve {s}\nForm of Survival Curve 1 {s}\nForm of Survival Curve 2 Proportional Hazards\nHazard Ratio {d}\n", .{ curve1.label, if (curve1.exponential()) "Exponential" else "Piecewise Linear", hr.? })),
    }
    if (loss1.len == 1) try field(a, &text, "Group 1 Median Loss Time", loss1[0].?);
    if (loss2.len == 1) try field(a, &text, "Group 2 Median Loss Time", loss2[0].?);
    if (n) |v| try field(a, &text, if (total) "Total Sample Size" else "Sample Size per Group", v);
    if (power_target) |p| try field(a, &text, "Nominal Power", p);
    if (!sides_explicit) try field(a, &text, "Number of Sides", d_sides);
    if (!sub_explicit) try field(a, &text, "Number of Time Sub-Intervals", sub);
    if (loss1.len == 0) try text.appendSlice(a, "Group 1 Loss Exponential Hazard 0\nGroup 2 Loss Exponential Hazard 0\n");
    if (!alpha_explicit) try field(a, &text, "Alpha", alpha);
    if (total) try text.appendSlice(a, "Group 1 Weight 1\nGroup 2 Weight 1\n");
    try text.appendSlice(a, "\n");
    const varying: usize = if (loss1.len > 1) 1 else if (loss2.len > 1) 2 else 0;
    const rows: usize = @max(1, @max(loss1.len, loss2.len));
    const size_head: []const u8 = if (total) "N Total" else "N per Group";
    if (power_target == null) {
        try text.appendSlice(a, "Computed Power\n\n");
        if (varying != 0) try text.appendSlice(a, try std.fmt.allocPrint(a, "Median\nLoss\nIndex Time {d} ", .{varying}));
        try text.appendSlice(a, "Power\n\n");
    } else {
        try text.appendSlice(a, try std.fmt.allocPrint(a, "Computed {s}\n\n", .{size_head}));
        if (varying != 0) try text.appendSlice(a, try std.fmt.allocPrint(a, "Median\nLoss Actual {s}\nIndex Time {d} Power {s}\n\n", .{ if (total) "N" else "N per", varying, if (total) "Total" else "Group" })) else try text.appendSlice(a, try std.fmt.allocPrint(a, "Actual {s}\nPower {s}\n\n", .{ if (total) "N" else "N per", if (total) "Total" else "Group" }));
    }
    for (0..rows) |row| {
        const m1: ?f64 = if (loss1.len == 0) null else loss1[if (varying == 1) row else 0];
        const m2: ?f64 = if (loss2.len == 0) null else loss2[if (varying == 2) row else 0];
        const d: Design = .{ .curve1 = curve1, .curve2 = curve2, .accrual = acc, .followup = fu, .loss1 = if (m1) |m| @log(2.0) / m else 0, .loss2 = if (m2) |m| @log(2.0) / m else 0, .sub = sub, .sides = d_sides, .alpha = alpha, .rank = rank };
        const e = d.effect();
        if (!std.math.isFinite(e)) return invalid(cx, line, "survival scenario has no expected events");
        if (varying != 0) try text.appendSlice(a, try std.fmt.allocPrint(a, "{d} {d} ", .{ row + 1, if (varying == 1) m1.? else m2.? }));
        if (power_target) |p| {
            const per = d.solve(e, p) orelse return gap(cx, line, "scenarios without a finite sample-size solution");
            try text.appendSlice(a, try std.fmt.allocPrint(a, "{s} {d}\n", .{ try render.probability(a, d.power(e, per)), if (total) 2 * per else per }));
        } else {
            const per = if (total) n.? / 2 else n.?;
            try text.appendSlice(a, try std.fmt.allocPrint(a, "{s}\n", .{try render.probability(a, d.power(e, per))}));
        }
    }
    try text.appendSlice(a, "\n");
    if (!plotonly) try out.appendSlice(a, text.items);
}
fn field(a: std.mem.Allocator, out: *std.ArrayList(u8), label: []const u8, value: f64) !void {
    try out.appendSlice(a, try std.fmt.allocPrint(a, "{s} {d}\n", .{ label, value }));
}

test "STAT-POWER-007 Lakatos log-rank effect and N per group" {
    // S154 Example 96.6 (physical p.7973 listing via the oracle program):
    // exponential 5:0.5 vs piecewise (1..5):(.95 .9 .75 .7 .6), T=2, tau=3,
    // median loss 10 | 20 and 10 | 5. Independent Python transcription of
    // the p.7913-7914 formulas gives E* = -0.131273692246 / -0.129671583740.
    const c1: Curve = .{ .label = "S", .times = &.{5}, .surv = &.{0.5} };
    const c2: Curve = .{ .label = "P", .times = &.{ 1, 2, 3, 4, 5 }, .surv = &.{ 0.95, 0.9, 0.75, 0.7, 0.6 } };
    const base: Design = .{ .curve1 = c1, .curve2 = c2, .accrual = 2, .followup = 3, .loss1 = @log(2.0) / 10.0, .loss2 = @log(2.0) / 20.0 };
    const e = base.effect();
    try std.testing.expectApproxEqAbs(@as(f64, -0.131273692246), e, 1e-10);
    try std.testing.expectEqual(@as(?f64, 228), base.solve(e, 0.8));
    try std.testing.expectApproxEqAbs(@as(f64, 0.8004636177597), base.power(e, 228), 1e-9);
    try std.testing.expect(base.power(e, 227) < 0.8);
    var other = base;
    other.loss2 = @log(2.0) / 5.0;
    const e2 = other.effect();
    try std.testing.expectApproxEqAbs(@as(f64, -0.129671583740), e2, 1e-10);
    try std.testing.expectEqual(@as(?f64, 234), other.solve(e2, 0.8));
    // Identical curves: no effect, no finite solution; power = alpha.
    const same: Design = .{ .curve1 = c1, .curve2 = c1, .accrual = 2, .followup = 3 };
    try std.testing.expectEqual(@as(f64, 0), same.effect());
    try std.testing.expectEqual(@as(?f64, null), same.solve(0, 0.8));
    try std.testing.expectApproxEqAbs(@as(f64, 0.05), same.power(0, 100), 1e-12);
    // Proportional hazards with ratio 1 is the null; Gehan/Tarone-Ware ranks
    // reduce to log-rank when the risk sets stay equal (identical curves).
    var ph: Design = .{ .curve1 = c1, .curve2 = c1, .accrual = 2, .followup = 3, .rank = .gehan };
    try std.testing.expectEqual(@as(f64, 0), ph.effect());
    ph.curve2.ratio = 0.5;
    ph.rank = .logrank;
    const half: Curve = .{ .label = "H", .rate = 0.5 * -@log(0.5) / 5.0 };
    var direct = ph;
    direct.curve2 = half;
    try std.testing.expectApproxEqAbs(direct.effect(), ph.effect(), 1e-14);
}

test "STAT-POWER-007 rejects bad curves and keeps gaps loud" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var lib = @import("../exec.zig").Library.init(a);
    const head = "twosamplesurvival curve(\"A\")=3:0.6 curve(\"B\")=1:0.9 2:0.8 3:0.72 4:0.66 groupsurvival=\"A\"|\"B\" accrualtime=1 followuptime=3 ";
    const Case = struct { tail: []const u8, gap: bool };
    for ([_]Case{
        .{ .tail = "groupsurvexphazards=0.1 | 0.2 power=. npergroup=10;", .gap = true },
        .{ .tail = "totaltime=4 power=. npergroup=10;", .gap = true },
        .{ .tail = "hazardratio=0.5 power=. npergroup=10;", .gap = false }, // two curve forms
        .{ .tail = "groupmedlosstimes=1 2 | 3 4 power=. npergroup=10;", .gap = true },
        .{ .tail = "power=. ntotal=11;", .gap = true },
        .{ .tail = "power=. npergroup=10 bogus=1;", .gap = false },
        .{ .tail = "power=. npergroup=.;", .gap = false },
    }) |c| {
        var d = diag.Diagnostics.init(a);
        const cx: proc.ProcCtx = .{ .arena = a, .lib = &lib, .diags = &d };
        const tokens = try lex.tokenize(a, try std.mem.concat(a, u8, &.{ head, c.tail }), &d);
        var out: std.ArrayList(u8) = .empty;
        var i: usize = 0;
        diag.resetGap();
        try std.testing.expectError(error.ParseError, statement(cx, &out, tokens, &i, false));
        try std.testing.expectEqual(c.gap, diag.gapHit());
    }
    // follow-up beyond the last piecewise point is a user error.
    var d = diag.Diagnostics.init(a);
    const cx: proc.ProcCtx = .{ .arena = a, .lib = &lib, .diags = &d };
    const tokens = try lex.tokenize(a, "twosamplesurvival curve(\"A\")=3:0.6 curve(\"B\")=1:0.9 2:0.8 groupsurvival=\"A\"|\"B\" accrualtime=1 followuptime=3 power=. npergroup=10;", &d);
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    try std.testing.expectError(error.ParseError, statement(cx, &out, tokens, &i, false));
}
