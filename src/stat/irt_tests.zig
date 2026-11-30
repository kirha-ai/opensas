//! STAT-IRT-001 permanent tests: PROC IRT options and defaults, BY / FREQ /
//! VAR / WEIGHT declarations and duplicate rules, user errors versus loud gaps
//! (asserted through the captured diagnostics), the Missing Values / FREQ /
//! WEIGHT observation selection, response level ordering, and the exact
//! Modeling Information / Item Information layouts. Data are invented (D-011).
//! The 15 rows below are the data set of two batched SAS 9.4 / STAT 15.4
//! probes (2026-11-28; the second probe has WEIGHT -1 in observation 14 and a
//! 1..15 counter k instead of c). Every count, level order, listing line and
//! quoted message below is that run's output or log text, never opensas output.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const lex = @import("../lexer.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Library = @import("../exec.zig").Library;
const irt = @import("irt.zig");
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const expectEqualStrings = std.testing.expectEqualStrings;

const nan = std.math.nan(f64);
const Row = struct { g: []const u8, f: f64, w: f64, i1: f64, i2: f64, i3: f64, i4: f64, c: []const u8 };
const sample = [_]Row{
    .{ .g = "A", .f = 1, .w = 1, .i1 = 0, .i2 = 1, .i3 = 1, .i4 = 1, .c = "x" },
    .{ .g = "A", .f = 2, .w = 1, .i1 = 1, .i2 = 0, .i3 = 1, .i4 = 2, .c = "y" },
    .{ .g = "A", .f = 1, .w = 0, .i1 = 1, .i2 = 1, .i3 = 0, .i4 = 3, .c = "x" },
    .{ .g = "A", .f = 0, .w = 1, .i1 = 0, .i2 = 0, .i3 = 1, .i4 = 1, .c = "y" },
    .{ .g = "A", .f = nan, .w = 2, .i1 = 1, .i2 = 1, .i3 = 1, .i4 = 2, .c = "x" },
    .{ .g = "A", .f = 2.5, .w = 1, .i1 = 0, .i2 = 1, .i3 = 0, .i4 = 3, .c = "y" },
    .{ .g = "A", .f = 1, .w = nan, .i1 = 1, .i2 = 0, .i3 = 0, .i4 = 1, .c = "x" },
    .{ .g = "A", .f = 1, .w = 1, .i1 = nan, .i2 = nan, .i3 = nan, .i4 = nan, .c = "y" },
    .{ .g = "B", .f = 1, .w = 1, .i1 = 1, .i2 = 1, .i3 = 1, .i4 = 3, .c = "x" },
    .{ .g = "B", .f = 1, .w = 1, .i1 = 0, .i2 = 0, .i3 = 0, .i4 = 1, .c = "y" },
    .{ .g = "B", .f = 1, .w = 2, .i1 = 1, .i2 = 0, .i3 = 1, .i4 = 2, .c = "x" },
    .{ .g = "B", .f = 1, .w = 1, .i1 = 0, .i2 = 1, .i3 = nan, .i4 = 2, .c = "y" },
    .{ .g = "B", .f = 1, .w = 1, .i1 = 1, .i2 = 1, .i3 = 0, .i4 = 3, .c = "x" },
    .{ .g = "B", .f = 1, .w = 1, .i1 = 0, .i2 = 0, .i3 = 1, .i4 = 1, .c = "y" },
    .{ .g = "B", .f = 1, .w = 1, .i1 = 1, .i2 = 0, .i3 = 0, .i4 = 2, .c = "x" },
};

const Env = struct {
    arena: std.heap.ArenaAllocator,
    lib: Library = undefined,
    diags: diag.Diagnostics = undefined,
    fn init(self: *Env) !void {
        const a = self.arena.allocator();
        self.lib = Library.init(a);
        self.diags = diag.Diagnostics.init(a);
        // d: probe 1. d2: probe 2 (k counter; WEIGHT -1 in observation 14).
        inline for (.{ "d", "d2" }) |member| {
            const second = comptime std.mem.eql(u8, member, "d2");
            const ds = try a.create(Dataset);
            ds.* = Dataset.init(a, member);
            _ = try ds.addColumn("g", .char);
            for ([_][]const u8{ "f", "w", "i1", "i2", "i3", "i4" }) |n| _ = try ds.addColumn(n, .num);
            if (second) _ = try ds.addColumn("k", .num) else _ = try ds.addColumn("c", .char);
            for (sample, 0..) |r, k| {
                const w: f64 = if (second and k == 13) -1 else r.w;
                const last: @import("../value.zig").Value = if (second) .{ .num = @floatFromInt(k + 1) } else .{ .str = r.c };
                try ds.appendRow(&.{ .{ .str = r.g }, .{ .num = r.f }, .{ .num = w }, .{ .num = r.i1 }, .{ .num = r.i2 }, .{ .num = r.i3 }, .{ .num = r.i4 }, last });
            }
            try self.lib.put(member, ds);
        }
    }
    fn cx(self: *Env) proc.ProcCtx {
        return .{ .arena = self.arena.allocator(), .lib = &self.lib, .diags = &self.diags };
    }
    fn reset(self: *Env) void {
        self.diags = diag.Diagnostics.init(self.arena.allocator());
        diag.resetGap();
    }
    fn toks(self: *Env, source: []const u8) ![]const lex.Token {
        return lex.tokenize(self.arena.allocator(), source, &self.diags);
    }
    fn parse(self: *Env, source: []const u8) !irt.Spec {
        self.reset();
        return irt.parse(self.cx(), try self.toks(source));
    }
    fn hasMessage(self: *Env, text: []const u8) bool {
        for (self.diags.list.items) |m| if (std.mem.indexOf(u8, m.message, text) != null) return true;
        return false;
    }
    /// A step that must fail with `text` in an ERROR; `gap` = D-009 rc 2.
    fn runFails(self: *Env, source: []const u8, gap: bool, text: []const u8) !void {
        self.reset();
        var out: std.ArrayList(u8) = .empty;
        if (irt.run(self.cx(), &out, try self.toks(source))) |_| return error.TestExpectedError else |_| {}
        try expect(self.diags.hasErrors());
        try expectEqual(gap, diag.gapHit());
        if (!self.hasMessage(text)) {
            std.debug.print("missing message: {s}\n", .{text});
            return error.TestExpectedError;
        }
    }
    /// Analysis of the whole (or WHERE-filtered) input as one group.
    fn group(self: *Env, source: []const u8) !struct { irt.Spec, irt.Group } {
        const s = try self.parse(source);
        return .{ s, try irt.analyse(self.cx(), s, s.input.ds.rows.items) };
    }
    fn values(self: *Env, source: []const u8, item: usize) ![]const u8 {
        const r = try self.group(source);
        return std.mem.join(self.arena.allocator(), " ", r[1].items[item].labels);
    }
};

fn env() !Env {
    var e: Env = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    try e.init();
    return e;
}

test "STAT-IRT-001 PROC IRT option defaults and explicit settings" {
    var e = try env();
    defer e.arena.deinit();
    const d = try e.parse("proc irt data=d; var i1-i3; run;");
    // Documented defaults, pp.5303-5313.
    try expect(!d.descending and d.rorder == .formatted and d.link == .logit and d.resfunc == null);
    try expectEqual(@as(usize, 1), d.nfactor);
    try expectEqual(irt.Technique.quanew, d.technique);
    try expectEqual(irt.ScoreMethod.map, d.scoremethod);
    try expectEqual(@as(f64, 1e-5), d.absgconv);
    try expectEqual(@as(f64, 0), d.absfconv);
    try expectEqual(@as(f64, 1e-4), d.abspconv);
    try expectEqual(@as(f64, 1e-8), d.gconv);
    try expectEqual(@as(usize, 200), d.maxiterValue());
    try expectEqual(@as(usize, 500), d.maxfuncValue());
    try expectEqual(@as(usize, 1), d.maxmiter);
    try expectEqual([2]f64{ 0.9, 20 }, d.ceilprior);
    try expectEqual([2]f64{ 0.2, 20 }, d.guessprior);
    try expectEqual([2]f64{ 0, 1 }, d.slopeprior);
    try expectEqualStrings("WORK.D", d.data_name);
    try expectEqual(@as(usize, 3), d.items.len);
    try expectEqual(@as(usize, 3), d.items[0]); // i1 is column 3
    // Explicit settings and aliases.
    const s = try e.parse("proc irt data=work.d desc rorder=freq link=probit resfunc=gr nfact=2 tech=nrridg absgtol=1e-6 maxit=7 maxfu=9 qpoints=5 noad noitprint pinitial polychoric itemfit itemstat(npartition=3) scoremethod=eap ceilprior=(0.8,10) guessprior=(,10) slopeprior=(1,2) r=quartimax out=o outmodel=work.m plots(unpack)=(icc tic); var i4 i1; run;");
    try expect(s.descending and s.rorder == .freq and s.link == .probit and s.resfunc.? == .graded);
    try expectEqual(@as(usize, 2), s.nfactor);
    try expectEqual(irt.Technique.nrridg, s.technique);
    try expectEqual(@as(f64, 1e-6), s.absgconv);
    try expectEqual(@as(usize, 7), s.maxiterValue());
    try expectEqual(@as(usize, 9), s.maxfuncValue());
    try expectEqual(@as(usize, 5), s.qpoints.?);
    try expect(s.noad and s.noitprint and s.pinitial and s.polychoric and s.itemfit and s.itemstat and s.plots);
    try expectEqual(irt.ScoreMethod.eap, s.scoremethod);
    try expectEqual([2]f64{ 0.8, 10 }, s.ceilprior);
    try expectEqual([2]f64{ 0.2, 10 }, s.guessprior);
    try expectEqual([2]f64{ 1, 2 }, s.slopeprior);
    try expectEqualStrings("quartimax", s.rotate.?);
    try expectEqualStrings("work.m", s.outmodel.?);
    try expectEqualStrings("WORK.D", s.data_name);
    try expectEqual(@as(usize, 6), s.items[0]); // VAR order kept
    // TECHNIQUE=-dependent MAXITER/MAXFUNC defaults (p.5307).
    try expectEqual(@as(usize, 50), (try e.parse("proc irt data=d tech=nrridg; var i1; run;")).maxiterValue());
    try expectEqual(@as(usize, 125), (try e.parse("proc irt data=d tech=nrridg; var i1; run;")).maxfuncValue());
    try expectEqual(@as(usize, 400), (try e.parse("proc irt data=d omethod=congra; var i1; run;")).maxiterValue());
    try expectEqual(@as(usize, 500), (try e.parse("proc irt data=d technique=em; var i1; run;")).maxiterValue());
    // LINK=LOGISTIC is accepted (SAS verified).
    try expectEqual(irt.Link.logit, (try e.parse("proc irt data=d link=logistic; var i1; run;")).link);
}

test "STAT-IRT-001 documented declaration rules and invalid input" {
    var e = try env();
    defer e.arena.deinit();
    // SAS 9.4 verified messages (rc 1 user errors).
    try e.runFails("proc irt data=d; var i1 nosuch; run;", false, "Variable NOSUCH not found.");
    try e.runFails("proc irt data=d foo; var i1-i3; run;", false, "Syntax error, expecting one of the following: ;, (, ABSFCONV, ABSFTOL,");
    try e.runFails("proc irt data=nosuch; var i1; run;", false, "File WORK.NOSUCH.DATA does not exist.");
    try e.runFails("proc irt data=d; var i1; var i2 i3; run;", false, "You cannot specify the VAR statement more than once.");
    try e.runFails("proc irt data=d; var i1-i3; freq f; freq w; run;", false, "You cannot specify the FREQ statement more than once.");
    try e.runFails("proc irt data=d; var i1-i3; weight w; weight f; run;", false, "You cannot specify the WEIGHT statement more than once.");
    try e.runFails("proc irt data=d; var i1-i3; freq g; run;", false, "Variable g in list does not match type prescribed for this list.");
    try e.runFails("proc irt data=d; var i1-i3; weight g; run;", false, "Variable g in list does not match type prescribed for this list.");
    try e.runFails("proc irt data=d link=foo; var i1-i3; run;", false, "Syntax error, expecting one of the following: LOGISTIC, LOGIT, PROBIT.");
    try e.runFails("proc irt data=d nfactor=0; var i1-i3; run;", false, "The parameter value 0 is not within the required range of 1 and 9999.");
    try e.runFails("proc irt data=d; var i1 i1 i2; run;", false, "You cannot specify variable i1 in the VAR statement more than once.");
    try e.runFails("proc irt data=d resfunc=twop; var i1 i4; run;", false, "You cannot specify TWOP model to variable i4, because it has more than two levels.");
    try e.runFails("proc irt data=d resfunc=rasch; var i4; run;", false, "You cannot specify RASCH model to variable i4, because it has more than two levels.");
    try e.runFails("proc irt data=d2; var i1 k; run;", false, "The number of levels for variable k is bigger than the maximum level allowed.");
    try e.runFails("proc irt data=d(where=(i1=1)); var i1-i3; run;", false, "The number of levels for variable i1 is smaller than 2.");
    // Empty input and all items missing (SAS verified message).
    const none = "No valid observations due either to missing values in the response, frequency, weight or group variable, or to invalid frequency or weight values.";
    try e.runFails("proc irt data=d(where=(g='Z')); var i1-i3; run;", false, none);
    try e.runFails("proc irt data=d(where=(i1=.)); var i1-i3; run;", false, none);
    // Unsorted BY (SAS verified wording, shared BY kernel).
    try e.runFails("proc irt data=d; by w; var i1-i3; run;", false, "is not sorted in ascending sequence");
    // GPC and NOMINAL accept items with more than two levels (SAS verified).
    _ = try e.group("proc irt data=d resfunc=gpc; var i1-i4; run;");
    _ = try e.group("proc irt data=d resfunc=nominal; var i1-i4; run;");
    // Valid features owned by later tickets fail loud (rc 2), never no-op.
    try e.runFails("proc irt data=d; var i1-i4; model i1-i3/resfunc=onep; run;", true, "MODEL statement is not implemented (STAT-IRT-003)");
    try e.runFails("proc irt data=d; var i1-i4; factor f1 -> i1-i4; run;", true, "FACTOR statement is not implemented (STAT-IRT-004)");
    try e.runFails("proc irt data=d; var i1-i4; group g; run;", true, "GROUP statement is not implemented (STAT-IRT-005)");
    try e.runFails("proc irt data=d; var i1-i4; variance f1; run;", true, "VARIANCE statement is not implemented (STAT-IRT-014)");
    try e.runFails("proc irt data=d inmodel=m; run;", true, "INMODEL= is not implemented");
    try e.runFails("proc irt data=d nthreads=2; var i1; run;", true, "undocumented PROC IRT option NTHREADS");
    try e.runFails("proc irt data=d; var i1--i3; run;", true, "VAR list form");
    try e.runFails("proc irt data=d; freq f; run;", true, "default item list (no VAR statement) together with BY, FREQ or WEIGHT");
    try e.runFails("proc irt data=d; var i1-i3; run;", true, "item response model fit");
}

test "STAT-IRT-001 missing values, FREQ and WEIGHT selection match SAS counts" {
    var e = try env();
    defer e.arena.deinit();
    // T1: the all-missing observation 8 is excluded; observation 12 (i3 missing) is used.
    const t1 = (try e.group("proc irt data=d technique=none; var i1-i3; run;"))[1].counts;
    try expectEqual(@as(usize, 15), t1.read);
    try expectEqual(@as(usize, 14), t1.used);
    // T2 FREQ: 0, missing and the all-missing row excluded; 2.5 counts 2.
    const t2 = (try e.group("proc irt data=d technique=none; var i1-i3; freq f; run;"))[1].counts;
    try expectEqual(@as(usize, 12), t2.used);
    try expectEqual(@as(f64, 15), t2.freq_read);
    try expectEqual(@as(f64, 14), t2.freq_used);
    // T3 WEIGHT: 0 and missing excluded.
    const t3 = (try e.group("proc irt data=d technique=none; var i1-i3; weight w; run;"))[1].counts;
    try expectEqual(@as(usize, 15), t3.read);
    try expectEqual(@as(usize, 12), t3.used);
    // T23 FREQ and WEIGHT together.
    const t23 = (try e.group("proc irt data=d technique=none; var i1-i3; freq f; weight w; run;"))[1].counts;
    try expectEqual(@as(usize, 10), t23.used);
    try expectEqual(@as(f64, 15), t23.freq_read);
    try expectEqual(@as(f64, 12), t23.freq_used);
    // U10 negative WEIGHT excluded (group B: 7 read, 6 used).
    const neg_w = (try e.group("proc irt data=d2(where=(g='B')) technique=none; var i1-i3; weight w; run;"))[1].counts;
    try expectEqual(@as(usize, 7), neg_w.read);
    try expectEqual(@as(usize, 6), neg_w.used);
    // T4 BY boundaries: A 8 read / 7 used, B 7 / 7; U18 last BY statement wins.
    const s = try e.parse("proc irt data=d technique=none; by f; by g; var i1-i4; run;");
    try expectEqual(@as(usize, 1), s.by_cols.len);
    try expectEqual(@as(usize, 0), s.by_cols[0]);
    const groups = try @import("by_groups.zig").checkedSlices(e.arena.allocator(), s.input.ds, s.by_cols, s.by_desc, s.notsorted, &e.diags);
    try expectEqual(@as(usize, 2), groups.len);
    const ga = try irt.analyse(e.cx(), s, groups[0].rows);
    const gb = try irt.analyse(e.cx(), s, groups[1].rows);
    try expectEqual(@as(usize, 8), ga.counts.read);
    try expectEqual(@as(usize, 7), ga.counts.used);
    try expectEqual(@as(usize, 7), gb.counts.read);
    try expectEqual(@as(usize, 7), gb.counts.used);
}

test "STAT-IRT-001 response level ordering and default item roles" {
    var e = try env();
    defer e.arena.deinit();
    try expectEqualStrings("0 1", try e.values("proc irt data=d; var i1 i4; run;", 0));
    try expectEqualStrings("1 2 3", try e.values("proc irt data=d; var i1 i4; run;", 1));
    // U12 DESCENDING reverses; U11 RORDER=DATA keeps appearance order.
    try expectEqualStrings("1 0", try e.values("proc irt data=d desc; var i1 i4; run;", 0));
    try expectEqualStrings("3 2 1", try e.values("proc irt data=d desc; var i1 i4; run;", 1));
    try expectEqualStrings("1 2 3", try e.values("proc irt data=d rorder=data; var i1 i4; run;", 1));
    // U20 RORDER=FREQ ties in ascending internal order; T7 with DESCENDING.
    try expectEqualStrings("1 2 3", try e.values("proc irt data=d rorder=freq; var i4; run;", 0));
    try expectEqualStrings("0 1", try e.values("proc irt data=d descending rorder=freq; var i1 i4; run;", 0));
    try expectEqualStrings("3 1 2", try e.values("proc irt data=d descending rorder=freq; var i1 i4; run;", 1));
    // T6 character item.
    try expectEqualStrings("x y", try e.values("proc irt data=d; var i1 i2 c; run;", 2));
    // T5 without VAR: every variable is an item; f shows 0 1 2 2.5 (graded).
    const r = try e.group("proc irt data=d technique=none; run;");
    try expectEqual(@as(usize, 8), r[1].items.len);
    try expectEqual(@as(usize, 15), r[1].counts.used);
    try expectEqualStrings("0 1 2 2.5", try std.mem.join(e.arena.allocator(), " ", r[1].items[1].labels));
    try expectEqual(irt.ResFunc.graded, r[1].items[1].model);
    try expectEqual(irt.ResFunc.twop, r[1].items[0].model);
}

fn rendered(e: *Env, source: []const u8, by_line: []const u8, rows: ?[]const []const @import("../value.zig").Value) ![]const u8 {
    const s = try e.parse(source);
    const g = try irt.analyse(e.cx(), s, rows orelse s.input.ds.rows.items);
    var out: std.ArrayList(u8) = .empty;
    try irt.renderInfo(e.arena.allocator(), &out, s, g, by_line);
    return out.items;
}

test "STAT-IRT-001 Modeling Information and Item Information layouts match SAS" {
    var e = try env();
    defer e.arena.deinit();
    // T2 listing (FREQ rows, single response model).
    try expectEqualStrings(
        "\nThe IRT Procedure\n\n" ++
            "               Modeling Information\n\n" ++
            "Data Set                       WORK.D             \n" ++
            "Frequency Variable             f                  \n" ++
            "Link Function                  Logit              \n" ++
            "Response Model                 Two Parameter Model\n" ++
            "Number of Items                3                  \n" ++
            "Number of Factors              1                  \n" ++
            "Number of Observations Read    15                 \n" ++
            "Number of Observations Used    12                 \n" ++
            "Sum of Frequencies Read        15                 \n" ++
            "Sum of Frequencies Used        14                 \n" ++
            "Estimation Method              None               \n\n\n" ++
            "    Item Information\n \n" ++
            "Item    Levels    Values\n\n" ++
            "i1           2    0 1   \n" ++
            "i2           2    0 1   \n" ++
            "i3           2    0 1   \n",
        try rendered(&e, "proc irt data=d technique=none; var i1-i3; freq f; run;", "", null),
    );
    // T4 group A listing (BY line, mixed TwoP / Graded models).
    const s = try e.parse("proc irt data=d technique=none; by g; var i1-i4; run;");
    try expectEqualStrings(
        "\ng=A\n\nThe IRT Procedure\n\n" ++
            "        Modeling Information\n\n" ++
            "Data Set                       WORK.D\n" ++
            "Link Function                  Logit \n" ++
            "Number of Items                4     \n" ++
            "Number of Factors              1     \n" ++
            "Number of Observations Read    8     \n" ++
            "Number of Observations Used    7     \n" ++
            "Estimation Method              None  \n\n\n" ++
            "          Item Information\n \n" ++
            "Response\n" ++
            "Model       Item    Levels    Values\n\n" ++
            "TwoP        i1           2    0 1   \n" ++
            "            i2           2    0 1   \n" ++
            "            i3           2    0 1   \n" ++
            "Graded      i4           3    1 2 3 \n",
        try rendered(&e, "proc irt data=d technique=none; by g; var i1-i4; run;", "g=A", s.input.ds.rows.items[0..8]),
    );
    // T8 / T9 / U1-U5 Modeling Information labels.
    const probit = try rendered(&e, "proc irt data=d technique=none link=probit resfunc=rasch; var i1-i3; run;", "", null);
    try expect(std.mem.indexOf(u8, probit, "Link Function                  Probit     \nResponse Model                 Rasch Model\n") != null);
    const em = try rendered(&e, "proc irt data=d technique=em; var i1-i3; run;", "", null);
    try expect(std.mem.indexOf(u8, em, "Estimation Method              Marginal Maximum Likelihood\n") != null);
    inline for (.{ .{ "onep", "One Parameter Model" }, .{ "fourp", "Four Parameter Model" }, .{ "threep", "Three Parameter Model" }, .{ "graded", "Graded Response Model" }, .{ "gpc", "Generalized Partial Credit" }, .{ "nominal", "Nominal Response Model" } }) |p| {
        const txt = try rendered(&e, "proc irt data=d technique=none resfunc=" ++ p[0] ++ "; var i1-i3; run;", "", null);
        try expect(std.mem.indexOf(u8, txt, "Response Model                 " ++ p[1]) != null);
    }
    // T20 mixed groups follow first appearance (Graded i4 before TwoP i1).
    const t20 = try rendered(&e, "proc irt data=d technique=none; var i4 i1; run;", "", null);
    try expect(std.mem.indexOf(u8, t20, "Graded      i4           3    1 2 3 \nTwoP        i1           2    0 1   \n") != null);
    // T19 NFACTOR=2.
    const t19 = try rendered(&e, "proc irt data=d technique=none nfactor=2 qpoints=5; var i1-i4; run;", "", null);
    try expect(std.mem.indexOf(u8, t19, "Number of Factors              2     \n") != null);
}
