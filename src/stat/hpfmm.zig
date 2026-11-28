//! PROC HPFMM declarations, variable roles and observation selection,
//! SAS/STAT 15.4 Chapter 58 physical pp.4532-4544 (PROC HPFMM statement),
//! pp.4553-4555 (BY, FREQ, ID) and p.4570 (WEIGHT). STAT-HPFMM-001.
//!
//! HPFMM shares PROC FMM's data rules: a batched SAS 9.4 run (2026-11-28)
//! of the invented `probe` data of STAT-FMM-001 gave identical counts for
//! FREQ truncation, WEIGHT <= 0, missing responses and the EXCLUSION=ALL
//! support rule, so the parsed specification is `fmm.Spec` and the selection
//! is `fmm.select`. What differs, and lives here (all from that SAS run):
//!   - the PROC statement options (Table 58.2: HESSIAN, no ORDER=, no DIC);
//!   - the type messages of FREQ/WEIGHT;
//!   - an empty input is a WARNING after the four start tables, not an error;
//!   - "Random Number Seed" is shown whenever SEED= is given, even for K=1;
//!   - "Number of Observations" values are right-aligned in a column of 12;
//!   - the shared HP Performance / Data Access tables (hp_shared.zig) open
//!     the listing once, before the first BY group.
//!
//! A non-empty analysis continues with the dual quasi-Newton iteration
//! history from seed-dependent starting values (STAT-HPFMM-002), which
//! opensas does not reproduce: `run` raises a D-009 gap (rc 2) once the
//! specification and the data rules have been checked; the dispatcher drops
//! the body, so no partial listing is produced.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const parser = @import("../parser.zig");
const lex = @import("../lexer.zig");
const Dataset = @import("../dataset.zig").Dataset;
const by = @import("by_groups.zig");
const fmm = @import("fmm.zig");
const hp = @import("hp_shared.zig");
const A = std.mem.Allocator;
const eq = std.ascii.eqlIgnoreCase;
const Out = std.ArrayList(u8);

pub const Spec = struct {
    /// Shared with PROC FMM; `base.order` is not an HPFMM option and stays
    /// at its default.
    base: fmm.Spec,
    hessian: bool = false,
    perf: hp.Performance = .{},
};

/// The SAS 9.4 ERROR 22-322 text for an unknown PROC HPFMM option (batched
/// run, 2026-11-28, `order=data`).
const proc_options_expected = "Syntax error, expecting one of the following: ;, (, ABSCONV, ABSFCONV, ABSFTOL, ABSGCONV, ABSGTOL, ABSTOL, CINFO, COMPINFO, COMPONENTINFO, CORR, " ++
    "COV, COVB, COVI, CRIT, CRITERION, DATA, EXCLUDE, EXCLUSION, FCONV, FCONV2, FITDETAILS, FMTLIBXML, GCONV, GLOBALIZE, HESSIAN, INVALIDLOGL, " ++
    "ITDETAIL, ITDETAILS, MAXFU, MAXFUNC, MAXIT, MAXITER, MAXTIME, MEMBER, MEMBERSHIP, MINIT, MINITER, NAMELEN, NOCENTER, NOCLPRINT, NOITPRINT, " ++
    "NOPRINT, PARMDISP, PARMSTYLE, PARTIAL, PLOT, PLOTS, SEED, SELECT, SINGCHOL, SINGRES, SINGULAR, TECH, TECHNIQUE, XMLFORMAT, ZEROPROB.";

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
    return cx.diags.fail(error.ParseError, lineOf(t, i), "PROC HPFMM: invalid statement or token {s}", .{if (i < t.len) t[i].text else "<end>"});
}
fn gap(cx: proc.ProcCtx, line: usize, comptime text: []const u8, args: anytype) diag.Error {
    return proc.failGap(cx.diags, line, "PROC HPFMM: " ++ text, args);
}
fn oneOf(name: []const u8, list: []const []const u8) bool {
    for (list) |v| if (eq(name, v)) return true;
    return false;
}
fn column(cx: proc.ProcCtx, ds: *const Dataset, t: []const lex.Token, i: usize) diag.Error!usize {
    if (!at(t, i, .name)) return invalid(cx, t, i);
    return ds.indexOf(t[i].text) orelse cx.diags.fail(error.ParseError, t[i].line, "Variable {s} not found.", .{t[i].text});
}
fn numericColumn(cx: proc.ProcCtx, data_name: []const u8, ds: *const Dataset, t: []const lex.Token, i: usize, role: []const u8) diag.Error!usize {
    const c = try column(cx, ds, t, i);
    // SAS 9.4 (batched run, 2026-11-28).
    if (ds.columns.items[c].type != .num) return cx.diags.fail(error.ParseError, t[i].line, "The variable '{s}' from data source {s}.DATA has been specified in the {s} statement but is not a numeric variable.", .{ t[i].text, data_name, role });
    return c;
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
fn nonnegativeInt(cx: proc.ProcCtx, t: []const lex.Token, i: *usize) diag.Error!f64 {
    const line = lineOf(t, i.*);
    const word = try std.ascii.allocUpperString(cx.arena, t[i.*].text);
    const x = try number(cx, t, i);
    if (!(x >= 0 and x == @trunc(x))) return cx.diags.fail(error.ParseError, line, "PROC HPFMM: {s}= must be a nonnegative integer", .{word});
    return x;
}
fn positive(cx: proc.ProcCtx, t: []const lex.Token, i: *usize) diag.Error!f64 {
    const line = lineOf(t, i.*);
    const word = try std.ascii.allocUpperString(cx.arena, t[i.*].text);
    const x = try number(cx, t, i);
    if (!(x > 0)) return cx.diags.fail(error.ParseError, line, "PROC HPFMM: {s}= must be positive", .{word});
    return x;
}
fn keyword(comptime E: type, cx: proc.ProcCtx, t: []const lex.Token, i: *usize, expecting: []const u8) diag.Error!E {
    if (!at(t, i.* + 1, .eq) or !at(t, i.* + 2, .name)) return invalid(cx, t, i.* + 1);
    const lower = try std.ascii.allocLowerString(cx.arena, t[i.* + 2].text);
    const v = std.meta.stringToEnum(E, lower) orelse
        return cx.diags.fail(error.ParseError, t[i.* + 2].line, "Syntax error, expecting one of the following: {s}.", .{expecting});
    i.* += 3;
    return v;
}

pub fn parse(cx: proc.ProcCtx, t: []const lex.Token) diag.Error!Spec {
    var h: Spec = .{ .base = .{ .input = undefined } };
    const s = &h.base;
    var name: ?[]const u8 = null;
    var qualified: ?usize = null;
    var partial_tok: ?usize = null;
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
        } else if (oneOf(word, &.{ "exclusion", "exclude" })) {
            // SAS 9.4 (batched run): "expecting one of the following: ALL, ANY, NONE."
            s.exclusion = try keyword(fmm.Exclusion, cx, t, &i, "ALL, ANY, NONE");
        } else if (eq(word, "namelen")) {
            const line = t[i].line;
            const x = try number(cx, t, &i);
            // SAS 9.4 (batched run): NAMELEN=10 and NAMELEN=300 both give
            // "The parameter value n is not within the required range of 20 and 200."
            if (!(x >= 20 and x <= 200)) return cx.diags.fail(error.ParseError, line, "The parameter value {d} is not within the required range of 20 and 200.", .{x});
            s.namelen = @trunc(x);
        } else if (eq(word, "seed")) {
            const line = t[i].line;
            const x = try number(cx, t, &i);
            if (x != @trunc(x) or x > 2147483647) return cx.diags.fail(error.ParseError, line, "PROC HPFMM: SEED= must be an integer not above 2**31-1", .{});
            // p.4530: a value <= 0 takes the seed from the clock.
            s.seed = if (x > 0) x else null;
        } else if (oneOf(word, &.{ "componentinfo", "compinfo", "cinfo" })) {
            s.componentinfo = true;
            i += 1;
        } else if (eq(word, "corr")) {
            s.corr = true;
            i += 1;
        } else if (eq(word, "cov")) {
            s.cov = true;
            i += 1;
        } else if (eq(word, "covi")) {
            s.covi = true;
            i += 1;
        } else if (eq(word, "hessian")) {
            h.hessian = true;
            i += 1;
        } else if (eq(word, "fitdetails")) {
            s.fitdetails = true;
            i += 1;
        } else if (oneOf(word, &.{ "itdetails", "itdetail" })) {
            s.itdetails = true;
            i += 1;
        } else if (eq(word, "noclprint")) {
            s.noclprint = true;
            if (at(t, i + 1, .eq)) s.noclprint_levels = try nonnegativeInt(cx, t, &i) else i += 1;
        } else if (eq(word, "noitprint")) {
            s.noitprint = true;
            i += 1;
        } else if (eq(word, "noprint")) {
            s.noprint = true;
            i += 1;
        } else if (eq(word, "nocenter")) {
            s.nocenter = true;
            i += 1;
        } else if (eq(word, "parmstyle")) {
            s.parmstyle = try keyword(fmm.ParmStyle, cx, t, &i, "EFFECT, LABEL");
        } else if (oneOf(word, &.{ "criterion", "crit" })) {
            // p.4523 keywords; SAS 9.4 (batched run, CRITERION=DIC):
            // "expecting one of the following: AIC, AICC, BIC, GRAD, GRADIENT, LL, LOGL, PEARSON."
            const v = if (at(t, i + 2, .name)) t[i + 2].text else "";
            if (!at(t, i + 1, .eq) or !at(t, i + 2, .name)) return invalid(cx, t, i + 1);
            s.criterion = if (oneOf(v, &.{ "ll", "logl" })) .logl else if (oneOf(v, &.{ "grad", "gradient" })) .gradient else if (eq(v, "aic")) .aic else if (eq(v, "aicc")) .aicc else if (eq(v, "bic")) .bic else if (eq(v, "pearson")) .pearson else return cx.diags.fail(error.ParseError, t[i + 2].line, "Syntax error, expecting one of the following: AIC, AICC, BIC, GRAD, GRADIENT, LL, LOGL, PEARSON.", .{});
            i += 3;
        } else if (oneOf(word, &.{ "technique", "tech" })) {
            s.technique = try keyword(fmm.Technique, cx, t, &i, "CONGRA, DBLDOG, NEWRAP, NMSIMP, NONE, NRRIDG, QUANEW, TRUREG");
        } else if (oneOf(word, &.{ "partial", "membership", "member" })) {
            if (!at(t, i + 1, .eq)) return invalid(cx, t, i + 1);
            partial_tok = i + 2;
            i += 3;
        } else if (oneOf(word, &.{ "plots", "plot" })) {
            // ponytail: PLOTS= only selects ODS graphs (STAT-HPFMM-012), which
            // never reach the listing; skipped unvalidated because every
            // analysis that would draw them gaps at estimation in `run`.
            s.plots = true;
            i += 1;
            if (at(t, i, .lparen)) i = proc.skipParen(t, i);
            if (at(t, i, .eq)) {
                i += 1;
                if (at(t, i, .lparen)) i = proc.skipParen(t, i) else {
                    if (!at(t, i, .name)) return invalid(cx, t, i);
                    i += 1;
                    if (at(t, i, .lparen)) i = proc.skipParen(t, i);
                }
            }
        } else if (oneOf(word, &.{ "absconv", "abstol" })) {
            s.absconv = try number(cx, t, &i);
        } else if (oneOf(word, &.{ "absfconv", "absftol" })) {
            s.absfconv = try number(cx, t, &i);
        } else if (oneOf(word, &.{ "absgconv", "absgtol" })) {
            s.absgconv = try number(cx, t, &i);
        } else if (oneOf(word, &.{ "fconv", "ftol" })) {
            s.fconv = try number(cx, t, &i);
        } else if (oneOf(word, &.{ "fconv2", "ftol2" })) {
            s.fconv2 = try number(cx, t, &i);
        } else if (oneOf(word, &.{ "gconv", "gtol" })) {
            s.gconv = try number(cx, t, &i);
        } else if (oneOf(word, &.{ "maxiter", "maxit" })) {
            s.maxiter = try nonnegativeInt(cx, t, &i);
        } else if (oneOf(word, &.{ "maxfunc", "maxfu" })) {
            s.maxfunc = try nonnegativeInt(cx, t, &i);
        } else if (oneOf(word, &.{ "miniter", "minit" })) {
            s.miniter = try nonnegativeInt(cx, t, &i);
        } else if (eq(word, "maxtime")) {
            s.maxtime = try positive(cx, t, &i);
        } else if (eq(word, "invalidlogl")) {
            s.invalidlogl = try number(cx, t, &i);
        } else if (eq(word, "singchol")) {
            s.singchol = try positive(cx, t, &i);
        } else if (eq(word, "singres")) {
            s.singres = try positive(cx, t, &i);
        } else if (eq(word, "singular")) {
            s.singular = try positive(cx, t, &i);
        } else if (eq(word, "zeroprob")) {
            const line = t[i].line;
            const x = try number(cx, t, &i);
            if (!(x > 0 and x < 1)) return cx.diags.fail(error.ParseError, line, "PROC HPFMM: ZEROPROB= must be between 0 and 1", .{});
            s.zeroprob = x;
        } else if (eq(word, "fmtlibxml")) {
            // HP common option (Chapter 21 pp.556-557): formatted levels.
            return gap(cx, t[i].line, "FMTLIBXML= (formatted levels of the HP procedures) is not implemented", .{});
        } else if (oneOf(word, &.{ "covb", "globalize", "parmdisp", "select", "xmlformat" })) {
            // SAS 9.4 accepts these (ERROR 22-322 list of the batched run),
            // but Chapter 58 does not document them.
            return gap(cx, t[i].line, "the undocumented option {s} is not implemented", .{word});
        } else return cx.diags.fail(error.ParseError, t[i].line, proc_options_expected, .{});
    }
    if (!at(t, i, .semicolon)) return invalid(cx, t, i);
    const raw = (if (name) |n| cx.lib.find(n) else proc.lastDataset(cx.lib)) orelse return cx.diags.fail(error.ParseError, 0, "PROC HPFMM: input dataset not found", .{});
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
    if (partial_tok) |p| s.partial = try column(cx, ds, t, p);

    var bys: by.Statements = .{};
    var model_seen = false;
    var freq_twice = false;
    var weight_twice = false;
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
        if (kw(t, i, "model")) {
            if (model_seen) return gap(cx, line, "several MODEL statements (STAT-HPFMM-003) are not implemented", .{});
            s.model = try parseModel(cx, ds, t, i + 1, end);
            model_seen = true;
        } else if (kw(t, i, "freq")) {
            if (end != i + 2) return invalid(cx, t, i + 2);
            const c = try numericColumn(cx, s.data_name, ds, t, i + 1, "FREQ");
            if (s.frequency != null) freq_twice = true else s.frequency = c;
        } else if (kw(t, i, "weight")) {
            if (end != i + 2) return invalid(cx, t, i + 2);
            const c = try numericColumn(cx, s.data_name, ds, t, i + 1, "WEIGHT");
            if (s.weight != null) weight_twice = true else s.weight = c;
        } else if (kw(t, i, "id")) {
            // p.4554: ID variables only feed OUTPUT OUT= (STAT-HPFMM-010).
            var cols: std.ArrayList(usize) = .empty;
            try cols.appendSlice(cx.arena, s.id);
            var j = i + 1;
            if (j == end) return invalid(cx, t, end);
            while (j < end) : (j += 1) try cols.append(cx.arena, try column(cx, ds, t, j));
            s.id = cols.items;
        } else if (kw(t, i, "by")) {
            var j = i;
            try bys.read(cx.arena, t, &j);
        } else if (kw(t, i, "performance")) {
            // Shared HP contract: NTHREADS=1 accepted, the rest gaps.
            try hp.parsePerformance(cx.diags, "HPFMM", t, i, end, &h.perf);
        } else if (kw(t, i, "class")) {
            return gap(cx, line, "CLASS statement (STAT-HPFMM-003) is not implemented", .{});
        } else if (kw(t, i, "probmodel")) {
            return gap(cx, line, "PROBMODEL statement (STAT-HPFMM-003) is not implemented", .{});
        } else if (kw(t, i, "bayes")) {
            return gap(cx, line, "BAYES statement (STAT-HPFMM-009) is not implemented", .{});
        } else if (kw(t, i, "output")) {
            return gap(cx, line, "OUTPUT statement (STAT-HPFMM-010) is not implemented", .{});
        } else if (kw(t, i, "restrict")) {
            return gap(cx, line, "RESTRICT statement (STAT-HPFMM-008) is not implemented", .{});
        } else if (kw(t, i, "format")) {
            return gap(cx, line, "FORMAT statement is not implemented", .{});
        } else if (at(t, i, .name) and !kw(t, i, "x") and parser.isMidStepSkippable(t[i].text)) {
            try parser.noteUnexecuted(cx.diags, t[i..end]);
        } else if (!kw(t, i, "where")) return invalid(cx, t, i);
        i = end + 1;
    }
    // SAS 9.4 (batched run): `freq f; freq n; weight w; weight f;` logs the
    // WEIGHT message, then the FREQ message, and stops the step.
    if (weight_twice and freq_twice) try cx.diags.report(.err, 0, "Only one WEIGHT statement can be specified.", .{});
    if (freq_twice) return cx.diags.fail(error.ParseError, 0, "Only one FREQ statement can be specified.", .{});
    if (weight_twice) return cx.diags.fail(error.ParseError, 0, "Only one WEIGHT statement can be specified.", .{});
    if (!model_seen) return cx.diags.fail(error.ParseError, 0, "Invalid or missing MODEL statement.", .{});
    if (s.partial != null) return gap(cx, 0, "PARTIAL= component membership (STAT-HPFMM-005) is not implemented", .{});
    if (s.exclusion == .none) return gap(cx, 0, "EXCLUSION=NONE (support violations kept in the analysis) is not implemented", .{});
    // Only the last BY statement is used (p.4553).
    const pb = try bys.resolve(cx.arena, ds, cx.diags);
    const cols = try cx.arena.alloc(usize, pb.names.len);
    for (pb.names, 0..) |n, k| cols[k] = ds.indexOf(n).?;
    s.by_cols = cols;
    s.by_desc = pb.desc;
    s.notsorted = pb.notsorted;
    return h;
}

/// MODEL response = / options;  or  MODEL events/trials = / options;
/// (p.4555). Effects, response options and model options other than K= and
/// DIST= (normal, binomial, poisson) belong to STAT-HPFMM-003/004.
fn parseModel(cx: proc.ProcCtx, ds: *const Dataset, t: []const lex.Token, start: usize, end: usize) diag.Error!fmm.Model {
    var i = start;
    if (at(t, i, .plus)) return gap(cx, t[i].line, "MODEL + (additional components, STAT-HPFMM-003) is not implemented", .{});
    var m: fmm.Model = .{ .response = try numericModelVar(cx, ds, t, i) };
    i += 1;
    if (at(t, i, .slash)) {
        m.trials = try numericModelVar(cx, ds, t, i + 1);
        i += 2;
    } else if (at(t, i, .lparen)) {
        return gap(cx, t[i].line, "MODEL response options (STAT-HPFMM-003) are not implemented", .{});
    }
    if (!at(t, i, .eq)) return invalid(cx, t, i);
    i += 1;
    if (i < end and !at(t, i, .slash)) return gap(cx, t[i].line, "MODEL effects (STAT-HPFMM-003/004) are not implemented", .{});
    if (at(t, i, .slash)) {
        i += 1;
        while (i < end) {
            if (!at(t, i, .name)) return invalid(cx, t, i);
            const w = t[i].text;
            if (eq(w, "k") or eq(w, "nc") or eq(w, "ncomp")) {
                const line = t[i].line;
                const x = try number(cx, t, &i);
                if (!(x >= 1 and x == @trunc(x))) return cx.diags.fail(error.ParseError, line, "PROC HPFMM: K= must be a positive integer", .{});
                m.k = @intFromFloat(x);
            } else if (eq(w, "dist") or eq(w, "distribution") or eq(w, "d")) {
                if (!at(t, i + 1, .eq) or !at(t, i + 2, .name)) return invalid(cx, t, i + 1);
                const d = t[i + 2].text;
                m.dist = if (oneOf(d, &.{ "normal", "gaussian", "gauss", "norm" })) .normal else if (oneOf(d, &.{ "binomial", "bin", "b" })) .binomial else if (oneOf(d, &.{ "poisson", "poi" })) .poisson else return gap(cx, t[i + 2].line, "MODEL DIST={s} (STAT-HPFMM-003) is not implemented", .{d});
                i += 3;
            } else return gap(cx, t[i].line, "MODEL option {s} (STAT-HPFMM-003) is not implemented", .{w});
        }
    }
    if ((m.trials != null) != (m.distribution() == .binomial)) return gap(cx, t[start].line, "this response syntax and distribution combination (STAT-HPFMM-003) is not implemented", .{});
    return m;
}

fn numericModelVar(cx: proc.ProcCtx, ds: *const Dataset, t: []const lex.Token, i: usize) diag.Error!usize {
    const c = try column(cx, ds, t, i);
    if (ds.columns.items[c].type != .num) return gap(cx, t[i].line, "a character response (STAT-HPFMM-003) is not implemented", .{});
    return c;
}

/// Per-BY-group selections (FMM rules, identical counts in the SAS run);
/// raises the documented BY ordering error.
pub fn plan(cx: proc.ProcCtx, s: fmm.Spec) diag.Error![]fmm.Selected {
    const slices = try by.checkedSlices(cx.arena, s.input.ds, s.by_cols, s.by_desc, s.notsorted, cx.diags);
    const groups = try cx.arena.alloc(fmm.Selected, slices.len);
    for (slices, groups) |slice, *group| {
        group.* = fmm.select(s, slice.rows) catch return gap(cx, 0, "a non-integer count response (support rule not verified) is not implemented", .{});
        group.by_row = slice.rep;
    }
    return groups;
}

/// Same layout as PROC FMM (labels four spaces left of left-aligned values,
/// title centred by floor), verified in the HPFMM reference listing.
fn labelTable(a: A, out: *Out, title: []const u8, rows: []const [2][]const u8) !void {
    var lw: usize = 0;
    var vw: usize = 0;
    for (rows) |r| {
        lw = @max(lw, r[0].len);
        vw = @max(vw, r[1].len);
    }
    const width = lw + 4 + vw;
    try out.appendNTimes(a, ' ', (width - title.len) / 2);
    try out.print(a, "{s}\n\n", .{title});
    for (rows) |r| {
        try out.appendSlice(a, r[0]);
        try out.appendNTimes(a, ' ', lw + 4 - r[0].len);
        try out.appendSlice(a, r[1]);
        try out.appendNTimes(a, ' ', vw - r[1].len);
        try out.append(a, '\n');
    }
}

/// "Model Information". SAS 9.4 shows "Random Number Seed" whenever SEED= is
/// given (also for K=1) and omits it without SEED= for K=1; a mixture without
/// SEED= prints a machine clock seed, refused with error.Unverified.
pub fn renderModelInfo(a: A, out: *Out, s: fmm.Spec) error{ OutOfMemory, Unverified }!void {
    const m = s.model;
    if (m.k > 1 and s.seed == null) return error.Unverified;
    const ds = s.input.ds;
    var rows: std.ArrayList([2][]const u8) = .empty;
    try rows.append(a, .{ "Data Set", s.data_name });
    if (m.trials) |c| {
        try rows.append(a, .{ "Response Variable (Events)", ds.columns.items[m.response].name });
        try rows.append(a, .{ "Response Variable (Trials)", ds.columns.items[c].name });
    } else try rows.append(a, .{ "Response Variable", ds.columns.items[m.response].name });
    if (s.weight) |c| try rows.append(a, .{ "Weight Variable", ds.columns.items[c].name });
    if (s.frequency) |c| try rows.append(a, .{ "Frequency Variable", ds.columns.items[c].name });
    try rows.append(a, .{ "Type of Model", if (m.k > 1) "Homogeneous Mixture" else "Generalized Linear (GLM)" });
    const dist = m.distribution();
    try rows.append(a, .{ "Distribution", switch (dist) {
        .normal => "Normal",
        .binomial => "Binomial",
        .poisson => "Poisson",
    } });
    try rows.append(a, .{ "Components", try std.fmt.allocPrint(a, "{d}", .{m.k}) });
    try rows.append(a, .{ "Link Function", switch (dist) {
        .normal => "Identity",
        .binomial => "Logit",
        .poisson => "Log",
    } });
    try rows.append(a, .{ "Estimation Method", "Maximum Likelihood" });
    if (s.seed) |seed| try rows.append(a, .{ "Random Number Seed", try std.fmt.allocPrint(a, "{d}", .{seed}) });
    try labelTable(a, out, "Model Information", rows.items);
}

/// "Number of Observations": values right-aligned in a column of 12, four
/// spaces after the longest label (reference listing and SAS run). Longer
/// values have no SAS listing yet: error.Unverified.
pub fn renderNObs(a: A, out: *Out, s: fmm.Spec, g: fmm.Selected) error{ OutOfMemory, Unverified }!void {
    const Row = struct { []const u8, f64 };
    var rows: std.ArrayList(Row) = .empty;
    try rows.append(a, .{ "Number of Observations Read", @floatFromInt(g.read) });
    try rows.append(a, .{ "Number of Observations Used", @floatFromInt(g.used) });
    if (s.frequency != null) {
        try rows.append(a, .{ "Sum of Frequencies Read", g.freq_read });
        try rows.append(a, .{ "Sum of Frequencies Used", g.freq_used });
    }
    if (s.model.trials != null) {
        try rows.append(a, .{ "Number of Events", g.events });
        try rows.append(a, .{ "Number of Trials", g.trials });
    }
    var lw: usize = 0;
    for (rows.items) |r| lw = @max(lw, r[0].len);
    for (rows.items) |r| {
        const v = try std.fmt.allocPrint(a, "{d}", .{r[1]});
        if (v.len > 12) return error.Unverified;
        try out.appendSlice(a, r[0]);
        try out.appendNTimes(a, ' ', lw + 4 + 12 - r[0].len - v.len);
        try out.print(a, "{s}\n", .{v});
    }
}

/// Listing opening: procedure title and the shared HP Performance and Data
/// Access tables, once per step (before the first BY line, reference
/// statement_by listing).
pub fn renderOpening(a: A, out: *Out, s: fmm.Spec) !void {
    try out.appendSlice(a, "\nThe HPFMM Procedure\n\n");
    try hp.performanceInfo(a, out);
    try hp.dataAccessInfo(a, out, s.data_name);
}

pub fn run(cx: proc.ProcCtx, out: *Out, t: []const lex.Token) diag.Error!void {
    const h = try parse(cx, t);
    const s = h.base;
    try hp.noteSingleMachine(cx.diags, "HPFMM");
    if (s.input.ds.rows.items.len == 0) {
        // SAS 9.4 (batched run): an empty input still prints the opening,
        // Model Information and zero counts, then warns and stops (rc 0).
        // With BY groups or NOPRINT no SAS listing is established.
        if (s.by_cols.len > 0) return gap(cx, 0, "BY processing of an input data set without observations is not verified against SAS output", .{});
        if (s.noprint) return gap(cx, 0, "NOPRINT with an input data set without observations is not verified against SAS output", .{});
        if (s.frequency != null or s.model.trials != null) return gap(cx, 0, "frequency or events/trials counts of an input data set without observations are not verified against SAS output", .{});
        var body: Out = .empty;
        try renderOpening(cx.arena, &body, s);
        try body.appendSlice(cx.arena, "\n\n");
        renderModelInfo(cx.arena, &body, s) catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            error.Unverified => return gap(cx, 0, "Model Information of a mixture without SEED= (clock seed) is not implemented", .{}),
        };
        try body.appendSlice(cx.arena, "\n\n");
        renderNObs(cx.arena, &body, s, .{}) catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            error.Unverified => unreachable,
        };
        try out.appendSlice(cx.arena, body.items);
        try cx.diags.warn(0, "There are no usable observations for this model. This might be caused by support violations of the observations.", .{});
        return;
    }
    _ = try plan(cx, s);
    // Every non-empty listing continues after "Number of Observations" with
    // the optimization of STAT-HPFMM-002, started from seed-dependent values.
    return gap(cx, 0, "maximum likelihood estimation of the mixture model (STAT-HPFMM-002) is not implemented", .{});
}

test {
    _ = @import("hpfmm_tests.zig");
}
