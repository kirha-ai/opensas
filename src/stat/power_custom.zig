//! PROC POWER CUSTOM (S154 physical pp.7738-7743 and 7859-7862) and COXREG
//! (pp.7734-7738 and 7858-7859): forward power and inverse sample size.
//! CUSTOM DIST=CHISQUARE: P(chi2(p1, N m1 lambda) >= m2 chi2_{1-a}(p1));
//! DIST=F: P(F(p1, N-p, N m1 lambda) >= F_{1-a}(p1, N-p)); DIST=T two-sided
//! is the F case with p1 1 and lambda (m1 delta)^2, one-sided the noncentral
//! t(N-p, N^1/2 m1 delta); DIST=NORMAL one-sided Phi(N^1/2 m1 delta - m2
//! z_{1-a}), two-sided chi2(1, N (m1 delta)^2) >= m2^2 chi2_{1-a}(1);
//! COXREG (Hsieh-Lavori): A = sigma (E (1-R^2))^1/2 log(hr), E =
//! N EVENTPROB or EVENTSTOTAL; upper (hr < 1) Phi(-z_{1-a} - A), lower
//! 1 - Phi(z_{1-a} - A), two-sided both tails at a/2.
//! Listings, field order and messages follow SAS 9.4 runs of 2026-11-29.
//! ponytail: LOGISTIC, OUTPUTORDER=, NFRACTIONAL, fractional NTOTAL, DIST=CORR, lists in more than one option or in options other than
//! PRIMNC/NTOTAL/POWER/HAZARDRATIO, and wide Primary NC columns (SAS joins the
//! header onto one line) stay loud gaps.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const lex = @import("../lexer.zig");
const f = @import("../functions.zig");
const lists = @import("power_lists.zig");
const anova = @import("power_anova.zig");
const corr = @import("power_corr.zig");
const render = @import("power_render.zig");
const eq = std.ascii.eqlIgnoreCase;

pub const Dist = enum { chisquare, corr, f, normal, t };
pub const Sides = enum { two, one, upper, lower };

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
fn upperChi(df: f64, nc: f64, critical: f64) f64 {
    return 1 - f.noncentralChisqCdf(critical, df, nc);
}

/// One CUSTOM scenario.
pub const Custom = struct {
    dist: Dist,
    sides: Sides = .two,
    testdf: f64 = 1,
    modeldf: f64 = 0,
    pncmult: f64 = 1,
    critmult: f64 = 1,
    alpha: f64 = 0.05,
    primnc: f64 = 0,
    rho: f64 = 0,
    /// Smallest N with a defined statistic.
    pub fn minimum(d: Custom) f64 {
        return switch (d.dist) {
            .chisquare, .normal => 1,
            .f, .t => d.modeldf + 1,
            .corr => d.modeldf + (if (d.testdf == 1) @as(f64, 2) else 1),
        };
    }
    fn side(d: Custom) Sides {
        return if (d.sides == .one) (if (d.primnc >= 0) .upper else .lower) else d.sides;
    }
    pub fn power(d: Custom, n: f64) f64 {
        const nc = d.pncmult * d.primnc;
        switch (d.dist) {
            .chisquare => {
                const c = f.bisectCdf(.chisq, 1 - d.alpha, d.testdf, 0, 0, 1e5);
                return upperChi(d.testdf, n * nc, d.critmult * c);
            },
            .f => return anova.upperF(d.testdf, n - d.modeldf, n * nc, d.alpha),
            .corr => {
                const mr: corr.Multreg = .{ .p = d.modeldf - 1, .p1 = d.testdf, .rho = d.rho, .alpha = d.alpha };
                return mr.power(n);
            },
            .normal => {
                const shift = @sqrt(n) * nc;
                return switch (d.side()) {
                    .upper => phi(shift - d.critmult * quantile(1 - d.alpha)),
                    .lower => phi(-shift - d.critmult * quantile(1 - d.alpha)),
                    else => {
                        const c = f.bisectCdf(.chisq, 1 - d.alpha, 1, 0, 0, 1e5);
                        return upperChi(1, n * nc * nc, d.critmult * d.critmult * c);
                    },
                };
            },
            .t => {
                const df = n - d.modeldf;
                if (!(df > 0)) return std.math.nan(f64);
                if (d.sides == .two) return anova.upperF(1, df, n * nc * nc, d.alpha);
                const c = f.bisectCdf(.t, 1 - d.alpha, df, 0, 0, 1e4);
                return switch (d.side()) {
                    .upper => 1 - f.noncentralTCdf(c, df, @sqrt(n) * nc),
                    else => f.noncentralTCdf(-c, df, @sqrt(n) * nc),
                };
            },
        }
    }
};

/// One COXREG scenario; `events` is N EVENTPROB or EVENTSTOTAL.
pub const Cox = struct {
    sides: Sides = .two,
    alpha: f64 = 0.05,
    rsquare: f64 = 0,
    hr: f64,
    sigma: f64,
    fn side(d: Cox) Sides {
        return if (d.sides == .one) (if (d.hr < 1) .upper else .lower) else d.sides;
    }
    pub fn power(d: Cox, events: f64) f64 {
        const a = d.sigma * @sqrt(events * (1 - d.rsquare)) * @log(d.hr);
        return switch (d.side()) {
            .upper => phi(-quantile(1 - d.alpha) - a),
            .lower => 1 - phi(quantile(1 - d.alpha) - a),
            else => phi(-quantile(1 - d.alpha / 2) - a) + 1 - phi(quantile(1 - d.alpha / 2) - a),
        };
    }
};

fn at(t: []const lex.Token, i: usize, tag: lex.Tag) bool {
    return i < t.len and t[i].tag == tag;
}
fn invalid(cx: proc.ProcCtx, line: usize, comptime text: []const u8, args: anytype) diag.Error {
    return cx.diags.fail(error.ParseError, line, text, args);
}
fn gap(cx: proc.ProcCtx, line: usize, comptime text: []const u8) diag.Error {
    return proc.failGap(cx.diags, line, "PROC POWER: " ++ text ++ " is not implemented", .{});
}

/// Option slots in the SAS internal output order of each statement.
const Slot = enum { sides, testdf, modeldf, pncmult, critmult, alpha, eventprob, rsquare, primnc, hr, stddev, corr, ntotal, events, power };
const slot_count = @typeInfo(Slot).@"enum".fields.len;
const custom_order = [_]Slot{ .sides, .testdf, .modeldf, .pncmult, .critmult, .alpha, .primnc, .corr, .ntotal, .power };
const cox_order = [_]Slot{ .sides, .alpha, .eventprob, .rsquare, .hr, .stddev, .ntotal, .events, .power };

fn label(slot: Slot) []const u8 {
    return switch (slot) {
        .sides => "Number of Sides",
        .testdf => "Test Degrees of Freedom",
        .modeldf => "Model Degrees of Freedom",
        .pncmult => "Primary Noncentrality Multiplier",
        .critmult => "Critical Value Multiplier",
        .alpha => "Alpha",
        .eventprob => "Probability of Event",
        .rsquare => "R-square of Predictors",
        .primnc => "Primary Noncentrality",
        .hr => "Test Hazard Ratio",
        .stddev => "Test Standard Deviation",
        .corr => "Correlation",
        .ntotal => "Total Sample Size",
        .events => "Total Expected Events",
        .power => "Nominal Power",
    };
}

const Statement = struct {
    cox: bool,
    line: usize,
    dist: ?Dist = null,
    values: [slot_count]?[]const ?f64 = .{null} ** slot_count,
    sides_text: []const u8 = "2",
    sides: Sides = .two,
};

fn slotOf(cox: bool, name: []const u8) ?Slot {
    const Pair = struct { []const u8, Slot };
    const common = [_]Pair{ .{ "alpha", .alpha }, .{ "ntotal", .ntotal }, .{ "power", .power } };
    for (common) |p| if (eq(name, p[0])) return p[1];
    if (cox) {
        const names = [_]Pair{ .{ "eventprob", .eventprob }, .{ "rsquare", .rsquare }, .{ "hazardratio", .hr }, .{ "hr", .hr }, .{ "stddev", .stddev }, .{ "std", .stddev }, .{ "eventstotal", .events }, .{ "eventtotal", .events }, .{ "eetotal", .events } };
        for (names) |p| if (eq(name, p[0])) return p[1];
    } else {
        const names = [_]Pair{ .{ "testdf", .testdf }, .{ "modeldf", .modeldf }, .{ "pncmult", .pncmult }, .{ "critmult", .critmult }, .{ "primnc", .primnc }, .{ "corr", .corr } };
        for (names) |p| if (eq(name, p[0])) return p[1];
    }
    return null;
}

/// Parses CUSTOM or COXREG at `i.*` through its semicolon and appends the listing.
pub fn statement(cx: proc.ProcCtx, out: *std.ArrayList(u8), t: []const lex.Token, i: *usize, plotonly: bool) diag.Error!void {
    var s: Statement = .{ .cox = eq(t[i.*].text, "coxreg"), .line = t[i.*].line };
    i.* += 1;
    while (i.* < t.len and !at(t, i.*, .semicolon) and !at(t, i.*, .eof)) {
        if (!at(t, i.*, .name)) {
            if (at(t, i.*, .comma)) return gap(cx, t[i.*].line, "comma-separated scenario lists");
            return invalid(cx, t[i.*].line, "PROC POWER: unexpected token in the analysis statement", .{});
        }
        const name = t[i.*].text;
        const line = t[i.*].line;
        i.* += 1;
        if (eq(name, "nfractional") or eq(name, "nfrac")) return gap(cx, line, "CUSTOM/COXREG NFRACTIONAL");
        if (!at(t, i.*, .eq)) return invalid(cx, line, "PROC POWER: expected option=value", .{});
        i.* += 1;
        if (eq(name, "outputorder")) return gap(cx, line, "OUTPUTORDER=");
        if (eq(name, "test")) {
            const c = try lists.keywords(cx, t, i);
            if (c.len != 1 or !eq(c[0], if (s.cox) "score" else "test")) return invalid(cx, line, "PROC POWER: invalid TEST= value", .{});
            continue;
        }
        if (!s.cox and eq(name, "dist")) {
            const c = try lists.keywords(cx, t, i);
            if (c.len != 1) return gap(cx, line, "CUSTOM DIST= lists");
            s.dist = std.meta.stringToEnum(Dist, try std.ascii.allocLowerString(cx.arena, c[0])) orelse return invalid(cx, line, "PROC POWER: DIST= must be CHISQUARE, CORR, F, NORMAL or T", .{});
            continue;
        }
        if (eq(name, "sides")) {
            const c = try lists.keywords(cx, t, i);
            if (c.len != 1) return gap(cx, line, "SIDES= scenario lists");
            s.sides = if (eq(c[0], "2")) .two else if (eq(c[0], "1")) .one else if (eq(c[0], "u")) .upper else if (eq(c[0], "l")) .lower else return invalid(cx, line, "PROC POWER: invalid SIDES value", .{});
            s.sides_text = if (eq(c[0], "u")) "U" else if (eq(c[0], "l")) "L" else c[0];
            s.values[@intFromEnum(Slot.sides)] = &.{};
            continue;
        }
        const slot = slotOf(s.cox, name) orelse return invalid(cx, line, "PROC POWER: unknown {s} option {s}", .{ if (s.cox) "COXREG" else "CUSTOM", name });
        const values = try lists.numbers(cx, t, i);
        if (s.values[@intFromEnum(slot)]) |old| {
            s.values[@intFromEnum(slot)] = try std.mem.concat(cx.arena, ?f64, &.{ old, values });
        } else s.values[@intFromEnum(slot)] = values;
    }
    if (!at(t, i.*, .semicolon)) return invalid(cx, s.line, "PROC POWER: missing statement semicolon", .{});
    i.* += 1;
    const text = try evaluate(cx, s);
    if (!plotonly) try out.appendSlice(cx.arena, text);
}

fn has(s: Statement, slot: Slot) bool {
    return s.values[@intFromEnum(slot)] != null;
}
fn single(cx: proc.ProcCtx, s: Statement, slot: Slot, default: f64) diag.Error!f64 {
    const v = s.values[@intFromEnum(slot)] orelse return default;
    if (v.len != 1) return gap(cx, s.line, "CUSTOM/COXREG scenario lists outside PRIMNC=, HAZARDRATIO=, NTOTAL= and POWER=");
    return v[0] orelse invalid(cx, s.line, "PROC POWER: {s} must be nonmissing", .{label(slot)});
}
fn missingOnly(v: []const ?f64) bool {
    return v.len == 1 and v[0] == null;
}

/// Decimals of a varying input column: enough for three significant digits
/// of every value, never more than the values carry (SAS 9.4 runs: 0.049506
/// and 0.051396 print 0.0495 and 0.0514; with 0.000123 in the list all values
/// print six decimals; hazard ratios 1.4 and 1.6 keep one).
fn columnDecimals(values: []const ?f64) usize {
    var need: usize = 0;
    var carried: usize = 0;
    for (values) |optional| if (optional) |x| {
        if (x != 0) {
            const lead = @floor(std.math.log10(@abs(x)));
            const d = 2 - lead;
            if (d > 0) need = @max(need, @as(usize, @intFromFloat(@min(d, 9))));
        }
        var scale: f64 = 1;
        var digits: usize = 0;
        while (digits < 9 and @abs(@round(x * scale) / scale - x) > 8 * std.math.floatEps(f64) * @abs(x)) : (digits += 1) scale *= 10;
        carried = @max(carried, digits);
    };
    return @min(need, carried);
}
fn fixedText(a: std.mem.Allocator, x: f64, digits: usize) ![]const u8 {
    return switch (digits) {
        0 => std.fmt.allocPrint(a, "{d:.0}", .{x}),
        1 => std.fmt.allocPrint(a, "{d:.1}", .{x}),
        2 => std.fmt.allocPrint(a, "{d:.2}", .{x}),
        3 => std.fmt.allocPrint(a, "{d:.3}", .{x}),
        4 => std.fmt.allocPrint(a, "{d:.4}", .{x}),
        5 => std.fmt.allocPrint(a, "{d:.5}", .{x}),
        6 => std.fmt.allocPrint(a, "{d:.6}", .{x}),
        7 => std.fmt.allocPrint(a, "{d:.7}", .{x}),
        8 => std.fmt.allocPrint(a, "{d:.8}", .{x}),
        else => std.fmt.allocPrint(a, "{d:.9}", .{x}),
    };
}

const Row = struct { value: f64 = 0, power: f64, n: f64 = 0, nominal: f64 = 0, fractional: f64 = 0 };

pub fn evaluate(cx: proc.ProcCtx, s: Statement) diag.Error![]const u8 {
    const a = cx.arena;
    const n_slot: Slot = if (s.cox and has(s, .events)) .events else .ntotal;
    if (s.cox and has(s, .events) and has(s, .ntotal)) return invalid(cx, s.line, "PROC POWER: The NTOTAL and EVENTSTOTAL options cannot be used simultaneously.", .{});
    const ns = s.values[@intFromEnum(n_slot)] orelse return invalid(cx, s.line, "PROC POWER: {s} is required", .{if (s.cox) "NTOTAL= or EVENTSTOTAL=" else "NTOTAL="});
    const powers = s.values[@intFromEnum(Slot.power)] orelse return invalid(cx, s.line, "PROC POWER: POWER= is required", .{});
    const solving = missingOnly(ns);
    if (solving == missingOnly(powers)) return invalid(cx, s.line, "PROC POWER: exactly one of POWER= and the sample size must be missing", .{});
    // One varying option at most (Index table).
    var varying: ?Slot = null;
    for (0..slot_count) |j| if (s.values[j]) |v| if (v.len > 1) {
        const slot: Slot = @enumFromInt(j);
        if (varying != null) return gap(cx, s.line, "CUSTOM/COXREG scenario lists in several options");
        if (slot != .primnc and slot != .hr and slot != .ntotal and slot != .power) return gap(cx, s.line, "CUSTOM/COXREG scenario lists outside PRIMNC=, HAZARDRATIO=, NTOTAL= and POWER=");
        varying = slot;
    };
    const alpha = try single(cx, s, .alpha, 0.05);
    if (!(alpha > 0 and alpha < 1)) return invalid(cx, s.line, "PROC POWER: ALPHA must lie strictly between zero and one", .{});
    var custom: Custom = undefined;
    var cox: Cox = undefined;
    var eventprob: f64 = 1;
    var minimum: f64 = 1;
    var effect_slot: Slot = .primnc;
    if (s.cox) {
        effect_slot = .hr;
        if (!has(s, .hr)) return invalid(cx, s.line, "PROC POWER: The HAZARDRATIO option is required.", .{});
        if (!has(s, .stddev)) return invalid(cx, s.line, "PROC POWER: The STDDEV option is required.", .{});
        if (n_slot == .ntotal) {
            if (!has(s, .eventprob)) return invalid(cx, s.line, "PROC POWER: The EVENTPROB option is required with NTOTAL=.", .{});
            eventprob = try single(cx, s, .eventprob, 1);
            if (!(eventprob > 0 and eventprob <= 1)) return invalid(cx, s.line, "PROC POWER: EVENTPROB must lie in (0, 1]", .{});
        } else if (has(s, .eventprob)) return gap(cx, s.line, "COXREG EVENTPROB= with EVENTSTOTAL= (listing unverified)");
        cox = .{ .sides = s.sides, .alpha = alpha, .rsquare = try single(cx, s, .rsquare, 0), .hr = 1, .sigma = try single(cx, s, .stddev, 1) };
        if (!(cox.rsquare >= 0 and cox.rsquare < 1)) return invalid(cx, s.line, "PROC POWER: RSQUARE must lie in [0, 1)", .{});
        if (!(cox.sigma > 0)) return invalid(cx, s.line, "PROC POWER: STDDEV must be positive", .{});
    } else {
        const dist = s.dist orelse return invalid(cx, s.line, "PROC POWER: The DIST option is required.", .{});
        const name: []const u8 = switch (dist) {
            .chisquare => "CHISQUARE",
            .corr => "CORR",
            .f => "F",
            .normal => "NORMAL",
            .t => "T",
        };
        const allowed = struct {
            fn of(d: Dist, slot: Slot) bool {
                return switch (slot) {
                    .corr => d == .corr,
                    .critmult => d == .chisquare or d == .normal,
                    .modeldf => d == .corr or d == .f or d == .t,
                    .pncmult, .primnc => d != .corr,
                    .sides => d == .corr or d == .normal or d == .t,
                    .testdf => d == .chisquare or d == .corr or d == .f,
                    else => true,
                };
            }
        }.of;
        for (custom_order) |slot| if (has(s, slot) and !allowed(dist, slot)) return invalid(cx, s.line, "PROC POWER: The {s} option is not allowed for DIST={s}.", .{ label(slot), name });
        if ((dist == .chisquare or dist == .f or dist == .corr) and !has(s, .testdf)) return invalid(cx, s.line, "PROC POWER: The TESTDF option is required for DIST={s}.", .{name});
        if ((dist == .corr or dist == .f or dist == .t) and !has(s, .modeldf)) return invalid(cx, s.line, "PROC POWER: The MODELDF option is required for DIST={s}.", .{name});
        if (dist != .corr and !has(s, .primnc)) return invalid(cx, s.line, "PROC POWER: The PRIMNC option is required for DIST={s}.", .{name});
        if (dist == .corr and !has(s, .corr)) return invalid(cx, s.line, "PROC POWER: The CORR option is required for DIST=CORR.", .{});
        // SAS 9.4 prints 0.935 for CORR=0.3 MODELDF=3 TESTDF=1 NTOTAL=130
        // (2026-11-29 run); random-X MULTREG with two predictors gives
        // 0.9367, so the DIST=CORR law is not settled.
        if (dist == .corr) return gap(cx, s.line, "CUSTOM DIST=CORR");
        custom = .{ .dist = dist, .sides = s.sides, .testdf = try single(cx, s, .testdf, 1), .modeldf = try single(cx, s, .modeldf, 0), .pncmult = try single(cx, s, .pncmult, 1), .critmult = try single(cx, s, .critmult, 1), .alpha = alpha };
        for ([_]f64{ custom.testdf, custom.modeldf }) |df| if (@floor(df) != df or df < 0) return invalid(cx, s.line, "PROC POWER: degrees of freedom must be nonnegative integers", .{});
        if (!(custom.testdf >= 1)) return invalid(cx, s.line, "PROC POWER: TESTDF must be at least 1", .{});
        if ((dist == .f or dist == .corr) and !(custom.modeldf >= custom.testdf)) return invalid(cx, s.line, "PROC POWER: MODELDF must be at least TESTDF", .{});
        if (!(custom.pncmult >= 0) or !(custom.critmult >= 0)) return invalid(cx, s.line, "PROC POWER: PNCMULT and CRITMULT values must be nonnegative", .{});
        if (dist == .corr) {
            effect_slot = .corr;
            custom.rho = try single(cx, s, .corr, 0);
            if (!(custom.rho > -1 and custom.rho < 1)) return invalid(cx, s.line, "PROC POWER: the correlation must lie strictly between -1 and 1", .{});
        }
        minimum = custom.minimum();
    }
    const effects = s.values[@intFromEnum(effect_slot)].?;
    for (effects) |v| {
        const x = v orelse return invalid(cx, s.line, "PROC POWER: {s} must be nonmissing", .{label(effect_slot)});
        if (s.cox and !(x > 0)) return invalid(cx, s.line, "PROC POWER: HAZARDRATIO values must be positive", .{});
        if (!s.cox and (custom.dist == .chisquare or custom.dist == .f) and !(x > 0)) {
            // SAS 9.4 (2026-11-29 run, PRIMNC=0 with DIST=CHISQUARE).
            return invalid(cx, s.line, "Values for the PRIMNC option must be greater than 0 when TEST=TEST and DIST={s}.", .{if (custom.dist == .f) "F" else "CHISQUARE"});
        }
    }
    const count = if (varying) |v| s.values[@intFromEnum(v)].?.len else 1;
    var rows: std.ArrayList(Row) = .empty;
    var opposite = false;
    for (0..count) |j| {
        const pick = struct {
            fn of(st: Statement, slot: Slot, k: usize) ?f64 {
                const v = st.values[@intFromEnum(slot)].?;
                return if (v.len > 1) v[k] else v[0];
            }
        }.of;
        const effect = pick(s, effect_slot, j).?;
        var c = custom;
        var x = cox;
        if (s.cox) x.hr = effect else if (c.dist == .corr) c.rho = effect else c.primnc = effect;
        if (s.cox) {
            const sd = x.side();
            if ((sd == .upper and effect > 1) or (sd == .lower and effect < 1)) opposite = true;
        } else if (c.dist == .normal or c.dist == .t) {
            if ((c.sides == .upper and effect < 0) or (c.sides == .lower and effect > 0)) opposite = true;
        }
        const ctx = .{ .cox = s.cox, .c = c, .x = x, .pe = eventprob };
        const pw = struct {
            fn of(k: @TypeOf(ctx), n: f64) f64 {
                return if (k.cox) k.x.power(n * k.pe) else k.c.power(n);
            }
        }.of;
        var row: Row = .{ .value = if (varying) |v| pick(s, v, j).? else 0, .power = 0 };
        if (!solving) {
            const n = pick(s, n_slot, j) orelse return invalid(cx, s.line, "PROC POWER: sample sizes must be nonmissing", .{});
            if (n_slot == .ntotal and @floor(n) != n) return gap(cx, s.line, "a fractional NTOTAL (sample-size adjustment)");
            if (!(n >= minimum) or !(n > 0)) return gap(cx, s.line, "a sample size below the minimum design (SAS prints Error = Invalid input)");
            row.n = n;
            row.power = pw(ctx, n);
        } else {
            const target = pick(s, .power, j) orelse return invalid(cx, s.line, "PROC POWER: POWER= values must be nonmissing", .{});
            if (!(target > 0 and target < 1)) return gap(cx, s.line, "a target power of 0 or 1 (SAS prints Error = Invalid input)");
            const null_effect = if (s.cox) effect == 1 else effect == 0;
            if (null_effect or opposite) return gap(cx, s.line, "an unsolvable sample-size scenario (SAS prints Error = Invalid input)");
            if (pw(ctx, minimum) >= target) return gap(cx, s.line, "a sample-size solution at the minimum design (search bound)");
            if (n_slot == .events) {
                // Fractional events (NFRACTIONAL is implied, S154 p.7735): bisection.
                var lo: f64 = 0;
                var hi: f64 = 1;
                while (pw(ctx, hi) < target) {
                    lo = hi;
                    hi *= 2;
                    if (hi > 1e9) return gap(cx, s.line, "a sample-size solution beyond the search bound");
                }
                for (0..200) |_| {
                    const mid = lo / 2 + hi / 2;
                    if (pw(ctx, mid) < target) lo = mid else hi = mid;
                }
                row.fractional = hi;
                row.n = @ceil(hi - 1e-9);
            } else {
                var lo = minimum;
                var hi = minimum * 2;
                while (pw(ctx, hi) < target) {
                    lo = hi;
                    hi *= 2;
                    if (hi > 1e9) return gap(cx, s.line, "a sample-size solution beyond the search bound");
                }
                while (hi - lo > 1) {
                    const mid = @floor((lo + hi) / 2);
                    if (pw(ctx, mid) >= target) hi = mid else lo = mid;
                }
                row.n = hi;
            }
            row.nominal = target;
            row.power = pw(ctx, row.n);
        }
        if (!std.math.isFinite(row.power)) return gap(cx, s.line, "a power outside the implemented numerical domain");
        try rows.append(a, row);
    }
    if (!solving and opposite) try cx.diags.warnStatus(s.line, "The effect is in the opposite direction from the alternative hypothesis in one of the scenarios in the output table.", .{});
    var decimals: usize = 0;
    if (varying) |v| {
        decimals = columnDecimals(s.values[@intFromEnum(v)].?);
        if (v == .primnc) for (s.values[@intFromEnum(v)].?) |x| if ((try fixedText(a, x.?, decimals)).len >= 9) return gap(cx, s.line, "a wide Primary NC column (SAS joins its header)");
    }

    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(a, "The POWER Procedure\n");
    if (s.cox) {
        try out.appendSlice(a, "Cox Score Test in Proportional Hazards Regression\n\nFixed Scenario Elements\n\nMethod Hsieh-Lavori normal approximation\n");
    } else {
        const dname: []const u8 = switch (custom.dist) {
            .chisquare => "Chi-square",
            .corr => "Corr",
            .f => "F",
            .normal => "Normal",
            .t => "T",
        };
        try out.appendSlice(a, try std.fmt.allocPrint(a, "Custom Test\n\nFixed Scenario Elements\n\nDistribution {s}\nMethod Default\n", .{dname}));
    }
    // Supplied options in internal order, then defaults: CUSTOM prints
    // Alpha, Number of Sides, PNCMULT, CRITMULT (those that apply).
    const order: []const Slot = if (s.cox) &cox_order else &custom_order;
    for (order) |slot| {
        if (!has(s, slot) or varying == slot) continue;
        if (slot == .sides) {
            try out.appendSlice(a, try std.fmt.allocPrint(a, "Number of Sides {s}\n", .{s.sides_text}));
            continue;
        }
        const v = s.values[@intFromEnum(slot)].?[0];
        if (v == null) continue;
        try out.appendSlice(a, try std.fmt.allocPrint(a, "{s} {d}\n", .{ label(slot), v.? }));
    }
    // COXREG defaults keep the internal order (Number of Sides, Alpha).
    const defaults: []const Slot = if (s.cox) &.{ .sides, .alpha } else &.{ .alpha, .sides, .pncmult, .critmult };
    for (defaults) |slot| {
        if (has(s, slot)) continue;
        const applies = switch (slot) {
            .alpha => true,
            .sides => s.cox or custom.dist == .normal or custom.dist == .t or custom.dist == .corr,
            .pncmult => !s.cox and custom.dist != .corr,
            .critmult => !s.cox and (custom.dist == .chisquare or custom.dist == .normal),
            else => false,
        };
        if (!applies) continue;
        if (slot == .sides) try out.appendSlice(a, "Number of Sides 2\n") else try out.appendSlice(a, try std.fmt.allocPrint(a, "{s} {d}\n", .{ label(slot), @as(f64, if (slot == .alpha) 0.05 else 1) }));
    }
    try out.appendSlice(a, "\n");
    const list = varying != null;
    if (solving and n_slot == .events) {
        if (list) return gap(cx, s.line, "COXREG EVENTSTOTAL= solutions with scenario lists");
        try out.appendSlice(a, "Computed Ceiling Event Total\n\nCeiling\nFractional Actual Event\nEvent Total Power Total\n\n");
        try out.appendSlice(a, try std.fmt.allocPrint(a, "{s} {s} {d}\n\n", .{ try fixedText(a, rows.items[0].fractional, 6), try render.probability(a, rows.items[0].power), rows.items[0].n }));
        return out.items;
    }
    const Head = struct { one: []const u8, two: []const u8 };
    var heads: std.ArrayList(Head) = .empty;
    if (list) {
        try heads.append(a, .{ .one = "", .two = "Index" });
        try heads.append(a, switch (varying.?) {
            .primnc => .{ .one = "Primary", .two = "NC" },
            .hr => .{ .one = "Hazard", .two = "Ratio" },
            .ntotal => .{ .one = "N", .two = "Total" },
            else => .{ .one = "Nominal", .two = "Power" },
        });
    }
    try heads.append(a, if (solving) .{ .one = "Actual", .two = "Power" } else .{ .one = "", .two = "Power" });
    if (solving) try heads.append(a, .{ .one = "N", .two = "Total" });
    var top: std.ArrayList(u8) = .empty;
    var bottom: std.ArrayList(u8) = .empty;
    for (heads.items) |h| {
        if (h.one.len > 0) try top.appendSlice(a, try std.fmt.allocPrint(a, "{s}{s}", .{ if (top.items.len > 0) " " else "", h.one }));
        try bottom.appendSlice(a, try std.fmt.allocPrint(a, "{s}{s}", .{ if (bottom.items.len > 0) " " else "", h.two }));
    }
    try out.appendSlice(a, if (solving) "Computed N Total\n\n" else "Computed Power\n\n");
    if (top.items.len > 0) try out.appendSlice(a, try std.fmt.allocPrint(a, "{s}\n", .{top.items}));
    try out.appendSlice(a, try std.fmt.allocPrint(a, "{s}\n\n", .{bottom.items}));
    for (rows.items, 1..) |r, j| {
        var line: std.ArrayList(u8) = .empty;
        if (list) try line.appendSlice(a, try std.fmt.allocPrint(a, "{d} {s} ", .{ j, try fixedText(a, r.value, decimals) }));
        try line.appendSlice(a, try render.probability(a, r.power));
        if (solving) try line.appendSlice(a, try std.fmt.allocPrint(a, " {d}", .{r.n}));
        try out.appendSlice(a, try std.fmt.allocPrint(a, "{s}\n", .{line.items}));
    }
    try out.appendSlice(a, "\n");
    return out.items;
}

test "STAT-POWER-011 CUSTOM kernels against SAS 9.4 values and independent identities" {
    const t = std.testing;
    const close = struct {
        fn of(expected: f64, got: f64) !void {
            try t.expect(@abs(expected - got) < 0.0005);
        }
    }.of;
    // S154 Example 96.11 (SAS 9.4 reference listing): Wald and LR primary
    // noncentralities at N 100 give 0.605 and 0.621; the DATA step check in
    // the same listing prints 0.60452 and 0.62063 to five decimals.
    const wald: Custom = .{ .dist = .chisquare, .primnc = 0.0495062145 };
    try t.expectApproxEqAbs(@as(f64, 0.60452), wald.power(100), 5e-6);
    const lr: Custom = .{ .dist = .chisquare, .primnc = 0.0513961 };
    try t.expectApproxEqAbs(@as(f64, 0.62063), lr.power(100), 5e-5);
    // SAS 9.4 batched run (2026-11-29).
    try close(0.103, (Custom{ .dist = .chisquare, .primnc = 0.23, .testdf = 2, .pncmult = 0.5, .critmult = 1.2, .alpha = 0.01 }).power(30));
    try close(0.293, (Custom{ .dist = .chisquare, .primnc = 0.04 }).power(50));
    try close(0.710, (Custom{ .dist = .f, .primnc = 0.04, .modeldf = 5, .testdf = 2 }).power(200));
    try close(0.804, (Custom{ .dist = .t, .primnc = 0.2, .modeldf = 2 }).power(200));
    try close(0.880, (Custom{ .dist = .t, .primnc = 0.2, .modeldf = 2, .sides = .one }).power(200));
    // Inverse N: 263 is the smallest total reaching 0.9 (chi-square and the
    // normal two-sided case coincide); F needs 320.
    const chi: Custom = .{ .dist = .chisquare, .primnc = 0.04 };
    try t.expect(chi.power(263) >= 0.9 and chi.power(262) < 0.9);
    const norm: Custom = .{ .dist = .normal, .primnc = 0.2 };
    try t.expectApproxEqAbs(chi.power(263), norm.power(263), 1e-9);
    const fd: Custom = .{ .dist = .f, .primnc = 0.04, .modeldf = 5, .testdf = 2 };
    try t.expect(fd.power(320) >= 0.9 and fd.power(319) < 0.9);
    // Independent: normal two-sided = sum of the one-sided tails at alpha/2;
    // a zero noncentrality rejects with probability alpha.
    const up: Custom = .{ .dist = .normal, .primnc = 0.15, .sides = .upper, .alpha = 0.025 };
    var low = up;
    low.sides = .lower;
    const both: Custom = .{ .dist = .normal, .primnc = 0.15 };
    try t.expectApproxEqAbs(both.power(80), up.power(80) + low.power(80), 1e-9);
    try t.expectApproxEqAbs(@as(f64, 0.05), (Custom{ .dist = .normal, .primnc = 0, .sides = .upper }).power(50), 1e-9);
}

test "STAT-POWER-011 COXREG Hsieh-Lavori kernel against SAS 9.4 values and the closed-form inverse" {
    const t = std.testing;
    // SAS 9.4 batched run (2026-11-29): 0.846 / 0.986 at N 80, EVENTPROB 0.8.
    const d: Cox = .{ .hr = 1.4, .rsquare = 0.15, .sigma = 1.2 };
    try t.expect(@abs(d.power(64) - 0.846) < 0.0005);
    try t.expect(@abs((Cox{ .hr = 1.6, .rsquare = 0.15, .sigma = 1.2 }).power(64) - 0.986) < 0.0005);
    try t.expect(@abs((Cox{ .hr = 1.4, .sigma = 1.2 }).power(50) - 0.815) < 0.0005);
    // One-sided closed form (S154 p.7859): N = (z_power + z_{1-a})^2 /
    // (pe (1-R^2) sigma^2 log(hr)^2) = 97.19 for hr 0.7, sigma 1, pe 0.5,
    // power 0.8: SAS 9.4 solves N 98 with actual power 0.803.
    const one: Cox = .{ .sides = .one, .hr = 0.7, .sigma = 1 };
    const z = quantile(0.8) + quantile(0.95);
    const n = z * z / (0.5 * @log(0.7) * @log(0.7));
    try t.expectApproxEqAbs(@as(f64, 0.8), one.power(n * 0.5), 1e-9);
    try t.expect(@ceil(n) == 98 and @abs(one.power(49) - 0.803) < 0.0005);
    // A unit hazard ratio rejects with probability alpha.
    try t.expectApproxEqAbs(@as(f64, 0.05), (Cox{ .hr = 1, .sigma = 2 }).power(30), 1e-9);
}
