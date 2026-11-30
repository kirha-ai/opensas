//! Shared spline effects of the EFFECT statement (STAT-COMMON-023):
//! `EFFECT name = SPLINE (var-list </ spline-options>)`.
//! S154 Chapter 20, physical pp.434-438 (Spline Effects) and 438-443 (Splines
//! and Spline Bases): B-spline, truncated power function (TPF) and natural
//! cubic bases, every KNOTMETHOD=, DATABOUNDARY, KNOTMIN=/KNOTMAX=, SEPARATE,
//! SPLIT and MULTISCALE naming. Parsing, knot placement and column
//! construction only; the DETAILS tables (SplineKnots, BSplineDetails,
//! TPFSplineDetails) are returned as typed knot data, their rendering and the
//! adoption by a MODEL statement belong to the consuming PROC tickets.
//! Rules the pages leave open were settled by real SAS 9.4 OUTDESIGN= runs of
//! PROC GLMSELECT (recorded in the tests, never copied from opensas):
//! - the B-spline knot vector is d left boundary knots, the internal knots and
//!   max(d,1) right boundary knots (Table "Knots for Spline Effect"), extended
//!   by one copy of its first and (for d >= 1) last knot, or by the variable
//!   minimum on the left when d = 0, giving n+d+1 functions;
//! - EQUAL boundary knots continue the internal spacing, LIST/RANGEFRACTIONS/
//!   PERCENTILE(LIST) and DATABOUNDARY repeat the data extremes;
//! - KNOTMIN= gives d knots from the value to the minimum (just the value when
//!   d = 1); the argument is clamped to the basis domain before evaluation;
//! - knots come from every row with a nonmissing variable value (the caller
//!   passes the rows read, not only the rows the model uses);
//! - percentiles are the PCTLDEF=5 empirical percentiles;
//! - a repeated option takes its last value.
//! ponytail: behaviour no run settled (KNOTMAX= with d <= 1, MULTISCALE with
//! d >= 2, a constant variable, SPLIT/SEPARATE/MULTISCALE combinations,
//! PERCENTILELIST outside 0 <= p < 100) is a D-009 gap, never a guess.
const std = @import("std");
const proc = @import("../proc.zig");
const lex = @import("../lexer.zig");
const diag = @import("../diag.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Value = @import("../value.zig").Value;
const varlists = @import("variable_lists.zig");
pub const Built = @import("effect_constructed.zig").Built;
const A = std.mem.Allocator;
const D = *diag.Diagnostics;
const Tok = lex.Token;

pub const Basis = enum { bspline, tpf, naturalcubic };
pub const Multiscale = struct { start: usize = 0, end: usize = 7 };
pub const KnotMethod = union(enum) {
    equal: usize,
    list: []const f64,
    listwithboundary: []const f64,
    multiscale: Multiscale,
    percentilelist: []const f64,
    percentiles: usize,
    rangefractions: []const f64,
};
pub const Spline = struct {
    vars: []const usize,
    basis: Basis = .bspline,
    /// BASIS=TPF(NOINT) / TPF(NOPOWERS); also apply to NATURALCUBIC.
    noint: bool = false,
    nopowers: bool = false,
    databoundary: bool = false,
    degree: usize = 3,
    details: bool = false,
    knotmin: ?f64 = null,
    knotmax: ?f64 = null,
    method: KnotMethod = .{ .equal = 3 },
    separate: bool = false,
    split: bool = false,
};
pub const Spec = struct { name: []const u8, spline: Spline };

fn user(d: D, line: usize, comptime fmt: []const u8, args: anytype) diag.Error {
    return d.fail(error.ParseError, line, fmt, args);
}
fn gap(d: D, line: usize, comptime fmt: []const u8, args: anytype) diag.Error {
    return proc.failGap(d, line, "EFFECT SPLINE: " ++ fmt, args);
}
fn is(t: []const Tok, k: usize, word: []const u8) bool {
    return k < t.len and t[k].tag == .name and std.ascii.eqlIgnoreCase(t[k].text, word);
}
fn tag(t: []const Tok, k: usize, want: lex.Tag) bool {
    return k < t.len and t[k].tag == want;
}

/// A signed number at o[k.*]; advances past it.
fn number(o: []const Tok, k: *usize) ?f64 {
    var sign: f64 = 1;
    var j = k.*;
    if (tag(o, j, .minus)) {
        sign = -1;
        j += 1;
    } else if (tag(o, j, .plus)) j += 1;
    if (!tag(o, j, .number)) return null;
    const v = std.fmt.parseFloat(f64, o[j].text) catch return null;
    k.* = j + 1;
    return sign * v;
}

/// `( number-list )` with the `a TO b BY c` form of p.425.
fn numberList(a: A, d: D, o: []const Tok, k: *usize, line: usize, comptime what: []const u8) diag.Error![]const f64 {
    if (!tag(o, k.*, .lparen)) return user(d, line, "KNOTMETHOD=" ++ what ++ " requires a parenthesized number list", .{});
    k.* += 1;
    var out: std.ArrayList(f64) = .empty;
    while (!tag(o, k.*, .rparen)) {
        if (tag(o, k.*, .comma)) {
            k.* += 1;
            continue;
        }
        const v = number(o, k) orelse return user(d, line, "KNOTMETHOD=" ++ what ++ " requires a parenthesized number list", .{});
        if (is(o, k.*, "to")) {
            k.* += 1;
            const hi = number(o, k) orelse return user(d, line, "KNOTMETHOD=" ++ what ++ " TO requires an end value", .{});
            var step: f64 = 1;
            if (is(o, k.*, "by")) {
                k.* += 1;
                step = number(o, k) orelse return user(d, line, "KNOTMETHOD=" ++ what ++ " BY requires an increment", .{});
            }
            if (!(step > 0) or hi < v) return gap(d, line, "a descending or nonpositive TO/BY list is not verified", .{});
            var i: f64 = 0;
            while (v + i * step <= hi + 1e-9 * @abs(step)) : (i += 1) {
                if (i > 10000) return gap(d, line, "more than 10000 knots are not supported", .{});
                try out.append(a, v + i * step);
            }
        } else try out.append(a, v);
    }
    k.* += 1;
    if (out.items.len == 0) return user(d, line, "KNOTMETHOD=" ++ what ++ " requires at least one value", .{});
    return out.items;
}

fn count(d: D, o: []const Tok, k: *usize, line: usize, comptime what: []const u8, allow_zero: bool) diag.Error!usize {
    var j = k.*;
    const v = number(o, &j) orelse return user(d, line, what ++ " requires a nonnegative integer", .{});
    if (v != @trunc(v)) return user(d, line, what ++ " requires an integer", .{});
    if (v < 0 or (!allow_zero and v < 1)) return user(d, line, "The parameter value {d} is less than the minimum allowed value of {d}.", .{ v, @as(u8, if (allow_zero) 0 else 1) });
    if (v > 10000) return gap(d, line, what ++ "={d} is beyond the supported maximum of 10000", .{v});
    k.* = j;
    return @intFromFloat(v);
}

/// `t` is the statement after the EFFECT keyword (a trailing `;` is ignored).
/// Returns null when the effect type is not SPLINE, so a caller can try the
/// other constructed-effect parsers.
pub fn parse(a: A, d: D, ds: *const Dataset, class_columns: []const usize, defined: []const []const u8, tokens: []const Tok, line: usize) diag.Error!?Spec {
    var t = tokens;
    while (t.len > 0 and (t[t.len - 1].tag == .semicolon or t[t.len - 1].tag == .eof)) t = t[0 .. t.len - 1];
    if (t.len < 3 or !is(t, 2, "spline")) return null;
    if (t.len < 5 or t[0].tag != .name or t[1].tag != .eq or t[3].tag != .lparen or t[t.len - 1].tag != .rparen)
        return user(d, line, "EFFECT: expected EFFECT effect-name = SPLINE (var-list </ spline-options>)", .{});
    const name = t[0].text;
    if (ds.indexOf(name) != null) return user(d, line, "EFFECT: the effect name {s} cannot be the name of a variable in the input data set", .{name});
    for (defined) |other| if (std.ascii.eqlIgnoreCase(other, name)) return user(d, line, "EFFECT: the effect name {s} can appear in only one EFFECT statement", .{name});
    const inner = t[4 .. t.len - 1];
    var slash = inner.len;
    for (inner, 0..) |tok, i| if (tok.tag == .slash) {
        slash = i;
        break;
    };
    const vt = inner[0..slash];
    var vars: std.ArrayList(usize) = .empty;
    var at: usize = 0;
    while (at < vt.len) {
        const names = try varlists.next(a, ds, vt, &at, d);
        for (names) |n| {
            const ci = ds.indexOf(n) orelse return user(d, line, "Variable {s} not found.", .{n});
            if (std.mem.indexOfScalar(usize, vars.items, ci) != null) return gap(d, line, "variable {s} is listed more than once; SAS behaviour is not verified", .{n});
            const col = ds.columns.items[ci];
            if (col.type != .num) return user(d, line, "Variable {s} in list does not match type prescribed for this list.", .{col.name});
            if (std.mem.indexOfScalar(usize, class_columns, ci) != null) return gap(d, line, "spline effect variable {s} is a CLASS variable; SAS behaviour is not verified", .{col.name});
            try vars.append(a, ci);
        }
    }
    if (vars.items.len == 0) return user(d, line, "EFFECT: the variable list is empty", .{});
    const o = if (slash < inner.len) inner[slash + 1 ..] else inner[inner.len..];
    return .{ .name = name, .spline = try options(a, d, vars.items, name, o, line) };
}

fn options(a: A, d: D, vars: []const usize, name: []const u8, o: []const Tok, line: usize) diag.Error!Spline {
    var s: Spline = .{ .vars = vars };
    var natural = false;
    var basis_given: ?Basis = null;
    var degree_given = false;
    var k: usize = 0;
    // A repeated option takes its last value (real SAS: DEGREE=1 DEGREE=2 is DEGREE=2).
    while (k < o.len) {
        if (is(o, k, "basis") and tag(o, k + 1, .eq)) {
            if (is(o, k + 2, "bspline")) {
                basis_given = .bspline;
                k += 3;
            } else if (is(o, k + 2, "tpf")) {
                basis_given = .tpf;
                k += 3;
                s.noint = false;
                s.nopowers = false;
                if (tag(o, k, .lparen)) {
                    k += 1;
                    while (!tag(o, k, .rparen)) : (k += 1) {
                        if (is(o, k, "noint")) s.noint = true else if (is(o, k, "nopowers")) s.nopowers = true else return user(d, line, "BASIS=TPF accepts only NOINT and NOPOWERS", .{});
                    }
                    k += 1;
                }
            } else return user(d, line, "BASIS= requires BSPLINE or TPF", .{});
        } else if (is(o, k, "databoundary")) {
            s.databoundary = true;
            k += 1;
        } else if (is(o, k, "degree") and tag(o, k + 1, .eq)) {
            k += 2;
            s.degree = try count(d, o, &k, line, "DEGREE=", true);
            degree_given = true;
        } else if (is(o, k, "details")) {
            s.details = true;
            k += 1;
        } else if ((is(o, k, "knotmin") or is(o, k, "knotmax")) and tag(o, k + 1, .eq)) {
            const min = is(o, k, "knotmin");
            k += 2;
            const v = number(o, &k) orelse return user(d, line, "KNOTMIN= and KNOTMAX= require a number", .{});
            if (min) s.knotmin = v else s.knotmax = v;
        } else if (is(o, k, "knotmethod") and tag(o, k + 1, .eq)) {
            k += 2;
            s.method = try knotMethod(a, d, o, &k, line);
        } else if (is(o, k, "naturalcubic")) {
            natural = true;
            k += 1;
        } else if (is(o, k, "separate")) {
            s.separate = true;
            k += 1;
        } else if (is(o, k, "split")) {
            s.split = true;
            k += 1;
        } else return user(d, line, "EFFECT: invalid spline effect option {s}", .{if (o[k].text.len > 0) o[k].text else @tagName(o[k].tag)});
    }
    s.basis = basis_given orelse .bspline;
    if (natural) {
        // SAS 9.4 log texts (real runs): DEGREE= and BASIS=BSPLINE are ignored
        // with NATURALCUBIC; DATABOUNDARY gets the TPF wording.
        if (degree_given) try d.warn(line, "The DEGREE=option in the EFFECT {s} = SPLINE statement is ignored when you also specify the NATURALCUBIC option.", .{name});
        if (basis_given == .bspline) try d.warn(line, "The BASIS=BSPLINE option in the EFFECT {s} = SPLINE statement is ignored when you also specify the NATURALCUBIC option.", .{name});
        s.basis = .naturalcubic;
        s.degree = 3;
        // MULTISCALE with NATURALCUBIC: real SAS builds the default EQUAL(3) knots, no message.
        if (s.method == .multiscale) s.method = .{ .equal = 3 };
    }
    if (s.basis != .bspline) {
        if (s.databoundary) try d.warn(line, "Spline EFFECT statement option DATABOUNDARY is ignored when BASIS=TPF is specified.", .{});
        s.databoundary = false;
        if (s.method == .multiscale) {
            try d.warn(line, "Spline EFFECT statement option KNOTMETHOD=MULTISCALE is ignored when BASIS=TPF is specified.", .{});
            s.method = .{ .equal = 3 };
        }
        if (s.method == .listwithboundary) {
            try d.warn(line, "Boundary knots are not used when BASIS=TPF is specified. KNOTMETHOD=LISTWITHBOUNDARY is being interpreted as KNOTMETHOD=LIST.", .{});
            const l = s.method.listwithboundary;
            s.method = .{ .list = l };
        }
    } else {
        s.noint = false;
        s.nopowers = false;
        if (s.databoundary and (s.knotmin != null or s.knotmax != null)) {
            try d.warn(line, "Spline EFFECT statement options KNOTMIN= and KNOTMAX= are ignored when the DATABOUNDARY option is specified.", .{});
            s.knotmin = null;
            s.knotmax = null;
        }
        if (s.method == .listwithboundary and (s.knotmin != null or s.knotmax != null)) {
            try d.warn(line, "Spline EFFECT statement options KNOTMIN= and KNOTMAX= are ignored if you specify KNOTMETHOD=LISTWITHBOUNDARY.", .{});
            s.knotmin = null;
            s.knotmax = null;
        }
        if (s.method == .multiscale and (s.degree >= 2 or s.databoundary or s.knotmin != null or s.knotmax != null))
            return gap(d, line, "KNOTMETHOD=MULTISCALE boundary knots for DEGREE>=2, DATABOUNDARY or KNOTMIN=/KNOTMAX= are not verified", .{});
    }
    if (s.method == .multiscale and (s.separate or s.split)) return gap(d, line, "MULTISCALE with SEPARATE or SPLIT is not verified", .{});
    if (s.separate and s.split) return gap(d, line, "SEPARATE with SPLIT is not verified", .{});
    switch (s.method) {
        .rangefractions => |f| for (f) |v| if (v < 0 or v > 1) return user(d, line, "The parameter value {d} is not within the required range of 0 and 1.", .{v}),
        // ponytail: real SAS places PERCENTILELIST(100) at the median of 1..12, not the maximum; refused until understood.
        .percentilelist => |p| for (p) |v| if (v < 0 or v >= 100) return gap(d, line, "PERCENTILELIST value {d} outside 0 <= p < 100 is not verified", .{v}),
        .listwithboundary => |l| if (s.basis == .bspline and l.len < s.degree + @max(s.degree, 1))
            return user(d, line, "Too few knots specified with KNOTMETHOD=LISTWITHBOUNDARY. For B-splines of degree {d}, a minimum of {d} boundary knots are required.", .{ s.degree, s.degree + @max(s.degree, 1) }),
        else => {},
    }
    return s;
}

fn knotMethod(a: A, d: D, o: []const Tok, k: *usize, line: usize) diag.Error!KnotMethod {
    if (is(o, k.*, "equal")) {
        k.* += 1;
        if (!tag(o, k.*, .lparen)) return .{ .equal = 3 };
        k.* += 1;
        const n = try count(d, o, k, line, "KNOTMETHOD=EQUAL", true);
        if (!tag(o, k.*, .rparen)) return user(d, line, "KNOTMETHOD=EQUAL(n) is missing its closing parenthesis", .{});
        k.* += 1;
        return .{ .equal = n };
    }
    if (is(o, k.*, "list")) {
        k.* += 1;
        return .{ .list = try numberList(a, d, o, k, line, "LIST") };
    }
    if (is(o, k.*, "listwithboundary")) {
        k.* += 1;
        return .{ .listwithboundary = try numberList(a, d, o, k, line, "LISTWITHBOUNDARY") };
    }
    if (is(o, k.*, "percentilelist")) {
        k.* += 1;
        return .{ .percentilelist = try numberList(a, d, o, k, line, "PERCENTILELIST") };
    }
    if (is(o, k.*, "rangefractions")) {
        k.* += 1;
        return .{ .rangefractions = try numberList(a, d, o, k, line, "RANGEFRACTIONS") };
    }
    if (is(o, k.*, "percentiles")) {
        k.* += 1;
        if (!tag(o, k.*, .lparen)) return user(d, line, "KNOTMETHOD=PERCENTILES requires (n)", .{});
        k.* += 1;
        const n = try count(d, o, k, line, "KNOTMETHOD=PERCENTILES", false);
        if (!tag(o, k.*, .rparen)) return user(d, line, "KNOTMETHOD=PERCENTILES(n) is missing its closing parenthesis", .{});
        k.* += 1;
        return .{ .percentiles = n };
    }
    if (is(o, k.*, "multiscale")) {
        k.* += 1;
        var m: Multiscale = .{};
        if (tag(o, k.*, .lparen)) {
            k.* += 1;
            while (!tag(o, k.*, .rparen)) {
                if (k.* >= o.len) return user(d, line, "KNOTMETHOD=MULTISCALE( is missing its closing parenthesis", .{});
                const start = is(o, k.*, "startscale");
                if (!(start or is(o, k.*, "endscale")) or !tag(o, k.* + 1, .eq)) return user(d, line, "MULTISCALE accepts only STARTSCALE= and ENDSCALE=", .{});
                k.* += 2;
                const v = try count(d, o, k, line, "STARTSCALE=/ENDSCALE=", true);
                if (v > 20) return gap(d, line, "a multiscale scale above 20 is not supported", .{});
                if (start) m.start = v else m.end = v;
            }
            k.* += 1;
        }
        if (m.start > m.end) return gap(d, line, "STARTSCALE= above ENDSCALE= is not verified", .{});
        return .{ .multiscale = m };
    }
    return user(d, line, "KNOTMETHOD= requires EQUAL, LIST, LISTWITHBOUNDARY, MULTISCALE, PERCENTILELIST, PERCENTILES or RANGEFRACTIONS", .{});
}

/// Knots of one variable (one scale). `left`/`right` are the boundary knots of
/// a B-spline basis (empty for TPF and natural cubic).
pub const Knots = struct {
    variable: usize,
    /// MULTISCALE scale, else null.
    scale: ?usize = null,
    left: []const f64,
    internal: []const f64,
    right: []const f64,
};

/// PCTLDEF=5 percentile of sorted `xs` at `p` percent.
pub fn percentile(xs: []const f64, p: f64) f64 {
    const n: f64 = @floatFromInt(xs.len);
    const np = n * p / 100;
    const j = @floor(np);
    const ji: usize = @intFromFloat(j);
    if (np == j) {
        if (ji == 0) return xs[0];
        if (ji >= xs.len) return xs[xs.len - 1];
        return (xs[ji - 1] + xs[ji]) / 2;
    }
    return xs[@min(ji, xs.len - 1)];
}

fn lessF(_: void, l: f64, r: f64) bool {
    return l < r;
}

/// Knot sets for every variable (and scale) of the effect, in column order.
pub fn knots(a: A, d: D, ds: *const Dataset, rows: []const []const Value, name: []const u8, s: Spline, line: usize) diag.Error![]const Knots {
    var out: std.ArrayList(Knots) = .empty;
    const deg = s.degree;
    const nright = @max(deg, 1);
    for (s.vars) |ci| {
        var xs: std.ArrayList(f64) = .empty;
        for (rows) |row| switch (row[ci]) {
            .num => |v| if (!std.math.isNan(v)) try xs.append(a, v),
            .str => return error.ExecError,
        };
        if (xs.items.len == 0) return user(d, line, "There are no nonmissing values of variable {s} for the spline effect {s}.", .{ ds.columns.items[ci].name, name });
        std.mem.sort(f64, xs.items, {}, lessF);
        const lo = xs.items[0];
        const hi = xs.items[xs.items.len - 1];
        if (!(hi > lo)) return gap(d, line, "a constant spline variable ({s}) is not verified", .{ds.columns.items[ci].name});
        const scales: []const ?usize = switch (s.method) {
            .multiscale => |m| blk: {
                const list = try a.alloc(?usize, m.end - m.start + 1);
                for (list, 0..) |*v, i| v.* = m.start + i;
                break :blk list;
            },
            else => &.{null},
        };
        for (scales) |scale| {
            var internal: std.ArrayList(f64) = .empty;
            var left: []f64 = &.{};
            var right: []f64 = &.{};
            var equal_h: ?f64 = null;
            const bs = s.basis == .bspline;
            switch (s.method) {
                .equal, .multiscale => {
                    const n: usize = if (scale) |sc| @as(usize, 1) << @intCast(sc) else s.method.equal;
                    const h = (hi - lo) / @as(f64, @floatFromInt(n + 1));
                    for (1..n + 1) |i| try internal.append(a, lo + @as(f64, @floatFromInt(i)) * h);
                    equal_h = h;
                },
                .list => |l| {
                    for (l) |v| if (v < lo or v > hi) return user(d, line, "At least one knot on an EFFECT statement KNOTMETHOD=LIST option lies outside the data range for variable {s}.", .{ds.columns.items[ci].name});
                    try internal.appendSlice(a, l);
                },
                .rangefractions => |f| for (f) |v| try internal.append(a, lo + v * (hi - lo)),
                .percentiles => |n| for (1..n + 1) |i| try internal.append(a, percentile(xs.items, 100 * @as(f64, @floatFromInt(i)) / @as(f64, @floatFromInt(n + 1)))),
                .percentilelist => |p| for (p) |v| try internal.append(a, percentile(xs.items, v)),
                .listwithboundary => |l| {
                    const sorted = try a.dupe(f64, l);
                    std.mem.sort(f64, sorted, {}, lessF);
                    if (bs) {
                        left = sorted[0..deg];
                        right = sorted[sorted.len - nright ..];
                        try internal.appendSlice(a, sorted[deg .. sorted.len - nright]);
                    } else try internal.appendSlice(a, sorted);
                },
            }
            std.mem.sort(f64, internal.items, {}, lessF);
            var knots_in = internal.items;
            if (s.basis == .naturalcubic) {
                for (1..knots_in.len) |i| if (knots_in[i] == knots_in[i - 1])
                    return user(d, line, "Repeated knots specified in the EFFECT {s} = SPLINE statement are not supported when you also specify the NATURALCUBIC option.", .{name});
            } else {
                // Real SAS caps an internal knot's multiplicity at degree+1 with a WARNING.
                var kept: std.ArrayList(f64) = .empty;
                var capped = false;
                var run: usize = 0;
                for (knots_in, 0..) |v, i| {
                    run = if (i > 0 and knots_in[i - 1] == v) run + 1 else 1;
                    if (run > deg + 1) {
                        capped = true;
                        continue;
                    }
                    try kept.append(a, v);
                }
                if (capped) try d.warn(line, "Knots with multiplicity greater than one plus the spline degree are redundant. The multiplicity of repeated knots specified on the EFFECT {s} = SPLINE statement has been adjusted so that all knots have multiplicity less than or equal to {d}.", .{ name, deg + 1 });
                knots_in = kept.items;
            }
            if (bs and s.method != .listwithboundary) {
                left = try a.alloc(f64, deg);
                right = try a.alloc(f64, nright);
                if (equal_h != null and !s.databoundary) {
                    const h = equal_h.?;
                    for (left, 0..) |*v, j| v.* = lo - @as(f64, @floatFromInt(deg - 1 - j)) * h;
                    for (right, 0..) |*v, j| v.* = hi + @as(f64, @floatFromInt(j)) * h;
                } else {
                    @memset(left, lo);
                    @memset(right, hi);
                }
                if (s.knotmin) |km| if (km < lo and deg > 0) {
                    if (deg == 1) {
                        left[0] = km;
                    } else for (left, 0..) |*v, j| {
                        v.* = km + @as(f64, @floatFromInt(j)) * (lo - km) / @as(f64, @floatFromInt(deg - 1));
                    }
                };
                if (s.knotmax) |km| if (km > hi) {
                    if (nright == 1) return gap(d, line, "KNOTMAX= beyond the maximum with DEGREE<=1 is not verified", .{});
                    for (right, 0..) |*v, j| v.* = hi + @as(f64, @floatFromInt(j)) * (km - hi) / @as(f64, @floatFromInt(nright - 1));
                };
            }
            try out.append(a, .{ .variable = ci, .scale = scale, .left = left, .internal = knots_in, .right = right });
        }
    }
    return out.items;
}

/// The extended B-spline knot vector of p.441 / Figure 20.4 (see the file
/// header): n+2d+2 knots for d >= 1, n+2 for d = 0.
pub fn bsplineVector(a: A, k: Knots, deg: usize, lo: f64) A.Error![]f64 {
    var v: std.ArrayList(f64) = .empty;
    try v.append(a, if (k.left.len > 0) k.left[0] else lo);
    try v.appendSlice(a, k.left);
    try v.appendSlice(a, k.internal);
    try v.appendSlice(a, k.right);
    if (deg >= 1) try v.append(a, k.right[k.right.len - 1]);
    return v.items;
}

/// Cox-de Boor values of the m-deg-1 B-splines of degree `deg` on knot vector
/// `t` at `x`, the argument clamped to [t[deg], t[m-1-deg]] (real SAS clamps
/// values outside LISTWITHBOUNDARY knots), the last nonempty interval closed.
pub fn bsplineRow(a: A, t: []const f64, deg: usize, x_in: f64, out: []f64) A.Error!void {
    const m = t.len;
    const x = std.math.clamp(x_in, t[deg], t[m - 1 - deg]);
    var b = try a.alloc(f64, m - 1);
    var last: usize = m - 1;
    for (0..m - 1) |i| if (t[i] < t[i + 1]) {
        last = i;
    };
    for (0..m - 1) |i| b[i] = if ((t[i] <= x and x < t[i + 1]) or (i == last and x == t[i + 1])) 1 else 0;
    for (1..deg + 1) |p| {
        for (0..m - 1 - p) |i| {
            var v: f64 = 0;
            const l = t[i + p] - t[i];
            if (l > 0) v += (x - t[i]) / l * b[i];
            const r = t[i + p + 1] - t[i + 1];
            if (r > 0) v += (t[i + p + 1] - x) / r * b[i + 1];
            b[i] = v;
        }
    }
    @memcpy(out, b[0 .. m - 1 - deg]);
}

fn powPlus(x: f64, k: f64, e: usize) f64 {
    if (x < k) return 0;
    var v: f64 = 1;
    for (0..e) |_| v *= x - k;
    return v;
}

/// Columns of one variable's basis at x (TPF / natural cubic), p.439-442.
fn powerColumns(s: Spline, k: []const f64) usize {
    const lead: usize = if (s.nopowers) 0 else if (s.noint) (if (s.basis == .naturalcubic) 1 else s.degree) else (if (s.basis == .naturalcubic) 2 else s.degree + 1);
    const tail = if (s.basis == .naturalcubic) (if (k.len >= 2) k.len - 2 else 0) else k.len;
    return lead + tail;
}
fn powerRow(s: Spline, k: []const f64, x: f64, out: []f64) void {
    var c: usize = 0;
    const top: usize = if (s.basis == .naturalcubic) 1 else s.degree;
    if (!s.nopowers) {
        var e: usize = if (s.noint) 1 else 0;
        while (e <= top) : (e += 1) {
            out[c] = std.math.pow(f64, x, @floatFromInt(e));
            c += 1;
        }
    }
    if (s.basis == .naturalcubic) {
        if (k.len < 2) return;
        const kn = k[k.len - 1];
        const dk = struct {
            fn f(xx: f64, ki: f64, kl: f64) f64 {
                return (powPlus(xx, ki, 3) - powPlus(xx, kl, 3)) / (kl - ki);
            }
        }.f;
        const last = dk(x, k[k.len - 2], kn);
        for (0..k.len - 2) |i| {
            out[c] = dk(x, k[i], kn) - last;
            c += 1;
        }
        return;
    }
    // A knot repeated r times has exponents d, d-1, ..., d-r+1 (p.440).
    for (k, 0..) |v, i| {
        var rep: usize = 0;
        var j = i;
        while (j > 0 and k[j - 1] == v) : (j -= 1) rep += 1;
        out[c] = if (rep > s.degree) 0 else powPlus(x, v, s.degree - rep);
        c += 1;
    }
}

const Label = struct { label: []const u8, effect: []const u8 };
fn label(a: A, name: []const u8, vname: []const u8, scale: ?usize, s: Spline, several: bool, i: usize) A.Error!Label {
    if (scale) |sc| {
        const e = if (several) try std.fmt.allocPrint(a, "{s}_{s}_S{d}", .{ name, vname, sc }) else try std.fmt.allocPrint(a, "{s}_S{d}", .{ name, sc });
        return .{ .label = try std.fmt.allocPrint(a, "{s} {d}", .{ e, i }), .effect = e };
    }
    if (s.split) {
        const l = if (several) try std.fmt.allocPrint(a, "{s}_{s}:{d}", .{ name, vname, i }) else try std.fmt.allocPrint(a, "{s}:{d}", .{ name, i });
        return .{ .label = l, .effect = l };
    }
    if (s.separate and several) {
        const e = try std.fmt.allocPrint(a, "{s}_{s}", .{ name, vname });
        return .{ .label = try std.fmt.allocPrint(a, "{s} {d}", .{ e, i }), .effect = e };
    }
    if (several) return .{ .label = try std.fmt.allocPrint(a, "{s} {s}:{d}", .{ name, vname, i }), .effect = name };
    return .{ .label = try std.fmt.allocPrint(a, "{s} {d}", .{ name, i }), .effect = name };
}

/// Design columns of the spline effect over `rows` (row order kept). A row
/// with a missing variable value has missing columns for that variable.
/// `names` follow the real-SAS OUTDESIGN= labels: `sp 1` (one variable),
/// `sp x:1` (several), `sp_x 1` (SEPARATE, several variables), `sp:1` /
/// `sp_x:1` (SPLIT), `sp_S1 1` / `sp_x_S1 1` (MULTISCALE); `effects` is the
/// model effect that owns each column.
pub fn build(a: A, d: D, ds: *const Dataset, rows: []const []const Value, name: []const u8, s: Spline, line: usize) diag.Error!struct { built: Built, knots: []const Knots } {
    const ks = try knots(a, d, ds, rows, name, s, line);
    const n = rows.len;
    var widths = try a.alloc(usize, ks.len);
    var vectors = try a.alloc([]f64, ks.len);
    var los = try a.alloc(f64, ks.len);
    var p: usize = 0;
    for (ks, 0..) |k, j| {
        var lo = std.math.inf(f64);
        for (rows) |row| if (!std.math.isNan(row[k.variable].num)) {
            lo = @min(lo, row[k.variable].num);
        };
        los[j] = lo;
        if (s.basis == .bspline) {
            vectors[j] = try bsplineVector(a, k, s.degree, lo);
            widths[j] = vectors[j].len - 1 - s.degree;
        } else widths[j] = powerColumns(s, k.internal);
        p += widths[j];
    }
    const x = try a.alloc(f64, n * p);
    const names = try a.alloc([]const u8, p);
    const effects = try a.alloc([]const u8, p);
    const several = s.vars.len > 1;
    var c0: usize = 0;
    for (ks, 0..) |k, j| {
        const vname = ds.columns.items[k.variable].name;
        for (rows, 0..) |row, r| {
            const v = row[k.variable].num;
            const out = x[r * p + c0 .. r * p + c0 + widths[j]];
            if (std.math.isNan(v)) {
                @memset(out, std.math.nan(f64));
            } else if (s.basis == .bspline) {
                try bsplineRow(a, vectors[j], s.degree, v, out);
            } else powerRow(s, k.internal, v, out);
        }
        for (0..widths[j]) |c| {
            const i = c + 1;
            const lab = try label(a, name, vname, k.scale, s, several, i);
            names[c0 + c] = lab.label;
            effects[c0 + c] = lab.effect;
        }
        c0 += widths[j];
    }
    return .{ .built = .{ .n = n, .p = p, .x = x, .names = names, .effects = effects }, .knots = ks };
}

test {
    _ = @import("effect_spline_tests.zig");
}
