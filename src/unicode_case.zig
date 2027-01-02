//! Case mapping for UTF-8 text. The opensas session encoding is UTF-8
//! (docs/decisions.md D-038), so UPCASE, LOWCASE, PROPCASE, `$UPCASE.` and
//! `%UPCASE`/`%LOWCASE` change the case of non-ASCII letters too. Zig's std has
//! no Unicode case tables; the two tables below are the complete set of
//! mappings real SAS 9.4 M9 (UTF-8 session, Linux) applies: a DATA step ran
//! UPCASE and LOWCASE over every code point U+0080..U+10FFFF and printed each
//! one that changed (1,295 upper, 1,278 lower; highest U+1E943). They are the
//! one-to-one mappings of an older Unicode: no `ß` → `SS`, no final sigma, no
//! Georgian Mtavruli. tests/corpus/session_utf8_case_table.sas re-runs the scan.
//!
//! SAS names (variables, data sets, macros) are NOT folded here: they stay
//! ASCII case-insensitive (`std.ascii`).
//!
//! Layers, lowest first — a new caller (KUPCASE, KLOWCASE, ...) picks the one
//! whose length rule matches what SAS does for that function:
//!   `toUpper`/`toLower`/`toTitle`  one code point
//!   `decode`                       one character of a byte string
//!   `mapAlloc`                     whole string, result as long as it needs
//!   `mapInto`                      whole string into exactly `n` bytes, the
//!                                  UPCASE/LOWCASE rule
//!   `propcase`                     PROPCASE
//!
//! ponytail: a byte that is not valid UTF-8 passes through unchanged, one byte
//! at a time. SAS replaces it with U+FFFD, drops what no longer fits, and
//! stops at 0xFF (`upcase('C3A9FFC3A9'x)` is `C389` and three blanks;
//! `propcase('E962'x)` ends the step with an exception). Not reproduced: it
//! destroys data that opensas can keep.

const std = @import("std");

pub const Case = enum { upper, lower };

/// `lo`, `hi`, `delta`, `step`: every code point `lo + k*step <= hi` maps to
/// itself plus `delta`. Sorted by `lo`; ranges do not overlap.
const Range = [4]i32;

const upper_ranges = [_]Range{
    .{ 0x00B5, 0x00B5, 743, 1 },    .{ 0x00E0, 0x00F6, -32, 1 },    .{ 0x00F8, 0x00FE, -32, 1 },
    .{ 0x00FF, 0x00FF, 121, 1 },    .{ 0x0101, 0x012F, -1, 2 },     .{ 0x0131, 0x0131, -232, 1 },
    .{ 0x0133, 0x0137, -1, 2 },     .{ 0x013A, 0x0148, -1, 2 },     .{ 0x014B, 0x0177, -1, 2 },
    .{ 0x017A, 0x017E, -1, 2 },     .{ 0x017F, 0x017F, -300, 1 },   .{ 0x0180, 0x0180, 195, 1 },
    .{ 0x0183, 0x0185, -1, 2 },     .{ 0x0188, 0x0188, -1, 1 },     .{ 0x018C, 0x018C, -1, 1 },
    .{ 0x0192, 0x0192, -1, 1 },     .{ 0x0195, 0x0195, 97, 1 },     .{ 0x0199, 0x0199, -1, 1 },
    .{ 0x019A, 0x019A, 163, 1 },    .{ 0x019E, 0x019E, 130, 1 },    .{ 0x01A1, 0x01A5, -1, 2 },
    .{ 0x01A8, 0x01A8, -1, 1 },     .{ 0x01AD, 0x01AD, -1, 1 },     .{ 0x01B0, 0x01B0, -1, 1 },
    .{ 0x01B4, 0x01B6, -1, 2 },     .{ 0x01B9, 0x01B9, -1, 1 },     .{ 0x01BD, 0x01BD, -1, 1 },
    .{ 0x01BF, 0x01BF, 56, 1 },     .{ 0x01C5, 0x01C5, -1, 1 },     .{ 0x01C6, 0x01C6, -2, 1 },
    .{ 0x01C8, 0x01C8, -1, 1 },     .{ 0x01C9, 0x01C9, -2, 1 },     .{ 0x01CB, 0x01CB, -1, 1 },
    .{ 0x01CC, 0x01CC, -2, 1 },     .{ 0x01CE, 0x01DC, -1, 2 },     .{ 0x01DD, 0x01DD, -79, 1 },
    .{ 0x01DF, 0x01EF, -1, 2 },     .{ 0x01F2, 0x01F2, -1, 1 },     .{ 0x01F3, 0x01F3, -2, 1 },
    .{ 0x01F5, 0x01F5, -1, 1 },     .{ 0x01F9, 0x021F, -1, 2 },     .{ 0x0223, 0x0233, -1, 2 },
    .{ 0x023C, 0x023C, -1, 1 },     .{ 0x023F, 0x0240, 10815, 1 },  .{ 0x0242, 0x0242, -1, 1 },
    .{ 0x0247, 0x024F, -1, 2 },     .{ 0x0250, 0x0250, 10783, 1 },  .{ 0x0251, 0x0251, 10780, 1 },
    .{ 0x0252, 0x0252, 10782, 1 },  .{ 0x0253, 0x0253, -210, 1 },   .{ 0x0254, 0x0254, -206, 1 },
    .{ 0x0256, 0x0257, -205, 1 },   .{ 0x0259, 0x0259, -202, 1 },   .{ 0x025B, 0x025B, -203, 1 },
    .{ 0x025C, 0x025C, 42319, 1 },  .{ 0x0260, 0x0260, -205, 1 },   .{ 0x0261, 0x0261, 42315, 1 },
    .{ 0x0263, 0x0263, -207, 1 },   .{ 0x0265, 0x0265, 42280, 1 },  .{ 0x0266, 0x0266, 42308, 1 },
    .{ 0x0268, 0x0268, -209, 1 },   .{ 0x0269, 0x0269, -211, 1 },   .{ 0x026A, 0x026A, 42308, 1 },
    .{ 0x026B, 0x026B, 10743, 1 },  .{ 0x026C, 0x026C, 42305, 1 },  .{ 0x026F, 0x026F, -211, 1 },
    .{ 0x0271, 0x0271, 10749, 1 },  .{ 0x0272, 0x0272, -213, 1 },   .{ 0x0275, 0x0275, -214, 1 },
    .{ 0x027D, 0x027D, 10727, 1 },  .{ 0x0280, 0x0280, -218, 1 },   .{ 0x0283, 0x0283, -218, 1 },
    .{ 0x0287, 0x0287, 42282, 1 },  .{ 0x0288, 0x0288, -218, 1 },   .{ 0x0289, 0x0289, -69, 1 },
    .{ 0x028A, 0x028B, -217, 1 },   .{ 0x028C, 0x028C, -71, 1 },    .{ 0x0292, 0x0292, -219, 1 },
    .{ 0x029D, 0x029D, 42261, 1 },  .{ 0x029E, 0x029E, 42258, 1 },  .{ 0x0345, 0x0345, 84, 1 },
    .{ 0x0371, 0x0373, -1, 2 },     .{ 0x0377, 0x0377, -1, 1 },     .{ 0x037B, 0x037D, 130, 1 },
    .{ 0x03AC, 0x03AC, -38, 1 },    .{ 0x03AD, 0x03AF, -37, 1 },    .{ 0x03B1, 0x03C1, -32, 1 },
    .{ 0x03C2, 0x03C2, -31, 1 },    .{ 0x03C3, 0x03CB, -32, 1 },    .{ 0x03CC, 0x03CC, -64, 1 },
    .{ 0x03CD, 0x03CE, -63, 1 },    .{ 0x03D0, 0x03D0, -62, 1 },    .{ 0x03D1, 0x03D1, -57, 1 },
    .{ 0x03D5, 0x03D5, -47, 1 },    .{ 0x03D6, 0x03D6, -54, 1 },    .{ 0x03D7, 0x03D7, -8, 1 },
    .{ 0x03D9, 0x03EF, -1, 2 },     .{ 0x03F0, 0x03F0, -86, 1 },    .{ 0x03F1, 0x03F1, -80, 1 },
    .{ 0x03F2, 0x03F2, 7, 1 },      .{ 0x03F3, 0x03F3, -116, 1 },   .{ 0x03F5, 0x03F5, -96, 1 },
    .{ 0x03F8, 0x03F8, -1, 1 },     .{ 0x03FB, 0x03FB, -1, 1 },     .{ 0x0430, 0x044F, -32, 1 },
    .{ 0x0450, 0x045F, -80, 1 },    .{ 0x0461, 0x0481, -1, 2 },     .{ 0x048B, 0x04BF, -1, 2 },
    .{ 0x04C2, 0x04CE, -1, 2 },     .{ 0x04CF, 0x04CF, -15, 1 },    .{ 0x04D1, 0x052F, -1, 2 },
    .{ 0x0561, 0x0586, -48, 1 },    .{ 0x13F8, 0x13FD, -8, 1 },     .{ 0x1C80, 0x1C80, -6254, 1 },
    .{ 0x1C81, 0x1C81, -6253, 1 },  .{ 0x1C82, 0x1C82, -6244, 1 },  .{ 0x1C83, 0x1C84, -6242, 1 },
    .{ 0x1C85, 0x1C85, -6243, 1 },  .{ 0x1C86, 0x1C86, -6236, 1 },  .{ 0x1C87, 0x1C87, -6181, 1 },
    .{ 0x1C88, 0x1C88, 35266, 1 },  .{ 0x1D79, 0x1D79, 35332, 1 },  .{ 0x1D7D, 0x1D7D, 3814, 1 },
    .{ 0x1E01, 0x1E95, -1, 2 },     .{ 0x1E9B, 0x1E9B, -59, 1 },    .{ 0x1EA1, 0x1EFF, -1, 2 },
    .{ 0x1F00, 0x1F07, 8, 1 },      .{ 0x1F10, 0x1F15, 8, 1 },      .{ 0x1F20, 0x1F27, 8, 1 },
    .{ 0x1F30, 0x1F37, 8, 1 },      .{ 0x1F40, 0x1F45, 8, 1 },      .{ 0x1F51, 0x1F57, 8, 2 },
    .{ 0x1F60, 0x1F67, 8, 1 },      .{ 0x1F70, 0x1F71, 74, 1 },     .{ 0x1F72, 0x1F75, 86, 1 },
    .{ 0x1F76, 0x1F77, 100, 1 },    .{ 0x1F78, 0x1F79, 128, 1 },    .{ 0x1F7A, 0x1F7B, 112, 1 },
    .{ 0x1F7C, 0x1F7D, 126, 1 },    .{ 0x1F80, 0x1F87, 8, 1 },      .{ 0x1F90, 0x1F97, 8, 1 },
    .{ 0x1FA0, 0x1FA7, 8, 1 },      .{ 0x1FB0, 0x1FB1, 8, 1 },      .{ 0x1FB3, 0x1FB3, 9, 1 },
    .{ 0x1FBE, 0x1FBE, -7205, 1 },  .{ 0x1FC3, 0x1FC3, 9, 1 },      .{ 0x1FD0, 0x1FD1, 8, 1 },
    .{ 0x1FE0, 0x1FE1, 8, 1 },      .{ 0x1FE5, 0x1FE5, 7, 1 },      .{ 0x1FF3, 0x1FF3, 9, 1 },
    .{ 0x214E, 0x214E, -28, 1 },    .{ 0x2170, 0x217F, -16, 1 },    .{ 0x2184, 0x2184, -1, 1 },
    .{ 0x24D0, 0x24E9, -26, 1 },    .{ 0x2C30, 0x2C5E, -48, 1 },    .{ 0x2C61, 0x2C61, -1, 1 },
    .{ 0x2C65, 0x2C65, -10795, 1 }, .{ 0x2C66, 0x2C66, -10792, 1 }, .{ 0x2C68, 0x2C6C, -1, 2 },
    .{ 0x2C73, 0x2C73, -1, 1 },     .{ 0x2C76, 0x2C76, -1, 1 },     .{ 0x2C81, 0x2CE3, -1, 2 },
    .{ 0x2CEC, 0x2CEE, -1, 2 },     .{ 0x2CF3, 0x2CF3, -1, 1 },     .{ 0x2D00, 0x2D25, -7264, 1 },
    .{ 0x2D27, 0x2D27, -7264, 1 },  .{ 0x2D2D, 0x2D2D, -7264, 1 },  .{ 0xA641, 0xA66D, -1, 2 },
    .{ 0xA681, 0xA69B, -1, 2 },     .{ 0xA723, 0xA72F, -1, 2 },     .{ 0xA733, 0xA76F, -1, 2 },
    .{ 0xA77A, 0xA77C, -1, 2 },     .{ 0xA77F, 0xA787, -1, 2 },     .{ 0xA78C, 0xA78C, -1, 1 },
    .{ 0xA791, 0xA793, -1, 2 },     .{ 0xA797, 0xA7A9, -1, 2 },     .{ 0xA7B5, 0xA7B7, -1, 2 },
    .{ 0xAB53, 0xAB53, -928, 1 },   .{ 0xAB70, 0xABBF, -38864, 1 }, .{ 0xFF41, 0xFF5A, -32, 1 },
    .{ 0x10428, 0x1044F, -40, 1 },  .{ 0x104D8, 0x104FB, -40, 1 },  .{ 0x10CC0, 0x10CF2, -64, 1 },
    .{ 0x118C0, 0x118DF, -32, 1 },  .{ 0x1E922, 0x1E943, -34, 1 },
};

const lower_ranges = [_]Range{
    .{ 0x00C0, 0x00D6, 32, 1 },     .{ 0x00D8, 0x00DE, 32, 1 },     .{ 0x0100, 0x012E, 1, 2 },
    .{ 0x0130, 0x0130, -199, 1 },   .{ 0x0132, 0x0136, 1, 2 },      .{ 0x0139, 0x0147, 1, 2 },
    .{ 0x014A, 0x0176, 1, 2 },      .{ 0x0178, 0x0178, -121, 1 },   .{ 0x0179, 0x017D, 1, 2 },
    .{ 0x0181, 0x0181, 210, 1 },    .{ 0x0182, 0x0184, 1, 2 },      .{ 0x0186, 0x0186, 206, 1 },
    .{ 0x0187, 0x0187, 1, 1 },      .{ 0x0189, 0x018A, 205, 1 },    .{ 0x018B, 0x018B, 1, 1 },
    .{ 0x018E, 0x018E, 79, 1 },     .{ 0x018F, 0x018F, 202, 1 },    .{ 0x0190, 0x0190, 203, 1 },
    .{ 0x0191, 0x0191, 1, 1 },      .{ 0x0193, 0x0193, 205, 1 },    .{ 0x0194, 0x0194, 207, 1 },
    .{ 0x0196, 0x0196, 211, 1 },    .{ 0x0197, 0x0197, 209, 1 },    .{ 0x0198, 0x0198, 1, 1 },
    .{ 0x019C, 0x019C, 211, 1 },    .{ 0x019D, 0x019D, 213, 1 },    .{ 0x019F, 0x019F, 214, 1 },
    .{ 0x01A0, 0x01A4, 1, 2 },      .{ 0x01A6, 0x01A6, 218, 1 },    .{ 0x01A7, 0x01A7, 1, 1 },
    .{ 0x01A9, 0x01A9, 218, 1 },    .{ 0x01AC, 0x01AC, 1, 1 },      .{ 0x01AE, 0x01AE, 218, 1 },
    .{ 0x01AF, 0x01AF, 1, 1 },      .{ 0x01B1, 0x01B2, 217, 1 },    .{ 0x01B3, 0x01B5, 1, 2 },
    .{ 0x01B7, 0x01B7, 219, 1 },    .{ 0x01B8, 0x01B8, 1, 1 },      .{ 0x01BC, 0x01BC, 1, 1 },
    .{ 0x01C4, 0x01C4, 2, 1 },      .{ 0x01C5, 0x01C5, 1, 1 },      .{ 0x01C7, 0x01C7, 2, 1 },
    .{ 0x01C8, 0x01C8, 1, 1 },      .{ 0x01CA, 0x01CA, 2, 1 },      .{ 0x01CB, 0x01DB, 1, 2 },
    .{ 0x01DE, 0x01EE, 1, 2 },      .{ 0x01F1, 0x01F1, 2, 1 },      .{ 0x01F2, 0x01F4, 1, 2 },
    .{ 0x01F6, 0x01F6, -97, 1 },    .{ 0x01F7, 0x01F7, -56, 1 },    .{ 0x01F8, 0x021E, 1, 2 },
    .{ 0x0220, 0x0220, -130, 1 },   .{ 0x0222, 0x0232, 1, 2 },      .{ 0x023A, 0x023A, 10795, 1 },
    .{ 0x023B, 0x023B, 1, 1 },      .{ 0x023D, 0x023D, -163, 1 },   .{ 0x023E, 0x023E, 10792, 1 },
    .{ 0x0241, 0x0241, 1, 1 },      .{ 0x0243, 0x0243, -195, 1 },   .{ 0x0244, 0x0244, 69, 1 },
    .{ 0x0245, 0x0245, 71, 1 },     .{ 0x0246, 0x024E, 1, 2 },      .{ 0x0370, 0x0372, 1, 2 },
    .{ 0x0376, 0x0376, 1, 1 },      .{ 0x037F, 0x037F, 116, 1 },    .{ 0x0386, 0x0386, 38, 1 },
    .{ 0x0388, 0x038A, 37, 1 },     .{ 0x038C, 0x038C, 64, 1 },     .{ 0x038E, 0x038F, 63, 1 },
    .{ 0x0391, 0x03A1, 32, 1 },     .{ 0x03A3, 0x03AB, 32, 1 },     .{ 0x03CF, 0x03CF, 8, 1 },
    .{ 0x03D8, 0x03EE, 1, 2 },      .{ 0x03F4, 0x03F4, -60, 1 },    .{ 0x03F7, 0x03F7, 1, 1 },
    .{ 0x03F9, 0x03F9, -7, 1 },     .{ 0x03FA, 0x03FA, 1, 1 },      .{ 0x03FD, 0x03FF, -130, 1 },
    .{ 0x0400, 0x040F, 80, 1 },     .{ 0x0410, 0x042F, 32, 1 },     .{ 0x0460, 0x0480, 1, 2 },
    .{ 0x048A, 0x04BE, 1, 2 },      .{ 0x04C0, 0x04C0, 15, 1 },     .{ 0x04C1, 0x04CD, 1, 2 },
    .{ 0x04D0, 0x052E, 1, 2 },      .{ 0x0531, 0x0556, 48, 1 },     .{ 0x10A0, 0x10C5, 7264, 1 },
    .{ 0x10C7, 0x10C7, 7264, 1 },   .{ 0x10CD, 0x10CD, 7264, 1 },   .{ 0x13A0, 0x13EF, 38864, 1 },
    .{ 0x13F0, 0x13F5, 8, 1 },      .{ 0x1E00, 0x1E94, 1, 2 },      .{ 0x1E9E, 0x1E9E, -7615, 1 },
    .{ 0x1EA0, 0x1EFE, 1, 2 },      .{ 0x1F08, 0x1F0F, -8, 1 },     .{ 0x1F18, 0x1F1D, -8, 1 },
    .{ 0x1F28, 0x1F2F, -8, 1 },     .{ 0x1F38, 0x1F3F, -8, 1 },     .{ 0x1F48, 0x1F4D, -8, 1 },
    .{ 0x1F59, 0x1F5F, -8, 2 },     .{ 0x1F68, 0x1F6F, -8, 1 },     .{ 0x1F88, 0x1F8F, -8, 1 },
    .{ 0x1F98, 0x1F9F, -8, 1 },     .{ 0x1FA8, 0x1FAF, -8, 1 },     .{ 0x1FB8, 0x1FB9, -8, 1 },
    .{ 0x1FBA, 0x1FBB, -74, 1 },    .{ 0x1FBC, 0x1FBC, -9, 1 },     .{ 0x1FC8, 0x1FCB, -86, 1 },
    .{ 0x1FCC, 0x1FCC, -9, 1 },     .{ 0x1FD8, 0x1FD9, -8, 1 },     .{ 0x1FDA, 0x1FDB, -100, 1 },
    .{ 0x1FE8, 0x1FE9, -8, 1 },     .{ 0x1FEA, 0x1FEB, -112, 1 },   .{ 0x1FEC, 0x1FEC, -7, 1 },
    .{ 0x1FF8, 0x1FF9, -128, 1 },   .{ 0x1FFA, 0x1FFB, -126, 1 },   .{ 0x1FFC, 0x1FFC, -9, 1 },
    .{ 0x2126, 0x2126, -7517, 1 },  .{ 0x212A, 0x212A, -8383, 1 },  .{ 0x212B, 0x212B, -8262, 1 },
    .{ 0x2132, 0x2132, 28, 1 },     .{ 0x2160, 0x216F, 16, 1 },     .{ 0x2183, 0x2183, 1, 1 },
    .{ 0x24B6, 0x24CF, 26, 1 },     .{ 0x2C00, 0x2C2E, 48, 1 },     .{ 0x2C60, 0x2C60, 1, 1 },
    .{ 0x2C62, 0x2C62, -10743, 1 }, .{ 0x2C63, 0x2C63, -3814, 1 },  .{ 0x2C64, 0x2C64, -10727, 1 },
    .{ 0x2C67, 0x2C6B, 1, 2 },      .{ 0x2C6D, 0x2C6D, -10780, 1 }, .{ 0x2C6E, 0x2C6E, -10749, 1 },
    .{ 0x2C6F, 0x2C6F, -10783, 1 }, .{ 0x2C70, 0x2C70, -10782, 1 }, .{ 0x2C72, 0x2C72, 1, 1 },
    .{ 0x2C75, 0x2C75, 1, 1 },      .{ 0x2C7E, 0x2C7F, -10815, 1 }, .{ 0x2C80, 0x2CE2, 1, 2 },
    .{ 0x2CEB, 0x2CED, 1, 2 },      .{ 0x2CF2, 0x2CF2, 1, 1 },      .{ 0xA640, 0xA66C, 1, 2 },
    .{ 0xA680, 0xA69A, 1, 2 },      .{ 0xA722, 0xA72E, 1, 2 },      .{ 0xA732, 0xA76E, 1, 2 },
    .{ 0xA779, 0xA77B, 1, 2 },      .{ 0xA77D, 0xA77D, -35332, 1 }, .{ 0xA77E, 0xA786, 1, 2 },
    .{ 0xA78B, 0xA78B, 1, 1 },      .{ 0xA78D, 0xA78D, -42280, 1 }, .{ 0xA790, 0xA792, 1, 2 },
    .{ 0xA796, 0xA7A8, 1, 2 },      .{ 0xA7AA, 0xA7AA, -42308, 1 }, .{ 0xA7AB, 0xA7AB, -42319, 1 },
    .{ 0xA7AC, 0xA7AC, -42315, 1 }, .{ 0xA7AD, 0xA7AD, -42305, 1 }, .{ 0xA7AE, 0xA7AE, -42308, 1 },
    .{ 0xA7B0, 0xA7B0, -42258, 1 }, .{ 0xA7B1, 0xA7B1, -42282, 1 }, .{ 0xA7B2, 0xA7B2, -42261, 1 },
    .{ 0xA7B3, 0xA7B3, 928, 1 },    .{ 0xA7B4, 0xA7B6, 1, 2 },      .{ 0xFF21, 0xFF3A, 32, 1 },
    .{ 0x10400, 0x10427, 40, 1 },   .{ 0x104B0, 0x104D3, 40, 1 },   .{ 0x10C80, 0x10CB2, 64, 1 },
    .{ 0x118A0, 0x118BF, 32, 1 },   .{ 0x1E900, 0x1E921, 34, 1 },
};

fn lookup(table: []const Range, cp: u21) u21 {
    const c: i32 = cp;
    var lo: usize = 0;
    var hi: usize = table.len;
    while (lo < hi) { // first range whose `lo` is above c
        const mid = lo + (hi - lo) / 2;
        if (table[mid][0] <= c) lo = mid + 1 else hi = mid;
    }
    if (lo == 0) return cp;
    const r = table[lo - 1];
    if (c > r[1] or @mod(c - r[0], r[3]) != 0) return cp;
    return @intCast(c + r[2]);
}

pub fn toUpper(cp: u21) u21 {
    if (cp < 0x80) return std.ascii.toUpper(@intCast(cp));
    return lookup(&upper_ranges, cp);
}

pub fn toLower(cp: u21) u21 {
    if (cp < 0x80) return std.ascii.toLower(@intCast(cp));
    return lookup(&lower_ranges, cp);
}

/// The first letter of a PROPCASE word. Same as `toUpper` except for the four
/// Latin digraphs, which have a titlecase form of their own (`ǆ` → `ǅ`).
pub fn toTitle(cp: u21) u21 {
    return switch (cp) {
        0x1C4...0x1C6 => 0x1C5,
        0x1C7...0x1C9 => 0x1C8,
        0x1CA...0x1CC => 0x1CB,
        0x1F1...0x1F3 => 0x1F2,
        else => toUpper(cp),
    };
}

pub const Decoded = struct {
    /// The code point, or the byte itself when `valid` is false.
    cp: u21,
    /// Bytes taken from the input: 1 when `valid` is false.
    len: u3,
    valid: bool,
};

/// The character at the start of `s` (`s.len > 0`). Strict UTF-8: an overlong
/// form, a surrogate, a value above U+10FFFF, a stray continuation byte or a
/// cut-off sequence is one invalid byte.
pub fn decode(s: []const u8) Decoded {
    const bad: Decoded = .{ .cp = s[0], .len = 1, .valid = false };
    if (s[0] < 0x80) return .{ .cp = s[0], .len = 1, .valid = true };
    const n = std.unicode.utf8ByteSequenceLength(s[0]) catch return bad;
    if (n > s.len) return bad;
    const cp = std.unicode.utf8Decode(s[0..n]) catch return bad;
    return .{ .cp = cp, .len = n, .valid = true };
}

/// One character of `s` mapped by `f`, written to `buf`; returns the bytes
/// written. An invalid byte is copied as it is.
fn mapOne(d: Decoded, comptime f: fn (u21) u21, buf: *[4]u8) u3 {
    if (!d.valid) {
        buf[0] = @intCast(d.cp);
        return 1;
    }
    // A table entry is always an encodable code point; the fallback is unreachable in practice.
    return std.unicode.utf8Encode(f(d.cp), buf) catch std.unicode.utf8Encode(d.cp, buf) catch unreachable;
}

fn caseFn(comptime kind: Case) fn (u21) u21 {
    return if (kind == .upper) toUpper else toLower;
}

/// `s` in the other case, as long as it needs to be. A few mappings change
/// the byte length (`ı` C4B1 → `I`, `ɐ` C990 → `Ɐ` E2B1AF).
pub fn mapAlloc(arena: std.mem.Allocator, s: []const u8, comptime kind: Case) error{OutOfMemory}![]u8 {
    var out: std.ArrayList(u8) = .empty;
    try out.ensureTotalCapacity(arena, s.len);
    var i: usize = 0;
    while (i < s.len) {
        const d = decode(s[i..]);
        var buf: [4]u8 = undefined;
        const n = mapOne(d, caseFn(kind), &buf);
        try out.appendSlice(arena, buf[0..n]);
        i += d.len;
    }
    return out.items;
}

/// `s` in the other case in exactly `n` bytes, the way SAS UPCASE and LOWCASE
/// fill a result buffer (for the functions `n` is `s.len`; for `$UPCASEw.` it
/// is `w`). Measured on SAS 9.4 M9 with the mappings that grow by a byte:
///   - whole characters are written while they fit; the first one that does not
///     fit ends the conversion and the rest is blank
///     (`upcase('C990C990'x)` → `E2B1AF20`, `upcase('C3A9C990'x)` → `C3892020`);
///   - trailing blanks of `s` are room like any other
///     (a `$3` variable holding `C990` → `E2B1AF`);
///   - when not even the first character fits, the bytes stay as they were
///     (`upcase('C990'x)` → `C990`). UPCASE counts that from the first non-ASCII
///     byte (`upcase('6162C990'x)` → `4142C990`), LOWCASE from the start of the
///     string (`lowcase('4142C8BA'x)` → `61622020`).
pub fn mapInto(arena: std.mem.Allocator, s: []const u8, n: usize, comptime kind: Case) error{OutOfMemory}![]u8 {
    const out = try arena.alloc(u8, n);
    var i: usize = 0;
    var o: usize = 0;
    if (kind == .upper) {
        while (i < s.len and o < n and s[i] < 0x80) : ({
            i += 1;
            o += 1;
        }) out[o] = std.ascii.toUpper(s[i]);
    }
    const first_i = i;
    const first_o = o;
    var cut = false;
    while (i < s.len) {
        const d = decode(s[i..]);
        var buf: [4]u8 = undefined;
        const len = mapOne(d, caseFn(kind), &buf);
        if (o + len > n) {
            cut = true;
            break;
        }
        @memcpy(out[o..][0..len], buf[0..len]);
        o += len;
        i += d.len;
    }
    if (cut and o == first_o) {
        const k = @min(s.len - first_i, n - first_o);
        @memcpy(out[o..][0..k], s[first_i..][0..k]);
        o += k;
    }
    @memset(out[o..], ' ');
    return out;
}

fn isDelim(delims: []const u8, ch: []const u8) bool {
    var i: usize = 0;
    while (i < delims.len) {
        const d = decode(delims[i..]);
        if (std.mem.eql(u8, delims[i..][0..d.len], ch)) return true;
        i += d.len;
    }
    return false;
}

/// PROPCASE. Measured on SAS 9.4 M9: the string is lowercased first, then the
/// first character of each word is titlecased. A delimiter is a whole
/// character and is compared AFTER the lowercasing, so with the delimiter `x`
/// an `X` in the text also ends a word, and a delimiter given in upper case
/// never matches (`propcase('aXbxc','x')` → `AxBxC`, with `'X'` → `Axbxc`).
/// The result is as long as it needs to be (`propcase('C990C990'x)` →
/// `E2B1AFC990`, five bytes from four).
pub fn propcase(arena: std.mem.Allocator, s: []const u8, delims: []const u8) error{OutOfMemory}![]u8 {
    var out: std.ArrayList(u8) = .empty;
    try out.ensureTotalCapacity(arena, s.len);
    var word_start = true;
    var i: usize = 0;
    while (i < s.len) {
        const d = decode(s[i..]);
        i += d.len;
        var buf: [4]u8 = undefined;
        const low_len = mapOne(d, toLower, &buf);
        if (isDelim(delims, buf[0..low_len])) {
            try out.appendSlice(arena, buf[0..low_len]);
            word_start = true;
            continue;
        }
        if (word_start and d.valid) {
            const low = decode(buf[0..low_len]);
            const len = mapOne(low, toTitle, &buf);
            try out.appendSlice(arena, buf[0..len]);
        } else try out.appendSlice(arena, buf[0..low_len]);
        word_start = false;
    }
    return out.items;
}

const t = std.testing;

fn expectHex(want_hex: []const u8, got: []const u8) !void {
    var buf: [128]u8 = undefined;
    const want = try std.fmt.hexToBytes(&buf, want_hex);
    try t.expectEqualSlices(u8, want, got);
}

fn hx(comptime hex: []const u8) *const [hex.len / 2]u8 {
    const bytes = comptime blk: {
        var buf: [hex.len / 2]u8 = undefined;
        _ = std.fmt.hexToBytes(&buf, hex) catch unreachable;
        break :blk buf;
    };
    return &bytes;
}

test "FEAT-sessionutf8: the tables are sorted, disjoint and hold SAS's mapping counts" {
    inline for (.{ .{ &upper_ranges, 1295 }, .{ &lower_ranges, 1278 } }) |tc| {
        var count: i32 = 0;
        for (tc[0], 0..) |r, k| {
            try t.expect(r[0] <= r[1] and r[3] >= 1 and @mod(r[1] - r[0], r[3]) == 0);
            if (k > 0) try t.expect(tc[0][k - 1][1] < r[0]);
            count += @divExact(r[1] - r[0], r[3]) + 1;
        }
        try t.expectEqual(@as(i32, tc[1]), count);
    }
}

test "FEAT-sessionutf8: code point mappings measured on SAS 9.4 M9" {
    // Latin-1, Latin Extended-A, Greek, Cyrillic.
    try t.expectEqual(@as(u21, 0xC9), toUpper(0xE9));
    try t.expectEqual(@as(u21, 0xE9), toLower(0xC9));
    try t.expectEqual(@as(u21, 0x100), toUpper(0x101));
    try t.expectEqual(@as(u21, 0x101), toLower(0x100));
    try t.expectEqual(@as(u21, 0x391), toUpper(0x3B1));
    try t.expectEqual(@as(u21, 0x44F), toLower(0x42F));
    try t.expectEqual(@as(u21, 0x410), toUpper(0x430));
    // The awkward ones.
    try t.expectEqual(@as(u21, 0xDF), toUpper(0xDF)); // ß stays
    try t.expectEqual(@as(u21, 0xDF), toLower(0x1E9E)); // ẞ → ß
    try t.expectEqual(@as(u21, 0x178), toUpper(0xFF)); // ÿ → Ÿ
    try t.expectEqual(@as(u21, 0xFF), toLower(0x178));
    try t.expectEqual(@as(u21, 0x39C), toUpper(0xB5)); // µ → Greek capital mu
    try t.expectEqual(@as(u21, 0x130), toUpper(0x130)); // İ stays
    try t.expectEqual(@as(u21, 0x69), toLower(0x130)); // İ → i
    try t.expectEqual(@as(u21, 0x49), toUpper(0x131)); // ı → I
    try t.expectEqual(@as(u21, 0x3C3), toLower(0x3A3)); // Σ → σ everywhere
    try t.expectEqual(@as(u21, 0x3A3), toUpper(0x3C2)); // ς → Σ
    try t.expectEqual(@as(u21, 0x10D0), toUpper(0x10D0)); // Georgian: no Mtavruli
    try t.expectEqual(@as(u21, 0xD7), toUpper(0xD7)); // × and ÷ are not letters
    try t.expectEqual(@as(u21, 0xF7), toUpper(0xF7));
    try t.expectEqual(@as(u21, 0x1C5), toTitle(0x1C6));
    try t.expectEqual(@as(u21, 0x1C4), toUpper(0x1C6));
    try t.expectEqual(@as(u21, 0x10FFFF), toUpper(0x10FFFF));
}

test "FEAT-sessionutf8: mapInto follows SAS UPCASE/LOWCASE, growth included" {
    var arena_state = std.heap.ArenaAllocator.init(t.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const up = struct {
        fn f(al: std.mem.Allocator, comptime h: []const u8) ![]u8 {
            return mapInto(al, hx(h), h.len / 2, .upper);
        }
    }.f;
    const low = struct {
        fn f(al: std.mem.Allocator, comptime h: []const u8) ![]u8 {
            return mapInto(al, hx(h), h.len / 2, .lower);
        }
    }.f;
    try expectHex("C38941", try up(a, "C3A961"));
    try expectHex("C3A961", try low(a, "C38941"));
    try expectHex("C3A9636F6C6520C3BC6E", try low(a, "C389434F4C4520C39C4E"));
    try expectHex("CEB1CF83", try low(a, "CE91CEA3")); // no final sigma
    try expectHex("494120", try up(a, "C4B161")); // shrinks: blank-padded
    // Growth (ɐ C990 → Ɐ E2B1AF, Ⱥ C8BA → ⱥ E2B1A5); each line is a SAS run.
    try expectHex("C990", try up(a, "C990"));
    try expectHex("E2B1AF", try up(a, "C99020"));
    try expectHex("E2B1AF20", try up(a, "C990C990"));
    try expectHex("E2B1AFE2B1AF", try up(a, "C990C9902020"));
    try expectHex("C3892020", try up(a, "C3A9C990"));
    try expectHex("E2B1AF20", try up(a, "C990C3A9"));
    try expectHex("41C990", try up(a, "61C990"));
    try expectHex("4142C990", try up(a, "6162C990"));
    try expectHex("41E2B1AF42", try up(a, "61C9906220"));
    try expectHex("C389412020", try up(a, "C3A961C990"));
    try expectHex("E2B1AF2020", try up(a, "C990C99061"));
    try expectHex("E2B1AF41", try up(a, "C9906162"));
    try expectHex("C8BA", try low(a, "C8BA"));
    try expectHex("61622020", try low(a, "4142C8BA"));
    try expectHex("61E2B1A5", try low(a, "41C8BA42"));
    try expectHex("E2B1A520", try low(a, "C8BAC8BA"));
    // `$UPCASEw.`: the buffer is the width.
    try expectHex("C38920", try mapInto(a, hx("C3A9C3A9"), 3, .upper));
    try expectHex("E2B1AF", try mapInto(a, hx("C990"), 3, .upper));
    try expectHex("C990", try mapInto(a, hx("C990"), 2, .upper));
    try expectHex("", try mapInto(a, hx("C3A9"), 0, .upper));
}

test "FEAT-sessionutf8: invalid UTF-8 passes through unchanged" {
    var arena_state = std.heap.ArenaAllocator.init(t.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    // Cut-off lead, Latin-1 byte, stray continuation, overlong, surrogate,
    // above U+10FFFF, 0xFF: the ASCII and the valid characters around still map.
    inline for (.{
        .{ "61C3", "41C3" },                 .{ "E961", "E941" },
        .{ "A9C3A961", "A9C38941" },         .{ "C0A161", "C0A141" },
        .{ "EDA08061C3A9", "EDA08041C389" }, .{ "F4908080C3A9", "F4908080C389" },
        .{ "FF61C3A9", "FF41C389" },         .{ "C3C3A9", "C3C389" },
        .{ "E282C3A9", "E282C389" },         .{ "F09F", "F09F" },
    }) |tc| {
        try expectHex(tc[1], try mapInto(a, hx(tc[0]), tc[0].len / 2, .upper));
        try expectHex(tc[1], try mapAlloc(a, hx(tc[0]), .upper));
    }
    try expectHex("E962", try propcase(a, hx("E962"), " "));
    // Every byte value alone and every pair: no panic, same length.
    var b: [2]u8 = undefined;
    for (0..256) |x| for (0..256) |y| {
        b = .{ @intCast(x), @intCast(y) };
        try t.expectEqual(@as(usize, 2), (try mapInto(a, &b, 2, .upper)).len);
        try t.expectEqual(@as(usize, 2), (try mapInto(a, &b, 2, .lower)).len);
        _ = try propcase(a, &b, &b);
        _ = arena_state.reset(.retain_capacity);
    };
}

test "FEAT-sessionutf8: propcase lowercases, then titlecases each word" {
    var arena_state = std.heap.ArenaAllocator.init(t.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const def = " \t/-(.";
    try expectHex("C389636F6C6520C39C6E20C389636F6C65", try propcase(a, hx("C3A9636F6C4520C3BC4E20C389434F4C45"), def));
    try expectHex("41C3A9C3A962", try propcase(a, hx("61C3A9C38962"), def));
    try expectHex("CE91CF83CEB1CF83", try propcase(a, hx("CEB1CEA3CE91CEA3"), def));
    try expectHex("C7852DC785C786", try propcase(a, hx("C7862DC786C786"), def)); // ǆ-ǆǆ → ǅ-ǅǆ
    try expectHex("C39FC39F20C5B8C3BF", try propcase(a, hx("C39FC39F20C3BFC3BF"), def));
    try expectHex("49", try propcase(a, hx("C4B0"), def)); // İ → i → I
    try expectHex("E2B1AFC990", try propcase(a, hx("C990C990"), def));
    try expectHex("C8BAE2B1A5E2B1A5", try propcase(a, hx("C8BAC8BAC8BA"), def));
    // Delimiters are characters, compared after the lowercasing.
    try expectHex("41C3A942C3A943", try propcase(a, hx("61C3A962C38963"), hx("C3A9")));
    try expectHex("41C3A962C3A963", try propcase(a, hx("61C3A962C38963"), hx("C389")));
    try expectHex("C38961C2A0C389C3A9", try propcase(a, hx("C3A961C2A0C3A9C389"), hx("C2A0")));
    try t.expectEqualStrings("AxBxC", try propcase(a, "aXbxc", "x"));
    try t.expectEqualStrings("Axbxc", try propcase(a, "aXbxc", "X"));
}
