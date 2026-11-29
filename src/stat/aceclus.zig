//! PROC ACECLUS, SAS/STAT 15.4 Chapter 27: PROC ACECLUS statement
//! (pp.1028-1033), BY (pp.1033-1034), FREQ/VAR (p.1034), WEIGHT
//! (pp.1034-1035), Missing Values (p.1035), the default algorithm of the
//! Overview (pp.1016-1022) and the OUT=/OUTSTAT= data sets (pp.1035-1036).
//!
//! Implemented path: METHOD=THRESHOLD with PROPORTION=, relative threshold,
//! INITIAL=METRIC=FULL (the default when S is nonsingular). Starting from
//! A0 = S, iteration k uses the metric M = A(k-1)^-1, the cutoff
//! u = sqrt(F(v,n-v)^-1(p)^((n-v)/(n-1))) * RMS distance, and
//! A(k) = sum_{d<=u} (xi-xh)(xi-xh)' / (2 * #pairs). Convergence measure
//! e = ||Z'(A(k)-A(k-1))Z|| / v with ZZ' = S^-1 (any inverse factor gives the
//! same Frobenius norm). The canonical analysis is the generalized
//! eigenproblem of Inv(ACE)*(COV-ACE) with V'(ACE)V = I (shared reg_mtest
//! kernel). Every other documented option is a D-009 gap (rc 2).
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const lex = @import("../lexer.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Value = @import("../value.zig").Value;
const by = @import("by_groups.zig");
const varlist = @import("variable_lists.zig");
const mtest = @import("reg_mtest.zig");
const betaI = @import("../functions.zig").betaI;
const A = std.mem.Allocator;
const eq = std.ascii.eqlIgnoreCase;
const Out = std.ArrayList(u8);

pub const Spec = struct {
    ds: *Dataset,
    out: ?[]const u8 = null,
    outstat: ?[]const u8 = null,
    proportion: f64 = 0,
    converge: f64 = 0.001,
    maxiter: usize = 10,
    singular: f64 = 1e-4,
    prefix: []const u8 = "Can",
    noprint: bool = false,
    short: bool = false,
    labels: bool = false,
    freq: ?usize = null,
    weight: ?usize = null,
    vars: []const usize = &.{},
    by_cols: []const usize = &.{},
    by_desc: []const bool = &.{},
    notsorted: bool = false,
};

fn at(t: []const lex.Token, i: usize, tag: lex.Tag) bool {
    return i < t.len and t[i].tag == tag;
}
fn kw(t: []const lex.Token, i: usize, text: []const u8) bool {
    return at(t, i, .name) and eq(t[i].text, text);
}
fn lineOf(t: []const lex.Token, i: usize) usize {
    return if (i < t.len) t[i].line else if (t.len > 0) t[t.len - 1].line else 0;
}
fn invalid(cx: proc.ProcCtx, t: []const lex.Token, i: usize) diag.Error {
    return cx.diags.fail(error.ParseError, lineOf(t, i), "PROC ACECLUS: invalid statement or token {s}", .{if (i < t.len) t[i].text else "<end>"});
}
fn user(cx: proc.ProcCtx, line: usize, comptime text: []const u8, args: anytype) diag.Error {
    return cx.diags.fail(error.ParseError, line, text, args);
}
fn gap(cx: proc.ProcCtx, line: usize, comptime text: []const u8, args: anytype) diag.Error {
    return proc.failGap(cx.diags, line, "PROC ACECLUS: " ++ text, args);
}

fn dataName(a: A, t: []const lex.Token, i: *usize) !?[]const u8 {
    if (!at(t, i.*, .name)) return null;
    var name = t[i.*].text;
    i.* += 1;
    if (at(t, i.*, .dot) and at(t, i.* + 1, .name)) {
        name = try std.fmt.allocPrint(a, "{s}.{s}", .{ name, t[i.* + 1].text });
        i.* += 2;
    }
    return name;
}

fn number(cx: proc.ProcCtx, t: []const lex.Token, i: *usize) diag.Error!f64 {
    var j = i.* + 2;
    const negative = at(t, j, .minus);
    if (negative) j += 1;
    if (!at(t, j, .number)) return invalid(cx, t, j);
    const x = std.fmt.parseFloat(f64, t[j].text) catch return invalid(cx, t, j);
    i.* = j + 1;
    return if (negative) -x else x;
}

/// Options documented in Table 27.2 that this ticket does not implement.
const option_gaps = [_][]const u8{ "absolute", "method", "mpairs", "threshold", "t", "initial", "metric", "n", "plots", "pp", "qq" };

fn column(cx: proc.ProcCtx, ds: *const Dataset, tok: lex.Token) diag.Error!usize {
    return ds.indexOf(tok.text) orelse user(cx, tok.line, "Variable {s} not found.", .{try std.ascii.allocUpperString(cx.arena, tok.text)});
}

pub fn parse(cx: proc.ProcCtx, t: []const lex.Token) diag.Error!Spec {
    const a = cx.arena;
    var s: Spec = .{ .ds = undefined };
    var data: ?[]const u8 = null;
    var proportion: ?f64 = null;
    var i: usize = 2;
    while (i < t.len and !at(t, i, .semicolon) and !at(t, i, .eof)) {
        if (!at(t, i, .name)) return invalid(cx, t, i);
        const word = t[i].text;
        const valued = at(t, i + 1, .eq);
        if (eq(word, "data") and valued) {
            i += 2;
            data = (try dataName(a, t, &i)) orelse return invalid(cx, t, i);
            if (at(t, i, .lparen)) {
                // Data set options are applied by procInput from the PROC tokens.
                var depth: usize = 0;
                while (i < t.len) : (i += 1) {
                    if (at(t, i, .lparen)) depth += 1;
                    if (at(t, i, .rparen)) {
                        depth -= 1;
                        if (depth == 0) break;
                    }
                }
                i += 1;
            }
        } else if ((eq(word, "out") or eq(word, "outstat")) and valued) {
            const line = t[i].line;
            i += 2;
            const name = (try dataName(a, t, &i)) orelse return invalid(cx, t, i);
            if (at(t, i, .lparen)) return gap(cx, line, "data set options on {s}= are not implemented", .{word});
            if (eq(word, "out")) s.out = name else s.outstat = name;
        } else if ((eq(word, "proportion") or eq(word, "percent") or eq(word, "p")) and valued) {
            const line = t[i].line;
            const x = try number(cx, t, &i);
            // "The value of p must be greater than 0. If p is greater than or
            // equal to 1, it is interpreted as a percentage" (p.1032).
            if (!(x > 0)) return user(cx, line, "The value of PROPORTION= or PERCENT= must be greater than zero.", .{});
            proportion = if (x >= 1) x / 100 else x;
        } else if (eq(word, "converge") and valued) {
            const line = t[i].line;
            const x = try number(cx, t, &i);
            if (!(x >= 0)) return user(cx, line, "PROC ACECLUS: CONVERGE= must not be negative.", .{});
            s.converge = x;
        } else if (eq(word, "maxiter") and valued) {
            const line = t[i].line;
            const x = try number(cx, t, &i);
            if (!(x >= 1) or x != @floor(x)) return gap(cx, line, "MAXITER= values other than positive integers are not verified", .{});
            s.maxiter = @intFromFloat(x);
        } else if ((eq(word, "singular") or eq(word, "sing")) and valued) {
            const line = t[i].line;
            const x = try number(cx, t, &i);
            if (!(x > 0 and x < 1)) return user(cx, line, "PROC ACECLUS: SINGULAR= must be between 0 and 1.", .{});
            s.singular = x;
        } else if (eq(word, "prefix") and valued) {
            if (!at(t, i + 2, .name)) return invalid(cx, t, i + 2);
            s.prefix = t[i + 2].text;
            i += 3;
        } else if (eq(word, "short")) {
            s.short = true;
            i += 1;
        } else if (eq(word, "noprint")) {
            s.noprint = true;
            i += 1;
        } else {
            for (option_gaps) |g| if (eq(word, g)) return gap(cx, t[i].line, "the {s} option is not implemented (owned by a later ACECLUS ticket)", .{word});
            return invalid(cx, t, i);
        }
    }
    if (!at(t, i, .semicolon)) return invalid(cx, t, i);
    // "you must specify either the PROPORTION= or THRESHOLD= option" (p.1028).
    s.proportion = proportion orelse return user(cx, lineOf(t, 0), "You must specify either THRESHOLD= or PROPORTION=/PERCENT=.", .{});
    const name = data orelse return gap(cx, lineOf(t, 0), "DATA= omitted (most recently created data set) is not implemented", .{});
    const raw = cx.lib.find(name) orelse return user(cx, lineOf(t, 0), "File {s} does not exist.", .{try std.ascii.allocUpperString(a, name)});
    s.ds = try proc.procInput(a, raw, t[0..@min(t.len, i + 1)], cx.diags);
    if (s.ds.indexOf("_type_") != null) return gap(cx, lineOf(t, 0), "input data sets with a _TYPE_ variable are not implemented", .{});
    if (s.ds.ds_type) |ty| return gap(cx, lineOf(t, 0), "TYPE={s} input data sets are not implemented", .{ty});

    var bys: ?by.Statements = null;
    var var_names: ?std.ArrayList([]const u8) = null;
    i += 1;
    while (i < t.len and !at(t, i, .eof)) {
        if (at(t, i, .semicolon)) {
            i += 1;
            continue;
        }
        var end = i;
        while (end < t.len and !at(t, end, .semicolon) and !at(t, end, .eof)) end += 1;
        if (!at(t, end, .semicolon)) return invalid(cx, t, i);
        if (kw(t, i, "var")) {
            if (var_names != null) return gap(cx, t[i].line, "more than one VAR statement is not verified", .{});
            var names: std.ArrayList([]const u8) = .empty;
            try varlist.append(a, s.ds, t[i + 1 .. end], &names, cx.diags);
            if (names.items.len == 0) return invalid(cx, t, end);
            var_names = names;
        } else if (kw(t, i, "by")) {
            // "If you specify more than one BY statement, only the last one
            // specified is used" (p.1033).
            var fresh: by.Statements = .{};
            var j = i;
            try fresh.read(a, t, &j);
            bys = fresh;
        } else if (kw(t, i, "freq") or kw(t, i, "weight")) {
            if (end != i + 2 or !at(t, i + 1, .name)) return invalid(cx, t, if (end == i + 1) end else i + 2);
            const c = try column(cx, s.ds, t[i + 1]);
            if (s.ds.columns.items[c].type != .num) return user(cx, t[i + 1].line, "Variable {s} in list does not match type prescribed for this list.", .{t[i + 1].text});
            if (kw(t, i, "freq")) {
                if (s.freq != null) return gap(cx, t[i].line, "more than one FREQ statement is not verified", .{});
                s.freq = c;
            } else {
                if (s.weight != null) return gap(cx, t[i].line, "more than one WEIGHT statement is not verified", .{});
                s.weight = c;
            }
            if (s.freq != null and s.weight != null) return gap(cx, t[i].line, "FREQ and WEIGHT together are not verified", .{});
        } else if (kw(t, i, "run") or kw(t, i, "quit") or kw(t, i, "where") or (at(t, i, .name) and @import("../parser.zig").isMidStepSkippable(t[i].text))) {
            // Step boundaries; WHERE is applied by procInput.
        } else return invalid(cx, t, i);
        i = end + 1;
    }
    if (bys) |b| {
        const resolved = try b.resolve(a, s.ds, cx.diags);
        const cols = try a.alloc(usize, resolved.names.len);
        for (resolved.names, cols) |n, *c| c.* = s.ds.indexOf(n).?;
        s.by_cols = cols;
        s.by_desc = resolved.desc;
        s.notsorted = resolved.notsorted;
    }
    var vars: std.ArrayList(usize) = .empty;
    if (var_names) |names| {
        for (names.items) |n| {
            const c = s.ds.indexOf(n) orelse return user(cx, lineOf(t, 0), "Variable {s} not found.", .{try std.ascii.allocUpperString(a, n)});
            if (s.ds.columns.items[c].type != .num) return user(cx, lineOf(t, 0), "Variable {s} in list does not match type prescribed for this list.", .{n});
            if (std.mem.indexOfScalar(usize, vars.items, c) != null) return gap(cx, lineOf(t, 0), "a variable listed twice in the VAR statement is not verified", .{});
            try vars.append(a, c);
        }
    } else {
        // "If the VAR statement is omitted, all numeric variables not
        // specified in other statements are analyzed" (p.1034).
        for (s.ds.columns.items, 0..) |col, c| {
            if (col.type != .num or c == s.freq or c == s.weight) continue;
            if (std.mem.indexOfScalar(usize, s.by_cols, c) != null) continue;
            try vars.append(a, c);
        }
    }
    if (vars.items.len == 0) return gap(cx, lineOf(t, 0), "an analysis without numeric variables is not verified", .{});
    if (vars.items.len > 16) return gap(cx, lineOf(t, 0), "more than 16 variables are not implemented", .{});
    // Reference (SAS 9.4): the Label columns appear when the variables carry
    // labels; a mix of labeled and unlabeled variables is not verified.
    var labeled: usize = 0;
    for (vars.items) |c| if (labelOf(s.ds.columns.items[c]) != null) {
        labeled += 1;
    };
    if (labeled != 0 and labeled != vars.items.len) return gap(cx, lineOf(t, 0), "a VAR list mixing labeled and unlabeled variables is not verified", .{});
    s.labels = labeled != 0;
    s.vars = vars.items;
    return s;
}

// ── Analysis ────────────────────────────────────────────────────────────────

pub const Iteration = struct { rms: f64, cutoff: f64, pairs: f64, measure: f64 };

pub const Result = struct {
    p: usize,
    n: usize,
    sumwgt: f64,
    converged: bool,
    mean: []f64,
    std: []f64,
    cov: []f64,
    threshold: f64,
    history: []Iteration,
    ace: []f64,
    roots: []f64,
    raw: []f64, // p x p, by component: raw[k*p + j]
};

pub const AnalysisError = error{ OutOfMemory, TooFew, SingularS, SingularA, Kernel };

fn isMissing(v: Value) bool {
    return switch (v) {
        .num => |x| std.math.isNan(x),
        .str => true,
    };
}

/// Gauss-Jordan inverse with partial pivoting in f128; null when singular.
fn inverse(a: A, m: []const f64, p: usize) !?[]f64 {
    const w = try a.alloc(f128, p * p);
    const inv = try a.alloc(f128, p * p);
    for (0..p * p) |k| {
        w[k] = m[k];
        inv[k] = 0;
    }
    for (0..p) |k| inv[k * p + k] = 1;
    for (0..p) |j| {
        var pivot = j;
        for (j + 1..p) |i| if (@abs(w[i * p + j]) > @abs(w[pivot * p + j])) {
            pivot = i;
        };
        if (w[pivot * p + j] == 0) return null;
        if (pivot != j) for (0..p) |k| {
            std.mem.swap(f128, &w[j * p + k], &w[pivot * p + k]);
            std.mem.swap(f128, &inv[j * p + k], &inv[pivot * p + k]);
        };
        const d = w[j * p + j];
        for (0..p) |k| {
            w[j * p + k] /= d;
            inv[j * p + k] /= d;
        }
        for (0..p) |i| {
            if (i == j) continue;
            const f = w[i * p + j];
            if (f == 0) continue;
            for (0..p) |k| {
                w[i * p + k] -= f * w[j * p + k];
                inv[i * p + k] -= f * inv[j * p + k];
            }
        }
    }
    const r = try a.alloc(f64, p * p);
    for (r, inv) |*x, y| x.* = @floatCast(y);
    return r;
}

fn fCdf(x: f64, d1: f64, d2: f64) f64 {
    if (x <= 0) return 0;
    return betaI(d1 * x / (d1 * x + d2), d1 / 2, d2 / 2);
}

/// Quantile of F(d1,d2) by bisection on the CDF to full double precision.
pub fn fQuantile(prob: f64, d1: f64, d2: f64) f64 {
    var lo: f64 = 0;
    var hi: f64 = 1;
    while (fCdf(hi, d1, d2) < prob) hi *= 2;
    for (0..200) |_| {
        const mid = (lo + hi) / 2;
        if (mid == lo or mid == hi) break;
        if (fCdf(mid, d1, d2) < prob) lo = mid else hi = mid;
    }
    return (lo + hi) / 2;
}

/// Is the symmetric matrix m singular under the SINGULAR= rule (p.1031):
/// an eigenvalue of Z'mZ (Z = S^-1/2) below g * trace.
fn singularIn(a: A, s_mat: []const f64, m: []const f64, p: usize, g: f64) !bool {
    const ch = mtest.characteristic(a, s_mat, m, p) catch return true;
    var tr: f64 = 0;
    for (ch.roots) |x| tr += x;
    for (ch.roots) |x| if (!(x > g * tr)) return true;
    return false;
}

pub fn analyze(a: A, s: Spec, rows: []const []const Value) AnalysisError!Result {
    const p = s.vars.len;
    var used: std.ArrayList([]const f64) = .empty;
    var fs: std.ArrayList(f64) = .empty;
    var ws: std.ArrayList(f64) = .empty;
    for (rows) |row| {
        var complete = true;
        for (s.vars) |c| if (isMissing(row[c])) {
            complete = false;
        };
        if (!complete) continue; // Missing Values (p.1035).
        // FREQ (p.1034): truncated; values below one are not used.
        var f: f64 = 1;
        if (s.freq) |fc| {
            const x = row[fc].num;
            if (!(x >= 1)) continue;
            f = @trunc(x);
        }
        // WEIGHT (p.1034): used only if greater than zero; not truncated.
        var w: f64 = 1;
        if (s.weight) |wc| {
            const x = row[wc].num;
            if (!(x > 0)) continue;
            w = x;
        }
        const x = try a.alloc(f64, p);
        for (s.vars, 0..) |c, j| x[j] = row[c].num;
        try used.append(a, x);
        try fs.append(a, f);
        try ws.append(a, w);
    }
    const n = used.items.len;
    var nf: f64 = 0;
    var sw: f128 = 0;
    for (fs.items, ws.items) |f, w| {
        nf += f;
        sw += @as(f128, f) * w;
    }
    // The PROPORTION= transformation "can be computed only if the number of
    // observations exceeds the number of variables" (p.1018).
    if (n < 2 or nf <= @as(f64, @floatFromInt(p + 1))) return error.TooFew;
    var r: Result = undefined;
    r.p = p;
    r.n = @intFromFloat(nf);
    r.sumwgt = @floatCast(sw);
    r.mean = try a.alloc(f64, p);
    r.std = try a.alloc(f64, p);
    r.cov = try a.alloc(f64, p * p);
    for (0..p) |j| {
        var sum: f128 = 0;
        for (used.items, fs.items, ws.items) |x, f, w| sum += @as(f128, f) * w * x[j];
        r.mean[j] = @floatCast(sum / sw);
    }
    // Reference (SAS 9.4, WEIGHT): sum f*w*(x-m)(x-m)' / (sum f - 1).
    for (0..p) |i| for (i..p) |j| {
        var sum: f128 = 0;
        for (used.items, fs.items, ws.items) |x, f, w| sum += @as(f128, f) * w * (@as(f128, x[i]) - r.mean[i]) * (@as(f128, x[j]) - r.mean[j]);
        const v: f64 = @floatCast(sum / @as(f128, nf - 1));
        r.cov[i * p + j] = v;
        r.cov[j * p + i] = v;
    };
    for (0..p) |j| r.std[j] = @sqrt(r.cov[j * p + j]);
    const s_inv = (try inverse(a, r.cov, p)) orelse return error.SingularS;
    if (try singularIn(a, r.cov, r.cov, p, s.singular)) return error.SingularS;
    const vf: f64 = @floatFromInt(p);
    r.threshold = @sqrt(std.math.pow(f64, fQuantile(s.proportion, vf, nf - vf), (nf - vf) / (nf - 1)));

    var prev = try a.dupe(f64, r.cov); // INITIAL=FULL (p.1030)
    var history: std.ArrayList(Iteration) = .empty;
    const d = try a.alloc(f64, p);
    const acc = try a.alloc(f128, p * p);
    // FREQ replicates an observation: f(f-1)/2 extra pairs at distance 0.
    var self_pairs: f64 = 0;
    for (fs.items) |f| self_pairs += f * (f - 1) / 2;
    var converged = false;
    for (0..s.maxiter) |_| {
        if (try singularIn(a, r.cov, prev, p, s.singular)) return error.SingularA;
        const m = (try inverse(a, prev, p)) orelse return error.SingularA;
        // RMS distance over all pairs in the current metric.
        var total: f128 = 0;
        const d2 = try a.alloc(f64, n * (n - 1) / 2);
        var k: usize = 0;
        for (1..n) |i| for (0..i) |h| {
            for (0..p) |j| d[j] = used.items[i][j] - used.items[h][j];
            var q: f64 = 0;
            for (0..p) |x| {
                var row: f64 = 0;
                for (0..p) |y| row += m[x * p + y] * d[y];
                q += d[x] * row;
            }
            d2[k] = q;
            total += @as(f128, fs.items[i] * fs.items[h] * ws.items[i] * ws.items[h]) * q;
            k += 1;
        };
        // WEIGHT (calibrated on a batched SAS 9.4 run, 2026-11-28, all ten
        // iterations reproduced): pair products w_i*w_h weight the squared
        // distances and the A numerator; the RMS denominator is #pairs times
        // wbar^2 and the A divisor 2 * #pairs-within * wbar, wbar = sum w / n
        // ("similar effect, except in calculating the divisor", p.1034).
        // Without WEIGHT, wbar = 1 and these are the plain pair formulas.
        const wbar: f64 = @floatCast(sw / @as(f128, nf));
        const npairs: f64 = nf * (nf - 1) / 2 * wbar * wbar;
        const rms: f64 = @floatCast(@sqrt(total / @as(f128, npairs)));
        const cutoff = r.threshold * rms;
        const cut2 = cutoff * cutoff;
        @memset(acc, 0);
        var count: f64 = self_pairs;
        k = 0;
        for (1..n) |i| for (0..i) |h| {
            defer k += 1;
            if (!(d2[k] <= cut2)) continue;
            const ff = fs.items[i] * fs.items[h];
            const pw = ws.items[i] * ws.items[h];
            count += ff;
            for (0..p) |j| d[j] = used.items[i][j] - used.items[h][j];
            for (0..p) |x| for (0..p) |y| {
                acc[x * p + y] += ff * pw * @as(f128, d[x]) * d[y];
            };
        };
        if (count == 0) return error.SingularA;
        const div: f128 = count * wbar;
        const next = try a.alloc(f64, p * p);
        for (next, acc) |*x, y| x.* = @floatCast(y / (2 * div));
        // e = ||Z'(Ak - Ak-1)Z|| / v = sqrt(trace((S^-1 D)^2)) / v.
        const b = try a.alloc(f64, p * p);
        for (0..p) |x| for (0..p) |y| {
            var z: f64 = 0;
            for (0..p) |l| z += s_inv[x * p + l] * (next[l * p + y] - prev[l * p + y]);
            b[x * p + y] = z;
        };
        var tr: f64 = 0;
        for (0..p) |x| for (0..p) |y| {
            tr += b[x * p + y] * b[y * p + x];
        };
        const e = @sqrt(@max(tr, 0)) / vf;
        try history.append(a, .{ .rms = rms, .cutoff = cutoff, .pairs = count, .measure = e });
        prev = next;
        if (e < s.converge) {
            converged = true;
            break;
        }
    }
    r.converged = converged;
    r.history = history.items;
    r.ace = prev;
    const h = try a.alloc(f64, p * p);
    for (h, r.cov, r.ace) |*x, c, w| x.* = c - w;
    for (0..p) |i| for (0..i) |j| {
        h[i * p + j] = h[j * p + i];
    };
    const ch = mtest.characteristic(a, r.ace, h, p) catch return error.Kernel;
    r.roots = ch.roots;
    r.raw = try a.alloc(f64, p * p);
    for (0..p) |k| {
        // ponytail: eigenvector sign. Not documented; calibrated on the SAS
        // 9.4 reference listing (STAT-ACECLUS-001 Iris case): the raw
        // coefficients of each canonical variable sum to a positive value.
        var sum: f64 = 0;
        for (0..p) |j| sum += ch.vectors[j * p + k];
        const sg: f64 = if (sum < 0) -1 else 1;
        for (0..p) |j| r.raw[k * p + j] = sg * ch.vectors[j * p + k];
    }
    return r;
}

// ── Listing ─────────────────────────────────────────────────────────────────

fn pad(a: A, out: *Out, text: []const u8, width: usize, left: bool) !void {
    if (!left) if (text.len < width) try out.appendNTimes(a, ' ', width - text.len);
    try out.appendSlice(a, text);
    if (left) if (text.len < width) try out.appendNTimes(a, ' ', width - text.len);
}

fn fixed(a: A, x: f64, dec: usize) ![]const u8 {
    if (std.math.isNan(x)) return ".";
    return std.fmt.allocPrint(a, "{d:.[1]}", .{ x, dec });
}

/// SAS w.d in a field too narrow for "-0.": the leading zero is dropped
/// (reference: -.012009 under 8.6). Wider values are not verified.
fn wd(a: A, x: f64, w: usize, dec: usize) ![]const u8 {
    const text = try fixed(a, x, dec);
    if (text.len <= w) return text;
    if (std.mem.startsWith(u8, text, "-0.") and text.len - 1 <= w) return std.fmt.allocPrint(a, "-{s}", .{text[2..]});
    if (std.mem.startsWith(u8, text, "0.") and text.len - 1 <= w) return text[1..];
    return error.Unverified;
}

fn centered(a: A, out: *Out, text: []const u8, width: usize) !void {
    if (text.len < width) try out.appendNTimes(a, ' ', (width - text.len) / 2);
    try out.appendSlice(a, text);
    try out.append(a, '\n');
}

/// Matrices print with decimals shared by the whole table: ten significant
/// digits for the largest integer part (calibrated on the reference COV and
/// ACE tables: 311.6277852 and 11.73342939).
fn sharedDecimals(values: []const f64) usize {
    var big: f64 = 0;
    for (values) |v| big = @max(big, @abs(v));
    var digits: usize = 1;
    var lim: f64 = 10;
    while (big >= lim and digits < 10) : (lim *= 10) digits += 1;
    return 10 - digits;
}

fn varWidth(s: Spec) usize {
    var w: usize = "Variable".len;
    for (s.vars) |c| w = @max(w, s.ds.columns.items[c].name.len);
    return w;
}

fn labelOf(col: anytype) ?[]const u8 {
    const l = col.label orelse return null;
    return if (std.mem.trim(u8, l, " ").len == 0) null else l;
}

fn labelWidth(s: Spec) usize {
    if (!s.labels) return 0;
    var w: usize = "Label".len;
    for (s.vars) |c| w = @max(w, labelOf(s.ds.columns.items[c]).?.len);
    return w;
}

/// Coefficient columns (reference SAS 9.4, per canonical variable): eight
/// characters; six decimals when the column's largest magnitude is below 1
/// (a leading "-0" loses its zero), else 6 - integer digits decimals.
fn columnDecimals(m: []const f64) !usize {
    var big: f64 = 0;
    for (m) |x| big = @max(big, @abs(x));
    if (big < 1) return 6;
    if (big < 10) return 5;
    if (big < 100) return 4;
    return error.Unverified;
}

/// Proportion= and Converge= in the option block: three significant digits
/// (reference: 0.0200, 0.00100, 0.0100).
fn sig3(a: A, x: f64) ![]const u8 {
    if (!(x >= 1e-6 and x < 1)) return error.Unverified;
    const e: i32 = @intFromFloat(@floor(std.math.log10(x)));
    return fixed(a, x, @intCast(2 - e));
}

/// PROPORTION= in the option block: three significant digits, but at least
/// four decimals (STAT-DATASET-002, SAS 9.4 reference: 0.0200, 0.0500,
/// 0.1000, 0.1500, 0.2500, 0.3000, 0.5000).
fn propOption(a: A, x: f64) ![]const u8 {
    if (!(x >= 1e-6 and x < 1)) return error.Unverified;
    const e: i32 = @intFromFloat(@floor(std.math.log10(x)));
    return fixed(a, x, @intCast(@max(4, 2 - e)));
}

/// Threshold = line: BEST8. (STAT-DATASET-002, SAS 9.4 reference: 0.52177,
/// 0.427998, 0.919775, 0.334211). Only thresholds in [0.1, 1) are verified.
fn thresholdText(a: A, x: f64) ![]const u8 {
    if (!(x >= 0.1 and x < 1)) return error.Unverified;
    return @import("../format.zig").bestNumW(a, x, 8) catch error.Unverified;
}

fn matrix(a: A, out: *Out, s: Spec, title: []const u8, m: []const f64) !void {
    const p = s.vars.len;
    const w = varWidth(s);
    try centered(a, out, title, w + 18 * p);
    try out.appendSlice(a, " \n");
    try out.appendNTimes(a, ' ', w);
    for (s.vars) |c| try pad(a, out, s.ds.columns.items[c].name, 18, false);
    try out.appendSlice(a, "\n\n");
    const dec = sharedDecimals(m);
    for (s.vars, 0..) |c, i| {
        try pad(a, out, s.ds.columns.items[c].name, w, true);
        for (0..p) |j| try pad(a, out, try fixed(a, m[i * p + j], dec), 18, false);
        try out.append(a, '\n');
    }
}

/// Proportion column: four decimals, or three significant digits below 0.01
/// (reference: 0.9367, 0.00939). Smaller values are not verified.
fn propText(a: A, x: f64) ![]const u8 {
    if (x >= 0.01 or x == 0) return fixed(a, x, 4);
    if (x >= 0.001) return fixed(a, x, 5);
    return error.Unverified;
}

fn coefTable(a: A, out: *Out, s: Spec, title: []const u8, m: []const f64) !void {
    const p = s.vars.len;
    const w = varWidth(s) + @as(usize, if (s.labels) 6 else 0);
    const lw = labelWidth(s);
    const decs = try a.alloc(usize, p);
    for (0..p) |k| decs[k] = try columnDecimals(m[k * p .. k * p + p]);
    try centered(a, out, title, w + lw + 14 * p);
    try out.appendSlice(a, " \n");
    try out.appendNTimes(a, ' ', w + lw);
    for (0..p) |k| try pad(a, out, try std.fmt.allocPrint(a, "{s}{d}", .{ s.prefix, k + 1 }), 14, false);
    try out.appendSlice(a, "\n\n");
    for (s.vars, 0..) |c, j| {
        try pad(a, out, s.ds.columns.items[c].name, w, true);
        if (s.labels) try pad(a, out, labelOf(s.ds.columns.items[c]).?, lw, true);
        for (0..p) |k| try pad(a, out, try wd(a, m[k * p + j], 8, decs[k]), 14, false);
        try out.append(a, '\n');
    }
}

fn accepts(cx: proc.ProcCtx, name: []const u8) bool {
    const l = cx.listing orelse return true;
    var buf: [64]u8 = undefined;
    const path = std.fmt.bufPrint(&buf, "Aceclus.{s}", .{name}) catch return true;
    return l.accepts(path);
}

fn simple(a: A, out: *Out, s: Spec, r: Result) !void {
    try out.appendSlice(a, "\n\n\n");
    const w = varWidth(s);
    try centered(a, out, "Means and Standard Deviations", w + 25 + if (s.labels) 4 + labelWidth(s) else 0);
    try out.appendNTimes(a, ' ', w + 25 - 8);
    try out.appendSlice(a, "Standard\n");
    try pad(a, out, "Variable", w, true);
    try out.appendSlice(a, if (s.labels) "        Mean    Deviation    Label\n\n" else "        Mean    Deviation\n\n");
    for (s.vars, 0..) |c, j| {
        try pad(a, out, s.ds.columns.items[c].name, w, true);
        try pad(a, out, try fixed(a, r.mean[j], 4), 12, false);
        try pad(a, out, try fixed(a, r.std[j], 4), 13, false);
        if (s.labels) {
            try out.appendSlice(a, "    ");
            try pad(a, out, labelOf(s.ds.columns.items[c]).?, labelWidth(s), true);
        }
        try out.append(a, '\n');
    }
    try out.appendSlice(a, "\n\n");
    try matrix(a, out, s, "COV: Total Sample Covariances", r.cov);
    try out.append(a, '\n');
}

pub fn render(a: A, cx: proc.ProcCtx, out: *Out, s: Spec, r: Result, rep: ?[]const Value) !void {
    if (cx.listing != null) {
        // ODS SELECT/EXCLUDE of individual tables is STAT-ACECLUS-004.
        if (!accepts(cx, "DataOptionInfo") or !accepts(cx, "Eigenvalues")) return error.Unverified;
    }
    const p = r.p;
    if (cx.listing_titles) |titles| try titles.emitTitles(a, out);
    if (s.by_cols.len > 0) {
        var line: Out = .empty;
        try by.appendLine(a, &line, s.ds, rep.?, s.by_cols);
        if (line.items.len > 0) {
            try out.append(a, '\n');
            try out.appendSlice(a, std.mem.trimStart(u8, line.items[1..], " "));
        }
    }
    try out.appendSlice(a, "\nThe ACECLUS Procedure\n \nApproximate Covariance Estimation for Cluster Analysis\n\n");
    const nobs = try std.fmt.allocPrint(a, "{d}", .{r.n});
    const nvar = try std.fmt.allocPrint(a, "{d}", .{p});
    try pad(a, out, "Observations", 24 - nobs.len, true);
    try out.appendSlice(a, nobs);
    try pad(a, out, "    Proportion", 18, true);
    try pad(a, out, try propOption(a, s.proportion), 8, false);
    try out.append(a, '\n');
    try pad(a, out, "Variables", 24 - nvar.len, true);
    try out.appendSlice(a, nvar);
    try pad(a, out, "    Converge", 18, true);
    try pad(a, out, try sig3(a, s.converge), 8, false);
    // SHORT (p.1033; reference SAS 9.4): no simple statistics, COV, ACE or
    // coefficient tables.
    if (s.short) try out.appendSlice(a, "\n\n") else try simple(a, out, s, r);
    try out.appendSlice(a, "Initial Within-Cluster Covariance Estimate = Full Covariance Matrix\n\n\n");
    try out.appendSlice(a, "Threshold = ");
    try pad(a, out, try thresholdText(a, r.threshold), 11, false);
    try out.appendSlice(a, "\n\n\n");
    try out.appendSlice(a, "                      Iteration History\n \n" ++
        "                                        Pairs\n" ++
        "               RMS       Distance      Within    Convergence\n" ++
        "Iteration    Distance     Cutoff       Cutoff      Measure\n" ++
        "------------------------------------------------------------\n");
    for (r.history, 1..) |it, k| {
        try pad(a, out, try std.fmt.allocPrint(a, "{d}", .{k}), 9, false);
        try pad(a, out, try fixed(a, it.rms, 3), 12, false);
        try pad(a, out, try fixed(a, it.cutoff, 3), 12, false);
        try pad(a, out, try fixed(a, it.pairs, 1), 12, false);
        try pad(a, out, try fixed(a, it.measure, 6), 13, false);
        try out.appendSlice(a, "  \n");
    }
    // Reference (SAS 9.4): the status line is padded to 64 columns.
    try out.appendSlice(a, if (r.converged) "\n\nAlgorithm converged.                                            \n\n\n" else "\n\nWARNING: Iteration limit exceeded.                              \n\n\n");
    if (!s.short) {
        try matrix(a, out, s, "ACE: Approximate Covariance Estimate Within Clusters", r.ace);
        try out.appendSlice(a, "\n\n");
    }
    // Eigenvalues of Inv(ACE)*(COV-ACE).
    try centered(a, out, "Eigenvalues of Inv(ACE)*(COV-ACE)", 66);
    try out.appendSlice(a, " \n            Eigenvalue    Difference    Proportion    Cumulative\n\n");
    var total: f64 = 0;
    for (r.roots) |x| total += x;
    var cum: f64 = 0;
    for (r.roots, 0..) |x, k| {
        try pad(a, out, try std.fmt.allocPrint(a, "{d}", .{k + 1}), 8, false);
        try pad(a, out, try fixed(a, x, 4), 14, false);
        if (k + 1 < p) try pad(a, out, try fixed(a, x - r.roots[k + 1], 4), 14, false) else try out.appendNTimes(a, ' ', 14);
        cum += x / total;
        try pad(a, out, try propText(a, x / total), 14, false);
        try pad(a, out, try fixed(a, cum, 4), 14, false);
        try out.append(a, '\n');
    }
    if (s.short) return;
    try out.appendSlice(a, "\n\n");
    try coefTable(a, out, s, "Eigenvectors (Raw Canonical Coefficients)", r.raw);
    try out.appendSlice(a, "\n\n");
    const stdz = try a.alloc(f64, p * p);
    for (0..p) |k| for (0..p) |j| {
        stdz[k * p + j] = r.raw[k * p + j] * r.std[j];
    };
    try coefTable(a, out, s, "Standardized Canonical Coefficients", stdz);
}

fn noteDataset(cx: proc.ProcCtx, member: []const u8, o: *const Dataset) !void {
    const upper = try std.ascii.allocUpperString(cx.arena, member);
    const prefix: []const u8 = if (std.mem.indexOfScalar(u8, member, '.') == null) "WORK." else "";
    try cx.diags.note(0, "The data set {s}{s} has {d} observations and {d} variables.", .{ prefix, upper, o.rows.items.len, o.columns.items.len });
}

pub fn run(cx: proc.ProcCtx, out: *Out, t: []const lex.Token) diag.Error!void {
    const a = cx.arena;
    const s = try parse(cx, t);
    if (s.ds.rows.items.len == 0) return gap(cx, 0, "an empty input data set is not verified", .{});
    const slices = try by.checkedSlices(a, s.ds, s.by_cols, s.by_desc, s.notsorted, cx.diags);
    const results = try a.alloc(Result, slices.len);
    for (slices, results) |slice, *r| {
        r.* = analyze(a, s, slice.rows) catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            error.TooFew => return gap(cx, 0, "a data set or BY group with no more observations than variables + 1 is not verified", .{}),
            error.SingularS => return gap(cx, 0, "a singular total-sample covariance matrix (METRIC=DIAGONAL fallback) is not implemented", .{}),
            error.SingularA => return gap(cx, 0, "a singular within-cluster estimate A (SINGULAR= eigenvalue floor) is not implemented", .{}),
                        error.Kernel => return gap(cx, 0, "the canonical analysis failed in the eigen kernel", .{}),
        };
    }
    for (slices, results) |slice, r| {
        if (!s.noprint) render(a, cx, out, s, r, slice.rep) catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return gap(cx, 0, "this listing variant (ODS table selection, a proportion below 0.001, coefficients of 100 or more, a PROPORTION=/CONVERGE= display outside [1e-6, 1), or a threshold outside [0.1, 1)) is not verified", .{}),
        };
        if (r.converged) try cx.diags.note(0, "Algorithm converged.", .{}) else try cx.diags.warnStatus(0, "Iteration limit exceeded.", .{});
        if (s.by_cols.len > 0) try by.reportNote(a, cx.diags, s.ds, slice.rep.?, s.by_cols);
    }
    const p = s.vars.len;
    if (s.out) |member| {
        // OUT= (p.1035): all input variables plus the canonical scores
        // (x - mean)'raw; observations with missing values get missing scores.
        const o = try a.create(Dataset);
        o.* = Dataset.init(a, member);
        for (s.ds.columns.items) |c| _ = try o.addColumnLike(c.name, c);
        for (0..p) |k| {
            const name = try std.fmt.allocPrint(a, "{s}{d}", .{ s.prefix, k + 1 });
            if (s.ds.indexOf(name) != null) return gap(cx, 0, "canonical variable name {s} already exists on the input data set", .{name});
            _ = try o.addColumn(name, .num);
        }
        for (slices, results) |slice, r| for (slice.rows) |row| {
            const values = try a.alloc(Value, row.len + p);
            @memcpy(values[0..row.len], row);
            var complete = true;
            for (s.vars) |c| if (isMissing(row[c])) {
                complete = false;
            };
            for (0..p) |k| {
                if (!complete) {
                    values[row.len + k] = Value.missing;
                    continue;
                }
                var z: f64 = 0;
                for (s.vars, 0..) |c, j| z += (row[c].num - r.mean[j]) * r.raw[k * p + j];
                values[row.len + k] = .{ .num = z };
            }
            try o.appendRow(values);
        };
        try cx.lib.put(member, o);
        try noteDataset(cx, member, o);
    }
    if (s.outstat) |member| {
        // OUTSTAT= (pp.1035-1036): TYPE=ACE; BY variables, _TYPE_, _NAME_,
        // the analysis variables; rows MEAN, STD, N, COV, ACE, EIGENVAL,
        // RAWSCORE, SCORE. ponytail: _NAME_ is blank on the one-row types and
        // holds the canonical variable name on RAWSCORE (as documented for
        // SCORE); lengths are not verified against SAS (STAT-ACECLUS-003).
        const o = try a.create(Dataset);
        o.* = Dataset.init(a, member);
        o.ds_type = "ACE";
        for (s.by_cols) |c| _ = try o.addColumnLike(s.ds.columns.items[c].name, s.ds.columns.items[c]);
        // Reference (SAS 9.4 PROC CONTENTS): _TYPE_ $8 "Type of Observation",
        // _NAME_ $16 "Name of Component"; analysis variables keep labels.
        _ = try o.addColumnLike("_TYPE_", .{ .name = "_TYPE_", .type = .char, .len = 8, .label = "Type of Observation" });
        _ = try o.addColumnLike("_NAME_", .{ .name = "_NAME_", .type = .char, .len = 16, .label = "Name of Component" });
        for (s.vars) |c| _ = try o.addColumnLike(s.ds.columns.items[c].name, .{ .name = s.ds.columns.items[c].name, .type = .num, .label = s.ds.columns.items[c].label });
        for (slices, results) |slice, r| {
            const Row = struct { ty: []const u8, name: []const u8, vals: []const f64 };
            var list: std.ArrayList(Row) = .empty;
            try list.append(a, .{ .ty = "MEAN", .name = "", .vals = r.mean });
            try list.append(a, .{ .ty = "STD", .name = "", .vals = r.std });
            const nrow = try a.alloc(f64, p);
            @memset(nrow, @floatFromInt(r.n));
            try list.append(a, .{ .ty = "N", .name = "", .vals = nrow });
            if (s.weight != null) {
                const wrow = try a.alloc(f64, p);
                @memset(wrow, r.sumwgt);
                try list.append(a, .{ .ty = "SUMWGT", .name = "", .vals = wrow });
            }
            for (s.vars, 0..) |c, i| try list.append(a, .{ .ty = "COV", .name = s.ds.columns.items[c].name, .vals = r.cov[i * p .. i * p + p] });
            for (s.vars, 0..) |c, i| try list.append(a, .{ .ty = "ACE", .name = s.ds.columns.items[c].name, .vals = r.ace[i * p .. i * p + p] });
            try list.append(a, .{ .ty = "EIGENVAL", .name = "", .vals = r.roots });
            const stdz = try a.alloc(f64, p * p);
            for (0..p) |k| for (0..p) |j| {
                stdz[k * p + j] = r.raw[k * p + j] * r.std[j];
            };
            for (0..p) |k| try list.append(a, .{ .ty = "RAWSCORE", .name = try std.fmt.allocPrint(a, "{s}{d}", .{ s.prefix, k + 1 }), .vals = r.raw[k * p .. k * p + p] });
            for (0..p) |k| try list.append(a, .{ .ty = "SCORE", .name = try std.fmt.allocPrint(a, "{s}{d}", .{ s.prefix, k + 1 }), .vals = stdz[k * p .. k * p + p] });
            for (list.items) |item| {
                const values = try a.alloc(Value, s.by_cols.len + 2 + p);
                for (s.by_cols, 0..) |c, k| values[k] = slice.rep.?[c];
                values[s.by_cols.len] = .{ .str = item.ty };
                values[s.by_cols.len + 1] = .{ .str = item.name };
                for (item.vals, 0..) |x, j| values[s.by_cols.len + 2 + j] = .{ .num = x };
                try o.appendRow(values);
            }
        }
        try cx.lib.put(member, o);
        try noteDataset(cx, member, o);
    }
}

test {
    _ = @import("aceclus_tests.zig");
}
