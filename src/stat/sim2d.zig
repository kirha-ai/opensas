//! PROC SIM2D (SAS/STAT 15.4 ch.112, STAT-SIM2D-001): PROC statement options
//! DATA=, OUTSIM=, NARROW, NOPRINT, IDNUM, IDGLOBAL, PLOTS=NONE; the
//! COORDINATES (XC= / YC=), GRID (X= / Y= lists, TO / BY ranges), one
//! SIMULATE (VAR=, NUMREAL=, SEED=, SCALE=, RANGE=, NUGGET=, FORM=GAUSSIAN),
//! MEAN constant, BY and ID statements; conditional LU (Cholesky)
//! simulation (pp.9327-9329) with the Gaussian covariance
//! scale*exp(-h^2/range^2) plus the nugget at h = 0.
//!
//! Verified against SAS 9.4 runs (best16. / hex16. dumps): the conditional
//! mean is the simple-kriging predictor with the MEAN constant, the
//! conditional covariance C_gg - C_gd C_dd^-1 C_dg is factored by lower
//! Cholesky, grid points are ordered X outer / Y inner, each realization
//! draws one N(0,1) per grid point from the classic RANUNI stream (two
//! uniforms, cosine branch only, as PROC SIMNORMAL), and the stream
//! continues across realizations and BY groups (no reseed).
//! SAS 9.4 runs (close-out): an omitted NUMREAL= is the ERROR "No NUMREAL=
//! value was given."; a fractional NUMREAL= is truncated (1.5 -> 1, 0.5 ->
//! 0) and NUMREAL=0 lists 0 realizations; an omitted SEED= or SEED<=0 seeds
//! from the clock (successive runs differ), a fractional SEED= is ERROR
//! 22-322; an omitted MEAN statement is a zero mean (bit-identical to MEAN
//! 0); a grid point with zero conditional variance (on a datum, no nugget)
//! takes the kriging value and still consumes its N(0,1) draw (absolute cut,
//! verified edges 9.962E-13 held / 1.006E-12 varies, between them a gap);
//! repeated GRID
//! X= / Y= values are dropped (first occurrence kept, given order kept).
//!
//! STAT-SIM2D-002 (SAS 9.4 runs, hex16. dumps): unconditional simulation
//! (no VAR=, or every VAR= value missing) is the same Cholesky with no data
//! (mean + L(C_gg) e, nugget on the diagonal); any number of SIMULATE
//! statements, optionally labelled (default SIM<k> by position), each with
//! its own MEAN and its own stream from its SEED=, continuing across BY
//! groups; pages per BY group then per SIMULATE; titles gain " for <label>"
//! when there is more than one SIMULATE.
//!
//! STAT-SIM2D-003 (SAS 9.4 runs): GRID NPTS=ALL pairs X=/Y= values into
//! individual points, NPTS=n with two X= and two Y= values (or two
//! GRIDDATA= rows) is a linear grid from (min x, min y) to (max x, max y),
//! different X=/Y= counts ignore NPTS=; GRIDDATA= XC= YC= points in row
//! order (missing rows skipped with a WARNING, repeats dropped); GRID
//! LABEL= only tags plots; PLOT= is an alias of PLOTS=.
//!
//! STAT-SIM2D-004 (SAS 9.4 runs, hex16. dumps): FORM= EXP / SPH / CUB /
//! PEN / SHE besides GAU, nested lists, ANGLE= / RATIO= geometric
//! anisotropy (one ANGLE= for all nestings), MDATA=, SINGULAR=, quadratic MEAN and QDATA= (first row; named coefficients
//! only once any name is given), the nested Covariance Model Information.
//!
//! Everything else the cited pages define is a loud D-009 gap: MATERN
//! simulation, STORESELECT and RESTORE, RATIO= above 1, coefficient-less
//! MEAN terms, a Data-Data matrix near SINGULAR= x C_z(0) whose outcome
//! depends on SAS's elimination order (STAT-SIM2D-005), negative
//! NUMREAL=, SEED= above 2147483646, the unverified NPTS= corners, PLOTS=.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const parser = @import("../parser.zig");
const lex = @import("../lexer.zig");
const format = @import("../format.zig");
const fns = @import("../functions.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Value = @import("../value.zig").Value;
const by = @import("by_groups.zig");
const clock = @import("freq_exact_public.zig");
const A = std.mem.Allocator;
const Out = std.ArrayList(u8);
const eq = std.ascii.eqlIgnoreCase;
const Tok = lex.Token;

/// STAT-SIM2D-004 (p.9317): the supported structure forms. MATERN parses
/// (and its SMOOTH= rules are checked) but simulating with it is a loud gap.
pub const Form = enum { gau, exp, sph, cub, pen, she, mat };

/// One structure of a (possibly nested, anisotropic) model, p.9317-9320.
pub const Struct = struct {
    form: Form,
    scale: f64,
    range: f64,
    angle: f64 = 0,
    ratio: f64 = 1,
    smooth: f64 = std.math.nan(f64),
};

/// `scale`/`range` alone = the 001 Gaussian; `nest` (STAT-SIM2D-004), when
/// non-empty, replaces them with the listed structures.
pub const Model = struct {
    scale: f64,
    range: f64,
    nugget: f64 = 0,
    nest: []const Struct = &.{},
    /// SINGULAR= (p.9320); null = the default 1E-8.
    singular: ?f64 = null,
};

/// One SIMULATE statement with its MEAN (p.9302: MEAN refers to the
/// preceding SIMULATE). var_col null = unconditional (p.9316).
pub const Sim = struct {
    label: []const u8,
    var_col: ?usize = null,
    numreal: usize = 0,
    seed: u64 = 0,
    mean: f64 = 0,
    /// Quadratic MEAN (p.9325): b0 + b1 x + b2 y + b3 x^2 + b4 y^2 + b5 xy;
    /// null = the constant `mean`.
    quad: ?[6]f64 = null,
    have_mean: bool = false,
    model: Model = .{ .scale = 0, .range = 0 },
};

pub const Spec = struct {
    /// null when no DATA=, COORDINATES, BY or VAR= is given: SAS 9.4 run,
    /// an unconditional-only step then ignores _LAST_ (no VARNAME column).
    input: ?proc.ProcInput,
    noprint: bool = false,
    narrow: bool = false,
    idnum: bool = false,
    outsim: ?[]const u8 = null,
    x_col: usize = 0,
    y_col: usize = 0,
    id_col: ?usize = null,
    sims: []const Sim = &.{},
    gx: []const f64 = &.{},
    gy: []const f64 = &.{},
    /// Explicit grid points (NPTS= / GRIDDATA=, STAT-SIM2D-003) in
    /// simulation order; null = the X-outer / Y-inner product of gx, gy.
    points: ?[]const [2]f64 = null,
    by_cols: []const usize = &.{},
    by_desc: []const bool = &.{},
    notsorted: bool = false,
};

fn at(t: []const Tok, i: usize, tag: lex.Tag) bool {
    return i < t.len and t[i].tag == tag;
}
fn line(t: []const Tok, i: usize) usize {
    return if (i < t.len) t[i].line else if (t.len > 0) t[t.len - 1].line else 0;
}
fn invalid(cx: proc.ProcCtx, t: []const Tok, i: usize) diag.Error {
    return cx.diags.fail(error.ParseError, line(t, i), "PROC SIM2D: invalid statement or token {s}", .{if (i < t.len and t[i].text.len > 0) t[i].text else "<end or operator>"});
}

fn number(cx: proc.ProcCtx, t: []const Tok, i: *usize, what: []const u8) diag.Error!f64 {
    var j = i.*;
    var neg = false;
    if (at(t, j, .minus)) {
        neg = true;
        j += 1;
    }
    if (!at(t, j, .number)) return cx.diags.fail(error.ParseError, line(t, j), "PROC SIM2D: {s} requires a numeric value", .{what});
    const v = std.fmt.parseFloat(f64, t[j].text) catch return cx.diags.fail(error.ParseError, t[j].line, "PROC SIM2D: invalid {s} value {s}", .{ what, t[j].text });
    i.* = j + 1;
    return if (neg) -v else v;
}

/// XC=name or XC=(name); returns the numeric column.
fn varRef(cx: proc.ProcCtx, ds: *Dataset, t: []const Tok, i: *usize, what: []const u8) diag.Error!usize {
    var j = i.*;
    const paren = at(t, j, .lparen);
    if (paren) j += 1;
    if (!at(t, j, .name)) return cx.diags.fail(error.ParseError, line(t, j), "PROC SIM2D: {s} requires a variable name", .{what});
    const n = t[j].text;
    j += 1;
    if (paren) {
        if (!at(t, j, .rparen)) return invalid(cx, t, j);
        j += 1;
    }
    i.* = j;
    const ci = ds.indexOf(n) orelse return cx.diags.fail(error.ParseError, t[j - 1].line, "PROC SIM2D: variable {s} not found", .{n});
    if (ds.columns.items[ci].type != .num) return cx.diags.fail(error.ParseError, t[j - 1].line, "PROC SIM2D: variable {s} in the {s} option must be numeric", .{ n, what });
    return ci;
}

/// GRID X= / Y= value list (p.9312): number | x1, ..., xm | x1 TO xm <BY d>,
/// as written (repeats kept; see `dedup` and `gridPoints`).
fn gridList(cx: proc.ProcCtx, t: []const Tok, i: *usize, end: usize, what: []const u8) diag.Error![]const f64 {
    const a = cx.arena;
    var vals: std.ArrayList(f64) = .empty;
    while (true) {
        const first = try number(cx, t, i, what);
        if (i.* < end and at(t, i.*, .name) and eq(t[i.*].text, "to")) {
            i.* += 1;
            const last = try number(cx, t, i, what);
            var step: f64 = 1;
            if (i.* < end and at(t, i.*, .name) and eq(t[i.*].text, "by")) {
                i.* += 1;
                step = try number(cx, t, i, what);
            }
            if (step <= 0 or last < first) return proc.failGap(cx.diags, line(t, i.*), "PROC SIM2D: a GRID {s} range that is empty or not increasing is not verified", .{what});
            const n: usize = @intFromFloat(@floor((last - first) / step + 1e-9) + 1);
            if (n > 100_000) return proc.failGap(cx.diags, line(t, i.*), "PROC SIM2D: GRID {s} ranges of more than 100000 values are not implemented", .{what});
            for (0..n) |k| try vals.append(a, first + @as(f64, @floatFromInt(k)) * step);
        } else try vals.append(a, first);
        if (i.* < end and at(t, i.*, .comma)) {
            i.* += 1;
            continue;
        }
        // SAS 9.4 run: blank-separated values (x=0 0.5) are a list too.
        if (i.* < end and (at(t, i.*, .number) or (at(t, i.*, .minus) and at(t, i.* + 1, .number)))) continue;
        break;
    }
    return vals.items;
}

/// SAS 9.4 run: x=0.5,0.5,2 y=0.5,0.5 simulates 2 grid points with the
/// stream of x=0.5,2 y=0.5; x=2,0.5 keeps the given order.
fn dedup(a: A, vals: []const f64) ![]const f64 {
    var uniq: std.ArrayList(f64) = .empty;
    for (vals) |v| {
        if (std.mem.indexOfScalar(f64, uniq.items, v) == null) try uniq.append(a, v);
    }
    return uniq.items;
}

/// NPTS=number linear grid (p.9311). SAS 9.4 runs (STAT-SIM2D-003): the
/// segment runs from (min x, min y) to (max x, max y) whatever the order
/// of X=/Y= or of the two GRIDDATA= rows (x=2,3 y=8,5 npts=8 gives (2,5)
/// first, (3,8) last), point k = lo + k*((hi - lo)/(n - 1)) bit-exactly.
fn linear(a: A, p: [2][2]f64, n: usize) ![]const [2]f64 {
    const lo = [2]f64{ @min(p[0][0], p[1][0]), @min(p[0][1], p[1][1]) };
    const hi = [2]f64{ @max(p[0][0], p[1][0]), @max(p[0][1], p[1][1]) };
    const out = try a.alloc([2]f64, n);
    const den: f64 = @floatFromInt(n - 1);
    const d = [2]f64{ (hi[0] - lo[0]) / den, (hi[1] - lo[1]) / den };
    for (out, 0..) |*o, k| {
        const kf: f64 = @floatFromInt(k);
        o.* = .{ lo[0] + kf * d[0], lo[1] + kf * d[1] };
    }
    return out;
}

/// GRID NPTS= value: a count (>= 2) or ALL (0 here).
const Npts = union(enum) { all, count: usize };

/// Distinct points in first-occurrence order (SAS 9.4 runs, STAT-SIM2D-003:
/// a repeated GRIDDATA= row or NPTS=ALL pair is simulated once).
fn uniquePoints(a: A, pts: []const [2]f64) ![]const [2]f64 {
    var out: std.ArrayList([2]f64) = .empty;
    outer: for (pts) |p| {
        for (out.items) |q| if (q[0] == p[0] and q[1] == p[1]) continue :outer;
        try out.append(a, p);
    }
    return out.items;
}

/// The explicit point list of a GRID statement with NPTS= and X=/Y=, or
/// null for the two-dimensional X-outer / Y-inner grid of the distinct
/// values. SAS 9.4 runs (STAT-SIM2D-003): different X=/Y= counts ignore
/// NPTS= (p.9311); NPTS=ALL pairs the values into distinct points;
/// NPTS=n with one or two pairs makes the linear grid between two distinct
/// points (one distinct point: that point alone), with three or more
/// pairs it is ignored (x=1,2,3 y=1,2,3 npts=5 = the 3-by-3 grid).
fn gridPoints(cx: proc.ProcCtx, l: usize, xs: []const f64, ys: []const f64, npts: ?Npts) diag.Error!?[]const [2]f64 {
    const a = cx.arena;
    const np = npts orelse return null;
    if (xs.len != ys.len) return null;
    const pairs = try a.alloc([2]f64, xs.len);
    for (pairs, xs, ys) |*o, x, y| o.* = .{ x, y };
    const uniq = try uniquePoints(a, pairs);
    switch (np) {
        .all => return uniq,
        .count => |n| {
            if (xs.len > 2) {
                if (uniq.len != pairs.len) return proc.failGap(cx.diags, l, "PROC SIM2D: GRID NPTS=number with three or more X=/Y= pairs that repeat a point is not verified", .{});
                return null;
            }
            if (uniq.len == 1) return uniq;
            return try linear(a, .{ uniq[0], uniq[1] }, n);
        },
    }
}

fn dsName(cx: proc.ProcCtx, t: []const Tok, i: *usize) diag.Error![]const u8 {
    if (!at(t, i.*, .name)) return invalid(cx, t, i.*);
    var name = t[i.*].text;
    i.* += 1;
    if (at(t, i.*, .dot)) {
        if (!at(t, i.* + 1, .name)) return invalid(cx, t, i.* + 1);
        name = try std.fmt.allocPrint(cx.arena, "{s}.{s}", .{ name, t[i.* + 1].text });
        i.* += 2;
    }
    return name;
}

/// Does any statement after the PROC statement need the input data set
/// (COORDINATES, BY, or a SIMULATE with VAR=)?
fn needsData(t: []const Tok, start: usize) bool {
    var i = start;
    var head = true;
    var in_sim = false;
    while (i < t.len and !at(t, i, .eof)) : (i += 1) {
        if (at(t, i, .semicolon)) {
            head = true;
            in_sim = false;
            continue;
        }
        if (head and at(t, i, .name)) {
            if (at(t, i + 1, .colon)) {
                i += 1;
                continue;
            }
            head = false;
            const w = t[i].text;
            if (eq(w, "coordinates") or eq(w, "coord") or eq(w, "by")) return true;
            in_sim = eq(w, "simulate") or eq(w, "sim");
        } else if (in_sim and at(t, i, .name) and eq(t[i].text, "var") and at(t, i + 1, .eq)) return true;
        head = false;
    }
    return false;
}

fn formOf(f: []const u8) ?Form {
    const names = [_]struct { []const u8, []const u8, Form }{
        .{ "gaussian", "gau", .gau },        .{ "exponential", "exp", .exp },    .{ "spherical", "sph", .sph },
        .{ "cubic", "cub", .cub },           .{ "pentaspherical", "pen", .pen }, .{ "sineholeeffect", "she", .she },
        .{ "matern", "mat", .mat },
    };
    for (names) |n| if (eq(f, n[0]) or eq(f, n[1])) return n[2];
    // SAS 9.4 runs (STAT-SIM2D-001): FORM=GAUSS is accepted.
    if (eq(f, "gauss")) return .gau;
    return null;
}

/// `v` or `(v1, ..., vk)` (commas or blanks), p.9317.
fn numList(cx: proc.ProcCtx, t: []const Tok, i: *usize, what: []const u8) diag.Error![]const f64 {
    var out: std.ArrayList(f64) = .empty;
    if (!at(t, i.*, .lparen)) {
        try out.append(cx.arena, try number(cx, t, i, what));
        return out.items;
    }
    i.* += 1;
    while (!at(t, i.*, .rparen)) {
        if (i.* >= t.len or at(t, i.*, .semicolon)) return invalid(cx, t, i.*);
        if (at(t, i.*, .comma)) {
            i.* += 1;
            continue;
        }
        try out.append(cx.arena, try number(cx, t, i, what));
    }
    i.* += 1;
    if (out.items.len == 0) return invalid(cx, t, i.* - 1);
    return out.items;
}

/// Explicit model parameters -> Model, with the SAS 9.4 ERROR texts
/// (STAT-SIM2D-004 runs; `label` is the SIMULATE label).
fn buildModel(cx: proc.ProcCtx, l: usize, label: []const u8, scales: ?[]const f64, ranges: ?[]const f64, forms: ?[]const Form, angles: ?[]const f64, ratios: ?[]const f64, smooths: ?[]const f64, nugget: f64, singular: ?f64) diag.Error!Model {
    const a = cx.arena;
    if (scales == null or ranges == null or forms == null) return cx.diags.fail(error.ParseError, l, "PROC SIM2D: the SIMULATE statement requires SCALE=, RANGE= and FORM= (or MDATA= / STORESELECT)", .{});
    const k = forms.?.len;
    if (scales.?.len != k or ranges.?.len != k)
        return cx.diags.fail(error.ParseError, l, "For the SIMULATE statement {s}, the nesting level for SCALE is {d}, for RANGE= is {d} and for FORM is {d}. The nesting levels must be equal.", .{ label, scales.?.len, ranges.?.len, k });
    if ((angles == null) != (ratios == null))
        return cx.diags.fail(error.ParseError, l, "If ANGLE= or RATIO= is given, they both must be given. For SIMULATE statement {s}, only one is given.", .{label});
    if (ratios) |r| {
        if (r.len != k) return cx.diags.fail(error.ParseError, l, "For SIMULATE statement {s}, the number of nested RATIO values do not agree with the number of nested RANGE, SCALE and FORM value.", .{label});
        for (r) |v| if (!(v > 0)) return cx.diags.fail(error.ParseError, l, "For one or more SIMULATE statements, a zero or negative RATIO= value was specified. RATIO values must be strictly positive.", .{});
        // p.9320 says 0 < RATIO <= 1; SAS 9.4 runs RATIO=1.5 without a
        // message, but its values are not verified.
        for (r) |v| if (v > 1) return proc.failGap(cx.diags, l, "PROC SIM2D: RATIO= values above 1 are not verified", .{});
        // SAS 9.4 run: one ANGLE= applies to every nesting (p.9317).
        if (angles.?.len != 1 and angles.?.len != k) return proc.failGap(cx.diags, l, "PROC SIM2D: an ANGLE= list whose length is neither 1 nor the nesting level is not verified", .{});
    }
    var nmat: usize = 0;
    for (forms.?) |f| if (f == .mat) {
        nmat += 1;
    };
    if (nmat > 0 and smooths == null) return cx.diags.fail(error.ParseError, l, "For SIMULATE statement {s}, you have specified no SMOOTH parameters for the Matern structures in the FORM option.", .{label});
    const nest = try a.alloc(Struct, k);
    var mi: usize = 0;
    for (nest, 0..) |*st, q| {
        if (!(scales.?[q] > 0) or !(ranges.?[q] > 0)) return cx.diags.fail(error.ParseError, l, "PROC SIM2D: SCALE= and RANGE= must be positive", .{});
        st.* = .{ .form = forms.?[q], .scale = scales.?[q], .range = ranges.?[q] };
        if (ratios) |r| {
            st.ratio = r[q];
            st.angle = if (angles.?.len == 1) angles.?[0] else angles.?[q];
        }
        if (st.form == .mat) {
            // p.9321: SMOOTH= values go to the MATERN nestings in order.
            if (mi >= smooths.?.len) return proc.failGap(cx.diags, l, "PROC SIM2D: fewer SMOOTH= values than MATERN structures is not verified", .{});
            st.smooth = smooths.?[mi];
            mi += 1;
            if (!(st.smooth > 0)) return cx.diags.fail(error.ParseError, l, "For SIMULATE statement {s}, you specified a missing or nonpositive value for the SMOOTH variable of a Matern form. The smoothness parameter must be positive.", .{label});
        }
    }
    // The 001 single isotropic Gaussian path stays as it was (bit-exact).
    if (k == 1 and nest[0].form == .gau and nest[0].ratio == 1)
        return .{ .scale = nest[0].scale, .range = nest[0].range, .nugget = nugget, .singular = singular };
    return .{ .scale = nest[0].scale, .range = nest[0].range, .nugget = nugget, .nest = nest, .singular = singular };
}

/// MDATA= (p.9318-9319): one row per nesting; SCALE, RANGE, FORM required,
/// NUGGET / ANGLE / RATIO / SMOOTH optional (one NUGGET for all rows).
fn readMdata(cx: proc.ProcCtx, l: usize, name: []const u8, label: []const u8, singular: ?f64) diag.Error!Model {
    const a = cx.arena;
    const md = cx.lib.find(name) orelse return cx.diags.fail(error.ParseError, l, "PROC SIM2D: MDATA= data set {s} not found", .{name});
    const want = [_][]const u8{ "scale", "range", "form", "nugget", "angle", "ratio", "smooth" };
    var col: [7]?usize = undefined;
    for (want, &col) |w, *c| {
        c.* = md.indexOf(w);
        if (c.*) |ci| if ((md.columns.items[ci].type == .char) != std.mem.eql(u8, w, "form"))
            return cx.diags.fail(error.ParseError, l, "PROC SIM2D: MDATA= variable {s} has the wrong type (FORM is character, the others numeric)", .{w});
    }
    if (col[0] == null or col[1] == null or col[2] == null) return cx.diags.fail(error.ParseError, l, "PROC SIM2D: the MDATA= data set must contain SCALE, RANGE and FORM", .{});
    const n = md.rows.items.len;
    if (n == 0) return proc.failGap(cx.diags, l, "PROC SIM2D: an empty MDATA= data set is not verified", .{});
    if ((col[4] == null) != (col[5] == null)) return proc.failGap(cx.diags, l, "PROC SIM2D: an MDATA= data set with only one of ANGLE and RATIO is not verified", .{});
    const sc = try a.alloc(f64, n);
    const rg = try a.alloc(f64, n);
    const fm = try a.alloc(Form, n);
    const an: ?[]f64 = if (col[4] != null) try a.alloc(f64, n) else null;
    const ra: ?[]f64 = if (col[5] != null) try a.alloc(f64, n) else null;
    const smv: ?[]f64 = if (col[6] != null) try a.alloc(f64, n) else null;
    var smooth_n: usize = 0;
    for (md.rows.items, 0..) |row, q| {
        sc[q] = row[col[0].?].num;
        rg[q] = row[col[1].?].num;
        const ftxt = std.mem.trim(u8, row[col[2].?].str, " ");
        fm[q] = formOf(ftxt) orelse return cx.diags.fail(error.ParseError, l, "PROC SIM2D: unknown FORM value {s} in the MDATA= data set", .{ftxt});
        if (an) |v| v[q] = row[col[4].?].num;
        if (ra) |v| v[q] = row[col[5].?].num;
        if (fm[q] == .mat) if (smv) |v| {
            v[smooth_n] = row[col[6].?].num;
            smooth_n += 1;
        };
        if (std.math.isNan(sc[q]) or std.math.isNan(rg[q]) or (an != null and (std.math.isNan(an.?[q]) or std.math.isNan(ra.?[q]))))
            return proc.failGap(cx.diags, l, "PROC SIM2D: missing parameter values in the MDATA= data set are not verified", .{});
    }
    var nug: f64 = 0;
    if (col[3]) |ci| {
        nug = md.rows.items[0][ci].num;
        for (md.rows.items) |row| if (row[ci].num != nug) return proc.failGap(cx.diags, l, "PROC SIM2D: differing NUGGET values across MDATA= rows are not verified", .{});
        if (!(nug >= 0)) return proc.failGap(cx.diags, l, "PROC SIM2D: a missing or negative MDATA= NUGGET is not verified", .{});
    }
    const sm_list: ?[]const f64 = if (smv) |v| v[0..smooth_n] else null;
    return buildModel(cx, l, label, sc, rg, fm, an, ra, sm_list, nug, singular);
}

/// Explicit MEAN (p.9325): `c0 +- c1*x +- c2*y +- c3*x*x +- c4*y*y +- c5*x*y`
/// in any order (SAS 9.4 run: `y*x` accepted). SAS 9.4 run: a name other
/// than X / Y is ERROR 22-322 (rc 1); a bare `x` term (no coefficient) runs
/// in SAS but its value is not verified (loud gap).
fn quadratic(cx: proc.ProcCtx, l: usize, t: []const Tok, start: usize, end: usize) diag.Error![6]f64 {
    var b = [6]f64{ 0, 0, 0, 0, 0, 0 };
    var seen = [6]bool{ false, false, false, false, false, false };
    var j = start;
    if (j >= end) return cx.diags.fail(error.ParseError, l, "PROC SIM2D: the MEAN statement needs a quadratic form or QDATA=", .{});
    var first = true;
    while (j < end) {
        var neg = false;
        if (at(t, j, .plus) or at(t, j, .minus)) {
            neg = at(t, j, .minus);
            j += 1;
        } else if (!first) return invalid(cx, t, j);
        first = false;
        if (at(t, j, .name)) {
            if (eq(t[j].text, "x") or eq(t[j].text, "y")) return proc.failGap(cx.diags, l, "PROC SIM2D: a MEAN term without a numeric coefficient is not verified", .{});
            return cx.diags.fail(error.ParseError, l, "Syntax error, expecting one of the following: a numeric constant, a datetime constant, +, -, X, Y.", .{});
        }
        if (!at(t, j, .number)) return invalid(cx, t, j);
        var v = std.fmt.parseFloat(f64, t[j].text) catch return invalid(cx, t, j);
        if (neg) v = -v;
        j += 1;
        var nx: usize = 0;
        var ny: usize = 0;
        while (at(t, j, .star)) {
            if (!at(t, j + 1, .name)) return invalid(cx, t, j + 1);
            const nm = t[j + 1].text;
            if (eq(nm, "x")) nx += 1 else if (eq(nm, "y")) ny += 1 else return cx.diags.fail(error.ParseError, l, "Syntax error, expecting one of the following: X, Y.", .{});
            j += 2;
        }
        const slot: usize = if (nx == 0 and ny == 0) 0 else if (nx == 1 and ny == 0) 1 else if (nx == 0 and ny == 1) 2 else if (nx == 2 and ny == 0) 3 else if (nx == 0 and ny == 2) 4 else if (nx == 1 and ny == 1) 5 else return cx.diags.fail(error.ParseError, l, "PROC SIM2D: the MEAN statement allows terms up to second order", .{});
        if (seen[slot]) return proc.failGap(cx.diags, l, "PROC SIM2D: a repeated MEAN term is not verified", .{});
        seen[slot] = true;
        b[slot] = v;
    }
    return b;
}

/// MEAN QDATA= <CONST= CX= CY= CXX= CYY= CXY=> (p.9325-9326): named
/// variables, else the default names, else 0.
fn readQdata(cx: proc.ProcCtx, l: usize, t: []const Tok, start: usize, end: usize) diag.Error![6]f64 {
    var j = start;
    const name = try dsName(cx, t, &j);
    if (at(t, j, .lparen)) return proc.failGap(cx.diags, l, "PROC SIM2D: data set options on QDATA= are not implemented", .{});
    const qd = cx.lib.find(name) orelse return cx.diags.fail(error.ParseError, l, "PROC SIM2D: QDATA= data set {s} not found", .{name});
    const keys = [_][]const u8{ "const", "cx", "cy", "cxx", "cyy", "cxy" };
    var names: [6]?[]const u8 = .{ keys[0], keys[1], keys[2], keys[3], keys[4], keys[5] };
    var named: [6]bool = .{ false, false, false, false, false, false };
    var any = false;
    while (j < end) {
        if (!at(t, j, .name) or !at(t, j + 1, .eq) or !at(t, j + 2, .name)) return invalid(cx, t, j);
        const k = t[j].text;
        const slot = for (keys, 0..) |kk, q| {
            if (eq(k, kk)) break q;
        } else return invalid(cx, t, j);
        names[slot] = t[j + 2].text;
        named[slot] = true;
        any = true;
        j += 3;
    }
    // SAS 9.4 run: QDATA= alone gives this NOTE (text as SAS prints it).
    if (!any) try cx.diags.note(l, "For one or more MEAN statements, the a QDATA= specification was given, but no variables names were given. Default variables names of CONST, CX, CY, etc. are assumed.", .{});
    // SAS 9.4 run, unlike p.9325's text: once any CONST=..CXY= name is
    // given, the unnamed coefficients are 0 even when a default-named
    // variable exists (QDATA=(const cx cy) with CONST=CY = MEAN 0.2).
    if (any) for (&names, named) |*n, k| {
        if (!k) n.* = null;
    };
    if (qd.rows.items.len == 0) return proc.failGap(cx.diags, l, "PROC SIM2D: an empty QDATA= data set is not verified", .{});
    // SAS 9.4 run: with two observations the first one is used, silently.
    var b = [6]f64{ 0, 0, 0, 0, 0, 0 };
    for (names, 0..) |nn, q| {
        const n = nn orelse continue;
        const ci = qd.indexOf(n) orelse continue;
        if (qd.columns.items[ci].type != .num) return cx.diags.fail(error.ParseError, l, "PROC SIM2D: QDATA= variable {s} must be numeric", .{n});
        b[q] = qd.rows.items[0][ci].num;
        if (std.math.isNan(b[q])) return proc.failGap(cx.diags, l, "PROC SIM2D: a missing QDATA= coefficient is not verified", .{});
    }
    return b;
}

pub fn parse(cx: proc.ProcCtx, t: []const Tok) diag.Error!Spec {
    const a = cx.arena;
    const gap = proc.failGap;
    var s: Spec = .{ .input = undefined };
    var data_name: ?[]const u8 = null;
    var qualified: ?usize = null;
    var i: usize = 2;
    while (i < t.len and !at(t, i, .semicolon) and !at(t, i, .eof)) {
        if (!at(t, i, .name)) return invalid(cx, t, i);
        const o = t[i].text;
        const valued = at(t, i + 1, .eq);
        if (eq(o, "data") and valued) {
            var j = i + 2;
            data_name = try dsName(cx, t, &j);
            if (j == i + 5) qualified = i + 2;
            if (at(t, j, .lparen)) j = proc.skipParen(t, j);
            i = j;
        } else if (eq(o, "outsim") and valued) {
            var j = i + 2;
            s.outsim = try dsName(cx, t, &j);
            if (at(t, j, .lparen)) return gap(cx.diags, t[j].line, "PROC SIM2D: data set options on OUTSIM= are not implemented", .{});
            i = j;
        } else if (eq(o, "plots") or eq(o, "plot")) {
            // SAS 9.4 runs (STAT-SIM2D-003): PLOT= is accepted as PLOTS=.
            if (valued and at(t, i + 2, .name) and eq(t[i + 2].text, "none") and !at(t, i + 3, .lparen)) {
                i += 3;
            } else return gap(cx.diags, t[i].line, "PROC SIM2D: PLOTS= requests other than PLOTS=NONE are not implemented (STAT-SIM2D-008)", .{});
        } else if (valued) {
            return invalid(cx, t, i);
        } else if (eq(o, "noprint")) {
            s.noprint = true;
            i += 1;
        } else if (eq(o, "narrow")) {
            s.narrow = true;
            i += 1;
        } else if (eq(o, "idnum")) {
            s.idnum = true;
            i += 1;
        } else if (eq(o, "idglobal")) {
            // p.9304: IDGLOBAL / IDNUM only label plot observations (plots
            // are a gap here); OUTSIM= carries no observation label.
            i += 1;
        } else return invalid(cx, t, i);
    }
    if (!at(t, i, .semicolon)) return invalid(cx, t, i);
    // p.9304: DATA= is needed for BY, COORDINATES or any VAR=; SAS 9.4 run:
    // an unconditional-only step without DATA= ignores _LAST_.
    const need_data = data_name != null or needsData(t, i + 1);
    if (need_data) {
        const raw = (if (data_name) |n| cx.lib.find(n) else proc.lastDataset(cx.lib)) orelse return cx.diags.fail(error.ParseError, line(t, 0), "PROC SIM2D: input data set {s} not found", .{data_name orelse "_LAST_"});
        var folded: std.ArrayList(Tok) = .empty;
        if (qualified) |q| {
            try folded.appendSlice(a, t[0..q]);
            try folded.append(a, .{ .tag = .name, .text = data_name.?, .line = t[q].line });
            try folded.appendSlice(a, t[q + 3 ..]);
        }
        s.input = try proc.procInputObs(a, raw, if (qualified != null) folded.items else t, cx.diags);
    } else s.input = null;
    const ds: *Dataset = if (s.input) |in| in.ds else undefined;
    var sims: std.ArrayList(Sim) = .empty;

    var bys: by.Statements = .{};
    var have_coord = false;
    var have_grid = false;
    var have_id = false;
    i += 1;
    while (i < t.len and !at(t, i, .eof)) {
        if (at(t, i, .semicolon)) {
            i += 1;
            continue;
        }
        var end = i;
        while (end < t.len and !at(t, end, .semicolon) and !at(t, end, .eof)) end += 1;
        if (!at(t, i, .name)) return invalid(cx, t, i);
        var label: ?[]const u8 = null;
        if (at(t, i + 1, .colon)) {
            // SAS 9.4 run: a label longer than 32 characters is an ERROR
            // while the step still runs; that mixed outcome is not modelled.
            if (t[i].text.len > 32) return gap(cx.diags, t[i].line, "PROC SIM2D: a statement label longer than 32 characters is not implemented", .{});
            label = t[i].text;
            i += 2;
            if (!at(t, i, .name) or !(eq(t[i].text, "simulate") or eq(t[i].text, "sim")))
                return gap(cx.diags, t[i - 2].line, "PROC SIM2D: labels on statements other than SIMULATE are not implemented", .{});
        }
        const word = t[i].text;
        const l = t[i].line;
        if (eq(word, "run") or eq(word, "quit")) {
            if (end != i + 1) return invalid(cx, t, i + 1);
        } else if (eq(word, "by")) {
            // p.9310: only the last BY statement is used.
            var j = i;
            try bys.read(a, t, &j);
        } else if (eq(word, "coordinates") or eq(word, "coord")) {
            // p.9310: only one COORDINATES statement is allowed.
            if (have_coord) return cx.diags.fail(error.ParseError, l, "PROC SIM2D: only one COORDINATES statement is allowed", .{});
            have_coord = true;
            var got: [2]bool = .{ false, false };
            var j = i + 1;
            while (j < end) {
                if (!at(t, j, .name) or !at(t, j + 1, .eq)) return invalid(cx, t, j);
                const k = t[j].text;
                j += 2;
                if (eq(k, "xc") or eq(k, "xcoord")) {
                    s.x_col = try varRef(cx, ds, t, &j, "XC=");
                    got[0] = true;
                } else if (eq(k, "yc") or eq(k, "ycoord")) {
                    s.y_col = try varRef(cx, ds, t, &j, "YC=");
                    got[1] = true;
                } else return invalid(cx, t, j - 2);
            }
            if (!got[0] or !got[1]) return cx.diags.fail(error.ParseError, l, "PROC SIM2D: the COORDINATES statement requires both XC= and YC=", .{});
        } else if (eq(word, "grid")) {
            // p.9311: a single GRID statement is required.
            if (have_grid) return gap(cx.diags, l, "PROC SIM2D: more than one GRID statement is not verified", .{});
            have_grid = true;
            var j = i + 1;
            var gx: ?[]const f64 = null;
            var gy: ?[]const f64 = null;
            var npts: ?Npts = null;
            var gdata: ?[]const u8 = null;
            var gxc: ?[]const u8 = null;
            var gyc: ?[]const u8 = null;
            while (j < end) {
                if (at(t, j, .slash)) {
                    // p.9313: LABEL<(ALL)>=('..' ...) only tags grid points in
                    // simulation plots; SAS 9.4 run (STAT-SIM2D-003): the
                    // simulation and OUTSIM= are unchanged by it.
                    // ponytail: parsed and dropped while plots are a gap (STAT-SIM2D-008).
                    j += 1;
                    if (!at(t, j, .name) or !eq(t[j].text, "label")) return invalid(cx, t, j);
                    j += 1;
                    if (at(t, j, .lparen)) {
                        if (!at(t, j + 1, .name) or !eq(t[j + 1].text, "all") or !at(t, j + 2, .rparen)) return invalid(cx, t, j);
                        j += 3;
                    }
                    if (!at(t, j, .eq) or !at(t, j + 1, .lparen)) return invalid(cx, t, j);
                    j += 2;
                    while (at(t, j, .string) or at(t, j, .comma)) j += 1;
                    if (!at(t, j, .rparen) or j + 1 != end) return invalid(cx, t, j);
                    break;
                }
                if (!at(t, j, .name) or !at(t, j + 1, .eq)) return invalid(cx, t, j);
                const k = t[j].text;
                j += 2;
                if (eq(k, "x")) {
                    gx = try gridList(cx, t, &j, end, "X=");
                } else if (eq(k, "y")) {
                    gy = try gridList(cx, t, &j, end, "Y=");
                } else if (eq(k, "npts")) {
                    if (at(t, j, .name) and eq(t[j].text, "all")) {
                        npts = .all;
                        j += 1;
                    } else {
                        const v = try number(cx, t, &j, "NPTS=");
                        // SAS 9.4 runs: NPTS=2.5 is ERROR 22-322, NPTS=1 / 0
                        // "The parameter value 1 is less than the minimum allowed value of 2."
                        if (v != @trunc(v)) return cx.diags.fail(error.ParseError, l, "PROC SIM2D: NPTS= expects an integer constant or ALL", .{});
                        if (v < 2) return cx.diags.fail(error.ParseError, l, "The parameter value {d} is less than the minimum allowed value of 2.", .{v});
                        if (v > 100_000) return gap(cx.diags, l, "PROC SIM2D: NPTS= above 100000 is not implemented", .{});
                        npts = .{ .count = @intFromFloat(v) };
                    }
                } else if (eq(k, "griddata") or eq(k, "gdata")) {
                    gdata = try dsName(cx, t, &j);
                    if (at(t, j, .lparen)) return gap(cx.diags, l, "PROC SIM2D: data set options on GRIDDATA= are not implemented", .{});
                } else if (eq(k, "xc") or eq(k, "yc") or eq(k, "xcoord") or eq(k, "ycoord")) {
                    // SAS 9.4 run: GRID XC=(gx) is ERROR 22-322 "Expecting a name."
                    if (!at(t, j, .name)) return cx.diags.fail(error.ParseError, line(t, j), "PROC SIM2D: GRID {s}= expects a variable name", .{k});
                    if (k[0] == 'x' or k[0] == 'X') gxc = t[j].text else gyc = t[j].text;
                    j += 1;
                } else return invalid(cx, t, j - 2);
            }
            if (gdata) |gn| {
                // SAS 9.4 runs: GRIDDATA= with X=/Y= or without XC=/YC= is a
                // syntax error for the step.
                if (gx != null or gy != null) return cx.diags.fail(error.ParseError, l, "PROC SIM2D: GRIDDATA= cannot be combined with X= or Y=", .{});
                if (gxc == null or gyc == null) return cx.diags.fail(error.ParseError, l, "PROC SIM2D: GRIDDATA= requires both XC= and YC=", .{});
                const gd = cx.lib.find(gn) orelse return cx.diags.fail(error.ParseError, l, "PROC SIM2D: GRIDDATA= data set {s} not found", .{gn});
                var cols: [2]usize = undefined;
                for ([2][]const u8{ gxc.?, gyc.? }, &cols) |n, *c| {
                    c.* = gd.indexOf(n) orelse return cx.diags.fail(error.ParseError, l, "PROC SIM2D: variable {s} not found in GRIDDATA= data set", .{n});
                    if (gd.columns.items[c.*].type != .num) return cx.diags.fail(error.ParseError, l, "PROC SIM2D: GRIDDATA= variable {s} must be numeric", .{n});
                }
                // SAS 9.4 runs: rows with a missing coordinate are skipped
                // with one WARNING (no usable row: this ERROR); a repeated
                // point keeps its first row.
                var valid: std.ArrayList([2]f64) = .empty;
                var miss: usize = 0;
                for (gd.rows.items) |row| {
                    const p = [2]f64{ row[cols[0]].num, row[cols[1]].num };
                    if (std.math.isNan(p[0]) or std.math.isNan(p[1])) {
                        miss += 1;
                    } else try valid.append(a, p);
                }
                if (miss > 0) try cx.diags.warn(l, "The XCOORD and/or YCOORD variable(s) in the GRID statement contains {d} missing value(s). Corresponding grid point(s) will be skipped.", .{miss});
                if (valid.items.len == 0) return cx.diags.fail(error.ParseError, l, "No nonmissing values for the XC and/or YC variable(s) in the GDATA= data set.", .{});
                const pts = try uniquePoints(a, valid.items);
                // p.9311 + SAS 9.4 runs: NPTS=n with two usable rows (also
                // after skipped missing rows) is the linear grid, with one
                // distinct point that point; other row counts ignore NPTS=,
                // as does NPTS=ALL.
                s.points = pts;
                if (npts) |np| switch (np) {
                    .all => {},
                    .count => |n| if (valid.items.len == 2 and pts.len == 2) {
                        s.points = try linear(a, .{ pts[0], pts[1] }, n);
                    } else if (valid.items.len > 2 and pts.len <= 2) {
                        return gap(cx.diags, l, "PROC SIM2D: GRID NPTS=number with a GRIDDATA= data set whose repeated rows leave one or two points is not verified", .{});
                    },
                };
            } else {
                if (gxc != null or gyc != null) return cx.diags.fail(error.ParseError, l, "PROC SIM2D: GRID XC=/YC= require GRIDDATA=", .{});
                if (gx == null or gy == null) return cx.diags.fail(error.ParseError, l, "PROC SIM2D: the GRID statement requires both X= and Y= (or GRIDDATA=)", .{});
                s.points = try gridPoints(cx, l, gx.?, gy.?, npts);
                s.gx = try dedup(a, gx.?);
                s.gy = try dedup(a, gy.?);
            }
        } else if (eq(word, "simulate") or eq(word, "sim")) {
            // p.9302: any number of SIMULATE statements; SAS 9.4 run: an
            // unlabelled one is SIM<k> by its position, duplicates allowed.
            var sm: Sim = .{ .label = label orelse try std.fmt.allocPrint(a, "SIM{d}", .{sims.items.len + 1}) };
            var got_nr = false;
            var got_seed = false;
            var scales: ?[]const f64 = null;
            var ranges: ?[]const f64 = null;
            var forms: ?[]const Form = null;
            var angles: ?[]const f64 = null;
            var ratios: ?[]const f64 = null;
            var smooths: ?[]const f64 = null;
            var nugget: ?f64 = null;
            var mdata: ?[]const u8 = null;
            var j = i + 1;
            while (j < end) {
                if (!at(t, j, .name)) return invalid(cx, t, j);
                const k = t[j].text;
                if (eq(k, "storeselect") or eq(k, "ssel")) return gap(cx.diags, l, "PROC SIM2D: SIMULATE STORESELECT is not implemented (it needs the RESTORE item store, STAT-VARIOGRAM-013)", .{});
                if (!at(t, j + 1, .eq)) return invalid(cx, t, j);
                j += 2;
                if (eq(k, "var")) {
                    sm.var_col = try varRef(cx, ds, t, &j, "VAR=");
                } else if (eq(k, "numreal") or eq(k, "numr") or eq(k, "nr")) {
                    // SAS 9.4 runs: 1.5 -> 1 realization, 0 and 0.5 -> 0.
                    const v = try number(cx, t, &j, "NUMREAL=");
                    if (v < 0) return gap(cx.diags, l, "PROC SIM2D: a negative NUMREAL= value is not verified", .{});
                    if (v > 2147483646) return gap(cx.diags, l, "PROC SIM2D: NUMREAL= values above 2147483646 are not verified", .{});
                    sm.numreal = @intFromFloat(@trunc(v));
                    got_nr = true;
                } else if (eq(k, "seed")) {
                    const sl = line(t, j);
                    const v = try number(cx, t, &j, "SEED=");
                    // SAS 9.4 run: SEED=1.5 is ERROR 22-322 for the step.
                    if (v != @trunc(v)) return cx.diags.fail(error.ParseError, sl, "PROC SIM2D: SEED= expects an integer constant", .{});
                    if (v > 2147483646) return gap(cx.diags, sl, "PROC SIM2D: SEED= values above 2147483646 are not verified", .{});
                    // SAS 9.4 runs: SEED=0 and SEED=-5 take the clock.
                    sm.seed = if (v <= 0) clock.clockSeed() else @intFromFloat(v);
                    got_seed = true;
                } else if (eq(k, "scale") or eq(k, "range") or eq(k, "angle") or eq(k, "ratio") or eq(k, "smooth")) {
                    // p.9317-9321: one value or a parenthesised nested list.
                    // ponytail: a repeated option is not verified (SAS 9.4
                    // run: SCALE= twice gave an inconsistent nesting count).
                    const slot: *?[]const f64 = if (eq(k, "scale")) &scales else if (eq(k, "range")) &ranges else if (eq(k, "angle")) &angles else if (eq(k, "ratio")) &ratios else &smooths;
                    if (slot.* != null) return gap(cx.diags, l, "PROC SIM2D: a repeated SIMULATE {s}= option is not verified", .{k});
                    slot.* = try numList(cx, t, &j, k);
                } else if (eq(k, "nugget")) {
                    nugget = try number(cx, t, &j, "NUGGET=");
                    if (nugget.? < 0) return cx.diags.fail(error.ParseError, l, "PROC SIM2D: NUGGET= must be nonnegative", .{});
                } else if (eq(k, "form")) {
                    var fl: std.ArrayList(Form) = .empty;
                    const paren = at(t, j, .lparen);
                    if (paren) j += 1;
                    while (true) {
                        if (!at(t, j, .name)) return invalid(cx, t, j);
                        try fl.append(a, formOf(t[j].text) orelse return cx.diags.fail(error.ParseError, l, "PROC SIM2D: unknown FORM= value {s}", .{t[j].text}));
                        j += 1;
                        if (!paren) break;
                        if (at(t, j, .comma)) j += 1;
                        if (at(t, j, .rparen)) {
                            j += 1;
                            break;
                        }
                    }
                    forms = fl.items;
                } else if (eq(k, "singular")) {
                    const v = try number(cx, t, &j, "SINGULAR=");
                    if (!(v > 0)) return gap(cx.diags, l, "PROC SIM2D: a nonpositive SINGULAR= value is not verified", .{});
                    sm.model.singular = v;
                } else if (eq(k, "mdata")) {
                    mdata = try dsName(cx, t, &j);
                    if (at(t, j, .lparen)) return gap(cx.diags, l, "PROC SIM2D: data set options on MDATA= are not implemented", .{});
                } else return invalid(cx, t, j - 2);
            }
            // SAS 9.4 run: no default; the step stops with this ERROR.
            if (!got_nr) return cx.diags.fail(error.ParseError, l, "No NUMREAL= value was given.", .{});
            // SAS 9.4 runs: without SEED= successive runs differ (clock).
            // SAS 9.4 run: each SIMULATE has its own stream from its SEED=;
            // a second SIMULATE without SEED= differs between runs.
            if (!got_seed) sm.seed = clock.clockSeed();
            if (mdata) |mn| {
                // SAS 9.4 run: MDATA= plus explicit parameters is this ERROR.
                if (scales != null or ranges != null or forms != null or angles != null or ratios != null or smooths != null or nugget != null)
                    return cx.diags.fail(error.ParseError, l, "For SIMULATE statement {s}, an MDATA= specification and an explicit covariance model parameter(s) (was)  were given. Only one type of specification is allowed.", .{sm.label});
                sm.model = try readMdata(cx, l, mn, sm.label, sm.model.singular);
            } else {
                sm.model = try buildModel(cx, l, sm.label, scales, ranges, forms, angles, ratios, smooths, nugget orelse 0, sm.model.singular);
            }
            try sims.append(a, sm);
        } else if (eq(word, "mean")) {
            if (sims.items.len == 0) return cx.diags.fail(error.ParseError, l, "PROC SIM2D: a MEAN statement must follow a SIMULATE statement", .{});
            const cur = &sims.items[sims.items.len - 1];
            if (cur.have_mean) return gap(cx.diags, l, "PROC SIM2D: more than one MEAN statement for one SIMULATE statement is not verified", .{});
            cur.have_mean = true;
            if (at(t, i + 1, .name) and eq(t[i + 1].text, "qdata") and at(t, i + 2, .eq)) {
                cur.quad = try readQdata(cx, l, t, i + 3, end);
            } else {
                cur.quad = try quadratic(cx, l, t, i + 1, end);
                // A constant-only MEAN keeps the 001 constant path bit-exact.
                const q = cur.quad.?;
                if (q[1] == 0 and q[2] == 0 and q[3] == 0 and q[4] == 0 and q[5] == 0) {
                    cur.mean = q[0];
                    cur.quad = null;
                }
            }
        } else if (eq(word, "id")) {
            // p.9314: only one ID variable; it only labels plots.
            if (have_id) return gap(cx.diags, l, "PROC SIM2D: more than one ID statement is not verified", .{});
            have_id = true;
            if (s.input == null) return gap(cx.diags, l, "PROC SIM2D: an ID statement without an input data set is not verified", .{});
            if (end != i + 2 or !at(t, i + 1, .name)) return cx.diags.fail(error.ParseError, l, "PROC SIM2D: the ID statement names exactly one variable", .{});
            s.id_col = ds.indexOf(t[i + 1].text) orelse return cx.diags.fail(error.ParseError, l, "PROC SIM2D: ID variable {s} not found", .{t[i + 1].text});
        } else if (eq(word, "restore")) {
            return gap(cx.diags, l, "PROC SIM2D: the RESTORE statement is not implemented (it reads PROC VARIOGRAM item stores, whose STORE statement is STAT-VARIOGRAM-013)", .{});
        } else if (eq(word, "where")) {
            // Applied to DATA= by procInputObs above.
        } else if (eq(word, "format") or eq(word, "label") or eq(word, "attrib") or eq(word, "freq") or eq(word, "weight")) {
            return gap(cx.diags, l, "PROC SIM2D: a {s} statement inside the step is not implemented", .{word});
        } else if (parser.isMidStepSkippable(word)) {
            try parser.noteUnexecuted(cx.diags, t[i..end]);
        } else return invalid(cx, t, i);
        i = end + 1;
    }
    // SAS 9.4 run (DATA= given, unconditional SIMULATE only): this ERROR.
    if (s.input != null and !have_coord) return cx.diags.fail(error.ParseError, line(t, 0), "A COORDINATE statement is required.", .{});
    if (!have_grid) return cx.diags.fail(error.ParseError, line(t, 0), "PROC SIM2D: a GRID statement is required", .{});
    if (sims.items.len == 0) return cx.diags.fail(error.ParseError, line(t, 0), "PROC SIM2D: a SIMULATE statement is required", .{});
    // SAS 9.4 run: no MEAN statement is bit-identical to MEAN 0 (Sim.mean).
    s.sims = sims.items;
    if (s.input == null) return s;
    const pb = try bys.resolve(a, ds, cx.diags);
    const bcols = try a.alloc(usize, pb.names.len);
    for (pb.names, bcols) |n, *c| c.* = ds.indexOf(n).?;
    s.by_cols = bcols;
    s.by_desc = pb.desc;
    s.notsorted = pb.notsorted;
    return s;
}

/// Gaussian covariance (p.9330 / ch.131) with the nugget at h = 0.
pub fn cov(m: Model, h: f64) f64 {
    if (m.nest.len > 0) return covXY(m, h, 0);
    return m.scale * @exp(-(h * h) / (m.range * m.range)) + (if (h == 0) m.nugget else 0);
}

/// Correlation of one structure at scaled distance h (ch.74 pp.5453-5460,
/// covariance = sill - semivariance).
fn rho(f: Form, h: f64, a: f64) f64 {
    const s = h / a;
    return switch (f) {
        .gau => @exp(-(h * h) / (a * a)),
        .exp => @exp(-s),
        .sph => if (s < 1) 1 - 1.5 * s + 0.5 * s * s * s else 0,
        .cub => if (s < 1) 1 - 7 * s * s + 8.75 * s * s * s - 3.5 * std.math.pow(f64, s, 5) + 0.75 * std.math.pow(f64, s, 7) else 0,
        .pen => if (s < 1) 1 - 1.875 * s + 1.25 * s * s * s - 0.375 * std.math.pow(f64, s, 5) else 0,
        .she => if (s == 0) 1 else @sin(std.math.pi * s) / (std.math.pi * s),
        // ponytail: never reached; Matern simulation is a gap before any run.
        .mat => unreachable,
    };
}

/// Covariance between two locations separated by (dx, dy), STAT-SIM2D-004:
/// nested structures add up, the nugget adds at zero separation; a
/// structure with RATIO= < 1 measures the separation along its major axis
/// (ANGLE= degrees clockwise from north) and scales the minor-axis part by
/// 1/RATIO (ch.74 "Anisotropic Models").
pub fn covXY(m: Model, dx: f64, dy: f64) f64 {
    if (m.nest.len == 0) return cov(m, std.math.hypot(dx, dy));
    var c: f64 = 0;
    for (m.nest) |st| {
        var h = std.math.hypot(dx, dy);
        if (st.ratio != 1) {
            const th = st.angle * std.math.pi / 180.0;
            const major = dx * @sin(th) + dy * @cos(th);
            const minor = (dx * @cos(th) - dy * @sin(th)) / st.ratio;
            h = std.math.hypot(major, minor);
        }
        c += st.scale * rho(st.form, h, st.range);
    }
    return c + (if (dx == 0 and dy == 0) m.nugget else 0);
}

/// The quadratic mean at (x, y), p.9325.
pub fn meanAt(b: [6]f64, x: f64, y: f64) f64 {
    return b[0] + b[1] * x + b[2] * y + b[3] * x * x + b[4] * y * y + b[5] * x * y;
}

pub const Point = struct { x: f64, y: f64, z: f64 };

pub const Conditional = struct {
    mean: []f64,
    /// Lower Cholesky factor of the conditional covariance, m x m row-major.
    chol: []f64,
    /// Cholesky pivot (conditional variance given the data and the earlier
    /// grid points) per grid point, as computed.
    pivot: []f64,
};

/// Verified held / varying edges of the conditional variance (see below).
pub const zero_max = 9.962e-13;
pub const vary_min = 1.006e-12;

/// SIMULATE SINGULAR= default (p.9320).
pub const singular_default = 1e-8;

/// STAT-SIM2D-005 singular (Data-Data) decision (Computational Details
/// p.9329: an elimination pivot below SINGULAR= x C_z(0)). SAS 9.4 runs on
/// invented data, single isotropic GAUSS model: C_z(0) is the SCALE= (sill)
/// without the nugget (SCALE=1, NUGGET=0.25, duplicate pair, pivot/sill
/// 0.45: SINGULAR=0.4 simulates, 0.5 errors); two points: pivot/sill 9.80E-9
/// errors, 1.027E-8 simulates (sill 2 and 200, plus a far third datum);
/// SINGULAR=1E-6 likewise. With three nearly collinear near points among
/// six, the outcome depends on the data order and does NOT follow the
/// pivots of data-order elimination (the order whose last near pivot is
/// 2.2E-8 errors, the one with 5.4E-9 simulates), so SAS's elimination
/// order is not established. Every symmetric elimination order has its
/// smallest pivot between
///   lo = min_i 1/(C^-1)_ii   (variance of i given all others) and
///   hi = min(max_i 1/(C^-1)_ii, min over pairs of C0 - c_ij^2 / C0),
/// so lo >= tol simulates in any order, hi < tol is singular in any order,
/// and between them is a loud gap (ponytail: SAS's order is unknown). Exact
/// for two points, which covers every verified edge above. Other forms,
/// nested and anisotropic models (STAT-SIM2D-004) are not SAS-checked
/// here: they simulate only when lo clears tol scaled by the whole C(0)
/// diagonal (the largest candidate C_z(0)); anything else is the gap.
const Singularity = enum { ok, singular, unverified };

fn singularity(m: Model, cdd: []const f64, n: usize, mm: ?[2]f64) Singularity {
    if (n == 0) return .ok; // unconditional: no Data-Data matrix
    const sg = m.singular orelse singular_default;
    if (m.nest.len > 0) {
        if (mm) |v| if (v[0] >= sg * cdd[0]) return .ok;
        return .unverified;
    }
    const tol = sg * m.scale;
    if (mm) |v| if (v[0] >= tol) return .ok;
    var hi: f64 = if (mm) |v| v[1] else std.math.inf(f64);
    for (0..n) |i| for (i + 1..n) |j| {
        const c0 = cdd[i * n + i];
        const c = cdd[i * n + j];
        hi = @min(hi, c0 - c * c / c0);
    };
    return if (hi < tol) .singular else .unverified;
}

/// min_i and max_i of 1/(C^-1)_ii from the lower Cholesky factor L.
fn minMaxCondVar(a: A, l: []const f64, n: usize) ![2]f64 {
    const inv = try a.alloc(f64, n);
    var lo = std.math.inf(f64);
    var hi = -std.math.inf(f64);
    for (0..n) |i| {
        // Column i of L^-1 (forward substitution); (C^-1)_ii = sum_k x_k^2.
        @memset(inv, 0);
        inv[i] = 1 / l[i * n + i];
        var q = inv[i] * inv[i];
        for (i + 1..n) |k| {
            var sm: f64 = 0;
            for (i..k) |j| sm += l[k * n + j] * inv[j];
            inv[k] = -sm / l[k * n + k];
            q += inv[k] * inv[k];
        }
        lo = @min(lo, 1 / q);
        hi = @max(hi, 1 / q);
    }
    return .{ lo, hi };
}

/// The conditional distribution of the grid given the data (simple kriging
/// with known mean, p.9328), or null when C_dd is singular.
pub fn conditional(a: A, m: Model, mu: f64, pts: []const Point, grid: []const [2]f64) !?Conditional {
    return conditionalQ(a, m, mu, null, pts, grid);
}

/// `conditional` with an optional quadratic mean (STAT-SIM2D-004): simple
/// kriging of the residuals z - mu(s), added back to mu(grid).
pub fn conditionalQ(a: A, m: Model, mu0: f64, quad: ?[6]f64, pts: []const Point, grid: []const [2]f64) !?Conditional {
    const n = pts.len;
    const g = grid.len;
    const cdd = try a.alloc(f64, n * n);
    // STAT-SIM2D-005 SAS runs: with NUGGET > 0, duplicate data locations
    // simulate, so the nugget sits on the diagonal only.
    var m0 = m;
    m0.nugget = 0;
    for (pts, 0..) |p, r| for (pts, 0..) |q, c| {
        cdd[r * n + c] = covXY(if (r == c) m else m0, p.x - q.x, p.y - q.y);
    };
    // Cholesky of C_dd in data order (no early exit: see `singularity`).
    const ld = try a.alloc(f64, n * n);
    @memset(ld, 0);
    var broke = false;
    for (0..n) |jj| {
        var d = cdd[jj * n + jj];
        for (0..jj) |k| d -= ld[jj * n + k] * ld[jj * n + k];
        if (!(d > 0)) {
            broke = true;
            break;
        }
        const ljj = @sqrt(d);
        ld[jj * n + jj] = ljj;
        for (jj + 1..n) |r| {
            var sm = cdd[r * n + jj];
            for (0..jj) |k| sm -= ld[r * n + k] * ld[jj * n + k];
            ld[r * n + jj] = sm / ljj;
        }
    }
    switch (singularity(m, cdd, n, if (broke) null else try minMaxCondVar(a, ld, n))) {
        .ok => {},
        .singular => return null,
        .unverified => return error.UnverifiedSingular,
    }
    // V = L^-1 C_dg (n x g), w = L^-1 (z - mu).
    const v = try a.alloc(f64, n * g);
    const w = try a.alloc(f64, n);
    for (0..n) |r| {
        for (grid, 0..) |q, c| {
            var sm = covXY(m, pts[r].x - q[0], pts[r].y - q[1]);
            for (0..r) |k| sm -= ld[r * n + k] * v[k * g + c];
            v[r * g + c] = sm / ld[r * n + r];
        }
        var sm = pts[r].z - (if (quad) |b| meanAt(b, pts[r].x, pts[r].y) else mu0);
        for (0..r) |k| sm -= ld[r * n + k] * w[k];
        w[r] = sm / ld[r * n + r];
    }
    const mean = try a.alloc(f64, g);
    const cg = try a.alloc(f64, g * g);
    for (0..g) |c| {
        var sm = if (quad) |b| meanAt(b, grid[c][0], grid[c][1]) else mu0;
        for (0..n) |k| sm += v[k * g + c] * w[k];
        mean[c] = sm;
        for (0..g) |e| {
            var x = covXY(m, grid[c][0] - grid[e][0], grid[c][1] - grid[e][1]);
            for (0..n) |k| x -= v[k * g + c] * v[k * g + e];
            cg[c * g + e] = x;
        }
    }
    const l = try a.alloc(f64, g * g);
    @memset(l, 0);
    const piv = try a.alloc(f64, g);
    for (0..g) |j| {
        var d = cg[j * g + j];
        for (0..j) |k| d -= l[j * g + k] * l[j * g + k];
        piv[j] = d;
        // SAS 9.4 runs (Gaussian, data "one" of the tests, grid (h,0)):
        // a pivot is held at the kriging value (draw still consumed) when
        // its conditional variance d is small. The cut is ABSOLUTE, not
        // relative to the sill: with SCALE=2, h=6.02e-7 (d=9.9617e-13 as
        // computed here) is held and h=6.05e-7 (d=1.00607e-12) varies; with
        // SCALE=200, h=1e-7 (d=2.755e-12) varies and h=4e-8 (d=4.25e-13) is
        // held. ponytail: only those two edges are verified, so a d strictly
        // between them is a loud gap (error.UnverifiedVariance), not a guess.
        if (!(d > zero_max)) {
            for (j..g) |r| l[r * g + j] = 0;
            continue;
        }
        if (d < vary_min) return error.UnverifiedVariance;
        const ljj = @sqrt(d);
        l[j * g + j] = ljj;
        for (j + 1..g) |r| {
            var sm = cg[r * g + j];
            for (0..j) |k| sm -= l[r * g + k] * l[j * g + k];
            l[r * g + j] = sm / ljj;
        }
    }
    return .{ .mean = mean, .chol = l, .pivot = piv };
}

/// One N(0,1) from the classic stream (two uniforms, cosine branch).
pub fn normal(state: *u64) f64 {
    const ua = fns.classicUniform(state);
    const ub = fns.classicUniform(state);
    return @sqrt(-2.0 * @log(ua)) * @cos(2.0 * std.math.pi * ub);
}

/// One realization: mean + L e with e drawn in grid order.
pub fn realize(a: A, c: Conditional, state: *u64) ![]f64 {
    const g = c.mean.len;
    const e = try a.alloc(f64, g);
    for (e) |*x| x.* = normal(state);
    const out = try a.alloc(f64, g);
    for (0..g) |r| {
        var sm = c.mean[r];
        for (0..r + 1) |k| sm += c.chol[r * g + k] * e[k];
        out[r] = sm;
    }
    return out;
}

fn best(a: A, x: f64) ![]const u8 {
    return std.mem.trim(u8, try format.bestNumW(a, x, 9), " ");
}

fn pad(a: A, out: *Out, n: usize) !void {
    for (0..n) |_| try out.append(a, ' ');
}

fn table(a: A, out: *Out, title: ?[]const u8, center: bool, rows: []const [2][]const u8) !void {
    var lw: usize = 0;
    var vw: usize = 8;
    for (rows) |r| {
        lw = @max(lw, r[0].len);
        vw = @max(vw, r[1].len);
    }
    const total = lw + 4 + vw;
    if (title) |tt| {
        if (center and total > tt.len) try pad(a, out, (total - tt.len) / 2);
        try out.print(a, "{s}\n\n", .{tt});
    }
    for (rows) |r| {
        try out.appendSlice(a, r[0]);
        try pad(a, out, lw - r[0].len + 4 + vw - r[1].len);
        try out.print(a, "{s}\n", .{r[1]});
    }
}

fn formName(f: Form) []const u8 {
    return switch (f) {
        .gau => "Gaussian",
        .exp => "Exponential",
        .sph => "Spherical",
        .cub => "Cubic",
        .pen => "Pentaspherical",
        .she => "Sine Hole Effect",
        .mat => "Matern",
    };
}

/// Effective range (ch.74): sqrt(3)a Gaussian, 3a exponential; none listed
/// for the bounded and sine hole forms (SAS 9.4 runs).
fn effRange(f: Form, r: f64) ?f64 {
    return switch (f) {
        .gau => @sqrt(3.0) * r,
        .exp => 3 * r,
        else => null,
    };
}

/// "Covariance Model Information" (SAS 9.4 runs, STAT-SIM2D-004): one
/// structure = Type / Sill / Range / <Effective Range | Smoothness> /
/// Nugget Effect; nested = "Nested Structure k " rows, Type values padded
/// to the longest type, value column max(12, longest type + 3) wide (fits
/// the four nested SAS layouts observed), title centered; ANGLE= / RATIO=
/// are not listed.
fn modelTable(a: A, out: *Out, title: []const u8, m: Model) !void {
    var rows: std.ArrayList([2][]const u8) = .empty;
    const one = [1]Struct{.{ .form = .gau, .scale = m.scale, .range = m.range }};
    const nest: []const Struct = if (m.nest.len > 0) m.nest else &one;
    if (nest.len == 1) {
        const st = nest[0];
        try rows.append(a, .{ "Type", formName(st.form) });
        try rows.append(a, .{ "Sill", try best(a, st.scale) });
        try rows.append(a, .{ "Range", try best(a, st.range) });
        if (effRange(st.form, st.range)) |e| try rows.append(a, .{ "Effective Range", try best(a, e) });
        if (st.form == .mat) try rows.append(a, .{ "Smoothness", try best(a, st.smooth) });
        try rows.append(a, .{ "Nugget Effect", try best(a, m.nugget) });
        // SAS 9.4 runs: the value column is at least 9 wide (Cubic: 9).
        return modelRows(a, out, title, rows.items, 9);
    }
    var tw: usize = 0;
    for (nest) |st| tw = @max(tw, formName(st.form).len);
    for (nest, 1..) |st, k| {
        const p = try std.fmt.allocPrint(a, "Nested Structure {d} ", .{k});
        const ty = try a.alloc(u8, tw);
        @memset(ty, ' ');
        @memcpy(ty[0..formName(st.form).len], formName(st.form));
        try rows.append(a, .{ try std.mem.concat(a, u8, &.{ p, "Type" }), ty });
        try rows.append(a, .{ try std.mem.concat(a, u8, &.{ p, "Sill" }), try best(a, st.scale) });
        try rows.append(a, .{ try std.mem.concat(a, u8, &.{ p, "Range" }), try best(a, st.range) });
        if (effRange(st.form, st.range)) |e| try rows.append(a, .{ try std.mem.concat(a, u8, &.{ p, "Effective Range" }), try best(a, e) });
    }
    try rows.append(a, .{ "Nugget Effect", try best(a, m.nugget) });
    return modelRows(a, out, title, rows.items, @max(12, tw + 3));
}

fn modelRows(a: A, out: *Out, title: []const u8, rows: []const [2][]const u8, min_vw: usize) !void {
    var lw: usize = 0;
    var vw: usize = min_vw;
    for (rows) |r| {
        lw = @max(lw, r[0].len);
        vw = @max(vw, r[1].len);
    }
    const total = lw + 4 + vw;
    if (total > title.len) try pad(a, out, (total - title.len) / 2);
    try out.print(a, "{s}\n\n", .{title});
    for (rows) |r| {
        try out.appendSlice(a, r[0]);
        try pad(a, out, total - r[0].len - r[1].len);
        try out.print(a, "{s}\n", .{r[1]});
    }
}

pub fn run(cx: proc.ProcCtx, out: *Out, t: []const Tok) diag.Error!void {
    const a = cx.arena;
    const s = try parse(cx, t);
    var groups: []const proc.BySlice = &.{};
    if (s.input) |in| {
        const ds = in.ds;
        if (s.idnum and s.id_col == null) try cx.diags.note(0, "The IDNUM option in the PROC SIM2D statement is ignored if the ID statement is not specified.", .{});
        // Reference run (SAS 9.4): an empty input stops the step.
        if (ds.rows.items.len == 0) {
            try cx.diags.note(0, "No observations were selected from data set {s}.", .{ds.name});
            return cx.diags.fail(error.ExecError, 0, "PROC SIM2D: no observations in the input data set", .{});
        }
        // Reference run: a missing coordinate is an ERROR for the whole step.
        for (ds.rows.items) |row| if (std.math.isNan(row[s.x_col].num) or std.math.isNan(row[s.y_col].num)) {
            return cx.diags.fail(error.ExecError, 0, "One or more missing value(s) were found for the XC= and/or YC= coordinate variable(s) listed in the COORDINATE statement.", .{});
        };
        groups = try by.checkedSlices(a, ds, s.by_cols, s.by_desc, s.notsorted, cx.diags);
    } else {
        // SAS 9.4 run: no input data set, one pass over the SIMULATE list.
        const one = try a.alloc(proc.BySlice, 1);
        one[0] = .{ .rep = null, .rows = &.{} };
        groups = one;
    }
    var sim: ?*Dataset = null;
    if (s.outsim) |name| {
        const o = try a.create(Dataset);
        o.* = Dataset.init(a, name);
        // Reference runs (SAS 9.4 PROC CONTENTS / DICTIONARY): order,
        // lengths and labels; NARROW drops LABEL and VARNAME (p.9330); BY
        // variables last; without an input data set there is no VARNAME and
        // the label reads "Data Set:Unconditional" (no blank, as SAS);
        // with one, VARNAME stays (blank for unconditional rows).
        const has_data = s.input != null;
        const cols = [_][3][]const u8{
            .{ "LABEL", "c", "Label for the SIMULATE Statement" },
            .{ "VARNAME", "c", "Variable Name" },
            .{ "_ITER_", "n", "Simulation Iteration Number" },
            .{ "GXC", "n", "X-coordinate of the grid point" },
            .{ "GYC", "n", "Y-coordinate of the grid point" },
            .{ "SVALUE", "n", "Simulated Value at Grid Point" },
        };
        for (cols, 0..) |c, k| {
            if (s.narrow and k < 2) continue;
            if (k == 1 and !has_data) continue;
            _ = try o.addColumn(c[0], if (c[1][0] == 'c') .char else .num);
            o.setLabel(c[0], c[2]);
        }
        if (!s.narrow) {
            var lw: usize = 1;
            var vw: usize = 8;
            for (s.sims) |sm| {
                lw = @max(lw, sm.label.len);
                if (sm.var_col) |vc| vw = @max(vw, s.input.?.ds.columns.items[vc].name.len);
            }
            o.setLen("LABEL", lw);
            if (has_data) o.setLen("VARNAME", vw);
        }
        o.label = if (has_data) "PROC SIM2D OUTSIM=Data Set: Conditional" else "PROC SIM2D OUTSIM=Data Set:Unconditional";
        if (s.input) |in| for (s.by_cols) |ci| {
            _ = try o.addColumnLike(in.ds.columns.items[ci].name, in.ds.columns.items[ci]);
        };
        sim = o;
    }
    const grid = s.points orelse blk: {
        const g = try a.alloc([2]f64, s.gx.len * s.gy.len);
        for (s.gx, 0..) |x0, ix| for (s.gy, 0..) |y0, iy| {
            g[ix * s.gy.len + iy] = .{ x0, y0 };
        };
        break :blk g;
    };
    // SAS 9.4 runs: every SIMULATE has its own stream from its SEED=, which
    // continues across BY groups (groups outer, SIMULATE statements inner).
    const states = try a.alloc(u64, s.sims.len);
    for (s.sims, states) |sm, *st| st.* = sm.seed;
    const multi = s.sims.len > 1;
    // Checked before any output so no partial listing precedes the gap.
    if (s.input != null and s.by_cols.len > 0) for (groups) |g| for (s.sims) |sm| {
        const vc = sm.var_col orelse continue;
        for (g.rows) |row| {
            if (!std.math.isNan(row[vc].num)) break;
        } else return proc.failGap(cx.diags, 0, "PROC SIM2D: a BY group whose VAR= values are all missing is not verified", .{});
    };
    // ponytail: Matern needs K_nu (not in the tree) and a SAS 9.4 run
    // segfaulted on a 6-point conditional Matern case; loud gap.
    for (s.sims) |sm| for (sm.model.nest) |st| if (st.form == .mat)
        return proc.failGap(cx.diags, 0, "PROC SIM2D: simulation with a MATERN structure is not implemented", .{});
    var first = true;
    for (groups) |g| {
        const rep = if (s.input != null and s.by_cols.len > 0) g.rep else null;
        // One missing-value WARNING per VAR= variable and group.
        var warned: std.ArrayList(usize) = .empty;
        for (s.sims, states) |sm, *state| {
            var pts: std.ArrayList(Point) = .empty;
            var conditional_run = false;
            if (sm.var_col) |vc| {
                const ds = s.input.?.ds;
                var missing: usize = 0;
                for (g.rows) |row| {
                    const z = row[vc].num;
                    if (std.math.isNan(z)) {
                        missing += 1;
                        continue;
                    }
                    try pts.append(a, .{ .x = row[s.x_col].num, .y = row[s.y_col].num, .z = z });
                }
                const name = ds.columns.items[vc].name;
                if (pts.items.len == 0) {
                    // p.9316 + SAS 9.4 run: all missing = unconditional, with
                    // this WARNING (and no missing-count WARNING).
                    try cx.diags.warn(0, "Variable {s} has no nonmissing value. Simulation for this variable will be unconditional.", .{name});
                } else {
                    conditional_run = true;
                    if (missing > 0 and std.mem.indexOfScalar(usize, warned.items, vc) == null) {
                        try warned.append(a, vc);
                        try cx.diags.warn(0, "The VAR= variable {s}, found in one or more SIMULATE statements, contains {d} missing value(s).", .{ name, missing });
                        if (rep) |r| try by.reportNote(a, cx.diags, ds, r, s.by_cols);
                    }
                }
            }
            if (!s.noprint) {
                // Reference runs: a page ends with a blank line only when the
                // next page has titles (or is another procedure's output);
                // with no title the BY line's own leading blank separates.
                if (!first) if (cx.listing_titles) |titles| {
                    const before = out.items.len;
                    try titles.emitTitles(a, out);
                    if (out.items.len > before) try out.insert(a, before, '\n');
                };
                first = false;
                if (rep) |row| {
                    try by.appendLine(a, out, s.input.?.ds, row, s.by_cols);
                    try out.append(a, '\n');
                } else try out.append(a, '\n');
                try out.print(a, "The SIM2D Procedure\nSimulation: {s}", .{sm.label});
                if (sm.var_col) |vc| {
                    try out.print(a, ", Dependent Variable: {s}\n\n", .{s.input.?.ds.columns.items[vc].name});
                    try table(a, out, null, false, &.{
                        .{ "Number of Observations Read", try std.fmt.allocPrint(a, "{d}", .{g.rows.len}) },
                        .{ "Number of Observations Used", try std.fmt.allocPrint(a, "{d}", .{pts.items.len}) },
                    });
                    try out.appendSlice(a, "\n\n");
                } else try out.appendSlice(a, "\n\n");
            }
            // Unconditional = the same factorisation with no data (C_gg).
            const cond = (conditionalQ(a, sm.model, sm.mean, sm.quad, pts.items, grid) catch |e| switch (e) {
                error.UnverifiedSingular => return proc.failGap(cx.diags, 0, "PROC SIM2D: for {s}, the Data-Data covariance matrix is near the SINGULAR= criterion, where SAS's singularity decision (elimination order, or this covariance model) is not verified", .{sm.label}),
                error.UnverifiedVariance => return proc.failGap(cx.diags, 0, "PROC SIM2D: a grid point has a conditional variance between 9.962E-13 and 1.006E-12, where whether SAS holds it at the kriging value is not verified", .{}),
                else => return error.OutOfMemory,
            }) orelse {
                if (rep) |r| try by.reportNote(a, cx.diags, s.input.?.ds, r, s.by_cols);
                return cx.diags.fail(error.ExecError, 0, "For {s}, simulation is not possible due to singular (Data-Data) covariance matrix. Respecify model or change singularity criteria.", .{sm.label});
            };
            for (0..sm.numreal) |it| {
                const vals = try realize(a, cond, state);
                const o = sim orelse continue;
                for (grid, vals) |p, sv| {
                    const row = try a.alloc(Value, o.columns.items.len);
                    var c: usize = 0;
                    if (!s.narrow) {
                        row[0] = .{ .str = sm.label };
                        c = 1;
                        if (s.input) |in| {
                            // SAS 9.4 run: blank when unconditional, all-missing VAR= too.
                            row[1] = .{ .str = if (conditional_run) in.ds.columns.items[sm.var_col.?].name else "" };
                            c = 2;
                        }
                    }
                    row[c] = .{ .num = @floatFromInt(it + 1) };
                    row[c + 1] = .{ .num = p[0] };
                    row[c + 2] = .{ .num = p[1] };
                    row[c + 3] = .{ .num = sv };
                    for (s.by_cols, 0..) |ci, k| row[c + 4 + k] = rep.?[ci];
                    try o.appendRow(row);
                }
            }
            if (s.noprint) continue;
            const sfx = if (multi) try std.fmt.allocPrint(a, " for {s}", .{sm.label}) else "";
            try table(a, out, try std.fmt.allocPrint(a, "Simulation Information{s}", .{sfx}), true, &.{
                .{ "Simulation Grid Points", try std.fmt.allocPrint(a, "{d}", .{grid.len}) },
                .{ "Type", if (conditional_run) "Conditional" else "Unconditional" },
                .{ "Number of Realizations", try std.fmt.allocPrint(a, "{d}", .{sm.numreal}) },
            });
            try out.appendSlice(a, "\n\n");
            try modelTable(a, out, try std.fmt.allocPrint(a, "Covariance Model Information{s}", .{sfx}), sm.model);
        }
    }
    if (!first) try out.append(a, '\n');
    if (sim) |o| {
        try cx.lib.put(s.outsim.?, o);
        const upper = try std.ascii.allocUpperString(a, s.outsim.?);
        const lib_prefix: []const u8 = if (std.mem.indexOfScalar(u8, s.outsim.?, '.') == null) "WORK." else "";
        try cx.diags.note(0, "The data set {s}{s} has {d} observations and {d} variables.", .{ lib_prefix, upper, o.rows.items.len, o.columns.items.len });
    }
}

test {
    _ = @import("sim2d_tests.zig");
    _ = @import("sim2d004_tests.zig");
}
