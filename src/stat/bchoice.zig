//! PROC BCHOICE declarations, basic options, variable roles and the
//! execution boundary, SAS/STAT 15.4 Chapter 30 physical pp.1178-1189
//! (PROC BCHOICE statement, Table 30.2; BY statement). STAT-BCHOICE-001.
//!
//! What is implemented: every Table 30.2 option is recognised and its
//! documented default and range kept in `Spec`; CLASS / MODEL (response,
//! effects, CHOICESET=) / RANDOM / BY are read with their variables checked;
//! the choice sets are formed and summarised (counts verified against the
//! SAS 9.4 reference listing of this ticket); "Model Information",
//! "Choice Sets Summary" and "Number of Observations" render in the
//! reference layout ("Class Level Information" and the prior tables do not:
//! their row rules are not verified).
//!
//! What is NOT: every listing continues with posterior sampling from the SAS
//! random stream (Gamerman Metropolis, STAT-BCHOICE-002), which opensas does
//! not reproduce. `run` therefore raises a D-009 gap (rc 2) once the
//! specification, the choice sets and the BY order have been checked; the
//! dispatcher drops the body, so no partial listing and no approximate
//! estimate is ever printed.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const parser = @import("../parser.zig");
const lex = @import("../lexer.zig");
const Value = @import("../value.zig").Value;
const Dataset = @import("../dataset.zig").Dataset;
const by = @import("by_groups.zig");
const A = std.mem.Allocator;
const eq = std.ascii.eqlIgnoreCase;
const Out = std.ArrayList(u8);

pub const Algorithm = enum { default, gamerman, rwm, latent };
pub const McHistory = enum { brief, detailed, none };

/// Table 30.2 options with the documented defaults (pp.1178-1188).
pub const Spec = struct {
    input: proc.ProcInput,
    data_name: []const u8 = "",
    nbi: f64 = 500,
    nmc: f64 = 5000,
    thin: f64 = 1,
    /// p.1183: absent or 0 means one thread.
    nthreads: f64 = 1,
    ntu: f64 = 500,
    /// p.1186: SEED=0 (default) or negative takes the clock seed.
    seed: ?f64 = null,
    outpost: ?[]const u8 = null,
    algorithm: Algorithm = .default,
    dic: bool = false,
    hitprob: bool = false,
    logpost: bool = false,
    plots: bool = false,
    diagnostics: bool = false,
    statistics: bool = false,
    accepttol: f64 = 0.075,
    inf: f64 = 1e15,
    maxtune: f64 = 6,
    mintune: f64 = 2,
    mchistory: McHistory = .brief,
    noclprint: bool = false,
    noclprint_levels: ?f64 = null,
    scale: f64 = 2.93,
    /// p.1188: default depends on the block size (0.45 / 0.35 / 0.234).
    targaccept: ?f64 = null,
    tunewt: f64 = 0.75,

    class_cols: []const usize = &.{},
    response: usize = 0,
    /// MODEL names at least one effect after `=` (fixed effects).
    fixed_effects: bool = false,
    choiceset: []const usize = &.{},
    /// Variables named in MODEL effects and RANDOM effects/options.
    analysis_cols: []const usize = &.{},
    random_effects: bool = false,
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
fn lineOf(t: []const lex.Token, i: usize) usize {
    return if (i < t.len) t[i].line else 0;
}
fn invalid(cx: proc.ProcCtx, t: []const lex.Token, i: usize) diag.Error {
    return cx.diags.fail(error.ParseError, lineOf(t, i), "PROC BCHOICE: invalid statement or token {s}", .{if (i < t.len) t[i].text else "<end>"});
}
fn gap(cx: proc.ProcCtx, line: usize, comptime text: []const u8, args: anytype) diag.Error {
    return proc.failGap(cx.diags, line, "PROC BCHOICE: " ++ text, args);
}
fn oneOf(name: []const u8, list: []const []const u8) bool {
    for (list) |v| if (eq(name, v)) return true;
    return false;
}
fn column(cx: proc.ProcCtx, ds: *const Dataset, t: []const lex.Token, i: usize) diag.Error!usize {
    if (!at(t, i, .name)) return invalid(cx, t, i);
    return ds.indexOf(t[i].text) orelse cx.diags.fail(error.ParseError, t[i].line, "Variable {s} not found.", .{t[i].text});
}
fn number(cx: proc.ProcCtx, t: []const lex.Token, i: *usize) diag.Error!f64 {
    if (!at(t, i.* + 1, .eq)) return invalid(cx, t, i.* + 1);
    var j = i.* + 2;
    var sign: f64 = 1;
    if (at(t, j, .minus)) {
        sign = -1;
        j += 1;
    }
    if (!at(t, j, .number)) return invalid(cx, t, j);
    const x = std.fmt.parseFloat(f64, t[j].text) catch return invalid(cx, t, j);
    i.* = j + 1;
    return sign * x;
}
fn bounded(cx: proc.ProcCtx, t: []const lex.Token, i: *usize, lo: f64, hi: f64, integer: bool, lo_open: bool) diag.Error!f64 {
    const line = lineOf(t, i.*);
    const word = try std.ascii.allocUpperString(cx.arena, t[i.*].text);
    const x = try number(cx, t, i);
    const low_ok = if (lo_open) x > lo else x >= lo;
    if (!low_ok or x > hi or (integer and x != @trunc(x)))
        return cx.diags.fail(error.ParseError, line, "PROC BCHOICE: the value of {s}= is out of its documented range", .{word});
    return x;
}
fn count(cx: proc.ProcCtx, t: []const lex.Token, i: *usize) diag.Error!f64 {
    return bounded(cx, t, i, 0, std.math.inf(f64), true, false);
}
fn keyword(comptime E: type, cx: proc.ProcCtx, t: []const lex.Token, i: *usize) diag.Error!E {
    if (!at(t, i.* + 1, .eq) or !at(t, i.* + 2, .name)) return invalid(cx, t, i.* + 1);
    const lower = try std.ascii.allocLowerString(cx.arena, t[i.* + 2].text);
    const v = std.meta.stringToEnum(E, lower) orelse return invalid(cx, t, i.* + 2);
    i.* += 3;
    return v;
}
/// `name<(...)>< = value | (list)>` — options that only steer the posterior
/// output (PLOTS=, DIAGNOSTICS=, STATISTICS=); every run that would use them
/// gaps at sampling in `run`.
fn skipRequest(t: []const lex.Token, i: usize) usize {
    var j = i + 1;
    if (at(t, j, .lparen)) j = proc.skipParen(t, j);
    if (at(t, j, .eq)) {
        j += 1;
        if (at(t, j, .lparen)) j = proc.skipParen(t, j) else if (at(t, j, .name)) {
            j += 1;
            if (at(t, j, .lparen)) j = proc.skipParen(t, j);
        }
    }
    return j;
}

pub fn parse(cx: proc.ProcCtx, t: []const lex.Token) diag.Error!Spec {
    var s: Spec = .{ .input = undefined };
    var name: ?[]const u8 = null;
    var qualified: ?usize = null;
    var i: usize = 2;
    while (i < t.len and !at(t, i, .semicolon) and !at(t, i, .eof)) {
        if (!at(t, i, .name)) return invalid(cx, t, i);
        const word = t[i].text;
        if (eq(word, "data") and at(t, i + 1, .eq)) {
            if (name != null) return invalid(cx, t, i);
            i += 2;
            const first = i;
            if (!at(t, i, .name)) return invalid(cx, t, i);
            name = t[i].text;
            i += 1;
            if (at(t, i, .dot)) {
                if (!at(t, i + 1, .name)) return invalid(cx, t, i + 1);
                name = try std.fmt.allocPrint(cx.arena, "{s}.{s}", .{ name.?, t[i + 1].text });
                i += 2;
                qualified = first;
            }
            if (at(t, i, .lparen)) i = proc.skipParen(t, i);
        } else if (eq(word, "nbi")) {
            s.nbi = try count(cx, t, &i);
        } else if (eq(word, "nmc")) {
            s.nmc = try bounded(cx, t, &i, 0, std.math.inf(f64), true, true);
        } else if (oneOf(word, &.{ "thin", "nthin" })) {
            s.thin = try bounded(cx, t, &i, 0, std.math.inf(f64), true, true);
        } else if (oneOf(word, &.{ "nthreads", "nthread" })) {
            const x = try count(cx, t, &i);
            s.nthreads = if (x == 0) 1 else x;
        } else if (eq(word, "ntu")) {
            s.ntu = try count(cx, t, &i);
        } else if (eq(word, "seed")) {
            const line = t[i].line;
            const x = try number(cx, t, &i);
            // p.1186: the largest seed is 2**31-1; <= 0 takes the clock seed.
            if (x != @trunc(x) or x > 2147483647) return cx.diags.fail(error.ParseError, line, "PROC BCHOICE: SEED= must be an integer not above 2**31-1", .{});
            s.seed = if (x > 0) x else null;
        } else if (oneOf(word, &.{ "outpost", "out" })) {
            if (!at(t, i + 1, .eq) or !at(t, i + 2, .name)) return invalid(cx, t, i + 1);
            s.outpost = t[i + 2].text;
            i += 3;
            if (at(t, i, .dot)) i += 2;
            if (at(t, i, .lparen)) i = proc.skipParen(t, i);
        } else if (oneOf(word, &.{ "algorithm", "alg" })) {
            s.algorithm = try keyword(Algorithm, cx, t, &i);
            if (s.algorithm == .default) return invalid(cx, t, i - 1);
        } else if (eq(word, "dic")) {
            s.dic = true;
            i += 1;
        } else if (oneOf(word, &.{ "hitprob", "hitprobability" })) {
            s.hitprob = true;
            i += 1;
        } else if (eq(word, "logpost")) {
            s.logpost = true;
            i += 1;
        } else if (oneOf(word, &.{ "plots", "plot" })) {
            s.plots = true;
            i = skipRequest(t, i);
        } else if (oneOf(word, &.{ "diagnostics", "diag" })) {
            s.diagnostics = true;
            i = skipRequest(t, i);
        } else if (oneOf(word, &.{ "statistics", "stats" })) {
            s.statistics = true;
            i = skipRequest(t, i);
        } else if (eq(word, "accepttol")) {
            s.accepttol = try bounded(cx, t, &i, 0, std.math.inf(f64), false, true);
        } else if (eq(word, "inf")) {
            // p.1182: minimum 1E10, maximum 1E27.
            s.inf = try bounded(cx, t, &i, 1e10, 1e27, false, false);
        } else if (eq(word, "maxtune")) {
            s.maxtune = try count(cx, t, &i);
        } else if (eq(word, "mintune")) {
            s.mintune = try count(cx, t, &i);
        } else if (oneOf(word, &.{ "mchistory", "mchist" })) {
            s.mchistory = try keyword(McHistory, cx, t, &i);
        } else if (eq(word, "noclprint")) {
            s.noclprint = true;
            if (at(t, i + 1, .eq)) s.noclprint_levels = try count(cx, t, &i) else i += 1;
        } else if (eq(word, "scale")) {
            s.scale = try bounded(cx, t, &i, 0, std.math.inf(f64), false, true);
        } else if (eq(word, "targaccept")) {
            // p.1188: between 0.01 and 0.99.
            s.targaccept = try bounded(cx, t, &i, 0.01, 0.99, false, false);
        } else if (eq(word, "tunewt")) {
            // p.1188: between 0 and 1.
            s.tunewt = try bounded(cx, t, &i, 0, 1, false, false);
        } else return cx.diags.fail(error.ParseError, t[i].line, "PROC BCHOICE: option {s} is not a PROC BCHOICE statement option (Table 30.2)", .{word});
    }
    if (!at(t, i, .semicolon)) return invalid(cx, t, i);
    if (s.mintune > s.maxtune) return cx.diags.fail(error.ParseError, 0, "PROC BCHOICE: MINTUNE= exceeds MAXTUNE=", .{});
    const raw = (if (name) |n| cx.lib.find(n) else proc.lastDataset(cx.lib)) orelse return cx.diags.fail(error.ParseError, 0, "PROC BCHOICE: input dataset not found", .{});
    var folded: std.ArrayList(lex.Token) = .empty;
    if (qualified) |q| {
        try folded.appendSlice(cx.arena, t[0..q]);
        try folded.append(cx.arena, .{ .tag = .name, .text = name.?, .line = t[q].line });
        try folded.appendSlice(cx.arena, t[q + 3 ..]);
    }
    s.input = try proc.procInputObs(cx.arena, raw, if (qualified != null) folded.items else t, cx.diags);
    const ds = s.input.ds;
    const upper = try std.ascii.allocUpperString(cx.arena, name orelse raw.name);
    s.data_name = if (std.mem.indexOfScalar(u8, upper, '.') == null) try std.fmt.allocPrint(cx.arena, "WORK.{s}", .{upper}) else upper;

    var bys: by.Statements = .{};
    var classes: std.ArrayList(usize) = .empty;
    var analysis: std.ArrayList(usize) = .empty;
    var model_seen = false;
    i += 1;
    while (i < t.len and !at(t, i, .eof)) {
        if (at(t, i, .semicolon)) {
            i += 1;
            continue;
        }
        var end = i;
        while (end < t.len and !at(t, end, .semicolon) and !at(t, end, .eof)) end += 1;
        if (!at(t, end, .semicolon)) return invalid(cx, t, i);
        const line = t[i].line;
        if (kw(t, i, "class")) {
            // p.1189: CLASS must precede MODEL.
            if (model_seen) return gap(cx, line, "a CLASS statement after MODEL is not implemented", .{});
            var j = i + 1;
            while (j < end and !at(t, j, .slash)) {
                try classes.append(cx.arena, try column(cx, ds, t, j));
                j += 1;
                // ponytail: per-variable and global CLASS options (REF=,
                // ORDER=, ...) shape the design matrix of STAT-BCHOICE-002;
                // skipped here because every analysis gaps at sampling.
                if (at(t, j, .lparen)) j = proc.skipParen(t, j);
            }
        } else if (kw(t, i, "model")) {
            if (model_seen) return invalid(cx, t, i);
            s.class_cols = classes.items;
            try parseModel(cx, ds, t, i + 1, end, &s, &analysis);
            model_seen = true;
        } else if (kw(t, i, "random")) {
            var j = i + 1;
            if (j == end or at(t, j, .slash)) return invalid(cx, t, j);
            while (j < end and !at(t, j, .slash)) : (j += 1) {
                if (at(t, j, .name) and !kw(t, j, "intercept")) try analysis.append(cx.arena, try column(cx, ds, t, j));
            }
            // ponytail: RANDOM options (SUBJECT=, REMEAN=, TYPE=, ...) belong
            // to the random-effects tickets; their variables still count for
            // the missing-value check below.
            while (j < end) : (j += 1) {
                if (at(t, j, .name) and !at(t, j + 1, .eq)) if (ds.indexOf(t[j].text)) |c| try analysis.append(cx.arena, c);
            }
            s.random_effects = true;
        } else if (kw(t, i, "by")) {
            var j = i;
            try bys.read(cx.arena, t, &j);
        } else if (kw(t, i, "preddist")) {
            return gap(cx, line, "PREDDIST statement is not implemented", .{});
        } else if (kw(t, i, "freq") or kw(t, i, "weight")) {
            // Chapter 30 documents no FREQ or WEIGHT statement.
            return invalid(cx, t, i);
        } else if (at(t, i, .name) and !kw(t, i, "x") and parser.isMidStepSkippable(t[i].text)) {
            try parser.noteUnexecuted(cx.diags, t[i..end]);
        } else if (!kw(t, i, "where")) return invalid(cx, t, i);
        i = end + 1;
    }
    if (!model_seen) return cx.diags.fail(error.ParseError, 0, "PROC BCHOICE: a MODEL statement is required", .{});
    s.analysis_cols = analysis.items;
    // Only the last BY statement is used (p.1188).
    const pb = try bys.resolve(cx.arena, ds, cx.diags);
    const cols = try cx.arena.alloc(usize, pb.names.len);
    for (pb.names, 0..) |n, k| cols[k] = ds.indexOf(n).?;
    s.by_cols = cols;
    s.by_desc = pb.desc;
    s.notsorted = pb.notsorted;
    return s;
}

/// MODEL response = <effects> / CHOICESET=(variables) <options>; (p.1191).
fn parseModel(cx: proc.ProcCtx, ds: *const Dataset, t: []const lex.Token, start: usize, end: usize, s: *Spec, analysis: *std.ArrayList(usize)) diag.Error!void {
    var i = start;
    s.response = try column(cx, ds, t, i);
    if (ds.columns.items[s.response].type != .num) return gap(cx, t[i].line, "a character response is not implemented", .{});
    i += 1;
    if (at(t, i, .lparen)) return gap(cx, t[i].line, "MODEL response options are not implemented", .{});
    if (!at(t, i, .eq)) return invalid(cx, t, i);
    i += 1;
    while (i < end and !at(t, i, .slash)) : (i += 1) {
        if (at(t, i, .name)) try analysis.append(cx.arena, try column(cx, ds, t, i));
        s.fixed_effects = true;
    }
    if (at(t, i, .slash)) i += 1;
    var sets: std.ArrayList(usize) = .empty;
    while (i < end) {
        if (kw(t, i, "choiceset") and at(t, i + 1, .eq)) {
            var j = i + 2;
            if (at(t, j, .lparen)) {
                j += 1;
                while (j < end and !at(t, j, .rparen)) : (j += 1) try sets.append(cx.arena, try column(cx, ds, t, j));
                if (!at(t, j, .rparen)) return invalid(cx, t, j);
                j += 1;
            } else {
                try sets.append(cx.arena, try column(cx, ds, t, j));
                j += 1;
            }
            i = j;
        } else {
            // Model options other than CHOICESET= (TYPE=, NEST=, COVPRIOR=,
            // ...) belong to STAT-BCHOICE-002..011.
            return gap(cx, lineOf(t, i), "MODEL option {s} is not implemented", .{if (i < t.len) t[i].text else ""});
        }
    }
    // p.1168 "Always use the CHOICESET= option"; the SAS reaction to its
    // absence, and to a choice-set variable missing from CLASS ("must be a
    // classification variable"), is not verified: both stay gaps.
    if (sets.items.len == 0) return gap(cx, lineOf(t, start), "MODEL without CHOICESET= is not implemented", .{});
    for (sets.items) |c| {
        if (std.mem.indexOfScalar(usize, s.class_cols, c) == null) return gap(cx, lineOf(t, start), "a CHOICESET= variable that is not a CLASS variable is not implemented", .{});
    }
    s.choiceset = sets.items;
}

/// One row of the "Choice Sets Summary" table.
pub const Pattern = struct { sets: usize, total: usize, chosen: usize };
pub const Selected = struct { read: usize = 0, used: usize = 0, patterns: []const Pattern = &.{} };

fn sameKey(x: []const Value, y: []const Value, cols: []const usize) bool {
    for (cols) |c| {
        switch (x[c]) {
            .num => |v| if (y[c] != .num or y[c].num != v) return false,
            .str => |v| if (y[c] != .str or !std.mem.eql(u8, std.mem.trimEnd(u8, y[c].str, " "), std.mem.trimEnd(u8, v, " "))) return false,
        }
    }
    return true;
}

/// Choice sets are consecutive runs of equal CHOICESET= values (p.1192);
/// an alternative is chosen when the response is 1, not chosen when 0
/// (binary choice). Missing values and other response codes have rules
/// (p.1169: the whole choice set may be discarded) not verified against SAS
/// output, so they are refused with error.Unverified.
pub fn select(a: A, s: Spec, rows: []const []const Value) error{ OutOfMemory, Unverified }!Selected {
    var patterns: std.ArrayList(Pattern) = .empty;
    var k: usize = 0;
    while (k < rows.len) {
        var e = k;
        var chosen: usize = 0;
        while (e < rows.len and sameKey(rows[k], rows[e], s.choiceset)) : (e += 1) {
            const r = rows[e];
            for (s.class_cols) |c| if (r[c].isMissing()) return error.Unverified;
            for (s.choiceset) |c| if (r[c].isMissing()) return error.Unverified;
            for (s.analysis_cols) |c| if (r[c].isMissing()) return error.Unverified;
            const y = r[s.response];
            if (y != .num or y.isMissing()) return error.Unverified;
            if (y.num == 1) chosen += 1 else if (y.num != 0) return error.Unverified;
        }
        const total = e - k;
        if (chosen != 1) return error.Unverified;
        for (patterns.items) |*p| {
            if (p.total == total and p.chosen == chosen) {
                p.sets += 1;
                break;
            }
        } else try patterns.append(a, .{ .sets = 1, .total = total, .chosen = chosen });
        k = e;
    }
    return .{ .read = rows.len, .used = rows.len, .patterns = patterns.items };
}

/// Per-BY-group selections; raises the documented BY ordering error.
pub fn plan(cx: proc.ProcCtx, s: Spec) diag.Error![]Selected {
    const slices = try by.checkedSlices(cx.arena, s.input.ds, s.by_cols, s.by_desc, s.notsorted, cx.diags);
    const groups = try cx.arena.alloc(Selected, slices.len);
    for (slices, groups) |slice, *group| {
        group.* = select(cx.arena, s, slice.rows) catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            error.Unverified => return gap(cx, 0, "missing values, non-binary responses or choice sets without exactly one chosen alternative are not implemented", .{}),
        };
    }
    return groups;
}

/// "Model Information" in the reference layout: label column 29 wide, value
/// column 25 wide, title centred by floor over both. Only the binary logit
/// with random and no fixed effects (Gamerman Metropolis) is verified, and
/// only with SEED= given (the clock seed is machine-dependent).
pub fn renderModelInfo(a: A, out: *Out, s: Spec) error{ OutOfMemory, Unverified }!void {
    if (s.fixed_effects or !s.random_effects or s.seed == null) return error.Unverified;
    if (s.algorithm != .default and s.algorithm != .gamerman) return error.Unverified;
    const ds = s.input.ds;
    const rows = [_][2][]const u8{
        .{ "Data Set", s.data_name },
        .{ "Response Variable", ds.columns.items[s.response].name },
        .{ "Type of Model", "Logit" },
        .{ "Type of Choice Response", "Binary" },
        .{ "Fixed Effects Included", "No" },
        .{ "Random Effects Included", "Yes" },
        .{ "Sampling Algorithm", "Gamerman Metropolis" },
        .{ "Burn-In Size", try std.fmt.allocPrint(a, "{d}", .{s.nbi}) },
        .{ "Simulation Size", try std.fmt.allocPrint(a, "{d}", .{s.nmc}) },
        .{ "Thinning", try std.fmt.allocPrint(a, "{d}", .{s.thin}) },
        .{ "Random Number Seed", try std.fmt.allocPrint(a, "{d}", .{s.seed.?}) },
        .{ "Number of Threads", try std.fmt.allocPrint(a, "{d}", .{s.nthreads}) },
    };
    const title = "Model Information";
    try out.appendNTimes(a, ' ', (29 + 25 - title.len) / 2);
    try out.print(a, "{s}\n\n", .{title});
    for (rows) |r| {
        if (r[1].len > 25) return error.Unverified;
        try out.appendSlice(a, r[0]);
        try out.appendNTimes(a, ' ', 29 - r[0].len);
        try out.appendSlice(a, r[1]);
        try out.appendNTimes(a, ' ', 25 - r[1].len);
        try out.append(a, '\n');
    }
}

/// "Choice Sets Summary" in the reference layout: right-aligned columns
/// of widths 7, 10, 16, 16, 12 under two-line headers, title centred by floor
/// over the 61 columns, a one-blank line after the title. Values wider than
/// their column have no SAS listing yet: error.Unverified.
pub fn renderChoiceSummary(a: A, out: *Out, g: Selected) error{ OutOfMemory, Unverified }!void {
    const widths = [_]usize{ 7, 10, 16, 16, 12 };
    const title = "Choice Sets Summary";
    try out.appendNTimes(a, ' ', (61 - title.len) / 2);
    try out.print(a, "{s}\n \n", .{title});
    try out.appendSlice(a, "           Choice           Total          Chosen         Not\n");
    try out.appendSlice(a, "Pattern      Sets    Alternatives    Alternatives      Chosen\n\n");
    for (g.patterns, 1..) |p, k| {
        const cells = [_]usize{ k, p.sets, p.total, p.chosen, p.total - p.chosen };
        for (cells, widths) |c, w| {
            const v = try std.fmt.allocPrint(a, "{d}", .{c});
            if (v.len >= w) return error.Unverified;
            try out.appendNTimes(a, ' ', w - v.len);
            try out.appendSlice(a, v);
        }
        try out.append(a, '\n');
    }
}

/// "Number of Observations": values right-aligned 12 columns past the
/// longest label, title centred by floor (reference listing).
pub fn renderNObs(a: A, out: *Out, g: Selected) error{ OutOfMemory, Unverified }!void {
    const labels = [_][]const u8{ "Number of Observations Read", "Number of Observations Used" };
    const values = [_]usize{ g.read, g.used };
    const width = labels[0].len + 12;
    const title = "Number of Observations";
    try out.appendNTimes(a, ' ', (width - title.len) / 2);
    try out.print(a, "{s}\n\n", .{title});
    for (labels, values) |l, n| {
        const v = try std.fmt.allocPrint(a, "{d}", .{n});
        if (v.len > 11) return error.Unverified;
        try out.appendSlice(a, l);
        try out.appendNTimes(a, ' ', width - l.len - v.len);
        try out.print(a, "{s}\n", .{v});
    }
}

pub fn run(cx: proc.ProcCtx, out: *Out, t: []const lex.Token) diag.Error!void {
    _ = out;
    const s = try parse(cx, t);
    if (s.outpost != null) return gap(cx, 0, "OUTPOST= (posterior samples data set) is not implemented", .{});
    if (s.input.ds.rows.items.len == 0) return gap(cx, 0, "an input data set without observations is not verified against SAS output", .{});
    _ = try plan(cx, s);
    // Every listing continues after the start tables with posterior
    // summaries drawn from the SAS random stream (STAT-BCHOICE-002).
    return gap(cx, 0, "posterior sampling of the choice model (STAT-BCHOICE-002, SAS random stream) is not implemented", .{});
}

test {
    _ = @import("bchoice_tests.zig");
}
