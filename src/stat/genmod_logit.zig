//! PROC GENMOD (SAS/STAT 15.4 ch.51) — STAT-GENMOD-003: the events/trials
//! binomial-logit step with CLASS main effects in the GLM parameterization,
//! the MODEL option table, and the listing of ch.51 Example 51.1 (Model
//! Information, observation/event/trial counts, Class Level Information,
//! Response Profile, Criteria For Assessing Goodness Of Fit, Analysis Of
//! Maximum Likelihood Parameter Estimates with Wald or LRCI limits).
//! Physical PDF pp.3526–3529 (CLASS), 3544–3555 (MODEL), 3580–3581
//! (parameterization), 3583–3584 (confidence intervals). Kernel: genmod_binomial.zig.
//!
//! Design (p.3580): intercept, then for each MODEL effect in order one column
//! for a continuous variable or one indicator column per CLASS level. With an
//! intercept the last level's column depends on the preceding ones; it is
//! reported with DF 0 and zero estimate, as in the reference listing.
//!
//! ponytail: the Wald-limit layout with a CLASS level column is the documented
//! table template (same columns as the LRCI reference listing with the Normal
//! listing's Wald heading); no SAS listing of exactly that combination was replayed.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const Value = @import("../value.zig").Value;
const genmod = @import("genmod.zig");
const classes = @import("class_levels.zig");
const io = @import("../io.zig");
const kernel = @import("genmod_binomial.zig");
const ods = @import("genmod_ods.zig");
const chiTail = @import("logistic_fit.zig").chiTail;
const A = std.mem.Allocator;
const Out = std.ArrayList(u8);
const eq = std.ascii.eqlIgnoreCase;

pub const Support = enum { implemented, gap };
pub const Option = struct { name: []const u8, owner: []const u8 };
/// MODEL statement options (Table 51.7, pp.3546–3555, with the aliases given
/// in the option entries). DIST=/LINK= are parsed separately. `owner` is the
/// ticket that implements the option; an empty owner means implemented here.
pub const model_options = [_]Option{
    .{ .name = "lrci", .owner = "" },
    .{ .name = "waldci", .owner = "" },
    .{ .name = "aggregate", .owner = "STAT-GENMOD-005" },
    .{ .name = "alpha", .owner = "STAT-GENMOD-012" },
    .{ .name = "alph", .owner = "STAT-GENMOD-012" },
    .{ .name = "a", .owner = "STAT-GENMOD-012" },
    .{ .name = "ciconv", .owner = "STAT-GENMOD-012" },
    .{ .name = "cl", .owner = "STAT-GENMOD-012" },
    .{ .name = "coding", .owner = "STAT-GENMOD-004" },
    .{ .name = "converge", .owner = "STAT-GENMOD-012" },
    .{ .name = "convh", .owner = "STAT-GENMOD-012" },
    .{ .name = "corrb", .owner = "STAT-GENMOD-012" },
    .{ .name = "covb", .owner = "STAT-GENMOD-012" },
    .{ .name = "descending", .owner = "STAT-GENMOD-004" },
    .{ .name = "desc", .owner = "STAT-GENMOD-004" },
    .{ .name = "diagnostics", .owner = "STAT-GENMOD-015" },
    .{ .name = "influence", .owner = "STAT-GENMOD-015" },
    .{ .name = "event", .owner = "STAT-GENMOD-004" },
    .{ .name = "exactmax", .owner = "STAT-GENMOD-010" },
    .{ .name = "expected", .owner = "STAT-GENMOD-012" },
    .{ .name = "id", .owner = "STAT-GENMOD-012" },
    .{ .name = "initial", .owner = "STAT-GENMOD-012" },
    .{ .name = "intercept", .owner = "STAT-GENMOD-012" },
    .{ .name = "itprint", .owner = "STAT-GENMOD-012" },
    .{ .name = "lognb", .owner = "STAT-GENMOD-005" },
    .{ .name = "maxiter", .owner = "STAT-GENMOD-012" },
    .{ .name = "maxit", .owner = "STAT-GENMOD-012" },
    .{ .name = "noint", .owner = "" },
    .{ .name = "nolognb", .owner = "STAT-GENMOD-005" },
    .{ .name = "noscale", .owner = "STAT-GENMOD-005" },
    .{ .name = "obstats", .owner = "STAT-GENMOD-012" },
    .{ .name = "offset", .owner = "STAT-GENMOD-005" },
    .{ .name = "order", .owner = "STAT-GENMOD-004" },
    .{ .name = "predicted", .owner = "STAT-GENMOD-012" },
    .{ .name = "pred", .owner = "STAT-GENMOD-012" },
    .{ .name = "p", .owner = "STAT-GENMOD-012" },
    .{ .name = "reference", .owner = "STAT-GENMOD-004" },
    .{ .name = "ref", .owner = "STAT-GENMOD-004" },
    .{ .name = "residuals", .owner = "STAT-GENMOD-012" },
    .{ .name = "r", .owner = "STAT-GENMOD-012" },
    .{ .name = "scale", .owner = "STAT-GENMOD-005" },
    .{ .name = "pscale", .owner = "STAT-GENMOD-005" },
    .{ .name = "dscale", .owner = "STAT-GENMOD-005" },
    .{ .name = "scoring", .owner = "STAT-GENMOD-012" },
    .{ .name = "singular", .owner = "STAT-GENMOD-012" },
    .{ .name = "type1", .owner = "STAT-GENMOD-011" },
    .{ .name = "type3", .owner = "STAT-GENMOD-011" },
    .{ .name = "wald", .owner = "STAT-GENMOD-011" },
    .{ .name = "xvars", .owner = "STAT-GENMOD-012" },
};
pub fn modelOption(name: []const u8) ?Option {
    for (model_options) |o| if (eq(o.name, name)) return o;
    return null;
}

pub const Limits = enum { wald, lr };
pub const Column = struct {
    /// Index into Spec.effects.
    effect: usize,
    /// CLASS level index, null for a continuous variable.
    level: ?usize = null,
};
pub const Design = struct {
    /// rows*p row-major, column 0 the intercept.
    x: []f64,
    p: usize,
    /// One entry per column after the intercept.
    columns: []Column,
};

/// Position of column `ci` in the CLASS list, or null for a continuous effect.
fn classIndex(s: genmod.Spec, ci: usize) ?usize {
    return std.mem.indexOfScalar(usize, s.class, ci);
}

/// Reference level of CLASS variable `k` under a full-rank PARAM=, null under GLM.
fn fullRef(s: genmod.Spec, sel: genmod.Selection, k: usize) ?usize {
    _ = s;
    return if (sel.refs.len > k) sel.refs[k] else null;
}
/// Decimal coding of CLASS variable `k` (ORDINAL, POLY, ORTHPOLY), else null.
fn coding(sel: genmod.Selection, k: usize) ?genmod.Coding {
    return if (sel.codings.len > k) sel.codings[k] else null;
}
/// CLASS variable `k` uses a full-rank parameterization.
fn isFull(s: genmod.Spec, sel: genmod.Selection, k: usize) bool {
    return fullRef(s, sel, k) != null or coding(sel, k) != null;
}
/// Parameter-table level text of a CLASS design column.
fn columnLabel(s: genmod.Spec, sel: genmod.Selection, k: usize, level: usize) []const u8 {
    _ = s;
    if (coding(sel, k)) |c| return c.labels[level];
    return std.mem.trim(u8, sel.levels[k].levels[level].label, " ");
}

/// The GLM-parameterization design matrix of the used observations (p.3580).
pub fn design(a: A, s: genmod.Spec, sel: genmod.Selection, rows: []const []const Value) error{OutOfMemory}!Design {
    var columns: std.ArrayList(Column) = .empty;
    for (s.effects, 0..) |ci, e| {
        if (classIndex(s, ci)) |k| {
            // Full rank: one column per level other than the reference.
            if (coding(sel, k)) |c| {
                for (0..c.m) |j| try columns.append(a, .{ .effect = e, .level = j });
                continue;
            }
            const ref = fullRef(s, sel, k);
            for (0..sel.levels[k].levels.len) |level| if (ref == null or ref.? != level) try columns.append(a, .{ .effect = e, .level = level });
        } else try columns.append(a, .{ .effect = e });
    }
    const p = columns.items.len + 1;
    const x = try a.alloc(f64, sel.used * p);
    for (sel.rows, 0..) |ri, i| {
        // NOINT (p.3551): the intercept column is kept as zeros so it is
        // aliased away and the column numbering stays the same.
        x[i * p] = if (s.noint) 0 else 1;
        for (columns.items, 1..) |c, j| {
            const ci = s.effects[c.effect];
            x[i * p + j] = if (c.level) |level| blk: {
                const k = classIndex(s, ci).?;
                const at_level = sel.levels[k].row_to_level[ri].?;
                if (coding(sel, k)) |cd| break :blk cd.x[at_level * cd.m + level];
                if (at_level == level) break :blk 1;
                // EFFECT coding: the reference level is -1 in every column.
                if (fullRef(s, sel, k) == at_level and s.class_options[k].param == .effect) break :blk -1;
                break :blk 0;
            } else rows[ri][ci].num;
        }
    }
    return .{ .x = x, .p = p, .columns = columns.items };
}

/// PROBCHI quantile chi-square(0.95; 1) = PROBIT(0.975)^2 (ALPHA= is a gap).
const z95: f64 = 1.959963984540054;
const chi95: f64 = z95 * z95;

fn padLeft(a: A, out: *Out, text: []const u8, width: usize) !void {
    if (text.len < width) try out.appendNTimes(a, ' ', width - text.len);
    try out.appendSlice(a, text);
}
fn padRight(a: A, out: *Out, text: []const u8, width: usize) !void {
    try out.appendSlice(a, text);
    if (text.len < width) try out.appendNTimes(a, ' ', width - text.len);
}
fn number(a: A, out: *Out, x: f64, decimals: usize, width: usize) !void {
    // -0.0000 is never printed by SAS.
    const text = try std.fmt.allocPrint(a, "{d:.[1]}", .{ x, decimals });
    var zero = text.len > 0 and text[0] == '-';
    for (text) |c| {
        if (c != '-' and c != '0' and c != '.') zero = false;
    }
    try padLeft(a, out, if (zero) text[1..] else text, width);
}
/// SAS 9.4 (verified, STAT-GENMOD-001 close-out: a 15-character Values text
/// and a 2-character level column): the Class Level Information and parameter
/// table titles put an odd remainder's extra blank on the RIGHT.
fn centeredFloor(a: A, out: *Out, title: []const u8, width: usize) !void {
    if (title.len < width) try out.appendNTimes(a, ' ', (width - title.len) / 2);
    try out.appendSlice(a, title);
    try out.append(a, '\n');
}

fn centered(a: A, out: *Out, title: []const u8, width: usize) !void {
    // Reference listing: an odd remainder puts the extra blank on the left.
    if (title.len < width) try out.appendNTimes(a, ' ', (width - title.len + 1) / 2);
    try out.appendSlice(a, title);
    try out.append(a, '\n');
}

/// A listing NOTE wrapped at LINESIZE: SAS 9.4 (verified at LINESIZE=160, a
/// 270-character note) breaks after the last blank that keeps the line,
/// trailing blank included, shorter than LINESIZE.
fn wrapped(a: A, out: *Out, text: []const u8, ls: usize) !void {
    var rest = text;
    while (rest.len >= ls) {
        var cut: usize = ls - 1;
        while (cut > 0 and rest[cut - 1] != ' ') cut -= 1;
        if (cut == 0) cut = ls - 1;
        try out.appendSlice(a, rest[0..cut]);
        try out.append(a, '\n');
        rest = rest[cut..];
    }
    try out.appendSlice(a, rest);
    try out.append(a, '\n');
}

const Result = struct {
    full: Design,
    /// Per design column: true = aliased (DF 0).
    alias: []const bool,
    /// Position of each full column in the reduced fit, when not aliased.
    reduced: []const usize,
    fit: kernel.Fit,
    lower: []const f64,
    upper: []const f64,
    events: f64,
    trials: f64,
    binary: ?Binary = null,
    /// NOINT: the Lagrange multiplier statistic for the intercept (null:
    /// the intercept lies in the span of the model columns, printed ".").
    lm: ?f64 = null,
};

/// GLM Class Level Information (levels and values), shared with the Normal
/// model (SAS 9.4 verified 2026-11-29: same layout for DIST=NORMAL).
pub fn classTable(a: A, out: *Out, s: genmod.Spec, sel: genmod.Selection, marks: *ods.Marks) !void {
    const ds = s.input.ds;
    var name_width: usize = 5;
    for (s.class) |ci| name_width = @max(name_width, ds.columns.items[ci].name.len);
    var values: std.ArrayList([]const u8) = .empty;
    var widest: usize = 6;
    for (sel.levels) |levels| {
        var text: Out = .empty;
        for (levels.levels) |level| {
            // SAS 9.4 (verified, CLASS MISSING): a blank level prints as one blank.
            const label = std.mem.trim(u8, level.label, " ");
            try text.appendSlice(a, if (label.len == 0) " " else label);
            try text.append(a, ' ');
        }
        widest = @max(widest, text.items.len);
        try values.append(a, text.items);
    }
    try marks.mark(a, out, "ClassLevels");
    try centeredFloor(a, out, "Class Level Information", name_width + 16 + widest);
    try out.appendSlice(a, " \n");
    try padRight(a, out, "Class", name_width);
    try out.appendSlice(a, "      Levels    Values\n\n");
    for (s.class, sel.levels, values.items) |ci, levels, text| {
        try padRight(a, out, ds.columns.items[ci].name, name_width);
        try out.print(a, "{d:>12}    {s}\n", .{ levels.levels.len, text });
    }
    try out.appendSlice(a, "\n\n");
}

/// Some CLASS variable uses a full-rank PARAM= (then all of them do: see `fitAndRender`).
fn fullRank(s: genmod.Spec, sel: genmod.Selection) bool {
    for (0..s.class.len) |k| if (isFull(s, sel, k)) return true;
    return false;
}

/// A decimal design value as SAS 9.4 prints it (verified 2026-11-29): 0 as
/// "0"; 3 decimals below 10, 2 below 100, 1 below 1000, none below 1E6.
/// Null (not verified): larger values (SAS switches to E notation) and
/// nonzero values that round to zero. |v| < 1E-9 is a true zero carrying
/// rounding residue (accepted: user decision 2026-11-29).
pub fn designNumber(a: A, v: f64) !?[]const u8 {
    const m = @abs(v);
    if (m < 1e-9) return "0";
    if (m < 0.0005 or m >= 1e5) return null;
    const d: usize = if (m < 9.9995) 3 else if (m < 99.995) 2 else if (m < 999.95) 1 else 0;
    return try std.fmt.allocPrint(a, "{d:.[1]}", .{ v, d });
}

/// Class Level Information with design variables (full-rank PARAM=). SAS 9.4
/// (verified 2026-11-29: 1, 2, 3 and 4 integer design columns, class names
/// of 3–9 and values of 1–7 characters): only the CLASS variables in the
/// MODEL are listed, in CLASS order; the name field is max(5, name) + 5, the
/// value field max(5, value), each design column 7 wide (one column alone:
/// 14). "Design Variables" is one heading line when the design columns are at
/// least 21 wide, otherwise "Design" over "Variables"; a heading of length L
/// starts floor((W + 6 - L) / 2) into the W design-column blanks. A class with
/// fewer design columns pads its rows with blanks to the full width.
fn designTable(a: A, out: *Out, s: genmod.Spec, sel: genmod.Selection, marks: *ods.Marks) !void {
    const ds = s.input.ds;
    var name_width: usize = 5;
    var value_width: usize = 5;
    var columns: usize = 0;
    for (s.class, 0..) |ci, k| {
        if (std.mem.indexOfScalar(usize, s.effects, ci) == null) continue;
        name_width = @max(name_width, ds.columns.items[ci].name.len);
        for (sel.levels[k].levels) |level| value_width = @max(value_width, @max(1, std.mem.trim(u8, level.label, " ").len));
        columns = @max(columns, sel.levels[k].levels.len -| 1);
    }
    // Decimal codings (all CLASS variables; see `fitAndRender`): 11 wide.
    const decimal = coding(sel, 0) != null;
    const cw: usize = if (decimal) 11 else if (columns == 1) 14 else 7;
    const region = columns * cw;
    const lead = name_width + 5 + value_width;
    try marks.mark(a, out, "ClassLevels");
    try centeredFloor(a, out, "Class Level Information", lead + region);
    try out.appendSlice(a, " \n");
    const one_line = region >= 21;
    if (!one_line) {
        try out.appendNTimes(a, ' ', lead + (region + 6 - 6) / 2);
        try out.appendSlice(a, "Design\n");
    }
    try padRight(a, out, "Class", name_width + 5);
    try padRight(a, out, "Value", value_width);
    const heading: []const u8 = if (one_line) "Design Variables" else "Variables";
    try out.appendNTimes(a, ' ', (region + 6 - heading.len) / 2);
    try out.appendSlice(a, heading);
    try out.appendSlice(a, "\n\n");
    var first = true;
    for (s.class, 0..) |ci, k| {
        if (std.mem.indexOfScalar(usize, s.effects, ci) == null) continue;
        if (!first) try out.append(a, '\n');
        first = false;
        if (coding(sel, k)) |cd| {
            for (sel.levels[k].levels, 0..) |level, li| {
                try padRight(a, out, if (li == 0) ds.columns.items[ci].name else "", name_width + 5);
                const label = std.mem.trim(u8, level.label, " ");
                try padRight(a, out, if (label.len == 0) " " else label, value_width);
                for (0..cd.m) |j| try padLeft(a, out, (try designNumber(a, cd.x[li * cd.m + j])).?, cw);
                try out.appendNTimes(a, ' ', region - cd.m * cw);
                try out.append(a, '\n');
            }
            continue;
        }
        const ref = fullRef(s, sel, k).?;
        const effect = s.class_options[k].param == .effect;
        for (sel.levels[k].levels, 0..) |level, li| {
            try padRight(a, out, if (li == 0) ds.columns.items[ci].name else "", name_width + 5);
            const label = std.mem.trim(u8, level.label, " ");
            try padRight(a, out, if (label.len == 0) " " else label, value_width);
            var used: usize = 0;
            for (0..sel.levels[k].levels.len) |col| {
                if (col == ref) continue;
                const v: i32 = if (li == col) 1 else if (li == ref and effect) -1 else 0;
                try padLeft(a, out, try std.fmt.allocPrint(a, "{d}", .{v}), cw);
                used += 1;
            }
            try out.appendNTimes(a, ' ', region - used * cw);
            try out.append(a, '\n');
        }
    }
    try out.appendSlice(a, "\n\n");
}

/// SAS 9.4 (verified, STAT-GENMOD-003 2026-11-29 runs): with NOINT the
/// listing adds a "Lagrange Multiplier Statistics" table for the intercept,
/// the score statistic U0^2 / (I00 - I0R I_RR^-1 I_R0) at the NOINT fit.
fn lagrange(a: A, x: []const f64, r: []const f64, n: []const f64, f: kernel.Fit) error{OutOfMemory}!?f64 {
    const q = f.q;
    var u: f64 = 0;
    var info00: f64 = 0;
    const info0r = try a.alloc(f64, q);
    @memset(info0r, 0);
    for (r, n, 0..) |ri, ni, i| {
        var eta: f64 = 0;
        for (0..q) |m| eta += x[i * q + m] * f.beta[m];
        const pr = 1 / (1 + @exp(-eta));
        const w = ni * pr * (1 - pr);
        u += ri - ni * pr;
        info00 += w;
        for (0..q) |m| info0r[m] += w * x[i * q + m];
    }
    var quad: f64 = 0;
    for (0..q) |j| for (0..q) |k| {
        quad += info0r[j] * f.cov[j * q + k] * info0r[k];
    };
    const d = info00 - quad;
    if (!(d >= kernel.singular_default * info00)) return null;
    return u * u / d;
}

fn render(a: A, out: *Out, s: genmod.Spec, sel: genmod.Selection, limits: Limits, r: Result, marks: *ods.Marks, omit_note: bool) !void {
    const ds = s.input.ds;
    try out.appendSlice(a, "\nThe GENMOD Procedure\n\n");
    marks.header_end = out.items.len;
    try marks.mark(a, out, "ModelInfo");
    const upper = try std.ascii.allocUpperString(a, s.data_name);
    const data_name = if (std.mem.indexOfScalar(u8, upper, '.') == null) try std.fmt.allocPrint(a, "WORK.{s}", .{upper}) else upper;
    const info: []const [2][]const u8 = if (r.binary != null) &.{
        .{ "Data Set", data_name },
        .{ "Distribution", "Binomial" },
        .{ "Link Function", "Logit" },
        .{ "Dependent Variable", ds.columns.items[s.response].name },
    } else &.{
        .{ "Data Set", data_name },
        .{ "Distribution", "Binomial" },
        .{ "Link Function", "Logit" },
        .{ "Response Variable (Events)", ds.columns.items[s.response].name },
        .{ "Response Variable (Trials)", ds.columns.items[s.trials.?].name },
    };
    var value_width: usize = 0;
    var label_width: usize = 0;
    for (info) |row| {
        value_width = @max(value_width, row[1].len);
        label_width = @max(label_width, row[0].len);
    }
    // SAS 9.4 (verified, STAT-GENMOD-001 2026-11-29, width 38 and 39; binary
    // response widths 30 and 31, STAT-GENMOD-004): the Model Information
    // title puts an odd remainder's extra blank on the right.
    try centeredFloor(a, out, "Model Information", label_width + 4 + value_width);
    try out.append(a, '\n');
    for (info) |row| {
        try padRight(a, out, row[0], label_width);
        try padLeft(a, out, row[1], value_width + 4);
        try out.append(a, '\n');
    }
    try out.appendSlice(a, "\n\n");
    try marks.mark(a, out, "NObs");
    try out.print(a, "Number of Observations Read{d:>12}\nNumber of Observations Used{d:>12}\nNumber of Events           {d:>12.0}\nNumber of Trials           {d:>12.0}\n\n\n", .{ sel.read, sel.used, r.events, r.trials });

    if (fullRank(s, sel)) try designTable(a, out, s, sel, marks) else if (s.class.len > 0) try classTable(a, out, s, sel, marks);

    if (r.binary) |b| {
        // SAS 9.4 (verified, STAT-GENMOD-004: value widths 1 and 3): the value
        // column is as wide as the response name or its widest level.
        const name = ds.columns.items[s.response].name;
        const w = @max(name.len, @max(b.labels[0].len, b.labels[1].len));
        try marks.mark(a, out, "ResponseProfile");
        try centeredFloor(a, out, "Response Profile", 25 + w);
        try out.appendSlice(a, " \n Ordered");
        try padLeft(a, out, "Total", w + 17);
        try out.appendSlice(a, "\n   Value    ");
        try padRight(a, out, name, w);
        try out.appendSlice(a, "    Frequency\n\n");
        for (b.labels, b.counts, 1..) |label, count, k| {
            try out.print(a, "{d:>8}    ", .{k});
            try padRight(a, out, label, w);
            try out.print(a, "{d:>13.0}\n", .{count});
        }
        try out.append(a, '\n');
        // SAS 9.4 (verified, STAT-ODSSEL-001): the modeling note belongs to no
        // selected table; an ODS SELECT list omits it.
        // ponytail: an unset LINESIZE uses 132, as factor.zig does.
        if (omit_note) try out.append(a, '\n') else {
            try wrapped(a, out, b.note, if (io.global_linesize == 0) 132 else io.global_linesize);
            try out.appendSlice(a, "\n\n");
        }
    } else {
        try marks.mark(a, out, "ResponseProfile");
        try centered(a, out, "Response Profile", 33);
        try out.appendSlice(a, " \n Ordered    Binary          Total\n   Value    Outcome     Frequency\n\n");
        try out.print(a, "       1    Event   {d:>13.0}\n       2    Nonevent{d:>13.0}\n\n\n", .{ r.events, r.trials - r.events });
    }

    const f = r.fit;
    const n: f64 = @floatFromInt(sel.used);
    const k: f64 = @floatFromInt(f.q);
    const df = n - k;
    try marks.mark(a, out, "ModelFit");
    try centered(a, out, "Criteria For Assessing Goodness Of Fit", 64);
    try out.appendSlice(a, " \nCriterion                     DF           Value        Value/DF\n\n");
    // The scale is held fixed at 1, so the scaled statistics equal the unscaled ones.
    // SAS 9.4 (verified, STAT-GENMOD-004): a binary response omits these rows
    // ("not computed since the AGGREGATE option is not specified").
    if (r.binary == null) for ([_][]const u8{ "Deviance", "Scaled Deviance", "Pearson Chi-Square", "Scaled Pearson X2" }, [_]f64{ f.deviance, f.deviance, f.pearson, f.pearson }) |label, value| {
        try padRight(a, out, label, 24);
        try number(a, out, df, 0, 8);
        try number(a, out, value, 4, 16);
        try number(a, out, value / df, 4, 16);
        try out.append(a, '\n');
    };
    // The fixed scale is not a parameter: k regression coefficients, n observations.
    const aic = -2 * f.full_loglik + 2 * k;
    for ([_][]const u8{ "Log Likelihood", "Full Log Likelihood", "AIC (smaller is better)", "AICC (smaller is better)", "BIC (smaller is better)" }, [_]f64{ f.loglik, f.full_loglik, aic, aic + 2 * k * (k + 1) / (n - k - 1), -2 * f.full_loglik + k * @log(n) }) |label, value| {
        try padRight(a, out, label, 32);
        // SAS 9.4 (verified, STAT-GENMOD-001 2026-11-29: 6 observations, 5
        // parameters): AICC with n - k - 1 = 0 prints a missing value.
        if (std.math.isFinite(value)) try number(a, out, value, 4, 16) else {
            try padLeft(a, out, ".", 12);
            try out.appendNTimes(a, ' ', 4);
        }
        try out.appendNTimes(a, ' ', 16);
        try out.append(a, '\n');
    }
    try out.appendSlice(a, "\n\n");
    try marks.mark(a, out, "ConvergenceStatus");
    try padRight(a, out, "Algorithm converged.", 75);
    try out.appendSlice(a, "\n\n\n");

    var name_width: usize = 9;
    for (s.effects) |ci| name_width = @max(name_width, genmod.paramName(s, ds.columns.items[ci].name).len);
    var level_width: usize = 0;
    for (r.full.columns) |c| if (c.level) |level| {
        const ci = s.effects[c.effect];
        level_width = @max(level_width, columnLabel(s, sel, classIndex(s, ci).?, level).len);
    };
    // Parameter name, then (with CLASS effects) a 4-blank gap and the level column.
    const lead = name_width + (if (level_width > 0) 4 + level_width else 0);
    try marks.mark(a, out, "ParameterEstimates");
    try centeredFloor(a, out, "Analysis Of Maximum Likelihood Parameter Estimates", lead + 82);
    try out.appendSlice(a, " \n");
    try out.appendNTimes(a, ' ', lead + 6);
    try out.appendSlice(a, if (limits == .lr) "                Standard    Likelihood Ratio 95%          Wald\n" else "                Standard     Wald 95% Confidence          Wald\n");
    try padRight(a, out, "Parameter", lead);
    try out.appendSlice(a, "    DF");
    try out.appendSlice(a, if (limits == .lr) "    Estimate       Error      Confidence Limits     Chi-Square    Pr > ChiSq\n\n" else "    Estimate       Error           Limits           Chi-Square    Pr > ChiSq\n\n");
    for (0..r.full.p) |j| {
        var label: []const u8 = "";
        if (j == 0) {
            try padRight(a, out, "Intercept", name_width);
        } else {
            const c = r.full.columns[j - 1];
            const ci = s.effects[c.effect];
            try padRight(a, out, genmod.paramName(s, ds.columns.items[ci].name), name_width);
            if (c.level) |level| label = columnLabel(s, sel, classIndex(s, ci).?, level);
        }
        if (level_width > 0) {
            try out.appendSlice(a, "    ");
            try padRight(a, out, label, level_width);
        }
        if (r.alias[j]) {
            try out.appendSlice(a, "     0      0.0000      0.0000      0.0000      0.0000           .           .    \n");
            continue;
        }
        const m = r.reduced[j];
        const b = f.beta[m];
        const se = @sqrt(f.cov[m * f.q + m]);
        const chi = (b / se) * (b / se);
        const pv = chiTail(chi, 1);
        try out.appendSlice(a, "     1");
        try number(a, out, b, 4, 12);
        try number(a, out, se, 4, 12);
        try number(a, out, r.lower[m], 4, 12);
        try number(a, out, r.upper[m], 4, 12);
        try number(a, out, chi, 2, 14);
        if (pv < 0.0001) try padLeft(a, out, "<.0001", 14) else try number(a, out, pv, 4, 14);
        try out.append(a, '\n');
    }
    try padRight(a, out, "Scale", lead);
    try out.appendSlice(a, "     0      1.0000      0.0000      1.0000      1.0000");
    try out.appendNTimes(a, ' ', 28);
    try out.appendSlice(a, "\n\nNOTE: The scale parameter was held fixed.\n");
    if (s.noint) {
        try out.appendSlice(a, "\n\n");
        try marks.mark(a, out, "LagrangeStatistics");
        try out.appendSlice(a, "    Lagrange Multiplier Statistics\n \nParameter     Chi-Square    Pr > ChiSq\n\nIntercept");
        if (r.lm) |v| {
            try number(a, out, v, 4, 15);
            const pv = chiTail(v, 1);
            if (pv < 0.0001) try padLeft(a, out, "<.0001", 14) else try number(a, out, pv, 4, 14);
            try out.append(a, '\n');
        } else try out.appendSlice(a, "          .             .    \n");
    }
}

/// Runs the events/trials binomial step. The caller has parsed the step,
/// selected the observations (one group, no BY) and rejected later statements.
pub fn run(cx: proc.ProcCtx, out: *Out, s: genmod.Spec, sel: genmod.Selection, rows: []const []const Value, l0: usize) diag.Error!void {
    const a = cx.arena;
    const limits = try prelude(cx, s, l0);
    const r = try a.alloc(f64, sel.used);
    const n = try a.alloc(f64, sel.used);
    var events: f64 = 0;
    var trials: f64 = 0;
    for (sel.rows, 0..) |ri, i| {
        r[i] = rows[ri][s.response].num;
        n[i] = rows[ri][s.trials.?].num;
        // p.3544 calls such observations not valid; how SAS counts and reports
        // them, and noninteger counts in the printed totals, is not verified.
        if (!kernel.validObservation(r[i], n[i]))
            return proc.failGap(cx.diags, l0, "PROC GENMOD: an observation with invalid events/trials values (events<0, trials<=0 or events>trials) is not verified", .{});
        if (r[i] != @floor(r[i]) or n[i] != @floor(n[i]))
            return proc.failGap(cx.diags, l0, "PROC GENMOD: noninteger events/trials values are not verified", .{});
        events += r[i];
        trials += n[i];
    }
    try fitAndRender(cx, out, s, sel, rows, l0, limits, r, n, events, trials, null);
}

/// STAT-GENMOD-004 (Response Level Ordering, pp.3603–3604): the binary
/// response `MODEL y = ... / DIST=BINOMIAL`. The response levels are ordered
/// by RORDER= (default FORMATTED), reversed by PROC DESCENDING or the
/// response option DESCENDING (both together reverse once); EVENT='c' puts
/// that level first, REF='c' the other. The first ordered level is the event.
/// SAS 9.4 (verified, 2026-11-29 runs): Model Information shows "Dependent
/// Variable", the Response Profile lists the two levels, the modeling NOTE is
/// printed (with the DESCENDING advice unless PROC DESCENDING or RORDER= was
/// given), and the fit statistics omit the deviance and Pearson rows.
pub fn runBinary(cx: proc.ProcCtx, out: *Out, s: genmod.Spec, sel: genmod.Selection, rows: []const []const Value, l0: usize) diag.Error!void {
    const a = cx.arena;
    const limits = try prelude(cx, s, l0);
    const ds = s.input.ds;
    const name = ds.columns.items[s.response].name;
    const mask = try a.alloc(bool, rows.len);
    @memset(mask, false);
    for (sel.rows) |ri| mask[ri] = true;
    const levels = try classes.build(a, ds, rows, s.response, .{ .order = s.response_order orelse s.rorder, .include_rows = mask, .freq_ties = .shell_formatted });
    if (levels.levels.len > 2) {
        try cx.diags.recoverableErr(l0, "The response variable {s} has {d} levels. A binary response must have two levels.", .{ name, levels.levels.len });
        return cx.diags.fail(error.ParseError, l0, "No valid observations due to invalid or missing values in the response, explanatory, offset, frequency, or weight variable.", .{});
    }
    if (levels.levels.len < 2) return proc.failGap(cx.diags, l0, "PROC GENMOD: a binary response with a single level is not verified (STAT-GENMOD-004)", .{});
    // SAS 9.4 (verified, STAT-GENMOD-003 2026-11-29): the response option
    // ORDER= overrides RORDER=; DESCENDING reverses that order; EVENT=/REF=
    // FIRST/LAST then name a position of the reversed order (PROC DESCENDING
    // with y(EVENT=LAST) models the formatted-first level).
    const reversed = s.descending or s.response_descending;
    // Ordered value 1 is `first`, the event.
    var first: usize = if (reversed) 1 else 0;
    if (s.response_event orelse s.response_ref) |c| {
        const k: usize = switch (c) {
            .first => first,
            .last => 1 - first,
            .label => |want| blk: {
                for (levels.levels, 0..) |level, k| if (std.mem.eql(u8, std.mem.trim(u8, level.label, " "), want)) break :blk k;
                return proc.failGap(cx.diags, l0, "PROC GENMOD: an EVENT=/REF= category that is not a response level is not verified (STAT-GENMOD-004)", .{});
            },
        };
        first = if (s.response_event != null) k else 1 - k;
    }
    const r = try a.alloc(f64, sel.used);
    const n = try a.alloc(f64, sel.used);
    var events: f64 = 0;
    for (sel.rows, 0..) |ri, i| {
        r[i] = if (levels.row_to_level[ri].? == first) 1 else 0;
        n[i] = 1;
        events += r[i];
    }
    const event_label = std.mem.trim(u8, levels.levels[first].label, " ");
    const other_label = std.mem.trim(u8, levels.levels[1 - first].label, " ");
    var note: Out = .empty;
    try note.print(a, "PROC GENMOD is modeling the probability that {s}='{s}'.", .{ name, event_label });
    if (!s.descending and !s.rorder_given)
        try note.print(a, " One way to change this to model the probability that {s}='{s}' is to specify the DESCENDING option in the PROC statement.", .{ name, other_label });
    const binary: Binary = .{
        .labels = .{ event_label, other_label },
        .counts = .{ events, @as(f64, @floatFromInt(sel.used)) - events },
        .note = note.items,
    };
    try fitAndRender(cx, out, s, sel, rows, l0, limits, r, n, events, @floatFromInt(sel.used), binary);
}

/// The binary response's Response Profile and modeling NOTE.
const Binary = struct {
    labels: [2][]const u8,
    counts: [2]f64,
    note: []const u8,
};

/// Distribution/link and MODEL option checks shared by both binomial forms.
fn prelude(cx: proc.ProcCtx, s: genmod.Spec, l0: usize) diag.Error!Limits {
    if (s.dist) |d| {
        if (!eq(d, "binomial") and !eq(d, "bin") and !eq(d, "b"))
            return proc.failGap(cx.diags, l0, "PROC GENMOD: events/trials responses with DIST={s} are not verified (only DIST=BINOMIAL)", .{d});
    } else return proc.failGap(cx.diags, l0, "PROC GENMOD: events/trials responses without DIST=BINOMIAL are not verified (STAT-GENMOD-005)", .{});
    // p.3548: the binomial default link is the logit.
    if (s.link) |v| if (!eq(v, "logit"))
        return proc.failGap(cx.diags, l0, "PROC GENMOD: LINK={s} is not implemented for DIST=BINOMIAL (only LINK=LOGIT; STAT-GENMOD-005)", .{v});
    var limits: Limits = .wald;
    var lrci = false;
    var waldci = false;
    for (s.model_options) |name| {
        const option = modelOption(name) orelse return cx.diags.fail(error.ParseError, l0, "PROC GENMOD: {s} is not a valid MODEL statement option", .{name});
        if (option.owner.len > 0) return proc.failGap(cx.diags, l0, "PROC GENMOD: MODEL option {s} is not implemented ({s})", .{ name, option.owner });
        if (eq(option.name, "lrci")) lrci = true else if (eq(option.name, "waldci")) waldci = true;
    }
    // The section does not say which limits are printed when both are requested.
    if (lrci and waldci) return proc.failGap(cx.diags, l0, "PROC GENMOD: LRCI together with WALDCI is not verified", .{});
    if (lrci) limits = .lr;
    if (s.by_cols.len > 0) return proc.failGap(cx.diags, l0, "PROC GENMOD: BY groups with a binomial model are not verified (STAT-GENMOD-003 remaining gap)", .{});
    if (s.frequency != null or s.weight != null) return proc.failGap(cx.diags, l0, "PROC GENMOD: FREQ and WEIGHT with a binomial model are not verified (STAT-GENMOD-005)", .{});
    if (s.output != null) return proc.failGap(cx.diags, l0, "PROC GENMOD: OUTPUT for a binomial model is not implemented (STAT-GENMOD-018)", .{});
    for (s.effects, 0..) |ci, j| if (std.mem.indexOfScalar(usize, s.effects[0..j], ci) != null)
        return proc.failGap(cx.diags, l0, "PROC GENMOD: a repeated MODEL effect is not verified", .{});
    return limits;
}

fn fitAndRender(cx: proc.ProcCtx, out: *Out, s: genmod.Spec, sel: genmod.Selection, rows: []const []const Value, l0: usize, limits: Limits, r: []const f64, n: []const f64, events: f64, trials: f64, binary: ?Binary) diag.Error!void {
    const a = cx.arena;
    // A full-rank PARAM= mixed with GLM CLASS variables (listing layout,
    // NOINT aliasing) is not verified.
    var n_full: usize = 0;
    for (0..s.class.len) |k| {
        if (isFull(s, sel, k)) n_full += 1;
    }
    var n_decimal: usize = 0;
    for (0..s.class.len) |k| if (coding(sel, k)) |cd| {
        n_decimal += 1;
        for (cd.x) |v| if ((try designNumber(cx.arena, v)) == null)
            return proc.failGap(cx.diags, l0, "PROC GENMOD: a CLASS design value outside the verified print range is not verified (STAT-GENMOD-003)", .{});
    };
    if (n_decimal > 0 and (n_decimal < s.class.len or s.noint)) return proc.failGap(cx.diags, l0, "PROC GENMOD: ORDINAL/POLY/ORTHPOLY together with other parameterizations or NOINT is not verified (STAT-GENMOD-003)", .{});
    if (n_full > 0 and n_full < s.class.len) return proc.failGap(cx.diags, l0, "PROC GENMOD: CLASS variables with GLM and full-rank PARAM= parameterizations together are not verified (STAT-GENMOD-003)", .{});
    if (n_full > 0) for (s.class, 0..) |ci, k| {
        if (std.mem.indexOfScalar(usize, s.effects, ci) != null and sel.levels[k].levels.len < 2)
            return proc.failGap(cx.diags, l0, "PROC GENMOD: a full-rank CLASS effect with a single level is not verified (STAT-GENMOD-003)", .{});
    };
    const full = try design(a, s, sel, rows);
    const alias = try kernel.aliased(a, full.x, sel.used, full.p, kernel.singular_default);
    // Only the documented GLM-parameterization dependence (the last level of a
    // CLASS main effect, given the intercept) is reported; any other linear
    // dependence has unverified notes and DF, so it stays loud.
    // With NOINT the first CLASS main effect keeps all its levels (GLM
    // parameterization, p.3580; SAS 9.4 verified, STAT-GENMOD-003).
    var first_class: ?usize = null;
    for (full.columns) |c| if (c.level != null) {
        first_class = c.effect;
        break;
    };
    for (alias, 0..) |flag, j| {
        var expected = j == 0 and s.noint;
        if (j > 0) if (full.columns[j - 1].level) |level| {
            const k = classIndex(s, s.effects[full.columns[j - 1].effect]).?;
            expected = !isFull(s, sel, k) and level + 1 == sel.levels[k].levels.len and !(s.noint and first_class == full.columns[j - 1].effect);
        };
        if (flag != expected) return proc.failGap(cx.diags, l0, "PROC GENMOD: linearly dependent model columns beyond the CLASS reference levels are not implemented (STAT-GENMOD-004)", .{});
    }
    var q: usize = 0;
    const reduced = try a.alloc(usize, full.p);
    for (alias, 0..) |flag, j| {
        reduced[j] = q;
        if (!flag) q += 1;
    }
    if (sel.used <= q) return proc.failGap(cx.diags, l0, "PROC GENMOD: a fit with {d} usable observations for {d} parameters is not verified", .{ sel.used, q });
    const x = try a.alloc(f64, sel.used * q);
    for (0..sel.used) |i| for (alias, 0..) |flag, j| {
        if (!flag) x[i * q + reduced[j]] = full.x[i * full.p + j];
    };
    const f = kernel.fitLogit(a, x, r, n, q) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Singular => return proc.failGap(cx.diags, l0, "PROC GENMOD: a singular information matrix is not implemented (STAT-GENMOD-004)", .{}),
        error.NotConverged, error.Unbounded => return proc.failGap(cx.diags, l0, "PROC GENMOD: the binomial fit did not converge (possible separation); nonconvergence reporting is not implemented", .{}),
    };
    const lower = try a.alloc(f64, q);
    const upper = try a.alloc(f64, q);
    for (0..q) |m| {
        if (limits == .wald) {
            const se = @sqrt(f.cov[m * q + m]);
            lower[m] = f.beta[m] - z95 * se;
            upper[m] = f.beta[m] + z95 * se;
            continue;
        }
        for ([_]bool{ false, true }) |side| {
            const v = (try kernel.quadraticLimit(a, x, r, n, f, m, side, chi95, kernel.ciconv_default)) orelse kernel.profileLimit(a, x, r, n, f, m, side, chi95) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => return proc.failGap(cx.diags, l0, "PROC GENMOD: a likelihood ratio confidence limit without a finite solution is not verified", .{}),
            };
            if (side) upper[m] = v else lower[m] = v;
        }
    }
    // AICC with fewer observations than parameters + 1 is not verified.
    if (sel.used < f.q + 1) return proc.failGap(cx.diags, l0, "PROC GENMOD: AICC with fewer observations than parameters plus one is not verified", .{});
    const lm = if (s.noint) try lagrange(a, x, r, n, f) else null;
    // STAT-ODSSEL-001 (SAS 9.4, verified): a binary response's modeling note
    // follows the Response Profile under an ODS EXCLUDE list and is omitted
    // under an ODS SELECT list; excluding the Response Profile is not verified.
    if (binary != null and ods.named(cx.listing) and !ods.selecting(cx.listing) and !try ods.accepts(cx.listing, a, "ResponseProfile"))
        return proc.failGap(cx.diags, l0, "PROC GENMOD: ODS EXCLUDE of the binary Response Profile (modeling note placement) is not verified", .{});
    var marks: ods.Marks = .{};
    const start = out.items.len;
    try render(a, out, s, sel, limits, .{ .full = full, .alias = alias, .reduced = reduced, .fit = f, .lower = lower, .upper = upper, .events = events, .trials = trials, .binary = binary, .lm = lm }, &marks, ods.selecting(cx.listing));
    try ods.apply(a, out, start, marks, cx.listing);
    if (binary) |b| {
        try cx.diags.note(0, "{s}", .{b.note});
        try cx.diags.note(0, "The Pearson chi-square and deviance are not computed since the AGGREGATE option is not specified.", .{});
    }
    try cx.diags.note(0, "Algorithm converged.", .{});
    try cx.diags.note(0, "The scale parameter was held fixed.", .{});
}
