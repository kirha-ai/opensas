//! STAT-CENTER-001: OPTIONS CENTER (the SAS default) for procedure listings.
//! Rules from batched SAS 9.4 runs (2026-11-29, invented data; PROC CANCORR,
//! SURVEYFREQ, NLIN and PRINT at LINESIZE=100, 101, 132, 171, 200, with and
//! without NOCENTER), never from opensas output:
//! - every TITLE line starts at floor((LINESIZE - length) / 2);
//! - each output table is shifted as ONE block by floor((LINESIZE - W) / 2),
//!   where W is the table's own layout width (the width its title and NOTE
//!   lines are centred over in the NOCENTER layout, which can exceed the
//!   longest printed line: CANCORR's multivariate table has W = 79 while its
//!   longest line is 70); a lone-blank spacer line stays one blank;
//! - the procedure title is centred like a title;
//! - a table's column gutters depend on LINESIZE (CANCORR prints 2-blank
//!   gutters at LINESIZE=160, 3 at 171, 4 at 200) and a table wider than
//!   LINESIZE is split into panels, so centring is NOT a text post-pass over
//!   the NOCENTER listing: each procedure has to place its own blocks;
//! - under CENTER the BY line is a dashed rule across LINESIZE with the keys
//!   centred (`---- g=1 ----`); under NOCENTER it is flush left
//!   (`proc.appendByLine`).
//! Today only PROC HPNLMOD and the CONTENTS Position table place their blocks
//! this way. Every other statistical procedure still prints the NOCENTER
//! layout; under CENTER `disclose` says so in the log (a NOTE, status
//! unchanged) instead of leaving the layout difference silent.
//! ponytail: the disclosure is per step, not per table; replace it procedure
//! by procedure as each one places its blocks with `Layout`.
const std = @import("std");
const io = @import("io.zig");
const diag = @import("diag.zig");

/// Placement of one listing under the OPTIONS in effect.
pub const Layout = struct {
    center: bool = false,
    ls: usize = 132,

    /// The options in effect; an unset LINESIZE is SAS 9.4's batch startup
    /// value 132 (`getoption('linesize','startupvalue')`, STAT-CONTENTS-001).
    pub fn current() Layout {
        return .{ .center = io.global_center, .ls = if (io.global_linesize == 0) 132 else io.global_linesize };
    }

    /// Left margin of a block (or title) of layout width `width`.
    pub fn offset(l: Layout, width: usize) usize {
        return if (l.center and l.ls > width) (l.ls - width) / 2 else 0;
    }

    /// Append `text` shifted as one block of layout width `width`; empty and
    /// lone-blank lines are not shifted.
    pub fn block(l: Layout, a: std.mem.Allocator, out: *std.ArrayList(u8), text: []const u8, width: usize) !void {
        const off = l.offset(width);
        var it = std.mem.splitScalar(u8, text, '\n');
        var first = true;
        while (it.next()) |ln| {
            if (!first) try out.append(a, '\n');
            first = false;
            if (ln.len > 0 and !std.mem.eql(u8, ln, " ")) try out.appendNTimes(a, ' ', off);
            try out.appendSlice(a, ln);
        }
    }

    /// One centred (CENTER) or flush-left (NOCENTER) line, e.g. a TITLE.
    pub fn line(l: Layout, a: std.mem.Allocator, out: *std.ArrayList(u8), text: []const u8) !void {
        try out.appendNTimes(a, ' ', l.offset(text.len));
        try out.appendSlice(a, text);
        try out.append(a, '\n');
    }
};

/// Statistical procedures whose listing does not yet place its blocks under
/// OPTIONS CENTER (surveyed 2026-11-29: every SAS/STAT procedure opensas
/// dispatches except HPNLMOD, which honours CENTER and LINESIZE).
const nocenter_only = [_][]const u8{
    "aceclus",    "adaptivereg", "anova",       "bchoice",        "bglimm",        "boxplot",     "calis",
    "cancorr",    "candisc",     "catmod",      "causalgraph",    "causalmed",     "causaltrt",   "cluster",
    "corresp",    "discrim",     "distance",    "factor",         "fastclus",      "fmm",         "gam",
    "gampl",      "gee",         "genmod",      "glimmix",        "glm",           "glmmod",      "glmpower",
    "glmselect",  "hpcandisc",   "hpfmm",       "hpgenselect",    "hplmixed",      "hplogistic",  "hpmixed",
    "hppls",      "hpprincomp",  "hpquantselect", "hpreg",        "hpsplit",       "iclifetest",  "icphreg",
    "inbreed",    "irt",         "kde",         "krige2d",        "lattice",       "lifereg",     "lifetest",
    "loess",      "logistic",    "mcmc",        "mds",            "mi",            "mianalyze",   "mixed",
    "modeclus",   "multtest",    "nested",      "nlin",           "nlmixed",       "npar1way",    "orthoreg",
    "phreg",      "plan",        "plm",         "pls",            "power",         "princomp",    "prinqual",
    "probit",     "psmatch",     "quantlife",   "quantreg",       "quantselect",   "reg",         "rmstreg",
    "robustreg",  "rsreg",       "score",       "seqdesign",      "seqtest",       "sim2d",       "simnormal",
    "spp",        "stdize",      "stdrate",     "stepdisc",       "surveyfreq",    "surveyimpute", "surveylogistic",
    "surveymeans", "surveyphreg", "surveyreg",  "surveyselect",   "tpspline",      "transreg",    "tree",
    "ttest",      "varclus",     "varcomp",     "variogram",
};

pub fn ignoresCenter(proc_name: []const u8) bool {
    for (nocenter_only) |p| if (std.ascii.eqlIgnoreCase(p, proc_name)) return true;
    return false;
}

/// Under OPTIONS CENTER, a statistical procedure that printed a listing in
/// the NOCENTER layout says so in the log (status unchanged).
pub fn disclose(d: *diag.Diagnostics, proc_name: []const u8, printed: bool) !void {
    if (!io.global_center or !printed or !ignoresCenter(proc_name)) return;
    var up: [32]u8 = undefined;
    const n = @min(proc_name.len, up.len);
    const name = std.ascii.upperString(up[0..n], proc_name[0..n]);
    try d.note(0, "The PROC {s} listing is printed in the NOCENTER layout; opensas does not centre it under OPTIONS CENTER (STAT-CENTER-001).", .{name});
}

test "STAT-CENTER-001 block offsets match the SAS 9.4 CENTER listings" {
    // CANCORR multivariate table (W = 79): Statistic heading at column 61 for
    // LINESIZE=200, 47 for 171, 27 for 132; NOCENTER flush left.
    try std.testing.expectEqual(@as(usize, 60), (Layout{ .center = true, .ls = 200 }).offset(79));
    try std.testing.expectEqual(@as(usize, 46), (Layout{ .center = true, .ls = 171 }).offset(79));
    try std.testing.expectEqual(@as(usize, 26), (Layout{ .center = true, .ls = 132 }).offset(79));
    try std.testing.expectEqual(@as(usize, 0), (Layout{ .center = false, .ls = 132 }).offset(79));
    // Title "T1 center ls200" (15) at 92 blanks; wider than LINESIZE: flush left.
    try std.testing.expectEqual(@as(usize, 92), (Layout{ .center = true, .ls = 200 }).offset(15));
    try std.testing.expectEqual(@as(usize, 0), (Layout{ .center = true, .ls = 10 }).offset(15));
    const a = std.testing.allocator;
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(a);
    try (Layout{ .center = true, .ls = 20 }).block(a, &out, "ab\n \n\ncd", 10);
    try std.testing.expectEqualStrings("     ab\n \n\n     cd", out.items);
}

test "STAT-CENTER-001 disclosure only under CENTER for a procedure that ignores it" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var d = diag.Diagnostics.init(arena.allocator());
    const saved = io.global_center;
    defer io.global_center = saved;
    io.global_center = false;
    try disclose(&d, "cancorr", true);
    try std.testing.expectEqual(@as(usize, 0), d.list.items.len);
    io.global_center = true;
    try disclose(&d, "hpnlmod", true);
    try disclose(&d, "print", true);
    try disclose(&d, "cancorr", false);
    try std.testing.expectEqual(@as(usize, 0), d.list.items.len);
    try disclose(&d, "CanCorr", true);
    try std.testing.expectEqual(@as(usize, 1), d.list.items.len);
    try std.testing.expect(std.mem.indexOf(u8, d.list.items[0].message, "PROC CANCORR listing is printed in the NOCENTER layout") != null);
}
