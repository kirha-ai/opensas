//! PROC PLAN (SAS/STAT 15.4 Chapter 93, physical pp.7583-7600): the PROC
//! PLAN statement (SEED=, ORDERED), FACTORS selections RANDOM / ORDERED /
//! CYCLIC, TREATMENTS with ORDERED / CYCLIC selections, and OUTPUT OUT= with
//! an optional DATA= randomized through the last plan.
//!
//! The random stream is SAS's classic RANUNI generator (x <- 397204094 x mod
//! 2^31-1, u = x/(2^31-1)), established by SAS 9.4 runs: the NOTE end seeds
//! after 12 (Unit=12), 9 (a=3 b=2), 5 (t=5 of 15) and 1 (a=1) steps equal the
//! generator's states. A RANDOM selection of m of n is the forward
//! Fisher-Yates pass j = i + floor(u (n - i)), i = 0..m-1, one draw per
//! position. Nested factors draw depth first: position i of an outer factor
//! is drawn just before the whole subtree under it (seed=12345 a=3 b=2 gives
//! 2 1 3 with b = 2 1 / 1 2 / 2 1, which an all-outer-first order does not).
//! Everything else (PERM, COMB, random TREATMENTS, value settings,
//! interactive RUN groups) is a D-009 gap raised before any output.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const lex = @import("../lexer.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Value = @import("../value.zig").Value;
const fns = @import("../functions.zig");
const A = std.mem.Allocator;
const eq = std.ascii.eqlIgnoreCase;
const Out = std.ArrayList(u8);

pub const Kind = enum { random, ordered, cyclic };

pub const Factor = struct {
    name: []const u8,
    m: usize,
    n: usize,
    kind: Kind,
    /// CYCLIC initial block (m values) and increment.
    block: []const usize = &.{},
    inc: usize = 1,
    /// CYCLIC: how many selections have been generated so far.
    count: usize = 0,
};

pub const Spec = struct {
    seed: i64,
    ordered: bool = false,
    /// One FACTORS statement per plan, in order (verified: each one
    /// generates its own plan from the continuing stream).
    plans: []const []Factor = &.{},
    noprint: []const bool = &.{},
    /// The TREATMENTS of each plan: verified (SAS 9.4), a plan uses the last
    /// TREATMENTS statement between its FACTORS statement and the next one.
    plan_treatments: []const []Factor = &.{},
    /// The last plan's treatments (the OUTPUT plan).
    treatments: []Factor = &.{},
    out: ?[]const u8 = null,
    data: ?[]const u8 = null,
    line: usize = 0,
};

fn at(t: []const lex.Token, i: usize, tag: lex.Tag) bool {
    return i < t.len and t[i].tag == tag;
}
fn kw(t: []const lex.Token, i: usize, text: []const u8) bool {
    return at(t, i, .name) and eq(t[i].text, text);
}
fn lineOf(t: []const lex.Token, i: usize) usize {
    return if (i < t.len) t[i].line else if (t.len > 0) t[t.len - 1].line else 0;
}
fn invalid(cx: proc.ProcCtx, t: []const lex.Token, i: usize) diag.Error {
    return cx.diags.fail(error.ParseError, lineOf(t, i), "PROC PLAN: invalid statement or token {s}", .{if (i < t.len) t[i].text else "<end>"});
}
fn gap(cx: proc.ProcCtx, line: usize, comptime text: []const u8, args: anytype) diag.Error {
    return proc.failGap(cx.diags, line, "PROC PLAN: " ++ text, args);
}
fn endOf(t: []const lex.Token, i: usize) usize {
    var j = i;
    while (j < t.len and !at(t, j, .semicolon) and !at(t, j, .eof)) j += 1;
    return j;
}
fn positiveInt(t: []const lex.Token, i: usize) ?usize {
    if (!at(t, i, .number)) return null;
    const v = std.fmt.parseFloat(f64, t[i].text) catch return null;
    if (!(v >= 0) or v != @floor(v) or v > 1e9) return null;
    return @intFromFloat(v);
}

/// `name = m <OF n> <selection-type> ...` up to `end` (p.7577).
fn parseSelections(cx: proc.ProcCtx, t: []const lex.Token, start: usize, end: usize, default_ordered: bool) diag.Error![]Factor {
    const a = cx.arena;
    var list: std.ArrayList(Factor) = .empty;
    var i = start;
    while (i < end) {
        if (!at(t, i, .name) or !at(t, i + 1, .eq)) return invalid(cx, t, i);
        const l = t[i].line;
        const name = t[i].text;
        const m = positiveInt(t, i + 2) orelse return invalid(cx, t, i + 2);
        // Verified (SAS 9.4): "ERROR: The parameter value 0 is less than the
        // minimum allowed value of 1."
        if (m == 0) return cx.diags.fail(error.ParseError, l, "The parameter value 0 is less than the minimum allowed value of 1.", .{});
        var f: Factor = .{ .name = name, .m = m, .n = m, .kind = if (default_ordered) .ordered else .random };
        var j = i + 3;
        if (kw(t, j, "of")) {
            f.n = positiveInt(t, j + 1) orelse return invalid(cx, t, j + 1);
            // SAS 9.4 warns "m < n for a: setting m = n." and continues; the
            // resulting table is not verified.
            if (f.n < m) return gap(cx, l, "{s}={d} OF {d} (m greater than n) is not verified", .{ name, m, f.n });
            j += 2;
        }
        if (kw(t, j, "random")) {
            f.kind = .random;
            j += 1;
        } else if (kw(t, j, "ordered")) {
            f.kind = .ordered;
            j += 1;
        } else if (kw(t, j, "perm") or kw(t, j, "comb")) {
            return gap(cx, l, "the {s} selection type is not implemented (STAT-PLAN-003)", .{t[j].text});
        } else if (kw(t, j, "cyclic")) {
            f.kind = .cyclic;
            j += 1;
            if (at(t, j, .lparen)) {
                var block: std.ArrayList(usize) = .empty;
                j += 1;
                while (!at(t, j, .rparen)) {
                    const v = positiveInt(t, j) orelse return invalid(cx, t, j);
                    if (v < 1 or v > f.n) return gap(cx, l, "a CYCLIC initial-block value outside 1..{d} is not verified", .{f.n});
                    try block.append(a, v);
                    j += 1;
                }
                j += 1;
                if (block.items.len != m) return cx.diags.fail(error.ParseError, l, "PROC PLAN: the CYCLIC initial block for {s} must have {d} values", .{ name, m });
                f.block = block.items;
            }
            if (at(t, j, .number)) {
                f.inc = positiveInt(t, j) orelse return invalid(cx, t, j);
                if (f.inc == 0) return gap(cx, l, "a CYCLIC increment of 0 is not verified", .{});
                j += 1;
            }
            if (f.block.len == 0) {
                const b = try a.alloc(usize, m);
                for (b, 0..) |*v, k| v.* = k + 1;
                f.block = b;
            }
        }
        for (list.items) |prev| if (eq(prev.name, name))
            // Verified (SAS 9.4): "ERROR: Duplicate factor names."
            return cx.diags.fail(error.ParseError, l, "Duplicate factor names.", .{});
        try list.append(a, f);
        i = j;
    }
    return list.items;
}

pub fn parse(cx: proc.ProcCtx, t: []const lex.Token) diag.Error!Spec {
    const a = cx.arena;
    var s: Spec = .{ .seed = 0, .line = lineOf(t, 0) };
    var have_seed = false;
    var i: usize = 2;
    while (i < t.len and !at(t, i, .semicolon) and !at(t, i, .eof)) {
        const l = t[i].line;
        if (kw(t, i, "ordered")) {
            s.ordered = true;
            i += 1;
        } else if (kw(t, i, "seed") and at(t, i + 1, .eq)) {
            // Verified (SAS 9.4): a repeated SEED= keeps the last value.
            var j = i + 2;
            const neg = at(t, j, .minus);
            if (neg) j += 1;
            if (!at(t, j, .number)) return invalid(cx, t, j);
            const v = std.fmt.parseFloat(f64, t[j].text) catch return invalid(cx, t, j);
            // Verified (SAS 9.4): "ERROR: The value SEED = 27371.7 is not an integer."
            if (v != @floor(v)) return cx.diags.fail(error.ParseError, l, "The value SEED = {s} is not an integer.", .{t[j].text});
            const signed = if (neg) -v else v;
            // Verified (SAS 9.4): SEED<=0 and SEED>=2^31-1 both start from a
            // clock-derived seed (p.7577), reported in the start NOTE.
            have_seed = signed >= 1 and signed <= 2147483646;
            s.seed = if (have_seed) @intFromFloat(signed) else 0;
            i = j + 1;
        } else return invalid(cx, t, i);
    }
    // p.7577: without a usable SEED= the seed comes from the time of day.
    // ponytail: SAS's clock-to-seed mapping is unpublished; any clock value in
    // 1..2^31-2 drives the same generator, and the NOTE reports it truthfully.
    if (!have_seed) s.seed = clockSeed();
    i += 1;
    var plans: std.ArrayList([]Factor) = .empty;
    var noprint: std.ArrayList(bool) = .empty;
    var seen_run = false;
    var trts: std.ArrayList([]Factor) = .empty;
    while (i < t.len and !at(t, i, .eof)) {
        if (at(t, i, .semicolon)) {
            i += 1;
            continue;
        }
        const l = t[i].line;
        const end = endOf(t, i);
        if (kw(t, i, "run") or kw(t, i, "quit")) {
            seen_run = true;
            i = end;
            continue;
        }
        if (!at(t, i, .name)) return invalid(cx, t, i);
        if (seen_run) return gap(cx, l, "statements after the first RUN (interactive use) are not implemented (STAT-PLAN-004)", .{});
        if (kw(t, i, "factors")) {
            var stop = end;
            var np = false;
            var k = i + 1;
            while (k < end) : (k += 1) if (at(t, k, .slash)) {
                stop = k;
                if (k + 1 == end) return invalid(cx, t, k + 1);
                for (k + 1..end) |q| {
                    if (kw(t, q, "noprint")) np = true else return invalid(cx, t, q);
                }
                break;
            };
            if (s.out != null) return gap(cx, l, "a FACTORS statement after OUTPUT is not implemented (STAT-PLAN-006)", .{});
            const fs = try parseSelections(cx, t, i + 1, stop, s.ordered);
            if (fs.len == 0) return invalid(cx, t, i + 1);
            try plans.append(a, fs);
            try noprint.append(a, np);
            try trts.append(a, &.{});
        } else if (kw(t, i, "treatments")) {
            if (plans.items.len == 0) return gap(cx, l, "TREATMENTS without a preceding FACTORS statement is not implemented (STAT-PLAN-004)", .{});
            if (s.out != null) return gap(cx, l, "TREATMENTS after OUTPUT is not implemented (STAT-PLAN-006)", .{});
            const ts = try parseSelections(cx, t, i + 1, end, s.ordered);
            if (ts.len == 0) return invalid(cx, t, i + 1);
            const plot = plans.items[plans.items.len - 1];
            const low = plot[plot.len - 1].m;
            for (ts) |tf| {
                for (plot) |pf| if (eq(pf.name, tf.name)) return cx.diags.fail(error.ParseError, l, "Duplicate factor names.", .{});
                // Verified (SAS 9.4) message text.
                if (tf.m < low) return cx.diags.fail(error.ParseError, l, "The m values for all treatments must be greater than or equal to {d}, the m value for the lowest plot factor.", .{low});
                if (tf.kind == .random) return gap(cx, l, "a RANDOM treatment selection is not implemented (its stream order is not established; STAT-PLAN-004)", .{});
            }
            // Verified (SAS 9.4): a repeated TREATMENTS statement replaces
            // the earlier one for the current plan.
            trts.items[trts.items.len - 1] = ts;
        } else if (kw(t, i, "output")) {
            if (s.out != null) return gap(cx, l, "a repeated OUTPUT statement is not implemented (STAT-PLAN-006)", .{});
            if (plans.items.len == 0) return gap(cx, l, "OUTPUT without a preceding FACTORS statement is not implemented (STAT-PLAN-006)", .{});
            var k = i + 1;
            while (k < end) {
                if ((kw(t, k, "out") or kw(t, k, "data")) and at(t, k + 1, .eq) and at(t, k + 2, .name)) {
                    var name = t[k + 2].text;
                    var q = k + 3;
                    if (at(t, q, .dot) and at(t, q + 1, .name)) {
                        name = try std.fmt.allocPrint(a, "{s}.{s}", .{ name, t[q + 1].text });
                        q += 2;
                    }
                    if (at(t, q, .lparen)) return gap(cx, l, "data set options in the OUTPUT statement are not implemented (STAT-PLAN-006)", .{});
                    if (kw(t, k, "out")) s.out = name else s.data = name;
                    k = q;
                } else if (at(t, k, .name)) {
                    return gap(cx, l, "OUTPUT factor-value-settings ({s}) are not implemented (STAT-PLAN-006)", .{t[k].text});
                } else return invalid(cx, t, k);
            }
            // p.7579: "The OUT= option is required."
            if (s.out == null) return cx.diags.fail(error.ParseError, l, "PROC PLAN: the OUTPUT statement requires OUT=", .{});
        } else return invalid(cx, t, i);
        i = end;
    }
    s.plans = plans.items;
    s.noprint = noprint.items;
    // Whether a later plan inherits earlier TREATMENTS is not verified.
    var any_trt = false;
    for (trts.items) |ts| {
        if (ts.len > 0) any_trt = true else if (any_trt) return gap(cx, s.line, "a FACTORS statement after a plan with TREATMENTS is verified only when it has its own TREATMENTS; a plan without one is not implemented (STAT-PLAN-004)", .{});
    }
    s.plan_treatments = trts.items;
    if (trts.items.len > 0) s.treatments = trts.items[trts.items.len - 1];
    return s;
}

fn clockSeed() i64 {
    const ns: i128 = switch (@import("builtin").os.tag) {
        .windows => @as(i128, std.os.windows.ntdll.RtlGetSystemTimePrecise()) * 100,
        else => blk: {
            var ts: std.posix.timespec = undefined;
            if (std.posix.errno(std.posix.system.clock_gettime(.REALTIME, &ts)) != .SUCCESS) break :blk 1;
            break :blk @as(i128, ts.sec) * 1_000_000_000 + ts.nsec;
        },
    };
    return @intCast(@mod(@divFloor(ns, 1000), 2147483646) + 1);
}

// ── generation ──────────────────────────────────────────────────────────────

const Rng = struct {
    state: u64,
    fn next(r: *Rng) f64 {
        return fns.classicUniform(&r.state);
    }
};

/// One generated row of the displayed plan: the outer factor values, then the
/// lowest factor's selection, then each treatment's first `m_low` values.
const Row = struct { outer: []const usize, fields: []const []const usize };

const Gen = struct {
    a: A,
    rng: *Rng,
    factors: []Factor,
    treatments: []Factor,
    rows: std.ArrayList(Row) = .empty,

    fn deterministic(g: *Gen, f: *Factor) ![]usize {
        const v = try g.a.alloc(usize, f.m);
        switch (f.kind) {
            .ordered => for (v, 0..) |*x, k| {
                x.* = k + 1;
            },
            .cyclic => {
                for (v, f.block) |*x, b| x.* = (b - 1 + f.count * f.inc) % f.n + 1;
                f.count += 1;
            },
            .random => unreachable,
        }
        return v;
    }

    fn level(g: *Gen, depth: usize, prefix: []const usize) !void {
        const f = &g.factors[depth];
        const last = depth + 1 == g.factors.len;
        var pool: []usize = undefined;
        if (f.kind == .random) {
            pool = try g.a.alloc(usize, f.n);
            for (pool, 0..) |*x, k| x.* = k + 1;
        } else pool = try g.deterministic(f);
        const sel = try g.a.alloc(usize, f.m);
        for (0..f.m) |i| {
            if (f.kind == .random) {
                const j = i + @as(usize, @intFromFloat(@floor(g.rng.next() * @as(f64, @floatFromInt(f.n - i)))));
                std.mem.swap(usize, &pool[i], &pool[@min(j, f.n - 1)]);
            }
            sel[i] = pool[i];
            if (!last) {
                const p = try g.a.alloc(usize, prefix.len + 1);
                @memcpy(p[0..prefix.len], prefix);
                p[prefix.len] = sel[i];
                try g.level(depth + 1, p);
            }
        }
        if (last) {
            const fields = try g.a.alloc([]const usize, 1 + g.treatments.len);
            fields[0] = sel;
            for (g.treatments, 1..) |*tf, k| {
                const v = try g.deterministic(tf);
                fields[k] = v[0..f.m];
            }
            try g.rows.append(g.a, .{ .outer = prefix, .fields = fields });
        }
    }
};

// ── listing ─────────────────────────────────────────────────────────────────

fn spaces(a: A, out: *Out, n: usize) !void {
    try out.appendNTimes(a, ' ', n);
}
fn digits(n: usize) usize {
    var d: usize = 1;
    var x = n;
    while (x >= 10) : (x /= 10) d += 1;
    return d;
}
fn cyclicText(a: A, f: Factor) ![]const u8 {
    var b: Out = .empty;
    try b.append(a, '(');
    for (f.block, 0..) |v, k| {
        if (k > 0) try b.append(a, ' ');
        try b.print(a, "{d}", .{v});
    }
    try b.print(a, ") / {d}", .{f.inc});
    return b.items;
}

/// The factor information table (FInfo / PFInfo / TFInfo), verified layout:
/// name column max(6, longest name); Select and Levels right-aligned 12 wide;
/// Order 7 wide after 4 blanks; the cyclic "Initial Block / Increment" column
/// after 4 more blanks, its header wrapped greedily into max(value width, 9).
fn infoTable(a: A, out: *Out, fs: []const Factor, title: ?[]const u8) !void {
    var fw: usize = 6;
    for (fs) |f| fw = @max(fw, f.name.len);
    var cw: usize = 0;
    var any_cyclic = false;
    const texts = try a.alloc([]const u8, fs.len);
    for (fs, texts) |f, *tx| {
        tx.* = if (f.kind == .cyclic) try cyclicText(a, f) else "";
        if (f.kind == .cyclic) {
            any_cyclic = true;
            cw = @max(cw, tx.len);
        }
    }
    if (any_cyclic) cw = @max(cw, 9);
    const width = if (any_cyclic) fw + 39 + cw else fw + 35;
    if (title) |tt| {
        try spaces(a, out, (width - tt.len) / 2);
        try out.print(a, "{s}\n \n", .{tt});
    }
    var head_lines: std.ArrayList([]const u8) = .empty;
    if (any_cyclic) {
        const words = [_][]const u8{ "Initial", "Block", "/", "Increment" };
        var cur: Out = .empty;
        for (words) |w| {
            if (cur.items.len > 0 and cur.items.len + 1 + w.len > cw) {
                try head_lines.append(a, cur.items);
                cur = .empty;
            }
            if (cur.items.len > 0) try cur.append(a, ' ');
            try cur.appendSlice(a, w);
        }
        try head_lines.append(a, cur.items);
        for (head_lines.items[0 .. head_lines.items.len - 1]) |h| {
            try spaces(a, out, fw + 39);
            try out.print(a, "{s}\n", .{h});
        }
    }
    try out.appendSlice(a, "Factor");
    try spaces(a, out, fw - 6);
    try out.appendSlice(a, "      Select      Levels     Order");
    if (any_cyclic) try out.print(a, "     {s}", .{head_lines.items[head_lines.items.len - 1]});
    try out.appendSlice(a, "\n\n");
    for (fs, texts) |f, tx| {
        try out.appendSlice(a, f.name);
        try spaces(a, out, fw - f.name.len);
        const sm = try std.fmt.allocPrint(a, "{d}", .{f.m});
        const sn = try std.fmt.allocPrint(a, "{d}", .{f.n});
        try spaces(a, out, 12 - sm.len);
        try out.appendSlice(a, sm);
        try spaces(a, out, 12 - sn.len);
        try out.appendSlice(a, sn);
        try out.appendSlice(a, switch (f.kind) {
            .random => "    Random ",
            .ordered => "    Ordered",
            .cyclic => "    Cyclic ",
        });
        if (any_cyclic) {
            try out.print(a, "    {s}", .{tx});
            try spaces(a, out, cw - tx.len);
        }
        try out.append(a, '\n');
    }
    try out.appendSlice(a, "\n\n");
}

const Field = struct { name: []const u8, w: usize, gapw: usize, span: usize };

fn fieldOf(name: []const u8, n: usize, cnt: usize) Field {
    const w = digits(n);
    var g: usize = 1;
    if (cnt > 1 and cnt * w + (cnt - 1) < name.len + 2) g = (name.len + 2 - cnt * w + cnt - 2) / (cnt - 1);
    const span = if (cnt == 1) @max(w, name.len + 2) else cnt * w + (cnt - 1) * g;
    return .{ .name = name, .w = w, .gapw = g, .span = span };
}
fn dashHeader(a: A, out: *Out, name: []const u8, span: usize) !void {
    const d = span - name.len;
    try out.appendNTimes(a, '-', (d + 1) / 2);
    try out.appendSlice(a, name);
    try out.appendNTimes(a, '-', d / 2);
}
fn fieldValues(a: A, out: *Out, f: Field, vals: []const usize) !void {
    if (vals.len == 1) {
        const sv = try std.fmt.allocPrint(a, "{d}", .{vals[0]});
        try spaces(a, out, f.span - sv.len);
        try out.appendSlice(a, sv);
        return;
    }
    for (vals, 0..) |v, k| {
        if (k > 0) try spaces(a, out, f.gapw);
        const sv = try std.fmt.allocPrint(a, "{d}", .{v});
        try spaces(a, out, f.w - sv.len);
        try out.appendSlice(a, sv);
    }
}

fn linesize() usize {
    const ls = @import("../io.zig").global_linesize;
    return if (ls == 0) 64 else ls;
}

/// The plan (ODS table Plan), verified layout: outer factors right-aligned in
/// max(8, name) columns one blank apart, then six blanks before each dashed
/// field; repeated outer values are blank; a single-field plan wider than
/// LINESIZE= wraps into chunks with their own dashed headers.
fn planTable(cx: proc.ProcCtx, out: *Out, factors: []const Factor, treatments: []const Factor, rows: []const Row) diag.Error!void {
    const a = cx.arena;
    const low = factors[factors.len - 1];
    const outer = factors[0 .. factors.len - 1];
    var fields: std.ArrayList(Field) = .empty;
    try fields.append(a, fieldOf(low.name, low.n, low.m));
    for (treatments) |tf| try fields.append(a, fieldOf(tf.name, tf.n, low.m));
    var total: usize = 0;
    for (outer, 0..) |f, k| total += @max(8, f.name.len) + @as(usize, if (k > 0) 1 else 0);
    for (fields.items, 0..) |f, k| total += f.span + @as(usize, if (k > 0 or outer.len > 0) 6 else 0);
    const ls = linesize();
    if (total > ls) {
        if (outer.len > 0 or treatments.len > 0 or fields.items[0].gapw != 1)
            return gap(cx, 0, "a plan line wider than LINESIZE={d} with nested factors, treatments or spread values is not verified", .{ls});
        const f = fields.items[0];
        const per = (ls + 1) / (f.w + 1);
        const vals = rows[0].fields[0];
        var k: usize = 0;
        while (k < vals.len) : (k += per) {
            const chunk = vals[k..@min(vals.len, k + per)];
            const cf = fieldOf(f.name, low.n, chunk.len);
            if (k > 0) try out.append(a, '\n');
            try dashHeader(a, out, f.name, cf.span);
            try out.appendSlice(a, "\n\n");
            try fieldValues(a, out, cf, chunk);
            try out.append(a, '\n');
        }
        return;
    }
    // Header line.
    for (outer, 0..) |f, k| {
        if (k > 0) try out.append(a, ' ');
        try spaces(a, out, @max(8, f.name.len) - f.name.len);
        try out.appendSlice(a, f.name);
    }
    for (fields.items, 0..) |f, k| {
        if (k > 0 or outer.len > 0) try spaces(a, out, 6);
        try dashHeader(a, out, f.name, f.span);
    }
    try out.appendSlice(a, "\n\n");
    for (rows, 0..) |r, ri| {
        var changed = ri == 0;
        for (outer, 0..) |f, k| {
            if (!changed and rows[ri - 1].outer[k] != r.outer[k]) changed = true;
            if (k > 0) try out.append(a, ' ');
            const wdt = @max(8, f.name.len);
            if (changed) {
                const sv = try std.fmt.allocPrint(a, "{d}", .{r.outer[k]});
                try spaces(a, out, wdt - sv.len);
                try out.appendSlice(a, sv);
            } else try spaces(a, out, wdt);
        }
        for (fields.items, r.fields, 0..) |f, vals, k| {
            if (k > 0 or outer.len > 0) try spaces(a, out, 6);
            try fieldValues(a, out, f, vals);
        }
        try out.append(a, '\n');
    }
}

// ── output data set ─────────────────────────────────────────────────────────

fn noteDataset(cx: proc.ProcCtx, member: []const u8, o: *const Dataset) !void {
    const upper = try std.ascii.allocUpperString(cx.arena, member);
    const prefix: []const u8 = if (std.mem.indexOfScalar(u8, member, '.') == null) "WORK." else "";
    try cx.diags.note(0, "The data set {s}{s} has {d} observations and {d} variables.", .{ prefix, upper, o.rows.items.len, o.columns.items.len });
}

fn writeOutput(cx: proc.ProcCtx, s: Spec, factors: []const Factor, rows: []const Row) diag.Error!void {
    const a = cx.arena;
    const member = s.out.?;
    const o = try a.create(Dataset);
    o.* = Dataset.init(a, member);
    const low = factors[factors.len - 1];
    if (s.data) |dname| {
        if (s.treatments.len > 0) return gap(cx, s.line, "OUTPUT DATA= with TREATMENTS is not implemented (STAT-PLAN-006)", .{});
        const in = cx.lib.find(dname) orelse return cx.diags.fail(error.ParseError, s.line, "PROC PLAN: input data set {s} not found", .{dname});
        const cols = try a.alloc(usize, factors.len);
        for (factors, cols) |f, *c| {
            // Verified (SAS 9.4) message texts.
            c.* = in.indexOf(f.name) orelse return cx.diags.fail(error.ParseError, s.line, "Variable {s} does not occur on input file.", .{f.name});
            if (in.columns.items[c.*].type != .num) return cx.diags.fail(error.ParseError, s.line, "Variable {s} has the wrong type.", .{f.name});
        }
        for (in.columns.items) |c| _ = try o.addColumnLike(c.name, c);
        for (in.rows.items) |src| {
            const vals = try a.dupe(Value, src);
            // p.7579: the factor values are a plan position; a value that is not
            // an integer 1..m leaves the observation unchanged (verified).
            var pos: ?usize = 0;
            for (factors, cols) |f, c| {
                const v = src[c];
                if (v != .num or std.math.isNan(v.num) or v.num != @floor(v.num) or v.num < 1 or v.num > @as(f64, @floatFromInt(f.m))) {
                    pos = null;
                    break;
                }
                if (pos) |p| pos = p * f.m + @as(usize, @intFromFloat(v.num)) - 1;
            }
            if (pos) |p| {
                const r = rows[p / low.m];
                for (factors[0 .. factors.len - 1], 0..) |_, k| vals[cols[k]] = .{ .num = @floatFromInt(r.outer[k]) };
                vals[cols[factors.len - 1]] = .{ .num = @floatFromInt(r.fields[0][p % low.m]) };
            }
            try o.appendRow(vals);
        }
    } else {
        for (factors) |f| _ = try o.addColumn(f.name, .num);
        for (s.treatments) |f| _ = try o.addColumn(f.name, .num);
        for (rows) |r| for (0..low.m) |i| {
            const vals = try a.alloc(Value, o.columns.items.len);
            for (r.outer, 0..) |v, k| vals[k] = .{ .num = @floatFromInt(v) };
            for (r.fields, 0..) |fv, k| vals[r.outer.len + k] = .{ .num = @floatFromInt(fv[i]) };
            try o.appendRow(vals);
        };
    }
    try cx.lib.put(member, o);
    try noteDataset(cx, member, o);
}

pub fn run(cx: proc.ProcCtx, out: *Out, t: []const lex.Token) diag.Error!void {
    const a = cx.arena;
    const s = try parse(cx, t);
    var rng: Rng = .{ .state = @intCast(s.seed) };
    var body: Out = .empty;
    var last_rows: []const Row = &.{};
    // Every plan is generated and rendered before anything is listed or
    // written, so a gap never leaves a partial listing behind.
    for (s.plans, s.noprint, s.plan_treatments) |factors, np, treatments| {
        var g: Gen = .{ .a = a, .rng = &rng, .factors = factors, .treatments = treatments };
        try g.level(0, &.{});
        last_rows = g.rows.items;
        if (np) continue;
        try body.appendSlice(a, "\nThe PLAN Procedure\n\n");
        if (treatments.len > 0) {
            try infoTable(a, &body, factors, "Plot Factors");
            try infoTable(a, &body, treatments, "Treatment Factors");
        } else try infoTable(a, &body, factors, null);
        try planTable(cx, &body, factors, treatments, g.rows.items);
    }
    // Verified (SAS 9.4) log order: start seed, data set note, end seed.
    try cx.diags.note(s.line, "At the start of processing, random number seed={d}.", .{s.seed});
    if (s.out != null) try writeOutput(cx, s, s.plans[s.plans.len - 1], last_rows);
    try cx.diags.note(s.line, "At the  end  of processing, random number seed={d}.", .{rng.state});
    try out.appendSlice(a, body.items);
}

test "STAT-PLAN-001 RANUNI stream and forward Fisher-Yates selection (SAS 9.4 reference)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // seed=27371, factors Unit=12: SAS lists 8 5 1 4 6 2 12 7 3 9 10 11 and
    // ends with seed=1846928552.
    var rng: Rng = .{ .state = 27371 };
    var f = [_]Factor{.{ .name = "Unit", .m = 12, .n = 12, .kind = .random }};
    var g: Gen = .{ .a = a, .rng = &rng, .factors = &f, .treatments = &.{} };
    try g.level(0, &.{});
    try std.testing.expectEqualSlices(usize, &.{ 8, 5, 1, 4, 6, 2, 12, 7, 3, 9, 10, 11 }, g.rows.items[0].fields[0]);
    try std.testing.expectEqual(@as(u64, 1846928552), rng.state);
    // seed=12345, factors a=3 b=2: depth-first draws give a = 2 1 3 and
    // b = 2 1 / 1 2 / 2 1, end seed 1518815407 (User's Guide Figure 93.6).
    rng = .{ .state = 12345 };
    var f2 = [_]Factor{ .{ .name = "a", .m = 3, .n = 3, .kind = .random }, .{ .name = "b", .m = 2, .n = 2, .kind = .random } };
    g = .{ .a = a, .rng = &rng, .factors = &f2, .treatments = &.{} };
    try g.level(0, &.{});
    const want = [_][3]usize{ .{ 2, 2, 1 }, .{ 1, 1, 2 }, .{ 3, 2, 1 } };
    for (want, g.rows.items) |w, r| {
        try std.testing.expectEqual(w[0], r.outer[0]);
        try std.testing.expectEqualSlices(usize, w[1..], r.fields[0]);
    }
    try std.testing.expectEqual(@as(u64, 1518815407), rng.state);
    // seed=27371, t=5 of 15: 10 6 1 4 7, end seed 395477940.
    rng = .{ .state = 27371 };
    var f3 = [_]Factor{.{ .name = "t", .m = 5, .n = 15, .kind = .random }};
    g = .{ .a = a, .rng = &rng, .factors = &f3, .treatments = &.{} };
    try g.level(0, &.{});
    try std.testing.expectEqualSlices(usize, &.{ 10, 6, 1, 4, 7 }, g.rows.items[0].fields[0]);
    try std.testing.expectEqual(@as(u64, 395477940), rng.state);
}
