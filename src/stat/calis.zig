//! PROC CALIS data input, variable roles and the default path analysis
//! listing (STAT-CALIS-001), SAS/STAT 15.4 Chapter 33, physical pp.1488-1532
//! (PROC CALIS statement), 1534 (BY), 1565 (FREQ), 1654-1657 (VAR), 1662
//! (WEIGHT), 1662-1666 (input data sets), 1802-1803 (missing values).
//!
//! Implemented: DATA=, PATH with ONE single-headed `<===` entry
//! `y <=== x1 ... xk` among manifest variables, VAR, FREQ, WEIGHT and BY,
//! listwise deletion of observations with a missing model variable. With
//! the default parameterization that model is saturated (moments ==
//! parameters, df 0), so the maximum likelihood solution is closed form:
//! the exogenous (co)variances are the sample (co)variances, the paths the
//! least-squares coefficients and the error variance the residual variance.
//! Standard errors are the inverse of the normal-theory information matrix
//! (n/2) tr(S^-1 D_i S^-1 D_j), n = N - 1; standardized standard errors are
//! the delta method on the analytic gradient of the standardized values.
//! Every listing layout and constant here was checked against SAS 9.4 /
//! SAS/STAT 15.4 listings of invented probe data (k = 1, 2, 3, long names,
//! FREQ, WEIGHT, BY, VAR, missing values) and the ticket reference case.
//!
//! Also verified (close-out): FREQ+WEIGHT together, FREQ truncation and
//! FREQ < 1 / missing and WEIGHT <= 0 / missing omission with SAS's
//! WARNING counts, empty DATA= (NOTE, rc 0), all records omitted (ERROR),
//! duplicate VAR/FREQ/WEIGHT/PATH (SAS ERROR texts), a later BY replacing
//! an earlier one, and TYPE=COV (N/MEAN/COV) and TYPE=CORR (N/MEAN/STD/CORR)
//! input without record counts.
//!
//! Second close-out (reference runs 2026-11-29): NOBS=, VARDEF=, NOPRINT,
//! COV/CORR (correlation analysis with its Raw Residual Matrix), data set
//! options on DATA=, TYPE=UCOV/UCORR/SSCP/FACTOR input, TYPE= sets without
//! N/MEAN/STD rows or with half-stored matrices, FREQ/WEIGHT (ignored) and
//! BY with TYPE= input, N <= p and not positive definite matrices (two
//! pages, then SAS's ERROR), VAR order of exogenous variables, a BY
//! variable in the model (ERROR), exact zero estimates printed as 0.
//!
//! STAT-CALIS-006 (MODEL statement pp.1605-1607, naming pp.1728-1729,
//! reference runs 2026-11-29): `MODEL i < / LABEL=|NAME= >` in a
//! single-group analysis (titles, Modeling Information rows, the range,
//! several-model and GROUP= ERRORs), PATH parameter names (named, root__,
//! __, shorter lists, the 32-character ERROR, a wider Parameter column).
//!
//! STAT-CALIS-004 (PVAR pp.1641-1643, PCOV pp.1638-1641, reference runs
//! 2026-11-29): free, named or unnamed variances of the model variables
//! and covariances between two exogenous variables of that saturated
//! model (layout(): names, Optimization Start order, table rows, the
//! shorter-list NOTE, the duplicate-PVAR ERROR). Fixed/initial values,
//! latent variables, MEAN and the LINEQS statements COV/STD/VARIANCE stay
//! loud.
//!
//! Everything else (PRINT, the other PROC options owned by later tickets,
//! other model statements, two-headed or right arrows, fixed or initial
//! values and repeated parameter names, non-saturated models, METHOD=FIML
//! missing-pattern analysis) is a D-009 gap.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const lex = @import("../lexer.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Value = @import("../value.zig").Value;
const by = @import("by_groups.zig");
const selection = @import("data_selection.zig");
const logit = @import("logistic_fit.zig");
const groups = @import("calis_groups.zig");
const A = std.mem.Allocator;
const Out = std.ArrayList(u8);
const eq = std.ascii.eqlIgnoreCase;

pub const Spec = struct {
    input: proc.ProcInput,
    data_name: []const u8 = "",
    /// Endogenous variable column.
    y: usize = 0,
    /// Exogenous variables in PATH order.
    xs: []const usize = &.{},
    /// VAR list (simple-statistics order) or null for data order.
    var_list: ?[]const usize = null,
    freq: ?usize = null,
    weight: ?usize = null,
    by_cols: []const usize = &.{},
    by_desc: []const bool = &.{},
    notsorted: bool = false,
    /// DATA= is a TYPE=COV/CORR/UCOV/UCORR/SSCP/FACTOR data set (no raw
    /// records).
    typed: bool = false,
    kind: InputKind = .cov,
    /// NOBS= (p.1505): replaces N in every statistic that uses it.
    nobs: ?f64 = null,
    vardef: Vardef = .df,
    noprint: bool = false,
    /// CORR option: analyse the correlation matrix (p.1495).
    corr: bool = false,
    /// MODEL i (p.1605, STAT-CALIS-006): the model number and its
    /// LABEL=/NAME= label; null without a MODEL statement.
    model: ?u32 = null,
    model_label: ?[]const u8 = null,
    /// Path coefficient parameter names in PATH order (p.1728 rules:
    /// named, `root__` -> root1.., `__` and unnamed -> _Parm1..).
    path_names: []const []const u8 = &.{},
    /// Parameter layout (layout(), STAT-CALIS-004): the name of every
    /// theta index, the Optimization Start (and _Add numbering) order and
    /// the rows of the variance and covariance tables.
    names: []const []const u8 = &.{},
    order: []const usize = &.{},
    var_rows: []const usize = &.{},
    cov_rows: []const CovRow = &.{},
};

/// A covariance table row: theta index and the Var1 / Var2 columns.
pub const CovRow = struct { q: usize, v1: usize, v2: usize };
/// One PVAR variable or PCOV pair: theta index and its parameter name
/// (null: an unnamed free parameter, _ParmN).
const Spec1 = struct { q: usize, name: ?[]const u8, v1: usize = 0, v2: usize = 0 };

/// Input TYPE= forms read as previously computed statistics (p.1650-1652).
pub const InputKind = enum { cov, corr, ucov, ucorr, sscp, factor };
/// VARDEF= (p.1518): DF and WDF keep n = N - 1 in the fit (chi-square,
/// standard errors, ECVI); N and WGT use n = N (reference runs).
pub const Vardef = enum { df, n, wdf, wgt };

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
    return cx.diags.fail(error.ParseError, lineOf(t, i), "PROC CALIS: invalid statement or token {s}", .{if (i < t.len) t[i].text else "<end>"});
}
fn gap(cx: proc.ProcCtx, line: usize, comptime text: []const u8, args: anytype) diag.Error {
    return proc.failGap(cx.diags, line, "PROC CALIS: " ++ text, args);
}
fn upperName(a: A, name: []const u8) ![]const u8 {
    const upper = try std.ascii.allocUpperString(a, name);
    return if (std.mem.indexOfScalar(u8, upper, '.') == null) try std.fmt.allocPrint(a, "WORK.{s}", .{upper}) else upper;
}
fn oneOf(name: []const u8, list: []const []const u8) bool {
    for (list) |v| if (eq(name, v)) return true;
    return false;
}
fn column(cx: proc.ProcCtx, ds: *const Dataset, t: []const lex.Token, i: usize) diag.Error!usize {
    if (!at(t, i, .name)) return invalid(cx, t, i);
    const c = ds.indexOf(t[i].text) orelse return cx.diags.fail(error.ParseError, t[i].line, "Variable {s} not found.", .{t[i].text});
    if (ds.columns.items[c].type != .num) return cx.diags.fail(error.ParseError, t[i].line, "Variable {s} in list does not match type prescribed for this list.", .{t[i].text});
    return c;
}

/// Documented model and option statements owned by later CALIS tickets.
const later_statements = [_][]const u8{ "auxiliary", "aux", "bounds", "cosan", "determ", "stratequations", "effpart", "totaleff", "factor", "fitindex", "group", "lincon", "lineqs", "lismod", "lms", "matrix", "model", "mstruct", "nlincon", "nlinc", "nloptions", "outfiles", "outfile", "parameters", "parms", "partial", "ram", "refmodel", "baseline", "renameparm", "simtests", "simtest", "structeq", "testfunc", "varnames", "vnames", "estimate", "output", "plots" };

pub fn parse(cx: proc.ProcCtx, t: []const lex.Token) diag.Error!Spec {
    var s: Spec = .{ .input = undefined };
    var name: ?[]const u8 = null;
    var qualified: ?usize = null;
    var cov_opt = false;
    var i: usize = 2;
    while (i < t.len and !at(t, i, .semicolon) and !at(t, i, .eof)) {
        if (!at(t, i, .name)) return invalid(cx, t, i);
        const o = t[i].text;
        if (eq(o, "data") and at(t, i + 1, .eq) and at(t, i + 2, .name)) {
            if (name != null) return invalid(cx, t, i);
            name = t[i + 2].text;
            i += 3;
            if (at(t, i, .dot) and at(t, i + 1, .name)) {
                qualified = i - 3;
                name = try std.fmt.allocPrint(cx.arena, "{s}.{s}", .{ name.?, t[i + 1].text });
                i += 2;
            }
            // Data set options are applied by procInputObs below
            // (reference runs: WHERE=/KEEP=, FIRSTOBS=/OBS=/RENAME=).
            if (at(t, i, .lparen)) i = proc.skipParen(t, i);
        } else if (eq(o, "nobs") and at(t, i + 1, .eq)) {
            const neg = at(t, i + 2, .minus);
            const j = i + 2 + @intFromBool(neg);
            if (!at(t, j, .number)) return invalid(cx, t, j);
            const v = std.fmt.parseFloat(f64, t[j].text) catch return invalid(cx, t, j);
            // Reference run: NOBS=-5 -> this ERROR, no listing.
            if (neg and v != 0) return cx.diags.fail(error.ParseError, t[i].line, "The parameter value -{s} is less than the minimum allowed value of 0.", .{t[j].text});
            // NOBS= below 2: one page, then SAS's ERROR (see run).
            s.nobs = v;
            i = j + 1;
        } else if (eq(o, "vardef") and at(t, i + 1, .eq) and at(t, i + 2, .name)) {
            const v = t[i + 2].text;
            s.vardef = if (eq(v, "df")) .df else if (eq(v, "n")) .n else if (eq(v, "wdf")) .wdf else if (eq(v, "weight") or eq(v, "wgt")) .wgt else return invalid(cx, t, i + 2);
            i += 3;
        } else if (oneOf(o, &.{ "noprint", "nop" })) {
            s.noprint = true;
            i += 1;
        } else if (oneOf(o, &.{ "print", "pri" })) {
            // p.1512: PRINT adds KURTOSIS, RESIDUAL, PLATCOV and EFFPART;
            // the reference run shows kurtosis, case-level residual and
            // leverage diagnostics, residual matrices, the elliptic corrected
            // chi-square and effects tables (PRINT also overrides NOPRINT).
            return gap(cx, t[i].line, "the PRINT option is not implemented (its kurtosis, case-level residual, residual-matrix and effects tables belong to STAT-CALIS-016/-022/-023/-026)", .{});
        } else if (oneOf(o, &.{ "cov", "covariance" })) {
            cov_opt = true;
            i += 1;
        } else if (oneOf(o, &.{ "corr", "correlation" })) {
            s.corr = true;
            i += 1;
        } else {
            // ponytail: the other options of Table 33.1 belong to their
            // feature tickets (user decision 2026-11-29): METHOD= to
            // STAT-CALIS-014, optimization to -017, OUT*=/IN*= to -028,
            // print controls to -029; each stays loud until verified there.
            return gap(cx, t[i].line, "PROC CALIS statement option {s} is not implemented (later STAT-CALIS tickets)", .{t[i].text});
        }
    }
    if (!at(t, i, .semicolon)) return invalid(cx, t, i);
    // Reference run: "WARNING: Both the COV and CORR options are specified.
    // The COV option is ignored."
    if (cov_opt and s.corr) try cx.diags.warnStatus(lineOf(t, 0), "Both the COV and CORR options are specified. The COV option is ignored.", .{});
    const raw = (if (name) |n| cx.lib.find(n) else proc.lastDataset(cx.lib)) orelse {
        if (name) |n| {
            const upper = try std.ascii.allocUpperString(cx.arena, n);
            if (std.mem.indexOfScalar(u8, upper, '.') == null) return cx.diags.fail(error.ParseError, lineOf(t, 0), "File WORK.{s}.DATA does not exist.", .{upper});
            return cx.diags.fail(error.ParseError, lineOf(t, 0), "File {s}.DATA does not exist.", .{upper});
        }
        return cx.diags.fail(error.ParseError, lineOf(t, 0), "PROC CALIS: input dataset not found", .{});
    };
    s.data_name = name orelse raw.name;
    var folded: std.ArrayList(lex.Token) = .empty;
    if (qualified) |q| {
        try folded.appendSlice(cx.arena, t[0..q + 2]);
        try folded.append(cx.arena, .{ .tag = .name, .text = name.?, .line = t[q].line });
        try folded.appendSlice(cx.arena, t[q + 5 ..]);
    }
    s.input = try proc.procInputObs(cx.arena, raw, if (qualified != null) folded.items else t, cx.diags);
    const ds = s.input.ds;
    if (ds.ds_type) |ty| {
        // p.1650: TYPE=COV/UCOV/CORR/UCORR/SSCP/FACTOR hold previously
        // computed statistics (each form checked against a reference run).
        if (eq(ty, "cov")) s.kind = .cov else if (eq(ty, "corr")) s.kind = .corr else if (eq(ty, "ucov")) s.kind = .ucov else if (eq(ty, "ucorr")) s.kind = .ucorr else if (eq(ty, "sscp")) s.kind = .sscp else if (eq(ty, "factor")) s.kind = .factor else if (eq(ty, "weight") and ds.indexOf("_TYPE_") != null and ds.indexOf("_NAME_") != null) {
            // Reference run: a TYPE=WEIGHT DATA= set is read as raw data
            // after this WARNING.
            try cx.diags.warnStatus(lineOf(t, 0), "Data set {s} has _TYPE_ and _NAME_ variables but is not TYPE=ACE, CORR, COV, EST, FACTOR, SSCP, UCORR, or UCOV.", .{try upperName(cx.arena, s.data_name)});
        } else return gap(cx, lineOf(t, 0), "TYPE={s} input data sets are not implemented (STAT-CALIS input data sets)", .{ty});
        s.typed = ds.ds_type != null and !eq(ty, "weight");
    }
    var bys: by.Statements = .{};
    var path: ?[2]usize = null;
    var var_seen = false;
    // MODEL statements (p.1605): number, and whether a main model
    // statement (PATH) follows inside its scope.
    var models: std.ArrayList(struct { num: u32, has_spec: bool }) = .empty;
    var path_outside = false;
    var pvar_at: ?[2]usize = null;
    var pcov_at: ?[2]usize = null;
    var pcov_first = false;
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
        if (kw(t, i, "path")) {
            if (path != null) return cx.diags.fail(error.ParseError, line, "You cannot use the PATH statement more than once.", .{});
            path = .{ i, end };
            if (models.items.len == 0) path_outside = true else models.items[models.items.len - 1].has_spec = true;
        } else if (kw(t, i, "pvar") and models.items.len == 0) {
            // Reference run `pvar y = ev; pvar x = vx;`: this ERROR.
            if (pvar_at != null) return cx.diags.fail(error.ParseError, line, "You cannot use the PVAR statement more than once.", .{});
            if (path == null) return gap(cx, line, "a PVAR statement before the PATH statement is not verified (STAT-CALIS-004)", .{});
            pvar_at = .{ i, end };
        } else if (kw(t, i, "pcov") and models.items.len == 0) {
            if (pcov_at != null) return gap(cx, line, "a second PCOV statement is not verified (STAT-CALIS-004)", .{});
            if (path == null) return gap(cx, line, "a PCOV statement before the PATH statement is not verified (STAT-CALIS-004)", .{});
            if (pvar_at == null) pcov_first = true;
            pcov_at = .{ i, end };
        } else if (kw(t, i, "mean")) {
            return gap(cx, line, "the MEAN statement (mean structure parameters and tables) is not implemented (STAT-CALIS-004)", .{});
        } else if (kw(t, i, "cov") or kw(t, i, "variance") or kw(t, i, "std")) {
            // pp.1544, 1653, 1657: COV, STD and VARIANCE specify LINEQS
            // model parameters.
            return gap(cx, line, "the {s} statement of a LINEQS model is not implemented (STAT-CALIS-009)", .{t[i].text});
        } else if (kw(t, i, "model")) {
            const num = try parseModel(cx, t, i, end, &s);
            try models.append(cx.arena, .{ .num = num, .has_spec = false });
        } else if (models.items.len > 0 and !(kw(t, i, "run") or kw(t, i, "quit"))) {
            // ponytail: group-level statements after a MODEL statement
            // were not probed against SAS; loud until STAT-CALIS-003.
            return gap(cx, line, "the {s} statement after a MODEL statement is not verified (STAT-CALIS-003)", .{t[i].text});
        } else if (kw(t, i, "var")) {
            if (var_seen) return cx.diags.fail(error.ParseError, line, "You cannot specify the VAR statement more than once without defining a new group using the GROUP statement.", .{});
            var_seen = true;
            if (end == i + 1) return invalid(cx, t, end);
            var cols: std.ArrayList(usize) = .empty;
            for (i + 1..end) |j| {
                if (at(t, j, .minus)) return gap(cx, t[j].line, "variable lists in VAR are not implemented", .{});
                const c = try column(cx, ds, t, j);
                if (std.mem.indexOfScalar(usize, cols.items, c) != null) return gap(cx, t[j].line, "a repeated VAR variable is not verified", .{});
                try cols.append(cx.arena, c);
            }
            s.var_list = cols.items;
        } else if (kw(t, i, "freq") or kw(t, i, "weight")) {
            const is_weight = kw(t, i, "weight");
            // p.1565 / p.1662: one FREQ and one WEIGHT per group (SAS text
            // from a reference run).
            if ((if (is_weight) s.weight else s.freq) != null) return cx.diags.fail(error.ParseError, line, "You cannot specify the {s} statement more than once without defining a new group using the GROUP statement.", .{if (is_weight) "WEIGHT" else "FREQ"});
            if (end != i + 2) return invalid(cx, t, if (end > i + 2) i + 2 else end);
            const c = try column(cx, ds, t, i + 1);
            if (is_weight) s.weight = c else s.freq = c;
        } else if (kw(t, i, "by")) {
            // A later BY statement replaces an earlier one (by_groups
            // resolve; reference run `by f; by w;` grouped by w).
            var j = i;
            try bys.read(cx.arena, t, &j);
        } else if (at(t, i, .name) and oneOf(t[i].text, &later_statements)) {
            return gap(cx, line, "the {s} statement is not implemented (later STAT-CALIS tickets)", .{t[i].text});
        } else if (at(t, i, .name) and at(t, i + 1, .eq)) {
            return gap(cx, line, "programming statements are not implemented (STAT-CALIS programming statements)", .{});
        } else return invalid(cx, t, i);
        i = end + 1;
    }
    // SAS: "ERROR: Variable f cannot serve as a WEIGHT and a FREQ variable at
    // the same time." (reference run).
    if (s.freq != null and s.weight != null) {
        if (s.freq.? == s.weight.?) return cx.diags.fail(error.ParseError, 0, "Variable {s} cannot serve as a WEIGHT and a FREQ variable at the same time.", .{ds.columns.items[s.freq.?].name});
    }
    // Reference runs: FREQ and WEIGHT are ignored with TYPE= input (the
    // listing equals the run without them); BY reads one matrix per group.
    if (models.items.len > 1) {
        // Reference run (one group, `model 1; model 2; path ...` and
        // `model 1; path ...; model 1;`): a NOTE per model without a main
        // model statement, then this ERROR, no listing.
        for (models.items) |m| if (!m.has_spec) try cx.diags.note(0, "Model {d}. The input model is assumed to be an MSTRUCT model with a saturated covariance structure.", .{m.num});
        return cx.diags.fail(error.ParseError, 0, "Too many models or mixtures are defined for the single-sample analysis.", .{});
    }
    if (models.items.len == 1 and path_outside) {
        // Reference run `path ...; model 1;`: this WARNING, then model 1 is
        // a saturated MSTRUCT model (STAT-CALIS-011).
        try cx.diags.warnStatus(0, "When you use the MODEL statements, model specifications with the PATH statement outside the scope of the MODEL statements are ignored.", .{});
        return gap(cx, 0, "a MODEL without a main model statement (saturated MSTRUCT model) is not implemented (STAT-CALIS-011)", .{});
    }
    if (models.items.len == 1 and !models.items[0].has_spec) return gap(cx, 0, "a MODEL without a main model statement (saturated MSTRUCT model) is not implemented (STAT-CALIS-011)", .{});
    const p = path orelse return gap(cx, 0, "a model without a PATH statement (default or other model types) is not implemented (STAT-CALIS-002/-006)", .{});
    try parsePath(cx, ds, t, p[0], p[1], &s);
    if (pcov_first and pvar_at != null) return gap(cx, lineOf(t, pcov_at.?[0]), "a PCOV statement before the PVAR statement is not verified (STAT-CALIS-004)", .{});
    const pv = if (pvar_at) |r| try parsePvar(cx, ds, t, r[0], r[1], &s) else &.{};
    const pc = if (pcov_at) |r| try parsePcov(cx, ds, t, r[0], r[1], &s) else &.{};
    try layout(cx, t, p[0], &s, pv, pc);
    if (s.var_list) |vl| {
        // VAR naming exactly the model variables only reorders Simple
        // Statistics (reference run); extra VAR variables become exogenous
        // variables of a non-saturated model.
        if (vl.len != s.xs.len + 1) return gap(cx, 0, "VAR variables outside the PATH model (non-saturated model) are not implemented (STAT-CALIS-002)", .{});
        for (vl) |c| if (c != s.y and std.mem.indexOfScalar(usize, s.xs, c) == null) return gap(cx, 0, "VAR variables outside the PATH model (non-saturated model) are not implemented (STAT-CALIS-002)", .{});
        // Exogenous parameters follow the VAR order when VAR is given
        // (reference run `var z x y; path y <=== x z`), see exoOrder.
    }
    const pb = try bys.resolve(cx.arena, ds, cx.diags);
    const cols = try cx.arena.alloc(usize, pb.names.len);
    for (pb.names, 0..) |n, k| cols[k] = ds.indexOf(n).?;
    s.by_cols = cols;
    s.by_desc = pb.desc;
    s.notsorted = pb.notsorted;
    for (cols) |c| if (c == s.y or std.mem.indexOfScalar(usize, s.xs, c) != null) return cx.diags.fail(error.ParseError, 0, "Variable {s} cannot serve as a BY variable and an observed variable in the associated model at the same time.", .{ds.columns.items[c].name});
    return s;
}

/// `MODEL i < / LABEL=|NAME= label >` (p.1605-1606) in a single-group
/// analysis. GROUP= needs GROUP statements (STAT-CALIS-003); the other
/// model options belong to their feature tickets and stay loud.
fn parseModel(cx: proc.ProcCtx, t: []const lex.Token, start: usize, end: usize, s: *Spec) diag.Error!u32 {
    var i = start + 1;
    const line = t[start].line;
    if (!at(t, i, .number)) return invalid(cx, t, i);
    const v = std.fmt.parseFloat(f64, t[i].text) catch return invalid(cx, t, i);
    if (v != @trunc(v)) return gap(cx, line, "a fractional MODEL number is not verified", .{});
    // Reference runs `model 0` / `model 10000`: this ERROR, no listing.
    if (v < 1 or v > 9999) return cx.diags.fail(error.ParseError, line, "The parameter value {s} is not within the required range of 1 and 9999.", .{t[i].text});
    const num: u32 = @intFromFloat(v);
    i += 1;
    var label: ?[]const u8 = null;
    if (i < end) {
        if (!at(t, i, .slash)) return invalid(cx, t, i);
        i += 1;
        while (i < end) {
            if (!at(t, i, .name)) return invalid(cx, t, i);
            const o = t[i].text;
            if ((eq(o, "label") or eq(o, "name")) and at(t, i + 1, .eq) and (at(t, i + 2, .name) or at(t, i + 2, .string))) {
                const raw = t[i + 2].text;
                label = raw;
                if (label.?.len > 256) return gap(cx, line, "a MODEL label longer than 256 characters is not verified", .{});
                i += 3;
            } else if (eq(o, "group") or eq(o, "groups")) {
                // Reference runs `model 1 / group=1` and `group=2` without
                // GROUP statements: this ERROR, no listing.
                return cx.diags.fail(error.ParseError, line, "No unique model is defined for the analysis.", .{});
            } else return gap(cx, t[i].line, "MODEL statement option {s} is not implemented (later STAT-CALIS tickets)", .{o});
        }
    }
    if (s.model == null) {
        s.model = num;
        s.model_label = label;
    }
    return num;
}

fn parsePath(cx: proc.ProcCtx, ds: *const Dataset, t: []const lex.Token, start: usize, end: usize, s: *Spec) diag.Error!void {
    var i = start + 1;
    if (i >= end) return gap(cx, t[start].line, "an empty PATH statement is not implemented", .{});
    for (i..end) |j| if (at(t, j, .comma)) return gap(cx, t[j].line, "more than one PATH entry is not implemented (STAT-CALIS-012)", .{});
    if (!at(t, i, .name)) return invalid(cx, t, i);
    if (at(t, i + 1, .name)) return gap(cx, t[i].line, "several variables on the left of a PATH arrow are not implemented (STAT-CALIS-012)", .{});
    s.y = try column(cx, ds, t, i);
    i += 1;
    var arrow: Out = .empty;
    while (i < end and !at(t, i, .name)) : (i += 1) try arrow.appendSlice(cx.arena, switch (t[i].tag) {
        .lt => "<",
        .le => "<=",
        .gt => ">",
        .ge => ">=",
        .eq => "=",
        .minus => "-",
        .max_op => "<>",
        else => "?",
    });
    if (!std.mem.eql(u8, arrow.items, "<===")) return gap(cx, lineOf(t, start), "PATH arrow '{s}' is not implemented; only '<===' is verified (STAT-CALIS-012)", .{arrow.items});
    var xs: std.ArrayList(usize) = .empty;
    while (i < end and !at(t, i, .eq)) : (i += 1) {
        if (!at(t, i, .name)) return gap(cx, t[i].line, "PATH parameter specifications are not implemented (STAT-CALIS-012)", .{});
        const c = try column(cx, ds, t, i);
        if (c == s.y) return gap(cx, t[i].line, "a PATH from a variable to itself is not implemented", .{});
        if (std.mem.indexOfScalar(usize, xs.items, c) != null) return gap(cx, t[i].line, "a repeated PATH variable is not verified", .{});
        try xs.append(cx.arena, c);
    }
    if (xs.items.len == 0) return invalid(cx, t, end);
    s.xs = xs.items;
    s.path_names = try pathNames(cx, ds, t, i, end, s);
}

/// The `= parameter-list` of the PATH entry (p.1728-1729 naming rules):
/// a name, `root__` (root1, root2, ... per root) or `__` (_Parm1, ...);
/// paths without a name get the next _Parm number (reference runs `= b1`,
/// `= g__ __`, `= __ b2`). Initial values, fixed values and repeated
/// names (equality constraints) make the model non-saturated or iterate:
/// loud gaps for STAT-CALIS-012/-017/-020.
fn pathNames(cx: proc.ProcCtx, ds: *const Dataset, t: []const lex.Token, start: usize, end: usize, s: *const Spec) diag.Error![]const []const u8 {
    _ = ds;
    const a = cx.arena;
    const k = s.xs.len;
    const names = try a.alloc([]const u8, k);
    var given: std.ArrayList([]const u8) = .empty;
    if (start < end) {
        var i = start + 1;
        if (i >= end) return invalid(cx, t, i);
        while (i < end) : (i += 1) {
            if (!at(t, i, .name)) return gap(cx, t[i].line, "fixed values or initial values in a PATH parameter list are not implemented (STAT-CALIS-012/-020)", .{});
            // Reference run: a 33-character name -> this ERROR, no listing.
            if (t[i].text.len > 32) return cx.diags.fail(error.ParseError, t[i].line, "\"{s}\" contains more than 32 characters.", .{t[i].text});
            if (at(t, i + 1, .lparen)) return gap(cx, t[i].line, "initial values in a PATH parameter list are not implemented (STAT-CALIS-020)", .{});
            if (at(t, i + 1, .comma)) return gap(cx, t[i].line, "more than one PATH entry is not implemented (STAT-CALIS-012)", .{});
            try given.append(a, t[i].text);
        }
        if (given.items.len > k) return gap(cx, t[start].line, "a PATH parameter list longer than its path list is not verified", .{});
    }
    var parm: usize = 0;
    var roots: std.StringHashMapUnmanaged(usize) = .empty;
    for (0..k) |j| {
        if (j < given.items.len and !std.mem.eql(u8, given.items[j], "__")) {
            const g = given.items[j];
            if (g.len > 2 and std.mem.endsWith(u8, g, "__")) {
                const root = g[0 .. g.len - 2];
                const key = try std.ascii.allocLowerString(a, root);
                const e = try roots.getOrPut(a, key);
                if (!e.found_existing) e.value_ptr.* = 0;
                e.value_ptr.* += 1;
                names[j] = try std.fmt.allocPrint(a, "{s}{d}", .{ root, e.value_ptr.* });
            } else {
                // p.1729: names starting with `_` may clash with the _Parm
                // and _Add names PROC CALIS generates.
                if (g[0] == '_') return gap(cx, t[start].line, "a parameter name starting with '_' is not verified", .{});
                names[j] = g;
            }
        } else {
            parm += 1;
            names[j] = try std.fmt.allocPrint(a, "_Parm{d}", .{parm});
        }
    }
    for (names, 0..) |n, j| {
        // A root__ name past 32 characters was not probed.
        if (n.len > 32) return gap(cx, t[start].line, "a generated parameter name longer than 32 characters is not verified", .{});
        for (names[0..j]) |m| if (eq(n, m)) return gap(cx, t[start].line, "a repeated parameter name (equality constraint, non-saturated model) is not implemented (STAT-CALIS-019)", .{});
    }
    if (given.items.len > 0 and given.items.len < k) {
        // Reference run `path y <=== x z = b1;` (log NOTE).
        const ix = given.items.len;
        try cx.diags.note(t[start].line, "The parameter list is shorter than the path list that contains {s} <=== {s} in the PATH statement. The path {s} <=== {s} and all the remaining paths are free parameters.", .{ ds_name(s, s.y), ds_name(s, s.xs[ix]), ds_name(s, s.y), ds_name(s, s.xs[ix]) });
    }
    return names;
}
/// Theta index of a model column's variance: k + path position for an
/// exogenous variable, 2k for the error variance of y.
fn varTheta(s: *const Spec, c: usize) usize {
    const k = s.xs.len;
    return if (c == s.y) 2 * k else k + std.mem.indexOfScalar(usize, s.xs, c).?;
}

/// A PVAR/PCOV variable: a manifest variable of the PATH model. Latent
/// variables (names outside the data) and data variables outside the
/// model make a non-saturated model: loud.
fn modelVar(cx: proc.ProcCtx, ds: *const Dataset, t: []const lex.Token, j: usize, s: *const Spec, comptime stmt: []const u8) diag.Error!usize {
    if (!at(t, j, .name)) return gap(cx, lineOf(t, j), stmt ++ " variable lists and specifications other than names are not implemented (STAT-CALIS-004)", .{});
    if (ds.indexOf(t[j].text) == null) return gap(cx, t[j].line, "latent variables ({s} in the " ++ stmt ++ " statement) are not implemented (STAT-CALIS-012)", .{t[j].text});
    const c = try column(cx, ds, t, j);
    if (c != s.y and std.mem.indexOfScalar(usize, s.xs, c) == null) return gap(cx, t[j].line, stmt ++ " variable {s} outside the PATH model (non-saturated model) is not implemented (STAT-CALIS-002)", .{t[j].text});
    return c;
}

/// One `= parameter-list` name of PVAR/PCOV (p.1641, p.1638; naming rules
/// p.1728-1729). Fixed and initial values change the saturated solution
/// (iterations, STAT-CALIS-002/-017/-020): loud.
fn specName(cx: proc.ProcCtx, t: []const lex.Token, j: usize, s: *const Spec, roots: *std.StringHashMapUnmanaged(usize), comptime stmt: []const u8) diag.Error!?[]const u8 {
    const a = cx.arena;
    if (at(t, j, .number) or at(t, j, .dot) or at(t, j, .minus)) return gap(cx, t[j].line, "fixed values in the " ++ stmt ++ " statement (non-saturated model) are not implemented (STAT-CALIS-002/-017)", .{});
    if (at(t, j, .lparen) or at(t, j + 1, .lparen)) return gap(cx, t[j].line, "initial values in the " ++ stmt ++ " statement are not implemented (STAT-CALIS-020)", .{});
    if (!at(t, j, .name)) return invalid(cx, t, j);
    const g = t[j].text;
    if (g.len > 32) return cx.diags.fail(error.ParseError, t[j].line, "\"{s}\" contains more than 32 characters.", .{g});
    if (std.mem.eql(u8, g, "__")) return null;
    if (g.len > 2 and std.mem.endsWith(u8, g, "__")) {
        // ponytail: whether PATH and PVAR share a root counter was not
        // probed; loud when the PATH list names parameters too.
        for (s.path_names) |n| if (!std.mem.startsWith(u8, n, "_Parm")) return gap(cx, t[j].line, "a root__ " ++ stmt ++ " name with named PATH parameters is not verified", .{});
        const root = g[0 .. g.len - 2];
        const e = try roots.getOrPut(a, try std.ascii.allocLowerString(a, root));
        if (!e.found_existing) e.value_ptr.* = 0;
        e.value_ptr.* += 1;
        return try std.fmt.allocPrint(a, "{s}{d}", .{ root, e.value_ptr.* });
    }
    if (g[0] == '_') return gap(cx, t[j].line, "a parameter name starting with '_' is not verified", .{});
    return g;
}

/// `PVAR var-list < = parameter-list >, ...` (p.1641-1643) for the
/// manifest variables of the saturated PATH model: free variances, named
/// or unnamed (reference runs `pvar y = ev, x = vx`, `pvar z x y`,
/// `pvar x y = vx`, `pvar x z = v__`).
fn parsePvar(cx: proc.ProcCtx, ds: *const Dataset, t: []const lex.Token, start: usize, end: usize, s: *const Spec) diag.Error![]const Spec1 {
    const a = cx.arena;
    var list: std.ArrayList(Spec1) = .empty;
    var roots: std.StringHashMapUnmanaged(usize) = .empty;
    var i = start + 1;
    if (i >= end) return gap(cx, t[start].line, "an empty PVAR statement is not verified", .{});
    while (i < end) {
        var e = i;
        while (e < end and !at(t, e, .comma)) e += 1;
        const first = list.items.len;
        var j = i;
        while (j < e and !at(t, j, .eq)) : (j += 1) {
            const c = try modelVar(cx, ds, t, j, s, "PVAR");
            const q = varTheta(s, c);
            for (list.items) |it| if (it.q == q) return gap(cx, t[j].line, "a variable repeated in the PVAR statement is not verified", .{});
            try list.append(a, .{ .q = q, .name = null });
        }
        if (j == i) return invalid(cx, t, j);
        if (j < e) {
            var n: usize = 0;
            j += 1;
            if (j >= e) return invalid(cx, t, j);
            while (j < e) : (j += 1) {
                if (first + n >= list.items.len) return gap(cx, t[j].line, "a PVAR parameter list longer than its variable list is not verified", .{});
                list.items[first + n].name = try specName(cx, t, j, s, &roots, "PVAR");
                n += 1;
            }
            // Reference runs `pvar x y = vx;` and `pvar x z = v__;` (log
            // NOTE names the first variable of the entry).
            if (first + n < list.items.len) try cx.diags.note(t[start].line, "The parameter list is shorter than the variable list that contains variable {s} in the PVAR statement. The remaining specifications are free parameters.", .{t[i].text});
        }
        i = e + 1;
    }
    return list.items;
}

/// `PCOV var1 var2 < = parameter >, ...` (p.1638-1641): a free covariance
/// between two exogenous variables of the saturated PATH model (reference
/// runs `pcov x z = cxz`, `pcov z x`). Error covariances with y, variable
/// lists and the `*` form are loud.
fn parsePcov(cx: proc.ProcCtx, ds: *const Dataset, t: []const lex.Token, start: usize, end: usize, s: *const Spec) diag.Error![]const Spec1 {
    const a = cx.arena;
    const k = s.xs.len;
    var list: std.ArrayList(Spec1) = .empty;
    var roots: std.StringHashMapUnmanaged(usize) = .empty;
    var i = start + 1;
    if (i >= end) return gap(cx, t[start].line, "an empty PCOV statement is not verified", .{});
    while (i < end) {
        var e = i;
        while (e < end and !at(t, e, .comma)) e += 1;
        var eqp = i;
        while (eqp < e and !at(t, eqp, .eq)) eqp += 1;
        if (eqp != i + 2) return gap(cx, t[i].line, "PCOV entries other than one pair of variables are not implemented (STAT-CALIS-004)", .{});
        const c1 = try modelVar(cx, ds, t, i, s, "PCOV");
        const c2 = try modelVar(cx, ds, t, i + 1, s, "PCOV");
        if (c1 == s.y or c2 == s.y) return gap(cx, t[i].line, "a PCOV covariance with the endogenous variable's error (non-saturated model) is not implemented (STAT-CALIS-002)", .{});
        if (c1 == c2) return gap(cx, t[i].line, "a PCOV pair of one variable is not verified", .{});
        const p1 = std.mem.indexOfScalar(usize, s.xs, c1).?;
        const p2 = std.mem.indexOfScalar(usize, s.xs, c2).?;
        const q = 2 * k + 1 + covIndex(k, @max(p1, p2), @min(p1, p2));
        for (list.items) |it| if (it.q == q) return gap(cx, t[i].line, "a pair repeated in the PCOV statement is not verified", .{});
        var name: ?[]const u8 = null;
        if (eqp < e) {
            if (eqp + 2 != e) return gap(cx, t[eqp].line, "a PCOV parameter list other than one name is not verified", .{});
            name = try specName(cx, t, eqp + 1, s, &roots, "PCOV");
        }
        try list.append(a, .{ .q = q, .name = name, .v1 = c1, .v2 = c2 });
        i = e + 1;
    }
    return list.items;
}

/// Parameter names and orders (reference runs, STAT-CALIS-004): paths;
/// then the variances, PVAR ones first in PVAR order, the rest in the
/// default order (exogenous in data/VAR order, then the error); then the
/// covariances, PCOV ones first (Var1/Var2 as written), the rest in the
/// default order. Unnamed PVAR/PCOV parameters continue the _Parm count
/// of the paths; the remaining ones are _Add1.. in that order. The
/// variance and covariance tables list rows in the same order.
fn layout(cx: proc.ProcCtx, t: []const lex.Token, line_at: usize, s: *Spec, pv: []const Spec1, pc: []const Spec1) diag.Error!void {
    const a = cx.arena;
    const k = s.xs.len;
    const total = 2 * k + 1 + k * (k - 1) / 2;
    const names = try a.alloc([]const u8, total);
    var done = try a.alloc(bool, total);
    @memset(done, false);
    var order: std.ArrayList(usize) = .empty;
    var parm: usize = 0;
    for (0..k) |j| {
        names[j] = if (s.path_names.len == k) s.path_names[j] else try std.fmt.allocPrint(a, "_Parm{d}", .{j + 1});
        if (std.mem.startsWith(u8, names[j], "_Parm")) parm += 1;
        try order.append(a, j);
        done[j] = true;
    }
    var add: usize = 0;
    const ex = try exoOrder(a, s.*);
    var var_rows: std.ArrayList(usize) = .empty;
    for (pv) |it| {
        names[it.q] = it.name orelse blk: {
            parm += 1;
            break :blk try std.fmt.allocPrint(a, "_Parm{d}", .{parm});
        };
        done[it.q] = true;
        try order.append(a, it.q);
        try var_rows.append(a, it.q);
    }
    var defaults: std.ArrayList(usize) = .empty;
    for (ex) |e| try defaults.append(a, k + e);
    try defaults.append(a, 2 * k);
    for (defaults.items) |q| if (!done[q]) {
        add += 1;
        names[q] = try std.fmt.allocPrint(a, "_Add{d}", .{add});
        done[q] = true;
        try order.append(a, q);
        try var_rows.append(a, q);
    };
    var cov_rows: std.ArrayList(CovRow) = .empty;
    for (pc) |it| {
        names[it.q] = it.name orelse blk: {
            parm += 1;
            break :blk try std.fmt.allocPrint(a, "_Parm{d}", .{parm});
        };
        done[it.q] = true;
        try order.append(a, it.q);
        try cov_rows.append(a, .{ .q = it.q, .v1 = it.v1, .v2 = it.v2 });
    }
    for (1..k) |r| for (0..r) |cc| {
        const q = 2 * k + 1 + covIndex(k, @max(ex[r], ex[cc]), @min(ex[r], ex[cc]));
        if (done[q]) continue;
        add += 1;
        names[q] = try std.fmt.allocPrint(a, "_Add{d}", .{add});
        done[q] = true;
        try order.append(a, q);
        try cov_rows.append(a, .{ .q = q, .v1 = s.xs[ex[r]], .v2 = s.xs[ex[cc]] });
    };
    for (names, 0..) |n, j| {
        for (names[0..j]) |m| if (eq(n, m)) return gap(cx, lineOf(t, line_at), "a repeated parameter name (equality constraint, non-saturated model) is not implemented (STAT-CALIS-019)", .{});
        // ponytail: the variance and covariance Parameter columns were
        // verified at width 9 only.
        if (j >= k and n.len > 9) return gap(cx, lineOf(t, line_at), "a PVAR/PCOV parameter name longer than 9 characters is not verified (column widths)", .{});
    }
    s.names = names;
    s.order = order.items;
    s.var_rows = var_rows.items;
    s.cov_rows = cov_rows.items;
}

fn ds_name(s: *const Spec, c: usize) []const u8 {
    return s.input.ds.columns.items[c].name;
}

/// One analysed group: counts and the moment matrices of the model
/// variables in model order [y, x1..xk].
pub const Group = struct {
    read: usize,
    used: usize,
    /// N: sum of frequencies of the used records (or the NOBS= value).
    nobs: f64,
    /// The fit multiplier n (chi-square, information matrix): N - 1 for
    /// VARDEF=DF/WDF, N for VARDEF=N/WGT.
    n: f64,
    /// N of the data when NOBS= replaced it ("N Obs in Dataset").
    data_n: ?f64 = null,
    /// Records omitted for a missing model value / an invalid FREQ or WEIGHT.
    missing: usize = 0,
    dropped: usize = 0,
    mean: []f64,
    /// Covariance matrix (VARDEF divisor), row-major p x p: the Simple
    /// Statistics source.
    cov: []f64,
    /// The analysed matrix: `cov`, or its correlation matrix under CORR.
    anal: []f64 = &.{},
    /// TYPE= input without a _TYPE_=N row (N = 10000 or NOBS=).
    no_n: bool = false,
    /// TYPE= input with N = 1: every variable is constant (reference run).
    constant: bool = false,
};

fn modelVars(a: A, s: Spec) ![]usize {
    const vars = try a.alloc(usize, s.xs.len + 1);
    vars[0] = s.y;
    @memcpy(vars[1..], s.xs);
    return vars;
}

/// Listwise deletion (p.1802: observations with a missing analysis
/// variable are not used by default ML) and the FREQ/WEIGHT omission rules.
pub fn moments(cx: proc.ProcCtx, s: Spec, rows: []const []const Value) diag.Error!Group {
    const p = s.xs.len + 1;
    const vars = try modelVars(cx.arena, s);
    var g: Group = .{ .read = rows.len, .used = 0, .nobs = 0, .n = 0, .mean = try cx.arena.alloc(f64, p), .cov = try cx.arena.alloc(f64, p * p) };
    @memset(g.mean, 0);
    @memset(g.cov, 0);
    var wsum: f64 = 0;
    // p.1565: only the integer part of FREQ is used; FREQ < 1 or missing
    // drops the observation. p.1662: WEIGHT must be > 0 and nonmissing.
    // SAS counts the two kinds of omission in separate WARNINGs; a record
    // that is both incomplete and badly weighted joins the weight count
    // (reference run: 1 missing + 2 weight omissions for records
    // {y missing}, {y missing and weight 0}, {weight -1}).
    for (rows) |row| {
        if (badCase(s, row)) g.dropped += 1 else if (incomplete(row, vars)) g.missing += 1;
    }
    // Two passes: weighted means, then centred cross products.
    for (rows) |row| {
        if (incomplete(row, vars) or badCase(s, row)) continue;
        const f: f64 = if (s.freq) |c| @trunc(row[c].num) else 1;
        const w: f64 = if (s.weight) |c| row[c].num else 1;
        g.used += 1;
        g.nobs += f;
        wsum += f * w;
        for (vars, 0..) |c, a| g.mean[a] += f * w * row[c].num;
    }
    if (g.used == 0) return g;
    for (g.mean) |*m| m.* /= wsum;
    for (rows) |row| {
        if (incomplete(row, vars) or badCase(s, row)) continue;
        const f: f64 = if (s.freq) |c| @trunc(row[c].num) else 1;
        const w: f64 = if (s.weight) |c| row[c].num else 1;
        for (vars, 0..) |ca, a| for (vars, 0..) |cb, b| {
            g.cov[a * p + b] += f * w * (row[ca].num - g.mean[a]) * (row[cb].num - g.mean[b]);
        };
    }
    // p.1518 VARDEF= divisors, N the frequency sum (reference runs: DF
    // var x = 188/11 under WEIGHT; N 143/12; WDF and WGT the sum of
    // weights minus one / the sum of weights).
    const div = switch (s.vardef) {
        .df => g.nobs - 1,
        .n => g.nobs,
        .wdf => wsum - 1,
        .wgt => wsum,
    };
    for (g.cov) |*c| c.* /= div;
    return g;
}

/// NOBS=, the VARDEF fit multiplier and the CORR analysis matrix.
fn finish(cx: proc.ProcCtx, s: Spec, g: *Group) !void {
    const p = s.xs.len + 1;
    if (s.nobs) |v| {
        if (!g.no_n and v != g.nobs) g.data_n = g.nobs;
        g.nobs = v;
    }
    g.n = switch (s.vardef) {
        .df, .wdf => g.nobs - 1,
        .n, .wgt => g.nobs,
    };
    g.anal = g.cov;
    if (s.corr) {
        g.anal = try cx.arena.alloc(f64, p * p);
        for (0..p) |a| for (0..p) |b| {
            g.anal[a * p + b] = if (a == b) 1 else g.cov[a * p + b] / @sqrt(g.cov[a * p + a] * g.cov[b * p + b]);
        };
    }
}

/// The moments of a TYPE= data set (p.1650-1652), one BY group's rows:
/// COV (N, MEAN, COV), CORR and FACTOR (N, MEAN, STD, CORR), UCOV (N,
/// MEAN, UCOV with divisor N), UCORR (N, MEAN, USTD, UCORR) and SSCP (SSCP
/// rows with an Intercept row and column). Other _TYPE_ rows are ignored
/// (reference run: STD and an unknown row in a TYPE=COV set). Everything
/// below follows reference runs; unverified shapes are gaps.
pub fn typedMoments(cx: proc.ProcCtx, s: Spec, rows: []const []const Value) diag.Error!Group {
    const ds = s.input.ds;
    const p = s.xs.len + 1;
    const a = cx.arena;
    const vars = try modelVars(a, s);
    const dn = try upperName(a, s.data_name);
    const tc = ds.indexOf("_TYPE_") orelse return gap(cx, 0, "a TYPE= data set without a _TYPE_ variable is not verified", .{});
    const nc = ds.indexOf("_NAME_") orelse return gap(cx, 0, "a TYPE= data set without a _NAME_ variable is not verified", .{});
    const mtype: []const u8 = switch (s.kind) {
        .cov => "COV",
        .corr, .factor => "CORR",
        .ucov => "UCOV",
        .ucorr => "UCORR",
        .sscp => "SSCP",
    };
    const std_type: ?[]const u8 = switch (s.kind) {
        .corr, .factor => "STD",
        .ucorr => "USTD",
        else => null,
    };
    var n: ?f64 = null;
    var mean: ?[]f64 = null;
    var sd: ?[]f64 = null;
    const m = try a.alloc(f64, p * p);
    @memset(m, std.math.nan(f64));
    const seen = try a.alloc(bool, p);
    @memset(seen, false);
    // SSCP: the Intercept row and column give N and the sums.
    var icept_row = false;
    var icept_n: ?f64 = null;
    const icol = if (s.kind == .sscp) (ds.indexOf("Intercept") orelse return gap(cx, 0, "a TYPE=SSCP data set without an Intercept variable is not verified", .{})) else 0;
    const sums = try a.alloc(f64, p); // SSCP column Intercept per model row
    for (rows) |row| {
        if (row[tc] != .str or row[nc] != .str) return gap(cx, 0, "a numeric _TYPE_ or _NAME_ variable is not verified", .{});
        const ty = std.mem.trim(u8, row[tc].str, " ");
        const vals = try a.alloc(f64, p);
        for (vars, 0..) |c, k| vals[k] = if (selection.missing(row[c])) std.math.nan(f64) else row[c].num;
        if (eq(ty, "N")) {
            if (n != null) return gap(cx, 0, "a repeated _TYPE_=N row is not verified", .{});
            // Reference run: different N values per variable -> the
            // smallest is used.
            var lo: f64 = std.math.inf(f64);
            for (vals) |v| {
                if (std.math.isNan(v)) return gap(cx, 0, "a missing value in the _TYPE_=N row is not verified", .{});
                lo = @min(lo, v);
            }
            n = lo;
        } else if (eq(ty, "MEAN") and s.kind != .sscp) {
            if (mean != null) return gap(cx, 0, "a repeated _TYPE_=MEAN row is not verified", .{});
            mean = vals;
        } else if (std_type != null and eq(ty, std_type.?)) {
            if (sd != null) return gap(cx, 0, "a repeated _TYPE_={s} row is not verified", .{ty});
            sd = vals;
        } else if (eq(ty, mtype)) {
            const name = std.mem.trim(u8, row[nc].str, " ");
            // A DATA step `_name_ $` keeps 8 characters: SAS accepts
            // "Intercep" as the intercept row too (reference run).
            if (s.kind == .sscp and (eq(name, "Intercept") or eq(name, "Intercep"))) {
                if (icept_row) return gap(cx, 0, "a repeated _NAME_=Intercept row is not verified", .{});
                icept_row = true;
                if (selection.missing(row[icol])) return gap(cx, 0, "a missing Intercept count in a TYPE=SSCP data set is not verified", .{});
                icept_n = row[icol].num;
                continue;
            }
            const r = for (vars, 0..) |c, k| {
                if (eq(ds.columns.items[c].name, name)) break k;
            } else continue; // a row of a variable outside the model
            if (seen[r]) return gap(cx, 0, "a repeated _NAME_={s} row is not verified", .{name});
            seen[r] = true;
            @memcpy(m[r * p .. r * p + p], vals);
            if (s.kind == .sscp) {
                if (selection.missing(row[icol])) return gap(cx, 0, "a missing Intercept entry in a TYPE=SSCP data set is not verified", .{});
                sums[r] = row[icol].num;
            }
        }
    }
    for (seen) |b| if (!b) return gap(cx, 0, "a TYPE= data set without a matrix row for every model variable is not verified", .{});
    // Half-stored matrices: a missing entry takes its mirror (reference
    // runs, lower and upper triangle); both missing is SAS's ERROR.
    // ponytail: SAS names the variable of the first missing diagonal in
    // data set order, except that a missing first one names the second
    // variable (reference runs: COV y -> x twice, x -> x, z -> z, x and z
    // -> x; data order x y z: x -> y, z -> z; CORR, UCOV, SSCP x -> x).
    // ponytail: with a VAR statement the order SAS uses is unverified.
    {
        const order = try a.dupe(usize, vars);
        std.mem.sort(usize, order, {}, std.sort.asc(usize));
        for (order, 0..) |col, k| {
            const r = std.mem.indexOfScalar(usize, vars, col).?;
            if (!std.math.isNan(m[r * p + r])) continue;
            // A VAR statement does not change this (reference runs `var z
            // x y` / `var y x z` / `var x z y`: z -> z, y -> x, y and z -> x).
            return cx.diags.fail(error.ParseError, 0, "The {s} matrix read from the input data set {s} has a missing diagonal element for variable {s}.", .{ mtype, dn, ds.columns.items[order[@max(k, 1)]].name });
        }
    }
    for (0..p) |r| {
        for (0..p) |c| {
            const x = m[r * p + c];
            const y = m[c * p + r];
            if (std.math.isNan(x) and std.math.isNan(y)) {
                // Reference runs: "COV/CORR/UCOV/UCORR/SSCP matrix
                // incomplete ..." (FACTOR says CORR).
                return cx.diags.fail(error.ParseError, 0, "{s} matrix incomplete in data set {s}.", .{ mtype, dn });
            }
            if (std.math.isNan(x)) m[r * p + c] = y else if (!std.math.isNan(y) and x != y) return gap(cx, 0, "an asymmetric matrix in a TYPE= data set is not verified", .{});
        }
    }
    var g: Group = .{ .read = 0, .used = 0, .nobs = 0, .n = 0, .mean = undefined, .cov = m };
    if (s.kind == .sscp) {
        const n0 = icept_n orelse return gap(cx, 0, "a TYPE=SSCP data set without an Intercept row is not verified", .{});
        // Reference runs: mean = sum / Intercept count, CSSCP = SSCP -
        // count m m'; N from the _TYPE_=N row (20 against a count of 12
        // gives divisor 19) or the count; VARDEF= divisor of N (N, WDF).
        g.nobs = n orelse n0;
        g.mean = try a.alloc(f64, p);
        for (0..p) |k| g.mean[k] = sums[k] / n0;
        const div = typedDivisor(s.vardef, g.nobs);
        for (0..p) |r| for (0..p) |c| {
            m[r * p + c] = (m[r * p + c] - n0 * g.mean[r] * g.mean[c]) / div;
        };
    } else {
        if (n) |nn| g.nobs = nn else if (s.nobs) |v| {
            // Reference run: NOBS= supplies N; no WARNING, plain "N Obs".
            g.nobs = v;
            g.no_n = true;
        } else {
            if (s.kind != .cov and s.kind != .corr) return gap(cx, 0, "a TYPE={s} data set without a _TYPE_=N row is not verified", .{mtype});
            try cx.diags.warnStatus(0, "The data set {s} does not indicate how many observations were used to compute the {s} matrix. The number of observations has been set to 10000. Statistics that depend on the number of observations (such as p-values) are not interpretable.", .{ dn, mtype });
            g.nobs = 10000;
            g.no_n = true;
        }
        // MEAN: absent or missing entries are 0 with a NOTE (reference
        // runs); UCOV cannot be corrected without them (SAS ERROR).
        var mean_missing = mean == null;
        if (mean) |mu| for (mu) |*v| if (std.math.isNan(v.*)) {
            v.* = 0;
            mean_missing = true;
        };
        // Reference runs: the UCOV and UCORR texts.
        if (mean_missing and (s.kind == .ucov or s.kind == .ucorr)) return cx.diags.fail(error.ParseError, 0, "The means of one or more variables in the input data set {s} are missing, hence the {s} matrix cannot be corrected for the mean.", .{ dn, mtype });
        if (mean_missing) try cx.diags.note(0, "The means of one or more variables in the input data set {s} are missing and are assumed to be 0.", .{dn});
        g.mean = mean orelse blk: {
            const z = try a.alloc(f64, p);
            @memset(z, 0);
            break :blk z;
        };
        if (std_type != null) {
            var sd_missing = sd == null;
            if (sd) |d| for (d) |*v| if (std.math.isNan(v.*)) {
                v.* = 1;
                sd_missing = true;
            };
            if (sd_missing) try cx.diags.note(0, "The standard deviations of one or more variables in the input data set {s} are missing and are assumed to be 1.", .{dn});
            const d = sd orelse blk: {
                const o = try a.alloc(f64, p);
                @memset(o, 1);
                break :blk o;
            };
            for (0..p) |r| for (0..p) |c| {
                m[r * p + c] *= d[r] * d[c];
            };
        }
        if (s.kind == .ucov or s.kind == .ucorr) {
            // UCOV = X'X / N (STAT-DATASET-008): corrected covariance
            // (U - m m') N / divisor (reference runs: 285 - 15^2 = 60 ->
            // 65.45455 under DF, 60 under VARDEF=N and WGT).
            const nn = g.nobs;
            const div = typedDivisor(s.vardef, nn);
            for (0..p) |r| for (0..p) |c| {
                m[r * p + c] = (m[r * p + c] - g.mean[r] * g.mean[c]) * nn / div;
            };
            // Reference runs (UCORR and UCOV): a negative corrected
            // diagonal -> this WARNING and its row and column set to zero
            // (the variable is then constant, see run).
            for (vars, 0..) |col, r| if (m[r * p + r] < 0) {
                try cx.diags.warnStatus(0, "The {s} matrix from the input data set {s}, after correcting for the mean, has a negative diagonal element for variable {s}. The corresponding row and column will be set to zero.", .{ mtype, dn, ds.columns.items[col].name });
                for (0..p) |c| {
                    m[r * p + c] = 0;
                    m[c * p + r] = 0;
                }
            };
        }
    }
    if (!(g.nobs >= 1) or g.nobs != @trunc(g.nobs)) return gap(cx, 0, "a nonpositive or fractional N in a TYPE= data set is not verified", .{});
    const used: usize = @intFromFloat(g.nobs);
    if (used == 1) g.constant = true;
    g.read = used;
    g.used = used;
    return g;
}

/// VARDEF= divisor for UCOV/UCORR/SSCP input: no weights, so WDF and WGT
/// are DF and N (reference runs: SSCP WDF = DF, UCORR WGT = N).
fn typedDivisor(v: Vardef, n: f64) f64 {
    return switch (v) {
        .df, .wdf => n - 1,
        .n, .wgt => n,
    };
}
fn badCase(s: Spec, row: []const Value) bool {
    if (s.freq) |c| if (selection.missing(row[c]) or !(@trunc(row[c].num) >= 1)) return true;
    if (s.weight) |c| if (selection.missing(row[c]) or !(row[c].num > 0)) return true;
    return false;
}
fn incomplete(row: []const Value, vars: []const usize) bool {
    for (vars) |c| if (selection.missing(row[c])) return true;
    return false;
}

/// Gauss-Jordan inverse with partial pivoting; null when singular.
fn inverse(a: A, m: []const f64, n: usize) !?[]f64 {
    const w = try a.dupe(f64, m);
    const inv = try a.alloc(f64, n * n);
    @memset(inv, 0);
    for (0..n) |k| inv[k * n + k] = 1;
    var scale: f64 = 0;
    for (m) |v| scale = @max(scale, @abs(v));
    for (0..n) |col| {
        var piv = col;
        for (col + 1..n) |r| if (@abs(w[r * n + col]) > @abs(w[piv * n + col])) {
            piv = r;
        };
        // Relative pivot threshold: 1e-12 of the largest entry.
        if (!(@abs(w[piv * n + col]) > 1e-12 * scale)) return null;
        if (piv != col) for (0..n) |c| {
            std.mem.swap(f64, &w[piv * n + c], &w[col * n + c]);
            std.mem.swap(f64, &inv[piv * n + c], &inv[col * n + c]);
        };
        const d = w[col * n + col];
        for (0..n) |c| {
            w[col * n + c] /= d;
            inv[col * n + c] /= d;
        }
        for (0..n) |r| if (r != col) {
            const f = w[r * n + col];
            if (f != 0) for (0..n) |c| {
                w[r * n + c] -= f * w[col * n + c];
                inv[r * n + c] -= f * inv[col * n + c];
            };
        };
    }
    return inv;
}

/// Parameters in listing order: k paths, k exogenous variances, the error
/// variance, then the exogenous covariances row-wise over the lower
/// triangle in PATH order ((2,1), (3,1), (3,2), ...: reference k = 3).
pub const Fit = struct {
    k: usize,
    theta: []f64,
    se: []f64,
    std: []f64,
    std_se: []f64,
    /// Model-implied (== sample) variance of y.
    total_y: f64,
    baseline_f: f64,
    pub fn nparm(self: Fit) usize {
        return self.theta.len;
    }
};

fn covIndex(k: usize, a: usize, b: usize) usize {
    // a > b, both 0-based exogenous indices.
    _ = k;
    return a * (a - 1) / 2 + b;
}

pub fn fit(a: A, g: Group, k: usize) !?Fit {
    const p = k + 1;
    const S = if (g.anal.len > 0) g.anal else g.cov;
    const Sinv = (try inverse(a, S, p)) orelse return null;
    // Exogenous block and least-squares paths.
    const sxx = try a.alloc(f64, k * k);
    for (0..k) |r| for (0..k) |c| {
        sxx[r * k + c] = S[(r + 1) * p + c + 1];
    };
    const sxx_inv = (try inverse(a, sxx, k)) orelse return null;
    const beta = try a.alloc(f64, k);
    for (0..k) |r| {
        beta[r] = 0;
        for (0..k) |c| beta[r] += sxx_inv[r * k + c] * S[c + 1];
    }
    var psi = S[0];
    for (0..k) |r| psi -= beta[r] * S[r + 1];
    const ncov = k * (k - 1) / 2;
    const t = 2 * k + 1 + ncov;
    const theta = try a.alloc(f64, t);
    for (0..k) |j| theta[j] = beta[j];
    for (0..k) |j| theta[k + j] = S[(j + 1) * p + j + 1];
    theta[2 * k] = psi;
    for (1..k) |r| for (0..r) |c| {
        theta[2 * k + 1 + covIndex(k, r, c)] = S[(r + 1) * p + c + 1];
    };
    // dSigma/dtheta_i, each p x p, from Sigma_xx = Phi, Sigma_xy = Phi beta,
    // sigma_yy = beta' Phi beta + psi.
    const phib = try a.alloc(f64, k);
    for (0..k) |r| phib[r] = S[r + 1]; // Phi beta == S_xy at the solution
    const D = try a.alloc(f64, t * p * p);
    @memset(D, 0);
    for (0..k) |j| {
        const d = D[j * p * p ..][0 .. p * p];
        for (0..k) |r| {
            d[(r + 1) * p] = sxx[r * k + j];
            d[r + 1] = sxx[r * k + j];
        }
        d[0] = 2 * phib[j];
    }
    for (0..k) |j| {
        const d = D[(k + j) * p * p ..][0 .. p * p];
        d[(j + 1) * p + j + 1] = 1;
        d[(j + 1) * p] = beta[j];
        d[j + 1] = beta[j];
        d[0] = beta[j] * beta[j];
    }
    D[2 * k * p * p] = 1;
    for (1..k) |r| for (0..r) |c| {
        const d = D[(2 * k + 1 + covIndex(k, r, c)) * p * p ..][0 .. p * p];
        d[(r + 1) * p + c + 1] = 1;
        d[(c + 1) * p + r + 1] = 1;
        d[(r + 1) * p] = beta[c];
        d[r + 1] = beta[c];
        d[(c + 1) * p] = beta[r];
        d[c + 1] = beta[r];
        d[0] = 2 * beta[r] * beta[c];
    };
    // Information (n/2) tr(S^-1 D_i S^-1 D_j); M_i = S^-1 D_i.
    const n = g.n;
    const M = try a.alloc(f64, t * p * p);
    for (0..t) |q| {
        const d = D[q * p * p ..][0 .. p * p];
        const m = M[q * p * p ..][0 .. p * p];
        for (0..p) |r| for (0..p) |c| {
            var sum: f64 = 0;
            for (0..p) |l| sum += Sinv[r * p + l] * d[l * p + c];
            m[r * p + c] = sum;
        };
    }
    const info = try a.alloc(f64, t * t);
    for (0..t) |q1| for (0..t) |q2| {
        const m1 = M[q1 * p * p ..][0 .. p * p];
        const m2 = M[q2 * p * p ..][0 .. p * p];
        var tr: f64 = 0;
        for (0..p) |r| for (0..p) |c| {
            tr += m1[r * p + c] * m2[c * p + r];
        };
        info[q1 * t + q2] = n / 2 * tr;
    };
    const acov = (try inverse(a, info, t)) orelse return null;
    const se = try a.alloc(f64, t);
    for (0..t) |q| se[q] = @sqrt(acov[q * t + q]);
    // Standardized values and their analytic gradients.
    const v = S[0];
    const dv = try a.alloc(f64, t);
    for (0..t) |q| dv[q] = D[q * p * p];
    const stdv = try a.alloc(f64, t);
    const std_se = try a.alloc(f64, t);
    const grad = try a.alloc(f64, t);
    for (0..t) |q| {
        @memset(grad, 0);
        var is_fixed = false;
        if (q < k) {
            const j = q;
            const phi = theta[k + j];
            stdv[q] = beta[j] * @sqrt(phi) / @sqrt(v);
            grad[j] += @sqrt(phi / v);
            grad[k + j] += beta[j] / (2 * @sqrt(phi * v));
            for (0..t) |r| grad[r] -= 0.5 * beta[j] * @sqrt(phi) * std.math.pow(f64, v, -1.5) * dv[r];
        } else if (q < 2 * k) {
            stdv[q] = 1;
            is_fixed = true;
        } else if (q == 2 * k) {
            stdv[q] = psi / v;
            grad[2 * k] += 1 / v;
            for (0..t) |r| grad[r] -= psi / (v * v) * dv[r];
        } else {
            // Recover (r, c) of this covariance.
            var r: usize = 1;
            var c: usize = 0;
            outer: for (1..k) |rr| for (0..rr) |cc| if (2 * k + 1 + covIndex(k, rr, cc) == q) {
                r = rr;
                c = cc;
                break :outer;
            };
            const pa = theta[k + r];
            const pb = theta[k + c];
            const f = theta[q];
            stdv[q] = f / @sqrt(pa * pb);
            grad[q] = 1 / @sqrt(pa * pb);
            grad[k + r] = -0.5 * f * std.math.pow(f64, pa, -1.5) / @sqrt(pb);
            grad[k + c] = -0.5 * f * std.math.pow(f64, pb, -1.5) / @sqrt(pa);
        }
        if (is_fixed) {
            std_se[q] = std.math.nan(f64);
            continue;
        }
        var var_s: f64 = 0;
        for (0..t) |r| for (0..t) |c| {
            var_s += grad[r] * acov[r * t + c] * grad[c];
        };
        std_se[q] = @sqrt(var_s);
    }
    // Baseline (independence) ML function value: sum log s_ii - log |S|.
    var logdet: f64 = 0;
    {
        // log|S| via the LU-free route: |S| = 1/|S^-1| is avoided; use a
        // Cholesky factor of S (positive definite was required above).
        const L = try a.dupe(f64, S);
        for (0..p) |j| {
            var d = L[j * p + j];
            for (0..j) |l| d -= L[j * p + l] * L[j * p + l];
            if (!(d > 0)) return null;
            const r = @sqrt(d);
            L[j * p + j] = r;
            logdet += 2 * @log(r);
            for (j + 1..p) |i| {
                var x = L[i * p + j];
                for (0..j) |l| x -= L[i * p + l] * L[j * p + l];
                L[i * p + j] = x / r;
            }
        }
    }
    var base: f64 = -logdet;
    for (0..p) |j| base += @log(S[j * p + j]);
    return .{ .k = k, .theta = theta, .se = se, .std = stdv, .std_se = std_se, .total_y = v, .baseline_f = base };
}

// ---------------------------------------------------------------- listing

fn pad(a: A, out: *Out, text: []const u8, w: usize, right: bool) !void {
    if (right) try out.appendNTimes(a, ' ', w -| text.len);
    try out.appendSlice(a, text);
    if (!right) try out.appendNTimes(a, ' ', w -| text.len);
}
fn centered(a: A, out: *Out, text: []const u8, w: usize) !void {
    try out.appendNTimes(a, ' ', (w -| text.len) / 2);
    try out.appendSlice(a, text);
    try out.append(a, '\n');
}
fn fixed(a: A, x: f64, d: usize) ![]const u8 {
    if (std.math.isNan(x)) return ".";
    return switch (d) {
        1 => std.fmt.allocPrint(a, "{d:.1}", .{x}),
        4 => std.fmt.allocPrint(a, "{d:.4}", .{x}),
        else => std.fmt.allocPrint(a, "{d:.5}", .{x}),
    };
}
/// t value field (reference runs): 4 decimals below 100 in magnitude, 1
/// decimal from 100 up to 99999.9 (92.2965, -93.0743, 138.6, -139.4,
/// 5797.0, -93377.8), none from 1E5 (127878, 199854, 1278783); positive
/// values below 0.01 keep 3 significant digits (0.00405, 0.000405).
/// Rounding bands at the switches, negative |t| < 0.01 or >= 1E5, |t| <
/// 1E-4 and |t| >= 1E7 are unverified (null).
fn tValue(a: A, x: f64) !?[]const u8 {
    const m = @abs(x);
    if (x == 0) return "0";
    if (m >= 0.01 and m < 99.99995) return try fixed(a, x, 4);
    if (m >= 100 and m < 99999.95) return try fixed(a, x, 1);
    // Signs are symmetric (reference: -273051, -2373450, -0.00162).
    if (m >= 100000 and m < 9999999.5) return try std.fmt.allocPrint(a, "{d:.0}", .{x});
    if (m >= 0.001 and m < 0.0099995) return try std.fmt.allocPrint(a, "{d:.5}", .{x});
    if (m >= 0.0001 and m < 0.00099995) return try std.fmt.allocPrint(a, "{d:.6}", .{x});
    return null;
}
/// An estimate cell: an exact zero prints as 0 (reference run: a zero
/// exogenous covariance, `_Add6 0 0.30151 0 1.0000`).
fn est5(a: A, x: f64) ![]const u8 {
    return if (x == 0) "0" else (try small5(a, x)).?;
}
/// The 10-column estimate / standard error field (reference runs with
/// NOBS= up to 1E9): 5 decimals from 0.001, 7 decimals from 1E-5
/// (0.0007360, 0.0000102), a 6-digit mantissa below (7.72385E-6,
/// 7.72385E-7). Negative values below 0.001, the rounding bands at the
/// switches and values below 1E-9 are unverified (null).
fn small5(a: A, x: f64) !?[]const u8 {
    const m = @abs(x);
    if (std.math.isNan(x) or m >= 0.001) return try fixed(a, x, 5);
    // Negative values keep the 7-decimal form (reference: -0.0004882);
    // negative E-notation values are unverified.
    if (m >= 1e-5 and m < 0.000995) return try std.fmt.allocPrint(a, "{d:.7}", .{x});
    if (x < 0 or x < 1e-9) return null;
    if (x >= 0.000995 or x >= 9.95e-6) return null;
    var e: i32 = 0;
    var mant = x;
    while (mant < 1) : (e += 1) mant *= 10;
    // Trailing zeros of the mantissa are dropped (reference: 4.1853E-7
    // beside 7.72385E-6); a mantissa without decimals left is unverified.
    var digits: []const u8 = try std.fmt.allocPrint(a, "{d:.5}", .{mant});
    if (std.mem.startsWith(u8, digits, "10.")) return null;
    digits = std.mem.trimEnd(u8, digits, "0");
    if (digits[digits.len - 1] == '.') return null;
    return try std.fmt.allocPrint(a, "{s}E-{d}", .{ digits, e });
}
/// R-Square field: 4 decimals from 0.01, 3 significant digits from 1E-4,
/// a 4-digit mantissa below (reference: 2.383E-7); rounding bands at the
/// switches are unverified (null).
fn rsqText(a: A, x: f64) !?[]const u8 {
    if (x >= 0.01 or x == 0) return try fixed(a, x, 4);
    // 3 significant digits from 1E-4 (reference: 0.00238, 0.000214).
    if (x >= 0.001 and x < 0.0099995) return try std.fmt.allocPrint(a, "{d:.5}", .{x});
    if (x >= 0.0001 and x < 0.00099995) return try std.fmt.allocPrint(a, "{d:.6}", .{x});
    if (x < 1e-9 or x >= 1e-4) return null;
    var e: i32 = 0;
    var mant = x;
    while (mant < 1) : (e += 1) mant *= 10;
    const digits = try std.fmt.allocPrint(a, "{d:.3}", .{mant});
    if (std.mem.startsWith(u8, digits, "10.")) return null;
    return try std.fmt.allocPrint(a, "{s}E-{d}", .{ digits, e });
}
fn pvalue(a: A, p: f64) ![]const u8 {
    if (std.math.isNan(p)) return ".";
    if (p < 0.0001) return "<.0001";
    return fixed(a, p, 4);
}

const Ctx = struct {
    a: A,
    out: *Out,
    s: Spec,
    ds: *Dataset,
    by_row: ?[]const Value,
    titles: ?*const @import("../sql.zig").Titles,
    first: *bool,

    fn name(self: Ctx, c: usize) []const u8 {
        return self.ds.columns.items[c].name;
    }
    /// A model table title (reference runs, STAT-CALIS-006): with a MODEL
    /// statement `Model i. ` prefixes the title; with a label a first line
    /// `Model i. label` comes above the plain title. Both lines are
    /// centered in max(w, label line + 1, title) (fitted to labels of 12,
    /// 17, 19 and 67 characters over every CALIS table).
    fn title(self: Ctx, text: []const u8, w: usize) !void {
        const a = self.a;
        const num = self.s.model orelse return centered(a, self.out, text, w);
        if (self.s.model_label) |l| {
            const first = try std.fmt.allocPrint(a, "Model {d}. {s}", .{ num, l });
            const w2 = @max(w, first.len + 1, text.len);
            try centered(a, self.out, first, w2);
            return centered(a, self.out, text, w2);
        }
        try centered(a, self.out, try std.fmt.allocPrint(a, "Model {d}. {s}", .{ num, text }), w);
    }
    fn page(self: Ctx, subtitle: []const u8) !void {
        const a = self.a;
        if (!self.first.*) if (self.titles) |titles| {
            const before = self.out.items.len;
            try titles.emitTitles(a, self.out);
            if (self.out.items.len > before) try self.out.insert(a, before, '\n');
        };
        self.first.* = false;
        if (self.by_row) |row| {
            // The shared BY line is centered; the reference listings
            // (OPTIONS NOCENTER) print it at column 1.
            var line: Out = .empty;
            try by.appendLine(a, &line, self.ds, row, self.s.by_cols);
            const text = std.mem.trim(u8, line.items, " \n");
            if (text.len > 0) try self.out.print(a, "\n{s}\n", .{text});
            try self.out.append(a, '\n');
        } else try self.out.append(a, '\n');
        try self.out.print(a, "The CALIS Procedure\n{s} Structure Analysis: {s}\n", .{ if (self.s.corr) "Correlation" else "Covariance", subtitle });
    }
};

/// Fails loud when a value would not fit its verified column width.
fn fits(text: []const u8, w: usize) bool {
    return text.len <= w;
}

const Row = struct { cells: []const []const u8 };

/// N as printed in the listing: an integer, or the NOBS= value as given
/// (reference run: `N Obs Used 20.7`).
fn nText(a: A, cx: proc.ProcCtx, v: f64) diag.Error![]const u8 {
    if (v == @trunc(v)) return std.fmt.allocPrint(a, "{d}", .{@as(u64, @intFromFloat(v))});
    const text = try std.fmt.allocPrint(a, "{d}", .{v});
    if (text.len > 8) return gap(cx, 0, "a NOBS= value with more than 8 printed characters is not verified", .{});
    return text;
}

/// Every gap check of the full listing, before anything is printed.
fn checks(cx: proc.ProcCtx, c: Ctx, g: Group, f: Fit) diag.Error!void {
    const a = c.a;
    const s = c.s;
    const k = s.xs.len;
    const p = k + 1;
    for (0..f.nparm()) |q| {
        for ([_]f64{ f.theta[q], f.se[q], f.std[q], f.std_se[q] }) |x| if (!fits(try fixed(a, x, 5), 10)) return gap(cx, 0, "an estimate or standard error wider than the verified 10-column field is not verified", .{});
        for ([_]f64{ f.theta[q] / f.se[q], f.std[q] / f.std_se[q] }) |x| if (!std.math.isNan(x) and (try tValue(a, x)) == null) return gap(cx, 0, "a t value of {d} is outside the verified listing field forms", .{x});
        for ([_]f64{ f.se[q], f.std[q], f.std_se[q] }) |x| if (x != 0 and (try small5(a, x)) == null) return gap(cx, 0, "an estimate or standard error of {e} is outside the verified listing field forms", .{x});
        // Reference runs: SAS starts a parameter estimate below 0.001 at
        // 0.001 and iterates (GCONV2), Initial Estimates STAT-CALIS-020.
        if (f.theta[q] != 0 and @abs(f.theta[q]) < 0.001) return gap(cx, 0, "a parameter estimate below 0.001 in magnitude (SAS starts it at 0.001 and iterates, STAT-CALIS-017/-020) is not implemented", .{});
    }
    if (s.corr) {
        // Raw Residual Matrix: verified for p <= 4 (p = 7 adds a residual
        // distribution page, STAT-CALIS-026) and without line wrapping.
        if (p > 4) return gap(cx, 0, "the CORR analysis with more than 4 variables (residual distribution, STAT-CALIS-026) is not implemented", .{});
        if (residualWidths(c).total > 100) return gap(cx, 0, "a residual matrix wider than 100 columns (line wrapping) is not verified", .{});
    }
    // Reference runs: an error variance of 0.00717 makes SAS start it at
    // 0.01 and iterate (GCONV2, STAT-CALIS-017); 0.01459 (CORR) and 0.02
    // start at the closed form.
    if (f.theta[2 * k] < 0.015 and !(s.corr and f.theta[2 * k] >= 0.0145)) return gap(cx, 0, "an error variance below 0.015 (SAS starts it at 0.01 and iterates, STAT-CALIS-017) is not verified against SAS output", .{});
    const N = g.nobs;
    _ = try nText(a, cx, N);
    if ((try rsqText(a, 1 - f.theta[2 * k] / f.total_y)) == null) return gap(cx, 0, "an R-square between 0 and 0.01 outside the verified forms is not verified", .{});
}

const ResW = struct { label: usize, col: usize, total: usize };
/// Raw Residual Matrix widths: label = longest name, column = max(9,
/// longest + 2) (reference runs, names of 1, 4/12, 5, 6/7/8, 9 characters).
fn residualWidths(c: Ctx) ResW {
    var l: usize = c.name(c.s.y).len;
    for (c.s.xs) |x| l = @max(l, c.name(x).len);
    const w = @max(9, l + 2);
    return .{ .label = l, .col = w, .total = l + (c.s.xs.len + 1) * w };
}

/// Pages 1-2, then (when `fit` is non-null) the estimation pages.
fn render(cx: proc.ProcCtx, c: Ctx, g: Group, fit_: ?Fit, pages: enum { first, two, all }) diag.Error!void {
    const a = c.a;
    const out = c.out;
    const s = c.s;
    const k = s.xs.len;
    const p = k + 1;
    for (g.mean) |m| if (!fits(try fixed(a, m, 5), 10)) return gap(cx, 0, "a mean wider than the verified 10-column field is not verified", .{});
    for (0..p) |m| if (!fits(try fixed(a, @sqrt(g.cov[m * p + m]), 5), 10)) return gap(cx, 0, "a standard deviation wider than the verified 10-column field is not verified", .{});
    if (fit_) |f| try checks(cx, c, g, f);
    // ---- page 1: Model and Initial Values
    try c.page("Model and Initial Values");
    {
        const dname = blk: {
            const upper = try std.ascii.allocUpperString(a, s.data_name);
            break :blk if (std.mem.indexOfScalar(u8, upper, '.') == null) try std.fmt.allocPrint(a, "WORK.{s}", .{upper}) else upper;
        };
        // NOBS= different from the data N: "N Obs in Dataset" / "N Obs
        // Used" (reference runs, raw and TYPE=COV input).
        const split = g.data_n != null;
        const rows = [_][2][]const u8{
            .{ "Data Set", dname },
            .{ "N Records Read", try std.fmt.allocPrint(a, "{d}", .{g.read}) },
            .{ "N Records Used", try std.fmt.allocPrint(a, "{d}", .{g.used}) },
            .{ if (split) "N Obs in Dataset" else "N Obs", try nText(a, cx, g.data_n orelse g.nobs) },
            .{ if (split) "N Obs Used" else "", try nText(a, cx, g.nobs) },
            .{ if (s.model != null) "Model" else "", if (s.model) |m| try std.fmt.allocPrint(a, "Model {d}", .{m}) else "" },
            .{ if (s.model_label != null) "Model Label" else "", s.model_label orelse "" },
            .{ "Model Type", "PATH" },
            .{ "Analysis", if (s.corr) "Correlations" else "Covariances" },
        };
        var vw: usize = 0;
        for (rows) |r| vw = @max(vw, r[1].len);
        const w = 16 + 4 + vw;
        try out.append(a, '\n');
        try centered(a, out, "Modeling Information", w);
        try centered(a, out, "Maximum Likelihood Estimation", w);
        try out.append(a, '\n');
        for (rows) |r| {
            // TYPE=COV/CORR input lists no record counts (reference runs).
            if (s.typed and std.mem.startsWith(u8, r[0], "N Records")) continue;
            if (r[0].len == 0) continue;
            try pad(a, out, r[0], 20, false);
            try pad(a, out, r[1], vw, false);
            try out.append(a, '\n');
        }
    }
    {
        // Variables in the Model: names sorted case-insensitively.
        const exo = try a.dupe([]const u8, blk: {
            const names = try a.alloc([]const u8, k);
            for (s.xs, names) |col, *n| n.* = c.name(col);
            break :blk names;
        });
        std.mem.sort([]const u8, exo, {}, struct {
            fn lt(_: void, x: []const u8, y: []const u8) bool {
                return std.ascii.lessThanIgnoreCase(x, y);
            }
        }.lt);
        const exo_text = try std.mem.join(a, "  ", exo);
        const endo_text = c.name(s.y);
        const vw = @max(12, 1 + @max(exo_text.len, endo_text.len));
        const cw = 27 + vw;
        try out.appendSlice(a, "\n\n");
        try c.title("Variables in the Model", cw);
        try out.append(a, '\n');
        const lines = [_][3][]const u8{ .{ "Endogenous", "Manifest", endo_text }, .{ "", "Latent", "" }, .{ "Exogenous", "Manifest", exo_text }, .{ "", "Latent", "" } };
        for (lines) |l| {
            try pad(a, out, l[0], 14, false);
            try pad(a, out, l[1], 12, false);
            try out.append(a, ' ');
            try pad(a, out, l[2], vw - 1, false);
            try out.append(a, '\n');
        }
        try out.append(a, '\n');
        try centered(a, out, "Number of Endogenous Variables = 1", cw);
        try centered(a, out, try std.fmt.allocPrint(a, "Number of Exogenous Variables  = {d}", .{k}), cw);
    }
    // The initial tables print '.' only (no estimates used).
    try paramTables(c, fit_ orelse .{ .k = k, .theta = &.{}, .se = &.{}, .std = &.{}, .std_se = &.{}, .total_y = 0, .baseline_f = 0 }, .initial);
    if (pages == .first) return;
    // ---- page 2: Descriptive Statistics
    try c.page("Descriptive Statistics");
    {
        const order = struct {
            items: []const usize,
        }{ .items = try statsOrder(c) };
        var nw: usize = 8;
        for (order.items) |m| nw = @max(nw, c.name(modelColumn(s, m)).len);
        const w = nw + 28;
        try out.append(a, '\n');
        try centered(a, out, "Simple Statistics", w);
        try out.appendSlice(a, " \n");
        try out.appendNTimes(a, ' ', (nw - 8) / 2);
        try pad(a, out, "Variable", nw - (nw - 8) / 2, false);
        try out.appendSlice(a, "          Mean       Std Dev\n\n");
        for (order.items) |m| {
            try pad(a, out, c.name(modelColumn(s, m)), nw, false);
            // An exact zero mean prints as 0 (reference run, TYPE=COV
            // without MEAN).
            try pad(a, out, if (g.mean[m] == 0) "0" else try fixed(a, g.mean[m], 5), 14, true);
            // A constant variable's Std Dev prints as 0 (reference run).
            const sd = @sqrt(g.cov[m * p + m]);
            try pad(a, out, if (sd == 0) "0" else try fixed(a, sd, 5), 14, true);
            try out.append(a, '\n');
        }
    }
    const f = fit_ orelse return;
    // ---- page 3: Optimization start. In a saturated model the start
    // values (observed moments) reproduce S exactly: the objective and its
    // gradient are identically zero (SAS prints rounding residue there).
    try c.page("Optimization");
    try literal(a, out,
        \\
        \\        Initial Estimation Methods
        \\
        \\       1    Observed Moments of Variables
        \\       2    McDonald Method              @
        \\       3    Two-Stage Least Squares      @
        \\
        \\
        \\
    );
    // The Parameter column widens to the longest name (reference run,
    // names of 12 and 31 characters); titles centered in 38 + width.
    const pw = parmWidth(s);
    try centered(a, out, "Optimization Start", 38 + pw);
    try centered(a, out, "Parameter Estimates", 38 + pw);
    try out.appendSlice(a, " \n    N    ");
    try pad(a, out, "Parameter", pw, false);
    try out.appendSlice(a, "      Estimate      Gradient\n\n");
    for (s.order, 0..) |q, d| {
        try out.print(a, "{d:>5}    ", .{d + 1});
        try pad(a, out, s.names[q], pw, false);
        try pad(a, out, try est5(a, f.theta[q]), 14, true);
        try out.appendSlice(a, "             0\n");
    }
    // Reference runs: 8 leading blanks, one more per two extra columns.
    try out.append(a, '\n');
    try out.appendNTimes(a, ' ', 8 + (pw - 9) / 2);
    try out.appendSlice(a, "Value of Objective Function = 0\n");
    // ---- page 4: Levenberg-Marquardt (the CALIS default below 40
    // parameters, nloptions.zig). Zero iterations: the start satisfies
    // ABSGCONV; the call counts are those of every such reference run.
    try c.page("Optimization");
    try literal(a, out, try std.fmt.allocPrint(a,
        \\
        \\Levenberg-Marquardt Optimization
        \\
        \\Scaling Update of More (1978)
        \\
        \\Parameter Estimates             {d:>8}
        \\Functions (Observations)        {d:>8}
        \\
        \\                                             Optimization Start
        \\
        \\Active Constraints                                  0  Objective Function                                  0
        \\Max Abs Gradient Element                            0  Radius                                              1
        \\
        \\                                            Optimization Results
        \\
        \\Iterations                                          0  Function Calls                                      4
        \\Jacobian Calls                                      1  Active Constraints                                  0
        \\Objective Function                                  0  Max Abs Gradient Element                            0
        \\Lambda                                              0  Actual Over Pred Change                             0
        \\Radius                                              1                                                       @
        \\
        \\Convergence criterion (ABSGCONV=0.00001) satisfied.                                               @
        \\
    , .{ f.nparm(), p * (p + 1) / 2 }));
    // ---- page 5: Fit Summary (df = 0 throughout).
    try c.page("Maximum Likelihood Estimation");
    {
        const N = g.nobs;
        const n = g.n;
        const t: f64 = @floatFromInt(f.nparm());
        const pf: f64 = @floatFromInt(p);
        const df0 = p * (p - 1) / 2;
        const chi0 = n * f.baseline_f;
        const dot = ".";
        const rows = [_][3][]const u8{
            // A fractional NOBS= prints rounded here (reference: 20.7 -> 21).
            .{ "Modeling Info", "Number of Observations", try std.fmt.allocPrint(a, "{d:.0}", .{N}) },
            .{ "", "Number of Variables", try std.fmt.allocPrint(a, "{d}", .{p}) },
            .{ "", "Number of Moments", try std.fmt.allocPrint(a, "{d}", .{p * (p + 1) / 2}) },
            .{ "", "Number of Parameters", try std.fmt.allocPrint(a, "{d}", .{f.nparm()}) },
            .{ "", "Number of Active Constraints", "0" },
            .{ "", "Baseline Model Function Value", try fixed(a, f.baseline_f, 4) },
            .{ "", "Baseline Model Chi-Square", try fixed(a, chi0, 4) },
            .{ "", "Baseline Model Chi-Square DF", try std.fmt.allocPrint(a, "{d}", .{df0}) },
            .{ "", "Pr > Baseline Model Chi-Square", try pvalue(a, logit.chiTail(chi0, df0)) },
            .{ "Absolute Index", "Fit Function", "0.0000" },
            .{ "", "Chi-Square", "0.0000" },
            .{ "", "Chi-Square DF", "0" },
            .{ "", "Pr > Chi-Square", dot },
            .{ "", "Z-Test of Wilson & Hilferty", dot },
            .{ "", "Hoelter Critical N", dot },
            .{ "", "Root Mean Square Residual (RMR)", "0.0000" },
            .{ "", "Standardized RMR (SRMR)", "0.0000" },
            .{ "", "Goodness of Fit Index (GFI)", "1.0000" },
            .{ "Parsimony Index", "Adjusted GFI (AGFI)", dot },
            .{ "", "Parsimonious GFI", "0.0000" },
            .{ "", "RMSEA Estimate", dot },
            .{ "", "Probability of Close Fit", dot },
            // ECVI = F + 2t/(n - p - 1), n the fit multiplier (reference
            // runs N = 6, 12, 14, VARDEF=N/WGT); missing when n - p - 1 <= 0
            // (reference runs N = 3, 4, 5).
            .{ "", "ECVI Estimate", if (n - pf - 1 > 0) try fixed(a, 2 * t / (n - pf - 1), 4) else dot },
            // Without an ECVI estimate SAS drops both limit rows (reference
            // runs N = 3, 4).
            .{ if (n - pf - 1 > 0) "" else "-", "ECVI Lower 90% Confidence Limit", dot },
            .{ if (n - pf - 1 > 0) "" else "-", "ECVI Upper 90% Confidence Limit", dot },
            .{ "", "Akaike Information Criterion", try fixed(a, 2 * t, 4) },
            .{ "", "Bozdogan CAIC", try fixed(a, t * (@log(N) + 1), 4) },
            .{ "", "Schwarz Bayesian Criterion", try fixed(a, t * @log(N), 4) },
            .{ "", "McDonald Centrality", "1.0000" },
            // CFI = 1 - max(chi - df, 0) / max(chi - df, chi0 - df0, 0): 0/0
            // (missing) when the baseline chi-square does not exceed its df
            // (reference run, baseline chi-square 0.5268 on 1 df).
            .{ "Incremental Index", "Bentler Comparative Fit Index", if (chi0 > @as(f64, @floatFromInt(df0))) "1.0000" else dot },
            .{ "", "Bentler-Bonett NFI", "1.0000" },
            .{ "", "Bentler-Bonett Non-normed Index", dot },
            .{ "", "Bollen Normed Index Rho1", dot },
            .{ "", "Bollen Non-normed Index Delta2", "1.0000" },
            .{ "", "James et al. Parsimonious NFI", "0.0000" },
        };
        // The value column widens to the longest value and the title
        // re-centres (reference run NOBS=1E9: 3712150196.3339).
        var vw: usize = 10;
        for (rows) |r| if (!std.mem.eql(u8, r[0], "-")) {
            vw = @max(vw, r[2].len);
        };
        try out.append(a, '\n');
        try centered(a, out, "Fit Summary", 56 + vw);
        try out.append(a, '\n');
        for (rows) |r| {
            if (std.mem.eql(u8, r[0], "-")) continue;
            try pad(a, out, r[0], 21, false);
            try pad(a, out, r[1], 35, false);
            try pad(a, out, r[2], vw, true);
            try out.append(a, '\n');
        }
    }
    // ---- CORR: Raw Residual Matrix page (exact zeros: saturated model).
    if (s.corr) {
        try c.page("Maximum Likelihood Estimation");
        const rw = residualWidths(c);
        try out.append(a, '\n');
        try centered(a, out, "Raw Residual Matrix", rw.total);
        try out.appendSlice(a, " \n");
        try out.appendNTimes(a, ' ', rw.label);
        // Rows and columns in Simple Statistics order (data or VAR order;
        // reference runs `path x <=== y z`, `var z y x`).
        const order = try statsOrder(c);
        for (order) |m| try pad(a, out, c.name(modelColumn(s, m)), rw.col, true);
        try out.appendSlice(a, "\n\n");
        for (order) |r| {
            try pad(a, out, c.name(modelColumn(s, r)), rw.label, false);
            for (0..p) |_| try pad(a, out, "0.0000", rw.col, true);
            try out.append(a, '\n');
        }
        try literal(a, out,
            \\
            \\Average Absolute Residual                                0
            \\Average Off-diagonal Absolute Residual                   0
            \\
        );
    }
    // ---- page 6: estimates
    try c.page("Maximum Likelihood Estimation");
    try paramTables(c, f, .final);
    {
        var nw: usize = 8;
        nw = @max(nw, c.name(s.y).len);
        const w = nw + 40;
        try out.appendSlice(a, "\n\n");
        try c.title("Squared Multiple Correlations", w);
        try out.appendSlice(a, " \n");
        try out.appendNTimes(a, ' ', nw);
        try out.appendSlice(a, "         Error         Total\n");
        try pad(a, out, "Variable", nw, false);
        try out.appendSlice(a, "      Variance      Variance    R-Square\n\n");
        const psi = f.theta[2 * k];
        try pad(a, out, c.name(s.y), nw, false);
        try pad(a, out, try fixed(a, psi, 5), 14, true);
        try pad(a, out, try fixed(a, f.total_y, 5), 14, true);
        try pad(a, out, (try rsqText(a, 1 - psi / f.total_y)).?, 12, true);
        try out.append(a, '\n');
    }
    // ---- page 7: standardized
    try c.page("Maximum Likelihood Estimation");
    try paramTables(c, f, .standardized);
}

/// Appends a listing literal; a '@' before a newline keeps the trailing
/// blanks SAS pads those lines with (editors strip them from source).
fn literal(a: A, out: *Out, text: []const u8) !void {
    for (text, 0..) |ch, i| {
        if (ch == '@' and i + 1 < text.len and text[i + 1] == '\n') continue;
        try out.append(a, ch);
    }
}

/// Model indices ([y, xs]) in Simple Statistics order: VAR order, else
/// data set order.
fn statsOrder(c: Ctx) ![]const usize {
    const s = c.s;
    var order: std.ArrayList(usize) = .empty;
    if (s.var_list) |vl| {
        for (vl) |col| try order.append(c.a, modelIndex(s, col));
    } else {
        for (0..c.ds.columns.items.len) |col| if (col == s.y or std.mem.indexOfScalar(usize, s.xs, col) != null) try order.append(c.a, modelIndex(s, col));
    }
    return order.items;
}
fn modelIndex(s: Spec, col: usize) usize {
    if (col == s.y) return 0;
    return 1 + std.mem.indexOfScalar(usize, s.xs, col).?;
}
fn modelColumn(s: Spec, m: usize) usize {
    return if (m == 0) s.y else s.xs[m - 1];
}
/// Width of the Parameter column of the PATH and Optimization Start
/// tables: 9 or the longest path parameter name (reference runs).
fn parmWidth(s: Spec) usize {
    var w: usize = 9;
    for (s.path_names) |n| w = @max(w, n.len);
    return w;
}
/// Path positions of the exogenous variables in data set order, or in VAR
/// order when a VAR statement is given: SAS lists (and numbers) exogenous
/// variances and covariances in that order, not in PATH order (reference
/// runs `path y <=== z x` and `var z x y; path y <=== x z`).
fn exoOrder(a: A, s: Spec) ![]usize {
    const ex = try a.alloc(usize, s.xs.len);
    for (ex, 0..) |*e, j| e.* = j;
    const keys = try a.alloc(usize, s.xs.len);
    for (s.xs, keys) |c, *k| k.* = if (s.var_list) |vl| std.mem.indexOfScalar(usize, vl, c).? else c;
    std.mem.sort(usize, ex, @as([]const usize, keys), struct {
        fn lt(ks: []const usize, l: usize, r: usize) bool {
            return ks[l] < ks[r];
        }
    }.lt);
    return ex;
}
const Kind = enum { initial, final, standardized };

fn paramTables(c: Ctx, f: Fit, kind: Kind) !void {
    const a = c.a;
    const out = c.out;
    const s = c.s;
    const k = s.xs.len;
    const prefix: []const u8 = switch (kind) {
        .initial => "Initial Estimates for ",
        .final => "",
        .standardized => "Standardized Results for ",
    };
    const extra: usize = if (kind == .initial) 0 else 38; // Error, t Value, Pr > |t|
    // PATH table.
    const w1: usize = @max(4, c.name(s.y).len);
    var w2: usize = 4;
    for (s.xs) |x| w2 = @max(w2, c.name(x).len);
    const span = w1 + 12 + w2;
    const pw = parmWidth(s);
    {
        const w = span + 4 + pw + 4 + 10 + extra;
        try out.appendSlice(a, if (kind == .initial) "\n\n" else "\n");
        try c.title(try std.fmt.allocPrint(a, "{s}PATH List", .{prefix}), w);
        try out.appendSlice(a, " \n");
        if (kind != .initial) {
            try out.appendNTimes(a, ' ', span + 4 + pw + 4 + 10 + 6);
            try out.appendSlice(a, "Standard\n");
        }
        const dashes = span - 4;
        try out.appendNTimes(a, '-', dashes / 2);
        try out.appendSlice(a, "Path");
        try out.appendNTimes(a, '-', dashes - dashes / 2);
        try out.appendSlice(a, "    ");
        try pad(a, out, "Parameter", pw, false);
        try out.appendSlice(a, "      Estimate");
        if (kind != .initial) try out.appendSlice(a, "         Error     t Value    Pr > |t|");
        try out.appendSlice(a, "\n\n");
        for (0..k) |j| {
            try pad(a, out, c.name(s.y), w1 + 4, false);
            try out.appendSlice(a, "<===    ");
            try pad(a, out, c.name(s.xs[j]), w2 + 4, false);
            try cells(c, f, kind, j, pw);
        }
    }
    // Variance table.
    {
        var vw: usize = 8;
        vw = @max(vw, c.name(s.y).len);
        for (s.xs) |x| vw = @max(vw, c.name(x).len);
        const w = 9 + 4 + vw + 4 + 9 + 4 + 10 + extra;
        try out.appendSlice(a, "\n\n");
        try c.title(try std.fmt.allocPrint(a, "{s}Variance Parameters", .{prefix}), w);
        try out.appendSlice(a, " \n");
        try out.appendSlice(a, "Variance");
        if (kind != .initial) {
            try out.appendNTimes(a, ' ', 9 + 4 + vw + 4 + 9 + 4 + 10 + 6 - 8);
            try out.appendSlice(a, "Standard");
        }
        try out.appendSlice(a, "\nType         ");
        try pad(a, out, "Variable", vw, false);
        try out.appendSlice(a, "    Parameter      Estimate");
        if (kind != .initial) try out.appendSlice(a, "         Error     t Value    Pr > |t|");
        try out.appendSlice(a, "\n\n");
        // Rows in layout order; the type label prints where it changes
        // (reference runs `pvar y = ev, x = vx`, `pvar x y = vx`).
        var prev: ?bool = null;
        for (s.var_rows) |q| {
            const is_err = q == 2 * k;
            const label: []const u8 = if (prev != null and prev.? == is_err) "" else if (is_err) "Error" else "Exogenous";
            prev = is_err;
            try pad(a, out, label, 13, false);
            try pad(a, out, c.name(if (is_err) s.y else s.xs[q - k]), vw + 4, false);
            try cells(c, f, kind, q, 9);
        }
        if (kind == .initial and anyAdd(s, s.var_rows)) try out.appendSlice(a, "\nNOTE: Parameters with prefix '_Add' are added by PROC CALIS.\n");
    }
    if (k < 2) return;
    {
        // Var1 and Var2 columns are sized separately (reference run: Var1
        // `zz`, Var2 `longername10`).
        var cw1: usize = 4;
        var cw2: usize = 4;
        for (s.cov_rows) |r| {
            cw1 = @max(cw1, c.name(r.v1).len);
            cw2 = @max(cw2, c.name(r.v2).len);
        }
        const w = cw1 + 4 + cw2 + 4 + 9 + 4 + 10 + extra;
        try out.appendSlice(a, "\n\n");
        try c.title(try std.fmt.allocPrint(a, "{s}Covariances Among Exogenous Variables", .{prefix}), w);
        try out.appendSlice(a, " \n");
        if (kind != .initial) {
            try out.appendNTimes(a, ' ', cw1 + 4 + cw2 + 4 + 9 + 4 + 10 + 6);
            try out.appendSlice(a, "Standard\n");
        }
        try pad(a, out, "Var1", cw1 + 4, false);
        try pad(a, out, "Var2", cw2 + 4, false);
        try out.appendSlice(a, "Parameter      Estimate");
        if (kind != .initial) try out.appendSlice(a, "         Error     t Value    Pr > |t|");
        try out.appendSlice(a, "\n\n");
        var qs: std.ArrayList(usize) = .empty;
        for (s.cov_rows) |r| {
            try pad(a, out, c.name(r.v1), cw1 + 4, false);
            try pad(a, out, c.name(r.v2), cw2 + 4, false);
            try cells(c, f, kind, r.q, 9);
            try qs.append(a, r.q);
        }
        // Reference run `pcov x z = cxz`: no NOTE without an _Add row.
        if (kind == .initial and anyAdd(s, qs.items)) try out.appendSlice(a, "\nNOTE: Parameters with prefix '_Add' are added by PROC CALIS.\n");
    }
}

fn anyAdd(s: Spec, qs: []const usize) bool {
    for (qs) |q| if (std.mem.startsWith(u8, s.names[q], "_Add")) return true;
    return false;
}

/// One parameter row's cells: `q` is the theta index (its name from
/// layout()).
fn cells(c: Ctx, f: Fit, kind: Kind, q: usize, pw: usize) !void {
    const a = c.a;
    const out = c.out;
    try pad(a, out, c.s.names[q], pw, false);
    switch (kind) {
        .initial => try out.appendSlice(a, "             ."),
        .final, .standardized => {
            const est = if (kind == .final) f.theta[q] else f.std[q];
            const se = if (kind == .final) f.se[q] else f.std_se[q];
            try pad(a, out, try est5(a, est), 14, true);
            if (std.math.isNan(se)) {
                try out.appendNTimes(a, ' ', 38);
            } else {
                const tv = est / se;
                try pad(a, out, (try small5(a, se)).?, 14, true);
                try pad(a, out, (try tValue(a, tv)).?, 12, true);
                try pad(a, out, try pvalue(a, logit.chiTail(tv * tv, 1)), 12, true);
            }
        },
    }
    try out.append(a, '\n');
}

/// Cholesky pivots of the analysed matrix relative to their diagonal:
/// the smallest ratio (0 when not positive definite).
fn pdRatio(a: A, S: []const f64, p: usize) !f64 {
    const L = try a.dupe(f64, S);
    var lo: f64 = std.math.inf(f64);
    for (0..p) |j| {
        var d = L[j * p + j];
        for (0..j) |l| d -= L[j * p + l] * L[j * p + l];
        if (!(S[j * p + j] > 0) or !(d > 0)) return 0;
        lo = @min(lo, d / S[j * p + j]);
        const r = @sqrt(d);
        L[j * p + j] = r;
        for (j + 1..p) |i| {
            var x = L[i * p + j];
            for (0..j) |l| x -= L[i * p + l] * L[j * p + l];
            L[i * p + j] = x / r;
        }
    }
    return lo;
}

pub fn run(cx: proc.ProcCtx, out: *Out, t: []const lex.Token) diag.Error!void {
    // STAT-CALIS-003: GROUP statements select the multiple-group analysis.
    if (groups.hasGroup(t)) return groups.run(cx, out, t);
    // PROC CALIS is ODS-routed (main.zig) for the multiple-group tables;
    // a single-group analysis honours only an all-or-nothing listing.
    if (cx.listing) |l| {
        if (l.trace != null) return gap(cx, 0, "ODS TRACE of PROC CALIS tables is not implemented (STAT-CALIS-029)", .{});
        if (l.named()) return gap(cx, 0, "ODS SELECT/EXCLUDE of individual PROC CALIS tables in a single-group analysis is not implemented (STAT-CALIS-029)", .{});
        if (!l.accepts("Calis")) {
            var sink: Out = .empty;
            return runSingle(cx, &sink, t);
        }
    }
    return runSingle(cx, out, t);
}

fn runSingle(cx: proc.ProcCtx, out: *Out, t: []const lex.Token) diag.Error!void {
    const s = try parse(cx, t);
    const ds = s.input.ds;
    const slices = try by.checkedSlices(cx.arena, ds, s.by_cols, s.by_desc, s.notsorted, cx.diags);
    const dn = try upperName(cx.arena, s.data_name);
    // Reference run: an empty DATA= set is a NOTE, no listing, rc 0.
    if (ds.rows.items.len == 0) return cx.diags.note(0, "No observations in data set {s} or current by group.", .{dn});
    var first = true;
    for (slices) |slice| {
        var g = if (s.typed) try typedMoments(cx, s, slice.rows) else try moments(cx, s, slice.rows);
        const p = s.xs.len + 1;
        if (g.missing > 0) try cx.diags.warnStatus(0, "{d} of {d} observations in data set {s} omitted due to missing values.", .{ g.missing, g.read, dn });
        if (g.dropped > 0) try cx.diags.warnStatus(0, "{d} of {d} observations in data set {s} omitted due to nonpositive weight or truncated frequency.", .{ g.dropped, g.read, dn });
        if (g.used == 0 and s.by_cols.len == 0) return cx.diags.fail(error.ParseError, 0, "All observations in data set {s} have missing values, or the sum of weights or frequencies is nonpositive.", .{dn});
        if (g.used == 0) {
            // Reference run: a BY group without usable records gets the
            // same ERROR and the next group is analysed.
            try cx.diags.report(.err, 0, "All observations in data set {s} have missing values, or the sum of weights or frequencies is nonpositive.", .{dn});
            try by.reportNote(cx.arena, cx.diags, ds, slice.rep.?, s.by_cols);
            continue;
        }
        const data_n = g.nobs;
        try finish(cx, s, &g);
        if (g.data_n) |d| try cx.diags.note(0, "The number of observations ({s}) specified in the NOBS= or EDF= option is different from the number of observations ({s}) in the input data set. The value specified in the NOBS= or EDF= option is used in computing the model fit chi-square statistic.", .{ try nText(cx.arena, cx, g.nobs), try nText(cx.arena, cx, d) });
        const c: Ctx = .{ .a = cx.arena, .out = out, .s = s, .ds = ds, .by_row = if (s.by_cols.len > 0) slice.rep else null, .titles = cx.listing_titles, .first = &first };
        if (!s.typed and data_n < 2) {
            // Reference runs: one raw record -> this ERROR, no listing; in a
            // BY group the next group is analysed.
            try cx.diags.report(.err, 0, "There must be at least 2 observations in data set {s}.", .{dn});
            if (s.by_cols.len > 0) {
                try by.reportNote(cx.arena, cx.diags, ds, slice.rep.?, s.by_cols);
                continue;
            }
            return;
        }
        // Constant variables (zero variance; reference runs: one record
        // with FREQ 5, TYPE=COV with N = 1, a zeroed UCORR/UCOV row):
        // a WARNING each; all constant -> first page and this ERROR, some
        // -> the not positive definite path below.
        {
            var nconst: usize = 0;
            for (0..p) |r| if (g.constant or g.cov[r * p + r] == 0) {
                nconst += 1;
                try cx.diags.warnStatus(0, "Variable {s} is constant.", .{ds.columns.items[modelColumn(s, r)].name});
            };
            // BY (reference runs, first and last group, raw and TYPE=COV):
            // all constant -> first page, ERROR, BY NOTE, next group; some
            // constant -> the not positive definite path (the step stops).
            if (nconst == p) {
                if (!s.noprint) try render(cx, c, g, null, .first);
                try cx.diags.report(.err, 0, "All variables are constant.", .{});
                if (s.by_cols.len > 0) {
                    try by.reportNote(cx.arena, cx.diags, ds, slice.rep.?, s.by_cols);
                    continue;
                }
                return;
            }
        }
        if (g.nobs < 2) {
            // Reference runs NOBS=0 and 1: the first page, then this ERROR;
            // with BY each group does so and the next group is analysed.
            if (!s.noprint) try render(cx, c, g, null, .first);
            try cx.diags.report(.err, 0, "The number of observations, {s}, used in the analysis is too small to define the discrepancy function or the model fit chi-square test statistic. It should at least be 2.", .{try nText(cx.arena, cx, g.nobs)});
            if (s.by_cols.len > 0) {
                try by.reportNote(cx.arena, cx.diags, ds, slice.rep.?, s.by_cols);
                continue;
            }
            return;
        }
        // Not positive definite (reference runs: N <= p, an exact linear
        // dependence, a residual variance ratio of 5E-13): Modeling and
        // Descriptive pages, then SAS's ERROR. Ratios between 1E-12 and
        // 1E-4 are not verified (SINGULAR= criterion, STAT-CALIS-033).
        const ratio = try pdRatio(cx.arena, g.anal, p);
        if (ratio <= 1e-12) {
            // Reference runs: also TYPE=COV input and the last BY group
            // (the step stops there).
            if (!s.noprint) try render(cx, c, g, null, .two);
            if (data_n <= @as(f64, @floatFromInt(p))) try cx.diags.warnStatus(0, "The number of complete observations {d} is not greater than the number of variables {d}.", .{ @as(u64, @intFromFloat(data_n)), p });
            try cx.diags.report(.err, 0, "The sample covariance or correlation matrix is not positive definite. ML or GLS estimates cannot be computed.", .{});
            return;
        }
        if (ratio < 1e-4) return gap(cx, 0, "a nearly singular covariance matrix (SINGULAR= criterion, STAT-CALIS-033) is not verified against SAS output", .{});
        // LEVMAR is the default only below 40 parameters (nloptions.zig).
        if (2 * s.xs.len + 1 + s.xs.len * (s.xs.len -| 1) / 2 >= 40) return gap(cx, 0, "40 or more parameters (QUANEW default optimizer) are not implemented (STAT-CALIS optimization tickets)", .{});
        const f = (try fit(cx.arena, g, s.xs.len)) orelse return gap(cx, 0, "a singular sample covariance matrix is not verified against SAS output", .{});
        // Reference run: NOPRINT prints nothing; the checks of the
        // listing do not apply.
        if (!s.noprint) try render(cx, c, g, f, .all);
        // Log: the convergence NOTE, then (BY) the group it belongs to,
        // after each group's omission WARNINGs (reference runs).
        try cx.diags.note(0, "Convergence criterion (ABSGCONV=0.00001) satisfied.", .{});
        if (s.by_cols.len > 0) try by.reportNote(cx.arena, cx.diags, ds, slice.rep.?, s.by_cols);
    }
}

test {
    _ = @import("calis_tests.zig");
    _ = @import("calis_groups.zig");
}

test "STAT-CALIS-001 listing field forms match the SAS reference values" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const eqs = std.testing.expectEqualStrings;
    // Estimate / standard error field (reference runs, NOBS= 1E6..1E9).
    try eqs("0.00133", (try small5(a, 0.0013297)).?);
    try eqs("0.0001016", (try small5(a, 0.00010164)).?);
    try eqs("0.0000102", (try small5(a, 0.0000102)).?);
    try eqs("7.72385E-6", (try small5(a, 7.723851e-6)).?);
    try eqs("7.72385E-7", (try small5(a, 7.723851e-7)).?);
    try std.testing.expect((try small5(a, 0.000997)) == null);
    // t value field.
    try eqs("2.3452", (try tValue(a, 2.34521)).?);
    try eqs("1358.7", (try tValue(a, 1358.71)).?);
    try eqs("127878", (try tValue(a, 127878.2)).?);
    try eqs("1278783", (try tValue(a, 1278783.4)).?);
    try eqs("0.00405", (try tValue(a, 0.0040490)).?);
    try eqs("0.000405", (try tValue(a, 0.00040490)).?);
    try eqs("-273051", (try tValue(a, -273051.2)).?);
    try eqs("-0.00162", (try tValue(a, -0.0016191)).?);
    try eqs("-0.0004882", (try small5(a, -0.00048821)).?);
    try eqs("4.1853E-7", (try small5(a, 4.18530e-7)).?);
    try std.testing.expect((try small5(a, -7.7e-6)) == null);
    try eqs("2.383E-7", (try rsqText(a, 2.3832e-7)).?);
    try eqs("0.00238", (try rsqText(a, 0.0023774)).?);
    try eqs("0.000214", (try rsqText(a, 0.00021395)).?);
    try std.testing.expect((try rsqText(a, 0.0099997)) == null);
    try std.testing.expect((try tValue(a, 99.99997)) == null);
}
