//! %SYSFUNC argument typing and evaluation (BUG-sysfuncifc).
//!
//! SAS 9.4 treats each %SYSFUNC argument by the TYPE the
//! function declares for that position:
//!   * a NUMERIC argument is evaluated as a %SYSEVALF expression —
//!     `%sysfunc(ifc(2=2,yes,no))` is `yes`, `%sysfunc(abs(1-3))` is `2`,
//!     `%sysfunc(ifc(a=a and 1<2,y,n))` is `y`; when the expression does not
//!     yield a number SAS logs "ERROR: Argument 1 to function IFC referenced by
//!     the %SYSFUNC or %QSYSFUNC macro function is not a number." and the call
//!     yields `.` (numeric function) or nothing (character function);
//!   * a CHARACTER argument is passed literally — `%sysfunc(ifc(1,2=2,no))` is
//!     `2=2`, `%sysfunc(length(1+1))` is `3`, `%sysfunc(reverse(010))` is `010`;
//!   * an argument of EITHER type (the CAT family) is a number when it
//!     evaluates to one and literal text otherwise — `%sysfunc(cats(1+1,b))` is
//!     `2b`, `%sysfunc(cats(b+1,x))` is `b+1x`, no message.
//! opensas used to hand every non-number through as text, so a numeric argument
//! holding an expression became missing with only a conversion NOTE.
//!
//! ponytail: `signatures` lists the functions whose argument types are known
//! here. A function not listed gets the old behaviour plus evaluation: a
//! number when the text evaluates to one, the literal text otherwise, never
//! the "not a number" ERROR. Add a row when a function needs the exact rule,
//! rather than widening that default (the rules rest on about 200 SAS 9.4
//! calls). %SYSEVALF shares the evaluator (src/macro.zig). A %PUT whose
//! resolution raised an ERROR still writes its line, and a failed %EVAL
//! resolves to nothing, not 0 (replaces NOTE-puttevalpartial). Commas and
//! parentheses inside quotes belong to the argument; quotes written `%'` `%"`
//! or left without a partner by %BQUOTE/%SUPERQ do not pair (macro.zig
//! mask_squote).
//! Check: tests/corpus/macro_sysfunc_*.sas, macro_sysevalf_shared.sas.

const std = @import("std");
const eval = @import("eval.zig");
const functions = @import("functions.zig");
const format = @import("format.zig");
const Value = @import("value.zig").Value;

pub const Kind = enum { char, num, either, unknown };

/// `args`: one letter per position, C(har) N(um) E(ither); the last letter
/// repeats. `ret`: 'C' or 'N', the type of the function's result (decides
/// what a rejected call yields).
const Sig = struct { name: []const u8, args: []const u8, ret: u8 = 'N' };

const signatures = [_]Sig{
    // character handling
    .{ .name = "upcase", .args = "C", .ret = 'C' },    .{ .name = "lowcase", .args = "C", .ret = 'C' },
    .{ .name = "propcase", .args = "C", .ret = 'C' },  .{ .name = "strip", .args = "C", .ret = 'C' },
    .{ .name = "left", .args = "C", .ret = 'C' },      .{ .name = "right", .args = "C", .ret = 'C' },
    .{ .name = "trim", .args = "C", .ret = 'C' },      .{ .name = "trimn", .args = "C", .ret = 'C' },
    .{ .name = "reverse", .args = "C", .ret = 'C' },   .{ .name = "compbl", .args = "C", .ret = 'C' },
    .{ .name = "quote", .args = "C", .ret = 'C' },     .{ .name = "dequote", .args = "C", .ret = 'C' },
    .{ .name = "soundex", .args = "C", .ret = 'C' },   .{ .name = "length", .args = "C" },
    .{ .name = "lengthn", .args = "C" },               .{ .name = "lengthc", .args = "C" },
    .{ .name = "lengthm", .args = "C" },               .{ .name = "substr", .args = "CN", .ret = 'C' },
    .{ .name = "substrn", .args = "CN", .ret = 'C' },  .{ .name = "subpad", .args = "CN", .ret = 'C' },
    .{ .name = "char", .args = "CN", .ret = 'C' },     .{ .name = "first", .args = "C", .ret = 'C' },
    .{ .name = "scan", .args = "CNC", .ret = 'C' },
    .{ .name = "scanq", .args = "CNC", .ret = 'C' },    .{ .name = "index", .args = "C" },
    .{ .name = "indexc", .args = "C" },                .{ .name = "indexw", .args = "C" },
    .{ .name = "find", .args = "CCE" },                .{ .name = "findc", .args = "CCE" },
    .{ .name = "findw", .args = "CCE" },               .{ .name = "count", .args = "C" },
    .{ .name = "countc", .args = "C" },                .{ .name = "countw", .args = "C" },
    .{ .name = "compress", .args = "C", .ret = 'C' },  .{ .name = "translate", .args = "C", .ret = 'C' },
    .{ .name = "tranwrd", .args = "C", .ret = 'C' },   .{ .name = "transtrn", .args = "C", .ret = 'C' },
    .{ .name = "repeat", .args = "CN", .ret = 'C' },   .{ .name = "verify", .args = "C" },
    .{ .name = "rank", .args = "C" },                  .{ .name = "byte", .args = "N", .ret = 'C' },
    .{ .name = "cat", .args = "E", .ret = 'C' },       .{ .name = "cats", .args = "E", .ret = 'C' },
    .{ .name = "catt", .args = "E", .ret = 'C' },      .{ .name = "catx", .args = "CE", .ret = 'C' },
    .{ .name = "catq", .args = "CE", .ret = 'C' },     .{ .name = "coalescec", .args = "C", .ret = 'C' },
    .{ .name = "whichc", .args = "C" },                .{ .name = "compare", .args = "C" },
    .{ .name = "compged", .args = "CCE" },             .{ .name = "complev", .args = "CCE" },
    .{ .name = "spedis", .args = "C" },                .{ .name = "nvalid", .args = "C" },
    .{ .name = "nliteral", .args = "C", .ret = 'C' },  .{ .name = "md5", .args = "C", .ret = 'C' },
    .{ .name = "sha256", .args = "C", .ret = 'C' },    .{ .name = "urlencode", .args = "C", .ret = 'C' },
    .{ .name = "urldecode", .args = "C", .ret = 'C' }, .{ .name = "htmlencode", .args = "C", .ret = 'C' },
    .{ .name = "htmldecode", .args = "C", .ret = 'C' },
    .{ .name = "anyalnum", .args = "CN" },  .{ .name = "anyalpha", .args = "CN" },  .{ .name = "anycntrl", .args = "CN" },
    .{ .name = "anydigit", .args = "CN" },  .{ .name = "anyfirst", .args = "CN" },  .{ .name = "anygraph", .args = "CN" },
    .{ .name = "anylower", .args = "CN" },  .{ .name = "anyname", .args = "CN" },   .{ .name = "anyprint", .args = "CN" },
    .{ .name = "anypunct", .args = "CN" },  .{ .name = "anyspace", .args = "CN" },  .{ .name = "anyupper", .args = "CN" },
    .{ .name = "anyxdigit", .args = "CN" }, .{ .name = "notalnum", .args = "CN" },  .{ .name = "notalpha", .args = "CN" },
    .{ .name = "notcntrl", .args = "CN" },  .{ .name = "notdigit", .args = "CN" },  .{ .name = "notfirst", .args = "CN" },
    .{ .name = "notgraph", .args = "CN" },  .{ .name = "notlower", .args = "CN" },  .{ .name = "notname", .args = "CN" },
    .{ .name = "notprint", .args = "CN" },  .{ .name = "notpunct", .args = "CN" },  .{ .name = "notspace", .args = "CN" },
    .{ .name = "notupper", .args = "CN" },  .{ .name = "notxdigit", .args = "CN" },
    .{ .name = "kindex", .args = "C" },                .{ .name = "kscan", .args = "CNC", .ret = 'C' },
    .{ .name = "ksubstr", .args = "CN", .ret = 'C' },  .{ .name = "kupcase", .args = "C", .ret = 'C' },
    .{ .name = "klowcase", .args = "C", .ret = 'C' },  .{ .name = "ktrim", .args = "C", .ret = 'C' },
    .{ .name = "kleft", .args = "C", .ret = 'C' },     .{ .name = "kright", .args = "C", .ret = 'C' },
    .{ .name = "kreverse", .args = "C", .ret = 'C' },  .{ .name = "kcompress", .args = "C", .ret = 'C' },
    .{ .name = "ktranslate", .args = "C", .ret = 'C' }, .{ .name = "klength", .args = "C" },
    .{ .name = "kcount", .args = "C" },                .{ .name = "kverify", .args = "C" },
    .{ .name = "kcvt", .args = "C", .ret = 'C' },
    .{ .name = "kcompare", .args = "C" },
    // Perl regular expressions
    .{ .name = "prxmatch", .args = "C" },              .{ .name = "prxparse", .args = "C" },
    .{ .name = "prxchange", .args = "CNC", .ret = 'C' }, .{ .name = "prxposn", .args = "NNC", .ret = 'C' },
    // conditional and conversion
    .{ .name = "ifc", .args = "NC", .ret = 'C' },      .{ .name = "ifn", .args = "N" },
    .{ .name = "choosec", .args = "NC", .ret = 'C' },  .{ .name = "choosen", .args = "N" },
    .{ .name = "whichn", .args = "N" },                .{ .name = "coalesce", .args = "N" },
    .{ .name = "putn", .args = "NCN", .ret = 'C' },    .{ .name = "putc", .args = "CCN", .ret = 'C' },
    .{ .name = "inputn", .args = "CCN" },              .{ .name = "inputc", .args = "CCN", .ret = 'C' },
    .{ .name = "missing", .args = "E" },               .{ .name = "cmiss", .args = "E" },
    // macro and environment
    .{ .name = "symget", .args = "C", .ret = 'C' },    .{ .name = "symgetn", .args = "C" },
    .{ .name = "symexist", .args = "C" },              .{ .name = "symlocal", .args = "C" },
    .{ .name = "symglobl", .args = "C" },              .{ .name = "resolve", .args = "C", .ret = 'C' },
    .{ .name = "sysget", .args = "C", .ret = 'C' },    .{ .name = "getoption", .args = "C", .ret = 'C' },
    .{ .name = "sysprod", .args = "C" },               .{ .name = "sysexist", .args = "C" },
    .{ .name = "envlen", .args = "C" },
    // files, libraries and data sets (the DSID family keeps its own
    // "not a number" message in macro.zig sysfuncDispatch: `unknown` position 1)
    .{ .name = "exist", .args = "C" },                 .{ .name = "cexist", .args = "C" },
    .{ .name = "open", .args = "C" },                  .{ .name = "libref", .args = "C" },
    .{ .name = "libname", .args = "C" },               .{ .name = "fileref", .args = "C" },
    .{ .name = "filename", .args = "C" },              .{ .name = "fexist", .args = "C" },
    .{ .name = "fileexist", .args = "C" },             .{ .name = "pathname", .args = "C", .ret = 'C' },
    .{ .name = "dopen", .args = "C" },                 .{ .name = "fopen", .args = "CCNC" },
    .{ .name = "dnum", .args = "N" },                  .{ .name = "dread", .args = "N", .ret = 'C' },
    .{ .name = "dclose", .args = "N" },                .{ .name = "fcopy", .args = "C" },
    .{ .name = "mopen", .args = "NCCNC" },             .{ .name = "fdelete", .args = "C" },
    .{ .name = "rename", .args = "C" },                .{ .name = "dcreate", .args = "C", .ret = 'C' },
    .{ .name = "dsname", .args = "C", .ret = 'C' },    .{ .name = "fput", .args = "NC" },
    .{ .name = "fwrite", .args = "NC" },               .{ .name = "fget", .args = "NCN" },
    .{ .name = "finfo", .args = "NC", .ret = 'C' },    .{ .name = "dinfo", .args = "NC", .ret = 'C' },
    .{ .name = "fsep", .args = "NC" },
    // dates and intervals
    .{ .name = "intnx", .args = "CNNC" },              .{ .name = "intck", .args = "CNNC" },
    .{ .name = "intfit", .args = "NNC", .ret = 'C' },  .{ .name = "intcycle", .args = "CN", .ret = 'C' },
    .{ .name = "intfmt", .args = "C", .ret = 'C' },    .{ .name = "intindex", .args = "CN" },
    .{ .name = "intseas", .args = "CN" },              .{ .name = "intshift", .args = "CN", .ret = 'C' },
    .{ .name = "inttest", .args = "CN" },              .{ .name = "yrdif", .args = "NNC" },
    .{ .name = "datdif", .args = "NNC" },              .{ .name = "week", .args = "NC" },
    .{ .name = "holiday", .args = "CN" },              .{ .name = "nldate", .args = "NC", .ret = 'C' },
    .{ .name = "nltime", .args = "NC", .ret = 'C' },   .{ .name = "nldatm", .args = "NC", .ret = 'C' },
    .{ .name = "mdy", .args = "N" },      .{ .name = "yyq", .args = "N" },      .{ .name = "hms", .args = "N" },
    .{ .name = "dhms", .args = "N" },     .{ .name = "datepart", .args = "N" }, .{ .name = "timepart", .args = "N" },
    .{ .name = "year", .args = "N" },     .{ .name = "month", .args = "N" },    .{ .name = "day", .args = "N" },
    .{ .name = "qtr", .args = "N" },      .{ .name = "weekday", .args = "N" },  .{ .name = "hour", .args = "N" },
    .{ .name = "minute", .args = "N" },   .{ .name = "second", .args = "N" },   .{ .name = "juldate", .args = "N" },
    .{ .name = "juldate7", .args = "N" }, .{ .name = "datejul", .args = "N" },  .{ .name = "nwkdom", .args = "N" },
    // numeric (the one-argument mathematical functions come from
    // functions.unary_math)
    .{ .name = "sum", .args = "N" },      .{ .name = "min", .args = "N" },      .{ .name = "max", .args = "N" },
    .{ .name = "mean", .args = "N" },     .{ .name = "std", .args = "N" },      .{ .name = "var", .args = "N" },
    .{ .name = "range", .args = "N" },    .{ .name = "n", .args = "N" },        .{ .name = "nmiss", .args = "N" },
    .{ .name = "median", .args = "N" },   .{ .name = "mod", .args = "N" },      .{ .name = "modz", .args = "N" },
    .{ .name = "round", .args = "N" },    .{ .name = "rounde", .args = "N" },   .{ .name = "roundz", .args = "N" },
    .{ .name = "sqrt", .args = "N" },     .{ .name = "fact", .args = "N" },     .{ .name = "comb", .args = "N" },
    .{ .name = "perm", .args = "N" },     .{ .name = "band", .args = "N" },     .{ .name = "bor", .args = "N" },
    .{ .name = "bxor", .args = "N" },     .{ .name = "bnot", .args = "N" },     .{ .name = "blshift", .args = "N" },
    .{ .name = "brshift", .args = "N" },  .{ .name = "largest", .args = "N" },  .{ .name = "smallest", .args = "N" },
    .{ .name = "ordinal", .args = "N" },  .{ .name = "gcd", .args = "N" },      .{ .name = "lcm", .args = "N" },
    .{ .name = "constant", .args = "CN" }, .{ .name = "rand", .args = "CN" },   .{ .name = "cdf", .args = "CN" },
    .{ .name = "pdf", .args = "CN" },     .{ .name = "sdf", .args = "CN" },     .{ .name = "logcdf", .args = "CN" },
    .{ .name = "logpdf", .args = "CN" },  .{ .name = "logsdf", .args = "CN" },  .{ .name = "quantile", .args = "CN" },
    .{ .name = "squantile", .args = "CN" }, .{ .name = "finance", .args = "CN" },
    .{ .name = "geodist", .args = "NNNNC" },
};

fn eqi(a: []const u8, b: []const u8) bool {
    return std.ascii.eqlIgnoreCase(a, b);
}

fn find(fname: []const u8) ?Sig {
    for (signatures) |s| if (eqi(s.name, fname)) return s;
    for (functions.unary_math) |u| if (eqi(u.name, fname)) return .{ .name = u.name, .args = "N" };
    return null;
}

/// The declared type of argument `idx` (0-based) of `fname`.
pub fn kindOf(fname: []const u8, idx: usize) Kind {
    const s = find(fname) orelse return .unknown;
    const c = s.args[@min(idx, s.args.len - 1)];
    return switch (c) {
        'C' => .char,
        'N' => .num,
        else => .either,
    };
}

/// True when `fname` is known to return a character value.
pub fn returnsChar(fname: []const u8) bool {
    const s = find(fname) orelse return false;
    return s.ret == 'C';
}

/// Evaluate `text` as SAS %SYSEVALF does. Null when it is not an expression
/// with a numeric result (a character operand outside a comparison, a missing
/// operator, an empty expression). A missing result is NaN.
pub fn evalNumeric(text: []const u8) ?f64 {
    return evaluate(text).value;
}

/// What %SYSEVALF itself needs besides the value: the conditions SAS writes a
/// NOTE for.
pub const Outcome = struct {
    value: ?f64,
    divzero: bool = false, // "Division by zero in %SYSEVALF is invalid."
    missing_op: bool = false, // an arithmetic operation on a missing value
    overflow: bool = false, // "A number has become too large in %SYSEVALF evaluation."
    /// Text is left over where an operator should follow: a `)` without its
    /// `(` (`)`, `a)b`, `(a))`), an operand directly before `(` (`a(b)`) or
    /// after a closed group (`()a`). SAS 9.4 reports "ERROR: Required operator
    /// not found in expression: <text>" for these even where it then reads the
    /// argument as text; `1+`, `(1` and `a b` stay silent.
    required_operator: bool = false,
};

pub fn evaluate(text: []const u8) Outcome {
    var p = Parser{ .s = text };
    const v = p.orE();
    p.ws();
    var out: Outcome = .{ .value = null, .divzero = p.divzero, .missing_op = p.missing_op, .overflow = p.overflow, .required_operator = p.i < p.s.len };
    if (p.bad or p.i < p.s.len) return out;
    out.value = switch (v) {
        .num => |x| x,
        .text => null,
    };
    return out;
}

/// The character operand of a parenthesized expression that is nothing else
/// (`(a)` → `a`, `(a b)` → `a b`, `()` → ``), or null. SAS 9.4 passes such an
/// EITHER-type argument as the operand: `%sysfunc(cats(%str(%(a%))))` is `a`,
/// `%sysfunc(cats(%str(%(%))))` is `.`, `%sysfunc(catx(-,%str(%(a%)),b))` is
/// `a-b`.
pub fn groupedText(text: []const u8) ?[]const u8 {
    const t = std.mem.trim(u8, text, " \t\r\n");
    if (t.len == 0 or t[0] != '(') return null;
    var p = Parser{ .s = t };
    const v = p.orE();
    p.ws();
    if (p.bad or p.i < p.s.len) return null;
    return switch (v) {
        .text => |x| std.mem.trim(u8, x, " \t"),
        .num => null,
    };
}

/// True when `text` is one decimal constant or missing value and nothing
/// else: %SYSEVALF returns such an operand as written (`1e-7`, `005.50`,
/// `5.`, `.a`), while `10x` and date literals are converted.
pub fn isPlainLiteral(text: []const u8) bool {
    const t = std.mem.trim(u8, text, " \t\r\n");
    if (t.len == 0 or t[0] == '\'' or t[0] == '"') return false;
    if (t[t.len - 1] == 'x' or t[t.len - 1] == 'X') return false;
    return literalNumber(t) != null;
}

/// An operand: a number (NaN payload carries a special missing), or the raw
/// text of a character operand (blank-trimmed, quotes kept: SAS compares
/// `"a"='a'` as unequal).
const Operand = union(enum) { num: f64, text: []const u8 };

const Cmp = enum { eq, ne, lt, le, gt, ge };
const Word = enum { and_, or_, not_, in_, eq, ne, lt, le, gt, ge };

fn wordAt(s: []const u8, i: usize) ?struct { w: Word, n: usize } {
    var j = i;
    while (j < s.len and std.ascii.isAlphabetic(s[j])) j += 1;
    if (j < s.len and (std.ascii.isAlphanumeric(s[j]) or s[j] == '_' or s[j] == '.')) return null;
    const names = [_]struct { t: []const u8, w: Word }{
        .{ .t = "and", .w = .and_ }, .{ .t = "or", .w = .or_ }, .{ .t = "not", .w = .not_ }, .{ .t = "in", .w = .in_ },
        .{ .t = "eq", .w = .eq },    .{ .t = "ne", .w = .ne },  .{ .t = "lt", .w = .lt },    .{ .t = "le", .w = .le },
        .{ .t = "gt", .w = .gt },    .{ .t = "ge", .w = .ge },
    };
    for (names) |nm| if (eqi(nm.t, s[i..j])) return .{ .w = nm.w, .n = j - i };
    return null;
}

fn isOpChar(c: u8) bool {
    return switch (c) {
        '+', '-', '*', '/', '=', '<', '>', '^', '~', '&', '|', '(', ')', 0xC2 => true,
        else => false,
    };
}

/// The number a literal operand denotes, or null for character text. Accepts
/// what SAS accepted in the runs: `12`, `1.5`, `.5`, `1e3`, `1d3`, `.` and the
/// special missings, hexadecimal `10x`, and date/time/datetime literals.
fn literalNumber(t: []const u8) ?f64 {
    if (t.len == 0) return null;
    if (std.mem.eql(u8, t, ".")) return std.math.nan(f64);
    if (Value.parseSpecialMissing(t)) |sm| return sm.num;
    if (t[0] == '\'' or t[0] == '"') {
        const close = std.mem.lastIndexOfScalar(u8, t, t[0]) orelse return null;
        if (close == 0) return null;
        const inner = t[1..close];
        const suffix = t[close + 1 ..];
        if (eqi(suffix, "dt")) return eval.datetimeConst(inner);
        if (eqi(suffix, "d")) return eval.dateConst(inner);
        if (eqi(suffix, "t")) return eval.timeConst(inner);
        return null;
    }
    if (!std.ascii.isDigit(t[0]) and t[0] != '.') return null;
    if (t.len > 1 and (t[t.len - 1] == 'x' or t[t.len - 1] == 'X')) {
        const v = std.fmt.parseInt(u64, t[0 .. t.len - 1], 16) catch return null;
        return @floatFromInt(v);
    }
    // digits [. digits] [ (e|d) [sign] digits ]
    var buf: [64]u8 = undefined;
    if (t.len > buf.len) return null;
    var i: usize = 0;
    var digits: usize = 0;
    while (i < t.len and std.ascii.isDigit(t[i])) : (i += 1) digits += 1;
    if (i < t.len and t[i] == '.') {
        i += 1;
        while (i < t.len and std.ascii.isDigit(t[i])) : (i += 1) digits += 1;
    }
    if (digits == 0) return null;
    @memcpy(buf[0..t.len], t);
    if (i < t.len) {
        if (std.ascii.toLower(t[i]) != 'e' and std.ascii.toLower(t[i]) != 'd') return null;
        buf[i] = 'e';
        i += 1;
        if (i < t.len and (t[i] == '+' or t[i] == '-')) i += 1;
        const es = i;
        while (i < t.len and std.ascii.isDigit(t[i])) i += 1;
        if (i == es or i < t.len) return null;
    }
    return std.fmt.parseFloat(f64, buf[0..t.len]) catch null;
}

/// %SYSEVALF carries the result of each arithmetic operation as text, and
/// that text is the BEST32. rendering: at most 16 characters of a
/// non-integer, cut rather than rounded (format.bestNumW, STAT-BEST-001).
/// SAS runs: `0.1+0.2=0.3`, `4.35*100=435`, `0.7+0.1=0.8` and
/// `1.1*1.1=1.21` are 1; `1/3` is 0.33333333333333 and `2/3`
/// 0.66666666666666, so `1/3*3=1` and `49*(1/49)=1` are 0; `1+1e-14=1` is 0
/// while `1+1e-15=1` and `1+8e-15=1` are 1; `1/3e5` is 3.3333333333333E-6.
pub fn carry(x: f64) f64 {
    if (std.math.isNan(x) or std.math.isInf(x) or x == 0 or x == @trunc(x)) return x;
    var buf: [512]u8 = undefined;
    var fba = std.heap.FixedBufferAllocator.init(&buf);
    const text = format.bestNumW(fba.allocator(), x, 32) catch return x;
    return std.fmt.parseFloat(f64, text) catch x;
}

const Parser = struct {
    s: []const u8,
    i: usize = 0,
    bad: bool = false,
    divzero: bool = false,
    missing_op: bool = false,
    overflow: bool = false,

    /// The result of one arithmetic operation, carried as SAS carries it.
    fn arith(self: *Parser, a: f64, b: f64, r: f64) Operand {
        if (std.math.isNan(a) or std.math.isNan(b)) {
            self.missing_op = true;
            return .{ .num = std.math.nan(f64) };
        }
        if (std.math.isInf(r)) {
            self.overflow = true;
            return .{ .num = std.math.nan(f64) };
        }
        return .{ .num = carry(r) };
    }

    fn ws(self: *Parser) void {
        while (self.i < self.s.len and std.ascii.isWhitespace(self.s[self.i])) self.i += 1;
    }

    fn numOf(self: *Parser, v: Operand) f64 {
        switch (v) {
            .num => |x| return x,
            .text => {
                self.bad = true; // a character operand where a numeric one is required
                return 0;
            },
        }
    }

    fn truth(self: *Parser, v: Operand) bool {
        const x = self.numOf(v);
        return !std.math.isNan(x) and x != 0;
    }

    fn logical(b: bool) Operand {
        return .{ .num = if (b) 1 else 0 };
    }

    fn peekWord(self: *Parser) ?Word {
        self.ws();
        const m = wordAt(self.s, self.i) orelse return null;
        return m.w;
    }

    fn takeWord(self: *Parser) void {
        self.i += wordAt(self.s, self.i).?.n;
    }

    fn orE(self: *Parser) Operand {
        var l = self.andE();
        while (true) {
            self.ws();
            if (self.i < self.s.len and self.s[self.i] == '|') {
                self.i += 1;
            } else if (self.peekWord() == .or_) {
                self.takeWord();
            } else break;
            const r = self.andE();
            const lt = self.truth(l);
            const rt = self.truth(r);
            l = logical(lt or rt);
        }
        return l;
    }

    fn andE(self: *Parser) Operand {
        var l = self.cmpE();
        while (true) {
            self.ws();
            if (self.i < self.s.len and self.s[self.i] == '&') {
                self.i += 1;
            } else if (self.peekWord() == .and_) {
                self.takeWord();
            } else break;
            const r = self.cmpE();
            const lt = self.truth(l);
            const rt = self.truth(r);
            l = logical(lt and rt);
        }
        return l;
    }

    fn cmpOp(self: *Parser) ?Cmp {
        self.ws();
        const s = self.s;
        const i = self.i;
        if (i >= s.len) return null;
        const next_eq = i + 1 < s.len and s[i + 1] == '=';
        switch (s[i]) {
            '=' => {
                self.i += 1;
                return .eq;
            },
            '<' => {
                self.i += if (next_eq) 2 else 1;
                return if (next_eq) .le else .lt;
            },
            '>' => {
                self.i += if (next_eq) 2 else 1;
                return if (next_eq) .ge else .gt;
            },
            '^', '~' => {
                if (!next_eq) return null;
                self.i += 2;
                return .ne;
            },
            0xC2 => {
                if (!(i + 2 < s.len and s[i + 1] == 0xAC and s[i + 2] == '=')) return null;
                self.i += 3;
                return .ne;
            },
            else => {},
        }
        const m = wordAt(s, i) orelse return null;
        const c: Cmp = switch (m.w) {
            .eq => .eq,
            .ne => .ne,
            .lt => .lt,
            .le => .le,
            .gt => .gt,
            .ge => .ge,
            else => return null,
        };
        self.i += m.n;
        return c;
    }

    /// Comparisons chain left to right: `3<2<1` is `(3<2)<1`, 1 in SAS.
    fn cmpE(self: *Parser) Operand {
        var l = self.addE();
        while (self.cmpOp()) |c| {
            const r = self.addE();
            l = logical(compare(l, r, c));
        }
        return l;
    }

    fn compare(l: Operand, r: Operand, c: Cmp) bool {
        const o: std.math.Order = blk: {
            if (l == .num and r == .num) {
                const a = l.num;
                const b = r.num;
                // a missing is below every number; missings order ._ < . < .A
                const am = std.math.isNan(a);
                const bm = std.math.isNan(b);
                if (am and bm) break :blk std.math.order(Value.missingRank(a), Value.missingRank(b));
                if (am) break :blk .lt;
                if (bm) break :blk .gt;
                break :blk std.math.order(a, b);
            }
            var lb: [40]u8 = undefined;
            var rb: [40]u8 = undefined;
            break :blk std.mem.order(u8, textOf(l, &lb), textOf(r, &rb));
        };
        return switch (c) {
            .eq => o == .eq,
            .ne => o != .eq,
            .lt => o == .lt,
            .le => o != .gt,
            .gt => o == .gt,
            .ge => o != .lt,
        };
    }

    /// ponytail: a COMPUTED number compared with character text is rendered in
    /// shortest form; SAS's own rendering there was not probed.
    fn textOf(v: Operand, buf: []u8) []const u8 {
        return switch (v) {
            .text => |t| t,
            .num => |x| if (std.math.isNan(x)) "." else std.fmt.bufPrint(buf, "{d}", .{x}) catch "",
        };
    }

    fn addE(self: *Parser) Operand {
        var l = self.mulE();
        while (true) {
            self.ws();
            if (self.i >= self.s.len) break;
            const c = self.s[self.i];
            if (c != '+' and c != '-') break;
            self.i += 1;
            const r = self.mulE();
            const a = self.numOf(l);
            const b = self.numOf(r);
            l = self.arith(a, b, if (c == '+') a + b else a - b);
        }
        return l;
    }

    fn mulE(self: *Parser) Operand {
        var l = self.unary();
        while (true) {
            self.ws();
            if (self.i >= self.s.len) break;
            const c = self.s[self.i];
            if (c != '*' and c != '/') break;
            if (c == '*' and self.i + 1 < self.s.len and self.s[self.i + 1] == '*') break;
            self.i += 1;
            const r = self.unary();
            const a = self.numOf(l);
            const b = self.numOf(r);
            // division by zero yields a missing value (SAS: `ifc(1/0,y,n,m)` is m)
            if (c == '/' and b == 0 and !std.math.isNan(a)) {
                self.divzero = true;
                l = .{ .num = std.math.nan(f64) };
            } else l = self.arith(a, b, if (c == '*') a * b else a / b);
        }
        return l;
    }

    /// Prefix + - and NOT bind tighter than `*` and looser than `**`
    /// (SAS: `not 0 * 0` is 0, `-2**2` is -4).
    fn unary(self: *Parser) Operand {
        self.ws();
        if (self.i < self.s.len) {
            const c = self.s[self.i];
            if (c == '-' or c == '+') {
                self.i += 1;
                const x = self.numOf(self.unary());
                return .{ .num = if (c == '-') -x else x };
            }
            const sym_not = (c == '^' or c == '~') and !(self.i + 1 < self.s.len and self.s[self.i + 1] == '=');
            if (sym_not) {
                self.i += 1;
                return logical(!self.truth(self.unary()));
            }
            if (self.peekWord() == .not_) {
                self.takeWord();
                return logical(!self.truth(self.unary()));
            }
        }
        const l = self.primary();
        self.ws();
        if (self.i + 1 < self.s.len and self.s[self.i] == '*' and self.s[self.i + 1] == '*') {
            self.i += 2;
            const e = self.numOf(self.unary()); // right-associative; the exponent may be signed
            const base = self.numOf(l);
            return self.arith(base, e, std.math.pow(f64, base, e));
        }
        return l;
    }

    fn primary(self: *Parser) Operand {
        self.ws();
        if (self.i < self.s.len and self.s[self.i] == '(') {
            self.i += 1;
            const v = self.orE();
            self.ws();
            if (self.i < self.s.len and self.s[self.i] == ')') self.i += 1 else self.bad = true;
            return v;
        }
        // An operand runs to the next operator. Blank-separated words stay one
        // character operand (`new york=new york` is 1 in SAS); an operator
        // position with nothing before it is the empty operand (`&e=` with a
        // null &e compares '' with '').
        const start = self.i;
        var end = self.i;
        while (self.i < self.s.len) {
            const c = self.s[self.i];
            if (std.ascii.isWhitespace(c)) {
                self.ws();
                continue;
            }
            if (wordAt(self.s, self.i) != null and (self.i == start or std.ascii.isWhitespace(self.s[self.i - 1]))) break;
            if (c == '\'' or c == '"') {
                const close = std.mem.indexOfScalarPos(u8, self.s, self.i + 1, c) orelse {
                    self.bad = true;
                    self.i = self.s.len;
                    break;
                };
                self.i = close + 1;
                end = self.i;
                continue;
            }
            if (isOpChar(c)) {
                // the sign of an exponent belongs to the number: 1e-3, 2.5D+4
                const run = self.s[start..self.i];
                const exp_sign = (c == '+' or c == '-') and run.len >= 2 and
                    (std.ascii.toLower(run[run.len - 1]) == 'e' or std.ascii.toLower(run[run.len - 1]) == 'd') and
                    literalNumber(run[0 .. run.len - 1]) != null and
                    self.i + 1 < self.s.len and std.ascii.isDigit(self.s[self.i + 1]);
                if (!exp_sign) break;
            }
            self.i += 1;
            end = self.i;
        }
        const t = self.s[start..end];
        if (literalNumber(t)) |x| return .{ .num = x };
        return .{ .text = t };
    }
};

test "BUG-sysfuncifc: %SYSFUNC numeric arguments evaluate as %SYSEVALF expressions" {
    const t = std.testing;
    // Every expected value is from SAS 9.4 runs.
    const one = [_][]const u8{
        "2=2",           "a=a",            "a<b",        "2 gt 1",          "2>1 or 3>4",   "not 0",
        "1.5>1.2",       "10>9",           "1<2<3",      "3<2<1",           ".<1",          "10<9a",
        "2 = 2",         "1.0=1",          "01=1",       "2 eq 2 and (1 lt 2)", "'a'='a'",  "2^=3",
        "1e3>999",       "1>=1",           "1 ge 0",     "2**3=8",          "=",            "x=x",
        " = or 1",       "new york=new york", "abc ne",  "A lt a",          "2=2.0",        "1e1=10",
        "+1=1",          "0.1+0.2=0.3",    "a=a or b=c", "not (a=b)",       "^(a=b)",       "a ^= b",
        "a~=b",          "1 | 0",          "1&1",        ".a=.a",           ".a<1",         "._<.",
        "2 > 1 > 0",     "1 =1= 1",        "\"a b\"=\"a b\"", "1d3=1000",   "1e=1e",        "4.35*100=435",
        "0.7+0.1=0.8",   "3*0.1=0.3",      "1.1*1.1=1.21", "1+1e-15=1",     "not 1 = 0",    "not 1 + 1",
        "1 or 0 and 0",  ".=.",            "not .",      "'01jan2020'd>0",  "abc=abc ",     " abc=abc",
        "1/3=0.33333333333333", "1+8e-15=1",
    };
    for (one) |e| t.expectEqual(@as(?f64, 1), evalNumeric(e)) catch |err| {
        std.debug.print("expected 1: {s}\n", .{e});
        return err;
    };
    const zero = [_][]const u8{
        "2=3",       "a=b",        "2>1 and 3>4", "2 ne 2",   "\"a\"=\"b\"", "a=A",       "5>3>1",
        "a b = a c", "2=two",      "10 lt 9",     "10 lt 9x", "a=a and b=c", "1 & 0",     "\"a\"='a'",
        "abc=ABC",   "ab c=ab  c", "1/3*3=1",     "49*(1/49)=1", "1+1e-14=1", "not 0 * 0", ". and 1",
        ". or 0",    "1/3=0.333333333333333", "1 <= 0", "1 le 0",
    };
    for (zero) |e| t.expectEqual(@as(?f64, 0), evalNumeric(e)) catch |err| {
        std.debug.print("expected 0: {s}\n", .{e});
        return err;
    };
    const bad = [_][]const u8{
        "abc", "", "1 in (1,2)", "a+1", "1 2", "a-b=a-b", "a and 1", "1 and", "1+", "1.5 2", "2 max 3", "0x10", "not a", "(1", "1)",
    };
    for (bad) |e| t.expectEqual(@as(?f64, null), evalNumeric(e)) catch |err| {
        std.debug.print("expected not-a-number: {s}\n", .{e});
        return err;
    };
    try t.expectEqual(@as(?f64, 2), evalNumeric("1+1"));
    try t.expectEqual(@as(?f64, -2), evalNumeric("1-3"));
    try t.expectEqual(@as(?f64, 16), evalNumeric("2*8"));
    try t.expectEqual(@as(?f64, 10), evalNumeric("(1+4)*2"));
    try t.expectEqual(@as(?f64, -3), evalNumeric("- 3"));
    try t.expectEqual(@as(?f64, 16), evalNumeric("10x"));
    try t.expectEqual(@as(?f64, -4), evalNumeric("-2**2"));
    try t.expectEqual(@as(?f64, 512), evalNumeric("2**3**2"));
    try t.expectEqual(@as(?f64, 0.5), evalNumeric("2**-1"));
    try t.expectEqual(@as(?f64, 2), evalNumeric("--2"));
    try t.expectEqual(@as(?f64, 1), evalNumeric("7-2*3"));
    try t.expectEqual(@as(?f64, 0.001), evalNumeric("1e-3"));
    try t.expectEqual(@as(?f64, 21916), evalNumeric("'01jan2020'd+1"));
    try t.expectEqual(@as(?f64, 5), evalNumeric("0-('01jan1960'd-5)"));
    try t.expectEqual(@as(?f64, 0.33333333333333), evalNumeric("1/3"));
    try t.expectEqual(@as(?f64, 0.66666666666666), evalNumeric("2/3"));
    try t.expect(std.math.isNan(evalNumeric("1/0").?));
    try t.expect(std.math.isNan(evalNumeric(".").?));
    try t.expect(std.math.isNan(evalNumeric("1+.").?));

    // BUG-sysfuncescapedparen: leftover text after a complete expression is
    // SAS's "Required operator not found"; other failures are not.
    const req_op = [_][]const u8{ ")", "a)b", "(a))", ")(", "a(b)", "()a", "1)+2", "a ) b", "a=)", "1)" };
    for (req_op) |e| t.expect(evaluate(e).required_operator) catch |err| {
        std.debug.print("expected required-operator: {s}\n", .{e});
        return err;
    };
    const no_req_op = [_][]const u8{ "(", "((a)", "()", "(a)", "1+", "1*", "a b", "(1", "\"a)\"", "'a)'", "1+1", "a=b" };
    for (no_req_op) |e| t.expect(!evaluate(e).required_operator) catch |err| {
        std.debug.print("expected no required-operator: {s}\n", .{e});
        return err;
    };

    try t.expectEqual(Kind.num, kindOf("IFC", 0));
    try t.expectEqual(Kind.char, kindOf("ifc", 1));
    try t.expectEqual(Kind.char, kindOf("ifc", 3));
    try t.expectEqual(Kind.either, kindOf("cats", 5));
    try t.expectEqual(Kind.char, kindOf("catx", 0));
    try t.expectEqual(Kind.num, kindOf("abs", 0));
    try t.expectEqual(Kind.unknown, kindOf("nosuchfunction", 0));
    try t.expect(returnsChar("ifc") and !returnsChar("ifn") and !returnsChar("abs"));
}

test "GAP-sysccmacro: a parenthesized character operand passes as the operand" {
    const t = std.testing;
    try t.expectEqualStrings("a", groupedText("(a)").?);
    try t.expectEqualStrings("a b", groupedText("(a b)").?);
    try t.expectEqualStrings("", groupedText("()").?);
    try t.expectEqualStrings("", groupedText("( )").?);
    try t.expectEqual(@as(?[]const u8, null), groupedText("a"));
    try t.expectEqual(@as(?[]const u8, null), groupedText("(1)"));
    try t.expectEqual(@as(?[]const u8, null), groupedText("()x"));
}
