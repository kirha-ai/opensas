//! PROC LIFETEST declarations, variable roles, observation selection and the
//! default stratified product-limit listing, SAS/STAT 15.4 physical
//! pp.5650-5668 and 5670-5673. Everything whose displayed result has not been
//! proven against an independent derivation is a D-009 gap (rc 2) raised
//! before any listing text is produced, so a partial page can never be taken
//! for a full analysis.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const parser = @import("../parser.zig");
const lex = @import("../lexer.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Value = @import("../value.zig").Value;
const fns = @import("../functions.zig");
const by = @import("by_groups.zig");
const survival = @import("survival_data.zig");
const lt = @import("lifetest_lt.zig");
const splot = @import("survival_plot.zig");
const format = @import("../format.zig");
const ods_table = @import("ods_table.zig");
const A = std.mem.Allocator;
const eq = std.ascii.eqlIgnoreCase;
const Out = std.ArrayList(u8);

pub const Spec = struct {
    input: proc.ProcInput,
    time: usize,
    censor: ?usize = null,
    censor_values: []const f64 = &.{},
    strata: []const usize = &.{},
    ids: []const usize = &.{},
    frequency: ?usize = null,
    notruncate: bool = false,
    weight: ?usize = null,
    by_cols: []const usize = &.{},
    by_desc: []const bool = &.{},
    notsorted: bool = false,
    missing: bool = false,
    /// STRATA / ORDER=INTERNAL: levels ordered by unformatted value even for
    /// a formatted variable (SAS run; the default is ORDER=FORMATTED).
    strata_internal: bool = false,
    /// STRATA / MISSING: missing levels are valid strata, exactly as the
    /// PROC MISSING option (SAS run: identical listings).
    strata_missing: bool = false,
    /// STRATA `var(list)`: ascending cut points of the single STRATA
    /// variable (physical p.5664); intervals are closed on the left.
    strata_cuts: ?[]const f64 = null,
    noprint: bool = false,
    notable: bool = false,
    /// PLOTS=NONE: no graph; every other PLOTS= request is a gap.
    plots_none: bool = false,
    method: Method = .km,
    /// Life-table interval starts, ascending and beginning at 0 (INTERVALS=).
    intervals: ?[]const f64 = null,
    ninterval: ?f64 = null,
    width: ?f64 = null,
    /// Titles repeated at the top of every product-limit listing page (set
    /// by run() from the caller's title state; null: the caller stamps them).
    titles: ?*const Titles = null,
    /// DATA= text and whether only a WHERE statement filtered the input
    /// (the empty-selection NOTE is verified for that shape only).
    data_name: ?[]const u8 = null,
    data_options: bool = false,
    /// The only data set option is WHERE= (SAS run: same NOTE as a WHERE
    /// statement selecting nothing).
    data_where_only: bool = false,
    /// Observations in the DATA= set before any selection.
    raw_rows: usize = 0,
    where_statement: bool = false,
};
const Titles = @import("../sql.zig").Titles;
pub const Method = enum { km, lt };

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
    return cx.diags.fail(error.ParseError, lineOf(t, i), "PROC LIFETEST: invalid statement or token {s}", .{if (i < t.len) t[i].text else "<end>"});
}
fn gap(cx: proc.ProcCtx, line: usize, comptime text: []const u8, args: anytype) diag.Error {
    return proc.failGap(cx.diags, line, "PROC LIFETEST: " ++ text, args);
}
fn oneOf(name: []const u8, list: []const []const u8) bool {
    for (list) |v| if (eq(name, v)) return true;
    return false;
}
/// Documented PROC LIFETEST statement options (Table 77.1 plus the superseded
/// plot options) owned by later LIFETEST tickets.
const later_options = [_][]const u8{ "outcif", "outsurv", "outs", "outtest", "error", "intervals", "nelson", "aalen", "ninterval", "width", "rmst", "rmtl", "alpha", "bandmaxtime", "bandmax", "bandmintime", "bandmin", "confband", "maxtime", "plots", "plot", "atrisk", "noleft", "reduceout", "timelist", "alphaqt", "cifvar", "singular", "stderr", "timelim", "censoredsymbol", "eventsymbol", "formchar", "lineprinter", "nocensplot", "annotate", "gout", "description", "language" };
const later_statements = [_][]const u8{ "test", "survival", "rmst", "rmtl" };

fn column(cx: proc.ProcCtx, ds: *const Dataset, t: []const lex.Token, i: usize) diag.Error!usize {
    if (!at(t, i, .name)) return invalid(cx, t, i);
    return ds.indexOf(t[i].text) orelse cx.diags.fail(error.ParseError, t[i].line, "Variable {s} not found.", .{t[i].text});
}
fn numericColumn(cx: proc.ProcCtx, ds: *const Dataset, t: []const lex.Token, i: usize, role: []const u8) diag.Error!usize {
    const c = try column(cx, ds, t, i);
    if (ds.columns.items[c].type != .num) return cx.diags.fail(error.ParseError, t[i].line, "PROC LIFETEST: {s} variable {s} must be numeric", .{ role, t[i].text });
    return c;
}

pub fn parse(cx: proc.ProcCtx, t: []const lex.Token) diag.Error!Spec {
    var s: Spec = .{ .input = undefined, .time = undefined };
    var name: ?[]const u8 = null;
    var qualified: ?usize = null;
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
            if (at(t, i, .lparen)) {
                s.data_options = true;
                const close = proc.skipParen(t, i);
                if (kw(t, i + 1, "where") and at(t, i + 2, .eq) and at(t, i + 3, .lparen)) {
                    const after = proc.skipParen(t, i + 3);
                    s.data_where_only = after + 1 == close and at(t, after, .rparen);
                }
                i = close;
            }
        } else if (eq(word, "missing")) {
            s.missing = true;
            i += 1;
        } else if (eq(word, "noprint")) {
            s.noprint = true;
            i += 1;
        } else if (eq(word, "notable")) {
            s.notable = true;
            i += 1;
        } else if (eq(word, "plots") and at(t, i + 1, .eq) and kw(t, i + 2, "none") and !at(t, i + 3, .lparen)) {
            s.plots_none = true;
            i += 3;
        } else if (eq(word, "method") and at(t, i + 1, .eq)) {
            if (!at(t, i + 2, .name)) return invalid(cx, t, i + 2);
            const m = t[i + 2].text;
            // The Breslow and Fleming-Harrington estimates are computed
            // (lifetest_lt.zig) but their listing has no layout reference.
            if (oneOf(m, &.{ "breslow", "b", "fh", "lifetable", "actuarial" })) return gap(cx, t[i].line, "METHOD={s} is not implemented", .{m});
            if (oneOf(m, &.{ "lt", "life", "act" })) s.method = .lt else if (oneOf(m, &.{ "km", "pl" })) s.method = .km else return invalid(cx, t, i + 2);
            i += 3;
        } else if (eq(word, "intervals") and at(t, i + 1, .eq)) {
            if (s.intervals != null) return invalid(cx, t, i);
            s.intervals = try intervalList(cx, t, &i);
        } else if ((eq(word, "ninterval") or eq(word, "width")) and at(t, i + 1, .eq)) {
            if (!at(t, i + 2, .number)) return invalid(cx, t, i + 2);
            const x = std.fmt.parseFloat(f64, t[i + 2].text) catch return invalid(cx, t, i + 2);
            if (!(x > 0)) return cx.diags.fail(error.ParseError, t[i].line, "PROC LIFETEST: {s}= must be positive", .{word});
            if (eq(word, "width")) s.width = x else s.ninterval = x;
            i += 3;
        } else if (eq(word, "conftype") and at(t, i + 1, .eq)) {
            if (!at(t, i + 2, .name)) return invalid(cx, t, i + 2);
            const m = t[i + 2].text;
            if (oneOf(m, &.{ "linear", "log", "asinsqrt", "logit" })) return gap(cx, t[i].line, "CONFTYPE={s} is not implemented", .{m});
            if (!eq(m, "loglog")) return invalid(cx, t, i + 2);
            i += 3;
        } else if (oneOf(word, &later_options)) {
            return gap(cx, t[i].line, "option {s} is not implemented", .{word});
        } else return invalid(cx, t, i);
    }
    if (!at(t, i, .semicolon)) return invalid(cx, t, i);
    if (s.method != .lt) {
        // With the product-limit method INTERVALS= only thins the display.
        if (s.intervals != null) return gap(cx, 0, "option intervals is not implemented", .{});
        if (s.ninterval != null) return gap(cx, 0, "option ninterval is not implemented", .{});
        if (s.width != null) return gap(cx, 0, "option width is not implemented", .{});
    }
    s.data_name = name;
    const raw = (if (name) |n| cx.lib.find(n) else proc.lastDataset(cx.lib)) orelse return cx.diags.fail(error.ParseError, 0, "PROC LIFETEST: input dataset not found", .{});
    var folded: std.ArrayList(lex.Token) = .empty;
    if (qualified) |q| {
        try folded.appendSlice(cx.arena, t[0..q]);
        try folded.append(cx.arena, .{ .tag = .name, .text = name.?, .line = t[q].line });
        try folded.appendSlice(cx.arena, t[q + 3 ..]);
    }
    s.input = try proc.procInputObs(cx.arena, raw, if (qualified != null) folded.items else t, cx.diags);
    s.raw_rows = raw.rows.items.len;
    const ds = s.input.ds;
    var bys: by.Statements = .{};
    var time_seen = false;
    var ids: std.ArrayList(usize) = .empty;
    var formats: std.ArrayList(proc.VarSpec) = .empty;
    i += 1;
    while (i < t.len and !at(t, i, .eof)) {
        if (at(t, i, .semicolon)) {
            i += 1;
            continue;
        }
        var end = i;
        while (end < t.len and !at(t, end, .semicolon) and !at(t, end, .eof)) end += 1;
        if (!at(t, end, .semicolon)) return invalid(cx, t, i);
        if (kw(t, i, "time")) {
            // ponytail: a SAS run with `time t*c(0); time t*c(1);` treated
            // every observation as censored (neither "last wins" nor "first
            // wins"); the merge rule is undocumented, so it stays a gap.
            if (time_seen) return gap(cx, t[i].line, "duplicate TIME statement policy is not verified", .{});
            time_seen = true;
            s.time = try numericColumn(cx, ds, t, i + 1, "TIME");
            // TIME options (physical p.5669): FAILCODE/EVENTCODE request a
            // competing-risks analysis; nothing else may follow the slash.
            for (i + 1..end) |j| if (at(t, j, .slash)) {
                if (kw(t, j + 1, "failcode") or kw(t, j + 1, "eventcode")) return gap(cx, t[j].line, "TIME option {s} (competing-risks analysis) is not implemented", .{t[j + 1].text});
                return invalid(cx, t, j + 1);
            };
            if (end != i + 2) {
                if (!at(t, i + 2, .star)) return invalid(cx, t, i + 2);
                s.censor = try numericColumn(cx, ds, t, i + 3, "censoring");
                if (!at(t, i + 4, .lparen) or !at(t, end - 1, .rparen)) return invalid(cx, t, i + 4);
                var values: std.ArrayList(f64) = .empty;
                var j = i + 5;
                while (j < end - 1) {
                    if (at(t, j, .comma)) {
                        j += 1;
                        continue;
                    }
                    if (kw(t, j, "to") or kw(t, j, "by")) return gap(cx, t[j].line, "censoring value ranges are not implemented", .{});
                    var sign: f64 = 1;
                    if (at(t, j, .minus)) {
                        sign = -1;
                        j += 1;
                    }
                    if (!at(t, j, .number)) return invalid(cx, t, j);
                    try values.append(cx.arena, sign * (std.fmt.parseFloat(f64, t[j].text) catch return invalid(cx, t, j)));
                    j += 1;
                }
                if (values.items.len == 0) return invalid(cx, t, end - 1);
                s.censor_values = values.items;
            }
        } else if (kw(t, i, "strata")) {
            // A later STRATA statement replaces an earlier one (SAS run).
            var cols: std.ArrayList(usize) = .empty;
            var j = i + 1;
            s.strata_internal = false;
            s.strata_missing = false;
            s.strata_cuts = null;
            var cut_seen = false;
            while (j < end) : (j += 1) {
                if (at(t, j, .slash)) {
                    // STRATA options (physical pp.5664-5668): ORDER=FORMATTED
                    // (default) and ORDER=INTERNAL are evidenced by SAS runs;
                    // the others stay loud (tests and grouping: STAT-LIFETEST-004).
                    var o = j + 1;
                    while (o < end) {
                        if (kw(t, o, "order") and at(t, o + 1, .eq) and o + 2 < end) {
                            // SAS run: ORDER=DATA and ORDER=FREQ are syntax
                            // errors ("expecting one of the following:
                            // FORMATTED, INTERNAL"), the step stops.
                            if (kw(t, o + 2, "internal")) s.strata_internal = true else if (kw(t, o + 2, "formatted")) s.strata_internal = false else return invalid(cx, t, o + 2);
                            o += 3;
                            continue;
                        }
                        if (kw(t, o, "missing")) {
                            s.strata_missing = true;
                            o += 1;
                            continue;
                        }
                        return gap(cx, t[o].line, "STRATA option {s} is not implemented", .{t[o].text});
                    }
                    break;
                }
                if (at(t, j, .lparen)) return invalid(cx, t, j);
                const c = try column(cx, ds, t, j);
                // SAS: "ERROR: Name is not unique!" and the step stops.
                if (std.mem.indexOfScalar(usize, cols.items, c) != null) return cx.diags.fail(error.ParseError, t[j].line, "PROC LIFETEST: STRATA variable {s} is listed more than once (name is not unique)", .{t[j].text});
                try cols.append(cx.arena, c);
                if (at(t, j + 1, .lparen)) {
                    // Interval list (SAS runs: `age(5)`, `age(3,6)`,
                    // `age(2.5, 5, 7.5)`, `age(4 to 8 by 4)`); evidenced for
                    // a single numeric STRATA variable.
                    if (ds.columns.items[c].type != .num) return gap(cx, t[j].line, "STRATA interval lists for a character variable are not verified", .{});
                    if (cut_seen) return gap(cx, t[j].line, "several STRATA interval lists are not verified", .{});
                    cut_seen = true;
                    var cuts: std.ArrayList(f64) = .empty;
                    var k = j + 2;
                    while (k < end and !at(t, k, .rparen)) {
                        if (at(t, k, .comma)) {
                            k += 1;
                            continue;
                        }
                        if (!at(t, k, .number)) return invalid(cx, t, k);
                        const first = std.fmt.parseFloat(f64, t[k].text) catch return invalid(cx, t, k);
                        k += 1;
                        if (kw(t, k, "to")) {
                            if (!at(t, k + 1, .number)) return invalid(cx, t, k + 1);
                            const last = std.fmt.parseFloat(f64, t[k + 1].text) catch return invalid(cx, t, k + 1);
                            k += 2;
                            var step: f64 = 1;
                            if (kw(t, k, "by")) {
                                if (!at(t, k + 1, .number)) return invalid(cx, t, k + 1);
                                step = std.fmt.parseFloat(f64, t[k + 1].text) catch return invalid(cx, t, k + 1);
                                k += 2;
                            }
                            if (!(step > 0) or !(last >= first)) return gap(cx, t[j].line, "this STRATA interval range is not verified", .{});
                            const count = @floor((last - first) / step * (1 + 1e-9) + 1e-9);
                            if (count > 1000) return gap(cx, t[j].line, "this STRATA interval range is not verified", .{});
                            var n: f64 = 0;
                            while (n <= count) : (n += 1) try cuts.append(cx.arena, first + n * step);
                        } else try cuts.append(cx.arena, first);
                    }
                    if (!at(t, k, .rparen) or cuts.items.len == 0) return invalid(cx, t, k);
                    for (cuts.items[1..], cuts.items[0 .. cuts.items.len - 1]) |x, y| if (!(x > y)) return gap(cx, t[j].line, "STRATA interval lists that are not strictly ascending are not verified", .{});
                    s.strata_cuts = cuts.items;
                    j = k;
                }
            }
            if (cols.items.len == 0) return invalid(cx, t, end);
            if (cut_seen and cols.items.len > 1) return gap(cx, t[i].line, "STRATA interval lists beside other STRATA variables are not verified", .{});
            s.strata = cols.items;
        } else if (kw(t, i, "freq")) {
            // A second FREQ statement is ignored: the first one wins (SAS run:
            // `freq n; freq w;` counted the n frequencies, no message).
            const first = s.frequency == null;
            const c = try numericColumn(cx, ds, t, i + 1, "FREQ");
            if (first) s.frequency = c;
            if (end != i + 2) {
                if (!first) return gap(cx, t[i].line, "FREQ options on a repeated FREQ statement are not verified", .{});
                if (end != i + 4 or !at(t, i + 2, .slash) or !(kw(t, i + 3, "notruncate") or kw(t, i + 3, "notrunc"))) return invalid(cx, t, i + 2);
                s.notruncate = true;
            }
        } else if (kw(t, i, "weight")) {
            // A second WEIGHT statement is ignored: the first one wins (SAS
            // run: `weight w; weight n;` gave the `weight w` listing).
            if (end != i + 2) return invalid(cx, t, i + 2);
            const c = try numericColumn(cx, ds, t, i + 1, "WEIGHT");
            if (s.weight == null) s.weight = c;
        } else if (kw(t, i, "id")) {
            if (end == i + 1) return invalid(cx, t, end);
            for (i + 1..end) |j| try ids.append(cx.arena, try column(cx, ds, t, j));
        } else if (kw(t, i, "by")) {
            var j = i;
            try bys.read(cx.arena, t, &j);
        } else if (kw(t, i, "format")) {
            // Procedure-local formats change only this step's descriptor.
            var j = i;
            try proc.parseProcFormat(cx.arena, t, &j, &formats);
        } else if (at(t, i, .name) and oneOf(t[i].text, &later_statements)) {
            return gap(cx, t[i].line, "{s} statement is not implemented", .{t[i].text});
        } else if (at(t, i, .name) and !kw(t, i, "x") and parser.isMidStepSkippable(t[i].text)) {
            try parser.noteUnexecuted(cx.diags, t[i..end]);
        } else if (kw(t, i, "where")) {
            s.where_statement = true;
        } else return invalid(cx, t, i);
        i = end + 1;
    }
    if (!time_seen) return cx.diags.fail(error.ParseError, 0, "PROC LIFETEST: TIME statement required", .{});
    for (formats.items) |f| if (ds.indexOf(f.name) == null) return cx.diags.fail(error.ParseError, t[0].line, "Variable {s} not found.", .{f.name});
    s.input.ds = try by.withFormats(cx.arena, ds, formats.items);
    // SAS run (`id id nid`): numeric ID columns are listed before character
    // ones, each group in statement order.
    var ordered: std.ArrayList(usize) = .empty;
    for ([_]bool{ true, false }) |want_num| for (ids.items) |c| if ((ds.columns.items[c].type == .num) == want_num) try ordered.append(cx.arena, c);
    s.ids = ordered.items;
    const pb = try bys.resolve(cx.arena, ds, cx.diags);
    const cols = try cx.arena.alloc(usize, pb.names.len);
    for (pb.names, 0..) |n, k| cols[k] = ds.indexOf(n).?;
    s.by_cols = cols;
    s.by_desc = pb.desc;
    s.notsorted = pb.notsorted;
    // select() replaces an interval variable by its interval number; only as
    // the TIME variable does it keep its values in a second role.
    if (s.strata_cuts != null) {
        const v = s.strata[0];
        if (v == s.censor or v == s.frequency or v == s.weight or std.mem.indexOfScalar(usize, s.ids, v) != null or std.mem.indexOfScalar(usize, s.by_cols, v) != null)
            return gap(cx, 0, "a STRATA interval variable that is also a censoring, FREQ, WEIGHT, ID or BY variable is not verified", .{});
    }
    return s;
}

/// INTERVALS= endpoints, physical p.5653: blank or comma separated values and
/// `x to y <by z>` ranges, optionally parenthesized. The result is ascending,
/// without duplicates, and always starts at 0.
fn intervalList(cx: proc.ProcCtx, t: []const lex.Token, index: *usize) diag.Error![]const f64 {
    var i = index.* + 2;
    const paren = at(t, i, .lparen);
    if (paren) i += 1;
    var list: std.ArrayList(f64) = .empty;
    try list.append(cx.arena, 0);
    var seen = false;
    while (true) {
        if (at(t, i, .comma)) {
            i += 1;
            continue;
        }
        if (at(t, i, .minus)) return cx.diags.fail(error.ParseError, t[i].line, "PROC LIFETEST: INTERVALS= endpoints must be nonnegative", .{});
        if (!at(t, i, .number)) break;
        const first = std.fmt.parseFloat(f64, t[i].text) catch return invalid(cx, t, i);
        i += 1;
        seen = true;
        if (!kw(t, i, "to")) {
            try list.append(cx.arena, first);
            continue;
        }
        if (!at(t, i + 1, .number)) return invalid(cx, t, i + 1);
        const last = std.fmt.parseFloat(f64, t[i + 1].text) catch return invalid(cx, t, i + 1);
        i += 2;
        var step: f64 = 1;
        if (kw(t, i, "by")) {
            if (!at(t, i + 1, .number)) return invalid(cx, t, i + 1);
            step = std.fmt.parseFloat(f64, t[i + 1].text) catch return invalid(cx, t, i + 1);
            if (!(step > 0)) return cx.diags.fail(error.ParseError, t[i].line, "PROC LIFETEST: INTERVALS= increment must be positive", .{});
            i += 2;
        }
        // ponytail: 1e-9 relative slack so that a decimal increment whose
        // multiples round just above the stop value still includes it.
        const count = @floor((last - first) / step * (1 + 1e-9) + 1e-9);
        if (!(count >= 0 and count < 100000)) return cx.diags.fail(error.ParseError, t[i - 1].line, "PROC LIFETEST: invalid INTERVALS= range", .{});
        var k: f64 = 0;
        while (k <= count) : (k += 1) try list.append(cx.arena, first + k * step);
    }
    if (!seen) return invalid(cx, t, i);
    if (paren) {
        if (!at(t, i, .rparen)) return invalid(cx, t, i);
        i += 1;
    }
    std.mem.sort(f64, list.items, {}, std.sort.asc(f64));
    var n: usize = 1;
    for (list.items[1..]) |x| {
        if (x != list.items[n - 1]) {
            list.items[n] = x;
            n += 1;
        }
    }
    index.* = i;
    return list.items[0..n];
}

pub const Obs = survival.Obs;
pub const Selected = struct {
    obs: []const Obs,
    /// One representative row per stratum level, ascending (missing first).
    levels: []const []const Value,
    read: usize,
    /// The BY group's rows (Obs.row indexes them) and its first row.
    rows: []const []const Value = &.{},
    by_row: ?[]const Value = null,
};

/// Observation selection, physical pp.5663, 5670-5671, through the shared
/// survival-data contract: a missing time or censoring value drops the
/// observation; a missing stratum value drops it unless MISSING; FREQ is
/// truncated unless NOTRUNCATE and a missing or nonpositive (after
/// truncation: below one) frequency drops it; a missing or nonpositive WEIGHT
/// drops it. ID values never select. Strata levels are ordered ascending by
/// unformatted value.
pub fn select(a: A, s: Spec, rows_all: []const []const Value) !Selected {
    // A negative time is invalid: the observation is deleted like a missing
    // one (SAS: "observations with invalid time or censoring values").
    var negative = false;
    for (rows_all) |row| negative = negative or row[s.time].num < 0;
    var rows_in = rows_all;
    if (negative) {
        var kept: std.ArrayList([]const Value) = .empty;
        for (rows_all) |row| if (!(row[s.time].num < 0)) try kept.append(a, row);
        rows_in = kept.items;
    }
    var rows = rows_in;
    if (s.strata_cuts) |cuts| {
        // Interval list: the stratum value is the interval index (missing
        // stays missing), so levels follow the intervals in ascending order.
        const v = s.strata[0];
        const copy = try a.alloc([]const Value, rows_in.len);
        for (rows_in, copy) |row, *dst| {
            const r = try a.dupe(Value, row);
            if (!std.math.isNan(row[v].num)) {
                var idx: usize = 0;
                while (idx < cuts.len and row[v].num >= cuts[idx]) idx += 1;
                r[v] = .{ .num = @floatFromInt(idx) };
            }
            dst.* = r;
        }
        rows = copy;
    }
    const c = try survival.classifyRight(a, .{
        .response = .{ .right = .{ .time = s.time, .censor = s.censor, .censor_values = s.censor_values } },
        .strata = s.strata,
        .missing = s.missing or s.strata_missing,
        .frequency = s.frequency,
        .notruncate = s.notruncate,
        .weight = s.weight,
    }, rows);
    var obs = c.obs;
    // Intervals of the TIME variable itself: the interval index
    // above must not replace the survival times.
    if (s.strata_cuts != null and s.strata[0] == s.time) {
        const copy = try a.dupe(Obs, c.obs);
        for (copy) |*o| o.time = rows_in[o.row][s.time].num;
        obs = copy;
    }
    return .{ .obs = obs, .levels = c.levels, .read = rows_all.len, .rows = rows };
}

pub const Row = struct {
    time: f64,
    censored: bool,
    survival: ?f64 = null,
    se: ?f64 = null,
    failed: usize,
    left: usize,
    freq: usize = 1,
    row: usize = 0,
    /// WEIGHT analyses: weighted cumulative failures, weighted number left and
    /// the observation's weight.
    failed_w: f64 = 0,
    left_w: f64 = 0,
    weight: f64 = 1,
    /// FREQ counts as reals (NOTRUNCATE fractional frequencies): cumulative
    /// failures, number left and the observation's frequency.
    failed_f: f64 = 0,
    left_f: f64 = 0,
    freq_f: f64 = 1,
};
pub const Quartile = struct { estimate: ?f64 = null, lower: ?f64 = null, upper: ?f64 = null };
pub const Stratum = struct {
    rows: []Row,
    total: usize,
    failed: usize,
    event_times: []f64,
    at_risk: []f64,
    deaths: []f64,
    survival: []f64,
    se: []?f64,
    quartiles: [3]Quartile = @splat(.{}),
    mean: f64 = 0,
    mean_se: ?f64 = null,
    last_censored: bool = false,
    tied_events: bool = false,
    /// Frequency-weighted totals for the censoring summary (equal to
    /// `total`/`failed` for integer FREQ values).
    total_f: f64 = 0,
    failed_f: f64 = 0,
    /// A displayed quantity whose rule the specification does not settle.
    unverified: ?[]const u8 = null,
    /// A quartile-limit rule the specification does not settle; only the
    /// estimates page shows quartiles, so NOTABLE listings are unaffected.
    quartile_unverified: ?[]const u8 = null,
};
const z975: f64 = 1.959963984540054;
/// ponytail: a product-limit estimate is a product of at most D correctly
/// rounded ratios, so its relative error is below D*2^-52; 1e-12 separates
/// "exactly equal to 1-p" from the next attainable value for D < 4000.
const equal_tolerance: f64 = 1e-12;

/// Integer replication count of an observation; render() gaps fractional
/// (NOTRUNCATE) frequencies before any estimate is listed.
fn units(o: Obs) usize {
    return @intFromFloat(@max(o.freq, 0));
}

fn obsLess(_: void, x: Obs, y: Obs) bool {
    if (x.time != y.time) return x.time < y.time;
    if (x.event != y.event) return x.event and !y.event;
    // Tied events with FREQ list the larger frequency first, equal ones in
    // data order (SAS runs: freq 11 before 7, 8 before 4, 1 before 0.75;
    // freq 1 and 1 keep data order). ponytail: tied censored rows with
    // different frequencies have no SAS listing; render() gaps them.
    if (x.event) return x.freq > y.freq;
    return false;
}

/// Tied censored observations with different FREQ values (row order not
/// evidenced by a SAS listing).
pub fn censoredTieOrderUnverified(obs: []const Obs) bool {
    for (obs, 0..) |x, i| for (obs[i + 1 ..]) |y| {
        if (!x.event and !y.event and x.time == y.time and x.stratum == y.stratum and x.freq != y.freq) return true;
    };
    return false;
}

/// Kaplan-Meier estimate with Greenwood standard error, quartiles with
/// log-log limits and the restricted mean, physical pp.5671-5673.
pub fn productLimit(a: A, input: []const Obs) !Stratum {
    return productLimitImpl(a, input, false);
}

/// The adjusted Kaplan-Meier estimate (AKME, Xie and Liu 2005) for the WEIGHT
/// statement, physical p.5673: weighted events and risk sets in the product,
/// variance S(t)^2 * sum (d_w/Y_w) / (M_j (1 - d_w/Y_w)) with the effective
/// risk-set size M_j = (sum w)^2 / sum w^2. The restricted-mean variance uses
/// the same increments and the unweighted event count in m/(m-1) (verified
/// against a SAS listing of invented data).
pub fn productLimitWeighted(a: A, input: []const Obs) !Stratum {
    return productLimitImpl(a, input, true);
}

fn productLimitImpl(a: A, input: []const Obs, weighted: bool) !Stratum {
    const obs = try a.dupe(Obs, input);
    std.mem.sort(Obs, obs, {}, obsLess);
    var rows: std.ArrayList(Row) = .empty;
    var times: std.ArrayList(f64) = .empty;
    var risk: std.ArrayList(f64) = .empty;
    var deaths: std.ArrayList(f64) = .empty;
    var surv: std.ArrayList(f64) = .empty;
    var ses: std.ArrayList(?f64) = .empty;
    var increments: std.ArrayList(f64) = .empty;
    var left_w: f64 = 0;
    var failed_w: f64 = 0;
    // With FREQ each observation stands for `freq` copies of its weight
    // (SAS run, WEIGHT with FREQ: Number columns hold sums of freq x weight).
    for (obs) |o| left_w += o.freq * o.weight;
    var st: Stratum = .{ .rows = &.{}, .total = obs.len, .failed = 0, .event_times = &.{}, .at_risk = &.{}, .deaths = &.{}, .survival = &.{}, .se = &.{} };
    var s: f64 = 1;
    var greenwood: f64 = 0;
    // FREQ replicates an observation (physical p.5663): one listing row per
    // observation, its count added to the failed/left columns at once.
    var left: usize = 0;
    for (obs) |o| left += units(o);
    st.total = left;
    var left_f: f64 = 0;
    var failed_f: f64 = 0;
    for (obs) |o| {
        left_f += o.freq;
        st.total_f += o.freq;
        if (o.event) st.failed_f += o.freq;
    }
    var i: usize = 0;
    while (i < obs.len) {
        var j = i;
        var d: usize = 0;
        var d_f: f64 = 0;
        var event_rows: usize = 0;
        while (j < obs.len and obs[j].time == obs[i].time) : (j += 1) {
            if (obs[j].event) {
                d += units(obs[j]);
                d_f += obs[j].freq;
                event_rows += 1;
            }
        }
        if (d > 0 and weighted) {
            var dw: f64 = 0;
            var squares: f64 = 0;
            for (obs[i..j]) |o| if (o.event) {
                dw += o.freq * o.weight;
            };
            for (obs[i..]) |o| squares += o.freq * o.weight * o.weight;
            const ratio = dw / left_w;
            s *= 1 - ratio;
            var se: ?f64 = null;
            var increment: f64 = 0;
            if (d < left) {
                increment = ratio / ((left_w * left_w / squares) * (1 - ratio));
                greenwood += increment;
                se = s * @sqrt(greenwood);
            } else s = 0;
            if (d > 1) st.tied_events = true;
            const n: f64 = @floatFromInt(left);
            for (obs[i .. i + event_rows], 0..) |o, k| {
                left -= units(o);
                st.failed += units(o);
                left_w -= o.freq * o.weight;
                failed_w += o.freq * o.weight;
                const last = k + 1 == event_rows;
                try rows.append(a, .{ .time = o.time, .censored = false, .survival = if (last) s else null, .se = if (last) se else null, .failed = st.failed, .left = left, .row = o.row, .failed_w = failed_w, .left_w = @max(left_w, 0), .weight = o.weight, .freq_f = o.freq });
            }
            try times.append(a, obs[i].time);
            try risk.append(a, n);
            try deaths.append(a, @floatFromInt(d));
            try surv.append(a, s);
            try ses.append(a, se);
            try increments.append(a, increment);
        } else if (d_f > 0) {
            // Real-valued counts: identical to the integer product limit
            // and Greenwood sum for integer FREQ values; NOTRUNCATE
            // fractional frequencies enter as counts (SAS listing: 1 -
            // 0.5/14.5, SE 0.0479 = S sqrt(0.5/(14.5*14))).
            const n = left_f;
            const df = d_f;
            s *= (n - df) / n;
            var se: ?f64 = null;
            if (df < n) {
                greenwood += df / (n * (n - df));
                se = s * @sqrt(greenwood);
            } else s = 0;
            if (event_rows > 1 or df > 1) st.tied_events = true;
            for (obs[i .. i + event_rows], 0..) |o, k| {
                left -= units(o);
                st.failed += units(o);
                left_f -= o.freq;
                failed_f += o.freq;
                const last = k + 1 == event_rows;
                try rows.append(a, .{ .time = o.time, .censored = false, .survival = if (last) s else null, .se = if (last) se else null, .failed = st.failed, .left = left, .freq = units(o), .row = o.row, .failed_f = failed_f, .left_f = @max(left_f, 0), .freq_f = o.freq });
            }
            try times.append(a, obs[i].time);
            try risk.append(a, n);
            try deaths.append(a, df);
            try surv.append(a, s);
            try ses.append(a, se);
        }
        for (obs[i + event_rows .. j]) |o| {
            left -= units(o);
            left_w -= o.freq * o.weight;
            left_f -= o.freq;
            try rows.append(a, .{ .time = o.time, .censored = true, .failed = st.failed, .left = left, .freq = units(o), .row = o.row, .failed_w = failed_w, .left_w = @max(left_w, 0), .weight = o.weight, .failed_f = failed_f, .left_f = @max(left_f, 0), .freq_f = o.freq });
        }
        i = j;
    }
    st.rows = rows.items;
    st.event_times = times.items;
    st.at_risk = risk.items;
    st.deaths = deaths.items;
    st.survival = surv.items;
    st.se = ses.items;
    st.last_censored = obs.len > 0 and !obs[obs.len - 1].event;
    const count = times.items.len;
    if (count == 0) {
        st.unverified = "a stratum without events";
        return st;
    }
    // A single event time whose estimate is 0 (every other observation
    // censored earlier): no point is eligible and both limits are missing
    // (SAS run, corpus stat_lifetest_multi_strata stratum 2); the general
    // empty-set rule below covers it.
    for ([_]f64{ 0.75, 0.5, 0.25 }, 0..) |p, q| {
        const target = 1 - p;
        for (surv.items, 0..) |value, k| {
            if (@abs(value - target) <= equal_tolerance) {
                // A plateau after the last event time ends at a censored time,
                // so the midpoint is undefined and the estimate is missing
                // (SAS listing with MISSING: 75th percentile of stratum A).
                if (k + 1 < count) st.quartiles[q].estimate = (times.items[k] + times.items[k + 1]) / 2;
                break;
            }
            if (value < target) {
                st.quartiles[q].estimate = times.items[k];
                break;
            }
        }
        // Brookmeyer-Crowley set under g(x) = log(-log(x)), g'(x) = 1/(x log x).
        var first: ?usize = null;
        var last: ?usize = null;
        for (surv.items, ses.items, 0..) |value, se, k| {
            // At S = 0 the statistic is undefined. The SAS listing behind the
            // default stratified fixture leaves the upper limit missing when
            // the event time just before it is in the set, and the guide's
            // Figure 77.4 median (upper 253 although S reaches 0 at 323)
            // shows the point does not rejoin a set that has already ended:
            // it only extends a set that reaches the preceding event time.
            const inside = if (se) |e| (e > 0 and @abs((@log(-@log(value)) - @log(-@log(target))) / (e / (value * @log(value)))) <= z975) else (k > 0 and last != null and last.? == k - 1);
            // A survival-0 point never starts a set (SAS runs: integer FREQ
            // and WEIGHT with FREQ, 75th percentile `.` `.` when no earlier
            // event time is inside).
            if (inside) {
                if (first == null) first = k;
                last = k;
            }
        }
        if (first) |k| {
            st.quartiles[q].lower = times.items[k];
            if (last.? + 1 < count) st.quartiles[q].upper = times.items[last.? + 1];
        }
        // An empty confidence set lists both limits missing (SAS runs:
        // integer FREQ 25th percentile, estimate 3, limits `.` `.`).
    }
    // Mean restricted to the largest event time; variance with m/(m-1).
    var previous_time: f64 = 0;
    var previous_s: f64 = 1;
    for (times.items, surv.items) |time, value| {
        st.mean += previous_s * (time - previous_time);
        previous_time = time;
        previous_s = value;
    }
    var variance: f64 = 0;
    var m: f64 = 0;
    for (deaths.items) |d| m += d;
    for (0..count) |k| {
        var area: f64 = 0;
        for (k + 1..count) |l| area += surv.items[l - 1] * (times.items[l] - times.items[l - 1]);
        const n = risk.items[k];
        const d = deaths.items[k];
        if (weighted) variance += area * area * increments.items[k] else if (n > d) variance += area * area * d / (n * (n - d));
    }
    // With a single event the m/(m-1) factor is undefined: SAS prints the
    // standard error as missing (SAS run, stratum with one event).
    if (m > 1) st.mean_se = @sqrt(variance * m / (m - 1));
    return st;
}

pub const Homogeneity = struct {
    logrank: []f64,
    wilcoxon: []f64,
    logrank_cov: []f64,
    wilcoxon_cov: []f64,
    /// -2 log likelihood ratio under the exponential model.
    lr: f64,
};

/// K-sample log-rank and Wilcoxon (weight = pooled number at risk) statistics
/// with their hypergeometric covariances, and the exponential likelihood
/// ratio statistic.
pub fn homogeneity(a: A, obs: []const Obs, k: usize) !Homogeneity {
    const h: Homogeneity = .{ .logrank = try a.alloc(f64, k), .wilcoxon = try a.alloc(f64, k), .logrank_cov = try a.alloc(f64, k * k), .wilcoxon_cov = try a.alloc(f64, k * k), .lr = 0 };
    @memset(h.logrank, 0);
    @memset(h.wilcoxon, 0);
    @memset(h.logrank_cov, 0);
    @memset(h.wilcoxon_cov, 0);
    const n_k = try a.alloc(f64, k);
    const d_k = try a.alloc(f64, k);
    const events = try a.alloc(f64, k);
    const exposure = try a.alloc(f64, k);
    @memset(events, 0);
    @memset(exposure, 0);
    for (obs) |o| {
        exposure[o.stratum] += o.freq * o.time;
        if (o.event) events[o.stratum] += o.freq;
    }
    for (obs, 0..) |pivot, index| {
        if (!pivot.event) continue;
        var earlier = false;
        for (obs[0..index]) |o| earlier = earlier or (o.event and o.time == pivot.time);
        if (earlier) continue;
        @memset(n_k, 0);
        @memset(d_k, 0);
        for (obs) |o| {
            if (o.time >= pivot.time) n_k[o.stratum] += o.freq;
            if (o.event and o.time == pivot.time) d_k[o.stratum] += o.freq;
        }
        var n: f64 = 0;
        var d: f64 = 0;
        for (n_k, d_k) |x, y| {
            n += x;
            d += y;
        }
        for (0..k) |g| {
            h.logrank[g] += d_k[g] - d * n_k[g] / n;
            h.wilcoxon[g] += n * (d_k[g] - d * n_k[g] / n);
        }
        if (n > 1) for (0..k) |g| for (0..k) |l| {
            const v = d * (n - d) / (n - 1) * (n_k[g] / n) * ((if (g == l) @as(f64, 1) else 0) - n_k[l] / n);
            h.logrank_cov[g * k + l] += v;
            h.wilcoxon_cov[g * k + l] += n * n * v;
        };
    }
    var total_events: f64 = 0;
    var total_exposure: f64 = 0;
    var lr: f64 = 0;
    for (events, exposure) |d, time| {
        total_events += d;
        total_exposure += time;
        if (d > 0) lr += d * @log(d / time);
    }
    if (total_events > 0) lr -= total_events * @log(total_events / total_exposure);
    var result = h;
    result.lr = 2 * lr;
    return result;
}

/// Weighted (adjusted) log-rank test with the WEIGHT statement, physical
/// p.5682 (Xie and Liu 2005, 2011): v_k = sum_j (d^w_jk - Y^w_jk d^w_j / Y^w_j)
/// and V_kh = sum_j d_j (Y_j - d_j) / (Y_j (Y_j - 1)) sum_i c_ik c_ih over the
/// risk set, c_ik = w_i (I(X_i = k) - Y^w_jk / Y^w_j); the guide's V_kk and
/// V_kh terms are exactly these products. The Wilcoxon version multiplies
/// each event time by the weighted number at risk Y^w_j (verified against a
/// SAS listing of invented data). SAS lists no likelihood-ratio test here.
/// With FREQ, an observation of frequency f enters the weighted sums as
/// f x w, the unweighted counts d_j and Y_j as f, and the covariance as ONE
/// term with c_ik scaled by f x w (not f terms of w): SAS listings of
/// invented data (corpus stat_lifetest_weight_freq_strata) match only this.
pub fn weightedHomogeneity(a: A, obs: []const Obs, k: usize) !Homogeneity {
    const h: Homogeneity = .{ .logrank = try a.alloc(f64, k), .wilcoxon = try a.alloc(f64, k), .logrank_cov = try a.alloc(f64, k * k), .wilcoxon_cov = try a.alloc(f64, k * k), .lr = 0 };
    @memset(h.logrank, 0);
    @memset(h.wilcoxon, 0);
    @memset(h.logrank_cov, 0);
    @memset(h.wilcoxon_cov, 0);
    const yw = try a.alloc(f64, k);
    const dw = try a.alloc(f64, k);
    for (obs, 0..) |pivot, index| {
        if (!pivot.event) continue;
        var earlier = false;
        for (obs[0..index]) |o| earlier = earlier or (o.event and o.time == pivot.time);
        if (earlier) continue;
        @memset(yw, 0);
        @memset(dw, 0);
        var n: f64 = 0;
        var d: f64 = 0;
        for (obs) |o| {
            if (o.time >= pivot.time) {
                yw[o.stratum] += o.freq * o.weight;
                n += o.freq;
            }
            if (o.event and o.time == pivot.time) {
                dw[o.stratum] += o.freq * o.weight;
                d += o.freq;
            }
        }
        var y_total: f64 = 0;
        var d_total: f64 = 0;
        for (yw, dw) |x, y| {
            y_total += x;
            d_total += y;
        }
        for (0..k) |g| {
            const v = dw[g] - yw[g] * d_total / y_total;
            h.logrank[g] += v;
            h.wilcoxon[g] += y_total * v;
        }
        if (n > 1) {
            const factor = d * (n - d) / (n * (n - 1));
            for (obs) |o| if (o.time >= pivot.time) for (0..k) |g| for (0..k) |l| {
                const cg = o.freq * o.weight * ((if (o.stratum == g) @as(f64, 1) else 0) - yw[g] / y_total);
                const cl = o.freq * o.weight * ((if (o.stratum == l) @as(f64, 1) else 0) - yw[l] / y_total);
                h.logrank_cov[g * k + l] += factor * cg * cl;
                h.wilcoxon_cov[g * k + l] += y_total * y_total * factor * cg * cl;
            };
        }
    }
    return h;
}

pub fn chiProbability(x: f64, df: f64) f64 {
    return 1 - fns.gammaP(df / 2, x / 2);
}

pub const Equality = struct { chi: f64, df: usize };
/// ponytail: a pivot below 1e-9 of its original diagonal is treated as a
/// linear dependency. The K x K rank covariance has zero row sums, so its
/// dependent pivot is pure rounding (about 1e-16 relative); a matrix that is
/// merely ill conditioned to 1e-9 would need a scaled decomposition.
const singular_tolerance: f64 = 1e-9;

/// Homogeneity statistic v' V^- v, physical p.5682: V^- is the generalized
/// inverse obtained by eliminating the diagonal pivots in order and skipping
/// linearly dependent ones; the degrees of freedom are the rank of V.
pub fn quadraticForm(a: A, v: []const f64, cov: []const f64, k: usize) !Equality {
    const m = try a.dupe(f64, cov);
    const y = try a.dupe(f64, v);
    var result: Equality = .{ .chi = 0, .df = 0 };
    for (0..k) |p| {
        const pivot = m[p * k + p];
        if (!(pivot > singular_tolerance * cov[p * k + p])) continue;
        result.chi += y[p] * y[p] / pivot;
        result.df += 1;
        for (p + 1..k) |i| {
            const f = m[i * k + p] / pivot;
            y[i] -= f * y[p];
            for (p..k) |j| m[i * k + j] -= f * m[p * k + j];
        }
    }
    return result;
}

/// Per-BY-group selections; raises the documented data errors.
pub fn plan(cx: proc.ProcCtx, s: Spec) diag.Error![]Selected {
    const slices = try by.checkedSlices(cx.arena, s.input.ds, s.by_cols, s.by_desc, s.notsorted, cx.diags);
    const groups = try cx.arena.alloc(Selected, slices.len);
    for (slices, groups) |slice, *group| {
        group.* = try select(cx.arena, s, slice.rows);
        group.by_row = slice.rep;
    }
    return groups;
}

fn fixed(a: A, x: f64, decimals: usize) ![]const u8 {
    return std.fmt.allocPrint(a, "{d:.[1]}", .{ x, decimals });
}
/// Covariance cells: an exact decimal half tie rounds away from zero, also
/// when the computed value lands a few ulps below the tie (SAS run: the
/// exact log-rank variance 1.094375 prints 1.09438; corpus
/// stat_lifetest_strata_intervals). ponytail: only the covariance tables are
/// evidenced; the survival column of the guide's Getting Started listing
/// keeps the binary rounding (0.3187), so the rule is not applied globally.
fn halfAway(x: f64, decimals: usize) f64 {
    if (decimals > 15 or !std.math.isFinite(x)) return x;
    const scale = std.math.pow(f64, 10, @floatFromInt(decimals));
    const y = @abs(x) * scale;
    return std.math.copysign(@floor(y + 0.5 + 16 * std.math.floatEps(f64) * @max(1, y)) / scale, x);
}
fn padRight(a: A, out: *Out, text: []const u8, width: usize) !void {
    if (text.len < width) try out.appendNTimes(a, ' ', width - text.len);
    try out.appendSlice(a, text);
}
fn padLeft(a: A, out: *Out, text: []const u8, width: usize) !void {
    try out.appendSlice(a, text);
    if (text.len < width) try out.appendNTimes(a, ' ', width - text.len);
}
/// Survival-table probabilities: exact 0 prints as 0, otherwise 4 decimals.
fn probability(a: A, out: *Out, value: ?f64) !void {
    const x = value orelse return padRight(a, out, ".", 12);
    // Below 0.01 SAS keeps three significant digits (SAS run: Failure
    // 0.5/85.5 = 0.005848 prints 0.00585), below 0.001 six decimals
    // (0.000083); below 0.0001 render() gaps.
    // The thresholds tolerate binary noise (1 - 0.99 prints 0.0100).
    const noise = 1 - 1e-9;
    try padRight(a, out, if (x == 0) "0" else if (@abs(x) < 0.001 * noise) try fixed(a, x, 6) else if (@abs(x) < 0.01 * noise) try fixed(a, x, 5) else try fixed(a, x, 4), 12);
}

/// A listed survival, failure or standard error in (0, 0.0001), whose
/// display has no SAS listing.
fn tinyProbability(st: Stratum) bool {
    for (st.rows) |row| {
        if (row.survival) |x| if ((x > 0 and x < 0.0001) or (1 - x > 0 and 1 - x < 0.0001)) return true;
        if (!row.censored) if (row.se) |x| if (x > 0 and x < 0.0001) return true;
    }
    return false;
}
/// Time-scale values share one decimal count per listing (see timeDecimals);
/// a missing value puts its period under the decimal point.
fn timeCell(a: A, out: *Out, value: ?f64, decimals: usize) !void {
    if (value) |x| return padRight(a, out, try fixed(a, x, decimals), 12);
    try out.appendNTimes(a, ' ', 11 - decimals);
    try out.append(a, '.');
    try out.appendNTimes(a, ' ', decimals);
}
/// Decimals of the time column, the quartiles and the mean: six significant
/// digits for the largest time (SAS listings with largest times below 10, in
/// [10, 100), [100, 1000), [1000, 10000) and [10000, 100000): 5, 4, 3, 2 and 1
/// decimals, the 0 row included). Larger or negative times have no SAS
/// listing: null, gap.
pub fn timeDecimals(obs: []const Obs) ?usize {
    var top: f64 = 0;
    for (obs) |o| {
        if (o.time < 0) return null;
        top = @max(top, o.time);
    }
    if (!(top < 100000)) return null;
    return 6 - @max(intDigits(top), 1);
}

/// Integer digits of |x| (0 below 1).
fn intDigits(x: f64) usize {
    var n: usize = 0;
    var v = @abs(x);
    while (v >= 1) : (v /= 10) n += 1;
    return n;
}
/// Decimals SAS prints in a rank-statistic or covariance column: the column
/// shares one count, set by its largest magnitude, so that the column shows
/// `significant` digits (5 for rank statistics, 6 for covariances; below one
/// the rank statistics keep 5 decimals, the covariances 6). Evidenced by SAS
/// listings for column maxima in [0.1, limit); outside that range, or where a
/// per-value rule would print differently from the per-column one and the
/// listings do not tell which applies, the caller gaps.
fn columnDecimals(values: []const f64, significant: usize, below_one: usize, limit: f64) ?usize {
    var top: f64 = 0;
    for (values) |x| top = @max(top, @abs(x));
    if (!(top >= 0.1 and top < limit)) return null;
    const digits = intDigits(top);
    return if (digits == 0) below_one else significant - digits;
}
/// `covarianceText` decimals meaning BEST8. cells.
const best_cells = std.math.maxInt(usize);
/// A covariance cell in an 8-column field: a negative value below one drops
/// its leading zero when it would not fit (SAS listing `-.962222`).
fn covarianceText(a: A, x: f64, decimals: usize) ![]const u8 {
    if (decimals == best_cells) return format.bestNumW(a, x, 8);
    const text = try fixed(a, halfAway(x, decimals), decimals);
    if (text.len > 8 and std.mem.startsWith(u8, text, "-0.")) return std.fmt.allocPrint(a, "-{s}", .{text[2..]});
    return text;
}
/// Every page of the listing starts like this: the titles after one blank
/// line, then inside a BY group the BY line, then the procedure title (SAS
/// listings with TITLE and BY: the titles repeat on every page).
fn pageHead(a: A, body: *Out, s: Spec, byline: []const u8) !void {
    if (s.titles) |titles| if (anyTitle(titles)) {
        try body.append(a, '\n');
        try titles.emitTitles(a, body);
    };
    if (byline.len > 0) try body.print(a, "\n{s}\n", .{byline});
    try body.appendSlice(a, "\nThe LIFETEST Procedure\n");
}

fn anyTitle(titles: *const Titles) bool {
    for (titles.titles) |line| if (line != null) return true;
    return false;
}

/// Weighted-count cells: 12 wide, exact zero as 0, otherwise 4 decimals.
/// A censoring-summary count: BEST12. text (SAS listing of fractional FREQ
/// sums `14.5 7.75 6.75`; integer sums print as integers).
fn countText(a: A, x: f64) ![]const u8 {
    return std.mem.trim(u8, try format.bestNum(a, x), " ");
}

/// Some FREQ value is not an integer (FREQ / NOTRUNCATE).
fn isFractional(sel: Selected) bool {
    for (sel.obs) |o| if (o.freq != @floor(o.freq)) return true;
    return false;
}

fn weightCell(a: A, out: *Out, x: f64) !void {
    // ponytail: a weighted number left that cancels to rounding noise is 0.
    // Four decimals below 100; one decimal from 100, where an exact decimal
    // tie rounds away from zero (SAS listings: 248.55 prints 248.6).
    try padRight(a, out, if (@abs(x) < 1e-9) "0" else if (@abs(x) >= 100) try fixed(a, halfAway(x, 1), 1) else try fixed(a, x, 4), 12);
}

/// The listing NOTE after the censoring summary when selection dropped
/// observations (SAS runs: "NOTE: 3 observations with invalid time,
/// censoring, or strata values were deleted.", "1 observation with invalid
/// time values was deleted."): the roles present, in the order time,
/// censoring, frequency, weight, strata; one BY group counts its own rows.
fn deletedNote(a: A, body: *Out, s: Spec, sel: Selected) !void {
    const dropped = sel.read - sel.obs.len;
    if (dropped == 0) return;
    const list = try roleList(a, s);
    if (dropped == 1)
        try body.print(a, "\nNOTE: 1 observation with invalid {s} values was deleted.\n", .{list})
    else
        try body.print(a, "\nNOTE: {d} observations with invalid {s} values were deleted.\n", .{ dropped, list });
}

/// The roles named by the deleted-observation NOTE.
fn roleList(a: A, s: Spec) ![]const u8 {
    var roles: [5][]const u8 = undefined;
    var n: usize = 0;
    for ([_]struct { on: bool, name: []const u8 }{
        .{ .on = true, .name = "time" },
        .{ .on = s.censor != null, .name = "censoring" },
        .{ .on = s.frequency != null, .name = "frequency" },
        .{ .on = s.weight != null, .name = "weight" },
        .{ .on = s.strata.len > 0, .name = "strata" },
    }) |r| if (r.on) {
        roles[n] = r.name;
        n += 1;
    };
    var list: Out = .empty;
    for (roles[0..n], 0..) |r, k| {
        if (k > 0) try list.appendSlice(a, if (n == 2) " or " else if (k == n - 1) ", or " else ", ");
        try list.appendSlice(a, r);
    }
    return list.items;
}

/// Indent of the centred "Product-Limit Survival Estimates" title: the
/// table ends at column 65, 73 with a Freq column, plus 4 and the width of
/// each ID column; the title is centred with the odd space on the left
/// (SAS listings: 17, 21, 23, 25, 27 and 29).
fn titleIndent(s: Spec, weighted: bool) usize {
    if (weighted) return if (s.frequency != null and s.weight != null) 31 else 25;
    var w: usize = if (s.frequency != null) 73 else 65;
    for (s.ids) |c| w += 4 + idWidth(s.input.ds.columns.items[c]);
    return (w - 31) / 2;
}

/// ID column width: the length of a character variable, 8 for a numeric
/// one, 12 for a numeric one with a user VALUE format (SAS run).
fn idWidth(info: anytype) usize {
    if (info.type == .num and info.format != null) return 12;
    return if (info.type == .char) info.len orelse 8 else 8;
}

/// A numeric variable whose format is a user VALUE format named without a
/// width (`idf.`), the only formatted ID shape with a SAS listing.
fn userValueFormat(info: anytype) bool {
    if (info.type != .num) return false;
    const spec = format.parseSpec(info.format.?);
    if (spec.is_char or spec.w != 0 or spec.name.len == 0) return false;
    for (format.userFormats()) |uf| if (!uf.is_char and !uf.is_picture and std.ascii.eqlIgnoreCase(uf.name, spec.name)) return true;
    return false;
}

/// The ID cells of one product-limit row (`row` null: the time-0 row, blank
/// character and `.` numeric cells), each 4 spaces plus the column width.
fn idCells(a: A, body: *Out, s: Spec, sel: Selected, row: ?usize) !void {
    const ds = s.input.ds;
    for (s.ids) |c| {
        const info = ds.columns.items[c];
        try body.appendSlice(a, "    ");
        if (info.type == .num and info.format != null) {
            // Formatted numeric ID (SAS run, `idf.`): a matched label
            // left-aligned in 12, an unmatched value (BEST text) and `.`
            // right-aligned.
            const x = if (row) |r| sel.rows[r][c].num else std.math.nan(f64);
            const best = if (std.math.isNan(x)) "." else std.mem.trim(u8, try format.bestNum(a, x), " ");
            const text = if (std.math.isNan(x)) "." else std.mem.trim(u8, try format.apply(a, .{ .num = x }, info.format.?), " ");
            if (std.mem.eql(u8, text, best)) try padRight(a, body, best, 12) else try padLeft(a, body, text, 12);
        } else if (info.type == .num) {
            const x = if (row) |r| sel.rows[r][c].num else std.math.nan(f64);
            try padRight(a, body, if (std.math.isNan(x)) "." else std.mem.trim(u8, try format.bestNum(a, x), " "), idWidth(info));
        } else try padLeft(a, body, if (row) |r| std.mem.trimEnd(u8, sel.rows[r][c].str, " ") else "", idWidth(info));
    }
}

/// One estimates page: product-limit table, quartiles and restricted mean.
/// `extra`: 0 below 10 observations in the largest stratum, 1 for 10-999, 2
/// from 1000; each step moves the Number Failed column one place wider and the
/// trailing gap (or Freq column) one place narrower (SAS listings).
fn stratumPage(a: A, body: *Out, s: Spec, sel: Selected, st: Stratum, stratum_line: ?[]const u8, byline: []const u8, indent: usize, extra: usize, tdec: usize) !void {
    const ds = s.input.ds;
    const time_name = ds.columns.items[s.time].name;
    const weighted = s.weight != null;
    const fractional = isFractional(sel);
    try pageHead(a, body, s, byline);
    // Without STRATA the page has no stratum line (SAS listing).
    if (stratum_line) |line| try body.print(a, " \n{s}\n\n", .{line}) else try body.append(a, '\n');
    {
        try body.appendNTimes(a, ' ', indent);
        try body.appendSlice(a, "Product-Limit Survival Estimates\n \n");
        // Fractional FREQ values (SAS listing): the weighted layout's
        // 12-wide 4-decimal Number columns without the "Weighted" header,
        // the Freq column 12 wide.
        try body.appendSlice(a, if (weighted) "                                     Survival          Weighted\n                                     Standard     Number      Number\n" else if (fractional) "                                     Survival\n                                     Standard     Number      Number\n" else "                                     Survival\n                                     Standard    Number    Number\n");
        try padRight(a, body, time_name, 8);
        try body.appendSlice(a, if (weighted and s.frequency != null) "     Survival    Failure      Error       Failed       Left          Freq      Weight" else if (weighted) "     Survival    Failure      Error       Failed       Left        Weight" else if (fractional) "     Survival    Failure      Error       Failed       Left          Freq" else "     Survival    Failure      Error      Failed     Left");
        if (s.frequency != null and !fractional and !weighted) try body.appendSlice(a, "     Freq");
        for (s.ids, 0..) |c, n| {
            const info = ds.columns.items[c];
            // The header row's Left ends one place before the data column.
            if (n == 0 and s.frequency == null) try body.append(a, ' ');
            try body.appendSlice(a, "    ");
            if (info.type == .num) try padRight(a, body, info.name, idWidth(info)) else try body.appendSlice(a, info.name);
        }
        try body.appendSlice(a, "\n\n");
        if (weighted) {
            var sum: f64 = 0;
            for (st.rows) |row| sum += row.freq_f * row.weight;
            try padRight(a, body, try fixed(a, 0, tdec), 8);
            try body.appendSlice(a, "       1.0000           0           0");
            try weightCell(a, body, 0);
            try weightCell(a, body, sum);
            if (s.frequency != null) try weightCell(a, body, 0);
            try weightCell(a, body, 0);
            try body.append(a, '\n');
        } else if (fractional) {
            try padRight(a, body, try fixed(a, 0, tdec), 8);
            try body.appendSlice(a, "       1.0000           0           0");
            try weightCell(a, body, 0);
            try weightCell(a, body, st.total_f);
            try weightCell(a, body, 0);
            try body.append(a, '\n');
        } else {
            try padRight(a, body, try fixed(a, 0, tdec), 8);
            try body.print(a, "       1.0000           0           0{d:>[2]}{d:>10}", .{ 0, st.total, 7 + extra });
        }
        // The Freq and ID columns keep their position in the wider layouts.
        if (weighted or fractional) {} else {
            if (s.frequency != null) try body.print(a, "{d:>[1]}", .{ 0, 11 - extra }) else try body.appendNTimes(a, ' ', 3 - extra);
            try idCells(a, body, s, sel, null);
            try body.append(a, '\n');
        }
        var any_censored = false;
        for (st.rows) |row| {
            any_censored = any_censored or row.censored;
            try padRight(a, body, try fixed(a, row.time, tdec), 8);
            try body.append(a, if (row.censored) '*' else ' ');
            try probability(a, body, row.survival);
            try probability(a, body, if (row.survival) |x| 1 - x else null);
            // The standard error is undefined once the estimate reaches 0.
            try probability(a, body, if (row.censored) null else row.se);
            if (weighted) {
                try weightCell(a, body, row.failed_w);
                try weightCell(a, body, row.left_w);
                if (s.frequency != null) try weightCell(a, body, row.freq_f);
                try weightCell(a, body, row.weight);
                try body.append(a, '\n');
                continue;
            }
            if (fractional) {
                try weightCell(a, body, row.failed_f);
                try weightCell(a, body, row.left_f);
                try weightCell(a, body, row.freq_f);
                try body.append(a, '\n');
                continue;
            }
            try body.print(a, "{d:>[2]}{d:>10}", .{ row.failed, row.left, 7 + extra });
            if (s.frequency != null) try body.print(a, "{d:>[1]}", .{ row.freq, 11 - extra }) else try body.appendNTimes(a, ' ', 3 - extra);
            try idCells(a, body, s, sel, row.row);
            try body.append(a, '\n');
        }
        if (any_censored) try body.appendSlice(a, "\nNOTE: The marked survival times are censored observations.\n");
        try body.appendSlice(a, "\n\n");
    }
    try body.print(a, "Summary Statistics for Time Variable {s}\n\n                   Quartile Estimates\n \n              Point         95% Confidence Interval\nPercent    Estimate    Transform      [Lower      Upper)\n\n", .{time_name});
    for ([_]usize{ 75, 50, 25 }, st.quartiles) |percent, q| {
        try body.print(a, "{d:>7}", .{percent});
        try timeCell(a, body, q.estimate, tdec);
        try body.appendSlice(a, "    LOGLOG   ");
        try timeCell(a, body, q.lower, tdec);
        try timeCell(a, body, q.upper, tdec);
        try body.append(a, '\n');
    }
    try body.appendSlice(a, "\n\n            Standard\n    Mean       Error\n\n");
    try padRight(a, body, try fixed(a, st.mean, tdec), 8);
    try timeCell(a, body, st.mean_se, tdec);
    try body.append(a, '\n');
    // ponytail: the note is wrapped as the reference wraps it at LINESIZE=160.
    if (st.last_censored) try body.appendSlice(a, "\nNOTE: The mean survival time and its standard error were underestimated because the largest observation was censored and the estimation was restricted to the \n      largest event time.\n");
}

/// Number Failed/Left layout from the largest stratum size: the Failed column
/// is 7 wide below 10 observations, 8 from 10 and 9 from 1000 (FREQ, ID and
/// plain alike); sizes of 100000 and more have no SAS listing.
fn countColumns(cx: proc.ProcCtx, strata: []const Stratum) diag.Error!usize {
    var largest: usize = 0;
    for (strata) |st| largest = @max(largest, st.total);
    if (largest >= 100000) return gap(cx, 0, "survival listing for a stratum of 100000 or more observations is not verified", .{});
    return if (largest < 10) 0 else if (largest < 1000) 1 else 2;
}

const loglog_note = "The LOGLOG transform is used to compute the confidence limits for the quartiles of the survivor distribution. To suppress using this transform, specify CONFTYPE=LINEAR in the PROC LIFETEST statement.";

/// One-sample analysis (no STRATA): one estimates page and the censoring
/// summary, no homogeneity tests (SAS listings).
fn renderSingle(cx: proc.ProcCtx, out: *Out, s: Spec, sel: Selected) diag.Error!void {
    const a = cx.arena;
    // BY, FREQ, WEIGHT, ID and NOTABLE follow the stratified page rules
    // (SAS listings without STRATA: corpus stat_lifetest_single_roles).
    const weighted = s.weight != null;
    const time_name = s.input.ds.columns.items[s.time].name;
    if (time_name.len > 8) return gap(cx, 0, "listing columns for variable names longer than 8 characters are not verified", .{});
    const tdec = timeDecimals(sel.obs) orelse return gap(cx, 0, "survival time display outside [0, 100000) is not verified", .{});
    const st = if (weighted) try productLimitWeighted(a, sel.obs) else try productLimit(a, sel.obs);
    if (st.unverified) |reason| return gap(cx, 0, "{s} is not verified", .{reason});
    if (!s.notable and tinyProbability(st)) return gap(cx, 0, "survival, failure or standard error display below 0.0001 is not verified", .{});
    if (!s.notable) if (st.quartile_unverified) |reason| return gap(cx, 0, "{s} is not verified", .{reason});
    if (weighted) {
        var sum: f64 = 0;
        for (sel.obs) |o| sum += o.freq * o.weight;
        if (!(sum < 100000)) return gap(cx, 0, "weighted number display of 100000 or more is not verified", .{});
    }
    const extra = try countColumns(cx, &.{st});
    var byline: []const u8 = "";
    if (sel.by_row) |row| {
        var tmp: Out = .empty;
        try by.appendLine(a, &tmp, s.input.ds, row, s.by_cols);
        byline = std.mem.trim(u8, tmp.items, " \n");
    }
    const indent = titleIndent(s, weighted or isFractional(sel));
    var body: Out = .empty;
    if (s.notable) try pageHead(a, &body, s, byline) else try stratumPage(a, &body, s, sel, st, null, byline, indent, extra, tdec);
    try body.appendSlice(a, if (s.notable) "\n" else "\n\n");
    try body.appendSlice(a, "Summary of the Number of Censored and Uncensored Values\n \n                                 Percent\n   Total  Failed    Censored    Censored\n\n");
    try body.print(a, "{s:>8}{s:>8}{s:>12}{s:>12}\n", .{ try countText(a, st.total_f), try countText(a, st.failed_f), try countText(a, st.total_f - st.failed_f), try fixed(a, 100 * (st.total_f - st.failed_f) / st.total_f, 2) });
    try deletedNote(a, &body, s, sel);
    if (!s.notable) try cx.diags.note(0, loglog_note, .{});
    try out.appendSlice(a, body.items);
}

/// One STRATA variable's listing column: its level labels (in `sel.levels`
/// order) and width.
const StrataCol = struct {
    index: usize,
    name: []const u8,
    /// Stratum page headings name the variable by its label, or by its name
    /// when it has no label or a blank one (SAS runs).
    title: []const u8,
    labels: [][]const u8,
    /// A format is attached: labels are formatted values.
    formatted: bool,
    /// Unformatted numeric: BEST12. text, right-aligned in 12 columns.
    numeric: bool,
    is_num: bool,
    width: usize,
    /// Level column of the rank table (single STRATA variable).
    rank_width: usize,
    /// Interval list: stratum page headings (`age < 3`, `age = 4.5`).
    heads: ?[][]const u8 = null,
};

/// Unformatted order of two level values: missing first, then ascending.
fn rawOrder(x: Value, y: Value) std.math.Order {
    if (x == .num and y == .num) {
        const xm = std.math.isNan(x.num);
        const ym = std.math.isNan(y.num);
        if (xm or ym) return if (xm and ym) .eq else if (xm) .lt else .gt;
        return std.math.order(x.num, y.num);
    }
    if (x == .str and y == .str) return std.mem.order(u8, std.mem.trimEnd(u8, x.str, " "), std.mem.trimEnd(u8, y.str, " "));
    return .eq;
}

/// The STRATA variable cells of one censoring-summary or legend line (the
/// header when `level` is null): unformatted numeric right-aligned in 12 (the name when longer),
/// others left-aligned and padded to the column width; 4 spaces apart.
fn strataCells(a: A, out: *Out, shown: []const StrataCol, level: ?usize) !void {
    for (shown, 0..) |col, n| {
        if (n > 0) try out.appendSlice(a, "    ");
        const text = if (level) |k| col.labels[k] else col.name;
        if (col.numeric) try padRight(a, out, text, col.width) else try padLeft(a, out, text, col.width);
    }
}

fn strataColumn(cx: proc.ProcCtx, s: Spec, sel: Selected, v: usize, multi: bool) diag.Error!StrataCol {
    const a = cx.arena;
    const info = s.input.ds.columns.items[v];
    // A formatted numeric STRATA variable lists its formatted values, ordered
    // by them (STRATA ORDER=FORMATTED default, physical p.5655), in a column
    // as wide as the longer of the name and the levels (SAS listings: the
    // guide's Getting Started program, `Treatment` with format Rx., and a
    // 3-character name with the same format). Levels sharing one formatted
    // value, missing formatted levels and columns wider than 16 have no SAS
    // listing yet.
    const formatted = info.format != null;
    // An unformatted numeric STRATA variable prints in a 12-wide BEST12.
    // column (SAS listing).
    const numeric = info.type == .num and !formatted;
    const title = if (info.label) |l| (if (std.mem.trim(u8, l, " ").len > 0) l else info.name) else info.name;
    // ponytail: from 13 characters SAS splits the name over several header
    // lines; names up to 12 keep one line (SAS runs).
    // GAP-lifetestwide: a long name WITHOUT underscores is never split: the
    // column simply widens to the name (SAS runs, 13 to 25 characters). One
    // with underscores is split at them over several header lines by a width
    // rule not pinned down yet.
    if (info.name.len > 12 and !formatted and std.mem.indexOfScalar(u8, info.name, '_') != null)
        return gap(cx, 0, "listing columns for variable names longer than 12 characters that contain underscores are not verified", .{});
    if (formatted and info.name.len > 16) return gap(cx, 0, "formatted STRATA columns wider than 16 characters are not verified", .{});
    if (multi and formatted and info.type != .num) return gap(cx, 0, "formatted character variables among several STRATA variables are not verified", .{});
    const labels = try a.alloc([]const u8, sel.levels.len);
    if (s.strata_cuts) |cuts| {
        // Interval list (SAS runs): the first interval is labelled ` <a`, the
        // last `>=b`, the others by their midpoint after two spaces, in an
        // 8-wide left-aligned column; headings read `age < a`, `age = m`,
        // `age >= b`. Values print in BEST12. text.
        if (formatted) return gap(cx, 0, "STRATA interval lists for a formatted variable are not verified", .{});
        if (info.name.len > 8) return gap(cx, 0, "listing columns for variable names longer than 8 characters are not verified", .{});
        for (sel.rows) |row| if (std.math.isNan(row[v].num)) return gap(cx, 0, "missing values of a STRATA interval variable are not verified", .{});
        if (sel.levels.len != cuts.len + 1) return gap(cx, 0, "STRATA interval lists with an empty interval are not verified", .{});
        const heads = try a.alloc([]const u8, sel.levels.len);
        for (sel.levels, labels, heads) |row, *label, *head| {
            const idx: usize = @intFromFloat(row[v].num);
            const value = if (idx == 0) cuts[0] else if (idx == cuts.len) cuts[cuts.len - 1] else (cuts[idx - 1] + cuts[idx]) / 2;
            if (!(@abs(value) < 1e8)) return gap(cx, 0, "STRATA interval values of 1e8 or more are not verified", .{});
            const text = std.mem.trim(u8, try format.bestNum(a, value), " ");
            const prefix: []const u8 = if (idx == 0) " <" else if (idx == cuts.len) ">=" else "  ";
            const rel: []const u8 = if (idx == 0) "<" else if (idx == cuts.len) ">=" else "=";
            label.* = try std.fmt.allocPrint(a, "{s}{s}", .{ prefix, text });
            head.* = try std.fmt.allocPrint(a, "{s} {s} {s}", .{ title, rel, text });
            if (label.len > 8) return gap(cx, 0, "listing columns for STRATA levels longer than 8 characters are not verified", .{});
        }
        return .{ .index = v, .name = info.name, .title = title, .labels = labels, .formatted = false, .numeric = false, .is_num = true, .width = 8, .rank_width = @max(8, info.name.len), .heads = heads };
    }
    for (sel.levels, labels) |row, *label| {
        const val = row[v];
        const missing = (val == .num and std.math.isNan(val.num)) or (val == .str and std.mem.trim(u8, val.str, " ").len == 0);
        if (multi and missing) return gap(cx, 0, "missing levels among several STRATA variables are not verified", .{});
        // A missing level (MISSING option) is listed blank, ordered first.
        if (formatted) {
            // A missing level the format does not cover keeps its
            // right-aligned `.` (SAS run, NOTABLE: `      .` under Rx. in
            // the censoring summary and rank table, `.` in the covariance
            // rows); its stratum page heading has no SAS listing.
            if (missing and !s.notable) return gap(cx, 0, "stratum headings for missing formatted STRATA levels are not verified", .{});
            const text = try format.apply(a, val, info.format.?);
            label.* = if (missing) std.mem.trimEnd(u8, text, " ") else std.mem.trim(u8, text, " ");
            if (missing and !std.mem.eql(u8, std.mem.trim(u8, text, " "), ".")) return gap(cx, 0, "formatted labels for missing STRATA levels are not verified", .{});
            if (label.len > 16) return gap(cx, 0, "formatted STRATA columns wider than 16 characters are not verified", .{});
        } else if (numeric) {
            // BEST12. text; a missing level (MISSING) prints `.` (SAS run).
            const x = val.num;
            if (!std.math.isNan(x) and @abs(x) >= 1e8) return gap(cx, 0, "numeric STRATA levels of 1e8 or more are not verified", .{});
            label.* = if (std.math.isNan(x)) "." else std.mem.trim(u8, try format.bestNum(a, x), " ");
        } else label.* = std.mem.trimEnd(u8, val.str, " ");
        if (label.len > 8 and numeric) return gap(cx, 0, "listing columns for STRATA levels longer than 8 characters are not verified", .{});
    }
    // Column widths (SAS runs): an unformatted numeric variable prints in 12
    // columns; a character variable in as many as the longer of its length
    // and its name ($1 named `c1`: 2, $3: 3, $12: 12, $100: 100), its rank
    // table level column the length rounded up to a multiple of 8 or the
    // name if longer ($3: 8, $9-$16: 16, $17-$24: 24, $3 named
    // `treatmentgrp`: 12). Under a user format a character variable uses the
    // format width (its longest label) instead of the length for the rank
    // table, and the longest of length, format width and name for the
    // censoring summary ($1 under a 13-wide format: 13 and 16, $12 under a
    // 6-wide one: 12 and 8). A formatted numeric variable is as wide as the
    // name and levels.
    const len = info.len orelse 8;
    var w: usize = if (numeric) @max(12, info.name.len) else @max(len, info.name.len); // numeric: 12 wide, or the name when longer (SAS run, 19 characters)
    var rank_w: usize = @max(8, info.name.len);
    if (info.type != .num) rank_w = @max((len + 7) / 8 * 8, info.name.len);
    if (formatted) {
        if (info.type == .num) {
            w = info.name.len;
            for (labels) |label| w = @max(w, label.len);
        } else {
            const spec = format.parseSpec(info.format.?);
            var user = false;
            for (format.userFormats()) |uf| user = user or (uf.is_char and std.ascii.eqlIgnoreCase(uf.name, spec.name));
            // GAP-lifetestwide (SAS runs, $3/$8/$12 variables): a plain `$w.`
            // is w wide (3 minimum, the name); `$CHAR`/`$UPCASE` take max(8, w),
            // without a width max(8, variable length). The rank table level
            // column is that rounded up to a multiple of 8 (or the name).
            const builtin = !user and spec.is_char and (spec.name.len == 0 or std.ascii.eqlIgnoreCase(spec.name, "char") or std.ascii.eqlIgnoreCase(spec.name, "upcase"));
            const fw: ?usize = if (user)
                format.putDefaultWidth(info.format.?, len, false)
            else if (builtin) (if (spec.name.len == 0) (if (spec.w > 0) spec.w else null) else @max(8, if (spec.w > 0) spec.w else len)) else null;
            const fmt_w = fw orelse return gap(cx, 0, "STRATA columns for a character variable under this format are not verified", .{});
            w = if (builtin) @max(fmt_w, info.name.len) else @max(@max(len, fmt_w), info.name.len);
            rank_w = @max((fmt_w + 7) / 8 * 8, info.name.len);
            for (labels) |label| if (label.len > fmt_w) return gap(cx, 0, "formatted STRATA levels wider than the format are not verified", .{});
        }
    }
    return .{ .index = v, .name = info.name, .title = title, .labels = labels, .formatted = formatted, .numeric = numeric, .is_num = info.type == .num, .width = w, .rank_width = rank_w };
}

/// ORDER=FORMATTED: the strata (as indexes into `levels`) ordered by their
/// formatted values, unformatted variables by value, variable by variable in
/// statement order.
fn formattedOrder(a: A, cols: []const StrataCol, levels: []const []const Value) ![]usize {
    const order = try a.alloc(usize, levels.len);
    for (order, 0..) |*o, k| o.* = k;
    const Ctx = struct {
        cols: []const StrataCol,
        levels: []const []const Value,
        fn less(c: @This(), x: usize, y: usize) bool {
            for (c.cols) |col| {
                const ord = if (col.formatted) std.mem.order(u8, col.labels[x], col.labels[y]) else rawOrder(c.levels[x][col.index], c.levels[y][col.index]);
                if (ord != .eq) return ord == .lt;
            }
            return false;
        }
    };
    std.mem.sort(usize, order, Ctx{ .cols = cols, .levels = levels }, Ctx.less);
    return order;
}

/// Two strata with the same labels (neighbours in `order`).
fn sharedLabel(cols: []const StrataCol, order: []const usize) bool {
    if (order.len < 2) return false;
    for (order[1..], order[0 .. order.len - 1]) |x, y| {
        var same = true;
        for (cols) |col| same = same and std.mem.eql(u8, col.labels[x], col.labels[y]);
        if (same) return true;
    }
    return false;
}

const Graph = union(enum) {
    plot: struct { data: splot.Plot, axis: splot.Axis },
    unverified: []const u8,
};

/// A STRATA variable's legend text for each level (SAS graphs: formatted
/// value; BEST12. number, `.` when missing; character value, blank when
/// missing; interval lists `<20`, the midpoint, `>=40`). Null: unsupported label shape.
fn graphLabels(a: A, s: Spec, sel: Selected, v: usize) !?[][]const u8 {
    const info = s.input.ds.columns.items[v];
    const multi = s.strata.len > 1;
    const labels = try a.alloc([]const u8, sel.levels.len);
    if (s.strata_cuts) |cuts| {
        if (info.format != null or sel.levels.len != cuts.len + 1) return null;
        for (sel.levels, labels) |row, *label| {
            if (std.math.isNan(row[v].num)) return null;
            const idx: usize = @intFromFloat(row[v].num);
            const value = if (idx == 0) cuts[0] else if (idx == cuts.len) cuts[cuts.len - 1] else (cuts[idx - 1] + cuts[idx]) / 2;
            if (!(@abs(value) < 1e8)) return null;
            label.* = try std.fmt.allocPrint(a, "{s}{s}", .{ if (idx == 0) "<" else if (idx == cuts.len) ">=" else "", std.mem.trim(u8, try format.bestNum(a, value), " ") });
        }
        return labels;
    }
    for (sel.levels, labels) |row, *label| {
        const val = row[v];
        const missing = if (val == .num) std.math.isNan(val.num) else std.mem.trim(u8, val.str, " ").len == 0;
        if (info.format) |spec| {
            if (missing or (multi and info.type != .num)) return null;
            label.* = std.mem.trim(u8, try format.apply(a, val, spec), " ");
        } else if (val == .num) {
            if (!missing and !(@abs(val.num) < 1e8)) return null;
            label.* = if (missing) "." else std.mem.trim(u8, try format.bestNum(a, val.num), " ");
        } else {
            if (multi and missing) return null;
            label.* = std.mem.trimEnd(u8, val.str, " ");
        }
    }
    return labels;
}

/// The data of one BY group's default survival plot. It checks only what the
/// graph shows: NOPRINT draws it too, whatever the listing could do.
fn survivalPlot(a: A, s: Spec, sel: Selected) !Graph {
    const ds = s.input.ds;
    const weighted = s.weight != null;
    if (sel.obs.len == 0) return .{ .unverified = "of a BY group without usable observations" };
    if (weighted and isFractional(sel)) return .{ .unverified = "of a WEIGHT analysis with noninteger FREQ values" };
    var top: f64 = 0;
    for (sel.obs) |o| {
        if (o.time < 0) return .{ .unverified = "of negative times" };
        top = @max(top, o.time);
    }
    const axis = splot.timeAxis(top) orelse return .{ .unverified = "over this time range" };
    // A single stratum under STRATA is drawn as the one-sample plot: one
    // curve, no legend (SAS graph).
    const stratified = s.strata.len > 0 and sel.levels.len >= 2;
    const cols = try a.alloc(StrataCol, if (stratified) s.strata.len else 0);
    var any_formatted = false;
    for (s.strata[0..cols.len], cols) |v, *col| {
        const info = ds.columns.items[v];
        const labels = try graphLabels(a, s, sel, v) orelse return .{ .unverified = "with these STRATA levels" };
        const formatted = info.format != null;
        any_formatted = any_formatted or formatted;
        // a blank label counts as none: SAS (real run) names the variable (GAP-lifetestwide)
        const lbl = if (info.label) |l| (if (std.mem.trim(u8, l, " ").len > 0) l else info.name) else info.name;
        col.* = .{ .index = v, .name = lbl, .title = lbl, .labels = labels, .formatted = formatted, .numeric = false, .is_num = info.type == .num, .width = 0, .rank_width = 0 };
    }
    const count = if (!stratified) 1 else sel.levels.len;
    var order: []usize = undefined;
    if (any_formatted and !s.strata_internal) {
        order = try formattedOrder(a, cols, sel.levels);
        if (sharedLabel(cols, order)) return .{ .unverified = "with STRATA levels sharing one formatted value" };
    } else {
        order = try a.alloc(usize, count);
        for (order, 0..) |*o, k| o.* = k;
    }
    const curves = try a.alloc(splot.Curve, count);
    for (order, curves) |level, *curve| {
        var members: std.ArrayList(Obs) = .empty;
        for (sel.obs) |o| if (!stratified or o.stratum == level) try members.append(a, o);
        const st = if (weighted) try productLimitWeighted(a, members.items) else try productLimit(a, members.items);
        var steps: std.ArrayList(splot.Point) = .empty;
        var censored: std.ArrayList(splot.Point) = .empty;
        try steps.append(a, .{ .time = 0, .survival = 1 });
        for (st.event_times, st.survival) |time, value| try steps.append(a, .{ .time = time, .survival = value });
        const final = steps.items[steps.items.len - 1].survival;
        if (st.last_censored) try steps.append(a, .{ .time = st.rows[st.rows.len - 1].time, .survival = final });
        // A censoring mark sits on the estimate after the events of its time.
        var k: usize = 0;
        for (st.rows) |row| if (row.censored) {
            while (k + 1 < steps.items.len and steps.items[k + 1].time <= row.time) k += 1;
            try censored.append(a, .{ .time = row.time, .survival = steps.items[k].survival });
        };
        var label: Out = .empty;
        for (cols, 0..) |col, n| {
            if (cols.len > 1) try label.print(a, "{s}{s}=", .{ if (n == 0) "" else " ", col.name });
            try label.appendSlice(a, col.labels[level]);
        }
        curve.* = .{ .label = label.items, .steps = steps.items, .censored = censored.items };
    }
    const time = ds.columns.items[s.time];
    return .{ .plot = .{ .axis = axis, .data = .{
        .curves = curves,
        .time_label = time.label orelse time.name,
        .stratified = stratified,
        .legend_title = if (cols.len == 1) cols[0].name else null,
        .weighted = weighted,
    } } };
}

/// Queues the `SurvivalPlot` object of BY group `k`; an unsupported shape
/// keeps the missing-graph warning (D-035).
fn queueSurvivalPlot(cx: proc.ProcCtx, session: *proc.native_graphics.Session, s: Spec, sel: Selected, k: usize) diag.Error!void {
    const a = cx.arena;
    const object = try splot.object(a, s.strata.len > 0 and sel.levels.len >= 2, if (s.by_cols.len > 0) k + 1 else null);
    if (session.listing) |destination| if (!destination.accepts(object.path)) return;
    switch (try survivalPlot(a, s, sel)) {
        .unverified => |why| try proc.missingDefaultGraph(cx.diags, 0, "PROC LIFETEST: the default survival plot {s} is not implemented", .{why}),
        .plot => |p| {
            if (cx.capture) |capture| if (capture.wants("SurvivalPlot")) try publishSurvivalPlot(cx, capture, s, sel);
            try session.queue(k, "survivalplot", try splot.render(a, p.data, p.axis), object);
        },
    }
}

/// ODS OUTPUT SurvivalPlot= of one BY group (SAS 9.4 runs, invented data):
/// the BY variables; STRATUM (always 1) without STRATA, then Time (labelled
/// by the time variable), Survival ("Survival Probability"), AtRisk ("At
/// Risk") and Event (both formatted w. for the digits of the largest number
/// at risk), Censored, and with STRATA Stratum (character, labelled by the
/// variable name, the level text, length the variable length rounded up to a
/// multiple of 8) before StratumNum. Per stratum a time-0 row (survival 1,
/// everyone at risk); per event time a row with the estimate, the number at
/// risk and the events; per censoring time a row whose Censored holds the
/// estimate there, with Survival missing except at the last time. Shapes
/// without a SAS run stop with a gap.
fn publishSurvivalPlot(cx: proc.ProcCtx, capture: *@import("../ods.zig").Capture, s: Spec, sel: Selected) diag.Error!void {
    const a = cx.arena;
    const ds = s.input.ds;
    const time = ds.columns.items[s.time];
    const stratified = s.strata.len > 0 and sel.levels.len >= 2;
    // WEIGHT (SAS runs, integer and noninteger weights): AtRisk and Event
    // hold the weighted counts; their format shows three significant digits
    // of the widest weighted total (5 -> 4.2, 10 and 99.95 -> 4.1, 165 -> 3.,
    // 1502.5 -> 4., 0.2 -> 4.3, 0.05 -> 5.4); Survival is the adjusted
    // (weighted) estimate.
    const weighted = s.weight != null;
    if (isFractional(sel)) return gap(cx, 0, "ODS OUTPUT SurvivalPlot= with noninteger FREQ values is not verified", .{});
    if (time.format != null) return gap(cx, 0, "ODS OUTPUT SurvivalPlot= for a formatted time variable is not verified", .{});
    if (s.strata.len > 1 or s.strata_cuts != null) return gap(cx, 0, "ODS OUTPUT SurvivalPlot= for several STRATA variables or interval lists is not verified", .{});
    // A single STRATA level (SAS runs): the one-sample layout with STRATUM,
    // then Stratum2 (character, labelled and sized like Stratum) before
    // StratumNum = 1. SAS leaves Stratum2 filled with null characters;
    // opensas writes blanks and says so.
    const one_level = s.strata.len > 0 and !stratified;
    // A zero time, event or censored, is a normal row after the time-0 start
    // row (SAS runs).
    var stratum_len: usize = 0;
    var labels: []const []const u8 = &.{"1"};
    if (s.strata.len > 0) {
        const info = ds.columns.items[s.strata[0]];
        const texts = try a.alloc([]const u8, sel.levels.len);
        for (sel.levels, texts) |row, *text| {
            const v = row[s.strata[0]];
            if (info.format) |f| {
                // formatted STRATA: the Stratum text is the formatted level
                if (v == .num and std.math.isNan(v.num)) return gap(cx, 0, "ODS OUTPUT SurvivalPlot= for a missing STRATA level is not verified", .{});
                text.* = std.mem.trim(u8, try format.apply(a, v, f), " ");
                if (text.len == 0) return gap(cx, 0, "ODS OUTPUT SurvivalPlot= for a missing STRATA level is not verified", .{});
            } else if (v == .num) {
                // a missing level (STRATA / MISSING) shows as `.` (SAS run)
                text.* = if (std.math.isNan(v.num)) "." else std.mem.trim(u8, try format.bestNum(a, v.num), " ");
                // ponytail: SAS writes the level with BEST8.; longer BEST12.
                // texts (1.2346E8 for 123456789) are not reproduced.
                if (text.len > 8) return gap(cx, 0, "ODS OUTPUT SurvivalPlot= for STRATA values wider than 8 characters is not verified", .{});
            } else {
                // a blank level (STRATA / MISSING) stays blank (SAS run)
                text.* = std.mem.trimEnd(u8, v.str, " ");
            }
        }
        if (stratified) labels = texts;
        var width: usize = if (info.type == .num) 8 else info.len orelse 8;
        if (info.format != null) for (texts) |text| {
            width = @max(width, text.len); // SAS runs: the longest formatted label can widen the column
        };
        stratum_len = @max(8, (width + 7) / 8 * 8);
    }
    var widest: f64 = 0;
    for (0..labels.len) |level| {
        var n: f64 = 0;
        for (sel.obs) |o| if (!stratified or o.stratum == level) {
            n += if (weighted) o.freq * o.weight else o.freq;
        };
        widest = @max(widest, n);
    }
    const digits: usize = @intCast(std.fmt.count("{d}", .{@as(u64, @intFromFloat(widest))}));
    const count_format = if (weighted) blk: {
        if (!(widest > 0)) return gap(cx, 0, "ODS OUTPUT SurvivalPlot= without a positive weighted total is not verified", .{});
        const lead: i64 = @intFromFloat(@floor(@log10(widest)) + 1); // integer digits; <= 0 below 1
        const dec: usize = @intCast(@max(0, 3 - lead));
        const int_digits: usize = @intCast(@max(0, lead));
        break :blk try std.fmt.allocPrint(a, "{d}.{d}", .{ int_digits + (if (dec > 0) dec + 1 else 0), dec });
    } else try std.fmt.allocPrint(a, "{d}.", .{digits});
    const dup_time = std.ascii.eqlIgnoreCase(time.name, "Time");
    var t = try ods_table.Builder.init(a, ds, s.by_cols, sel.by_row);
    t.ds.label = if (stratified) "Product-Limit Survival Curves" else "Product-Limit Survival Curve";
    if (!stratified) try t.num("STRATUM", null);
    if (std.ascii.eqlIgnoreCase(time.name, "Time")) {
        // A time variable named like the Time column (SAS runs): both the
        // variable (name as written, its own label) and Time2 (label, else
        // the name) are written.
        try t.num(time.name, null);
        if (time.label) |l| t.ds.setLabel(time.name, l);
        try t.num("Time2", null);
        t.ds.setLabel("Time2", time.label orelse time.name);
    } else {
        try t.num("Time", null);
        t.ds.setLabel("Time", time.label orelse time.name);
    }
    try t.num("Survival", null);
    t.ds.setLabel("Survival", "Survival Probability");
    try t.num("AtRisk", count_format);
    t.ds.setLabel("AtRisk", "At Risk");
    try t.num("Event", count_format);
    try t.num("Censored", null);
    if (s.strata.len > 0) {
        const stratum_column = if (stratified) "Stratum" else "Stratum2";
        try t.char(stratum_column, stratum_len);
        t.ds.setLabel(stratum_column, ds.columns.items[s.strata[0]].name);
    }
    try t.num("StratumNum", null);
    if (capture.published("SurvivalPlot")) |prior| {
        // Earlier BY groups fix the layout; SAS runs show the first group's
        // count format when a later group is narrower.
        // Column names are case-insensitive: STRATUM (numeric, one sample)
        // and Stratum (character, STRATA) tell the layouts apart by type.
        const prior_stratified = if (prior.indexOf("Stratum")) |c| prior.columns.items[c].type == .char else false;
        const same_layout = prior_stratified == stratified and (prior.indexOf("Stratum2") != null) == one_level;
        const prior_format = prior.columns.items[prior.indexOf("AtRisk") orelse return gap(cx, 0, "ODS OUTPUT SurvivalPlot= across these BY groups is not verified", .{})].format orelse "";
        const prior_digits = std.fmt.parseInt(usize, std.mem.trimEnd(u8, prior_format, "."), 10) catch 0;
        if (!same_layout or prior_digits < digits)
            return gap(cx, 0, "ODS OUTPUT SurvivalPlot= across BY groups with different layouts or wider counts in a later group is not verified", .{});
        if (stratified) if (prior.columns.items[prior.indexOf("Stratum").?].len) |len| if (len != stratum_len)
            return gap(cx, 0, "ODS OUTPUT SurvivalPlot= across BY groups with different Stratum lengths is not verified", .{});
        t.ds.columns.items[t.ds.indexOf("AtRisk").?].format = prior_format;
        t.ds.columns.items[t.ds.indexOf("Event").?].format = prior_format;
    }
    const missing = Value.missing;
    for (labels, 0..) |label, level| {
        var members: std.ArrayList(Obs) = .empty;
        for (sel.obs) |o| if (!stratified or o.stratum == level) try members.append(a, o);
        const st = if (weighted) try productLimitWeighted(a, members.items) else try productLimit(a, members.items);
        var times: std.ArrayList(f64) = .empty;
        var total: f64 = 0;
        for (members.items) |o| {
            total += if (weighted) o.freq * o.weight else o.freq;
            if (std.mem.indexOfScalar(f64, times.items, o.time) == null) try times.append(a, o.time);
        }
        std.mem.sort(f64, times.items, {}, std.sort.asc(f64));
        const head: []const Value = if (stratified) &.{.{ .str = label }} else if (one_level) &.{.{ .str = "" }} else &.{};
        const num = Value{ .num = @floatFromInt(level + 1) };
        try survivalRow(a, &t, stratified, dup_time, 0, .{ .num = 1 }, total, 0, missing, head, num);
        var current: f64 = 1;
        for (times.items, 0..) |time_value, n| {
            var at_risk: f64 = 0;
            var events: f64 = 0;
            var censored: f64 = 0;
            for (members.items) |o| {
                const w = if (weighted) o.freq * o.weight else o.freq;
                if (o.time >= time_value) at_risk += w;
                if (o.time == time_value) {
                    if (o.event) events += w else censored += w;
                }
            }
            const last = n + 1 == times.items.len;
            if (events > 0) {
                current = st.survival[std.mem.indexOfScalar(f64, st.event_times, time_value).?];
                // events and censoring at the last time (SAS runs): the event
                // row, then the censoring row carrying the same estimate
                try survivalRow(a, &t, stratified, dup_time, time_value, .{ .num = current }, at_risk, events, missing, head, num);
            }
            if (censored > 0) try survivalRow(a, &t, stratified, dup_time, time_value, if (last) .{ .num = current } else missing, at_risk, 0, .{ .num = current }, head, num);
        }
    }
    if (one_level) try cx.diags.note(0, "ODS OUTPUT SurvivalPlot=: for a single stratum SAS fills Stratum2 with null characters; opensas leaves it blank.", .{});
    try capture.publish(a, cx.diags, "SurvivalPlot", &t.ds);
}

fn survivalRow(a: A, t: *ods_table.Builder, stratified: bool, dup_time: bool, time: f64, surv: Value, at_risk: f64, events: f64, censored: Value, head: []const Value, num: Value) !void {
    var cells: std.ArrayList(Value) = .empty;
    if (!stratified) try cells.append(a, .{ .num = 1 });
    if (dup_time) try cells.append(a, .{ .num = time });
    try cells.appendSlice(a, &.{ .{ .num = time }, surv, .{ .num = at_risk }, .{ .num = events }, censored });
    try cells.appendSlice(a, head);
    try cells.append(a, num);
    try t.row(cells.items);
}

fn render(cx: proc.ProcCtx, out: *Out, s: Spec, sel_in: Selected) diag.Error!void {
    var sel = sel_in;
    const a = cx.arena;
    const ds = s.input.ds;
    // Execution boundary: only the listing shapes proven against SAS
    // reference listings and independent hand calculation are produced.
    const weighted = s.weight != null;
    // WEIGHT with FREQ: SAS listings without and with STRATA (corpus
    // stat_lifetest_weight_freq, stat_lifetest_weight_freq_strata); WEIGHT
    // with ID has none.
    if (weighted and s.ids.len > 0) return gap(cx, 0, "WEIGHT together with ID in the survival listing is not verified", .{});
    for (s.ids) |c| {
        const info = ds.columns.items[c];
        // SAS runs (unformatted character $8 and $12, numeric, two ID
        // variables, ID after FREQ): each ID column is 4 spaces plus its
        // width (character: the variable length, left-aligned; numeric: 8,
        // right-aligned). ponytail: formatted ID variables (SAS widens a
        // formatted numeric one to 12), names wider than the column,
        // character lengths above 16 and numeric values whose BEST12. text
        // exceeds 8 characters have no SAS listing.
        if (info.format != null and !userValueFormat(info)) return gap(cx, 0, "this formatted ID variable in the survival listing is not verified", .{});
        if (info.format != null) for (sel.rows) |row| {
            if (!std.math.isNan(row[c].num) and (try format.apply(a, row[c], info.format.?)).len > 12) return gap(cx, 0, "formatted ID values wider than 12 characters are not verified", .{});
        };
        if (info.name.len > idWidth(info)) return gap(cx, 0, "ID variable names wider than their column are not verified", .{});
        if (info.type == .char and idWidth(info) > 16) return gap(cx, 0, "character ID variables longer than 16 are not verified", .{});
        if (info.type == .num and info.format == null) for (sel.rows) |row| {
            if (!std.math.isNan(row[c].num) and std.mem.trim(u8, try format.bestNum(a, row[c].num), " ").len > 8) return gap(cx, 0, "numeric ID values wider than 8 characters are not verified", .{});
        };
    }
    // Fractional FREQ values (NOTRUNCATE): SAS listings without and with one
    // STRATA variable; with WEIGHT, ID or BY there is no SAS listing.
    if (isFractional(sel)) {
        if (weighted or s.ids.len > 0 or s.by_cols.len > 0) return gap(cx, 0, "noninteger FREQ values with WEIGHT, ID or BY are not verified", .{});
        var total: f64 = 0;
        for (sel.obs) |o| total += o.freq;
        if (!(total < 100000)) return gap(cx, 0, "fractional FREQ number display of 100000 or more is not verified", .{});
    }
    if (s.frequency != null and censoredTieOrderUnverified(sel.obs)) return gap(cx, 0, "the row order of tied censored times with different FREQ values is not verified", .{});
    if (sel.obs.len == 0) return gap(cx, 0, "the result for an input without usable observations is not verified", .{});
    if (s.strata.len == 0) return renderSingle(cx, out, s, sel);
    const time_name = ds.columns.items[s.time].name;
    if (time_name.len > 8) return gap(cx, 0, "listing columns for variable names longer than 8 characters are not verified", .{});
    // Several STRATA variables (SAS runs, corpus stat_lifetest_multi_strata):
    // a stratum is a combination of levels; strata are numbered, the
    // censoring summary and the Legend for Strata show one column per
    // variable (numeric variables first, then character ones, each in
    // statement order) and the rank tables are labelled by stratum number.
    const multi = s.strata.len > 1;
    const cols = try a.alloc(StrataCol, s.strata.len);
    for (s.strata, cols) |v, *col| col.* = try strataColumn(cx, s, sel, v, multi);
    // ORDER=FORMATTED (default, physical p.5655) orders formatted variables
    // by formatted value, variable by variable in statement order;
    // ORDER=INTERNAL keeps the unformatted order (SAS runs).
    var any_formatted = false;
    for (cols) |col| any_formatted = any_formatted or col.formatted;
    if (any_formatted and !s.strata_internal) {
        const order = try formattedOrder(a, cols, sel.levels);
        const rank = try a.alloc(usize, order.len);
        const new_levels = try a.alloc([]const Value, order.len);
        if (sharedLabel(cols, order)) return gap(cx, 0, "STRATA levels sharing one formatted value are not verified", .{});
        for (order, 0..) |old, k| {
            rank[old] = k;
            new_levels[k] = sel.levels[old];
        }
        for (cols) |*col| {
            const relabelled = try a.alloc([]const u8, order.len);
            for (order, 0..) |old, k| relabelled[k] = col.labels[old];
            col.labels = relabelled;
        }
        const obs = try a.alloc(Obs, sel.obs.len);
        for (sel.obs, obs) |o, *n| {
            n.* = o;
            n.stratum = rank[o.stratum];
        }
        sel.levels = new_levels;
        sel.obs = obs;
    }
    // Display order of the variable columns (numeric first, SAS runs).
    const shown = try a.alloc(StrataCol, cols.len);
    {
        var n: usize = 0;
        for (cols) |col| if (col.is_num) {
            shown[n] = col;
            n += 1;
        };
        for (cols) |col| if (!col.is_num) {
            shown[n] = col;
            n += 1;
        };
    }
    var reordered = false;
    for (cols, shown) |x, y| reordered = reordered or x.index != y.index;
    if (reordered and !s.notable) return gap(cx, 0, "stratum headings for STRATA variables listed in a different display order are not verified", .{});
    const single = cols[0];
    const strata_name = if (multi) "Stratum" else single.name;
    var labels: [][]const u8 = undefined;
    if (multi) {
        labels = try a.alloc([]const u8, sel.levels.len);
        for (labels, 0..) |*l, k| l.* = try std.fmt.allocPrint(a, "{d}", .{k + 1});
    } else labels = single.labels;
    const tdec = timeDecimals(sel.obs) orelse return gap(cx, 0, "survival time display outside [0, 100000) is not verified", .{});
    const K = sel.levels.len;
    const strata = try a.alloc(Stratum, K);
    for (strata, 0..) |*st, k| {
        var members: std.ArrayList(Obs) = .empty;
        for (sel.obs) |o| if (o.stratum == k) try members.append(a, o);
        st.* = if (weighted) try productLimitWeighted(a, members.items) else try productLimit(a, members.items);
        if (st.unverified) |reason| return gap(cx, 0, "{s} is not verified", .{reason});
        if (!s.notable and tinyProbability(st.*)) return gap(cx, 0, "survival, failure or standard error display below 0.0001 is not verified", .{});
        if (!s.notable) if (st.quartile_unverified) |reason| return gap(cx, 0, "{s} is not verified", .{reason});
        if (weighted) {
            var sum: f64 = 0;
            for (members.items) |o| sum += o.freq * o.weight;
            // ponytail: weighted columns are evidenced below 100000.
            if (!(sum < 100000)) return gap(cx, 0, "weighted number display of 100000 or more is not verified", .{});
        }
    }
    const extra = try countColumns(cx, strata);
    // A single stratum (SAS 9.4 runs, corpus stat_lifetest_one_stratum): the
    // estimates page has no stratum line, the censoring summary has its
    // Stratum row without the Total line, and the log says that the
    // homogeneity tests are omitted.
    if (K == 1) {
        var byline1: []const u8 = "";
        if (sel.by_row) |row| {
            var tmp: Out = .empty;
            try by.appendLine(a, &tmp, ds, row, s.by_cols);
            byline1 = std.mem.trim(u8, tmp.items, " \n");
        }
        var body: Out = .empty;
        if (s.notable) try pageHead(a, &body, s, byline1) else {
            try stratumPage(a, &body, s, sel, strata[0], null, byline1, titleIndent(s, weighted or isFractional(sel)), extra, tdec);
            try body.appendSlice(a, "\n");
        }
        var w: usize = 0;
        for (shown, 0..) |col, n| w += col.width + @as(usize, if (n == 0) 0 else 4);
        try body.appendSlice(a, "\n");
        try body.appendNTimes(a, ' ', (w + 1) / 2);
        try body.appendSlice(a, "Summary of the Number of Censored and Uncensored Values\n \n");
        try body.appendNTimes(a, ' ', 48 + w);
        try body.appendSlice(a, "Percent\nStratum    ");
        try strataCells(a, &body, shown, null);
        try body.appendSlice(a, "       Total  Failed    Censored    Censored\n\n");
        const st = strata[0];
        try body.appendSlice(a, "      1    ");
        try strataCells(a, &body, shown, 0);
        try body.print(a, "{s:>12}{s:>8}{s:>12}{s:>12}\n", .{ try countText(a, st.total_f), try countText(a, st.failed_f), try countText(a, st.total_f - st.failed_f), try fixed(a, 100 * (st.total_f - st.failed_f) / st.total_f, 2) });
        try deletedNote(a, &body, s, sel);
        if (!s.notable) try cx.diags.note(0, loglog_note, .{});
        try cx.diags.note(0, "The homogeneity tests across strata were omitted since there is only one stratum.", .{});
        try out.appendSlice(a, body.items);
        return;
    }
    const h = if (weighted) try weightedHomogeneity(a, sel.obs, K) else try homogeneity(a, sel.obs, K);
    // Column decimals (see columnDecimals); each column must agree with the
    // per-value rule except where a SAS listing shows the column rule.
    const rank_dec = try a.alloc(usize, 2);
    for ([_][]const f64{ h.logrank, h.wilcoxon }, rank_dec) |col, *dec| {
        dec.* = columnDecimals(col, 5, 5, 10000) orelse return gap(cx, 0, "rank statistic display outside 0.1 <= |x| < 10000 is not verified", .{});
        // One decimal count per column, set by its largest value (SAS run:
        // a zero score prints with 4 decimals beside 7.0000). SAS printed
        // that exact zero as `-0.0000` (sign of its rounding noise), which
        // cannot be reproduced, so a statistic that rounds to zero is a gap.
        for (col) |x| if (@abs(x) < 0.5 * std.math.pow(f64, 10, -@as(f64, @floatFromInt(dec.*)))) return gap(cx, 0, "a rank statistic that rounds to zero (its printed sign) is not verified", .{});
    }
    const cov_dec = try a.alloc(usize, 2 * K);
    for ([_][]const f64{ h.logrank_cov, h.wilcoxon_cov }, 0..) |cov, m| {
        // One decimal count per matrix, set by its largest value (SAS run:
        // a 0.77639 column beside 1.08438 keeps 5 decimals).
        // From a matrix maximum of 1000000 the cells are BEST8. text (SAS
        // listing 15641574 beside -1.564E7).
        var top: f64 = 0;
        for (cov) |x| top = @max(top, @abs(x));
        const dec = if (top >= 1000000) best_cells else columnDecimals(cov, 6, 6, 100000) orelse return gap(cx, 0, "rank covariance display outside 0.1 <= |x| < 100000 or >= 1000000 is not verified", .{});
        for (0..K) |c| cov_dec[m * K + c] = dec;
    }
    const logrank = try quadraticForm(a, h.logrank, h.logrank_cov, K);
    const wilcoxon = try quadraticForm(a, h.wilcoxon, h.wilcoxon_cov, K);
    if (logrank.df != K - 1 or wilcoxon.df != K - 1) return gap(cx, 0, "equality tests with a singular rank covariance are not verified", .{});
    var byline: []const u8 = "";
    if (sel.by_row) |row| {
        var tmp: Out = .empty;
        try by.appendLine(a, &tmp, ds, row, s.by_cols);
        byline = std.mem.trim(u8, tmp.items, " \n");
    }

    var body: Out = .empty;
    // Optional columns after Number Left: FREQ adds `Freq`, ID adds the ID
    // variable; the table title is centred over the wider table.
    const indent = titleIndent(s, weighted or isFractional(sel));
    // NOTABLE (physical p.5654) leaves only the censoring summary and the
    // tests: the SAS listing drops each stratum's page (estimates, quartiles,
    // mean) and the log drops the quartile-transform note.
    if (!s.notable) for (strata, 0..) |st, k| {
        var line: Out = .empty;
        try line.print(a, "Stratum {d}:", .{k + 1});
        for (shown, 0..) |col, n| {
            if (col.heads) |heads| try line.print(a, "{s} {s}", .{ if (n == 0) "" else " ", heads[k] }) else try line.print(a, "{s} {s} = {s}", .{ if (n == 0) "" else " ", col.title, col.labels[k] });
        }
        try stratumPage(a, &body, s, sel, st, line.items, byline, indent, extra, tdec);
    };
    if (s.notable) try pageHead(a, &body, s, byline) else try body.appendSlice(a, "\n");
    // Several variables: one column per variable, 4 spaces apart; the
    // centred title and the rule widen with the total (SAS runs).
    var w: usize = 0;
    for (shown, 0..) |col, n| w += col.width + @as(usize, if (n == 0) 0 else 4);
    try body.appendSlice(a, "\n");
    try body.appendNTimes(a, ' ', (w + 1) / 2);
    try body.appendSlice(a, "Summary of the Number of Censored and Uncensored Values\n \n");
    try body.appendNTimes(a, ' ', 48 + w);
    try body.appendSlice(a, "Percent\nStratum    ");
    try strataCells(a, &body, shown, null);
    try body.appendSlice(a, "       Total  Failed    Censored    Censored\n\n");
    var total: f64 = 0;
    var failed: f64 = 0;
    for (strata, 0..) |st, k| {
        total += st.total_f;
        failed += st.failed_f;
        try body.print(a, "{d:>7}    ", .{k + 1});
        try strataCells(a, &body, shown, k);
        try body.print(a, "{s:>12}{s:>8}{s:>12}{s:>12}\n", .{ try countText(a, st.total_f), try countText(a, st.failed_f), try countText(a, st.total_f - st.failed_f), try fixed(a, 100 * (st.total_f - st.failed_f) / st.total_f, 2) });
    }
    try body.appendNTimes(a, '-', 55 + w);
    try body.appendSlice(a, "\n  Total");
    try body.appendNTimes(a, ' ', 4 + w);
    try body.print(a, "{s:>12}{s:>8}{s:>12}{s:>12}\n", .{ try countText(a, total), try countText(a, failed), try countText(a, total - failed), try fixed(a, 100 * (total - failed) / total, 2) });
    try deletedNote(a, &body, s, sel);
    // Rank table: the level column is the longer of 8 and the name;
    // covariance tables: the level column is as wide as the longest of the
    // name and the levels, every matrix column 14 (SAS listings for names of
    // 3, 5 and 9 characters, levels of up to 7 longer than the name; the
    // title centres over the table).
    // Several variables: `Stratum` columns, numbers right-aligned in the
    // rank table and left-aligned in the covariance rows (SAS runs).
    const rank_w = if (multi) strata_name.len else single.rank_width;
    // Interval labels lose their leading spaces in the covariance tables.
    const cov_labels = try a.alloc([]const u8, labels.len);
    for (labels, cov_labels) |l, *c| c.* = std.mem.trimStart(u8, l, " ");
    var cov_w: usize = strata_name.len;
    for (cov_labels) |label| cov_w = @max(cov_w, label.len);
    // ponytail: a level wider than the rank column has no SAS listing.
    if (cov_w > rank_w) return gap(cx, 0, "rank tables with STRATA levels wider than the level column are not verified", .{});
    // Covariance matrix columns: 14 wide, or the level plus 6 when longer
    // (SAS runs: levels of 9 to 30 characters take 15 to 36 columns).
    const cov_cols = try a.alloc(usize, K);
    var cov_total: usize = cov_w;
    for (cov_labels, cov_cols) |label, *c| {
        c.* = @max(14, label.len + 6);
        cov_total += c.*;
    }
    // ponytail: SAS compresses tables wider than LINESIZE (a $200 column at
    // LINESIZE=160); the widest verified table is 155 at LINESIZE=160.
    const ls = if (@import("../io.zig").global_linesize == 0) 132 else @import("../io.zig").global_linesize;
    if (55 + w > ls or rank_w + 24 > ls or cov_total > ls) return gap(cx, 0, "LIFETEST tables wider than LINESIZE={d} are not verified", .{ls});
    try pageHead(a, &body, s, byline);
    try body.print(a, "\nTesting Homogeneity of Survival Curves for {s} over Strata\n\n\n", .{time_name});
    try body.appendNTimes(a, ' ', (rank_w + 9) / 2);
    try body.appendSlice(a, "Rank Statistics\n \n");
    try padLeft(a, &body, strata_name, rank_w);
    try body.appendSlice(a, "    Log-Rank    Wilcoxon\n\n");
    for (labels, 0..) |label, k| {
        if (multi) try padRight(a, &body, label, rank_w) else try padLeft(a, &body, label, rank_w);
        try padRight(a, &body, try fixed(a, h.logrank[k], rank_dec[0]), 12);
        try padRight(a, &body, try fixed(a, h.wilcoxon[k], rank_dec[1]), 12);
        try body.append(a, '\n');
    }
    for ([_][]const u8{ "Log-Rank", "Wilcoxon" }, [_][]const f64{ h.logrank_cov, h.wilcoxon_cov }, 0..) |title, cov, m| {
        const heading = try std.fmt.allocPrint(a, "Covariance Matrix for the {s} Statistics", .{title});
        const width = cov_total;
        try body.appendSlice(a, "\n\n");
        // Centred with the odd space to the right (SAS runs: 46 wide -> 0,
        // 47 wide -> 1 leading space).
        if (width > heading.len) try body.appendNTimes(a, ' ', (width - heading.len) / 2);
        try body.print(a, "{s}\n \n", .{heading});
        try padLeft(a, &body, strata_name, cov_w);
        for (cov_labels, cov_cols) |label, cw| try padRight(a, &body, label, cw);
        try body.appendSlice(a, "\n\n");
        for (cov_labels, 0..) |label, r| {
            try padLeft(a, &body, label, cov_w);
            for (0..K) |c| try padRight(a, &body, try covarianceText(a, cov[r * K + c], cov_dec[m * K + c]), cov_cols[c]);
            try body.append(a, '\n');
        }
    }
    if (multi) {
        // Legend for Strata: the title centres over the table with the odd
        // space to the left (SAS runs: 31 wide -> 7, 32 wide -> 8).
        const width = 12 + w;
        try body.appendSlice(a, "\n\n");
        try body.appendNTimes(a, ' ', (width - 17 + 1) / 2);
        try body.appendSlice(a, "Legend for Strata\n \n Stratum    ");
        var head: Out = .empty;
        try strataCells(a, &head, shown, null);
        try body.appendSlice(a, std.mem.trimEnd(u8, head.items, " "));
        try body.appendSlice(a, "\n\n");
        for (0..K) |k| {
            try body.print(a, "{d:>8}    ", .{k + 1});
            try strataCells(a, &body, shown, k);
            try body.append(a, '\n');
        }
    }
    try body.appendSlice(a, "\n\n       Test of Equality over Strata\n \n                                   Pr >\nTest      Chi-Square      DF    Chi-Square\n\n");
    const tests = [_]struct { name: []const u8, chi: f64 }{
        .{ .name = "Log-Rank", .chi = logrank.chi },
        .{ .name = "Wilcoxon", .chi = wilcoxon.chi },
        .{ .name = "-2Log(LR)", .chi = h.lr },
    };
    const df: f64 = @floatFromInt(K - 1);
    // SAS lists no likelihood-ratio test for a WEIGHT analysis.
    for (tests[0..if (weighted) 2 else 3]) |tst| {
        const p = chiProbability(tst.chi, df);
        try padLeft(a, &body, tst.name, 10);
        try padRight(a, &body, try fixed(a, tst.chi, 4), 10);
        try body.print(a, "{d:>8}      ", .{K - 1});
        try body.appendSlice(a, if (p < 0.0001) "<.0001" else try fixed(a, p, 4));
        try body.appendSlice(a, "  \n");
    }
    if (!s.notable) try cx.diags.note(0, loglog_note, .{});
    try out.appendSlice(a, body.items);
}

/// The CLI always carries a graphics session; only ODS GRAPHICS ON makes SAS
/// draw the default survival plot, and PLOTS=NONE stops it.
fn graphWanted(cx: proc.ProcCtx, s: Spec) bool {
    return cx.graphsOn() and !s.plots_none;
}

fn lifeTableGraphMissing(cx: proc.ProcCtx) diag.Error!void {
    try proc.missingDefaultGraph(cx.diags, 0, "PROC LIFETEST: life-table graphs under ODS GRAPHICS are not implemented", .{});
}

/// Life-table execution boundary: one sample with FREQ, explicit INTERVALS=.
fn renderLifeTable(cx: proc.ProcCtx, out: *Out, s: Spec, sel: Selected) diag.Error!void {
    if (graphWanted(cx, s)) try lifeTableGraphMissing(cx);
    if (s.by_cols.len > 0) return gap(cx, 0, "BY-group listing layout is not verified", .{});
    if (s.strata.len > 0) return gap(cx, 0, "life-table listing with STRATA is not implemented", .{});
    if (s.weight != null) return gap(cx, 0, "WEIGHT with the life-table method is not verified", .{});
    if (s.ids.len > 0) return gap(cx, 0, "ID with the life-table method is not verified", .{});
    if (s.notable) return gap(cx, 0, "NOTABLE with the life-table method is not verified", .{});
    // The guide gives the default width (lifetest_lt.defaultWidth) but not
    // how many intervals of that width are formed.
    const endpoints = s.intervals orelse return gap(cx, 0, "life-table intervals from WIDTH=, NINTERVAL= or the default are not implemented; specify INTERVALS=", .{});
    try lt.render(cx, out, sel.obs, endpoints, sel.read);
}

const TraceGroup = enum { estimates, censored, tests };

/// ODS TRACE records of BY group `k`'s product-limit tables, in the order SAS
/// produces them (estimates, quartiles and mean of each stratum; the censoring
/// summary; the homogeneity tables under STRATA). NOTABLE drops the first group.
fn traceTables(cx: proc.ProcCtx, s: Spec, sel: Selected, k: usize, which: TraceGroup) diag.Error!void {
    const listing = cx.listing orelse return;
    if (listing.trace == null) return;
    const a = cx.arena;
    const base = if (s.by_cols.len > 0) try std.fmt.allocPrint(a, "Lifetest.ByGroup{d}", .{k + 1}) else "Lifetest";
    const Record = struct { name: []const u8, label: []const u8, template: []const u8, path: []const u8 };
    var records: std.ArrayList(Record) = .empty;
    switch (which) {
        .estimates => if (!s.notable) for (0..if (s.strata.len > 0) sel.levels.len else 1) |n| {
            const stratum = try std.fmt.allocPrint(a, "{s}.Stratum{d}", .{ base, n + 1 });
            try records.append(a, .{ .name = "ProductLimitEstimates", .label = "Product-Limit Estimates", .template = "Stat.Lifetest.ProductLimitEstimates", .path = try std.fmt.allocPrint(a, "{s}.ProductLimitEstimates", .{stratum}) });
            try records.append(a, .{ .name = "Quartiles", .label = "Quartiles of the Survival Distribution", .template = "Stat.Lifetest.Quartiles", .path = try std.fmt.allocPrint(a, "{s}.TimeSummary.Quartiles", .{stratum}) });
            try records.append(a, .{ .name = "Means", .label = "Mean", .template = "Stat.Lifetest.Means", .path = try std.fmt.allocPrint(a, "{s}.TimeSummary.Means", .{stratum}) });
        },
        .censored => try records.append(a, .{ .name = "CensoredSummary", .label = "Censored Summary", .template = "Stat.Lifetest.CensoredSummary", .path = try std.fmt.allocPrint(a, "{s}.CensoredSummary", .{base}) }),
        .tests => if (s.strata.len > 0 and sel.levels.len >= 2) {
            for ([_][3][]const u8{
                .{ "HomStats", "Rank Statistics", "Stat.Lifetest.HomStats" },
                .{ "LogrankHomCov", "Log-Rank Covariance", "Stat.Lifetest.HomCov" },
                .{ "WilcoxonHomCov", "Wilcoxon Covariance", "Stat.Lifetest.HomCov" },
                .{ "HomTests", "Homogeneity Tests", "Stat.Lifetest.HomTests" },
            }) |r| try records.append(a, .{ .name = r[0], .label = r[1], .template = r[2], .path = try std.fmt.allocPrint(a, "{s}.StrataHomogeneity.{s}", .{ base, r[0] }) });
        },
    }
    for (records.items) |r| if (listing.accepts(r.path)) try listing.traceObject(a, r.name, r.label, r.template, r.path);
}

pub fn run(cx: proc.ProcCtx, out: *Out, t: []const lex.Token) diag.Error!void {
    var s = try parse(cx, t);
    const groups = try plan(cx, s);
    // Expected listing with graphics off.
    if (s.plots_none and !cx.graphsOn()) try cx.diags.warnStatus(0, "ODS graphics must be enabled to obtain the full features of the PLOTS= option.", .{});
    // NOPRINT suppresses the tables only: SAS still draws the graph.
    if (s.noprint) {
        if (!graphWanted(cx, s)) return;
        for (groups, 0..) |group, k| {
            if (group.obs.len == 0) continue;
            if (s.method == .lt) return lifeTableGraphMissing(cx);
            try queueSurvivalPlot(cx, cx.graphics.?, s, group, k);
        }
        return;
    }
    // SAS runs: a WHERE statement or a lone WHERE= data set option that
    // selects no row, and an input data set without observations, give
    // these NOTEs, no listing and exit status 0. Other empty inputs (other
    // data set options, DATA= omitted) are not verified.
    if (s.input.ds.rows.items.len == 0 and s.data_name != null) {
        const upper = try std.ascii.allocUpperString(cx.arena, s.data_name.?);
        const full = if (std.mem.indexOfScalar(u8, upper, '.') == null) try std.fmt.allocPrint(cx.arena, "WORK.{s}", .{upper}) else upper;
        const where_only = (s.where_statement and !s.data_options) or (s.data_where_only and !s.where_statement);
        if (s.raw_rows == 0 and !s.where_statement and !s.data_options) {
            try cx.diags.note(0, "No observations in data set {s}.", .{full});
            return cx.diags.note(0, "The SAS System stopped processing this step because of errors.", .{});
        }
        if (s.raw_rows > 0 and where_only and s.input.srcobs != null) {
            try cx.diags.note(0, "No observations were selected from data set {s}.", .{full});
            return cx.diags.note(0, "The SAS System stopped processing this step because of errors.", .{});
        }
    }
    // SAS runs: when selection drops every observation the step stops with
    // an ERROR and no listing; the NOTE names the roles present (with FREQ,
    // WEIGHT, no STRATA, DATA= omitted), NOTABLE drops the LOGLOG NOTE. BY
    // groups (an ERROR per group) have no opensas form yet and stay gaps.
    if (s.input.ds.rows.items.len > 0 and groups.len == 1 and groups[0].obs.len == 0 and s.by_cols.len == 0 and s.method != .lt) {
        if (!s.notable) try cx.diags.note(0, loglog_note, .{});
        const list = try roleList(cx.arena, s);
        if (groups[0].read == 1)
            try cx.diags.note(0, "1 observation with invalid {s} values was deleted.", .{list})
        else
            try cx.diags.note(0, "{d} observations with invalid {s} values were deleted.", .{ groups[0].read, list });
        return cx.diags.fail(error.ParseError, 0, "No valid observations in the input data.", .{});
    }
    if (groups.len == 0) return gap(cx, 0, "the result for an empty input data set is not verified", .{});
    if (s.method == .lt) if (cx.listing) |l| if (l.trace != null) return gap(cx, 0, "ODS TRACE records of the life-table method are not implemented", .{});
    // All BY groups are rendered before anything is listed, so a gap in a
    // later group never leaves a partial listing behind.
    var all: Out = .empty;
    // The product-limit pages repeat the titles themselves; the life-table
    // listing keeps one title block at the top (its per-page rule has no SAS
    // listing).
    if (s.method == .lt) {
        if (cx.listing_titles) |titles| try titles.emitTitles(cx.arena, &all);
    } else s.titles = cx.listing_titles;
    for (groups) |group| {
        if (s.method == .lt) try renderLifeTable(cx, &all, s, group) else try render(cx, &all, s, group);
    }
    // With ODS GRAPHICS ON SAS also draws the default survival plot
    // (physical p.5642), one per BY group.
    // The trace of each group follows the SAS order: a one-sample plot sits
    // between the estimates and the censoring summary, a STRATA plot last.
    for (groups, 0..) |group, k| {
        const plot = s.method != .lt and graphWanted(cx, s);
        const tables = group.obs.len > 0;
        if (tables) try traceTables(cx, s, group, k, .estimates);
        const stratified = s.strata.len > 0 and group.levels.len >= 2;
        if (plot and !stratified) try queueSurvivalPlot(cx, cx.graphics.?, s, group, k);
        if (tables) try traceTables(cx, s, group, k, .censored);
        if (tables) try traceTables(cx, s, group, k, .tests);
        if (plot and stratified) try queueSurvivalPlot(cx, cx.graphics.?, s, group, k);
    }
    try out.appendSlice(cx.arena, all.items);
}

test {
    _ = @import("lifetest_tests.zig");
}
