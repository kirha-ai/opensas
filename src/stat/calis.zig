//! PROC CALIS data input, variable roles and the default path analysis
//! listing (STAT-CALIS-001), SAS/STAT 15.4 Chapter 33, physical pp.1488-1532
//! (PROC CALIS statement), 1534 (BY), 1565 (FREQ), 1654-1657 (VAR), 1662
//! (WEIGHT), 1662-1666 (input data sets), 1802-1803 (missing values).
//!
//! Implemented: DATA=, PATH with ONE single-headed `<===` entry
//! `y <=== x1 ... xk` among manifest variables, VAR, FREQ, WEIGHT and BY,
//! listwise deletion of observations with a missing model variable. With
//! the default parameterization that model is saturated (moments ==
//! parameters, df 0), so the maximum likelihood solution is closed form:
//! the exogenous (co)variances are the sample (co)variances, the paths the
//! least-squares coefficients and the error variance the residual variance.
//! Standard errors are the inverse of the normal-theory information matrix
//! (n/2) tr(S^-1 D_i S^-1 D_j), n = N - 1; standardized standard errors are
//! the delta method on the analytic gradient of the standardized values.
//! Every listing layout and constant here was checked against SAS 9.4 /
//! SAS/STAT 15.4 listings of invented probe data (k = 1, 2, 3, long names,
//! FREQ, WEIGHT, BY, VAR, missing values) and the ticket reference case.
//!
//! Also verified (close-out): FREQ+WEIGHT together, FREQ truncation and
//! FREQ < 1 / missing and WEIGHT <= 0 / missing omission with SAS's
//! WARNING counts, empty DATA= (NOTE, rc 0), all records omitted (ERROR),
//! duplicate VAR/FREQ/WEIGHT/PATH (SAS ERROR texts), a later BY replacing
//! an earlier one, and TYPE=COV (N/MEAN/COV) and TYPE=CORR (N/MEAN/STD/CORR)
//! input without record counts.
//!
//! Everything else (other PROC options, other model statements, two-headed
//! or right arrows, parameter names, non-saturated models, other TYPE=
//! shapes, METHOD=FIML missing-pattern analysis) is a D-009 gap.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const lex = @import("../lexer.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Value = @import("../value.zig").Value;
const by = @import("by_groups.zig");
const selection = @import("data_selection.zig");
const logit = @import("logistic_fit.zig");
const A = std.mem.Allocator;
const Out = std.ArrayList(u8);
const eq = std.ascii.eqlIgnoreCase;

pub const Spec = struct {
    input: proc.ProcInput,
    data_name: []const u8 = "",
    /// Endogenous variable column.
    y: usize = 0,
    /// Exogenous variables in PATH order.
    xs: []const usize = &.{},
    /// VAR list (simple-statistics order) or null for data order.
    var_list: ?[]const usize = null,
    freq: ?usize = null,
    weight: ?usize = null,
    by_cols: []const usize = &.{},
    by_desc: []const bool = &.{},
    notsorted: bool = false,
    /// DATA= is a TYPE=COV or TYPE=CORR data set (no raw records).
    typed: bool = false,
};

fn at(t: []const lex.Token, i: usize, tag: lex.Tag) bool {
    return i < t.len and t[i].tag == tag;
}
fn kw(t: []const lex.Token, i: usize, text: []const u8) bool {
    return at(t, i, .name) and eq(t[i].text, text);
}
fn lineOf(t: []const lex.Token, i: usize) usize {
    return if (i < t.len) t[i].line else 0;
}
fn invalid(cx: proc.ProcCtx, t: []const lex.Token, i: usize) diag.Error {
    return cx.diags.fail(error.ParseError, lineOf(t, i), "PROC CALIS: invalid statement or token {s}", .{if (i < t.len) t[i].text else "<end>"});
}
fn gap(cx: proc.ProcCtx, line: usize, comptime text: []const u8, args: anytype) diag.Error {
    return proc.failGap(cx.diags, line, "PROC CALIS: " ++ text, args);
}
fn oneOf(name: []const u8, list: []const []const u8) bool {
    for (list) |v| if (eq(name, v)) return true;
    return false;
}
fn column(cx: proc.ProcCtx, ds: *const Dataset, t: []const lex.Token, i: usize) diag.Error!usize {
    if (!at(t, i, .name)) return invalid(cx, t, i);
    const c = ds.indexOf(t[i].text) orelse return cx.diags.fail(error.ParseError, t[i].line, "Variable {s} not found.", .{t[i].text});
    if (ds.columns.items[c].type != .num) return cx.diags.fail(error.ParseError, t[i].line, "Variable {s} in list does not match type prescribed for this list.", .{t[i].text});
    return c;
}

/// Documented model and option statements owned by later CALIS tickets.
const later_statements = [_][]const u8{ "auxiliary", "aux", "bounds", "cosan", "cov", "determ", "stratequations", "effpart", "totaleff", "factor", "fitindex", "group", "lincon", "lineqs", "lismod", "lms", "matrix", "mean", "model", "mstruct", "nlincon", "nlinc", "nloptions", "outfiles", "outfile", "parameters", "parms", "partial", "pcov", "pvar", "ram", "refmodel", "baseline", "renameparm", "simtests", "simtest", "std", "structeq", "testfunc", "variance", "varnames", "vnames", "estimate", "output", "plots" };

pub fn parse(cx: proc.ProcCtx, t: []const lex.Token) diag.Error!Spec {
    var s: Spec = .{ .input = undefined };
    var name: ?[]const u8 = null;
    var i: usize = 2;
    while (i < t.len and !at(t, i, .semicolon) and !at(t, i, .eof)) {
        if (!at(t, i, .name)) return invalid(cx, t, i);
        if (eq(t[i].text, "data") and at(t, i + 1, .eq) and at(t, i + 2, .name)) {
            if (name != null) return invalid(cx, t, i);
            name = t[i + 2].text;
            i += 3;
            if (at(t, i, .dot) and at(t, i + 1, .name)) {
                name = try std.fmt.allocPrint(cx.arena, "{s}.{s}", .{ name.?, t[i + 1].text });
                i += 2;
            }
            if (at(t, i, .lparen)) return gap(cx, t[i].line, "data set options on DATA= are not implemented", .{});
        } else {
            // ponytail: Table 33.1 lists over a hundred PROC options (METHOD=,
            // COV/CORR, VARDEF=, NOBS=, OUT*=, print controls...); each belongs
            // to a later CALIS ticket and stays loud until verified.
            return gap(cx, t[i].line, "PROC CALIS statement option {s} is not implemented (later STAT-CALIS tickets)", .{t[i].text});
        }
    }
    if (!at(t, i, .semicolon)) return invalid(cx, t, i);
    const raw = (if (name) |n| cx.lib.find(n) else proc.lastDataset(cx.lib)) orelse {
        if (name) |n| {
            const upper = try std.ascii.allocUpperString(cx.arena, n);
            if (std.mem.indexOfScalar(u8, upper, '.') == null) return cx.diags.fail(error.ParseError, lineOf(t, 0), "File WORK.{s}.DATA does not exist.", .{upper});
            return cx.diags.fail(error.ParseError, lineOf(t, 0), "File {s}.DATA does not exist.", .{upper});
        }
        return cx.diags.fail(error.ParseError, lineOf(t, 0), "PROC CALIS: input dataset not found", .{});
    };
    s.data_name = name orelse raw.name;
    s.input = .{ .ds = raw };
    const ds = raw;
    if (ds.ds_type) |ty| {
        // p.1662: TYPE=COV/CORR hold previously computed statistics; the
        // N/MEAN/COV and N/MEAN/STD/CORR shapes are verified (reference
        // runs); UCOV, UCORR, SSCP, FACTOR and others stay loud.
        if (!eq(ty, "cov") and !eq(ty, "corr")) return gap(cx, lineOf(t, 0), "TYPE={s} input data sets are not implemented (STAT-CALIS input data sets)", .{ty});
        s.typed = true;
    }
    var bys: by.Statements = .{};
    var path: ?[2]usize = null;
    var var_seen = false;
    i += 1;
    while (i < t.len and !at(t, i, .eof)) {
        if (at(t, i, .semicolon)) {
            i += 1;
            continue;
        }
        var end = i;
        while (end < t.len and !at(t, end, .semicolon) and !at(t, end, .eof)) end += 1;
        if (!at(t, end, .semicolon)) return invalid(cx, t, i);
        const line = t[i].line;
        if (kw(t, i, "run") or kw(t, i, "quit")) {
            i = end + 1;
            continue;
        }
        if (kw(t, i, "path")) {
            if (path != null) return cx.diags.fail(error.ParseError, line, "You cannot use the PATH statement more than once.", .{});
            path = .{ i, end };
        } else if (kw(t, i, "var")) {
            if (var_seen) return cx.diags.fail(error.ParseError, line, "You cannot specify the VAR statement more than once without defining a new group using the GROUP statement.", .{});
            var_seen = true;
            if (end == i + 1) return invalid(cx, t, end);
            var cols: std.ArrayList(usize) = .empty;
            for (i + 1..end) |j| {
                if (at(t, j, .minus)) return gap(cx, t[j].line, "variable lists in VAR are not implemented", .{});
                const c = try column(cx, ds, t, j);
                if (std.mem.indexOfScalar(usize, cols.items, c) != null) return gap(cx, t[j].line, "a repeated VAR variable is not verified", .{});
                try cols.append(cx.arena, c);
            }
            s.var_list = cols.items;
        } else if (kw(t, i, "freq") or kw(t, i, "weight")) {
            const is_weight = kw(t, i, "weight");
            // p.1565 / p.1662: one FREQ and one WEIGHT per group (SAS text
            // from a reference run).
            if ((if (is_weight) s.weight else s.freq) != null) return cx.diags.fail(error.ParseError, line, "You cannot specify the {s} statement more than once without defining a new group using the GROUP statement.", .{if (is_weight) "WEIGHT" else "FREQ"});
            if (end != i + 2) return invalid(cx, t, if (end > i + 2) i + 2 else end);
            const c = try column(cx, ds, t, i + 1);
            if (is_weight) s.weight = c else s.freq = c;
        } else if (kw(t, i, "by")) {
            // A later BY statement replaces an earlier one (by_groups
            // resolve; reference run `by f; by w;` grouped by w).
            var j = i;
            try bys.read(cx.arena, t, &j);
        } else if (at(t, i, .name) and oneOf(t[i].text, &later_statements)) {
            return gap(cx, line, "the {s} statement is not implemented (later STAT-CALIS tickets)", .{t[i].text});
        } else if (at(t, i, .name) and at(t, i + 1, .eq)) {
            return gap(cx, line, "programming statements are not implemented (STAT-CALIS programming statements)", .{});
        } else return invalid(cx, t, i);
        i = end + 1;
    }
    // SAS: "ERROR: Variable f cannot serve as a WEIGHT and a FREQ variable at
    // the same time." (reference run).
    if (s.freq != null and s.weight != null) {
        if (s.freq.? == s.weight.?) return cx.diags.fail(error.ParseError, 0, "Variable {s} cannot serve as a WEIGHT and a FREQ variable at the same time.", .{ds.columns.items[s.freq.?].name});
    }
    if (s.typed and (s.freq != null or s.weight != null or bys.lists.items.len > 0)) return gap(cx, 0, "FREQ, WEIGHT or BY with a TYPE= input data set is not verified against SAS output", .{});
    const p = path orelse return gap(cx, 0, "a model without a PATH statement (default or other model types) is not implemented (STAT-CALIS-002/-006)", .{});
    try parsePath(cx, ds, t, p[0], p[1], &s);
    if (s.var_list) |vl| {
        // VAR naming exactly the model variables only reorders Simple
        // Statistics (reference run); extra VAR variables become exogenous
        // variables of a non-saturated model.
        if (vl.len != s.xs.len + 1) return gap(cx, 0, "VAR variables outside the PATH model (non-saturated model) are not implemented (STAT-CALIS-002)", .{});
        for (vl) |c| if (c != s.y and std.mem.indexOfScalar(usize, s.xs, c) == null) return gap(cx, 0, "VAR variables outside the PATH model (non-saturated model) are not implemented (STAT-CALIS-002)", .{});
        // Exogenous parameters follow data set order in every reference
        // run; whether a VAR order that differs from it changes that is
        // not verified.
        var last: ?usize = null;
        for (vl) |c| if (c != s.y) {
            if (last) |l| if (c < l) return gap(cx, 0, "a VAR order of exogenous variables that differs from the data set order is not verified", .{});
            last = c;
        };
    }
    const pb = try bys.resolve(cx.arena, ds, cx.diags);
    const cols = try cx.arena.alloc(usize, pb.names.len);
    for (pb.names, 0..) |n, k| cols[k] = ds.indexOf(n).?;
    s.by_cols = cols;
    s.by_desc = pb.desc;
    s.notsorted = pb.notsorted;
    for (cols) |c| if (c == s.y or std.mem.indexOfScalar(usize, s.xs, c) != null) return gap(cx, 0, "a BY variable that is also a model variable is not verified", .{});
    return s;
}

fn parsePath(cx: proc.ProcCtx, ds: *const Dataset, t: []const lex.Token, start: usize, end: usize, s: *Spec) diag.Error!void {
    var i = start + 1;
    if (i >= end) return gap(cx, t[start].line, "an empty PATH statement is not implemented", .{});
    for (i..end) |j| if (at(t, j, .comma)) return gap(cx, t[j].line, "more than one PATH entry is not implemented (STAT-CALIS-012)", .{});
    if (!at(t, i, .name)) return invalid(cx, t, i);
    if (at(t, i + 1, .name)) return gap(cx, t[i].line, "several variables on the left of a PATH arrow are not implemented (STAT-CALIS-012)", .{});
    s.y = try column(cx, ds, t, i);
    i += 1;
    var arrow: Out = .empty;
    while (i < end and !at(t, i, .name)) : (i += 1) try arrow.appendSlice(cx.arena, switch (t[i].tag) {
        .lt => "<",
        .le => "<=",
        .gt => ">",
        .ge => ">=",
        .eq => "=",
        .minus => "-",
        .max_op => "<>",
        else => "?",
    });
    if (!std.mem.eql(u8, arrow.items, "<===")) return gap(cx, lineOf(t, start), "PATH arrow '{s}' is not implemented; only '<===' is verified (STAT-CALIS-012)", .{arrow.items});
    var xs: std.ArrayList(usize) = .empty;
    while (i < end) : (i += 1) {
        if (!at(t, i, .name)) return gap(cx, t[i].line, "PATH parameter specifications are not implemented (STAT-CALIS-012)", .{});
        const c = try column(cx, ds, t, i);
        if (c == s.y) return gap(cx, t[i].line, "a PATH from a variable to itself is not implemented", .{});
        if (std.mem.indexOfScalar(usize, xs.items, c) != null) return gap(cx, t[i].line, "a repeated PATH variable is not verified", .{});
        try xs.append(cx.arena, c);
    }
    if (xs.items.len == 0) return invalid(cx, t, end);
    s.xs = xs.items;
}

/// One analysed group: counts and the moment matrices of the model
/// variables in model order [y, x1..xk].
pub const Group = struct {
    read: usize,
    used: usize,
    /// N: sum of frequencies of the used records.
    nobs: f64,
    /// Records omitted for a missing model value / an invalid FREQ or WEIGHT.
    missing: usize = 0,
    dropped: usize = 0,
    mean: []f64,
    /// Covariance matrix (divisor N - 1), row-major p x p.
    cov: []f64,
};

/// Listwise deletion (p.1802: observations with a missing analysis
/// variable are not used by default ML) and the FREQ/WEIGHT omission rules.
pub fn moments(cx: proc.ProcCtx, s: Spec, rows: []const []const Value) diag.Error!Group {
    const p = s.xs.len + 1;
    const vars = try cx.arena.alloc(usize, p);
    vars[0] = s.y;
    @memcpy(vars[1..], s.xs);
    var g: Group = .{ .read = rows.len, .used = 0, .nobs = 0, .mean = try cx.arena.alloc(f64, p), .cov = try cx.arena.alloc(f64, p * p) };
    @memset(g.mean, 0);
    @memset(g.cov, 0);
    var wsum: f64 = 0;
    // p.1565: only the integer part of FREQ is used; FREQ < 1 or missing
    // drops the observation. p.1662: WEIGHT must be > 0 and nonmissing.
    // SAS counts the two kinds of omission in separate WARNINGs (reference
    // runs); which count an observation that is both incomplete and
    // badly weighted joins is not verified.
    for (rows) |row| {
        const miss = incomplete(row, vars);
        const bad = badCase(s, row);
        if (miss and bad) return gap(cx, 0, "an observation with both a missing model value and an invalid FREQ/WEIGHT value is not verified against SAS output", .{});
        if (miss) g.missing += 1;
        if (bad) g.dropped += 1;
    }
    // Two passes: weighted means, then centred cross products.
    for (rows) |row| {
        if (incomplete(row, vars) or badCase(s, row)) continue;
        const f: f64 = if (s.freq) |c| @trunc(row[c].num) else 1;
        const w: f64 = if (s.weight) |c| row[c].num else 1;
        g.used += 1;
        g.nobs += f;
        wsum += f * w;
        for (vars, 0..) |c, a| g.mean[a] += f * w * row[c].num;
    }
    if (g.used == 0) return g;
    for (g.mean) |*m| m.* /= wsum;
    for (rows) |row| {
        if (incomplete(row, vars) or badCase(s, row)) continue;
        const f: f64 = if (s.freq) |c| @trunc(row[c].num) else 1;
        const w: f64 = if (s.weight) |c| row[c].num else 1;
        for (vars, 0..) |ca, a| for (vars, 0..) |cb, b| {
            g.cov[a * p + b] += f * w * (row[ca].num - g.mean[a]) * (row[cb].num - g.mean[b]);
        };
    }
    // VARDEF=DF default: divisor N - 1 with N the frequency sum, weights
    // only in the numerator (reference WEIGHT run: var x = 188/11).
    for (g.cov) |*c| c.* /= g.nobs - 1;
    return g;
}
/// The moments of a TYPE=COV (N, MEAN, COV rows) or TYPE=CORR (N, MEAN,
/// STD, CORR rows) data set, p.1662; the COV/CORR values are taken as
/// divisor N - 1 covariances. Any other row type, a missing or repeated
/// entry, an asymmetric matrix or a missing N/MEAN/STD row is a gap.
pub fn typedMoments(cx: proc.ProcCtx, s: Spec) diag.Error!Group {
    const ds = s.input.ds;
    const p = s.xs.len + 1;
    const vars = try cx.arena.alloc(usize, p);
    vars[0] = s.y;
    @memcpy(vars[1..], s.xs);
    const tc = ds.indexOf("_TYPE_") orelse return gap(cx, 0, "a TYPE= data set without a _TYPE_ variable is not verified", .{});
    const nc = ds.indexOf("_NAME_") orelse return gap(cx, 0, "a TYPE= data set without a _NAME_ variable is not verified", .{});
    const is_corr = eq(ds.ds_type.?, "corr");
    var n: ?f64 = null;
    var mean: ?[]f64 = null;
    var sd: ?[]f64 = null;
    const m = try cx.arena.alloc(f64, p * p);
    const seen = try cx.arena.alloc(bool, p);
    @memset(seen, false);
    for (ds.rows.items) |row| {
        if (row[tc] != .str or row[nc] != .str) return gap(cx, 0, "a numeric _TYPE_ or _NAME_ variable is not verified", .{});
        const ty = std.mem.trim(u8, row[tc].str, " ");
        const vals = try cx.arena.alloc(f64, p);
        for (vars, 0..) |c, a| {
            if (selection.missing(row[c])) return gap(cx, 0, "a missing value in a TYPE= data set is not verified against SAS output", .{});
            vals[a] = row[c].num;
        }
        if (eq(ty, "N")) {
            if (n != null) return gap(cx, 0, "a repeated _TYPE_=N row is not verified", .{});
            for (vals) |v| if (v != vals[0]) return gap(cx, 0, "different N values per variable in a TYPE= data set are not verified", .{});
            n = vals[0];
        } else if (eq(ty, "MEAN") or (is_corr and eq(ty, "STD"))) {
            const slot = if (eq(ty, "MEAN")) &mean else &sd;
            if (slot.* != null) return gap(cx, 0, "a repeated _TYPE_={s} row is not verified", .{ty});
            slot.* = vals;
        } else if (eq(ty, if (is_corr) "CORR" else "COV")) {
            const name = std.mem.trim(u8, row[nc].str, " ");
            const r = for (vars, 0..) |c, a| {
                if (eq(ds.columns.items[c].name, name)) break a;
            } else continue; // a row of a variable outside the model
            if (seen[r]) return gap(cx, 0, "a repeated _NAME_={s} row is not verified", .{name});
            seen[r] = true;
            @memcpy(m[r * p .. r * p + p], vals);
        } else return gap(cx, 0, "_TYPE_={s} rows in a TYPE= data set are not verified", .{ty});
    }
    for (seen) |b| if (!b) return gap(cx, 0, "a TYPE= data set without a matrix row for every model variable is not verified", .{});
    const nn = n orelse return gap(cx, 0, "a TYPE= data set without a _TYPE_=N row is not verified", .{});
    const mu = mean orelse return gap(cx, 0, "a TYPE= data set without a _TYPE_=MEAN row is not verified", .{});
    if (is_corr and sd == null) return gap(cx, 0, "a TYPE=CORR data set without a _TYPE_=STD row (correlation analysis) is not verified", .{});
    if (!(nn >= 1) or nn != @trunc(nn)) return gap(cx, 0, "a nonpositive or fractional N in a TYPE= data set is not verified", .{});
    for (0..p) |a| for (0..p) |b| if (m[a * p + b] != m[b * p + a]) return gap(cx, 0, "an asymmetric matrix in a TYPE= data set is not verified", .{});
    if (sd) |d| for (0..p) |a| for (0..p) |b| {
        m[a * p + b] *= d[a] * d[b];
    };
    const used: usize = @intFromFloat(nn);
    return .{ .read = used, .used = used, .nobs = nn, .mean = mu, .cov = m };
}

fn badCase(s: Spec, row: []const Value) bool {
    if (s.freq) |c| if (selection.missing(row[c]) or !(@trunc(row[c].num) >= 1)) return true;
    if (s.weight) |c| if (selection.missing(row[c]) or !(row[c].num > 0)) return true;
    return false;
}
fn incomplete(row: []const Value, vars: []const usize) bool {
    for (vars) |c| if (selection.missing(row[c])) return true;
    return false;
}

/// Gauss-Jordan inverse with partial pivoting; null when singular.
fn inverse(a: A, m: []const f64, n: usize) !?[]f64 {
    const w = try a.dupe(f64, m);
    const inv = try a.alloc(f64, n * n);
    @memset(inv, 0);
    for (0..n) |k| inv[k * n + k] = 1;
    var scale: f64 = 0;
    for (m) |v| scale = @max(scale, @abs(v));
    for (0..n) |col| {
        var piv = col;
        for (col + 1..n) |r| if (@abs(w[r * n + col]) > @abs(w[piv * n + col])) {
            piv = r;
        };
        // Relative pivot threshold: 1e-12 of the largest entry.
        if (!(@abs(w[piv * n + col]) > 1e-12 * scale)) return null;
        if (piv != col) for (0..n) |c| {
            std.mem.swap(f64, &w[piv * n + c], &w[col * n + c]);
            std.mem.swap(f64, &inv[piv * n + c], &inv[col * n + c]);
        };
        const d = w[col * n + col];
        for (0..n) |c| {
            w[col * n + c] /= d;
            inv[col * n + c] /= d;
        }
        for (0..n) |r| if (r != col) {
            const f = w[r * n + col];
            if (f != 0) for (0..n) |c| {
                w[r * n + c] -= f * w[col * n + c];
                inv[r * n + c] -= f * inv[col * n + c];
            };
        };
    }
    return inv;
}

/// Parameters in listing order: k paths, k exogenous variances, the error
/// variance, then the exogenous covariances row-wise over the lower
/// triangle in PATH order ((2,1), (3,1), (3,2), ...: reference k = 3).
pub const Fit = struct {
    k: usize,
    theta: []f64,
    se: []f64,
    std: []f64,
    std_se: []f64,
    /// Model-implied (== sample) variance of y.
    total_y: f64,
    baseline_f: f64,
    pub fn nparm(self: Fit) usize {
        return self.theta.len;
    }
};

fn covIndex(k: usize, a: usize, b: usize) usize {
    // a > b, both 0-based exogenous indices.
    _ = k;
    return a * (a - 1) / 2 + b;
}

pub fn fit(a: A, g: Group, k: usize) !?Fit {
    const p = k + 1;
    const S = g.cov;
    const Sinv = (try inverse(a, S, p)) orelse return null;
    // Exogenous block and least-squares paths.
    const sxx = try a.alloc(f64, k * k);
    for (0..k) |r| for (0..k) |c| {
        sxx[r * k + c] = S[(r + 1) * p + c + 1];
    };
    const sxx_inv = (try inverse(a, sxx, k)) orelse return null;
    const beta = try a.alloc(f64, k);
    for (0..k) |r| {
        beta[r] = 0;
        for (0..k) |c| beta[r] += sxx_inv[r * k + c] * S[c + 1];
    }
    var psi = S[0];
    for (0..k) |r| psi -= beta[r] * S[r + 1];
    const ncov = k * (k - 1) / 2;
    const t = 2 * k + 1 + ncov;
    const theta = try a.alloc(f64, t);
    for (0..k) |j| theta[j] = beta[j];
    for (0..k) |j| theta[k + j] = S[(j + 1) * p + j + 1];
    theta[2 * k] = psi;
    for (1..k) |r| for (0..r) |c| {
        theta[2 * k + 1 + covIndex(k, r, c)] = S[(r + 1) * p + c + 1];
    };
    // dSigma/dtheta_i, each p x p, from Sigma_xx = Phi, Sigma_xy = Phi beta,
    // sigma_yy = beta' Phi beta + psi.
    const phib = try a.alloc(f64, k);
    for (0..k) |r| phib[r] = S[r + 1]; // Phi beta == S_xy at the solution
    const D = try a.alloc(f64, t * p * p);
    @memset(D, 0);
    for (0..k) |j| {
        const d = D[j * p * p ..][0 .. p * p];
        for (0..k) |r| {
            d[(r + 1) * p] = sxx[r * k + j];
            d[r + 1] = sxx[r * k + j];
        }
        d[0] = 2 * phib[j];
    }
    for (0..k) |j| {
        const d = D[(k + j) * p * p ..][0 .. p * p];
        d[(j + 1) * p + j + 1] = 1;
        d[(j + 1) * p] = beta[j];
        d[j + 1] = beta[j];
        d[0] = beta[j] * beta[j];
    }
    D[2 * k * p * p] = 1;
    for (1..k) |r| for (0..r) |c| {
        const d = D[(2 * k + 1 + covIndex(k, r, c)) * p * p ..][0 .. p * p];
        d[(r + 1) * p + c + 1] = 1;
        d[(c + 1) * p + r + 1] = 1;
        d[(r + 1) * p] = beta[c];
        d[r + 1] = beta[c];
        d[(c + 1) * p] = beta[r];
        d[c + 1] = beta[r];
        d[0] = 2 * beta[r] * beta[c];
    };
    // Information (n/2) tr(S^-1 D_i S^-1 D_j); M_i = S^-1 D_i.
    const n = g.nobs - 1;
    const M = try a.alloc(f64, t * p * p);
    for (0..t) |q| {
        const d = D[q * p * p ..][0 .. p * p];
        const m = M[q * p * p ..][0 .. p * p];
        for (0..p) |r| for (0..p) |c| {
            var sum: f64 = 0;
            for (0..p) |l| sum += Sinv[r * p + l] * d[l * p + c];
            m[r * p + c] = sum;
        };
    }
    const info = try a.alloc(f64, t * t);
    for (0..t) |q1| for (0..t) |q2| {
        const m1 = M[q1 * p * p ..][0 .. p * p];
        const m2 = M[q2 * p * p ..][0 .. p * p];
        var tr: f64 = 0;
        for (0..p) |r| for (0..p) |c| {
            tr += m1[r * p + c] * m2[c * p + r];
        };
        info[q1 * t + q2] = n / 2 * tr;
    };
    const acov = (try inverse(a, info, t)) orelse return null;
    const se = try a.alloc(f64, t);
    for (0..t) |q| se[q] = @sqrt(acov[q * t + q]);
    // Standardized values and their analytic gradients.
    const v = S[0];
    const dv = try a.alloc(f64, t);
    for (0..t) |q| dv[q] = D[q * p * p];
    const stdv = try a.alloc(f64, t);
    const std_se = try a.alloc(f64, t);
    const grad = try a.alloc(f64, t);
    for (0..t) |q| {
        @memset(grad, 0);
        var is_fixed = false;
        if (q < k) {
            const j = q;
            const phi = theta[k + j];
            stdv[q] = beta[j] * @sqrt(phi) / @sqrt(v);
            grad[j] += @sqrt(phi / v);
            grad[k + j] += beta[j] / (2 * @sqrt(phi * v));
            for (0..t) |r| grad[r] -= 0.5 * beta[j] * @sqrt(phi) * std.math.pow(f64, v, -1.5) * dv[r];
        } else if (q < 2 * k) {
            stdv[q] = 1;
            is_fixed = true;
        } else if (q == 2 * k) {
            stdv[q] = psi / v;
            grad[2 * k] += 1 / v;
            for (0..t) |r| grad[r] -= psi / (v * v) * dv[r];
        } else {
            // Recover (r, c) of this covariance.
            var r: usize = 1;
            var c: usize = 0;
            outer: for (1..k) |rr| for (0..rr) |cc| if (2 * k + 1 + covIndex(k, rr, cc) == q) {
                r = rr;
                c = cc;
                break :outer;
            };
            const pa = theta[k + r];
            const pb = theta[k + c];
            const f = theta[q];
            stdv[q] = f / @sqrt(pa * pb);
            grad[q] = 1 / @sqrt(pa * pb);
            grad[k + r] = -0.5 * f * std.math.pow(f64, pa, -1.5) / @sqrt(pb);
            grad[k + c] = -0.5 * f * std.math.pow(f64, pb, -1.5) / @sqrt(pa);
        }
        if (is_fixed) {
            std_se[q] = std.math.nan(f64);
            continue;
        }
        var var_s: f64 = 0;
        for (0..t) |r| for (0..t) |c| {
            var_s += grad[r] * acov[r * t + c] * grad[c];
        };
        std_se[q] = @sqrt(var_s);
    }
    // Baseline (independence) ML function value: sum log s_ii - log |S|.
    var logdet: f64 = 0;
    {
        // log|S| via the LU-free route: |S| = 1/|S^-1| is avoided; use a
        // Cholesky factor of S (positive definite was required above).
        const L = try a.dupe(f64, S);
        for (0..p) |j| {
            var d = L[j * p + j];
            for (0..j) |l| d -= L[j * p + l] * L[j * p + l];
            if (!(d > 0)) return null;
            const r = @sqrt(d);
            L[j * p + j] = r;
            logdet += 2 * @log(r);
            for (j + 1..p) |i| {
                var x = L[i * p + j];
                for (0..j) |l| x -= L[i * p + l] * L[j * p + l];
                L[i * p + j] = x / r;
            }
        }
    }
    var base: f64 = -logdet;
    for (0..p) |j| base += @log(S[j * p + j]);
    return .{ .k = k, .theta = theta, .se = se, .std = stdv, .std_se = std_se, .total_y = v, .baseline_f = base };
}

// ---------------------------------------------------------------- listing

fn pad(a: A, out: *Out, text: []const u8, w: usize, right: bool) !void {
    if (right) try out.appendNTimes(a, ' ', w -| text.len);
    try out.appendSlice(a, text);
    if (!right) try out.appendNTimes(a, ' ', w -| text.len);
}
fn centered(a: A, out: *Out, text: []const u8, w: usize) !void {
    try out.appendNTimes(a, ' ', (w -| text.len) / 2);
    try out.appendSlice(a, text);
    try out.append(a, '\n');
}
fn fixed(a: A, x: f64, d: usize) ![]const u8 {
    if (std.math.isNan(x)) return ".";
    return switch (d) {
        1 => std.fmt.allocPrint(a, "{d:.1}", .{x}),
        4 => std.fmt.allocPrint(a, "{d:.4}", .{x}),
        else => std.fmt.allocPrint(a, "{d:.5}", .{x}),
    };
}
/// t value field: 4 decimals below 100 in magnitude, 1 decimal from 100 up
/// to 99999.9 (reference runs: 92.2965, -93.0743, 138.6, -139.4, 5797.0,
/// -93377.8). Larger values (SAS drops the decimals) and the rounding
/// band just below 100 are unverified.
fn tKnown(x: f64) bool {
    const m = @abs(x);
    return m < 99.99995 or (m >= 100 and m < 99999.95);
}
fn tValue(a: A, x: f64) ![]const u8 {
    return fixed(a, x, if (@abs(x) < 100) 4 else 1);
}
fn pvalue(a: A, p: f64) ![]const u8 {
    if (std.math.isNan(p)) return ".";
    if (p < 0.0001) return "<.0001";
    return fixed(a, p, 4);
}

const Ctx = struct {
    a: A,
    out: *Out,
    s: Spec,
    ds: *Dataset,
    by_row: ?[]const Value,
    titles: ?*const @import("../sql.zig").Titles,
    first: *bool,

    fn name(self: Ctx, c: usize) []const u8 {
        return self.ds.columns.items[c].name;
    }
    fn page(self: Ctx, subtitle: []const u8) !void {
        const a = self.a;
        if (!self.first.*) if (self.titles) |titles| {
            const before = self.out.items.len;
            try titles.emitTitles(a, self.out);
            if (self.out.items.len > before) try self.out.insert(a, before, '\n');
        };
        self.first.* = false;
        if (self.by_row) |row| {
            // The shared BY line is centered; the reference listings
            // (OPTIONS NOCENTER) print it at column 1.
            var line: Out = .empty;
            try by.appendLine(a, &line, self.ds, row, self.s.by_cols);
            const text = std.mem.trim(u8, line.items, " \n");
            if (text.len > 0) try self.out.print(a, "\n{s}\n", .{text});
            try self.out.append(a, '\n');
        } else try self.out.append(a, '\n');
        try self.out.print(a, "The CALIS Procedure\nCovariance Structure Analysis: {s}\n", .{subtitle});
    }
};

/// Fails loud when a value would not fit its verified column width.
fn fits(text: []const u8, w: usize) bool {
    return text.len <= w;
}

const Row = struct { cells: []const []const u8 };

fn render(cx: proc.ProcCtx, c: Ctx, g: Group, f: Fit) diag.Error!void {
    const a = c.a;
    const out = c.out;
    const s = c.s;
    const k = s.xs.len;
    const p = k + 1;
    // Check widths of every printed number first (no partial listing).
    for (0..f.nparm()) |q| {
        for ([_]f64{ f.theta[q], f.se[q], f.std[q], f.std_se[q] }) |x| if (!fits(try fixed(a, x, 5), 10)) return gap(cx, 0, "an estimate or standard error wider than the verified 10-column field is not verified", .{});
        for ([_]f64{ f.theta[q] / f.se[q], f.std[q] / f.std_se[q] }) |x| if (!std.math.isNan(x) and !tKnown(x)) return gap(cx, 0, "a t value with |t| >= 99999.95 or within 5E-5 below 100 is not verified for the listing field", .{});
    }
    // Reference runs: SAS prints standard errors below 0.001 with more
    // significant digits (0.0001725) and starts error variances below about
    // 0.01 at 0.01 and iterates; neither is implemented.
    for (0..f.nparm()) |q| for ([_]f64{ f.theta[q], f.se[q], f.std[q], f.std_se[q] }) |x| {
        if (x != 0 and @abs(x) < 0.001) return gap(cx, 0, "an estimate or standard error below 0.001 in magnitude is not verified for the listing field", .{});
    };
    if (f.theta[2 * k] < 0.015) return gap(cx, 0, "an error variance below 0.015 (SAS starts it at 0.01 and iterates) is not verified against SAS output", .{});
    for (g.mean) |m| if (!fits(try fixed(a, m, 5), 10)) return gap(cx, 0, "a mean wider than the verified 10-column field is not verified", .{});
    // ---- page 1: Model and Initial Values
    try c.page("Model and Initial Values");
    {
        const dname = blk: {
            const upper = try std.ascii.allocUpperString(a, s.data_name);
            break :blk if (std.mem.indexOfScalar(u8, upper, '.') == null) try std.fmt.allocPrint(a, "WORK.{s}", .{upper}) else upper;
        };
        const rows = [_][2][]const u8{
            .{ "Data Set", dname },
            .{ "N Records Read", try std.fmt.allocPrint(a, "{d}", .{g.read}) },
            .{ "N Records Used", try std.fmt.allocPrint(a, "{d}", .{g.used}) },
            .{ "N Obs", try std.fmt.allocPrint(a, "{d}", .{@as(u64, @intFromFloat(g.nobs))}) },
            .{ "Model Type", "PATH" },
            .{ "Analysis", "Covariances" },
        };
        var vw: usize = 0;
        for (rows) |r| vw = @max(vw, r[1].len);
        const w = 16 + 4 + vw;
        try out.append(a, '\n');
        try centered(a, out, "Modeling Information", w);
        try centered(a, out, "Maximum Likelihood Estimation", w);
        try out.append(a, '\n');
        for (rows) |r| {
            // TYPE=COV/CORR input lists no record counts (reference runs).
            if (s.typed and std.mem.startsWith(u8, r[0], "N Records")) continue;
            try pad(a, out, r[0], 20, false);
            try pad(a, out, r[1], vw, false);
            try out.append(a, '\n');
        }
    }
    {
        // Variables in the Model: names sorted case-insensitively.
        const exo = try a.dupe([]const u8, blk: {
            const names = try a.alloc([]const u8, k);
            for (s.xs, names) |col, *n| n.* = c.name(col);
            break :blk names;
        });
        std.mem.sort([]const u8, exo, {}, struct {
            fn lt(_: void, x: []const u8, y: []const u8) bool {
                return std.ascii.lessThanIgnoreCase(x, y);
            }
        }.lt);
        const exo_text = try std.mem.join(a, "  ", exo);
        const endo_text = c.name(s.y);
        const vw = @max(12, 1 + @max(exo_text.len, endo_text.len));
        const cw = 27 + vw;
        try out.appendSlice(a, "\n\n");
        try centered(a, out, "Variables in the Model", cw);
        try out.append(a, '\n');
        const lines = [_][3][]const u8{ .{ "Endogenous", "Manifest", endo_text }, .{ "", "Latent", "" }, .{ "Exogenous", "Manifest", exo_text }, .{ "", "Latent", "" } };
        for (lines) |l| {
            try pad(a, out, l[0], 14, false);
            try pad(a, out, l[1], 12, false);
            try out.append(a, ' ');
            try pad(a, out, l[2], vw - 1, false);
            try out.append(a, '\n');
        }
        try out.append(a, '\n');
        try centered(a, out, "Number of Endogenous Variables = 1", cw);
        try centered(a, out, try std.fmt.allocPrint(a, "Number of Exogenous Variables  = {d}", .{k}), cw);
    }
    try paramTables(c, f, .initial);
    // ---- page 2: Descriptive Statistics
    try c.page("Descriptive Statistics");
    {
        var order: std.ArrayList(usize) = .empty; // indices into [y, xs]
        if (s.var_list) |vl| {
            for (vl) |col| try order.append(a, modelIndex(s, col));
        } else {
            for (0..c.ds.columns.items.len) |col| if (col == s.y or std.mem.indexOfScalar(usize, s.xs, col) != null) try order.append(a, modelIndex(s, col));
        }
        var nw: usize = 8;
        for (order.items) |m| nw = @max(nw, c.name(modelColumn(s, m)).len);
        const w = nw + 28;
        try out.append(a, '\n');
        try centered(a, out, "Simple Statistics", w);
        try out.appendSlice(a, " \n");
        try out.appendNTimes(a, ' ', (nw - 8) / 2);
        try pad(a, out, "Variable", nw - (nw - 8) / 2, false);
        try out.appendSlice(a, "          Mean       Std Dev\n\n");
        for (order.items) |m| {
            try pad(a, out, c.name(modelColumn(s, m)), nw, false);
            try pad(a, out, try fixed(a, g.mean[m], 5), 14, true);
            try pad(a, out, try fixed(a, @sqrt(g.cov[m * p + m]), 5), 14, true);
            try out.append(a, '\n');
        }
    }
    // ---- page 3: Optimization start. In a saturated model the start
    // values (observed moments) reproduce S exactly: the objective and its
    // gradient are identically zero (SAS prints rounding residue there).
    try c.page("Optimization");
    try literal(a, out,
        \\
        \\        Initial Estimation Methods
        \\
        \\       1    Observed Moments of Variables
        \\       2    McDonald Method              @
        \\       3    Two-Stage Least Squares      @
        \\
        \\
        \\              Optimization Start
        \\              Parameter Estimates
        \\ @
        \\    N    Parameter      Estimate      Gradient
        \\
        \\
    );
    for (try display(a, s), 0..) |q, d| {
        try out.print(a, "{d:>5}    ", .{d + 1});
        try pad(a, out, try parmName(a, k, d), 9, false);
        try pad(a, out, try fixed(a, f.theta[q], 5), 14, true);
        try out.appendSlice(a, "             0\n");
    }
    try out.appendSlice(a, "\n        Value of Objective Function = 0\n");
    // ---- page 4: Levenberg-Marquardt (the CALIS default below 40
    // parameters, nloptions.zig). Zero iterations: the start satisfies
    // ABSGCONV; the call counts are those of every such reference run.
    try c.page("Optimization");
    try literal(a, out, try std.fmt.allocPrint(a,
        \\
        \\Levenberg-Marquardt Optimization
        \\
        \\Scaling Update of More (1978)
        \\
        \\Parameter Estimates             {d:>8}
        \\Functions (Observations)        {d:>8}
        \\
        \\                                             Optimization Start
        \\
        \\Active Constraints                                  0  Objective Function                                  0
        \\Max Abs Gradient Element                            0  Radius                                              1
        \\
        \\                                            Optimization Results
        \\
        \\Iterations                                          0  Function Calls                                      4
        \\Jacobian Calls                                      1  Active Constraints                                  0
        \\Objective Function                                  0  Max Abs Gradient Element                            0
        \\Lambda                                              0  Actual Over Pred Change                             0
        \\Radius                                              1                                                       @
        \\
        \\Convergence criterion (ABSGCONV=0.00001) satisfied.                                               @
        \\
    , .{ f.nparm(), p * (p + 1) / 2 }));
    // ---- page 5: Fit Summary (df = 0 throughout).
    try c.page("Maximum Likelihood Estimation");
    {
        const N = g.nobs;
        const n = N - 1;
        const t: f64 = @floatFromInt(f.nparm());
        const pf: f64 = @floatFromInt(p);
        const df0 = p * (p - 1) / 2;
        const chi0 = n * f.baseline_f;
        const dot = ".";
        const rows = [_][3][]const u8{
            .{ "Modeling Info", "Number of Observations", try std.fmt.allocPrint(a, "{d}", .{@as(u64, @intFromFloat(N))}) },
            .{ "", "Number of Variables", try std.fmt.allocPrint(a, "{d}", .{p}) },
            .{ "", "Number of Moments", try std.fmt.allocPrint(a, "{d}", .{p * (p + 1) / 2}) },
            .{ "", "Number of Parameters", try std.fmt.allocPrint(a, "{d}", .{f.nparm()}) },
            .{ "", "Number of Active Constraints", "0" },
            .{ "", "Baseline Model Function Value", try fixed(a, f.baseline_f, 4) },
            .{ "", "Baseline Model Chi-Square", try fixed(a, chi0, 4) },
            .{ "", "Baseline Model Chi-Square DF", try std.fmt.allocPrint(a, "{d}", .{df0}) },
            .{ "", "Pr > Baseline Model Chi-Square", try pvalue(a, logit.chiTail(chi0, df0)) },
            .{ "Absolute Index", "Fit Function", "0.0000" },
            .{ "", "Chi-Square", "0.0000" },
            .{ "", "Chi-Square DF", "0" },
            .{ "", "Pr > Chi-Square", dot },
            .{ "", "Z-Test of Wilson & Hilferty", dot },
            .{ "", "Hoelter Critical N", dot },
            .{ "", "Root Mean Square Residual (RMR)", "0.0000" },
            .{ "", "Standardized RMR (SRMR)", "0.0000" },
            .{ "", "Goodness of Fit Index (GFI)", "1.0000" },
            .{ "Parsimony Index", "Adjusted GFI (AGFI)", dot },
            .{ "", "Parsimonious GFI", "0.0000" },
            .{ "", "RMSEA Estimate", dot },
            .{ "", "Probability of Close Fit", dot },
            // ECVI = F + 2t/(N - p - 2) (reference runs N = 6, 12, 14).
            .{ "", "ECVI Estimate", try fixed(a, 2 * t / (N - pf - 2), 4) },
            .{ "", "ECVI Lower 90% Confidence Limit", dot },
            .{ "", "ECVI Upper 90% Confidence Limit", dot },
            .{ "", "Akaike Information Criterion", try fixed(a, 2 * t, 4) },
            .{ "", "Bozdogan CAIC", try fixed(a, t * (@log(N) + 1), 4) },
            .{ "", "Schwarz Bayesian Criterion", try fixed(a, t * @log(N), 4) },
            .{ "", "McDonald Centrality", "1.0000" },
            // CFI = 1 - max(chi - df, 0) / max(chi - df, chi0 - df0, 0): 0/0
            // (missing) when the baseline chi-square does not exceed its df
            // (reference run, baseline chi-square 0.5268 on 1 df).
            .{ "Incremental Index", "Bentler Comparative Fit Index", if (chi0 > @as(f64, @floatFromInt(df0))) "1.0000" else dot },
            .{ "", "Bentler-Bonett NFI", "1.0000" },
            .{ "", "Bentler-Bonett Non-normed Index", dot },
            .{ "", "Bollen Normed Index Rho1", dot },
            .{ "", "Bollen Non-normed Index Delta2", "1.0000" },
            .{ "", "James et al. Parsimonious NFI", "0.0000" },
        };
        if (!(N - pf - 2 > 0)) return gap(cx, 0, "ECVI with N <= p + 2 is not verified", .{});
        try out.append(a, '\n');
        try centered(a, out, "Fit Summary", 66);
        try out.append(a, '\n');
        for (rows) |r| {
            if (!fits(r[2], 10)) return gap(cx, 0, "a fit statistic wider than the verified field is not verified", .{});
            try pad(a, out, r[0], 21, false);
            try pad(a, out, r[1], 35, false);
            try pad(a, out, r[2], 10, true);
            try out.append(a, '\n');
        }
    }
    // ---- page 6: estimates
    try c.page("Maximum Likelihood Estimation");
    try paramTables(c, f, .final);
    {
        var nw: usize = 8;
        nw = @max(nw, c.name(s.y).len);
        const w = nw + 40;
        try out.appendSlice(a, "\n\n");
        try centered(a, out, "Squared Multiple Correlations", w);
        try out.appendSlice(a, " \n");
        try out.appendNTimes(a, ' ', nw);
        try out.appendSlice(a, "         Error         Total\n");
        try pad(a, out, "Variable", nw, false);
        try out.appendSlice(a, "      Variance      Variance    R-Square\n\n");
        const psi = f.theta[2 * k];
        try pad(a, out, c.name(s.y), nw, false);
        try pad(a, out, try fixed(a, psi, 5), 14, true);
        try pad(a, out, try fixed(a, f.total_y, 5), 14, true);
        try pad(a, out, try fixed(a, 1 - psi / f.total_y, 4), 12, true);
        try out.append(a, '\n');
    }
    // ---- page 7: standardized
    try c.page("Maximum Likelihood Estimation");
    try paramTables(c, f, .standardized);
}

/// Appends a listing literal; a '@' before a newline keeps the trailing
/// blanks SAS pads those lines with (editors strip them from source).
fn literal(a: A, out: *Out, text: []const u8) !void {
    for (text, 0..) |ch, i| {
        if (ch == '@' and i + 1 < text.len and text[i + 1] == '\n') continue;
        try out.append(a, ch);
    }
}

fn modelIndex(s: Spec, col: usize) usize {
    if (col == s.y) return 0;
    return 1 + std.mem.indexOfScalar(usize, s.xs, col).?;
}
fn modelColumn(s: Spec, m: usize) usize {
    return if (m == 0) s.y else s.xs[m - 1];
}
fn parmName(a: A, k: usize, d: usize) ![]const u8 {
    if (d < k) return std.fmt.allocPrint(a, "_Parm{d}", .{d + 1});
    return std.fmt.allocPrint(a, "_Add{d}", .{d - k + 1});
}
/// Path positions of the exogenous variables in data set order: SAS lists
/// (and numbers) exogenous variances and covariances in that order, not in
/// PATH order (reference run `path y <=== z x`).
fn exoOrder(a: A, s: Spec) ![]usize {
    const ex = try a.alloc(usize, s.xs.len);
    for (ex, 0..) |*e, j| e.* = j;
    std.mem.sort(usize, ex, s.xs, struct {
        fn lt(xs: []const usize, l: usize, r: usize) bool {
            return xs[l] < xs[r];
        }
    }.lt);
    return ex;
}
/// Theta index of each listed parameter, in listing (and _Add numbering)
/// order: paths, exogenous variances, error variance, covariances.
fn display(a: A, s: Spec) ![]usize {
    const k = s.xs.len;
    const ex = try exoOrder(a, s);
    var list: std.ArrayList(usize) = .empty;
    for (0..k) |j| try list.append(a, j);
    for (ex) |e| try list.append(a, k + e);
    try list.append(a, 2 * k);
    for (1..k) |r| for (0..r) |c| {
        try list.append(a, 2 * k + 1 + covIndex(k, @max(ex[r], ex[c]), @min(ex[r], ex[c])));
    };
    return list.items;
}

const Kind = enum { initial, final, standardized };

fn paramTables(c: Ctx, f: Fit, kind: Kind) !void {
    const a = c.a;
    const out = c.out;
    const s = c.s;
    const k = s.xs.len;
    const ex = try exoOrder(a, s);
    const prefix: []const u8 = switch (kind) {
        .initial => "Initial Estimates for ",
        .final => "",
        .standardized => "Standardized Results for ",
    };
    const extra: usize = if (kind == .initial) 0 else 38; // Error, t Value, Pr > |t|
    // PATH table.
    const w1: usize = @max(4, c.name(s.y).len);
    var w2: usize = 4;
    for (s.xs) |x| w2 = @max(w2, c.name(x).len);
    const span = w1 + 12 + w2;
    {
        const w = span + 4 + 9 + 4 + 10 + extra;
        try out.appendSlice(a, if (kind == .initial) "\n\n" else "\n");
        try centered(a, out, try std.fmt.allocPrint(a, "{s}PATH List", .{prefix}), w);
        try out.appendSlice(a, " \n");
        if (kind != .initial) {
            try out.appendNTimes(a, ' ', span + 4 + 9 + 4 + 10 + 6);
            try out.appendSlice(a, "Standard\n");
        }
        const dashes = span - 4;
        try out.appendNTimes(a, '-', dashes / 2);
        try out.appendSlice(a, "Path");
        try out.appendNTimes(a, '-', dashes - dashes / 2);
        try out.appendSlice(a, "    Parameter      Estimate");
        if (kind != .initial) try out.appendSlice(a, "         Error     t Value    Pr > |t|");
        try out.appendSlice(a, "\n\n");
        for (0..k) |j| {
            try pad(a, out, c.name(s.y), w1 + 4, false);
            try out.appendSlice(a, "<===    ");
            try pad(a, out, c.name(s.xs[j]), w2 + 4, false);
            try cells(c, f, kind, j, j);
        }
    }
    // Variance table.
    {
        var vw: usize = 8;
        vw = @max(vw, c.name(s.y).len);
        for (s.xs) |x| vw = @max(vw, c.name(x).len);
        const w = 9 + 4 + vw + 4 + 9 + 4 + 10 + extra;
        try out.appendSlice(a, "\n\n");
        try centered(a, out, try std.fmt.allocPrint(a, "{s}Variance Parameters", .{prefix}), w);
        try out.appendSlice(a, " \n");
        try out.appendSlice(a, "Variance");
        if (kind != .initial) {
            try out.appendNTimes(a, ' ', 9 + 4 + vw + 4 + 9 + 4 + 10 + 6 - 8);
            try out.appendSlice(a, "Standard");
        }
        try out.appendSlice(a, "\nType         ");
        try pad(a, out, "Variable", vw, false);
        try out.appendSlice(a, "    Parameter      Estimate");
        if (kind != .initial) try out.appendSlice(a, "         Error     t Value    Pr > |t|");
        try out.appendSlice(a, "\n\n");
        for (0..k + 1) |j| {
            const label: []const u8 = if (j == 0) "Exogenous" else if (j == k) "Error" else "";
            try pad(a, out, label, 13, false);
            try pad(a, out, c.name(if (j < k) s.xs[ex[j]] else s.y), vw + 4, false);
            try cells(c, f, kind, if (j < k) k + ex[j] else 2 * k, k + j);
        }
        if (kind == .initial) try out.appendSlice(a, "\nNOTE: Parameters with prefix '_Add' are added by PROC CALIS.\n");
    }
    if (k < 2) return;
    {
        var cw: usize = 4;
        for (s.xs) |x| cw = @max(cw, c.name(x).len);
        const w = cw + 4 + cw + 4 + 9 + 4 + 10 + extra;
        try out.appendSlice(a, "\n\n");
        try centered(a, out, try std.fmt.allocPrint(a, "{s}Covariances Among Exogenous Variables", .{prefix}), w);
        try out.appendSlice(a, " \n");
        if (kind != .initial) {
            try out.appendNTimes(a, ' ', cw + 4 + cw + 4 + 9 + 4 + 10 + 6);
            try out.appendSlice(a, "Standard\n");
        }
        try pad(a, out, "Var1", cw + 4, false);
        try pad(a, out, "Var2", cw + 4, false);
        try out.appendSlice(a, "Parameter      Estimate");
        if (kind != .initial) try out.appendSlice(a, "         Error     t Value    Pr > |t|");
        try out.appendSlice(a, "\n\n");
        var d = 2 * k + 1;
        for (1..k) |r| for (0..r) |cc| {
            try pad(a, out, c.name(s.xs[ex[r]]), cw + 4, false);
            try pad(a, out, c.name(s.xs[ex[cc]]), cw + 4, false);
            try cells(c, f, kind, 2 * k + 1 + covIndex(k, @max(ex[r], ex[cc]), @min(ex[r], ex[cc])), d);
            d += 1;
        };
        if (kind == .initial) try out.appendSlice(a, "\nNOTE: Parameters with prefix '_Add' are added by PROC CALIS.\n");
    }
}

/// One parameter row's cells: `q` is the theta index, `d` the listing
/// position that names it.
fn cells(c: Ctx, f: Fit, kind: Kind, q: usize, d: usize) !void {
    const a = c.a;
    const out = c.out;
    try pad(a, out, try parmName(a, c.s.xs.len, d), 9, false);
    switch (kind) {
        .initial => try out.appendSlice(a, "             ."),
        .final, .standardized => {
            const est = if (kind == .final) f.theta[q] else f.std[q];
            const se = if (kind == .final) f.se[q] else f.std_se[q];
            try pad(a, out, try fixed(a, est, 5), 14, true);
            if (std.math.isNan(se)) {
                try out.appendNTimes(a, ' ', 38);
            } else {
                const tv = est / se;
                try pad(a, out, try fixed(a, se, 5), 14, true);
                try pad(a, out, try tValue(a, tv), 12, true);
                try pad(a, out, try pvalue(a, logit.chiTail(tv * tv, 1)), 12, true);
            }
        },
    }
    try out.append(a, '\n');
}

pub fn run(cx: proc.ProcCtx, out: *Out, t: []const lex.Token) diag.Error!void {
    const s = try parse(cx, t);
    const ds = s.input.ds;
    const slices = try by.checkedSlices(cx.arena, ds, s.by_cols, s.by_desc, s.notsorted, cx.diags);
    const dn = blk: {
        const upper = try std.ascii.allocUpperString(cx.arena, s.data_name);
        break :blk if (std.mem.indexOfScalar(u8, upper, '.') == null) try std.fmt.allocPrint(cx.arena, "WORK.{s}", .{upper}) else upper;
    };
    // Reference run: an empty DATA= set is a NOTE, no listing, rc 0.
    if (ds.rows.items.len == 0) return cx.diags.note(0, "No observations in data set {s} or current by group.", .{dn});
    var first = true;
    for (slices) |slice| {
        const g = if (s.typed) try typedMoments(cx, s) else try moments(cx, s, slice.rows);
        const p = s.xs.len + 1;
        if (g.missing > 0) try cx.diags.warnStatus(0, "{d} of {d} observations in data set {s} omitted due to missing values.", .{ g.missing, g.read, dn });
        if (g.dropped > 0) try cx.diags.warnStatus(0, "{d} of {d} observations in data set {s} omitted due to nonpositive weight or truncated frequency.", .{ g.dropped, g.read, dn });
        if (g.used == 0 and s.by_cols.len == 0) return cx.diags.fail(error.ParseError, 0, "All observations in data set {s} have missing values, or the sum of weights or frequencies is nonpositive.", .{dn});
        if (g.used == 0 or !(g.nobs > @as(f64, @floatFromInt(p)) + 2)) return gap(cx, 0, "a group with too few complete observations (N <= p + 2) is not verified against SAS output", .{});
        // LEVMAR is the default only below 40 parameters (nloptions.zig).
        if (2 * s.xs.len + 1 + s.xs.len * (s.xs.len -| 1) / 2 >= 40) return gap(cx, 0, "40 or more parameters (QUANEW default optimizer) are not implemented (STAT-CALIS optimization tickets)", .{});
        const f = (try fit(cx.arena, g, s.xs.len)) orelse return gap(cx, 0, "a singular sample covariance matrix is not verified against SAS output", .{});
        const c: Ctx = .{ .a = cx.arena, .out = out, .s = s, .ds = ds, .by_row = if (s.by_cols.len > 0) slice.rep else null, .titles = cx.listing_titles, .first = &first };
        try render(cx, c, g, f);
    }
}

test {
    _ = @import("calis_tests.zig");
}
