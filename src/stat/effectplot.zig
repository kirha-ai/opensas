//! STAT-COMMON-024 — the shared EFFECTPLOT statement (S154 ch.20, physical
//! PDF pp.444–472): one parser, the documented defaults (Table 20.16 default
//! plot-type, GRIDSIZE=200 for curves, ALPHA=0.05, EXTEND=0, AT MEAN), the
//! applicability checks SAS 9.4 performs, and the FIT plot data (the rows ODS
//! OUTPUT FitPlot= holds: _LCLM, _UCLM, _XCONT1, _PREDICTED).
//!
//! Verified against SAS 9.4 (PROC GENMOD DIST=NORMAL, ODS OUTPUT FitPlot=):
//! the grid is n equally spaced X values from min-e to max+e with
//! e = EXTEND*range/2; covariates not on the X axis sit at their mean (or the
//! AT keyword / single AT number); the CLM band is the Wald z band
//! xb ± z(1-α/2)·sqrt(x'Vx), drawn by default for FIT.
//!
//! ponytail: everything else the statement can ask for (CLASS covariates,
//! SLICEBY=/PLOTBY= panels, several AT values, OBS, CLI, ILINK/LINK scales,
//! the BOX/CONTOUR/INTERACTION/MOSAIC/SLICEFIT data, and rendering any graph)
//! is reported to the consumer as `unimplemented`, never approximated.
const std = @import("std");
const diag = @import("../diag.zig");
const lex = @import("../lexer.zig");
const fns = @import("../functions.zig");
const A = std.mem.Allocator;
const Token = lex.Token;
const eq = std.ascii.eqlIgnoreCase;

pub const PlotType = enum { box, contour, fit, interaction, mosaic, slicefit };
pub const Stat = enum { mean, min, max, midrange };
pub const AtValue = union(enum) { stat: Stat, numbers: []const f64 };
pub const At = struct { name: []const u8, value: AtValue };

pub const Spec = struct {
    line: usize = 0,
    /// null: the Table 20.16 default plot-type (see `defaultType`).
    plot_type: ?PlotType = null,
    x: []const []const u8 = &.{},
    y: ?[]const u8 = null,
    sliceby: ?[]const u8 = null,
    plotby: ?[]const u8 = null,
    alpha: f64 = 0.05,
    gridsize: ?usize = null,
    extend: f64 = 0,
    noclm: bool = false,
    nolimits: bool = false,
    at_default: Stat = .mean,
    at: []const At = &.{},
    /// Valid options this implementation does not compute, by name, in source order.
    unimplemented: []const []const u8 = &.{},

    /// Every variable the statement names (for the consumer's existence check).
    pub fn variables(s: Spec, a: A) ![]const []const u8 {
        var list: std.ArrayList([]const u8) = .empty;
        try list.appendSlice(a, s.x);
        if (s.y) |v| try list.append(a, v);
        if (s.sliceby) |v| try list.append(a, v);
        if (s.plotby) |v| try list.append(a, v);
        for (s.at) |item| try list.append(a, item.name);
        return list.items;
    }
};

/// Plot-types each procedure accepts (SAS 9.4 syntax error lists). GENMOD
/// omits MOSAIC (verified: "expecting one of ... BOX, CONTOUR, FIT,
/// INTERACTION, SLICEFIT").
pub const genmod_types = [_]PlotType{ .box, .contour, .fit, .interaction, .slicefit };

/// SAS 9.4's option list for FIT (from its 22-322 message, GENMOD).
const fit_options = "ALPHA, AT, ATLENGTH, ATORDER, CLI, CLM, EXTEND, GRIDSIZE, ILINK, INDIVIDUAL, LIMITS, LINK, MOFF, NCOLS, NOCLI, NOCLM, NOLIMITS, NOOBS, NOOFFSET, NROWS, OBS, PLOTBYLENGTH, PREDLABEL, SMOOTH, UNPACK, YRANGE";

fn at(t: []const Token, i: usize, tag: lex.Tag) bool {
    return i < t.len and t[i].tag == tag;
}
fn kw(t: []const Token, i: usize, text: []const u8) bool {
    return at(t, i, .name) and eq(t[i].text, text);
}
fn ln(t: []const Token, i: usize) usize {
    return if (i < t.len) t[i].line else if (t.len > 0) t[t.len - 1].line else 0;
}
fn upper(a: A, s: []const u8) ![]const u8 {
    return std.ascii.allocUpperString(a, s);
}

/// Parse one EFFECTPLOT statement. `t` runs from the EFFECTPLOT keyword up to
/// (not including) its semicolon. User errors carry SAS 9.4's own messages.
pub fn parse(a: A, diags: *diag.Diagnostics, t: []const Token, allowed: []const PlotType) diag.Error!Spec {
    var s: Spec = .{ .line = ln(t, 0) };
    var unimpl: std.ArrayList([]const u8) = .empty;
    var ats: std.ArrayList(At) = .empty;
    var i: usize = 1;
    if (at(t, i, .name)) {
        const pt = std.meta.stringToEnum(PlotType, try std.ascii.allocLowerString(a, t[i].text));
        var ok = false;
        if (pt) |p| for (allowed) |q| {
            if (q == p) ok = true;
        };
        if (!ok) {
            var list: std.ArrayList(u8) = .empty;
            try list.appendSlice(a, "Syntax error, expecting one of the following: ;, /");
            for (allowed) |q| try list.print(a, ", {s}", .{try upper(a, @tagName(q))});
            try list.append(a, '.');
            try diags.numberedError("22-322", list.items);
            try diags.numberedError("76-322", "Syntax error, statement will be ignored.");
            return error.ParseError;
        }
        s.plot_type = pt.?;
        i += 1;
        if (at(t, i, .lparen)) {
            i += 1;
            var xs: std.ArrayList([]const u8) = .empty;
            while (i < t.len and !at(t, i, .rparen)) {
                if (!at(t, i, .name) or !at(t, i + 1, .eq) or !at(t, i + 2, .name))
                    return diags.fail(error.ParseError, ln(t, i), "EFFECTPLOT: invalid plot-definition option {s}", .{if (i < t.len) t[i].text else "<end>"});
                const key = t[i].text;
                i += 2;
                if (eq(key, "x")) {
                    try xs.append(a, t[i].text);
                    i += 1;
                    // SAS 9.4 (verified, FIT): `fit(x=x z)` -> ERROR 79-322: Expecting a *.
                    // A CLASS crossing (X=A*B) is not implemented.
                    if (at(t, i, .name) and !at(t, i + 1, .eq)) {
                        if (s.plot_type == .fit or s.plot_type == .slicefit or s.plot_type == .contour) {
                            try diags.numberedError("79-322", "Expecting a *.");
                            return error.ParseError;
                        }
                        try unimpl.append(a, "X= effect lists");
                        while (at(t, i, .name) and !at(t, i + 1, .eq)) i += 1;
                    }
                    if (at(t, i, .star)) {
                        try unimpl.append(a, "X= crossed effects");
                        while (at(t, i, .star) or (at(t, i, .name) and !at(t, i + 1, .eq))) i += 1;
                    }
                } else if (eq(key, "y")) {
                    s.y = t[i].text;
                    i += 1;
                } else if (eq(key, "sliceby")) {
                    s.sliceby = t[i].text;
                    i += 1;
                } else if (eq(key, "plotby") or eq(key, "plotbyrow") or eq(key, "plotbycol")) {
                    s.plotby = t[i].text;
                    i += 1;
                } else return diags.fail(error.ParseError, ln(t, i), "EFFECTPLOT: invalid plot-definition option {s}", .{key});
                if (at(t, i, .comma)) i += 1;
            }
            if (!at(t, i, .rparen)) return diags.fail(error.ParseError, ln(t, i), "EFFECTPLOT: a closing parenthesis is missing", .{});
            i += 1;
            s.x = xs.items;
        }
    }
    if (i < t.len and !at(t, i, .slash)) return diags.fail(error.ParseError, ln(t, i), "EFFECTPLOT: unexpected {s}", .{t[i].text});
    if (at(t, i, .slash)) i += 1;
    while (i < t.len) {
        if (!at(t, i, .name)) return diags.fail(error.ParseError, ln(t, i), "EFFECTPLOT: unexpected {s}", .{t[i].text});
        const name = try std.ascii.allocLowerString(a, t[i].text);
        i += 1;
        if (eq(name, "gridsize")) {
            if (!at(t, i, .eq) or !at(t, i + 1, .number)) return diags.fail(error.ParseError, ln(t, i), "EFFECTPLOT: GRIDSIZE= needs a value", .{});
            const n = std.fmt.parseInt(i64, t[i + 1].text, 10) catch {
                // SAS 9.4 (verified for 2.5): ERROR 22-322 plus range messages.
                try diags.numberedError("22-322", "Expecting an integer constant.");
                return error.ParseError;
            };
            if (n < 2) return diags.fail(error.ParseError, ln(t, i), "The parameter value {d} is less than the minimum allowed value of 2.", .{n});
            s.gridsize = @intCast(n);
            i += 2;
        } else if (eq(name, "alpha")) {
            if (!at(t, i, .eq) or !at(t, i + 1, .number)) return diags.fail(error.ParseError, ln(t, i), "EFFECTPLOT: ALPHA= needs a value", .{});
            const v = std.fmt.parseFloat(f64, t[i + 1].text) catch return diags.fail(error.ParseError, ln(t, i), "EFFECTPLOT: invalid ALPHA= value", .{});
            if (!(v > 0 and v < 1)) return diags.fail(error.ParseError, ln(t, i), "The parameter value {s} is not within the required range of 0 and 1.", .{t[i + 1].text});
            s.alpha = v;
            i += 2;
        } else if (eq(name, "extend")) {
            if (at(t, i, .eq) and at(t, i + 1, .number)) {
                s.extend = std.fmt.parseFloat(f64, t[i + 1].text) catch return diags.fail(error.ParseError, ln(t, i), "EFFECTPLOT: invalid EXTEND= value", .{});
                i += 2;
            } else if (at(t, i, .eq) and kw(t, i + 1, "data")) {
                try unimpl.append(a, "EXTEND=DATA");
                i += 2;
            } else return diags.fail(error.ParseError, ln(t, i), "EFFECTPLOT: EXTEND= needs a value", .{});
        } else if (eq(name, "noclm")) {
            s.noclm = true;
        } else if (eq(name, "nolimits")) {
            s.nolimits = true;
        } else if (eq(name, "clm")) {
            // FIT draws CLM by default; an explicit CLM changes nothing (verified).
        } else if (eq(name, "at")) {
            if (!at(t, i, .lparen) and !at(t, i, .name)) return diags.fail(error.ParseError, ln(t, i), "EFFECTPLOT: AT needs arguments", .{});
            while (at(t, i, .name) and !at(t, i + 1, .eq)) : (i += 1) {
                const st = std.meta.stringToEnum(Stat, try std.ascii.allocLowerString(a, t[i].text)) orelse {
                    try unimpl.append(a, "AT CLASS keywords");
                    continue;
                };
                s.at_default = st;
            }
            if (at(t, i, .lparen)) {
                i += 1;
                while (at(t, i, .name) and at(t, i + 1, .eq)) {
                    const var_name = t[i].text;
                    i += 2;
                    var nums: std.ArrayList(f64) = .empty;
                    var value: ?AtValue = null;
                    while (i < t.len and !at(t, i, .rparen) and !(at(t, i, .name) and at(t, i + 1, .eq))) : (i += 1) {
                        if (at(t, i, .number) or (at(t, i, .minus) and at(t, i + 1, .number))) {
                            const neg = at(t, i, .minus);
                            if (neg) i += 1;
                            const v = std.fmt.parseFloat(f64, t[i].text) catch return diags.fail(error.ParseError, ln(t, i), "EFFECTPLOT: invalid AT value", .{});
                            try nums.append(a, if (neg) -v else v);
                        } else if (at(t, i, .name)) {
                            if (std.meta.stringToEnum(Stat, try std.ascii.allocLowerString(a, t[i].text))) |st| value = .{ .stat = st } else try unimpl.append(a, "AT TO/BY lists and CLASS levels");
                        } else try unimpl.append(a, "AT CLASS levels");
                    }
                    if (nums.items.len > 0) {
                        if (value != null) try unimpl.append(a, "AT with mixed keywords and numbers");
                        value = .{ .numbers = nums.items };
                    }
                    try ats.append(a, .{ .name = var_name, .value = value orelse return diags.fail(error.ParseError, ln(t, i), "EFFECTPLOT: AT {s}= needs a value", .{var_name}) });
                }
                if (!at(t, i, .rparen)) return diags.fail(error.ParseError, ln(t, i), "EFFECTPLOT: AT needs a closing parenthesis", .{});
                i += 1;
            }
        } else if (isKnownOption(name)) {
            try unimpl.append(a, try upper(a, name));
            // Skip a value: `=v`, `=(…)`, or `(…)`.
            if (at(t, i, .eq)) {
                i += 1;
                if (at(t, i, .lparen)) i = skipParen(t, i) else if (i < t.len) i += 1;
                while (at(t, i, .number) or at(t, i, .comma)) i += 1;
            } else if (at(t, i, .lparen)) i = skipParen(t, i);
        } else {
            if (s.plot_type == .fit or s.plot_type == null) {
                try diags.numberedError("22-322", "Syntax error, expecting one of the following: ;, " ++ fit_options ++ ".");
                try diags.numberedError("202-322", "The option or parameter is not recognized and will be ignored.");
                return error.ParseError;
            }
            // The 22-322 option list for the other plot-types was not captured.
            return diags.fail(error.ParseError, ln(t, i - 1), "EFFECTPLOT: option {s} is not recognized", .{t[i - 1].text});
        }
    }
    s.at = ats.items;
    s.unimplemented = unimpl.items;
    return s;
}

fn skipParen(t: []const Token, start: usize) usize {
    var depth: usize = 0;
    var i = start;
    while (i < t.len) : (i += 1) {
        if (t[i].tag == .lparen) depth += 1;
        if (t[i].tag == .rparen) {
            depth -= 1;
            if (depth == 0) return i + 1;
        }
    }
    return i;
}

/// Table 20.17 / 20.18 option names (any plot-type).
fn isKnownOption(name: []const u8) bool {
    const names = [_][]const u8{ "addcell", "atlen", "atlength", "atorder", "bin", "boxwidth", "cli", "cluster", "clustergrid", "connect", "equal", "ilink", "individual", "limits", "link", "moff", "ncols", "noborder", "nocli", "nocluster", "noconnect", "nolabeloutlier", "noobs", "nooffset", "nrows", "obs", "plotbylen", "plotbylength", "polybar", "predlabel", "smooth", "type", "unpack", "yrange" };
    for (names) |n| if (eq(n, name)) return true;
    return false;
}

/// Table 20.16: the default plot-type for a continuous or binary response.
/// null: no default plot (SAS produces none).
pub fn defaultType(n_class: usize, n_continuous: usize) ?PlotType {
    if (n_class == 1 and n_continuous == 0) return .interaction;
    if (n_class == 2 and n_continuous == 0) return .interaction;
    if (n_class == 0 and n_continuous == 1) return .fit;
    if (n_class == 0 and n_continuous == 2) return .contour;
    if (n_class == 1 and n_continuous == 1) return .slicefit;
    return null;
}

/// The model's covariates as the applicability checks see them.
pub const Model = struct {
    continuous: []const []const u8,
    class: []const []const u8 = &.{},
};

fn member(list: []const []const u8, name: []const u8) bool {
    for (list) |n| if (eq(n, name)) return true;
    return false;
}

/// SAS 9.4 applicability checks, done after the fit (the listing is already
/// printed) and only with ODS Graphics enabled (verified: with graphics off
/// `fit(x=group)` only draws the ODS-graphics WARNING).
pub fn check(diags: *diag.Diagnostics, s: Spec, m: Model) diag.Error!void {
    if (violation(s, m)) |message| return diags.fail(error.ParseError, s.line, "{s}", .{message});
}

/// The SAS 9.4 applicability error `check` would report, if any.
pub fn violation(s: Spec, m: Model) ?[]const u8 {
    const pt = s.plot_type orelse return null;
    switch (pt) {
        .fit, .slicefit, .contour => for (s.x) |x| if (!member(m.continuous, x))
            return "The X= variable must be a continuous variable used in the model.",
        .box, .interaction, .mosaic => for (s.x) |x| if (member(m.continuous, x))
            return "Continuous variables are not allowed in the X= option.",
    }
    return null;
}

/// One FitPlot row (ODS OUTPUT FitPlot= column order: _LCLM, _UCLM, _XCONT1, _PREDICTED).
pub const FitRow = struct { lclm: f64, uclm: f64, x: f64, predicted: f64 };

/// FIT plot data for an identity-link linear predictor. `base` is the design
/// row with every covariate at its fixed value; column `xcol` is replaced by
/// the grid value. `cov` is the p×p row-major covariance of `beta`.
pub fn fitRows(a: A, s: Spec, beta: []const f64, cov: []const f64, base: []const f64, xcol: usize, xmin: f64, xmax: f64) ![]FitRow {
    const p = beta.len;
    const n = s.gridsize orelse 200;
    const e = s.extend * (xmax - xmin) / 2;
    const lo = xmin - e;
    const hi = xmax + e;
    const z = fns.distQuantile(.normal, 1 - s.alpha / 2, &.{}).?;
    const rows = try a.alloc(FitRow, n);
    const v = try a.dupe(f64, base);
    for (rows, 0..) |*r, k| {
        const xv = if (k + 1 == n) hi else lo + @as(f64, @floatFromInt(k)) * (hi - lo) / @as(f64, @floatFromInt(n - 1));
        v[xcol] = xv;
        var xb: f64 = 0;
        for (0..p) |j| xb += v[j] * beta[j];
        var q: f64 = 0;
        for (0..p) |j| for (0..p) |k2| {
            q += v[j] * cov[j * p + k2] * v[k2];
        };
        const se = @sqrt(@max(q, 0));
        r.* = .{ .lclm = xb - z * se, .uclm = xb + z * se, .x = xv, .predicted = xb };
    }
    return rows;
}

/// The fixed value of a covariate that is not on the X axis.
pub fn fixedValue(s: Spec, name: []const u8, mean: f64, min: f64, max: f64) ?f64 {
    var st = s.at_default;
    for (s.at) |item| if (eq(item.name, name)) switch (item.value) {
        .stat => |k| st = k,
        .numbers => |nums| return if (nums.len == 1) nums[0] else null,
    };
    return switch (st) {
        .mean => mean,
        .min => min,
        .max => max,
        .midrange => (min + max) / 2,
    };
}

test {
    _ = @import("effectplot_tests.zig");
}
