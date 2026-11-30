//! STAT-SEQDESIGN-001 permanent tests: PROC SEQDESIGN / `label:` DESIGN /
//! SAMPLESIZE declarations, documented defaults and value sets, required
//! statements and options, and the loud execution boundary. Expected values
//! are the documented defaults of the chapter's Syntax section (pp.8927-8937),
//! never opensas output.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const lex = @import("../lexer.zig");
const Library = @import("../exec.zig").Library;
const sd = @import("seqdesign.zig");
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

const Env = struct {
    arena: std.heap.ArenaAllocator,
    lib: Library = undefined,
    diags: diag.Diagnostics = undefined,
    fn init(self: *Env) void {
        const a = self.arena.allocator();
        self.lib = Library.init(a);
        self.diags = diag.Diagnostics.init(a);
        diag.resetGap();
    }
    fn cx(self: *Env) proc.ProcCtx {
        return .{ .arena = self.arena.allocator(), .lib = &self.lib, .diags = &self.diags };
    }
    fn toks(self: *Env, source: []const u8) ![]lex.Token {
        return lex.tokenize(self.arena.allocator(), source, &self.diags);
    }
    fn parse(self: *Env, source: []const u8) !sd.Spec {
        return sd.parse(self.cx(), try self.toks(source));
    }
    /// Run a step; returns the D-009 class (0 ok, 1 user error, 2 gap).
    fn rc(self: *Env, source: []const u8) !u8 {
        diag.resetGap();
        var out: std.ArrayList(u8) = .empty;
        sd.run(self.cx(), &out, try self.toks(source)) catch |e| {
            if (e != error.ParseError) return e;
            try expectEqual(@as(usize, 0), out.items.len); // nothing printed on failure
            return if (diag.gapHit()) 2 else 1;
        };
        return 0;
    }
    fn lastMessage(self: *Env) []const u8 {
        const l = self.diags.list.items;
        return if (l.len == 0) "" else l[l.len - 1].message;
    }
};

fn env() Env {
    return .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
}

test "STAT-SEQDESIGN-001 documented defaults" {
    var e = env();
    defer e.arena.deinit();
    e.init();
    const s = try e.parse("proc seqdesign; design nstages=1; run;");
    try expect(s.altref == null and s.altref_lower == null and s.altref_upper == null and s.maxinfo == null);
    try expectEqual(sd.Scale.stdz, s.bscale);
    try expect(!s.errspend and s.pss == null and s.stopprob == null and !s.plots and s.samplesize == null);
    try expectEqual(@as(usize, 1), s.designs.len);
    const d = s.designs[0];
    try expect(d.label == null);
    try expectEqual(@as(usize, 1), d.nstages.?);
    try expectEqual(@as(f64, 0.05), d.alpha);
    try expectEqual(@as(f64, 0.10), d.beta);
    try expectEqual(sd.Alt.twosided, d.alt);
    try expectEqual(sd.Stop.reject, d.stop);
    try expect(d.betaoverlap_adjust and d.betaboundary_binding and d.boundarykey == null and d.info_cum == null and d.methods.len == 0);
    // PSS / STOPPROB without CREF= take CREF= 0 0.5 1 1.5; SAMPLESIZE without MODEL= is TWOSAMPLEMEAN.
    const p = try e.parse("proc seqdesign pss stopprob; design nstages=2 method=poc; samplesize; run;");
    try expectEqual(@as(usize, 4), p.pss.?.len);
    try expectEqual(@as(f64, 1.5), p.stopprob.?[3]);
    try expectEqual(sd.Model.twosamplemean, p.samplesize.?);
}

test "STAT-SEQDESIGN-001 explicit settings, aliases and multiple designs" {
    var e = env();
    defer e.arena.deinit();
    e.init();
    const s = try e.parse("proc seqdesign altref=-10(lower=-8 upper=12) bscale=mle maxinfo=0.2 errspend pss(cref=0 1) stopprob(cref=2) " ++
        "plots(only)=(asn(cref=0 1) boundary(hscale=samplesize) combinedboundary(hscale=stage) errspend(hscale=info) power);\n" ++
        "TwoSidedOBrienFleming: design nstages=4 method=obf alpha=0.1(lower=0.04) beta=0.2(upper=0.15) betaoverlap=noadjust boundarykey=beta " ++
        "info=cum(1 2 4) stop=both(betaboundary=nonbinding);\n" ++
        "design nstages=3 alt=upper method(alpha)=errfuncpow(rho=3) method(beta)=errfuncgamma overlap=adjust;\n" ++
        "samplesize model(ceiladjdesign=exclude)=twosamplefreq(nullprop=0.6 prop=0.7);\nods output Boundary=b;\nrun;");
    try expectEqual(@as(f64, -10), s.altref.?);
    try expectEqual(@as(f64, -8), s.altref_lower.?);
    try expectEqual(@as(f64, 12), s.altref_upper.?);
    try expectEqual(sd.Scale.mle, s.bscale);
    try expectEqual(@as(f64, 0.2), s.maxinfo.?);
    try expect(s.errspend and s.pss.?.len == 2 and s.stopprob.?[0] == 2);
    try expect(s.plots and s.plots_only and s.plot_reqs.len == 5);
    try expectEqual(sd.HScale.samplesize, s.plot_reqs[1].hscale.?);
    try expectEqual(sd.HScale.stage, s.plot_reqs[2].hscale.?);
    try expectEqual(@as(usize, 2), s.plot_reqs[0].cref.?.len);
    try expectEqual(sd.Model.twosamplefreq, s.samplesize.?);
    try expect(s.ceiladj_include.? == false);
    try expectEqual(@as(usize, 2), s.designs.len);
    const a = s.designs[0];
    try expect(std.mem.eql(u8, "TwoSidedOBrienFleming", a.label.?));
    try expectEqual(sd.Method.obf, a.methods[0].method);
    try expectEqual(sd.Which.all, a.methods[0].which);
    try expectEqual(@as(f64, 0.04), a.alpha_lower.?);
    try expectEqual(@as(f64, 0.15), a.beta_upper.?);
    try expect(!a.betaoverlap_adjust and !a.betaboundary_binding);
    try expectEqual(sd.Key.beta, a.boundarykey.?);
    try expectEqual(sd.Stop.both, a.stop);
    try expectEqual(@as(usize, 3), a.info_cum.?.len);
    const b = s.designs[1];
    try expect(b.label == null and b.alt == .upper and b.betaoverlap_adjust);
    try expectEqual(sd.Which.alpha, b.methods[0].which);
    try expectEqual(sd.Method.errfuncpow, b.methods[0].method);
    try expect(b.methods[0].has_args);
    try expectEqual(sd.Which.beta, b.methods[1].which);
    // Method aliases (p.8934-8936).
    const m = try e.parse("proc seqdesign; design nstages=2 method=obrienfleming; design nstages=2 method=pocock; design nstages=2 method=peto(z=3);" ++
        " design nstages=2 method(reject)=triangular(tau=1) method(accept)=unified; run;");
    try expectEqual(sd.Method.obf, m.designs[0].methods[0].method);
    try expectEqual(sd.Method.poc, m.designs[1].methods[0].method);
    try expectEqual(sd.Method.hp, m.designs[2].methods[0].method);
    try expectEqual(sd.Which.alpha, m.designs[3].methods[0].which);
    try expectEqual(sd.Method.uni, m.designs[3].methods[1].method);
}

test "STAT-SEQDESIGN-001 SAS-verified acceptances" {
    var e = env();
    defer e.arena.deinit();
    e.init();
    // Repeated ALTREF=: the last one wins.
    const a = try e.parse("proc seqdesign altref=1(lower=-3) altref=2; design nstages=2 method=obf; run;");
    try expectEqual(@as(f64, 2), a.altref.?);
    try expect(a.altref_lower == null);
    // A repeated design label runs both designs.
    const b = try e.parse("proc seqdesign; a: design nstages=2 method=obf; A: design nstages=2 method=poc; run;");
    try expectEqual(@as(usize, 2), b.designs.len);
    // The first SAMPLESIZE statement is used.
    const c = try e.parse("proc seqdesign; design nstages=2 method=obf; samplesize; samplesize model=inputnobs(n=100); run;");
    try expectEqual(sd.Model.twosamplemean, c.samplesize.?);
    // ALPHA=( LOWER= ) on a one-sided design is accepted.
    const d = try e.parse("proc seqdesign; design nstages=1 alt=upper alpha=0.05(lower=0.01); run;");
    try expectEqual(@as(f64, 0.01), d.designs[0].alpha_lower.?);
}

test "STAT-SEQDESIGN-001 user errors (rc 1)" {
    var e = env();
    defer e.arena.deinit();
    e.init();
    const cases = [_]struct { []const u8, []const u8 }{
        .{ "proc seqdesign altref=1; run;", "The DESIGN statement is required." },
        .{ "proc seqdesign; samplesize; run;", "The DESIGN statement is required." },
        .{ "proc seqdesign; design method=obf; run;", "The option NSTAGES= is required." },
        .{ "proc seqdesign; design nstages=4; run;", "The METHOD= option is required in the DESIGN statement if more than one stage is specified." },
        .{ "proc seqdesign; design nstages=26 method=obf; run;", "larger than the maximum number of stages, 25." },
        .{ "proc seqdesign; design nstages=0 method=obf; run;", "1 to 25" },
        .{ "proc seqdesign; design nstages=2.5 method=obf; run;", "1 to 25" },
        .{ "proc seqdesign; design nstages=2 method=foo; run;", "unknown METHOD=" },
        .{ "proc seqdesign; design nstages=2 method=obf(rho=1); run;", "invalid option" },
        .{ "proc seqdesign; design nstages=2 method=errspend; run;", "requires ( numbers )" },
        .{ "proc seqdesign; design nstages=1 alpha=1.5; run;", "between 0 and 1" },
        .{ "proc seqdesign; design nstages=1 beta=0; run;", "between 0 and 1" },
        .{ "proc seqdesign; design nstages=1 alt=both; run;", "LOWER, UPPER or TWOSIDED" },
        .{ "proc seqdesign; design nstages=1 stop=never; run;", "ACCEPT, REJECT or BOTH" },
        .{ "proc seqdesign; design nstages=1 stop=reject(betaboundary=binding); run;", "invalid option" },
        .{ "proc seqdesign; design nstages=1 boundarykey=gamma; run;", "ALPHA, BETA, BOTH or NONE" },
        .{ "proc seqdesign; design nstages=1 info=cum(2 1); run;", "positive and increasing" },
        .{ "proc seqdesign; design nstages=1 alpha=0.05(lower=0.06); run;", "less than ALPHA=" },
        .{ "proc seqdesign; design nstages=1 frobnicate=1; run;", "invalid option" },
        .{ "proc seqdesign bscale=log; design nstages=1; run;", "MLE, SCORE, STDZ or PVALUE" },
        .{ "proc seqdesign maxinfo=-1; design nstages=1; run;", "positive number" },
        .{ "proc seqdesign pss(cref=-1); design nstages=1; run;", "nonnegative" },
        .{ "proc seqdesign plots=bogus; design nstages=1; run;", "PLOTS= request" },
        .{ "proc seqdesign plots=errspend(hscale=samplesize); design nstages=1; samplesize; run;", "not valid for PLOTS=" },
        .{ "proc seqdesign data=a; design nstages=1; run;", "expecting one of the following" },
        .{ "proc seqdesign; design nstages=1; samplesize model=anova; run;", "unknown SAMPLESIZE MODEL=" },
        .{ "proc seqdesign; design nstages=1; var x; run;", "not valid in PROC SEQDESIGN" },
        .{ "proc seqdesign; thisnameislongerthanthirtytwocharsx: design nstages=1; run;", "longer than 32" },
    };
    for (cases) |c| {
        try expectEqual(@as(u8, 1), try e.rc(c[0]));
        try expect(std.mem.indexOf(u8, e.lastMessage(), c[1]) != null);
    }
}

test "STAT-SEQDESIGN-001 unverified duplicates and the execution boundary are gaps (rc 2)" {
    var e = env();
    defer e.arena.deinit();
    e.init();
    const cases = [_]struct { []const u8, []const u8 }{
        .{ "proc seqdesign maxinfo=1 maxinfo=2; design nstages=1; run;", "repeated PROC SEQDESIGN option" },
        .{ "proc seqdesign plots=boundary(hscale=samplesize); design nstages=1; run;", "without a SAMPLESIZE statement" },
        .{ "proc seqdesign boundaryscale=mle bscale=stdz; design nstages=1; run;", "repeated PROC SEQDESIGN option" },
        .{ "proc seqdesign; design nstages=1 nstages=2; run;", "repeated DESIGN option" },
        .{ "proc seqdesign; design nstages=1 betaoverlap=adjust overlap=noadjust; run;", "repeated DESIGN option" },
        .{ "proc seqdesign; design nstages=2 method=obf method=poc; run;", "more than once" },
        .{ "proc seqdesign; design nstages=2 method=obf method(beta)=poc; run;", "combined with METHOD(boundary)=" },
        .{ "proc seqdesign; design nstages=1 alpha=0.05(lower=0.01 upper=0.04); run;", "both LOWER= and UPPER=" },
        // Every valid step stops at the boundary computation (STAT-SEQDESIGN-002).
        .{ "proc seqdesign altref=-10 plots=boundary(hscale=samplesize); TwoSidedOBrienFleming: design nstages=4 method=obf; samplesize model=twosamplemean(stddev=20); ods output Boundary=b; run;", "STAT-SEQDESIGN-002" },
        .{ "proc seqdesign; design nstages=1; run;", "STAT-SEQDESIGN-002" },
    };
    for (cases) |c| {
        try expectEqual(@as(u8, 2), try e.rc(c[0]));
        try expect(std.mem.indexOf(u8, e.lastMessage(), c[1]) != null);
    }
}

// Recursion kernel checks against independent closed forms. The kernel is
// not wired to any listing: at its converged values the chapter's 4-stage
// O'Brien-Fleming design gives C = 2.0242955 (SAS prints 2.02429), stage 2/3
// boundaries 2.8627861/2.3374551 (SAS 2.86278/2.33745), Max Information
// 102.216209% (SAS 102.2163), N 171.844632 (SAS 171.8447), null ASN
// 101.572655% (SAS 101.5728) and alt E(N) 129.013769 (SAS 129.0137), so SAS's
// own numerical procedure is not established to its printed precision and the
// listing stays a gap (STAT-SEQDESIGN-002).
test "STAT-SEQDESIGN-001 recursion kernel matches closed forms" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const n = sd.grid_per_sd;
    const fns = @import("../functions.zig");
    // K = 1: C = z(0.975); power at drift d = Φ(d - C) + Φ(-d - C).
    const one = [_]f64{1};
    const c1 = try sd.obfConstant(a, &one, 0.05, n);
    try std.testing.expectApproxEqAbs(sd.normQuantile(0.975), c1, 1e-10);
    const p1 = try sd.crossing(a, &one, &.{-c1}, &.{c1}, 3, n);
    const phi = struct {
        fn f(x: f64) f64 {
            return fns.distCdf(.normal, x, &.{}).?;
        }
    }.f;
    try std.testing.expectApproxEqAbs(phi(3 - c1) + phi(-3 - c1), p1.upper[0] + p1.lower[0], 1e-12);
    // K = 2 at information 1/2, 1: corr(Z1, Z2) = √(1/2); the rejection
    // probability is 1 - P(|Z1| < b1, |Z2| < b2) from the bivariate normal CDF.
    const two = [_]f64{ 0.5, 1 };
    const c2 = try sd.obfConstant(a, &two, 0.05, n);
    const b1 = c2 * @sqrt(2.0);
    const r = @sqrt(0.5);
    const inside = fns.bivarNormCdf(b1, c2, r) - fns.bivarNormCdf(-b1, c2, r) - fns.bivarNormCdf(b1, -c2, r) + fns.bivarNormCdf(-b1, -c2, r);
    try std.testing.expectApproxEqAbs(@as(f64, 0.05), 1 - inside, 1e-8);
    // Grid convergence on the 4-stage design: doubling the grid moves every
    // crossing probability by less than 1e-10.
    const info = [_]f64{ 0.25, 0.5, 0.75, 1 };
    const c = try sd.obfConstant(a, &info, 0.05, n);
    var hi: [4]f64 = undefined;
    var lo: [4]f64 = undefined;
    for (0..4) |k| {
        hi[k] = c * @sqrt(1 / info[k]);
        lo[k] = -hi[k];
    }
    const g1 = try sd.crossing(a, &info, &lo, &hi, 3.2, n);
    const g2 = try sd.crossing(a, &info, &lo, &hi, 3.2, 2 * n);
    for (0..4) |k| {
        try std.testing.expectApproxEqAbs(g1.upper[k], g2.upper[k], 1e-10);
        try std.testing.expectApproxEqAbs(g1.lower[k], g2.lower[k], 1e-10);
    }
}
