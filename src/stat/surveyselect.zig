//! PROC SURVEYSELECT (SAS/STAT 15.4 ch.124, PDF pp.10201-10284), STAT-SURVEYSELECT-001:
//! PROC statement (DATA=, OUT=, METHOD=SRS|URS, SAMPSIZE=/N= number, list or
//! secondary data set, SAMPRATE= number, SEED=, RANUNI, OUTSEED, OUTHITS,
//! SELECTALL, STRATUMSEED=NONE, NOPRINT), STRATA, ID and SIZE, the Sample
//! Selection Summary listing and the OUT= sample. Every other method, option
//! and statement is a loud D-009 gap owned by a later SURVEYSELECT ticket.
//!
//! Random streams (established by SAS 9.4 runs, 2026-11-28):
//!   * default generator = the RAND MT19937 stream seeded like CALL STREAMINIT
//!     (functions.zig mtSeed/mtNext), one word per uniform; RANUNI = the classic
//!     Lehmer stream started at SEED=.
//!   * SRS = Floyd's ordered hash table: for j = N-k+1..N, t = floor(u*j)+1,
//!     insert t, or j when t is already chosen; k = n, except when 2n > N,
//!     where k = N-n units are drawn and EXCLUDED (verified n=3 of N=4,
//!     direct at n=2 of N=4). Selected units keep input order.
//!   * URS = n draws t = floor(u*N)+1, hits counted per unit.
//!   * MT strata: stratum seed = SEED= for the first stratum that needs random
//!     selection; each later one takes floor(u*(2^31-1)) of the next uniform of
//!     a master MT stream seeded with SEED= (certainty strata, n = N under SRS,
//!     consume nothing and show the pending seed). STRATUMSEED=NONE = one MT
//!     stream across strata. RANUNI strata share one stream; InitialSeed is
//!     its state at the stratum start.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const parser = @import("../parser.zig");
const lex = @import("../lexer.zig");
const fns = @import("../functions.zig");
const fmt = @import("../format.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Value = @import("../value.zig").Value;
const A = std.mem.Allocator;
const Out = std.ArrayList(u8);
const eq = std.ascii.eqlIgnoreCase;

pub const Method = enum { srs, urs };
const SizeKind = enum { none, number, list, dataset };

pub const Spec = struct {
    data: ?[]const u8 = null,
    out: ?[]const u8 = null,
    out_opts: []const lex.Token = &.{},
    method: ?Method = null,
    n_kind: SizeKind = .none,
    n_num: f64 = 0,
    n_list: []const f64 = &.{},
    n_ds: []const u8 = "",
    rate: ?f64 = null,
    seed: ?f64 = null,
    ranuni: bool = false,
    outseed: bool = false,
    outhits: bool = false,
    selectall: bool = false,
    stratumseed_none: bool = false,
    noprint: bool = false,
    strata: []const []const u8 = &.{},
    ids: []const []const u8 = &.{},
    size: ?[]const u8 = null,
};

fn at(t: []const lex.Token, i: usize, tag: lex.Tag) bool {
    return i < t.len and t[i].tag == tag;
}
fn line(t: []const lex.Token, i: usize) usize {
    return if (i < t.len) t[i].line else 0;
}

fn invalid(cx: proc.ProcCtx, t: []const lex.Token, i: usize) diag.Error {
    return cx.diags.fail(error.ParseError, line(t, i), "PROC SURVEYSELECT: invalid statement or token {s}", .{if (i < t.len and t[i].text.len > 0) t[i].text else "<end or operator>"});
}

fn number(cx: proc.ProcCtx, t: []const lex.Token, i: *usize) diag.Error!f64 {
    var neg = false;
    if (at(t, i.*, .minus) or at(t, i.*, .plus)) {
        neg = at(t, i.*, .minus);
        i.* += 1;
    }
    if (!at(t, i.*, .number)) return invalid(cx, t, i.*);
    const v = std.fmt.parseFloat(f64, t[i.*].text) catch return invalid(cx, t, i.*);
    i.* += 1;
    return if (neg) -v else v;
}

fn member(cx: proc.ProcCtx, t: []const lex.Token, i: usize, into: *[]const u8, opts: ?*[]const lex.Token) diag.Error!usize {
    if (!at(t, i, .name)) return invalid(cx, t, i);
    var j = i + 1;
    var name = t[i].text;
    if (at(t, j, .dot)) {
        if (!at(t, j + 1, .name)) return invalid(cx, t, j + 1);
        name = try std.fmt.allocPrint(cx.arena, "{s}.{s}", .{ name, t[j + 1].text });
        j += 2;
    }
    if (at(t, j, .lparen)) {
        const k = proc.skipParen(t, j);
        if (opts) |o| o.* = t[j + 1 .. k - 1] else return proc.failGap(cx.diags, line(t, j), "PROC SURVEYSELECT: data set options on this data set are not implemented", .{});
        j = k;
    }
    into.* = name;
    return j;
}

fn qualified(a: A, name: []const u8) ![]const u8 {
    const up = try std.ascii.allocUpperString(a, name);
    return if (std.mem.indexOfScalar(u8, name, '.') == null) try std.fmt.allocPrint(a, "WORK.{s}", .{up}) else up;
}

/// Member name as the summary table shows it (verified: `A`, not `WORK.A`).
fn memberUpper(a: A, name: []const u8) ![]const u8 {
    const m = if (std.mem.lastIndexOfScalar(u8, name, '.')) |k| name[k + 1 ..] else name;
    return std.ascii.allocUpperString(a, m);
}

/// Documented PROC options that belong to later SURVEYSELECT tickets.
const gap_opts = [_][]const u8{ "certsize", "groups", "interval", "jtprobs", "maxsize", "minsize", "nmax", "nmin", "outall", "outsize", "outsort", "reps", "rep", "sortsize", "start", "stats", "strategy", "nosample", "control", "round", "alloc", "out_all", "outallhits" };
const gap_methods = [_][]const u8{ "srs2", "sys", "seq", "bernoulli", "ber", "poisson", "pps", "pps_brewer", "pps_murthy", "pps_sampford", "pps_seq", "pps_sys", "pps_wr", "seq_poisson", "balbootstrap", "balbs", "bootstrap" };

fn inList(list: []const []const u8, w: []const u8) bool {
    for (list) |x| if (eq(x, w)) return true;
    return false;
}

pub fn parse(cx: proc.ProcCtx, t: []const lex.Token) diag.Error!Spec {
    const a = cx.arena;
    const gap = proc.failGap;
    var s: Spec = .{};
    var i: usize = 2;
    while (i < t.len and !at(t, i, .semicolon) and !at(t, i, .eof)) {
        if (!at(t, i, .name)) return invalid(cx, t, i);
        const o = t[i].text;
        const valued = at(t, i + 1, .eq);
        const l = t[i].line;
        if (valued and eq(o, "data")) {
            var n: []const u8 = "";
            i = try member(cx, t, i + 2, &n, null);
            s.data = n;
        } else if (valued and eq(o, "out")) {
            var n: []const u8 = "";
            i = try member(cx, t, i + 2, &n, &s.out_opts);
            s.out = n;
        } else if (valued and (eq(o, "method") or eq(o, "m"))) {
            i += 2;
            if (!at(t, i, .name)) return invalid(cx, t, i);
            const m = t[i].text;
            if (eq(m, "srs")) s.method = .srs else if (eq(m, "urs")) s.method = .urs else if (inList(&gap_methods, m))
                return gap(cx.diags, l, "PROC SURVEYSELECT: METHOD={s} is not implemented (later STAT-SURVEYSELECT tickets)", .{m})
            else
                return invalid(cx, t, i);
            i += 1;
            if (at(t, i, .lparen)) return gap(cx.diags, l, "PROC SURVEYSELECT: METHOD= suboptions are not implemented", .{});
        } else if (valued and (eq(o, "sampsize") or eq(o, "n"))) {
            i += 2;
            if (at(t, i, .lparen)) {
                var vals: std.ArrayList(f64) = .empty;
                i += 1;
                while (!at(t, i, .rparen)) {
                    if (i >= t.len or at(t, i, .semicolon)) return invalid(cx, t, i);
                    if (at(t, i, .comma)) {
                        i += 1;
                        continue;
                    }
                    try vals.append(a, try number(cx, t, &i));
                }
                i += 1;
                s.n_kind = .list;
                s.n_list = vals.items;
            } else if (at(t, i, .name)) {
                var n: []const u8 = "";
                i = try member(cx, t, i, &n, null);
                s.n_kind = .dataset;
                s.n_ds = n;
            } else {
                s.n_num = try number(cx, t, &i);
                s.n_kind = .number;
            }
        } else if (valued and (eq(o, "samprate") or eq(o, "rate"))) {
            i += 2;
            if (!at(t, i, .number)) return gap(cx.diags, l, "PROC SURVEYSELECT: SAMPRATE= lists and data sets are not implemented", .{});
            s.rate = try number(cx, t, &i);
        } else if (valued and eq(o, "seed")) {
            i += 2;
            if (at(t, i, .name)) return gap(cx.diags, l, "PROC SURVEYSELECT: SEED=SAS-data-set is not implemented", .{});
            s.seed = try number(cx, t, &i);
        } else if (valued and eq(o, "stratumseed")) {
            i += 2;
            if (at(t, i, .name) and eq(t[i].text, "none")) {
                s.stratumseed_none = true;
                i += 1;
            } else return gap(cx.diags, l, "PROC SURVEYSELECT: STRATUMSEED= values other than NONE are not implemented", .{});
        } else if (!valued and eq(o, "ranuni")) {
            s.ranuni = true;
            i += 1;
        } else if (!valued and eq(o, "outseed")) {
            s.outseed = true;
            i += 1;
        } else if (!valued and eq(o, "outhits")) {
            s.outhits = true;
            i += 1;
        } else if (!valued and eq(o, "selectall")) {
            s.selectall = true;
            i += 1;
        } else if (!valued and eq(o, "noprint")) {
            s.noprint = true;
            i += 1;
        } else if (inList(&gap_opts, o) or eq(o, "outsize")) {
            return gap(cx.diags, l, "PROC SURVEYSELECT: the {s} option is not implemented (later STAT-SURVEYSELECT tickets)", .{o});
        } else return invalid(cx, t, i);
    }
    if (!at(t, i, .semicolon)) return invalid(cx, t, i);
    i += 1;

    var strata: std.ArrayList([]const u8) = .empty;
    var ids: std.ArrayList([]const u8) = .empty;
    while (i < t.len and !at(t, i, .eof)) {
        if (at(t, i, .semicolon)) {
            i += 1;
            continue;
        }
        var end = i;
        while (end < t.len and !at(t, end, .semicolon) and !at(t, end, .eof)) end += 1;
        if (!at(t, i, .name)) return invalid(cx, t, i);
        const word = t[i].text;
        const l = t[i].line;
        if (eq(word, "run") or eq(word, "quit")) {
            if (end != i + 1) return invalid(cx, t, i + 1);
        } else if (eq(word, "strata")) {
            if (strata.items.len > 0) return gap(cx.diags, l, "PROC SURVEYSELECT: a second STRATA statement is not verified", .{});
            for (t[i + 1 .. end]) |tk| {
                if (tk.tag == .slash) return gap(cx.diags, l, "PROC SURVEYSELECT: STRATA statement options (allocation) are not implemented", .{});
                if (tk.tag != .name) return invalid(cx, t, i);
                if (eq(tk.text, "descending") or eq(tk.text, "notsorted")) return gap(cx.diags, l, "PROC SURVEYSELECT: STRATA {s} is not implemented", .{tk.text});
                try strata.append(a, tk.text);
            }
            if (strata.items.len == 0) return invalid(cx, t, i + 1);
        } else if (eq(word, "id")) {
            for (t[i + 1 .. end]) |tk| {
                if (tk.tag != .name) return gap(cx.diags, l, "PROC SURVEYSELECT: variable lists in the ID statement are not implemented", .{});
                try ids.append(a, tk.text);
            }
        } else if (eq(word, "size")) {
            if (end != i + 2 or !at(t, i + 1, .name)) return invalid(cx, t, i + 1);
            s.size = t[i + 1].text;
        } else if (eq(word, "freq")) {
            return gap(cx.diags, l, "PROC SURVEYSELECT: the FREQ statement (sample allocation with NOSAMPLE) is not implemented", .{});
        } else if (eq(word, "control") or eq(word, "samplingunit") or eq(word, "cluster") or eq(word, "by")) {
            return gap(cx.diags, l, "PROC SURVEYSELECT: the {s} statement is not implemented (later STAT-SURVEYSELECT tickets)", .{word});
        } else if (eq(word, "where")) {
            // Applied by procInputObs.
        } else if (parser.isMidStepSkippable(word)) {
            try parser.noteUnexecuted(cx.diags, t[i..end]);
        } else return invalid(cx, t, i);
        i = end + 1;
    }
    s.strata = strata.items;
    s.ids = ids.items;
    return s;
}

/// MT19937 stream seeded like CALL STREAMINIT(seed).
const Mt = struct {
    mt: [fns.MT_N]u32 = undefined,
    mti: usize = fns.MT_N,
    fn init(seed: u32) Mt {
        var m: Mt = .{};
        fns.mtSeed(&m.mt, seed);
        return m;
    }
    fn uniform(m: *Mt) f64 {
        return fns.wordUniform(fns.mtNext(&m.mt, &m.mti));
    }
};

const Stream = union(enum) {
    mt: *Mt,
    lehmer: *u64,
    fn uniform(st: Stream) f64 {
        return switch (st) {
            .mt => |m| m.uniform(),
            .lehmer => |x| fns.classicUniform(x),
        };
    }
};

/// Floyd's ordered hash table selection of n of N (1-based positions,
/// ascending), with the verified complement rule for 2n > N.
pub fn floydSelect(a: A, st: Stream, big_n: usize, n: usize) ![]bool {
    const chosen = try a.alloc(bool, big_n + 1);
    @memset(chosen, false);
    const comp = 2 * n > big_n;
    const k = if (comp) big_n - n else n;
    var j = big_n - k + 1;
    while (j <= big_n) : (j += 1) {
        const tt: usize = @as(usize, @intFromFloat(@floor(st.uniform() * @as(f64, @floatFromInt(j))))) + 1;
        if (chosen[tt]) chosen[j] = true else chosen[tt] = true;
    }
    if (comp) for (chosen[1..]) |*c| {
        c.* = !c.*;
    };
    return chosen[1..];
}

/// Unrestricted random sampling: hits per unit from n draws.
pub fn ursSelect(a: A, st: Stream, big_n: usize, n: usize) ![]usize {
    const hits = try a.alloc(usize, big_n);
    @memset(hits, 0);
    for (0..n) |_| {
        const tt: usize = @intFromFloat(@floor(st.uniform() * @as(f64, @floatFromInt(big_n))));
        hits[@min(tt, big_n - 1)] += 1;
    }
    return hits;
}

/// Next stratum seed from the master MT stream (verified floor(u*(2^31-1))).
pub fn nextStratumSeed(master: *Mt) u32 {
    return @intFromFloat(@floor(master.uniform() * 2147483647.0));
}

fn cellKey(a: A, v: Value) ![]const u8 {
    return switch (v) {
        .str => |x| std.mem.trimEnd(u8, x, " "),
        .num => |x| try std.fmt.allocPrint(a, "{d}", .{x}),
    };
}

fn stratumText(a: A, ds: *const Dataset, rep: []const Value, cols: []const usize) ![]const u8 {
    var b: Out = .empty;
    for (cols, 0..) |c, k| {
        if (k > 0) try b.append(a, ' ');
        try b.print(a, "{s}={s}", .{ ds.columns.items[c].name, std.mem.trim(u8, try proc.cellText(a, rep[c]), " ") });
    }
    try b.append(a, '.');
    return b.items;
}

fn best8(a: A, x: f64) ![]const u8 {
    return fmt.bestNumW(a, x, 8);
}

const Row = struct { label: []const u8, value: []const u8, char: bool = false };

fn table(a: A, out: *Out, rows: []const Row, two_col_min: ?usize) !void {
    var lw: usize = 0;
    var vw: usize = 0;
    var cw: usize = 0;
    for (rows) |r| {
        lw = @max(lw, r.label.len);
        vw = @max(vw, r.value.len);
        if (r.char) cw = @max(cw, r.value.len);
    }
    // Verified widths: method table = label + 4 + longest value; summary table
    // = label + 2 + max(12, longest data set name + 2).
    // ponytail: the +2 rule for names is verified at a 13-character name only.
    const gapw: usize = if (two_col_min == null) 4 else 2;
    const w = if (two_col_min) |m| @max(m, @max(vw, if (cw > 0) cw + 2 else 0)) else vw;
    for (rows) |r| {
        try out.appendSlice(a, r.label);
        try out.appendNTimes(a, ' ', lw - r.label.len + gapw + (w - r.value.len));
        try out.appendSlice(a, r.value);
        try out.append(a, '\n');
    }
}

pub fn run(cx: proc.ProcCtx, out: *Out, t: []const lex.Token) diag.Error!void {
    const a = cx.arena;
    const gap = proc.failGap;
    const s = try parse(cx, t);
    const l0 = line(t, 0);
    const raw = (if (s.data) |n| cx.lib.find(n) else proc.lastDataset(cx.lib)) orelse {
        if (s.data) |n| return cx.diags.fail(error.ParseError, l0, "File {s}.DATA does not exist.", .{try qualified(a, n)});
        return cx.diags.fail(error.ParseError, l0, "There is not a default input data set (_LAST_ is _NULL_).", .{});
    };
    const ds = (try proc.procInputObs(a, raw, t, cx.diags)).ds;

    // Method default (p.10216): PPS with a SIZE statement, else SRS.
    const method: Method = s.method orelse blk: {
        if (s.size != null) return gap(cx.diags, l0, "PROC SURVEYSELECT: METHOD=PPS (the default with a SIZE statement) is not implemented (later STAT-SURVEYSELECT tickets)", .{});
        break :blk .srs;
    };
    if (s.size) |_| {
        // Verified (SAS 9.4) for SRS; other equal-probability methods unverified.
        if (method == .srs) return cx.diags.fail(error.ParseError, l0, "A SIZE statement may not be specified with METHOD=SRS.", .{});
        return gap(cx.diags, l0, "PROC SURVEYSELECT: a SIZE statement with METHOD=URS is not verified", .{});
    }
    if (s.n_kind == .none and s.rate == null) return gap(cx.diags, l0, "PROC SURVEYSELECT: a request without SAMPSIZE= or SAMPRATE= is not verified", .{});
    if (s.n_kind != .none and s.rate != null) return gap(cx.diags, l0, "PROC SURVEYSELECT: SAMPSIZE= together with SAMPRATE= is not verified", .{});
    if (s.n_kind == .number and s.n_num <= 0) return cx.diags.fail(error.ParseError, l0, "The value SAMPSIZE={d} is not a positive integer.", .{s.n_num});
    if (s.n_kind == .number and s.n_num != @trunc(s.n_num)) return gap(cx.diags, l0, "PROC SURVEYSELECT: a noninteger SAMPSIZE= is not verified", .{});
    if (s.rate) |r| if (!(r > 0 and r <= 1)) return gap(cx.diags, l0, "PROC SURVEYSELECT: SAMPRATE= outside (0,1] is not verified", .{});
    if (s.strata.len > 1 and s.n_kind == .dataset) return gap(cx.diags, l0, "PROC SURVEYSELECT: a SAMPSIZE= data set with more than one STRATA variable is not verified", .{});
    if (s.strata.len == 0 and (s.n_kind == .list or s.n_kind == .dataset)) return gap(cx.diags, l0, "PROC SURVEYSELECT: a SAMPSIZE= list or data set without STRATA is not verified", .{});
    if (s.strata.len == 0 and s.outseed and s.ranuni) return gap(cx.diags, l0, "PROC SURVEYSELECT: OUTSEED with RANUNI is not verified", .{});
    if (s.outseed and s.stratumseed_none) return gap(cx.diags, l0, "PROC SURVEYSELECT: OUTSEED with STRATUMSEED=NONE is not verified", .{});
    if (s.outhits and method != .urs) return gap(cx.diags, l0, "PROC SURVEYSELECT: OUTHITS without METHOD=URS is not verified", .{});
    if (s.selectall and method != .srs) return gap(cx.diags, l0, "PROC SURVEYSELECT: SELECTALL with METHOD=URS is not verified", .{});
    if (s.ranuni and s.stratumseed_none) return gap(cx.diags, l0, "PROC SURVEYSELECT: RANUNI with STRATUMSEED=NONE is not verified", .{});

    // Seed (p.10221): positive integer; otherwise the clock.
    var seed: u32 = undefined;
    if (s.seed) |v| {
        if (v >= 2147483647) return gap(cx.diags, l0, "PROC SURVEYSELECT: SEED= values of 2147483647 or more are not implemented", .{});
        if (v != @trunc(v)) return gap(cx.diags, l0, "PROC SURVEYSELECT: a noninteger SEED= is not verified", .{});
    }
    if (s.seed != null and s.seed.? >= 1) {
        seed = @intFromFloat(s.seed.?);
    } else {
        // ponytail: SAS's clock-to-seed mapping is not published (verified
        // only that SEED=0 / SEED=-5 print a clock-derived seed).
        const secs: u64 = @intCast(@max(fns.currentSecondOfDay() + 86400 * @mod(fns.currentSasDate(), 20000), 1));
        seed = @intCast(secs % 2147483646 + 1);
    }

    const out_name = s.out orelse blk: {
        var k: usize = 1;
        while (cx.lib.find(try std.fmt.allocPrint(a, "DATA{d}", .{k})) != null) k += 1;
        break :blk try std.fmt.allocPrint(a, "DATA{d}", .{k});
    };
    const out_q = try qualified(a, out_name);
    const o = try a.create(Dataset);
    o.* = Dataset.init(a, out_name);

    if (ds.rows.items.len == 0) {
        // Verified (SAS 9.4): NOTE, an OUT= data set with no variables, no listing.
        try cx.diags.note(l0, "No observations in the DATA= input data set.", .{});
        try cx.lib.put(out_name, o);
        try cx.diags.note(0, "The data set {s} has 0 observations and 0 variables.", .{out_q});
        return;
    }

    // Variable roles.
    const scols = try a.alloc(usize, s.strata.len);
    for (s.strata, scols) |n, *c| c.* = ds.indexOf(n) orelse return cx.diags.fail(error.ParseError, l0, "Variable {s} not found.", .{try std.ascii.allocUpperString(a, n)});
    var keep: std.ArrayList(usize) = .empty;
    try keep.appendSlice(a, scols);
    if (s.ids.len > 0) {
        for (s.ids) |n| {
            const c = ds.indexOf(n) orelse return cx.diags.fail(error.ParseError, l0, "Variable {s} not found.", .{try std.ascii.allocUpperString(a, n)});
            if (std.mem.indexOfScalar(usize, keep.items, c) == null) try keep.append(a, c);
        }
    } else for (0..ds.columns.items.len) |c| {
        if (std.mem.indexOfScalar(usize, keep.items, c) == null) try keep.append(a, c);
    }
    for (keep.items) |c| _ = try o.addColumnLike(ds.columns.items[c].name, ds.columns.items[c]);
    const stratified = s.strata.len > 0;
    if (method == .urs) _ = try o.addColumn("NumberHits", .num);
    if (s.outseed) _ = try o.addColumn("InitialSeed", .num);
    if (stratified) {
        _ = try o.addColumn(if (method == .srs) "SelectionProb" else "ExpectedHits", .num);
        _ = try o.addColumn("SamplingWeight", .num);
    }
    // ponytail: SAS variable labels on the added variables are not verified.

    // Strata (verified: ascending order required, missing is a level).
    var groups: []proc.BySlice = undefined;
    if (stratified) {
        groups = try proc.bySlices(a, ds.rows.items, scols);
        const desc = try a.alloc(bool, scols.len);
        @memset(desc, false);
        if (groups.len > 1) for (groups[1..], groups[0 .. groups.len - 1]) |nx, pv| {
            if (proc.byOrderViolation(nx.rep.?, pv.rep.?, scols, desc, ds.sortseq_linguistic orelse @import("../io.zig").global_sortseq_linguistic)) |k| {
                const ci = scols[k];
                const nm = ds.columns.items[ci].name;
                return cx.diags.fail(error.ParseError, 0, "Data set {s} is not sorted in ascending sequence. The current BY group has {s} = {s} and the next BY group has {s} = {s}.", .{ try qualified(a, ds.name), nm, std.mem.trim(u8, try proc.cellText(a, pv.rep.?[ci]), " "), nm, std.mem.trim(u8, try proc.cellText(a, nx.rep.?[ci]), " ") });
            }
        };
    } else {
        groups = try a.alloc(proc.BySlice, 1);
        groups[0] = .{ .rep = ds.rows.items[0], .rows = ds.rows.items };
    }

    // Secondary SAMPSIZE= data set (p.10248): _NSIZE_ or SampleSize, STRATA
    // variables of the same type and length.
    var sec: ?*Dataset = null;
    var sec_n: usize = 0;
    var sec_s: usize = 0;
    var sec_len_ok = true;
    if (s.n_kind == .dataset) {
        sec = cx.lib.find(s.n_ds) orelse return cx.diags.fail(error.ParseError, l0, "File {s}.DATA does not exist.", .{try qualified(a, s.n_ds)});
        sec_n = sec.?.indexOf("_NSIZE_") orelse sec.?.indexOf("SampleSize") orelse return gap(cx.diags, l0, "PROC SURVEYSELECT: a SAMPSIZE= data set without _NSIZE_ or SampleSize is not verified", .{});
        sec_s = sec.?.indexOf(s.strata[0]) orelse return gap(cx.diags, l0, "PROC SURVEYSELECT: a SAMPSIZE= data set without the STRATA variable is not verified", .{});
        const dc = ds.columns.items[scols[0]];
        const sc = sec.?.columns.items[sec_s];
        if (dc.type != sc.type) return gap(cx.diags, l0, "PROC SURVEYSELECT: a SAMPSIZE= STRATA variable of another type is not verified", .{});
        // Verified (SAS 9.4): a $8 key against a $1 STRATA variable matches no stratum.
        if (dc.type == .char and (dc.len orelse 8) != (sc.len orelse 8)) sec_len_ok = false;
    }

    // Selection.
    var master = Mt.init(seed);
    var shared = Mt.init(seed);
    var lehmer: u64 = seed;
    var pending: u32 = seed;
    var n_strata: usize = 0;
    var total: usize = 0;
    var sum_rate_n: usize = 0;
    const width = o.columns.items.len;
    const vals = try a.alloc(Value, width);
    for (groups, 0..) |g, gi| {
        const big_n = g.rows.len;
        var n: usize = undefined;
        switch (s.n_kind) {
            .number => n = @intFromFloat(s.n_num),
            .list => {
                if (gi >= s.n_list.len) {
                    try finish(cx, s, o, out_name);
                    return cx.diags.fail(error.ParseError, l0, "The number of values in the SAMPSIZE= list must equal the number of strata. There are more strata than SAMPSIZE= values.", .{});
                }
                const v = s.n_list[gi];
                if (!(v >= 1) or v != @trunc(v)) return gap(cx.diags, l0, "PROC SURVEYSELECT: a nonpositive or noninteger SAMPSIZE= list value is not verified", .{});
                n = @intFromFloat(v);
            },
            .dataset => {
                const key = try cellKey(a, g.rep.?[scols[0]]);
                var found: ?f64 = null;
                if (sec_len_ok) for (sec.?.rows.items) |r| {
                    if (std.mem.eql(u8, try cellKey(a, r[sec_s]), key)) {
                        found = r[sec_n].num;
                        break;
                    }
                };
                const stxt = try stratumText(a, ds, g.rep.?, scols);
                if (found == null) {
                    try cx.diags.recoverableErr(l0, "The SAMPSIZE input data set does not contain a stratum to match the current stratum of the DATA= input data set.", .{});
                    try cx.diags.note(l0, "The above message was for the following stratum:\n      {s}", .{stxt});
                    continue;
                }
                const v = found.?;
                if (std.math.isNan(v)) {
                    try cx.diags.recoverableErr(l0, "The value of _NSIZE_ from the SAMPSIZE= input data set is missing.", .{});
                    try cx.diags.note(l0, "The above message was for the following stratum:\n      {s}", .{stxt});
                    continue;
                }
                if (!(v >= 1) or v != @trunc(v)) return gap(cx.diags, l0, "PROC SURVEYSELECT: a nonpositive or noninteger _NSIZE_ value is not verified", .{});
                n = @intFromFloat(v);
            },
            .none => {
                // SAMPRATE= (p.10220) rounds n = rate*N up; verified 0.3*20 = 6.
                // ponytail: the 1e-9 fuzz guards the binary product only.
                n = @intFromFloat(@max(1, @ceil(s.rate.? * @as(f64, @floatFromInt(big_n)) - 1e-9)));
                sum_rate_n += n;
            },
        }
        if (method == .srs and n > big_n) {
            if (s.selectall) {
                try cx.diags.note(l0, "The sample size, {d}, is greater than the number of sampling units, {d}. The SELECTALL option includes all units in the sample.", .{ n, big_n });
                n = big_n;
            } else if (stratified) {
                return gap(cx.diags, l0, "PROC SURVEYSELECT: a stratum sample size above the stratum size is not verified", .{});
            } else return cx.diags.fail(error.ParseError, l0, "The sample size, {d}, is greater than the number of sampling units, {d}.", .{ n, big_n });
        }
        n_strata += 1;
        total += n;

        // Stream for this stratum.
        const random = method == .urs or n < big_n;
        var local: Mt = undefined;
        var init_seed: u32 = pending;
        var st: Stream = undefined;
        if (s.ranuni) {
            init_seed = @intCast(lehmer);
            st = .{ .lehmer = &lehmer };
        } else if (s.stratumseed_none or !stratified) {
            st = .{ .mt = &shared };
        } else {
            local = Mt.init(pending);
            st = .{ .mt = &local };
        }
        var chosen: []bool = undefined;
        var hits: []usize = undefined;
        if (method == .srs) {
            if (random) chosen = try floydSelect(a, st, big_n, n) else {
                chosen = try a.alloc(bool, big_n);
                @memset(chosen, true);
            }
        } else hits = try ursSelect(a, st, big_n, n);
        if (random and stratified and !s.ranuni and !s.stratumseed_none) pending = nextStratumSeed(&master);

        const fn_: f64 = @floatFromInt(n);
        const fN: f64 = @floatFromInt(big_n);
        for (g.rows, 0..) |row, r| {
            const h: usize = if (method == .srs) @intFromBool(chosen[r]) else hits[r];
            if (h == 0) continue;
            var c: usize = 0;
            for (keep.items) |kc| {
                vals[c] = row[kc];
                c += 1;
            }
            if (method == .urs) {
                vals[c] = .{ .num = @floatFromInt(h) };
                c += 1;
            }
            if (s.outseed) {
                vals[c] = .{ .num = @floatFromInt(init_seed) };
                c += 1;
            }
            if (stratified) {
                vals[c] = .{ .num = fn_ / fN };
                vals[c + 1] = .{ .num = fN / fn_ };
            }
            const copies = if (s.outhits) h else 1;
            for (0..copies) |_| try o.appendRow(vals);
        }
    }

    if (!s.noprint) {
        try out.appendSlice(a, "\nThe SURVEYSELECT Procedure\n\n");
        var r1: std.ArrayList(Row) = .empty;
        try r1.append(a, .{ .label = "Selection Method", .value = if (method == .srs) "Simple Random Sampling" else "Unrestricted Random Sampling" });
        // Verified: "Strata Variables" lists one name per line.
        for (scols, 0..) |c, k| try r1.append(a, .{ .label = if (k > 0) "" else if (scols.len > 1) "Strata Variables" else "Strata Variable", .value = ds.columns.items[c].name });
        try table(a, out, r1.items, null);
        try out.append(a, '\n');
        var r2: std.ArrayList(Row) = .empty;
        try r2.append(a, .{ .label = "Input Data Set", .value = try memberUpper(a, ds.name), .char = true });
        try r2.append(a, .{ .label = "Random Number Seed", .value = try std.fmt.allocPrint(a, "{d}", .{seed}) });
        if (stratified) {
            if (s.n_kind == .dataset) try r2.append(a, .{ .label = "Sample Size Data Set", .value = try memberUpper(a, s.n_ds), .char = true });
            if (s.n_kind == .number) try r2.append(a, .{ .label = "Stratum Sample Size", .value = try std.fmt.allocPrint(a, "{d}", .{@as(u64, @intFromFloat(s.n_num))}) });
            if (s.rate) |r| try r2.append(a, .{ .label = "Stratum Sampling Rate", .value = try best8(a, r) });
            try r2.append(a, .{ .label = "Number of Strata", .value = try std.fmt.allocPrint(a, "{d}", .{n_strata}) });
            try r2.append(a, .{ .label = "Total Sample Size", .value = try std.fmt.allocPrint(a, "{d}", .{total}) });
        } else {
            const fN: f64 = @floatFromInt(ds.rows.items.len);
            const fn_: f64 = @floatFromInt(total);
            if (s.rate) |r| try r2.append(a, .{ .label = "Sampling Rate", .value = try best8(a, r) });
            try r2.append(a, .{ .label = "Sample Size", .value = try std.fmt.allocPrint(a, "{d}", .{total}) });
            try r2.append(a, .{ .label = if (method == .srs) "Selection Probability" else "Expected Number of Hits", .value = try best8(a, fn_ / fN) });
            try r2.append(a, .{ .label = "Sampling Weight", .value = try best8(a, fN / fn_) });
        }
        try r2.append(a, .{ .label = "Output Data Set", .value = try memberUpper(a, out_name), .char = true });
        try table(a, out, r2.items, 12);
    }
    try finish(cx, s, o, out_name);
}

fn finish(cx: proc.ProcCtx, s: Spec, o: *Dataset, out_name: []const u8) diag.Error!void {
    if (s.out_opts.len > 0) try @import("../io.zig").applyDatasetOptions(cx.arena, o, s.out_opts, cx.diags, false);
    try cx.lib.put(out_name, o);
    try cx.diags.note(0, "The data set {s} has {d} observations and {d} variables.", .{ try qualified(cx.arena, out_name), o.rows.items.len, o.columns.items.len });
}

fn positions(sel: []const bool, buf: []usize) []usize {
    var k: usize = 0;
    for (sel, 0..) |b, i| if (b) {
        buf[k] = i + 1;
        k += 1;
    };
    return buf[0..k];
}

test "STAT-SURVEYSELECT-001 Floyd SRS, complement rule and URS match SAS 9.4 samples" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var buf: [32]usize = undefined;
    // SAS 9.4: N=10 n=3 SEED=1 -> units 6 8 9; N=20 n=7 SEED=12345 -> 6 9 10 13 15 17 18.
    var m1 = Mt.init(1);
    try std.testing.expectEqualSlices(usize, &.{ 6, 8, 9 }, positions(try floydSelect(a, .{ .mt = &m1 }, 10, 3), &buf));
    var m2 = Mt.init(12345);
    try std.testing.expectEqualSlices(usize, &.{ 6, 9, 10, 13, 15, 17, 18 }, positions(try floydSelect(a, .{ .mt = &m2 }, 20, 7), &buf));
    // RANUNI SEED=1 N=10 n=3 -> 2 4 9.
    var x: u64 = 1;
    try std.testing.expectEqualSlices(usize, &.{ 2, 4, 9 }, positions(try floydSelect(a, .{ .lehmer = &x }, 10, 3), &buf));
    // Complement (2n > N): stratum seed 1066120542, N=4 n=3 -> 1 2 4.
    var m3 = Mt.init(1066120542);
    try std.testing.expectEqualSlices(usize, &.{ 1, 2, 4 }, positions(try floydSelect(a, .{ .mt = &m3 }, 4, 3), &buf));
    // Stratum seeds from the SEED=7 and SEED=123 master streams.
    var ms = Mt.init(7);
    try std.testing.expectEqual(@as(u32, 1768261886), nextStratumSeed(&ms));
    try std.testing.expectEqual(@as(u32, 1317718778), nextStratumSeed(&ms));
    try std.testing.expectEqual(@as(u32, 255889100), nextStratumSeed(&ms));
    var ms2 = Mt.init(123);
    try std.testing.expectEqual(@as(u32, 1249191403), nextStratumSeed(&ms2));
    // URS SEED=99 N=20 n=6 -> hits 2:1 9:1 10:3 15:1.
    var m4 = Mt.init(99);
    const h = try ursSelect(a, .{ .mt = &m4 }, 20, 6);
    try std.testing.expectEqual(@as(usize, 1), h[1]);
    try std.testing.expectEqual(@as(usize, 1), h[8]);
    try std.testing.expectEqual(@as(usize, 3), h[9]);
    try std.testing.expectEqual(@as(usize, 1), h[14]);
}
