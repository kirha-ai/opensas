//! PROC HPSPLIT declarations, basic options, variable roles, observation
//! selection and missing-value rules (STAT-HPSPLIT-001), SAS/STAT 15.4
//! Chapter 68, physical pp.5079-5088 (PROC HPSPLIT statement), p.5092 (ID),
//! p.5097 (WEIGHT) and pp.5109-5110 (Handling Missing Values).
//! This ticket owns the parameter objects (`Spec`), the observation selection
//! (`Selected`) and the "Number of Observations" block. Every error message,
//! warning and note used here, and the observation counts, were checked
//! against SAS 9.4 / STAT 15.4 logs and listings of invented probe data
//! (missing response / predictor / CLASS / WEIGHT values, zero and negative
//! weights, ASSIGNMISSING=, duplicate ID statements, range errors).
//!
//! Every printed HPSPLIT table (Model Information, fit statistics, variable
//! importance, ...) describes the grown and pruned tree, so the tree growth
//! (STAT-HPSPLIT-002) is a D-009 gap (rc 2) raised after all input checks;
//! the dispatcher discards the body, nothing reaches the listing alone. The
//! default cost-complexity pruning cross-validates on folds drawn from the
//! SAS random stream (SEED=), which opensas does not reproduce.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const parser = @import("../parser.zig");
const lex = @import("../lexer.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Value = @import("../value.zig").Value;
const by = @import("by_groups.zig");
const hp = @import("hp_shared.zig");
const selection = @import("data_selection.zig");
const A = std.mem.Allocator;
const eq = std.ascii.eqlIgnoreCase;
const Out = std.ArrayList(u8);

pub const AssignMissing = enum { none, branch, popular, similar };
pub const Nodes = enum { off, detail, summary };

pub const Spec = struct {
    input: proc.ProcInput,
    /// Data set name as given (`DATA=` or the last created data set).
    data_name: []const u8 = "",
    /// A MODEL statement was given.
    has_model: bool = false,
    response: usize = 0,
    /// The response is a CLASS variable (classification tree).
    classification: bool = false,
    /// Predictors in MODEL order, duplicates removed.
    predictors: []const usize = &.{},
    /// CLASS variables in statement order (all CLASS statements).
    classes: []const usize = &.{},
    ids: []const usize = &.{},
    weight: ?usize = null,
    unweightdf: bool = false,
    perf: hp.Performance = .{},
    // PROC HPSPLIT statement, Table 68.1, pp.5079-5085; defaults as documented.
    assignmissing: ?AssignMissing = null,
    cvcc: bool = false,
    /// CVMETHOD=: null = default (RANDOM(10) under cost-complexity pruning).
    cv_folds: ?usize = null,
    cv_none: bool = false,
    cvmodelfit: bool = false,
    intervalbins: usize = 100,
    levthresh1: f64 = 500000,
    levthresh2: f64 = 1000000,
    maxbranch: usize = 2,
    maxdepth: ?f64 = null,
    mincatsize: f64 = 1,
    minleafsize: f64 = 1,
    minvariance: f64 = 1e-8,
    nodes: Nodes = .off,
    noprint: bool = false,
    nsurrogates: f64 = 0,
    seed: ?i64 = null,
    splitonce: bool = false,

    pub fn missingRule(s: Spec) AssignMissing {
        return s.assignmissing orelse .none;
    }
    /// MAXDEPTH default: ceil(10 / log2(b)), b = MAXBRANCH= (p.5083;
    /// reference: b = 2 gives "Maximum Tree Depth Requested 10").
    pub fn maxDepth(s: Spec) f64 {
        return s.maxdepth orelse @ceil(10.0 / std.math.log2(@as(f64, @floatFromInt(s.maxbranch))));
    }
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
    return cx.diags.fail(error.ParseError, lineOf(t, i), "PROC HPSPLIT: invalid statement or token {s}", .{if (i < t.len) t[i].text else "<end>"});
}
fn gap(cx: proc.ProcCtx, line: usize, comptime text: []const u8, args: anytype) diag.Error {
    return proc.failGap(cx.diags, line, "PROC HPSPLIT: " ++ text, args);
}

/// SAS: "ERROR: Variable NOSUCH not found." (reference: ID nosuch).
fn column(cx: proc.ProcCtx, ds: *const Dataset, t: []const lex.Token, i: usize) diag.Error!usize {
    if (!at(t, i, .name)) return invalid(cx, t, i);
    return ds.indexOf(t[i].text) orelse {
        const upper = try std.ascii.allocUpperString(cx.arena, t[i].text);
        return cx.diags.fail(error.ParseError, t[i].line, "Variable {s} not found.", .{upper});
    };
}

/// `name = number` at `t[i]`; returns the number and advances past it.
fn number(cx: proc.ProcCtx, t: []const lex.Token, i: *usize) diag.Error!f64 {
    if (!at(t, i.* + 1, .eq)) return invalid(cx, t, i.* + 1);
    var j = i.* + 2;
    var sign: f64 = 1;
    if (at(t, j, .minus)) {
        sign = -1;
        j += 1;
    }
    if (!at(t, j, .number)) return invalid(cx, t, j);
    const v = std.fmt.parseFloat(f64, t[j].text) catch return invalid(cx, t, j);
    i.* = j + 1;
    return sign * v;
}
/// SAS: "ERROR 22-322: Expecting an integer constant." (reference: SEED=1.5).
fn integer(cx: proc.ProcCtx, t: []const lex.Token, i: *usize) diag.Error!f64 {
    const v = try number(cx, t, i);
    if (v != @trunc(v) or std.mem.indexOfAny(u8, t[i.* - 1].text, ".eE") != null) return cx.diags.fail(error.ParseError, t[i.* - 1].line, "Expecting an integer constant.", .{});
    return v;
}
/// SAS: "The parameter value 0 is not within the required range of 2 and
/// 10000." (INTERVALBINS=0) and "... of 2 and 50." (MAXBRANCH=1).
fn range(cx: proc.ProcCtx, line: usize, v: f64, lo: f64, hi: f64) diag.Error!void {
    if (!(v >= lo and v <= hi)) return cx.diags.fail(error.ParseError, line, "The parameter value {d} is not within the required range of {d} and {d}.", .{ v, lo, hi });
}

/// Statements owned by later HPSPLIT tickets.
const later_statements = [_]struct { name: []const u8, owner: []const u8 }{
    .{ .name = "code", .owner = "STAT-HPSPLIT-010" },
    .{ .name = "grow", .owner = "STAT-HPSPLIT-004" },
    .{ .name = "rules", .owner = "STAT-HPSPLIT-004" },
    .{ .name = "output", .owner = "STAT-HPSPLIT-011" },
    .{ .name = "partition", .owner = "STAT-HPSPLIT-008" },
    .{ .name = "prune", .owner = "STAT-HPSPLIT-008" },
    // SAS Enterprise Miner syntax (p.5094; SAS names TARGET in its MODEL error).
    .{ .name = "target", .owner = "STAT-HPSPLIT-007" },
    .{ .name = "input", .owner = "STAT-HPSPLIT-007" },
    .{ .name = "criterion", .owner = "STAT-HPSPLIT-007" },
};

fn parseProcOptions(cx: proc.ProcCtx, t: []const lex.Token, i: *usize, s: *Spec, name: *?[]const u8, qualified: *?usize) diag.Error!void {
    while (i.* < t.len and !at(t, i.*, .semicolon) and !at(t, i.*, .eof)) {
        if (!at(t, i.*, .name)) return invalid(cx, t, i.*);
        const word = t[i.*].text;
        const line = t[i.*].line;
        if (eq(word, "data") and at(t, i.* + 1, .eq)) {
            if (name.* != null) return invalid(cx, t, i.*);
            i.* += 2;
            const first = i.*;
            if (!at(t, i.*, .name)) return invalid(cx, t, i.*);
            name.* = t[i.*].text;
            i.* += 1;
            if (at(t, i.*, .dot)) {
                if (!at(t, i.* + 1, .name)) return invalid(cx, t, i.* + 1);
                name.* = try std.fmt.allocPrint(cx.arena, "{s}.{s}", .{ name.*.?, t[i.* + 1].text });
                i.* += 2;
                qualified.* = first;
            }
            if (at(t, i.*, .lparen)) i.* = proc.skipParen(t, i.*);
        } else if (eq(word, "assignmissing")) {
            if (!at(t, i.* + 1, .eq) or !at(t, i.* + 2, .name)) return invalid(cx, t, i.* + 1);
            const v = t[i.* + 2].text;
            s.assignmissing = if (eq(v, "none")) .none else if (eq(v, "branch")) .branch else if (eq(v, "popular")) .popular else if (eq(v, "similar")) .similar else return invalid(cx, t, i.* + 2);
            i.* += 3;
        } else if (eq(word, "cvcc") or eq(word, "cvcostcomplexity")) {
            s.cvcc = true;
            i.* += 1;
        } else if (eq(word, "cvmodelfit")) {
            s.cvmodelfit = true;
            i.* += 1;
        } else if (eq(word, "cvmethod")) {
            if (!at(t, i.* + 1, .eq) or !at(t, i.* + 2, .name)) return invalid(cx, t, i.* + 1);
            const v = t[i.* + 2].text;
            i.* += 3;
            if (eq(v, "none")) {
                s.cv_none = true;
                s.cv_folds = null;
            } else if (eq(v, "random")) {
                s.cv_none = false;
                s.cv_folds = 10;
                if (at(t, i.*, .lparen)) {
                    if (!at(t, i.* + 1, .number) or !at(t, i.* + 2, .rparen)) return invalid(cx, t, i.* + 1);
                    const k = std.fmt.parseFloat(f64, t[i.* + 1].text) catch return invalid(cx, t, i.* + 1);
                    if (k != @trunc(k) or k < 2) return invalid(cx, t, i.* + 1);
                    s.cv_folds = @intFromFloat(@min(k, 1e6));
                    i.* += 3;
                }
            } else return invalid(cx, t, i.* - 1);
        } else if (eq(word, "intervalbins")) {
            const v = try integer(cx, t, i);
            try range(cx, line, v, 2, 10000);
            s.intervalbins = @intFromFloat(v);
        } else if (eq(word, "maxbranch")) {
            const v = try integer(cx, t, i);
            try range(cx, line, v, 2, 50);
            s.maxbranch = @intFromFloat(v);
        } else if (eq(word, "levthresh1")) {
            s.levthresh1 = try number(cx, t, i);
        } else if (eq(word, "levthresh2")) {
            s.levthresh2 = try number(cx, t, i);
        } else if (eq(word, "maxdepth")) {
            // Reference: MAXDEPTH=0 passes the option checks.
            s.maxdepth = try integer(cx, t, i);
        } else if (eq(word, "mincatsize")) {
            s.mincatsize = try number(cx, t, i);
        } else if (eq(word, "minleafsize") or eq(word, "leafsize")) {
            s.minleafsize = try number(cx, t, i);
            // SAS: "ERROR: LEAFSIZE must be greater than zero." (MINLEAFSIZE=0).
            if (!(s.minleafsize > 0)) return cx.diags.fail(error.ParseError, line, "LEAFSIZE must be greater than zero.", .{});
        } else if (eq(word, "minvariance")) {
            s.minvariance = try number(cx, t, i);
            if (!(s.minvariance >= 0)) return cx.diags.fail(error.ParseError, line, "Minimum variance (MINVARIANCE= option) must be greater than or equal to 0.", .{});
        } else if (eq(word, "nodes")) {
            s.nodes = .detail;
            i.* += 1;
            if (at(t, i.*, .eq)) {
                if (kw(t, i.* + 1, "detail")) s.nodes = .detail else if (kw(t, i.* + 1, "summary")) s.nodes = .summary else return invalid(cx, t, i.* + 1);
                i.* += 2;
            }
        } else if (eq(word, "noprint")) {
            s.noprint = true;
            i.* += 1;
        } else if (eq(word, "nsurrogates")) {
            // Reference: NSURROGATES=-1 passes the option checks.
            s.nsurrogates = try integer(cx, t, i);
        } else if (eq(word, "seed")) {
            const v = try integer(cx, t, i);
            s.seed = @intFromFloat(std.math.clamp(v, -1e15, 1e15));
        } else if (eq(word, "splitonce")) {
            s.splitonce = true;
            i.* += 1;
        } else if (eq(word, "plots") or eq(word, "plot")) {
            return gap(cx, line, "PLOTS= graphs are not implemented (STAT-HPSPLIT-013)", .{});
        } else return invalid(cx, t, i.*);
    }
    if (!at(t, i.*, .semicolon)) return invalid(cx, t, i.*);
}

const Pending = struct { model: ?[2]usize = null, weight: ?[2]usize = null };

pub fn parse(cx: proc.ProcCtx, t: []const lex.Token) diag.Error!Spec {
    var s: Spec = .{ .input = undefined };
    var name: ?[]const u8 = null;
    var qualified: ?usize = null;
    var i: usize = 2;
    try parseProcOptions(cx, t, &i, &s, &name, &qualified);
    const raw = (if (name) |n| cx.lib.find(n) else proc.lastDataset(cx.lib)) orelse {
        if (name) |n| {
            const upper = try std.ascii.allocUpperString(cx.arena, n);
            if (std.mem.indexOfScalar(u8, upper, '.') == null) return cx.diags.fail(error.ParseError, lineOf(t, 0), "File WORK.{s}.DATA does not exist.", .{upper});
            return cx.diags.fail(error.ParseError, lineOf(t, 0), "File {s}.DATA does not exist.", .{upper});
        }
        return cx.diags.fail(error.ParseError, lineOf(t, 0), "PROC HPSPLIT: input dataset not found", .{});
    };
    s.data_name = name orelse raw.name;
    var folded: std.ArrayList(lex.Token) = .empty;
    if (qualified) |q| {
        try folded.appendSlice(cx.arena, t[0..q]);
        try folded.append(cx.arena, .{ .tag = .name, .text = name.?, .line = t[q].line });
        try folded.appendSlice(cx.arena, t[q + 3 ..]);
    }
    s.input = try proc.procInputObs(cx.arena, raw, if (qualified != null) folded.items else t, cx.diags);
    const ds = s.input.ds;
    var pending: Pending = .{};
    var classes: std.ArrayList(usize) = .empty;
    var ids: std.ArrayList(usize) = .empty;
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
            // SAS runs a step with two MODEL statements without a message;
            // which one it fits is not verified.
            if (pending.model != null) return gap(cx, line, "a second MODEL statement is not verified against SAS output", .{});
            pending.model = .{ i, end };
        } else if (kw(t, i, "class")) {
            // "Multiple CLASS statements are supported" (p.5085); a CLASS
            // statement after MODEL is accepted (reference run).
            if (end == i + 1) return invalid(cx, t, end);
            for (i + 1..end) |j| {
                if (at(t, j, .slash) or at(t, j, .lparen)) return gap(cx, t[j].line, "CLASS statement options are not implemented (STAT-HPSPLIT-003)", .{});
                const c = try column(cx, ds, t, j);
                if (std.mem.indexOfScalar(usize, classes.items, c) == null) try classes.append(cx.arena, c);
            }
        } else if (kw(t, i, "id")) {
            // Several ID statements accumulate (reference run).
            if (end == i + 1) return invalid(cx, t, end);
            for (i + 1..end) |j| {
                const c = try column(cx, ds, t, j);
                if (std.mem.indexOfScalar(usize, ids.items, c) == null) try ids.append(cx.arena, c);
            }
        } else if (kw(t, i, "weight")) {
            if (pending.weight != null) return gap(cx, line, "a second WEIGHT statement is not verified against SAS output", .{});
            pending.weight = .{ i, end };
        } else if (kw(t, i, "performance")) {
            try hp.parsePerformance(cx.diags, "HPSPLIT", t, i, end, &s.perf);
        } else if (kw(t, i, "format")) {
            return gap(cx, line, "FORMAT statement (formatted CLASS levels) is not implemented", .{});
        } else if (at(t, i, .name) and laterOwner(t[i].text) != null) {
            return gap(cx, line, "{s} statement is not implemented ({s})", .{ t[i].text, laterOwner(t[i].text).? });
        } else if (at(t, i, .name) and !kw(t, i, "x") and parser.isMidStepSkippable(t[i].text)) {
            try parser.noteUnexecuted(cx.diags, t[i..end]);
        } else if (!kw(t, i, "where")) return invalid(cx, t, i);
        i = end + 1;
    }
    s.classes = classes.items;
    s.ids = ids.items;
    var predictors: std.ArrayList(usize) = .empty;
    if (pending.model) |m| {
        s.has_model = true;
        var j = m[0] + 1;
        s.response = try column(cx, ds, t, j);
        j += 1;
        if (at(t, j, .lparen)) return gap(cx, t[j].line, "MODEL response options (EVENT=) are not implemented (STAT-HPSPLIT-003)", .{});
        if (!at(t, j, .eq)) return invalid(cx, t, j);
        j += 1;
        while (j < m[1]) : (j += 1) {
            // SAS: "ERROR 22-322: Syntax error, expecting one of the
            // following: a name, ;, -, :, _ALL_, _CHARACTER_, _CHAR_,
            // _NUMERIC_." for `model y = x1*x2;` (reference run).
            if (!at(t, j, .name)) return cx.diags.fail(error.ParseError, lineOf(t, j), "Syntax error, expecting one of the following: a name, ;, -, :, _ALL_, _CHARACTER_, _CHAR_, _NUMERIC_.", .{});
            if (at(t, j + 1, .minus) or at(t, j + 1, .colon)) return gap(cx, t[j].line, "variable-list shortcuts in MODEL are not implemented (STAT-HPSPLIT-003)", .{});
            const c = try column(cx, ds, t, j);
            if (std.mem.indexOfScalar(usize, predictors.items, c) == null) try predictors.append(cx.arena, c);
        }
    }
    s.predictors = predictors.items;
    if (pending.weight) |w| {
        var j = w[0] + 1;
        const c = try column(cx, ds, t, j);
        j += 1;
        if (at(t, j, .slash)) {
            if (!kw(t, j + 1, "unweightdf")) return invalid(cx, t, j + 1);
            s.unweightdf = true;
            j += 2;
        }
        if (j != w[1]) return invalid(cx, t, j);
        s.weight = c;
    }
    return s;
}

fn laterOwner(word: []const u8) ?[]const u8 {
    for (later_statements) |l| if (eq(word, l.name)) return l.owner;
    return null;
}

fn contains(list: []const usize, c: usize) bool {
    return std.mem.indexOfScalar(usize, list, c) != null;
}

/// Role checks SAS performs after its start-up notes (reference runs; each
/// message is the SAS log text). A CLASS variable outside the MODEL is an
/// ERROR in SAS 9.4 although the step still prints its tables (the guide's
/// "a warning is issued", p.5079, is not what SAS writes).
pub fn checkRoles(cx: proc.ProcCtx, s: *Spec) diag.Error!void {
    const ds = s.input.ds;
    if (!s.has_model) return cx.diags.fail(error.ParseError, 0, "A response variable must be specified either on a TARGET or MODEL statement.", .{});
    for (s.classes) |c| if (c != s.response and !contains(s.predictors, c))
        try cx.diags.report(.err, 0, "Unable to find nominal variable {s} from CLASS statement in MODEL statement.", .{ds.columns.items[c].name});
    s.classification = contains(s.classes, s.response);
    if (!s.classification and ds.columns.items[s.response].type != .num)
        return cx.diags.fail(error.ParseError, 0, "The response variable on the MODEL statement is not numeric but does not appear in a CLASS statement.", .{});
    for (s.predictors) |c| if (ds.columns.items[c].type != .num and !contains(s.classes, c)) {
        try cx.diags.report(.err, 0, "Character variable appeared on the MODEL statement without appearing on a CLASS statement.", .{});
        return cx.diags.fail(error.ParseError, 0, "Unable to create a usable predictor variable set.", .{});
    };
    if (s.weight) |w| if (ds.columns.items[w].type != .num) {
        const data = try qualifiedName(cx.arena, s.data_name);
        return cx.diags.fail(error.ParseError, 0, "The variable '{s}' from data source {s}.DATA has been specified in the WEIGHT statement but is not a numeric variable.", .{ ds.columns.items[w].name, data });
    };
}

pub fn qualifiedName(a: A, data_name: []const u8) ![]const u8 {
    const upper = try std.ascii.allocUpperString(a, data_name);
    return if (std.mem.indexOfScalar(u8, upper, '.') == null) try std.fmt.allocPrint(a, "WORK.{s}", .{upper}) else upper;
}

pub const Exclusion = enum { missing_response, missing_predictor, invalid_weight };
pub const Status = union(enum) { used, excluded: Exclusion };
pub const Selected = struct {
    status: []const Status,
    read: usize,
    used: usize = 0,
    /// Observations with a missing or nonpositive WEIGHT value.
    invalid_weights: usize = 0,
};

/// Observation selection (p.5097, pp.5109-5110, reference runs): a missing
/// response (a blank CLASS response included) excludes the observation; under
/// ASSIGNMISSING=NONE (the default) a missing predictor, numeric or CLASS,
/// excludes it as well, while BRANCH / POPULAR / SIMILAR keep it. A missing
/// or nonpositive WEIGHT value excludes it ("assumed to be 0-weight").
/// Missing ID values do not matter.
pub fn select(a: A, s: Spec, rows: []const []const Value) diag.Error!Selected {
    const status = try a.alloc(Status, rows.len);
    var sel: Selected = .{ .status = status, .read = rows.len };
    for (rows, status) |row, *st| {
        if (s.weight) |w| if (selection.missing(row[w]) or !(row[w].num > 0)) {
            sel.invalid_weights += 1;
        };
        st.* = blk: {
            if (selection.missing(row[s.response])) break :blk .{ .excluded = .missing_response };
            if (s.missingRule() == .none) for (s.predictors) |c| if (selection.missing(row[c])) break :blk .{ .excluded = .missing_predictor };
            if (s.weight) |w| if (selection.missing(row[w]) or !(row[w].num > 0)) break :blk .{ .excluded = .invalid_weight };
            break :blk .used;
        };
        if (st.* == .used) sel.used += 1;
    }
    return sel;
}

/// Why the verified counts cannot be printed, or null when they can.
/// With a WEIGHT statement SAS leaves some observations with invalid weights
/// out of "Number of Observations Read" by a rule the reference runs do not
/// settle (12 of 14 read with weights 0, -1 and missing; 9 of 10 with 0 and
/// missing; all 14 with the same weights under ASSIGNMISSING=POPULAR).
pub fn unverifiedCounts(s: Spec, sel: Selected) ?[]const u8 {
    if (s.weight != null and sel.invalid_weights > 0) return "Number of Observations Read with missing or nonpositive WEIGHT values";
    return null;
}

/// The "Number of Observations" block as SAS prints it (reference listing:
/// label, value right-aligned to column 50).
pub fn renderCounts(a: A, out: *Out, sel: Selected) !void {
    try out.print(a, "Number of Observations Read{d:>23}\nNumber of Observations Used{d:>23}\n", .{ sel.read, sel.used });
}

pub fn run(cx: proc.ProcCtx, out: *Out, t: []const lex.Token) diag.Error!void {
    _ = out;
    var s = try parse(cx, t);
    // SAS start-up notes, in this order (reference logs).
    if (s.assignmissing == null) try cx.diags.note(0, "The ASSIGNMISSING= option has not been specified.  Because of this, all observations with missing values in the explanatory variables will be excluded from tree construction.", .{});
    try hp.noteSingleMachine(cx.diags, "HPSPLIT");
    try checkRoles(cx, &s);
    const slices = try by.checkedSlices(cx.arena, s.input.ds, &.{}, &.{}, false, cx.diags);
    if (slices.len == 0 or slices[0].rows.len == 0) return gap(cx, 0, "an input data set without observations is not verified against SAS output", .{});
    const sel = try select(cx.arena, s, slices[0].rows);
    if (sel.used == 0) {
        const empty = "HPSPLIT stopped because the selected training set was empty. This is likely due to there not being any valid (i.e. non-missing, positive-weight) observations.";
        if (sel.invalid_weights == 0) return cx.diags.fail(error.ParseError, 0, empty, .{});
        // Reference: with invalid weights the count follows as a second ERROR.
        try cx.diags.report(.err, 0, empty, .{});
        return cx.diags.fail(error.ParseError, 0, "HPSPLIT encountered {d} observations with a weight or frequency of 0 or less or were missing. These are assumed to be 0-weight and therefore ignored.", .{sel.invalid_weights});
    }
    if (sel.invalid_weights > 0) try cx.diags.warn(0, "HPSPLIT encountered {d} observations with a weight or frequency of 0 or less or were missing. These are assumed to be 0-weight and therefore ignored.", .{sel.invalid_weights});
    if (unverifiedCounts(s, sel)) |why| return gap(cx, 0, "{s} is not verified against SAS output", .{why});
    // ponytail: the tree is the next ticket. The dispatcher discards the body
    // on error, so no table reaches the listing without the tree it describes.
    return gap(cx, 0, "decision tree growth, pruning and every result table (Model Information, fit statistics, variable importance) are not implemented (STAT-HPSPLIT-002)", .{});
}

test {
    _ = @import("hpsplit_tests.zig");
}
