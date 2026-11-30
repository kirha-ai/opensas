//! Shared procedure programming statements (SAS/STAT 15.4 ch.20 pp.535-536,
//! physical PDF pp.547-549; STAT-COMMON-032). One evaluation contract for the
//! procedures that run DATA-step-like statements inside a PROC step (CALIS,
//! GLIMMIX, MCMC, NLIN, NLMIXED, PHREG, SURVEYPHREG). Expressions are parsed by
//! the shared expression parser and evaluated by the shared DATA step
//! evaluator over a procedure-owned PDV; nothing here re-implements arithmetic.
//!
//! Contract (what a procedure gets from `parse` + `exec`):
//! - Scope: input data set variables and model parameters are READ-ONLY
//!   operands; every assignment target is a program variable. Reassigning a
//!   data set variable or a parameter is a loud gap (procedure-specific rules
//!   are not verified). Names beginning with `_` are a loud gap (the chapter
//!   reserves them for procedure internals). `DER.parm = expr;` (when the
//!   procedure allows it) sets the analytic derivative of the model with
//!   respect to parameter `parm`.
//! - Evaluation order: statements run in source order once per observation
//!   and per parameter vector, after the procedure loads the observation's
//!   variables and the current parameter values and before it evaluates its
//!   model / derivative expressions, which see the program's values.
//! - Program variables are reset to missing before each pass (no implicit
//!   retention), and a program variable may be read only after a statement
//!   that textually assigns it. ponytail: SAS retention of program variables
//!   across observations is not verified for any procedure, so reading a
//!   variable before its first assignment is a loud gap instead of a guess.
//! - Statements: `v = expr;`, `IF c THEN stmt|DO-group; [ELSE stmt|DO-group;]`
//!   and plain `DO; ... END;` groups. The other documented statements (ABORT,
//!   ARRAY, CALL, DELETE, iterative DO, GOTO, subsetting IF, `v + expr;`,
//!   LINK, PUT, RETURN, SELECT/WHEN/OTHERWISE, STOP, SUBSTR=) are loud gaps.
//!   The chapter's documented restrictions are user errors: ABORT with
//!   arguments and a DO loop with a character index. DATA-step-only
//!   statements (SET, INPUT, OUTPUT, ...) are user errors.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const lex = @import("../lexer.zig");
const ast = @import("../ast.zig");
const pe = @import("../parser_expr.zig");
const eval = @import("../eval.zig");
const Pdv = @import("../pdv.zig").Pdv;
const Dataset = @import("../dataset.zig").Dataset;
const Value = @import("../value.zig").Value;
const eq = std.ascii.eqlIgnoreCase;

pub const Config = struct {
    /// "PROC NLIN" etc., the diagnostic prefix.
    proc_name: []const u8,
    ds: *const Dataset,
    /// Model parameters: read-only operands.
    params: []const []const u8 = &.{},
    /// `DER.parm = expr;` is accepted (NLIN).
    der: bool = false,
};

pub const Stmt = union(enum) {
    /// `name = expr;`; `der` = parameter index for `DER.parm = expr;`.
    assign: struct { name: []const u8, expr: *const ast.Expr, der: ?usize = null },
    cond: struct { when: *const ast.Expr, then: []const Stmt, otherwise: []const Stmt },
    group: []const Stmt,
};

pub const Program = struct {
    stmts: []const Stmt = &.{},
    /// Program variables in first-assignment order (reset before each pass).
    targets: []const []const u8 = &.{},
    /// PDV name holding DER.parm per parameter (null = not supplied).
    der: []const ?[]const u8 = &.{},
    /// Every assignment is unconditional and top level (straight-line).
    straight: bool = true,

    pub fn isTarget(self: Program, name: []const u8) bool {
        for (self.targets) |t| if (eq(t, name)) return true;
        return false;
    }
    /// The last top-level unconditional expression assigned to `name`.
    pub fn definition(self: Program, name: []const u8) ?*const ast.Expr {
        var found: ?*const ast.Expr = null;
        for (self.stmts) |st| switch (st) {
            .assign => |as| if (as.der == null and eq(as.name, name)) {
                found = as.expr;
            },
            else => {},
        };
        return found;
    }
};

/// Input data set columns any statement reads (for missing-value selection).
pub fn columns(a: std.mem.Allocator, prog: Program, ds: *const Dataset, out: *std.ArrayList(usize)) std.mem.Allocator.Error!void {
    try walkStmts(a, prog.stmts, ds, out);
}
fn walkStmts(a: std.mem.Allocator, stmts: []const Stmt, ds: *const Dataset, out: *std.ArrayList(usize)) std.mem.Allocator.Error!void {
    for (stmts) |st| switch (st) {
        .assign => |as| try walkExpr(a, as.expr, ds, out),
        .cond => |c| {
            try walkExpr(a, c.when, ds, out);
            try walkStmts(a, c.then, ds, out);
            try walkStmts(a, c.otherwise, ds, out);
        },
        .group => |g| try walkStmts(a, g, ds, out),
    };
}
fn walkExpr(a: std.mem.Allocator, e: *const ast.Expr, ds: *const Dataset, out: *std.ArrayList(usize)) std.mem.Allocator.Error!void {
    switch (e.*) {
        .variable => |v| if (ds.indexOf(v)) |ci| if (std.mem.indexOfScalar(usize, out.items, ci) == null) try out.append(a, ci),
        .unary => |u| try walkExpr(a, u.operand, ds, out),
        .binary => |b| {
            try walkExpr(a, b.lhs, ds, out);
            try walkExpr(a, b.rhs, ds, out);
        },
        .call => |c| for (c.args) |*arg| try walkExpr(a, arg, ds, out),
        else => {},
    }
}

/// LAG, LAGn, DIF, DIFn. SAS 9.4 runs (2026-11-29, PROC NLIN) differ from
/// the DATA step: the queue restarts with every pass over the data (the first
/// n observations get a missing value in every iteration and are excluded as
/// Observations Missing) and a LAG under a false IF still advances (z=lag(x)
/// in `if x>2` gets the previous observation's x at x=3). The listing then
/// carries a "Missing values were generated" NOTE with statement/line:column
/// positions that this interpreter cannot reproduce, so the family is a gap.
fn isLagDif(name: []const u8) bool {
    for ([_][]const u8{ "lag", "dif" }) |stem| {
        if (name.len < stem.len or !eq(name[0..stem.len], stem)) continue;
        const rest = name[stem.len..];
        for (rest) |ch| if (!std.ascii.isDigit(ch)) return false;
        return true;
    }
    return false;
}

/// DATA-step-only statements: not programming statements in a PROC step.
const data_step_only = [_][]const u8{ "set", "merge", "update", "modify", "input", "infile", "file", "output", "datalines", "cards", "lines", "retain", "keep", "drop", "rename", "length", "format", "informat", "label", "attrib", "by", "where" };
/// Documented programming statements this module does not implement yet.
const later = [_][]const u8{ "array", "call", "delete", "goto", "link", "put", "return", "select", "when", "otherwise", "stop", "substr" };

const Parser = struct {
    cx: proc.ProcCtx,
    cfg: Config,
    stmts: []const []const lex.Token,
    pos: usize = 0,
    depth: usize = 0,
    targets: std.ArrayList([]const u8) = .empty,
    der: []?[]const u8,
    straight: bool = true,

    fn gap(self: *Parser, st: []const lex.Token, comptime what: []const u8, args: anytype) diag.Error {
        return proc.failGap(self.cx.diags, if (st.len > 0) st[0].line else 0, "{s}: " ++ what ++ " is not implemented (STAT-COMMON-032)", .{self.cfg.proc_name} ++ args);
    }
    fn fail(self: *Parser, st: []const lex.Token, comptime what: []const u8, args: anytype) diag.Error {
        return self.cx.diags.fail(error.ParseError, if (st.len > 0) st[0].line else 0, "{s}: " ++ what, .{self.cfg.proc_name} ++ args);
    }
    fn isParam(self: *Parser, name: []const u8) ?usize {
        for (self.cfg.params, 0..) |p, k| if (eq(p, name)) return k;
        return null;
    }
    fn isTarget(self: *Parser, name: []const u8) bool {
        for (self.targets.items) |t| if (eq(t, name)) return true;
        return false;
    }

    fn checkOperands(self: *Parser, st: []const lex.Token, e: *const ast.Expr) diag.Error!void {
        switch (e.*) {
            .num, .missing => {},
            .str => return self.gap(st, "a character constant in a programming statement", .{}),
            .variable => |v| {
                if (self.isParam(v) != null or self.isTarget(v)) return;
                if (self.cfg.ds.indexOf(v)) |ci| {
                    if (self.cfg.ds.columns.items[ci].type != .num) return self.gap(st, "character variable {s} in a programming statement", .{v});
                    return;
                }
                return self.gap(st, "reading {s} before a programming statement assigns it", .{v});
            },
            .unary => |u| try self.checkOperands(st, u.operand),
            .binary => |b| {
                try self.checkOperands(st, b.lhs);
                try self.checkOperands(st, b.rhs);
            },
            .call => |c| {
                if (isLagDif(c.name)) return self.gap(st, "the {s} function in programming statements (a per-pass queue over the observations; SAS also lists a missing-values NOTE with source positions)", .{c.name});
                for (c.args) |*arg| try self.checkOperands(st, arg);
            },
            .array_ref => return self.gap(st, "an array reference in a programming statement", .{}),
        }
    }

    fn expr(self: *Parser, st: []const lex.Token, body: []const lex.Token) diag.Error!*const ast.Expr {
        if (body.len == 0) return self.fail(st, "a programming statement requires an expression", .{});
        const etoks = try self.cx.arena.alloc(lex.Token, body.len + 1);
        @memcpy(etoks[0..body.len], body);
        etoks[body.len] = .{ .tag = .eof, .line = body[body.len - 1].line };
        var p = pe.Parser.init(self.cx.arena, etoks, self.cx.diags);
        const e = try p.parseExpr();
        if (p.pos != body.len) return self.fail(st, "invalid expression in a programming statement", .{});
        try self.checkOperands(st, e);
        return e;
    }

    fn assign(self: *Parser, st: []const lex.Token) diag.Error!Stmt {
        // DER.parm = expr;
        if (st.len >= 3 and st[0].tag == .name and eq(st[0].text, "der") and st[1].tag == .dot) {
            if (!self.cfg.der) return self.fail(st, "DER. statements are not valid in this procedure", .{});
            if (!(st.len >= 5 and st[2].tag == .name and st[3].tag == .eq)) return self.fail(st, "invalid DER. statement", .{});
            const k = self.isParam(st[2].text) orelse return self.fail(st, "DER.{s} does not name a parameter", .{st[2].text});
            const e = try self.expr(st, st[4..]);
            if (self.depth > 0) self.straight = false;
            const slot = try std.fmt.allocPrint(self.cx.arena, "der.{s}", .{self.cfg.params[k]});
            self.der[k] = slot;
            return .{ .assign = .{ .name = slot, .expr = e, .der = k } };
        }
        const name = st[0].text;
        if (self.isParam(name) != null) return self.gap(st, "assigning to model parameter {s}", .{name});
        if (self.cfg.ds.indexOf(name) != null) return self.gap(st, "reassigning input data set variable {s}", .{name});
        if (name.len > 0 and name[0] == '_') return self.gap(st, "a program variable whose name begins with an underscore ({s})", .{name});
        const e = try self.expr(st, st[2..]);
        if (self.depth > 0) self.straight = false;
        // A reassigned variable has no single definition to substitute.
        if (self.isTarget(name)) self.straight = false else try self.targets.append(self.cx.arena, name);
        return .{ .assign = .{ .name = name, .expr = e } };
    }

    /// Statements up to the matching END of a DO group.
    fn group(self: *Parser, opener: []const lex.Token) diag.Error![]const Stmt {
        var list: std.ArrayList(Stmt) = .empty;
        self.depth += 1;
        defer self.depth -= 1;
        while (true) {
            if (self.pos >= self.stmts.len) return self.fail(opener, "DO group without END", .{});
            const next = self.stmts[self.pos];
            if (next.len == 1 and next[0].tag == .name and eq(next[0].text, "end")) {
                self.pos += 1;
                return list.items;
            }
            try list.append(self.cx.arena, try self.one());
        }
    }

    fn tail(self: *Parser, st: []const lex.Token, k: usize) diag.Error![]const Stmt {
        const rest = st[k..];
        if (rest.len == 0) return self.fail(st, "THEN/ELSE requires a statement", .{});
        self.depth += 1;
        defer self.depth -= 1;
        const one_stmt = try self.cx.arena.alloc(Stmt, 1);
        one_stmt[0] = try self.classify(rest);
        return one_stmt;
    }

    fn one(self: *Parser) diag.Error!Stmt {
        const st = self.stmts[self.pos];
        self.pos += 1;
        return self.classify(st);
    }

    fn classify(self: *Parser, st: []const lex.Token) diag.Error!Stmt {
        if (st.len == 0 or st[0].tag != .name) return self.fail(st, "invalid programming statement", .{});
        const word = st[0].text;
        if (at(st, 1, .eq) or (eq(word, "der") and at(st, 1, .dot))) return self.assign(st);
        if (at(st, 1, .plus)) return self.gap(st, "the sum statement {s} + expression", .{word});
        if (eq(word, "if")) {
            var k: usize = 1;
            while (k < st.len and !(st[k].tag == .name and eq(st[k].text, "then"))) k += 1;
            if (k == st.len) return self.gap(st, "the subsetting IF statement", .{});
            const when = try self.expr(st, st[1..k]);
            const then = try self.tail(st, k + 1);
            var otherwise: []const Stmt = &.{};
            if (self.pos < self.stmts.len) {
                const el = self.stmts[self.pos];
                if (el.len > 0 and el[0].tag == .name and eq(el[0].text, "else") and !at(el, 1, .eq)) {
                    self.pos += 1;
                    otherwise = try self.tail(el, 1);
                }
            }
            return .{ .cond = .{ .when = when, .then = then, .otherwise = otherwise } };
        }
        if (eq(word, "do")) {
            if (st.len == 1) return .{ .group = try self.group(st) };
            // p.536: the DO index must not be character.
            for (st[1..]) |tok| if (tok.tag == .string) return self.fail(st, "a DO statement does not allow a character index variable", .{});
            return self.gap(st, "the iterative DO statement", .{});
        }
        if (eq(word, "abort")) {
            if (st.len > 1) return self.fail(st, "the ABORT statement does not allow any arguments", .{});
            return self.gap(st, "the ABORT statement", .{});
        }
        if (eq(word, "else")) return self.fail(st, "ELSE statement without a matching IF", .{});
        if (eq(word, "end")) return self.fail(st, "END statement without a matching DO", .{});
        for (later) |w| if (eq(word, w)) return self.gap(st, "the {s} programming statement", .{word});
        for (data_step_only) |w| if (eq(word, w)) return self.fail(st, "the {s} statement is a DATA step statement and is not valid among programming statements", .{word});
        return self.fail(st, "invalid programming statement {s}", .{word});
    }
};

fn at(t: []const lex.Token, i: usize, tag: lex.Tag) bool {
    return i < t.len and t[i].tag == tag;
}

/// Parse the programming statements of one step, in source order. Each item
/// of `stmts` is one statement without its semicolon.
pub fn parse(cx: proc.ProcCtx, cfg: Config, stmts: []const []const lex.Token) diag.Error!Program {
    const der = try cx.arena.alloc(?[]const u8, cfg.params.len);
    @memset(der, null);
    var p: Parser = .{ .cx = cx, .cfg = cfg, .stmts = stmts, .der = der };
    var list: std.ArrayList(Stmt) = .empty;
    while (p.pos < stmts.len) try list.append(cx.arena, try p.one());
    return .{ .stmts = list.items, .targets = p.targets.items, .der = der, .straight = p.straight };
}

/// Run the program for one pass: program variables and DER. slots are reset
/// to missing first; the caller has already loaded data and parameters.
pub fn exec(ev: *eval.Evaluator, pdv: *Pdv, prog: Program) diag.Error!void {
    for (prog.targets) |name| try pdv.set(name, .{ .num = std.math.nan(f64) });
    for (prog.der) |slot| if (slot) |name| try pdv.set(name, .{ .num = std.math.nan(f64) });
    try run(ev, pdv, prog.stmts);
}

fn run(ev: *eval.Evaluator, pdv: *Pdv, stmts: []const Stmt) diag.Error!void {
    for (stmts) |st| switch (st) {
        .assign => |as| try pdv.set(as.name, try ev.eval(as.expr)),
        .cond => |c| try run(ev, pdv, if ((try ev.eval(c.when)).truthy()) c.then else c.otherwise),
        .group => |g| try run(ev, pdv, g),
    };
}

/// Replace program variables in `e` by their straight-line definitions so a
/// symbolic differentiator sees parameters directly. Only valid when
/// `prog.straight`; definitions are themselves already expanded in order.
pub fn inline_(a: std.mem.Allocator, prog: Program, e: *const ast.Expr) std.mem.Allocator.Error!*const ast.Expr {
    switch (e.*) {
        .variable => |v| if (prog.definition(v)) |d| return inline_(a, prog, d),
        .unary => |u| {
            const n = try a.create(ast.Expr);
            n.* = .{ .unary = .{ .op = u.op, .operand = try inline_(a, prog, u.operand) } };
            return n;
        },
        .binary => |b| {
            const n = try a.create(ast.Expr);
            n.* = .{ .binary = .{ .op = b.op, .lhs = try inline_(a, prog, b.lhs), .rhs = try inline_(a, prog, b.rhs) } };
            return n;
        },
        .call => |c| {
            const args = try a.alloc(ast.Expr, c.args.len);
            for (c.args, args) |*src, *dst| dst.* = (try inline_(a, prog, src)).*;
            const n = try a.create(ast.Expr);
            var copy = c;
            copy.args = args;
            n.* = .{ .call = copy };
            return n;
        },
        else => {},
    }
    return e;
}
