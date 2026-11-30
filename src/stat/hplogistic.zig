//! PROC HPLOGISTIC data input, variable roles and the default binary logit
//! fit, SAS/STAT 15.4 Chapter 61 (PROC HPLOGISTIC statement pp.4746-4751,
//! BY pp.4751-4752, FREQ p.4753, ID p.4753, WEIGHT p.4764, Missing Values
//! pp.4764-4765). The default fit is a binary logit maximum-likelihood model
//! with GLM-parameterized CLASS main effects, solved by Newton-Raphson on the
//! objective -logL/sum(freq) (NORMALIZE=YES). Pinned against SAS 15.4
//! reference runs (ITDETAILS): the iteration-0 parameters are the weighted
//! least-squares fit of the IRLS working response at mu0 = 5/6 (event) and
//! 1/6 (nonevent); each iteration is a full Newton step; GCONV at iteration k
//! uses the Newton decrement g'H^-1 g of iteration k-1 over |f_k|, and is
//! tested before ABSGCONV (max |g_k| <= 1E-7). Everything else documented
//! (SELECTION, OUTPUT, CODE, PARTITION, PERFORMANCE, model options other
//! than NOINT, nested/polynomial effects, multinomial responses, the other
//! optimization options) is a D-009 gap (rc 2) raised before any listing text.
//! STAT-HPLOGISTIC-003 (CLASS p.4752, MODEL pp.4753-4760), settled by batched
//! SAS 9.4 runs (2026-11-29): response options DESCENDING / EVENT= / REF= /
//! ORDER=, character responses, NOINT, CLASS*continuous and CLASS*CLASS
//! interactions, unused CLASS variables and repeated main effects.
//! Settled by a batched SAS 9.4 run (2026-11-29): a missing FREQ value or one
//! below 1 leaves the row read but unused and outside both frequency sums;
//! an input with no usable observation lists the two HP tables, then
//! "ERROR: Invalid or missing data." (rc 1), and such a BY group gets no
//! page while the other groups are analyzed.
const std = @import("std");
const proc = @import("../proc.zig");
const hp = @import("hp_shared.zig");
const diag = @import("../diag.zig");
const lex = @import("../lexer.zig");
const format = @import("../format.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Value = @import("../value.zig").Value;
const by = @import("by_groups.zig");
const lists = @import("variable_lists.zig");
const lf = @import("logistic_fit.zig");
const ui = @import("univ_inference.zig");
const fns = @import("../functions.zig");
const A = std.mem.Allocator;
const eq = std.ascii.eqlIgnoreCase;
const Out = std.ArrayList(u8);

/// A model effect: its continuous variables (written order) and its CLASS
/// variables (CLASS-statement order). SAS 9.4 batched runs: an interaction is
/// named and coded with the continuous variables first, then the CLASS
/// variables in CLASS-statement order (h*g with CLASS h g -> "h*g u p";
/// g*x4*x2 -> "x4*x2*g p"); the first CLASS variable's level varies slowest.
/// `nest`: written as a nested effect x2(g) (SAS 9.4 batched run: named
/// "x2(g)", coded exactly like x2*g).
pub const Effect = struct { conts: []const usize, cls: []const usize, nest: bool = false };

/// Response-variable options (MODEL statement, pp.4742-4744).
pub const RespOrder = enum { formatted, internal, data, freq, freqdata, freqformatted, freqinternal };
pub const Pick = union(enum) { first, last, value: []const u8 };

/// CLASS variable options (Chapter 22 CLASS statement, pp.548-551; UPCASE
/// p.4740). null: not given for this variable, the global option applies.
pub const ClassOpt = struct {
    desc: bool = false,
    order: ?RespOrder = null,
    ref: ?Pick = null,
};
pub const Param = enum { glm, reference };

pub const Spec = struct {
    ds: *Dataset,
    data_name: []const u8,
    response: usize = 0,
    effects: []const Effect = &.{},
    classes: []const usize = &.{},
    /// Per-variable CLASS options, parallel to `classes`.
    class_opts: []const ClassOpt = &.{},
    class_desc: bool = false,
    class_order: RespOrder = .formatted,
    class_ref: ?Pick = null,
    /// PARAM= as written (null: not given).
    param_given: ?Param = null,
    /// Effective parameterization (SAS 9.4 batched run: a per-variable REF=
    /// without PARAM= assumes the reference parameterization, with a NOTE).
    param: Param = .glm,
    ref_note: bool = false,
    upcase: bool = false,
    truncate: bool = false,
    /// MODEL OFFSET= variable (p.4746).
    offset: ?usize = null,
    freq: ?usize = null,
    weight: ?usize = null,
    ids: []const usize = &.{},
    by_cols: []const usize = &.{},
    by_desc: []const bool = &.{},
    notsorted: bool = false,
    noprint: bool = false,
    noitprint: bool = false,
    alpha: f64 = 0.05,
    resp_order: RespOrder = .formatted,
    resp_desc: bool = false,
    noint: bool = false,
    /// MODEL CL / ALPHA= / DDFM=RESIDUAL (pp.4744-4745), SAS 9.4 batched run.
    cl: bool = false,
    stb: bool = false,
    ddfm_residual: bool = false,
    /// EVENT= (default FIRST); REF= is folded into it for a binary response.
    event: Pick = .first,
    ref: ?Pick = null,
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
    return cx.diags.fail(error.ParseError, lineOf(t, i), "PROC HPLOGISTIC: invalid statement or token {s}", .{if (i < t.len) t[i].text else "<end>"});
}
fn user(cx: proc.ProcCtx, line: usize, comptime text: []const u8, args: anytype) diag.Error {
    return cx.diags.fail(error.ParseError, line, "PROC HPLOGISTIC: " ++ text, args);
}
fn gap(cx: proc.ProcCtx, line: usize, comptime text: []const u8, args: anytype) diag.Error {
    return proc.failGap(cx.diags, line, "PROC HPLOGISTIC: " ++ text, args);
}
fn upper(a: A, s: []const u8) ![]const u8 {
    return std.ascii.allocUpperString(a, s);
}

fn dsName(a: A, cx: proc.ProcCtx, t: []const lex.Token, i: *usize) diag.Error![]const u8 {
    if (!at(t, i.*, .name)) return invalid(cx, t, i.*);
    var name = t[i.*].text;
    i.* += 1;
    if (at(t, i.*, .dot)) {
        if (!at(t, i.* + 1, .name)) return invalid(cx, t, i.* + 1);
        name = try std.fmt.allocPrint(a, "{s}.{s}", .{ name, t[i.* + 1].text });
        i.* += 2;
    }
    return name;
}

fn column(cx: proc.ProcCtx, ds: *Dataset, t: []const lex.Token, i: usize) diag.Error!usize {
    if (!at(t, i, .name)) return invalid(cx, t, i);
    return ds.indexOf(t[i].text) orelse cx.diags.fail(error.ParseError, t[i].line, "Variable {s} not found.", .{try upper(cx.arena, t[i].text)});
}

/// Variable names (lists such as x1-x10 expanded) in t[start..end].
fn names(cx: proc.ProcCtx, ds: *Dataset, t: []const lex.Token, start: usize, end: usize) diag.Error![]usize {
    const a = cx.arena;
    var cols: std.ArrayList(usize) = .empty;
    var j = start;
    while (j < end) {
        if (!at(t, j, .name)) return invalid(cx, t, j);
        const line = t[j].line;
        const got = try lists.next(a, ds, t[0..end], &j, cx.diags);
        for (got) |n| try cols.append(a, ds.indexOf(n) orelse return cx.diags.fail(error.ParseError, line, "Variable {s} not found.", .{try upper(a, n)}));
    }
    return cols.items;
}

/// PROC statement options documented on pp.4746-4751 that this ticket does
/// not implement: each is a visible gap, never a silent no-op.
const gap_options = [_][]const u8{ "absconv", "abstol", "absfconv", "absftol", "absgconv", "absgtol", "fconv", "ftol", "fmtlibxml", "gconv", "gtol", "inest", "itdetails", "itselect", "maxfunc", "maxfu", "maxiter", "maxit", "maxtime", "miniter", "minit", "namelen", "normalize", "nostderr", "outest", "singchol", "singsweep", "singular", "technique", "tech", "nocluster", "nclass" };

pub fn parse(cx: proc.ProcCtx, t: []const lex.Token) diag.Error!Spec {
    const a = cx.arena;
    var data: ?[]const u8 = null;
    var s: Spec = .{ .ds = undefined, .data_name = "" };
    var i: usize = 2;
    const l0 = lineOf(t, 0);
    while (i < t.len and !at(t, i, .semicolon) and !at(t, i, .eof)) {
        if (!at(t, i, .name)) return invalid(cx, t, i);
        const word = t[i].text;
        if (eq(word, "data") and at(t, i + 1, .eq)) {
            if (data != null) return user(cx, t[i].line, "DATA= is specified more than once", .{});
            i += 2;
            data = try dsName(a, cx, t, &i);
            if (at(t, i, .lparen)) {
                var depth: usize = 0;
                while (i < t.len and !at(t, i, .eof)) : (i += 1) {
                    if (at(t, i, .lparen)) depth += 1;
                    if (at(t, i, .rparen)) {
                        depth -= 1;
                        if (depth == 0) break;
                    }
                }
                if (!at(t, i, .rparen)) return invalid(cx, t, i);
                i += 1;
            }
        } else if (eq(word, "alpha") and at(t, i + 1, .eq)) {
            if (!at(t, i + 2, .number)) return invalid(cx, t, i + 2);
            const v = std.fmt.parseFloat(f64, t[i + 2].text) catch return invalid(cx, t, i + 2);
            if (!(v > 0 and v < 1)) return user(cx, t[i].line, "ALPHA= must be between 0 and 1", .{});
            // ALPHA= sets the MODEL CL level unless MODEL ALPHA= is given.
            s.alpha = v;
            i += 3;
        } else if (eq(word, "noprint")) {
            s.noprint = true;
            i += 1;
        } else if (eq(word, "noitprint")) {
            s.noitprint = true;
            i += 1;
        } else {
            for (gap_options) |g| if (eq(word, g)) return gap(cx, t[i].line, "the {s} option is not implemented", .{try upper(a, word)});
            return invalid(cx, t, i);
        }
    }
    if (!at(t, i, .semicolon)) return invalid(cx, t, i);
    const raw = if (data) |name|
        cx.lib.find(name) orelse return user(cx, l0, "input data set {s} not found", .{name})
    else
        proc.lastDataset(cx.lib) orelse return user(cx, l0, "there is no default input data set (_LAST_ is _NULL_)", .{});
    s.ds = try proc.procInput(a, raw, t, cx.diags);
    const nm = data orelse raw.name;
    s.data_name = if (std.mem.indexOfScalar(u8, nm, '.') == null) try std.fmt.allocPrint(a, "WORK.{s}", .{try upper(a, nm)}) else try upper(a, nm);

    var bys: by.Statements = .{};
    var by_seen = false;
    var model_seen = false;
    var classes: std.ArrayList(usize) = .empty;
    var class_opts: std.ArrayList(ClassOpt) = .empty;
    var formats: std.ArrayList(proc.VarSpec) = .empty;
    var ids: std.ArrayList(usize) = .empty;
    var model_tokens: ?[2]usize = null;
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
            // SAS 9.4 batched run: a user error, no listing.
            if (model_seen) return cx.diags.fail(error.ParseError, line, "Only one MODEL statement can be specified.", .{});
            model_seen = true;
            model_tokens = .{ i, end };
        } else if (kw(t, i, "class")) {
            if (model_seen) return user(cx, line, "the CLASS statement must precede the MODEL statement", .{});
            try parseClass(cx, &s, t, i + 1, end, &classes, &class_opts);
        } else if (kw(t, i, "freq") or kw(t, i, "weight")) {
            const is_freq = kw(t, i, "freq");
            const role: []const u8 = if (is_freq) "FREQ" else "WEIGHT";
            if (end != i + 2) return user(cx, line, "the {s} statement takes exactly one variable", .{role});
            if ((if (is_freq) s.freq else s.weight) != null) return cx.diags.fail(error.ParseError, line, "Only one {s} statement can be specified.", .{role});
            const c = try column(cx, s.ds, t, i + 1);
            if (s.ds.columns.items[c].type != .num) return user(cx, line, "{s} variable {s} must be numeric", .{ role, s.ds.columns.items[c].name });
            if (is_freq) s.freq = c else s.weight = c;
        } else if (kw(t, i, "id")) {
            // ID variables only reach OUTPUT data sets (p.4753), which this
            // ticket does not write; they are validated and otherwise inert.
            if (end == i + 1) return invalid(cx, t, end);
            for (try names(cx, s.ds, t, i + 1, end)) |c| try ids.append(a, c);
        } else if (kw(t, i, "by")) {
            // "If you specify more than one BY statement, only the last one
            // specified is used" (p.4751).
            by_seen = true;
            bys = .{};
            var j = i;
            try bys.read(a, t, &j);
        } else if (kw(t, i, "run") or kw(t, i, "quit") or kw(t, i, "where")) {
            // Step boundaries; WHERE is applied by procInput.
        } else if (kw(t, i, "performance")) {
            // Shared single-machine PERFORMANCE contract (STAT-HP-001).
            var perf: hp.Performance = .{};
            try hp.parsePerformance(cx.diags, "HPLOGISTIC", t, i, end, &perf);
        } else if (kw(t, i, "format")) {
            // A FORMAT statement in the step (SAS 9.4 batched run: it sets
            // the formatted response and CLASS levels like a data-step format).
            var j = i;
            proc.parseProcFormat(a, t, &j, &formats) catch return invalid(cx, t, i);
        } else if (kw(t, i, "selection") or kw(t, i, "output") or kw(t, i, "code") or kw(t, i, "partition") or kw(t, i, "label") or kw(t, i, "attrib")) {
            return gap(cx, line, "the {s} statement is not implemented", .{try upper(a, t[i].text)});
        } else return invalid(cx, t, i);
        i = end + 1;
    }
    if (!model_seen) return user(cx, l0, "a MODEL statement is required", .{});
    for (formats.items) |f| if (s.ds.indexOf(f.name) == null) return cx.diags.fail(error.ParseError, l0, "Variable {s} not found.", .{try upper(a, f.name)});
    s.ds = try by.withFormats(a, s.ds, formats.items);
    s.classes = classes.items;
    s.class_opts = class_opts.items;
    s.ids = ids.items;
    var any_var_ref = false;
    for (s.class_opts) |o| {
        if (o.ref != null) any_var_ref = true;
    }
    if (s.param_given) |p| {
        s.param = p;
    } else if (any_var_ref or s.class_ref != null) {
        // SAS 9.4 batched run: a global REF= without PARAM= also assumes the
        // reference parameterization, with the same NOTE.
        s.param = .reference;
        s.ref_note = true;
    }
    // SAS 9.4 batched run: a per-variable or global REF= under an explicit
    // PARAM=GLM moves that level last.

    try parseModel(cx, &s, t, model_tokens.?[0], model_tokens.?[1]);
    if (s.offset) |oc| if (oc == s.response or classPos(&s, oc) != null) return gap(cx, l0, "an OFFSET= variable that is the response or a CLASS variable is not verified", .{});
    if (by_seen) {
        const resolved = try bys.resolve(a, s.ds, cx.diags);
        const cols = try a.alloc(usize, resolved.names.len);
        for (resolved.names, cols) |n, *c| c.* = s.ds.indexOf(n).?;
        s.by_cols = cols;
        s.by_desc = resolved.desc;
        s.notsorted = resolved.notsorted;
        // Only a FORMAT statement in this step is new here; a data-step
        // format on a BY variable keeps the shared BY-group behavior.

    }
    return s;
}

fn parsePick(cx: proc.ProcCtx, t: []const lex.Token, i: usize) diag.Error!Pick {
    if (at(t, i, .string)) return .{ .value = std.mem.trimEnd(u8, t[i].text, " ") };
    if (kw(t, i, "first")) return .first;
    if (kw(t, i, "last")) return .last;
    return invalid(cx, t, i);
}

fn parseOrder(cx: proc.ProcCtx, t: []const lex.Token, i: usize) diag.Error!RespOrder {
    if (at(t, i, .name)) {
        inline for (@typeInfo(RespOrder).@"enum".fields) |f| {
            if (eq(t[i].text, f.name)) return @field(RespOrder, f.name);
        }
    }
    return invalid(cx, t, i);
}

/// CLASS variable <(options)> ... </ global-options> (pp.548-551, p.4740).
fn parseClass(cx: proc.ProcCtx, s: *Spec, t: []const lex.Token, start: usize, end: usize, classes: *std.ArrayList(usize), opts: *std.ArrayList(ClassOpt)) diag.Error!void {
    const a = cx.arena;
    const line = t[start - 1].line;
    var slash = start;
    while (slash < end and !at(t, slash, .slash)) slash += 1;
    var i = start;
    while (i < slash) {
        var stop = i;
        while (stop < slash and !at(t, stop, .lparen)) stop += 1;
        if (stop > i) {
            for (try names(cx, s.ds, t, i, stop)) |c| {
                for (classes.items) |p| if (p == c) return user(cx, line, "CLASS variable {s} is listed more than once", .{s.ds.columns.items[c].name});
                try classes.append(a, c);
                try opts.append(a, .{});
            }
        }
        if (stop == slash) break;
        if (stop == i or opts.items.len == 0) return invalid(cx, t, stop);
        const o = &opts.items[opts.items.len - 1];
        i = stop + 1;
        while (i < slash and !at(t, i, .rparen)) {
            if (kw(t, i, "descending") or kw(t, i, "desc")) {
                o.desc = true;
                i += 1;
            } else if ((kw(t, i, "ref") or kw(t, i, "reference")) and at(t, i + 1, .eq)) {
                o.ref = try parsePick(cx, t, i + 2);
                i += 3;
            } else if (kw(t, i, "order") and at(t, i + 1, .eq)) {
                o.order = try parseOrder(cx, t, i + 2);
                i += 3;
            } else if (kw(t, i, "split")) {
                // p.4740: HPLOGISTIC does not support SPLIT.
                return user(cx, line, "the SPLIT option is not supported in the CLASS statement", .{});
            } else if (at(t, i, .name)) {
                return gap(cx, line, "the CLASS variable option {s} is not implemented", .{try upper(a, t[i].text)});
            } else return invalid(cx, t, i);
        }
        if (!at(t, i, .rparen)) return invalid(cx, t, i);
        i += 1;
    }
    // Global options apply to every CLASS statement (p.548).
    i = slash + 1;
    while (i < end) {
        if (kw(t, i, "descending") or kw(t, i, "desc")) {
            s.class_desc = true;
            i += 1;
        } else if ((kw(t, i, "ref") or kw(t, i, "reference")) and at(t, i + 1, .eq)) {
            const p = try parsePick(cx, t, i + 2);
            if (p == .value) return invalid(cx, t, i + 2);
            s.class_ref = p;
            i += 3;
        } else if (kw(t, i, "order") and at(t, i + 1, .eq)) {
            s.class_order = try parseOrder(cx, t, i + 2);
            i += 3;
        } else if (kw(t, i, "param") and at(t, i + 1, .eq)) {
            // SAS 9.4 batched run: PARAM=EFFECT is a syntax error
            // ("expecting one of the following: GLM, REF, REFERENCE").
            if (kw(t, i + 2, "glm")) {
                s.param_given = .glm;
            } else if (kw(t, i + 2, "ref") or kw(t, i + 2, "reference")) {
                s.param_given = .reference;
            } else return cx.diags.fail(error.ParseError, line, "Syntax error, expecting one of the following: GLM, REF, REFERENCE.", .{});
            i += 3;
        } else if (kw(t, i, "upcase")) {
            s.upcase = true;
            i += 1;
        } else if (kw(t, i, "truncate") and !at(t, i + 1, .eq)) {
            // p.4740: bare TRUNCATE levelizes on the first 16 characters of
            // the formatted values (SAS 9.4 batched run: no listing change
            // for short levels). A longer level is a gap at levelizing.
            s.truncate = true;
            i += 1;
        } else if (kw(t, i, "split")) {
            return user(cx, line, "the SPLIT option is not supported in the CLASS statement", .{});
        } else if (at(t, i, .name)) {
            return gap(cx, line, "the CLASS global option {s} is not implemented", .{try upper(a, t[i].text)});
        } else return invalid(cx, t, i);
    }
}

fn classPos(s: *const Spec, c: usize) ?usize {
    for (s.classes, 0..) |k, p| if (k == c) return p;
    return null;
}

fn addEffect(cx: proc.ProcCtx, s: *Spec, effects: *std.ArrayList(Effect), vars: []const usize, nest: bool, line: usize) diag.Error!void {
    const a = cx.arena;
    var conts: std.ArrayList(usize) = .empty;
    var cls: std.ArrayList(usize) = .empty;
    for (vars, 0..) |c, q| {
        if (c == s.response) return user(cx, line, "the response variable {s} cannot also be an explanatory effect", .{s.ds.columns.items[c].name});
        // SAS 9.4 batched run: x2*x2 is the product column, named "x2*x2".
        // A repeated CLASS variable has no reference run.
        for (vars[0..q]) |d| if (d == c and classPos(s, c) != null) return gap(cx, line, "a CLASS variable repeated within an effect is not verified", .{});
        if (classPos(s, c) != null) {
            try cls.append(a, c);
        } else {
            if (s.ds.columns.items[c].type != .num) return user(cx, line, "variable {s} in the MODEL statement must be numeric or listed in the CLASS statement", .{s.ds.columns.items[c].name});
            try conts.append(a, c);
        }
    }
    const Ctx = struct {
        s: *const Spec,
        fn less(cx2: @This(), x: usize, y: usize) bool {
            return classPos(cx2.s, x).? < classPos(cx2.s, y).?;
        }
    };
    // SAS 9.4 batched runs (x4*x2, g*x4*x2): same iterates, but SAS reports
    // GCONV where the lagged-decrement rule here gives ABSGCONV; until the
    // criterion is pinned, a product of continuous variables stays a gap.
    // A power of one variable (x2*x2) matches SAS (same run, GCONV).
    if (conts.items.len > 1) for (conts.items) |c| if (c != conts.items[0]) return gap(cx, line, "an effect with two or more different continuous variables is not verified", .{});
    std.mem.sort(usize, cls.items, Ctx{ .s = s }, Ctx.less);
    if (cls.items.len > 8) return gap(cx, line, "an interaction of more than 8 CLASS variables is not implemented", .{});
    for (effects.items) |e| {
        const same_cls = std.mem.eql(usize, e.cls, cls.items);
        if (same_cls and std.mem.eql(usize, e.conts, conts.items)) {
            // SAS 9.4 batched run: a repeated main effect (numeric or CLASS)
            // is dropped; the model and "Number of Effects" count it once.
            // Same run: a repeated interaction (g*x2 x2*g) is dropped too.
            if (vars.len == 1 or e.nest == nest) return;
            return gap(cx, line, "an effect repeated as both a nested and a crossed effect is not verified", .{});
        }
        if (same_cls and e.conts.len == conts.items.len and conts.items.len > 1) {
            var all = true;
            for (conts.items) |c| {
                if (std.mem.indexOfScalar(usize, e.conts, c) == null) all = false;
            }
            for (e.conts) |c| {
                if (std.mem.indexOfScalar(usize, conts.items, c) == null) all = false;
            }
            if (all) return gap(cx, line, "an interaction repeated in another variable order is not verified", .{});
        }
    }
    try effects.append(a, .{ .conts = conts.items, .cls = cls.items, .nest = nest });
}

fn parseModel(cx: proc.ProcCtx, s: *Spec, t: []const lex.Token, start: usize, end: usize) diag.Error!void {
    const a = cx.arena;
    const line = t[start].line;
    var i = start + 1;
    if (!at(t, i, .name)) return user(cx, line, "the MODEL statement needs response = effects", .{});
    if (at(t, i + 1, .slash)) return gap(cx, line, "the events/trials response syntax is not implemented", .{});
    s.response = try column(cx, s.ds, t, i);
    i += 1;
    if (at(t, i, .lparen)) {
        i += 1;
        var event_seen = false;
        while (i < end and !at(t, i, .rparen)) {
            if (!at(t, i, .name)) return invalid(cx, t, i);
            const w = t[i].text;
            if (eq(w, "descending") or eq(w, "desc")) {
                s.resp_desc = true;
                i += 1;
            } else if ((eq(w, "event") or eq(w, "ref")) and at(t, i + 1, .eq)) {
                const pick: Pick = if (at(t, i + 2, .string))
                    .{ .value = std.mem.trimEnd(u8, t[i + 2].text, " ") }
                else if (kw(t, i + 2, "first")) .first else if (kw(t, i + 2, "last")) .last else return invalid(cx, t, i + 2);
                if (eq(w, "event")) {
                    event_seen = true;
                    s.event = pick;
                } else s.ref = pick;
                i += 3;
            } else if (eq(w, "order") and at(t, i + 1, .eq) and at(t, i + 2, .name)) {
                const v = t[i + 2].text;
                s.resp_order = inline for (@typeInfo(RespOrder).@"enum".fields) |f| {
                    if (eq(v, f.name)) break @field(RespOrder, f.name);
                } else return invalid(cx, t, i + 2);
                i += 3;
            } else return invalid(cx, t, i);
        }
        if (!at(t, i, .rparen)) return invalid(cx, t, i);
        i += 1;
        // SAS 9.4 batched run: y(event='1' ref='0') models EVENT= (REF= ignored).
        if (event_seen) s.ref = null;
    }
    if (!at(t, i, .eq)) return user(cx, line, "the MODEL statement needs response = effects", .{});
    i += 1;
    var stop = i;
    while (stop < end and !at(t, stop, .slash)) : (stop += 1) {
    }
    if (stop < end) {
        // NOINT (p.4746), verified by a SAS 9.4 batched run: no intercept
        // column, the global null hypothesis is beta = 0 (p = 1/2), its DF is
        // the rank. Every other model option stays a visible gap.
        // CL, ALPHA=, DDFM= and NOCHECK verified by the same kind of run:
        // NOCHECK leaves the listing unchanged for a model whose estimates
        // exist (the existence check itself is STAT-HPLOGISTIC-012).
        var j = stop + 1;
        while (j < end) {
            if (kw(t, j, "noint")) {
                s.noint = true;
                j += 1;
            } else if (kw(t, j, "cl")) {
                s.cl = true;
                j += 1;
            } else if (kw(t, j, "stb")) {
                s.stb = true;
                j += 1;
            } else if (kw(t, j, "nocheck")) {
                j += 1;
            } else if (kw(t, j, "offset") and at(t, j + 1, .eq)) {
                if (!at(t, j + 2, .name)) return invalid(cx, t, j + 2);
                const c = try column(cx, s.ds, t, j + 2);
                if (s.ds.columns.items[c].type != .num) return user(cx, line, "the OFFSET= variable {s} must be numeric", .{s.ds.columns.items[c].name});
                s.offset = c;
                j += 3;
            } else if (kw(t, j, "alpha") and at(t, j + 1, .eq)) {
                if (!at(t, j + 2, .number)) return invalid(cx, t, j + 2);
                const v = std.fmt.parseFloat(f64, t[j + 2].text) catch return invalid(cx, t, j + 2);
                if (!(v > 0 and v < 1)) return user(cx, line, "ALPHA= must be between 0 and 1", .{});
                s.alpha = v;
                j += 3;
            } else if (kw(t, j, "ddfm") and at(t, j + 1, .eq)) {
                if (kw(t, j + 2, "residual") or kw(t, j + 2, "res")) {
                    s.ddfm_residual = true;
                } else if (kw(t, j + 2, "none")) {
                    s.ddfm_residual = false;
                } else return invalid(cx, t, j + 2);
                j += 3;
            } else if (at(t, j, .name)) {
                return gap(cx, line, "MODEL statement options are not implemented ({s})", .{try upper(a, t[j].text)});
            } else return invalid(cx, t, j);
        }
    }
    if (stop == i) return gap(cx, line, "an intercept-only model is not verified", .{});
    // SAS 9.4 batched run: OFFSET= alone (Model Information "Offset Variable"
    // row after the response). The row order beside WEIGHT/FREQ rows and the
    // NOINT null model with an offset have no reference run.

    var effects: std.ArrayList(Effect) = .empty;
    var j = i;
    while (j < stop) {
        if (!at(t, j, .name)) return invalid(cx, t, j);
        var vars: std.ArrayList(usize) = .empty;
        if (at(t, j + 1, .lparen)) {
            // Nested effect (SAS 9.4 batched run, x2(g)): a continuous
            // variable within one CLASS variable. Other nestings have no run.
            const outer = try column(cx, s.ds, t, j);
            if (!at(t, j + 2, .name) or !at(t, j + 3, .rparen)) return gap(cx, line, "a nested effect other than continuous(one CLASS variable) is not verified", .{});
            const inner = try column(cx, s.ds, t, j + 2);
            if (classPos(s, outer) != null or classPos(s, inner) == null) return gap(cx, line, "a nested effect other than continuous(one CLASS variable) is not verified", .{});
            try vars.append(a, outer);
            try vars.append(a, inner);
            try addEffect(cx, s, &effects, vars.items, true, line);
            j += 4;
            continue;
        }
        if (at(t, j + 1, .pipe)) {
            // Bar effects (SAS 9.4 batched run, g|h and x2|x4@1): A|B|C
            // expands to A B A*B C A*C B*C A*B*C; @n keeps effects with at
            // most n variables. Operands other than plain variables have no run.
            var ops: std.ArrayList(usize) = .empty;
            try ops.append(a, try column(cx, s.ds, t, j));
            j += 1;
            while (at(t, j, .pipe)) {
                if (!at(t, j + 1, .name)) return invalid(cx, t, j + 1);
                if (at(t, j + 2, .star) or at(t, j + 2, .lparen)) return gap(cx, line, "a bar effect with crossed or nested operands is not verified", .{});
                try ops.append(a, try column(cx, s.ds, t, j + 1));
                j += 2;
            }
            if (at(t, j, .star) or at(t, j, .lparen)) return gap(cx, line, "a bar effect with crossed or nested operands is not verified", .{});
            var limit: usize = ops.items.len;
            if (at(t, j, .at)) {
                if (!at(t, j + 1, .number)) return invalid(cx, t, j + 1);
                limit = std.fmt.parseInt(usize, t[j + 1].text, 10) catch return invalid(cx, t, j + 1);
                if (limit == 0) return invalid(cx, t, j + 1);
                j += 2;
            }
            for (ops.items, 0..) |c, q| for (ops.items[0..q]) |d| if (c == d) return gap(cx, line, "a bar effect with a repeated variable is not verified", .{});
            var terms: std.ArrayList([]const usize) = .empty;
            for (ops.items) |c| {
                const before = terms.items.len;
                try terms.append(a, try a.dupe(usize, &.{c}));
                for (terms.items[0..before]) |old_term| {
                    const nt = try a.alloc(usize, old_term.len + 1);
                    @memcpy(nt[0..old_term.len], old_term);
                    nt[old_term.len] = c;
                    try terms.append(a, nt);
                }
            }
            for (terms.items) |term| if (term.len <= limit) try addEffect(cx, s, &effects, term, false, line);
            continue;
        }
        if (at(t, j + 1, .star)) {
            try vars.append(a, try column(cx, s.ds, t, j));
            j += 1;
            while (at(t, j, .star)) {
                try vars.append(a, try column(cx, s.ds, t, j + 1));
                j += 2;
            }
        } else {
            const got = try lists.next(a, s.ds, t[0..stop], &j, cx.diags);
            for (got) |n| {
                const c = s.ds.indexOf(n) orelse return cx.diags.fail(error.ParseError, line, "Variable {s} not found.", .{try upper(a, n)});
                var one = try a.alloc(usize, 1);
                one[0] = c;
                try addEffect(cx, s, &effects, one, false, line);
            }
            continue;
        }
        if (at(t, j, .pipe) or at(t, j, .lparen) or at(t, j, .at)) return gap(cx, line, "a bar effect with crossed or nested operands is not verified", .{});
        try addEffect(cx, s, &effects, vars.items, false, line);
    }
    // SAS 9.4 batched run: a CLASS variable outside the MODEL statement is
    // still levelized (Class Level Information) and its missing values
    // exclude the observation; it adds no design column.
    // Formatted response and CLASS levels (SAS 9.4 batched run): levels are
    // the formatted values; UPCASE uppercases the formatted value (SAS 9.4
    // batched run: $gfm. 'Pe' -> PE); ORDER=FREQINTERNAL of a formatted CLASS
    // variable and formatted BY variables have no reference run.
    if (explicitFormat(s.ds.columns.items[s.response]) != null) {
    }
    for (s.classes, s.class_opts) |k, o| if (explicitFormat(s.ds.columns.items[k]) != null) {
        const order = o.order orelse s.class_order;
        if (order == .freqinternal) return gap(cx, line, "ORDER=FREQINTERNAL for a formatted CLASS variable is not verified", .{});
    };
    s.effects = effects.items;
}

fn explicitFormat(c: anytype) ?[]const u8 {
    const spec = c.format orelse return null;
    if (spec.len == 0 or std.mem.eql(u8, spec, ".") or std.mem.eql(u8, spec, "$.")) return null;
    return spec;
}

/// Formatted response and CLASS columns become their formatted values
/// (trimmed); raw missing values stay raw so they still exclude the row.
fn labelRows(a: A, s: Spec, rows: []const []const Value) diag.Error![]const []const Value {
    const cols = s.ds.columns.items;
    var any = explicitFormat(cols[s.response]) != null;
    for (s.classes) |k| {
        if (explicitFormat(cols[k]) != null) any = true;
    }
    if (!any) return rows;
    const out = try a.alloc([]const Value, rows.len);
    for (rows, out) |row, *o| {
        const copy = try a.dupe(Value, row);
        for (0..s.classes.len + 1) |q| {
            const k = if (q == s.classes.len) s.response else s.classes[q];
            const spec = explicitFormat(cols[k]) orelse continue;
            if (isMissing(row[k])) continue;
            copy[k] = .{ .str = std.mem.trim(u8, try format.apply(a, row[k], spec), " ") };
        }
        o.* = copy;
    }
    return out;
}

fn upcaseRows(a: A, s: Spec, rows: []const []const Value) ![]const []const Value {
    const out = try a.alloc([]const Value, rows.len);
    for (rows, out) |row, *o| {
        const copy = try a.dupe(Value, row);
        for (s.classes) |k| switch (copy[k]) {
            .str => |x| copy[k] = .{ .str = try std.ascii.allocUpperString(a, x) },
            .num => {},
        };
        o.* = copy;
    }
    return out;
}

fn isMissing(v: Value) bool {
    return switch (v) {
        .num => |x| std.math.isNan(x),
        .str => |x| std.mem.trim(u8, x, " ").len == 0,
    };
}

fn levelText(a: A, v: Value) ![]const u8 {
    return switch (v) {
        .str => |x| std.mem.trimEnd(u8, x, " "),
        .num => |x| std.mem.trim(u8, try format.bestNumW(a, x, 12), " "),
    };
}

fn lessValue(_: void, x: Value, y: Value) bool {
    return switch (x) {
        .num => |p| p < y.num,
        .str => |p| std.mem.order(u8, std.mem.trimEnd(u8, p, " "), std.mem.trimEnd(u8, y.str, " ")) == .lt,
    };
}

fn sameValue(x: Value, y: Value) bool {
    return switch (x) {
        .num => |p| p == y.num,
        .str => |p| std.mem.eql(u8, std.mem.trimEnd(u8, p, " "), std.mem.trimEnd(u8, y.str, " ")),
    };
}

/// Sorted distinct values of column c over the used rows.
fn levels(a: A, rows: []const []const Value, used: []const usize, c: usize) ![]Value {
    var vals: std.ArrayList(Value) = .empty;
    for (used) |r| {
        const v = rows[r][c];
        var seen = false;
        for (vals.items) |w| if (sameValue(v, w)) {
            seen = true;
            break;
        };
        if (!seen) try vals.append(a, v);
    }
    std.mem.sort(Value, vals.items, {}, lessValue);
    return vals.items;
}

/// Response levels in the MODEL response-option order (Table 61.4, p.4743):
/// formatted and internal orders coincide for the unformatted variables this
/// procedure accepts (a formatted response is a gap); DESCENDING reverses
/// the chosen order. null: a FREQ order with tied counts (ORDER=FREQ does not
/// document the tie rule).
fn responseLevels(a: A, s: Spec, rows: []const []const Value, raw: []const []const Value, used: []const usize) !?[]Value {
    return orderedLevels(a, s, s.response, s.resp_order, s.resp_desc, rows, raw, used);
}

/// `raw`: the unformatted rows (same indexes). SAS 9.4 batched run: ORDER=
/// INTERNAL on a formatted variable orders the formatted levels by their
/// unformatted values (format 1='z' 2='a' 3='m' -> z a m).
fn orderedLevels(a: A, s: Spec, c: usize, order: RespOrder, desc: bool, rows: []const []const Value, raw: []const []const Value, used: []const usize) !?[]Value {
    var vals: std.ArrayList(Value) = .empty;
    var keys: std.ArrayList(Value) = .empty;
    var counts: std.ArrayList(f64) = .empty;
    const internal = (order == .internal or order == .freqinternal) and explicitFormat(s.ds.columns.items[c]) != null;
    for (used) |r| {
        const v = rows[r][c];
        const fq: f64 = if (s.freq) |fc| @floor(rows[r][fc].num) else 1;
        var found = false;
        for (vals.items, 0..) |w, k| if (sameValue(v, w)) {
            counts.items[k] += fq;
            if (internal and lessValue({}, raw[r][c], keys.items[k])) keys.items[k] = raw[r][c];
            found = true;
            break;
        };
        if (!found) {
            try vals.append(a, v);
            try keys.append(a, if (internal) raw[r][c] else v);
            try counts.append(a, fq);
        }
    }
    const n = vals.items.len;
    const idx = try a.alloc(usize, n);
    for (idx, 0..) |*x, k| x.* = k;
    const Ctx = struct {
        v: []const Value,
        k: []const Value,
        f: []const f64,
        by_freq: bool,
        by_value: bool,
        fn less(cx: @This(), x: usize, y: usize) bool {
            if (cx.by_freq and cx.f[x] != cx.f[y]) return cx.f[x] > cx.f[y];
            if (cx.by_value) return lessValue({}, cx.k[x], cx.k[y]);
            return x < y; // data order
        }
    };
    const by_freq = switch (order) {
        .freq, .freqdata, .freqformatted, .freqinternal => true,
        else => false,
    };
    const by_value = switch (order) {
        .formatted, .internal, .freq, .freqformatted, .freqinternal => true,
        else => false,
    };
    // SAS 9.4 batched run: CLASS ORDER=FREQ with tied counts (15/15/15)
    // breaks ties by the formatted value (p q r; data order is q r p). A
    // response tie has no reference run.
    if (order == .freq and c == s.response) {
        for (0..n) |x| for (x + 1..n) |y| if (counts.items[x] == counts.items[y]) return null;
    }
    std.mem.sort(usize, idx, Ctx{ .v = vals.items, .k = keys.items, .f = counts.items, .by_freq = by_freq, .by_value = by_value }, Ctx.less);
    const out = try a.alloc(Value, n);
    for (idx, 0..) |k, j| out[if (desc) n - 1 - j else j] = vals.items[k];
    return out;
}

/// Level combinations of an effect's CLASS variables, the first varying
/// slowest (SAS 9.4 batched run: g*h -> p u, p v, q u, ...).
const Combo = struct {
    ix: [8]usize = .{0} ** 8,
    len: [8]usize = .{0} ** 8,
    n: usize,
    fn init(s: *const Spec, e: Effect, lv: []const []Value) Combo {
        var c: Combo = .{ .n = e.cls.len };
        for (e.cls, 0..) |v, q| c.len[q] = lv[classPos(s, v).?].len;
        return c;
    }
    fn next(c: *Combo) bool {
        var q = c.n;
        while (q > 0) {
            q -= 1;
            c.ix[q] += 1;
            if (c.ix[q] < c.len[q]) return true;
            c.ix[q] = 0;
        }
        return false;
    }
};

pub const Iter = struct { f: f64, change: ?f64, max_grad: f64 };
pub const Stop = enum { gconv, absgconv };

pub const Result = struct {
    beta: []f64,
    cov: []f64,
    history: []Iter,
    stop: Stop,
    ll: f64,
};

fn cholSolve(a: A, h: []const f64, p: usize, b: []const f64) !?[]f64 {
    const l = try a.dupe(f64, h);
    for (0..p) |j| {
        var d = l[j * p + j];
        for (0..j) |k| d -= l[j * p + k] * l[j * p + k];
        if (!(d > 0)) return null;
        d = @sqrt(d);
        l[j * p + j] = d;
        for (j + 1..p) |i| {
            var v = l[i * p + j];
            for (0..j) |k| v -= l[i * p + k] * l[j * p + k];
            l[i * p + j] = v / d;
        }
    }
    const x = try a.dupe(f64, b);
    for (0..p) |i| {
        var v = x[i];
        for (0..i) |k| v -= l[i * p + k] * x[k];
        x[i] = v / l[i * p + i];
    }
    var i = p;
    while (i > 0) {
        i -= 1;
        var v = x[i];
        for (i + 1..p) |k| v -= l[k * p + i] * x[k];
        x[i] = v / l[i * p + i];
    }
    return x;
}

fn objective(x: []const f64, y: []const f64, m: []const f64, b: []const f64, norm: f64, off: ?[]const f64) f64 {
    const p = b.len;
    var s: f64 = 0;
    for (y, 0..) |v, i| {
        var eta: f64 = if (off) |o| o[i] else 0;
        for (0..p) |j| eta += x[i * p + j] * b[j];
        // -log P(observed): softplus(-eta) for an event, softplus(eta) otherwise.
        const z = if (v == 1) -eta else eta;
        s += m[i] * (@max(0, z) + std.math.log1p(@exp(-@abs(z))));
    }
    return s / norm;
}

/// Binary logit fit on a full-rank design x (n*p), event indicator y,
/// multiplicity m = freq*weight, normalized by norm = sum(freq).
pub fn fit(a: A, x: []const f64, y: []const f64, m: []const f64, n: usize, p: usize, norm: f64) !?Result {
    return fitOffset(a, x, y, m, n, p, norm, null);
}

/// MODEL OFFSET= (p.4746): the offset enters every linear predictor and is
/// subtracted from the iteration-0 working response (SAS 9.4 batched run,
/// y = x2 / offset=x8: same iteration history).
pub fn fitOffset(a: A, x: []const f64, y: []const f64, m: []const f64, n: usize, p: usize, norm: f64, off: ?[]const f64) !?Result {
    // Iteration 0: weighted least squares of the IRLS working response at
    // mu0 = 5/6 for events, 1/6 otherwise.
    const xtx = try a.alloc(f64, p * p);
    const xtz = try a.alloc(f64, p);
    @memset(xtx, 0);
    @memset(xtz, 0);
    const mu_event: f64 = 5.0 / 6.0;
    const w0 = mu_event * (1 - mu_event);
    const eta0 = @log(mu_event / (1 - mu_event));
    for (0..n) |i| {
        const z0 = if (y[i] == 1) eta0 + (1 - mu_event) / w0 else -eta0 - (1 - mu_event) / w0;
        const z = if (off) |o| z0 - o[i] else z0;
        const w = m[i] * w0;
        for (0..p) |j| {
            xtz[j] += w * x[i * p + j] * z;
            for (0..p) |k| xtx[j * p + k] += w * x[i * p + j] * x[i * p + k];
        }
    }
    var b = (try cholSolve(a, xtx, p, xtz)) orelse return null;
    var history: std.ArrayList(Iter) = .empty;
    const g = try a.alloc(f64, p);
    const h = try a.alloc(f64, p * p);
    var prev_f: ?f64 = null;
    var prev_dec: ?f64 = null;
    var iter: usize = 0;
    while (iter <= 50) : (iter += 1) {
        @memset(g, 0);
        @memset(h, 0);
        for (0..n) |i| {
            var eta: f64 = if (off) |o| o[i] else 0;
            for (0..p) |j| eta += x[i * p + j] * b[j];
            const mu = lf.probability(eta);
            const r = m[i] * (mu - y[i]) / norm;
            const w = m[i] * mu * (1 - mu) / norm;
            for (0..p) |j| {
                g[j] += r * x[i * p + j];
                for (0..p) |k| h[j * p + k] += w * x[i * p + j] * x[i * p + k];
            }
        }
        const f = objective(x, y, m, b, norm, off);
        var mg: f64 = 0;
        for (g) |v| mg = @max(mg, @abs(v));
        if (prev_f) |pf| if (!(f <= pf)) return null; // a full step that does not improve needs ridging: gap
        try history.append(a, .{ .f = f, .change = if (prev_f) |pf| pf - f else null, .max_grad = mg });
        var stop: ?Stop = null;
        if (prev_dec) |dec| if (dec / @abs(f) <= 1e-8) {
            stop = .gconv;
        };
        if (stop == null and mg <= 1e-7) stop = .absgconv;
        const d = (try cholSolve(a, h, p, g)) orelse return null;
        if (stop) |st| {
            // Covariance: inverse of the unnormalized information.
            const cov = try a.alloc(f64, p * p);
            const e = try a.alloc(f64, p);
            for (0..p) |c| {
                @memset(e, 0);
                e[c] = 1;
                const col = (try cholSolve(a, h, p, e)) orelse return null;
                for (0..p) |r| cov[r * p + c] = col[r] / norm;
            }
            return .{ .beta = b, .cov = cov, .history = history.items, .stop = st, .ll = -f * norm };
        }
        var dec: f64 = 0;
        for (g, d) |gv, dv| dec += gv * dv;
        prev_dec = dec;
        prev_f = f;
        const nb = try a.alloc(f64, p);
        for (0..p) |j| nb[j] = b[j] - d[j];
        b = nb;
    }
    return null;
}

fn pad(a: A, out: *Out, n: usize) !void {
    try out.appendNTimes(a, ' ', n);
}
fn title(a: A, out: *Out, text: []const u8, width: usize) !void {
    try pad(a, out, (width -| text.len) / 2);
    try out.appendSlice(a, text);
    try out.append(a, '\n');
}
fn right(a: A, out: *Out, text: []const u8, width: usize) !void {
    try pad(a, out, width -| text.len);
    try out.appendSlice(a, text);
}
fn left(a: A, out: *Out, text: []const u8, width: usize) !void {
    try out.appendSlice(a, text);
    try pad(a, out, width -| text.len);
}

const Pair = struct { label: []const u8, value: []const u8 };

/// Label/value table with left-aligned values padded to the widest value.
fn infoTable(a: A, out: *Out, name: ?[]const u8, rows: []const Pair) !void {
    var lw: usize = 0;
    var vw: usize = 0;
    for (rows) |r| {
        lw = @max(lw, r.label.len);
        vw = @max(vw, r.value.len);
    }
    if (name) |n| {
        try title(a, out, n, lw + 4 + vw);
        try out.append(a, '\n');
    }
    for (rows) |r| {
        try left(a, out, r.label, lw + 4);
        try left(a, out, r.value, vw);
        try out.append(a, '\n');
    }
}

/// Label/value table with values right-aligned so each line is `width` long.
fn countTable(a: A, out: *Out, name: ?[]const u8, rows: []const Pair, width: usize) !void {
    if (name) |n| {
        try title(a, out, n, width);
        try out.append(a, '\n');
    }
    for (rows) |r| {
        try out.appendSlice(a, r.label);
        try right(a, out, r.value, width - r.label.len);
        try out.append(a, '\n');
    }
}

fn fixed(a: A, x: f64, d: usize) ![]const u8 {
    return std.fmt.allocPrint(a, "{d:.[1]}", .{ x, d });
}

/// Estimates and standard errors (SAS 15.4 reference listings): at least 4
/// decimals and 4 significant digits within 8 characters; BEST8. when fewer
/// than two significant digits would remain.
fn estimate(cx: proc.ProcCtx, x: f64) ![]const u8 {
    return (try estimateText(cx.arena, x)) orelse gap(cx, 0, "the display of an estimate or standard error of 100000 or more is not verified", .{});
}

/// null: a display rule that is not verified (the caller's gap).
pub fn estimateText(a: A, x: f64) !?[]const u8 {
    if (x == 0) return "0";
    const ax = @abs(x);
    // SAS 9.4 batched run (STAT-HPLOGISTIC-001 close-out): 2 decimals from
    // 100 to below 10000 (-280.39, 1625.62), none from 10000 (-33189).
    if (ax >= 100000) return null;
    if (ax >= 10000) return try fixed(a, x, 0);
    if (ax >= 100) return try fixed(a, x, 2);
    const mag: i64 = @intFromFloat(@floor(std.math.log10(ax)));
    var d: usize = @intCast(@max(4, 3 - mag));
    var s = try fixed(a, x, d);
    while (s.len > 8 and d > 0) {
        d -= 1;
        s = try fixed(a, x, d);
    }
    // Significant digits shown: d - (number of leading zero decimals).
    const lead: i64 = if (mag < 0) -mag - 1 else 0;
    if (@as(i64, @intCast(d)) - lead < 2) return std.mem.trim(u8, try format.bestNumW(a, x, 8), " ");
    return s;
}

/// Fit statistics: 4 decimals below 100, 2 below 10000, none from 10000
/// (reference listings; SAS 9.4 batched run: 2300.93, 137390, 1373904,
/// 13805590); nine integer digits or more are not verified.
fn fitStat(cx: proc.ProcCtx, x: f64) ![]const u8 {
    return (try fitStatText(cx.arena, x)) orelse gap(cx, 0, "the display of a fit statistic of 100000000 or more is not verified", .{});
}

pub fn fitStatText(a: A, x: f64) !?[]const u8 {
    const ax = @abs(x);
    if (ax < 100) return try fixed(a, x, 4);
    if (ax < 10000) return try fixed(a, x, 2);
    if (ax < 100000000) return try fixed(a, x, 0);
    return null;
}

/// Chi-squares: 4 decimals within 10 characters (SAS 9.4 batched run:
/// 25682.9182, 256829.182, 2501743.31); eight integer digits are not verified.
fn chiSq(cx: proc.ProcCtx, x: f64) ![]const u8 {
    return (try chiSqText(cx.arena, x)) orelse gap(cx, 0, "the display of a chi-square of 10000000 or more is not verified", .{});
}

pub fn chiSqText(a: A, x: f64) !?[]const u8 {
    if (x >= 10000000) return null;
    var d: usize = 4;
    var s = try fixed(a, x, d);
    while (s.len > 10) {
        d -= 1;
        s = try fixed(a, x, d);
    }
    return s;
}

/// t values: 2 decimals within 7 characters (SAS 9.4 batched run: 1175.99,
/// -1581.4); five integer digits are not verified.
fn tValue(cx: proc.ProcCtx, t: f64) ![]const u8 {
    return (try tValueText(cx.arena, t)) orelse gap(cx, 0, "the display of a t value of 10000 or more in magnitude is not verified", .{});
}

pub fn tValueText(a: A, t: f64) !?[]const u8 {
    if (@abs(t) >= 10000) return null;
    const s = try fixed(a, t, 2);
    return if (s.len > 7) try fixed(a, t, 1) else s;
}

/// BEST8. as the SAS 15.4 reference listings show it below 1: fixed notation
/// (trailing zeros dropped) while it keeps two significant digits, otherwise
/// E notation. ponytail: the shared bestNumW picks E notation for values such
/// as 0.00051 (reported to the coordinator; Base format code is not changed).
fn best8(a: A, x: f64) ![]const u8 {
    const ax = @abs(x);
    if (x == 0 or ax >= 1 or x < 0) return std.mem.trim(u8, try format.bestNumW(a, x, 8), " ");
    const mag: i64 = @intFromFloat(@floor(std.math.log10(ax)));
    if (6 - (-mag - 1) >= 2) {
        const s = try fixed(a, x, 6);
        if (std.mem.indexOfScalar(u8, s, '.') != null) return std.mem.trimEnd(u8, std.mem.trimEnd(u8, s, "0"), ".");
        return s;
    }
    return std.mem.trim(u8, try format.bestNumW(a, x, 8), " ");
}

fn pvalue(a: A, p: f64) ![]const u8 {
    if (p < 0.0001) return "<.0001";
    return fixed(a, p, 4);
}

const Group = struct {
    read: usize,
    used: []usize,
    freq_read: f64,
    freq_used: f64,
};

pub fn run(cx: proc.ProcCtx, out: *Out, t: []const lex.Token) diag.Error!void {
    const a = cx.arena;
    const s = try parse(cx, t);
    const slices = try by.checkedSlices(a, s.ds, s.by_cols, s.by_desc, s.notsorted, cx.diags);
    const cols = s.ds.columns.items;
    if (s.ds.rows.items.len == 0) {
        // SAS 9.4 batched runs: the two HP tables, then the error (rc 1);
        // with a BY statement the two tables and no error (rc 0); NOPRINT
        // prints nothing and keeps the error.
        try cx.diags.note(0, "The HPLOGISTIC procedure is executing in single-machine mode.", .{});
        if (!s.noprint) try opening(cx, out, s);
        if (s.by_cols.len == 0) try cx.diags.recoverableErr(0, "Invalid or missing data.", .{});
        return;
    }

    // Validate and fit every group before any listing text.
    const Fitted = struct {
        g: Group,
        resp: []Value,
        event_ix: usize,
        /// Levels of each CLASS variable (s.classes order); the response's
        /// entry is unused (it is not listed, SAS 9.4 batched run).
        cls_levels: [][]Value,
        cls_ref: []?usize,
        col_sd: []f64,
        resp_freq: [2]f64,
        class_levels: [][]Value,
        names: [][]const u8,
        aliased: []bool,
        beta: []f64,
        se: []f64,
        res: Result,
        columns: usize,
        max_cols: usize,
        rank: usize,
        null_ll: f64,
    };
    // null: a group with no usable observation (SAS 9.4 batched run: no
    // page for it, "ERROR: Invalid or missing data.", later groups go on).
    const fits = try a.alloc(?Fitted, slices.len);
    var truncated = false;
    for (slices, fits) |slice, *ft| {
        // UPCASE (p.4740): character CLASS values are uppercased before
        // levelizing (SAS 9.4 batched run: 'p'/'P' one level 'P').
        const labeled = try labelRows(a, s, slice.rows);
        const rows = if (s.upcase) try upcaseRows(a, s, labeled) else labeled;
        var used: std.ArrayList(usize) = .empty;
        var freq_read: f64 = 0;
        var freq_used: f64 = 0;
        for (rows, 0..) |row, r| {
            var ok = !isMissing(row[s.response]);
            for (s.effects) |e| {
                for (e.conts) |c| if (isMissing(row[c])) {
                    ok = false;
                };
                for (e.cls) |c| if (isMissing(row[c])) {
                    ok = false;
                };
            }
            for (s.classes) |k| if (isMissing(row[k])) {
                ok = false;
            };
            if (s.offset) |oc| if (isMissing(row[oc])) {
                ok = false;
            };
            if (s.freq) |fc| {
                const fv = row[fc].num;
                // SAS 9.4 batched run: a missing FREQ value or one below 1
                // (0.5 included, without the truncation NOTE) leaves the row
                // read but unused and out of both frequency sums.
                if (std.math.isNan(fv) or fv < 1) {
                    ok = false;
                } else {
                    if (fv != @floor(fv)) truncated = true;
                    freq_read += @floor(fv);
                }
            }
            if (s.weight) |wc| {
                const wv = row[wc].num;
                if (std.math.isNan(wv) or !(wv > 0)) ok = false;
            }
            if (ok) {
                try used.append(a, r);
                if (s.freq) |fc| freq_used += @floor(row[fc].num);
            }
        }
        if (s.freq == null) {
            freq_read = @floatFromInt(slice.rows.len);
            freq_used = @floatFromInt(used.items.len);
        }
        if (used.items.len == 0) {
            ft.* = null;
            continue;
        }
        const resp = (try responseLevels(a, s, rows, slice.rows, used.items)) orelse return gap(cx, 0, "ORDER=FREQ with tied response frequencies is not verified", .{});
        if (resp.len == 1) return gap(cx, 0, "a response with a single level is not verified", .{});
        if (resp.len > 2) return gap(cx, 0, "a response with more than two levels (multinomial models) is not implemented", .{});
        // Binary event (pp.4742-4744): EVENT= FIRST (default) | LAST | value;
        // REF= names the other category.
        const event_ix: usize = blk: {
            const pick = s.ref orelse s.event;
            const ix: usize = switch (pick) {
                .first => 0,
                .last => 1,
                .value => |v| for (resp, 0..) |l, k| {
                    if (std.mem.eql(u8, try levelText(a, l), v)) break k;
                } else {
                    // SAS 9.4 batched run: the two HP tables, then this error
                    // (rc 1); the match is case-sensitive ('YES' vs 'yes').
                    if (s.by_cols.len > 0) return gap(cx, 0, "an EVENT= or REF= value that matches no level of a BY group is not verified", .{});
                    try cx.diags.note(0, "The HPLOGISTIC procedure is executing in single-machine mode.", .{});
                    if (!s.noprint) try opening(cx, out, s);
                    try cx.diags.recoverableErr(0, "The chosen event or reference level '{s}' for variable {s} is not valid.", .{ v, cols[s.response].name });
                    return;
                },
            };
            break :blk if (s.ref != null) 1 - ix else ix;
        };
        const class_levels = try a.alloc([]Value, s.classes.len);
        // Coded levels: the design columns of each CLASS variable (all levels
        // under GLM; all but the reference level under PARAM=REFERENCE).
        const cls_levels = try a.alloc([]Value, s.classes.len);
        const cls_ref = try a.alloc(?usize, s.classes.len);
        for (s.classes, s.class_opts, class_levels, cls_levels, cls_ref) |k, op, *lv, *coded, *rf| {
            rf.* = null;
            if (k == s.response) {
                lv.* = &.{};
                coded.* = &.{};
                continue;
            }
            const order = op.order orelse s.class_order;
            // SAS 9.4 batched run: CLASS ORDER=FREQ counts the FREQ values.
            var lvs = (try orderedLevels(a, s, k, order, op.desc or s.class_desc, rows, slice.rows, used.items)) orelse return gap(cx, 0, "a CLASS ORDER=FREQ option with tied level frequencies is not verified", .{});
            if (s.truncate) for (lvs) |l| if ((try levelText(a, l)).len > 16) return gap(cx, 0, "TRUNCATE with a CLASS level longer than 16 characters is not verified", .{});
            // SAS 9.4 batched run: a global REF= under explicit PARAM=GLM
            // moves that level last, like a per-variable REF=.
            const pick: ?Pick = if (s.param == .reference) (op.ref orelse s.class_ref orelse .last) else op.ref orelse s.class_ref;
            var ri: ?usize = null;
            if (pick) |pk| ri = switch (pk) {
                .first => 0,
                .last => lvs.len - 1,
                .value => |v| for (lvs, 0..) |l, q| {
                    if (std.mem.eql(u8, try levelText(a, l), v)) break q;
                } else {
                    // SAS 9.4 batched run: the two HP tables, then this error
                    // (rc 1), as for an EVENT= value matching no level.
                    if (s.by_cols.len > 0) return gap(cx, 0, "a CLASS REF= value that matches no level of a BY group is not verified", .{});
                    if (s.ref_note) try cx.diags.note(0, "Because of the presence of one or more REF= variable options in the CLASS statement, a reference parameterization is assumed.", .{});
                    try cx.diags.note(0, "The HPLOGISTIC procedure is executing in single-machine mode.", .{});
                    if (!s.noprint) try opening(cx, out, s);
                    try cx.diags.recoverableErr(0, "The chosen event or reference level '{s}' for variable {s} is not valid.", .{ v, cols[k].name });
                    return;
                },
            };
            if (ri) |r| {
                if (s.param == .glm) {
                    // SAS 9.4 batched run (REF=FIRST / PARAM=GLM): the
                    // reference level moves to the end of the GLM order.
                    const moved = try a.alloc(Value, lvs.len);
                    var q: usize = 0;
                    for (lvs, 0..) |l, z| if (z != r) {
                        moved[q] = l;
                        q += 1;
                    };
                    moved[q] = lvs[r];
                    lvs = moved;
                    coded.* = lvs;
                } else {
                    // SAS 9.4 batched run: a single-level CLASS variable
                    // under PARAM=REF is its own reference and adds no
                    // column (it still counts in Number of Effects).
                    rf.* = r;
                    const kept = try a.alloc(Value, lvs.len - 1);
                    var q: usize = 0;
                    for (lvs, 0..) |l, z| if (z != r) {
                        kept[q] = l;
                        q += 1;
                    };
                    coded.* = kept;
                }
            } else coded.* = lvs;
            lv.* = lvs;
        }
        const ic: usize = if (s.noint) 0 else 1;
        var columns: usize = ic;
        var max_cols: usize = 1;
        const eff_cols = try a.alloc(usize, s.effects.len);
        for (s.effects, eff_cols) |e, *ec| {
            var k: usize = 1;
            for (e.cls) |c| k *= cls_levels[classPos(&s, c).?].len;
            columns += k;
            ec.* = k;
        }
        // Design (GLM parameterization) and parameter names.
        const n = used.items.len;
        var xfull = try a.alloc(f64, n * columns);
        var pnames = try a.alloc([]const u8, columns);
        const multi = try a.alloc(bool, columns);
        @memset(multi, false);
        // Column of a CLASS-only interaction (its empty cells are dropped).
        const cell = try a.alloc(?usize, columns);
        @memset(cell, null);
        if (!s.noint) pnames[0] = "Intercept";
        {
            var c: usize = ic;
            for (s.effects, 0..) |e, ei| {
                if (eff_cols[ei] == 0) continue;
                var nm: Out = .empty;
                for (e.conts) |v| {
                    if (nm.items.len > 0) try nm.append(a, '*');
                    try nm.appendSlice(a, cols[v].name);
                }
                if (e.nest) try nm.append(a, '(');
                for (e.cls, 0..) |v, q| {
                    if (nm.items.len > 0 and !(e.nest and q == 0)) try nm.append(a, '*');
                    try nm.appendSlice(a, cols[v].name);
                }
                if (e.nest) try nm.append(a, ')');
                var combo = Combo.init(&s, e, cls_levels);
                while (true) {
                    var full: Out = .empty;
                    try full.appendSlice(a, nm.items);
                    for (e.cls, 0..) |v, q| {
                        try full.append(a, ' ');
                        try full.appendSlice(a, try levelText(a, cls_levels[classPos(&s, v).?][combo.ix[q]]));
                    }
                    pnames[c] = full.items;
                    multi[c] = e.cls.len > 1;
                    if (e.cls.len > 1 and e.conts.len == 0) cell[c] = ei;
                    c += 1;
                    if (!combo.next()) break;
                }
            }
        }
        const y = try a.alloc(f64, n);
        const m = try a.alloc(f64, n);
        var resp_freq = [2]f64{ 0, 0 };
        for (used.items, 0..) |r, i| {
            const row = rows[r];
            const xi = xfull[i * columns ..][0..columns];
            if (!s.noint) xi[0] = 1;
            var c: usize = ic;
            for (s.effects, eff_cols) |e, ec| {
                if (ec == 0) continue;
                var prod: f64 = 1;
                for (e.conts) |v| prod *= row[v].num;
                var combo = Combo.init(&s, e, cls_levels);
                while (true) {
                    var hit = true;
                    for (e.cls, 0..) |v, q| {
                        if (!sameValue(row[v], cls_levels[classPos(&s, v).?][combo.ix[q]])) hit = false;
                    }
                    xi[c] = if (hit) prod else 0;
                    c += 1;
                    if (!combo.next()) break;
                }
            }
            const event = sameValue(row[s.response], resp[event_ix]);
            y[i] = if (event) 1 else 0;
            const fq: f64 = if (s.freq) |fc| @floor(row[fc].num) else 1;
            const wt: f64 = if (s.weight) |wc| row[wc].num else 1;
            m[i] = fq * wt;
            resp_freq[if (sameValue(row[s.response], resp[0])) 0 else 1] += fq;
        }
        // Aliasing: sweep X'MX in column order (GLM parameterization).
        var xtx = try a.alloc(f64, columns * columns);
        @memset(xtx, 0);
        for (0..n) |i| for (0..columns) |j| for (0..columns) |k| {
            xtx[j * columns + k] += m[i] * xfull[i * columns + j] * xfull[i * columns + k];
        };
        var orig = try a.alloc(f64, columns);
        for (0..columns) |j| orig[j] = xtx[j * columns + j];
        // SAS 9.4 batched run (g*h with the cell p u deleted): an empty cell
        // of a CLASS-only interaction gets no column at all (Columns in X and
        // Max Effect Columns count only the nonempty cells). An all-zero
        // column of an interaction with a continuous variable has no run.
        for (0..columns) |j| if (multi[j] and orig[j] == 0 and cell[j] == null) return gap(cx, 0, "an interaction of CLASS and continuous variables with an empty cell is not verified", .{});
        var drop: usize = 0;
        for (0..columns) |j| if (cell[j] != null and orig[j] == 0) {
            drop += 1;
            eff_cols[cell[j].?] -= 1;
        };
        if (drop > 0) {
            const nc = columns - drop;
            const keep = try a.alloc(usize, nc);
            var q: usize = 0;
            for (0..columns) |j| if (!(cell[j] != null and orig[j] == 0)) {
                keep[q] = j;
                q += 1;
            };
            const xk = try a.alloc(f64, n * nc);
            for (0..n) |i| for (keep, 0..) |j, k| {
                xk[i * nc + k] = xfull[i * columns + j];
            };
            const xtk = try a.alloc(f64, nc * nc);
            for (keep, 0..) |j, r| for (keep, 0..) |k, c2| {
                xtk[r * nc + c2] = xtx[j * columns + k];
            };
            const pk = try a.alloc([]const u8, nc);
            const ok2 = try a.alloc(f64, nc);
            for (keep, 0..) |j, k| {
                pk[k] = pnames[j];
                ok2[k] = orig[j];
            }
            xfull = xk;
            xtx = xtk;
            pnames = pk;
            orig = ok2;
            columns = nc;
        }
        for (eff_cols) |k| max_cols = @max(max_cols, k);
        // SAS 9.4 batched run: a covariate of magnitude ~1E-5 (weighted mean
        // square ~5E-9) takes a different, non-scale-invariant Newton path
        // (ridging) that opensas does not reproduce; mean squares of 6E-6
        // and more match. Below 1E-6 is a visible gap.
        var msum: f64 = 0;
        for (m) |mv| msum += mv;
        for (ic..columns) |j| if (orig[j] > 0 and orig[j] / msum < 1e-6) return gap(cx, 0, "a covariate with a weighted mean square below 1E-6 (an ill-scaled Newton path) is not verified", .{});
        const aliased = try a.alloc(bool, columns);
        @memset(aliased, false);
        for (0..columns) |k| {
            const piv = xtx[k * columns + k];
            if (!(piv > 1e-12 * @max(orig[k], 1e-300))) {
                aliased[k] = true;
                continue;
            }
            for (0..columns) |i| if (i != k) {
                const f = xtx[i * columns + k] / piv;
                for (0..columns) |j| xtx[i * columns + j] -= f * xtx[k * columns + j];
            };
        }
        var rank: usize = 0;
        for (aliased) |al| {
            if (!al) rank += 1;
        }
        const xr = try a.alloc(f64, n * rank);
        for (0..n) |i| {
            var c: usize = 0;
            for (0..columns) |j| if (!aliased[j]) {
                xr[i * rank + c] = xfull[i * columns + j];
                c += 1;
            };
        }
        const off: ?[]f64 = if (s.offset) |oc| blk: {
            const o = try a.alloc(f64, n);
            for (used.items, o) |r, *ov| ov.* = rows[r][oc].num;
            break :blk o;
        } else null;
        const res = (try fitOffset(a, xr, y, m, n, rank, freq_used, off)) orelse return gap(cx, 0, "the optimization needs ridging, line search or more than 50 iterations, which is not verified", .{});
        // STB (p.4747): sample standard deviation of each design column.
        // SAS 9.4 batched run: FREQ expands the sample (weights f, divisor
        // sum(f) - 1); WEIGHT gives a weighted mean and sum of squares with
        // divisor n - 1 (both reproduce the SAS standardized estimates).
        const col_sd = try a.alloc(f64, columns);
        for (0..columns) |j| {
            var sum: f64 = 0;
            var tw: f64 = 0;
            for (used.items, 0..) |r, i| {
                const wv: f64 = if (s.freq) |fc| @floor(rows[r][fc].num) else if (s.weight) |wc| rows[r][wc].num else 1;
                sum += wv * xfull[i * columns + j];
                tw += wv;
            }
            const mean = sum / tw;
            var ss: f64 = 0;
            for (used.items, 0..) |r, i| {
                const wv: f64 = if (s.freq) |fc| @floor(rows[r][fc].num) else if (s.weight) |wc| rows[r][wc].num else 1;
                ss += wv * (xfull[i * columns + j] - mean) * (xfull[i * columns + j] - mean);
            }
            const den: f64 = if (s.freq != null) tw - 1 else @floatFromInt(n - 1);
            col_sd[j] = @sqrt(ss / den);
        }
        const beta = try a.alloc(f64, columns);
        const se = try a.alloc(f64, columns);
        {
            var c: usize = 0;
            for (0..columns) |j| {
                if (aliased[j]) {
                    beta[j] = 0;
                    se[j] = std.math.nan(f64);
                } else {
                    se[j] = @sqrt(res.cov[c * rank + c]);
                    // A true zero estimate (balanced cells; SAS prints
                    // residue such as -107E-18) prints as 0 (user decision
                    // 2026-11-29: exact zeros accepted).
                    beta[j] = if (@abs(res.beta[c]) < 1e-12 * se[j]) 0 else res.beta[c];
                    c += 1;
                }
            }
        }
        var tm: f64 = 0;
        var te: f64 = 0;
        for (y, m) |yv, mv| {
            tm += mv;
            te += mv * yv;
        }
        const pe = te / tm;
        const null_ll = if (off) |o| if (s.noint) blk: {
            // NOINT: the null model is beta = 0, eta = offset.
            const zero = [_]f64{};
            break :blk -objective(&.{}, y, m, &zero, 1, o);
        } else blk: {
            // Null model with the offset: intercept-only fit.
            const ones = try a.alloc(f64, n);
            @memset(ones, 1);
            const nr = (try fitOffset(a, ones, y, m, n, 1, freq_used, o)) orelse return gap(cx, 0, "the optimization needs ridging, line search or more than 50 iterations, which is not verified", .{});
            break :blk nr.ll;
        } else if (s.noint) tm * @log(0.5) else te * @log(pe) + (tm - te) * std.math.log1p(-pe);
        ft.* = .{
            .g = .{ .read = slice.rows.len, .used = used.items, .freq_read = freq_read, .freq_used = freq_used },
            .resp = resp,
            .event_ix = event_ix,
            .cls_levels = cls_levels,
            .cls_ref = cls_ref,
            .col_sd = col_sd,
            .resp_freq = resp_freq,
            .class_levels = class_levels,
            .names = pnames,
            .aliased = aliased,
            .beta = beta,
            .se = se,
            .res = res,
            .columns = columns,
            .max_cols = max_cols,
            .rank = rank,
            .null_ll = null_ll,
        };
    }
    if (s.ref_note) try cx.diags.note(0, "Because of the presence of one or more REF= variable options in the CLASS statement, a reference parameterization is assumed.", .{});
    try cx.diags.note(0, "The HPLOGISTIC procedure is executing in single-machine mode.", .{});
    if (truncated) try cx.diags.note(0, "At least one frequency has been truncated because of a non-integer value.", .{});

    // Render everything into a scratch buffer first so a display gap leaves
    // no partial listing.
    var body: Out = .empty;
    const o = &body;
    try opening(cx, o, s);
    for (slices, fits) |slice, maybe_ft| {
        const ft = maybe_ft orelse {
            try cx.diags.recoverableErr(0, "Invalid or missing data.", .{});
            continue;
        };
        if (s.by_cols.len > 0) {
            try pageStart(cx, o);
            try o.append(a, '\n');
            var line: Out = .empty;
            try by.appendLine(a, &line, s.ds, slice.rep.?, s.by_cols);
            if (line.items.len > 0) try o.appendSlice(a, std.mem.trim(u8, line.items, " \n"));
            try o.appendSlice(a, "\n\nThe HPLOGISTIC Procedure\n\n");
        } else try o.appendSlice(a, "\n\n");
        var mi: std.ArrayList(Pair) = .empty;
        try mi.append(a, .{ .label = "Data Source", .value = s.data_name });
        try mi.append(a, .{ .label = "Response Variable", .value = cols[s.response].name });
        if (s.weight) |wc| try mi.append(a, .{ .label = "Weight Variable", .value = cols[wc].name });
        if (s.freq) |fc| try mi.append(a, .{ .label = "Frequency Variable", .value = cols[fc].name });
        // SAS 9.4 batched run: the Offset Variable row follows the Weight
        // and Frequency rows.
        if (s.offset) |oc| try mi.append(a, .{ .label = "Offset Variable", .value = cols[oc].name });
        // SAS 9.4 batched run: a response listed in CLASS is neither
        // levelized in Class Level Information nor counted for the
        // Class Parameterization row.
        var n_disp: usize = 0;
        for (s.classes) |k| {
            if (k != s.response) n_disp += 1;
        }
        if (n_disp > 0) try mi.append(a, .{ .label = "Class Parameterization", .value = if (s.param == .glm) "GLM" else "Reference" });
        try mi.append(a, .{ .label = "Distribution", .value = "Binary" });
        try mi.append(a, .{ .label = "Link Function", .value = "Logit" });
        try mi.append(a, .{ .label = "Optimization Technique", .value = "Newton-Raphson with Ridging" });
        try infoTable(a, o, "Model Information", mi.items);

        if (n_disp > 0) {
            var cw: usize = 5;
            var vw: usize = 6;
            const texts = try a.alloc([]const u8, s.classes.len);
            const ref_param = s.param == .reference;
            // The Reference Value column is max(9, longest reference level)
            // wide (SAS 9.4 batched run: 'alphabetical' -> 12, the title
            // centered over the wider table).
            var refw: usize = 9;
            for (s.classes, ft.class_levels, ft.cls_ref) |k, lv, rf| {
                if (k == s.response) continue;
                if (ref_param) refw = @max(refw, (try levelText(a, lv[rf.?])).len);
            }
            for (s.classes, texts, ft.class_levels) |k, *tx, lv| {
                if (k == s.response) continue;
                cw = @max(cw, cols[k].name.len);
                var buf: Out = .empty;
                for (lv) |l| {
                    try buf.appendSlice(a, try levelText(a, l));
                    try buf.append(a, ' ');
                }
                tx.* = buf.items;
                vw = @max(vw, buf.items.len);
            }
            try o.appendSlice(a, "\n\n");
            const rw: usize = if (ref_param) refw + 4 else 0;
            try title(a, o, "Class Level Information", cw + 4 + 6 + 4 + rw + vw);
            try o.appendSlice(a, " \n");
            if (ref_param) {
                try pad(a, o, cw + 4 + 10);
                try o.appendSlice(a, "Reference\n");
            }
            try left(a, o, "Class", cw + 4);
            try o.appendSlice(a, "Levels    ");
            if (ref_param) try left(a, o, "Value", refw + 4);
            try o.appendSlice(a, "Values");
            try o.appendSlice(a, "\n\n");
            for (s.classes, texts, ft.class_levels, ft.cls_ref) |k, tx, lv, rf| {
                if (k == s.response) continue;
                try left(a, o, cols[k].name, cw);
                try right(a, o, try std.fmt.allocPrint(a, "{d}", .{lv.len}), 10);
                try pad(a, o, 4);
                if (ref_param) {
                    try left(a, o, try levelText(a, lv[rf.?]), refw);
                    try pad(a, o, 4);
                }
                try left(a, o, tx, vw);
                try o.append(a, '\n');
            }
        }
        {
            var rows: std.ArrayList(Pair) = .empty;
            try rows.append(a, .{ .label = "Number of Observations Read", .value = try std.fmt.allocPrint(a, "{d}", .{ft.g.read}) });
            try rows.append(a, .{ .label = "Number of Observations Used", .value = try std.fmt.allocPrint(a, "{d}", .{ft.g.used.len}) });
            if (s.freq != null) {
                try rows.append(a, .{ .label = "Sum of Frequencies Read", .value = try std.fmt.allocPrint(a, "{d}", .{ft.g.freq_read}) });
                try rows.append(a, .{ .label = "Sum of Frequencies Used", .value = try std.fmt.allocPrint(a, "{d}", .{ft.g.freq_used}) });
            }
            try o.appendSlice(a, "\n\n");
            try countTable(a, o, null, rows.items, 43);
        }
        const rname = cols[s.response].name;
        const lv0 = try levelText(a, ft.resp[0]);
        const lv1 = try levelText(a, ft.resp[1]);
        {
            const yw = @max(rname.len, @max(lv0.len, lv1.len));
            try o.appendSlice(a, "\n\n");
            try title(a, o, "Response Profile", 12 + 4 + yw + 4 + 9);
            try o.appendSlice(a, " \n     Ordered");
            try pad(a, o, 4 + yw + 4 + 9 - 5);
            try o.appendSlice(a, "Total\n       Value    ");
            // SAS 9.4 batched run: a character response is left-aligned.
            // SAS 9.4 batched run: a formatted numeric response too.
            const char_resp = cols[s.response].type != .num or explicitFormat(cols[s.response]) != null;
            if (char_resp) try left(a, o, rname, yw) else try right(a, o, rname, yw);
            try o.appendSlice(a, "    Frequency\n\n");
            for ([_][]const u8{ lv0, lv1 }, 0..) |lv, k| {
                try right(a, o, try std.fmt.allocPrint(a, "{d}", .{k + 1}), 12);
                try pad(a, o, 4);
                if (char_resp) try left(a, o, lv, yw) else try right(a, o, lv, yw);
                try right(a, o, try std.fmt.allocPrint(a, "{d}", .{ft.resp_freq[k]}), 13);
                try o.append(a, '\n');
            }
            try o.print(a, "\nYou are modeling the probability that {s}='{s}'.\n", .{ rname, if (ft.event_ix == 0) lv0 else lv1 });
        }
        if (!s.noitprint) {
            try o.appendSlice(a, "\n\n");
            try title(a, o, "Iteration History", 69);
            try o.appendSlice(a, " \n                               Objective                         Max\nIteration    Evaluations        Function          Change    Gradient\n\n");
            for (ft.res.history, 0..) |h, k| {
                try right(a, o, try std.fmt.allocPrint(a, "{d}", .{k}), 9);
                try right(a, o, if (k == 0) "4" else "2", 15);
                try right(a, o, std.mem.trim(u8, try format.bestNumW(a, h.f, 12), " "), 16);
                if (h.change) |c| {
                    try right(a, o, try fixed(a, c, 8), 16);
                } else try o.appendSlice(a, "       .        ");
                try right(a, o, try best8(a, h.max_grad), 12);
                try o.append(a, '\n');
            }
        }
        try o.appendSlice(a, switch (ft.res.stop) {
            .gconv => "\n         Convergence criterion (GCONV=1E-8) satisfied.          \n",
            .absgconv => "\n        Convergence criterion (ABSGCONV=1E-7) satisfied.        \n",
        });
        try o.appendSlice(a, "\n\n");
        try countTable(a, o, "Dimensions", &.{
            .{ .label = "Columns in X", .value = try std.fmt.allocPrint(a, "{d}", .{ft.columns}) },
            .{ .label = "Number of Effects", .value = try std.fmt.allocPrint(a, "{d}", .{s.effects.len + @intFromBool(!s.noint)}) },
            .{ .label = "Max Effect Columns", .value = try std.fmt.allocPrint(a, "{d}", .{ft.max_cols}) },
            .{ .label = "Rank of Cross-product Matrix", .value = try std.fmt.allocPrint(a, "{d}", .{ft.rank}) },
            .{ .label = "Parameters in Optimization", .value = try std.fmt.allocPrint(a, "{d}", .{ft.rank}) },
        }, 40);
        const m2ll = -2 * ft.res.ll;
        const k: f64 = @floatFromInt(ft.rank);
        const nn = ft.g.freq_used;
        try o.appendSlice(a, "\n\n");
        try countTable(a, o, "Fit Statistics", &.{
            .{ .label = "-2 Log Likelihood", .value = try fitStat(cx, m2ll) },
            .{ .label = "AIC (smaller is better)", .value = try fitStat(cx, m2ll + 2 * k) },
            .{ .label = "AICC (smaller is better)", .value = if (nn - k - 1 > 0) try fitStat(cx, m2ll + 2 * k * nn / (nn - k - 1)) else return gap(cx, 0, "AICC with no more observations than parameters plus one is not verified", .{}) },
            .{ .label = "BIC (smaller is better)", .value = try fitStat(cx, m2ll + k * @log(nn)) },
        }, 42);
        {
            const lr = 2 * (ft.res.ll - ft.null_ll);
            const df = if (s.noint) ft.rank else ft.rank - 1;
            try o.appendSlice(a, "\n\n");
            try title(a, o, "Testing Global Null Hypothesis: BETA=0", 55);
            try o.appendSlice(a, " \nTest                 Chi-Square       DF     Pr > ChiSq\n\nLikelihood Ratio");
            try right(a, o, try chiSq(cx, @max(lr, 0)), 15);
            try right(a, o, try std.fmt.allocPrint(a, "{d}", .{df}), 9);
            try right(a, o, try pvalue(a, lf.chiTail(@max(lr, 0), df)), 15);
            try o.append(a, '\n');
        }
        {
            var any_aliased = false;
            for (ft.aliased) |al| {
                if (al) any_aliased = true;
            }
            var nw: usize = 9;
            for (ft.names) |nm| nw = @max(nw, nm.len);
            // ponytail: SAS widens the Estimate column by one in its 11-, 12-
            // and 21-row tables with an aliased row, not in 7-, 8-, 9- or
            // 10-row ones (2026-11-29 batched run: 9 and 10 aliased rows stay
            // 8 wide, 11 aliased rows widen), nor in an 11-row table without
            // aliasing. A later run (g|h: 12 aliased rows, at most 6 columns
            // per effect) stays 8 wide: every widened table has an effect of
            // 10 or more columns (CLASS C with 10 levels). The true rule is
            // unknown; "aliased and an effect of >= 10 columns" reproduces all
            // SAS 9.4 reference tables seen so far.
            const ew: usize = if (any_aliased and ft.max_cols >= 10) 9 else 8;
            const width = nw + 4 + ew + 4 + 8 + 4 + 5 + 4 + 7 + 4 + 8 + @as(usize, if (s.cl) 25 else 0) + @as(usize, if (s.stb) 16 else 0);
            if (s.stb and s.freq != null and s.weight != null) return gap(cx, 0, "STB together with both FREQ and WEIGHT is not verified", .{});
            const resid_df = ft.g.freq_used - @as(f64, @floatFromInt(ft.rank));
            if (s.ddfm_residual and !(resid_df > 0)) return gap(cx, 0, "DDFM=RESIDUAL with no residual degrees of freedom is not verified", .{});
            const pct = (1 - s.alpha) * 100;
            if (s.cl and pct != @round(pct)) return gap(cx, 0, "a confidence level that is not a whole percentage is not verified", .{});
            const crit = if (s.ddfm_residual) ui.tQuantile(1 - s.alpha / 2, resid_df) else fns.distQuantile(.normal, 1 - s.alpha / 2, &.{}).?;
            const df_text = if (s.ddfm_residual) try std.fmt.allocPrint(a, "{d}", .{resid_df}) else "Infty";
            try o.appendSlice(a, "\n\n");
            try title(a, o, "Parameter Estimates", width);
            try o.appendSlice(a, " \n");
            try pad(a, o, nw + 4 + ew + 4);
            try o.appendSlice(a, "Standard");
            if (s.stb) {
                try pad(a, o, if (s.cl) 61 else 36);
                try o.appendSlice(a, "Standardized");
            }
            try o.append(a, '\n');
            try left(a, o, "Parameter", nw);
            try right(a, o, "Estimate", ew + 4);
            try o.appendSlice(a, "       Error       DF    t Value    Pr > |t|");
            if (s.cl) try o.print(a, "    {d}% Confidence Limits", .{@as(u64, @intFromFloat(pct))});
            if (s.stb) try o.appendSlice(a, "        Estimate");
            try o.appendSlice(a, "\n\n");
            for (ft.names, ft.beta, ft.se, ft.aliased, ft.col_sd, 0..) |nm, b, se, al, sd, col| {
                try left(a, o, nm, nw);
                if (al) {
                    try right(a, o, "0", ew + 4);
                    try o.appendSlice(a, "           .        .        .         .    ");
                    if (s.cl) try o.appendSlice(a, "           .            .");
                    if (s.stb) try o.appendSlice(a, "               .");
                    try o.append(a, '\n');
                    continue;
                }
                const tv = b / se;
                try right(a, o, try estimate(cx, b), ew + 4);
                try right(a, o, try estimate(cx, se), 12);
                try right(a, o, df_text, 9);
                try right(a, o, try tValue(cx, tv), 11);
                try right(a, o, try pvalue(a, if (s.ddfm_residual) ui.tProbability(tv, resid_df) else lf.chiTail(tv * tv, 1)), 12);
                if (s.cl) {
                    try right(a, o, try estimate(cx, b - crit * se), 12);
                    try right(a, o, try estimate(cx, b + crit * se), 13);
                }
                if (s.stb) {
                    // The intercept has no standardized estimate (blank).
                    if (!s.noint and col == 0) try pad(a, o, 16) else try right(a, o, try estimate(cx, b * sd / (std.math.pi / @sqrt(3.0))), 16);
                }
                try o.append(a, '\n');
            }
        }
        try cx.diags.note(0, "You are modeling the probability that {s}='{s}'.", .{ rname, if (ft.event_ix == 0) lv0 else lv1 });
        try cx.diags.note(0, "Convergence criterion ({s}) satisfied.", .{if (ft.res.stop == .gconv) "GCONV=1E-8" else "ABSGCONV=1E-7"});
    }
    if (cx.listing_titles) |titles| try titles.emitFootnotes(a, o);
    if (!s.noprint) try out.appendSlice(a, body.items);
}

/// The first page: procedure title, Performance and Data Access Information.
fn opening(cx: proc.ProcCtx, o: *Out, s: Spec) !void {
    const a = cx.arena;
    try pageStart(cx, o);
    try o.appendSlice(a, "\nThe HPLOGISTIC Procedure\n\n");
    // opensas computes on one thread (as PROC HPPRINCOMP, HPREG and
    // HPGENSELECT report); thread semantics belong to STAT-HP-002.
    try infoTable(a, o, "Performance Information", &.{
        .{ .label = "Execution Mode", .value = "Single-Machine" },
        .{ .label = "Number of Threads", .value = "1" },
    });
    const dw = @max(4, s.data_name.len);
    const width = dw + 4 + 6 + 4 + 5 + 4 + 9;
    try o.appendSlice(a, "\n\n");
    try title(a, o, "Data Access Information", width);
    try o.appendSlice(a, " \n");
    try left(a, o, "Data", dw + 4);
    try o.appendSlice(a, "Engine    Role     Path\n\n");
    try left(a, o, s.data_name, dw + 4);
    try o.appendSlice(a, "V9        Input    On Client\n");
}

/// A new listing page: SAS 15.4 reference runs separate pages by one blank
/// line, which the procedure-title line supplies when no TITLE is active.
fn pageStart(cx: proc.ProcCtx, out: *Out) !void {
    const titles = cx.listing_titles orelse return;
    for (titles.titles) |ln| if (ln != null) {
        try out.append(cx.arena, '\n');
        break;
    };
    try titles.emitTitles(cx.arena, out);
}

test "STAT-HPLOGISTIC-003 response order options and CLASS level combinations" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // Response column 0 in data order 1, 0, 1, 1 (counts: 1 -> 3, 0 -> 1).
    const r0 = [_]Value{.{ .num = 1 }};
    const r1 = [_]Value{.{ .num = 0 }};
    const rows = [_][]const Value{ &r0, &r1, &r0, &r0 };
    const used = [_]usize{ 0, 1, 2, 3 };
    var s: Spec = .{ .ds = undefined, .data_name = "" };
    const first = struct {
        fn f(v: []Value) f64 {
            return v[0].num;
        }
    }.f;
    try std.testing.expectEqual(@as(f64, 0), first((try responseLevels(a, s, &rows, &rows, &used)).?));
    s.resp_desc = true; // Table 61.4 order, then reversed
    try std.testing.expectEqual(@as(f64, 1), first((try responseLevels(a, s, &rows, &rows, &used)).?));
    s.resp_desc = false;
    s.resp_order = .data;
    try std.testing.expectEqual(@as(f64, 1), first((try responseLevels(a, s, &rows, &rows, &used)).?));
    s.resp_order = .freq;
    try std.testing.expectEqual(@as(f64, 1), first((try responseLevels(a, s, &rows, &rows, &used)).?));
    // A FREQ order with tied counts is a gap (null).
    const tied = [_][]const Value{ &r0, &r1 };
    try std.testing.expect((try responseLevels(a, s, &tied, &tied, &[_]usize{ 0, 1 })) == null);
    // g (3 levels) * h (2 levels): the first CLASS variable varies slowest.
    const lv_g = [_]Value{ .{ .str = "p" }, .{ .str = "q" }, .{ .str = "r" } };
    const lv_h = [_]Value{ .{ .str = "u" }, .{ .str = "v" } };
    var lvs = [_][]Value{ @constCast(&lv_g), @constCast(&lv_h) };
    s.classes = &.{ 5, 6 };
    var c = Combo.init(&s, .{ .conts = &.{}, .cls = &.{ 5, 6 } }, &lvs);
    var seen: [6][2]usize = undefined;
    var k: usize = 0;
    while (true) {
        seen[k] = .{ c.ix[0], c.ix[1] };
        k += 1;
        if (!c.next()) break;
    }
    try std.testing.expectEqual(@as(usize, 6), k);
    try std.testing.expectEqual([2]usize{ 0, 1 }, seen[1]);
    try std.testing.expectEqual([2]usize{ 1, 0 }, seen[2]);
}

test "STAT-HPLOGISTIC-003 CLASS ORDER= and DESCENDING level orders" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // Column 0 in data order q, r, p, q (SAS 9.4 batched run A04/A14 shape).
    const q = [_]Value{.{ .str = "q" }};
    const r = [_]Value{.{ .str = "r" }};
    const p = [_]Value{.{ .str = "p" }};
    const rows = [_][]const Value{ &q, &r, &p, &q };
    const used = [_]usize{ 0, 1, 2, 3 };
    const s: Spec = .{ .ds = undefined, .data_name = "" };
    const text = struct {
        fn f(al: A, v: []Value) ![]const u8 {
            var o: Out = .empty;
            for (v) |x| try o.appendSlice(al, x.str);
            return o.items;
        }
    }.f;
    try std.testing.expectEqualStrings("pqr", try text(a, (try orderedLevels(a, s, 0, .formatted, false, &rows, &rows, &used)).?));
    try std.testing.expectEqualStrings("rqp", try text(a, (try orderedLevels(a, s, 0, .formatted, true, &rows, &rows, &used)).?));
    try std.testing.expectEqualStrings("qrp", try text(a, (try orderedLevels(a, s, 0, .data, false, &rows, &rows, &used)).?));
    try std.testing.expectEqualStrings("prq", try text(a, (try orderedLevels(a, s, 0, .data, true, &rows, &rows, &used)).?));
    // FREQ: q (2) first; r/p tie -> null (gap); FREQDATA breaks it by data order.
    try std.testing.expect((try orderedLevels(a, s, 0, .freq, false, &rows, &rows, &used)) == null);
    try std.testing.expectEqualStrings("qrp", try text(a, (try orderedLevels(a, s, 0, .freqdata, false, &rows, &rows, &used)).?));
    try std.testing.expectEqualStrings("qpr", try text(a, (try orderedLevels(a, s, 0, .freqformatted, false, &rows, &rows, &used)).?));
}

test {
    _ = @import("hplogistic_tests.zig");
}
