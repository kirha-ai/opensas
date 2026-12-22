//! ODS listing selection. Procedure producers identify each output object before
//! it is sent to the listing. ODS OUTPUT datasets have a separate destination.
const std = @import("std");
const diag = @import("diag.zig");
const Token = @import("lexer.zig").Token;
const eq = std.ascii.eqlIgnoreCase;

const List = union(enum) {
    all,
    none,
    select: []const []const u8,
    exclude: []const []const u8,

    fn accepts(self: List, path: []const u8) bool {
        switch (self) {
            .all => return true,
            .none => return false,
            .select, .exclude => |patterns| {
                for (patterns) |pattern| {
                    if (path.len < pattern.len) continue;
                    const offset = path.len - pattern.len;
                    if ((offset == 0 or path[offset - 1] == '.') and eq(pattern, path[offset..])) return self == .select;
                }
                return self == .exclude;
            },
        }
    }

    /// A name list lasts for one step, except the names given with
    /// (PERSIST), which stay until the next ALL or NONE.
    fn endProc(self: *List, kept: ?Persistent) void {
        if (self.* != .select and self.* != .exclude) return;
        const keep = kept orelse {
            self.* = .all;
            return;
        };
        self.* = if (keep.select) .{ .select = keep.names } else .{ .exclude = keep.names };
    }
};

/// The (PERSIST) names of the active SELECT or EXCLUDE list.
const Persistent = struct { select: bool, names: []const []const u8 };

pub const Listing = struct {
    open: bool = true,
    trace: ?*diag.Diagnostics = null,
    /// ODS TRACE ON / LISTING writes each record into the listing, ahead of
    /// its table, instead of the log; / LABEL adds the Label Path line.
    trace_listing: bool = false,
    trace_label: bool = false,
    overall: List = .all,
    destination: List = .all,
    overall_kept: ?Persistent = null,
    destination_kept: ?Persistent = null,

    pub fn endProc(self: *Listing) void {
        self.overall.endProc(self.overall_kept);
        self.destination.endProc(self.destination_kept);
    }

    pub fn accepts(self: Listing, path: []const u8) bool {
        return self.open and self.overall.accepts(path) and self.destination.accepts(path);
    }

    pub fn traceObject(self: Listing, a: std.mem.Allocator, name: []const u8, label: ?[]const u8, template: ?[]const u8, path: []const u8) !void {
        const d = self.trace orelse return;
        // Only tables routed through `Tables` know their listing position
        // and label path; any other producer stops rather than drop the option.
        if (self.trace_listing or self.trace_label) {
            diag.markGap();
            return d.fail(error.ExecError, 0, "ODS TRACE ON / LISTING and / LABEL are not implemented for output object {s}", .{path});
        }
        try d.plainLine(try traceRecord(a, name, label, template, path, null));
    }

    /// STAT-ODSSEL-001: a SELECT or EXCLUDE list of object names is active.
    pub fn named(self: Listing) bool {
        return self.overall == .select or self.overall == .exclude or self.destination == .select or self.destination == .exclude;
    }

    /// A SELECT list is in effect. SAS then drops the output that belongs to
    /// no object (PROC FREQ sample-size lines); an EXCLUDE list keeps it.
    pub fn selecting(self: Listing) bool {
        return self.overall == .select or self.destination == .select;
    }

    /// STAT-ODSSEL-001: every name in the active SELECT/EXCLUDE lists is a
    /// statistical graph, which the native graphics output routes itself.
    pub fn onlyGraphs(self: Listing) bool {
        for ([_]List{ self.overall, self.destination }) |list| switch (list) {
            .select, .exclude => |patterns| for (patterns) |pattern| {
                const last = if (std.mem.lastIndexOfScalar(u8, pattern, '.')) |dot| pattern[dot + 1 ..] else pattern;
                if (!@import("stat/graph_ods.zig").known(last)) return false;
            },
            else => {},
        };
        return true;
    }

    /// D-035: would SAS draw one of the graphs `names` under the active
    /// SELECT/EXCLUDE lists? Names are compared with the last part of each
    /// listed path. With no names (not measured) only SELECT NONE and EXCLUDE
    /// ALL are known to drop the graph.
    pub fn wantsGraph(self: Listing, names: []const []const u8) bool {
        if (self.overall == .none or self.destination == .none) return false;
        if (names.len == 0) return true;
        for (names) |name| {
            if (wanted(self.overall, name) and wanted(self.destination, name)) return true;
        }
        return false;
    }
    fn wanted(list: List, name: []const u8) bool {
        const patterns = switch (list) {
            .all => return true,
            .none => return false,
            .select, .exclude => |patterns| patterns,
        };
        for (patterns) |pattern| {
            const last = if (std.mem.lastIndexOfScalar(u8, pattern, '.')) |dot| pattern[dot + 1 ..] else pattern;
            if (eq(last, name)) return list == .select;
        }
        return list == .exclude;
    }

    pub fn filtered(self: Listing) bool {
        return !self.open or self.overall != .all or self.destination != .all;
    }

    /// Returns whether this is a listing control. Other destination options
    /// such as GPATH remain the responsibility of their own handlers.
    pub fn parse(self: *Listing, a: std.mem.Allocator, d: *diag.Diagnostics, t: []const Token) diag.Error!bool {
        if (t.len < 3 or t[1].tag != .name) return false;
        if (eq(t[1].text, "trace")) {
            if (t[2].tag != .name or (!eq(t[2].text, "on") and !eq(t[2].text, "off"))) return d.fail(error.ParseError, t[2].line, "ODS TRACE: expected ON or OFF", .{});
            const on = eq(t[2].text, "on");
            var listing = false;
            var label = false;
            var k: usize = 3;
            if (on and k < t.len and t[k].tag == .slash) {
                k += 1;
                while (k < t.len and t[k].tag == .name) : (k += 1) {
                    if (eq(t[k].text, "listing")) listing = true else if (eq(t[k].text, "label")) label = true else break;
                }
            }
            if (k < t.len and t[k].tag != .semicolon and t[k].tag != .eof) {
                diag.markGap();
                return d.fail(error.ParseError, t[k].line, "ODS TRACE: unsupported option {s}", .{t[k].text});
            }
            self.trace = if (on) d else null;
            self.trace_listing = listing;
            self.trace_label = label;
            return true;
        }
        const local = eq(t[1].text, "listing");
        var i: usize = if (local) 2 else 1;
        if (local) {
            if (t[i].tag == .semicolon or t[i].tag == .eof) {
                self.open = true;
                return true;
            }
            if (t[i].tag == .name and (eq(t[i].text, "close") or eq(t[i].text, "off"))) {
                if (t[i + 1].tag != .semicolon and t[i + 1].tag != .eof) return d.fail(error.ParseError, t[i].line, "ODS LISTING: unexpected option after {s}", .{t[i].text});
                self.open = false;
                self.destination = .all;
                self.destination_kept = null;
                return true;
            }
        }
        if (t[i].tag != .name) return false;
        const select = eq(t[i].text, "select");
        if (!select and !eq(t[i].text, "exclude")) return false;
        i += 1;
        if (i >= t.len or t[i].tag != .name) return d.fail(error.ParseError, 0, "ODS: expected selection name, ALL or NONE", .{});
        const target = if (local) &self.destination else &self.overall;
        const kept = if (local) &self.destination_kept else &self.overall_kept;
        if (eq(t[i].text, "all") or eq(t[i].text, "none")) {
            if (t[i + 1].tag != .semicolon and t[i + 1].tag != .eof) return d.fail(error.ParseError, t[i].line, "ODS: ALL and NONE must appear alone", .{});
            target.* = if (select == eq(t[i].text, "all")) .all else .none;
            kept.* = null;
            return true;
        }
        var names: std.ArrayList([]const u8) = .empty;
        var persistent: std.ArrayList([]const u8) = .empty;
        while (i < t.len and t[i].tag != .semicolon and t[i].tag != .eof) {
            if (t[i].tag != .name) return d.fail(error.ParseError, t[i].line, "ODS: expected output object name or path", .{});
            var name = t[i].text;
            var path = try pathPart(a, name);
            i += 1;
            while (i < t.len and t[i].tag == .dot) {
                i += 1;
                if (i >= t.len or t[i].tag != .name) return d.fail(error.ParseError, 0, "ODS: expected object name after dot", .{});
                name = t[i].text;
                path = try std.fmt.allocPrint(a, "{s}.{s}", .{ path, try pathPart(a, name) });
                i += 1;
            }
            if (!known(name)) {
                diag.markGap();
                return d.fail(error.ParseError, 0, "ODS: unsupported selection object {s}", .{name});
            }
            try names.append(a, path);
            // `name(PERSIST)`: the name outlives the step. Real SAS 9.4 keeps
            // it through later steps and adds it to a later list of the same
            // kind (`ods select Moments(persist); ...; ods select Quantiles;`
            // selects both in the next step and Moments alone after it).
            if (i + 2 < t.len and t[i].tag == .lparen and t[i + 1].tag == .name and eq(t[i + 1].text, "persist") and t[i + 2].tag == .rparen) {
                try persistent.append(a, path);
                i += 3;
            }
        }
        if (kept.*) |earlier| if (earlier.select == select) {
            try names.appendSlice(a, earlier.names);
            try persistent.appendSlice(a, earlier.names);
        };
        kept.* = if (persistent.items.len > 0) .{ .select = select, .names = persistent.items } else null;
        target.* = if (select) .{ .select = names.items } else .{ .exclude = names.items };
        return true;
    }
};

/// ODS trace quotes class levels and variable names that require a SAS name literal.
pub fn pathPart(a: std.mem.Allocator, name: []const u8) ![]const u8 {
    if (@import("functions.zig").isValidName(name)) return name;
    const escaped = try std.mem.replaceOwned(u8, a, name, "'", "''");
    return std.fmt.allocPrint(a, "'{s}'n", .{escaped});
}

const Identity = struct {
    name: []const u8,
    template: []const u8,
    label: ?[]const u8 = null,
};

const identities = [_]Identity{
    .{ .name = "Statistics", .template = "Stat.TTest.Statistics", .label = "Statistics" },
    .{ .name = "ConfLimits", .template = "Stat.TTest.ConfLimits", .label = "Confidence Limits" },
    .{ .name = "TTests", .template = "Stat.TTest.TTests", .label = "T-Tests" },
    .{ .name = "Equality", .template = "Stat.TTest.Equality", .label = "Equality of Variances" },
    .{ .name = "EquivLimits", .template = "Stat.TTest.EquivLimits", .label = "Equivalence Limits" },
    .{ .name = "EquivTests", .template = "Stat.TTest.EquivTests", .label = "Equivalence Tests" },
    .{ .name = "Bootstrap", .template = "Stat.TTest.Bootstrap", .label = "Bootstrap Statistics and Confidence Limits" },
    .{ .name = "CrossoverVarInfo", .template = "Stat.TTest.CrossoverVarInfo", .label = "Crossover Variable Information" },
    .{ .name = "VarInformation", .template = "base.corr.VarInfo", .label = "Variables Information" },
    .{ .name = "Sscp", .template = "base.corr.Matrix", .label = "SSCP Matrix" },
    .{ .name = "Csscp", .template = "base.corr.Matrix", .label = "CSSCP Matrix" },
    .{ .name = "Cov", .template = "base.corr.Matrix", .label = "Covariance Matrix" },
    .{ .name = "SimpleStats", .template = "base.corr.UniStat", .label = "Simple Statistics" },
    .{ .name = "CronbachAlpha", .template = "base.corr.Alpha", .label = "Cronbach Coefficient Alpha" },
    .{ .name = "CronbachAlphaDel", .template = "base.corr.AlphaDel", .label = "Cronbach Coefficient Alpha with Deleted Variable" },
    .{ .name = "PearsonCorr", .template = "base.corr.StackedMatrix", .label = "Pearson Correlations" },
    .{ .name = "SpearmanCorr", .template = "base.corr.StackedMatrix", .label = "Spearman Correlations" },
    .{ .name = "KendallCorr", .template = "base.corr.StackedMatrix", .label = "Kendall Correlations" },
    .{ .name = "HoeffdingCorr", .template = "base.corr.StackedMatrix", .label = "Hoeffding Correlations" },
    .{ .name = "FisherPearsonCorr", .template = "base.corr.FisherPearsonCorr" },
    .{ .name = "FisherSpearmanCorr", .template = "base.corr.FisherSpearmanCorr" },
    .{ .name = "PartialCsscp", .template = "base.corr.Matrix", .label = "Partial CSSCP Matrix" },
    .{ .name = "PartialCov", .template = "base.corr.Matrix", .label = "Partial Covariance Matrix" },
    .{ .name = "PartialPearsonCorr", .template = "base.corr.StackedMatrix", .label = "Pearson Partial Correlations" },
    .{ .name = "PartialSpearmanCorr", .template = "base.corr.StackedMatrix", .label = "Spearman Partial Correlations" },
    .{ .name = "PartialKendallCorr", .template = "base.corr.StackedMatrix", .label = "Kendall Partial Correlations" },
    .{ .name = "FisherPearsonPartialCorr", .template = "base.corr.FisherPearsonPartialCorr" },
    .{ .name = "FisherSpearmanPartialCorr", .template = "base.corr.FisherSpearmanPartialCorr" },
    .{ .name = "Moments", .template = "base.univariate.Moments", .label = "Moments" },
    .{ .name = "BasicMeasures", .template = "base.univariate.Measures", .label = "Basic Measures of Location and Variability" },
    .{ .name = "Modes", .template = "base.univariate.Modes", .label = "Modes" },
    .{ .name = "BasicIntervals", .template = "base.univariate.ConfLimits", .label = "Basic Confidence Limits" },
    .{ .name = "TestsForLocation", .template = "base.univariate.Location", .label = "Tests For Location" },
    .{ .name = "LocationCounts", .template = "base.univariate.LocCount", .label = "Location Counts" },
    .{ .name = "TestsForNormality", .template = "base.univariate.Normal", .label = "Tests For Normality" },
    .{ .name = "TrimmedMeans", .template = "base.univariate.Trim", .label = "Trimmed Means" },
    .{ .name = "WinsorizedMeans", .template = "base.univariate.Wins", .label = "Winsorized Means" },
    .{ .name = "RobustScale", .template = "base.univariate.Robustscale", .label = "Robust Measures of Scale" },
    .{ .name = "Quantiles", .template = "base.univariate.Quantiles", .label = "Quantiles" },
    .{ .name = "MissingValues", .template = "base.univariate.Missings", .label = "Missing Values" },
    .{ .name = "ExtremeObs", .template = "base.univariate.ExtObs", .label = "Extreme Observations" },
    .{ .name = "ExtremeValues", .template = "base.univariate.ExtVal", .label = "Extreme Values" },
    .{ .name = "Frequencies", .template = "base.univariate.Frequency", .label = "Frequencies" },
    .{ .name = "ParameterEstimates", .template = "base.univariate.FitParms", .label = "Parameter Estimates" },
    .{ .name = "GoodnessOfFit", .template = "base.univariate.FitGood", .label = "Goodness of Fit" },
    .{ .name = "HistogramBins", .template = "base.univariate.Bins", .label = "Bin Midpoints" },
    .{ .name = "Bins", .template = "base.univariate.BinPercents", .label = "Histogram Bins" },
    .{ .name = "FitQuantiles", .template = "base.univariate.FitQuant", .label = "Quantiles" },
};

// PROC FREQ objects the listing routes (names, labels and templates from ODS
// TRACE in SAS 9.4 M9). KappaStatistics, PlCorr and PlCorrTest are labelled per
// table by their producers.
const freq_identities = [_]Identity{
    .{ .name = "NLevels", .template = "Base.Freq.NLevels" },
    .{ .name = "OneWayFreqs", .template = "Base.Freq.OneWayFreqs", .label = "One-Way Frequencies" },
    .{ .name = "OneWayChiSq", .template = "Base.Freq.StatFactoid", .label = "One-Way Chi-Square Test" },
    .{ .name = "OneWayLRChiSq", .template = "Base.Freq.StatFactoid", .label = "One-Way Likelihood Ratio Chi-Square Test" },
    .{ .name = "CrossTabFreqs", .template = "Base.Freq.CrossTabFreqs", .label = "Cross-Tabular Freq Table" },
    .{ .name = "List", .template = "Base.Freq.List", .label = "LIST Frequencies" },
    .{ .name = "CrossList", .template = "Base.Freq.CrossList", .label = "Crosstabulation Table" },
    .{ .name = "ChiSq", .template = "Base.Freq.ChiSq", .label = "Chi-Square Tests" },
    .{ .name = "FishersExact", .template = "Base.Freq.ChisqExactFactoid", .label = "Fisher's Exact Test" },
    .{ .name = "PearsonChiSq", .template = "Base.Freq.ChisqExactFactoid", .label = "Pearson Chi-Square Test" },
    .{ .name = "LRChiSq", .template = "Base.Freq.ChisqExactFactoid", .label = "Likelihood Ratio Chi-Square Test" },
    .{ .name = "MHChiSq", .template = "Base.Freq.ChisqExactFactoid", .label = "Mantel-Haenszel Chi-Square Test" },
    .{ .name = "OddsRatioExactCL", .template = "Base.Freq.StatFactoid", .label = "Exact Confidence Limits for the Odds Ratio" },
    .{ .name = "RelRisk1ExactCL", .template = "Base.Freq.StatFactoid", .label = "Exact Confidence Limits for the Relative Risk (Column 1)" },
    .{ .name = "RelRisk2ExactCL", .template = "Base.Freq.StatFactoid", .label = "Exact Confidence Limits for the Relative Risk (Column 2)" },
    .{ .name = "Measures", .template = "Base.Freq.Measures", .label = "Measures of Association" },
    .{ .name = "RelativeRisks", .template = "Base.Freq.RelativeRisks", .label = "Relative Risk Estimates" },
    .{ .name = "RiskDiffCol1", .template = "Base.Freq.RiskDiff", .label = "Column 1 Risk Estimates" },
    .{ .name = "RiskDiffCol2", .template = "Base.Freq.RiskDiff", .label = "Column 2 Risk Estimates" },
    .{ .name = "TrendTest", .template = "Base.Freq.StatFactoid", .label = "Trend Test" },
    .{ .name = "JTTest", .template = "Base.Freq.StatFactoid", .label = "Jonckheere-Terpstra Test" },
    .{ .name = "McNemarsTest", .template = "Base.Freq.AgreeTests", .label = "McNemar's Test" },
    .{ .name = "SymmetryTest", .template = "Base.Freq.AgreeTests", .label = "Symmetry Test" },
    .{ .name = "KappaStatistics", .template = "Base.Freq.Agree", .label = "Kappa Statistics" },
    .{ .name = "CMH", .template = "Base.Freq.CMH", .label = "Cochran-Mantel-Haenszel Statistics" },
    .{ .name = "CommonRelRisks", .template = "Base.Freq.CommonRelRisks", .label = "Common Relative Risk Estimates" },
    .{ .name = "BreslowDayTest", .template = "Base.Freq.StatFactoid", .label = "Breslow-Day Test" },
    .{ .name = "OverallKappa", .template = "Base.Freq.Agree", .label = "Overall Kappa Coefficient" },
    .{ .name = "OverallKappas", .template = "Base.Freq.Agree", .label = "Overall Kappa Coefficients" },
    .{ .name = "EqualKappaTest", .template = "Base.Freq.AgreeTests", .label = "Test for Equal Kappas" },
    .{ .name = "EqualKappaTests", .template = "Base.Freq.AgreeTests", .label = "Tests for Equal Kappas" },
    .{ .name = "CochransQ", .template = "Base.Freq.AgreeTests", .label = "Cochran's Q" },
    .{ .name = "Binomial", .template = "Base.Freq.BinomialStatFactoid", .label = "Binomial Proportion" },
    .{ .name = "BinomialTest", .template = "Base.Freq.BinomialStatFactoid", .label = "Binomial Proportion Test" },
    .{ .name = "BinomialCLs", .template = "Base.Freq.BinomialCLs", .label = "Binomial Confidence Limits" },
    .{ .name = "BinomialEquiv", .template = "Base.Freq.NoninfTest", .label = "Binomial Equivalence Analysis" },
    .{ .name = "BinomialEquivTest", .template = "Base.Freq.EquivTest", .label = "Binomial Equivalence Test (TOST)" },
    .{ .name = "BinomialEquivLimits", .template = "Base.Freq.EquivLimits", .label = "Binomial Equivalence Limits" },
    .{ .name = "BinomialNoninf", .template = "Base.Freq.NoninfTest", .label = "Binomial Noninferiority Analysis" },
    .{ .name = "BinomialSup", .template = "Base.Freq.NoninfTest", .label = "Binomial Superiority Analysis" },
    .{ .name = "TauB", .template = "Base.Freq.StatFactoid", .label = "Kendall's Tau-b" },
    .{ .name = "TauBTest", .template = "Base.Freq.StatFactoid", .label = "Kendall's Tau-b Test" },
    .{ .name = "Gamma", .template = "Base.Freq.StatFactoid", .label = "Gamma" },
    .{ .name = "GammaTest", .template = "Base.Freq.StatFactoid", .label = "Gamma Test" },
    .{ .name = "TauC", .template = "Base.Freq.StatFactoid", .label = "Stuart's Tau-c" },
    .{ .name = "TauCTest", .template = "Base.Freq.StatFactoid", .label = "Stuart's Tau-c Test" },
    .{ .name = "SomersDCR", .template = "Base.Freq.StatFactoid", .label = "Somers' D C|R" },
    .{ .name = "SomersDCRTest", .template = "Base.Freq.StatFactoid", .label = "Somers' D C|R Test" },
    .{ .name = "SomersDRC", .template = "Base.Freq.StatFactoid", .label = "Somers' D R|C" },
    .{ .name = "SomersDRCTest", .template = "Base.Freq.StatFactoid", .label = "Somers' D R|C Test" },
    .{ .name = "PearsonCorr", .template = "Base.Freq.StatFactoid", .label = "Pearson Correlation Coefficient" },
    .{ .name = "PearsonCorrTest", .template = "Base.Freq.StatFactoid", .label = "Pearson Correlation Test" },
    .{ .name = "SpearmanCorr", .template = "Base.Freq.StatFactoid", .label = "Spearman Correlation Coefficient" },
    .{ .name = "SpearmanCorrTest", .template = "Base.Freq.StatFactoid", .label = "Spearman Correlation Test" },
    .{ .name = "KappaTest", .template = "Base.Freq.KappaTest", .label = "Simple Kappa Test" },
    .{ .name = "WtKappaTest", .template = "Base.Freq.KappaTest", .label = "Weighted Kappa Test" },
    .{ .name = "PlCorr", .template = "Base.Freq.StatFactoid", .label = "Polychoric Correlation" },
    .{ .name = "PlCorrTest", .template = "Base.Freq.StatFactoid", .label = "Polychoric Correlation Test" },
    .{ .name = "PdiffCLs", .template = "Base.Freq.PdiffCLs", .label = "Risk Difference Confidence Limits" },
    .{ .name = "PdiffTest", .template = "Base.Freq.EqualTestFactoid", .label = "Risk Difference Test" },
    .{ .name = "PdiffNoninf", .template = "Base.Freq.NoninfTest", .label = "Noninferiority Analysis for the Risk Difference" },
    .{ .name = "PdiffSup", .template = "Base.Freq.NoninfTest", .label = "Superiority Analysis for the Risk Difference" },
    .{ .name = "PdiffEquiv", .template = "Base.Freq.NoninfTest", .label = "Equivalence Analysis for the Risk Difference" },
    .{ .name = "PdiffEquivTest", .template = "Base.Freq.EquivTest", .label = "Equivalence Test (TOST) for the Risk Difference" },
    .{ .name = "RelativeRiskCLs", .template = "Base.Freq.RelativeRiskCLs", .label = "Relative Risk Confidence Limits" },
    .{ .name = "RelriskTest", .template = "Base.Freq.EqualTestFactoid", .label = "Relative Risk Test" },
    .{ .name = "RelriskNoninf", .template = "Base.Freq.NoninfTest", .label = "Noninferiority Analysis for the Relative Risk" },
    .{ .name = "RelriskEquiv", .template = "Base.Freq.NoninfTest", .label = "Equivalence Analysis for the Relative Risk" },
    .{ .name = "RelriskEquivTest", .template = "Base.Freq.EquivTest", .label = "Equivalence Test (TOST) for the Relative Risk" },
    .{ .name = "OddsRatioCLs", .template = "Base.Freq.ORCLs", .label = "Odds Ratio Confidence Limits" },
    .{ .name = "SenSpec", .template = "Base.Freq.SenSpec", .label = "Sensitivity and Specificity" },
    .{ .name = "RelriskSup", .template = "Base.Freq.NoninfTest", .label = "Superiority Analysis for the Relative Risk" },
    .{ .name = "KappaDetails", .template = "Base.Freq.Agree", .label = "Kappa Details" },
    .{ .name = "WtKappaDetails", .template = "Base.Freq.Agree", .label = "Weighted Kappa Details" },
    .{ .name = "KappaWeights", .template = "Base.Freq.KappaWeights", .label = "Kappa Weights" },
    .{ .name = "CommonPdiff", .template = "Base.Freq.CommonPdiff", .label = "Common Risk Difference Confidence Limits" },
    .{ .name = "CommonPdiffTests", .template = "Base.Freq.CommonPdiffTests", .label = "Common Risk Difference Tests" },
    .{ .name = "StratumWeights", .template = "Base.Freq.StratumWeights", .label = "Stratum Weights" },
    .{ .name = "MantelFleiss", .template = "Base.Freq.StatFactoid", .label = "Mantel-Fleiss Criterion" },
    .{ .name = "QOR", .template = "Base.Freq.QOR", .label = "Q Test" },
    .{ .name = "I2", .template = "Base.Freq.I2", .label = "I-Square" },
    .{ .name = "GailSimonTest", .template = "Base.Freq.GailSimon", .label = "Gail-Simon Test" },
    .{ .name = "PearsonChiSq", .template = "Base.Freq.ChisqExactFactoid", .label = "Pearson Chi-Square Test" },
    .{ .name = "LRChiSq", .template = "Base.Freq.ChisqExactFactoid", .label = "Likelihood Ratio Chi-Square Test" },
    .{ .name = "MHChiSq", .template = "Base.Freq.ChisqExactFactoid", .label = "Mantel-Haenszel Chi-Square Test" },
    .{ .name = "PearsonChiSqMC", .template = "Base.Freq.MCFactoid", .label = "Monte Carlo Estimate for the Exact Test" },
    .{ .name = "LRChiSqMC", .template = "Base.Freq.MCFactoid", .label = "Monte Carlo Estimate for the Exact Test" },
    .{ .name = "MHChiSqMC", .template = "Base.Freq.MCFactoid", .label = "Monte Carlo Estimate for the Exact Test" },
    .{ .name = "FishersExactMC", .template = "Base.Freq.MCFactoid", .label = "Monte Carlo Estimate for the Exact Test" },
    .{ .name = "OneWayChiSqMC", .template = "Base.Freq.MCFactoid", .label = "Monte Carlo Estimate for the Exact Test" },
    .{ .name = "OneWayLRChiSqMC", .template = "Base.Freq.MCFactoid", .label = "Monte Carlo Estimate for the Exact Test" },
    .{ .name = "TauBMC", .template = "Base.Freq.MCFactoid", .label = "Monte Carlo Estimates for the Exact Test" },
    .{ .name = "TauCMC", .template = "Base.Freq.MCFactoid", .label = "Monte Carlo Estimates for the Exact Test" },
    .{ .name = "SomersDCRMC", .template = "Base.Freq.MCFactoid", .label = "Monte Carlo Estimates for the Exact Test" },
    .{ .name = "SomersDRCMC", .template = "Base.Freq.MCFactoid", .label = "Monte Carlo Estimates for the Exact Test" },
    .{ .name = "PearsonCorrMC", .template = "Base.Freq.MCFactoid", .label = "Monte Carlo Estimates for the Exact Test" },
    .{ .name = "SpearmanCorrMC", .template = "Base.Freq.MCFactoid", .label = "Monte Carlo Estimates for the Exact Test" },
    .{ .name = "TrendTestMC", .template = "Base.Freq.MCFactoid", .label = "Monte Carlo Estimates for the Exact Test" },
    .{ .name = "JTTestMC", .template = "Base.Freq.MCFactoid", .label = "Monte Carlo Estimates for the Exact Test" },
    .{ .name = "SymmetryMC", .template = "Base.Freq.MCTest", .label = "Monte Carlo Exact Symmetry Test" },
    .{ .name = "KappaMC", .template = "Base.Freq.MCTest", .label = "Monte Carlo Exact Kappa Test" },
    .{ .name = "WtKappaMC", .template = "Base.Freq.MCTest", .label = "Monte Carlo Exact Weighted Kappa Test" },
    .{ .name = "EqualOddsRatios", .template = "Base.Freq.StatFactoid", .label = "Tests for Homogeneity of Odds Ratios" },
    .{ .name = "CommonOddsRatioCL", .template = "Base.Freq.StatFactoid", .label = "Exact Confidence Limits for the Common Odds Ratio" },
    .{ .name = "CommonOddsRatioTest", .template = "Base.Freq.StatFactoid", .label = "Common Odds Ratio Test" },
    .{ .name = "RowScores", .template = "Base.Freq.RowColScores", .label = "Row Scores" },
    .{ .name = "ColScores", .template = "Base.Freq.RowColScores", .label = "Column Scores" },
};

/// Boundary marks for a listing whose blocks pass through several buffers
/// before they reach the output (PROC FREQ renders statistics into a body
/// that is placed under a header later). While `marking` is on, a producer
/// ends each block with a mark; `Router` then keeps or drops the text between
/// marks and strips every mark. With `marking` off nothing is written, so an
/// unfiltered listing is unchanged.
pub var marking: bool = false;
const mark_open = '\x01';
const mark_close = '\x02';
pub const MarkKind = enum(u8) {
    /// The text since the previous mark is the named output object.
    object = 'O',
    /// Scope of the following objects, `kind:request:scope`: `1:2:Table2` for
    /// a one-way table, `2:2:Table1of2` for a crosstabulation of request 2.
    scope = 'P',
    /// BY-group heading, kept when anything of the group is kept.
    by = 'B',
    /// Statistics header, kept with the first statistics object after it.
    /// Payload `1` when the text already carries the procedure title.
    header = 'H',
    /// The procedure title alone (a table suppressed by TABLES NOPRINT).
    title = 'T',
    /// Sample-size footer of the statistics.
    footer = 'F',
    /// Text between objects that a SELECT list drops and an EXCLUDE list
    /// keeps (the heading of the SCOROUT tables).
    note = 'N',
};
pub fn mark(a: std.mem.Allocator, out: *std.ArrayList(u8), kind: MarkKind, payload: []const u8) !void {
    if (!marking) return;
    try out.append(a, mark_open);
    try out.append(a, @intFromEnum(kind));
    try out.appendSlice(a, payload);
    try out.append(a, mark_close);
}
/// End of the block of output object `name`.
pub fn object(a: std.mem.Allocator, out: *std.ArrayList(u8), name: []const u8) !void {
    try mark(a, out, .object, name);
}
/// As `object` for a second table of the same name in one scope (the risk
/// difference tables of column 2 under RISKDIFF(COLUMN=BOTH)): blocks of one
/// name are otherwise one object.
pub fn objectAgain(a: std.mem.Allocator, out: *std.ArrayList(u8), name: []const u8) !void {
    if (!marking) return;
    try mark(a, out, .object, try std.fmt.allocPrint(a, "+{s}", .{name}));
}
/// As `object`, with a label that depends on the table (ODS TRACE `Label:`).
pub fn objectLabeled(a: std.mem.Allocator, out: *std.ArrayList(u8), name: []const u8, label: []const u8) !void {
    if (!marking) return;
    try mark(a, out, .object, try std.fmt.allocPrint(a, "{s}|{s}", .{ name, label }));
}

/// A graph whose ODS TRACE record the router places among the tables of its
/// scope. SAS 9.4M9 PROC FREQ: the frequency and mosaic plots follow the
/// table of their scope (`after_table`), every other plot the last
/// statistics table of its scope.
pub const GraphTrace = struct {
    /// Table request number and scope (`Table2`, `Table1of2`), as in the
    /// scope marks.
    request: usize,
    scope: []const u8,
    after_table: bool,
    name: []const u8,
    label: ?[]const u8,
    template: ?[]const u8,
    path: []const u8,
};

pub const Router = struct {
    listing: *const Listing,
    /// `Freq` or `Freq.ByGroup2`.
    base: []const u8,
    oneway_title: []const u8,
    twoway_title: []const u8,
    table_objects: []const []const u8,
    graphs: []const GraphTrace = &.{},

    /// Trace the untraced graphs of `request`: those of `scope`, or of every
    /// scope when null; `tables_only` keeps to the ones that follow the table.
    fn traceGraphs(self: Router, a: std.mem.Allocator, done: []bool, request: []const u8, scope: ?[]const u8, tables_only: bool) !void {
        const number = std.fmt.parseInt(usize, request, 10) catch return;
        for (self.graphs, done) |g, *traced| {
            if (traced.* or g.request != number) continue;
            if (scope) |s| if (!eq(s, g.scope)) continue;
            if (tables_only and !g.after_table) continue;
            traced.* = true;
            try self.listing.traceObject(a, g.name, g.label, g.template, g.path);
        }
    }

    /// Returns the routed text, or null when text follows the last mark: a
    /// block that no producer identified cannot be routed.
    pub fn route(self: Router, a: std.mem.Allocator, text: []const u8) !?[]const u8 {
        var out: std.ArrayList(u8) = .empty;
        var scope: []const u8 = "";
        var one_way = false;
        var pending_by: ?[]const u8 = null;
        var pending_header: ?[]const u8 = null;
        var header_titled = false;
        var request: []const u8 = "";
        var titled = false;
        var statistics_kept: usize = 0;
        var traced: std.ArrayList([]const u8) = .empty;
        var carry: []const u8 = "";
        var at: usize = 0;
        const graphs_done = try a.alloc(bool, self.graphs.len);
        @memset(graphs_done, false);
        while (std.mem.indexOfScalarPos(u8, text, at, mark_open)) |open| {
            const close = std.mem.indexOfScalarPos(u8, text, open, mark_close) orelse return null;
            const chunk = try std.mem.concat(a, u8, &.{ carry, text[at..open] });
            carry = "";
            const payload = text[open + 2 .. close];
            at = close + 1;
            switch (@as(MarkKind, @enumFromInt(text[open + 1]))) {
                .scope => {
                    var parts = std.mem.splitScalar(u8, payload, ':');
                    one_way = eq(parts.first(), "1");
                    const number = parts.next() orelse "";
                    // Graphs close the scope they belong to, and a request
                    // whose scope printed nothing.
                    if (!eq(number, request)) try self.traceGraphs(a, graphs_done, request, null, false) else if (!eq(parts.rest(), scope)) try self.traceGraphs(a, graphs_done, request, scope, false);
                    scope = parts.rest();
                    // The procedure title opens each table request once.
                    if (!eq(number, request)) titled = false;
                    request = number;
                    pending_header = null;
                    statistics_kept = 0;
                    traced.clearRetainingCapacity();
                    carry = chunk;
                },
                .by => pending_by = chunk,
                .header => {
                    pending_header = chunk;
                    header_titled = payload.len > 0 and payload[0] == '1';
                    statistics_kept = 0;
                },
                .title => {
                    titled = true;
                    carry = chunk;
                },
                .note => {
                    if (!self.listing.selecting()) carry = chunk;
                },
                .footer => {
                    if (statistics_kept > 0 and !self.listing.selecting()) try out.appendSlice(a, chunk);
                },
                .object => {
                    const again = payload.len > 0 and payload[0] == '+';
                    const named = payload[@intFromBool(again)..];
                    const bar = std.mem.indexOfScalar(u8, named, '|');
                    const name = if (bar) |i| named[0..i] else named;
                    const path = if (scope.len > 0) try std.fmt.allocPrint(a, "{s}.{s}.{s}", .{ self.base, scope, name }) else try std.fmt.allocPrint(a, "{s}.{s}", .{ self.base, name });
                    var is_table = false;
                    for (self.table_objects) |table| is_table = is_table or eq(table, name);
                    if (!self.listing.accepts(path)) {
                        if (is_table) try self.traceGraphs(a, graphs_done, request, scope, true);
                        continue;
                    }
                    if (pending_by) |heading| {
                        try out.appendSlice(a, heading);
                        pending_by = null;
                    }
                    if (!is_table) {
                        // Statistics without their table still open with the
                        // procedure title the table would have carried.
                        const needs_title = !titled and !(pending_header != null and header_titled);
                        if (needs_title) try out.appendSlice(a, if (one_way) self.oneway_title else self.twoway_title);
                        if (pending_header) |header| {
                            try out.appendSlice(a, header);
                            pending_header = null;
                        }
                        statistics_kept += 1;
                    }
                    titled = true;
                    try out.appendSlice(a, chunk);
                    var seen = false;
                    for (traced.items) |old| seen = seen or eq(old, path);
                    if (!seen or again) {
                        try traced.append(a, path);
                        const known_object = freqIdentity(name);
                        try self.listing.traceObject(a, name, if (bar) |i| named[i + 1 ..] else if (known_object) |o| o.label else null, if (known_object) |o| o.template else null, path);
                    }
                    if (is_table) try self.traceGraphs(a, graphs_done, request, scope, true);
                },
            }
        }
        if (std.mem.trim(u8, text[at..], " \n").len != 0) return null;
        for (self.graphs, graphs_done) |g, graph_traced| {
            if (!graph_traced) try self.listing.traceObject(a, g.name, g.label, g.template, g.path);
        }
        try out.appendSlice(a, carry);
        try out.appendSlice(a, text[at..]);
        return out.items;
    }
};
fn freqIdentity(name: []const u8) ?Identity {
    for (freq_identities) |obj| if (eq(name, obj.name)) return obj;
    return null;
}

fn identity(name: []const u8) ?Identity {
    for (identities) |obj| if (eq(name, obj.name)) return obj;
    return null;
}
// SAS/STAT15.4 physical pp.7267-7269. NPAR producers supply truthful names
// and paths directly; template names are omitted until independently verified.
const npar_names=[_][]const u8{"DSCF","KSExactTest","RMDDeviations","RMDTest","FPPlacements","FPTest","VarInfo","ABScores","ABTest","ABAnalysis","STScores","STTest","STAnalysis","KlotzScores","KlotzTest","KlotzAnalysis","MoodScores","MoodTest","MoodAnalysis","ConoverScores","ConoverTest","ConoverAnalysis","DataScores","DataScoresTest","DataScoresAnalysis","ClassMeans","ANOVA","WilcoxonScores","WilcoxonTest","KruskalWallisTest","MedianScores","MedianTest","MedianAnalysis","VWScores","VWTest","VWAnalysis","SavageScores","SavageTest","SavageAnalysis","KSTest","KSStats","KS2Stats","CVMTest","CVMStats","KuiperTest","KuiperStats","HodgesLehmann","StrataInfo","StrataMethod","WilcoxonStrata","WilcoxonStrataTest","MedianStrata","MedianStrataTest","VWStrata","VWStrataTest","SavageStrata","SavageStrataTest","DataScoresStrata","DataScoresStrataTest"};
// SAS/STAT 15.4 Table 35.2 (PDF p.2168): the default PROC CANDISC tables;
// the procedure filters each one through `Listing.accepts`.
const candisc_names = [_][]const u8{ "Counts", "NObs", "Levels", "MultStat", "CanCorr", "TStruc", "BStruc", "PStruc", "TCoef", "PCoef", "RCoef", "CanonicalMeans" };
fn known(name: []const u8) bool {
    if (@import("stat/mixed_ods_route.zig").known(name)) return true;
    for (candisc_names) |n| if (eq(name, n)) return true;
    for(npar_names) |n| if(eq(name,n)) return true;
    if (@import("stat/genmod_ods.zig").known(name)) return true;
    if (freqIdentity(name) != null) return true;
    if (eq(name, "Position")) return true; // STAT-CONTENTS-001: PROC CONTENTS VARNUM table
    if (@import("stat/calis_groups.zig").known(name)) return true; // STAT-CALIS-003
    return identity(name) != null or @import("stat/graph_ods.zig").known(name);
}

fn traceRecord(a: std.mem.Allocator, name: []const u8, label: ?[]const u8, template: ?[]const u8, path: []const u8, label_path: ?[]const u8) ![]const u8 {
    const label_line = if (label) |v| try std.fmt.allocPrint(a, "Label:      {s}\n", .{v}) else "";
    const template_line = if (template) |v| try std.fmt.allocPrint(a, "Template:   {s}\n", .{v}) else "";
    const label_path_line = if (label_path) |v| try std.fmt.allocPrint(a, "\nLabel Path: {s}", .{v}) else "";
    return std.fmt.allocPrint(a, "Output Added:\n-------------\nName:       {s}\n{s}{s}Path:       {s}{s}\n-------------", .{ name, label_line, template_line, path, label_path_line });
}

/// One quoted segment of an ODS label path.
pub fn labelPart(a: std.mem.Allocator, text: []const u8) ![]const u8 {
    return std.fmt.allocPrint(a, "'{s}'", .{try std.mem.replaceOwned(u8, a, text, "'", "''")});
}

/// A table's listing text can be suppressed after its numerical and typed ODS
/// production. The caller sets each boundary explicitly; no listing text is parsed.
pub const Tables = struct {
    selection: ?*const Listing = null,
    prefix: []const u8 = "",
    /// The label path of `prefix`, each segment quoted: for
    /// `Univariate.ByGroup1.x` it is `'The Univariate Procedure'.'g=0'.'x'`.
    labels: []const u8 = "",
    /// PROC UNIVARIATE under WEIGHT: SAS 9.4M9 ODS TRACE labels these tables
    /// "Weighted Moments", "Weighted Quantiles", "Weighted Frequencies", ...
    weighted: bool = false,

    pub fn finish(self: Tables, a: std.mem.Allocator, out: *std.ArrayList(u8), start: usize, name: []const u8) !void {
        try self.section(a, out, start, name, true);
    }

    pub fn section(self: Tables, a: std.mem.Allocator, out: *std.ArrayList(u8), start: usize, name: []const u8, first: bool) !void {
        if (out.items.len == start) return;
        const selection = self.selection orelse return;
        if (!selection.filtered() and selection.trace == null) return;
        const path = try std.fmt.allocPrint(a, "{s}.{s}", .{ self.prefix, name });
        if (!selection.accepts(path)) {
            out.shrinkRetainingCapacity(start);
            return;
        }
        if (first) if (selection.trace) |d| {
            const obj = identity(name) orelse return;
            var label = obj.label;
            if (self.weighted and label != null) for ([_][]const u8{ "Moments", "BasicMeasures", "BasicIntervals", "TestsForLocation", "Quantiles", "Frequencies" }) |weighted_name| {
                if (std.mem.eql(u8, name, weighted_name)) label = try std.fmt.allocPrint(a, "Weighted {s}", .{label.?});
            };
            var label_path: ?[]const u8 = null;
            if (selection.trace_label) {
                if (self.labels.len == 0) {
                    diag.markGap();
                    return d.fail(error.ExecError, 0, "ODS TRACE ON / LABEL is not implemented for output object {s}", .{path});
                }
                // A table without a label takes its parent path as the last
                // segment (SAS 9.4: 'The Corr Procedure'.'g=0'.'Corr.ByGroup1').
                label_path = try std.fmt.allocPrint(a, "{s}.{s}", .{ self.labels, try labelPart(a, label orelse self.prefix) });
            }
            const record = try traceRecord(a, obj.name, label, obj.template, path, label_path);
            if (selection.trace_listing) {
                try out.insertSlice(a, start, try std.fmt.allocPrint(a, "\n{s}\n", .{record}));
            } else try d.plainLine(record);
        };
    }
};

test "wantsGraph follows the SELECT and EXCLUDE lists by graph name" {
    const fit = [_][]const u8{ "FitPlot", "ResidualPlot" };
    var l: Listing = .{};
    try std.testing.expect(l.wantsGraph(&fit) and l.wantsGraph(&.{}));
    l.overall = .none;
    try std.testing.expect(!l.wantsGraph(&fit) and !l.wantsGraph(&.{}));
    l.overall = .{ .exclude = &.{"fitplot"} };
    try std.testing.expect(l.wantsGraph(&fit) and l.wantsGraph(&.{}) and !l.wantsGraph(&.{"FitPlot"}));
    l.overall = .{ .exclude = &.{ "Reg.MODEL1.Fit.y.FitPlot", "ResidualPlot" } };
    try std.testing.expect(!l.wantsGraph(&fit));
    l.overall = .{ .select = &.{"ParameterEstimates"} };
    try std.testing.expect(!l.wantsGraph(&fit) and l.wantsGraph(&.{}));
    l.overall = .{ .select = &.{ "ParameterEstimates", "Loess.FitPlot" } };
    try std.testing.expect(l.wantsGraph(&fit));
    l.destination = .none;
    try std.testing.expect(!l.wantsGraph(&fit));
}
