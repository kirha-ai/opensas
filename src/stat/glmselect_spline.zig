//! PROC GLMSELECT with EFFECT name=SPLINE(...) and MODEL ... / SELECTION=NONE
//! (STAT-COMMON-023 consumer slice). The spline columns come from the shared
//! effect_spline.zig kernel; the least-squares fit from reg_fit.zig (aliased
//! columns get DF 0, as in the real SAS listing where the natural cubic
//! intercept column duplicates the model intercept). The layout is the SAS 9.4
//! reference listing of `proc glmselect; effect s=spline(x / naturalcubic);
//! model y=s / selection=none;` (Least Squares Summary, ANOVA, fit statistics
//! AIC/AICC/SBC of physical pp.4365-4366, parameter estimates).
//! ponytail: only this narrow shape is routed here; any other statement,
//! option, CLASS/BY/FREQ/WEIGHT, a non-spline MODEL effect or a layout the
//! reference does not pin down is a D-009 gap. General SELECTION=NONE and
//! EFFECT adoption belong to STAT-GLMSELECT-012 / STAT-GLMSELECT-003.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const lex = @import("../lexer.zig");
const Value = @import("../value.zig").Value;
const reg_fit = @import("reg_fit.zig");
const es = @import("effect_spline.zig");
const A = std.mem.Allocator;
const Out = std.ArrayList(u8);
const eq = std.ascii.eqlIgnoreCase;

fn at(t: []const lex.Token, i: usize, tag: lex.Tag) bool {
    return i < t.len and t[i].tag == tag;
}
fn kw(t: []const lex.Token, i: usize, text: []const u8) bool {
    return at(t, i, .name) and eq(t[i].text, text);
}
fn gap(cx: proc.ProcCtx, line: usize, comptime text: []const u8, args: anytype) diag.Error {
    return proc.failGap(cx.diags, line, "PROC GLMSELECT: " ++ text, args);
}

/// True when the step has an EFFECT statement of type SPLINE: such a step is
/// handled here (the general GLMSELECT parser still refuses EFFECT).
pub fn wants(t: []const lex.Token) bool {
    var i: usize = 0;
    var start = true;
    while (i < t.len) : (i += 1) {
        if (start and kw(t, i, "effect") and kw(t, i + 3, "spline") and at(t, i + 2, .eq)) return true;
        start = at(t, i, .semicolon);
    }
    return false;
}

const Effect = struct { spec: es.Spec, line: usize };

pub fn run(cx: proc.ProcCtx, out: *Out, t: []const lex.Token) diag.Error!void {
    const a = cx.arena;
    if (cx.graphsOn()) try proc.missingDefaultGraph(cx.diags, 0, "PROC GLMSELECT: graphs under ODS GRAPHICS are not implemented", .{});
    var name: ?[]const u8 = null;
    var i: usize = 2;
    while (i < t.len and !at(t, i, .semicolon)) {
        if (kw(t, i, "data") and at(t, i + 1, .eq) and at(t, i + 2, .name)) {
            if (at(t, i + 3, .dot) or at(t, i + 3, .lparen)) return gap(cx, t[i].line, "a qualified DATA= name or data set options with a spline EFFECT are not implemented", .{});
            name = t[i + 2].text;
            i += 3;
        } else if (kw(t, i, "seed") and at(t, i + 1, .eq) and at(t, i + 2, .number)) {
            // SEED= drives only random partitioning / cross validation, unused here.
            i += 3;
        } else return gap(cx, if (i < t.len) t[i].line else 0, "PROC GLMSELECT option {s} with a spline EFFECT is not implemented", .{if (i < t.len) t[i].text else ""});
    }
    const ds = (if (name) |n| cx.lib.find(n) else proc.lastDataset(cx.lib)) orelse return cx.diags.fail(error.ParseError, 0, "PROC GLMSELECT: input dataset not found", .{});
    var effects: std.ArrayList(Effect) = .empty;
    var defined: std.ArrayList([]const u8) = .empty;
    var model: ?[]const lex.Token = null;
    i += 1;
    while (i < t.len and !at(t, i, .eof)) {
        if (at(t, i, .semicolon)) {
            i += 1;
            continue;
        }
        var end = i;
        while (end < t.len and !at(t, end, .semicolon) and !at(t, end, .eof)) end += 1;
        const line = t[i].line;
        if (kw(t, i, "effect")) {
            const spec = (try es.parse(a, cx.diags, ds, &.{}, defined.items, t[i + 1 .. end], line)) orelse
                return gap(cx, line, "a non-spline EFFECT type together with a spline EFFECT is not implemented", .{});
            try effects.append(a, .{ .spec = spec, .line = line });
            try defined.append(a, spec.name);
        } else if (kw(t, i, "model")) {
            if (model != null) return cx.diags.fail(error.ParseError, line, "PROC GLMSELECT: only one MODEL statement is allowed", .{});
            model = t[i + 1 .. end];
        } else if (kw(t, i, "run") or kw(t, i, "quit")) {
            // step boundary
        } else return gap(cx, line, "statement {s} with a spline EFFECT is not implemented", .{t[i].text});
        i = end + 1;
    }
    const m = model orelse return cx.diags.fail(error.ParseError, 0, "PROC GLMSELECT: MODEL statement required", .{});
    if (!at(m, 0, .name) or !at(m, 1, .eq)) return cx.diags.fail(error.ParseError, if (m.len > 0) m[0].line else 0, "PROC GLMSELECT: invalid MODEL statement", .{});
    const response = ds.indexOf(m[0].text) orelse return cx.diags.fail(error.ParseError, m[0].line, "Variable {s} not found.", .{m[0].text});
    if (ds.columns.items[response].type != .num) return cx.diags.fail(error.ParseError, m[0].line, "PROC GLMSELECT: response variable {s} must be numeric", .{m[0].text});
    var chosen: std.ArrayList(usize) = .empty;
    var j: usize = 2;
    while (j < m.len and !at(m, j, .slash)) : (j += 1) {
        if (!at(m, j, .name)) return gap(cx, m[j].line, "MODEL effects other than spline effect names are not implemented with a spline EFFECT", .{});
        const k = for (effects.items, 0..) |e, k| {
            if (eq(e.spec.name, m[j].text)) break k;
        } else return gap(cx, m[j].line, "MODEL effect {s} is not a spline EFFECT; mixing is not implemented", .{m[j].text});
        if (std.mem.indexOfScalar(usize, chosen.items, k) != null) return gap(cx, m[j].line, "repeated MODEL effect policy is not verified", .{});
        try chosen.append(a, k);
    }
    if (chosen.items.len == 0) return gap(cx, m[0].line, "a MODEL statement without effects is not verified", .{});
    if (!(at(m, j, .slash) and kw(m, j + 1, "selection") and at(m, j + 2, .eq) and kw(m, j + 3, "none") and j + 4 == m.len))
        return gap(cx, m[0].line, "with a spline EFFECT only MODEL ... / SELECTION=NONE is implemented", .{});

    // Design columns over all rows read (SAS places knots from every row with a
    // nonmissing spline variable); rows with a missing response or column are not used.
    const rows = ds.rows.items;
    // Model Information block. Real SAS prints it before the LIST-outside-range
    // ERROR (and nothing for the other EFFECT errors), so it is built first.
    var header: Out = .empty;
    const upper = try std.ascii.allocUpperString(a, ds.name);
    const data_name = if (std.mem.indexOfScalar(u8, upper, '.') != null) upper else try std.fmt.allocPrint(a, "WORK.{s}", .{upper});
    const resp = ds.columns.items[response].name;
    const vw = @max(data_name.len, resp.len, 4) + 4;
    try header.appendSlice(a, "\nThe GLMSELECT Procedure\n\n");
    for ([_][2][]const u8{ .{ "Data Set", data_name }, .{ "Dependent Variable", resp }, .{ "Selection Method", "None" } }) |l| {
        try pad(a, &header, l[0], 18, false);
        try pad(a, &header, l[1], vw, true);
        try header.append(a, '\n');
    }
    for (chosen.items) |k| {
        const s = effects.items[k].spec.spline;
        if (s.method != .list or s.vars.len != 1 or s.separate or s.split) continue;
        for (s.vars) |ci| {
            var lo = std.math.inf(f64);
            var hi = -std.math.inf(f64);
            for (rows) |row| if (!std.math.isNan(row[ci].num)) {
                lo = @min(lo, row[ci].num);
                hi = @max(hi, row[ci].num);
            };
            for (s.method.list) |v| if (v < lo or v > hi) {
                try out.appendSlice(a, header.items);
                break;
            };
        }
    }
    var blocks: std.ArrayList(es.Built) = .empty;
    var p: usize = 1;
    for (chosen.items) |k| {
        const e = effects.items[k];
        const s = e.spec.spline;
        if (s.vars.len != 1 or s.separate or s.split or s.method == .multiscale) return gap(cx, e.line, "parameter rows of a multi-variable, SEPARATE, SPLIT or MULTISCALE spline effect are not implemented", .{});
        if (e.spec.name.len > 9) return gap(cx, e.line, "listing columns for effect names longer than 9 characters are not verified", .{});
        if (s.details) return gap(cx, e.line, "the spline DETAILS tables are not implemented in the GLMSELECT listing", .{});
        const b = (try es.build(a, cx.diags, ds, rows, e.spec.name, s, e.line)).built;
        if (b.p > 9999) return gap(cx, e.line, "more than 9999 spline columns are not supported", .{});
        try blocks.append(a, b);
        p += b.p;
    }
    var used: std.ArrayList(usize) = .empty;
    rows: for (rows, 0..) |row, r| {
        if (std.math.isNan(row[response].num)) continue;
        for (blocks.items) |b| for (0..b.p) |c| if (std.math.isNan(b.at(r, c))) continue :rows;
        try used.append(a, r);
    }
    const n = used.items.len;
    if (n < 2) return gap(cx, 0, "fewer than two usable observations are not verified", .{});
    const x = try a.alloc(f64, n * p);
    const y = try a.alloc(f64, n);
    for (used.items, 0..) |r, u| {
        y[u] = rows[r][response].num;
        x[u * p] = 1;
        var c0: usize = 1;
        for (blocks.items) |b| {
            for (0..b.p) |c| x[u * p + c0 + c] = b.at(r, c);
            c0 += b.p;
        }
    }
    var f = try reg_fit.fit(a, x, y, n, p, null);
    defer f.deinit(a);
    if (f.aliased[0]) return error.ExecError;
    const rank = f.rank;
    if (rank + 2 >= n) return gap(cx, 0, "a model with too few error degrees of freedom for AICC is not verified", .{});
    const ms = f.modelStats(true);
    const nf: f64 = @floatFromInt(n);
    const pf: f64 = @floatFromInt(rank);
    const base = nf * @log(f.sse / nf);
    const sbc0 = nf * @log(f.sst / nf) + @log(nf);
    const sbc1 = base + pf * @log(nf);
    const aic = base + 2 * pf + nf + 2;
    const aicc = base + nf * (nf + pf) / (nf - pf - 2);
    for ([_]f64{ f.sst, sbc0, sbc1, aic, aicc, f.y_mean, ms.ss_model }) |v| if (!(@abs(v) < 1000)) return gap(cx, 0, "display of values of magnitude 1000 or more is not verified", .{});
    for (f.coefficients, f.se) |b, se| if (!(@abs(b) < 1000) or (!std.math.isNan(se) and !(se < 1000))) return gap(cx, 0, "display of parameter estimates of magnitude 1000 or more is not verified", .{});
    if (sbc0 == sbc1) return gap(cx, 0, "an SBC tie between steps is not verified", .{});

    // ---- listing ----
    try out.appendSlice(a, header.items);
    try out.print(a, "\n\nNumber of Observations Read{d:>12}\nNumber of Observations Used{d:>12}\n\n\n", .{ rows.len, n });
    const ne = chosen.items.len + 1;
    const digits = @max(digitsOf(ne), digitsOf(p));
    try out.appendNTimes(a, ' ', (20 + 4 + digits - 10) / 2);
    try out.appendSlice(a, "Dimensions\n\n");
    try out.appendSlice(a, "Number of Effects   ");
    try pad(a, out, try std.fmt.allocPrint(a, "{d}", .{ne}), 4 + digits, true);
    try out.appendSlice(a, "\nNumber of Parameters");
    try pad(a, out, try std.fmt.allocPrint(a, "{d}", .{p}), 4 + digits, true);
    try out.append(a, '\n');
    // Least Squares Summary.
    if (chosen.items.len != 1) return gap(cx, 0, "the Least Squares Summary for several spline effects is not verified", .{});
    const ename = effects.items[chosen.items[0]].spec.name;
    try out.appendSlice(a, "\nThe GLMSELECT Procedure\n\n                  Least Squares Summary\n \n         Effect         Number      Number\n Step    Entered    Effects In    Parms In           SBC \n\n");
    const best1 = sbc1 < sbc0;
    try summary(a, out, 0, "Intercept", 1, 1, sbc0, !best1);
    try out.appendNTimes(a, '-', 57);
    try out.append(a, '\n');
    try summary(a, out, 1, ename, 2, rank, sbc1, best1);
    try out.appendSlice(a, "\n               * Optimal Value of Criterion\n\nThe GLMSELECT Procedure\nLeast Squares Model (No Selection)\n\n");
    // Analysis of Variance.
    try out.appendSlice(a, "                            Analysis of Variance\n \n                                  Sum of           Mean\nSource                 DF        Squares         Square    F Value    Pr > F\n\n");
    try pad(a, out, "Model", 15, false);
    try out.print(a, "{d:>10}", .{ms.df_model});
    try pad(a, out, try fixed(a, ms.ss_model, 5), 15, true);
    try pad(a, out, try fixed(a, ms.ms_model, 5), 15, true);
    try pad(a, out, try fixed(a, ms.f_value, 2), 11, true);
    try pad(a, out, try pvalue(a, ms.p_value), 10, true);
    try out.appendSlice(a, "\nError          ");
    try out.print(a, "{d:>10}", .{f.df_error});
    try pad(a, out, try fixed(a, f.sse, 5), 15, true);
    try pad(a, out, try fixed(a, f.mse, 5), 15, true);
    try out.appendSlice(a, "\nCorrected Total");
    try out.print(a, "{d:>10}", .{n - 1});
    try pad(a, out, try fixed(a, f.sst, 5), 15, true);
    try out.appendSlice(a, "\n\n\n");
    const stats = [_]struct { []const u8, f64, usize }{ .{ "Root MSE", @sqrt(f.mse), 5 }, .{ "Dependent Mean", f.y_mean, 5 }, .{ "R-Square", ms.r_square, 4 }, .{ "Adj R-Sq", ms.adj_r_square, 4 }, .{ "AIC", aic, 5 }, .{ "AICC", aicc, 5 }, .{ "SBC", sbc1, 5 } };
    for (stats) |l| {
        try pad(a, out, l[0], 14, false);
        try pad(a, out, try fixed(a, l[1], l[2]), 15, true);
        try out.append(a, '\n');
    }
    // Parameter Estimates.
    try out.appendSlice(a, "\n\n                          Parameter Estimates\n \n                                         Standard\nParameter      DF        Estimate           Error    t Value    Pr > |t|\n\n");
    try estimate(a, out, "Intercept", "", f, 0);
    var col: usize = 1;
    for (blocks.items, chosen.items) |b, k| {
        for (0..b.p) |c| {
            const level = try std.fmt.allocPrint(a, "{d}", .{c + 1});
            if (level.len > 4) return gap(cx, 0, "parameter levels wider than 4 characters are not verified", .{});
            try estimate(a, out, effects.items[k].spec.name, level, f, col);
            col += 1;
        }
    }
}

fn digitsOf(v: usize) usize {
    var d: usize = 1;
    var x = v;
    while (x >= 10) : (x /= 10) d += 1;
    return d;
}
fn fixed(a: A, x: f64, decimals: usize) ![]const u8 {
    return std.fmt.allocPrint(a, "{d:.[1]}", .{ x, decimals });
}
fn pvalue(a: A, p: f64) ![]const u8 {
    if (std.math.isNan(p)) return ".";
    return if (p < 0.0001) "<.0001" else fixed(a, p, 4);
}
fn pad(a: A, out: *Out, text: []const u8, width: usize, right_align: bool) !void {
    if (right_align and text.len < width) try out.appendNTimes(a, ' ', width - text.len);
    try out.appendSlice(a, text);
    if (!right_align and text.len < width) try out.appendNTimes(a, ' ', width - text.len);
}
fn summary(a: A, out: *Out, step: usize, effect: []const u8, effects_in: usize, parms: usize, sbc: f64, best: bool) !void {
    try out.print(a, "{d:>5}    ", .{step});
    try pad(a, out, effect, 9, false);
    try out.print(a, "{d:>12}{d:>12}", .{ effects_in, parms });
    try pad(a, out, try fixed(a, sbc, 4), 14, true);
    try out.appendSlice(a, if (best) "*\n" else " \n");
}
fn estimate(a: A, out: *Out, effect: []const u8, level: []const u8, f: reg_fit.Fit, j: usize) !void {
    try pad(a, out, effect, 10, false);
    try pad(a, out, level, 4, false);
    if (f.aliased[j]) {
        try out.appendSlice(a, "  0               0               .        .         .    \n");
        return;
    }
    try out.appendSlice(a, "  1");
    try pad(a, out, try fixed(a, f.coefficients[j], 6), 16, true);
    try pad(a, out, try fixed(a, f.se[j], 6), 16, true);
    try pad(a, out, try fixed(a, f.coefficientT(j), 2), 11, true);
    try pad(a, out, try pvalue(a, f.coefficientP(j)), 12, true);
    try out.append(a, '\n');
}
