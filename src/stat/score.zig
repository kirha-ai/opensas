//! PROC SCORE (SAS/STAT 15.4 ch.109): PROC statement options (DATA=, SCORE=,
//! OUT=, TYPE=, PREDICT, RESIDUAL, NOSTD), the VAR / BY / ID roles, the
//! documented missing-value rules and the closed-form linear scores written
//! to the OUT= data set (STAT-SCORE-001), including PROC REG OUTEST=
//! coefficients with TYPE=PARMS and the Intercept roles (STAT-SCORE-003,
//! p.8911). PROC SCORE displays no output
//! (p.8911). Everything the cited pages define but this file does not
//! compute, or whose SAS behaviour is not verified, is a loud D-009 gap; no
//! data set is created for a step that hits one.
//!
//! Score of observation i for coefficient row k (pp.8908-8911):
//!   sum_j c_kj * z_ij  (+ Intercept_k when the SCORE= data set carries one),
//! where z = (x - MEAN) / STD when MEAN and STD rows exist and NOSTD is not
//! given, else z = x; a missing coefficient counts as 0; PREDICT turns a
//! coefficient of -1 into 0; RESIDUAL reverses the sign of the score.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const parser = @import("../parser.zig");
const lex = @import("../lexer.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Value = @import("../value.zig").Value;
const by = @import("by_groups.zig");
const pdv = @import("../pdv.zig");
const lists = @import("variable_lists.zig");
const A = std.mem.Allocator;
const Out = std.ArrayList(u8);
const eq = std.ascii.eqlIgnoreCase;

pub const Spec = struct {
    input: proc.ProcInput,
    data_name: []const u8 = "",
    score: *Dataset,
    score_name: []const u8 = "",
    out: ?[]const u8 = null,
    /// Data set options inside OUT=NAME(...), applied to the output.
    out_opts: []const lex.Token = &.{},
    /// TYPE= value; null = the default (_TYPE_='SCORE' or 'USCORE', p.8909).
    type: ?[]const u8 = null,
    predict: bool = false,
    residual: bool = false,
    nostd: bool = false,
    /// VAR names (resolved against both data sets in run).
    vars: []const []const u8 = &.{},
    var_given: bool = false,
    /// ID column indices into DATA=.
    ids: []const usize = &.{},
    /// BY names/directions, resolved against the SCORE= data set.
    by_names: []const []const u8 = &.{},
    by_desc: []const bool = &.{},
    notsorted: bool = false,
};

/// Verified (SAS 9.4, STAT-SCORE-004, VALIDVARNAME=V7): a score name with
/// characters other than letters, digits and `_` becomes a SAS name: each
/// such byte turns into `_`, and a leading digit gets a `_` prefix with the
/// result cut back to the original length ('12abc' -> _12ab, '9' -> _,
/// 'a-b c' -> a_b_c). Returns null when the name is already valid.
/// ponytail: non-ASCII bytes are treated as invalid one byte at a time
/// (only ASCII names were run).
pub fn scoreName(a: A, nm: []const u8) !?[]const u8 {
    var ok = !std.ascii.isDigit(nm[0]);
    for (nm) |ch| ok = ok and (std.ascii.isAlphanumeric(ch) or ch == '_');
    if (ok) return null;
    var buf = try a.alloc(u8, nm.len + 1);
    var n: usize = 0;
    if (std.ascii.isDigit(nm[0])) {
        buf[0] = '_';
        n = 1;
    }
    for (nm) |ch| {
        buf[n] = if (std.ascii.isAlphanumeric(ch) or ch == '_') ch else '_';
        n += 1;
    }
    return buf[0..nm.len];
}

fn at(t: []const lex.Token, i: usize, tag: lex.Tag) bool {
    return i < t.len and t[i].tag == tag;
}
fn line(t: []const lex.Token, i: usize) usize {
    return if (i < t.len) t[i].line else 0;
}
fn has(list: []const usize, v: usize) bool {
    return std.mem.indexOfScalar(usize, list, v) != null;
}
fn invalid(cx: proc.ProcCtx, t: []const lex.Token, i: usize) diag.Error {
    return cx.diags.fail(error.ParseError, line(t, i), "PROC SCORE: invalid statement or token {s}", .{if (i < t.len and t[i].text.len > 0) t[i].text else "<end or operator>"});
}
/// `name` or `libref.name` after `OPTION=`; returns the index after it and
/// whether data set options followed in parentheses.
fn memberName(cx: proc.ProcCtx, t: []const lex.Token, i: usize, into: *?[]const u8, paren: *bool, opts: *[]const lex.Token) diag.Error!usize {
    if (!at(t, i, .name)) return invalid(cx, t, i);
    var j = i + 1;
    var name = t[i].text;
    if (at(t, j, .dot)) {
        if (!at(t, j + 1, .name)) return invalid(cx, t, j + 1);
        name = try std.fmt.allocPrint(cx.arena, "{s}.{s}", .{ name, t[j + 1].text });
        j += 2;
    }
    paren.* = at(t, j, .lparen);
    if (paren.*) {
        const k = proc.skipParen(t, j);
        opts.* = t[j + 1 .. k - 1];
        j = k;
    }
    into.* = name;
    return j;
}

pub fn parse(cx: proc.ProcCtx, t: []const lex.Token) diag.Error!Spec {
    const a = cx.arena;
    const gap = proc.failGap;
    var name: ?[]const u8 = null;
    var score_name: ?[]const u8 = null;
    var out: ?[]const u8 = null;
    var type_value: ?[]const u8 = null;
    var predict = false;
    var residual = false;
    var nostd = false;
    var qualified: ?usize = null;
    var score_opts: []const lex.Token = &.{};
    var out_opts: []const lex.Token = &.{};
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    var i: usize = 2;
    while (i < t.len and !at(t, i, .semicolon) and !at(t, i, .eof)) {
        if (!at(t, i, .name)) return invalid(cx, t, i);
        const option = try std.ascii.allocLowerString(a, t[i].text);
        const valued = at(t, i + 1, .eq);
        // Verified (SAS 9.4): a repeated TYPE= takes the last value; a repeated
        // DATA=, SCORE= or OUT= keeps the first and warns; repeated flags are
        // idempotent.
        const repeated = (try seen.getOrPut(a, option)).found_existing;
        var paren = false;
        if (repeated and valued and (eq(option, "data") or eq(option, "score") or eq(option, "out"))) {
            var dummy: ?[]const u8 = null;
            var dummy_opts: []const lex.Token = &.{};
            try cx.diags.warn(t[i].line, "Ignoring second data set reference.", .{});
            i = try memberName(cx, t, i + 2, &dummy, &paren, &dummy_opts);
        } else if (eq(option, "data") and valued) {
            const first = i + 2;
            var ignored: []const lex.Token = &.{};
            const after = try memberName(cx, t, first, &name, &paren, &ignored);
            if (at(t, first + 1, .dot)) qualified = first;
            i = after;
        } else if (eq(option, "score") and valued) {
            i = try memberName(cx, t, i + 2, &score_name, &paren, &score_opts);
        } else if (eq(option, "out") and valued) {
            i = try memberName(cx, t, i + 2, &out, &paren, &out_opts);
        } else if (eq(option, "type") and valued) {
            // p.8909: TYPE=name or 'string'; not case sensitive.
            if (!at(t, i + 2, .name) and !at(t, i + 2, .string)) return cx.diags.fail(error.ParseError, t[i].line, "PROC SCORE: TYPE= must be a name or a quoted string", .{});
            type_value = std.mem.trim(u8, t[i + 2].text, " ");
            i += 3;
        } else if (valued) {
            return invalid(cx, t, i);
        } else if (eq(option, "predict")) {
            predict = true;
            i += 1;
        } else if (eq(option, "residual")) {
            residual = true;
            i += 1;
        } else if (eq(option, "nostd")) {
            nostd = true;
            i += 1;
        } else return invalid(cx, t, i);
    }
    if (!at(t, i, .semicolon)) return invalid(cx, t, i);
    // Verified (SAS 9.4): "ERROR: Option PREDICT and option RESIDUAL cannot both be specified."
    if (predict and residual) return cx.diags.fail(error.ParseError, line(t, 0), "Option PREDICT and option RESIDUAL cannot both be specified.", .{});
    // p.8908: "DATA= ... This option is required."
    if (name == null) return cx.diags.fail(error.ParseError, line(t, 0), "PROC SCORE: the DATA= option is required", .{});
    const raw = cx.lib.find(name.?) orelse return cx.diags.fail(error.ParseError, line(t, 0), "PROC SCORE: input data set {s} not found", .{name.?});
    // p.8909: without SCORE=, the most recently created data set is used.
    const score_raw = (if (score_name) |n| cx.lib.find(n) else proc.lastDataset(cx.lib)) orelse return cx.diags.fail(error.ParseError, line(t, 0), "PROC SCORE: SCORE= data set {s} not found", .{score_name orelse "_LAST_"});
    // Verified (SAS 9.4): SCORE=NAME(where=...) options filter the coefficients.
    const score = if (score_opts.len == 0) score_raw else blk: {
        var st: std.ArrayList(lex.Token) = .empty;
        const l = line(t, 0);
        try st.appendSlice(a, t[0..2]);
        try st.appendSlice(a, &.{ .{ .tag = .name, .text = "data", .line = l }, .{ .tag = .eq, .text = "=", .line = l }, .{ .tag = .name, .text = score_raw.name, .line = l }, .{ .tag = .lparen, .text = "(", .line = l } });
        try st.appendSlice(a, score_opts);
        try st.appendSlice(a, &.{ .{ .tag = .rparen, .text = ")", .line = l }, .{ .tag = .semicolon, .text = ";", .line = l } });
        break :blk try proc.procInput(a, score_raw, st.items, cx.diags);
    };
    // p.8908: without OUT=, the DATAn convention (verified: DATA1, then DATA2).
    // ponytail: the first unused WORK.DATAn, not a session counter.
    if (out == null) {
        var k: usize = 1;
        while (cx.lib.find(try std.fmt.allocPrint(a, "DATA{d}", .{k})) != null) k += 1;
        out = try std.fmt.allocPrint(a, "DATA{d}", .{k});
    }

    var folded: std.ArrayList(lex.Token) = .empty;
    if (qualified) |q| {
        try folded.appendSlice(a, t[0..q]);
        try folded.append(a, .{ .tag = .name, .text = name.?, .line = t[q].line });
        try folded.appendSlice(a, t[q + 3 ..]);
    }
    var s: Spec = .{ .input = undefined, .score = score, .out = out, .out_opts = out_opts, .type = type_value, .predict = predict, .residual = residual, .nostd = nostd };
    s.data_name = name.?;
    s.score_name = score_name orelse score.name;
    s.input = try proc.procInputObs(a, raw, if (qualified != null) folded.items else t, cx.diags);
    const ds = s.input.ds;

    var bys: by.Statements = .{};
    var vars: std.ArrayList([]const u8) = .empty;
    var ids: std.ArrayList(usize) = .empty;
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
            // p.8909: only the last BY statement is used.
            var j = i;
            try bys.read(a, t, &j);
        } else if (eq(word, "var")) {
            // Verified (SAS 9.4): several VAR statements accumulate.
            s.var_given = true;
            if (end == i + 1) return invalid(cx, t, end);
            // p.8910: VAR variables must be in both data sets and numeric;
            // the list is resolved against the SCORE= data set.
            const body = t[i + 1 .. end];
            var j: usize = 0;
            while (j < body.len) {
                const l = body[j].line;
                const names = try lists.next(a, score, body, &j, cx.diags);
                for (names) |n| {
                    const si = score.indexOf(n) orelse return cx.diags.fail(error.ParseError, l, "PROC SCORE: VAR variable {s} is not on the SCORE= data set", .{n});
                    // Verified (SAS 9.4) message.
                    const di = ds.indexOf(n) orelse return cx.diags.fail(error.ParseError, l, "In the DATA= data set, cannot find the variable {s} from the SCORE= data set.", .{n});
                    if (score.columns.items[si].type != .num or ds.columns.items[di].type != .num) return cx.diags.fail(error.ParseError, l, "PROC SCORE: VAR variable {s} must be numeric", .{n});
                    var dup = false;
                    for (vars.items) |v| dup = dup or eq(v, n);
                    if (!dup) try vars.append(a, score.columns.items[si].name);
                }
            }
        } else if (eq(word, "id")) {
            if (end == i + 1) return invalid(cx, t, end);
            const body = t[i + 1 .. end];
            var j: usize = 0;
            while (j < body.len) {
                const l = body[j].line;
                const names = try lists.next(a, ds, body, &j, cx.diags);
                for (names) |n| {
                    const ci = ds.indexOf(n) orelse return cx.diags.fail(error.ParseError, l, "PROC SCORE: ID variable {s} is not on the DATA= data set", .{n});
                    if (!has(ids.items, ci)) try ids.append(a, ci);
                }
            }
        } else if (eq(word, "format") or eq(word, "label") or eq(word, "attrib")) {
            return gap(cx.diags, t[i].line, "PROC SCORE: a {s} statement inside the step is not implemented", .{word});
        } else if (eq(word, "where")) {
            // Applied to DATA= by procInputObs above.
        } else if (parser.isMidStepSkippable(word)) {
            try parser.noteUnexecuted(cx.diags, t[i..end]);
        } else return invalid(cx, t, i);
        i = end + 1;
    }
    const pb = try bys.resolve(a, score, cx.diags);
    s.by_names = pb.names;
    s.by_desc = pb.desc;
    s.notsorted = pb.notsorted;
    s.ids = ids.items;
    s.vars = vars.items;
    return s;
}

fn trimmed(v: Value) []const u8 {
    return switch (v) {
        .str => |x| std.mem.trim(u8, x, " "),
        else => "",
    };
}
fn sameKey(x: []const Value, xc: []const usize, y: []const Value, yc: []const usize) bool {
    for (xc, yc) |i, j| {
        const p = x[i];
        const q = y[j];
        switch (p) {
            .num => |u| switch (q) {
                .num => |w| if (!(u == w or (std.math.isNan(u) and std.math.isNan(w) and @as(u64, @bitCast(u)) == @as(u64, @bitCast(w))))) return false,
                else => return false,
            },
            .str => if (q != .str or !std.mem.eql(u8, trimmed(p), trimmed(q))) return false,
        }
    }
    return true;
}

fn byText(a: A, v: Value) ![]const u8 {
    return switch (v) {
        .num => |x| if (std.math.isNan(x)) "." else try std.fmt.allocPrint(a, "{d}", .{x}),
        .str => |x| std.mem.trim(u8, x, " "),
    };
}
fn qualifiedUpper(a: A, name: []const u8) ![]const u8 {
    const up = try std.ascii.allocUpperString(a, name);
    return if (std.mem.indexOfScalar(u8, name, '.') == null) try std.fmt.allocPrint(a, "WORK.{s}", .{up}) else up;
}

/// Coefficients of one SCORE= BY group (p.8909-8911).
const Group = struct {
    rep: ?[]const Value,
    /// Score variable names, in coefficient-row order.
    names: []const []const u8,
    /// Output score slot of each name (filled in run for the BY union).
    slot: []usize = &.{},
    /// Row-major names.len x vars.len; missing coefficients already 0.
    coef: []const f64,
    intercept: []const f64,
    /// Centering values (null = none).
    mean: ?[]const f64 = null,
    /// Scaling values (null = none); 0 marks a zero STD: verified (SAS 9.4)
    /// "WARNING: The STD ... is zero or has underflowed. This variable is not
    /// standardized." and the variable then adds nothing to the score (a
    /// missing value still makes the score missing).
    std: ?[]const f64 = null,
};

fn vector(a: A, row: []const Value, vcols: []const usize) ![]f64 {
    const vals = try a.alloc(f64, vcols.len);
    for (vcols, vals) |ci, *v| v.* = row[ci].num;
    return vals;
}

fn buildGroup(cx: proc.ProcCtx, s: Spec, rows: []const []const Value, rep: ?[]const Value, vcols: []const usize, vnames: []const []const u8, type_col: usize, name_col: usize, icpt: ?usize, l0: usize) diag.Error!Group {
    const a = cx.arena;
    var names: std.ArrayList([]const u8) = .empty;
    var coef: std.ArrayList(f64) = .empty;
    var intercept: std.ArrayList(f64) = .empty;
    var g: Group = .{ .rep = rep, .names = &.{}, .coef = &.{}, .intercept = &.{} };
    var mean: ?[]f64 = null;
    var sdev: ?[]f64 = null;
    var ustd: ?[]f64 = null;
    var has_score = false;
    var has_uscore = false;
    var ordinal: usize = 0;
    for (rows) |row| {
        const ty = trimmed(row[type_col]);
        const uscore = eq(ty, "USCORE");
        // p.8909: the default reads _TYPE_='SCORE' or _TYPE_='USCORE'.
        const wanted = if (s.type) |w| eq(ty, w) else (eq(ty, "SCORE") or uscore);
        if (!wanted and !s.nostd and (eq(ty, "MEAN") or eq(ty, "STD") or eq(ty, "USTD"))) {
            const slot = if (eq(ty, "MEAN")) &mean else if (eq(ty, "STD")) &sdev else &ustd;
            // Verified (SAS 9.4) for MEAN and STD; ponytail: USTD assumed alike.
            if (slot.* != null) try cx.diags.warn(l0, "There is more than one observation with _TYPE_='{s}'. The last will be used to standardize the data.", .{try std.ascii.allocUpperString(a, ty)});
            slot.* = try vector(a, row, vcols);
            continue;
        }
        if (!wanted) continue;
        if (uscore) has_uscore = true else has_score = true;
        ordinal += 1;
        const nm = trimmed(row[name_col]);
        if (nm.len == 0) {
            // Verified (SAS 9.4): the row is skipped with this warning.
            try cx.diags.warn(l0, "The name for the {d}(st/nd/rd/th) score variable is blank.", .{ordinal});
            continue;
        }
        // Verified (SAS 9.4, STAT-SCORE-004): a name longer than 32 bytes stops
        // the step with this message. ponytail: the text names _NAME_ also for
        // _MODEL_ names, as the verified duplicate-name message does.
        if (nm.len > 32) return cx.diags.fail(error.ParseError, l0, "The _NAME_ variable has a value of {s} with a length of {d}, which exceeds the maximum length of 32 allowed for a variable name.", .{ nm, nm.len });
        for (names.items) |o| if (eq(o, nm)) return cx.diags.fail(error.ParseError, l0, "The score name {s} occurs more than once in the _NAME_ variable in the SCORE= data set.", .{nm});
        try names.append(a, nm);
        for (vcols) |ci| {
            const c = row[ci].num;
            const v = if (std.math.isNan(c)) 0 else if (s.predict and c == -1) 0 else c;
            try coef.append(a, v);
        }
        const ic: f64 = if (icpt) |ci| row[ci].num else 0;
        try intercept.append(a, if (std.math.isNan(ic)) 0 else ic);
    }
    if (has_score and has_uscore) return cx.diags.fail(error.ParseError, l0, " The SCORE= data set contains observations with both _TYPE_=SCORE and _TYPE_=USCORE. Use the TYPE= option to identify which observations contain scoring coefficients.", .{});
    if (has_uscore) {
        // Verified (SAS 9.4): USCORE coefficients use the USTD row (if any) as
        // a scale without centering; a MEAN row is ignored.
        if (ustd) |u| {
            // Verified (SAS 9.4): a missing USTD leaves the variable unscaled;
            // a zero USTD warns like a zero STD (see Group.std).
            for (u, vnames) |*v, n| {
                if (std.math.isNan(v.*)) v.* = 1 else if (v.* == 0) try cx.diags.warn(l0, "The STD (standard deviation) of variable {s} is zero or has underflowed. This variable is not standardized.", .{n});
            }
            g.std = u;
        }
    } else {
        // Verified (SAS 9.4): a USTD row is ignored for SCORE coefficients;
        // MEAN alone centers, STD alone scales; a missing MEAN leaves the
        // variable uncentred and a missing STD unscaled; a zero STD warns
        // (see Group.std).
        if (mean) |m| for (m) |*v| if (std.math.isNan(v.*)) {
            v.* = 0;
        };
        if (sdev) |sd| for (sd, vnames) |*v, n| {
            if (std.math.isNan(v.*)) v.* = 1 else if (v.* == 0) try cx.diags.warn(l0, "The STD (standard deviation) of variable {s} is zero or has underflowed. This variable is not standardized.", .{n});
        };
        g.mean = mean;
        g.std = sdev;
    }
    g.names = names.items;
    g.coef = coef.items;
    g.intercept = intercept.items;
    return g;
}

pub fn run(cx: proc.ProcCtx, out: *Out, t: []const lex.Token) diag.Error!void {
    _ = out; // p.8911: "PROC SCORE produces an output data set but displays no output."
    const a = cx.arena;
    const gap = proc.failGap;
    const s = try parse(cx, t);
    const ds = s.input.ds;
    const sc = s.score;
    const l0 = line(t, 0);

    // p.8909: _TYPE_ and either _NAME_ or _MODEL_.
    const type_col = sc.indexOf("_TYPE_") orelse return cx.diags.fail(error.ParseError, l0, "PROC SCORE: the SCORE= data set has no _TYPE_ variable", .{});
    const nm_col = sc.indexOf("_NAME_");
    const md_col = sc.indexOf("_MODEL_");
    // Verified (SAS 9.4, STAT-SCORE-003): with both, _MODEL_ names the scores.
    if (nm_col != null and md_col != null) try cx.diags.warn(l0, "Both _NAME_ and _MODEL_ variables are found in the SCORE= data set.  The _MODEL_ variable will be used to name the score variables.", .{});
    const name_col = md_col orelse nm_col orelse return cx.diags.fail(error.ParseError, l0, "PROC SCORE: the SCORE= data set has no _NAME_ or _MODEL_ variable", .{});
    if (sc.columns.items[type_col].type != .char or sc.columns.items[name_col].type != .char) return cx.diags.fail(error.ParseError, l0, "PROC SCORE: _TYPE_ and _NAME_/_MODEL_ must be character variables", .{});

    // BY columns in both data sets (p.8910).
    const sby = try a.alloc(usize, s.by_names.len);
    for (s.by_names, sby) |n, *c| c.* = sc.indexOf(n).?;
    var present: usize = 0;
    const dby = try a.alloc(usize, s.by_names.len);
    for (s.by_names, dby) |n, *c| {
        if (ds.indexOf(n)) |ci| {
            c.* = ci;
            present += 1;
        }
    }
    const matched = present > 0;
    if (matched and present != s.by_names.len) return cx.diags.fail(error.ParseError, l0, "PROC SCORE: the DATA= data set contains some but not all of the BY variables", .{});
    if (matched) for (sby, dby, s.by_names) |si, di, n| {
        const x = sc.columns.items[si];
        const y = ds.columns.items[di];
        const lx = x.len orelse 8;
        const ly = y.len orelse 8;
        if (x.type != y.type or (x.type == .char and lx != ly)) return cx.diags.fail(error.ParseError, l0, "PROC SCORE: BY variable {s} does not have the same type and length in the DATA= and SCORE= data sets", .{n});
    };

    // VAR columns (p.8910): default = all numeric SCORE= variables.
    // Verified (SAS 9.4, STAT-SCORE-003): the default list includes
    // Intercept (and OUTEST= _RMSE_), so each must be on DATA=; every missing
    // variable is reported before the step stops.
    var names: std.ArrayList([]const u8) = .empty;
    if (s.var_given) {
        try names.appendSlice(a, s.vars);
    } else {
        try cx.diags.note(l0, "No VAR statement is given.  All numeric variables in the SCORE= data set will be used to compute the scores.", .{});
        var absent: std.ArrayList([]const u8) = .empty;
        for (sc.columns.items, 0..) |c, ci| {
            if (c.type != .num or has(sby, ci)) continue;
            if (ds.indexOf(c.name) == null) {
                try absent.append(a, c.name);
                continue;
            }
            if (ds.columns.items[ds.indexOf(c.name).?].type != .num) return cx.diags.fail(error.ParseError, l0, "PROC SCORE: variable {s} must be numeric in the DATA= data set", .{c.name});
            try names.append(a, c.name);
        }
        // Verified (SAS 9.4) message, once per absent variable.
        const missing_msg = "In the DATA= data set, cannot find the variable {s} from the SCORE= data set.";
        if (absent.items.len > 0) {
            for (absent.items[0 .. absent.items.len - 1]) |n| try cx.diags.recoverableErr(l0, missing_msg, .{n});
            return cx.diags.fail(error.ParseError, l0, missing_msg, .{absent.items[absent.items.len - 1]});
        }
    }
    const p = names.items.len;
    if (p == 0) return cx.diags.fail(error.ParseError, l0, "PROC SCORE: no numeric variables to score", .{});
    const svc = try a.alloc(usize, p);
    const dvc = try a.alloc(usize, p);
    for (names.items, svc, dvc) |n, *x, *y| {
        x.* = sc.indexOf(n).?;
        y.* = ds.indexOf(n).?;
    }
    // p.8911: the OUTEST= Intercept enters the scores as a constant
    // (never standardized). Verified (SAS 9.4, STAT-SCORE-003): an Intercept
    // in the VAR list (explicit or default) is an ordinary variable instead,
    // coefficient times its DATA= value (standardized like any other), and
    // no constant is added; an Intercept on DATA= that is not in the VAR list
    // is only carried to the output.
    var icpt: ?usize = null;
    if (sc.indexOf("Intercept")) |ci| if (sc.columns.items[ci].type == .num) {
        var listed = false;
        for (names.items) |n| listed = listed or eq(n, "Intercept");
        if (!listed) icpt = ci;
    };

    // Coefficient groups of the SCORE= data set.
    const sgroups = try by.checkedSlices(a, sc, sby, s.by_desc, s.notsorted, cx.diags);
    var groups: std.ArrayList(Group) = .empty;
    for (sgroups) |sg| try groups.append(a, try buildGroup(cx, s, sg.rows, sg.rep, svc, names.items, type_col, name_col, icpt, l0));
    // Verified (SAS 9.4): an empty SCORE= data set gives a NOTE and an output
    // with the DATA= variables only.
    const empty_score = sc.rows.items.len == 0;
    if (empty_score) {
        // With BY (verified): the output has no observations.
        try cx.diags.note(l0, "No observations in data set {s}{s}.", .{ if (std.mem.indexOfScalar(u8, sc.name, '.') == null) "WORK." else "", try std.ascii.allocUpperString(a, sc.name) });
        groups.clearRetainingCapacity();
        try groups.append(a, .{ .rep = null, .names = &.{}, .coef = &.{}, .intercept = &.{} });
    }
    // Verified (SAS 9.4): BY groups with different score names produce the
    // union in order of first appearance, missing where a group lacks one.
    var score_list: std.ArrayList([]const u8) = .empty;
    var empty_groups: usize = 0;
    for (groups.items) |*g| {
        if (g.names.len == 0) empty_groups += 1;
        g.slot = try a.alloc(usize, g.names.len);
        for (g.names, g.slot) |n, *sl| {
            sl.* = for (score_list.items, 0..) |o, k| {
                if (eq(o, n)) break k;
            } else blk: {
                try score_list.append(a, n);
                break :blk score_list.items.len - 1;
            };
        }
    }
    // Verified (SAS 9.4) messages; with BY, also for a coefficient group the
    // DATA= data set does not use.
    if (empty_groups > 0 and !empty_score) {
        const ty = try std.ascii.allocUpperString(a, s.type orelse "SCORE");
        if (s.by_names.len > 0) return cx.diags.fail(error.ParseError, l0, "No observation of scoring coefficients having _TYPE_='{s}' is found for the BY group.", .{ty});
        return cx.diags.fail(error.ParseError, l0, "No observation of scoring coefficients having _TYPE_='{s}' is found in the SCORE= data set.", .{ty});
    }
    const score_names = score_list.items;

    // Output layout (p.8911): ID variables (else all DATA= variables), the
    // BY variables, then the new score variables.
    const o = try a.create(Dataset);
    o.* = Dataset.init(a, s.out.?);
    var keep: std.ArrayList(usize) = .empty;
    if (s.ids.len > 0) try keep.appendSlice(a, s.ids) else for (0..ds.columns.items.len) |ci| try keep.append(a, ci);
    for (keep.items) |ci| _ = try o.addColumnLike(ds.columns.items[ci].name, ds.columns.items[ci]);
    // BY variables not already carried from DATA= (taken from SCORE=).
    var extra_by: std.ArrayList(usize) = .empty; // indices into sby
    for (s.by_names, 0..) |n, k| {
        if (o.indexOf(n) != null) continue;
        if (matched) {
            _ = try o.addColumnLike(ds.columns.items[dby[k]].name, ds.columns.items[dby[k]]);
        } else _ = try o.addColumnLike(sc.columns.items[sby[k]].name, sc.columns.items[sby[k]]);
        try extra_by.append(a, k);
    }
    const out_upper = try std.ascii.allocUpperString(a, s.out.?);
    const out_prefix: []const u8 = if (std.mem.indexOfScalar(u8, s.out.?, '.') == null) "WORK." else "";
    // Verified (SAS 9.4, STAT-SCORE-004): a clashing score name gets the
    // suffix 2 (x1 -> x12, 'a b' -> a_b -> a_b2); when it clashes with a
    // score variable that was itself renamed with suffix k, the suffix is k+1
    // (x12 clashing with the renamed x12 -> x123). A renamed score variable
    // is labelled with the name it replaces.
    var renamed_names: std.ArrayList([]const u8) = .empty;
    var renamed_k: std.ArrayList(usize) = .empty;
    for (score_names) |raw| {
        var n = raw;
        if (try scoreName(a, raw)) |conv| {
            // SAS keeps such names unconverted under VALIDVARNAME=ANY (verified);
            // opensas runs ANY as V7, so converting would differ: loud gap.
            if (pdv.requestedAny()) return gap(cx.diags, l0, "PROC SCORE: score name '{s}'n needs conversion, and keeping it unconverted under VALIDVARNAME=ANY is not implemented", .{raw});
            // ponytail: warned once per output variable (BY groups not run).
            try cx.diags.warn(l0, "The score name '{s}'n in the _NAME_ variable contains invalid character(s). It will be converted to the SAS name {s}.", .{ raw, conv });
            n = conv;
        }
        if (pdv.createNameTooLong(n)) return gap(cx.diags, l0, "PROC SCORE: score names longer than 8 bytes under VALIDVARNAME=V6 are not verified", .{});
        var use = n;
        if (o.indexOf(n) != null) {
            var k: usize = 2;
            for (renamed_names.items, renamed_k.items) |rn, rk| {
                if (eq(rn, n)) k = rk + 1;
            }
            use = try std.fmt.allocPrint(a, "{s}{d}", .{ n, k });
            // ponytail: a candidate that also exists, and longer chains, were not run.
            if (o.indexOf(use) != null) return gap(cx.diags, l0, "PROC SCORE: renaming score variable {s} to an existing name {s} is not verified", .{ n, use });
            if (use.len > 32) return gap(cx.diags, l0, "PROC SCORE: renaming a 32-character score variable that already exists is not verified", .{});
            try cx.diags.note(l0, "Variable {s} already exists on file {s}{s}, using {s} instead.", .{ n, out_prefix, out_upper, use });
            try renamed_names.append(a, use);
            try renamed_k.append(a, k);
        }
        // Verified (SAS 9.4): score variables are numeric, length 8, with no
        // format, informat or label (a _LABEL_ variable on SCORE= is not used).
        _ = try o.addColumn(use, .num);
        if (use.ptr != n.ptr) o.setLabel(use, n);
    }
    const width = o.columns.items.len;
    const ns = score_names.len;

    const dgroups = try by.checkedSlices(a, ds, if (matched) dby else &.{}, if (matched) s.by_desc else &.{}, s.notsorted, cx.diags);
    var gi: usize = 0;
    var gk: usize = 0;
    while (true) {
        // Pair (DATA= rows, coefficient group).
        var rows: []const []const Value = &.{};
        var g: Group = undefined;
        if (empty_score and s.by_names.len > 0) break;
        if (matched) {
            if (gi >= dgroups.len) break;
            const dg = dgroups[gi];
            gi += 1;
            if (dg.rows.len == 0) continue;
            const first_try = gk;
            while (gk < groups.items.len and !sameKey(dg.rep.?, dby, groups.items[gk].rep.?, sby)) gk += 1;
            if (gk >= groups.items.len) return cx.diags.fail(error.ParseError, l0, "PROC SCORE: a BY group of the DATA= data set does not appear (in the same order) in the SCORE= data set", .{});
            if (s.notsorted and gk != first_try) {
                // p.8910 + verified SAS 9.4 messages: with NOTSORTED all BY
                // groups must match exactly.
                const want = groups.items[first_try].rep.?;
                const k = for (sby, dby, 0..) |si, di, kk| {
                    if (!sameKey(want, &.{si}, dg.rep.?, &.{di})) break kk;
                } else 0;
                const sv = try byText(a, want[sby[k]]);
                const dv = try byText(a, dg.rep.?[dby[k]]);
                const sn = try qualifiedUpper(a, sc.name);
                const dn = try qualifiedUpper(a, ds.name);
                try cx.diags.recoverableErr(l0, "The BY variable {s} from {s} has the value {s}, but in {s} it has the value {s}. This is not permissible with the NOTSORTED option, in which all BY groups must match exactly.", .{ s.by_names[k], sn, sv, dn, dv });
                return cx.diags.fail(error.ParseError, l0, "BY values from {s} and {s} do not match.", .{ sn, dn });
            }
            g = groups.items[gk];
            gk += 1;
            rows = dg.rows;
        } else {
            // p.8910: no BY variable on DATA= -> every coefficient group scores
            // the entire DATA= data set.
            if (gk >= groups.items.len) break;
            g = groups.items[gk];
            gk += 1;
            rows = ds.rows.items;
        }
        const values = try a.alloc(Value, width);
        for (rows) |row| {
            var c: usize = 0;
            for (keep.items) |ci| {
                values[c] = row[ci];
                c += 1;
            }
            for (extra_by.items) |k| {
                values[c] = if (matched) row[dby[k]] else g.rep.?[sby[k]];
                c += 1;
            }
            for (0..ns) |k| values[c + k] = Value.missing;
            for (g.slot, 0..) |slot, k| {
                var sum: f64 = g.intercept[k];
                var missing = false;
                for (dvc, 0..) |ci, j| {
                    const w = g.coef[k * p + j];
                    if (w == 0) continue; // p.8911: a 0 coefficient tolerates a missing value
                    const x = row[ci].num;
                    if (std.math.isNan(x)) {
                        missing = true;
                        break;
                    }
                    const centred = if (g.mean) |m| x - m[j] else x;
                    if (g.std) |sd| {
                        if (sd[j] == 0) continue; // zero STD: verified, contributes nothing
                        sum += w * (centred / sd[j]);
                    } else sum += w * centred;
                }
                values[c + slot] = if (missing) Value.missing else .{ .num = if (s.residual) -sum else sum };
            }
            try o.appendRow(values);
        }
    }

    // Verified (SAS 9.4): OUT=NAME(keep=...) options apply to the output.
    if (s.out_opts.len > 0) try @import("../io.zig").applyDatasetOptions(a, o, s.out_opts, cx.diags, false);
    const member = s.out.?;
    try cx.lib.put(member, o);
    // ponytail: a one-level name is reported under WORK (no USER libref lookup).
    try cx.diags.note(0, "The data set {s}{s} has {d} observations and {d} variables.", .{ out_prefix, out_upper, o.rows.items.len, o.columns.items.len });
}

test {
    _ = @import("score_tests.zig");
}
