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
//! Everything else the cited pages define is a loud D-009 gap: unconditional
//! simulation (no VAR= / all VAR= missing), several or labelled SIMULATE
//! statements, other forms / nested / anisotropic models, MDATA=,
//! STORESELECT and RESTORE, SINGULAR=, quadratic or QDATA= MEAN, negative
//! NUMREAL=, SEED= above 2147483646, GRIDDATA= / NPTS= / LABEL=, PLOTS=.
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

pub const Spec = struct {
    input: proc.ProcInput,
    noprint: bool = false,
    narrow: bool = false,
    idnum: bool = false,
    outsim: ?[]const u8 = null,
    x_col: usize = 0,
    y_col: usize = 0,
    var_col: usize = 0,
    id_col: ?usize = null,
    numreal: usize = 0,
    seed: u64 = 0,
    mean: f64 = 0,
    gx: []const f64 = &.{},
    gy: []const f64 = &.{},
    model: Model = .{ .scale = 0, .range = 0 },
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

/// GRID X= / Y= value list (p.9312): number | x1, ..., xm | x1 TO xm <BY d>.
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
    // SAS 9.4 run: x=0.5,0.5,2 y=0.5,0.5 simulates 2 grid points with the
    // stream of x=0.5,2 y=0.5; x=2,0.5 keeps the given order.
    var uniq: std.ArrayList(f64) = .empty;
    for (vals.items) |v| {
        if (std.mem.indexOfScalar(f64, uniq.items, v) == null) try uniq.append(a, v);
    }
    return uniq.items;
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
        } else if (eq(o, "plots")) {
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
    const raw = (if (data_name) |n| cx.lib.find(n) else proc.lastDataset(cx.lib)) orelse return cx.diags.fail(error.ParseError, line(t, 0), "PROC SIM2D: input data set {s} not found", .{data_name orelse "_LAST_"});
    var folded: std.ArrayList(Tok) = .empty;
    if (qualified) |q| {
        try folded.appendSlice(a, t[0..q]);
        try folded.append(a, .{ .tag = .name, .text = data_name.?, .line = t[q].line });
        try folded.appendSlice(a, t[q + 3 ..]);
    }
    s.input = try proc.procInputObs(a, raw, if (qualified != null) folded.items else t, cx.diags);
    const ds = s.input.ds;

    var bys: by.Statements = .{};
    var have_coord = false;
    var have_grid = false;
    var sims: usize = 0;
    var have_mean = false;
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
        const word = t[i].text;
        const l = t[i].line;
        if (at(t, i + 1, .colon)) return gap(cx.diags, l, "PROC SIM2D: labelled SIMULATE statements are not implemented (STAT-SIM2D-002)", .{});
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
            while (j < end) {
                if (at(t, j, .slash)) return gap(cx.diags, l, "PROC SIM2D: GRID LABEL= is not implemented (STAT-SIM2D-003)", .{});
                if (!at(t, j, .name) or !at(t, j + 1, .eq)) return invalid(cx, t, j);
                const k = t[j].text;
                j += 2;
                if (eq(k, "x")) {
                    gx = try gridList(cx, t, &j, end, "X=");
                } else if (eq(k, "y")) {
                    gy = try gridList(cx, t, &j, end, "Y=");
                } else if (eq(k, "npts") or eq(k, "griddata") or eq(k, "gdata") or eq(k, "xc") or eq(k, "yc") or eq(k, "xcoord") or eq(k, "ycoord")) {
                    return gap(cx.diags, l, "PROC SIM2D: GRID {s}= is not implemented (STAT-SIM2D-003)", .{k});
                } else return invalid(cx, t, j - 2);
            }
            if (gx == null or gy == null) return cx.diags.fail(error.ParseError, l, "PROC SIM2D: the GRID statement requires both X= and Y= (or GRIDDATA=)", .{});
            s.gx = gx.?;
            s.gy = gy.?;
        } else if (eq(word, "simulate") or eq(word, "sim")) {
            sims += 1;
            if (sims > 1) return gap(cx.diags, l, "PROC SIM2D: more than one SIMULATE statement is not implemented (STAT-SIM2D-002)", .{});
            var got_var = false;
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
                    s.var_col = try varRef(cx, ds, t, &j, "VAR=");
                    got_var = true;
                } else if (eq(k, "numreal") or eq(k, "numr") or eq(k, "nr")) {
                    // SAS 9.4 runs: 1.5 -> 1 realization, 0 and 0.5 -> 0.
                    const v = try number(cx, t, &j, "NUMREAL=");
                    if (v < 0) return gap(cx.diags, l, "PROC SIM2D: a negative NUMREAL= value is not verified", .{});
                    if (v > 2147483646) return gap(cx.diags, l, "PROC SIM2D: NUMREAL= values above 2147483646 are not verified", .{});
                    s.numreal = @intFromFloat(@trunc(v));
                    got_nr = true;
                } else if (eq(k, "seed")) {
                    const sl = line(t, j);
                    const v = try number(cx, t, &j, "SEED=");
                    // SAS 9.4 run: SEED=1.5 is ERROR 22-322 for the step.
                    if (v != @trunc(v)) return cx.diags.fail(error.ParseError, sl, "PROC SIM2D: SEED= expects an integer constant", .{});
                    if (v > 2147483646) return gap(cx.diags, sl, "PROC SIM2D: SEED= values above 2147483646 are not verified", .{});
                    // SAS 9.4 runs: SEED=0 and SEED=-5 take the clock.
                    s.seed = if (v <= 0) clock.clockSeed() else @intFromFloat(v);
                    got_seed = true;
                } else if (eq(k, "scale")) {
                    scale = try number(cx, t, &j, "SCALE=");
                } else if (eq(k, "range")) {
                    range = try number(cx, t, &j, "RANGE=");
                } else if (eq(k, "nugget")) {
                    s.model.nugget = try number(cx, t, &j, "NUGGET=");
                    if (s.model.nugget < 0) return cx.diags.fail(error.ParseError, l, "PROC SIM2D: NUGGET= must be nonnegative", .{});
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
            if (!got_var) return gap(cx.diags, l, "PROC SIM2D: unconditional simulation (SIMULATE without VAR=) is not implemented (STAT-SIM2D-002)", .{});
            // SAS 9.4 run: no default; the step stops with this ERROR.
            if (!got_nr) return cx.diags.fail(error.ParseError, l, "No NUMREAL= value was given.", .{});
            // SAS 9.4 runs: without SEED= successive runs differ (clock).
            if (!got_seed) s.seed = clock.clockSeed();
            if (!gau or scale == null or range == null) return cx.diags.fail(error.ParseError, l, "PROC SIM2D: the SIMULATE statement requires SCALE=, RANGE= and FORM= (or MDATA= / STORESELECT)", .{});
            if (!(scale.? > 0) or !(range.? > 0)) return cx.diags.fail(error.ParseError, l, "PROC SIM2D: SCALE= and RANGE= must be positive", .{});
            s.model.scale = scale.?;
            s.model.range = range.?;
        } else if (eq(word, "mean")) {
            if (sims == 0) return cx.diags.fail(error.ParseError, l, "PROC SIM2D: a MEAN statement must follow a SIMULATE statement", .{});
            if (have_mean) return gap(cx.diags, l, "PROC SIM2D: more than one MEAN statement is not verified", .{});
            have_mean = true;
            var j = i + 1;
            const v = number(cx, t, &j, "MEAN") catch return gap(cx.diags, l, "PROC SIM2D: only a constant MEAN statement is implemented (quadratic / QDATA= in STAT-SIM2D-004)", .{});
            if (j != end) return gap(cx.diags, l, "PROC SIM2D: only a constant MEAN statement is implemented (quadratic / QDATA= in STAT-SIM2D-004)", .{});
            s.mean = v;
        } else if (eq(word, "id")) {
            // p.9314: only one ID variable; it only labels plots.
            if (have_id) return gap(cx.diags, l, "PROC SIM2D: more than one ID statement is not verified", .{});
            have_id = true;
            if (end != i + 2 or !at(t, i + 1, .name)) return cx.diags.fail(error.ParseError, l, "PROC SIM2D: the ID statement names exactly one variable", .{});
            s.id_col = ds.indexOf(t[i + 1].text) orelse return cx.diags.fail(error.ParseError, l, "PROC SIM2D: ID variable {s} not found", .{t[i + 1].text});
        } else if (eq(word, "restore")) {
            return gap(cx.diags, l, "PROC SIM2D: the RESTORE statement is not implemented (STAT-SIM2D-005)", .{});
        } else if (eq(word, "where")) {
            // Applied to DATA= by procInputObs above.
        } else if (eq(word, "format") or eq(word, "label") or eq(word, "attrib") or eq(word, "freq") or eq(word, "weight")) {
            return gap(cx.diags, l, "PROC SIM2D: a {s} statement inside the step is not implemented", .{word});
        } else if (parser.isMidStepSkippable(word)) {
            try parser.noteUnexecuted(cx.diags, t[i..end]);
        } else return invalid(cx, t, i);
        i = end + 1;
    }
    if (!have_coord) return gap(cx.diags, line(t, 0), "PROC SIM2D: unconditional simulation (no COORDINATES statement) is not implemented (STAT-SIM2D-002)", .{});
    if (!have_grid) return cx.diags.fail(error.ParseError, line(t, 0), "PROC SIM2D: a GRID statement is required", .{});
    if (sims == 0) return cx.diags.fail(error.ParseError, line(t, 0), "PROC SIM2D: a SIMULATE statement is required", .{});
    // SAS 9.4 run: no MEAN statement is bit-identical to MEAN 0 (s.mean).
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
    const ds = s.input.ds;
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
    const groups = try by.checkedSlices(a, ds, s.by_cols, s.by_desc, s.notsorted, cx.diags);
    const var_name = ds.columns.items[s.var_col].name;
    var sim: ?*Dataset = null;
    if (s.outsim) |name| {
        const o = try a.create(Dataset);
        o.* = Dataset.init(a, name);
        // Reference run (SAS 9.4 PROC CONTENTS): order, lengths and labels;
        // NARROW drops LABEL and VARNAME (p.9330); BY variables last.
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
            _ = try o.addColumn(c[0], if (c[1][0] == 'c') .char else .num);
            o.setLabel(c[0], c[2]);
        }
        if (!s.narrow) {
            o.setLen("LABEL", 4);
            o.setLen("VARNAME", @max(8, var_name.len));
        }
        o.label = "PROC SIM2D OUTSIM=Data Set: Conditional";
        for (s.by_cols) |ci| _ = try o.addColumnLike(ds.columns.items[ci].name, ds.columns.items[ci]);
        sim = o;
    }
    const grid = try a.alloc([2]f64, s.gx.len * s.gy.len);
    for (s.gx, 0..) |x0, ix| for (s.gy, 0..) |y0, iy| {
        grid[ix * s.gy.len + iy] = .{ x0, y0 };
    };
    var state: u64 = s.seed;
    var first = true;
    for (groups) |g| {
        const rep = if (s.by_cols.len > 0) g.rep else null;
        var pts: std.ArrayList(Point) = .empty;
        var missing: usize = 0;
        for (g.rows) |row| {
            const z = row[s.var_col].num;
            if (std.math.isNan(z)) {
                missing += 1;
                continue;
            }
            try pts.append(a, .{ .x = row[s.x_col].num, .y = row[s.y_col].num, .z = z });
        }
        if (missing > 0) {
            try cx.diags.warn(0, "The VAR= variable {s}, found in one or more SIMULATE statements, contains {d} missing value(s).", .{ var_name, missing });
            if (rep) |r| try by.reportNote(a, cx.diags, ds, r, s.by_cols);
        }
        if (pts.items.len == 0) {
            if (rep) |r| try by.reportNote(a, cx.diags, ds, r, s.by_cols);
            return proc.failGap(cx.diags, 0, "PROC SIM2D: variable {s} has no nonmissing value; unconditional simulation is not implemented (STAT-SIM2D-002)", .{var_name});
        }
        if (!s.noprint) {
            // Reference runs: a page ends with a blank line only when the
            // next page has titles (or is another procedure's output); with
            // no title the BY line's own leading blank separates the pages.
            if (!first) if (cx.listing_titles) |titles| {
                const before = out.items.len;
                try titles.emitTitles(a, out);
                if (out.items.len > before) try out.insert(a, before, '\n');
            };
            first = false;
            if (rep) |row| {
                try by.appendLine(a, out, ds, row, s.by_cols);
                try out.append(a, '\n');
            } else try out.append(a, '\n');
            try out.print(a, "The SIM2D Procedure\nSimulation: SIM1, Dependent Variable: {s}\n\n", .{var_name});
            try table(a, out, null, false, &.{
                .{ "Number of Observations Read", try std.fmt.allocPrint(a, "{d}", .{g.rows.len}) },
                .{ "Number of Observations Used", try std.fmt.allocPrint(a, "{d}", .{pts.items.len}) },
            });
        }
        const cond = (conditional(a, s.model, s.mean, pts.items, grid) catch |e| switch (e) {
            error.UnverifiedVariance => return proc.failGap(cx.diags, 0, "PROC SIM2D: a grid point has a conditional variance between 9.962E-13 and 1.006E-12, where whether SAS holds it at the kriging value is not verified", .{}),
            else => return error.OutOfMemory,
        }) orelse {
            if (rep) |r| try by.reportNote(a, cx.diags, ds, r, s.by_cols);
            return cx.diags.fail(error.ExecError, 0, "For SIM1, simulation is not possible due to singular (Data-Data) covariance matrix. Respecify model or change singularity criteria.", .{});
        };
        for (0..s.numreal) |it| {
            const vals = try realize(a, cond, &state);
            const o = sim orelse continue;
            for (grid, vals) |p, sv| {
                const row = try a.alloc(Value, o.columns.items.len);
                var c: usize = 0;
                if (!s.narrow) {
                    row[0] = .{ .str = "SIM1" };
                    row[1] = .{ .str = var_name };
                    c = 2;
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
        try out.appendSlice(a, "\n\n");
        try table(a, out, "Simulation Information", true, &.{
            .{ "Simulation Grid Points", try std.fmt.allocPrint(a, "{d}", .{grid.len}) },
            .{ "Type", "Conditional" },
            .{ "Number of Realizations", try std.fmt.allocPrint(a, "{d}", .{s.numreal}) },
        });
        try out.appendSlice(a, "\n\n");
        try table(a, out, "Covariance Model Information", false, &.{
            .{ "Type", "Gaussian" },
            .{ "Sill", try best(a, s.model.scale) },
            .{ "Range", try best(a, s.model.range) },
            .{ "Effective Range", try best(a, @sqrt(3.0) * s.model.range) },
            .{ "Nugget Effect", try best(a, s.model.nugget) },
        });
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
