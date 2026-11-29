//! STAT-REG-001: TYPE=CORR / TYPE=COV / TYPE=SSCP input for PROC REG
//! (S154 "Input Data Sets", PDF pp. 8588-8590).
//!
//! REG fits from the corrected crossproducts, the means and N only. Instead
//! of a second fitting path, each BY group of the summary set is expanded to N
//! synthetic observations whose means and crossproducts equal the stored ones
//! exactly (up to rounding): x_r = mean + sum_j H[r][j] * L[.][j], where L is
//! the Cholesky factor of the CSSCP matrix and H holds k Helmert columns that
//! are orthonormal and orthogonal to the constant (so the means are kept).
//! Every statistic REG prints from such a set is a function of those moments,
//! so the ordinary fit reproduces SAS. Statements and options that need the
//! original observations are stripped by the caller (reg_parse) as SAS does.
//! SAS 9.4 runs (STAT-REG-001 close-out): a SUMWGT row W replaces N in the
//! intercept crossproduct only (SSCP Intercept row W, W*mean; CSSCP and the
//! DF still from N; so only the Intercept SE/t/p move). The expansion then
//! gives each row weight W/N and scales the deviations by sqrt(N/W), in the
//! weight column `sumwgt_column`, applied by REG without a Weight line. Unequal N
//! uses the smallest N of the variables the step names, with a NOTE; a
//! CORR/COV set without MEAN takes every mean as 0, with a NOTE.
//! STAT-REGTYPED-001: non-integer N, N below the number of variables plus
//! one, an indefinite (pairwise) matrix and a zero-mean set with N = 2k whose
//! anchored mean is inexact cannot be expanded to observations; for CORR/COV
//! sets without SUMWGT they are collected as `Moment`s and fitted directly
//! (reg_moment.zig). SUMWGT in TYPE=UCOV: N*UCOV crossproducts, W*mean sums
//! (SAS 9.4 run); a W that makes the CSSCP indefinite stays loud.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Value = @import("../value.zig").Value;
const eq = std.ascii.eqlIgnoreCase;

pub const Kind = enum { corr, cov, sscp, ucov };

/// Internal per-row weight column of an expanded set with a SUMWGT row.
pub const sumwgt_column = "_REG_SUMWGT_";

pub fn kindOf(ty: []const u8) ?Kind {
    if (eq(ty, "CORR")) return .corr;
    if (eq(ty, "COV")) return .cov;
    if (eq(ty, "SSCP")) return .sscp;
    if (eq(ty, "UCOV")) return .ucov; // STAT-DATASET-008
    return null;
}

/// SAS assumes this N when a TYPE=CORR/COV/SSCP set has no N observation
/// (SAS 9.4 run: Corrected Total DF 9999).
const default_n: f64 = 10000;

fn str(v: Value) []const u8 {
    return switch (v) {
        .str => |s| std.mem.trim(u8, s, " "),
        else => "",
    };
}

fn gapAt(d: *diag.Diagnostics, line: usize, comptime fmt: []const u8, args: anytype) diag.Error {
    return proc.failGap(d, line, "PROC REG: TYPE= input: " ++ fmt, args);
}

/// Variables named by the step's MODEL and VAR statements (SAS takes the
/// smallest N over them). `lists` is set when a variable list (x1-x3, x:,
/// _NUMERIC_) makes the names unknown before the parse.
pub const Usage = struct {
    all: []const []const u8 = &.{},
    by: []const []const u8 = &.{},
    lists: bool = false,
    /// _NUMERIC_ / _ALL_: every matrix variable.
    all_numeric: bool = false,
};

/// Collects the names of the MODEL / VAR statements after the PROC statement
/// (which ends at `semi`).
pub fn usage(a: std.mem.Allocator, t: []const lex.Token, semi: usize, source: *const Dataset) !Usage {
    var all: std.ArrayList([]const u8) = .empty;
    var by: std.ArrayList([]const u8) = .empty;
    var lists = false;
    var all_numeric = false;
    var i = semi + 1;
    while (i < t.len and t[i].tag != .eof) {
        var end = i;
        while (end < t.len and t[end].tag != .semicolon and t[end].tag != .eof) end += 1;
        var head = i;
        if (head + 1 < end and t[head].tag == .name and t[head + 1].tag == .colon) head += 2;
        if (head < end and (isName(t[head], "model") or isName(t[head], "var"))) {
            var j = head + 1;
            while (j < end and t[j].tag != .slash) : (j += 1) {
                const tok = t[j];
                if (tok.tag == .name) {
                    if (eq(tok.text, "_numeric_") or eq(tok.text, "_all_")) {
                        all_numeric = true;
                    } else if (tok.text[0] == '_') lists = true;
                    // x: a name prefix (SAS 9.4 run: same N as the names).
                    if (j + 1 < end and t[j + 1].tag == .colon) {
                        for (source.columns.items) |col| if (col.name.len >= tok.text.len and eq(col.name[0..tok.text.len], tok.text)) try all.append(a, col.name);
                        j += 1;
                        continue;
                    }
                    // a--b: a positional range in the data set (SAS 9.4 run).
                    if (j + 3 < end and t[j + 1].tag == .minus and t[j + 2].tag == .minus and t[j + 3].tag == .name) {
                        const p = source.indexOf(tok.text);
                        const q = source.indexOf(t[j + 3].text);
                        if (p != null and q != null and p.? <= q.?) {
                            for (source.columns.items[p.? .. q.? + 1]) |col| try all.append(a, col.name);
                            j += 3;
                            continue;
                        }
                        lists = true;
                    }
                    // x1-x3: a numbered range with one prefix.
                    if (j + 2 < end and t[j + 1].tag == .minus and t[j + 2].tag == .name) {
                        if (try numbered(a, tok.text, t[j + 2].text)) |names| {
                            try all.appendSlice(a, names);
                            j += 2;
                            continue;
                        }
                        lists = true;
                    }
                    try all.append(a, tok.text);
                } else if (tok.tag != .eq) lists = true;
            }
        } else if (head < end and isName(t[head], "by")) {
            for (t[head + 1 .. end]) |tok| if (tok.tag == .name and !eq(tok.text, "descending") and !eq(tok.text, "notsorted")) try by.append(a, tok.text);
        }
        i = if (end < t.len and t[end].tag == .semicolon) end + 1 else end;
    }
    return .{ .all = all.items, .by = by.items, .lists = lists, .all_numeric = all_numeric };
}

/// Names of a numbered range `x1-x3` (same prefix), else null.
fn numbered(a: std.mem.Allocator, first: []const u8, last: []const u8) !?[]const []const u8 {
    const split = struct {
        fn at(name: []const u8) usize {
            var i = name.len;
            while (i > 0 and std.ascii.isDigit(name[i - 1])) i -= 1;
            return i;
        }
    };
    const p = split.at(first);
    const q = split.at(last);
    if (p == first.len or q == last.len or !eq(first[0..p], last[0..q])) return null;
    const lo = std.fmt.parseInt(usize, first[p..], 10) catch return null;
    const hi = std.fmt.parseInt(usize, last[q..], 10) catch return null;
    if (lo > hi or hi - lo > 10000) return null;
    var names: std.ArrayList([]const u8) = .empty;
    for (lo..hi + 1) |n| try names.append(a, try std.fmt.allocPrint(a, "{s}{d}", .{ first[0..p], n }));
    return names.items;
}

const Notes = struct { zero_means: bool = false, unequal_n: bool = false };

/// STAT-REGTYPED-001: the moments of one BY group that the observation
/// expansion cannot represent (non-integer N, N below the number of variables
/// plus one, an indefinite matrix, zero means with N = 2k and an inexact
/// anchored mean). reg_moment.zig fits these directly; the expanded set then
/// carries one placeholder row per group (BY keys and means). Matrix variable
/// j is column `offset + j` of the expanded set.
pub const Moment = struct {
    n: f64,
    offset: usize,
    mean: []const f64,
    /// Corrected crossproducts, k*k row-major.
    cssp: []const f64,
    /// The matrix has a Cholesky factor (positive semidefinite).
    definite: bool,
};

pub fn expand(a: std.mem.Allocator, d: *diag.Diagnostics, line: usize, ds: *const Dataset, kind: Kind, use: Usage) diag.Error!*Dataset {
    return expandMoments(a, d, line, ds, kind, use, null);
}

/// As `expand`; with `moments` the shapes the expansion cannot represent are
/// collected there instead of failing (every group then goes through the
/// moment path, so a BY set is never fitted two ways).
pub fn expandMoments(a: std.mem.Allocator, d: *diag.Diagnostics, line: usize, ds: *const Dataset, kind: Kind, use: Usage, collected: ?*std.ArrayList(Moment)) diag.Error!*Dataset {
    const ti = ds.indexOf("_TYPE_") orelse return proc.failGap(d, line, "PROC REG: TYPE={s} input data sets are not implemented without _TYPE_ and _NAME_ variables", .{ds.ds_type orelse ""});
    const ni = ds.indexOf("_NAME_") orelse return proc.failGap(d, line, "PROC REG: TYPE={s} input data sets are not implemented without _TYPE_ and _NAME_ variables", .{ds.ds_type orelse ""});
    // Matrix variables: numeric columns named by a matrix row's _NAME_.
    const matrix_tag: []const u8 = switch (kind) {
        .corr => "CORR",
        .cov => "COV",
        .sscp => "SSCP",
        .ucov => "UCOV",
    };
    var vars: std.ArrayList(usize) = .empty;
    var keys: std.ArrayList(usize) = .empty;
    for (ds.columns.items, 0..) |col, c| {
        if (c == ti or c == ni) continue;
        if (col.type == .num) {
            if (kind == .sscp and eq(col.name, "Intercept")) continue;
            var named = false;
            for (ds.rows.items) |r| if (eq(str(r[ti]), matrix_tag) and eq(str(r[ni]), col.name)) {
                named = true;
                break;
            };
            if (named) {
                try vars.append(a, c);
                continue;
            }
        }
        try keys.append(a, c);
    }
    const k = vars.items.len;
    if (k == 0) return d.fail(error.ExecError, line, "PROC REG: the TYPE={s} data set has no {s} observations.", .{ @tagName(kind), matrix_tag });
    const icol: ?usize = if (kind == .sscp) (ds.indexOf("Intercept") orelse return gapAt(d, line, "a TYPE=SSCP set without an Intercept variable is not implemented", .{})) else null;

    const out = try a.create(Dataset);
    out.* = Dataset.init(a, ds.name);
    for (keys.items) |c| try out.columns.append(a, ds.columns.items[c]);
    for (vars.items) |c| try out.columns.append(a, ds.columns.items[c]);
    const weighted = for (ds.rows.items) |r| {
        if (eq(str(r[ti]), "SUMWGT")) break true;
    } else false;
    if (weighted) {
        _ = try out.addColumn(sumwgt_column, .num);
    }

    const rows = ds.rows.items;
    var bounds: std.ArrayList(usize) = .empty;
    var start: usize = 0;
    while (start < rows.len) {
        try bounds.append(a, start);
        var stop = start + 1;
        while (stop < rows.len and sameKeys(rows[start], rows[stop], keys.items)) stop += 1;
        start = stop;
    }
    try bounds.append(a, rows.len);
    const groups = bounds.items.len - 1;
    var by_cols: std.ArrayList(usize) = .empty;
    for (use.by) |name| if (ds.indexOf(name)) |c| try by_cols.append(a, c);
    const member = try memberName(a, ds);
    // First pass expands; a group that needs the moment path switches every
    // group to it. The first pass is quiet; the second gives the diagnostics.
    var force = false;
    if (collected) |list| {
        for (0..groups) |g| {
            var notes: Notes = .{};
            const slice = rows[bounds.items[g]..bounds.items[g + 1]];
            try group(a, d, line, out, slice, keys.items, vars.items, ti, ni, icol, kind, ds, use, &notes, list, false, true);
            if (list.items.len > 0) {
                force = true;
                break;
            }
        }
        out.rows.clearRetainingCapacity();
        list.clearRetainingCapacity();
    }
    for (0..groups) |g| {
        var notes: Notes = .{};
        const slice = rows[bounds.items[g]..bounds.items[g + 1]];
        try group(a, d, line, out, slice, keys.items, vars.items, ti, ni, icol, kind, ds, use, &notes, collected, force, false);
        // SAS 9.4 runs: each NOTE once per BY group, followed by the BY-group
        // NOTE when there are several groups.
        if (notes.unequal_n) try d.note(line, "N not equal across variables in data set {s}. This may not be appropriate. The smallest value will be used.", .{member});
        if (notes.zero_means) try d.note(line, "The means of one or more variables in the input data set {s} are missing and are assumed to be 0.", .{member});
        if (groups > 1 and (notes.unequal_n or notes.zero_means)) try @import("by_groups.zig").reportNote(a, d, ds, slice[0], by_cols.items);
    }
    return out;
}

/// SAS 9.4 runs: a TYPE=CORR/COV set without a MEAN observation has every
/// mean 0 (Dependent Mean 0, Intercept 0, t 0.00, p 1.0000, Coeff Var .).
fn zeroMeans(mean: []f64, notes: *Notes) void {
    @memset(mean, 0);
    notes.zero_means = true;
}

/// The dependent/regressor means as reg_fit forms them (anchored on the
/// first row, Neumaier sums) are exactly 0 for every column.
fn anchoredExact(rows: []const []const Value, offset: usize, k: usize, w: f64) bool {
    const Neumaier = struct {
        value: f64 = 0,
        correction: f64 = 0,
        fn add(self: *@This(), x: f64) void {
            const next = self.value + x;
            self.correction += if (@abs(self.value) >= @abs(x)) (self.value - next) + x else (x - next) + self.value;
            self.value = next;
        }
        fn total(self: @This()) f64 {
            return self.value + self.correction;
        }
    };
    for (0..k) |c| {
        const anchor = rows[0][offset + c].num;
        var sw: Neumaier = .{};
        var sy: Neumaier = .{};
        for (rows) |row| {
            sw.add(w);
            sy.add(w * (row[offset + c].num - anchor));
        }
        if (anchor + sy.total() / sw.total() != 0) return false;
    }
    return true;
}

fn sameKeys(x: []const Value, y: []const Value, keys: []const usize) bool {
    for (keys) |c| switch (x[c]) {
        .num => |v| {
            const w = y[c].num;
            if (std.math.isNan(v) != std.math.isNan(w)) return false;
            if (!std.math.isNan(v) and v != w) return false;
        },
        .str => |s| if (!std.mem.eql(u8, std.mem.trimEnd(u8, s, " "), std.mem.trimEnd(u8, str(y[c]), " "))) return false,
    };
    return true;
}

fn memberName(a: std.mem.Allocator, ds: *const Dataset) ![]const u8 {
    const member = if (std.mem.indexOfScalar(u8, ds.name, '.') != null) ds.name else try std.fmt.allocPrint(a, "WORK.{s}", .{ds.name});
    return std.ascii.allocUpperString(a, member);
}

/// Smallest N over the named variables; null when none of them is a matrix
/// variable. SAS 9.4 runs: one value for the step, the smallest over every
/// MODEL and VAR variable, also for MODELs whose own variables have more.
fn smallestN(d: *diag.Diagnostics, line: usize, ds: *const Dataset, vars: []const usize, ns: []const f64, use: Usage) diag.Error!f64 {
    if (use.lists) return gapAt(d, line, "unequal N with a variable list in MODEL or VAR is not implemented", .{});
    const over = struct {
        fn min(set: []const []const u8, data: *const Dataset, v: []const usize, n: []const f64) ?f64 {
            var best: ?f64 = null;
            for (v, n) |c, value| for (set) |name| if (eq(data.columns.items[c].name, name)) {
                best = if (best) |b| @min(b, value) else value;
                break;
            };
            return best;
        }
    };
    if (use.all_numeric) {
        var best = ns[0];
        for (ns) |v| best = @min(best, v);
        return best;
    }
    return over.min(use.all, ds, vars, ns) orelse gapAt(d, line, "unequal N without MODEL variables is not implemented", .{});
}

fn group(a: std.mem.Allocator, d: *diag.Diagnostics, line: usize, out: *Dataset, rows: []const []const Value, keys: []const usize, vars: []const usize, ti: usize, ni: usize, icol: ?usize, kind: Kind, ds: *const Dataset, use: Usage, notes: *Notes, collected: ?*std.ArrayList(Moment), force: bool, quiet: bool) diag.Error!void {
    const k = vars.len;
    const mean = try a.alloc(f64, k);
    const sd = try a.alloc(f64, k);
    const m = try a.alloc(f64, k * k); // matrix rows by variable
    var have_mean = false;
    var have_std = false;
    var have = try a.alloc(bool, k);
    @memset(have, false);
    var n: ?f64 = null;
    var sumwgt: ?f64 = null;
    var sscp_n: ?f64 = null;
    const sums = try a.alloc(f64, k);
    var have_sums = false;
    const matrix_tag: []const u8 = switch (kind) {
        .corr => "CORR",
        .cov => "COV",
        .sscp => "SSCP",
        .ucov => "UCOV",
    };
    for (rows) |r| {
        const ty = str(r[ti]);
        if (eq(ty, "MEAN")) {
            for (vars, 0..) |c, j| mean[j] = r[c].num;
            have_mean = true;
        } else if (eq(ty, "STD")) {
            for (vars, 0..) |c, j| sd[j] = r[c].num;
            have_std = true;
        } else if (eq(ty, "N")) {
            var value: ?f64 = null;
            var unequal = false;
            const ns = try a.alloc(f64, vars.len);
            for (vars, 0..) |c, j| {
                const v = r[c].num;
                ns[j] = v;
                if (value) |w| if (v != w) {
                    unequal = true;
                };
                value = v;
            }
            if (unequal) {
                // SAS 9.4 run (pairwise PROC CORR OUTP=): "The smallest value
                // will be used", over the variables the step names.
                value = try smallestN(d, line, ds, vars, ns, use);
                notes.unequal_n = true;
            }
            n = value;
        } else if (eq(ty, "SUMWGT")) {
            for (vars) |c| {
                const v = r[c].num;
                if (!std.math.isFinite(v) or v <= 0) return gapAt(d, line, "a missing or nonpositive SUMWGT is not implemented", .{});
                if (sumwgt) |w| if (v != w) return gapAt(d, line, "unequal SUMWGT for the matrix variables is not implemented", .{});
                sumwgt = v;
            }
        } else if (eq(ty, matrix_tag)) {
            const name = str(r[ni]);
            if (kind == .sscp and (eq(name, "Intercept") or eq(name, "Intercep"))) { // $8 _NAME_ truncates
                for (vars, 0..) |c, j| sums[j] = r[c].num;
                sscp_n = r[icol.?].num;
                have_sums = true;
                continue;
            }
            const row_index = for (vars, 0..) |c, j| {
                if (eq(ds.columns.items[c].name, name)) break j;
            } else continue;
            for (vars, 0..) |c, j| m[row_index * k + j] = r[c].num;
            have[row_index] = true;
        }
        // Other _TYPE_ values (CORR rows of a TYPE=COV set, CSSCP, ...) are not
        // used by REG for this TYPE.
    }
    for (have) |h| if (!h) return d.fail(error.ExecError, line, "PROC REG: the TYPE={s} data set lacks a {s} observation for a matrix variable.", .{ @tagName(kind), matrix_tag });
    const count = n orelse if (kind == .sscp and sscp_n != null) sscp_n.? else blk: {
        // SAS 9.4 run: TYPE=COV without an N observation (the same rule covers
        // CORR); a TYPE=SSCP set takes N from its Intercept total silently.
        if (!quiet) try d.warnStatus(line, "The data set {s} does not indicate how many observations were used to compute the {s} matrix. The number of observations has been set to 10000. Statistics that depend on the number of observations (such as p-values) are not interpretable.", .{ try memberName(a, ds), matrix_tag });
        break :blk default_n;
    };
    // STAT-REGTYPED-001: the moment path takes CORR/COV groups without SUMWGT.
    const weight_column = out.columns.items.len > keys.len + k;
    const momentable = collected != null and (kind == .corr or kind == .cov) and sumwgt == null and !weight_column and std.math.isFinite(count) and count > 1;
    const odd_n = !std.math.isFinite(count) or count != @trunc(count) or count < @as(f64, @floatFromInt(k + 1));
    if (odd_n and !momentable) return gapAt(d, line, "N={d} (not an integer of at least the number of variables plus one) is not implemented", .{count});
    if (force and !momentable) return gapAt(d, line, "BY groups that need different fitting methods are not implemented", .{});
    const nn: usize = if (odd_n) 0 else @intFromFloat(count);
    if (nn > 10_000_000) return gapAt(d, line, "N above 10000000 is not implemented", .{});
    // Corrected crossproducts and means.
    const cssp = try a.alloc(f64, k * k);
    switch (kind) {
        .corr => {
            if (!have_mean) zeroMeans(mean, notes);
            if (!have_std) return d.fail(error.ExecError, line, "PROC REG: the TYPE=CORR data set lacks a STD observation.", .{});
            for (0..k) |i| for (0..k) |j| {
                cssp[i * k + j] = m[i * k + j] * sd[i] * sd[j] * (count - 1);
            };
        },
        .cov => {
            if (!have_mean) zeroMeans(mean, notes);
            for (0..k) |i| for (0..k) |j| {
                cssp[i * k + j] = m[i * k + j] * (count - 1);
            };
        },
        .ucov => {
            // STAT-DATASET-008 (S154 p. 10893 UCOV = X'X/n; SAS 9.4 runs): the
            // fit equals the raw fit, so CSSCP = n*UCOV - n*mean*mean'. Without
            // a MEAN observation SAS takes every mean as 0 (Dependent Mean 0,
            // Intercept estimate 0, Corrected Total = n*UCOV[y][y]).
            // STAT-REGTYPED-001 (SAS 9.4 run, hand UCOV sets U1/U2/U4): with a
            // SUMWGT row W the crossproducts are N*UCOV, the sums W*mean and
            // the intercept total W, so CSSCP = N*UCOV - W*mean*mean' (DF from
            // N), as for a TYPE=SSCP set with SUMWGT.
            if (!have_mean) @memset(mean, 0);
            const total = sumwgt orelse count;
            for (0..k) |i| for (0..k) |j| {
                cssp[i * k + j] = count * m[i * k + j] - total * mean[i] * mean[j];
            };
        },
        .sscp => {
            if (!have_sums) return gapAt(d, line, "a TYPE=SSCP set without an Intercept row is not implemented", .{});
            if (sscp_n) |w| if (w != count) return gapAt(d, line, "a TYPE=SSCP set whose Intercept total differs from N is not implemented", .{});
            // SAS 9.4 run: with a SUMWGT row W the means are sums / W and
            // the CSSCP is SSCP - sums sums' / W (DF still from N).
            const total = sumwgt orelse count;
            for (0..k) |j| mean[j] = sums[j] / total;
            for (0..k) |i| for (0..k) |j| {
                cssp[i * k + j] = m[i * k + j] - sums[i] * sums[j] / total;
            };
        },
    }
    for (cssp) |v| if (!std.math.isFinite(v)) return gapAt(d, line, "missing matrix entries are not implemented", .{});
    for (mean) |v| if (!std.math.isFinite(v)) return gapAt(d, line, "missing means are not implemented", .{});
    // Semidefinite Cholesky: cssp = L L', zero columns for dependent pivots.
    const l = try a.alloc(f64, k * k);
    @memset(l, 0);
    const definite = for (0..k) |j| {
        var s = cssp[j * k + j];
        for (0..j) |p| s -= l[j * k + p] * l[j * k + p];
        const tol = 1e-12 * @max(1.0, @abs(cssp[j * k + j]));
        // SAS 9.4 run (pairwise PROC CORR OUTP=): fits anyway, prints `.` for
        // the negative SSE and "WARNING: R-Square is computed incorrectly"
        // (STAT-REGTYPED-001: the moment path).
        if (s < -tol) break false;
        if (s <= tol) continue;
        const pivot = @sqrt(s);
        l[j * k + j] = pivot;
        for (j + 1..k) |i| {
            var t = cssp[i * k + j];
            for (0..j) |p| t -= l[i * k + p] * l[j * k + p];
            l[i * k + j] = t / pivot;
        }
    } else true;
    if (!definite and !momentable) return gapAt(d, line, "a matrix that is not positive semidefinite is not implemented", .{});
    if (odd_n or !definite or force) return momentGroup(a, out, rows[0], keys, k, count, mean, cssp, definite, collected.?);
    // SUMWGT: weight W/N per row, deviations scaled by sqrt(N/W), so the
    // weighted CSSCP is unchanged while the weights sum to W.
    const weight_cell = out.columns.items.len > keys.len + k;
    const row_weight: f64 = if (sumwgt) |w| w / count else 1;
    if (sumwgt) |w| {
        const factor = @sqrt(count / w);
        for (l) |*v| v.* *= factor;
    }
    const cells = try a.alloc(Value, keys.len + k + @as(usize, if (weight_cell) 1 else 0));
    for (keys, 0..) |c, j| cells[j] = rows[0][c];
    if (weight_cell) cells[keys.len + k] = .{ .num = row_weight };
    // STAT-DATASET-008: a TYPE=UCOV set without MEAN has every mean exactly 0
    // (SAS 9.4: Intercept estimate 0, t 0.00, p 1.0000). Rows in +/- pairs,
    // L[.][j]/sqrt(2) for pair j (zero rows after), keep the crossproducts and
    // make each column sum exactly 0, so the fit does not print -0 residue.
    const zero_mean = (kind == .ucov or notes.zero_means) and for (mean) |v| {
        if (v != 0) break false;
    } else true;
    if (zero_mean and nn >= 2 * k) {
        // With a spare row it goes first: REG anchors the dependent mean on
        // the first row (reg_fit), so an exact 0 there and +/- pairs that
        // cancel at once give an exact 0 mean. Without one (N = 2k) the
        // anchored mean is checked and an inexact one is loud.
        const lead: usize = if (nn > 2 * k) 1 else 0;
        const first = out.rows.items.len;
        // N = 2k: try each rotation of the pair order (a zero pair or a
        // favourable first row makes the anchored mean exact).
        var start: usize = 0;
        while (start < k) : (start += 1) {
            out.rows.shrinkRetainingCapacity(first);
            for (0..nn) |r| {
                for (0..k) |c| cells[keys.len + c] = .{ .num = 0 };
                if (r >= lead and r - lead < 2 * k) {
                    const q = r - lead;
                    const pair = (start + q / 2) % k;
                    for (0..k) |c| {
                        const v = l[c * k + pair] / @sqrt(2.0);
                        cells[keys.len + c] = .{ .num = if (q % 2 == 0) v else -v };
                    }
                }
                try out.appendRow(cells);
            }
            if (lead == 1 or anchoredExact(out.rows.items[first..], keys.len, k, row_weight)) return;
        }
        if (momentable) {
            out.rows.shrinkRetainingCapacity(first);
            return momentGroup(a, out, rows[0], keys, k, count, mean, cssp, definite, collected.?);
        }
        return gapAt(d, line, "zero means with N equal to twice the number of variables and an inexact anchored mean are not implemented", .{});
    }
    for (0..nn) |r| {
        for (0..k) |c| {
            var v = mean[c];
            // Helmert column j: rows 0..j get 1/sqrt((j+1)(j+2)), row j+1 gets
            // -(j+1)/sqrt((j+1)(j+2)), later rows 0.
            for (0..k) |j| {
                if (r > j + 1) continue;
                const jf: f64 = @floatFromInt(j + 1);
                const h = if (r == j + 1) -jf / @sqrt(jf * (jf + 1)) else 1 / @sqrt(jf * (jf + 1));
                v += h * l[c * k + j];
            }
            cells[keys.len + c] = .{ .num = v };
        }
        try out.appendRow(cells);
    }
}

fn momentGroup(a: std.mem.Allocator, out: *Dataset, first: []const Value, keys: []const usize, k: usize, count: f64, mean: []const f64, cssp: []const f64, definite: bool, list: *std.ArrayList(Moment)) diag.Error!void {
    const cells = try a.alloc(Value, keys.len + k);
    for (keys, 0..) |c, j| cells[j] = first[c];
    for (mean, 0..) |v, j| cells[keys.len + j] = .{ .num = v };
    try out.appendRow(cells);
    try list.append(a, .{ .n = count, .offset = keys.len, .mean = try a.dupe(f64, mean), .cssp = try a.dupe(f64, cssp), .definite = definite });
}

test "STAT-REG-001 typed expansion reproduces means and crossproducts" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var d = diag.Diagnostics.init(a);
    var ds = Dataset.init(a, "s");
    _ = try ds.addColumn("_TYPE_", .char);
    _ = try ds.addColumn("_NAME_", .char);
    _ = try ds.addColumn("Intercept", .num);
    _ = try ds.addColumn("x", .num);
    _ = try ds.addColumn("y", .num);
    try ds.appendRow(&.{ .{ .str = "SSCP" }, .{ .str = "Intercept" }, .{ .num = 5 }, .{ .num = 15 }, .{ .num = 21 } });
    try ds.appendRow(&.{ .{ .str = "SSCP" }, .{ .str = "x" }, .{ .num = 15 }, .{ .num = 55 }, .{ .num = 75 } });
    try ds.appendRow(&.{ .{ .str = "SSCP" }, .{ .str = "y" }, .{ .num = 21 }, .{ .num = 75 }, .{ .num = 103 } });
    try ds.appendRow(&.{ .{ .str = "N" }, .{ .str = "" }, .{ .num = 5 }, .{ .num = 5 }, .{ .num = 5 } });
    const out = try expand(a, &d, 1, &ds, .sscp, .{});
    try std.testing.expectEqual(@as(usize, 5), out.rowCount());
    var sx: f64 = 0;
    var sxy: f64 = 0;
    var syy: f64 = 0;
    for (out.rows.items) |r| {
        sx += r[0].num;
        sxy += r[0].num * r[1].num;
        syy += r[1].num * r[1].num;
    }
    try std.testing.expectApproxEqAbs(@as(f64, 15), sx, 1e-9);
    try std.testing.expectApproxEqAbs(@as(f64, 75), sxy, 1e-9);
    try std.testing.expectApproxEqAbs(@as(f64, 103), syy, 1e-9);
    // SUMWGT 9 (SAS 9.4 run): weights sum to 9, means = sums / 9 (x 15/9),
    // CSSCP = SSCP - sums sums' / 9 (xx 55 - 25 = 30), still 5 rows.
    try ds.appendRow(&.{ .{ .str = "SUMWGT" }, .{ .str = "" }, .{ .num = 9 }, .{ .num = 9 }, .{ .num = 9 } });
    const w = try expand(a, &d, 1, &ds, .sscp, .{});
    try std.testing.expectEqual(@as(usize, 5), w.rowCount());
    const m = moments(w);
    for ([_]f64{ 9, 15.0 / 9.0, 21.0 / 9.0, 30 }, m[0..4]) |want, got| try std.testing.expectApproxEqAbs(want, got, 1e-9);
    // An indefinite matrix (pairwise correlations) stays loud.
    var bad = try corrSetR(a, .{ 10, 10 }, true, null, 2);
    try std.testing.expectError(error.ParseError, expand(a, &d, 1, &bad, .corr, .{}));
    diag.resetGap();
}

fn corrSet(a: std.mem.Allocator, n: [2]f64, mean: bool, sumwgt: ?f64) !Dataset {
    return corrSetR(a, n, mean, sumwgt, 0.5);
}

fn corrSetR(a: std.mem.Allocator, n: [2]f64, mean: bool, sumwgt: ?f64, r: f64) !Dataset {
    var ds = Dataset.init(a, "c");
    _ = try ds.addColumn("_TYPE_", .char);
    _ = try ds.addColumn("_NAME_", .char);
    _ = try ds.addColumn("x", .num);
    _ = try ds.addColumn("y", .num);
    if (mean) try ds.appendRow(&.{ .{ .str = "MEAN" }, .{ .str = "" }, .{ .num = 3 }, .{ .num = 5 } });
    try ds.appendRow(&.{ .{ .str = "STD" }, .{ .str = "" }, .{ .num = 2 }, .{ .num = 4 } });
    try ds.appendRow(&.{ .{ .str = "N" }, .{ .str = "" }, .{ .num = n[0] }, .{ .num = n[1] } });
    if (sumwgt) |w| try ds.appendRow(&.{ .{ .str = "SUMWGT" }, .{ .str = "" }, .{ .num = w }, .{ .num = w } });
    try ds.appendRow(&.{ .{ .str = "CORR" }, .{ .str = "x" }, .{ .num = 1 }, .{ .num = r } });
    try ds.appendRow(&.{ .{ .str = "CORR" }, .{ .str = "y" }, .{ .num = r }, .{ .num = 1 } });
    return ds;
}

/// Weighted moments of the expanded rows: sum w, means, CSSCP.
fn moments(out: *const Dataset) [6]f64 {
    const wc = out.indexOf(sumwgt_column);
    var sw: f64 = 0;
    var sx: f64 = 0;
    var sy: f64 = 0;
    for (out.rows.items) |r| {
        const w = if (wc) |c| r[c].num else 1;
        sw += w;
        sx += w * r[0].num;
        sy += w * r[1].num;
    }
    const mx = sx / sw;
    const my = sy / sw;
    var cxx: f64 = 0;
    var cxy: f64 = 0;
    var cyy: f64 = 0;
    for (out.rows.items) |r| {
        const w = if (wc) |c| r[c].num else 1;
        cxx += w * (r[0].num - mx) * (r[0].num - mx);
        cxy += w * (r[0].num - mx) * (r[1].num - my);
        cyy += w * (r[1].num - my) * (r[1].num - my);
    }
    return .{ sw, mx, my, cxx, cxy, cyy };
}

test "STAT-REG-001 close-out: SUMWGT, missing MEAN and unequal N expansions" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var d = diag.Diagnostics.init(a);
    const tol = 1e-9;
    // CSSCP by hand: (n-1) * corr * sd * sd with n = 10: xx 36, xy 36, yy 144.
    var plain = try corrSet(a, .{ 10, 10 }, true, null);
    const m0 = moments(try expand(a, &d, 1, &plain, .corr, .{}));
    for ([_]f64{ 10, 3, 5, 36, 36, 144 }, m0) |want, got| try std.testing.expectApproxEqAbs(want, got, tol);
    // SUMWGT 25: the weights sum to W, means and CSSCP are kept (N rows).
    var weighted = try corrSet(a, .{ 10, 10 }, true, 25);
    const wout = try expand(a, &d, 1, &weighted, .corr, .{});
    try std.testing.expectEqual(@as(usize, 10), wout.rowCount());
    const m1 = moments(wout);
    for ([_]f64{ 25, 3, 5, 36, 36, 144 }, m1) |want, got| try std.testing.expectApproxEqAbs(want, got, tol);
    // No MEAN row: every mean exactly 0 and a NOTE.
    var nomean = try corrSet(a, .{ 10, 10 }, false, null);
    const zout = try expand(a, &d, 1, &nomean, .corr, .{});
    var sx: f64 = 0;
    for (zout.rows.items) |r| sx += r[0].num;
    try std.testing.expectEqual(@as(f64, 0), sx);
    try std.testing.expect(std.mem.indexOf(u8, d.list.items[d.list.items.len - 1].message, "are missing and are assumed to be 0") != null);
    // Unequal N: the smallest over the named variables (8 when y is named,
    // 10 when only x is; hand CSSCP xx = (n-1) * 4).
    var unequal = try corrSet(a, .{ 10, 8 }, true, null);
    const both = moments(try expand(a, &d, 1, &unequal, .corr, .{ .all = &.{ "y", "x" } }));
    try std.testing.expectApproxEqAbs(@as(f64, 8), both[0], tol);
    try std.testing.expectApproxEqAbs(@as(f64, 28), both[3], tol);
    try std.testing.expect(std.mem.indexOf(u8, d.list.items[d.list.items.len - 1].message, "The smallest value will be used.") != null);
    const only_x = moments(try expand(a, &d, 1, &unequal, .corr, .{ .all = &.{"x"} }));
    try std.testing.expectApproxEqAbs(@as(f64, 10), only_x[0], tol);
    // Variable lists make the smallest N unknown: loud.
    try std.testing.expectError(error.ParseError, expand(a, &d, 1, &unequal, .corr, .{ .all = &.{"x"}, .lists = true }));
    diag.resetGap();
}

const lex = @import("../lexer.zig");

fn isName(tok: lex.Token, s: []const u8) bool {
    return tok.tag == .name and eq(tok.text, s);
}

/// Options that need the original observations (S154 p. 8589): disabled.
fn rawOnly(tok: lex.Token) bool {
    if (tok.tag != .name) return false;
    for ([_][]const u8{ "p", "r", "clm", "cli", "dw", "influence", "partial" }) |n| if (eq(tok.text, n)) return true;
    return false;
}

/// Rewrites the statements after the PROC REG statement (which ends at
/// `semi`) for summary input: drops OUTPUT (an empty OUT= set is created, as
/// SAS does), PLOT and PRINT-with-raw-options statements, and removes the
/// raw-only MODEL options, logging the SAS notes. Statements whose summary
/// behaviour is not verified fail loudly.
pub const Stripped = struct { tokens: []const lex.Token, role: ?[]const u8 = null };

pub fn strip(cx: proc.ProcCtx, t: []const lex.Token, semi: usize, ty: []const u8, source: *const Dataset) diag.Error!Stripped {
    var weight_role: ?[]const u8 = null;
    var freq_role: ?[]const u8 = null;
    var out: std.ArrayList(lex.Token) = .empty;
    try out.appendSlice(cx.arena, t[0 .. semi + 1]);
    var i = semi + 1;
    var ignored_options = false;
    while (i < t.len and t[i].tag != .eof) {
        var end = i;
        while (end < t.len and t[end].tag != .semicolon and t[end].tag != .eof) end += 1;
        const stop = if (end < t.len and t[end].tag == .semicolon) end + 1 else end;
        var head = i;
        if (head + 1 < end and t[head].tag == .name and t[head + 1].tag == .colon) head += 2;
        if (head >= end) {
            try out.appendSlice(cx.arena, t[i..stop]);
        } else if (isName(t[head], "output")) {
            var j = head + 1;
            while (j + 2 < end) : (j += 1) if (isName(t[j], "out") and t[j + 1].tag == .eq and t[j + 2].tag == .name) {
                const name = t[j + 2].text;
                if (j + 3 < end and t[j + 3].tag == .dot) return proc.failGap(cx.diags, t[head].line, "PROC REG: OUTPUT OUT= with a libref for TYPE={s} input is not implemented", .{ty});
                const empty = try cx.arena.create(Dataset);
                empty.* = Dataset.init(cx.arena, name);
                try cx.lib.put(name, empty);
                break;
            } else {
                return proc.failGap(cx.diags, t[head].line, "PROC REG: OUTPUT without OUT= for TYPE={s} input is not implemented", .{ty});
            };
            try cx.diags.note(t[head].line, "No raw data are available. The OUTPUT statement is ignored.", .{});
        } else if (isName(t[head], "plot")) {
            try cx.diags.note(t[head].line, "No raw data are available. The PLOT statement is ignored.", .{});
        } else if (isName(t[head], "print")) {
            var j = head + 1;
            if (j == end) return proc.failGap(cx.diags, t[head].line, "PROC REG: PRINT without options for TYPE={s} input is not implemented", .{ty});
            while (j < end) : (j += 1) if (!rawOnly(t[j])) return proc.failGap(cx.diags, t[head].line, "PROC REG: PRINT {s} for TYPE={s} input is not implemented", .{ t[j].text, ty });
            ignored_options = true;
        } else if (isName(t[head], "model")) {
            var slash = head + 1;
            while (slash < end and t[slash].tag != .slash) slash += 1;
            try out.appendSlice(cx.arena, t[i..@min(slash + 1, end)]);
            var kept: usize = 0;
            var j = slash + 1;
            while (j < end) : (j += 1) {
                if (rawOnly(t[j])) {
                    ignored_options = true;
                    continue;
                }
                // SAS 9.4 runs: SELECTION=FORWARD and RSQUARE match on summary
                // input; reg_parse gaps the other methods.
                if (isName(t[j], "selection") and j + 2 < end and t[j + 1].tag == .eq) {
                    try out.appendSlice(cx.arena, t[j .. j + 3]);
                    kept += 1;
                    j += 2;
                    continue;
                }
                const allowed = for ([_][]const u8{ "noint", "vif", "tol", "collin", "alpha", "singular" }) |n| {
                    if (isName(t[j], n)) break true;
                } else t[j].tag != .name;
                if (!allowed) return proc.failGap(cx.diags, t[j].line, "PROC REG: MODEL option {s} for TYPE={s} input is not implemented", .{ t[j].text, ty });
                try out.append(cx.arena, t[j]);
                kept += 1;
            }
            // A slash with every option stripped would be a dangling slash.
            if (kept == 0 and slash < end) _ = out.pop();
            try out.appendSlice(cx.arena, t[end..stop]);
        } else if (isName(t[head], "freq") or isName(t[head], "weight") or isName(t[head], "id")) {
            // SAS 9.4 runs: FREQ and WEIGHT are not applied to summary input,
            // but the listing names them ("Frequency: x" / "Weight: x"); ID is
            // ignored silently. SAS 9.4 runs: an unknown variable logs "ERROR:
            // Variable ZZ not found." and "NOTE: The previous statement has
            // been deleted."; the step continues (D-009: exit 1). A repeated
            // FREQ or WEIGHT statement: the last one is named.
            const freq = isName(t[head], "freq");
            if (!isName(t[head], "id") and head + 2 != end) return proc.failGap(cx.diags, t[head].line, "PROC REG: this {s} statement for TYPE={s} input is not implemented", .{ t[head].text, ty });
            var deleted = false;
            for (t[head + 1 .. end]) |tok| {
                if (tok.tag != .name) return proc.failGap(cx.diags, tok.line, "PROC REG: this {s} statement for TYPE={s} input is not implemented", .{ t[head].text, ty });
                if (source.indexOf(tok.text) == null) {
                    try cx.diags.recoverableErr(tok.line, "Variable {s} not found.", .{try std.ascii.allocUpperString(cx.arena, tok.text)});
                    deleted = true;
                }
            }
            if (deleted) {
                try cx.diags.note(t[head].line, "The previous statement has been deleted.", .{});
            } else if (!isName(t[head], "id")) {
                const slot = if (freq) &freq_role else &weight_role;
                slot.* = try std.fmt.allocPrint(cx.arena, "{s}: {s}", .{ if (freq) @as([]const u8, "Frequency") else "Weight", source.columns.items[source.indexOf(t[head + 1].text).?].name });
            }
        } else if (isName(t[head], "var") or isName(t[head], "by") or isName(t[head], "test") or isName(t[head], "mtest") or isName(t[head], "restrict") or isName(t[head], "run") or isName(t[head], "quit") or isName(t[head], "where")) {
            try out.appendSlice(cx.arena, t[i..stop]);
        } else {
            return proc.failGap(cx.diags, t[head].line, "PROC REG: the {s} statement for TYPE={s} input is not implemented", .{ t[head].text, ty });
        }
        i = stop;
    }
    if (ignored_options) try cx.diags.note(t[0].line, "No raw data are available. Some options are ignored.", .{});
    try out.appendSlice(cx.arena, t[i..]);
    // SAS 9.4 run: "Weight: w" precedes "Frequency: f" whatever the order.
    const role: ?[]const u8 = if (weight_role != null and freq_role != null)
        try std.fmt.allocPrint(cx.arena, "{s}\n\n{s}", .{ weight_role.?, freq_role.? })
    else
        weight_role orelse freq_role;
    return .{ .tokens = out.items, .role = role };
}
