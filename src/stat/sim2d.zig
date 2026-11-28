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
//! Everything else the cited pages define is a loud D-009 gap: other forms / nested / anisotropic models, MDATA=,
//! STORESELECT and RESTORE, SINGULAR=, quadratic or QDATA= MEAN, negative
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

pub const Model = struct {
    scale: f64,
    range: f64,
    nugget: f64 = 0,
};

/// One SIMULATE statement with its MEAN (p.9302: MEAN refers to the
/// preceding SIMULATE). var_col null = unconditional (p.9316).
pub const Sim = struct {
    label: []const u8,
    var_col: ?usize = null,
    numreal: usize = 0,
    seed: u64 = 0,
    mean: f64 = 0,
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
            var scale: ?f64 = null;
            var range: ?f64 = null;
            var gau = false;
            var j = i + 1;
            while (j < end) {
                if (!at(t, j, .name)) return invalid(cx, t, j);
                const k = t[j].text;
                if (eq(k, "storeselect") or eq(k, "storesel")) return gap(cx.diags, l, "PROC SIM2D: SIMULATE STORESELECT is not implemented (STAT-SIM2D-005)", .{});
                if (!at(t, j + 1, .eq)) return invalid(cx, t, j);
                j += 2;
                if (at(t, j, .lparen) and !eq(k, "var")) return gap(cx.diags, l, "PROC SIM2D: nested models (SIMULATE {s}=(...)) are not implemented (STAT-SIM2D-004)", .{k});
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
                } else if (eq(k, "scale")) {
                    scale = try number(cx, t, &j, "SCALE=");
                } else if (eq(k, "range")) {
                    range = try number(cx, t, &j, "RANGE=");
                } else if (eq(k, "nugget")) {
                    sm.model.nugget = try number(cx, t, &j, "NUGGET=");
                    if (sm.model.nugget < 0) return cx.diags.fail(error.ParseError, l, "PROC SIM2D: NUGGET= must be nonnegative", .{});
                } else if (eq(k, "form")) {
                    if (!at(t, j, .name)) return invalid(cx, t, j);
                    const f = t[j].text;
                    j += 1;
                    if (eq(f, "gaussian") or eq(f, "gau") or eq(f, "gauss")) {
                        gau = true;
                    } else if (eq(f, "cubic") or eq(f, "cub") or eq(f, "exponential") or eq(f, "exp") or eq(f, "matern") or eq(f, "mat") or eq(f, "pentaspherical") or eq(f, "pen") or eq(f, "sineholeeffect") or eq(f, "she") or eq(f, "spherical") or eq(f, "sph")) {
                        return gap(cx.diags, l, "PROC SIM2D: FORM={s} is not implemented (STAT-SIM2D-004)", .{f});
                    } else return cx.diags.fail(error.ParseError, l, "PROC SIM2D: unknown FORM= value {s}", .{f});
                } else if (eq(k, "angle") or eq(k, "ratio")) {
                    return gap(cx.diags, l, "PROC SIM2D: anisotropic models (SIMULATE {s}=) are not implemented (STAT-SIM2D-004)", .{k});
                } else if (eq(k, "smooth") or eq(k, "mdata") or eq(k, "singular")) {
                    return gap(cx.diags, l, "PROC SIM2D: SIMULATE {s}= is not implemented (STAT-SIM2D-004)", .{k});
                } else return invalid(cx, t, j - 2);
            }
            // SAS 9.4 run: no default; the step stops with this ERROR.
            if (!got_nr) return cx.diags.fail(error.ParseError, l, "No NUMREAL= value was given.", .{});
            // SAS 9.4 runs: without SEED= successive runs differ (clock).
            // SAS 9.4 run: each SIMULATE has its own stream from its SEED=;
            // a second SIMULATE without SEED= differs between runs.
            if (!got_seed) sm.seed = clock.clockSeed();
            if (!gau or scale == null or range == null) return cx.diags.fail(error.ParseError, l, "PROC SIM2D: the SIMULATE statement requires SCALE=, RANGE= and FORM= (or MDATA= / STORESELECT)", .{});
            if (!(scale.? > 0) or !(range.? > 0)) return cx.diags.fail(error.ParseError, l, "PROC SIM2D: SCALE= and RANGE= must be positive", .{});
            sm.model.scale = scale.?;
            sm.model.range = range.?;
            try sims.append(a, sm);
        } else if (eq(word, "mean")) {
            if (sims.items.len == 0) return cx.diags.fail(error.ParseError, l, "PROC SIM2D: a MEAN statement must follow a SIMULATE statement", .{});
            const cur = &sims.items[sims.items.len - 1];
            if (cur.have_mean) return gap(cx.diags, l, "PROC SIM2D: more than one MEAN statement for one SIMULATE statement is not verified", .{});
            cur.have_mean = true;
            var j = i + 1;
            const v = number(cx, t, &j, "MEAN") catch return gap(cx.diags, l, "PROC SIM2D: only a constant MEAN statement is implemented (quadratic / QDATA= in STAT-SIM2D-004)", .{});
            if (j != end) return gap(cx.diags, l, "PROC SIM2D: only a constant MEAN statement is implemented (quadratic / QDATA= in STAT-SIM2D-004)", .{});
            cur.mean = v;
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
    return m.scale * @exp(-(h * h) / (m.range * m.range)) + (if (h == 0) m.nugget else 0);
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

/// The conditional distribution of the grid given the data (simple kriging
/// with known mean, p.9328), or null when C_dd is singular.
pub fn conditional(a: A, m: Model, mu: f64, pts: []const Point, grid: []const [2]f64) !?Conditional {
    const n = pts.len;
    const g = grid.len;
    const cdd = try a.alloc(f64, n * n);
    for (pts, 0..) |p, r| for (pts, 0..) |q, c| {
        cdd[r * n + c] = cov(m, std.math.hypot(p.x - q.x, p.y - q.y));
    };
    // Cholesky of C_dd (symmetric positive definite unless singular).
    const ld = try a.alloc(f64, n * n);
    @memset(ld, 0);
    for (0..n) |j| {
        var d = cdd[j * n + j];
        for (0..j) |k| d -= ld[j * n + k] * ld[j * n + k];
        // ponytail: an exactly or rounding-level singular C_dd is SAS's
        // singular (Data-Data) ERROR; SAS's SINGULAR= default is not used.
        if (!(d > 64 * std.math.floatEps(f64) * cdd[j * n + j])) return null;
        const ljj = @sqrt(d);
        ld[j * n + j] = ljj;
        for (j + 1..n) |r| {
            var sm = cdd[r * n + j];
            for (0..j) |k| sm -= ld[r * n + k] * ld[j * n + k];
            ld[r * n + j] = sm / ljj;
        }
    }
    // V = L^-1 C_dg (n x g), w = L^-1 (z - mu).
    const v = try a.alloc(f64, n * g);
    const w = try a.alloc(f64, n);
    for (0..n) |r| {
        for (grid, 0..) |q, c| {
            var sm = cov(m, std.math.hypot(pts[r].x - q[0], pts[r].y - q[1]));
            for (0..r) |k| sm -= ld[r * n + k] * v[k * g + c];
            v[r * g + c] = sm / ld[r * n + r];
        }
        var sm = pts[r].z - mu;
        for (0..r) |k| sm -= ld[r * n + k] * w[k];
        w[r] = sm / ld[r * n + r];
    }
    const mean = try a.alloc(f64, g);
    const cg = try a.alloc(f64, g * g);
    for (0..g) |c| {
        var sm = mu;
        for (0..n) |k| sm += v[k * g + c] * w[k];
        mean[c] = sm;
        for (0..g) |e| {
            var x = cov(m, std.math.hypot(grid[c][0] - grid[e][0], grid[c][1] - grid[e][1]));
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
            const cond = (conditional(a, sm.model, sm.mean, pts.items, grid) catch |e| switch (e) {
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
            try table(a, out, try std.fmt.allocPrint(a, "Covariance Model Information{s}", .{sfx}), false, &.{
                .{ "Type", "Gaussian" },
                .{ "Sill", try best(a, sm.model.scale) },
                .{ "Range", try best(a, sm.model.range) },
                .{ "Effective Range", try best(a, @sqrt(3.0) * sm.model.range) },
                .{ "Nugget Effect", try best(a, sm.model.nugget) },
            });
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
}
