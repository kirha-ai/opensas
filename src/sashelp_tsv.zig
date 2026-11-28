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

// STAT-SASHELP-005: JUNKMAIL, LEUTRAIN and LEUTEST (SAS/STAT 15.4 "Sashelp
// Data Sets", physical PDF pp.10914–10918). Same export and conversion as
// above (SAS 9.4M9, 2026-11-28; no special missings, formats or informats in
// any of the three; no Data Set Type; not sorted). The two leukemia members
// (y, x1–x7129, 38 and 34 rows: 2.2 MB and 2.0 MB of text) are embedded as
// `gzip -9 -n` of the TSV and inflated on load; JUNKMAIL is plain TSV with its
// 12 variable labels through the shared `buildLabeled` ("" = no label).
pub fn junkmail(a: std.mem.Allocator) error{OutOfMemory}!*Dataset {
    return buildLabeled(a, "sashelp.junkmail", "Classifying Email as Junk or Not", &.{
        .{ "Test", null },       .{ "Make", null },        .{ "Address", null },    .{ "All", null },
        .{ "_3D", null },        .{ "Our", null },         .{ "Over", null },       .{ "Remove", null },
        .{ "Internet", null },   .{ "Order", null },       .{ "Mail", null },       .{ "Receive", null },
        .{ "Will", null },       .{ "People", null },      .{ "Report", null },     .{ "Addresses", null },
        .{ "Free", null },       .{ "Business", null },    .{ "Email", null },      .{ "You", null },
        .{ "Credit", null },     .{ "Your", null },        .{ "Font", null },       .{ "_000", null },
        .{ "Money", null },      .{ "HP", null },          .{ "HPL", null },        .{ "George", null },
        .{ "_650", null },       .{ "Lab", null },         .{ "Labs", null },       .{ "Telnet", null },
        .{ "_857", null },       .{ "Data", null },        .{ "_415", null },       .{ "_85", null },
        .{ "Technology", null }, .{ "_1999", null },       .{ "Parts", null },      .{ "PM", null },
        .{ "Direct", null },     .{ "CS", null },          .{ "Meeting", null },    .{ "Original", null },
        .{ "Project", null },    .{ "RE", null },          .{ "Edu", null },        .{ "Table", null },
        .{ "Conference", null }, .{ "Semicolon", null },   .{ "Paren", null },      .{ "Bracket", null },
        .{ "Exclamation", null }, .{ "Dollar", null },     .{ "Pound", null },      .{ "CapAvg", null },
        .{ "CapLong", null },    .{ "CapTotal", null },    .{ "Class", null },
    }, &.{
        "0 - Training, 1 - Test", "", "", "",
        "3D",                     "", "", "",
        "",                       "", "", "",
        "",                       "", "", "",
        "",                       "", "", "",
        "",                       "", "", "000",
        "",                       "", "", "",
        "650",                    "", "", "",
        "857",                    "", "415", "85",
        "",                       "1999", "", "",
        "",                       "", "", "",
        "",                       "", "", "",
        "",                       "", "", "",
        "",                       "", "", "Capital Run Length Average",
        "Capital Run Length Longest", "Capital Run Length Total", "0 - Not Junk, 1 - Junk",
    }, @embedFile("sashelp_data/junkmail.tsv"));
}

/// Inflate an embedded gzip member. ponytail: as for a malformed TSV, a bad
/// embedded archive is a build-time asset bug, so it panics.
fn gunzip(a: std.mem.Allocator, gz: []const u8) error{OutOfMemory}![]const u8 {
    var in: std.Io.Reader = .fixed(gz);
    var window: [std.compress.flate.max_window_len]u8 = undefined;
    var dc: std.compress.flate.Decompress = .init(&in, .gzip, &window);
    var out: std.Io.Writer.Allocating = .init(a);
    _ = dc.reader.streamRemaining(&out.writer) catch |e| switch (e) {
        error.WriteFailed => return error.OutOfMemory,
        else => @panic("sashelp_data: bad gzip"),
    };
    return out.written();
}

fn leukemia(a: std.mem.Allocator, full: []const u8, label: []const u8, gz: []const u8) error{OutOfMemory}!*Dataset {
    const cols = try a.alloc(Col, 7130);
    cols[0] = .{ "y", null };
    for (cols[1..], 1..) |*c, i| c.* = .{ try std.fmt.allocPrint(a, "x{d}", .{i}), null };
    return build(a, full, label, cols, try gunzip(a, gz));
}

pub fn leutrain(a: std.mem.Allocator) error{OutOfMemory}!*Dataset {
    return leukemia(a, "sashelp.leutrain", "Leukemia Data Set - Training Data", @embedFile("sashelp_data/leutrain.tsv.gz"));
}

pub fn leutest(a: std.mem.Allocator) error{OutOfMemory}!*Dataset {
    return leukemia(a, "sashelp.leutest", "Leukemia Data Set - Validation Data", @embedFile("sashelp_data/leutest.tsv.gz"));
}

/// SASHELP.BIRTHWGT (STAT-CAUSALMED-001; PROC CAUSALMED Getting Started data).
/// Provenance: exported 2026-11-28 from SAS 9.4 (release 9.0401M9, Linux) by a
/// DATA _NULL_ PUT of every observation with '|' delimiters (characters
/// TRIMmed, AgeGroup as BEST32.), converted to tabs and gzipped. Descriptor
/// from PROC CONTENTS VARNUM of the same session: 8 variables, no variable
/// labels or formats. Level counts and the AgeGroup sum are pinned by the test
/// below against PROC FREQ / PROC MEANS of that session.
pub fn birthwgt(a: std.mem.Allocator) error{OutOfMemory}!*Dataset {
    return build(a, "sashelp.birthwgt", "Mediation Effect of Low Birth Weight on Infant Mortality", &.{
        .{ "LowBirthWgt", 3 }, .{ "Married", 3 }, .{ "AgeGroup", null },    .{ "Race", 9 },
        .{ "Drinking", 3 },    .{ "Death", 3 },   .{ "Smoking", 3 },        .{ "SomeCollege", 3 },
    }, try gunzip(a, @embedFile("sashelp_data/birthwgt.tsv.gz")));
}

// STAT-SASHELP-002: BMIMEN, BURROWS and BMT (SAS/STAT 15.4 Figures B.4-B.6,
// physical PDF pp.10902-10906). Exported 2026-11-28 from SAS 9.4 (release
// 9.0401M9) SASHELP the same way as the header above (every numeric HEX16.,
// shortest round-trip decimal checked bit-equal per field; BMT.Group $CHAR.
// with trailing blanks dropped). Only plain `.` missing values occur (BURROWS:
// 104,642 of them). Descriptors from PROC CONTENTS OUT= of that session: no
// formats or informats, no Data Set Type, not sorted; only BMT has variable
// labels. Uncompressed sizes: bmimen.tsv 27,741 bytes, burrows.tsv 1,546,425
// bytes (embedded as `gzip -9 -n`, 242,585 bytes), bmt.tsv 2,329 bytes.
pub fn bmimen(a: std.mem.Allocator) error{OutOfMemory}!*Dataset {
    return build(a, "sashelp.bmimen", "Body Mass Index and Age for Men", &.{
        .{ "Age", null }, .{ "BMI", null },
    }, @embedFile("sashelp_data/bmimen.tsv"));
}

pub fn burrows(a: std.mem.Allocator) error{OutOfMemory}!*Dataset {
    return build(a, "sashelp.burrows", "Isopod Burrow Locations and Covariates from an Israeli Desert", &.{
        .{ "ID", null },        .{ "X", null },           .{ "Y", null },            .{ "Z", null },
        .{ "Status", null },    .{ "Watershed", null },   .{ "BurrowCount", null },  .{ "Elevation", null },
        .{ "Aspect", null },    .{ "Slope", null },       .{ "Dew", null },          .{ "PercentRock", null },
        .{ "PercentShrub", null }, .{ "Burrow", null },
    }, try gunzip(a, @embedFile("sashelp_data/burrows.tsv.gz")));
}

pub fn bmt(a: std.mem.Allocator) error{OutOfMemory}!*Dataset {
    return buildLabeled(a, "sashelp.bmt", "Bone Marrow Transplant Patients", &.{
        .{ "Group", 13 }, .{ "T", null }, .{ "Status", null },
    }, &.{ "Disease Group", "Disease-Free Survival Time", "Event Indictor: 1=Event 0=Censored" }, @embedFile("sashelp_data/bmt.tsv"));
}

// STAT-SPP-001: BEI (SAS/STAT 15.4 ch.114 Getting Started, physical PDF
// p.9384: 3,604 tree locations and 20,301 covariate grid locations; public
// sample data). Exported 2026-11-28 from SAS 9.4 (release 9.0401M9, Linux)
// SASHELP by a DATA _NULL_ PUT of every observation with each numeric as
// BEST12.; SAS checked in the same session that INPUT of that text returns
// the identical value for every non-missing field (0 mismatches), and that
// no special missing value occurs. Descriptors from PROC CONTENTS VARNUM of
// that session: 24 numeric variables of length 8, member label "Tropical
// Rainforest Trees and Covariates", no variable labels or formats, not
// sorted. Uncompressed bei.tsv is 1,558,782 bytes (embedded as
// `gzip -9 -n`, 229,818 bytes).
pub fn bei(a: std.mem.Allocator) error{OutOfMemory}!*Dataset {
    return build(a, "sashelp.bei", "Tropical Rainforest Trees and Covariates", &.{
        .{ "X", null },          .{ "Y", null },          .{ "Elevation", null },  .{ "Gradient", null },
        .{ "Aluminum", null },   .{ "Boron", null },      .{ "Calcium", null },    .{ "Copper", null },
        .{ "Iron", null },       .{ "Potassium", null },  .{ "Magnesium", null },  .{ "Manganese", null },
        .{ "Sodium", null },     .{ "Phosphorus", null }, .{ "Sulphur", null },    .{ "Zinc", null },
        .{ "Ammonia", null },    .{ "Nitrate", null },    .{ "TotalNitro", null }, .{ "MinAmmonia", null },
        .{ "MinNitrate", null }, .{ "MinNitrogen", null }, .{ "pH", null },        .{ "Trees", null },
    }, try gunzip(a, @embedFile("sashelp_data/bei.tsv.gz")));
}

test "STAT-SPP-001 SASHELP.BEI matches the SAS 9.4M9 export" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    // NMISS and sequential f64 sums (SAS sum of non-missing values in row
    // order, printed HEX16. in the export session).
    const ds = try bei(arena.allocator());
    try check(ds, .{ .n = 24205, .nmiss = &([_]usize{ 0, 0, 3904, 3904 } ++ [_]usize{23905} ** 19 ++ [_]usize{0}), .sums = &.{
        0x4166A0EE56666666, 0x41574501ECCCCCC8, 0x414657B3D5C28F79, 0x409A0D82A8C4DE12,
        0x41128BF89999999B, 0x40721B851EB851EE, 0x411FE37100000005, 0x40A2E14CCCCCCCCD,
        0x40EA734851EB851B, 0x40EA029428F5C28D, 0x40F6384C7AE147AD, 0x40FB7E7A147AE144,
        0x40DBE95851EB8522, 0x408D183D70A3D710, 0x4092AA0000000001, 0x4099EF3333333336,
        0x40B3CF999999999B, 0x40A7CCDC28F5C28E, 0x40BFB62147AE147C, 0x40977D0000000000,
        0x40B14EB0A3D70A3C, 0x40B72DEE147AE144, 0x409A9547AE147AE1, 0x40AC280000000000,
    } });
}

test "STAT-CAUSALMED-001 SASHELP.BIRTHWGT counts against SAS 9.4 PROC FREQ / MEANS" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const ds = try birthwgt(arena.allocator());
    try std.testing.expectEqual(@as(usize, 100000), ds.rows.items.len);
    try std.testing.expectEqual(@as(usize, 8), ds.columns.items.len);
    var age: f64 = 0;
    for (ds.rows.items) |r| age += r[2].num;
    try std.testing.expectEqual(@as(f64, 203877), age);
    // {column, level, PROC FREQ count}; "" is the blank (missing) level.
    const Lv = struct { usize, []const u8, usize };
    const want = [_]Lv{
        .{ 0, "No", 91859 },    .{ 0, "Yes", 8141 },     .{ 1, "No", 65830 },  .{ 1, "Yes", 34170 },
        .{ 3, "Asian", 5224 },  .{ 3, "Black", 14133 },  .{ 3, "Hispanic", 22139 }, .{ 3, "Native", 942 },
        .{ 3, "White", 57562 }, .{ 4, "", 5612 },        .{ 4, "No", 80914 },  .{ 4, "Yes", 13474 },
        .{ 5, "No", 99411 },    .{ 5, "Yes", 589 },      .{ 6, "", 5612 },     .{ 6, "No", 73043 },
        .{ 6, "Yes", 21345 },   .{ 7, "", 6708 },        .{ 7, "No", 48339 },  .{ 7, "Yes", 44953 },
    };
    for (want) |w| {
        var n: usize = 0;
        for (ds.rows.items) |r| {
            if (std.mem.eql(u8, std.mem.trimEnd(u8, r[w[0]].str, " "), w[1])) n += 1;
        }
        try std.testing.expectEqual(w[2], n);
    }
    var ages = [_]usize{ 0, 0, 0 };
    for (ds.rows.items) |r| ages[@as(usize, @intFromFloat(r[2].num)) - 1] += 1;
    try std.testing.expectEqual([_]usize{ 10245, 75633, 14122 }, ages);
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

test "STAT-SASHELP-005 JUNKMAIL LEUTRAIN LEUTEST match the SAS 9.4M9 export" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // Sequential f64 column sums in row order, HEX16. from the export session.
    const j = try junkmail(a);
    try check(j, .{ .n = 4601, .nmiss = &([_]usize{0} ** 59), .sums = &.{
        0x4098000000000000, 0x407E10CCCCCCCCCB, 0x408EA0A3D70A3D6F, 0x40942D3333333324,
        0x4072D051EB851EB8, 0x40967228F5C28F50, 0x407B93D70A3D70A5, 0x40806BC28F5C28F3,
        0x407E475C28F5C289, 0x4079E66666666664, 0x40913628F5C28F60, 0x4071340000000000,
        0x40A378BD70A3D70F, 0x407B02B851EB8519, 0x4070DBD70A3D70A2, 0x406C4C7AE147AE20,
        0x4091E3CCCCCCCCD2, 0x40848051EB851EBA, 0x408A90147AE147B3, 0x40BDDF51EB851EB1,
        0x40789BD70A3D709F, 0x40AD1B6B851EB859, 0x40816D3333333335, 0x407D3AB851EB8522,
        0x407B1BAE147AE145, 0x40A3C08A3D70A3D7, 0x4093141EB851EB85, 0x40AB94BD70A3D70A,
        0x4081F347AE147ADD, 0x407C71C28F5C28F3, 0x407D93851EB851E8, 0x40729EE147AE1477,
        0x406B0F0A3D70A3D6, 0x407BF59999999996, 0x406B82E147AE1479, 0x407E500000000002,
        0x407C07D70A3D70A5, 0x4083B0F5C28F5C29, 0x404E5EB851EB851F, 0x40769C51EB851EB7,
        0x4072A4CCCCCCCCCD, 0x40691D1EB851EB87, 0x4083071EB851EB85, 0x406A833333333334,
        0x4076C6147AE147B2, 0x4095A7B851EB851E, 0x4089DAF5C28F5C30, 0x40390CCCCCCCCCCE,
        0x40625428F5C28F5A, 0x40662F6C8B43957C, 0x4083FD6E978D4FD6, 0x405386C8B4395816,
        0x409357FAE147AE0E, 0x4075CCE147AE1481, 0x40697147AE147AE1, 0x40D7538A4DD2F1BB,
        0x410D4D7800000000, 0x4133E37600000000, 0x409C540000000000,
    } });
    try std.testing.expectEqualStrings("Classifying Email as Junk or Not", j.label.?);
    try std.testing.expectEqualStrings("0 - Training, 1 - Test", j.columns.items[0].label.?);
    try std.testing.expectEqualStrings("Capital Run Length Longest", j.columns.items[56].label.?);
    try std.testing.expect(j.columns.items[1].label == null);
    var nlab: usize = 0;
    for (j.columns.items) |col| {
        if (col.label != null) nlab += 1;
        try std.testing.expect(col.format == null);
    }
    try std.testing.expectEqual(@as(usize, 12), nlab);
    try std.testing.expectEqualStrings("Capital Run Length Average", j.columns.items[55].label.?);
    try std.testing.expectEqualStrings("1999", j.columns.items[37].label.?);
    try std.testing.expectEqualStrings("0 - Not Junk, 1 - Junk", j.columns.items[58].label.?);
    var class1: usize = 0;
    var test1: usize = 0;
    for (j.rows.items) |r| {
        if (r[58].num == 1) class1 += 1;
        if (r[0].num == 1) test1 += 1;
    }
    try std.testing.expectEqual(@as(usize, 1813), class1); // 2788 not junk
    try std.testing.expectEqual(@as(usize, 1536), test1); // 3065 training
    // Leukemia: all 7130 sums checked through the XOR of their bit patterns.
    const cases = [_]struct { ds: *Dataset, n: usize, pos: usize, sums: [3]u64, xor: u64, label: []const u8 }{
        .{ .ds = try leutrain(a), .n = 38, .pos = 27, .sums = .{ 0x4030000000000000, 0xC020B1B64E054691, 0xC022206D2ED783E0 }, .xor = 0xFFFD41F2E18D293E, .label = "Leukemia Data Set - Training Data" },
        .{ .ds = try leutest(a), .n = 34, .pos = 20, .sums = .{ 0x4018000000000000, 0x4020B1A3B14A9047, 0x40222069C66D373B }, .xor = 0x0028FC2894F2C675, .label = "Leukemia Data Set - Validation Data" },
    };
    for (cases) |c| {
        try std.testing.expectEqual(c.n, c.ds.rows.items.len);
        try std.testing.expectEqual(@as(usize, 7130), c.ds.columns.items.len);
        try std.testing.expectEqualStrings(c.label, c.ds.label.?);
        try std.testing.expectEqualStrings("x7129", c.ds.columns.items[7129].name);
        var x: u64 = 0;
        var got: [3]u64 = undefined;
        for (0..7130) |k| {
            var t: f64 = 0;
            for (c.ds.rows.items) |r| t += r[k].num;
            const b: u64 = @bitCast(t);
            x ^= b;
            if (k == 0) got[0] = b;
            if (k == 1) got[1] = b;
            if (k == 7129) got[2] = b;
        }
        try std.testing.expectEqual(c.sums, got);
        try std.testing.expectEqual(c.xor, x);
        var pos: usize = 0;
        for (c.ds.rows.items) |r| {
            if (r[0].num == 1) pos += 1 else try std.testing.expectEqual(@as(f64, -1), r[0].num);
        }
        try std.testing.expectEqual(c.pos, pos);
        for (c.ds.columns.items) |col| try std.testing.expect(col.label == null and col.format == null);
    }
}

test "STAT-SASHELP-002 BMIMEN BURROWS BMT match the SAS 9.4M9 export" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // NMISS and sequential f64 sums (row order, missing skipped), HEX16. from
    // a DATA step of the export session.
    const m = try bmimen(a);
    try check(m, .{ .n = 3264, .nmiss = &.{ 0, 0 }, .sums = &.{ 0x40F4A29E66666662, 0x40F19ED99999999B } });
    const b = try burrows(a);
    try check(b, .{ .n = 24591, .nmiss = &.{ 22501, 1, 1, 22501, 22501, 22501, 2091, 2091, 2091, 2091, 2090, 2091, 2091, 0 }, .sums = &.{
        0x413DBEB900000000, 0x41E780210AE66290, 0x42179F2BAF83A0A7, 0x4130D3C52B851EBC,
        0x407D700000000000, 0x40BD4D0000000000, 0x40A05C0000000000, 0x4166A2968051EC86,
        0x415013A6D5C28FA8, 0x410C0C1A28F5C380, 0x4108D0BF1EB84F10, 0x41329ED000000000,
        0x4117070000000000, 0x40A0560000000000,
    } });
    const t = try bmt(a);
    try check(t, .{ .n = 137, .nmiss = &.{ 0, 0 }, .sums = &.{ 0x40FA282000000000, 0x4054C00000000000 } });
    try std.testing.expectEqualStrings("Body Mass Index and Age for Men", m.label.?);
    try std.testing.expectEqualStrings("Isopod Burrow Locations and Covariates from an Israeli Desert", b.label.?);
    try std.testing.expectEqualStrings("Bone Marrow Transplant Patients", t.label.?);
    for ([_]*Dataset{ m, b }) |ds| {
        for (ds.columns.items) |col| try std.testing.expect(col.label == null and col.format == null and col.type == .num);
    }
    try std.testing.expectEqualStrings("PercentShrub", b.columns.items[12].name);
    try std.testing.expectEqual(@as(usize, 14), b.columns.items.len);
    try std.testing.expect(t.columns.items[0].type == .char);
    try std.testing.expectEqual(@as(?usize, 13), t.columns.items[0].len);
    try std.testing.expectEqualStrings("Event Indictor: 1=Event 0=Censored", t.columns.items[2].label.?);
    // PROC FREQ levels of the export session (Figures B.5 and B.6).
    try levels(t, 0, &.{ .{ "ALL", 38 }, .{ "AML-High Risk", 45 }, .{ "AML-Low Risk", 54 } });
    var st = [_]usize{ 0, 0, 0 };
    var ws = [_]usize{ 0, 0, 0 };
    for (b.rows.items) |r| {
        if (!std.math.isNan(r[4].num)) st[@intFromFloat(r[4].num + 1)] += 1;
        if (!std.math.isNan(r[5].num)) ws[@intFromFloat(r[5].num - 3)] += 1;
    }
    try std.testing.expectEqual([_]usize{ 88, 1443, 559 }, st);
    try std.testing.expectEqual([_]usize{ 1058, 833, 199 }, ws);
    var ev: usize = 0;
    for (t.rows.items) |r| ev += @intFromFloat(r[2].num);
    try std.testing.expectEqual(@as(usize, 83), ev);
}

test "STAT-SASHELP-001 BEI and BIRTHWGT match Figures B.2 and B.3" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // Figure B.2 (physical PDF pp.10899-10901): member label from PROC
    // CONTENTS, Trees 0 = 20,601 / 1 = 3,604, 20,301 Elevation grid points,
    // first five (X, Y).
    const b = try bei(a);
    try std.testing.expectEqualStrings("Tropical Rainforest Trees and Covariates", b.label.?);
    var trees = [_]usize{ 0, 0 };
    var grid: usize = 0;
    for (b.rows.items) |r| {
        trees[@as(usize, @intFromFloat(r[23].num))] += 1;
        if (!std.math.isNan(r[2].num)) grid += 1;
    }
    try std.testing.expectEqual([_]usize{ 20601, 3604 }, trees);
    try std.testing.expectEqual(@as(usize, 20301), grid);
    const xy = [_][2]f64{ .{ 11.7, 151.1 }, .{ 998.9, 430.5 }, .{ 980.1, 433.5 }, .{ 986.5, 425.8 }, .{ 944.1, 415.1 } };
    for (xy, 0..) |p, i| {
        try std.testing.expectEqual(p[0], b.rows.items[i][0].num);
        try std.testing.expectEqual(p[1], b.rows.items[i][1].num);
    }
    // Figure B.3 (physical PDF pp.10901-10902): descriptor and first five rows.
    const w = try birthwgt(a);
    const names = [_][]const u8{ "LowBirthWgt", "Married", "AgeGroup", "Race", "Drinking", "Death", "Smoking", "SomeCollege" };
    const lens = [_]usize{ 3, 3, 8, 9, 3, 3, 3, 3 };
    for (w.columns.items, 0..) |c, k| {
        try std.testing.expectEqualStrings(names[k], c.name);
        try std.testing.expectEqual(k == 2, c.type == .num);
        try std.testing.expectEqual(@as(?usize, lens[k]), c.len);
    }
    const first = [_][8][]const u8{
        .{ "No", "No", "3", "Asian", "No", "No", "No", "Yes" },   .{ "No", "No", "2", "White", "No", "No", "No", "No" },
        .{ "Yes", "Yes", "2", "Native", "No", "Yes", "No", "No" }, .{ "No", "No", "2", "White", "No", "No", "No", "No" },
        .{ "No", "No", "2", "White", "No", "No", "No", "Yes" },
    };
    for (first, 0..) |row, i| for (row, 0..) |f, k| {
        const v = w.rows.items[i][k];
        if (k == 2) try std.testing.expectEqual(try std.fmt.parseFloat(f64, f), v.num) else try std.testing.expectEqualStrings(f, std.mem.trimEnd(u8, v.str, " "));
    };
}
