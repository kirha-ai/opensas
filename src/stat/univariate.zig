//! UNIVARIATE summary extensions: syntax, numerical summaries, and rendering.
//! SAS 9.4 Statistical Procedures pp.299–306, 342, 353–358, 408–414, 460–466.
const std = @import("std");
const proc = @import("../proc.zig");
const inference = @import("univ_inference.zig");
const inference_parse = @import("univ_inference_parse.zig");
const inference_render = @import("univ_inference_render.zig");
const normality = @import("normality.zig");
const h = proc.UnivariateHelpers;
const diag = @import("../diag.zig");
const Token = @import("../lexer.zig").Token;
const Dataset = @import("../dataset.zig").Dataset;
const Value = @import("../value.zig").Value;
const Allocator = std.mem.Allocator;
const eq = std.ascii.eqlIgnoreCase;
const nan = std.math.nan(f64);

fn kw(t: Token, name: []const u8) bool {
    return t.tag == .name and eq(t.text, name);
}
fn end(t: []const Token, i: usize) bool {
    return i >= t.len or t[i].tag == .semicolon or t[i].tag == .eof;
}
fn option(t: []const Token, i: usize) bool {
    return i + 1 < t.len and t[i].tag == .name and t[i + 1].tag == .eq;
}
fn number(d: *diag.Diagnostics, t: []const Token, i: *usize) diag.Error!f64 {
    var sign: f64 = 1;
    if (t[i.*].tag == .minus or t[i.*].tag == .plus) {
        if (t[i.*].tag == .minus) sign = -1;
        i.* += 1;
    }
    if (t[i.*].tag != .number) return d.fail(error.ParseError, t[i.*].line, "UNIVARIATE: expected a number", .{});
    const v = std.fmt.parseFloat(f64, t[i.*].text) catch return d.fail(error.ParseError, t[i.*].line, "UNIVARIATE: invalid number", .{});
    i.* += 1;
    return sign * v;
}
fn numbers(a: Allocator, d: *diag.Diagnostics, t: []const Token, i: *usize) diag.Error![]f64 {
    var list: std.ArrayList(f64) = .empty;
    while (!end(t, i.*) and !option(t, i.*)) {
        if (t[i.*].tag == .comma) {
            i.* += 1;
            continue;
        }
        if (t[i.*].tag != .number and t[i.*].tag != .minus and t[i.*].tag != .plus) break;
        const start = try number(d, t, i);
        if (!end(t, i.*) and kw(t[i.*], "to")) {
            i.* += 1;
            const stop = try number(d, t, i);
            var step: f64 = 1;
            if (kw(t[i.*], "by")) {
                i.* += 1;
                step = try number(d, t, i);
            }
            if (step <= 0 or stop < start or (stop - start) / step > 100000) return d.fail(error.ParseError, 0, "UNIVARIATE: invalid numeric range", .{});
            var n: usize = 0;
            while (start + @as(f64, @floatFromInt(n)) * step <= stop + 1e-12) : (n += 1) try list.append(a, start + @as(f64, @floatFromInt(n)) * step);
        } else try list.append(a, start);
    }
    if (list.items.len == 0) return d.fail(error.ParseError, 0, "UNIVARIATE: empty numeric list", .{});
    return list.toOwnedSlice(a);
}
fn names(a: Allocator, t: []const Token, i: *usize) ![][]const u8 {
    var list: std.ArrayList([]const u8) = .empty;
    while (!end(t, i.*) and !option(t, i.*) and (t[i.*].tag == .name or t[i.*].tag == .string or t[i.*].tag == .comma)) : (i.* += 1) {
        if (t[i.*].tag != .comma) try list.append(a, t[i.*].text);
    }
    return list.toOwnedSlice(a);
}
/// The names after an OUTPUT `stat=`: a numbered range `m1-m3` stands for
/// its members (SAS 9.4 run).
fn statNames(a: Allocator, d: *diag.Diagnostics, t: []const Token, i: *usize) diag.Error![][]const u8 {
    var list: std.ArrayList([]const u8) = .empty;
    while (!end(t, i.*) and !option(t, i.*) and (t[i.*].tag == .name or t[i.*].tag == .string or t[i.*].tag == .comma)) : (i.* += 1) {
        if (t[i.*].tag == .name and i.* + 2 < t.len and t[i.* + 1].tag == .minus and t[i.* + 2].tag == .name) {
            try @import("../parser.zig").expandVarRange(a, d, t[i.*].line, &list, t[i.*].text, t[i.* + 2].text);
            i.* += 2;
        } else if (t[i.*].tag != .comma) try list.append(a, t[i.*].text);
    }
    return list.toOwnedSlice(a);
}
const ClassLevel = struct {
    first: usize = std.math.maxInt(usize),
    count: usize = 0,
    raw: Value = .{ .num = nan },

    fn less(left: ClassLevel, right: ClassLevel, mode: []const u8, labels: std.math.Order) bool {
        if (eq(mode, "data") and left.first != right.first) return left.first < right.first;
        if (eq(mode, "freq") and left.count != right.count) return left.count > right.count;
        if (eq(mode, "internal")) return h.compareValue(left.raw, right.raw) == .lt;
        return labels == .lt;
    }
};
const ClassLevels = std.HashMapUnmanaged([]const Value, ClassLevel, h.GroupKeyCtx, std.hash_map.default_max_load_percentage);

pub const Options = struct {
    precision_reported: bool = false,
    ods: ?@import("ods_univariate.zig").Context = null,
    listing: @import("../ods_listing.zig").Tables = .{},
    /// CLASS levels of the block being listed, as ODS path segments after the
    /// variable (`.a` in Univariate.x.a.Moments) and as label-path segments
    /// (`.'h = a'`).
    class_path: []const u8 = "",
    class_labels: []const u8 = "",
    /// The same levels as listing lines under `Variable:` (`g = 0\n`).
    class_lines: []const u8 = "",
    /// `Freq:  f\n` and `Weight:  w\n` for the FREQ and WEIGHT statements.
    role_lines: []const u8 = "",
    key_levels: []const []const u8 = &.{},
    key_move: bool = true,
    inference: inference_parse.Options = .{},
    plots: @import("univ_summary_plots.zig").Request = .{},
    /// GOUT=: the catalog that receives traditional graphs (p.302).
    gout: ?@import("graph_catalog.zig").Catalog = null,
    plot_boxes: ?*std.ArrayList(@import("univ_summary_plots.zig").BoxRecord) = null,
    source: ?*Dataset = null,
    nobs_source: ?*Dataset = null,
    source_rows: std.AutoHashMapUnmanaged(usize, []const Value) = .empty,
    obscol: ?usize = null,
    freqcol: ?usize = null,
    round_units: []f64 = &.{},
    by_starts: std.ArrayList(usize) = .empty,
    class_levels: std.AutoHashMapUnmanaged(usize, [2]ClassLevel) = .empty,
    class_missing: [2]bool = .{ false, false },
    class_order: [2][]const u8 = .{ "internal", "internal" },
    freq: bool = false,
    modes: bool = false,
    idout: bool = false,
    exclnpwgt: bool = false,
    /// ANNOTATE= data set of the PROC statement (traditional graphs only).
    annotate: ?[]const u8 = null,
    /// VARDEF=N or WGT: variances divide by the number of observations
    /// where no WEIGHT statement applies (the plot statements).
    vardef_n: bool = false,
    all: bool = false,
    explicit_nextrval: bool = false,
    nextrobs: usize = 5,
    nextrval: usize = 0,
    round: []const f64 = &.{},
    outtable: ?[]const u8 = null,
    pub fn classPlotOptions(self: *Options, a: Allocator, d: *diag.Diagnostics, t: []const Token, i: *usize, count: usize) diag.Error!void {
        i.* += 1;
        while (!end(t, i.*)) {
            if (kw(t[i.*], "nokeymove")) {
                self.key_move = false;
                i.* += 1;
                continue;
            }
            if (!kw(t[i.*], "keylevel") or !option(t, i.*)) return d.fail(error.ParseError, t[i.*].line, "The option or parameter is not recognized and will be ignored.", .{});
            i.* += 2;
            const tuple = t[i.*].tag == .lparen;
            if (tuple) i.* += 1;
            var levels: std.ArrayList([]const u8) = .empty;
            while (!end(t, i.*) and (!tuple or t[i.*].tag != .rparen)) {
                if (t[i.*].tag == .comma) {
                    i.* += 1;
                    continue;
                }
                const negative = t[i.*].tag == .minus;
                if (negative or t[i.*].tag == .plus) i.* += 1;
                if (t[i.*].tag != .string and t[i.*].tag != .name and t[i.*].tag != .number) return d.fail(error.ParseError, 0, "UNIVARIATE: invalid KEYLEVEL value", .{});
                const value = if (negative) try std.fmt.allocPrint(a, "-{s}", .{t[i.*].text}) else t[i.*].text;
                if (value.len > 16) return d.fail(error.ParseError, 0, "UNIVARIATE: KEYLEVEL values cannot exceed 16 characters", .{});
                try levels.append(a, value);
                i.* += 1;
                if (!tuple) break;
            }
            if (tuple) {
                if (t[i.*].tag != .rparen) return d.fail(error.ParseError, 0, "UNIVARIATE: unclosed KEYLEVEL tuple", .{});
                i.* += 1;
            }
            if (levels.items.len != count) return d.fail(error.ParseError, 0, "UNIVARIATE: KEYLEVEL must specify one value per CLASS variable", .{});
            self.key_levels = levels.items;
        }
    }
    pub fn identify(self: *Options, a: Allocator, ds: *Dataset, obs: ?[]const usize) !*Dataset {
        const copy = try a.create(Dataset);
        copy.* = Dataset.init(a, ds.name);
        copy.sortseq_linguistic = ds.sortseq_linguistic;
        try copy.columns.appendSlice(a, ds.columns.items);
        self.obscol = copy.columns.items.len;
        _ = try copy.addColumn("__UNIV_SOURCE_OBS__", .num);
        for (ds.rows.items, 0..) |r, j| {
            const row = try a.alloc(Value, r.len + 1);
            @memcpy(row[0..r.len], r);
            row[r.len] = .{ .num = @floatFromInt(if (obs) |v| v[j] else j + 1) };
            try copy.rows.append(a, row);
            try self.source_rows.put(a, @intFromFloat(h.toNum(row[r.len])), row);
        }
        self.source = copy;
        return copy;
    }
    /// Record BY boundaries after input filtering but before FREQ exclusion.
    pub fn markBy(self: *Options, a: Allocator, ds: *Dataset, cols: []const usize, desc: []const bool, notsorted: bool, d: *diag.Diagnostics) diag.Error!void {
        if (cols.len == 0) return;
        for (try @import("by_groups.zig").checkedSlices(a, ds, cols, desc, notsorted, d)) |group| {
            try self.by_starts.append(a, @intFromFloat(h.toNum(group.rep.?[self.obscol.?])));
        }
    }
    /// Select the first eligible raw observation in each CLASS prefix. For
    /// secondary DATA/FREQ order, SAS uses each label's first observation
    /// or count in the earliest ordered primary level containing that label.
    pub fn indexClassLevels(self: *Options, a: Allocator, ds: *Dataset, by: []const usize, cols: []const usize, wc: ?usize) !void {
        if (cols.len == 0) return;
        const Anchors = std.HashMapUnmanaged([]const Value, []const Value, h.GroupKeyCtx, std.hash_map.default_max_load_percentage);
        for (try bySlices(a, ds.rows.items, by, self.*)) |group| {
            for (cols, 0..) |ci, j| {
                const level_key = h.GroupKeyCtx{ .ccols = cols[j..][0..1] };
                const prefix_key = h.GroupKeyCtx{ .ccols = cols[0 .. j + 1] };
                var cells: ClassLevels = .empty;
                defer cells.deinit(a);
                for (group.rows, 0..) |row, position| {
                    const obs: usize = @intFromFloat(h.toNum(row[self.obscol.?]));
                    const original = self.source_rows.get(obs).?;
                    if (h.weightAt(original, wc) == null) continue;
                    const level = try cells.getOrPutContext(a, row, prefix_key);
                    if (!level.found_existing) level.value_ptr.* = .{ .first = position, .raw = original[ci] };
                    level.value_ptr.count += 1;
                }
                var anchors: Anchors = .empty;
                defer anchors.deinit(a);
                if (j == 1 and (eq(self.class_order[j], "data") or eq(self.class_order[j], "freq"))) {
                    var iter = cells.keyIterator();
                    while (iter.next()) |cell_key| {
                        const row = cell_key.*;
                        const anchor = try anchors.getOrPutContext(a, row, level_key);
                        if (!anchor.found_existing or self.classLevel(row, 0).less(
                            self.classLevel(anchor.value_ptr.*, 0),
                            self.class_order[0],
                            h.compareValue(row[cols[0]], anchor.value_ptr.*[cols[0]]),
                        )) anchor.value_ptr.* = row;
                    }
                }
                for (group.rows) |row| {
                    const obs: usize = @intFromFloat(h.toNum(row[self.obscol.?]));
                    const entry = try self.class_levels.getOrPut(a, obs);
                    if (!entry.found_existing) entry.value_ptr.* = .{ .{}, .{} };
                    const level = cells.getContext(row, prefix_key) orelse ClassLevel{ .raw = row[ci] };
                    var info = if (anchors.getContext(row, level_key)) |anchor| cells.getContext(anchor, prefix_key).? else level;
                    info.raw = level.raw;
                    entry.value_ptr.*[j] = info;
                }
            }
        }
    }

    fn classLevel(self: Options, row: []const Value, j: usize) ClassLevel {
        const obs: usize = @intFromFloat(h.toNum(row[self.obscol.?]));
        return self.class_levels.get(obs).?[j];
    }

    pub fn classOptions(self: *Options, d: *diag.Diagnostics, t: []const Token, i: *usize, j: usize) diag.Error!void {
        i.* += 1;
        if (t[i.*].tag == .rparen) return d.fail(error.ParseError, t[i.*].line, "Expecting a MISSING.", .{});
        while (!end(t, i.*) and t[i.*].tag != .rparen) {
            if (kw(t[i.*], "missing")) {
                self.class_missing[j] = true;
                i.* += 1;
            } else if (kw(t[i.*], "order") and option(t, i.*)) {
                i.* += 2;
                const v = t[i.*].text;
                if (!eq(v, "data") and !eq(v, "freq") and !eq(v, "internal") and !eq(v, "formatted")) return d.fail(error.ParseError, t[i.*].line, "Syntax error, expecting one of the following: DATA, FORMATTED, FREQ, INTERNAL.", .{});
                self.class_order[j] = v;
                i.* += 1;
            } else return d.fail(error.ParseError, t[i.*].line, "Syntax error, expecting one of the following: ), MISSING, ORDER.", .{});
        }
        if (t[i.*].tag != .rparen) return d.fail(error.ParseError, 0, "UNIVARIATE: unclosed CLASS options", .{});
    }
    /// Statistical Procedures p.300. Apply defaults after all explicit options
    /// and the WEIGHT statement are known, regardless of their source order.
    pub fn applyAll(self: *Options, a: Allocator, weighted: bool) !void {
        if (!self.all) return;
        self.plots.requested = true; // ALL includes PLOT (p.300)
        self.freq = true;
        self.modes = true;
        if (!self.explicit_nextrval) self.nextrval = 5;
        const inf = &self.inference;
        if (inf.basic == null) inf.basic = .{};
        if (weighted) return;
        if (inf.df == null) inf.df = .{};
        if (inf.normal_ci == null) inf.normal_ci = .{};
        inf.loccount = true;
        inf.normal = true;
        inf.robustscale = true;
        if (!inf.explicit_trim) inf.trim = try a.dupe(f64, &.{0.25});
        if (!inf.explicit_winsor) inf.winsor = try a.dupe(f64, &.{0.25});
    }
    pub fn parse(self: *Options, a: Allocator, d: *diag.Diagnostics, t: []const Token, i: *usize) diag.Error!bool {
        if (try self.inference.parse(a, d, t, i)) return true;
        if (try self.plots.parse(d, t, i)) return true;
        const key = t[i.*].text;
        inline for (.{ "freq", "modes", "idout", "exclnpwgt", "all" }) |f| {
            if (eq(key, f)) {
                @field(self, f) = true;
                i.* += 1;
                return true;
            }
        }
        if (eq(key, "mode")) {
            self.modes = true;
            i.* += 1;
            return true;
        }
        if (eq(key, "exclnpwgts")) {
            self.exclnpwgt = true;
            i.* += 1;
            return true;
        }
        if (!option(t, i.*)) return false;
        if (eq(key, "gout")) {
            i.* += 2;
            self.gout = try @import("graph_catalog.zig").Catalog.parse(a, d, t, i);
            return true;
        }
        if (eq(key, "round")) {
            i.* += 2;
            self.round = try numbers(a, d, t, i);
            for (self.round) |v| if (v < 0) return d.fail(error.ParseError, 0, "UNIVARIATE: ROUND units must be nonnegative", .{});
            return true;
        }
        if (eq(key, "nextrobs") or eq(key, "nextrval")) {
            i.* += 2;
            const v = try number(d, t, i);
            if (v < 0 or v != @floor(v) or v > 1000000) return d.fail(error.ParseError, 0, "UNIVARIATE: extreme count must be a nonnegative integer", .{});
            if (eq(key, "nextrobs")) {
                self.nextrobs = @intFromFloat(v);
            } else {
                self.nextrval = @intFromFloat(v);
                self.explicit_nextrval = true;
            }
            return true;
        }
        if (eq(key, "outtable")) {
            i.* += 2;
            self.outtable = try datasetName(a, t, i);
            return true;
        }
        return false;
    }
    pub fn configureRounding(self: *Options, a: Allocator, d: *diag.Diagnostics, ds: *Dataset, cols: []const usize, explicit_var: bool) diag.Error!void {
        if (self.round.len == 0) return;
        if (self.round.len > 1 and !explicit_var) return d.fail(error.ParseError, 0, "The VAR statement must be included when specifying more than one roundoff unit.", .{});
        self.round_units = try a.alloc(f64, ds.columns.items.len);
        @memset(self.round_units, 0);
        if (self.round.len == 1) {
            for (cols) |ci| self.round_units[ci] = self.round[0];
        } else {
            const count = @min(cols.len, self.round.len);
            for (cols[0..count], self.round[0..count]) |ci, unit| self.round_units[ci] = unit;
        }
    }
};
fn roundEven(x: f64) f64 {
    const lo = @floor(x);
    const f = x - lo;
    return if (f > 0.5 + 1e-12 or (@abs(f - 0.5) <= 1e-12 and @mod(lo, 2) != 0)) lo + 1 else lo;
}
pub fn datasetName(a: Allocator, t: []const Token, i: *usize) ![]const u8 {
    const name = t[i.*].text;
    i.* += 1;
    if (i.* + 1 < t.len and t[i.*].tag == .dot) {
        i.* += 2;
        return std.fmt.allocPrint(a, "{s}.{s}", .{ name, t[i.* - 1].text });
    }
    return name;
}
const Request = struct { key: []const u8, name: []const u8, var_index: usize, pct: ?f64 = null, ci: ?inference_parse.OutputCI = null, upper: bool = false };
pub const Output = struct { cis: std.ArrayList(inference_parse.OutputCI) = .empty, tokens: []const Token = &.{}, name: ?[]const u8 = null, req: std.ArrayList(Request) = .empty, pts: []f64 = &.{}, pre: [][]const u8 = &.{}, suffix: [][]const u8 = &.{}, byvar: bool = false, ndec: ?u8 = null };
pub fn parseOutput(a: Allocator, d: *diag.Diagnostics, t: []const Token, i: *usize) diag.Error!Output {
    var o: Output = .{};
    const start = i.*;
    i.* += 1;
    while (!end(t, i.*)) {
        if (!option(t, i.*)) return d.fail(error.ParseError, t[i.*].line, "UNIVARIATE: expected OUTPUT option", .{});
        // NORMAL= is the documented alias of NORMALTEST= (real SAS 9.4 M9
        // accepts it and labels the variable the same way).
        const key = if (eq(t[i.*].text, "normal")) "normaltest" else t[i.*].text;
        i.* += 2;
        if (eq(key, "out")) {
            o.name = try datasetName(a, t, i);
            if (t[i.*].tag == .lparen) {
                var depth: usize = 1;
                i.* += 1;
                while (i.* < t.len and depth > 0) : (i.* += 1) {
                    if (t[i.*].tag == .lparen) depth += 1;
                    if (t[i.*].tag == .rparen) depth -= 1;
                }
            }
        } else if (eq(key, "cipctldf") or eq(key, "ciquantdf") or eq(key, "cipctlnormal") or eq(key, "ciquantnormal")) {
            try o.cis.append(a, try inference_parse.parseOutputCI(a, d, t, i, eq(key, "cipctldf") or eq(key, "ciquantdf")));
        } else if (eq(key, "pctlpts")) {
            o.pts = try numbers(a, d, t, i);
            for (o.pts) |p| if (p < 0 or p > 100) return d.fail(error.ParseError, 0, "UNIVARIATE: percentile must be between 0 and 100", .{});
        } else if (eq(key, "pctlpre")) o.pre = try names(a, t, i) else if (eq(key, "pctlname")) o.suffix = try names(a, t, i) else if (eq(key, "pctlgroup")) {
            if (!kw(t[i.*], "byvar") and !kw(t[i.*], "bystat")) return d.fail(error.ParseError, 0, "UNIVARIATE: invalid PCTLGROUP", .{});
            o.byvar = kw(t[i.*], "byvar");
            i.* += 1;
        } else if (eq(key, "pctlndec")) {
            const v = try number(d, t, i);
            if (v < 0 or v != @floor(v)) return d.fail(error.ParseError, 0, "UNIVARIATE: invalid PCTLNDEC", .{});
            o.ndec = @intFromFloat(@min(v, 8));
        } else {
            if (!validStat(key)) {
                if (h.isUnivOutGapOption(key)) {
                    diag.markGap();
                    try d.report(.err, 0, "UNIVARIATE: OUTPUT {s} is not implemented", .{key});
                    return error.ParseError;
                }
                return d.fail(error.ParseError, 0, "PROC UNIVARIATE: OUTPUT keyword {s}= is not a UNIVARIATE statistic", .{key});
            }
            const ns = try statNames(a, d, t, i);
            if (ns.len == 0) return d.fail(error.ParseError, 0, "UNIVARIATE: OUTPUT statistic needs a name", .{});
            for (ns, 0..) |n, j| try o.req.append(a, .{ .key = key, .name = n, .var_index = j });
        }
    }
    if ((o.pts.len == 0) != (o.pre.len == 0)) return d.fail(error.ParseError, 0, "UNIVARIATE: PCTLPTS and PCTLPRE must be specified together", .{});
    if (o.req.items.len == 0 and o.pts.len == 0) return d.fail(error.ParseError, 0, "UNIVARIATE: OUTPUT needs statistics or percentiles", .{});
    o.tokens = t[start..i.*];
    return o;
}
fn validStat(k: []const u8) bool {
    if (h.statFromKw(k) != null and !h.univariateRejectsStatKw(k)) return true;
    inline for (.{ "nobs", "q2", "geomean", "harmean", "gini", "mad", "sn", "qn", "std_gini", "std_mad", "std_sn", "std_qn", "std_qrange", "msign", "probm", "signrank", "probs", "normaltest", "probn" }) |s| if (eq(k, s)) return true;
    return false;
}
fn pctName(a: Allocator, pre: []const u8, suffix: ?[]const u8, p: f64, ndec: ?u8) ![]const u8 {
    const s = suffix orelse blk: {
        var text: []u8 = undefined;
        if (ndec) |digits| {
            const scale = std.math.pow(f64, 10, @floatFromInt(@min(digits, 8)));
            text = try std.fmt.allocPrint(a, "{d}", .{@floor(p * scale + 0.5) / scale});
        } else if (p == @floor(p)) {
            text = try std.fmt.allocPrint(a, "{d}", .{p});
        } else {
            const full = try std.fmt.allocPrint(a, "{d:.8}", .{p});
            const trimmed = std.mem.trimEnd(u8, full, "0");
            const dot = std.mem.indexOfScalar(u8, trimmed, '.').?;
            const len = if (trimmed.len == dot + 1) @min(full.len, dot + 3) else @min(trimmed.len, dot + 3);
            text = full[0..len];
        }
        for (text) |*c| if (c.* == '.') {
            c.* = '_';
        };
        break :blk text;
    };
    return std.fmt.allocPrint(a, "{s}{s}", .{ pre[0..@min(pre.len, 32 -| s.len)], s[0..@min(s.len, 32)] });
}

fn percentile(k: []const u8) ?f64 {
    if (eq(k, "median") or eq(k, "q2") or eq(k, "p50")) return 50;
    if (eq(k, "q1") or eq(k, "p25")) return 25;
    if (eq(k, "q3") or eq(k, "p75")) return 75;
    inline for (.{ "p1", "p5", "p10", "p90", "p95", "p99" }, .{ 1, 5, 10, 90, 95, 99 }) |name, p| if (eq(k, name)) return p;
    return null;
}
fn pairsFor(a: Allocator, ds: *Dataset, col: usize, wc: ?usize) ![]h.XW {
    var p: std.ArrayList(h.XW) = .empty;
    for (ds.rows.items, 0..) |r, j| {
        const x = h.toNum(r[col]);
        if (std.math.isNan(x)) continue;
        const w = h.weightAt(r, wc) orelse continue;
        try p.append(a, .{ .x = x, .w = w, .obs = j + 1 });
    }
    std.mem.sort(h.XW, p.items, {}, struct {
        fn less(_: void, l: h.XW, r: h.XW) bool {
            return l.x < r.x or (l.x == r.x and l.obs < r.obs);
        }
    }.less);
    return p.toOwnedSlice(a);
}
pub const Summary = struct {
    s: h.Stats,
    pairs: []h.XW,
    nmiss: usize,
    nobs: usize,
    geo: f64 = nan,
    harm: f64 = nan,
    msign: f64 = nan,
    probm: f64 = nan,
    signrank: f64 = nan,
    probs: f64 = nan,
    normaltest: f64 = nan,
    probn: f64 = nan,
    gini: f64 = nan,
    mad: f64 = nan,
    sn: f64 = nan,
    qn: f64 = nan,
    std_sn: f64 = nan,
    std_qn: f64 = nan,
    pub fn value(self: Summary, key: []const u8, def: u8, vd: h.VarDef, mu0: f64) f64 {
        if (percentile(key)) |p| return quantile(self.pairs, p, def);
        if (eq(key, "qrange")) return h.univPercentile(self.pairs, 75, def) - h.univPercentile(self.pairs, 25, def);
        if (eq(key, "nmiss")) return @floatFromInt(self.nmiss);
        if (eq(key, "nobs")) return @floatFromInt(self.nobs);
        if (eq(key, "cv") and self.s.mean == 0) return nan;
        if (eq(key, "geomean")) return self.geo;
        if (eq(key, "harmean")) return self.harm;
        inline for (.{ "msign", "probm", "signrank", "probs", "normaltest", "probn", "gini", "mad", "sn", "qn", "std_sn", "std_qn" }) |f| if (eq(key, f)) return @field(self, f);
        if (eq(key, "std_mad")) return self.mad * 1.4826;
        if (eq(key, "std_gini")) return self.gini * std.math.sqrt(std.math.pi) / 2;
        if (eq(key, "std_qrange")) return (h.univPercentile(self.pairs, 75, def) - h.univPercentile(self.pairs, 25, def)) / 1.34898;
        if (eq(key, "t") or eq(key, "probt")) {
            if (vd != .df or self.s.n < 2 or !(self.s.std > 0)) return nan;
            const tv = (self.s.mean - mu0) / (self.s.std / @sqrt(self.s.sumw));
            return if (eq(key, "t")) tv else inference.tProbability(tv, @as(f64, @floatFromInt(self.s.n)) - 1);
        }
        if ((eq(key, "stderr") or eq(key, "stdmean")) and vd != .df) return nan;
        if (h.statFromKw(key)) |k| return h.statValue(k, self.s);
        return nan;
    }
};
fn summarize(a: Allocator, ds: *Dataset, col: usize, wc: ?usize, vd: h.VarDef, mu0: f64, robust: bool, opt: Options) !Summary {
    const inf = opt.inference;
    // SAS 9.4 pp.398,408: missing weights exclude observations from NMISS.
    // Zero/negative weights still count unless EXCLNPWGT already removed them.
    var nmiss: usize = 0;
    for (ds.rows.items) |row| {
        if (std.math.isNan(h.toNum(row[col])) and h.weightAt(row, wc) != null) nmiss += 1;
    }
    var z: Summary = .{ .s = h.computeUnivStats(ds.rows.items, col, wc, vd, if (opt.freqcol != null) opt.obscol else null), .pairs = try pairsFor(a, ds, col, wc), .nmiss = nmiss, .nobs = ds.rows.items.len };
    if (z.pairs.len == 1) z.s.mode = z.pairs[0].x;
    var logs: f64 = 0;
    var recip: f64 = 0;
    var negative = false;
    var zero = false;
    for (z.pairs) |p| {
        if (p.w > 0) {
            if (p.x < 0) negative = true;
            if (p.x == 0) zero = true;
            logs += p.w * @log(p.x);
            recip += p.w / p.x;
        }
    }
    if (z.s.sumw > 0) {
        z.geo = if (negative) nan else if (zero) 0 else @exp(logs / z.s.sumw);
        z.harm = if (zero or recip == 0) nan else z.s.sumw / recip;
    }
    if (wc == null) {
        const NZ = struct { x: f64, pos: bool };
        var nz: std.ArrayList(NZ) = .empty;
        var pos: usize = 0;
        for (z.pairs) |p| if (p.x != mu0) {
            try nz.append(a, .{ .x = @abs(p.x - mu0), .pos = p.x > mu0 });
            if (p.x > mu0) pos += 1;
        };
        const n = nz.items.len;
        z.msign = if (n == 0) nan else @as(f64, @floatFromInt(pos)) - @as(f64, @floatFromInt(n)) / 2;
        if (n > 0) {
            const high = @max(pos, n - pos);
            z.probm = @min(1, 2 * h.betai(@floatFromInt(high), @floatFromInt(n - high + 1), 0.5));
        }
        std.mem.sort(NZ, nz.items, {}, struct {
            fn less(_: void, l: NZ, r: NZ) bool {
                return l.x < r.x;
            }
        }.less);
        const ranks = try a.alloc(i64, n);
        var tie: f64 = 0;
        var lo: usize = 0;
        while (lo < n) {
            var hi = lo + 1;
            while (hi < n and nz.items[hi].x == nz.items[lo].x) hi += 1;
            const count: @TypeOf(tie) = @floatFromInt(hi - lo);
            tie += count * (count - 1) * (2 * count + 5);
            @memset(ranks[lo..hi], @intCast(lo + hi + 1));
            lo = hi;
        }
        var sum: i64 = 0;
        for (ranks, 0..) |r, j| {
            sum += if (nz.items[j].pos) r else -r;
        }
        z.signrank = if (n == 0) nan else @as(f64, @floatFromInt(sum)) / 4;
        if (n > 0) z.probs = try h.signedRankP(a, ranks, sum, tie);
        if (robust) {
            try robustStats(a, &z, inf.forceqn, inf.forcesn);
            const sorted = try a.alloc(f64, z.pairs.len);
            for (z.pairs, 0..) |pair, j| sorted[j] = pair.x;
            if (try normality.compute(a, sorted)) |result| {
                z.normaltest = result.statistic;
                z.probn = result.p;
            }
        }
    }
    return z;
}
fn median(x: []f64) f64 {
    if (x.len == 0) return nan;
    std.mem.sort(f64, x, {}, std.sort.asc(f64));
    return if (x.len % 2 == 1) x[x.len / 2] else (x[x.len / 2 - 1] + x[x.len / 2]) / 2;
}
fn robustScaleKeyword(key: []const u8) bool {
    return eq(key, "gini") or eq(key, "mad") or eq(key, "sn") or eq(key, "qn") or std.ascii.startsWithIgnoreCase(key, "std_");
}

/// Each gap between adjacent ordered observations contributes to i*(n-i)
/// pairs. Accumulating differences keeps the sum independent of location.
fn pairDifferenceSum(pairs: []const h.XW) f64 {
    var total: f64 = 0;
    for (1..pairs.len) |i| {
        const lower: f64 = @floatFromInt(i);
        const upper: f64 = @floatFromInt(pairs.len - i);
        total += (pairs[i].x - pairs[i - 1].x) * (lower * upper);
    }
    return total;
}

fn robustStats(a: Allocator, z: *Summary, forceqn: bool, forcesn: bool) !void {
    const n = z.pairs.len;
    if (n == 0) return;
    const nf: f64 = @floatFromInt(n);
    const med = h.univPercentile(z.pairs, 50, 5);
    const dev = try a.alloc(f64, n);
    for (z.pairs, dev) |p, *d| d.* = @abs(p.x - med);
    z.mad = median(dev);
    if (n < 2) {
        z.gini = 0;
        z.sn = 0;
        z.qn = 0;
        z.std_sn = 0;
        z.std_qn = 0;
        return;
    }
    z.gini = pairDifferenceSum(z.pairs) / ((nf / 2) * (nf - 1));
    // SAS default limits (printed p.301); FORCEQN/FORCESN are separate options.
    if (forcesn or n <= 1_000_000) {
        const inner = try a.alloc(f64, n);
        for (0..n) |i| inner[i] = distanceMedian(z.pairs, i);
        std.mem.sort(f64, inner, {}, std.sort.asc(f64));
        z.sn = 1.1926 * inner[(n - 1) / 2];
    }
    if (forceqn or n <= 65_526) {
        const half = n / 2 + 1;
        z.qn = 2.2219 * pairDistance(z.pairs, half * (half - 1) / 2);
    }
    const cs = [_]f64{ 0, 0, 0.743, 1.851, 0.954, 1.351, 0.993, 1.198, 1.005, 1.131 };
    const cq = [_]f64{ 0, 0, 0.399, 0.994, 0.512, 0.844, 0.611, 0.857, 0.669, 0.872 };
    z.std_sn = z.sn * (if (n < 10) cs[n] else if (n % 2 == 1) nf / (nf - 0.9) else 1);
    z.std_qn = z.qn * (if (n < 10) cq[n] else nf / (nf + @as(f64, if (n % 2 == 1) 1.4 else 3.8)));
}
const statOrder = [_][]const u8{ "n", "mean", "std", "skewness", "uss", "cv", "sumwgt", "sum", "var", "kurtosis", "css", "stderr", "nmiss", "nobs", "max", "p99", "p95", "p90", "q3", "median", "q1", "p10", "p5", "p1", "min", "range", "qrange", "mode", "t", "msign", "signrank", "probt", "probm", "probs", "normaltest", "probn", "gini", "mad", "sn", "qn", "std_qrange", "std_gini", "std_mad", "std_sn", "std_qn", "geomean", "harmean" };
fn canonical(k: []const u8) []const u8 {
    inline for (.{ "stddev", "stdmean", "skew", "kurt", "p25", "q2", "p50", "p75" }, .{ "std", "stderr", "skewness", "kurtosis", "q1", "median", "median", "q3" }) |alias, base| if (eq(k, alias)) return base;
    return k;
}
fn order(k: []const u8) usize {
    for (statOrder, 0..) |name, j| if (eq(canonical(k), name)) return j;
    return statOrder.len;
}
const tableKeys = [_][]const u8{ "n", "nmiss", "sumwgt", "sum", "mean", "std", "var", "skewness", "kurtosis", "min", "p1", "p5", "p10", "q1", "median", "q3", "p90", "p95", "p99", "max", "range", "qrange", "mode", "signrank", "probs", "t", "probt", "msign", "probm", "normaltest", "probn", "uss", "css", "cv", "stderr", "gini", "mad", "sn", "qn", "std_qrange", "std_gini", "std_mad", "std_sn", "std_qn", "geomean", "harmean" };
const tableNames = [_][]const u8{ "_NOBS_", "_NMISS_", "_SUMWGT_", "_SUM_", "_MEAN_", "_STD_", "_VARI_", "_SKEW_", "_KURT_", "_MIN_", "_P1_", "_P5_", "_P10_", "_Q1_", "_MEDIAN_", "_Q3_", "_P90_", "_P95_", "_P99_", "_MAX_", "_RANGE_", "_QRANGE_", "_MODE_", "_SGNRNK_", "_PROBS_", "_T_", "_PROBT_", "_MSIGN_", "_PROBM_", "_NORMAL_", "_PROBN_", "_USS_", "_CSS_", "_CV_", "_STDMEAN_", "_GINI_", "_MAD_", "_SN_", "_QN_", "_STDQRANGE_", "_STDGINI_", "_STDMAD_", "_STDSN_", "_STDQN_", "_GEOMEAN_", "_HARMEAN_" };
const tableLabels = [_][]const u8{ "Number of Nonmissing Observations", "Number of Missing Observations", "Sum of the Weights", "Sum", "Mean", "Standard Deviation", "Variance", "Skewness", "Kurtosis", "Minimum", "1st Percentile", "5th Percentile", "10th Percentile", "25th Percentile (Lower Quartile)", "50th Percentile (Median)", "75th Percentile (Upper Quartile)", "90th Percentile", "95th Percentile", "99th Percentile", "Maximum", "Range", "Interquartile range", "Mode", "Centered Signed Rank", "P-Value of Signed Rank Test", "Student's t Statistic", "P-Value of t Statistic", "Sign Statistic", "P-Value of Sign Statistic", "Test Statistic for Normality", "P-Value of Test for Normality", "Uncorrected Sum of Squares", "Corrected Sum of Squares", "Coefficient of Variation", "Standard Error of the Mean", "Gini's Mean Difference", "Median Absolute Difference About the Median", "Sn", "Qn", "Interquartile Range Standard Deviation", "Gini's Standard Deviation", "MAD Standard Deviation", "Sn Standard Deviation", "Qn Standard Deviation", "Geometric Mean", "Harmonic Mean" };
fn label(k: []const u8) []const u8 {
    if (eq(canonical(k), "css")) return "the corrected sum of squares";
    if (eq(canonical(k), "cv")) return "the coefficient of variation";
    if (eq(canonical(k), "gini")) return "Gini's mean difference";
    if (eq(canonical(k), "geomean")) return "geometric mean";
    if (eq(canonical(k), "harmean")) return "harmonic mean";
    if (eq(canonical(k), "kurtosis")) return "kurtosis";
    if (eq(canonical(k), "mean")) return "the mean";
    if (eq(canonical(k), "max")) return "the largest value";
    if (eq(canonical(k), "mad")) return "MAD";
    if (eq(canonical(k), "median")) return "the median";
    if (eq(canonical(k), "min")) return "the smallest value";
    if (eq(canonical(k), "mode")) return "the most frequent value";
    if (eq(canonical(k), "msign")) return "the sign statistic";
    if (eq(canonical(k), "n")) return "number of nonmissing values";
    if (eq(canonical(k), "nmiss")) return "number of missing values";
    if (eq(canonical(k), "nobs")) return "number of observations";
    if (eq(canonical(k), "p1")) return "the 1st percentile";
    if (eq(canonical(k), "p5")) return "the 5th percentile";
    if (eq(canonical(k), "p10")) return "the 10th percentile";
    if (eq(canonical(k), "p90")) return "the 90th percentile";
    if (eq(canonical(k), "p95")) return "the 95th percentile";
    if (eq(canonical(k), "p99")) return "the 99th percentile";
    if (eq(canonical(k), "normaltest")) return "the normality test statistic";
    if (eq(canonical(k), "probn")) return "p-value of normality test stat";
    if (eq(canonical(k), "probm")) return "p-value of the sign statistic";
    if (eq(canonical(k), "probs")) return "p-value of signed rank stat";
    if (eq(canonical(k), "probt")) return "p-value of the t statistic";
    if (eq(canonical(k), "q1")) return "the lower quartile";
    if (eq(canonical(k), "q3")) return "the upper quartile";
    if (eq(canonical(k), "qn")) return "Qn";
    if (eq(canonical(k), "qrange")) return "the interquartile range";
    if (eq(canonical(k), "range")) return "the range";
    if (eq(canonical(k), "std")) return "the standard deviation";
    if (eq(canonical(k), "stderr")) return "the standard error of the mean";
    if (eq(canonical(k), "std_gini")) return "standard deviation from GINI";
    if (eq(canonical(k), "skewness")) return "skewness";
    if (eq(canonical(k), "std_mad")) return "standard deviation from MAD";
    if (eq(canonical(k), "sn")) return "Sn";
    if (eq(canonical(k), "std_qn")) return "standard deviation from QN";
    if (eq(canonical(k), "std_qrange")) return "standard deviation from QRANGE";
    if (eq(canonical(k), "signrank")) return "the signed rank statistic";
    if (eq(canonical(k), "std_sn")) return "standard deviation from SN";
    if (eq(canonical(k), "sum")) return "the sum";
    if (eq(canonical(k), "sumwgt")) return "sum of the weights";
    if (eq(canonical(k), "t")) return "Student's t statistic";
    if (eq(canonical(k), "uss")) return "the uncorrected sum of squares";
    if (eq(canonical(k), "var")) return "the variance";
    return k;
}

pub fn warnPrecision(cx: proc.ProcCtx, ds: *Dataset, col: usize, small_mean: bool) !void {
    const name = ds.columns.items[col].name;
    if (small_mean) {
        try cx.diags.warn(0, "The mean of variable {s} is too small relative to its range, numerical inaccuracies may occur. Recode if possible.", .{name});
    } else {
        try cx.diags.warn(0, "The range of variable {s} is too small relative to its mean, numerical inaccuracies may occur. Recode if possible.", .{name});
    }
}

fn reportByNote(cx: proc.ProcCtx, ds: *Dataset, by: []const usize, group: ?[]const Value, opt: Options) !void {
    if (by.len == 0 or group == null) return;
    const row = firstByRow(opt, group.?, by);
    const source = opt.source orelse ds;
    try @import("by_groups.zig").reportNote(cx.arena, cx.diags, source, row, by);
}

pub fn buildOutputs(cx: proc.ProcCtx, ds: *Dataset, acols: []const usize, ccols: []const usize, bcols: []const usize, ids: []const usize, wc: ?usize, vd: h.VarDef, def: u8, mu0: f64, opt: Options, outputs: []Output, levels: []const h.FmtLevels, toks: []const Token, noprint: bool, incomplete: ?*CalculationFailure) diag.Error!void {
    const a = cx.arena;
    var specs: std.ArrayList(Output) = .empty;
    try specs.appendSlice(a, outputs);
    if (opt.outtable) |name| try specs.append(a, .{ .name = name });
    for (specs.items, 0..) |*spec, oi| {
        const table = oi == outputs.len;
        const name = spec.name orelse blk: {
            var n: usize = 1;
            while (true) : (n += 1) {
                const candidate = try std.fmt.allocPrint(a, "data{d}", .{n});
                if (cx.lib.find(candidate) == null) break :blk candidate;
            }
        };
        const od = try a.create(Dataset);
        od.* = Dataset.init(a, name);
        const source = opt.source orelse ds;
        if (table and source.rows.items.len == 0) {
            // SAS leaves an OUTTABLE created from an empty input undescribed.
            try cx.lib.put(name, od);
            continue;
        }
        var table_label = false;
        var keycols: std.ArrayList(usize) = .empty;
        try keycols.appendSlice(a, bcols);
        if (opt.idout and !table) for (ids) |ci| {
            var found = false;
            for (keycols.items) |k| {
                if (k == ci) found = true;
            }
            if (!found) try keycols.append(a, ci);
        };
        try keycols.appendSlice(a, ccols);
        for (keycols.items) |ci| {
            var c = ds.columns.items[ci];
            if (h.fmtLevelsFor(levels, ci)) |fl| {
                c.type = fl.ty;
                c.format = fl.spec;
            }
            _ = try od.addColumnLike(c.name, c);
        }
        if (table) {
            _ = try od.addColumn("_VAR_", .char);
            var name_len: usize = 8;
            for (acols) |ci| {
                name_len = @max(name_len, ds.columns.items[ci].name.len);
                if (ds.columns.items[ci].label) |vl| if (std.mem.trim(u8, vl, " ").len > 0) {
                    table_label = true;
                };
            }
            od.setLen("_VAR_", name_len);
            od.setLabel("_VAR_", "Variable Name");
            if (table_label) {
                _ = try od.addColumn("_LABEL_", .char);
                od.setLen("_LABEL_", 40);
                od.setLabel("_LABEL_", "Variable Label");
            }
            for (tableNames, tableLabels) |n, l| {
                _ = try od.addColumn(n, .num);
                od.setLabel(n, l);
            }
            od.label = "Summary Statistics";
            od.ds_type = "OUTTABLE"; // data set type SAS 9.4 M9 records (PROC CONTENTS)
        } else {
            std.mem.sort(Request, spec.req.items, {}, struct {
                fn less(_: void, l: Request, r: Request) bool {
                    return order(l.key) < order(r.key);
                }
            }.less);
            if (spec.pre.len > acols.len) return cx.diags.fail(error.ParseError, 0, "UNIVARIATE: too many percentile prefixes", .{});
            const outer = if (spec.byvar) spec.pre.len else spec.pts.len;
            const inner = if (spec.byvar) spec.pts.len else spec.pre.len;
            for (0..outer) |j| for (0..inner) |k| {
                const vi = if (spec.byvar) j else k;
                const pi = if (spec.byvar) k else j;
                try spec.req.append(a, .{ .key = "percentile", .name = try pctName(a, spec.pre[vi], if (pi < spec.suffix.len) spec.suffix[pi] else null, spec.pts[pi], spec.ndec), .var_index = vi, .pct = spec.pts[pi] });
            };
            // SAS orders normal limits before distribution-free limits, each
            // lower group before upper, independently of source option order.
            if (wc != null and spec.cis.items.len > 0) try cx.diags.warn(0, "Confidence intervals for percentiles are not computed when a WEIGHT statement is used.", .{});
            for ([_]bool{ false, true }) |dfci| for (spec.cis.items) |ci| {
                if (wc != null) continue;
                if (ci.df != dfci) continue;
                for ([_]bool{ false, true }) |upper| {
                    const pre = if (upper) ci.upperpre else ci.lowerpre;
                    const suffix = if (upper) ci.uppername else ci.lowername;
                    if (pre.len > acols.len) return cx.diags.fail(error.ParseError, 0, "UNIVARIATE: too many confidence prefixes", .{});
                    const outer_ci = if (spec.byvar) pre.len else spec.pts.len;
                    const inner_ci = if (spec.byvar) spec.pts.len else pre.len;
                    for (0..outer_ci) |j| for (0..inner_ci) |k| {
                        const vi = if (spec.byvar) j else k;
                        const pi = if (spec.byvar) k else j;
                        try spec.req.append(a, .{ .key = "percentile", .name = try pctName(a, pre[vi], if (pi < suffix.len) suffix[pi] else null, spec.pts[pi], spec.ndec), .var_index = vi, .pct = spec.pts[pi], .ci = ci, .upper = upper });
                    };
                }
            };
            // Names beyond the last VAR variable are ignored (SAS 9.4 run:
            // `n=n1 n2 n3` with two variables writes n1 and n2).
            {
                var w: usize = 0;
                for (spec.req.items) |r| if (r.pct != null or r.var_index < acols.len) {
                    spec.req.items[w] = r;
                    w += 1;
                };
                spec.req.items.len = w;
            }
            var unique: std.ArrayList(Request) = .empty;
            for (spec.req.items) |r| {
                var duplicate = od.indexOf(r.name) != null;
                for (unique.items) |old| {
                    if (eq(old.name, r.name)) duplicate = true;
                }
                if (duplicate) {
                    try cx.diags.warn(0, "Variable {s} already exists on file {s}", .{ r.name, name });
                    continue;
                }
                try unique.append(a, r);
            }
            spec.req = unique;
            var has_pct = false;
            for (spec.req.items) |r| {
                if (r.var_index >= acols.len) return cx.diags.fail(error.ParseError, 0, "UNIVARIATE: too many OUTPUT variable names", .{});
                if (od.indexOf(r.name) != null) return cx.diags.fail(error.ParseError, 0, "UNIVARIATE: duplicate output variable {s}", .{r.name});
                _ = try od.addColumn(r.name, .num);
                const vn = ds.columns.items[acols[r.var_index]].name;
                // SAS writes the PCTLPTS= value with D8. (`the   2.5000 percentile`,
                // `the    100.0 percentile`, `the        0 percentile`).
                const l = if (r.pct) |p| try std.fmt.allocPrint(a, "the {s} percentile, {s}", .{ try @import("../format.zig").apply(a, .{ .num = p }, "D8."), vn }) else try std.fmt.allocPrint(a, "{s}, {s}", .{ label(r.key), vn });
                od.setLabel(r.name, l);
                // QRANGE alone does not make SAS name the percentile definition.
                has_pct = has_pct or r.pct != null or percentile(r.key) != null;
            }
            od.ds_type = "OUT";
            od.label = if (has_pct and wc != null) "Selected Summary Statistics (Percentile Definition=Weighted)" else if (has_pct) try std.fmt.allocPrint(a, "Selected Summary Statistics (Percentile Definition={d})", .{def}) else "Selected Summary Statistics";
        }
        var input_offset: usize = 0;
        for (try bySlices(a, ds.rows.items, bcols, opt)) |bs| {
            const partial = if (incomplete) |failure| failure.partialAt(input_offset) else null;
            if (partial != null and (!table or partial.? == 0)) break;
            input_offset += bs.rows.len;
            const first_row = od.rows.items.len;
            var bd = Dataset.init(a, ds.name);
            bd.columns = ds.columns;
            try bd.rows.appendSlice(a, bs.rows);
            const groups = try analysisGroups(a, &bd, ccols, wc, opt);
            for (groups, 0..) |g, gi| {
                // OUTPUT finishes a whole BY group at once. OUTTABLE can retain a
                // prefix of the analysis-variable-major CLASS summaries within it.
                const nvars = if (partial) |cells| cells / groups.len + @intFromBool(gi < cells % groups.len) else acols.len;
                if (partial != null and nvars == 0) continue;

                var gd = Dataset.init(a, ds.name);
                gd.columns = ds.columns;
                try gd.rows.appendSlice(a, g.rows);
                const analysis = try analysisView(a, &gd, acols, wc, opt);
                const nobs = outputNobs(g.rows, bcols, opt);
                const summaries = try a.alloc(Summary, acols.len);
                var robust = table;
                for (spec.req.items) |r| if (eq(r.key, "normaltest") or eq(r.key, "probn") or robustScaleKeyword(r.key)) {
                    robust = true;
                };
                for (acols[0..nvars], 0..) |ci, j| {
                    summaries[j] = try summarize(a, analysis.ds, ci, analysis.weight, vd, opt.inference.mu(j, mu0), robust, opt);
                    if (!opt.precision_reported and noprint and oi == 0 and (summaries[j].s.small_range or summaries[j].s.small_mean))
                        try warnPrecision(cx, ds, ci, summaries[j].s.small_mean);
                    // CLASS counts weight-eligible observations, including missing
                    // analysis values. Keep pooled/BY pre-exclusion totals separate.
                    summaries[j].nobs = if (ccols.len > 0) summaries[j].s.n + summaries[j].nmiss else nobs;
                    if (table and !opt.inference.forceqn and wc == null and summaries[j].pairs.len > 65_526)
                        try cx.diags.warn(0, "UNIVARIATE: Qn is not computed by default above 65526 nonmissing observations for {s}", .{ds.columns.items[ci].name});
                    if (table and !opt.inference.forcesn and wc == null and summaries[j].pairs.len > 1_000_000)
                        try cx.diags.warn(0, "UNIVARIATE: Sn is not computed by default above 1000000 nonmissing observations for {s}", .{ds.columns.items[ci].name});
                }
                const nrows = if (table) nvars else 1;
                for (0..nrows) |vi| {
                    const row = try a.alloc(Value, od.columns.items.len);
                    for (row) |*v| v.* = .{ .num = nan };
                    for (keycols.items, 0..) |ci, j| {
                        if (g.rows.len > 0) {
                            row[j] = g.rows[0][ci];
                            if (opt.idout and !table) for (ids) |id| {
                                if (ci == id and bs.rows.len > 0) row[j] = firstByRow(opt, bs.rows[0], bcols)[ci];
                            };
                            if (h.fmtLevelsFor(levels, ci) != null) row[j] = classRepresentative(opt, ccols, ci, g.rows[0]);
                            if (std.mem.indexOfScalar(usize, bcols, ci) != null) row[j] = bs.rep.?[ci];
                        } else if (od.columns.items[j].type == .char) row[j] = .{ .str = "" };
                    }
                    var at = keycols.items.len;
                    if (table) {
                        row[at] = .{ .str = ds.columns.items[acols[vi]].name };
                        at += 1;
                        if (table_label) {
                            const variable_label = ds.columns.items[acols[vi]].label orelse "";
                            row[at] = .{ .str = variable_label[0..@min(variable_label.len, 40)] };
                            at += 1;
                        }
                        for (tableKeys, 0..) |k, j| row[at + j] = h.numV(summaries[vi].value(k, if (wc != null) 5 else def, vd, opt.inference.mu(vi, mu0)));
                    } else for (spec.req.items, 0..) |r, j| {
                        const z = summaries[r.var_index];
                        row[at + j] = h.numV(if (r.pct) |p| if (r.ci) |ci| try confidenceValue(a, z, p, ci, r.upper, opt.inference.alpha, wc != null) else quantile(z.pairs, p, if (wc != null) 5 else def) else z.value(r.key, if (wc != null) 5 else def, vd, opt.inference.mu(r.var_index, mu0)));
                    }
                    try od.appendRow(row);
                }
            }
            // OUTTABLE is BY-major, then analysis-variable-major, then CLASS.
            // OUTPUT remains one row per CLASS combination within each BY group.
            if (table and acols.len > 1 and groups.len > 1) {
                const rows = od.rows.items[first_row..];
                const original = try a.dupe([]const Value, rows);
                const full_vars = rows.len / groups.len;
                const extra_groups = rows.len % groups.len;
                for (rows, 0..) |*row, i| {
                    const gi = i % groups.len;
                    row.* = original[gi * full_vars + @min(gi, extra_groups) + i / groups.len];
                }
            }
        }
        if (incomplete == null) try cx.lib.put(name, od);
        try h.applyOutOptions(a, od, if (table) toks else spec.tokens, cx.diags, if (table) "outtable" else "out");
        if (incomplete) |failure| {
            const old = cx.lib.find(name) != null;
            const info: CalculationFailure.OutputInfo = .{
                .name = try @import("variable_lists.zig").datasetName(a, od),
                .variables = od.columns.items.len,
                .observations = od.rows.items.len,
                .preserved = old,
            };
            // M9 reports the OUTTABLE first, then the OUTPUT statements in source order.
            if (table) try failure.outputs.insert(a, 0, info) else try failure.outputs.append(a, info);
            if (!old) try cx.lib.put(name, od);
        }
    }
}
const ext = @import("ods_univ_extremes.zig");
const ods_cells = @import("ods_table.zig");

fn displayObservation(a: Allocator, out: *std.ArrayList(u8), side: ext.Side, ids: []const usize, fc: ?usize) !void {
    if (ids.len == 0 and fc == null) {
        try out.appendSlice(a, try h.rjust(a, try h.uNum(a, side.value), 9));
        try out.appendSlice(a, try h.rjust(a, try std.fmt.allocPrint(a, "{d}", .{side.obs}), 5));
        return;
    }
    try out.appendSlice(a, try h.uNum(a, side.value));
    for (ids) |ci| {
        try out.appendSlice(a, "  ");
        try out.appendSlice(a, try cell(a, side.source[ci]));
    }
    if (fc) |ci| try out.appendSlice(a, try std.fmt.allocPrint(a, "  {d}", .{@floor(h.toNum(side.source[ci]))}));
    try out.appendSlice(a, try std.fmt.allocPrint(a, "  {d}", .{side.obs}));
}
/// SAS 9.4M9 table order: Modes follows BasicMeasures; ExtremeObs and
/// ExtremeValues follow Quantiles; Frequencies is last, after MissingValues.
pub const ExtrasPart = enum { modes, extremes, frequencies };
pub fn renderExtras(a: Allocator, out: *std.ArrayList(u8), ds: *Dataset, col: usize, wc: ?usize, pairs: []const h.XW, opt: Options, ids: []const usize, part: ExtrasPart) !void {
    if (part == .extremes and opt.nextrobs > 0) {
        const start = out.items.len;
        // Deduplicate FREQ copies by physical identity in expected O(N), then
        // retain the SAS low/high tie orders with O(U log U) sorting.
        var seen: std.AutoHashMapUnmanaged(usize, void) = .empty;
        defer seen.deinit(a);
        var extreme: std.ArrayList(h.XW) = .empty;
        for (pairs) |p| {
            var v = p;
            if (opt.obscol) |ci| v.obs = @intFromFloat(h.toNum(ds.rows.items[p.obs - 1][ci]));
            const entry = try seen.getOrPut(a, v.obs);
            if (!entry.found_existing) try extreme.append(a, v);
        }
        std.mem.sort(h.XW, extreme.items, {}, struct {
            fn less(_: void, l: h.XW, r: h.XW) bool {
                return l.x < r.x or (l.x == r.x and l.obs > r.obs);
            }
        }.less);
        const highest = try a.dupe(h.XW, extreme.items);
        std.mem.sort(h.XW, highest, {}, struct {
            fn less(_: void, l: h.XW, r: h.XW) bool {
                return l.x < r.x or (l.x == r.x and l.obs < r.obs);
            }
        }.less);
        try out.appendSlice(a, "\n" ++ (" " ** 23) ++ "Extreme Observations\n\n");
        try out.appendSlice(a, (" " ** 11) ++ "----Lowest----" ++ (" " ** 8) ++ "---Highest---\n\n");
        var display_ids: std.ArrayList(usize) = .empty;
        // The listing groups numeric ID columns before character columns.
        // The ODS dataset retains the original ID statement order.
        for ([_]@import("../pdv.zig").VarType{ .num, .char }) |kind| {
            for (ids) |ci| if (ds.columns.items[ci].type == kind) { try display_ids.append(a, ci); };
        }
        if (ids.len == 0 and opt.freqcol == null) {
            try out.appendSlice(a, (" " ** 11) ++ "Value      Obs" ++ (" " ** 8) ++ "Value      Obs");
        } else {
            for (0..2) |column| {
                try out.appendSlice(a, if (column == 0) "           Value" else "        Value");
                for (display_ids.items) |ci| {
                    try out.appendSlice(a, try std.fmt.allocPrint(a, "  {s}", .{ds.columns.items[ci].name}));
                }
                if (opt.freqcol != null) try out.appendSlice(a, "  Freq");
                try out.appendSlice(a, "  Obs");
            }
        }
        try out.appendSlice(a, "\n\n");
        var table = try ext.observations(opt.ods, ids, opt.freqcol);
        const n = @min(opt.nextrobs, extreme.items.len);
        for (0..n) |j| {
            const low = extreme.items[j];
            const high = highest[highest.len - n + j];
            const sides = [_]ext.Side{
                .{ .value = low.x, .obs = low.obs, .source = sourceRow(opt.source orelse ds, opt, low.obs) },
                .{ .value = high.x, .obs = high.obs, .source = sourceRow(opt.source orelse ds, opt, high.obs) },
            };
            try out.appendSlice(a, " " ** 11);
            try displayObservation(a, out, sides[0], display_ids.items, opt.freqcol);
            try out.appendSlice(a, " " ** 8);
            try displayObservation(a, out, sides[1], display_ids.items, opt.freqcol);
            try out.append(a, '\n');
            if (table) |*t| try ext.observationRow(t, ids, opt.freqcol, sides);
        }
        if (table) |*t| try t.finish();
        try opt.listing.finish(a, out, start, "ExtremeObs");
    }
    const Run = struct { x: f64, count: usize, w: f64 };
    var runs: std.ArrayList(Run) = .empty;
    var total: f64 = 0;
    var best: usize = 0;
    for (pairs) |p| {
        total += p.w;
        if (runs.items.len > 0 and runs.items[runs.items.len - 1].x == p.x) {
            runs.items[runs.items.len - 1].count += 1;
            runs.items[runs.items.len - 1].w += p.w;
        } else try runs.append(a, .{ .x = p.x, .count = 1, .w = p.w });
        best = @max(best, runs.items[runs.items.len - 1].count);
    }
    if (part == .modes and opt.modes) {
        const start = out.items.len;
        try out.appendSlice(a, "\nModes\nMode    Count\n");
        var table = try ext.modes(opt.ods);
        if (best < 2 and runs.items.len != 1) {
            try out.appendSlice(a, ".       .\n");
            if (table) |*t| try t.row(&.{ Value.missing, Value.missing });
        } else for (runs.items) |r| {
            if (r.count == best) {
                try out.appendSlice(a, try std.fmt.allocPrint(a, "{s}    {d}\n", .{ try h.uNum(a, r.x), r.count }));
                if (table) |*t| try t.row(&.{ ods_cells.n(r.x), ods_cells.n(@floatFromInt(r.count)) });
            }
        }
        if (table) |*t| try t.finish();
        try opt.listing.finish(a, out, start, "Modes");
    }
    if (part == .extremes and opt.nextrval > 0) {
        const start = out.items.len;
        // SAS 9.4 prints the Freq columns when a FREQ statement is in
        // effect, or when some value of the variable occurs more than once
        // in this group, even if no displayed extreme does.
        const show_freq = opt.freqcol != null or best > 1;
        try out.appendSlice(a, if (show_freq) "\nExtreme Values\nLowest                 Highest\nOrder Value Freq    Order Value Freq\n" else "\nExtreme Values\nLowest          Highest\nOrder Value    Order Value\n");
        var table = try ext.values(opt.ods);
        const n = @min(opt.nextrval, runs.items.len);
        for (0..n) |j| {
            const hi = runs.items.len - n + j;
            const low = runs.items[j];
            const high = runs.items[hi];
            try out.appendSlice(a, if (show_freq)
                try std.fmt.allocPrint(a, "{d} {s} {d}    {d} {s} {d}\n", .{ j + 1, try h.uNum(a, low.x), low.count, hi + 1, try h.uNum(a, high.x), high.count })
            else
                try std.fmt.allocPrint(a, "{d} {s}    {d} {s}\n", .{ j + 1, try h.uNum(a, low.x), hi + 1, try h.uNum(a, high.x) }));
            if (table) |*t| try t.row(&.{ ods_cells.n(@floatFromInt(j + 1)), ods_cells.n(low.x), ods_cells.n(@floatFromInt(low.count)), ods_cells.n(@floatFromInt(hi + 1)), ods_cells.n(high.x), ods_cells.n(@floatFromInt(high.count)) });
        }
        if (table) |*t| try t.finish();
        try opt.listing.finish(a, out, start, "ExtremeValues");
    }
    if (part == .frequencies and opt.freq) {
        const start = out.items.len;
        try out.appendSlice(a, if (wc == null) "\nFrequency Counts\nValue Count Cell Cum\n" else "\nWeighted Frequency Counts\nValue Count Weighted Count Cell Cum\n");
        var table = try ext.frequencies(opt.ods, wc != null);
        var cum: f64 = 0;
        for (runs.items) |r| {
            const pct = 100 * r.w / total;
            cum += pct;
            try out.appendSlice(a, try std.fmt.allocPrint(a, "{s} {d} ", .{ try h.uNum(a, r.x), r.count }));
            if (wc != null) try out.appendSlice(a, try std.fmt.allocPrint(a, "{s} ", .{try h.uNum(a, r.w)}));
            try out.appendSlice(a, if (total > 0) try std.fmt.allocPrint(a, "{d:.1} {d:.1}\n", .{ pct, cum }) else ". .\n");
            if (table) |*t| {
                const value = ods_cells.n(r.x);
                const count = ods_cells.n(@floatFromInt(r.count));
                const percent = ods_cells.n(if (total > 0) pct else nan);
                const cumulative = ods_cells.n(if (total > 0) cum else nan);
                if (wc != null) try t.row(&.{ value, count, ods_cells.n(r.w), percent, cumulative }) else try t.row(&.{ value, count, percent, cumulative });
            }
        }
        if (table) |*t| try t.finish();
        try opt.listing.finish(a, out, start, "Frequencies");
    }
    _ = col;
}

test "UNIVARIATE extremes preserve physical identities ties and FREQ across BY groups" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var lib = @import("../exec.zig").Library.init(a);
    var ds = Dataset.init(a, "d");
    for ([_][]const u8{ "g", "x", "f" }) |name| _ = try ds.addColumn(name, .num);
    _ = try ds.addColumn("id", .char);
    // Real SAS probe: first row missing, then ties in two BY groups. FREQ
    // copies must not consume extreme slots or renumber physical observations.
    const rows = [_][3]f64{
        .{ 1, nan, 1 }, .{ 1, 1, 3 }, .{ 1, 1, 2 }, .{ 1, 9, 2 }, .{ 1, 9, 3 },
        .{ 2, 2, 2 },   .{ 2, 2, 3 }, .{ 2, 8, 3 }, .{ 2, 8, 2 },
    };
    for (rows, [_][]const u8{ "Missing", "A", "B", "C", "D", "E", "F", "G", "H" }) |row, id| {
        try ds.appendRow(&.{ .{ .num = row[0] }, .{ .num = row[1] }, .{ .num = row[2] }, .{ .str = id } });
    }
    try lib.put("d", &ds);
    var d = diag.Diagnostics.init(a);
    var out: std.ArrayList(u8) = .empty;
    const toks = try @import("../lexer.zig").tokenize(a, "proc univariate data=d nextrobs=3; by g; var x; id id; freq f; run;", &d);
    try proc.runUnivariate(.{ .arena = a, .lib = &lib, .diags = &d }, &out, toks);
    try std.testing.expect(!d.hasErrors());
    for ([_][]const u8{
        "1  B  2  3        1  B  2  3\n",
        "1  A  3  2        9  C  2  4\n",
        "9  D  3  5        9  D  3  5\n",
        "2  F  3  7        2  F  3  7\n",
        "2  E  2  6        8  G  3  8\n",
        "8  H  2  9        8  H  2  9\n",
    }) |line| try std.testing.expect(std.mem.indexOf(u8, out.items, line) != null);
    out.clearRetainingCapacity();
    const zero = try @import("../lexer.zig").tokenize(a, "proc univariate data=d nextrobs=0 nextrval=2 modes freq; by g; var x; freq f; run;", &d);
    try proc.runUnivariate(.{ .arena = a, .lib = &lib, .diags = &d }, &out, zero);
    try std.testing.expect(!d.hasErrors());
    try std.testing.expect(std.mem.indexOf(u8, out.items, "Extreme Observations") == null);
    for ([_][]const u8{
        "Modes\nMode    Count\n1    5\n9    5\n",
        "Modes\nMode    Count\n2    5\n8    5\n",
        "Order Value Freq    Order Value Freq\n1 1 5    1 1 5\n2 9 5    2 9 5\n",
        "Order Value Freq    Order Value Freq\n1 2 5    1 2 5\n2 8 5    2 8 5\n",
        "Value Count Cell Cum\n1 5 50.0 50.0\n9 5 50.0 100.0\n",
        "Value Count Cell Cum\n2 5 50.0 50.0\n8 5 50.0 100.0\n",
    }) |section| try std.testing.expect(std.mem.indexOf(u8, out.items, section) != null);
}

fn cell(a: Allocator, v: Value) ![]const u8 {
    return switch (v) {
        .str => |s| s,
        .num => |n| try h.uNum(a, n),
    };
}

test "UNIVARIATE rounding uses even multiples including negative ties" {
    try std.testing.expectEqual(@as(f64, -2), roundEven(-2.5));
    try std.testing.expectEqual(@as(f64, -2), roundEven(-1.5));
    try std.testing.expectEqual(@as(f64, 0), roundEven(0.5));
    try std.testing.expectEqual(@as(f64, 2), roundEven(2.5));
}

const quantile = h.univPercentile;

fn sourceRow(ds: *Dataset, opt: Options, obs: usize) []const Value {
    if (opt.source_rows.get(obs)) |row| return row;
    if (opt.obscol) |ci| {
        for (ds.rows.items) |row| if (h.toNum(row[ci]) == @as(f64, @floatFromInt(obs))) return row;
    }
    return ds.rows.items[obs - 1];
}
pub fn orderGroups(groups: []h.MeansGroup, cols: []const usize, opt: Options) void {
    if (cols.len == 0 or groups.len < 2) return;
    const Context = struct {
        cols: []const usize,
        opt: Options,
        fn less(c: @This(), l: h.MeansGroup, r: h.MeansGroup) bool {
            for (c.cols, 0..) |ci, j| {
                const label_order = h.compareValue(l.rep[ci], r.rep[ci]);
                if (label_order != .eq)
                    return c.opt.classLevel(l.rep, j).less(c.opt.classLevel(r.rep, j), c.opt.class_order[j], label_order);
            }
            return false;
        }
    };
    std.mem.sort(h.MeansGroup, groups, Context{ .cols = cols, .opt = opt }, Context.less);
}

fn testData(a: Allocator) !*@import("../exec.zig").Library {
    const lib = try a.create(@import("../exec.zig").Library);
    lib.* = @import("../exec.zig").Library.init(a);
    const ds = try a.create(Dataset);
    ds.* = Dataset.init(a, "d");
    for ([_][]const u8{ "x", "y", "w", "f", "g" }) |name| {
        _ = try ds.addColumn(name, .num);
    }
    for ([_][5]f64{ .{ 0, 100, 1, 1, 1 }, .{ 10, 200, 1, 2, 1 }, .{ 20, 300, 1, 1, 2 }, .{ 30, 400, 1, 1, 1 } }) |row| {
        var v: [5]Value = undefined;
        for (row, 0..) |x, j| v[j] = .{ .num = x };
        try ds.appendRow(&v);
    }
    try lib.put("d", ds);
    return lib;
}
fn testRun(a: Allocator, lib: *@import("../exec.zig").Library, source: []const u8) !void {
    var d = diag.Diagnostics.init(a);
    var out: std.ArrayList(u8) = .empty;
    const t = try @import("../lexer.zig").tokenize(a, source, &d);
    try proc.runUnivariate(.{ .arena = a, .lib = lib, .diags = &d }, &out, t);
    try std.testing.expect(!d.hasErrors());
}
fn testCell(ds: *Dataset, row: usize, name: []const u8) f64 {
    return h.toNum(ds.rows.items[row][ds.indexOf(name).?]);
}
test "UNIVARIATE default BEST12 CLASS groups retain numeric observations and format attributes" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const lib = try testData(a);
    const ds = lib.find("d").?;
    ds.rows.clearRetainingCapacity();
    const values = [_]f64{ 0.123456789012355, 0.123456789045678, 0.123456789012345 };
    for (values) |x| try ds.appendRow(&.{ .{ .num = x }, .{ .num = 1 }, .{ .num = 1 }, .{ .num = 1 }, .{ .num = 1 } });
    for ([_][]const u8{ "", "format x best12.;", "format x best16.;" }, 0..) |format_stmt, j| {
        try testRun(a, lib, try std.fmt.allocPrint(a, "proc univariate data=d noprint;class x(order=data);{s}var x;output out=o n=n sum=s;run;", .{format_stmt}));
        const o = lib.find("o").?;
        const col = o.columns.items[o.indexOf("x").?];
        try std.testing.expectEqual(@as(usize, if (j == 2) 3 else 1), o.rows.items.len);
        if (j == 0) try std.testing.expect(col.format == null) else try std.testing.expect(eq(col.format.?, if (j == 1) "best12." else "best16."));
        try std.testing.expectEqual(values[0], testCell(o, 0, "x"));
        try std.testing.expectEqual(@as(f64, if (j == 2) 1 else 3), testCell(o, 0, "n"));
        try std.testing.expectApproxEqAbs(if (j == 2) values[0] else values[0] + values[1] + values[2], testCell(o, 0, "s"), 1e-15);
    }
}

test "UNIVARIATE corrected sums respect original FREQ observations and small-range precision" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const lib = try testData(a);
    const ds = lib.find("d").?;
    for ([_]f64{ 1099511627776, 70368744177664 }, 0..) |offset, scale| {
        ds.rows.clearRetainingCapacity();
        const obs = [_]f64{ 0, 1, 2, 4, 5, 7, 11, 11, 20 };
        const weights = [_]f64{ 1, 0.25, 2, 3, 0, nan, 1.5, 4, 2 };
        const frequencies = [_]f64{ 2, 1, 1, 1, 3, 4, 1, 2, 1 };
        for (obs, weights, frequencies) |x, w, f|
            try ds.appendRow(&.{ .{ .num = offset + x }, .{ .num = x }, .{ .num = w }, .{ .num = f }, .{ .num = 1 } });
        for ([_][]const u8{ "", "weight w;", "freq f;" }, [_]f64{ 323.554920431262, 530.427987773906, 391.931629454631 }, [_]f64{ 9, 8, 16 }) |role, ordinary_css, n| {
            try testRun(a, lib, try std.fmt.allocPrint(a, "proc univariate data=d noprint;var x;{s}output out=o n=n css=c skewness=sk kurtosis=ku;run;", .{role}));
            const out = lib.find("o").?;
            try std.testing.expectEqual(n, testCell(out, 0, "n"));
            try std.testing.expectApproxEqAbs(if (scale == 0) ordinary_css else 0, testCell(out, 0, "c"), 1e-11);
            if (scale == 1) {
                try std.testing.expect(std.math.isNan(testCell(out, 0, "sk")));
                try std.testing.expect(std.math.isNan(testCell(out, 0, "ku")));
            }
        }
    }
}

test "UNIVARIATE minimum weight distinguishes the previous and final weight totals" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const lib = try testData(a);
    const ds = lib.find("d").?;
    for ([_]f64{ 500, 501, 1000, 1001 }) |multiplier| {
        ds.rows.clearRetainingCapacity();
        const w = multiplier * @sqrt(std.math.floatMin(f64));
        for ([_]f64{ 1, 2 }) |x| try ds.appendRow(&.{ .{ .num = x }, .{ .num = x }, .{ .num = w }, .{ .num = 1 }, .{ .num = 1 } });
        try testRun(a, lib, "proc univariate data=d noprint vardef=weight;var x;weight w;output out=o mean=m css=c var=v;run;");
        const out = lib.find("o").?;
        try std.testing.expectEqual(if (multiplier == 1001) @as(f64, 0.5) else 0.25, testCell(out, 0, "c") / w);
        if (multiplier == 500) {
            try std.testing.expect(std.math.isNan(testCell(out, 0, "m")));
            try std.testing.expect(std.math.isNan(testCell(out, 0, "v")));
        } else {
            try std.testing.expectEqual(@as(f64, 1.5), testCell(out, 0, "m"));
        }
    }
}

test "UNIVARIATE suppresses a cancelled sum only after the last observation" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const lib = try testData(a);
    const ds = lib.find("d").?;
    const large: f64 = 4503599627370496;
    for ([_]f64{ 1, 2 }) |repeats| {
        ds.rows.clearRetainingCapacity();
        for ([_]f64{ large, -large, 100000 }, [_]f64{ 1, 1, repeats }) |x, f|
            try ds.appendRow(&.{ .{ .num = x }, .{ .num = x }, .{ .num = 1 }, .{ .num = f }, .{ .num = 1 } });
        try testRun(a, lib, "proc univariate data=d noprint;var x;freq f;output out=o sum=s mean=m;run;");
        const out = lib.find("o").?;
        const expected: f64 = if (repeats == 1) 0 else 200000;
        try std.testing.expectEqual(expected, testCell(out, 0, "s"));
        try std.testing.expectEqual(expected / (2 + repeats), testCell(out, 0, "m"));
    }
}

test "UNIVARIATE weight overflow retains completed BY groups and discards the current CLASS group" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const lib = try testData(a);
    const ds = lib.find("d").?;
    ds.rows.clearRetainingCapacity();
    const weight = std.math.ldexp(@as(f64, 1), 511);
    for ([_]f64{ 0.1, 1, 0.1 }, [_]f64{ 1, 4, 1 }, 1..) |raw, f, by| {
        try ds.appendRow(&.{ .{ .num = 0 }, .{ .num = 1 }, .{ .num = raw * weight }, .{ .num = f }, .{ .num = @floatFromInt(by) } });
    }
    for ([_][]const u8{ "by", "class", "class" }, [_][]const u8{ "first", "empty", "first" }, [_]usize{ 1, 0, 1 }) |role, name, expected| {
        const source = try std.fmt.allocPrint(a, "proc univariate data=d noprint;{s} g;var x;weight w;freq f;output out={s} n=n;run;", .{ role, name });
        var d = diag.Diagnostics.init(a);
        var listing: std.ArrayList(u8) = .empty;
        const tokens = try @import("../lexer.zig").tokenize(a, source, &d);
        try proc.runUnivariate(.{ .arena = a, .lib = lib, .diags = &d }, &listing, tokens);
        try std.testing.expect(d.hasErrors());
        const out = lib.find(name).?;
        try std.testing.expectEqual(expected, out.rows.items.len);
        if (expected > 0) try std.testing.expectEqual(@as(f64, 1), testCell(out, 0, "g"));
    }
}

test "UNIVARIATE skewness and kurtosis are invariant across ordinary, large, and small scales" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const lib = try testData(a);
    const ds = lib.find("d").?;
    for ([_]i32{ -400, 0, 300, 508 }) |exponent| {
        ds.rows.clearRetainingCapacity();
        for ([_]f64{ 1, -3, 5, 6, 10 }) |x| {
            try ds.appendRow(&.{ .{ .num = std.math.ldexp(x, exponent) }, .{ .num = 0 }, .{ .num = 1 }, .{ .num = 1 }, .{ .num = 1 } });
        }
        try testRun(a, lib, "proc univariate data=d noprint;var x;output out=q skewness=s kurtosis=k;run;");
        const out = lib.find("q").?;
        try std.testing.expectApproxEqAbs(@as(f64, -0.29081900633708), testCell(out, 0, "s"), 1e-12);
        try std.testing.expectApproxEqAbs(@as(f64, -0.41354554246094), testCell(out, 0, "k"), 1e-12);
    }
}

test "UNIVARIATE treats underflow of corrected and uncorrected squares independently" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const lib = try testData(a);
    const ds = lib.find("d").?;
    ds.rows.clearRetainingCapacity();
    const unit = @sqrt(std.math.floatMin(f64));
    for ([_]f64{ -0.99, -0.99, 0, 0.99, 0.99 }) |scaled| {
        try ds.appendRow(&.{ .{ .num = scaled * unit }, .{ .num = 0 }, .{ .num = 1 }, .{ .num = 1 }, .{ .num = 1 } });
    }
    try testRun(a, lib, "proc univariate data=d noprint;var x;output out=o std=d css=c uss=u;run;");
    const out = lib.find("o").?;
    try std.testing.expectEqual(@as(f64, 0), testCell(out, 0, "d"));
    try std.testing.expectEqual(@as(f64, 0), testCell(out, 0, "u"));
    try std.testing.expectApproxEqAbs(@as(f64, 2.041875), testCell(out, 0, "c") / unit / unit, 1e-13);
}

test "UNIVARIATE overflowing square sums are missing to subsequent DATA steps" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const lib = try testData(a);
    const ds = lib.find("d").?;
    ds.rows.clearRetainingCapacity();
    for ([_]f64{ 1e155, -1e155, 3, 4 }) |x| {
        try ds.appendRow(&.{ .{ .num = x }, .{ .num = 0 }, .{ .num = 1e-140 }, .{ .num = 1 }, .{ .num = 1 } });
    }
    try testRun(a, lib, "proc univariate data=d noprint;var x;weight w;output out=q sum=s mean=m css=c uss=u std=d;run;");
    const out = lib.find("q").?;
    for ([_][]const u8{ "c", "u", "d" }) |col| try std.testing.expect(std.math.isNan(testCell(out, 0, col)));
    try std.testing.expectApproxEqAbs(@as(f64, 7), testCell(out, 0, "s") / 1e-140, 1e-12);
    try std.testing.expectEqual(@as(f64, 1.75), testCell(out, 0, "m"));
}

test "UNIVARIATE all PCTLDEF surfaces and weighted definition five" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const lib = try testData(a);
    for ([_]f64{ 0, 0, 0, 2.5, 5 }, 1..) |want, def| {
        try testRun(a, lib, try std.fmt.allocPrint(a, "proc univariate data=d noprint pctldef={d}; var x y; output out=o mean=mx my p25=qx qy pctlpts=25 pctlpre=x_ y_; run;", .{def}));
        const o = lib.find("o").?;
        try std.testing.expectEqual(want, testCell(o, 0, "qx"));
        try std.testing.expectEqual(want, testCell(o, 0, "x_25"));
        try std.testing.expectEqual(@as(f64, 250), testCell(o, 0, "my"));
        try testRun(a, lib, try std.fmt.allocPrint(a, "proc univariate data=d noprint pctldef={d}; var x; weight w; output out=weighted q1=q pctlpts=25 pctlpre=p; run;", .{def}));
        try std.testing.expectEqual(@as(f64, 5), testCell(lib.find("weighted").?, 0, "q"));
    }
}
test "UNIVARIATE multiple OUTPUT statements percentile naming and order" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const lib = try testData(a);
    try testRun(a, lib, "proc univariate data=d noprint; var x y; output out=a pctlpts=85.125 20 pctlpre=x_ y_ pctlname=high; output out=b pctlgroup=byvar pctlpts=85.125 20 pctlpre=x_ y_ pctlndec=3; run;");
    const first = lib.find("a").?;
    const second = lib.find("b").?;
    for ([_][]const u8{ "x_high", "y_high", "x_20", "y_20" }, first.columns.items) |want, col| try std.testing.expectEqualStrings(want, col.name);
    for ([_][]const u8{ "x_85_125", "x_20", "y_85_125", "y_20" }, second.columns.items) |want, col| try std.testing.expectEqualStrings(want, col.name);
    try std.testing.expectEqualStrings("Selected Summary Statistics (Percentile Definition=5)", first.label.?);
    try std.testing.expect(first.indexOf("_TYPE_") == null and first.indexOf("_FREQ_") == null);
    try std.testing.expectEqual(@as(usize, 32), (try pctName(a, "abcdefghijklmnopqrstuvwxyzabcdef", "suffix", 50, 2)).len);
}
test "UNIVARIATE BY NOTSORTED keeps disjoint groups and FREQ counts" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const lib = try testData(a);
    try testRun(a, lib, "proc univariate data=d noprint; by g notsorted; var x; freq f; output out=o n=n nobs=no mean=m; run;");
    const o = lib.find("o").?;
    try std.testing.expectEqual(@as(usize, 3), o.rows.items.len);
    try std.testing.expectEqual(@as(f64, 3), testCell(o, 0, "n"));
    try std.testing.expectApproxEqAbs(@as(f64, 20.0 / 3.0), testCell(o, 0, "m"), 1e-12);
}
test "UNIVARIATE summary keywords and VARDEF=N moments" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const lib = try testData(a);
    try testRun(a, lib, "proc univariate data=d noprint vardef=n; var x y; output out=o nobs=no q2=q skew=sk kurt=ku geomean=gx gy harmean=hx hy; run;");
    const o = lib.find("o").?;
    try std.testing.expectEqual(@as(f64, 4), testCell(o, 0, "no"));
    try std.testing.expectEqual(@as(f64, 15), testCell(o, 0, "q"));
    try std.testing.expectApproxEqAbs(@as(f64, -1.36), testCell(o, 0, "ku"), 1e-12);
    try std.testing.expectEqual(@as(f64, 0), testCell(o, 0, "gx"));
    try std.testing.expectApproxEqAbs(@as(f64, 192), testCell(o, 0, "hy"), 1e-10);
}
test "UNIVARIATE CLASS parenthesized options and IDOUT metadata" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const lib = try testData(a);
    try testRun(a, lib, "proc univariate data=d noprint idout; class g(order=freq missing); id y; var x; output out=o n=n mean=m; run;");
    const o = lib.find("o").?;
    try std.testing.expectEqual(@as(usize, 2), o.rows.items.len);
    try std.testing.expectEqualStrings("y", o.columns.items[0].name);
    try std.testing.expectEqualStrings("g", o.columns.items[1].name);
    try std.testing.expectEqual(@as(f64, 100), testCell(o, 1, "y"));
    try std.testing.expectError(error.ParseError, testRun(a, lib, "proc univariate data=d;class g / missing;var x;run;"));
    try std.testing.expectError(error.ParseError, testRun(a, lib, "proc univariate data=d;class g();var x;run;"));
}

/// IDOUT uses the first source observation in the BY group, including FREQ=0.
fn firstByRow(opt: Options, row: []const Value, by: []const usize) []const Value {
    const ds = opt.source orelse return row;
    if (opt.obscol == null or ds.rows.items.len == 0) return row;
    if (by.len == 0) return ds.rows.items[0];
    const segment = bySegment(opt, row);
    if (segment == 0) return row;
    return opt.source_rows.get(opt.by_starts.items[segment - 1]) orelse row;
}

test "UNIVARIATE OUTTABLE weighted schema and unweighted normality" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const lib = try testData(a);
    try testRun(a, lib, "proc univariate data=d noprint outtable=t; var x y; weight w; run;");
    const t = lib.find("t").?;
    try std.testing.expectEqual(@as(usize, 47), t.columns.items.len);
    try std.testing.expectEqual(@as(usize, 2), t.rows.items.len);
    try std.testing.expectEqualStrings("Summary Statistics", t.label.?);
    try std.testing.expectEqual(@as(f64, 4), testCell(t, 0, "_NOBS_"));
    try std.testing.expectEqual(@as(f64, 250), testCell(t, 1, "_MEAN_"));
    try std.testing.expect(std.math.isNan(testCell(t, 0, "_NORMAL_")));
    try testRun(a, lib, "proc univariate data=d noprint outtable=normal; var x; run;");
    const normal = lib.find("normal").?;
    try std.testing.expectApproxEqAbs(@as(f64, 0.9929120068), testCell(normal, 0, "_NORMAL_"), 1e-9);
    try std.testing.expectApproxEqAbs(@as(f64, 0.9718770576), testCell(normal, 0, "_PROBN_"), 1e-7);
}
test "UNIVARIATE IDOUT retains excluded first source observation" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const lib = try testData(a);
    const d = lib.find("d").?;
    const r = try a.dupe(Value, d.rows.items[0]);
    r[3] = .{ .num = 0 };
    d.rows.items[0] = r;
    try testRun(a, lib, "proc univariate data=d noprint idout; by g notsorted; freq f; id y; var x; output out=o mean=m; run;");
    try std.testing.expectEqual(@as(f64, 100), testCell(lib.find("o").?, 0, "y"));
}

fn summaryOverflows(a: Allocator, view: Analysis, ci: usize, stat: h.Stats, def: u8, robust: bool) !bool {
    if (std.math.isInf(stat.std)) return true;
    const magnitude = @max(@abs(stat.min), @abs(stat.max));
    // Bound the quartile fences by 4*max(abs(x)) and the sum of pairwise
    // distances by n*(n-1)*max(abs(x)). Ordinary groups need no re-sort.
    const check_fences = magnitude >= std.math.floatMax(f64) / 4;
    const n: f64 = @floatFromInt(stat.n);
    const check_distances = robust and n > 1 and magnitude >= std.math.floatMax(f64) / n / (n - 1);
    if (!check_fences and !check_distances) return false;
    const pairs = try pairsFor(a, view.ds, ci, view.weight);
    if (check_fences) {
        const q1 = quantile(pairs, 25, def);
        const q3 = quantile(pairs, 75, def);
        const radius = 1.5 * (q3 - q1);
        if (std.math.isInf(q1 - radius) or std.math.isInf(q3 + radius)) return true;
    }
    return check_distances and std.math.isInf(pairDifferenceSum(pairs));
}

/// M9 reports each affected CLASS cell and variable on its first overflowing
/// observation. One BY note follows all warnings from the same BY group.
pub fn calculationFailure(cx: proc.ProcCtx, ds: *Dataset, acols: []const usize, ccols: []const usize, bcols: []const usize, wc: ?usize, vd: h.VarDef, def: u8, opt: *Options, outputs: []const Output, noprint: bool) !?CalculationFailure {
    if (ds.rows.items.len == 0) return null;
    const source = opt.source.?;
    var max_weight: f64 = 1;
    if (wc) |ci| for (source.rows.items) |row| {
        max_weight = @max(max_weight, h.toNum(row[ci]));
    };
    // Bound a squared range by four times the squared maximum magnitude.
    // Ordinary data cannot overflow and need no extra grouping or sorting.
    const count: f64 = @floatFromInt(ds.rows.items.len);
    // WDF can additionally overflow at the final division even when CSS is finite.
    const min_divisor: f64 = if (vd == .wdf and wc != null) h.minWdf else 1;
    const limit = 0.5 * @sqrt((std.math.floatMax(f64) / count) * min_divisor) / @sqrt(max_weight);
    const check_weight_squares = wc != null and max_weight > 0.5 * @sqrt(std.math.floatMax(f64) / count);
    const check_weight_ratio = wc != null and max_weight >= @sqrt(std.math.floatMax(f64) * h.minWeight) / count;
    possible: {
        // Grouped diagnostics follow variable-major CLASS order and share one
        // BY note. NOPRINT also diagnoses precision without any result table.
        if (bcols.len > 0 or ccols.len > 0 or (noprint and outputs.len == 0 and opt.outtable == null)) break :possible;
        if (check_weight_squares or check_weight_ratio) break :possible;
        for (source.rows.items) |row| for (acols) |ci| {
            if (@abs(h.toNum(row[ci])) >= limit) break :possible;
        };
        return null;
    }

    opt.precision_reported = true;
    const robust = try cx.arena.alloc(bool, acols.len);
    @memset(robust, wc == null and (opt.inference.robustscale or opt.outtable != null));
    if (wc == null) {
        for (outputs) |output| for (output.req.items) |request| {
            if (request.var_index < robust.len and robustScaleKeyword(request.key)) robust[request.var_index] = true;
        };
    }

    const Event = struct {
        observation: usize,
        variable: usize,

        fn before(_: void, lhs: @This(), rhs: @This()) bool {
            return if (lhs.observation == rhs.observation) lhs.variable < rhs.variable else lhs.observation < rhs.observation;
        }
    };
    const Precision = struct {
        rank: usize,
        small_mean: bool,

        fn before(_: void, left: @This(), right: @This()) bool {
            return left.rank < right.rank;
        }
    };
    var completed: usize = 0;
    for (try bySlices(cx.arena, ds.rows.items, bcols, opt.*)) |by| {
        var events: std.ArrayList(Event) = .empty;
        var precision: std.ArrayList(Precision) = .empty;
        var chunk = Dataset.init(cx.arena, ds.name);
        chunk.columns = ds.columns;
        try chunk.rows.appendSlice(cx.arena, by.rows);
        const groups = try analysisGroups(cx.arena, &chunk, ccols, wc, opt.*);
        var first_failure: ?usize = null;
        var input_failure: ?WeightFailure = null;
        for (groups, 0..) |class_group, gi| {
            var group = Dataset.init(cx.arena, ds.name);
            group.columns = ds.columns;
            try group.rows.appendSlice(cx.arena, class_group.rows);
            const view = try analysisView(cx.arena, &group, acols, wc, opt.*);
            const disabled = if (check_weight_squares) try cx.arena.alloc(?usize, acols.len) else null;
            for (acols, 0..) |ci, vi| {
                const stat = h.computeUnivMomentFlags(view.ds.rows.items, ci, view.weight, vd, if (opt.freqcol != null) opt.obscol else null);
                const rank = vi * groups.len + gi;
                if (stat.small_mean or stat.small_range) try precision.append(cx.arena, .{ .rank = rank, .small_mean = stat.small_mean });
                if (try summaryOverflows(cx.arena, view, ci, stat, def, robust[vi])) {
                    first_failure = @min(first_failure orelse rank, rank);
                }
                if (disabled) |starts| starts[vi] = stat.overflow_at;
                if (stat.overflow_at) |at| {
                    try events.append(cx.arena, .{ .observation = @intFromFloat(h.toNum(class_group.rows[at][opt.obscol.?])), .variable = vi });
                }
            }
            if (disabled) |starts| if (try weightFailureInCell(cx.arena, view, acols, starts, opt.obscol.?)) |failure| {
                if (input_failure == null or failure.observation < input_failure.?.observation) input_failure = failure;
            };
        }
        std.mem.sort(Event, events.items, {}, Event.before);
        for (events.items) |event| {
            if (input_failure) |failure| if (event.observation > failure.observation) break;
            try cx.diags.warn(0, "Overflow in statistic calculation for variable {s}. The affected statistics will be set to missing.", .{ds.columns.items[acols[event.variable]].name});
        }
        if (input_failure) |failure| return .{ .completed_rows = completed, .reason = if (failure.missing_only) .missing_weight else .weight_statistic, .warn_weight = failure.unnamed_warning };
        std.mem.sort(Precision, precision.items, {}, Precision.before);
        for (precision.items) |item| {
            if (first_failure) |stop| if (item.rank >= stop) break;
            try warnPrecision(cx, ds, acols[item.rank / groups.len], item.small_mean);
        }
        if (first_failure) |partial| return .{ .completed_rows = completed, .reason = .floating_point, .failing_rows = by.rows.len, .partial_cells = partial };
        if (events.items.len > 0 or precision.items.len > 0) try reportByNote(cx, ds, bcols, by.rep, opt.*);
        completed += by.rows.len;
    }
    return null;
}

pub const CalculationFailure = struct {
    completed_rows: usize,
    reason: enum { weight_statistic, missing_weight, floating_point },
    failing_rows: usize = 0,
    partial_cells: usize = 0,
    warn_weight: bool = true,
    outputs: std.ArrayList(OutputInfo) = .empty,

    const OutputInfo = struct { name: []const u8, variables: usize, observations: usize, preserved: bool };

    pub fn partialAt(self: CalculationFailure, offset: usize) ?usize {
        return if (self.reason == .floating_point and offset == self.completed_rows) self.partial_cells else null;
    }

    pub fn report(self: CalculationFailure, d: *diag.Diagnostics) !void {
        switch (self.reason) {
            .missing_weight => try d.report(.err, 0, "A WEIGHT*FREQ value is too large.", .{}),
            .weight_statistic => {
                if (self.warn_weight) try d.warn(0, "Overflow in statistic calculation for variable . The affected statistics will be set to missing.", .{});
                try d.report(.err, 0, "Overflow in statistic calculation.", .{});
            },
            .floating_point => {
                try d.report(.err, 0, "Floating Point Overflow.", .{});
                try d.report(.err, 0, "Termination due to Floating Point Exception", .{});
            },
        }
        for (self.outputs.items) |out| {
            try d.warn(0, "The data set {s} may be incomplete.  When this step was stopped there were {d} observations and {d} variables.", .{ out.name, out.observations, out.variables });
            if (out.preserved) try d.warn(0, "Data set {s} was not replaced because this step was stopped.", .{out.name});
        }
    }
};

const WeightFailure = struct { observation: usize, missing_only: bool, unnamed_warning: bool };

/// Evaluate squared weights in input order, separately for missing and valid
/// values. A disabled statistic no longer raises a second squared-weight error.
fn weightFailureInCell(a: Allocator, view: Analysis, acols: []const usize, disabled: []const ?usize, obscol: usize) !?WeightFailure {
    const totals = try a.alloc([2]f64, acols.len);
    @memset(totals, .{ 0, 0 });
    for (view.ds.rows.items, 0..) |row, at| {
        const w = h.toNum(row[view.weight.?]);
        if (!(w > 0)) continue;
        var failed = false;
        var missing_only = true;
        var unnamed = false;
        for (acols, totals, disabled) |ci, *sums, start| {
            const missing = std.math.isNan(h.toNum(row[ci]));
            if (!missing) {
                missing_only = false;
                unnamed = start == null or at < start.?;
                if (!unnamed) continue;
            }
            const sum = &sums[@intFromBool(missing)];
            sum.* += w * w;
            failed = failed or !std.math.isFinite(sum.*);
        }
        if (failed) return .{ .observation = @intFromFloat(h.toNum(row[obscol])), .missing_only = missing_only, .unnamed_warning = unnamed };
    }
    return null;
}

pub fn analysisGroups(a: Allocator, ds: *Dataset, ccols: []const usize, wc: ?usize, opt: Options) ![]h.MeansGroup {
    const groups = try h.collectGroups(a, ds, ccols);
    orderGroups(groups, ccols, opt);
    if (wc == null) return groups;
    var count: usize = 0;
    for (groups) |group| {
        if (!hasUsableWeight(group.rows, wc, opt)) continue;
        groups[count] = group;
        count += 1;
    }
    return groups[0..count];
}

pub fn hasUsableWeight(rows: []const []const Value, wc: ?usize, opt: Options) bool {
    const ci = wc orelse return true;
    for (rows) |row| {
        const raw = if (opt.source) |source| sourceRow(source, opt, @intFromFloat(h.toNum(row[opt.obscol.?]))) else row;
        if (!std.math.isNan(h.toNum(raw[ci]))) return true;
    }
    return false;
}

/// Select the upper median of distances from x[i] by merging two implicit sorted
/// sequences. No quadratic scratch space, including for the OUTTABLE path.
fn distanceMedian(x: []const h.XW, i: usize) f64 {
    const nl = i + 1;
    const nr = x.len - i - 1;
    const k = x.len / 2 + 1;
    var lo = k -| nr;
    var hi = @min(k, nl);
    while (lo <= hi) {
        const l = lo + (hi - lo) / 2;
        const r = k - l;
        const lp = if (l == 0) -std.math.inf(f64) else x[i].x - x[i + 1 - l].x;
        const ln = if (l == nl) std.math.inf(f64) else x[i].x - x[i - l].x;
        const rp = if (r == 0) -std.math.inf(f64) else x[i + r].x - x[i].x;
        const rn = if (r == nr) std.math.inf(f64) else x[i + r + 1].x - x[i].x;
        if (lp > rn) hi = l - 1 else if (rp > ln) lo = l + 1 else return @max(lp, rp);
    }
    unreachable;
}
/// Exact kth pair distance. Each sweep counts the implicit difference matrix
/// with two pointers, then tightens the bounds to actual observed distances.
fn pairDistance(x: []const h.XW, k: usize) f64 {
    var low: f64 = 0;
    var high = @min(x[x.len - 1].x - x[0].x, std.math.floatMax(f64));
    while (low < high) {
        const mid = low + (high - low) / 2;
        var count: usize = 0;
        var below: f64 = 0;
        var above = std.math.inf(f64);
        var j: usize = 0;
        for (x, 0..) |v, i| {
            j = @max(j, i + 1);
            while (j < x.len and x[j].x - v.x <= mid) j += 1;
            count += j - i - 1;
            if (j > i + 1) below = @max(below, x[j - 1].x - v.x);
            if (j < x.len) above = @min(above, x[j].x - v.x);
        }
        if (count == k) return below;
        if (count < k) low = above else high = below;
    }
    return low;
}
test "UNIVARIATE robust distance selection matches exhaustive order statistics" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for (2..35) |n| {
        const pairs = try a.alloc(h.XW, n);
        for (pairs, 0..) |*v, i| v.* = .{ .x = @floatFromInt((i * i + 7 * i) % 37), .w = 1 };
        std.mem.sort(h.XW, pairs, {}, struct {
            fn less(_: void, l: h.XW, r: h.XW) bool {
                return l.x < r.x;
            }
        }.less);
        var all: std.ArrayList(f64) = .empty;
        const distances = try a.alloc(f64, n);
        for (pairs, 0..) |p, i| {
            for (pairs, 0..) |q, j| {
                distances[j] = @abs(p.x - q.x);
                if (i < j) try all.append(a, distances[j]);
            }
            std.mem.sort(f64, distances, {}, std.sort.asc(f64));
            try std.testing.expectEqual(distances[n / 2], distanceMedian(pairs, i));
        }
        std.mem.sort(f64, all.items, {}, std.sort.asc(f64));
        const half = n / 2 + 1;
        const k = half * (half - 1) / 2;
        try std.testing.expectEqual(all.items[k - 1], pairDistance(pairs, k));
    }
    const extreme = [_]h.XW{ .{ .x = -1e308, .w = 1 }, .{ .x = 0, .w = 1 }, .{ .x = 1e308, .w = 1 } };
    try std.testing.expectEqual(@as(f64, 1e308), pairDistance(&extreme, 1));
}

test "UNIVARIATE percentile names distinguish omitted and explicit PCTLNDEC" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expectEqualStrings("p85_12", try pctName(a, "p", null, 85.1299, null));
    try std.testing.expectEqualStrings("p0_00", try pctName(a, "p", null, 0.0099, null));
    try std.testing.expectEqualStrings("p85_13", try pctName(a, "p", null, 85.125, 2));
    try std.testing.expectEqualStrings("p86", try pctName(a, "p", null, 85.9, 0));
    try std.testing.expectEqualStrings("p85_12345679", try pctName(a, "p", null, 85.123456789, 9));
}
test "UNIVARIATE zero weights do not poison geometric and harmonic means" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const lib = try testData(a);
    const ds = lib.find("d").?;
    for ([_]f64{ -1, 0, 1, 2 }, 0..) |x, j| {
        const row = try a.dupe(Value, ds.rows.items[j]);
        row[0] = .{ .num = x };
        row[2] = .{ .num = if (j < 2) 0 else 1 };
        ds.rows.items[j] = row;
    }
    try testRun(a, lib, "proc univariate data=d noprint;var x;weight w;output out=o geomean=g harmean=h pctlpts=50 pctlpre=p;run;");
    const o = lib.find("o").?;
    try std.testing.expectApproxEqAbs(@sqrt(@as(f64, 2)), testCell(o, 0, "g"), 1e-12);
    try std.testing.expectApproxEqAbs(@as(f64, 4.0 / 3.0), testCell(o, 0, "h"), 1e-12);
    try std.testing.expectEqualStrings("Selected Summary Statistics (Percentile Definition=Weighted)", o.label.?);
}
test "UNIVARIATE OUTPUT dataset options are local to each statement" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const lib = try testData(a);
    try testRun(a, lib, "proc univariate data=work.d noprint;var x;output out=a(keep=m) mean=m n=n;output out=b(keep=n) mean=m n=n;run;");
    try std.testing.expectEqualStrings("m", lib.find("a").?.columns.items[0].name);
    try std.testing.expectEqualStrings("n", lib.find("b").?.columns.items[0].name);
    try std.testing.expectEqual(@as(usize, 1), lib.find("b").?.columns.items.len);
}

test "UNIVARIATE percentile and statistic name collisions preserve first value" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const lib = try testData(a);
    try testRun(a, lib, "proc univariate data=d noprint pctldef=1;var x;output out=o mean=a sum=a pctlpts=50.001 50.009 pctlpre=p;run;");
    const o = lib.find("o").?;
    try std.testing.expectEqual(@as(usize, 2), o.columns.items.len);
    try std.testing.expectEqual(@as(f64, 15), testCell(o, 0, "a"));
    try std.testing.expectApproxEqAbs(@as(f64, 10.0004), testCell(o, 0, "p50_00"), 1e-10);
}

/// Select the first weight-eligible original value within this BY group and
/// preceding CLASS levels. FREQ and EXCLNPWGT exclusions already apply to ds;
/// missing weights must not supply a representative, even without EXCLNPWGT.
pub fn classRepresentative(opt: Options, cols: []const usize, ci: usize, rep: []const Value) Value {
    const j = std.mem.indexOfScalar(usize, cols, ci).?;
    return opt.classLevel(rep, j).raw;
}
/// CLASS grouping uses formatted keys, but an explicitly selected CLASS
/// variable is analyzed using its original numeric values, after ROUND.
pub const Analysis = struct { ds: *Dataset, weight: ?usize };
/// Rounding changes analysis values only. Grouping keys and original weights
/// remain intact even when one variable participates in multiple roles.
pub fn analysisView(a: Allocator, ds: *Dataset, cols: []const usize, wc: ?usize, opt: Options) !Analysis {
    const source = opt.source orelse ds;
    var transform = false;
    for (cols) |ci| {
        if (ds.columns.items[ci].type != .num and source.columns.items[ci].type == .num) transform = true;
        if (ci < opt.round_units.len and opt.round_units[ci] > 0) transform = true;
    }
    if (wc) |ci| if (ds.columns.items[ci].type != .num) {
        transform = true;
    };
    if (!transform) return .{ .ds = ds, .weight = wc };
    const view = try a.create(Dataset);
    view.* = Dataset.init(a, ds.name);
    try view.columns.appendSlice(a, ds.columns.items);
    for (cols) |ci| view.columns.items[ci] = source.columns.items[ci];
    const weight: ?usize = if (wc) |ci| try view.addColumnLike("__UNIV_ANALYSIS_WEIGHT__", source.columns.items[ci]) else null;
    for (ds.rows.items) |row| {
        const values = try a.alloc(Value, view.columns.items.len);
        @memcpy(values[0..row.len], row);
        const raw = sourceRow(source, opt, @intFromFloat(h.toNum(row[opt.obscol.?])));
        if (wc) |ci| values[weight.?] = raw[ci];
        for (cols) |ci| {
            if (ds.columns.items[ci].type != .num) values[ci] = raw[ci];
            if (ci < opt.round_units.len and opt.round_units[ci] > 0 and std.math.isFinite(h.toNum(values[ci]))) {
                const unit = opt.round_units[ci];
                values[ci] = .{ .num = roundEven(h.toNum(values[ci]) / unit) * unit };
            }
        }
        try view.rows.append(a, values);
    }
    return .{ .ds = view, .weight = weight };
}

// SAS 9.4 Table 4.36: pooled/BY NOBS includes weight-excluded rows;
// FREQ expands this count. CLASS instead counts retained analysis rows.
// Oracle: matrix.sas under /tmp/opensas-review-fixes/BUG-univnobsexcl.
fn outputNobs(rows: []const []const Value, bcols: []const usize, opt: Options) usize {
    const source = opt.nobs_source orelse return rows.len;
    if (bcols.len == 0) return source.rows.items.len;
    if (rows.len == 0) return 0;
    var count: usize = 0;
    for (source.rows.items) |row| {
        if (bySegment(opt, row) == bySegment(opt, rows[0])) count += 1;
    }
    return count;
}

fn bySegment(opt: Options, row: []const Value) usize {
    const obs: usize = @intFromFloat(h.toNum(row[opt.obscol.?]));
    var lo: usize = 0;
    var hi = opt.by_starts.items.len;
    while (lo < hi) {
        const mid = lo + (hi - lo) / 2;
        if (opt.by_starts.items[mid] <= obs) lo = mid + 1 else hi = mid;
    }
    return lo;
}
pub fn bySlices(a: Allocator, rows: []const []const Value, cols: []const usize, opt: Options) ![]proc.BySlice {
    if (cols.len == 0 or opt.by_starts.items.len == 0) return h.bySlices(a, rows, cols);
    var slices: std.ArrayList(proc.BySlice) = .empty;
    var start: usize = 0;
    while (start < rows.len) {
        const segment = bySegment(opt, rows[start]);
        var stop = start + 1;
        while (stop < rows.len and bySegment(opt, rows[stop]) == segment) stop += 1;
        try slices.append(a, .{ .rep = firstByRow(opt, rows[start], cols), .rows = rows[start..stop] });
        start = stop;
    }
    return slices.toOwnedSlice(a);
}

test "UNIVARIATE FREQ exclusion preserves original NOTSORTED BY boundaries" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_]f64{ 0, -1, nan, 0.9, -0.5 }) |excluded| {
        const lib = try testData(a);
        const ds = lib.find("d").?;
        ds.rows.clearRetainingCapacity();
        try ds.appendRow(&.{ .{ .num = 10 }, .{ .num = 100 }, .{ .num = 1 }, .{ .num = 1 }, .{ .num = 1 } });
        try ds.appendRow(&.{ .{ .num = 90 }, .{ .num = 900 }, .{ .num = 1 }, .{ .num = excluded }, .{ .num = 2 } });
        try ds.appendRow(&.{ .{ .num = 30 }, .{ .num = 300 }, .{ .num = 1 }, .{ .num = 1 }, .{ .num = 1 } });
        try testRun(a, lib, "proc univariate data=d noprint idout;by g notsorted;var x;id y;freq f;output out=o n=n mean=m;run;");
        const o = lib.find("o").?;
        try std.testing.expectEqual(@as(usize, 2), o.rows.items.len);
        try std.testing.expectEqual(@as(f64, 1), testCell(o, 0, "n"));
        try std.testing.expectEqual(@as(f64, 10), testCell(o, 0, "m"));
        try std.testing.expectEqual(@as(f64, 30), testCell(o, 1, "m"));
        try std.testing.expectEqual(@as(f64, 300), testCell(o, 1, "y"));
        var d = diag.Diagnostics.init(a);
        var out: std.ArrayList(u8) = .empty;
        const tokens = try @import("../lexer.zig").tokenize(a, "proc univariate data=d noprint;by g;var x;freq f;output out=bad n=n;run;", &d);
        try std.testing.expectError(error.ParseError, proc.runUnivariate(.{ .arena = a, .lib = lib, .diags = &d }, &out, tokens));
        try std.testing.expect(d.hasErrors());
    }
}
test "UNIVARIATE ID prefixes are excluded from default analysis" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const lib = try testData(a);
    const ds = lib.find("d").?;
    ds.columns.items[0].name = "id1";
    ds.columns.items[1].name = "id2";
    ds.columns.items[4].name = "x";
    try testRun(a, lib, "proc univariate data=d noprint outtable=t;id id:;freq f;weight w;run;");
    const table = lib.find("t").?;
    try std.testing.expectEqual(@as(usize, 1), table.rows.items.len);
    try std.testing.expectEqualStrings("x", table.rows.items[0][table.indexOf("_VAR_").?].str);
}

test "UNIVARIATE ID accepts numbered ranges and CLASS requires individual names" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const lib = try testData(a);
    const ds = lib.find("d").?;
    for (ds.columns.items, [_][]const u8{ "id1", "id3", "id2", "f", "x" }) |*col, name| col.name = name;
    try testRun(a, lib, "proc univariate data=d noprint outtable=t;id id1-id3;freq f;run;");
    const t = lib.find("t").?;
    try std.testing.expectEqual(@as(usize, 1), t.rows.items.len);
    try std.testing.expectEqualStrings("x", t.rows.items[0][t.indexOf("_VAR_").?].str);
    try std.testing.expectError(error.ParseError, testRun(a, lib, "proc univariate data=d;class id1-id3;var x;run;"));
}

test "UNIVARIATE ROUND leaves grouping keys and analysis weights unchanged" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const lib = try testData(a);
    const ds = lib.find("d").?;
    ds.rows.clearRetainingCapacity();
    for ([_]f64{ 1.1, 1.2 }) |x| try ds.appendRow(&.{ .{ .num = x }, .{ .num = 10 }, .{ .num = 1 }, .{ .num = 1 }, .{ .num = 1 } });
    try testRun(a, lib, "proc univariate data=d noprint round=1;class x;var x;output out=c n=n mean=m;run;");
    const c = lib.find("c").?;
    try std.testing.expectEqual(@as(usize, 2), c.rows.items.len);
    try std.testing.expectEqual(@as(f64, 1.1), testCell(c, 0, "x"));
    try std.testing.expectEqual(@as(f64, 1), testCell(c, 0, "m"));
    try testRun(a, lib, "proc univariate data=d noprint round=1;by x;var x;output out=b n=n mean=m;run;");
    const b = lib.find("b").?;
    try std.testing.expectEqual(@as(usize, 2), b.rows.items.len);
    try std.testing.expectEqual(@as(f64, 1.2), testCell(b, 1, "x"));
    try testRun(a, lib, "proc univariate data=d noprint round=1;weight x;var x;output out=w mean=m sumwgt=sw;run;");
    const w = lib.find("w").?;
    try std.testing.expectEqual(@as(f64, 1), testCell(w, 0, "m"));
    try std.testing.expectApproxEqAbs(@as(f64, 2.3), testCell(w, 0, "sw"), 1e-12);
}

test "UNIVARIATE OUTTABLE distinguishes empty input and optional fixed-width labels" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const lib = try testData(a);
    const ds = lib.find("d").?;
    ds.columns.items[0].label = "A deliberately long synthetic label containing more than forty characters";
    try testRun(a, lib, "proc univariate data=d noprint outtable=labeled;var x y;weight w;run;");
    const labeled = lib.find("labeled").?;
    const li = labeled.indexOf("_LABEL_").?;
    try std.testing.expectEqual(@as(usize, 48), labeled.columns.items.len);
    try std.testing.expectEqual(@as(?usize, 40), labeled.columns.items[li].len);
    try std.testing.expectEqualStrings(ds.columns.items[0].label.?[0..40], labeled.rows.items[0][li].str);
    ds.rows.clearRetainingCapacity();
    try testRun(a, lib, "proc univariate data=d noprint outtable=empty;var x;run;");
    const empty = lib.find("empty").?;
    try std.testing.expectEqual(@as(usize, 0), empty.columns.items.len);
    try std.testing.expect(empty.label == null);
    try ds.appendRow(&.{ .{ .num = 1 }, .{ .num = 2 }, .{ .num = nan }, .{ .num = 1 }, .{ .num = 1 } });
    try testRun(a, lib, "proc univariate data=d noprint outtable=excluded;var x;weight w;run;");
    const excluded = lib.find("excluded").?;
    try std.testing.expectEqual(@as(usize, 0), excluded.rows.items.len);
    try std.testing.expectEqualStrings("Summary Statistics", excluded.label.?);
    try std.testing.expectEqual(@as(usize, 48), excluded.columns.items.len);
}

test "UNIVARIATE OUTTABLE honors the SAS default Qn sample-size limit" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const pairs = try a.alloc(h.XW, 65527);
    for (pairs, 0..) |*p, i| p.* = .{ .x = @floatFromInt(i + 1), .w = 1 };
    var z: Summary = .{ .s = h.computeStatsV(&.{}, 0, null, .df), .pairs = pairs, .nmiss = 0, .nobs = pairs.len };
    try robustStats(a, &z, false, false);
    try std.testing.expect(std.math.isNan(z.qn));
    try std.testing.expect(std.math.isNan(z.std_qn));
    try std.testing.expectApproxEqAbs(@as(f64, 19537.1732), z.sn, 1e-8);
    try std.testing.expectApproxEqAbs(@as(f64, 19537.441543), z.std_sn, 1e-6);
}

test "UNIVARIATE Sn at the million-observation cutoff and with FORCESN" {
    const a = std.testing.allocator;
    const pairs = try a.alloc(h.XW, 1_000_001);
    defer a.free(pairs);
    // Three nearly equal groups at 0, 1 and 2 have median distance 1 from
    // every observation. Sn is therefore 1.1926 (SAS, printed pp. 301, 420).
    for (pairs, 0..) |*p, i| p.* = .{ .x = @floatFromInt(i / 333_334), .w = 1 };
    for ([_]usize{ 1_000_000, 1_000_001, 1_000_001 }, [_]bool{ false, false, true }) |n, force| {
        var arena = std.heap.ArenaAllocator.init(a);
        defer arena.deinit();
        var z: Summary = .{ .s = h.computeStatsV(&.{}, 0, null, .df), .pairs = pairs[0..n], .nmiss = 0, .nobs = n };
        try robustStats(arena.allocator(), &z, false, force);
        try std.testing.expect(std.math.isNan(z.qn));
        if (n == 1_000_000 or force) {
            try std.testing.expectEqual(@as(f64, 1.1926), z.sn);
            const sigma: f64 = if (n == 1_000_000) 1.1926 else 1.1926 * 1_000_001.0 / 1_000_000.1;
            try std.testing.expectApproxEqAbs(sigma, z.std_sn, 1e-12);
        } else {
            try std.testing.expect(std.math.isNan(z.sn));
            try std.testing.expect(std.math.isNan(z.std_sn));
        }
    }
}

test "BUG-univnobsexcl pooled NOBS preserves excluded observations without changing N" {
    // SAS 9.4 Table 4.36 p.460; repro.sas and freqones.sas in
    // /tmp/opensas-review-fixes/BUG-univnobsexcl both give 2,1,7,2.5.
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const lib = try testData(a);
    const ds = lib.find("d").?;
    ds.rows.clearRetainingCapacity();
    for ([_][2]f64{ .{ 1, 1 }, .{ 2, nan }, .{ nan, nan }, .{ nan, 1 }, .{ 4, 1 }, .{ 5, 0 }, .{ 6, -1 } }) |r| {
        try ds.appendRow(&.{ .{ .num = r[0] }, .{ .num = 0 }, .{ .num = r[1] }, .{ .num = 1 }, .{ .num = 1 } });
    }
    for ([_][]const u8{ "", "freq f;" }) |freq| {
        try testRun(a, lib, try std.fmt.allocPrint(a, "proc univariate data=d noprint exclnpwgt outtable=t; var x y; weight w; {s} output out=o n=n ny nmiss=nm nobs=no noy mean=m; run;", .{freq}));
        const o = lib.find("o").?;
        try std.testing.expectEqual(@as(usize, 1), o.rows.items.len);
        try std.testing.expectEqual(@as(f64, 2), testCell(o, 0, "n"));
        try std.testing.expectEqual(@as(f64, 3), testCell(o, 0, "ny"));
        try std.testing.expectEqual(@as(f64, 1), testCell(o, 0, "nm"));
        try std.testing.expectEqual(@as(f64, 7), testCell(o, 0, "no"));
        try std.testing.expectEqual(@as(f64, 7), testCell(o, 0, "noy"));
        try std.testing.expectEqual(@as(f64, 2.5), testCell(o, 0, "m"));
        // OUTTABLE _NOBS_ is N, not OUTPUT NOBS.
        try std.testing.expectEqual(@as(f64, 2), testCell(lib.find("t").?, 0, "_NOBS_"));
    }
}

test "BUG-univnobsexcl BY segments FREQ and CLASS follow SAS counting boundaries" {
    // Oracle matrix.sas: CLASS (N,NMISS,NOBS)=(5,1,6),(1,0,1);
    // BY NOBS=11,2; pooled=14; FREQ pooled=24; FREQ BY=20,3.
    // boundary.sas: FREQ CLASS=(3,2,5),(1,0,1). Fully excluded
    // CLASS/BY groups produce no row; repeated NOTSORTED keys stay separate.
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const lib = try testData(a);
    const ds = lib.find("d").?;
    ds.rows.clearRetainingCapacity();
    // b,c,x,w,f from the oracle; testData stores x,c,w,f,b.
    for ([_][5]f64{
        .{ 1, 1, 1, 1, 2.9 }, .{ 1, 1, 2, nan, 3 },  .{ 1, 1, nan, 1, 2 },
        .{ 1, 1, 4, 1, 1 },   .{ 1, 1, 5, 0, 4 },    .{ 1, 1, 6, -1, 5 },
        .{ 1, 1, 7, 1, 0 },   .{ 1, 1, 8, 1, nan },  .{ 1, 1, 9, 1, -1 },
        .{ 1, 2, 10, 0, 2 },  .{ 1, 2, 11, nan, 1 }, .{ 2, 1, 12, -1, 1 },
        .{ 1, 1, 20, 1, 1 },  .{ 1, 1, 30, 0, 2 },
    }) |r| {
        try ds.appendRow(&.{ .{ .num = r[2] }, .{ .num = r[1] }, .{ .num = r[3] }, .{ .num = r[4] }, .{ .num = r[0] } });
    }
    const Case = struct { syntax: []const u8, nobs: []const f64, n: []const f64, nm: []const f64 };
    for ([_]Case{
        .{ .syntax = "by g notsorted; class y;", .nobs = &.{ 6, 1 }, .n = &.{ 5, 1 }, .nm = &.{ 1, 0 } },
        .{ .syntax = "by g notsorted;", .nobs = &.{ 11, 2 }, .n = &.{ 5, 1 }, .nm = &.{ 1, 0 } },
        .{ .syntax = "", .nobs = &.{14}, .n = &.{6}, .nm = &.{1} },
        .{ .syntax = "freq f;", .nobs = &.{24}, .n = &.{4}, .nm = &.{2} },
        .{ .syntax = "by g notsorted; freq f;", .nobs = &.{ 20, 3 }, .n = &.{ 3, 1 }, .nm = &.{ 2, 0 } },
        .{ .syntax = "by g notsorted; class y; freq f;", .nobs = &.{ 5, 1 }, .n = &.{ 3, 1 }, .nm = &.{ 2, 0 } },
    }) |case| {
        try testRun(a, lib, try std.fmt.allocPrint(a, "proc univariate data=d noprint exclnpwgt; {s} var x; weight w; output out=o n=n nmiss=nm nobs=no; run;", .{case.syntax}));
        const o = lib.find("o").?;
        try std.testing.expectEqual(case.nobs.len, o.rows.items.len);
        for (case.nobs, case.n, case.nm, 0..) |no, n, nm, j| {
            try std.testing.expectEqual(no, testCell(o, j, "no"));
            try std.testing.expectEqual(n, testCell(o, j, "n"));
            try std.testing.expectEqual(nm, testCell(o, j, "nm"));
        }
    }
}

test "BUG-univnobsexcl preserves eligible formatted CLASS identity and filtered input counts" {
    // identity.sas oracle: formatted c=1.2 N=NOBS=1; MISSING adds c=.
    // with N=NOBS=1; WHERE x<40 gives N=1 NOBS=3; no WEIGHT gives 5,5.
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const lib = try testData(a);
    const ds = lib.find("d").?;
    ds.rows.clearRetainingCapacity();
    for ([_][3]f64{ .{ 10, 1.1, 0 }, .{ 20, 1.2, 1 }, .{ 30, 1.3, nan }, .{ 40, nan, 1 }, .{ 50, 2.1, -1 } }) |r| {
        try ds.appendRow(&.{ .{ .num = r[0] }, .{ .num = r[1] }, .{ .num = r[2] }, .{ .num = 1 }, .{ .num = 1 } });
    }
    for ([_][]const u8{ "", "(missing)" }, 1..) |option_text, count| {
        try testRun(a, lib, try std.fmt.allocPrint(a, "proc univariate data=d noprint exclnpwgt; class y{s}; format y 1.; var x; weight w; output out=o n=n nobs=no;run;", .{option_text}));
        const o = lib.find("o").?;
        try std.testing.expectEqual(count, o.rows.items.len);
        try std.testing.expectEqual(@as(f64, 1.2), testCell(o, count - 1, "y"));
        for (0..count) |j| {
            try std.testing.expectEqual(@as(f64, 1), testCell(o, j, "n"));
            try std.testing.expectEqual(@as(f64, 1), testCell(o, j, "no"));
        }
        if (count == 2) try std.testing.expect(std.math.isNan(testCell(o, 0, "y")));
    }
    try testRun(a, lib, "proc univariate data=d noprint exclnpwgt; where x<40; var x; weight w; output out=o n=n nobs=no;run;");
    try std.testing.expectEqual(@as(f64, 1), testCell(lib.find("o").?, 0, "n"));
    try std.testing.expectEqual(@as(f64, 3), testCell(lib.find("o").?, 0, "no"));
    try testRun(a, lib, "proc univariate data=d noprint exclnpwgt; var x; output out=o n=n nobs=no;run;");
    try std.testing.expectEqual(@as(f64, 5), testCell(lib.find("o").?, 0, "n"));
    try std.testing.expectEqual(@as(f64, 5), testCell(lib.find("o").?, 0, "no"));
}

test "BUG-univnmissweight OUTPUT and OUTTABLE exclude missing weights from NMISS only" {
    // SAS 9.4 Statistical Procedures pp.398,408. Oracle repro.sas under
    // /tmp/opensas-review-fixes/BUG-univnmissweight: N=2 NMISS=1 NOBS=5 M=2.5.
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const lib = try testData(a);
    const ds = lib.find("d").?;
    ds.rows.clearRetainingCapacity();
    for ([_][2]f64{ .{ 1, 1 }, .{ 2, nan }, .{ nan, nan }, .{ nan, 1 }, .{ 4, 1 } }) |r| {
        try ds.appendRow(&.{ .{ .num = r[0] }, .{ .num = 10 }, .{ .num = r[1] }, .{ .num = 1 }, .{ .num = 1 } });
    }
    for ([_][]const u8{ "weight w;", "" }, [_]f64{ 2, 3 }, [_]f64{ 1, 2 }) |weight, n, nm| {
        try testRun(a, lib, try std.fmt.allocPrint(a, "proc univariate data=d noprint outtable=t; var x y; {s} output out=o n=n nmiss=nm nmy nobs=no mean=m;run;", .{weight}));
        const o = lib.find("o").?;
        const t = lib.find("t").?;
        try std.testing.expectEqual(@as(usize, 1), o.rows.items.len);
        try std.testing.expectEqual(@as(usize, 2), t.rows.items.len);
        try std.testing.expectEqual(n, testCell(o, 0, "n"));
        try std.testing.expectEqual(nm, testCell(o, 0, "nm"));
        try std.testing.expectEqual(@as(f64, 0), testCell(o, 0, "nmy"));
        try std.testing.expectEqual(@as(f64, 5), testCell(o, 0, "no"));
        try std.testing.expectApproxEqAbs(if (weight.len > 0) @as(f64, 2.5) else 7.0 / 3.0, testCell(o, 0, "m"), 1e-12);
        try std.testing.expectEqual(n, testCell(t, 0, "_NOBS_"));
        try std.testing.expectEqual(nm, testCell(t, 0, "_NMISS_"));
        try std.testing.expectEqual(@as(f64, 0), testCell(t, 1, "_NMISS_"));
    }
}

test "BUG-univnmissweight NMISS respects FREQ EXCLNPWGT and BY CLASS groups" {
    // Oracle matrix.sas/.txt/.log in /tmp/opensas-review-fixes/BUG-univnmissweight:
    // Rechecked for BUG-univclassnobsweight under
    // /tmp/opensas-review-r2-fixes/BUG-univclassnobsweight/matrix.{sas,txt,log}.
    // 24 cases, no SAS errors/warnings. Each OUTPUT NMISS equals OUTTABLE _NMISS_.
    // Missing x occurs with missing, positive, zero and negative w; the present
    // x with missing w distinguishes counting missing cells from rows.len - N.
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const lib = try testData(a);
    const ds = lib.find("d").?;
    ds.rows.clearRetainingCapacity();
    for ([_][5]f64{
        .{ 1, 1, 1, 2.9, 1 },   .{ 2, 1, nan, 3, 1 },   .{ nan, 1, nan, 4, 1 },
        .{ nan, 1, 1, 2.8, 1 }, .{ 4, 1, 1, 1, 1 },     .{ nan, 2, 0, 3, 2 },
        .{ nan, 2, -1, 2, 2 },  .{ 5, 2, 0, 1, 2 },     .{ 6, 2, -1, 1, 2 },
        .{ nan, 2, 1, 0.9, 2 }, .{ nan, 2, 1, nan, 2 }, .{ nan, 2, 1, -1, 2 },
        .{ 7, 2, 1, 1, 2 },
    }) |r| {
        var row: [5]Value = undefined;
        for (r, 0..) |v, j| row[j] = .{ .num = v };
        try ds.appendRow(&row);
    }
    const Case = struct { syntax: []const u8, excl: bool = false, n: [2]f64, nm: [2]f64, no: [2]f64, class_no: [2]f64 };
    for ([_]Case{
        .{ .syntax = "", .n = .{ 3, 3 }, .nm = .{ 2, 5 }, .no = .{ 5, 8 }, .class_no = .{ 5, 8 } },
        .{ .syntax = "weight w;", .n = .{ 2, 3 }, .nm = .{ 1, 5 }, .no = .{ 5, 8 }, .class_no = .{ 3, 8 } },
        .{ .syntax = "weight w;", .excl = true, .n = .{ 2, 1 }, .nm = .{ 1, 3 }, .no = .{ 5, 8 }, .class_no = .{ 3, 4 } },
        .{ .syntax = "freq f; weight w;", .n = .{ 3, 3 }, .nm = .{ 2, 5 }, .no = .{ 12, 8 }, .class_no = .{ 5, 8 } },
        .{ .syntax = "freq f; weight w;", .excl = true, .n = .{ 3, 1 }, .nm = .{ 2, 0 }, .no = .{ 12, 8 }, .class_no = .{ 5, 1 } },
        .{ .syntax = "freq f;", .n = .{ 6, 3 }, .nm = .{ 6, 5 }, .no = .{ 12, 8 }, .class_no = .{ 12, 8 } },
    }) |case| {
        for ([_][]const u8{ "", "by g;", "class y;", "by g; class y;" }, 0..) |group, gi| {
            try testRun(a, lib, try std.fmt.allocPrint(a, "proc univariate data=d noprint {s} outtable=t; {s} {s} var x; output out=o n=n nmiss=nm nobs=no;run;", .{ if (case.excl) "exclnpwgt" else "", case.syntax, group }));
            const o = lib.find("o").?;
            const t = lib.find("t").?;
            const count: usize = if (gi == 0) 1 else 2;
            try std.testing.expectEqual(count, o.rows.items.len);
            try std.testing.expectEqual(count, t.rows.items.len);
            for (0..count) |j| {
                const n = if (gi == 0) case.n[0] + case.n[1] else case.n[j];
                const nm = if (gi == 0) case.nm[0] + case.nm[1] else case.nm[j];
                try std.testing.expectEqual(n, testCell(o, j, "n"));
                try std.testing.expectEqual(nm, testCell(o, j, "nm"));
                try std.testing.expectEqual(n, testCell(t, j, "_NOBS_"));
                try std.testing.expectEqual(nm, testCell(t, j, "_NMISS_"));
                // BUG-univclassnobsweight: CLASS excludes missing weights even
                // without EXCLNPWGT; pooled/BY preserve pre-exclusion totals.
                const no = if (gi == 0) case.no[0] + case.no[1] else if (gi == 1) case.no[j] else case.class_no[j];
                try std.testing.expectEqual(no, testCell(o, j, "no"));
            }
        }
    }
}

test "BUG-univclassrepweight eligible raw keys preserve crossed CLASS BY FREQ and IDOUT" {
    // SAS oracle: /tmp/opensas-review-r2-fixes/BUG-univclassrepweight/matrix.{sas,txt,log}.
    // Explicit raw keys and counts from OUTPUT and OUTTABLE, in SAS row order.
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const lib = try testData(a);
    const ds = try a.create(Dataset);
    ds.* = Dataset.init(a, "d");
    for ([_][]const u8{ "b", "c", "d", "x", "w", "f", "id" }) |name| _ = try ds.addColumn(name, .num);
    for ([_][7]f64{
        .{ 1, 1.1, 2.1, 10, nan, 1, 101 },
        .{ 1, 1.2, 3.1, 20, 0, 2, 102 },
        .{ 1, 1.3, 2.2, 30, -1, 1, 103 },
        .{ 1, 1.4, 3.2, 40, 1, 0, 104 },
        .{ 1, 1.5, 2.3, nan, 1, 2, 105 },
        .{ 1, 1.6, 3.3, 60, 2, 1, 106 },
        .{ 2, 1.7, 2.4, 70, nan, 1, 107 },
        .{ 2, 1.8, 2.5, 80, 1, 1, 108 },
    }) |r| {
        var row: [7]Value = undefined;
        for (r, 0..) |v, j| row[j] = .{ .num = v };
        try ds.appendRow(&row);
    }
    try lib.put("d", ds);
    const Case = struct { syntax: []const u8, excl: bool, by: bool, cross: bool, rows: []const [8]f64 };
    for ([_]Case{
        .{ .syntax = "weight w;", .excl = false, .by = false, .cross = false, .rows = &.{
            .{ 0, 1.2, 0, 101, 3, 0, 3, 40 },
            .{ 0, 1.5, 0, 101, 2, 1, 3, 66.666666667 },
        } },
        .{ .syntax = "weight w;", .excl = true, .by = false, .cross = false, .rows = &.{
            .{ 0, 1.4, 0, 101, 1, 0, 1, 40 },
            .{ 0, 1.5, 0, 101, 2, 1, 3, 66.666666667 },
        } },
        .{ .syntax = "weight w;freq f;", .excl = false, .by = false, .cross = false, .rows = &.{
            .{ 0, 1.2, 0, 101, 3, 0, 3, nan },
            .{ 0, 1.5, 0, 101, 2, 2, 4, 66.666666667 },
        } },
        .{ .syntax = "weight w;freq f;", .excl = true, .by = false, .cross = false, .rows = &.{
            .{ 0, 1.5, 0, 101, 2, 2, 4, 66.666666667 },
        } },
        .{ .syntax = "weight w;", .excl = false, .by = true, .cross = false, .rows = &.{
            .{ 1, 1.2, 0, 101, 3, 0, 3, 40 },
            .{ 1, 1.5, 0, 101, 1, 1, 2, 60 },
            .{ 2, 1.8, 0, 107, 1, 0, 1, 80 },
        } },
        .{ .syntax = "weight w;freq f;", .excl = false, .by = true, .cross = true, .rows = &.{
            .{ 1, 1.2, 2.2, 101, 1, 0, 1, nan },
            .{ 1, 1.2, 3.1, 101, 2, 0, 2, nan },
            .{ 1, 1.5, 2.3, 101, 0, 2, 2, nan },
            .{ 1, 1.5, 3.3, 101, 1, 0, 1, 60 },
            .{ 2, 1.8, 2.5, 107, 1, 0, 1, 80 },
        } },
        .{ .syntax = "weight w;freq f;", .excl = true, .by = true, .cross = true, .rows = &.{
            .{ 1, 1.5, 2.3, 101, 0, 2, 2, nan },
            .{ 1, 1.5, 3.3, 101, 1, 0, 1, 60 },
            .{ 2, 1.8, 2.5, 107, 1, 0, 1, 80 },
        } },
        .{ .syntax = "freq f;", .excl = false, .by = true, .cross = true, .rows = &.{
            .{ 1, 1.1, 2.1, 101, 2, 0, 2, 20 },
            .{ 1, 1.1, 3.1, 101, 2, 0, 2, 20 },
            .{ 1, 1.5, 2.3, 101, 0, 2, 2, nan },
            .{ 1, 1.5, 3.3, 101, 1, 0, 1, 60 },
            .{ 2, 1.7, 2.4, 107, 1, 0, 1, 70 },
            .{ 2, 1.7, 2.5, 107, 1, 0, 1, 80 },
        } },
    }) |case| {
        try testRun(a, lib, try std.fmt.allocPrint(a, "proc univariate data=d noprint idout {s} outtable=t; {s} {s} class c {s}; format c d 1.; var x; id id; output out=o n=n nmiss=nm nobs=no mean=m;run;", .{ if (case.excl) "exclnpwgt" else "", case.syntax, if (case.by) "by b;" else "", if (case.cross) "d" else "" }));
        const o = lib.find("o").?;
        const t = lib.find("t").?;
        try std.testing.expectEqual(case.rows.len, o.rows.items.len);
        try std.testing.expectEqual(case.rows.len, t.rows.items.len);
        for (case.rows, 0..) |r, i| {
            for ([_]*Dataset{ o, t }) |out| {
                if (case.by) try std.testing.expectEqual(r[0], testCell(out, i, "b"));
                try std.testing.expectEqual(r[1], testCell(out, i, "c"));
                if (case.cross) try std.testing.expectEqual(r[2], testCell(out, i, "d"));
            }
            try std.testing.expectEqual(r[3], testCell(o, i, "id"));
            try std.testing.expectEqual(r[4], testCell(o, i, "n"));
            try std.testing.expectEqual(r[5], testCell(o, i, "nm"));
            try std.testing.expectEqual(r[6], testCell(o, i, "no"));
            try std.testing.expectEqual(r[4], testCell(t, i, "_NOBS_"));
            try std.testing.expectEqual(r[5], testCell(t, i, "_NMISS_"));
            for ([_]f64{ testCell(o, i, "m"), testCell(t, i, "_MEAN_") }) |mean| {
                if (std.math.isNan(r[7])) try std.testing.expect(std.math.isNan(mean)) else try std.testing.expectApproxEqAbs(r[7], mean, 1e-8);
            }
        }
    }
}

test "BUG-univclassrepweight raw-key ordering and ROUND preserve original weights" {
    // SAS oracle: /tmp/opensas-review-r2-fixes/BUG-univclassrepweight/roles.{sas,txt,log}.
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const lib = try testData(a);
    const ds = lib.find("d").?;
    ds.rows.clearRetainingCapacity();
    for ([_][3]f64{ .{ nan, 5, nan }, .{ 1, 10, nan }, .{ 2, 20, 1 }, .{ 3, 30, 1 } }) |r|
        try ds.appendRow(&.{ .{ .num = r[1] }, .{ .num = r[0] }, .{ .num = r[2] }, .{ .num = 1 }, .{ .num = 1 } });
    var diags = diag.Diagnostics.init(a);
    const toks = try @import("../lexer.zig").tokenize(a, "proc format; value band 1='A' 2='B' 3='A';run;", &diags);
    const formats = @import("../format.zig");
    formats.clearUserFormats();
    defer formats.clearUserFormats();
    try proc.runFormat(.{ .arena = a, .lib = lib, .diags = &diags }, toks);
    try std.testing.expect(!diags.hasErrors());
    for ([_]bool{ false, true }) |roles| {
        try testRun(a, lib, try std.fmt.allocPrint(a, "proc univariate data=d noprint {s} outtable=t; class y; format y band.; var {s}; weight {s}; output out=o n=n nobs=no mean=m;run;", .{ if (roles) "round=10" else "", if (roles) "y" else "x", if (roles) "y" else "w" }));
        const o = lib.find("o").?;
        const t = lib.find("t").?;
        try std.testing.expectEqual(@as(usize, 2), o.rows.items.len);
        try std.testing.expectEqual(@as(usize, 2), t.rows.items.len);
        for (0..2) |i| {
            const key: f64 = if (roles) (if (i == 0) 1 else 2) else (if (i == 0) 2 else 3);
            const n: f64 = if (roles and i == 0) 2 else 1;
            const mean: f64 = if (roles) 0 else (if (i == 0) 20 else 30);
            try std.testing.expectEqual(key, testCell(o, i, "y"));
            try std.testing.expectEqual(key, testCell(t, i, "y"));
            try std.testing.expectEqual(n, testCell(o, i, "n"));
            try std.testing.expectEqual(n, testCell(o, i, "no"));
            try std.testing.expectEqual(n, testCell(t, i, "_NOBS_"));
            try std.testing.expectEqual(mean, testCell(o, i, "m"));
            try std.testing.expectEqual(mean, testCell(t, i, "_MEAN_"));
        }
    }
}

test "BUG-univclassorderweight DATA and FREQ use weight-eligible rows" {
    // SAS oracle: /tmp/opensas-review-r3-fixes/BUG-univclassorderweight/matrix.{sas,txt,log}.
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const lib = try testData(a);
    const ds = lib.find("d").?;
    const Case = struct { missing_weight: f64 = nan, excl: bool = false, freq: bool = false, by: bool = false, round: bool = false, weighted: bool = true };
    for ([_]Case{
        .{},                                    .{ .missing_weight = 0 }, .{ .missing_weight = -1 },
        .{ .missing_weight = 0, .excl = true }, .{ .freq = true },        .{ .by = true },
        .{ .round = true },                     .{ .weighted = false },
    }) |case| {
        ds.rows.clearRetainingCapacity();
        const ng: usize = if (case.by) 2 else 1;
        for (0..ng) |g| {
            for ([_][3]f64{ .{ 10, 2, nan }, .{ 20, 1, 1 }, .{ 30, 1, 1 }, .{ 40, 2, 1 }, .{ 50, 2, nan }, .{ 60, 2, nan } }) |r| {
                const w = if (std.math.isNan(r[2])) case.missing_weight else if (case.round) @as(f64, 0.1) else r[2];
                try ds.appendRow(&.{ .{ .num = r[0] }, .{ .num = if (g == 1) 3 - r[1] else r[1] }, .{ .num = w }, .{ .num = if (r[0] == 40) 4 else 1 }, .{ .num = @floatFromInt(g + 1) } });
            }
        }
        for ([_][]const u8{ "data", "freq" }) |mode| {
            try testRun(a, lib, try std.fmt.allocPrint(a, "proc univariate data=d noprint {s} {s} outtable=t; {s} class y(order={s}); var {s}; {s} {s} output out=o n=n mean=m;run;", .{
                if (case.excl) "exclnpwgt" else "", if (case.round) "round=10" else "",
                if (case.by) "by g;" else "",       mode,
                if (case.round) "w" else "x",       if (case.weighted) "weight w;" else "",
                if (case.freq) "freq f;" else "",
            }));
            const o = lib.find("o").?;
            const t = lib.find("t").?;
            try std.testing.expectEqual(ng * 2, o.rows.items.len);
            try std.testing.expectEqual(ng * 2, t.rows.items.len);
            const include_missing = !case.weighted or (!std.math.isNan(case.missing_weight) and !case.excl);
            const b_first = include_missing or (case.freq and eq(mode, "freq"));
            for (0..ng) |g| for (0..2) |j| {
                const b = (j == 0) == b_first;
                const key: f64 = if (g == 1) (if (b) 1 else 2) else (if (b) 2 else 1);
                const n: f64 = if (!b) 2 else if (case.freq or include_missing) 4 else 1;
                const mean: f64 = if (case.round) 0 else if (!b) 25 else 40;
                const i = g * 2 + j;
                try std.testing.expectEqual(key, testCell(o, i, "y"));
                try std.testing.expectEqual(key, testCell(t, i, "y"));
                try std.testing.expectEqual(n, testCell(o, i, "n"));
                try std.testing.expectEqual(n, testCell(t, i, "_NOBS_"));
                try std.testing.expectEqual(mean, testCell(o, i, "m"));
                try std.testing.expectEqual(mean, testCell(t, i, "_MEAN_"));
                if (case.by) try std.testing.expectEqual(@as(f64, @floatFromInt(g + 1)), testCell(o, i, "g"));
            };
        }
    }
}

fn confidenceValue(a: Allocator, z: Summary, p: f64, ci: inference_parse.OutputCI, upper: bool, alpha: f64, weighted: bool) !f64 {
    if (weighted) return nan;
    const x = try a.alloc(f64, z.pairs.len);
    defer a.free(x);
    for (z.pairs, 0..) |v, j| x[j] = v.x;
    const interval = if (ci.df) inference.distributionFree(x, p / 100, ci.ci, alpha) else inference.normalQuantileCI(z.s.mean, z.s.std, z.s.n, p / 100, ci.ci, alpha);
    return if (upper) interval.upper else interval.lower;
}
pub fn renderInference(a: Allocator, out: *std.ArrayList(u8), ds: *Dataset, col: usize, wc: ?usize, vd: h.VarDef, def: u8, mu0: f64, opt: Options, part: inference_render.Part) !void {
    const inf = opt.inference;
    const wanted = switch (part) {
        .basic => inf.basic != null,
        .location => inf.normal or inf.robustscale or inf.loccount or inf.trim.len != 0 or inf.winsor.len != 0,
        .quantile_ci => inf.df != null or inf.normal_ci != null,
    };
    if (!wanted) return;
    const z = try summarize(a, ds, col, wc, vd, mu0, part == .location and inf.robustscale, opt);
    try inference_render.render(a, out, z, vd == .df, def, mu0, opt.inference, opt.listing, opt.ods, wc != null, part);
}

// Numerical distribution tests stay independent of rendering/ODS integration.
test {
    _ = @import("univ_distributions.zig");
    _ = @import("univ_distribution_fit.zig");
    _ = @import("univ_kernel.zig");
    _ = @import("univ_distribution_parse.zig");
    _ = @import("univ_distribution_values.zig");
    _ = @import("univ_distribution_gof.zig");
}
