//! PROC POWER mean analyses on the shared numerical inversion contract:
//! ONESAMPLEMEANS TEST=T and TWOSAMPLEMEANS TEST=DIFF (normal, two-sided),
//! forward power and inverse NTOTAL over scenario lists, with GROUPMEANS=,
//! GROUPWEIGHTS= (matched or crossed) and NFRACTIONAL.
//! S154 physical pp.7780-7786 and 7820-7830 define their defaults/options.
//! Loud gaps: other analyses, PLOT (STAT-POWER-017), nominal/actual sample-size
//! adjustment (STAT-POWER-010) and the Error/Invalid-input rows (STAT-POWER-016).
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const lex = @import("../lexer.zig");
const means = @import("power_means.zig");
const lists = @import("power_lists.zig");
const render = @import("power_render.zig");
const parser = @import("../parser.zig");
const eq = std.ascii.eqlIgnoreCase;
pub const Scenario = struct {
    kind: means.Kind = .two_sample,
    line: usize = 0,
    /// MEAN (one sample), MEANDIFF, or the group 2 mean when `group_means`.
    difference: ?f64 = null,
    mean1: ?f64 = null,
    group_means: bool = false,
    effect_seen: bool = false,
    sigma: ?f64 = null,
    sigma_seen: bool = false,
    alpha: f64 = 0.05,
    alpha_explicit: bool = false,
    sides_explicit: bool = false,
    null_explicit: bool = false,
    null_difference: f64 = 0,
    weight1: f64 = 1,
    weight2: f64 = 1,
    weights_explicit: bool = false,
    nfractional: bool = false,
    power: ?f64 = null,
    n: ?f64 = null,
    power_seen: bool = false,
    n_seen: bool = false,
};
fn at(t: []const lex.Token, i: usize, tag: lex.Tag) bool {
    return i < t.len and t[i].tag == tag;
}
fn kw(t: []const lex.Token, i: usize, name: []const u8) bool {
    return at(t, i, .name) and eq(t[i].text, name);
}
fn invalid(cx: proc.ProcCtx, line: usize, comptime text: []const u8) diag.Error {
    return cx.diags.fail(error.ParseError, line, "PROC POWER: " ++ text, .{});
}
fn listed(name: []const u8, names: []const []const u8) bool {
    for (names) |candidate| if (eq(name, candidate)) return true;
    return false;
}
// Documented POWER/TWOSAMPLEMEANS vocabulary (S154 physical pp.7744-7745,
// 7820-7827). Unknown spellings are user errors; recognized gaps remain rc 2.
fn unsupportedOption(kind: means.Kind, name: []const u8) bool {
    if (kind == .one_sample) return listed(name, &.{ "ci", "cv", "halfwidth", "lower", "outputorder", "probtype", "probwidth", "upper" });
    return listed(name, &.{ "ci", "cv", "groupns", "gns", "groupstddevs", "gstddevs", "groupstds", "gstds", "halfwidth", "lower", "meanratio", "npergroup", "nperg", "nullratio", "nullr", "outputorder", "probtype", "probwidth", "upper" });
}
pub const Options = struct { plotonly: bool = false };
/// `fractional` is the unrounded solution reported under NFRACTIONAL.
pub const Result = struct { sample_size: f64, power: f64, fractional: ?f64 = null };
/// PROC POWER has no DATA= contract: scenarios are supplied by analysis
/// statements, and never implicitly consume the latest WORK dataset.
/// PLOTONLY controls presentation, not computation. SAS 9.4 also accepts
/// the graph-catalog options ANNOTATE=, GOUT=, COMPRESS and IMAGEMAP
/// (its own syntax-error list, 2026-11-29 run); they stay loud gaps.
pub fn declaration(cx: proc.ProcCtx, t: []const lex.Token, i: *usize) diag.Error!Options {
    var options: Options = .{};
    while (i.* < t.len and !at(t, i.*, .semicolon) and !at(t, i.*, .eof)) {
        if (at(t, i.*, .name) and listed(t[i.*].text, &.{ "anno", "annotate", "gout", "compress", "imagemap" })) return proc.failGap(cx.diags, t[i.*].line, "PROC POWER: procedure option {s} is not implemented", .{t[i.*].text});
        if (!kw(t, i.*, "plotonly")) return invalid(cx, t[i.*].line, "unknown procedure option");
        options.plotonly = true;
        i.* += 1;
    }
    if (!at(t, i.*, .semicolon)) return invalid(cx, if (t.len > 0) t[0].line else 0, "missing PROC POWER semicolon");
    i.* += 1;
    return options;
}
fn invalidInput(cx: proc.ProcCtx, line: usize) diag.Error {
    return proc.failGap(cx.diags, line, "PROC POWER: an invalid-input scenario (SAS prints the row with Error = Invalid input and a WARNING) is not implemented", .{});
}
fn gcd(a: f64, b: f64) f64 {
    var x = a;
    var y = b;
    while (y != 0) {
        const r = @mod(x, y);
        x = y;
        y = r;
    }
    return x;
}
/// Typed result contract for subsequent analysis/output consumers. Unsupported
/// requests return captured diagnostics rather than plausible missing rows.
pub fn compute(cx: proc.ProcCtx, s: Scenario) diag.Error!Result {
    if (s.power_seen and s.n_seen and s.power != null and s.n != null and s.difference != null and s.sigma != null) return invalid(cx, s.line, "No option designated as the result");
    const unknowns = @as(u8, @intFromBool(s.difference == null)) + @as(u8, @intFromBool(s.sigma == null)) + @as(u8, @intFromBool(s.power == null)) + @as(u8, @intFromBool(s.n == null));
    if (unknowns == 1 and s.power_seen and s.n_seen and ((s.difference == null and s.effect_seen) or (s.sigma == null and s.sigma_seen))) return proc.failGap(cx.diags, s.line, "PROC POWER: solving for the effect or standard deviation is not implemented", .{});
    if (s.difference == null or s.sigma == null or !s.power_seen or !s.n_seen or (s.power == null) == (s.n == null)) return invalid(cx, s.line, "MEAN (one sample) or MEANDIFF/GROUPMEANS (two samples), STDDEV, POWER and NTOTAL are required; exactly one of POWER or NTOTAL must be missing");
    if (s.group_means and s.mean1 == null) return invalid(cx, s.line, "group means must be nonmissing");
    const effect = if (s.group_means) s.difference.? - s.mean1.? else s.difference.?;
    var d: means.Design = .{ .kind = s.kind, .difference = effect - s.null_difference, .sigma = s.sigma.?, .alpha = s.alpha };
    if (s.kind == .two_sample) {
        if (!(s.weight1 >= 0) or !(s.weight2 >= 0)) return invalid(cx, s.line, "group weights cannot be negative");
        if (s.weight1 == 0 or s.weight2 == 0) return invalidInput(cx, s.line);
        if (!s.nfractional) {
            if (@floor(s.weight1) != s.weight1 or @floor(s.weight2) != s.weight2) return invalid(cx, s.line, "Group weights must be integers, unless the NFRACTIONAL option is used");
            // Executable totals are multiples of the reduced weight sum:
            // weights (2 4) allocate like (1 2) (SAS 9.4 run, N=72).
            d.multiple = (s.weight1 + s.weight2) / gcd(s.weight1, s.weight2);
        }
        d.weight1 = s.weight1 / (s.weight1 + s.weight2);
    }
    // Degenerate scenarios are not errors in SAS 9.4: it prints the row with
    // Error = `Invalid input` (or >.999 for STDDEV=0) and a log WARNING
    // (2026-11-29 runs). That table belongs to STAT-POWER-016; until then
    // the scenario fails visibly as an unimplemented feature.
    if (s.sigma.? == 0) return proc.failGap(cx.diags, s.line, "PROC POWER: a zero standard deviation scenario (SAS prints a degenerate row with a WARNING) is not implemented", .{});
    if (!d.valid()) return invalid(cx, s.line, "STDDEV must be positive and ALPHA must lie strictly between zero and one");
    var n: f64 = undefined;
    var power: f64 = undefined;
    var fractional: ?f64 = null;
    if (s.n) |given| {
        const floor_n: f64 = if (s.kind == .one_sample) 1 else 2;
        if (!(given > floor_n)) return invalidInput(cx, s.line);
        if (!s.nfractional) {
            // SAS rounds such totals down and prints Nominal/Actual Total
            // Sample Size (sample-size adjustment, STAT-POWER-010).
            if (@floor(given) != given or (s.kind == .two_sample and @mod(given, d.multiple) != 0)) return proc.failGap(cx.diags, s.line, "PROC POWER: NTOTAL allocation adjustment (nominal versus actual total sample size) is not implemented", .{});
        }
        n = given;
        power = d.power(n);
    } else {
        if (s.power.? < 0 or s.power.? > 1) return invalid(cx, s.line, "POWER must lie between zero and one");
        // Power 0 or 1, or a zero effect, cannot be solved for N.
        if (s.power.? == 0 or s.power.? == 1 or d.difference == 0) return invalidInput(cx, s.line);
        const result = d.sampleSize(s.power.?);
        // Below the range the smallest design already meets the target: SAS
        // reports its lower search bound, rounded up to an executable total
        // (N=2 one sample, 4 balanced, 3 for weights 1:2; 2026-11-29 runs).
        if (result.status != .converged and result.status != .target_below_range) return proc.failGap(cx.diags, s.line, "PROC POWER: sample-size inversion did not converge ({s})", .{@tagName(result.status)});
        if (s.nfractional) {
            fractional = result.x;
            n = @ceil(result.x);
        } else n = d.executable(result.x);
        power = d.power(n);
    }
    if (!std.math.isFinite(power)) return proc.failGap(cx.diags, s.line, "PROC POWER: exact power is outside the implemented numerical domain", .{});
    return .{ .sample_size = n, .power = power, .fractional = fractional };
}
/// An option used more than once extends its scenario list (SAS 9.4 runs:
/// `mean=8 mean=9` gives two scenarios); a missing result indicator cannot
/// be repeated or combined.
fn extend(cx: proc.ProcCtx, line: usize, grid: *lists.Grid, dimension: lists.Dimension, seen: bool, values: []const ?f64) diag.Error!void {
    const j = @intFromEnum(dimension);
    if (!seen) {
        grid.axes[j] = values;
        return;
    }
    const old = grid.axes[j];
    if (old[0] == null or values[0] == null) return invalid(cx, line, "Missing value cannot be supplied for an option when the option is used more than once");
    if (old.len + values.len > lists.maximum_scenarios) return proc.failGap(cx.diags, line, "PROC POWER: scenario list exceeds the implemented size limit", .{});
    grid.axes[j] = try std.mem.concat(cx.arena, ?f64, &.{ old, values });
}
/// GROUPMEANS= / GROUPWEIGHTS=: matched groups tabulate both members; a
/// crossed specification leaves each member an ordinary list.
fn group(cx: proc.ProcCtx, t: []const lex.Token, i: *usize, line: usize, grid: *lists.Grid, first: lists.Dimension, second: lists.Dimension, seen: bool, comptime option: []const u8) diag.Error!void {
    if (!at(t, i.*, .lparen) and !(at(t, i.*, .number) or at(t, i.*, .minus) or at(t, i.*, .plus) or at(t, i.*, .dot))) return invalid(cx, line, "expected a grouped number list");
    const g = lists.groups(cx, t, i) catch |e| {
        _ = cx.diags.fail(error.ParseError, line, "PROC POWER: The " ++ option ++ " option must contain exactly 2 groups.", .{}) catch {};
        return e;
    };
    for (g.first) |v| if (v == null) return invalid(cx, line, "group values must be nonmissing");
    for (g.second) |v| if (v == null) return invalid(cx, line, "group values must be nonmissing");
    const a = @intFromEnum(first);
    const b = @intFromEnum(second);
    if (seen) {
        // SAS 9.4 (2026-11-29 runs): repeated matched groups extend the list;
        // a repeated crossing or a mixture of the two forms is an error.
        if (g.matched != (grid.link[a] != null)) return invalid(cx, line, "The two varieties of the " ++ option ++ " option cannot be used simultaneously");
        if (!g.matched) return invalid(cx, line, "The " ++ option ++ " option must contain exactly 2 groups");
        grid.axes[a] = try std.mem.concat(cx.arena, ?f64, &.{ grid.axes[a], g.first });
        grid.axes[b] = try std.mem.concat(cx.arena, ?f64, &.{ grid.axes[b], g.second });
    } else {
        grid.axes[a] = g.first;
        grid.axes[b] = g.second;
        if (g.matched) grid.link[a] = b;
    }
    if (grid.link[a] != null and grid.axes[a].len > 1) {
        grid.column[a] = true;
        grid.column[b] = true;
    }
}
pub fn run(cx: proc.ProcCtx, out: *std.ArrayList(u8), t: []const lex.Token) diag.Error!void {
    var i: usize = 2;
    const options = try declaration(cx, t, &i);
    // SAS 9.4 accepts a step without analysis statements silently (no
    // listing, no message; 2026-11-29 run of `proc power; run;`).
    while (i < t.len and !at(t, i, .eof)) {
        if (at(t, i, .semicolon)) {
            i += 1;
            continue;
        }
        if (kw(t, i, "run") or kw(t, i, "quit")) break;
        if (at(t, i, .name) and parser.isMidStepSkippable(t[i].text)) {
            const start = i;
            while (i < t.len and !at(t, i, .semicolon) and !at(t, i, .eof)) i += 1;
            try parser.noteUnexecuted(cx.diags, t[start..i]);
            if (at(t, i, .semicolon)) i += 1;
            continue;
        }
        if (!kw(t, i, "twosamplemeans") and !kw(t, i, "onesamplemeans")) {
            if (listed(t[i].text, &.{ "coxreg", "custom", "logistic", "multreg", "onecorr", "onesamplefreq", "onesamplemeans", "onewayanova", "pairedfreq", "pairedmeans", "plot", "twosamplefreq", "twosamplesurvival", "twosamplewilcoxon" })) return proc.failGap(cx.diags, t[i].line, "PROC POWER: statement {s} is not implemented", .{t[i].text});
            return invalid(cx, t[i].line, "unknown analysis statement");
        }
        var s: Scenario = .{ .kind = if (kw(t, i, "onesamplemeans")) .one_sample else .two_sample, .line = t[i].line };
        var grid: lists.Grid = .{};
        var seen = [_]bool{false} ** lists.dimension_count;
        var meandiff_seen = false;
        i += 1;
        while (i < t.len and !at(t, i, .semicolon) and !at(t, i, .eof)) {
            if (!at(t, i, .name)) {
                if (at(t, i, .comma)) return proc.failGap(cx.diags, t[i].line, "PROC POWER: comma-separated scenario lists are not implemented", .{});
                return invalid(cx, t[i].line, "unexpected analysis token");
            }
            const name = t[i].text;
            const line = t[i].line;
            i += 1;
            if (eq(name, "test") and !at(t, i, .eq)) continue;
            if (eq(name, "nfractional") or eq(name, "nfrac")) {
                if (at(t, i, .eq)) return invalid(cx, line, "NFRACTIONAL takes no value");
                s.nfractional = true;
                continue;
            }
            if (!at(t, i, .eq)) {
                if (unsupportedOption(s.kind, name)) return proc.failGap(cx.diags, line, "PROC POWER: option {s} is not implemented", .{name});
                return invalid(cx, line, "expected option=value");
            }
            i += 1;
            if (eq(name, "test") or eq(name, "dist")) {
                const choices = try lists.keywords(cx, t, &i);
                const implemented = if (eq(name, "test")) (if (s.kind == .one_sample) "t" else "diff") else "normal";
                for (choices) |choice| if (!eq(choice, implemented)) {
                    if (listed(choice, if (eq(name, "test")) (if (s.kind == .one_sample) &.{"equiv"} else &.{ "diff_satt", "equiv_diff", "equiv_ratio", "ratio" }) else &.{"lognormal"})) return proc.failGap(cx.diags, line, "PROC POWER: only the default normal two-sided t test is implemented", .{});
                    return invalid(cx, line, "unknown TEST or DIST value");
                };
                if (choices.len > 1) return proc.failGap(cx.diags, line, "PROC POWER: multiple TEST or DIST analyses are not implemented", .{});
                continue;
            }
            if (s.kind == .two_sample and (eq(name, "groupmeans") or eq(name, "gmeans"))) {
                if (meandiff_seen) return invalid(cx, line, "The GROUPMEANS and MEANDIFF options cannot be used simultaneously");
                try group(cx, t, &i, line, &grid, .mean1, .effect, s.group_means, "GROUPMEANS");
                s.group_means = true;
                s.effect_seen = true;
                continue;
            }
            if (s.kind == .two_sample and (eq(name, "groupweights") or eq(name, "gweights"))) {
                try group(cx, t, &i, line, &grid, .weight1, .weight2, s.weights_explicit, "GROUPWEIGHTS");
                s.weights_explicit = true;
                continue;
            }
            const mean_option = if (s.kind == .one_sample) "mean" else "meandiff";
            const null_option = if (s.kind == .one_sample) "nullmean" else "nulldiff";
            const null_alias = if (s.kind == .one_sample) "nullm" else "nulld";
            if (!eq(name, mean_option) and !eq(name, "stddev") and !eq(name, "std") and !eq(name, "alpha") and !eq(name, "power") and !eq(name, "ntotal") and !eq(name, "sides") and !eq(name, null_option) and !eq(name, null_alias)) {
                if (unsupportedOption(s.kind, name)) return proc.failGap(cx.diags, line, "PROC POWER: option {s} is not implemented", .{name});
                return invalid(cx, line, "unknown mean-analysis option");
            }
            if (eq(name, "sides")) {
                const choices = try lists.keywords(cx, t, &i);
                const values = try cx.arena.alloc(?f64, choices.len);
                for (choices, 0..) |choice, j| {
                    if (!listed(choice, &.{ "1", "2", "u", "l" })) return invalid(cx, line, "invalid SIDES value");
                    if (!eq(choice, "2")) return proc.failGap(cx.diags, line, "PROC POWER: only SIDES=2 is implemented", .{});
                    values[j] = 2;
                }
                try extend(cx, line, &grid, .sides, s.sides_explicit, values);
                s.sides_explicit = true;
                continue;
            }
            const values = try lists.numbers(cx, t, &i);
            var dimension: lists.Dimension = undefined;
            if (eq(name, mean_option)) {
                if (s.group_means) return invalid(cx, line, "The GROUPMEANS and MEANDIFF options cannot be used simultaneously");
                meandiff_seen = true;
                s.effect_seen = true;
                dimension = .effect;
            } else if (eq(name, "stddev") or eq(name, "std")) {
                s.sigma_seen = true;
                dimension = .sigma;
            } else if (eq(name, "alpha")) {
                if (values[0] == null) return proc.failGap(cx.diags, line, "PROC POWER: solving for ALPHA is not implemented", .{});
                s.alpha_explicit = true;
                dimension = .alpha;
            } else if (eq(name, "power")) {
                s.power_seen = true;
                dimension = .power;
            } else if (eq(name, "ntotal")) {
                s.n_seen = true;
                dimension = .n;
            } else {
                if (values[0] == null) return invalid(cx, line, "null mean or difference must be nonmissing");
                s.null_explicit = true;
                dimension = .null_value;
            }
            try extend(cx, line, &grid, dimension, seen[@intFromEnum(dimension)], values);
            seen[@intFromEnum(dimension)] = true;
        }
        if (!at(t, i, .semicolon)) return invalid(cx, 0, "missing statement semicolon");
        i += 1;
        const count = try grid.size(cx);
        const scenarios = try cx.arena.alloc(Scenario, count);
        const results = try cx.arena.alloc(Result, count);
        for (0..count) |j| {
            const row = grid.row(j);
            var scenario = s;
            scenario.null_difference = row[@intFromEnum(lists.Dimension.null_value)].?;
            scenario.alpha = row[@intFromEnum(lists.Dimension.alpha)].?;
            scenario.mean1 = row[@intFromEnum(lists.Dimension.mean1)];
            scenario.difference = row[@intFromEnum(lists.Dimension.effect)];
            scenario.sigma = row[@intFromEnum(lists.Dimension.sigma)];
            scenario.weight1 = row[@intFromEnum(lists.Dimension.weight1)].?;
            scenario.weight2 = row[@intFromEnum(lists.Dimension.weight2)].?;
            scenario.n = row[@intFromEnum(lists.Dimension.n)];
            scenario.power = row[@intFromEnum(lists.Dimension.power)];
            scenarios[j] = scenario;
            results[j] = try compute(cx, scenario);
        }
        if (!options.plotonly) try render.listing(cx, out, scenarios, results, grid);
    }
}

test "STAT-COMMON-018 unsupported options and invalid inputs remain captured diagnostics" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var lib = @import("../exec.zig").Library.init(a);
    for ([_][]const u8{
        "proc power; twosamplemeans meandiff=2 stddev=0 power=. ntotal=100; run;",
        "proc power; twosamplemeans meandiff=2 stddev=3 power=. ntotal=.; run;",
        "proc power; twosamplemeans meandiff=2 stddev=3 power=. ntotal=100 sides=1; run;",
        "proc power; twosamplemeans meandiff=2 stddev=3 power=. ntotal=100 groupweights=(1 2); run;",
        "proc power; twosamplemeans meandif=2 stddev=3 power=. ntotal=100; run;",
        "proc power; twosampelmeans; run;",
        "proc power; twosamplemeans test=typo meandiff=2 stddev=3 power=. ntotal=100; run;",
        "proc power; twosamplemeans meandiff=0 stddev=3 power=0.01 ntotal=.; run;",
    }, 0..) |source, index| {
        diag.resetGap();
        defer diag.resetGap();
        var diagnostics = diag.Diagnostics.init(a);
        var out: std.ArrayList(u8) = .empty;
        const tokens = try lex.tokenize(a, source, &diagnostics);
        const result = run(.{ .arena = a, .lib = &lib, .diags = &diagnostics }, &out, tokens);
        try std.testing.expectError(error.ParseError, result);
        try std.testing.expect(diagnostics.list.items.len > 0);
        // Index 0 (STDDEV=0) and 7 (zero effect) are degenerate scenarios that
        // SAS 9.4 tabulates with a WARNING (2026-11-29 runs): unimplemented, not user errors.
        try std.testing.expectEqual(@as(u8, if (index == 0 or index == 2 or index == 3 or index == 7) 2 else 1), diag.exitCode(diag.gapHit(), diagnostics.hasErrors()));
        try std.testing.expectEqual(@as(usize, 0), out.items.len);
    }
}

test "STAT-POWER-001 declarations default to listing and PLOTONLY only suppresses presentation" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var lib = @import("../exec.zig").Library.init(a);
    var diagnostics = diag.Diagnostics.init(a);
    const cx: proc.ProcCtx = .{ .arena = a, .lib = &lib, .diags = &diagnostics };
    for ([_][]const u8{ "proc power;", "proc power plotonly;", "proc power PlOtOnLy plotonly;" }, 0..) |source, index| {
        const tokens = try lex.tokenize(a, source, &diagnostics);
        var i: usize = 2;
        const options = try declaration(cx, tokens, &i);
        try std.testing.expectEqual(index != 0, options.plotonly);
        try std.testing.expect(at(tokens, i, .eof));
    }
    const body = "twosamplemeans test meandiff=2 stddev=3 ntotal=100 power=.; run;";
    var shown: std.ArrayList(u8) = .empty;
    var hidden: std.ArrayList(u8) = .empty;
    try run(cx, &shown, try lex.tokenize(a, try std.fmt.allocPrint(a, "proc power; {s}", .{body}), &diagnostics));
    try run(cx, &hidden, try lex.tokenize(a, try std.fmt.allocPrint(a, "proc power plotonly; {s}", .{body}), &diagnostics));
    try std.testing.expect(shown.items.len > 0);
    try std.testing.expectEqual(@as(usize, 0), hidden.items.len);
    try std.testing.expectEqual(@as(usize, 0), diagnostics.list.items.len);
    // A default analysis never reads the latest dataset, even when it has a
    // missing observation and no variable matching any scenario parameter.
    var input = @import("../dataset.zig").Dataset.init(a, "irrelevant");
    _ = try input.addColumn("unrelated", .num);
    try input.appendRow(&.{@import("../value.zig").Value.missing});
    try lib.put("irrelevant", &input);
    var again: std.ArrayList(u8) = .empty;
    try run(cx, &again, try lex.tokenize(a, try std.fmt.allocPrint(a, "proc power; {s}", .{body}), &diagnostics));
    try std.testing.expectEqualStrings(shown.items, again.items);
    const numeric = try compute(cx, .{ .difference = 2, .sigma = 3, .power_seen = true, .n_seen = true, .n = 100 });
    try std.testing.expectEqual(@as(f64, 100), numeric.sample_size);
    try std.testing.expect(@abs(numeric.power - 0.910) < 0.0005);
}

test "STAT-POWER-001 prerequisites and locations stay visible under PLOTONLY" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var lib = @import("../exec.zig").Library.init(a);
    const Case = struct { source: []const u8, line: usize, code: u8 };
    for ([_]Case{
        .{ .source = "proc power\n data=missing; run;", .line = 2, .code = 1 },
        .{ .source = "proc power plotonly;\n twosamplemeans meandiff=2 stddev=. ntotal=100 power=.; run;", .line = 2, .code = 1 },
        .{ .source = "proc power plotonly;\n onewayanova test=overall; run;", .line = 2, .code = 2 },
        .{ .source = "proc power plotonly;\n twosamplemeans meandiff=2 stddev=3 ntotal=100 power=.;\n plot x=n; run;", .line = 3, .code = 2 },
    }) |case| {
        diag.resetGap();
        defer diag.resetGap();
        var diagnostics = diag.Diagnostics.init(a);
        var out: std.ArrayList(u8) = .empty;
        const tokens = try lex.tokenize(a, case.source, &diagnostics);
        try std.testing.expectError(error.ParseError, run(.{ .arena = a, .lib = &lib, .diags = &diagnostics }, &out, tokens));
        try std.testing.expectEqual(case.code, diag.exitCode(diag.gapHit(), diagnostics.hasErrors()));
        try std.testing.expectEqual(case.line, diagnostics.list.items[0].line);
        try std.testing.expectEqual(@as(usize, 0), out.items.len);
    }
}

test "STAT-POWER-001 multiple analyses and mid-step inert globals preserve boundaries" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var lib = @import("../exec.zig").Library.init(a);
    var diagnostics = diag.Diagnostics.init(a);
    var out: std.ArrayList(u8) = .empty;
    const tokens = try lex.tokenize(a, "proc power; goptions reset=all; twosamplemeans meandiff=2 stddev=3 ntotal=100 power=.; dm 'log;clear'; twosamplemeans meandiff=2 stddev=3 ntotal=100 power=.; run;", &diagnostics);
    try run(.{ .arena = a, .lib = &lib, .diags = &diagnostics }, &out, tokens);
    try std.testing.expectEqual(@as(usize, 2), std.mem.count(u8, out.items, "The POWER Procedure"));
    try std.testing.expectEqual(@as(usize, 0), diagnostics.list.items.len);
}

test "STAT-POWER-002 one-sample default agrees with explicit settings and remains distinct from two-sample" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var lib = @import("../exec.zig").Library.init(a);
    var diagnostics = diag.Diagnostics.init(a);
    const cx: proc.ProcCtx = .{ .arena = a, .lib = &lib, .diags = &diagnostics };
    const original = try compute(cx, .{ .kind = .one_sample, .difference = 8, .sigma = 40, .power_seen = true, .n_seen = true, .n = 150 });
    const shifted = try compute(cx, .{ .kind = .one_sample, .difference = 12, .null_difference = 4, .sigma = 40, .power_seen = true, .n_seen = true, .n = 150 });
    try std.testing.expectEqual(original, shifted);
    var out: std.ArrayList(u8) = .empty;
    try run(cx, &out, try lex.tokenize(a, "proc power; onesamplemeans test=t dist=normal mean=8 stddev=40 ntotal=150 power=. sides=2 nullmean=0 alpha=.05; run;", &diagnostics));
    try std.testing.expect(std.mem.indexOf(u8, out.items, "One-Sample t Test for Mean") != null);
    try std.testing.expect(std.mem.indexOf(u8, out.items, "0.682") != null);
    try std.testing.expect(std.mem.indexOf(u8, out.items, "Group 1 Weight") == null);
    try std.testing.expectEqual(@as(usize, 0), diagnostics.list.items.len);
    const cases = [_][]const u8{
        "proc power; onesamplemeans meandiff=8 stddev=40 ntotal=150 power=.; run;",
        "proc power; twosamplemeans mean=8 stddev=40 ntotal=150 power=.; run;",
        "proc power; onesamplemeans test=diff mean=8 stddev=40 ntotal=150 power=.; run;",
    };
    for (cases) |source| {
        diag.resetGap();
        defer diag.resetGap();
        var bad = diag.Diagnostics.init(a);
        var rejected: std.ArrayList(u8) = .empty;
        try std.testing.expectError(error.ParseError, run(.{ .arena = a, .lib = &lib, .diags = &bad }, &rejected, try lex.tokenize(a, source, &bad)));
        try std.testing.expectEqual(@as(u8, 1), diag.exitCode(diag.gapHit(), bad.hasErrors()));
    }
}

test "STAT-POWER-002 valid missing effect and scale solutions remain unsupported not user errors" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var lib = @import("../exec.zig").Library.init(a);
    for ([_][]const u8{
        "proc power; onesamplemeans mean=. stddev=40 ntotal=150 power=.8; run;",
        "proc power; onesamplemeans mean=8 stddev=. ntotal=150 power=.8; run;",
        "proc power; twosamplemeans meandiff=. stddev=40 ntotal=150 power=.8; run;",
    }) |source| {
        diag.resetGap();
        defer diag.resetGap();
        var diagnostics = diag.Diagnostics.init(a);
        var out: std.ArrayList(u8) = .empty;
        try std.testing.expectError(error.ParseError, run(.{ .arena = a, .lib = &lib, .diags = &diagnostics }, &out, try lex.tokenize(a, source, &diagnostics)));
        try std.testing.expectEqual(@as(u8, 2), diag.exitCode(diag.gapHit(), diagnostics.hasErrors()));
        try std.testing.expectEqual(@as(usize, 0), out.items.len);
    }
}

test "STAT-POWER-008 cross-product scenario listing uses complete independent reference rows" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var lib = @import("../exec.zig").Library.init(a);
    var diagnostics = diag.Diagnostics.init(a);
    var out: std.ArrayList(u8) = .empty;
    // Equivalent scalar scenarios and row order from S154 physical p.7738.
    const source = "proc power; onesamplemeans mean=5 10 ntotal=150 stddev=30 50 power=.; run;";
    try run(.{ .arena = a, .lib = &lib, .diags = &diagnostics }, &out, try lex.tokenize(a, source, &diagnostics));
    const expected = "The POWER Procedure One-Sample t Test for Mean Fixed Scenario Elements Distribution Normal Method Exact Total Sample Size 150 Number of Sides 2 Null Mean 0 Alpha 0.05 Computed Power Std Index Mean Dev Power 1 5 30 0.527 2 5 50 0.229 3 10 30 0.982 4 10 50 0.682";
    var actual = std.mem.tokenizeAny(u8, out.items, " \r\n\t");
    var reference = std.mem.tokenizeAny(u8, expected, " \r\n\t");
    while (reference.next()) |word| try std.testing.expectEqualStrings(word, actual.next() orelse return error.TestUnexpectedResult);
    try std.testing.expect(actual.next() == null);
    try std.testing.expectEqual(@as(usize, 0), diagnostics.list.items.len);
    var range: std.ArrayList(u8) = .empty;
    try run(.{ .arena = a, .lib = &lib, .diags = &diagnostics }, &range, try lex.tokenize(a, "proc power; onesamplemeans stddev=30 50 mean=5 to 10 by 5 ntotal=150 power=.; run;", &diagnostics));
    try std.testing.expectEqualStrings(out.items, range.items);
}

test "STAT-POWER-008 unsupported keyword members cannot silently run a supported subset" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var lib = @import("../exec.zig").Library.init(a);
    const Case = struct { options: []const u8, code: u8 };
    for ([_]Case{ .{ .options = "sides=2 U", .code = 2 }, .{ .options = "test=t equiv", .code = 2 }, .{ .options = "dist=normal lognormal", .code = 2 }, .{ .options = "sides=2 typo", .code = 1 }, .{ .options = "dist=normal typo", .code = 1 }, .{ .options = "ntotal=100 .", .code = 1 }, .{ .options = "dist=normal outputorder=syntax", .code = 2 } }) |c| {
        diag.resetGap();
        defer diag.resetGap();
        var diagnostics = diag.Diagnostics.init(a);
        var out: std.ArrayList(u8) = .empty;
        const source = try std.fmt.allocPrint(a, "proc power; onesamplemeans mean=5 stddev=30 ntotal=100 power=. {s}; run;", .{c.options});
        try std.testing.expectError(error.ParseError, run(.{ .arena = a, .lib = &lib, .diags = &diagnostics }, &out, try lex.tokenize(a, source, &diagnostics)));
        try std.testing.expectEqual(c.code, diag.exitCode(diag.gapHit(), diagnostics.hasErrors()));
        try std.testing.expectEqual(@as(usize, 0), out.items.len);
    }
}

fn runSource(a: std.mem.Allocator, lib: anytype, source: []const u8, out: *std.ArrayList(u8), diagnostics: *diag.Diagnostics) diag.Error!void {
    return run(.{ .arena = a, .lib = lib, .diags = diagnostics }, out, try lex.tokenize(a, source, diagnostics));
}
fn expectWords(expected: []const u8, actual_text: []const u8) !void {
    var actual = std.mem.tokenizeAny(u8, actual_text, " \r\n\t");
    var reference = std.mem.tokenizeAny(u8, expected, " \r\n\t");
    while (reference.next()) |word| try std.testing.expectEqualStrings(word, actual.next() orelse return error.TestUnexpectedResult);
    try std.testing.expect(actual.next() == null);
}

test "STAT-POWER-001 empty step, repeated options and undocumented procedure options follow SAS" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var lib = @import("../exec.zig").Library.init(a);
    // SAS 9.4 (2026-11-29 runs): a step without analysis statements, with or
    // without PLOTONLY, is silent and successful.
    for ([_][]const u8{ "proc power; run;", "proc power plotonly; run;", "proc power plotonly plotonly;" }) |source| {
        var diagnostics = diag.Diagnostics.init(a);
        var out: std.ArrayList(u8) = .empty;
        try runSource(a, &lib, source, &out, &diagnostics);
        try std.testing.expectEqual(@as(usize, 0), out.items.len);
        try std.testing.expectEqual(@as(usize, 0), diagnostics.list.items.len);
    }
    // A repeated option extends its scenario list (SAS listing of
    // `mean=8 mean=9`: powers 0.682 and 0.782).
    var diagnostics = diag.Diagnostics.init(a);
    var out: std.ArrayList(u8) = .empty;
    try runSource(a, &lib, "proc power; onesamplemeans mean=8 mean=9 stddev=40 ntotal=150 power=.; run;", &out, &diagnostics);
    try expectWords("The POWER Procedure One-Sample t Test for Mean Fixed Scenario Elements Distribution Normal Method Exact Standard Deviation 40 Total Sample Size 150 Number of Sides 2 Null Mean 0 Alpha 0.05 Computed Power Index Mean Power 1 8 0.682 2 9 0.782", out.items);
    const Case = struct { source: []const u8, code: u8 };
    for ([_]Case{
        .{ .source = "proc power; onesamplemeans mean=8 stddev=30 ntotal=100 power=. power=.; run;", .code = 1 },
        .{ .source = "proc power; onesamplemeans mean=8 stddev=30 ntotal=100 power=. power=.9; run;", .code = 1 },
        .{ .source = "proc power; onesamplemeans mean=8 stddev=40 ntotal=150 power=.8; run;", .code = 1 },
        .{ .source = "proc power; onesamplemeans mean=8 stddev=40 ntotal=. power=.; run;", .code = 1 },
        .{ .source = "proc power; onesamplemeans mean=8 stddev=40 ntotal=150; run;", .code = 1 },
        .{ .source = "proc power data=sashelp.class; onesamplemeans mean=8 stddev=40 ntotal=150 power=.; run;", .code = 1 },
        .{ .source = "proc power; onesamplemeans nfractional=1 mean=8 stddev=40 ntotal=150 power=.; run;", .code = 1 },
        .{ .source = "proc power; onesamplemeans groupmeans=(1 2) stddev=40 ntotal=150 power=.; run;", .code = 1 },
        .{ .source = "proc power gout=work.g; onesamplemeans mean=8 stddev=40 ntotal=150 power=.; run;", .code = 2 },
        .{ .source = "proc power annotate=a; onesamplemeans mean=8 stddev=40 ntotal=150 power=.; run;", .code = 2 },
        .{ .source = "proc power; onesamplemeans mean=8 stddev=40 ntotal=150 power=.; plot x=n min=100 max=200; run;", .code = 2 },
        .{ .source = "proc power; onesamplemeans mean=8 stddev=40 ntotal=10.5 power=.; run;", .code = 2 },
    }) |c| {
        diag.resetGap();
        defer diag.resetGap();
        var bad = diag.Diagnostics.init(a);
        var rejected: std.ArrayList(u8) = .empty;
        try std.testing.expectError(error.ParseError, runSource(a, &lib, c.source, &rejected, &bad));
        try std.testing.expectEqual(c.code, diag.exitCode(diag.gapHit(), bad.hasErrors()));
    }
}

test "STAT-POWER-001 grouped means and weights: declarations, conflicts and allocation prerequisites" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var lib = @import("../exec.zig").Library.init(a);
    var diagnostics = diag.Diagnostics.init(a);
    const cx: proc.ProcCtx = .{ .arena = a, .lib = &lib, .diags = &diagnostics };
    // Group means enter only through their difference; aliases are accepted.
    const by_groups = try compute(cx, .{ .group_means = true, .mean1 = 13, .difference = 14, .sigma = 1.2, .power_seen = true, .n_seen = true, .n = 30, .weight2 = 2 });
    const by_difference = try compute(cx, .{ .difference = -1, .sigma = 1.2, .power_seen = true, .n_seen = true, .n = 30, .weight1 = 2, .weight2 = 4 });
    try std.testing.expectApproxEqAbs(by_groups.power, by_difference.power, 1e-14);
    try std.testing.expect(@abs(by_groups.power - 0.547) < 0.0005); // SAS 9.4 listing
    var alias: std.ArrayList(u8) = .empty;
    var full: std.ArrayList(u8) = .empty;
    try runSource(a, &lib, "proc power; twosamplemeans gmeans=(13 14) std=1.2 gweights=(1 2) ntotal=30 power=. nfrac; run;", &alias, &diagnostics);
    try runSource(a, &lib, "proc power; twosamplemeans nfractional groupmeans=(13 14) stddev=1.2 groupweights=(1 2) ntotal=30 power=.; run;", &full, &diagnostics);
    try std.testing.expectEqualStrings(full.items, alias.items);
    try std.testing.expectEqual(@as(usize, 0), diagnostics.list.items.len);
    const Case = struct { options: []const u8, code: u8 };
    for ([_]Case{
        // SAS: "The GROUPMEANS and MEANDIFF options cannot be used simultaneously."
        .{ .options = "groupmeans=(13 14) meandiff=1 ntotal=30", .code = 1 },
        .{ .options = "meandiff=1 groupmeans=(13 14) ntotal=30", .code = 1 },
        // SAS: "The GROUPWEIGHTS option must contain exactly 2 groups."
        .{ .options = "meandiff=1 groupweights=1 2 ntotal=30", .code = 1 },
        .{ .options = "groupmeans=13 14 ntotal=30", .code = 1 },
        .{ .options = "groupmeans=(13 14 15) ntotal=30", .code = 1 },
        .{ .options = "groupmeans=(13) ntotal=30", .code = 1 },
        .{ .options = "meandiff=1 groupweights=1 | 2 | 3 ntotal=30", .code = 1 },
        // SAS: "The parameter value -1 is less than the minimum allowed value of 0."
        .{ .options = "meandiff=1 groupweights=(-1 2) ntotal=30", .code = 1 },
        // SAS: "Group weights must be integers, unless the NFRACTIONAL option is used."
        .{ .options = "meandiff=1 groupweights=(0.5 1.5) ntotal=30", .code = 1 },
        // SAS prints an Invalid input row with a WARNING (STAT-POWER-016).
        .{ .options = "meandiff=1 groupweights=(0 1) ntotal=30", .code = 2 },
        .{ .options = "meandiff=1 ntotal=2", .code = 2 },
        .{ .options = "meandiff=1 stddev=0 ntotal=30", .code = 2 },
        // Valid SAS that needs the nominal/actual sample-size adjustment.
        .{ .options = "meandiff=1 groupweights=(1 2) ntotal=31", .code = 2 },
        .{ .options = "meandiff=1 ntotal=31", .code = 2 },
        .{ .options = "meandiff=1 ntotal=30.5", .code = 2 },
        // SAS: "The GROUPMEANS option must contain exactly 2 groups." and
        // "The two varieties of the GROUPMEANS option cannot be used simultaneously."
        .{ .options = "groupmeans=13 | 14 groupmeans=13 | 15 ntotal=30", .code = 1 },
        .{ .options = "groupmeans=(13 14) groupmeans=12 | 15 16 ntotal=30", .code = 1 },
        .{ .options = "meandiff=1 groupweights=1 | 2 groupweights=(1 3) ntotal=30", .code = 1 },
        .{ .options = "meandiff=1 groupns=(10 20) ntotal=30", .code = 2 },
        .{ .options = "meandiff=1 npergroup=15 ntotal=30", .code = 2 },
    }) |c| {
        diag.resetGap();
        defer diag.resetGap();
        var bad = diag.Diagnostics.init(a);
        var rejected: std.ArrayList(u8) = .empty;
        const source = try std.fmt.allocPrint(a, "proc power; twosamplemeans {s} stddev=1.2 power=.; run;", .{c.options});
        try std.testing.expectError(error.ParseError, runSource(a, &lib, source, &rejected, &bad));
        try std.testing.expectEqual(c.code, diag.exitCode(diag.gapHit(), bad.hasErrors()));
        try std.testing.expectEqual(@as(usize, 0), rejected.items.len);
    }
}

test "STAT-POWER-002 inverse totals respect allocation multiples and NFRACTIONAL reports the unrounded solution" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var lib = @import("../exec.zig").Library.init(a);
    var diagnostics = diag.Diagnostics.init(a);
    const cx: proc.ProcCtx = .{ .arena = a, .lib = &lib, .diags = &diagnostics };
    // SAS 15.4 reference listing rows (weights 1:2, difference 1, sigma 1.2).
    const whole = try compute(cx, .{ .difference = 1, .sigma = 1.2, .power_seen = true, .n_seen = true, .power = 0.9, .weight2 = 2 });
    try std.testing.expectEqual(@as(f64, 72), whole.sample_size);
    try std.testing.expect(whole.fractional == null);
    try std.testing.expect(@abs(whole.power - 0.908) < 0.0005);
    const fractional = try compute(cx, .{ .difference = 1, .sigma = 1.2, .power_seen = true, .n_seen = true, .power = 0.9, .weight2 = 2, .nfractional = true });
    try std.testing.expectEqual(@as(f64, 71), fractional.sample_size);
    try std.testing.expect(@abs(fractional.fractional.? - 70.065711) < 5e-7);
    try std.testing.expect(@abs(fractional.power - 0.904) < 0.0005);
    // Substituting the solution back meets the nominal power; one step less does not.
    const d: means.Design = .{ .difference = 1, .sigma = 1.2, .weight1 = 1.0 / 3.0, .multiple = 3 };
    try std.testing.expectApproxEqAbs(@as(f64, 0.9), d.power(fractional.fractional.?), 1e-9);
    try std.testing.expect(d.power(72) >= 0.9 and d.power(69) < 0.9);
    // Reduced weights: (2 4) allocates like (1 2) (SAS 9.4: N=72, power 0.908).
    const reduced = try compute(cx, .{ .difference = 1, .sigma = 1.2, .power_seen = true, .n_seen = true, .power = 0.9, .weight1 = 2, .weight2 = 4 });
    try std.testing.expectEqual(whole, reduced);
    // NFRACTIONAL admits non-integer weights and totals (SAS 9.4: 82.665772 -> 83; N=31.5 -> 0.569).
    const real = try compute(cx, .{ .difference = 1, .sigma = 1.2, .power_seen = true, .n_seen = true, .power = 0.9, .weight1 = 0.5, .weight2 = 1.5, .nfractional = true });
    try std.testing.expectEqual(@as(f64, 83), real.sample_size);
    try std.testing.expect(@abs(real.fractional.? - 82.665772) < 5e-7);
    const forward = try compute(cx, .{ .difference = 1, .sigma = 1.2, .power_seen = true, .n_seen = true, .n = 31.5, .weight2 = 2, .nfractional = true });
    try std.testing.expect(@abs(forward.power - 0.569) < 0.0005);
    // The smallest design already exceeds the target: SAS 9.4 reports N=2
    // (one sample), 4 (balanced), 3 (weights 1:2), and under NFRACTIONAL its
    // search bounds 1.900000 and 2.900000.
    const one = try compute(cx, .{ .kind = .one_sample, .difference = 100, .sigma = 1, .power_seen = true, .n_seen = true, .power = 0.9 });
    try std.testing.expectEqual(@as(f64, 2), one.sample_size);
    const balanced = try compute(cx, .{ .difference = 100, .sigma = 1, .power_seen = true, .n_seen = true, .power = 0.9 });
    try std.testing.expectEqual(@as(f64, 4), balanced.sample_size);
    const thirds = try compute(cx, .{ .difference = 100, .sigma = 1, .power_seen = true, .n_seen = true, .power = 0.9, .weight2 = 2 });
    try std.testing.expectEqual(@as(f64, 3), thirds.sample_size);
    const bound = try compute(cx, .{ .difference = 100, .sigma = 1, .power_seen = true, .n_seen = true, .power = 0.9, .nfractional = true });
    try std.testing.expectEqual(@as(f64, 2.9), bound.fractional.?);
    try std.testing.expectEqual(@as(f64, 3), bound.sample_size);
    // A genuine root between the bound and the smallest balanced design
    // (SAS 9.4: 3.525771, ceiling 4, power 0.993; whole N=4).
    const small = try compute(cx, .{ .difference = 10, .sigma = 1, .power_seen = true, .n_seen = true, .power = 0.9, .nfractional = true });
    try std.testing.expect(@abs(small.fractional.? - 3.525771) < 5e-7);
    try std.testing.expect(@abs(small.power - 0.993) < 0.0005);
    try std.testing.expectEqual(@as(usize, 0), diagnostics.list.items.len);
}
