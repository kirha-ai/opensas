//! SASHELP members stored as tab-separated rows in src/sashelp_data/
//! (STAT-SASHELP-006): MARGARIN, MILEAGES, QUAKES and SPRINGS, the public
//! sample data SAS ships in SASHELP (SAS/STAT 15.4 "Sashelp Data Sets",
//! physical PDF pp.10918–10923).
//!
//! Provenance and verification: exported 2026-11-28 from SAS 9.4 (release
//! 9.0401M9, Linux) by a DATA _NULL_ PUT of every observation of the SASHELP
//! member (numerics as HEX16., missing values as their PUT 1. letter,
//! characters as $CHAR.), converted to the shortest decimal that parses back to
//! the identical IEEE double (checked for every field), trailing blanks of
//! character fields dropped. Descriptors (creation order, type, length, member
//! label; no variable labels or formats) are copied from PROC CONTENTS VARNUM of
//! the same session. None of the four members has a Data Set Type attribute
//! (SASHELP.MILEAGES is not TYPE=DISTANCE: callers supply MILEAGES(TYPE=DISTANCE)).
//! Row counts, NMISS, and sequential f64 sums (bit patterns) are pinned by the
//! test below against SAS output of that session.
//! File format: one observation per line, fields in creation order separated
//! by a tab; `.` plain missing, `.A`–`.Z`/`._` special missing.
const std = @import("std");
const Dataset = @import("dataset.zig").Dataset;
const Value = @import("value.zig").Value;

/// A column: name and char length (null = numeric, length 8).
pub const Col = struct { []const u8, ?usize };

/// Build `full` (e.g. "sashelp.quakes") from embedded `text` with `cols`.
/// ponytail: a malformed embedded file is a build-time asset bug, so it panics
/// rather than threading a new error through every SASHELP builder.
pub fn build(a: std.mem.Allocator, full: []const u8, label: []const u8, cols: []const Col, text: []const u8) error{OutOfMemory}!*Dataset {
    return buildLabeled(a, full, label, cols, &.{}, text);
}

/// `build` with variable labels: `var_labels[k]` labels `cols[k]` (a shorter
/// slice, or an empty string, leaves that column unlabeled).
pub fn buildLabeled(a: std.mem.Allocator, full: []const u8, label: []const u8, cols: []const Col, var_labels: []const []const u8, text: []const u8) error{OutOfMemory}!*Dataset {
    const ds = try a.create(Dataset);
    ds.* = Dataset.init(a, full);
    ds.label = label;
    for (cols, 0..) |c, k| {
        _ = try ds.addColumn(c[0], if (c[1] == null) .num else .char);
        ds.setLen(c[0], c[1] orelse 8);
        if (k < var_labels.len and var_labels[k].len > 0) ds.setLabel(c[0], var_labels[k]);
    }
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        if (line.len == 0) continue;
        const v = try a.alloc(Value, cols.len);
        var fields = std.mem.splitScalar(u8, line, '\t');
        for (cols, 0..) |c, k| {
            const f = fields.next() orelse @panic("sashelp_data: short row");
            v[k] = if (c[1] != null)
                .{ .str = f }
            else if (std.mem.eql(u8, f, "."))
                Value.missing
            else if (Value.parseSpecialMissing(f)) |m|
                m
            else
                .{ .num = std.fmt.parseFloat(f64, f) catch @panic("sashelp_data: bad number") };
        }
        if (fields.next() != null) @panic("sashelp_data: long row");
        try ds.rows.append(a, v);
    }
    return ds;
}

pub fn margarin(a: std.mem.Allocator) error{OutOfMemory}!*Dataset {
    return build(a, "sashelp.margarin", "Margarine Purchase Data", &.{
        .{ "HouseID", null }, .{ "Set", null }, .{ "Choice", null }, .{ "Brand", 8 },
        .{ "LogPrice", null }, .{ "LogInc", null }, .{ "FamSize", null },
    }, @embedFile("sashelp_data/margarin.tsv"));
}

pub fn mileages(a: std.mem.Allocator) error{OutOfMemory}!*Dataset {
    return build(a, "sashelp.mileages", "Flying Mileages Between Ten US Cities", &.{
        .{ "Atlanta", null },      .{ "Chicago", null }, .{ "Denver", null },
        .{ "Houston", null },      .{ "LosAngeles", null }, .{ "Miami", null },
        .{ "NewYork", null },      .{ "SanFrancisco", null }, .{ "Seattle", null },
        .{ "WashingtonDC", null }, .{ "City", 15 },
    }, @embedFile("sashelp_data/mileages.tsv"));
}

pub fn quakes(a: std.mem.Allocator) error{OutOfMemory}!*Dataset {
    return build(a, "sashelp.quakes", "Earthquake locations in the United States", &.{
        .{ "Latitude", null },        .{ "Longitude", null }, .{ "Depth", null }, .{ "Magnitude", null },
        .{ "dNearestStation", null }, .{ "RootMeanSquareTime", null }, .{ "Type", 10 },
    }, @embedFile("sashelp_data/quakes.tsv"));
}

pub fn springs(a: std.mem.Allocator) error{OutOfMemory}!*Dataset {
    return build(a, "sashelp.springs", "Hot Spring locations in the United States", &.{
        .{ "Latitude", null }, .{ "Longitude", null }, .{ "Name", 34 }, .{ "Area", 14 },
        .{ "Type", 9 },        .{ "Farenheit", null }, .{ "Celsius", null },
    }, @embedFile("sashelp_data/springs.tsv"));
}

/// SASHELP.BWEIGHT and SASHELP.COMET (STAT-SASHELP-003; SAS/STAT 15.4
/// Figures B.7 and B.9, physical PDF pp.10906–10909). Same export method and
/// session as the header above (SAS 9.4 9.0401M9, 2026-11-28): every field
/// HEX16., shortest round-trip decimal checked per field; neither member has
/// missing values, formats, a Data Set Type or a sort indicator. Variable
/// labels and member labels from PROC CONTENTS of that session (they match
/// Figures B.7 and B.9). Uncompressed sizes: bweight.tsv 1,233,136 bytes,
/// comet.tsv 88,131 bytes.
pub fn bweight(a: std.mem.Allocator) error{OutOfMemory}!*Dataset {
    return buildLabeled(a, "sashelp.bweight", "Infant Birth Weight", &.{
        .{ "Weight", null },   .{ "Black", null },      .{ "Married", null },   .{ "Boy", null },
        .{ "MomAge", null },   .{ "MomSmoke", null },   .{ "CigsPerDay", null }, .{ "MomWtGain", null },
        .{ "Visit", null },    .{ "MomEdLevel", null },
    }, &.{
        "Infant Birth Weight", "Black Mother",       "Married Mother",                 "Baby Boy",
        "Mother's Age",        "Smoking Mother",     "Cigarettes Per Day",             "Mother's Pregnancy Weight Gain",
        "Prenatal Visit",      "Mother's Education Level",
    }, @embedFile("sashelp_data/bweight.tsv"));
}

pub fn comet(a: std.mem.Allocator) error{OutOfMemory}!*Dataset {
    return buildLabeled(a, "sashelp.comet", "Comet Assay Data", &.{
        .{ "Dose", null }, .{ "Rat", null }, .{ "Sample", null }, .{ "Length", null },
    }, &.{
        "1,2 Dimethylhydrazine dihydrochloride Dose Level", "Rat Index",
        "Slide Index of Grouped Cells from a Rat",          "Tail Length of the Comet",
    }, @embedFile("sashelp_data/comet.tsv"));
}

// STAT-SASHELP-007: THICK and VOTE1980, exported 2026-11-28 the same way as
// the members above (SAS 9.4M9 SASHELP, HEX16. -> shortest round-trip decimal,
// every field checked; no missing values in either member). Descriptors from
// PROC CONTENTS OUT= of that session: all numeric length 8, no formats; these
// two members carry variable labels, set below in creation order (shared
// `buildLabeled`; "" = no label). SPRINGS
// (also STAT-SASHELP-007 scope) is the builder above.

pub fn thick(a: std.mem.Allocator) error{OutOfMemory}!*Dataset {
    return buildLabeled(a, "sashelp.thick", "Coal Seam Thickness", &.{
        .{ "East", null }, .{ "North", null }, .{ "Thick", null },
    }, &.{ "", "", "Coal Seam Thickness" }, @embedFile("sashelp_data/thick.tsv"));
}

pub fn vote1980(a: std.mem.Allocator) error{OutOfMemory}!*Dataset {
    return buildLabeled(a, "sashelp.vote1980", "US 1980 Presidential Election Data", &.{
        .{ "LogVoteRate", null }, .{ "Pop", null },       .{ "Edu", null },      .{ "Houses", null },
        .{ "Income", null },      .{ "Longitude", null }, .{ "Latitude", null },
    }, &.{
        "Log Votes Cast per County",     "Population of 18 Years and Older", "Population with 12th Grade and Higher",
        "Number of Owned Housing Units", "Aggregate Income",                 "Scaled Longitude",
        "Scaled Latitude",
    }, @embedFile("sashelp_data/vote1980.tsv"));
}

const Expect = struct { n: usize, nmiss: []const usize, sums: []const u64 = &.{} };

fn check(ds: *const Dataset, e: Expect) !void {
    try std.testing.expectEqual(e.n, ds.rows.items.len);
    var k: usize = 0;
    var s: usize = 0;
    for (ds.columns.items, 0..) |c, j| {
        if (c.type != .num) continue;
        var miss: usize = 0;
        var sum: f64 = 0;
        for (ds.rows.items) |row| {
            if (std.math.isNan(row[j].num)) miss += 1 else sum += row[j].num;
        }
        try std.testing.expectEqual(e.nmiss[k], miss);
        if (s < e.sums.len) {
            try std.testing.expectEqual(e.sums[s], @as(u64, @bitCast(sum)));
            s += 1;
        }
        k += 1;
    }
    try std.testing.expectEqual(e.nmiss.len, k);
}

fn levels(ds: *const Dataset, col: usize, want: []const struct { []const u8, usize }) !void {
    for (want) |w| {
        var n: usize = 0;
        for (ds.rows.items) |row| {
            if (std.mem.eql(u8, row[col].str, w[0])) n += 1;
        }
        try std.testing.expectEqual(w[1], n);
    }
}

test "STAT-SASHELP-006 MARGARIN MILEAGES QUAKES SPRINGS match the SAS 9.4M9 export" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // Sequential f64 sums in row order: SAS `s[i] + x` (sum statement, missing
    // skipped) printed HEX16. in the export session.
    const m = try margarin(a);
    try check(m, .{ .n = 20430, .nmiss = &.{ 0, 0, 0, 0, 0, 0 }, .sums = &.{
        0x42243A12CAB00000, 0x4180971B10000000, 0x40AA9A0000000000,
        0xC0C7360CD551D6C8, 0x40EF406CD6777284, 0x40F02A8000000000,
    } });
    try levels(m, 3, &.{ .{ "PBB", 3405 }, .{ "PFl", 3405 }, .{ "PGen", 3405 }, .{ "PHse", 3405 }, .{ "PPk", 3405 }, .{ "PSS", 3405 } });
    const q = try quakes(a);
    try check(q, .{ .n = 15578, .nmiss = &.{ 0, 0, 0, 0, 11914, 9289 }, .sums = &.{
        0x412185DB38861CCA, 0xC13A950506E210F9, 0x40FADD2D7DBF4885,
        0x40E758ECCCCCCCEE, 0x40923B890EAD41CF, 0x40AA0C74BC6A7F02,
    } });
    try levels(q, 6, &.{ .{ "earthquake", 15359 }, .{ "explosion", 3 }, .{ "landslide", 1 }, .{ "mining_exp", 186 }, .{ "quarry", 17 }, .{ "rock_burst", 12 } });
    // MILEAGES: lower-triangular distance matrix; PROC MEANS N/SUM per city.
    const d = try mileages(a);
    try check(d, .{ .n = 10, .nmiss = &.{ 0, 1, 2, 3, 4, 5, 6, 7, 8, 9 } });
    const col_sums = [_]f64{ 10652, 9698, 8531, 8518, 8396, 7343, 5184, 3120, 2329, 0 };
    for (col_sums, 0..) |want, j| {
        var t: f64 = 0;
        for (d.rows.items, 0..) |row, i| {
            try std.testing.expectEqual(i < j, std.math.isNan(row[j].num));
            if (i >= j) t += row[j].num;
        }
        try std.testing.expectEqual(want, t);
    }
    try std.testing.expectEqualStrings("Los Angeles", d.rows.items[4][10].str);
    try std.testing.expectEqual(@as(f64, 1936), d.rows.items[4][0].num);
    // SPRINGS: 172 missing per temperature column; over both, 4 plain, .B 4, .H 214, .W 122.
    const s = try springs(a);
    try check(s, .{ .n = 1587, .nmiss = &.{ 0, 0, 172, 172 } });
    var special = [_]usize{0} ** 128;
    for (s.rows.items) |row| for ([_]usize{ 5, 6 }) |j| {
        if (std.math.isNan(row[j].num)) special[Value.missingChar(row[j].num)] += 1;
    };
    try std.testing.expectEqual(@as(usize, 4), special['.']);
    try std.testing.expectEqual(@as(usize, 4), special['B']);
    try std.testing.expectEqual(@as(usize, 214), special['H']);
    try std.testing.expectEqual(@as(usize, 122), special['W']);
    var t: f64 = 0;
    for (s.rows.items) |row| if (!std.math.isNan(row[5].num)) {
        t += row[5].num;
    };
    try std.testing.expectEqual(@as(f64, 163338), t);
    try std.testing.expectEqualStrings("Hot Springs Near Makushin Volcano", s.rows.items[2][2].str);
    // Descriptors per PROC CONTENTS VARNUM.
    try std.testing.expectEqualStrings("Margarine Purchase Data", m.label.?);
    try std.testing.expectEqualStrings("Flying Mileages Between Ten US Cities", d.label.?);
    try std.testing.expectEqualStrings("Earthquake locations in the United States", q.label.?);
    try std.testing.expectEqualStrings("Hot Spring locations in the United States", s.label.?);
    try std.testing.expectEqual(@as(?usize, 15), d.columns.items[10].len);
    try std.testing.expectEqualStrings("RootMeanSquareTime", q.columns.items[5].name);
    try std.testing.expectEqual(@as(?usize, 34), s.columns.items[2].len);
    for ([_]*const Dataset{ m, d, q, s }) |x| for (x.columns.items) |c| try std.testing.expect(c.label == null and c.format == null);
}

fn numLevels(ds: *const Dataset, col: usize, want: []const struct { f64, usize }) !void {
    var total: usize = 0;
    for (want) |w| {
        var n: usize = 0;
        for (ds.rows.items) |row| {
            if (row[col].num == w[0]) n += 1;
        }
        try std.testing.expectEqual(w[1], n);
        total += n;
    }
    // The listed levels are all the levels.
    try std.testing.expectEqual(ds.rows.items.len, total);
}

test "STAT-SASHELP-003 BWEIGHT and COMET match the SAS 9.4M9 export" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // Sums: SAS `s[i] = sum(s[i],0) + x` in row order, printed HEX16. in the
    // export session; levels: PROC FREQ of that session.
    const b = try bweight(a);
    try check(b, .{ .n = 50000, .nmiss = &.{ 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 }, .sums = &.{
        0x41A4175DD0000000, 0x40BFCE0000000000, 0x40E165E000000000, 0x40D9300000000000, 0x40D451C000000000,
        0x40B9850000000000, 0x40F2067000000000, 0x40E150A000000000, 0x41007AB800000000, 0x40EDC24000000000,
    } });
    try numLevels(b, 1, &.{ .{ 0, 41858 }, .{ 1, 8142 } });
    try numLevels(b, 2, &.{ .{ 0, 14369 }, .{ 1, 35631 } });
    try numLevels(b, 3, &.{ .{ 0, 24208 }, .{ 1, 25792 } });
    try numLevels(b, 5, &.{ .{ 0, 43467 }, .{ 1, 6533 } });
    try numLevels(b, 8, &.{ .{ 0, 403 }, .{ 1, 6339 }, .{ 2, 1114 }, .{ 3, 42144 } });
    try numLevels(b, 9, &.{ .{ 0, 17449 }, .{ 1, 12129 }, .{ 2, 12449 }, .{ 3, 7973 } });
    // PROC MEANS min/max of Weight, MomAge, MomWtGain.
    var lo = [_]f64{std.math.inf(f64)} ** 10;
    var hi = [_]f64{-std.math.inf(f64)} ** 10;
    for (b.rows.items) |row| for (row, 0..) |v, j| {
        lo[j] = @min(lo[j], v.num);
        hi[j] = @max(hi[j], v.num);
    };
    try std.testing.expectEqual(@as(f64, 240), lo[0]);
    try std.testing.expectEqual(@as(f64, 6350), hi[0]);
    try std.testing.expectEqual(@as(f64, -9), lo[4]);
    try std.testing.expectEqual(@as(f64, 18), hi[4]);
    try std.testing.expectEqual(@as(f64, -30), lo[7]);
    try std.testing.expectEqual(@as(f64, 68), hi[7]);
    try std.testing.expectEqual(@as(f64, 60), hi[6]);
    const first = [_]f64{ 4111, 0, 1, 1, -3, 0, 0, -16, 1, 0 };
    for (first, 0..) |want, j| try std.testing.expectEqual(want, b.rows.items[0][j].num);
    const c = try comet(a);
    try check(c, .{ .n = 4050, .nmiss = &.{ 0, 0, 0, 0 }, .sums = &.{
        0x40F7E53000000000, 0x40EBAF8000000000, 0x4104451000000000, 0x410776D8B274C478,
    } });
    try numLevels(c, 0, &.{ .{ 0, 900 }, .{ 1.25, 900 }, .{ 2.5, 900 }, .{ 5, 900 }, .{ 200, 450 } });
    var rats = [_]usize{0} ** 28;
    var samples = [_]usize{0} ** 82;
    for (c.rows.items) |row| {
        rats[@intFromFloat(row[1].num)] += 1;
        samples[@intFromFloat(row[2].num)] += 1;
    }
    try std.testing.expectEqual(@as(usize, 0), rats[0]);
    for (rats[1..]) |n| try std.testing.expectEqual(@as(usize, 150), n);
    for (samples[1..]) |n| try std.testing.expectEqual(@as(usize, 50), n);
    try std.testing.expectEqual(@as(u64, 0x402EB494B6B0D6A2), @as(u64, @bitCast(c.rows.items[0][3].num)));
    try std.testing.expectEqualStrings("Infant Birth Weight", b.label.?);
    try std.testing.expectEqualStrings("Comet Assay Data", c.label.?);
    try std.testing.expectEqualStrings("Mother's Pregnancy Weight Gain", b.columns.items[7].label.?);
    try std.testing.expectEqualStrings("1,2 Dimethylhydrazine dihydrochloride Dose Level", c.columns.items[0].label.?);
    for ([_]*const Dataset{ b, c }) |x| for (x.columns.items) |col| try std.testing.expect(col.format == null and col.len.? == 8 and col.type == .num);
}

test "STAT-SASHELP-007 THICK VOTE1980 SPRINGS match the SAS 9.4M9 export" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const T = std.testing;
    // Sequential f64 sums in row order printed HEX16. by SAS in the export session.
    const t = try thick(a);
    try check(t, .{ .n = 75, .nmiss = &.{ 0, 0, 0 }, .sums = &.{ 0x40AD553333333333, 0x40ABE06666666664, 0x40A7819999999998 } });
    const v = try vote1980(a);
    try check(v, .{ .n = 3107, .nmiss = &.{ 0, 0, 0, 0, 0, 0, 0 }, .sums = &.{
        0xC09BF9701443B777, 0x40DD9A6C0AA655A5, 0x40DB5EDDE80CF190, 0x40DA837A453F7AF9,
        0x40E207E6375722F5, 0xC0A63E701E430C19, 0x40929592F605555B,
    } });
    // Figure B.21 / B.22 first observations (print-rounded) and SAS row 75.
    try T.expectEqual(@as(f64, 0.7), t.rows.items[0][0].num);
    try T.expectEqual(@as(f64, 37.0), t.rows.items[4][2].num);
    try T.expectEqual(@as(f64, 98.2), t.rows.items[74][0].num);
    try T.expectApproxEqAbs(@as(f64, -0.66156), v.rows.items[0][0].num, 5e-6);
    try T.expectApproxEqAbs(@as(f64, 0.33980), v.rows.items[4][6].num, 5e-6);
    try T.expectEqual(@as(u64, 0xBFE52B7D726CF3C0), @as(u64, @bitCast(v.rows.items[0][0].num)));
    // Descriptors per PROC CONTENTS (Figures B.21, B.22).
    try T.expectEqualStrings("Coal Seam Thickness", t.label.?);
    try T.expectEqualStrings("US 1980 Presidential Election Data", v.label.?);
    try T.expect(t.columns.items[0].label == null and t.columns.items[1].label == null);
    try T.expectEqualStrings("Coal Seam Thickness", t.columns.items[2].label.?);
    const names = [_][]const u8{ "LogVoteRate", "Pop", "Edu", "Houses", "Income", "Longitude", "Latitude" };
    for (names, v.columns.items) |n, c| {
        try T.expectEqualStrings(n, c.name);
        try T.expect(c.type == .num and c.format == null and c.label != null);
    }
    try T.expectEqualStrings("Population with 12th Grade and Higher", v.columns.items[2].label.?);
    try T.expectEqualStrings("Scaled Latitude", v.columns.items[6].label.?);
    // SPRINGS: last row and Celsius total from the SAS fixture run.
    const s = try springs(a);
    try T.expectEqualStrings("Emerald Pool", s.rows.items[1586][2].str);
    var sc: f64 = 0;
    for (s.rows.items) |row| if (!std.math.isNan(row[6].num)) {
        sc += row[6].num;
    };
    try T.expectEqual(@as(f64, 65576), sc);
    try levels(s, 4, &.{.{ "Hotspring", 1587 }});
}
