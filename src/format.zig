//! Format engine — render a `Value` as text under a SAS format spec.
//!
//! A spec is `<$>NAME<w>.<d>`: an optional `$` (char), a name (empty = the
//! plain numeric `w.d` / F format), a width `w`, and decimals `d`. Supported:
//!   w.d        right-justified fixed-point, `d` decimals, width `w`
//!   $w.        char, left-justified, blank-padded / truncated to `w`
//!   COMMAw.d   like w.d with thousands separators
//!   DOLLARw.d  COMMA with a leading `$`
//!   DATEw.     a SAS date (days since 1960-01-01) as ddMMMyy(yy); w≥9 → 4-digit year,
//!                w≥10 → hyphenated dd-MMM-yy(yy)
//!   MMDDYYw.   a SAS date as mm/dd/yy(yy); w≥10 → 4-digit year
//!   DDMMYYw.   a SAS date as dd/mm/yy(yy); w≥10 → 4-digit year
//!   YYMMDDw.   a SAS date as yy(yy)-mm-dd; w≥10 → 4-digit year
//!   WORDDATEw. a SAS date as `Month d, yyyy`
//!   TIMEw.     a SAS time (seconds) as hh:mm:ss
//!   Zw.d       like w.d but left-padded with zeros instead of blanks
//!   PERCENTw.d value×100 with a trailing `%`; negatives wrapped in parentheses
//! Missing numerics render as `.` (right-justified). This is the engine behind
//! the `put` statement/function and the `format` statement (PROC PRINT).
//!
//! ponytail: unknown numeric names (BEST/DOLLAR/…) fall back to plain `w.d`;
//! overflow/too-narrow widths return the natural text rather than SAS's `*`
//! fill — add both when a corpus fixture pins the exact SAS output.

const std = @import("std");
const calendar = @import("calendar.zig");
const assert = std.debug.assert;
const Value = @import("value.zig").Value;
const pdv = @import("pdv.zig"); // sasParseFloat (import cycle is fine — Zig is lazy)
const diag = @import("diag.zig"); // markGap — D-009 §5f documented-name split

const Error = std.mem.Allocator.Error;

pub const Spec = struct {
    name: []const u8 = "", // format name sans `$`/width; "" = plain numeric w.d
    is_char: bool = false, // leading `$`
    w: usize = 0, // width (0 = unspecified)
    d: usize = 0, // decimals
};

// ── User-defined formats (`proc format; value NAME …;`) ──────────────────────
// A VALUE format maps values (or numeric ranges) to display labels. proc.zig
// parses the VALUE statements into this catalog and installs it here; `apply`
// consults it before the built-in renderers, so `put(x, sexf.)` / a PROC PRINT
// column format shows the label. Coded-value → label decode is the single most
// common clinical-SAS idiom (BUG-userformat).

pub const UserFmtEntry = struct {
    lo: f64 = 0, // numeric range low (single value → lo==hi)
    hi: f64 = 0, // numeric range high
    lo_excl: bool = false, // `<n-m` — low endpoint EXCLUDED (BUG-formatexclrange)
    hi_excl: bool = false, // `n-<m` — high endpoint EXCLUDED
    skey: []const u8 = "", // character key (for `$NAME` formats)
    skey_hi: []const u8 = "", // char RANGE high endpoint (`'A'-'C'=`, GAP-fmtcharrange); "" → single exact key
    label: []const u8, // the display label (a PICTURE template when the fmt is_picture)
    nested: bool = false, // label is a NESTED-FORMAT spec (`range=[fmtname w.d]`,
    // BUG-fmtnestlabel): apply resolves it by rendering the value under that spec.
    is_other: bool = false, // the catch-all `OTHER=` entry
    prefix: []const u8 = "", // PICTURE PREFIX= — prepended to the rendered digits
    mult: f64 = 0, // PICTURE MULT= — value multiplier before picturing (0 → 1)
    round: bool = false, // PICTURE `(round)` — round to the last selector instead of truncating
};

pub const UserFmt = struct {
    name: []const u8, // base name, no `$`/width/`.` (compared case-insensitively)
    is_char: bool, // defined as `$NAME` (character keys)
    is_picture: bool = false, // PICTURE format: labels are digit-selector templates
    // FUZZ= factor: a numeric value within `fuzz` of a range's ends matches it
    // (see fuzzCmp). SAS default 1E-12 for numeric/picture formats, 0 for
    // character formats — where it is stored (CNTLOUT round-trip) but never
    // applied: a character key matches exactly.
    fuzz: f64 = default_fuzz,
    entries: []const UserFmtEntry,
    // Format-level widths from a CNTLIN= DEFAULT/MIN/MAX column (0 → computed:
    // DEFAULT the longest label, MIN 1, MAX max(40, DEFAULT)). DEFAULT is the
    // width a width-less reference renders at; MIN/MAX are carried for CNTLOUT=.
    default_w: usize = 0,
    min_w: usize = 0,
    max_w: usize = 0,
};

/// SAS's computed LENGTH of a user format (its DEFAULT unless CNTLIN= set
/// one): the longest label — a PICTURE's template plus PREFIX, a nested
/// `[fmt w.]` label its width w, a width-less nested built-in its default
/// width. At least 1; null when a nested width is unknown.
pub fn userFmtLongest(uf: UserFmt) ?usize {
    var w: usize = 1;
    for (uf.entries) |e| {
        const n = if (e.nested) blk: {
            const sp = parseSpec(e.label);
            if (sp.w != 0) break :blk sp.w;
            break :blk builtinDefaultWidth(sp, null, false) orelse return null;
        } else if (uf.is_picture) pictureEntryWidth(e) else e.label.len;
        w = @max(w, n);
    }
    return w;
}

/// SAS's default FUZZ= for a numeric VALUE/PICTURE format.
pub const default_fuzz: f64 = 1e-12;

// ponytail: a single process-wide catalog — the interpreter runs one program at a
// time; main clears it per program, proc.zig replaces it. Not threaded through
// `apply`'s eight callers, which would be far more churn than the feature needs.
var user_catalog: []const UserFmt = &.{};

// ── Definition-time entry index (PERF-fmtscan) ───────────────────────────────
// Without this, `put(x, $FMT.)` over N rows costs O(N × entries): lookupUserFmt
// scans every entry per call. A controlled-terminology codelist has hundreds–
// thousands of entries, so a real SDTM decode is quadratic. We index each
// format's entries ONCE (at setUserFormats): discrete CHAR → key hashmap, and
// every NUMERIC (VALUE or PICTURE) format → entries sorted by `lo` for SAS's
// fuzzed binary search (PERF-fmtrangescan, BUG-fmtfuzz) — kept only when the
// ranges are provably non-overlapping. Overlapping ranges (only possible from
// a `.sas7bcat` catalog) keep the linear scan. `fmt_index[i]`
// pairs with `user_catalog[i]`; borrowed key/label slices live as long as the
// catalog does, so the index is rebuilt/dropped in lockstep with it.
const FmtIndex = struct {
    char_map: std.StringHashMapUnmanaged(*const UserFmtEntry) = .empty,
    // Numeric MISSING keys (.A=, .=) by NaN bit pattern: a missing value
    // matches only its exact key, never through FUZZ.
    nan_map: std.AutoHashMapUnmanaged(u64, *const UserFmtEntry) = .empty,
    miss_ranges: bool = false, // a missing RANGE key (`.-.Z`) exists: scan for it
    other: ?*const UserFmtEntry = null, // precomputed OTHER= entry (first wins), so a miss is O(1)
    // char: discrete keys only, served by char_map. numeric: `ranges` built
    // (non-overlapping) and served by the fuzzed binary search. false → the
    // linear fallback in lookupUserFmt (char ranges, overlapping numeric
    // ranges, OOM).
    indexed: bool = false,
    // Non-missing numeric entries sorted by (lo,hi), VERIFIED pairwise
    // non-overlapping at build — SAS's own lookup order (see rangeLookup).
    ranges: []const UserFmtEntry = &.{},
};
var fmt_index: []FmtIndex = &.{};
var idx_arena: ?std.heap.ArenaAllocator = null;

/// Install the VALUE-format catalog (proc.zig owns the arena it points into) and
/// (re)build the entry index over it.
pub fn setUserFormats(c: []const UserFmt) void {
    user_catalog = c;
    buildIndex(c);
}

/// Drop any installed formats — main calls this at the start of each program so a
/// previous run's (freed) catalog is never read. Also resets YEARCUTOFF to the SAS
/// default, so an `OPTIONS YEARCUTOFF=` from a prior run doesn't leak.
/// Per-run callers want `resetPerRun` below; this is the catalog half, kept
/// separate because ~20 tests use it purely to drop a catalog they installed.
pub fn clearUserFormats() void {
    user_catalog = &.{};
    if (idx_arena) |*a| a.deinit();
    idx_arena = null;
    fmt_index = &.{};
    user_informats = &.{};
    year_cutoff = 1940;
}

// ── User-defined informats (`proc format; invalue NAME …;`) ──────────────────
// An INVALUE informat maps the text of a field to a value: a number for a
// numeric informat, a character string for a `$NAME` one. proc.zig parses the
// INVALUE statements and installs the catalog here; the INPUT function family
// (functions.zig), the INPUT statement (io.zig) and an SQL INFORMAT= read ask
// `userInformatOf` before the built-in informats. All rules below are real
// SAS 9.4 M9 results (GAP-missingmore).

pub const UserInfEntry = struct {
    is_other: bool = false, // the OTHER= entry
    is_str: bool = false, // a quoted key or 'a'-'c' range; else a numeric range
    skey: []const u8 = "",
    skey_hi: ?[]const u8 = null, // character RANGE high end; null → one exact key
    lo: f64 = 0, // numeric range (NaN → a missing-value key, `.`/`.A`/`._`)
    hi: f64 = 0,
    lo_excl: bool = false,
    hi_excl: bool = false,
    // number / 'label' / _SAME_ / _ERROR_ / [informat] (its spec in `str`)
    res: enum { num, str, same, err, nested } = .num,
    num: f64 = 0,
    str: []const u8 = "",
};

pub const UserInformat = struct {
    name: []const u8, // no `$`, no width (compared case-insensitively)
    is_char: bool, // `$NAME`: the result is a character string
    upcase: bool = false, // (UPCASE): the field is uppercased before the lookup
    just: bool = false, // (JUST): the field is left-aligned before the lookup
    fuzz: f64 = 0, // FUZZ= — SAS's default for an informat is 0
    default_w: usize, // the width a width-less reference reads
    // MIN=/MAX= (0 → SAS's 1 and max(40, DEFAULT)): a reference whose width
    // is outside them is SAS's "Width specified for informat X is invalid".
    min_w: usize = 0,
    max_w: usize = 0,
    length: usize = 0, // CNTLOUT= LENGTH: the longest key (12 with a numeric key), DEFAULT= aside
    notsorted: bool = false, // (NOTSORTED): CNTLOUT= keeps the definition order
    entries: []const UserInfEntry,

    pub fn minW(ui: UserInformat) usize {
        return if (ui.min_w != 0) ui.min_w else 1;
    }
    pub fn maxW(ui: UserInformat) usize {
        return @max(if (ui.max_w != 0) ui.max_w else 40, ui.default_w);
    }
    /// A reference `name<w>.`: w 0 (width-less) or within MIN..MAX.
    pub fn widthOk(ui: UserInformat, w: usize) bool {
        return w == 0 or (w >= ui.minW() and w <= ui.maxW());
    }
};

/// SAS's ERROR 499-185 for an INVALUE informat referenced with a width
/// outside its MIN..MAX: loud like an unknown informat (the run fails), and
/// the caller reads nothing.
pub fn informatWidthInvalid(name: []const u8) void {
    g_fmt_error = true;
    if (@import("builtin").is_test) {
        g_test_last_err = std.fmt.bufPrint(&g_test_err_buf, "Width specified for informat {s} is invalid.", .{name}) catch "informat-width-invalid";
    } else {
        std.debug.print("ERROR: Width specified for informat {s} is invalid.\n", .{name});
    }
}

var user_informats: []const UserInformat = &.{};

pub fn setUserInformats(c: []const UserInformat) void {
    user_informats = c;
}

pub fn userInformats() []const UserInformat {
    return user_informats;
}

/// The INVALUE informat a spec (`iv.`, `$c5.`, `r`) names, or null. The `$`
/// decides the kind: `iv.` and `$iv.` are two informats.
pub fn userInformatOf(spec_text: []const u8) ?*const UserInformat {
    return userInformatTyped(spec_text, false);
}

/// userInformatOf for an INPUT-statement item: the parser takes a leading `$`
/// as the item's TYPE (`c $c1.` arrives as a character item with the informat
/// text "c1."), so `is_char` names the `$` informat with or without it.
pub fn userInformatTyped(spec_text: []const u8, is_char: bool) ?*const UserInformat {
    if (user_informats.len == 0) return null;
    const sp = parseSpec(spec_text);
    if (sp.name.len == 0) return null;
    for (user_informats) |*ui| {
        if (ui.is_char == (sp.is_char or is_char) and eqi(ui.name, sp.name)) return ui;
    }
    return null;
}

/// The width an informat reference reads: its own `w`, else the DEFAULT of
/// the INVALUE informat it names, else 0 (no width known).
pub fn informatWidth(spec_text: []const u8, is_char: bool) usize {
    const w = parseSpec(spec_text).w;
    if (w > 0) return w;
    return if (userInformatTyped(spec_text, is_char)) |ui| ui.default_w else 0;
}

/// What an INVALUE informat made of one field. `invalid` is SAS's invalid
/// data: an `_ERROR_` result, or a `_SAME_` read of text that is no number.
/// The caller reports it (NOTE + _ERROR_=1); `value` is then missing/blank.
/// `nested` is the spec of a `[informat]` result: the caller reads the same
/// field with that informat (its own reader), `value` is not the answer.
pub const UserRead = struct { value: Value, invalid: bool = false, nested: ?[]const u8 = null };

/// Sort rank of a numeric missing for a missing RANGE: `._` < `.` < `.A` … `.Z`.
fn missOrd(x: f64) u8 {
    return Value.missingRank(x);
}

/// Does the numeric value `x` (missing or not) fall in the range lo..hi of a
/// VALUE/INVALUE entry? A missing value matches only a missing key or range,
/// by the missing sort order and never through FUZZ=.
fn numKeyMatches(x: f64, lo: f64, hi: f64, lo_excl: bool, hi_excl: bool, fuzz: f64) bool {
    const xm = std.math.isNan(x);
    const km = std.math.isNan(lo) or std.math.isNan(hi);
    if (xm != km) return false;
    if (xm) {
        if (!(std.math.isNan(lo) and std.math.isNan(hi))) return false;
        const r = missOrd(x);
        if (r < missOrd(lo) or r > missOrd(hi)) return false;
        if (lo_excl and r == missOrd(lo)) return false;
        if (hi_excl and r == missOrd(hi)) return false;
        return true;
    }
    if (x < lo - fuzz or x > hi + fuzz) return false;
    if (lo_excl and x == lo) return false;
    if (hi_excl and x == hi) return false;
    return true;
}

/// The standard numeric read `_SAME_` and a numeric range lookup use: `t` is
/// trimmed and not blank. Null when it is not a number (SAS: invalid data).
fn userPlainNumber(txt: []const u8, d: usize) ?f64 {
    if (std.mem.eql(u8, txt, ".")) return Value.missing.num;
    if (Value.parseSpecialMissing(txt)) |m| return m.num;
    const x = pdv.sasParseFloat(txt) orelse return null;
    if (!std.math.isFinite(x)) return null;
    if (d > 0 and std.mem.indexOfScalar(u8, txt, '.') == null) return x / pow10f(@intCast(d));
    return x;
}

/// Read `field` under the INVALUE informat `ui`. The caller has already cut
/// the field to the width read (the reference's `w` or the informat's
/// DEFAULT for INPUT() and formatted input; the whole token for list input);
/// `d` is the reference's decimal part, used by a numeric `_SAME_`.
///   - (JUST) left-aligns and (UPCASE) uppercases the field for the lookup;
///     the keys are compared as written (a lowercase key never matches under
///     UPCASE). Trailing blanks never count.
///   - A quoted key or 'a'-'c' range compares as text. A numeric range
///     compares the field read as a number; a blank field is the missing `.`.
///   - No entry matches: OTHER= applies; without OTHER= the field is kept, as
///     under `_SAME_`.
///   - `_SAME_`: a numeric informat reads the field as a standard number
///     (text that is no number is invalid data), a `$` informat keeps it.
///   - `_ERROR_`: invalid data.
pub fn readUserInformat(arena: std.mem.Allocator, ui: *const UserInformat, field: []const u8, d: usize) Error!UserRead {
    var f = std.mem.trimEnd(u8, field, " \t");
    if (ui.just) f = std.mem.trimStart(u8, f, " \t");
    const key = if (ui.upcase) try std.ascii.allocUpperString(arena, f) else f;
    const hit: ?UserInfEntry = blk: {
        for (ui.entries) |e| {
            if (e.is_other or !e.is_str) continue;
            const lo = std.mem.trimEnd(u8, e.skey, " ");
            if (e.skey_hi) |hi_raw| {
                const hi = std.mem.trimEnd(u8, hi_raw, " ");
                const ol = std.mem.order(u8, key, lo);
                const oh = std.mem.order(u8, key, hi);
                if (ol == .lt or oh == .gt) continue;
                if (e.lo_excl and ol == .eq) continue;
                if (e.hi_excl and oh == .eq) continue;
                break :blk e;
            } else if (std.mem.eql(u8, key, lo)) break :blk e;
        }
        if (!ui.is_char) {
            const txt = std.mem.trim(u8, key, " \t");
            const x: ?f64 = if (txt.len == 0) Value.missing.num else userPlainNumber(txt, d);
            if (x) |xv| for (ui.entries) |e| {
                if (e.is_other or e.is_str) continue;
                if (numKeyMatches(xv, e.lo, e.hi, e.lo_excl, e.hi_excl, ui.fuzz)) break :blk e;
            };
        }
        for (ui.entries) |e| if (e.is_other) break :blk e;
        break :blk null;
    };
    const res = if (hit) |e| e.res else .same;
    switch (res) {
        .num => return .{ .value = .{ .num = hit.?.num } },
        .str => return .{ .value = .{ .str = hit.?.str } },
        .err => return .{ .value = if (ui.is_char) .{ .str = "" } else Value.missing, .invalid = true },
        .nested => return .{ .value = Value.missing, .nested = hit.?.str },
        .same => {
            if (ui.is_char) return .{ .value = .{ .str = f } };
            const txt = std.mem.trim(u8, f, " \t");
            if (txt.len == 0) return .{ .value = Value.missing };
            if (userPlainNumber(txt, d)) |x| return .{ .value = .{ .num = x } };
            return .{ .value = Value.missing, .invalid = true };
        },
    }
}

test "INVALUE informat read: keys, ranges, OTHER, _SAME_, _ERROR_ (GAP-missingmore)" {
    var arena_state = std.heap.ArenaAllocator.init(t.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    // invalue mix (upcase) 'N/A'=.N 0-100=_same_ .=0 other=_error_;
    const mix: UserInformat = .{ .name = "mix", .is_char = false, .upcase = true, .default_w = 12, .entries = &.{
        .{ .is_str = true, .skey = "N/A", .num = Value.specialMissing('N').num },
        .{ .lo = 0, .hi = 100, .res = .same },
        .{ .lo = Value.missing.num, .hi = Value.missing.num, .num = 0 },
        .{ .is_other = true, .res = .err },
    } };
    try t.expectEqual(@as(u8, 'N'), Value.missingChar((try readUserInformat(a, &mix, "n/a", 0)).value.num));
    try t.expectEqual(@as(f64, 5.5), (try readUserInformat(a, &mix, "5.5 ", 0)).value.num);
    try t.expectEqual(@as(f64, 0), (try readUserInformat(a, &mix, "", 0)).value.num); // blank is `.`
    const bad = try readUserInformat(a, &mix, "150", 0);
    try t.expect(bad.invalid and bad.value.isMissing());
    // invalue nomatch 'a'=1;  — no OTHER: the field is read as a number
    const nm: UserInformat = .{ .name = "nomatch", .is_char = false, .default_w = 1, .entries = &.{.{ .is_str = true, .skey = "a", .num = 1 }} };
    try t.expectEqual(@as(f64, 1), (try readUserInformat(a, &nm, "a", 0)).value.num);
    try t.expectEqual(@as(f64, 12), (try readUserInformat(a, &nm, "12", 0)).value.num);
    try t.expectEqual(@as(f64, 12.34), (try readUserInformat(a, &nm, "1234", 2)).value.num);
    try t.expect((try readUserInformat(a, &nm, "b", 0)).invalid);
    try t.expect(!(try readUserInformat(a, &nm, " ", 0)).invalid);
    // invalue $c 'a'-<'c'='low' other=_same_;
    const c: UserInformat = .{ .name = "c", .is_char = true, .default_w = 3, .entries = &.{
        .{ .is_str = true, .skey = "a", .skey_hi = "c", .hi_excl = true, .res = .str, .str = "low" },
        .{ .is_other = true, .res = .same },
    } };
    try t.expectEqualStrings("low", (try readUserInformat(a, &c, "b", 0)).value.str);
    try t.expectEqualStrings("c", (try readUserInformat(a, &c, "c  ", 0)).value.str);
    // the catalog lookup keys on name and `$`
    setUserInformats(&.{ mix, c });
    defer setUserInformats(&.{});
    try t.expect(userInformatOf("MIX5.") != null);
    try t.expect(userInformatOf("$mix.") == null);
    try t.expectEqual(@as(usize, 3), informatWidth("c.", true));
    try t.expectEqual(@as(usize, 7), informatWidth("$c7.", false));
}

/// BUG-fmterrorneverreset — EVERY run-scoped process-global this file owns,
/// cleared in one place; `main.interpret` calls it at the start of each program.
/// The CLI got this for free from process exit, but `wasm.zig` runs many programs
/// per load, so both flags leaked across programs in a demo session and each leak
/// is silent:
///   - `g_fmt_error` (→ D-009 rc 1): ONE unknown format made EVERY LATER program
///     exit 1, reporting a correct program as failing with no clue why.
///   - `g_nofmterr` (`OPTIONS NOFMTERR`): the same leak with the opposite and
///     WORSE sign — a prior program's NOFMTERR silently SWALLOWED a later
///     program's format error, so invalid SAS came back clean at rc 0.
/// `year_cutoff` was already being reset per run inside `clearUserFormats`, which
/// is the precedent: an OPTIONS-derived global is run-scoped, not session-scoped.
pub fn resetPerRun() void {
    clearUserFormats();
    g_fmt_error = false;
    g_nofmterr = false;
}

/// Build `fmt_index` for `c`. Best-effort: on OOM the whole index is dropped and
/// every format falls back to the linear scan (slower, but correct).
/// Owns its own page-
/// arena rather than threading proc.zig's allocator through setUserFormats.
fn buildIndex(c: []const UserFmt) void {
    if (idx_arena) |*a| a.deinit();
    idx_arena = null;
    fmt_index = &.{};
    if (c.len == 0) return;
    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    const a = arena.allocator();
    const idx = a.alloc(FmtIndex, c.len) catch {
        arena.deinit();
        return;
    };
    for (idx) |*fi| fi.* = .{};
    for (c, 0..) |uf, i| {
        buildOne(a, uf, &idx[i]) catch {
            arena.deinit();
            return;
        };
    }
    idx_arena = arena;
    fmt_index = idx;
}

fn buildOne(a: std.mem.Allocator, uf: UserFmt, fi: *FmtIndex) !void {
    // The maps/pointers reference the catalog's entries (arena-owned) directly —
    // an ENTRY is stored (not just its label) so a nested-format label
    // (`=[fmtname]`) still resolves at apply time (BUG-fmtnestlabel).
    for (uf.entries, 0..) |e, k| if (e.is_other) {
        fi.other = &uf.entries[k]; // first OTHER wins, mirroring the trailing catch-all loop
        break;
    };
    if (uf.is_char) {
        var has_range = false; // char RANGE entries ('A'-'C'=) can't hash — see below
        for (uf.entries, 0..) |e, k| {
            if (e.is_other) continue;
            if (e.skey_hi.len > 0) {
                has_range = true;
                continue;
            }
            const gop = try fi.char_map.getOrPut(a, std.mem.trimEnd(u8, e.skey, " "));
            if (!gop.found_existing) gop.value_ptr.* = &uf.entries[k]; // first match wins
        }
        // A range interleaves with discrete keys in DEFINITION order (first match
        // wins), which a hashmap can't reproduce — such formats keep the linear scan.
        fi.indexed = !has_range;
        return;
    }
    // Numeric (VALUE and PICTURE): missing keys hash by NaN bits; every other
    // entry goes to the sorted range table the fuzzed binary search walks —
    // discrete codes included, since FUZZ makes even `1=` a [1-f,1+f] range.
    for (uf.entries, 0..) |e, k| {
        if (e.is_other or !std.math.isNan(e.lo)) continue;
        if (@as(u64, @bitCast(e.lo)) != @as(u64, @bitCast(e.hi)) or e.lo_excl or e.hi_excl) {
            fi.miss_ranges = true; // served by numEntryFor's scan
            continue;
        }
        const gop = try fi.nan_map.getOrPut(a, @bitCast(e.lo));
        if (!gop.found_existing) gop.value_ptr.* = &uf.entries[k];
    }
    fi.ranges = try sortedRanges(a, uf.entries);
    // An all-OTHER/all-missing format has nothing to search but is still served.
    var n_num: usize = 0;
    for (uf.entries) |e| {
        if (!e.is_other and !std.math.isNan(e.lo) and !std.math.isNan(e.hi)) n_num += 1;
    }
    fi.indexed = fi.ranges.len == n_num;
}

/// The non-OTHER, non-missing entries sorted by (lo,hi) for the binary-search
/// path — or an empty slice when the format must keep the linear scan: any
/// OVERLAP (sorted adjacent pair not provably disjoint; only a `.sas7bcat`
/// catalog format can carry one — PROC FORMAT VALUE/PICTURE/CNTLIN= reject it,
/// proc.zig checkRangeOverlap). Touching endpoints count as disjoint only when
/// an exclusion flag separates them (`0-<5` and `<5-10` share no value); PROC
/// FORMAT sets that flag on the later of two touching ranges, as SAS does.
/// Missing keys live in `nan_map`.
fn sortedRanges(a: std.mem.Allocator, entries: []const UserFmtEntry) ![]const UserFmtEntry {
    var n: usize = 0;
    for (entries) |e| if (!e.is_other and !std.math.isNan(e.lo) and !std.math.isNan(e.hi)) {
        n += 1;
    };
    const s = try a.alloc(UserFmtEntry, n);
    n = 0;
    for (entries) |e| if (!e.is_other and !std.math.isNan(e.lo) and !std.math.isNan(e.hi)) {
        s[n] = e;
        n += 1;
    };
    std.mem.sort(UserFmtEntry, s, {}, struct {
        fn lt(_: void, x: UserFmtEntry, y: UserFmtEntry) bool {
            return if (x.lo != y.lo) x.lo < y.lo else x.hi < y.hi;
        }
    }.lt);
    var i: usize = 0;
    while (i + 1 < s.len) : (i += 1) {
        const p = s[i];
        const c = s[i + 1];
        if (!(p.hi < c.lo or (p.hi == c.lo and (p.hi_excl or c.lo_excl)))) return &.{};
    }
    return s;
}

/// Where `x` sits relative to entry `e` under FUZZ factor `fuzz`: `.eq` a
/// match, `.lt` left of it, `.gt` right of it. SAS 9.4 widens every range to
/// [lo-fuzz, hi+fuzz] (computed in floating point, so `value (fuzz=.2) 2=`
/// matches 2.2) — absolute, not relative to the magnitude, and a negative
/// FUZZ narrows the range. A `<` exclusion removes ONLY the exact endpoint:
/// under `0-<0.3` the value 0.3 misses but 0.3+1E-13 (and 0.1+0.2) match
/// through the fuzz. FUZZ=0 is the exact test.
fn fuzzCmp(e: UserFmtEntry, x: f64, fuzz: f64) std.math.Order {
    if (x < e.lo - fuzz) return .lt;
    if (x > e.hi + fuzz) return .gt;
    if (e.lo_excl and x == e.lo) return .lt;
    if (e.hi_excl and x == e.hi) return .gt;
    return .eq;
}

/// SAS's lookup over a format's sorted ranges: a closed-interval binary search
/// (mid = (lo+hi)/2 over [0, n-1]) whose probes use the fuzzed test, returning
/// the FIRST probed range that matches. When fuzzed ranges overlap (a FUZZ=
/// wider than half the gap between codes) the winner is the probe order's,
/// not the nearest or the exact one: `value (fuzz=.2) 1='A' 1.1='B'` shows
/// 1.1 as A; with codes 1,1.1,…,1.7 the value 1.7 shows as 1.5's label.
/// Null on no match — the caller then applies OTHER=/default.
fn rangeLookup(r: []const UserFmtEntry, x: f64, fuzz: f64) ?UserFmtEntry {
    var lo: isize = 0;
    var hi: isize = @as(isize, @intCast(r.len)) - 1;
    while (lo <= hi) {
        const mid = @divFloor(lo + hi, 2);
        const e = r[@intCast(mid)];
        switch (fuzzCmp(e, x, fuzz)) {
            .eq => return e,
            .lt => hi = mid - 1,
            .gt => lo = mid + 1,
        }
    }
    return null;
}

/// The numeric entry of format `uf` (catalog slot `i`) that `v` matches, OTHER
/// excluded — the caller falls back to OTHER=. A numeric MISSING value matches
/// only its exact missing KEY (bit-equal, so .A finds .A's label and never
/// .B's — NOTE-sas7bcatspecialmiss); `v == .num` keeps a char value's failed
/// numeric parse out of the missing path.
fn numEntryFor(uf: UserFmt, i: usize, v: Value) ?UserFmtEntry {
    const x = valToNum(v);
    const fi: ?*const FmtIndex = if (i < fmt_index.len) &fmt_index[i] else null;
    if (std.math.isNan(x)) {
        if (v != .num) return null;
        if (fi) |f| if (f.indexed) {
            if (f.nan_map.get(@bitCast(x))) |ep| return ep.*;
            if (!f.miss_ranges) return null;
        };
        // An exact missing key, or a missing RANGE (`.-.Z`): by the missing
        // sort order `._` < `.` < `.A` … `.Z`, never through FUZZ=.
        for (uf.entries) |e| {
            if (!e.is_other and std.math.isNan(e.lo) and std.math.isNan(e.hi) and
                numKeyMatches(x, e.lo, e.hi, e.lo_excl, e.hi_excl, 0)) return e;
        }
        return null;
    }
    if (fi) |f| if (f.indexed) return rangeLookup(f.ranges, x, uf.fuzz);
    // Linear fallback (overlapping `.sas7bcat` ranges, or no index): first
    // fuzzed match in definition order.
    // ponytail: SAS rejects overlapping ranges outright (PROC FORMAT here does
    // too); this only keeps such a catalog deterministic.
    for (uf.entries) |e| {
        if (!e.is_other and !std.math.isNan(e.lo) and !std.math.isNan(e.hi) and fuzzCmp(e, x, uf.fuzz) == .eq) return e;
    }
    return null;
}

/// The first year of the 100-year span used to read a 2-digit year (OPTIONS
/// YEARCUTOFF=, default 1940 — SAS 9.4). Two-digit years map into
/// [1940,2039] (39 → 2039, 40 → 1940) in informats, date literals and MDY().
/// BUG-yearcutoff — the caller (main's OPTIONS handler)
/// sets it; date informats in io.zig read it.
var year_cutoff: i64 = 1940;

pub fn setYearCutoff(y: i64) void {
    year_cutoff = y;
}
pub fn yearCutoff() i64 {
    return year_cutoff;
}

/// Expand a 2-digit year `yy` (0–99) into the full year within the YEARCUTOFF span
/// [cutoff, cutoff+99]. A 4-digit `y` (≥100) passes through unchanged.
pub fn expandYear(y: i64) i64 {
    if (y >= 100 or y < 0) return y;
    const century = @divFloor(year_cutoff, 100) * 100;
    const cand = century + y;
    return if (cand < year_cutoff) cand + 100 else cand;
}

/// The current catalog (proc.zig reads it to append across multiple PROC FORMAT
/// steps).
pub fn userFormats() []const UserFmt {
    return user_catalog;
}

/// True when `spec` names an installed VALUE format (regardless of whether a
/// value matches). Lets `apply` tell "defined format, value fell through a range"
/// apart from "unknown format" so the former renders raw instead of failing loud.
fn isUserFmtName(v: Value, spec: Spec) bool {
    if (spec.name.len == 0) return false;
    for (user_catalog) |uf| {
        // Same value-type-aware match as lookupUserFmt (QA-charfmtnodollar): a
        // char-typed format referenced $-lessly on a char value IS this format.
        const type_ok = uf.is_char == spec.is_char or (uf.is_char and !spec.is_char and v == .str);
        if (type_ok and eqi(uf.name, spec.name)) return true;
    }
    return false;
}

/// Default width of a user-defined format = the length of its longest label
/// (GH#63 ISS-fmtdefwidth). SAS uses this when a PUT names the format with no
/// explicit width, so an unmatched CHAR value is truncated to it. Returns 0 when
/// `spec` names no installed format, so a built-in `$.`/`$w.` keeps its own w==0
/// meaning ("value as-is", NOT truncated).
fn userFmtDefaultWidth(v: Value, spec: Spec) usize {
    if (spec.name.len == 0) return 0;
    for (user_catalog) |uf| {
        const type_ok = uf.is_char == spec.is_char or (uf.is_char and !spec.is_char and v == .str);
        if (!type_ok or !eqi(uf.name, spec.name)) continue;
        if (uf.default_w != 0) return uf.default_w; // CNTLIN= DEFAULT
        var maxw: usize = 0;
        for (uf.entries) |e| maxw = @max(maxw, e.label.len);
        return maxw;
    }
    return 0;
}

/// The CNTLIN= DEFAULT of the user format `spec` names (0 when none was set).
fn userFmtSetDefault(v: Value, spec: Spec) usize {
    for (user_catalog) |uf| {
        const type_ok = uf.is_char == spec.is_char or (uf.is_char and !spec.is_char and v == .str);
        if (type_ok and eqi(uf.name, spec.name)) return uf.default_w;
    }
    return 0;
}

/// GAP-charlenunknown: the length SAS 9.4 gives `put(x, fmt.)` with NO width,
/// for the supported formats; null = not
/// recorded. A user format: its longest label (a PICTURE: template plus
/// PREFIX; a nested `[fmt w.]` label: w, 40 for a width-less built-in,
/// unknown for another width-less one). `$`, `$CHAR`,
/// `$UPCASE`: the source length `src_len` (`$.` is an ERROR in the DATA step);
/// `$HEX` twice that; `$QUOTE` source + 2 in the DATA step, the source length
/// in PROC SQL. A numeric format is listed in builtinDefaultWidth only once
/// its width-less rendering HERE is never longer than that width, since PROC
/// SQL truncates to a recorded length (SAS 9.4 M9, DATA step and PROC SQL
/// alike: Z and F 1, OCTAL 3, DTMONYY 5, ROMAN, NLNUM and PERCENTN 6, HEX and
/// BINARY 8, NLMNY and NLMNYI 9, WORDS and WORDF 10, SSN 11, NUMX 12,
/// WORDDATX 18, NLDATE 20, WEEKDATX 29). ponytail: NLDATM (30), NLTIME (20)
/// and FRACT (10) stay unrecorded until their width-less values match SAS.
pub fn putDefaultWidth(spec_text: []const u8, src_len: ?usize, sql: bool) ?usize {
    const spec = parseSpec(spec_text);
    if (spec.w != 0 or spec.d != 0) return null;
    for (user_catalog) |uf| {
        if (spec.name.len == 0 or uf.is_char != spec.is_char or !eqi(uf.name, spec.name)) continue;
        if (uf.default_w != 0) return uf.default_w; // CNTLIN= DEFAULT
        var w: usize = 1;
        for (uf.entries) |e| {
            var n = if (e.nested) parseSpec(e.label).w else if (uf.is_picture) pictureEntryWidth(e) else e.label.len;
            if (e.nested and n == 0) {
                // A width-less nested built-in (`[best.]`, `[date.]`,
                // `[comma.]`) makes the format 40 long (SAS 9.4 M9:
                // lengthc(put(1, f.)) is 40, also beside a shorter label).
                const sp = parseSpec(e.label);
                if (builtinDefaultWidth(sp, null, false) == null and numFmtDefaultWD(sp.name) == null) return null;
                n = 40;
            }
            w = @max(w, n);
        }
        return w;
    }
    return builtinDefaultWidth(spec, src_len, sql);
}

/// putDefaultWidth's built-in arm (no user-catalog lookup).
fn builtinDefaultWidth(spec: Spec, src_len: ?usize, sql: bool) ?usize {
    if (spec.is_char) {
        const n = src_len orelse return null;
        if ((spec.name.len == 0 and sql) or eqi(spec.name, "char") or eqi(spec.name, "upcase")) return n;
        if (eqi(spec.name, "hex")) return 2 * n;
        if (eqi(spec.name, "quote")) return if (sql) n else n + 2;
        return null;
    }
    const table = .{
        .{ 1, .{ "qtr", "weekday", "z", "f" } },
        .{ 2, .{ "day", "month", "hour" } },
        .{ 3, .{ "qtrr", "julday", "octal" } },
        .{ 4, .{ "year", "dtyear" } },
        .{ 5, .{ "monyy", "julian", "hhmm", "mmss", "dtmonyy" } },
        .{ 6, .{ "comma", "commax", "dollar", "dollarx", "percent", "negparen", "euro", "eurox", "pvalue", "yymmn", "yyq", "roman", "nlnum", "percentn" } },
        .{ 7, .{ "date", "dtdate", "yymm", "yymmc", "mmyy", "mmyys" } },
        .{ 8, .{ "time", "tod", "mmddyy", "ddmmyy", "yymmdd", "yymmddb", "yymmddd", "yymmddn", "yymmdds", "mmddyyb", "mmddyyc", "mmddyyd", "mmddyyn", "mmddyyp", "mmddyys", "ddmmyyb", "ddmmyyc", "ddmmyyd", "ddmmyyn", "ddmmyyp", "ddmmyys", "e8601tm", "b8601tm", "hex", "binary" } },
        .{ 9, .{ "monname", "downame", "nlmny", "nlmnyi" } },
        .{ 10, .{ "e8601da", "e8601dn", "b8601da", "nengo", "words", "wordf" } },
        .{ 11, .{ "timeampm", "ssn" } },
        .{ 12, .{ "best", "d", "e", "numx" } },
        .{ 16, .{"datetime"} },
        .{ 18, .{ "worddate", "worddatx" } },
        .{ 19, .{ "e8601dt", "b8601dt", "dateampm" } },
        .{ 20, .{"nldate"} },
        .{ 29, .{ "weekdate", "weekdatx" } },
    };
    inline for (table) |row| inline for (row[1]) |name| if (eqi(spec.name, name)) return row[0];
    return null;
}

/// The valid explicit width range of a numeric format, where opensas checks it
/// centrally (SAS 9.4: a width outside it is ERROR 29-185 at compile time).
/// Measured on SAS 9.4 for widths 1-12; the upper bound is the measured one
/// where it lies in that span, else the global cap (checkWidth). Formats with
/// their own range checks in the renderers are not listed.
fn numWidthRange(name: []const u8) ?[2]usize {
    const inf = std.math.maxInt(usize);
    const table = .{
        .{ 2, inf, .{ "dollar", "dollarx", "roman", "time", "tod", "hhmm", "mmss", "hour", "day", "year", "timeampm" } },
        .{ 2, 10, .{ "yymmdd", "mmddyy", "ddmmyy" } },
        .{ 2, 4, .{"dtyear"} },
        .{ 3, inf, .{ "weekdate", "weekdatx", "worddate", "worddatx", "qtrr", "julday" } },
        .{ 4, inf, .{ "percent", "percentn", "fract", "yyq", "yymmn" } },
        .{ 5, inf, .{ "words", "wordf", "yymm", "mmyy" } },
        .{ 5, 7, .{ "monyy", "julian", "dtmonyy" } },
        .{ 5, 9, .{"dtdate"} },
        .{ 5, 11, .{"date"} },
        .{ 7, inf, .{ "e", "datetime", "dateampm" } },
        .{ 10, inf, .{"nldate"} },
    };
    inline for (table) |row| inline for (row[2]) |n| if (eqi(name, n)) return .{ row[0], row[1] };
    return null;
}

/// Is `w` inside the numeric format's checked width range (numWidthRange)? PUTN
/// with a width argument asks before it formats: SAS returns a blank with a
/// NOTE there, not the compile-time ERROR of a literal format.
pub fn numWidthInRange(name: []const u8, w: usize) bool {
    const r = numWidthRange(name) orelse return true;
    return r[0] <= w and w <= r[1];
}

/// The width (and decimals) SAS ASSIGNS to a width-less numeric format, as
/// the VFORMAT / VFORMATW / VFORMATD family reports it: `format x f.;`
/// → VFORMAT `F1.`, `best.` → `BEST12.`, `d.` → `D12.3` (live SAS 9.4,
/// BUG-substrpadded). This is the attribute the format carries, not always
/// the rendered width (`f.` is stored as F1. yet still renders the value).
/// Null for a name not in the table (user formats included): the caller keeps
/// the bare `NAME.` form.
pub fn numFmtDefaultWD(name: []const u8) ?[2]usize {
    const table = .{
        .{ 1, 0, .{ "f", "z", "qtr", "weekday", "pd" } },
        .{ 2, 0, .{ "day", "month", "hour" } },
        .{ 3, 0, .{ "qtrr", "julday", "octal" } },
        .{ 4, 0, .{ "year", "dtyear", "ib", "rb", "dtyyqc" } },
        .{ 5, 0, .{ "monyy", "julian", "hhmm", "mmss", "dtmonyy" } },
        .{ 6, 0, .{ "comma", "commax", "dollar", "dollarx", "percent", "percentn", "negparen", "euro", "eurox", "yymmn", "yyq", "roman", "nlnum" } },
        .{ 6, 4, .{"pvalue"} },
        .{ 7, 0, .{ "date", "dtdate", "yymm", "mmyy" } },
        .{ 8, 0, .{ "time", "tod", "mmddyy", "ddmmyy", "yymmdd", "yymmddn", "e8601tm", "hex", "binary" } },
        .{ 9, 0, .{ "monname", "downame" } },
        .{ 10, 0, .{ "e8601da", "b8601da", "words", "wordf", "fract", "nengo" } },
        .{ 11, 0, .{ "timeampm", "ssn" } },
        .{ 12, 0, .{ "best", "e", "numx" } },
        .{ 12, 3, .{"d"} },
        .{ 16, 0, .{"datetime"} },
        .{ 18, 0, .{ "worddate", "worddatx" } },
        .{ 19, 0, .{ "e8601dt", "dateampm" } },
        .{ 20, 0, .{"nldate"} },
        .{ 29, 0, .{ "weekdate", "weekdatx", "dtwkdatx" } },
    };
    inline for (table) |row| inline for (row[2]) |n| if (eqi(name, n)) return .{ row[0], row[1] };
    return null;
}

/// SAS 9.4 DEFAULT width for the width-less date formats (BUG-fmtdefwidth-date,
/// doc-finder tick250; Language Reference: Concepts p.147/164 "Write SAS date values in recognizable
/// forms": `MONYY.`→`MAR13`, `JULIAN.`→`13076` — both 5, the 2-DIGIT-year form).
/// The word/name formats pad into their field: WORDDATE/WORDDATX 18, WEEKDATE/
/// WEEKDATX 29 (right-justified), MONNAME/DOWNAME 9. 0 = keep the renderer's
/// natural form (every other format; DTWKDATX/PDJULIAN/NLDATE included).
/// DATETIME's default is the one this table was missing (NOTE-datetimewidth):
/// `DATETIMEw.d — w Default 16, Range 7–40` with the entry's own worked example
/// `put x datetime.;` → `14MAR18:22:25:33` (SAS 9.4 Formats and Informats:
/// Reference, printed p.176-177). A width-less `datetime.` was rendering the
/// renderer's "natural" 18-wide FOUR-digit-year form, i.e. the wrong year width
/// on every width-less datetime PUT. 16 selects the 2-digit-year form through
/// the EXISTING width ladder — `datetime16.` already produced exactly the
/// doc's string, so this is a default-width fix, not a renderer change.
fn dateDefaultWidth(name: []const u8) usize {
    if (eqi(name, "monyy") or eqi(name, "julian")) return 5;
    if (eqi(name, "nengo")) return 10; // NENGOw. p.257, Default 10
    if (eqi(name, "worddate") or eqi(name, "worddatx")) return 18;
    if (eqi(name, "weekdate") or eqi(name, "weekdatx")) return 29;
    if (eqi(name, "monname") or eqi(name, "downame")) return 9;
    if (eqi(name, "datetime")) return 16;
    // TIMEw.d — `w Default 8, Range 2–20` (p.478). The field width is what
    // supplies the leading blank the entry states NORMATIVELY, twice: "If hh is
    // a single digit, TIMEw.d places a leading blank before the digit" (p.479)
    // and "The TIMEw.d format writes a leading blank for a single-hour digit"
    // (p.479, Comparisons). Width-less `time.` used the renderer's natural form
    // and so dropped that blank (`9:00:00` where `time8.` gives ` 9:00:00`).
    // Not a contradiction of Language Reference: Concepts p.147's `TIME. 19434 -> 5:23:54` table row:
    // that CELL cannot show leading whitespace — as the Formats entry's own
    // inline example, "writes 9:00 instead of 09:00", equally cannot.
    // This is also the blank-pad half of the TOD contrast (NOTE-todhourpad):
    // TOD ZERO-pads its hour, TIME BLANK-pads it. Two rules, both cited.
    if (eqi(name, "time")) return 8;
    // The date-PART formats right-justify into their default field too (live
    // SAS 9.4: `put d month.` of a March date is ` 3`, `julday.` of 15MAR2020
    // ` 75`, `qtrr.` `  I`), and width-less DTMONYY is DTMONYY5. → `MAR20`.
    if (eqi(name, "qtr") or eqi(name, "weekday")) return 1;
    if (eqi(name, "day") or eqi(name, "month")) return 2;
    if (eqi(name, "julday") or eqi(name, "qtrr")) return 3;
    if (eqi(name, "year") or eqi(name, "dtyear")) return 4;
    if (eqi(name, "dtmonyy")) return 5;
    // ponytail: DATEw. (Default 7, p.172) and TODw.d (Default 8, p.483) need no
    // entry — each renderer's natural w==0 form is ALREADY its documented
    // default width (`date.` == `date7.`; TOD's zero-padded hour makes its body
    // exactly 8), so an entry would be inert. Add one only if that stops holding.
    return 0;
}

/// If `spec` names an installed VALUE format, return the matching ENTRY (its
/// range/key match, else the `OTHER=` entry). Null when no such format, no match
/// and no OTHER — the caller then falls back to the built-in renderers. The
/// caller renders `.label` — or, for a nested-format label (`range=[fmtname]`,
/// `.nested` set), applies the spec held in `.label` to the value at render time
/// (BUG-fmtnestlabel).
/// If `spec` names an installed PICTURE format whose range matches `v`, return the
/// matching entry (its `.label` is the digit template + PREFIX/MULT). Null otherwise
/// — a named-but-unmatched picture falls through to a raw render (isUserFmtName).
const PicHit = struct { e: UserFmtEntry, default_w: usize };
fn pictureEntryFor(v: Value, spec: Spec) ?PicHit {
    if (user_catalog.len == 0 or spec.name.len == 0) return null;
    for (user_catalog, 0..) |uf, i| {
        if (!uf.is_picture or !eqi(uf.name, spec.name)) continue;
        if (std.math.isNan(valToNum(v))) return null;
        const dw = pictureFmtWidth(uf);
        if (numEntryFor(uf, i, v)) |e| return .{ .e = e, .default_w = dw }; // same fuzzed lookup as VALUE
        for (uf.entries) |e| if (e.is_other) return .{ .e = e, .default_w = dw };
        return null;
    }
    return null;
}

/// The width one PICTURE range contributes to its format's DEFAULT: the
/// template length, plus the PREFIX length only when the prefix is longer
/// than 2 characters (SAS 9.4: '00009' with prefix '$' → 5, '0009' with
/// prefix 'AB' → 4, '0009' with prefix 'ABC' → 7, '9' with prefix 'AB' → 1).
pub fn pictureEntryWidth(e: UserFmtEntry) usize {
    return e.label.len + if (e.prefix.len > 2) e.prefix.len else 0;
}

/// A PICTURE format's DEFAULT width: the widest of its ranges (at least 1).
fn pictureFmtWidth(uf: UserFmt) usize {
    if (uf.default_w != 0) return uf.default_w;
    var w: usize = 1;
    for (uf.entries) |e| w = @max(w, pictureEntryWidth(e));
    return w;
}

/// A PICTURE template's implicit MULT= (no explicit one): 10^(digit selectors
/// after the '.'), 1 without a decimal point — the value CNTLOUT= reports.
pub fn pictureDefaultMult(tmpl: []const u8) f64 {
    const dot = std.mem.indexOfScalar(u8, tmpl, '.') orelse return 1;
    var m: f64 = 1;
    for (tmpl[dot + 1 ..]) |c| if (c >= '0' and c <= '9') {
        m *= 10;
    };
    return m;
}

/// The absolute fuzz a PICTURE adds to its scaled value before taking the
/// integer part (see renderPicture, BUG-picturefuzz).
const picture_trunc_fuzz: f64 = 1e-7;

/// Render a numeric PICTURE into a field of width `w` (the format width, or
/// the format's DEFAULT when the reference has none). Digit selectors
/// ('0'–'9') take the value's decimal digits right-to-left; a selector left
/// without a digit is a forced '0' under a nonzero selector and empty under
/// '0' ("nines print zeros, zeros suppress", BUG-picturedigitsel). The
/// significant part starts at the leftmost position holding a digit (real or
/// forced); every template character left of it — message characters
/// included — is dropped (BUG-picturesep). SAS 9.4 then builds PREFIX +
/// significant part and right-aligns it in the field: shorter pads with
/// blanks on the left, longer keeps its RIGHTMOST `w` characters (the prefix
/// truncates first, then high digits) — BUG-pictureprefix: '009.9%' with
/// prefix '-' at width 7 renders 500 as " -50.0%". No significant digit at
/// all (0 under an all-'0' template) is an all-blank field, prefix included.
/// MULT scales the value first.
/// ponytail: magnitude only (SAS default drops the sign on plain pictures); a
/// value wider than the template drops its high digits, as SAS does.
fn renderPicture(arena: std.mem.Allocator, x: f64, e: UserFmtEntry, w: usize, name: []const u8) Error![]const u8 {
    // MULT= scales the value before picturing. SAS default: if the picture has a
    // decimal point and no explicit MULT=, the multiplier is 10^(digit selectors
    // after the '.') so the fractional part fills the trailing selectors
    // (BUG-picturedecimal) — else the value was rounded to an integer and the
    // digits landed in the wrong selectors (12.5 with '0009.99' → "000 .13").
    const mult: f64 = if (e.mult == 0) pictureDefaultMult(e.label) else e.mult;
    // SAS 9.4 TRUNCATES the scaled value by default — rounding is opt-in via the
    // PICTURE `(round)` option (BUG-picturetrunc, GAP-pictureround): 12.35×10 →
    // 123, not 124; `(round)` adds one half first (3.98 under '009.9' → 39.8 →
    // 40 → `4.0`, half-up on the non-negative magnitude). Either way the
    // integer part is taken with an ABSOLUTE fuzz of 1E-7 on the SCALED value
    // (BUG-picturefuzz): a scaled value at most 1E-7 below an integer counts as
    // that integer, so 0.3-1E-13 under '9.99' (29.99999999999 scaled) prints
    // `0.30` while 0.3-1E-6 prints `0.29`. The factor is fixed — the format's
    // FUZZ= option (range matching) does not change it — and it applies after
    // MULT= (explicit or implicit) and to the `(round)` half-up alike.
    const scaled0 = @abs(x) * mult;
    const scaled = @floor(scaled0 + picture_trunc_fuzz + @as(f64, if (e.round) 0.5 else 0));
    const out = try arena.alloc(u8, w);
    // A scaled magnitude of 1E16 or more (17+ digits, past the 16-selector
    // maximum) is written by SAS 9.4 in an E-notation form threaded through
    // the selectors ('99999' → "01E16", "92E17"), not as digits. That form is
    // not implemented: fail loud and fill the field with asterisks — never
    // the digit-truncated zeros a plain render would give. Also guards the
    // @intFromFloat below (≥ 2^64 traps, BUG-pictureoverflowpanic); `!(… <
    // 1e16)` catches NaN too.
    if (!(scaled < 1e16)) {
        reportPictureLarge(name);
        @memset(out, '*');
        return out;
    }
    const tmpl = e.label;
    // Digits beyond the selector count are dropped BEFORE picturing, so the
    // kept low digits suppress like any value ('009.99' on 1E11 → " $0.00").
    var nsel: usize = 0;
    for (tmpl) |c| if (c >= '0' and c <= '9') {
        nsel += 1;
    };
    var n: u64 = @intFromFloat(scaled);
    if (nsel < 20) n %= std.math.pow(u64, 10, nsel);
    var digbuf: [24]u8 = undefined;
    // A zero value has NO significant digits: '0' selectors stay empty (an
    // all-'0' template renders a blank field) and only nonzero selectors
    // force zeros.
    const digs = if (n == 0) "" else std.fmt.bufPrint(&digbuf, "{d}", .{n}) catch unreachable;
    const body = try arena.alloc(u8, tmpl.len);
    var di = digs.len;
    var ti = tmpl.len;
    var sig_start: usize = tmpl.len;
    while (ti > 0) {
        ti -= 1;
        const c = tmpl[ti];
        if (c >= '0' and c <= '9') {
            if (di > 0) {
                di -= 1;
                body[ti] = digs[di];
                sig_start = ti;
            } else if (c != '0') {
                body[ti] = '0'; // a nonzero selector forces a zero
                sig_start = ti;
            } else body[ti] = ' ';
        } else body[ti] = c;
    }
    @memset(out, ' ');
    if (sig_start == tmpl.len) return out; // nothing significant: blank field
    const sig = body[sig_start..];
    // Right-align PREFIX + significant part, keeping its rightmost w chars.
    var o = w;
    var k = sig.len;
    while (k > 0 and o > 0) : (k -= 1) {
        o -= 1;
        out[o] = sig[k - 1];
    }
    k = e.prefix.len;
    while (k > 0 and o > 0) : (k -= 1) {
        o -= 1;
        out[o] = e.prefix[k - 1];
    }
    return out;
}

/// Does a range of the user VALUE format `spec_text` cover `v` (an OTHER=
/// range covers every value)? null when `spec_text` names no user VALUE
/// format (a built-in, a PICTURE, an unknown name). PROC MEANS CLASS
/// `/ PRELOADFMT EXCLUSIVE` keeps only covered values.
pub fn userFmtCovers(v: Value, spec_text: []const u8) ?bool {
    const spec = parseSpec(spec_text);
    var named = false;
    for (user_catalog) |uf| {
        if (!uf.is_picture and uf.is_char == spec.is_char and eqi(uf.name, spec.name)) named = true;
    }
    if (!named) return null;
    return lookupUserFmt(v, spec) != null;
}

fn lookupUserFmt(v: Value, spec: Spec) ?UserFmtEntry {
    if (user_catalog.len == 0 or spec.name.len == 0) return null;
    for (user_catalog, 0..) |uf, i| {
        if (uf.is_picture) continue; // pictures render via renderPicture, not as literal labels
        // A character VALUE resolves a char-typed format referenced WITHOUT the
        // `$` — SAS matches by name + value type there. THE SHAPE that motivates
        // it (D-011): a CNTLIN-built codelist catalog whose char entries carry
        // TYPE='C', applied as `put(somecharvar, codelistfmt.)` with no `$` on
        // the format name — legal SAS, and refusing it silently blanked every
        // decode (QA-charfmtnodollar). A `$fmt` on a numeric value still falls
        // through to the default renderers.
        const type_ok = uf.is_char == spec.is_char or (uf.is_char and !spec.is_char and v == .str);
        if (!type_ok or !eqi(uf.name, spec.name)) continue;
        if (!uf.is_char) {
            // Numeric: the fuzzed binary search (PERF-fmtrangescan, O(log R)),
            // or its linear twin; a miss → OTHER-or-null.
            if (numEntryFor(uf, i, v)) |e| return e;
            if (i < fmt_index.len and fmt_index[i].indexed) return if (fmt_index[i].other) |op| op.* else null;
            for (uf.entries) |e| if (e.is_other) return e;
            return null;
        }
        const s = switch (v) {
            .str => |cs| std.mem.trimEnd(u8, cs, " "),
            .num => return null, // a `$fmt` on a numeric value: leave to the default
        };
        // Indexed fast path (PERF-fmtscan): O(1) discrete lookup, precomputed
        // OTHER. First-match (getOrPut kept the first duplicate), miss →
        // OTHER-or-null, exactly like the linear scan below. Character keys
        // match exactly — FUZZ never applies to them.
        if (i < fmt_index.len and fmt_index[i].indexed) {
            const fi = &fmt_index[i];
            if (fi.char_map.get(s)) |ep| return ep.*;
            return if (fi.other) |op| op.* else null;
        }
        // ── linear fallback: char ranges, or index unavailable (OOM) ──
        for (uf.entries) |e| {
            if (e.is_other) continue;
            const lo = std.mem.trimEnd(u8, e.skey, " ");
            if (e.skey_hi.len == 0) {
                if (std.mem.eql(u8, lo, s)) return e;
            } else {
                // Char range 'A'-'C' (GAP-fmtcharrange): bytewise lexical match
                // on the trimmed value (SAS collating order); `<` excludes an
                // endpoint exactly like the numeric range path.
                // ponytail: a value with bytes < 0x20 sorts differently than
                // SAS blank-padding — control chars never appear in codelists.
                const hi = std.mem.trimEnd(u8, e.skey_hi, " ");
                const lo_ok = if (e.lo_excl) std.mem.order(u8, s, lo) == .gt else std.mem.order(u8, s, lo) != .lt;
                const hi_ok = if (e.hi_excl) std.mem.order(u8, s, hi) == .lt else std.mem.order(u8, s, hi) != .gt;
                if (lo_ok and hi_ok) return e;
            }
        }
        for (uf.entries) |e| if (e.is_other) return e; // catch-all
        return null; // named format but no match/OTHER → default rendering
    }
    return null;
}

/// Parse `<$>NAME<w>.<d>`. Tolerant: any missing piece defaults (name "", w 0,
/// d 0). Case is preserved; callers compare names case-insensitively.
pub fn parseSpec(text: []const u8) Spec {
    var s: Spec = .{};
    var i: usize = 0;
    if (i < text.len and text[i] == '$') {
        s.is_char = true;
        i += 1;
    }
    const name_start = i;
    // A format name is letters/digits/underscores, but SAS names never END in a
    // digit — the TRAILING digit run is the width. So scan the whole alnum run,
    // then peel the final digits off as w (QA-e8601put: `E8601DT19.` is name
    // E8601DT + w 19; the old letters-only scan made it name "e" + w 8601 → the
    // Ew. scientific format, silent wrong output). Underscores are ALWAYS part
    // of the name (CNTLIN codelists like `FMT_NAME_WITH_UNDERSCORES.`);
    // names ending in letters split exactly as before (`comma8.`, `date9.`).
    while (i < text.len and (std.ascii.isAlphanumeric(text[i]) or text[i] == '_')) i += 1;
    var name_end = i;
    while (name_end > name_start and std.ascii.isDigit(text[name_end - 1])) name_end -= 1;
    s.name = text[name_start..name_end];
    s.w = std.fmt.parseInt(usize, text[name_end..i], 10) catch 0;
    if (i < text.len and text[i] == '.') {
        i += 1;
        const d_start = i;
        while (i < text.len and std.ascii.isDigit(text[i])) i += 1;
        s.d = std.fmt.parseInt(usize, text[d_start..i], 10) catch 0;
    }
    return s;
}

/// Read a numeric field under an informat `spec_text` (INPUT/INFILE), returning a
/// SAS numeric Value. Two behaviours a plain float parse misses:
///   * a `w.d` informat's IMPLIED decimal — a field with no explicit `.` is
///     scaled by 10^-d, so `12345` under `5.2` reads as 123.45 (BUG-informatdec);
///   * PERCENTw. — a trailing `%` is dropped and the value divided by 100, so
///     `45%` reads as 0.45 (BUG-percentinformat); parentheses read as a
///     negative percentage, so `(25%)` reads as -0.25 (BUG-percentinformat2).
/// COMMA/DOLLAR grouping (`,` `$` spaces) is stripped while scanning, so those
/// informats get the implied decimal too. A blank or unparseable field → missing.
/// This entry slices the field to `w` (INPUT()-fn semantics — the fn's old
/// numFromSpec did the same); the INPUT STATEMENT routes via readNumericStmt.
pub fn readNumeric(spec_text: []const u8, field: []const u8) Value {
    return readNumericImpl(spec_text, field, true);
}

/// INPUT-statement entry (io.zig readNum): same rules as readNumeric but the
/// field is NOT sliced to `w`. Language Reference: Concepts p.513 "Modified List Input": the colon
/// form tokenizes — SAS reads to a blank column, the defined length of the
/// variable "(character only)", or end of line — so a numeric `:comma5.` on
/// `5,678,999` reads 5678999, not 5678 (qa_tick336_input_fmtnamed_seams S3).
/// Non-colon column reads arrive pre-sliced to w, so skipping the slice is a
/// no-op for them (NOTE-informatlow-tick245 review bounce).
pub fn readNumericStmt(spec_text: []const u8, field: []const u8) Value {
    return readNumericImpl(spec_text, field, false);
}

fn readNumericImpl(spec_text: []const u8, field: []const u8, slice_w: bool) Value {
    var spec = parseSpec(spec_text);
    // Date/time informats (BUG-datetimeinformat): a `:`-delimited datetime, an
    // ISO-8601 datetime, or a bare time → SAS datetime/time seconds. Some names
    // carry digits (E8601DT), which `parseSpec` would cut at the first digit, so
    // match the raw spec text (minus any leading `$`) for those.
    const nm = if (spec_text.len > 0 and spec_text[0] == '$') spec_text[1..] else spec_text;
    if (startsWithCI(nm, "datetime")) return parseDatetime(field, .native, .extended_only);
    // GH#2 ISS-e8601dt-width: E8601DTw.d honors its width on the read side too
    // (Informats Reference pp.643-644 — same w Default 19 / Range 16-26 and the
    // same w=16 note as the format): slice to w so `input(x, e8601dt16.)` stops
    // at the minutes and the seconds read as 00. Only the INPUT()-function path
    // slices (readNumeric, slice_w) — the STATEMENT path hands the whole token
    // over for list/colon reads and column reads arrive pre-sliced to w, so a
    // re-slice there would corrupt the token (same rule as the plain w.d slice
    // below). B8601DT keeps its own read-side range (14-26) and slice behavior.
    if (startsWithCI(nm, "e8601dt")) {
        checkWidthRange(spec_text, spec.w, 16, 26);
        const iso_fld = if (slice_w and spec.w > 0 and spec.w < field.len) field[0..spec.w] else field;
        return parseDatetime(iso_fld, .iso, .extended_only);
    }
    if (startsWithCI(nm, "b8601dt")) {
        checkWidthRange(spec_text, spec.w, 14, 26);
        const iso_fld = if (slice_w and spec.w > 0 and spec.w < field.len) field[0..spec.w] else field;
        return parseDatetime(iso_fld, .iso, .b8601_omitted_default);
    }
    if (startsWithCI(nm, "b8601dn")) {
        checkWidthRange(spec_text, spec.w, 8, 10);
        const iso_fld = if (slice_w and spec.w > 0 and spec.w < field.len) field[0..spec.w] else field;
        if (parseIsoDate(iso_fld, .b8601_omitted_default)) |day| return .{ .num = @floatFromInt(day * 86400) };
        return Value.missing;
    }
    if (startsWithCI(nm, "b8601dz")) {
        checkWidthRange(spec_text, spec.w, 15, 26);
        const iso_fld = if (slice_w and spec.w > 0 and spec.w < field.len) field[0..spec.w] else field;
        if (parseDatetimeZ(iso_fld, .basic)) |utc| return .{ .num = utc };
        return Value.missing;
    }
    // GH#5a ISS-e8601dndz: E8601DNw. reads ISO `yyyy-mm-dd` and returns a SAS
    // DATETIME at midnight (Informats Reference p.642: Default 10; "Requirement:
    // The width of the input field must be 10" — loud outside it, like SAS
    // 29-185). An INCOMPLETE value (`2025-01`, `2025`) is not a width error:
    // it is invalid data → missing.
    if (startsWithCI(nm, "e8601dn")) {
        checkWidthRange(spec_text, spec.w, 10, 10);
        if (parseIsoDate(field, .extended_only)) |day| return .{ .num = @floatFromInt(day * 86400) };
        return Value.missing;
    }
    // E8601DZw.d (p.645: Default 26, Range 20-35) reads the UTC-offset datetime
    // and rebases it to the zero meridian — parseDatetimeZ below.
    if (startsWithCI(nm, "e8601dz")) {
        checkWidthRange(spec_text, spec.w, 20, 35);
        if (parseDatetimeZ(field, .extended)) |utc| return .{ .num = utc };
        return Value.missing;
    }
    if (startsWithCI(nm, "e8601da")) { // ISO date yyyy-mm-dd → SAS day (GH#52)
        checkWidthRange(spec_text, spec.w, 10, 10);
        if (parseIsoDate(field, .extended_only)) |day| return .{ .num = @floatFromInt(day) };
        return Value.missing;
    }
    if (startsWithCI(nm, "b8601da")) { // BASIC date yyyymmdd → SAS day (GH#52)
        if (parseIsoDate(field, .b8601_omitted_default)) |day| return .{ .num = @floatFromInt(day) };
        return Value.missing;
    }
    // TIMEw. reads ONLY its documented separator forms (Informats Reference
    // p.722: "Separate hh, mm, and ss with a special character"), so a
    // separator-less digit run is ALL HOURS by that grammar — a SAS time value
    // may be a duration over 24h, and `155300` under TIME8. reads 155300×3600.
    // The packed hhmmss form is NOT TIMEw. grammar; it belongs to the ISO
    // BASIC informats just below (BUG-8601packtime).
    if (eqi(spec.name, "time")) {
        if (parseTimeSecs(field)) |sc| return .{ .num = sc };
        return Value.missing;
    }
    // E8601TM/B8601TM: the ISO 8601 time — the extended `hh:mm:ss[.f]` colon
    // form (E8601TM p.650) AND the basic packed `hhmmss<ffffff>` (B8601TM
    // p.623's own example `155300` → 57180). BUG-8601packtime: the packed run
    // used to fall into parseTimeSecs' no-separator branch and read as HOURS
    // (155300×3600 = 559080000) — a silent wrong numeric on a doc example.
    if (startsWithCI(nm, "e8601tm")) {
        checkWidthRange(spec_text, spec.w, 8, 15);
        if (parseIsoTimeSecs(field)) |sc| return .{ .num = sc };
        return Value.missing;
    }
    if (startsWithCI(nm, "b8601tm")) {
        checkWidthRange(spec_text, spec.w, 6, 15);
        if (parseIsoTimeSecs(field)) |sc| return .{ .num = sc };
        return Value.missing;
    }
    if (eqi(spec.name, "hhmmss")) { // colon AND digit-packed forms (BUG-hhmmssinformat)
        if (parseHhmmss(field)) |sc| return .{ .num = sc };
        return Value.missing;
    }
    // TODw. informat: time-of-day → SAS time (seconds since midnight). Was in
    // isKnownInformat's whitelist with NO read branch, so `input t tod8.` on
    // '10:30:00' fell through to the plain numeric read and silently returned
    // MISSING while the TOD *format* rendered the same value fine — the two
    // directions of one feature disagreed (BUG-todinformat). Reads like TIMEw.
    // (hh:mm:ss[.frac], hh:mm, hh, AM/PM) PLUS the datetime form: a
    // `ddMMMyyyy:hh:mm:ss` field keeps only its time-of-day, the read twin of
    // renderTod's mod-86400 (that datetime→time-of-day extraction is the whole
    // reason TOD exists next to TIME).
    if (eqi(spec.name, "tod")) {
        const dt = parseDatetime(field, .native, .extended_only);
        if (!dt.isMissing()) return .{ .num = @mod(dt.num, 86400) };
        if (parseTimeSecs(field)) |sc| return .{ .num = sc };
        return Value.missing;
    }
    // MONYY / YYQ date informats (BUG-informatreadloud): month-year → 1st of month,
    // year-quarter → 1st of the quarter. Read-side twins of renderMonyy/renderYyq.
    if (eqi(spec.name, "monyy")) {
        if (parseMonyy(field)) |day| return .{ .num = @floatFromInt(day) };
        return Value.missing;
    }
    if (eqi(spec.name, "yyq") or eqi(spec.name, "yyqc")) {
        if (parseYyq(field)) |day| return .{ .num = @floatFromInt(day) };
        return Value.missing;
    }
    // JULIANw. informat: packed Julian `yyddd` / `yyyyddd` → SAS day. Was in
    // isKnownInformat's whitelist with NO read branch, so the digits fell
    // through to the plain numeric read — `input x julian7.` on '1960011'
    // silently returned 1960011 instead of SAS day 10 (BUG-julianinformat).
    if (eqi(spec.name, "julian")) {
        if (parseJulian(field)) |day| return .{ .num = @floatFromInt(day) };
        return Value.missing;
    }
    // ANYDTDTEw./ANYDTDTMw./ANYDTTMEw. (GAP-anydtinformat, Language Reference: Concepts "ANYDTDTEw.
    // Informat"): the "any date" informats — try the DATE / DDMMYY / MMDDYY /
    // YMD / DATETIME parsers in order, first success wins; unparseable →
    // missing. ANYDTDTM date-only input reads as midnight.
    if (eqi(spec.name, "anydtdte")) {
        if (parseAnyDate(field)) |day| return .{ .num = @floatFromInt(day) };
        return Value.missing;
    }
    if (eqi(spec.name, "anydtdtm")) {
        const nat = parseDatetime(field, .native, .extended_only);
        if (!nat.isMissing()) return nat;
        const iso = parseDatetime(field, .iso, .extended_only);
        if (!iso.isMissing()) return iso;
        if (parseAnyDate(field)) |day| return .{ .num = @floatFromInt(day * 86400) };
        return Value.missing;
    }
    if (eqi(spec.name, "anydttme")) {
        if (parseTimeSecs(field)) |secs| return .{ .num = secs };
        return Value.missing;
    }
    if (Value.parseSpecialMissing(field)) |sm| return sm; // .A–.Z, ._ (ISS-specialmissing)
    // Width beyond the SAS cap fails loud + clamps (BUG-fmtwidthunbounded),
    // like the write side. After the named date/time branches, whose informats
    // carry their own SAS width ranges and never slice by `w`.
    spec.w = checkWidth(spec_text, spec);
    // An unimplemented/unknown informat must FAIL LOUD, not silently read missing
    // (BUG-informatreadloud) — the read-side twin of the write-side unknown-format
    // error. Known numeric informats fall through to the plain numeric parse below.
    if (!isKnownInformat(spec.name)) informatNotFound(spec.name, false);
    // COMMA/DOLLAR-family informats read parentheses as a negative value —
    // `(1,234)` → -1234 (Language Reference: Concepts "Reading Nonstandard Numeric Data": parens require
    // the COMMA informat). PERCENTw.d reads them the same way — `(25%)` → -0.25
    // (BUG-percentinformat2). A plain `w.` informat leaves `(`/`)` in the buffer
    // so parseFloat rejects them (SAS: invalid → missing) — BUG-commaparen.
    // SAS 9.4 has NO NEGPAREN informat (the 108-entry informat dictionary — it is
    // a FORMAT only): accepting it silently read data a typo never asked for, so it
    // was dropped from isKnownInformat above (NOTE-informatlow-tick245 #14, D-002).
    // The statement path now ERRORs at io.zig's whitelist check like SAS 48-59; the
    // INPUT() fn reports informatNotFound. "negparen" stays OUT of commalike too —
    // a format-only name gets no informat parse rules.
    const commalike = eqi(spec.name, "comma") or eqi(spec.name, "dollar") or
        eqi(spec.name, "commax") or eqi(spec.name, "dollarx") or
        eqi(spec.name, "nlnum") or eqi(spec.name, "percent");
    // BUG-commaxinformat: COMMAX/DOLLARX reverse the separator roles — PERIOD
    // is the grouping separator (dropped), COMMA the decimal point (kept as '.').
    // NUMXw.d is the same European convention (BUG-numxinformat).
    const euro = eqi(spec.name, "commax") or eqi(spec.name, "dollarx") or
        eqi(spec.name, "numx");
    // Blank handling is INFORMAT-SPECIFIC (BUG-bzinformat / BUG-numembeddedblank):
    //   BZw.d     — every blank (leading, trailing, EMBEDDED) reads as a ZERO
    //               (`bz4.` on "1   " → 1000, `bz5.` on "  1  " → 100);
    //   plain w.d — leading/trailing blanks trim away, but an EMBEDDED blank is
    //               invalid numeric data → missing + a log NOTE (`4.` on "2 3 " → .);
    //   the COMMA/DOLLAR/PERCENT family keeps the legacy drop-all-blanks (COMMA's
    //   blank-dropping IS documented: "removes embedded … blanks");
    //   Z/BEST/E/D are w.d ALIASES (the w.d informat page names BESTw.d/Dw.d/Ew.d/
    //   Fw.d as aliases) so they follow plain w.d: embedded blank → missing + NOTE
    //   (NOTE-informatlow-tick245 #9) — they used to drop-all-blanks like COMMA.
    const bz = eqi(spec.name, "bz");
    const plain = spec.name.len == 0 or eqi(spec.name, "f") or eqi(spec.name, "z") or
        eqi(spec.name, "best") or eqi(spec.name, "e") or eqi(spec.name, "d");
    // The INPUT() fn reads only the first w bytes of the field (its old
    // numFromSpec did the same). The statement path skips the slice: list/colon
    // reads hand over the WHOLE token (readNumericStmt; Language Reference: Concepts p.513 — the width
    // limit is character-only) and column reads arrive pre-sliced to w.
    const fld = if (slice_w and spec.w > 0 and spec.w < field.len) field[0..spec.w] else field;
    // HEXw. / OCTALw. informats (GAP-hexinformat/octalinformat, Language Reference: Concepts Table 21.2):
    // the digits ARE the integer representation — `hex4.` on "000F" → 15,
    // `octal3.` on "017" → 15. `$HEXw.` (char hex → bytes) is the charInformat
    // path, not here.
    if (!spec.is_char and (eqi(spec.name, "hex") or eqi(spec.name, "octal"))) {
        // HEX16. reads the sixteen digits as the real binary (floating-point)
        // representation, the inverse of the HEX16. format (SAS Formats and
        // Informats: Reference, HEXw. informat: "If w is 16, HEXw. converts the
        // input value to real binary (floating-point) values"). Real SAS 9.4
        // M9: input('3FC3333333333333', hex16.) is 0.15.
        if (spec.w == 16 and eqi(spec.name, "hex")) {
            const digits = std.mem.trim(u8, fld, " \t");
            if (digits.len == 16) if (std.fmt.parseInt(u64, digits, 16)) |bits| {
                const real: f64 = @bitCast(bits);
                return .{ .num = if (std.math.isFinite(real)) real else std.math.nan(f64) };
            } else |_| {};
        }
        return parseBaseInt(fld, if (eqi(spec.name, "octal")) 8 else 16);
    }
    var buf: [128]u8 = undefined;
    var n: usize = 0;
    var had_dot = false;
    var neg = false;
    var blank_tail = false; // plain w.d: a blank followed content — embedded if more content comes
    for (fld) |c| switch (c) {
        ' ', '\t' => if (bz) {
            if (n < buf.len) {
                buf[n] = '0';
                n += 1;
            }
        } else if (plain) {
            if (n > 0) blank_tail = true; // leading blanks (n==0) just drop
        },
        ',' => if (euro) { // European decimal point → keep as '.'
            had_dot = true;
            if (n < buf.len) {
                buf[n] = '.';
                n += 1;
            }
        },
        '$', '%' => {}, // grouping comma / currency / percent: drop
        // COMMAw.d "removes embedded commas, blanks, dollar signs, percent signs,
        // HYPHENS, and close parentheses" (NOTE-informatlow-tick245 #13): an
        // INTERIOR '-' drops (`12-34` → 1234). A LEADING minus (`- 23` → -23) and
        // E-notation's exponent sign (`1E-3`) keep their meaning.
        '-' => if (commalike and n > 0 and buf[n - 1] != 'e' and buf[n - 1] != 'E') {} else if (n < buf.len) {
            if (blank_tail) return invalidNumeric(field);
            buf[n] = c;
            n += 1;
        },
        '(', ')' => if (commalike) {
            neg = true; // parens → negative magnitude
        } else if (n < buf.len) {
            if (blank_tail) return invalidNumeric(field);
            buf[n] = c;
            n += 1;
        },
        '.' => if (!euro) { // euro: period is the grouping separator → drop
            had_dot = true;
            if (n < buf.len) {
                if (blank_tail) return invalidNumeric(field);
                buf[n] = c;
                n += 1;
            }
        },
        else => if (n < buf.len) {
            if (blank_tail) return invalidNumeric(field);
            buf[n] = c;
            n += 1;
        },
    };
    if (n == 0) return Value.missing;
    // sasParseFloat, not bare parseFloat: the w. informat rejects hex/underscore/
    // binary/inf-nan syntaxes Zig accepts (BUG-charnum-parsefloat).
    var x = pdv.sasParseFloat(buf[0..n]) orelse return Value.missing;
    if (!std.math.isFinite(x)) return Value.missing; // overflow (e.g. 1e400) → missing, like numFromSpec
    if (neg) x = -x;
    if (eqi(spec.name, "percent")) return .{ .num = x / 100.0 };
    // implied decimal: only when the field itself carried no `.`
    if (spec.d > 0 and !had_dot) return .{ .num = x / pow10f(@intCast(spec.d)) };
    return .{ .num = x };
}

/// HEXw./OCTALw. read helper: base-16/base-8 digits → integer value (the common
/// integer form). Blank, a non-digit for the base, or >u64 overflow → missing.
// ponytail: no HEX16. raw-IEEE-double read; add if a program feeds 16-digit doubles.
fn parseBaseInt(field: []const u8, base: u8) Value {
    const s = std.mem.trim(u8, field, " \t");
    if (s.len == 0) return Value.missing;
    const v = std.fmt.parseInt(u64, s, base) catch return Value.missing;
    return .{ .num = @floatFromInt(v) };
}

/// Post-read transform for a named `$` (char) informat, applied after the field
/// is width-clipped. Shared by the INPUT() function (functions.zig) and the
/// INPUT statement (io.zig) so both paths agree:
///   $UPCASE / $LOWCASE — case-fold
///   $QUOTE            — strip ONE matched pair of surrounding " or ' quotes
///   $HEX              — decode hex-digit pairs to bytes ("414243" → "ABC")
/// Any other name (or none) reads verbatim — but an UNRECOGNIZED name first
/// fails loud (BUG-charinformatloud, D-002; the char twin of the numeric
/// BUG-informatreadloud path): SAS errors on an unknown informat, a verbatim
/// read of `$bogus.` is a false green. `nm` is the informat name only
/// (see the callers' `informatName`).
pub fn charInformat(arena: std.mem.Allocator, nm: []const u8, field: []const u8) Error![]const u8 {
    if (eqi(nm, "upcase")) return std.ascii.allocUpperString(arena, field);
    if (eqi(nm, "lowcase")) return std.ascii.allocLowerString(arena, field);
    if (eqi(nm, "quote")) {
        if (field.len >= 2 and (field[0] == '"' or field[0] == '\'') and field[field.len - 1] == field[0])
            return field[1 .. field.len - 1];
        return field;
    }
    if (eqi(nm, "hex")) {
        // A trailing odd nibble is the high nibble of a final byte (low bits 0),
        // matching SAS; a non-hex byte ends the decode.
        const out = try arena.alloc(u8, (field.len + 1) / 2);
        var oi: usize = 0;
        var i: usize = 0;
        while (i < field.len) : (i += 2) {
            const hi = std.fmt.charToDigit(field[i], 16) catch break;
            const lo: u8 = if (i + 1 < field.len) (std.fmt.charToDigit(field[i + 1], 16) catch 0) else 0;
            out[oi] = (hi << 4) | lo;
            oi += 1;
        }
        return out[0..oi];
    }
    // BUG-charinformatloud: unknown/unimplemented char informat — FAIL LOUD,
    // then keep the verbatim field as the fallback so the rest of the output
    // survives (the loud-then-fallback shape of the numeric read side).
    checkCharInformat(nm);
    return field;
}

/// CHAR informat names the read paths implement — plain `$w.` (no name),
/// $CHAR, $UPCASE/$LOWCASE, $QUOTE, $HEX, $VARYING (io.zig's length-variable
/// read). Anything else is unimplemented/a typo → fail loud
/// (BUG-charinformatloud). The char twin of isKnownInformat.
pub fn isKnownCharInformat(name: []const u8) bool {
    if (name.len == 0) return true; // plain $w.
    const known = [_][]const u8{ "char", "upcase", "lowcase", "quote", "hex", "varying" };
    for (known) |k| if (eqi(name, k)) return true;
    return false;
}

/// BUG-charinformatloud: char-read paths that don't route through charInformat
/// (io.zig's column/list reads) fail loud on an unknown $-informat too —
/// same error path/message as the numeric side (informatNotFound).
pub fn checkCharInformat(name: []const u8) void {
    if (!isKnownCharInformat(name)) informatNotFound(name, true);
}

const DtStyle = enum { native, iso };
const IsoDateMode = enum { extended_only, packed8_ok, b8601_omitted_default };

/// Parse a datetime informat field → SAS datetime (seconds since 1960-01-01
/// 00:00:00) = SAS-day × 86400 + seconds-of-day. `native` (DATETIMEw.):
/// `ddMMMyyyy:hh:mm:ss` (date, then a `:`, then the time). `iso` (E8601DT./
/// B8601DT.): `yyyy-mm-ddThh:mm:ss` / `yyyymmddThhmmss` — the time half takes
/// the packed basic digits too (parseIsoTimeSecs). A missing time defaults to
/// 00:00:00; unparseable →
/// missing. Reuses the same civil-day math as the DATE informats.
fn parseDatetime(field: []const u8, style: DtStyle, iso_date_mode: IsoDateMode) Value {
    const s = std.mem.trim(u8, field, " ");
    const sep = switch (style) {
        .native => std.mem.indexOfScalar(u8, s, ':') orelse return Value.missing,
        .iso => std.mem.indexOfAny(u8, s, "Tt") orelse {
            if (iso_date_mode == .b8601_omitted_default) {
                const day = parseIsoDate(s, .b8601_omitted_default) orelse return Value.missing;
                return .{ .num = @floatFromInt(day * 86400) };
            }
            return Value.missing;
        },
    };
    const day = (switch (style) {
        .native => parseDDMMMYYYY(s[0..sep]),
        .iso => parseIsoDate(s[0..sep], iso_date_mode),
    }) orelse return Value.missing;
    // The time half: native DATETIME's `hh:mm:ss` via parseTimeSecs; the ISO
    // styles also accept the basic packed `hhmmss<ffffff>` (B8601DT p.619's own
    // example `20180915T155300` → 1852645980) — BUG-8601packtime. An omitted
    // time defaults to 00:00:00; a present-but-invalid time is invalid data.
    const tail = s[sep + 1 ..];
    const secs = if (tail.len == 0) 0 else (switch (style) {
        .native => parseTimeSecs(tail),
        .iso => parseIsoTimeSecs(tail),
    }) orelse return Value.missing;
    return .{ .num = @as(f64, @floatFromInt(day * 86400)) + secs };
}

const DzStyle = enum { extended, basic };

/// E8601DZ/B8601DZ informat helper: COMPLETE ISO datetime with a zero-meridian
/// marker or offset, rebased to UTC. Extended uses `+hh:mm`; BASIC uses packed
/// `+hhmm`. SAS adjusts for the offset (Language Reference: Concepts p.557:
/// local − offset = UTC). Null when the offset is absent or any part fails.
fn parseDatetimeZ(field: []const u8, style: DzStyle) ?f64 {
    const s = std.mem.trim(u8, field, " ");
    const sep = std.mem.indexOfAny(u8, s, "Tt") orelse return null;
    const day = parseIsoDate(s[0..sep], if (style == .basic) .b8601_omitted_default else .extended_only) orelse return null;
    const base = @as(f64, @floatFromInt(day * 86400));
    // The offset sign is the FIRST `+`/`-` in the TIME part — the date's own
    // hyphens (`2018-09-15`) live before the `T`, so the search must not see
    // them; the time digits up to the sign are only digits/colons/a fraction.
    const tail = s[sep + 1 ..];
    const sign_at = std.mem.indexOfAny(u8, tail, "+-") orelse {
        // no offset sign: a trailing `Z` names the zero meridian (+00:00)
        if (tail.len == 0 or (tail[tail.len - 1] != 'Z' and tail[tail.len - 1] != 'z')) return null;
        const secs = switch (style) {
            .extended => parseTimeSecs(tail[0 .. tail.len - 1]),
            .basic => parseIsoTimeSecs(tail[0 .. tail.len - 1]),
        } orelse return null;
        return base + secs;
    };
    const secs = switch (style) {
        .extended => parseTimeSecs(tail[0..sign_at]),
        .basic => parseIsoTimeSecs(tail[0..sign_at]),
    } orelse return null;
    const off = switch (style) {
        .extended => parseUtcOffset(tail[sign_at..]),
        .basic => parseUtcOffsetBasic(tail[sign_at..]),
    } orelse return null;
    return base + secs - off; // local − offset = UTC (lrcon p.557)
}

/// `+hh:mm` / `-hh:mm` → SIGNED offset seconds (the value to SUBTRACT from the
/// local time to get UTC: `+05:00` → +18000). Null unless the exact `shh:mm`
/// shape with minutes ≤ 59 and hours ≤ 23.
fn parseUtcOffset(text: []const u8) ?f64 {
    if (text.len != 6 or (text[0] != '+' and text[0] != '-') or text[3] != ':') return null;
    const hh = std.fmt.parseInt(i64, text[1..3], 10) catch return null;
    const mm = std.fmt.parseInt(i64, text[4..6], 10) catch return null;
    if (hh > 23 or mm > 59) return null;
    const v: f64 = @floatFromInt(hh * 3600 + mm * 60);
    return if (text[0] == '-') -v else v;
}

/// Packed `+hhmm` / `-hhmm` BASIC UTC offset.
fn parseUtcOffsetBasic(text: []const u8) ?f64 {
    if (text.len != 5 or (text[0] != '+' and text[0] != '-')) return null;
    const hh = std.fmt.parseInt(i64, text[1..3], 10) catch return null;
    const mm = std.fmt.parseInt(i64, text[3..5], 10) catch return null;
    if (hh > 23 or mm > 59) return null;
    const v: f64 = @floatFromInt(hh * 3600 + mm * 60);
    return if (text[0] == '-') -v else v;
}

/// SAS day for y/m/d, or null if the day-of-month is invalid for that month —
/// e.g. `31FEB2020` must NOT roll over to 02Mar (BUG-infdate-stmt). Mirrors the
/// INPUT-function validation by round-tripping through civilFromDays.
pub fn sasDayChecked(y: i64, m: i64, d: i64) ?i64 {
    // no date outside 01JAN1582..31DEC20000 is read (SAS 9.4 M9)
    if (y < 1582 or y > 20000) return null;
    const civ = daysFromCivil(y, m, d); // days since 1970-01-01
    const c = civilFromDays(civ);
    if (c.y != y or @as(i64, c.m) != m or @as(i64, c.d) != d) return null;
    return civ + sas_epoch_days;
}

/// `ddMMMyyyy` (e.g. `25DEC2024`) → SAS day number, or null. The day is 1–2
/// digits (BUG-datesingledigitday: a hardcoded 2-char day slice rejected
/// `1MAR90` — Language Reference: Concepts Table 21.2's own example — while the date literal and
/// MMDDYY accepted the class; a silently-missing date).
pub fn parseDDMMMYYYY(s0: []const u8) ?i64 {
    const s = std.mem.trim(u8, s0, " ");
    var nd: usize = 0;
    while (nd < s.len and nd < 2 and std.ascii.isDigit(s[nd])) nd += 1;
    if (nd == 0 or s.len < nd + 5) return null; // day + MMM + ≥2-digit year
    const day = std.fmt.parseInt(i64, s[0..nd], 10) catch return null;
    const mon = monthAbbr(s[nd .. nd + 3]) orelse return null;
    const year = expandYear(std.fmt.parseInt(i64, s[nd + 3 ..], 10) catch return null); // 2-digit → YEARCUTOFF
    return sasDayChecked(year, mon, day);
}

/// ANYDTDTEw. helper: try the DATE parser (`15JAN2020`), then a DDMMYY and an
/// MMDDYY numeric triplet (`15/01/2020`, `01/15/2020`), then the YMD ISO parser
/// (`2020-01-15`, `20200115`) — first success wins, null if none parse.
/// (GAP-anydtinformat)
fn parseAnyDate(field: []const u8) ?i64 {
    if (parseDDMMMYYYY(field)) |d| return d;
    if (parseDateParts(field, true)) |d| return d; // DDMMYY
    if (parseDateParts(field, false)) |d| return d; // MMDDYY
    if (parseIsoDate(field, .packed8_ok)) |d| return d; // YMD, including packed-8 auto-detect
    return null;
}

/// A numeric date triplet `a<sep>b<sep>y` (separators `/`, `-`, `.`, space) →
/// SAS day. `dmy` reads `a` as the day, else `a` is the month. Exactly three
/// parts; a 2-digit year expands via YEARCUTOFF; a rolled-over/impossible day
/// is null (sasDayChecked), which is also how an ambiguous triplet falls
/// through to the next parser (`01/15/2020` fails DMY, reads as MDY).
fn parseDateParts(field: []const u8, dmy: bool) ?i64 {
    const s = std.mem.trim(u8, field, " ");
    var it = std.mem.tokenizeAny(u8, s, "/-. :");
    const a = std.fmt.parseInt(i64, it.next() orelse return null, 10) catch return null;
    const b = std.fmt.parseInt(i64, it.next() orelse return null, 10) catch return null;
    const y = expandYear(std.fmt.parseInt(i64, it.next() orelse return null, 10) catch return null);
    if (it.next() != null) return null; // exactly three parts
    const d = if (dmy) a else b;
    const m = if (dmy) b else a;
    if (m < 1 or m > 12 or d < 1 or d > 31) return null;
    return sasDayChecked(y, m, d);
}

/// MONYYw. informat: `MONyyyy` / `MONyy` (e.g. `MAR2020`, `MAR20`), optional
/// separator between the 3-letter month and the year → SAS day of the 1st of that
/// month (Language Reference: Concepts "MONYYw. Informat"). null if unparseable.
fn parseMonyy(field: []const u8) ?i64 {
    const s = std.mem.trim(u8, field, " ");
    if (s.len < 5) return null; // MON + 2-digit year minimum
    const mon = monthAbbr(s[0..3]) orelse return null;
    var ys = s[3..];
    if (ys.len > 0 and !std.ascii.isDigit(ys[0])) ys = ys[1..]; // MON-YYYY separator
    ys = std.mem.trim(u8, ys, " ");
    const year = expandYear(std.fmt.parseInt(i64, ys, 10) catch return null);
    return sasDayChecked(year, mon, 1);
}

/// YYQw. informat: `yyyyQq` / `yyQq` / `yyyy:q` etc. (e.g. `2020Q2`, `2020:2`) →
/// SAS day of the 1st of the quarter's first month (Q1→Jan, Q2→Apr, Q3→Jul,
/// Q4→Oct) (Language Reference: Concepts "YYQw. Informat"). null if unparseable.
fn parseYyq(field: []const u8) ?i64 {
    const s = std.mem.trim(u8, field, " ");
    var i: usize = 0;
    while (i < s.len and std.ascii.isDigit(s[i])) i += 1;
    if (i == 0 or i >= s.len) return null; // need a year then a separator/quarter
    const year = expandYear(std.fmt.parseInt(i64, s[0..i], 10) catch return null);
    var qs = s[i..];
    if (qs.len > 0 and !std.ascii.isDigit(qs[0])) qs = qs[1..]; // skip Q / : / -
    qs = std.mem.trim(u8, qs, " ");
    const q = std.fmt.parseInt(i64, qs, 10) catch return null;
    if (q < 1 or q > 4) return null;
    return sasDayChecked(year, (q - 1) * 3 + 1, 1);
}

/// JULIANw. informat: packed Julian date `yyddd` / `yyyyddd` (e.g. `60011` /
/// `1960011` → 1960 day 11 = SAS day 10) (Language Reference: Concepts "JULIANw. Informat"). 2-digit
/// year → YEARCUTOFF via expandYear; day-of-year must fit the year (366 only in
/// leap years). null if unparseable.
fn parseJulian(field: []const u8) ?i64 {
    const s = std.mem.trim(u8, field, " ");
    if (std.mem.indexOfNone(u8, s, "0123456789") != null) return null;
    const split: usize = switch (s.len) {
        5 => 2,
        7 => 4,
        else => return null,
    };
    const year = expandYear(std.fmt.parseInt(i64, s[0..split], 10) catch return null);
    const doy = std.fmt.parseInt(i64, s[split..], 10) catch return null;
    if (doy < 1 or doy > (if (calendar.isLeap(year)) @as(i64, 366) else 365)) return null;
    const jan1 = sasDayChecked(year, 1, 1) orelse return null;
    return jan1 + doy - 1;
}

/// `yyyy-mm-dd` (or `yyyy/mm/dd`) or selected BASIC digit forms → SAS day
/// number, or null. Mode keeps the cross-read cases separate:
/// - extended_only: separated full dates only (E8601DA/DN oracle);
/// - packed8_ok: separated full dates plus packed yyyymmdd, no omitted pieces
///   (ANYDTDTE auto-detect);
/// - b8601_omitted_default: BASIC/B8601 read paths where omitted month/day
///   default to 1 (`2018` → 01JAN2018, `201809` → 01SEP2018).
/// ponytail: packed DATE only. A packed datetime keeps its `T` (`yyyymmddThhmmss`),
/// so parseDatetime still splits it and the date part lands here; a fully-packed
/// `yyyymmddhhmmss` (no T) is out of scope — add a length split in parseDatetime
/// if a fixture ever needs it.
fn parseIsoDate(s0: []const u8, mode: IsoDateMode) ?i64 {
    const s = std.mem.trim(u8, s0, " ");
    if (std.mem.indexOfNone(u8, s, "0123456789") == null) {
        return switch (mode) {
            .extended_only => null,
            .packed8_ok => if (s.len == 8) sasDayChecked(
                expandYear(std.fmt.parseInt(i64, s[0..4], 10) catch return null),
                std.fmt.parseInt(i64, s[4..6], 10) catch return null,
                std.fmt.parseInt(i64, s[6..8], 10) catch return null,
            ) else null,
            .b8601_omitted_default => switch (s.len) {
                4 => sasDayChecked(
                    expandYear(std.fmt.parseInt(i64, s[0..4], 10) catch return null),
                    1,
                    1,
                ),
                6 => sasDayChecked(
                    expandYear(std.fmt.parseInt(i64, s[0..4], 10) catch return null),
                    std.fmt.parseInt(i64, s[4..6], 10) catch return null,
                    1,
                ),
                8 => sasDayChecked(
                    expandYear(std.fmt.parseInt(i64, s[0..4], 10) catch return null),
                    std.fmt.parseInt(i64, s[4..6], 10) catch return null,
                    std.fmt.parseInt(i64, s[6..8], 10) catch return null,
                ),
                else => null,
            },
        };
    }
    var it = std.mem.tokenizeAny(u8, s, "-/");
    const y = expandYear(std.fmt.parseInt(i64, it.next() orelse return null, 10) catch return null);
    const default_omitted = mode == .b8601_omitted_default;
    const m = if (it.next()) |part| std.fmt.parseInt(i64, part, 10) catch return null else if (default_omitted) 1 else return null;
    const d = if (it.next()) |part| std.fmt.parseInt(i64, part, 10) catch return null else if (default_omitted) 1 else return null;
    if (it.next() != null) return null;
    if (m < 1 or m > 12 or d < 1 or d > 31) return null;
    return sasDayChecked(y, m, d);
}

// ── PROC IMPORT EFI date/time guessing (GAP-importtypes) ─────────────────────
// Base SAS 9.4 Procedures Guide, PROC IMPORT chapter, printed p. 1330 (pdf
// 1379): "All values are read in as character strings. If a Date and Time
// format or a numeric informat can be applied to the data value, the type is
// declared as numeric. Otherwise, the type remains character." The attached
// format FAMILY matches the recognised pattern — worked Example 1, printed
// p. 1340-41: `JAN2001` → informat+format MONYY7. DATEw. is recognised
// (`10MAY14` "becomes 10MAY14, which is a date value", p. 1326) and datetimes
// too (`06JAN2016:10:04:26` — "SAS might try to read it as a date", p. 1324);
// TIMEw. has no worked example — recognised under the same p. 1330 "Date and
// Time format" category rule. DOC-SILENT patterns stay character: mm/dd vs
// dd/mm slash dates (ambiguous order — the chapter never says which wins),
// ISO-8601 `T` datetimes, packed 8-digit dates (`20240305` — a plain number to
// EFI before any date informat is tried), and separator variants beyond the
// documented contiguous forms.
pub const ImportDateKind = enum { yymmdd, date, monyy, datetime, time };
pub const ImportDate = struct { kind: ImportDateKind, value: f64 };

/// EFI guess for ONE delimited field: the recognised pattern + its SAS numeric
/// value, or null when the field fits none of them (the caller keeps a
/// mixed/non-date column character). STRICT shapes — the INPUT-statement
/// parsers underneath are lenient by design (packed forms, period times, a
/// missing time defaulting to midnight); import guessing must not inherit that
/// leniency: a wrongly-detected date converts a readable string into a number
/// nobody can check by eye.
pub fn importDateGuess(field: []const u8) ?ImportDate {
    const f = std.mem.trim(u8, field, " ");
    if (f.len == 0) return null;
    // ISO date `yyyy-mm-dd` / `yyyy/mm/dd` — 4-digit year first (unambiguous
    // YMD order); parseIsoDate's packed 8-digit form is excluded (EFI reads
    // that as a plain number, never a date).
    if (f.len >= 8 and f.len <= 10 and std.mem.indexOfAny(u8, f, "-/") != null and allDigits(f[0..4])) {
        if (parseIsoDate(f, .extended_only)) |day| return .{ .kind = .yymmdd, .value = @floatFromInt(day) };
    }
    if (std.mem.indexOfScalar(u8, f, ':')) |colon| {
        // datetime `ddMONyy[yy]:hh:mm[:ss]` — BOTH sides strict: parseDatetime
        // alone would default a garbage time part to midnight.
        if (parseDDMMMYYYY(f[0..colon])) |day| {
            if (strictTime(f[colon + 1 ..])) |secs|
                return .{ .kind = .datetime, .value = @as(f64, @floatFromInt(day * 86400)) + secs };
        }
        // bare time `hh:mm[:ss]` (p. 1330 category rule — no worked example).
        if (strictTime(f)) |secs| return .{ .kind = .time, .value = secs };
        return null; // has a ':' but fits no date/time shape → character
    }
    // DATEw. `ddMONyy[yy]` — 1-2-digit day, contiguous (`10MAY14`, `05MAR2024`).
    if (parseDDMMMYYYY(f)) |day| return .{ .kind = .date, .value = @floatFromInt(day) };
    // MONYYw. `MONyy` / `MONyyyy` — contiguous, like the p. 1341 `JAN2001`
    // example; separator variants (`MAR-2020`) are DOC-SILENT → character.
    if ((f.len == 5 or f.len == 7) and allDigits(f[3..])) {
        if (parseMonyy(f)) |day| return .{ .kind = .monyy, .value = @floatFromInt(day) };
    }
    return null;
}

/// The attached-format NAME for an EFI-detected column; the width is the
/// caller's (the column's widest value, as EFI's $w./MONYY7. behave).
pub fn importDateFormatName(kind: ImportDateKind) []const u8 {
    return switch (kind) {
        .yymmdd => "YYMMDD",
        .date => "DATE",
        .monyy => "MONYY",
        .datetime => "DATETIME",
        .time => "TIME",
    };
}

fn allDigits(s: []const u8) bool {
    if (s.len == 0) return false;
    for (s) |c| if (!std.ascii.isDigit(c)) return false;
    return true;
}

/// Strict `hh:mm[:ss[.frac]]` (+ optional AM/PM) for import guessing: minutes
/// REQUIRED (a bare `10` is a number, never a time), fields in range —
/// parseTimeSecs itself accepts `10:99` and the period form `12.56`, both too
/// lenient here. Returns parseTimeSecs' value (AM/PM/fraction semantics kept).
fn strictTime(s0: []const u8) ?f64 {
    var s = std.mem.trim(u8, s0, " ");
    if (s.len > 2) {
        const tail = s[s.len - 2 ..];
        if (eqi(tail, "am") or eqi(tail, "pm")) s = std.mem.trimEnd(u8, s[0 .. s.len - 2], " ");
    }
    var it = std.mem.tokenizeScalar(u8, s, ':');
    const h = std.fmt.parseInt(u8, it.next() orelse return null, 10) catch return null;
    const m = std.fmt.parseInt(u8, it.next() orelse return null, 10) catch return null; // minutes required
    var sec: f64 = 0;
    if (it.next()) |t3| sec = std.fmt.parseFloat(f64, t3) catch return null;
    if (it.next() != null) return null; // at most hh:mm:ss
    if (h > 23 or m > 59 or sec >= 60) return null;
    return parseTimeSecs(s0); // non-null given the shape checked above
}

/// `hh:mm[:ss[.frac]]` (or the period-separated `hh.mm` form) with an optional
/// AM/PM suffix → seconds since midnight, keeping any sub-second fraction; null
/// if unparseable. TIMEw. informat rules (BUG-timeinformat): `:` or `.` separate
/// the fields (`12.56` → 12:56 = 46560), `PM` adds 12h except at 12 (12 PM =
/// noon = 43200), and 12 AM is hour 0. Shared by the INPUT statement (io.zig)
/// and the INPUT() function / readNumeric paths.
pub fn parseTimeSecs(s0: []const u8) ?f64 {
    var s = std.mem.trim(u8, s0, " ");
    if (s.len == 0) return null;
    var pm: ?bool = null; // true = PM suffix
    if (s.len > 2) {
        const tail = s[s.len - 2 ..];
        if (eqi(tail, "am") or eqi(tail, "pm")) {
            pm = eqi(tail, "pm");
            s = std.mem.trimEnd(u8, s[0 .. s.len - 2], " ");
        }
    }
    // A leading minus negates the whole time: `-1:00:00.5` is -3600.5 and
    // `-0:30` is -1800 (SAS 9.4), not -1 h plus the positive rest.
    const neg = s.len > 1 and s[0] == '-';
    if (neg) s = s[1..];
    var h: f64 = 0;
    var m: f64 = 0;
    var sec: f64 = 0;
    var it = std.mem.tokenizeScalar(u8, s, ':');
    const t1 = it.next() orelse return null;
    if (it.next()) |t2| {
        h = std.fmt.parseFloat(f64, t1) catch return null;
        m = std.fmt.parseFloat(f64, t2) catch return null;
        if (it.next()) |t3| sec = std.fmt.parseFloat(f64, t3) catch return null;
    } else if (std.mem.indexOfScalar(u8, t1, '.')) |dot| { // `hh.mm` — period separator
        h = std.fmt.parseFloat(f64, t1[0..dot]) catch return null;
        m = std.fmt.parseFloat(f64, t1[dot + 1 ..]) catch return null;
    } else {
        h = std.fmt.parseFloat(f64, t1) catch return null;
    }
    if (pm) |is_pm| {
        if (is_pm) {
            if (h < 12) h += 12;
        } else if (h == 12) h = 0;
    }
    const v = h * 3600 + m * 60 + sec;
    return if (neg) -v else v;
}

/// HHMMSSw. informat (BUG-hhmmssinformat): the `hh:mm:ss` colon form, OR
/// digit-packed `hhmmss`; a short packed field is LEFT-padded with zeros
/// (`124` → 012400 → 1:24:00 = 5040) and fractional seconds are ignored.
pub fn parseHhmmss(field: []const u8) ?f64 {
    const s = std.mem.trim(u8, field, " ");
    if (s.len == 0) return null;
    if (std.mem.indexOfScalar(u8, s, ':') != null) {
        const secs = parseTimeSecs(s) orelse return null;
        return @floor(secs); // HHMMSS ignores the fraction
    }
    if (s.len > 6) return null;
    for (s) |c| if (!std.ascii.isDigit(c)) return null;
    // SAS pads a short packed field on the LEFT to an even digit count, then on
    // the RIGHT to 6: "124" → "0124" → "012400" → 1:24:00 (HHMMSSw. doc).
    var buf = [_]u8{'0'} ** 6;
    const off: usize = s.len & 1;
    @memcpy(buf[off .. off + s.len], s);
    const h = std.fmt.parseInt(i64, buf[0..2], 10) catch unreachable; // digits only
    const m = std.fmt.parseInt(i64, buf[2..4], 10) catch unreachable;
    const sec = std.fmt.parseInt(i64, buf[4..6], 10) catch unreachable;
    return @floatFromInt(h * 3600 + m * 60 + sec);
}

/// The time half of an ISO 8601 field (E8601TM/B8601TM, and the part after the
/// `T` of E8601DT/B8601DT): the extended `hh:mm:ss[.f]` colon form reads via
/// parseTimeSecs, and a digit-packed run reads via parseHhmmss — the ISO BASIC
/// notation `hhmmss<ffffff>` (B8601TM p.623: `155300` → 57180; B8601DT p.619:
/// `20180915T155300` → 1852645980). BUG-8601packtime: the packed run used to
/// land in parseTimeSecs' no-separator branch and read as HOURS (155300×3600 =
/// 559080000) — silent wrong numerics on the informats' own doc examples.
/// Digits past `hhmmss` are the fraction (p.555's table: `155300322348` =
/// 15:53:00.322348); a short run is parseHhmmss' left-padded reduced form
/// (`1553` → 15:53:00). A trailing partial group is invalid (`14050` is not
/// `14:05:00`) — BUG-b8601dtpartialgroup. TIMEw. deliberately does NOT come
/// through here — packed digits are not TIMEw. grammar (p.722 documents only
/// separator forms), so its digit runs keep the whole-run-as-hours duration read.
fn parseIsoTimeSecs(s0: []const u8) ?f64 {
    const s = std.mem.trim(u8, s0, " ");
    if (s.len == 0) return null;
    if (!allDigits(s)) return parseIsoExtendedTimeSecs(s);
    if (s.len < 6 and (s.len & 1) == 1) return null;
    const secs = parseHhmmss(s[0..@min(s.len, 6)]) orelse return null;
    if (s.len <= 6) return secs;
    const frac = std.fmt.parseFloat(f64, s[6..]) catch return null;
    return secs + frac / std.math.pow(f64, 10, @floatFromInt(s.len - 6));
}

fn parseIsoExtendedTimeSecs(s: []const u8) ?f64 {
    var it = std.mem.splitScalar(u8, s, ':');
    const h = it.next() orelse return null;
    if (h.len != 2 or !allDigits(h)) return null;
    if (it.next()) |m| {
        if (m.len != 2 or !allDigits(m)) return null;
        if (it.next()) |sec| {
            if (std.mem.indexOfScalar(u8, sec, '.')) |dot| {
                if (dot != 2 or dot + 1 == sec.len or !allDigits(sec[0..dot]) or !allDigits(sec[dot + 1 ..])) return null;
            } else if (sec.len != 2 or !allDigits(sec)) return null;
        }
    }
    if (it.next() != null) return null;
    return parseTimeSecs(s);
}

fn monthAbbr(abbr: []const u8) ?i64 {
    for (months, 0..) |mn, i| if (eqi(abbr, mn)) return @intCast(i + 1);
    return null;
}

fn startsWithCI(s: []const u8, prefix: []const u8) bool {
    return s.len >= prefix.len and eqi(s[0..prefix.len], prefix);
}

const sas_epoch_days: i64 = 3653; // 1970-01-01 is SAS day 3653

/// Days from 1970-01-01 in the SAS calendar (calendar.zig; the inverse of
/// `civilFromDays`). SAS day = this + `sas_epoch_days`.
const daysFromCivil = calendar.daysFromCivil;

/// Render `v` per `spec_text` into an arena-owned string.
/// BUG-unknownfmtsilent: applying an unrecognized/unsupported format is a SAS
/// ERROR ("format not found") unless `options nofmterr`. We print the error and
/// set a flag the main loop turns into a non-zero exit, then still render a plain
/// fallback so the rest of the output survives. `options nofmterr` sets g_nofmterr.
var g_nofmterr: bool = false;
// pub so cross-file fail-loud tests (functions.zig readInformat routing) can
// save/reset the flag per D-003, like g_test_last_err/g_test_last_note below.
pub var g_fmt_error: bool = false;
/// TEST-quietnoise: in a test build the "format not found" message is captured here
/// (for the test to assert on) instead of going to stderr; the CLI still prints it.
var g_test_err_buf: [256]u8 = undefined;
pub var g_test_last_err: []const u8 = "";
pub fn setNoFmtErr(v: bool) void {
    g_nofmterr = v;
}
pub fn nofmterr() bool {
    return g_nofmterr;
}
pub fn formatErrored() bool {
    return g_fmt_error;
}
/// D-009 §5f — the documented-name lists that SPLIT the unknown-format and
/// unknown-informat catch-alls below (GAP-gapsexitingone, format slice). A name
/// reaching reportUnknownFormat/informatNotFound is either a real SAS 9.4
/// format opensas does not implement (gap → rc 2, "file an opensas issue") or
/// not a SAS format at all (typo → rc 1, "fix your SAS"). The SAS 9.4 Formats
/// and Informats: Reference closes the valid set in ONE place — the tick397j
/// predictor's best case — so these lists are its dictionary RE-DERIVED IN
/// FULL (D-018, never assembled from memory): every `^NAMEw[.d] Format$` /
/// `^NAMEw[.d] Informat$` heading in the Formats and Informats reference,
/// with the x-metavariable families expanded to each entry's OWN syntax-table
/// letters (MMDDYYxw. p.243 / DDMMYYxw. p.182 / YYMMDDxw. p.514 take
/// B/C/D/N/P/S; YYMMxw. p.516 / MMYYxw. p.249 / YYQxw. p.521 / YYQRxw. p.525
/// take C/D/N/P/S — no B). doc_inf_num also carries the nine informats the
/// volume names only by See-Also cross-reference into the NLS Reference Guide
/// (EURO/EUROX pp.215/218, NENGO p.257, NLMNY/NLMNYI pp.408/410,
/// NLNUM/NLNUMI pp.412/413, NLPCT/NLPCTI pp.415/417) — D-018's TEMP/DDE
/// shape: real, documented in a volume this repo does not carry. Char-ness is
/// part of the name: real SAS scopes format lookup by type, so `$date9.` is
/// "format $DATE not found" (user error) even though DATEw. exists — the char
/// and numeric sets are separate lists. Self-maintaining: reaching a
/// catch-all already means unimplemented, so implementing a format later
/// needs no list edit here.
const doc_fmt_num = [_][]const u8{
    "b8601da", "b8601dn", "b8601dt", "b8601dx", "b8601dz", "b8601lx", "b8601lz", "b8601tm", "b8601tx",
    "b8601tz", "best", "bestd", "binary", "comma", "commax", "d", "date", "dateampm", "datetime", "day",
    "ddmmyy", "ddmmyyb", "ddmmyyc", "ddmmyyd", "ddmmyyn", "ddmmyyp", "ddmmyys", "dollar", "dollarx",
    "downame", "dtdate", "dtmonyy", "dtwkdatx", "dtyear", "dtyyqc", "e", "e8601da", "e8601dn", "e8601dt",
    "e8601dx", "e8601dz", "e8601lx", "e8601lz", "e8601tm", "e8601tx", "e8601tz", "euro", "eurox", "f",
    "float", "fract", "hex", "hhmm", "hour", "ib", "ibr", "ieee", "julday", "julian", "mdyampm", "mmddyy",
    "mmddyyb", "mmddyyc", "mmddyyd", "mmddyyn", "mmddyyp", "mmddyys", "mmss", "mmyy", "mmyyc", "mmyyd",
    "mmyyn", "mmyyp", "mmyys", "monname", "month", "monyy", "negparen", "nengo", "nlbest", "nldate",
    "nldatel", "nldatem", "nldatemd", "nldatemdl", "nldatemdm", "nldatemds", "nldatemn", "nldates",
    "nldatew", "nldatewn", "nldateym", "nldateyml", "nldateymm", "nldateyms", "nldateyq", "nldateyql",
    "nldateyqm", "nldateyqs", "nldateyr", "nldateyw", "nldatm", "nldatmap", "nldatmdt", "nldatml",
    "nldatmm", "nldatmmd", "nldatmmdl", "nldatmmdm", "nldatmmds", "nldatmmn", "nldatms", "nldatmtm",
    "nldatmtz", "nldatmw", "nldatmwn", "nldatmwz", "nldatmym", "nldatmyml", "nldatmymm", "nldatmyms",
    "nldatmyq", "nldatmyql", "nldatmyqm", "nldatmyqs", "nldatmyr", "nldatmyw", "nldatmz", "nlmniaed",
    "nlmniaud", "nlmnibgn", "nlmnibrl", "nlmnicad", "nlmnichf", "nlmnicny", "nlmniczk", "nlmnidkk",
    "nlmnieek", "nlmniegp", "nlmnieur", "nlmnigbp", "nlmnihkd", "nlmnihrk", "nlmnihuf", "nlmniidr",
    "nlmniils", "nlmniinr", "nlmnijpy", "nlmnikrw", "nlmniltl", "nlmnilvl", "nlmnimop", "nlmnimxn",
    "nlmnimyr", "nlmninok", "nlmninzd", "nlmnipln", "nlmnirub", "nlmnisek", "nlmnisgd", "nlmnithb",
    "nlmnitry", "nlmnitwd", "nlmniusd", "nlmnizar", "nlmnlaed", "nlmnlaud", "nlmnlbgn", "nlmnlbrl",
    "nlmnlcad", "nlmnlchf", "nlmnlcny", "nlmnlczk", "nlmnldkk", "nlmnleek", "nlmnlegp", "nlmnleur",
    "nlmnlgbp", "nlmnlhkd", "nlmnlhrk", "nlmnlhuf", "nlmnlidr", "nlmnlils", "nlmnlinr", "nlmnljpy",
    "nlmnlkrw", "nlmnlltl", "nlmnllvl", "nlmnlmop", "nlmnlmxn", "nlmnlmyr", "nlmnlnok", "nlmnlnzd",
    "nlmnlpln", "nlmnlrub", "nlmnlsek", "nlmnlsgd", "nlmnlthb", "nlmnltry", "nlmnltwd", "nlmnlusd",
    "nlmnlzar", "nlmny", "nlmnyi", "nlnum", "nlnumi", "nlpct", "nlpcti", "nlpctn", "nlpctp", "nlpvalue",
    "nlstrmon", "nlstrqtr", "nlstrwk", "nltimap", "nltime", "numx", "octal", "oddsr", "pd", "pdjulg",
    "pdjuli", "percent", "percentn", "pib", "pibr", "pk", "pvalue", "qtr", "qtrr", "rb", "roman", "s370ff",
    "s370fib", "s370fibu", "s370fpd", "s370fpdu", "s370fpib", "s370frb", "s370fzd", "s370fzdl", "s370fzds",
    "s370fzdt", "s370fzdu", "sizek", "ssn", "time", "timeampm", "tod", "vaxrb", "vmszn", "weekdate",
    "weekdatx", "weekday", "weeku", "weekv", "weekw", "worddate", "worddatx", "wordf", "words", "year",
    "yymm", "yymmc", "yymmd", "yymmdd", "yymmddb", "yymmddc", "yymmddd", "yymmddn", "yymmddp", "yymmdds",
    "yymmn", "yymmp", "yymms", "yymon", "yyq", "yyqc", "yyqd", "yyqn", "yyqp", "yyqr", "yyqrc", "yyqrd",
    "yyqrn", "yyqrp", "yyqrs", "yyqs", "yyqz", "yyweeku", "yyweekv", "yyweekw", "z", "zd",
};

const doc_fmt_char = [_][]const u8{
    "ascii", "base64x", "binary", "char", "cstr", "ebcdic", "hex", "msgcase", "n8601b", "n8601ba",
    "n8601e", "n8601ea", "n8601eh", "n8601ex", "n8601h", "n8601x", "octal", "quote", "reverj", "revers",
    "upcase", "uuid", "varying",
};

const doc_inf_num = [_][]const u8{
    "anydtdte", "anydtdtm", "anydttme", "b8601ci", "b8601da", "b8601dj", "b8601dn", "b8601dt", "b8601dx",
    "b8601dz", "b8601lx", "b8601tm", "b8601tx", "b8601tz", "binary", "bits", "bz", "cb", "comma", "commax",
    "date", "datetime", "ddmmyy", "e8601da", "e8601dn", "e8601dt", "e8601dx", "e8601dz", "e8601lx",
    "e8601lz", "e8601tm", "e8601tx", "e8601tz", "euro", "eurox", "float", "hex", "hhmmss", "ib", "ibr",
    "ieee", "julian", "mdyampm", "mmddyy", "monyy", "msec", "nengo", "nlmny", "nlmnyi", "nlnum", "nlnumi",
    "nlpct", "nlpcti", "numx", "octal", "pd", "pdjulg", "pdjuli", "pdtime", "percent", "pib", "pibr", "pk",
    "punch", "rb", "rmfdur", "rmfstamp", "row", "s370ff", "s370fib", "s370fibu", "s370fpd", "s370fpdu",
    "s370fpib", "s370frb", "s370fzd", "s370fzdb", "s370fzdl", "s370fzds", "s370fzdt", "s370fzdu",
    "shrstamp", "smfstamp", "stimer", "time", "todstamp", "trailsgn", "tu", "vaxrb", "vmszn", "weeku",
    "weekv", "weekw", "ymddttm", "yymmdd", "yymmn", "yyq", "zd", "zdb", "zdv",
};

const doc_inf_char = [_][]const u8{
    "ascii", "base64x", "binary", "cb", "char", "charzb", "ebcdic", "hex", "n8601b", "n8601e", "octal",
    "phex", "quote", "upcase", "uuid", "varying",
};

fn inDocList(list: []const []const u8, name: []const u8) bool {
    for (list) |k| if (eqi(name, k)) return true;
    return false;
}

/// Is `name` a SAS 9.4 FORMAT the reference's dictionary names (write side)?
/// `is_char` selects the $-prefixed half of the dictionary.
pub fn isDocumentedFormat(name: []const u8, is_char: bool) bool {
    return inDocList(if (is_char) &doc_fmt_char else &doc_fmt_num, name);
}

/// Is `name` a SAS 9.4 INFORMAT the reference names (read side) — the local
/// dictionary plus the See-Also-named NLS-guide informats?
pub fn isDocumentedInformat(name: []const u8, is_char: bool) bool {
    return inDocList(if (is_char) &doc_inf_char else &doc_inf_num, name);
}

/// Fail loud on an unrecognized/unsupported format `name` (BUG-unknownfmtsilent,
/// BUG-charfmtsink). Shared by the numeric tail and the `$`-char branch so both
/// paths report identically; the caller still renders a plain fallback afterwards.
/// D-009 §5f: a name the 9.4 dictionary NAMES is an opensas gap (markGap → rc 2);
/// anything else is the user's typo and stays rc 1 — same message either way.
fn reportUnknownFormat(name: []const u8, is_char: bool) void {
    if (g_nofmterr) return;
    if (isDocumentedFormat(name, is_char)) diag.markGap();
    g_fmt_error = true;
    // TEST-quietnoise: capture in a test build so the green gate stays clean;
    // the CLI still prints ERROR: to stderr (fail-loud unchanged).
    if (@import("builtin").is_test) {
        g_test_last_err = std.fmt.bufPrint(&g_test_err_buf, "The format {s} was not found or could not be loaded.", .{name}) catch "format-not-found";
    } else {
        std.debug.print("ERROR: The format {s} was not found or could not be loaded.\n", .{name});
    }
}

/// BUG-charfmtonnum: a `$` (character) format applied to a NUMERIC value — SAS
/// 9.4 is a compile-time error (a character format cannot be used with a
/// numeric variable); we silently coerced the number to text (D-002). Same
/// loud-then-fallback shape (and TEST-quietnoise capture) as
/// reportUnknownFormat; the caller still renders the raw value afterwards.
fn reportCharFmtOnNumeric(spec_text: []const u8) void {
    if (g_nofmterr) return;
    g_fmt_error = true;
    if (@import("builtin").is_test) {
        g_test_last_err = std.fmt.bufPrint(&g_test_err_buf, "The character format {s} cannot be used with a numeric value.", .{spec_text}) catch "char-fmt-on-numeric";
    } else {
        std.debug.print("ERROR: The character format {s} cannot be used with a numeric value.\n", .{spec_text});
    }
}

/// Effective character-ness of a format spec for the STATEMENT-level type
/// checks (NOTE-fmtnumoncharcoerce: exec.declareStmt, PROC PRINT/DATASETS,
/// groupFormats): a leading `$`, or a char-typed user format referenced
/// $-lessly — SAS resolves those by name + value type (QA-charfmtnodollar),
/// so on a char variable they are NOT a mismatch.
pub fn specIsChar(spec_text: []const u8) bool {
    const spec = parseSpec(spec_text);
    if (spec.is_char) return true;
    if (spec.name.len == 0) return false;
    for (user_catalog) |uf| if (uf.is_char and eqi(uf.name, spec.name)) return true;
    return false;
}

/// NOTE-fmtnumoncharcoerce: the mirror of BUG-charfmtonnum — a numeric format
/// applied to a CHARACTER value. SAS rejects the ASSOCIATION at compile time
/// (Formats & Informats Ref printed p.7: the FORMAT statement associates char
/// vars with char formats and numeric vars with numeric formats; p.5: an
/// incompatible format falls back to an analogous format of the other type or
/// ERRORs — never a silent coerce). The FORMAT/ATTRIB statement surfaces now
/// check at compile time (exec.declareStmt, PROC PRINT/DATASETS, groupFormats);
/// a value that still reaches here (a stale descriptor, a PUT/put() spec) used
/// to be parsed as a number — 'abc' → missing → '.' — DESTROYING the cell with
/// exit 0. Same loud-then-fallback shape as reportCharFmtOnNumeric: the caller
/// renders the raw text afterwards.
fn reportNumFmtOnChar(spec_text: []const u8) void {
    if (g_nofmterr) return;
    g_fmt_error = true;
    if (@import("builtin").is_test) {
        g_test_last_err = std.fmt.bufPrint(&g_test_err_buf, "The numeric format {s} cannot be used with a character value.", .{spec_text}) catch "num-fmt-on-char";
    } else {
        std.debug.print("ERROR: The numeric format {s} cannot be used with a character value.\n", .{spec_text});
    }
}

/// A PICTURE applied to a value whose scaled magnitude is 1E16 or more — SAS
/// writes an E-notation form opensas does not implement (a gap, rc 2).
fn reportPictureLarge(name: []const u8) void {
    if (g_nofmterr) return;
    g_fmt_error = true;
    diag.markGap();
    if (@import("builtin").is_test) {
        g_test_last_err = std.fmt.bufPrint(&g_test_err_buf, "PICTURE format {s}: a value scaled to 1E16 or more is not supported.", .{name}) catch "picture-large";
    } else {
        std.debug.print("ERROR: PICTURE format {s}: a value scaled to 1E16 or more is not supported.\n", .{name});
    }
}

/// A nested-format label chain (`=[fmtname]`) looped back on itself — SAS:
/// "ERROR: Format reference is circular". Same loud-then-fallback pattern (and
/// TEST-quietnoise capture) as reportUnknownFormat.
fn reportCircularFormat(name: []const u8) void {
    if (g_nofmterr) return;
    g_fmt_error = true;
    if (@import("builtin").is_test) {
        g_test_last_err = std.fmt.bufPrint(&g_test_err_buf, "Format reference is circular: {s}.", .{name}) catch "circular-format";
    } else {
        std.debug.print("ERROR: Format reference is circular: {s}.\n", .{name});
    }
}

/// Numeric format names the plain renderer legitimately handles — everything else
/// reaching the numeric fallback is a typo / unsupported name that must fail loud.
fn isKnownNumFmt(name: []const u8) bool {
    if (name.len == 0) return true; // plain w.d / Fw.
    const known = [_][]const u8{ "f", "comma", "commax", "dollar", "dollarx", "negparen", "nlnum" };
    for (known) |k| if (eqi(name, k)) return true;
    return false;
}

/// Informat names the READ paths legitimately handle — plain numeric aliases,
/// COMMA/DOLLAR family, PERCENT, and the implemented date/time informats. Anything
/// else reaching a numeric-read fallback is unimplemented/typo → fail loud
/// (BUG-informatreadloud). Shared by readNumeric (INPUT stmt) and functions.zig
/// readInformat (INPUT() function). Date-name informats are listed too so a caller
/// that routes them here does not false-trip; `spec.name` is already lowercased-safe
/// via eqi. `e` is the Ew.d w.d alias (NOTE-informatlow-tick245 #9), NOT a
/// stand-in for the digit-bearing E8601 names — parseSpec preserves those whole
/// (it peels only the TRAILING width digits, QA-e8601put), so they are listed
/// verbatim. There is deliberately NO `b`: B8601 names survive parseSpec too,
/// and a bare `b` would silence unsupported B8601 names that still lack read
/// branches.
pub fn isKnownInformat(name: []const u8) bool {
    if (name.len == 0) return true; // plain w.d
    const known = [_][]const u8{
        "f",      "best",     "z",       "e",       "d",     "numx", "bz", // plain numeric
        "comma",  "commax",   "dollar",  "dollarx", "nlnum", "percent",
        "hex",    "octal", // GAP-hexinformat/octalinformat: digit-string informats
        "date",   "mmddyy",   "ddmmyy",  "yymmdd",  "monyy", "yyq",  "yyqc",
        "time",   "hhmmss",   "datetime", "tod",    "julian",
        "anydtdte", "anydtdtm", "anydttme", // GAP-anydtinformat
        "e8601da", "e8601dn", "e8601dt", "e8601dz", "e8601tm", // GH#5a: dn/dz
        "b8601da", "b8601dn", "b8601dt", "b8601dz", "b8601tm",
    };
    for (known) |k| if (eqi(name, k)) return true;
    return false;
}

/// Read-side twin of the write-side unknown-format fail-loud (BUG-informatreadloud):
/// flag the run as errored (→ non-zero exit via formatErrored) and report, unless
/// `options nofmterr`. Message mirrors the write side, captured in a test build.
/// SAS "Invalid numeric data" NOTE for a plain `w.d` field with an embedded blank
/// (BUG-numembeddedblank): the value reads as missing, but this is a NOTE, not an
/// ERROR — the run is NOT failed (unlike informatNotFound), matching the
/// diags.note path the implicit char→num conversion uses. Captured in a test
/// build so a fail-loud test can assert it (TEST-quietnoise); the CLI prints it.
var g_test_note_buf: [256]u8 = undefined;
pub var g_test_last_note: []const u8 = "";
/// NOTE-inputinvalidnote dedupe: set when a numeric read already emitted its
/// own invalid-data NOTE (this plain-w.d embedded-blank path), so io.zig's
/// p.518 reporter doesn't print a SECOND note for the same field (SAS prints
/// one). io.zig's readNum clears it per field read; single-threaded.
pub var read_noted: bool = false;
fn invalidNumeric(field: []const u8) Value {
    read_noted = true;
    // NOTE-invalidnumdataloc (GH#78): no "at line N column M" tail — the
    // informat layer sees only the field text; the record line/column lives up
    // in io.zig's noteInvalidNum (which already prints the REAL position for
    // every other invalid-read path). A frozen 0/0 was a lie, so the position
    // is omitted — and the test capture is byte-identical to the CLI text.
    const msg = "Invalid numeric data, '{s}'.";
    if (@import("builtin").is_test) {
        g_test_last_note = std.fmt.bufPrint(&g_test_note_buf, msg, .{field}) catch "invalid-numeric-data";
    } else {
        std.debug.print("NOTE: " ++ msg ++ "\n", .{field});
    }
    return Value.missing;
}

/// BUG-fmtwidthunbounded: reject a width beyond the SAS maximum (numeric 32 /
/// $char 32767) with a loud ERROR (→ non-zero exit via formatErrored; captured
/// in a test build, TEST-quietnoise) and clamp to the cap so any downstream
/// w-fed alloc stays bounded — mirroring the unknown-format loud-then-fallback
/// pattern (BUG-unknownfmtsilent). `options nofmterr` suppresses it, like the
/// other format errors.
fn checkWidth(spec_text: []const u8, spec: Spec) usize {
    const cap = widthCap(spec);
    if (spec.w <= cap) return spec.w;
    if (!g_nofmterr) {
        g_fmt_error = true;
        if (@import("builtin").is_test) {
            g_test_last_err = std.fmt.bufPrint(&g_test_err_buf, "Width specified for format {s} is invalid (maximum {d}).", .{ spec_text, cap }) catch "invalid-format-width";
        } else {
            std.debug.print("ERROR: Width specified for format {s} is invalid (maximum {d}).\n", .{ spec_text, cap });
        }
    }
    return cap;
}

/// The largest width SAS accepts for a format.
fn widthCap(spec: Spec) usize {
    // WORDS is a text-producing numeric format: SAS renders it at any width.
    return if (spec.is_char or eqi(spec.name, "words")) 32767 else if (eqi(spec.name, "e8601dz") or eqi(spec.name, "b8601dz")) 35 else if (eqi(spec.name, "weekdate") or eqi(spec.name, "weekdatx") or eqi(spec.name, "dtwkdatx")) 37 else if (eqi(spec.name, "dateampm")) 40 else if (eqi(spec.name, "nldate")) 200 else 32;
}

/// The compile-time half of checkWidth + numWidthRange: the ERROR text for a
/// format spec whose explicit width SAS rejects when it compiles the step
/// (`percent3.`, `hour1.`, `33.2`: ERROR 29-185, the step does not run), or
/// null. No side effect. A user format of that name, a name the dictionary
/// does not list, a width-less spec and `options nofmterr` pass. The per-renderer ranges stay run-time checks.
pub fn staticWidthError(arena: std.mem.Allocator, spec_text: []const u8) Error!?[]const u8 {
    if (g_nofmterr) return null;
    const spec = parseSpec(spec_text);
    if (spec.w == 0) return null;
    for (user_catalog) |uf| if (eqi(uf.name, spec.name)) return null;
    // an unknown name is reported where it is used, not here
    if (spec.name.len > 0 and !isDocumentedFormat(spec.name, spec.is_char)) return null;
    const cap = widthCap(spec);
    if (spec.w > cap) return try std.fmt.allocPrint(arena, "Width specified for format {s} is invalid (maximum {d}).", .{ spec_text, cap });
    if (spec.is_char) return null;
    const r = numWidthRange(spec.name) orelse return null;
    if (spec.w >= r[0] and spec.w <= r[1]) return null;
    if (r[1] == std.math.maxInt(usize))
        return try std.fmt.allocPrint(arena, "Width specified for format {s} is invalid (minimum {d}).", .{ spec_text, r[0] });
    return try std.fmt.allocPrint(arena, "Width specified for format {s} is invalid (valid {d}-{d}).", .{ spec_text, r[0], r[1] });
}

/// GH#2 ISS-e8601dt-width: the PER-FORMAT width range — a documented `w Range`
/// that the global checkWidth cap above can't express (it accepts 10/15/27
/// silently). SAS rejects them (`ERROR 29-185: Width specified for format
/// E8601DT is invalid.`), a user-program error → the rc 1 class via g_fmt_error,
/// NOT the unsupported-feature rc 2. Same emission shape as checkWidth: loud
/// then continue, captured in a test build, suppressed by `options nofmterr`.
/// `w == 0` is "width unspecified" → the format's default, always valid.
fn checkWidthRange(spec_text: []const u8, w: usize, lo: usize, hi: usize) void {
    if (w == 0 or (lo <= w and w <= hi)) return;
    if (g_nofmterr) return;
    g_fmt_error = true;
    if (hi == std.math.maxInt(usize)) { // a minimum only (numWidthRange)
        if (@import("builtin").is_test) {
            g_test_last_err = std.fmt.bufPrint(&g_test_err_buf, "Width specified for format {s} is invalid (minimum {d}).", .{ spec_text, lo }) catch "invalid-format-width";
        } else {
            std.debug.print("ERROR: Width specified for format {s} is invalid (minimum {d}).\n", .{ spec_text, lo });
        }
        return;
    }
    if (@import("builtin").is_test) {
        g_test_last_err = if (lo == hi)
            std.fmt.bufPrint(&g_test_err_buf, "Width specified for format {s} is invalid (must be {d}).", .{ spec_text, lo }) catch "invalid-format-width"
        else
            std.fmt.bufPrint(&g_test_err_buf, "Width specified for format {s} is invalid (valid {d}-{d}).", .{ spec_text, lo, hi }) catch "invalid-format-width";
    } else if (lo == hi) {
        std.debug.print("ERROR: Width specified for format {s} is invalid (must be {d}).\n", .{ spec_text, lo });
    } else {
        std.debug.print("ERROR: Width specified for format {s} is invalid (valid {d}-{d}).\n", .{ spec_text, lo, hi });
    }
}

/// Per-format decimal-precision guard for formats whose entries document a
/// narrower `.d` range than ordinary numeric formats. SAS reports this as
/// ERROR 30-185; keep it in the user-program error class, twin to width errors.
fn checkDecimalRange(spec_text: []const u8, d: usize, hi: usize) void {
    checkDecimalRangeMin(spec_text, d, 0, hi);
}

fn checkDecimalRangeMin(spec_text: []const u8, d: usize, lo: usize, hi: usize) void {
    if (d >= lo and d <= hi) return;
    if (g_nofmterr) return;
    g_fmt_error = true;
    if (@import("builtin").is_test) {
        g_test_last_err = std.fmt.bufPrint(&g_test_err_buf, "Decimal specified for format {s} is invalid (valid {d}-{d}).", .{ spec_text, lo, hi }) catch "invalid-format-decimal";
    } else {
        std.debug.print("ERROR: Decimal specified for format {s} is invalid (valid {d}-{d}).\n", .{ spec_text, lo, hi });
    }
}

/// Set when an informat failed to load; the INPUTN/INPUTC NOTE names
/// argument 2 then (functions.zig clears it before each read).
pub var informat_missed: bool = false;

pub fn informatNotFound(name: []const u8, is_char: bool) void {
    informat_missed = true;
    if (g_nofmterr) return;
    if (isDocumentedInformat(name, is_char)) diag.markGap(); // D-009 §5f — write-side twin above
    g_fmt_error = true;
    if (@import("builtin").is_test) {
        g_test_last_err = std.fmt.bufPrint(&g_test_err_buf, "The informat {s} was not found or could not be loaded.", .{name}) catch "informat-not-found";
    } else {
        std.debug.print("ERROR: The informat {s} was not found or could not be loaded.\n", .{name});
    }
}

pub fn apply(arena: std.mem.Allocator, v: Value, spec_text: []const u8) Error![]const u8 {
    return applyNest(arena, v, spec_text, 0);
}

/// `apply` + a nested-format depth counter: a VALUE entry whose label is a
/// bracketed format spec (`range=[fmtname w.d]`, SAS directed formatting) renders
/// the value under THAT spec — resolved by re-applying here (BUG-fmtnestlabel).
fn applyNest(arena: std.mem.Allocator, v: Value, spec_text: []const u8, depth: u8) Error![]const u8 {
    var spec = parseSpec(spec_text);
    // BUG-charfmtonnum: a `$` (char) format on a NUMERIC value is a SAS
    // compile-time error — flag it loud (D-002) before any renderer silently
    // coerces the number to text, then fall through and render the raw value
    // so the rest of the output survives. The reverse direction (numeric
    // format on a char value) is NOTE-fmtnumoncharcoerce — checked below, once
    // the char-spec renderers have been routed away. "$." is exempt: the
    // FORMAT-removal form `format x;` rides it as a deliberately TYPE-AGNOSTIC
    // default sentinel (BUG-formatremoval), not a real char format.
    if (spec.is_char and v == .num and !eqi(spec_text, "$.") and !eqi(spec_text, ".")) reportCharFmtOnNumeric(spec_text);
    // A user-defined PICTURE format renders the value through its digit template
    // (PICTURE-format). Checked before VALUE lookup so a picture's template is
    // never mistaken for a literal label.
    if (pictureEntryFor(v, spec)) |hit| return renderPicture(arena, valToNum(v), hit.e, if (spec.w == 0) hit.default_w else spec.w, spec.name);
    // A user-defined VALUE format wins over every built-in: `put(x, sexf.)` shows
    // the decoded label (BUG-userformat).
    if (lookupUserFmt(v, spec)) |e| {
        if (e.nested) {
            // `value a 1=[a.]` chains back to itself — unbounded recursion. SAS
            // errors ("format reference is circular"); cap the chain and fail
            // loud, then render the raw value so the rest of the output lands.
            if (depth >= 16) {
                reportCircularFormat(spec.name);
                return switch (v) {
                    .str => |s| renderChar(arena, s, 0),
                    .num => renderNum(arena, valToNum(v), 0, 0, false, false, false),
                };
            }
            return applyNest(arena, v, e.label, depth + 1);
        }
        // BUG-fmtlabelwidth: an explicit width on the format (`f4.`) truncates the
        // matched label to w chars (keeping the first w) and blank-pads a shorter
        // one to w — SAS left-justifies a value label into its field. renderChar
        // returns the label verbatim when w==0 (`f.` → format default width), so
        // the width-less path is unchanged.
        // A CNTLIN= DEFAULT narrower/wider than the longest label is the
        // width-less width: the label truncates or pads to it, as in SAS.
        return renderChar(arena, e.label, if (spec.w == 0) userFmtSetDefault(v, spec) else spec.w);
    }
    // SAS caps a format width (numeric 32 / $char 32767) and rejects larger at
    // compile time; the uncapped parseSpec width fed `arena.alloc(u8, w)`
    // directly, so `put x 33.2` silently over-widened and w=4294967296 hung on
    // a ~4 GB alloc (BUG-fmtwidthunbounded). After the user-format lookups so a
    // defined VALUE format's width-free label render is untouched.
    spec.w = checkWidth(spec_text, spec);
    // BUG-bestwidthless: an explicit width outside a format's range is a
    // compile error in SAS (`percent3.`: "ERROR 29-185: Width specified for
    // format PERCENT is invalid."), not an asterisk fill.
    if (!spec.is_char) if (numWidthRange(spec.name)) |r| checkWidthRange(spec_text, spec.w, r[0], r[1]);
    // GAP-fmtdefwidth-num: a named numeric format with NO explicit width renders
    // at its documented SAS DEFAULT width, right-justified into it (SAS 9.4
    // Formats Reference: COMMA/COMMAX/DOLLAR/DOLLARX/NEGPAREN/PERCENT all default
    // to 6) — `put 0.5 percent.` is "   50%", not "50%". w==0 used to mean
    // natural width / no padding here. BEST (12, below) and the date/time formats
    // carry their own defaults; NLNUM/Z keep prior behavior (unverified default).
    if (spec.w == 0 and (eqi(spec.name, "comma") or eqi(spec.name, "commax") or
        eqi(spec.name, "dollar") or eqi(spec.name, "dollarx") or
        eqi(spec.name, "negparen") or eqi(spec.name, "percent") or eqi(spec.name, "percentn") or
        // GAP-fmtwrite-unimpl: EURO/EUROX (pp.215/218, Default 6) and the
        // locale-invariant NLPCTI/NLPCTN (pp.417/418, Default 6).
        eqi(spec.name, "euro") or eqi(spec.name, "eurox") or
        eqi(spec.name, "nlpcti") or eqi(spec.name, "nlpctn") or
        // NLNUM. is NLNUM6. (SAS 9.4: `put 1234567 nlnum.` is `1.23E6`).
        eqi(spec.name, "nlnum"))) spec.w = 6;
    // Width-less F/Z/E/HEX/WORDS render at their SAS defaults too (SAS 9.4 runs:
    // `put(1.5,f.)` and `put(1.5,z.)` are `2` — width 1, so `put(12,f.)` is `*`;
    // `put(1.5,e.)` is `1.50000E+00`; `put(1.5,hex.)` is `00000001`;
    // `put(1234,words.)` is `one thous*`). $HEX keeps twice the value length.
    if (spec.w == 0 and !spec.is_char) {
        if (eqi(spec.name, "f") or eqi(spec.name, "z")) spec.w = 1 else if (eqi(spec.name, "e")) spec.w = 12 else if (eqi(spec.name, "hex")) spec.w = 8 else if (eqi(spec.name, "words") or eqi(spec.name, "wordf")) spec.w = 10 else if (eqi(spec.name, "octal")) spec.w = 3 else if (eqi(spec.name, "binary")) spec.w = 8;
    }
    // BUG-fmtdefwidth-date: the width-less DATE formats do the same — render at
    // the documented DEFAULT width (MONYY/JULIAN 5 ⇒ 2-digit year: `put x monyy.`
    // is `JUL20`, not `JUL2020`; word/name formats pad into their field). w==0
    // used to mean "widest natural form" here. Explicit widths are untouched.
    if (spec.w == 0) spec.w = dateDefaultWidth(spec.name);
    // HEX (before the char branch, so `$HEXw.` isn't treated as a plain char pad):
    // `$HEXw.` hex-encodes each byte of a character value (md5/sha/crc digests →
    // hex), `HEXw.` hex-encodes a numeric value's integer part (BUG-hexformat).
    if (eqi(spec.name, "hex")) {
        if (spec.is_char) return renderHexChar(arena, try valToStr(arena, v), spec.w);
        return renderHexNum(arena, valToNum(v), spec.w);
    }
    if (spec.is_char or eqi(spec.name, "char")) {
        // $UPCASEw./$LOWCASEw. FORMATS transform case before padding — the
        // write-side twin of the $UPCASE informat (BUG-upcaseinformat). They
        // used to fall into the plain char pad and leak the original case
        // (BUG-upcaseformat).
        const raw = try valToStr(arena, v);
        // $QUOTEw. wraps the value in double quotes, DOUBLING an embedded `"` —
        // the same CSV/DSD escape the QUOTE() function (charfns.zig), the FILE
        // DSD writer and PROC EXPORT already use, and the rule the INFILE DSD
        // reader collapses back (BUG-dsddoublequote). Without doubling, a value
        // carrying a `"` quoted out as `"a"b"` — unreadable by any DSD reader,
        // opensas's own included (NOTE-fmtquotedouble: round-trip a"b ↔ "a""b").
        if (eqi(spec.name, "quote")) {
            var q: std.ArrayList(u8) = .empty;
            try q.append(arena, '"');
            // $QUOTE drops the value's trailing blanks (a $10 variable holding
            // 'ab' renders "ab"); leading blanks stay inside the quotes.
            for (std.mem.trimEnd(u8, raw, " ")) |c| {
                if (c == '"') try q.append(arena, '"');
                try q.append(arena, c);
            }
            try q.append(arena, '"');
            return renderChar(arena, q.items, spec.w);
        }
        const cased = if (eqi(spec.name, "upcase"))
            try std.ascii.allocUpperString(arena, raw)
        else if (eqi(spec.name, "lowcase"))
            try std.ascii.allocLowerString(arena, raw)
        else
            raw;
        // BUG-charfmtsink: an unknown `$NAME` (not a built-in `$.`/`$CHAR`/
        // `$UPCASE`/`$LOWCASE`/`$QUOTE`/`$HEX`, and not a defined user format)
        // used to fall through to a plain pad — a silent sink. Fail loud like
        // the numeric tail, then still render the raw pad so output survives.
        // `$VARYINGw.` with no length variable (PUT(), PUTC, FORMAT) writes
        // like `$w.`; the PUT statement applies the length itself.
        const known = spec.name.len == 0 or eqi(spec.name, "char") or
            eqi(spec.name, "upcase") or eqi(spec.name, "lowcase") or eqi(spec.name, "varying");
        if (!known and !isUserFmtName(v, spec)) reportUnknownFormat(spec.name, true);
        // Unmatched user CHAR format with no explicit width → truncate to the
        // format's default width (longest label, GH#63). Built-in `$.`/`$w.`
        // names no user format → w stays 0 → value as-is (untouched).
        const w = if (spec.w == 0) userFmtDefaultWidth(v, spec) else spec.w;
        return renderChar(arena, cased, w);
    }
    // NOTE-fmtnumoncharcoerce: every spec below here is numeric, so a char
    // value reaching this point is the destructive mismatch — report it loud
    // and render the raw text (the analogous-format fallback of Formats Ref
    // p.5), never the silent '.'. A DEFINED user format is exempt: its
    // value-type-aware lookup above resolves a match, and a range miss renders
    // raw at the numeric tail (BUG-formatexclrange / QA-charfmtnomatch).
    if (v == .str and !isUserFmtName(v, spec)) {
        reportNumFmtOnChar(spec_text);
        return renderChar(arena, v.str, spec.w);
    }
    // The date, datetime and time formats stop at the SAS date range
    // (`dateFamily`), and the date formats cut a fraction off.
    if (dateFamily(spec.name)) |family| {
        const x = valToNum(v);
        if (!std.math.isNan(x)) {
            const secs = if (family == .date) x * 86400 else x;
            const fits = secs >= @as(f64, @floatFromInt(calendar.min_day)) * 86400 and
                secs < @as(f64, @floatFromInt(calendar.max_day + 1)) * 86400 and
                // the ISO forms have no room for a five-digit year
                !(isIsoDated(spec.name) and secs >= @as(f64, @floatFromInt(daysFromCivil(10000, 1, 1) + sas_epoch_days)) * 86400);
            if (!fits) {
                // all asterisks across the field the format would have used; the
                // render of 0 also reports a bad width
                const field = try applyNest(arena, .{ .num = 0 }, spec_text, depth);
                return stars(arena, if (spec.w > 0) spec.w else field.len);
            }
            if (family == .date and x != @floor(x)) return applyNest(arena, .{ .num = @floor(x) }, spec_text, depth);
        }
    }
    if (eqi(spec.name, "date"))
        return renderDate(arena, valToNum(v), spec.w, .date);
    if (eqi(spec.name, "mmddyy"))
        return renderDate(arena, valToNum(v), spec.w, .mmddyy);
    if (eqi(spec.name, "ddmmyy"))
        return renderDate(arena, valToNum(v), spec.w, .ddmmyy);
    if (eqi(spec.name, "yymmdd"))
        return renderDate(arena, valToNum(v), spec.w, .yymmdd);
    // YYMMDDxw. family (BUG-sysfuncformat): same y-m-d order, a per-suffix
    // separator. N has NO separator (yyyymmdd at w≥8), the rest match the base
    // YYMMDD width rule (4-digit year only at w≥10). Needed by the Autoexec's
    // `%sysfunc(today(), yymmddn.)`.
    if (eqi(spec.name, "yymmddn")) return renderYymmddX(arena, valToNum(v), spec.w, null);
    if (eqi(spec.name, "yymmddb")) return renderYymmddX(arena, valToNum(v), spec.w, ' ');
    if (eqi(spec.name, "yymmddc")) return renderYymmddX(arena, valToNum(v), spec.w, ':');
    if (eqi(spec.name, "yymmddd")) return renderYymmddX(arena, valToNum(v), spec.w, '-');
    if (eqi(spec.name, "yymmddp")) return renderYymmddX(arena, valToNum(v), spec.w, '.');
    if (eqi(spec.name, "yymmdds")) return renderYymmddX(arena, valToNum(v), spec.w, '/');
    // MMDDYYxw. / DDMMYYxw. — the YYMMDDx ladder with the month-day-year or
    // day-month-year order. Width range 2-10; the N variant 2-8.
    inline for (.{ .{ "mmddyy", DateOrder.mdy }, .{ "ddmmyy", DateOrder.dmy } }) |fam| {
        if (spec.name.len == 7 and startsWithCI(spec.name, fam[0])) {
            const sep: ?u8 = switch (std.ascii.toLower(spec.name[6])) {
                'b' => ' ',
                'c' => ':',
                'd' => '-',
                'n' => null,
                'p' => '.',
                's' => '/',
                else => 0,
            };
            if (sep == null or sep.? != 0) {
                checkWidthRange(spec_text, spec.w, 2, if (sep == null) 8 else 10);
                return renderDateX(arena, valToNum(v), spec.w, sep, fam[1]);
            }
        }
    }
    if (eqi(spec.name, "worddate"))
        return renderWordDate(arena, valToNum(v), spec.w);
    if (eqi(spec.name, "weekdate")) // BUG-datefmtcluster: "Saturday, July 4, 2020"
        return renderWeekDate(arena, valToNum(v), spec.w);
    if (eqi(spec.name, "nldate")) // en_US: "June 15, 2020" or 06/15/2020
        return renderNlDate(arena, valToNum(v), spec.w);
    // BUG-datefmtcluster: the rest of the date write-format family (all leaked raw)
    if (eqi(spec.name, "weekdatx")) return renderWeekDatx(arena, valToNum(v), spec.w);
    if (eqi(spec.name, "worddatx")) return renderWordDatx(arena, valToNum(v), spec.w);
    if (eqi(spec.name, "julian")) return renderJulian(arena, valToNum(v), spec.w);
    if (eqi(spec.name, "qtr")) return renderQtr(arena, valToNum(v), spec.w, false);
    if (eqi(spec.name, "qtrr")) return renderQtr(arena, valToNum(v), spec.w, true);
    if (eqi(spec.name, "yyq")) return renderYyq(arena, valToNum(v), spec.w, 'Q');
    if (eqi(spec.name, "yyqc")) return renderYyq(arena, valToNum(v), spec.w, ':');
    if (eqi(spec.name, "weekday")) return renderDatePart(arena, valToNum(v), spec.w, .weekday);
    if (eqi(spec.name, "month")) return renderDatePart(arena, valToNum(v), spec.w, .month);
    if (eqi(spec.name, "day")) return renderDatePart(arena, valToNum(v), spec.w, .day);
    if (eqi(spec.name, "yymmn")) return renderYymmn(arena, valToNum(v), spec.w);
    // YYMMw./MMYYw. + xw. separator variants (GAP-fmtyymm). Base separator is the
    // letter `M`; C/D/P/S swap it, N drops it. YYMMN already handled just above.
    if (eqi(spec.name, "yymm")) return renderYymm(arena, valToNum(v), spec.w, 'M', false);
    if (eqi(spec.name, "yymmc")) return renderYymm(arena, valToNum(v), spec.w, ':', false);
    if (eqi(spec.name, "yymmd")) return renderYymm(arena, valToNum(v), spec.w, '-', false);
    if (eqi(spec.name, "yymmp")) return renderYymm(arena, valToNum(v), spec.w, '.', false);
    if (eqi(spec.name, "yymms")) return renderYymm(arena, valToNum(v), spec.w, '/', false);
    if (eqi(spec.name, "mmyy")) return renderYymm(arena, valToNum(v), spec.w, 'M', true);
    if (eqi(spec.name, "mmyyc")) return renderYymm(arena, valToNum(v), spec.w, ':', true);
    if (eqi(spec.name, "mmyyd")) return renderYymm(arena, valToNum(v), spec.w, '-', true);
    if (eqi(spec.name, "mmyyn")) return renderYymm(arena, valToNum(v), spec.w, null, true);
    if (eqi(spec.name, "mmyyp")) return renderYymm(arena, valToNum(v), spec.w, '.', true);
    if (eqi(spec.name, "mmyys")) return renderYymm(arena, valToNum(v), spec.w, '/', true);
    if (eqi(spec.name, "time"))
        return renderTimeLadder(arena, valToNum(v), spec.w, spec.d, false);
    // WRITE-side date/time cluster (BUG-dateformats) — all fell through to the
    // numeric renderer and printed the raw SAS number.
    if (eqi(spec.name, "monyy")) return renderMonyy(arena, valToNum(v), spec.w);
    if (eqi(spec.name, "monname")) return renderMonName(arena, valToNum(v), spec.w);
    if (eqi(spec.name, "downame")) return renderDowName(arena, valToNum(v), spec.w);
    if (eqi(spec.name, "year")) return renderYear(arena, valToNum(v), spec.w);
    if (eqi(spec.name, "datetime")) return renderDatetime(arena, valToNum(v), spec.w, spec.d);
    // DT-prefixed formats write the DATE part of a SAS DATETIME value (seconds
    // since 1960) — take datepart() then reuse the matching date renderer (SAS 9.4
    // "DTDATEw./DTMONYYw./DTYEARw./DTWKDATXw. write the date part of a datetime").
    if (eqi(spec.name, "dtdate")) return renderDate(arena, datePartOf(valToNum(v)), spec.w, .date);
    if (eqi(spec.name, "dtmonyy")) return renderMonyy(arena, datePartOf(valToNum(v)), spec.w);
    if (eqi(spec.name, "dtyear")) return renderYear(arena, datePartOf(valToNum(v)), spec.w);
    if (eqi(spec.name, "dtwkdatx")) return renderWeekDatx(arena, datePartOf(valToNum(v)), spec.w);
    // ISO 8601 write side (QA-e8601put) — the informat side already reads these.
    if (eqi(spec.name, "e8601da")) {
        checkWidthRange(spec_text, spec.w, 10, 10);
        return renderYymmddX(arena, valToNum(v), if (spec.w == 0) 10 else spec.w, '-');
    }
    // GH#2 ISS-e8601dt-width: E8601DT's documented w Range 16-26 (Formats
    // Reference pp.200-201) — loud outside it, before the width-less-default
    // render below (w 0 → 19).
    if (eqi(spec.name, "e8601dt")) {
        checkWidthRange(spec_text, spec.w, 16, 26);
        checkDecimalRange(spec_text, spec.d, 6);
        return renderE8601Dt(arena, valToNum(v), spec.w, spec.d);
    }
    // GH#5a ISS-e8601dndz: E8601DZw.d (Formats Reference p.204: Default 26,
    // Range 20-35 — loud outside) writes the zero-meridian datetime; the doc's
    // two notations form a width ladder rendered by renderE8601Dz below.
    if (eqi(spec.name, "e8601dz")) {
        checkWidthRange(spec_text, spec.w, 20, 35);
        checkDecimalRange(spec_text, spec.d, 6);
        return renderE8601Dz(arena, valToNum(v), spec.w, spec.d);
    }
    // E8601TMw. — ISO time hh:mm:ss (a time value); same body as TIME. E8601DNw. —
    // the DATE part of an ISO DATETIME as yyyy-mm-dd (datepart then E8601DA). GAP-timeformats.
    if (eqi(spec.name, "e8601tm")) {
        checkWidthRange(spec_text, spec.w, 8, 15);
        checkDecimalRange(spec_text, spec.d, 6);
        return renderTime(arena, valToNum(v), if (spec.w == 0) 8 else spec.w, spec.d, true, true); // ISO: zero-pad hh
    }
    if (eqi(spec.name, "e8601dn")) {
        checkWidthRange(spec_text, spec.w, 10, 10);
        return renderYymmddX(arena, datePartOf(valToNum(v)), if (spec.w == 0) 10 else spec.w, '-');
    }
    // GAP-fmtwritebatch (doc-finder tick126): ISO 8601 BASIC forms (no
    // separators) + the date/time/special write formats that used to fail loud.
    // Still loud: the LOCALE=-driven NL* writes — NLPCT/NLPCTP/NLMNYI and the
    // NLMNI<ccy> currency family render per the SESSION locale (every entry:
    // "The output value depends on the locale"), which opensas does not model,
    // so any output would be a guess (GAP-fmtwrite-unimpl) — and PDJULG/PDJULI
    // (packed-byte forms).
    if (eqi(spec.name, "b8601da")) {
        checkWidthRange(spec_text, spec.w, 8, 10);
        return renderYymmddX(arena, valToNum(v), if (spec.w == 0) 10 else spec.w, null);
    }
    if (eqi(spec.name, "b8601dn")) {
        checkWidthRange(spec_text, spec.w, 8, 10);
        return renderYymmddX(arena, datePartOf(valToNum(v)), if (spec.w == 0) 10 else spec.w, null);
    }
    if (eqi(spec.name, "b8601dt")) {
        checkWidthRange(spec_text, spec.w, 15, 26);
        checkDecimalRange(spec_text, spec.d, 6);
        return renderB8601Dt(arena, valToNum(v), spec.w, spec.d);
    }
    if (eqi(spec.name, "b8601dz")) {
        checkWidthRange(spec_text, spec.w, 20, 35);
        checkDecimalRange(spec_text, spec.d, 6);
        return renderB8601Dz(arena, valToNum(v), spec.w, spec.d);
    }
    if (eqi(spec.name, "b8601tm")) {
        checkWidthRange(spec_text, spec.w, 6, 15);
        checkDecimalRange(spec_text, spec.d, 6);
        return renderB8601Tm(arena, valToNum(v), spec.w, spec.d);
    }
    if (eqi(spec.name, "yymon")) return renderYymon(arena, valToNum(v), spec.w);
    // NENGOw. — Japanese era date (p.257; GAP-fmtwrite-unimpl).
    if (eqi(spec.name, "nengo")) return renderNengo(arena, valToNum(v), spec.w);
    if (eqi(spec.name, "julday")) return renderJulday(arena, valToNum(v), spec.w);
    if (eqi(spec.name, "pdjulian")) return renderJulian(arena, valToNum(v), spec.w); // yyyyddd, JULIAN twin
    if (eqi(spec.name, "dateampm")) return renderDateAmpm(arena, valToNum(v), spec.w, spec.d);
    if (eqi(spec.name, "mmss")) return renderUnitPair(arena, valToNum(v), spec.w, spec.d, 1.0, 5);
    if (eqi(spec.name, "roman")) return renderRoman(arena, valToNum(v), spec.w);
    if (eqi(spec.name, "words")) return renderWords(arena, valToNum(v), spec.w);
    if (eqi(spec.name, "wordf")) return renderWordsOrF(arena, valToNum(v), spec.w, true);
    if (eqi(spec.name, "octal")) return renderOctal(arena, valToNum(v), spec.w);
    // NL* en_US approximations, same house pattern as NLDATE→WORDDATE above.
    if (eqi(spec.name, "nldatm")) return renderNldatm(arena, valToNum(v), spec.w);
    if (eqi(spec.name, "nltime")) return renderTime(arena, valToNum(v), spec.w, 0, false, false);
    if (eqi(spec.name, "nlmny")) return renderNlmny(arena, valToNum(v), spec.w, spec.d, "$");
    // NLMNYI: the international twin, `USD` under en_US (GAP-fmtrest; SAS 9.4:
    // `put 1234.567 nlmnyi.` is `USD1,235 `, nlmnyi10.2 `USD1234.6 `, of -1234.567 ` (USD1235)`).
    if (eqi(spec.name, "nlmnyi")) return renderNlmny(arena, valToNum(v), spec.w, spec.d, "USD");
    // NLPCTIw.d (p.417) / NLPCTNw.d (p.418) — the two locale-INVARIANT percent
    // formats of the NL family (GAP-fmtwrite-unimpl). NLPCTI: comma grouping +
    // period decimal ALWAYS (the Comparisons paragraph pins it; the NLPCT
    // entry's own example shows nlpcti identical under en_US and
    // German_Germany). NLPCTN: no separators, minus sign, trailing blank.
    // NLPCT (p.415) / NLPCTP (p.419) stay loud — separators locale-specific.
    if (eqi(spec.name, "nlpcti")) return renderNlpcti(arena, valToNum(v), spec.w, spec.d);
    if (eqi(spec.name, "nlpctn")) return renderNlpctn(arena, valToNum(v), spec.w, spec.d);
    // Time hour:minute + component formats (GAP-timeformats).
    if (eqi(spec.name, "hhmm")) return renderUnitPair(arena, valToNum(v), spec.w, spec.d, 60.0, 5);
    if (eqi(spec.name, "hour")) return renderHour(arena, valToNum(v), spec.w, spec.d);
    if (eqi(spec.name, "minute")) return renderMinute(arena, valToNum(v), spec.w);
    if (eqi(spec.name, "second")) return renderSecond(arena, valToNum(v), spec.w);
    if (eqi(spec.name, "binary")) return renderBinaryNum(arena, valToNum(v), spec.w);
    if (eqi(spec.name, "timeampm")) return renderTimeAmpm(arena, valToNum(v), spec.w, spec.d);
    if (eqi(spec.name, "tod")) return renderTod(arena, valToNum(v), spec.w, spec.d);
    if (eqi(spec.name, "z"))
        return renderNum(arena, valToNum(v), spec.w, spec.d, false, false, true); // zero-padded
    if (eqi(spec.name, "pvalue")) {
        // SAS Formats and Informats: Reference, PVALUEw.d, pp.449–450.
        const w = if (spec.w == 0) 6 else spec.w;
        checkWidthRange(spec_text, w, 3, 32);
        if (w < 3) return stars(arena, w);
        const explicit_d = std.mem.indexOfScalar(u8, spec_text, '.') orelse spec_text.len;
        const has_d = explicit_d + 1 < spec_text.len;
        // A width-less decimal is 4, and must be less than the width: SAS
        // 9.4 rejects `pvalue3.`/`pvalue4.` (ERROR 156-185).
        if (!has_d and w <= 4) {
            checkDecimalRangeMin(spec_text, 4, 1, w - 1);
            return stars(arena, w);
        }
        const d = if (has_d) spec.d else @min(4, w - 2);
        if (d == 0 or d > @min(30, w - 1)) {
            checkDecimalRangeMin(spec_text, d, 1, @min(30, w - 1));
            return stars(arena, w);
        }
        const x = valToNum(v);
        // MISSING= replaces only the ordinary missing value; a special missing
        // (.A-.Z, ._) keeps its own character. PROC CORR's ODS tables store ._
        // in the diagonal p-values and SAS 9.4 M9 prints them as `_`.
        if (std.math.isNan(x)) {
            const c = missChar(x);
            return missingAtPoint(arena, c, w, d, 0);
        }
        if (x >= 0 and x < pow10f(-@as(i32, @intCast(d)))) {
            if (d + 2 > w) {
                // The full probability bound does not fit. Keep this case
                // explicit until M9's narrow-field convention is verified.
                reportUnknownFormat(spec.name, false);
                return stars(arena, w);
            }
            const field = try arena.alloc(u8, w);
            @memset(field, ' ');
            const bound = field[w - d - 2 ..];
            @memcpy(bound[0..2], "<.");
            @memset(bound[2 .. bound.len - 1], '0');
            bound[bound.len - 1] = '1';
            return field;
        }
        return renderNum(arena, x, w, d, false, false, false);
    }
    if (eqi(spec.name, "percent"))
        return renderPercentN(arena, valToNum(v), spec.w, spec.d, false);
    if (eqi(spec.name, "e"))
        return renderE(arena, valToNum(v), spec.w, spec.d);
    if (eqi(spec.name, "best")) {
        // BESTw. shows the value to the most digits that fit in w columns (keeping
        // decimals when they fit), then right-justifies. No width is BEST12.:
        // right-justified in 12 columns too (SAS 9.4: `put x best.;` of
        // 1234.5678 writes `   1234.5678`; BUG-bestwidthless).
        const w = if (spec.w > 0) spec.w else 12;
        const bx = valToNum(v);
        // OPTIONS MISSING= applies under BESTw. too (SAS: missing='*' gives
        // `       *` for `put m best8.`).
        return justRight(arena, try bestNumW(arena, bx, w), w);
    }
    // NLNUM (en_US locale numeric) groups like COMMA (BUG-fmtxnlneg).
    if (eqi(spec.name, "nlnum"))
        return renderNum(arena, valToNum(v), spec.w, spec.d, true, false, false);
    // COMMAX / DOLLARX are European: render as COMMA / DOLLAR then swap the
    // separators (`,`↔`.`) so `.`=thousands and `,`=decimal (BUG-fmtxnlneg).
    if (eqi(spec.name, "commax") or eqi(spec.name, "dollarx")) {
        const dx = eqi(spec.name, "dollarx");
        const xv = valToNum(v);
        // a missing value is not a number to re-punctuate (GAP-missingalign)
        if (std.math.isNan(xv)) return missingAtPoint(arena, missChar(xv), spec.w, spec.d, 0);
        const s = try renderNum(arena, xv, spec.w, spec.d, true, dx, false);
        const m = try arena.dupe(u8, s); // dupe → mutable; each apply call is a fresh arena
        for (m) |*c| c.* = switch (c.*) {
            ',' => '.',
            '.' => ',',
            else => c.*,
        };
        return m;
    }
    // NEGPAREN — comma-grouped magnitude; negatives in parens, positives reserve
    // the last column for the absent close-paren (BUG-fmtxnlneg).
    if (eqi(spec.name, "negparen"))
        return renderNegParen(arena, valToNum(v), spec.w, spec.d);
    // EUROw.d/EUROXw.d (pp.215/218) — the DOLLAR/DOLLARX twins with a leading
    // `E` for `$` ("similar to the DOLLARw.d format, except … euro symbol").
    // NOT locale-driven, unlike the NL* family: fixed comma/period (EURO) or
    // period/comma (EUROX) separators. GAP-fmtwrite-unimpl.
    if (eqi(spec.name, "euro") or eqi(spec.name, "eurox"))
        return renderEuro(arena, valToNum(v), spec.w, spec.d, eqi(spec.name, "eurox"));
    // GAP-fmtwrite-unimpl: FRACTw. (p.224) and Dw.p (p.170) write renderers.
    if (eqi(spec.name, "fract")) return renderFract(arena, valToNum(v), spec.w);
    if (eqi(spec.name, "d")) return renderD(arena, valToNum(v), spec.w, spec.d);
    const dollar = eqi(spec.name, "dollar");
    if (dollar or eqi(spec.name, "comma")) return renderCommaDollar(arena, valToNum(v), spec.w, spec.d, dollar);
    if (isKnownNumFmt(spec.name)) // plain w.d or a recognized numeric name
        return renderNum(arena, valToNum(v), spec.w, spec.d, false, false, false);
    // A DEFINED user VALUE format whose value matched no range (and had no OTHER=)
    // is NOT unknown — SAS renders the raw value with no error (BUG-formatexclrange).
    if (isUserFmtName(v, spec)) return switch (v) {
        // QA-charfmtnomatch: a CHAR value under a defined char format with no
        // matching key and no OTHER= renders the RAW VALUE (SAS) — the old
        // renderNum path printed "." and silently blanked gen2 AEOUT (67 rows).
        .str => |s| renderChar(arena, s, if (spec.w == 0) userFmtDefaultWidth(v, spec) else spec.w),
        // NOTE-numfmtdefwidth: numeric twin of the CHAR path above — an unmatched
        // numeric value with no explicit width right-justifies in the format's
        // default (widest-label) width, the same source userFmtDefaultWidth feeds char.
        // The value renders as BESTw. (BUG-fmtfuzz): 0.3 in a 2-column format
        // is `.3`, not the rounded `0` of a w.0 render.
        .num => blk: {
            const x = valToNum(v);
            const w = if (spec.w == 0) userFmtDefaultWidth(v, spec) else spec.w;
            if (std.math.isNan(x) or spec.d > 0 or w == 0) break :blk renderNum(arena, x, w, spec.d, false, false, false);
            break :blk justRight(arena, try bestNumW(arena, x, w), w);
        },
    };
    // PERCENTNw.d, NUMXw.d and SSNw. (BUG-bestwidthless; SAS 9.4 runs).
    if (eqi(spec.name, "percentn")) return renderPercentN(arena, valToNum(v), spec.w, spec.d, true);
    if (eqi(spec.name, "numx")) return renderNumx(arena, valToNum(v), if (spec.w == 0) 12 else spec.w, spec.d);
    if (eqi(spec.name, "ssn")) return renderSsn(arena, valToNum(v), spec_text, spec.w);
    // An unrecognized/unsupported format name — fail loud (BUG-unknownfmtsilent),
    // then render a plain fallback so the remaining output still lands.
    reportUnknownFormat(spec.name, false);
    return renderNum(arena, valToNum(v), spec.w, spec.d, false, false, false);
}

// ── renderers ──────────────────────────────────────────────────────────────

fn renderChar(arena: std.mem.Allocator, s: []const u8, w: usize) Error![]const u8 {
    if (w == 0) return s; // `$.` — no width, value as-is
    const out = try arena.alloc(u8, w);
    const n = @min(s.len, w);
    @memcpy(out[0..n], s[0..n]);
    @memset(out[n..], ' '); // left-justified, blank-padded
    return out;
}

const hexdigits = "0123456789ABCDEF";

/// `$HEXw.` — each byte of a character value → two uppercase hex digits. `w` hex
/// digits = ceil(w/2) bytes; a value shorter than that is blank-padded (0x20, so
/// "20"), as SAS does. `w`==0 → the whole value. This is how a raw md5/sha/crc
/// digest (a byte string) is printed as hex.
fn renderHexChar(arena: std.mem.Allocator, s: []const u8, w: usize) Error![]const u8 {
    const nbytes = if (w > 0) (w + 1) / 2 else s.len;
    const out = try arena.alloc(u8, nbytes * 2);
    for (0..nbytes) |i| {
        const b: u8 = if (i < s.len) s[i] else ' ';
        out[2 * i] = hexdigits[b >> 4];
        out[2 * i + 1] = hexdigits[b & 0x0f];
    }
    return if (w > 0 and w < out.len) out[0..w] else out; // trim if w is odd
}

/// `HEXw.` — a numeric value's integer part in uppercase hex, right-justified and
/// zero-padded to `w` digits (low `w` digits kept if it overflows). Non-finite →
/// blanks. Negatives render as their two's-complement bit pattern truncated to
/// the field's `4*w` bits (SAS: -5 hex4. → FFFB).
/// OCTALw. — the integer part (truncated) as `w` octal digits, zero-padded.
/// A negative value is two's complement masked to the field (`octal6.` of -2
/// is `777776`); an oversized value keeps its low digits (`octal2.` of 64 is
/// `00`). Missing is right-justified. Default w 3 (live SAS 9.4).
fn renderOctal(arena: std.mem.Allocator, x: f64, w: usize) Error![]const u8 {
    if (std.math.isNan(x)) return justRight(arena, missStr(x), w);
    // an infinity saturates like any out-of-range value (satIntBits)
    const bits: u64 = if (std.math.isFinite(x)) satIntBits(x) else if (x > 0) std.math.maxInt(i64) else @as(u64, 1) << 63;
    var v: u128 = @bitCast(@as(i128, @as(i64, @bitCast(bits)))); // sign-extended past 21 digits
    const out = try arena.alloc(u8, w);
    var i: usize = w;
    while (i > 0) {
        i -= 1;
        out[i] = '0' + @as(u8, @intCast(v & 7));
        v >>= 3;
    }
    return out;
}

/// The integer part of a finite `x` as 64-bit two's complement, the way HEXw.,
/// OCTALw. and BINARYw. see it. A value outside the signed 64-bit range
/// saturates (SAS 9.4 M9: `put(9.3e18,hex8.)` and `put(1e300,hex8.)` are
/// `FFFFFFFF`, `put(-9.3e18,hex8.)` and `put(-1e300,hex8.)` `00000000`,
/// `put(-1e20,octal3.)` `000`, `put(-1e20,binary8.)` `00000000`).
fn satIntBits(x: f64) u64 {
    const whole = @trunc(x);
    if (whole >= 9223372036854775808.0) return std.math.maxInt(i64);
    if (whole <= -9223372036854775808.0) return @as(u64, 1) << 63;
    return @bitCast(@as(i64, @intFromFloat(whole)));
}

fn renderHexNum(arena: std.mem.Allocator, x: f64, w: usize) Error![]const u8 {
    // BUG-missingrender: a missing value prints its character (`.`, `A`, `_`) right-
    // aligned at every width, HEX16. included (SAS 9.4 M9: put(.A,hex16.) is 15
    // blanks + `A`, not the IEEE bits the manual implies).
    if (std.math.isNan(x)) return justRight(arena, missStr(x), w);
    if (!std.math.isFinite(x)) return renderChar(arena, "", w);
    // HEXw. with w>=16 shows the raw 8-byte IEEE double, big-endian, as 16 hex
    // digits (36.6 → 40424CCCCCCCCCCD) — not the integer magnitude (GH#46).
    if (w >= 16) {
        const bits: u64 = @bitCast(x);
        const out = try arena.alloc(u8, w);
        @memset(out, ' '); // right-justify the 16 digits if w>16 (SAS caps HEX at 16)
        for (0..16) |j| {
            const nib: u4 = @truncate(bits >> @intCast(4 * (15 - j)));
            out[w - 16 + j] = hexdigits[nib];
        }
        return out;
    }
    // The integer part as 64-bit two's complement, saturated (satIntBits), cut
    // to the field's 4*w bits.
    var v: u64 = satIntBits(x);
    if (w > 0) v &= (@as(u64, 1) << @intCast(4 * w)) - 1; // w<16 here (w>=16 returned above)
    var tmp: [16]u8 = undefined;
    var n: usize = 0;
    if (v == 0) {
        tmp[0] = '0';
        n = 1;
    } else while (v > 0 and n < tmp.len) : (n += 1) {
        tmp[n] = hexdigits[@intCast(v & 0x0f)];
        v >>= 4;
    }
    const width = if (w > 0) w else n;
    const out = try arena.alloc(u8, width);
    @memset(out, '0');
    var k: usize = 0;
    while (k < n and k < width) : (k += 1) out[width - 1 - k] = tmp[k]; // right-justified
    return out;
}

/// Nothing fits the field → all asterisks, `*` × w (SAS overflow convention).
fn stars(arena: std.mem.Allocator, w: usize) Error![]const u8 {
    const out = try arena.alloc(u8, w);
    @memset(out, '*');
    return out;
}

/// GAP-missingalign: a missing value under a format with decimals sits where
/// the decimal point would be, not at the right edge. SAS 9.4 M9
/// (70 format/width pairs): `put x 12.8` is `   .        `, and
/// 8.2, COMMA10.2, DOLLAR10.2, Z8.2, PVALUE6.4, NLNUM, EURO alike, special
/// missings and the OPTIONS MISSING= character too. `tail` is the room the
/// format keeps after the digits: PERCENT keeps two columns (`%)`), so
/// PERCENT8.2 is `   .    ` and even PERCENT8. is `     .  `; NEGPAREN keeps
/// one. Without decimals (and tail 0) the value is right-justified, as are
/// BEST, E, date and time formats.
/// missingAtPoint, but when the decimals leave no room for the point (d + tail + 1 > w)
/// the character goes to `fallback` instead of the right edge (SAS 9.4 M9: percent32.31
/// puts it 3 columns from the right, negparen32.31 in column 1).
fn missingAtPointClamped(arena: std.mem.Allocator, c: u8, w: usize, d: usize, tail: usize, fallback: usize) Error![]const u8 {
    if (w == 0 or d + tail + 1 <= w) return missingAtPoint(arena, c, w, d, tail);
    const field = try arena.alloc(u8, w);
    @memset(field, ' ');
    field[@min(fallback, w - 1)] = c;
    return field;
}

fn missingAtPoint(arena: std.mem.Allocator, c: u8, w: usize, d: usize, tail: usize) Error![]const u8 {
    if ((d == 0 and tail == 0) or d + tail + 1 > w) return justRight(arena, try arena.dupe(u8, &[_]u8{c}), w);
    const field = try arena.alloc(u8, w);
    @memset(field, ' ');
    field[w - d - tail - 1] = c;
    return field;
}

/// SAS gives up the `0` before the point ahead of a decimal: 0.5 under 3.2 is
/// `.50`, -0.5 under 6.5 is `-.5000`, 0.5 under DOLLAR5.3 `$.500`. Only when the
/// body is exactly one column too wide (BUG-wdlargedecimals).
fn dropLeadingZero(arena: std.mem.Allocator, body: []const u8, w: usize, zero: bool) ?Error![]const u8 {
    if (w == 0 or zero or body.len != w + 1) return null;
    const at = std.mem.indexOf(u8, body, "0.") orelse return null;
    if (!(at == 0 or body[at - 1] == '-' or body[at - 1] == '$')) return null;
    return std.mem.concat(arena, u8, &.{ body[0..at], body[at + 1 ..] });
}

fn renderNum(arena: std.mem.Allocator, x: f64, w: usize, d_in: usize, commas: bool, dollar: bool, zero: bool) Error![]const u8 {
    if (std.math.isNan(x)) return missingAtPoint(arena, missChar(x), w, d_in, 0);

    const finish = struct {
        fn f(ar: std.mem.Allocator, body: []const u8, width: usize, z: bool) Error![]const u8 {
            return if (z) justRightZero(ar, body, width) else justRight(ar, body, width);
        }
    }.f;

    // Fit to `w` (BUG-fmtwidth): SAS never overflows the field. Try the fixed w.d
    // form, reducing decimals until it fits; then drop grouping commas, then the
    // `$`; then BESTw/Ew; finally fill the field with `*`. `w == 0` means no width
    // was specified, so nothing to fit — the first (full) form is taken.
    const fits = struct {
        fn f(len: usize, width: usize) bool {
            return width == 0 or len <= width;
        }
    }.f;
    var d: usize = @min(d_in, 31);
    while (true) : (d -= 1) {
        if (try buildFixed(arena, x, d, commas, dollar)) |body| {
            if (fits(body.len, w)) return finish(arena, body, w, zero);
            if (dropLeadingZero(arena, body, w, zero)) |dropped| return finish(arena, try dropped, w, zero);
        }
        if (d == 0) break;
    }
    if (commas) // drop the grouping separators, keep the `$`
        if (try buildFixed(arena, x, 0, false, dollar)) |body|
            if (fits(body.len, w)) return finish(arena, body, w, zero);
    if (dollar) // drop the `$` too
        if (try buildFixed(arena, x, 0, false, false)) |body|
            if (fits(body.len, w)) return finish(arena, body, w, zero);
    const best = try bestNumW(arena, x, w); // BESTw / Ew notation sized to the field
    if (fits(best.len, w)) return finish(arena, best, w, zero);
    return stars(arena, w); // nothing fits → all asterisks (SAS)
}

/// COMMAw.d / DOLLARw.d (SAS 9.4 runs over widths 5-12): the grouped form
/// with all `d` decimals (DOLLAR: `$` before the sign, `$-1,234.50`); when it
/// does not fit, DOLLAR tries `$` without grouping, still with all `d`
/// decimals; then the value is written as plain `w.d` (fewer decimals, then
/// E notation): `comma6.2` of 1234.5 is `1234.5`, `dollar7.2` is `1234.50`,
/// `dollar8.2` is `$1234.50`, `comma12.3` of 123456789 is `123456789.00`.
fn renderCommaDollar(arena: std.mem.Allocator, x: f64, w: usize, d_in: usize, dollar: bool) Error![]const u8 {
    if (std.math.isNan(x)) return renderNum(arena, x, w, d_in, true, dollar, false);
    const d = @min(d_in, 31);
    const forms = [_]bool{ true, false };
    for (forms) |commas| {
        if (!commas and !dollar) break;
        const body = (try buildFixed(arena, x, d, commas, false)) orelse break;
        const full = if (dollar) try std.fmt.allocPrint(arena, "${s}", .{body}) else body;
        if (w == 0 or full.len <= w) return justRight(arena, full, w);
        if (dropLeadingZero(arena, full, w, false)) |dropped| return justRight(arena, try dropped, w);
    }
    return renderNum(arena, x, w, d, false, false, false);
}

/// The fixed `w.d` body (sign, optional `$`, grouped/plain integer, `.` + `d`
/// fraction) with NO width padding — the caller checks its length. Null when the
/// value is too large for the integer path (caller falls back to BEST/E).
fn buildFixed(arena: std.mem.Allocator, x: f64, d_in: usize, commas: bool, dollar: bool) Error!?[]const u8 {
    // BUG-wdlargedecimals: SAS shows at most 15 significant digits of a double in
    // a fixed w.d field and writes zeros beyond them (put(2.25,30.20) is
    // 2.25000000000000000000, 1/3 under 32.25 is 0.3333333333333300000000000,
    // 12345.6789012345678 under 32.12 is 12345.678901234500). Past that limit
    // the digits are TRUNCATED (not rounded), see scaledBig.
    var d = d_in;
    var kk: usize = d; // decimals that carry real digits
    var big_q: ?u64 = null;
    if (x != 0 and std.math.isFinite(x)) {
        const kmax = sigDecimals(x);
        if (kmax < 0) {
            // More than 15 integer digits: the integer is rounded, the decimals are zeros.
            kk = 0;
            big_q = scaledBig(x, 0, true) orelse return null;
        } else if (d > @as(usize, @intCast(kmax)) or d > 15) {
            kk = @min(d, @as(usize, @intCast(kmax)));
            big_q = scaledBig(x, kk, d <= kmax) orelse return null;
        } else if (d > 15) {
            d = 15;
            kk = 15;
        }
    }
    const scaled = big_q orelse (scaledRoundExact(x, kk) orelse return null); // too big for the integer path

    var body: std.ArrayList(u8) = .empty;
    // STAT-SQL-001: a negative value that rounds to zero keeps its sign in
    // w.d / F / COMMA (real SAS 9.4: put(-0.4, 22.) is `-0`, put(-0.0499..., 22.1)
    // is `-0.0`; all 304 negative probes printed a minus). DOLLAR unverified:
    // it keeps the old unsigned zero.
    if (x < 0 and (scaled != 0 or !dollar)) try body.append(arena, '-');
    if (dollar) try body.append(arena, '$'); // DOLLAR: `$` after the sign, before digits

    var digbuf: [24]u8 = undefined;
    const all = std.fmt.bufPrint(&digbuf, "{d}", .{scaled}) catch unreachable; // u64: ≤20 digits
    // Integer part / fraction taken from the digit string (kk may exceed 19).
    const int_digits: []const u8 = if (all.len > kk) all[0 .. all.len - kk] else "0";
    if (commas) try appendGrouped(arena, &body, int_digits) else try body.appendSlice(arena, int_digits);

    if (d > 0) {
        try body.append(arena, '.');
        if (kk > all.len) for (all.len..kk) |_| try body.append(arena, '0'); // left-pad fraction
        try body.appendSlice(arena, if (all.len > kk) all[all.len - kk ..] else all);
        for (kk..d) |_| try body.append(arena, '0'); // digits past the 15th are zeros
    }
    return body.items;
}

/// Decimals a w.d field can fill with real digits: 15 significant digits, the
/// integer part counting its digits (a leading `0` before the point counts as
/// one, measured on SAS 9.4 M9: 1/3 under 32.20 is 0.33333333333333000000).
/// Negative when the integer part alone has more than 15 digits.
fn sigDecimals(x: f64) i32 {
    const ax = @abs(x);
    var e: i32 = @intFromFloat(@floor(@log10(ax)));
    while (pow10f(e + 1) <= ax) e += 1;
    while (pow10f(e) > ax) e -= 1;
    const n: i32 = if (e == -1) 1 else e + 1;
    return 15 - n;
}

/// |x|·10^k as an integer for the beyond-15-digits path of buildFixed. `rnd`
/// (the requested decimals fit in 15 significant digits): round half away like
/// scaledRoundExact. Otherwise TRUNCATE, except that a value within the same
/// (4/3)·2^-52 relative fuzz below the next integer goes up (2.675 stored a hair
/// low prints 2.67500000000000..., 0.99999999999999989 prints 1.000...). u512
/// holds m·10^31·2^-e2 for every value whose result is not 0.
fn scaledBig(x: f64, k: usize, rnd: bool) ?u64 {
    const bits: u64 = @bitCast(@abs(x));
    const be = (bits >> 52) & 0x7ff;
    const m: u512 = if (be == 0) bits & 0xf_ffff_ffff_ffff else (bits & 0xf_ffff_ffff_ffff) | 0x10_0000_0000_0000;
    const e2: i32 = if (be == 0) -1074 else @as(i32, @intCast(be)) - 1075;
    var num: u512 = m;
    for (0..k) |_| num *= 10;
    const q: u512 = if (e2 >= 0) blk: {
        if (e2 >= 11) return null;
        break :blk num << @intCast(e2);
    } else blk: {
        if (-e2 > 400) break :blk 0;
        const sh: u9 = @intCast(-e2);
        const quo = num >> sh;
        const rem = num - (quo << sh);
        const r = quo + 1;
        const gap: u512 = if (rnd) blk2: {
            const half = @as(u512, 1) << (sh - 1);
            if (rem >= half) break :blk r;
            break :blk2 half - rem;
        } else blk2: {
            if (rem == 0) break :blk quo;
            break :blk2 (@as(u512, 1) << sh) - rem;
        };
        // up when gap < (4/3)·2^-52·r·2^sh  <=>  3·gap·2^50 < r·2^sh
        break :blk if ((3 * gap) << 50 < r << sh) r else quo;
    };
    if (q >= 9_000_000_000_000_000_000) return null;
    return @intCast(q);
}

/// |x| · 10^d rounded to an integer the way SAS 9.4 M9 rounds a displayed
/// number: half away from zero, with a value just BELOW a decimal tie still
/// rounding up. Reverses BUG-wdroundtie, which rounded the exact stored double
/// and so rendered put(2.675,8.2) as 2.67. Real SAS 9.4 M9 prints 2.68, and
/// 0.2 for put(0.15,8.1), 1.01 for put(1.005,8.2): all ten "below tie" literals
/// of that ticket round UP there, in w.d, COMMA, DOLLAR, Z and BEST alike.
///
/// The rule, measured on SAS 9.4 M9 with doubles placed 0-8 ulps below 94
/// decimal ties (hex16. input, w.d and BESTw. output): with y = |x|·10^d and R
/// the integer above the tie, SAS rounds up when R − (y + 0.5) < (4/3)·2⁻⁵²·R.
/// For d = 0 this is exact at every probed magnitude from 0.5 to 1e14 (the
/// boundary sits between R = 1536 and R = 1537 two ulps below n + 0.5, as
/// floor((y + 0.5)·(1 + 2⁻⁵²)) in double arithmetic gives). The double nearest
/// to a decimal tie always rounds up.
/// ponytail: for d > 0 SAS scales by 10^d in floating point with an error this
/// exact-arithmetic rule does not reproduce. A double that is NOT the nearest
/// one to the tie, and lies 1.3e-16 to 3.2e-16 (relative) below it, can round
/// the other way in SAS (14 of 8,640 probed values, e.g. 2.675 minus one ulp
/// prints 2.67 in SAS and 2.68 here).
fn scaledRoundExact(x: f64, d: usize) ?u64 {
    const bits: u64 = @bitCast(@abs(x));
    const be = (bits >> 52) & 0x7ff;
    const m: u128 = if (be == 0) bits & 0xf_ffff_ffff_ffff else (bits & 0xf_ffff_ffff_ffff) | 0x10_0000_0000_0000;
    if (m == 0) return 0;
    const e2: i32 = if (be == 0) -1074 else @as(i32, @intCast(be)) - 1075; // x = m · 2^e2 (denormal: 2^-1074)
    var num: u128 = m;
    for (0..d) |_| num *= 10; // m < 2^53 and d ≤ 15 (callers cap) → num < 2^103, no u128 overflow
    const q: u128 = if (e2 >= 0) blk: {
        // Integer-valued already, no fraction to round. e2 ≥ 11 ⇒ ≥ 2^63 ≥ 9e18
        // ⇒ too big; below that num·2^e2 < 2^113 stays in u128.
        if (e2 >= 11) return null;
        break :blk num << @intCast(e2);
    } else blk: {
        if (-e2 > 127) break :blk 0; // num < 2^103 < 2^(s-1): strictly below the tie → 0
        const sh: u7 = @intCast(-e2);
        const quo = num >> sh;
        const rem = num - (quo << sh);
        const half = @as(u128, 1) << (sh - 1);
        if (rem >= half) break :blk quo + 1; // tie/above → away from 0
        // Below the tie by gap·2^-sh: up when 3·gap < (quo+1)·2^(sh-50).
        const gap = half - rem;
        const r = quo + 1;
        if (sh <= 50) break :blk if ((3 * gap) << @intCast(50 - sh) < r) r else quo;
        const up = sh - 50; // 1..77
        // r < 2^64 or the value is too big for this path anyway (checked below).
        if (r >> 64 != 0) break :blk quo;
        if (up <= 64) break :blk if (3 * gap < r << @intCast(up)) r else quo;
        const drop: u7 = @intCast(up - 64);
        const g = (gap >> drop) + @intFromBool(gap & ((@as(u128, 1) << drop) - 1) != 0); // ceil
        break :blk if (3 * g < r << 64) r else quo;
    };
    if (q >= 9_000_000_000_000_000_000) return null; // 9e18 is exact in both f64 and u128
    return @intCast(q);
}

/// Ew.[d] — scientific notation `[-]m.dddE±nn`. Fixed `d` mantissa decimals
/// (default: as many as fit in `w` after the sign, `d.`, and `E±nn`); a signed,
/// ≥2-digit exponent; right-justified. Unlike BEST's E-notation it keeps trailing
/// mantissa zeros and always shows the exponent sign (BUG-eformat).
/// ax / 10^exp, i.e. ax scaled into the mantissa range [1,10). Direct division
/// underflows to +inf for the tiniest denormals (|x| ~ 5e-324, exp ~ -324) when
/// 10^exp itself underflows to 0 — the subsequent @intFromFloat then aborts
/// (BUG-fmtnumoverflow). Fall back to a stepwise scale that stays finite there.
fn eMantissa(ax: f64, exp: i32) f64 {
    const p = std.math.pow(f64, 10, @floatFromInt(exp));
    if (p != 0 and std.math.isFinite(p)) return ax / p;
    var m = ax;
    var e = exp;
    while (e > 0) : (e -= 1) m /= 10.0;
    while (e < 0) : (e += 1) m *= 10.0;
    return m;
}

fn renderE(arena: std.mem.Allocator, x: f64, w: usize, d_requested: usize) Error![]const u8 {
    // GAP-fmtdecimalsmore: SAS 9.4 M9 IGNORES the `d` of Ew.d — the mantissa takes
    // every column the width leaves (put(1234.5678,e12.3) is `1.23457E+03`, e20.1
    // of 5 is `5.0000000000000E+00`, e12.4 of 12345.678 is ` 1.23457E+04`).
    _ = d_requested;
    const d_in: usize = 0;
    // A special missing writes its letter (SAS 9.4: `.B` under E10. is `         B`).
    if (std.math.isNan(x)) return justRight(arena, try arena.dupe(u8, &[_]u8{missChar(x)}), w);
    if (!std.math.isFinite(x)) return justRight(arena, ".", w);
    const neg = x < 0;
    const ax = @abs(x);
    if (w >= 7) return renderEWide(arena, ax, neg, w);
    const exp: i32 = if (ax == 0) 0 else @intFromFloat(@floor(@log10(ax)));
    var exp_digits: usize = 2;
    {
        var ae: i32 = if (exp < 0) -exp else exp;
        var c: usize = 1;
        while (ae >= 10) : (ae = @divTrunc(ae, 10)) c += 1;
        if (c > exp_digits) exp_digits = c;
    }
    // The default mantissa width keeps a SIGN position even for a positive value
    // (SAS 9.4: `put(1.5,e12.)` is ` 1.50000E+00`, `-1.5` gives `-1.50000E+00`),
    // except at the narrowest width where only the positive value gains a decimal
    // from it (`e7.`: `1.5E+00`, `-2.E+00`).
    const overhead = 1 + 2 + 2 + 2; // sign + "d." + "E±" + exp; a 3-digit exponent does not change it (SAS: e10. of 1e-100 is 1.000E-100)
    const narrow_pos = !neg and d_in == 0 and w == overhead;
    var d: usize = if (d_in > 0) @min(d_in, 15) else if (narrow_pos) 1 else (if (w > overhead) w - overhead else 0);
    if (d_in == 0 and d == 0 and w == overhead) {
        // `-2.E+00`: the decimal point stays when no decimal digit fits
        const body = try buildEBody(arena, ax, exp, exp_digits, neg, 0);
        const e_at = std.mem.indexOfScalar(u8, body, 'E') orelse return justRight(arena, body, w);
        const dotted = try std.mem.concat(arena, u8, &.{ body[0..e_at], ".", body[e_at..] });
        if (dotted.len <= w) return justRight(arena, dotted, w);
    }
    // Fit ladder (BUG-percentfit): reduce mantissa decimals until the body fits
    // `w`; still too wide → asterisk-fill like SAS, never overflow the field.
    while (true) : (d -= 1) {
        const body = try buildEBody(arena, ax, exp, exp_digits, neg, d);
        if (d == 0) if (std.mem.indexOfScalar(u8, body, 'E')) |e_at| { // `1.E-100`: keep the point when it fits
            const dotted = try std.mem.concat(arena, u8, &.{ body[0..e_at], ".", body[e_at..] });
            if (w == 0 or dotted.len <= w) return justRight(arena, dotted, w);
        };
        if (w == 0 or body.len <= w) return justRight(arena, body, w);
        if (d == 0) break;
    }
    return stars(arena, w);
}

/// NLMNYw.d under the en_US locale (GAP-fmtmore, measured on SAS 9.4): the
/// default is NLMNY9.0 (no decimals, unlike the 2 the manual's example suggests:
/// `put 1234.567 nlmny.` is `  $1,235 `); a negative value is in parentheses
/// (`($1,234.57)`) and a positive one leaves the column of the `)` blank; the
/// number between is the comma form at all `d` decimals when that fits, else
/// the plain w.d ladder in what is left (no commas, fewer decimals, E notation: nlmny8.2 of 1234.567 is `$1234.6 `, of
/// -1234.567 ` ($1235)`, nlmny6. of -1234.567 `($1E3)`); -0.004 is `($0)`; a
/// missing value sits at the decimal point. `prefix` is the currency text (the
/// international twin NLMNYI writes `USD` the same way).
fn renderNlmny(arena: std.mem.Allocator, x: f64, w_in: usize, d: usize, prefix: []const u8) Error![]const u8 {
    const w = if (w_in == 0) 9 else w_in;
    if (std.math.isNan(x)) return missingAtPoint(arena, missChar(x), w, d, 0);
    const neg = x < 0;
    // A zero has no `)` column (`put 0 nlmny8.2` is `   $0.00`).
    const tail: usize = if (neg) 2 else if (x == 0) 0 else 1;
    const frame: usize = prefix.len + tail;
    if (w <= frame) return stars(arena, w);
    const full: ?[]const u8 = try buildFixed(arena, @abs(x), @min(d, 31), true, false);
    const num = if (full != null and full.?.len <= w - frame)
        full.?
    else blk: {
        // The `0` before the point is never given up here: decimals go first
        // (nlmny5.2 of 0.5 is `$0.5 `, nlmny4.1 ` $1 `).
        var dd = d;
        while (true) : (dd -= 1) {
            const plain = std.mem.trim(u8, try renderNum(arena, @abs(x), w - frame, dd, false, false, false), " ");
            if (dd == 0 or plain.len == 0 or plain[0] != '.') break :blk plain;
        }
    };
    if (std.mem.indexOfScalar(u8, num, '*') != null) return stars(arena, w);
    const body = if (neg)
        try std.mem.concat(arena, u8, &.{ "(", prefix, num, ")" })
    else
        try std.mem.concat(arena, u8, &.{ prefix, num, if (x == 0) "" else " " });
    return justRight(arena, body, w);
}

/// Ew. for w >= 7 (GAP-fmtmore, measured on SAS 9.4 at w = 7..13). The mantissa
/// `d.ddd` gets what the width leaves:
/// - a 2-digit exponent reserves a sign column and `E+nn` (at w=7 a positive
///   value uses the sign column for one decimal: `1.5E+00`);
/// - a 3-digit exponent takes one more column: a positive value gives up its
///   sign column (`1.2E+100` at w=8), a negative one loses a digit (`-1.E+100`);
/// - when no `d.` is left the value is written as BESTw. (e7. of -1.2345E100 is
///   ` -12E99`, of -1E100 ` -1E100`);
/// - rounding that carries 9.99E+99 up to a 3-digit exponent drops one mantissa
///   digit and keeps the sign column (` 1.E+100` at w=8); carrying -9.99E-100
///   down to E-99 turns the freed exponent column into a zero (`-1.0E-99`).
/// Rounding is half-up on the value's shortest decimal digits (1.2345E100 at 4
/// digits is 1.235, as SAS prints); past 14 significant digits come zeros.
fn renderEWide(arena: std.mem.Allocator, ax: f64, neg: bool, w: usize) Error![]const u8 {
    // Shortest round-trip digits `D` and exponent: ax = D[0].D[1..] * 10^e0.
    var dbuf: [40]u8 = undefined;
    var nd: usize = 0;
    var e0: i32 = 0;
    if (ax == 0) {
        dbuf[0] = '0';
        nd = 1;
    } else {
        var sbuf: [64]u8 = undefined;
        // A subnormal has few digits of its own (the smallest prints as 5e-324
        // but is 4.94e-324): scale it into the normal range first.
        const sub = ax < std.math.floatMin(f64);
        const sci = std.fmt.bufPrint(&sbuf, "{e}", .{if (sub) ax * 1e300 else ax}) catch unreachable;
        const e_at = std.mem.indexOfScalar(u8, sci, 'e') orelse sci.len;
        for (sci[0..e_at]) |c| if (c != '.') {
            dbuf[nd] = c;
            nd += 1;
        };
        if (e_at < sci.len) e0 = std.fmt.parseInt(i32, sci[e_at + 1 ..], 10) catch 0;
        if (sub) e0 -= 300;
    }
    const digits = dbuf[0..nd];
    const Rounded = struct { buf: [40]u8, n: usize, exp: i32 };
    const roundTo = struct {
        /// `n` significant digits of `ds` (half-up), with the exponent after a carry.
        fn f(ds: []const u8, exp: i32, n: usize) Rounded {
            var r: Rounded = .{ .buf = undefined, .n = n, .exp = exp };
            const keep = @min(n, 16);
            for (0..n) |i| r.buf[i] = if (i < keep and i < ds.len) ds[i] else '0';
            if (keep < ds.len and ds[keep] >= '5') {
                var i = keep;
                while (i > 0) {
                    i -= 1;
                    if (r.buf[i] == '9') {
                        r.buf[i] = '0';
                    } else {
                        r.buf[i] += 1;
                        return r;
                    }
                }
                r.buf[0] = '1'; // 9.99 -> 10.0: the digits are all zeros now
                r.exp += 1;
            }
            return r;
        }
    }.f;
    const abs = struct {
        fn f(e: i32) i32 {
            return if (e < 0) -e else e;
        }
    }.f;
    // m: the mantissa's columns (`d.` plus decimals); lead: a blank sign column.
    var m: usize = undefined;
    var lead: bool = false;
    var r: Rounded = undefined;
    if (abs(e0) < 100) {
        const narrow_pos = !neg and w == 7;
        m = if (narrow_pos) 3 else w - 5;
        lead = !neg and !narrow_pos;
        r = roundTo(digits, e0, m - 1);
        if (abs(r.exp) >= 100) {
            m -= 1;
            if (m < 2) return justRight(arena, try bestNumW(arena, if (neg) -ax else ax, w), w);
            r = roundTo(digits, e0, m - 1);
        }
    } else {
        const neg_col: usize = if (neg) 1 else 0;
        if (w < 5 + neg_col + 2) return justRight(arena, try bestNumW(arena, if (neg) -ax else ax, w), w);
        m = w - 5 - neg_col;
        r = roundTo(digits, e0, m - 1);
        if (abs(r.exp) < 100) { // -9.99E-100 rounds to -1.0E-99: the exponent's column goes to one more zero
            m += 1;
            r.buf[r.n] = '0';
            r.n = m - 1;
        }
    }
    // No more than 14 significant digits are written; the rest are zeros (e22.
    // of 1/3 is ` 3.333333333333300E-01`, of -2/3 `-6.666666666666600E-01`).
    if (r.n > 14) @memset(r.buf[14..r.n], '0');
    var body: std.ArrayList(u8) = .empty;
    if (neg) try body.append(arena, '-') else if (lead) try body.append(arena, ' ');
    try body.append(arena, r.buf[0]);
    try body.append(arena, '.');
    try body.appendSlice(arena, r.buf[1..r.n]);
    try body.append(arena, 'E');
    try body.append(arena, if (r.exp < 0) '-' else '+');
    try appendPadded(arena, &body, @intCast(abs(r.exp)), 2);
    return justRight(arena, body.items, w);
}

/// The E-body `[-]m.dddE±nn` at `d` mantissa decimals, with NO width padding —
/// the caller checks its length. exp renormalizes +1 when rounding lifts the
/// mantissa to 10.xxx.
fn buildEBody(arena: std.mem.Allocator, ax: f64, exp_in: i32, exp_digits: usize, neg: bool, d: usize) Error![]const u8 {
    var exp = exp_in;
    // A double carries ~15-16 significant decimal digits; scaling by 10^d for
    // d≥19 both overflows the u64 mantissa (@intFromFloat then panics — the
    // BUG-efmtcrash abort at wide Ew.d) and would only emit conversion noise past
    // double precision. Compute at most 15 decimals into the integer mantissa and
    // pad the remaining positions with text zeros — SAS renders wide Ew.d the same
    // way (mantissa to representable precision, zero-filled to width).
    // ponytail: 15 is the IEEE-754 f64 decimal-precision ceiling; only revisit if
    // this ever renders from an f80/f128.
    const dc: usize = @min(d, 15); // typed: bare @min narrows to u4, then dc+1 overflows
    var mant: f64 = if (ax == 0) 0 else eMantissa(ax, exp);
    var mi: u64 = @intFromFloat(@round(mant * pow10f(@intCast(dc))));
    if (@as(f64, @floatFromInt(mi)) >= pow10f(@intCast(dc + 1))) { // rounded up to 10.xxx → renormalize
        exp += 1;
        mant = eMantissa(ax, exp);
        mi = @intFromFloat(@round(mant * pow10f(@intCast(dc))));
    }
    // mantissa digits: leading digit + d decimals. The first dc+1 come from the
    // integer mantissa (zero-padded up front if short); decimals beyond double
    // precision are trailing zeros.
    var mbuf: [24]u8 = undefined;
    const ms = std.fmt.bufPrint(&mbuf, "{d}", .{mi}) catch unreachable;
    var digits: [40]u8 = undefined;
    const total = d + 1;
    const calc_total = dc + 1;
    const pad = if (ms.len < calc_total) calc_total - ms.len else 0;
    @memset(digits[0..pad], '0');
    @memcpy(digits[pad .. pad + ms.len], ms);
    @memset(digits[pad + ms.len .. total], '0'); // decimals past f64 precision
    const dstr = digits[0..total];

    var body: std.ArrayList(u8) = .empty;
    if (neg) try body.append(arena, '-');
    try body.append(arena, dstr[0]);
    if (d > 0) {
        try body.append(arena, '.');
        try body.appendSlice(arena, dstr[1..]);
    }
    try body.append(arena, 'E');
    try body.append(arena, if (exp < 0) '-' else '+');
    try appendPadded(arena, &body, @intCast(if (exp < 0) -exp else exp), exp_digits);
    return body.items;
}

/// PERCENTw.d — scale by 100 and lay the field out as SAS does: one slot for
/// `(` (blank when positive), the number right-justified in the inner `w-3`
/// columns, then `%`, then one slot for `)` (blank when positive). So
/// `percent8.1` of 0.256 is `  25.6% ` and of -0.256 `( 25.6%)`. The inner
/// field fits like `w.d`: decimals drop first (`percent6.1` → `  26% `), then
/// the E form (`percent6.` of 12.3456 → ` 1E3% `), then asterisks (`percent4.`
/// of 1 → ` *% `) — live SAS 9.4 (BUG-substrpadded).
///
/// PERCENTNw.d (`minus`) lays out the same field but writes a minus sign
/// right before the number and blanks both paren slots (SAS 9.4:
/// `percentn.` of -0.25 is ` -25% `, `percentn5.` `-25% `).
fn renderPercentN(arena: std.mem.Allocator, x: f64, w: usize, d_in: usize, minus: bool) Error![]const u8 {
    if (std.math.isNan(x)) return missingAtPointClamped(arena, missChar(x), w, d_in, 2, w -| 3);
    const scaled = x * 100.0;
    const neg = scaled < 0;
    if (w == 0) {
        // No field (internal callers only): natural form.
        var body: std.ArrayList(u8) = .empty;
        if (neg) try body.append(arena, '(');
        const num = (try buildFixed(arena, @abs(scaled), @min(d_in, 31), false, false)) orelse try bestNumW(arena, @abs(scaled), 0);
        try body.appendSlice(arena, num);
        try body.append(arena, '%');
        if (neg) try body.append(arena, ')');
        return body.items;
    }
    if (w < 4) return stars(arena, w);
    const inner_w = w - 3;
    // The inner field is an ordinary w.d field: decimals drop first, then the
    // BEST fallback (`percent6.2` of 123.456 → ` 1E4% `), then asterisks.
    const inner = try renderNum(arena, @abs(scaled), inner_w, @min(d_in, 31), false, false, false);
    const out = try arena.alloc(u8, w);
    out[0] = if (neg and !minus) '(' else ' ';
    @memcpy(out[1 .. 1 + inner_w], inner);
    out[w - 2] = '%';
    out[w - 1] = if (neg and !minus) ')' else ' ';
    if (neg and minus) {
        var k: usize = 1;
        while (k < 1 + inner_w and out[k] == ' ') k += 1;
        out[k - 1] = '-';
    }
    return out;
}

/// NUMXw.d — the w.d field with a comma as the decimal separator (SAS 9.4:
/// `numx10.2` of 1234.5678 is `   1234,57`, `numx.` is NUMX12.).
fn renderNumx(arena: std.mem.Allocator, x: f64, w: usize, d: usize) Error![]const u8 {
    const s = try renderNum(arena, x, w, d, false, false, false);
    if (std.mem.indexOfScalar(u8, s, '.') == null or std.math.isNan(x)) return s;
    const m = try arena.dupe(u8, s);
    for (m) |*c| if (c.* == '.') {
        c.* = ',';
    };
    return m;
}

/// SSNw. — a nine-digit integer as `ddd-dd-dddd`, zero-padded, fraction
/// truncated; a value that is missing, negative or over nine digits writes
/// `...-..-....` (SAS 9.4 runs). The width must be 11 (ERROR 29-185 else).
fn renderSsn(arena: std.mem.Allocator, x: f64, spec_text: []const u8, w: usize) Error![]const u8 {
    checkWidthRange(spec_text, w, 11, 11);
    if (std.math.isNan(x) or x < 0 or x >= 1e9) return arena.dupe(u8, "...-..-....");
    const n: u64 = @intFromFloat(@trunc(x));
    return std.fmt.allocPrint(arena, "{d:0>3}-{d:0>2}-{d:0>4}", .{ n / 1_000_000, (n / 10_000) % 100, n % 10_000 });
}

/// NLPCTIw.d — percentage of the INTERNATIONAL expression (SAS 9.4 Formats
/// Reference p.417). Locale-INVARIANT, unlike the parked NLPCTw.d (p.415): the
/// Comparisons paragraph pins "a comma (,) as thousands separator and a period
/// (.) as a decimal separator" always, and the NLPCT entry's own example shows
/// nlpcti output identical under en_US and German_Germany (`-1,234.57%`).
/// ×100 like PERCENTw.d, but a MINUS sign for negatives (not parens), trailing
/// `%`, RIGHT-justified (the manual says Left; SAS 9.4 M9 right-aligns,
/// GAP-fmtdecimalsmore). Default w 6, d 0 (GAP-fmtwrite-unimpl).
fn renderNlpcti(arena: std.mem.Allocator, x: f64, w: usize, d_in: usize) Error![]const u8 {
    // A missing value sits at the decimal point, two columns (`%` and a blank) from
    // the right; with no room for the decimals SAS 9.4 writes a blank field.
    if (std.math.isNan(x)) {
        if (w > 0 and @as(usize, @min(d_in, 31)) + 3 > w) return justRight(arena, "", w);
        return missingAtPoint(arena, missChar(x), w, @min(d_in, 31), 2);
    }
    const scaled = x * 100.0;
    const neg = scaled < 0;
    const sign: []const u8 = if (neg) "-" else "";
    // SAS 9.4 M9 ladder (GAP-fmtdecimalsmore, measured): the grouped form with all
    // `d` decimals; when it is too wide the GROUPING goes first (all `d` decimals,
    // then fewer) — `nlpcti16.12` of -123456.78/100*100 is `-123456.7800000%`,
    // not `-123,456.780000%`; then BESTw of the number.
    var d: usize = @min(d_in, 31);
    if (try buildFixed(arena, @abs(scaled), d, true, false)) |num| {
        const body = try std.fmt.allocPrint(arena, "{s}{s}%", .{ sign, num });
        if (w == 0 or body.len <= w) return justRight(arena, body, w);
    }
    while (true) : (d -= 1) {
        if (try buildFixed(arena, @abs(scaled), d, false, false)) |num| {
            const body = try std.fmt.allocPrint(arena, "{s}{s}%", .{ sign, num });
            if (w == 0 or body.len <= w) return justRight(arena, body, w);
            if (std.mem.startsWith(u8, num, "0.") and body.len == w + 1) // the `0` before the point goes first
                return justRight(arena, try std.fmt.allocPrint(arena, "{s}{s}%", .{ sign, num[1..] }), w);
        } else break; // too big for the integer path → BEST / asterisks below
        if (d == 0) break;
    }
    if (w > @as(usize, 2) + @intFromBool(neg)) {
        const best = try bestNumW(arena, @abs(scaled), w - 1 - @intFromBool(neg));
        const bt = std.mem.trim(u8, best, " ");
        const body = try std.fmt.allocPrint(arena, "{s}{s}%", .{ sign, bt });
        if (body.len <= w) return justRight(arena, body, w);
    }
    return stars(arena, w);
}

/// NLPCTNw.d — percentages with a MINUS sign for negative values (SAS 9.4
/// Formats Reference p.418: "multiplies negative values by 100, adds a minus
/// sign … and adds a percent sign (%) to the end"; example x=-0.02 → `-2%`).
/// No thousands separator anywhere in the entry — locale-invariant, unlike the
/// parked NLPCTPw.d (p.419). Alignment Right; the width Tip reserves "the
/// minus sign, the percent sign, and a trailing blank, whether the number is
/// negative or positive" — so the body always ends in one blank (`-2% `; the
/// Range floor 4 is exactly `-2% `). Default w 6, d 0 (GAP-fmtwrite-unimpl).
fn renderNlpctn(arena: std.mem.Allocator, x: f64, w: usize, d_in: usize) Error![]const u8 {
    // A missing value sits at the decimal point, two columns from the right; with
    // no room for the decimals it sits three columns from the right (SAS 9.4 M9).
    if (std.math.isNan(x)) {
        const dd: usize = @min(d_in, 31);
        if (w >= 3) {
            const field = try arena.alloc(u8, w);
            @memset(field, ' ');
            field[if (dd + 3 < w) w - dd - 3 else w - 3] = missChar(x);
            return field;
        }
        return justRight(arena, missStr(x), w);
    }
    const scaled = x * 100.0;
    const neg = scaled < 0;
    // SAS 9.4 M9 (GAP-fmtdecimalsmore, measured): the field always reserves the
    // minus slot, the `%` and the trailing blank, so a positive value also gets
    // w-3 columns for its digits (nlpctn16.15 of 0.5 is `50.0000000000%`, 13
    // digit columns); too wide → fewer decimals, then BESTw of the number.
    var d: usize = @min(d_in, 31);
    while (true) : (d -= 1) {
        if (try buildFixed(arena, @abs(scaled), d, false, false)) |num| {
            if (w == 0 or num.len + 3 <= w) {
                const body = try std.fmt.allocPrint(arena, "{s}{s}% ", .{ if (neg) "-" else "", num });
                return justRight(arena, body, w);
            }
            if (std.mem.startsWith(u8, num, "0.") and num.len + 3 == w + 1) // the `0` before the point goes first
                return justRight(arena, try std.fmt.allocPrint(arena, "{s}{s}% ", .{ if (neg) "-" else "", num[1..] }), w);
        } else break; // too big for the integer path → BEST / asterisks below
        if (d == 0) break;
    }
    if (w > 3) {
        const best = try bestNumW(arena, @abs(scaled), w - 3);
        const bt = std.mem.trim(u8, best, " ");
        if (bt.len + 3 <= w) {
            const body = try std.fmt.allocPrint(arena, "{s}{s}% ", .{ if (neg) "-" else "", bt });
            return justRight(arena, body, w);
        }
    }
    return stars(arena, w);
}

/// EUROw.d/EUROXw.d — numeric with a leading euro symbol `E` (SAS 9.4 Formats
/// Reference p.215: "similar to the DOLLARw.d format, except that DOLLARw.d
/// format writes a leading dollar sign instead of the euro symbol"; p.218:
/// EUROX "reverses the roles of the decimal point and the comma" like
/// DOLLARX). NOT locale-driven, unlike the NL* family — fixed separators.
/// Default w 6, Range 1–32, d Default 0. The w=6 default-length logs (p.217,
/// p.220) pin the fit ladder: reduce d → drop the SYMBOL keeping grouping
/// (`55,555`, not `E55555` — the opposite rung order to renderNum's DOLLAR
/// ladder) → drop grouping → BESTw (`7.78E6`, separators NOT swapped under
/// EUROX) → asterisks (GAP-fmtwrite-unimpl).
fn renderEuro(arena: std.mem.Allocator, x: f64, w: usize, d_in: usize, swap: bool) Error![]const u8 {
    if (std.math.isNan(x)) return missingAtPoint(arena, missChar(x), w, d_in, 0);
    // SAS 9.4 M9 ladder (GAP-fmtdecimalsmore, measured): the sign follows the `E`
    // (`E-1,234.57`); the full form is `E`, grouping and all `d` decimals; then
    // `E` without grouping at all `d` decimals; then the plain w.d form (decimals
    // reduce, no `E`, no grouping; EUROX swaps its separators too). The manual's
    // "drop the E, keep grouping" rung (p.217) does not occur: euro6.0 of 55555.55
    // is `E55556`, euro6.2 is `55556`.
    const d: usize = @min(d_in, 31);
    if (try euroBody(arena, x, d, true, swap)) |body|
        if (w == 0 or body.len <= w) return justRight(arena, body, w);
    if (try euroBody(arena, x, d, false, swap)) |body|
        if (w == 0 or body.len <= w) return justRight(arena, body, w);
    const plain = try renderNum(arena, x, w, d, false, false, false);
    if (!swap or std.mem.indexOfScalar(u8, plain, 'E') != null or std.mem.indexOfScalar(u8, plain, '*') != null) return plain;
    // Measured: EUROX swaps the decimal point only while the plain form still has
    // all `d` decimals (eurox8.2 of 55555.55 is `55555,55`, eurox7.2 `55555.6`).
    const dot = std.mem.indexOfScalar(u8, plain, '.') orelse return plain;
    if (plain.len - dot - 1 != d) return plain;
    const m = try arena.dupe(u8, plain);
    for (m) |*c| if (c.* == '.') {
        c.* = ',';
    };
    return m;
}

/// The fixed EURO/EUROX body via buildFixed: `E` before the sign, then for EUROX
/// swap the separator roles (`,`↔`.`). Null when too big for the integer path.
fn euroBody(arena: std.mem.Allocator, x: f64, d: usize, commas: bool, swap: bool) Error!?[]const u8 {
    const s = (try buildFixed(arena, x, d, commas, false)) orelse return null;
    const m = try arena.alloc(u8, s.len + 1);
    m[0] = 'E';
    for (s, 0..) |c, i| m[i + 1] = switch (c) {
        ',' => if (swap) '.' else ',',
        '.' => if (swap) ',' else '.',
        else => c,
    };
    return m;
}

/// FRACTw. — the value as a reduced fraction `p/q`, right-justified in `w`
/// (SAS 9.4 Formats Reference, FRACTw. Format p.224: default w 10, range 4–32;
/// "writes fractions in reduced form (for example, 1/2 instead of 50/100)").
/// The most accurate rational whose `p/q` display fits the field, walked through
/// the continued fraction of |x|: convergent/semiconvergent candidates improve
/// monotonically, so per CF step the widest-fitting one is champion and a later
/// champion only replaces the incumbent when strictly closer in f64 (doc rows:
/// 0.6666666667 fract8. → `     2/3`, 0.2784 fract8. → ` 174/625`). The strict
/// rule keeps deep convergents of a decimal-typed input — which tie at f64
/// noise — from displacing the simpler intended fraction. An exact hit
/// (err == 0) stops the walk: nothing later is shorter. Integers render `n/1`
/// (doc silent); the plain-integer rendering competes on error and wins when no
/// exact `n/1` fits (123456 fract7. → ` 123456`); nothing fits → asterisks.
/// ponytail: the CF runs on the f64 working value, so partial quotients past
/// q ≈ 1e15 are noise — unreachable for w ≤ 32 except for irrationals, where
/// any display-fitting answer is unverifiable anyway.
fn renderFract(arena: std.mem.Allocator, x: f64, w_in: usize) Error![]const u8 {
    const w = if (w_in == 0) 10 else w_in; // doc default 10
    if (std.math.isNan(x)) return justRight(arena, try arena.dupe(u8, &[_]u8{missChar(x)}), w);
    const ax = @abs(x);
    const neg = x < 0;
    // Display budget: [-]p/q must fit w. Beyond 1e30 even `n/1` overflows w ≤ 32.
    const dispCap = struct {
        fn f(p: u128, q: u128, s: bool, width: usize) bool {
            var pb: [40]u8 = undefined;
            const ps = std.fmt.bufPrint(&pb, "{d}", .{p}) catch unreachable;
            var qb: [40]u8 = undefined;
            const qs = std.fmt.bufPrint(&qb, "{d}", .{q}) catch unreachable;
            return @as(usize, @intFromBool(s)) + ps.len + 1 + qs.len <= width;
        }
    }.f;
    var best_p: u128 = 0;
    var best_q: u128 = 1;
    var best_err: f64 = ax;
    // `0/1` — the always-simplest candidate (skipped for huge |x|, where no
    // fraction can fit and showing 0/1 for 1e300 would be silently wrong).
    var have_best = ax < 1.0e30 and dispCap(0, 1, neg, w);
    if (ax < 1.0e30) {
        var p_im2: u128 = 0;
        var p_im1: u128 = 1;
        var q_im2: u128 = 1;
        var q_im1: u128 = 0;
        var cf = ax;
        var iter: usize = 0;
        while (iter < 256 and std.math.isFinite(cf) and best_err > 0) : (iter += 1) {
            const a_f = @floor(cf);
            if (a_f > 1.0e18) break; // quotient beyond f64 precision — noise
            const a: u128 = @intFromFloat(a_f);
            // Largest semiconvergent index i ∈ [1,a] with p(i)/q(i) display-fitting.
            // p,q grow monotonically in i ⇒ binary search; caps keep u128 safe.
            const qcap: u128 = 10_000_000_000_000_000_000_000_000_000_000; // 1e31
            var i_max: u128 = a;
            if (q_im1 > 0) i_max = @min(i_max, (qcap - q_im2) / q_im1);
            if (p_im1 > 0) i_max = @min(i_max, (qcap - p_im2) / p_im1);
            var lo: u128 = 1;
            var hi: u128 = i_max;
            var take: u128 = 0;
            while (lo <= hi) {
                const mid = lo + (hi - lo) / 2;
                if (dispCap(mid * p_im1 + p_im2, mid * q_im1 + q_im2, neg, w)) {
                    take = mid;
                    lo = mid + 1;
                } else hi = mid - 1;
            }
            if (take > 0) {
                const cp = take * p_im1 + p_im2;
                const cq = take * q_im1 + q_im2;
                const err = @abs(ax - @as(f64, @floatFromInt(cp)) / @as(f64, @floatFromInt(cq)));
                if (!have_best or err < best_err) {
                    best_p = cp;
                    best_q = cq;
                    best_err = err;
                    have_best = true;
                }
            }
            if (take < a or cf == a_f) break; // display exhausted, or CF terminates
            const pn = a * p_im1 + p_im2;
            const qn = a * q_im1 + q_im2;
            p_im2 = p_im1;
            p_im1 = pn;
            q_im2 = q_im1;
            q_im1 = qn;
            cf = 1.0 / (cf - a_f);
        }
    }
    // The plain-integer rendering competes on error (the fraction wins ties):
    // an integer value whose `n/1` overflows the field prints as the exact
    // integer rather than a coarser inexact fraction (123456 fract7. → 123456,
    // not 99999/1).
    if (try buildFixed(arena, x, 0, false, false)) |ibody| {
        if (w == 0 or ibody.len <= w) {
            const ierr = @abs(ax - @as(f64, @floatFromInt(scaledRoundExact(ax, 0) orelse 0)));
            if (!have_best or ierr < best_err) return justRight(arena, ibody, w);
        }
    }
    if (have_best) {
        const body = if (neg)
            try std.fmt.allocPrint(arena, "-{d}/{d}", .{ best_p, best_q })
        else
            try std.fmt.allocPrint(arena, "{d}/{d}", .{ best_p, best_q });
        return justRight(arena, body, w);
    }
    if (w > 0) return stars(arena, w); // nothing fits the field (SAS overflow)
    return bestNumW(arena, x, 0); // `fract.` with w never set — unreachable (default 10)
}

/// Dw.p — fixed-point with decimal points aligned across values of similar
/// magnitude (SAS Formats and Informats: Reference, Dw.p Format: default w 12,
/// range 1-32; p default 3, "if p is omitted or is specified as 0, then p is
/// set to 3"). ODS output data sets carry D12.3 on nValue columns.
///
/// The manual does not state the grouping. This rule reproduces every fixed
/// form among 4,108 real SAS 9.4 M9 results probed for w = 6..16 and p = 0..9
/// (p <= w-3), both signs, magnitudes 1e-9 to 1e16; it also yields the
/// manual's six D10.4 rows.
/// With u = w-2 (a sign column and the decimal point) and m integer digits:
///  - the main group shows d1 = (u+p-1)/2 decimals and holds up to u-d1
///    integer digits, down to the magnitude that still shows p significant
///    digits (D12.3: 6 decimals from 0.000123 to 9999.999999);
///  - larger values lose u-p decimals per u-p further integer digits, then
///    print as integers (D12.5: 7, 2, 0 decimals; D12.3: 6, 0);
///  - smaller values take u-1 decimals while that shows p significant digits,
///    else down to 1e-5 the widest fixed form (a positive value also uses the
///    sign column), else BESTw. notation, as do integers too wide for w.
/// When p > w-3 there is no room for groups and the value takes as many
/// decimals as the field holds (D4.0 on a year prints 1949).
/// Not verified, so they fail loud: p > 9, w > 16 (needs SAS's
/// 15-significant-digit cut), w < 4, and with w < 6 the fractions SAS prints
/// without a leading zero or as 0.00 in place of E notation.
fn renderD(arena: std.mem.Allocator, x: f64, w_in: usize, p_in: usize) Error![]const u8 {
    const w = if (w_in == 0) 12 else w_in; // doc default 12
    const p = if (p_in == 0) 3 else p_in; // doc: omitted or 0 → 3
    if (std.math.isNan(x) or !std.math.isFinite(x)) return renderNum(arena, x, w, 0, false, false, false);
    if (w < 4 or w > 16 or p > 9) {
        reportUnknownFormat("d", false);
        return stars(arena, w);
    }
    if (x == 0) return justRight(arena, "0", w);
    const u = w - 2;
    const neg: usize = @intFromBool(x < 0);
    const ax = @abs(x);
    // k = decimal exponent of |x|, via log10 with a pow10 fixup so exact
    // powers of ten land on the right side.
    var k: i32 = @intFromFloat(@floor(std.math.log10(ax)));
    if (ax < pow10f(k)) k -= 1;
    if (ax >= pow10f(k + 1)) k += 1;
    var pass: usize = 0;
    while (pass < 2) : (pass += 1) {
        const body = try dBody(arena, x, w, p, u, neg, k) orelse {
            reportUnknownFormat("d", false);
            return stars(arena, w);
        };
        // A value that rounds up into the next magnitude takes that group.
        if (body.len <= w) return justRight(arena, body, w);
        k += 1;
    }
    const best = try bestNumW(arena, x, w);
    return if (best.len > w) stars(arena, w) else justRight(arena, best, w);
}

/// Null: a shape whose SAS convention is not verified (see renderD).
fn dBody(arena: std.mem.Allocator, x: f64, w: usize, p: usize, u: usize, neg: usize, k: i32) Error!?[]const u8 {
    const pi: i32 = @intCast(p);
    const ui: i32 = @intCast(u);
    const wi: i32 = @intCast(w);
    const ni: i32 = @intCast(neg);
    const m: i32 = if (k >= 0) k + 1 else 1;
    const narrow = w < 6; // SAS drops leading zeros and avoids E here
    var d: i32 = undefined;
    if (pi + 3 > wi) {
        // p leaves no room for groups: as many decimals as the field holds.
        if (k >= 0) {
            if (m + ni > wi) return try bestNumW(arena, x, w);
            d = @max(0, wi - ni - m - 1);
        } else {
            d = wi - ni - 2;
            if (narrow and neg == 1) return null;
            if (k < -5 or d + k + 1 < 1) return if (narrow) null else try bestNumW(arena, x, w);
        }
    } else {
        const d1: i32 = @divFloor(ui + pi - 1, 2);
        if (k >= pi - d1 - 1) {
            const main_digits = ui - d1;
            if (m <= main_digits) {
                d = d1;
            } else {
                const step = ui - pi;
                d = @max(0, d1 - @divFloor(m - main_digits + step - 1, step) * step);
                if (d == 0 and m + ni > wi) return try bestNumW(arena, x, w);
            }
        } else if (ui - 1 + k + 1 >= pi) {
            d = ui - 1;
        } else {
            d = ui - ni;
            if (k < -5 or d + k + 1 < 1) return if (narrow) null else try bestNumW(arena, x, w);
        }
        if (narrow and neg == 1 and k < 0) return null;
    }
    return (try buildFixed(arena, x, @intCast(d), false, false)) orelse try bestNumW(arena, x, w);
}

/// NEGPARENw.d — comma-grouped magnitude; a negative value is wrapped in
/// parentheses `(1,234)`, a positive value reserves the last column (a trailing
/// blank) for the close-paren it doesn't print, so a column of mixed-sign values
/// lines up on the paren. Right-justified in `w` (BUG-fmtxnlneg).
fn renderNegParen(arena: std.mem.Allocator, x: f64, w: usize, d_in: usize) Error![]const u8 {
    // GAP-missingalign: NEGPAREN10.2 is `      .   ` in SAS (one column kept
    // for the parenthesis), and NEGPAREN8. `      . `.
    if (std.math.isNan(x)) return missingAtPointClamped(arena, missChar(x), w, d_in, 1, 0);
    // When the parenthesized form of the magnitude does not fit `w`, SAS 9.4
    // writes COMMAw.d instead, for either sign (`negparen6.` of -1234.5 is
    // `-1,235` and of 1234.5678 ` 1,235`; `negparen9.2` of -1234.5 is
    // `-1,234.50`).
    if (w > 0) if (try buildFixed(arena, @abs(x), @min(d_in, 31), true, false)) |mag| {
        if (mag.len + 2 > w) return renderCommaDollar(arena, x, w, d_in, false);
    };
    // Fit ladder (BUG-percentfit): reduce decimals until the parenthesized /
    // blank-padded body fits `w`; then BESTw/Ew like renderNum; still too wide
    // → asterisk-fill like SAS, never overflow the field.
    var d: usize = @min(d_in, 31);
    while (true) : (d -= 1) {
        if (try buildFixed(arena, @abs(x), d, true, false)) |mag| {
            var body: std.ArrayList(u8) = .empty;
            if (x < 0) {
                try body.append(arena, '(');
                try body.appendSlice(arena, mag);
                try body.append(arena, ')');
            } else {
                try body.appendSlice(arena, mag);
                if (w > 0) try body.append(arena, ' '); // reserve the absent close-paren column
            }
            if (w == 0 or body.items.len <= w) return justRight(arena, body.items, w);
        } else {
            // Too big for the integer path → BEST/E sized to the field.
            const best = try bestNumW(arena, x, w);
            if (w == 0 or best.len <= w) return justRight(arena, best, w);
            break;
        }
        if (d == 0) break;
    }
    return stars(arena, w);
}

const DateFamily = enum { date, seconds };

/// Formats of a date value, and of a datetime or time value, which SAS 9.4 M9
/// fills with asterisks outside 01JAN1582..31DEC20000 (for a datetime or a time
/// value: the same days in seconds; tests/corpus/fmt_date_range).
fn dateFamily(name: []const u8) ?DateFamily {
    for ([_][]const u8{ "date", "mmddyy", "ddmmyy", "yymmdd", "yymmddn", "yymmddb", "yymmddc", "yymmddd", "yymmddp", "yymmdds", "mmddyyb", "mmddyyc", "mmddyyd", "mmddyyn", "mmddyyp", "mmddyys", "ddmmyyb", "ddmmyyc", "ddmmyyd", "ddmmyyn", "ddmmyyp", "ddmmyys", "worddate", "worddatx", "weekdate", "weekdatx", "nldate", "julian", "julday", "pdjulian", "qtr", "qtrr", "yyq", "yyqc", "weekday", "month", "day", "yymmn", "yymm", "yymmc", "yymmd", "yymmp", "yymms", "mmyy", "mmyyc", "mmyyd", "mmyyn", "mmyyp", "mmyys", "monyy", "monname", "downame", "year", "yymon", "e8601da", "b8601da", "nengo" }) |n|
        if (eqi(name, n)) return .date;
    for ([_][]const u8{ "datetime", "dtdate", "dtmonyy", "dtyear", "dtwkdatx", "e8601dt", "e8601dz", "e8601dn", "b8601dt", "b8601dz", "b8601dn", "dateampm", "nldatm", "tod", "time", "timeampm", "nltime", "hhmm", "hour", "mmss", "e8601tm", "b8601tm" }) |n|
        if (eqi(name, n)) return .seconds;
    return null;
}

/// The ISO 8601 formats that write a date.
fn isIsoDated(name: []const u8) bool {
    for ([_][]const u8{ "e8601da", "b8601da", "e8601dt", "e8601dz", "e8601dn", "b8601dt", "b8601dz", "b8601dn" }) |n|
        if (eqi(name, n)) return true;
    return false;
}

/// A year in a field of `digits` (2: the last two; 4: asterisks when the year
/// has five digits, SAS 9.4 M9; 5: a five-digit year, where the width has room).
fn appendYear(arena: std.mem.Allocator, body: *std.ArrayList(u8), y: i64, digits: usize) Error!void {
    if (digits == 4 and y > 9999) return body.appendSlice(arena, "****");
    try appendPadded(arena, body, @intCast(if (digits == 2) @mod(y, 100) else y), digits);
}

/// 2, 4 or (a five-digit year with a spare column, `room`) 5 digits.
fn yearDigits(y: i64, four: bool, room: bool) usize {
    if (!four) return 2;
    return if (y > 9999 and room) 5 else 4;
}

const DateStyle = enum { date, mmddyy, ddmmyy, yymmdd };

fn renderDate(arena: std.mem.Allocator, x: f64, w: usize, style: DateStyle) Error![]const u8 {
    if (std.math.isNan(x)) return justRight(arena, missStr(x), w);
    const xr = @round(x);
    // Outside the displayable date range (roughly years 1–9999) fall back to a
    // plain number — guards both @intFromFloat below and the u32 year cast.
    if (!(xr >= sas_day_min and xr <= sas_day_max))
        return justRight(arena, try std.fmt.allocPrint(arena, "{d}", .{x}), w);
    const ymd = civilFromDays(@as(i64, @intFromFloat(xr)) - unix_epoch_sas_day);
    // Below the format's minimum width nothing fits → all asterisks (SAS 9.4
    // Formats ref: DATEw. range 5-9, MMDDYYw./DDMMYYw./YYMMDDw. range 2-10).
    const min_w: usize = if (style == .date) 5 else 2;
    if (w > 0 and w < min_w) return stars(arena, w);
    // 4-digit year at the wide widths (DATE9 / MMDDYY10), else 2-digit. Built by
    // hand: `{d:0>4}` on a signed year prints a stray '+'.
    const four_digit_year = switch (style) {
        .date => w >= 9, // DATE9/DATE10 ddMMMyyyy, DATE11 dd-MMM-yyyy
        .mmddyy, .ddmmyy, .yymmdd => w >= 10,
    };
    const yd: usize = if (four_digit_year) 4 else 2;
    // Width ladder (BUG-fmtdatewidth): narrow widths drop trailing components,
    // then separators. w=0 (no width given) = the default full form.
    //   MMDDYY/DDMMYY: w2-3 first part, w4 +second, w5 separated pair,
    //   w6-7 compact 6-char (no separators), w8+ separated. YYMMDD: same
    //   ladder with '-' and year first. DATE: w5-6 ddMMM, w7-8 ddMMMyy,
    //   w9-10 ddMMMyyyy (right-justified), w11 dd-MMM-yyyy (BUG-putdate11).
    var body: std.ArrayList(u8) = .empty;
    switch (style) {
        .date => { // ddMMMyy(yy); w≥11 → hyphenated dd-MMM-yyyy (BUG-putdate11)
            const hyph = w >= 11;
            try appendPadded(arena, &body, ymd.d, 2);
            if (hyph) try body.append(arena, '-');
            try body.appendSlice(arena, months[ymd.m - 1]);
            if (w == 0 or w >= 7) {
                if (hyph) try body.append(arena, '-');
                try appendYear(arena, &body, ymd.y, yd);
            }
        },
        .mmddyy, .ddmmyy => { // mm/dd/yy(yy) or dd/mm/yy(yy)
            const first = if (style == .mmddyy) ymd.m else ymd.d;
            const second = if (style == .mmddyy) ymd.d else ymd.m;
            try appendPadded(arena, &body, first, 2);
            if (w == 0 or w >= 4) {
                if (w == 0 or w == 5 or w >= 8) try body.append(arena, '/');
                try appendPadded(arena, &body, second, 2);
            }
            if (w == 0 or w >= 6) {
                if (w == 0 or w >= 8) try body.append(arena, '/');
                try appendYear(arena, &body, ymd.y, yd);
            }
        },
        .yymmdd => { // yy(yy)-mm-dd
            try appendYear(arena, &body, ymd.y, yd);
            if (w == 0 or w >= 4) {
                if (w == 0 or w == 5 or w >= 8) try body.append(arena, '-');
                try appendPadded(arena, &body, ymd.m, 2);
            }
            if (w == 0 or w >= 6) {
                if (w == 0 or w >= 8) try body.append(arena, '-');
                try appendPadded(arena, &body, ymd.d, 2);
            }
        },
    }
    return justRight(arena, body.items, w);
}

/// YYMMDDxw. — year-month-day with a suffix-selected separator (`sep`); `null`
/// sep is the N variant. The same width ladder as YYMMDD (SAS 9.4 runs):
/// w2-3 `yy`, w4 `yymm`, w5 `yy<sep>mm` (N: `yymm` right-justified), w6-7
/// `yymmdd`, w8-9 `yy<sep>mm<sep>dd` (N: w8 `yyyymmdd`), w10 `yyyy<sep>mm<sep>dd`.
/// No width means 8.
fn renderYymmddX(arena: std.mem.Allocator, x: f64, w0: usize, sep: ?u8) Error![]const u8 {
    return renderDateX(arena, x, w0, sep, .ymd);
}

const DateOrder = enum { ymd, mdy, dmy };

/// The YYMMDDx / MMDDYYx / DDMMYYx ladder: the same rungs in the order the
/// format names (MMDDYYB5 `07 04`, MMDDYYN8 `07042020`, DDMMYYS10 `04/07/2020`).
fn renderDateX(arena: std.mem.Allocator, x: f64, w0: usize, sep: ?u8, order: DateOrder) Error![]const u8 {
    const w = if (w0 == 0) 8 else w0;
    if (std.math.isNan(x)) return justRight(arena, missStr(x), w);
    const xr = @round(x);
    if (!(xr >= sas_day_min and xr <= sas_day_max))
        return justRight(arena, try std.fmt.allocPrint(arena, "{d}", .{x}), w);
    if (w < 2) return stars(arena, w);
    const ymd = civilFromDays(@as(i64, @intFromFloat(xr)) - unix_epoch_sas_day);
    const four = if (sep == null) w >= 8 else w >= 10;
    const seps = sep != null and (w == 5 or w >= 8);
    // The three parts in output order; 0 marks the year.
    const parts: [3]u32 = switch (order) {
        .ymd => .{ 0, ymd.m, ymd.d },
        .mdy => .{ ymd.m, ymd.d, 0 },
        .dmy => .{ ymd.d, ymd.m, 0 },
    };
    const n_parts: usize = if (w >= 6) 3 else if (w >= 4) 2 else 1;
    var body: std.ArrayList(u8) = .empty;
    for (parts[0..n_parts], 0..) |part, i| {
        if (i > 0 and seps) try body.append(arena, sep.?);
        if (part == 0)
            try appendYear(arena, &body, ymd.y, if (four) 4 else 2)
        else
            try appendPadded(arena, &body, part, 2);
    }
    return justRight(arena, body.items, w);
}

/// The WORDDATE/WORDDATX/WEEKDATE/WEEKDATX/DTWKDATX width ladder (SAS 9.4
/// runs; every rung right-justified):
///   WORDDATE  w3-8 `Mmm`, w9-11 `Month`, w12-17 `Mmm d, yyyy`, w18+ `Month d, yyyy`
///   WORDDATX  the same rungs with `d Mmm yyyy` / `d Month yyyy`
///   WEEKDATE  w3-8 `Ddd`, w9-14 `Dayname`, w15-16 `Ddd, Mmm d, yy`,
///             w17-22 `Ddd, Mmm d, yyyy`, w23-28 `Dayname, Mmm d, yyyy`,
///             w29+ `Dayname, Month d, yyyy`
///   WEEKDATX  the same rungs with the day before the month (`Ddd, d Mmm yy`)
/// Below w3 nothing fits: asterisks.
const WordStyle = struct { weekday: bool, day_first: bool };

fn renderWordLadder(arena: std.mem.Allocator, x: f64, w0: usize, style: WordStyle) Error![]const u8 {
    const w = if (w0 == 0) @as(usize, if (style.weekday) 29 else 18) else w0;
    if (std.math.isNan(x)) return justRight(arena, missStr(x), w);
    const xr = @round(x);
    if (!(xr >= sas_day_min and xr <= sas_day_max))
        return justRight(arena, try std.fmt.allocPrint(arena, "{d}", .{x}), w);
    if (w < 3) return stars(arena, w);
    const sasday = @as(i64, @intFromFloat(xr));
    const ymd = civilFromDays(sasday - unix_epoch_sas_day);
    const dayname = day_names[@intCast(@mod(sasday + 5, 7))]; // SAS day 0 is a Friday
    const month = full_months[ymd.m - 1];
    // The date part, by rung: abbreviated month and/or 2-digit year.
    const datePart = struct {
        fn f(a: std.mem.Allocator, y: i64, mo: []const u8, d: u32, day_first: bool, two_digit_year: bool, abbr: bool) Error![]const u8 {
            // A year past 9999 is written whole beside a full month name and cut
            // to its first four digits beside an abbreviated one (SAS 9.4 runs).
            var yb: std.ArrayList(u8) = .empty;
            if (two_digit_year) {
                try appendYear(a, &yb, y, 2);
            } else {
                try appendPadded(a, &yb, @intCast(y), 4);
                if (abbr and yb.items.len > 4) yb.items.len = 4;
            }
            return if (day_first)
                std.fmt.allocPrint(a, "{d} {s} {s}", .{ d, mo, yb.items })
            else
                std.fmt.allocPrint(a, "{s} {d}, {s}", .{ mo, d, yb.items });
        }
    }.f;
    const d: u32 = @intCast(ymd.d);
    const text: []const u8 = if (!style.weekday) blk: {
        if (w <= 8) break :blk month[0..3];
        if (w <= 11) break :blk month;
        if (w <= 17) break :blk try datePart(arena, ymd.y, month[0..3], d, style.day_first, false, true);
        break :blk try datePart(arena, ymd.y, month, d, style.day_first, false, false);
    } else blk: {
        if (w <= 8) break :blk dayname[0..3];
        if (w <= 14) break :blk dayname;
        if (w <= 16) break :blk try std.fmt.allocPrint(arena, "{s}, {s}", .{ dayname[0..3], try datePart(arena, ymd.y, month[0..3], d, style.day_first, true, true) });
        if (w <= 22) break :blk try std.fmt.allocPrint(arena, "{s}, {s}", .{ dayname[0..3], try datePart(arena, ymd.y, month[0..3], d, style.day_first, false, true) });
        if (w <= 28) break :blk try std.fmt.allocPrint(arena, "{s}, {s}", .{ dayname, try datePart(arena, ymd.y, month[0..3], d, style.day_first, false, true) });
        break :blk try std.fmt.allocPrint(arena, "{s}, {s}", .{ dayname, try datePart(arena, ymd.y, month, d, style.day_first, false, false) });
    };
    return justRight(arena, text, w);
}

/// WORDDATEw. — `Month d, yyyy` (default w 18).
fn renderWordDate(arena: std.mem.Allocator, x: f64, w: usize) Error![]const u8 {
    return renderWordLadder(arena, x, w, .{ .weekday = false, .day_first = false });
}

/// WEEKDATEw. — "Saturday, July 4, 2020" (default w 29).
fn renderWeekDate(arena: std.mem.Allocator, x: f64, w: usize) Error![]const u8 {
    return renderWordLadder(arena, x, w, .{ .weekday = true, .day_first = false });
}

/// WEEKDATXw. — day-of-week then day-before-month: "Thursday, 16 January 2020".
fn renderWeekDatx(arena: std.mem.Allocator, x: f64, w: usize) Error![]const u8 {
    return renderWordLadder(arena, x, w, .{ .weekday = true, .day_first = true });
}

/// WORDDATXw. — day before month: "16 January 2020".
fn renderWordDatx(arena: std.mem.Allocator, x: f64, w: usize) Error![]const u8 {
    return renderWordLadder(arena, x, w, .{ .weekday = false, .day_first = true });
}

/// NLDATEw. under the en_US locale (SAS 9.4 runs): `Month dd, yyyy` (2-digit
/// day) when it fits in w, else `mm/dd/yyyy`; LEFT-justified. Default w 20,
/// range 10-200.
fn renderNlDate(arena: std.mem.Allocator, x: f64, w0: usize) Error![]const u8 {
    const w = if (w0 == 0) 20 else w0;
    if (std.math.isNan(x)) return justRight(arena, missStr(x), w);
    const ymd = ymdFromSasDay(x) orelse return justRight(arena, try std.fmt.allocPrint(arena, "{d}", .{x}), w);
    var long: std.ArrayList(u8) = .empty;
    try long.appendSlice(arena, full_months[ymd.m - 1]);
    try long.append(arena, ' ');
    try appendPadded(arena, &long, ymd.d, 2);
    try long.appendSlice(arena, ", ");
    try appendPadded(arena, &long, @intCast(@mod(ymd.y, 10000)), 4); // a year past 9999 keeps its last four digits
    if (long.items.len <= w) return justLeft(arena, long.items, w);
    var short: std.ArrayList(u8) = .empty;
    try appendPadded(arena, &short, ymd.m, 2);
    try short.append(arena, '/');
    try appendPadded(arena, &short, ymd.d, 2);
    try short.append(arena, '/');
    try appendPadded(arena, &short, @intCast(@mod(ymd.y, 10000)), 4);
    if (short.items.len <= w) return justLeft(arena, short.items, w);
    return stars(arena, w);
}

/// JULIANw. — `yyddd` (w≤5) or `yyyyddd` (w≥7): 16JAN2020 → 20016 / 2020016.
fn renderJulian(arena: std.mem.Allocator, x: f64, w: usize) Error![]const u8 {
    if (std.math.isNan(x)) return justRight(arena, missStr(x), w);
    const xr = @round(x);
    if (!(xr >= sas_day_min and xr <= sas_day_max)) return justRight(arena, try std.fmt.allocPrint(arena, "{d}", .{x}), w);
    const ymd = civilFromDays(@as(i64, @intFromFloat(xr)) - unix_epoch_sas_day);
    const doy = @as(i64, @intFromFloat(xr)) - (daysFromCivil(ymd.y, 1, 1) + sas_epoch_days) + 1;
    const four = w == 0 or w >= 7;
    if (four and ymd.y > 9999) return stars(arena, if (w == 0) 7 else w);
    var body: std.ArrayList(u8) = .empty;
    try appendYear(arena, &body, ymd.y, if (four) 4 else 2);
    try appendPadded(arena, &body, @intCast(doy), 3);
    return justRight(arena, body.items, w);
}

/// QTRw. — the quarter (1–4), or roman (I–IV) for QTRR.
fn renderQtr(arena: std.mem.Allocator, x: f64, w: usize, roman: bool) Error![]const u8 {
    if (std.math.isNan(x)) return justRight(arena, missStr(x), w);
    const ymd = ymdFromSasDay(x) orelse return justRight(arena, try std.fmt.allocPrint(arena, "{d}", .{x}), w);
    const q: usize = @intCast(@divTrunc(ymd.m - 1, 3) + 1); // 1..4
    if (roman) return justRight(arena, ([_][]const u8{ "I", "II", "III", "IV" })[q - 1], w);
    return justRight(arena, try std.fmt.allocPrint(arena, "{d}", .{q}), w);
}

/// YYQw. / YYQCw. — `yyyy<sep>q` (w≥6) or `yy<sep>q`: 2020Q1 / 2020:1.
fn renderYyq(arena: std.mem.Allocator, x: f64, w: usize, sep: u8) Error![]const u8 {
    if (std.math.isNan(x)) return justRight(arena, missStr(x), w);
    const ymd = ymdFromSasDay(x) orelse return justRight(arena, try std.fmt.allocPrint(arena, "{d}", .{x}), w);
    const q = @divTrunc(ymd.m - 1, 3) + 1;
    var body: std.ArrayList(u8) = .empty;
    try appendYear(arena, &body, ymd.y, yearDigits(ymd.y, w == 0 or w >= 6, w >= 7));
    try body.append(arena, sep);
    try appendPadded(arena, &body, @intCast(q), 1);
    return justRight(arena, body.items, w);
}

/// YYMMNw. — `yyyymm` with no separator (16JAN2020 → 202001).
fn renderYymmn(arena: std.mem.Allocator, x: f64, w: usize) Error![]const u8 {
    if (std.math.isNan(x)) return justRight(arena, missStr(x), w);
    const ymd = ymdFromSasDay(x) orelse return justRight(arena, try std.fmt.allocPrint(arena, "{d}", .{x}), w);
    var body: std.ArrayList(u8) = .empty;
    try appendYear(arena, &body, ymd.y, yearDigits(ymd.y, w == 0 or w >= 6, w >= 7));
    try appendPadded(arena, &body, @intCast(ymd.m), 2);
    return justRight(arena, body.items, w);
}

/// YYMMw. / MMYYw. and their separator variants (GAP-fmtyymm) — `<yyyy|yy><sep><mm>`
/// (YYMM) or `<mm><sep><yyyy|yy>` (MMYY). The base format's separator is the literal
/// letter `M` (01MAR2020 → `2020M03` / `03M2020`); the xw. variants swap it: C=`:`,
/// D=`-`, P=`.`, S=`/`, N=none. A 4-digit year needs the full-width field — w≥7 with
/// a 1-char separator, w≥6 for the separator-less N form (matching renderYymmn's rule;
/// default w 7 ⇒ 4-digit). SAS 9.4 "YYMMw./MMYYw. Format".
fn renderYymm(arena: std.mem.Allocator, x: f64, w: usize, sep: ?u8, month_first: bool) Error![]const u8 {
    if (std.math.isNan(x)) return justRight(arena, missStr(x), w);
    const ymd = ymdFromSasDay(x) orelse return justRight(arena, try std.fmt.allocPrint(arena, "{d}", .{x}), w);
    const four = w == 0 or w >= (if (sep == null) @as(usize, 6) else 7);
    var body: std.ArrayList(u8) = .empty;
    if (month_first) { // MMYY never widens to a five-digit year
        try appendPadded(arena, &body, ymd.m, 2);
        if (sep) |s| try body.append(arena, s);
        try appendYear(arena, &body, ymd.y, if (four) 4 else 2);
    } else {
        try appendYear(arena, &body, ymd.y, yearDigits(ymd.y, four, w >= 8));
        if (sep) |s| try body.append(arena, s);
        try appendPadded(arena, &body, ymd.m, 2);
    }
    return justRight(arena, body.items, w);
}

const DatePart = enum { weekday, month, day };

/// WEEKDAYw. (1=Sun..7=Sat) / MONTHw. (1–12) / DAYw. (1–31) — a right-justified number.
fn renderDatePart(arena: std.mem.Allocator, x: f64, w: usize, part: DatePart) Error![]const u8 {
    if (std.math.isNan(x)) return justRight(arena, missStr(x), w);
    const xr = @round(x);
    if (!(xr >= sas_day_min and xr <= sas_day_max)) return justRight(arena, try std.fmt.allocPrint(arena, "{d}", .{x}), w);
    const ymd = civilFromDays(@as(i64, @intFromFloat(xr)) - unix_epoch_sas_day);
    const n: i64 = switch (part) {
        .weekday => @as(i64, @intCast(@mod(@as(i64, @intFromFloat(xr)) + 5, 7))) + 1, // 1=Sunday
        .month => ymd.m,
        .day => ymd.d,
    };
    return justRight(arena, try std.fmt.allocPrint(arena, "{d}", .{n}), w);
}

/// TIMEw.d — a SAS time (seconds since midnight) as hh:mm:ss<.ff>, right-justified.
/// Hours are not capped at 24 (SAS time deltas can exceed a day). Width ladder
/// (BUG-fmttimewidth): w 2–4 → hh, w 5–7 → hh:mm, w ≥ 8 → hh:mm:ss (a component
/// is shown only whole, never truncated mid-field); d appends `.ff` fractional
/// seconds when they fit (w ≥ 9+d). w=0 (no width given) = the full form.
/// TIMEw.d and siblings. `zero_pad_hour` distinguishes the two hour conventions
/// that share this body: SAS TIME/NLTIME BLANK-pad a single-digit leading hour
/// (` 9:05:00`, matching TIMEAMPM/HHMM — justRight supplies the blank), while ISO
/// E8601TM and TOD zero-pad to 2 digits (`09:05:00`). TOD used to be listed on the
/// blank-pad side here; Language Reference: Concepts' format tables contradict that, printing `TIME. 19434
/// -> 5:23:54` next to `TOD. 19434 -> 05:23:54` (printed p.147 and p.150) —
/// NOTE-todhourpad. Minutes/seconds are always
/// 2-digit zero-padded. Component inclusion is fit-based off the actual hour width:
/// with a 1-digit hour, `h:mm:ss` (7 chars) fits TIME7 and its seconds render, where
/// a zero-padded `01:01:01` (8) would overflow and drop them. Capped at 2 digits so a
/// 2-/3-digit hour keeps the historic width-5 (mm) / width-8 (ss) thresholds exactly.
fn decimalDigits(n: u64) usize {
    var digits: usize = 1;
    var value = n;
    while (value >= 10) : (value /= 10) digits += 1;
    return digits;
}

/// TIMEw.d and TODw.d — the field ladder (SAS 9.4 M9, GAP-meansleft). The
/// longest of `h:mm:ss[.f]`, `h:mm`, `h` that fits w is written; when not even
/// the hours fit, the field is asterisk-filled (`525937` under TIME6., `*****`
/// under TIME5., `525937:00` under TIME9.). The fraction takes what room is
/// left after `h:mm:ss.` (d shrinks: `3:25:45.68` under TIME10.3) and the
/// seconds round at the digits shown; the shorter forms truncate. TOD writes
/// the time of day (value mod 86400) and zero-pads a one-digit hour only when
/// the padded form still fits (`03:25:46` under TOD8., `3:25:46` under TOD7.,
/// `3:25:45.68` under TOD10.2). Default w 8.
fn renderTimeLadder(arena: std.mem.Allocator, x_in: f64, w0: usize, d: usize, tod: bool) Error![]const u8 {
    const w = if (w0 == 0) 8 else w0;
    if (std.math.isNan(x_in)) return justRight(arena, missStr(x_in), w);
    const limit: f64 = if (tod) 3.0e12 else 1.0e11; // guard @intFromFloat; TOD takes datetimes
    if (!(x_in > -limit and x_in < limit))
        return justRight(arena, try std.fmt.allocPrint(arena, "{d}", .{x_in}), w);
    const x = if (tod) @mod(x_in, 86400.0) else x_in;
    const sign = if (x < 0) "-" else "";
    const ax = @abs(x);
    const full_len = sign.len + decimalDigits(@intFromFloat(@floor(ax) / 3600.0)) + 6;
    const dd: usize = if (d > 0 and w > full_len + 1) @min(@min(d, 6), w - full_len - 1) else 0;
    const p: u64 = @intFromFloat(pow10f(@intCast(dd)));
    const units: u64 = @intFromFloat(@round(ax * @as(f64, @floatFromInt(p))));
    var total = units / p;
    if (tod) total %= 86400; // 86399.6 rounds to the next midnight
    const h = total / 3600;
    const m = (total % 3600) / 60;
    const s = total % 60;
    const pad = if (tod and h < 10) "0" else "";
    const forms = [_][]const u8{
        if (dd > 0)
            try std.fmt.allocPrint(arena, "{s}{d}:{d:0>2}:{d:0>2}.{d:0>[5]}", .{ sign, h, m, s, units % p, dd })
        else
            try std.fmt.allocPrint(arena, "{s}{d}:{d:0>2}:{d:0>2}", .{ sign, h, m, s }),
        try std.fmt.allocPrint(arena, "{s}{d}:{d:0>2}", .{ sign, h, m }),
        try std.fmt.allocPrint(arena, "{s}{d}", .{ sign, h }),
    };
    for (forms) |f| {
        if (f.len > w) continue;
        if (pad.len > 0 and f.len < w) return justRight(arena, try std.fmt.allocPrint(arena, "0{s}", .{f}), w);
        return justRight(arena, f, w);
    }
    return stars(arena, w);
}

/// HHMMw.d (hours:minutes, the minutes with d decimals) and MMSSw.d
/// (minutes:seconds, the seconds with d decimals) — the shared field ladder
/// (SAS 9.4 M9, GAP-meansleft). The full form is built at d decimals; too wide
/// for w, it is cut at w while `hh:mm` stays whole (`1000:00.` under HHMM8.2,
/// `205:45.6` under MMSS8.2 — truncated, not rounded); narrower still, the
/// leading unit alone (`100` under HHMM5. for 99:59:59, which rounds to
/// 100:00); when that does not fit either, `**` right-justified in w. `unit`
/// is the seconds per sub-unit (60 for HHMM: minutes; 1 for MMSS: seconds).
fn renderUnitPair(arena: std.mem.Allocator, x: f64, w0: usize, d_in: usize, unit: f64, default_w: usize) Error![]const u8 {
    const w = if (w0 == 0) default_w else w0;
    if (std.math.isNan(x)) return justRight(arena, missStr(x), w);
    if (!(x > -1.0e11 and x < 1.0e11))
        return justRight(arena, try std.fmt.allocPrint(arena, "{d}", .{x}), w);
    const d: usize = @min(d_in, 6);
    const sign = if (x < 0) "-" else "";
    const p: u64 = @intFromFloat(pow10f(@intCast(d)));
    const units: u64 = @intFromFloat(@round(@abs(x) / unit * @as(f64, @floatFromInt(p))));
    const sub = units / p; // whole sub-units (minutes for HHMM, seconds for MMSS)
    const lead = sub / 60;
    const pair = try std.fmt.allocPrint(arena, "{s}{d}:{d:0>2}", .{ sign, lead, sub % 60 });
    const full = if (d > 0) try std.fmt.allocPrint(arena, "{s}.{d:0>[2]}", .{ pair, units % p, d }) else pair;
    if (full.len <= w) return justRight(arena, full, w);
    if (pair.len <= w) return full[0..w];
    const lead_s = try std.fmt.allocPrint(arena, "{s}{d}", .{ sign, lead });
    if (lead_s.len <= w) return justRight(arena, lead_s, w);
    return justRight(arena, "**", w);
}

fn renderTime(arena: std.mem.Allocator, x: f64, w: usize, d: usize, zero_pad_hour: bool, fit_fraction: bool) Error![]const u8 {
    if (std.math.isNan(x)) return justRight(arena, missStr(x), w);
    if (!(x > -1.0e11 and x < 1.0e11)) // guard @intFromFloat; covers every real time
        return justRight(arena, try std.fmt.allocPrint(arena, "{d}", .{x}), w);
    const ax = @abs(x);
    var total: i64 = @intFromFloat(@floor(ax));
    // ponytail: fraction capped at 6 digits (µs) — keeps pow10 in exact-f64 range.
    const hour_digits = if (zero_pad_hour) @max(2, decimalDigits(@as(u64, @intCast(@divFloor(total, 3600))))) else decimalDigits(@as(u64, @intCast(@divFloor(total, 3600))));
    const base_len = @as(usize, @intFromBool(x < 0)) + hour_digits + 6;
    const dd: usize = if (fit_fraction) @min(@min(d, 6), w -| (base_len + 1)) else @min(d, 6);
    const p10 = pow10f(@intCast(dd));
    var frac: i64 = if (fit_fraction and dd == 0) 0 else @intFromFloat(@round((ax - @floor(ax)) * p10));
    if (@as(f64, @floatFromInt(frac)) >= p10) { // rounding carried into the seconds
        total += 1;
        frac = 0;
    }
    var body: std.ArrayList(u8) = .empty;
    if (x < 0) try body.append(arena, '-');
    const hstart = body.items.len;
    if (zero_pad_hour) // ISO hh (≥2 digits, zero-padded), same path the old code used for all
        try appendPadded(arena, &body, @intCast(@divFloor(total, 3600)), 2)
    else // SAS h (no zero-pad; a single-digit hour is blank-padded by justRight)
        try body.appendSlice(arena, try std.fmt.allocPrint(arena, "{d}", .{@divFloor(total, 3600)}));
    const hlen = body.items.len - hstart; // hour digit count (sign excluded), capped at 2 below
    if (w == 0 or w >= @min(hlen + 3, 5)) {
        try body.append(arena, ':');
        try appendPadded(arena, &body, @intCast(@divFloor(@mod(total, 3600), 60)), 2); // mm
    }
    if (w == 0 or w >= @min(hlen + 6, 8)) {
        try body.append(arena, ':');
        try appendPadded(arena, &body, @intCast(@mod(total, 60)), 2); // ss
        if (dd > 0 and (w == 0 or body.items.len + 1 + dd <= w)) {
            try body.append(arena, '.');
            try appendPadded(arena, &body, @intCast(frac), dd);
        }
    }
    return justRight(arena, body.items, w);
}

const day_names = [_][]const u8{ "Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday" };

/// datepart(): a SAS datetime (seconds since 1960) → its SAS day number. NaN passes
/// through (the date renderers print "." for a missing value).
fn datePartOf(x: f64) f64 {
    return @floor(x / 86400.0);
}

/// Civil y/m/d for a SAS date, or null when out of the displayable range.
fn ymdFromSasDay(x: f64) ?Ymd {
    const xr = @round(x);
    if (!(xr >= sas_day_min and xr <= sas_day_max)) return null;
    return civilFromDays(@as(i64, @intFromFloat(xr)) - unix_epoch_sas_day);
}

/// MONYYw. — `MONYYYY` (`DEC2024`) at w≥7, else `MONYY` (`DEC24`).
fn renderMonyy(arena: std.mem.Allocator, x: f64, w: usize) Error![]const u8 {
    if (std.math.isNan(x)) return justRight(arena, missStr(x), w);
    const ymd = ymdFromSasDay(x) orelse return justRight(arena, try std.fmt.allocPrint(arena, "{d}", .{x}), w);
    var body: std.ArrayList(u8) = .empty;
    try body.appendSlice(arena, months[ymd.m - 1]);
    const four = w == 0 or w >= 7;
    try appendYear(arena, &body, ymd.y, if (four) 4 else 2);
    return justRight(arena, body.items, w);
}

/// MONNAMEw. — truncate a long month name to w, then right-justify it.
fn renderMonName(arena: std.mem.Allocator, x: f64, w: usize) Error![]const u8 {
    if (std.math.isNan(x)) return justRight(arena, missStr(x), w);
    const ymd = ymdFromSasDay(x) orelse return justRight(arena, try std.fmt.allocPrint(arena, "{d}", .{x}), w);
    const name = full_months[ymd.m - 1];
    return justRight(arena, name[0..@min(name.len, w)], w);
}

/// DOWNAMEw. — the weekday name (SAS day 0 = 1960-01-01 = Friday), same field rule.
fn renderDowName(arena: std.mem.Allocator, x: f64, w: usize) Error![]const u8 {
    if (std.math.isNan(x)) return justRight(arena, missStr(x), w);
    const xr = @round(x);
    if (!(xr >= sas_day_min and xr <= sas_day_max))
        return justRight(arena, try std.fmt.allocPrint(arena, "{d}", .{x}), w);
    const dow: usize = @intCast(@mod(@as(i64, @intFromFloat(xr)) + 5, 7)); // +5: SAS day 0 is Friday
    const name = day_names[dow];
    return justRight(arena, name[0..@min(name.len, w)], w);
}

/// YEARw. — the year, w digits (4-digit at w≥4, else 2-digit), right-justified.
fn renderYear(arena: std.mem.Allocator, x: f64, w: usize) Error![]const u8 {
    if (std.math.isNan(x)) return justRight(arena, missStr(x), w);
    const ymd = ymdFromSasDay(x) orelse return justRight(arena, try std.fmt.allocPrint(arena, "{d}", .{x}), w);
    var body: std.ArrayList(u8) = .empty;
    try appendYear(arena, &body, ymd.y, yearDigits(ymd.y, w == 0 or w >= 4, w >= 5));
    return justRight(arena, body.items, w);
}

/// DATETIMEw.d — a SAS datetime (seconds since 1960-01-01) as
/// `ddMMMyy(yy):hh:mm:ss<.ff>` (4-digit year at w=9 and w≥19, SAS 9.4 M9). Width ladder
/// (BUG-fmttimewidth): against the 2-digit-year form, :hh from w≥10, :mm from
/// w≥13 (`datetime13.` → `17MAR13:14:45`), :ss from w≥16; a 4-digit year eats 2
/// columns first. d appends fractional seconds when they fit. w=0 = full form.
fn renderDatetime(arena: std.mem.Allocator, x: f64, w: usize, d: usize) Error![]const u8 {
    if (std.math.isNan(x)) return justRight(arena, missStr(x), w);
    if (!(x > -3.0e12 and x < 3.0e12))
        return justRight(arena, try std.fmt.allocPrint(arena, "{d}", .{x}), w);
    const fx = @floor(x);
    var total: i64 = @intFromFloat(fx);
    const dd: usize = @min(d, 6); // ponytail: µs cap, same as renderTime
    const p10 = pow10f(@intCast(dd));
    var frac: i64 = @intFromFloat(@round((x - fx) * p10));
    if (@as(f64, @floatFromInt(frac)) >= p10) { // rounding carried into the seconds
        total += 1;
        frac = 0;
    }
    const day = @divFloor(total, 86400);
    const secs = total - day * 86400; // 0..86399
    const ymd = civilFromDays(day - unix_epoch_sas_day);
    var body: std.ArrayList(u8) = .empty;
    try appendPadded(arena, &body, ymd.d, 2);
    try body.appendSlice(arena, months[ymd.m - 1]);
    const four = w == 0 or w == 9 or w >= 19; // DATETIME18. still has a two-digit year, DATETIME9. does not
    try appendYear(arena, &body, ymd.y, if (four) 4 else 2);
    const ww = if (four and w > 0) w - 2 else w; // 4-digit year eats 2 columns
    if (w == 0 or ww >= 10) {
        try body.append(arena, ':');
        try appendPadded(arena, &body, @intCast(@divFloor(secs, 3600)), 2);
    }
    if (w == 0 or ww >= 13) {
        try body.append(arena, ':');
        try appendPadded(arena, &body, @intCast(@divFloor(@mod(secs, 3600), 60)), 2);
    }
    if (w == 0 or ww >= 16) {
        try body.append(arena, ':');
        try appendPadded(arena, &body, @intCast(@mod(secs, 60)), 2);
        if (dd > 0 and (w == 0 or body.items.len + 1 + dd <= w)) {
            try body.append(arena, '.');
            try appendPadded(arena, &body, @intCast(frac), dd);
        }
    }
    return justRight(arena, body.items, w);
}

/// E8601DTw.d — a SAS datetime (seconds since 1960-01-01) as ISO 8601 extended
/// `yyyy-mm-ddThh:mm:ss`. Width rules (GH#2 ISS-e8601dt-width; Formats and
/// Informats Reference pp.200-201): w Default 19, Range 16-26 (checked loud at
/// the dispatch site). The full form is 19 columns; at w=16 "SAS assumes that
/// the value for seconds is 0 and omits them from the output" (p.200 note).
/// Padding: EVERY padded width right-justifies (LEADING blanks) — GH#11
/// ISS-e8601rightalign, runtime-verified on real SAS 9.4: `put(x, e8601dt26.)`
/// stores 7 blanks BEFORE the text, provable two ways in one log line —
/// `length()` pins 26 only with leading padding (trailing collapses to 19) and
/// `$quote30.` shows the blanks INSIDE the opening quote. The entry's
/// `Alignment: Left` header field says otherwise and is NOT oracle: catalog
/// metadata fields are claims to verify, the Details prose and a runtime diff
/// are the oracles (decisions.md D-025 — the GH#2 fix trusted the field and
/// regressed). ponytail/needs-oracle: the doc pins only the w=16 rung, but a
/// `:ss` (3 columns) can't partially render (the renderDatetime ladder's rule),
/// so 17 writes the seconds-less body right-justified; 18 does too for a
/// 2-digit hour, and for a 1-digit hour writes `h:mm:ss` (SAS 9.4 runs).
/// Without `.d` the value is rounded to the nearest second first.
/// `.d` fractional seconds (Range 0-6, checked at dispatch) use as many
/// digits as fit after the decimal point, matching the runtime width probes.
fn renderE8601Dt(arena: std.mem.Allocator, x: f64, w: usize, d: usize) Error![]const u8 {
    const width = if (w == 0) 19 else w;
    if (std.math.isNan(x)) return justRight(arena, missStr(x), width);
    if (!(x > -3.0e12 and x < 3.0e12))
        return justRight(arena, try std.fmt.allocPrint(arena, "{d}", .{x}), width);
    const fx = @floor(x);
    var total: i64 = @intFromFloat(fx);
    const dd: usize = @min(@min(d, 6), width -| 20);
    const p10 = pow10f(@intCast(dd));
    var frac: i64 = if (dd > 0) @intFromFloat(@round((x - fx) * p10)) else 0;
    if (dd > 0 and @as(f64, @floatFromInt(frac)) >= p10) {
        total += 1;
        frac = 0;
    }
    if (dd == 0) total = @intFromFloat(@round(x)); // no decimals: the nearest second
    const day = @divFloor(total, 86400);
    const secs = total - day * 86400; // 0..86399
    const ymd = civilFromDays(day - unix_epoch_sas_day);
    const hh: u32 = @intCast(@divFloor(secs, 3600));
    // w18 shows the seconds only by dropping the leading zero of a
    // single-digit hour (`2021-01-03T0:01:00`); a 2-digit hour keeps hh:mm.
    // The hour is judged before rounding: 23:59:59.6 stays on the hh:mm rung
    // and prints `T00:00` of the next day.
    const unrounded_hour = @divFloor(@as(i64, @intFromFloat(fx)) - @divFloor(@as(i64, @intFromFloat(fx)), 86400) * 86400, 3600);
    const short_hour = width == 18 and unrounded_hour < 10;
    var body: std.ArrayList(u8) = .empty;
    try appendPadded(arena, &body, @intCast(ymd.y), 4);
    try body.append(arena, '-');
    try appendPadded(arena, &body, ymd.m, 2);
    try body.append(arena, '-');
    try appendPadded(arena, &body, ymd.d, 2);
    try body.append(arena, 'T');
    try appendPadded(arena, &body, hh, if (short_hour) 1 else 2);
    try body.append(arena, ':');
    try appendPadded(arena, &body, @intCast(@divFloor(@mod(secs, 3600), 60)), 2);
    if (width >= 19 or short_hour) { // seconds only when the whole `:ss` fits
        try body.append(arena, ':');
        try appendPadded(arena, &body, @intCast(@mod(secs, 60)), 2);
        if (dd > 0) {
            try body.append(arena, '.');
            try appendPadded(arena, &body, @intCast(frac), dd);
        }
    }
    // right-justify in every padded width — GH#11 ISS-e8601rightalign (real-SAS
    // verified; the catalog `Alignment: Left` header field is not oracle, D-025)
    return justRight(arena, body.items, width);
}

/// E8601DZw.d — a SAS datetime as ISO 8601 extended with the zero-meridian
/// offset appended (Formats Reference p.204: Default 26, Range 20-35 — checked
/// loud at the dispatch site; catalog Alignment: Left is verified-wrong for
/// PUT padding direction, D-025). The entry's two notations are a
/// width LADDER: `yyyy-mm-ddThh:mm:ss+00:00` (25 columns) "when w is large
/// enough to support this time zone notation", else `yyyy-mm-ddThh:mm:ssZ`
/// (20 columns; "the shorter form +00 is not supported", p.204). The
/// interpreter models one zero-meridian timeline, so the appended offset is
/// always +00:00 (p.204: "The E8601DZ format always writes the datetime value
/// by using the zero meridian offset value of +00:00"). Runtime oracle pins
/// right-justification for both rungs: e8601dz26. has one leading blank before
/// the 25-column `+00:00` body, and e8601dz22. has two before the 20-column `Z`
/// body. With `.d`, the wide rung includes `.fff` before `+00:00`; if that
/// cannot fit, the `Z` rung keeps as many fractional digits as fit.
fn renderE8601Dz(arena: std.mem.Allocator, x: f64, w: usize, d: usize) Error![]const u8 {
    const width = if (w == 0) 26 else w;
    if (std.math.isNan(x)) return justRight(arena, missStr(x), width);
    if (!(x > -3.0e12 and x < 3.0e12))
        return justRight(arena, try std.fmt.allocPrint(arena, "{d}", .{x}), width);
    const fx = @floor(x);
    const dd_full: usize = @min(d, 6);
    const plus_body_len = 19 + (if (dd_full > 0) @as(usize, 1) + dd_full else 0) + 6;
    const use_plus = width >= plus_body_len;
    const frac_digits = if (use_plus) dd_full else @min(dd_full, width -| 21);
    var total: i64 = @intFromFloat(fx);
    var frac: i64 = 0;
    if (frac_digits > 0) {
        const p10 = pow10f(@intCast(frac_digits));
        frac = @intFromFloat(@round((x - fx) * p10));
        if (@as(f64, @floatFromInt(frac)) >= p10) {
            total += 1;
            frac = 0;
        }
    }
    const day = @divFloor(total, 86400);
    const secs = total - day * 86400; // 0..86399
    const ymd = civilFromDays(day - unix_epoch_sas_day);
    var body: std.ArrayList(u8) = .empty;
    try appendPadded(arena, &body, @intCast(ymd.y), 4);
    try body.append(arena, '-');
    try appendPadded(arena, &body, ymd.m, 2);
    try body.append(arena, '-');
    try appendPadded(arena, &body, ymd.d, 2);
    try body.append(arena, 'T');
    try appendPadded(arena, &body, @intCast(@divFloor(secs, 3600)), 2);
    try body.append(arena, ':');
    try appendPadded(arena, &body, @intCast(@divFloor(@mod(secs, 3600), 60)), 2);
    try body.append(arena, ':');
    try appendPadded(arena, &body, @intCast(@mod(secs, 60)), 2);
    if (frac_digits > 0) {
        try body.append(arena, '.');
        try appendPadded(arena, &body, @intCast(frac), frac_digits);
    }
    if (use_plus) try body.appendSlice(arena, "+00:00") else try body.append(arena, 'Z');
    return justRight(arena, body.items, width);
}

/// B8601DZw.d — BASIC ISO zero-meridian datetime. The wide rung appends packed
/// `+0000`; when fractional seconds leave too little room, SAS falls back to a
/// trailing `Z` and rounds the fraction to the digits that fit.
fn renderB8601Dz(arena: std.mem.Allocator, x: f64, w: usize, d: usize) Error![]const u8 {
    const width = if (w == 0) 26 else w;
    if (std.math.isNan(x)) return justRight(arena, missStr(x), width);
    if (!(x > -3.0e12 and x < 3.0e12))
        return justRight(arena, try std.fmt.allocPrint(arena, "{d}", .{x}), width);
    const fx = @floor(x);
    const dd_full: usize = @min(d, 6);
    const base_len = "yyyymmddThhmmss".len;
    const plus_body_len = base_len + dd_full + 5; // +0000
    const frac_digits = if (width >= plus_body_len) dd_full else @min(dd_full, width -| (base_len + 1)); // Z
    var total: i64 = @intFromFloat(fx);
    var frac: i64 = 0;
    if (frac_digits > 0) {
        const p10 = pow10f(@intCast(frac_digits));
        frac = @intFromFloat(@round((x - fx) * p10));
        if (@as(f64, @floatFromInt(frac)) >= p10) {
            total += 1;
            frac = 0;
        }
    }
    const day = @divFloor(total, 86400);
    const secs = total - day * 86400; // 0..86399
    const ymd = civilFromDays(day - unix_epoch_sas_day);

    var body: std.ArrayList(u8) = .empty;
    try appendPadded(arena, &body, @intCast(ymd.y), 4);
    try appendPadded(arena, &body, ymd.m, 2);
    try appendPadded(arena, &body, ymd.d, 2);
    try body.append(arena, 'T');
    try appendPadded(arena, &body, @intCast(@divFloor(secs, 3600)), 2);
    try appendPadded(arena, &body, @intCast(@divFloor(@mod(secs, 3600), 60)), 2);
    try appendPadded(arena, &body, @intCast(@mod(secs, 60)), 2);
    if (frac_digits > 0) try appendPadded(arena, &body, @intCast(frac), frac_digits);
    if (width >= body.items.len + 5) try body.appendSlice(arena, "+0000") else try body.append(arena, 'Z');
    return justRight(arena, body.items, width);
}

/// B8601DTw.d — a SAS datetime as ISO 8601 BASIC `yyyymmddThhmmss<ffffff>` (no
/// separators, GAP-fmtwritebatch). Default w 19 (Formats Reference p.152;
/// runtime oracle: `put(x,b8601dt.)` stores four leading blanks before the
/// 15-column body). Fractional seconds are packed digits, not `.fff`.
fn renderB8601Dt(arena: std.mem.Allocator, x: f64, w: usize, d: usize) Error![]const u8 {
    const width = if (w == 0) 19 else w;
    if (std.math.isNan(x)) return justRight(arena, missStr(x), width);
    if (!(x > -3.0e12 and x < 3.0e12))
        return justRight(arena, try std.fmt.allocPrint(arena, "{d}", .{x}), width);
    const fx = @floor(x);
    var total: i64 = @intFromFloat(fx);
    const dd: usize = @min(@min(d, 6), width -| 15);
    const p10 = pow10f(@intCast(dd));
    var frac: i64 = if (dd > 0) @intFromFloat(@round((x - fx) * p10)) else 0;
    if (dd > 0 and @as(f64, @floatFromInt(frac)) >= p10) {
        total += 1;
        frac = 0;
    }
    if (dd == 0) total = @intFromFloat(@round(x)); // no decimals: the nearest second
    const day = @divFloor(total, 86400);
    const secs = total - day * 86400; // 0..86399
    const ymd = civilFromDays(day - unix_epoch_sas_day);
    var body: std.ArrayList(u8) = .empty;
    try appendPadded(arena, &body, @intCast(ymd.y), 4);
    try appendPadded(arena, &body, ymd.m, 2);
    try appendPadded(arena, &body, ymd.d, 2);
    try body.append(arena, 'T');
    try appendPadded(arena, &body, @intCast(@divFloor(secs, 3600)), 2);
    try appendPadded(arena, &body, @intCast(@divFloor(@mod(secs, 3600), 60)), 2);
    try appendPadded(arena, &body, @intCast(@mod(secs, 60)), 2);
    if (dd > 0) try appendPadded(arena, &body, @intCast(frac), dd);
    return justRight(arena, body.items, width);
}

/// B8601TMw.d — a SAS time as ISO 8601 BASIC `hhmmss<ffffff>`
/// (GAP-fmtwritebatch). Default w 8. Hours are not capped at 24 (same as
/// TIMEw.). Fractional seconds are packed digits, not `.fff`.
fn renderB8601Tm(arena: std.mem.Allocator, x: f64, w: usize, d: usize) Error![]const u8 {
    const width = if (w == 0) 8 else w;
    if (std.math.isNan(x)) return justRight(arena, missStr(x), width);
    if (!(x > -1.0e11 and x < 1.0e11))
        return justRight(arena, try std.fmt.allocPrint(arena, "{d}", .{x}), width);
    const ax = @abs(x);
    const fx = @floor(ax);
    var total: i64 = @intFromFloat(fx);
    const base_len = @as(usize, @intFromBool(x < 0)) + @max(2, decimalDigits(@as(u64, @intCast(@divFloor(total, 3600))))) + 4;
    const dd: usize = @min(@min(d, 6), width -| base_len);
    const p10 = pow10f(@intCast(dd));
    var frac: i64 = if (dd > 0) @intFromFloat(@round((ax - fx) * p10)) else 0;
    if (dd > 0 and @as(f64, @floatFromInt(frac)) >= p10) {
        total += 1;
        frac = 0;
    }
    var body: std.ArrayList(u8) = .empty;
    if (x < 0) try body.append(arena, '-');
    try appendPadded(arena, &body, @intCast(@divFloor(total, 3600)), 2);
    try appendPadded(arena, &body, @intCast(@divFloor(@mod(total, 3600), 60)), 2);
    try appendPadded(arena, &body, @intCast(@mod(total, 60)), 2);
    if (dd > 0) try appendPadded(arena, &body, @intCast(frac), dd);
    return justRight(arena, body.items, width);
}

/// YYMONw. — `yyyyMON` (19434 → `2013MAR`, Language Reference: Concepts p.148) at w≥7 (default 7),
/// `yyMON` below.
fn renderYymon(arena: std.mem.Allocator, x: f64, w: usize) Error![]const u8 {
    if (std.math.isNan(x)) return justRight(arena, missStr(x), w);
    const ymd = ymdFromSasDay(x) orelse return justRight(arena, try std.fmt.allocPrint(arena, "{d}", .{x}), w);
    var body: std.ArrayList(u8) = .empty;
    try appendYear(arena, &body, ymd.y, yearDigits(ymd.y, w == 0 or w >= 7, w >= 8));
    try body.appendSlice(arena, months[ymd.m - 1]);
    return justRight(arena, body.items, w);
}

/// JULDAYw. — the day-of-year as a number (19434 → 76, Language Reference: Concepts p.146).
fn renderJulday(arena: std.mem.Allocator, x: f64, w: usize) Error![]const u8 {
    if (std.math.isNan(x)) return justRight(arena, missStr(x), w);
    const xr = @round(x);
    if (!(xr >= sas_day_min and xr <= sas_day_max))
        return justRight(arena, try std.fmt.allocPrint(arena, "{d}", .{x}), w);
    const ymd = civilFromDays(@as(i64, @intFromFloat(xr)) - unix_epoch_sas_day);
    const doy = @as(i64, @intFromFloat(xr)) - (daysFromCivil(ymd.y, 1, 1) + sas_epoch_days) + 1;
    return justRight(arena, try std.fmt.allocPrint(arena, "{d}", .{doy}), w);
}

// ── NENGOw. (GAP-fmtwrite-unimpl) ──────────────────────────────────────────

const NengoEra = struct { start: i64, base: i64, letter: u8 };
/// Japanese imperial era boundaries as SAS dates (historical fact; the five
/// eras are named in the NENGOw. entry, p.257).
const nengo_eras = [_]NengoEra{
    .{ .start = daysFromCivil(1868, 9, 8) + sas_epoch_days, .base = 1868, .letter = 'M' }, // Meiji
    .{ .start = daysFromCivil(1912, 7, 30) + sas_epoch_days, .base = 1912, .letter = 'T' }, // Taisho
    .{ .start = daysFromCivil(1926, 12, 25) + sas_epoch_days, .base = 1926, .letter = 'S' }, // Showa
    .{ .start = daysFromCivil(1989, 1, 8) + sas_epoch_days, .base = 1989, .letter = 'H' }, // Heisei
    .{ .start = daysFromCivil(2019, 5, 1) + sas_epoch_days, .base = 2019, .letter = 'R' }, // Reiwa
};

/// NENGOw. — a SAS date as a Japanese era date `e.yymmdd` (SAS 9.4 Formats and
/// Informats Reference p.257: Default w 10, Range 2–10, Alignment Left; "If the
/// width is too small, SAS omits the period"). `e` is the era name's first
/// letter, `yy` the year OF THE ERA. The entry's own example (15342 = 02JAN2002
/// = Heisei 14) pins the width ladder — w10 `H.14/01/02`, w9 `H14/01/02`, w8
/// `H.140102`, w6 `H14/01`, w3 `H14` — reproduced below as an ordered candidate
/// list, longest fitting wins; the unexemplified w7/w5/w4/w2 rungs interpolate
/// the same list (doc shows no output for them). A date before the Meiji era
/// (doc silent) fills the field with `*`, the SAS cannot-represent idiom —
/// never a fabricated era letter.
fn renderNengo(arena: std.mem.Allocator, x: f64, w_in: usize) Error![]const u8 {
    const w = if (w_in == 0) 10 else w_in;
    if (std.math.isNan(x)) return justLeft(arena, missStr(x), w);
    const xr = @round(x);
    if (!(xr >= sas_day_min and xr <= sas_day_max))
        return justLeft(arena, try std.fmt.allocPrint(arena, "{d}", .{x}), w);
    const day: i64 = @intFromFloat(xr);
    if (day < nengo_eras[0].start) return stars(arena, w); // pre-Meiji: doc silent
    var era = nengo_eras[0];
    for (nengo_eras[1..]) |e| {
        if (day >= e.start) era = e;
    }
    const ymd = civilFromDays(day - unix_epoch_sas_day);
    const yy: u64 = @intCast(ymd.y - era.base + 1);
    var ybuf: [24]u8 = undefined;
    const ys = if (yy > 99) "**" else std.fmt.bufPrint(&ybuf, "{d:0>2}", .{yy}) catch unreachable;
    var mbuf: [8]u8 = undefined;
    const ms = std.fmt.bufPrint(&mbuf, "{d:0>2}", .{ymd.m}) catch unreachable;
    var dbuf: [8]u8 = undefined;
    const ds = std.fmt.bufPrint(&dbuf, "{d:0>2}", .{ymd.d}) catch unreachable;
    if (w == 2) { // doc silent: era letter + the year's leading digit
        return try std.fmt.allocPrint(arena, "{c}{c}", .{ era.letter, ys[0] });
    }
    // Candidate forms in doc-ladder order; mm/dd separator 0 = packed, null =
    // component dropped. First candidate that fits `w` wins.
    const Form = struct { dot: bool, mm: ?u8, dd: ?u8 };
    const forms = [_]Form{
        .{ .dot = true, .mm = '/', .dd = '/' }, // e.yy/mm/dd — w10 (doc)
        .{ .dot = false, .mm = '/', .dd = '/' }, // eyy/mm/dd  — w9  (doc)
        .{ .dot = true, .mm = 0, .dd = 0 }, // e.yymmdd     — w8  (doc)
        .{ .dot = false, .mm = 0, .dd = 0 }, // eyymmdd      — w7  (interp.)
        .{ .dot = true, .mm = '/', .dd = null }, // e.yy/mm
        .{ .dot = false, .mm = '/', .dd = null }, // eyy/mm    — w6  (doc)
        .{ .dot = true, .mm = 0, .dd = null }, // e.yymm
        .{ .dot = false, .mm = 0, .dd = null }, // eyymm       — w5  (interp.)
        .{ .dot = true, .mm = null, .dd = null }, // e.yy      — w4  (interp.)
        .{ .dot = false, .mm = null, .dd = null }, // eyy       — w3  (doc)
    };
    for (forms) |f| {
        var body: std.ArrayList(u8) = .empty;
        try body.append(arena, era.letter);
        if (f.dot) try body.append(arena, '.');
        try body.appendSlice(arena, ys);
        if (f.mm) |sep| {
            if (sep != 0) try body.append(arena, sep);
            try body.appendSlice(arena, ms);
            if (f.dd) |sep2| {
                if (sep2 != 0) try body.append(arena, sep2);
                try body.appendSlice(arena, ds);
            }
        }
        if (body.items.len <= w) return justLeft(arena, body.items, w);
    }
    return stars(arena, w); // only w==1 reaches here (doc Range 2–10)
}

/// Seconds rounded to `d` decimals: the whole seconds and the fraction as a
/// `d`-digit integer (`frac_digits` of them significant).
/// ponytail: rounding stops at 6 decimals (µs); digits past the 6th are 0.
const RoundedSecs = struct { whole: i64, frac: u64, frac_digits: usize };

fn roundSecs(x: f64, d: usize) RoundedSecs {
    const dd = @min(d, 6);
    const fl = @floor(x);
    const p10 = pow10f(@intCast(dd));
    var whole: i64 = @intFromFloat(fl);
    var frac: u64 = @intFromFloat(@round((x - fl) * p10));
    if (@as(f64, @floatFromInt(frac)) >= p10) { // rounding carried into the seconds
        whole += 1;
        frac = 0;
    }
    return .{ .whole = whole, .frac = frac, .frac_digits = dd };
}

/// The first `k` of the `d` fraction digits of `r` (k <= d), truncated.
fn fracText(arena: std.mem.Allocator, r: RoundedSecs, d: usize, k: usize) Error![]const u8 {
    var buf: std.ArrayList(u8) = .empty;
    if (r.frac_digits > 0) try appendPadded(arena, &buf, @intCast(r.frac), r.frac_digits);
    while (buf.items.len < d) try buf.append(arena, '0');
    return buf.items[0..k];
}

/// DATEAMPMw.d — a SAS datetime as `ddMMMyy:hh:mm:ss AM/PM` (1679097600 →
/// `17MAR13:12:00:00 AM`, Language Reference: Concepts p.150). Default w 19.
/// The value is rounded to `d` decimals, then the width picks the rung (SAS
/// 9.4 runs; right-justified): w7-8 `ddMMMyy`, w9 `ddMMMyyyy`, w10-12
/// `ddMMMyy:HH` (24-hour), w13-15 `ddMMMyy:hh AM`, w16-18 `ddMMMyy:hh:mm AM`,
/// w19+ `ddMMMyy:hh:mm:ss AM`, with a 4-digit year from w 22+d. With `.d` the
/// seconds take a fraction cut to the room left: `.dd` in full, fewer digits
/// rounded to one digit more and cut (10.456 at DATEAMPM22.3 → `10.45`), a
/// bare `.` when only the dot fits; with no dot (and on the shorter rungs) the
/// seconds are rounded to the whole second. A carry from that second rounding
/// moves the hour on WITHOUT wrapping the day or AM/PM (23:59:59.6 at
/// DATEAMPM19.1 → `15JUN20:12:00:00 PM`, 12:59:59.96 at DATEAMPM16.2 →
/// `13:00 PM`) — SAS 9.4 writes exactly that.
fn renderDateAmpm(arena: std.mem.Allocator, x: f64, w: usize, d: usize) Error![]const u8 {
    const width = if (w == 0) 19 else w;
    if (std.math.isNan(x)) return justRight(arena, missStr(x), width);
    if (!(x > -3.0e12 and x < 3.0e12))
        return justRight(arena, try std.fmt.allocPrint(arena, "{d}", .{x}), width);
    if (width < 7) return stars(arena, width);
    const r = roundSecs(x, d);
    const day = @divFloor(r.whole, 86400);
    const secs = r.whole - day * 86400; // 0..86399
    const ymd = civilFromDays(day - unix_epoch_sas_day);
    const h = @divFloor(secs, 3600);
    const four = width == 9 or width >= 22 + d;
    // Fraction digits that fit after the dot; -1 = not even the dot.
    const room: isize = if (width >= 19) @as(isize, @intCast(width)) - @as(isize, if (four) 21 else 19) - 1 else -1;
    const digits: usize = if (d > 0 and room >= 1) @min(d, @as(usize, @intCast(room))) else 0;
    // Short of room, the fraction is rounded to one digit more than is written
    // and then cut (59.96 at DATEAMPM21.2 → `59.9`, at DATEAMPM20.2 → `60.`,
    // 10.456 at DATEAMPM21.3 → `10.4`); with no dot, to the whole second.
    const prec: usize = if (d > 0 and room < @as(isize, @intCast(d))) @intCast(room + 1) else d;
    // Rounded from the value itself (10.456 at DATEAMPM19.1 → `10`, not the
    // `.5` of 10.456 at one decimal), measured from the hour of the value at d.
    const rp = if (prec < d) roundSecs(x, prec) else r;
    const rest: i64 = @max(0, rp.whole - (day * 86400 + h * 3600));
    const fp = rp.frac;
    const fp_digits = rp.frac_digits;
    const carry = @divFloor(rest, 3600);
    var h12 = @mod(h, 12);
    if (h12 == 0) h12 = 12;
    var body: std.ArrayList(u8) = .empty;
    try appendPadded(arena, &body, ymd.d, 2);
    try body.appendSlice(arena, months[ymd.m - 1]);
    try appendYear(arena, &body, ymd.y, if (four) 4 else 2);
    if (width >= 10 and width <= 12) {
        try body.append(arena, ':');
        try appendPadded(arena, &body, @intCast(h + carry), 2);
    } else if (width >= 13) {
        try body.append(arena, ':');
        try appendPadded(arena, &body, @intCast(h12 + carry), 2);
        if (width >= 16) {
            try body.append(arena, ':');
            try appendPadded(arena, &body, @intCast(@divFloor(@mod(rest, 3600), 60)), 2);
        }
        if (width >= 19) {
            try body.append(arena, ':');
            try appendPadded(arena, &body, @intCast(@mod(rest, 60)), 2);
            if (d > 0 and room >= 0) {
                try body.append(arena, '.');
                try body.appendSlice(arena, try fracText(arena, .{ .whole = 0, .frac = fp, .frac_digits = fp_digits }, @max(prec, digits), digits));
            }
        }
        try body.append(arena, ' ');
        try body.appendSlice(arena, if (h >= 12) "PM" else "AM");
    }
    return justRight(arena, body.items, width);
}

const RomanNumeral = struct { v: u64, s: []const u8 };
const roman_numerals = [_]RomanNumeral{
    .{ .v = 1000, .s = "M" }, .{ .v = 900, .s = "CM" }, .{ .v = 500, .s = "D" }, .{ .v = 400, .s = "CD" },
    .{ .v = 100, .s = "C" },  .{ .v = 90, .s = "XC" },  .{ .v = 50, .s = "L" },  .{ .v = 40, .s = "XL" },
    .{ .v = 10, .s = "X" },   .{ .v = 9, .s = "IX" },   .{ .v = 5, .s = "V" },   .{ .v = 4, .s = "IV" }, .{ .v = 1, .s = "I" },
};

/// ROMANw. — an integer below 10000 in Roman numerals (M repeated past 3999).
/// Non-integers are truncated toward zero; zero is `0` and a negative value
/// is `-` plus the numeral of its magnitude. Default w 6. The result is
/// LEFT-justified in the field and one wider than w is asterisks (SAS 9.4:
/// `put 7 roman.` is `VII   `, `0` `0     `, `-5` `-V    `, `1999`
/// `******`, `-3.9` under ROMAN3. `***`).
fn renderRoman(arena: std.mem.Allocator, x: f64, w: usize) Error![]const u8 {
    const width = if (w == 0) 6 else w;
    if (std.math.isNan(x)) return renderChar(arena, missStr(x), width); // left, like the numerals
    // 10000 and above has no numeral: asterisks at every width (SAS 9.4 M9:
    // `put(9999,roman32.)` is MMMMMMMMMCMXCIX, `put(10000,roman32.)` and
    // `put(-10000,roman32.)` 32 asterisks).
    if (!(x > -10000 and x < 10000)) return stars(arena, width);
    const n: i64 = @intFromFloat(@trunc(x));
    var body: std.ArrayList(u8) = .empty;
    if (n == 0) {
        try body.append(arena, '0');
    } else {
        if (n < 0) try body.append(arena, '-');
        var rem: u64 = @abs(n);
        for (roman_numerals) |nm| while (rem >= nm.v) {
            try body.appendSlice(arena, nm.s);
            rem -= nm.v;
        };
    }
    if (body.items.len > width) return stars(arena, width);
    return renderChar(arena, body.items, width);
}

const word_ones = [_][]const u8{ "zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen" };
const word_tens = [_][]const u8{ "", "", "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety" };
const WordGroup = struct { v: u64, name: []const u8 };
const word_groups = [_]WordGroup{
    .{ .v = 1_000_000_000_000, .name = "trillion" }, .{ .v = 1_000_000_000, .name = "billion" },
    .{ .v = 1_000_000, .name = "million" },          .{ .v = 1_000, .name = "thousand" },
};

/// Spell a positive integer (< 1e15) in English words into `body`: lowercase, no
/// "and", hyphenated 21–99 (sas-functions-ref p.680: 2105 → "two thousand one
/// hundred five").
fn spellWords(arena: std.mem.Allocator, body: *std.ArrayList(u8), n_in: u64) Error!void {
    var n = n_in;
    var sep: []const u8 = "";
    for (word_groups) |g| {
        const q = n / g.v;
        if (q > 0) {
            try body.appendSlice(arena, sep);
            sep = " ";
            try spellWords(arena, body, q);
            try body.append(arena, ' ');
            try body.appendSlice(arena, g.name);
            n -= q * g.v;
        }
    }
    if (n >= 100) {
        try body.appendSlice(arena, sep);
        sep = " ";
        try body.appendSlice(arena, word_ones[@intCast(n / 100)]);
        try body.appendSlice(arena, " hundred");
        n %= 100;
    }
    if (n >= 20) {
        try body.appendSlice(arena, sep);
        try body.appendSlice(arena, word_tens[@intCast(n / 10)]);
        if (n % 10 > 0) {
            try body.append(arena, '-');
            try body.appendSlice(arena, word_ones[@intCast(n % 10)]);
        }
    } else if (n > 0) {
        try body.appendSlice(arena, sep);
        try body.appendSlice(arena, word_ones[@intCast(n)]);
    }
}

/// WORDSw. — a number in English words, LEFT-justified into w. Negatives get
/// a leading "minus"; a fraction is written as truncated hundredths
/// ("one and ninety-nine hundredths" for 1.999); a value too long for w keeps
/// w-1 characters plus `*`. Missing is "missing"; an integer part of 1e9 or
/// more is "large_number", with the "minus" of a negative one (SAS 9.4 M9:
/// `put(999999999.99,words60.)` is spelled out, `put(1e9,words60.)` is
/// `large_number`, `put(-1e9,words60.)` `minus large_number`).
fn renderWords(arena: std.mem.Allocator, x: f64, w: usize) Error![]const u8 {
    return renderWordsOrF(arena, x, w, false);
}

/// WORDS (`fraction` false: "... and NN hundredths", omitted when zero) and
/// WORDF (`fraction` true: always "... and NN/100", `three and 00/100`) share
/// the integer spelling, the truncated hundredths and the `*` overflow cut.
fn renderWordsOrF(arena: std.mem.Allocator, x: f64, w: usize, fraction: bool) Error![]const u8 {
    var body: std.ArrayList(u8) = .empty;
    if (std.math.isNan(x)) {
        try body.appendSlice(arena, "missing");
    } else if (!std.math.isFinite(x) or @abs(x) >= 1.0e9) {
        if (x < 0) try body.appendSlice(arena, "minus ");
        try body.appendSlice(arena, "large_number");
    } else {
        if (x < 0) try body.appendSlice(arena, "minus ");
        const ax = @abs(x);
        const int_part: u64 = @intFromFloat(@trunc(ax));
        if (int_part == 0) try body.appendSlice(arena, "zero") else try spellWords(arena, &body, int_part);
        // hundredths are TRUNCATED (1.999 → 99); the small fuzz absorbs the
        // binary representation error (10.1 → 10, not 9)
        const cents: u64 = @intFromFloat(@floor((ax - @trunc(ax)) * 100 + 1e-7));
        if (fraction) {
            try body.appendSlice(arena, " and ");
            try appendPadded(arena, &body, @intCast(@min(cents, 99)), 2);
            try body.appendSlice(arena, "/100");
        } else if (cents > 0) {
            try body.appendSlice(arena, " and ");
            try spellWords(arena, &body, @min(cents, 99));
            try body.appendSlice(arena, " hundredths");
        }
    }
    if (w > 0 and body.items.len > w) {
        const cut = try arena.dupe(u8, body.items[0..w]);
        cut[w - 1] = '*';
        return cut;
    }
    return renderChar(arena, body.items, w);
}

/// NLDATMw. (en_US approximation, same house pattern as NLDATE→WORDDATE) —
/// `ddMONyyyy:hh:mm:ss` with a Title-case month (`04Jul2020:14:05:06`,
/// GAP-fmtwritebatch). Other locales are unimplemented; add when a program sets one.
fn renderNldatm(arena: std.mem.Allocator, x: f64, w: usize) Error![]const u8 {
    if (std.math.isNan(x)) return justRight(arena, missStr(x), w);
    if (!(x > -3.0e12 and x < 3.0e12))
        return justRight(arena, try std.fmt.allocPrint(arena, "{d}", .{x}), w);
    const total: i64 = @intFromFloat(@floor(x));
    const day = @divFloor(total, 86400);
    const secs = total - day * 86400; // 0..86399
    const ymd = civilFromDays(day - unix_epoch_sas_day);
    const mon = months[ymd.m - 1];
    const mbuf: [3]u8 = .{ mon[0], std.ascii.toLower(mon[1]), std.ascii.toLower(mon[2]) };
    var body: std.ArrayList(u8) = .empty;
    try appendPadded(arena, &body, ymd.d, 2);
    try body.appendSlice(arena, &mbuf);
    try appendPadded(arena, &body, @intCast(ymd.y), 4);
    try body.append(arena, ':');
    try appendPadded(arena, &body, @intCast(@divFloor(secs, 3600)), 2);
    try body.append(arena, ':');
    try appendPadded(arena, &body, @intCast(@divFloor(@mod(secs, 3600), 60)), 2);
    try body.append(arena, ':');
    try appendPadded(arena, &body, @intCast(@mod(secs, 60)), 2);
    return justRight(arena, body.items, w);
}

/// TIMEAMPMw.d — a SAS time as 12-hour `h:mm:ss AM/PM`, default w 11 (SAS 9.4 runs).
/// The value is rounded to `d` decimals and taken as a time of day (25:30 is
/// 1:30 AM, -1:00 is 11 PM); the hour and AM/PM come from that. With `.d` the
/// seconds keep as many fraction digits as fit (ROUNDED to them: 9:05:10.456
/// at TIMEAMPM12.3 → `9:05:10.5 AM`; never a bare dot); a rounding carry there
/// moves the 12-hour clock on WITHOUT wrapping it or AM/PM (12:59:59.96 at
/// TIMEAMPM13.2 → `13:00:00.0 PM`, 23:59:59.6 at TIMEAMPM12.1 → `12:00:00 PM`)
/// — SAS 9.4 writes exactly that. Narrower: `h:mm AM`, then `h AM` from w5,
/// then `AM`.
fn renderTimeAmpm(arena: std.mem.Allocator, x: f64, w0: usize, d: usize) Error![]const u8 {
    const w = if (w0 == 0) 11 else w0;
    if (std.math.isNan(x)) return justRight(arena, missStr(x), w);
    if (!(x > -1.0e11 and x < 1.0e11))
        return justRight(arena, try std.fmt.allocPrint(arena, "{d}", .{x}), w);
    const r = roundSecs(x, d);
    const total: i64 = @mod(r.whole, 86400);
    const h = @divFloor(total, 3600);
    var h12 = @mod(h, 12);
    if (h12 == 0) h12 = 12;
    const ampm: []const u8 = if (h >= 12) "PM" else "AM";
    const rest = total - h * 3600; // 0..3599
    // `h:mm:ss[.f…] AM` at k fraction digits (k <= d), rounded to them.
    var k = d;
    while (true) : (k -= 1) {
        var whole = rest;
        var frac: u64 = 0;
        if (k < r.frac_digits) { // round the d-digit fraction to k digits
            const div = std.math.pow(u64, 10, r.frac_digits - k);
            frac = (r.frac + div / 2) / div;
            if (frac >= std.math.pow(u64, 10, k)) {
                whole += 1;
                frac = 0;
            }
        } else frac = r.frac;
        const hour = h12 + @divFloor(whole, 3600);
        var body: std.ArrayList(u8) = .empty;
        try body.appendSlice(arena, try std.fmt.allocPrint(arena, "{d}:{d:0>2}:{d:0>2}", .{ hour, @as(u64, @intCast(@divFloor(@mod(whole, 3600), 60))), @as(u64, @intCast(@mod(whole, 60))) }));
        if (k > 0) {
            try body.append(arena, '.');
            const kd = @min(k, r.frac_digits);
            if (kd > 0) try appendPadded(arena, &body, @intCast(frac), kd);
            for (kd..k) |_| try body.append(arena, '0');
        }
        try body.append(arena, ' ');
        try body.appendSlice(arena, ampm);
        if (body.items.len <= w) return justRight(arena, body.items, w);
        if (k == 0) break;
    }
    // The longest of `h:mm AM` / `h AM` that fits w, else `AM`.
    const mm: u32 = @intCast(@divFloor(rest, 60));
    const hm = try std.fmt.allocPrint(arena, "{d}:{d:0>2} {s}", .{ h12, mm, ampm });
    if (hm.len <= w) return justRight(arena, hm, w);
    const ho = try std.fmt.allocPrint(arena, "{d} {s}", .{ h12, ampm });
    if (w >= 5 and ho.len <= w) return justRight(arena, ho, w);
    if (w >= 2) return justRight(arena, ampm, w);
    return stars(arena, w);
}

/// TODw.d — the time-of-day of a SAS datetime (its seconds-of-day) as `hh:mm:ss<.ff>`.
/// The hour is ZERO-padded to 2 digits, unlike TIME/TIMEAMPM/HHMM which blank-pad it
/// (NOTE-todhourpad). Language Reference: Concepts' format tables list the two side by side on the SAME
/// input — `TIME. 19434 -> 5:23:54` vs `TOD. 19434 -> 05:23:54` (printed p.147 "Time
/// formats" and again p.150 "Write SAS time values as time values"); the sibling rows
/// there (TIMEAMPM, HHMM, HOUR) all keep the bare single-digit hour, so TOD's leading
/// zero is deliberate. We blank-padded both.
/// `@mod` on the FLOAT keeps the sub-second part, so a `.d` renders its fractional
/// seconds and TOD rounds the way TIMEw.d does (`5445.5` → `01:30:46`).
fn renderTod(arena: std.mem.Allocator, x: f64, w: usize, d: usize) Error![]const u8 {
    return renderTimeLadder(arena, x, w, d, true);
}

/// HOURw.d — the hour count of a SAS time, |value|/3600 written as w.d (the
/// sign is dropped: -12345 is `3` under HOUR2.), ROUNDED: `put 45000 hour.`
/// (12h30m) → 13. SAS 9.4 Formats Reference (HOUR format Details): "SAS rounds
/// hours based on the value of minutes in the SAS time value." No hour-of-day
/// wrap; a count too wide for w takes the w.d overflow (BEST: `1E3` under
/// HOUR3., `**` under HOUR2. for 100 hours). Default w 2.
fn renderHour(arena: std.mem.Allocator, x: f64, w: usize, d: usize) Error![]const u8 {
    const width = if (w == 0) 2 else w;
    if (std.math.isNan(x)) return justRight(arena, missStr(x), width);
    if (!(x > -1.0e11 and x < 1.0e11))
        return justRight(arena, try std.fmt.allocPrint(arena, "{d}", .{x}), width);
    return renderNum(arena, @abs(x) / 3600.0, width, d, false, false, false);
}

/// MINUTEw. — the minute component (0–59) of a SAS time. Default w 2, blank-padded
/// (a component number, not zero-padded).
fn renderMinute(arena: std.mem.Allocator, x: f64, w: usize) Error![]const u8 {
    const width = if (w == 0) 2 else w;
    if (std.math.isNan(x)) return justRight(arena, missStr(x), width);
    if (!(x > -1.0e11 and x < 1.0e11))
        return justRight(arena, try std.fmt.allocPrint(arena, "{d}", .{x}), width);
    const total: i64 = @intFromFloat(@floor(@abs(x)));
    return justRight(arena, try std.fmt.allocPrint(arena, "{d}", .{@divFloor(@mod(total, 3600), 60)}), width);
}

/// SECONDw. — the second component (0–59) of a SAS time. Default w 2, blank-padded.
fn renderSecond(arena: std.mem.Allocator, x: f64, w: usize) Error![]const u8 {
    const width = if (w == 0) 2 else w;
    if (std.math.isNan(x)) return justRight(arena, missStr(x), width);
    if (!(x > -1.0e11 and x < 1.0e11))
        return justRight(arena, try std.fmt.allocPrint(arena, "{d}", .{x}), width);
    const total: i64 = @intFromFloat(@floor(@abs(x)));
    return justRight(arena, try std.fmt.allocPrint(arena, "{d}", .{@mod(total, 60)}), width);
}

/// BINARYw. — a numeric value's integer part in base-2, right-justified and
/// zero-padded to `w` bits (low `w` bits kept on overflow). Mirrors renderHexNum.
/// Non-finite → blanks. Negatives render as their two's-complement bit pattern
/// truncated to the field's `w` bits (SAS: -1 binary16. → sixteen 1s).
fn renderBinaryNum(arena: std.mem.Allocator, x: f64, w: usize) Error![]const u8 {
    if (std.math.isNan(x)) return justRight(arena, missStr(x), w); // BUG-missingrender: SAS 9.4 M9 `.`/`A`/`_` right-aligned
    if (!std.math.isFinite(x)) return renderChar(arena, "", w);
    // the integer part as saturated 64-bit two's complement (satIntBits),
    // cut to the field's w bits
    var v: u64 = satIntBits(x);
    if (w > 0 and w < 64) v &= (@as(u64, 1) << @intCast(w)) - 1;
    var tmp: [64]u8 = undefined;
    var n: usize = 0;
    if (v == 0) {
        tmp[0] = '0';
        n = 1;
    } else while (v > 0 and n < tmp.len) : (n += 1) {
        tmp[n] = '0' + @as(u8, @intCast(v & 1));
        v >>= 1;
    }
    const width = if (w > 0) w else n;
    const out = try arena.alloc(u8, width);
    @memset(out, '0');
    var k: usize = 0;
    while (k < n and k < width) : (k += 1) out[width - 1 - k] = tmp[k]; // right-justified
    return out;
}

/// Append `n` zero-padded to at least `width` digits.
fn appendPadded(arena: std.mem.Allocator, body: *std.ArrayList(u8), n: u32, width: usize) Error!void {
    var buf: [10]u8 = undefined;
    const s = std.fmt.bufPrint(&buf, "{d}", .{n}) catch unreachable;
    assert(s.len <= buf.len); // digits of a u32 (≤10) fit the [10]u8
    for (s.len..@max(s.len, width)) |_| try body.append(arena, '0'); // ponytail: content may exceed width (TIME ≥100h), never truncate
    try body.appendSlice(arena, s);
}

// ── helpers ──────────────────────────────────────────────────────────────

/// The one-character rendering of a missing value: `.`, `_` or the letter of
/// a special missing. Every numeric format writes it (SAS 9.4 run: `.E` under
/// DATE9. prints E), not a plain period.
fn missStr(x: f64) []const u8 {
    return all_bytes[missChar(x)..][0..1];
}

const all_bytes: [256]u8 = blk: {
    var tab: [256]u8 = undefined;
    for (&tab, 0..) |*b, i| b.* = i;
    break :blk tab;
};

/// The character a missing numeric is written as: OPTIONS MISSING= for the
/// ordinary missing value (blank included), the letter or `_` for a special one
/// (SAS 9.4: `missing=' '` blanks `put(., date9.)`; `.A` still writes A).
fn missChar(x: f64) u8 {
    const c = Value.missingChar(x);
    return if (c == '.') @import("io.zig").global_missing else c;
}

/// Right-justify `s` in width `w`, blank-padded on the left. Overflow (`s`
/// wider than `w`) returns `s` unchanged.
fn justRight(arena: std.mem.Allocator, s: []const u8, w: usize) Error![]const u8 {
    if (s.len >= w) return s;
    const out = try arena.alloc(u8, w);
    const pad = w - s.len;
    @memset(out[0..pad], ' ');
    @memcpy(out[pad..], s);
    return out;
}

/// Left-justify `s` in `w` (blank-pad right) — the NENGO/NL* entries say
/// "Alignment: Left" (GAP-fmtwrite-unimpl).
fn justLeft(arena: std.mem.Allocator, s: []const u8, w: usize) Error![]const u8 {
    if (w == 0 or s.len >= w) return s;
    const out = try arena.alloc(u8, w);
    @memcpy(out[0..s.len], s);
    @memset(out[s.len..], ' ');
    return out;
}

/// Like `justRight` but pads with `0`. A leading `-` stays leftmost, zeros go
/// after it: `-3.5` in width 8 → `-0003.50`.
fn justRightZero(arena: std.mem.Allocator, s: []const u8, w: usize) Error![]const u8 {
    if (s.len >= w) return s;
    const out = try arena.alloc(u8, w);
    const pad = w - s.len;
    if (s.len > 0 and s[0] == '-') {
        out[0] = '-';
        @memset(out[1 .. 1 + pad], '0');
        @memcpy(out[1 + pad ..], s[1..]);
    } else {
        @memset(out[0..pad], '0');
        @memcpy(out[pad..], s);
    }
    return out;
}

/// Append `digits` (an unsigned integer string) with `,` every three from the
/// right: "1234567" → "1,234,567".
fn appendGrouped(arena: std.mem.Allocator, body: *std.ArrayList(u8), digits: []const u8) Error!void {
    var lead = digits.len % 3;
    if (lead == 0) lead = 3;
    try body.appendSlice(arena, digits[0..lead]);
    var i = lead;
    while (i < digits.len) : (i += 3) {
        try body.append(arena, ',');
        try body.appendSlice(arena, digits[i .. i + 3]);
    }
}

fn valToNum(v: Value) f64 {
    return switch (v) {
        .num => |x| x,
        .str => |s| blk: {
            const tr = std.mem.trim(u8, s, " ");
            if (tr.len == 0) break :blk std.math.nan(f64);
            break :blk std.fmt.parseFloat(f64, tr) catch std.math.nan(f64);
        },
    };
}

fn valToStr(arena: std.mem.Allocator, v: Value) Error![]const u8 {
    return switch (v) {
        .str => |s| s,
        .num => |x| try bestNum(arena, x),
    };
}

/// SAS's default numeric format, BEST12. — a **12-column** field (not 12
/// significant digits). SAS shows the value with the most significant digits that
/// fit in w columns, choosing fixed or E-notation by whichever shows more (a tie
/// prefers fixed); trailing zeros are dropped. So `1/3` → `0.3333333333` (exactly
/// 12 chars), `0.1+0.2` → `0.3`, `123456789.12345` → `123456789.12`, and a value
/// too big/small for fixed → E-notation (`1e13` → `1E13`, `1e-11` → `1E-11`).
/// This is THE default num→string path; exec/eval/CSV renderers route here.
pub fn bestNum(arena: std.mem.Allocator, x: f64) Error![]const u8 {
    return bestNumW(arena, x, 12);
}

/// The BESTw. value: the most significant digits that fit in `w` columns (fixed or
/// E-notation), UNPADDED. Exposed so the `put(x, bestw.)` path reuses this instead
/// of printing the raw f64 (BESTFMT-explicit).
pub fn bestNumW(arena: std.mem.Allocator, x: f64, w_in: usize) Error![]const u8 {
    // SAS: a width of 0 means the format's DEFAULT width (BEST12.) — resolve it
    // BEFORE any width arithmetic, or `w - sign` underflows usize on a negative
    // value and aborts (BUG-bestnumwidth0). w ≥ 1 below, so `w - sign` ≥ 0.
    const w = if (w_in == 0) 12 else w_in;
    if (std.math.isNan(x)) return arena.dupe(u8, &[_]u8{missChar(x)}); // `.`/`A`-`Z`/`_`
    if (!std.math.isFinite(x)) return "."; // overflow ±inf
    if (x == 0) return "0";
    const sign: usize = if (x < 0) 1 else 0;
    const ax = @abs(x);
    // a whole number whose digits fit in the field → plain integer. Format the
    // f64 directly ({d} prints a whole double as a plain integer) — casting to
    // i64 first panicked for magnitudes ≥ 2^63 that still fit the field at wide
    // w (e.g. `put(1e20, best32.)`) (BUG-bestint-i64-overflow).
    // Past 2^53 `{d}` prints the SHORTEST round-trip digits (87916805672492940);
    // SAS prints the double's exact integer (87916805672492944) — STAT-BEST-001.
    if (x == @trunc(x) and ax < pow10f(@intCast(w - sign))) {
        if (ax < 0x1p126) return std.fmt.allocPrint(arena, "{d}", .{@as(i128, @intFromFloat(x))});
        return std.fmt.allocPrint(arena, "{d}", .{x});
    }

    const e = @as(i32, @intFromFloat(@floor(@log10(ax)))); // decimal exponent
    if (w - sign > 16) {
        if (try wideFixed(arena, ax, sign)) |s| return s;
        return wideE(arena, x, w, sign, e);
    }
    // BUG-bestnarrow / BUG-best8small: fitted to SAS 9.4 M9 BEST1.-BEST9. on
    // 14,292 (value, width) pairs, all reproduced.
    const aw = w - sign; // columns besides the sign
    if (ax >= 1) {
        // Fixed notation whenever the integer part fits; E notation otherwise
        // (1234567.8 is 1234568 at BEST7. and 1.23E6 at BEST6.).
        if (try fixedStr(arena, x, w, sign, e)) |fs| return fs;
        if (try bestE(arena, x, w, sign)) |es| return es;
        return stars(arena, w);
    }
    // Below 1 with fewer than five columns SAS never writes E notation: the
    // value is rounded into the field (0.012 is `.01` at BEST3.) or shown as 0.
    if (aw < 5) return bestTinyFixed(arena, ax, w, sign);
    // Otherwise fixed notation down to 1e-5 as long as the leading digit lies
    // within the w-sign-2 decimals. SAS judges that from the BINARY exponent:
    // with x = f*2^E, f in [0.5,1), the decimal exponent is taken as
    // floor(E*log10(2)). So BEST6. prints every value from 2**-14 (6.1035e-5)
    // up as fixed (6.27333e-5 is 0.0001, 9e-5 is 0.0001) and 6e-5 as 6E-5;
    // BEST5. prints 0.000994 as 0.001 and 0.00095 as 95E-5 (boundary 2**-10).
    const decimals: i32 = @intCast(aw - 2);
    const bin_e = std.math.frexp(ax).exponent;
    const k_est: i32 = @intFromFloat(@floor(@as(f64, @floatFromInt(bin_e)) * 0.30102999566398120));
    if (ax >= 1e-5 and k_est >= -decimals) {
        if (try fixedStr(arena, x, w, sign, e)) |fs| return fs;
    }
    if (try bestE(arena, x, w, sign)) |es| return es;
    return stars(arena, w); // 1e-100 at BEST5.
}

/// The first 15 significant digits of `ax` (> 0) as an integer in
/// [1e14, 1e15), with the decimal exponent of the leading digit. SAS rounds
/// its displayed digits from this 15-digit value, half up: 0.045 (stored just
/// below) is `.05` at BEST3.
fn digits15(ax: f64) struct { d: u64, e: i32 } {
    var buf: [40]u8 = undefined;
    const s = std.fmt.bufPrint(&buf, "{e:.14}", .{ax}) catch unreachable;
    const epos = std.mem.indexOfScalar(u8, s, 'e').?;
    var d: u64 = 0;
    for (s[0..epos]) |c| if (c != '.') {
        d = d * 10 + (c - '0');
    };
    return .{ .d = d, .e = std.fmt.parseInt(i32, s[epos + 1 ..], 10) catch unreachable };
}

/// `d` (15 digits) rounded half up to its first `n` digits (1 <= n <= 15).
/// The result has n digits, or n+1 (a power of ten) when the rounding carries.
fn roundDigits(d: u64, n: usize) u64 {
    if (n >= 15) return d;
    var div: u64 = 1;
    for (0..15 - n) |_| div *= 10;
    return (d + div / 2) / div;
}

/// BESTw. E notation (BUG-bestnarrow). With four or more columns left for
/// the mantissa SAS writes `d.ddE±x`; with fewer it writes an INTEGER
/// mantissa and lowers the exponent, which shows one more digit:
/// 1.2345678e-11 is 1.23E-11 at BEST8. but 123E-13 at BEST7. and 12E-12 at
/// BEST6. The digit count comes from the width of the normalised exponent
/// (BEST6. shows 1.2345678e10 as 123E8, not 1235E7), is cut back while the
/// lowered exponent does not fit (3.14e-9 is 31E-10 at BEST6.), and grows by
/// one only when that costs no column (1.2345678e12 is 1235E9 at BEST6.,
/// 1.2345678e11 is 123E9 at BEST5.). Trailing zeros of the mantissa go back
/// into the exponent (4.5e12 is 45E11). Null when not even one digit fits.
fn bestE(arena: std.mem.Allocator, x: f64, w: usize, sign: usize) Error!?[]const u8 {
    const aw = w - sign;
    const neg: []const u8 = if (sign == 1) "-" else "";
    const dg = digits15(@abs(x));
    var d15 = dg.d;
    var e = dg.e;
    var ebuf: [16]u8 = undefined;
    var pass: usize = 0;
    while (pass < 3) : (pass += 1) {
        const es = std.fmt.bufPrint(&ebuf, "E{d}", .{e}) catch unreachable;
        if (aw <= es.len) return null;
        const room = aw - es.len;
        if (room >= 4) return try eStr(arena, x, w, sign, e);
        var n: usize = room;
        while (n >= 1) : (n -= 1) {
            const xs = std.fmt.bufPrint(&ebuf, "E{d}", .{e - @as(i32, @intCast(n)) + 1}) catch unreachable;
            if (n + xs.len <= aw) break;
        }
        if (n == 0) return null;
        // one more digit when the exponent shrinks by a character for it
        {
            var b1: [16]u8 = undefined;
            var b2: [16]u8 = undefined;
            const cur = std.fmt.bufPrint(&b1, "E{d}", .{e - @as(i32, @intCast(n)) + 1}) catch unreachable;
            const nxt = std.fmt.bufPrint(&b2, "E{d}", .{e - @as(i32, @intCast(n))}) catch unreachable;
            if (n + cur.len == aw and nxt.len < cur.len) n += 1;
        }
        var m = roundDigits(d15, n);
        var limit: u64 = 1;
        for (0..n) |_| limit *= 10;
        if (m >= limit) { // 9.96 -> 10: redo the layout for the next decade
            d15 = 100000000000000;
            e += 1;
            continue;
        }
        var xexp = e - @as(i32, @intCast(n)) + 1;
        while (m % 10 == 0) {
            m /= 10;
            xexp += 1;
        }
        return try std.fmt.allocPrint(arena, "{s}{d}E{d}", .{ neg, m, xexp });
    }
    return null;
}

/// BESTw. for |x| < 1 in a field with fewer than five columns besides the
/// sign (BUG-bestnarrow). The value is rounded half up to the decimals that
/// fit — with a leading zero in four columns (`0.12`), without in fewer
/// (`.12`, `-.1`); a short result gets its zero back (`0.1`). A value that
/// rounds to zero is `0`; a negative one is `-0` where SAS's layout keeps
/// the sign (BEST2. and BEST5.) and `0` elsewhere.
fn bestTinyFixed(arena: std.mem.Allocator, ax: f64, w: usize, sign: usize) Error![]const u8 {
    const aw = w - sign;
    const d: usize = if (aw >= 4) aw - 2 else if (aw >= 1) aw - 1 else 0;
    const dg = digits15(ax);
    // q = round(ax * 10^d): keep the 15-digit value's digits down to 10^-d
    const keep: i32 = dg.e + @as(i32, @intCast(d)) + 1; // digits kept, may be <= 0
    const q: u64 = if (keep < 0) 0 else if (keep == 0) (if (dg.d >= 500000000000000) 1 else 0) else roundDigits(dg.d, @intCast(keep));
    if (q == 0) return if (sign == 1 and (aw == 1 or aw == 4)) "-0" else "0";
    if (aw == 0) return stars(arena, w); // BEST1. cannot show a negative value
    var scale: u64 = 1;
    for (0..d) |_| scale *= 10;
    const neg: []const u8 = if (sign == 1) "-" else "";
    const ip = q / scale;
    const fp = q % scale;
    if (fp == 0) return std.fmt.allocPrint(arena, "{s}{d}", .{ neg, ip });
    var fbuf: [8]u8 = undefined;
    var frac: []const u8 = std.fmt.bufPrint(&fbuf, "{d}", .{fp + scale}) catch unreachable;
    frac = std.mem.trimEnd(u8, frac[1..], "0");
    const lead: []const u8 = if (frac.len + 2 <= aw) "0" else "";
    return std.fmt.allocPrint(arena, "{s}{s}.{s}", .{ neg, lead, frac });
}

/// BESTw. with more than 16 columns besides the sign (STAT-BEST-001, fitted to
/// SAS 9.4 BEST17.-BEST32. on 3,400+ (value, width) pairs): SAS never shows more
/// than 16 characters of a non-integer besides the sign. The text is the exact
/// decimal of x·(1+1.0625·2⁻⁵²) TRUNCATED to 16 characters, zeros dropped:
/// 2/3 → 0.66666666666666, 953.0788245481568 → 953.078824548157 (one-epsilon
/// fuzz carries), 0.0127392655261689 → 0.01273926552616.
/// ponytail: this rule reproduces ~99% of the SAS sample; the rest (mostly at
/// exactly 17 columns) differ in the last shown digit because SAS's own digit
/// generation is not an exact-decimal truncation. Applies to non-integers with
/// 1e-5 <= |x| < 1e15 (SAS shows fixed notation there); other magnitudes, and
/// x with 16 integer digits (rounded like BEST16.), return null → generic path.
fn wideFixed(arena: std.mem.Allocator, ax: f64, sign: usize) Error!?[]const u8 {
    const neg0 = if (sign == 1) "-" else "";
    // 16 integer digits leave no room for a decimal: SAS rounds to the integer
    // (1234567890123456.75 → 1234567890123457 at BEST17.-BEST32.).
    if (ax >= 1e15 and ax < 1e16)
        return try std.fmt.allocPrint(arena, "{s}{d}", .{ neg0, @as(i128, @intFromFloat(@round(ax))) });
    if (!(ax >= 1e-5 and ax < 1e15)) return null;
    var intdig: usize = 1; // integer digits (1 for 0.xxx)
    while (intdig < 16 and ax >= pow10f(@intCast(intdig))) intdig += 1;
    const d: u8 = @intCast(15 - intdig); // decimals that fit in 16 characters
    // ax = m · 2^q exactly (normal doubles only in this range)
    const bits: u64 = @bitCast(ax);
    const m: u256 = (bits & ((@as(u64, 1) << 52) - 1)) | (@as(u64, 1) << 52);
    const q: i32 = @as(i32, @intCast((bits >> 52) & 0x7ff)) - 1075;
    // floor(ax·(1+k·2⁻⁵²)·10^d) with k = 17/16 = floor(m·(2⁵⁶+17)·10^d / 2^(56-q));
    // q < 0 here. k is the fuzz that best fits the SAS sample: any k in
    // (1, 1.1] fits equally and k > 1 is needed for 0.09999999999999998 → 0.1.
    var p10: u256 = 1;
    for (0..d) |_| p10 *= 10;
    const num: u256 = m * ((@as(u256, 1) << 56) + 17) * p10;
    const sh: u32 = @intCast(56 - q);
    const tr: u256 = num >> @intCast(sh);
    var digits = try std.fmt.allocPrint(arena, "{d}", .{tr});
    if (digits.len <= d) { // 0.000xx → left-pad so a digit sits before the point
        const pad = try arena.alloc(u8, d + 1 - digits.len);
        @memset(pad, '0');
        digits = try std.mem.concat(arena, u8, &.{ pad, digits });
    }
    const ip = digits[0 .. digits.len - d];
    var frac: []const u8 = digits[digits.len - d ..];
    frac = std.mem.trimEnd(u8, frac, "0");
    const neg = if (sign == 1) "-" else "";
    if (frac.len == 0) return try std.mem.concat(arena, u8, &.{ neg, ip });
    return try std.mem.concat(arena, u8, &.{ neg, ip, ".", frac });
}

/// Wide BESTw. in E-notation (STAT-BEST-001, SAS 9.4 BEST17.-BEST32.): the
/// mantissa never exceeds 15 characters (`d.` + 13 decimals). When the field
/// leaves room for at most that, the usual rounded E form is used; when it
/// leaves more, the mantissa is TRUNCATED to 13 decimals with a one-epsilon
/// fuzz and trailing zeros are dropped: 1.5390406264696903e-300 →
/// 1.5390406264697E-300 at BEST20., 1.5390406264696E-300 at BEST21.
/// ponytail: the mantissa comes from an f64 division x/10^e, so a value within
/// an ulp of a truncation boundary can differ from SAS in the last digit.
fn wideE(arena: std.mem.Allocator, x: f64, w: usize, sign: usize, e_in: i32) Error![]const u8 {
    var e = e_in;
    var mant = @abs(x) / pow10f(e);
    if (mant >= 10) {
        e += 1;
        mant = @abs(x) / pow10f(e);
    } else if (mant < 1) {
        e -= 1;
        mant = @abs(x) / pow10f(e);
    }
    var ebuf: [16]u8 = undefined;
    const es = std.fmt.bufPrint(&ebuf, "E{d}", .{e}) catch unreachable;
    if (w - sign <= 15 + es.len) return eStr(arena, x, w, sign, e_in);
    const tr = @floor(mant * 1e13 * (1 + 1.0625 * std.math.floatEps(f64)));
    var digits = try std.fmt.allocPrint(arena, "{d}", .{@as(u64, @intFromFloat(tr))});
    var ee = e;
    if (digits.len > 14) { // fuzz carried 9.99..→10: renormalise
        digits = digits[0..14];
        ee += 1;
    }
    const frac = std.mem.trimEnd(u8, digits[1..], "0");
    const neg = if (sign == 1) "-" else "";
    if (frac.len == 0) return std.fmt.allocPrint(arena, "{s}{s}E{d}", .{ neg, digits[0..1], ee });
    return std.fmt.allocPrint(arena, "{s}{s}.{s}E{d}", .{ neg, digits[0..1], frac, ee });
}

test "staticWidthError: a width SAS rejects at compile time" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expect((try staticWidthError(a, "percent3.")) != null);
    try std.testing.expect((try staticWidthError(a, "hour1.")) != null);
    try std.testing.expect((try staticWidthError(a, "33.2")) != null);
    try std.testing.expect((try staticWidthError(a, "percent4.")) == null);
    try std.testing.expect((try staticWidthError(a, "percent.")) == null);
    try std.testing.expect((try staticWidthError(a, "$200.")) == null);
}

test "STAT-BEST-001 wide BEST truncates to 16 characters besides the sign (SAS 9.4 BEST17.-BEST32.)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const Case = struct { v: f64, w: usize, text: []const u8 };
    // every expected text below was printed by SAS 9.4 (put x bestW.)
    const cases = [_]Case{
        .{ .v = -0.42447635997800853, .w = 32, .text = "-0.424476359978" },
        .{ .v = 1.2345678901234567, .w = 17, .text = "1.23456789012345" },
        .{ .v = 12345.678901234567, .w = 20, .text = "12345.6789012345" },
        .{ .v = 0.012345678901234567, .w = 18, .text = "0.01234567890123" },
        .{ .v = 123456789012.34567, .w = 20, .text = "123456789012.345" },
        .{ .v = -0.0000123456789012345, .w = 20, .text = "-0.0000123456789" },
        .{ .v = 2.0 / 3.0, .w = 17, .text = "0.66666666666666" },
        .{ .v = -2.0 / 3.0, .w = 18, .text = "-0.66666666666666" },
        .{ .v = 36.59999990463257, .w = 17, .text = "36.5999999046325" },
        .{ .v = 71.96925382994998, .w = 20, .text = "71.9692538299499" },
        .{ .v = 0.012739265526168914, .w = 20, .text = "0.01273926552616" },
        .{ .v = 123456789012345.67, .w = 20, .text = "123456789012345" },
        .{ .v = 953.0788245481568, .w = 32, .text = "953.078824548157" }, // fuzz carry
        .{ .v = 0.4996873045653594, .w = 20, .text = "0.49968730456535" },
        .{ .v = 0.1 + 0.2, .w = 32, .text = "0.3" },
        .{ .v = 123.5, .w = 32, .text = "123.5" },
        .{ .v = 0.09999999999999998, .w = 20, .text = "0.1" }, // fuzz must exceed 1 eps
        .{ .v = 1234567890123456.75, .w = 20, .text = "1234567890123457" },
        .{ .v = 87916805672492944.0, .w = 17, .text = "87916805672492944" }, // exact integer
        .{ .v = 1e30, .w = 32, .text = "1000000000000000019884624838656" },
        .{ .v = 1e20, .w = 20, .text = "1E20" },
        .{ .v = 1.6519265800078847e-07, .w = 18, .text = "1.6519265800079E-7" },
        .{ .v = 1.6519265800078847e-07, .w = 32, .text = "1.6519265800078E-7" },
        .{ .v = 1.5390406264696903e-300, .w = 20, .text = "1.5390406264697E-300" },
        .{ .v = 1.5390406264696903e-300, .w = 21, .text = "1.5390406264696E-300" },
        .{ .v = -3.4279802816512846e+25, .w = 24, .text = "-3.4279802816512E25" },
    };
    for (cases) |c| try std.testing.expectEqualStrings(c.text, try bestNumW(a, c.v, c.w));
    // Known residual of the fitted rule (ponytail above): SAS 9.4 prints
    // -5.199337582150739 (C014CC1F26B0CDF7) at BEST20. as -5.19933758215073, the
    // fuzz carries it to ...074 here. Pinned so a rule change that fixes it shows.
    try std.testing.expectEqualStrings("-5.19933758215074", try bestNumW(a, -5.199337582150739, 20));
    // 16 columns besides the sign keeps the rounding path (BEST16., signed BEST17.)
    try std.testing.expectEqualStrings("-0.42447635997801", try bestNumW(a, -0.42447635997800853, 17));
    try std.testing.expectEqualStrings("0.66666666666667", try bestNumW(a, 2.0 / 3.0, 16));
}

/// Fixed-notation candidate within `w` columns, or null when the value can't be
/// shown in fixed form (integer part overflows, or it rounds away to 0).
fn fixedStr(arena: std.mem.Allocator, x: f64, w: usize, sign: usize, e: i32) Error!?[]const u8 {
    const int_digits: usize = if (e >= 0) @as(usize, @intCast(e)) + 1 else 1;
    if (int_digits + sign > w) return null; // integer part alone doesn't fit
    if (int_digits + sign + 1 > w) { // no room for '.' → rounded integer
        // Rounding can carry into an extra digit (999999999999.9 → 1e12), which
        // then overflows `w`; fall back to E-notation in that case (BESTFMT-edge).
        const s = if (scaledRoundExact(x, 0)) |q|
            try std.fmt.allocPrint(arena, "{s}{d}", .{ if (x < 0) "-" else "", q })
        else
            try std.fmt.allocPrint(arena, "{d}", .{@round(x)});
        return if (s.len <= w) s else null;
    }
    const decimals = w - sign - int_digits - 1;
    // BESTw. rounds like w.d (scaledRoundExact): SAS 9.4 M9 prints a corrected
    // sum of squares stored one ulp below 46.69674375 as 46.6967438 at BEST10.
    if (decimals <= 15) if (scaledRoundExact(x, decimals)) |q| {
        if (q == 0) return null; // too small to show any digit in fixed form
        const body = (try buildFixed(arena, x, decimals, false, false)).?;
        if (decimals == 0) return body;
        const trimmed = std.mem.trimEnd(u8, body, "0");
        return if (trimmed[trimmed.len - 1] == '.') trimmed[0 .. trimmed.len - 1] else trimmed;
    };
    const scale = pow10f(@intCast(decimals));
    const rounded = @round(x * scale) / scale;
    if (rounded == 0) return null; // too small to show any digit in fixed form
    return try std.fmt.allocPrint(arena, "{d}", .{rounded}); // {d} drops trailing zeros
}

/// E-notation candidate: `[-]m.mmmmE±xx`, mantissa filling the columns left after
/// the exponent. SAS drops a positive exponent's sign and trailing mantissa zeros.
fn eStr(arena: std.mem.Allocator, x: f64, w: usize, sign: usize, e_in: i32) Error![]const u8 {
    var e = e_in;
    var mant = x / pow10f(e);
    if (@abs(mant) >= 10) { // log10 rounding slop → renormalise
        e += 1;
        mant = x / pow10f(e);
    } else if (@abs(mant) < 1) {
        e -= 1;
        mant = x / pow10f(e);
    }
    var ebuf: [16]u8 = undefined;
    var es = std.fmt.bufPrint(&ebuf, "E{d}", .{e}) catch unreachable; // "E-11" / "E13"
    assert(es.len <= ebuf.len); // "E" + a small exponent fits the [16]u8
    const overhead = sign + 2 + es.len; // sign + "d." + exponent
    const decimals = if (w > overhead) w - overhead else 0;
    const scale = pow10f(@intCast(decimals));
    var rmant = @round(mant * scale) / scale;
    if (@abs(rmant) >= 10) { // rounding carried the mantissa to 10 → 10E13 becomes 1E14
        rmant /= 10;
        e += 1;
        es = std.fmt.bufPrint(&ebuf, "E{d}", .{e}) catch unreachable;
        assert(es.len <= ebuf.len); // renormalized exponent still fits the [16]u8
    }
    return std.fmt.allocPrint(arena, "{d}{s}", .{ rmant, es });
}

fn pow10f(e: i32) f64 {
    // 10^0..10^22 are exactly representable in f64, and repeated multiply stays
    // exact through 10^22; 1.0/exact is a single correctly-rounded division. Past
    // ±22 naive `*= 10` drifts 1-2 ULP (pow10f(299)=1.0000000000000002e299),
    // which corrupts wide BEST/COMMA of extreme magnitudes (BUG-fmtextrememag).
    // For that tail, parse the literal — std.fmt.parseFloat is correctly rounded,
    // yielding the same f64 the compiler would for `1e<e>` (and a finite subnormal
    // for very negative e, subsuming the old BUG-subnormalfmt hand-rolled path).
    if (e >= 0 and e <= 22) {
        var r: f64 = 1;
        var n = e;
        while (n > 0) : (n -= 1) r *= 10;
        return r;
    }
    if (e < 0 and e >= -22) {
        var r: f64 = 1;
        var n = -e;
        while (n > 0) : (n -= 1) r *= 10;
        return 1.0 / r;
    }
    var buf: [16]u8 = undefined;
    const s = std.fmt.bufPrint(&buf, "1e{d}", .{e}) catch unreachable;
    return std.fmt.parseFloat(f64, s) catch unreachable;
}

fn eqi(a: []const u8, b: []const u8) bool {
    return std.ascii.eqlIgnoreCase(a, b);
}

// SAS counts days from 1960-01-01; 1970-01-01 (the civil-from-days epoch) is
// SAS day 3653.
const unix_epoch_sas_day: i64 = 3653;
// The SAS date range, for the renderers' own guards (`apply` has already filled a
// value outside it with asterisks, see `dateFamily`).
const sas_day_min: f64 = calendar.min_day;
const sas_day_max: f64 = calendar.max_day;
const months = [_][]const u8{ "JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC" };
const full_months = [_][]const u8{ "January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December" };

const Ymd = struct { y: i64, m: u32, d: u32 };

/// `z` = days since 1970-01-01 → Y/M/D in the SAS calendar (calendar.zig).
fn civilFromDays(z: i64) Ymd {
    const c = calendar.civilFromDays(z);
    return .{ .y = c.y, .m = @intCast(c.m), .d = @intCast(c.d) };
}

// ── tests ────────────────────────────────────────────────────────────────

const t = std.testing;

fn expectFmt(expected: []const u8, x: Value, spec: []const u8) !void {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    try t.expectEqualStrings(expected, try apply(arena.allocator(), x, spec));
}

test "Ew. scientific format + BEST rounding-overflow residual (BUG-eformat)" {
    // Ew. — fixed mantissa decimals (as many as fit in w), signed >=2-digit
    // exponent, trailing mantissa zeros kept, right-justified.
    // The default decimals keep a sign position for positive values too
    // (SAS 9.4 runs); only e7. gives a positive value that slot.
    try expectFmt(" 1.234E+03", .{ .num = 1234 }, "e10.");
    try expectFmt(" 1.235E+04", .{ .num = 12345.678 }, "e10.");
    try expectFmt(" 1.23000E-04", .{ .num = 0.000123 }, "e12.");
    try expectFmt("-1.23400E+03", .{ .num = -1234 }, "e12.");
    try expectFmt(" 1.50000E+00", .{ .num = 1.5 }, "e.");
    try expectFmt("1.5E+00", .{ .num = 1.5 }, "e7.");
    try expectFmt("-2.E+00", .{ .num = -1.5 }, "e7.");
    try expectFmt(" 0.0E+00", .{ .num = 0 }, "e8.");
    // width-less F/Z are width 1, HEX is width 8 (GAP-sqlputvlength)
    try expectFmt("2", .{ .num = 1.5 }, "f.");
    try expectFmt("2", .{ .num = 1.5 }, "z.");
    try expectFmt("00000001", .{ .num = 1.5 }, "hex.");
    try expectFmt("FFFFFFFF", .{ .num = -1 }, "hex.");
    try expectFmt("         .", Value.missing, "e10."); // missing → "." right-justified
    try expectFmt(" 1.2E+03", .{ .num = 1234 }, "e8.2"); // SAS 9.4 ignores the d of Ew.d: the mantissa fills the width (put(1234.5678,e12.3) is 1.23457E+03)

    // BEST: a non-integer rounding up to a 13-digit power of 10 must switch to
    // E-notation, not overflow to 13 chars (BESTFMT-edge residual).
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try t.expectEqualStrings("1E12", try bestNum(a, 999999999999.9));
    try t.expectEqualStrings("1.2345679E12", try bestNum(a, 1234567890123));
}

test "BUG-fmtnumoverflow: HEX/BINARY/E guard huge + denormal doubles (no SIGABRT)" {
    // |x| >= 2^64 overflowed the u64 cast in renderHexNum(w<16)/renderBinaryNum
    // → abort on valid finite data. Now saturates at the signed 64-bit range
    // (satIntBits; SAS 9.4 M9: all-F above it, all-0 below it).
    try expectFmt("FFFFFFFF", .{ .num = 1e300 }, "hex8.");
    try expectFmt("0000000000", .{ .num = -1e250 }, "hex10.");
    try expectFmt("FFFFFFFF", .{ .num = 9.3e18 }, "hex8.");
    try expectFmt("00000000", .{ .num = -9.3e18 }, "hex8.");
    try expectFmt("000000", .{ .num = -1e20 }, "octal6.");
    try expectFmt("00000000", .{ .num = -1e20 }, "binary8.");
    try expectFmt("FFFEFFFFFFFF", .{ .num = -4294967297 }, "hex12.");
    // ROMAN stops at 9999 and WORDS below 1e9 (SAS 9.4 M9)
    try expectFmt("MMMMMMMMMCMXCIX ", .{ .num = 9999 }, "roman16.");
    try expectFmt("****************", .{ .num = 10000 }, "roman16.");
    try expectFmt("large_number        ", .{ .num = 1e9 }, "words20.");
    try expectFmt("minus large_number  ", .{ .num = -1e9 }, "words20.");
    try expectFmt("1111111111111111", .{ .num = 1e300 }, "binary16.");
    // small magnitudes still render their real value, not the cap.
    try expectFmt("000000FF", .{ .num = 255 }, "hex8.");
    // Ew. of the tiniest denormals: pow(10,exp) underflowed → mant=inf → OOB
    // cast. Finite-safe mantissa now renders without crashing (decimals reduced
    // to fit the field — BUG-percentfit).
    try expectFmt("4.9E-324", .{ .num = 5e-324 }, "e8.5");
}

test "BUG-percentfit: PERCENT/NEGPAREN/E reduce decimals, then asterisk-fill" {
    // SAS never overflows the field: the inner w-3 field of percent6.2 holds
    // 12345.6 only in E form (live SAS 9.4: ` 1E4% `).
    try expectFmt(" 1E4% ", .{ .num = 123.456 }, "percent6.2");
    try expectFmt("(1E4%)", .{ .num = -123.456 }, "percent6.2");
    // decimals drop first: 12.34 in a 3-wide inner field → 12.
    try expectFmt("  12% ", .{ .num = 0.1234 }, "percent6.1");
    try expectFmt("(  5.0%)", .{ .num = -0.05 }, "percent8.1");
    try expectFmt(" *% ", .{ .num = 1 }, "percent4."); // inner width 1 → asterisk
    // negparen whose parenthesized form does not fit → COMMA6. (SAS 9.4).
    try expectFmt("1.23E7", .{ .num = 12345678 }, "negparen6.");
    // in-width negparen unchanged (parens for neg, reserved blank for pos).
    try expectFmt("   (1,234)", .{ .num = -1234 }, "negparen10.");
    try expectFmt(" (1,234,567.89)", .{ .num = -1234567.89 }, "negparen15.2");
    // E: explicit d reduced to fit. A width below 7 is invalid for E
    // (SAS 9.4: ERROR 29-185), covered by the BUG-bestwidthless test.
    try expectFmt("9.88131292E-324", .{ .num = 1e-323 }, "e15.10");
}

test "WRITE-side date/time cluster: MONYY/MONNAME/DOWNAME/YEAR/DATETIME/TIMEAMPM/TOD (BUG-dateformats)" {
    // 25DEC2024 = SAS date 23735 (a Wednesday); datetime 2050741800 = that at 10:30:00
    try expectFmt("DEC2024", .{ .num = 23735 }, "monyy7.");
    try expectFmt("DEC24", .{ .num = 23735 }, "monyy5.");
    try expectFmt("DEC24", .{ .num = 23735 }, "monyy."); // width-less → default 5, 2-digit year (BUG-fmtdefwidth-date)
    try expectFmt(" December", .{ .num = 23735 }, "monname."); // default 9: right-justified (real SAS)
    try expectFmt("Dec", .{ .num = 23735 }, "monname3."); // truncated to w
    try expectFmt("     July", .{ .num = 22100 }, "monname9.");
    try expectFmt("Wednesday", .{ .num = 23735 }, "downame.");
    try expectFmt("Wed", .{ .num = 23735 }, "downame3.");
    try expectFmt("2024", .{ .num = 23735 }, "year4.");
    try expectFmt("  25DEC2024:10:30:00", .{ .num = 2050741800 }, "datetime20."); // right-justified
    try expectFmt("10:30:00 AM", .{ .num = 37800 }, "timeampm11."); // a TIME value (seconds of day)
    try expectFmt(" 1:00:00 PM", .{ .num = 46800 }, "timeampm11.");
    try expectFmt("10:30:00", .{ .num = 2050741800 }, "tod8."); // time-of-day of a datetime
    try expectFmt("   Friday", .{ .num = 0 }, "downame."); // SAS day 0 = 1960-01-01 = Friday
}

test "width-less DATETIME renders at its documented DEFAULT 16 (NOTE-datetimewidth)" {
    // SAS 9.4 Formats and Informats: Reference, printed p.176: `DATETIMEw.d`
    // — w "Default 16", "Range 7–40" — and the entry's own worked example
    // prints `put x datetime.;` as `14MAR18:22:25:33` for a 2018 value, i.e.
    // the TWO-digit-year form. We rendered the 18-wide four-digit-year form on
    // every width-less datetime PUT. 21258 is the doc's own 15MAR2018 (p.173),
    // so 21258*86400 + 9*3600 = 1836723600 is 15MAR2018:09:00:00.
    try expectFmt("15MAR18:09:00:00", .{ .num = 1836723600 }, "datetime.");
    // the default is exactly the explicit 16, and the wider explicit widths
    // (which were already right) are untouched
    try expectFmt("15MAR18:09:00:00", .{ .num = 1836723600 }, "datetime16.");
    try expectFmt("  15MAR18:09:00:00", .{ .num = 1836723600 }, "datetime18."); // SAS 9.4 M9
    try expectFmt(" 15MAR2018:09:00:00", .{ .num = 1836723600 }, "datetime19.");

    // Sibling defaults, checked at the same time: DATEw. "Default 7" (p.172) —
    // already right, its width-less form IS date7.
    try expectFmt("15MAR18", .{ .num = 21258 }, "date.");
    try expectFmt("15MAR18", .{ .num = 21258 }, "date7.");
}

test "width-less TIME renders at its documented DEFAULT 8, blank-padding a 1-digit hour (NOTE-timedefwidth)" {
    // TIMEw.d — `w Default 8` (Formats and Informats p.478). The 8-column field
    // is what produces the leading blank the entry states normatively TWICE:
    // "If hh is a single digit, TIMEw.d places a leading blank before the digit"
    // and "The TIMEw.d format writes a leading blank for a single-hour digit"
    // (both p.479). Width-less `time.` used to skip the field entirely, so a
    // single-digit hour lost the blank. 32400 = 9:00:00, 59083 = 16:24:43
    // (the doc's own TIME example value), 19434 = 5:23:54 (Language Reference: Concepts p.147's row).
    try expectFmt(" 9:00:00", .{ .num = 32400 }, "time.");
    try expectFmt(" 9:00:00", .{ .num = 32400 }, "time8."); // default == explicit 8
    try expectFmt(" 5:23:54", .{ .num = 19434 }, "time.");
    try expectFmt("16:24:43", .{ .num = 59083 }, "time."); // 2-digit hour: fills the field
    // TOD is the CONTRAST, not a copy: it ZERO-pads the same hour (p.483,
    // NOTE-todhourpad) and its body is already 8 wide, so it needs no default.
    try expectFmt("05:23:54", .{ .num = 19434 }, "tod.");
    try expectFmt("05:23:54", .{ .num = 19434 }, "tod8.");
    // A value too wide for h:mm:ss in the field drops the seconds (SAS 9.4 M9).
    try expectFmt("  100:00", .{ .num = 360000 }, "time.");
    try expectFmt(" -100:00", .{ .num = -360000 }, "time.");
}

test "HEXw. / $HEXw. formats encode to uppercase hex (BUG-hexformat)" {
    // HEXw. — numeric integer part, right-justified, zero-padded
    try expectFmt("000000FF", .{ .num = 255 }, "hex8.");
    try expectFmt("FF", .{ .num = 255 }, "hex2.");
    try expectFmt("00", .{ .num = 0 }, "hex2.");
    try expectFmt("00000100", .{ .num = 256 }, "hex8.");
    // $HEXw. — each byte → two hex digits; a short value is blank-padded (0x20)
    try expectFmt("414243", .{ .str = "ABC" }, "$hex6."); // A=41 B=42 C=43
    try expectFmt("4142", .{ .str = "AB" }, "$hex."); // no width → whole value
    try expectFmt("4120", .{ .str = "A" }, "$hex4."); // pad byte 0x20 → "20"
    // HEX16. — raw 8-byte IEEE double, big-endian, 16 hex digits (GH#46)
    try expectFmt("40424CCCCCCCCCCD", .{ .num = 36.6 }, "hex16.");
    try expectFmt("40424CCCCC000000", .{ .num = 36.59999990463257 }, "hex16."); // the len-5 stored value
    try expectFmt("0000000000000000", .{ .num = 0 }, "hex16.");
}

test "readNumeric informat: DATETIME / E8601DT / TIME (BUG-datetimeinformat)" {
    // 25DEC2024 = SAS day 23735; 10:30:00 = 37800s; datetime = 23735*86400+37800
    const want: f64 = 23735 * 86400 + 37800;
    try t.expectEqual(want, readNumeric("datetime20.", "25DEC2024:10:30:00").num);
    try t.expectEqual(want, readNumeric("e8601dt.", "2024-12-25T10:30:00").num); // digit-bearing name
    try t.expectEqual(want, readNumeric("b8601dt19.", "2024-12-25T10:30:00").num);
    // bare time → seconds of day
    try t.expectEqual(@as(f64, 37800), readNumeric("time8.", "10:30:00").num);
    try t.expectEqual(@as(f64, 0), readNumeric("datetime.", "01JAN1960:00:00:00").num); // SAS epoch
    // unparseable → missing
    try t.expect(readNumeric("datetime20.", "not a datetime").isMissing());
    try t.expect(readNumeric("e8601dt.", "2024-12-25").isMissing()); // no time separator
}

test "BUG-timeinformat: TIMEw. AM/PM, period separator, fractional seconds" {
    try t.expectEqual(@as(f64, 48600), readNumeric("time11.", "1:30:00 PM").num); // 13*3600+30*60
    try t.expectEqual(@as(f64, 5445.5), readNumeric("time11.", "01:30:45.5").num);
    try t.expectEqual(@as(f64, 46560), readNumeric("time10.", "12.56").num); // period = separator
    try t.expectEqual(@as(f64, 47580), readNumeric("time10.", "1:13 pm").num);
    try t.expectEqual(@as(f64, 0), readNumeric("time10.", "12:00 AM").num); // 12 AM = hour 0
    try t.expectEqual(@as(f64, 43200), readNumeric("time10.", "12:00 PM").num); // 12 PM = noon
    try t.expectEqual(@as(f64, 52215.5), readNumeric("e8601tm12.", "14:30:15.5").num);
    // the datetime forms keep the fraction instead of truncating to midnight
    const day: f64 = 21991 * 86400; // 2020-03-17
    try t.expectEqual(day + 52215.5, readNumeric("e8601dt22.", "2020-03-17T14:30:15.5").num);
    try t.expect(readNumeric("time8.", "not a time").isMissing());
}

test "BUG-todinformat: TODw. reads a time-of-day; the read agrees with the TOD write" {
    try t.expectEqual(@as(f64, 37800), readNumeric("tod8.", "10:30:00").num);
    try t.expectEqual(@as(f64, 53100), readNumeric("tod5.", "14:45").num); // hh:mm
    try t.expectEqual(@as(f64, 25200), readNumeric("tod2.", "7").num); // bare hour
    try t.expectEqual(@as(f64, 5445.5), readNumeric("tod10.", "01:30:45.5").num); // fraction kept
    try t.expectEqual(@as(f64, 48600), readNumeric("tod11.", "1:30:00 PM").num);
    // the TOD-only rule: a datetime field keeps ONLY its time-of-day
    try t.expectEqual(@as(f64, 37800), readNumeric("tod20.", "25DEC2024:10:30:00").num);
    try t.expectEqual(@as(f64, 37800), readNumeric("tod20.", "01JAN1959:10:30:00").num); // pre-epoch
    try t.expect(readNumeric("tod8.", "not a time").isMissing());
    try t.expect(!formatErrored()); // a known informat never flags not-found
    // round-trip: read then write with the same TOD width gives the field back
    try expectFmt("10:30:00", .{ .num = readNumeric("tod8.", "10:30:00").num }, "tod8.");
    try expectFmt("14:45:00", .{ .num = readNumeric("tod5.", "14:45").num }, "tod8.");
}

test "NOTE-todhourpad/NOTE-todfloorfrac: TOD zero-pads the hour and keeps the fraction" {
    // Language Reference: Concepts' format tables, verbatim: the SAME input 19434 under the two formats,
    // listed one row apart (printed p.147 "Time formats", repeated p.150). TOD
    // zero-pads a single-digit hour; TIME (and TIMEAMPM/HHMM beside it) do not.
    try expectFmt("05:23:54", .{ .num = 19434 }, "tod8.");
    try expectFmt(" 5:23:54", .{ .num = 19434 }, "time8."); // justRight supplies the blank
    try expectFmt("05:23:54", .{ .num = 19434 }, "tod."); // TOD. — default width 8
    // a datetime input still reduces to its time-of-day first
    try expectFmt("10:30:00", .{ .num = 2050741800 }, "tod8.");
    // NOTE-todfloorfrac: the pre-floor made `.d` impossible and split TOD from TIME
    // on rounding (TIME8. 1:30:46 vs TOD8. 1:30:45). They now agree, and `.d` renders.
    try expectFmt("01:30:46", .{ .num = 5445.5 }, "tod8.");
    try expectFmt(" 1:30:46", .{ .num = 5445.5 }, "time8.");
    try expectFmt("01:30:45.5", .{ .num = 5445.5 }, "tod10.1");
    try expectFmt("01:30:45.500", .{ .num = 5445.5 }, "tod12.3");
    // negative / pre-epoch datetimes still land in [0,86400) — @mod, not @rem
    try expectFmt("10:30:00", .{ .num = -86400 + 37800 }, "tod8.");
}

test "BUG-hhmmssinformat: HHMMSSw. colon and digit-packed forms" {
    try t.expectEqual(@as(f64, 5445), readNumeric("hhmmss6.", "013045").num); // 1:30:45
    try t.expectEqual(@as(f64, 52215), readNumeric("hhmmss8.", "143015").num);
    try t.expectEqual(@as(f64, 5040), readNumeric("hhmmss8.", "124").num); // left 0-pad → 012400
    try t.expectEqual(@as(f64, 48645), readNumeric("hhmmss8.", "13:30:45").num); // colon form
    try t.expect(readNumeric("hhmmss8.", "13:30:45.9").num == 48645); // fraction ignored
    try t.expect(readNumeric("hhmmss8.", "1234567").isMissing()); // >6 packed digits
}

test "BUG-8601packtime: ISO 8601 packed hhmmss reads as hh:mm:ss, not hours" {
    // The informats' own doc examples, verbatim values:
    //   B8601TM p.623:  `155300`          → 57180  (15:53:00)
    //   B8601DT p.619:  `20180915T155300` → 1852645980
    try t.expectEqual(@as(f64, 57180), readNumeric("b8601tm.", "155300").num);
    try t.expectEqual(@as(f64, 57180), readNumeric("e8601tm8.", "155300").num); // lenient superset
    try t.expectEqual(@as(f64, 1852645980), readNumeric("b8601dt.", "20180915T155300").num);
    try t.expectEqual(@as(f64, 1852645980), readNumeric("e8601dt19.", "2018-09-15T155300").num);
    // reduced-accuracy basic run `1430` → 14:30:00 (parseHhmmss left-padding)
    try t.expectEqual(@as(f64, 52200), readNumeric("b8601tm6.", "1430").num);
    // digits past hhmmss are the fraction (p.555's `155300322348`)
    try t.expectEqual(@as(f64, 57180.5), readNumeric("b8601tm12.", "155300500000").num);
    const frac = readNumeric("b8601tm12.", "155300322348").num; // 15:53:00.322348
    try t.expect(@abs(frac - 57180.322348) < 1e-6);
    // colon and fractional forms are UNCHANGED (the E8601TM clean pass)
    try t.expectEqual(@as(f64, 57180), readNumeric("e8601tm8.", "15:53:00").num);
    try t.expectEqual(@as(f64, 57180.5), readNumeric("e8601tm10.", "15:53:00.5").num);
    try t.expectEqual(@as(f64, 52215.5), readNumeric("e8601tm12.", "14:30:15.5").num);
    // TIMEw. keeps its documented separator-only grammar: the packed run is
    // all HOURS (a duration — may exceed 24h), NOT hh:mm:ss
    try t.expectEqual(@as(f64, 559080000), readNumeric("time8.", "155300").num);
    try t.expectEqual(@as(f64, 57180), readNumeric("time8.", "15:53:00").num);
    // unparseable stays missing, and no diagnostic fired (known informats)
    try t.expect(readNumeric("b8601tm.", "not a time").isMissing());
    try t.expect(!formatErrored());
}

test "BUG-8601yearonly: B8601 date/datetime default omitted pieces, E8601 stays strict" {
    // B8601 informats explicitly default omitted month/day to 1 and omitted
    // hour/min/sec to 0. The doc's year-only example is 2018 -> SAS day 21185.
    try t.expectEqual(@as(f64, 21185), readNumeric("b8601da.", "2018").num);
    try t.expectEqual(@as(f64, 21428), readNumeric("b8601da.", "201809").num); // 01SEP2018
    try t.expectEqual(@as(f64, 21185), readNumericStmt("b8601da.", "2018").num);
    try t.expectEqual(@as(f64, 1830384000), readNumeric("b8601dt.", "2018").num);
    try t.expectEqual(@as(f64, 1830384000), readNumeric("b8601dt.", "201801").num);
    try t.expectEqual(@as(f64, 1830438000), readNumeric("b8601dt.", "2018T15").num); // 15:00:00
    try t.expectEqual(@as(f64, 1830384000), readNumericStmt("b8601dt.", "2018").num);

    try t.expect(readNumeric("e8601da.", "2018").isMissing());
    try t.expect(readNumeric("e8601da10.", "20180915").isMissing());
    try t.expect(readNumericStmt("e8601da10.", "20180915").isMissing());
    try t.expect(readNumeric("e8601dn10.", "20180915").isMissing());
    try t.expect(readNumericStmt("e8601dn10.", "20180915").isMissing());
    try t.expectEqual(@as(f64, 21442), readNumeric("b8601da10.", "2018-09-15").num);
    try t.expectEqual(@as(f64, 21442), readNumeric("b8601da8.", "20180915").num);
    try t.expect(readNumeric("e8601dt.", "2018").isMissing());
    try t.expect(readNumeric("e8601dt.", "2018-09").isMissing());
}

test "readNumeric informat: w.d implied decimal and PERCENT (BUG-informatdec/percentinformat)" {
    // implied decimal — a field with no explicit `.` is scaled by 10^-d
    try t.expectEqual(@as(f64, 123.45), readNumeric("5.2", "12345").num);
    try t.expectEqual(@as(f64, 123.456), readNumeric("6.3", "123456").num);
    // an explicit `.` in the field wins — no scaling
    try t.expectEqual(@as(f64, 1.5), readNumeric("5.2", "1.5").num);
    // d = 0 → plain integer
    try t.expectEqual(@as(f64, 12345), readNumeric("5.", "12345").num);
    // PERCENTw. — drop `%`, divide by 100
    try t.expectEqual(@as(f64, 0.45), readNumeric("percent8.", "45%").num);
    try t.expectEqual(@as(f64, 0.5), readNumeric("percent.", "50%").num);
    // parens → negative percentage; bare digits still divide by 100
    // (BUG-percentinformat2)
    try t.expectEqual(@as(f64, -0.25), readNumeric("percent8.", "(25%)").num);
    try t.expectEqual(@as(f64, -0.25), readNumeric("percent8.", "(25)").num);
    try t.expectEqual(@as(f64, 0.25), readNumeric("percent8.", "25").num);
    // COMMA grouping stripped, and the implied decimal still applies
    try t.expectEqual(@as(f64, 12.34), readNumeric("comma8.2", "1,234").num);
    // BUG-numxinformat: NUMXw.d — comma is the DECIMAL, period the grouping.
    try t.expectEqual(@as(f64, 12.5), readNumeric("numx8.2", "12,5").num);
    try t.expectEqual(@as(f64, 1234.56), readNumeric("numx8.2", "1.234,56").num);
    try t.expectEqual(@as(f64, 1000), readNumeric("numx8.", "1.000").num);
    // no explicit decimal comma → d implied decimals still apply
    try t.expectEqual(@as(f64, 12.34), readNumeric("numx8.2", "1234").num);
    // blank / unparseable → missing
    try t.expect(readNumeric("5.2", "   ").isMissing());
    try t.expect(readNumeric("5.2", "abc").isMissing());
}

test "BUG-bzinformat/numembeddedblank: blank handling is informat-specific" {
    // BZw.d — EVERY blank (leading, trailing, embedded) reads as a ZERO.
    try t.expectEqual(@as(f64, 1000), readNumeric("bz4.", "1   ").num);
    try t.expectEqual(@as(f64, 100), readNumeric("bz5.", "  1  ").num);
    try t.expectEqual(@as(f64, 102), readNumeric("bz3.", "1 2").num);
    // BZ + implied decimal: zero-fill first, then scale.
    try t.expectEqual(@as(f64, 100), readNumeric("bz5.2", "1    ").num);
    // plain w.d — leading/trailing blanks still trim fine…
    try t.expectEqual(@as(f64, 42), readNumeric("4.", " 42 ").num);
    try t.expectEqual(@as(f64, 42), readNumeric("f4.", " 42").num);
    // …but an EMBEDDED blank is invalid numeric data → missing + the SAS NOTE.
    g_test_last_note = "";
    try t.expect(readNumeric("4.", "2 3 ").isMissing());
    try t.expect(std.mem.indexOf(u8, g_test_last_note, "Invalid numeric data") != null);
    // NOTE-invalidnumdataloc (GH#78): the capture is byte-identical to the CLI
    // text and carries NO frozen "line 0 column 0" (the record position lives
    // in io.zig, unreachable at the informat layer).
    g_test_last_note = "";
    const saved_noted = read_noted;
    defer read_noted = saved_noted;
    try t.expect(readNumeric("4.", "2 3").isMissing());
    try t.expectEqualStrings("Invalid numeric data, '2 3'.", g_test_last_note);
    try t.expect(read_noted); // still dedupes io.zig's second note
    // an all-blank field is a plain silent missing — no NOTE.
    g_test_last_note = "";
    try t.expect(readNumeric("4.", "    ").isMissing());
    try t.expectEqual(@as(usize, 0), g_test_last_note.len);
    // SAS reads only the first w bytes (the INPUT() fn's numFromSpec did the same).
    try t.expectEqual(@as(f64, 123), readNumeric("3.", "12345").num);
    // no regression: COMMA/DOLLAR/PERCENT keep the DOCUMENTED blank-drop
    // (COMMAw.d "removes embedded … blanks"). BEST does NOT — BESTw.d is a w.d
    // ALIAS (the w.d informat page names BESTw.d/Dw.d/Ew.d/Fw.d as aliases), so
    // its embedded blank is invalid, same as plain w.d above. This line used to
    // pin `best8.` on "2 3 " → 23 — that pinned the bug fixed in
    // NOTE-informatlow-tick245 #9 (SAS: missing + invalid-data NOTE).
    try t.expectEqual(@as(f64, 1234), readNumeric("comma8.", "1 234").num);
    try t.expectEqual(@as(f64, 0.45), readNumeric("percent8.", "45 %").num);
    try t.expect(readNumeric("best8.", "2 3 ").isMissing());
    // special missing still reads through the plain path (.A / ._).
    try t.expect(readNumeric("8.", " .A ").isMissing());
    try t.expect(!std.math.isNan(readNumeric("8.", "42").num));
}

test "NOTE-informatlow-tick245: Z/BEST/E/D embedded blank invalid; COMMA interior hyphen; NEGPAREN informat loud" {
    // #9 zebestblank — Z/BEST/E/D are w.d aliases: an embedded blank is invalid
    // numeric data → missing + the SAS NOTE, like plain w.d. Was: legacy
    // drop-all-blanks (`z3.` on "4 2" silently read 42).
    for ([_][]const u8{ "z3.", "best4.", "e4.", "d4." }) |spec| {
        g_test_last_note = "";
        try t.expect(readNumeric(spec, "4 2").isMissing());
        try t.expect(std.mem.indexOf(u8, g_test_last_note, "Invalid numeric data") != null);
    }
    // leading/trailing blanks still trim fine on the same informats.
    try t.expectEqual(@as(f64, 42), readNumeric("z4.", " 42 ").num);
    try t.expectEqual(@as(f64, 42), readNumeric("best5.", " 42 ").num);
    // #13 commahyphen — COMMAw.d "removes embedded … hyphens": an INTERIOR '-'
    // drops; a LEADING minus and E-notation's exponent sign keep their meaning.
    try t.expectEqual(@as(f64, 1234), readNumeric("comma10.", "12-34").num);
    try t.expectEqual(@as(f64, -500), readNumeric("comma10.", "-500").num);
    try t.expectEqual(@as(f64, -23), readNumeric("comma4.", "- 23").num);
    try t.expectEqual(@as(f64, 0.001), readNumeric("comma10.", "1E-3").num);
    // #14 negpareninformat — SAS 9.4 has NO NEGPAREN informat (the 108-entry
    // informat dictionary; it is a FORMAT only): fail loud (D-002) naming the
    // informat, then the field reads missing on the fallback like any unknown
    // informat. The NEGPAREN write FORMAT is untouched (renderNegParen above).
    g_fmt_error = false;
    g_nofmterr = false;
    g_test_last_err = "";
    try t.expect(readNumeric("negparen10.", "(1,234)").isMissing());
    try t.expect(formatErrored());
    try t.expect(std.mem.indexOf(u8, g_test_last_err, "negparen") != null);
    try t.expect(std.mem.indexOf(u8, g_test_last_err, "informat") != null);
    g_fmt_error = false; // reset module state for other tests
}

test "BESTw. with an explicit width keeps decimals and right-justifies (fmt_bestw)" {
    // was falling through to `w.d` with d=0 → integer; now honors w and decimals
    try expectFmt(" 12345.678", .{ .num = 12345.678 }, "best10.");
    try expectFmt("0.000123", .{ .num = 0.000123 }, "best8."); // fills 8 exactly, no pad
    try expectFmt(" 3.14159", .{ .num = 3.14159 }, "best8.");
    try expectFmt("      42", .{ .num = 42 }, "best8."); // whole number right-justified
}

test "bestNum: BEST12. is a 12-CHARACTER field, fixed-or-E by max digits (BUG-bestfmt)" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // fixed notation — value fills 12 columns, trailing zeros dropped
    try t.expectEqualStrings("0.3", try bestNum(a, 0.1 + 0.2)); // not 0.30000000000000004
    try t.expectEqualStrings("0.3333333333", try bestNum(a, 1.0 / 3.0)); // 12 chars, 10 decimals
    try t.expectEqualStrings("-0.333333333", try bestNum(a, -1.0 / 3.0)); // sign eats a column (12 total)
    try t.expectEqualStrings("0.2857142857", try bestNum(a, 2.0 / 7.0));
    try t.expectEqualStrings("123456789.12", try bestNum(a, 123456789.12345));
    try t.expectEqualStrings("1E-7", try bestNum(a, 0.0000001)); // below 1e-5 → E (real SAS 9.4 M9)
    try t.expectEqualStrings("123.456", try bestNum(a, 123.456));
    try t.expectEqualStrings("1100000", try bestNum(a, 1000000.0 * 1.1)); // whole after de-noise
    try t.expectEqualStrings("42", try bestNum(a, 42));
    try t.expectEqualStrings("0", try bestNum(a, 0));
    try t.expectEqualStrings(".", try bestNum(a, std.math.nan(f64)));
    // E-notation — magnitudes that don't fit 12 columns in fixed form
    try t.expectEqualStrings("1E13", try bestNum(a, 1e13)); // 14-digit integer won't fit
    try t.expectEqualStrings("1E-11", try bestNum(a, 1e-11)); // rounds to 0 in fixed
    try t.expectEqualStrings("3.3333333E-9", try bestNum(a, 1.0 / 3.0e8)); // E shows more digits
    // mantissa that rounds up to 10 renormalises (not "10E13")
    try t.expectEqualStrings("1E14", try bestNum(a, 9.9999999999e13));
    try t.expectEqualStrings("-1E14", try bestNum(a, -9.9999999999e13));
    try t.expectEqualStrings("1E-11", try bestNum(a, 9.9999999e-12));
}

test "bestNumW: width 0 resolves to the default width, never underflows (BUG-bestnumwidth0)" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // w == 0 with a negative value did `0 - 1` in usize → integer-overflow abort.
    // SAS: width 0 = the format's default width → BEST12. behavior, both signs.
    try t.expectEqualStrings("-12345", try bestNumW(a, -12345, 0));
    try t.expectEqualStrings("12345", try bestNumW(a, 12345, 0));
    try t.expectEqualStrings("-0.333333333", try bestNumW(a, -1.0 / 3.0, 0));
    try t.expectEqualStrings("0", try bestNumW(a, 0, 0));
}

test "bestNumW: wide-field whole numbers past 2^63 don't panic (BUG-bestint-i64-overflow)" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // whole doubles whose digit count fits the field but whose magnitude exceeds
    // i64 — the old @intFromFloat(i64) cast panicked ("integer part … out of bounds")
    try t.expectEqualStrings("100000000000000000000", try bestNumW(a, 1e20, 32));
    try t.expectEqualStrings("10000000000000000000", try bestNumW(a, 1e19, 20));
    try t.expectEqualStrings("-100000000000000000000", try bestNumW(a, -1e20, 32));
}

test "BESTFMT-enotation: high-precision doubles keep the full decimal, not E (GH#46 follow-up)" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // SAS 9.4 BESTw. uses E-notation ONLY when a plain decimal cannot show the
    // magnitude (integer part overflows w, or the value rounds away to 0). A
    // LENGTH-5-truncated 36.6 == 36.59999990463257 fits as a decimal, so it must
    // print the full decimal to the field width — never `3.66E1`.
    const x: f64 = 36.59999990463257;
    try t.expectEqualStrings("36.599999905", try bestNumW(a, x, 12)); // BEST12 default
    try t.expectEqualStrings("36.6", try bestNumW(a, x, 6)); // narrow: decimal, not 3.66E1
    // wide: still a decimal, cut to 16 characters (SAS 9.4 BEST17. of this exact
    // double 40424CCCCC000000 prints 36.5999999046325 — STAT-BEST-001)
    try t.expectEqualStrings("36.5999999046325", try bestNumW(a, x, 17));
    // no |x|>=1 value whose integer part fits w may flip to E-notation
    const bases = [_]f64{ 36.6, 123.456, 1234.5678, 98765.4321, 3.14159, 1.0 / 3.0, 2.0 / 7.0, 42.4242 };
    for (bases) |b| {
        var w: usize = 6;
        while (w <= 15) : (w += 1) {
            const s = try bestNumW(a, b, w);
            for (s) |ch| try t.expect(ch != 'E' and ch != 'e');
        }
    }
    // BESTFMT-edge (don't regress): a non-integer rounding up to a 13-digit power
    // of 10 stays E-notation because the fixed form overflows 12 columns.
    try t.expectEqualStrings("1E12", try bestNum(a, 999999999999.9));
}

test "w.d and BEST round a double just below a decimal tie up, as SAS 9.4 M9 does" {
    // Reverses BUG-wdroundtie. Every expected value below is real SAS 9.4 M9
    // output (PUT statement and PUT function agree).
    try expectFmt("    2.68", .{ .num = 2.675 }, "8.2"); // stored 2.6749999999999998224
    try expectFmt("    0.02", .{ .num = 0.015 }, "8.2");
    try expectFmt("    0.05", .{ .num = 0.045 }, "8.2");
    try expectFmt("    0.08", .{ .num = 0.075 }, "8.2");
    try expectFmt("    1.05", .{ .num = 1.045 }, "8.2");
    try expectFmt("     0.2", .{ .num = 0.15 }, "8.1");
    try expectFmt("     0.4", .{ .num = 0.35 }, "8.1");
    try expectFmt("     0.9", .{ .num = 0.85 }, "8.1");
    try expectFmt("     1.0", .{ .num = 0.95 }, "8.1");
    try expectFmt("     1.001", .{ .num = 1.0005 }, "10.3");
    try expectFmt("    1.01", .{ .num = 1.005 }, "8.2");
    try expectFmt("   -2.68", .{ .num = -2.675 }, "8.2");
    try expectFmt("    -0.2", .{ .num = -0.15 }, "8.1");
    try expectFmt("        2.68", .{ .num = 2.675 }, "comma12.2");
    try expectFmt("00002.68", .{ .num = 2.675 }, "z8.2");
    try expectFmt("2.68", .{ .num = 2.675 }, "best4.");
    // Exact ties round half away from zero.
    try expectFmt("       3", .{ .num = 2.5 }, "8.");
    try expectFmt("      -3", .{ .num = -2.5 }, "8.");
    try expectFmt("    0.13", .{ .num = 0.125 }, "8.2");
    // A corrected sum of squares computed one ulp below 46.69674375.
    const css: f64 = @bitCast(@as(u64, 0x4047592EE631F8A0));
    try expectFmt("46.6967438", .{ .num = css }, "best10.");
    try expectFmt("  46.6967438", .{ .num = css }, "12.7");
    // The tolerance is (4/3)·2^-52 of the rounded magnitude. With no decimals
    // SAS switches between 1535.5 and 1536.5, two ulps below each.
    const below = struct {
        fn f(x: f64, ulps: u64) f64 {
            return @bitCast(@as(u64, @bitCast(x)) - ulps);
        }
    }.f;
    try expectFmt("    1537", .{ .num = below(1536.5, 2) }, "8.");
    try expectFmt("    1535", .{ .num = below(1535.5, 2) }, "8.");
    try expectFmt("    1536", .{ .num = below(1535.5, 1) }, "8.");
    try expectFmt("    1536", .{ .num = below(1536.5, 3) }, "8.");
    try expectFmt("       1", .{ .num = below(0.5, 5) }, "8.");
    try expectFmt("       0", .{ .num = below(0.5, 6) }, "8.");
    try expectFmt("12345679", .{ .num = below(12345678.5, 1) }, "8.");
    try expectFmt("12345678", .{ .num = below(12345678.5, 2) }, "8.");
}

test "BUG-best8small: BEST prints fixed notation down to 1e-5 (SAS 9.4 M9)" {
    try expectFmt("0.000627", .{ .num = 0.000627333 }, "best8.");
    try expectFmt("0.000063", .{ .num = 0.0000627333 }, "best8.");
    try expectFmt("6.273E-6", .{ .num = 0.00000627333 }, "best8.");
    try expectFmt("0.000012", .{ .num = 0.000012345 }, "best8.");
    try expectFmt("0.0000987654", .{ .num = 0.00009876543 }, "best12.");
    try expectFmt("   1.2345E-7", .{ .num = 1.2345e-7 }, "best12.");
    try expectFmt("   0.001", .{ .num = 0.000999996 }, "best8.");
    try expectFmt("     -0.0001", .{ .num = -0.0000999996 }, "best12.");
    try expectFmt(" -9.99996E-6", .{ .num = -0.00000999996 }, "best12.");
    try expectFmt("0.00001", .{ .num = 0.000012345678901234 }, "best7.");
    try expectFmt("0.0001", .{ .num = 0.00012345678901234 }, "best6.");
    try expectFmt(" 0.0000123456789", .{ .num = 0.000012345678901234 }, "best16.");
    try expectFmt("       5E-11", .{ .num = 5e-11 }, "best12.");
}

test "BUG-bestnarrow: BEST1.-BEST9. as SAS 9.4 M9 prints them" {
    // Every text is SAS output (14,292 pairs compared).
    const C = struct { v: f64, f: []const u8, t: []const u8 };
    const cases = [_]C{
        // integer mantissa when fewer than four columns are left for it
        .{ .v = 1.2345678e-11, .f = "best8.", .t = "1.23E-11" },
        .{ .v = 1.2345678e-11, .f = "best7.", .t = "123E-13" },
        .{ .v = 1.2345678e-11, .f = "best6.", .t = "12E-12" },
        .{ .v = 1.2345678e-11, .f = "best5.", .t = "1E-11" },
        .{ .v = -1.2345678e-11, .f = "best8.", .t = "-123E-13" },
        .{ .v = -1.2345678e-100, .f = "best9.", .t = "-123E-102" },
        .{ .v = 4.5e-11, .f = "best7.", .t = " 45E-12" },
        .{ .v = 3.14159265358979e-9, .f = "best6.", .t = "31E-10" },
        .{ .v = 3.14159265358979e-8, .f = "best6.", .t = " 31E-9" },
        .{ .v = 1.2345678e10, .f = "best6.", .t = " 123E8" },
        .{ .v = 1.2345678e11, .f = "best5.", .t = "123E9" },
        .{ .v = 1.2345678e12, .f = "best6.", .t = "1235E9" },
        .{ .v = 4.5e12, .f = "best6.", .t = " 45E11" },
        .{ .v = 1.2345678e100, .f = "best5.", .t = "12E99" },
        .{ .v = 9.96e-5, .f = "best5.", .t = " 1E-4" },
        .{ .v = 12345.678, .f = "best4.", .t = "12E3" },
        .{ .v = 1234.5678, .f = "best3.", .t = "1E3" },
        .{ .v = 9999.96, .f = "best4.", .t = " 1E4" },
        // fixed or E below 1 follows the binary exponent
        .{ .v = 6e-5, .f = "best6.", .t = "  6E-5" },
        .{ .v = 6.27333e-5, .f = "best6.", .t = "0.0001" },
        .{ .v = 9e-5, .f = "best6.", .t = "0.0001" },
        .{ .v = 5.5e-5, .f = "best6.", .t = " 55E-6" },
        .{ .v = 0.00095, .f = "best5.", .t = "95E-5" },
        .{ .v = 0.000994, .f = "best5.", .t = "0.001" },
        .{ .v = 9.5e-6, .f = "best7.", .t = " 9.5E-6" },
        // fewer than five columns: no E notation below 1
        .{ .v = 0.012345678, .f = "best3.", .t = ".01" },
        .{ .v = 0.12345678, .f = "best2.", .t = ".1" },
        .{ .v = 0.1, .f = "best3.", .t = "0.1" },
        .{ .v = 0.045, .f = "best3.", .t = ".05" },
        .{ .v = 0.95, .f = "best2.", .t = " 1" },
        .{ .v = 0.0012345678, .f = "best4.", .t = "   0" },
        .{ .v = -0.12345678, .f = "best4.", .t = "-.12" },
        .{ .v = -0.12345678, .f = "best3.", .t = "-.1" },
        .{ .v = -0.0012345678, .f = "best5.", .t = "   -0" },
        .{ .v = -0.0012345678, .f = "best4.", .t = "   0" },
        .{ .v = -0.0012345678, .f = "best2.", .t = "-0" },
        .{ .v = -0.45, .f = "best1.", .t = "0" },
        // nothing fits
        .{ .v = 1e-100, .f = "best5.", .t = "*****" },
        .{ .v = -1.2345678, .f = "best1.", .t = "*" },
        .{ .v = 9.99996, .f = "best1.", .t = "*" },
        .{ .v = 123.45678, .f = "best2.", .t = "**" },
        .{ .v = -1234.5678, .f = "best3.", .t = "***" },
    };
    for (cases) |c| try expectFmt(c.t, .{ .num = c.v }, c.f);
}

test "HEX16. informat reads the floating-point representation" {
    // SAS 9.4 M9: input('3FC3333333333333', hex16.) = 0.15; shorter widths
    // stay integers (hex4. on 000F = 15).
    try t.expectEqual(@as(f64, 0.15), readNumeric("hex16.", "3FC3333333333333").num);
    try t.expectEqual(@as(f64, 46.69674375), readNumeric("hex16.", "4047592EE631F8A1").num);
    try t.expectEqual(@as(f64, 15), readNumeric("hex4.", "000F").num);
}

test "numeric w.d: rounding, right-justify, sign, missing" {
    try expectFmt("    3.14", .{ .num = 3.14159 }, "8.2");
    try expectFmt("   42", .{ .num = 42 }, "5.");
    try expectFmt("    -3.5", .{ .num = -3.5 }, "8.1");
    try expectFmt("3", .{ .num = 2.6 }, "1."); // overflow-narrow → natural text
    try expectFmt("     .  ", .{ .num = std.math.nan(f64) }, "8.2"); // missing sits at the decimal point (GAP-missingalign)
    try expectFmt("       .", .{ .num = std.math.nan(f64) }, "8."); // right-justified without decimals
    try expectFmt("   .        ", .{ .num = std.math.nan(f64) }, "12.8");
    try expectFmt("       A  ", .{ .num = Value.specialMissing('A').num }, "comma10.2");
    try expectFmt("     .  ", .{ .num = std.math.nan(f64) }, "z8.2");
    try expectFmt("   .    ", .{ .num = std.math.nan(f64) }, "percent8.2");
    try expectFmt("     .  ", .{ .num = std.math.nan(f64) }, "percent8.");
    try expectFmt("      .   ", .{ .num = std.math.nan(f64) }, "negparen10.2");
    try expectFmt("       .  ", .{ .num = std.math.nan(f64) }, "commax10.2");
    // char under a numeric spec renders the raw text (loud now —
    // NOTE-fmtnumoncharcoerce; the loud path is asserted in its own test below)
    {
        var arena = std.heap.ArenaAllocator.init(t.allocator);
        defer arena.deinit();
        g_fmt_error = false;
        try t.expectEqualStrings("15", try apply(arena.allocator(), .{ .str = "15" }, "2."));
        g_fmt_error = false; // reset module state for other tests
    }
}

test "NOTE-fmtnumoncharcoerce: a numeric format on a CHAR value fails loud, renders raw (mirror of BUG-charfmtonnum)" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    // Controls: numeric format on numeric, `$` format on char — no error.
    g_nofmterr = false;
    g_fmt_error = false;
    _ = try apply(a, .{ .num = 42 }, "8.2");
    _ = try apply(a, .{ .str = "hi" }, "$5.");
    try t.expect(!formatErrored());

    // 'abc' under 8.2 used to render `.` — the value DESTROYED with exit 0.
    // Now: loud error (captured in a test build, TEST-quietnoise) + raw text.
    g_test_last_err = "";
    const out = try apply(a, .{ .str = "abc" }, "8.2");
    try t.expect(formatErrored());
    try t.expect(std.mem.indexOf(u8, g_test_last_err, "The numeric format 8.2 cannot be used with a character value.") != null);
    try t.expectEqualStrings("abc     ", out); // fallback raw render, left-justified in w=8

    // A char-typed USER format referenced $-lessly is NOT a mismatch (SAS
    // matches by name + value type, QA-charfmtnodollar): no error from the
    // statement-level specIsChar either.
    try t.expect(!specIsChar("8.2"));
    try t.expect(specIsChar("$8."));

    // `options nofmterr` suppresses it like the other format errors.
    g_fmt_error = false;
    g_nofmterr = true;
    _ = try apply(a, .{ .str = "abc" }, "8.2");
    try t.expect(!formatErrored());

    g_nofmterr = false;
    g_fmt_error = false; // reset module state for other tests
}

test "BUG-fmtwidth: numeric output is fit to width w (reduce d, drop sep, BEST/E, *)" {
    try expectFmt("1234.6", .{ .num = 1234.567 }, "6.2"); // 1234.57 won't fit → drop a decimal
    try expectFmt("1.23", .{ .num = 1.23456 }, "4.3"); // 1.235 → 1.23
    try expectFmt("$1000000", .{ .num = 1000000 }, "dollar8."); // $1,000,000 → drop commas, keep $
    try expectFmt("1.23E6", .{ .num = 1234567 }, "comma6."); // drop commas → still 7 → BEST/E
    try expectFmt("123E3", .{ .num = 123456 }, "5."); // no decimals to drop → BEST/E fills the field (SAS 9.4: 123E3, BUG-bestnarrow)
    try expectFmt("**", .{ .num = 123456 }, "2."); // nothing fits → asterisks
    try expectFmt(" 12.50", .{ .num = 12.5 }, "6.2"); // already fits → unchanged (no regression)
    try expectFmt("-1235", .{ .num = -1234.5 }, "5."); // sign kept, rounds to fit
}

test "char $w.: pad and truncate" {
    try expectFmt("hi   ", .{ .str = "hi" }, "$5.");
    try expectFmt("too", .{ .str = "toolong" }, "$3."); // truncated
}

test "BUG-charfmtonnum: a $ (char) format on a NUMERIC value fails loud (D-002)" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    // $ on char and a numeric format on numeric: no error (no false positive).
    g_nofmterr = false;
    g_fmt_error = false;
    _ = try apply(a, .{ .str = "hi" }, "$5.");
    _ = try apply(a, .{ .num = 42 }, "8.2");
    try t.expect(!formatErrored());

    // A KNOWN char format on a numeric value: loud error (captured in a test
    // build, TEST-quietnoise), then the raw value still renders (fallback).
    g_test_last_err = "";
    const out = try apply(a, .{ .num = 42 }, "$upcase5.");
    try t.expect(formatErrored());
    try t.expect(std.mem.indexOf(u8, g_test_last_err, "$upcase5.") != null);
    try t.expectEqualStrings("42   ", out); // fallback raw render

    // `options nofmterr` suppresses it like the other format errors.
    g_fmt_error = false;
    g_nofmterr = true;
    _ = try apply(a, .{ .num = 42 }, "$5.");
    try t.expect(!formatErrored());

    g_nofmterr = false;
    g_fmt_error = false; // reset module state for other tests
}

test "COMMAw.d: thousands separators" {
    try expectFmt("   1,234,567", .{ .num = 1234567 }, "COMMA12.");
    try expectFmt("  1,234.50", .{ .num = 1234.5 }, "comma10.2");
    try expectFmt("123", .{ .num = 123 }, "comma3."); // no separator under 1000
}

test "BUG-fmtxnlneg: COMMAX/DOLLARX (European) / NEGPAREN / NLNUM" {
    // COMMAX: `.`=thousands, `,`=decimal
    try expectFmt("   1.234.567,89", .{ .num = 1234567.89 }, "commax15.2");
    // DOLLARX: COMMAX with a leading `$`
    try expectFmt("  $1.234.567,89", .{ .num = 1234567.89 }, "dollarx15.2");
    // NEGPAREN: negatives in parens; positives reserve the close-paren column
    try expectFmt("   (1,234)", .{ .num = -1234 }, "negparen10.");
    try expectFmt(" (1,234,567.89)", .{ .num = -1234567.89 }, "negparen15.2");
    try expectFmt("  1,234,567.89 ", .{ .num = 1234567.89 }, "negparen15.2"); // positive reserves last col
    // NLNUM: en_US grouping, like COMMA
    try expectFmt("   1,234,567.89", .{ .num = 1234567.89 }, "nlnum15.2");
}

test "DATEw.: SAS day → ddMMMyy(yy)" {
    try expectFmt("01JAN1960", .{ .num = 0 }, "DATE9."); // epoch
    try expectFmt("01JAN2000", .{ .num = 14610 }, "date9.");
    try expectFmt("01JAN60", .{ .num = 0 }, "date7."); // 2-digit year
    try expectFmt("15JAN1960", .{ .num = 14 }, "DATE9.");
    // SAS 9.4 M9: a five-digit year is asterisks in the year field, and a day past
    // 31DEC20000 fills the whole field (no @intFromFloat/@intCast panic)
    try expectFmt("17JUL****", .{ .num = 5000000 }, "date9.");
    try expectFmt("*********", .{ .num = 7000000 }, "date9.");
    try expectFmt("*********", .{ .num = 1e300 }, "date9.");
    // BUG-putdate11: w≥10 → hyphenated dd-MMM-yy(yy); 21989 = mdy(3,15,2020)
    try expectFmt("15-MAR-2020", .{ .num = 21989 }, "date11.");
    try expectFmt(" 15MAR2020", .{ .num = 21989 }, "date10."); // 4-digit year, right-justified (SAS 9.4)
    try expectFmt("15MAR2020", .{ .num = 21989 }, "date9."); // non-hyphen neighbors intact
    try expectFmt("15MAR20", .{ .num = 21989 }, "date7.");
}

test "MMDDYYw.: SAS day → mm/dd/yy(yy)" {
    try expectFmt("01/01/1960", .{ .num = 0 }, "MMDDYY10.");
    try expectFmt("01/01/60", .{ .num = 0 }, "mmddyy8."); // 2-digit year
    try expectFmt("01/15/1960", .{ .num = 14 }, "mmddyy10.");
}

test "DATEAMPMw.d/TIMEAMPMw.d fractions and MMDDYYx/DDMMYYx ladders (BUG-ampmfraction)" {
    // 15JUN2020:09:05:10 = 1907831110; 15JUN2020:23:59:59.6 = 1907884799.6
    try expectFmt("15JUN20:09:05:10.00 AM", .{ .num = 1907831110 }, "dateampm22.2");
    try expectFmt("15JUN20:09:05:10. AM", .{ .num = 1907831110 }, "dateampm20.2");
    try expectFmt("15JUN20:12:00:00 PM", .{ .num = 1907884799.6 }, "dateampm19.1");
    try expectFmt("15JUN20:11:59:59. PM", .{ .num = 1907884799.6 }, "dateampm20.1");
    try expectFmt(" 12:00:00 PM", .{ .num = 86399.6 }, "timeampm12.1");
    try expectFmt("11:59:59.6 PM", .{ .num = 86399.6 }, "timeampm13.1");
    try expectFmt("13:00:00.0 PM", .{ .num = 46799.96 }, "timeampm13.2");
    try expectFmt("9:05:10.5 AM", .{ .num = 32710.456 }, "timeampm12.3");
    try expectFmt(" 9:05:10 AM", .{ .num = 32710.456 }, "timeampm11.2");
    // 22100 = 04JUL2020
    try expectFmt("07 04", .{ .num = 22100 }, "mmddyyb5.");
    try expectFmt(" 0704", .{ .num = 22100 }, "mmddyyn5.");
    try expectFmt("07042020", .{ .num = 22100 }, "mmddyyn8.");
    try expectFmt(" 07:04:20", .{ .num = 22100 }, "mmddyyc9.");
    try expectFmt("04.07.2020", .{ .num = 22100 }, "ddmmyyp10.");
    try expectFmt("04/07/20", .{ .num = 22100 }, "ddmmyys.");
    try expectFmt(" 040720", .{ .num = 22100 }, "ddmmyyd7.");
}

test "DDMMYY/YYMMDD/TIME/WORDDATE date pictures" {
    // 22100 = mdy(7, 4, 2020) = 04JUL2020
    try expectFmt("04/07/2020", .{ .num = 22100 }, "ddmmyy10.");
    try expectFmt("04/07/20", .{ .num = 22100 }, "ddmmyy8."); // 2-digit year
    try expectFmt("2020-07-04", .{ .num = 22100 }, "yymmdd10.");
    try expectFmt("20-07-04", .{ .num = 22100 }, "yymmdd8.");
    try expectFmt("      July 4, 2020", .{ .num = 22100 }, "worddate."); // default 18, right-justified (BUG-fmtdefwidth-date)
    // YYMMDDxw. family (BUG-sysfuncformat) — 22100 = 04JUL2020
    try expectFmt("20200704", .{ .num = 22100 }, "yymmddn8.");
    try expectFmt("20200704", .{ .num = 22100 }, "yymmddn."); // default 8, 4-digit year
    try expectFmt("200704", .{ .num = 22100 }, "yymmddn6."); // 2-digit year, no sep
    try expectFmt("2020/07/04", .{ .num = 22100 }, "yymmdds10.");
    try expectFmt("20:07:04", .{ .num = 22100 }, "yymmddc8."); // 2-digit at w=8
    try expectFmt("2020.07.04", .{ .num = 22100 }, "yymmddp10.");
    try expectFmt("2020 07 04", .{ .num = 22100 }, "yymmddb10.");
    try expectFmt("2020-07-04", .{ .num = 22100 }, "yymmddd10.");
    // 45045 s = 12:30:45
    try expectFmt("12:30:45", .{ .num = 45045 }, "time8.");
    try expectFmt(" 1:00:05", .{ .num = 3605 }, "time8."); // SAS blank-pads a single-digit hour (BUG-timezeropad), not "01:00:05"
    try expectFmt("       .", .{ .num = std.math.nan(f64) }, "time8."); // missing
}

test "BUG-datefmtcluster: WEEKDATE / NLDATE write formats (July 4 2020 is a Saturday)" {
    try expectFmt("       Saturday, July 4, 2020", .{ .num = 22100 }, "weekdate."); // default 29, right-justified (BUG-fmtdefwidth-date)
    try expectFmt("    Saturday, Jul 4, 2020", .{ .num = 22100 }, "weekdate25."); // w23-28 rung: abbreviated month
    try expectFmt("Sat", .{ .num = 22100 }, "weekdate3."); // narrow → day abbreviation
    try expectFmt("July 04, 2020       ", .{ .num = 22100 }, "nldate."); // en_US: 2-digit day, left-justified in the default 20
    try expectFmt("                            .", .{ .num = std.math.nan(f64) }, "weekdate."); // missing → "." right-justified in 29
}

test "BUG-datefmtcluster: the rest of the date write-family (d=21930 = Thu 16JAN2020)" {
    const d: Value = .{ .num = 21930 };
    try expectFmt("    Thursday, 16 January 2020", d, "weekdatx."); // default 29
    try expectFmt("   16 January 2020", d, "worddatx."); // default 18
    try expectFmt("20016", d, "julian5.");
    try expectFmt("20016", d, "julian."); // width-less → default 5, yyddd (BUG-fmtdefwidth-date)
    try expectFmt("2020016", d, "julian7.");
    try expectFmt("1", d, "qtr."); // quarter number
    try expectFmt("  I", d, "qtrr."); // roman quarter, default width 3
    try expectFmt("2020Q1", d, "yyq6.");
    try expectFmt("2020:1", d, "yyqc6.");
    try expectFmt("5", d, "weekday1."); // Thursday = 5 (1=Sunday)
    try expectFmt(" 1", d, "month2."); // month 1, right-justified in 2
    try expectFmt("16", d, "day2.");
    try expectFmt("202001", d, "yymmn6.");
}

test "GAP-fmtyymm: YYMMw./MMYYw. + separator variants (21975 = 01MAR2020)" {
    const d = Value{ .num = 21975 };
    try expectFmt("2020M03", d, "yymm7."); // default width, 4-digit year, 'M' separator
    try expectFmt("2020M03", d, "yymm."); // w=0 → default 7
    try expectFmt("20M03", d, "yymm5."); // narrow → 2-digit year
    try expectFmt("03M2020", d, "mmyy7.");
    try expectFmt("03M20", d, "mmyy5.");
    // separator variants: C=':' D='-' P='.' S='/' N=none
    try expectFmt("2020:03", d, "yymmc7.");
    try expectFmt("2020-03", d, "yymmd7.");
    try expectFmt("2020.03", d, "yymmp7.");
    try expectFmt("2020/03", d, "yymms7.");
    try expectFmt("03/2020", d, "mmyys7.");
    try expectFmt("032020", d, "mmyyn6."); // no separator → 4-digit year fits at w=6
    try expectFmt("      .", .{ .num = std.math.nan(f64) }, "yymm7."); // missing → right-justified "."
}

test "DOLLARw.d: `$` + thousands separators" {
    try expectFmt("  $12,345.68", .{ .num = 12345.678 }, "dollar12.2");
    try expectFmt("    12,345.7", .{ .num = 12345.678 }, "comma12.1");
    try expectFmt("     -3.14", .{ .num = -3.14159 }, "10.2"); // negative right-justified
}

test "Zw.d: zero-padded, sign-aware" {
    try expectFmt("00042", .{ .num = 42 }, "z5."); // formats_z_percent.sas
    try expectFmt("007", .{ .num = 7 }, "z3.");
    try expectFmt("-0003.50", .{ .num = -3.5 }, "z8.2"); // minus stays leftmost
    try expectFmt("008.50", .{ .num = 8.5 }, "z6.2");
}

test "PERCENTw.d: ×100, trailing %, parens for negatives" {
    // one column each for `(` and `)` (blank when positive) — live SAS 9.4
    try expectFmt("   7.5% ", .{ .num = 0.075 }, "percent8.1"); // formats_z_percent.sas
    try expectFmt(" 50% ", .{ .num = 0.5 }, "percent5."); // no decimals
    try expectFmt("(  5.0%)", .{ .num = -0.05 }, "percent8.1"); // negative → parens
}

test "GAP-fmtdefwidth-num: omitted width → SAS default 6, right-justified" {
    try expectFmt("  50% ", .{ .num = 0.5 }, "percent."); // PERCENT default w=6
    try expectFmt("( 50%)", .{ .num = -0.5 }, "percent."); // negative → parens, still 6
    try expectFmt(" 1,235", .{ .num = 1235 }, "comma."); // COMMA default w=6
    try expectFmt("  $100", .{ .num = 100 }, "dollar."); // DOLLAR default w=6
    try expectFmt(" 1,235", .{ .num = 1235 }, "negparen."); // (1,235) does not fit → COMMA6. (SAS 9.4)
    try expectFmt("  (12)", .{ .num = -12 }, "negparen.");
    try expectFmt(" 1.235", .{ .num = 1235 }, "commax."); // COMMAX default w=6
    try expectFmt("     .", .{ .num = std.math.nan(f64) }, "comma."); // missing right-justified
    // explicit widths are byte-identical (untouched by the default)
    try expectFmt("   7.5% ", .{ .num = 0.075 }, "percent8.1");
    try expectFmt("  1,234.50", .{ .num = 1234.5 }, "comma10.2");
    // too wide for the parens → COMMA6., never overflow (SAS 9.4: 1.23E7)
    try expectFmt("1.23E7", .{ .num = 12345678 }, "negparen.");
}

test "parseSpec pieces" {
    const s = parseSpec("COMMA10.2");
    try t.expectEqualStrings("COMMA", s.name);
    try t.expectEqual(@as(usize, 10), s.w);
    try t.expectEqual(@as(usize, 2), s.d);
    try t.expect(parseSpec("$8.").is_char);
}

test "parseSpec: digit-carrying names split at the TRAILING digit run (QA-e8601put)" {
    // E8601DT19. is name E8601DT + w 19 — the old letters-only scan yielded
    // name "e" + w 8601 = the Ew. scientific format, silently wrong output.
    const iso = parseSpec("e8601dt19.");
    try t.expectEqualStrings("e8601dt", iso.name);
    try t.expectEqual(@as(usize, 19), iso.w);
    // names ending in letters split exactly as before
    const ymd = parseSpec("yymmdd10.");
    try t.expectEqualStrings("yymmdd", ymd.name);
    try t.expectEqual(@as(usize, 10), ymd.w);
    // Ew. itself still reachable
    const e = parseSpec("e12.");
    try t.expectEqualStrings("e", e.name);
    try t.expectEqual(@as(usize, 12), e.w);
    // underscore CNTLIN names keep the whole name, no width.
    const u = parseSpec("FMT_NAME_WITH_UNDERSCORES.");
    try t.expectEqualStrings("FMT_NAME_WITH_UNDERSCORES", u.name);
    try t.expectEqual(@as(usize, 0), u.w);
    // plain w.d unchanged
    const p = parseSpec("8.2");
    try t.expectEqualStrings("", p.name);
    try t.expectEqual(@as(usize, 8), p.w);
    try t.expectEqual(@as(usize, 2), p.d);
}

test "E8601DA/E8601DT write side renders ISO 8601 (QA-e8601put)" {
    // 28MAR2019 = SAS day 21636; datetime = 21636*86400 = 1869350400
    try expectFmt("2019-03-28", .{ .num = 21636 }, "e8601da10.");
    try expectFmt("2019-03-28T00:00:00", .{ .num = 1869350400 }, "e8601dt19.");
    // 25DEC2024 10:30:00 = 2050741800 (same anchor as the DATETIME cluster test)
    try expectFmt("2024-12-25T10:30:00", .{ .num = 2050741800 }, "e8601dt19.");
    try expectFmt("                  .", Value.missing, "e8601dt19."); // missing → dot, right-justified in w=19
}

test "E8601DTw. honors its width: w=16 omits the seconds, w>19 right-justifies (GH#2 + GH#11)" {
    // Formats and Informats Reference pp.200-201: w Default 19, Range 16-26.
    // Padding side is RUNTIME-verified, not doc metadata (GH#11
    // ISS-e8601rightalign): every padded width right-justifies — LEADING
    // blanks; the entry's `Alignment: Left` header field is not oracle (D-025).
    // 16JAN2025:13:53:45 = SAS day 23757 × 86400 + 50025.
    const dt: f64 = 23757 * 86400 + 50025;
    // w=16: "SAS assumes that the value for seconds is 0 and omits them from
    // the output" (p.200 note) — the field is exactly the 16-char form.
    try expectFmt("2025-01-16T13:53", .{ .num = dt }, "e8601dt16.");
    // 17-18 can't hold the whole `:ss` (3 columns) and a component never
    // renders partially, so they take the same seconds-less rung, right-
    // justified into the wider field (needs-oracle: real SAS unprobed for
    // 17/18 — the body ladder interpolates the doc's w=16 note).
    try expectFmt(" 2025-01-16T13:53", .{ .num = dt }, "e8601dt17.");
    try expectFmt("  2025-01-16T13:53", .{ .num = dt }, "e8601dt18.");
    // default 19 and explicit 19 are the full form, exactly filling the field
    try expectFmt("2025-01-16T13:53:45", .{ .num = dt }, "e8601dt19.");
    try expectFmt("2025-01-16T13:53:45", .{ .num = dt }, "e8601dt.");
    // 20-26: real SAS right-justifies — blank-pad the LEFT (GH#11; the GH#2
    // fix had these trailing under the doc's Alignment: Left metadata)
    try expectFmt(" 2025-01-16T13:53:45", .{ .num = dt }, "e8601dt20.");
    try expectFmt("       2025-01-16T13:53:45", .{ .num = dt }, "e8601dt26.");
    // the seconds-less forms read seconds as 00, so a 16-written field
    // round-trips through the informat back to :00
    try expectFmt("2025-01-16T13:53:00", .{ .num = readNumeric("e8601dt16.", "2025-01-16T13:53:45").num }, "e8601dt19.");
}

test "E8601DTw. stored value: w>19 leading blanks keep length() at w (GH#11 ISS-e8601rightalign)" {
    // The issue's probe value: '16JAN2025:13:53:00'dt = day 23757 × 86400
    // + 13:53:00. Real SAS 9.4 stores f26 = "       2025-01-16T13:53:00" —
    // 7 LEADING blanks — because length() returns the position of the last
    // non-blank: only leading padding pins length()=w; the GH#2 left-justify
    // collapsed every w>19 length() to 19 (the regression's fingerprint).
    const dt: f64 = 23757 * 86400 + 13 * 3600 + 53 * 60;
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_]usize{ 20, 26 }) |w| {
        var buf: [16]u8 = undefined;
        const spec = try std.fmt.bufPrint(&buf, "e8601dt{d}.", .{w});
        const stored = try apply(a, .{ .num = dt }, spec);
        try t.expectEqual(w, stored.len); // full width stored
        for (stored[0 .. w - 19]) |c| try t.expect(c == ' '); // padding is LEADING
        try t.expectEqualStrings("2025-01-16T13:53:00", std.mem.trim(u8, stored, " ")); // length() = w, not 19
        try t.expect(stored[0] == ' '); // blank INSIDE the $quote discriminator
    }
    // w=16 behavior UNCHANGED from GH#2 — verified correct against real SAS
    // (seconds omitted, field exactly 16, alignment unobservable)
    try expectFmt("2025-01-16T13:53", .{ .num = dt }, "e8601dt16.");
}

test "BUG-8601dparam: ISO DT/TM write formats render fractional seconds" {
    // 15SEP2018:14:52:22.125 = 1852642342.125; 14:52:22.125 = 53542.125.
    // SAS 9.4: extended E8601 formats use `.fff`, BASIC B8601 formats append
    // packed fraction digits. E8601DZ is tested separately below.
    const dt: f64 = 1852642342.125;
    const tm: f64 = 53542.125;

    try expectFmt("  2018-09-15T14:52:22.125", .{ .num = dt }, "e8601dt25.3");
    try expectFmt("2018-09-15T14:52:22.125", .{ .num = dt }, "e8601dt23.3");
    try expectFmt("2018-09-15T14:52:22.13", .{ .num = dt }, "e8601dt22.3");
    try expectFmt("2018-09-15T14:52:22.125000", .{ .num = dt }, "e8601dt26.6");
    try expectFmt("14:52:22.125", .{ .num = tm }, "e8601tm12.3");
    try expectFmt("14:52:22.13", .{ .num = tm }, "e8601tm11.3");

    try expectFmt("    20180915T145222125", .{ .num = dt }, "b8601dt22.3");
    try expectFmt("20180915T145222125", .{ .num = dt }, "b8601dt18.3");
    try expectFmt("20180915T14522213", .{ .num = dt }, "b8601dt17.3");
    try expectFmt(" 145222125", .{ .num = tm }, "b8601tm10.3");
    try expectFmt("145222125", .{ .num = tm }, "b8601tm9.3");
    try expectFmt("14522213", .{ .num = tm }, "b8601tm8.3");

    try expectFmt(" 2018-09-15T14:52:22.125+00:00", .{ .num = dt }, "e8601dz30.3");

    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    g_fmt_error = false;
    g_nofmterr = false;
    for ([_][]const u8{ "e8601dt25.7", "e8601tm15.7", "b8601dt22.7", "b8601tm12.7" }) |spec| {
        g_test_last_err = "";
        _ = try apply(a, .{ .num = dt }, spec);
        try t.expect(formatErrored());
        try t.expect(std.mem.indexOf(u8, g_test_last_err, "Decimal specified for format") != null);
        try t.expect(std.mem.indexOf(u8, g_test_last_err, "0-6") != null);
        g_fmt_error = false;
    }
}

test "BUG-8601fracfit: ISO DT/TM precision is limited by remaining width" {
    const dt: f64 = 1852642342.125;
    const tm: f64 = 53542.125;
    try expectFmt("2018-09-15T14:52:22.1", .{ .num = dt }, "e8601dt21.3");
    try expectFmt(" 2018-09-15T14:52:22", .{ .num = dt }, "e8601dt20.2");
    try expectFmt("20180915T1452221", .{ .num = dt }, "b8601dt16.3");
    try expectFmt("20180915T145222", .{ .num = dt }, "b8601dt15.3");
    try expectFmt("14:52:22.1", .{ .num = tm }, "e8601tm10.2");
    try expectFmt("14:52:22.125", .{ .num = tm }, "e8601tm12.4");
    try expectFmt("14:52:22", .{ .num = tm }, "e8601tm8.3");
    try expectFmt("1452221", .{ .num = tm }, "b8601tm7.3");
    try expectFmt("145222", .{ .num = tm }, "b8601tm6.3");
    try expectFmt("14:52:23.0", .{ .num = 53542.999 }, "e8601tm10.3");
    try expectFmt("1452230", .{ .num = 53542.999 }, "b8601tm7.3");
}

test "BUG-8601dzfrac: E8601DZ keeps fractional seconds on both offset rungs" {
    const dt: f64 = 1852642342.125;
    try expectFmt(" 2018-09-15T14:52:22.125+00:00", .{ .num = dt }, "e8601dz30.3");
    try expectFmt("  2018-09-15T14:52:22.125Z", .{ .num = dt }, "e8601dz26.3");
    try expectFmt(" 2018-09-15T14:52:22+00:00", .{ .num = dt }, "e8601dz26.");

    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    g_fmt_error = false;
    g_nofmterr = false;
    g_test_last_err = "";
    _ = try apply(arena.allocator(), .{ .num = dt }, "e8601dz30.7");
    try t.expect(formatErrored());
    try t.expect(std.mem.indexOf(u8, g_test_last_err, "0-6") != null);
    g_fmt_error = false;
}

test "E8601DTw. width outside 16-26 fails LOUD (GH#2, SAS 29-185)" {
    // Formats Reference pp.200-201 Range 16-26; SAS: `ERROR 29-185: Width
    // specified for format E8601DT is invalid.` — a user-program error, so the
    // rc 1 class (g_fmt_error), never the unsupported-feature rc 2. The global
    // checkWidth cap (32) alone silently accepted 10/15/27. Asserted via the
    // CAPTURED reporter (TEST-quietnoise) — no aborting process here.
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    g_fmt_error = false;
    g_nofmterr = false;
    for ([_][]const u8{ "e8601dt10.", "e8601dt15.", "e8601dt27." }) |spec| {
        g_test_last_err = "";
        _ = try apply(a, .{ .num = 2052654825 }, spec); // loud-then-render: output still lands
        try t.expect(formatErrored());
        try t.expect(std.mem.indexOf(u8, g_test_last_err, "Width specified for format") != null);
        try t.expect(std.mem.indexOf(u8, g_test_last_err, spec) != null);
        try t.expect(std.mem.indexOf(u8, g_test_last_err, "16-26") != null);
        g_fmt_error = false; // clear between candidates
    }
    // width-less and in-range never report
    g_test_last_err = "";
    _ = try apply(a, .{ .num = 2052654825 }, "e8601dt.");
    try t.expect(!formatErrored());
    _ = try apply(a, .{ .num = 2052654825 }, "e8601dt26.");
    try t.expect(!formatErrored());
    g_fmt_error = false; // reset module state for other tests
}

test "BUG-8601widths: ISO date/time width ranges fail loud on format and informat sides" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    g_fmt_error = false;
    g_nofmterr = false;
    for ([_]struct { spec: []const u8, range: []const u8 }{
        .{ .spec = "e8601da5.", .range = "must be 10" },
        .{ .spec = "e8601da12.", .range = "must be 10" },
        .{ .spec = "e8601dn12.", .range = "must be 10" },
        .{ .spec = "e8601tm7.", .range = "8-15" },
        .{ .spec = "e8601tm16.", .range = "8-15" },
        .{ .spec = "b8601da7.", .range = "8-10" },
        .{ .spec = "b8601da11.", .range = "8-10" },
        .{ .spec = "b8601dn7.", .range = "8-10" },
        .{ .spec = "b8601dn11.", .range = "8-10" },
        .{ .spec = "b8601dt14.", .range = "15-26" },
        .{ .spec = "b8601dt27.", .range = "15-26" },
        .{ .spec = "b8601dz19.", .range = "20-35" },
        .{ .spec = "b8601dz36.", .range = "maximum 35" },
        .{ .spec = "b8601tm5.", .range = "6-15" },
        .{ .spec = "b8601tm16.", .range = "6-15" },
    }) |bad| {
        g_test_last_err = "";
        _ = try apply(a, .{ .num = 1909490706 }, bad.spec);
        try t.expect(formatErrored());
        try t.expect(std.mem.indexOf(u8, g_test_last_err, "Width specified for format") != null);
        try t.expect(std.mem.indexOf(u8, g_test_last_err, bad.spec) != null);
        try t.expect(std.mem.indexOf(u8, g_test_last_err, bad.range) != null);
        g_fmt_error = false;
    }

    for ([_]struct { spec: []const u8, field: []const u8, range: []const u8 }{
        .{ .spec = "e8601da12.", .field = "2020-07-04", .range = "must be 10" },
        .{ .spec = "e8601tm7.", .field = "14:05:06", .range = "8-15" },
        .{ .spec = "e8601tm16.", .field = "14:05:06", .range = "8-15" },
        .{ .spec = "b8601dn7.", .field = "20200704", .range = "8-10" },
        .{ .spec = "b8601dn11.", .field = "20200704", .range = "8-10" },
        .{ .spec = "b8601dt13.", .field = "20200704T140506", .range = "14-26" },
        .{ .spec = "b8601dt27.", .field = "20200704T140506", .range = "14-26" },
        .{ .spec = "b8601dz14.", .field = "20200704T140506Z", .range = "15-26" },
        .{ .spec = "b8601dz27.", .field = "20200704T140506Z", .range = "15-26" },
        .{ .spec = "b8601tm5.", .field = "140506", .range = "6-15" },
        .{ .spec = "b8601tm16.", .field = "140506", .range = "6-15" },
    }) |bad| {
        g_test_last_err = "";
        _ = readNumeric(bad.spec, bad.field);
        try t.expect(formatErrored());
        try t.expect(std.mem.indexOf(u8, g_test_last_err, "Width specified for format") != null);
        try t.expect(std.mem.indexOf(u8, g_test_last_err, bad.spec) != null);
        try t.expect(std.mem.indexOf(u8, g_test_last_err, bad.range) != null);
        g_fmt_error = false;
    }

    // B8601DT's INPUT()-function path must slice to w like E8601DT; otherwise
    // the packed fractional tail changes the parsed value instead of being
    // outside the field. The slice still has to end on a complete ISO time
    // group: `...T14050` is invalid data, not `14:05:00`.
    try t.expect(readNumeric("b8601dt14.", "20200704T140506").isMissing());
    try t.expectEqual(@as(f64, 1852645980), readNumeric("b8601dt14.", "20180915T1553").num);
    try t.expectEqual(@as(f64, 1909490706), readNumeric("b8601dt15.", "20200704T140506999999").num);
    try t.expectEqual(@as(f64, 1909490706.999999), readNumeric("b8601dt21.", "20200704T140506999999").num);
    try t.expect(readNumeric("e8601dt20.", "2020-07-04T14:05:0").isMissing());

    g_test_last_err = "";
    g_fmt_error = false; // reset module state for other tests
}

test "GAP-8601b8601dndz: BASIC DN/DZ read and write" {
    const dt: f64 = 1852642342;
    const frac_dt: f64 = 1852642342.123456;

    try expectFmt("  20180915", .{ .num = dt }, "b8601dn.");
    try expectFmt("20180915", .{ .num = dt }, "b8601dn8.");
    try expectFmt("      20180915T145222+0000", .{ .num = dt }, "b8601dz.");
    try expectFmt("20180915T145222+0000", .{ .num = dt }, "b8601dz20.");
    try expectFmt(" 20180915T145222+0000", .{ .num = dt }, "b8601dz21.");
    try expectFmt("   20180915T145222123Z", .{ .num = frac_dt }, "b8601dz22.3");
    try expectFmt("20180915T145222123+0000", .{ .num = frac_dt }, "b8601dz23.3");
    try expectFmt("20180915T1452221235Z", .{ .num = frac_dt }, "b8601dz20.6");

    try t.expectEqual(@as(f64, 1852588800), readNumeric("b8601dn8.", "20180915").num);
    try t.expectEqual(@as(f64, 1852624342), readNumeric("b8601dz20.", "20180915T145222+0500").num);
    try t.expectEqual(@as(f64, 1852642342), readNumeric("b8601dz16.", "20180915T145222Z").num);
    try t.expectEqual(@as(f64, 1852624342.5), readNumeric("b8601dz21.", "20180915T1452225+0500").num);
    try t.expect(readNumeric("b8601dz15.", "20180915T145222Z").isMissing());
}

test "E8601DT informat honors w: e8601dt16. reads seconds as 00 (GH#2 ISS-e8601dt-width)" {
    // Informats Reference pp.643-644: same Range 16-26 and w=16 note as the
    // format. The INPUT()-function path slices the field to w.
    const base: f64 = 23757 * 86400; // 16JAN2025 00:00:00
    try t.expectEqual(base + 13 * 3600 + 53 * 60, readNumeric("e8601dt16.", "2025-01-16T13:53:45").num);
    try t.expectEqual(base + 50025, readNumeric("e8601dt.", "2025-01-16T13:53:45").num); // width-less: seconds kept
    try t.expectEqual(base + 50025, readNumeric("e8601dt19.", "2025-01-16T13:53:45").num); // 19 == field
    // the STATEMENT path never re-slices: list/colon hands the whole token over
    // (column reads are pre-sliced to w up in io.zig, i.e. exactly the 19 form)
    try t.expectEqual(base + 50025, readNumericStmt("e8601dt16.", "2025-01-16T13:53:45").num);
    // out-of-range width is loud on the read side too (same Range 16-26).
    // Loud-then-continue: the read still yields whatever the sliced field
    // parses to — the ERROR flag (rc 1) is the contract here, not the value.
    g_fmt_error = false;
    g_nofmterr = false;
    g_test_last_err = "";
    _ = readNumeric("e8601dt12.", "2025-01-16T13:53:45");
    try t.expect(formatErrored());
    try t.expect(std.mem.indexOf(u8, g_test_last_err, "Width specified for format") != null);
    try t.expect(std.mem.indexOf(u8, g_test_last_err, "16-26") != null);
    g_fmt_error = false; // reset module state for other tests
}

test "E8601DN informat: ISO date reads as a midnight DATETIME; width must be 10 (GH#5a)" {
    // Informats Reference p.642, the entry's own example: 2018-09-15 → 1852588800
    // (SAS day 21442 × 86400). Both entry points land in the same read branch.
    try t.expectEqual(@as(f64, 1852588800), readNumeric("e8601dn10.", "2018-09-15").num);
    try t.expectEqual(@as(f64, 1852588800), readNumericStmt("e8601dn10.", "2018-09-15").num);
    // an INCOMPLETE value is invalid DATA, not a width error → missing (the
    // invalid-data NOTE layer is GH#4a's; this is the value contract)
    try t.expect(readNumeric("e8601dn10.", "2025-01").isMissing());
    try t.expect(readNumeric("e8601dn10.", "2025").isMissing());
    try t.expect(!formatErrored());
    // "Requirement: The width of the input field must be 10" (p.642) — loud
    // outside it, via the captured reporter (TEST-quietnoise).
    g_fmt_error = false;
    g_nofmterr = false;
    g_test_last_err = "";
    _ = readNumeric("e8601dn9.", "2018-09-15");
    try t.expect(formatErrored());
    try t.expect(std.mem.indexOf(u8, g_test_last_err, "Width specified for format") != null);
    try t.expect(std.mem.indexOf(u8, g_test_last_err, "must be 10") != null);
    g_test_last_err = "";
    _ = readNumeric("e8601dn11.", "2018-09-15");
    try t.expect(formatErrored());
    g_fmt_error = false; // reset module state for other tests
}

test "E8601DZ informat rebases the UTC offset to the zero meridian (GH#5a)" {
    // Informats Reference p.645 + lrcon p.557: UTC = local − offset. Issue
    // anchor: 2025-01-16T13:53:00+05:00 → 08:53:00Z = 2052636780.
    try t.expectEqual(@as(f64, 2052636780), readNumeric("e8601dz26.", "2025-01-16T13:53:00+05:00").num);
    try t.expectEqual(@as(f64, 2052672780), readNumeric("e8601dz26.", "2025-01-16T13:53:00-05:00").num);
    // a trailing `Z` IS the zero meridian (p.645's second form) — offset 0
    try t.expectEqual(@as(f64, 1852645980), readNumeric("e8601dz26.", "2018-09-15T15:53:00Z").num);
    // fractional seconds survive the rebase
    try t.expectEqual(@as(f64, 2052636825.5), readNumeric("e8601dz30.", "2025-01-16T13:53:45.5+05:00").num);
    // the COMPLETE representation is required: no offset → invalid → missing
    try t.expect(readNumeric("e8601dz26.", "2025-01-16T13:53:00").isMissing());
    try t.expect(readNumeric("e8601dz26.", "2025-01-16").isMissing());
    try t.expect(!formatErrored()); // invalid DATA is a NOTE class, not a format error
    // Range 20-35 (p.645), loud outside — and distinct from the DT range
    g_fmt_error = false;
    g_nofmterr = false;
    g_test_last_err = "";
    _ = readNumeric("e8601dz19.", "2018-09-15T15:53:00Z");
    try t.expect(formatErrored());
    try t.expect(std.mem.indexOf(u8, g_test_last_err, "20-35") != null);
    g_test_last_err = "";
    g_fmt_error = false; // clear the dz19 report before the width-less read
    _ = readNumeric("e8601dz.", "2018-09-15T15:53:00Z"); // width-less: default 26, fine
    try t.expect(!formatErrored());
    g_fmt_error = false; // reset module state for other tests
}

test "E8601DZw. format writes the zero-meridian offset; Z rung below w=25 (GH#5a)" {
    // Formats Reference p.204: Default 26, Range 20-35, and a two-rung notation
    // ladder — `+00:00` "when w is large enough to support this time zone
    // notation", else `yyyy-mm-ddThh:mm:ssZ`. Runtime oracle overrides the
    // catalog Alignment: Left field: ISO 8601 family write formats right-justify
    // when padded (D-025). 15SEP2018:05:53:00 = 1852609980.
    try expectFmt(" 2018-09-15T05:53:00+00:00", .{ .num = 1852609980 }, "e8601dz."); // default 26
    try expectFmt(" 2018-09-15T05:53:00+00:00", .{ .num = 1852609980 }, "e8601dz26.");
    try expectFmt("2018-09-15T05:53:00+00:00", .{ .num = 1852609980 }, "e8601dz25."); // exact fit
    try expectFmt("    2018-09-15T05:53:00Z", .{ .num = 1852609980 }, "e8601dz24."); // Z rung
    try expectFmt("2018-09-15T05:53:00Z", .{ .num = 1852609980 }, "e8601dz20."); // exact fit
    try expectFmt("                         .", Value.missing, "e8601dz."); // missing dot, right-justified
    // Range 20-35, loud outside (checkWidthRange twin of the informat)
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    g_fmt_error = false;
    g_nofmterr = false;
    g_test_last_err = "";
    _ = try apply(a, .{ .num = 1852609980 }, "e8601dz19.");
    try t.expect(formatErrored());
    try t.expect(std.mem.indexOf(u8, g_test_last_err, "20-35") != null);
    g_fmt_error = false; // reset module state for other tests
}

test "isKnownInformat: dn/dz whitelisted; `e` is the Ew.d alias, there is no `b` (GH#5a rider)" {
    try t.expect(isKnownInformat("e8601dn"));
    try t.expect(isKnownInformat("e8601dz"));
    try t.expect(isKnownInformat("b8601dn"));
    try t.expect(isKnownInformat("b8601dz"));
    try t.expect(isKnownInformat("e")); // Ew.d w.d alias — not a digit-name stand-in
    try t.expect(!isKnownInformat("b"));
}

test "GAP-fmtwritebatch: YYMON/JULDAY/ROMAN/WORDS/DATEAMPM/MMSS/B8601/NL* write formats" {
    // d=22100 (04JUL2020, day-of-year 186), dt=1909490706 (04JUL2020:14:05:06),
    // t=50706 (14:05:06). Oracle: Language Reference: Concepts pp.146-150, sas-functions-ref p.680.
    try expectFmt("2020JUL", .{ .num = 22100 }, "yymon7.");
    try expectFmt("20JUL", .{ .num = 22100 }, "yymon5."); // 2-digit year below w7
    try expectFmt("2013MAR", .{ .num = 19434 }, "yymon."); // Language Reference: Concepts p.148
    try expectFmt("186", .{ .num = 22100 }, "julday3.");
    try expectFmt(" 76", .{ .num = 19434 }, "julday3."); // Language Reference: Concepts p.146
    try expectFmt("2020186", .{ .num = 22100 }, "pdjulian7."); // yyyyddd, JULIAN twin
    try expectFmt("MCCXXXIV", .{ .num = 1234 }, "roman8.");
    // Left-justified; zero is 0, a negative value `-` + numeral (SAS 9.4 runs).
    try expectFmt("MCML  ", .{ .num = 1950 }, "roman6.");
    try expectFmt("0     ", .{ .num = 0 }, "roman.");
    try expectFmt("-V    ", .{ .num = -5 }, "roman.");
    try expectFmt("***", .{ .num = -3.9 }, "roman3."); // -III does not fit
    // WORDS (SAS 9.4 runs): default width 10, an over-long value keeps w-1
    // characters plus `*`, a fraction is truncated hundredths.
    try expectFmt("two thousand one hundred five", .{ .num = 2105 }, "words29."); // p.680
    try expectFmt("one thousand two hundred thirty-four    ", .{ .num = 1234 }, "words40.");
    try expectFmt("one thous*", .{ .num = 1234 }, "words.");
    try expectFmt("minus two and fifty hundredths", .{ .num = -2.5 }, "words30.");
    try expectFmt("one and ninety-nine hundredths", .{ .num = 1.999 }, "words30.");
    try expectFmt("ten and ten hundredths", .{ .num = 10.1 }, "words22.");
    try expectFmt("zero      ", .{ .num = 0 }, "words.");
    try expectFmt("four hundred thousa*", .{ .num = 400501 }, "words20."); // truncated, left-justified
    try expectFmt("17MAR13:12:00:00 AM", .{ .num = 1679097600 }, "dateampm."); // Language Reference: Concepts p.150
    try expectFmt("  04JUL2020:02:05:06 PM", .{ .num = 1909490706 }, "dateampm23."); // w22+: 4-digit year
    try expectFmt("  323", .{ .num = 19434 }, "mmss."); // minutes only when mm:ss can't fit (Language Reference: Concepts)
    try expectFmt("61:01", .{ .num = 3661 }, "mmss5.");
    try expectFmt("  845:06", .{ .num = 50706 }, "mmss8.");
    try expectFmt("  20200704", .{ .num = 22100 }, "b8601da10.");
    try expectFmt("20200704", .{ .num = 22100 }, "b8601da8.");
    try expectFmt("  20200704", .{ .num = 1909490706 }, "b8601dn.");
    try expectFmt("    20200704T140506", .{ .num = 1909490706 }, "b8601dt.");
    try expectFmt("      20200704T140506+0000", .{ .num = 1909490706 }, "b8601dz.");
    try expectFmt("  140506", .{ .num = 50706 }, "b8601tm.");
    try expectFmt("140506", .{ .num = 50706 }, "b8601tm6.");
    try expectFmt("04Jul2020:14:05:06", .{ .num = 1909490706 }, "nldatm.");
    try expectFmt("14:05:06", .{ .num = 50706 }, "nltime.");
    try expectFmt("   $1,234 ", .{ .num = 1234 }, "nlmny10."); // SAS 9.4: no decimals, `)` column blank (GAP-fmtmore)
    try expectFmt("                  .", .{ .num = std.math.nan(f64) }, "dateampm."); // missing, padded to 19
}

test "BUG-printsumby: a special missing under Ew. writes its letter" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expectEqualStrings("         B", try apply(a, Value.specialMissing('B'), "e10."));
    try std.testing.expectEqualStrings("         .", try apply(a, Value.missing, "e10."));
}

test "special missing renders as its letter (G-specialmiss)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expectEqualStrings("A", try bestNum(a, Value.specialMissing('A').num));
    try std.testing.expectEqualStrings("_", try bestNum(a, Value.specialMissing('_').num));
    try std.testing.expectEqualStrings(".", try bestNum(a, Value.missing.num));
}

test "NOTE-sas7bcatspecialmiss: a special-missing KEY matches only its own missing value (.A→label; .B/plain . → OTHER-or-default)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    // All-discrete + OTHER → the indexed path.
    const disc = [_]UserFmtEntry{
        .{ .lo = 1, .hi = 1, .label = "One" },
        .{ .lo = Value.specialMissing('A').num, .hi = Value.specialMissing('A').num, .label = "Special A" },
        .{ .label = "Other", .is_other = true },
    };
    // Missing key + a real range → sortedRanges rejects the NaN bound → linear path.
    const mixed = [_]UserFmtEntry{
        .{ .lo = 0, .hi = 17, .label = "Kid" },
        .{ .lo = Value.specialMissing('C').num, .hi = Value.specialMissing('C').num, .label = "See" },
    };
    const cat = [_]UserFmt{
        .{ .name = "missf", .is_char = false, .entries = &disc },
        .{ .name = "mixf", .is_char = false, .entries = &mixed },
    };
    setUserFormats(&cat);
    defer clearUserFormats();

    try std.testing.expectEqualStrings("One", try apply(a, .{ .num = 1 }, "missf."));
    try std.testing.expectEqualStrings("Special A", try apply(a, .{ .num = Value.specialMissing('A').num }, "missf."));
    try std.testing.expectEqualStrings("Other", try apply(a, .{ .num = Value.specialMissing('B').num }, "missf.")); // .B ≠ .A → OTHER
    try std.testing.expectEqualStrings("Other", try apply(a, Value.missing, "missf.")); // plain . has no key → OTHER
    try std.testing.expectEqualStrings("Other", try apply(a, .{ .num = 9 }, "missf."));

    try std.testing.expectEqualStrings("Kid", try apply(a, .{ .num = 5 }, "mixf."));
    try std.testing.expectEqualStrings("See", try apply(a, .{ .num = Value.specialMissing('C').num }, "mixf."));
    // no OTHER and no matching key → the default missing render (the letter,
    // right-justified to the format default width = longest label, here 3).
    try std.testing.expectEqualStrings("  A", try apply(a, .{ .num = Value.specialMissing('A').num }, "mixf."));
}

test "user-defined VALUE format decodes coded values (BUG-userformat)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const sexf = [_]UserFmtEntry{
        .{ .lo = 1, .hi = 1, .label = "Male" },
        .{ .lo = 2, .hi = 2, .label = "Female" },
        .{ .label = "Unknown", .is_other = true },
    };
    const rng = [_]UserFmtEntry{ // a numeric range
        .{ .lo = 0, .hi = 17, .label = "Minor" },
        .{ .lo = 18, .hi = 200, .label = "Adult" },
    };
    const grp = [_]UserFmtEntry{
        .{ .skey = "H", .label = "High" },
        .{ .skey = "L", .label = "Low" },
    };
    const cat = [_]UserFmt{
        .{ .name = "sexf", .is_char = false, .entries = &sexf },
        .{ .name = "agec", .is_char = false, .entries = &rng },
        .{ .name = "grp", .is_char = true, .entries = &grp },
    };
    setUserFormats(&cat);
    defer clearUserFormats();

    try std.testing.expectEqualStrings("Male", try apply(a, .{ .num = 1 }, "sexf."));
    try std.testing.expectEqualStrings("Female", try apply(a, .{ .num = 2 }, "sexf."));
    try std.testing.expectEqualStrings("Unknown", try apply(a, .{ .num = 9 }, "sexf.")); // OTHER
    try std.testing.expectEqualStrings("Minor", try apply(a, .{ .num = 5 }, "agec."));
    try std.testing.expectEqualStrings("Adult", try apply(a, .{ .num = 42 }, "agec."));
    try std.testing.expectEqualStrings("High", try apply(a, .{ .str = "H" }, "$grp."));
    try std.testing.expectEqualStrings("Low", try apply(a, .{ .str = "L " }, "$grp.")); // trailing blank
    // a char VALUE resolves the char format WITHOUT the `$` too — the CNTLIN
    // TYPE='C' codelist apply idiom `put(CODE, FMT_NAME_WITH_UNDERSCORES.)`
    // (QA-charfmtnodollar); a $-less name on a NUM value must NOT match it.
    try std.testing.expectEqualStrings("High", try apply(a, .{ .str = "H" }, "grp."));
    try std.testing.expect(!std.mem.eql(u8, "High", try apply(a, .{ .num = 1 }, "grp.")));
    // a char value that matches NO key (and no OTHER=) renders the source value —
    // not "." via the numeric fallback (QA-charfmtnomatch, gen2 AEOUT) — TRUNCATED
    // to the format's default width = its longest label (High/Low → 4), so
    // "NOT RECOVERED" → "NOT " (GH#63 ISS-fmtdefwidth; a value that fits is raw).
    try std.testing.expectEqualStrings("NOT ", try apply(a, .{ .str = "NOT RECOVERED" }, "grp."));
    try std.testing.expectEqualStrings("NOT ", try apply(a, .{ .str = "NOT RECOVERED" }, "$grp."));

    // a numeric value with no matching entry and no OTHER renders the raw value
    // right-justified in the format's default width = its longest label (Minor/
    // Adult → 5), the numeric twin of the char truncation above (NOTE-numfmtdefwidth).
    try std.testing.expectEqualStrings("  250", try apply(a, .{ .num = 250 }, "agec."));
    // a plain built-in format is unaffected by the catalog
    try std.testing.expectEqualStrings("Male", try apply(a, .{ .num = 1 }, "sexf."));
    try std.testing.expectEqualStrings("3.14", try apply(a, .{ .num = 3.14159 }, ".2"));
}

test "unknown format fails loud unless nofmterr (BUG-unknownfmtsilent)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    // a known format never flags an error
    g_fmt_error = false;
    g_nofmterr = false;
    _ = try apply(a, .{ .num = 45.7 }, "5.1");
    try t.expect(!formatErrored());

    // `options nofmterr` suppresses the error for an unknown name (silent fallback)
    g_nofmterr = true;
    _ = try apply(a, .{ .num = 45.7 }, "undefinedfmt.");
    try t.expect(!formatErrored());

    // default: an unknown/unsupported name fails loud — captured (not stderr) in a
    // test build, so assert both the flag and the captured message (TEST-quietnoise).
    g_nofmterr = false;
    g_test_last_err = "";
    _ = try apply(a, .{ .num = 45.7 }, "undefinedfmt.");
    try t.expect(formatErrored());
    try t.expect(std.mem.indexOf(u8, g_test_last_err, "undefinedfmt") != null);

    g_fmt_error = false; // reset module state for other tests
}

test "D-009 §5f (write side): a documented-but-unimplemented format marks the gap (rc 2); a typo stays rc 1" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    g_nofmterr = false;
    const rc = struct {
        fn f() u8 {
            return diag.exitCode(diag.gapHit(), formatErrored());
        }
    }.f;
    const reset = struct {
        fn r() void {
            g_fmt_error = false;
            diag.resetGap();
        }
    }.r;

    // Numeric: NLPCTw.d (p.415) is documented, unimplemented → gap.
    reset();
    _ = try apply(a, .{ .num = 0.5 }, "nlpct10.2");
    try t.expectEqual(@as(u8, 2), rc());
    // Typo: YEN is in NO SAS 9.4 dictionary (D-015) → rc 1.
    reset();
    _ = try apply(a, .{ .num = 0.5 }, "yen8.");
    try t.expect(formatErrored());
    try t.expectEqual(@as(u8, 1), rc());
    // Char: $UUIDw. is a documented char format → gap.
    reset();
    _ = try apply(a, .{ .str = "ab" }, "$uuid32.");
    try t.expectEqual(@as(u8, 2), rc());
    // Char typo → rc 1.
    reset();
    _ = try apply(a, .{ .str = "ab" }, "$bogus8.");
    try t.expectEqual(@as(u8, 1), rc());
    // Type scope: DATEw. is a NUMERIC format — real SAS reports $DATE "not
    // found" → user error, rc 1. Mirror: $CSTR is char-only → numeric rc 1.
    reset();
    _ = try apply(a, .{ .str = "ab" }, "$date9.");
    try t.expectEqual(@as(u8, 1), rc());
    reset();
    _ = try apply(a, .{ .num = 0.5 }, "cstr8.");
    try t.expectEqual(@as(u8, 1), rc());
    // Clean control: a supported format flags neither signal.
    reset();
    _ = try apply(a, .{ .num = 45.7 }, "comma12.2");
    try t.expectEqual(@as(u8, 0), rc());
    reset();

    // The doc list pins the split boundary itself (D-018 re-derivation).
    try t.expect(isDocumentedFormat("nlpct", false));
    try t.expect(isDocumentedFormat("nlpctp", false));
    try t.expect(isDocumentedFormat("nlmnyi", false));
    try t.expect(isDocumentedFormat("pvalue", false));
    try t.expect(isDocumentedFormat("uuid", true));
    try t.expect(!isDocumentedFormat("yen", false));
    try t.expect(!isDocumentedFormat("yen", true));
    try t.expect(!isDocumentedFormat("date", true)); // $DATE is "not found" in real SAS
    try t.expect(!isDocumentedFormat("cstr", false));
    // x-metavariable letter sets came from EACH entry's own syntax table:
    // MMDDYYxw./DDMMYYxw./YYMMDDxw. take B/C/D/N/P/S; YYMMxw./MMYYxw./YYQxw./
    // YYQRxw. take C/D/N/P/S — no B. `x` itself is a placeholder, not a name.
    try t.expect(isDocumentedFormat("mmddyyb", false));
    try t.expect(isDocumentedFormat("yymmddb", false));
    try t.expect(!isDocumentedFormat("yymmb", false));
    try t.expect(!isDocumentedFormat("mmyyb", false));
    try t.expect(isDocumentedFormat("mmyyc", false));
    try t.expect(!isDocumentedFormat("yyqx", false));
    try t.expect(!isDocumentedFormat("mmyyx", false));
}

test "D-009 §5f (read side): a documented-but-unimplemented informat marks the gap (rc 2); a typo stays rc 1" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    _ = a;
    g_nofmterr = false;
    const rc = struct {
        fn f() u8 {
            return diag.exitCode(diag.gapHit(), formatErrored());
        }
    }.f;
    const reset = struct {
        fn r() void {
            g_fmt_error = false;
            diag.resetGap();
        }
    }.r;

    // Numeric: PDw.d is a documented informat → gap.
    reset();
    _ = readNumeric("pd8.", "1234");
    try t.expectEqual(@as(u8, 2), rc());
    // NLS-named: the NENGOw. Informat exists only in the NLS Reference Guide,
    // named by this volume's See Also (p.257) → gap.
    reset();
    _ = readNumeric("nengo8.", "1234");
    try t.expectEqual(@as(u8, 2), rc());
    // Typo → rc 1.
    reset();
    _ = readNumeric("yen8.", "1234");
    try t.expectEqual(@as(u8, 1), rc());
    // Doc-EXCLUDED: NEGPAREN is a FORMAT only — the informat dictionary has
    // no entry (NOTE-informatlow-tick245 #14) → rc 1.
    reset();
    _ = readNumeric("negparen8.", "1234");
    try t.expectEqual(@as(u8, 1), rc());
    // Char: $UUIDw. informat documented → gap; typo → rc 1; numeric-only
    // DATE as a $-informat → rc 1.
    reset();
    checkCharInformat("uuid");
    try t.expectEqual(@as(u8, 2), rc());
    reset();
    checkCharInformat("bogus");
    try t.expectEqual(@as(u8, 1), rc());
    reset();
    checkCharInformat("date");
    try t.expectEqual(@as(u8, 1), rc());
    reset();

    // The doc list pins the split boundary itself (D-018 re-derivation).
    try t.expect(isDocumentedInformat("pd", false));
    try t.expect(isDocumentedInformat("nengo", false)); // NLS See-Also named
    try t.expect(isDocumentedInformat("uuid", true));
    try t.expect(!isDocumentedInformat("yen", false));
    try t.expect(!isDocumentedInformat("nlpctn", false)); // FORMAT exists; the INFORMAT is named nowhere
    try t.expect(!isDocumentedInformat("negparen", false)); // format-only name (doc excludes it as an informat)
    try t.expect(!isDocumentedInformat("date", true)); // $DATE informat is "not found" in real SAS
    try t.expect(!isDocumentedInformat("charzb", false)); // $CHARZB only (CB exists BOTH ways — not a probe)
}

test "PVALUE displays finite probabilities and strict lower bounds at SAS precision" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_]f64{ 0.05, 0.000001, 0, 0.0123456, 0.0001 }, [_][]const u8{ "0.0500", "<.0001", "<.0001", "0.0123", "0.0001" }) |x, expected| {
        try std.testing.expectEqualStrings(expected, try apply(a, .{ .num = x }, "pvalue6.4"));
    }
    try std.testing.expectEqualStrings("  <.0001", try apply(a, .{ .num = 1e-42 }, "PVALUE8.4"));
    try std.testing.expectEqualStrings("0.1000", try apply(a, .{ .num = 0.1 }, "PVALUE."));
    try std.testing.expectEqualStrings("<.1", try apply(a, .{ .num = 0.09 }, "PVALUE3.1"));
    try std.testing.expectEqualStrings(" .    ", try apply(a, Value.missing, "PVALUE6.4")); // GAP-missingalign
    try std.testing.expectEqualStrings("   _    ", try apply(a, Value.specialMissing('_'), "PVALUE8.4")); // at the decimal point (GAP-missingalign; SAS: put a pvalue6.4 is ` A    `)
    try std.testing.expectEqualStrings(" A    ", try apply(a, Value.specialMissing('A'), "PVALUE6.4")); // at the decimal point (GAP-missingalign)
    // every numeric format writes the letter (SAS 9.4 run: .E under DATE9. is E)
    try std.testing.expectEqualStrings("        E", try apply(a, Value.specialMissing('E'), "DATE9."));
    try std.testing.expectEqualStrings("        .", try apply(a, Value.missing, "DATE9."));
}

test "GAP-fmtwrite-unimpl: P/ORDINAL/YEN + locale-driven NL* fail loud (no silent BEST/raw fallback)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    g_nofmterr = false;
    // doc-finder tick143 flagged FRACT/D/P/ORDINAL + these four as having no
    // write renderer. FRACTw. (p.224), Dw.p (p.170), NENGOw. (p.257),
    // EUROw.d/EUROXw.d (pp.215/218) and the locale-invariant NLPCTIw.d (p.417)
    // / NLPCTNw.d (p.418) are now implemented (tests below). Still loud:
    //  - `p`, `ordinal`, `yen`: none exists in the SAS 9.4 Formats and
    //    Informats Reference (checked the dictionary, the category lists, and
    //    all nine docs) — D-015: an absent name is never implemented.
    //  - `nlpct` (p.415), `nlpctp` (p.419), `nlmnieur` (NLMNYI is written as
    //    en_US since GAP-fmtrest, like NLMNY)
    //    (p.331): output depends on the SESSION locale ("The output value
    //    depends on the locale" / separators "locale-specific") and opensas
    //    has no LOCALE= option — any rendering would be a guessed symbol.
    const names = [_][]const u8{ "p", "ordinal", "yen", "nlpct", "nlpctp", "nlmnieur" };
    for (names) |n| {
        g_fmt_error = false;
        g_test_last_err = "";
        const spec = try std.fmt.allocPrint(a, "{s}10.2", .{n});
        _ = try apply(a, .{ .num = 0.5 }, spec);
        try t.expect(formatErrored()); // loud, not silently rendered
        try t.expect(std.mem.indexOf(u8, g_test_last_err, n) != null); // names the format
    }
    g_fmt_error = false; // reset module state for other tests
}

test "GAP-fmtwrite-unimpl: NENGOw. writes Japanese era dates (p.257)" {
    // The entry's own example: 15342 = 02JAN2002 = Heisei 14, all five widths.
    try expectFmt("H14", .{ .num = 15342 }, "nengo3.");
    try expectFmt("H14/01", .{ .num = 15342 }, "nengo6.");
    try expectFmt("H.140102", .{ .num = 15342 }, "nengo8.");
    try expectFmt("H14/01/02", .{ .num = 15342 }, "nengo9.");
    try expectFmt("H.14/01/02", .{ .num = 15342 }, "nengo10.");
    // Default w 10; Alignment Left (pads right on a wider field).
    try expectFmt("H.14/01/02", .{ .num = 15342 }, "nengo.");
    try expectFmt("H.14/01/02  ", .{ .num = 15342 }, "nengo12.");
    // Era boundaries: Showa 64 ends 07JAN1989, Heisei 1 begins 08JAN1989;
    // Heisei 31 ends 30APR2019, Reiwa 1 begins 01MAY2019; Meiji 45 ends
    // 29JUL1912, Taisho 1 begins 30JUL1912.
    const d = struct {
        fn f(y: i64, m: i64, dd: i64) f64 {
            return @floatFromInt(daysFromCivil(y, m, dd) + sas_epoch_days);
        }
    }.f;
    try expectFmt("S.64/01/07", .{ .num = d(1989, 1, 7) }, "nengo10.");
    try expectFmt("H.01/01/08", .{ .num = d(1989, 1, 8) }, "nengo10.");
    try expectFmt("H.31/04/30", .{ .num = d(2019, 4, 30) }, "nengo10.");
    try expectFmt("R.01/05/01", .{ .num = d(2019, 5, 1) }, "nengo10.");
    try expectFmt("M.45/07/29", .{ .num = d(1912, 7, 29) }, "nengo10.");
    try expectFmt("T.01/07/30", .{ .num = d(1912, 7, 30) }, "nengo10.");
    // Pre-Meiji (doc silent) → asterisks, never a fabricated era letter.
    try expectFmt("**********", .{ .num = d(1868, 9, 7) }, "nengo10.");
    // Interpolated rungs (the doc shows no output for w7/w5/w4/w2).
    try expectFmt("H140102", .{ .num = 15342 }, "nengo7.");
    try expectFmt("H1401", .{ .num = 15342 }, "nengo5.");
    try expectFmt("H.14", .{ .num = 15342 }, "nengo4.");
    try expectFmt("H1", .{ .num = 15342 }, "nengo2.");
    // Missing → dot, left-justified.
    try expectFmt(".         ", .{ .num = std.math.nan(f64) }, "nengo10.");
}

test "GAP-fmtwrite-unimpl: EUROw.d/EUROXw.d write the euro symbol (pp.215/218)" {
    // The doc example value 1254.71, all four widths of both logs.
    try expectFmt(" E1,254.71", .{ .num = 1254.71 }, "euro10.2");
    try expectFmt("E1255", .{ .num = 1254.71 }, "euro5."); // SAS 9.4: E without grouping, not 1,255
    try expectFmt("E1,254.71", .{ .num = 1254.71 }, "euro9.2");
    try expectFmt("     E1,254.710", .{ .num = 1254.71 }, "euro15.3");
    try expectFmt(" E1.254,71", .{ .num = 1254.71 }, "eurox10.2");
    try expectFmt("E1255", .{ .num = 1254.71 }, "eurox5.");
    try expectFmt("E1.254,71", .{ .num = 1254.71 }, "eurox9.2");
    try expectFmt("     E1.254,710", .{ .num = 1254.71 }, "eurox15.3");
    // The w=6 default-length logs (p.217, p.220), as SAS 9.4 M9 writes them: the
    // grouping goes before the symbol (`E55555`; the manual's `55,555` is not what
    // runs), then plain w.d, then BESTw — whose separators are NOT swapped under
    // EUROX (`7.78E6`).
    try expectFmt("E4,444", .{ .num = 4444 }, "euro.");
    try expectFmt("E55555", .{ .num = 55555 }, "euro.");
    try expectFmt("666666", .{ .num = 666666 }, "euro.");
    try expectFmt("7.78E6", .{ .num = 7777777 }, "euro.");
    try expectFmt("8.89E7", .{ .num = 88888888 }, "euro.");
    try expectFmt("E4.444", .{ .num = 4444 }, "eurox.");
    try expectFmt("E55555", .{ .num = 55555 }, "eurox.");
    try expectFmt("7.78E6", .{ .num = 7777777 }, "eurox.");
    // Missing → dot right-justified (Alignment: Right), like DOLLAR.
    try expectFmt("     .", .{ .num = std.math.nan(f64) }, "euro.");
}

test "GAP-fmtwrite-unimpl: NLPCTIw.d/NLPCTNw.d locale-invariant percents (pp.417/418)" {
    // NLPCTI: minus sign, comma/period ALWAYS, right-justified (SAS 9.4 M9) — the NLPCT
    // entry's example shows this exact value identical under en_US and
    // German_Germany (`-1,234.57%`).
    try expectFmt("                      -1,234.57%", .{ .num = -12.3456789 }, "nlpcti32.2");
    try expectFmt("    7.5%", .{ .num = 0.075 }, "nlpcti8.1");
    try expectFmt("    8%", .{ .num = 0.075 }, "nlpcti."); // default w6 d0; right-justified in SAS 9.4 M9 (the manual says left)
    // NLPCTN: minus sign, no separators, documented trailing blank (p.418 Tip).
    try expectFmt("  -2% ", .{ .num = -0.02 }, "nlpctn6."); // the doc example
    try expectFmt("   7.5% ", .{ .num = 0.075 }, "nlpctn8.1");
    try expectFmt("  50% ", .{ .num = 0.5 }, "nlpctn6.");
    try expectFmt("   .  ", .{ .num = std.math.nan(f64) }, "nlpctn6."); // at the point, 2 columns from the right (SAS 9.4 M9)
}

test "GAP-fmtwrite-unimpl: FRACTw. writes reduced fractions (p.224)" {
    g_nofmterr = false;
    g_fmt_error = false;
    // The two documented rows (p.224 Example, `put x fract8.`): right-justified
    // in 8, reduced form.
    try expectFmt("     2/3", .{ .num = 0.6666666667 }, "fract8.");
    try expectFmt(" 174/625", .{ .num = 0.2784 }, "fract8.");
    // Default w 10 (p.224); sign inside the field; integer → n/1; missing → `.`.
    try expectFmt("       2/3", .{ .num = 0.6666666667 }, "fract.");
    try expectFmt("    -1/2", .{ .num = -0.5 }, "fract8.");
    try expectFmt("     5/1", .{ .num = 5 }, "fract8.");
    try expectFmt("     0/1", .{ .num = 0 }, "fract8.");
    try expectFmt("       .", .{ .num = std.math.nan(f64) }, "fract8.");
    // An integer whose n/1 overflows the field prints as the exact integer,
    // not a coarser inexact fraction; nothing fitting → asterisks.
    try expectFmt(" 123456", .{ .num = 123456 }, "fract7.");
    try expectFmt("123456/1", .{ .num = 123456 }, "fract8.");
    try expectFmt("**********", .{ .num = 1e300 }, "fract10.");
    try t.expect(!formatErrored());
}

test "GAP-fmtwrite-unimpl: Dw.p aligns decimals by magnitude group (p.170)" {
    g_nofmterr = false;
    g_fmt_error = false;
    // All six documented d10.4 rows (p.170–171 Example, `put x d10.4;`):
    // m ≥ p → 1 decimal; m < p → 5, right-justified in 10.
    try expectFmt("   12345.0", .{ .num = 12345 }, "d10.4");
    try expectFmt("    1234.5", .{ .num = 1234.5 }, "d10.4");
    try expectFmt(" 123.45000", .{ .num = 123.45 }, "d10.4");
    try expectFmt("  12.34500", .{ .num = 12.345 }, "d10.4");
    try expectFmt("   1.23450", .{ .num = 1.2345 }, "d10.4");
    try expectFmt("   0.12345", .{ .num = 0.12345 }, "d10.4");
    // Defaults: w 12, p 3; p=0 → 3 (p.170: "omitted or specified as 0 → 3").
    // From here on every expected value is real SAS 9.4 M9 output.
    try expectFmt("    1.766875", .{ .num = 1.766875 }, "d.");
    try expectFmt("     12346", .{ .num = 12345.678 }, "d10.0");
    try expectFmt("     12346", .{ .num = 12345.678 }, "d10.");
    // D12.3, the nValue format of ODS output data sets.
    try expectFmt("   16.000000", .{ .num = 16 }, "d12.3");
    try expectFmt("    0.441101", .{ .num = 0.44110063 }, "d12.3");
    try expectFmt("    0.000123", .{ .num = 0.000123456789 }, "d12.3");
    try expectFmt(" 0.000012346", .{ .num = 1.2345678901234e-5 }, "d12.3");
    try expectFmt(" 1234.500000", .{ .num = 1234.5 }, "d12.3");
    try expectFmt("-1234.500000", .{ .num = -1234.5 }, "d12.3");
    try expectFmt("       12346", .{ .num = 12345.678 }, "d12.3");
    try expectFmt("123456789012", .{ .num = 123456789012.34 }, "d12.3");
    try expectFmt("1.2345679E12", .{ .num = 1.2345678901234e12 }, "d12.3");
    try expectFmt("1.2345679E-8", .{ .num = 1.2345678901234e-8 }, "d12.3");
    // Three groups: D12.5 shows 7, 2 and 0 decimals; D8.3 shows 4, 1 and 0.
    try expectFmt("   1.7668750", .{ .num = 1.766875 }, "d12.5");
    try expectFmt("    12345.68", .{ .num = 12345.678 }, "d12.5");
    try expectFmt("   123456789", .{ .num = 123456789.1 }, "d12.5");
    try expectFmt(" 99.8601", .{ .num = 99.8600648 }, "d8.3");
    try expectFmt("   204.0", .{ .num = 204 }, "d8.3");
    try expectFmt("  123457", .{ .num = 123456.789 }, "d8.3");
    // Negative, zero, missing, huge.
    try expectFmt("  -1.50000", .{ .num = -1.5 }, "d10.4");
    try expectFmt("         0", .{ .num = 0 }, "d10.4");
    try expectFmt("         .", .{ .num = std.math.nan(f64) }, "d10.4");
    try expectFmt(" 100000000", .{ .num = 1e8 }, "d10.4");
    try t.expect(!formatErrored());
    // Shapes whose SAS convention is not verified stop with an ERROR.
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try expectFmt("1949", .{ .num = 1949 }, "d4.0");
    try expectFmt("1.2346", .{ .num = 1.2345678901234 }, "d6.4");
    try expectFmt("-12.35", .{ .num = -12.345678901234 }, "d6.4");
    try expectFmt("12.35", .{ .num = 12.345678901234 }, "d5.3");
    for ([_][]const u8{ "d3.1", "d12.10", "d20.3" }) |spec| {
        g_fmt_error = false;
        _ = try apply(arena.allocator(), .{ .num = 1.5 }, spec);
        try t.expect(formatErrored());
    }
    g_fmt_error = false;
}

test "BUG-charfmtsink: $QUOTE wraps; unknown $format fails loud (not a silent pad)" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // $QUOTE wraps in double quotes then pads/truncates to w.
    try expectFmt("\"Hi\"    ", .{ .str = "Hi" }, "$quote8.");
    try expectFmt("\"Hi\"", .{ .str = "Hi" }, "$quote.");
    // Known char builtins unchanged (no false-positive error).
    g_nofmterr = false;
    g_fmt_error = false;
    g_test_last_err = "";
    try expectFmt("Hi  ", .{ .str = "Hi" }, "$char4.");
    try expectFmt("HI      ", .{ .str = "Hi" }, "$upcase8.");
    try t.expect(!formatErrored());
    // An unknown $format is NO LONGER a silent sink — fail loud (captured, not
    // stderr, in a test build) then still render the raw pad so output survives.
    g_test_last_err = "";
    const out = try apply(a, .{ .str = "Hi" }, "$zzznotreal8.");
    try t.expect(formatErrored());
    try t.expect(std.mem.indexOf(u8, g_test_last_err, "zzznotreal") != null);
    try t.expectEqualStrings("Hi      ", out); // fallback raw pad
    g_fmt_error = false; // reset module state for other tests
}

test "PICTURE truncates the scaled value by default; rounding is opt-in (BUG-picturetrunc)" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    // SAS 9.4 default is TRUNCATE (rounding needs the PICTURE `(round)` option):
    // 12.35 → `  12.3` and 99.99 → `  99.9`, NOT the rounded `  12.4` / ` 100.0`
    // (leading `0` selectors blank-suppress — see BUG-picturedigitsel test below).
    const entries = [_]UserFmtEntry{.{ .lo = -1e300, .hi = 1e300, .label = "0000.0" }};
    const cat = [_]UserFmt{.{ .name = "p", .is_char = false, .is_picture = true, .entries = &entries }};
    setUserFormats(&cat);
    defer clearUserFormats();
    try t.expectEqualStrings("  12.3", try apply(a, .{ .num = 12.35 }, "p."));
    try t.expectEqualStrings("  99.9", try apply(a, .{ .num = 99.99 }, "p."));
    try t.expectEqualStrings("  12.5", try apply(a, .{ .num = 12.5 }, "p.")); // exact .5 unaffected
}

test "PICTURE takes the integer part of the scaled value with a 1E-7 fuzz (BUG-picturefuzz)" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    // SAS 9.4: a scaled value within 1E-7 below an integer is that integer —
    // absolute, after MULT=, independent of the format's FUZZ= option.
    const q = [_]UserFmtEntry{.{ .lo = -1e300, .hi = 1e300, .label = "9.99" }};
    const i = [_]UserFmtEntry{.{ .lo = -1e300, .hi = 1e300, .label = "999999999999" }};
    const m = [_]UserFmtEntry{.{ .lo = -1e300, .hi = 1e300, .label = "999999", .mult = 0.001 }};
    const r = [_]UserFmtEntry{.{ .lo = -1e300, .hi = 1e300, .label = "999999999999", .round = true }};
    const cat = [_]UserFmt{
        .{ .name = "pq", .is_char = false, .is_picture = true, .entries = &q },
        .{ .name = "pz", .is_char = false, .is_picture = true, .fuzz = 0, .entries = &q },
        .{ .name = "pi", .is_char = false, .is_picture = true, .entries = &i },
        .{ .name = "pm", .is_char = false, .is_picture = true, .entries = &m },
        .{ .name = "pr", .is_char = false, .is_picture = true, .entries = &r },
    };
    setUserFormats(&cat);
    defer clearUserFormats();
    // Runtime f64 arithmetic, as SAS computes it (a comptime `0.3 - 1e-13`
    // folds at higher precision).
    const rt = struct {
        fn f(x: f64) f64 {
            var y = x;
            _ = &y;
            return y;
        }
    }.f;
    try t.expectEqualStrings("0.30", try apply(a, .{ .num = rt(0.3) - rt(1e-13) }, "pq."));
    try t.expectEqualStrings("0.30", try apply(a, .{ .num = rt(0.3) - rt(1e-10) }, "pz.")); // FUZZ=0 too
    try t.expectEqualStrings("0.29", try apply(a, .{ .num = rt(0.3) - rt(1e-9) }, "pq.")); // 29.9999999 scaled: 1E-7+ below
    try t.expectEqualStrings("0.07", try apply(a, .{ .num = rt(0.07) - rt(1e-9) }, "pq."));
    try t.expectEqualStrings("000000000007", try apply(a, .{ .num = rt(7) - rt(1e-7) }, "pi."));
    try t.expectEqualStrings("000000000006", try apply(a, .{ .num = rt(7) - rt(1.05e-7) }, "pi."));
    try t.expectEqualStrings("000123456789", try apply(a, .{ .num = rt(123456789) - rt(1e-7) }, "pi."));
    try t.expectEqualStrings("000007", try apply(a, .{ .num = rt(7000) - rt(1e-4) }, "pm.")); // 7 - 1E-7 after MULT
    try t.expectEqualStrings("000006", try apply(a, .{ .num = rt(7000) - rt(2e-4) }, "pm."));
    try t.expectEqualStrings("000000000001", try apply(a, .{ .num = rt(0.5) - rt(1e-7) }, "pr.")); // (round) too
    try t.expectEqualStrings("000000000000", try apply(a, .{ .num = rt(0.5) - rt(2e-7) }, "pr."));
}

test "PICTURE (round) rounds the scaled value to the last selector (GAP-pictureround)" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    // Same template, round on vs off: 3.98 under '009.9' → scaled 39.8 →
    // truncated `  3.9` by default, rounded `  4.0` with (round).
    const r_entries = [_]UserFmtEntry{.{ .lo = -1e300, .hi = 1e300, .label = "009.9", .round = true }};
    const t_entries = [_]UserFmtEntry{.{ .lo = -1e300, .hi = 1e300, .label = "009.9" }};
    const m_entries = [_]UserFmtEntry{.{ .lo = -1e300, .hi = 1e300, .label = "00009", .mult = 100, .round = true }};
    const cat = [_]UserFmt{
        .{ .name = "pr", .is_char = false, .is_picture = true, .entries = &r_entries },
        .{ .name = "pt", .is_char = false, .is_picture = true, .entries = &t_entries },
        .{ .name = "pm", .is_char = false, .is_picture = true, .entries = &m_entries },
    };
    setUserFormats(&cat);
    defer clearUserFormats();
    try t.expectEqualStrings("  4.0", try apply(a, .{ .num = 3.98 }, "pr."));
    try t.expectEqualStrings("  3.9", try apply(a, .{ .num = 3.98 }, "pt.")); // default still truncates
    try t.expectEqualStrings(" 1300", try apply(a, .{ .num = 12.999 }, "pm.")); // (round) × MULT=100: 1299.9 → 1300
}

test "PICTURE digit selectors: `0` suppresses leading zeros, nonzero zero-fills (BUG-picturedigitsel)" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    // SAS 9.4: "nines print zeros, zeros suppress". x=7 → pz='0000' gives `   7`,
    // pn='9999' gives `0007` (opensas had this INVERTED — silent-wrong zero-padded IDs).
    const z_entries = [_]UserFmtEntry{.{ .lo = -1e300, .hi = 1e300, .label = "0000" }};
    const n_entries = [_]UserFmtEntry{.{ .lo = -1e300, .hi = 1e300, .label = "9999" }};
    const cat = [_]UserFmt{
        .{ .name = "pz", .is_char = false, .is_picture = true, .entries = &z_entries },
        .{ .name = "pn", .is_char = false, .is_picture = true, .entries = &n_entries },
    };
    setUserFormats(&cat);
    defer clearUserFormats();
    try t.expectEqualStrings("   7", try apply(a, .{ .num = 7 }, "pz."));
    try t.expectEqualStrings(" 700", try apply(a, .{ .num = 700 }, "pz."));
    try t.expectEqualStrings("0007", try apply(a, .{ .num = 7 }, "pn."));
    try t.expectEqualStrings("0700", try apply(a, .{ .num = 700 }, "pn."));
}

test "PICTURE prefix hugs the first significant digit and right-aligns in the width (BUG-pictureprefix)" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    // SAS 9.4 runs: '009.9%' prefix '-' mult=1000 with a width-7 sibling range
    // → -0.5 renders " -50.0%" (was "- 50.0%"); '099,999' prefix '$' → 5 is
    // "$00,005"; '0009' prefix 'USD ' at width 6 → "D 1234" (prefix cut);
    // 0 under '000,000' is blank; '009.99' drops digits past its selectors
    // before suppressing (1E9×100 → " $0.00").
    const pct = [_]UserFmtEntry{
        .{ .lo = -std.math.inf(f64), .hi = 0, .hi_excl = true, .label = "009.9%", .prefix = "-", .mult = 1000 },
        .{ .lo = 0, .hi = std.math.inf(f64), .label = "009.99%" },
    };
    const cp = [_]UserFmtEntry{.{ .lo = -1e300, .hi = 1e300, .label = "099,999", .prefix = "$" }};
    const usd = [_]UserFmtEntry{.{ .lo = -1e300, .hi = 1e300, .label = "0009", .prefix = "USD " }};
    const z = [_]UserFmtEntry{.{ .lo = -1e300, .hi = 1e300, .label = "000,000", .prefix = "$" }};
    const dp = [_]UserFmtEntry{.{ .lo = -1e300, .hi = 1e300, .label = "009.99", .prefix = "$" }};
    const cat = [_]UserFmt{
        .{ .name = "pct", .is_char = false, .is_picture = true, .entries = &pct },
        .{ .name = "cpic", .is_char = false, .is_picture = true, .entries = &cp },
        .{ .name = "usd", .is_char = false, .is_picture = true, .entries = &usd },
        .{ .name = "z", .is_char = false, .is_picture = true, .entries = &z },
        .{ .name = "dpic", .is_char = false, .is_picture = true, .entries = &dp },
    };
    setUserFormats(&cat);
    defer clearUserFormats();
    try t.expectEqualStrings(" -50.0%", try apply(a, .{ .num = -0.5 }, "pct."));
    try t.expectEqualStrings("   -50.0%", try apply(a, .{ .num = -0.5 }, "pct9."));
    try t.expectEqualStrings("$00,005", try apply(a, .{ .num = 5 }, "cpic."));
    try t.expectEqualStrings("   USD 5", try apply(a, .{ .num = 5 }, "usd.")); // DEFAULT 4+4: prefix > 2 chars
    try t.expectEqualStrings("D 1234", try apply(a, .{ .num = 1234 }, "usd6."));
    try t.expectEqualStrings("       ", try apply(a, .{ .num = 0 }, "z."));
    try t.expectEqualStrings(" $0.00", try apply(a, .{ .num = 1e9 }, "dpic."));
    // 1E16 or more after MULT: SAS's E-notation form is a loud gap, asterisks.
    g_fmt_error = false;
    try t.expectEqualStrings("******", try apply(a, .{ .num = 1e15 }, "dpic."));
    try t.expect(formatErrored());
    g_fmt_error = false;
    diag.resetGap();
}

test "format/informat width beyond the SAS cap fails loud + clamps (BUG-fmtwidthunbounded)" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    // valid widths (≤32 numeric) render normally and never flag an error
    g_fmt_error = false;
    g_nofmterr = false;
    try t.expectEqualStrings("                            1.50", try apply(a, .{ .num = 1.5 }, "32.2"));
    try t.expect(!formatErrored());

    // an over-wide NUMERIC width (33 > 32) ERRORs and clamps — no over-wide field
    g_test_last_err = "";
    const s33 = try apply(a, .{ .num = 1.5 }, "33.2");
    try t.expect(formatErrored());
    try t.expect(std.mem.indexOf(u8, g_test_last_err, "33.2") != null);
    try t.expect(s33.len <= 32);

    // a huge width fails FAST (clamped) instead of hanging on a multi-GB alloc
    g_fmt_error = false;
    g_test_last_err = "";
    const sbig = try apply(a, .{ .num = 1 }, "4294967296.");
    try t.expect(formatErrored());
    try t.expect(sbig.len <= 32);

    // $CHAR width caps at 32767 (SAS), not 32
    g_fmt_error = false;
    g_test_last_err = "";
    _ = try apply(a, .{ .str = "x" }, "$40000.");
    try t.expect(formatErrored());
    try t.expect(std.mem.indexOf(u8, g_test_last_err, "32767") != null);
    g_fmt_error = false;
    _ = try apply(a, .{ .str = "x" }, "$32767.");
    try t.expect(!formatErrored());

    // same on the READ side: an over-wide numeric informat ERRORs; 32. is quiet
    g_fmt_error = false;
    _ = readNumeric("33.2", "12.5");
    try t.expect(formatErrored());
    g_fmt_error = false;
    _ = readNumeric("32.2", "12.5");
    try t.expect(!formatErrored());

    g_fmt_error = false; // reset module state for other tests
}

test "read informats: MONYY/YYQ parse correctly; unknown informat fails loud (BUG-informatreadloud)" {
    // MONYY reads to the 1st of the month; YYQ to the 1st of the quarter.
    // 01MAR2020 = SAS day 21975; 01APR2020 = 22006 (DATE9 of these below).
    try t.expectEqual(@as(f64, 21975), readNumeric("monyy7.", "MAR2020").num);
    try t.expectEqual(@as(f64, 21975), readNumeric("monyy5.", "MAR20").num); // 2-digit year
    try t.expectEqual(@as(f64, 22006), readNumeric("yyq6.", "2020Q2").num);
    try t.expectEqual(@as(f64, 22006), readNumeric("yyq.", "2020:2").num); // ':' separator
    try t.expect(readNumeric("monyy7.", "ZZZ2020").isMissing()); // bad month → missing

    // a plain numeric informat never flags an error
    g_fmt_error = false;
    g_nofmterr = false;
    _ = readNumeric("8.2", "12.5");
    _ = readNumeric("comma8.", "1,234");
    try t.expect(!formatErrored());

    // an unknown/unimplemented informat FAILS LOUD (captured in a test build)
    g_test_last_err = "";
    _ = readNumeric("bogusfmt5.", "x");
    try t.expect(formatErrored());
    try t.expect(std.mem.indexOf(u8, g_test_last_err, "bogusfmt") != null);
    try t.expect(std.mem.indexOf(u8, g_test_last_err, "informat") != null);

    // options nofmterr suppresses it (silent fallback, matches the write side)
    g_fmt_error = false;
    g_nofmterr = true;
    _ = readNumeric("bogusfmt5.", "x");
    try t.expect(!formatErrored());

    g_nofmterr = false;
    g_fmt_error = false; // reset module state for other tests
}

test "unknown char informat fails loud (BUG-charinformatloud)" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    g_nofmterr = false;
    g_fmt_error = false;

    // recognized char informats read exactly as before — no false trip
    try t.expectEqualStrings("HELLO", try charInformat(a, "upcase", "Hello"));
    try t.expectEqualStrings("abc", try charInformat(a, "", "abc")); // plain $w.
    try t.expectEqualStrings("abc", try charInformat(a, "char", "abc"));
    try t.expectEqualStrings("ABC", try charInformat(a, "hex", "414243"));
    try t.expect(!formatErrored());

    // an unknown/unimplemented char informat FAILS LOUD (captured in a test
    // build), verbatim field as the fallback so output survives
    g_test_last_err = "";
    const out = try charInformat(a, "zzz", "abc");
    try t.expect(formatErrored());
    try t.expect(std.mem.indexOf(u8, g_test_last_err, "zzz") != null);
    try t.expect(std.mem.indexOf(u8, g_test_last_err, "informat") != null);
    try t.expectEqualStrings("abc", out);

    // options nofmterr suppresses it (silent fallback, matches the numeric side)
    g_fmt_error = false;
    g_nofmterr = true;
    _ = try charInformat(a, "octal", "abc");
    try t.expect(!formatErrored());

    g_nofmterr = false;
    g_fmt_error = false; // reset module state for other tests
}

test "BUG-commaxinformat: COMMAX/DOLLARX read European separators; US COMMA unchanged" {
    // European: PERIOD = grouping (dropped), COMMA = decimal point.
    try t.expectEqual(@as(f64, 1234.56), readNumeric("commax10.2", "1.234,56").num);
    try t.expectEqual(@as(f64, 1234.56), readNumeric("dollarx12.2", "$1.234,56").num);
    try t.expectEqual(@as(f64, 1234567.89), readNumeric("commax15.2", "1.234.567,89").num);
    // implied decimals still apply when the field carries no decimal comma
    try t.expectEqual(@as(f64, 1234.56), readNumeric("commax10.2", "123456").num);
    // parens negative (commalike) + a bare comma decimal
    try t.expectEqual(@as(f64, -500.5), readNumeric("commax10.1", "(500,5)").num);
    // US COMMA/DOLLAR roles unchanged: comma grouping, period decimal.
    try t.expectEqual(@as(f64, 1234.56), readNumeric("comma10.2", "1,234.56").num);
    try t.expectEqual(@as(f64, 1234.56), readNumeric("dollar12.2", "$1,234.56").num);
}

test "write formats: $UPCASE/$LOWCASE transform case (BUG-upcaseformat)" {
    try expectFmt("ABC", .{ .str = "abc" }, "$upcase.");
    try expectFmt("ABC", .{ .str = "AbC" }, "$upcase.");
    try expectFmt("ABC     ", .{ .str = "abc" }, "$upcase8."); // case then pad
    try expectFmt("AB", .{ .str = "abc" }, "$upcase2.");       // case then truncate
    try expectFmt("abc", .{ .str = "ABC" }, "$lowcase.");
}

test "read informats: JULIANw. parses packed Julian dates (BUG-julianinformat)" {
    // 1960 day 11 = SAS day 10; both yyddd and yyyyddd forms
    try t.expectEqual(@as(f64, 10), readNumeric("julian5.", "60011").num);
    try t.expectEqual(@as(f64, 10), readNumeric("julian7.", "1960011").num);
    // day 1 = Jan 1 = SAS day 0; leap-year day 366 valid in 2000, invalid in 1900
    try t.expectEqual(@as(f64, 0), readNumeric("julian5.", "60001").num);
    try t.expectEqual(@as(f64, 14975), readNumeric("julian7.", "2000366").num); // 2000-12-31
    try t.expect(readNumeric("julian7.", "1900366").isMissing()); // 1900 not leap
    try t.expect(readNumeric("julian5.", "61366").isMissing()); // day 366 in non-leap 1961
    try t.expect(readNumeric("julian5.", "60000").isMissing()); // day 0
    try t.expect(!formatErrored()); // a known informat never flags not-found
    g_fmt_error = false;
}

test "ANYDTDTE/ANYDTDTM/ANYDTTME informats read any date form (GAP-anydtinformat)" {
    // 15JAN2020 = SAS day 21929; every date form lands on the same day.
    try t.expectEqual(@as(f64, 21929), readNumeric("anydtdte9.", "15JAN2020").num); // DATE
    try t.expectEqual(@as(f64, 21929), readNumeric("anydtdte10.", "15/01/2020").num); // DDMMYY
    try t.expectEqual(@as(f64, 21929), readNumeric("anydtdte10.", "01/15/2020").num); // MMDDYY (DMY impossible → falls through)
    try t.expectEqual(@as(f64, 21929), readNumeric("anydtdte10.", "2020-01-15").num); // YMD
    try t.expectEqual(@as(f64, 21929), readNumeric("anydtdte8.", "20200115").num); // packed YMD
    try t.expect(readNumeric("anydtdte4.", "2020").isMissing()); // no B8601 omitted defaults here
    try t.expect(readNumeric("anydtdte6.", "202001").isMissing());
    // datetime: native and ISO forms → SAS day x 86400 + time (10:30:00 = 37800)
    const want: f64 = 21929 * 86400 + 37800;
    try t.expectEqual(want, readNumeric("anydtdtm19.", "15JAN2020:10:30:00").num);
    try t.expectEqual(want, readNumeric("anydtdtm19.", "2020-01-15T10:30:00").num);
    try t.expectEqual(@as(f64, 21929 * 86400), readNumeric("anydtdtm19.", "15JAN2020").num); // date-only → midnight
    // time: hh:mm[:ss] → seconds of day
    try t.expectEqual(@as(f64, 37800), readNumeric("anydttme8.", "10:30:00").num);
    try t.expectEqual(@as(f64, 37800), readNumeric("anydttme5.", "10:30").num);
    // unparseable → missing, never a loud not-found (whitelisted)
    try t.expect(readNumeric("anydtdte9.", "not a date").isMissing());
    try t.expect(readNumeric("anydtdtm19.", "nope").isMissing());
    try t.expect(readNumeric("anydttme8.", "nope").isMissing());
    try t.expect(!formatErrored());
    g_fmt_error = false;
}

test "BUG-datesingledigitday: DATEw. reads a 1-digit day (`1MAR90` → 11017)" {
    // Language Reference: Concepts Table 21.2 row 6's own example; the literal '1MAR1990'd gives
    // 11017 and MMDDYY8. on 1/2/90 gives 10959 — three paths, one class.
    try t.expectEqual(@as(?i64, 11017), parseDDMMMYYYY("1MAR90")); // dMMMyy
    try t.expectEqual(@as(?i64, 11017), parseDDMMMYYYY("01MAR90")); // ddMMMyy
    try t.expectEqual(@as(?i64, 11017), parseDDMMMYYYY("1MAR1990")); // dMMMyyyy
    try t.expectEqual(@as(?i64, 21929), parseDDMMMYYYY("15JAN2020")); // ddMMMyyyy (unchanged)
    try t.expectEqual(@as(?i64, null), parseDDMMMYYYY("31FEB2020")); // invalid day still rejected
    try t.expectEqual(@as(?i64, null), parseDDMMMYYYY("MAR1990")); // no day
    // through the informat paths that share the parser (ANYDTDTE / DATETIME)
    try t.expectEqual(@as(f64, 11017), readNumeric("anydtdte9.", "1MAR90").num);
    try t.expectEqual(@as(f64, 11017 * 86400), readNumeric("datetime20.", "1MAR1990:00:00:00").num);
    try t.expect(!formatErrored());
    g_fmt_error = false;
}

test "HEXw./OCTALw. informats read digit strings as integers (GAP-hexinformat/octalinformat)" {
    // Language Reference: Concepts Table 21.2: hex digits are the integer representation.
    try t.expectEqual(@as(f64, 15), readNumeric("hex4.", "000F").num);
    try t.expectEqual(@as(f64, 50338), readNumeric("hex8.", "C4A2").num);
    try t.expectEqual(@as(f64, 255), readNumeric("hex2.", "ff").num); // lowercase ok
    try t.expectEqual(@as(f64, 255), readNumeric("octal3.", "377").num);
    try t.expectEqual(@as(f64, 15), readNumeric("octal3.", "017").num);
    // the width slices the field: `hex2.` on "00FF" reads "00"
    try t.expectEqual(@as(f64, 0), readNumeric("hex2.", "00FF").num);
    // blank / non-digit for the base / >u64 overflow → missing
    try t.expect(readNumeric("hex4.", "    ").isMissing());
    try t.expect(readNumeric("hex4.", "GG").isMissing());
    try t.expect(readNumeric("octal3.", "89").isMissing());
    try t.expect(readNumeric("hex32.", "FFFFFFFFFFFFFFFFF").isMissing());
    // special missings still read; a known informat never flags not-found
    try t.expect(readNumeric("hex4.", ".A").isMissing());
    try t.expect(!formatErrored());
    g_fmt_error = false;
}

test "DT-prefixed formats write the date part of a datetime (GAP-dtformats)" {
    // 01JAN2020 = SAS day 21915; 12:30:00 → datetime 21915*86400 + 45000. The DT
    // formats must drop the time part and render the date (SAS 9.4 DTDATE/DTMONYY/
    // DTYEAR/DTWKDATX). 01JAN2020 is a Wednesday.
    const dt: Value = .{ .num = 21915.0 * 86400.0 + 45000.0 };
    try expectFmt("01JAN2020", dt, "dtdate9.");
    try expectFmt("01JAN20", dt, "dtdate7."); // width variant → 2-digit year
    try expectFmt("JAN2020", dt, "dtmonyy7.");
    try expectFmt("2020", dt, "dtyear4.");
    try expectFmt("    Wednesday, 1 January 2020", dt, "dtwkdatx."); // default w 29, right-justified
    // a missing datetime renders "." (right-justified) like every date format, no fail-loud
    g_fmt_error = false;
    g_nofmterr = false;
    try expectFmt("        .", Value.missing, "dtdate9.");
    try t.expect(!formatErrored());
}

test "BUG-fmtfuzz: VALUE ranges match within FUZZ (default 1E-12), SAS's binary-search order" {
    const dec = [_]UserFmtEntry{.{ .lo = 0.3, .hi = 0.3, .label = "x3" }};
    const lvl = [_]UserFmtEntry{ // given unsorted: the index sorts
        .{ .lo = 2, .hi = 2, .label = "B" },
        .{ .lo = 1, .hi = 1, .label = "A" },
        .{ .lo = 3, .hi = 3, .label = "C" },
    };
    const oct = [_]UserFmtEntry{
        .{ .lo = 1, .hi = 1, .label = "A" },     .{ .lo = 1.1, .hi = 1.1, .label = "B" },
        .{ .lo = 1.2, .hi = 1.2, .label = "C" }, .{ .lo = 1.3, .hi = 1.3, .label = "D" },
        .{ .lo = 1.4, .hi = 1.4, .label = "E" }, .{ .lo = 1.5, .hi = 1.5, .label = "F" },
        .{ .lo = 1.6, .hi = 1.6, .label = "G" }, .{ .lo = 1.7, .hi = 1.7, .label = "H" },
    };
    const exa = [_]UserFmtEntry{
        .{ .lo = 0, .hi = 1, .hi_excl = true, .label = "a" },
        .{ .lo = 1, .hi = 2, .label = "b" },
    };
    const ovl = [_]UserFmtEntry{ // overlapping (CNTLIN shape) → linear, still fuzzed
        .{ .lo = 0, .hi = 5, .label = "lo" },
        .{ .lo = 3, .hi = 9, .label = "hi" },
    };
    const chr = [_]UserFmtEntry{.{ .skey = "a", .label = "x" }};
    const cat = [_]UserFmt{
        .{ .name = "dec", .is_char = false, .entries = &dec },
        .{ .name = "decz", .is_char = false, .fuzz = 0, .entries = &dec },
        .{ .name = "lvl", .is_char = false, .fuzz = 0.2, .entries = &lvl },
        .{ .name = "oct", .is_char = false, .fuzz = 0.2, .entries = &oct },
        .{ .name = "exa", .is_char = false, .entries = &exa },
        .{ .name = "ovl", .is_char = false, .entries = &ovl },
        .{ .name = "chr", .is_char = true, .fuzz = 1, .entries = &chr },
        .{ .name = "pic", .is_char = false, .is_picture = true, .fuzz = 0.2, .entries = &exa },
    };
    setUserFormats(&cat);
    defer clearUserFormats();
    const L = struct {
        fn l(x: f64, name: []const u8) ?[]const u8 {
            return if (lookupUserFmt(.{ .num = x }, .{ .name = name })) |e| e.label else null;
        }
    }.l;
    var tenth: f64 = 0.1; // runtime: a comptime 0.1 + 0.2 folds to exactly 0.3
    _ = &tenth;
    const sum = tenth + 0.2; // 0.30000000000000004
    try t.expect(sum != 0.3);
    try t.expectEqualStrings("x3", L(sum, "dec").?);
    try t.expectEqualStrings("x3", L(0.3 + 9e-13, "dec").?);
    try t.expect(L(0.3 + 1.1e-12, "dec") == null);
    try t.expect(L(sum, "decz") == null); // FUZZ=0 is exact
    try t.expectEqualStrings("B", L(2.2, "lvl").?); // 2+0.2 in floating point
    try t.expect(L(2.25, "lvl") == null);
    // closed-interval bsearch probe order, not nearest / exact
    try t.expectEqualStrings("F", L(1.55, "oct").?);
    try t.expectEqualStrings("F", L(1.7, "oct").?);
    try t.expectEqualStrings("D", L(1.45, "oct").?);
    try t.expectEqualStrings("H", L(1.9, "oct").?);
    try t.expectEqualStrings("A", L(0.8, "oct").?);
    // `<` removes only the exact endpoint
    try t.expectEqualStrings("b", L(1, "exa").?);
    try t.expectEqualStrings("a", L(1 + 1e-13, "exa").?);
    try t.expectEqualStrings("lo", L(5 + 1e-13, "ovl").?);
    // character keys never fuzz
    try t.expect(lookupUserFmt(.{ .str = "b" }, .{ .name = "chr", .is_char = true }) == null);
    // PICTURE range selection shares the fuzzed lookup
    try t.expectEqualStrings("a", pictureEntryFor(.{ .num = -0.15 }, .{ .name = "pic" }).?.e.label);
    try t.expectEqualStrings("b", pictureEntryFor(.{ .num = 1 }, .{ .name = "pic" }).?.e.label);
}

test "PERF-fmtscan: definition-time index equals the linear scan (discrete, first-match, range fallback)" {
    const num_entries = [_]UserFmtEntry{
        .{ .lo = 1, .hi = 1, .label = "one" },
        .{ .lo = 2, .hi = 2, .label = "two" },
        .{ .lo = 2, .hi = 2, .label = "two-dup" }, // duplicate key: the FIRST must win
        .{ .is_other = true, .label = "other-n" },
    };
    const char_entries = [_]UserFmtEntry{
        .{ .skey = "A", .label = "Alpha" },
        .{ .skey = "B ", .label = "Beta" }, // trailing blank in key → trimmed on match
        .{ .is_other = true, .label = "other-c" },
    };
    const range_entries = [_]UserFmtEntry{
        .{ .lo = 0, .hi = 59, .label = "Fail" },
        .{ .lo = 60, .hi = 100, .label = "Pass" },
    };
    const cat = [_]UserFmt{
        .{ .name = "nf", .is_char = false, .entries = &num_entries },
        .{ .name = "cf", .is_char = true, .entries = &char_entries },
        .{ .name = "gf", .is_char = false, .entries = &range_entries },
    };
    setUserFormats(&cat);
    defer clearUserFormats();

    // duplicate numeric key (CNTLIN-only shape) → overlap → linear scan; first-match
    // on the duplicate; miss & missing → OTHER
    try t.expect(!fmt_index[0].indexed);
    try t.expectEqualStrings("one", lookupUserFmt(.{ .num = 1 }, .{ .name = "nf" }).?.label);
    try t.expectEqualStrings("two", lookupUserFmt(.{ .num = 2 }, .{ .name = "nf" }).?.label);
    try t.expectEqualStrings("other-n", lookupUserFmt(.{ .num = 9 }, .{ .name = "nf" }).?.label);
    try t.expectEqualStrings("other-n", lookupUserFmt(Value.missing, .{ .name = "nf" }).?.label);

    // discrete char → indexed; trailing-blank key trimmed; miss → OTHER
    try t.expect(fmt_index[1].indexed);
    try t.expectEqualStrings("Alpha", lookupUserFmt(.{ .str = "A" }, .{ .name = "cf", .is_char = true }).?.label);
    try t.expectEqualStrings("Beta", lookupUserFmt(.{ .str = "B" }, .{ .name = "cf", .is_char = true }).?.label);
    try t.expectEqualStrings("other-c", lookupUserFmt(.{ .str = "Z" }, .{ .name = "cf", .is_char = true }).?.label);

    // non-overlapping range format → the sorted binary-search index; no OTHER → null
    try t.expect(fmt_index[2].indexed);
    try t.expectEqualStrings("Fail", lookupUserFmt(.{ .num = 30 }, .{ .name = "gf" }).?.label);
    try t.expectEqualStrings("Pass", lookupUserFmt(.{ .num = 75 }, .{ .name = "gf" }).?.label);
    try t.expect(lookupUserFmt(.{ .num = 200 }, .{ .name = "gf" }) == null);
}

test "BUG-bestwidthless: width-less numeric formats render at the SAS default width" {
    // Each arm is a SAS 9.4 PUT-statement measurement.
    try expectFmt("   1234.5678", .{ .num = 1234.5678 }, "best.");
    try expectFmt("        1E15", .{ .num = 1e15 }, "best.");
    try expectFmt("           .", Value.missing, "best.");
    try expectFmt(" 1,235", .{ .num = 1234.5678 }, "nlnum.");
    try expectFmt("1.23E6", .{ .num = 1234567 }, "nlnum.");
    try expectFmt("00000111", .{ .num = 7 }, "binary.");
    try expectFmt("00101100", .{ .num = 300 }, "binary.");
    // ROMAN: left-justified, asterisks when the numeral is wider than w.
    try expectFmt("VII   ", .{ .num = 7 }, "roman.");
    try expectFmt("III   ", .{ .num = 3.7 }, "roman.");
    try expectFmt("******", .{ .num = 1999 }, "roman.");
    try expectFmt("MCMXCIX   ", .{ .num = 1999 }, "roman10.");
    try expectFmt("0     ", .{ .num = 0 }, "roman.");
    // MMSS rounds the seconds to d decimals.
    try expectFmt("62:06", .{ .num = 3725.5 }, "mmss.");
    try expectFmt(" 1:00", .{ .num = 59.5 }, "mmss.");
    try expectFmt("60:00", .{ .num = 3599.6 }, "mmss.");
    try expectFmt(" 62:05.5", .{ .num = 3725.5 }, "mmss8.1");
    // NEGPAREN: COMMAw.d for either sign when the parenthesized form does not fit.
    try expectFmt(" 1,235", .{ .num = 1234.5678 }, "negparen.");
    try expectFmt("-1,235", .{ .num = -1234.5 }, "negparen.");
    try expectFmt(" 1,235 ", .{ .num = 1234.5678 }, "negparen7.");
    try expectFmt("(1,235)", .{ .num = -1234.5 }, "negparen7.");
    try expectFmt("-1,234.50", .{ .num = -1234.5 }, "negparen9.2");
    try expectFmt("    5 ", .{ .num = 5 }, "negparen.");
    try expectFmt("1.23E7", .{ .num = 12345678 }, "negparen6.");
    // PERCENTN, NUMX, SSN.
    try expectFmt("  25% ", .{ .num = 0.25 }, "percentn.");
    try expectFmt(" -25% ", .{ .num = -0.25 }, "percentn.");
    try expectFmt("-12.34% ", .{ .num = -0.1234 }, "percentn8.2");
    try expectFmt("-12.3% ", .{ .num = -0.1234 }, "percentn7.2");
    try expectFmt(" *% ", .{ .num = 0.1234 }, "percentn4.");
    try expectFmt(" 1E3% ", .{ .num = 12.5 }, "percentn.");
    try expectFmt("        1235", .{ .num = 1234.5678 }, "numx.");
    try expectFmt("   1234,57", .{ .num = 1234.5678 }, "numx10.2");
    try expectFmt("    -1,5", .{ .num = -1.5 }, "numx8.1");
    try expectFmt("123-45-6789", .{ .num = 123456789 }, "ssn.");
    try expectFmt("000-00-0012", .{ .num = 12.7 }, "ssn11.");
    try expectFmt("...-..-....", .{ .num = 1234567890 }, "ssn.");
    try expectFmt("...-..-....", .{ .num = -5 }, "ssn.");
}

test "BUG-bestwidthless: a width outside the format's range is a loud ERROR" {
    // SAS 9.4 rejects each of these at compile time (ERROR 29-185 / 156-185).
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    g_nofmterr = false;
    for ([_][]const u8{ "percent3.", "percentn3.", "e6.", "dollar1.", "roman1.", "words4.", "fract3.", "date4.", "date12.", "yymmdd11.", "monyy8.", "julian4.", "time1.", "datetime6.", "dtdate10.", "dtyear5.", "weekdate2.", "qtrr2.", "nldate9.", "ssn10.", "pvalue3.", "pvalue4." }) |spec| {
        g_fmt_error = false;
        g_test_last_err = "";
        _ = try apply(a, .{ .num = 1 }, spec);
        try t.expect(formatErrored());
        try t.expect(std.mem.indexOf(u8, g_test_last_err, spec) != null);
    }
    // The smallest valid widths stay clean.
    for ([_][]const u8{ "percent4.", "e7.", "dollar2.", "roman2.", "words5.", "date5.", "date11.", "yymmdd10.", "monyy7.", "datetime7.", "dtyear4.", "nldate10.", "ssn11.", "pvalue5." }) |spec| {
        g_fmt_error = false;
        _ = try apply(a, .{ .num = 1 }, spec);
        try t.expect(!formatErrored());
    }
    g_fmt_error = false;
}
