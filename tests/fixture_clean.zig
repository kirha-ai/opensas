//! Stale-output guard shared by `programs_runner.zig` and `corpus_runner.zig`
//! (GATEFIX-2).
//!
//! WHY. A fixture's generated files survive between runs: `tests/programs/
//! <name>/output/` (gitignored) and the gitignored scratch files corpus
//! fixtures write under the corpus tree. A runner that only READS those paths
//! after the program ran cannot tell "the program wrote this now" from "an
//! earlier run wrote this": when a regression makes the program stop writing
//! a member, the old file is still there and the diff passes. That hid a real
//! regression through many local gate runs while CI — a fresh checkout — was
//! red. So every run starts by removing what a previous run generated.
//!
//! WHAT MAY BE REMOVED. Only generated, untracked files inside the directory
//! the runner was pointed at. git is the authority on "tracked", so this
//! module asks git and REFUSES — the caller reports the refusal as a failure,
//! it never falls back to deleting less carefully — when
//!   - the path to clean is, or contains, a symbolic link,
//!   - the path is absolute or has a `..` component (escapes its base),
//!   - git knows a file under the path (tracked), or
//!   - git cannot be asked (not installed / not a work tree) while there IS
//!     something to clean.
//! A fresh checkout has nothing to clean, so the programs runner never spawns
//! git there and behaves exactly as before.

const std = @import("std");
const Io = std.Io;

/// A relative path that stays inside its base: non-empty, not absolute, and
/// with no empty, `.` or `..` component.
pub fn safeRel(rel: []const u8) bool {
    if (rel.len == 0 or rel[0] == '/' or rel[0] == '\\') return false;
    var it = std.mem.splitAny(u8, rel, "/\\");
    while (it.next()) |part| {
        if (part.len == 0 or std.mem.eql(u8, part, ".") or std.mem.eql(u8, part, "..")) return false;
    }
    return true;
}

/// First entry of a NUL-separated `git ls-files -z` listing that lies under
/// directory `prefix` (compared as a path prefix: `a/output` matches
/// `a/output/x.csv`, never `a/output2/x.csv`), or null.
pub fn trackedUnder(listing: []const u8, prefix: []const u8) ?[]const u8 {
    var it = std.mem.splitScalar(u8, listing, 0);
    while (it.next()) |p| {
        if (p.len > prefix.len and std.mem.startsWith(u8, p, prefix) and p[prefix.len] == '/') return p;
        if (std.mem.eql(u8, p, prefix)) return p;
    }
    return null;
}

/// `git -C <dir> ls-files -z <extra…>`: paths relative to `dir`, NUL-separated.
/// null when git cannot answer (not installed, not a work tree, non-zero exit).
pub fn gitList(gpa: std.mem.Allocator, io: Io, dir: []const u8, extra: []const []const u8) ?[]const u8 {
    var argv: std.ArrayList([]const u8) = .empty;
    defer argv.deinit(gpa);
    argv.appendSlice(gpa, &.{ "git", "-C", dir, "ls-files", "-z" }) catch return null;
    argv.appendSlice(gpa, extra) catch return null;
    const res = std.process.run(gpa, io, .{ .argv = argv.items, .stdout_limit = .limited(64 << 20) }) catch return null;
    gpa.free(res.stderr);
    if (res.term != .exited or res.term.exited != 0) {
        gpa.free(res.stdout);
        return null;
    }
    return res.stdout;
}

/// Remove the generated directory `base/rel` and everything in it. `tracked`
/// is the `git ls-files -z` listing whose paths are relative to the same
/// directory `tracked_prefix` is relative to (null: git could not be asked).
/// Returns null when the directory is gone afterwards (or never existed), else
/// the reason NOTHING was deleted. Allocations are for the message only.
pub fn cleanDir(gpa: std.mem.Allocator, io: Io, base: Io.Dir, rel: []const u8, tracked: ?[]const u8, tracked_prefix: []const u8) !?[]const u8 {
    if (!safeRel(rel))
        return try std.fmt.allocPrint(gpa, "stale-output guard REFUSED \"{s}\": not a path inside the fixture directory", .{rel});
    const st = base.statFile(io, rel, .{ .follow_symlinks = false }) catch |e| switch (e) {
        error.FileNotFound => return null, // fresh checkout: nothing to clean
        else => return try std.fmt.allocPrint(gpa, "stale-output guard REFUSED \"{s}\": cannot inspect it ({t})", .{ rel, e }),
    };
    if (st.kind == .sym_link)
        return try std.fmt.allocPrint(gpa, "stale-output guard REFUSED \"{s}\": it is a symbolic link; remove it by hand", .{rel});
    if (st.kind != .directory)
        return try std.fmt.allocPrint(gpa, "stale-output guard REFUSED \"{s}\": expected a directory", .{rel});
    const listing = tracked orelse
        return try std.fmt.allocPrint(gpa, "stale-output guard REFUSED \"{s}\": git could not list tracked files, so generated output cannot be told from source; remove it by hand", .{rel});
    if (trackedUnder(listing, tracked_prefix)) |p|
        return try std.fmt.allocPrint(gpa, "stale-output guard REFUSED \"{s}\": it contains the tracked file {s}", .{ rel, p });

    // Look before deleting: one symbolic link anywhere inside refuses the
    // whole directory, so a refusal never leaves it half-cleaned.
    {
        var d = base.openDir(io, rel, .{ .iterate = true }) catch |e|
            return try std.fmt.allocPrint(gpa, "stale-output guard REFUSED \"{s}\": cannot open it ({t})", .{ rel, e });
        defer d.close(io);
        var w = try d.walk(gpa);
        defer w.deinit();
        while (w.next(io) catch |e|
            return try std.fmt.allocPrint(gpa, "stale-output guard REFUSED \"{s}\": cannot walk it ({t})", .{ rel, e })) |ent|
        {
            if (ent.kind == .sym_link)
                return try std.fmt.allocPrint(gpa, "stale-output guard REFUSED \"{s}\": it contains the symbolic link {s}; remove it by hand", .{ rel, ent.path });
        }
    }
    base.deleteTree(io, rel) catch |e|
        return try std.fmt.allocPrint(gpa, "stale-output guard could not remove \"{s}\" ({t})", .{ rel, e });
    return null;
}

/// Remove the untracked, gitignored FILES git reports under `dir_path` (the
/// corpus scratch files a fixture regenerates on every run). `ignored` is the
/// `git -C dir_path ls-files -z --others --ignored --exclude-standard`
/// listing — git never lists a tracked file there, so a tracked file cannot be
/// reached from this function. Returns null on success, else the reason; a
/// refusal stops before deleting anything.
pub fn cleanIgnoredFiles(gpa: std.mem.Allocator, io: Io, base: Io.Dir, ignored: []const u8) !?[]const u8 {
    var it = std.mem.splitScalar(u8, ignored, 0);
    while (it.next()) |p| {
        if (p.len == 0) continue;
        if (!safeRel(p))
            return try std.fmt.allocPrint(gpa, "stale-output guard REFUSED \"{s}\": not a path inside the corpus directory", .{p});
        const st = base.statFile(io, p, .{ .follow_symlinks = false }) catch |e| switch (e) {
            error.FileNotFound => continue,
            else => return try std.fmt.allocPrint(gpa, "stale-output guard REFUSED \"{s}\": cannot inspect it ({t})", .{ p, e }),
        };
        if (st.kind != .file)
            return try std.fmt.allocPrint(gpa, "stale-output guard REFUSED \"{s}\": it is not a regular file (a symbolic link?); remove it by hand", .{p});
    }
    it = std.mem.splitScalar(u8, ignored, 0);
    while (it.next()) |p| {
        if (p.len == 0) continue;
        base.deleteFile(io, p) catch |e| switch (e) {
            error.FileNotFound => {},
            else => return try std.fmt.allocPrint(gpa, "stale-output guard could not remove \"{s}\" ({t})", .{ p, e }),
        };
    }
    return null;
}

// --- tests -------------------------------------------------------------------

const t = std.testing;

fn exists(dir: Io.Dir, rel: []const u8) bool {
    _ = dir.statFile(t.io, rel, .{ .follow_symlinks = false }) catch return false;
    return true;
}

fn put(dir: Io.Dir, rel: []const u8) !void {
    try dir.writeFile(t.io, .{ .sub_path = rel, .data = "stale\n" });
}

test "safeRel accepts only paths that stay inside the base" {
    try t.expect(safeRel("output"));
    try t.expect(safeRel("includes/fmid2.txt"));
    try t.expect(!safeRel(""));
    try t.expect(!safeRel("/tmp/output"));
    try t.expect(!safeRel("../output"));
    try t.expect(!safeRel("a/../../output"));
    try t.expect(!safeRel("a//b"));
    try t.expect(!safeRel("./output"));
}

test "trackedUnder matches whole path components only" {
    const listing = "dm/program.sas\x00dm/expected/dm.csv\x00x/output2/keep.csv\x00y/output/keep.csv\x00";
    try t.expect(trackedUnder(listing, "dm/output") == null);
    try t.expect(trackedUnder(listing, "x/output") == null);
    try t.expectEqualStrings("y/output/keep.csv", trackedUnder(listing, "y/output").?);
    try t.expect(trackedUnder("", "dm/output") == null);
}

test "cleanDir removes a generated directory tree and is a no-op when absent" {
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    try t.expect((try cleanDir(t.allocator, t.io, tmp.dir, "output", "", "fx/output")) == null); // absent
    try tmp.dir.createDirPath(t.io, "output/sub");
    try put(tmp.dir, "output/stale.csv");
    try put(tmp.dir, "output/sub/deep.sas7bdat");
    try put(tmp.dir, "program.sas");
    try t.expect((try cleanDir(t.allocator, t.io, tmp.dir, "output", "fx/program.sas\x00", "fx/output")) == null);
    try t.expect(!exists(tmp.dir, "output"));
    try t.expect(exists(tmp.dir, "program.sas")); // a sibling is never touched
}

test "cleanDir refuses a tracked file, an unknown tracked set, a symlink and an escaping path" {
    const a = t.allocator;
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(t.io, "output");
    try put(tmp.dir, "output/stale.csv");
    try tmp.dir.createDirPath(t.io, "elsewhere");
    try put(tmp.dir, "elsewhere/precious.csv");

    // git knows a file inside -> nothing is deleted
    const r1 = (try cleanDir(a, t.io, tmp.dir, "output", "fx/output/stale.csv\x00", "fx/output")).?;
    defer a.free(r1);
    try t.expect(std.mem.indexOf(u8, r1, "tracked file fx/output/stale.csv") != null);
    try t.expect(exists(tmp.dir, "output/stale.csv"));

    // git could not be asked -> nothing is deleted
    const r2 = (try cleanDir(a, t.io, tmp.dir, "output", null, "fx/output")).?;
    defer a.free(r2);
    try t.expect(std.mem.indexOf(u8, r2, "git could not list") != null);
    try t.expect(exists(tmp.dir, "output/stale.csv"));

    // a path that leaves the fixture directory
    const r3 = (try cleanDir(a, t.io, tmp.dir, "../output", "", "fx/output")).?;
    defer a.free(r3);
    try t.expect(std.mem.indexOf(u8, r3, "REFUSED") != null);
    const r4 = (try cleanDir(a, t.io, tmp.dir, "/tmp/output", "", "fx/output")).?;
    defer a.free(r4);
    try t.expect(std.mem.indexOf(u8, r4, "REFUSED") != null);

    // a symbolic link INSIDE the directory: refused whole, nothing half-cleaned
    try tmp.dir.symLink(t.io, "../elsewhere", "output/link", .{ .is_directory = true });
    const r5 = (try cleanDir(a, t.io, tmp.dir, "output", "", "fx/output")).?;
    defer a.free(r5);
    try t.expect(std.mem.indexOf(u8, r5, "symbolic link") != null);
    try t.expect(exists(tmp.dir, "output/stale.csv"));
    try t.expect(exists(tmp.dir, "elsewhere/precious.csv"));

    // the directory ITSELF is a symbolic link: refused, its target untouched
    try tmp.dir.symLink(t.io, "elsewhere", "linked", .{ .is_directory = true });
    const r6 = (try cleanDir(a, t.io, tmp.dir, "linked", "", "fx/linked")).?;
    defer a.free(r6);
    try t.expect(std.mem.indexOf(u8, r6, "symbolic link") != null);
    try t.expect(exists(tmp.dir, "elsewhere/precious.csv"));
    try t.expect(exists(tmp.dir, "linked"));

    // a regular file where the directory should be
    const r7 = (try cleanDir(a, t.io, tmp.dir, "output/stale.csv", "", "fx/output/stale.csv")).?;
    defer a.free(r7);
    try t.expect(std.mem.indexOf(u8, r7, "expected a directory") != null);
    try t.expect(exists(tmp.dir, "output/stale.csv"));
}

test "cleanIgnoredFiles deletes listed files and refuses links and escapes before deleting any" {
    const a = t.allocator;
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(t.io, "includes");
    try put(tmp.dir, "includes/gen1.txt");
    try put(tmp.dir, "includes/gen2.txt");
    try put(tmp.dir, "includes/tracked.csv");

    // a link in the listing refuses the whole batch
    try tmp.dir.symLink(t.io, "tracked.csv", "includes/alias.txt", .{});
    const r1 = (try cleanIgnoredFiles(a, t.io, tmp.dir, "includes/gen1.txt\x00includes/alias.txt\x00")).?;
    defer a.free(r1);
    try t.expect(std.mem.indexOf(u8, r1, "REFUSED") != null);
    try t.expect(exists(tmp.dir, "includes/gen1.txt"));

    const r2 = (try cleanIgnoredFiles(a, t.io, tmp.dir, "includes/gen1.txt\x00../x.txt\x00")).?;
    defer a.free(r2);
    try t.expect(std.mem.indexOf(u8, r2, "REFUSED") != null);
    try t.expect(exists(tmp.dir, "includes/gen1.txt"));

    // the ordinary case; an already-missing entry is fine
    try t.expect((try cleanIgnoredFiles(a, t.io, tmp.dir, "includes/gen1.txt\x00includes/gen2.txt\x00includes/gone.txt\x00")) == null);
    try t.expect(!exists(tmp.dir, "includes/gen1.txt"));
    try t.expect(!exists(tmp.dir, "includes/gen2.txt"));
    try t.expect(exists(tmp.dir, "includes/tracked.csv")); // never listed, never touched
    try t.expect((try cleanIgnoredFiles(a, t.io, tmp.dir, "")) == null);
}
