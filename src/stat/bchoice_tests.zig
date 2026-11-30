//! STAT-BCHOICE-001 permanent checks: declarations, documented defaults and
//! ranges (Chapter 30 pp.1178-1189), variable roles, choice sets, BY
//! boundaries, the start tables and the execution boundary. The Margarin
//! counts and table layouts are checked against the SAS 9.4 reference
//! listing of this ticket (SASHELP.MARGARIN, public sample data); the other
//! data are invented. No opensas output was used as an expected value.
const std = @import("std");
const diag = @import("../diag.zig");
const lex = @import("../lexer.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Library = @import("../exec.zig").Library;
const sashelp_tsv = @import("../sashelp_tsv.zig");
const bchoice = @import("bchoice.zig");
const A = std.mem.Allocator;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const expectEqualStrings = std.testing.expectEqualStrings;
const nan = std.math.nan(f64);

/// Invented binary choice data: columns set y alt x g. Two BY groups (g=1,2),
/// each with three-alternative choice sets, one chosen per set.
fn choices(a: A) !*Dataset {
    const ds = try a.create(Dataset);
    ds.* = Dataset.init(a, "c");
    for ([_][]const u8{ "set", "y", "x", "g" }) |c| _ = try ds.addColumn(c, .num);
    _ = try ds.addColumn("alt", .char);
    const rows = [_]struct { f64, f64, f64, f64, []const u8 }{
        .{ 1, 1, 0.5, 1, "A" }, .{ 1, 0, 1.5, 1, "B" }, .{ 1, 0, 2.5, 1, "C" },
        .{ 2, 0, 0.7, 1, "A" }, .{ 2, 1, 1.1, 1, "B" }, .{ 2, 0, 2.0, 1, "C" },
        .{ 3, 0, 0.2, 2, "A" }, .{ 3, 0, 1.0, 2, "B" }, .{ 3, 1, 3.0, 2, "C" },
        .{ 4, 1, 0.9, 2, "A" }, .{ 4, 0, 1.9, 2, "B" },
    };
    for (rows) |r| try ds.appendRow(&.{ .{ .num = r[0] }, .{ .num = r[1] }, .{ .num = r[2] }, .{ .num = r[3] }, .{ .str = r[4] } });
    return ds;
}

/// Same shape with a missing x and the BY groups out of order.
fn awkward(a: A) !*Dataset {
    const ds = try a.create(Dataset);
    ds.* = Dataset.init(a, "w");
    for ([_][]const u8{ "set", "y", "x", "g" }) |c| _ = try ds.addColumn(c, .num);
    const rows = [_][4]f64{ .{ 1, 1, 0.5, 2 }, .{ 1, 0, 1.5, 2 }, .{ 2, 0, nan, 1 }, .{ 2, 1, 1.1, 1 } };
    for (rows) |r| try ds.appendRow(&.{ .{ .num = r[0] }, .{ .num = r[1] }, .{ .num = r[2] }, .{ .num = r[3] } });
    return ds;
}

fn empty(a: A) !*Dataset {
    const ds = try a.create(Dataset);
    ds.* = Dataset.init(a, "e");
    _ = try ds.addColumn("set", .num);
    _ = try ds.addColumn("y", .num);
    return ds;
}

fn margarin(a: A) !*Dataset {
    return sashelp_tsv.margarin(a);
}

const Fixture = struct {
    arena: std.heap.ArenaAllocator,
    lib: Library = undefined,
    fn a(self: *Fixture) A {
        return self.arena.allocator();
    }
    fn init(self: *Fixture, comptime builds: []const *const fn (A) anyerror!*Dataset) !void {
        self.lib = Library.init(self.a());
        inline for (builds) |build| {
            const ds = try build(self.a());
            try self.lib.put(ds.name, ds);
        }
    }
    fn cx(self: *Fixture, d: *diag.Diagnostics) @import("../proc.zig").ProcCtx {
        return .{ .arena = self.a(), .lib = &self.lib, .diags = d };
    }
    fn outcome(self: *Fixture, source: []const u8) !struct { rc: u8, out: []const u8, log: []const u8 } {
        diag.resetGap();
        defer diag.resetGap();
        var d = diag.Diagnostics.init(self.a());
        var out: std.ArrayList(u8) = .empty;
        var failed = false;
        bchoice.run(self.cx(&d), &out, try lex.tokenize(self.a(), source, &d)) catch |err| {
            try expectEqual(error.ParseError, err);
            failed = true;
        };
        const rc = diag.exitCode(diag.gapHit(), d.hasErrors());
        try expectEqual(failed, rc != 0);
        return .{ .rc = rc, .out = out.items, .log = try d.render() };
    }
    fn spec(self: *Fixture, d: *diag.Diagnostics, source: []const u8) !bchoice.Spec {
        return bchoice.parse(self.cx(d), try lex.tokenize(self.a(), source, d));
    }
    fn expectFailure(self: *Fixture, source: []const u8, rc: u8, message: []const u8) !void {
        const r = try self.outcome(source);
        try expectEqual(rc, r.rc);
        try expectEqual(@as(usize, 0), r.out.len);
        if (std.mem.indexOf(u8, r.log, message) == null) {
            std.debug.print("log lacks '{s}':\n{s}\n", .{ message, r.log });
            return error.TestUnexpectedResult;
        }
    }
};

fn newFixture() Fixture {
    return .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
}

const reference_statement =
    \\proc bchoice data=Sashelp.Margarin seed=123 nmc=1000 thin=2
    \\nthreads=4 plots=none nbi=200;
    \\class Brand(ref='PPk') HouseID Set;
    \\model Choice = / choiceset=(HouseID Set);
    \\random Brand LogPrice / subject=HouseID remean=(LogInc FamSize)
    \\type=un monitor=(1);
    \\run;
;

test "STAT-BCHOICE-001 documented defaults and explicit settings" {
    var fx = newFixture();
    defer fx.arena.deinit();
    try fx.init(&.{ choices, margarin });
    var d = diag.Diagnostics.init(fx.a());
    // Defaults, pp.1179-1188.
    const plain = try fx.spec(&d, "proc bchoice data=c; class set; model y = x / choiceset=(set); run;");
    try expectEqual(@as(f64, 500), plain.nbi);
    try expectEqual(@as(f64, 5000), plain.nmc);
    try expectEqual(@as(f64, 1), plain.thin);
    try expectEqual(@as(f64, 1), plain.nthreads);
    try expectEqual(@as(f64, 500), plain.ntu);
    try expectEqual(@as(f64, 0.075), plain.accepttol);
    try expectEqual(@as(f64, 1e15), plain.inf);
    try expectEqual(@as(f64, 6), plain.maxtune);
    try expectEqual(@as(f64, 2), plain.mintune);
    try expectEqual(@as(f64, 2.93), plain.scale);
    try expectEqual(@as(f64, 0.75), plain.tunewt);
    try expectEqual(bchoice.McHistory.brief, plain.mchistory);
    try expectEqual(bchoice.Algorithm.default, plain.algorithm);
    try expect(plain.seed == null and plain.targaccept == null and plain.outpost == null);
    try expect(!plain.dic and !plain.hitprob and !plain.logpost and !plain.noclprint);
    try expect(plain.fixed_effects and !plain.random_effects);
    try expectEqualStrings("WORK.C", plain.data_name);
    try expectEqual(@as(usize, 1), plain.response);
    try expectEqual(@as(usize, 0), plain.by_cols.len);

    // The reference statement (roles: response Choice, choice sets HouseID Set).
    const ref = try fx.spec(&d, reference_statement);
    try expectEqualStrings("SASHELP.MARGARIN", ref.data_name);
    try expectEqual(@as(f64, 200), ref.nbi);
    try expectEqual(@as(f64, 1000), ref.nmc);
    try expectEqual(@as(f64, 2), ref.thin);
    try expectEqual(@as(f64, 4), ref.nthreads);
    try expectEqual(@as(f64, 123), ref.seed.?);
    try expect(ref.plots and ref.random_effects and !ref.fixed_effects);
    try expectEqual(@as(usize, 3), ref.class_cols.len);
    try expectEqual(@as(usize, 2), ref.choiceset.len);
    try expectEqualStrings("Choice", ref.input.ds.columns.items[ref.response].name);

    // Explicit settings, aliases (NTHIN=, NTHREAD=, ALG=, MCHIST=, OUT=, STATS=, DIAG=).
    const x = try fx.spec(&d,
        \\proc bchoice data=c nthin=3 nthread=0 alg=rwm mchist=detailed dic hitprobability logpost
        \\  noclprint=5 inf=1e20 targaccept=0.3 tunewt=0.5 scale=1.5 accepttol=0.1 maxtune=9 mintune=3 ntu=100
        \\  seed=-4 stats(alpha=0.1)=all diag=(ess geweke);
        \\class set; model y = x / choiceset=(set); random x / subject=set; by g; run;
    );
    try expectEqual(@as(f64, 3), x.thin);
    try expectEqual(@as(f64, 1), x.nthreads); // p.1183: NTHREADS=0 is one thread
    try expectEqual(bchoice.Algorithm.rwm, x.algorithm);
    try expectEqual(bchoice.McHistory.detailed, x.mchistory);
    try expect(x.dic and x.hitprob and x.logpost and x.noclprint and x.statistics and x.diagnostics);
    try expectEqual(@as(f64, 5), x.noclprint_levels.?);
    try expectEqual(@as(f64, 1e20), x.inf);
    try expectEqual(@as(f64, 0.3), x.targaccept.?);
    try expectEqual(@as(f64, 0.5), x.tunewt);
    try expectEqual(@as(f64, 9), x.maxtune);
    try expectEqual(@as(f64, 100), x.ntu);
    try expect(x.seed == null); // p.1186: a negative seed is the default
    try expectEqual(@as(usize, 1), x.by_cols.len);
    try expect(x.random_effects);
    try expect(!d.hasErrors());
}

test "STAT-BCHOICE-001 invalid declarations are user errors" {
    var fx = newFixture();
    defer fx.arena.deinit();
    try fx.init(&.{choices});
    const tail = " class set; model y = x / choiceset=(set); run;";
    const cases = [_][2][]const u8{
        .{ "proc bchoice data=c inf=1e5;", "INF=" }, // p.1182: minimum 1E10
        .{ "proc bchoice data=c inf=1e28;", "INF=" }, // maximum 1E27
        .{ "proc bchoice data=c targaccept=0.995;", "TARGACCEPT=" }, // 0.01..0.99
        .{ "proc bchoice data=c tunewt=1.5;", "TUNEWT=" }, // 0..1
        .{ "proc bchoice data=c nmc=0;", "NMC=" },
        .{ "proc bchoice data=c thin=1.5;", "THIN=" },
        .{ "proc bchoice data=c nbi=-1;", "NBI=" },
        .{ "proc bchoice data=c seed=2147483648;", "SEED=" }, // p.1186: largest 2**31-1
        .{ "proc bchoice data=c alg=gibbs;", "gibbs" },
        .{ "proc bchoice data=c mchistory=full;", "full" },
        .{ "proc bchoice data=c mintune=7;", "MINTUNE=" },
        .{ "proc bchoice data=c order=data;", "order" },
        .{ "proc bchoice data=c data=c;", "data" },
        .{ "proc bchoice data=nosuch;", "input dataset not found" },
    };
    for (cases) |c| try fx.expectFailure(try std.fmt.allocPrint(fx.a(), "{s}{s}", .{ c[0], tail }), 1, c[1]);
    try fx.expectFailure("proc bchoice data=c; class set; run;", 1, "a MODEL statement is required");
    try fx.expectFailure("proc bchoice data=c; class set; model y = x / choiceset=(set); model y = x / choiceset=(set); run;", 1, "invalid statement");
    try fx.expectFailure("proc bchoice data=c; class nosuch; model y = x / choiceset=(set); run;", 1, "Variable nosuch not found.");
    try fx.expectFailure("proc bchoice data=c; class set; model y = nosuch / choiceset=(set); run;", 1, "Variable nosuch not found.");
    // Chapter 30 has no FREQ or WEIGHT statement.
    try fx.expectFailure("proc bchoice data=c; class set; freq x; model y = x / choiceset=(set); run;", 1, "invalid statement or token freq");
    try fx.expectFailure("proc bchoice data=c; class set; weight x; model y = x / choiceset=(set); run;", 1, "invalid statement or token weight");
    try fx.expectFailure("proc bchoice data=c; class set; model y = x / choiceset=(set); by nosuch; run;", 1, "Variable NOSUCH not found.");
}

test "STAT-BCHOICE-001 valid but unimplemented features are loud gaps" {
    var fx = newFixture();
    defer fx.arena.deinit();
    try fx.init(&.{ choices, awkward, empty, margarin });
    // The unchanged reference statement stops at posterior sampling: rc 2,
    // no listing, no estimate.
    try fx.expectFailure(reference_statement, 2, "posterior sampling of the choice model (STAT-BCHOICE-002");
    try fx.expectFailure("proc bchoice data=c seed=1; class set; model y = x / choiceset=(set); by g; run;", 2, "posterior sampling");
    try fx.expectFailure("proc bchoice data=c outpost=post; class set; model y = x / choiceset=(set); run;", 2, "OUTPOST=");
    try fx.expectFailure("proc bchoice data=c; class set; model y = x / choiceset=(set) type=probit; run;", 2, "MODEL option type");
    try fx.expectFailure("proc bchoice data=c; class set; model y = x; run;", 2, "MODEL without CHOICESET=");
    try fx.expectFailure("proc bchoice data=c; model y = x / choiceset=(set); run;", 2, "not a CLASS variable");
    try fx.expectFailure("proc bchoice data=c; class set; model y = x / choiceset=(set); class alt; run;", 2, "CLASS statement after MODEL");
    try fx.expectFailure("proc bchoice data=c; class set; model y = x / choiceset=(set); preddist out=p; run;", 2, "PREDDIST");
    try fx.expectFailure("proc bchoice data=c; class alt; model y = x / choiceset=(alt) ; run;", 2, "choice sets without exactly one chosen");
    try fx.expectFailure("proc bchoice data=e; class set; model y = / choiceset=(set); run;", 2, "without observations");
    // Missing value rules (p.1169) are not verified against SAS output.
    try fx.expectFailure("proc bchoice data=w; class set x; model y = / choiceset=(set); random x / subject=set; run;", 2, "missing values");
}

test "STAT-BCHOICE-001 BY boundaries and choice sets" {
    var fx = newFixture();
    defer fx.arena.deinit();
    try fx.init(&.{ choices, awkward });
    var d = diag.Diagnostics.init(fx.a());
    // Two BY groups: g=1 two sets of three; g=2 one set of three, one of two.
    const s = try fx.spec(&d, "proc bchoice data=c; class set; model y = x / choiceset=(set); by g; run;");
    const groups = try bchoice.plan(fx.cx(&d), s);
    try expectEqual(@as(usize, 2), groups.len);
    try expectEqual(@as(usize, 6), groups[0].read);
    try expectEqual(@as(usize, 1), groups[0].patterns.len);
    try expectEqual(bchoice.Pattern{ .sets = 2, .total = 3, .chosen = 1 }, groups[0].patterns[0]);
    try expectEqual(@as(usize, 5), groups[1].read);
    try expectEqual(@as(usize, 2), groups[1].patterns.len);
    try expectEqual(bchoice.Pattern{ .sets = 1, .total = 3, .chosen = 1 }, groups[1].patterns[0]);
    try expectEqual(bchoice.Pattern{ .sets = 1, .total = 2, .chosen = 1 }, groups[1].patterns[1]);
    // Only the last BY statement is used (p.1188).
    const last = try fx.spec(&d, "proc bchoice data=c; by alt; class set; model y = x / choiceset=(set); by g; run;");
    try expectEqual(@as(usize, 1), last.by_cols.len);
    try expectEqualStrings("g", last.input.ds.columns.items[last.by_cols[0]].name);
    // DESCENDING on ascending data / unsorted data: the documented BY error.
    try fx.expectFailure("proc bchoice data=c; class set; model y = x / choiceset=(set); by descending g; run;", 1, "not sorted in descending sequence");
    try fx.expectFailure("proc bchoice data=w; class set; model y = / choiceset=(set); by g; run;", 1, "not sorted in ascending sequence");
    // NOTSORTED accepts the grouped but unordered data (then gaps on its
    // missing value, never earlier).
    try fx.expectFailure("proc bchoice data=w; class set; model y = x / choiceset=(set); by g notsorted; run;", 2, "missing values");
}

test "STAT-BCHOICE-001 Margarin choice sets and start tables match the SAS reference" {
    var fx = newFixture();
    defer fx.arena.deinit();
    try fx.init(&.{margarin});
    var d = diag.Diagnostics.init(fx.a());
    const s = try fx.spec(&d, reference_statement);
    const groups = try bchoice.plan(fx.cx(&d), s);
    try expectEqual(@as(usize, 1), groups.len);
    const g = groups[0];
    // Reference "Choice Sets Summary": pattern 1, 3405 sets, 6 alternatives, 1 chosen, 5 not chosen.
    try expectEqual(@as(usize, 1), g.patterns.len);
    try expectEqual(bchoice.Pattern{ .sets = 3405, .total = 6, .chosen = 1 }, g.patterns[0]);
    var out: std.ArrayList(u8) = .empty;
    try bchoice.renderModelInfo(fx.a(), &out, s);
    try out.appendSlice(fx.a(), "\n\n");
    try bchoice.renderChoiceSummary(fx.a(), &out, g);
    try out.appendSlice(fx.a(), "\n\n");
    try bchoice.renderNObs(fx.a(), &out, g);
    // Copied from tests/STAT15.4-oracle/STAT-BCHOICE-001/documented_feature.expected.txt.
    try expectEqualStrings(
        "                  Model Information\n\n" ++
            "Data Set                     SASHELP.MARGARIN         \n" ++
            "Response Variable            Choice                   \n" ++
            "Type of Model                Logit                    \n" ++
            "Type of Choice Response      Binary                   \n" ++
            "Fixed Effects Included       No                       \n" ++
            "Random Effects Included      Yes                      \n" ++
            "Sampling Algorithm           Gamerman Metropolis      \n" ++
            "Burn-In Size                 200                      \n" ++
            "Simulation Size              1000                     \n" ++
            "Thinning                     2                        \n" ++
            "Random Number Seed           123                      \n" ++
            "Number of Threads            4                        \n" ++
            "\n\n" ++
            "                     Choice Sets Summary\n \n" ++
            "           Choice           Total          Chosen         Not\n" ++
            "Pattern      Sets    Alternatives    Alternatives      Chosen\n\n" ++
            "      1      3405               6               1           5\n" ++
            "\n\n" ++
            "        Number of Observations\n\n" ++
            "Number of Observations Read       20430\n" ++
            "Number of Observations Used       20430\n",
        out.items,
    );
    // Unverified configurations refuse to render.
    var other = s;
    other.fixed_effects = true;
    try std.testing.expectError(error.Unverified, bchoice.renderModelInfo(fx.a(), &out, other));
    other = s;
    other.seed = null;
    try std.testing.expectError(error.Unverified, bchoice.renderModelInfo(fx.a(), &out, other));
}
