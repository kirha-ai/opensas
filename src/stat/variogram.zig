//! PROC VARIOGRAM (SAS/STAT 15.4 ch.131, STAT-VARIOGRAM-001): PROC statement
//! options DATA=, NOPRINT, IDGLOBAL, IDNUM, PLOTS=; the BY, ID, VAR and
//! COORDINATES (XC= / YC=) statements; the COMPUTE options NOVARIOGRAM,
//! NHCLASSES=, LAGDISTANCE=, MAXLAGS=, LAGTOLERANCE=, DEPSILON=, ROBUST, CL
//! and ALPHA=, and the deterministic omnidirectional listing those options
//! define: Number of Observations, Pairs Information and Pairwise Distance
//! Intervals (NOVARIOGRAM, pp.10801-10802 / printed 10789-10790) and the
//! Empirical Semivariogram (classical, robust, Cressie standard error and
//! normal confidence limits, pp.10805-10806 / printed 10793-10794).
//! Everything else the chapter defines is a loud D-009 gap: OUT*= data sets
//! (STAT-VARIOGRAM-014), ODS Graphics plots (STAT-VARIOGRAM-016),
//! AUTOCORRELATION (STAT-VARIOGRAM-012), angle classes / DIRECTIONS /
//! BANDWIDTH= (STAT-VARIOGRAM-004/007), MODEL / PARMS / NLOPTIONS fitting
//! (STAT-VARIOGRAM-003/009/011) and STORE (STAT-VARIOGRAM-013).
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const parser = @import("../parser.zig");
const lex = @import("../lexer.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Value = @import("../value.zig").Value;
const by = @import("by_groups.zig");
const zQuantile = @import("icphreg.zig").zQuantile;
const A = std.mem.Allocator;
const Out = std.ArrayList(u8);
const eq = std.ascii.eqlIgnoreCase;
const Tok = lex.Token;

pub const Spec = struct {
    input: proc.ProcInput,
    noprint: bool = false,
    idglobal: bool = false,
    idnum: bool = false,
    /// PLOTS= given and not NONE (drawn only under ODS Graphics: a gap).
    plots_requested: bool = false,
    plots_none: bool = false,
    /// PLOTS=PAIRS(THRESHOLD=) value, when given.
    threshold: ?f64 = null,
    x_col: usize = 0,
    y_col: usize = 0,
    var_cols: []const usize = &.{},
    id_col: ?usize = null,
    novariogram: bool = false,
    nhc: usize = 10,
    lagd: ?f64 = null,
    maxlag: ?usize = null,
    lagtol: ?f64 = null,
    depsilon: f64 = 1e-10,
    robust: bool = false,
    cl: bool = false,
    alpha: f64 = 0.05,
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
    return cx.diags.fail(error.ParseError, line(t, i), "PROC VARIOGRAM: invalid statement or token {s}", .{if (i < t.len and t[i].text.len > 0) t[i].text else "<end or operator>"});
}

fn number(cx: proc.ProcCtx, t: []const Tok, i: *usize, what: []const u8) diag.Error!f64 {
    var j = i.*;
    var neg = false;
    if (at(t, j, .minus)) {
        neg = true;
        j += 1;
    }
    if (!at(t, j, .number)) return cx.diags.fail(error.ParseError, line(t, j), "PROC VARIOGRAM: {s} requires a numeric value", .{what});
    const v = std.fmt.parseFloat(f64, t[j].text) catch return cx.diags.fail(error.ParseError, t[j].line, "PROC VARIOGRAM: invalid {s} value {s}", .{ what, t[j].text });
    i.* = j + 1;
    return if (neg) -v else v;
}

fn count(cx: proc.ProcCtx, t: []const Tok, i: *usize, what: []const u8) diag.Error!usize {
    const l = line(t, i.*);
    const v = try number(cx, t, i, what);
    if (v < 1 or v != @trunc(v) or v > 1e7) return cx.diags.fail(error.ParseError, l, "PROC VARIOGRAM: {s} must be a positive integer", .{what});
    return @intFromFloat(v);
}

fn numVar(cx: proc.ProcCtx, ds: *Dataset, tok: Tok, what: []const u8) diag.Error!usize {
    const ci = ds.indexOf(tok.text) orelse return cx.diags.fail(error.ParseError, tok.line, "PROC VARIOGRAM: variable {s} not found", .{tok.text});
    if (ds.columns.items[ci].type != .num) return cx.diags.fail(error.ParseError, tok.line, "PROC VARIOGRAM: variable {s} in the {s} must be numeric", .{ tok.text, what });
    return ci;
}

/// XC=name or XC=(name).
fn varRef(cx: proc.ProcCtx, ds: *Dataset, t: []const Tok, i: *usize, what: []const u8) diag.Error!usize {
    var j = i.*;
    const paren = at(t, j, .lparen);
    if (paren) j += 1;
    if (!at(t, j, .name)) return cx.diags.fail(error.ParseError, line(t, j), "PROC VARIOGRAM: {s} requires a variable name", .{what});
    const tok = t[j];
    j += 1;
    if (paren) {
        if (!at(t, j, .rparen)) return invalid(cx, t, j);
        j += 1;
    }
    i.* = j;
    return numVar(cx, ds, tok, what);
}

/// PLOTS<(global)><=request|(requests)>: only NONE and the PAIRS
/// THRESHOLD= value (it feeds the Pairs Information table) are interpreted;
/// any other request is recorded as a plot request (a gap under ODS Graphics).
fn plotsOption(cx: proc.ProcCtx, s: *Spec, t: []const Tok, start_i: usize) diag.Error!usize {
    var i = start_i + 1;
    if (at(t, i, .lparen)) i = proc.skipParen(t, i);
    s.plots_requested = true;
    if (!at(t, i, .eq)) return i;
    i += 1;
    const start = i;
    var end = i + 1;
    if (at(t, i, .lparen)) {
        end = proc.skipParen(t, i);
    } else if (at(t, i + 1, .lparen)) end = proc.skipParen(t, i + 1);
    if (end == start + 1 and at(t, start, .name) and eq(t[start].text, "none")) {
        s.plots_none = true;
        s.plots_requested = false;
        return end;
    }
    var j = start;
    while (j < end) : (j += 1) {
        if (at(t, j, .name) and (eq(t[j].text, "threshold") or eq(t[j].text, "thr")) and at(t, j + 1, .eq)) {
            var k = j + 2;
            const v = try number(cx, t, &k, "PLOTS=PAIRS(THRESHOLD=)");
            if (v < 0) return cx.diags.fail(error.ParseError, t[j].line, "PROC VARIOGRAM: THRESHOLD= must be nonnegative", .{});
            s.threshold = v; // p.10762: the last THRESHOLD= prevails
        }
    }
    return end;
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
            if (!at(t, i + 2, .name)) return invalid(cx, t, i + 2);
            data_name = t[i + 2].text;
            var j = i + 3;
            if (at(t, j, .dot)) {
                if (!at(t, j + 1, .name)) return invalid(cx, t, j + 1);
                data_name = try std.fmt.allocPrint(a, "{s}.{s}", .{ t[i + 2].text, t[j + 1].text });
                qualified = i + 2;
                j += 2;
            }
            if (at(t, j, .lparen)) j = proc.skipParen(t, j);
            i = j;
        } else if (valued and (eq(o, "outacweights") or eq(o, "outacw") or eq(o, "outa") or eq(o, "outdistance") or eq(o, "outdist") or eq(o, "outd") or
            eq(o, "outmoran") or eq(o, "outm") or eq(o, "outpair") or eq(o, "outp") or eq(o, "outvar") or eq(o, "outvr") or eq(o, "outv")))
        {
            return gap(cx.diags, t[i].line, "PROC VARIOGRAM: the {s}= output data set is not implemented (STAT-VARIOGRAM-014)", .{o});
        } else if (eq(o, "plots")) {
            i = try plotsOption(cx, &s, t, i);
        } else if (valued) {
            return invalid(cx, t, i);
        } else if (eq(o, "noprint")) {
            s.noprint = true;
            i += 1;
        } else if (eq(o, "idglobal")) {
            // p.10756: labels OUT*= rows and the OBSERVATIONS plot only.
            s.idglobal = true;
            i += 1;
        } else if (eq(o, "idnum")) {
            s.idnum = true;
            i += 1;
        } else return invalid(cx, t, i);
    }
    if (!at(t, i, .semicolon)) return invalid(cx, t, i);
    const raw = (if (data_name) |n| cx.lib.find(n) else proc.lastDataset(cx.lib)) orelse return cx.diags.fail(error.ParseError, line(t, 0), "PROC VARIOGRAM: input data set {s} not found", .{data_name orelse "_LAST_"});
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
    var have_compute = false;
    var have_id = false;
    var vars: ?[]const usize = null;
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
        if (eq(word, "run") or eq(word, "quit")) {
            if (end != i + 1) return invalid(cx, t, i + 1);
        } else if (eq(word, "by")) {
            // p.10763: only the last BY statement is used.
            var j = i;
            try bys.read(a, t, &j);
        } else if (eq(word, "coordinates") or eq(word, "coord")) {
            // p.10769: only one COORDINATES statement is allowed.
            if (have_coord) return cx.diags.fail(error.ParseError, l, "PROC VARIOGRAM: only one COORDINATES statement is allowed", .{});
            have_coord = true;
            var got: [2]bool = .{ false, false };
            var j = i + 1;
            while (j < end) {
                if (!at(t, j, .name) or !at(t, j + 1, .eq)) return invalid(cx, t, j);
                const k = t[j].text;
                j += 2;
                if (eq(k, "xc") or eq(k, "xcoord") or eq(k, "x")) {
                    s.x_col = try varRef(cx, ds, t, &j, "XC= option");
                    got[0] = true;
                } else if (eq(k, "yc") or eq(k, "ycoord") or eq(k, "y")) {
                    s.y_col = try varRef(cx, ds, t, &j, "YC= option");
                    got[1] = true;
                } else return invalid(cx, t, j - 2);
            }
            if (!got[0] or !got[1]) return cx.diags.fail(error.ParseError, l, "PROC VARIOGRAM: the COORDINATES statement requires both XC= and YC=", .{});
        } else if (eq(word, "compute") or eq(word, "comp")) {
            if (have_compute) return gap(cx.diags, l, "PROC VARIOGRAM: more than one COMPUTE statement is not verified", .{});
            have_compute = true;
            try computeStmt(cx, &s, t, i + 1, end);
        } else if (eq(word, "var")) {
            if (vars != null) return gap(cx.diags, l, "PROC VARIOGRAM: more than one VAR statement is not verified", .{});
            if (end == i + 1) return cx.diags.fail(error.ParseError, l, "PROC VARIOGRAM: the VAR statement requires at least one variable", .{});
            var cols: std.ArrayList(usize) = .empty;
            for (t[i + 1 .. end]) |tok| {
                if (tok.tag != .name) return gap(cx.diags, l, "PROC VARIOGRAM: variable lists other than plain names in the VAR statement are not implemented", .{});
                try cols.append(a, try numVar(cx, ds, tok, "VAR statement"));
            }
            vars = cols.items;
        } else if (eq(word, "id")) {
            // p.10782 (printed 10770): only one ID variable.
            if (have_id) return gap(cx.diags, l, "PROC VARIOGRAM: more than one ID statement is not verified", .{});
            have_id = true;
            if (end != i + 2 or !at(t, i + 1, .name)) return cx.diags.fail(error.ParseError, l, "PROC VARIOGRAM: the ID statement names exactly one variable", .{});
            s.id_col = ds.indexOf(t[i + 1].text) orelse return cx.diags.fail(error.ParseError, l, "PROC VARIOGRAM: ID variable {s} not found", .{t[i + 1].text});
        } else if (eq(word, "directions") or eq(word, "direction")) {
            return gap(cx.diags, l, "PROC VARIOGRAM: the DIRECTIONS statement is not implemented (STAT-VARIOGRAM-004)", .{});
        } else if (eq(word, "model")) {
            return gap(cx.diags, l, "PROC VARIOGRAM: the MODEL statement (semivariogram model fitting) is not implemented (STAT-VARIOGRAM-003)", .{});
        } else if (eq(word, "parms") or eq(word, "nloptions")) {
            return gap(cx.diags, l, "PROC VARIOGRAM: the {s} statement is not implemented (STAT-VARIOGRAM-011)", .{word});
        } else if (eq(word, "store")) {
            return gap(cx.diags, l, "PROC VARIOGRAM: the STORE statement is not implemented (STAT-VARIOGRAM-013)", .{});
        } else if (eq(word, "where")) {
            // Applied to DATA= by procInputObs above.
        } else if (eq(word, "format") or eq(word, "label") or eq(word, "attrib")) {
            return gap(cx.diags, l, "PROC VARIOGRAM: a {s} statement inside the step is not implemented", .{word});
        } else if (parser.isMidStepSkippable(word)) {
            try parser.noteUnexecuted(cx.diags, t[i..end]);
        } else return invalid(cx, t, i);
        i = end + 1;
    }
    // p.10756 (printed): the COMPUTE and COORDINATES statements are required.
    if (!have_compute) return cx.diags.fail(error.ParseError, line(t, 0), "PROC VARIOGRAM: a COMPUTE statement is required", .{});
    if (!have_coord) return cx.diags.fail(error.ParseError, line(t, 0), "PROC VARIOGRAM: a COORDINATES statement is required", .{});
    if (vars) |v| {
        s.var_cols = v;
    } else {
        // p.10800 (printed 10787): without VAR, every numeric variable not
        // in the COORDINATES statement.
        var cols: std.ArrayList(usize) = .empty;
        for (ds.columns.items, 0..) |c, ci| {
            if (c.type != .num or ci == s.x_col or ci == s.y_col) continue;
            try cols.append(a, ci);
        }
        s.var_cols = cols.items;
    }
    const pb = try bys.resolve(a, ds, cx.diags);
    const bcols = try a.alloc(usize, pb.names.len);
    for (pb.names, bcols) |n, *c| c.* = ds.indexOf(n).?;
    s.by_cols = bcols;
    s.by_desc = pb.desc;
    s.notsorted = pb.notsorted;
    if (!s.novariogram) {
        if (s.lagd == null) return cx.diags.fail(error.ParseError, line(t, 0), "PROC VARIOGRAM: LAGDISTANCE= must be specified for variogram calculation", .{});
        // Reference run (SAS 9.4) wording.
        if (s.maxlag == null) return cx.diags.fail(error.ParseError, line(t, 0), "MAXLAG= must be specified for variogram calculation.", .{});
    }
    if (s.lagtol) |lt| if (s.lagd) |ld| if (lt > 0.5 * ld) {
        // Reference run (SAS 9.4): a warning and a reset, not an error.
        try cx.diags.warn(0, "LAGTOLERANCE value of {d:.2} is greater than half the LAGDISTANCE value .5*{d:.2}={d:.2}. LAGTOLERANCE is reset to .5*LAGDISTANCE={d:.2}", .{ lt, ld, 0.5 * ld, 0.5 * ld });
        s.lagtol = 0.5 * ld;
    };
    return s;
}

fn computeStmt(cx: proc.ProcCtx, s: *Spec, t: []const Tok, start: usize, end: usize) diag.Error!void {
    const gap = proc.failGap;
    var j = start;
    while (j < end) {
        if (!at(t, j, .name)) return invalid(cx, t, j);
        const k = t[j].text;
        const l = t[j].line;
        if (eq(k, "novariogram")) {
            s.novariogram = true;
            j += 1;
            continue;
        } else if (eq(k, "robust")) {
            s.robust = true;
            j += 1;
            continue;
        } else if (eq(k, "cl")) {
            s.cl = true;
            j += 1;
            continue;
        } else if (eq(k, "autocorrelation") or eq(k, "autocorr") or eq(k, "autoc")) {
            return gap(cx.diags, l, "PROC VARIOGRAM: COMPUTE AUTOCORRELATION is not implemented (STAT-VARIOGRAM-012)", .{});
        }
        if (!at(t, j + 1, .eq)) return invalid(cx, t, j);
        j += 2;
        if (eq(k, "nhclasses") or eq(k, "nhclass") or eq(k, "nhc")) {
            s.nhc = try count(cx, t, &j, "NHCLASSES=");
        } else if (eq(k, "lagdistance") or eq(k, "lagdist") or eq(k, "lagd")) {
            const v = try number(cx, t, &j, "LAGDISTANCE=");
            if (!(v > 0)) return cx.diags.fail(error.ParseError, l, "PROC VARIOGRAM: LAGDISTANCE= must be positive", .{});
            s.lagd = v;
        } else if (eq(k, "maxlags") or eq(k, "maxlag") or eq(k, "maxl")) {
            s.maxlag = try count(cx, t, &j, "MAXLAGS=");
        } else if (eq(k, "lagtolerance") or eq(k, "lagtol") or eq(k, "lagt")) {
            const v = try number(cx, t, &j, "LAGTOLERANCE=");
            if (!(v > 0)) return cx.diags.fail(error.ParseError, l, "PROC VARIOGRAM: LAGTOLERANCE= must be positive", .{});
            s.lagtol = v;
        } else if (eq(k, "depsilon") or eq(k, "deps")) {
            const v = try number(cx, t, &j, "DEPSILON=");
            if (!(v > 0)) return cx.diags.fail(error.ParseError, l, "PROC VARIOGRAM: DEPSILON= must be positive", .{});
            s.depsilon = v;
        } else if (eq(k, "alpha")) {
            const v = try number(cx, t, &j, "ALPHA=");
            // p.10764 (printed): ALPHA= must be in (0, 1).
            if (!(v > 0 and v < 1)) return cx.diags.fail(error.ParseError, l, "PROC VARIOGRAM: ALPHA= must be between 0 and 1", .{});
            s.alpha = v;
        } else if (eq(k, "outpdistance") or eq(k, "outpdist") or eq(k, "outpd")) {
            // p.10769 (printed): ignored without OUTPAIR= (itself a gap).
            const v = try number(cx, t, &j, "OUTPDISTANCE=");
            if (!(v >= 0)) return cx.diags.fail(error.ParseError, l, "PROC VARIOGRAM: OUTPDISTANCE= must be nonnegative", .{});
        } else if (eq(k, "ndirections") or eq(k, "ndir") or eq(k, "nd") or eq(k, "angletolerance") or eq(k, "angletol") or eq(k, "atol") or eq(k, "bandwidth") or eq(k, "bandw")) {
            return gap(cx.diags, l, "PROC VARIOGRAM: COMPUTE {s}= (angle classes) is not implemented (STAT-VARIOGRAM-004/007)", .{k});
        } else return invalid(cx, t, j - 2);
    }
}

pub const Point = struct { x: f64, y: f64, z: f64 };

/// Pairwise distance distribution (pp.10801-10802 printed): bound
/// hb = diagonal of the bounding rectangle, h0 = hb / N, lag class
/// floor(d / h0 + 0.5) for k = 0..N.
pub const Distribution = struct {
    dx: f64,
    dy: f64,
    hb: f64,
    h0: f64,
    counts: []usize,
    total: usize,
};

pub fn distribution(a: A, pts: []const Point, nhc: usize, depsilon: f64) !Distribution {
    var xmin = std.math.inf(f64);
    var xmax = -std.math.inf(f64);
    var ymin = std.math.inf(f64);
    var ymax = -std.math.inf(f64);
    for (pts) |p| {
        xmin = @min(xmin, p.x);
        xmax = @max(xmax, p.x);
        ymin = @min(ymin, p.y);
        ymax = @max(ymax, p.y);
    }
    const dx = xmax - xmin;
    const dy = ymax - ymin;
    const hb = std.math.hypot(dx, dy);
    const h0 = hb / @as(f64, @floatFromInt(nhc));
    const counts = try a.alloc(usize, nhc + 1);
    @memset(counts, 0);
    var total: usize = 0;
    for (pts, 0..) |p, i| for (pts[i + 1 ..]) |q| {
        const d = std.math.hypot(p.x - q.x, p.y - q.y);
        if (d < depsilon) continue;
        const k: usize = @intFromFloat(@min(@floor(d / h0 + 0.5), @as(f64, @floatFromInt(nhc))));
        counts[k] += 1;
        total += 1;
    };
    return .{ .dx = dx, .dy = dy, .hb = hb, .h0 = h0, .counts = counts, .total = total };
}

pub const Lag = struct {
    n: usize = 0,
    dist: f64 = 0,
    classical: f64 = 0,
    robust: f64 = 0,
};

/// Omnidirectional empirical semivariogram (pp.10805-10806 printed): pair
/// classes L = floor(d / lagd + 0.5) up to MAXLAGS=, optionally within
/// LAGTOLERANCE= of the lag centre; classical 1/(2N) sum (zi-zj)^2, robust
/// (mean |zi-zj|^(1/2))^4 / (2 (0.457 + 0.494 / N)), average distance.
pub fn semivariogram(a: A, pts: []const Point, lagd: f64, maxlag: usize, lagtol: ?f64, depsilon: f64) ![]Lag {
    const lags = try a.alloc(Lag, maxlag + 1);
    @memset(lags, .{});
    const sq = try a.alloc(f64, maxlag + 1);
    @memset(sq, 0);
    for (pts, 0..) |p, i| for (pts[i + 1 ..]) |q| {
        const d = std.math.hypot(p.x - q.x, p.y - q.y);
        if (d < depsilon) continue;
        const kf = @floor(d / lagd + 0.5);
        if (kf > @as(f64, @floatFromInt(maxlag))) continue;
        if (lagtol) |tol| if (@abs(d - kf * lagd) >= tol) continue;
        const k: usize = @intFromFloat(kf);
        const diff = p.z - q.z;
        lags[k].n += 1;
        lags[k].dist += d;
        lags[k].classical += diff * diff;
        sq[k] += @sqrt(@abs(diff));
    };
    for (lags, sq) |*g, s4| {
        if (g.n == 0) continue;
        const n: f64 = @floatFromInt(g.n);
        g.dist /= n;
        g.classical /= 2 * n;
        const psi = s4 / n;
        g.robust = (psi * psi * psi * psi) / (2 * (0.457 + 0.494 / n));
    }
    return lags;
}

fn pad(a: A, out: *Out, n: usize) !void {
    for (0..n) |_| try out.append(a, ' ');
}

fn rjust(a: A, out: *Out, w: usize, s: []const u8) !void {
    if (s.len < w) try pad(a, out, w - s.len);
    try out.appendSlice(a, s);
}

fn fixed(a: A, x: f64, dec: usize) ![]const u8 {
    // ponytail: the reference prints these columns with fixed decimals; an
    // exact zero prints as 0 (95% lower limit clamped at zero).
    if (x == 0 and dec == 3) return "0";
    return switch (dec) {
        2 => std.fmt.allocPrint(a, "{d:.2}", .{x}),
        3 => std.fmt.allocPrint(a, "{d:.3}", .{x}),
        else => unreachable,
    };
}

/// Label / value table: value right-aligned in a `vw`-wide column four
/// spaces after the widest label; optional centred title.
fn table(a: A, out: *Out, title: ?[]const u8, vw0: usize, rows: []const [2][]const u8) !void {
    var lw: usize = 0;
    var vw: usize = vw0;
    for (rows) |r| {
        lw = @max(lw, r[0].len);
        vw = @max(vw, r[1].len);
    }
    const total = lw + 4 + vw;
    if (title) |tt| {
        if (total > tt.len) try pad(a, out, (total - tt.len) / 2);
        try out.print(a, "{s}\n\n", .{tt});
    }
    for (rows) |r| {
        try out.appendSlice(a, r[0]);
        try pad(a, out, lw - r[0].len + 4 + vw - r[1].len);
        try out.print(a, "{s}\n", .{r[1]});
    }
}

fn header(a: A, cx: proc.ProcCtx, out: *Out, s: Spec, first: *bool, rep: ?[]const Value, var_col: usize) !void {
    if (!first.*) if (cx.listing_titles) |titles| try titles.emitTitles(a, out);
    first.* = false;
    if (rep) |row| {
        // Reference listings (NOCENTER, as the procedure titles are
        // rendered): the BY line is flush left, so the shared centred line is
        // re-emitted without its leading blanks.
        var tmp: Out = .empty;
        try by.appendLine(a, &tmp, s.input.ds, row, s.by_cols);
        var it = std.mem.splitScalar(u8, tmp.items, '\n');
        while (it.next()) |ln| {
            const tl = std.mem.trimStart(u8, ln, " ");
            if (tl.len > 0) try out.print(a, "\n{s}\n", .{tl});
        }
        try out.append(a, '\n');
    } else try out.append(a, '\n');
    try out.print(a, "The VARIOGRAM Procedure\nDependent Variable: {s}\n\n", .{s.input.ds.columns.items[var_col].name});
}

fn pairsListing(a: A, out: *Out, s: Spec, ds: *Dataset, d: Distribution) !void {
    var rows: std.ArrayList([2][]const u8) = .empty;
    try rows.appendSlice(a, &.{
        .{ "Number of Lags", try std.fmt.allocPrint(a, "{d}", .{s.nhc + 1}) },
        .{ "Lag Distance", try fixed(a, d.h0, 2) },
    });
    if (s.threshold) |thr| {
        var hi: usize = 0;
        for (d.counts, 0..) |c, k| if (@as(f64, @floatFromInt(c)) > thr) {
            hi = k;
        };
        try rows.appendSlice(a, &.{
            .{ "Minimum Pairs Threshold", try std.fmt.allocPrint(a, "{d}", .{thr}) },
            .{ "Highest Lag With Pairs > Threshold", try std.fmt.allocPrint(a, "{d}", .{hi}) },
        });
    }
    try rows.appendSlice(a, &.{
        .{ try std.fmt.allocPrint(a, "Maximum Data Distance in {s}", .{ds.columns.items[s.x_col].name}), try fixed(a, d.dx, 2) },
        .{ try std.fmt.allocPrint(a, "Maximum Data Distance in {s}", .{ds.columns.items[s.y_col].name}), try fixed(a, d.dy, 2) },
        .{ "Maximum Data Distance", try fixed(a, d.hb, 2) },
    });
    try table(a, out, "Pairs Information", 12, rows.items);
    try out.appendSlice(a, "\n\n");
    try out.appendSlice(a, "               Pairwise Distance Intervals\n \n" ++
        "                                     Number\n" ++
        "  Lag                                    of    Percentage\n" ++
        "Class    ---------Bounds---------     Pairs      of Pairs\n\n");
    for (d.counts, 0..) |c, k| {
        const kf: f64 = @floatFromInt(k);
        const lo = if (k == 0) 0 else (kf - 0.5) * d.h0;
        const hi = (kf + 0.5) * d.h0;
        const pct = if (d.total == 0) 0 else 100 * @as(f64, @floatFromInt(c)) / @as(f64, @floatFromInt(d.total));
        try rjust(a, out, 5, try std.fmt.allocPrint(a, "{d}", .{k}));
        try rjust(a, out, 14, try fixed(a, lo, 2));
        try rjust(a, out, 14, try fixed(a, hi, 2));
        try rjust(a, out, 10, try std.fmt.allocPrint(a, "{d}", .{c}));
        try rjust(a, out, 13, try std.fmt.allocPrint(a, "{d:.2}%", .{pct}));
        try out.appendSlice(a, " \n");
    }
}

fn titleLine(a: A, out: *Out, width: usize, title: []const u8) !void {
    // Reference listings: centred over the data width plus one column.
    if (width + 1 > title.len) try pad(a, out, (width + 1 - title.len) / 2);
    try out.print(a, "{s}\n \n", .{title});
}

fn semivarListing(a: A, out: *Out, s: Spec, lags: []const Lag, var_name: []const u8) !void {
    const title = if (s.var_cols.len > 1) try std.fmt.allocPrint(a, "Empirical Semivariogram for {s}", .{var_name}) else "Empirical Semivariogram";
    const conf = (1 - s.alpha) * 100;
    const conf_s = if (conf == @round(conf)) try std.fmt.allocPrint(a, "{d:.0}%", .{conf}) else try std.fmt.allocPrint(a, "{d}%", .{conf});
    // Reference run (SAS 9.4): the four column layouts below.
    if (s.robust and s.cl) {
        try titleLine(a, out, 82, title);
        try out.appendSlice(a, "                               --------------------Semivariance-------------------\n" ++
            "  Lag      Pair     Average                          Standard      ");
        try out.print(a, "{s} Confidence\n", .{conf_s});
        try out.appendSlice(a, "Class     Count    Distance      Robust Classical       Error          Limits\n\n");
    } else if (s.cl) {
        try titleLine(a, out, 72, title);
        try out.appendSlice(a, "                               ---------------Semivariance--------------\n" ++
            "  Lag      Pair     Average                Standard      ");
        try out.print(a, "{s} Confidence\n", .{conf_s});
        try out.appendSlice(a, "Class     Count    Distance    Estimate       Error          Limits\n\n");
    } else if (s.robust) {
        try titleLine(a, out, 49, title);
        try out.appendSlice(a, "  Lag      Pair     Average    ---Semivariance---\n" ++
            "Class     Count    Distance      Robust Classical\n\n");
    } else {
        try titleLine(a, out, 39, title);
        try out.appendSlice(a, "  Lag      Pair     Average\n" ++
            "Class     Count    Distance     Semivariance \n\n");
    }
    const z = zQuantile(s.alpha);
    for (lags, 0..) |g, k| {
        try rjust(a, out, 5, try std.fmt.allocPrint(a, "{d}", .{k}));
        try rjust(a, out, 10, try std.fmt.allocPrint(a, "{d}", .{g.n}));
        const empty = g.n == 0;
        if (empty) try out.appendSlice(a, "         .  ") else try rjust(a, out, 12, try fixed(a, g.dist, 2));
        // Cressie (1985) approximate variance 2 gamma^2 / N (p.10794 printed).
        const se = if (empty) 0 else g.classical * @sqrt(2 / @as(f64, @floatFromInt(g.n)));
        const cells: []const struct { w: usize, v: f64 } = if (s.robust and s.cl) &.{
            .{ .w = 12, .v = g.robust },              .{ .w = 10, .v = g.classical },
            .{ .w = 12, .v = se },                    .{ .w = 12, .v = @max(0, g.classical - z * se) },
            .{ .w = 9, .v = g.classical + z * se },
        } else if (s.cl) &.{
            .{ .w = 12, .v = g.classical },          .{ .w = 12, .v = se },
            .{ .w = 12, .v = @max(0, g.classical - z * se) }, .{ .w = 9, .v = g.classical + z * se },
        } else if (s.robust) &.{
            .{ .w = 12, .v = g.robust }, .{ .w = 10, .v = g.classical },
        } else &.{.{ .w = 12, .v = g.classical }};
        for (cells) |c| try rjust(a, out, c.w, if (empty) "." else try fixed(a, c.v, 3));
        try out.append(a, '\n');
    }
}

fn group(a: A, cx: proc.ProcCtx, out: *Out, s: Spec, g: proc.BySlice, first: *bool) diag.Error!void {
    const ds = s.input.ds;
    for (s.var_cols) |vc| {
        const rep = if (s.by_cols.len > 0) g.rep else null;
        var pts: std.ArrayList(Point) = .empty;
        for (g.rows) |row| {
            const z = row[vc].num;
            if (std.math.isNan(z)) continue;
            try pts.append(a, .{ .x = row[s.x_col].num, .y = row[s.y_col].num, .z = z });
        }
        if (pts.items.len < 2) return proc.failGap(cx.diags, 0, "PROC VARIOGRAM: fewer than two usable observations of {s} is not verified", .{ds.columns.items[vc].name});
        if (s.noprint) continue;
        try header(a, cx, out, s, first, rep, vc);
        try table(a, out, null, 8, &.{
            .{ "Number of Observations Read", try std.fmt.allocPrint(a, "{d}", .{g.rows.len}) },
            .{ "Number of Observations Used", try std.fmt.allocPrint(a, "{d}", .{pts.items.len}) },
        });
        if (s.novariogram) {
            try out.appendSlice(a, "\n\n");
            const d = try distribution(a, pts.items, s.nhc, s.depsilon);
            try pairsListing(a, out, s, ds, d);
        } else {
            try out.append(a, '\n');
            const lags = try semivariogram(a, pts.items, s.lagd.?, s.maxlag.?, s.lagtol, s.depsilon);
            try header(a, cx, out, s, first, rep, vc);
            try semivarListing(a, out, s, lags, ds.columns.items[vc].name);
        }
        try out.append(a, '\n');
    }
}

pub fn run(cx: proc.ProcCtx, out: *Out, t: []const Tok) diag.Error!void {
    const a = cx.arena;
    var s = try parse(cx, t);
    const ds = s.input.ds;
    if (s.var_cols.len == 0) return cx.diags.fail(error.ParseError, line(t, 0), "PROC VARIOGRAM: there are no analysis variables", .{});
    if (s.var_cols.len > 1 and s.by_cols.len > 0) return proc.failGap(cx.diags, line(t, 0), "PROC VARIOGRAM: BY groups with more than one analysis variable are not implemented (output order not verified)", .{});
    const graphics_on = cx.graphsOn();
    // Reference run (SAS 9.4): PLOTS= without ODS Graphics warns; the
    // Pairs Information threshold rows appear only when the plot is drawn.
    if (s.plots_requested and !graphics_on) try cx.diags.warn(0, "You must enable ODS graphics before requesting plots.", .{});
    if (!graphics_on) s.threshold = null;
    // Reference run (SAS 9.4): any missing coordinate is an error.
    for (ds.rows.items) |row| if (std.math.isNan(row[s.x_col].num) or std.math.isNan(row[s.y_col].num))
        return cx.diags.fail(error.ExecError, 0, "Missing value(s) found in XC or YC variable(s). Missing values not allowed for coordinate variables.", .{});
    if (ds.rows.items.len == 0) {
        try cx.diags.warn(0, "There are no observations in the DATA= data set.", .{});
        return;
    }
    // Reference run (SAS 9.4) note for the omnidirectional computation.
    if (!s.novariogram) try cx.diags.note(0, "No DIRECTIONS statement and no NDIRECTIONS=, or NDIRECTIONS=0 specified: Computing omnidirectional semivariogram.", .{});
    const graphs = !s.noprint and (s.plots_requested or !s.plots_none) and graphics_on;
    const groups = try by.checkedSlices(a, ds, s.by_cols, s.by_desc, s.notsorted, cx.diags);
    var first = true;
    for (groups) |g| {
        // Reference run (SAS 9.4): one warning per BY group (per step
        // without BY) when any VAR value is missing.
        missing: for (g.rows) |row| for (s.var_cols) |vc| if (std.math.isNan(row[vc].num)) {
            try cx.diags.warn(0, "One or more VAR variables contained missing values.", .{});
            if (s.by_cols.len > 0) try by.reportNote(a, cx.diags, ds, g.rep.?, s.by_cols);
            break :missing;
        };
        try group(a, cx, out, s, g, &first);
    }
    if (graphs) {
        // The tables above are complete; the plots SAS adds are not drawn.
        // Plots asked for by name stay an error (D-035).
        const message = "PROC VARIOGRAM: ODS Graphics plots are not implemented (STAT-VARIOGRAM-016); specify PLOTS=NONE or ODS GRAPHICS OFF";
        if (s.plots_requested) {
            diag.markGap();
            try cx.diags.recoverableErr(0, message, .{});
        } else try proc.missingDefaultGraph(cx.diags, 0, message, .{});
    }
}

test {
    _ = @import("variogram_tests.zig");
}
