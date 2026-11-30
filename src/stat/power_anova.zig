//! PROC POWER ONEWAYANOVA (S154 physical pp.7786-7791): the overall F test
//! and the single-degree-of-freedom contrast test (two-sided F, one-sided t),
//! forward power and inverse NTOTAL/NPERGROUP, one scenario per statement.
//! Overall F: F(G-1, N-G, lambda), lambda = sum n_i (mu_i - mubar)^2 / sigma^2
//! with mubar the n-weighted mean. Contrast: delta = (sum c_i mu_i - c0) /
//! (sigma sqrt(sum c_i^2 / n_i)); two-sided uses F(1, N-G, delta^2), one-sided
//! the noncentral t(N-G, delta). Listing shapes from SAS 9.4 runs (2026-11-29).
//! ponytail: scenario lists (several values, several CONTRAST= sets), the
//! NFRACTIONAL NTOTAL table, OUTPUTORDER=, Invalid-input rows (STAT-POWER-016)
//! and nominal/actual total adjustment (STAT-POWER-010) stay loud gaps.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const lex = @import("../lexer.zig");
const f = @import("../functions.zig");
const lists = @import("power_lists.zig");
const solver = @import("power_solver.zig");
const render = @import("power_render.zig");
const eq = std.ascii.eqlIgnoreCase;

pub const Sides = enum { two, one, upper, lower };
pub const Size = enum { none, ntotal, npergroup, groupns };
pub const Statement = struct {
    line: usize = 0,
    contrast: bool = false,
    test_explicit: ?bool = null,
    coefficients: ?[]const f64 = null,
    sides: Sides = .two,
    sides_explicit: bool = false,
    null_value: f64 = 0,
    null_explicit: bool = false,
    alpha: f64 = 0.05,
    alpha_explicit: bool = false,
    means: ?[]const f64 = null,
    sigma: ?f64 = null,
    sigma_seen: bool = false,
    weights: ?[]const f64 = null,
    size: Size = .none,
    n: ?f64 = null,
    groupns: ?[]const f64 = null,
    power: ?f64 = null,
    power_seen: bool = false,
    nfractional: bool = false,
};
/// Design for one scenario: `fractions` sum to one; `n` is the total.
pub const Design = struct {
    contrast: bool,
    coefficients: []const f64 = &.{},
    sides: Sides = .two,
    null_value: f64 = 0,
    alpha: f64,
    means: []const f64,
    sigma: f64,
    fractions: []const f64,
    fn groups(d: Design) f64 {
        return @floatFromInt(d.means.len);
    }
    /// Contrast noncentrality delta at total n (sign carries direction).
    fn delta(d: Design, n: f64) f64 {
        var value: f64 = -d.null_value;
        var variance: f64 = 0;
        for (d.coefficients, d.means, d.fractions) |c, mu, w| {
            value += c * mu;
            variance += c * c / (n * w);
        }
        return value / (d.sigma * @sqrt(variance));
    }
    fn lambda(d: Design, n: f64) f64 {
        var mubar: f64 = 0;
        for (d.means, d.fractions) |mu, w| mubar += w * mu;
        var total: f64 = 0;
        for (d.means, d.fractions) |mu, w| total += n * w * (mu - mubar) * (mu - mubar);
        return total / (d.sigma * d.sigma);
    }
    pub fn power(d: Design, n: f64) f64 {
        const df2 = n - d.groups();
        if (!(df2 > 0) or !(d.sigma > 0) or !(d.alpha > 0 and d.alpha < 1)) return std.math.nan(f64);
        if (!d.contrast) return upperF(d.groups() - 1, df2, d.lambda(n), d.alpha);
        const dl = d.delta(n);
        const side: Sides = if (d.sides == .one) (if (dl >= 0) .upper else .lower) else d.sides;
        if (side == .two) return upperF(1, df2, dl * dl, d.alpha);
        const critical = f.bisectCdf(.t, 1 - d.alpha, df2, 0, -1e4, 1e4);
        if (side == .upper) return 1 - f.noncentralTCdf(critical, df2, dl);
        return f.noncentralTCdf(-critical, df2, dl);
    }
};
/// P(F' > F_{1-alpha}(df1, df2)) as the Poisson(lambda/2) mixture of
/// complemented incomplete beta terms I_z(df2/2, df1/2 + j), z =
/// df2/(df2 + df1 c); weights in logarithms, summed until the remaining mass
/// past the mode is below 1e-15.
pub fn upperF(df1: f64, df2: f64, nc: f64, alpha: f64) f64 {
    if (f.betaI(df2 / (df2 + df1 * 1e7), df2 / 2, df1 / 2) > alpha) return std.math.nan(f64);
    const critical = f.bisectCdf(.f, 1 - alpha, df1, df2, 0, 1e7);
    const z = df2 / (df2 + df1 * critical);
    if (nc == 0) return f.betaI(z, df2 / 2, df1 / 2);
    if (!std.math.isFinite(nc) or nc > 2e6) return std.math.nan(f64);
    const half = nc / 2;
    var total: f64 = 0;
    var mass: f64 = 0;
    var j: f64 = 0;
    while (j < 1e6) : (j += 1) {
        const w = @exp(-half + j * @log(half) - f.lgammaOf(j + 1));
        total += w * f.betaI(z, df2 / 2, df1 / 2 + j);
        mass += w;
        if (j > half and 1 - mass < 1e-15) break;
        if (j > half and w < 1e-18) break;
    }
    return @min(1, total);
}

fn at(t: []const lex.Token, i: usize, tag: lex.Tag) bool {
    return i < t.len and t[i].tag == tag;
}
fn invalid(cx: proc.ProcCtx, line: usize, comptime text: []const u8) diag.Error {
    return cx.diags.fail(error.ParseError, line, "PROC POWER: ONEWAYANOVA " ++ text, .{});
}
fn gap(cx: proc.ProcCtx, line: usize, comptime text: []const u8) diag.Error {
    return proc.failGap(cx.diags, line, "PROC POWER: ONEWAYANOVA " ++ text ++ " is not implemented", .{});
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
/// One grouped value set: `(a b c)` or the crossed form `a | b | c`.
fn grouped(cx: proc.ProcCtx, t: []const lex.Token, i: *usize, line: usize) diag.Error![]const f64 {
    var values: std.ArrayList(f64) = .empty;
    if (at(t, i.*, .lparen)) {
        i.* += 1;
        while (!at(t, i.*, .rparen)) {
            if (at(t, i.*, .comma)) i.* += 1;
            if (!at(t, i.*, .number) and !at(t, i.*, .minus) and !at(t, i.*, .plus) and !at(t, i.*, .dot)) return invalid(cx, line, "expected numbers in a parenthesized group");
            const v = try lists.numbers(cx, t, i);
            for (v) |x| try values.append(cx.arena, x orelse return invalid(cx, line, "group values must be nonmissing"));
            if (at(t, i.*, .comma)) i.* += 1;
        }
        i.* += 1;
        if (at(t, i.*, .lparen)) return gap(cx, line, "scenario lists (several parenthesized groups)");
    } else {
        while (true) {
            const v = try lists.numbers(cx, t, i);
            if (v.len != 1) return gap(cx, line, "scenario lists (several values in a crossed group)");
            try values.append(cx.arena, v[0] orelse return invalid(cx, line, "group values must be nonmissing"));
            if (!at(t, i.*, .pipe)) break;
            i.* += 1;
        }
    }
    if (values.items.len < 2) return invalid(cx, line, "needs at least two groups");
    return values.toOwnedSlice(cx.arena);
}

/// Parses the ONEWAYANOVA statement at `i.*` (the keyword) through its
/// semicolon, computes the one scenario and appends its listing.
pub fn statement(cx: proc.ProcCtx, out: *std.ArrayList(u8), t: []const lex.Token, i: *usize, plotonly: bool) diag.Error!void {
    var s: Statement = .{ .line = t[i.*].line };
    i.* += 1;
    while (i.* < t.len and !at(t, i.*, .semicolon) and !at(t, i.*, .eof)) {
        if (!at(t, i.*, .name)) {
            if (at(t, i.*, .comma)) return gap(cx, t[i.*].line, "comma-separated scenario lists");
            return invalid(cx, t[i.*].line, "unexpected token");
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
            if (choices.len != 1) return gap(cx, line, "several TEST= analyses");
            if (eq(choices[0], "contrast")) s.test_explicit = true else if (eq(choices[0], "overall")) s.test_explicit = false else return invalid(cx, line, "TEST= must be CONTRAST or OVERALL");
        } else if (eq(name, "contrast")) {
            if (s.coefficients != null) return gap(cx, line, "several CONTRAST= sets");
            if (!at(t, i.*, .lparen)) return invalid(cx, line, "CONTRAST= needs parenthesized coefficients");
            s.coefficients = try grouped(cx, t, i, line);
        } else if (eq(name, "sides")) {
            const choices = try lists.keywords(cx, t, i);
            if (choices.len != 1) return gap(cx, line, "scenario lists (several SIDES= values)");
            const c = choices[0];
            s.sides = if (eq(c, "2")) .two else if (eq(c, "1")) .one else if (eq(c, "u")) .upper else if (eq(c, "l")) .lower else return invalid(cx, line, "invalid SIDES value");
            s.sides_explicit = true;
        } else if (eq(name, "nullcontrast") or eq(name, "nullc")) {
            s.null_value = (try scalar(cx, t, i, line)) orelse return invalid(cx, line, "NULLCONTRAST must be nonmissing");
            s.null_explicit = true;
        } else if (eq(name, "alpha")) {
            s.alpha = (try scalar(cx, t, i, line)) orelse return invalid(cx, line, "solves only for POWER or the sample size (ALPHA= must be nonmissing)");
            s.alpha_explicit = true;
        } else if (eq(name, "groupmeans") or eq(name, "gmeans")) {
            if (s.means != null) return gap(cx, line, "scenario lists (repeated GROUPMEANS=)");
            s.means = try grouped(cx, t, i, line);
        } else if (eq(name, "stddev") or eq(name, "std")) {
            if (s.sigma_seen) return gap(cx, line, "scenario lists (repeated STDDEV=)");
            s.sigma = try scalar(cx, t, i, line);
            s.sigma_seen = true;
        } else if (eq(name, "groupweights") or eq(name, "gweights")) {
            if (s.weights != null) return gap(cx, line, "scenario lists (repeated GROUPWEIGHTS=)");
            s.weights = try grouped(cx, t, i, line);
        } else if (eq(name, "groupns") or eq(name, "gns")) {
            if (s.size != .none) return invalid(cx, line, "choose one of NPERGROUP=, NTOTAL= with GROUPWEIGHTS=, or GROUPNS=");
            s.groupns = try grouped(cx, t, i, line);
            s.size = .groupns;
        } else if (eq(name, "ntotal") or eq(name, "npergroup") or eq(name, "nperg")) {
            if (s.size != .none) return invalid(cx, line, "choose one of NPERGROUP=, NTOTAL= with GROUPWEIGHTS=, or GROUPNS=");
            s.n = try scalar(cx, t, i, line);
            s.size = if (eq(name, "ntotal")) .ntotal else .npergroup;
        } else if (eq(name, "power")) {
            if (s.power_seen) return gap(cx, line, "scenario lists (repeated POWER=)");
            s.power = try scalar(cx, t, i, line);
            s.power_seen = true;
        } else if (eq(name, "outputorder")) {
            return gap(cx, line, "OUTPUTORDER=");
        } else return invalid(cx, line, "unknown option");
    }
    if (!at(t, i.*, .semicolon)) return invalid(cx, s.line, "missing statement semicolon");
    i.* += 1;
    const text = try evaluate(cx, s);
    if (!plotonly) try out.appendSlice(cx.arena, text);
}

fn list(a: std.mem.Allocator, values: []const f64) ![]const u8 {
    var b: std.ArrayList(u8) = .empty;
    for (values, 0..) |v, j| try b.appendSlice(a, try std.fmt.allocPrint(a, "{s}{d}", .{ if (j == 0) "" else " ", v }));
    return b.items;
}
fn field(cx: proc.ProcCtx, out: *std.ArrayList(u8), label: []const u8, value: []const u8) !void {
    try out.appendSlice(cx.arena, try std.fmt.allocPrint(cx.arena, "{s} {s}\n", .{ label, value }));
}
fn integral(values: []const f64) bool {
    for (values) |v| if (@floor(v) != v) return false;
    return true;
}
fn gcd(a: f64, b: f64) f64 {
    var x = a;
    var y = b;
    while (y != 0) {
        const r = @mod(x, y);
        x = y;
        y = r;
    }
    return x;
}

/// Validates, computes and renders one scenario.
pub fn evaluate(cx: proc.ProcCtx, s: Statement) diag.Error![]const u8 {
    const a = cx.arena;
    const contrast = s.test_explicit orelse (s.coefficients != null);
    if (contrast and s.coefficients == null) return invalid(cx, s.line, "TEST=CONTRAST requires CONTRAST=");
    if (!contrast and s.coefficients != null) return invalid(cx, s.line, "CONTRAST= can be used only with TEST=CONTRAST");
    if (!contrast and (s.sides_explicit or s.null_explicit)) return invalid(cx, s.line, "SIDES= and NULLCONTRAST= can be used only with TEST=CONTRAST");
    const means = s.means orelse return invalid(cx, s.line, "GROUPMEANS= is required");
    const g = means.len;
    if (s.coefficients) |c| if (c.len != g) return invalid(cx, s.line, "CONTRAST= needs one coefficient per group mean");
    if (!s.sigma_seen or !s.power_seen or s.size == .none) return invalid(cx, s.line, "STDDEV=, POWER= and one sample-size option are required");
    if (s.weights != null and s.size != .ntotal) return invalid(cx, s.line, "GROUPWEIGHTS= can be used only with NTOTAL=");
    if (s.weights) |w| if (w.len != g) return invalid(cx, s.line, "GROUPWEIGHTS= needs one weight per group mean");
    if (s.groupns) |ns| if (ns.len != g) return invalid(cx, s.line, "GROUPNS= needs one size per group mean");
    // S154 Table 96.18: only power and sample size are result parameters.
    const sigma = s.sigma orelse return invalid(cx, s.line, "solves only for POWER or the sample size (STDDEV= must be nonmissing)");
    const solving_n = s.size != .groupns and s.n == null;
    if (solving_n == (s.power == null)) return invalid(cx, s.line, "exactly one of POWER= or the sample size must be missing");
    if (!(s.alpha > 0 and s.alpha < 1)) return invalid(cx, s.line, "ALPHA must lie strictly between zero and one");
    if (sigma < 0) return invalid(cx, s.line, "STDDEV must be positive");
    if (sigma == 0) return gap(cx, s.line, "a zero standard deviation scenario (SAS prints a degenerate row with a WARNING)");
    if (s.nfractional and !(s.size == .npergroup and solving_n)) return gap(cx, s.line, "NFRACTIONAL except when solving NPERGROUP");
    const gf: f64 = @floatFromInt(g);
    // Allocation fractions and the executable multiple of the total.
    const default_weights = try a.alloc(f64, g);
    @memset(default_weights, 1);
    const raw: []const f64 = s.groupns orelse s.weights orelse default_weights;
    var sum: f64 = 0;
    for (raw) |w| {
        if (!(w >= 0)) return invalid(cx, s.line, "group weights and sizes cannot be negative");
        if (w == 0) return gap(cx, s.line, "a zero group weight or size (SAS prints Error = Invalid input)");
        sum += w;
    }
    if (!integral(raw)) return invalid(cx, s.line, "group weights and sizes must be integers, unless the NFRACTIONAL option is used");
    var divisor: f64 = raw[0];
    for (raw[1..]) |w| divisor = gcd(divisor, w);
    const fractions = try a.alloc(f64, g);
    for (raw, fractions) |w, *fr| fr.* = w / sum;
    const d: Design = .{ .contrast = contrast, .coefficients = s.coefficients orelse &.{}, .sides = s.sides, .null_value = s.null_value, .alpha = s.alpha, .means = means, .sigma = sigma, .fractions = fractions };
    var power: f64 = undefined;
    var size: f64 = undefined;
    var fractional: f64 = 0;
    if (!solving_n) {
        const total: f64 = switch (s.size) {
            .groupns => sum,
            .npergroup => s.n.? * gf,
            else => s.n.?,
        };
        if (s.size == .npergroup and @floor(s.n.?) != s.n.?) return gap(cx, s.line, "a fractional NPERGROUP (sample-size adjustment, STAT-POWER-010)");
        if (s.size == .ntotal and (@floor(total) != total or @mod(total, sum / divisor) != 0)) return gap(cx, s.line, "NTOTAL allocation adjustment (nominal versus actual total sample size)");
        if (!(total > gf)) return gap(cx, s.line, "a scenario without error degrees of freedom (SAS prints Error = Invalid input)");
        power = d.power(total);
    } else {
        const target = s.power.?;
        if (!(target >= 0 and target <= 1)) return invalid(cx, s.line, "POWER must lie between zero and one");
        const effect = if (contrast) d.delta(1) else d.lambda(1);
        const away = contrast and ((s.sides == .upper and effect < 0) or (s.sides == .lower and effect > 0));
        if (target == 0 or target == 1 or effect == 0 or away) return gap(cx, s.line, "an unsolvable sample-size scenario (SAS prints Error = Invalid input)");
        const lower = gf + 0.9;
        var upper = 2 * gf;
        while (upper < 1e7 and !(d.power(upper) >= target)) upper *= 2;
        const root = solver.invert(d, Design.power, target, lower, upper, .{});
        if (root.status != .converged) return gap(cx, s.line, "a sample-size solution at the search bound");
        if (s.size == .npergroup) {
            fractional = root.x / gf;
            size = @ceil(fractional);
            power = d.power(size * gf);
        } else {
            const multiple = sum / divisor;
            size = multiple * @ceil(root.x / multiple);
            power = d.power(size);
        }
    }
    if (!std.math.isFinite(power)) return gap(cx, s.line, "a power outside the implemented numerical domain");

    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(a, "The POWER Procedure\n");
    try out.appendSlice(a, if (contrast) "Single DF Contrast in One-Way ANOVA\n" else "Overall F Test for One-Way ANOVA\n");
    try out.appendSlice(a, "\nFixed Scenario Elements\n\nMethod Exact\n");
    // Supplied parameters before defaults, each in internal order
    // (S154 OUTPUTORDER=INTERNAL list; SAS 9.4 runs C1-C15 of 2026-11-29).
    const Field = enum { contrast, sides, null_value, alpha, means, sigma, weights, ntotal, npergroup, groupns, power };
    for ([_]bool{ true, false }) |pass| for (std.enums.values(Field)) |item| {
        const supplied = switch (item) {
            .sides => s.sides_explicit,
            .null_value => s.null_explicit,
            .alpha => s.alpha_explicit,
            .weights => s.weights != null,
            else => true,
        };
        if (supplied != pass) continue;
        switch (item) {
            .contrast => if (contrast) try field(cx, &out, "Contrast Coefficients", try list(a, d.coefficients)),
            .sides => if (contrast) try field(cx, &out, "Number of Sides", switch (s.sides) {
                .two => "2",
                .one => "1",
                .upper => "U",
                .lower => "L",
            }),
            .null_value => if (contrast) try field(cx, &out, "Null Contrast Value", try std.fmt.allocPrint(a, "{d}", .{s.null_value})),
            .alpha => try field(cx, &out, "Alpha", try std.fmt.allocPrint(a, "{d}", .{s.alpha})),
            .means => try field(cx, &out, "Group Means", try list(a, means)),
            .sigma => try field(cx, &out, "Standard Deviation", try std.fmt.allocPrint(a, "{d}", .{sigma})),
            .weights => if (s.size == .ntotal) try field(cx, &out, "Group Weights", try list(a, raw)),
            .ntotal => if (s.size == .ntotal and !solving_n) try field(cx, &out, "Total Sample Size", try std.fmt.allocPrint(a, "{d}", .{s.n.?})),
            .npergroup => if (s.size == .npergroup and !solving_n) try field(cx, &out, "Sample Size per Group", try std.fmt.allocPrint(a, "{d}", .{s.n.?})),
            .groupns => if (s.size == .groupns) try field(cx, &out, "Group Sample Sizes", try list(a, raw)),
            .power => if (solving_n) try field(cx, &out, "Nominal Power", try std.fmt.allocPrint(a, "{d}", .{s.power.?})),
        }
    };
    try out.appendSlice(a, "\n");
    const p = try render.probability(a, power);
    if (!solving_n) {
        try out.appendSlice(a, try std.fmt.allocPrint(a, "Computed Power\n\nPower\n\n{s}\n\n", .{p}));
    } else if (s.size == .ntotal) {
        try out.appendSlice(a, try std.fmt.allocPrint(a, "Computed N Total\n\nActual N\nPower Total\n\n{s} {d}\n\n", .{ p, size }));
    } else if (s.nfractional) {
        try out.appendSlice(a, try std.fmt.allocPrint(a, "Computed Ceiling N per Group\n\nCeiling\nFractional Actual N per\nN per Group Power Group\n\n{d:.6} {s} {d}\n\n", .{ fractional, p, size }));
    } else {
        try out.appendSlice(a, try std.fmt.allocPrint(a, "Computed N per Group\n\nActual N per\nPower Group\n\n{s} {d}\n\n", .{ p, size }));
    }
    return out.items;
}

test "STAT-POWER-005 ONEWAYANOVA kernels agree with the independent two-sample engine and null/direction identities" {
    const t = std.testing;
    const means_engine = @import("power_means.zig");
    const half = [_]f64{ 0.5, 0.5 };
    // Two groups: the overall F and the (1 -1) two-sided contrast are the
    // pooled two-sample t test, computed by a separate kernel (SAS 0.910 at
    // N=100, difference 2, sigma 3: STAT-COMMON-018 reference).
    const two: means_engine.Design = .{ .difference = 2, .sigma = 3 };
    const overall: Design = .{ .contrast = false, .alpha = 0.05, .means = &.{ 0, 2 }, .sigma = 3, .fractions = &half };
    const c: Design = .{ .contrast = true, .coefficients = &.{ 1, -1 }, .alpha = 0.05, .means = &.{ 0, 2 }, .sigma = 3, .fractions = &half };
    try t.expectApproxEqAbs(two.power(100), overall.power(100), 1e-9);
    try t.expectApproxEqAbs(two.power(100), c.power(100), 1e-9);
    try t.expect(@abs(overall.power(100) - 0.910) < 0.0005);
    // Equal means: every test rejects with probability alpha.
    const thirds = [_]f64{ 1.0 / 3.0, 1.0 / 3.0, 1.0 / 3.0 };
    const flat: Design = .{ .contrast = false, .alpha = 0.05, .means = &.{ 3, 3, 3 }, .sigma = 4, .fractions = &thirds };
    try t.expectApproxEqAbs(@as(f64, 0.05), flat.power(60), 1e-10);
    // Reversing the contrast reverses the one-sided direction; SIDES=1 takes
    // the direction of the effect. Upper + lower = two one-sided tails.
    var up: Design = .{ .contrast = true, .coefficients = &.{ 1, 0, -1 }, .sides = .upper, .alpha = 0.05, .means = &.{ 3, 7, 8 }, .sigma = 4, .fractions = &thirds };
    var reversed = up;
    reversed.coefficients = &.{ -1, 0, 1 };
    var low = up;
    low.sides = .lower;
    var one = up;
    one.sides = .one;
    try t.expectApproxEqAbs(low.power(60), reversed.power(60), 1e-12);
    try t.expectApproxEqAbs(low.power(60), one.power(60), 1e-12);
    try t.expect(up.power(60) < 0.001 and @abs(low.power(60) - 0.988) < 0.0005); // SAS 9.4 run C20/C21
    up.null_value = -5; // the effect is -5: an upper test at its own null value
    try t.expectApproxEqAbs(@as(f64, 0.05), up.power(60), 1e-10);
}

test "STAT-POWER-005 ONEWAYANOVA user errors and loud gaps through captured diagnostics" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var lib = @import("../exec.zig").Library.init(a);
    const Case = struct { source: []const u8, code: u8 };
    for ([_]Case{
        .{ .source = "onewayanova groupmeans=(3 7 8) stddev=4 npergroup=20; run;", .code = 1 },
        .{ .source = "onewayanova test=contrast groupmeans=(3 7 8) stddev=4 npergroup=20 power=.; run;", .code = 1 },
        .{ .source = "onewayanova contrast=(1 -1) groupmeans=(3 7 8) stddev=4 npergroup=20 power=.; run;", .code = 1 },
        .{ .source = "onewayanova sides=u groupmeans=(3 7 8) stddev=4 npergroup=20 power=.; run;", .code = 1 },
        .{ .source = "onewayanova groupmeans=(3 7 8) stddev=4 npergroup=20 ntotal=60 power=.; run;", .code = 1 },
        .{ .source = "onewayanova groupmeans=(3 7 8) stddev=4 groupweights=(1 2) ntotal=60 power=.; run;", .code = 1 },
        .{ .source = "onewayanova groupmeans=(3 7 8) stddev=4 npergroup=20 power=. typo=1; run;", .code = 1 },
        .{ .source = "onewayanova groupmeans=(3 7 8) (3 5 8) stddev=4 npergroup=20 power=.; run;", .code = 2 },
        .{ .source = "onewayanova groupmeans=(3 7 8) stddev=4 5 npergroup=20 power=.; run;", .code = 2 },
        .{ .source = "onewayanova groupmeans=(3 7 8) stddev=4 npergroup=1 power=.; run;", .code = 2 },
        .{ .source = "onewayanova groupmeans=(3 3 3) stddev=4 npergroup=. power=.9; run;", .code = 2 },
        .{ .source = "onewayanova groupmeans=(3 7 8) stddev=4 ntotal=61 power=.; run;", .code = 2 },
        .{ .source = "onewayanova nfrac groupmeans=(3 7 8) stddev=4 ntotal=. power=.9; run;", .code = 2 },
        .{ .source = "onewayanova groupmeans=(3 7 8) stddev=. npergroup=20 power=.9; run;", .code = 1 },
        .{ .source = "onewayanova groupmeans=(3 7 8) stddev=4 alpha=. npergroup=20 power=.9; run;", .code = 1 },
    }) |case| {
        diag.resetGap();
        defer diag.resetGap();
        var diagnostics = diag.Diagnostics.init(a);
        const cx: proc.ProcCtx = .{ .arena = a, .lib = &lib, .diags = &diagnostics };
        const tokens = try lex.tokenize(a, case.source, &diagnostics);
        var out: std.ArrayList(u8) = .empty;
        var i: usize = 0;
        try std.testing.expectError(error.ParseError, statement(cx, &out, tokens, &i, false));
        try std.testing.expectEqual(@as(usize, 0), out.items.len);
        try std.testing.expectEqual(case.code, diag.exitCode(diag.gapHit(), diagnostics.hasErrors()));
    }
}

test "STAT-POWER-005 one-sided ONESAMPLEMEANS tails add up to the two-sided F kernel" {
    const t = std.testing;
    const m = @import("power_means.zig");
    // Upper and lower one-sided tests at alpha/2 partition the two-sided
    // rejection region at alpha, which the F(1, N-1) Poisson-beta kernel
    // computes without the noncentral t.
    for ([_]f64{ 3, 20, 150 }) |n| for ([_]f64{ -8, 0.5, 8 }) |mean| {
        const two: m.Design = .{ .kind = .one_sample, .difference = mean, .sigma = 10, .alpha = 0.05 };
        var up = two;
        up.alpha = 0.025;
        up.sides = 3;
        var low = up;
        low.sides = 4;
        try t.expectApproxEqAbs(two.power(n), up.power(n) + low.power(n), 1e-9);
        var one = up;
        one.sides = 1;
        try t.expectEqual(if (mean > 0) up.power(n) else low.power(n), one.power(n));
    };
    // SAS 9.4 listings (2026-11-29): mean 8, sd 40, N 150 -> U 0.786, L <.001.
    const sas: m.Design = .{ .kind = .one_sample, .difference = 8, .sigma = 40, .sides = 3 };
    try t.expect(@abs(sas.power(150) - 0.786) < 0.0005);
}
