//! PROC PLS (SAS/STAT 15.4 ch.95, STAT-PLS-001): the PROC statement options
//! DATA= / NFAC= / NOPRINT / METHOD=PLS / MISSING=NONE (pp.7686-7690), the
//! MODEL / BY / ID roles (pp.7693-7696) and the default missing-value rule
//! (p.7704), with the default NIPALS fit and its default listing: Model
//! Information, observation counts and Percent Variation Accounted for.
//! Every other documented option or statement (CV=, CVTEST, OUTPUT, PLOTS=,
//! CLASS, EFFECT, other methods, centering/scaling options, DETAILS, VARSS,
//! CENSCALE, MISSING=AVG|EM, MODEL options) is a loud D-009 gap naming its
//! owning ticket.
//!
//! Computation (p.7690 Centering and Scaling, defaults): X and Y are centered
//! and scaled to unit standard deviation (divisor n-1). Each PLS factor uses
//! the weight w = first left singular vector of X'Y (the NIPALS fixed point),
//! t = Xw, p = X't/t't, q = Y't/t't, then X and Y are deflated by t p' and
//! t q'. The model-effects (Y) variation of the factor is t't p'p (t't q'q)
//! over the total standardized sum of squares, in percent. Neither quantity
//! depends on the sign of w, so no orientation rule is needed.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const parser = @import("../parser.zig");
const lex = @import("../lexer.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Value = @import("../value.zig").Value;
const by = @import("by_groups.zig");
const lists = @import("variable_lists.zig");
const pc = @import("princomp.zig");
const A = std.mem.Allocator;
const Out = std.ArrayList(u8);
const eq = std.ascii.eqlIgnoreCase;

pub const Spec = struct {
    input: proc.ProcInput,
    /// null: the default min(15, p, N) (p.7690).
    nfac: ?usize = null,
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
fn line(t: []const lex.Token, i: usize) usize {
    return if (i < t.len) t[i].line else 0;
}
fn invalid(cx: proc.ProcCtx, t: []const lex.Token, i: usize) diag.Error {
    return cx.diags.fail(error.ParseError, line(t, i), "PROC PLS: invalid statement or token {s}", .{if (i < t.len and t[i].text.len > 0) t[i].text else "<end or operator>"});
}

/// Table 95.1 (p.7686), with the ticket that owns each option not
/// implemented here.
const options = [_][2][]const u8{
    .{ "censcale", "STAT-PLS-004" }, .{ "cv", "STAT-PLS-005" },      .{ "cvtest", "STAT-PLS-005" },
    .{ "data", "" },                 .{ "details", "STAT-PLS-007" }, .{ "method", "STAT-PLS-004" },
    .{ "missing", "STAT-PLS-004" },  .{ "nfac", "" },                .{ "nocenter", "STAT-PLS-004" },
    .{ "nocvstdize", "STAT-PLS-005" }, .{ "noprint", "" },           .{ "noscale", "STAT-PLS-004" },
    .{ "plots", "STAT-PLS-008" },    .{ "plot", "STAT-PLS-008" },    .{ "varscale", "STAT-PLS-004" },
    .{ "varss", "STAT-PLS-007" },
};
fn owner(word: []const u8) ?[]const u8 {
    for (options) |o| if (eq(word, o[0])) return o[1];
    return null;
}

fn varList(cx: proc.ProcCtx, ds: *Dataset, body: []const lex.Token, what: []const u8, numeric: bool, into: *std.ArrayList(usize)) diag.Error!void {
    const a = cx.arena;
    var j: usize = 0;
    while (j < body.len) {
        const l = body[j].line;
        if (body[j].tag != .name) return proc.failGap(cx.diags, l, "PROC PLS: effect notation in the {s} statement is not implemented (STAT-PLS-003)", .{what});
        const names = try lists.next(a, ds, body, &j, cx.diags);
        for (names) |n| {
            const ci = ds.indexOf(n) orelse return cx.diags.fail(error.ParseError, l, "Variable {s} not found.", .{n}); // SAS 9.4 wording
            if (numeric and ds.columns.items[ci].type != .num) return proc.failGap(cx.diags, l, "PROC PLS: character variable {s} in the {s} statement requires CLASS (STAT-PLS-003)", .{ n, what });
            if (std.mem.indexOfScalar(usize, into.items, ci) != null) return proc.failGap(cx.diags, l, "PROC PLS: a variable listed twice in the {s} statement is not verified", .{what});
            try into.append(a, ci);
        }
    }
}

pub fn parse(cx: proc.ProcCtx, t: []const lex.Token) diag.Error!Spec {
    const a = cx.arena;
    const gap = proc.failGap;
    var s: Spec = .{ .input = undefined };
    var name: ?[]const u8 = null;
    var qualified: ?usize = null;
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    var i: usize = 2;
    while (i < t.len and !at(t, i, .semicolon) and !at(t, i, .eof)) {
        if (!at(t, i, .name)) return invalid(cx, t, i);
        const word = t[i].text;
        const own = owner(word) orelse return invalid(cx, t, i);
        if ((try seen.getOrPut(a, try std.ascii.allocLowerString(a, word))).found_existing) return gap(cx.diags, t[i].line, "PROC PLS: repeated PROC statement option {s} is not verified", .{word});
        const valued = at(t, i + 1, .eq);
        if (eq(word, "data") and valued) {
            const first = i + 2;
            if (!at(t, first, .name)) return invalid(cx, t, first);
            var j = first + 1;
            name = t[first].text;
            if (at(t, j, .dot)) {
                if (!at(t, j + 1, .name)) return invalid(cx, t, j + 1);
                name = try std.fmt.allocPrint(a, "{s}.{s}", .{ t[first].text, t[j + 1].text });
                qualified = first;
                j += 2;
            }
            if (at(t, j, .lparen)) j = proc.skipParen(t, j);
            i = j;
        } else if (eq(word, "nfac") and valued) {
            // p.7690: NFAC=n, a nonnegative integer.
            const neg = at(t, i + 2, .minus);
            const ni = if (neg) i + 3 else i + 2;
            var v = if (at(t, ni, .number)) std.fmt.parseFloat(f64, t[ni].text) catch -1 else -1;
            if (neg and v >= 0) {
                v = -v;
                if (v == @floor(v)) return cx.diags.fail(error.ParseError, t[i].line, "The parameter value {d} is less than the minimum allowed value of 1.", .{v});
                return cx.diags.fail(error.ParseError, t[i].line, "PROC PLS: NFAC= must be a positive integer", .{});
            }
            // SAS 9.4: a value below 1 is "less than the minimum allowed
            // value of 1" and the step stops; a non-integer is a syntax error.
            if (at(t, i + 2, .number) and v < 1 and v == @floor(v)) return cx.diags.fail(error.ParseError, t[i].line, "The parameter value {d} is less than the minimum allowed value of 1.", .{v});
            if (!(v >= 1) or v != @floor(v) or v > 1e6) return cx.diags.fail(error.ParseError, t[i].line, "PROC PLS: NFAC= must be a positive integer", .{});
            s.nfac = @intFromFloat(v);
            i += 3;
        } else if (eq(word, "noprint") and !valued) {
            s.noprint = true;
            i += 1;
        } else if (eq(word, "method") and valued and at(t, i + 2, .name) and eq(t[i + 2].text, "pls") and !at(t, i + 3, .lparen)) {
            // p.7689: METHOD=PLS is the default (NIPALS).
            i += 3;
        } else if (eq(word, "missing") and valued and at(t, i + 2, .name) and eq(t[i + 2].text, "none")) {
            // p.7689: MISSING=NONE is the default.
            i += 3;
        } else if (own.len == 0) {
            return invalid(cx, t, i + 1);
        } else {
            return gap(cx.diags, t[i].line, "PROC PLS: the {s} option (this form) is not implemented ({s})", .{ word, own });
        }
    }
    if (!at(t, i, .semicolon)) return invalid(cx, t, i);
    const raw = (if (name) |n| cx.lib.find(n) else proc.lastDataset(cx.lib)) orelse return cx.diags.fail(error.ParseError, line(t, 0), "PROC PLS: input data set not found", .{});
    var folded: std.ArrayList(lex.Token) = .empty;
    if (qualified) |q| {
        try folded.appendSlice(a, t[0..q]);
        try folded.append(a, .{ .tag = .name, .text = name.?, .line = t[q].line });
        try folded.appendSlice(a, t[q + 3 ..]);
    }
    s.input = try proc.procInputObs(a, raw, if (qualified != null) folded.items else t, cx.diags);
    const ds = s.input.ds;
    if (ds.indexOf("_type_") != null or ds.ds_type != null) return gap(cx.diags, line(t, 0), "PROC PLS: special (TYPE=) input data sets are not implemented", .{});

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
            // p.7696: ID labels observations in plots (STAT-PLS-008); the
            // variables must exist, and repeated ID statements accumulate.
            if (end == i + 1) return invalid(cx, t, end);
            // SAS 9.4: an unknown ID variable is an ERROR, the ID statement
            // is deleted and the analysis still runs (verified listing).
            var unknown: ?[]const u8 = null;
            var j: usize = i + 1;
            while (j < end) {
                const names = try lists.next(a, ds, t[0..end], &j, cx.diags);
                for (names) |n| if (ds.indexOf(n) == null and unknown == null) {
                    unknown = n;
                };
            }
            if (unknown) |n| {
                try cx.diags.recoverableErr(t[i].line, "Variable {s} not found.", .{try std.ascii.allocUpperString(a, n)});
                try cx.diags.note(t[i].line, "The previous statement has been deleted.", .{});
            } else try varList(cx, ds, t[i + 1 .. end], "ID", false, &ids);
        } else if (eq(word, "model")) {
            // p.7696: only one MODEL statement.
            if (model_seen) return gap(cx.diags, t[i].line, "PROC PLS: more than one MODEL statement is not verified", .{});
            model_seen = true;
            var e: ?usize = null;
            for (i + 1..end) |k| if (at(t, k, .eq)) {
                e = k;
                break;
            };
            const eqi = e orelse return cx.diags.fail(error.ParseError, t[i].line, "PROC PLS: the MODEL statement requires response-variables = predictor-effects", .{});
            var stop = end;
            for (eqi + 1..end) |k| if (at(t, k, .slash)) {
                stop = k;
                break;
            };
            if (stop != end) return gap(cx.diags, t[i].line, "PROC PLS: MODEL statement options (INTERCEPT, SOLUTION) are not implemented (STAT-PLS-003)", .{});
            if (eqi == i + 1 or eqi + 1 == stop) return cx.diags.fail(error.ParseError, t[i].line, "PROC PLS: the MODEL statement requires response-variables = predictor-effects", .{});
            for (eqi + 1..stop) |k| if (at(t, k, .star) or at(t, k, .pipe) or at(t, k, .lparen) or at(t, k, .at))
                return gap(cx.diags, t[k].line, "PROC PLS: effect notation in the MODEL statement is not implemented (STAT-PLS-003)", .{});
            try varList(cx, ds, t[i + 1 .. eqi], "MODEL", true, &resp);
            try varList(cx, ds, t[eqi + 1 .. stop], "MODEL", true, &pred);
        } else if (eq(word, "class") or eq(word, "effect")) {
            return gap(cx.diags, t[i].line, "PROC PLS: the {s} statement is not implemented (STAT-PLS-003)", .{word});
        } else if (eq(word, "output")) {
            return gap(cx.diags, t[i].line, "PROC PLS: the OUTPUT statement is not implemented (STAT-PLS-006)", .{});
        } else if (eq(word, "where")) {
            // Applied by procInputObs above.
        } else if (eq(word, "format") or eq(word, "label") or eq(word, "attrib")) {
            return gap(cx.diags, t[i].line, "PROC PLS: a {s} statement inside the step is not implemented", .{word});
        } else if (parser.isMidStepSkippable(word)) {
            try parser.noteUnexecuted(cx.diags, t[i..end]);
        } else return invalid(cx, t, i);
        i = end + 1;
    }
    // p.7686: the MODEL statement is required.
    if (!model_seen) return cx.diags.fail(error.ParseError, line(t, 0), "No MODEL specified.", .{});
    for (resp.items) |ci| if (std.mem.indexOfScalar(usize, pred.items, ci) != null)
        return gap(cx.diags, line(t, 0), "PROC PLS: variable {s} as both response and predictor is not verified", .{ds.columns.items[ci].name});
    // p.7693: if more than one BY statement is specified, only the last is used.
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

pub const Fit = struct {
    /// Percent of standardized X (model effects) and Y variation, per factor.
    x_pct: []const f64,
    y_pct: []const f64,
};

pub const FitError = error{ Constant, Exhausted, OutOfMemory };

/// Default NIPALS PLS on row-major n*p X and n*q Y (raw values).
pub fn fit(a: A, xraw: []const f64, yraw: []const f64, n: usize, p: usize, q: usize, nfac: usize) FitError!Fit {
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
            // ponytail: a constant variable cannot be scaled (SAS behaviour unverified).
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
    const m = try a.alloc(f64, p * q);
    const mtm = try a.alloc(f64, q * q);
    const w = try a.alloc(f64, p);
    const tv = try a.alloc(f64, n);
    const pl = try a.alloc(f64, p);
    const ql = try a.alloc(f64, q);
    var norm0: f64 = 0;
    var xss0: f64 = 0;
    for (x) |v| xss0 += v * v;
    for (0..nfac) |f| {
        // M = X'Y; w = M c / |M c| with c the top eigenvector of M'M.
        @memset(m, 0);
        for (0..n) |r| for (0..p) |j| for (0..q) |k| {
            m[j * q + k] += x[r * p + j] * y[r * q + k];
        };
        @memset(mtm, 0);
        for (0..q) |k| for (0..q) |l| for (0..p) |j| {
            mtm[k * q + l] += m[j * q + k] * m[j * q + l];
        };
        const eig = try pc.eigenSym(a, mtm, q);
        var norm: f64 = 0;
        for (0..p) |j| {
            var v: f64 = 0;
            for (0..q) |k| v += m[j * q + k] * eig.vectors[k * q + 0];
            w[j] = v;
            norm += v * v;
        }
        norm = @sqrt(norm);
        if (f == 0) norm0 = norm;
        // Remaining X'Y (or X) is rounding noise of zero: the predictors or
        // responses are exhausted; SAS 9.4 behaviour for this boundary is
        // unverified. ponytail: the bound is a few hundred ulps of the first
        // factor's |X'Y| (resp. the initial |X|^2), far below any real factor.
        var xss: f64 = 0;
        for (x) |v| xss += v * v;
        if (!(norm > 1024 * std.math.floatEps(f64) * norm0) or !(xss > 1024 * std.math.floatEps(f64) * xss0)) return error.Exhausted;
        for (w) |*v| v.* /= norm;
        var tt: f64 = 0;
        for (0..n) |r| {
            var v: f64 = 0;
            for (0..p) |j| v += x[r * p + j] * w[j];
            tv[r] = v;
            tt += v * v;
        }
        if (!(tt > 0)) return error.Exhausted;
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
            ql[k] = v / tt;
            qq += ql[k] * ql[k];
        }
        for (0..n) |r| {
            for (0..p) |j| x[r * p + j] -= tv[r] * pl[j];
            for (0..q) |k| y[r * q + k] -= tv[r] * ql[k];
        }
        xp[f] = 100 * tt * pp / xtot;
        yp[f] = 100 * tt * qq / ytot;
    }
    return .{ .x_pct = xp, .y_pct = yp };
}

fn pad(a: A, out: *Out, label: []const u8, value: []const u8, lw: usize, vw: usize) !void {
    try out.appendSlice(a, label);
    for (label.len..lw + 4) |_| try out.append(a, ' ');
    for (value.len..vw) |_| try out.append(a, ' ');
    try out.print(a, "{s}\n", .{value});
}

pub fn run(cx: proc.ProcCtx, out: *Out, t: []const lex.Token) diag.Error!void {
    const a = cx.arena;
    const s = try parse(cx, t);
    const ds = s.input.ds;
    const l0 = line(t, 0);
    const gap = proc.failGap;
    if (cx.capture) |c| for ([_][]const u8{ "ModelInfo", "NObs", "PercentVariation" }) |tbl| {
        if (c.wants(tbl)) return gap(cx.diags, l0, "PROC PLS: ODS OUTPUT {s}= is not implemented (STAT-PLS-007)", .{tbl});
    };
    // p.7690: under ODS GRAPHICS ON the default correlation loading plot is
    // produced (STAT-PLS-008); NOPRINT disables ODS.
    if (!s.noprint) if (cx.graphics) |g| if (g.enabled == true) return gap(cx.diags, l0, "PROC PLS: the default plots under ODS GRAPHICS ON are not implemented (STAT-PLS-008)", .{});
    const p = s.predictors.len;
    const q = s.responses.len;
    const upper = try std.ascii.allocUpperString(a, ds.name);
    const dsname = if (std.mem.indexOfScalar(u8, upper, '.') == null) try std.fmt.allocPrint(a, "WORK.{s}", .{upper}) else upper;
    // SAS 9.4: an empty input data set is "No valid observations." (rc 1).
    if (ds.rows.items.len == 0) return cx.diags.fail(error.ParseError, l0, "No valid observations.", .{});
    const groups = try by.checkedSlices(a, ds, s.by_cols, s.by_desc, s.notsorted, cx.diags);
    for (groups) |group| {
        // p.7704 (default MISSING=NONE, p.7689): an observation with any
        // missing response or predictor is excluded from the analysis.
        var x: std.ArrayList(f64) = .empty;
        var y: std.ArrayList(f64) = .empty;
        var used: usize = 0;
        rows: for (group.rows) |row| {
            for (s.predictors) |ci| if (row[ci].isMissing()) continue :rows;
            for (s.responses) |ci| if (row[ci].isMissing()) continue :rows;
            for (s.predictors) |ci| try x.append(a, row[ci].num);
            for (s.responses) |ci| try y.append(a, row[ci].num);
            used += 1;
        }
        // p.7690: the default number of factors is min(15, p, N).
        const nfac = s.nfac orelse @min(@as(usize, 15), @min(p, used));
        if (used < 2) return gap(cx.diags, l0, "PROC PLS: fewer than two usable observations is not verified", .{});
        if (nfac > @min(p, used - 1)) return gap(cx.diags, l0, "PROC PLS: {d} factors with {d} predictors and {d} observations (more than the centered rank) is not verified", .{ nfac, p, used });
        const res = fit(a, x.items, y.items, used, p, q, nfac) catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            error.Constant => return gap(cx.diags, l0, "PROC PLS: a constant response or predictor is not verified", .{}),
            error.Exhausted => return gap(cx.diags, l0, "PROC PLS: more factors than the data support (exhausted X'Y) is not verified", .{}),
        };
        // SAS 9.4 log (default NFAC=, no CV=).
        // SAS 9.4 log: with BY, each group's NOTE is followed by the BY-group NOTE.
        if (s.nfac == null) {
            try cx.diags.note(l0, "Maximum number of factors to extract set to {d}.  This may be too high; you should consider using either the NFAC= option or the CV= option to set the number of factors.", .{nfac});
            if (s.by_cols.len > 0) try by.reportNote(a, cx.diags, ds, group.rows[0], s.by_cols);
        }
        if (s.noprint) continue;
        var byline: []const u8 = "";
        if (s.by_cols.len > 0) {
            var tmp: Out = .empty;
            try by.appendLine(a, &tmp, ds, group.rows[0], s.by_cols);
            const trimmed = std.mem.trim(u8, tmp.items, " \n");
            if (trimmed.len > 0) byline = try std.fmt.allocPrint(a, "{s}\n\n", .{trimmed});
        }
        // Model Information (two-column table: label, right-aligned value).
        const labels = [_][]const u8{ "Data Set", "Factor Extraction Method", "PLS Algorithm", "Number of Response Variables", "Number of Predictor Parameters", "Missing Value Handling", "Number of Factors" };
        const values = [_][]const u8{ dsname, "Partial Least Squares", "NIPALS", try std.fmt.allocPrint(a, "{d}", .{q}), try std.fmt.allocPrint(a, "{d}", .{p}), "Exclude", try std.fmt.allocPrint(a, "{d}", .{nfac}) };
        var lw: usize = 0;
        var vw: usize = 0;
        for (labels, values) |l, v| {
            lw = @max(lw, l.len);
            vw = @max(vw, v.len);
        }
        try out.print(a, "{s}The PLS Procedure\n\n", .{byline});
        for (labels, values) |l, v| try pad(a, out, l, v, lw, vw);
        try out.appendSlice(a, "\n");
        try pad(a, out, "Number of Observations Read", try std.fmt.allocPrint(a, "{d}", .{group.rows.len}), 27, 11);
        try pad(a, out, "Number of Observations Used", try std.fmt.allocPrint(a, "{d}", .{used}), 27, 11);
        try out.print(a, "\n{s}The PLS Procedure\n\n", .{byline});
        try out.appendSlice(a,
            \\             Percent Variation Accounted for
            \\             by Partial Least Squares Factors
            \\
            \\Number of
            \\Extracted        Model Effects        Dependent Variables
            \\  Factors     Current       Total     Current       Total
            \\
            \\
        );
        var xt: f64 = 0;
        var yt: f64 = 0;
        for (res.x_pct, res.y_pct, 0..) |xc, yc, f| {
            xt += xc;
            yt += yc;
            try out.print(a, "{d:>9}{d:>12.4}{d:>12.4}{d:>12.4}{d:>12.4}\n", .{ f + 1, xc, xt, yc, yt });
        }
        try out.appendSlice(a, "\n");
    }
}
