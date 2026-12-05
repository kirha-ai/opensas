//! PROC REG `PLOTS(global-plot-options)` (S154 pp. 8550-8553) and the
//! MAXPOINTS= cutoff. No plot is drawn here: the options only decide which
//! requested or default graphs SAS 9.4 would not draw either.
const std = @import("std");
const lex = @import("../lexer.zig");
const diag = @import("../diag.zig");
const proc = @import("../proc.zig");
const reg = @import("reg.zig");
const Value = @import("../value.zig").Value;

/// The global options that change which graphs exist. LABEL, MODELLABEL,
/// UNPACK, UNPACKPANEL, USEALL and STATS= only change a drawn graph.
pub const Globals = struct {
    present: bool = false,
    only: bool = false,
    max: ?usize = null,
    /// p. 8552: the second MAXPOINTS= value; the default stays when omitted.
    heat: usize = 150000,
};

/// An explicit MAXPOINTS= under active graphics: decided per analysis, once the
/// number of observations is known.
pub const Limit = struct { max: usize, heat: usize, only: bool, named: bool, line: usize };

fn at(t: []const lex.Token, i: usize, tag: lex.Tag) bool {
    return i < t.len and t[i].tag == tag;
}
fn kw(t: []const lex.Token, i: usize, s: []const u8) bool {
    return at(t, i, .name) and std.ascii.eqlIgnoreCase(t[i].text, s);
}
fn invalid(cx: proc.ProcCtx, t: []const lex.Token, i: usize, expected: []const u8) diag.Error {
    return cx.diags.fail(error.ParseError, if (i < t.len) t[i].line else 0, "PROC REG PLOTS: syntax error, expecting {s}", .{expected});
}
fn count(cx: proc.ProcCtx, t: []const lex.Token, i: *usize) diag.Error!usize {
    const expected = "an integer constant or NONE";
    if (!at(t, i.*, .number)) return invalid(cx, t, i.*, expected);
    const v = std.fmt.parseFloat(f64, t[i.*].text) catch return invalid(cx, t, i.*, expected);
    if (v != @trunc(v) or !(v < 1e15)) return invalid(cx, t, i.*, expected);
    // SAS 9.4 wording (MAXPOINTS=0).
    if (v < 1) return cx.diags.fail(error.ParseError, t[i.*].line, "The parameter value {d} is less than the minimum allowed value of 1.", .{v});
    i.* += 1;
    return @intFromFloat(v);
}

const statistics = [_][]const u8{ "adjrsq", "aic", "all", "bic", "cp", "coeffvar", "default", "depmean", "edf", "gmsep", "jp", "mse", "nobs", "none", "nparm", "pc", "rsquare", "sbc", "sp", "sse" };
fn statistic(t: []const lex.Token, i: usize) bool {
    for (statistics) |s| if (kw(t, i, s)) return true;
    return false;
}

/// `t[i.*]` is the `(` after PLOTS; leaves `i` after the matching `)`.
pub fn globals(cx: proc.ProcCtx, t: []const lex.Token, i: *usize, g: *Globals) diag.Error!void {
    g.present = true;
    i.* += 1;
    while (!at(t, i.*, .rparen)) {
        if (kw(t, i.*, "only")) {
            g.only = true;
            i.* += 1;
        } else if (kw(t, i.*, "label") or kw(t, i.*, "modellabel") or kw(t, i.*, "unpack") or kw(t, i.*, "unpackpanel") or kw(t, i.*, "useall")) {
            i.* += 1;
        } else if (kw(t, i.*, "maxpoints")) {
            if (!at(t, i.* + 1, .eq)) return invalid(cx, t, i.* + 1, "= after MAXPOINTS");
            i.* += 2;
            g.heat = 150000;
            if (kw(t, i.*, "none")) {
                g.max = std.math.maxInt(usize);
                i.* += 1;
            } else {
                g.max = try count(cx, t, i);
                if (at(t, i.*, .number)) g.heat = try count(cx, t, i);
            }
        } else if (kw(t, i.*, "stats")) {
            if (!at(t, i.* + 1, .eq)) return invalid(cx, t, i.* + 1, "= after STATS");
            i.* += 2;
            if (at(t, i.*, .lparen)) {
                i.* += 1;
                while (statistic(t, i.*)) i.* += 1;
                if (!at(t, i.*, .rparen)) return invalid(cx, t, i.*, "a plot statistic or )");
                i.* += 1;
            } else if (kw(t, i.*, "all") or kw(t, i.*, "default") or kw(t, i.*, "none")) {
                i.* += 1;
            } else return invalid(cx, t, i.*, "(, ALL, DEFAULT or NONE");
        } else return invalid(cx, t, i.*, "), LABEL, MAXPOINTS, MODELLABEL, ONLY, STATS, UNPACK, UNPACKPANEL or USEALL");
    }
    i.* += 1;
}

/// SAS 9.4 runs: points are the observations of one analysis (one model of one
/// BY group, FREQ counted). Above MAXPOINTS= a requested residual or
/// prediction plot is not drawn and SAS warns once per analysis; the default
/// residual and fit plots are still drawn (as heat maps) while the points do
/// not exceed heat-max divided by the number of regressors. A graph SAS draws
/// stays a gap: an error when requested, else the D-035 warning.
pub fn check(cx: proc.ProcCtx, spec: reg.Spec, limit: Limit, groups: anytype, prepared: ?[]const reg.FittedModel) diag.Error!void {
    var missing = false;
    for (groups) |group| for (spec.models, 0..) |model, k| {
        const input = if (prepared) |fits| fits[k].input else try reg.select(cx, spec, model, group.rows);
        var n: f64 = 0;
        for (input.frequencies) |f| n += f;
        if (n == 0) continue; // fitting reports it
        if (n <= @as(f64, @floatFromInt(limit.max))) {
            if (limit.named) return proc.failGap(cx.diags, limit.line, "PROC REG: graphical output is not implemented", .{});
            missing = missing or !limit.only;
        } else {
            const regressors: f64 = @floatFromInt(@max(model.regressors.len, 1));
            const heat_maps = n * regressors <= @as(f64, @floatFromInt(limit.heat));
            try cx.diags.warn(0, "{s} with more than {d} points have been suppressed. Use the PLOTS(MAXPOINTS= ) option in the PROC REG statement to change or override the cutoff.", .{ if (heat_maps) @as([]const u8, "Most ODS graphics") else "ODS graphics", limit.max });
            missing = missing or (heat_maps and !limit.only);
        }
    };
    if (missing) try proc.missingDefaultGraph(cx.diags, 0, "PROC REG: default ODS graphics are not implemented; use ODS GRAPHICS OFF or PLOTS=NONE", .{});
}
