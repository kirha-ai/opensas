//! PROC GLMPOWER (SAS/STAT 15.4 ch.55, PDF pp.4251-4312), STAT-GLMPOWER-001:
//! PROC statement (DATA=, ORDER=), BY, CLASS, MODEL, WEIGHT, CONTRAST and a
//! single POWER statement solving for POWER= with NTOTAL= and STDDEV= lists.
//!
//! Computation (p.4252, "exemplary data"; Type III tests, p.4250): the model
//! must be the saturated full factorial of its CLASS variables with every cell
//! present. Then the cell means mu are the weighted exemplary responses, a
//! cell of weight share p_c holds N*p_c subjects, the error DF are N - #cells
//! and a Type III test L*mu = 0 has noncentrality
//!   lambda = N (L mu)' (L diag(1/p) L')^{-1} (L mu) / sigma^2,
//! power = P(F(rank L, DFE, lambda) > F_{1-alpha}(rank L, DFE)).
//! For an effect, L is the Kronecker product of difference matrices over its
//! factors and averaging rows 1'/k over the others (Type III hypotheses for a
//! complete saturated design). CONTRAST main-effect coefficients are spread
//! over the cells like GLM's rule 4 (p.4132): coefficient / (levels of the
//! other factors). Everything else is a loud D-009 gap owned by
//! STAT-GLMPOWER-002..010 (non-saturated models, continuous effects, solving
//! for N, PLOT, MANOVA/REPEATED, multiple POWER statements, value lists other
//! than STDDEV=).
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const lex = @import("../lexer.zig");
const fns = @import("../functions.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Value = @import("../value.zig").Value;
const by = @import("by_groups.zig");
const A = std.mem.Allocator;
const Out = std.ArrayList(u8);
const Tok = lex.Token;
const eq = std.ascii.eqlIgnoreCase;
const gap = proc.failGap;

pub const Order = enum { formatted, internal, data };
pub const Contrast = struct { label: []const u8, rows: []const []const Term };
pub const Term = struct { effect: []const u8, coef: []const f64, line: usize };

pub const Spec = struct {
    data: ?[]const u8 = null,
    order: Order = .formatted,
    classes: []const []const u8 = &.{},
    deps: []const []const u8 = &.{},
    /// Each effect is a list of variable names (crossing), in MODEL order.
    effects: []const []const []const u8 = &.{},
    weight: ?[]const u8 = null,
    contrasts: []const Contrast = &.{},
    stddev: []const f64 = &.{},
    ntotal: f64 = 0,
    alpha: f64 = 0.05,
    bys: by.Statements = .{},
    /// Line of the first PLOT statement (graph not implemented: D-009 gap).
    plot_line: ?usize = null,
    alpha_given: bool = false,
    /// Verified (SAS 9.4): a step without POWER prints nothing, rc 0.
    powers: usize = 0,
};

fn at(t: []const Tok, i: usize, tag: lex.Tag) bool {
    return i < t.len and t[i].tag == tag;
}
fn ln(t: []const Tok, i: usize) usize {
    return if (i < t.len) t[i].line else if (t.len > 0) t[t.len - 1].line else 0;
}
fn invalid(cx: proc.ProcCtx, t: []const Tok, i: usize) diag.Error {
    return cx.diags.fail(error.ParseError, ln(t, i), "PROC GLMPOWER: invalid statement or token {s}", .{if (i < t.len and t[i].text.len > 0) t[i].text else "<end or operator>"});
}

/// One signed number, or null for a lone `.` (the solve-for marker).
fn number(cx: proc.ProcCtx, t: []const Tok, i: *usize) diag.Error!?f64 {
    if (at(t, i.*, .dot)) {
        i.* += 1;
        return null;
    }
    var neg = false;
    if (at(t, i.*, .minus) or at(t, i.*, .plus)) {
        neg = at(t, i.*, .minus);
        i.* += 1;
    }
    if (!at(t, i.*, .number)) return invalid(cx, t, i.*);
    const v = std.fmt.parseFloat(f64, t[i.*].text) catch return invalid(cx, t, i.*);
    i.* += 1;
    return if (neg) -v else v;
}

/// MODEL effects: names, A*B crossings and A|B bars (bar = all crossings in
/// the expansion order of GLM: A B A*B C A*C B*C A*B*C).
fn effects(cx: proc.ProcCtx, t: []const Tok) diag.Error![]const []const []const u8 {
    const a = cx.arena;
    var outl: std.ArrayList([]const []const u8) = .empty;
    var i: usize = 0;
    while (i < t.len) {
        if (!at(t, i, .name)) return invalid(cx, t, i);
        var group: std.ArrayList([]const []const u8) = .empty; // bar operands
        var cross: std.ArrayList([]const u8) = .empty;
        try cross.append(a, t[i].text);
        i += 1;
        while (at(t, i, .star) or at(t, i, .pipe)) {
            if (at(t, i, .lparen) or !at(t, i + 1, .name)) return invalid(cx, t, i + 1);
            if (at(t, i, .star)) {
                try cross.append(a, t[i + 1].text);
            } else {
                try group.append(a, cross.items);
                cross = .empty;
                try cross.append(a, t[i + 1].text);
            }
            i += 2;
        }
        if (at(t, i, .lparen) or at(t, i, .at)) return gap(cx.diags, ln(t, i), "PROC GLMPOWER: nested effects and @ bar limits are not implemented", .{});
        try group.append(a, cross.items);
        if (group.items.len == 1) {
            try outl.append(a, group.items[0]);
            continue;
        }
        // Bar expansion.
        var acc: std.ArrayList([]const []const u8) = .empty;
        for (group.items) |operand| {
            const prev = acc.items.len;
            try acc.append(a, operand);
            for (0..prev) |k| {
                var c: std.ArrayList([]const u8) = .empty;
                try c.appendSlice(a, acc.items[k]);
                try c.appendSlice(a, operand);
                try acc.append(a, c.items);
            }
        }
        try outl.appendSlice(a, acc.items);
    }
    return outl.items;
}

pub fn parse(cx: proc.ProcCtx, t: []const Tok) diag.Error!Spec {
    const a = cx.arena;
    var s: Spec = .{};
    var i: usize = 2;
    while (i < t.len and !at(t, i, .semicolon) and !at(t, i, .eof)) {
        if (!at(t, i, .name)) return invalid(cx, t, i);
        const o = t[i].text;
        if (eq(o, "data") and at(t, i + 1, .eq) and at(t, i + 2, .name)) {
            var name = t[i + 2].text;
            i += 3;
            if (at(t, i, .dot) and at(t, i + 1, .name)) {
                name = try std.fmt.allocPrint(a, "{s}.{s}", .{ name, t[i + 1].text });
                i += 2;
            }
            if (at(t, i, .lparen)) return gap(cx.diags, ln(t, i), "PROC GLMPOWER: data set options on DATA= are not implemented", .{});
            s.data = name;
        } else if (eq(o, "order") and at(t, i + 1, .eq) and at(t, i + 2, .name)) {
            const v = t[i + 2].text;
            s.order = if (eq(v, "formatted")) .formatted else if (eq(v, "internal")) .internal else if (eq(v, "data")) .data else if (eq(v, "freq")) return gap(cx.diags, t[i].line, "PROC GLMPOWER: ORDER=FREQ is not implemented", .{}) else return invalid(cx, t, i + 2);
            i += 3;
        } else if (eq(o, "plotonly")) {
            return gap(cx.diags, t[i].line, "PROC GLMPOWER: PLOTONLY is not implemented (PLOT statement graphics are not implemented)", .{});
        } else return invalid(cx, t, i);
    }
    i += 1;
    var classes: std.ArrayList([]const u8) = .empty;
    var contrasts: std.ArrayList(Contrast) = .empty;
    var have_model = false;
    var powers: usize = 0;
    while (i < t.len and !at(t, i, .eof)) {
        var end = i;
        while (end < t.len and !at(t, end, .semicolon) and !at(t, end, .eof)) end += 1;
        if (end == i) {
            i += 1;
            continue;
        }
        if (!at(t, i, .name)) return invalid(cx, t, i);
        const w = t[i].text;
        const body = t[i + 1 .. end];
        const l = t[i].line;
        if (eq(w, "run") or eq(w, "quit")) {
            if (body.len != 0) return invalid(cx, t, i + 1);
        } else if (eq(w, "by")) {
            var j = i;
            try s.bys.read(a, t, &j);
        } else if (eq(w, "class")) {
            // Verified (SAS 9.4): the statement is deleted; the step stops.
            if (have_model) return cx.diags.fail(error.ParseError, l, "CLASS statement must precede the MODEL statement.", .{});
            for (body, 0..) |tk, k| {
                if (tk.tag != .name) return invalid(cx, body, k);
                try classes.append(a, tk.text);
            }
        } else if (eq(w, "model")) {
            if (have_model) return gap(cx.diags, l, "PROC GLMPOWER: more than one MODEL statement is not implemented", .{});
            have_model = true;
            var j: usize = 0;
            var deps: std.ArrayList([]const u8) = .empty;
            while (j < body.len and body[j].tag == .name) : (j += 1) try deps.append(a, body[j].text);
            if (deps.items.len == 0 or !at(body, j, .eq)) return invalid(cx, body, j);
            j += 1;
            var k = j;
            while (k < body.len and body[k].tag != .slash) k += 1;
            if (k < body.len) return gap(cx.diags, l, "PROC GLMPOWER: MODEL statement options are not implemented", .{});
            if (j == body.len) return gap(cx.diags, l, "PROC GLMPOWER: an intercept-only MODEL is not implemented", .{});
            s.deps = deps.items;
            s.effects = try effects(cx, body[j..]);
        } else if (eq(w, "weight")) {
            if (body.len != 1 or body[0].tag != .name) return invalid(cx, t, i + 1);
            s.weight = body[0].text;
        } else if (eq(w, "contrast")) {
            if (!have_model) return cx.diags.fail(error.ParseError, l, "PROC GLMPOWER: CONTRAST statements must appear after the MODEL statement.", .{});
            if (!at(body, 0, .string)) return cx.diags.fail(error.ParseError, l, "PROC GLMPOWER: a CONTRAST statement requires a quoted label.", .{});
            var rows: std.ArrayList([]const Term) = .empty;
            var terms: std.ArrayList(Term) = .empty;
            var j: usize = 1;
            while (j < body.len) {
                if (at(body, j, .slash)) return gap(cx.diags, l, "PROC GLMPOWER: CONTRAST statement options are not implemented", .{});
                if (at(body, j, .comma)) {
                    try rows.append(a, terms.items);
                    terms = .empty;
                    j += 1;
                    continue;
                }
                if (!at(body, j, .name)) return invalid(cx, body, j);
                if (at(body, j + 1, .star) or at(body, j + 1, .pipe)) return gap(cx.diags, body[j].line, "PROC GLMPOWER: CONTRAST coefficients for crossed effects are not implemented", .{});
                const eff = body[j].text;
                const el = body[j].line;
                j += 1;
                var coef: std.ArrayList(f64) = .empty;
                while (at(body, j, .number) or at(body, j, .minus) or at(body, j, .plus)) {
                    const v = (try number(cx, body, &j)) orelse unreachable;
                    try coef.append(a, v);
                }
                try terms.append(a, .{ .effect = eff, .coef = coef.items, .line = el });
            }
            try rows.append(a, terms.items);
            try contrasts.append(a, .{ .label = body[0].text, .rows = rows.items });
        } else if (eq(w, "power")) {
            powers += 1;
            if (powers > 1) return gap(cx.diags, l, "PROC GLMPOWER: more than one POWER statement is not implemented", .{});
            var j: usize = 0;
            var have_power = false;
            var have_sd = false;
            var have_n = false;
            while (j < body.len) {
                // pp.4258-4259 (Table 55.5): documented POWER options whose
                // value is not a number list, or that take no value
                // (NFRACTIONAL, DEPENDENT, bare EFFECTS), are valid SAS: a
                // D-009 gap, not a user error.
                if (at(body, j, .name)) for ([_][]const u8{ "mtest", "uepsdef", "effects", "corrxy", "ncovariates", "propvarreduction", "corrmat", "corrs", "covmat", "matrix", "sqrtvar", "nfractional", "method", "dependent", "outputorder" }) |o| {
                    if (eq(body[j].text, o)) return gap(cx.diags, body[j].line, "PROC GLMPOWER: POWER statement option {s} is not implemented", .{o});
                };
                if (!at(body, j, .name) or !at(body, j + 1, .eq)) return invalid(cx, body, j);
                const opt = body[j].text;
                const ol = body[j].line;
                j += 2;
                var vals: std.ArrayList(?f64) = .empty;
                while (at(body, j, .number) or at(body, j, .dot) or at(body, j, .minus)) try vals.append(a, try number(cx, body, &j));
                if (at(body, j, .name) and (eq(body[j].text, "to") or eq(body[j].text, "by"))) return gap(cx.diags, ol, "PROC GLMPOWER: DOLIST TO/BY value lists are not implemented", .{});
                if (vals.items.len == 0) return invalid(cx, body, j);
                if (eq(opt, "power")) {
                    if (vals.items.len != 1 or vals.items[0] != null) return gap(cx.diags, ol, "PROC GLMPOWER: solving for a quantity other than POWER is not implemented", .{});
                    have_power = true;
                } else if (eq(opt, "stddev")) {
                    var sd: std.ArrayList(f64) = .empty;
                    for (vals.items) |v| {
                        const x = v orelse return gap(cx.diags, ol, "PROC GLMPOWER: solving for STDDEV= is not implemented", .{});
                        if (!(x > 0)) return cx.diags.fail(error.ParseError, ol, "PROC GLMPOWER: STDDEV= values must be positive.", .{});
                        try sd.append(a, x);
                    }
                    s.stddev = sd.items;
                    have_sd = true;
                } else if (eq(opt, "ntotal")) {
                    if (vals.items.len != 1) return gap(cx.diags, ol, "PROC GLMPOWER: more than one NTOTAL= value is not implemented", .{});
                    s.ntotal = vals.items[0] orelse return gap(cx.diags, ol, "PROC GLMPOWER: solving for NTOTAL= is not implemented", .{});
                    if (s.ntotal != @floor(s.ntotal) or s.ntotal < 1) return gap(cx.diags, ol, "PROC GLMPOWER: a non-integer or nonpositive NTOTAL= is not implemented", .{});
                    have_n = true;
                } else if (eq(opt, "alpha")) {
                    if (vals.items.len != 1 or vals.items[0] == null) return gap(cx.diags, ol, "PROC GLMPOWER: an ALPHA= list or solving for ALPHA= is not implemented", .{});
                    s.alpha = vals.items[0].?;
                    s.alpha_given = true;
                    if (!(s.alpha > 0 and s.alpha < 1)) return cx.diags.fail(error.ParseError, ol, "PROC GLMPOWER: ALPHA= must be between 0 and 1.", .{});
                } else return gap(cx.diags, ol, "PROC GLMPOWER: POWER statement option {s}= is not implemented", .{opt});
            }
            if (!have_power or !have_sd or !have_n) return gap(cx.diags, l, "PROC GLMPOWER: a POWER statement without POWER=., STDDEV= and NTOTAL= is not implemented", .{});
        } else if (eq(w, "plot")) {
            // The tables of the preceding POWER statement do not depend on
            // PLOT; the graph itself is reported as a gap after them (run).
            if (powers == 0) return cx.diags.fail(error.ParseError, l, "PROC GLMPOWER: a PLOT statement must follow a POWER statement.", .{});
            if (s.plot_line == null) s.plot_line = l;
        } else if (eq(w, "manova") or eq(w, "repeated")) {
            return gap(cx.diags, l, "PROC GLMPOWER: the {s} statement (multivariate models) is not implemented", .{w});
        } else if (eq(w, "freq") or eq(w, "where") or eq(w, "format") or eq(w, "label") or eq(w, "attrib")) {
            // FORMAT/LABEL/ATTRIB are valid in any PROC step; their effect on
            // CLASS levels and labels is not verified here (D-009 gap).
            return gap(cx.diags, l, "PROC GLMPOWER: the {s} statement is not implemented", .{w});
        } else return invalid(cx, t, i);
        i = end + 1;
    }
    if (!have_model) return cx.diags.fail(error.ParseError, ln(t, 0), "PROC GLMPOWER: a MODEL statement is required.", .{});
    s.powers = powers;
    s.classes = classes.items;
    s.contrasts = contrasts.items;
    return s;
}

/// Numeric CLASS levels sort by value, character levels by value (p.4249:
/// ORDER=FORMATTED uses internal order for numeric variables without a format).
fn lessValue(_: void, x: Value, y: Value) bool {
    return switch (x) {
        .num => |u| u < y.num,
        .str => |u| std.mem.order(u8, std.mem.trimEnd(u8, u, " "), std.mem.trimEnd(u8, y.str, " ")) == .lt,
    };
}
fn sameValue(x: Value, y: Value) bool {
    return switch (x) {
        .num => |u| u == y.num,
        .str => |u| std.mem.eql(u8, std.mem.trimEnd(u8, u, " "), std.mem.trimEnd(u8, y.str, " ")),
    };
}

/// A blank character value is missing (Value.isMissing covers numerics only).
fn roleMissing(v: Value) bool {
    return switch (v) {
        .num => |x| std.math.isNan(x),
        .str => |x| std.mem.trim(u8, x, " ").len == 0,
    };
}

fn varIndex(cx: proc.ProcCtx, ds: *const Dataset, name: []const u8) diag.Error!usize {
    return ds.indexOf(name) orelse cx.diags.fail(error.ParseError, 0, "Variable {s} not found.", .{try std.ascii.allocUpperString(cx.arena, name)});
}

pub const Test = struct { kind: enum { effect, contrast }, source: []const u8, l: []const f64, rows: usize, inestimable: bool = false };
pub const Group = struct { mu: []const []const f64, p: []const f64, cells: usize };

/// Solve (M) x = b by Gaussian elimination with partial pivoting; returns
/// null for a singular M. M is n x n row-major, destroyed.
fn quadForm(a: A, l: []const f64, rows: usize, cells: usize, mu: []const f64, p: []const f64) !struct { q: f64, rank: usize } {
    // M = L diag(1/p) L', b = L mu; q = b' M^- b with rank via pivoting.
    const m = try a.alloc(f64, rows * rows);
    const b = try a.alloc(f64, rows);
    for (0..rows) |r| {
        var s: f64 = 0;
        for (0..cells) |c| s += l[r * cells + c] * mu[c];
        b[r] = s;
        for (0..rows) |q| {
            var v: f64 = 0;
            for (0..cells) |c| v += l[r * cells + c] * l[q * cells + c] / p[c];
            m[r * rows + q] = v;
        }
    }
    // Symmetric sweep with a relative tolerance on the pivots (rank detection
    // of a dependent contrast row; the scale is the largest diagonal).
    var scale: f64 = 0;
    for (0..rows) |r| scale = @max(scale, m[r * rows + r]);
    const tol = 1e-10 * scale;
    var q: f64 = 0;
    var rank: usize = 0;
    for (0..rows) |k| {
        const piv = m[k * rows + k];
        if (piv <= tol) continue;
        rank += 1;
        q += b[k] * b[k] / piv;
        for (k + 1..rows) |r| {
            const f = m[r * rows + k] / piv;
            b[r] -= f * b[k];
            for (k..rows) |c| m[r * rows + c] -= f * m[k * rows + c];
        }
    }
    return .{ .q = q, .rank = rank };
}

pub fn power(nc: f64, df: f64, dfe: f64, alpha: f64) f64 {
    const crit = fns.bisectCdf(.f, 1 - alpha, df, dfe, 0, 1e7);
    return 1 - fns.noncentralFCdf(crit, df, dfe, nc);
}

/// Effect and contrast L matrices over the cells (cells enumerate the
/// factors in CLASS-statement order, the last factor varying fastest).
pub fn tests(cx: proc.ProcCtx, s: Spec, model_factors: []const usize, levels: []const usize) diag.Error![]Test {
    const a = cx.arena;
    var cells: usize = 1;
    for (levels) |k| cells *= k;
    var outl: std.ArrayList(Test) = .empty;
    for (s.effects) |e| {
        var in = try a.alloc(bool, levels.len);
        @memset(in, false);
        for (e) |v| {
            for (model_factors, 0..) |_, f| {
                if (eq(s.classes[model_factors[f]], v)) in[f] = true;
            }
        }
        var rows: usize = 1;
        for (levels, 0..) |k, f| if (in[f]) {
            rows *= k - 1;
        };
        const l = try a.alloc(f64, rows * cells);
        for (0..rows) |r| for (0..cells) |c| {
            var rr = r;
            var cc = c;
            var v: f64 = 1;
            var f = levels.len;
            while (f > 0) {
                f -= 1;
                const k = levels[f];
                const lev = cc % k;
                cc /= k;
                if (in[f]) {
                    const ri = rr % (k - 1);
                    rr /= k - 1;
                    v *= if (lev == ri) 1 else if (lev == ri + 1) -1 else 0;
                } else v /= @floatFromInt(k);
            }
            l[r * cells + c] = v;
        };
        var name: std.ArrayList(u8) = .empty;
        for (e, 0..) |v, k| {
            if (k > 0) try name.append(a, '*');
            try name.appendSlice(a, v);
        }
        try outl.append(a, .{ .kind = .effect, .source = name.items, .l = l, .rows = rows });
    }
    for (s.contrasts) |ct| {
        const l = try a.alloc(f64, ct.rows.len * cells);
        @memset(l, 0);
        var inestimable = false;
        for (ct.rows, 0..) |row, r| for (row) |term| {
            if (eq(term.effect, "intercept")) return gap(cx.diags, term.line, "PROC GLMPOWER: INTERCEPT coefficients in CONTRAST are not implemented", .{});
            var fpos: ?usize = null;
            for (model_factors, 0..) |cf, f| if (eq(s.classes[cf], term.effect)) {
                fpos = f;
            };
            var is_main = false;
            for (s.effects) |e| is_main = is_main or (e.len == 1 and eq(e[0], term.effect));
            const f = fpos orelse return cx.diags.fail(error.ParseError, term.line, "PROC GLMPOWER: effect {s} in CONTRAST is not in the MODEL.", .{term.effect});
            if (!is_main) return cx.diags.fail(error.ParseError, term.line, "PROC GLMPOWER: effect {s} in CONTRAST is not in the MODEL.", .{term.effect});
            const k = levels[f];
            if (term.coef.len > k) return gap(cx.diags, term.line, "PROC GLMPOWER: more CONTRAST coefficients than levels of {s} is not implemented", .{term.effect});
            // Without INTERCEPT coefficients a main-effect row is estimable
            // in the saturated model only if its coefficients sum to zero.
            var sum: f64 = 0;
            for (term.coef) |x| sum += x;
            if (@abs(sum) > 1e-12) inestimable = true;
            const others: f64 = @floatFromInt(cells / k);
            for (0..cells) |c| {
                var cc = c;
                var g = levels.len;
                var lev: usize = 0;
                while (g > 0) {
                    g -= 1;
                    if (g == f) lev = cc % levels[g];
                    cc /= levels[g];
                }
                if (lev < term.coef.len) l[r * cells + c] += term.coef[lev] / others;
            }
        };
        try outl.append(a, .{ .kind = .contrast, .source = ct.label, .l = l, .rows = ct.rows.len, .inestimable = inestimable });
    }
    return outl.items;
}

fn numText(a: A, x: f64) ![]const u8 {
    return std.fmt.allocPrint(a, "{d}", .{x});
}
fn decimals(x: f64) usize {
    var d: usize = 0;
    var v = x;
    while (d < 7 and @abs(v - @round(v)) > 1e-9 * @max(1, @abs(v))) : (d += 1) v *= 10;
    return d;
}
fn pad(a: A, out: *Out, n: usize) !void {
    try out.appendNTimes(a, ' ', n);
}
fn trimLine(a: A, out: *Out, start: usize) !void {
    while (out.items.len > start and out.items[out.items.len - 1] == ' ') out.items.len -= 1;
    try out.append(a, '\n');
}

const Col = struct { top: []const u8, bottom: []const u8, numeric: bool, cells: []const []const u8, min: usize = 0, left: bool = false };

fn renderComputed(a: A, out: *Out, cols: []const Col) !void {
    var widths = try a.alloc(usize, cols.len);
    var total: usize = 0;
    for (cols, 0..) |c, k| {
        var w = @max(c.min, @max(c.top.len, c.bottom.len));
        for (c.cells) |v| w = @max(w, v.len);
        widths[k] = w;
        total += w + (if (k > 0) @as(usize, 4) else 0);
    }
    const title = "Computed Power";
    try pad(a, out, (total - title.len + 1) / 2);
    try out.appendSlice(a, title ++ "\n \n");
    for ([_]bool{ true, false }) |top| {
        const start = out.items.len;
        for (cols, 0..) |c, k| {
            if (k > 0) try pad(a, out, 4);
            const h = if (top) c.top else c.bottom;
            // Verified (SAS 9.4): the Error header is left aligned.
            const lead = if (c.left) 0 else if (c.numeric) widths[k] - h.len else (widths[k] - h.len) / 2;
            try pad(a, out, lead);
            try out.appendSlice(a, h);
            try pad(a, out, widths[k] - h.len - lead);
        }
        try trimLine(a, out, start);
    }
    try out.append(a, '\n');
    // Verified (SAS 9.4 listing): character values are left aligned as a
    // block that is centred when the header is wider than every value.
    const block = try a.alloc(usize, cols.len);
    for (cols, 0..) |c, k| {
        var w: usize = 0;
        for (c.cells) |v| w = @max(w, v.len);
        block[k] = if (c.numeric) 0 else (widths[k] - w) / 2;
    }
    for (0..cols[0].cells.len) |r| {
        const start = out.items.len;
        for (cols, 0..) |c, k| {
            if (k > 0) try pad(a, out, 4);
            const v = c.cells[r];
            if (c.numeric) try pad(a, out, widths[k] - v.len);
            if (!c.numeric) try pad(a, out, block[k]);
            try out.appendSlice(a, v);
            if (!c.numeric) try pad(a, out, widths[k] - v.len - block[k]);
        }
        try trimLine(a, out, start);
    }
}

fn renderFixed(a: A, out: *Out, labels: []const []const u8, values: []const []const u8) !void {
    var lw: usize = 0;
    var vw: usize = 12;
    for (labels, values) |l, v| {
        lw = @max(lw, l.len);
        vw = @max(vw, v.len);
    }
    const title = "Fixed Scenario Elements";
    try pad(a, out, (lw + 4 + vw - title.len) / 2);
    try out.appendSlice(a, title ++ "\n\n");
    for (labels, values) |l, v| {
        try out.appendSlice(a, l);
        try pad(a, out, lw + 4 + vw - l.len - v.len);
        try out.appendSlice(a, v);
        try out.append(a, '\n');
    }
    try out.appendSlice(a, "\n\n");
}

fn byHeader(a: A, out: *Out, ds: *Dataset, sl: proc.BySlice, by_cols: []const usize) !void {
    if (sl.rep) |rep| {
        var tmp: Out = .empty;
        try by.appendLine(a, &tmp, ds, rep, by_cols);
        const text = std.mem.trim(u8, tmp.items, " \n");
        // Verified (SAS listing, NOCENTER): the BY line starts in column 1.
        if (text.len > 0) try out.print(a, "\n{s}\n", .{text});
    }
    try out.appendSlice(a, "\nThe GLMPOWER Procedure\n\n");
}

/// No usable exemplary observation. Verified (SAS 9.4): a WARNING, missing
/// error DF, DF and power, "Invalid input" per effect row, and a second
/// WARNING counting the scenarios.
fn emptyGroup(cx: proc.ProcCtx, out: *Out, s: Spec, ds: *Dataset, sl: proc.BySlice, by_cols: []const usize, dep_cols: []const usize, wcol: ?usize) diag.Error!void {
    const a = cx.arena;
    if (s.contrasts.len > 0 or dep_cols.len > 1 or s.stddev.len > 1 or wcol != null or s.alpha_given) return gap(cx.diags, 0, "PROC GLMPOWER: an empty exemplary data set with CONTRAST, WEIGHT, ALPHA=, several dependents or several STDDEV= values is not verified", .{});
    try cx.diags.warn(0, "No valid observations with nonzero weights in the input data set.", .{});
    try byHeader(a, out, ds, sl, by_cols);
    try renderFixed(a, out, &.{ "Dependent Variable", "Error Standard Deviation", "Total Sample Size", "Alpha", "Error Degrees of Freedom" }, &.{ ds.columns.items[dep_cols[0]].name, try numText(a, s.stddev[0]), try numText(a, s.ntotal), try numText(a, s.alpha), "." });
    var c_index: std.ArrayList([]const u8) = .empty;
    var c_src: std.ArrayList([]const u8) = .empty;
    var c_dot: std.ArrayList([]const u8) = .empty;
    var c_pow: std.ArrayList([]const u8) = .empty;
    var c_err: std.ArrayList([]const u8) = .empty;
    for (s.effects, 0..) |e, k| {
        try c_index.append(a, try std.fmt.allocPrint(a, "{d}", .{k + 1}));
        var name: std.ArrayList(u8) = .empty;
        for (e, 0..) |v, q| {
            if (q > 0) try name.append(a, '*');
            try name.appendSlice(a, v);
        }
        try c_src.append(a, name.items);
        try c_dot.append(a, ".");
        try c_pow.append(a, " .   ");
        try c_err.append(a, "Invalid input");
    }
    try renderComputed(a, out, &.{
        .{ .top = "", .bottom = "Index", .numeric = true, .cells = c_index.items, .min = 8 },
        .{ .top = "", .bottom = "Source", .numeric = false, .cells = c_src.items },
        .{ .top = "Test", .bottom = "DF", .numeric = true, .cells = c_dot.items },
        .{ .top = "", .bottom = "Power", .numeric = true, .cells = c_pow.items },
        .{ .top = "", .bottom = "Error", .numeric = false, .cells = c_err.items, .left = true },
    });
    try cx.diags.warn(0, "The magnitude of the effect is ill-defined in {d} scenarios in the output table.", .{s.effects.len});
}

pub fn run(cx: proc.ProcCtx, out: *Out, t: []const Tok) diag.Error!void {
    const a = cx.arena;
    const s = try parse(cx, t);
    const l0 = ln(t, 0);
    const ds = (if (s.data) |n| cx.lib.find(n) else proc.lastDataset(cx.lib)) orelse {
        if (s.data) |n| return cx.diags.fail(error.ParseError, l0, "File WORK.{s}.DATA does not exist.", .{try std.ascii.allocUpperString(a, n)});
        return cx.diags.fail(error.ParseError, l0, "There is not a default input data set (_LAST_ is _NULL_).", .{});
    };
    const pb = try s.bys.resolve(a, ds, cx.diags);
    const by_cols = try a.alloc(usize, pb.names.len);
    for (pb.names, by_cols) |n, *c| c.* = ds.indexOf(n).?;

    // Variable roles.
    const class_cols = try a.alloc(usize, s.classes.len);
    for (s.classes, class_cols) |n, *c| {
        c.* = try varIndex(cx, ds, n);
        if (ds.columns.items[c.*].format != null) return gap(cx.diags, l0, "PROC GLMPOWER: formatted CLASS variable {s} is not implemented", .{n});
    }
    const dep_cols = try a.alloc(usize, s.deps.len);
    for (s.deps, dep_cols) |n, *c| {
        c.* = try varIndex(cx, ds, n);
        if (ds.columns.items[c.*].type != .num) return cx.diags.fail(error.ParseError, l0, "Variable {s} in list does not match type prescribed for this list.", .{ds.columns.items[c.*].name});
    }
    const wcol: ?usize = if (s.weight) |w| blk: {
        const c = try varIndex(cx, ds, w);
        if (ds.columns.items[c].type != .num) return cx.diags.fail(error.ParseError, l0, "Variable {s} in list does not match type prescribed for this list.", .{ds.columns.items[c].name});
        break :blk c;
    } else null;
    // The model must be the saturated full factorial of the CLASS variables
    // it uses (every nonempty subset exactly once).
    var used: std.ArrayList(usize) = .empty; // indexes into s.classes, CLASS order
    for (s.effects) |e| for (e) |v| {
        var found: ?usize = null;
        for (s.classes, 0..) |cn, k| if (eq(cn, v)) {
            found = k;
        };
        const k = found orelse return gap(cx.diags, l0, "PROC GLMPOWER: continuous MODEL effect {s} is not implemented (CLASS-only saturated models)", .{v});
        if (std.mem.indexOfScalar(usize, used.items, k) == null) try used.append(a, k);
    };
    std.mem.sort(usize, used.items, {}, std.sort.asc(usize));
    var masks: std.ArrayList(u64) = .empty;
    if (used.items.len > 16) return gap(cx.diags, l0, "PROC GLMPOWER: more than 16 CLASS factors is not implemented", .{});
    for (s.effects) |e| {
        var m: u64 = 0;
        for (e) |v| for (used.items, 0..) |k, f| if (eq(s.classes[k], v)) {
            if (m & (@as(u64, 1) << @intCast(f)) != 0) return cx.diags.fail(error.ParseError, l0, "PROC GLMPOWER: a variable appears twice in effect {s}.", .{v});
            m |= @as(u64, 1) << @intCast(f);
        };
        if (std.mem.indexOfScalar(u64, masks.items, m) != null) return gap(cx.diags, l0, "PROC GLMPOWER: a repeated MODEL effect is not implemented", .{});
        try masks.append(a, m);
    }
    if (masks.items.len != (@as(usize, 1) << @intCast(used.items.len)) - 1) return gap(cx.diags, l0, "PROC GLMPOWER: a MODEL that is not the full factorial of its CLASS variables is not implemented (STAT-GLMPOWER-002/003)", .{});

    if (s.powers == 0) return;
    const slices = try by.checkedSlices(a, ds, by_cols, pb.desc, pb.notsorted, cx.diags);
    for (slices) |sl| {
        // Exemplary rows: missing role values or nonpositive weights drop the row.
        // ponytail: GLM's complete-case rule over CLASS, MODEL and WEIGHT variables.
        var rows: std.ArrayList([]const Value) = .empty;
        for (sl.rows) |row| {
            var keep = true;
            for (used.items) |k| keep = keep and !roleMissing(row[class_cols[k]]);
            for (dep_cols) |c| keep = keep and !row[c].isMissing();
            if (wcol) |c| keep = keep and !row[c].isMissing() and row[c].num > 0;
            if (keep) try rows.append(a, row);
        }
        const omitted = sl.rows.len - rows.items.len;
        // Verified (SAS 9.4) NOTE text.
        if (omitted > 0) try cx.diags.note(l0, "{d} observations in the input data set omitted due to zero weights or missing or invalid values.", .{omitted});
        if (rows.items.len == 0) {
            try emptyGroup(cx, out, s, ds, sl, by_cols, dep_cols, wcol);
            continue;
        }
        // Levels per used factor.
        const levels = try a.alloc([]const Value, used.items.len);
        const nlev = try a.alloc(usize, used.items.len);
        for (used.items, 0..) |k, f| {
            var lv: std.ArrayList(Value) = .empty;
            for (rows.items) |row| {
                const v = row[class_cols[k]];
                var seen = false;
                for (lv.items) |x| seen = seen or sameValue(x, v);
                if (!seen) try lv.append(a, v);
            }
            if (s.order != .data) std.mem.sort(Value, lv.items, {}, lessValue);
            if (lv.items.len < 2) return gap(cx.diags, l0, "PROC GLMPOWER: a CLASS variable with fewer than two levels is not implemented", .{});
            levels[f] = lv.items;
            nlev[f] = lv.items.len;
        }
        var cells: usize = 1;
        for (nlev) |k| cells *= k;
        if (cells > 100000) return gap(cx.diags, l0, "PROC GLMPOWER: more than 100000 design cells is not implemented", .{});
        const wsum = try a.alloc(f64, cells);
        @memset(wsum, 0);
        const ysum = try a.alloc(f64, cells * dep_cols.len);
        @memset(ysum, 0);
        var wtot: f64 = 0;
        for (rows.items) |row| {
            var c: usize = 0;
            for (used.items, 0..) |k, f| {
                var idx: usize = 0;
                for (levels[f], 0..) |x, q| if (sameValue(x, row[class_cols[k]])) {
                    idx = q;
                };
                c = c * nlev[f] + idx;
            }
            const w = if (wcol) |wc| row[wc].num else 1;
            wsum[c] += w;
            wtot += w;
            for (dep_cols, 0..) |dc, d| ysum[d * cells + c] += w * row[dc].num;
        }
        for (wsum) |w| if (w == 0) return gap(cx.diags, l0, "PROC GLMPOWER: an exemplary data set with an empty design cell is not implemented", .{});
        const p = try a.alloc(f64, cells);
        for (p, wsum) |*x, w| x.* = w / wtot;
        // Sample size: N is rounded down so that every cell size N*p_c is an
        // integer (verified SAS 9.4: weights summing to 13 turn N=60 into 52,
        // to 10 turn 57 into 50, with Nominal/Actual rows and a NOTE).
        // ponytail: the unit is sum(w)/gcd(cell weight sums), integer weights only.
        var unit: f64 = 0;
        var g: u64 = 0;
        for (wsum) |w| {
            if (w != @floor(w) or w > 1e12) return gap(cx.diags, l0, "PROC GLMPOWER: non-integer WEIGHT values (fractional cell allocation) are not implemented", .{});
            g = std.math.gcd(g, @as(u64, @intFromFloat(w)));
        }
        unit = wtot / @as(f64, @floatFromInt(g));
        const n_nominal = s.ntotal;
        const n = @floor(n_nominal / unit) * unit;
        const adjusted = n != n_nominal;
        if (n == 0) return gap(cx.diags, l0, "PROC GLMPOWER: an NTOTAL= below the smallest balanced allocation is not implemented", .{});
        const cf: f64 = @floatFromInt(cells);
        if (n < cf) return gap(cx.diags, l0, "PROC GLMPOWER: NTOTAL= below the number of design cells (negative error DF) is not implemented", .{});
        const dfe = n - cf;
        const ts = try tests(cx, s, used.items, nlev);
        const mu = try a.alloc(f64, ysum.len);
        for (mu, 0..) |*x, k| x.* = ysum[k] / wsum[k % cells];

        try byHeader(a, out, ds, sl, by_cols);
        var nrows: usize = 0;
        var labels: std.ArrayList([]const u8) = .empty;
        var values: std.ArrayList([]const u8) = .empty;
        if (dep_cols.len == 1) {
            try labels.append(a, "Dependent Variable");
            try values.append(a, ds.columns.items[dep_cols[0]].name);
        }
        if (wcol) |wc| {
            try labels.append(a, "Weight Variable");
            try values.append(a, ds.columns.items[wc].name);
        }
        // Verified (SAS 9.4): an explicit ALPHA= is listed before the
        // standard deviation; the default after the sample size.
        if (s.alpha_given) {
            try labels.append(a, "Alpha");
            try values.append(a, try numText(a, s.alpha));
        }
        if (s.stddev.len == 1) {
            try labels.append(a, "Error Standard Deviation");
            try values.append(a, try numText(a, s.stddev[0]));
        }
        if (adjusted) {
            try labels.appendSlice(a, &.{ "Nominal Total Sample Size", "Actual Total Sample Size" });
            try values.appendSlice(a, &.{ try numText(a, n_nominal), try numText(a, n) });
        } else {
            try labels.append(a, "Total Sample Size");
            try values.append(a, try numText(a, n));
        }
        if (!s.alpha_given) {
            try labels.append(a, "Alpha");
            try values.append(a, try numText(a, s.alpha));
        }
        try labels.append(a, "Error Degrees of Freedom");
        try values.append(a, try numText(a, dfe));
        try renderFixed(a, out, labels.items, values.items);

        var sd_dec: usize = 0;
        for (s.stddev) |x| sd_dec = @max(sd_dec, decimals(x));
        var c_index: std.ArrayList([]const u8) = .empty;
        var c_dep: std.ArrayList([]const u8) = .empty;
        var c_type: std.ArrayList([]const u8) = .empty;
        var c_src: std.ArrayList([]const u8) = .empty;
        var c_sd: std.ArrayList([]const u8) = .empty;
        var c_df: std.ArrayList([]const u8) = .empty;
        var c_pow: std.ArrayList([]const u8) = .empty;
        var c_err: std.ArrayList([]const u8) = .empty;
        var any_err = false;
        var zero_dfe: usize = 0;
        var idx: usize = 0;
        for (dep_cols, 0..) |dc, d| for (ts) |tst| {
            const qr = try quadForm(a, tst.l, tst.rows, cells, mu[d * cells .. (d + 1) * cells], p);
            for (s.stddev) |sd| {
                idx += 1;
                nrows += 1;
                if (qr.rank == 0) return gap(cx.diags, l0, "PROC GLMPOWER: a test with zero degrees of freedom is not implemented", .{});
                try c_index.append(a, try std.fmt.allocPrint(a, "{d}", .{idx}));
                try c_dep.append(a, ds.columns.items[dc].name);
                try c_type.append(a, if (tst.kind == .effect) "Effect" else "Contrast");
                try c_src.append(a, tst.source);
                try c_sd.append(a, try std.fmt.allocPrint(a, "{d:.[1]}", .{ sd, sd_dec }));
                if (tst.inestimable) {
                    // Verified (SAS 9.4): DF and power missing, Error column.
                    try c_df.append(a, ".");
                    try c_pow.append(a, " .   ");
                    try c_err.append(a, "Inestimable");
                    any_err = true;
                    continue;
                }
                try c_df.append(a, try std.fmt.allocPrint(a, "{d}", .{qr.rank}));
                if (dfe == 0) {
                    // Verified (SAS 9.4): missing power, "Invalid input", one WARNING.
                    try c_pow.append(a, " .   ");
                    try c_err.append(a, "Invalid input");
                    any_err = true;
                    zero_dfe += 1;
                    continue;
                }
                try c_err.append(a, "");
                const nc = n * qr.q / (sd * sd);
                const pw = power(nc, @floatFromInt(qr.rank), dfe, s.alpha);
                if (!std.math.isFinite(pw)) return gap(cx.diags, l0, "PROC GLMPOWER: power outside the verified numerical domain", .{});
                try c_pow.append(a, try std.fmt.allocPrint(a, "{d:.3}", .{pw}));
            }
        };
        var cols: std.ArrayList(Col) = .empty;
        try cols.append(a, .{ .top = "", .bottom = "Index", .numeric = true, .cells = c_index.items, .min = 8 });
        if (dep_cols.len > 1) try cols.append(a, .{ .top = "", .bottom = "Dependent", .numeric = false, .cells = c_dep.items });
        if (s.contrasts.len > 0) try cols.append(a, .{ .top = "", .bottom = "Type", .numeric = false, .cells = c_type.items });
        try cols.append(a, .{ .top = "", .bottom = "Source", .numeric = false, .cells = c_src.items });
        if (s.stddev.len > 1) try cols.append(a, .{ .top = "Std", .bottom = "Dev", .numeric = true, .cells = c_sd.items, .min = 4 });
        try cols.append(a, .{ .top = "Test", .bottom = "DF", .numeric = true, .cells = c_df.items });
        try cols.append(a, .{ .top = "", .bottom = "Power", .numeric = true, .cells = c_pow.items });
        if (any_err) try cols.append(a, .{ .top = "", .bottom = "Error", .numeric = false, .cells = c_err.items, .left = true });
        try renderComputed(a, out, cols.items);
        if (adjusted) try cx.diags.note(l0, "The input sample size is adjusted in {d} scenarios in the output table.", .{nrows});
        if (zero_dfe > 0) try cx.diags.warn(l0, "Error degrees of freedom is zero in {d} scenarios in the output table.", .{zero_dfe});
    }
    if (s.plot_line) |l| {
        diag.markGap();
        try cx.diags.recoverableErr(l, "PROC GLMPOWER: the PLOT statement (power graphics) is not implemented; the tables above are complete, the graph is not produced", .{});
    }
}

test "STAT-GLMPOWER-001 contrast noncentrality matches hand calculation" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // 2x3 cells, weights 1,2,2 per row (shares of 10); the contrast is the
    // average over the two rows of mu.1 - mu.3.
    const l = [_]f64{ 0.5, 0, -0.5, 0.5, 0, -0.5 };
    const mu = [_]f64{ 14, 16, 21, 10, 15, 16 };
    const p = [_]f64{ 0.1, 0.2, 0.2, 0.1, 0.2, 0.2 };
    const r = try quadForm(a, &l, 1, 6, &mu, &p);
    // (L mu)^2 / sum(L^2/p) = 42.25 / (0.25*(10+5+10+5)) = 42.25/7.5.
    try std.testing.expectEqual(@as(usize, 1), r.rank);
    try std.testing.expectApproxEqRel(42.25 / 7.5, r.q, 1e-12);
    // lambda = N q / sigma^2 = 60 * 5.6333 / 25 = 13.52 (hand value).
    try std.testing.expectApproxEqRel(13.52, 60 * r.q / 25, 1e-12);
    // SAS prints 0.951; half a unit of the third decimal bounds the rounding.
    try std.testing.expect(@abs(power(13.52, 1, 54, 0.05) - 0.951) <= 0.0005);
    // Under the null the rejection probability is alpha (exact identity);
    // the tolerance is the critical-value bisection width.
    try std.testing.expectApproxEqAbs(0.05, power(0, 2, 54, 0.05), 1e-9);
}

test "STAT-GLMPOWER-001 dependent contrast rows reduce the rank" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // Rows (1,-1,0), (0,1,-1), (1,0,-1): rank 2, same q as the first two.
    const l3 = [_]f64{ 1, -1, 0, 0, 1, -1, 1, 0, -1 };
    const mu = [_]f64{ 3, 5, 9 };
    const p = [_]f64{ 1.0 / 3.0, 1.0 / 3.0, 1.0 / 3.0 };
    const r3 = try quadForm(a, &l3, 3, 3, &mu, &p);
    const r2 = try quadForm(a, l3[0..6], 2, 3, &mu, &p);
    try std.testing.expectEqual(@as(usize, 2), r3.rank);
    try std.testing.expectApproxEqRel(r2.q, r3.q, 1e-12);
    // Balanced one-way: q = sum p (mu - mean)^2 = (1/3)(9+1+... ) by hand:
    // mean 17/3; deviations -8/3, -2/3, 10/3; squares 64+4+100 = 168/9.
    try std.testing.expectApproxEqRel(168.0 / 27.0, r2.q, 1e-12);
}
