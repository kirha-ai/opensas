//! Linear equality restrictions for REG, SAS/STAT 15.4 physical pp.8593–8595.
//! For R beta=r, G=(X'WX)^-1 and H=R G R', beta_R=beta-G R'H^-1(R beta-r).
//! The covariance kernel is G-G R'H^-1 R G. Lagrange multipliers use the
//! same sign convention as the augmented normal equations [A R'; R 0].
const std = @import("std");
const diag = @import("../diag.zig");
const proc = @import("../proc.zig");
const lex = @import("../lexer.zig");
const Fit = @import("reg_fit.zig").Fit;
const A = std.mem.Allocator;
pub const Constraint = struct { coefficients: []const f64, rhs: f64 };
/// applied=false: SAS listed the equation with DF 0 and zero estimate/SE
/// because it is redundant with, or inconsistent with, earlier equations.
pub const Multiplier = struct { estimate: f64, se: f64, t: f64, probability: f64, applied: bool = true };
const Expression = struct { coefficients: []f64, constant: f64 };

fn expression(cx: proc.ProcCtx, t: []const lex.Token, i: *usize, names: []const []const u8, statement: []const u8) diag.Error!Expression {
    const coefficients = try cx.arena.alloc(f64, names.len);
    @memset(coefficients, 0);
    var constant: f64 = 0;
    var terms: usize = 0;
    while (i.* < t.len and t[i.*].tag != .comma and t[i.*].tag != .eq) {
        var sign: f64 = 1;
        if (t[i.*].tag == .minus or t[i.*].tag == .plus) {
            if (t[i.*].tag == .minus) sign = -1;
            i.* += 1;
        } else if (terms > 0) return cx.diags.fail(error.ParseError, t[i.*].line, "PROC REG {s}: expected + or - between terms", .{statement});
        if (i.* == t.len) return cx.diags.fail(error.ParseError, 0, "PROC REG {s}: missing term", .{statement});
        var coefficient: f64 = sign;
        if (t[i.*].tag == .number) {
            coefficient *= std.fmt.parseFloat(f64, t[i.*].text) catch return error.ParseError;
            i.* += 1;
            if (i.* < t.len and t[i.*].tag == .star) {
                i.* += 1;
                if (i.* == t.len or t[i.*].tag != .name) return cx.diags.fail(error.ParseError, 0, "PROC REG {s}: expected a parameter after *", .{statement});
            } else {
                constant += coefficient;
                terms += 1;
                continue;
            }
        }
        if (t[i.*].tag != .name) return cx.diags.fail(error.ParseError, t[i.*].line, "PROC REG {s}: expected a linear parameter term", .{statement});
        const index = for (names, 0..) |name, j| {
            if (std.ascii.eqlIgnoreCase(name, t[i.*].text)) break j;
        } else return cx.diags.fail(error.ParseError, t[i.*].line, "PROC REG {s}: {s} is not a parameter in the current MODEL", .{ statement, t[i.*].text });
        coefficients[index] += coefficient;
        i.* += 1;
        terms += 1;
    }
    if (terms == 0) return cx.diags.fail(error.ParseError, 0, "PROC REG {s}: empty equation", .{statement});
    if (!std.math.isFinite(constant)) return cx.diags.fail(error.ParseError, 0, "PROC REG {s}: nonfinite constant", .{statement});
    for (coefficients) |v| if (!std.math.isFinite(v)) return cx.diags.fail(error.ParseError, 0, "PROC REG {s}: nonfinite coefficient", .{statement});
    return .{ .coefficients = coefficients, .constant = constant };
}

/// Tokens exclude RESTRICT and its semicolon. A comma starts a new equation;
/// a=b=c expands to a-b=0 and b-c=0 in the same constraint system.
pub fn parse(cx: proc.ProcCtx, tokens: []const lex.Token, names: []const []const u8) diag.Error![]const Constraint {
    return parseFor(cx, tokens, names, "RESTRICT");
}
pub fn parseFor(cx: proc.ProcCtx, tokens: []const lex.Token, names: []const []const u8, statement: []const u8) diag.Error![]const Constraint {
    var result: std.ArrayList(Constraint) = .empty;
    var i: usize = 0;
    while (i < tokens.len) {
        var left = try expression(cx, tokens, &i, names, statement);
        var equality = false;
        while (i < tokens.len and tokens[i].tag == .eq) {
            equality = true;
            i += 1;
            const right = try expression(cx, tokens, &i, names, statement);
            const row = try cx.arena.alloc(f64, names.len);
            for (row, left.coefficients, right.coefficients) |*v, l, r| v.* = l - r;
            try result.append(cx.arena, .{ .coefficients = row, .rhs = right.constant - left.constant });
            left = right;
        }
        if (!equality) try result.append(cx.arena, .{ .coefficients = left.coefficients, .rhs = -left.constant });
        if (i < tokens.len) {
            if (tokens[i].tag != .comma) return cx.diags.fail(error.ParseError, tokens[i].line, "PROC REG {s}: expected comma", .{statement});
            i += 1;
            if (i == tokens.len) return cx.diags.fail(error.ParseError, 0, "PROC REG {s}: missing equation after comma", .{statement});
        }
    }
    if (result.items.len == 0) return cx.diags.fail(error.ParseError, 0, "PROC REG {s} requires an equation", .{statement});
    return result.items;
}

/// SAS 9.4 (REG-007 probe: `x=0, 2*x=0` and `x=0, x=1`) scans equations in
/// order; one whose R G R' row is dependent on earlier applied equations is
/// not applied and is listed with DF 0, estimate 0, SE 0 and missing t/p,
/// whether it is merely redundant or inconsistent. Earlier equations win.
pub fn apply(a: A, fit: *Fit, x: []const f64, y: []const f64, weights: []const f64, constraints: []const Constraint) diag.Error![]const Multiplier {
    const p = fit.coefficients.len;
    if (constraints.len == 0) return &.{};
    if (x.len != y.len * p or weights.len != y.len) return error.ExecError;
    for (constraints) |restriction| if (restriction.coefficients.len != p) return error.ExecError;
    const keep = try a.alloc(bool, constraints.len);
    const gr = try a.alloc(f128, constraints.len * p);
    @memset(gr, 0);
    var largest: f128 = 0;
    for (constraints, 0..) |restriction, i| {
        for (0..p) |j| for (0..p) |k| {
            gr[i * p + j] += fit.covariance_unscaled[j * p + k] * @as(f128, restriction.coefficients[k]);
        };
        var hii: f128 = 0;
        for (0..p) |j| hii += @as(f128, restriction.coefficients[j]) * gr[i * p + j];
        largest = @max(largest, hii);
    }
    // Incremental Cholesky of H=R G R' in statement order.
    const l = try a.alloc(f128, constraints.len * constraints.len);
    @memset(l, 0);
    const chosen = try a.alloc(usize, constraints.len);
    var applied: usize = 0;
    for (constraints, 0..) |restriction, i| {
        var hii: f128 = 0;
        for (0..p) |j| hii += @as(f128, restriction.coefficients[j]) * gr[i * p + j];
        const row = l[applied * constraints.len ..][0..constraints.len];
        for (0..applied) |m| {
            var him: f128 = 0;
            for (0..p) |j| him += @as(f128, restriction.coefficients[j]) * gr[chosen[m] * p + j];
            for (0..m) |k| him -= row[k] * l[m * constraints.len + k];
            row[m] = him / l[m * constraints.len + m];
        }
        var pivot = hii;
        for (0..applied) |m| pivot -= row[m] * row[m];
        keep[i] = hii > largest * 0x1p-44 and pivot > hii * 0x1p-40;
        if (keep[i]) {
            row[applied] = @sqrt(pivot);
            chosen[applied] = i;
            applied += 1;
        } else @memset(row, 0);
    }
    // applied == p is a fully constrained fit (rank 0, SAS probe C7/D6);
    // more independent rows than parameters cannot occur.
    if (applied > p) return error.ExecError;
    const subset = try a.alloc(Constraint, applied);
    for (chosen[0..applied], subset) |index, *v| v.* = constraints[index];
    // SAS 9.4 (probe P3): equations that only involve aliased (zeroed)
    // parameters have R G R' = 0 and are all listed as not applied; the
    // aliased fit itself is unchanged.
    const independent = if (applied == 0) &[_]Multiplier{} else if (fit.rank == p)
        try applyIndependent(a, fit, x, y, weights, subset)
    else if (try applyBordered(a, fit, x, y, weights, subset)) |bordered|
        // SAS 9.4 (probes C8, A2, A5, A6, P4): applied equations that make
        // the bordered system [X'WX R'; R 0] nonsingular identify every
        // parameter; no rank note is listed and every DF is 1.
        bordered
    else if (estimable(fit, x, weights, subset))
        // Probes A3/A4: estimable equations leave the aliasing; the
        // generalized-inverse projection is exact, aliased columns stay 0/B.
        try applyIndependent(a, fit, x, y, weights, subset)
    else
        // Probe P1 (an equation resolves one of two aliases: SAS re-sweeps
        // the freed column and reports the remaining dependency) is not
        // implemented.
        return error.ExecError;
    const result = try a.alloc(Multiplier, constraints.len);
    var next: usize = 0;
    for (result, keep) |*v, kept| {
        if (kept) {
            v.* = independent[next];
            next += 1;
        } else v.* = .{ .estimate = 0, .se = 0, .t = std.math.nan(f64), .probability = std.math.nan(f64), .applied = false };
    }
    return result;
}

fn applyIndependent(a: A, fit: *Fit, x: []const f64, y: []const f64, weights: []const f64, constraints: []const Constraint) diag.Error![]const Multiplier {
    const p = fit.coefficients.len;
    const q = constraints.len;
    const rg = try a.alloc(f128, q * p);
    const h = try a.alloc(f128, q * q);
    const inv = try a.alloc(f128, q * q);
    const discrepancy = try a.alloc(f128, q);
    @memset(rg, 0);
    @memset(h, 0);
    @memset(inv, 0);
    for (constraints, 0..) |restriction, i| {
        if (restriction.coefficients.len != p) return error.ExecError;
        discrepancy[i] = -@as(f128, restriction.rhs);
        for (0..p) |j| {
            discrepancy[i] += @as(f128, restriction.coefficients[j]) * fit.coefficients[j];
            for (0..p) |k| rg[i * p + j] += @as(f128, restriction.coefficients[k]) * fit.covariance_unscaled[k * p + j];
        }
        inv[i * q + i] = 1;
    }
    for (0..q) |i| for (0..q) |j| for (0..p) |k| {
        h[i * q + j] += rg[i * p + k] * constraints[j].coefficients[k];
    };
    var maximum: f128 = 0;
    for (h) |v| maximum = @max(maximum, @abs(v));
    if (!(maximum > 0)) return error.ExecError;
    for (0..q) |j| {
        var pivot = j;
        for (j + 1..q) |i| if (@abs(h[i * q + j]) > @abs(h[pivot * q + j])) {
            pivot = i;
        };
        if (@abs(h[pivot * q + j]) <= maximum * 0x1p-44) return error.ExecError;
        for (0..q) |k| {
            std.mem.swap(f128, &h[j * q + k], &h[pivot * q + k]);
            std.mem.swap(f128, &inv[j * q + k], &inv[pivot * q + k]);
        }
        const scale = h[j * q + j];
        for (0..q) |k| {
            h[j * q + k] /= scale;
            inv[j * q + k] /= scale;
        }
        for (0..q) |i| {
            if (i == j) continue;
            const factor = h[i * q + j];
            for (0..q) |k| {
                h[i * q + k] -= factor * h[j * q + k];
                inv[i * q + k] -= factor * inv[j * q + k];
            }
        }
    }
    const lambda = try a.alloc(f128, q);
    @memset(lambda, 0);
    for (0..q) |i| for (0..q) |j| {
        lambda[i] += inv[i * q + j] * discrepancy[j];
    };
    for (fit.coefficients, 0..) |*b, j| {
        var v: f128 = b.*;
        for (0..q) |i| v -= rg[i * p + j] * lambda[i];
        b.* = @floatCast(v);
    }
    for (0..p) |j| for (0..p) |k| {
        var change: f128 = 0;
        for (0..q) |l| for (0..q) |m| {
            change += rg[l * p + j] * inv[l * q + m] * rg[m * p + k];
        };
        const old = fit.covariance_unscaled[j * p + k];
        const value: f64 = @floatCast(@as(f128, old) - change);
        if (j == k and value < -@abs(old) * 1e-12) return error.ExecError;
        fit.covariance_unscaled[j * p + k] = if (j == k) @max(0, value) else value;
    };
    // An explicitly fixed parameter is a constant, not an estimated random
    // quantity. Enforce that exact identity after projection rather than
    // assigning spurious finite t statistics to cancellation remnants.
    for (constraints) |restriction| {
        var fixed: ?usize = null;
        var terms: usize = 0;
        for (restriction.coefficients, 0..) |coefficient, j| if (coefficient != 0) {
            terms += 1;
            fixed = j;
        };
        if (terms == 1) {
            const j = fixed.?;
            fit.coefficients[j] = restriction.rhs / restriction.coefficients[j];
            for (0..p) |k| {
                fit.covariance_unscaled[j * p + k] = 0;
                fit.covariance_unscaled[k * p + j] = 0;
            }
        }
    }
    var sse: f128 = 0;
    for (y, weights, 0..) |value, w, i| {
        var prediction: f128 = 0;
        var leverage: f128 = 0;
        for (0..p) |j| {
            prediction += @as(f128, x[i * p + j]) * fit.coefficients[j];
            for (0..p) |k| leverage += @as(f128, x[i * p + j]) * fit.covariance_unscaled[j * p + k] * x[i * p + k];
        }
        fit.fitted[i] = @floatCast(prediction);
        fit.residuals[i] = value - fit.fitted[i];
        fit.leverage[i] = @floatCast(@max(0, @min(1, leverage * w)));
        sse += @as(f128, w) * fit.residuals[i] * fit.residuals[i];
    }
    fit.rank -= q;
    fit.df_error += q;
    fit.sse = @floatCast(sse);
    fit.mse = fit.sse / @as(f64, @floatFromInt(fit.df_error));
    for (fit.covariance, fit.covariance_unscaled, 0..) |*v, base, index| v.* = if (fit.aliased[index / p] or fit.aliased[index % p]) std.math.nan(f64) else base * fit.mse;
    for (fit.se, 0..) |*v, j| v.* = @sqrt(fit.covariance[j * p + j]);
    const result = try a.alloc(Multiplier, q);
    for (result, 0..) |*v, i| {
        const estimate: f64 = @floatCast(lambda[i]);
        const se: f64 = @floatCast(@sqrt(@as(f128, fit.mse) * inv[i * q + i]));
        const t = if (se > 0) estimate / se else std.math.nan(f64);
        // Releasing one restriction gives independent extra SS and residual SS.
        // Thus t²/df_R=extraSS/SSE_R ~ Beta(1/2,(df_R-1)/2), not Student t.
        const z = t * t / @as(f64, @floatFromInt(fit.df_error));
        const probability = if (std.math.isFinite(z) and z >= 0 and z <= 1 and fit.df_error > 1) @import("../functions.zig").betaI(1 - z, @as(f64, @floatFromInt(fit.df_error - 1)) / 2, 0.5) else std.math.nan(f64);
        v.* = .{ .estimate = estimate, .se = se, .t = t, .probability = probability };
    }
    return result;
}

fn crossproducts(a: A, x: []const f64, weights: []const f64, p: usize) ![]f128 {
    const m = try a.alloc(f128, p * p);
    @memset(m, 0);
    for (weights, 0..) |w, i| for (0..p) |j| for (0..p) |k| {
        m[j * p + k] += @as(f128, w) * x[i * p + j] * x[i * p + k];
    };
    return m;
}

/// R is estimable when R(I - G X'WX) = 0 for the generalized inverse G
/// held in covariance_unscaled (zero rows for aliased columns).
fn estimable(fit: *const Fit, x: []const f64, weights: []const f64, constraints: []const Constraint) bool {
    const p = fit.coefficients.len;
    var buffer: [64 * 64]f128 = undefined;
    if (p > 64) return false;
    const m = buffer[0 .. p * p];
    @memset(m, 0);
    for (weights, 0..) |w, i| for (0..p) |j| for (0..p) |k| {
        m[j * p + k] += @as(f128, w) * x[i * p + j] * x[i * p + k];
    };
    for (constraints) |restriction| {
        var scale: f128 = 0;
        for (restriction.coefficients) |c| scale = @max(scale, @abs(@as(f128, c)));
        for (0..p) |k| {
            // (R G A)_k compared with R_k.
            var value: f128 = 0;
            for (0..p) |j| {
                var ga: f128 = 0;
                for (0..p) |l| ga += fit.covariance_unscaled[j * p + l] * m[l * p + k];
                value += @as(f128, restriction.coefficients[j]) * ga;
            }
            if (@abs(value - restriction.coefficients[k]) > scale * 1e-9) return false;
        }
    }
    return true;
}

/// Solves [A R'; R 0][b; lambda] = [X'Wy; r]; null when that matrix is
/// singular. Covariance of b is the leading block of its inverse and that of
/// lambda minus the trailing block. A multiplier with zero variance belongs
/// to a restriction that cannot change the fit: it is identically 0 and SAS
/// lists it with missing SE/t/p (probe C8).
/// ponytail: SAS prints floating-point residue there (e.g. -6.2172E-16, or SE
/// 2.904205E-7 with t -0.00, p 1.0000); opensas prints the exact 0 and `.`.
fn applyBordered(a: A, fit: *Fit, x: []const f64, y: []const f64, weights: []const f64, constraints: []const Constraint) diag.Error!?[]const Multiplier {
    const p = fit.coefficients.len;
    const q = constraints.len;
    if (q >= p) return null;
    const n = p + q;
    const xtx = try crossproducts(a, x, weights, p);
    const m = try a.alloc(f128, n * n);
    const inv = try a.alloc(f128, n * n);
    @memset(m, 0);
    @memset(inv, 0);
    for (0..p) |j| for (0..p) |k| {
        m[j * n + k] = xtx[j * p + k];
    };
    for (constraints, 0..) |restriction, i| for (0..p) |j| {
        m[(p + i) * n + j] = restriction.coefficients[j];
        m[j * n + p + i] = restriction.coefficients[j];
    };
    var maximum: f128 = 0;
    for (m) |v| maximum = @max(maximum, @abs(v));
    if (!(maximum > 0)) return null;
    for (0..n) |i| inv[i * n + i] = 1;
    for (0..n) |j| {
        var pivot = j;
        for (j + 1..n) |i| if (@abs(m[i * n + j]) > @abs(m[pivot * n + j])) {
            pivot = i;
        };
        if (@abs(m[pivot * n + j]) <= maximum * 0x1p-40) return null;
        for (0..n) |k| {
            std.mem.swap(f128, &m[j * n + k], &m[pivot * n + k]);
            std.mem.swap(f128, &inv[j * n + k], &inv[pivot * n + k]);
        }
        const scale = m[j * n + j];
        for (0..n) |k| {
            m[j * n + k] /= scale;
            inv[j * n + k] /= scale;
        }
        for (0..n) |i| {
            if (i == j) continue;
            const factor = m[i * n + j];
            if (factor == 0) continue;
            for (0..n) |k| {
                m[i * n + k] -= factor * m[j * n + k];
                inv[i * n + k] -= factor * inv[j * n + k];
            }
        }
    }
    const rhs = try a.alloc(f128, n);
    @memset(rhs, 0);
    for (y, weights, 0..) |value, w, i| for (0..p) |j| {
        rhs[j] += @as(f128, w) * x[i * p + j] * value;
    };
    for (constraints, 0..) |restriction, i| rhs[p + i] = restriction.rhs;
    const solution = try a.alloc(f128, n);
    for (0..n) |i| {
        var v: f128 = 0;
        for (0..n) |k| v += inv[i * n + k] * rhs[k];
        solution[i] = v;
    }
    for (0..p) |j| {
        fit.coefficients[j] = @floatCast(solution[j]);
        fit.aliased[j] = false;
        fit.biased[j] = false;
        for (0..p) |k| fit.covariance_unscaled[j * p + k] = @floatCast(inv[j * n + k]);
        fit.covariance_unscaled[j * p + j] = @max(0, fit.covariance_unscaled[j * p + j]);
    }
    for (constraints) |restriction| {
        var fixed: ?usize = null;
        var terms: usize = 0;
        for (restriction.coefficients, 0..) |coefficient, j| if (coefficient != 0) {
            terms += 1;
            fixed = j;
        };
        if (terms == 1) {
            const j = fixed.?;
            fit.coefficients[j] = restriction.rhs / restriction.coefficients[j];
            for (0..p) |k| {
                fit.covariance_unscaled[j * p + k] = 0;
                fit.covariance_unscaled[k * p + j] = 0;
            }
        }
    }
    var sse: f128 = 0;
    for (y, weights, 0..) |value, w, i| {
        var prediction: f128 = 0;
        var leverage: f128 = 0;
        for (0..p) |j| {
            prediction += @as(f128, x[i * p + j]) * fit.coefficients[j];
            for (0..p) |k| leverage += @as(f128, x[i * p + j]) * fit.covariance_unscaled[j * p + k] * x[i * p + k];
        }
        fit.fitted[i] = @floatCast(prediction);
        fit.residuals[i] = value - fit.fitted[i];
        fit.leverage[i] = @floatCast(@max(0, @min(1, leverage * w)));
        sse += @as(f128, w) * fit.residuals[i] * fit.residuals[i];
    }
    // Identified parameter space has dimension p - q.
    const rank = p - q;
    if (rank > fit.rank) return null;
    fit.df_error += fit.rank - rank;
    fit.rank = rank;
    fit.sse = @floatCast(sse);
    fit.mse = fit.sse / @as(f64, @floatFromInt(fit.df_error));
    for (fit.covariance, fit.covariance_unscaled) |*v, base| v.* = base * fit.mse;
    for (fit.se, 0..) |*v, j| v.* = @sqrt(fit.covariance[j * p + j]);
    var largest: f128 = 0;
    for (inv) |v| largest = @max(largest, @abs(v));
    const result = try a.alloc(Multiplier, q);
    for (result, 0..) |*v, i| {
        const variance = -inv[(p + i) * n + p + i];
        if (!(variance > largest * 1e-24)) {
            v.* = .{ .estimate = 0, .se = std.math.nan(f64), .t = std.math.nan(f64), .probability = std.math.nan(f64) };
            continue;
        }
        const estimate: f64 = @floatCast(solution[p + i]);
        const se: f64 = @floatCast(@sqrt(@as(f128, fit.mse) * variance));
        const t = if (se > 0) estimate / se else std.math.nan(f64);
        const z = t * t / @as(f64, @floatFromInt(fit.df_error));
        const probability = if (std.math.isFinite(z) and z >= 0 and z <= 1 and fit.df_error > 1) @import("../functions.zig").betaI(1 - z, @as(f64, @floatFromInt(fit.df_error - 1)) / 2, 0.5) else std.math.nan(f64);
        v.* = .{ .estimate = estimate, .se = se, .t = t, .probability = probability };
    }
    return result;
}
