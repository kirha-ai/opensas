//! Public EXACT orchestration. Table construction owns levels, scores and BY;
//! exact engines own reference distributions and never receive syntax tokens.
const std = @import("std");
const diag = @import("../diag.zig");
const parse = @import("freq_exact_parse.zig");
const exec = @import("freq_exact_execute.zig");
const renderers = @import("freq_exact_render.zig");
const model = @import("freq_table.zig");
const tests = @import("freq_tests.zig");
const A = std.mem.Allocator;
const Out = std.ArrayList(u8);

fn seconds() f64 {
    return switch (@import("builtin").os.tag) {
        .windows => @as(f64, @floatFromInt(std.os.windows.ntdll.RtlGetSystemTimePrecise())) / 1e7,
        else => blk: {
            var ts: std.posix.timespec = undefined;
            if (std.posix.errno(std.posix.system.clock_gettime(.MONOTONIC, &ts)) != .SUCCESS) break :blk 0;
            break :blk @as(f64, @floatFromInt(ts.sec)) + @as(f64, @floatFromInt(ts.nsec)) / 1e9;
        },
    };
}
pub fn clockSeed() u64 {
    return @as(u64, @intFromFloat(@mod(seconds() * 1e6, 2147483646))) + 1;
}
const Deadline = struct {
    end: ?f64,
    fn expired(raw: ?*const anyopaque) bool {
        const self: *const Deadline = @ptrCast(@alignCast(raw.?));
        return if (self.end) |end| seconds() >= end else false;
    }
};

/// SAS pp.81–82: a single TABLES statement implies the corresponding options;
/// multiple statements select only statistics requested on each TABLES.
pub fn resolve(req: anytype, statement: ?parse.Options, statements: usize) void {
    if (statement) |options| {
        req.exact = options;
        req.exact.families = options.expanded(req.vars.len == 1);
        var it = req.exact.families.iterator();
        while (it.next()) |f| {
            const enabled = switch (f) {
                .pchi, .lrchi, .mhchi, .fisher => req.statistics.chisq or req.fisher,
                .pcorr, .scorr, .kentb, .stutc, .smdcr, .smdrc => req.statistics.measures,
                .oddsratio => req.statistics.measures or req.risk.odds_ratio != null or req.risk.relative_risk != null,
                .binomial => req.risk.binomial != null,
                .riskdiff, .barnard => req.risk.difference != null,
                .relrisk => req.risk.relative_risk != null,
                .jt => req.stratified.jt,
                .trend => req.stratified.trend,
                .mcnem, .symmetry, .kappa, .wtkappa => req.stratified.agreement.enabled,
                .comor, .eqor => req.stratified.cmh > 0,
                else => false,
            };
            if (statements != 1 and !enabled) req.exact.families.remove(f);
        }
    }
    if (req.fisher) req.exact.families.insert(.fisher);
    if (statements == 1 or req.fisher) {
        var it = req.exact.families.iterator();
        while (it.next()) |f| switch (f) {
            .pchi, .lrchi, .mhchi, .fisher => {
                req.statistics.chisq = true;
                if (f == .lrchi) req.statistics.lrchi = true;
            },
            .pcorr, .scorr, .kentb, .stutc, .smdcr, .smdrc => {
                req.statistics.measures = true;
            },
            .oddsratio => {
                if (req.risk.odds_ratio == null) req.risk.odds_ratio = .{ .family = .odds_ratio };
            },
            .binomial => {
                if (req.risk.binomial == null) req.risk.binomial = .{ .family = .binomial };
            },
            .riskdiff => {
                if (req.risk.difference == null) req.risk.difference = .{ .family = .difference, .both_columns = true };
            },
            .relrisk => {
                if (req.risk.relative_risk == null) req.risk.relative_risk = .{ .family = .relative_risk };
            },
            .jt => {
                req.stratified.jt = true;
            },
            .trend => {
                req.stratified.trend = true;
            },
            .mcnem, .symmetry, .kappa, .wtkappa => {
                req.stratified.agreement.enabled = true;
            },
            .comor, .eqor => {
                if (req.stratified.cmh == 0) req.stratified.cmh = 3;
            },
            else => {},
        };
    }
}

pub fn asymptoticTests(req: anytype, requested: @import("freq_tests_parse.zig").Tests) @import("freq_tests_parse.zig").Tests {
    var out = requested;
    const f = req.exact.families;
    out.pearson = out.pearson or f.contains(.pcorr);
    out.spearman = out.spearman or f.contains(.scorr);
    out.tau_b = out.tau_b or f.contains(.kentb);
    out.tau_c = out.tau_c or f.contains(.stutc);
    out.somers_cr = out.somers_cr or f.contains(.smdcr);
    out.somers_rc = out.somers_rc or f.contains(.smdrc);
    return out;
}

pub fn validateClRequests(req: anytype, d: *diag.Diagnostics) diag.Error!void {
    var conflict = false;
    for ([_]parse.Family{ .kappa, .wtkappa }, [_]?f64{ req.stratified.agreement.null_kappa, req.stratified.agreement.null_weighted }, [_][]const u8{ "NULLKAPPA", "NULLWTKAPPA" }, [_][]const u8{ "KAPPA", "WTKAPPA" }) |f, null_value, option, family| {
        if (null_value != null and req.exact.families.contains(f)) {
            try d.report(.err, 0, "The AGREE {s}= option is not available with the {s} option in the EXACT statement.", .{ option, family });
            conflict = true;
        }
    }
    if (conflict) return error.ParseError;
    const risks = [_]?@import("freq_risk_parse.zig").Request{ req.risk.difference, req.risk.relative_risk, req.risk.odds_ratio };
    for (risks, [_]parse.Family{ .riskdiff, .relrisk, .oddsratio }) |maybe, family| if (maybe) |r| {
        var wants_exact = false;
        for (r.cls) |cl| if (cl.method == .exact) {
            wants_exact = true;
        };
        if (!wants_exact) continue;
        if (!req.exact.families.contains(family)) {
            // SAS 9.4 M9 wording for OR and RELRISK; RISKDIFF not observed.
            switch (family) {
                .oddsratio => try d.report(.warning, 0, "To display exact confidence limits for the odds ratio, you must also specify the OR option in the EXACT statement.", .{}),
                .relrisk => try d.report(.warning, 0, "To display exact confidence limits for the relative risk, you must also specify the RELRISK option in the EXACT statement.", .{}),
                else => try d.report(.warning, 0, "To display exact confidence limits for {s}, specify the corresponding option in the EXACT statement.", .{@tagName(family)}),
            }
            continue;
        }
        const column: parse.Column = if (family == .riskdiff) req.exact.riskdiff.column orelse (if (r.norisks) parse.Column.first else .both) else req.exact.relrisk.column orelse .first;
        if (family != .oddsratio and column != .both and ((r.column == 1) != (column == .second))) {
            // SAS 9.4 M9 wording for RELRISK; RISKDIFF not observed.
            if (family == .relrisk)
                try d.report(.warning, 0, "To display exact confidence limits for the column {d} relative risk, you must also request the column {d} relative risk in the EXACT statement.", .{ r.column + 1, r.column + 1 })
            else
                try d.report(.warning, 0, "To display exact confidence limits for column {d} {s}, request that column in the EXACT statement.", .{ r.column + 1, @tagName(family) });
        }
    };
}

fn matrix(scored: model.ScoredMatrix, one: bool) tests.CountMatrix {
    const m = scored.matrix;
    return .{ .rows = if (one) 1 else m.rows, .cols = if (one) m.rows else m.cols, .counts = m.counts, .row_scores = if (one) null else m.row_scores, .col_scores = if (one) null else m.col_scores };
}
fn config(req: anytype, seed: u64, deadline: *const Deadline) exec.Config {
    return .{ .options = req.exact, .effective_seed = seed, .alpha = req.statistics.alpha, .expected = req.resolved_expected, .null_ratio = req.stratified.agreement.null_ratio, .kappa_weight = req.stratified.agreement.weight, .budget = .{ .context = deadline, .expired = Deadline.expired } };
}
fn runFamily(a: A, m: tests.CountMatrix, family: parse.Family, config_: exec.Config) exec.Error!exec.Result {
    if (family != .relrisk or config_.options.relrisk.column != .both or config_.options.max_seconds == null)
        return exec.run(a, m, family, config_);

    // M9 gives the two RR confidence intervals separate MAXTIME budgets.
    var results: exec.RiskIntervals = .{};
    for ([_]parse.Column{ .first, .second }, 0..) |column, i| {
        var c = config_;
        const deadline = Deadline{ .end = seconds() + c.options.max_seconds.? };
        c.budget.context = &deadline;
        c.options.relrisk.column = column;
        const r = try exec.run(a, m, family, c);
        if (r != .risk_intervals) return r;
        results.columns[i] = r.risk_intervals.columns[i];
        results.timed_out[i] = r.risk_intervals.timed_out[i];
    }
    return .{ .risk_intervals = results };
}
fn title(f: parse.Family) []const u8 {
    return switch (f) {
        .pchi => "Pearson Chi-Square Test",
        .lrchi => "Likelihood Ratio Chi-Square Test",
        .mhchi => "Mantel-Haenszel Chi-Square Test",
        .fisher => "Fisher's Exact Test",
        .pcorr => "Pearson Correlation Coefficient",
        .scorr => "Spearman Correlation Coefficient",
        .kentb => "Kendall's Tau-b",
        .stutc => "Stuart's Tau-c",
        .smdcr => "Somers' D C|R",
        .smdrc => "Somers' D R|C",
        .jt => "Jonckheere-Terpstra Test",
        .trend => "Cochran-Armitage Trend Test",
        .kappa => "Simple Kappa Coefficient",
        .wtkappa => "Weighted Kappa Coefficient",
        .mcnem => "McNemar's Test",
        .symmetry => "Symmetry Test",
        .binomial => "Exact Binomial Test",
        .oddsratio => "Odds Ratio",
        .riskdiff => "Risk Difference",
        .relrisk => "Relative Risk",
        .barnard => "Barnard's Exact Test",
        .comor => "Common Odds Ratio",
        .eqor => "Zelen's Exact Test",
        else => "Exact Test",
    };
}
fn boundText(a: A, bound: ?f64) diag.Error![]const u8 {
    return if (bound) |value| std.fmt.allocPrint(a, "{d:.4}", .{value}) else ".";
}
fn interval(a: A, out: *Out, name: []const u8, ci: anytype, alpha: f64) diag.Error!void {
    const level = try @import("freq_risk_render.zig").confidence(a, alpha);
    try out.appendSlice(a, try std.fmt.allocPrint(a, "\n{s}\nExact Confidence Limits\n{s}% Lower Conf Limit  {s}\n{s}% Upper Conf Limit  {s}\n", .{ name, level, try boundText(a, ci.lower), level, try boundText(a, ci.upper) }));
}
/// Exact noninferiority, superiority and equivalence tests of a binomial
/// proportion; null when none is requested. An exhausted computation is
/// listed in `out`.
fn binomialHypotheses(a: A, out: *Out, request: @import("freq_risk_parse.zig").Request, k: u64, n: u64, c: exec.Config) diag.Error!?@import("freq_risk_render.zig").BinomialExact {
    if (!request.noninf and !request.sup and !request.equiv) return null;
    const exact = @import("freq_exact.zig");
    const control = exact.Control{ .context = c.budget.context, .expired = c.budget.expired };
    const limits = try exact.binomialOneSidedLimits(k, n, c.alpha, control);
    if (limits == .exhausted) {
        try renderers.testResult(a, out, "Exact Binomial Hypothesis Tests", .exhausted, c.options);
        return null;
    }
    var result: @import("freq_risk_render.zig").BinomialExact = .{ .limits = .{ .lower = limits.complete.lower, .upper = limits.complete.upper } };
    const margin = request.margin orelse [2]f64{ 0.2, 0.2 };
    for ([_]bool{ false, true }) |superiority| {
        if (if (superiority) !request.sup else !request.noninf) continue;
        const p0 = request.p + (if (superiority) margin[0] else -margin[0]);
        const tails = (try exact.binomialTailsControlled(k, n, p0, control)) orelse {
            try renderers.testResult(a, out, "Exact Binomial Hypothesis Tests", .exhausted, c.options);
            return null;
        };
        if (superiority) result.superiority = tails.right else result.noninferiority = tails.right;
    }
    if (request.equiv) {
        const lower = request.p + (if (request.paired_margin) margin[0] else -margin[0]);
        const upper = request.p + margin[1];
        const lower_tails = try exact.binomialTailsControlled(k, n, lower, control);
        const upper_tails = try exact.binomialTailsControlled(k, n, upper, control);
        if (lower_tails == null or upper_tails == null) {
            try renderers.testResult(a, out, "Exact Binomial Hypothesis Tests", .exhausted, c.options);
            return null;
        }
        result.equivalence = .{ lower_tails.?.right, upper_tails.?.left };
    }
    return result;
}
/// The separate listing, kept for a PFORMAT= other than the default.
fn binomialHypothesesApart(a: A, out: *Out, request: @import("freq_risk_parse.zig").Request, k: u64, n: u64, c: exec.Config) diag.Error!void {
    if (!request.noninf and !request.sup and !request.equiv) return;
    const exact = @import("freq_exact.zig");
    const control = exact.Control{ .context = c.budget.context, .expired = c.budget.expired };
    const limits = try exact.binomialOneSidedLimits(k, n, c.alpha, control);
    if (limits == .exhausted) {
        try renderers.testResult(a, out, "Exact Binomial Hypothesis Tests", .exhausted, c.options);
        return;
    }
    const margin = request.margin orelse [2]f64{ 0.2, 0.2 };
    for ([_]bool{ false, true }) |superiority| {
        if (if (superiority) !request.sup else !request.noninf) continue;
        const p0 = request.p + (if (superiority) margin[0] else -margin[0]);
        const tails = (try exact.binomialTailsControlled(k, n, p0, control)) orelse
            return renderers.testResult(a, out, "Exact Binomial Hypothesis Tests", .exhausted, c.options);
        try out.appendSlice(a, try std.fmt.allocPrint(a, "\nExact {s} Analysis\nPr >= P  {s}\n", .{ if (superiority) "Superiority" else "Noninferiority", try renderers.probability(a, tails.right, c.options.pformat) }));
        try interval(a, out, "Binomial Proportion", limits.complete, 2 * c.alpha);
    }
    if (request.equiv) {
        const lower = request.p + (if (request.paired_margin) margin[0] else -margin[0]);
        const upper = request.p + margin[1];
        const lower_tails = (try exact.binomialTailsControlled(k, n, lower, control)) orelse
            return renderers.testResult(a, out, "Exact Binomial Hypothesis Tests", .exhausted, c.options);
        const upper_tails = (try exact.binomialTailsControlled(k, n, upper, control)) orelse
            return renderers.testResult(a, out, "Exact Binomial Hypothesis Tests", .exhausted, c.options);
        const left = lower_tails.right;
        const right = upper_tails.left;
        try out.appendSlice(a, try std.fmt.allocPrint(a, "\nExact Equivalence Analysis\nLower Margin Pr >= P  {s}\nUpper Margin Pr <= P  {s}\nOverall P-Value  {s}\n", .{ try renderers.probability(a, left, c.options.pformat), try renderers.probability(a, right, c.options.pformat), try renderers.probability(a, @max(left, right), c.options.pformat) }));
        try interval(a, out, "Binomial Proportion", limits.complete, 2 * c.alpha);
    }
}
// An exact reference set uses integer cell frequencies. A fractional table is
// still valid for the frequency listing and its asymptotic statistics.
fn fractionalCounts(counts: []const f64) bool {
    // M9 gives the same warning whatever the table total: a 2x2 table with a
    // cell of 5000000000.5 is reported as noninteger, not as too large.
    var fractional = false;
    for (counts) |count| {
        if (!std.math.isFinite(count) or count < 0) return false;
        if (count != @floor(count)) fractional = true;
    }
    return fractional;
}
// M9: "To compute exact confidence limits for the odds ratio, the row/column
// sums cannot exceed 2147483647." The table and its other statistics print.
fn oddsRatioMarginTooLarge(m: anytype) bool {
    if (m.rows != 2 or m.cols != 2 or m.counts.len != 4) return false;
    const c = m.counts;
    const limit: f64 = 2147483647;
    return c[0] + c[1] > limit or c[2] + c[3] > limit or c[0] + c[2] > limit or c[1] + c[3] > limit;
}
/// Warnings a PROC FREQ step writes at most once, whatever the number of
/// tables, strata and BY groups.
pub const StepWarnings = struct {
    fractional: bool = false,
    relrisk_sas: bool = false,
};
/// Exact relative risk limits are known to differ from SAS 9.4 (user
/// decisions; policy: docs/decisions.md D-046). Values, listing and rc are
/// unchanged; the log says so ONCE PER STEP, for EXACT RELRISK with a limit
/// other than the structural 0 or infinity, or a NOSCORE structural limit
/// whose event count is positive. Do NOT silence the warning by tuning a
/// tolerance to one table, and do NOT widen it to requests without measured
/// differences; remove it only when the M9 search is reproduced
/// (tests/corpus/pending/stat_freq_rr_antidiagonal_*). Exact odds ratio and
/// common odds ratio limits also differ (at most 2.2e-7 relative): accepted
/// by the user, do not add a warning. Exact requests on counts beyond the
/// supported range keep the ERROR where M9 warns.
/// Check: tests/corpus/stat_freq_exact_sas_divergence_warning.sas,
/// stat_freq_exact_relrisk_noscore_structural_warning.sas.
/// Cause: M9 inverts with a bisection that stops within 1e-6 in probability
/// and maximises the nuisance parameter with an undocumented search that
/// falls back to a 0.001 grid value on parts of the range; this code
/// maximises as the manual defines (pp. 189-194, 205). On 38 ordinary 2x2
/// tables at alpha=.05 every finite SCORE and SCORE2 limit differed beyond
/// 1e-12, 47 of 262 at four decimals (largest 5.6e-4 relative).
fn warnRelRiskLimits(d: *diag.Diagnostics, warnings: *StepWarnings) diag.Error!void {
    if (warnings.relrisk_sas) return;
    warnings.relrisk_sas = true;
    try d.report(.warning, 0, "PROC FREQ EXACT RELRISK: the exact confidence limits for the relative risk may differ from SAS 9.4.", .{});
}
/// A limit of 0 or infinity is structural and agrees with SAS.
fn computedLimit(ci: anytype) bool {
    return computedEndpoint(ci.lower) or computedEndpoint(ci.upper);
}
/// NOSCORE reports 0 (or no upper limit) when the table with no events in
/// either row is in the ordered tail: its probability tends to one as the
/// nuisance risk tends to zero, whatever the ratio. SAS 9.4 M9 keeps the
/// nuisance risk above about 1e-6 and then sometimes finds a root: on 90
/// held-out tables at six alpha levels it printed a lower limit near 3e-6 in
/// 127 of 456 such places and an upper limit between 1.0e5 and 4.6e5 in 45
/// of 456. When the event count itself is zero both agree. Which of the
/// places M9 fills is not reproduced, so all of them warn.
fn noscoreStructuralDiffers(ci: anytype, row1_events: f64, row2_events: f64) bool {
    const lower_structural = if (ci.lower) |v| v == 0 else true;
    const upper_structural = if (ci.upper) |v| !std.math.isFinite(v) else true;
    return (lower_structural and row1_events > 0) or (upper_structural and row2_events > 0);
}
fn computedEndpoint(endpoint: ?f64) bool {
    const value = endpoint orelse return false;
    return std.math.isFinite(value) and value != 0;
}
// M9 writes one warning for the whole step, whatever the number of tables,
// strata or BY groups with noninteger frequencies; integer tables in the same
// step keep their exact results. The wording depends on the requested
// statistics (29 M9 steps): Fisher alone has its own text, any statistic
// with exact confidence limits adds "and confidence limits".
fn warnFractional(d: *diag.Diagnostics, families: parse.Families, warned: *bool) diag.Error!void {
    if (warned.*) return;
    warned.* = true;
    if (families.count() == 1 and families.contains(.fisher))
        return d.report(.warning, 0, "Fisher's exact test cannot be computed when there are noninteger frequencies.", .{});
    const limits = families.contains(.oddsratio) or families.contains(.relrisk) or families.contains(.riskdiff) or
        families.contains(.comor) or families.contains(.binomial) or families.contains(.measures);
    try d.report(.warning, 0, "Exact p-values{s} cannot be computed when there are noninteger frequencies.", .{if (limits) " and confidence limits" else ""});
}

pub const Tables = struct {
    exact_tests: std.EnumArray(parse.Family, ?@import("freq_exact_distribution.zig").Probabilities) = .initFill(null),
    small_scores: std.EnumSet(parse.Family) = .initEmpty(),
    fisher: ?renderers.Fisher = null,
    fisher_table_probability: ?f64 = null,
    odds_ratio: ?@import("freq_exact.zig").Interval = null,
    odds_listing: []const u8 = "",
    simulations: std.ArrayList(@import("ods_freq_mc.zig").Simulation) = .empty,
    barnard: ?exec.Barnard = null,
    relative_risk: [2]?@import("freq_risk.zig").Interval = @splat(null),
    difference: [2]?@import("freq_risk.zig").Interval = @splat(null),
    /// Exact noninferiority, superiority and equivalence tests of a binomial
    /// proportion: the caller lists them in the tables of those analyses.
    binomial_tests: ?@import("freq_risk_render.zig").BinomialExact = null,
    /// Exact binomial test of a one-way table.
    binomial: ?@import("freq_exact_distribution.zig").Probabilities = null,
    /// Exact rows that belong inside the table of the asymptotic test
    /// (trend, Jonckheere-Terpstra); the caller hands them to that table.
    inline_rows: std.EnumArray(parse.Family, ?[]const u8) = .initFill(null),
    /// Exact p-values of the agreement tests (McNemar or symmetry, kappa,
    /// weighted kappa) as columns of their test tables, with the separate
    /// listing kept for a test whose table is not listed.
    inline_cols: std.EnumArray(parse.Family, ?@import("freq_stratified_render.zig").ExactCols) = .initFill(null),
    apart: std.EnumArray(parse.Family, []const u8) = .initFill(""),
    /// Monte Carlo estimates of a test whose table the caller lists (the
    /// measures, trend, Jonckheere-Terpstra, agreement and one-way
    /// chi-square tests): SAS lists them after that table, as `<name>MC`.
    /// `apart` holds the titled listing for a test without its table.
    mc: std.EnumArray(parse.Family, ?[]const u8) = .initFill(null),
    /// Length of the exact chi-square tables (Pearson, likelihood ratio,
    /// Mantel-Haenszel, Fisher), which open the text `render` appends: SAS
    /// lists them after the chi-square table, before the measures.
    chi_len: usize = 0,
};
/// Rows of the exact p-value of a one-way chi-square test (PCHI or LRCHI),
/// null when the exact computation produced none.
pub fn oneWayRows(a: A, tables: Tables, family: parse.Family, options: parse.Options) diag.Error!?@import("freq_tests_render.zig").ExactRows {
    const p = tables.exact_tests.get(family) orelse {
        // A Monte Carlo test: the estimates follow the table.
        return if (tables.mc.get(family)) |estimates| .{ .p = null, .estimates = estimates } else null;
    };
    return .{
        .p = try renderers.probability(a, p.two_sided, options.pformat),
        .point = if (options.point) try renderers.probability(a, p.point, options.pformat) else null,
        .midp = if (options.midp) try renderers.probability(a, @max(0, p.two_sided - p.point / 2), options.pformat) else null,
    };
}
/// Position of a measure with an exact test among the TEST statement
/// measures (gamma, tau-b, tau-c, Somers' D C|R and R|C, Pearson, Spearman).
pub fn measureIndex(f: parse.Family) ?usize {
    return switch (f) {
        .kentb => 1,
        .stutc => 2,
        .smdcr => 3,
        .smdrc => 4,
        .pcorr => 5,
        .scorr => 6,
        else => null,
    };
}
pub fn render(a: A, d: *diag.Diagnostics, out: *Out, scored: model.ScoredMatrix, one: bool, req: anytype, simulation_seed: *u64, warnings: *StepWarnings, asymptotic: @import("freq_tests_execute.zig").Report) diag.Error!Tables {
    var limits: Tables = .{};
    if (req.exact.families.count() == 0) return limits;
    var total: f64 = 0;
    for (scored.matrix.counts) |v| total += v;
    if (total == 0) return limits;
    const m = matrix(scored, one);
    // M9 advances a single stream between distinct simulated tests, in the
    // order of its listing: the chi-square tests, Fisher, the measures, the
    // trend and Jonckheere-Terpstra tests, then the agreement tests (displayed
    // seeds of ten combined SAS 9.4 M9 requests). The four concordance
    // coefficients have the same conditional ordering at fixed margins and
    // reuse one sample.
    const mc_order = [_]parse.Family{
        .pchi,    .lrchi, .mhchi, .fisher,   .kentb, .stutc,    .smdcr,   .smdrc,    .pcorr,     .scorr,
        .trend,   .jt,    .mcnem, .symmetry, .kappa, .wtkappa,  .barnard, .binomial, .oddsratio, .riskdiff,
        .relrisk, .comor, .eqor,  .agree,    .chisq, .measures,
    };
    const order = &mc_order;
    var concordance_seed: ?u64 = null;
    const out_start = out.items.len;
    var chi_listed = false;
    for (order) |requested_family| {
        switch (requested_family) {
            .pchi, .lrchi, .mhchi, .fisher => {},
            else => if (!chi_listed) {
                chi_listed = true;
                limits.chi_len = out.items.len - out_start;
            },
        }
        if (!req.exact.families.contains(requested_family)) continue;
        const concordance = switch (requested_family) {
            .kentb, .stutc, .smdcr, .smdrc => true,
            else => false,
        };
        const family_seed = if (concordance) concordance_seed orelse simulation_seed.* else simulation_seed.*;
        const binary = m.rows == 2 and m.cols == 2;
        const f: parse.Family = if (requested_family == .wtkappa and binary) .kappa else requested_family;
        if (f == .comor or f == .eqor) continue;
        if (requested_family == .wtkappa and binary and req.exact.families.contains(.kappa)) continue;
        const deadline = Deadline{ .end = if (req.exact.max_seconds) |v| seconds() + v else null };
        var c = config(req, family_seed, &deadline);
        c.numeric_table_scores_valid = scored.numeric_table_scores_valid;
        if (req.risk.binomial) |b| {
            c.binomial_p = b.p;
            c.event_index = switch (b.level) {
                .number => |n| n - 1,
                .value => |v| blk: {
                    for (scored.row_levels, 0..) |level, i| {
                        const label = try @import("../proc.zig").cellText(a, level.value);
                        if (std.mem.eql(u8, v, label)) break :blk i;
                    }
                    return d.fail(error.ExecError, 0, "PROC FREQ EXACT: binomial LEVEL not found", .{});
                },
            };
        }
        if (req.risk.difference) |rd| {
            c.norisks = rd.norisks;
        }
        if (f == .oddsratio and !fractionalCounts(m.counts) and oddsRatioMarginTooLarge(m)) {
            try d.report(.warning, 0, "To compute exact confidence limits for the odds ratio, the row/column sums cannot exceed 2147483647.", .{});
            continue;
        }
        const result = runFamily(a, m, f, c) catch |err| {
            if (err == error.OutOfMemory) return err;
            if (fractionalCounts(m.counts)) {
                try warnFractional(d, req.exact.families, &warnings.fractional);
                continue;
            }
            return d.fail(error.ExecError, 0, "PROC FREQ EXACT {s}: invalid counts, scores, or reference distribution", .{@tagName(f)});
        };
        var options = req.exact;
        if (!parse.supportsPoint(f)) {
            options.point = false;
            options.midp = false;
        }
        switch (result) {
            .not_applicable => {},
            .requires_strata => unreachable,
            .score_too_small => |right| {
                limits.small_scores.insert(f);
                const name = switch (f) {
                    .mhchi => "Mantel-Haenszel Chi-Square",
                    .pcorr => "Pearson Correlation",
                    .trend => "Cochran-Armitage Trend Test",
                    else => unreachable,
                };
                try d.report(.warning, 0, "For the following exact computation, absolute value of non-zero row/column scores cannot be smaller than 1.05E-08: {s}.", .{name});
                try renderers.testResult(a, out, title(f), .{ .not_defined = if (parse.directionalSymbol(f) != null) right else null }, options);
            },
            .exhausted => {
                try d.report(.warning, 0, "PROC FREQ EXACT {s}: resource limit reached; no partial p-value is reported", .{@tagName(f)});
                try renderers.testResult(a, out, title(f), .exhausted, options);
            },
            .exact_test => |p| {
                limits.exact_tests.set(f, p);
                const comparison: ?@import("freq_tests.zig").Test = if (asymptotic.goodness_of_fit) |g| switch (f) {
                    .pchi => g.pearson,
                    .lrchi => g.likelihood_ratio,
                    else => null,
                } else if (asymptotic.chi_square) |g| switch (f) {
                    .pchi => g.pearson,
                    .lrchi => g.likelihood_ratio,
                    .mhchi => g.mantel_haenszel,
                    else => null,
                } else null;
                if (comparison) |test_value| {
                    // The caller lists a one-way exact p-value in the table
                    // of the asymptotic test (`oneWayRows`).
                    if (!one) try renderers.chiSquare(a, out, title(f), test_value, p, options);
                } else if ((f == .mcnem or f == .symmetry or f == .kappa or f == .wtkappa) and !one) {
                    const directional = f == .kappa or f == .wtkappa;
                    const tail = if (directional) p.one_sided else p.two_sided;
                    limits.inline_cols.set(f, .{
                        .one_sided = if (directional) try renderers.probability(a, p.one_sided, options.pformat) else null,
                        .right = p.right_sided,
                        .point = if (options.point) try renderers.probability(a, p.point, options.pformat) else null,
                        .midp = if (options.midp) try renderers.probability(a, @max(0, tail - p.point / 2), options.pformat) else null,
                        .two_sided = try renderers.probability(a, p.two_sided, options.pformat),
                    });
                    var apart: Out = .empty;
                    try renderers.testResult(a, &apart, title(f), .{ .complete = .{ .probabilities = p, .directional = parse.directionalSymbol(f) != null, .right_sided = p.right_sided } }, options);
                    limits.apart.set(f, apart.items);
                } else if (measureIndex(f) != null and !one) {
                    const symbol = parse.directionalSymbol(f).?;
                    limits.inline_rows.set(f, try renderers.inlineRows(a, p, symbol, try std.fmt.allocPrint(a, "Two-sided Pr >= |{s}|", .{symbol}), options, 25, 9));
                } else if (f == .trend or f == .jt) {
                    limits.inline_rows.set(f, try renderers.inlineRows(a, p, if (f == .jt) "JT" else "Z", if (f == .jt) "Two-sided Pr >= |JT - Mean|" else "Two-sided Pr >= |Z|", options, 27, 10));
                } else try renderers.testResult(a, out, title(f), .{ .complete = .{ .probabilities = p, .directional = parse.directionalSymbol(f) != null, .right_sided = p.right_sided } }, options);
                // ODS objects of the exact chi-square tests (SAS 9.4 M9). A
                // one-way exact test continues the table of its asymptotic test.
                const ods_marks = @import("../ods_listing.zig");
                if (!one or comparison == null) switch (f) {
                    .pchi => try ods_marks.object(a, out, if (one) "OneWayChiSq" else "PearsonChiSq"),
                    .lrchi => try ods_marks.object(a, out, if (one) "OneWayLRChiSq" else "LRChiSq"),
                    .mhchi => try ods_marks.object(a, out, "MHChiSq"),
                    else => {},
                };
            },
            .fisher => |r| {
                const fisher = renderers.Fisher{ .first_cell = r.first_cell, .table_probability = r.table_probability, .left = if (r.cell_tails) |t| t.left else null, .right = if (r.cell_tails) |t| t.right else null, .p = r.probabilities.two_sided, .point = r.probabilities.point };
                limits.fisher = fisher;
                try renderers.fisher(a, out, fisher, options);
                try @import("../ods_listing.zig").object(a, out, "FishersExact");
            },
            .monte_carlo => |simulation| {
                if (simulation.table_probability) |p| limits.fisher_table_probability = p;
                const r = simulation.estimates;
                var report: @import("freq_exact_distribution.zig").SampleReport = undefined;
                const final_seed = switch (r) {
                    .exhausted => {
                        try d.report(.warning, 0, "PROC FREQ EXACT: Monte Carlo resource limit reached", .{});
                        try renderers.monteCarlo(a, out, f, title(f), simulation.table_probability, null, family_seed, options, req.stratified.agreement.restore);
                        continue;
                    },
                    .complete => |sample| blk: {
                        report = .{ .one_sided = sample.one_sided, .two_sided = sample.two_sided, .samples = sample.samples, .right_sided = sample.right_sided };
                        break :blk sample.final_seed;
                    },
                    .timed_out => |timeout| blk: {
                        const limit = options.max_seconds.?;
                        if (f == .symmetry) {
                            try d.report(.note, 0, "Monte Carlo computations for the exact symmetry test were terminated when time exceeded MAXTIME={d}.", .{limit});
                        } else {
                            const name = switch (f) {
                                .pchi => if (one) "One-Way Chi-Square" else "Chi-Square",
                                else => title(f),
                            };
                            try d.report(.note, 0, "Monte Carlo exact computations for the following test were terminated when time exceeded MAXTIME={d}: {s}.", .{ limit, name });
                        }
                        report = .{ .samples = options.samples, .right_sided = timeout.right_sided };
                        break :blk timeout.final_seed;
                    },
                };
                // The default wide weighted-kappa table displays its ending seed.
                const displayed_seed = if (f == .wtkappa and !req.stratified.agreement.restore) final_seed else family_seed;
                try limits.simulations.append(a, .{ .family = f, .sample = report, .seed = displayed_seed });
                if (!concordance or concordance_seed == null) {
                    simulation_seed.* = final_seed;
                    if (concordance) concordance_seed = family_seed;
                }
                // SAS 9.4 M9 lists the estimates after the table of the
                // asymptotic test, as an object of their own (`<name>MC`).
                const restore = req.stratified.agreement.restore;
                const ods_marks = @import("../ods_listing.zig");
                var estimates: Out = .empty;
                try renderers.monteCarloTable(a, &estimates, f, report, displayed_seed, options, restore);
                const comparison: ?@import("freq_tests.zig").Test = if (one) null else if (asymptotic.chi_square) |g| switch (f) {
                    .pchi => g.pearson,
                    .lrchi => g.likelihood_ratio,
                    .mhchi => g.mantel_haenszel,
                    else => null,
                } else null;
                const hosted = switch (f) {
                    .pchi, .lrchi => one and asymptotic.goodness_of_fit != null,
                    .kentb, .stutc, .smdcr, .smdrc, .pcorr, .scorr, .trend, .jt => !one,
                    .kappa, .wtkappa, .symmetry => !one and !restore,
                    else => false,
                };
                if (comparison) |test_value| {
                    try renderers.chiSquare(a, out, title(f), test_value, null, options);
                    try ods_marks.object(a, out, switch (f) {
                        .pchi => "PearsonChiSq",
                        .lrchi => "LRChiSq",
                        else => "MHChiSq",
                    });
                    try out.appendSlice(a, estimates.items);
                    try ods_marks.object(a, out, switch (f) {
                        .pchi => "PearsonChiSqMC",
                        .lrchi => "LRChiSqMC",
                        else => "MHChiSqMC",
                    });
                } else if (f == .fisher and !one) {
                    try renderers.fisherSimulated(a, out, simulation.table_probability, options);
                    try ods_marks.object(a, out, "FishersExact");
                    try out.appendSlice(a, estimates.items);
                    try ods_marks.object(a, out, "FishersExactMC");
                } else if (hosted) {
                    limits.mc.set(f, estimates.items);
                    var apart: Out = .empty;
                    try renderers.monteCarlo(a, &apart, f, title(f), simulation.table_probability, report, displayed_seed, options, restore);
                    limits.apart.set(f, apart.items);
                } else try renderers.monteCarlo(a, out, f, title(f), simulation.table_probability, report, displayed_seed, options, restore);
            },
            .binomial => |b| {
                limits.binomial = .{ .one_sided = b.one_sided, .two_sided = b.two_sided, .point = b.tails.point, .left = b.tails.left, .right = b.tails.right, .right_sided = b.one_sided == b.tails.right, .tables = 0 };
                // The exact p-values are rows of the test of H0: p = p0
                // (SAS 9.4 M9 BinomialTest); the caller lists the separate
                // block when that table is not there.
                limits.inline_rows.set(.binomial, try renderers.inlineRows(a, limits.binomial.?, "P", "Two-sided = 2 * One-sided", options, 26, 12));
                var apart: Out = .empty;
                defer limits.apart.set(.binomial, apart.items);
                try renderers.testResult(a, &apart, title(f), .{ .complete = .{ .probabilities = .{ .one_sided = b.one_sided, .two_sided = b.two_sided, .point = b.tails.point, .left = b.tails.left, .right = b.tails.right, .tables = 0 }, .directional = true, .two_doubled = true, .right_sided = b.one_sided == b.tails.right } }, options);
                if (req.risk.binomial) |request| {
                    const events = try @import("freq_exact.zig").wideCount(m.counts[c.event_index]);
                    const trials = try @import("freq_exact.zig").wideCount(total);
                    if (options.pformat == .default) limits.binomial_tests = try binomialHypotheses(a, out, request, events, trials, c) else try binomialHypothesesApart(a, out, request, events, trials, c);
                }
            },
            .interval => |ci| {
                limits.odds_ratio = ci;
                const risk = @import("freq_risk.zig");
                const estimate = try risk.ratio(.{ .cells = m.counts[0..4].* }, .first, .odds_ratio, c.alpha, .wald, true);
                var listing: Out = .empty;
                try renderers.oddsRatio(a, &listing, estimate, ci, c.alpha);
                try @import("../ods_listing.zig").object(a, &listing, "OddsRatioExactCL");
                limits.odds_listing = listing.items;
            },
            .risk_intervals => |r| {
                const columns = if (f == .relrisk) &limits.relative_risk else &limits.difference;
                columns.* = r.columns;
                var noted = false;
                for (r.columns, r.timed_out, 0..) |column, timed_out, i| {
                    if (timed_out and (!noted or f == .relrisk)) if (options.max_seconds) |limit| {
                        try d.report(.note, 0, "Exact {s} computations were terminated when time exceeded MAXTIME={d}.", .{ if (f == .riskdiff) "risk difference" else "relative risk", limit });
                        noted = true;
                    };
                    if (column) |ci| {
                        if (f == .relrisk and (computedLimit(ci) or
                            (req.exact.relrisk.method == .noscore and noscoreStructuralDiffers(ci, m.counts[i], m.counts[2 + i]))))
                            try warnRelRiskLimits(d, warnings);
                    }
                }
            },
            .barnard => |b| {
                if (b.tails == .exhausted) if (options.max_seconds) |limit| {
                    try d.report(.note, 0, "Computations for Barnard's exact test were terminated when time exceeded MAXTIME={d}.", .{limit});
                };
                limits.barnard = b;
                try renderers.barnard(a, out, b, options);
            },
        }
    }
    return limits;
}

/// The risk report with the exact limits of the EXACT statement in their
/// SAS 9.4 M9 places:
/// - the exact limits of the risk difference are the "Difference" row of the
///   exact limits in the column's risk table (RiskDiffCol1, RiskDiffCol2);
/// - a CL=EXACT row of the limits tables (PdiffCLs, RelativeRiskCLs,
///   OddsRatioCLs) is named after the method ("Exact", "Exact (Score)",
///   "Exact (Score2)"), and dropped when the limits were not computed;
/// - without CL=EXACT the odds ratio and the relative risk have tables of
///   their own (OddsRatioExactCL, RelRisk1ExactCL, RelRisk2ExactCL), listed
///   after the plain odds ratio and relative risks, each before the limits
///   table and tests of its statistic.
pub fn placeRiskLimits(a: A, d: *diag.Diagnostics, report: @import("freq_risk_render.zig").Report, limits: Tables, req: anytype, counts: []const f64) diag.Error!@import("freq_risk_render.zig").Report {
    const rr = @import("freq_risk_render.zig");
    const risk = @import("freq_risk.zig");
    if (report.binomial != null) return report;
    var difference_listed = [2]bool{ false, false };
    const methodLabel = struct {
        fn of(method: parse.Method) []const u8 {
            return switch (method) {
                .noscore => "Exact",
                .score => "Exact (Score)",
                .score2 => "Exact (Score2)",
            };
        }
    }.of;
    var sections: std.ArrayList(rr.Section) = .empty;
    var cl_exact = [2]bool{ false, false }; // odds ratio, relative risk
    for (report.sections) |original| {
        var section = original;
        inline for (.{ "Column 1 Exact Risk Confidence Limits", "Column 2 Exact Risk Confidence Limits" }, 0..) |name, col| {
            if (std.mem.eql(u8, section.title, name)) if (limits.difference[col]) |ci| {
                const rows = try a.alloc(rr.Row, section.rows.len + 1);
                @memcpy(rows[0..section.rows.len], section.rows);
                rows[section.rows.len] = .{ .label = "Difference", .values = .{ ci.lower, ci.upper, null, null, null } };
                section.rows = rows;
                difference_listed[col] = true;
                section.note = switch (req.exact.riskdiff.method) {
                    .score => "Exact confidence limits for the risk difference are based on a score statistic.",
                    .score2 => "Exact confidence limits for the risk difference are based on a two-sided score test.",
                    .noscore => "",
                };
            };
        }
        const kind: ?usize = for ([_][]const u8{ "PdiffCLs", "OddsRatioCLs", "RelativeRiskCLs" }, 0..) |object, i| {
            if (std.mem.eql(u8, section.object, object)) break i;
        } else null;
        if (kind) |which| {
            var rows: std.ArrayList(rr.Row) = .empty;
            for (section.rows) |row| {
                if (!std.mem.eql(u8, row.label, rr.exact_row)) {
                    try rows.append(a, row);
                    continue;
                }
                const second = switch (which) {
                    0 => std.mem.indexOf(u8, section.subtitle, "Column 2") != null,
                    2 => if (req.risk.relative_risk) |r| r.column == 1 else false,
                    else => false,
                };
                const found: ?risk.Interval = switch (which) {
                    0 => limits.difference[@intFromBool(second)],
                    1 => if (limits.odds_ratio) |ci| risk.Interval{ .lower = ci.lower, .upper = ci.upper } else null,
                    else => limits.relative_risk[@intFromBool(second)],
                };
                const ci = found orelse continue;
                if (which == 0) difference_listed[@intFromBool(second)] = true else cl_exact[which - 1] = true;
                try rows.append(a, .{ .label = switch (which) {
                    0 => methodLabel(req.exact.riskdiff.method),
                    1 => "Exact",
                    else => methodLabel(req.exact.relrisk.method),
                }, .values = .{ ci.lower, ci.upper, null, null, null } });
            }
            if (rows.items.len == 0) {
                // No limits are left: the table goes, with the estimate
                // listed for it.
                if (sections.items.len > 0 and sections.items[sections.items.len - 1].object.len == 0 and std.mem.eql(u8, sections.items[sections.items.len - 1].title, "Risk Estimates")) _ = sections.pop();
                continue;
            }
            section.rows = rows.items;
        }
        try sections.append(a, section);
    }
    for (limits.difference, difference_listed) |ci, listed| if (ci != null and !listed)
        return d.fail(error.ExecError, 0, "PROC FREQ: exact risk difference limits have no table to be listed in", .{});
    // The tables of the exact limits. A statistic's tables start with the
    // "Risk Estimates" section listed for its limits table.
    var relrisk_tables: Out = .empty;
    if (!cl_exact[1] and counts.len == 4) for (limits.relative_risk, 0..) |maybe, col| if (maybe) |ci| {
        const estimate = try risk.ratio(.{ .cells = counts[0..4].* }, if (col == 0) .first else .second, .relative_risk, req.statistics.alpha, .wald, true);
        try renderers.ratioLimits(a, &relrisk_tables, try std.fmt.allocPrint(a, "Relative Risk (Column {d})", .{col + 1}), "Relative Risk", estimate, .{ .lower = ci.lower orelse std.math.nan(f64), .upper = ci.upper orelse std.math.nan(f64) }, req.statistics.alpha);
        // The column 2 table names the score statistic under METHOD=SCORE2
        // as well (SAS 9.4 M9, eight tables).
        switch (req.exact.relrisk.method) {
            .score => try relrisk_tables.appendSlice(a, "\nExact confidence limits are based on a score statistic.\n"),
            .score2 => try relrisk_tables.appendSlice(a, if (col == 0) "\nExact confidence limits are based on a two-sided score test.\n" else "\nExact confidence limits are based on a score statistic.\n"),
            .noscore => {},
        }
        try @import("../ods_listing.zig").object(a, &relrisk_tables, if (col == 0) "RelRisk1ExactCL" else "RelRisk2ExactCL");
    };
    const odds_tables: []const u8 = if (cl_exact[0]) "" else limits.odds_listing;
    var placed: std.ArrayList(rr.Section) = .empty;
    var odds_placed = odds_tables.len == 0;
    var relrisk_placed = relrisk_tables.items.len == 0;
    for (sections.items, 0..) |section, i| {
        if (section.late and !std.mem.eql(u8, section.object, "RelativeRisks")) {
            // The object this section belongs to.
            var owner = section.object;
            if (owner.len == 0 and i + 1 < sections.items.len) owner = sections.items[i + 1].object;
            if (!odds_placed) {
                try placed.append(a, .{ .title = "", .columns = &.{}, .rows = &.{}, .late = true, .raw = odds_tables });
                odds_placed = true;
            }
            if (!relrisk_placed and !std.mem.eql(u8, owner, "OddsRatioCLs")) {
                try placed.append(a, .{ .title = "", .columns = &.{}, .rows = &.{}, .late = true, .raw = relrisk_tables.items });
                relrisk_placed = true;
            }
        }
        try placed.append(a, section);
    }
    if (!odds_placed) try placed.append(a, .{ .title = "", .columns = &.{}, .rows = &.{}, .late = true, .raw = odds_tables });
    if (!relrisk_placed) try placed.append(a, .{ .title = "", .columns = &.{}, .rows = &.{}, .late = true, .raw = relrisk_tables.items });
    var result = report;
    result.sections = placed.items;
    return result;
}

/// Listing of the stratified exact results inside the summary statistics
/// (SAS 9.4 M9): Zelen's test joins the Breslow-Day test in one table
/// (EqualOddsRatios, `homogeneity`), and the common odds ratio has a limits
/// table and a test table (CommonOddsRatioCL, CommonOddsRatioTest, `common`).
/// A text is empty when the summary cannot hold it; `renderStrataApart`
/// then lists the result in the older separate form.
pub const StrataListing = struct { homogeneity: []const u8 = "", common: []const u8 = "" };
pub fn strataListing(a: A, results: @import("ods_freq_exact_strata.zig").Results, report: @import("freq_stratified_execute.zig").Report, req: anytype) diag.Error!StrataListing {
    var listing: StrataListing = .{};
    const ods_marks = @import("../ods_listing.zig");
    if (req.stratified.cmh == 0 or report.matrices.len == 0 or report.negative_weights) return listing;
    if (results.zelen) |z| if (report.breslow_day) |bd| if (!req.stratified.bdt) {
        var out: Out = .empty;
        try out.appendSlice(a, "\nTests for Homogeneity\nof Odds Ratios\n------------------------------\n");
        const t = bd.unadjusted;
        try out.appendSlice(a, try std.fmt.allocPrint(a, "{s:<27}{s:>10}\n{s:<27}{d:>10}\n{s:<27}{s:>10}\n", .{ "Breslow-Day Chi-Square", try std.fmt.allocPrint(a, "{d:.4}", .{t.statistic}), "DF", t.df, "Pr > ChiSq", try renderers.probability(a, t.p, .default) }));
        var rows: Out = .empty;
        try renderers.zelenRows(a, &rows, z, req.exact);
        try out.appendSlice(a, rows.items);
        try ods_marks.object(a, &out, "EqualOddsRatios");
        listing.homogeneity = out.items;
    };
    if (results.common) |c| if (report.ratios.len > 0) if (report.ratios[0].mh) |mh| {
        var out: Out = .empty;
        try renderers.commonOddsLimits(a, &out, c, mh.value, mh.lower, mh.upper, req.statistics.alpha);
        try ods_marks.object(a, &out, "CommonOddsRatioCL");
        try renderers.commonOddsTest(a, &out, c, req.exact);
        try ods_marks.object(a, &out, "CommonOddsRatioTest");
        listing.common = out.items;
    };
    return listing;
}
/// The separate listing of the results `strataListing` could not place.
pub fn renderStrataApart(a: A, out: *Out, results: @import("ods_freq_exact_strata.zig").Results, listing: StrataListing, req: anytype) diag.Error!void {
    if (listing.common.len == 0) if (results.common) |r| try renderers.commonOdds(a, out, r, req.statistics.alpha, req.exact);
    if (listing.homogeneity.len == 0) if (results.zelen) |r| try renderers.zelen(a, out, r, req.exact);
}
pub fn renderStrata(a: A, d: *diag.Diagnostics, out: *Out, tab: *model.Table, req: anytype, seed: u64, warnings: *StepWarnings) diag.Error!@import("ods_freq_exact_strata.zig").Results {
    var tables: @import("ods_freq_exact_strata.zig").Results = .{};
    if (!req.exact.families.contains(.comor) and !req.exact.families.contains(.eqor)) return tables;
    const n = tab.dimensions.len;
    if (n < 3) return tables;
    const size = tab.dimensions[n - 2].levels.len * tab.dimensions[n - 1].levels.len;
    if (size == 0) return tables;
    var strata: std.ArrayList(tests.CountMatrix) = .empty;
    var previous: ?usize = null;
    for (try tab.keys(a, false, true)) |key| {
        const id = key / size;
        if (previous == id) continue;
        previous = id;
        var missing = false;
        for (0..n - 2) |i| if (tab.level(key, i).missing) {
            missing = true;
        };
        if (missing and !req.missing) continue;
        const scored = (try tab.matrix(a, id)) orelse continue;
        const m = matrix(scored, false);
        // SAS inapplicable.sas suppresses COMOR/EQOR outside h-by-2-by-2;
        // the implied CMH output remains valid for these larger tables.
        if (m.rows != 2 or m.cols != 2) return tables;
        try strata.append(a, m);
    }
    if (strata.items.len == 0) return tables;
    for ([_]parse.Family{ .comor, .eqor }) |f| {
        if (!req.exact.families.contains(f)) continue;
        const deadline = Deadline{ .end = if (req.exact.max_seconds) |v| seconds() + v else null };
        const result = exec.runStrata(a, strata.items, f, config(req, seed, &deadline)) catch |err| {
            if (err == error.OutOfMemory) return err;
            const fractional = for (strata.items) |m| {
                if (fractionalCounts(m.counts)) break true;
            } else false;
            if (!fractional) return d.fail(error.ExecError, 0, "PROC FREQ EXACT: invalid stratified reference distribution", .{});
            try warnFractional(d, req.exact.families, &warnings.fractional);
            continue;
        };
        switch (result) {
            .common_odds => |r| {
                tables.common = r;
            },
            // SAS families.sas: with a fixed extreme sum the conditioned
            // reference set has only one outcome; Zelen is not displayed.
            .zelen => |r| if (r.tables > 1) {
                tables.zelen = r;
            },
            .exhausted => {
                try d.report(.warning, 0, "PROC FREQ EXACT: stratified resource limit reached", .{});
                try renderers.testResult(a, out, title(f), .exhausted, req.exact);
            },
        }
    }
    return tables;
}

const Harness = struct {
    a: A,
    lib: @import("../exec.zig").Library,
    fn init(a: A, counts: []const f64, cols: usize) !Harness {
        const ds = try a.create(@import("../dataset.zig").Dataset);
        ds.* = @import("../dataset.zig").Dataset.init(a, "d");
        for ([_][]const u8{ "r", "c", "w" }) |name| _ = try ds.addColumn(name, .num);
        for (counts, 0..) |count, i| try ds.appendRow(&.{ .{ .num = @floatFromInt(i / cols + 1) }, .{ .num = @floatFromInt(i % cols + 1) }, .{ .num = count } });
        var lib = @import("../exec.zig").Library.init(a);
        try lib.put("d", ds);
        return .{ .a = a, .lib = lib };
    }
    fn run(self: *Harness, source: []const u8, d: *diag.Diagnostics) ![]const u8 {
        var out: Out = .empty;
        const tokens = try @import("../lexer.zig").tokenize(self.a, source, d);
        try @import("freq.zig").runFreq(.{ .arena = self.a, .lib = &self.lib, .diags = d }, &out, tokens);
        return out.items;
    }
};

test "STAT-FREQ-013 public JT ordering scores tails and captured inapplicability" {
    // S154 physical pp.3214-3216: row order determines the alternative;
    // score spacing does not enter J. The 60 labeled allocations enumerated
    // in freq_stratified_exact.zig give J=10, E(J)=5.5, Var(J)=201/40.
    // Integrating the standard normal density gives p1=.0223509477452600.
    // Exact tails are 3/60 one-sided, 3/60 point, and 4/60 two-sided.
    // Reversing rows changes J to 1 and Z's sign but preserves these tails.
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const check = struct {
        fn tokens(expected: []const u8, actual: []const u8) !void {
            var want = std.mem.tokenizeAny(u8, expected, " \t\r\n");
            var got = std.mem.tokenizeAny(u8, actual, " \t\r\n");
            while (want.next()) |word| try std.testing.expectEqualStrings(word, got.next() orelse return error.TestExpectedEqual);
            try std.testing.expect(got.next() == null);
        }
    }.tokens;
    var h = try Harness.init(a, &.{}, 3);
    const ds = h.lib.sets.items[0];
    for ([_]f64{ 1, 0, 0, 2, 0, 0, 0, 2, 1 }, 0..) |count, i|
        try ds.appendRow(&.{ .{ .num = @floatFromInt(30 - 10 * (i / 3)) }, .{ .num = @floatFromInt(10 + 10 * (i % 3)) }, .{ .num = count } });
    for ([_][]const u8{ "data", "internal" }) |order| {
        for ([_][]const u8{ "table", "rank", "ridit", "modridit" }) |scores| {
            var d = diag.Diagnostics.init(a);
            const source = try std.fmt.allocPrint(a, "proc freq data=d order={s}; weight w / zeros; tables r*c / jt noprint scores={s}; exact jt / point; run;", .{ order, scores });
            const out = try h.run(source, &d);
            try std.testing.expectEqual(@as(usize, 0), d.list.items.len);
            const start = std.mem.indexOf(u8, out, "Jonckheere-Terpstra Test") orelse return error.TestExpectedEqual;
            const expected = if (std.mem.eql(u8, order, "data"))
                "Jonckheere-Terpstra Test ------------------------------------- Statistic (JT) 10.0000 Z 2.0074 Asymptotic Test One-sided Pr > Z 0.0224 Two-sided Pr > |Z| 0.0447 " ++
                    "Exact Test One-sided Pr >= JT 0.0500 Point Pr = JT 0.0500 Two-sided Pr >= |JT - Mean| 0.0667 Sample Size = 6"
            else
                "Jonckheere-Terpstra Test ------------------------------------- Statistic (JT) 1.0000 Z -2.0074 Asymptotic Test One-sided Pr < Z 0.0224 Two-sided Pr > |Z| 0.0447 " ++
                    "Exact Test One-sided Pr <= JT 0.0500 Point Pr = JT 0.0500 Two-sided Pr >= |JT - Mean| 0.0667 Sample Size = 6";
            try check(expected, out[start..]);
        }
    }
    var central = try Harness.init(a, &.{ 1, 1, 1, 1 }, 2);
    var d = diag.Diagnostics.init(a);
    const out = try central.run("proc freq data=d; weight w; tables r*c / jt noprint; run;", &d);
    const start = std.mem.indexOf(u8, out, "Jonckheere-Terpstra Test") orelse return error.TestExpectedEqual;
    try check("Jonckheere-Terpstra Test ------------------------------------- Statistic 2.0000 Z 0.0000 One-sided Pr < Z 0.5000 Two-sided Pr > |Z| 1.0000 Sample Size = 4", out[start..]);
    try std.testing.expectEqual(@as(usize, 0), d.list.items.len);

    // Negative WEIGHT counts exclude inference (S154 physical pp.3157-3158).
    // Exercise the real captured reporter, with no aborting child process.
    var negative = try Harness.init(a, &.{ 1, -1, 1, 1 }, 2);
    var notes = diag.Diagnostics.init(a);
    const suppressed = try negative.run("proc freq data=d; weight w; tables r*c / jt noprint; run;", &notes);
    try std.testing.expect(std.mem.indexOf(u8, suppressed, "Jonckheere-Terpstra Test") == null);
    var found = false;
    for (notes.list.items) |note| {
        if (std.mem.indexOf(u8, note.message, "negative weights") != null) {
            try std.testing.expectEqual(diag.Severity.note, note.severity);
            found = true;
        }
    }
    try std.testing.expect(found);
    try std.testing.expectEqual(@as(u8, 0), diag.exitCode(false, notes.hasErrors() or notes.warning_status));
}

test "STAT-FREQ-004 exact comparison tables retain every field and listing order" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var h = try Harness.init(a, &.{ 11, 4, 2, 6 }, 2);
    var d = diag.Diagnostics.init(a);
    const out = try h.run("proc freq data=d; weight w; tables r*c / chisq relrisk noprint; exact pchi or; run;", &d);
    try std.testing.expect(!d.hasErrors());
    const chi = std.mem.indexOf(u8, out, "Pearson Chi-Square Test").?;
    const fisher = std.mem.indexOf(u8, out, "Fisher's Exact Test").?;
    const risks = std.mem.indexOf(u8, out, "Odds Ratio and Relative Risks").?;
    const odds = std.mem.indexOf(u8, out, "\nOdds Ratio\n").?;
    const sample = std.mem.indexOf(u8, out, "Sample Size = 23").?;
    try std.testing.expect(chi < fisher and fisher < risks and risks < odds and odds < sample);
    try std.testing.expectEqual(@as(usize, 1), std.mem.count(u8, out, "Fisher's Exact Test"));
    try std.testing.expect(std.mem.indexOf(u8, out, "(Asymptotic) Chi-Square may not be a valid test.") != null);
    const check = struct {
        fn tokens(expected: []const u8, actual: []const u8) !void {
            var want = std.mem.tokenizeAny(u8, expected, " \t\r\n");
            var got = std.mem.tokenizeAny(u8, actual, " \t\r\n");
            while (want.next()) |word| try std.testing.expectEqualStrings(word, got.next() orelse return error.TestExpectedEqual);
            try std.testing.expect(got.next() == null);
        }
    }.tokens;
    try check("Pearson Chi-Square Test ---------------------------------- " ++
        "Chi-Square 4.9597 DF 1 Asymptotic Pr > ChiSq 0.0259 Exact Pr >= ChiSq 0.0393", out[chi..fisher]);
    try check("Odds Ratio ----------------------------------- Odds Ratio 8.2500 " ++
        "Asymptotic Conf Limits 95% Lower Conf Limit 1.1535 95% Upper Conf Limit 59.0029 " ++
        "Exact Conf Limits 95% Lower Conf Limit 0.8677 95% Upper Conf Limit 105.5488", out[odds..sample]);
}

test "public Monte Carlo MAXTIME retains raw Fisher mass, missing tail rows and requested sample metadata" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const lex = @import("../lexer.zig");
    const Value = @import("../value.zig").Value;
    const Case = struct {
        capture: []const u8,
        family: []const u8,
        counts: []const f64,
        first_tail: []const u8,
        rows: usize,
        missing_rows: []const usize,
    };
    const counts = &[_]f64{ 3, 1, 0, 0, 2, 2 };
    const cases = [_]Case{
        .{ .capture = "FishersExactMC=sim FishersExact=raw", .family = "fisher", .counts = counts, .first_tail = "MCP_FISH", .rows = 6, .missing_rows = &.{ 0, 1, 2 } },
        .{ .capture = "TrendTestMC=sim", .family = "trend", .counts = counts, .first_tail = "MCPL_TREND", .rows = 12, .missing_rows = &.{ 1, 2, 3, 6, 7, 8 } },
        .{ .capture = "SymmetryMC=sim", .family = "symmetry", .counts = &.{ 2, 1, 0, 1, 2, 3, 1, 0, 3 }, .first_tail = "Pr >= ChiSq", .rows = 1, .missing_rows = &.{} },
    };
    for (cases) |case| {
        var h = try Harness.init(a, case.counts, 3);
        var d = diag.Diagnostics.init(a);
        var capture: @import("../ods.zig").Capture = .{};
        try capture.parse(a, &d, try lex.tokenize(a, try std.fmt.allocPrint(a, "ods output {s};", .{case.capture}), &d));
        var listing: Out = .empty;
        const tokens = try lex.tokenize(a, try std.fmt.allocPrint(a, "proc freq data=d; weight w / zeros; tables r*c; exact {s} / mc n=20000000 seed=713 maxtime=.000001; run;", .{case.family}), &d);
        try @import("freq.zig").runFreq(.{ .arena = a, .lib = &h.lib, .diags = &d, .capture = &capture }, &listing, tokens);
        try capture.finish(&h.lib, &d);
        const sim = h.lib.find("sim") orelse return error.TestExpectedEqual;
        try t.expectEqual(@as(usize, case.rows), sim.rowCount());
        if (case.rows == 1) {
            const row = sim.row(0);
            try t.expectEqualStrings(case.first_tail, row[1].str);
            for (row[2..5]) |v| {
                try t.expect(v.isMissing());
                try t.expectEqual(@as(u8, '.'), Value.missingChar(v.num));
            }
            try t.expectEqual(@as(f64, 20_000_000), row[5].num);
            try t.expectEqual(@as(f64, 713), row[6].num);
        } else {
            try t.expectEqualStrings(case.first_tail, sim.row(case.missing_rows[0])[1].str);
            for (case.missing_rows) |i| {
                try t.expectEqualStrings(".", sim.row(i)[3].str);
                const v = sim.row(i)[4];
                try t.expect(v.isMissing());
                try t.expectEqual(@as(u8, '.'), Value.missingChar(v.num));
            }
            try t.expectEqual(@as(f64, 20_000_000), sim.row(sim.rowCount() - 2)[4].num);
            try t.expectEqual(@as(f64, 713), sim.row(sim.rowCount() - 1)[4].num);
        }
        if (std.mem.eql(u8, case.family, "fisher")) {
            const raw = h.lib.find("raw") orelse return error.TestExpectedEqual;
            try t.expectEqualStrings("P_TABLE", raw.row(0)[1].str);
            try t.expectApproxEqAbs(@as(f64, 3.0 / 70.0), raw.row(0)[4].num, 1e-13);
        }
        var notes: usize = 0;
        for (d.list.items) |message| {
            if (std.mem.indexOf(u8, message.message, "exceeded MAXTIME") != null) {
                try t.expectEqual(diag.Severity.note, message.severity);
                notes += 1;
            }
        }
        try t.expectEqual(@as(usize, 1), notes);
        try t.expect(!d.hasErrors());
    }
}

test "public EXACT Fisher includes tied mass and replaces automatic Fisher once" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var h = try Harness.init(a, &.{ 1, 9, 11, 3 }, 2);
    var d = diag.Diagnostics.init(a);
    const out = try h.run("proc freq data=d; weight w; tables r*c / noprint; exact fisher / point midp; run;", &d);
    try std.testing.expect(!d.hasErrors());
    try std.testing.expectEqual(@as(usize, 1), std.mem.count(u8, out, "Fisher's Exact Test"));
    for ([_][]const u8{ "Chi-Square", "0.0013", "0.0027", "0.0028", "0.0014" }) |value| try std.testing.expect(std.mem.indexOf(u8, out, value) != null);
    const mc = try h.run("proc freq data=d; weight w; tables r*c / fisher noprint; exact fisher / n=100 seed=17; run;", &d);
    try std.testing.expect(std.mem.indexOf(u8, mc, "Monte Carlo") == null);
    try std.testing.expect(std.mem.indexOf(u8, mc, "0.0028") != null);
}

test "public one-way exact likelihood ratio orders the two neighbors of a noncentral null" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var h = try Harness.init(a, &.{ 25_001, 24_999 }, 1);
    var d = diag.Diagnostics.init(a);
    const out = try h.run("proc freq data=d; weight w; tables r / testp=(.5000000000001 .4999999999999) noprint; exact lrchi / point pformat=16.12; run;", &d);
    try std.testing.expect(!d.hasErrors());
    // A 70-digit calculation places only X=25,000 strictly inside.
    // The LR point is the mass of X=25,001 alone.
    for ([_][]const u8{ "0.996431769609", "0.003568087668" }) |value|
        try std.testing.expect(std.mem.indexOf(u8, out, value) != null);
}

test "binomial hypothesis tail calculations respect the deadline after computing limits" {
    const exact = @import("freq_exact.zig");
    const Request = @import("freq_risk_parse.zig").Request;
    const Timer = struct {
        polls: usize = 0,
        limit: usize = std.math.maxInt(usize),
        fn stopped(raw: ?*const anyopaque) bool {
            const self: *@This() = @ptrCast(@alignCast(@constCast(raw.?)));
            self.polls += 1;
            return self.polls > self.limit;
        }
    };
    var timer = Timer{};
    const config_with_clock = exec.Config{ .budget = .{ .context = &timer, .expired = Timer.stopped } };
    const ci = try exact.binomialOneSidedLimits(8, 8, config_with_clock.alpha, .{ .context = &timer, .expired = Timer.stopped });
    try std.testing.expect(ci == .complete);
    const limit_polls = timer.polls;
    for ([_]Request{
        .{ .family = .binomial, .noninf = true },
        .{ .family = .binomial, .sup = true },
        .{ .family = .binomial, .equiv = true },
    }) |request| {
        // Allow the first equivalence tail to complete, then stop the second.
        timer = .{ .limit = limit_polls + @intFromBool(request.equiv) };
        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena.deinit();
        var out: Out = .empty;
        try std.testing.expect((try binomialHypotheses(arena.allocator(), &out, request, 8, 8, config_with_clock)) == null);
        try std.testing.expect(std.mem.indexOf(u8, out.items, "resource limit") != null);
        try std.testing.expect(std.mem.indexOf(u8, out.items, " Analysis") == null);
    }
}

test "exact binomial labels its smaller inclusive tail and resolves equal tails to the right" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var d = diag.Diagnostics.init(a);
    // SAS 9.4M9 exact_binomial.sas: four of eight at P=.5 gives .6367
    // on both sides. A null mean need not give equal tails away from P=.5.
    const Case = struct { counts: [2]f64, p: []const u8, label: []const u8, value: []const u8 };
    for ([_]Case{
        .{ .counts = .{ 4, 4 }, .p = ".5", .label = "One-sided Pr >=  P", .value = "0.6367" },
        .{ .counts = .{ 1, 3 }, .p = ".25", .label = "One-sided Pr >=  P", .value = "0.6836" },
        .{ .counts = .{ 3, 1 }, .p = ".75", .label = "One-sided Pr <=  P", .value = "0.6836" },
    }) |c| {
        var h = try Harness.init(a, &c.counts, 1);
        const source = try std.fmt.allocPrint(a, "proc freq data=d; weight w; tables r / binomial(p={s}); exact binomial; run;", .{c.p});
        const out = try h.run(source, &d);
        const pos = std.mem.indexOf(u8, out, c.label) orelse return error.TestExpectedEqual;
        const value = std.mem.sliceTo(out[pos + c.label.len ..], '\n');
        try std.testing.expectEqualStrings(c.value, std.mem.trim(u8, value, " "));
    }
    try std.testing.expect(!d.hasErrors());
}

test "directional exact tests retain the sign of the statistic when inclusive tails coincide" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // SAS/STAT FREQ, Definition of p-Values, p. 232. Draw one of three
    // scores with equal probability. The middle score has both tails 2/3,
    // but can lie above or below its null expectation.
    for ([_][3]f64{ .{ 1, 5, 6 }, .{ 1, 2, 9 } }, [_]bool{ true, false }) |scores, above| {
        var h = try Harness.init(a, &.{}, 3);
        const ds = h.lib.sets.items[0];
        for ([_]f64{ 0, 1, 0, 1, 0, 1 }, 0..) |count, i| {
            try ds.appendRow(&.{ .{ .num = @floatFromInt(i / 3 + 1) }, .{ .num = scores[i % 3] }, .{ .num = count } });
        }
        var d = diag.Diagnostics.init(a);
        const out = try h.run("proc freq data=d; weight w / zeros; tables r*c / scores=table noprint; exact pcorr trend / point; run;", &d);
        try std.testing.expect(!d.hasErrors());
        // The exact rows are inside the test tables, named by the statistic.
        for ([_][]const u8{ "Cochran-Armitage Trend Test", "Pearson Correlation Coefficient" }, [_][]const u8{ "Z", "r" }, [_]bool{ above, !above }) |title_text, symbol, right| {
            const table = std.mem.indexOf(u8, out, title_text) orelse return error.TestExpectedEqual;
            const label = try std.fmt.allocPrint(a, "One-sided Pr {s}=  {s}", .{ if (right) ">" else "<", symbol });
            const offset = std.mem.indexOfPos(u8, out, table, label) orelse return error.TestExpectedEqual;
            const value = std.mem.sliceTo(out[offset + label.len ..], '\n');
            try std.testing.expectEqualStrings("0.6667", std.mem.trim(u8, value, " "));
        }
    }
}

test "public rank exact tests preserve distinct integer effects on wide tied margins" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var h = try Harness.init(a, &.{ 0, 2, 0, 1_000_000_000, 999_999_998, 1_000_000_001 }, 3);
    var d = diag.Diagnostics.init(a);
    const out = try h.run("proc freq data=d; weight w / zeros; tables r*c / noprint; exact jt kentb stutc smdcr smdrc scorr / point pformat=16.12; run;", &d);
    try std.testing.expect(!d.hasErrors());
    // The six allocations of the two observations have weights C(c_j,2)
    // or c_i*c_j. The observed concordance surplus is 2. Placing one in
    // each outside column gives 1, strictly inside the two-sided tail.
    for ([_][]const u8{ "0.444444444074", "0.111111110963", "0.777777777630" }) |value|
        try std.testing.expectEqual(@as(usize, 6), std.mem.count(u8, out, value));
}

test "public exact trend compares integral table scores independently of their shared offset" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var h = try Harness.init(a, &.{}, 2);
    const ds = h.lib.sets.items[0];
    ds.setFormat("r", "best32.");
    ds.setFormat("c", "best32.");
    const rows = [_]f64{ 1e15 + 1, 1e15 + 4, 1e15 + 9 };
    const cols = [_]f64{ -1e14 + 1, -1e14 + 5 };
    const counts = [_]f64{ 1, 5, 3, 2, 2, 4 };
    for (counts, 0..) |v, k| try ds.appendRow(&.{ .{ .num = rows[k / 2] }, .{ .num = cols[k % 2] }, .{ .num = v } });
    var d = diag.Diagnostics.init(a);
    const out = try h.run("proc freq data=d; weight w; tables r*c / scores=table noprint; exact trend / point pformat=16.12; run;", &d);
    try std.testing.expect(!d.hasErrors());
    // M9 score-table-m9.sas, SCORECASE 2-3. Exhaustive labeled allocations
    // of six successes among seventeen row slots give the same three tails.
    for ([_][]const u8{ "0.385180995475", "0.072721396251", "0.770846800259" }) |value|
        try std.testing.expect(std.mem.indexOf(u8, out, value) != null);
}

test "public exact score warnings preserve the ordinary tests and missing tail rows" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var h = try Harness.init(a, &.{}, 2);
    const ds = h.lib.sets.items[0];
    const rows = [_]f64{ 0, 1e-9, 1 };
    const counts = [_]f64{ 1, 5, 3, 2, 2, 4 };
    for (counts, 0..) |v, k| try ds.appendRow(&.{ .{ .num = rows[k / 2] }, .{ .num = @floatFromInt(k % 2 + 1) }, .{ .num = v } });
    var d = diag.Diagnostics.init(a);
    const out = try h.run("proc freq data=d; weight w; tables r*c / scores=table noprint; exact pcorr mhchi trend / point; run;", &d);
    try std.testing.expect(!d.hasErrors());
    var warnings: usize = 0;
    for (d.list.items) |message| {
        if (message.severity == .warning and std.mem.indexOf(u8, message.message, "cannot be smaller than 1.05E-08") != null) warnings += 1;
    }
    try std.testing.expectEqual(@as(usize, 3), warnings);
    try std.testing.expect(std.mem.indexOf(u8, out, "Chi-Square") != null);
    try std.testing.expectEqual(@as(usize, 3), std.mem.count(u8, out, "Point Pr = Statistic              .\n"));
    try std.testing.expectEqual(@as(usize, 2), std.mem.count(u8, out, "Two-sided Pr >= |Statistic|       .\n"));
    // M9 score-floor-m9.sas, mclow. The score restriction does not apply
    // to simulation. The correlation and trend consume successive streams.
    const mc = try h.run("proc freq data=d; weight w; tables r*c / scores=table noprint; exact trend pcorr mhchi / mc n=31 seed=71; run;", &d);
    const corr = std.mem.indexOf(u8, mc, "Pearson Correlation Coefficient") orelse return error.TestExpectedEqual;
    const trend = std.mem.indexOf(u8, mc, "Cochran-Armitage Trend Test") orelse return error.TestExpectedEqual;
    try std.testing.expect(corr < trend);
    for ([_][]const u8{ "136544451", "0.6452" }) |v| try std.testing.expect(std.mem.indexOf(u8, mc[corr..trend], v) != null);
    for ([_][]const u8{ "2005373960", "0.6129" }) |v| try std.testing.expect(std.mem.indexOf(u8, mc[trend..], v) != null);
}

test "Monte Carlo listing identifies both trend tails with one sample and seed" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var h = try Harness.init(a, &.{ 1, 2, 0, 2, 1, 4 }, 3);
    var d = diag.Diagnostics.init(a);
    const listing = try h.run("proc freq data=d; tables r*c; weight w / zeros; exact trend / mc n=431 seed=51; run;", &d);
    try std.testing.expect(!d.hasErrors());
    const heading = "Monte Carlo Estimates for the Exact Test";
    try std.testing.expectEqual(@as(usize, 1), std.mem.count(u8, listing, heading));
    const block = listing[std.mem.indexOf(u8, listing, heading).?..];
    const split = std.mem.indexOf(u8, block, "Two-sided Pr >= |Z|") orelse return error.TestExpectedEqual;
    // M9's fixed stream yielded 113 one-sided vs 194 two-sided hits in 431 draws.
    for ([_][]const u8{ "One-sided Pr <=  Z", "0.2622", "0.2075", "0.3168" }) |v|
        try std.testing.expect(std.mem.indexOf(u8, block[0..split], v) != null);
    for ([_][]const u8{ "0.4501", "0.3883", "0.5119" }) |v|
        try std.testing.expect(std.mem.indexOf(u8, block[split..], v) != null);
    try std.testing.expectEqual(@as(usize, 1), std.mem.count(u8, block, "Number of Samples"));
    try std.testing.expectEqual(@as(usize, 1), std.mem.count(u8, block, "Initial Seed"));
}

test "Monte Carlo agreement listing includes one seed beside the two probability rows" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var h = try Harness.init(a, &.{ 2, 1, 0, 1, 2, 3, 1, 0, 3 }, 3);
    var d = diag.Diagnostics.init(a);
    const listing = try h.run("proc freq data=d; tables r*c; weight w / zeros; exact wtkappa / mc n=431 seed=51; run;", &d);
    try std.testing.expect(!d.hasErrors());
    const at = std.mem.indexOf(u8, listing, "Monte Carlo Exact Weighted Kappa Test") orelse return error.TestExpectedEqual;
    const block = listing[at..];
    const right = std.mem.indexOf(u8, block, "Pr >=  K") orelse return error.TestExpectedEqual;
    const both = std.mem.indexOf(u8, block, "Pr >= |K|") orelse return error.TestExpectedEqual;
    for ([_][]const u8{ "0.0766", "0.0435", "0.1096", "431", "624296548" }) |v|
        try std.testing.expect(std.mem.indexOf(u8, block[right..both], v) != null);
    for ([_][]const u8{ "0.0951", "0.0587", "0.1316" }) |v|
        try std.testing.expect(std.mem.indexOf(u8, block[both..], v) != null);
    try std.testing.expectEqual(@as(usize, 1), std.mem.count(u8, block, "624296548"));
}

test "public exact McNemar uses the specified odds for rare discordant pairs" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var h = try Harness.init(a, &.{ 1, 0, 999_998, 1 }, 2);
    var d = diag.Diagnostics.init(a);
    const listing = try h.run("proc freq data=d; weight w / zeros; tables r*c / agree(mnullratio=.000001) noprint; exact mcnem / point midp pformat=16.12; run;", &d);
    try std.testing.expect(!d.hasErrors());
    for ([_][]const u8{ "0.632120374890", "0.367880360871", "0.448180194455" }) |value|
        try std.testing.expect(std.mem.indexOf(u8, listing, value) != null);
}

test "public Bowker probabilities keep the binomial split mass near the center of wide pairs" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var h = try Harness.init(a, &.{ 1, 30_001, 1, 29_999, 1, 0, 0, 0, 1 }, 3);
    var d = diag.Diagnostics.init(a);
    const out = try h.run("proc freq data=d; weight w / zeros; tables r*c / noprint; exact symmetry / point pformat=18.14; run;", &d);
    try std.testing.expect(!d.hasErrors());
    // The size-one pair contributes 1 for either split. The other pair has
    // POINT = 2*C(60000,30001)/2^60000 and upper tail 1-C(60000,30000)/2^60000.
    for ([_][]const u8{ "0.99674266349291", "0.00651445586565" }) |v|
        try std.testing.expect(std.mem.indexOf(u8, out, v) != null);
}

test "public Fisher on a sparse wide table distinguishes unequal point probabilities" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var h = try Harness.init(a, &.{ 2, 0, 0, 999_999_998, 1_000_000_002, 3 }, 3);
    var d = diag.Diagnostics.init(a);
    const out = try h.run("proc freq data=d; weight w / zeros; tables r*c / noprint; exact fisher / point midp pformat=16.10; run;", &d);
    try std.testing.expect(!d.hasErrors());
    for ([_][]const u8{ "0.2499999986", "0.2500000016", "0.1250000023" }) |value|
        try std.testing.expect(std.mem.indexOf(u8, out, value) != null);
}

test "explicit 2x2 Fisher stops under MAXTIME without an automatic support scan" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // 20,000,001 possible tables. The public chi-square path must not perform its
    // own Fisher scan before the deadline-controlled explicit request can run.
    var h = try Harness.init(a, &.{ 10_000_000, 10_000_000, 10_000_000, 10_000_000 }, 2);
    var d = diag.Diagnostics.init(a);
    const stopped = try h.run("proc freq data=d; weight w; tables r*c / chisq noprint; exact fisher / maxtime=1e-20; run;", &d);
    try std.testing.expect(!d.hasErrors());
    try std.testing.expect(std.mem.indexOf(u8, stopped, "Chi-Square") != null);
    try std.testing.expect(std.mem.indexOf(u8, stopped, "resource limit") != null);
    try std.testing.expect(std.mem.indexOf(u8, stopped, "Table Probability") == null);
}

test "a FREQ procedure continues its Monte Carlo stream through BY groups, strata and TABLES statements" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const Dataset = @import("../dataset.zig").Dataset;
    const data = try a.create(Dataset);
    data.* = Dataset.init(a, "d");
    for ([_][]const u8{ "g", "r", "c", "w" }) |name| _ = try data.addColumn(name, .num);
    const matrices = [_][6]u32{ .{ 3, 1, 0, 0, 2, 2 }, .{ 1, 2, 0, 0, 1, 3 }, .{ 1, 0, 2, 2, 2, 0 } };
    for (matrices, 0..) |m, g| for (m, 0..) |w, i| {
        try data.appendRow(&.{ .{ .num = @floatFromInt(g + 1) }, .{ .num = @floatFromInt(i / 3 + 1) }, .{ .num = @floatFromInt(i % 3 + 1) }, .{ .num = @floatFromInt(w) } });
    };
    var h = Harness{ .a = a, .lib = @import("../exec.zig").Library.init(a) };
    try h.lib.put(data.name, data);
    var d = diag.Diagnostics.init(a);
    for ([_][]const u8{ "by g;tables r*c / fisher;", "tables g*r*c / fisher;" }) |tables| {
        const source = try std.fmt.allocPrint(a, "proc freq data=d;{s}weight w / zeros;exact fisher / mc n=193 seed=71;run;", .{tables});
        const listing = try h.run(source, &d);
        // M9 and independent forward permutations agree on 43, 44 and 60 hits.
        for ([_][]const u8{ "0.2228", "0.2280", "0.3109", "939616378", "186465444" }) |expected| try std.testing.expect(std.mem.indexOf(u8, listing, expected) != null);
    }
    const separate = try h.run("proc freq data=d(where=(g=1));tables r*c / fisher;tables r*c / fisher;weight w / zeros;exact fisher / mc n=193 seed=71;run;", &d);
    for ([_][]const u8{ "0.2228", "0.2539", "939616378" }) |expected| try std.testing.expect(std.mem.indexOf(u8, separate, expected) != null);
    try std.testing.expect(!d.hasErrors());
}

test "public EXACT MC seed is repeatable and budget exhaustion emits no partial estimate" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var h = try Harness.init(a, &.{ 0, 1, 2, 2, 1, 0 }, 3);
    var d = diag.Diagnostics.init(a);
    const source = "proc freq data=d; weight w / zeros; tables r*c / noprint; exact fisher pcorr / n=2000 seed=17 alpha=.05; run;";
    const first = try h.run(source, &d);
    const second = try h.run(source, &d);
    try std.testing.expectEqualStrings(first, second);
    try std.testing.expect(std.mem.indexOf(u8, first, "Monte Carlo") != null);
    try std.testing.expect(std.mem.indexOf(u8, first, "95% Lower Conf Limit") != null);
    const stopped = try h.run("proc freq data=d; weight w / zeros; tables r*c / noprint; exact fisher / maxtime=1e-20; run;", &d);
    try std.testing.expect(std.mem.indexOf(u8, stopped, "resource limit") != null);
    try std.testing.expect(std.mem.indexOf(u8, stopped, "Table Probability") == null);
}

test "public EXACT families honor single versus multiple TABLES selection and captured errors" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var h = try Harness.init(a, &.{ 3, 0, 1, 0, 2, 1, 1, 0, 2 }, 3);
    var d = diag.Diagnostics.init(a);
    const out = try h.run("proc freq data=d; weight w / zeros; tables r*c / noprint; exact chisq measures kentb stutc smdcr smdrc jt agree symmetry / point; run;", &d);
    try std.testing.expect(!d.hasErrors());
    for ([_][]const u8{ "0.1010", "0.2229", "0.3295", "0.1648", "0.0905", "0.0267", "0.1200", "Symmetry Test" }) |value| try std.testing.expect(std.mem.indexOf(u8, out, value) != null);
    const multiple = try h.run("proc freq data=d; weight w; tables r*c / noprint; tables r*c / chisq noprint; exact fisher; run;", &d);
    try std.testing.expectEqual(@as(usize, 1), std.mem.count(u8, multiple, "Fisher's Exact Test"));
    for ([_][]const u8{ "proc freq data=d; exact fisher; run;", "proc freq data=d; tables r*c; exact fisher; exact fisher; run;", "proc freq data=d; tables r*c; exact fisher / n=0; run;" }) |source| {
        var errors = diag.Diagnostics.init(a);
        try std.testing.expectError(error.ParseError, h.run(source, &errors));
        try std.testing.expect(errors.hasErrors());
    }
}

test "public exact binomial retains the central and sparse wide-frequency tails" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var diagnostics = diag.Diagnostics.init(a);
    var balanced = try Harness.init(a, &.{ 1_000_000_000, 1_000_000_000 }, 1);
    const center = try balanced.run("proc freq data=d;weight w;tables r /binomial(p=.5);exact binomial /point midp pformat=12.8;run;", &diagnostics);
    for ([_][]const u8{ "0.50000892", "0.00001784", "0.50000000" }) |v| try std.testing.expect(std.mem.indexOf(u8, center, v) != null);
    var sparse = try Harness.init(a, &.{ 1, 1_999_999_999 }, 1);
    const rare = try sparse.run("proc freq data=d;weight w;tables r /binomial(p=5E-10);exact binomial /point midp pformat=12.8;run;", &diagnostics);
    for ([_][]const u8{ "0.63212056", "0.36787944", "0.44818084" }) |v| try std.testing.expect(std.mem.indexOf(u8, rare, v) != null);
    try std.testing.expect(!diagnostics.hasErrors());
}

test "public EXACT one-way binomial and multinomial use distinct tails" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var h = try Harness.init(a, &.{ 2, 8 }, 1);
    var d = diag.Diagnostics.init(a);
    const out = try h.run("proc freq data=d; weight w; tables r / binomial(p=.3) noprint; exact binomial / point midp; run;", &d);
    for ([_][]const u8{ "0.0252", "0.5561", "0.3828", "0.2335", "0.2660", "0.7656", "Two-sided = 2 * One-sided" }) |value| try std.testing.expect(std.mem.indexOf(u8, out, value) != null);
    const gof = try h.run("proc freq data=d; weight w; tables r / testp=(.3 .7) noprint; exact pchi lrchi / point midp; run;", &d);
    for ([_][]const u8{ "0.7332", "0.4336", "0.5164", "0.5331", "0.4163" }) |value| try std.testing.expect(std.mem.indexOf(u8, gof, value) != null);
    const hypotheses = try h.run("proc freq data=d; weight w; tables r / binomial(p=.3 noninf sup equiv margin=.1) noprint; exact binomial / point midp; run;", &d);
    for ([_][]const u8{ "0.6242", "0.1673", "0.9536", "0.0368", "0.5069", "90% Lower Conf Limit" }) |value| try std.testing.expect(std.mem.indexOf(u8, hypotheses, value) != null);
    // SAS high-alpha.sas also verifies compatibility with the landed risk
    // behavior: exact NI limits remain ordered even at negative nominal CL.
    const high = try h.run("proc freq data=d; weight w; tables r / binomial(p=.3 noninf margin=.1) alpha=.6 noprint; exact binomial; run;", &d);
    for ([_][]const u8{ "0.1921", "0.2255", "-20% Lower Conf Limit", "0.6242" }) |value| try std.testing.expect(std.mem.indexOf(u8, high, value) != null);
    try std.testing.expect(!d.hasErrors());
}

test "public EXACT zero margins retain agreement and fractional frequencies retain asymptotic statistics" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var h = try Harness.init(a, &.{ 0, 0, 1, 2 }, 2);
    var d = diag.Diagnostics.init(a);
    const out = try h.run("proc freq data=d; weight w / zeros; tables r*c / noprint; exact fisher chisq measures agree; run;", &d);
    try std.testing.expect(!d.hasErrors());
    try std.testing.expect(std.mem.indexOf(u8, out, "Fisher's Exact Test") == null);
    try std.testing.expect(std.mem.indexOf(u8, out, "McNemar's Test") != null);
    const weighted = try h.run("proc freq data=d; weight w / zeros; tables r*c / noprint; exact wtkappa; run;", &d);
    // SAS 9.4 M9 lists no exact test for EXACT WTKAPPA alone on a 2x2 table.
    try std.testing.expect(std.mem.indexOf(u8, weighted, "Kappa Statistics") != null);
    try std.testing.expect(std.mem.indexOf(u8, weighted, "Pr >= Statistic") == null);
    try std.testing.expect(std.mem.indexOf(u8, weighted, "Weighted Kappa Coefficient") == null);
    var fractional = try Harness.init(a, &.{ 1.4, 2, 3, 1.6 }, 2);
    var warnings = diag.Diagnostics.init(a);
    const listing = try fractional.run("proc freq data=d; weight w / zeros; tables r*c; exact fisher; run;", &warnings);
    try std.testing.expectEqual(@as(usize, 1), warnings.list.items.len);
    try std.testing.expectEqual(diag.Severity.warning, warnings.list.items[0].severity);
    try std.testing.expectEqualStrings("Fisher's exact test cannot be computed when there are noninteger frequencies.", warnings.list.items[0].message);
    for ([_][]const u8{ "Frequency", "1.4", "1.6", "0.4565", "0.4992", "Sample Size = 8" }) |value|
        try std.testing.expect(std.mem.indexOf(u8, listing, value) != null);
    try std.testing.expect(std.mem.indexOf(u8, listing, "Fisher's Exact Test") == null);
}

test "public EXACT stratified COMOR and EQOR retain conditioning and missing control policy" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const ds = try a.create(@import("../dataset.zig").Dataset);
    ds.* = @import("../dataset.zig").Dataset.init(a, "d");
    for ([_][]const u8{ "g", "r", "c", "w" }) |name| _ = try ds.addColumn(name, .num);
    for ([_]f64{ 2, 0, 0, 2, 0, 2, 2, 0 }, 0..) |count, i| try ds.appendRow(&.{ .{ .num = @floatFromInt(i / 4 + 1) }, .{ .num = @floatFromInt(i / 2 % 2 + 1) }, .{ .num = @floatFromInt(i % 2 + 1) }, .{ .num = count } });
    try ds.appendRow(&.{ @import("../value.zig").Value.missing, .{ .num = 1 }, .{ .num = 1 }, .{ .num = 100 } });
    var lib = @import("../exec.zig").Library.init(a);
    try lib.put("d", ds);
    var h = Harness{ .a = a, .lib = lib };
    var d = diag.Diagnostics.init(a);
    const out = try h.run("proc freq data=d; weight w / zeros; tables g*r*c / noprint; exact comor eqor / point midp; run;", &d);
    for ([_][]const u8{ "Common Odds Ratio", "Zelen's Exact Test", "0.5000", "0.7500", "0.1111" }) |value| try std.testing.expect(std.mem.indexOf(u8, out, value) != null);
    try std.testing.expect(!d.hasErrors());
    try ds.appendRow(&.{ .{ .num = 1 }, .{ .num = 3 }, .{ .num = 3 }, .{ .num = 1 } });
    const larger = try h.run("proc freq data=d; weight w / zeros; tables g*r*c / noprint; exact comor eqor; run;", &d);
    try std.testing.expect(!d.hasErrors());
    try std.testing.expect(std.mem.indexOf(u8, larger, "Exact Confidence Limits") == null);
}

test "public COMOR selects the M9 tied tail and the joint overflow recurrence" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const ds = try a.create(@import("../dataset.zig").Dataset);
    ds.* = @import("../dataset.zig").Dataset.init(a, "d");
    for ([_][]const u8{ "g", "r", "c", "w" }) |name| _ = try ds.addColumn(name, .num);
    var lib = @import("../exec.zig").Library.init(a);
    try lib.put("d", ds);
    var h = Harness{ .a = a, .lib = lib };
    const Case = struct { cells: []const f64, tail: []const u8 };
    // M9 CommonOddsRatioTest, archived as center-a and overflow-bound-twopart.
    for ([_]Case{
        .{ .cells = &.{ 7, 12, 1, 1, 1, 15, 0, 5 }, .tail = "0.7170" },
        .{ .cells = &.{ 0, 1, 1, 0, 1, 798, 0, 1, 1, 247, 0, 266, 0, 257, 1, 267 }, .tail = "0.5143" },
    }) |case| {
        ds.rows.clearRetainingCapacity();
        for (case.cells, 0..) |weight, i| try ds.appendRow(&.{
            .{ .num = @floatFromInt(i / 4 + 1) }, .{ .num = @floatFromInt(i / 2 % 2 + 1) },
            .{ .num = @floatFromInt(i % 2 + 1) }, .{ .num = weight },
        });
        var d = diag.Diagnostics.init(a);
        const out = try h.run("proc freq data=d; weight w / zeros; tables g*r*c / noprint; exact comor / point midp; run;", &d);
        var lines = std.mem.splitScalar(u8, out, '\n');
        while (lines.next()) |line| {
            if (std.mem.startsWith(u8, line, "One-sided Pr <= S")) {
                try std.testing.expect(std.mem.endsWith(u8, line, case.tail));
                break;
            }
        } else return error.TestExpectedEqual;
        try std.testing.expect(!d.hasErrors());
    }
}

test "public EXACT interval families and Barnard retain columns methods and probability formats" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var h = try Harness.init(a, &.{ 1, 3, 3, 1 }, 2);
    var d = diag.Diagnostics.init(a);
    // SAS intervals.sas, 0 errors/warnings: all four families are requested
    // together so inherited table options cannot overwrite either exact method.
    const out = try h.run("proc freq data=d; weight w; tables r*c / noprint; exact oddsratio riskdiff(column=both method=score2) relrisk(column=both method=score2) barnard / pformat=8.6; run;", &d);
    for ([_][]const u8{ "0.0016", "4.7229", "-0.9072", "-0.2500", "0.9072", "0.0238", "1.6859", "0.5932", "0.144531", "0.289063" }) |value| try std.testing.expect(std.mem.indexOf(u8, out, value) != null);
    try std.testing.expect(!d.hasErrors());
    const barnard = try h.run("proc freq data=d; weight w; tables r*c / noprint; exact barnard; run;", &d);
    try std.testing.expect(std.mem.indexOf(u8, barnard, "H0: P1 - P2 = 0") != null);
    try std.testing.expect(std.mem.indexOf(u8, barnard, "Column 1 Risk Estimates") == null);
    const fisher = try h.run("proc freq data=d; weight w; tables r*c / noprint; exact fisher / point midp pformat=8.6; run;", &d);
    for ([_][]const u8{ "0.242857", "0.985714", "0.228571", "0.485714", "0.457143", "0.257143" }) |value| try std.testing.expect(std.mem.indexOf(u8, fisher, value) != null);
    const noscore = try h.run("proc freq data=d; weight w; tables r*c / noprint; exact relrisk(method=noscore); run;", &d);
    try std.testing.expect(std.mem.indexOf(u8, noscore, "12.8095") != null);
}

test "public RR SCORE2 preserves the quantified unresolved SAS endpoint discrepancy" {
    // This is a known-difference certificate, NOT an acceptance test claiming
    // SAS parity. The manager explicitly retains the same-ticket RR blocker.
    // rr-score2-precision.sas: SAS upper 42.0396959567221, not the mathematical
    // reciprocal endpoint printed as 42.0395. No tolerance has been widened.
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var h = try Harness.init(a, &.{ 1, 3, 3, 1 }, 2);
    var d = diag.Diagnostics.init(a);
    const out = try h.run("proc freq data=d; weight w; tables r*c / noprint; exact relrisk(column=both method=score2); run;", &d);
    const r = (try exec.run(a, .{ .rows = 2, .cols = 2, .counts = &.{ 1, 3, 3, 1 } }, .relrisk, .{ .options = .{ .relrisk = .{ .column = .both, .method = .score2 } } })).risk_intervals;
    try std.testing.expectApproxEqRel(1 / r.columns[0].?.lower.?, r.columns[1].?.upper.?, 1e-8);
    try std.testing.expect(@abs(r.columns[1].?.upper.? - 42.0396959567221) > 0.00005);
    const displayed = try std.fmt.allocPrint(a, "{d:.4}", .{r.columns[1].?.upper.?});
    try std.testing.expect(std.mem.indexOf(u8, out, displayed) != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "42.0397") == null);
}

test "public CL EXACT requires the statement and does not override its column defaults" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var h = try Harness.init(a, &.{ 1, 3, 3, 1 }, 2);
    var warnings = diag.Diagnostics.init(a);
    const alone = try h.run("proc freq data=d; weight w; tables r*c / riskdiff(cl=exact) oddsratio(cl=exact) relrisk(cl=exact) noprint; run;", &warnings);
    try std.testing.expect(!warnings.hasErrors());
    try std.testing.expectEqual(@as(usize, 3), warnings.list.items.len);
    try std.testing.expect(std.mem.indexOf(u8, alone, "4.7229") == null);
    var d = diag.Diagnostics.init(a);
    const out = try h.run("proc freq data=d; weight w; tables r*c / riskdiff(column=2 cl=exact) relrisk(column=2 cl=exact) oddsratio(cl=exact) noprint; exact riskdiff relrisk oddsratio; run;", &d);
    for ([_][]const u8{ "Column 1 Exact Risk Confidence Limits", "Column 2 Exact Risk Confidence Limits", "Exact (Score)", "Relative Risk (Column 1)", "-0.9363", "-0.3017", "0.0118", "1.7874", "4.7229" }) |value| try std.testing.expect(std.mem.indexOf(u8, out, value) != null);
    try std.testing.expect(std.mem.indexOf(u8, try d.render(), "column 2 relative risk") != null);
    const norisks = try h.run("proc freq data=d; weight w; tables r*c / riskdiff(norisks cl=exact) noprint; exact riskdiff; run;", &d);
    try std.testing.expect(std.mem.indexOf(u8, norisks, "Exact (Score)") != null);
    try std.testing.expect(std.mem.indexOf(u8, norisks, "Column 1 (") != null);
    try std.testing.expect(std.mem.indexOf(u8, norisks, "Column 2 (") == null);
}

test "public BINOMIAL Blaker limits match SAS interior boundaries and fractional omission" {
    // SAS 9.04.01M9P060525, blaker.sas: this TABLES CL option needs no
    // EXACT statement. It is an exact interval, distinct from CP and mid-p.
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var h = try Harness.init(a, &.{ 2, 8 }, 1);
    var d = diag.Diagnostics.init(a);
    const out = try h.run("proc freq data=d; weight w; tables r / binomial(cl=(blaker exact)) noprint; run;", &d);
    for ([_][]const u8{ "Blaker", "0.0368", "0.5556", "Clopper-Pearson", "0.0252", "0.5561" }) |value| try std.testing.expect(std.mem.indexOf(u8, out, value) != null);
    var zero = try Harness.init(a, &.{ 0, 10 }, 1);
    const lower = try zero.run("proc freq data=d; weight w / zeros; tables r / bin(cl=blaker level=1) noprint; run;", &d);
    try std.testing.expect(std.mem.indexOf(u8, lower, "0.2829") != null);
    const upper = try zero.run("proc freq data=d; weight w / zeros; tables r / bin(cl=blaker level='2') noprint; run;", &d);
    try std.testing.expect(std.mem.indexOf(u8, upper, "0.7171") != null);
    var fractional = try Harness.init(a, &.{ 2.5, 7.5 }, 1);
    const omitted = try fractional.run("proc freq data=d; weight w; tables r / bin(cl=blaker) noprint; run;", &d);
    try std.testing.expect(std.mem.indexOf(u8, omitted, "Blaker") == null);
    try std.testing.expect(std.mem.indexOf(u8, try d.render(), "Blaker confidence limits") != null);
    try std.testing.expect(!d.hasErrors());
    for ([_][]const u8{ "riskdiff(cl=blaker)", "or(cl=blaker)", "bin(cl=blaker(correct))" }) |option| {
        var errors = diag.Diagnostics.init(a);
        const source = try std.fmt.allocPrint(a, "proc freq data=d; tables r / {s}; run;", .{option});
        try std.testing.expectError(error.ParseError, h.run(source, &errors));
        try std.testing.expect(errors.hasErrors());
    }
}

test "2x3 Fisher probabilities and seeded simulation agree with all 70 labeled allocations" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const counts = [_]f64{ 3, 1, 0, 0, 2, 2 };
    // Each four-person subset of the eight labeled observations is equally
    // likely. The first two column counts determine the third.
    var multiplicities = [_][4]usize{@splat(0)} ** 4;
    var allocations: usize = 0;
    for (0..256) |mask| {
        const subset: u8 = @intCast(mask);
        if (@popCount(subset) != 4) continue;
        multiplicities[@popCount(subset & 0b111)][@popCount(subset & 0b111000)] += 1;
        allocations += 1;
    }
    const observed = multiplicities[3][1];
    var tied: usize = 0;
    var tail: usize = 0;
    for (multiplicities) |row| for (row) |n| {
        if (n == observed) tied += n;
        if (n <= observed) tail += n;
    };
    try std.testing.expectEqual([4]usize{ 70, 3, 12, 16 }, [4]usize{ allocations, observed, tied, tail });
    const m = tests.CountMatrix{ .rows = 2, .cols = 3, .counts = &counts };
    const denominator: f64 = @floatFromInt(allocations);
    const p = @as(f64, @floatFromInt(tail)) / denominator;
    const fisher = (try exec.run(a, m, .fisher, .{})).fisher;
    try std.testing.expectApproxEqAbs(@as(f64, @floatFromInt(observed)) / denominator, fisher.table_probability, 1e-13);
    try std.testing.expectApproxEqAbs(@as(f64, @floatFromInt(tied)) / denominator, fisher.probabilities.point, 1e-13);
    try std.testing.expectApproxEqAbs(p, fisher.probabilities.two_sided, 1e-13);

    const config_ = exec.Config{ .effective_seed = 713, .options = .{ .mc = true, .samples = 2000, .alpha = 0.05 } };
    const simulation = (try exec.run(a, m, .fisher, config_)).monte_carlo;
    try std.testing.expectEqual(fisher.table_probability, simulation.table_probability.?);
    const estimate = simulation.estimates.complete;
    try std.testing.expectEqual(@as(u64, 2000), estimate.samples);
    try std.testing.expectApproxEqAbs(p, estimate.two_sided.p, 4 * @sqrt(p * (1 - p) / 2000));
    try std.testing.expectEqual(@as(f64, 499.0 / 2000.0), estimate.two_sided.p);
    try std.testing.expect(estimate.two_sided.lower < estimate.two_sided.p and estimate.two_sided.p < estimate.two_sided.upper);
    var h = try Harness.init(a, &counts, 3);
    var d = diag.Diagnostics.init(a);
    const request = "proc freq data=d; weight w / zeros; tables r*c; exact fisher / mc seed=713 n=2000 alpha=.05; run;";
    const listing = try h.run(request, &d);
    try std.testing.expectEqualStrings(listing, try h.run(request, &d));
    for ([_][]const u8{ "Table Probability (P)", "0.0429", "Pr <= P", "95% Lower Conf Limit", "2000", "713" }) |value|
        try std.testing.expect(std.mem.indexOf(u8, listing, value) != null);
    const exact = try h.run("proc freq data=d; weight w / zeros; tables r*c; exact fisher / point midp; run;", &d);
    for ([_][]const u8{ "0.0429", "0.1714", "0.2286", "0.1429" }) |value|
        try std.testing.expect(std.mem.indexOf(u8, exact, value) != null);
}

test "weighted kappa reports its completed stream state for standalone and combined MC" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var h = try Harness.init(arena.allocator(), &.{ 2, 1, 0, 1, 2, 3, 1, 0, 3 }, 3);
    var diagnostics = diag.Diagnostics.init(arena.allocator());
    for ([_][]const u8{ "wtkappa", "kappa wtkappa" }, [_][]const u8{ "624296548", "1006970956" }, [_][]const u8{ "0.0766", "0.0812" }) |families, reported_seed, one_sided| {
        const source = try std.fmt.allocPrint(arena.allocator(), "proc freq data=d;weight w / zeros;tables r*c;exact {s} / mc n=431 seed=51;run;", .{families});
        const listing = try h.run(source, &diagnostics);
        for ([_][]const u8{ reported_seed, one_sided, "0.0951" }) |native| try std.testing.expect(std.mem.indexOf(u8, listing, native) != null);
    }
    try std.testing.expect(!diagnostics.hasErrors());
}
