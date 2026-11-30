//! PROC MCMC declarations, basic options, variable roles, BY groups and
//! missing-data selection, SAS/STAT 15.4 Chapter 80 physical pp.6099-6117
//! (PROC MCMC statement, Table 80.1), pp.6119-6120 (BY statement) and
//! pp.6221-6224 (Handling of Missing Data). STAT-MCMC-001.
//!
//! What is implemented: every Table 80.1 option is recognised with its
//! documented default kept in `Spec`; PARMS / PRIOR / HYPERPRIOR / MODEL /
//! BY and the programming statements are read; the data set variables a
//! program references are split into MODEL responses (left of `~`) and
//! covariates; observations are selected per BY group by the MISSING= rule.
//!
//! Verified against a batched SAS 9.4 run of invented data (2026-11-28,
//! recorded in mcmc_tests.zig): the ERROR 22-322 option lists of the PROC
//! statement and of MISSING=, the NMC=0 range message, "The MODEL statement
//! is invalid or missing.", "The PRIOR statement is missing.", the BY
//! ordering error, the "observations are deleted due to missing values" note
//! and the read/used counts of MISSING=CCMODELY (default: a missing covariate
//! drops the row, a missing response is kept and modelled), CC (any missing
//! referenced variable drops the row) and AC (nothing dropped), and the
//! empty / all-missing input errors.
//!
//! What is NOT: every listing continues with posterior sampling from the SAS
//! random stream (STAT-MCMC-002), which opensas does not reproduce, and the
//! start tables ("Parameters" sampling-method and initial-value display,
//! "Missing Data Information Table") have no verified rendering rule yet.
//! `run` therefore raises a D-009 gap (rc 2) once the specification and the
//! selection are checked; the dispatcher drops the body, so no partial
//! listing and no approximate estimate is ever printed.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const lex = @import("../lexer.zig");
const Value = @import("../value.zig").Value;
const Dataset = @import("../dataset.zig").Dataset;
const by = @import("by_groups.zig");
const A = std.mem.Allocator;
const eq = std.ascii.eqlIgnoreCase;
const Out = std.ArrayList(u8);

pub const Missing = enum { ccmodely, completecase, allcase, acmodely };

/// SAS 9.4 ERROR 22-322 text for an unknown PROC MCMC option (batched run,
/// 2026-11-28, `bogus=3`).
pub const proc_options_expected = "Syntax error, expecting one of the following: ;, ACCEPTTOL, AUTOCORLAG, BINARYJOINT, DATA, DIAGNOSTICS, DIC, DISCRETE, INF, INIT, IWISHRWM, " ++
    "JOINTMODEL, LIST, LISTCODE, MAXINDEXPRINT, MAXSUBVALUEPRINT, MAXTUNE, MCHISTORY, MINTUNE, MISSING, MONITOR, NBI, NMC, NOLOGDIST, NTU, OPTIMIZE, " ++
    "OUTPOST, PLOTS, PROPCOV, PROPDIST, REOBSINFO, SCALE, SEED, SIMREPORT, SINGDEN, STATS, TARGACCEPT, TARGACCEPTI, THIN, TRACE, TRUNCMAXSD, TUNEWT.";
/// SAS 9.4 ERROR 22-322 text for `missing=foo` (same run).
pub const missing_expected = "Syntax error, expecting one of the following: ACMODELY, ALLCASE, CCMODELY, COMPLETECASE.";

/// Table 80.1 options with the documented defaults (pp.6100-6117).
pub const Spec = struct {
    input: proc.ProcInput,
    data_name: []const u8 = "",
    nbi: f64 = 1000,
    nmc: f64 = 1000,
    thin: f64 = 1,
    nthreads: f64 = 1,
    ntu: f64 = 500,
    /// p.6115: SEED=0 (default) takes the clock seed.
    seed: ?f64 = null,
    outpost: ?[]const u8 = null,
    missing: Missing = .ccmodely,
    accepttol: f64 = 0.075,
    maxtune: f64 = 24,
    mintune: f64 = 2,
    scale: f64 = 2.38,
    /// p.6116: default depends on the number of parameters.
    targaccept: ?f64 = null,
    targaccepti: f64 = 0.6,
    tunewt: f64 = 0.75,
    singden: f64 = 1e-11,
    simreport: f64 = 0,
    inf: ?f64 = null,
    /// Options whose values only steer posterior output or sampling, all of
    /// which gap with the sampling itself.
    sampling_options: usize = 0,
    diag_none: bool = false,
    stats_none: bool = false,

    parms: []const []const u8 = &.{},
    priors: usize = 0,
    models: usize = 0,
    /// Data set columns left of `~` in MODEL statements.
    responses: []const usize = &.{},
    /// Other data set columns the program references.
    covariates: []const usize = &.{},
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
fn tilde(t: []const lex.Token, i: usize) bool {
    return at(t, i, .caret) and std.mem.eql(u8, t[i].text, "~");
}
fn lineOf(t: []const lex.Token, i: usize) usize {
    return if (i < t.len) t[i].line else 0;
}
fn invalid(cx: proc.ProcCtx, t: []const lex.Token, i: usize) diag.Error {
    return cx.diags.fail(error.ParseError, lineOf(t, i), "PROC MCMC: invalid statement or token {s}", .{if (i < t.len) t[i].text else "<end>"});
}
fn gap(cx: proc.ProcCtx, line: usize, comptime text: []const u8, args: anytype) diag.Error {
    return proc.failGap(cx.diags, line, "PROC MCMC: " ++ text, args);
}
fn oneOf(name: []const u8, list: []const []const u8) bool {
    for (list) |v| if (eq(name, v)) return true;
    return false;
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
/// An iteration count. SAS 9.4 (batched run, NMC=0): the range message is
/// "The parameter value 0 is less than the minimum allowed value of 1."
fn atLeast(cx: proc.ProcCtx, t: []const lex.Token, i: *usize, min: f64) diag.Error!f64 {
    const line = lineOf(t, i.*);
    const word = try std.ascii.allocUpperString(cx.arena, t[i.*].text);
    const x = try number(cx, t, i);
    if (x != @trunc(x)) return cx.diags.fail(error.ParseError, line, "PROC MCMC: {s}= must be an integer", .{word});
    if (x < min) return cx.diags.fail(error.ParseError, line, "The parameter value {d} is less than the minimum allowed value of {d}.", .{ x, min });
    return x;
}
/// Documented ranges whose SAS message is not verified (opensas wording).
fn bounded(cx: proc.ProcCtx, t: []const lex.Token, i: *usize, lo: f64, hi: f64, lo_open: bool) diag.Error!f64 {
    const line = lineOf(t, i.*);
    const word = try std.ascii.allocUpperString(cx.arena, t[i.*].text);
    const x = try number(cx, t, i);
    const low_ok = if (lo_open) x > lo else x >= lo;
    if (!low_ok or x > hi) return cx.diags.fail(error.ParseError, line, "PROC MCMC: the value of {s}= is out of its documented range", .{word});
    return x;
}
/// `name<(...)>< = value | (list)>` for options that only steer sampling or
/// posterior output.
fn skipRequest(t: []const lex.Token, i: usize) usize {
    var j = i + 1;
    if (at(t, j, .lparen)) j = proc.skipParen(t, j);
    if (at(t, j, .eq)) {
        j += 1;
        if (at(t, j, .lparen)) j = proc.skipParen(t, j) else if (at(t, j, .name) or at(t, j, .number)) {
            j += 1;
            if (at(t, j, .lparen)) j = proc.skipParen(t, j);
        }
    }
    return j;
}
fn noneValue(t: []const lex.Token, i: usize) bool {
    return at(t, i + 1, .eq) and kw(t, i + 2, "none") and !at(t, i + 3, .lparen);
}

pub fn parse(cx: proc.ProcCtx, t: []const lex.Token) diag.Error!Spec {
    var s: Spec = .{ .input = undefined };
    var name: ?[]const u8 = null;
    var qualified: ?usize = null;
    var i: usize = 2;
    while (i < t.len and !at(t, i, .semicolon) and !at(t, i, .eof)) {
        if (!at(t, i, .name)) return invalid(cx, t, i);
        const word = t[i].text;
        const line = t[i].line;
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
            s.nbi = try atLeast(cx, t, &i, 0);
        } else if (eq(word, "nmc")) {
            s.nmc = try atLeast(cx, t, &i, 1);
        } else if (oneOf(word, &.{ "thin", "nthin" })) {
            s.thin = try atLeast(cx, t, &i, 1);
        } else if (oneOf(word, &.{ "nthreads", "nthread" })) {
            // p.6108: -1 means every hyperthreaded core (machine-specific).
            const x = try number(cx, t, &i);
            if (x != @trunc(x) or x < -1 or x == 0) return cx.diags.fail(error.ParseError, line, "PROC MCMC: NTHREADS= must be -1 or a positive integer", .{});
            s.nthreads = x;
        } else if (eq(word, "ntu")) {
            s.ntu = try atLeast(cx, t, &i, 0);
        } else if (eq(word, "seed")) {
            const x = try number(cx, t, &i);
            if (x != @trunc(x) or x > 2147483647) return cx.diags.fail(error.ParseError, line, "PROC MCMC: SEED= must be an integer not above 2**31-1", .{});
            s.seed = if (x > 0) x else null;
        } else if (oneOf(word, &.{ "outpost", "out" })) {
            if (!at(t, i + 1, .eq) or !at(t, i + 2, .name)) return invalid(cx, t, i + 1);
            s.outpost = t[i + 2].text;
            i += 3;
            if (at(t, i, .dot)) i += 2;
            if (at(t, i, .lparen)) i = proc.skipParen(t, i);
        } else if (oneOf(word, &.{ "missing", "miss" })) {
            if (!at(t, i + 1, .eq) or !at(t, i + 2, .name)) return invalid(cx, t, i + 1);
            const v = t[i + 2].text;
            s.missing = if (oneOf(v, &.{ "cc", "completecase" })) .completecase else if (oneOf(v, &.{ "ac", "allcase" })) .allcase else if (eq(v, "ccmodely")) .ccmodely else if (eq(v, "acmodely")) .acmodely else {
                try cx.diags.numberedError("22-322", missing_expected);
                try cx.diags.numberedError("76-322", "Syntax error, statement will be ignored.");
                return error.ParseError;
            };
            i += 3;
        } else if (eq(word, "accepttol")) {
            s.accepttol = try bounded(cx, t, &i, 0, std.math.inf(f64), true);
        } else if (eq(word, "maxtune")) {
            s.maxtune = try atLeast(cx, t, &i, 0);
        } else if (eq(word, "mintune")) {
            s.mintune = try atLeast(cx, t, &i, 0);
        } else if (eq(word, "scale")) {
            s.scale = try bounded(cx, t, &i, 0, std.math.inf(f64), true);
        } else if (eq(word, "targaccept")) {
            s.targaccept = try bounded(cx, t, &i, 0.01, 0.99, false);
        } else if (eq(word, "targaccepti")) {
            s.targaccepti = try bounded(cx, t, &i, 0, 1, false);
        } else if (eq(word, "tunewt")) {
            s.tunewt = try bounded(cx, t, &i, 0, 1, false);
        } else if (eq(word, "singden")) {
            s.singden = try bounded(cx, t, &i, 0, 1, true);
        } else if (eq(word, "simreport")) {
            s.simreport = try atLeast(cx, t, &i, 0);
        } else if (eq(word, "inf")) {
            s.inf = try bounded(cx, t, &i, 0, std.math.inf(f64), true);
        } else if (oneOf(word, &.{ "diagnostics", "diag" })) {
            s.diag_none = noneValue(t, i);
            s.sampling_options += 1;
            i = skipRequest(t, i);
        } else if (oneOf(word, &.{ "statistics", "stats" })) {
            s.stats_none = noneValue(t, i);
            s.sampling_options += 1;
            i = skipRequest(t, i);
        } else if (oneOf(word, &.{
            "alg",              "propdist",   "autocorlag", "aclag",     "binaryjoint", "discrete",      "init",
            "dic",              "monitor",    "plots",      "plot",      "jointmodel",  "jointllike",    "nologdist",
            "list",             "listcode",   "trace",      "mchistory", "mchist",      "maxindexprint", "maxiprint",
            "maxsubvalueprint", "maxsvprint", "reobsinfo",  "propcov",   "iwishrwm",    "optimize",      "truncmaxsd",
        })) {
            s.sampling_options += 1;
            i = skipRequest(t, i);
        } else {
            try cx.diags.numberedError("22-322", proc_options_expected);
            try cx.diags.numberedError("76-322", "Syntax error, statement will be ignored.");
            return error.ParseError;
        }
    }
    if (!at(t, i, .semicolon)) return invalid(cx, t, i);
    if (s.mintune > s.maxtune) return cx.diags.fail(error.ParseError, 0, "PROC MCMC: MINTUNE= exceeds MAXTUNE=", .{});
    const raw = (if (name) |n| cx.lib.find(n) else proc.lastDataset(cx.lib)) orelse return cx.diags.fail(error.ParseError, 0, "PROC MCMC: input dataset not found", .{});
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
    var parms: std.ArrayList([]const u8) = .empty;
    var responses: std.ArrayList(usize) = .empty;
    var referenced: std.ArrayList(usize) = .empty;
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
        if (kw(t, i, "run") or kw(t, i, "quit")) {
            i = end + 1;
            continue;
        }
        if (kw(t, i, "by")) {
            var j = i;
            try bys.read(cx.arena, t, &j);
        } else if (kw(t, i, "parms") or kw(t, i, "parm") or kw(t, i, "parameters")) {
            // PARMS name <value> ... </ options>; (p.6125). Names in the
            // statement are parameters, numbers their initial values.
            var j = i + 1;
            if (j == end) return invalid(cx, t, j);
            while (j < end and !at(t, j, .slash)) : (j += 1) {
                if (at(t, j, .name)) try parms.append(cx.arena, t[j].text);
            }
        } else if (kw(t, i, "prior") or kw(t, i, "hyperprior") or kw(t, i, "hyper")) {
            s.priors += 1;
            try refs(cx.arena, ds, t, i + 1, end, &referenced);
        } else if (kw(t, i, "model")) {
            s.models += 1;
            var j = i + 1;
            while (j < end and !tilde(t, j)) : (j += 1) {
                if (at(t, j, .name)) if (ds.indexOf(t[j].text)) |c| try responses.append(cx.arena, c);
            }
            if (!tilde(t, j)) {
                // MODEL GENERAL(...)-style likelihoods without `~` are
                // covered by STAT-MCMC-003 and later.
                return gap(cx, line, "a MODEL statement without '~' is not implemented", .{});
            }
            try refs(cx.arena, ds, t, j + 1, end, &referenced);
        } else if (kw(t, i, "random")) {
            return gap(cx, line, "RANDOM statement (STAT-MCMC-002 and later) is not implemented", .{});
        } else if (kw(t, i, "preddist")) {
            return gap(cx, line, "PREDDIST statement is not implemented", .{});
        } else if (kw(t, i, "uds")) {
            return gap(cx, line, "UDS statement is not implemented", .{});
        } else if (kw(t, i, "where")) {
            // procInputObs applied it.
        } else {
            // Programming statements (ARRAY, assignments, IF, BEGINCNST, ...):
            // their data set variables are covariates (p.6221).
            try refs(cx.arena, ds, t, i, end, &referenced);
        }
        i = end + 1;
    }
    // SAS 9.4 (batched run): no MODEL statement, then PARMS without PRIOR.
    if (s.models == 0) return cx.diags.fail(error.ParseError, 0, "The MODEL statement is invalid or missing.", .{});
    if (parms.items.len > 0 and s.priors == 0) return cx.diags.fail(error.ParseError, 0, "The PRIOR statement is missing.", .{});
    s.parms = parms.items;
    s.responses = responses.items;
    var covariates: std.ArrayList(usize) = .empty;
    for (referenced.items) |c| {
        if (std.mem.indexOfScalar(usize, responses.items, c) == null and std.mem.indexOfScalar(usize, covariates.items, c) == null) try covariates.append(cx.arena, c);
    }
    s.covariates = covariates.items;
    // Only the last BY statement is used (p.6119).
    const pb = try bys.resolve(cx.arena, ds, cx.diags);
    const cols = try cx.arena.alloc(usize, pb.names.len);
    for (pb.names, 0..) |n, k| cols[k] = ds.indexOf(n).?;
    s.by_cols = cols;
    s.by_desc = pb.desc;
    s.notsorted = pb.notsorted;
    return s;
}

/// Data set columns named in t[start..end], skipping function names.
fn refs(a: A, ds: *const Dataset, t: []const lex.Token, start: usize, end: usize, out: *std.ArrayList(usize)) !void {
    for (start..end) |j| {
        if (!at(t, j, .name) or at(t, j + 1, .lparen)) continue;
        if (ds.indexOf(t[j].text)) |c| if (std.mem.indexOfScalar(usize, out.items, c) == null) try out.append(a, c);
    }
}

pub const Selected = struct { read: usize = 0, used: usize = 0, missing_responses: usize = 0 };

/// MISSING= rule (p.6116, pp.6221-6222), counts checked against SAS 9.4.
pub fn select(s: Spec, rows: []const []const Value) Selected {
    var g: Selected = .{ .read = rows.len };
    for (rows) |row| {
        var cov_missing = false;
        for (s.covariates) |c| cov_missing = cov_missing or row[c].isMissing();
        var resp_missing: usize = 0;
        for (s.responses) |c| {
            if (row[c].isMissing()) resp_missing += 1;
        }
        const keep = switch (s.missing) {
            .ccmodely => !cov_missing,
            .completecase => !cov_missing and resp_missing == 0,
            .allcase => true,
            .acmodely => true,
        };
        if (!keep) continue;
        g.used += 1;
        if (s.missing == .ccmodely or s.missing == .acmodely) g.missing_responses += resp_missing;
    }
    return g;
}

/// Per-BY-group selections, with the deletion note and the documented
/// empty / all-missing errors. Raises the BY ordering error.
pub fn plan(cx: proc.ProcCtx, s: Spec) diag.Error![]Selected {
    const slices = try by.checkedSlices(cx.arena, s.input.ds, s.by_cols, s.by_desc, s.notsorted, cx.diags);
    if (s.input.ds.rows.items.len == 0) {
        // SAS 9.4 (batched run): an empty input data set.
        return cx.diags.fail(error.ExecError, 0, "There are no observations in the input data set. The log likelihood is not valid and the procedure will exit.", .{});
    }
    const groups = try cx.arena.alloc(Selected, slices.len);
    for (slices, groups) |slice, *g| {
        g.* = select(s, slice.rows);
        const dropped = g.read - g.used;
        // SAS 9.4 (batched run) wording, singular and plural.
        if (dropped == 1) try cx.diags.note(0, "1 observation is deleted due to missing values in the input data set.", .{}) else if (dropped > 1) try cx.diags.note(0, "{d} observations are deleted due to missing values in the input data set.", .{dropped});
        if (g.used == 0) return cx.diags.fail(error.ExecError, 0, "All observations in the input data set contain missing values. The log likelihood is not valid and the procedure will exit.", .{});
    }
    return groups;
}

pub fn run(cx: proc.ProcCtx, out: *Out, t: []const lex.Token) diag.Error!void {
    _ = out;
    const s = try parse(cx, t);
    if (s.outpost != null) return gap(cx, 0, "OUTPOST= (posterior samples data set) is not implemented", .{});
    if (s.missing == .acmodely) return gap(cx, 0, "MISSING=ACMODELY is not verified against SAS output", .{});
    _ = try plan(cx, s);
    // Every listing continues after the start tables with posterior
    // sampling from the SAS random stream (STAT-MCMC-002).
    return gap(cx, 0, "posterior sampling (STAT-MCMC-002, SAS random stream) and the start tables are not implemented", .{});
}

test {
    _ = @import("mcmc_tests.zig");
}
