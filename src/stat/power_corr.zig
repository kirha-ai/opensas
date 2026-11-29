//! PROC POWER MULTREG (Type III F test, S154 physical pp.7763-7768 and
//! 7853-7854) and ONECORR DIST=FISHERZ (S154 physical pp.7768-7772 and
//! 7855): forward power and inverse NTOTAL.
//! MULTREG MODEL=RANDOM: exact power P(R^2 >= c) with R^2 the sample partial
//! multiple correlation, whose law (Johnson-Kotz-Balakrishnan ch.32) is the
//! negative-binomial mixture of Beta(p1/2 + k, df2/2) with weights
//! Gamma(a+k)/(Gamma(a) k!) rho2^k (1-rho2)^a, a = (df2 + p1)/2;
//! c = p1 F/(p1 F + df2), F the F(p1, df2) critical value, df2 = N-1-p
//! (N-p with NOINT). MODEL=FIXED: noncentral F with lambda = N rho2/(1-rho2).
//! ONECORR Fisher z: the normal approximation of S154 p.7855 (Stuart-Ord
//! bias and variance terms); Actual Alpha is the same formula at the null,
//! printed to four decimals with trailing zeros dropped (SAS 9.4 0.0457).
//! A scenario list may vary POWER= or NTOTAL= (one dimension, Index table).
//! ONECORR DIST=T (S154 p.7856, STAT-POWER-012): see TCorr.
//! ponytail: RSQUARE*=, NOINT, NREDUCEDPREDICTORS=, OUTPUTORDER=,
//! NFRACTIONAL, lists in other options or in several options and scenarios
//! below the minimum N (SAS Invalid input rows, STAT-POWER-016) stay loud
//! gaps (ONESAMPLEFREQ lives in power_onefreq.zig).
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const lex = @import("../lexer.zig");
const f = @import("../functions.zig");
const lists = @import("power_lists.zig");
const anova = @import("power_anova.zig");
const render = @import("power_render.zig");
const eq = std.ascii.eqlIgnoreCase;

pub const Kind = enum { multreg, onecorr };
pub const Sides = enum { two, one, upper, lower };

/// MULTREG design: p full predictors, p1 tested, partial correlation rho.
pub const Multreg = struct {
    random: bool = true,
    intercept: bool = true,
    p: f64,
    p1: f64,
    rho: f64,
    alpha: f64 = 0.05,
    pub fn minimum(d: Multreg) f64 {
        if (!d.random) return d.p + (if (d.intercept) @as(f64, 2) else 1);
        const base: f64 = if (d.intercept) 2 else 1;
        return d.p + base + (if (d.p1 == 1) @as(f64, 1) else 0);
    }
    pub fn power(d: Multreg, n: f64) f64 {
        const df2 = n - d.p - (if (d.intercept) @as(f64, 1) else 0);
        if (!(df2 > 0)) return std.math.nan(f64);
        const rho2 = d.rho * d.rho;
        if (!d.random) return anova.upperF(d.p1, df2, n * rho2 / (1 - rho2), d.alpha);
        const critical = f.bisectCdf(.f, 1 - d.alpha, d.p1, df2, 0, 1e7);
        const z = df2 / (df2 + d.p1 * critical); // 1 - c
        if (rho2 == 0) return f.betaI(z, df2 / 2, d.p1 / 2);
        const a = (df2 + d.p1) / 2;
        var total: f64 = 0;
        var mass: f64 = 0;
        var k: f64 = 0;
        const mode = a * rho2 / (1 - rho2);
        while (k < 1e6) : (k += 1) {
            const w = @exp(f.lgammaOf(a + k) - f.lgammaOf(a) - f.lgammaOf(k + 1) + k * @log(rho2) + a * std.math.log1p(-rho2));
            total += w * f.betaI(z, df2 / 2, d.p1 / 2 + k);
            mass += w;
            if (k > mode and 1 - mass < 1e-15) break;
            if (k > mode and w < 1e-18) break;
        }
        return @min(1, total);
    }
};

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

/// ONECORR Fisher z design (S154 physical p.7855).
pub const Fisher = struct {
    sides: Sides = .two,
    rho0: f64 = 0,
    alpha: f64 = 0.05,
    pstar: f64 = 0,
    rho: f64,
    pub fn minimum(d: Fisher) f64 {
        return d.pstar + 4;
    }
    fn at(d: Fisher, n: f64, rho: f64) f64 {
        const m = n - 1 - d.pstar;
        const r2 = rho * rho;
        const z0 = 0.5 * @log((1 + d.rho0) / (1 - d.rho0)) + d.rho0 / (2 * m);
        const delta = @sqrt(n - 3 - d.pstar) * (0.5 * @log((1 + rho) / (1 - rho)) + rho / (2 * m) * (1 + (5 + r2) / (4 * m) + (11 + 2 * r2 + 3 * r2 * r2) / (8 * m * m)) - z0);
        const nu = (n - 3 - d.pstar) / m * (1 + (4 - r2) / (2 * m) + (22 - 6 * r2 - 3 * r2 * r2) / (6 * m * m));
        const sd = @sqrt(nu);
        const side: Sides = if (d.sides == .one) (if (d.rho >= d.rho0) .upper else .lower) else d.sides;
        return switch (side) {
            .upper => phi((delta - quantile(1 - d.alpha)) / sd),
            .lower => phi((-delta - quantile(1 - d.alpha)) / sd),
            else => phi((delta - quantile(1 - d.alpha / 2)) / sd) + phi((-delta - quantile(1 - d.alpha / 2)) / sd),
        };
    }
    pub fn power(d: Fisher, n: f64) f64 {
        if (!(n - 3 - d.pstar > 0)) return std.math.nan(f64);
        return d.at(n, d.rho);
    }
    pub fn actualAlpha(d: Fisher, n: f64) f64 {
        return d.at(n, d.rho0);
    }
};

/// ONECORR DIST=T exact power (S154 physical p.7856). Two-sided: MULTREG
/// with an intercept, p = pstar + 1, p1 = 1. One-sided fixed X: noncentral
/// t(N-2-pstar, N^1/2 rho/(1-rho^2)^1/2). One-sided random X: given the
/// predictors the statistic is noncentral t with delta = rho/(1-rho^2)^1/2
/// W^1/2, W ~ chi-square(N-1-pstar) the residual predictor sum of squares
/// over its variance; the power is that conditional power averaged over W.
pub const TCorr = struct {
    random: bool = true,
    sides: Sides = .two,
    alpha: f64 = 0.05,
    pstar: f64 = 0,
    rho: f64,
    pub fn minimum(d: TCorr) f64 {
        return d.reg().minimum();
    }
    fn reg(d: TCorr) Multreg {
        return .{ .random = d.random, .p = d.pstar + 1, .p1 = 1, .rho = d.rho, .alpha = d.alpha };
    }
    fn conditional(upper: bool, c: f64, df: f64, delta: f64) f64 {
        return if (upper) 1 - f.noncentralTCdf(c, df, delta) else f.noncentralTCdf(-c, df, delta);
    }
    pub fn power(d: TCorr, n: f64) f64 {
        const df = n - 2 - d.pstar;
        if (!(df > 0)) return std.math.nan(f64);
        if (d.sides == .two) return d.reg().power(n);
        const upper = if (d.sides == .one) d.rho >= 0 else d.sides == .upper;
        const c = f.bisectCdf(.t, 1 - d.alpha, df, 0, 0, 1e4);
        const k = d.rho / @sqrt(1 - d.rho * d.rho);
        if (!d.random) return conditional(upper, c, df, @sqrt(n) * k);
        // E over W = U^2 (U = chi with nu df, smooth density), Simpson rule.
        const nu = n - 1 - d.pstar;
        const top = @sqrt(nu + 40 * @sqrt(2 * nu) + 60);
        const panels: usize = 600;
        const h = top / @as(f64, @floatFromInt(panels));
        const lnorm = (1 - nu / 2) * @log(2.0) - f.lgammaOf(nu / 2);
        var total: f64 = 0;
        for (0..panels + 1) |j| {
            const u = h * @as(f64, @floatFromInt(j));
            const weight: f64 = if (j == 0 or j == panels) 1 else if (j % 2 == 1) 4 else 2;
            if (u == 0) continue;
            const dens = @exp(lnorm + (nu - 1) * @log(u) - u * u / 2);
            total += weight * dens * conditional(upper, c, df, k * u);
        }
        return @min(1, total * h / 3);
    }
};

const Statement = struct {
    kind: Kind,
    dist_t: bool = false,
    line: usize,
    random: ?bool = null,
    p: ?f64 = null,
    p1: ?f64 = null,
    rho: ?f64 = null,
    alpha: ?f64 = null,
    sides: ?Sides = null,
    sides_text: []const u8 = "",
    rho0: ?f64 = null,
    pstar: ?f64 = null,
    ntotal: ?[]const ?f64 = null,
    power: ?[]const ?f64 = null,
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
fn scalar(cx: proc.ProcCtx, t: []const lex.Token, i: *usize, line: usize) diag.Error!f64 {
    const values = try lists.numbers(cx, t, i);
    if (values.len != 1) return gap(cx, line, "MULTREG/ONECORR scenario lists outside POWER= and NTOTAL=");
    return values[0] orelse invalid(cx, line, "MULTREG/ONECORR solves only for POWER or NTOTAL (this option must be nonmissing)");
}
fn whole(cx: proc.ProcCtx, line: usize, x: f64) diag.Error!f64 {
    if (@floor(x) != x or x < 0) return invalid(cx, line, "numbers of predictors or partialled variables must be nonnegative integers");
    return x;
}

/// Parses MULTREG or ONECORR at `i.*` through its semicolon and appends the listing.
pub fn statement(cx: proc.ProcCtx, out: *std.ArrayList(u8), t: []const lex.Token, i: *usize, plotonly: bool) diag.Error!void {
    var s: Statement = .{ .kind = if (eq(t[i.*].text, "multreg")) .multreg else .onecorr, .line = t[i.*].line };
    i.* += 1;
    while (i.* < t.len and !at(t, i.*, .semicolon) and !at(t, i.*, .eof)) {
        if (!at(t, i.*, .name)) {
            if (at(t, i.*, .comma)) return gap(cx, t[i.*].line, "comma-separated scenario lists");
            return invalid(cx, t[i.*].line, "unexpected token in the analysis statement");
        }
        const name = t[i.*].text;
        const line = t[i.*].line;
        i.* += 1;
        if (eq(name, "nfractional") or eq(name, "nfrac")) return gap(cx, line, "MULTREG/ONECORR NFRACTIONAL");
        if (eq(name, "noint")) {
            if (s.kind == .onecorr) return invalid(cx, line, "NOINT is not a ONECORR option");
            return gap(cx, line, "MULTREG NOINT");
        }
        if (!at(t, i.*, .eq)) return invalid(cx, line, "expected option=value");
        i.* += 1;
        if (eq(name, "test")) {
            const c = try lists.keywords(cx, t, i);
            if (c.len != 1) return gap(cx, line, "several TEST= analyses");
            const want: []const u8 = if (s.kind == .multreg) "type3" else "pearson";
            if (!eq(c[0], want)) return invalid(cx, line, "invalid TEST= value");
        } else if (eq(name, "model")) {
            const c = try lists.keywords(cx, t, i);
            if (c.len != 1) return gap(cx, line, "MODEL= scenario lists");
            if (eq(c[0], "random") or eq(c[0], "unconditional")) s.random = true else if (eq(c[0], "fixed") or eq(c[0], "conditional")) s.random = false else return invalid(cx, line, "MODEL= must be FIXED or RANDOM");
        } else if (eq(name, "alpha")) {
            s.alpha = try scalar(cx, t, i, line);
        } else if (eq(name, "ntotal")) {
            s.ntotal = try lists.numbers(cx, t, i);
        } else if (eq(name, "power")) {
            s.power = try lists.numbers(cx, t, i);
        } else if (s.kind == .multreg and (eq(name, "nfullpredictors") or eq(name, "nfullpred"))) {
            s.p = try whole(cx, line, try scalar(cx, t, i, line));
        } else if (s.kind == .multreg and (eq(name, "ntestpredictors") or eq(name, "ntestpred"))) {
            s.p1 = try whole(cx, line, try scalar(cx, t, i, line));
        } else if (s.kind == .multreg and (eq(name, "partialcorr") or eq(name, "pcorr"))) {
            s.rho = try scalar(cx, t, i, line);
        } else if (s.kind == .multreg and (eq(name, "nreducedpredictors") or eq(name, "nreducedpred") or eq(name, "nredpred"))) {
            return gap(cx, line, "MULTREG NREDUCEDPREDICTORS=");
        } else if (s.kind == .multreg and (eq(name, "rsquarefull") or eq(name, "rsqfull") or eq(name, "rsquarediff") or eq(name, "rsqdiff") or eq(name, "rsquarereduced") or eq(name, "rsqreduced") or eq(name, "rsqred"))) {
            return gap(cx, line, "MULTREG R-square effect options");
        } else if (s.kind == .onecorr and eq(name, "dist")) {
            const c = try lists.keywords(cx, t, i);
            if (c.len != 1) return gap(cx, line, "DIST= lists");
            if (eq(c[0], "t")) s.dist_t = true else if (eq(c[0], "fisherz")) s.dist_t = false else return invalid(cx, line, "DIST= must be FISHERZ or T");
        } else if (s.kind == .onecorr and eq(name, "corr")) {
            s.rho = try scalar(cx, t, i, line);
        } else if (s.kind == .onecorr and (eq(name, "nullcorr") or eq(name, "nullc"))) {
            s.rho0 = try scalar(cx, t, i, line);
        } else if (s.kind == .onecorr and (eq(name, "npartialvars") or eq(name, "npvars"))) {
            s.pstar = try whole(cx, line, try scalar(cx, t, i, line));
        } else if (s.kind == .onecorr and eq(name, "sides")) {
            const c = try lists.keywords(cx, t, i);
            if (c.len != 1) return gap(cx, line, "SIDES= scenario lists");
            s.sides = if (eq(c[0], "2")) .two else if (eq(c[0], "1")) .one else if (eq(c[0], "u")) .upper else if (eq(c[0], "l")) .lower else return invalid(cx, line, "invalid SIDES value");
            s.sides_text = if (eq(c[0], "u")) "U" else if (eq(c[0], "l")) "L" else c[0];
        } else if (eq(name, "outputorder")) {
            return gap(cx, line, "OUTPUTORDER=");
        } else return invalid(cx, line, "unknown MULTREG/ONECORR option");
    }
    if (!at(t, i.*, .semicolon)) return invalid(cx, s.line, "missing statement semicolon");
    i.* += 1;
    const text = try evaluate(cx, s);
    if (!plotonly) try out.appendSlice(cx.arena, text);
}

fn field(a: std.mem.Allocator, out: *std.ArrayList(u8), label: []const u8, value: f64) !void {
    try out.appendSlice(a, try std.fmt.allocPrint(a, "{s} {d}\n", .{ label, value }));
}

pub fn evaluate(cx: proc.ProcCtx, s: Statement) diag.Error![]const u8 {
    const a = cx.arena;
    const ntotal = s.ntotal orelse return invalid(cx, s.line, "NTOTAL= is required");
    const powers = s.power orelse return invalid(cx, s.line, "POWER= is required");
    const rho = s.rho orelse return invalid(cx, s.line, "MULTREG requires PARTIALCORR= and ONECORR requires CORR=");
    const solving = ntotal.len == 1 and ntotal[0] == null;
    if (solving == (powers.len == 1 and powers[0] == null)) return invalid(cx, s.line, "exactly one of POWER= and NTOTAL= must be missing");
    if (ntotal.len > 1 and powers.len > 1) return gap(cx, s.line, "MULTREG/ONECORR scenario lists in several options");
    for (ntotal) |v| if (!solving and v == null) return invalid(cx, s.line, "NTOTAL= values must be nonmissing");
    for (powers) |v| if (solving and v == null) return invalid(cx, s.line, "POWER= values must be nonmissing");
    const alpha = s.alpha orelse 0.05;
    if (!(alpha > 0 and alpha < 1)) return invalid(cx, s.line, "ALPHA must lie strictly between zero and one");
    if (!(rho > -1 and rho < 1)) return invalid(cx, s.line, "the correlation must lie strictly between -1 and 1");

    if (s.kind == .onecorr and s.random != null and !s.dist_t) return invalid(cx, s.line, "MODEL= can be used only with DIST=T");
    if (s.kind == .onecorr and s.dist_t and s.rho0 != null) return invalid(cx, s.line, "The NULLCORR option is invalid for TEST=PEARSON and DIST=T");
    var mr: Multreg = undefined;
    var fz: Fisher = undefined;
    var tc: TCorr = undefined;
    var minimum: f64 = undefined;
    if (s.kind == .multreg) {
        const p = s.p orelse return invalid(cx, s.line, "MULTREG requires NFULLPREDICTORS= and NTESTPREDICTORS=");
        const p1 = s.p1 orelse return invalid(cx, s.line, "MULTREG requires NFULLPREDICTORS= and NTESTPREDICTORS=");
        if (!(p1 >= 1 and p1 <= p)) return invalid(cx, s.line, "NTESTPREDICTORS must lie between 1 and NFULLPREDICTORS");
        mr = .{ .random = s.random orelse true, .p = p, .p1 = p1, .rho = rho, .alpha = alpha };
        minimum = mr.minimum();
    } else {
        const rho0 = s.rho0 orelse 0;
        if (!(rho0 > -1 and rho0 < 1)) return invalid(cx, s.line, "NULLCORR must lie strictly between -1 and 1");
        fz = .{ .sides = s.sides orelse .two, .rho0 = rho0, .alpha = alpha, .pstar = s.pstar orelse 0, .rho = rho };
        minimum = fz.minimum();
        if (s.dist_t) {
            tc = .{ .random = s.random orelse true, .sides = fz.sides, .alpha = alpha, .pstar = fz.pstar, .rho = rho };
            minimum = tc.minimum();
        }
    }
    const Row = struct { n: f64, power: f64, nominal: f64 = 0, actual_alpha: f64 = 0 };
    var rows: std.ArrayList(Row) = .empty;
    const count = if (solving) powers.len else ntotal.len;
    for (0..count) |j| {
        var row: Row = undefined;
        if (!solving) {
            const n = ntotal[j].?;
            if (@floor(n) != n) return gap(cx, s.line, "a fractional NTOTAL (sample-size adjustment, STAT-POWER-010)");
            if (n < minimum) return gap(cx, s.line, "a total below the minimum sample size (SAS prints Error = Invalid input)");
            row = .{ .n = n, .power = if (s.kind == .multreg) mr.power(n) else if (s.dist_t) tc.power(n) else fz.power(n) };
        } else {
            const target = powers[j].?;
            if (!(target > 0 and target < 1)) return gap(cx, s.line, "a target power of 0 or 1 (SAS prints Error = Invalid input)");
            const away = s.kind == .onecorr and ((fz.sides == .upper and rho <= fz.rho0) or (fz.sides == .lower and rho >= fz.rho0));
            if (rho == (if (s.kind == .onecorr) fz.rho0 else 0) or away) return gap(cx, s.line, "an unsolvable sample-size scenario (SAS prints Error = Invalid input)");
            const ctx = .{ .kind = s.kind, .mr = mr, .fz = fz, .t = s.dist_t, .tc = tc };
            const pw = struct {
                fn of(c: @TypeOf(ctx), n: f64) f64 {
                    return if (c.kind == .multreg) c.mr.power(n) else if (c.t) c.tc.power(n) else c.fz.power(n);
                }
            }.of;
            if (pw(ctx, minimum) >= target) return gap(cx, s.line, "a sample-size solution at the minimum design (search bound)");
            // Smallest whole N meeting the target: doubling, then bisection
            // on integers (power increases with N away from the null).
            var lo = minimum;
            var hi = minimum * 2;
            while (pw(ctx, hi) < target) {
                lo = hi;
                hi *= 2;
                if (hi > 1e8) return gap(cx, s.line, "a sample-size solution beyond the search bound");
            }
            while (hi - lo > 1) {
                const mid = @floor((lo + hi) / 2);
                if (pw(ctx, mid) >= target) hi = mid else lo = mid;
            }
            row = .{ .n = hi, .power = pw(ctx, hi), .nominal = target };
        }
        if (s.kind == .onecorr and !s.dist_t) row.actual_alpha = fz.actualAlpha(row.n);
        if (!std.math.isFinite(row.power)) return gap(cx, s.line, "a power outside the implemented numerical domain");
        try rows.append(a, row);
    }

    // SAS 9.4 (2026-11-29 run): a forward one-sided scenario against its
    // effect prints the power plus this WARNING (rc 1).
    if (!solving and s.kind == .onecorr and ((fz.sides == .upper and rho < fz.rho0) or (fz.sides == .lower and rho > fz.rho0)))
        try cx.diags.warnStatus(s.line, "The effect is in the opposite direction from the alternative hypothesis in one of the scenarios in the output table.", .{});
    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(a, "The POWER Procedure\n");
    const list = count > 1;
    if (s.kind == .multreg) {
        try out.appendSlice(a, "Type III F Test in Multiple Regression\n\nFixed Scenario Elements\n\nMethod Exact\n");
        // Internal order (S154 p.7765): MODEL, NFULL, NTEST, ALPHA, PCORR,
        // NTOTAL, POWER; supplied parameters before defaults.
        for ([_]bool{ true, false }) |pass| {
            if ((s.random != null) == pass) try out.appendSlice(a, if (mr.random) "Model Random X\n" else "Model Fixed X\n");
            if (pass) {
                try field(a, &out, "Number of Predictors in Full Model", mr.p);
                try field(a, &out, "Number of Test Predictors", mr.p1);
            }
            if ((s.alpha != null) == pass) try field(a, &out, "Alpha", alpha);
            if (pass) {
                try field(a, &out, "Partial Correlation", rho);
                if (!solving and !list) try field(a, &out, "Total Sample Size", ntotal[0].?);
                if (solving and !list) try field(a, &out, "Nominal Power", powers[0].?);
            }
        }
    } else if (s.dist_t) {
        try out.appendSlice(a, "t Test for Pearson Correlation\n\nFixed Scenario Elements\n\nDistribution t transformation of r\nMethod Exact\n");
        // Internal order (SAS 9.4 2026-11-29 run): MODEL, SIDES, ALPHA,
        // NPVARS, CORR, NTOTAL, POWER; supplied parameters before defaults.
        for ([_]bool{ true, false }) |pass| {
            if ((s.random != null) == pass) try out.appendSlice(a, if (tc.random) "Model Random X\n" else "Model Fixed X\n");
            if ((s.sides != null) == pass) try out.appendSlice(a, try std.fmt.allocPrint(a, "Number of Sides {s}\n", .{if (s.sides != null) s.sides_text else "2"}));
            if ((s.alpha != null) == pass) try field(a, &out, "Alpha", alpha);
            if ((s.pstar != null) == pass) try field(a, &out, "Number of Variables Partialled Out", tc.pstar);
            if (pass) {
                try field(a, &out, "Correlation", rho);
                if (!solving and !list) try field(a, &out, "Total Sample Size", ntotal[0].?);
                if (solving and !list) try field(a, &out, "Nominal Power", powers[0].?);
            }
        }
    } else {
        try out.appendSlice(a, "Fisher's z Test for Pearson Correlation\n\nFixed Scenario Elements\n\nDistribution Fisher's z transformation of r\nMethod Normal approximation\n");
        // Internal order (S154 p.7770): SIDES, NULLCORR, ALPHA, NPVARS, CORR,
        // NTOTAL, POWER; supplied parameters before defaults.
        for ([_]bool{ true, false }) |pass| {
            if ((s.sides != null) == pass) try out.appendSlice(a, try std.fmt.allocPrint(a, "Number of Sides {s}\n", .{if (s.sides != null) s.sides_text else "2"}));
            if ((s.rho0 != null) == pass) try field(a, &out, "Null Correlation", fz.rho0);
            if ((s.alpha != null) == pass) try field(a, &out, "Nominal Alpha", alpha);
            if ((s.pstar != null) == pass) try field(a, &out, "Number of Variables Partialled Out", fz.pstar);
            if (pass) {
                try field(a, &out, "Correlation", rho);
                if (!solving and !list) try field(a, &out, "Total Sample Size", ntotal[0].?);
                if (solving and !list) try field(a, &out, "Nominal Power", powers[0].?);
            }
        }
    }
    try out.appendSlice(a, "\n");
    // Column headers: two-word labels split over two lines, one-word labels
    // on the second line (token order of the SAS 9.4 listing).
    var top: std.ArrayList(u8) = .empty;
    var bottom: std.ArrayList(u8) = .empty;
    const Head = struct { one: []const u8, two: []const u8 };
    var heads: std.ArrayList(Head) = .empty;
    if (list) try heads.append(a, .{ .one = "", .two = "Index" });
    if (list and solving) try heads.append(a, .{ .one = "Nominal", .two = "Power" });
    if (list and !solving) try heads.append(a, .{ .one = "N", .two = "Total" });
    if (s.kind == .onecorr and !s.dist_t) try heads.append(a, .{ .one = "Actual", .two = "Alpha" });
    try heads.append(a, if (solving) .{ .one = "Actual", .two = "Power" } else .{ .one = "", .two = "Power" });
    if (solving) try heads.append(a, .{ .one = "N", .two = "Total" });
    for (heads.items) |h| {
        if (h.one.len > 0) try top.appendSlice(a, try std.fmt.allocPrint(a, "{s}{s}", .{ if (top.items.len > 0) " " else "", h.one }));
        try bottom.appendSlice(a, try std.fmt.allocPrint(a, "{s}{s}", .{ if (bottom.items.len > 0) " " else "", h.two }));
    }
    try out.appendSlice(a, if (solving) "Computed N Total\n\n" else "Computed Power\n\n");
    if (top.items.len > 0) try out.appendSlice(a, try std.fmt.allocPrint(a, "{s}\n", .{top.items}));
    try out.appendSlice(a, try std.fmt.allocPrint(a, "{s}\n\n", .{bottom.items}));
    for (rows.items, 1..) |r, j| {
        var line: std.ArrayList(u8) = .empty;
        if (list) try line.appendSlice(a, try std.fmt.allocPrint(a, "{d} ", .{j}));
        if (list and solving) try line.appendSlice(a, try std.fmt.allocPrint(a, "{d} ", .{r.nominal}));
        if (list and !solving) try line.appendSlice(a, try std.fmt.allocPrint(a, "{d} ", .{r.n}));
        if (s.kind == .onecorr and !s.dist_t) try line.appendSlice(a, try std.fmt.allocPrint(a, "{d} ", .{@round(r.actual_alpha * 10000) / 10000}));
        try line.appendSlice(a, try render.probability(a, r.power));
        if (solving) try line.appendSlice(a, try std.fmt.allocPrint(a, " {d}", .{r.n}));
        try out.appendSlice(a, try std.fmt.allocPrint(a, "{s}\n", .{line.items}));
    }
    try out.appendSlice(a, "\n");
    return out.items;
}

test "STAT-POWER-004 MULTREG and ONECORR kernels against SAS 9.4 values and null identities" {
    const t = std.testing;
    // S154 Example 96.5 (SAS 9.4 reference listing): random X, 7 predictors,
    // 1 tested, partial correlation 0.35, N 100 -> 0.939.
    const ex: Multreg = .{ .p = 7, .p1 = 1, .rho = 0.35 };
    try t.expect(@abs(ex.power(100) - 0.939) < 0.0005);
    // A zero partial correlation rejects with probability alpha, random or fixed.
    for ([_]bool{ true, false }) |random| {
        const flat: Multreg = .{ .random = random, .p = 5, .p1 = 2, .rho = 0 };
        try t.expectApproxEqAbs(@as(f64, 0.05), flat.power(40), 1e-9);
    }
    // Fixed X: noncentral F with lambda = N rho^2/(1-rho^2) (S154 p.7854).
    const fixed: Multreg = .{ .random = false, .p = 3, .p1 = 1, .rho = 0.3 };
    try t.expectApproxEqAbs(anova.upperF(1, 46, 50 * 0.09 / 0.91, 0.05), fixed.power(50), 1e-12);
    // Example 96.5 Fisher z (SAS 9.4 reference): 0.466 at N 100; the actual
    // alpha at the null is 0.05 to three decimals; N 280 / 417 are the
    // smallest totals reaching 0.85 / 0.95.
    const fz: Fisher = .{ .sides = .one, .rho0 = 0.2, .pstar = 6, .rho = 0.35 };
    try t.expect(@abs(fz.power(100) - 0.466) < 0.0005);
    try t.expect(@abs(fz.actualAlpha(100) - 0.05) < 0.0005);
    try t.expect(fz.power(280) >= 0.85 and fz.power(279) < 0.85);
    try t.expect(fz.power(417) >= 0.95 and fz.power(416) < 0.95);
    // Two-sided tails: upper + lower at alpha/2 equals two-sided at alpha.
    var up: Fisher = .{ .sides = .upper, .alpha = 0.025, .rho = 0.3 };
    var low = up;
    low.sides = .lower;
    const two: Fisher = .{ .rho = 0.3 };
    try t.expectApproxEqAbs(two.power(60), up.power(60) + low.power(60), 1e-12);
}

test "STAT-POWER-004 random-X MULTREG matches the exact density of the sample correlation" {
    // Independent check: numerical integration of Hotelling's exact density of
    // r (bivariate normal, rho 0.5) over |r| > r_c, two-sided alpha 0.05:
    // N 4 0.0944998746, N 5 0.1311323733, N 6 0.1702419965 (Simpson, 2e4
    // panels; 1e-7 is the quadrature accuracy at N 5 and 6). SAS 9.4 prints 0.095 for the N 4 analogue (7 predictors, 1
    // tested, N 10): the true value lies 1.3e-8 below the 0.0945 tie.
    const d: Multreg = .{ .p = 1, .p1 = 1, .rho = 0.5 };
    try std.testing.expectApproxEqAbs(@as(f64, 0.0944998746), d.power(4), 2e-9);
    try std.testing.expectApproxEqAbs(@as(f64, 0.1311323733), d.power(5), 1e-7);
    try std.testing.expectApproxEqAbs(@as(f64, 0.1702419965), d.power(6), 1e-7);
    const shifted: Multreg = .{ .p = 7, .p1 = 1, .rho = 0.5 };
    try std.testing.expectApproxEqAbs(d.power(4), shifted.power(10), 1e-12);
}

test "STAT-POWER-012 ONECORR DIST=T one-sided powers against SAS 9.4 and the two-sided exact law" {
    const t = std.testing;
    // SAS 9.4 (2026-11-29 batched run): fixed X upper, corr 0.3, N 60 ->
    // 0.777; random X SIDES=1 -> 0.763; random two-sided, 4 partialled,
    // corr 0.45, N 40 -> 0.807.
    const fixed: TCorr = .{ .random = false, .sides = .upper, .rho = 0.3 };
    try t.expect(@abs(fixed.power(60) - 0.777) < 0.0005);
    const random: TCorr = .{ .sides = .one, .rho = 0.3 };
    try t.expect(@abs(random.power(60) - 0.763) < 0.0005);
    const two: TCorr = .{ .pstar = 4, .rho = 0.45 };
    try t.expect(@abs(two.power(40) - 0.807) < 0.0005);
    // Independent identity: the averaged one-sided tails at alpha/2 add up to
    // the exact two-sided (Hotelling r^2 mixture) power.
    for ([_]f64{ 0.2, 0.5 }) |rho| {
        const up: TCorr = .{ .sides = .upper, .alpha = 0.025, .pstar = 2, .rho = rho };
        var low = up;
        low.sides = .lower;
        const both: TCorr = .{ .pstar = 2, .rho = rho };
        try t.expectApproxEqAbs(both.power(30), up.power(30) + low.power(30), 2e-6);
    }
    // Zero correlation rejects with probability alpha.
    const flat: TCorr = .{ .sides = .upper, .rho = 0 };
    try t.expectApproxEqAbs(@as(f64, 0.05), flat.power(25), 1e-6);
}
