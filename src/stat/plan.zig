//! PROC PLAN (SAS/STAT 15.4 Chapter 93, physical pp.7583-7600): the PROC
//! PLAN statement (SEED=, ORDERED), FACTORS selections RANDOM / ORDERED /
//! CYCLIC, TREATMENTS with RANDOM / ORDERED / CYCLIC selections, and OUTPUT OUT= with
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
//! PERM and COMB (STAT-PLAN-003) cycle deterministically through the
//! lexicographic arrangements / combinations and draw nothing. RANDOM
//! TREATMENTS (STAT-PLAN-002) draw interleaved with the lowest plot factor,
//! see `Gen.level`. STAT-PLAN-004 adds interactive RUN groups (`Session`,
//! `continuation`), TREATMENTS attachment (`parseGroup`), the SEED= restart
//! of plans with treatments (`runGroup`) and PERM/COMB treatments wider than
//! the lowest plot factor. STAT-PLAN-005 (Randomizing Designs) adds the
//! OUTPUT association type `name RANDOM|ORDERED` (`checkAssoc`, `drawMaps`). Everything
//! else (value settings, ...) is a D-009 gap raised before any output.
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

pub const Kind = enum { random, ordered, cyclic, perm, comb };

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
    /// PERM / COMB: the last selection generated (null before the first).
    state: ?[]usize = null,
    /// STAT-PLAN-004: a PERM/COMB treatment with m above the lowest plot
    /// factor's m: the selection being consumed and the next position.
    buf: []const usize = &.{},
    pos: usize = 0,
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
    /// FACTORS/TREATMENTS warnings, listed after the start-seed NOTE as SAS
    /// 9.4 logs them.
    warnings: []const []const u8 = &.{},
    /// STAT-PLAN-004: each plan's FACTORS line, the OUTPUT line, and where
    /// the statements after the PROC PLAN statement start.
    plan_lines: []const usize = &.{},
    out_line: usize = 0,
    next: usize = 0,
    /// STAT-PLAN-005: OUTPUT factor-value-settings `name RANDOM|ORDERED`
    /// (association type, p.7580) without NVALS=/CVALS=; `random` per entry.
    assoc: []const Assoc = &.{},
};

pub const Assoc = struct { name: []const u8, random: bool };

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
/// A possibly negative number at `i`: its value, text and token count.
const Num = struct { v: f64, text: []const u8, len: usize };
fn number(a: A, t: []const lex.Token, i: usize) !?Num {
    const neg = at(t, i, .minus);
    const k = if (neg) i + 1 else i;
    if (!at(t, k, .number)) return null;
    const v = std.fmt.parseFloat(f64, t[k].text) catch return null;
    if (!std.math.isFinite(v) or @abs(v) > 1e9) return null;
    return .{ .v = if (neg) -v else v, .text = if (neg) try std.fmt.allocPrint(a, "-{s}", .{t[k].text}) else t[k].text, .len = k + 1 - i };
}
fn positiveInt(t: []const lex.Token, i: usize) ?usize {
    if (!at(t, i, .number)) return null;
    const v = std.fmt.parseFloat(f64, t[i].text) catch return null;
    if (!(v >= 0) or v != @floor(v) or v > 1e9) return null;
    return @intFromFloat(v);
}

/// `name = m <OF n> <selection-type> ...` up to `end` (p.7577).
fn parseSelections(cx: proc.ProcCtx, t: []const lex.Token, start: usize, end: usize, default_ordered: bool, warns: *std.ArrayList([]const u8)) diag.Error![]Factor {
    const a = cx.arena;
    var list: std.ArrayList(Factor) = .empty;
    var i = start;
    while (i < end) {
        if (!at(t, i, .name) or !at(t, i + 1, .eq)) return invalid(cx, t, i);
        const l = t[i].line;
        const name = t[i].text;
        const mv = try number(a, t, i + 2) orelse return invalid(cx, t, i + 2);
        var m = try countValue(cx, l, mv);
        var f: Factor = .{ .name = name, .m = m, .n = m, .kind = if (default_ordered) .ordered else .random };
        var j = i + 2 + mv.len;
        var nv: ?Num = null;
        if (kw(t, j, "of")) {
            nv = try number(a, t, j + 1) orelse return invalid(cx, t, j + 1);
            f.n = try countValue(cx, l, nv.?);
            j += 1 + nv.?.len;
        }
        // Verified (SAS 9.4): a non-integer m or n is truncated with these
        // warnings, m's first; SAS's texts name the other letter.
        if (mv.v != @floor(mv.v)) try warns.append(a, try std.fmt.allocPrint(a, "Truncating non-integer n value for {s}.", .{name}));
        if (nv) |x| if (x.v != @floor(x.v)) try warns.append(a, try std.fmt.allocPrint(a, "Truncating non-integer m value for {s}.", .{name}));
        if (f.n < m) {
            // Verified (SAS 9.4): "WARNING: m < n for a: setting m = n." and
            // the plan then uses n = m (Select = Levels = m), for every
            // selection type and for treatments.
            try warns.append(a, try std.fmt.allocPrint(a, "m < n for {s}: setting m = n.", .{name}));
            f.n = m;
        }
        m = f.m;
        if (kw(t, j, "random")) {
            f.kind = .random;
            j += 1;
        } else if (kw(t, j, "ordered")) {
            f.kind = .ordered;
            j += 1;
        } else if (kw(t, j, "perm")) {
            f.kind = .perm;
            j += 1;
        } else if (kw(t, j, "comb")) {
            f.kind = .comb;
            j += 1;
        } else if (kw(t, j, "cyclic")) {
            f.kind = .cyclic;
            j += 1;
            if (at(t, j, .lparen)) {
                var block: std.ArrayList(usize) = .empty;
                j += 1;
                while (!at(t, j, .rparen)) {
                    const x = try number(a, t, j) orelse return invalid(cx, t, j);
                    // Verified (SAS 9.4): block values are truncated silently;
                    // one outside 1..n is "ERROR: Value 6 out of range for
                    // initial block of factor b".
                    const v = @trunc(x.v);
                    if (v < 1 or v > @as(f64, @floatFromInt(f.n))) return cx.diags.fail(error.ParseError, l, "Value {d} out of range for initial block of factor {s}", .{ v, name });
                    try block.append(a, @intFromFloat(v));
                    j += x.len;
                }
                j += 1;
                if (block.items.len != m) return cx.diags.fail(error.ParseError, l, "PROC PLAN: the CYCLIC initial block for {s} must have {d} values", .{ name, m });
                f.block = block.items;
            }
            if (at(t, j, .number) or (at(t, j, .minus) and at(t, j + 1, .number))) {
                const x = try number(a, t, j) orelse return invalid(cx, t, j);
                // Verified (SAS 9.4): the increment is truncated silently and
                // taken modulo n (7 of 5 lists "/ 2", 5 of 5 lists "/ 0" and
                // repeats the block; -1 of 3 lists "/ 2").
                f.inc = @intCast(@mod(@as(i64, @intFromFloat(@trunc(x.v))), @as(i64, @intCast(f.n))));
                j += x.len;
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
    s.next = i + 1;
    return s;
}

/// STAT-PLAN-004: PROC PLAN state that survives RUN groups (p.7595, "Using
/// PROC PLAN Interactively"). Verified (SAS 9.4): the random stream
/// continues across RUN groups, a TREATMENTS statement with no plan to
/// attach to stays pending for the next FACTORS statement (also across RUN
/// groups), and QUIT or the next step boundary executes statements still
/// waiting for a RUN.
pub const Session = struct {
    seed: i64,
    ordered: bool,
    rng: Rng,
    line: usize,
    pending: ?[]Factor = null,
    factors_seen: bool = false,
    /// Whether an end-seed NOTE was logged yet.
    noted: bool = false,
    /// Statements after the last RUN, waiting for RUN/QUIT/step end.
    held: std.ArrayList(lex.Token) = .empty,
};

/// One RUN group: statements from `i` through its RUN/QUIT (or the end).
const Group = struct { spec: Spec, next: usize, closed: bool, quit: bool };

fn parseGroup(cx: proc.ProcCtx, t: []const lex.Token, start: usize, sess: *Session) diag.Error!Group {
    const a = cx.arena;
    var s: Spec = .{ .seed = sess.seed, .ordered = sess.ordered, .line = lineOf(t, start) };
    var i = start;
    var plans: std.ArrayList([]Factor) = .empty;
    var noprint: std.ArrayList(bool) = .empty;
    var trts: std.ArrayList([]Factor) = .empty;
    var warns: std.ArrayList([]const u8) = .empty;
    var lines: std.ArrayList(usize) = .empty;
    // Verified (SAS 9.4) TREATMENTS attachment: a TREATMENTS statement
    // applies to every plan of the group defined since the previous
    // TREATMENTS statement (factors a; factors b; treatments t -> both);
    // consecutive TREATMENTS statements replace each other on those plans
    // (factors a; factors b; treatments t; treatments u -> both get u); a
    // plan defined after the last TREATMENTS has none (factors a; treatments
    // t; factors b -> b has none); with no plan to attach to it stays
    // pending for the next FACTORS statement only. STAT-PLAN-005: verified
    // (SAS 9.4, 3 and 4 plans before one TREATMENTS) only the FIRST and the
    // LAST of those plans get the treatments, the plans between have none
    // (factors a; factors b; factors c; treatments t -> a and c).
    var unassigned: std.ArrayList(usize) = .empty;
    var assoc: std.ArrayList(Assoc) = .empty;
    var last_block: []const usize = &.{};
    var prev_trt = false;
    var closed = false;
    var quit = false;
    while (i < t.len and !at(t, i, .eof)) {
        if (at(t, i, .semicolon)) {
            i += 1;
            continue;
        }
        const l = t[i].line;
        const end = endOf(t, i);
        if (kw(t, i, "run") or kw(t, i, "quit")) {
            quit = kw(t, i, "quit");
            closed = true;
            i = end;
            break;
        }
        if (!at(t, i, .name)) return invalid(cx, t, i);
        if (kw(t, i, "factors")) {
            var stop = end;
            var np = false;
            var k = i + 1;
            while (k < end) : (k += 1) if (at(t, k, .slash)) {
                stop = k;
                // Verified (SAS 9.4): an empty option list after the slash
                // is accepted.
                for (k + 1..end) |q| {
                    if (kw(t, q, "noprint")) np = true else return invalid(cx, t, q);
                }
                break;
            };
            if (s.out != null) return gap(cx, l, "a FACTORS statement after OUTPUT is not implemented (STAT-PLAN-006)", .{});
            const fs = try parseSelections(cx, t, i + 1, stop, sess.ordered, &warns);
            if (fs.len == 0) return invalid(cx, t, i + 1);
            try plans.append(a, fs);
            try noprint.append(a, np);
            try lines.append(a, l);
            if (sess.pending) |pt| {
                try trts.append(a, pt);
                sess.pending = null;
            } else {
                try trts.append(a, &.{});
                try unassigned.append(a, plans.items.len - 1);
            }
            sess.factors_seen = true;
            prev_trt = false;
        } else if (kw(t, i, "treatments")) {
            if (s.out != null) return gap(cx, l, "TREATMENTS after OUTPUT is not implemented (STAT-PLAN-006)", .{});
            const ts = try parseSelections(cx, t, i + 1, end, sess.ordered, &warns);
            if (ts.len == 0) return invalid(cx, t, i + 1);
            var targets: []const usize = undefined;
            if (prev_trt) targets = last_block else {
                const u = unassigned.items;
                targets = if (u.len > 2) try a.dupe(usize, &.{ u[0], u[u.len - 1] }) else try a.dupe(usize, u);
                last_block = targets;
                unassigned.clearRetainingCapacity();
            }
            if (targets.len == 0) {
                // Verified (SAS 9.4): one TREATMENTS before any FACTORS waits
                // for the next FACTORS; a second one is this ERROR and stops
                // the step.
                if (!sess.factors_seen and sess.pending != null) return cx.diags.fail(error.ParseError, l, "The TREATMENTS statement must follow a FACTORS statement.", .{});
                sess.pending = ts;
            }
            for (targets) |pi| {
                for (plans.items[pi]) |pf| for (ts) |tf| if (eq(pf.name, tf.name)) return cx.diags.fail(error.ParseError, l, "Duplicate factor names.", .{});
                trts.items[pi] = ts;
            }
            prev_trt = true;
        } else if (kw(t, i, "output")) {
            if (s.out != null) return gap(cx, l, "a repeated OUTPUT statement is not implemented (STAT-PLAN-006)", .{});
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
                } else if (at(t, k, .name) and (kw(t, k + 1, "random") or kw(t, k + 1, "ordered")) and !kw(t, k, "nvals") and !kw(t, k, "cvals")) {
                    // STAT-PLAN-005 (Randomizing Designs, p.7587): an
                    // association type alone; NVALS=/CVALS= stay STAT-PLAN-006.
                    for (assoc.items) |x| if (eq(x.name, t[k].text))
                        return gap(cx, l, "factor {s} named twice in OUTPUT is not verified (STAT-PLAN-006)", .{t[k].text});
                    try assoc.append(a, .{ .name = t[k].text, .random = kw(t, k + 1, "random") });
                    k += 2;
                } else if (at(t, k, .name)) {
                    return gap(cx, l, "OUTPUT factor-value-settings ({s}) are not implemented (STAT-PLAN-006)", .{t[k].text});
                } else return invalid(cx, t, k);
            }
            // p.7579: "The OUT= option is required."
            if (s.out == null) return cx.diags.fail(error.ParseError, l, "PROC PLAN: the OUTPUT statement requires OUT=", .{});
            s.out_line = l;
            prev_trt = false;
        } else return invalid(cx, t, i);
        i = end;
    }
    s.plans = plans.items;
    s.noprint = noprint.items;
    s.plan_treatments = trts.items;
    s.plan_lines = lines.items;
    s.warnings = warns.items;
    s.assoc = assoc.items;
    if (trts.items.len > 0) s.treatments = trts.items[trts.items.len - 1];
    return .{ .spec = s, .next = i, .closed = closed, .quit = quit };
}

/// m or n of a selection: truncated toward zero; below 1 is the verified
/// SAS 9.4 "ERROR: The parameter value -2 is less than the minimum allowed
/// value of 1." (also for 0, 0.5 and for n).
fn countValue(cx: proc.ProcCtx, l: usize, x: Num) diag.Error!usize {
    if (x.v < 1) return cx.diags.fail(error.ParseError, l, "The parameter value {s} is less than the minimum allowed value of 1.", .{x.text});
    return @intFromFloat(@trunc(x.v));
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

fn ident(a: A, m: usize) ![]usize {
    const v = try a.alloc(usize, m);
    for (v, 0..) |*x, k| x.* = k + 1;
    return v;
}

/// The lexicographic successor of an m-arrangement of 1..n (distinct values);
/// the last one (n, n-1, ...) wraps to 1..m.
fn nextArrangement(v: []usize, n: usize) void {
    const m = v.len;
    var i = m;
    while (i > 0) {
        i -= 1;
        // Smallest value above v[i] not used in v[0..i].
        var c = v[i] + 1;
        while (c <= n) : (c += 1) {
            if (std.mem.indexOfScalar(usize, v[0..i], c) == null) break;
        }
        if (c <= n) {
            v[i] = c;
            // Fill the tail with the smallest unused values in order.
            var next: usize = 1;
            for (i + 1..m) |k| {
                while (std.mem.indexOfScalar(usize, v[0..k], next) != null) next += 1;
                v[k] = next;
                next += 1;
            }
            return;
        }
    }
    for (v, 0..) |*x, k| x.* = k + 1;
}

/// The lexicographic successor of an increasing m-subset of 1..n; the last
/// one (n-m+1..n) wraps to 1..m.
fn nextCombination(v: []usize, n: usize) void {
    const m = v.len;
    var i = m;
    while (i > 0) {
        i -= 1;
        if (v[i] < n - (m - 1 - i)) {
            v[i] += 1;
            for (i + 1..m) |k| v[k] = v[k - 1] + 1;
            return;
        }
    }
    for (v, 0..) |*x, k| x.* = k + 1;
}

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
            .perm => {
                // p.7578 / Example 93.6, verified (SAS 9.4): all n!/(n-m)!
                // arrangements of m of 1..n in lexicographic order, cycling.
                if (f.state) |st| nextArrangement(st, f.n) else f.state = try ident(g.a, f.m);
                @memcpy(v, f.state.?);
            },
            .comb => {
                // Verified (SAS 9.4): the combinations of m of 1..n in
                // lexicographic order, cycling after the last.
                if (f.state) |st| nextCombination(st, f.n) else f.state = try ident(g.a, f.m);
                @memcpy(v, f.state.?);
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
        // STAT-PLAN-002 (Getting Started Figure 93.2, verified SAS 9.4): a
        // RANDOM treatment is a Fisher-Yates pass over its own 1..n pool,
        // drawn interleaved with the lowest plot factor: at each position i
        // one draw for the plot factor (if RANDOM), then one per RANDOM
        // treatment in statement order. Only the lowest factor's m positions
        // are drawn (a treatment m above it shows m_low values).
        var tpools: [][]usize = &.{};
        if (last) {
            tpools = try g.a.alloc([]usize, g.treatments.len);
            for (g.treatments, tpools) |tf, *tp| {
                if (tf.kind != .random) continue;
                tp.* = try g.a.alloc(usize, tf.n);
                for (tp.*, 0..) |*x, k| x.* = k + 1;
            }
        }
        for (0..f.m) |i| {
            if (f.kind == .random) {
                const j = i + @as(usize, @intFromFloat(@floor(g.rng.next() * @as(f64, @floatFromInt(f.n - i)))));
                std.mem.swap(usize, &pool[i], &pool[@min(j, f.n - 1)]);
            }
            if (last) for (g.treatments, tpools) |tf, tp| {
                if (tf.kind != .random) continue;
                const j = i + @as(usize, @intFromFloat(@floor(g.rng.next() * @as(f64, @floatFromInt(tf.n - i)))));
                std.mem.swap(usize, &tp[i], &tp[@min(j, tf.n - 1)]);
            };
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
                if ((tf.kind == .perm or tf.kind == .comb) and tf.m > f.m) {
                    // Verified (SAS 9.4): such a treatment's successive
                    // selections are consumed as one stream, one value per
                    // cell (3 of 4 PERM under b=2: 1 2 / 3 1 / 2 4 / 1 3).
                    const v = try g.a.alloc(usize, f.m);
                    for (v) |*x| {
                        if (tf.pos >= tf.buf.len) {
                            tf.buf = try g.deterministic(tf);
                            tf.pos = 0;
                        }
                        x.* = tf.buf[tf.pos];
                        tf.pos += 1;
                    }
                    fields[k] = v;
                    continue;
                }
                const v = if (tf.kind == .random) tpools[k - 1] else try g.deterministic(tf);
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
        // Verified (SAS 9.4): the fewest lines, then the narrowest widest
        // line: widths 9-12 give three lines, 13 and 15 both give "Initial
        // Block" / "/ Increment" (not a greedy "Initial Block /").
        if (cw >= 25) {
            try head_lines.append(a, "Initial Block / Increment");
        } else if (cw >= 13) {
            try head_lines.appendSlice(a, &.{ "Initial Block", "/ Increment" });
        } else try head_lines.appendSlice(a, &.{ "Initial", "Block /", "Increment" });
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
            .perm => "    Perm   ",
            .comb => "    Comb   ",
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

/// STAT-PLAN-005: the RANDOM association of OUTPUT values with factor levels
/// (p.7580, "Randomizing Designs" p.7587: one random reassignment of each
/// crossed factor's values for the whole design). Verified (SAS 9.4, batched
/// runs): one map per named factor, in FACTORS-then-TREATMENTS order whatever
/// the OUTPUT order; each is a backward Fisher-Yates pass over all n values
/// (i = n-1 .. 0, j = floor(u (i+1)), swap), n draws; the maps are drawn
/// just BEFORE the last plan of the RUN group is generated (seed=12345 a=3
/// b=2 with `b random` lists the plan of the stream two draws later and ends
/// at seed 1047443282 after 11 draws), after that plan's SEED= restart when
/// it has TREATMENTS, and after every earlier plan and RUN group (`runGroup`).
/// This checks the names; `drawMaps` draws. Result: per factor (then
/// treatment) of the last plan, whether it is RANDOM.
fn checkAssoc(cx: proc.ProcCtx, s: Spec) diag.Error![]const bool {
    const a = cx.arena;
    if (s.plans.len == 0) return &.{};
    const l = s.out_line;
    const factors = s.plans[s.plans.len - 1];
    const trts = s.plan_treatments[s.plan_treatments.len - 1];
    const all = try a.alloc(Factor, factors.len + trts.len);
    @memcpy(all[0..factors.len], factors);
    @memcpy(all[factors.len..], trts);
    for (s.assoc) |x| {
        var found = false;
        for (all) |f| found = found or eq(f.name, x.name);
        // Verified (SAS 9.4): a WARNING, the name is ignored (draws nothing).
        if (!found) try cx.diags.warn(l, "Non-existent factor {s} named in OUTPUT statement: factor will be ignored.", .{x.name});
    }
    const random = try a.alloc(bool, all.len);
    for (all, random) |f, *r| {
        r.* = false;
        for (s.assoc) |x| if (eq(x.name, f.name)) {
            r.* = x.random;
        };
    }
    return random;
}

/// Draw the RANDOM association maps of the last plan (`checkAssoc`).
fn drawMaps(a: A, rng: *Rng, s: Spec, random: []const bool) ![]const ?[]const usize {
    const factors = s.plans[s.plans.len - 1];
    const trts = s.plan_treatments[s.plan_treatments.len - 1];
    const maps = try a.alloc(?[]const usize, random.len);
    for (maps, random, 0..) |*mp, r, k| {
        const n = if (k < factors.len) factors[k].n else trts[k - factors.len].n;
        mp.* = if (r) try assocPerm(a, rng, n) else null;
    }
    return maps;
}

/// One RANDOM association map over 1..n (backward Fisher-Yates, n draws).
fn assocPerm(a: A, rng: *Rng, n: usize) ![]usize {
    const v = try ident(a, n);
    var i = n;
    while (i > 0) {
        i -= 1;
        const j: usize = @intFromFloat(@floor(rng.next() * @as(f64, @floatFromInt(i + 1))));
        std.mem.swap(usize, &v[i], &v[j]);
    }
    return v;
}

fn mapped(maps: []const ?[]const usize, k: usize, level: usize) f64 {
    if (k < maps.len) if (maps[k]) |m| return @floatFromInt(m[level - 1]);
    return @floatFromInt(level);
}

fn writeOutput(cx: proc.ProcCtx, s: Spec, factors: []const Factor, rows: []const Row, maps: []const ?[]const usize) diag.Error!void {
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
                for (factors[0 .. factors.len - 1], 0..) |_, k| vals[cols[k]] = .{ .num = mapped(maps, k, r.outer[k]) };
                vals[cols[factors.len - 1]] = .{ .num = mapped(maps, factors.len - 1, r.fields[0][p % low.m]) };
            }
            try o.appendRow(vals);
        }
    } else {
        for (factors) |f| _ = try o.addColumn(f.name, .num);
        for (s.treatments) |f| _ = try o.addColumn(f.name, .num);
        for (rows) |r| for (0..low.m) |i| {
            const vals = try a.alloc(Value, o.columns.items.len);
            for (r.outer, 0..) |v, k| vals[k] = .{ .num = mapped(maps, k, v) };
            for (r.fields, 0..) |fv, k| vals[r.outer.len + k] = .{ .num = mapped(maps, r.outer.len + k, fv[i]) };
            try o.appendRow(vals);
        };
    }
    try cx.lib.put(member, o);
    try noteDataset(cx, member, o);
}

/// Generate, list and output one RUN group's plans.
fn runGroup(cx: proc.ProcCtx, body: *Out, sess: *Session, s: Spec) diag.Error!void {
    const a = cx.arena;
    var last_rows: []const Row = &.{};
    var last_factors: []const Factor = &.{};
    var last_trts: []Factor = &.{};
    var last_skipped = false;
    for (s.warnings) |w| try cx.diags.warnStatus(s.line, "{s}", .{w});
    const random = try checkAssoc(cx, s);
    var maps: []const ?[]const usize = &.{};
    // Every plan is generated and rendered before anything is listed or
    // written, so a gap never leaves a partial listing behind.
    var page: Out = .empty;
    for (s.plans, s.noprint, s.plan_treatments, 0..) |factors, np, treatments0, pi| {
        const pl = if (pi < s.plan_lines.len) s.plan_lines[pi] else s.line;
        if (treatments0.len > 0) {
            // Verified (SAS 9.4): a plan with treatments is generated from
            // the SEED= value again (Figure 93.2 as printed: the second RUN
            // group lists the one-group plan and ends at seed 1400568975
            // after 24 draws); a plan without treatments continues the
            // stream where the last plan left it. STAT-PLAN-005: verified
            // the restart happens even for a plan skipped by the width error
            // below (b=3 with t=2 after other draws ends at SEED=).
            sess.rng.state = @intCast(sess.seed);
            const low = factors[factors.len - 1].m;
            var bad = false;
            for (treatments0) |tf| {
                if (tf.m < low) bad = true;
            }
            if (bad) {
                // Verified (SAS 9.4): this plan is skipped, the others of the
                // group are still produced.
                try cx.diags.report(.err, pl, "The m values for all treatments must be greater than or equal to {d}, the m value for the lowest plot factor.", .{low});
                try cx.diags.warn(pl, "Plan not produced because of errors.", .{});
                // STAT-PLAN-005: verified (SAS 9.4) a skipped last plan still
                // draws its RANDOM association maps (over n, after the
                // restart) and its OUT= data set has its factor and
                // treatment variables and no observations.
                if (pi + 1 == s.plans.len) {
                    maps = try drawMaps(a, &sess.rng, s, random);
                    last_skipped = true;
                }
                continue;
            }
        }
        // STAT-PLAN-005: verified (SAS 9.4, seeds 1/12345/777) the RANDOM
        // association maps come from the stream after the last plan's SEED=
        // restart and after every earlier plan of the group (a second RUN
        // group `r=3 ordered; treatments t=3 cyclic` with `t random` ends 3
        // draws after SEED=; `a=3; b=3` with `b random` ends after 9 draws
        // and lists both plans of the map-free stream).
        if (pi + 1 == s.plans.len) maps = try drawMaps(a, &sess.rng, s, random);
        // Each plan restarts its treatments' CYCLIC/PERM/COMB state.
        const treatments = try a.dupe(Factor, treatments0);
        var g: Gen = .{ .a = a, .rng = &sess.rng, .factors = factors, .treatments = treatments };
        try g.level(0, &.{});
        last_rows = g.rows.items;
        last_factors = factors;
        last_trts = treatments;
        if (np) continue;
        try page.appendSlice(a, "\nThe PLAN Procedure\n\n");
        if (treatments.len > 0) {
            try infoTable(a, &page, factors, "Plot Factors");
            try infoTable(a, &page, treatments, "Treatment Factors");
        } else try infoTable(a, &page, factors, null);
        try planTable(cx, &page, factors, treatments, g.rows.items);
    }
    if (s.out) |member| {
        if (s.plans.len == 0) {
            // Verified (SAS 9.4): an OUTPUT statement in a RUN group with no
            // FACTORS statement; the data set is still created, empty.
            try cx.diags.report(.err, s.out_line, "No plan to output.", .{});
            try cx.diags.warn(s.out_line, "Statement ignored because of errors.", .{});
            const o = try a.create(Dataset);
            o.* = Dataset.init(a, member);
            try cx.lib.put(member, o);
            try noteDataset(cx, member, o);
        } else if (last_skipped) {
            if (s.data != null) return gap(cx, s.line, "OUTPUT DATA= with TREATMENTS is not implemented (STAT-PLAN-006)", .{});
            const o = try a.create(Dataset);
            o.* = Dataset.init(a, member);
            for (s.plans[s.plans.len - 1]) |f| _ = try o.addColumn(f.name, .num);
            for (s.plan_treatments[s.plan_treatments.len - 1]) |f| _ = try o.addColumn(f.name, .num);
            try cx.lib.put(member, o);
            try noteDataset(cx, member, o);
        } else if (last_factors.len > 0) {
            var so = s;
            so.treatments = last_trts;
            try writeOutput(cx, so, last_factors, last_rows, maps);
        }
    }
    try body.appendSlice(a, page.items);
}

/// Parse and run every complete RUN group in `t` from `start`; statements
/// after the last RUN are held for the next group. Returns true after QUIT.
fn runGroups(cx: proc.ProcCtx, out: *Out, sess: *Session, t: []const lex.Token, start: usize) diag.Error!bool {
    var i = start;
    while (true) {
        while (i < t.len and at(t, i, .semicolon)) i += 1;
        if (i >= t.len or at(t, i, .eof)) return false;
        const g0 = try parseGroup(cx, t, i, sess);
        if (!g0.closed) {
            try sess.held.appendSlice(cx.arena, t[i..g0.next]);
            return false;
        }
        if (g0.quit) i = g0.next;
        if (g0.spec.plans.len == 0 and g0.spec.out == null and g0.spec.warnings.len == 0) {
            if (g0.quit) return true;
            i = g0.next;
            continue;
        }
        try runGroup(cx, out, sess, g0.spec);
        // ponytail: SAS logs the end seed once, when the procedure ends; a
        // RUN group has no later hook here, so each group logs the seed it
        // ends with (the last NOTE is the procedure's end seed).
        try cx.diags.note(g0.spec.line, "At the  end  of processing, random number seed={d}.", .{sess.rng.state});
        sess.noted = true;
        if (g0.quit) return true;
        i = g0.next;
    }
}

var open_session: ?Session = null;

fn forget() void {
    open_session = null;
}

pub fn run(cx: proc.ProcCtx, out: *Out, t: []const lex.Token) diag.Error!void {
    forget();
    const a = cx.arena;
    const s = try parse(cx, t);
    var sess: Session = .{ .seed = s.seed, .ordered = s.ordered, .rng = .{ .state = @intCast(s.seed) }, .line = s.line };
    // Verified (SAS 9.4) log order: start seed, data set note, end seed.
    try cx.diags.note(s.line, "At the start of processing, random number seed={d}.", .{s.seed});
    var body: Out = .empty;
    const quit = try runGroups(cx, &body, &sess, t, s.next);
    // Verified (SAS 9.4): a step with no plan still logs the end seed.
    if (!sess.noted) try cx.diags.note(s.line, "At the  end  of processing, random number seed={d}.", .{sess.rng.state});
    try out.appendSlice(a, body.items);
    if (!quit) open_session = sess;
}

fn planWord(w: []const u8) bool {
    return eq(w, "factors") or eq(w, "treatments") or eq(w, "output") or eq(w, "run") or eq(w, "quit");
}

/// Statement group arriving after an open PROC PLAN step (p.7595: RUN does
/// not end the procedure; QUIT, a DATA step or another PROC step does).
/// Returns how many leading tokens were consumed here (null: none, the
/// procedure is closed or was not open).
pub fn continuation(cx: proc.ProcCtx, out: *Out, t: []const lex.Token) diag.Error!?usize {
    if (open_session == null) return null;
    if (t.len == 0 or t[0].tag != .name) return null;
    const sess = &open_session.?;
    // The PLAN statements at the head of the chunk; anything else (a DATA or
    // PROC step) is a step boundary.
    var k: usize = 0;
    while (k < t.len and !at(t, k, .eof)) {
        if (at(t, k, .semicolon)) {
            k += 1;
            continue;
        }
        if (!at(t, k, .name) or !planWord(t[k].text)) break;
        k = endOf(t, k);
    }
    if (k == 0) {
        // Global statements run in place and leave the procedure open.
        const w = try std.ascii.allocLowerString(cx.arena, t[0].text);
        if (std.mem.startsWith(u8, w, "title") or std.mem.startsWith(u8, w, "footnote")) return null;
        for ([_][]const u8{ "options", "ods", "libname", "filename" }) |g| if (eq(w, g)) return null;
        // ENDSAS with held statements: `finish` reports the gap.
        if (eq(w, "endsas")) return null;
    }
    var all: std.ArrayList(lex.Token) = .empty;
    try all.appendSlice(cx.arena, sess.held.items);
    try all.appendSlice(cx.arena, t[0..k]);
    const boundary = k < t.len and !at(t, k, .eof);
    // Verified (SAS 9.4): the step boundary executes held statements as if
    // a RUN followed them.
    const l = if (k < t.len) t[k].line else t[t.len - 1].line;
    if (boundary) try all.appendSlice(cx.arena, &.{ .{ .tag = .name, .text = "run", .line = l }, .{ .tag = .semicolon, .text = ";", .line = l } });
    try all.append(cx.arena, .{ .tag = .eof, .text = "", .line = l });
    sess.held = .empty;
    var body: Out = .empty;
    const quit = runGroups(cx, &body, sess, all.items, 0) catch |e| {
        forget();
        return e;
    };
    try emitPages(cx, out, body.items);
    if (quit or boundary) forget();
    return k;
}

/// End of the program with PROC PLAN still open. Statements still waiting
/// for a RUN are a D-009 gap: what SAS does with them at the end of a batch
/// job (or at ENDSAS) is not verified, and they must not vanish silently.
pub fn finish(diags: *diag.Diagnostics) error{OutOfMemory}!void {
    if (open_session) |sess| if (sess.held.items.len > 0) {
        diag.markGap();
        try diags.report(.err, sess.held.items[0].line, "PROC PLAN: statements without a following RUN or QUIT at the end of the program (or before ENDSAS) are not implemented (STAT-PLAN-004)", .{});
    };
    forget();
}

/// Titles before every plan page (as main.zig does for the first group).
fn emitPages(cx: proc.ProcCtx, out: *Out, body: []const u8) diag.Error!void {
    if (body.len == 0) return;
    const a = cx.arena;
    var b = body;
    if (cx.listing_titles) |g| {
        var tl: Out = .empty;
        try g.emitTitles(a, &tl);
        if (tl.items.len > 0) {
            const page = "\nThe PLAN Procedure\n";
            const with = try std.mem.concat(a, u8, &.{ "\n", tl.items, page });
            b = try std.mem.replaceOwned(u8, a, body, page, with);
        }
        try out.appendSlice(a, b);
        try g.emitFootnotes(a, out);
    } else try out.appendSlice(a, b);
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

test "STAT-PLAN-003 PERM and COMB lexicographic cycling (SAS 9.4 reference)" {
    // PERM 3 of 4 (SAS 9.4): 123 124 132 134 142 143 213 214 ...
    var v = [_]usize{ 1, 2, 3 };
    const want = [_][3]usize{ .{ 1, 2, 4 }, .{ 1, 3, 2 }, .{ 1, 3, 4 }, .{ 1, 4, 2 }, .{ 1, 4, 3 }, .{ 2, 1, 3 }, .{ 2, 1, 4 } };
    for (want) |w| {
        nextArrangement(&v, 4);
        try std.testing.expectEqualSlices(usize, &w, &v);
    }
    // The last of 4!/(1!) arrangements (4 3 2) wraps to 1 2 3.
    v = .{ 4, 3, 2 };
    nextArrangement(&v, 4);
    try std.testing.expectEqualSlices(usize, &.{ 1, 2, 3 }, &v);
    // COMB 3 of 5: 123 124 125 134 135 145 234 235 245 345, then 123.
    var c = [_]usize{ 1, 2, 3 };
    const wc = [_][3]usize{ .{ 1, 2, 4 }, .{ 1, 2, 5 }, .{ 1, 3, 4 }, .{ 1, 3, 5 }, .{ 1, 4, 5 }, .{ 2, 3, 4 }, .{ 2, 3, 5 }, .{ 2, 4, 5 }, .{ 3, 4, 5 }, .{ 1, 2, 3 } };
    for (wc) |w| {
        nextCombination(&c, 5);
        try std.testing.expectEqualSlices(usize, &w, &c);
    }
    // Example 93.6 (seed=60359): Subject RANDOM over a PERM treatment; the
    // PERM draws nothing, so Subject lists 4 15 24 1 5 ... and the stream
    // ends at 1397232026 (SAS 9.4 log).
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var rng: Rng = .{ .state = 60359 };
    var f = [_]Factor{ .{ .name = "Subject", .m = 24, .n = 24, .kind = .random }, .{ .name = "Order", .m = 4, .n = 4, .kind = .ordered } };
    var tr = [_]Factor{.{ .name = "Stimulus", .m = 4, .n = 4, .kind = .perm }};
    var g: Gen = .{ .a = arena.allocator(), .rng = &rng, .factors = &f, .treatments = &tr };
    try g.level(0, &.{});
    const subj = [_]usize{ 4, 15, 24, 1, 5, 17 };
    for (subj, g.rows.items[0..6]) |s, r| try std.testing.expectEqual(s, r.outer[0]);
    try std.testing.expectEqualSlices(usize, &.{ 4, 3, 2, 1 }, g.rows.items[23].fields[1]);
    try std.testing.expectEqual(@as(u64, 1397232026), rng.state);
}

test "STAT-PLAN-002 RANDOM treatment interleaved with the lowest factor (hand-worked stream)" {
    // seed=27371, FACTORS Drug=4; TREATMENTS Treatment=4. RANUNI states
    // (x <- 397204094 x mod 2^31-1) and u = x/(2^31-1):
    //   1 1311035760 .610499  Drug  i=0: j=0+floor(.610499*4)=2 -> 3 2 1 4
    //   2  640457119 .298236  Trt   i=0: j=0+floor(.298236*4)=1 -> 2 1 3 4
    //   3 1269338868 .591082  Drug  i=1: j=1+floor(.591082*3)=2 -> 3 1 2 4
    //   4     692779 .000323  Trt   i=1: j=1+0=1                -> 2 1 3 4
    //   5  395477940 .184159  Drug  i=2: j=2+floor(.368318)=2   -> 3 1 2 4
    //   6  194003808 .090340  Trt   i=2: j=2                    -> 2 1 3 4
    //   7 1896116978 .882948  Drug  i=3: j=3
    //   8 2006061736 .934145  Trt   i=3: j=3
    // Drug 3 1 2 4, Treatment 2 1 3 4, end seed 2006061736 -- the SAS 9.4
    // listing and log of the same statements agree (Getting Started
    // Figure 93.2's first row, from the same seed).
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var rng: Rng = .{ .state = 27371 };
    var f = [_]Factor{.{ .name = "Drug", .m = 4, .n = 4, .kind = .random }};
    var tr = [_]Factor{.{ .name = "Treatment", .m = 4, .n = 4, .kind = .random }};
    var g: Gen = .{ .a = arena.allocator(), .rng = &rng, .factors = &f, .treatments = &tr };
    try g.level(0, &.{});
    try std.testing.expectEqualSlices(usize, &.{ 3, 1, 2, 4 }, g.rows.items[0].fields[0]);
    try std.testing.expectEqualSlices(usize, &.{ 2, 1, 3, 4 }, g.rows.items[0].fields[1]);
    try std.testing.expectEqual(@as(u64, 2006061736), rng.state);
    // Figure 93.2 (Replicate=3 ordered Drug=4, Treatment=4): 24 draws,
    // rows 3 1 2 4 / 2 1 3 4, 4 3 2 1 / 4 1 2 3, 3 2 4 1 / 1 4 2 3, end
    // seed 1400568975 (User's Guide figure and SAS 9.4 log).
    rng = .{ .state = 27371 };
    var f2 = [_]Factor{ .{ .name = "Replicate", .m = 3, .n = 3, .kind = .ordered }, .{ .name = "Drug", .m = 4, .n = 4, .kind = .random } };
    g = .{ .a = arena.allocator(), .rng = &rng, .factors = &f2, .treatments = &tr };
    try g.level(0, &.{});
    const want = [_][2][4]usize{ .{ .{ 3, 1, 2, 4 }, .{ 2, 1, 3, 4 } }, .{ .{ 4, 3, 2, 1 }, .{ 4, 1, 2, 3 } }, .{ .{ 3, 2, 4, 1 }, .{ 1, 4, 2, 3 } } };
    for (want, g.rows.items) |w, r| {
        try std.testing.expectEqualSlices(usize, &w[0], r.fields[0]);
        try std.testing.expectEqualSlices(usize, &w[1], r.fields[1]);
    }
    try std.testing.expectEqual(@as(u64, 1400568975), rng.state);
}

test "STAT-PLAN-004 PERM/COMB treatment wider than the lowest factor is one stream (SAS 9.4 reference)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var rng: Rng = .{ .state = 5 };
    // a=4 ordered b=2 ordered; u=3 of 4 perm: 123 124 132 ... consumed two
    // per row (SAS 9.4 lists 1 2 / 3 1 / 2 4 / 1 3); v=3 of 5 comb: 123 124
    // 125 -> 1 2 / 3 1 / 2 4 / 1 2.
    var f = [_]Factor{ .{ .name = "a", .m = 4, .n = 4, .kind = .ordered }, .{ .name = "b", .m = 2, .n = 2, .kind = .ordered } };
    var tr = [_]Factor{ .{ .name = "u", .m = 3, .n = 4, .kind = .perm }, .{ .name = "v", .m = 3, .n = 5, .kind = .comb } };
    var g: Gen = .{ .a = a, .rng = &rng, .factors = &f, .treatments = &tr };
    try g.level(0, &.{});
    const want_u = [_][2]usize{ .{ 1, 2 }, .{ 3, 1 }, .{ 2, 4 }, .{ 1, 3 } };
    const want_v = [_][2]usize{ .{ 1, 2 }, .{ 3, 1 }, .{ 2, 4 }, .{ 1, 2 } };
    for (g.rows.items, want_u, want_v) |r, wu, wv| {
        try std.testing.expectEqualSlices(usize, &wu, r.fields[1]);
        try std.testing.expectEqualSlices(usize, &wv, r.fields[2]);
    }
    // No random numbers drawn.
    try std.testing.expectEqual(@as(u64, 5), rng.state);
}

test "STAT-PLAN-004 enumeration and Monte Carlo checks of the selection designs" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // PERM m of n enumerates n!/(n-m)! arrangements and COMB m of n C(n,m)
    // combinations, each once, before cycling back to 1..m.
    var v = [_]usize{ 1, 2, 3 };
    var seen: usize = 1;
    nextArrangement(&v, 5);
    while (!std.mem.eql(usize, &v, &.{ 1, 2, 3 })) : (nextArrangement(&v, 5)) seen += 1;
    try std.testing.expectEqual(@as(usize, 60), seen);
    v = .{ 1, 2, 3 };
    seen = 1;
    nextCombination(&v, 5);
    while (!std.mem.eql(usize, &v, &.{ 1, 2, 3 })) : (nextCombination(&v, 5)) seen += 1;
    try std.testing.expectEqual(@as(usize, 10), seen);
    // RANDOM t=2 of 4 over N plans of one continuing stream: each of the 12
    // ordered pairs has probability 1/12 and each value inclusion
    // probability 1/2; the first value has mean 2.5 and variance 1.25.
    // Bounds: 5 binomial / Monte Carlo standard errors.
    const n_plans: usize = 24000;
    var rng: Rng = .{ .state = 12345 };
    var pair = [_]usize{0} ** 16;
    var incl = [_]usize{0} ** 4;
    var sum: f64 = 0;
    // A RANDOM treatment T=4 under a RANDOM plot factor D=4 (interleaved
    // draws): every one of the 24 treatment permutations has probability 1/24.
    var perms = std.AutoHashMap([4]usize, usize).init(a);
    for (0..n_plans) |_| {
        var f = [_]Factor{.{ .name = "t", .m = 2, .n = 4, .kind = .random }};
        var g: Gen = .{ .a = a, .rng = &rng, .factors = &f, .treatments = &.{} };
        try g.level(0, &.{});
        const s = g.rows.items[0].fields[0];
        pair[(s[0] - 1) * 4 + (s[1] - 1)] += 1;
        incl[s[0] - 1] += 1;
        incl[s[1] - 1] += 1;
        sum += @floatFromInt(s[0]);
        var f2 = [_]Factor{.{ .name = "D", .m = 4, .n = 4, .kind = .random }};
        var t2 = [_]Factor{.{ .name = "T", .m = 4, .n = 4, .kind = .random }};
        var g2: Gen = .{ .a = a, .rng = &rng, .factors = &f2, .treatments = &t2 };
        try g2.level(0, &.{});
        var key: [4]usize = undefined;
        @memcpy(&key, g2.rows.items[0].fields[1]);
        const e = try perms.getOrPut(key);
        if (!e.found_existing) e.value_ptr.* = 0;
        e.value_ptr.* += 1;
    }
    const nf: f64 = @floatFromInt(n_plans);
    for (0..4) |i| for (0..4) |j| {
        const c: f64 = @floatFromInt(pair[i * 4 + j]);
        if (i == j) {
            try std.testing.expectEqual(@as(f64, 0), c);
        } else {
            const p = 1.0 / 12.0;
            try std.testing.expect(@abs(c - nf * p) <= 5 * @sqrt(nf * p * (1 - p)));
        }
    };
    for (incl) |c| try std.testing.expect(@abs(@as(f64, @floatFromInt(c)) - nf / 2) <= 5 * @sqrt(nf * 0.25));
    try std.testing.expect(@abs(sum / nf - 2.5) <= 5 * @sqrt(1.25 / nf));
    try std.testing.expectEqual(@as(u32, 24), perms.count());
    var it = perms.valueIterator();
    while (it.next()) |c| {
        const p = 1.0 / 24.0;
        try std.testing.expect(@abs(@as(f64, @floatFromInt(c.*)) - nf * p) <= 5 * @sqrt(nf * p * (1 - p)));
    }
}

test "STAT-PLAN-005 RANDOM association maps: SAS streams, enumeration, Monte Carlo" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // SAS 9.4 OUT= listings and log end seeds (tests/corpus/stat_plan005_randomizing).
    var rng: Rng = .{ .state = 37430 };
    try std.testing.expectEqualSlices(usize, &.{ 3, 4, 2, 1 }, try assocPerm(a, &rng, 4));
    try std.testing.expectEqualSlices(usize, &.{ 4, 2, 1, 3 }, try assocPerm(a, &rng, 4));
    try std.testing.expectEqualSlices(usize, &.{ 3, 1, 2, 4 }, try assocPerm(a, &rng, 4));
    try std.testing.expectEqual(@as(u64, 1017088164), rng.state);
    rng = .{ .state = 27371 };
    try std.testing.expectEqualSlices(usize, &.{ 4, 2, 1, 3 }, try assocPerm(a, &rng, 4));
    try std.testing.expectEqual(@as(u64, 692779), rng.state);
    rng = .{ .state = 12345 };
    const h = try assocPerm(a, &rng, 5);
    try std.testing.expectEqualSlices(usize, &.{ 5, 1 }, h[0..2]);
    try std.testing.expectEqual(@as(u64, 394758506), rng.state);
    // Enumeration: the n! draw sequences (j_i in 0..i) map one-to-one onto
    // the n! permutations, so every map has probability exactly 1/n!.
    var seen = std.AutoHashMap([4]usize, void).init(a);
    for (0..24) |code| {
        var v = [4]usize{ 1, 2, 3, 4 };
        var c = code;
        var i: usize = 4;
        while (i > 0) {
            i -= 1;
            const j = c % (i + 1);
            c /= i + 1;
            std.mem.swap(usize, &v[i], &v[j]);
        }
        try seen.put(v, {});
    }
    try std.testing.expectEqual(@as(usize, 24), seen.count());
    // Monte Carlo, N = 24000 maps of n = 4: each permutation count ~ Bin(N,
    // 1/24): mean 1000, sd sqrt(N p (1-p)) = 30.96, bound 5 sd = 155; map(1)
    // is uniform on 1..4: mean 2.5, variance (n^2-1)/12 = 1.25, sd of the
    // mean sqrt(1.25/N) = 0.00722, bound 5 sd = 0.0361; P(map(1)=k) = 1/4
    // with sd sqrt(p(1-p)/N) = 0.0028, bound 5 sd = 0.014.
    var counts = std.AutoHashMap([4]usize, usize).init(a);
    var first = [4]usize{ 0, 0, 0, 0 };
    var sum: f64 = 0;
    rng = .{ .state = 20261128 };
    const N = 24000;
    for (0..N) |_| {
        const v = try assocPerm(a, &rng, 4);
        const g = try counts.getOrPut(v[0..4].*);
        if (!g.found_existing) g.value_ptr.* = 0;
        g.value_ptr.* += 1;
        first[v[0] - 1] += 1;
        sum += @floatFromInt(v[0]);
    }
    try std.testing.expectEqual(@as(usize, 24), counts.count());
    var it = counts.valueIterator();
    while (it.next()) |c| try std.testing.expect(@abs(@as(f64, @floatFromInt(c.*)) - 1000.0) <= 155.0);
    try std.testing.expect(@abs(sum / N - 2.5) <= 0.0361);
    for (first) |c| try std.testing.expect(@abs(@as(f64, @floatFromInt(c)) / N - 0.25) <= 0.014);
}
