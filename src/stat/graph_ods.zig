//! ODS identities accompany native graph artifacts through listing selection.
const std = @import("std");
const pathPart = @import("../ods_listing.zig").pathPart;
const A = std.mem.Allocator;
pub const Name = enum { CDFPlot, PPPlot, QQPlot, ProbPlot, Histogram, ScatterPlot, FitPlot, IntPlot, MatrixPlot, FreqPlot, CumFreqPlot, DeviationPlot, MosaicPlot, AgreePlot, DiagnosticsPanel, ResidualPlot, RidgePanel, RidgePlot, VIFPlot, OddsRatioPlot, ROCCurve, ROCOverlay, Interval, WilcoxonBoxPlot, FPBoxPlot, EDFPlot, ANOVABoxPlot, MedianPlot, VWBoxPlot, SavageBoxPlot, ABBoxPlot, STBoxPlot, KlotzBoxPlot, MoodBoxPlot, ConoverBoxPlot, DataScoresBoxPlot, ResidualPanel, StudentPanel, PearsonPanel, ResidualByPredicted, StudentByPredicted, PearsonByPredicted, ResidualHistogram, StudentHistogram, PearsonHistogram, ResidualQQplot, StudentQQplot, PearsonQQplot, BoxPlot, LinesPlot, RelRiskPlot, ORPlot, Plots, SSPlots, RiskDiffPlot, KappaPlot, WtKappaPlot };
pub const Object = struct {
    name: Name,
    label: []const u8,
    template: ?[]const u8,
    path: []const u8,
    /// Catalog entry name of a traditional graph (ODS data name GRSEG).
    grseg: ?[]const u8 = null,
};
pub fn known(name: []const u8) bool {
    for (std.meta.tags(Name)) |tag| if (std.ascii.eqlIgnoreCase(@tagName(tag), name)) return true;
    return false;
}
fn prefix(a: A, procedure: []const u8, by: ?usize) ![]const u8 {
    if (by) |group| return std.fmt.allocPrint(a, "{s}.ByGroup{d}", .{ procedure, group });
    return procedure;
}
pub fn univariate(a: A, name: Name, by: ?usize, variable: []const u8, panel: usize) !Object {
    const n = @tagName(name);
    return .{ .name = name, .label = try std.fmt.allocPrint(a, "Panel {d}", .{panel}), .template = try std.fmt.allocPrint(a, "base.univariate.Graphics.{s}", .{n}), .path = try std.fmt.allocPrint(a, "{s}.{s}.{s}.{s}", .{ try prefix(a, "Univariate", by), try pathPart(a, variable), n, n }) };
}
pub fn corr(a: A, name: Name, by: ?usize, label: []const u8) !Object {
    const n = @tagName(name);
    const group = if (name == .ScatterPlot) ".'Scatter Plots'n" else "";
    return .{ .name = name, .label = label, .template = try std.fmt.allocPrint(a, "Base.Corr.Graphics.{s}", .{n}), .path = try std.fmt.allocPrint(a, "{s}{s}.{s}", .{ try prefix(a, "Corr", by), group, n }) };
}
/// `stratum` is the 1-based stratum of a multiway request (path
/// `Table1of2`), 0 for a graph of the whole request.
pub fn freq(a: A, name: Name, by: ?usize, table: usize, stratum: usize, one: bool, dot: bool, stacked: bool) !Object {
    const n = @tagName(name);
    const group = if (one and (name == .FreqPlot or name == .CumFreqPlot)) ".OneWayFreqPlots" else "";
    const title = switch (name) {
        .FreqPlot => "Frequency Plot",
        .CumFreqPlot => "Cumulative Frequency Plot",
        .DeviationPlot => "Deviation Plot",
        .MosaicPlot => "Mosaic Plot",
        .AgreePlot => "Agreement Plot",
        .RelRiskPlot => "Relative Risk Plot",
        .ORPlot => "Odds Ratio Plot",
        .RiskDiffPlot => "Risk Difference Plot",
        .KappaPlot => "Kappa Plot",
        .WtKappaPlot => "Weighted Kappa Plot",
        else => unreachable,
    };
    // M9 uses different templates for different plot layouts. Supply the names
    // verified for bar charts and area plots; other layouts retain name and path.
    const template: ?[]const u8 = switch (name) {
        .MosaicPlot => "Base.Freq.Graphics.MosaicPlot",
        .AgreePlot => "Base.Freq.Graphics.AgreePlot",
        .DeviationPlot => if (dot) null else "Base.Freq.Graphics.OneWayDeviationChart",
        .FreqPlot, .CumFreqPlot => if (dot) null else if (one) "Base.Freq.Graphics.OneWayFreqChart" else if (stacked) "Base.Freq.Graphics.StackedFreqChart" else null,
        // SAS 9.4M9 ODS TRACE.
        .RelRiskPlot => "Base.Freq.Graphics.RelRiskPlot",
        .ORPlot => "Base.Freq.Graphics.ORPlot",
        .RiskDiffPlot => "Base.Freq.Graphics.RiskDiffPlot",
        .KappaPlot => "Base.Freq.Graphics.KappaPlot",
        .WtKappaPlot => "Base.Freq.Graphics.WtKappaPlot",
        else => unreachable,
    };
    const scope = if (stratum == 0) try std.fmt.allocPrint(a, "Table{d}", .{table}) else try std.fmt.allocPrint(a, "Table{d}of{d}", .{ stratum, table });
    const path = try std.fmt.allocPrint(a, "{s}.{s}{s}.{s}", .{ try prefix(a, "Freq", by), scope, group, n });
    return .{ .name = name, .label = title, .template = template, .path = path };
}

/// MIXED native graph names are documented in S154 physical pp.6729-6730.
/// The graph template was not captured in the baseline; do not invent one.
pub fn mixed(a: A, name: Name, by: ?usize, label: []const u8) !Object {
    return .{ .name = name, .label = label, .template = null, .path = try std.fmt.allocPrint(a, "{s}.{s}", .{ try prefix(a, "Mixed", by), @tagName(name) }) };
}
