//! PROC SURVEYMEANS declarations, variable roles, observation selection and
//! the default listing (Data Summary, Class Level Information, Stratum
//! Information, Statistics with the Taylor-series variance), SAS/STAT 15.4
//! chapter 121, physical pp.9907-9935. Every documented feature whose result
//! or layout has not been checked against a reference is a D-009 gap (rc 2)
//! raised before any listing text of its BY group is produced.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const parser = @import("../parser.zig");
const lex = @import("../lexer.zig");
const format = @import("../format.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Value = @import("../value.zig").Value;
const by = @import("by_groups.zig");
const variable_lists = @import("variable_lists.zig");
const ods_table = @import("ods_table.zig");
const design = @import("survey_design.zig");
const tQuantile = @import("univ_inference.zig").tQuantile;
const A = std.mem.Allocator;
const eq = std.ascii.eqlIgnoreCase;
const Out = std.ArrayList(u8);

pub const Population = union(enum) {
    none,
    /// TOTAL=value: the same population total for every stratum.
    total: f64,
    /// RATE=value as a proportion: the same sampling rate for every stratum.
    rate: f64,
    /// TOTAL=data set: stratum variables plus `_TOTAL_`.
    total_data: *Dataset,
};

pub const Spec = struct {
    input: proc.ProcInput,
    plots_none: bool = false,
    /// Analysis variables in VAR order (all eligible numeric ones by default).
    vars: []const usize = &.{},
    /// Numeric variables analysed as categorical (CLASS statement).
    classes: []const usize = &.{},
    weight: ?usize = null,
    strata: []const usize = &.{},
    clusters: []const usize = &.{},
    /// STRATA / LIST.
    list: bool = false,
    by_cols: []const usize = &.{},
    by_desc: []const bool = &.{},
    notsorted: bool = false,
    /// MISSING: missing STRATA and CLUSTER values are valid levels.
    missing: bool = false,
    alpha: f64 = 0.05,
    population: Population = .none,
    /// False when the PROC statement selects statistics without NOBS (the
    /// N column is then absent; STAT-COMMON-016 reference listing).
    show_n: bool = true,
    /// False for a MEAN STDERR selection without CLM.
    show_clm: bool = true,
    /// VARMETHOD= (physical p.9922); replication uses survey_design.zig.
    varmethod: enum { taylor, jk, brr } = .taylor,
    /// True when VARMETHOD= was given (the REPWEIGHTS default NOTE).
    varmethod_set: bool = false,
    /// RATE=data set (`_RATE_` per stratum).
    rate_data: ?*Dataset = null,
    /// FORMAT statement entries (over the attached formats).
    formats: []const proc.VarSpec = &.{},
    /// STRATA / NOCOLLAPSE.
    nocollapse: bool = false,
    repweights: ?RepWeights = null,
    /// NOMCAR (physical p.9935): missing analysis values form a domain.
    nomcar: bool = false,
    /// ORDER= for categorical levels (physical p.9915; default INTERNAL).
    order: enum { internal, formatted, data } = .internal,
    /// NOSPARSE (physical p.9915): analysis variables with zero frequency
    /// are not displayed.
    nosparse: bool = false,
    /// VARHEADER= (physical p.9922): headings of DOMAIN and Stratum
    /// Information STRATA variables only.
    varheader: enum { name, label, namelabel } = .name,
};

/// REPWEIGHTS statement, physical pp.9931-9932.
pub const RepWeights = struct {
    cols: []const usize,
    /// DF= (default: the number of replicate weight variables).
    df: ?f64 = null,
    /// JKCOEFS= / REPCOEFS=: one value for all replicates or one each.
    coefs: ?[]const f64 = null,
    negative: bool = false,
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
    return cx.diags.fail(error.ParseError, lineOf(t, i), "PROC SURVEYMEANS: invalid statement or token {s}", .{if (i < t.len) t[i].text else "<end>"});
}
fn gap(cx: proc.ProcCtx, line: usize, comptime text: []const u8, args: anytype) diag.Error {
    return proc.failGap(cx.diags, line, "PROC SURVEYMEANS: " ++ text, args);
}
fn oneOf(name: []const u8, list: []const []const u8) bool {
    for (list) |v| if (eq(name, v)) return true;
    return false;
}

/// Statistic keywords of the PROC statement (physical pp.9917-9921). The
/// default set NOBS MEAN STDERR CLM is what the listing shows; any explicit
/// selection belongs to the statistic-keyword tickets.
const statistic_keywords = [_][]const u8{ "all", "clm", "clsum", "cv", "cvsum", "df", "geomean", "gmclm", "gmstderr", "lclm", "lclsum", "lgmclm", "max", "mean", "median", "min", "nmiss", "nobs", "q1", "q3", "range", "ratio", "std", "stderr", "sum", "sumwgt", "t", "uclm", "uclsum", "ugmclm", "var", "varsum", "deciles", "quartiles", "percentile", "quantile", "pctl" };
/// The default listing's columns, in bit order of the selection mask.
const shown_keywords = [_][]const u8{ "nobs", "mean", "stderr", "clm" };
const later_options = [_][]const u8{ "stacking", "plots", "plot", "nonsymcl", "symcl", "varmethod", "ncluster", "nclu", "nstrata", "nstr", "nmiss" };
const later_statements = [_][]const u8{ "domain", "subgroup", "poststrata", "ratio" };

fn number(cx: proc.ProcCtx, t: []const lex.Token, i: usize) diag.Error!f64 {
    if (!at(t, i, .number)) return invalid(cx, t, i);
    return std.fmt.parseFloat(f64, t[i].text) catch invalid(cx, t, i);
}

/// Variable names up to `end` or a slash, with the SAS variable-list forms
/// (a--b, a-numeric-b, x1-x3, prefix:, _NUMERIC_ ...) of the shared expander.
fn columns(cx: proc.ProcCtx, ds: *const Dataset, t: []const lex.Token, start: usize, end: usize, stop: *usize) diag.Error![]const usize {
    var cols: std.ArrayList(usize) = .empty;
    var j = start;
    while (j < end and !at(t, j, .slash)) {
        if (!at(t, j, .name)) return invalid(cx, t, j);
        const names = try variable_lists.next(cx.arena, ds, t[0..end], &j, cx.diags);
        for (names) |nm| {
            const c = ds.indexOf(nm) orelse return cx.diags.fail(error.ParseError, t[start].line, "Variable {s} not found.", .{nm});
            if (std.mem.indexOfScalar(usize, cols.items, c) == null) try cols.append(cx.arena, c);
        }
    }
    stop.* = j;
    return cols.items;
}

/// `have` followed by the columns of `more` not already in it.
fn appendNew(a: A, have: []const usize, more: []const usize) ![]const usize {
    var list: std.ArrayList(usize) = .empty;
    try list.appendSlice(a, have);
    for (more) |c| if (std.mem.indexOfScalar(usize, list.items, c) == null) try list.append(a, c);
    return list.items;
}

pub fn parse(cx: proc.ProcCtx, t: []const lex.Token) diag.Error!Spec {
    var s: Spec = .{ .input = undefined };
    var name: ?[]const u8 = null;
    var qualified: ?usize = null;
    var total_name: ?[]const u8 = null;
    var total_line: usize = 0;
    var rate_named = false;
    var chosen: u4 = 0;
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
        } else if ((eq(word, "total") or eq(word, "n")) and at(t, i + 1, .eq)) {
            if (s.population != .none or total_name != null) return cx.diags.fail(error.ParseError, t[i].line, "PROC SURVEYMEANS: only one of TOTAL= and RATE= may be specified", .{});
            if (at(t, i + 2, .name)) {
                total_name = t[i + 2].text;
                total_line = t[i].line;
                i += 3;
                if (at(t, i, .dot)) {
                    if (!at(t, i + 1, .name)) return invalid(cx, t, i + 1);
                    total_name = try std.fmt.allocPrint(cx.arena, "{s}.{s}", .{ total_name.?, t[i + 1].text });
                    i += 2;
                }
            } else {
                const x = try number(cx, t, i + 2);
                if (!(x > 0)) return cx.diags.fail(error.ParseError, t[i].line, "PROC SURVEYMEANS: TOTAL= must be positive", .{});
                s.population = .{ .total = x };
                i += 3;
            }
        } else if ((eq(word, "rate") or eq(word, "r")) and at(t, i + 1, .eq)) {
            if (s.population != .none or total_name != null) return cx.diags.fail(error.ParseError, t[i].line, "PROC SURVEYMEANS: only one of TOTAL= and RATE= may be specified", .{});
            if (at(t, i + 2, .name)) {
                total_name = t[i + 2].text;
                total_line = t[i].line;
                rate_named = true;
                i += 3;
                if (at(t, i, .dot)) {
                    if (!at(t, i + 1, .name)) return invalid(cx, t, i + 1);
                    total_name = try std.fmt.allocPrint(cx.arena, "{s}.{s}", .{ total_name.?, t[i + 1].text });
                    i += 2;
                }
                continue;
            }
            const x = try number(cx, t, i + 2);
            // Physical p.9916: a proportion in (0,1), or a percentage in
            // [1,100]; the value 1 means 100%.
            if (!(x > 0 and x <= 100)) return cx.diags.fail(error.ParseError, t[i].line, "PROC SURVEYMEANS: RATE= must be a positive proportion or percentage", .{});
            s.population = .{ .rate = if (x < 1) x else x / 100 };
            i += 3;
        } else if (eq(word, "alpha") and at(t, i + 1, .eq)) {
            const x = try number(cx, t, i + 2);
            if (!(x > 0 and x < 1)) return cx.diags.fail(error.ParseError, t[i].line, "PROC SURVEYMEANS: ALPHA= must be between 0 and 1", .{});
            s.alpha = x;
            i += 3;
        } else if (eq(word, "missing")) {
            s.missing = true;
            i += 1;
        } else if (eq(word, "order") and at(t, i + 1, .eq)) {
            if (!at(t, i + 2, .name)) return invalid(cx, t, i + 2);
            const v = t[i + 2].text;
            s.order = if (eq(v, "internal")) .internal else if (eq(v, "formatted")) .formatted else if (eq(v, "data")) .data else return invalid(cx, t, i + 2);
            i += 3;
        } else if (eq(word, "nomcar")) {
            s.nomcar = true;
            i += 1;
        } else if (eq(word, "nosparse")) {
            s.nosparse = true;
            i += 1;
        } else if (eq(word, "varheader") and at(t, i + 1, .eq)) {
            if (!at(t, i + 2, .name)) return invalid(cx, t, i + 2);
            const v = t[i + 2].text;
            s.varheader = if (eq(v, "name")) .name else if (eq(v, "label")) .label else if (eq(v, "namelabel")) .namelabel else return invalid(cx, t, i + 2);
            i += 3;
        } else if (eq(word, "df") and at(t, i + 1, .eq)) {
            return gap(cx, t[i].line, "option DF= is not implemented", .{});
        } else if (oneOf(word, &shown_keywords)) {
            // ponytail: only selections of the default columns are verified
            // (MEAN STDERR CLM, with or without NOBS); any other keyword is a
            // gap below, and a selection lacking MEAN, STDERR or CLM after
            // the loop.
            for (shown_keywords, 0..) |k, b| if (eq(word, k)) {
                chosen |= @as(u4, 1) << @intCast(b);
            };
            i += 1;
        } else if (oneOf(word, &statistic_keywords)) {
            return gap(cx, t[i].line, "statistic keyword {s} is not implemented", .{word});
        } else if (eq(word, "varmethod") and at(t, i + 1, .eq)) {
            if (!at(t, i + 2, .name)) return invalid(cx, t, i + 2);
            const v = t[i + 2].text;
            if (at(t, i + 3, .lparen)) return gap(cx, t[i].line, "VARMETHOD={s} method options are not implemented", .{v});
            if (eq(v, "taylor")) s.varmethod = .taylor else if (eq(v, "jk") or eq(v, "jackknife")) s.varmethod = .jk else if (eq(v, "brr")) s.varmethod = .brr else if (eq(v, "bootstrap")) {
                return gap(cx, t[i].line, "VARMETHOD=BOOTSTRAP is not implemented", .{});
            } else return cx.diags.fail(error.ParseError, t[i].line, "PROC SURVEYMEANS: VARMETHOD={s} is not a valid variance estimation method", .{v});
            s.varmethod_set = true;
            i += 3;
        } else if (oneOf(word, &.{ "plots", "plot" }) and proc.plotsNone(t, i) != null) {
            // SAS 9.4 run: PLOTS=NONE draws no graph and changes no table;
            // with ODS Graphics off it says nothing.
            s.plots_none = true;
            i = proc.plotsNone(t, i).?;
        } else if (oneOf(word, &later_options)) {
            return gap(cx, t[i].line, "option {s} is not implemented", .{word});
        } else return invalid(cx, t, i);
    }
    if (!at(t, i, .semicolon)) return invalid(cx, t, i);
    if (chosen != 0) {
        // Verified selections: MEAN STDERR CLM with or without NOBS, and
        // MEAN STDERR (SAS 9.4 reference listings, STAT-COMMON-016).
        if (chosen != 0b1110 and chosen != 0b1111 and chosen != 0b0110) return gap(cx, t[0].line, "a statistic-keyword selection other than MEAN STDERR [CLM] (CLM with or without NOBS) is not implemented", .{});
        s.show_n = chosen & 1 != 0;
        s.show_clm = chosen & 0b1000 != 0;
    }
    const raw = (if (name) |n| cx.lib.find(n) else proc.lastDataset(cx.lib)) orelse return cx.diags.fail(error.ParseError, 0, "PROC SURVEYMEANS: input dataset not found", .{});
    if (total_name) |n| {
        const found = cx.lib.find(n) orelse return cx.diags.fail(error.ParseError, total_line, "PROC SURVEYMEANS: {s}= data set {s} not found", .{ if (rate_named) "RATE" else "TOTAL", n });
        if (rate_named) s.rate_data = found else s.population = .{ .total_data = found };
    }
    var folded: std.ArrayList(lex.Token) = .empty;
    if (qualified) |q| {
        try folded.appendSlice(cx.arena, t[0..q]);
        try folded.append(cx.arena, .{ .tag = .name, .text = name.?, .line = t[q].line });
        try folded.appendSlice(cx.arena, t[q + 3 ..]);
    }
    s.input = try proc.procInputObs(cx.arena, raw, if (qualified != null) folded.items else t, cx.diags);
    const ds = s.input.ds;
    var bys: by.Statements = .{};
    var var_seen = false;
    var vars: std.ArrayList(usize) = .empty;
    var classes: std.ArrayList(usize) = .empty;
    var formats: std.ArrayList(proc.VarSpec) = .empty;
    i += 1;
    while (i < t.len and !at(t, i, .eof)) {
        if (at(t, i, .semicolon)) {
            i += 1;
            continue;
        }
        var end = i;
        while (end < t.len and !at(t, end, .semicolon) and !at(t, end, .eof)) end += 1;
        if (!at(t, end, .semicolon)) return invalid(cx, t, i);
        var stop: usize = end;
        if (kw(t, i, "var")) {
            const cols = try columns(cx, ds, t, i + 1, end, &stop);
            if (stop != end or cols.len == 0) return invalid(cx, t, stop);
            var_seen = true;
            for (cols) |c| if (std.mem.indexOfScalar(usize, vars.items, c) == null) try vars.append(cx.arena, c);
        } else if (kw(t, i, "class")) {
            const cols = try columns(cx, ds, t, i + 1, end, &stop);
            if (stop != end or cols.len == 0) return invalid(cx, t, stop);
            for (cols) |c| if (std.mem.indexOfScalar(usize, classes.items, c) == null) try classes.append(cx.arena, c);
        } else if (kw(t, i, "weight")) {
            // Physical p.9934: only the first WEIGHT statement is used; the
            // warning wording is the SAS 9.4 log's.
            if (s.weight != null) {
                try cx.diags.warn(t[i].line, "Multiple WEIGHT statements. Only the first WEIGHT statement will be used.", .{});
                i = end + 1;
                continue;
            }
            if (end != i + 2 or !at(t, i + 1, .name)) return invalid(cx, t, i + 1);
            const c = ds.indexOf(t[i + 1].text) orelse return cx.diags.fail(error.ParseError, t[i].line, "Variable {s} not found.", .{t[i + 1].text});
            if (ds.columns.items[c].type != .num) return cx.diags.fail(error.ParseError, t[i].line, "PROC SURVEYMEANS: WEIGHT variable {s} must be numeric", .{t[i + 1].text});
            s.weight = c;
        } else if (kw(t, i, "strata") or kw(t, i, "stratum")) {
            // Physical p.9933: multiple STRATA statements are allowed; their
            // variables together define the strata (as one statement would).
            const cols = try columns(cx, ds, t, i + 1, end, &stop);
            if (cols.len == 0) return invalid(cx, t, stop);
            s.strata = try appendNew(cx.arena, s.strata, cols);
            if (stop != end) {
                var j = stop + 1;
                if (j == end) return invalid(cx, t, j);
                while (j < end) : (j += 1) {
                    // NOCOLLAPSE is not documented for SURVEYMEANS but SAS 9.4
                    // accepts it (same listing without single-unit strata).
                    if (kw(t, j, "list")) s.list = true else if (kw(t, j, "nocollapse")) s.nocollapse = true else return invalid(cx, t, j);
                }
            }
        } else if (kw(t, i, "cluster") or kw(t, i, "clusters")) {
            // Physical p.9925: variables of all CLUSTER statements together
            // define the clusters.
            const cols = try columns(cx, ds, t, i + 1, end, &stop);
            if (stop != end or cols.len == 0) return invalid(cx, t, stop);
            s.clusters = try appendNew(cx.arena, s.clusters, cols);
        } else if (kw(t, i, "by")) {
            var j = i;
            try bys.read(cx.arena, t, &j);
        } else if (kw(t, i, "format")) {
            var j = i;
            try proc.parseProcFormat(cx.arena, t[0 .. end + 1], &j, &formats);
        } else if (kw(t, i, "repweights")) {
            if (s.repweights != null) return gap(cx, t[i].line, "several REPWEIGHTS statements are not implemented", .{});
            const cols = try columns(cx, ds, t, i + 1, end, &stop);
            if (cols.len == 0) return invalid(cx, t, stop);
            for (cols) |c| if (ds.columns.items[c].type != .num) return cx.diags.fail(error.ParseError, t[i].line, "PROC SURVEYMEANS: REPWEIGHTS variable {s} must be numeric", .{ds.columns.items[c].name});
            var rw: RepWeights = .{ .cols = cols };
            if (stop != end) {
                var j = stop + 1;
                if (j == end) return invalid(cx, t, j);
                while (j < end) {
                    if ((kw(t, j, "jkcoefs") or kw(t, j, "jkcoef") or kw(t, j, "repcoefs") or kw(t, j, "repcoef")) and at(t, j + 1, .eq)) {
                        j += 2;
                        if (at(t, j, .name)) return gap(cx, t[j].line, "REPWEIGHTS coefficient data set is not implemented", .{});
                        const paren = at(t, j, .lparen);
                        if (paren) j += 1;
                        var list: std.ArrayList(f64) = .empty;
                        while (j < end and (at(t, j, .number) or at(t, j, .comma))) : (j += 1) {
                            if (at(t, j, .comma)) continue;
                            const x = try number(cx, t, j);
                            if (!(x >= 0)) return cx.diags.fail(error.ParseError, t[j].line, "PROC SURVEYMEANS: replicate coefficients must be nonnegative", .{});
                            try list.append(cx.arena, x);
                        }
                        if (paren) {
                            if (!at(t, j, .rparen)) return invalid(cx, t, j);
                            j += 1;
                        }
                        if (list.items.len == 0) return invalid(cx, t, j);
                        if (list.items.len != 1 and list.items.len != cols.len) return cx.diags.fail(error.ParseError, t[i].line, "PROC SURVEYMEANS: the number of replicate coefficients must equal the number of REPWEIGHTS variables", .{});
                        rw.coefs = list.items;
                    } else if (kw(t, j, "df") and at(t, j + 1, .eq)) {
                        const x = try number(cx, t, j + 2);
                        if (!(x > 0)) return cx.diags.fail(error.ParseError, t[j].line, "PROC SURVEYMEANS: REPWEIGHTS DF= must be positive", .{});
                        rw.df = x;
                        j += 3;
                    } else if (kw(t, j, "negative") or kw(t, j, "neg")) {
                        rw.negative = true;
                        j += 1;
                    } else return invalid(cx, t, j);
                }
            }
            s.repweights = rw;
        } else if (kw(t, i, "label") or kw(t, i, "attrib")) {
            // ponytail: labels attached in the step are not applied; data set
            // labels are (SAS 9.4 reference runs, Label columns).
            return gap(cx, t[i].line, "{s} statement is not implemented", .{t[i].text});
        } else if (at(t, i, .name) and oneOf(t[i].text, &later_statements)) {
            return gap(cx, t[i].line, "{s} statement is not implemented", .{t[i].text});
        } else if (at(t, i, .name) and !kw(t, i, "x") and parser.isMidStepSkippable(t[i].text)) {
            try parser.noteUnexecuted(cx.diags, t[i..end]);
        } else if (!kw(t, i, "where")) return invalid(cx, t, i);
        i = end + 1;
    }
    const pb = try bys.resolve(cx.arena, ds, cx.diags);
    const by_cols = try cx.arena.alloc(usize, pb.names.len);
    for (pb.names, 0..) |n, k| by_cols[k] = ds.indexOf(n).?;
    s.by_cols = by_cols;
    s.by_desc = pb.desc;
    s.notsorted = pb.notsorted;
    s.formats = formats.items;
    s.classes = classes.items;
    if (!var_seen) {
        // Physical p.9933: without VAR, every numeric variable that has no
        // other role, plus the CLASS variables.
        for (ds.columns.items, 0..) |c, ci| {
            const role = (s.weight != null and s.weight.? == ci) or
                std.mem.indexOfScalar(usize, s.strata, ci) != null or
                std.mem.indexOfScalar(usize, s.clusters, ci) != null or
                std.mem.indexOfScalar(usize, s.by_cols, ci) != null or
                (if (s.repweights) |rw| std.mem.indexOfScalar(usize, rw.cols, ci) != null else false);
            if (role) continue;
            if (c.type == .num or std.mem.indexOfScalar(usize, s.classes, ci) != null) try vars.append(cx.arena, ci);
        }
        if (vars.items.len == 0) return cx.diags.fail(error.ParseError, 0, "PROC SURVEYMEANS: no analysis variables", .{});
    }
    s.vars = vars.items;
    if (s.repweights != null) {
        // SAS 9.4 log texts (reference runs).
        if (!s.varmethod_set) try cx.diags.note(0, "When you specify a REPWEIGHTS statement, VARMETHOD=JACKKNIFE is used by default (unless you specify VARMETHOD=BRR or VARMETHOD=BOOTSTRAP).", .{});
        if (s.weight == null) try cx.diags.note(0, "There is a REPWEIGHTS statement but no WEIGHT statement. The average replicate weight is used as the weight.", .{});
        if (s.population == .rate) {
            if (s.varmethod == .brr) return gap(cx, 0, "RATE= with REPWEIGHTS and VARMETHOD=BRR is not verified", .{});
            try cx.diags.note(0, "VARMETHOD=JACKKNIFE does not use the RATE= option.", .{});
        }
        if (s.strata.len > 0) try cx.diags.warn(0, "The STRATA statement is not used when there is a REPWEIGHTS statement.", .{});
        if (s.clusters.len > 0) try cx.diags.warn(0, "The CLUSTER statement is not used when there is a REPWEIGHTS statement.", .{});
    }
    return s;
}

fn isMissing(v: Value) bool {
    return switch (v) {
        .num => |x| std.math.isNan(x),
        .str => |text| std.mem.trim(u8, text, " ").len == 0,
    };
}
fn sameValue(x: Value, y: Value) bool {
    return switch (x) {
        .num => proc.cmpValue(x, y) == .eq,
        .str => |text| y == .str and std.mem.eql(u8, std.mem.trimEnd(u8, text, " "), std.mem.trimEnd(u8, y.str, " ")),
    };
}

pub const Selected = struct {
    rows: []const []const Value,
    read: usize,
};

/// Observation selection, physical pp.9934-9935: a missing or nonpositive
/// WEIGHT value drops the observation; a missing STRATA or CLUSTER value
/// drops it unless MISSING is specified. Analysis-variable missing values do
/// not select here: they are handled per variable.
pub fn select(a: A, s: Spec, rows: []const []const Value) !Selected {
    var kept: std.ArrayList([]const Value) = .empty;
    outer: for (rows) |row| {
        if (s.weight) |w| if (!(row[w].num > 0)) continue;
        if (!s.missing) {
            for (s.strata) |c| if (isMissing(row[c])) continue :outer;
            for (s.clusters) |c| if (isMissing(row[c])) continue :outer;
        }
        try kept.append(a, row);
    }
    return .{ .rows = kept.items, .read = rows.len };
}

const KeyOrder = struct {
    rows: []const []const Value,
    strata: []const usize,
    clusters: []const usize,
    fn compare(self: KeyOrder, x: usize, y: usize, with_clusters: bool) std.math.Order {
        for (self.strata) |c| {
            const o = proc.cmpValue(self.rows[x][c], self.rows[y][c]);
            if (o != .eq) return o;
        }
        if (with_clusters) for (self.clusters) |c| {
            const o = proc.cmpValue(self.rows[x][c], self.rows[y][c]);
            if (o != .eq) return o;
        };
        return .eq;
    }
    fn less(self: KeyOrder, x: usize, y: usize) bool {
        return self.compare(x, y, true) == .lt;
    }
};

const Item = struct {
    col: usize,
    level: ?[]const u8,
    n: usize,
    /// Per-stratum counts for the Stratum Information table.
    stratum_n: []const usize,
    est: design.Estimate,
    /// Degrees of freedom of the design the estimate used.
    df: f64,
    lower: f64,
    upper: f64,
};

fn fixed(a: A, x: f64, decimals: usize) ![]const u8 {
    if (std.math.isNan(x)) return ".";
    // SAS 9.4 reference run: 2134252.5 prints 2134253 (half away from zero).
    if (decimals == 0) return std.fmt.allocPrint(a, "{d:.0}", .{@round(x)});
    return std.fmt.allocPrint(a, "{d:.[1]}", .{ x, decimals });
}
/// Mean and Std Error cells, the template's D12.3 (SAS 9.4 reference runs
/// and `put(x, d12.3)`): six decimals below 1e4, or more to keep three
/// significant digits (5.77e-7 -> 0.000000577); integers from 1e4
/// (12345.678 -> 12346, 99999.5 -> 100000). Null: not verified (gap).
/// ponytail: local rule, because src/format.zig renders D12.3 of 4.5 as
/// 4.50000000 (SAS: 4.500000); reported to the coordinator.
fn dText(a: A, x: f64) !?[]const u8 {
    if (std.math.isNan(x)) return ".";
    const ax = @abs(x);
    if (ax >= 1e4) {
        const text = try fixed(a, x, 0);
        return if (text.len > 12) null else text;
    }
    if (ax == 0) return try fixed(a, x, 6);
    const lead: f64 = @floor(std.math.log10(ax));
    const need: f64 = 2 - lead;
    if (need > 9) return null;
    return try fixed(a, x, @intFromFloat(@max(6, need)));
}
/// A variable label (blank labels count as none, SAS 9.4 reference run).
fn labelOf(ds: *const Dataset, c: usize) ?[]const u8 {
    const text = std.mem.trim(u8, ds.columns.items[c].label orelse return null, " ");
    return if (text.len == 0) null else text;
}
/// Label cells are 20 wide; words wrap, one word longer than 20 is cut at
/// 20 (SAS 9.4 reference runs). Null: a long word among others (not
/// verified).
fn wrapLabel(a: A, text: []const u8) !?[]const []const u8 {
    var lines: std.ArrayList([]const u8) = .empty;
    if (std.mem.indexOfScalar(u8, text, ' ') == null) {
        var k: usize = 0;
        while (k < text.len) : (k += 20) try lines.append(a, text[k..@min(text.len, k + 20)]);
        return lines.items;
    }
    var it = std.mem.tokenizeScalar(u8, text, ' ');
    var start: ?usize = null;
    var end: usize = 0;
    while (it.next()) |word| {
        if (word.len > 20) return null;
        const off = @intFromPtr(word.ptr) - @intFromPtr(text.ptr);
        if (start) |st| {
            if (off + word.len - st > 20) {
                try lines.append(a, text[st..end]);
                start = off;
            }
        } else start = off;
        end = off + word.len;
    }
    if (start) |st| try lines.append(a, text[st..end]);
    return lines.items;
}
fn right(a: A, out: *Out, text: []const u8, width: usize) !void {
    if (text.len < width) try out.appendNTimes(a, ' ', width - text.len);
    try out.appendSlice(a, text);
}
fn left(a: A, out: *Out, text: []const u8, width: usize) !void {
    try out.appendSlice(a, text);
    if (text.len < width) try out.appendNTimes(a, ' ', width - text.len);
}
fn centered(a: A, out: *Out, text: []const u8, width: usize) !void {
    if (text.len < width) try out.appendNTimes(a, ' ', (width - text.len) / 2);
    try out.appendSlice(a, text);
    try out.append(a, '\n');
}
fn count(a: A, n: usize) ![]const u8 {
    return std.fmt.allocPrint(a, "{d}", .{n});
}
/// Confidence-limit columns are 10 wide with one fixed number of decimals per
/// column: the fewest any value of the column needs to fit the width, a minus
/// sign taking one place (SAS 9.4 reference: -9.0191896 next to 3.01918955).
fn limitDecimals(value: f64) usize {
    return 9 - limitDigits(value);
}
/// Integer digits plus the sign; above 9 a limit does not fit (gap).
fn limitDigits(value: f64) usize {
    var digits: usize = 1;
    var x = @abs(value);
    while (x >= 10) : (x /= 10) digits += 1;
    return digits + @as(usize, if (value < 0) 1 else 0);
}
fn levelText(a: A, v: Value) ![]const u8 {
    return std.mem.trim(u8, try proc.cellText(a, v), " ");
}

/// Observation weight: the WEIGHT value or, with REPWEIGHTS and no WEIGHT
/// statement, the average replicate weight (physical p.9931).
fn rowWeight(s: Spec, row: []const Value) f64 {
    if (s.weight) |w| return row[w].num;
    if (s.repweights) |rw| {
        var total: f64 = 0;
        for (rw.cols) |c| total += row[c].num;
        return total / @as(f64, @floatFromInt(rw.cols.len));
    }
    return 1;
}

/// Replicate variance of the weighted mean of `y` over `rows` from the
/// REPWEIGHTS variables: V = sum_r alpha_r (theta_r - theta)^2 with alpha_r
/// = JKCOEFS/REPCOEFS, else (R-1)/R for the jackknife and 1/R for BRR
/// (physical pp.9931-9932, 9955-9958; SAS 9.4 reference runs).
fn replicateVariance(s: Spec, rows: []const []const Value, y: []const f64) f64 {
    const rw = s.repweights.?;
    var sw: f64 = 0;
    var swy: f64 = 0;
    for (rows, y) |row, v| {
        const w = rowWeight(s, row);
        sw += w;
        swy += w * v;
    }
    const theta = swy / sw;
    const r_count: f64 = @floatFromInt(rw.cols.len);
    var total: f64 = 0;
    for (rw.cols, 0..) |c, r| {
        var wr: f64 = 0;
        var wry: f64 = 0;
        for (rows, y) |row, v| {
            wr += row[c].num;
            wry += row[c].num * v;
        }
        const alpha = if (rw.coefs) |cf| (if (cf.len == 1) cf[0] else cf[r]) else if (s.varmethod == .brr) 1 / r_count else (r_count - 1) / r_count;
        total += alpha * (wry / wr - theta) * (wry / wr - theta);
    }
    return total;
}

/// The format of a variable: the FORMAT statement's over the attached one.
fn effectiveFormat(s: Spec, c: usize) ?[]const u8 {
    const info = s.input.ds.columns.items[c];
    var spec: ?[]const u8 = info.format;
    for (s.formats) |f| if (eq(f.name, info.name)) {
        spec = if (f.spec.len == 0) null else f.spec;
    };
    return spec;
}

/// Only width-less user VALUE formats are verified for levels (SAS 9.4
/// reference runs; the same rule as PROC SURVEYREG).
fn checkLevelFormat(cx: proc.ProcCtx, s: Spec, c: usize) diag.Error!?[]const u8 {
    const spec = effectiveFormat(s, c) orelse return null;
    const info = s.input.ds.columns.items[c];
    const ps = format.parseSpec(spec);
    var user = false;
    for (format.userFormats()) |uf| if (eq(uf.name, ps.name) and uf.is_char == ps.is_char and !uf.is_picture) {
        user = true;
    };
    if (!user or ps.w > 0) return gap(cx, 0, "variable {s} with format {s} is not implemented (only width-less VALUE formats are verified)", .{ info.name, spec });
    if ((info.type != .num) != ps.is_char) return cx.diags.fail(error.ParseError, 0, "PROC SURVEYMEANS: format {s} does not match the type of variable {s}", .{ spec, info.name });
    return spec;
}

/// Rows whose formatted STRATA / CLUSTER values replace the internal ones
/// (physical p.9933: formatted values determine the levels; missing values
/// stay missing).
fn codeDesignRows(cx: proc.ProcCtx, s: Spec, rows: []const []const Value) diag.Error![]const []const Value {
    const a = cx.arena;
    var any = false;
    for ([_][]const usize{ s.strata, s.clusters }) |list| for (list) |c| {
        if (try checkLevelFormat(cx, s, c) != null) any = true;
    };
    if (!any) return rows;
    if (s.rate_data != null or s.population == .total_data) return gap(cx, 0, "RATE= or TOTAL= data set with formatted STRATA or CLUSTER variables is not implemented", .{});
    // Each formatted value is replaced by the lowest internal value sharing
    // its text: levels group by formatted value and sort by internal value
    // (SAS 9.4 reference run: `1-2='low' 3-high='high'` lists low, high).
    const out = try a.alloc([]const Value, rows.len);
    for (rows, out) |row, *o| o.* = try a.dupe(Value, row);
    for ([_][]const usize{ s.strata, s.clusters }) |list| for (list) |c| {
        const spec = effectiveFormat(s, c) orelse continue;
        const texts = try a.alloc([]const u8, rows.len);
        for (rows, texts) |row, *t| t.* = if (isMissing(row[c])) "" else std.mem.trim(u8, try format.apply(a, row[c], spec), " ");
        for (rows, 0..) |row, k| {
            if (isMissing(row[c])) continue;
            var low = row[c];
            for (rows, texts) |other, t| {
                if (!isMissing(other[c]) and std.mem.eql(u8, t, texts[k]) and proc.cmpValue(other[c], low) == .lt) low = other[c];
            }
            @constCast(out[k])[c] = low;
        }
    };
    return out;
}

/// Per-stratum `_RATE_` of a RATE= data set, as proportions (values above 1
/// are percentages, SAS 9.4 reference run). Without STRATA a one-observation
/// data set applies to the whole sample.
fn rateValues(cx: proc.ProcCtx, s: Spec, rd: *Dataset, reps: []const usize, rows: []const []const Value, n_strata: usize) diag.Error![]f64 {
    const a = cx.arena;
    const ds = s.input.ds;
    const col = rd.indexOf("_rate_") orelse return cx.diags.fail(error.ParseError, 0, "PROC SURVEYMEANS: the RATE= data set {s} has no _RATE_ variable", .{rd.name});
    if (rd.columns.items[col].type != .num) return cx.diags.fail(error.ParseError, 0, "PROC SURVEYMEANS: _RATE_ must be numeric", .{});
    const out = try a.alloc(f64, n_strata);
    if (s.strata.len == 0) {
        if (rd.rows.items.len != 1) return gap(cx, 0, "RATE= data set with several observations and no STRATA statement is not verified", .{});
        out[0] = rd.rows.items[0][col].num;
    } else {
        const match = try a.alloc(usize, s.strata.len);
        for (s.strata, match) |c, *m| {
            const nm = ds.columns.items[c].name;
            m.* = rd.indexOf(nm) orelse return cx.diags.fail(error.ParseError, 0, "PROC SURVEYMEANS: the RATE= data set {s} has no stratum variable {s}", .{ rd.name, nm });
            if (rd.columns.items[m.*].type != ds.columns.items[c].type) return cx.diags.fail(error.ParseError, 0, "PROC SURVEYMEANS: stratum variable {s} has different types in the RATE= data set", .{nm});
        }
        for (reps, out) |row_ix, *slot| {
            var found: ?f64 = null;
            for (rd.rows.items) |trow| {
                var same = true;
                for (s.strata, match) |c, m| same = same and sameValue(rows[row_ix][c], trow[m]);
                if (same) {
                    found = trow[col].num;
                    break;
                }
            }
            slot.* = found orelse return cx.diags.fail(error.ParseError, 0, "PROC SURVEYMEANS: the RATE= data set {s} has no rate for a stratum of the input data", .{rd.name});
        }
    }
    for (out) |*r| {
        if (std.math.isNan(r.*) or r.* < 0 or r.* > 100) return cx.diags.fail(error.ParseError, 0, "PROC SURVEYMEANS: _RATE_ values must be nonnegative proportions or percentages", .{});
        if (r.* == 0 or r.* == 1) return gap(cx, 0, "a sampling rate of 0 or 1 (100%) is not verified", .{});
        if (r.* > 1) r.* /= 100;
    }
    return out;
}

/// Sampling rate display, SAS 9.4 reference runs (TOTAL= and RATE=): two
/// decimals below 10% (6.00%), one from 10% (15.0%).
fn rateText(a: A, rate: f64) ![]const u8 {
    const pct = 100 * rate;
    return if (pct < 10) std.fmt.allocPrint(a, "{d:.2}%", .{pct}) else std.fmt.allocPrint(a, "{d:.1}%", .{pct});
}

/// SAS listing member name: upper case without the WORK library.
fn memberName(a: A, name: []const u8) ![]const u8 {
    const bare = if (std.ascii.startsWithIgnoreCase(name, "work.")) name[5..] else name;
    return std.ascii.allocUpperString(a, bare);
}

/// One BY group (or the whole input): design, estimates, listing, ODS.
const Built = struct {
    d: design.Design,
    /// One representative row (index into `rows`) per stratum, ascending.
    stratum_rep: []const usize,
    /// Observations and sampling units per stratum.
    obs: []const usize,
    units: []const usize,
    totals: ?[]const f64,
    rates: ?[]const f64,
};

/// Strata, sampling units, weights and the finite population correction of
/// `rows` (already selected).
/// The design of an analysis variable's nonmissing subset keeps the sampling
/// rates of the whole sample's strata (SAS 9.4 reference run: TOTAL=50 with
/// a missing analysis value uses f_h = n_h / N_h of all observations).
const Parent = struct { rows: []const []const Value, built: Built };

fn build(cx: proc.ProcCtx, s: Spec, rows: []const []const Value, parent: ?Parent) diag.Error!Built {
    const a = cx.arena;
    const ds = s.input.ds;
    const n = rows.len;
    const sel = Selected{ .rows = rows, .read = rows.len };
    // Strata ascending by unformatted value; sampling units inside strata.
    const order = try a.alloc(usize, n);
    for (order, 0..) |*o, k| o.* = k;
    const keys: KeyOrder = .{ .rows = sel.rows, .strata = s.strata, .clusters = s.clusters };
    std.mem.sort(usize, order, keys, KeyOrder.less);
    const stratum = try a.alloc(usize, n);
    const cluster = try a.alloc(usize, n);
    const weight = try a.alloc(f64, n);
    var stratum_rep: std.ArrayList(usize) = .empty;
    var n_clusters: usize = 0;
    for (order, 0..) |row_ix, k| {
        const new_stratum = k == 0 or keys.compare(order[k - 1], row_ix, false) != .eq;
        if (new_stratum) try stratum_rep.append(a, row_ix);
        if (s.clusters.len == 0 or new_stratum or keys.compare(order[k - 1], row_ix, true) != .eq) n_clusters += 1;
        stratum[row_ix] = stratum_rep.items.len - 1;
        cluster[row_ix] = n_clusters - 1;
        weight[row_ix] = rowWeight(s, sel.rows[row_ix]);
    }
    const n_strata = stratum_rep.items.len;
    const units = try a.alloc(usize, n_strata);
    const obs = try a.alloc(usize, n_strata);
    @memset(units, 0);
    @memset(obs, 0);
    {
        const seen = try a.alloc(bool, n_clusters);
        @memset(seen, false);
        for (stratum, cluster) |h, c| {
            obs[h] += 1;
            if (!seen[c]) {
                seen[c] = true;
                units[h] += 1;
            }
        }
    }

    // Finite population correction, physical p.9916: f_h = n_h / N_h.
    var totals: ?[]f64 = null;
    var rates: ?[]f64 = null;
    if (parent) |p| {
        if (p.built.rates) |prates| {
            rates = try a.alloc(f64, n_strata);
            if (p.built.totals != null) totals = try a.alloc(f64, n_strata);
            for (stratum_rep.items, 0..) |row_ix, h| {
                const ph = for (p.built.stratum_rep, 0..) |prow, k| {
                    var same = true;
                    for (s.strata) |c| same = same and sameValue(sel.rows[row_ix][c], p.rows[prow][c]);
                    if (same) break k;
                } else unreachable;
                rates.?[h] = prates[ph];
                if (totals) |list| list[h] = p.built.totals.?[ph];
            }
        }
        const d: design.Design = .{ .stratum = stratum, .cluster = cluster, .weight = weight, .n_strata = n_strata, .n_clusters = n_clusters, .rate = rates };
        return .{ .d = d, .stratum_rep = stratum_rep.items, .obs = obs, .units = units, .totals = totals, .rates = rates };
    }
    if (s.rate_data) |rd| rates = try rateValues(cx, s, rd, stratum_rep.items, sel.rows, n_strata);
    switch (s.population) {
        .none => {},
        .rate => |r| {
            rates = try a.alloc(f64, n_strata);
            @memset(rates.?, r);
        },
        .total => |x| {
            totals = try a.alloc(f64, n_strata);
            @memset(totals.?, x);
        },
        .total_data => |td| {
            const total_col = td.indexOf("_total_") orelse return cx.diags.fail(error.ParseError, 0, "PROC SURVEYMEANS: TOTAL= data set {s} has no _TOTAL_ variable", .{td.name});
            if (td.columns.items[total_col].type != .num) return cx.diags.fail(error.ParseError, 0, "PROC SURVEYMEANS: _TOTAL_ must be numeric", .{});
            const match = try a.alloc(usize, s.strata.len);
            for (s.strata, match) |c, *m| {
                const nm = ds.columns.items[c].name;
                m.* = td.indexOf(nm) orelse return cx.diags.fail(error.ParseError, 0, "PROC SURVEYMEANS: TOTAL= data set {s} has no stratum variable {s}", .{ td.name, nm });
            }
            totals = try a.alloc(f64, n_strata);
            for (stratum_rep.items, totals.?) |row_ix, *slot| {
                var found: ?f64 = null;
                for (td.rows.items) |trow| {
                    var same = true;
                    for (s.strata, match) |c, m| same = same and sameValue(sel.rows[row_ix][c], trow[m]);
                    if (same) {
                        found = trow[total_col].num;
                        break;
                    }
                }
                slot.* = found orelse return cx.diags.fail(error.ParseError, 0, "PROC SURVEYMEANS: the TOTAL= data set {s} has no total for a stratum of the input data", .{td.name});
            }
        },
    }
    if (totals) |list| {
        rates = try a.alloc(f64, n_strata);
        for (list, units, rates.?) |x, u, *r| {
            const sample: f64 = @floatFromInt(u);
            if (!(x >= sample)) return cx.diags.fail(error.ParseError, 0, "PROC SURVEYMEANS: a population total is missing or less than the number of sampling units", .{});
            r.* = sample / x;
        }
    }
    const d: design.Design = .{ .stratum = stratum, .cluster = cluster, .weight = weight, .n_strata = n_strata, .n_clusters = n_clusters, .rate = rates };
    return .{ .d = d, .stratum_rep = stratum_rep.items, .obs = obs, .units = units, .totals = totals, .rates = rates };
}

fn analyze(cx: proc.ProcCtx, out: *Out, spec: Spec, raw_rows: []const []const Value, rep: ?[]const Value) diag.Error!void {
    const a = cx.arena;
    var s = spec;
    const ds = s.input.ds;
    const rows = try codeDesignRows(cx, s, raw_rows);
    if (s.repweights) |rw| {
        // Physical p.9935: every REPWEIGHTS value must be nonmissing, and
        // nonnegative unless NEGATIVE.
        for (rows) |row| for (rw.cols) |c| {
            if (std.math.isNan(row[c].num)) return cx.diags.fail(error.ParseError, 0, "PROC SURVEYMEANS: REPWEIGHTS variable {s} has missing values", .{ds.columns.items[c].name});
            if (row[c].num < 0 and !rw.negative) return cx.diags.fail(error.ParseError, 0, "PROC SURVEYMEANS: REPWEIGHTS variable {s} has negative values", .{ds.columns.items[c].name});
        };
        if (rw.negative) return gap(cx, 0, "REPWEIGHTS / NEGATIVE is not verified", .{});
        if (rw.coefs != null and s.varmethod == .brr) return gap(cx, 0, "replicate coefficients with VARMETHOD=BRR are not implemented", .{});
        // SAS 9.4: STRATA and CLUSTER are not used with REPWEIGHTS (log
        // WARNING in parse); an observation they would exclude is unverified.
        for (rows) |row| for ([_][]const usize{ s.strata, s.clusters }) |list| for (list) |c| {
            if (isMissing(row[c])) return gap(cx, 0, "REPWEIGHTS with missing STRATA or CLUSTER values is not verified", .{});
        };
        if (s.list) return gap(cx, 0, "STRATA / LIST with REPWEIGHTS is not implemented", .{});
        if (s.population == .total or s.population == .total_data or s.rate_data != null) return gap(cx, 0, "REPWEIGHTS with TOTAL= or a RATE= data set is not verified", .{});
        if (cx.capture) |capture| if (capture.requests.items.len > 0) return gap(cx, 0, "ODS OUTPUT with REPWEIGHTS is not implemented", .{});
        s.strata = &.{};
        s.clusters = &.{};
        s.population = .none;
        if (s.weight == null) for (rows) |row| {
            if (!(rowWeight(s, row) > 0)) return gap(cx, 0, "REPWEIGHTS without WEIGHT and a nonpositive average replicate weight is not verified", .{});
        };
    }
    if (s.nomcar) {
        if (s.missing) return gap(cx, 0, "NOMCAR together with MISSING is not verified", .{});
        if (s.repweights != null or s.varmethod != .taylor) return gap(cx, 0, "NOMCAR with replication variance is not implemented", .{});
    }
    const sel = try select(a, s, rows);
    const excluded = sel.read - sel.rows.len;
    // SAS 9.4 reference runs: with a nonpositive or missing weight the Data
    // Summary shows observations read, used (after every exclusion) and the
    // nonpositive-weight count; otherwise only the used count, so an
    // observation dropped for a missing STRATA or CLUSTER value alone is not
    // shown.
    var nonpositive: usize = 0;
    if (s.weight) |w| for (rows) |row| {
        if (!(row[w].num > 0)) nonpositive += 1;
    };
    std.debug.assert(nonpositive <= excluded);
    if (nonpositive > 0) try cx.diags.note(0, "Due to nonpositive weights, {d} observation(s) were deleted.", .{nonpositive});
    const n = sel.rows.len;
    if (n == 0) {
        // Physical p.9934 / SAS 9.4 log: nothing is analysed or printed.
        try cx.diags.note(0, "No observations.", .{});
        return;
    }
    // SAS 9.4 reference run: without MISSING, Class Level Information gains
    // a Missing column when a categorical variable has missing values.
    var with_missing: usize = 0;
    var categorical_count: usize = 0;
    for (s.vars) |c| {
        const categorical = ds.columns.items[c].type != .num or std.mem.indexOfScalar(usize, s.classes, c) != null;
        if (!categorical) continue;
        categorical_count += 1;
        for (sel.rows) |row| if (isMissing(row[c])) {
            if (s.missing and effectiveFormat(s, c) != null) return gap(cx, 0, "MISSING with a formatted categorical variable ({s}) is not verified", .{ds.columns.items[c].name});
            with_missing += 1;
            break;
        };
    }
    // SAS 9.4 reference run: no Missing column under NOMCAR.
    const missing_column = !s.missing and !s.nomcar and with_missing > 0;
    if (missing_column and with_missing != categorical_count) return gap(cx, 0, "Class Level Information with missing values in only some categorical variables is not verified", .{});
    // SAS 9.4 reference runs: a label of any analysis variable adds a Label
    // column to Statistics and Stratum Information; a label of a categorical
    // one also to Class Level Information.
    var has_label = false;
    for (s.vars) |c| if (labelOf(ds, c)) |text| {
        has_label = true;
        const categorical = ds.columns.items[c].type != .num or std.mem.indexOfScalar(usize, s.classes, c) != null;
        if ((categorical or s.list) and text.len > 20) return gap(cx, 0, "a label wider than 20 characters for a categorical variable or with STRATA / LIST is not verified", .{});
        if (try wrapLabel(a, text) == null) return gap(cx, 0, "a label with a word wider than 20 characters among other words is not verified", .{});
    };
    if (s.list and s.varheader != .name) return gap(cx, 0, "VARHEADER=LABEL or NAMELABEL with STRATA / LIST (stacked Stratum Information headings) is not implemented", .{});
    const full = try build(cx, s, sel.rows, null);
    if (s.weight == null and s.strata.len > 0) if (full.rates) |list| for (list) |r| if (r != list[0]) {
        // SAS 9.4 log text (reference runs with TOTAL= and RATE=).
        try cx.diags.note(0, "You are using unequal sampling rates in a stratified design but did not specify a WEIGHT statement.  Unless you also specify a WEIGHT statement, the analysis will assume equal weights for all observations.", .{});
        break;
    };
    const d = full.d;
    const stratum_rep = full.stratum_rep;
    const obs = full.obs;
    const totals = full.totals;
    const rates = full.rates;
    const n_strata = d.n_strata;
    // Variables whose design has a stratum with a single sampling unit; the
    // kernel omits such a stratum from the variance (SAS 9.4 log NOTE).
    var single: std.ArrayList([]const u8) = .empty;
    const n_clusters = d.n_clusters;
    const stratum = d.stratum;
    const weight = d.weight;

    // Analysis items: one per numeric variable, one per level of a
    // categorical (character or CLASS) variable, levels ascending.
    var items: std.ArrayList(Item) = .empty;
    const ClassInfo = struct { col: usize, levels: []const []const u8, missing: usize };
    var class_info: std.ArrayList(ClassInfo) = .empty;
    var sum_weights: f64 = 0;
    for (weight) |w| sum_weights += w;
    for (s.vars) |c| {
        const categorical = ds.columns.items[c].type != .num or std.mem.indexOfScalar(usize, s.classes, c) != null;
        if (!categorical) {
            // Physical pp.9934-9935: each analysis variable uses only the
            // observations where it is nonmissing (MCAR); strata, units and
            // degrees of freedom are those of that subset.
            var kept: std.ArrayList([]const Value) = .empty;
            for (sel.rows) |row| if (!isMissing(row[c])) try kept.append(a, row);
            if (kept.items.len == 0) {
                // SAS 9.4 reference run: NOSPARSE leaves the variable out.
                if (s.nosparse) continue;
                // SAS 9.4 reference run: N 0 and missing statistics.
                const per = try a.alloc(usize, n_strata);
                @memset(per, 0);
                const nan = std.math.nan(f64);
                try items.append(a, .{ .col = c, .level = null, .n = 0, .stratum_n = per, .est = .{ .mean = nan, .stderr = nan, .sum_weights = 0, .single_unit_stratum = false }, .df = nan, .lower = nan, .upper = nan });
                continue;
            }
            if (s.nomcar) {
                // NOMCAR: the nonmissing observations are a domain of the
                // whole design (zero weight elsewhere); strata, units and df
                // are the whole sample's (SAS 9.4 reference run).
                const dw = try a.alloc(f64, n);
                const dv = try a.alloc(f64, n);
                for (sel.rows, dw, dv, weight) |row, *ww, *vv, w0| {
                    const miss = isMissing(row[c]);
                    ww.* = if (miss) 0 else w0;
                    vv.* = if (miss) 0 else row[c].num;
                }
                var dd = d;
                dd.weight = dw;
                if (d.df() > 0) for (full.units) |u| if (u < 2) {
                    try single.append(a, ds.columns.items[c].name);
                    break;
                };
                const per = try a.alloc(usize, n_strata);
                @memset(per, 0);
                for (sel.rows, stratum) |row, h| {
                    if (!isMissing(row[c])) per[h] += 1;
                }
                try items.append(a, .{ .col = c, .level = null, .n = kept.items.len, .stratum_n = per, .est = try design.taylorMean(a, dd, dv), .df = d.df(), .lower = 0, .upper = 0 });
                continue;
            }
            const own = if (kept.items.len == n) full else try build(cx, s, kept.items, .{ .rows = sel.rows, .built = full });
            const values = try a.alloc(f64, kept.items.len);
            for (kept.items, values) |row, *v| v.* = row[c].num;
            if (s.repweights == null and own.d.df() > 0) for (own.units) |u| if (u < 2) {
                try single.append(a, ds.columns.items[c].name);
                break;
            };
            // Stratum Information counts the nonmissing values per stratum
            // of the whole design (SAS 9.4 reference run).
            const per = try a.alloc(usize, n_strata);
            @memset(per, 0);
            for (sel.rows, stratum) |row, h| {
                if (!isMissing(row[c])) per[h] += 1;
            }
            var est = try design.taylorMean(a, own.d, values);
            var df = own.d.df();
            if (s.repweights) |rw| {
                est.stderr = @sqrt(replicateVariance(s, kept.items, values));
                df = rw.df orelse @floatFromInt(rw.cols.len);
            }
            try items.append(a, .{ .col = c, .level = null, .n = kept.items.len, .stratum_n = per, .est = est, .df = df, .lower = 0, .upper = 0 });
            continue;
        }
        // Levels: formatted texts (width-less VALUE formats) or values,
        // ordered by their lowest internal value (SAS 9.4 reference run:
        // `1='one' 2='two' other='many'` lists one two many). Without
        // MISSING the variable's missing values are left out (MCAR, its
        // own nonmissing design, as for numeric variables).
        const fmt = try checkLevelFormat(cx, s, c);
        var kept: std.ArrayList([]const Value) = .empty;
        var kept_stratum: std.ArrayList(usize) = .empty;
        for (sel.rows, stratum) |row, h| if (s.missing or !isMissing(row[c])) {
            try kept.append(a, row);
            try kept_stratum.append(a, h);
        };
        const m = kept.items.len;
        if (m == 0) return gap(cx, 0, "a categorical analysis variable ({s}) without nonmissing values is not implemented", .{ds.columns.items[c].name});
        const own = if (m == n or s.nomcar) full else try build(cx, s, kept.items, .{ .rows = sel.rows, .built = full });
        if (s.repweights == null and own.d.df() > 0) for (own.units) |u| if (u < 2) {
            try single.append(a, ds.columns.items[c].name);
            break;
        };
        const Lv = struct { text: []const u8, low: Value, high: Value, first: usize };
        var levels: std.ArrayList(Lv) = .empty;
        const of_row = try a.alloc(usize, m);
        for (kept.items, of_row) |row, *slot| {
            const v = row[c];
            const text = if (fmt) |f| std.mem.trim(u8, try format.apply(a, v, f), " ") else try levelText(a, v);
            const found = for (levels.items, 0..) |l, li| {
                const same = if (fmt == null) sameValue(l.low, v) else std.mem.eql(u8, l.text, text);
                if (same) break li;
            } else null;
            if (found) |li| {
                const l = &levels.items[li];
                if (proc.cmpValue(v, l.low) == .lt) l.low = v;
                if (proc.cmpValue(v, l.high) == .gt) l.high = v;
                slot.* = li;
            } else {
                slot.* = levels.items.len;
                try levels.append(a, .{ .text = text, .low = v, .high = v, .first = levels.items.len });
            }
        }
        const perm = try a.alloc(usize, levels.items.len);
        for (perm, 0..) |*q, k| q.* = k;
        // SAS 9.4 reference runs: FORMATTED sorts formatted texts
        // (many one two; unformatted numbers by value), DATA keeps first
        // appearance (3 2 1, b a c), INTERNAL the lowest internal value.
        const ByOrder = struct {
            ls: []const Lv,
            how: @TypeOf(s.order),
            by_text: bool,
            fn less(self: @This(), x: usize, z: usize) bool {
                return switch (self.how) {
                    .internal => proc.cmpValue(self.ls[x].low, self.ls[z].low) == .lt,
                    .data => self.ls[x].first < self.ls[z].first,
                    .formatted => if (self.by_text) std.mem.order(u8, self.ls[x].text, self.ls[z].text) == .lt else proc.cmpValue(self.ls[x].low, self.ls[z].low) == .lt,
                };
            }
        };
        if (s.order != .internal) {
            if (s.missing) return gap(cx, 0, "ORDER=DATA or ORDER=FORMATTED with MISSING levels is not verified", .{});
            if (s.list) return gap(cx, 0, "ORDER=DATA or ORDER=FORMATTED with STRATA / LIST is not verified", .{});
            if (s.by_cols.len > 0 and s.order == .data) return gap(cx, 0, "ORDER=DATA with BY groups is not verified", .{});
        }
        std.mem.sort(usize, perm, ByOrder{ .ls = levels.items, .how = s.order, .by_text = fmt != null or ds.columns.items[c].type != .num }, ByOrder.less);
        if (s.order == .internal) for (perm[0 .. perm.len -| 1], perm[@min(1, perm.len)..]) |p, q| {
            if (proc.cmpValue(levels.items[p].high, levels.items[q].low) != .lt) return gap(cx, 0, "a format whose levels interleave internal values ({s}) is not verified", .{ds.columns.items[c].name});
        };
        var names: std.ArrayList([]const u8) = .empty;
        const yk = try a.alloc(f64, m);
        for (perm) |li| {
            @memset(yk, 0);
            const per = try a.alloc(usize, n_strata);
            @memset(per, 0);
            var count_level: usize = 0;
            for (of_row, yk, kept_stratum.items) |lv, *v, h| if (lv == li) {
                v.* = 1;
                per[h] += 1;
                count_level += 1;
            };
            const text = levels.items[li].text;
            try names.append(a, text);
            var est = if (s.nomcar and m != n) blk: {
                // NOMCAR domain over the whole design (SAS 9.4 reference run).
                const dw = try a.alloc(f64, n);
                const dv = try a.alloc(f64, n);
                @memset(dw, 0);
                @memset(dv, 0);
                var kk: usize = 0;
                for (sel.rows, 0..) |row, k| if (!isMissing(row[c])) {
                    dw[k] = weight[k];
                    dv[k] = yk[kk];
                    kk += 1;
                };
                var dd = d;
                dd.weight = dw;
                break :blk try design.taylorMean(a, dd, dv);
            } else try design.taylorMean(a, own.d, yk);
            var df = own.d.df();
            if (s.repweights) |rw| {
                est.stderr = @sqrt(replicateVariance(s, kept.items, yk));
                df = rw.df orelse @floatFromInt(rw.cols.len);
            }
            try items.append(a, .{ .col = c, .level = text, .n = count_level, .stratum_n = per, .est = est, .df = df, .lower = 0, .upper = 0 });
        }
        var missing_count: usize = 0;
        for (sel.rows) |row| {
            if (isMissing(row[c])) missing_count += 1;
        }
        try class_info.append(a, .{ .col = c, .levels = names.items, .missing = if (s.missing) 0 else missing_count });
    }
    // Replication variance (STAT-COMMON-016): the shared JK / BRR kernels of
    // survey_design.zig. ponytail: verified for numeric analysis variables
    // without missing values, CLASS levels, population information, STRATA
    // LIST or ODS capture; each of those stays a gap.
    var replicate_count: usize = 0;
    if (s.varmethod != .taylor and s.repweights == null) {
        const method = if (s.varmethod == .jk) "JK" else "BRR";
        if (class_info.items.len > 0) return gap(cx, 0, "VARMETHOD={s} with categorical analysis variables is not implemented", .{method});
        for (items.items) |it| if (it.n != n) return gap(cx, 0, "VARMETHOD={s} with missing analysis values is not implemented", .{method});
        if (s.population != .none) return gap(cx, 0, "VARMETHOD={s} with TOTAL= or RATE= is not implemented", .{method});
        if (s.list) return gap(cx, 0, "VARMETHOD={s} with STRATA / LIST is not implemented", .{method});
        if (cx.capture) |capture| if (capture.requests.items.len > 0) return gap(cx, 0, "ODS OUTPUT with VARMETHOD={s} is not implemented", .{method});
        const reps = switch (s.varmethod) {
            .jk => design.jackknife(a, d) catch |e| switch (e) {
                error.SinglePsuStratum => return gap(cx, 0, "VARMETHOD=JK with a single-PSU stratum is not implemented", .{}),
                error.OutOfMemory => return error.OutOfMemory,
            },
            .brr => design.brr(a, d) catch |e| switch (e) {
                error.NotTwoPsusPerStratum => return gap(cx, 0, "VARMETHOD=BRR for strata without exactly two PSUs is not implemented", .{}),
                error.UnverifiedHadamardOrder => return gap(cx, 0, "VARMETHOD=BRR with more than three strata is not implemented", .{}),
                error.OutOfMemory => return error.OutOfMemory,
            },
            .taylor => unreachable,
        };
        replicate_count = reps.count;
        const values = try a.alloc(f64, n);
        for (items.items) |*it| {
            for (sel.rows, values) |row, *v| v.* = row[it.col].num;
            it.est.stderr = @sqrt(design.replicateMeanVariance(reps, d.weight, values));
            // Degrees of freedom: PSUs minus strata for JK, strata for BRR
            // (SAS 9.4 reference confidence limits).
            it.df = if (s.varmethod == .brr) @floatFromInt(d.n_strata) else d.df();
        }
    }
    if (single.items.len > 0) {
        // SAS 9.4 log: the variables are joined with ", ".
        const names = try std.mem.join(a, ", ", single.items);
        try cx.diags.note(0, "Only one {s} in a stratum for variable(s) {s}. The estimate of variance for {s} will omit this stratum.", .{ if (s.clusters.len > 0) "cluster" else "observation", names, names });
    }
    if (items.items.len == 0) return gap(cx, 0, "NOSPARSE with every analysis variable suppressed is not verified", .{});
    var lower_dec: usize = 8;
    var upper_dec: usize = 8;
    var lower_zero = true;
    var upper_zero = true;
    for (items.items) |*it| {
        if (it.n == 0) continue;
        if (!(it.df > 0)) {
            // SAS 9.4 reference run (one cluster): no variance, missing
            // standard error and limits.
            it.est.stderr = std.math.nan(f64);
            it.lower = std.math.nan(f64);
            it.upper = std.math.nan(f64);
            continue;
        }
        const tq = tQuantile(1 - s.alpha / 2, it.df);
        it.lower = it.est.mean - tq * it.est.stderr;
        it.upper = it.est.mean + tq * it.est.stderr;
        if (!std.math.isFinite(it.lower) or !std.math.isFinite(it.upper)) return gap(cx, 0, "non-finite estimates are not verified", .{});
        // Mean / Std Error use dText (D12.3); limits the column rule below
        // (SAS 9.4 reference runs down to -3726933.4 and up to 372693339).
        if (try dText(a, it.est.mean) == null or try dText(a, it.est.stderr) == null or limitDigits(it.lower) > 9 or limitDigits(it.upper) > 9) return gap(cx, 0, "display of estimates of this magnitude is not verified", .{});
        // SAS 9.4 reference runs: proportion limits are truncated to [0, 1].
        if (it.level != null) {
            if (it.lower < 0) {
                it.lower = 0;
            }
            if (it.upper > 1) {
                it.upper = 1;
            }
        }
        if (it.lower != 0) lower_zero = false;
        if (it.upper != 0) upper_zero = false;
        lower_dec = @min(lower_dec, limitDecimals(it.lower));
        upper_dec = @min(upper_dec, limitDecimals(it.upper));
    }
    // A limit column whose values are all exactly 0 prints a bare 0 (SAS
    // 9.4 reference runs with truncated proportion limits).
    if (lower_zero) lower_dec = 0;
    if (upper_zero) upper_dec = 0;
    if (cx.capture) |capture| if (capture.wants("Statistics")) {
        // The data set keeps 12.6 here; a D12.3 cell that differs from it
        // would print differently (format.zig D12.3 defect, reported).
        for (items.items) |it| for ([_]f64{ it.est.mean, it.est.stderr }) |x| {
            if (!std.mem.eql(u8, (try dText(a, x)).?, try fixed(a, x, 6))) return gap(cx, 0, "ODS OUTPUT of a mean or standard error of 1e4 or more or below 0.001 is not verified", .{});
        };
    };
    // SAS 9.4 reference run (stat_surveymeans_labels L9): truncated limits
    // keep the column's 10.d format in ODS OUTPUT; an all-zero column is
    // not verified there.
    if (lower_zero or upper_zero) if (cx.capture) |capture| if (capture.wants("Statistics")) return gap(cx, 0, "ODS OUTPUT of an all-zero confidence-limit column is not verified", .{});
    const percent = 100 * (1 - s.alpha);
    // Headings: the percentage rounded to one decimal (SAS 9.4: ALPHA=0.123
    // gives 87.7%).
    if (!s.show_n or !s.show_clm) if (cx.capture) |capture| if (capture.wants("Statistics")) return gap(cx, 0, "ODS OUTPUT of a Statistics table without NOBS is not implemented", .{});
    if (s.nocollapse) for (items.items) |it| if (it.df > 0) for (full.units) |u| if (u < 2) return gap(cx, 0, "STRATA / NOCOLLAPSE with a single-unit stratum is not verified", .{});
    if (s.list) {
        const simple = s.strata.len == 1 and ds.columns.items[s.strata[0]].type == .num and effectiveFormat(s, s.strata[0]) == null;
        if (!simple) {
            // SAS 9.4 reference runs: several, character and formatted
            // STRATA variables, verified without TOTAL=/RATE=/CLUSTER.
            if (rates != null or s.clusters.len > 0) return gap(cx, 0, "STRATA / LIST with several, character or formatted STRATA variables and TOTAL=, RATE= or CLUSTER is not implemented", .{});
            for (s.strata) |c| for (sel.rows) |row| if (isMissing(row[c])) return gap(cx, 0, "STRATA / LIST with missing STRATA values is not verified", .{});
        }
        // SAS 9.4 reference run: a Clus column after N, shown for one
        // analysis item; several items and CLUSTER with TOTAL=/RATE= are
        // unverified.
        if (s.clusters.len > 0 and (items.items.len != 1 or rates != null)) return gap(cx, 0, "STRATA / LIST with CLUSTER and several analysis items or TOTAL=/RATE= is not implemented", .{});
        if (totals) |list| for (list) |x| if (x != @round(x)) return gap(cx, 0, "display of a fractional population total is not verified", .{});
    }

    var vw: usize = 8;
    // SAS 9.4 reference runs: numeric items are listed before categorical
    // ones (VAR g k y lists y first), each group in VAR order.
    {
        var sorted: std.ArrayList(Item) = .empty;
        for (items.items) |it| if (it.level == null) try sorted.append(a, it);
        for (items.items) |it| if (it.level != null) try sorted.append(a, it);
        items = sorted;
    }
    // Level column width, SAS 9.4 reference runs: at least 5; a formatted
    // variable contributes its longest formatted level, an unformatted
    // character variable its length ($8 -> 8), an unformatted numeric one
    // its longest level, or 12 (BEST12.) when a character variable is
    // also categorical. ponytail: a VALUE format's width is taken from the
    // levels present, not from its longest label.
    var lw: usize = 5;
    var any_char = false;
    for (class_info.items) |ci| {
        if (ds.columns.items[ci.col].type != .num) any_char = true;
    }
    for (items.items) |it| vw = @max(vw, ds.columns.items[it.col].name.len);
    for (class_info.items) |ci| {
        const info = ds.columns.items[ci.col];
        var longest: usize = 0;
        for (ci.levels) |text| longest = @max(longest, text.len);
        const w = if (effectiveFormat(s, ci.col) != null) longest else if (info.type != .num) (info.len orelse longest) else if (any_char) @max(longest, 12) else longest;
        lw = @max(lw, w);
    }
    const has_level = class_info.items.len > 0;
    // SAS 9.4 reference run: a labelled step with a numeric CLASS variable
    // printed a 12-wide Level column where the unlabelled rule gives 5; the
    // rule is not settled.
    if (has_label and !any_char) for (class_info.items) |ci| if (effectiveFormat(s, ci.col) == null) return gap(cx, 0, "labels with an unformatted numeric CLASS variable (Level column width) are not verified", .{});

    var body: Out = .empty;
    // The label column widens to the longest label (SAS 9.4 reference run
    // with nonpositive weights).
    const label_w: usize = if (nonpositive > 0) 38 else 22;
    try body.appendSlice(a, "\nThe SURVEYMEANS Procedure\n\n");
    try centered(a, &body, "Data Summary", label_w + 14);
    try body.append(a, '\n');
    if (s.strata.len > 0) {
        try left(a, &body, "Number of Strata", label_w);
        try right(a, &body, try count(a, n_strata), 14);
        try body.append(a, '\n');
    }
    if (s.clusters.len > 0) {
        try left(a, &body, "Number of Clusters", label_w);
        try right(a, &body, try count(a, n_clusters), 14);
        try body.append(a, '\n');
    }
    try left(a, &body, "Number of Observations", label_w);
    try right(a, &body, try count(a, if (nonpositive > 0) sel.read else n), 14);
    try body.append(a, '\n');
    if (nonpositive > 0) {
        try left(a, &body, "Number of Observations Used", label_w);
        try right(a, &body, try count(a, n), 14);
        try body.append(a, '\n');
        try left(a, &body, "Number of Obs with Nonpositive Weights", label_w);
        try right(a, &body, try count(a, nonpositive), 14);
        try body.append(a, '\n');
    }
    if (s.weight != null or s.repweights != null) {
        try left(a, &body, "Sum of Weights", label_w);
        try right(a, &body, std.mem.trim(u8, try format.apply(a, .{ .num = sum_weights }, "BEST12."), " "), 14);
        try body.append(a, '\n');
    }
    if (has_level) {
        var widest: usize = 0;
        var cw: usize = 8;
        for (class_info.items) |ci| {
            var len: usize = 0;
            for (ci.levels) |text| len += text.len + 1;
            widest = @max(widest, len + 1);
            cw = @max(cw, ds.columns.items[ci.col].name.len);
        }
        try body.appendSlice(a, "\n\n");
        const miss_w: usize = if (missing_column) 12 else 0;
        var class_label = false;
        for (class_info.items) |ci| if (labelOf(ds, ci.col) != null) {
            class_label = true;
        };
        if (class_label and missing_column) return gap(cx, 0, "Class Level Information with both Label and Missing columns is not verified", .{});
        const label_cw: usize = if (class_label) 24 else 0;
        try centered(a, &body, "Class Level Information", cw + 16 + widest + miss_w + label_cw);
        try body.appendSlice(a, " \n");
        try left(a, &body, "Variable", cw);
        if (class_label) try body.appendSlice(a, "    Label               ");
        try body.appendSlice(a, if (missing_column) "      Levels     Missing    Values\n\n" else "      Levels    Values\n\n");
        for (class_info.items) |ci| {
            try left(a, &body, ds.columns.items[ci.col].name, cw);
            if (class_label) {
                try body.appendSlice(a, "    ");
                try left(a, &body, labelOf(ds, ci.col) orelse "", 20);
            }
            try right(a, &body, try count(a, ci.levels.len), 12);
            if (missing_column) try right(a, &body, try count(a, ci.missing), 12);
            try body.appendSlice(a, "   ");
            for (ci.levels) |text| try body.print(a, " {s}", .{text});
            try body.appendSlice(a, "  \n");
        }
    }
    if (s.list) {
        // Stratum variable columns start at column 12, 4 apart; unformatted
        // numeric values are right-aligned in 8, character values left in
        // their length, formatted values left in their widest text (SAS 9.4
        // reference runs; ponytail: the levels present, not the format's
        // longest label).
        const sw = try a.alloc(usize, s.strata.len);
        const stexts = try a.alloc([]const []const u8, s.strata.len);
        for (s.strata, sw, stexts) |c, *w, *tx| {
            const info = ds.columns.items[c];
            const fmt = effectiveFormat(s, c);
            tx.* = try a.alloc([]const u8, stratum_rep.len);
            var longest: usize = 0;
            for (stratum_rep, @constCast(tx.*)) |row_ix, *t| {
                const v = sel.rows[row_ix][c];
                t.* = if (fmt) |f| std.mem.trim(u8, try format.apply(a, v, f), " ") else try levelText(a, v);
                longest = @max(longest, t.len);
            }
            w.* = if (fmt != null) longest else if (info.type != .num) (info.len orelse longest) else 8;
            if (info.name.len > w.*) return gap(cx, 0, "STRATA / LIST with a STRATA name wider than its column is not verified", .{});
        }
        var var_end: usize = 12;
        for (sw, 0..) |w, k| var_end += w + @as(usize, if (k > 0) 4 else 0);
        const item_width = vw + (if (has_level) 4 + lw else 0) + (if (has_label) @as(usize, 24) else 0) + 12;
        // Without TOTAL= the Pop. Total and Rate columns are absent (SAS 9.4
        // reference run).
        // With RATE= only the Samp Rate column (SAS 9.4 reference run).
        const lead: usize = var_end + @as(usize, if (totals != null) 27 else if (rates != null) 11 else 0) + 12;
        const clus_w: usize = if (s.clusters.len > 0) 10 else 0;
        const width = lead + 4 + item_width + clus_w;
        try body.appendSlice(a, "\n\n");
        try centered(a, &body, "Stratum Information", width);
        try body.appendSlice(a, if (totals != null) " \nStratum                         Pop.       Samp\n Index" else if (rates != null) " \nStratum                    Samp\n Index" else " \nStratum\n Index");
        try body.appendNTimes(a, ' ', 6);
        for (s.strata, sw, 0..) |c, w, k| {
            if (k > 0) try body.appendNTimes(a, ' ', 4);
            const info = ds.columns.items[c];
            if (info.type == .num and effectiveFormat(s, c) == null) try right(a, &body, info.name, w) else try left(a, &body, info.name, w);
        }
        try body.appendSlice(a, if (totals != null) "           Total       Rate       N Obs    " else if (rates != null) "       Rate       N Obs    " else "       N Obs    ");
        try left(a, &body, "Variable", vw);
        if (has_level) {
            try body.appendSlice(a, "    ");
            try left(a, &body, "Level", lw);
        }
        if (has_label) try left(a, &body, "    Label", 24);
        try right(a, &body, "N", 12);
        if (clus_w > 0) try right(a, &body, "Clus", clus_w);
        try body.append(a, '\n');
        try body.appendNTimes(a, '-', width);
        try body.append(a, '\n');
        for (0..stratum_rep.len) |h| {
            var previous: ?usize = null;
            for (items.items, 0..) |it, k| {
                if (k == 0) {
                    try right(a, &body, try count(a, h + 1), 4);
                    try body.appendNTimes(a, ' ', 8);
                    for (s.strata, sw, stexts, 0..) |c, w, tx, sk| {
                        if (sk > 0) try body.appendNTimes(a, ' ', 4);
                        if (ds.columns.items[c].type == .num and effectiveFormat(s, c) == null) try right(a, &body, tx[h], w) else try left(a, &body, tx[h], w);
                    }
                    if (totals) |list| {
                        try right(a, &body, try fixed(a, list[h], 0), 16);
                        try right(a, &body, try rateText(a, rates.?[h]), 11);
                    } else if (rates) |list| {
                        try right(a, &body, try rateText(a, list[h]), 11);
                    }
                    try right(a, &body, try count(a, obs[h]), 12);
                    try body.appendSlice(a, "    ");
                } else try body.appendNTimes(a, ' ', lead + 4);
                const first = previous != it.col;
                try left(a, &body, if (!first) "" else ds.columns.items[it.col].name, vw);
                previous = it.col;
                if (has_level) {
                    try body.appendSlice(a, "    ");
                    try left(a, &body, it.level orelse "", lw);
                }
                // SAS 9.4 reference run: the label on the variable's first row.
                if (has_label) {
                    try body.appendSlice(a, "    ");
                    try left(a, &body, if (first) labelOf(ds, it.col) orelse "" else "", 20);
                }
                try right(a, &body, try count(a, it.stratum_n[h]), 12);
                if (clus_w > 0) try right(a, &body, try count(a, full.units[h]), clus_w);
                try body.append(a, '\n');
            }
        }
        try body.appendNTimes(a, '-', width);
        try body.append(a, '\n');
    }
    if (replicate_count > 0 or s.repweights != null) {
        // SAS 9.4 reference listings (STAT-COMMON-016 replication runs;
        // REPWEIGHTS runs add the input data set's member name and follow
        // Class Level Information).
        try body.appendSlice(a, "\n\n");
        try centered(a, &body, "Variance Estimation", 34);
        try body.append(a, '\n');
        try left(a, &body, "Method", 22);
        try right(a, &body, if (s.varmethod == .brr) "BRR" else "Jackknife", 12);
        try body.append(a, '\n');
        if (s.repweights) |rw| {
            try left(a, &body, "Replicate Weights", 22);
            try right(a, &body, try memberName(a, ds.name), 12);
            try body.append(a, '\n');
            replicate_count = rw.cols.len;
        }
        try left(a, &body, "Number of Replicates", 22);
        try right(a, &body, try count(a, replicate_count), 12);
        try body.append(a, '\n');
    }
    if (s.nomcar) {
        // SAS 9.4 reference runs (also without missing values).
        try body.appendSlice(a, "\n\n");
        try centered(a, &body, "Variance Estimation", 31);
        try body.append(a, '\n');
        try body.appendSlice(a, "Method            Taylor Series\nMissing Values           NOMCAR\n");
    }
    {
        const lead = vw + (if (has_level) 4 + lw else 0) + (if (has_label) @as(usize, 24) else 0);
        const n_w: usize = if (s.show_n) 16 else 0;
        const width = lead + n_w + 16 + 16 + @as(usize, if (s.show_clm) 25 else 0);
        try body.appendSlice(a, "\n\n");
        try centered(a, &body, "Statistics", width);
        try body.appendSlice(a, " \n");
        try right(a, &body, "Std Error", lead + n_w + 32);
        try body.append(a, '\n');
        try left(a, &body, "Variable", vw);
        if (has_level) {
            try body.appendSlice(a, "    ");
            try left(a, &body, "Level", lw);
        }
        if (has_label) try left(a, &body, "    Label", 24);
        if (s.show_n) try right(a, &body, "N", 16);
        try right(a, &body, "Mean", 16);
        try right(a, &body, "of Mean", 16);
        if (s.show_clm) {
            const heading = try std.fmt.allocPrint(a, "{d}% CL for Mean", .{@round(10 * percent) / 10});
            try body.appendNTimes(a, ' ', 4 + (21 - @min(21, heading.len)) / 2);
            try body.appendSlice(a, heading);
        }
        try body.append(a, '\n');
        try body.appendNTimes(a, '-', width);
        try body.append(a, '\n');
        var previous: ?usize = null;
        for (items.items) |it| {
            try left(a, &body, if (previous == it.col) "" else ds.columns.items[it.col].name, vw);
            previous = it.col;
            if (has_level) {
                try body.appendSlice(a, "    ");
                try left(a, &body, it.level orelse "", lw);
            }
            // SAS 9.4 reference runs: the label on every row of the
            // variable; continuation lines of a wrapped label follow the row.
            const label_lines: []const []const u8 = if (labelOf(ds, it.col)) |text| (try wrapLabel(a, text)).? else &.{""};
            if (has_label) {
                try body.appendSlice(a, "    ");
                try left(a, &body, label_lines[0], 20);
            }
            if (s.show_n) try right(a, &body, try count(a, it.n), 16);
            try right(a, &body, (try dText(a, it.est.mean)).?, 16);
            try right(a, &body, (try dText(a, it.est.stderr)).?, 16);
            if (s.show_clm) {
                try body.appendSlice(a, "    ");
                try right(a, &body, try fixed(a, it.lower, lower_dec), 10);
                try body.append(a, ' ');
                try right(a, &body, try fixed(a, it.upper, upper_dec), 10);
            }
            try body.append(a, '\n');
            if (has_label) for (label_lines[1..]) |line| {
                try body.appendNTimes(a, ' ', lead - 20);
                try left(a, &body, line, width - (lead - 20));
                try body.append(a, '\n');
            };
        }
        try body.appendNTimes(a, '-', width);
        try body.append(a, '\n');
    }
    if (rep) |r| try by.appendLine(a, out, ds, r, s.by_cols);
    try out.appendSlice(a, body.items);

    if (cx.capture) |capture| if (capture.wants("Statistics")) {
        var table = try ods_table.Builder.init(a, ds, s.by_cols, rep);
        try table.char("VarName", vw);
        if (has_level) {
            // The reference PROC PRINT of this table breaks the heading into
            // Var / Level, which PRINT does only for a display format
            // narrower than the name: the level column carries $w. of the
            // longest level.
            var longest: usize = 1;
            for (items.items) |it| if (it.level) |text| {
                longest = @max(longest, text.len);
            };
            try table.char("VarLevel", longest);
            table.ds.setFormat("VarLevel", try std.fmt.allocPrint(a, "${d}.", .{longest}));
        }
        if (has_label) {
            // SAS 9.4 reference run: VarLabel, $ of the longest label.
            var longest: usize = 0;
            for (items.items) |it| if (labelOf(ds, it.col)) |text| {
                longest = @max(longest, text.len);
            };
            if (longest < 8) return gap(cx, 0, "ODS OUTPUT of labels shorter than 8 characters is not verified", .{});
            try table.char("VarLabel", longest);
        }
        try table.num("N", "12.");
        try table.num("Mean", "12.6");
        try table.num("StdErr", "12.6");
        try table.num("LowerCLMean", try std.fmt.allocPrint(a, "10.{d}", .{lower_dec}));
        try table.num("UpperCLMean", try std.fmt.allocPrint(a, "10.{d}", .{upper_dec}));
        for (items.items) |it| {
            var cells: std.ArrayList(Value) = .empty;
            try cells.append(a, ods_table.s(ds.columns.items[it.col].name));
            if (has_level) try cells.append(a, ods_table.s(it.level orelse ""));
            if (has_label) try cells.append(a, ods_table.s(labelOf(ds, it.col) orelse ""));
            for ([_]f64{ @floatFromInt(it.n), it.est.mean, it.est.stderr, it.lower, it.upper }) |x| try cells.append(a, ods_table.n(x));
            try table.row(cells.items);
        }
        try capture.publish(a, cx.diags, "Statistics", &table.ds);
    };
}

pub fn run(cx: proc.ProcCtx, out: *Out, t: []const lex.Token) diag.Error!void {
    const s = try parse(cx, t);
    const ds = s.input.ds;
    if (s.by_cols.len == 0) {
        try analyze(cx, out, s, ds.rows.items, null);
        return defaultGraphs(cx, s);
    }
    const groups = try by.checkedSlices(cx.arena, ds, s.by_cols, s.by_desc, s.notsorted, cx.diags);
    // Nothing is printed unless every BY group can be analysed.
    var body: Out = .empty;
    for (groups, 0..) |group, k| {
        if (k > 0) {
            try body.append(cx.arena, '\n');
            if (cx.listing_titles) |titles| try titles.emitTitles(cx.arena, &body);
        }
        try analyze(cx, &body, s, group.rows, group.rep.?);
    }
    try out.appendSlice(cx.arena, body.items);
    try cx.diags.note(0, "The BY statement provides completely separate analyses of the BY groups.  It does not provide a statistically valid subpopulation or domain analysis, where the total number of units in the subpopulation is not known with certainty. If you want a domain analysis, you should include the DOMAIN variables in a DOMAIN statement.", .{});
    try defaultGraphs(cx, s);
}

/// A continuous analysis variable draws SummaryPanel
/// by default (and DomainPlot with DOMAIN); categorical analyses draw none.
fn defaultGraphs(cx: proc.ProcCtx, s: Spec) diag.Error!void {
    if (s.plots_none or !cx.graphsOn()) return;
    for (s.vars) |ci| {
        if (s.input.ds.columns.items[ci].type != .num or std.mem.indexOfScalar(usize, s.classes, ci) != null) continue;
        return proc.missingDefaultGraphNamed(cx, 0, &.{ "SummaryPanel", "DomainPlot" }, "PROC SURVEYMEANS: the default summary plots under ODS GRAPHICS ON are not implemented; use PLOTS=NONE or ODS GRAPHICS OFF", .{});
    }
}

test {
    _ = design;
}

test "STAT-SURVEYMEANS-001 observation selection by WEIGHT, STRATA, CLUSTER and MISSING" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const nan = std.math.nan(f64);
    // Columns: y, weight, stratum (character), cluster.
    const rows = [_][]const Value{
        &.{ .{ .num = 1 }, .{ .num = 2 }, .{ .str = "a" }, .{ .num = 1 } },
        &.{ .{ .num = 2 }, .{ .num = 0 }, .{ .str = "a" }, .{ .num = 1 } }, // zero weight
        &.{ .{ .num = 3 }, .{ .num = -1 }, .{ .str = "a" }, .{ .num = 2 } }, // negative weight
        &.{ .{ .num = 4 }, .{ .num = nan }, .{ .str = "b" }, .{ .num = 2 } }, // missing weight
        &.{ .{ .num = 5 }, .{ .num = 1 }, .{ .str = "  " }, .{ .num = 3 } }, // missing stratum
        &.{ .{ .num = 6 }, .{ .num = 1 }, .{ .str = "b" }, .{ .num = nan } }, // missing cluster
        &.{ .{ .num = nan }, .{ .num = 1 }, .{ .str = "b" }, .{ .num = 4 } }, // missing analysis value stays
    };
    var s: Spec = .{ .input = undefined, .vars = &.{0}, .weight = 1, .strata = &.{2}, .clusters = &.{3} };
    const strict = try select(a, s, &rows);
    try std.testing.expectEqual(@as(usize, 7), strict.read);
    try std.testing.expectEqual(@as(usize, 2), strict.rows.len);
    try std.testing.expectEqual(@as(f64, 1), strict.rows[0][0].num);
    try std.testing.expect(std.math.isNan(strict.rows[1][0].num));
    // MISSING keeps missing STRATA and CLUSTER levels, never a bad weight.
    s.missing = true;
    try std.testing.expectEqual(@as(usize, 4), (try select(a, s, &rows)).rows.len);
    // Without WEIGHT, STRATA and CLUSTER every observation is used.
    try std.testing.expectEqual(@as(usize, 7), (try select(a, .{ .input = undefined }, &rows)).rows.len);
}

test "STAT-SURVEYMEANS-001 confidence-limit columns fill ten characters" {
    try std.testing.expectEqual(@as(usize, 8), limitDecimals(7.04054539));
    try std.testing.expectEqual(@as(usize, 7), limitDecimals(10.4594546));
    try std.testing.expectEqual(@as(usize, 8), limitDecimals(0.7343101));
    // SAS 9.4 reference: -9.0191896 and 3.01918955 in one row.
    try std.testing.expectEqual(@as(usize, 7), limitDecimals(-9.01918955));
    try std.testing.expectEqual(@as(usize, 8), limitDecimals(3.01918955));
}

test "STAT-SURVEYMEANS-001 REPWEIGHTS replicate variance by hand" {
    // Columns: y, weight, r1, r2. theta = 2, theta_1 = 1, theta_2 = 3.
    const rows = [_][]const Value{
        &.{ .{ .num = 1 }, .{ .num = 1 }, .{ .num = 2 }, .{ .num = 0 } },
        &.{ .{ .num = 3 }, .{ .num = 1 }, .{ .num = 0 }, .{ .num = 2 } },
    };
    const y = [_]f64{ 1, 3 };
    var s: Spec = .{ .input = undefined, .weight = 1, .repweights = .{ .cols = &.{ 2, 3 } } };
    // Jackknife default alpha (R-1)/R = 1/2: V = (1 + 1) / 2.
    try std.testing.expectApproxEqAbs(@as(f64, 1), replicateVariance(s, &rows, &y), 1e-12);
    s.varmethod = .brr; // alpha 1/R = 1/2
    try std.testing.expectApproxEqAbs(@as(f64, 1), replicateVariance(s, &rows, &y), 1e-12);
    s.varmethod = .jk;
    s.repweights.?.coefs = &.{0.25};
    try std.testing.expectApproxEqAbs(@as(f64, 0.5), replicateVariance(s, &rows, &y), 1e-12);
    s.repweights.?.coefs = &.{ 1, 0 };
    try std.testing.expectApproxEqAbs(@as(f64, 1), replicateVariance(s, &rows, &y), 1e-12);
    // Without WEIGHT the average replicate weight (1, 1) is the weight.
    s.weight = null;
    try std.testing.expectEqual(@as(f64, 1), rowWeight(s, rows[0]));
}

test "STAT-SURVEYMEANS-001 limit columns: all-zero column prints a bare 0" {
    // SAS 9.4: truncated lower limits 0 next to 2.00210484 keep 8 decimals.
    try std.testing.expectEqual(@as(usize, 8), @min(limitDecimals(0), limitDecimals(2.00210484)));
    // SAS 9.4: -59.674232 / -5.554260 (6 decimals), 54157.1612 (4).
    try std.testing.expectEqual(@as(usize, 6), limitDecimals(-59.674232));
    try std.testing.expectEqual(@as(usize, 4), limitDecimals(54157.1612));
    try std.testing.expectEqual(@as(usize, 3), limitDecimals(372693.339));
}

test "STAT-SURVEYMEANS-001 Mean and Std Error cells follow SAS D12.3" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // SAS 9.4 `put(x, d12.3)` and reference listings.
    const cases = [_]struct { f64, []const u8 }{
        .{ 4.5, "4.500000" },          .{ 0.645497, "0.645497" },     .{ 213425.25, "213425" },
        .{ 50045.8, "50046" },         .{ 99999.5, "100000" },        .{ 99999.4, "99999" },
        .{ 2134252.5, "2134253" },     .{ -2134252.5, "-2134253" },   .{ 213425250, "213425250" },
        .{ 9999.5, "9999.500000" },    .{ 1234.5678, "1234.567800" }, .{ 0.000123456, "0.000123" },
        .{ 5.77e-7, "0.000000577" },   .{ 12345.678, "12346" },       .{ 12.3456789, "12.345679" },
    };
    for (cases) |c| try std.testing.expectEqualStrings(c[1], (try dText(a, c[0])).?);
    try std.testing.expect((try dText(a, 1e-12)) == null);
    try std.testing.expect((try dText(a, 1e13)) == null);
}

test "STAT-SURVEYMEANS-001 label cells wrap in 20" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const lines = (try wrapLabel(a, "A very long label for the spending amount variable in dollars")).?;
    try std.testing.expectEqual(@as(usize, 4), lines.len);
    try std.testing.expectEqualStrings("A very long label", lines[0]);
    try std.testing.expectEqualStrings("for the spending", lines[1]);
    try std.testing.expectEqualStrings("amount variable in", lines[2]);
    try std.testing.expectEqualStrings("dollars", lines[3]);
    const cut = (try wrapLabel(a, "Averyveryverylongwordlabelthatexceeds")).?;
    try std.testing.expectEqualStrings("Averyveryverylongwor", cut[0]);
    try std.testing.expectEqualStrings("dlabelthatexceeds", cut[1]);
    try std.testing.expect((try wrapLabel(a, "ab Averyveryverylongwordlabelthatexceeds")) == null);
    try std.testing.expectEqual(@as(usize, 9), limitDigits(-12345678.5));
}
