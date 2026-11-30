//! PROC HPPLS (SAS/STAT 15.4 ch.64, STAT-HPPLS-001): the PROC statement
//! basics DATA= / NFAC= / NAMELEN= / NOPRINT / METHOD=PLS (pp.4916-4919), the
//! MODEL / BY / ID roles (pp.4919-4920), PERFORMANCE through the shared
//! single-machine contract (hp_shared.zig), and the missing-value rule
//! (p.4931), with the default NIPALS fit and its default listing:
//! Performance Information, Data Access Information, Model Information,
//! observation counts, Dimensions and Percent Variation.
//!
//! Every other documented option or statement (CVTEST, NOCVSTDIZE and
//! PARTITION: STAT-HPPLS-005/007; CLASS, NOCLPRINT, effects and MODEL options:
//! STAT-HPPLS-003; METHOD= other than PLS(ALGORITHM=NIPALS): STAT-HPPLS-004;
//! NOCENTER / NOSCALE / CENSCALE: STAT-HPPLS-006; OUTPUT: STAT-HPPLS-008;
//! DETAILS / VARSS / ODS OUTPUT: STAT-HPPLS-009) is a loud D-009 gap raised
//! before any listing text.
//!
//! The factor extraction is the iterative NIPALS of `nipals` below (SAS
//! stops it at EPSILON=1E-12, which can differ from PROC PLS's exact fixed
//! point in the printed digits); pls.zig is only borrowed for its types.
//! Layouts, log texts and user-error wordings come from SAS 9.4 / STAT 15.4
//! listings (the chapter's spectra example and one batched run on invented
//! data, 2026-11-28).
const std = @import("std");
const proc = @import("../proc.zig");
const hp = @import("hp_shared.zig");
const diag = @import("../diag.zig");
const parser = @import("../parser.zig");
const lex = @import("../lexer.zig");
const Dataset = @import("../dataset.zig").Dataset;
const by = @import("by_groups.zig");
const lists = @import("variable_lists.zig");
const pls = @import("pls.zig");
const A = std.mem.Allocator;
const Out = std.ArrayList(u8);
const eq = std.ascii.eqlIgnoreCase;
const gap = proc.failGap;

pub const Spec = struct {
    input: proc.ProcInput,
    data_name: []const u8 = "",
    /// null: the default min(15, p, N) (p.4917).
    nfac: ?usize = null,
    /// p.4917 default 20; SAS 9.4 accepts 20..128. Only effect-name tables
    /// (later tickets) use it.
    namelen: usize = 20,
    noprint: bool = false,
    responses: []const usize = &.{},
    predictors: []const usize = &.{},
    ids: []const usize = &.{},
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
fn line(t: []const lex.Token, i: usize) usize {
    return if (i < t.len) t[i].line else 0;
}
fn invalid(cx: proc.ProcCtx, t: []const lex.Token, i: usize) diag.Error {
    return cx.diags.fail(error.ParseError, line(t, i), "PROC HPPLS: invalid statement or token {s}", .{if (i < t.len and t[i].text.len > 0) t[i].text else "<end or operator>"});
}

/// Table 64.1 (pp.4916-4917), with the ticket owning each option not
/// implemented here ("" = implemented in this file).
const options = [_][2][]const u8{
    .{ "data", "" },                .{ "namelen", "" },            .{ "nfac", "" },
    .{ "noprint", "" },             .{ "method", "STAT-HPPLS-004" }, .{ "cvtest", "STAT-HPPLS-005" },
    .{ "nocvstdize", "STAT-HPPLS-005" }, .{ "nocenter", "STAT-HPPLS-006" }, .{ "noscale", "STAT-HPPLS-006" },
    .{ "censcale", "STAT-HPPLS-006" }, .{ "details", "STAT-HPPLS-009" }, .{ "varss", "STAT-HPPLS-009" },
    .{ "noclprint", "STAT-HPPLS-003" },
};
fn owner(word: []const u8) ?[]const u8 {
    for (options) |o| if (eq(word, o[0])) return o[1];
    return null;
}

/// An integer option value; returns null when the token is not a number.
fn intValue(t: []const lex.Token, i: usize) ?f64 {
    const neg = at(t, i, .minus);
    const ni = if (neg) i + 1 else i;
    if (!at(t, ni, .number)) return null;
    const v = std.fmt.parseFloat(f64, t[ni].text) catch return null;
    return if (neg) -v else v;
}

fn varList(cx: proc.ProcCtx, ds: *Dataset, body: []const lex.Token, role: enum { response, predictor, id }, into: *std.ArrayList(usize)) diag.Error!void {
    const a = cx.arena;
    var j: usize = 0;
    while (j < body.len) {
        const l = body[j].line;
        if (body[j].tag != .name) return gap(cx.diags, l, "PROC HPPLS: effect notation in the MODEL statement is not implemented (STAT-HPPLS-003)", .{});
        const names = try lists.next(a, ds, body, &j, cx.diags);
        for (names) |n| {
            // SAS 9.4: MODEL keeps the spelling, ID upper-cases it.
            const ci = ds.indexOf(n) orelse return cx.diags.fail(error.ParseError, l, "Variable {s} not found.", .{if (role == .id) try std.ascii.allocUpperString(a, n) else n});
            if (ds.columns.items[ci].type != .num) switch (role) {
                .predictor => return cx.diags.fail(error.ParseError, l, "Variable {s} should be either numeric or specified in the CLASS statement.", .{n}),
                .response => return gap(cx.diags, l, "PROC HPPLS: a character response variable ({s}) is not verified", .{n}),
                .id => {},
            };
            if (std.mem.indexOfScalar(usize, into.items, ci) != null) {
                if (role == .id) continue;
                return gap(cx.diags, l, "PROC HPPLS: a variable listed twice in the MODEL statement is not verified", .{});
            }
            try into.append(a, ci);
        }
    }
}

pub fn parse(cx: proc.ProcCtx, t: []const lex.Token) diag.Error!Spec {
    const a = cx.arena;
    var s: Spec = .{ .input = undefined };
    var name: ?[]const u8 = null;
    var qualified: ?usize = null;
    var i: usize = 2;
    // SAS 9.4: a repeated PROC option is accepted and the last one wins
    // (`nfac=1 nfac=2` extracts two factors).
    while (i < t.len and !at(t, i, .semicolon) and !at(t, i, .eof)) {
        if (!at(t, i, .name)) return invalid(cx, t, i);
        const word = t[i].text;
        const own = owner(word) orelse return invalid(cx, t, i);
        const valued = at(t, i + 1, .eq);
        if (eq(word, "data") and valued) {
            const first = i + 2;
            if (!at(t, first, .name)) return invalid(cx, t, first);
            var j = first + 1;
            name = t[first].text;
            qualified = null;
            if (at(t, j, .dot)) {
                if (!at(t, j + 1, .name)) return invalid(cx, t, j + 1);
                name = try std.fmt.allocPrint(a, "{s}.{s}", .{ t[first].text, t[j + 1].text });
                qualified = first;
                j += 2;
            }
            if (at(t, j, .lparen)) j = proc.skipParen(t, j);
            i = j;
        } else if (eq(word, "nfac") and valued) {
            const v = intValue(t, i + 2) orelse return invalid(cx, t, i + 2);
            // SAS 9.4: "The parameter value 0 is less than the minimum allowed value of 1."
            if (v < 1 and v == @floor(v)) return cx.diags.fail(error.ParseError, t[i].line, "The parameter value {d} is less than the minimum allowed value of 1.", .{v});
            if (v != @floor(v) or v > 1e6) return cx.diags.fail(error.ParseError, t[i].line, "PROC HPPLS: NFAC= must be a positive integer", .{});
            s.nfac = @intFromFloat(v);
            i += if (at(t, i + 2, .minus)) 4 else 3;
        } else if (eq(word, "namelen") and valued) {
            const v = intValue(t, i + 2) orelse return invalid(cx, t, i + 2);
            // SAS 9.4: "The parameter value 10 is not within the required range of 20 and 128."
            // (p.4917 says a smaller value means the default; SAS rejects it.)
            if (v == @floor(v) and (v < 20 or v > 128)) return cx.diags.fail(error.ParseError, t[i].line, "The parameter value {d} is not within the required range of 20 and 128.", .{v});
            if (v != @floor(v)) return cx.diags.fail(error.ParseError, t[i].line, "PROC HPPLS: NAMELEN= must be an integer", .{});
            s.namelen = @intFromFloat(v);
            i += if (at(t, i + 2, .minus)) 4 else 3;
        } else if (eq(word, "noprint") and !valued) {
            s.noprint = true;
            i += 1;
        } else if (eq(word, "method") and valued and kw(t, i + 2, "pls") and !at(t, i + 3, .lparen)) {
            // p.4917: METHOD=PLS is the default (ALGORITHM=NIPALS).
            i += 3;
        } else if (own.len == 0) {
            return invalid(cx, t, i + 1);
        } else {
            return gap(cx.diags, t[i].line, "PROC HPPLS: the {s} option (this form) is not implemented ({s})", .{ word, own });
        }
    }
    if (!at(t, i, .semicolon)) return invalid(cx, t, i);
    const raw = (if (name) |n| cx.lib.find(n) else proc.lastDataset(cx.lib)) orelse return cx.diags.fail(error.ParseError, line(t, 0), "PROC HPPLS: input data set not found", .{});
    var folded: std.ArrayList(lex.Token) = .empty;
    if (qualified) |q| {
        try folded.appendSlice(a, t[0..q]);
        try folded.append(a, .{ .tag = .name, .text = name.?, .line = t[q].line });
        try folded.appendSlice(a, t[q + 3 ..]);
    }
    s.data_name = name orelse raw.name;
    s.input = try proc.procInputObs(a, raw, if (qualified != null) folded.items else t, cx.diags);
    const ds = s.input.ds;
    if (ds.indexOf("_type_") != null or ds.ds_type != null) return gap(cx.diags, line(t, 0), "PROC HPPLS: special (TYPE=) input data sets are not implemented", .{});

    var bys: by.Statements = .{};
    var resp: std.ArrayList(usize) = .empty;
    var pred: std.ArrayList(usize) = .empty;
    var ids: std.ArrayList(usize) = .empty;
    var model_seen = false;
    i += 1;
    while (i < t.len and !at(t, i, .eof)) {
        if (at(t, i, .semicolon)) {
            i += 1;
            continue;
        }
        var end = i;
        while (end < t.len and !at(t, end, .semicolon) and !at(t, end, .eof)) end += 1;
        if (!at(t, i, .name)) return invalid(cx, t, i);
        const word = t[i].text;
        if (eq(word, "run") or eq(word, "quit")) {
            if (end != i + 1) return invalid(cx, t, i + 1);
        } else if (eq(word, "by")) {
            var j = i;
            try bys.read(a, t, &j);
        } else if (eq(word, "id")) {
            // p.4920: ID variables are transferred to output data sets
            // (OUTPUT: STAT-HPPLS-008); they must exist (SAS 9.4: an unknown
            // one stops the step) and repeated statements accumulate.
            if (end == i + 1) return invalid(cx, t, end);
            try varList(cx, ds, t[i + 1 .. end], .id, &ids);
        } else if (eq(word, "model")) {
            // SAS 9.4: "Only one MODEL statement can be specified."
            if (model_seen) return cx.diags.fail(error.ParseError, t[i].line, "Only one MODEL statement can be specified.", .{});
            model_seen = true;
            var e: ?usize = null;
            for (i + 1..end) |k| if (at(t, k, .eq)) {
                e = k;
                break;
            };
            const eqi = e orelse return cx.diags.fail(error.ParseError, t[i].line, "Invalid or missing MODEL statement.", .{});
            var stop = end;
            for (eqi + 1..end) |k| if (at(t, k, .slash)) {
                stop = k;
                break;
            };
            if (stop != end) return gap(cx.diags, t[i].line, "PROC HPPLS: MODEL statement options (INTERCEPT, SOLUTION) are not implemented (STAT-HPPLS-003)", .{});
            if (eqi == i + 1 or eqi + 1 == stop) return cx.diags.fail(error.ParseError, t[i].line, "Invalid or missing MODEL statement.", .{});
            for (eqi + 1..stop) |k| if (at(t, k, .star) or at(t, k, .pipe) or at(t, k, .lparen) or at(t, k, .at))
                return gap(cx.diags, t[k].line, "PROC HPPLS: effect notation in the MODEL statement is not implemented (STAT-HPPLS-003)", .{});
            try varList(cx, ds, t[i + 1 .. eqi], .response, &resp);
            try varList(cx, ds, t[eqi + 1 .. stop], .predictor, &pred);
            // SAS 9.4 wording, response spelled as in the data set.
            for (resp.items) |ci| if (std.mem.indexOfScalar(usize, pred.items, ci) != null)
                return cx.diags.fail(error.ParseError, t[i].line, "The response variable ({s}) cannot appear as part of an effect on the right-hand side of the MODEL statement.", .{ds.columns.items[ci].name});
        } else if (eq(word, "class")) {
            return gap(cx.diags, t[i].line, "PROC HPPLS: the CLASS statement is not implemented (STAT-HPPLS-003)", .{});
        } else if (eq(word, "partition")) {
            return gap(cx.diags, t[i].line, "PROC HPPLS: the PARTITION statement (test set validation) is not implemented (STAT-HPPLS-007, STAT-HPPLS-005)", .{});
        } else if (eq(word, "output")) {
            return gap(cx.diags, t[i].line, "PROC HPPLS: the OUTPUT statement is not implemented (STAT-HPPLS-008)", .{});
        } else if (eq(word, "performance")) {
            // Shared single-machine PERFORMANCE contract (STAT-HP-001).
            var perf: hp.Performance = .{};
            try hp.parsePerformance(cx.diags, "HPPLS", t, i, end, &perf);
        } else if (eq(word, "where")) {
            // Applied by procInputObs above.
        } else if (eq(word, "format") or eq(word, "label") or eq(word, "attrib") or eq(word, "freq") or eq(word, "weight")) {
            return gap(cx.diags, t[i].line, "PROC HPPLS: a {s} statement inside the step is not implemented", .{word});
        } else if (parser.isMidStepSkippable(word)) {
            try parser.noteUnexecuted(cx.diags, t[i..end]);
        } else return invalid(cx, t, i);
        i = end + 1;
    }
    // SAS 9.4: "Invalid or missing MODEL statement." (p.4919: MODEL is required).
    if (!model_seen) return cx.diags.fail(error.ParseError, line(t, 0), "Invalid or missing MODEL statement.", .{});
    // p.4919: if more than one BY statement is specified, only the last is used.
    if (bys.lists.items.len > 1) bys.lists.items = bys.lists.items[bys.lists.items.len - 1 ..];
    const pb = try bys.resolve(a, ds, cx.diags);
    const cols = try a.alloc(usize, pb.names.len);
    for (pb.names, 0..) |n, k| cols[k] = ds.indexOf(n).?;
    s.by_cols = cols;
    s.by_desc = pb.desc;
    s.notsorted = pb.notsorted;
    s.responses = resp.items;
    s.predictors = pred.items;
    s.ids = ids.items;
    return s;
}

fn pair(a: A, out: *Out, label: []const u8, lw: usize, value: []const u8, vw: usize, left_value: bool) !void {
    try out.appendSlice(a, label);
    try out.appendNTimes(a, ' ', lw + 4 - label.len);
    if (!left_value and value.len < vw) try out.appendNTimes(a, ' ', vw - value.len);
    try out.appendSlice(a, value);
    if (left_value and value.len < vw) try out.appendNTimes(a, ' ', vw - value.len);
    try out.append(a, '\n');
}

/// Percent Variation cell, as the SAS 9.4 listings print it: five decimals
/// from 0.001 up ("0.00142", "100.00000"); five significant digits between
/// 0.0001 and 0.001 ("0.00097586", "0.00018639"). Anything smaller has no
/// reference and is reported as null (a gap).
fn percent(a: A, v: f64) !?[]const u8 {
    if (v >= 0.001 - 5e-9) return try std.fmt.allocPrint(a, "{d:.5}", .{v});
    if (v >= 1e-4) return try std.fmt.allocPrint(a, "{d:.8}", .{v});
    return null;
}

const Group = struct {
    rows: []const []const @import("../value.zig").Value,
    read: usize,
    used: usize,
    nfac: usize,
    extracted: usize,
    cells: []const [4][]const u8,
};

fn header(a: A, out: *Out, data: []const u8) !void {
    try out.appendSlice(a, "\nThe HPPLS Procedure\n\n");
    try hp.performanceInfo(a, out);
    try hp.dataAccessInfo(a, out, data);
}

fn render(a: A, out: *Out, data: []const u8, q: usize, p: usize, g: Group) !void {
    const vw = @max(21, data.len);
    const width = 24 + 4 + vw;
    try out.appendNTimes(a, ' ', (width - "Model Information".len) / 2);
    try out.appendSlice(a, "Model Information\n\n");
    try pair(a, out, "Data Source", 24, data, vw, true);
    try pair(a, out, "Factor Extraction Method", 24, "Partial Least Squares", vw, true);
    try pair(a, out, "PLS Algorithm", 24, "NIPALS", vw, true);
    try pair(a, out, "Validation Method", 24, "None", vw, true);
    try out.appendSlice(a, "\n\n");
    try pair(a, out, "Number of Observations Read", 27, try std.fmt.allocPrint(a, "{d}", .{g.read}), 8, false);
    try pair(a, out, "Number of Observations Used", 27, try std.fmt.allocPrint(a, "{d}", .{g.used}), 8, false);
    try out.appendSlice(a, "\n\n                Dimensions\n\n");
    try pair(a, out, "Number of Response Variables", 30, try std.fmt.allocPrint(a, "{d}", .{q}), 8, false);
    try pair(a, out, "Number of Effects", 30, try std.fmt.allocPrint(a, "{d}", .{p}), 8, false);
    try pair(a, out, "Number of Predictor Parameters", 30, try std.fmt.allocPrint(a, "{d}", .{p}), 8, false);
    // SAS 9.4: the requested NFAC= is shown even when fewer are extracted.
    try pair(a, out, "Number of Factors", 30, try std.fmt.allocPrint(a, "{d}", .{g.nfac}), 8, false);
    try out.appendSlice(a, "\n\n   Percent Variation Accounted for by Partial Least Squares Factors\n \n" ++
        "Number of\nExtracted           Model Effects              Dependent Variables\n" ++
        "  Factors        Current          Total        Current          Total\n\n");
    for (g.cells, 0..) |c, f| {
        try out.print(a, "{d:>9}", .{f + 1});
        for (c) |cell| {
            try out.appendNTimes(a, ' ', 15 - cell.len);
            try out.appendSlice(a, cell);
        }
        try out.append(a, '\n');
    }
}

fn flushHead(cx: proc.ProcCtx, out: *Out, head: []const u8) !void {
    if (head.len == 0) return;
    if (cx.listing_titles) |titles| try titles.emitTitles(cx.arena, out);
    try out.appendSlice(cx.arena, head);
}

/// The NIPALS iteration (p.4917 METHOD=PLS(ALGORITHM=NIPALS), defaults
/// EPSILON=1E-12, MAXITER=200) on the centered and unit-scaled X and Y
/// (p.4918, divisor n-1). Per factor: u starts at the first response column;
/// w = X'u/|X'u|, t = Xw, c = Y't/t't, u = Yc/c'c, until the squared change
/// of w is below EPSILON; then X and Y are deflated by t p' and t c'.
/// ponytail: the stopping rule (squared change of the unit weight vector)
/// and the start column are not stated in the guide; they are the form that
/// reproduces every SAS 9.4 HPPLS listing at hand to the printed digits,
/// including one (four observations, two responses) where SAS stops ~30
/// iterations in and differs from the exact fixed point in the 5th decimal.
/// The exact-SVD PLS kernel (pls.fit) is therefore not reused here.
pub fn nipals(a: A, xraw: []const f64, yraw: []const f64, n: usize, p: usize, q: usize, nfac: usize) pls.FitError!pls.Fit {
    const x = try a.dupe(f64, xraw);
    const y = try a.dupe(f64, yraw);
    for ([_]struct { m: []f64, k: usize }{ .{ .m = x, .k = p }, .{ .m = y, .k = q } }) |set| {
        for (0..set.k) |j| {
            var mean: f64 = 0;
            for (0..n) |r| mean += set.m[r * set.k + j];
            mean /= @floatFromInt(n);
            var ss: f64 = 0;
            for (0..n) |r| {
                set.m[r * set.k + j] -= mean;
                ss += set.m[r * set.k + j] * set.m[r * set.k + j];
            }
            if (!(ss > 0)) return error.Constant;
            const sd = @sqrt(ss / @as(f64, @floatFromInt(n - 1)));
            for (0..n) |r| set.m[r * set.k + j] /= sd;
        }
    }
    const nf: f64 = @floatFromInt(n - 1);
    const xtot = nf * @as(f64, @floatFromInt(p));
    const ytot = nf * @as(f64, @floatFromInt(q));
    const xp = try a.alloc(f64, nfac);
    const yp = try a.alloc(f64, nfac);
    const u = try a.alloc(f64, n);
    const w = try a.alloc(f64, p);
    const wold = try a.alloc(f64, p);
    const tv = try a.alloc(f64, n);
    const pl = try a.alloc(f64, p);
    const c = try a.alloc(f64, q);
    var xss0: f64 = 0;
    for (x) |v| xss0 += v * v;
    var yss0: f64 = 0;
    for (y) |v| yss0 += v * v;
    for (0..nfac) |f| {
        var xss: f64 = 0;
        for (x) |v| xss += v * v;
        var yss: f64 = 0;
        for (y) |v| yss += v * v;
        // Exhausted X or Y: rounding noise only (SAS behaviour unverified).
        if (!(xss > 1024 * std.math.floatEps(f64) * xss0) or !(yss > 1024 * std.math.floatEps(f64) * yss0)) return error.Exhausted;
        for (0..n) |r| u[r] = y[r * q];
        var tt: f64 = 0;
        var iter: usize = 0;
        while (iter < 200) : (iter += 1) {
            var norm: f64 = 0;
            for (0..p) |j| {
                var v: f64 = 0;
                for (0..n) |r| v += x[r * p + j] * u[r];
                w[j] = v;
                norm += v * v;
            }
            norm = @sqrt(norm);
            if (!(norm > 0)) return error.Exhausted;
            for (w) |*v| v.* /= norm;
            tt = 0;
            for (0..n) |r| {
                var v: f64 = 0;
                for (0..p) |j| v += x[r * p + j] * w[j];
                tv[r] = v;
                tt += v * v;
            }
            if (!(tt > 0)) return error.Exhausted;
            var cc: f64 = 0;
            for (0..q) |k| {
                var v: f64 = 0;
                for (0..n) |r| v += y[r * q + k] * tv[r];
                c[k] = v / tt;
                cc += c[k] * c[k];
            }
            if (!(cc > 0)) return error.Exhausted;
            for (0..n) |r| {
                var v: f64 = 0;
                for (0..q) |k| v += y[r * q + k] * c[k];
                u[r] = v / cc;
            }
            if (iter > 0) {
                var d: f64 = 0;
                for (w, wold) |nw, ow| d += (nw - ow) * (nw - ow);
                if (d < 1e-12) break;
            }
            @memcpy(wold, w);
        }
        var pp: f64 = 0;
        for (0..p) |j| {
            var v: f64 = 0;
            for (0..n) |r| v += x[r * p + j] * tv[r];
            pl[j] = v / tt;
            pp += pl[j] * pl[j];
        }
        var qq: f64 = 0;
        for (0..q) |k| {
            var v: f64 = 0;
            for (0..n) |r| v += y[r * q + k] * tv[r];
            c[k] = v / tt;
            qq += c[k] * c[k];
        }
        for (0..n) |r| {
            for (0..p) |j| x[r * p + j] -= tv[r] * pl[j];
            for (0..q) |k| y[r * q + k] -= tv[r] * c[k];
        }
        xp[f] = 100 * tt * pp / xtot;
        yp[f] = 100 * tt * qq / ytot;
    }
    return .{ .x_pct = xp, .y_pct = yp };
}

pub fn run(cx: proc.ProcCtx, out: *Out, t: []const lex.Token) diag.Error!void {
    const a = cx.arena;
    const s = try parse(cx, t);
    const ds = s.input.ds;
    const l0 = line(t, 0);
    if (cx.capture) |c| for ([_][]const u8{ "PerformanceInfo", "DataAccessInfo", "ModelInfo", "NObs", "Dimensions", "PercentVariation" }) |tbl| {
        if (c.wants(tbl)) return gap(cx.diags, l0, "PROC HPPLS: ODS OUTPUT {s}= is not implemented (STAT-HPPLS-009)", .{tbl});
    };
    const p = s.predictors.len;
    const q = s.responses.len;
    const upper = try std.ascii.allocUpperString(a, s.data_name);
    // ponytail: a one-level name is reported under WORK (no USER libref lookup).
    const data = if (std.mem.indexOfScalar(u8, upper, '.') == null) try std.fmt.allocPrint(a, "WORK.{s}", .{upper}) else upper;

    try hp.noteSingleMachine(cx.diags, "HPPLS");
    // SAS 9.4 prints the Performance and Data Access tables before it checks
    // the BY order or finds no valid observations (both then stop the step).
    var head: Out = .empty;
    if (!s.noprint) try header(a, &head, data);
    const slices = by.checkedSlices(a, ds, s.by_cols, s.by_desc, s.notsorted, cx.diags) catch |e| {
        if (!diag.gapHit()) try flushHead(cx, out, head.items);
        return e;
    };
    const groups = try a.alloc(Group, slices.len);
    var no_valid = slices.len == 0;
    for (slices, groups) |slice, *g| {
        // p.4931: an observation with any missing response or predictor is
        // excluded from the analysis (predictions are OUTPUT's business).
        var x: std.ArrayList(f64) = .empty;
        var y: std.ArrayList(f64) = .empty;
        var used: usize = 0;
        rows: for (slice.rows) |row| {
            for (s.predictors) |ci| if (row[ci].isMissing()) continue :rows;
            for (s.responses) |ci| if (row[ci].isMissing()) continue :rows;
            for (s.predictors) |ci| try x.append(a, row[ci].num);
            for (s.responses) |ci| try y.append(a, row[ci].num);
            used += 1;
        }
        g.* = .{ .rows = slice.rows, .read = slice.rows.len, .used = used, .nfac = 0, .extracted = 0, .cells = &.{} };
        if (used == 0) {
            if (s.by_cols.len > 0) return gap(cx.diags, l0, "PROC HPPLS: a BY group without valid observations is not verified", .{});
            no_valid = true;
            continue;
        }
        if (used < 2) return gap(cx.diags, l0, "PROC HPPLS: fewer than two usable observations is not verified", .{});
        // p.4917: the default number of factors is min(15, p, N).
        const limit = @min(p, used);
        g.nfac = s.nfac orelse @min(@as(usize, 15), limit);
        // SAS 9.4: NFAC= above min(p, N) extracts min(p, N) factors
        // ("NOTE: Too many factors; set to 3.").
        g.extracted = @min(g.nfac, limit);
        if (g.extracted > used - 1) return gap(cx.diags, l0, "PROC HPPLS: {d} factors with {d} predictors and {d} observations (more than the centered rank) is not verified", .{ g.extracted, p, used });
        const res = nipals(a, x.items, y.items, used, p, q, g.extracted) catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            error.Constant => return gap(cx.diags, l0, "PROC HPPLS: a constant response or predictor is not verified", .{}),
            error.Exhausted => return gap(cx.diags, l0, "PROC HPPLS: more factors than the data support (exhausted X'Y) is not verified", .{}),
        };
        const cells = try a.alloc([4][]const u8, g.extracted);
        var xt: f64 = 0;
        var yt: f64 = 0;
        for (res.x_pct, res.y_pct, cells) |xc, yc, *c| {
            xt += xc;
            yt += yc;
            for ([_]f64{ xc, xt, yc, yt }, c) |v, *cell| cell.* = (try percent(a, v)) orelse
                return gap(cx.diags, l0, "PROC HPPLS: a Percent Variation value below 0.0001 has no verified listing format (STAT-HPPLS-009)", .{});
        }
        g.cells = cells;
    }
    if (no_valid) {
        try flushHead(cx, out, head.items);
        return cx.diags.fail(error.ParseError, l0, "No valid observations due to missing values in the response or predictor variable.", .{});
    }
    for (groups) |g| {
        if (s.nfac == null) {
            try cx.diags.note(l0, "Maximum number of factors to extract set to {d}. This may be too high; you should consider using either NFAC= to set the number of factors or PARTITION statement to select the number of factors by test set validation.", .{g.nfac});
            if (s.by_cols.len > 0) try by.reportNote(a, cx.diags, ds, g.rows[0], s.by_cols);
        } else if (g.extracted < g.nfac) {
            try cx.diags.note(l0, "Too many factors; set to {d}.", .{g.extracted});
            if (s.by_cols.len > 0) try by.reportNote(a, cx.diags, ds, g.rows[0], s.by_cols);
        }
    }
    if (s.noprint) return;
    try flushHead(cx, out, head.items);
    for (groups) |g| {
        if (s.by_cols.len > 0) {
            var ln: Out = .empty;
            try by.appendLine(a, &ln, ds, g.rows[0], s.by_cols);
            if (cx.listing_titles) |titles| try titles.emitTitles(a, out);
            try out.print(a, "\n{s}\n\nThe HPPLS Procedure\n\n", .{std.mem.trim(u8, ln.items, " \n")});
        } else try out.appendSlice(a, "\n\n");
        try render(a, out, data, q, p, g);
        if (cx.listing_titles) |titles| try titles.emitFootnotes(a, out);
    }
}

test {
    _ = @import("hppls_tests.zig");
}
