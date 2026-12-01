//! Statistical rows from the last PROC FREQ table request (SAS/STAT pp. 90–101,
//! 236–237). TABLES OUT= writes its own cell dataset independently.
const std = @import("std");
const Value = @import("../value.zig").Value;
const data = @import("../dataset.zig");
const lex = @import("../lexer.zig");
const diag = @import("../diag.zig");
const proc = @import("../proc.zig");
const model = @import("freq_table.zig");
const reports = @import("freq_tests_execute.zig");
const kernels = @import("freq_tests.zig");
const strata = @import("freq_stratified_execute.zig");
const strat = @import("freq_stratified.zig");
const risk = @import("freq_risk.zig");
const functions = @import("../functions.zig");
const Test = kernels.Test;

pub const Option = enum { n, nmiss, all, chisq, pchi, lrchi, ajchi, mhchi, fisher, phi, contgy, cramv, measures, gamma, kentb, stutc, smdcr, smdrc, pcorr, scorr, plcorr, lamcr, lamrc, lamdas, ucr, urc, u, riskdiff, riskdiff1, riskdiff2, rsk11, rsk21, rsk1, rdif1, rsk12, rsk22, rsk2, rdif2, relrisk, rror, rrc1, rrc2, trend, jt, agree, mcnem, tsymm, kappa, wtkap, eqkap, eqwkp, cochq, cmh, cmh1, cmh2, cmhcor, cmhrms, cmhga, mhor, lgor, mhrrc1, lgrrc1, mhrrc2, lgrrc2, bdchi, binomial };
/// OUTPUT statement option names and their documented aliases (Table 3.7).
pub fn parseOption(text: []const u8) ?Option {
    var buf: [16]u8 = undefined;
    if (text.len > buf.len) return null;
    const lower = std.ascii.lowerString(&buf, text);
    inline for (.{ .{ "taub", Option.kentb }, .{ "tauc", Option.stutc }, .{ "or", Option.rror }, .{ "oddsratio", Option.rror }, .{ "relrisk1", Option.rrc1 }, .{ "relrisk2", Option.rrc2 }, .{ "bowker", Option.tsymm }, .{ "wtkappa", Option.wtkap }, .{ "comor", Option.mhor }, .{ "bin", Option.binomial }, .{ "risk1", Option.rsk1 }, .{ "risk11", Option.rsk11 }, .{ "risk12", Option.rsk12 }, .{ "risk2", Option.rsk2 }, .{ "risk21", Option.rsk21 }, .{ "risk22", Option.rsk22 } }) |alias|
        if (std.mem.eql(u8, lower, alias[0])) return alias[1];
    return std.meta.stringToEnum(Option, lower);
}
/// One statistic with its companion variables. The enum order is the column
/// order of the OUTPUT data set: SAS 9.4 M9 ignores the order of the options
/// in the statement.
const Atom = enum { pchi, lrchi, ajchi, mhchi, fisher, phi, contgy, cramv, gamma, kentb, stutc, smdcr, smdrc, pcorr, scorr, plcorr, lamcr, lamrc, lamdas, ucr, urc, u, rsk11, rsk21, rsk1, rdif1, rsk12, rsk22, rsk2, rdif2, rror, rrc1, rrc2, trend, jt, mcnem, tsymm, kappa, wtkap, eqkap, eqwkp, cochq, cmhcor, cmhrms, cmhga, mhor, lgor, mhrrc1, lgrrc1, mhrrc2, lgrrc2, bdchi, bin };
const Atoms = std.EnumSet(Atom);
const chisq_atoms = Atoms.initMany(&.{ .pchi, .lrchi, .ajchi, .mhchi, .fisher, .phi, .contgy, .cramv });
const measure_atoms = Atoms.initMany(&.{ .gamma, .kentb, .stutc, .smdcr, .smdrc, .pcorr, .scorr, .lamcr, .lamrc, .lamdas, .ucr, .urc, .u });
const risk_atoms = Atoms.initMany(&.{ .rror, .rrc1, .rrc2 });
const column1_atoms = Atoms.initMany(&.{ .rsk11, .rsk21, .rsk1, .rdif1 });
const column2_atoms = Atoms.initMany(&.{ .rsk12, .rsk22, .rsk2, .rdif2 });
const difference_atoms = column1_atoms.unionWith(column2_atoms);
const agree_atoms = Atoms.initMany(&.{ .mcnem, .tsymm, .kappa, .wtkap, .eqkap, .eqwkp, .cochq });
const common_atoms = Atoms.initMany(&.{ .mhor, .lgor, .mhrrc1, .lgrrc1, .mhrrc2, .lgrrc2, .bdchi });
const cmh_atoms = Atoms.initMany(&.{ .cmhcor, .cmhrms, .cmhga }).unionWith(common_atoms);
/// Statistics that exist for 2x2 tables only. Their columns appear when at
/// least one table of the request is 2x2.
const binary_atoms = Atoms.initMany(&.{ .ajchi, .fisher, .rror, .rrc1, .rrc2, .mcnem, .cochq }).unionWith(common_atoms).unionWith(difference_atoms);
/// Agreement statistics SAS provides only for square tables larger than 2x2.
const larger_atoms = Atoms.initMany(&.{ .tsymm, .wtkap, .eqwkp });
/// Across-strata statistics of a multiway request. A two-way table has none.
const multiway_atoms = Atoms.initMany(&.{ .eqkap, .eqwkp, .cochq, .bdchi });
/// Statistics of the summary observation; the others belong to each table.
const summary_atoms = cmh_atoms.unionWith(multiway_atoms);
fn atomsOf(option: Option) Atoms {
    return switch (option) {
        .n, .nmiss => .empty,
        .chisq => chisq_atoms,
        .measures => measure_atoms.unionWith(risk_atoms),
        .relrisk => risk_atoms,
        .riskdiff => difference_atoms,
        .riskdiff1 => column1_atoms,
        .riskdiff2 => column2_atoms,
        .binomial => Atoms.initOne(.bin),
        .agree => agree_atoms,
        .cmh => cmh_atoms,
        .cmh1 => Atoms.initOne(.cmhcor).unionWith(common_atoms),
        .cmh2 => Atoms.initMany(&.{ .cmhcor, .cmhrms }).unionWith(common_atoms),
        .all => chisq_atoms.unionWith(measure_atoms).unionWith(risk_atoms).unionWith(cmh_atoms),
        inline else => |tag| Atoms.initOne(@field(Atom, @tagName(tag))),
    };
}
pub const Spec = struct {
    name: ?[]const u8 = null,
    dataset_options: []const lex.Token = &.{},
    requested: std.EnumSet(Option) = .empty,
};

/// Returns null when no statistic was requested in the corresponding TABLES
/// statement. This warning does not create or replace a member of WORK.
pub fn create(cx: proc.ProcCtx, spec: Spec, req: anytype, input: *data.Dataset, by: []const usize, tests_requested: bool) diag.Error!?*Writer {
    const count = spec.requested.contains(.n) or spec.requested.contains(.nmiss);
    const one = req.vars.len == 1;
    const stats = req.statistics;
    const measures_ok = stats.measures and !stats.measures_only_implied;
    var available: Atoms = .empty;
    if (stats.chisq) available.setUnion(chisq_atoms);
    if (measures_ok) available.setUnion(measure_atoms);
    if (measures_ok or req.risk.relative_risk != null) available.setUnion(risk_atoms);
    if (stats.plcorr) available.insert(.plcorr);
    if (req.risk.difference != null) available.setUnion(difference_atoms);
    if (req.risk.binomial != null) available.insert(.bin);
    const across = req.stratified;
    if (across.trend) available.insert(.trend);
    if (across.jt) available.insert(.jt);
    if (across.agreement.enabled) available.setUnion(agree_atoms);
    if (across.cmh >= 1) available.setUnion(common_atoms.unionWith(Atoms.initOne(.cmhcor)));
    if (across.cmh >= 2) available.insert(.cmhrms);
    if (across.cmh >= 3) available.insert(.cmhga);
    var wanted: Atoms = .empty;
    var dropped = false;
    var options = spec.requested.iterator();
    while (options.next()) |option| {
        const atoms = atomsOf(option);
        if (atoms.count() != 0 and atoms.intersectWith(available).count() == 0) dropped = true;
        wanted.setUnion(atoms);
    }
    var atoms = wanted.intersectWith(available);
    if (atoms.count() == 0 and !count) {
        if (req.risk.odds_ratio != null or req.risk.senspec or req.exact.families.count() != 0 or req.stratified.common.enabled or req.stratified.gail_simon)
            return proc.failGap(cx.diags, 0, "PROC FREQ: this combination of statistical OUTPUT requests is not implemented", .{});
        try cx.diags.report(.warning, 0, "No OUTPUT data set is produced because no statistic options are specified in the corresponding TABLES statement.", .{});
        return null;
    }
    if (req.exact.families.count() != 0 and atoms.count() != 0)
        return proc.failGap(cx.diags, 0, "PROC FREQ: exact test OUTPUT is not implemented", .{});
    if (one) {
        // A one-way table has the goodness-of-fit tests only. The likelihood
        // ratio test needs CHISQ(LRCHI).
        var one_way = Atoms.initMany(&.{ .pchi, .bin });
        if (stats.lrchi) one_way.insert(.lrchi);
        if (wanted.differenceWith(chisq_atoms.unionWith(Atoms.initOne(.bin))).count() != 0)
            return proc.failGap(cx.diags, 0, "PROC FREQ: this OUTPUT statistic for a one-way table is not implemented", .{});
        atoms = atoms.intersectWith(one_way);
    }
    // The risk and binomial variables below are the default Wald and exact
    // results. Suboptions that change the analysis (CL=, CORRECT, tests,
    // LEVEL=, VAR=) alter the variables SAS writes and are not verified.
    if (atoms.intersectWith(difference_atoms).count() != 0) {
        const rd = req.risk.difference.?;
        if (rd.cls.len != 0 or rd.correct or rd.tests() or rd.common or rd.method != .wald)
            return proc.failGap(cx.diags, 0, "PROC FREQ: OUTPUT of RISKDIFF with suboptions is not implemented", .{});
    }
    var null_proportion: f64 = 0.5;
    if (atoms.contains(.bin)) {
        const bin = req.risk.binomial.?;
        const first_level = switch (bin.level) {
            .number => |number| number == 1,
            .value => false,
        };
        if (bin.cls.len != 0 or bin.correct or bin.noninf or bin.sup or bin.equiv or bin.variance != null or !first_level)
            return proc.failGap(cx.diags, 0, "PROC FREQ: OUTPUT of BINOMIAL with suboptions is not implemented", .{});
        null_proportion = bin.p;
    }
    if (tests_requested and atoms.intersectWith(measure_atoms.unionWith(Atoms.initOne(.plcorr))).count() != 0)
        return proc.failGap(cx.diags, 0, "PROC FREQ: OUTPUT of TEST statement results is not implemented", .{});
    if (stats.cl and atoms.contains(.plcorr))
        return proc.failGap(cx.diags, 0, "PROC FREQ: OUTPUT PLCORR with CL is not implemented", .{});
    if (dropped) try cx.diags.report(.warning, 0, "Statistics that are not requested in the TABLES statement cannot be included in the OUTPUT data set.", .{});
    const a = cx.arena;
    const name = spec.name orelse blk: {
        var n: usize = 1;
        while (true) : (n += 1) {
            const candidate = try std.fmt.allocPrint(a, "data{d}", .{n});
            if (cx.lib.find(candidate) == null and (req.out_name == null or !proc.eqi(req.out_name.?, candidate))) break :blk candidate;
        }
    };
    const ds = try a.create(data.Dataset);
    ds.* = data.Dataset.init(a, name);
    for (by) |i| try ds.columns.append(a, input.columns.items[i]);
    var controls: std.ArrayList(usize) = .empty;
    for (req.vars[0..req.vars.len -| 2], 0..) |var_name, i| {
        if (ds.indexOf(var_name) != null) continue;
        try controls.append(a, i);
        try ds.columns.append(a, input.columns.items[input.indexOf(var_name).?]);
    }
    // The group options carry the table total with them; single statistics
    // and RELRISK do not.
    var report_n = spec.requested.contains(.n);
    inline for (.{ Option.all, Option.chisq, Option.measures, Option.agree, Option.cmh, Option.cmh1, Option.cmh2, Option.riskdiff, Option.riskdiff1, Option.riskdiff2, Option.binomial }) |group|
        report_n = report_n or (spec.requested.contains(group) and atomsOf(group).intersectWith(available).count() != 0);
    if (report_n) try column(ds, "N", if (one) "Number of Subjects" else "Number of Subjects in the Stratum");
    if (spec.requested.contains(.nmiss)) try column(ds, "NMISS", "Number of Missing Subjects");
    const writer = try a.create(Writer);
    writer.* = .{ .ds = ds, .by = by, .controls = controls.items, .report_n = report_n, .report_missing = spec.requested.contains(.nmiss), .atoms = atoms, .cl = stats.cl, .alpha = stats.alpha, .warning = atoms.contains(.pchi) and stats.warn.output, .multiway = req.vars.len > 2, .one = one, .null_proportion = null_proportion };
    return writer;
}
fn column(ds: *data.Dataset, name: []const u8, label: []const u8) !void {
    try ds.columns.append(ds.arena, .{ .name = name, .type = .num, .len = 8, .label = label });
}
fn testColumns(ds: *data.Dataset, comptime name: []const u8, comptime label: []const u8) !void {
    try column(ds, "_" ++ name ++ "_", label);
    try column(ds, "DF_" ++ name, "DF for " ++ label);
    try column(ds, "P_" ++ name, "P-value for " ++ label);
}
/// Estimate and asymptotic standard error, with confidence limits under CL.
/// Labels are the ones SAS 9.4 M9 writes (PROC CONTENTS).
fn measureColumns(ds: *data.Dataset, comptime name: []const u8, comptime label: []const u8, cl: bool) !void {
    const symmetric_u = comptime std.mem.eql(u8, name, "U");
    try column(ds, "_" ++ name ++ "_", label);
    try column(ds, "E_" ++ name, if (symmetric_u) "ASE of Uncertainty Coeff. Symmetric" else "ASE of " ++ label);
    if (cl) {
        try column(ds, "L_" ++ name, if (symmetric_u) "Lower CL, Uncertainty Coeff Symmetric" else "Lower CL, " ++ label);
        try column(ds, "U_" ++ name, if (symmetric_u) "Upper CL, Uncertainty Coeff Symmetric" else "Upper CL, " ++ label);
    }
}
fn riskColumns(ds: *data.Dataset, comptime name: []const u8, comptime label: []const u8, comptime limit_label: []const u8) !void {
    try column(ds, "_" ++ name ++ "_", label);
    try column(ds, "L_" ++ name, "Lower CL, " ++ limit_label);
    try column(ds, "U_" ++ name, "Upper CL, " ++ limit_label);
}
fn chiColumns(ds: *data.Dataset, comptime name: []const u8, comptime df_name: []const u8, comptime label: []const u8, comptime df_label: []const u8, comptime p_label: []const u8) !void {
    try column(ds, "_" ++ name ++ "_", label);
    try column(ds, df_name, df_label);
    try column(ds, "P_" ++ name, p_label);
}
fn kappaColumns(ds: *data.Dataset, comptime name: []const u8, comptime label: []const u8) !void {
    try column(ds, "_" ++ name ++ "_", label);
    try column(ds, "E_" ++ name, "ASE of " ++ label);
    try column(ds, "L_" ++ name, "Lower CL, " ++ label);
    try column(ds, "U_" ++ name, "Upper CL, " ++ label);
}
const Record = struct {
    prefix: []const Value,
    n: f64,
    nmiss: f64,
    report: reports.Report = .{},
    risks: ?kernels.Risks = null,
    /// Row-major 2x2 counts, or the counts of a one-way table.
    counts: ?[]const f64 = null,
    stratum: ?strata.Stratum = null,
    summary: ?strata.Report = null,
};

pub const Writer = struct {
    ds: *data.Dataset,
    by: []const usize,
    controls: []const usize,
    report_n: bool,
    report_missing: bool,
    atoms: Atoms,
    cl: bool,
    alpha: f64,
    warning: bool,
    multiway: bool,
    one: bool,
    null_proportion: f64,
    binary: bool = false,
    /// A square table larger than 2x2 (Bowker's test and weighted kappa).
    larger_square: bool = false,
    square: bool = false,
    records: std.ArrayList(Record) = .empty,

    /// `counts` is the row-major count matrix of a 2x2 table or the counts of
    /// a one-way table, null otherwise.
    pub fn append(self: *Writer, by_row: ?[]const Value, table: *const model.Table, key: usize, n: f64, nmiss: f64, report: reports.Report, counts: ?[]const f64, stratum: ?strata.Stratum) !void {
        const a = self.ds.arena;
        const dims = table.dimensions;
        if (dims.len >= 2) {
            const nr = dims[dims.len - 2].levels.len;
            const nc = dims[dims.len - 1].levels.len;
            self.square = nr == nc;
            self.larger_square = nr == nc and nr > 2;
        }
        // An observation per table exists only for statistics of the table.
        if (self.tableAtoms().count() == 0 and self.atoms.count() != 0) {
            self.binary = self.binary or (counts != null and !self.one);
            return;
        }
        const prefix = try a.alloc(Value, self.by.len + self.controls.len);
        for (self.by, prefix[0..self.by.len]) |i, *v| v.* = by_row.?[i];
        for (self.controls, prefix[self.by.len..]) |dim, *v| v.* = table.level(key, dim).raw;
        self.binary = self.binary or (counts != null and !self.one);
        var risks: ?kernels.Risks = null;
        if (counts) |c| if (!self.one and self.atoms.intersectWith(risk_atoms).count() != 0) {
            risks = kernels.risks(c, self.alpha) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => null,
            };
        };
        try self.records.append(a, .{ .prefix = prefix, .n = n, .nmiss = nmiss, .report = report, .risks = risks, .counts = if (counts) |c| try a.dupe(f64, c) else null, .stratum = stratum });
    }
    fn tableAtoms(self: *const Writer) Atoms {
        return self.atoms.differenceWith(summary_atoms);
    }
    fn hasSummary(self: *const Writer) bool {
        if (self.atoms.intersectWith(cmh_atoms.differenceWith(Atoms.initOne(.bdchi))).count() != 0) return true;
        return self.multiway and self.atoms.intersectWith(Atoms.initMany(&.{ .kappa, .wtkap, .eqkap, .eqwkp, .cochq, .bdchi })).count() != 0;
    }
    /// The across-strata observation of one table request (one per BY group):
    /// CMH statistics, common ratios and, for a multiway request, the overall
    /// kappas with their homogeneity tests. Stratum variables are missing.
    pub fn summary(self: *Writer, by_row: ?[]const Value, n: f64, nmiss: f64, report: strata.Report) !void {
        if (!self.hasSummary()) return;
        const a = self.ds.arena;
        const prefix = try a.alloc(Value, self.by.len + self.controls.len);
        for (self.by, prefix[0..self.by.len]) |i, *v| v.* = by_row.?[i];
        for (prefix[self.by.len..], self.controls) |*v, _| v.* = Value.missing;
        try self.records.append(a, .{ .prefix = prefix, .n = n, .nmiss = nmiss, .summary = report });
    }

    /// Binary-only columns occur in their native positions even when a later
    /// BY group or stratum is the first 2x2 table. The other rows receive
    /// ordinary numeric missing values in those columns.
    pub fn finish(self: *Writer) !void {
        const ds = self.ds;
        const a = ds.arena;
        var present = self.atoms;
        if (!self.binary) present = present.differenceWith(binary_atoms);
        if (!self.larger_square) present = present.differenceWith(larger_atoms);
        if (!self.square) present = present.differenceWith(agree_atoms);
        if (!self.multiway) present = present.differenceWith(multiway_atoms);
        var order = present.iterator();
        while (order.next()) |atom| switch (atom) {
            .pchi => {
                try testColumns(ds, "PCHI", "Chi-Square");
                if (self.warning) try column(ds, "WARN_PCHI", "Chi-Square Warning");
            },
            .lrchi => try testColumns(ds, "LRCHI", "Likelihood Ratio Chi-Square"),
            .ajchi => {
                try testColumns(ds, "AJCHI", "Continuity Adjusted Chi-Square");
                ds.setLabel("P_AJCHI", "P-value for Continuity Adj. Chi-Square");
            },
            .mhchi => try testColumns(ds, "MHCHI", "Mantel-Haenszel Chi-Square"),
            .fisher => {
                try column(ds, "XPL_FISH", "Fisher's Exact Test P-value (Left)");
                try column(ds, "XPR_FISH", "Fisher's Exact Test P-value (Right)");
                try column(ds, "XP2_FISH", "Fisher's Exact Test P-value (2-Tail)");
            },
            .phi => try column(ds, "_PHI_", "Phi Coefficient"),
            .contgy => try column(ds, "_CONTGY_", "Contingency Coefficient"),
            .cramv => try column(ds, "_CRAMV_", "Cramer's V"),
            .gamma => try measureColumns(ds, "GAMMA", "Gamma", self.cl),
            .kentb => try measureColumns(ds, "KENTB", "Kendall's Tau-b", self.cl),
            .stutc => try measureColumns(ds, "STUTC", "Stuart's Tau-c", self.cl),
            .smdcr => try measureColumns(ds, "SMDCR", "Somers' D C|R", self.cl),
            .smdrc => try measureColumns(ds, "SMDRC", "Somers' D R|C", self.cl),
            .pcorr => try measureColumns(ds, "PCORR", "Pearson Correlation", self.cl),
            .scorr => try measureColumns(ds, "SCORR", "Spearman Correlation", self.cl),
            .plcorr => try measureColumns(ds, "PLCORR", "Polychoric Correlation", false),
            .lamcr => try measureColumns(ds, "LAMCR", "Lambda Asymmetric C|R", self.cl),
            .lamrc => try measureColumns(ds, "LAMRC", "Lambda Asymmetric R|C", self.cl),
            .lamdas => try measureColumns(ds, "LAMDAS", "Lambda Symmetric", self.cl),
            .ucr => try measureColumns(ds, "UCR", "Uncertainty Coefficient C|R", self.cl),
            .urc => try measureColumns(ds, "URC", "Uncertainty Coefficient R|C", self.cl),
            .u => try measureColumns(ds, "U", "Uncertainty Coefficient Symmetric", self.cl),
            .rsk11 => try proportionColumns(ds, "RSK11", "Column 1 Risk, for Row 1"),
            .rsk21 => try proportionColumns(ds, "RSK21", "Column 1 Risk, for Row 2"),
            .rsk1 => try proportionColumns(ds, "RSK1", "Column 1 Risk"),
            .rdif1 => try differenceColumns(ds, "RDIF1", "Column 1 Risk Difference"),
            .rsk12 => try proportionColumns(ds, "RSK12", "Column 2 Risk, for Row 1"),
            .rsk22 => try proportionColumns(ds, "RSK22", "Column 2 Risk, for Row 2"),
            .rsk2 => try proportionColumns(ds, "RSK2", "Column 2 Risk"),
            .rdif2 => try differenceColumns(ds, "RDIF2", "Column 2 Risk Difference"),
            .rror => try riskColumns(ds, "RROR", "Odds Ratio Estimate of Relative Risk", "Odds Ratio"),
            .rrc1 => try riskColumns(ds, "RRC1", "Column 1 Relative Risk", "Column 1 Relative Risk"),
            .rrc2 => try riskColumns(ds, "RRC2", "Column 2 Relative Risk", "Column 2 Relative Risk"),
            .trend => {
                try column(ds, "_TREND_", "Cochran-Armitage Trend Test");
                try column(ds, "DF_TREND", "DF for Trend Test");
                try column(ds, "PL_TREND", "P-value for Trend Test (Left-sided)");
                try column(ds, "PR_TREND", "P-value for Trend Test (Right-sided)");
                try column(ds, "P2_TREND", "P-value for Trend Test (Two-sided)");
            },
            .jt => {
                try column(ds, "_JT_", "Jonckheere-Terpstra Test");
                try column(ds, "Z_JT", "Standardized (Z) Jonckheere-Terpstra");
                try column(ds, "PL_JT", "P-value, Jonckheere-Terp. (Left-sided)");
                try column(ds, "PR_JT", "P-value, Jonckheere-Terp. (Right-sided)");
                try column(ds, "P2_JT", "P-value, Jonckheere-Terp. (Two-sided)");
            },
            .mcnem => {
                try column(ds, "_MCNEM_", "McNemar's Test");
                try column(ds, "P_MCNEM", "P-value for McNemar's Test");
            },
            .tsymm => try chiColumns(ds, "TSYMM", "DF_TSYMM", "Symmetry Test", "Degrees of Freedom for Symmetry Test", "P-value for Symmetry Test"),
            .kappa => try kappaColumns(ds, "KAPPA", "Simple Kappa Coefficient"),
            .wtkap => try kappaColumns(ds, "WTKAP", "Weighted Kappa Coefficient"),
            .eqkap => try chiColumns(ds, "EQKAP", "DF_EQKAP", "Test for Equal Simple Kappas", "DF for Test for Equal Simple Kappas", "P-value, Test for Equal Simple Kappas"),
            .eqwkp => try chiColumns(ds, "EQWKP", "DF_EQWKP", "Test for Equal Weighted Kappas", "DF for Test for Equal Weighted Kappas", "P-value, Test for Equal Weighted Kappas"),
            .cochq => try chiColumns(ds, "COCHQ", "DF_COCHQ", "Cochran's Q", "Degrees of Freedom for Cochran's Q", "P-value for Cochran's Q"),
            .cmhcor => try chiColumns(ds, "CMHCOR", "DF_CMHCO", "CMH Nonzero Correlation", "DF for CMH Nonzero Correlation", "P-value for CMH Nonzero Correlation"),
            .cmhrms => try chiColumns(ds, "CMHRMS", "DF_CMHRM", "CMH Row Mean Scores Differ", "DF for CMH Row Mean Scores Differ", "P-value for CMH Row Mean Scores Differ"),
            .cmhga => try chiColumns(ds, "CMHGA", "DF_CMHGA", "CMH General Association", "DF for CMH General Association", "P-value for CMH General Association"),
            .mhor => try riskColumns(ds, "MHOR", "Mantel-Haenszel Adjusted Odds Ratio", "MH Adjusted Odds Ratio"),
            .lgor => try riskColumns(ds, "LGOR", "Logit Adjusted Odds Ratio", "Logit Adjusted Odds Ratio"),
            .mhrrc1 => try riskColumns(ds, "MHRRC1", "Mantel-Haenszel Adjusted Col1 Rel Risk", "MH Adjusted Col1 Rel Risk"),
            .lgrrc1 => try riskColumns(ds, "LGRRC1", "Logit Adjusted Col1 Relative Risk", "Logit Adj Col1 Rel Risk"),
            .mhrrc2 => try riskColumns(ds, "MHRRC2", "Mantel-Haenszel Adjusted Col2 Rel Risk", "MH Adjusted Col2 Rel Risk"),
            .lgrrc2 => try riskColumns(ds, "LGRRC2", "Logit Adjusted Col2 Relative Risk", "Logit Adj Col2 Rel Risk"),
            .bdchi => try chiColumns(ds, "BDCHI", "DF_BDCHI", "Breslow-Day Chi-Square", "DF for Breslow-Day Chi-Square", "P-value for Breslow-Day Chi-Square"),
            .bin => {
                try column(ds, "_BIN_", "Binomial Proportion P");
                try column(ds, "E_BIN", "ASE of Binomial Proportion");
                try column(ds, "L_BIN", "Lower CL, Binomial Proportion");
                try column(ds, "U_BIN", "Upper CL, Binomial Proportion");
                try column(ds, "XL_BIN", "Exact Lower CL, Binomial Proportion");
                try column(ds, "XU_BIN", "Exact Upper CL, Binomial Proportion");
                try column(ds, "E0_BIN", "H0 ASE of Binomial Proportion");
                try column(ds, "Z_BIN", "Standardized (Z) Binomial Proportion");
                try column(ds, "PL_BIN", "P-value, Binomial P (Left-sided)");
                try column(ds, "PR_BIN", "P-value, Binomial P (Right-sided)");
                try column(ds, "P2_BIN", "P-value, Binomial P (Two-sided)");
            },
        };
        for (self.records.items) |record| {
            const result = record.report;
            const chi = result.chi_square;
            const gof = result.goodness_of_fit;
            var row: std.ArrayList(Value) = .empty;
            try row.appendSlice(a, record.prefix);
            if (self.report_n) try row.append(a, .{ .num = record.n });
            if (self.report_missing) try row.append(a, .{ .num = record.nmiss });
            if (record.summary) |total| {
                order = present.iterator();
                while (order.next()) |atom| try summaryValues(a, &row, atom, total, self);
                try ds.appendRow(row.items);
                continue;
            }
            const stratum = record.stratum;
            order = present.iterator();
            while (order.next()) |atom| switch (atom) {
                .pchi => {
                    try testValues(a, &row, if (chi) |v| v.pearson else if (gof) |v| v.pearson else null);
                    if (self.warning) try row.append(a, if (result.warning) |warn| .{ .num = @floatFromInt(@intFromBool(warn)) } else Value.missing);
                },
                .lrchi => try testValues(a, &row, if (chi) |v| v.likelihood_ratio else if (gof) |v| v.likelihood_ratio else null),
                .ajchi => try testValues(a, &row, if (chi) |v| v.continuity else null),
                .mhchi => try testValues(a, &row, if (chi) |v| v.mantel_haenszel else null),
                .fisher => {
                    const f = if (chi) |v| v.fisher else null;
                    if (f) |v| {
                        for ([_]f64{ v.left, v.right, v.two_sided }) |x| try row.append(a, .{ .num = x });
                    } else try row.appendNTimes(a, Value.missing, 3);
                },
                .phi => try row.append(a, if (chi) |v| .{ .num = v.phi } else Value.missing),
                .contgy => try row.append(a, if (chi) |v| .{ .num = v.contingency } else Value.missing),
                .cramv => try row.append(a, if (chi) |v| .{ .num = v.cramer_v } else Value.missing),
                .gamma, .kentb, .stutc, .smdcr, .smdrc, .pcorr, .scorr => {
                    const m: ?kernels.Measure = if (result.association) |v| switch (atom) {
                        .gamma => v.gamma,
                        .kentb => v.tau_b,
                        .stutc => v.tau_c,
                        .smdcr => v.somers_cr,
                        .smdrc => v.somers_rc,
                        .pcorr => v.pearson,
                        else => v.spearman,
                    } else null;
                    try measureValues(a, &row, m, self.cl);
                },
                .plcorr => try measureValues(a, &row, if (result.polychoric) |v| v.coefficient else null, false),
                .lamcr, .lamrc, .lamdas, .ucr, .urc, .u => {
                    const m: ?kernels.Measure = if (result.nominal) |v| switch (atom) {
                        .lamcr => v.lambda_cr,
                        .lamrc => v.lambda_rc,
                        .lamdas => v.lambda_symmetric,
                        .ucr => v.uncertainty_cr,
                        .urc => v.uncertainty_rc,
                        else => v.uncertainty_symmetric,
                    } else null;
                    try measureValues(a, &row, m, self.cl);
                },
                .rror, .rrc1, .rrc2 => {
                    const r: kernels.Risk = if (record.risks) |v| switch (atom) {
                        .rror => v.odds_ratio,
                        .rrc1 => v.column1,
                        else => v.column2,
                    } else .{};
                    for ([_]?f64{ r.estimate, r.lower, r.upper }) |x| try row.append(a, optional(x));
                },
                .rsk11, .rsk21, .rsk1, .rsk12, .rsk22, .rsk2 => {
                    const sample: ?risk.Binomial = if (record.counts) |c| switch (atom) {
                        .rsk11 => .{ .success = c[0], .total = c[0] + c[1] },
                        .rsk21 => .{ .success = c[2], .total = c[2] + c[3] },
                        .rsk1 => .{ .success = c[0] + c[2], .total = c[0] + c[1] + c[2] + c[3] },
                        .rsk12 => .{ .success = c[1], .total = c[0] + c[1] },
                        .rsk22 => .{ .success = c[3], .total = c[2] + c[3] },
                        else => .{ .success = c[1] + c[3], .total = c[0] + c[1] + c[2] + c[3] },
                    } else null;
                    try proportionValues(a, &row, sample, self.alpha);
                },
                .rdif1, .rdif2 => {
                    const estimate: ?risk.Estimate = if (record.counts) |c| risk.difference(.{ .cells = c[0..4].* }, if (atom == .rdif1) .first else .second, self.alpha, false) catch |err| switch (err) {
                        error.OutOfMemory => return error.OutOfMemory,
                        else => null,
                    } else null;
                    const e = estimate orelse risk.Estimate{};
                    for ([_]?f64{ e.estimate, e.se, e.limits.lower, e.limits.upper }) |x| try row.append(a, optional(x));
                },
                .bin => {
                    // Proportion of the first level, its Wald and exact
                    // (Clopper-Pearson) limits and the test of H0: p = P=.
                    var total: f64 = 0;
                    if (record.counts) |c| for (c) |x| {
                        total += x;
                    };
                    const sample: ?risk.Binomial = if (record.counts) |c| (if (c.len > 0 and total > 0) risk.Binomial{ .success = c[0], .total = total } else null) else null;
                    try proportionValues(a, &row, sample, self.alpha);
                    if (sample) |v| {
                        const p0 = self.null_proportion;
                        const e0 = @sqrt(p0 * (1 - p0) / v.total);
                        const z = (v.proportion() - p0) / e0;
                        const one_sided = functions.distCdf(.normal, -@abs(z), &.{});
                        try row.append(a, .{ .num = e0 });
                        try row.append(a, .{ .num = z });
                        try row.append(a, if (z < 0) optional(one_sided) else Value.missing);
                        try row.append(a, if (z < 0) Value.missing else optional(one_sided));
                        try row.append(a, if (one_sided) |v1| Value{ .num = 2 * v1 } else Value.missing);
                    } else try row.appendNTimes(a, Value.missing, 5);
                },
                .trend, .jt => {
                    // The one-sided p-value is stored on the side of the
                    // statistic; the other side is missing.
                    const t: ?strat.Normal = if (stratum) |v| (if (atom == .trend) v.trend else v.jt) else null;
                    if (t) |v| {
                        const left = v.z < 0;
                        try row.append(a, .{ .num = if (atom == .trend) v.z else v.statistic });
                        try row.append(a, .{ .num = if (atom == .trend) 1 else v.z });
                        try row.append(a, if (left) Value{ .num = v.p_one } else Value.missing);
                        try row.append(a, if (left) Value.missing else Value{ .num = v.p_one });
                        try row.append(a, .{ .num = v.p_two });
                    } else try row.appendNTimes(a, Value.missing, 5);
                },
                .mcnem, .tsymm => {
                    const c: ?strat.Chi = if (stratum) |v| v.symmetry else null;
                    try row.append(a, if (c) |v| .{ .num = v.statistic } else Value.missing);
                    if (atom == .tsymm) try row.append(a, if (c) |v| .{ .num = v.df } else Value.missing);
                    try row.append(a, if (c) |v| .{ .num = v.p } else Value.missing);
                },
                .kappa, .wtkap => {
                    const kp: ?strat.Kappa = if (stratum) |v| (if (atom == .kappa) v.simple else v.weighted) else null;
                    try estimateValues(a, &row, if (kp) |v| v.coefficient else null);
                },
                // Statistics of the summary observation.
                .eqkap, .eqwkp, .cochq, .cmhcor, .cmhrms, .cmhga, .bdchi => try row.appendNTimes(a, Value.missing, 3),
                .mhor, .lgor, .mhrrc1, .lgrrc1, .mhrrc2, .lgrrc2 => try row.appendNTimes(a, Value.missing, 3),
            };
            try ds.appendRow(row.items);
        }
    }
};
fn proportionColumns(ds: *data.Dataset, comptime name: []const u8, comptime label: []const u8) !void {
    try column(ds, "_" ++ name ++ "_", label);
    try column(ds, "E_" ++ name, "ASE of " ++ label);
    try column(ds, "L_" ++ name, "Lower CL, " ++ label);
    try column(ds, "U_" ++ name, "Upper CL, " ++ label);
    try column(ds, "XL_" ++ name, "Exact Lower CL, " ++ label);
    try column(ds, "XU_" ++ name, "Exact Upper CL, " ++ label);
}
fn differenceColumns(ds: *data.Dataset, comptime name: []const u8, comptime label: []const u8) !void {
    try column(ds, "_" ++ name ++ "_", label ++ ", Row 1 - Row 2");
    try column(ds, "E_" ++ name, "ASE of " ++ label);
    try column(ds, "L_" ++ name, "Lower CL, " ++ label);
    try column(ds, "U_" ++ name, "Upper CL, " ++ label);
}
/// Proportion, ASE, Wald limits and exact (Clopper-Pearson) limits.
fn proportionValues(a: std.mem.Allocator, row: *std.ArrayList(Value), sample: ?risk.Binomial, alpha: f64) !void {
    const s = sample orelse return row.appendNTimes(a, Value.missing, 6);
    const wald = risk.proportion(s, alpha, false) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return row.appendNTimes(a, Value.missing, 6),
    };
    const exact = risk.binomialLimits(s, alpha, .clopper_pearson, false) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => risk.Interval{},
    };
    for ([_]?f64{ wald.estimate, wald.se, wald.limits.lower, wald.limits.upper, exact.lower, exact.upper }) |x| try row.append(a, optional(x));
}
fn estimateValues(a: std.mem.Allocator, row: *std.ArrayList(Value), estimate: ?strat.Estimate) !void {
    if (estimate) |v| {
        for ([_]f64{ v.value, @sqrt(v.variance), v.lower, v.upper }) |x| try row.append(a, .{ .num = x });
    } else try row.appendNTimes(a, Value.missing, 4);
}
fn chiValues(a: std.mem.Allocator, row: *std.ArrayList(Value), chi: ?strat.Chi) !void {
    if (chi) |v| {
        for ([_]f64{ v.statistic, v.df, v.p }) |x| try row.append(a, .{ .num = x });
    } else try row.appendNTimes(a, Value.missing, 3);
}
fn ratioValues(a: std.mem.Allocator, row: *std.ArrayList(Value), ratio: ?strat.Ratio) !void {
    if (ratio) |v| {
        try row.append(a, .{ .num = v.value });
        try row.append(a, optional(v.lower));
        try row.append(a, optional(v.upper));
    } else try row.appendNTimes(a, Value.missing, 3);
}
/// Cells of the summary observation. Columns of per-table statistics stay
/// missing, except the kappa columns of a multiway request, which hold the
/// overall kappa.
fn summaryValues(a: std.mem.Allocator, row: *std.ArrayList(Value), atom: Atom, total: strata.Report, w: *const Writer) !void {
    const ratio = struct {
        fn at(report: strata.Report, index: usize, logit: bool) ?strat.Ratio {
            if (report.ratios.len <= index) return null;
            return if (logit) report.ratios[index].logit else report.ratios[index].mh;
        }
    }.at;
    switch (atom) {
        .pchi => try row.appendNTimes(a, Value.missing, if (w.warning) 4 else 3),
        .lrchi, .ajchi, .mhchi, .fisher, .rror, .rrc1, .rrc2 => try row.appendNTimes(a, Value.missing, 3),
        .rsk11, .rsk21, .rsk1, .rsk12, .rsk22, .rsk2 => try row.appendNTimes(a, Value.missing, 6),
        .rdif1, .rdif2 => try row.appendNTimes(a, Value.missing, 4),
        .bin => try row.appendNTimes(a, Value.missing, 11),
        .phi, .contgy, .cramv => try row.append(a, Value.missing),
        .gamma, .kentb, .stutc, .smdcr, .smdrc, .pcorr, .scorr, .lamcr, .lamrc, .lamdas, .ucr, .urc, .u => try row.appendNTimes(a, Value.missing, if (w.cl) 4 else 2),
        .plcorr => try row.appendNTimes(a, Value.missing, 2),
        .trend, .jt => try row.appendNTimes(a, Value.missing, 5),
        .mcnem => try row.appendNTimes(a, Value.missing, 2),
        .tsymm => try row.appendNTimes(a, Value.missing, 3),
        .kappa => try estimateValues(a, row, if (w.multiway) (if (total.pooled_simple) |v| v.coefficient else null) else null),
        .wtkap => try estimateValues(a, row, if (w.multiway) (if (total.pooled_weighted) |v| v.coefficient else null) else null),
        .eqkap => try chiValues(a, row, if (total.pooled_simple) |v| v.homogeneity else null),
        .eqwkp => try chiValues(a, row, if (total.pooled_weighted) |v| v.homogeneity else null),
        .cochq => try chiValues(a, row, total.cochran),
        .cmhcor => try chiValues(a, row, total.cmh[0]),
        .cmhrms => try chiValues(a, row, total.cmh[1]),
        .cmhga => try chiValues(a, row, total.cmh[2]),
        .mhor => try ratioValues(a, row, ratio(total, 0, false)),
        .lgor => try ratioValues(a, row, ratio(total, 0, true)),
        .mhrrc1 => try ratioValues(a, row, ratio(total, 1, false)),
        .lgrrc1 => try ratioValues(a, row, ratio(total, 1, true)),
        .mhrrc2 => try ratioValues(a, row, ratio(total, 2, false)),
        .lgrrc2 => try ratioValues(a, row, ratio(total, 2, true)),
        .bdchi => try chiValues(a, row, if (total.breslow_day) |v| v.unadjusted else null),
    }
}
fn optional(x: ?f64) Value {
    return if (x) |v| .{ .num = v } else Value.missing;
}
fn measureValues(a: std.mem.Allocator, row: *std.ArrayList(Value), measure: ?kernels.Measure, cl: bool) !void {
    const m = measure orelse kernels.Measure{};
    try row.append(a, optional(m.estimate));
    try row.append(a, optional(m.ase));
    if (cl) {
        try row.append(a, optional(m.lower));
        try row.append(a, optional(m.upper));
    }
}
fn testValues(a: std.mem.Allocator, row: *std.ArrayList(Value), result: ?Test) !void {
    if (result) |r| {
        for ([_]f64{ r.statistic, r.df, r.p }) |v| try row.append(a, .{ .num = v });
    } else try row.appendNTimes(a, Value.missing, 3);
}

test "M9 OUTPUT CHISQ unions binary columns across BY groups and enforces the TABLES contract" {
    const freq = @import("freq.zig");
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var lib = @import("../exec.zig").Library.init(a);
    var ds = data.Dataset.init(a, "mixed");
    for ([_][]const u8{ "g", "r", "c", "n" }) |name| _ = try ds.addColumn(name, .num);
    for ([_][4]f64{ .{ 1, 1, 1, 3 }, .{ 1, 1, 2, 4 }, .{ 1, 2, 1, 5 }, .{ 1, 2, 2, 6 }, .{ 1, 3, 1, 9 }, .{ 1, 3, 2, 7 }, .{ 2, 1, 1, 1.5 }, .{ 2, 2, 1, 1 }, .{ 2, 1, 2, 3 }, .{ 2, 2, 2, 5 }, .{ 3, 2, 1, 3 }, .{ 3, 2, 2, 2 }, .{ 3, 1, 1, 4 }, .{ 3, 1, 2, 7 } }) |r| try ds.appendRow(&.{ .{ .num = r[0] }, .{ .num = r[1] }, .{ .num = r[2] }, .{ .num = r[3] } });
    try lib.put("mixed", &ds);
    var d = diag.Diagnostics.init(a);
    const cx: proc.ProcCtx = .{ .arena = a, .lib = &lib, .diags = &d };
    var listing: std.ArrayList(u8) = .empty;
    try freq.runFreq(cx, &listing, try lex.tokenize(a, "proc freq data=mixed noprint; by g; weight n; tables r*c / chisq; output out=captured chisq; run;", &d));
    const result = lib.find("captured").?;
    try std.testing.expectEqual(@as(usize, 3), result.rowCount());
    try std.testing.expectEqual(@as(usize, 20), result.columns.items.len);
    try std.testing.expectEqualStrings("P-value for Continuity Adj. Chi-Square", result.columns.items[result.indexOf("P_AJCHI").?].label.?);
    try std.testing.expect(result.row(0)[result.indexOf("_AJCHI_").?].isMissing());
    try std.testing.expectEqual(@as(f64, 10.5), result.row(1)[result.indexOf("N").?].num);
    try std.testing.expect(result.row(1)[result.indexOf("XP2_FISH").?].isMissing());
    try std.testing.expectApproxEqAbs(@as(f64, 0.596153846153846), result.row(2)[result.indexOf("XP2_FISH").?].num, 1e-11);
    try freq.runFreq(cx, &listing, try lex.tokenize(a, "proc freq data=mixed; tables r*c; output out=unproduced chisq; run;", &d));
    try std.testing.expect(lib.find("unproduced") == null);
    try std.testing.expect(std.mem.indexOf(u8, try d.render(), "no statistic options are specified") != null);
    try std.testing.expectError(error.ParseError, freq.runFreq(cx, &listing, try lex.tokenize(a, "proc freq data=mixed; output out=invalid chisq; run;", &d)));
    try std.testing.expect(std.mem.indexOf(u8, try d.render(), "OUTPUT requires a TABLES statement") != null);
}
