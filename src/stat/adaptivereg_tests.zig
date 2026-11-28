//! STAT-ADAPTIVEREG-001 permanent checks: declarations, defaults, explicit
//! settings, documented errors, duplicate statements, variable roles,
//! observation selection (WEIGHT, FREQ, missing values, NOMISS), BY
//! boundaries and the preliminary tables, compared with SAS 9.4 / SAS/STAT
//! 15.4 reference listings of the same invented probe data.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const lex = @import("../lexer.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Library = @import("../exec.zig").Library;
const ar = @import("adaptivereg.zig");
const A = std.mem.Allocator;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const nan = std.math.nan(f64);

/// Probe 1 (columns g x c n w f y): missing x, y, w and f, zero/negative
/// weight, zero and fractional frequency in group 1.
fn probe1(a: A) !*Dataset {
    const ds = try a.create(Dataset);
    ds.* = Dataset.init(a, "d");
    _ = try ds.addColumn("g", .num);
    _ = try ds.addColumn("x", .num);
    _ = try ds.addColumn("c", .char);
    for ([_][]const u8{ "n", "w", "f", "y" }) |name| _ = try ds.addColumn(name, .num);
    const rows = [_]struct { f64, f64, []const u8, f64, f64, f64, f64 }{
        .{ 1, 0.1, "a", 1, 1, 1, 1.2 },   .{ 1, 0.2, "b", 2, 2, 2, 2.3 },
        .{ 1, 0.3, "a", 1, 1, 1, 2.9 },   .{ 1, 0.4, "b", 2, 0, 1, 4.1 },
        .{ 1, 0.5, "a", 1, 1, 0, 5.2 },   .{ 1, 0.6, "b", 2, 1, 1, nan },
        .{ 1, nan, "a", 1, 1, 1, 6.8 },   .{ 1, 0.8, "b", 2, nan, 1, 8.1 },
        .{ 1, 0.9, "a", 1, 1, 2.7, 9.3 }, .{ 1, 1.0, "b", 2, 1, 1, 9.9 },
        .{ 1, 1.1, "a", 1, 1, 1, 11.2 },  .{ 1, 1.2, "b", 2, -1, 1, 12.0 },
        .{ 2, 0.1, "a", 1, 1, 1, 1.0 },   .{ 2, 0.2, "b", 2, 1, 1, 2.1 },
        .{ 2, 0.3, "a", 1, 1, 1, 3.3 },   .{ 2, 0.4, "b", 2, 1, 1, 3.9 },
        .{ 2, 0.5, "a", 1, 1, 1, 5.1 },   .{ 2, 0.6, "b", 2, 1, 1, 6.2 },
        .{ 2, 0.7, "a", 1, 1, nan, 7.0 }, .{ 2, 0.8, "b", 2, 1, 1, 8.3 },
        .{ 2, 0.9, "a", 1, 1, 1, 8.8 },   .{ 2, 1.0, "b", 2, 1, 1, 10.1 },
    };
    for (rows) |r| try ds.appendRow(&.{ .{ .num = r[0] }, .{ .num = r[1] }, .{ .str = r[2] }, .{ .num = r[3] }, .{ .num = r[4] }, .{ .num = r[5] }, .{ .num = r[6] } });
    return ds;
}

/// Probe 2 (columns g x c n y k): a missing CLASS value (n) in an included
/// observation and a long character level.
fn probe2(a: A) !*Dataset {
    const ds = try a.create(Dataset);
    ds.* = Dataset.init(a, "p2");
    _ = try ds.addColumn("g", .num);
    _ = try ds.addColumn("x", .num);
    _ = try ds.addColumn("c", .char);
    _ = try ds.addColumn("n", .num);
    _ = try ds.addColumn("y", .num);
    _ = try ds.addColumn("k", .char);
    const rows = [_]struct { f64, f64, []const u8, f64, f64, []const u8 }{
        .{ 1, 0.1, "a", 1, 1.2, "alpha" },   .{ 1, 0.2, "b", 2, 2.3, "betalongvalu" },
        .{ 1, 0.3, "a", 1, 2.9, "alpha" },   .{ 1, 0.4, "b", 2, 4.1, "gamma" },
        .{ 1, 0.5, "a", nan, 5.2, "alpha" }, .{ 1, 0.6, "b", 2, 6.1, "gamma" },
        .{ 1, 0.7, "a", 1, 6.8, "alpha" },   .{ 1, 0.8, "b", 2, 8.1, "betalongvalu" },
        .{ 1, 0.9, "a", 1, 9.3, "gamma" },   .{ 1, 1.0, "b", 2, 9.9, "alpha" },
        .{ 2, 0.1, "a", 1, 1.0, "alpha" },   .{ 2, 0.2, "b", 2, 2.1, "gamma" },
        .{ 2, 0.3, "a", 1, 3.3, "alpha" },   .{ 2, 0.4, "b", 2, 3.9, "gamma" },
        .{ 2, 0.5, "a", 1, 5.1, "alpha" },   .{ 2, 0.6, "b", 2, 6.2, "gamma" },
        .{ 2, 0.7, "a", 1, 7.0, "alpha" },   .{ 2, 0.8, "b", 2, 8.3, "gamma" },
    };
    for (rows) |r| try ds.appendRow(&.{ .{ .num = r[0] }, .{ .num = r[1] }, .{ .str = r[2] }, .{ .num = r[3] }, .{ .num = r[4] }, .{ .str = r[5] } });
    return ds;
}

const Outcome = struct { rc: u8, out: []const u8, log: []const u8 };
const Fixture = struct {
    arena: std.heap.ArenaAllocator,
    lib: Library = undefined,
    fn a(self: *Fixture) A {
        return self.arena.allocator();
    }
    fn init(self: *Fixture) !void {
        self.lib = Library.init(self.a());
        const p1 = try probe1(self.a());
        try self.lib.put(p1.name, p1);
        const p2 = try probe2(self.a());
        try self.lib.put(p2.name, p2);
    }
    fn outcome(self: *Fixture, source: []const u8) !Outcome {
        diag.resetGap();
        defer diag.resetGap();
        var d = diag.Diagnostics.init(self.a());
        var out: std.ArrayList(u8) = .empty;
        var failed = false;
        ar.run(.{ .arena = self.a(), .lib = &self.lib, .diags = &d }, &out, try lex.tokenize(self.a(), source, &d)) catch |err| {
            try expectEqual(error.ParseError, err);
            failed = true;
        };
        const rc = diag.exitCode(diag.gapHit(), d.hasErrors());
        try expectEqual(failed, rc != 0);
        return .{ .rc = rc, .out = out.items, .log = try d.render() };
    }
    fn cx(self: *Fixture, d: *diag.Diagnostics) proc.ProcCtx {
        return .{ .arena = self.a(), .lib = &self.lib, .diags = d };
    }
    fn spec(self: *Fixture, d: *diag.Diagnostics, source: []const u8) !ar.Spec {
        return ar.parse(self.cx(d), try lex.tokenize(self.a(), source, d));
    }
    /// Header plus every BY group, BY line as SAS prints it under NOCENTER.
    fn tables(self: *Fixture, source: []const u8) ![]const u8 {
        var d = diag.Diagnostics.init(self.a());
        const s = try self.spec(&d, source);
        const groups = try ar.plan(self.cx(&d), s);
        var out: std.ArrayList(u8) = .empty;
        try ar.renderHeader(self.a(), &out, s);
        for (groups) |g| {
            try expect(ar.unverifiedListing(s, g) == null);
            var by_line: std.ArrayList(u8) = .empty;
            if (s.by_cols.len > 0) try by_line.print(self.a(), "{s}={d}", .{ s.input.ds.columns.items[s.by_cols[0]].name, g.first.?[s.by_cols[0]].num });
            try ar.renderGroup(self.a(), &out, s, g, by_line.items);
        }
        return out.items;
    }
};

/// The listing with trailing blanks removed from every line (the multiline
/// literals below cannot carry them); padding is asserted separately.
fn trimmed(a: A, text: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var it = std.mem.splitScalar(u8, text, '\n');
    var first = true;
    while (it.next()) |line| {
        if (!first) try out.append(a, '\n');
        first = false;
        try out.appendSlice(a, std.mem.trimEnd(u8, line, " "));
    }
    return out.items;
}

fn has(text: []const u8, part: []const u8) !void {
    if (std.mem.indexOf(u8, text, part) == null) {
        std.debug.print("missing: {s}\nin: {s}\n", .{ part, text });
        return error.TestExpectedEqual;
    }
}

test "STAT-ADAPTIVEREG-001 defaults and explicit PROC and MODEL settings" {
    var fx: Fixture = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer fx.arena.deinit();
    try fx.init();
    var d = diag.Diagnostics.init(fx.a());
    const plain = try fx.spec(&d, "proc adaptivereg data=d; model y = x;");
    try expectEqual(@as(usize, 20), plain.namelen);
    try expectEqual(@as(usize, 21), plain.maxBases());
    try expectEqual(@as(usize, 2), plain.maxorder);
    try expectEqual(@as(f64, 2), plain.dfperbasis);
    try expectEqual(@as(f64, 0.05), plain.alpha);
    try expectEqual(@as(f64, 0), plain.varpenalty);
    try expect(!plain.nomiss and plain.seed == null and plain.weight == null and plain.freq == null and plain.nthreads == 0);
    try expect(!plain.details.bases and !plain.details.fwdsummary);

    const full = try fx.spec(&d, "proc adaptivereg data=work.d details=(bases fwdsummary) namelen=25 seed=5 nthreads=2 selfuzz=1e-10 singular=1e-8 nloptions(maxiter=10); by g; class c n; model y = c x n / nomiss maxbasis=11 maxorder=1 dfperbasis=3 alpha=0.1 varpenalty=0.05; weight w; freq f;");
    try expect(full.details.bases and full.details.fwdsummary and !full.details.bwdsummary and !full.details.fwdparams);
    try expectEqual(@as(usize, 25), full.namelen);
    try expectEqual(@as(?i64, 5), full.seed);
    try expectEqual(@as(usize, 2), full.nthreads);
    try expectEqual(@as(?f64, 1e-10), full.selfuzz);
    try expectEqual(@as(?f64, 1e-8), full.singular);
    try expectEqual(@as(usize, 3), full.nloptions.len);
    try expectEqual(@as(usize, 11), full.maxBases());
    try expectEqual(@as(usize, 1), full.maxorder);
    try expectEqual(@as(f64, 3), full.dfperbasis);
    try expectEqual(@as(f64, 0.1), full.alpha);
    try expectEqual(@as(f64, 0.05), full.varpenalty);
    try expect(full.nomiss);
    try std.testing.expectEqualSlices(usize, &.{ 2, 1, 3 }, full.effects);
    try std.testing.expectEqualSlices(usize, &.{ 2, 3 }, full.classes);
    try expectEqual(@as(?usize, 4), full.weight);
    try expectEqual(@as(?usize, 5), full.freq);
    try std.testing.expectEqualSlices(usize, &.{0}, full.by_cols);
    try std.testing.expectEqualStrings("work.d", full.data_name);
    // DETAILS without a detail-option requests every table (p.1056).
    const all = try fx.spec(&d, "proc adaptivereg data=d details nothreads; model y = x;");
    try expect(all.details.bases and all.details.bwdsummary and all.details.fwdsummary and all.details.fwdparams);
    try expectEqual(@as(usize, 1), all.nthreads);
    // Several CLASS statements accumulate; `model y = x x` is accepted.
    const two = try fx.spec(&d, "proc adaptivereg data=d; class c; class n; model y = c n x x;");
    try std.testing.expectEqualSlices(usize, &.{ 2, 3 }, two.classes);
    try std.testing.expectEqualSlices(usize, &.{ 2, 3, 1 }, two.effects);
}

test "STAT-ADAPTIVEREG-001 documented errors and duplicate statements" {
    var fx: Fixture = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer fx.arena.deinit();
    try fx.init();
    // Every message below is the SAS 9.4 log text of the same statement.
    const cases = [_][2][]const u8{
        .{ "proc adaptivereg data=d namelen=10; model y = x;", "The parameter value 10 is not within the required range of 20 and 200." },
        .{ "proc adaptivereg data=d; model y = x / alpha=1.5;", "The parameter value 1.5 is not within the required range of 0 and 1." },
        .{ "proc adaptivereg data=d; model y = x / varpenalty=-1;", "The parameter value -1 is not within the required range of 0 and 1." },
        .{ "proc adaptivereg data=d; model y = x / maxbasis=0;", "The parameter value 0 is less than the minimum allowed value of 1." },
        .{ "proc adaptivereg data=d; model y = x / maxorder=0;", "The parameter value 0 is less than the minimum allowed value of 1." },
        .{ "proc adaptivereg data=d; model y = x / dfperbasis=-1;", "The parameter value -1 is less than the minimum allowed value of 0." },
        .{ "proc adaptivereg data=d; model y = x / maxbasis=7.6;", "Expecting an integer constant." },
        .{ "proc adaptivereg data=d; model y = c x;", "Variable c should be either numeric or specified in the CLASS statement." },
        .{ "proc adaptivereg data=d; model y = n x; class n;", "CLASS statement must precede the MODEL statement." },
        .{ "proc adaptivereg data=d; class c; model y = c; model y = x;", "Only one MODEL statement is allowed." },
        .{ "proc adaptivereg data=d; weight w; weight f; model y = x;", "Only one WEIGHT statement is allowed." },
        .{ "proc adaptivereg data=d; freq f; freq w; model y = x;", "Only one FREQ statement is allowed." },
        .{ "proc adaptivereg data=d; by n; by g; model y = x;", "Only one BY statement is allowed." },
        .{ "proc adaptivereg data=d; model y = x; weight c;", "Variable c in list does not match type prescribed for this list." },
        .{ "proc adaptivereg data=d; class c;", "A MODEL statement is required." },
        .{ "proc adaptivereg data=nosuch; model y = x;", "File WORK.NOSUCH.DATA does not exist." },
        .{ "proc adaptivereg data=d; model y = nosuch;", "not found" },
        .{ "proc adaptivereg data=d bogus=1; model y = x;", "PROC ADAPTIVEREG: invalid" },
        .{ "proc adaptivereg data=d; model y = x / bogus;", "PROC ADAPTIVEREG: invalid" },
        // Unsorted BY data is a user error.
        .{ "proc adaptivereg data=d; by c; model y = x;", "is not sorted in ascending sequence" },
    };
    for (cases) |case| {
        const o = try fx.outcome(case[0]);
        if (o.rc != 1) std.debug.print("rc {d}: {s}\n{s}\n", .{ o.rc, case[0], o.log });
        try expectEqual(@as(u8, 1), o.rc);
        try has(o.log, case[1]);
    }
}

test "STAT-ADAPTIVEREG-001 no valid observations and the intercept-only note" {
    var fx: Fixture = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer fx.arena.deinit();
    try fx.init();
    var o = try fx.outcome("proc adaptivereg data=d(where=(y>100)); model y = x;");
    try expectEqual(@as(u8, 1), o.rc);
    try has(o.log, "No valid observations due either to missing values in the response, explanatory, offset, frequency, or weight variable, or to invalid frequency or weight values.");
    try has(o.log, "Aborting modeling because of problems with input data.");
    o = try fx.outcome("proc adaptivereg data=d; model y = ;");
    try expectEqual(@as(u8, 2), o.rc);
    try has(o.log, "No effects are specified in the MODEL statement. The ADAPTIVEREG procedure fits an intercept-only model.");
}

test "STAT-ADAPTIVEREG-001 valid but unimplemented features fail loud" {
    var fx: Fixture = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer fx.arena.deinit();
    try fx.init();
    const cases = [_][]const u8{
        // The fit itself (STAT-ADAPTIVEREG-002): plain valid steps.
        "proc adaptivereg data=d; class c; model y = c x; run;",
        "proc adaptivereg data=d; by g; model y = x; weight w; freq f;",
        "proc adaptivereg data=d plots=fit; class c; model y = c x;",
        "proc adaptivereg data=d testdata=d; model y = x;",
        "proc adaptivereg data=d valdata=d; model y = x;",
        "proc adaptivereg data=d outdesign=o; model y = x;",
        "proc adaptivereg data=d; class c / desc; model y = c x;",
        "proc adaptivereg data=d; class c(ref='a'); model y = c x;",
        "proc adaptivereg data=d; class c; model y = c*x;",
        "proc adaptivereg data=d; model y = x / dist=poisson;",
        "proc adaptivereg data=d; model y = x / additive;",
        "proc adaptivereg data=d; model y = x / fast;",
        "proc adaptivereg data=d; model y(desc) = x;",
        "proc adaptivereg data=d; model y/n = x;",
        "proc adaptivereg data=d; model c = x;",
        "proc adaptivereg data=d; model y = x; partition fraction(test=0.2);",
        "proc adaptivereg data=d; model y = x; score data=d out=s;",
        "proc adaptivereg data=d; model y = x; output out=o p=p;",
        "proc adaptivereg data=d; model y = x; format x 5.1;",
        // A negative FREQ value: its Sum of Frequencies Read is unverified.
        "proc adaptivereg data=d; model y = x; freq w;",
    };
    for (cases) |source| {
        const o = try fx.outcome(source);
        if (o.rc != 2) std.debug.print("not a gap: {s}\n{s}\n", .{ source, o.log });
        try expectEqual(@as(u8, 2), o.rc);
        try has(o.log, "PROC ADAPTIVEREG:");
        // The body never reaches the listing alone (dispatcher discards it
        // on error; here it may be partially built but rc is 2).
    }
}

test "STAT-ADAPTIVEREG-001 observation selection, FREQ/WEIGHT rules and BY boundaries" {
    var fx: Fixture = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer fx.arena.deinit();
    try fx.init();
    var d = diag.Diagnostics.init(fx.a());
    const s = try fx.spec(&d, "proc adaptivereg data=d; by g; class c; model y = c x; weight w; freq f;");
    const groups = try ar.plan(fx.cx(&d), s);
    try expectEqual(@as(usize, 2), groups.len);
    // SAS reference: g=1 12 read, 7 used, frequencies 13 read / 9 used;
    // g=2 10 read, 9 used, 9 / 9.
    try expectEqual(@as(usize, 12), groups[0].read);
    try expectEqual(@as(usize, 7), groups[0].used);
    try expectEqual(@as(f64, 13), groups[0].freq_read);
    try expectEqual(@as(f64, 9), groups[0].freq_used);
    try expectEqual(@as(usize, 10), groups[1].read);
    try expectEqual(@as(usize, 9), groups[1].used);
    try expectEqual(@as(f64, 9), groups[1].freq_read);
    try expectEqual(@as(f64, 9), groups[1].freq_used);
    const st = groups[0].status;
    try expect(st[3].excluded == .nonpositive_weight and st[4].excluded == .small_freq and st[5].excluded == .missing_response);
    try expect(st[6] == .used); // missing x is included by default
    try expect(st[7].excluded == .missing_weight and st[11].excluded == .nonpositive_weight);
    try expect(groups[1].status[6].excluded == .missing_freq);
    // FREQ only (22/19, 22/21) and WEIGHT only (22/18), SAS reference.
    const fo = try ar.plan(fx.cx(&d), try fx.spec(&d, "proc adaptivereg data=d; freq f; model y = x;"));
    try expectEqual(@as(usize, 19), fo[0].used);
    try expectEqual(@as(f64, 22), fo[0].freq_read);
    try expectEqual(@as(f64, 21), fo[0].freq_used);
    const wo = try ar.plan(fx.cx(&d), try fx.spec(&d, "proc adaptivereg data=d; weight w; model y = x;"));
    try expectEqual(@as(usize, 18), wo[0].used);
    // NOMISS drops the missing explanatory value (reference: 12 read, 10
    // used in group 1 without WEIGHT/FREQ).
    const nm = try ar.plan(fx.cx(&d), try fx.spec(&d, "proc adaptivereg data=d(where=(g=1)); class n; model y = n x / nomiss;"));
    try expectEqual(@as(usize, 12), nm[0].read);
    try expectEqual(@as(usize, 10), nm[0].used);
    // A missing CLASS value keeps the observation but forms no level.
    const mc = try ar.plan(fx.cx(&d), try fx.spec(&d, "proc adaptivereg data=p2; class c k n; model y = k x n;"));
    try expectEqual(@as(usize, 18), mc[0].used);
    try expectEqual(@as(usize, 2), mc[0].classes[2].labels.len);
    const mn = try ar.plan(fx.cx(&d), try fx.spec(&d, "proc adaptivereg data=p2; class n; model y = n x / nomiss;"));
    try expectEqual(@as(usize, 17), mn[0].used);
    // Default MAXBASIS= with 11 effects is 1 + 2*11 = 23 (reference run).
    const many = try fx.a().create(Dataset);
    many.* = Dataset.init(fx.a(), "e");
    _ = try many.addColumn("y", .num);
    const names = [_][]const u8{ "x1", "x2", "x3", "x4", "x5", "x6", "x7", "x8", "x9", "x10", "x11" };
    for (names) |n| _ = try many.addColumn(n, .num);
    try fx.lib.put(many.name, many);
    const e = try fx.spec(&d, "proc adaptivereg data=e; model y = x1 x2 x3 x4 x5 x6 x7 x8 x9 x10 x11;");
    try expectEqual(@as(usize, 23), e.maxBases());
}

test "STAT-ADAPTIVEREG-001 preliminary tables match the SAS reference listings" {
    var fx: Fixture = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer fx.arena.deinit();
    try fx.init();
    // BY + CLASS + WEIGHT + FREQ: header once, then each BY page.
    try std.testing.expectEqualStrings(
        \\
        \\The ADAPTIVEREG Procedure
        \\
        \\      Model Information
        \\
        \\Data Set              WORK.D
        \\Response Variable     y
        \\Class Variable        c
        \\Weight Variable       w
        \\Frequency Variable    f
        \\Distribution          Normal
        \\Link Function         Identity
        \\
        \\
        \\             Fit Controls
        \\
        \\Maximum Number of Bases         21
        \\Maximum Order of Interaction    2
        \\Degrees of Freedom per Knot     2
        \\Knot Separation Parameter       0.05
        \\Variable Parsimony Parameter    0
        \\Missing Value Handling          Include
        \\
        \\g=1
        \\
        \\The ADAPTIVEREG Procedure
        \\
        \\ Class Level Information
        \\
        \\Class    Levels    Values
        \\
        \\c             2    a b
        \\
        \\
        \\Number of Observations Read          12
        \\Number of Observations Used           7
        \\Sum of Frequencies Read              13
        \\Sum of Frequencies Used               9
        \\
        \\
        \\
        \\g=2
        \\
        \\The ADAPTIVEREG Procedure
        \\
        \\ Class Level Information
        \\
        \\Class    Levels    Values
        \\
        \\c             2    a b
        \\
        \\
        \\Number of Observations Read          10
        \\Number of Observations Used           9
        \\Sum of Frequencies Read               9
        \\Sum of Frequencies Used               9
        \\
        \\
        \\
    , try trimmed(fx.a(), try fx.tables("proc adaptivereg data=d; by g; class c; model y = c x; weight w; freq f;")));
    // Padding SAS prints: values left-aligned to the widest value.
    const padded = try fx.tables("proc adaptivereg data=d; by g; class c; model y = c x; weight w; freq f;");
    try has(padded, "\nData Set              WORK.D  \nResponse Variable     y       \n");
    try has(padded, "\nMaximum Number of Bases         21     \n");
    try has(padded, "\n Class Level Information\n \nClass    Levels    Values\n\nc             2    a b   \n");
    // Several CLASS variables, one outside MODEL, a long level, a missing
    // CLASS value in an included observation.
    try std.testing.expectEqualStrings(
        \\
        \\The ADAPTIVEREG Procedure
        \\
        \\      Model Information
        \\
        \\Data Set             WORK.P2
        \\Response Variable    y
        \\Class Variables      c k n
        \\Distribution         Normal
        \\Link Function        Identity
        \\
        \\
        \\             Fit Controls
        \\
        \\Maximum Number of Bases         21
        \\Maximum Order of Interaction    2
        \\Degrees of Freedom per Knot     2
        \\Knot Separation Parameter       0.05
        \\Variable Parsimony Parameter    0
        \\Missing Value Handling          Include
        \\
        \\
        \\          Class Level Information
        \\
        \\Class    Levels    Values
        \\
        \\c             2    a b
        \\k             3    alpha betalongvalu gamma
        \\n             2    1 2
        \\
        \\
        \\Number of Observations Read          18
        \\Number of Observations Used          18
        \\
        \\
        \\
    , try trimmed(fx.a(), try fx.tables("proc adaptivereg data=p2; class c k n; model y = k x n;")));
    // Explicit MODEL settings and NOMISS: narrower Fit Controls.
    try std.testing.expectEqualStrings(
        \\
        \\The ADAPTIVEREG Procedure
        \\
        \\      Model Information
        \\
        \\Data Set             WORK.D
        \\Response Variable    y
        \\Class Variable       n
        \\Distribution         Normal
        \\Link Function        Identity
        \\
        \\
        \\            Fit Controls
        \\
        \\Maximum Number of Bases         11
        \\Maximum Order of Interaction    1
        \\Degrees of Freedom per Knot     3
        \\Knot Separation Parameter       0.1
        \\Variable Parsimony Parameter    0.05
        \\Missing Value Handling          Omit
        \\
        \\
        \\ Class Level Information
        \\
        \\Class    Levels    Values
        \\
        \\n             2    1 2
        \\
        \\
        \\Number of Observations Read          12
        \\Number of Observations Used          10
        \\
        \\
        \\
    , try trimmed(fx.a(), try fx.tables("proc adaptivereg data=d(where=(g=1)); class n; model y = n x / nomiss maxbasis=11 maxorder=1 dfperbasis=3 alpha=0.1 varpenalty=0.05;")));
    // BEST-style Fit Controls values (reference: 2.5, 0.123456789, 0.0625;
    // 1234567.25, 0.00001).
    var out: std.ArrayList(u8) = .empty;
    var d = diag.Diagnostics.init(fx.a());
    try ar.renderHeader(fx.a(), &out, try fx.spec(&d, "proc adaptivereg data=d; model y = x / alpha=0.123456789 varpenalty=0.0625 dfperbasis=2.5;"));
    try has(out.items, "               Fit Controls\n\nMaximum Number of Bases         21         \nMaximum Order of Interaction    2          \nDegrees of Freedom per Knot     2.5        \nKnot Separation Parameter       0.123456789\nVariable Parsimony Parameter    0.0625     \nMissing Value Handling          Include    \n");
    out = .empty;
    try ar.renderHeader(fx.a(), &out, try fx.spec(&d, "proc adaptivereg data=d; model y = x / dfperbasis=1234567.25 alpha=0.00001;"));
    try has(out.items, "Degrees of Freedom per Knot     1234567.25\nKnot Separation Parameter       0.00001   \n");
}

test "STAT-ADAPTIVEREG-001 reference program preliminary tables (WORK.MIXTURE shape)" {
    // The reference program's tables before Fit Statistics depend only on
    // names, CLASS levels and counts; its random X1/Y values do not enter
    // them, so deterministic invented values stand in (C1 = 0, 1, 2).
    var fx: Fixture = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer fx.arena.deinit();
    try fx.init();
    const m = try fx.a().create(Dataset);
    m.* = Dataset.init(fx.a(), "Mixture");
    for ([_][]const u8{ "X1", "C1", "Y" }) |n| _ = try m.addColumn(n, .num);
    for (0..1000) |k| {
        const x: f64 = @floatFromInt(k);
        try m.appendRow(&.{ .{ .num = x / 1000 }, .{ .num = @mod(x, 3) }, .{ .num = x / 100 } });
    }
    try fx.lib.put(m.name, m);
    const listing = try fx.tables("proc adaptivereg data=Mixture; class c1; model y=c1 x1;");
    try std.testing.expectEqualStrings(
        \\
        \\The ADAPTIVEREG Procedure
        \\
        \\        Model Information
        \\
        \\Data Set             WORK.MIXTURE
        \\Response Variable    Y
        \\Class Variable       C1
        \\Distribution         Normal
        \\Link Function        Identity
        \\
        \\
        \\             Fit Controls
        \\
        \\Maximum Number of Bases         21
        \\Maximum Order of Interaction    2
        \\Degrees of Freedom per Knot     2
        \\Knot Separation Parameter       0.05
        \\Variable Parsimony Parameter    0
        \\Missing Value Handling          Include
        \\
        \\
        \\ Class Level Information
        \\
        \\Class    Levels    Values
        \\
        \\C1            3    0 1 2
        \\
        \\
        \\Number of Observations Read        1000
        \\Number of Observations Used        1000
        \\
        \\
        \\
    , try trimmed(fx.a(), listing));
    try has(listing, "\nResponse Variable    Y           \n");
    try has(listing, "\nC1            3    0 1 2 \n");
}
