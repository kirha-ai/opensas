//! The SAS calendar: day numbers <-> (year, month, day).
//!
//! One implementation for the whole interpreter (BUG-leap4000; functions.zig,
//! format.zig, io.zig and eval.zig each had a copy of the Gregorian one).
//!
//! SAS dates are Gregorian with ONE difference: the years 4000, 8000, 12000,
//! 16000 and 20000 are not leap years. Measured on SAS 9.4 M9: mdy(2,29,4000)
//! is missing, '01MAR4000'd - '28FEB4000'd is 1, 31DEC20000 is day 6589335 (the
//! Gregorian count is 6589340), and the formats, informats, YEAR/MONTH/DAY,
//! datetimes and INTNX all agree with that. Years 1700..3900 and every other
//! century follow the Gregorian rule.

const std = @import("std");

/// 1970-01-01 as a SAS date (1960-01-01 is day 0).
pub const sas_epoch_days: i64 = 3653;

/// The first and last SAS date: 01JAN1582 and 31DEC20000.
pub const min_day: i64 = -138061;
pub const max_day: i64 = 6589335;

pub const Civil = struct { y: i64, m: i64, d: i64 };

/// Is `y` a leap year in the SAS calendar?
pub fn isLeap(y: i64) bool {
    if (@mod(y, 4) != 0) return false;
    if (@mod(y, 100) != 0) return true;
    return @mod(y, 400) == 0 and !(y > 0 and @mod(y, 4000) == 0);
}

/// Proleptic Gregorian (year, month, day) -> days since 1970-01-01 (Hinnant).
fn gregDays(y: i64, m: i64, d: i64) i64 {
    const yy = y - @as(i64, @intFromBool(m <= 2)); // Jan/Feb belong to the prior year
    const era = @divFloor(yy, 400);
    const yoe = yy - era * 400; // [0, 399]
    const mp = @mod(m + 9, 12); // Mar=0 … Feb=11
    const doy = @divFloor(153 * mp + 2, 5) + d - 1; // [0, 365]
    const doe = yoe * 365 + @divFloor(yoe, 4) - @divFloor(yoe, 100) + doy;
    return era * 146097 + doe - 719468;
}

/// Days since 1970-01-01 -> proleptic Gregorian (year, month, day).
fn gregCivil(z0: i64) Civil {
    const z = z0 + 719468;
    const era = @divFloor(z, 146097);
    const doe = z - era * 146097; // [0, 146096]
    const yoe = @divFloor(doe - @divFloor(doe, 1460) + @divFloor(doe, 36524) - @divFloor(doe, 146096), 365);
    const y = yoe + era * 400;
    const doy = doe - (365 * yoe + @divFloor(yoe, 4) - @divFloor(yoe, 100)); // [0, 365]
    const mp = @divFloor(5 * doy + 2, 153); // [0, 11]
    const d = doy - @divFloor(153 * mp + 2, 5) + 1; // [1, 31]
    const m = if (mp < 10) mp + 3 else mp - 9; // [1, 12]
    return .{ .y = y + @as(i64, @intFromBool(m <= 2)), .m = m, .d = d };
}

/// 01MAR4000 counted in days since 1970: the first day the two calendars differ.
const first_dropped: i64 = gregDays(4000, 3, 1) - 1;

/// (year, month, day) -> days since 1970-01-01 in the SAS calendar. `m` and
/// `d` are assumed in range; 29 February of a dropped leap year lands on
/// 1 March, so a caller that validates by converting back rejects it.
pub fn daysFromCivil(y: i64, m: i64, d: i64) i64 {
    const g = gregDays(y, m, d);
    const yy = y - @as(i64, @intFromBool(m <= 2));
    return if (yy < 4000) g else g - @divFloor(yy, 4000);
}

/// Days since 1970-01-01 in the SAS calendar -> (year, month, day).
pub fn civilFromDays(z: i64) Civil {
    if (z < first_dropped) return gregCivil(z);
    // k = the dropped leap days up to z: 01MAR(4000j) is Gregorian day - j
    var k: i64 = 1;
    while (gregDays(4000 * (k + 1), 3, 1) - (k + 1) <= z) k += 1;
    return gregCivil(z + k);
}

pub fn sasDate(y: i64, m: i64, d: i64) i64 {
    return daysFromCivil(y, m, d) + sas_epoch_days;
}

pub fn civilFromSas(n: i64) Civil {
    return civilFromDays(n - sas_epoch_days);
}

pub fn daysInMonth(y: i64, m: i64) i64 {
    const next = if (m == 12) daysFromCivil(y + 1, 1, 1) else daysFromCivil(y, m + 1, 1);
    return next - daysFromCivil(y, m, 1);
}

/// Leap year by the plain Gregorian rule, and a SAS day number re-counted on
/// the plain Gregorian calendar. YRDIF and DATDIF on the ACT bases count that
/// way in SAS 9.4 M9 (datdif('01JAN4000'd, '01JAN4001'd, 'act/act') is 366
/// although the dates are 365 apart).
pub fn isLeapGregorian(y: i64) bool {
    return (@mod(y, 4) == 0 and @mod(y, 100) != 0) or @mod(y, 400) == 0;
}

pub fn gregorianDay(n: i64) i64 {
    const z = n - sas_epoch_days;
    if (z < first_dropped) return n;
    var k: i64 = 1;
    while (gregDays(4000 * (k + 1), 3, 1) - (k + 1) <= z) k += 1;
    return n + k;
}

test "SAS calendar: Gregorian, except no 29 February in 4000, 8000, ... (SAS 9.4 M9)" {
    const t = std.testing;
    try t.expectEqual(@as(i64, 0), sasDate(1960, 1, 1));
    try t.expectEqual(@as(i64, 14669), sasDate(2000, 2, 29));
    try t.expectEqual(@as(i64, -138061), sasDate(1582, 1, 1));
    // SAS: mdy(2,28,4000) = 745153, mdy(3,1,4000) = 745154, mdy(12,31,4000) = 745459
    try t.expectEqual(@as(i64, 745153), sasDate(4000, 2, 28));
    try t.expectEqual(@as(i64, 745154), sasDate(4000, 3, 1));
    try t.expectEqual(@as(i64, 745459), sasDate(4000, 12, 31));
    try t.expectEqual(@as(i64, 891250), sasDate(4400, 2, 29)); // 4400 is a leap year
    try t.expectEqual(@as(i64, 2206123), sasDate(8000, 3, 1));
    try t.expectEqual(@as(i64, 3667092), sasDate(12000, 3, 1));
    try t.expectEqual(@as(i64, 5128061), sasDate(16000, 3, 1));
    try t.expectEqual(@as(i64, 6589030), sasDate(20000, 3, 1));
    try t.expectEqual(@as(i64, 6589335), sasDate(20000, 12, 31));
    try t.expect(!isLeap(4000) and !isLeap(8000) and !isLeap(1900) and isLeap(2000) and isLeap(4400) and isLeap(4004));
    try t.expectEqual(@as(i64, 28), daysInMonth(4000, 2));
    try t.expectEqual(@as(i64, 29), daysInMonth(2000, 2));
    // every day converts back, across each dropped leap day and the range ends
    const spans = [_][2]i64{ .{ -138061, -137000 }, .{ 744000, 746000 }, .{ 2205000, 2207000 }, .{ 3666000, 3668000 }, .{ 5127000, 5129000 }, .{ 6588000, 6589335 } };
    for (spans) |sp| {
        var n = sp[0];
        var prev = civilFromSas(n - 1);
        while (n <= sp[1]) : (n += 1) {
            const c = civilFromSas(n);
            try t.expectEqual(n, sasDate(c.y, c.m, c.d));
            try t.expect(!(c.y == prev.y and c.m == prev.m and c.d == prev.d));
            try t.expect(!(c.m == 2 and c.d == 29 and @mod(c.y, 4000) == 0));
            prev = c;
        }
    }
    try t.expectEqual(@as(i64, 745154 + 1), gregorianDay(745154));
    try t.expectEqual(@as(i64, 745153), gregorianDay(745153));
    try t.expectEqual(@as(i64, 6589340), gregorianDay(6589335));
    const c = civilFromSas(745154);
    try t.expectEqual(@as(i64, 3), c.m);
    try t.expectEqual(@as(i64, 1), c.d);
}
