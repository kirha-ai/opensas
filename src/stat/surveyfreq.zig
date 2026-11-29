//! PROC SURVEYFREQ declarations, variable roles, observation selection and the
//! default listing of one two-way crosstabulation under Taylor-series variance
//! estimation, SAS/STAT 15.4 physical pp.9587-9602, 9626-9633 and 9660-9663:
//! Data Summary, then frequency, weighted frequency with its standard
//! deviation, percent with its standard error and (ROW) row percent with its
//! standard error. Every other documented feature is a D-009 gap (rc 2)
//! raised before any listing text exists, so a partial page can never be
//! taken for a full analysis.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const parser = @import("../parser.zig");
const lex = @import("../lexer.zig");
const format = @import("../format.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Value = @import("../value.zig").Value;
const by = @import("by_groups.zig");
const lists = @import("variable_lists.zig");
pub const design = @import("surveyfreq_design.zig");
const A = std.mem.Allocator;
const eq = std.ascii.eqlIgnoreCase;
const Out = std.ArrayList(u8);

pub const Request = struct { row: usize, col: ?usize, line: usize };

pub const Spec = struct {
    input: proc.ProcInput,
    roles: design.Roles = .{},
    requests: []const Request = &.{},
    /// TABLES options of the single supported statement.
    row_percent: bool = false,
    chisq: bool = false,
    nosummary: bool = false,
    by_cols: []const usize = &.{},
    by_desc: []const bool = &.{},
    notsorted: bool = false,
    varheader: enum { name, label, namelabel } = .name,
    /// ORDER=DATA: levels in order of first appearance in the input.
    order_data: bool = false,
    /// ORDER=FREQ: descending frequency, ties in order of first appearance.
    order_freq: bool = false,
    /// ORDER=FORMATTED: ascending formatted text.
    order_formatted: bool = false,
    /// VARMETHOD=TAYLOR given explicitly (REPWEIGHTS is then an error).
    taylor_explicit: bool = false,
    /// FORMAT statement pairs (over the attached formats).
    formats: []const proc.VarSpec = &.{},
    nomcar: bool = false,
    /// PAGE: the Data Summary and the table on separate pages.
    page: bool = false,
    /// STRATA / LIST: the Stratum Information table.
    strata_list: bool = false,
    /// RATE= / TOTAL= stratum-level data set (_RATE_ / _TOTAL_).
    fpc_table: ?struct { ds: *Dataset, rate: bool } = null,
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
    return cx.diags.fail(error.ParseError, lineOf(t, i), "PROC SURVEYFREQ: invalid statement or token {s}", .{if (i < t.len) t[i].text else "<end>"});
}
fn gap(cx: proc.ProcCtx, line: usize, comptime text: []const u8, args: anytype) diag.Error {
    return proc.failGap(cx.diags, line, "PROC SURVEYFREQ: " ++ text, args);
}
fn oneOf(name: []const u8, list: []const []const u8) bool {
    for (list) |v| if (eq(name, v)) return true;
    return false;
}

/// Documented TABLES options (Table 118.5) owned by SURVEYFREQ-008..019.
const later_table_options = [_][]const u8{ "agree", "alpha", "cl", "clwt", "column", "cov", "covwt", "cv", "cvwt", "ddf", "deff", "df", "expected", "kappa", "lrchisq", "nocellpercent", "nofreq", "nopercent", "noprint", "nosparse", "nostd", "nototal", "nowt", "or", "plots", "plot", "relrisk", "risk", "testp", "var", "varwt", "wchisq", "wllchisq", "wtfreq", "deviation", "stderr" };

fn number(cx: proc.ProcCtx, t: []const lex.Token, i: *usize) diag.Error!f64 {
    if (!at(t, i.*, .number)) return invalid(cx, t, i.*);
    const x = std.fmt.parseFloat(f64, t[i.*].text) catch return invalid(cx, t, i.*);
    i.* += 1;
    return x;
}

fn roleColumns(cx: proc.ProcCtx, ds: *const Dataset, t: []const lex.Token, start: usize, end: usize, what: []const u8) diag.Error![]const usize {
    var cols: std.ArrayList(usize) = .empty;
    var j = start;
    while (j < end) {
        if (at(t, j, .slash)) return gap(cx, t[j].line, "{s} statement options are not implemented", .{what});
        const line = t[j].line;
        const names = try lists.next(cx.arena, ds, t[0..end], &j, cx.diags);
        for (names) |n| try cols.append(cx.arena, ds.indexOf(n) orelse return cx.diags.fail(error.ParseError, line, "Variable {s} not found.", .{n}));
    }
    if (cols.items.len == 0) return invalid(cx, t, end);
    return cols.items;
}

pub fn parse(cx: proc.ProcCtx, t: []const lex.Token) diag.Error!Spec {
    var s: Spec = .{ .input = undefined };
    var name: ?[]const u8 = null;
    var qualified: ?usize = null;
    var i: usize = 2;
    while (i < t.len and !at(t, i, .semicolon) and !at(t, i, .eof)) {
        if (!at(t, i, .name)) return invalid(cx, t, i);
        const word = t[i].text;
        const valued = at(t, i + 1, .eq);
        if (eq(word, "data") and valued) {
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
        } else if (eq(word, "missing") and !valued) {
            s.roles.missing = true;
            i += 1;
        } else if (eq(word, "nosummary") and !valued) {
            s.nosummary = true;
            i += 1;
        } else if (eq(word, "nomcar") and !valued) {
            s.nomcar = true;
            i += 1;
        } else if (eq(word, "page") and !valued) {
            s.page = true;
            i += 1;
        } else if (eq(word, "order") and valued) {
            if (!at(t, i + 2, .name)) return invalid(cx, t, i + 2);
            const v = t[i + 2].text;
            if (eq(v, "data")) s.order_data = true else if (eq(v, "freq")) s.order_freq = true else if (eq(v, "formatted")) s.order_formatted = true;
            if (!oneOf(v, &.{ "internal", "data", "freq", "formatted" })) return invalid(cx, t, i + 2);
            i += 3;
        } else if (eq(word, "varheader") and valued) {
            if (!at(t, i + 2, .name)) return invalid(cx, t, i + 2);
            const v = t[i + 2].text;
            s.varheader = if (eq(v, "name")) .name else if (eq(v, "label")) .label else if (eq(v, "namelabel")) .namelabel else return invalid(cx, t, i + 2);
            i += 3;
        } else if (eq(word, "varmethod") and valued) {
            if (!at(t, i + 2, .name)) return invalid(cx, t, i + 2);
            const v = t[i + 2].text;
            if (oneOf(v, &.{ "brr", "jackknife", "jk", "bootstrap" })) return gap(cx, t[i].line, "VARMETHOD={s} is not implemented", .{v});
            if (!eq(v, "taylor")) return invalid(cx, t, i + 2);
            i += 3;
            // SAS-verified: TAYLOR has no method-options (Table 118.2);
            // `taylor()` / `taylor(dfadj)` is ERROR 22-322, the step stops.
            if (at(t, i, .lparen)) return cx.diags.fail(error.ParseError, t[i].line, "PROC SURVEYFREQ: syntax error: VARMETHOD=TAYLOR takes no method-options", .{});
            s.taylor_explicit = true;
        } else if (oneOf(word, &.{ "rate", "r", "total", "n" }) and valued) {
            const is_rate = eq(word[0..1], "r");
            // RATE= and TOTAL= cannot both be specified (p.9596).
            if (s.roles.fpc != .none or s.fpc_table != null) return cx.diags.fail(error.ParseError, t[i].line, "PROC SURVEYFREQ: only one of the RATE= and TOTAL= options can be specified", .{});
            if (at(t, i + 2, .name)) {
                var dname = t[i + 2].text;
                i += 3;
                if (at(t, i, .dot) and at(t, i + 1, .name)) {
                    dname = try std.fmt.allocPrint(cx.arena, "{s}.{s}", .{ dname, t[i + 1].text });
                    i += 2;
                }
                if (at(t, i, .lparen)) return gap(cx, t[i].line, "data set options on {s}= are not implemented", .{word});
                const fds = cx.lib.find(dname) orelse return cx.diags.fail(error.ParseError, t[i - 1].line, "PROC SURVEYFREQ: {s}= data set {s} not found", .{ word, dname });
                s.fpc_table = .{ .ds = fds, .rate = is_rate };
                continue;
            }
            i += 2;
            const x = try number(cx, t, &i);
            if (is_rate) {
                // Proportions in (0,1), percentages in [1,100]; 1 means 100%.
                if (!(x > 0 and x <= 100)) return cx.diags.fail(error.ParseError, t[i - 1].line, "PROC SURVEYFREQ: RATE= must be a positive number not above 100", .{});
                s.roles.fpc = .{ .rate = if (x == 1) 1 else if (x > 1) x / 100 else x };
            } else {
                if (!(x > 0)) return cx.diags.fail(error.ParseError, t[i - 1].line, "PROC SURVEYFREQ: TOTAL= must be a positive number", .{});
                s.roles.fpc = .{ .total = x };
            }
        } else return invalid(cx, t, i);
    }
    if (!at(t, i, .semicolon)) return invalid(cx, t, i);
    const raw = (if (name) |n| cx.lib.find(n) else proc.lastDataset(cx.lib)) orelse return cx.diags.fail(error.ParseError, 0, "PROC SURVEYFREQ: input dataset not found", .{});
    var folded: std.ArrayList(lex.Token) = .empty;
    if (qualified) |q| {
        try folded.appendSlice(cx.arena, t[0..q]);
        try folded.append(cx.arena, .{ .tag = .name, .text = name.?, .line = t[q].line });
        try folded.appendSlice(cx.arena, t[q + 3 ..]);
    }
    s.input = try proc.procInputObs(cx.arena, raw, if (qualified != null) folded.items else t, cx.diags);
    const ds = s.input.ds;
    var bys: by.Statements = .{};
    var requests: std.ArrayList(Request) = .empty;
    var tables_seen = false;
    var weight_seen = false;
    var formats: std.ArrayList(proc.VarSpec) = .empty;
    var labels: std.ArrayList(LabelSet) = .empty;
    i += 1;
    while (i < t.len and !at(t, i, .eof)) {
        if (at(t, i, .semicolon)) {
            i += 1;
            continue;
        }
        var end = i;
        while (end < t.len and !at(t, end, .semicolon) and !at(t, end, .eof)) end += 1;
        if (!at(t, end, .semicolon)) return invalid(cx, t, i);
        if (kw(t, i, "tables") or kw(t, i, "table")) {
            if (tables_seen) return gap(cx, t[i].line, "several TABLES statements are not implemented", .{});
            tables_seen = true;
            var j = i + 1;
            while (j < end and !at(t, j, .slash)) {
                if (at(t, j, .lparen)) return gap(cx, t[j].line, "grouped TABLES requests are not implemented", .{});
                if (!at(t, j, .name)) return invalid(cx, t, j);
                const first = ds.indexOf(t[j].text) orelse return cx.diags.fail(error.ParseError, t[j].line, "Variable {s} not found.", .{t[j].text});
                var req: Request = .{ .row = first, .col = null, .line = t[j].line };
                j += 1;
                if (at(t, j, .star)) {
                    if (at(t, j + 1, .lparen)) return gap(cx, t[j].line, "grouped TABLES requests are not implemented", .{});
                    if (!at(t, j + 1, .name) or j + 1 >= end) return invalid(cx, t, j + 1);
                    req.col = ds.indexOf(t[j + 1].text) orelse return cx.diags.fail(error.ParseError, t[j].line, "Variable {s} not found.", .{t[j + 1].text});
                    j += 2;
                    if (at(t, j, .star)) return gap(cx, t[j].line, "multiway TABLES requests are not implemented", .{});
                } else if (at(t, j, .minus) or at(t, j, .colon)) return gap(cx, t[j].line, "variable lists in TABLES requests are not implemented", .{});
                try requests.append(cx.arena, req);
            }
            if (requests.items.len == 0) return invalid(cx, t, j);
            if (at(t, j, .slash)) {
                j += 1;
                if (j == end) return invalid(cx, t, j);
                while (j < end) : (j += 1) {
                    if (!at(t, j, .name)) return invalid(cx, t, j);
                    const o = t[j].text;
                    if (at(t, j + 1, .lparen) or at(t, j + 1, .eq)) {
                        if (!oneOf(o, &later_table_options) and !oneOf(o, &.{ "row", "chisq" })) return invalid(cx, t, j);
                        return gap(cx, t[j].line, "TABLES option {s} with a value or suboptions is not implemented", .{o});
                    }
                    if (eq(o, "row")) s.row_percent = true else if (eq(o, "chisq")) s.chisq = true else if (oneOf(o, &later_table_options)) {
                        return gap(cx, t[j].line, "TABLES option {s} is not implemented", .{o});
                    } else return invalid(cx, t, j);
                }
            }
        } else if (kw(t, i, "weight")) {
            // Only the first WEIGHT statement is used (p.9627).
            if (end != i + 2) return invalid(cx, t, i + 2);
            const c = ds.indexOf(t[i + 1].text) orelse return cx.diags.fail(error.ParseError, t[i].line, "Variable {s} not found.", .{t[i + 1].text});
            if (ds.columns.items[c].type != .num) return cx.diags.fail(error.ParseError, t[i].line, "PROC SURVEYFREQ: WEIGHT variable {s} must be numeric", .{t[i + 1].text});
            if (!weight_seen) s.roles.weight = c;
            weight_seen = true;
        } else if (kw(t, i, "strata") or kw(t, i, "stratum")) {
            // SAS-verified (batched real-SAS run): several STRATA (or CLUSTER)
            // statements accumulate their variables, e.g. `strata school;
            // strata state;` gives the school x state strata.
            var stop = end;
            for (i + 1..end) |j| if (at(t, j, .slash)) {
                // LIST is the only STRATA option (p.9601).
                if (end != j + 2 or !kw(t, j + 1, "list")) return invalid(cx, t, j + 1);
                s.strata_list = true;
                stop = j;
                break;
            };
            s.roles.strata = try std.mem.concat(cx.arena, usize, &.{ s.roles.strata, try roleColumns(cx, ds, t, i + 1, stop, "STRATA") });
        } else if (kw(t, i, "cluster") or kw(t, i, "clusters")) {
            s.roles.clusters = try std.mem.concat(cx.arena, usize, &.{ s.roles.clusters, try roleColumns(cx, ds, t, i + 1, end, "CLUSTER") });
        } else if (kw(t, i, "repweights") or kw(t, i, "repweight")) {
            // SAS-verified checks before any analysis (rc 1): REPWEIGHTS
            // with VARMETHOD=TAYLOR, character variables, missing or
            // negative values (without NEGATIVE). The replication variance
            // itself (default VARMETHOD=JACKKNIFE) is STAT-SURVEYFREQ-007/-005.
            const line = t[i].line;
            var stop = end;
            for (i + 1..end) |j| if (at(t, j, .slash)) {
                stop = j;
                break;
            };
            const cols = try roleColumns(cx, ds, t, i + 1, stop, "REPWEIGHTS");
            if (s.taylor_explicit) return cx.diags.fail(error.ParseError, line, "PROC SURVEYFREQ: The REPWEIGHTS statement is not used with VARMETHOD=TAYLOR.", .{});
            for (cols) |c| if (ds.columns.items[c].type != .num) return cx.diags.fail(error.ParseError, line, "PROC SURVEYFREQ: Variable {s} in list does not match type prescribed for this list.", .{ds.columns.items[c].name});
            var negative = false;
            for (@min(stop + 1, end)..end) |j| if (kw(t, j, "negative") or kw(t, j, "neg")) {
                negative = true;
            };
            if (!negative) for (cols) |c| for (ds.rows.items) |row| {
                const x = row[c].num;
                if (std.math.isNan(x) or x < 0) return cx.diags.fail(error.ParseError, line, "PROC SURVEYFREQ: The REPWEIGHTS variable {s} contains missing or negative values.", .{ds.columns.items[c].name});
            };
            return gap(cx, line, "REPWEIGHTS statement (replication variance estimation, STAT-SURVEYFREQ-007) is not implemented", .{});
        } else if (kw(t, i, "by")) {
            var j = i;
            try bys.read(cx.arena, t, &j);
        } else if (kw(t, i, "format")) {
            var j = i;
            try proc.parseProcFormat(cx.arena, t[0 .. end + 1], &j, &formats);
        } else if (kw(t, i, "label")) {
            try labelStmt(cx, ds, raw.name, t, i + 1, end, &labels);
        } else if (at(t, i, .name) and !kw(t, i, "x") and parser.isMidStepSkippable(t[i].text)) {
            try parser.noteUnexecuted(cx.diags, t[i..end]);
        } else if (!kw(t, i, "where")) return invalid(cx, t, i);
        i = end + 1;
    }
    s.requests = requests.items;
    s.formats = formats.items;
    if (labels.items.len > 0) s.input.ds = try withLabels(cx.arena, ds, labels.items);
    const pb = try bys.resolve(cx.arena, ds, cx.diags);
    const cols = try cx.arena.alloc(usize, pb.names.len);
    for (pb.names, 0..) |n, k| cols[k] = ds.indexOf(n).?;
    s.by_cols = cols;
    s.by_desc = pb.desc;
    s.notsorted = pb.notsorted;
    return s;
}

const LabelSet = struct { col: usize, text: []const u8 };

/// LABEL var='text' ... (SAS 9.4 batched run, 2026-11-29): the labels replace
/// data set labels for this step (the last of several LABEL statements wins)
/// and show where labels show: VARHEADER=LABEL/NAMELABEL headers and table
/// titles, and the BY line. An unknown variable is a WARNING. ponytail:
/// only quoted labels; unquoted label text is a loud gap.
fn labelStmt(cx: proc.ProcCtx, ds: *const Dataset, member: []const u8, t: []const lex.Token, start: usize, end: usize, out: *std.ArrayList(LabelSet)) diag.Error!void {
    if (start == end) return invalid(cx, t, start);
    var j = start;
    while (j < end) : (j += 3) {
        if (!at(t, j, .name)) return invalid(cx, t, j);
        if (!at(t, j + 1, .eq)) return invalid(cx, t, j + 1);
        if (j + 2 >= end or !at(t, j + 2, .string)) return gap(cx, t[j].line, "a LABEL statement with unquoted or empty label text is not implemented", .{});
        if (ds.indexOf(t[j].text)) |c| {
            try out.append(cx.arena, .{ .col = c, .text = t[j + 2].text });
        } else {
            const up = try std.ascii.allocUpperString(cx.arena, member);
            const qualified = if (std.mem.indexOfScalar(u8, up, '.') != null) up else try std.fmt.allocPrint(cx.arena, "WORK.{s}", .{up});
            try cx.diags.warnStatus(t[j].line, "Variable {s} not found in data set {s}.", .{ try std.ascii.allocUpperString(cx.arena, t[j].text), qualified });
        }
    }
}

/// A view of `ds` (rows shared, columns copied) carrying the step's labels.
fn withLabels(a: A, ds: *Dataset, labels: []const LabelSet) !*Dataset {
    const view = try a.create(Dataset);
    view.* = ds.*;
    const cols = try a.dupe(@TypeOf(ds.columns.items[0]), ds.columns.items);
    for (labels) |l| cols[l.col].label = l.text;
    view.columns = .{ .items = cols, .capacity = cols.len };
    return view;
}

/// One table entry; index R (or C) is the row (or column) total.
pub const Cell = struct {
    count: usize = 0,
    wfreq: f64 = 0,
    sd_wfreq: f64 = 0,
    /// Percent of the table total and its standard error (both in percent).
    pct: f64 = 0,
    se_pct: f64 = 0,
    /// Percent of the row total and its standard error (both in percent).
    row_pct: f64 = 0,
    se_row_pct: f64 = 0,
};

pub const Table = struct {
    row_levels: []const f64,
    col_levels: []const f64,
    /// (R+1) x (C+1), row-major.
    cells: []const Cell,
    /// Observations of the design dropped for a missing TABLES value.
    missing: usize,
    used: usize,
    total: f64,
    pub fn at(self: Table, r: usize, c: usize) Cell {
        return self.cells[r * (self.col_levels.len + 1) + c];
    }
};

/// A missing TABLES value (MISSING option) is one level, ordered first.
fn sameLevel(x: f64, y: f64) bool {
    return x == y or (std.math.isNan(x) and std.math.isNan(y));
}
fn levelLess(_: void, x: f64, y: f64) bool {
    if (std.math.isNan(x)) return !std.math.isNan(y);
    return !std.math.isNan(y) and x < y;
}
fn levelIndex(levels: []const f64, x: f64) usize {
    var k: usize = 0;
    while (!sameLevel(levels[k], x)) k += 1;
    return k;
}
fn hasLevel(levels: []const f64, x: f64) bool {
    for (levels) |l| if (sameLevel(l, x)) return true;
    return false;
}
fn sd(v: f64) f64 {
    if (std.math.isNan(v)) return v;
    return @sqrt(@max(v, 0));
}

/// Two-way table estimates, pp.9641-9646. With w the weights and d the 0/1
/// membership of an observation in a cell:
///   total      N^ = sum w d,                linearized value w d
///   proportion P^ = N^ / N^..,              linearized value w (d - P^) / N^..
///   row prop.  P^r = N^rc / N^r.,           linearized value w (d - P^r d_r) / N^r.
/// each variance being the Taylor-series between-PSU variance of the total of
/// its linearized values. Levels are ascending by internal value; an
/// observation with a missing TABLES value is left out of the table (p.9631).
pub fn tabulate(a: A, d: design.Design, rows: []const []const Value, row_col: usize, col_col: usize, missing_levels: bool) !Table {
    var rl: std.ArrayList(f64) = .empty;
    var cl: std.ArrayList(f64) = .empty;
    var missing: usize = 0;
    const live = try a.alloc(bool, d.kept.len);
    for (d.kept, live) |r, *ok| {
        const x = rows[r][row_col].num;
        const y = rows[r][col_col].num;
        ok.* = missing_levels or (!std.math.isNan(x) and !std.math.isNan(y));
        if (!ok.*) {
            missing += 1;
            continue;
        }
        if (!hasLevel(rl.items, x)) try rl.append(a, x);
        if (!hasLevel(cl.items, y)) try cl.append(a, y);
    }
    std.mem.sort(f64, rl.items, {}, levelLess);
    std.mem.sort(f64, cl.items, {}, levelLess);
    const R = rl.items.len;
    const C = cl.items.len;
    const ri = try a.alloc(usize, d.kept.len);
    const ci = try a.alloc(usize, d.kept.len);
    var total: f64 = 0;
    for (d.kept, live, ri, ci, d.weight) |r, ok, *x, *y, w| {
        if (!ok) continue;
        x.* = levelIndex(rl.items, rows[r][row_col].num);
        y.* = levelIndex(cl.items, rows[r][col_col].num);
        total += w;
    }
    const cells = try a.alloc(Cell, (R + 1) * (C + 1));
    const z = try a.alloc(f64, d.kept.len);
    const member = try a.alloc(f64, d.kept.len);
    const row_w = try a.alloc(f64, R + 1);
    for (0..R + 1) |r| {
        // The row totals come first: cells of the row need N^r..
        var c = C + 1;
        while (c > 0) {
            c -= 1;
            var cell: Cell = .{};
            for (live, ri, ci, d.weight, member) |ok, x, y, w, *m| {
                m.* = if (ok and (r == R or x == r) and (c == C or y == c)) 1 else 0;
                if (m.* == 1) {
                    cell.count += 1;
                    cell.wfreq += w;
                }
            }
            if (c == C) row_w[r] = cell.wfreq;
            if (cell.count == 0) {
                // SAS-verified: a zero-frequency cell (shown by default,
                // p.9612 NOSPARSE) has missing estimates.
                const m = std.math.nan(f64);
                cell = .{ .wfreq = m, .sd_wfreq = m, .pct = m, .se_pct = m, .row_pct = m, .se_row_pct = m };
                cells[r * (C + 1) + c] = cell;
                continue;
            }
            for (z, member, d.weight) |*v, m, w| v.* = w * m;
            cell.sd_wfreq = sd(try design.variance(a, d, z));
            const p = cell.wfreq / total;
            cell.pct = 100 * p;
            if (r < R or c < C) {
                for (z, member, d.weight, live) |*v, m, w, ok| v.* = if (ok) w * (m - p) / total else 0;
                cell.se_pct = 100 * sd(try design.variance(a, d, z));
            }
            if (r < R) {
                const pr = cell.wfreq / row_w[r];
                cell.row_pct = 100 * pr;
                if (c < C) {
                    for (z, member, d.weight, live, ri) |*v, m, w, ok, x| v.* = if (ok and x == r) w * (m - pr) / row_w[r] else 0;
                    cell.se_row_pct = 100 * sd(try design.variance(a, d, z));
                }
            }
            cells[r * (C + 1) + c] = cell;
        }
    }
    return .{ .row_levels = rl.items, .col_levels = cl.items, .cells = cells, .missing = missing, .used = d.kept.len - missing, .total = total };
}

pub const RaoScott = struct {
    pearson: f64,
    correction: f64,
    /// False when the correction is not positive: the test is not computed.
    positive: bool,
    df: usize,
    den_df: usize,
};

/// First-order Rao-Scott ingredients for a two-way table, pp.9662-9664:
/// Q_P = (n / N^) sum (N^rc - E_rc)^2 / E_rc with E_rc = N^r. N^.c / N^, and
/// D = [sum_rc (1 - P^rc) Deff(P^rc) - sum_r (1 - P^r.) Deff(P^r.)
///      - sum_c (1 - P^.c) Deff(P^.c)] / ((R-1)(C-1)),
/// Deff(P) = Var(P) / (P (1 - P) / (n - 1)). Null when an estimated
/// proportion is 0 or 1 (a design effect is then undefined).
pub fn raoScott(d: design.Design, tb: Table) ?RaoScott {
    const R = tb.row_levels.len;
    const C = tb.col_levels.len;
    if (R < 2 or C < 2) return null;
    const n: f64 = @floatFromInt(tb.used);
    var q: f64 = 0;
    var plus: f64 = 0;
    var minus: f64 = 0;
    for (0..R + 1) |r| for (0..C + 1) |c| {
        if (r == R and c == C) continue;
        const cell = tb.at(r, c);
        const p = cell.pct / 100;
        if (!(p > 0 and p < 1)) return null;
        const term = (1 - p) * (cell.se_pct / 100) * (cell.se_pct / 100) / (p * (1 - p) / (n - 1));
        if (r < R and c < C) {
            plus += term;
            const e = tb.at(r, C).wfreq * tb.at(R, c).wfreq / tb.total;
            q += (cell.wfreq - e) * (cell.wfreq - e) / e;
        } else minus += term;
    };
    const df = (R - 1) * (C - 1);
    const correction = (plus - minus) / @as(f64, @floatFromInt(df));
    // ponytail: analytically the correction is exactly zero when cell
    // proportions are a fixed share of their margin in every PSU; a relative
    // 1e-9 guard keeps the floating-point residue of that case "not positive".
    return .{ .pearson = n / tb.total * q, .correction = correction, .positive = correction > 1e-9 * (plus + minus), .df = df, .den_df = df * (d.clusters() - d.strata()) };
}

pub const Group = struct {
    /// Design of every valid observation (the Data Summary).
    d: design.Design,
    table: Table,
    rs: ?RaoScott,
    /// Valid observations left out of the table for a missing TABLES value.
    freq_missing: usize,
    /// Some stratum of the table has a single cluster (left out of variances).
    single_psu: bool,
    rep: ?[]const Value,
    /// The (coded) rows the summary design `d` indexes.
    rows: []const []const Value,
    /// Per TABLES variable: level texts when the table holds level codes
    /// (character variables, ORDER=DATA), else null (unformatted numbers).
    labels: [2][]const []const u8,
    fmts: [2]VarFmt,
    /// The uncoded rows of the group (internal STRATA values).
    raw: []const []const Value = &.{},
};

/// One level of a TABLES variable: its grouping key, display text and the
/// internal value that orders it (the lowest one of a formatted group).
const Level = struct {
    key: []const u8,
    display: []const u8,
    num: f64 = 0,
    str: []const u8 = "",
    /// 0, or the missing-value character ('.', '_', 'A'..'Z'; ' ' for blank).
    miss: u8 = 0,
};

/// How a TABLES variable is displayed: its format (FORMAT statement over the
/// attached one) and the format width (SAS-verified: the column is
/// max(header, 5, format width) wide, formatted texts left-aligned with their
/// field padding, e.g. `3.` gives "  1").
pub const VarFmt = struct { spec: ?[]const u8 = null, width: usize = 0 };

/// The format of a variable: the FORMAT statement's over the attached one.
fn effectiveFormat(s: Spec, c: usize) ?[]const u8 {
    const info = s.input.ds.columns.items[c];
    var spec: ?[]const u8 = info.format;
    for (s.formats) |f| if (eq(f.name, info.name)) {
        spec = if (f.spec.len == 0) null else f.spec;
    };
    return spec;
}

fn varFmt(cx: proc.ProcCtx, s: Spec, c: usize) diag.Error!VarFmt {
    const info = s.input.ds.columns.items[c];
    const text = effectiveFormat(s, c) orelse return .{};
    if ((info.type != .num) != format.specIsChar(text)) return cx.diags.fail(error.ParseError, 0, "PROC SURVEYFREQ: format {s} does not match the type of variable {s}", .{ text, info.name });
    const ps = format.parseSpec(text);
    if (ps.w > 0) return .{ .spec = text, .width = ps.w };
    // A width-less VALUE format: its default width, the longest label.
    for (format.userFormats()) |uf| if (eq(uf.name, ps.name) and uf.is_char == ps.is_char and !uf.is_picture) {
        var w: usize = 1;
        for (uf.entries) |e| {
            if (e.nested) return gap(cx, 0, "nested formats on TABLES variables are not implemented", .{});
            w = @max(w, e.label.len);
        }
        return .{ .spec = text, .width = w };
    };
    // SAS-verified (two tables each): BEST., DOLLAR. and COMMA. render at
    // their default widths (12, 6, 6), field padding kept. (F. does not:
    // its text is unpadded, so other width-less formats stay a gap.)
    const defaults = [_]struct { []const u8, usize }{ .{ "best", 12 }, .{ "dollar", 6 }, .{ "comma", 6 } };
    if (ps.d == 0 and !ps.is_char) for (defaults) |dw| if (eq(ps.name, dw[0])) return .{ .spec = try std.fmt.allocPrint(cx.arena, "{s}{d}.", .{ dw[0], dw[1] }), .width = dw[1] };
    return gap(cx, 0, "the width-less format {s} on a TABLES variable is not implemented (default width not verified)", .{text});
}

fn levelOf(a: A, v: Value, vf: VarFmt, missing_levels: bool) !?Level {
    const is_missing = switch (v) {
        .str => |t| std.mem.trimEnd(u8, t, " ").len == 0,
        .num => |x| std.math.isNan(x),
    };
    if (is_missing) {
        if (!missing_levels) return null;
        // SAS-verified: a formatted missing level shows its formatted text
        // (af. on . gives "    ."), still ordered as a missing value.
        if (vf.spec) |spec| {
            const ch: u8 = switch (v) {
                .str => ' ',
                .num => |x| Value.missingChar(x),
            };
            return .{ .key = try std.fmt.allocPrint(a, "\x00{c}", .{ch}), .display = try format.apply(a, v, spec), .miss = ch };
        }
        return switch (v) {
            .str => .{ .key = "\x00 ", .display = "", .miss = ' ' },
            .num => |x| blk: {
                const ch = Value.missingChar(x);
                const text = try a.dupe(u8, &.{ch});
                break :blk .{ .key = try std.fmt.allocPrint(a, "\x00{c}", .{ch}), .display = if (ch == '.') "." else text, .miss = ch };
            },
        };
    }
    if (vf.spec) |spec| {
        const text = try format.apply(a, v, spec);
        const key = std.mem.trimEnd(u8, text, " ");
        return switch (v) {
            .str => |t| .{ .key = key, .display = text, .str = std.mem.trimEnd(u8, t, " ") },
            .num => |x| .{ .key = key, .display = text, .num = x },
        };
    }
    return switch (v) {
        .str => |t| blk: {
            const x = std.mem.trimEnd(u8, t, " ");
            break :blk .{ .key = x, .display = x, .str = x };
        },
        .num => |x| .{ .key = try std.fmt.allocPrint(a, "{d}", .{x}), .display = try format.bestNum(a, x), .num = x },
    };
}

/// SAS order of missing values: _ < . < A..Z (blank for character).
fn missRank(ch: u8) u8 {
    return switch (ch) {
        '_' => 0,
        '.', ' ' => 1,
        else => ch - 'A' + 2,
    };
}

/// Level dictionary of a TABLES variable in first-appearance order over the
/// whole input (the ORDER=DATA order).
fn levelDict(a: A, ds: *const Dataset, c: usize, vf: VarFmt, missing_levels: bool) ![]Level {
    var list: std.ArrayList(Level) = .empty;
    for (ds.rows.items) |row| {
        const lv = try levelOf(a, row[c], vf, missing_levels) orelse continue;
        for (list.items) |*l| {
            if (std.mem.eql(u8, l.key, lv.key)) {
                // A formatted group is ordered by its lowest internal value.
                if (lv.miss == 0) switch (row[c]) {
                    .num => l.num = @min(l.num, lv.num),
                    .str => if (std.mem.order(u8, lv.str, l.str) == .lt) {
                        l.str = lv.str;
                    },
                };
                break;
            }
        } else try list.append(a, lv);
    }
    return list.items;
}

/// Rows with the TABLES values replaced by first-appearance level codes
/// (excluded missing values: NaN).
/// Formatted STRATA / CLUSTER variables take their (trimmed) formatted
/// values, so that values sharing a formatted value form one stratum or
/// cluster (SAS-verified: `value hf 1,2='all'` on the STRATA variable gives
/// one stratum).
const RoleFmt = struct { col: usize, spec: []const u8 };

fn codeRows(a: A, rows: []const []const Value, cols: [2]usize, dicts: [2][]Level, vfs: [2]VarFmt, missing_levels: bool, role_fmts: []const RoleFmt) ![]const []Value {
    const out = try a.alloc([]Value, rows.len);
    for (rows, out) |row, *o| {
        const copy = try a.dupe(Value, row);
        for (role_fmts) |rf| {
            const missing = switch (row[rf.col]) {
                .str => |t| std.mem.trimEnd(u8, t, " ").len == 0,
                .num => |x| std.math.isNan(x),
            };
            if (!missing) copy[rf.col] = .{ .str = std.mem.trim(u8, try format.apply(a, row[rf.col], rf.spec), " ") };
        }
        for (cols, dicts, vfs) |c, levels, vf| {
            var code = std.math.nan(f64);
            if (try levelOf(a, row[c], vf, missing_levels)) |lv| {
                for (levels, 0..) |l, k| if (std.mem.eql(u8, l.key, lv.key)) {
                    code = @floatFromInt(k);
                    break;
                };
            }
            copy[c] = .{ .num = code };
        }
        o.* = copy;
    }
    return out;
}

/// Final level order (SAS-verified, batched real-SAS runs): INTERNAL by the
/// (lowest) internal value with missing levels first; FORMATTED by the
/// formatted text (unformatted numbers as right-aligned BEST12.); DATA by
/// first appearance in the input; FREQ by descending unweighted frequency over
/// the table's observations of the BY group, ties by first appearance there.
/// Recodes the rows in place and returns the display texts in code order.
fn orderLevels(a: A, s: Spec, levels: []Level, numeric: bool, formatted: bool, rows: []const []const Value, kept: []const usize, all_rows: []const []Value, c: usize) ![]const []const u8 {
    const n = levels.len;
    const count = try a.alloc(usize, n);
    const first = try a.alloc(usize, n);
    @memset(count, 0);
    @memset(first, std.math.maxInt(usize));
    for (kept, 0..) |r, pos| {
        const x = rows[r][c].num;
        if (std.math.isNan(x)) continue;
        const k: usize = @intFromFloat(x);
        count[k] += 1;
        first[k] = @min(first[k], pos);
    }
    const sort_text = try a.alloc([]const u8, n);
    for (levels, sort_text) |l, *t| t.* = if (formatted or !numeric) l.display else try std.fmt.allocPrint(a, "{s:>12}", .{l.display});
    const idx = try a.alloc(usize, n);
    for (idx, 0..) |*x, k| x.* = k;
    const Ctx = struct {
        s: Spec,
        levels: []Level,
        numeric: bool,
        count: []usize,
        first: []usize,
        text: [][]const u8,
        fn lt(cx: @This(), x: usize, y: usize) bool {
            if (cx.s.order_freq) {
                if (cx.count[x] != cx.count[y]) return cx.count[x] > cx.count[y];
                return cx.first[x] < cx.first[y];
            }
            if (cx.s.order_data) return x < y;
            if (cx.s.order_formatted) return std.mem.order(u8, cx.text[x], cx.text[y]) == .lt;
            const lx = cx.levels[x];
            const ly = cx.levels[y];
            if ((lx.miss != 0) != (ly.miss != 0)) return lx.miss != 0;
            if (lx.miss != 0) return missRank(lx.miss) < missRank(ly.miss);
            if (cx.numeric) return lx.num < ly.num;
            return std.mem.order(u8, lx.str, ly.str) == .lt;
        }
    };
    std.sort.insertion(usize, idx, Ctx{ .s = s, .levels = levels, .numeric = numeric, .count = count, .first = first, .text = sort_text }, Ctx.lt);
    const rank = try a.alloc(f64, n);
    const texts = try a.alloc([]const u8, n);
    for (idx, 0..) |k, pos| {
        rank[k] = @floatFromInt(pos);
        texts[pos] = levels[k].display;
    }
    for (all_rows) |row| {
        const x = row[c].num;
        if (!std.math.isNan(x)) row[c] = .{ .num = rank[@intFromFloat(x)] };
    }
    return texts;
}

fn hasMissing(rows: []const []const Value, kept: []const usize, cols: []const usize) bool {
    for (kept) |r| for (cols) |c| if (std.math.isNan(rows[r][c].num)) return true;
    return false;
}

/// Per-BY-group designs and tables; raises every execution boundary before
/// any text exists.
/// Stratum-level RATE= / TOTAL= values (p.9590): the data set holds every
/// STRATA variable and _RATE_ (or _TOTAL_); each stratum of the input must be
/// present. Rates follow the RATE=value conventions.
fn applyFpcTable(cx: proc.ProcCtx, s: Spec, d: *design.Design, rows: []const []const Value) diag.Error!void {
    const ft = s.fpc_table orelse return;
    const ds = s.input.ds;
    const fds = ft.ds;
    const vname: []const u8 = if (ft.rate) "_rate_" else "_total_";
    const vc = fds.indexOf(vname) orelse return cx.diags.fail(error.ParseError, 0, "PROC SURVEYFREQ: the {s}= data set must contain the variable {s}", .{ if (ft.rate) @as([]const u8, "RATE") else "TOTAL", vname });
    if (s.roles.strata.len == 0) {
        // Without STRATA (p.9590) the first observation's value applies to
        // the whole sample (SAS-verified: one-row RATE= and TOTAL= sets).
        // SAS-verified: with several observations the first one is used.
        if (fds.rows.items.len == 0) return gap(cx, 0, "an empty RATE= or TOTAL= data set is not implemented", .{});
        const x = fds.rows.items[0][vc].num;
        const fpc = try cx.arena.alloc(f64, d.strata());
        for (fpc, d.stratum_psus) |*f, n| {
            if (ft.rate) {
                if (!(x > 0 and x <= 100)) return cx.diags.fail(error.ParseError, 0, "PROC SURVEYFREQ: _RATE_ values must be positive numbers not above 100", .{});
                f.* = 1 - (if (x == 1) 1 else if (x > 1) x / 100 else x);
            } else {
                if (!(x > 0)) return cx.diags.fail(error.ParseError, 0, "PROC SURVEYFREQ: _TOTAL_ values must be positive numbers", .{});
                f.* = 1 - @as(f64, @floatFromInt(n)) / x;
            }
        }
        d.stratum_fpc = fpc;
        return;
    }
    const keys = try cx.arena.alloc(usize, s.roles.strata.len);
    for (s.roles.strata, keys) |c, *k| {
        const n = ds.columns.items[c].name;
        k.* = fds.indexOf(n) orelse return cx.diags.fail(error.ParseError, 0, "PROC SURVEYFREQ: the RATE= or TOTAL= data set must contain the STRATA variable {s}", .{n});
        if (fds.columns.items[k.*].type != ds.columns.items[c].type or ds.columns.items[c].format != null) return gap(cx, 0, "RATE= or TOTAL= data set with formatted or mismatched STRATA variables is not implemented", .{});
    }
    const fpc = try cx.arena.alloc(f64, d.strata());
    for (fpc, d.stratum_rep, d.stratum_psus) |*f, rep, n| {
        const row = rows[rep];
        const hit = for (fds.rows.items) |fr| {
            const same = for (s.roles.strata, keys) |c, k| {
                if (!design.sameValue(row[c], fr[k])) break false;
            } else true;
            if (same) break fr;
        } else return cx.diags.fail(error.ParseError, 0, "PROC SURVEYFREQ: a stratum of the input is missing from the RATE= or TOTAL= data set", .{});
        const x = hit[vc].num;
        if (ft.rate) {
            if (!(x > 0 and x <= 100)) return cx.diags.fail(error.ParseError, 0, "PROC SURVEYFREQ: _RATE_ values must be positive numbers not above 100", .{});
            f.* = 1 - (if (x == 1) 1 else if (x > 1) x / 100 else x);
        } else {
            if (!(x > 0)) return cx.diags.fail(error.ParseError, 0, "PROC SURVEYFREQ: _TOTAL_ values must be positive numbers", .{});
            f.* = 1 - @as(f64, @floatFromInt(n)) / x;
        }
    }
    d.stratum_fpc = fpc;
}

pub fn plan(cx: proc.ProcCtx, s: Spec) diag.Error![]Group {
    const a = cx.arena;
    const ds = s.input.ds;
    if (s.requests.len == 0) return gap(cx, 0, "the step without a TABLES statement (default one-way tables) is not implemented", .{});
    if (s.requests.len > 1) return gap(cx, 0, "several TABLES requests are not implemented", .{});
    const req = s.requests[0];
    const col = req.col orelse return gap(cx, req.line, "one-way frequency tables are not implemented (listing layout not verified)", .{});
    const table_cols = [_]usize{ req.row, col };
    var dicts: [2][]Level = undefined;
    var vfs: [2]VarFmt = undefined;
    for (table_cols, &dicts, &vfs) |c, *dict, *vf| {
        vf.* = try varFmt(cx, s, c);
        dict.* = try levelDict(a, ds, c, vf.*, s.roles.missing);
        if (s.order_formatted) for (ds.rows.items) |row| {
            if (try levelOf(a, row[c], .{}, true)) |lv| if (lv.miss != 0) {
                // SAS-verified (seven tables): ORDER=FORMATTED orders missing
                // levels by their formatted text too. Missing values that
                // share a formatted text (OTHER=) form one level in SAS.
                if (s.roles.missing) for (dict.*, 0..) |l, k| for (dict.*[0..k]) |l2| {
                    if ((l.miss != 0 or l2.miss != 0) and std.mem.eql(u8, std.mem.trim(u8, l.display, " "), std.mem.trim(u8, l2.display, " "))) return gap(cx, req.line, "ORDER=FORMATTED with missing values sharing a formatted level is not implemented", .{});
                };
            };
        };
    }
    if (s.strata_list) {
        // SAS-verified: one or several numeric or character STRATA
        // variables, with or without CLUSTER, NOSUMMARY or PAGE.
        // SAS-verified (batched runs): formatted STRATA variables too.
        for (s.roles.strata) |c| if (effectiveFormat(s, c) != null) {
            _ = try varFmt(cx, s, c);
        };
    }
    if (s.nomcar and s.chisq) return gap(cx, 0, "CHISQ with NOMCAR is not implemented", .{});
    if (s.chisq and (s.roles.fpc != .none or s.fpc_table != null)) return gap(cx, 0, "CHISQ with RATE= or TOTAL= is not implemented", .{});
    var role_fmts: std.ArrayList(RoleFmt) = .empty;
    for ([_][]const usize{ s.roles.strata, s.roles.clusters }) |list| for (list) |c| if (effectiveFormat(s, c)) |spec| {
        if (s.fpc_table != null) return gap(cx, 0, "RATE= or TOTAL= data set with formatted STRATA or CLUSTER variables is not implemented", .{});
        try role_fmts.append(a, .{ .col = c, .spec = spec });
    };
    const slices = try by.checkedSlices(a, ds, s.by_cols, s.by_desc, s.notsorted, cx.diags);
    const groups = try a.alloc(Group, slices.len);
    for (slices, groups) |slice, *group| {
        const group_rows = try codeRows(a, slice.rows, table_cols, dicts, vfs, s.roles.missing, role_fmts.items);
        var d = try design.build(a, group_rows, s.roles);
        try applyFpcTable(cx, s, &d, group_rows);
        if (d.kept.len == 0) return gap(cx, 0, "the result for an input without valid observations is not verified", .{});
        if (d.invalidFpc()) return cx.diags.fail(error.ParseError, 0, "PROC SURVEYFREQ: TOTAL= is less than the number of sampled clusters in a stratum", .{});
        // Missing TABLES values: without MISSING the observations are excluded
        // from the table and all its analyses (MCAR, p.9631), so the table's
        // design is rebuilt without them (empty strata and clusters drop out).
        var td = d;
        var table_rows: []const []const Value = group_rows;
        var freq_missing: usize = 0;
        if (s.roles.missing) {} else if (s.nomcar) {
            // NOMCAR (p.9631): the nonmissing observations are a domain of the
            // whole design; missing ones keep their PSU with zero values.
            for (d.kept) |r| if (std.math.isNan(group_rows[r][req.row].num) or std.math.isNan(group_rows[r][col].num)) {
                freq_missing += 1;
            };
            if (freq_missing == d.kept.len) return gap(cx, 0, "a table without nonmissing observations is not verified", .{});
        } else if (hasMissing(group_rows, d.kept, &table_cols)) {
            var keep: std.ArrayList([]const Value) = .empty;
            for (d.kept) |r| if (!std.math.isNan(group_rows[r][req.row].num) and !std.math.isNan(group_rows[r][col].num)) try keep.append(a, group_rows[r]);
            freq_missing = d.kept.len - keep.items.len;
            if (keep.items.len == 0) return gap(cx, 0, "a table without nonmissing observations is not verified", .{});
            td = try design.build(a, keep.items, s.roles);
            try applyFpcTable(cx, s, &td, keep.items);
            table_rows = keep.items;
        }
        // Single-cluster strata are left out of the variance (all of them:
        // missing variances), with a NOTE; SAS-verified.
        var labels: [2][]const []const u8 = undefined;
        for (table_cols, dicts, vfs, &labels) |c, dict, vf, *lab| lab.* = try orderLevels(a, s, dict, ds.columns.items[c].type == .num, vf.spec != null, table_rows, td.kept, group_rows, c);
        const single = td.singlePsuStratum();
        const tb = try tabulate(a, td, table_rows, req.row, col, s.roles.missing);
        var rs: ?RaoScott = null;
        if (s.chisq) {
            if (single or freq_missing > 0 or d.read != d.kept.len) return gap(cx, 0, "CHISQ with excluded observations or single-cluster strata is not verified", .{});
            rs = raoScott(td, tb) orelse return gap(cx, 0, "the Rao-Scott chi-square test for a table with a zero cell or fewer than two rows or columns is not implemented", .{});
            // Owned by STAT-SURVEYFREQ-015; only the reference's degenerate
            // table (test not computable) is verified here.
            if (rs.?.positive) return gap(cx, 0, "the Rao-Scott chi-square test with a positive design correction is not implemented", .{});
        }
        group.* = .{ .d = d, .table = tb, .rs = rs, .freq_missing = freq_missing, .single_psu = single, .rep = slice.rep, .labels = labels, .fmts = vfs, .rows = group_rows, .raw = slice.rows };
    }
    return groups;
}

fn centered(a: A, out: *Out, text: []const u8, width: usize) !void {
    try out.appendNTimes(a, ' ', (width -| text.len) / 2);
    try out.appendSlice(a, text);
    try out.append(a, '\n');
}
fn pair(a: A, out: *Out, label: []const u8, label_width: usize, value: []const u8, value_width: usize) !void {
    try out.appendSlice(a, label);
    try out.appendNTimes(a, ' ', label_width + value_width - label.len - value.len);
    try out.appendSlice(a, value);
    try out.append(a, '\n');
}
fn fixed(a: A, x: f64, comptime decimals: u8) ![]const u8 {
    // SAS-verified: a missing w.5 standard deviation prints "." at the right
    // edge, a missing w.4 standard error "." where the decimal point goes.
    if (std.math.isNan(x)) return if (decimals == 4) ".    " else ".";
    const text = try std.fmt.allocPrint(a, "{d:." ++ std.fmt.comptimePrint("{d}", .{decimals}) ++ "}", .{x});
    // A negative rounding residue must not print as -0.0000.
    if (text[0] == '-' and std.mem.indexOfAny(u8, text, "123456789") == null) return text[1..];
    return text;
}

/// Right edges of Frequency, Weighted Frequency, Std Err of Wgt Freq,
/// Percent, Std Err of Percent, Row Percent, Std Err of Row Percent, past the
/// end of the second variable column (SAS-verified).
const offsets = [_]usize{ 14, 28, 42, 54, 68, 80, 95 };
/// SAS-verified: without a WEIGHT statement the two weighted-frequency
/// columns are absent and the later columns move left by their 28 positions.
const unweighted_offsets = [_]usize{ 14, 0, 0, 26, 40, 52, 67 };

/// A TABLES variable column (SAS-verified layouts): width the largest of its
/// header, its level texts, "Total" (5) and, for a character variable, its
/// length; numbers and their header right-aligned, character values, their
/// header and the "Total" label left-aligned.
const VarColumn = struct {
    header: []const u8,
    width: usize,
    left: bool,
    fn put(self: VarColumn, b: []u8, start: usize, text: []const u8) void {
        if (self.left) @memcpy(b[start .. start + text.len], text) else proc.putRight(b, start + self.width, text);
    }
};
const head1 = [_][]const u8{ "", "", "", "Weighted", "Std Err of", "", "Std Err of", "Row", "Std Err of" };
const head2 = [_][]const u8{ "", "", "Frequency", "Frequency", "Wgt Freq", "Percent", "Percent", "Percent", "Row Percent" };

fn tableLine(cx: proc.ProcCtx, a: A, out: *Out, vc: [2]VarColumn, cols: []const usize, width: usize, first: []const u8, second: []const u8, cell: Cell, row_pct: bool, se_pct: bool, se_row: bool) diag.Error!void {
    const b = try proc.line(a, width);
    vc[0].put(b, 0, first);
    vc[1].put(b, vc[0].width + 4, second);
    const texts = [_][]const u8{
        try std.fmt.allocPrint(a, "{d}", .{cell.count}),      try fixed(a, cell.wfreq, 5),
        // SAS-verified (four tables): a zero standard deviation of the
        // weighted frequency prints "0". ponytail: a relative 1e-9 guard
        // treats floating-point residue of an exact zero as zero.
        if (cell.sd_wfreq < 1e-9 * @max(1, @abs(cell.wfreq))) "0" else try fixed(a, cell.sd_wfreq, 5),                       try fixed(a, cell.pct, 4),
        if (se_pct) try fixed(a, cell.se_pct, 4) else "",     if (row_pct) try fixed(a, cell.row_pct, 4) else "",
        if (se_row) try fixed(a, cell.se_row_pct, 4) else "",
    };
    for (texts, cols) |text, edge| {
        if (edge == 0) continue;
        if (edge > width) break;
        // ponytail: fixed w.d columns as in the reference; larger magnitudes
        // need the template's width rules.
        if (text.len > 12) return gap(cx, 0, "listing columns for values wider than the verified layout are not implemented", .{});
        proc.putRight(b, edge, text);
    }
    try out.appendSlice(a, b);
    try out.append(a, '\n');
}

/// Stratum Information (STRATA / LIST), SAS-verified layouts (batched real-SAS
/// runs): Stratum Index (7 wide), each STRATA variable (numeric: max(12, name)
/// wide, right-aligned; character: max(length, name), left-aligned), Number of
/// Obs and (with CLUSTER) Number of Clusters (9 wide), 4 blanks apart; strata
/// ascending by their values; the title centred over the table.
fn stratumInfo(cx: proc.ProcCtx, a: A, out: *Out, s: Spec, g: Group) !void {
    const ds = s.input.ds;
    const rows = g.rows;
    const H = g.d.strata();
    const order = try a.alloc(usize, H);
    for (order, 0..) |*o, h| o.* = h;
    const raw = g.raw;
    for (g.d.stratum_rep) |rep| for (s.roles.strata) |c| switch (raw[rep][c]) {
        // SAS-verified: missing numeric strata (MISSING) come first in the
        // order _ . A..Z, shown as "." or the letter, right-aligned.
        .num => |x| if (std.math.isNan(x) and effectiveFormat(s, c) != null) return gap(cx, 0, "STRATA / LIST with a missing formatted STRATA value is not implemented", .{}),
        .str => |t| if (std.mem.trimEnd(u8, t, " ").len == 0) return gap(cx, 0, "STRATA / LIST with a missing STRATA value is not implemented", .{}),
    };
    // SAS-verified: formatted strata are listed in the order of their
    // internal values; a format grouping several values into one stratum
    // has no verified order.
    for (s.roles.strata) |c| if (effectiveFormat(s, c)) |spec| {
        // Only unpadded formatted texts are verified (VALUE labels, Z3.).
        for (raw) |r| if (!r[c].isMissing()) {
            const text = try format.apply(a, r[c], spec);
            if (text.len > 0 and text[0] == ' ') return gap(cx, 0, "STRATA / LIST with a padded formatted STRATA value is not implemented", .{});
        };
        for (raw, rows) |r, k| for (raw, rows) |r2, k2| {
            if (design.sameValue(k[c], k2[c]) and !design.sameValue(r[c], r2[c])) return gap(cx, 0, "STRATA / LIST with a format grouping several STRATA values is not implemented", .{});
        };
    };
    const Ctx = struct {
        rows: []const []const Value,
        reps: []const usize,
        cols: []const usize,
        fn lt(k: @This(), x: usize, y: usize) bool {
            for (k.cols) |c| {
                const vx = k.rows[k.reps[x]][c];
                const vy = k.rows[k.reps[y]][c];
                const o: std.math.Order = switch (vx) {
                    .num => |p| if (std.math.isNan(p) and std.math.isNan(vy.num))
                        std.math.order(missRank(Value.missingChar(p)), missRank(Value.missingChar(vy.num)))
                    else if (std.math.isNan(p) or std.math.isNan(vy.num))
                        std.math.order(@intFromBool(!std.math.isNan(p)), @intFromBool(!std.math.isNan(vy.num)))
                    else
                        std.math.order(p, vy.num),
                    .str => |p| std.mem.order(u8, std.mem.trimEnd(u8, p, " "), std.mem.trimEnd(u8, vy.str, " ")),
                };
                if (o != .eq) return o == .lt;
            }
            return false;
        }
    };
    std.mem.sort(usize, order, Ctx{ .rows = raw, .reps = g.d.stratum_rep, .cols = s.roles.strata }, Ctx.lt);
    const obs = try a.alloc(usize, H);
    @memset(obs, 0);
    for (g.d.psu) |p| obs[g.d.psu_stratum[p]] += 1;
    const Col = struct { h1: []const u8, h2: []const u8, end: usize, left: bool, head_left: ?bool = null };
    var cols: std.ArrayList(Col) = .empty;
    try cols.append(a, .{ .h1 = "Stratum", .h2 = " Index", .end = 7, .left = true });
    var edge: usize = 7;
    for (s.roles.strata) |c| {
        const info = ds.columns.items[c];
        const char = info.type != .num;
        // SAS-verified: a formatted STRATA variable is max(name, format
        // width) wide, values left-aligned, the header right-aligned for a
        // numeric and left-aligned for a character variable.
        if (effectiveFormat(s, c) != null) {
            const fw = (try varFmt(cx, s, c)).width;
            const w = @max(info.name.len, fw);
            try cols.append(a, .{ .h1 = "", .h2 = info.name, .end = edge + 4 + w, .left = true, .head_left = char });
            edge += 4 + w;
            continue;
        }
        const w = @max(info.name.len, if (char) info.len orelse 8 else 12);
        try cols.append(a, .{ .h1 = "", .h2 = info.name, .end = edge + 4 + w, .left = char });
        edge += 4 + w;
    }
    edge += 13;
    try cols.append(a, .{ .h1 = "Number of", .h2 = "Obs", .end = edge, .left = false });
    if (s.roles.clusters.len > 0) {
        edge += 13;
        try cols.append(a, .{ .h1 = "Number of", .h2 = "Clusters", .end = edge, .left = false });
    }
    const width = edge;
    const put = struct {
        fn f(b: []u8, col: Col, w: usize, text: []const u8) void {
            if (col.left) {
                const st = if (col.end == 7) 0 else col.end - w;
                @memcpy(b[st .. st + text.len], text);
            } else proc.putRight(b, col.end, text);
        }
    }.f;
    try centered(a, out, "Stratum Information", width);
    try out.appendSlice(a, " \n");
    for (0..2) |n| {
        const b = try proc.line(a, width);
        var prev: usize = 0;
        for (cols.items) |col| {
            var hc = col;
            if (col.head_left) |hl| hc.left = hl;
            put(b, hc, col.end - prev - (if (prev == 0) 0 else @as(usize, 4)), if (n == 0) col.h1 else col.h2);
            prev = col.end;
        }
        try out.appendSlice(a, b);
        try out.append(a, '\n');
    }
    const rule = try a.alloc(u8, width + 1);
    @memset(rule, '-');
    rule[width] = '\n';
    try out.appendSlice(a, rule);
    for (order, 1..) |h, k| {
        const b = try proc.line(a, width);
        proc.putRight(b, 4, try std.fmt.allocPrint(a, "{d}", .{k}));
        var prev: usize = 7;
        for (s.roles.strata, cols.items[1 .. 1 + s.roles.strata.len]) |c, col| {
            const v = rows[g.d.stratum_rep[h]][c];
            const text = switch (v) {
                .num => |x| if (std.math.isNan(x)) (if (Value.missingChar(x) == '.') "." else try a.dupe(u8, &.{Value.missingChar(x)})) else try format.bestNum(a, x),
                .str => |t| std.mem.trimEnd(u8, t, " "),
            };
            put(b, col, col.end - prev - 4, text);
            prev = col.end;
        }
        const tail = cols.items[1 + s.roles.strata.len ..];
        proc.putRight(b, tail[0].end, try std.fmt.allocPrint(a, "{d}", .{obs[h]}));
        if (tail.len > 1) proc.putRight(b, tail[1].end, try std.fmt.allocPrint(a, "{d}", .{g.d.stratum_psus[h]}));
        try out.appendSlice(a, b);
        try out.append(a, '\n');
    }
    try out.appendSlice(a, rule);
}

/// Between two output tables: two blank lines, or under PAGE (SAS-verified)
/// a new page: one blank line, the titles and the procedure title.
fn section(cx: proc.ProcCtx, out: *Out, s: Spec) !void {
    const a = cx.arena;
    if (!s.page) return out.appendSlice(a, "\n\n");
    try out.append(a, '\n');
    if (cx.listing_titles) |titles| try titles.emitTitles(a, out);
    try out.appendSlice(a, "\nThe SURVEYFREQ Procedure\n\n");
}

fn render(cx: proc.ProcCtx, out: *Out, s: Spec, g: Group) diag.Error!void {
    const a = cx.arena;
    const ds = s.input.ds;
    const req = s.requests[0];
    const rname = ds.columns.items[req.row].name;
    const cname = ds.columns.items[req.col.?].name;
    var vc: [2]VarColumn = undefined;
    var level_texts: [2][]const []const u8 = undefined;
    for ([_]usize{ req.row, req.col.? }, [_][]const f64{ g.table.row_levels, g.table.col_levels }, g.labels, g.fmts, &vc, &level_texts) |c, levels, dict, vf, *v, *texts| {
        const info = ds.columns.items[c];
        v.header = switch (s.varheader) {
            .name => info.name,
            .label => info.label orelse info.name,
            .namelabel => if (info.label) |l| try std.fmt.allocPrint(a, "{s}({s})", .{ info.name, l }) else info.name,
        };
        v.left = info.type != .num or vf.spec != null;
        v.width = 5;
        if (info.type != .num) v.width = @max(v.width, info.len orelse 8);
        v.width = @max(v.width, vf.width);
        const tx = try a.alloc([]const u8, levels.len);
        for (levels, tx) |x, *t| {
            t.* = if (std.math.isNan(x)) "." else dict[@intFromFloat(x)];
            v.width = @max(v.width, t.len);
        }
        // SAS-verified: a name header widens a formatted column (three
        // shapes); a label with blanks wraps (one sample, not implemented).
        if (vf.spec != null and v.header.len > v.width and std.mem.indexOfScalar(u8, v.header, ' ') != null) return gap(cx, req.line, "a TABLES header wider than its formatted column (wrapped header) is not implemented", .{});
        v.width = @max(v.width, v.header.len);
        texts.* = tx;
    }
    const base = vc[0].width + 4 + vc[1].width;
    var col_edges: [7]usize = undefined;
    for (&col_edges, if (s.roles.weight != null) offsets else unweighted_offsets) |*e, o| e.* = if (o == 0) 0 else base + o;
    const tb = g.table;
    const R = tb.row_levels.len;
    const C = tb.col_levels.len;
    var body: Out = .empty;
    var started = false;
    if (g.rep) |row| try byLine(a, &body, ds, row, s.by_cols);
    try body.appendSlice(a, "\nThe SURVEYFREQ Procedure\n\n");
    if (!s.nosummary) {
        // SAS-verified: with nonpositive weights the table shows the
        // observations read, used and with nonpositive weights, and the label
        // column widens to the longest label (the value column stays 14 wide);
        // otherwise Number of Observations is the valid count only (an
        // observation dropped for a missing STRATA / CLUSTER value is not
        // mentioned).
        const excluded = g.d.bad_weight > 0;
        const lw: usize = if (excluded) 38 else 22;
        try centered(a, &body, "Data Summary", lw + 14);
        try body.append(a, '\n');
        if (s.roles.strata.len > 0) try pair(a, &body, "Number of Strata", lw, try std.fmt.allocPrint(a, "{d}", .{g.d.strata()}), 14);
        if (s.roles.clusters.len > 0) try pair(a, &body, "Number of Clusters", lw, try std.fmt.allocPrint(a, "{d}", .{g.d.clusters()}), 14);
        try pair(a, &body, "Number of Observations", lw, try std.fmt.allocPrint(a, "{d}", .{if (excluded) g.d.read else g.d.kept.len}), 14);
        if (excluded) try pair(a, &body, "Number of Observations Used", lw, try std.fmt.allocPrint(a, "{d}", .{g.d.kept.len}), 14);
        if (g.d.bad_weight > 0) try pair(a, &body, "Number of Obs with Nonpositive Weights", lw, try std.fmt.allocPrint(a, "{d}", .{g.d.bad_weight}), 14);
        if (s.roles.weight != null) try pair(a, &body, "Sum of Weights", lw, try format.bestNum(a, g.d.sum_weights), 14);
        started = true;
    }
    if (s.strata_list) {
        if (started) try section(cx, &body, s);
        try stratumInfo(cx, a, &body, s, g);
        started = true;
    }
    if (s.nomcar) {
        if (started) try section(cx, &body, s);
        // SAS-verified: NOMCAR adds the Variance Estimation table.
        try centered(a, &body, "Variance Estimation", 31);
        try body.append(a, '\n');
        try pair(a, &body, "Method", 14, "Taylor Series", 17);
        try pair(a, &body, "Missing Values", 14, "NOMCAR", 17);
        started = true;
    }
    if (started) try section(cx, &body, s);
    const cols: []const usize = &col_edges;
    const width: usize = if (s.row_percent) cols[6] else cols[4];
    // SAS-verified (30 tables of three batched runs): the title and the
    // Frequency Missing line are centred (half margin rounded down) over the
    // table width plus one when the row variable is an unformatted number.
    const span = width + @intFromBool(!vc[0].left);
    try centered(a, &body, try std.fmt.allocPrint(a, "Table of {s} by {s}", .{ vc[0].header, vc[1].header }), span);
    try body.appendSlice(a, " \n");
    for ([_][]const []const u8{ head1[2..], head2[2..] }, 0..) |heads, n| {
        const b = try proc.line(a, width);
        if (n == 1) {
            vc[0].put(b, 0, vc[0].header);
            vc[1].put(b, vc[0].width + 4, vc[1].header);
        }
        for (heads, cols) |h, edge| if (edge != 0 and edge <= width) proc.putRight(b, edge, h);
        try body.appendSlice(a, b);
        try body.append(a, '\n');
    }
    const rule = try a.alloc(u8, width + 1);
    @memset(rule, '-');
    rule[width] = '\n';
    try body.appendSlice(a, rule);
    for (0..R + 1) |r| {
        const rtext = if (r == R) "Total" else level_texts[0][r];
        for (0..C) |c| try tableLine(cx, a, &body, vc, cols, width, if (c == 0) rtext else "", level_texts[1][c], tb.at(r, c), s.row_percent and r < R, true, s.row_percent and r < R);
        try body.append(a, '\n');
        try tableLine(cx, a, &body, vc, cols, width, "", "Total", tb.at(r, C), s.row_percent and r < R, r < R, false);
        try body.appendSlice(a, rule);
    }
    // SAS-verified: centred under the table (p.9631: displayed below it).
    if (g.freq_missing > 0) try centered(a, &body, try std.fmt.allocPrint(a, "Frequency Missing = {d}", .{g.freq_missing}), span);
    if (g.rs) |rs| {
        // SAS-verified: under PAGE the test starts a page headed by the
        // table's name, flush left.
        try section(cx, &body, s);
        if (s.page) try body.appendSlice(a, try std.fmt.allocPrint(a, "Table of {s} by {s}\n\n", .{ vc[0].header, vc[1].header }));
        try centered(a, &body, "Rao-Scott Chi-Square Test", 28);
        try body.append(a, '\n');
        const blank = " " ** 28 ++ "\n";
        try pair(a, &body, "Pearson Chi-Square", 20, try fixed(a, rs.pearson, 4), 8);
        try pair(a, &body, "Design Correction", 20, try fixed(a, rs.correction, 4), 8);
        try body.appendSlice(a, blank);
        try pair(a, &body, "Rao-Scott Chi-Square", 20, ".", 8);
        try pair(a, &body, "DF", 20, try std.fmt.allocPrint(a, "{d}", .{rs.df}), 8);
        try pair(a, &body, "Pr > ChiSq", 20, ".", 8);
        try body.appendSlice(a, blank);
        try pair(a, &body, "F Value", 20, ".", 8);
        try pair(a, &body, "Num DF", 20, try std.fmt.allocPrint(a, "{d}", .{rs.df}), 8);
        try pair(a, &body, "Den DF", 20, try std.fmt.allocPrint(a, "{d}", .{rs.den_df}), 8);
        try pair(a, &body, "Pr > F", 20, ".", 8);
        try body.append(a, '\n');
        try centered(a, &body, try std.fmt.allocPrint(a, "Sample Size = {d}", .{tb.used}), 28);
        try cx.diags.note(req.line, "The Rao-Scott chi-square test cannot be computed for the table of {s} by {s} because the design correction is not positive.", .{ rname, cname });
    }
    try out.appendSlice(a, body.items);
}

pub fn run(cx: proc.ProcCtx, out: *Out, t: []const lex.Token) diag.Error!void {
    const s = try parse(cx, t);
    const groups = try plan(cx, s);
    if (groups.len == 0) return gap(cx, 0, "the result for an empty input data set is not verified", .{});
    const ds = s.input.ds;
    // Nothing is printed unless every BY group can be analysed.
    var body: Out = .empty;
    for (groups, 0..) |group, k| {
        if (k > 0) {
            try body.append(cx.arena, '\n');
            if (cx.listing_titles) |titles| try titles.emitTitles(cx.arena, &body);
        }
        try render(cx, &body, s, group);
    }
    try out.appendSlice(cx.arena, body.items);
    // SAS-verified log order: the BY note, then per group the omitted-weight
    // and single-cluster notes (with the BY-group note).
    if (s.by_cols.len > 0) try cx.diags.note(0, "The BY statement provides completely separate analyses of the BY groups.  It does not provide a statistically valid subpopulation or domain analysis, where the total number of units in the subpopulation is not known with certainty. If you want a domain analysis, you should include the domain variables in your TABLES request.", .{});
    const req = s.requests[0];
    for (groups) |g| {
        if (g.d.bad_weight > 0) try cx.diags.note(req.line, "{d} observation{s} omitted due to nonpositive weights.", .{ g.d.bad_weight, if (g.d.bad_weight == 1) @as([]const u8, " was") else "s were" });
        if (g.single_psu) try cx.diags.note(req.line, "There is at least one stratum that contains only a single cluster for the table of {s} by {s}. Single-cluster strata are not included in the variance estimates.", .{ ds.columns.items[req.row].name, ds.columns.items[req.col.?].name });
        if ((g.d.bad_weight > 0 or g.single_psu) and g.rep != null) try by.reportNote(cx.arena, cx.diags, ds, g.rep.?, s.by_cols);
    }
}

/// BY line flush left. ponytail: as in PROC STDIZE, the shared helper centers
/// the BY line; the NOCENTER reference listing has it at column 1.
/// SAS 9.4 batched run (2026-11-29): a BY variable with a label (data set
/// or LABEL statement) shows the label, `State Code=1`.
fn byLine(a: A, out: *Out, ds: *Dataset, row: []const Value, cols: []const usize) !void {
    var view = ds.*;
    const named = try a.dupe(@TypeOf(ds.columns.items[0]), ds.columns.items);
    for (cols) |c| if (named[c].label) |l| {
        named[c].name = l;
    };
    view.columns = .{ .items = named, .capacity = named.len };
    var tmp: Out = .empty;
    try by.appendLine(a, &tmp, &view, row, cols);
    const text = std.mem.trimStart(u8, tmp.items, "\n");
    if (text.len == 0) return;
    try out.append(a, '\n');
    try out.appendSlice(a, std.mem.trimStart(u8, text, " "));
}

test {
    _ = @import("surveyfreq_tests.zig");
}
