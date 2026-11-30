//! STAT-COMMON-019: shared multivariate input contracts (S154 ch.10-12,
//! PDF pp. 199-252; Appendix A pp. 10880-10894; DISTANCE Tables 43.2-43.7
//! and "Proximity Measures", pp. 2737-2739 / 2749-2752).
//!
//! Two contracts that the multivariate procedures (FACTOR, PRINCOMP,
//! CANCORR, VARCLUS, CLUSTER, DISTANCE, ...) consume; each procedure still
//! owns its own algorithm, listing and which inputs it accepts:
//!
//!  1. `readMoments`: one population of a TYPE=CORR / COV / CSSCP / SSCP /
//!     UCORR / UCOV data set -> N, means, standard deviations, the
//!     covariance matrix (when it is determined) and the correlation matrix,
//!     by the Appendix A Definitional Formulas (p. 10894). Anything
//!     incomplete, missing, duplicated or inconsistent is `error.Typed`: the
//!     caller turns it into a loud gap, never a guess. Grouped (CLASS/BY)
//!     sets are the caller's slicing; the discriminant within-class reader is
//!     candisc.typedResultRows, the REG expansion is reg_typed.zig.
//!  2. `proximityType` / `similarity`: the TYPE=SIMILAR vs TYPE=DISTANCE
//!     class of every PROC DISTANCE method (Tables 43.2-43.7) and the
//!     interval/ratio similarity-family kernels (s7-s11, s16-s21). A
//!     similarity is never treated as a distance: CLUSTER needs a
//!     dissimilarity (p. 2737, "For use in PROC CLUSTER, distance or
//!     dissimilarity measures ... should be chosen").
//! ponytail: no procedure is wired to these yet (FACTOR-001, PRINCOMP-001,
//! CANCORR-001, VARCLUS-001 keep their TYPE= gaps; DISTANCE-003 keeps its
//! similarity METHOD= gaps until it renders them); the contract is tested
//! here against hand mathematics.
const std = @import("std");
const Dataset = @import("../dataset.zig").Dataset;
const Value = @import("../value.zig").Value;
const eq = std.ascii.eqlIgnoreCase;

pub const Kind = enum { corr, cov, csscp, sscp, ucorr, ucov };

pub fn kindOf(ty: []const u8) ?Kind {
    inline for (@typeInfo(Kind).@"enum".fields) |f| if (eq(ty, f.name)) return @enumFromInt(f.value);
    return null;
}

/// The `_TYPE_` value of the matrix rows of each kind.
fn matrixTag(k: Kind) []const u8 {
    return switch (k) {
        .corr => "CORR",
        .cov => "COV",
        .csscp => "CSSCP",
        .sscp => "SSCP",
        .ucorr => "UCORR",
        .ucov => "UCOV",
    };
}

pub const Error = error{ OutOfMemory, Typed };

pub const Moments = struct {
    kind: Kind,
    p: usize,
    /// The N row (every variable equal); null when the set has none.
    n: ?f64,
    /// MEAN row (SSCP: Intercept sums / N); null when absent.
    mean: ?[]f64,
    /// STD (CORR/COV/CSSCP/SSCP) or USTD (UCORR/UCOV) per variable; null
    /// when neither the matrix nor a STD row determines it.
    std: ?[]f64,
    /// false for UCORR/UCOV: the moments are uncorrected for the mean.
    corrected: bool,
    /// p*p row-major covariance (VARDEF=DF; UCOV: X'X/n); null when a
    /// CORR/UCORR set has no STD/USTD row, or CSSCP has no N.
    cov: ?[]f64,
    /// p*p row-major correlation (UCORR/UCOV: uncorrected correlation).
    corr: []f64,
};

fn text(v: Value) []const u8 {
    return switch (v) {
        .str => |s| std.mem.trim(u8, s, " "),
        .num => "",
    };
}

fn num(v: Value) Error!f64 {
    return switch (v) {
        .num => |x| if (std.math.isNan(x)) error.Typed else x,
        .str => error.Typed,
    };
}

fn rowOf(a: std.mem.Allocator, row: []const Value, vars: []const usize) Error![]f64 {
    const out = try a.alloc(f64, vars.len);
    for (vars, 0..) |c, k| out[k] = try num(row[c]);
    return out;
}

/// Reads one population of a typed data set: `vars` are the column indexes
/// of the analysis variables (their `_NAME_` rows form the matrix), `rows`
/// the rows of that population (a BY group or the whole set).
pub fn readMoments(a: std.mem.Allocator, ds: *const Dataset, kind: Kind, vars: []const usize, rows: []const []const Value) Error!Moments {
    const p = vars.len;
    if (p == 0) return error.Typed;
    const ti = ds.indexOf("_TYPE_") orelse return error.Typed;
    const ni = ds.indexOf("_NAME_") orelse return error.Typed;
    const tag = matrixTag(kind);
    const std_tag: []const u8 = if (kind == .ucorr or kind == .ucov) "USTD" else "STD";
    const m = try a.alloc(f64, p * p);
    const seen = try a.alloc(bool, p);
    @memset(seen, false);
    var n: ?f64 = null;
    var mean: ?[]f64 = null;
    var sd: ?[]f64 = null;
    var icpt_n: ?f64 = null;
    var sums: ?[]f64 = null;
    for (rows) |row| {
        const ty = text(row[ti]);
        if (eq(ty, "N")) {
            if (n != null) return error.Typed;
            const r = try rowOf(a, row, vars);
            for (r) |x| if (x != r[0]) return error.Typed; // unequal N: caller's policy
            if (!(r[0] >= 1)) return error.Typed;
            n = r[0];
        } else if (eq(ty, "MEAN")) {
            if (mean != null) return error.Typed;
            mean = try rowOf(a, row, vars);
        } else if (eq(ty, std_tag)) {
            if (sd != null) return error.Typed;
            sd = try rowOf(a, row, vars);
        } else if (eq(ty, tag)) {
            const nm = text(row[ni]);
            if (kind == .sscp and eq(nm, "Intercept")) {
                if (sums != null) return error.Typed;
                const ic = ds.indexOf("Intercept") orelse return error.Typed;
                icpt_n = try num(row[ic]);
                sums = try rowOf(a, row, vars);
                continue;
            }
            const j = for (vars, 0..) |c, k| {
                if (eq(ds.columns.items[c].name, nm)) break k;
            } else continue; // a row of a variable outside the analysis
            if (seen[j]) return error.Typed;
            seen[j] = true;
            const r = try rowOf(a, row, vars);
            @memcpy(m[j * p .. (j + 1) * p], r);
        }
        // Other _TYPE_ rows (NOTE, PARTIAL statistics, ...) are not moments.
    }
    for (seen) |s| if (!s) return error.Typed;
    // Symmetry (stored matrices are symmetric up to print rounding).
    for (0..p) |i| for (0..i) |j| {
        const x = m[i * p + j];
        const y = m[j * p + i];
        if (@abs(x - y) > 1e-9 * @max(1.0, @max(@abs(x), @abs(y)))) return error.Typed;
    };
    var cov: ?[]f64 = null;
    var corr = try a.alloc(f64, p * p);
    switch (kind) {
        .corr, .ucorr => {
            for (0..p) |i| {
                if (@abs(m[i * p + i] - 1) > 1e-9) return error.Typed;
                for (0..p) |j| if (@abs(m[i * p + j]) > 1 + 1e-9) return error.Typed;
            }
            @memcpy(corr, m);
            if (sd) |s| {
                for (s) |x| if (!(x > 0)) return error.Typed;
                const c = try a.alloc(f64, p * p);
                for (0..p) |i| for (0..p) |j| {
                    c[i * p + j] = m[i * p + j] * s[i] * s[j];
                };
                cov = c;
            }
        },
        .cov, .ucov => cov = m,
        .csscp => if (n) |nn| {
            if (!(nn > 1)) return error.Typed;
            const c = try a.alloc(f64, p * p);
            for (m, c) |x, *y| y.* = x / (nn - 1);
            cov = c;
        },
        .sscp => {
            const w = icpt_n orelse return error.Typed;
            const s = sums.?;
            if (n) |nn| if (nn != w) return error.Typed;
            if (!(w > 1)) return error.Typed;
            n = w;
            const mu = try a.alloc(f64, p);
            for (s, mu) |x, *y| y.* = x / w;
            mean = mu;
            const c = try a.alloc(f64, p * p);
            for (0..p) |i| for (0..p) |j| {
                c[i * p + j] = (m[i * p + j] - s[i] * s[j] / w) / (w - 1);
            };
            cov = c;
        },
    }
    if (kind != .corr and kind != .ucorr) {
        // Correlation from the (co)variance / crossproduct matrix itself.
        const base = cov orelse m; // CSSCP without N: the scale cancels
        for (0..p) |i| if (!(base[i * p + i] > 0)) return error.Typed;
        for (0..p) |i| for (0..p) |j| {
            corr[i * p + j] = if (i == j) 1 else base[i * p + j] / @sqrt(base[i * p + i] * base[j * p + j]);
        };
        if (cov) |c| {
            const s = try a.alloc(f64, p);
            for (0..p) |i| s[i] = @sqrt(c[i * p + i]);
            sd = s;
        }
    }
    return .{ .kind = kind, .p = p, .n = n, .mean = mean, .std = sd, .corrected = kind != .ucorr and kind != .ucov, .cov = cov, .corr = corr };
}

// ── Proximity measures (PROC DISTANCE Tables 43.2-43.7) ───────────────────

pub const ProximityType = enum { similar, distance };

/// TYPE= of the output matrix of a PROC DISTANCE METHOD= (Tables 43.2-43.7);
/// `L` and `POWER` are the L(p) / POWER(p,r) keywords. null = not a method.
pub fn proximityType(method: []const u8) ?ProximityType {
    const similar = [_][]const u8{ "gower", "cov", "corr", "sqcorr", "simratio", "cosine", "dot", "overlap", "match", "hamann", "rt", "ss1", "ss3", "dice", "rr", "k1", "jaccard" };
    const distance = [_][]const u8{ "dgower", "euclid", "sqeuclid", "size", "shape", "dcorr", "dsqcorr", "l", "cityblock", "chebychev", "power", "disratio", "nonmetric", "canberra", "doverlap", "chisq", "chi", "phisq", "phi", "hamming", "dmatch", "dsqmatch", "blwnm", "djaccard" };
    for (similar) |s| if (eq(method, s)) return .similar;
    for (distance) |s| if (eq(method, s)) return .distance;
    return null;
}

pub const Similarity = enum { cov, corr, dcorr, sqcorr, dsqcorr, simratio, disratio, nonmetric, canberra, cosine, dot };

pub const VarDef = enum { n, df, weight, wdf };

/// Proximity of two observations x, y over v variables with weights w
/// (null = all 1), none missing (the caller applies the missing-value
/// rules). Formulas s7-s11 and s16-s21 (pp. 2750-2752). null: undefined
/// (a zero denominator), which the caller must report, not print as 0.
pub fn similarity(kind: Similarity, x: []const f64, y: []const f64, w: ?[]const f64, vardef: VarDef) ?f64 {
    std.debug.assert(x.len == y.len);
    var sw: f64 = 0;
    var sx: f64 = 0;
    var sy: f64 = 0;
    for (x, y, 0..) |xj, yj, j| {
        const wj = if (w) |ws| ws[j] else 1;
        sw += wj;
        sx += wj * xj;
        sy += wj * yj;
    }
    if (!(sw > 0)) return null;
    const mx = sx / sw;
    const my = sy / sw;
    var cxy: f64 = 0;
    var cxx: f64 = 0;
    var cyy: f64 = 0;
    var dot: f64 = 0;
    var xx: f64 = 0;
    var yy: f64 = 0;
    var dsq: f64 = 0;
    var dabs: f64 = 0;
    var ssum: f64 = 0;
    var canb: f64 = 0;
    for (x, y, 0..) |xj, yj, j| {
        const wj = if (w) |ws| ws[j] else 1;
        cxy += wj * (xj - mx) * (yj - my);
        cxx += wj * (xj - mx) * (xj - mx);
        cyy += wj * (yj - my) * (yj - my);
        dot += wj * xj * yj;
        xx += wj * xj * xj;
        yy += wj * yj * yj;
        dsq += wj * (xj - yj) * (xj - yj);
        dabs += wj * @abs(xj - yj);
        ssum += wj * (xj + yj);
        if (xj + yj == 0) {
            if (xj != yj) return null;
        } else canb += wj * @abs(xj - yj) / (xj + yj);
    }
    const v: f64 = @floatFromInt(x.len);
    return switch (kind) {
        .cov => blk: {
            const div = switch (vardef) {
                .n => v,
                .df => v - 1,
                .weight => sw,
                .wdf => sw - 1,
            };
            break :blk if (div > 0) cxy / div else null;
        },
        .corr, .dcorr, .sqcorr, .dsqcorr => blk: {
            if (!(cxx > 0 and cyy > 0)) break :blk null;
            const r = cxy / @sqrt(cxx * cyy);
            const r2 = cxy * cxy / (cxx * cyy);
            break :blk switch (kind) {
                .corr => r,
                .dcorr => @sqrt(@max(0, 1 - r)),
                .sqcorr => r2,
                else => 1 - r2,
            };
        },
        .simratio, .disratio => blk: {
            const den = dot + dsq;
            if (!(den > 0)) break :blk null;
            break :blk if (kind == .simratio) dot / den else 1 - dot / den;
        },
        .nonmetric => if (ssum != 0) dabs / ssum else null,
        .canberra => canb,
        .cosine => if (xx > 0 and yy > 0) dot / @sqrt(xx * yy) else null,
        .dot => dot / sw,
    };
}

// ── Tests (hand mathematics; data invented, D-011) ────────────────────────

const testing = std.testing;

const TestSet = struct {
    arena: std.heap.ArenaAllocator,
    ds: Dataset = undefined,
    fn init(self: *TestSet, cols: []const []const u8, rows: []const []const Value) !void {
        const a = self.arena.allocator();
        self.ds = Dataset.init(a, "m");
        _ = try self.ds.addColumn("_TYPE_", .char);
        _ = try self.ds.addColumn("_NAME_", .char);
        for (cols) |c| _ = try self.ds.addColumn(c, .num);
        for (rows) |r| try self.ds.appendRow(r);
    }
};

fn tS(x: []const u8) Value {
    return .{ .str = x };
}
fn tF(x: f64) Value {
    return .{ .num = x };
}
const nan = std.math.nan(f64);

// Raw data (invented): x = 1,2,3,4 ; y = 2,1,4,3. n = 4, means 2.5, 2.5,
// CSSCP [[5,3],[3,5]], COV [[5/3,1],[1,5/3]], r = 3/5, STD sqrt(5/3).
// SSCP: sum x = sum y = 10, sum x^2 = sum y^2 = 30, sum xy = 28.
const cov_rows = [_][]const Value{
    &.{ tS("MEAN"), tS(""), tF(2.5), tF(2.5) },
    &.{ tS("N"), tS(""), tF(4), tF(4) },
    &.{ tS("COV"), tS("x"), tF(5.0 / 3.0), tF(1) },
    &.{ tS("COV"), tS("y"), tF(1), tF(5.0 / 3.0) },
};

fn expectMoments(mo: Moments) !void {
    try testing.expectEqual(@as(?f64, 4), mo.n);
    try testing.expectApproxEqAbs(@as(f64, 2.5), mo.mean.?[0], 1e-12);
    try testing.expectApproxEqAbs(@as(f64, 2.5), mo.mean.?[1], 1e-12);
    try testing.expectApproxEqAbs(@as(f64, 5.0 / 3.0), mo.cov.?[0], 1e-12);
    try testing.expectApproxEqAbs(@as(f64, 1), mo.cov.?[1], 1e-12);
    try testing.expectApproxEqAbs(@as(f64, 1), mo.cov.?[2], 1e-12);
    try testing.expectApproxEqAbs(@as(f64, 0.6), mo.corr[1], 1e-12);
    try testing.expectApproxEqAbs(@as(f64, 0.6), mo.corr[2], 1e-12);
    try testing.expectEqual(@as(f64, 1), mo.corr[0]);
    try testing.expectApproxEqAbs(@sqrt(5.0 / 3.0), mo.std.?[1], 1e-12);
}

test "STAT-COMMON-019 typed input: COV, CORR+STD, CSSCP and SSCP of one sample give the same moments" {
    const a = testing.allocator;
    var t: TestSet = .{ .arena = std.heap.ArenaAllocator.init(a) };
    defer t.arena.deinit();
    const vars = [_]usize{ 2, 3 };
    try t.init(&.{ "x", "y" }, &cov_rows);
    const al = t.arena.allocator();
    const cov_mo = try readMoments(al, &t.ds, .cov, &vars, t.ds.rows.items);
    try expectMoments(cov_mo);
    try testing.expect(cov_mo.corrected);

    var t2: TestSet = .{ .arena = std.heap.ArenaAllocator.init(a) };
    defer t2.arena.deinit();
    const sd = @sqrt(5.0 / 3.0);
    try t2.init(&.{ "x", "y" }, &.{
        &.{ tS("MEAN"), tS(""), tF(2.5), tF(2.5) },
        &.{ tS("STD"), tS(""), tF(sd), tF(sd) },
        &.{ tS("N"), tS(""), tF(4), tF(4) },
        &.{ tS("CORR"), tS("x"), tF(1), tF(0.6) },
        &.{ tS("CORR"), tS("y"), tF(0.6), tF(1) },
    });
    try expectMoments(try readMoments(t2.arena.allocator(), &t2.ds, .corr, &vars, t2.ds.rows.items));

    var t3: TestSet = .{ .arena = std.heap.ArenaAllocator.init(a) };
    defer t3.arena.deinit();
    try t3.init(&.{ "x", "y" }, &.{
        &.{ tS("MEAN"), tS(""), tF(2.5), tF(2.5) },
        &.{ tS("N"), tS(""), tF(4), tF(4) },
        &.{ tS("CSSCP"), tS("x"), tF(5), tF(3) },
        &.{ tS("CSSCP"), tS("y"), tF(3), tF(5) },
    });
    try expectMoments(try readMoments(t3.arena.allocator(), &t3.ds, .csscp, &vars, t3.ds.rows.items));

    var t4: TestSet = .{ .arena = std.heap.ArenaAllocator.init(a) };
    defer t4.arena.deinit();
    // TYPE=SSCP layout (p. 10891): Intercept column first, N row last.
    try t4.init(&.{ "Intercept", "x", "y" }, &.{
        &.{ tS("SSCP"), tS("Intercept"), tF(4), tF(10), tF(10) },
        &.{ tS("SSCP"), tS("x"), tF(10), tF(30), tF(28) },
        &.{ tS("SSCP"), tS("y"), tF(10), tF(28), tF(30) },
        &.{ tS("N"), tS(""), tF(4), tF(4), tF(4) },
    });
    const vars4 = [_]usize{ 3, 4 };
    try expectMoments(try readMoments(t4.arena.allocator(), &t4.ds, .sscp, &vars4, t4.ds.rows.items));
}

test "STAT-COMMON-019 typed input: UCOV/UCORR are uncorrected; CORR without STD has no covariance" {
    const a = testing.allocator;
    const vars = [_]usize{ 2, 3 };
    // Same x, y: UCOV = X'X/n = [[7.5,7],[7,7.5]], uncorrected r = 7/7.5.
    var t: TestSet = .{ .arena = std.heap.ArenaAllocator.init(a) };
    defer t.arena.deinit();
    try t.init(&.{ "x", "y" }, &.{
        &.{ tS("N"), tS(""), tF(4), tF(4) },
        &.{ tS("UCOV"), tS("x"), tF(7.5), tF(7) },
        &.{ tS("UCOV"), tS("y"), tF(7), tF(7.5) },
    });
    const u = try readMoments(t.arena.allocator(), &t.ds, .ucov, &vars, t.ds.rows.items);
    try testing.expect(!u.corrected);
    try testing.expectApproxEqAbs(@as(f64, 7.0 / 7.5), u.corr[1], 1e-12);
    try testing.expectApproxEqAbs(@sqrt(7.5), u.std.?[0], 1e-12);
    try testing.expect(u.mean == null);

    var t2: TestSet = .{ .arena = std.heap.ArenaAllocator.init(a) };
    defer t2.arena.deinit();
    try t2.init(&.{ "x", "y" }, &.{
        &.{ tS("CORR"), tS("x"), tF(1), tF(-0.25) },
        &.{ tS("CORR"), tS("y"), tF(-0.25), tF(1) },
    });
    const c = try readMoments(t2.arena.allocator(), &t2.ds, .corr, &vars, t2.ds.rows.items);
    try testing.expect(c.cov == null and c.std == null and c.n == null);
    try testing.expectEqual(@as(f64, -0.25), c.corr[2]);
    // USTD rows give the UCORR covariance (UCORR*USTD_i*USTD_j = X'X/n).
    var t3: TestSet = .{ .arena = std.heap.ArenaAllocator.init(a) };
    defer t3.arena.deinit();
    try t3.init(&.{ "x", "y" }, &.{
        &.{ tS("USTD"), tS(""), tF(@sqrt(7.5)), tF(@sqrt(7.5)) },
        &.{ tS("UCORR"), tS("x"), tF(1), tF(7.0 / 7.5) },
        &.{ tS("UCORR"), tS("y"), tF(7.0 / 7.5), tF(1) },
    });
    const uc = try readMoments(t3.arena.allocator(), &t3.ds, .ucorr, &vars, t3.ds.rows.items);
    try testing.expectApproxEqAbs(@as(f64, 7), uc.cov.?[1], 1e-12);
}

test "STAT-COMMON-019 typed input: a variable subset, NOTE rows and a non-analysis matrix row" {
    const a = testing.allocator;
    var t: TestSet = .{ .arena = std.heap.ArenaAllocator.init(a) };
    defer t.arena.deinit();
    try t.init(&.{ "x", "y", "z" }, &.{
        &.{ tS("NOTE"), tS("hello"), tF(nan), tF(nan), tF(nan) },
        &.{ tS("N"), tS(""), tF(4), tF(4), tF(4) },
        &.{ tS("COV"), tS("x"), tF(5.0 / 3.0), tF(1), tF(9) },
        &.{ tS("COV"), tS("y"), tF(1), tF(5.0 / 3.0), tF(9) },
        &.{ tS("COV"), tS("z"), tF(9), tF(9), tF(81) },
    });
    const vars = [_]usize{ 3, 2 }; // y then x: the matrix follows the caller's order
    const mo = try readMoments(t.arena.allocator(), &t.ds, .cov, &vars, t.ds.rows.items);
    try testing.expectEqual(@as(usize, 2), mo.p);
    try testing.expectApproxEqAbs(@as(f64, 0.6), mo.corr[1], 1e-12);
    try testing.expectEqual(@as(f64, 1), mo.cov.?[2]);
}

test "STAT-COMMON-019 typed input: incomplete, asymmetric or inconsistent sets are error.Typed" {
    const a = testing.allocator;
    const vars = [_]usize{ 2, 3 };
    const cases = [_]struct { kind: Kind, rows: []const []const Value }{
        // missing the y row
        .{ .kind = .cov, .rows = &.{&.{ tS("COV"), tS("x"), tF(1), tF(0) }} },
        // asymmetric
        .{ .kind = .cov, .rows = &.{ &.{ tS("COV"), tS("x"), tF(1), tF(0.5) }, &.{ tS("COV"), tS("y"), tF(0.4), tF(1) } } },
        // duplicated matrix row
        .{ .kind = .cov, .rows = &.{ &.{ tS("COV"), tS("x"), tF(1), tF(0) }, &.{ tS("COV"), tS("x"), tF(1), tF(0) }, &.{ tS("COV"), tS("y"), tF(0), tF(1) } } },
        // missing matrix value (pairwise deletion is not a contract)
        .{ .kind = .cov, .rows = &.{ &.{ tS("COV"), tS("x"), tF(1), tF(nan) }, &.{ tS("COV"), tS("y"), tF(nan), tF(1) } } },
        // CORR diagonal not 1
        .{ .kind = .corr, .rows = &.{ &.{ tS("CORR"), tS("x"), tF(2), tF(0) }, &.{ tS("CORR"), tS("y"), tF(0), tF(1) } } },
        // |r| > 1
        .{ .kind = .corr, .rows = &.{ &.{ tS("CORR"), tS("x"), tF(1), tF(1.5) }, &.{ tS("CORR"), tS("y"), tF(1.5), tF(1) } } },
        // unequal N (procedure policy, e.g. REG's smallest-N NOTE)
        .{ .kind = .cov, .rows = &.{ &.{ tS("N"), tS(""), tF(4), tF(5) }, &.{ tS("COV"), tS("x"), tF(1), tF(0) }, &.{ tS("COV"), tS("y"), tF(0), tF(1) } } },
        // zero variance
        .{ .kind = .cov, .rows = &.{ &.{ tS("COV"), tS("x"), tF(0), tF(0) }, &.{ tS("COV"), tS("y"), tF(0), tF(1) } } },
        // CORR rows of the wrong kind: none of the matrix
        .{ .kind = .cov, .rows = &.{ &.{ tS("CORR"), tS("x"), tF(1), tF(0) }, &.{ tS("CORR"), tS("y"), tF(0), tF(1) } } },
    };
    for (cases) |c| {
        var t: TestSet = .{ .arena = std.heap.ArenaAllocator.init(a) };
        defer t.arena.deinit();
        try t.init(&.{ "x", "y" }, c.rows);
        try testing.expectError(error.Typed, readMoments(t.arena.allocator(), &t.ds, c.kind, &vars, t.ds.rows.items));
    }
    // SSCP without the Intercept row, or N disagreeing with it.
    var t: TestSet = .{ .arena = std.heap.ArenaAllocator.init(a) };
    defer t.arena.deinit();
    try t.init(&.{ "Intercept", "x", "y" }, &.{
        &.{ tS("SSCP"), tS("Intercept"), tF(4), tF(10), tF(10) },
        &.{ tS("SSCP"), tS("x"), tF(10), tF(30), tF(28) },
        &.{ tS("SSCP"), tS("y"), tF(10), tF(28), tF(30) },
        &.{ tS("N"), tS(""), tF(5), tF(5), tF(5) },
    });
    const v3 = [_]usize{ 3, 4 };
    try testing.expectError(error.Typed, readMoments(t.arena.allocator(), &t.ds, .sscp, &v3, t.ds.rows.items));
    try testing.expectError(error.Typed, readMoments(t.arena.allocator(), &t.ds, .sscp, &v3, t.ds.rows.items[1..3]));
    try testing.expectEqual(@as(?Kind, .csscp), kindOf("csscp"));
    try testing.expectEqual(@as(?Kind, null), kindOf("DISTANCE"));
}

test "STAT-COMMON-019 proximity type of every PROC DISTANCE method (Tables 43.2-43.7)" {
    const sim = [_][]const u8{ "GOWER", "COV", "CORR", "SQCORR", "SIMRATIO", "COSINE", "DOT", "OVERLAP", "MATCH", "HAMANN", "RT", "SS1", "SS3", "DICE", "RR", "K1", "JACCARD" };
    for (sim) |m| try testing.expectEqual(@as(?ProximityType, .similar), proximityType(m));
    const dis = [_][]const u8{ "DGOWER", "EUCLID", "SQEUCLID", "SIZE", "SHAPE", "DCORR", "DSQCORR", "L", "CITYBLOCK", "CHEBYCHEV", "POWER", "DISRATIO", "NONMETRIC", "CANBERRA", "DOVERLAP", "CHISQ", "CHI", "PHISQ", "PHI", "HAMMING", "DMATCH", "DSQMATCH", "BLWNM", "DJACCARD" };
    for (dis) |m| try testing.expectEqual(@as(?ProximityType, .distance), proximityType(m));
    try testing.expectEqual(@as(?ProximityType, null), proximityType("WARD"));
    // Every method PROC DISTANCE implements is a dissimilarity (its OUT= is
    // TYPE=DISTANCE), and every method it gaps is classified.
    const distance = @import("distance.zig");
    inline for (@typeInfo(distance.Method).@"enum".fields) |fl| {
        const name = if (std.mem.eql(u8, fl.name, "minkowski")) "l" else fl.name;
        try testing.expectEqual(@as(?ProximityType, .distance), proximityType(name));
    }
    for (distance.gap_methods) |m| try testing.expect(proximityType(m) != null);
}

test "STAT-COMMON-019 similarity kernels against hand mathematics" {
    // x = (1,2,3,4), y = (2,1,4,3): means 2.5; sum dev products 3, sum sq
    // dev 5 each; r = 0.6; dot sum 28; x'x = y'y = 30; sum (x-y)^2 = 4;
    // sum |x-y| = 4; sum (x+y) = 20.
    const x = [_]f64{ 1, 2, 3, 4 };
    const y = [_]f64{ 2, 1, 4, 3 };
    const e = 1e-12;
    try testing.expectApproxEqAbs(@as(f64, 1), similarity(.cov, &x, &y, null, .df).?, e);
    try testing.expectApproxEqAbs(@as(f64, 0.75), similarity(.cov, &x, &y, null, .n).?, e);
    try testing.expectApproxEqAbs(@as(f64, 0.6), similarity(.corr, &x, &y, null, .df).?, e);
    try testing.expectApproxEqAbs(@sqrt(0.4), similarity(.dcorr, &x, &y, null, .df).?, e);
    try testing.expectApproxEqAbs(@as(f64, 0.36), similarity(.sqcorr, &x, &y, null, .df).?, e);
    try testing.expectApproxEqAbs(@as(f64, 0.64), similarity(.dsqcorr, &x, &y, null, .df).?, e);
    try testing.expectApproxEqAbs(@as(f64, 28.0 / 32.0), similarity(.simratio, &x, &y, null, .df).?, e);
    try testing.expectApproxEqAbs(@as(f64, 4.0 / 32.0), similarity(.disratio, &x, &y, null, .df).?, e);
    try testing.expectApproxEqAbs(@as(f64, 4.0 / 20.0), similarity(.nonmetric, &x, &y, null, .df).?, e);
    // Canberra: 1/3 + 1/3 + 1/7 + 1/7
    try testing.expectApproxEqAbs(@as(f64, 2.0 / 3.0 + 2.0 / 7.0), similarity(.canberra, &x, &y, null, .df).?, e);
    try testing.expectApproxEqAbs(@as(f64, 28.0 / 30.0), similarity(.cosine, &x, &y, null, .df).?, e);
    try testing.expectApproxEqAbs(@as(f64, 7), similarity(.dot, &x, &y, null, .df).?, e);
    // Weights w = (2,1,1,0): sw 4, mx = 7/4, my = 9/4; DOT = (4+2+12)/4.
    const w = [_]f64{ 2, 1, 1, 0 };
    try testing.expectApproxEqAbs(@as(f64, 4.5), similarity(.dot, &x, &y, &w, .df).?, e);
    // cov weighted, VARDEF=WEIGHT: sum w (x-mx)(y-my) = 2(-3/4)(-1/4)+(1/4)(-5/4)+(5/4)(7/4) = 9/4
    try testing.expectApproxEqAbs(@as(f64, 9.0 / 16.0), similarity(.cov, &x, &y, &w, .weight).?, e);
    try testing.expectApproxEqAbs(@as(f64, 0.75), similarity(.cov, &x, &y, &w, .wdf).?, e);
    // Symmetry s(x,y) = s(y,x) for every kernel.
    inline for (@typeInfo(Similarity).@"enum".fields) |fl| {
        const k: Similarity = @enumFromInt(fl.value);
        try testing.expectApproxEqAbs(similarity(k, &x, &y, null, .df).?, similarity(k, &y, &x, null, .df).?, e);
    }
    // Undefined: a constant observation has no correlation; zero vectors.
    const c = [_]f64{ 3, 3, 3, 3 };
    try testing.expect(similarity(.corr, &x, &c, null, .df) == null);
    const z = [_]f64{ 0, 0, 0, 0 };
    try testing.expect(similarity(.cosine, &x, &z, null, .df) == null);
    try testing.expect(similarity(.nonmetric, &z, &z, null, .df) == null);
    try testing.expectEqual(@as(f64, 0), similarity(.canberra, &z, &z, null, .df).?);
}
