//! Stale-output guard shared by `programs_runner.zig` and `corpus_runner.zig`
//! (GATEFIX-2).
//!
//! WHY. A fixture's generated files survive between runs. A runner that only
//! READS them after the program ran cannot tell "the program wrote this now"
//! from "an earlier run wrote this": when a regression makes the program stop
//! writing a member, the old file is still there and the diff passes. That
//! hid a real regression through many local gate runs while CI — a fresh
//! checkout — was red. So a run starts by removing what an earlier run
//! generated.
//!
//! WHAT MAY BE REMOVED — the complete list, nothing is ever discovered:
//!   - programs runner: the directory `<fixture>/output` of a fixture it is
//!     about to run (a directory holding a `program.sas`), whole (`cleanDir`);
//!   - corpus runner: the files named in `corpus_generated`, and only those a
//!     fixture of THIS run names in its source (`cleanFile`).
//! The first version of the corpus guard deleted "every file git reports as
//! ignored under the corpus directory". Pointed at fixture copies inside an
//! ignored directory that is every fixture, every expected file and every
//! unrelated note in it — it deleted them all. Never enumerate; name.
//!
//! REFUSALS. The caller reports a refusal as a failure; it never falls back
//! to deleting less carefully. Nothing is deleted when
//!   - the path is, or contains, a symbolic link,
//!   - the path is absolute or has a `..` component (escapes its base),
//!   - git knows the path, or a file under it (tracked), or
//!   - git could not be RUN, so tracked cannot be told from generated.
//! Outside a git work tree nothing is tracked, which is an answer, not a
//! failure: the guard works there too. Where nothing matches (a fresh
//! checkout, a directory of fixtures that name no generated file) git is not
//! even spawned and the run is exactly what it was before the guard existed.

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

/// What git says is tracked. `none` = not a git work tree (nothing can be
/// tracked there); `unknown` = git could not be run or failed otherwise.
pub const Tracked = union(enum) {
    listing: []const u8,
    none,
    unknown,
};

/// `git -C <dir> ls-files -z [-- <pathspec>]`: tracked paths relative to `dir`.
pub fn gitTracked(gpa: std.mem.Allocator, io: Io, dir: []const u8, pathspec: ?[]const u8) Tracked {
    var buf: [8][]const u8 = undefined;
    var n: usize = 0;
    for ([_][]const u8{ "git", "-C", dir, "ls-files", "-z" }) |x| {
        buf[n] = x;
        n += 1;
    }
    if (pathspec) |ps| {
        buf[n] = "--";
        buf[n + 1] = ps;
        n += 2;
    }
    const res = std.process.run(gpa, io, .{ .argv = buf[0..n], .stdout_limit = .limited(64 << 20) }) catch return .unknown;
    defer gpa.free(res.stderr);
    if (res.term == .exited and res.term.exited == 0) return .{ .listing = res.stdout };
    gpa.free(res.stdout);
    // git's own wording for "this directory is in no repository". Any other
    // failure (or a localized message) stays `unknown`, the refusing side.
    if (std.mem.indexOf(u8, res.stderr, "not a git repository") != null) return .none;
    return .unknown;
}

/// Remove the generated directory `base/rel` and everything in it.
/// `tracked` lists paths relative to the directory `tracked_prefix` is
/// relative to. Returns null when the directory is gone afterwards (or never
/// existed), else the reason NOTHING was deleted. Allocations are for the
/// message only.
pub fn cleanDir(gpa: std.mem.Allocator, io: Io, base: Io.Dir, rel: []const u8, tracked: Tracked, tracked_prefix: []const u8) !?[]const u8 {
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
    switch (tracked) {
        .unknown => return try std.fmt.allocPrint(gpa, "stale-output guard REFUSED \"{s}\": git could not be run, so generated output cannot be told from source; remove it by hand", .{rel}),
        .none => {},
        .listing => |listing| if (trackedUnder(listing, tracked_prefix)) |p|
            return try std.fmt.allocPrint(gpa, "stale-output guard REFUSED \"{s}\": it contains the tracked file {s}", .{ rel, p }),
    }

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

/// Every file the corpus runner may delete, spelled exactly as the fixtures
/// spell it (relative to the directory the runner is started in). These are
/// the untracked scratch files `bug_filenamemidstep` writes with FILE and
/// reads back with INFILE (.gitignore lists the same three as "regenerated
/// every corpus run"). Add a path here only for a file that is gitignored,
/// written by a fixture and read back by it.
pub const corpus_generated = [_][]const u8{
    "tests/corpus/includes/fmid_old.txt",
    "tests/corpus/includes/fmid_new.txt",
    "tests/corpus/includes/fmid2.txt",
};

/// Which `corpus_generated` entries does this fixture source name? Sets the
/// matching flags (never clears one), so the caller can fold a whole run.
pub fn noteGenerated(src: []const u8, wanted: *[corpus_generated.len]bool) void {
    for (corpus_generated, 0..) |p, i| {
        if (!wanted[i] and std.mem.indexOf(u8, src, p) != null) wanted[i] = true;
    }
}

/// Remove ONE generated regular file `base/rel`. `tracked` is git's answer for
/// exactly this path (a non-empty listing means it is tracked). Returns null
/// when the file is gone afterwards (or never existed), else why it was kept.
pub fn cleanFile(gpa: std.mem.Allocator, io: Io, base: Io.Dir, rel: []const u8, tracked: Tracked) !?[]const u8 {
    if (!safeRel(rel))
        return try std.fmt.allocPrint(gpa, "stale-output guard REFUSED \"{s}\": not a relative path below the working directory", .{rel});
    const st = base.statFile(io, rel, .{ .follow_symlinks = false }) catch |e| switch (e) {
        error.FileNotFound => return null,
        else => return try std.fmt.allocPrint(gpa, "stale-output guard REFUSED \"{s}\": cannot inspect it ({t})", .{ rel, e }),
    };
    if (st.kind != .file)
        return try std.fmt.allocPrint(gpa, "stale-output guard REFUSED \"{s}\": it is not a regular file (a symbolic link or a directory); remove it by hand", .{rel});
    switch (tracked) {
        .unknown => return try std.fmt.allocPrint(gpa, "stale-output guard REFUSED \"{s}\": git could not be run, so it cannot be told from a tracked file; remove it by hand", .{rel}),
        .none => {},
        .listing => |l| if (l.len != 0)
            return try std.fmt.allocPrint(gpa, "stale-output guard REFUSED \"{s}\": it is a tracked file", .{rel}),
    }
    base.deleteFile(io, rel) catch |e| switch (e) {
        error.FileNotFound => {},
        else => return try std.fmt.allocPrint(gpa, "stale-output guard could not remove \"{s}\" ({t})", .{ rel, e }),
    };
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
    try t.expect((try cleanDir(t.allocator, t.io, tmp.dir, "output", .unknown, "fx/output")) == null); // absent: git is not even needed
    try tmp.dir.createDirPath(t.io, "output/sub");
    try put(tmp.dir, "output/stale.csv");
    try put(tmp.dir, "output/sub/deep.sas7bdat");
    try put(tmp.dir, "program.sas");
    try t.expect((try cleanDir(t.allocator, t.io, tmp.dir, "output", .{ .listing = "fx/program.sas\x00" }, "fx/output")) == null);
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
    const r1 = (try cleanDir(a, t.io, tmp.dir, "output", .{ .listing = "fx/output/stale.csv\x00" }, "fx/output")).?;
    defer a.free(r1);
    try t.expect(std.mem.indexOf(u8, r1, "tracked file fx/output/stale.csv") != null);
    try t.expect(exists(tmp.dir, "output/stale.csv"));

    // git could not be asked -> nothing is deleted
    const r2 = (try cleanDir(a, t.io, tmp.dir, "output", .unknown, "fx/output")).?;
    defer a.free(r2);
    try t.expect(std.mem.indexOf(u8, r2, "git could not be run") != null);
    try t.expect(exists(tmp.dir, "output/stale.csv"));

    // a path that leaves the fixture directory
    const r3 = (try cleanDir(a, t.io, tmp.dir, "../output", .{ .listing = "" }, "fx/output")).?;
    defer a.free(r3);
    try t.expect(std.mem.indexOf(u8, r3, "REFUSED") != null);
    const r4 = (try cleanDir(a, t.io, tmp.dir, "/tmp/output", .{ .listing = "" }, "fx/output")).?;
    defer a.free(r4);
    try t.expect(std.mem.indexOf(u8, r4, "REFUSED") != null);

    // a symbolic link INSIDE the directory: refused whole, nothing half-cleaned
    try tmp.dir.symLink(t.io, "../elsewhere", "output/link", .{ .is_directory = true });
    const r5 = (try cleanDir(a, t.io, tmp.dir, "output", .{ .listing = "" }, "fx/output")).?;
    defer a.free(r5);
    try t.expect(std.mem.indexOf(u8, r5, "symbolic link") != null);
    try t.expect(exists(tmp.dir, "output/stale.csv"));
    try t.expect(exists(tmp.dir, "elsewhere/precious.csv"));

    // the directory ITSELF is a symbolic link: refused, its target untouched
    try tmp.dir.symLink(t.io, "elsewhere", "linked", .{ .is_directory = true });
    const r6 = (try cleanDir(a, t.io, tmp.dir, "linked", .{ .listing = "" }, "fx/linked")).?;
    defer a.free(r6);
    try t.expect(std.mem.indexOf(u8, r6, "symbolic link") != null);
    try t.expect(exists(tmp.dir, "elsewhere/precious.csv"));
    try t.expect(exists(tmp.dir, "linked"));

    // a regular file where the directory should be
    const r7 = (try cleanDir(a, t.io, tmp.dir, "output/stale.csv", .{ .listing = "" }, "fx/output/stale.csv")).?;
    defer a.free(r7);
    try t.expect(std.mem.indexOf(u8, r7, "expected a directory") != null);
    try t.expect(exists(tmp.dir, "output/stale.csv"));
}

test "cleanDir outside a git work tree: nothing is tracked, the generated directory goes, siblings stay" {
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(t.io, "output");
    try put(tmp.dir, "output/stale.csv");
    try put(tmp.dir, "program.sas");
    try put(tmp.dir, "my-notes.txt");
    try tmp.dir.createDirPath(t.io, "expected");
    try put(tmp.dir, "expected/a.csv");
    try t.expect((try cleanDir(t.allocator, t.io, tmp.dir, "output", .none, "fx/output")) == null);
    try t.expect(!exists(tmp.dir, "output"));
    try t.expect(exists(tmp.dir, "program.sas"));
    try t.expect(exists(tmp.dir, "my-notes.txt"));
    try t.expect(exists(tmp.dir, "expected/a.csv"));
}

test "corpus_generated names only scratch files under tests/corpus/includes" {
    for (corpus_generated) |p| {
        try t.expect(safeRel(p));
        try t.expect(std.mem.startsWith(u8, p, "tests/corpus/includes/"));
        try t.expect(std.mem.endsWith(u8, p, ".txt"));
        // never a fixture, never an expected file: those sit directly in a
        // corpus directory, this is one level below, in includes/
        try t.expect(std.mem.indexOfScalar(u8, p["tests/corpus/includes/".len..], '/') == null);
    }
}

test "noteGenerated selects only the generated files a fixture source names" {
    var wanted = [_]bool{false} ** corpus_generated.len;
    noteGenerated("data a; x=1; run;\nproc print; run;\n", &wanted);
    noteGenerated("libname o \"tests/corpus/includes\";\ninfile \"tests/corpus/includes/ei_roundtrip.csv\";\n", &wanted);
    for (wanted) |w| try t.expect(!w); // nothing named -> nothing may be deleted
    noteGenerated("infile \"tests/corpus/includes/fmid2.txt\" truncover;\n", &wanted);
    for (corpus_generated, wanted) |p, w| try t.expectEqual(std.mem.endsWith(u8, p, "fmid2.txt"), w);
}

test "the corpus guard cannot reach a fixture, an expected file or a note in the directory it is pointed at" {
    // The reported data loss: fixture copies inside an ignored directory.
    // The guard takes NO directory listing any more — the only deletions are
    // cleanFile calls for corpus_generated entries a source names — so the
    // whole run is replayed here against a copy and everything must survive.
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(t.io, "fx");
    try tmp.dir.writeFile(t.io, .{ .sub_path = "fx/one.sas", .data = "data a; x=1; run;\n" });
    try put(tmp.dir, "fx/one.txt");
    try put(tmp.dir, "fx/my-notes.txt");
    var wanted = [_]bool{false} ** corpus_generated.len;
    noteGenerated("data a; x=1; run;\n", &wanted);
    for (corpus_generated, wanted) |p, w| if (w) {
        try t.expect((try cleanFile(t.allocator, t.io, tmp.dir, p, .none)) == null);
    };
    try t.expect(exists(tmp.dir, "fx/one.sas"));
    try t.expect(exists(tmp.dir, "fx/one.txt"));
    try t.expect(exists(tmp.dir, "fx/my-notes.txt"));
}

test "cleanFile deletes one untracked regular file and refuses everything else" {
    const a = t.allocator;
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(t.io, "inc/sub");
    try put(tmp.dir, "inc/gen.txt");
    try put(tmp.dir, "inc/keep.csv");

    try t.expect((try cleanFile(a, t.io, tmp.dir, "inc/absent.txt", .unknown)) == null); // absent: no git needed

    const r1 = (try cleanFile(a, t.io, tmp.dir, "inc/gen.txt", .{ .listing = "inc/gen.txt\x00" })).?; // tracked
    defer a.free(r1);
    try t.expect(std.mem.indexOf(u8, r1, "tracked file") != null);
    const r2 = (try cleanFile(a, t.io, tmp.dir, "inc/gen.txt", .unknown)).?; // git not runnable
    defer a.free(r2);
    try t.expect(std.mem.indexOf(u8, r2, "git could not be run") != null);
    const r3 = (try cleanFile(a, t.io, tmp.dir, "../gen.txt", .none)).?; // escapes
    defer a.free(r3);
    const r4 = (try cleanFile(a, t.io, tmp.dir, "/tmp/gen.txt", .none)).?; // absolute
    defer a.free(r4);
    const r5 = (try cleanFile(a, t.io, tmp.dir, "inc/sub", .none)).?; // a directory
    defer a.free(r5);
    try tmp.dir.symLink(t.io, "keep.csv", "inc/alias.txt", .{});
    const r6 = (try cleanFile(a, t.io, tmp.dir, "inc/alias.txt", .none)).?; // a symbolic link
    defer a.free(r6);
    for ([_][]const u8{ r3, r4, r5, r6 }) |r| try t.expect(std.mem.indexOf(u8, r, "REFUSED") != null);
    try t.expect(exists(tmp.dir, "inc/gen.txt"));
    try t.expect(exists(tmp.dir, "inc/keep.csv"));
    try t.expect(exists(tmp.dir, "inc/alias.txt"));
    try t.expect(exists(tmp.dir, "inc/sub"));

    // untracked inside a work tree, and outside any work tree
    try t.expect((try cleanFile(a, t.io, tmp.dir, "inc/gen.txt", .{ .listing = "" })) == null);
    try t.expect(!exists(tmp.dir, "inc/gen.txt"));
    try put(tmp.dir, "inc/gen.txt");
    try t.expect((try cleanFile(a, t.io, tmp.dir, "inc/gen.txt", .none)) == null);
    try t.expect(!exists(tmp.dir, "inc/gen.txt"));
    try t.expect(exists(tmp.dir, "inc/keep.csv")); // the neighbour is never touched
}
