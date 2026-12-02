//! CORR joint polychoric MLE: positive normal rectangle probabilities, analytic
//! cell derivatives and Fisher scoring. SAS uses Pearson initialization and the
//! information from the final scoring linearization; retained boundary oracles
//! distinguish these from zero initialization and post-update information.
//!
//! PROC FREQ PLCORR uses the same kernel: on regular tables SAS 9.4 M9 gives
//! the same FREQ and CORR iterate, standard error and LR chi-square at every
//! iteration (CONVERGE= sweeps, to 1e-15). Where rounding decides a step the
//! two SAS procedures part from each other and from this code. The user
//! accepted five such differences without a warning; none can be
//! reproduced short of copying the SAS arithmetic bit for bit:
//!   1. the published value 1 - 10^-k on a separated table: k comes from
//!      likelihood comparisons inside their own rounding (largest known
//!      difference 9.9e-4; M9 CORR itself moves from 0.99999 to 0.9999 when
//!      the input rows are rotated);
//!   2. sparse tables with one rare occupied corner (probability near 1e-11,
//!      moving in steps of 2^-53 that decide M9's step halvings): Corr
//!      differs by up to 6e-5 at the default CONVERGE=;
//!   3. near-boundary fits (last step divides by an information pivot near
//!      0.03): Corr differs by up to 1.1e-6;
//!   4. the LR chi-square after one or two steps on rare-corner tables
//!      (up to 5e-4);
//!   5. the SAS PROBBNRM failure for |h| below about 1e-13 with r near +/-1
//!      (a margin split exactly 50/50): M9 then prints 1 - 1e-14.
//!
//! Rule (user rulings; policy: docs/decisions.md D-033). On a separated table
//! PROC CORR POLYCHORIC and PROC FREQ PLCORR publish the value the iteration
//! ends on (`publish_rounded_boundary`), with no warning. Still loud: a
//! projection that reaches exactly +/-1, a step with no finite likelihood,
//! ordinary nonconvergence. Do NOT fit the number of nines, a tolerance or a
//! cell probability to any table.
//! Check: tests/corpus/supplemental/stat_polychoric_boundary_published.sas,
//! stat_freq_plcorr_boundary_published.sas; the "publishes the boundary value"
//! tests of corr.zig and freq_tests.zig.
const std = @import("std");
const fns = @import("../functions.zig");
const Error = @import("../diag.zig").Error;
const CountMatrix = @import("freq_tests.zig").CountMatrix;
const Measure = @import("freq_tests.zig").Measure;
const Test = @import("freq_tests.zig").Test;
fn sum(xs: []const f64) f64 {
    var total: f64 = 0;
    for (xs) |x| total += x;
    return total;
}
fn countValid(xs: []const f64) bool {
    for (xs) |x| if (!std.math.isFinite(x) or x < 0) return false;
    return std.math.isFinite(sum(xs)) and sum(xs) > 0;
}
fn measure(est: f64, variance: f64, null_variance: f64, alpha: f64) Measure {
    _ = null_variance;
    _ = alpha;
    return .{ .estimate = if (std.math.isFinite(est)) est else null, .ase = if (std.math.isFinite(variance) and variance >= 0) @sqrt(variance) else null };
}
fn chi(x: f64, df: f64) Test {
    const statistic = @max(0, x);
    return .{ .statistic = statistic, .df = df, .p = chiTail(statistic, df) };
}
const Margins = struct { row: []f64, col: []f64, n: f64, nr: usize, nc: usize };
fn margins(a: std.mem.Allocator, m: CountMatrix) Error!Margins {
    if (m.rows == 0 or m.cols == 0 or m.rows > std.math.maxInt(usize) / m.cols or m.counts.len != m.rows * m.cols or !countValid(m.counts)) return error.ExecError;
    if (m.row_scores) |s| {
        if (s.len != m.rows) return error.ExecError;
        for (s) |v| if (!std.math.isFinite(v)) return error.ExecError;
    }
    if (m.col_scores) |s| {
        if (s.len != m.cols) return error.ExecError;
        for (s) |v| if (!std.math.isFinite(v)) return error.ExecError;
    }
    const r = try a.alloc(f64, m.rows);
    const c = try a.alloc(f64, m.cols);
    @memset(r, 0);
    @memset(c, 0);
    for (m.counts, 0..) |v, k| {
        r[k / m.cols] += v;
        c[k % m.cols] += v;
    }
    var nr: usize = 0;
    var nc: usize = 0;
    for (r) |v| {
        if (v > 0) nr += 1;
    }
    for (c) |v| {
        if (v > 0) nc += 1;
    }
    return .{ .row = r, .col = c, .n = sum(r), .nr = nr, .nc = nc };
}
pub const PolychoricOptions = struct {
    adjust: bool = false,
    converge: f64 = 0.0001,
    maxiter: usize = 200,
    alpha: f64 = 0.05,
    score_origin: ?[2]f64 = null,
    /// Module header: PROC CORR and PROC FREQ publish a converged fit on a separated
    /// table even when rounding decided its last projected step. Without it
    /// the fit is reported as unresolved.
    publish_rounded_boundary: bool = false,
};
pub const Polychoric = struct { coefficient: Measure, likelihood_ratio: ?Test, converged: bool, iterations: usize, information_unresolved: bool = false };
/// Accurate normal upper tail; erfc avoids subtracting a CDF from one.
pub fn normalTail(x: f64) f64 {
    if (std.math.isNan(x)) return x;
    const tail = @min(0.5, erfccheb(@abs(x) / @sqrt(2.0)) / 2);
    return if (x >= 0) tail else 1 - tail;
}
fn normalPdf(x: f64) f64 {
    return @exp(-x * x / 2) / @sqrt(2 * std.math.pi);
}
fn erfccheb(z: f64) f64 {
    const cof = [_]f64{
        -1.3026537197817094,   6.4196979235649026e-1, 1.9476473204185836e-2,
        -9.561514786808631e-3, -9.46595344482036e-4,  3.66839497852761e-4,
        4.2523324806907e-5,    -2.0278578112534e-5,   -1.624290004647e-6,
        1.303655835580e-6,     1.5626441722e-8,       -8.5238095915e-8,
        6.529054439e-9,        5.059343495e-9,        -9.91364156e-10,
        -2.27365122e-10,       9.6467911e-11,         2.394038e-12,
        -6.886027e-12,         8.94487e-13,           3.13092e-13,
        -1.12708e-13,          3.81e-16,              7.106e-15,
        -1.523e-15,            -9.4e-17,              1.21e-16,
        -2.8e-17,
    };
    const tc = 2.0 / (2.0 + z);
    const ty = 4.0 * tc - 2.0;
    var d: f64 = 0;
    var dd: f64 = 0;
    var j: usize = cof.len - 1;
    while (j > 0) : (j -= 1) {
        const tmp = d;
        d = ty * d - dd + cof[j];
        dd = tmp;
    }
    return tc * @exp(-z * z + 0.5 * (cof[0] + ty * d) - dd);
}

fn conditionalVariance(rho: f64) f64 {
    return @mulAdd(f64, -rho, rho, 1);
}

fn conditionalCut(bound: f64, given: f64, rho: f64, sd: f64) f64 {
    return @mulAdd(f64, -rho, given, bound) / sd;
}

// Positive conditional-normal integration avoids subtracting four nearly equal
// bivariate CDFs. Split at every conditional transition before adaptive quadrature.
const Rectangle = struct {
    yl: f64,
    yu: f64,
    rho: f64,
    sd: f64,
    fn value(self: @This(), x: f64) f64 {
        return normalPdf(x) * normalInterval(conditionalCut(self.yl, x, self.rho, self.sd), conditionalCut(self.yu, x, self.rho, self.sd));
    }
};
fn normalInterval(lo: f64, hi: f64) f64 {
    if (lo > 0) return (erfccheb(lo / @sqrt(2.0)) - erfccheb(hi / @sqrt(2.0))) / 2;
    if (hi < 0) return (erfccheb(-hi / @sqrt(2.0)) - erfccheb(-lo / @sqrt(2.0))) / 2;
    return 1 - (erfccheb(-lo / @sqrt(2.0)) + erfccheb(hi / @sqrt(2.0))) / 2;
}
const QuadraturePanel = struct { lo: f64, hi: f64, value: f64, err: f64 };

/// Embedded Gauss 7 / Kronrod 15 rule. Nodes/weights are mathematical constants
/// from QUADPACK DQK15; variation and roundoff protect the error estimate against
/// an accidentally small difference between the two rules.
fn rectanglePanel(f: Rectangle, a: f64, b: f64) QuadraturePanel {
    const nodes = [_]f64{ 0.9914553711208126392, 0.9491079123427585245, 0.8648644233597690728, 0.7415311855993944399, 0.5860872354676911303, 0.4058451513773971669, 0.2077849550078984676 };
    const kronrod_weights = [_]f64{ 0.022935322010529225, 0.063092092629978553, 0.104790010322250184, 0.140653259715525919, 0.169004726639267903, 0.190350578064785410, 0.204432940075298892, 0.209482141084727828 };
    const gauss_weights = [_]f64{ 0.129484966168869693, 0.279705391489276668, 0.381830050505118945, 0.417959183673469388 };
    const middle = (a + b) / 2;
    const half = (b - a) / 2;
    const fc = f.value(middle);
    var kronrod = kronrod_weights[7] * fc;
    var gauss = gauss_weights[3] * fc;
    var absolute = kronrod_weights[7] * @abs(fc);
    var low: [7]f64 = undefined;
    var high: [7]f64 = undefined;
    for (nodes, 0..) |node, i| {
        low[i] = f.value(middle - half * node);
        high[i] = f.value(middle + half * node);
        kronrod += kronrod_weights[i] * (low[i] + high[i]);
        absolute += kronrod_weights[i] * (@abs(low[i]) + @abs(high[i]));
        if (i % 2 == 1) gauss += gauss_weights[i / 2] * (low[i] + high[i]);
    }
    const mean = kronrod / 2;
    var variation = kronrod_weights[7] * @abs(fc - mean);
    for (low, high, 0..) |l, h, i| variation += kronrod_weights[i] * (@abs(l - mean) + @abs(h - mean));
    variation *= @abs(half);
    absolute *= @abs(half);
    var err = @abs((kronrod - gauss) * half);
    if (variation > 0 and err > 0) err = variation * @min(1, std.math.pow(f64, 200 * err / variation, 1.5));
    err = @max(err, 50 * std.math.floatEps(f64) * absolute);
    return .{ .lo = a, .hi = b, .value = kronrod * half, .err = err };
}

const rectangle_relative_error = 1e-10;
const rectangle_absolute_error = 1e-300;
fn integrateRectangle(f: Rectangle, a: f64, b: f64) f64 {
    var panels: [4096]QuadraturePanel = undefined;
    panels[0] = rectanglePanel(f, a, b);
    var len: usize = 1;
    while (true) {
        var value: f64 = 0;
        var err: f64 = 0;
        var worst: usize = 0;
        for (panels[0..len], 0..) |p, i| {
            if (!std.math.isFinite(p.value) or !std.math.isFinite(p.err)) return std.math.nan(f64);
            value += p.value;
            err += p.err;
            if (p.err > panels[worst].err) worst = i;
        }
        // Recompute the relative budget from the current estimate, rather than
        // permanently dividing a potentially underestimated first-panel budget.
        if (err <= @max(@abs(value) * rectangle_relative_error, rectangle_absolute_error)) return value;
        if (len == panels.len) return std.math.nan(f64);
        const previous = panels[worst];
        const middle = (previous.lo + previous.hi) / 2;
        if (middle == previous.lo or middle == previous.hi) return std.math.nan(f64);
        panels[worst] = rectanglePanel(f, previous.lo, middle);
        panels[len] = rectanglePanel(f, middle, previous.hi);
        len += 1;
    }
}
pub fn rectangleProbability(xl: f64, xu: f64, yl: f64, yu: f64, rho: f64) f64 {
    if (rho == 0) return normalInterval(xl, xu) * normalInterval(yl, yu);
    // The derivative of a normal rectangle probability at independence is
    // the product of the two endpoint density differences (Mehler's expansion).
    // Retain the linear term when the remaining terms are below roundoff.
    const x_bound = @max(1, @abs(xl), @abs(xu));
    const y_bound = @max(1, @abs(yl), @abs(yu));
    if (@abs(rho) * x_bound * y_bound <= @sqrt(std.math.floatEps(f64))) {
        const independent = normalInterval(xl, xu) * normalInterval(yl, yu);
        const derivative = (normalPdf(xl) - normalPdf(xu)) * (normalPdf(yl) - normalPdf(yu));
        return @max(0, @mulAdd(f64, rho, derivative, independent));
    }
    const f: Rectangle = .{ .yl = yl, .yu = yu, .rho = rho, .sd = @sqrt(conditionalVariance(rho)) };
    var cuts: [23]f64 = undefined;
    cuts[0] = xl;
    cuts[1] = xu;
    var len: usize = 2;
    for ([_]f64{ 0, -8, -4, -2, 2, 4, 8 }) |x| {
        if (x > xl and x < xu) {
            cuts[len] = x;
            len += 1;
        }
    }
    for ([_]f64{ yl, yu }) |y| for ([_]f64{ -12, -8, -4, 0, 4, 8, 12 }) |k| {
        const x = (y + k * f.sd) / rho;
        if (x > xl and x < xu) {
            cuts[len] = x;
            len += 1;
        }
    };
    std.mem.sort(f64, cuts[0..len], {}, std.sort.asc(f64));
    var total: f64 = 0;
    for (cuts[0 .. len - 1], cuts[1..len]) |a, b| {
        if (a == b) continue;
        const probability = integrateRectangle(f, a, b);
        if (!std.math.isFinite(probability)) return probability;
        total += probability;
    }
    return @max(0, total);
}
const NormalMargins = struct { lower: f64, upper: f64 };

fn positiveNormalMargins(x: f64) NormalMargins {
    const z: f128 = @as(f64, x * @sqrt(@as(f64, 0.5)));
    const z2 = z * z;
    // erf(z) is 2z/sqrt(pi) times the ratio of these positive series.
    // Sum both in extended precision so that rounding erf and erfc separately
    // also retains the small upper margin when the lower margin is near one.
    var numerator: f128 = 1;
    var denominator: f128 = 1;
    var numerator_term: f128 = 1;
    var denominator_term: f128 = 1;
    var k: f128 = 1;
    while (true) : (k += 1) {
        numerator_term *= z2 / (k + 0.5);
        denominator_term *= z2 / k;
        numerator += numerator_term;
        const next = denominator + denominator_term;
        if (next == denominator) break;
        denominator = next;
    }
    const value = (2 * z / @sqrt(@as(f128, std.math.pi))) * (numerator / denominator);
    const erf: f64 = @floatCast(value);
    const erfc: f64 = @floatCast(1 - value);
    return .{ .lower = 0.5 * (1 + erf), .upper = 0.5 * erfc };
}

const ProbabilityUse = enum { fit, likelihood_gap };
fn cellProbability(m: CountMatrix, params: []const f64, i: usize, j: usize, use: ProbabilityUse) f64 {
    const xl = if (i == 0) -40 else params[i - 1];
    const xu = if (i + 1 == m.rows) 40 else params[i];
    const yl = if (j == 0) -40 else params[m.rows + j - 2];
    const yu = if (j + 1 == m.cols) 40 else params[m.rows + j - 1];
    const rho = params[params.len - 1];
    const q = rectangleProbability(xl, xu, yl, yu, rho);
    if (use == .likelihood_gap or rho == 0 or !(q > 0)) return q;

    if (rho < 0 and i + 1 == m.rows and j + 1 == m.cols and xl > 0 and yl > 0) {
        // A probability far below the shared fitting floor has the same
        // likelihood and score denominator after the corner subtractions.
        if (q + 4 * std.math.floatEps(f64) < minimum_cell_probability) return q;
        const x = positiveNormalMargins(xl);
        const y = positiveNormalMargins(yl);
        // PROBBNRM constructs the lower-left CDF from the two upper margins.
        // The rectangle then uses the independently rounded lower margins.
        const lower_left = 1 - ((x.upper + y.upper) - q);
        return @max(0, ((1 - y.lower) - x.lower) + lower_left);
    }

    // CORR obtains a mixed outer corner by subtracting its bivariate CDF
    // from a marginal CDF. Reconstruct the CDF from the integrated tail:
    // when it has the marginal's exponent, their difference rounds the
    // tail to the marginal's spacing. The gap estimate needs the unrounded mass.
    const margin = if (i == 0 and j + 1 == m.cols)
        normalTail(-xu)
    else if (j == 0 and i + 1 == m.rows)
        normalTail(-yu)
    else
        return q;
    const complement = margin - q;
    if (complement > 0 and std.math.frexp(margin).exponent == std.math.frexp(complement).exponent)
        return margin - complement;
    return q;
}
fn bivariateDensity(x: f64, y: f64, rho: f64) f64 {
    const variance = conditionalVariance(rho);
    const dx = @mulAdd(f64, -rho, y, x);
    const exponent = @mulAdd(f64, dx / variance, dx, y * y);
    return @exp(-exponent / 2) / (2 * std.math.pi * @sqrt(variance));
}
fn cellGradient(m: CountMatrix, params: []const f64, i: usize, j: usize, out: []f64) void {
    @memset(out, 0);
    const rho = params[params.len - 1];
    const sd = @sqrt(conditionalVariance(rho));
    const xl = if (i == 0) -40 else params[i - 1];
    const xu = if (i + 1 == m.rows) 40 else params[i];
    const yl = if (j == 0) -40 else params[m.rows + j - 2];
    const yu = if (j + 1 == m.cols) 40 else params[m.rows + j - 1];
    if (i > 0) out[i - 1] = -normalPdf(xl) * normalInterval(conditionalCut(yl, xl, rho, sd), conditionalCut(yu, xl, rho, sd));
    if (i + 1 < m.rows) out[i] = normalPdf(xu) * normalInterval(conditionalCut(yl, xu, rho, sd), conditionalCut(yu, xu, rho, sd));
    if (j > 0) out[m.rows + j - 2] = -normalPdf(yl) * normalInterval(conditionalCut(xl, yl, rho, sd), conditionalCut(xu, yl, rho, sd));
    if (j + 1 < m.cols) out[m.rows + j - 1] = normalPdf(yu) * normalInterval(conditionalCut(xl, yu, rho, sd), conditionalCut(xu, yu, rho, sd));
    out[params.len - 1] = bivariateDensity(xu, yu, rho) - bivariateDensity(xl, yu, rho) - bivariateDensity(xu, yl, rho) + bivariateDensity(xl, yl, rho);
}
const minimum_cell_probability = 1e-12;
/// CORR tries the full scoring step and at most eleven halvings, then keeps
/// the last one. SAS 9.4 M9 iterate traces (CONVERGE= sweeps on sparse tables)
/// show a step of 2^-11 times the scoring increment that lowers the likelihood,
/// after accepted steps of 1/8 and 1/32. M9 then converges at CONVERGE=1e-10
/// where thirty halvings followed by nonconvergence reported a missing estimate.
const line_search_trials = 12;

fn negativeLogLikelihood(m: CountMatrix, params: []const f64) f64 {
    if (@abs(params[params.len - 1]) >= 1) return std.math.inf(f64);
    for (1..m.rows - 1) |i| if (params[i] <= params[i - 1]) return std.math.inf(f64);
    for (m.rows..params.len - 1) |j| if (params[j] <= params[j - 1]) return std.math.inf(f64);
    var result: f64 = 0;
    for (m.counts, 0..) |n, k| {
        if (n == 0) continue;
        const p = cellProbability(m, params, k / m.cols, k % m.cols, .fit);
        if (!std.math.isFinite(p) or p < 0) return std.math.inf(f64);
        result -= n * @log(@max(p, minimum_cell_probability));
    }
    return result;
}
fn ulp(value: f64) f64 {
    const magnitude = @abs(value);
    return std.math.nextAfter(f64, magnitude, std.math.inf(f64)) - magnitude;
}

const LikelihoodGap = struct { lower: f64, upper: f64 };

// Near saturation, two large likelihoods may round to the same value.
// With p = count / N and e = q/p - 1 on occupied cells, the gap is
// N * sum(q on empty cells) + sum(count * (e - log1p(e))).
// The remainder lies between 0 and e²/(2*(1-|e|)) for |e| < 1.
// The computed interval estimates quadrature and binary64 evaluation error.
// A native four-corner subtraction can round a cell differently from our
// positive integral. Native endpoint and held-out tests cover this distinction.
fn projectedLikelihoodGap(m: CountMatrix, params: []const f64, total: f64, terms: []f64) ?LikelihoodGap {
    var used: usize = 0;
    var empty: f64 = 0;
    var empty_error: f64 = 0;
    var remainder: f64 = 0;
    var rounding: f64 = 0;
    for (m.counts, 0..) |count, k| {
        const q = cellProbability(m, params, k / m.cols, k % m.cols, .likelihood_gap);
        if (!std.math.isFinite(q) or q < 0 or q > 1) return null;
        if (count == 0) {
            empty += q;
            empty_error += q * rectangle_relative_error + rectangle_absolute_error;
            continue;
        }
        const empirical = count / total;
        // The gap identity requires the untruncated occupied probabilities.
        if (q < minimum_cell_probability or empirical < minimum_cell_probability) return null;
        const ratio = q / empirical;
        const e = @abs((q - empirical) / empirical) + ratio * rectangle_relative_error;
        if (e < 1) {
            remainder += count * e * e / (2 * (1 - e));
        } else {
            remainder = std.math.inf(f64);
        }
        const log_q = -@log(q);
        const term = count * log_q;
        terms[used] = term;
        used += 1;
        rounding += count * (ulp(log_q) + 0.5 * ulp(q) / q) + 0.5 * ulp(term);
    }
    // Largest terms first bound the partial sums in either traversal order.
    std.mem.sort(f64, terms[0..used], {}, std.sort.desc(f64));
    var partial = terms[0];
    for (terms[1..used]) |term| {
        partial += term;
        rounding += 0.5 * ulp(partial);
    }
    return .{
        .lower = total * (empty - empty_error) - rounding,
        .upper = total * (empty + empty_error) + remainder + rounding,
    };
}
/// Rank-aware information solve. The absolute 1e-8 pivot decision is pinned
/// by native CORR frequency transitions; SINGULAR= governs PARTIAL instead.
/// Dropped coordinates have zero solution/variance, as a generalized sweep.
/// Nonfinite or malformed input is unavailable, never a zero-variance result.
pub fn solveInformation(matrix: []f64, rhs: []f64) ?usize {
    const n = rhs.len;
    if (n != 0 and n > std.math.maxInt(usize) / n) return null;
    if (matrix.len != n * n) return null;
    for (matrix) |value| if (!std.math.isFinite(value)) return null;
    for (rhs) |value| if (!std.math.isFinite(value)) return null;
    var rank: usize = 0;
    for (0..n) |i| {
        var pivot = i;
        for (i + 1..n) |j| if (@abs(matrix[j * n + i]) > @abs(matrix[pivot * n + i])) {
            pivot = j;
        };
        if (@abs(matrix[pivot * n + i]) < 1e-8) {
            for (0..n) |j| {
                matrix[j * n + i] = 0;
                matrix[i * n + j] = 0;
            }
            matrix[i * n + i] = 1;
            rhs[i] = 0;
            continue;
        }
        rank += 1;
        for (0..n) |k| std.mem.swap(f64, &matrix[i * n + k], &matrix[pivot * n + k]);
        std.mem.swap(f64, &rhs[i], &rhs[pivot]);
        const scale = matrix[i * n + i];
        for (i..n) |k| matrix[i * n + k] /= scale;
        rhs[i] /= scale;
        for (0..n) |j| {
            if (j == i) continue;
            const factor = matrix[j * n + i];
            for (i..n) |k| matrix[j * n + k] -= factor * matrix[i * n + k];
            rhs[j] -= factor * rhs[i];
        }
    }
    for (matrix) |value| if (!std.math.isFinite(value)) return null;
    for (rhs) |value| if (!std.math.isFinite(value)) return null;
    return rank;
}
// Use a power of two for each score axis so rescaling preserves its significand.
// Scaling before centering also keeps differences between opposite extremes finite.
fn scoreScale(scores: ?[]const f64) f64 {
    var largest: f64 = 0;
    for (scores orelse return 1) |score| largest = @max(largest, @abs(score));
    if (largest == 0) return 1;
    return std.math.ldexp(@as(f64, 1), std.math.frexp(largest).exponent - 1);
}

// When both binary margins are balanced the thresholds remain zero by
// symmetry. Each diagonal has probability 1/4 + asin(rho)/(2*pi).
fn quadrantProbability(rho: f64) f64 {
    const angle: f64 = @floatCast(std.math.asin(@as(f128, rho)));
    return @mulAdd(f64, angle, 0.5 / std.math.pi, 0.25);
}

fn balancedLogLikelihood(counts: []const f64, diagonal: f64, null_model: bool) f64 {
    const off = 0.5 - diagonal;
    var ll: f64 = 0;
    for (counts, [_]f64{ diagonal, off, off, diagonal }) |n, p| {
        const log_p = @log(@max(p, minimum_cell_probability));
        ll = if (null_model) @mulAdd(f64, n, log_p, ll) else ll + n * log_p;
    }
    return ll;
}

fn balancedPolychoric(counts: []const f64, total: f64, initial: f64, opts: PolychoricOptions) Polychoric {
    const null_ll = balancedLogLikelihood(counts, 0.25, true);
    var rho = initial;
    var diagonal = quadrantProbability(rho);
    var ll = balancedLogLikelihood(counts, diagonal, false);
    var iterations: usize = 0;
    var retraction: f64 = 0.001;
    while (iterations < opts.maxiter) {
        iterations += 1;
        const off = 0.5 - diagonal;
        const d = 1 / (2 * std.math.pi * @sqrt(conditionalVariance(rho)));
        var score: f64 = 0;
        var information: f64 = 0;
        for (counts, [_]f64{ diagonal, off, off, diagonal }, [_]f64{ d, -d, -d, d }) |n, probability, derivative| {
            const ratio = derivative / @max(probability, minimum_cell_probability);
            score += n * ratio;
            information += ratio * derivative;
        }
        const variance = 1 / (total * information);
        const step = variance * score;
        var scale: f64 = 1;
        var candidate = rho;
        var projected = false;
        const accepted = for (0..30) |_| {
            candidate = rho + scale * step;
            projected = @abs(candidate) >= 1;
            if (projected) {
                candidate = std.math.copysign(1 - retraction, candidate);
                retraction *= 0.1;
                if (@abs(candidate) == 1) break false;
            }
            diagonal = quadrantProbability(candidate);
            const trial = balancedLogLikelihood(counts, diagonal, false);
            if (trial >= ll) {
                ll = trial;
                break true;
            }
            scale /= 2;
        } else false;
        if (!accepted) break;
        const delta = if (projected) scale * step else candidate - rho;
        const change = @abs(delta) / (if (@abs(candidate) < 0.01) 1 else @abs(candidate));
        rho = candidate;
        if (change == 0 or change < opts.converge) return .{
            .coefficient = measure(rho, variance, variance, opts.alpha),
            .likelihood_ratio = chi(2 * (ll - null_ll), 1),
            .converged = true,
            .iterations = iterations,
        };
    }
    return .{ .coefficient = .{}, .likelihood_ratio = null, .converged = false, .iterations = iterations };
}

pub fn polychoric(a: std.mem.Allocator, input: CountMatrix, opts: PolychoricOptions) Error!Polychoric {
    if (!(opts.alpha > 0 and opts.alpha < 1) or !std.math.isFinite(opts.converge) or opts.converge < 0 or opts.maxiter == 0) return error.ExecError;
    var m = input;
    const counts = try a.dupe(f64, input.counts);
    defer a.free(counts);
    m.counts = counts;
    if (opts.adjust and m.rows == 2 and m.cols == 2 and counts.len == 4) {
        var zeros: usize = 0;
        var zero: usize = 0;
        for (counts, 0..) |v, k| if (v == 0) {
            zeros += 1;
            zero = k;
        };
        if (zeros == 1) {
            counts[zero] += 0.5;
            counts[3 - zero] += 0.5;
            counts[zero ^ 1] -= 0.5;
            counts[zero ^ 2] -= 0.5;
        }
    }
    const t = try margins(a, m);
    defer a.free(t.row);
    defer a.free(t.col);
    if (t.nr < 2 or t.nc < 2 or t.nr != m.rows or t.nc != m.cols) return error.ExecError;
    const dim = m.rows + m.cols - 1;
    const params = try a.alloc(f64, dim);
    defer a.free(params);
    // Both margins use the same reciprocal of the total frequency. Apply it
    // after summing counts so small rounding errors do not build up by level.
    const inverse_n = 1 / t.n;
    var cum: f64 = 0;
    for (t.row[0 .. m.rows - 1], 0..) |v, i| {
        cum += v;
        params[i] = fns.distQuantile(.normal, cum * inverse_n, &.{}).?;
    }
    cum = 0;
    for (t.col[0 .. m.cols - 1], 0..) |v, j| {
        cum += v;
        params[m.rows + j - 1] = fns.distQuantile(.normal, cum * inverse_n, &.{}).?;
    }
    params[dim - 1] = 0;
    const null_ll = negativeLogLikelihood(m, params);
    if (m.rows == 2 and m.cols == 2 and ((counts[1] == 0 and counts[2] == 0) or (counts[0] == 0 and counts[3] == 0))) {
        const r: f64 = if (counts[1] == 0) 1 else -1;
        return .{ .coefficient = measure(r, 0, 0, opts.alpha), .likelihood_ratio = null, .converged = true, .iterations = 0 };
    }
    const origin = opts.score_origin orelse [2]f64{
        if (m.row_scores) |scores| scores[0] else 0,
        if (m.col_scores) |scores| scores[0] else 0,
    };
    const x_scale = scoreScale(m.row_scores);
    const y_scale = scoreScale(m.col_scores);
    const x_origin = origin[0] / x_scale;
    const y_origin = origin[1] / y_scale;
    var sx: f64 = 0;
    var sy: f64 = 0;
    var xx: f64 = 0;
    var yy: f64 = 0;
    var xy: f64 = 0;
    // FREQ's ADJUST keeps the Pearson start of the observed counts: M9's first
    // iterate on (0, 9, 11, 3) is -0.92584589910095, not the -0.94779889599703
    // of the table entered as (0.5, 8.5, 10.5, 3.5). Both reach the same estimate.
    for (input.counts, 0..) |n, index| {
        const x = (if (m.row_scores) |scores| scores[index / m.cols] else @as(f64, @floatFromInt(index / m.cols))) / x_scale - x_origin;
        const y = (if (m.col_scores) |scores| scores[index % m.cols] else @as(f64, @floatFromInt(index % m.cols))) / y_scale - y_origin;
        sx += n * x;
        sy += n * y;
        xx += n * x * x;
        yy += n * y * y;
        xy += n * x * y;
    }
    const x_sd = @sqrt(xx - sx * sx / t.n);
    const y_sd = @sqrt(yy - sy * sy / t.n);
    // CORR takes the reciprocal column deviation first. The two divisions
    // preserve the ordering observed in native VAR and WITH first-step fits.
    params[dim - 1] = (xy - sx * sy / t.n) * ((1 / y_sd) / x_sd);
    if (m.rows == 2 and m.cols == 2 and counts[0] == counts[3] and counts[1] == counts[2] and @abs(params[dim - 1]) < 1)
        return balancedPolychoric(counts, t.n, params[dim - 1], opts);
    const hessian = try a.alloc(f64, dim * dim);
    defer a.free(hessian);
    const gradient = try a.alloc(f64, dim);
    defer a.free(gradient);
    const candidate = try a.alloc(f64, dim);
    defer a.free(candidate);
    const derivatives = try a.alloc(f64, dim);
    defer a.free(derivatives);
    const saved_information = try a.alloc(f64, dim * dim);
    defer a.free(saved_information);
    var concordant = false;
    var discordant = false;
    var saturated: f64 = 0;
    var occupied: usize = 0;
    for (m.counts, 0..) |n, i| {
        if (n == 0) continue;
        occupied += 1;
        saturated -= n * @log(n / t.n);
        for (m.counts, 0..) |other, j| {
            if (other == 0) continue;
            const dr = @as(i64, @intCast(i / m.cols)) - @as(i64, @intCast(j / m.cols));
            const dc = @as(i64, @intCast(i % m.cols)) - @as(i64, @intCast(j % m.cols));
            concordant = concordant or dr * dc > 0;
            discordant = discordant or dr * dc < 0;
        }
    }
    const boundary = !(concordant and discordant);
    // Higher-dimensional separated fits can lose the ordering of successive
    // projections at saturation. The two-level and 3-by-3 retractions use
    // the ordinary likelihood comparison throughout.
    const check_projection_gap = boundary and @min(m.rows, m.cols) >= 3 and @max(m.rows, m.cols) >= 4;
    // Rounding uncertainty in the two sums of occupied-cell log likelihoods.
    // Each term involves a logarithm and multiplication before summation.
    const ku = @as(f64, @floatFromInt(occupied + 2)) * std.math.floatEps(f64) / 2;
    const accumulated_roundoff = ku / (1 - ku);
    var boundary_distance: f64 = 0.001;
    var converged = false;
    var unresolved_projection = false;
    var iterations: usize = 0;
    while (iterations < opts.maxiter) {
        iterations += 1;
        const base = negativeLogLikelihood(m, params);
        @memset(hessian, 0);
        @memset(gradient, 0);
        for (m.counts, 0..) |n, cell| {
            const i = cell / m.cols;
            const j = cell % m.cols;
            const probability = cellProbability(m, params, i, j, .fit);
            if (!std.math.isFinite(probability) or probability < 0)
                return .{ .coefficient = .{}, .likelihood_ratio = null, .converged = false, .iterations = iterations };
            if (probability == 0 and n == 0) continue;
            cellGradient(m, params, i, j, derivatives);
            // M9 uses the same lower bound for an occupied cell in the
            // likelihood, score, and expected information.
            const denominator = @max(probability, minimum_cell_probability);
            for (0..dim) |r| {
                gradient[r] -= n * derivatives[r] / denominator;
                for (0..dim) |c| hessian[r * dim + c] += t.n * derivatives[r] * derivatives[c] / denominator;
            }
        }
        @memcpy(saved_information, hessian);
        if (solveInformation(hessian, gradient) == null) break;
        var scale: f64 = 1;
        var accepted = false;
        var projected = false;
        var base_gap: ?LikelihoodGap = null;
        for (0..line_search_trials) |trial_index| {
            for (params, 0..) |p, i| candidate[i] = p - scale * gradient[i];
            // SAS first-step oracle: an overshoot is restarted at +/-0.999,
            // rather than halving all coordinates solely to force |rho|<1.
            // Each further overshoot moves the projection one decimal place
            // closer to the boundary, including for interior contingency tables.
            projected = @abs(candidate[dim - 1]) >= 1;
            if (projected) {
                const rho = std.math.copysign(1 - boundary_distance, candidate[dim - 1]);
                if (@abs(rho) == 1) return .{ .coefficient = .{}, .likelihood_ratio = null, .converged = false, .iterations = iterations, .information_unresolved = true };
                candidate[dim - 1] = rho;
                boundary_distance *= 0.1;
            }
            const trial_likelihood = negativeLogLikelihood(m, candidate);
            var improves = trial_likelihood <= base + 1e-10;
            const worsened = improves and trial_likelihood > base;
            const near_saturation = !unresolved_projection and base - saturated <= accumulated_roundoff * (base + saturated);
            if (projected and check_projection_gap and (near_saturation or worsened)) {
                if (base_gap == null) base_gap = projectedLikelihoodGap(m, params, t.n, hessian[0..occupied]);
                const candidate_gap = projectedLikelihoodGap(m, candidate, t.n, hessian[0..occupied]);
                if (base_gap != null and candidate_gap != null) {
                    const better = candidate_gap.?.upper < base_gap.?.lower;
                    const worse = candidate_gap.?.lower > base_gap.?.upper;
                    // A small increase in the direct sum may still be large
                    // compared with the available precision of the two gaps.
                    if (worsened and worse) improves = false;
                    if (near_saturation) unresolved_projection = !(if (improves) better else worse);
                } else if (near_saturation) unresolved_projection = true;
            }
            // M9 takes the twelfth trial even when it does not improve the
            // likelihood. A point without a finite likelihood is not a step.
            if (improves or (trial_index + 1 == line_search_trials and std.math.isFinite(trial_likelihood))) {
                accepted = true;
                break;
            }
            scale /= 2;
        }
        if (!accepted) break;
        var change: f64 = 0;
        // SAS uses the updated estimate for both the relative denominator and
        // the near-zero decision. Fresh crossing controls pin both directions
        // across .01; equality retains relative scaling (stopping-fix evidence).
        for (params, candidate, gradient) |p, c, step| {
            // Projecting rho shortens its apparent move. M9 tests the
            // scoring increment before projection, including when all cells
            // are occupied and the solution is interior.
            const delta = if (boundary or projected) scale * step else c - p;
            change = @max(change, @abs(delta) / (if (@abs(c) < 0.01) 1 else @abs(c)));
        }
        @memcpy(params, candidate);
        if (change == 0 or change < opts.converge) {
            converged = true;
            break;
        }
    }
    // When the specified limit is reached before convergence, CORR reports
    // ordinary nonconvergence. An unresolved likelihood retraction prevents
    // diagnosing an earlier numerical failure, and prevents publishing an
    // estimate unless the caller accepts the rounded boundary value (module header):
    // then the converged iterate below is what the iteration produced.
    if (!converged or (unresolved_projection and !opts.publish_rounded_boundary)) return .{
        .coefficient = .{},
        .likelihood_ratio = null,
        .converged = false,
        .iterations = iterations,
        .information_unresolved = unresolved_projection and (converged or iterations < opts.maxiter),
    };
    // SAS uses the information matrix from the final scoring linearization.
    // Re-evaluating at the updated rho materially changes sparse-boundary SEs.
    @memcpy(hessian, saved_information);
    @memset(gradient, 0);
    gradient[dim - 1] = 1;
    const variance = if (solveInformation(hessian, gradient) != null) gradient[dim - 1] else std.math.nan(f64);
    return .{ .coefficient = measure(params[dim - 1], variance, variance, opts.alpha), .likelihood_ratio = chi(2 * (null_ll - negativeLogLikelihood(m, params)), 1), .converged = converged, .iterations = iterations };
}

fn chiTail(x: f64, df: f64) f64 {
    const a = df / 2;
    const z = x / 2;
    if (z < a + 1) return @max(0, 1 - fns.gammaP(a, z));
    const tiny: f64 = 1e-300;
    var b = z + 1 - a;
    var c: f64 = 1 / tiny;
    var d = 1 / b;
    var h = d;
    for (1..10000) |k| {
        const i: f64 = @floatFromInt(k);
        const an = -i * (i - a);
        b += 2;
        d = an * d + b;
        if (@abs(d) < tiny) d = tiny;
        c = b + an / c;
        if (@abs(c) < tiny) c = tiny;
        d = 1 / d;
        const delta = d * c;
        h *= delta;
        if (@abs(delta - 1) < 1e-15) break;
    }
    return @max(0, @min(1, @exp(-z + a * @log(z) - fns.lgammaOf(a)) * h));
}

test "CORR limits tiny occupied probabilities in the independence likelihood" {
    // At N=2,000,000 the independent (0,0) probability is exactly 1e-12.
    const cases = [_]struct { last: f64, rho: f64, lr: f64 }{
        .{ .last = 800000, .rho = 0.9607104663828177, .lr = 23.63956531881088 },
        .{ .last = 1999997, .rho = 0.9634949539264885, .lr = 25.4721385328007 },
        .{ .last = 8000000, .rho = 0.9670390368242384, .lr = 22.699548685896232 },
    };
    for (cases) |case| {
        const counts = [_]f64{ 1, 1, 1, case.last };
        const fit = try polychoric(std.testing.allocator, .{ .rows = 2, .cols = 2, .counts = &counts }, .{ .converge = 1e-6 });
        try std.testing.expect(fit.converged);
        try std.testing.expectApproxEqAbs(case.rho, fit.coefficient.estimate.?, 1e-9);
        try std.testing.expectApproxEqAbs(case.lr, fit.likelihood_ratio.?.statistic, 5e-9);
    }
}

test "CORR checks a projected scoring step before declaring convergence on an interior table" {
    const counts = [_]f64{ 1, 1, 1, 8000000 };
    const m: CountMatrix = .{ .rows = 2, .cols = 2, .counts = &counts };
    const first = try polychoric(std.testing.allocator, m, .{ .converge = 0.99, .maxiter = 1 });
    try std.testing.expect(!first.converged and !first.information_unresolved);
    try std.testing.expectEqual(@as(usize, 1), first.iterations);
    const fit = try polychoric(std.testing.allocator, m, .{ .converge = 0.99 });
    try std.testing.expect(fit.converged);
    try std.testing.expectApproxEqAbs(@as(f64, 0.9901885526706987), fit.coefficient.estimate.?, 5e-8);
    try std.testing.expectApproxEqAbs(@as(f64, 0.003272224080075647), fit.coefficient.ase.?, 1e-8);
    try std.testing.expectApproxEqAbs(@as(f64, 22.0305722324334), fit.likelihood_ratio.?.statistic, 5e-8);
}

test "CORR single-zero tetrachoric tables use the requested iteration limit" {
    const cases = [_]struct { counts: [4]f64, rho: f64, lr: f64, converges_by_20: bool }{
        .{ .counts = .{ 0, 5, 5, 10 }, .rho = -0.98265, .lr = 3.3980, .converges_by_20 = false },
        .{ .counts = .{ 5, 0, 10, 5 }, .rho = 0.98265, .lr = 3.3980, .converges_by_20 = false },
        .{ .counts = .{ 0, 4, 8, 12 }, .rho = -0.98187, .lr = 3.6322, .converges_by_20 = false },
        .{ .counts = .{ 0, 9, 11, 3 }, .rho = -0.99900, .lr = 17.2930, .converges_by_20 = true },
    };
    for (cases) |c| {
        const matrix: CountMatrix = .{ .rows = 2, .cols = 2, .counts = &c.counts };
        for ([_]usize{ 20, 200 }) |maxiter| {
            const result = try polychoric(std.testing.allocator, matrix, .{ .converge = 0.0001, .maxiter = maxiter });
            try std.testing.expectEqual(maxiter == 200 or c.converges_by_20, result.converged);
            if (!result.converged) {
                try std.testing.expectEqual(maxiter, result.iterations);
                try std.testing.expect(result.coefficient.estimate == null);
                continue;
            }
            try std.testing.expectApproxEqAbs(c.rho, result.coefficient.estimate.?, 0.000005);
            try std.testing.expectEqual(@as(f64, 0), result.coefficient.ase.?);
            try std.testing.expectApproxEqAbs(c.lr, result.likelihood_ratio.?.statistic, 0.00005);
        }
    }
}

test "CORR four-level ordinal boundaries with a distinguishable projected step" {
    const cases = [_]struct { counts: [16]f64, lr: f64 }{
        .{ .counts = .{ 35, 0, 0, 0, 17, 30, 0, 0, 0, 21, 9, 0, 0, 0, 16, 7 }, .lr = 197.83030675715 },
        .{ .counts = .{ 2240, 0, 0, 0, 1344, 0, 0, 0, 3008, 0, 0, 0, 960, 2176, 1792, 832 }, .lr = 11314.7268426884 },
    };
    for (cases) |c| {
        const m: CountMatrix = .{ .rows = 4, .cols = 4, .counts = &c.counts, .row_scores = &.{ -9, 0, 11, 31 }, .col_scores = &.{ -17, -4, 8, 13 } };
        const early = try polychoric(std.testing.allocator, m, .{ .converge = 1e-6, .maxiter = 20 });
        try std.testing.expect(!early.converged and !early.information_unresolved);
        const fit = try polychoric(std.testing.allocator, m, .{ .converge = 1e-6 });
        try std.testing.expect(fit.converged);
        try std.testing.expectApproxEqAbs(@as(f64, 0.9999), fit.coefficient.estimate.?, 1e-12);
        try std.testing.expectEqual(@as(f64, 0), fit.coefficient.ase.?);
        try std.testing.expectApproxEqAbs(c.lr, fit.likelihood_ratio.?.statistic, 1e-7);
    }
}

test "CORR normalizes cumulative polychoric margins using a shared reciprocal" {
    // On these independent tables, SAS 9.4 M9's first-step SE changes in
    // opposite directions after removing the theoretical 1/sqrt(FREQ) factor.
    const cases = [_]struct { counts: [4]f64, scale: f64, native_se: [2]f64 }{
        .{ .counts = .{ 3250, 350, 1820, 196 }, .scale = 43, .native_se = .{ 0.029514289368863387, 0.0045008869331344585 } },
        .{ .counts = .{ 10260, 972, 7695, 729 }, .scale = 5, .native_se = .{ 0.016030816097741426, 0.007169198905869558 } },
    };
    for (cases) |case| {
        var normalized: [2]f64 = undefined;
        for ([_]f64{ 1, case.scale }, 0..) |scale, i| {
            var counts = case.counts;
            for (&counts) |*n| n.* *= scale;
            const fit = try polychoric(std.testing.allocator, .{ .rows = 2, .cols = 2, .counts = &counts }, .{ .converge = 0.99, .maxiter = 1 });
            try std.testing.expect(fit.converged);
            const se = fit.coefficient.ase.?;
            try std.testing.expectApproxEqAbs(case.native_se[i], se, 5e-17);
            normalized[i] = se * @sqrt(scale);
        }
        const expected = std.math.order(case.native_se[0], case.native_se[1] * @sqrt(case.scale));
        try std.testing.expectEqual(expected, std.math.order(normalized[0], normalized[1]));
    }
}

test "CORR binary-margin polychoric boundary uses the native information rank at both frequency scales" {
    const xs = [_]f64{ 0, 10, 20 };
    const ys = [_]f64{ 0, 1 };
    // Same ordinal margins and association. Only the information scale changes.
    for ([_]f64{ 11, 12 }, [_]f64{ 0.98771303566856, 0.999 }, [_]f64{ 183.527618505065, 200.211947460075 }, [_]f64{ 8.2269409306717e-42, 1.8775016946271e-45 }) |scale, rho, lr, p| {
        var counts = [_]f64{ 10, 32, 0, 38, 0, 10 };
        for (&counts) |*n| n.* *= scale;
        const matrix: CountMatrix = .{ .rows = 3, .cols = 2, .counts = &counts, .row_scores = &xs, .col_scores = &ys };
        const result = try polychoric(std.testing.allocator, matrix, .{ .converge = 1e-6 });
        try std.testing.expect(result.converged);
        try std.testing.expectApproxEqAbs(rho, result.coefficient.estimate.?, 5e-8);
        try std.testing.expectEqual(@as(f64, 0), result.coefficient.ase.?);
        try std.testing.expectApproxEqAbs(lr, result.likelihood_ratio.?.statistic, 1e-7);
        try std.testing.expectApproxEqRel(p, result.likelihood_ratio.?.p, 1e-7);
    }
}

test "CORR binary-margin nested thresholds retain finite SE and stop on the unprojected increment" {
    const cases = [_]struct { matrix: CountMatrix, rho: f64, se: f64, lr: f64 }{
        .{ .matrix = .{ .rows = 2, .cols = 3, .counts = &.{ 7, 11, 0, 0, 0, 17 }, .row_scores = &.{ 0, 1 }, .col_scores = &.{ 0, 1, 3 } }, .rho = 0.99999999, .se = 2.8341430859619e-6, .lr = 48.488578142682 },
        .{ .matrix = .{ .rows = 3, .cols = 2, .counts = &.{ 0, 9, 0, 13, 21, 0 }, .row_scores = &.{ 0, 2, 7 }, .col_scores = &.{ -1, 0 } }, .rho = -0.99999999, .se = 2.5566692489271e-6, .lr = 59.5835297853088 },
    };
    for (cases) |c| {
        const early = try polychoric(std.testing.allocator, c.matrix, .{ .converge = 3.7e-7, .maxiter = 5 });
        try std.testing.expect(!early.converged);
        const result = try polychoric(std.testing.allocator, c.matrix, .{ .converge = 3.7e-7, .maxiter = 6 });
        try std.testing.expect(result.converged);
        try std.testing.expectEqual(@as(usize, 6), result.iterations);
        try std.testing.expectApproxEqAbs(c.rho, result.coefficient.estimate.?, 1e-12);
        try std.testing.expectApproxEqRel(c.se, result.coefficient.ase.?, 1e-4);
        try std.testing.expectApproxEqAbs(c.lr, result.likelihood_ratio.?.statistic, 1e-7);
    }
}

test "CORR stopping normalization uses updated estimates across the near-zero threshold" {
    // Invented fresh controls and SAS 9.4M9 results: stopping-fix/native.txt.
    // The first two cross from abs(old)<.01 to abs(new)>.01; the other two
    // cross back below .01. Positive and negative coordinates are covered.
    const Case = struct {
        counts: []const f64,
        xs: []const f64,
        ys: []const f64,
        converge: f64,
        iterations: usize,
        rho: f64,
        se: f64,
        lr: f64,
    };
    const cases = [_]Case{
        .{ .counts = &.{ 55, 102, 193, 41, 61, 8, 71, 97, 67 }, .xs = &.{ 0, 7, 9 }, .ys = &.{ -5, 3, 5 }, .converge = 0.4748404097390406, .iterations = 2, .rho = -0.3505292843734581, .se = 0.0452902589640991, .lr = 50.75449895064003 },
        .{ .counts = &.{ 218, 55, 310, 136, 222, 214 }, .xs = &.{ -3, 3 }, .ys = &.{ -6, 2, 9 }, .converge = 0.49718716894559606, .iterations = 2, .rho = -0.030698731836646755, .se = 0.04236659486667584, .lr = 0.5260991117779668 },
        .{ .counts = &.{ 88, 190, 282, 214, 329, 30 }, .xs = &.{ -6, -5 }, .ys = &.{ -7, 0, 5 }, .converge = 0.3745590095305732, .iterations = 1, .rho = -0.6115755673158315, .se = 0.03575778491086687, .lr = 250.292951417337 },
        .{ .counts = &.{ 79, 214, 218, 292, 134, 75 }, .xs = &.{ -4, 4 }, .ys = &.{ -5, 3, 11 }, .converge = 0.30662452789839933, .iterations = 1, .rho = -0.5913893044649507, .se = 0.03778653417969465, .lr = 205.38319212380748 },
    };
    for (cases) |c| {
        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena.deinit();
        const matrix: CountMatrix = .{ .rows = c.xs.len, .cols = c.ys.len, .counts = c.counts, .row_scores = c.xs, .col_scores = c.ys };
        const first = try polychoric(arena.allocator(), matrix, .{ .converge = c.converge, .maxiter = 1 });
        try std.testing.expectEqual(c.iterations == 1, first.converged);
        const result = try polychoric(arena.allocator(), matrix, .{ .converge = c.converge });
        try std.testing.expect(result.converged);
        try std.testing.expectEqual(c.iterations, result.iterations);
        try std.testing.expectApproxEqAbs(c.rho, result.coefficient.estimate.?, 5e-8);
        try std.testing.expectApproxEqAbs(c.se, result.coefficient.ase.?, 5e-6);
        try std.testing.expectApproxEqRel(c.se, result.coefficient.ase.?, 1e-4);
        try std.testing.expectApproxEqAbs(c.lr, result.likelihood_ratio.?.statistic, 1e-7 + 2e-9 * sum(c.counts));
    }
}
