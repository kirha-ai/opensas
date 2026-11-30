//! PROC ADAPTIVEREG declarations, basic options, variable roles, observation
//! selection and the tables that precede the fit (STAT-ADAPTIVEREG-001),
//! SAS/STAT 15.4 Chapter 28, physical pp.1055-1064, 1074 and 1079-1080.
//! This ticket owns the parameter objects (`Spec`), the per-BY-group
//! selection result (`Selected`) and the renderers of Model Information, Fit
//! Controls, Class Level Information and the observation/frequency counts.
//! Their layout and every documented error message used here were checked
//! against SAS 9.4 / STAT 15.4 listings and logs of invented probe data
//! (BY + WEIGHT + FREQ + missing values, NOMISS, explicit MODEL settings,
//! several CLASS variables, duplicate statements, range errors).
//!
//! The multivariate adaptive regression splines fit itself (forward and
//! backward selection, Fit Statistics, the selected model, ANOVA
//! decomposition, variable importance: STAT-ADAPTIVEREG-002/-004) is not
//! implemented: a valid step ends in a D-009 gap (rc 2) and the dispatcher
//! discards the body, so the preliminary tables never reach the listing
//! without the results they belong to.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const parser = @import("../parser.zig");
const lex = @import("../lexer.zig");
const format = @import("../format.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Value = @import("../value.zig").Value;
const by = @import("by_groups.zig");
const class_levels = @import("class_levels.zig");
const selection = @import("data_selection.zig");
const A = std.mem.Allocator;
const eq = std.ascii.eqlIgnoreCase;
const Out = std.ArrayList(u8);

pub const Details = struct { bases: bool = false, bwdsummary: bool = false, fwdsummary: bool = false, fwdparams: bool = false };

pub const Spec = struct {
    input: proc.ProcInput,
    /// Data set name as given (`DATA=` or the last created data set).
    data_name: []const u8 = "",
    response: usize = 0,
    /// Main-effect explanatory variables, MODEL order, duplicates removed.
    effects: []const usize = &.{},
    /// Number of nonintercept effects as written (duplicates included).
    written_effects: usize = 0,
    /// CLASS variables in CLASS-statement order (all CLASS statements).
    classes: []const usize = &.{},
    weight: ?usize = null,
    freq: ?usize = null,
    by_cols: []const usize = &.{},
    by_desc: []const bool = &.{},
    notsorted: bool = false,
    // PROC statement, Table 28.1 and pp.1056-1062.
    details: Details = .{},
    namelen: usize = 20,
    nloptions: []const lex.Token = &.{},
    selfuzz: ?f64 = null,
    singular: ?f64 = null,
    nthreads: usize = 0,
    seed: ?i64 = null,
    // MODEL statement options shown in Fit Controls (Table 28.3).
    maxbasis: ?usize = null,
    maxorder: usize = 2,
    dfperbasis: f64 = 2,
    alpha: f64 = 0.05,
    varpenalty: f64 = 0,
    nomiss: bool = false,

    /// "the larger value between 21 and one plus two times the number of
    /// nonintercept effects specified in the MODEL statement" (p.1070;
    /// reference run: 11 effects give 23).
    pub fn maxBases(s: Spec) usize {
        return s.maxbasis orelse @max(21, 1 + 2 * s.effects.len);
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
    return cx.diags.fail(error.ParseError, lineOf(t, i), "PROC ADAPTIVEREG: invalid statement or token {s}", .{if (i < t.len) t[i].text else "<end>"});
}
fn gap(cx: proc.ProcCtx, line: usize, comptime text: []const u8, args: anytype) diag.Error {
    return proc.failGap(cx.diags, line, "PROC ADAPTIVEREG: " ++ text, args);
}
fn oneOf(name: []const u8, list: []const []const u8) bool {
    for (list) |v| if (eq(name, v)) return true;
    return false;
}

fn column(cx: proc.ProcCtx, ds: *const Dataset, t: []const lex.Token, i: usize) diag.Error!usize {
    if (!at(t, i, .name)) return invalid(cx, t, i);
    return ds.indexOf(t[i].text) orelse cx.diags.fail(error.ParseError, t[i].line, "Variable {s} not found.", .{t[i].text});
}
/// WEIGHT/FREQ: SAS "ERROR: Variable c in list does not match type
/// prescribed for this list." for a character variable (reference run).
fn numericRole(cx: proc.ProcCtx, ds: *const Dataset, t: []const lex.Token, i: usize) diag.Error!usize {
    const c = try column(cx, ds, t, i);
    if (ds.columns.items[c].type != .num) return cx.diags.fail(error.ParseError, t[i].line, "Variable {s} in list does not match type prescribed for this list.", .{t[i].text});
    return c;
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
/// SAS: "ERROR 22-322: Expecting an integer constant." for MAXBASIS=7.6.
fn integer(cx: proc.ProcCtx, t: []const lex.Token, i: *usize) diag.Error!f64 {
    const v = try number(cx, t, i);
    if (v != @trunc(v) or std.mem.indexOfAny(u8, t[i.* - 1].text, ".eE") != null) return cx.diags.fail(error.ParseError, t[i.* - 1].line, "Expecting an integer constant.", .{});
    return v;
}
fn range(cx: proc.ProcCtx, line: usize, v: f64, lo: f64, hi: f64, open: bool) diag.Error!void {
    const ok = if (open) v > lo and v < hi else v >= lo and v <= hi;
    if (!ok) return cx.diags.fail(error.ParseError, line, "The parameter value {d} is not within the required range of {d} and {d}.", .{ v, lo, hi });
}
fn minimum(cx: proc.ProcCtx, line: usize, v: f64, lo: f64) diag.Error!void {
    if (!(v >= lo)) return cx.diags.fail(error.ParseError, line, "The parameter value {d} is less than the minimum allowed value of {d}.", .{ v, lo });
}

/// Documented MODEL options owned by STAT-ADAPTIVEREG-003/-004/-005.
const later_model_options = [_][]const u8{ "additive", "cvmethod", "dist", "distribution", "fast", "forwardonly", "keep", "linear", "link", "offset", "descending", "desc", "event", "order", "reference", "ref" };
/// Documented statements owned by later ADAPTIVEREG tickets.
const later_statements = [_][]const u8{ "partition", "score", "output" };

fn parseModel(cx: proc.ProcCtx, ds: *const Dataset, t: []const lex.Token, start: usize, end: usize, classes: []const usize, s: *Spec) diag.Error!void {
    var i = start + 1;
    s.response = try column(cx, ds, t, i);
    i += 1;
    if (at(t, i, .lparen)) return gap(cx, t[i].line, "response variable options are not implemented (STAT-ADAPTIVEREG-003)", .{});
    if (at(t, i, .slash)) return gap(cx, t[i].line, "events/trials MODEL syntax is not implemented (STAT-ADAPTIVEREG-003)", .{});
    // A character or CLASS response selects the binary distribution (p.1069).
    if (ds.columns.items[s.response].type != .num or std.mem.indexOfScalar(usize, classes, s.response) != null)
        return gap(cx, t[start + 1].line, "a classification response (binary distribution) is not implemented (STAT-ADAPTIVEREG-003)", .{});
    if (!at(t, i, .eq)) return invalid(cx, t, i);
    i += 1;
    var effects: std.ArrayList(usize) = .empty;
    var written: usize = 0;
    while (i < end and !at(t, i, .slash)) : (i += 1) {
        if (at(t, i, .star) or at(t, i, .lparen) or at(t, i, .pipe) or at(t, i, .at)) return gap(cx, t[i].line, "interaction, nested and bar effects are not implemented (STAT-ADAPTIVEREG-003)", .{});
        const c = try column(cx, ds, t, i);
        if (ds.columns.items[c].type != .num and std.mem.indexOfScalar(usize, classes, c) == null)
            return cx.diags.fail(error.ParseError, t[i].line, "Variable {s} should be either numeric or specified in the CLASS statement.", .{t[i].text});
        written += 1;
        if (std.mem.indexOfScalar(usize, effects.items, c) == null) try effects.append(cx.arena, c);
    }
    s.effects = effects.items;
    s.written_effects = written;
    if (at(t, i, .slash)) i += 1;
    while (i < end) {
        if (!at(t, i, .name)) return invalid(cx, t, i);
        const word = t[i].text;
        const line = t[i].line;
        if (eq(word, "nomiss")) {
            s.nomiss = true;
            i += 1;
        } else if (eq(word, "maxbasis")) {
            const v = try integer(cx, t, &i);
            try minimum(cx, line, v, 1);
            s.maxbasis = @intFromFloat(@min(v, 1e9));
        } else if (eq(word, "maxorder")) {
            const v = try integer(cx, t, &i);
            try minimum(cx, line, v, 1);
            s.maxorder = @intFromFloat(@min(v, 1e9));
        } else if (eq(word, "dfperbasis") or eq(word, "df")) {
            s.dfperbasis = try number(cx, t, &i);
            try minimum(cx, line, s.dfperbasis, 0);
        } else if (eq(word, "alpha")) {
            s.alpha = try number(cx, t, &i);
            // "greater than 0 and less than 1" (p.1068).
            try range(cx, line, s.alpha, 0, 1, true);
        } else if (eq(word, "varpenalty")) {
            s.varpenalty = try number(cx, t, &i);
            try range(cx, line, s.varpenalty, 0, 1, false);
        } else if (oneOf(word, &later_model_options)) {
            return gap(cx, line, "MODEL option {s} is not implemented (STAT-ADAPTIVEREG-003/-004)", .{word});
        } else return invalid(cx, t, i);
    }
}

fn parseDetails(cx: proc.ProcCtx, t: []const lex.Token, i: *usize, s: *Spec) diag.Error!void {
    i.* += 1;
    if (!at(t, i.*, .eq)) {
        s.details = .{ .bases = true, .bwdsummary = true, .fwdsummary = true, .fwdparams = true };
        return;
    }
    i.* += 1;
    const paren = at(t, i.*, .lparen);
    if (paren) i.* += 1;
    var any = false;
    while (at(t, i.*, .name)) {
        const w = t[i.*].text;
        if (eq(w, "bases")) s.details.bases = true else if (eq(w, "bwdsummary")) s.details.bwdsummary = true else if (eq(w, "fwdsummary")) s.details.fwdsummary = true else if (eq(w, "fwdparams")) s.details.fwdparams = true else if (!paren and any) break else return invalid(cx, t, i.*);
        any = true;
        i.* += 1;
        if (!paren) break;
    }
    if (!any) return invalid(cx, t, i.*);
    if (paren) {
        if (!at(t, i.*, .rparen)) return invalid(cx, t, i.*);
        i.* += 1;
    }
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
        } else if (eq(word, "details")) {
            try parseDetails(cx, t, &i, &s);
        } else if (eq(word, "namelen")) {
            const v = try integer(cx, t, &i);
            try range(cx, line, v, 20, 200, false);
            s.namelen = @intFromFloat(v);
        } else if (eq(word, "nloptions")) {
            // Optimization settings for the generalized linear model fits
            // (DIST= other than normal, STAT-ADAPTIVEREG-003/-004); kept
            // verbatim, they do not enter the default normal fit.
            if (!at(t, i + 1, .lparen)) return invalid(cx, t, i + 1);
            const close = proc.skipParen(t, i + 1);
            s.nloptions = t[i + 2 .. close - 1];
            i = close;
        } else if (eq(word, "selfuzz") or eq(word, "selectfuzz")) {
            s.selfuzz = try number(cx, t, &i);
        } else if (eq(word, "singular") or eq(word, "epsilon")) {
            s.singular = try number(cx, t, &i);
        } else if (eq(word, "nothreads")) {
            s.nthreads = 1;
            i += 1;
        } else if (eq(word, "nthreads")) {
            const v = try integer(cx, t, &i);
            try minimum(cx, line, v, 0);
            s.nthreads = @intFromFloat(@min(v, 1e6));
        } else if (eq(word, "seed")) {
            const v = try integer(cx, t, &i);
            s.seed = @intFromFloat(std.math.clamp(v, -1e15, 1e15));
        } else if (eq(word, "plots") or eq(word, "plot")) {
            return gap(cx, line, "PLOTS= graphs are not implemented (STAT-ADAPTIVEREG-009)", .{});
        } else if (eq(word, "testdata") or eq(word, "valdata")) {
            return gap(cx, line, "{s}= is not implemented (STAT-ADAPTIVEREG-005)", .{word});
        } else if (eq(word, "outdesign")) {
            return gap(cx, line, "OUTDESIGN= is not implemented (STAT-ADAPTIVEREG-007)", .{});
        } else return invalid(cx, t, i);
    }
    if (!at(t, i, .semicolon)) return invalid(cx, t, i);
    const raw = (if (name) |n| cx.lib.find(n) else proc.lastDataset(cx.lib)) orelse {
        if (name) |n| {
            const upper = try std.ascii.allocUpperString(cx.arena, n);
            if (std.mem.indexOfScalar(u8, upper, '.') == null) return cx.diags.fail(error.ParseError, lineOf(t, 0), "File WORK.{s}.DATA does not exist.", .{upper});
            return cx.diags.fail(error.ParseError, lineOf(t, 0), "File {s}.DATA does not exist.", .{upper});
        }
        return cx.diags.fail(error.ParseError, lineOf(t, 0), "PROC ADAPTIVEREG: input dataset not found", .{});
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
    var bys: by.Statements = .{};
    var model: ?[2]usize = null;
    var classes: std.ArrayList(usize) = .empty;
    var weight_seen = false;
    var freq_seen = false;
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
        // "The SCORE statement can appear multiple times; all other
        // statements can appear only once" (p.1055). SAS: "ERROR: Only one
        // MODEL statement is allowed." (likewise WEIGHT, FREQ, BY).
        if (kw(t, i, "model")) {
            if (model != null) return cx.diags.fail(error.ParseError, line, "Only one MODEL statement is allowed.", .{});
            model = .{ i, end };
        } else if (kw(t, i, "class")) {
            // SAS: "ERROR: CLASS statement must precede the MODEL statement."
            if (model != null) return cx.diags.fail(error.ParseError, line, "CLASS statement must precede the MODEL statement.", .{});
            if (end == i + 1) return invalid(cx, t, end);
            for (i + 1..end) |j| {
                if (at(t, j, .slash) or at(t, j, .lparen)) return gap(cx, t[j].line, "CLASS statement options are not implemented (STAT-ADAPTIVEREG-003)", .{});
                const c = try column(cx, ds, t, j);
                // Several CLASS statements accumulate (reference run).
                if (std.mem.indexOfScalar(usize, classes.items, c) == null) try classes.append(cx.arena, c);
            }
        } else if (kw(t, i, "weight") or kw(t, i, "freq")) {
            const is_weight = kw(t, i, "weight");
            const seen = if (is_weight) &weight_seen else &freq_seen;
            if (seen.*) return cx.diags.fail(error.ParseError, line, "Only one {s} statement is allowed.", .{if (is_weight) "WEIGHT" else "FREQ"});
            seen.* = true;
            if (end != i + 2) return invalid(cx, t, i + 2);
            const c = try numericRole(cx, ds, t, i + 1);
            if (is_weight) s.weight = c else s.freq = c;
        } else if (kw(t, i, "by")) {
            if (bys.lists.items.len > 0) return cx.diags.fail(error.ParseError, line, "Only one BY statement is allowed.", .{});
            var j = i;
            try bys.read(cx.arena, t, &j);
        } else if (kw(t, i, "format")) {
            return gap(cx, line, "FORMAT statement (formatted CLASS levels) is not implemented", .{});
        } else if (at(t, i, .name) and oneOf(t[i].text, &later_statements)) {
            return gap(cx, line, "{s} statement is not implemented (STAT-ADAPTIVEREG-005..007)", .{t[i].text});
        } else if (at(t, i, .name) and !kw(t, i, "x") and parser.isMidStepSkippable(t[i].text)) {
            try parser.noteUnexecuted(cx.diags, t[i..end]);
        } else if (!kw(t, i, "where")) return invalid(cx, t, i);
        i = end + 1;
    }
    const m = model orelse return cx.diags.fail(error.ParseError, 0, "A MODEL statement is required.", .{});
    s.classes = classes.items;
    try parseModel(cx, ds, t, m[0], m[1], s.classes, &s);
    const pb = try bys.resolve(cx.arena, ds, cx.diags);
    const cols = try cx.arena.alloc(usize, pb.names.len);
    for (pb.names, 0..) |n, k| cols[k] = ds.indexOf(n).?;
    s.by_cols = cols;
    s.by_desc = pb.desc;
    s.notsorted = pb.notsorted;
    return s;
}

pub const Exclusion = enum { missing_response, missing_weight, nonpositive_weight, missing_freq, small_freq, missing_explanatory };
pub const Status = union(enum) { used, excluded: Exclusion };
pub const ClassVariable = struct {
    column: usize,
    labels: []const []const u8,
};
pub const Selected = struct {
    status: []const Status,
    read: usize,
    used: usize = 0,
    /// Integer parts of the nonmissing FREQ values, all rows / used rows.
    freq_read: f64 = 0,
    freq_used: f64 = 0,
    /// A negative FREQ value was read (its "Sum of Frequencies Read"
    /// contribution is not verified).
    negative_freq: bool = false,
    classes: []const ClassVariable = &.{},
    /// A CLASS level occurs only in excluded rows (whether SAS lists it is
    /// not verified).
    level_only_excluded: bool = false,
    first: ?[]const Value = null,
};

/// Observation selection, p.1079 and p.1064/p.1074 with the reference runs:
/// a missing response, a missing or nonpositive WEIGHT and a missing FREQ or
/// one below 1 exclude the observation; a FREQ value counts by its integer
/// part. A missing explanatory value keeps the observation (it forms its own
/// missing-indicator basis) unless MODEL / NOMISS is given. "Sum of
/// Frequencies Read" adds the integer parts of every nonmissing FREQ value,
/// the zero ones included (reference: 13 read / 9 used).
pub fn select(a: A, ds: *const Dataset, s: Spec, rows: []const []const Value) diag.Error!Selected {
    const status = try a.alloc(Status, rows.len);
    const mask = try a.alloc(bool, rows.len);
    const all = try a.alloc(bool, rows.len);
    @memset(all, true);
    var sel: Selected = .{ .status = status, .read = rows.len, .first = if (rows.len > 0) rows[0] else null };
    for (rows, status, mask) |row, *st, *keep| {
        if (s.freq) |f| if (!selection.missing(row[f])) {
            const n = @trunc(row[f].num);
            if (n < 0) sel.negative_freq = true;
            sel.freq_read += n;
        };
        st.* = blk: {
            if (selection.missing(row[s.response])) break :blk .{ .excluded = .missing_response };
            if (s.weight) |w| {
                if (selection.missing(row[w])) break :blk .{ .excluded = .missing_weight };
                if (!(row[w].num > 0)) break :blk .{ .excluded = .nonpositive_weight };
            }
            if (s.freq) |f| {
                if (selection.missing(row[f])) break :blk .{ .excluded = .missing_freq };
                if (!(row[f].num >= 1)) break :blk .{ .excluded = .small_freq };
            }
            if (s.nomiss) for (s.effects) |e| if (selection.missing(row[e])) break :blk .{ .excluded = .missing_explanatory };
            break :blk .used;
        };
        keep.* = st.* == .used;
        if (keep.*) {
            sel.used += 1;
            if (s.freq) |f| sel.freq_used += @trunc(row[f].num);
        }
    }
    var classes: std.ArrayList(ClassVariable) = .empty;
    for (s.classes) |col| {
        // Missing CLASS values never form a level (reference: an included
        // observation with a missing CLASS value, levels "1 2").
        const levels = try class_levels.build(a, ds, rows, col, .{ .order = .formatted, .include_rows = mask });
        const every = try class_levels.build(a, ds, rows, col, .{ .order = .formatted, .include_rows = all });
        if (every.levels.len != levels.levels.len) sel.level_only_excluded = true;
        const labels = try a.alloc([]const u8, levels.levels.len);
        for (levels.levels, labels) |level, *label| label.* = std.mem.trim(u8, level.label, " ");
        try classes.append(a, .{ .column = col, .labels = labels });
    }
    sel.classes = classes.items;
    return sel;
}

pub fn plan(cx: proc.ProcCtx, s: Spec) diag.Error![]Selected {
    const slices = try by.checkedSlices(cx.arena, s.input.ds, s.by_cols, s.by_desc, s.notsorted, cx.diags);
    const groups = try cx.arena.alloc(Selected, slices.len);
    for (slices, groups) |slice, *group| group.* = try select(cx.arena, s.input.ds, s, slice.rows);
    return groups;
}

/// Why the verified preliminary listing cannot be rendered for this group,
/// or null when it can. Each entry is a case no reference run has settled.
pub fn unverifiedListing(s: Spec, sel: Selected) ?[]const u8 {
    if (sel.negative_freq) return "a negative FREQ value";
    if (sel.level_only_excluded) return "a CLASS level that occurs only in excluded observations";
    if (s.nomiss) for (s.classes) |c| if (std.mem.indexOfScalar(usize, s.effects, c) == null) return "NOMISS with a CLASS variable outside the MODEL";
    if (s.maxbasis == null and s.written_effects != s.effects.len and 1 + 2 * s.written_effects > 21) return "the MAXBASIS= default with repeated MODEL effects";
    for (sel.classes) |cv| {
        var w: usize = 0;
        for (cv.labels) |l| w += l.len + 1;
        if (w > 100) return "wrapped Class Level Information values";
        if (cv.labels.len == 0) return "a CLASS variable without levels";
    }
    return null;
}

fn padRight(a: A, out: *Out, text: []const u8, width: usize) !void {
    try out.appendSlice(a, text);
    if (text.len < width) try out.appendNTimes(a, ' ', width - text.len);
}
fn padLeft(a: A, out: *Out, text: []const u8, width: usize) !void {
    if (text.len < width) try out.appendNTimes(a, ' ', width - text.len);
    try out.appendSlice(a, text);
}
fn centered(a: A, out: *Out, title: []const u8, width: usize) !void {
    if (title.len < width) try out.appendNTimes(a, ' ', (width - title.len) / 2);
    try out.appendSlice(a, title);
    try out.append(a, '\n');
}
/// Two-column label/value table, values left-aligned and padded to the
/// widest value (Model Information, Fit Controls).
fn pairs(a: A, out: *Out, title: []const u8, rows: []const [2][]const u8) !void {
    var lw: usize = 0;
    var vw: usize = 0;
    for (rows) |row| {
        lw = @max(lw, row[0].len);
        vw = @max(vw, row[1].len);
    }
    try centered(a, out, title, lw + 4 + vw);
    try out.append(a, '\n');
    for (rows) |row| {
        try padRight(a, out, row[0], lw + 4);
        try padRight(a, out, row[1], vw);
        try out.append(a, '\n');
    }
}

/// Model Information and Fit Controls, printed once per step (before the
/// first BY group when BY is used).
pub fn renderHeader(a: A, out: *Out, s: Spec) !void {
    const ds = s.input.ds;
    try out.appendSlice(a, "\nThe ADAPTIVEREG Procedure\n\n");
    const data_name = blk: {
        const upper = try std.ascii.allocUpperString(a, s.data_name);
        break :blk if (std.mem.indexOfScalar(u8, upper, '.') == null) try std.fmt.allocPrint(a, "WORK.{s}", .{upper}) else upper;
    };
    var info: std.ArrayList([2][]const u8) = .empty;
    try info.append(a, .{ "Data Set", data_name });
    try info.append(a, .{ "Response Variable", ds.columns.items[s.response].name });
    if (s.classes.len > 0) {
        var names: Out = .empty;
        for (s.classes, 0..) |c, k| {
            if (k > 0) try names.append(a, ' ');
            try names.appendSlice(a, ds.columns.items[c].name);
        }
        try info.append(a, .{ if (s.classes.len == 1) "Class Variable" else "Class Variables", names.items });
    }
    if (s.weight) |w| try info.append(a, .{ "Weight Variable", ds.columns.items[w].name });
    if (s.freq) |f| try info.append(a, .{ "Frequency Variable", ds.columns.items[f].name });
    try info.append(a, .{ "Distribution", "Normal" });
    try info.append(a, .{ "Link Function", "Identity" });
    try pairs(a, out, "Model Information", info.items);
    try out.appendSlice(a, "\n\n");
    const controls = [_][2][]const u8{
        .{ "Maximum Number of Bases", try std.fmt.allocPrint(a, "{d}", .{s.maxBases()}) },
        .{ "Maximum Order of Interaction", try std.fmt.allocPrint(a, "{d}", .{s.maxorder}) },
        .{ "Degrees of Freedom per Knot", try format.bestNum(a, s.dfperbasis) },
        .{ "Knot Separation Parameter", try format.bestNum(a, s.alpha) },
        .{ "Variable Parsimony Parameter", try format.bestNum(a, s.varpenalty) },
        .{ "Missing Value Handling", if (s.nomiss) "Omit" else "Include" },
    };
    try pairs(a, out, "Fit Controls", &controls);
}

/// The per-group tables that precede Fit Statistics. `by_line` is the BY
/// line ("name=value") or empty without BY.
pub fn renderGroup(a: A, out: *Out, s: Spec, sel: Selected, by_line: []const u8) !void {
    const ds = s.input.ds;
    if (by_line.len > 0) {
        try out.print(a, "\n{s}\n\nThe ADAPTIVEREG Procedure\n\n", .{by_line});
    } else try out.appendSlice(a, "\n\n");
    if (sel.classes.len > 0) {
        var name_width: usize = 5;
        var values_width: usize = 6;
        const texts = try a.alloc([]const u8, sel.classes.len);
        for (sel.classes, texts) |cv, *text| {
            name_width = @max(name_width, ds.columns.items[cv.column].name.len);
            text.* = try std.mem.join(a, " ", cv.labels);
            values_width = @max(values_width, text.len);
        }
        try centered(a, out, "Class Level Information", name_width + 14 + values_width);
        try out.appendSlice(a, " \n");
        try padRight(a, out, "Class", name_width);
        try out.appendSlice(a, "    Levels    ");
        try padRight(a, out, "Values", values_width);
        try out.appendSlice(a, "\n\n");
        for (sel.classes, texts) |cv, text| {
            try padRight(a, out, ds.columns.items[cv.column].name, name_width);
            try out.print(a, "{d:>10}    ", .{cv.labels.len});
            try padRight(a, out, text, values_width);
            try out.append(a, '\n');
        }
        try out.appendSlice(a, "\n\n");
    }
    try out.print(a, "Number of Observations Read{d:>12}\nNumber of Observations Used{d:>12}\n", .{ sel.read, sel.used });
    if (s.freq != null) try out.print(a, "Sum of Frequencies Read    {d:>12}\nSum of Frequencies Used    {d:>12}\n", .{ sel.freq_read, sel.freq_used });
    try out.appendSlice(a, "\n\n");
}

pub fn run(cx: proc.ProcCtx, out: *Out, t: []const lex.Token) diag.Error!void {
    const s = try parse(cx, t);
    if (s.effects.len == 0) try cx.diags.note(0, "No effects are specified in the MODEL statement. The ADAPTIVEREG procedure fits an intercept-only model.", .{});
    const groups = try plan(cx, s);
    try renderHeader(cx.arena, out, s);
    for (groups) |g| {
        if (g.used == 0) {
            if (s.by_cols.len > 0) return gap(cx, 0, "a BY group without valid observations is not verified against SAS output", .{});
            try cx.diags.report(.err, 0, "No valid observations due either to missing values in the response, explanatory, offset, frequency, or weight variable, or to invalid frequency or weight values.", .{});
            return cx.diags.fail(error.ParseError, 0, "Aborting modeling because of problems with input data.", .{});
        }
        if (unverifiedListing(s, g)) |why| return gap(cx, 0, "{s} is not verified against SAS output", .{why});
        var by_line: Out = .empty;
        if (s.by_cols.len > 0) if (g.first) |row| try by.appendLine(cx.arena, &by_line, s.input.ds, row, s.by_cols);
        try renderGroup(cx.arena, out, s, g, std.mem.trim(u8, by_line.items, "\n"));
        // ponytail: the fit is the next ticket. The dispatcher discards the
        // body on error, so no preliminary table reaches the listing alone.
        return gap(cx, 0, "the adaptive regression spline fit (Fit Statistics, selected model, ANOVA decomposition, variable importance) is not implemented (STAT-ADAPTIVEREG-002)", .{});
    }
    return gap(cx, 0, "the adaptive regression spline fit is not implemented (STAT-ADAPTIVEREG-002)", .{});
}

test {
    _ = @import("adaptivereg_tests.zig");
}
