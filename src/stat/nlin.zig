//! PROC NLIN (SAS/STAT 15.4 ch.88): PROC statement options, PARAMETERS/PARMS,
//! MODEL, BY and ID roles, missing-value selection and the default listing of
//! a least-squares fit under the default METHOD=GAUSS (step halving,
//! nonconvergence at MAXITER=, zero iterations) or METHOD=MARQUARDT
//! (STAT-NLIN-001; paths verified against SAS 9.4 runs). Everything else the
//! chapter defines is a loud D-009 gap; nothing is printed for a step that
//! hits one.
//!
//! The model expression is parsed by the shared expression parser and
//! evaluated by the shared DATA step evaluator. Derivatives are symbolic:
//! `deriv` builds derivative expressions from the model AST and those are
//! evaluated by the same evaluator (first order for the Jacobian, second
//! order for Hougaard's skewness).
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const parser = @import("../parser.zig");
const lex = @import("../lexer.zig");
const ast = @import("../ast.zig");
const pe = @import("../parser_expr.zig");
const eval = @import("../eval.zig");
const functions = @import("../functions.zig");
const fmt = @import("../format.zig");
const Pdv = @import("../pdv.zig").Pdv;
const Dataset = @import("../dataset.zig").Dataset;
const Value = @import("../value.zig").Value;
const by = @import("by_groups.zig");
const io = @import("../io.zig");
const reg_fit = @import("reg_fit.zig");
const prog_stmts = @import("prog_stmts.zig");
const A = std.mem.Allocator;
const Out = std.ArrayList(u8);
const eq = std.ascii.eqlIgnoreCase;
const nan = std.math.nan(f64);

pub const Method = enum { gauss, marquardt, newton, gradient };
pub const Param = struct { name: []const u8, values: []const f64 };

pub const Spec = struct {
    input: proc.ProcInput,
    // PROC statement defaults: METHOD=GAUSS, CONVERGE=1E-5, MAXITER=100,
    // ALPHA=0.05.
    method: Method = .gauss,
    hougaard: bool = false,
    converge: f64 = 1e-5,
    maxiter: usize = 100,
    alpha: f64 = 0.05,
    /// Valid PROC options this file does not implement (first one is reported).
    gap_options: []const []const u8 = &.{},
    /// Valid statements owned by later NLIN tickets.
    later: []const []const u8 = &.{},
    params: []const Param = &.{},
    dependent: usize = 0,
    model: *const ast.Expr = undefined,
    /// The MODEL expression's tokens (with source columns) for the
    /// missing-values NOTE.
    model_toks: []const lex.Token = &.{},
    /// Numeric data set columns the model expression references.
    model_cols: []const usize = &.{},
    /// model_cols[0..model_cols_direct] are read by MODEL itself.
    model_cols_direct: usize = 0,
    id_cols: []const usize = &.{},
    by_cols: []const usize = &.{},
    by_desc: []const bool = &.{},
    notsorted: bool = false,
    /// Programming and DER. statements (STAT-COMMON-032 shared contract).
    program: prog_stmts.Program = .{},
};

pub const Fit = struct {
    read: usize,
    used: usize,
    missing: usize,
    p: usize,
    grid: []const f64, // rows of p + 1 (parameters, SSE); one row = no grid
    history: []const f64, // rows of p + 1, iteration 0 first
    iterations: usize,
    theta: []const f64,
    sse: f64,
    r: f64,
    ppc: f64,
    ppc_i: usize,
    rpc: f64,
    rpc_i: usize,
    object: f64,
    total_ss: f64, // uncorrected
    /// The Jacobian spans a constant: corrected-total ANOVA (reference listing
    /// of the STAT-COMMON-032 original).
    corrected: bool = false,
    corrected_ss: f64 = 0,
    mse: f64,
    se: []const f64,
    lower: []const f64,
    upper: []const f64,
    skew: []const f64, // empty without HOUGAARD
    corr: []const f64, // p x p
    /// False when MAXITER= was reached first (Estimation Summary "(Not
    /// Converged)", log WARNINGs).
    converged: bool = true,
    /// Gauss-Newton step halvings over all iterations.
    subiterations: usize = 0,
    /// Listing NOTE "Missing values were generated": rows, line, column.
    missing_note: ?MissingNote = null,
};

pub const MissingNote = struct { count: usize, line: usize, col: usize };

// PROC statement options of pp.6987-6998 that are valid but not implemented.
const valued_gap_options = [_][]const u8{ "best", "convergeobj", "convergeparm", "delta", "fd", "fdhessian", "maxsubit", "outest", "plots", "plot", "rho", "sigsq", "singular", "smethod", "tau", "nlinmeasures", "bias", "save" };
const flag_gap_options = [_][]const u8{ "bias", "ecorr", "ecov", "eformat", "flow", "g4", "list", "listall", "listcode", "listdep", "listder", "nlinmeasures", "nohalve", "noitprint", "noprint", "noxref", "plots", "plot", "print", "save", "stats", "totalss", "trace", "uncorrecteddf", "xref" };
const later_statements = [_][]const u8{ "bounds", "bootstrap", "contrast", "control", "estimate", "output", "profile", "retain" };
const programming_words = [_][]const u8{ "file", "length", "label", "attrib", "drop", "keep" };
/// Programming statements routed to the shared STAT-COMMON-032 contract.
const shared_words = [_][]const u8{ "if", "else", "do", "end", "array", "call", "goto", "link", "return", "select", "when", "otherwise", "put", "stop", "abort", "delete", "substr" };

fn at(t: []const lex.Token, i: usize, tag: lex.Tag) bool {
    return i < t.len and t[i].tag == tag;
}
fn kw(t: []const lex.Token, i: usize, text: []const u8) bool {
    return at(t, i, .name) and eq(t[i].text, text);
}
fn line(t: []const lex.Token, i: usize) usize {
    return if (i < t.len) t[i].line else 0;
}
fn oneOf(name: []const u8, list: []const []const u8) bool {
    for (list) |v| if (eq(name, v)) return true;
    return false;
}
fn invalid(cx: proc.ProcCtx, t: []const lex.Token, i: usize) diag.Error {
    return cx.diags.fail(error.ParseError, line(t, i), "PROC NLIN: invalid statement or token {s}", .{if (i < t.len and t[i].text.len > 0) t[i].text else "<end or operator>"});
}
/// An optionally signed numeric literal at `i.*`; advances past it.
fn number(cx: proc.ProcCtx, t: []const lex.Token, i: *usize, what: []const u8) diag.Error!f64 {
    var sign: f64 = 1;
    var j = i.*;
    if (at(t, j, .minus)) {
        sign = -1;
        j += 1;
    } else if (at(t, j, .plus)) j += 1;
    const v = if (at(t, j, .number)) std.fmt.parseFloat(f64, t[j].text) catch null else null;
    if (v == null) return cx.diags.fail(error.ParseError, line(t, j), "PROC NLIN: {s} requires a numeric value", .{what});
    i.* = j + 1;
    return sign * v.?;
}

pub fn parse(cx: proc.ProcCtx, t: []const lex.Token) diag.Error!Spec {
    const a = cx.arena;
    var s: Spec = .{ .input = undefined };
    var name: ?[]const u8 = null;
    var qualified: ?usize = null;
    var gaps: std.ArrayList([]const u8) = .empty;
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    var i: usize = 2;
    while (i < t.len and !at(t, i, .semicolon) and !at(t, i, .eof)) {
        if (!at(t, i, .name)) return invalid(cx, t, i);
        const option = try std.ascii.allocLowerString(a, t[i].text);
        // The chapter states no rule for a repeated PROC option; do not guess one.
        // Repeated METHOD=, CONVERGE=, MAXITER= and ALPHA=: the last one
        // wins (verified against SAS 9.4); other repeats stay unverified.
        const last_wins = eq(option, "method") or eq(option, "converge") or eq(option, "maxiter") or eq(option, "alpha");
        if ((try seen.getOrPut(a, option)).found_existing and !last_wins) return proc.failGap(cx.diags, t[i].line, "PROC NLIN: repeated PROC statement option {s} is not verified", .{t[i].text});
        const valued = at(t, i + 1, .eq);
        if (eq(option, "data") and valued) {
            i += 2;
            if (!at(t, i, .name)) return invalid(cx, t, i);
            name = t[i].text;
            if (at(t, i + 1, .dot) and at(t, i + 2, .name)) {
                qualified = i;
                name = try std.fmt.allocPrint(a, "{s}.{s}", .{ t[i].text, t[i + 2].text });
                i += 2;
            }
            i += 1;
            if (at(t, i, .lparen)) i = proc.skipParen(t, i);
        } else if (eq(option, "method") and valued) {
            const m = i + 2;
            s.method = if (kw(t, m, "gauss") or kw(t, m, "gaussnewton")) .gauss else if (kw(t, m, "marquardt")) .marquardt else if (kw(t, m, "newton")) .newton else if (kw(t, m, "gradient")) .gradient else return cx.diags.fail(error.ParseError, line(t, m), "PROC NLIN: METHOD= must be GAUSS, MARQUARDT, NEWTON or GRADIENT", .{});
            i += 3;
        } else if ((eq(option, "converge") or eq(option, "maxiter") or eq(option, "alpha")) and valued) {
            i += 2;
            const v = try number(cx, t, &i, t[i - 2].text);
            if (eq(option, "converge")) {
                if (!(v >= 0)) return cx.diags.fail(error.ParseError, line(t, i - 1), "PROC NLIN: CONVERGE= must be nonnegative", .{});
                s.converge = v;
            } else if (eq(option, "maxiter")) {
                if (!(v >= 0) or v != @floor(v) or v > 1e9) return cx.diags.fail(error.ParseError, line(t, i - 1), "PROC NLIN: MAXITER= must be a nonnegative integer", .{});
                s.maxiter = @intFromFloat(v);
            } else {
                if (!(v > 0 and v < 1)) return cx.diags.fail(error.ParseError, line(t, i - 1), "PROC NLIN: ALPHA= must be between 0 and 1", .{});
                s.alpha = v;
            }
        } else if (valued and oneOf(option, &valued_gap_options)) {
            try gaps.append(a, option);
            i += 2;
            if (at(t, i, .lparen)) i = proc.skipParen(t, i) else {
                if (at(t, i, .minus)) i += 1;
                if (at(t, i, .semicolon) or at(t, i, .eof)) return invalid(cx, t, i);
                i += 1;
                if (at(t, i, .dot) and at(t, i + 1, .name)) i += 2;
                if (at(t, i, .lparen)) i = proc.skipParen(t, i);
            }
        } else if (valued) {
            return invalid(cx, t, i);
        } else if (eq(option, "hougaard")) {
            s.hougaard = true;
            i += 1;
        } else if (oneOf(option, &flag_gap_options)) {
            try gaps.append(a, option);
            i += 1;
            if (at(t, i, .lparen)) i = proc.skipParen(t, i);
        } else return invalid(cx, t, i);
    }
    if (!at(t, i, .semicolon)) return invalid(cx, t, i);
    const raw = (if (name) |n| cx.lib.find(n) else proc.lastDataset(cx.lib)) orelse return cx.diags.fail(error.ParseError, line(t, 0), "PROC NLIN: input data set not found", .{});
    var folded: std.ArrayList(lex.Token) = .empty;
    if (qualified) |q| {
        try folded.appendSlice(a, t[0..q]);
        try folded.append(a, .{ .tag = .name, .text = name.?, .line = t[q].line });
        try folded.appendSlice(a, t[q + 3 ..]);
    }
    s.input = try proc.procInputObs(a, raw, if (qualified != null) folded.items else t, cx.diags);
    const ds = s.input.ds;

    var bys: by.Statements = .{};
    var params: std.ArrayList(Param) = .empty;
    var later: std.ArrayList([]const u8) = .empty;
    var ids: std.ArrayList(usize) = .empty;
    var model_tokens: ?[]const lex.Token = null;
    var model_at: usize = 0;
    var prog_list: std.ArrayList([]const lex.Token) = .empty;
    var model_pos: ?usize = null; // programming statements before MODEL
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
        if (at(t, i + 1, .eq) or (eq(word, "der") and at(t, i + 1, .dot)) or at(t, i + 1, .plus) or oneOf(word, &shared_words)) {
            // `name = expression;`, `DER.parm = expression;` and the other
            // chapter-20 programming statements: shared contract.
            try prog_list.append(a, t[i..end]);
        } else if (eq(word, "run") or eq(word, "quit")) {
            if (end != i + 1) return invalid(cx, t, i + 1);
        } else if (eq(word, "by")) {
            var j = i;
            try bys.read(a, t, &j);
        } else if (eq(word, "parms") or eq(word, "parameters") or eq(word, "parm")) {
            var j = i + 1;
            if (j == end) return invalid(cx, t, end);
            while (j < end) {
                if (at(t, j, .slash)) return proc.failGap(cx.diags, t[j].line, "PROC NLIN: PARAMETERS statement options (PDATA=) are not implemented (STAT-NLIN-008)", .{});
                if (!at(t, j, .name) or !at(t, j + 1, .eq)) return invalid(cx, t, j);
                const pname = t[j].text;
                for (params.items) |q| if (eq(q.name, pname)) return cx.diags.fail(error.ParseError, t[j].line, "PROC NLIN: parameter {s} is declared more than once", .{pname});
                if (ds.indexOf(pname) != null) return cx.diags.fail(error.ParseError, t[j].line, "PROC NLIN: parameter {s} has the name of a variable in the input data set", .{pname});
                j += 2;
                var values: std.ArrayList(f64) = .empty;
                const first = try number(cx, t, &j, "a PARAMETERS starting value");
                if (kw(t, j, "to")) {
                    j += 1;
                    const last = try number(cx, t, &j, "PARAMETERS TO");
                    var step: f64 = 1;
                    if (kw(t, j, "by")) {
                        j += 1;
                        step = try number(cx, t, &j, "PARAMETERS BY");
                    }
                    if (!(step > 0) or !(last >= first)) return proc.failGap(cx.diags, line(t, j - 1), "PROC NLIN: a PARAMETERS grid with a nonpositive BY or a descending range is not verified (STAT-NLIN-008)", .{});
                    const count = @floor((last - first) / step + 1e-9);
                    if (count > 1e5) return cx.diags.fail(error.ParseError, line(t, j - 1), "PROC NLIN: the PARAMETERS grid for {s} is too large", .{pname});
                    var k: f64 = 0;
                    while (k <= count) : (k += 1) try values.append(a, first + k * step);
                } else try values.append(a, first);
                if (at(t, j, .comma)) return proc.failGap(cx.diags, t[j].line, "PROC NLIN: comma-separated PARAMETERS value lists are not implemented (STAT-NLIN-008)", .{});
                try params.append(a, .{ .name = pname, .values = values.items });
            }
        } else if (eq(word, "model")) {
            if (model_tokens != null) return cx.diags.fail(error.ParseError, t[i].line, "PROC NLIN: only one MODEL statement is allowed", .{});
            if (!at(t, i + 1, .name) or !at(t, i + 2, .eq) or end <= i + 3) return invalid(cx, t, @min(i + 1, end));
            s.dependent = ds.indexOf(t[i + 1].text) orelse return cx.diags.fail(error.ParseError, t[i].line, "PROC NLIN: dependent variable {s} is not on the input data set", .{t[i + 1].text});
            if (ds.columns.items[s.dependent].type != .num) return cx.diags.fail(error.ParseError, t[i].line, "PROC NLIN: dependent variable {s} must be numeric", .{t[i + 1].text});
            model_tokens = t[i + 3 .. end];
            model_at = i;
            model_pos = prog_list.items.len;
        } else if (eq(word, "id")) {
            // p.7003: ID variables only label the OUTPUT data set.
            if (end == i + 1) return invalid(cx, t, end);
            for (t[i + 1 .. end], i + 1..) |tok, j| {
                if (tok.tag != .name) return invalid(cx, t, j);
                const ci = ds.indexOf(tok.text) orelse return cx.diags.fail(error.ParseError, tok.line, "PROC NLIN: variable {s} in the ID statement is not on the input data set", .{tok.text});
                try ids.append(a, ci);
            }
        } else if (oneOf(word, &later_statements)) {
            try later.append(a, try std.ascii.allocLowerString(a, word));
        } else if (oneOf(word, &programming_words)) {
            return proc.failGap(cx.diags, t[i].line, "PROC NLIN: programming statements are not implemented (STAT-NLIN-015)", .{});
        } else if (eq(word, "format")) {
            return proc.failGap(cx.diags, t[i].line, "PROC NLIN: a FORMAT statement inside the step is not implemented", .{});
        } else if (eq(word, "where")) {
            // Applied by procInputObs above.
        } else if (parser.isMidStepSkippable(word)) {
            try parser.noteUnexecuted(cx.diags, t[i..end]);
        } else return invalid(cx, t, i);
        i = end + 1;
    }
    const body = model_tokens orelse return cx.diags.fail(error.ParseError, line(t, 0), "PROC NLIN: a MODEL statement is required", .{});
    if (params.items.len == 0) return cx.diags.fail(error.ParseError, line(t, 0), "PROC NLIN: a PARAMETERS statement is required", .{});
    s.params = params.items;
    s.gap_options = gaps.items;
    s.later = later.items;
    s.id_cols = ids.items;
    const pnames = try a.alloc([]const u8, s.params.len);
    for (s.params, pnames) |q, *n| n.* = q.name;
    s.program = try prog_stmts.parse(cx, .{ .proc_name = "PROC NLIN", .ds = ds, .params = pnames, .der = true }, prog_list.items);
    // Statements after MODEL run after the model in SAS; this file evaluates
    // the model after the whole program, which is the same only when no later
    // statement assigns a program variable.
    for (prog_list.items[model_pos.?..]) |st| if (!(st.len > 1 and eq(st[0].text, "der") and st[1].tag == .dot))
        return proc.failGap(cx.diags, st[0].line, "PROC NLIN: a programming statement other than DER. after the MODEL statement is not implemented (STAT-COMMON-032)", .{});

    // The model expression: shared expression parser, then a whitelist of the
    // node kinds this file can differentiate.
    const etoks = try a.alloc(lex.Token, body.len + 1);
    @memcpy(etoks[0..body.len], body);
    etoks[body.len] = .{ .tag = .eof };
    var ep = pe.Parser.init(a, etoks, cx.diags);
    s.model = try ep.parseExpr();
    if (ep.pos != body.len) return invalid(cx, body, ep.pos);
    s.model_toks = body;
    var cols: std.ArrayList(usize) = .empty;
    try check(cx, s, s.model, &cols, line(t, model_at));
    // ponytail: data set variables the program reads count as model
    // variables for missing-value selection; that equals SAS only for
    // straight-line programs, so fit() gaps a missing value under IF/DO.
    s.model_cols_direct = cols.items.len;
    try prog_stmts.columns(a, s.program, ds, &cols);
    s.model_cols = cols.items;

    const pb = try bys.resolve(a, ds, cx.diags);
    const bcols = try a.alloc(usize, pb.names.len);
    for (pb.names, 0..) |n, k| bcols[k] = ds.indexOf(n).?;
    s.by_cols = bcols;
    s.by_desc = pb.desc;
    s.notsorted = pb.notsorted;
    return s;
}

fn check(cx: proc.ProcCtx, s: Spec, e: *const ast.Expr, cols: *std.ArrayList(usize), l: usize) diag.Error!void {
    const gap = proc.failGap;
    switch (e.*) {
        .num => {},
        .variable => |v| {
            for (s.params) |q| if (eq(q.name, v)) return;
            if (s.program.isTarget(v)) return;
            const ci = s.input.ds.indexOf(v) orelse return cx.diags.fail(error.ParseError, l, "PROC NLIN: {s} in the MODEL expression is neither a parameter nor a variable in the input data set", .{v});
            if (s.input.ds.columns.items[ci].type != .num) return cx.diags.fail(error.ParseError, l, "PROC NLIN: character variable {s} cannot be used in the MODEL expression", .{v});
            if (std.mem.indexOfScalar(usize, cols.items, ci) == null) try cols.append(cx.arena, ci);
        },
        .unary => |u| {
            if (u.op != .neg) return gap(cx.diags, l, "PROC NLIN: logical operators in the MODEL expression are not implemented (STAT-NLIN-003)", .{});
            try check(cx, s, u.operand, cols, l);
        },
        .binary => |b| {
            switch (b.op) {
                .add, .sub, .mul, .div, .pow => {},
                else => return gap(cx.diags, l, "PROC NLIN: only + - * / ** operators are implemented in the MODEL expression (STAT-NLIN-003)", .{}),
            }
            try check(cx, s, b.lhs, cols, l);
            try check(cx, s, b.rhs, cols, l);
        },
        .call => |c| {
            if (c.args.len != 1 or !(eq(c.name, "exp") or eq(c.name, "log") or eq(c.name, "sqrt")))
                return gap(cx.diags, l, "PROC NLIN: function {s} in the MODEL expression is not implemented; only EXP, LOG and SQRT are (STAT-NLIN-003/005)", .{c.name});
            try check(cx, s, &c.args[0], cols, l);
        },
        else => return gap(cx.diags, l, "PROC NLIN: this MODEL expression form is not implemented (STAT-NLIN-003)", .{}),
    }
}

// ── Symbolic derivatives (null = identically zero) ──────────────────────────

const E = *const ast.Expr;
fn node(a: A, e: ast.Expr) !E {
    const p = try a.create(ast.Expr);
    p.* = e;
    return p;
}
fn bin(a: A, op: ast.BinOp, l: E, r: E) !E {
    if (op == .mul) {
        if (l.* == .num and l.num == 1) return r;
        if (r.* == .num and r.num == 1) return l;
    }
    return node(a, .{ .binary = .{ .op = op, .lhs = l, .rhs = r } });
}
fn neg(a: A, e: E) !E {
    return node(a, .{ .unary = .{ .op = .neg, .operand = e } });
}
fn call1(a: A, name: []const u8, arg: E) !E {
    const args = try a.alloc(ast.Expr, 1);
    args[0] = arg.*;
    return node(a, .{ .call = .{ .name = name, .args = args } });
}
fn sum(a: A, l: ?E, r: ?E) !?E {
    if (l == null) return r;
    if (r == null) return l;
    return try bin(a, .add, l.?, r.?);
}

/// d(e)/d(name) as an expression for the shared evaluator; `e` has passed `check`.
pub fn deriv(a: A, e: E, name: []const u8) error{ OutOfMemory, Unsupported }!?E {
    switch (e.*) {
        .num => return null,
        .variable => |v| return if (eq(v, name)) try node(a, .{ .num = 1 }) else null,
        .unary => |u| {
            if (u.op != .neg) return error.Unsupported;
            const d = (try deriv(a, u.operand, name)) orelse return null;
            return try neg(a, d);
        },
        .binary => |b| {
            const dl = try deriv(a, b.lhs, name);
            const dr = try deriv(a, b.rhs, name);
            switch (b.op) {
                .add => return sum(a, dl, dr),
                .sub => {
                    if (dr == null) return dl;
                    if (dl == null) return try neg(a, dr.?);
                    return try bin(a, .sub, dl.?, dr.?);
                },
                .mul => return sum(a, if (dl) |d| try bin(a, .mul, d, b.rhs) else null, if (dr) |d| try bin(a, .mul, b.lhs, d) else null),
                .div => {
                    // (u/v)' = u'/v - u*v'/(v*v)
                    const first: ?E = if (dl) |d| try bin(a, .div, d, b.rhs) else null;
                    const d = dr orelse return first;
                    const second = try bin(a, .div, try bin(a, .mul, b.lhs, d), try bin(a, .mul, b.rhs, b.rhs));
                    if (first == null) return try neg(a, second);
                    return try bin(a, .sub, first.?, second);
                },
                .pow => {
                    // (u**v)' = v*u**(v-1)*u' + u**v*log(u)*v'
                    const first: ?E = if (dl) |d| try bin(a, .mul, try bin(a, .mul, b.rhs, try bin(a, .pow, b.lhs, try bin(a, .sub, b.rhs, try node(a, .{ .num = 1 })))), d) else null;
                    const second: ?E = if (dr) |d| try bin(a, .mul, try bin(a, .mul, e, try call1(a, "log", b.lhs)), d) else null;
                    return sum(a, first, second);
                },
                else => return error.Unsupported,
            }
        },
        .call => |c| {
            if (c.args.len != 1) return error.Unsupported;
            const u: E = &c.args[0];
            const d = (try deriv(a, u, name)) orelse return null;
            if (eq(c.name, "exp")) return try bin(a, .mul, e, d);
            if (eq(c.name, "log")) return try bin(a, .div, d, u);
            if (eq(c.name, "sqrt")) return try bin(a, .div, d, try bin(a, .mul, try node(a, .{ .num = 2 }), e));
            return error.Unsupported;
        },
        else => return error.Unsupported,
    }
}

/// Denominators of `e` that depend on a parameter (pole guard in `fit`).
fn denominators(a: A, e: E, params: []const Param, out: *std.ArrayList(?E)) !void {
    switch (e.*) {
        .unary => |u| try denominators(a, u.operand, params, out),
        .binary => |b| {
            if (b.op == .div) for (params) |q| if ((deriv(a, b.rhs, q.name) catch null) != null) {
                try out.append(a, b.rhs);
                break;
            };
            try denominators(a, b.lhs, params, out);
            try denominators(a, b.rhs, params, out);
        },
        .call => |c| for (c.args) |*arg| try denominators(a, arg, params, out),
        else => {},
    }
}

// ── Fit ─────────────────────────────────────────────────────────────────────

const Model = struct {
    ev: eval.Evaluator,
    pdv: *Pdv,
    ds: *const Dataset,
    rows: []const []const Value,
    params: []const Param,
    program: prog_stmts.Program,

    /// out[m * exprs.len + k] = exprs[k] at observation m (null expression = 0).
    fn at(self: *Model, theta: []const f64, exprs: []const ?E, out: []f64) diag.Error!void {
        const cols = self.ds.columns.items;
        for (self.rows, 0..) |row, m| {
            for (cols, row) |col, v| if (col.type == .num) try self.pdv.set(col.name, v);
            for (self.params, theta) |q, v| try self.pdv.set(q.name, .{ .num = v });
            if (self.program.stmts.len > 0) try prog_stmts.exec(&self.ev, self.pdv, self.program);
            for (exprs, 0..) |e, k| out[m * exprs.len + k] = if (e) |x| switch (try self.ev.eval(x)) {
                .num => |v| v,
                else => nan,
            } else 0;
        }
    }
};

/// Gaussian elimination with partial pivoting; null when singular.
fn solve(a: A, matrix: []const f64, rhs: []const f64, p: usize) !?[]f64 {
    const m = try a.dupe(f64, matrix);
    const x = try a.dupe(f64, rhs);
    var scale: f64 = 0;
    for (m) |v| scale = @max(scale, @abs(v));
    for (0..p) |c| {
        var best = c;
        for (c + 1..p) |r| if (@abs(m[r * p + c]) > @abs(m[best * p + c])) {
            best = r;
        };
        if (!(@abs(m[best * p + c]) > 1e-13 * scale)) return null;
        if (best != c) {
            for (0..p) |k| std.mem.swap(f64, &m[c * p + k], &m[best * p + k]);
            std.mem.swap(f64, &x[c], &x[best]);
        }
        for (c + 1..p) |r| {
            const f = m[r * p + c] / m[c * p + c];
            for (c..p) |k| m[r * p + k] -= f * m[c * p + k];
            x[r] -= f * x[c];
        }
    }
    var c = p;
    while (c > 0) {
        c -= 1;
        for (c + 1..p) |k| x[c] -= m[c * p + k] * x[k];
        x[c] /= m[c * p + c];
    }
    return x;
}

// ── Missing-values NOTE position (SAS 9.4 runs, 2026-11-29) ────────────────
//
// SAS evaluates the model on an observation with a missing MODEL variable and
// prints, once per BY group, "(rows) AT 1/(line):(column)". Observed rule: a
// missing variable that is the direct argument of a function or the base of
// `**` with a parameter exponent is reported at that `(` / `**`; any other
// missing variable at the root of the expression (its operator, or the `(`
// of a root function call). Verified shapes: b*x, x*b, -b*x, (x*b), b/x,
// b*(x-1), a*(b+x), a-b*x, b+c*x, a*x+b*z, a*x*z+b, x*b+b*b, a*x+b*x*x,
// b*x**2, t1*x/(t2+x), b*exp(c*x), a+b*exp(-c*x), exp(b*x), a+b*log(x),
// b*x**c, a+b*x**c, x**b. With several missing operands only the first
// operation in evaluation order counts (a*x+b*log(x): the root `+`;
// a*log(x)+x**b: the `(` of LOG), once per row. Everything else is a loud gap.

const Shape = struct {
    const Kind = enum { add, mul, pow, neg, call, num, name };
    kind: Kind,
    tok: usize,
    kids: [2]usize = .{ 0, 0 },
    parent: ?usize = null,
};

const Shapes = struct {
    a: A,
    toks: []const lex.Token,
    pos: usize = 0,
    nodes: std.ArrayList(Shape) = .empty,

    fn add(self: *Shapes, n: Shape, kids: []const usize) error{ OutOfMemory, Shape }!usize {
        const k = self.nodes.items.len;
        var nd = n;
        for (kids, 0..) |c, j| {
            nd.kids[j] = c;
            self.nodes.items[c].parent = k;
        }
        try self.nodes.append(self.a, nd);
        return k;
    }
    fn tag(self: *Shapes) lex.Tag {
        return if (self.pos < self.toks.len) self.toks[self.pos].tag else .eof;
    }
    fn bin(self: *Shapes, min: u8) error{ OutOfMemory, Shape }!usize {
        var lhs = try self.unary();
        while (true) {
            const prec: u8 = switch (self.tag()) {
                .plus, .minus => 1,
                .star, .slash => 2,
                .star2 => 3,
                else => break,
            };
            if (prec < min) break;
            const op = self.pos;
            self.pos += 1;
            const rhs = try self.bin(if (prec == 3) 3 else prec + 1);
            lhs = try self.add(.{ .kind = switch (prec) {
                1 => .add,
                2 => .mul,
                else => .pow,
            }, .tok = op }, &.{ lhs, rhs });
        }
        return lhs;
    }
    fn unary(self: *Shapes) error{ OutOfMemory, Shape }!usize {
        switch (self.tag()) {
            .minus => {
                const op = self.pos;
                self.pos += 1;
                const e = try self.bin(3);
                return self.add(.{ .kind = .neg, .tok = op }, &.{e});
            },
            .plus => {
                self.pos += 1;
                return self.bin(3);
            },
            else => return self.primary(),
        }
    }
    fn primary(self: *Shapes) error{ OutOfMemory, Shape }!usize {
        const k = self.pos;
        switch (self.tag()) {
            .number => {
                self.pos += 1;
                return self.add(.{ .kind = .num, .tok = k }, &.{});
            },
            .name => {
                self.pos += 1;
                if (self.tag() != .lparen) return self.add(.{ .kind = .name, .tok = k }, &.{});
                self.pos += 1;
                const arg = try self.bin(1);
                if (self.tag() != .rparen) return error.Shape;
                self.pos += 1;
                return self.add(.{ .kind = .call, .tok = k + 1 }, &.{arg});
            },
            .lparen => {
                self.pos += 1;
                const e = try self.bin(1);
                if (self.tag() != .rparen) return error.Shape;
                self.pos += 1;
                return e;
            },
            else => return error.Shape,
        }
    }
};

/// The token index SAS reports for a row's missing MODEL variables: null when
/// none is missing, ?null when the position is not verified.
fn missingPlace(a: A, s: Spec, row: []const Value) error{OutOfMemory}!??usize {
    var any = false;
    for (s.model_cols) |ci| any = any or std.math.isNan(row[ci].num);
    if (!any) return null;
    var sh: Shapes = .{ .a = a, .toks = s.model_toks };
    const root = sh.bin(1) catch |e| switch (e) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Shape => return @as(?usize, null),
    };
    if (sh.pos != s.model_toks.len) return @as(?usize, null);
    const nodes = sh.nodes.items;
    const root_tok: ?usize = switch (nodes[root].kind) {
        .add, .mul, .pow, .call => nodes[root].tok,
        else => null,
    };
    var place: ?usize = null;
    var first_event: usize = std.math.maxInt(usize);
    for (nodes, 0..) |n, k| {
        if (n.kind != .name) continue;
        const name = s.model_toks[n.tok].text;
        var is_param = false;
        for (s.params) |q| is_param = is_param or eq(q.name, name);
        if (is_param) continue;
        const ci = s.input.ds.indexOf(name) orelse continue;
        if (!std.math.isNan(row[ci].num)) continue;
        const par = n.parent orelse return @as(?usize, null);
        const pn = nodes[par];
        var hit: ?usize = null;
        var outer = par; // ancestors above this one must be + - * /
        var chain = false;
        switch (pn.kind) {
            .call => hit = pn.tok,
            .pow => {
                const ex = nodes[pn.kids[1]];
                if (pn.kids[0] != k) return @as(?usize, null);
                var param_exp = false;
                if (ex.kind == .name) for (s.params) |q| {
                    param_exp = param_exp or eq(q.name, s.model_toks[ex.tok].text);
                };
                if (param_exp) {
                    hit = pn.tok;
                } else if (ex.kind == .num) {
                    const v = std.fmt.parseFloat(f64, s.model_toks[ex.tok].text) catch return @as(?usize, null);
                    if (v != 2) return @as(?usize, null);
                    chain = true;
                } else return @as(?usize, null);
            },
            .add, .mul => {
                chain = true;
            },
            else => return @as(?usize, null),
        }
        if (chain) {
            // Reported at the root; a `**` above the variable is not verified.
            var up: ?usize = nodes[outer].parent;
            if (pn.kind == .pow) up = pn.parent;
            while (up) |u| : (up = nodes[u].parent) if (nodes[u].kind == .pow) return @as(?usize, null);
            hit = root_tok orelse return @as(?usize, null);
        } else {
            while (nodes[outer].parent) |u| : (outer = u) switch (nodes[u].kind) {
                .add, .mul => {},
                else => return @as(?usize, null),
            };
        }
        // The first operation (in evaluation order) that meets a missing
        // value is the one reported; nodes are stored in that order.
        const event = par;
        if (event < first_event) {
            first_event = event;
            place = hit;
        }
    }
    if (place) |p0| return p0;
    return @as(?usize, null);
}

/// Fit one BY group. Every condition the reference listing does not verify is
/// a loud gap.
pub fn fit(cx: proc.ProcCtx, s: Spec, rows: []const []const Value) diag.Error!Fit {
    const a = cx.arena;
    const gap = proc.failGap;
    const p = s.params.len;
    if (s.method != .marquardt and s.method != .gauss) return gap(cx.diags, 0, "PROC NLIN: only METHOD=MARQUARDT and METHOD=GAUSS are verified against SAS output; METHOD={s} is not implemented (STAT-NLIN-002/006)", .{@tagName(s.method)});
    if (s.hougaard and s.program.stmts.len > 0) return gap(cx.diags, 0, "PROC NLIN: HOUGAARD with programming statements is not implemented (STAT-NLIN-011/015)", .{});

    // Missing Values (p.7024): an observation with a missing dependent or
    // model variable is not used.
    var kept: std.ArrayList([]const Value) = .empty;
    var note_tok: ?usize = null;
    var note_rows: usize = 0;
    for (rows) |row| {
        var ok = !std.math.isNan(row[s.dependent].num);
        for (s.model_cols) |ci| ok = ok and !std.math.isNan(row[ci].num);
        // SAS still evaluates the model on such a row and prints a "Missing
        // values were generated" NOTE with its source position inside the
        // listing (see `missingPlace`).
        if (s.program.stmts.len > 0) {
            for (s.model_cols) |ci| if (std.math.isNan(row[ci].num))
                return gap(cx.diags, 0, "PROC NLIN: a missing MODEL variable with programming statements is not implemented (STAT-NLIN-001/015: statement numbers of the missing-values NOTE)", .{});
        } else if (try missingPlace(a, s, row)) |place| {
            const place_tok = place orelse return gap(cx.diags, 0, "PROC NLIN: a missing value in a MODEL variable at this position of the MODEL expression is not verified (STAT-NLIN-001: missing-values NOTE position)", .{});
            if (note_tok) |prev| if (prev != place_tok) return gap(cx.diags, 0, "PROC NLIN: missing values generated at more than one place of the MODEL expression are not verified (STAT-NLIN-001)", .{});
            note_tok = place_tok;
            note_rows += 1;
        }
        if (!ok and !s.program.straight and !std.math.isNan(row[s.dependent].num)) {
            var direct = true;
            for (s.model_cols[0..s.model_cols_direct]) |ci| direct = direct and !std.math.isNan(row[ci].num);
            if (direct) return gap(cx.diags, 0, "PROC NLIN: a missing value read by conditional programming statements is not implemented (STAT-COMMON-032)", .{});
        }
        if (ok) try kept.append(a, row);
    }
    const n = kept.items.len;
    if (n <= p) return gap(cx.diags, 0, "PROC NLIN: a fit with {d} usable observations and {d} parameters is not implemented (STAT-NLIN-002)", .{ n, p });
    const y = try a.alloc(f64, n);
    var total: f64 = 0;
    for (kept.items, y) |row, *v| {
        v.* = row[s.dependent].num;
        total += v.* * v.*;
    }

    const pdv = try a.create(Pdv);
    pdv.* = Pdv.init(a);
    var model: Model = .{ .ev = .{ .arena = a, .pdv = pdv, .diags = cx.diags, .call_fn = &functions.dispatch }, .pdv = pdv, .ds = s.input.ds, .rows = kept.items, .params = s.params, .program = s.program };
    const exprs = try a.alloc(?E, p + 1);
    exprs[0] = s.model;
    for (s.params, 1..) |q, k| {
        // DER.parm supplied by the program: its value is the derivative.
        if (s.program.der[k - 1]) |slot| {
            exprs[k] = try node(a, .{ .variable = slot });
            continue;
        }
        // Automatic derivative through straight-line program variables.
        if (s.program.targets.len > 0 and !s.program.straight) return gap(cx.diags, 0, "PROC NLIN: automatic derivatives through conditional or repeated programming statements are not implemented; supply DER.{s} (STAT-NLIN-005/015)", .{q.name});
        const body = if (s.program.targets.len > 0) try prog_stmts.inline_(a, s.program, s.model) else s.model;
        exprs[k] = deriv(a, body, q.name) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.Unsupported => return gap(cx.diags, 0, "PROC NLIN: the MODEL expression cannot be differentiated (STAT-NLIN-005)", .{}),
        };
    }
    const only_f = exprs[0..1];
    const vals = try a.alloc(f64, n * (p + 1));
    const fv = try a.alloc(f64, n);
    const State = struct {
        fn sse(m: *Model, th: []const f64, ex: []const ?E, buf: []f64, yy: []const f64) diag.Error!f64 {
            try m.at(th, ex, buf);
            var t: f64 = 0;
            for (buf, yy) |f, v| t += (v - f) * (v - f);
            return t;
        }
    };

    // Grid of starting values: the point with the smallest SSE starts the fit.
    var multi: usize = 0;
    var grid_n: usize = 1;
    for (s.params) |q| if (q.values.len > 1) {
        multi += 1;
        grid_n = q.values.len;
    };
    if (multi > 1) return gap(cx.diags, 0, "PROC NLIN: a starting-value grid over more than one parameter is not verified (STAT-NLIN-008)", .{});
    const grid = try a.alloc(f64, grid_n * (p + 1));
    const theta = try a.alloc(f64, p);
    var best: usize = 0;
    for (0..grid_n) |g| {
        const row = grid[g * (p + 1) ..][0 .. p + 1];
        for (s.params, 0..) |q, k| row[k] = if (q.values.len > 1) q.values[g] else q.values[0];
        row[p] = try State.sse(&model, row[0..p], only_f, fv, y);
        if (!std.math.isFinite(row[p])) return gap(cx.diags, 0, "PROC NLIN: a model that cannot be evaluated at the starting values is not implemented (STAT-NLIN-005)", .{});
        if (row[p] < grid[best * (p + 1) + p]) best = g;
    }
    @memcpy(theta, grid[best * (p + 1) ..][0..p]);
    var sse = grid[best * (p + 1) + p];

    var history: std.ArrayList(f64) = .empty;
    try history.appendSlice(a, theta);
    try history.append(a, sse);
    const xtx = try a.alloc(f64, p * p);
    const g = try a.alloc(f64, p);
    const damped = try a.alloc(f64, p * p);
    const trial = try a.alloc(f64, p);
    const prev = try a.alloc(f64, p);
    // RPC divides this step by the previous estimate: the full Gauss-Newton
    // step before any halving (SAS 9.4 runs with MAXITER=1/2: RPC equals the
    // PPC of the previous iterate), the accepted step for Marquardt.
    const prev_step = try a.alloc(f64, p);
    var den_list: std.ArrayList(?E) = .empty;
    try denominators(a, s.model, s.params, &den_list);
    const dens = den_list.items;
    const den_now = try a.alloc(f64, n * dens.len);
    const den_new = try a.alloc(f64, n * dens.len);
    var prev_sse: f64 = nan;
    var lambda: f64 = 1e-7; // Marquardt: lambda starts at 1E-7, /10 on success, *10 on failure
    var iterations: usize = 0;
    var r: f64 = nan;
    var gn: []f64 = undefined;
    var converged = true;
    var subiterations: usize = 0;
    while (true) {
        try model.at(theta, exprs, vals);
        @memset(xtx, 0);
        @memset(g, 0);
        for (0..n) |m| {
            const v = vals[m * (p + 1) ..][0 .. p + 1];
            const res = y[m] - v[0];
            for (0..p) |i| {
                g[i] += v[1 + i] * res;
                for (0..p) |j| xtx[i * p + j] += v[1 + i] * v[1 + j];
            }
        }
        for (xtx) |v| if (!std.math.isFinite(v)) return gap(cx.diags, 0, "PROC NLIN: derivatives that cannot be evaluated are not implemented (STAT-NLIN-005)", .{});
        gn = (try solve(a, xtx, g, p)) orelse return gap(cx.diags, 0, "PROC NLIN: a singular Jacobian cross-product matrix is not implemented (STAT-NLIN-006)", .{});
        if (!(sse > 0)) return gap(cx.diags, 0, "PROC NLIN: an exact fit (zero residual sum of squares) is not verified (STAT-NLIN-006)", .{});
        var quad: f64 = 0;
        for (g, gn) |u, v| quad += u * v;
        // R = sqrt(r'X(X'X)^-1 X'r / SSE): the relative offset convergence measure.
        r = @sqrt(@max(quad, 0) / sse);
        if (r < s.converge) break;
        if (iterations >= s.maxiter) {
            converged = false;
            break;
        }
        var tries: usize = 0;
        // ponytail: SAS 9.4 runs show that the iteration after a halved
        // Gauss-Newton step does not start from the full step (it takes a
        // shorter one without counting a subiteration); that rule is not
        // reproduced, so only a halved step that ends the fit is verified.
        if (subiterations > 0) return gap(cx.diags, 0, "PROC NLIN: a Gauss-Newton iteration after a step-halving iteration is not verified (STAT-NLIN-006)", .{});
        const new_sse = if (s.method == .gauss) gauss: {
            // Gauss-Newton with step halving (p.7029): the full step first,
            // halved until the sum of squares decreases (MAXSUBIT=30).
            var step: f64 = 1;
            while (tries <= 30) : (tries += 1) {
                for (trial, theta, gn) |*tv, b, dv| tv.* = b + step * dv;
                const t = try State.sse(&model, trial, only_f, fv, y);
                if (t < sse) {
                    subiterations += tries;
                    break :gauss t;
                }
                step /= 2;
            }
            return gap(cx.diags, 0, "PROC NLIN: no Gauss-Newton step reduces the sum of squares; this is not implemented (STAT-NLIN-006)", .{});
        } else while (true) : (tries += 1) {
            if (tries > 60) return gap(cx.diags, 0, "PROC NLIN: no Marquardt step reduces the sum of squares; this is not implemented (STAT-NLIN-006)", .{});
            @memcpy(damped, xtx);
            for (0..p) |i| damped[i * p + i] *= 1 + lambda;
            if (try solve(a, damped, g, p)) |d| {
                for (trial, theta, d) |*tv, b, dv| tv.* = b + dv;
                const t = try State.sse(&model, trial, only_f, fv, y);
                if (t < sse) {
                    // ponytail: SAS 9.4 runs from far starts take different
                    // Marquardt steps once a lambda is rejected; only paths
                    // without a rejection match the references.
                    if (tries > 0) return gap(cx.diags, 0, "PROC NLIN: a Marquardt iteration that must increase lambda is not verified (STAT-NLIN-006)", .{});
                    lambda /= 10;
                    break t;
                }
            }
            lambda *= 10;
        };
        if (dens.len > 0) {
            // ponytail: a step on which a denominator of the model changes
            // sign for some observation passes through a pole; a SAS 9.4 run
            // of such a path (Michaelis-Menten from theta2=1 to theta2<0)
            // takes steps that plain halving does not reproduce.
            try model.at(theta, dens, den_now);
            try model.at(trial, dens, den_new);
            for (den_now, den_new) |u, v| if ((u > 0) != (v > 0) or u == 0 or v == 0)
                return gap(cx.diags, 0, "PROC NLIN: an iteration step across a pole of the MODEL expression is not verified (STAT-NLIN-006)", .{});
        }
        @memcpy(prev, theta);
        if (s.method == .gauss) {
            @memcpy(prev_step, gn);
        } else {
            for (prev_step, trial, theta) |*d, tv, b| d.* = tv - b;
        }
        prev_sse = sse;
        @memcpy(theta, trial);
        sse = new_sse;
        iterations += 1;
        try history.appendSlice(a, theta);
        try history.append(a, sse);
    }
    // Without an iteration RPC and Object are missing (SAS prints `.`).
    var f: Fit = .{ .missing_note = if (note_tok) |k| .{ .count = note_rows, .line = s.model_toks[k].line, .col = s.model_toks[k].col } else null, .read = rows.len, .used = n, .missing = rows.len - n, .p = p, .grid = grid, .history = history.items, .iterations = iterations, .theta = theta, .sse = sse, .r = r, .ppc = 0, .ppc_i = 0, .rpc = if (iterations == 0) nan else 0, .rpc_i = 0, .object = if (iterations == 0) nan else @abs(prev_sse - sse) / (prev_sse + 1e-6), .total_ss = total, .mse = sse / @as(f64, @floatFromInt(n - p)), .se = &.{}, .lower = &.{}, .upper = &.{}, .skew = &.{}, .corr = &.{}, .converged = converged, .subiterations = subiterations };
    // PPC: prospective relative parameter change of the next Gauss-Newton
    // step; RPC: retrospective relative change of the last step.
    for (0..p) |i| {
        const ppc = @abs(gn[i]) / (@abs(theta[i]) + 1e-6);
        if (ppc > f.ppc) {
            f.ppc = ppc;
            f.ppc_i = i;
        }
        if (iterations == 0) continue;
        const rpc = @abs(prev_step[i]) / (@abs(prev[i]) + 1e-6);
        if (rpc > f.rpc) {
            f.rpc = rpc;
            f.rpc_i = i;
        }
    }

    // A constant in the column space of the Jacobian = a model with an
    // intercept: corrected-total ANOVA (SAS 9.4 runs, GAUSS and MARQUARDT).
    const ones = try a.alloc(f64, p);
    @memset(ones, 0);
    for (0..n) |m| for (0..p) |i| {
        ones[i] += vals[m * (p + 1) + 1 + i];
    };
    const c1 = (try solve(a, xtx, ones, p)).?;
    var fitted: f64 = 0;
    for (ones, c1) |u, v| fitted += u * v;
    const nf: f64 = @floatFromInt(n);
    if (nf - fitted < 1e-8 * nf) {
        var mean: f64 = 0;
        for (y) |v| mean += v;
        mean /= nf;
        var css: f64 = 0;
        for (y) |v| css += (v - mean) * (v - mean);
        f.corrected = true;
        f.corrected_ss = css;
    }

    // (X'X)^-1
    const inv = try a.alloc(f64, p * p);
    const unit = try a.alloc(f64, p);
    for (0..p) |j| {
        @memset(unit, 0);
        unit[j] = 1;
        const col = (try solve(a, xtx, unit, p)).?;
        for (0..p) |i| inv[i * p + j] = col[i];
    }
    const se = try a.alloc(f64, p);
    const lower = try a.alloc(f64, p);
    const upper = try a.alloc(f64, p);
    const corr = try a.alloc(f64, p * p);
    const tc = reg_fit.tCritical(s.alpha, n - p);
    for (0..p) |i| {
        se[i] = @sqrt(f.mse * inv[i * p + i]);
        lower[i] = theta[i] - tc * se[i];
        upper[i] = theta[i] + tc * se[i];
        for (0..p) |j| corr[i * p + j] = if (i == j) 1 else inv[i * p + j] / @sqrt(inv[i * p + i] * inv[j * p + j]);
    }
    f.se = se;
    f.lower = lower;
    f.upper = upper;
    f.corr = corr;

    if (s.hougaard) {
        // Hougaard's skewness: E[(b_i - E b_i)^3] = -mse^2 * sum_jkl
        // L_ij L_ik L_il (W_jkl + W_kjl + W_lkj), W_jkl = sum_m J_mj H_mkl,
        // L = (X'X)^-1, standardised by (mse * L_ii)^1.5.
        const second = try a.alloc(?E, p * p);
        for (0..p) |k| for (0..p) |l| {
            second[k * p + l] = if (exprs[1 + k]) |d1| deriv(a, d1, s.params[l].name) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                error.Unsupported => return gap(cx.diags, 0, "PROC NLIN: second derivatives of the MODEL expression are not available (STAT-NLIN-011)", .{}),
            } else null;
        };
        const h = try a.alloc(f64, n * p * p);
        try model.at(theta, second, h);
        const w = try a.alloc(f64, p * p * p);
        @memset(w, 0);
        for (0..n) |m| for (0..p) |j| for (0..p * p) |kl| {
            w[j * p * p + kl] += vals[m * (p + 1) + 1 + j] * h[m * p * p + kl];
        };
        const skew = try a.alloc(f64, p);
        for (0..p) |i| {
            var third: f64 = 0;
            for (0..p) |j| for (0..p) |k| for (0..p) |l| {
                third += inv[i * p + j] * inv[i * p + k] * inv[i * p + l] * (w[(j * p + k) * p + l] + w[(k * p + j) * p + l] + w[(l * p + k) * p + j]);
            };
            skew[i] = -f.mse * f.mse * third / std.math.pow(f64, f.mse * inv[i * p + i], 1.5);
            if (!std.math.isFinite(skew[i])) return gap(cx.diags, 0, "PROC NLIN: Hougaard's skewness could not be evaluated (STAT-NLIN-011)", .{});
        }
        f.skew = skew;
    }
    return f;
}

// ── Listing ─────────────────────────────────────────────────────────────────

fn padLeft(a: A, out: *Out, text: []const u8, width: usize) !void {
    if (text.len < width) try out.appendNTimes(a, ' ', width - text.len);
    try out.appendSlice(a, text);
}
fn padRight(a: A, out: *Out, text: []const u8, width: usize) !void {
    try out.appendSlice(a, text);
    if (text.len < width) try out.appendNTimes(a, ' ', width - text.len);
}
/// The D8.3-style cell of the NLIN tables: decimals follow the magnitude
/// (reference: 0.00313, 0.0741, 19.6606, 158.1, 3075.4, 88537.2, 290116, 0).
pub fn cell(a: A, x: f64) ![]const u8 {
    if (x == 0) return "0";
    const ax = @abs(x);
    const decimals: usize = if (ax < 0.01) @intFromFloat(@min(14, 2 - @floor(std.math.log10(ax)))) else if (ax < 100) 4 else if (ax < 100000) 1 else 0;
    return std.fmt.allocPrint(a, "{d:.[1]}", .{ x, decimals });
}
fn best8(a: A, x: f64) ![]const u8 {
    if (std.math.isNan(x)) return ".";
    const text = std.mem.trim(u8, try fmt.apply(a, .{ .num = x }, "BEST8."), " ");
    // The reference prints 7.83E-5 as 0.000078: fixed notation down to 1E-5.
    if (@abs(x) >= 1e-5 and @abs(x) < 1 and std.mem.indexOfScalar(u8, text, 'E') != null) return std.fmt.allocPrint(a, "{d:.6}", .{x});
    return text;
}
fn summary(a: A, out: *Out, label: []const u8, value: []const u8, width: usize) !void {
    try out.appendSlice(a, label);
    try padLeft(a, out, value, width - label.len);
    try out.append(a, '\n');
}
fn heading(a: A, out: *Out, s: Spec, method: bool) !void {
    try out.print(a, "\nThe NLIN Procedure\nDependent Variable {s}\n", .{s.input.ds.columns.items[s.dependent].name});
    if (method) try out.print(a, "Method: {s}\n", .{methodName(s)});
    try out.append(a, '\n');
}

fn colWidth(name: []const u8) usize {
    return @max(12, name.len + 4);
}
/// ponytail: a convergence measure below 1024 machine epsilons (2.3E-13) is
/// the rounding noise of the normal-equation solve at an exact least-squares
/// point (a linear model after one Gauss-Newton step: 1.84E-14 for
/// a*x+b*log(x)); the SAS references print 0 there. The smallest real R/PPC
/// in the references is 8.33E-10. Larger values print as computed.
fn noise(x: f64) f64 {
    return if (@abs(x) < 1024 * std.math.floatEps(f64)) 0 else x;
}
/// PPC(name) / RPC(name): the references name the parameter only above
/// 1E-8 (named down to 5.434E-7, unnamed from 6.75E-9 and for 0 or `.`).
fn measureLabel(a: A, label: []const u8, x: f64, name: []const u8) ![]const u8 {
    if (!(x > 1e-8)) return label;
    return std.fmt.allocPrint(a, "{s}({s})", .{ label, name });
}
fn methodName(s: Spec) []const u8 {
    return if (s.method == .gauss) "Gauss-Newton" else "Marquardt";
}

fn render(a: A, out: *Out, s: Spec, f: Fit) !void {
    const p = f.p;
    if (f.grid.len > p + 1) {
        try heading(a, out, s, false);
        const width = 8 + 12 * p;
        try out.appendNTimes(a, ' ', (width - @min(width, 11) + 1) / 2);
        try out.appendSlice(a, "Grid Search\n");
        try padLeft(a, out, "Sum of", width);
        try out.append(a, '\n');
        for (s.params, 0..) |q, k| try padLeft(a, out, q.name, if (k == 0) 8 else 12);
        try padLeft(a, out, "Squares", 12);
        try out.appendSlice(a, "\n\n");
        var g: usize = 0;
        while (g < f.grid.len) : (g += p + 1) {
            for (f.grid[g..][0 .. p + 1], 0..) |v, k| try padLeft(a, out, try cell(a, v), if (k == 0) 8 else 12);
            try out.append(a, '\n');
        }
    }
    try heading(a, out, s, true);
    // Parameter columns widen for long names: 12 for theta1 (STAT-NLIN-001
    // reference), 13 for intercept (STAT-COMMON-032 reference).
    var width: usize = 17;
    for (s.params) |q| width += colWidth(q.name);
    try out.appendNTimes(a, ' ', (width - @min(width, 14)) / 2);
    try out.appendSlice(a, "Iterative Phase\n");
    try padLeft(a, out, "Sum of", width);
    try out.appendSlice(a, "\n Iter");
    for (s.params) |q| try padLeft(a, out, q.name, colWidth(q.name));
    try padLeft(a, out, "Squares", 12);
    try out.appendSlice(a, "\n\n");
    var it: usize = 0;
    while (it * (p + 1) < f.history.len) : (it += 1) {
        try out.print(a, "{d:>5}", .{it});
        for (f.history[it * (p + 1) ..][0 .. p + 1], 0..) |v, k| try padLeft(a, out, try cell(a, v), if (k < p) colWidth(s.params[k].name) else 12);
        try out.append(a, '\n');
    }
    // Estimation Summary: two columns, the longest label and the longest
    // value plus 4 (33 with Marquardt, 36 with Gauss-Newton, 37 with the
    // Subiterations rows in the references); R and PPC at rounding-noise
    // level print as 0 (see `noise`).
    var rows: std.ArrayList([2][]const u8) = .empty;
    try rows.append(a, .{ "Method", methodName(s) });
    try rows.append(a, .{ "Iterations", try std.fmt.allocPrint(a, "{d}", .{f.iterations}) });
    if (f.subiterations > 0) {
        try rows.append(a, .{ "Subiterations", try std.fmt.allocPrint(a, "{d}", .{f.subiterations}) });
        try rows.append(a, .{ "Average Subiterations", try best8(a, @as(f64, @floatFromInt(f.subiterations)) / @as(f64, @floatFromInt(f.iterations))) });
    }
    try rows.append(a, .{ "R", try best8(a, noise(f.r)) });
    try rows.append(a, .{ try measureLabel(a, "PPC", noise(f.ppc), s.params[f.ppc_i].name), try best8(a, noise(f.ppc)) });
    try rows.append(a, .{ try measureLabel(a, "RPC", f.rpc, s.params[f.rpc_i].name), try best8(a, f.rpc) });
    try rows.append(a, .{ "Object", try best8(a, f.object) });
    try rows.append(a, .{ "Objective", try best8(a, f.sse) });
    try rows.append(a, .{ "Observations Read", try std.fmt.allocPrint(a, "{d}", .{f.read}) });
    try rows.append(a, .{ "Observations Used", try std.fmt.allocPrint(a, "{d}", .{f.used}) });
    try rows.append(a, .{ "Observations Missing", try std.fmt.allocPrint(a, "{d}", .{f.missing}) });
    var lw: usize = 0;
    var vw: usize = 0;
    for (rows.items) |r| {
        lw = @max(lw, r[0].len);
        vw = @max(vw, r[1].len);
    }
    const sw = lw + vw + 4;
    // Both messages are padded to 64 columns in the references.
    // The missing-values NOTE follows the history (after the MAXITER
    // WARNING) in the SAS 9.4 runs; statement 1 is the MODEL statement.
    if (!f.converged) try out.appendSlice(a, "WARNING: Maximum number of iterations exceeded.\n");
    if (f.missing_note) |m| try out.print(a, "NOTE: Missing values were generated as a result of performing an operation on missing values." ++ " " ** 7 ++ "Each place is given by (number of times) AT \n      (statement)/(line):(column).\n\n\n{d} AT 1/{d}:{d}\n", .{ m.count, m.line, m.col });
    if (f.converged) {
        try out.appendSlice(a, "\n\nNOTE: Convergence criterion met." ++ " " ** 32 ++ "\n\n\n");
    } else {
        try out.appendSlice(a, "\n\nWARNING: PROC NLIN failed to converge." ++ " " ** 26 ++ "\n\n\n");
    }
    const title = if (f.converged) "Estimation Summary" else "Estimation Summary (Not Converged)";
    try out.appendNTimes(a, ' ', (sw - @min(sw, title.len)) / 2);
    try out.print(a, "{s}\n\n", .{title});
    for (rows.items) |r| try summary(a, out, r[0], r[1], sw);

    if (f.corrected) try out.appendSlice(a, "\n\n") else try out.appendSlice(a, "\n\nNOTE: An intercept was not specified for this model.\n\n");
    try out.appendSlice(a, "                                  Sum of        Mean               Approx\n");
    try out.appendSlice(a, "Source                    DF     Squares      Square    F Value    Pr > F\n\n");
    const model_df = if (f.corrected) p - 1 else p;
    const model_ss = (if (f.corrected) f.corrected_ss else f.total_ss) - f.sse;
    const ms = model_ss / @as(f64, @floatFromInt(model_df));
    const fvalue = ms / f.mse;
    const prob = reg_fit.fProbability(fvalue, model_df, f.used - p);
    try out.print(a, "{s:<18}{d:>10}", .{ "Model", model_df });
    try padLeft(a, out, try cell(a, model_ss), 12);
    try padLeft(a, out, try cell(a, ms), 12);
    var ftext = try std.fmt.allocPrint(a, "{d:.2}", .{fvalue});
    if (ftext.len > 7) ftext = try std.fmt.allocPrint(a, "{d:.1}", .{fvalue});
    if (ftext.len > 7) ftext = try std.fmt.allocPrint(a, "{d:.0}", .{fvalue});
    try padLeft(a, out, ftext, 11);
    try padLeft(a, out, if (prob < 0.0001) "<.0001" else try std.fmt.allocPrint(a, "{d:.4}", .{prob}), 10);
    try out.print(a, "\n{s:<18}{d:>10}", .{ "Error", f.used - p });
    try padLeft(a, out, try cell(a, f.sse), 12);
    try padLeft(a, out, try cell(a, f.mse), 12);
    try out.appendNTimes(a, ' ', 21);
    if (f.corrected) {
        try out.print(a, "\n{s:<18}{d:>10}", .{ "Corrected Total", f.used - 1 });
        try padLeft(a, out, try cell(a, f.corrected_ss), 12);
    } else {
        try out.print(a, "\n{s:<18}{d:>10}", .{ "Uncorrected Total", f.used });
        try padLeft(a, out, try cell(a, f.total_ss), 12);
    }
    try out.appendNTimes(a, ' ', 33);

    const level = (1 - s.alpha) * 100;
    const level_text = if (@abs(level - @round(level)) < 1e-9) try std.fmt.allocPrint(a, "{d:.0}", .{level}) else try std.fmt.allocPrint(a, "{d}", .{level});
    if (s.hougaard) {
        try out.print(a, "\n\n\n                              Approx       Approximate {s}%\n", .{level_text});
        try out.appendSlice(a, "Parameter      Estimate    Std Error      Confidence Limits");
        try out.appendSlice(a, "     Skewness");
    } else {
        // Without the Skewness column the label fits on one line (reference).
        try out.print(a, "\n\n\n                              Approx\nParameter      Estimate    Std Error    Approximate {s}% Confidence Limits", .{level_text});
    }
    try out.appendSlice(a, "\n\n");
    var name_width: usize = 6;
    for (s.params) |q| name_width = @max(name_width, q.name.len);
    for (s.params, 0..) |q, i| {
        try padRight(a, out, q.name, @max(11, name_width + 1));
        try padLeft(a, out, try cell(a, f.theta[i]), 12);
        try padLeft(a, out, try cell(a, f.se[i]), 13);
        try padLeft(a, out, try cell(a, f.lower[i]), 12);
        try padLeft(a, out, try cell(a, f.upper[i]), 12);
        if (s.hougaard) try padLeft(a, out, try cell(a, f.skew[i]), 12);
        try out.append(a, '\n');
    }

    // The matrix is as wide as the longest parameter name plus 16 per
    // column; a title wider than that wraps word by word, each line
    // centered (one-parameter reference: Approximate / Correlation / Matrix).
    var corr_name: usize = 0;
    for (s.params) |q| corr_name = @max(corr_name, q.name.len);
    const cwidth = corr_name + 16 * p;
    try out.appendSlice(a, "\n\n");
    var words = std.mem.tokenizeScalar(u8, "Approximate Correlation Matrix", ' ');
    var pending: Out = .empty;
    while (words.next()) |word| {
        if (pending.items.len > 0 and pending.items.len + 1 + word.len > cwidth) {
            try out.appendNTimes(a, ' ', (cwidth - @min(cwidth, pending.items.len)) / 2);
            try out.print(a, "{s}\n", .{pending.items});
            pending.clearRetainingCapacity();
        }
        if (pending.items.len > 0) try pending.append(a, ' ');
        try pending.appendSlice(a, word);
    }
    try out.appendNTimes(a, ' ', (cwidth - @min(cwidth, pending.items.len)) / 2);
    try out.print(a, "{s}\n", .{pending.items});
    try out.appendNTimes(a, ' ', corr_name);
    for (s.params) |q| try padLeft(a, out, q.name, 16);
    try out.appendSlice(a, "\n\n");
    for (s.params, 0..) |q, i| {
        try padRight(a, out, q.name, corr_name);
        for (0..p) |j| try padLeft(a, out, try std.fmt.allocPrint(a, "{d:.7}", .{f.corr[i * p + j]}), 16);
        try out.append(a, '\n');
    }
}

pub fn run(cx: proc.ProcCtx, out: *Out, t: []const lex.Token) diag.Error!void {
    const a = cx.arena;
    const s = try parse(cx, t);
    const ds = s.input.ds;
    const l0 = line(t, 0);
    const gap = proc.failGap;
    const groups = try by.checkedSlices(a, ds, s.by_cols, s.by_desc, s.notsorted, cx.diags);

    // Boundaries owned by later NLIN tickets: fail visibly, print nothing.
    if (s.later.len > 0) return gap(cx.diags, l0, "PROC NLIN: the {s} statement is not implemented (STAT-NLIN-004/008..012)", .{s.later[0]});
    if (s.gap_options.len > 0) return gap(cx.diags, l0, "PROC NLIN: PROC statement option {s} is not implemented (STAT-NLIN-002/006/011..014)", .{s.gap_options[0]});

    // An empty input (reference: zero observations, no BY): DER notes, a
    // WARNING and no listing.
    var total_rows: usize = 0;
    for (groups) |group| total_rows += group.rows.len;
    if (total_rows == 0 and s.by_cols.len == 0) {
        for (s.params, 0..) |q, k| if (s.program.der[k] == null) try cx.diags.note(0, "DER.{s} not initialized or missing. It will be computed automatically.", .{q.name});
        try cx.diags.warnStatus(0, "Zero observations could be evaluated.", .{});
        return;
    }
    var body: Out = .empty;
    const fits = try a.alloc(Fit, groups.len);
    for (groups, fits) |group, *f| {
        f.* = try fit(cx, s, group.rows);
        if (s.by_cols.len > 0) {
            if (io.global_center) try by.appendLine(a, &body, ds, group.rows[0], s.by_cols) else {
                // NOCENTER: the BY line starts in column 1 (SAS 9.4 run).
                var line_buf: Out = .empty;
                try by.appendLine(a, &line_buf, ds, group.rows[0], s.by_cols);
                const text = std.mem.trim(u8, line_buf.items, " \n");
                try body.print(a, "\n{s}\n", .{text});
            }
        }
        try render(a, &body, s, f.*);
    }
    for (groups, fits) |group, gf| {
        for (s.params, 0..) |q, k| if (s.program.der[k] == null) try cx.diags.note(0, "DER.{s} not initialized or missing. It will be computed automatically.", .{q.name});
        if (gf.converged) try cx.diags.note(0, "Convergence criterion met.", .{}) else {
            try cx.diags.warnStatus(0, "Maximum number of iterations exceeded.", .{});
            try cx.diags.warnStatus(0, "PROC NLIN failed to converge.", .{});
        }
        if (s.by_cols.len > 0) try by.reportNote(a, cx.diags, ds, group.rows[0], s.by_cols);
    }
    try out.appendSlice(a, body.items);
}

test {
    _ = @import("nlin_tests.zig");
}
