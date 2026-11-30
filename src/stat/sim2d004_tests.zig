//! STAT-SIM2D-004 permanent tests: SIMULATE FORM= (EXP / SPH / CUB / PEN /
//! SHE / GAU), nested and anisotropic (ANGLE= / RATIO=) models, MDATA=,
//! SINGULAR=, quadratic and QDATA= MEAN, the Covariance Model Information
//! listing, SAS ERROR texts, loud gaps and simulated moments. Expected
//! values: SAS 9.4 hex16. dumps of the same invented data (three points,
//! seed 123, grid x=0 1.5 3 y=0 1.2, one realization per SIMULATE).
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const lex = @import("../lexer.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Value = @import("../value.zig").Value;
const Library = @import("../exec.zig").Library;
const s2 = @import("sim2d.zig");
const A = std.mem.Allocator;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const nan = std.math.nan(f64);

fn num(v: f64) Value {
    return .{ .num = v };
}

fn put(a: A, lib: *Library, name: []const u8, cols: []const []const u8, char_col: ?usize, rows: []const []const Value) !void {
    const ds = try a.create(Dataset);
    ds.* = Dataset.init(a, name);
    for (cols, 0..) |c, k| _ = try ds.addColumn(c, if (char_col != null and char_col.? == k) .char else .num);
    for (rows) |r| try ds.appendRow(r);
    try lib.put(name, ds);
}

const Env = struct {
    arena: std.heap.ArenaAllocator,
    lib: Library = undefined,
    diags: diag.Diagnostics = undefined,
    fn init(self: *Env) !void {
        const a = self.arena.allocator();
        self.lib = Library.init(a);
        self.diags = diag.Diagnostics.init(a);
        try put(a, &self.lib, "pts", &.{ "x", "y", "z" }, null, &.{
            &.{ num(0.3), num(0.4), num(1.2) },
            &.{ num(2.5), num(0.9), num(-0.4) },
            &.{ num(1.1), num(2.2), num(0.7) },
        });
        try put(a, &self.lib, "near", &.{ "x", "y", "z" }, null, &.{
            &.{ num(0), num(0), num(1) },
            &.{ num(0.1), num(0), num(2) },
        });
        try put(a, &self.lib, "md2", &.{ "scale", "range", "form", "nugget", "angle", "ratio", "smooth" }, 2, &.{
            &.{ num(2), num(3), .{ .str = "EXP" }, num(0.1), num(30), num(0.6), num(nan) },
            &.{ num(1), num(5), .{ .str = "SPH" }, num(0.1), num(30), num(0.6), num(nan) },
        });
        try put(a, &self.lib, "md3", &.{ "scale", "range", "form", "smooth" }, 2, &.{
            &.{ num(2), num(3), .{ .str = "MAT" }, num(1.5) },
        });
        try put(a, &self.lib, "q1", &.{ "const", "cx", "cy", "cxx", "cyy", "cxy" }, null, &.{
            &.{ num(1), num(0.5), num(0.2), num(0.01), num(0.02), num(0.03) },
        });
        try put(a, &self.lib, "q2", &.{ "a", "b", "c" }, null, &.{
            &.{ num(1), num(0.5), num(0.2) },
            &.{ num(3), num(9), num(9) },
        });
        try put(a, &self.lib, "q5", &.{ "const", "cx", "cy" }, null, &.{
            &.{ num(1), num(0.5), num(0.2) },
        });
    }
    fn cx(self: *Env) proc.ProcCtx {
        return .{ .arena = self.arena.allocator(), .lib = &self.lib, .diags = &self.diags };
    }
    fn toks(self: *Env, source: []const u8) ![]const lex.Token {
        return lex.tokenize(self.arena.allocator(), source, &self.diags);
    }
    fn run(self: *Env, source: []const u8) ![]const u8 {
        var out: std.ArrayList(u8) = .empty;
        try s2.run(self.cx(), &out, try self.toks(source));
        return out.items;
    }
    fn lastErr(self: *Env) []const u8 {
        var i = self.diags.list.items.len;
        while (i > 0) {
            i -= 1;
            if (self.diags.list.items[i].severity == .err) return self.diags.list.items[i].message;
        }
        return "";
    }
};

fn has(hay: []const u8, needle: []const u8) bool {
    return std.mem.indexOf(u8, hay, needle) != null;
}

/// Tolerance: SAS and opensas factor the same well-conditioned 9x9 system
/// (kappa(C) < 1e3 here) in possibly different operation orders; a backward
/// stable Cholesky gives a forward error ~ n*u*kappa ~ 2e-12 * |value|
/// scale; observed differences are <= 1.2e-14. Values are O(1) (sill 2-3),
/// so an absolute 1e-12 * max(1, |want|) bound is used.
fn close(want: f64, got: f64) bool {
    return @abs(want - got) <= 1e-12 * @max(1.0, @abs(want));
}

const grid = " grid x=0 1.5 3 y=0 1.2;";
const sims =
    \\ e1: sim var=z numreal=1 seed=123 scale=2 range=3 form=exp;
    \\ s1: sim var=z numreal=1 seed=123 scale=2 range=3 form=sph;
    \\ c1: sim var=z numreal=1 seed=123 scale=2 range=3 form=cub;
    \\ p1: sim var=z numreal=1 seed=123 scale=2 range=3 form=pen;
    \\ h1: sim var=z numreal=1 seed=123 scale=2 range=3 form=she;
    \\ n1: sim var=z numreal=1 seed=123 scale=(2,1) range=(3,5) form=(exp,sph) nugget=0.1 angle=30 ratio=(0.6,0.6);
    \\ n2: sim var=z numreal=1 seed=123 mdata=md2;
    \\ a1: sim var=z numreal=1 seed=123 scale=2 range=3 form=gau angle=30 ratio=0.5;
    \\ a2: sim var=z numreal=1 seed=123 scale=(2,1) range=(3,5) form=(gau,exp) angle=(30,100) ratio=(0.5,0.8);
    \\ q1: sim var=z numreal=1 seed=123 scale=2 range=3 form=gau;
    \\ mean 1 + 0.5*x + 0.2*y + 0.01*x*x + 0.02*y*y + 0.03*x*y;
    \\ q2: sim var=z numreal=1 seed=123 scale=2 range=3 form=gau;
    \\ mean qdata=q1;
    \\ q3: sim var=z numreal=1 seed=123 scale=2 range=3 form=gau;
    \\ mean qdata=q2 const=a cy=b;
    \\ q4: sim var=z numreal=1 seed=123 scale=2 range=3 form=gau;
    \\ mean 2 - 0.5*y + 0.3*y*x;
    \\ g1: sim var=z numreal=1 seed=123 scale=2 range=3 form=gau singular=1e-4;
    \\ u1: sim numreal=1 seed=123 scale=2 range=3 form=she nugget=0.2;
    \\ gg: sim var=z numreal=1 seed=123 scale=(2,1) range=(3,5) form=(gau,gau);
    \\ sc: sim var=z numreal=1 seed=123 scale=(2,1) range=(3,5) form=(sph,cub);
    \\ se: sim var=z numreal=1 seed=123 scale=(2,1) range=(3,5) form=(she,exp) nugget=12.5;
    \\ q6: sim var=z numreal=1 seed=123 scale=2 range=3 form=gau;
    \\ mean qdata=q5 const=cy;
    \\ gp: sim var=z numreal=1 seed=123 scale=2 range=3 form=gau;
;

const sas_want = [_]struct { []const u8, [6]u64 }{
    .{ "e1", .{ 0x3FE8082F3EA07F96, 0x4001CE34D43A1025, 0x3FE1C178E85631F9, 0x3FBEA1E33BAA1218, 0x3FE34D5FCBD409BF, 0xBFE5C92F5CF61B0A } },
    .{ "s1", .{ 0x3FE2A6E48845F629, 0x400450D07920D261, 0x3FDC0028B14963A6, 0x3FA05E93E7E4DCA8, 0x3FEA166AF2B36545, 0xBFED15B509833B77 } },
    .{ "c1", .{ 0x3FE7C7928377BAB0, 0x40047A61DE4AFC4C, 0x3FC36CBC95A9E1BC, 0xBFC2F890FDE68D70, 0x3FED9DDBA74DB832, 0xBFE966925E6B2086 } },
    .{ "p1", .{ 0x3FDEDA71EB5FA3B3, 0x400495C557DE51B1, 0x3FDB5032857E2BA2, 0xBFBE2DA5B6923080, 0x3FEDC82FD611DF42, 0xBFECC6E1F0CFB134 } },
    .{ "h1", .{ 0x3FF19D2CC5763617, 0x4000086475C3C7B8, 0xBFC4A93C7CD599E6, 0x3FCF80A9D1207B1D, 0xBFB44153732D40E8, 0xBFE1E58DBACFC819 } },
    .{ "n1", .{ 0x3FE4A839CA88ABC0, 0x40058D8FE8E2024F, 0x3FD839766409A800, 0xBFC654DB86D6D220, 0x3FF03D1781A36FDC, 0xBFE8A8DADADD9A76 } },
    .{ "n2", .{ 0x3FE4A839CA88ABC0, 0x40058D8FE8E2024F, 0x3FD839766409A800, 0xBFC654DB86D6D220, 0x3FF03D1781A36FDC, 0xBFE8A8DADADD9A76 } },
    .{ "a1", .{ 0x3FF1F7AE4225EDB0, 0x40008F67A4C6013E, 0x3F607A14F2EE18C0, 0xBFBE2E7BFD0D50B0, 0x3FE5B8EF04664796, 0xBFDFC1EC8E0BFDAC } },
    .{ "a2", .{ 0x3FEF569A8E98A78D, 0x4002EE73DD7B637A, 0x3FA8A8CB001D6B34, 0xBFCFC083A31C8FDA, 0x3FED8BE2485ABB16, 0xBFE2FB63F7C9CBE9 } },
    .{ "q1", .{ 0x3FF55826BC0E6B40, 0x3FFD9350255EF4C5, 0xBF95EEB3ED01E150, 0xBFB7CDDAE238E0C8, 0x3FDB8AE51BE8E000, 0xBFC634E822A8B22C } },
    .{ "q2", .{ 0x3FF55826BC0E6B40, 0x3FFD9350255EF4C5, 0xBF95EEB3ED01E150, 0xBFB7CDDAE238E0C8, 0x3FDB8AE51BE8E000, 0xBFC634E822A8B22C } },
    .{ "q3", .{ 0x3FF4AA345DF6535D, 0x3FFF96D784A6156E, 0xBFB5FC7DAEF3E274, 0xBF91ED3B80082A60, 0x3FB297C1854D0270, 0xBFD647268E494396 } },
    .{ "q4", .{ 0x3FF8AD5F9A937570, 0x3FFACAC64E693160, 0xBFBD9753BD7C20A4, 0xBFA287CFE534BC10, 0xBF8B5AA98FBF3300, 0xBFC35B1BB34659EC } },
    .{ "g1", .{ 0x3FF2CF211C41EBE0, 0x3FFE0DBB2E75F9EC, 0x3FA5803E6B5EFF88, 0x3FCA81DE0D3CB2F2, 0xBFAE5FD93E75C7D0, 0xBFE349CCFA1470C6 } },
    .{ "u1", .{ 0xBFDF00AA319A68E3, 0x3FF53B269CE4DB10, 0x3FB0ED8BE6CC01BE, 0x3FDCDCD78783C3AE, 0x3FE9543A308BA2BA, 0xBFC04AAE9E970484 } },
    .{ "gg", .{ 0x3FF315D814226D4E, 0x3FFEB85D29A30E5F, 0x3F9AD19B7B250CD0, 0x3FC7B4B48FBE0B64, 0xBF9E92ED8D2F7080, 0xBFE33DE5BB63292A } },
    .{ "sc", .{ 0x3FE48E66E0EC56C8, 0x40067F23BF3A98BC, 0x3FDB3EAA80A0CD8C, 0x3F9F875177AF6970, 0x3FEDC94AC618CB9C, 0xBFEF80BCC57BAABA } },
    .{ "se", .{ 0xBFF090F71B6B3084, 0x401802685A178C54, 0x3FF59A017FB0535D, 0xBFF6F1450A3091D8, 0x4007C28A67BB3FBE, 0xC001B83D5D006C4D } },
    .{ "q6", .{ 0x3FF32F1227B76DA8, 0x3FFE2346C3B70DCB, 0x3FA441A6F348E868, 0x3FC71A76774FCE18, 0xBF904FC0B4084180, 0xBFE2888B7E4C947B } },
    .{ "gp", .{ 0x3FF2CF211C41EBE0, 0x3FFE0DBB2E75F9EC, 0x3FA5803E6B5EFF88, 0x3FCA81DE0D3CB2F2, 0xBFAE5FD93E75C7D0, 0xBFE349CCFA1470C6 } },
};

test "STAT-SIM2D-004 forms, nested, anisotropic, MDATA=, SINGULAR=, quadratic and QDATA= MEAN against SAS" {
    var e: Env = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer e.arena.deinit();
    try e.init();
    const out = try e.run("proc sim2d data=pts outsim=o; coordinates xc=x yc=y;" ++ grid ++ sims ++ " run;");
    const o = e.lib.find("o").?;
    try expectEqual(@as(usize, 6 * sas_want.len), o.rows.items.len);
    const lc = o.indexOf("LABEL").?;
    const sv = o.indexOf("SVALUE").?;
    for (sas_want, 0..) |w, k| for (w[1], 0..) |h, r| {
        const row = o.rows.items[k * 6 + r];
        try expect(std.mem.eql(u8, row[lc].str, w[0]));
        try expect(close(@bitCast(h), row[sv].num));
    };
    // Listing pieces, byte-exact from the SAS 9.4 listings.
    try expect(has(out, "Covariance Model Information for e1\n\nType               Exponential\nSill                         2\nRange                        3\nEffective Range              9\nNugget Effect                0\n"));
    try expect(has(out, "Covariance Model Information for s1\n\nType             Spherical\nSill                     2\nRange                    3\nNugget Effect            0\n"));
    try expect(has(out, "Covariance Model Information for h1\n\nType             Sine Hole Effect\nSill                            2\nRange                           3\nNugget Effect                   0\n"));
    try expect(has(out, "Type             Pentaspherical\n"));
    try expect(has(out, "Type                 Cubic\n"));
    try expect(has(out,
        \\        Covariance Model Information for n1
        \\
        \\Nested Structure 1 Type                  Exponential
        \\Nested Structure 1 Sill                            2
        \\Nested Structure 1 Range                           3
        \\Nested Structure 1 Effective Range                 9
        \\Nested Structure 2 Type                  Spherical  
        \\Nested Structure 2 Sill                            1
        \\Nested Structure 2 Range                           5
        \\Nugget Effect                                    0.1
        \\
    ));
    try expect(has(out,
        \\       Covariance Model Information for gg
        \\
        \\Nested Structure 1 Type                   Gaussian
        \\Nested Structure 1 Sill                          2
        \\Nested Structure 1 Range                         3
        \\Nested Structure 1 Effective Range       5.1961524
        \\Nested Structure 2 Type                   Gaussian
        \\Nested Structure 2 Sill                          1
        \\Nested Structure 2 Range                         5
        \\Nested Structure 2 Effective Range        8.660254
        \\Nugget Effect                                    0
        \\
    ));
    try expect(has(out,
        \\  Covariance Model Information for sc
        \\
        \\Nested Structure 1 Type        Spherical
        \\Nested Structure 1 Sill                2
        \\Nested Structure 1 Range               3
        \\Nested Structure 2 Type        Cubic    
        \\Nested Structure 2 Sill                1
        \\Nested Structure 2 Range               5
        \\Nugget Effect                          0
        \\
    ));
    try expect(has(out,
        \\           Covariance Model Information for se
        \\
        \\Nested Structure 1 Type                  Sine Hole Effect
        \\Nested Structure 1 Sill                                 2
        \\Nested Structure 1 Range                                3
        \\Nested Structure 2 Type                  Exponential     
        \\Nested Structure 2 Sill                                 1
        \\Nested Structure 2 Range                                5
        \\Nested Structure 2 Effective Range                     15
        \\Nugget Effect                                        12.5
        \\
    ));
    // SAS 9.4: ANGLE= / RATIO= are not listed (a1 lists the isotropic rows).
    try expect(has(out, "Covariance Model Information for a1\n\nType                Gaussian\nSill                       2\nRange                      3\nEffective Range    5.1961524\nNugget Effect              0\n"));
    // SAS 9.4 NOTE for QDATA= without names (q2).
    var noted = false;
    for (e.diags.list.items) |m| noted = noted or has(m.message, "the a QDATA= specification was given, but no variables names were given");
    try expect(noted);
}

test "STAT-SIM2D-004 SAS ERROR texts for invalid model specifications" {
    const pre = "proc sim2d data=pts; coordinates xc=x yc=y; grid x=0 1 y=0;";
    const cases = [_]struct { []const u8, []const u8 }{
        .{ " sim var=z numreal=1 seed=5 scale=1 range=2 form=exp ratio=0.5; run;", "If ANGLE= or RATIO= is given, they both must be given. For SIMULATE statement SIM1, only one is given." },
        .{ " sim var=z numreal=1 seed=5 scale=(1,2) range=(2,3,4) form=(exp,gau); run;", "For the SIMULATE statement SIM1, the nesting level for SCALE is 2, for RANGE= is 3 and for FORM is 2. The nesting levels must be equal." },
        .{ " sim var=z numreal=1 seed=5 scale=1 range=2 form=mat; run;", "For SIMULATE statement SIM1, you have specified no SMOOTH parameters for the Matern structures in the FORM option." },
        .{ " sim var=z numreal=1 seed=5 scale=(1,2) range=(2,3) form=(exp,gau) angle=(10,20) ratio=0.5; run;", "For SIMULATE statement SIM1, the number of nested RATIO values do not agree with the number of nested RANGE, SCALE and FORM value." },
        .{ " sim var=z numreal=1 seed=5 scale=1 range=2 form=gau angle=10 ratio=0; run;", "For one or more SIMULATE statements, a zero or negative RATIO= value was specified. RATIO values must be strictly positive." },
        .{ " sim var=z numreal=1 seed=5 scale=1 range=2 form=gau mdata=md3; run;", "For SIMULATE statement SIM1, an MDATA= specification and an explicit covariance model parameter(s) (was)  were given. Only one type of specification is allowed." },
        .{ " sim var=z numreal=1 seed=5 scale=1 range=2 form=mat smooth=0; run;", "For SIMULATE statement SIM1, you specified a missing or nonpositive value for the SMOOTH variable of a Matern form. The smoothness parameter must be positive." },
        .{ " sim var=z numreal=1 seed=5 scale=1 range=2 form=gau; mean 1 + East; run;", "Syntax error, expecting one of the following: a numeric constant, a datetime constant, +, -, X, Y." },
    };
    inline for (cases) |c| {
        var e: Env = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
        defer e.arena.deinit();
        try e.init();
        diag.resetGap();
        try std.testing.expectError(error.ParseError, e.run(pre ++ c[0]));
        try expect(has(e.lastErr(), c[1]));
        try expect(!diag.gapHit());
    }
}

test "STAT-SIM2D-004 unverified or unimplemented SIMULATE / MEAN features are loud gaps" {
    const pre = "proc sim2d data=pts; coordinates xc=x yc=y; grid x=0 1 y=0;";
    const cases = [_][]const u8{
        // Matern: SAS 9.4 ran md3 on two points but segfaulted on six; no K_nu here.
        pre ++ " sim var=z numreal=1 seed=5 mdata=md3; run;",
        pre ++ " sim var=z numreal=1 seed=5 scale=1 range=2 form=mat smooth=1.5; run;",
        // SAS 9.4 runs RATIO=1.5 and MEAN 1 + x silently; values unverified.
        pre ++ " sim var=z numreal=1 seed=5 scale=1 range=2 form=gau angle=10 ratio=1.5; run;",
        pre ++ " sim var=z numreal=1 seed=5 scale=1 range=2 form=gau; mean 1 + x; run;",
        pre ++ " sim var=z numreal=1 seed=5 scale=(1,2) range=(2,3) form=(exp,gau) angle=(1,2,3) ratio=(0.5,0.5); run;",
        pre ++ " sim var=z numreal=1 seed=5 storeselect(model=exp); run;",
        pre ++ " sim var=z numreal=1 seed=5 scale=1 scale=2 range=2 form=gau; run;",
        pre ++ " sim var=z numreal=1 seed=5 scale=1 range=2 form=gau; mean 1 + 2*x + 3*x; run;",
    };
    for (cases) |src| {
        var e: Env = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
        defer e.arena.deinit();
        try e.init();
        diag.resetGap();
        const r = e.run(src);
        try expect(std.meta.isError(r));
        try expect(diag.gapHit());
    }
    // STAT-SIM2D-005: SINGULAR= above every Data-Data pivot (0.0022 here,
    // two points) is SAS's singular (Data-Data) ERROR (SAS-verified edge
    // rule pivot < SINGULAR= x SCALE), a user error, not a gap.
    var e: Env = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer e.arena.deinit();
    try e.init();
    diag.resetGap();
    const r = e.run("proc sim2d data=near; coordinates xc=x yc=y; grid x=0 1 y=0; sim var=z numreal=1 seed=5 scale=2 range=3 form=gau singular=0.5; run;");
    try std.testing.expectError(error.ExecError, r);
    try expect(!diag.gapHit());
}

test "STAT-SIM2D-004 simulated moments of a nested anisotropic model with a quadratic mean" {
    var e: Env = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer e.arena.deinit();
    try e.init();
    const n = 4000;
    _ = try e.run("proc sim2d outsim=m noprint; grid x=0 1 y=0 0.5; sim numreal=4000 seed=77 scale=(1.5,1) range=(2,3) form=(exp,sph) angle=40 ratio=(0.5,0.5) nugget=0.25; mean 1 + 2*x - 1*y + 0.5*x*y; run;");
    const o = e.lib.find("m").?;
    try expectEqual(@as(usize, 4 * n), o.rows.items.len);
    const sv = o.indexOf("SVALUE").?;
    // Hand formulas (ch.74): grid order (0,0),(0,0.5),(1,0),(1,0.5); mean
    // 1 + 2x - y + 0.5xy; variance = 1.5 + 1 + 0.25 at every point; the
    // covariance of (0,0) and (1,0) uses the anisotropic distance with
    // theta = 40 deg: major = sin(theta), minor = cos(theta)/0.5.
    const th = 40.0 * std.math.pi / 180.0;
    const h = std.math.hypot(@sin(th), @cos(th) / 0.5);
    const c13 = 1.5 * @exp(-h / 2.0) + 1.0 * (1 - 1.5 * (h / 3.0) + 0.5 * std.math.pow(f64, h / 3.0, 3));
    const mus = [4]f64{ 1, 0.5, 3, 2.75 };
    const v0 = 2.75;
    var s = [4]f64{ 0, 0, 0, 0 };
    var ss = [4]f64{ 0, 0, 0, 0 };
    var s13: f64 = 0;
    for (0..n) |r| {
        var v: [4]f64 = undefined;
        for (0..4) |k| v[k] = o.rows.items[r * 4 + k][sv].num;
        for (0..4) |k| {
            s[k] += v[k];
            ss[k] += (v[k] - mus[k]) * (v[k] - mus[k]);
        }
        s13 += (v[0] - mus[0]) * (v[2] - mus[2]);
    }
    const nf: f64 = @floatFromInt(n);
    for (0..4) |k| {
        // mean: SE = sqrt(v0/n); variance: SE = v0*sqrt(2/n) (Gaussian).
        try expect(@abs(s[k] / nf - mus[k]) < 4.5 * @sqrt(v0 / nf));
        try expect(@abs(ss[k] / nf - v0) < 4.5 * v0 * @sqrt(2.0 / nf));
    }
    // covariance: SE = sqrt((v0^2 + c^2)/n).
    try expect(@abs(s13 / nf - c13) < 4.5 * @sqrt((v0 * v0 + c13 * c13) / nf));
    // Fixed-seed reproducibility.
    _ = try e.run("proc sim2d outsim=m2 noprint; grid x=0 1 y=0 0.5; sim numreal=3 seed=77 scale=(1.5,1) range=(2,3) form=(exp,sph) angle=40 ratio=(0.5,0.5) nugget=0.25; mean 1 + 2*x - 1*y + 0.5*x*y; run;");
    const o2 = e.lib.find("m2").?;
    for (o2.rows.items, 0..) |row, k| try expectEqual(o.rows.items[k][sv].num, row[sv].num);
}
