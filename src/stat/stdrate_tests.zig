//! STAT-STDRATE-001 permanent checks: declarations, variable roles,
//! observation selection, BY boundaries, execution boundaries, and the
//! hand-derived direct rate standardization behind the default listing.
//! Data are invented.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const lex = @import("../lexer.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Library = @import("../exec.zig").Library;
const by = @import("by_groups.zig");
const stdrate = @import("stdrate.zig");
const A = std.mem.Allocator;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const nan = std.math.nan(f64);

/// study: age event total grp r b n; reference: age total event n.
fn pair(a: A, lib: *Library) !void {
    const study = try a.create(Dataset);
    study.* = Dataset.init(a, "study");
    _ = try study.addColumn("age", .char);
    _ = try study.addColumn("event", .num);
    _ = try study.addColumn("total", .num);
    _ = try study.addColumn("grp", .char);
    for ([_][]const u8{ "r", "b", "n" }) |name| _ = try study.addColumn(name, .num);
    try study.appendRow(&.{ .{ .str = "young" }, .{ .num = 10 }, .{ .num = 1000 }, .{ .str = "A" }, .{ .num = 0.01 }, .{ .num = 2 }, .{ .num = 1 } });
    try study.appendRow(&.{ .{ .str = "old" }, .{ .num = 30 }, .{ .num = 1500 }, .{ .str = "A" }, .{ .num = 0.02 }, .{ .num = 1 }, .{ .num = 2 } });
    try lib.put(study.name, study);
    const ref = try a.create(Dataset);
    ref.* = Dataset.init(a, "reference");
    _ = try ref.addColumn("age", .char);
    _ = try ref.addColumn("total", .num);
    _ = try ref.addColumn("event", .num);
    _ = try ref.addColumn("n", .num);
    try ref.appendRow(&.{ .{ .str = "young" }, .{ .num = 20000 }, .{ .num = 5 }, .{ .num = 1 } });
    try ref.appendRow(&.{ .{ .str = "old" }, .{ .num = 10000 }, .{ .num = 7 }, .{ .num = 2 } });
    try lib.put(ref.name, ref);
    // A reference without the study's STRATA variable `b`, and an empty study.
    const none = try a.create(Dataset);
    none.* = Dataset.init(a, "none");
    _ = try none.addColumn("age", .char);
    _ = try none.addColumn("event", .num);
    _ = try none.addColumn("total", .num);
    try lib.put(none.name, none);
}

/// cohort: n event total; standard: n total. Row comments name the rule.
fn missings(a: A, lib: *Library) !void {
    const study = try a.create(Dataset);
    study.* = Dataset.init(a, "cohort");
    for ([_][]const u8{ "n", "event", "total" }) |name| _ = try study.addColumn(name, .num);
    for ([_][3]f64{
        .{ 2, 30, 3000 },
        .{ nan, 5, 500 }, // missing stratum: excluded unless MISSING
        .{ 1, 12, 2000 },
        .{ 3, 40, 4000 },
    }) |r| try study.appendRow(&.{ .{ .num = r[0] }, .{ .num = r[1] }, .{ .num = r[2] } });
    try lib.put(study.name, study);
    const ref = try a.create(Dataset);
    ref.* = Dataset.init(a, "standard");
    for ([_][]const u8{ "n", "total" }) |name| _ = try ref.addColumn(name, .num);
    for ([_][2]f64{ .{ 1, 10000 }, .{ 2, 20000 }, .{ 3, 10000 }, .{ nan, 7000 } }) |r| try ref.appendRow(&.{ .{ .num = r[0] }, .{ .num = r[1] } });
    try lib.put(ref.name, ref);
}

const Outcome = struct { rc: u8, out: []const u8 };
const Fixture = struct {
    arena: std.heap.ArenaAllocator,
    lib: Library = undefined,
    fn a(self: *Fixture) A {
        return self.arena.allocator();
    }
    fn init(self: *Fixture, comptime build: fn (A, *Library) anyerror!void) !void {
        self.lib = Library.init(self.a());
        try build(self.a(), &self.lib);
    }
    fn cx(self: *Fixture, d: *diag.Diagnostics) proc.ProcCtx {
        return .{ .arena = self.a(), .lib = &self.lib, .diags = d };
    }
    /// Exit code under D-009 and the listing, via the captured reporter.
    fn outcome(self: *Fixture, source: []const u8) !Outcome {
        diag.resetGap();
        defer diag.resetGap();
        var d = diag.Diagnostics.init(self.a());
        var out: std.ArrayList(u8) = .empty;
        var failed = false;
        stdrate.run(self.cx(&d), &out, try lex.tokenize(self.a(), source, &d)) catch |err| {
            try expectEqual(error.ParseError, err);
            failed = true;
        };
        const rc = diag.exitCode(diag.gapHit(), d.hasErrors() or d.warning_status);
        try expectEqual(failed, diag.gapHit() or d.hasErrors());
        return .{ .rc = rc, .out = out.items };
    }
    fn spec(self: *Fixture, d: *diag.Diagnostics, source: []const u8) !stdrate.Spec {
        return stdrate.parse(self.cx(d), try lex.tokenize(self.a(), source, d));
    }
    fn selected(self: *Fixture, d: *diag.Diagnostics, source: []const u8) !stdrate.Selected {
        const s = try self.spec(d, source);
        const slices = try by.checkedSlices(self.a(), s.study, &.{}, &.{}, false, d);
        const ref = s.reference.?;
        const ref_rows = try self.a().alloc([]const @import("../value.zig").Value, ref.rowCount());
        for (ref_rows, 0..) |*row, r| row.* = ref.row(r);
        return stdrate.select(self.cx(d), s, slices[0].rows, ref_rows);
    }
};

test "STAT-STDRATE-001 declarations defaults and explicit settings" {
    var fx: Fixture = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer fx.arena.deinit();
    try fx.init(pair);
    var d = diag.Diagnostics.init(fx.a());
    const plain = try fx.spec(&d, "proc stdrate data=study refdata=reference method=direct; population event=event total=total; reference total=total;");
    try expectEqual(stdrate.Method.direct, plain.method);
    try expectEqual(stdrate.Stat.rate, plain.stat);
    try expectEqual(@as(f64, 100000), plain.mult);
    try expectEqual(@as(f64, 0.05), plain.alpha);
    try expectEqual(stdrate.Cl.normal, plain.cl);
    try expectEqual(stdrate.GammaType.average, plain.gamma_type);
    try expectEqual(stdrate.Order.internal, plain.order);
    try expectEqual(stdrate.Order.internal, plain.group_order);
    try expect(plain.effect == null and plain.group == null and plain.stats == null and plain.smr == null and plain.popevent == null);
    try expect(!plain.af and !plain.plots and !plain.missing and !plain.strata_effect and !plain.strata_statement and !plain.where and !plain.notsorted);
    try expectEqual(@as(usize, 0), plain.strata.len + plain.ref_strata.len + plain.by_cols.len);
    try expectEqual(@as(?usize, 1), plain.population.event);
    try expectEqual(@as(?usize, 2), plain.population.total);
    try expectEqual(@as(?usize, 1), plain.ref.total);
    try expect(plain.population.rate == null and plain.population.risk == null and plain.ref.event == null);

    const full = try fx.spec(&d, "proc stdrate data=work.study refdata=reference m=indirect(af) stat=rate(mult=1000) effect=diff alpha=0.1 cl=gamma(type=conservative) plots(only)=(rate dist);" ++
        " population event=event total=total rate(mult=100)=r group(order=data exposed='A')=grp popevent=40;" ++
        " reference total=total event=event refevent=12 reftotal=30000 refrate(mult=10)=0.4;" ++
        " strata age n / missing effect order=data stats(cl=poisson) smr; by n; by descending b notsorted; where total > 0;");
    try expectEqual(stdrate.Method.indirect, full.method);
    try expect(full.af and full.plots and !full.plots_none and full.missing and full.strata_effect and full.strata_statement and full.where and full.notsorted);
    try expectEqual(@as(f64, 1000), full.mult);
    try expectEqual(@as(f64, 0.1), full.alpha);
    try expectEqual(stdrate.Cl.gamma, full.cl);
    try expectEqual(stdrate.GammaType.conservative, full.gamma_type);
    try expectEqual(@as(?stdrate.Effect, .diff), full.effect);
    try expectEqual(@as(?usize, 4), full.population.rate);
    try expectEqual(@as(?f64, 100), full.population.rate_mult);
    try expectEqual(@as(?usize, 3), full.group);
    try expectEqual(stdrate.Order.data, full.group_order);
    try std.testing.expectEqualStrings("A", full.exposed.?);
    try expectEqual(@as(?f64, 40), full.popevent);
    try expectEqual(@as(?usize, 2), full.ref.event);
    try expectEqual(@as(?f64, 12), full.refevent);
    try expectEqual(@as(?f64, 30000), full.reftotal);
    try expectEqual(@as(?f64, 0.4), full.refrate);
    try expectEqual(@as(?f64, 10), full.refrate_mult);
    try std.testing.expectEqualSlices(usize, &.{ 0, 6 }, full.strata);
    try std.testing.expectEqualSlices(usize, &.{ 0, 3 }, full.ref_strata);
    try expectEqual(stdrate.Order.data, full.order);
    try expectEqual(@as(?stdrate.StrataCl, .poisson), full.stats);
    try expectEqual(@as(?stdrate.StrataCl, .normal), full.smr);
    // Only the last BY statement is used.
    try std.testing.expectEqualSlices(usize, &.{5}, full.by_cols);
    try std.testing.expectEqualSlices(bool, &.{true}, full.by_desc);

    const mh = try fx.spec(&d, "proc stdrate data=study method=mh(af) stat=risk effect cl=none plots=none; population event=event total=total group=grp; strata;");
    try expectEqual(stdrate.Method.mh, mh.method);
    try expectEqual(stdrate.Stat.risk, mh.stat);
    try expectEqual(@as(?stdrate.Effect, .ratio), mh.effect);
    try expect(mh.af and mh.plots_none and mh.reference == null and mh.strata_statement and mh.strata.len == 0);
    try expect(!d.hasErrors());
}

test "STAT-STDRATE-001 invalid declarations are user errors and unimplemented ones are gaps" {
    var fx: Fixture = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer fx.arena.deinit();
    try fx.init(pair);
    const head = "proc stdrate data=study refdata=reference method=direct";
    const body = "; population event=event total=total; reference total=total; strata age";
    const Case = struct { []const u8, u8 };
    for ([_]Case{
        .{ "proc stdrate data=study refdata=reference" ++ body ++ ";", 1 }, // METHOD= required
        .{ head ++ " bogus" ++ body ++ ";", 1 },
        .{ head ++ " method=mh" ++ body ++ ";", 1 }, // METHOD= twice
        .{ head ++ " data=study" ++ body ++ ";", 1 },
        .{ head ++ " refdata=reference" ++ body ++ ";", 1 },
        .{ "proc stdrate data=study refdata=reference method=xx" ++ body ++ ";", 1 },
        .{ "proc stdrate data=study refdata=reference method=direct(af)" ++ body ++ ";", 1 },
        .{ "proc stdrate data=nosuch refdata=reference method=direct" ++ body ++ ";", 1 },
        .{ "proc stdrate data=study refdata=nosuch method=direct" ++ body ++ ";", 1 },
        .{ head ++ " stat=odds" ++ body ++ ";", 1 },
        .{ head ++ " stat=risk(mult=10)" ++ body ++ ";", 1 },
        .{ head ++ " stat=rate(mult=250)" ++ body ++ ";", 1 }, // not a power of 10
        .{ head ++ " alpha=0" ++ body ++ ";", 1 },
        .{ head ++ " alpha=1.5" ++ body ++ ";", 1 },
        .{ head ++ " cl=exact" ++ body ++ ";", 1 },
        .{ head ++ " cl=normal(type=average)" ++ body ++ ";", 1 },
        .{ head ++ " effect=odds" ++ body ++ ";", 1 },
        .{ head ++ "; reference total=total; strata age;", 1 }, // POPULATION required
        .{ head ++ "; population event=event total=total; strata age;", 1 }, // REFERENCE required
        .{ "proc stdrate data=study method=mh; population event=event total=total; strata age;", 1 }, // GROUP= required
        .{ "proc stdrate data=study method=direct; population event=event total=total; reference total=total; strata age;", 1 }, // no REFDATA=
        .{ head ++ "; population event=nosuch total=total; reference total=total;", 1 },
        .{ head ++ "; population event=age total=total; reference total=total;", 1 }, // character EVENT=
        .{ head ++ "; population event=event event=event total=total; reference total=total;", 1 },
        .{ head ++ "; population event=event total=total bogus=1; reference total=total;", 1 },
        .{ head ++ "; population event=event total=total popevent=-1; reference total=total;", 1 },
        .{ head ++ "; population event=event total=total group(order=xx)=grp; reference total=total;", 1 },
        .{ head ++ "; population event=event total=total; reference total=nosuch;", 1 },
        .{ head ++ "; population event=event total=total; reference total=total reftotal=0;", 1 },
        .{ head ++ "; population event=event total=total; reference total=total refrisk=2;", 1 },
        .{ head ++ body ++ " nosuch;", 1 },
        .{ head ++ body ++ " b;", 1 }, // STRATA variable absent from the reference
        .{ head ++ body ++ " / bogus;", 1 },
        .{ head ++ body ++ " / order=xx;", 1 },
        .{ head ++ body ++ " / stats(cl=gamma);", 1 },
        .{ head ++ body ++ "; by nosuch;", 1 },
        .{ head ++ body ++ "; bogus age;", 1 },
        // SAS 9.4 reference runs (2026-11-29): REFDATA= options act on the
        // reference, so `old` has no reference total (ERROR); a second STRATA
        // statement adds its variables, and `b` is not in the reference.
        .{ "proc stdrate data=study refdata=reference(obs=1) method=direct" ++ body ++ ";", 1 },
        .{ head ++ body ++ "; strata b;", 1 },
        // Valid declarations whose results are not implemented.
        .{ "proc stdrate data=study refdata=reference method=indirect" ++ body ++ ";", 2 },
        .{ "proc stdrate data=study refdata=reference method=indirect(af)" ++ body ++ ";", 2 },
        .{ "proc stdrate data=study method=mh; population event=event total=total group=grp; strata age;", 2 },
        .{ head ++ " stat=risk" ++ body ++ ";", 2 },
        .{ head ++ " alpha=0.1" ++ body ++ ";", 2 },
        .{ head ++ " cl=lognormal" ++ body ++ ";", 2 },
        .{ head ++ " cl=gamma" ++ body ++ ";", 2 },
        .{ head ++ " cl=none" ++ body ++ ";", 2 },
        .{ head ++ " effect" ++ body ++ ";", 2 },
        .{ head ++ " plots=all" ++ body ++ ";", 2 },
        .{ head ++ " plots(only)=(rate dist)" ++ body ++ ";", 2 },
        .{ head ++ "; population event=event total=total group=grp; reference total=total; strata age;", 2 },
        .{ head ++ "; population event=event total=total popevent=40; reference total=total; strata age;", 2 },
        .{ head ++ "; population rate=r total=total; reference total=total; strata age;", 2 },
        .{ head ++ "; population event=event; reference total=total; strata age;", 2 },
        .{ head ++ "; population event=event total=total; reference event=event total=total; strata age;", 2 },
        .{ head ++ "; population event=event total=total; reference total=total reftotal=30000; strata age;", 2 },
        .{ head ++ "; population event=event total=total; reference refevent=12; strata age;", 2 },
        .{ head ++ body ++ " / effect;", 2 },
        .{ head ++ body ++ " / stats;", 2 },
        .{ head ++ body ++ " / smr(cl=none);", 2 },
        .{ head ++ body ++ " / missing; strata b / order=data;", 2 }, // differing options in a second STRATA statement
        .{ head ++ body ++ "; by n b;", 1 }, // BY variables only partly in REFDATA=: SAS ERROR (X09)
        .{ head ++ body ++ "; by n b grp;", 1 }, // several BY variables absent from REFDATA=: SAS ERROR per variable (B01)
        // Execution boundaries on data.
        .{ head ++ " stat=rate(mult=10000000000)" ++ body ++ ";", 2 }, // multiplier display above 1E9 unverified
    }) |case| {
        const result = try fx.outcome(case[0]);
        std.testing.expectEqual(case[1], result.rc) catch |err| {
            std.debug.print("case: {s}\n", .{case[0]});
            return err;
        };
        try expectEqual(@as(usize, 0), result.out.len);
    }
    // Declarations settled by SAS 9.4 reference runs (2026-11-28): each
    // runs and prints both tables (rc 0, or rc 1 after a WARNING), or is the
    // documented ERROR (rc 1, no listing).
    for ([_]Case{
        .{ "proc stdrate refdata=reference method=direct" ++ body ++ ";", 1 }, // DATA= omitted: the last data set, the empty `none`
        .{ head ++ " stat=rate(mult=1000)" ++ body ++ ";", 0 },
        .{ head ++ "; population event=event total=total; reference total=total; reference total=total; strata age;", 0 },
        .{ head ++ body ++ "; strata age;", 0 }, // identical STRATA statement
        .{ head ++ body ++ " age;", 0 }, // repeated STRATA variable
        .{ head ++ body ++ "; format age $3.;", 0 },
        .{ head ++ body ++ "; where total > 0;", 0 },
        .{ head ++ "; population event=event total=total; reference total=total;", 0 }, // no STRATA
        .{ head ++ "; population event=event total=total; reference total=total; strata;", 0 },
        .{ "proc stdrate data=none refdata=reference method=direct" ++ body ++ ";", 1 }, // empty study: WARNING per reference stratum, listing of missing values
        .{ head ++ "; population event=event total=total; population event=event total=total; reference total=total; strata age;", 1 },
        .{ head ++ body ++ "; where grp = 'A';", 1 }, // WHERE variable absent from REFDATA=
        .{ "proc stdrate data=study(where=(age='young')) refdata=reference method=direct" ++ body ++ ";", 1 }, // DATA= options; WARNING for `old`
        // SAS 9.4 reference runs (2026-11-29).
        .{ head ++ body ++ " / order=formatted;", 0 },
        .{ head ++ body ++ "; by n;", 0 }, // BY variable also in REFDATA=: matched groups
        .{ head ++ body ++ "; by n notsorted;", 0 },
        .{ head ++ body ++ "; reference total=n;", 0 }, // the first REFERENCE statement is used
    }) |case| {
        const result = try fx.outcome(case[0]);
        std.testing.expectEqual(case[1], result.rc) catch |err| {
            std.debug.print("case: {s}\n", .{case[0]});
            return err;
        };
        try expectEqual(case[1] == 0 or std.mem.indexOf(u8, case[0], "data=none") != null or std.mem.startsWith(u8, case[0], "proc stdrate refdata=") or std.mem.indexOf(u8, case[0], "(where=") != null, result.out.len > 0);
    }
    // BY boundary: the study is in descending order of b, so ascending BY b
    // is the documented sort error (rc 1), not a gap.
    try expectEqual(@as(u8, 1), (try fx.outcome(head ++ body ++ "; by b;")).rc);
}

test "STAT-STDRATE-001 observation selection, level matching and ordering" {
    var fx: Fixture = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer fx.arena.deinit();
    try fx.init(missings);
    var d = diag.Diagnostics.init(fx.a());
    const head = "proc stdrate data=cohort refdata=standard method=direct; population event=event total=total; reference total=total; strata n";
    // Default: the missing-stratum observation of each data set is excluded;
    // levels come back in ORDER=INTERNAL order.
    const plain = try fx.selected(&d, head ++ ";");
    try expectEqual(@as(usize, 4), plain.study_read);
    try expectEqual(@as(usize, 3), plain.study_used);
    try expectEqual(@as(usize, 4), plain.reference_read);
    try expectEqual(@as(usize, 3), plain.reference_used);
    try expectEqual(@as(usize, 3), plain.strata.len);
    for (plain.strata, [_]f64{ 1, 2, 3 }, [_]f64{ 12, 30, 40 }, [_]f64{ 2000, 3000, 4000 }, [_]f64{ 10000, 20000, 10000 }) |st, level, events, time, ref_time| {
        try expectEqual(level, st.key[0].num);
        try expectEqual(events, st.events);
        try expectEqual(time, st.time);
        try expectEqual(ref_time, st.ref_time);
    }
    // ORDER=DATA keeps the study data order.
    const data = try fx.selected(&d, head ++ " / order=data;");
    for (data.strata, [_]f64{ 2, 1, 3 }) |st, level| try expectEqual(level, st.key[0].num);
    // MISSING makes the missing value a level, sorted first.
    const missing = try fx.selected(&d, head ++ " / missing;");
    try expectEqual(@as(usize, 4), missing.study_used);
    try expectEqual(@as(usize, 4), missing.reference_used);
    try expectEqual(@as(usize, 4), missing.strata.len);
    try expect(std.math.isNan(missing.strata[0].key[0].num));
    try expectEqual(@as(f64, 5), missing.strata[0].events);
    try expectEqual(@as(f64, 7000), missing.strata[0].ref_time);
    try expect(!d.hasErrors());
}

test "STAT-STDRATE-001 direct standardization matches hand calculation" {
    // Reference case: rates 10/1000 and 30/1500, reference times 20000 and
    // 10000. Expected = 20000*0.01 + 10000*0.02 = 400; estimate = 400/30000;
    // variance = (2/3)^2*10/1000^2 + (1/3)^2*30/1500^2 = 16/2700000.
    const r = stdrate.direct(&.{
        .{ .key = &.{}, .events = 10, .time = 1000, .ref_time = 20000 },
        .{ .key = &.{}, .events = 30, .time = 1500, .ref_time = 10000 },
    });
    const tol = 1e-12;
    try std.testing.expectApproxEqRel(@as(f64, 40), r.events, tol);
    try std.testing.expectApproxEqRel(@as(f64, 2500), r.time, tol);
    try std.testing.expectApproxEqRel(@as(f64, 0.016), r.crude, tol);
    try std.testing.expectApproxEqRel(@as(f64, 400), r.expected, tol);
    try std.testing.expectApproxEqRel(@as(f64, 30000), r.ref_time, tol);
    try std.testing.expectApproxEqRel(@as(f64, 4.0 / 300.0), r.estimate, tol);
    try std.testing.expectApproxEqRel(@sqrt(@as(f64, 16.0 / 2700000.0)), r.se, tol);
    try std.testing.expectApproxEqRel(4.0 / 300.0 - 1.959963984540054 * @sqrt(@as(f64, 16.0 / 2700000.0)), r.lower, tol);
    try std.testing.expectApproxEqRel(4.0 / 300.0 + 1.959963984540054 * @sqrt(@as(f64, 16.0 / 2700000.0)), r.upper, tol);
    // Three strata: weights 1/4, 1/2, 1/4; rates 0.006, 0.01, 0.01.
    // Expected = 60 + 200 + 100 = 360; estimate = 0.009;
    // variance = 12/64e6 + 30/36e6 + 40/256e6 = 1.875e-7 + 8.3333e-7 + 1.5625e-7.
    const three = stdrate.direct(&.{
        .{ .key = &.{}, .events = 12, .time = 2000, .ref_time = 10000 },
        .{ .key = &.{}, .events = 30, .time = 3000, .ref_time = 20000 },
        .{ .key = &.{}, .events = 40, .time = 4000, .ref_time = 10000 },
    });
    try std.testing.expectApproxEqRel(@as(f64, 360), three.expected, tol);
    try std.testing.expectApproxEqRel(@as(f64, 0.009), three.estimate, tol);
    try std.testing.expectApproxEqRel(@as(f64, 82.0 / 9000.0), three.crude, tol);
    try std.testing.expectApproxEqRel(@as(f64, 1.0849347), three.se * 1000, 1e-6);
}

test "STAT-STDRATE-001 default direct rate listing" {
    var fx: Fixture = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer fx.arena.deinit();
    try fx.init(pair);
    const result = try fx.outcome("proc stdrate data=study refdata=reference method=direct stat=rate; population event=event total=total; reference total=total; strata age;");
    try expectEqual(@as(u8, 0), result.rc);
    try std.testing.expectEqualStrings(
        \\
        \\The STDRATE Procedure
        \\
        \\          Standardization Information
        \\
        \\Data Set                             WORK.STUDY
        \\Reference Data Set               WORK.REFERENCE
        \\Method                   Direct Standardization
        \\Statistic                                  Rate
        \\Number of Strata                              2
        \\Rate Multiplier                          100000
        \\
        \\The STDRATE Procedure
        \\
        \\
    ++ "                             Directly Standardized Rate Estimates \n" ++ // the reference has these trailing blanks
        "                                    Rate Multiplier = 100000\n \n" ++
        \\--------Study Population-------  -Reference Population-  -----------Standardized Rate----------
        \\Observed  Population-     Crude  Expected   Population-            Standard      95% Normal
        \\  Events         Time      Rate    Events          Time  Estimate     Error   Confidence Limits
        \\
        \\      40         2500    1600.0   400.000         30000    1333.3     243.4     856.2    1810.5
        \\
    , result.out);
    // A numeric STRATA variable with the same levels gives the same analysis.
    const numeric = try fx.outcome("proc stdrate data=study refdata=reference method=direct; population event=event total=total; reference total=total; strata n;");
    try expectEqual(@as(u8, 0), numeric.rc);
    try std.testing.expectEqualStrings(result.out, numeric.out);
    // PLOTS=NONE is the same analysis without graphs.
    const none = try fx.outcome("proc stdrate data=study refdata=reference method=direct plots=none; population event=event total=total; reference total=total; strata age;");
    try expectEqual(@as(u8, 0), none.rc);
    try std.testing.expectEqualStrings(result.out, none.out);
}

/// Close-out data (invented): `s` age event total site; `ref9` age total
/// site (site 9 only); `refp` age total; `zt`/`ne` a zero TOTAL= and a
/// negative EVENT=; `rz` a zero reference TOTAL=; `me` one missing EVENT=.
fn closeout(a: A, lib: *Library) !void {
    const Spec = struct { name: []const u8, cols: []const []const u8, rows: []const []const ?f64, chars: []const []const u8 };
    const specs = [_]Spec{
        .{ .name = "s", .cols = &.{ "age", "event", "total", "site" }, .chars = &.{ "young", "old" }, .rows = &.{ &.{ 10, 1000, 1 }, &.{ 30, 1500, 1 } } },
        .{ .name = "ref9", .cols = &.{ "age", "total", "site" }, .chars = &.{ "young", "old" }, .rows = &.{ &.{ 20000, 9 }, &.{ 10000, 9 } } },
        .{ .name = "refp", .cols = &.{ "age", "total" }, .chars = &.{ "young", "old" }, .rows = &.{ &.{20000}, &.{10000} } },
        .{ .name = "zt", .cols = &.{ "age", "event", "total" }, .chars = &.{ "young", "young", "old" }, .rows = &.{ &.{ 10, 1000 }, &.{ 0, 0 }, &.{ 30, 1500 } } },
        .{ .name = "ne", .cols = &.{ "age", "event", "total" }, .chars = &.{ "young", "young", "old" }, .rows = &.{ &.{ 10, 1000 }, &.{ -2, 100 }, &.{ 30, 1500 } } },
        .{ .name = "rz", .cols = &.{ "age", "total" }, .chars = &.{ "young", "young", "old" }, .rows = &.{ &.{20000}, &.{0}, &.{10000} } },
        .{ .name = "me", .cols = &.{ "age", "event", "total" }, .chars = &.{"young"}, .rows = &.{&.{ null, 1000 }} },
        .{ .name = "x2r", .cols = &.{ "age", "total" }, .chars = &.{ "young", "old" }, .rows = &.{ &.{null}, &.{10000} } },
        .{ .name = "bs", .cols = &.{ "age", "event", "total", "site" }, .chars = &.{ "old", "young", "old", "young" }, .rows = &.{ &.{ 30, 1500, 1 }, &.{ 10, 1000, 1 }, &.{ 25, 1400, 2 }, &.{ 12, 1100, 2 } } },
        .{ .name = "br1", .cols = &.{ "age", "total", "site" }, .chars = &.{ "young", "old" }, .rows = &.{ &.{ 20000, 1 }, &.{ 10000, 1 } } },
        // Close-out 3: `r5` two REFDATA=-only strata, one with only a missing
        // TOTAL=; `bg`/`rg` BY g h k with only g in the reference; `rcs` a
        // character `site` beside the numeric study `site`.
        .{ .name = "r5", .cols = &.{ "age", "total" }, .chars = &.{ "young", "old", "mid", "zed" }, .rows = &.{ &.{20000}, &.{10000}, &.{null}, &.{5000} } },
        .{ .name = "bg", .cols = &.{ "age", "event", "total", "g", "h", "k" }, .chars = &.{ "young", "old", "young", "old" }, .rows = &.{ &.{ 10, 1000, 1, 1, 1 }, &.{ 30, 1500, 1, 1, 1 }, &.{ 10, 1000, 2, 1, 2 }, &.{ 30, 1500, 2, 1, 2 } } },
        .{ .name = "rg", .cols = &.{ "age", "total", "g" }, .chars = &.{ "young", "old", "young", "old" }, .rows = &.{ &.{ 20000, 1 }, &.{ 10000, 1 }, &.{ 20000, 2 }, &.{ 10000, 2 } } },
        .{ .name = "rcs", .cols = &.{ "site", "total" }, .chars = &.{"1"}, .rows = &.{&.{30000}} },
        // `rus` a REFDATA= not sorted by the BY variable site.
        .{ .name = "rus", .cols = &.{ "age", "total", "site" }, .chars = &.{ "young", "old", "young", "old" }, .rows = &.{ &.{ 20000, 2 }, &.{ 10000, 2 }, &.{ 20000, 1 }, &.{ 10000, 1 } } },
    };
    for (specs) |sp| {
        const ds = try a.create(Dataset);
        ds.* = Dataset.init(a, sp.name);
        _ = try ds.addColumn(sp.cols[0], .char);
        for (sp.cols[1..]) |c| _ = try ds.addColumn(c, .num);
        for (sp.rows, sp.chars) |r, ch| {
            const row = try a.alloc(@import("../value.zig").Value, r.len + 1);
            row[0] = .{ .str = ch };
            for (r, row[1..]) |x, *v| v.* = .{ .num = x orelse nan };
            try ds.appendRow(row);
        }
        try lib.put(ds.name, ds);
    }
}

test "STAT-STDRATE-001 close-out ERROR and WARNING texts match SAS" {
    var fx: Fixture = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer fx.arena.deinit();
    try fx.init(closeout);
    const roles = " method=direct stat=rate; population event=event total=total; reference total=total;";
    // SAS 9.4 reference runs (2026-11-29), each logging exactly these lines
    // and printing no listing.
    const Case = struct { []const u8, []const []const u8 };
    for ([_]Case{
        .{ "proc stdrate data=s refdata=refp(where=(age='young'))" ++ roles ++ " strata age;", &.{"The reference total is missing in the stratum age=old."} },
        .{ "proc stdrate data=s refdata=ref9" ++ roles ++ " strata age; strata site;", &.{
            "The stratum in the REFDATA= data set, age=young site=               9, does not have a matched stratum in the DATA= data set.",
            "The stratum in the REFDATA= data set, age=old site=               9, does not have a matched stratum in the DATA= data set.",
            "The reference total is missing in the stratum age=old site=               1.",
        } },
        .{ "proc stdrate data=zt refdata=refp" ++ roles ++ " strata age;", &.{"The observation values for the TOTAL= variable in the POPULATION statement must be positive."} },
        .{ "proc stdrate data=ne refdata=refp" ++ roles ++ " strata age;", &.{"The observation values for the EVENT= variable in the POPULATION statement must be nonnegative."} },
        .{ "proc stdrate data=s refdata=rz" ++ roles ++ " strata age;", &.{"The observation values for the TOTAL= variable in the REFERENCE statement must be positive."} },
        .{ "proc stdrate data=me refdata=refp" ++ roles, &.{"The population rate is missing in the data set."} },
        .{ "proc stdrate data=s refdata=ref9" ++ roles ++ " strata age; by site;", &.{"The REFDATA= data set does not have matched BY group."} },
        // X02: a reference stratum whose only TOTAL= is missing; X09: BY
        // variables only partly in REFDATA=.
        .{ "proc stdrate data=s refdata=x2r" ++ roles ++ " strata age;", &.{"The reference total is missing in the stratum age=young."} },
        .{ "proc stdrate data=bs refdata=refp" ++ roles ++ " strata age; by site age;", &.{ "The BY variable site is not found in data set WORK.REFP.", "The reference data set does not have all the BY variables matched." } },
    }) |case| {
        var d = diag.Diagnostics.init(fx.a());
        var out: std.ArrayList(u8) = .empty;
        try std.testing.expectError(error.ParseError, stdrate.run(fx.cx(&d), &out, try lex.tokenize(fx.a(), case[0], &d)));
        try expectEqual(@as(usize, 0), out.items.len);
        try expect(!diag.gapHit());
        std.testing.expectEqual(case[1].len, d.list.items.len) catch |err| {
            std.debug.print("case: {s}\n", .{case[0]});
            for (d.list.items) |m| std.debug.print("  {s}\n", .{m.message});
            return err;
        };
        for (case[1], d.list.items) |want, got| try std.testing.expectEqualStrings(want, got.message);
    }
}

test "STAT-STDRATE-001 close-out 3 ERROR and WARNING texts match SAS" {
    var fx: Fixture = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer fx.arena.deinit();
    try fx.init(closeout);
    const roles = " method=direct stat=rate; population event=event total=total; reference total=total;";
    // SAS 9.4 reference runs R02, B01 and B04 (2026-11-29, invented data),
    // each logging exactly these lines and printing no listing.
    const Case = struct { []const u8, []const []const u8 };
    for ([_]Case{
        .{ "proc stdrate data=s refdata=r5" ++ roles ++ " strata age;", &.{
            "The stratum in the REFDATA= data set, age=mid, does not have a matched stratum in the DATA= data set.",
            "The stratum in the REFDATA= data set, age=zed, does not have a matched stratum in the DATA= data set.",
            "The reference total is missing in the stratum .",
        } },
        .{ "proc stdrate data=bg refdata=rg" ++ roles ++ " strata age; by g h k;", &.{ "The BY variable h is not found in data set WORK.RG.", "The BY variable k is not found in data set WORK.RG.", "The reference data set does not have all the BY variables matched." } },
        .{ "proc stdrate data=s refdata=rcs" ++ roles ++ " by site;", &.{ "The BY variable site in data set WORK.S is numeric, but in data set WORK.RCS it is character.", "The reference data set does not have all the BY variables matched." } },
    }) |case| {
        diag.resetGap();
        var d = diag.Diagnostics.init(fx.a());
        var out: std.ArrayList(u8) = .empty;
        try std.testing.expectError(error.ParseError, stdrate.run(fx.cx(&d), &out, try lex.tokenize(fx.a(), case[0], &d)));
        try expectEqual(@as(usize, 0), out.items.len);
        try expect(!diag.gapHit());
        std.testing.expectEqual(case[1].len, d.list.items.len) catch |err| {
            std.debug.print("case: {s}\n", .{case[0]});
            for (d.list.items) |m| std.debug.print("  {s}\n", .{m.message});
            return err;
        };
        for (case[1], d.list.items) |want, got| try std.testing.expectEqualStrings(want, got.message);
    }
    // Still loud (rc 2): an unsorted REFDATA= with the BY variable (SAS reads
    // its BY groups in sequence and raises the sort ERROR late).
    diag.resetGap();
    defer diag.resetGap();
    var d = diag.Diagnostics.init(fx.a());
    var out: std.ArrayList(u8) = .empty;
    try std.testing.expectError(error.ParseError, stdrate.run(fx.cx(&d), &out, try lex.tokenize(fx.a(), "proc stdrate data=bs refdata=rus" ++ roles ++ " strata age; by site;", &d)));
    try expect(diag.gapHit());
}

test "STAT-STDRATE-001 BY groups before an unmatched REFDATA= group are listed" {
    var fx: Fixture = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer fx.arena.deinit();
    try fx.init(closeout);
    // SAS 9.4 reference run X03: site=1 is listed, then site=2 has no
    // reference group and the step stops with the ERROR.
    var d = diag.Diagnostics.init(fx.a());
    var out: std.ArrayList(u8) = .empty;
    try std.testing.expectError(error.ParseError, stdrate.run(fx.cx(&d), &out, try lex.tokenize(fx.a(), "proc stdrate data=bs refdata=br1 method=direct stat=rate; population event=event total=total; reference total=total; strata age; by site;", &d)));
    try expect(!diag.gapHit());
    try expect(std.mem.indexOf(u8, out.items, "site=1") != null and std.mem.indexOf(u8, out.items, "site=2") == null);
    try expect(std.mem.indexOf(u8, out.items, "      40         2500    1600.0   400.000         30000    1333.3     243.4     856.2    1810.5") != null);
    try expectEqual(@as(usize, 1), d.list.items.len);
    try std.testing.expectEqualStrings("The REFDATA= data set does not have matched BY group.", d.list.items[0].message);
}
