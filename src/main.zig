//! CLI — the whole pipeline, wired end to end: read a `.sas` file, split it into
//! DATA/PROC steps, and for each run lexer → parser → executor. The listing
//! (`proc print` tables, ``) goes to stdout and the SAS log (`put`,
//! NOTEs, messages) to stderr (D-037).
//!
//! Step framing is C3's job: the parser (A2) parses one step's *body* and knows
//! nothing of `data name;` / `proc …;`. We split the token stream at `data`/
//! `proc` keywords that sit on a statement boundary — safe because the lexer
//! emits `datalines` content as `.data_line` tokens, so a `data` buried in raw
//! data never looks like a keyword. Datasets a step creates are kept in a
//! `Library` so a later step's `set` finds them.
//!
//! `interpret` is deliberately IO-free (arena in, byte buffer out) so the whole
//! pipeline is unit-testable under `zig build test`; only `main` touches files
//! and stdout. Corpus programs check the listing in `<name>.txt` and, when they
//! write to the log, `<name>.log`.
//!
//! ponytail: no dataset options (`data x(keep=…)`), no PROC but PRINT, and the
//! PRINT layout is a plain aligned table, not SAS's exact listing — grow with
//! the corpus. Unsupported features print `UNSUPPORTED: <feature>` to stderr,
//! the marker the corpus runner reads to name the next backlog task.

const std = @import("std");
const Io = std.Io;
const sas = @import("sas");
const build_options = @import("build_options"); // build.zig: `-Dversion=` / git describe / "dev" (GH#10)

const Token = sas.lexer.Token;
const max_file: Io.Limit = .limited(1 << 31);

pub fn main(init: std.process.Init) !void {
    const a = init.arena.allocator();
    const io = init.io;

    const args = try init.minimal.args.toSlice(a);
    // Parse `--sasautos <dir>` (autocall library) anywhere in the args; the one
    // non-flag arg is the input `.sas`. `$SASAUTOS` is the fallback. A command
    // line that names no program to run is the user's error: exit 1 (D-009).
    var file: ?[]const u8 = null;
    var graphics_dir: ?[]const u8 = null;
    var sasautos: ?[]const u8 = init.environ_map.get("SASAUTOS");
    var ai: usize = 1;
    while (ai < args.len) : (ai += 1) {
        if (std.mem.eql(u8, args[ai], "--sasautos")) {
            if (ai + 1 >= args.len or args[ai + 1].len == 0) usageExit("--sasautos requires a directory", "");
            ai += 1;
            sasautos = args[ai];
        } else if (std.mem.eql(u8, args[ai], "--graphics-dir")) {
            if (ai + 1 >= args.len or args[ai + 1].len == 0) usageExit("--graphics-dir requires a directory", "");
            ai += 1;
            graphics_dir = args[ai];
        } else if (std.mem.eql(u8, args[ai], "--version") or std.mem.eql(u8, args[ai], "-V")) {
            // GH#10 ISS-versionflag: SHORT-CIRCUIT before the input file is even
            // opened — `sas --version anything.sas` still prints, and the old
            // behavior ("sas: cannot read --version (FileNotFound)") left a
            // release binary with no way to name itself (the issue template
            // demands a Version from every reporter). stdout, not the log:
            // scripts capture it; `return` exits 0, a clean run.
            var vbuf: [256]u8 = undefined;
            var vfw = stdoutWriter(io, &vbuf);
            vfw.interface.print("opensas {s}\n", .{build_options.version}) catch {};
            vfw.interface.flush() catch {};
            return;
        } else if (args[ai].len > 1 and args[ai][0] == '-') {
            usageExit("unknown option ", args[ai]);
        } else if (file == null) {
            file = args[ai];
        } else {
            usageExit("only one program file may be given, also got ", args[ai]);
        }
    }
    if (file == null) usageExit("no program file", "");
    sas.macro.setAutocallDir(sasautos);

    const src = Io.Dir.cwd().readFileAlloc(io, file.?, a, max_file) catch |e| {
        std.debug.print("sas: cannot read {s} ({t})\n", .{ file.?, e });
        std.process.exit(1);
    };

    var diags = sas.diag.Diagnostics.init(a);
    var out: std.ArrayList(u8) = .empty;
    interpretNative(a, &out, &diags, src, io, graphics_dir) catch |e| {
        // A propagated lex/parse/exec error already recorded a located diagnostic
        // via diags.fail() — render() below prints `ERROR(Ln): …`. Only emit the
        // bare error-name line when NO diagnostic carries the detail (e.g.
        // OutOfMemory), so we don't duplicate a location-less `ERROR: LexError`
        // above the real one (DIAG-lexloc). exit(1) still fires below via
        // diags.hasErrors().
        if (!diags.hasErrors()) failLoud("{t}", .{e});
    };

    // stdout carries the listing; the log (PUT lines, NOTEs and messages) goes
    // to stderr, as SAS -stdio splits them (D-037).
    var buf: [4096]u8 = undefined;
    var fw = stdoutWriter(io, &buf);
    const w = &fw.interface;
    try w.writeAll(out.items);
    try w.flush();

    std.debug.print("{s}", .{try diags.takePending()}); // what no %PUT line flushed

    const rc = processExitCode(&diags);
    if (rc != 0) std.process.exit(rc);
}

/// A command line opensas cannot act on: say why, show the usage, exit 1.
fn usageExit(why: []const u8, what: []const u8) noreturn {
    std.debug.print("opensas: {s}{s}\nusage: opensas [--sasautos <dir>] [--graphics-dir <dir>] <file.sas>\n", .{ why, what });
    std.process.exit(1);
}

/// THE exit code for a finished run — D-009, including its ABORT override.
/// 0 clean, 1 explicit warning condition or user-program error (parse/exec/data errors
/// reported via `diags`, or a format error via `format.formatErrored`), 2 opensas
/// defect/gap (any UNSUPPORTED: path — `failLoud`'s `g_failed` or proc's
/// unsupported → `diag.gapHit()` — plus a caught propagated defect). A gap
/// outranks a user error so a calling agent files an opensas issue on 2 and fixes
/// the SAS on 1. (CLIN-failloud: a fail-loud still exits non-zero.)
///
/// ABORT ABEND n / ABORT RETURN n (D-009, BUG-abortreturncode) outranks all of
/// it: the user's ABORT halted the session and their return code becomes the
/// process exit code, deliberately NOT confined to {0,1,2}.
///
/// BUG-wasmignoresabortrc — this is a FUNCTION, and pub, because it had been
/// COPIED: `wasm.zig` open-coded the two signals and `diag.exitCode` but not the
/// abort line above it, so `abort return 3` returned 1 on that surface. The
/// arithmetic was never the problem (audit §6/I5); the duplication was.
pub fn processExitCode(diags: *const sas.diag.Diagnostics) u8 {
    if (sas.exec.g_abort_rc) |arc| return arc;
    const gap = g_failed or sas.diag.gapHit();
    const user_err = diags.hasErrors() or diags.warning_status or sas.format.formatErrored();
    return sas.diag.exitCode(gap, user_err);
}

/// BUG-iostreamclobber: stdout MUST be a STREAMING writer, not the positional
/// default (`File.Writer.init` → pwrite at a tracked offset starting at 0).
/// Under `sas prog.sas > log 2>&1` (stdout+stderr share one file) positional
/// writes collided with stderr's own offset-0 start and the streams overwrote
/// each other — silently losing/corrupting PROC PRINT tables and PUT output.
/// Streaming mode writes at the shared OS file position, so combined streams
/// interleave in write order like real SAS.
fn stdoutWriter(io: Io, buf: []u8) Io.File.Writer {
    return .initStreaming(.stdout(), io, buf);
}

/// Set when an unsupported PROC/statement is hit, so `main` exits non-zero.
/// pub + reset per run for the wasm build (wasm.zig runs many programs per load).
pub var g_failed: bool = false;

/// TEST-quietnoise: negative tests exercise the fail-loud path but must not spam
/// stderr (it hides a REAL failure in the green gate). In a test build the message
/// is CAPTURED here for the test to assert on; the CLI (is_test=false) still prints
/// `ERROR:` to stderr and exits non-zero — fail-loud is unchanged.
var g_test_err_buf: [512]u8 = undefined;
pub var g_test_last_err: []const u8 = "";

/// Emit a SAS-style `ERROR:` line to the log (stderr) and mark the run failed.
/// `g_failed` is the GAP half of D-009 (→ rc 2, "file an opensas issue"), so
/// this is for UNSUPPORTED paths ONLY — a user error uses `userErr` below.
fn failLoud(comptime fmt: []const u8, args: anytype) void {
    g_failed = true;
    if (@import("builtin").is_test) {
        g_test_last_err = std.fmt.bufPrint(&g_test_err_buf, fmt, args) catch "fail-loud message too long";
    } else {
        std.debug.print("ERROR: " ++ fmt ++ "\n", args);
    }
}

/// DEC-abortrcvsD009 — `failLoud`'s D-009 sibling for the OTHER class: the
/// user's SAS is wrong (they named a data set/libref that is not there, or gave
/// a format the column's type forbids), so the run exits **1** ("fix your SAS"),
/// not 2 ("file an opensas issue"). `failLoud` was doing double duty for both
/// classes, which put PROC PRINT's `Data set X is not sorted…` at rc 2 while the
/// six proc.zig sites emitting the BYTE-IDENTICAL message sat at rc 1.
/// Routing through `diags` is what makes it rc 1 (main's `user_err` reads
/// `diags.hasErrors()`), and it deliberately matches those twins exactly — a
/// plain step error, so errhalt/syntax-check treats a PRINT error like a MEANS
/// error. Under `is_test` the captured reporter holds it, never stderr (D-003).
fn userErr(diags: *sas.diag.Diagnostics, comptime fmt: []const u8, args: anytype) void {
    diags.report(.err, 0, fmt, args) catch {};
}

/// Native CLI graphics sessions are scoped to one interpretation. The bare
/// `interpret` path (unit tests / corpus) keeps its numerical-consumer contract.
fn interpretNative(a: std.mem.Allocator, out: *std.ArrayList(u8), diags: *sas.diag.Diagnostics, src: []const u8, io: Io, graphics_dir: ?[]const u8) !void {
    var graphics = sas.proc.native_graphics.Session{ .arena = a, .io = io, .diags = diags, .cli_dir = graphics_dir, .listing = &ods_listing };
    native_graphics_session = &graphics;
    defer native_graphics_session = null;
    try interpret(a, out, diags, src, io);
}

/// Embedded/wasm graphics: same ODS GRAPHICS ON/OFF gating as the CLI, but SVGs
/// stay in memory (`svgs`) instead of being written under a directory. D-022's
/// "embedded interpreters supply their own plot consumer".
pub fn interpretEmbedded(a: std.mem.Allocator, out: *std.ArrayList(u8), diags: *sas.diag.Diagnostics, src: []const u8, svgs: *std.ArrayList(sas.proc.native_graphics.Graphic)) !void {
    var graphics = sas.proc.native_graphics.Session{ .arena = a, .diags = diags, .listing = &ods_listing };
    native_graphics_session = &graphics;
    defer native_graphics_session = null;
    // Hand over what was drawn even when the run stops with an error: the
    // listing of the earlier steps is shown, so their plots must be too.
    defer svgs.appendSlice(a, graphics.retained.items) catch {};
    try interpret(a, out, diags, src, null);
}

fn backingAllocator() std.mem.Allocator {
    return if (@import("builtin").target.cpu.arch.isWasm())
        std.heap.wasm_allocator
    else
        std.heap.page_allocator;
}

/// Run a whole `.sas` source, appending all program output to `out`. `io` is
/// null for the pure-in-memory path (unit tests, corpus programs); with an `Io`,
/// LIBNAME datasets are preloaded up front into per-dataset arenas (with
/// step-level fallback for runtime LIBNAMEs / macro-generated names) and
/// written after the run. True lazy loading is deferred to a follow-up PR.
pub fn interpret(a: std.mem.Allocator, out: *std.ArrayList(u8), diags: *sas.diag.Diagnostics, src: []const u8, io: ?Io) !void {
    // Drop any user format catalog from a prior run — it points into that run's
    // (now-freed) arena, and `format.apply` reads the global catalog (PROC FORMAT
    // reinstalls its own this run) — plus format.zig's other run-scoped globals
    // (BUG-fmterrorneverreset: g_fmt_error, g_nofmterr; see resetPerRun there).
    ods_capture = .{ .backing = backingAllocator(), .persist_arena = a };
    defer ods_capture.deinit();
    ods_listing = .{};
    sas.format.resetPerRun();
    sas.functions.resetPerRun(); // drop prior-run prx/dsfns/hashing handles (taste #12)
    sas.io.resetOptions(); // a prior run's OPTIONS (LINESIZE=, MISSING=, OBS=, …) must not leak
    sas.macro.resetPerRun(); // …nor its SASAUTOS= / NOMAUTOSOURCE (the CLI list is kept)
    sas.diag.resetGap(); // clear the per-run opensas-gap flag (D-009 exit code)
    sas.pdv.setValidVarName(.v7); // VALIDVARNAME is session state; default is V7 for each interpret() run.
    // …and resetGap's TWIN gap flag (BUG-fmterrorneverreset): `gap` is `g_failed
    // or gapHit()`, so clearing only one half left the other sticky. wasm.zig was
    // clearing this itself — i.e. the reset list had been COPIED, which is how the
    // format flags above came to leak there.
    g_failed = false;
    sas.exec.g_abort_rc = null; // clear any prior run's ABORT (BUG-abortreturncode)
    temporary_filenames = .empty;
    read_time_temps = .empty;
    temp_alloc = a;
    defer cleanupTemporaryFilenames();
    fileref_count = 0; // new session: drop prior-run filerefs (their name/path slices point into the prior run's freed arena — wasm runs many programs per load)
    var lib = sas.exec.Library.init(a);
    lib.backing = backingAllocator(); // GH#123: each stored dataset owns its own arena
    lib.diags = diags; // GH#15: so a read-only-libref output access reports LOUD
    sas.functions.bindLibrary(&lib); // BUG-sclbind: give SCL fns the live Library
    defer lib.deinit();
    defer lib.wipeOutputIntents();

    // Datasets read from a directory libname are loaded read-only: track their
    // object pointers so writeLibOutputs never writes an unmodified input back
    // (stray `.sas7bdat` churn that shadows an edited `.csv`) — E-sas7write-noreadback.
    var loaded_ro: std.ArrayList(*sas.dataset.Dataset) = .empty;
    var damaged: std.StringHashMap(void) = .init(a);

    // One up-front expand (throwaway diags, discarded output) purely to discover
    // LIBNAME declarations, preload literal `lib.member` inputs, and load
    // FMTSEARCH catalogs. Its expanded text and tokens live in `setup_arena`
    // and are freed immediately once setup finishes; parsed datasets own their
    // own arenas (GH#123).
    var libref_list: std.ArrayList(Libref) = undefined;
    {
        var setup_arena = std.heap.ArenaAllocator.init(backingAllocator());
        defer setup_arena.deinit();
        const sa = setup_arena.allocator();
        var junk = sas.diag.Diagnostics.init(sa);
        // GH#104: this speculative expansion precedes PROC FORMAT. Its format
        // lookups must not print to stderr or set the run's format error flag.
        // Restore error handling before any real step or macro is evaluated.
        const setup_expanded = setup: {
            const saved = sas.format.nofmterr();
            sas.format.setNoFmtErr(true);
            defer sas.format.setNoFmtErr(saved);
            break :setup sas.macro.expand(sa, src, &junk) catch "";
        };
        // GH#17 ISS-macrolinemap: if the macro processor transformed the source at all,
        // every line the run reports is a POST-EXPANSION offset (macro bodies/%do add
        // newlines the source never had), so diag marks those positions `(expanded Lnn)`
        // instead of a bare `(Lnn)` that masquerades as — and gets line-mapped into — a
        // source/macro file. A no-op macro pass (plain program) leaves expanded==src, so
        // ordinary syntax errors keep their true, unmarked source line.
        diags.expansion_space = !std.mem.eql(u8, src, setup_expanded);
        var setup_toks = sas.lexer.tokenize(sa, setup_expanded, &junk) catch &[_]Token{};
        // Mutable at runtime: an EXECUTED libname statement re-binds its libref for
        // every later step (GAP-proccopy); the setup pass holds FIRST declarations.
        libref_list = try parseLibnames(a, diags, setup_toks); // GAP-libnameopt: the option-level fail-loud fires in THIS pre-pass
        const librefs = libref_list.items;
        try syncReadonlyRefs(a, &lib, librefs); // GH#15: which librefs reject output access
        setup_toks = try coalesceLibrefs(sa, setup_toks, librefs);
        // BUG-existdisk: bind the libname map so EXIST() can disk-probe a member
        // nothing preloaded (a name built only inside macro text never appears as a
        // literal `lib.ds` token below). Empty for pure-in-memory runs (io == null).
        try bindDiskRefs(a, librefs, io != null);
        if (io) |iov| try loadLibInputs(a, iov, &lib, librefs, setup_toks, &loaded_ro, &damaged, diags, .preload);
        // GH#34 ISS-fmtcatalog: load user format DEFINITIONS from each OPTIONS
        // FMTSEARCH= libref's `formats.sas7bcat` so PUT/vvalue/attached formats decode.
        try loadFmtCatalogs(a, setup_toks, librefs);
    }

    // TITLE/FOOTNOTE accumulate across the whole run.
    var globals: Globals = .{};

    // INTERLEAVE macro expansion with execution (BUG-runtimemacroscope +
    // BUG-macrointerleave): expand one raw chunk, but flush-and-run each expanded
    // step at its `run;`/`quit;` boundary (via `expandExec` → `interleaveStep`) so a
    // CALL SYMPUT inside a macro's data step is visible to the SAME body's later
    // `%do &var`. Any trailing remainder (unterminated final step / pure-macro
    // output) is run afterwards. CALL SYMPUT vars feed back into the session so
    // later macro code (%put/%if/%do &n) sees them.
    var session = sas.macro.Session.init(a, diags);
    session.setFilerefResolver(findFileref);
    session.setFilerefBinder(registerFilerefReadTime);
    session.setFilerefTempBinder(registerTemporaryFilenameReadTime);
    session.setFilerefClearer(clearFileref);
    // PATHNAME() resolves filerefs through the same registry (BUG-pathnamefileref).
    sas.functions.fileref_path_fn = findFileref;
    defer sas.functions.fileref_path_fn = null;
    // GH#13 GAP-callexecutemacro: publish the run's Session to the macro layer
    // so exec.zig's CALL EXECUTE can macro-process its argument at CALL TIME
    // (Macro Language: Reference printed p.123 — macro elements execute
    // immediately, the SAS statements they generate are deferred to the step
    // boundary). Cleared on the way out: the hook is process-global and a
    // stale pointer to this stack slot would outlive the arena.
    sas.macro.setLiveSession(&session);
    defer sas.macro.setLiveSession(null);
    const chunks = try rawSegments(a, src);
    var ctx = StepCtx{
        .a = a,
        .out = out,
        .lib = &lib,
        .diags = diags,
        .globals = &globals,
        .io = io,
        .librefs = &libref_list,
        .session = &session,
        .loaded_ro = &loaded_ro,
        .damaged = &damaged,
    };
    // NOTE-chunkrelativelineno: chunks tile src contiguously, so track the
    // source line each chunk starts at (1 + newlines before it).
    var chunk_line: usize = 1;
    for (chunks) |chunk| {
        if (ctx.ended) break; // ENDSAS in an earlier chunk ended the session
        ctx.line_off = chunk_line - 1;
        var mit = lib.macro_vars.iterator();
        while (mit.next()) |e| try session.seedVar(e.key_ptr.*, e.value_ptr.*);

        const remainder = try session.expandExec(chunk, &ctx, interleaveStep);
        try runExpanded(&ctx, remainder);
        chunk_line += std.mem.count(u8, chunk, "\n");
    }
    // STAT-PLAN-004: a PROC PLAN left open at the end of the program.
    try sas.plan.finish(diags);

    if (io) |iov| try writeLibOutputs(a, iov, &lib, libref_list.items, loaded_ro.items);
}

/// State the interleaved step-runner needs, passed through `expandExec` as an
/// opaque pointer so the macro layer can call back at each step boundary.
const StepCtx = struct {
    a: std.mem.Allocator,
    out: *std.ArrayList(u8),
    lib: *sas.exec.Library,
    diags: *sas.diag.Diagnostics,
    globals: *Globals,
    io: ?Io,
    librefs: *std.ArrayList(Libref), // mutable: runtime libname re-binds (GAP-proccopy)
    session: *sas.macro.Session,
    loaded_ro: *std.ArrayList(*sas.dataset.Dataset),
    // NOTE-truncreadmsg: two-level names whose member file was PRESENT but
    // unreadable (already reported once, naming the real cause) — later
    // loadLibInputs passes skip the re-read AND the re-report.
    damaged: *std.StringHashMap(void),
    reg_session: ?sas.reg.Session = null,
    glm_session: ?sas.glm.Session = null,
    ended: bool = false, // ENDSAS seen: stop reading input, exit normally (BUG-endsasexit)
    // NOTE-chunkrelativelineno (QA tick312 F3): the current raw chunk's start
    // line in src, minus 1 — tokenize restarts line numbering per chunk, so a
    // diagnostic after the first top-level `run;` was reported CHUNK-RELATIVE
    // (a typo on source line 9 came out as L3).
    line_off: usize = 0,
    // BUG-libnamedircreate (GH#118b): libref names whose LIBNAME target
    // directory is currently missing (checked once per EXECUTED libname
    // statement by `syncInvalidRef`, mirrored into `lib.invalid_refs`).
    // Rebuilt incrementally — NOT a full rescan each call — so re-binding one
    // libref never re-emits another libref's already-reported NOTE.
    invalid_refs: std.ArrayList([]const u8) = .empty,
};

/// The doc's step-halt NOTE, shared verbatim by the FAILING step (GH#3
/// ISS-steperrhalt NOTE parity) and by each syntax-check-skipped step
/// (BUG-errhalt). Trailing period per Language Reference: Concepts Ch.8
/// Examples 8.2/8.4/8.8 — the log's old bare wording dropped it.
const step_halt_note = "The SAS System stopped processing this step because of errors.";

/// The LAST literal `yearcutoff=<n>` value in this slice's OPTIONS statements,
/// or null when none is present (the common slice: no second pass, no extra
/// work). Statement-boundary walk, not `segments()`: it must run BEFORE the
/// segment loop exists to consume, and it reads only — no segs, no reports.
/// A mid-step (hoisted) OPTIONS is seen too: it takes effect for its step's
/// compile, the same claim the hoisting itself is justified by.
fn pendingYearcutoff(toks: []const Token) ?i64 {
    var found: ?i64 = null;
    var i: usize = 0;
    while (i < toks.len) : (i += 1) {
        const boundary = i == 0 or toks[i - 1].tag == .semicolon;
        if (!boundary or toks[i].tag != .name or !eqi(toks[i].text, "options")) continue;
        var j = i + 1;
        while (j < toks.len and toks[j].tag != .semicolon) : (j += 1) {
            if (toks[j].tag == .name and eqi(toks[j].text, "yearcutoff") and
                j + 2 < toks.len and toks[j + 1].tag == .eq and toks[j + 2].tag == .number)
            {
                found = std.fmt.parseInt(i64, toks[j + 2].text, 10) catch null;
            }
        }
        i = j; // the +1 lands past the ';'
    }
    return found;
}

/// Run one slice of already-expanded source: tokenize, split into steps, execute
/// each (or apply a global statement), then feed any CALL SYMPUT vars it created
/// back into the macro session.
fn runExpanded(ctx: *StepCtx, text: []const u8) sas.diag.Error!void {
    const a = ctx.a;
    var sql_cont = ctx.session.takeSqlContinuation(); // BUG-sqlintomacrotiming
    var toks = sas.lexer.tokenize(a, text, ctx.diags) catch |e| {
        // The step never ran, but it failed: &SYSERR/&SYSCC take its code.
        if (e != error.OutOfMemory) try ctx.session.stepEnded(textStepCode(text));
        return e;
    };
    // NOTE-chunkrelativelineno: `text` is one rawSegments chunk (or a step
    // flushed from it), so its lines number from 1 — shift them back to
    // absolute source lines. Only when NO macro pass transformed the source:
    // with transformation the number is a post-expansion offset, honestly
    // marked `(expanded Lnn)` by GH#17 — shifting that would mislabel twice.
    if (!ctx.diags.expansion_space and ctx.line_off > 0) {
        for (toks) |*t| t.line += ctx.line_off;
    }
    // BUG-yearcutoffflushorder: a global OPTIONS statement flushes TOGETHER
    // WITH the step it precedes (one run;/quit; blob out of rawSegments), but a
    // '…'d date LITERAL in the step resolves during THIS tokenize — before the
    // segment loop below dispatches the OPTIONS statement — so it windowed
    // under the PRIOR cutoff while the step's exec-time informat reads (running
    // later) already saw the new one: one step, two windows. Real SAS windows
    // both under the new cutoff (probe: `options yearcutoff=1950; a='26oct49'd;
    // b=input('01jan49',date9.);` — a=2049 AND b=2049, never 1949/2049). So
    // when this slice carries a literal YEARCUTOFF=, wire it and RE-TOKENIZE
    // before anything compiles: the option state is in effect before the
    // step's tokens exist. handleGlobal below stays the authority — it
    // re-applies the identical value with no diagnostics, still fails LOUD on
    // garbage (this pre-pass deliberately skips non-numeric values for it),
    // and still covers `yearcutoff=&v` (macro.zig resolves the & during
    // expansion, so a bound value arrives here already literal). Re-lex into a
    // SCRATCH reporter: identical text, so pass 1 already recorded every
    // diagnostic this pass could add — never double-report. ponytail: a
    // yearcutoff AFTER the step in the same (remainder) slice pre-applies to
    // that whole slice; real-SAS ordering there is untestable, and the old
    // tokenize-first behavior for it was equally arbitrary.
    if (pendingYearcutoff(toks)) |n| {
        if (n != sas.format.yearCutoff()) {
            sas.format.setYearCutoff(n);
            var junk = sas.diag.Diagnostics.init(a);
            toks = try sas.lexer.tokenize(a, text, &junk);
            if (!ctx.diags.expansion_space and ctx.line_off > 0) {
                for (toks) |*t| t.line += ctx.line_off;
            }
        }
    }
    toks = try coalesceLibrefs(a, toks, ctx.librefs.items);
    // Built-in samples must never shadow an explicitly assigned SASHELP libref.
    if(findLibref(ctx.librefs.items,"sashelp")==null) try sas.sashelp.loadReferenced(a,ctx.lib,toks);
    if (try sas.anova.continuation(.{ .resolve_fileref = &findFileref, .arena = a, .lib = ctx.lib, .diags = ctx.diags, .capture = &ods_capture, .listing = &ods_listing, .graphics = native_graphics_session, .listing_titles = ctx.globals }, ctx.out, toks)) return;
    // STAT-PLAN-004: an open PROC PLAN takes the leading PLAN statements.
    if (try sas.plan.continuation(.{ .resolve_fileref = &findFileref, .arena = a, .lib = ctx.lib, .diags = ctx.diags, .capture = &ods_capture, .listing = &ods_listing, .graphics = native_graphics_session, .listing_titles = ctx.globals }, ctx.out, toks)) |n| {
        if (n >= toks.len or toks[n].tag == .eof) return;
        toks = toks[n..];
    }
    try sas.catmod.applyTitles(a, ctx.globals, ctx.diags, toks);
    if (try sas.catmod.continuation(.{ .resolve_fileref = &findFileref, .arena = a, .lib = ctx.lib, .diags = ctx.diags, .capture = &ods_capture, .listing = &ods_listing, .graphics = native_graphics_session, .listing_titles = ctx.globals }, ctx.out, toks)) return;
    if (ctx.glm_session) |*session| {
        if (toks.len > 0 and toks[0].tag == .name and sas.glm.continuationKeyword(toks[0].text)) {
            const pcx: sas.proc.ProcCtx = .{ .resolve_fileref = &findFileref, .arena = a, .lib = ctx.lib, .diags = ctx.diags, .capture = &ods_capture, .listing = &ods_listing, .graphics = native_graphics_session };
            if (!try session.continuation(pcx, toks)) {
                ctx.glm_session = null;
                if (ctx.reg_session == null and ctx.glm_session == null) ctx.lib.releaseRetiredHold();
            }
            return;
        }
    }
    if (ctx.reg_session) |*session| {
        if (sas.reg.continuationStart(toks)) {
            const pcx: sas.proc.ProcCtx = .{ .resolve_fileref = &findFileref, .arena = a, .lib = ctx.lib, .diags = ctx.diags, .capture = &ods_capture, .listing = &ods_listing, .graphics = native_graphics_session };
            var discard: std.ArrayList(u8) = .empty;
            // STAT-ODSSEL-001: REG does not route its objects; see runProc.
            const named = ods_listing.open and ods_listing.named() and !ods_listing.onlyGraphs();
            const output = if (!named and ods_listing.accepts("reg")) ctx.out else &discard;
            const more = try session.continuation(pcx, output, toks);
            if (!more) {
                ctx.reg_session = null;
                if (ctx.reg_session == null and ctx.glm_session == null) ctx.lib.releaseRetiredHold();
            }
            if (named and discard.items.len > 0) return sas.proc.failGap(ctx.diags, 0, "ODS SELECT/EXCLUDE of individual output objects is not implemented for PROC reg; its listing was not printed", .{});
            return;
        }
    }
    const segs = try segments(a, toks, ctx.diags);
    for (segs) |seg| {
        // BUG-sqlintomacrotiming (GH#129): macro.zig ran the earlier statements
        // of this PROC SQL step ahead of a macro trigger (sqlIntoFlush); this
        // segment is the SAME source step continuing. One step, so one
        // step-halt NOTE and one &SYSERR (the worst of its parts).
        const sql_part = !seg.global and !seg.bad and !seg.endsas and sql_cont;
        if (sql_part) sql_cont = false;
        if (seg.global) {
            // NOTE-globalstmtunresolved: a top-level global statement never
            // passes bindStepVars (that is the step path), so discharge the
            // pending unresolved-&name warnings HERE — late binding cannot
            // apply (no prior step exists in the chunk), the same reasoning
            // that makes %PUT warnable (Macro Language Ref. printed p.152).
            // A HOISTED mid-step global skips this: its tokens remain in the
            // step, where bindStepVars already discharges them — warning here
            // too would say it twice. Before any handling: SAS's word scanner
            // warns when the resolution fails, ahead of the statement itself.
            if (!seg.hoisted) try sas.macro.warnUnresolvedIn(toks[seg.start..seg.end], ctx.diags);
            // Global statements (libname/options/title) still apply in
            // syntax-check mode, as in real SAS.
            // GAP-proccopy: an EXECUTED libname statement re-binds the libref
            // for every later step (a real XPT-export macro points xptfile at a
            // NEW .xpt per %do iteration; first-declaration-wins wrote all 27
            // members through one path). Execution order governs from here on.
            if (eqi(toks[seg.start].text, "libname")) {
                // null diags: options were already validated by the whole-program
                // pre-pass (GAP-libnameopt) — re-reporting here would double-count.
                const nl = try parseLibnames(a, null, toks[seg.start..seg.end]);
                for (nl.items) |lr| try rebindLibref(ctx, lr);
            }
            const gmark = ctx.diags.count();
            try handleGlobal(a, ctx.globals, ctx.diags, ctx.session, toks[seg.start..seg.end]);
            // A global statement that fails (an unknown OPTIONS name) raises
            // &SYSCC to 1012, a warning to 4; &SYSERR keeps the last step's code.
            try ctx.session.raiseCondition(diagCode(ctx.diags, gmark, 1012));
        } else if (seg.bad) {
            // BUG-opencodestmtswallow: the unrecognized open-code statement,
            // reported LOUD in source position — steps BEFORE it ran; this .err
            // then errhalt-skips every later step (BUG-errhalt), matching SAS
            // batch (ERROR 180-322 → syntax-check mode).
            const bt = toks[seg.start];
            if (eqi(bt.text, "missing") and (seg.start + 1 >= seg.end or toks[seg.start + 1].tag != .eq)) {
                // BUG-missingstmtwrongclass: the MISSING statement (Language Reference: Concepts printed
                // p.519, a worked example shown TWICE) is VALID SAS opensas
                // doesn't implement → a named gap, rc 2 (D-009) — not
                // "your SAS is not valid in open code" rc 1. Same message as
                // parser.zig's DATA-step arm (D-009 consistency rule: the twin
                // settles by internal consistency). `missing = 5;` keeps the
                // generic open-code error (the `=` guard).
                sas.diag.markGap();
                try ctx.diags.report(.err, bt.line, "the MISSING statement (special missing values) is not supported", .{});
            } else {
                try ctx.diags.report(.err, bt.line, "Statement is not valid or it is used out of proper order: {s} (open code)", .{bt.text});
            }
            // SAS 9.4: an invalid open-code statement (ERROR 180-322) sets
            // &SYSCC to 3000 and leaves &SYSERR at the last step's code.
            try ctx.session.raiseCondition(3000);
        } else if (seg.endsas) {
            // BUG-endsasexit: ENDSAS terminates the session NORMALLY (Language Reference: Concepts
            // p.10/p.487 step boundary) — stop reading input, keep the exit
            // code whatever the steps before it earned (0 on a clean run).
            // Later segments in this slice were never even scanned; later
            // chunks and the CALL EXECUTE queue check ctx.ended below.
            ctx.ended = true;
            break;
        } else if (ctx.diags.hasStepErrors() and ctx.diags.syntax_check) {
            // Syntax-check mode (BUG-errhalt): after any STEP ERROR, later
            // DATA/PROC steps are skipped — real SAS batch behavior. A truncated
            // intermediate must not flow on into a plausible-looking clinical
            // dataset (a real MH run wrote 310 wrong obs to TARGET; CLIN-failloud).
            // GH#3 ISS-steperrhalt: `options nosyntaxcheck;` opts OUT for the rest
            // of the run (D-024) — the gate then never fires and the steps below
            // run. Global statements still apply while steps are being skipped
            // (branch above), so a mid-program toggle takes effect immediately.
            if (!sql_part) try ctx.diags.note(0, step_halt_note, .{});
        } else {
            // GH#3 ISS-steperrhalt: under NOSYNTAXCHECK the run continues past an
            // earlier step's error, so spend the stale step-errors FIRST —
            // exec.zig's compile gates and commitOut's not-replaced rule key on
            // hasStepErrors() believing anything older was already skipped here.
            // The diagnostics stay recorded: the log and the exit code are
            // unchanged (fail loud), only the poison is spent. A no-op under the
            // default, where this branch is unreachable with live step errors
            // (the gate above skips instead).
            if (!ctx.diags.syntax_check) ctx.diags.spendStepErrors();
            ctx.reg_session = null; // a new DATA/PROC step terminates REG
            ctx.glm_session = null; // and retained GLM state
            ctx.lib.releaseRetiredHold();
            // GH#68: every DATA/PROC step starts by resetting &SYSINFO to 0
            // (SAS 9.4: it reads 0 after any step following a PROC COMPARE,
            // and survives global statements); PROC COMPARE then sets it. This
            // is the run-time value (SYMGET, the next chunk's macro text); the
            // step's own macro text was reset by macro.zig's process().
            try ctx.lib.setMacroVar("sysinfo", "0");
            const step_mark = ctx.diags.count();
            defer {
                const code = stepCode(ctx.diags, step_mark, toks[seg.start..seg.end]);
                (if (sql_part) ctx.session.stepContinued(code) else ctx.session.stepEnded(code)) catch {};
            }
            const bound_toks = try sas.macro.bindStepVars(a, toks[seg.start..seg.end], &ctx.lib.macro_vars, ctx.diags);
            const step_toks = try sas.parser.mergeWhereAugments(a, bound_toks, ctx.diags) orelse {
                try ctx.diags.note(0, step_halt_note, .{});
                continue;
            };
            if (unresolvedCall(step_toks)) |t| {
                try ctx.diags.report(.err, t.line, "Statement is not valid or it is used out of proper order: {s}", .{t.text});
                try ctx.diags.note(0, step_halt_note, .{});
                continue;
            }
            // Step-level disk loading (GH#123): load any two-level members this
            // step references that were not seen during upfront preload (e.g.
            // macro-generated names or a runtime LIBNAME earlier in the chunk).
            if (ctx.io) |iov| {
                const load_toks = try coalesceLibrefs(a, step_toks, ctx.librefs.items);
                try loadLibInputs(a, iov, ctx.lib, ctx.librefs.items, load_toks, ctx.loaded_ro, ctx.damaged, ctx.diags, .step);
                if (ctx.diags.hasStepErrors()) {
                    try ctx.diags.note(0, step_halt_note, .{});
                    continue;
                }
            }
            // PROC COPY runs here, not in runProc: it needs the CURRENT libref
            // bindings and Io to write through them eagerly (GAP-proccopy).
            // GAP-sqlglobalstmt: PROC SQL hands its OPTIONS/FILENAME/LIBNAME
            // statements back here, each when the step reaches it.
            {
                const saved_sql_global = sas.sql.global_stmt;
                sas.sql.global_stmt = .{ .ctx = ctx, .run = &sqlGlobalStmt };
                defer sas.sql.global_stmt = saved_sql_global;
                ctx.lib.beginStep();
                defer ctx.lib.endStep();
                if (step_toks.len > 1 and eqi(step_toks[0].text, "proc") and eqi(step_toks[1].text, "copy")) {
                    try runProcCopy(ctx, step_toks);
                } else try runStep(a, ctx.out, ctx.lib, ctx.diags, step_toks, ctx.globals, ctx.io, ctx.librefs.items, &ctx.reg_session, &ctx.glm_session);
            }
            if (ctx.reg_session == null and ctx.glm_session == null) ctx.lib.releaseRetiredHold();
            // NOTE parity (GH#3 ISS-steperrhalt): real SAS ends the FAILING step
            // ITSELF with the same NOTE the later skipped steps get (Language
            // Reference: Concepts Ch.8 Examples 8.2/8.4/8.8) — opensas used to
            // print it only for the SKIPPED ones. Reaching this branch proves no
            // step error was live at entry (the gate skips otherwise;
            // NOSYNTAXCHECK spent them), so a NOTE here is THIS step's own.
            if (ctx.diags.hasStepErrors()) try ctx.diags.note(0, step_halt_note, .{});
        }
    }
    // CALL EXECUTE drain (FEAT-callexecute): the current step(s) finished — now
    // run the program text CALL EXECUTE queued, FIFO. Queued code may itself
    // CALL EXECUTE (appends to the same queue), so pop-and-run until empty.
    // ponytail: recursion depth = queue chain length (each nested runExpanded
    // drains the rest); fine for realistic call-execute fan-out, convert to a
    // flat worklist if a program ever queues thousands of fragments.
    // Queued fragments are GENERATED text, not a source chunk — keep their
    // fragment-relative lines rather than shifting them into this chunk's
    // source range (pre-existing behavior). Save/restore: this runExpanded may
    // itself be an interleaveStep flush mid-chunk, and the chunk's later steps
    // still need the offset.
    const saved_off = ctx.line_off;
    ctx.line_off = 0;
    while (ctx.lib.execute_queue.items.len > 0) {
        if (ctx.ended) break; // ENDSAS ended the session: queued code never runs
        const qtext = ctx.lib.execute_queue.orderedRemove(0);
        try runExpanded(ctx, qtext);
    }
    ctx.line_off = saved_off;
    var mit = ctx.lib.macro_vars.iterator();
    while (mit.next()) |e| try ctx.session.seedVar(e.key_ptr.*, e.value_ptr.*);
}

/// GAP-sqlglobalstmt — an OPTIONS / FILENAME / LIBNAME statement met inside a
/// PROC SQL step (`sql.global_stmt`). SAS 9.4 runs it where it stands, so it
/// takes the SAME path as the open-code global segment in `runExpanded`: a
/// LIBNAME re-binds its libref, then `handleGlobal` applies or rejects the
/// statement. PROC SQL is not in the hoist scan (`segments`), so this is the
/// one place the statement is handled (D-014: nothing is skipped unhandled).
/// A LIBNAME also loads the members the REST of the step reads through it;
/// the step's own load ran before the libref existed.
fn sqlGlobalStmt(ctx_ptr: *anyopaque, stmt: []const Token, rest: []const Token) sas.diag.Error!void {
    const ctx: *StepCtx = @ptrCast(@alignCast(ctx_ptr));
    if (eqi(stmt[0].text, "libname")) {
        // null diags: the whole-program pre-pass validated the options (GAP-libnameopt).
        const nl = try parseLibnames(ctx.a, null, stmt);
        for (nl.items) |lr| try rebindLibref(ctx, lr);
        if (ctx.io) |iov| try loadLibInputs(ctx.a, iov, ctx.lib, ctx.librefs.items, rest, ctx.loaded_ro, ctx.damaged, ctx.diags, .sql_step);
    }
    const gmark = ctx.diags.count();
    try handleGlobal(ctx.a, ctx.globals, ctx.diags, ctx.session, stmt);
    try ctx.session.raiseCondition(diagCode(ctx.diags, gmark, 1012));
}

/// The first `%word` in a step's own statements: a macro call that did not
/// resolve, left as text (SAS 9.4: a syntax error). TITLE, FOOTNOTE and the
/// other global statements are passed over; they keep the text.
fn unresolvedCall(toks: []const Token) ?Token {
    var i: usize = 0;
    var stmt_start = true;
    while (i < toks.len) : (i += 1) {
        const t = toks[i];
        if (stmt_start and t.tag == .name and sas.parser.isMidStepSkippable(t.text)) {
            while (i + 1 < toks.len and toks[i].tag != .semicolon) i += 1;
        } else if (t.tag == .name and t.text.len > 1 and t.text[0] == '%') return t;
        stmt_start = toks[i].tag == .semicolon;
    }
    return null;
}

/// &SYSERR for the step whose diagnostics start at `mark` (SAS 9.4): 0 clean,
/// 4 when it warned, and when it failed 1012 for a DATA step or PROC SQL, 3000
/// for any other PROC. A NOTE (invalid data, a missing-value note) counts
/// nothing: `x=input('abc',8.)` leaves &SYSERR 0.
fn stepCode(diags: *const sas.diag.Diagnostics, mark: usize, toks: []const Token) u32 {
    const is_proc = toks.len > 0 and eqi(toks[0].text, "proc");
    const sql = is_proc and toks.len > 1 and eqi(toks[1].text, "sql");
    return diagCode(diags, mark, if (is_proc and !sql) 3000 else 1012);
}

/// The failure code of a step whose text could not be tokenized: 3000 when
/// it opens with PROC (other than PROC SQL), else 1012.
fn textStepCode(text: []const u8) u32 {
    var it = std.mem.tokenizeAny(u8, text, " \t\r\n;");
    const first = it.next() orelse return 1012;
    if (!eqi(first, "proc")) return 1012;
    const second = it.next() orelse return 3000;
    return if (second.len >= 3 and eqi(second[0..3], "sql") and (second.len == 3 or !std.ascii.isAlphanumeric(second[3]))) 1012 else 3000;
}

/// `err_code` when an ERROR was recorded at or after `mark`, 4 for a WARNING,
/// else 0.
fn diagCode(diags: *const sas.diag.Diagnostics, mark: usize, err_code: u32) u32 {
    var code: u32 = 0;
    for (diags.list.items[@min(mark, diags.list.items.len)..]) |d| switch (d.severity) {
        .err => return err_code,
        .warning => code = 4,
        .note => {},
    };
    return code;
}

/// Callback invoked from macro expansion at each `run;`/`quit;` boundary. The
/// macro buffer is cleared+reused after we return, so dupe the text (tokens and
/// dataset metadata may hold slices into it). Lex/parse/exec errors are already
/// recorded in `diags` (→ non-zero exit); swallow them so expansion continues.
fn interleaveStep(ctx_ptr: *anyopaque, text: []const u8) std.mem.Allocator.Error!void {
    const ctx: *StepCtx = @ptrCast(@alignCast(ctx_ptr));
    if (ctx.ended) return; // ENDSAS ended the session (BUG-endsasexit)
    const owned = try ctx.a.dupe(u8, text);
    runExpanded(ctx, owned) catch |e| switch (e) {
        error.OutOfMemory => return error.OutOfMemory,
        // BUG-sqlerrorswallow: swallowing here lets macro expansion continue to
        // the next run;/quit; boundary — safe ONLY because the error path is
        // supposed to have recorded a located diagnostic first (→ non-zero exit).
        // Some paths break that invariant: PROC SQL's select-list column resolver
        // returns error.ParseError with NO diag (sql.zig resolveCol …orelse return),
        // so a SELECT of a non-existent column silently skipped the proc and exited
        // 0. If nothing was recorded, surface the error loudly so it can't hide.
        else => if (!ctx.diags.hasErrors()) {
            // GAP-gapsexitingone §5d: an error with NO diagnostic is OUR defect,
            // never the user's — the CLI surface of this same invariant
            // (runFile's `failLoud("{t}")`, audit §2 row 67) already exits 2, and
            // D-009 requires the same exit code for this error on both paths.
            // The report is still swallowed for macro continuation, as before.
            sas.diag.markGap();
            try ctx.diags.report(.err, 0, "step ended with an unreported error ({t}) and was skipped", .{e});
        },
    };
}

const Libref = struct { name: []const u8, dir: []const u8, readonly: bool };

/// GAP-ebnfrcwrongclass: DOCUMENTED LIBNAME statement options that real SAS
/// 9.4 runs clean but opensas does not implement — the rc-2 subset of the
/// catch-all below (the message already NAMES the option; only the class
/// moves, same shape as proc.zig's isFreqTablesGapOption split). Members,
/// each with its printed-page citation:
///   INENCODING= / OUTENCODING= — Procedures Guide `=== pdf 582/583 ===`
///     (printed pp. 532-533): the CVP example's own
///     `LIBNAME outlib 'SAS-library' outencoding="…";` is shown in the log
///     assigned CLEAN on "Engine: V9"; Table 17.9 (COPY) names both as
///     LIBNAME options. opensas does no transcoding → named gap.
///   CVPMULTIPLIER= — Procedures Guide printed p.1566 (`=== pdf 1616 ===`):
///     "read about the CVPMULTIPLIER= option" — the CVP family's LIBNAME
///     option; real SAS runs it clean (it implies the CVP engine).
/// NOT members: plain `cvp=` (the tick431 row's premise — the docs document
/// the CVP ENGINE, Statements Ref printed p.221, which the engine arm above
/// already gaps; no `CVP=` LIBNAME OPTION exists in the docs, so it keeps the
/// typo class), and the open-ended SAS/ACCESS engine-option set
/// (audit-exitcodecontract.md:653 — an unlicensed real SAS rejects those too,
/// never a false rc 2).
fn isDocLibnameGapOpt(opt: []const u8) bool {
    inline for (.{ "inencoding", "outencoding", "cvpmultiplier" }) |o|
        if (eqi(opt, o)) return true;
    return false;
}

/// Collect `libname NAME "dir" [access=readonly];` declarations. These sit at
/// the top level (before the first data/proc step), so the step loop skips them.
/// Collect `libname NAME "dir" [access=readonly];` declarations. These sit at
/// statement level but bind session-wide, so they're collected in a pre-pass.
/// `diags` is non-null ONLY at the whole-program pre-pass (GAP-libnameopt):
/// the option-list validation fires THERE — once per program over the fully
/// expanded source — never in the segment re-bind (which passes null, so an
/// executed libname isn't double-reported) and never in the statement loops
/// (they keep skipping LIBNAME per isMidStepSkippable, D-014 — BUG-libnamemidstepboth).
fn parseLibnames(a: std.mem.Allocator, diags: ?*sas.diag.Diagnostics, toks: []const Token) !std.ArrayList(Libref) {
    var list: std.ArrayList(Libref) = .empty;
    for (toks, 0..) |t, i| {
        const boundary = i == 0 or toks[i - 1].tag == .semicolon;
        if (!(boundary and t.tag == .name and eqi(t.text, "libname"))) continue;
        if (i + 2 >= toks.len or toks[i + 1].tag != .name) continue; // libref name
        // The path string may be preceded by an engine keyword: `libname x [xport] "…"`.
        var pi = i + 2;
        while (pi < toks.len and toks[pi].tag != .semicolon and toks[pi].tag != .string) pi += 1;
        if (pi >= toks.len or toks[pi].tag != .string) {
            // STAT-FREQ-020: the path-less engine form `libname td teradata
            // server=… ;` is how a DBMS table reaches PROC FREQ in-database
            // computation (S154 ch.47 "In-Database Computation"). It used to
            // fall through here SILENTLY — no engine check, the libref never
            // bound, and the run carried on as if the statement were inert.
            // Same split as the path arm below: opensas has no SAS/ACCESS
            // engine, so the statement is rejected at the statement.
            if (diags) |d| if (toks[i + 2].tag == .name) {
                const eng = toks[i + 2].text;
                if (!eqi(eng, "clear") and !eqi(eng, "list") and !eqi(eng, "base") and
                    !eqi(eng, "v9") and !eqi(eng, "xport"))
                {
                    if (isDocLibEngine(eng)) {
                        sas.diag.markGap();
                        try d.report(.err, toks[i + 2].line, "LIBNAME engine {s} is not supported (BASE/V9/XPORT only)", .{eng});
                    } else {
                        try d.report(.err, toks[i + 2].line, "The {s} engine cannot be found.", .{eng});
                    }
                }
            };
            continue;
        }
        // NOTE-libnameengine (D-015 silent superset): the engine keyword used
        // to be accepted and SKIPPED — member format is sniffed from the file
        // extension, so `libname t boguseng "x";` ran CLEAN where SAS errors
        // "The BOGUSENG engine cannot be found." Allowlist = the engines for
        // the formats opensas implements: BASE and its documented alias V9
        // (native dir/.sas7bdat — "V9 is an alias for the BASE engine",
        // Procedures Guide p.1032) and XPORT (transport files — "use the XPORT
        // keyword to specify the XPORT engine", Procedures Guide p.531).
        // Engines the doc names but opensas does NOT implement (CVP/JMP/JSON/
        // WebDAV — Statements Ref p.221 stubs — XML, SPDE, ORACLE, …) are
        // REJECTED AT THE STATEMENT, not accepted-and-failed-later: the engine
        // slot is advisory today (format comes from the extension), so there
        // IS no later loud point — deferring is the same silent swallow.
        if (pi > i + 2 and toks[i + 2].tag == .name) {
            const eng = toks[i + 2].text;
            if (!eqi(eng, "base") and !eqi(eng, "v9") and !eqi(eng, "xport")) {
                if (diags) |d| {
                    // GAP-gapsexitingone §5d SPLIT: a DOCUMENTED base engine
                    // opensas does not implement (the list above: JSON/XML/SPDE/
                    // CVP/JMP/WebDAV) is a gap — real SAS 9.4 finds the engine
                    // and runs — so rc 2 with a message that says "not
                    // supported"; "cannot be found" mis-describes it and rc 1
                    // would tell the agent to fix valid SAS. An UNKNOWN name
                    // (a typo, or a SAS/ACCESS engine an unlicensed SAS also
                    // rejects — ORACLE degrades here, never a false rc 2) keeps
                    // SAS's own rc-1 wording.
                    if (isDocLibEngine(eng)) {
                        sas.diag.markGap();
                        try d.report(.err, toks[i + 2].line, "LIBNAME engine {s} is not supported (BASE/V9/XPORT only)", .{eng});
                    } else {
                        try d.report(.err, toks[i + 2].line, "The {s} engine cannot be found.", .{eng});
                    }
                }
            }
        }
        var readonly = false;
        // GAP-libnameopt: the option list AFTER the path string gains a real
        // final else. It used to be one scan for the bare WORD "readonly"
        // anywhere before the `;` — so `libname x "p" bogusopt=1;` ran clean
        // (the audit probe) and a typo'd `acces=readonly` silently LEFT THE
        // LIB UNPROTECTED (it did match the value word, hiding the typo).
        // Classes (SAS 9.4 Language Reference, LIBNAME statement):
        //   ACCESS=READONLY — HONOURED: writes to the lib error "read-only
        //     library" (GH#15, audit probe); ACCESS=TEMP accepted (read-write).
        //   COMPRESS= / REUSE= — INERT: on-disk storage properties a reader
        //     is transparent to; opensas holds datasets in memory and writes
        //     csv/xpt through its own drivers, uncompressed either way.
        //   INENCODING=/OUTENCODING=/CVPMULTIPLIER= — DOCUMENTED, clean in
        //     real SAS, unimplemented here → NAMED rc-2 gap (isDocLibnameGapOpt).
        //   anything else — a typo or an unfiled engine option → LOUD at rc 1,
        //     naming it.
        var j = pi + 1;
        while (j < toks.len and toks[j].tag != .semicolon) {
            if (toks[j].tag == .name and eqi(toks[j].text, "access") and
                j + 2 < toks.len and toks[j + 1].tag == .eq and toks[j + 2].tag == .name)
            {
                const v = toks[j + 2].text;
                if (eqi(v, "readonly")) {
                    readonly = true;
                } else if (eqi(v, "temp")) {
                    // accepted — behaves read-write (audit probe)
                } else if (diags) |d| {
                    try d.report(.err, toks[j].line, "Invalid value for the ACCESS= LIBNAME option.", .{});
                }
                j += 3;
            } else if (toks[j].tag == .name and (eqi(toks[j].text, "compress") or eqi(toks[j].text, "reuse")) and
                j + 2 < toks.len and toks[j + 1].tag == .eq and toks[j + 2].tag == .name)
            {
                j += 3; // INERT storage-property pair, per the header comment
            } else if (toks[j].tag == .name and eqi(toks[j].text, "sqlgeneration")) {
                // STAT-FREQ-020: the chapter names LIBNAME as a place for
                // SQLGENERATION=; SAS 9.4M9 assigns `libname bx base "…"
                // sqlgeneration=dbms;` clean. Inert for the
                // same reason as the OPTIONS arm: no DBMS tables exist here.
                // An invalid value is SAS's `ERROR 23-7: Invalid value for the
                // SQLGENERATION option.` + `Error in the LIBNAME statement.`
                // (probe: `sqlgeneration=bogus`, rc 1); a missing or
                // unobserved value class was not probed → gap.
                switch (sqlgenerationValue(toks, j + 1)) {
                    .ok => |n| j += 1 + n,
                    .invalid => {
                        if (diags) |d| {
                            try d.report(.err, toks[j].line, "Invalid value for the SQLGENERATION option.", .{});
                            try d.report(.err, toks[j].line, "Error in the LIBNAME statement.", .{});
                        }
                        while (j < toks.len and toks[j].tag != .semicolon) j += 1;
                    },
                    .missing, .unverified => {
                        if (diags) |d| {
                            sas.diag.markGap();
                            try d.report(.err, toks[j].line, "LIBNAME option SQLGENERATION= value form is not supported (unverified)", .{});
                        }
                        while (j < toks.len and toks[j].tag != .semicolon) j += 1;
                    },
                }
            } else {
                if (diags) |d| {
                    // The documented-but-unimplemented set is OUR gap (rc 2,
                    // D-009) — a user running valid SAS must not be
                    // told their code is broken; the byte-identical message
                    // already NAMES the option. Typos and unfiled engine
                    // options keep rc 1 (never a false rc 2).
                    if (isDocLibnameGapOpt(toks[j].text)) sas.diag.markGap();
                    try d.report(.err, toks[j].line, "LIBNAME option {s} is not supported", .{toks[j].text});
                }
                // one ERROR per statement (SAS shape) — skip the rest of THIS
                // libname; the pass still collects later librefs.
                while (j < toks.len and toks[j].tag != .semicolon) j += 1;
            }
        }
        // Keep the first declaration per libref name in the pre-pass so
        // syncReadonlyRefs and bindDiskRefs agree with first-match findLibref;
        // later runtime LIBNAME statements still validate above and replace the
        // slot in execution order via rebindLibref.
        if (findLibref(list.items, toks[i + 1].text) == null)
            try list.append(a, .{ .name = try a.dupe(u8, toks[i + 1].text), .dir = try normalizeSeps(a, toks[pi].text), .readonly = readonly });
    }
    return list;
}

/// GH#34 ISS-fmtcatalog: for each `OPTIONS FMTSEARCH=` libref, read a
/// `formats.sas7bcat` catalog from its directory and append its VALUE-format
/// definitions to the catalog `format.apply` consults — so `put(x, WORKSHOP.)`
/// decodes a label instead of failing loud. Mirrors PROC FORMAT's install
/// (proc.zig runFormat) so in-program and catalog formats coexist.
/// ponytail: probes only the explicit FMTSEARCH list and only the default
/// `formats.sas7bcat` member — SAS's implicit WORK/LIBRARY search order and named
/// `lib.catalog` members aren't (the corpus always names the libref explicitly).
fn loadFmtCatalogs(a: std.mem.Allocator, toks: []const Token, librefs: []const Libref) !void {
    const refs = try parseFmtSearch(a, toks);
    if (refs.len == 0) return;
    var cats: std.ArrayList(sas.format.UserFmt) = .empty;
    for (refs) |name| {
        const lr = findLibref(librefs, name) orelse continue;
        // A libref bound straight at a `.sas7bcat` file, else `<dir>/formats.sas7bcat`.
        const path = if (sas.io.endsWithIgnoreCase(lr.dir, ".sas7bcat"))
            lr.dir
        else
            try std.fmt.allocPrint(a, "{s}/formats.sas7bcat", .{lr.dir});
        const bytes = sas.io.readFileRaw(a, path) orelse continue; // no catalog there
        const ufs = sas.sas7bcat.read(a, bytes) catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            // A present-but-unparseable catalog is an opensas gap — fail loud.
            else => {
                failLoud("cannot load format catalog {s} ({t})", .{ path, e });
                continue;
            },
        };
        try cats.appendSlice(a, ufs);
    }
    if (cats.items.len == 0) return;
    // Append to (not clobber) any already-installed formats.
    const existing = sas.format.userFormats();
    if (existing.len == 0) {
        sas.format.setUserFormats(try cats.toOwnedSlice(a));
    } else {
        var merged: std.ArrayList(sas.format.UserFmt) = .empty;
        try merged.appendSlice(a, existing);
        try merged.appendSlice(a, cats.items);
        sas.format.setUserFormats(try merged.toOwnedSlice(a));
    }
}

/// Parse the librefs from `OPTIONS FMTSEARCH=(LIB1 LIB2 …)` (or bare
/// `FMTSEARCH=LIB`). A `lib.catalog` two-level entry contributes its libref.
fn parseFmtSearch(a: std.mem.Allocator, toks: []const Token) ![]const []const u8 {
    var list: std.ArrayList([]const u8) = .empty;
    var i: usize = 0;
    while (i < toks.len) : (i += 1) {
        if (!(toks[i].tag == .name and eqi(toks[i].text, "fmtsearch"))) continue;
        var j = i + 1;
        if (j < toks.len and toks[j].tag == .eq) j += 1;
        if (j < toks.len and toks[j].tag == .lparen) {
            j += 1;
            while (j < toks.len and toks[j].tag != .rparen and toks[j].tag != .semicolon) : (j += 1) {
                if (toks[j].tag == .name) try list.append(a, toks[j].text);
                // skip a `.catalog` suffix on a two-level entry
                if (j + 2 < toks.len and toks[j + 1].tag == .dot and toks[j + 2].tag == .name) j += 2;
            }
        } else if (j < toks.len and toks[j].tag == .name) {
            try list.append(a, toks[j].text);
        }
    }
    return list.toOwnedSlice(a);
}

/// Windows-authored study programs bind librefs with `\` separators
/// (`"&XPT.\ae.xpt"` — GAP-proccopy); normalize so unix file ops see a real path.
fn normalizeSeps(a: std.mem.Allocator, p: []const u8) ![]const u8 {
    const q = try a.dupe(u8, p);
    for (q) |*c| {
        if (c.* == '\\') c.* = '/';
    }
    return q;
}

/// (Re)mirror the libref map into dsfns, so EXIST/OPEN/PATHNAME disk probes
/// and the VTABLE sweep see the CURRENT bindings. Empty when there is no Io.
fn bindDiskRefs(a: std.mem.Allocator, librefs: []const Libref, has_io: bool) !void {
    const refs = try a.alloc(sas.functions.DiskLibref, if (has_io) librefs.len else 0);
    for (refs, 0..) |*d, i| d.* = .{ .name = librefs[i].name, .dir = librefs[i].dir };
    sas.functions.bindLibrefs(refs);
}

/// GH#15: mirror the current read-only librefs into the Library, so `put`'s
/// output-access guard knows which two-level members reject creation/replacement.
/// Re-run whenever librefs change (initial parse + each runtime `libname`).
fn syncReadonlyRefs(a: std.mem.Allocator, lib: *sas.exec.Library, librefs: []const Libref) !void {
    var ro: std.ArrayList([]const u8) = .empty;
    for (librefs) |lr| if (lr.readonly) try ro.append(a, lr.name);
    lib.readonly_refs = ro.items;
}

/// Flush dirty members and pending PROC DATASETS CHANGE renames belonging to
/// `old_lr` before `old_lr` is rebound to a different directory or flipped to
/// read-only. Writes every dirty member through `old_lr` FIRST and unlinks a
/// renamed source only after a verified write of its target (and only if the
/// old name was not itself written back). When `dir_changed`, evicts all
/// `old_lr.*` members from `ctx.lib` so the rebound libref never inherits or
/// overwrites files in the new directory.
fn flushPendingChangesForLibref(ctx: *StepCtx, old_lr: Libref, dir_changed: bool) !void {
    const iov = ctx.io orelse return;
    if (sas.io.endsWithIgnoreCase(old_lr.dir, ".sas7bdat") or sas.io.endsWithIgnoreCase(old_lr.dir, ".xpt")) return;

    var written: std.ArrayList([]const u8) = .empty;
    var i: usize = 0;
    while (i < ctx.lib.names.items.len) {
        const nm = ctx.lib.names.items[i];
        const dot = std.mem.indexOfScalar(u8, nm, '.') orelse {
            i += 1;
            continue;
        };
        if (!eqi(nm[0..dot], old_lr.name)) {
            i += 1;
            continue;
        }
        const member = nm[dot + 1 ..];
        const ds = ctx.lib.sets.items[i];
        var wrote = false;
        if (!old_lr.readonly and shouldPersist(ds, ctx.loaded_ro.items)) {
            var intent = try ctx.lib.takeOutputIntent(nm);
            defer {
                if (intent) |*in| in.deinit();
            }
            const blocked = ds.write_blocked or (if (intent) |in| in.blocked else false);
            var enc_ok = true;
            if (!blocked) if (ctx.lib.encryptedMember(nm)) |em| {
                if (intent == null or intent.?.algorithm != em.algorithm) {
                    failLoud("Cannot save {s} without its original encryption settings.", .{nm});
                    enc_ok = false;
                }
            };
            if (!blocked and enc_ok) {
                var intent_ptr: ?*const sas.io.EncryptionIntent = null;
                if (intent) |*in| intent_ptr = in;
                wrote = try writeMemberWithIntent(ctx.a, iov, old_lr, member, ds, intent_ptr);
                if (wrote) try written.append(ctx.a, try ctx.a.dupe(u8, member));
            }
        }
        if (dir_changed) {
            ctx.lib.removeAt(i);
            sas.dsfns.evictDiskCacheDir(old_lr.dir, member);
        } else {
            if (wrote) ds.read_only_loaded = true;
            i += 1;
        }
    }

    var idx: usize = 0;
    while (idx < ctx.lib.pending_unlinks.items.len) {
        const u = ctx.lib.pending_unlinks.items[idx];
        if (!(sas.dsfns.dirsEqual(u.dir, old_lr.dir) and eqi(u.libref, old_lr.name))) {
            idx += 1;
            continue;
        }
        if (u.unlink_old) {
            const target_written = for (written.items) |m| {
                if (eqi(m, u.target_member)) break true;
            } else false;
            const old_written = for (written.items) |m| {
                if (eqi(m, u.old_member)) break true;
            } else false;
            if (target_written and !old_written) {
                _ = sas.io.deleteMemberFiles(ctx.a, u.dir, u.old_member, false);
            }
        }
        // Always unsuppress when dropping the pending entry: either old_member
        // was unlinked (file is gone) or the write failed (file is still on disk
        // and must stay visible instead of staying permanently hidden).
        sas.dsfns.unsuppressDiskDir(u.dir, u.old_member);
        sas.dsfns.evictDiskCacheDir(u.dir, u.old_member);
        _ = ctx.lib.pending_unlinks.swapRemove(idx);
    }
}

/// Apply one runtime `libname` statement: update the existing entry in place
/// (findLibref is first-match, so the slot must be REPLACED, not shadowed) or
/// append a brand-new libref, then re-mirror into dsfns either way.
fn rebindLibref(ctx: *StepCtx, lr: Libref) !void {
    blk: {
        for (ctx.librefs.items) |*old_ref| if (eqi(old_ref.name, lr.name)) {
            const dir_changed = !sas.dsfns.dirsEqual(old_ref.dir, lr.dir);
            const became_readonly = !old_ref.readonly and lr.readonly;
            if (dir_changed or became_readonly)
                try flushPendingChangesForLibref(ctx, old_ref.*, dir_changed);
            old_ref.* = lr;
            break :blk;
        };
        try ctx.librefs.append(ctx.a, lr);
    }
    try bindDiskRefs(ctx.a, ctx.librefs.items, ctx.io != null);
    try syncReadonlyRefs(ctx.a, ctx.lib, ctx.librefs.items); // GH#15: readonly may flip at runtime
    try syncInvalidRef(ctx, lr); // BUG-libnamedircreate GH#118b
}

/// BUG-libnamedircreate (GH#118b, GH#118a's write-side twin). opensas used to
/// create a directory-LIBNAME's missing path UNCONDITIONALLY at write time
/// (writeMemberWithIntent, below) — a typo'd libref path was silently accepted
/// and the directory conjured into existence, rc 0. Real SAS 9.4M9, WITHOUT
/// `options dlcreatedir;`: `NOTE: Library X does not exist.` at the LIBNAME
/// statement itself, then a later write against that libref ERRORS with the
/// SAME wording ("Library X does not exist.", &syserr=1012, exec.zig's
/// failInvalid) — the directory is never created. WITH the option: SAS
/// creates the missing LEVELS right there and notes it was created.
///
/// Checked once PER EXECUTED libname statement (called from `rebindLibref`,
/// which already fires for every one, first declaration included — the setup
/// pre-pass's own parseLibnames call is for INPUT preloading only and is not
/// involved here). Scoped to a plain directory libname: a single-file
/// `.sas7bdat`/`.xpt` member path, and the XPORT engine generally, are left
/// alone — see the comment on writeMemberWithIntent's XPT branch for why.
fn syncInvalidRef(ctx: *StepCtx, lr: Libref) !void {
    // A fresh libname statement re-evaluates existence even when the libref
    // NAME repeats (it may now point somewhere else) — drop any prior verdict
    // for this name before replacing it, so unrelated librefs are untouched
    // and this one's NOTE is not emitted twice.
    var i: usize = 0;
    while (i < ctx.invalid_refs.items.len) {
        if (eqi(ctx.invalid_refs.items[i], lr.name)) {
            _ = ctx.invalid_refs.swapRemove(i);
        } else i += 1;
    }
    defer ctx.lib.invalid_refs = ctx.invalid_refs.items;
    if (sas.io.endsWithIgnoreCase(lr.dir, ".xpt") or sas.io.endsWithIgnoreCase(lr.dir, ".sas7bdat")) return;
    // BUG-libnamexmkdir: an inert `X` statement ran earlier (D-022 — we parse
    // OS commands but never execute them), so a directory that "should" exist
    // by now may be one the program asked us to create and we declined. We
    // cannot tell that apart from a typo, and `dcreate()` is unsupported, so
    // refusing here would leave a program NO way to make a directory at all.
    // Stand down for the rest of the run and let the write path create it, as
    // it did before GH#118 — the X statement's own NOTE already told the user
    // the command did not run. The check still fires for the common case: a
    // program with no X statement in it.
    if (ctx.diags.os_command_declined) return;
    const iov = ctx.io orelse return; // pure in-memory runs: no disk, nothing to check
    if (Io.Dir.cwd().access(iov, lr.dir, .{})) |_| return else |_| {}
    const up = try std.ascii.allocUpperString(ctx.a, lr.name);
    if (sas.io.global_dlcreatedir) {
        if (Io.Dir.cwd().createDirPath(iov, lr.dir)) |_| {
            return ctx.diags.note(0, "Library {s} was created.", .{up});
        } else |_| {} // fall through to the does-not-exist NOTE below
    }
    try ctx.diags.note(0, "Library {s} does not exist.", .{up});
    try ctx.invalid_refs.append(ctx.a, lr.name);
}

/// `proc copy in=LIB out=LIB [memtype=data]; select m1 m2 …; run;` — the SDTM
/// XPT-export idiom (GAP-proccopy): `libname xptfile XPORT "…&member..xpt";
/// proc copy in=sasfile out=xptfile; select <member>;` per %do iteration. Each
/// selected member is written through the out= binding CURRENT at this step
/// (the per-iteration re-bind is the whole point — the end-of-run pass only
/// sees the last one). ponytail: disk-write only, the member is not registered
/// in-memory under `out.m` — a later read finds it on disk through the normal
/// libref loader. EXCLUDE / bare COPY without SELECT fail loud.
fn runProcCopy(ctx: *StepCtx, toks: []const Token) sas.diag.Error!void {
    const a = ctx.a;
    var in_name: ?[]const u8 = null;
    var out_name: ?[]const u8 = null;
    // options on the PROC COPY statement itself: `in=A out=B [memtype=data]`
    var i: usize = 2;
    while (i < toks.len and toks[i].tag != .semicolon) : (i += 1) {
        if (toks[i].tag != .name or i + 2 >= toks.len or toks[i + 1].tag != .eq) continue;
        if (eqi(toks[i].text, "in")) {
            in_name = toks[i + 2].text;
        } else if (eqi(toks[i].text, "out")) {
            out_name = toks[i + 2].text;
        } else if (!eqi(toks[i].text, "memtype") and !eqi(toks[i].text, "mt")) {
            failLoud("PROC COPY option {s} is not supported", .{toks[i].text});
            return;
        }
        i += 2;
    }
    // statements until run/quit: only SELECT (member names) is supported
    var members: std.ArrayList([]const u8) = .empty;
    while (i < toks.len) : (i += 1) {
        if (toks[i].tag == .semicolon) continue;
        if (toks[i].tag != .name or eqi(toks[i].text, "run") or eqi(toks[i].text, "quit")) break;
        if (!eqi(toks[i].text, "select")) {
            failLoud("PROC COPY statement {s} is not supported", .{toks[i].text});
            return;
        }
        i += 1;
        while (i < toks.len and toks[i].tag == .name) : (i += 1)
            try members.append(a, toks[i].text);
        if (i < toks.len and toks[i].tag != .semicolon) {
            failLoud("PROC COPY SELECT supports plain member names only", .{});
            return;
        }
    }
    // DEC-abortrcvsD009: these three are USER errors (rc 1), not gaps (rc 2) —
    // opensas implements `in=/out=/select`, and real SAS errors on all three too
    // ("The IN= option must be specified", "Libref X is not assigned", "File
    // LIB.MEM.DATA does not exist"). The mirror of 321b444e's reductio applies to
    // the unbound libref: "we might have failed to bind a libref we should have"
    // cannot demote it, or every user error would be a suspected opensas defect
    // and rc 1 would be unreachable.
    const in_lib = in_name orelse {
        userErr(ctx.diags, "PROC COPY requires in=", .{});
        return;
    };
    const out_lr = findLibref(ctx.librefs.items, out_name orelse "") orelse {
        userErr(ctx.diags, "PROC COPY out= libref is not bound", .{});
        return;
    };
    if (members.items.len == 0) {
        // ponytail: whole-library COPY needs a disk sweep of in=; add when a study uses it
        failLoud("PROC COPY without SELECT is not supported", .{});
        return;
    }
    const iov = ctx.io orelse {
        failLoud("PROC COPY needs file io", .{});
        return;
    };
    for (members.items) |m| {
        const full = try std.fmt.allocPrint(a, "{s}.{s}", .{ in_lib, m });
        if (ctx.lib.find(full) == null or ctx.lib.encryptedMember(full) != null) {
            // Check cached encrypted members too. COPY supplies no key.
            const t = [_]Token{.{ .tag = .name, .text = full, .line = toks[0].line }};
            try loadLibInputs(a, iov, ctx.lib, ctx.librefs.items, &t, ctx.loaded_ro, ctx.damaged, ctx.diags, .step);
            if (ctx.diags.hasStepErrors()) return;
        }
        // in=work members are single-level names in the library
        const ds = ctx.lib.find(full) orelse (if (eqi(in_lib, "work")) ctx.lib.find(m) else null) orelse {
            // Same condition exec.zig reports at rc 1 as `File {s} does not exist`.
            userErr(ctx.diags, "PROC COPY: {s} not found", .{full});
            return;
        };
        // BUG-libnamedircreate GH#118b: this path writes straight to disk,
        // bypassing Library.put's invalidOut guard (GAP-proccopy's own
        // "disk-write only" ponytail) — repeat the check here so a typo'd
        // out= libref fails the same way a DATA-step output to it would.
        const out_full = try std.fmt.allocPrint(a, "{s}.{s}", .{ out_lr.name, m });
        if (ctx.lib.invalidOut(out_full)) return ctx.lib.failInvalid(out_full);
        if (try writeMemberWithIntent(a, iov, out_lr, m, ds, null)) {
            if (!sas.io.endsWithIgnoreCase(out_lr.dir, ".xpt") and !sas.io.endsWithIgnoreCase(out_lr.dir, ".sas7bdat")) {
                // If `m` was a pending CHANGE target in `out_lr.dir`, its old
                // file can now be unlinked; evict any stale in-memory copy of
                // `m` in `out_lr.dir` so later reads and writeLibOutputs do not
                // shadow or overwrite the freshly copied file.
                ctx.lib.flushDeletedTarget(a, out_lr.dir, m);
                _ = ctx.lib.evictDirAliases(out_lr.dir, m);
                ctx.lib.cancelPendingUnlinkDir(out_lr.dir, m);
                sas.dsfns.unsuppressDiskDir(out_lr.dir, m);
                sas.dsfns.evictDiskCacheDir(out_lr.dir, m);
            }
            sas.dsfns.evictDiskCache(out_full);
        }
    }
}

fn findLibref(librefs: []const Libref, name: []const u8) ?Libref {
    for (librefs) |lr| if (eqi(lr.name, name)) return lr;
    return null;
}

/// Fold `<libref> . <name>` runs into a single `libref.name` token so downstream
/// parsing treats a two-level dataset name as one ordinary name.
fn coalesceLibrefs(a: std.mem.Allocator, toks: []const Token, librefs: []const Libref) ![]Token {
    var out: std.ArrayList(Token) = .empty;
    var i: usize = 0;
    while (i < toks.len) {
        // Fold `<libref>.<name>` for a declared libref, and also the implicit
        // `work.<name>` (WORK is the default library) — BUG-twolevelread.
        if (i + 2 < toks.len and toks[i].tag == .name and toks[i + 1].tag == .dot and
            toks[i + 2].tag == .name and (findLibref(librefs, toks[i].text) != null or eqi(toks[i].text, "work") or
            // STAT-SASHELP-001: a built-in SASHELP sample member reads as one
            // two-level name everywhere (PROC DATA=, SQL FROM), not only in SET.
            (eqi(toks[i].text, "sashelp") and findLibref(librefs, "sashelp") == null and sas.sashelp.isBuiltin(toks[i + 2].text))))
        {
            const text = try std.fmt.allocPrint(a, "{s}.{s}", .{ toks[i].text, toks[i + 2].text });
            try out.append(a, .{ .tag = .name, .text = text, .line = toks[i].line });
            i += 3;
        } else {
            try out.append(a, toks[i]);
            i += 1;
        }
    }
    return out.items;
}

/// Split a two-level `libref.dataset` name; null if it isn't one.
fn splitTwoLevel(librefs: []const Libref, name: []const u8) ?struct { lr: Libref, ds: []const u8 } {
    const dot = std.mem.indexOfScalar(u8, name, '.') orelse return null;
    const lr = findLibref(librefs, name[0..dot]) orelse return null;
    return .{ .lr = lr, .ds = name[dot + 1 ..] };
}

/// The parenthesized dataset-option list immediately following `toks[i]`.
fn optionTokensAt(toks: []const Token, i: usize) []const Token {
    if (i + 1 >= toks.len or toks[i + 1].tag != .lparen) return &.{};
    var depth: usize = 1;
    var j = i + 2;
    while (j < toks.len) : (j += 1) {
        if (toks[j].tag == .lparen) {
            depth += 1;
        } else if (toks[j].tag == .rparen) {
            depth -= 1;
            if (depth == 0) return toks[i + 2 .. j];
        }
    }
    return &.{};
}

// A DATA output is already readable from the library before the end-of-run
// disk write. Require the same key on those reads as on a reopened member.
fn recordEncryptedOutput(lib: *sas.exec.Library, name: []const u8, intent: *const sas.io.EncryptionIntent) !void {
    if (intent.algorithm == .none) return;
    try lib.setOutputIntent(name, intent.*);
    try lib.setEncryptedMember(name, .{ .tag = sas.exec.Library.keyTag(&intent.credential.?), .algorithm = intent.algorithm });
}

fn invalidEncryptionKey(diags: *sas.diag.Diagnostics, t: Token) !void {
    const member = try std.ascii.allocUpperString(diags.arena, t.text);
    try diags.report(.err, t.line, "Invalid ENCRYPTKEY value for {s}.DATA.", .{member});
}

/// Read every input `libref.dataset` referenced (not the `data <libref.x>`
/// target) from its `dir/dataset.csv` into the Library, so `set`/`merge` find it.
/// A MISSING member file stays silent here — SET's "File X does not exist" is
/// then truthful. A PRESENT-but-unreadable member (truncated/damaged sas7bdat/
/// xpt) is reported ONCE at the referencing token's line, naming the real cause
/// (NOTE-truncreadmsg), recorded in `damaged` so later passes neither re-read
/// nor re-report it, and the .err trips syntax-check mode before the step runs
/// — the misleading downstream "does not exist" never prints.
///
/// Encrypted inputs require ENCRYPTKEY= before the read: the loader extracts
/// it from the member's option list and hands it to the key-aware reader. A
/// successfully opened encrypted member records only a SHA-256 tag of its key
/// in the Library; a later reference to that cached member must present the
/// same key, so a correct first read cannot make a keyless/wrong-key later
/// reference succeed. Plaintext `.labels` sidecars and `.csv`/`.xpt` fallbacks
/// are never used for an encrypted request.
fn appendDatasetsLibMember(a: std.mem.Allocator, libname: []const u8, name: []const u8, line: usize, out: *std.ArrayList(Token)) !void {
    if (name.len == 0 or eqi(name, "_all_") or std.mem.indexOfScalar(u8, name, '.') != null) return;
    try out.append(a, .{ .tag = .name, .text = try std.fmt.allocPrint(a, "{s}.{s}", .{ libname, name }), .line = line });
}

/// Uppercase ASCII collation order matching SAS member ordering (A-Z before '_').
fn orderUpperAscii(a_str: []const u8, b_str: []const u8) std.math.Order {
    const n = @min(a_str.len, b_str.len);
    for (a_str[0..n], b_str[0..n]) |ca, cb| {
        const ua = std.ascii.toUpper(ca);
        const ub = std.ascii.toUpper(cb);
        if (ua != ub) return std.math.order(ua, ub);
    }
    return std.math.order(a_str.len, b_str.len);
}

/// PROC DATASETS names members relative to `LIB=member`; the generic loader
/// only sees literal `libref.member` tokens. Return qualified tokens for the
/// supported member statements inside the PROC DATASETS step so the loader
/// reads them before the step runs.
fn collectProcDatasetsLibMembers(a: std.mem.Allocator, toks: []const Token) ![]Token {
    var out: std.ArrayList(Token) = .empty;
    var i: usize = 0;
    while (i + 1 < toks.len) {
        const stmt_start = i == 0 or toks[i - 1].tag == .semicolon;
        if (!stmt_start or toks[i].tag != .name or !eqi(toks[i].text, "proc") or
            toks[i + 1].tag != .name or !eqi(toks[i + 1].text, "datasets"))
        {
            i += 1;
            continue;
        }
        var j = i + 2;
        var libname: ?[]const u8 = null;
        var datasets_noprint = false;
        while (j < toks.len and toks[j].tag != .semicolon and toks[j].tag != .eof) : (j += 1) {
            if (toks[j].tag == .name and eqi(toks[j].text, "noprint")) {
                datasets_noprint = true;
            } else if (toks[j].tag == .name and (eqi(toks[j].text, "lib") or eqi(toks[j].text, "library")) and
                j + 2 < toks.len and toks[j + 1].tag == .eq and toks[j + 2].tag == .name)
            {
                libname = toks[j + 2].text;
                j += 2;
            }
        }
        if (j >= toks.len or toks[j].tag != .semicolon) {
            i = j;
            continue;
        }
        j += 1; // past header ';'
        const ln = libname orelse {
            i = j;
            continue;
        };
        if (eqi(ln, "work")) {
            i = j;
            continue;
        }
        while (j < toks.len and toks[j].tag != .eof) {
            while (j < toks.len and toks[j].tag == .semicolon) : (j += 1) {}
            if (j >= toks.len or toks[j].tag == .eof) break;
            if (toks[j].tag == .name) {
                if (eqi(toks[j].text, "quit") or eqi(toks[j].text, "run")) {
                    while (j < toks.len and toks[j].tag != .semicolon and toks[j].tag != .eof) : (j += 1) {}
                    if (j < toks.len and toks[j].tag == .semicolon) j += 1;
                    break;
                }
                if (eqi(toks[j].text, "data") or eqi(toks[j].text, "proc")) break;
            }
            var k = j;
            while (k < toks.len and toks[k].tag != .semicolon and toks[k].tag != .eof) : (k += 1) {}
            const stmt = toks[j..k];
            if (stmt.len > 0 and stmt[0].tag == .name) {
                const kw = stmt[0].text;
                if (eqi(kw, "append")) {
                    var m: usize = 1;
                    var depth: usize = 0;
                    while (m < stmt.len) : (m += 1) {
                        if (stmt[m].tag == .lparen) {
                            depth += 1;
                            continue;
                        }
                        if (stmt[m].tag == .rparen) {
                            if (depth > 0) depth -= 1;
                            continue;
                        }
                        if (depth == 0 and m + 2 < stmt.len and stmt[m].tag == .name and
                            (eqi(stmt[m].text, "base") or eqi(stmt[m].text, "data")) and
                            stmt[m + 1].tag == .eq and stmt[m + 2].tag == .name)
                        {
                            // Skip un-coalesced two-level `lib . mem` tokens (belongs to another libref).
                            if (!(m + 3 < stmt.len and stmt[m + 3].tag == .dot))
                                try appendDatasetsLibMember(a, ln, stmt[m + 2].text, stmt[m + 2].line, &out);
                            m += 2;
                        }
                    }
                } else if (eqi(kw, "change")) {
                    var m: usize = 1;
                    while (m + 2 < stmt.len) : (m += 3) {
                        if (stmt[m].tag == .name and stmt[m + 1].tag == .eq and stmt[m + 2].tag == .name) {
                            try appendDatasetsLibMember(a, ln, stmt[m].text, stmt[m].line, &out);
                        } else break;
                    }
                } else if (eqi(kw, "modify")) {
                    if (stmt.len >= 2 and stmt[1].tag == .name and !(stmt.len >= 3 and stmt[2].tag == .dot))
                        try appendDatasetsLibMember(a, ln, stmt[1].text, stmt[1].line, &out);
                } else if (eqi(kw, "contents")) {
                    var skip_contents = datasets_noprint;
                    var m: usize = 1;
                    var depth: usize = 0;
                    while (m < stmt.len and !skip_contents) : (m += 1) {
                        if (stmt[m].tag == .lparen) {
                            depth += 1;
                        } else if (stmt[m].tag == .rparen) {
                            if (depth > 0) depth -= 1;
                        } else if (depth == 0 and stmt[m].tag == .name) {
                            if (eqi(stmt[m].text, "noprint") or
                                (eqi(stmt[m].text, "out") and m + 1 < stmt.len and stmt[m + 1].tag == .eq))
                                skip_contents = true;
                        }
                    }
                    if (!skip_contents) {
                        m = 1;
                        depth = 0;
                        while (m < stmt.len) : (m += 1) {
                            if (stmt[m].tag == .lparen) {
                                depth += 1;
                                continue;
                            }
                            if (stmt[m].tag == .rparen) {
                                if (depth > 0) depth -= 1;
                                continue;
                            }
                            if (depth == 0 and m + 2 < stmt.len and stmt[m].tag == .name and
                                eqi(stmt[m].text, "data") and stmt[m + 1].tag == .eq and stmt[m + 2].tag == .name)
                            {
                                if (!(m + 3 < stmt.len and stmt[m + 3].tag == .dot))
                                    try appendDatasetsLibMember(a, ln, stmt[m + 2].text, stmt[m + 2].line, &out);
                                m += 2;
                            }
                        }
                    }
                }
            }
            j = if (k < toks.len and toks[k].tag == .semicolon) k + 1 else k;
        }
        i = j;
    }
    return out.toOwnedSlice(a);
}

fn loadLibInputs(a: std.mem.Allocator, io: Io, lib: *sas.exec.Library, librefs: []const Libref, toks: []const Token, loaded_ro: *std.ArrayList(*sas.dataset.Dataset), damaged: *std.StringHashMap(void), diags: *sas.diag.Diagnostics, phase: enum { preload, step, sql_step }) !void {
    const is_proc_contents = phase == .step and toks.len >= 2 and eqi(toks[0].text, "proc") and eqi(toks[1].text, "contents");
    const sort_target = if (toks.len >= 2 and eqi(toks[0].text, "proc") and eqi(toks[1].text, "sort")) sortInPlaceTarget(toks) else null;
    // Only expand PROC DATASETS LIB= bare member names at step time (never
    // during .preload): avoids loading against a stale pre-rebind LIBNAME,
    // avoids loading damaged files replaced by an earlier step, and avoids
    // loading unreachable steps after ENDSAS.
    const datasets_lib_members = if (phase == .step) try collectProcDatasetsLibMembers(a, toks) else &[_]Token{};
    if (datasets_lib_members.len > 0) {
        // Never re-open a member that is already loaded: an encrypted member
        // loaded with a key must keep its cached identity, and the generic
        // encrypted-member check below would demand the key again from a bare
        // LIB= name.
        var extra: std.ArrayList(Token) = .empty;
        for (datasets_lib_members) |t| if (lib.find(t.text) == null and !sas.dsfns.encryptedOnDisk(t.text))
            try extra.append(a, t);
        if (extra.items.len > 0)
            try loadLibInputs(a, io, lib, librefs, extra.items, loaded_ro, damaged, diags, phase);
    }
    if (is_proc_contents) {
        // PROC CONTENTS DATA=lib._ALL_ must see disk members that no earlier
        // step loaded yet. Skip NOPRINT headers (runContents returns
        // immediately) and encrypted members (runContents checks and reports
        // them loudly).
        var noprint = false;
        for (toks) |t| {
            if (t.tag == .semicolon) break;
            if (t.tag == .name and eqi(t.text, "noprint")) {
                noprint = true;
                break;
            }
        }
        if (!noprint) {
            var extra: std.ArrayList(Token) = .empty;
            var seen: std.StringHashMapUnmanaged(void) = .empty;
            for (toks, 0..) |t, ti| {
                if (t.tag == .semicolon) break;
                if (t.tag != .name) continue;
                // Only expand DATA=lib._ALL_, never OUT=lib._ALL_.
                if (!(ti >= 2 and eqi(toks[ti - 2].text, "data") and toks[ti - 1].tag == .eq)) continue;
                const two = splitTwoLevel(librefs, t.text) orelse continue;
                if (!eqi(two.ds, "_all_")) continue;
                if (sas.io.endsWithIgnoreCase(two.lr.dir, ".sas7bdat") or sas.io.endsWithIgnoreCase(two.lr.dir, ".xpt")) continue;
                var dir = Io.Dir.cwd().openDir(io, two.lr.dir, .{ .iterate = true }) catch continue;
                defer dir.close(io);
                var it = dir.iterate();
                while (it.next(io) catch null) |entry| {
                    if (entry.kind != .file) continue;
                    const stem = for (sas.io.member_exts) |ext| {
                        if (sas.io.endsWithIgnoreCase(entry.name, ext)) break entry.name[0 .. entry.name.len - ext.len];
                    } else continue;
                    if (std.mem.indexOfScalar(u8, stem, '.') != null) continue;
                    if (sas.dsfns.isSuppressed(two.lr.dir, stem)) continue;
                    const full = try std.fmt.allocPrint(a, "{s}.{s}", .{ two.lr.name, stem });
                    const key = try std.ascii.allocLowerString(a, full);
                    if ((try seen.getOrPut(a, key)).found_existing) continue;
                    if (lib.find(full) == null and !sas.dsfns.encryptedOnDisk(full))
                        try extra.append(a, .{ .tag = .name, .text = full, .line = t.line });
                }
            }
            std.mem.sort(Token, extra.items, {}, struct {
                fn lt(_: void, x: Token, y: Token) bool {
                    return orderUpperAscii(x.text, y.text) == .lt;
                }
            }.lt);
            if (extra.items.len > 0)
                try loadLibInputs(a, io, lib, librefs, extra.items, loaded_ro, damaged, diags, phase);
        }
    }
    var data_header = false;
    var in_proc_datasets = false;
    var in_proc_sql = phase == .sql_step;
    var in_delete_header = false;
    var in_datasets_delete = false;
    var in_sql_drop_table = false;
    members: for (toks, 0..) |t, i| {
        if (t.tag == .semicolon) {
            data_header = false;
            in_delete_header = false;
            in_datasets_delete = false;
            in_sql_drop_table = false;
        }
        if (t.tag != .name) continue;
        const stmt_start = i == 0 or toks[i - 1].tag == .semicolon;
        if (stmt_start) {
            if (eqi(t.text, "proc") and i + 1 < toks.len and toks[i + 1].tag == .name) {
                in_proc_datasets = eqi(toks[i + 1].text, "datasets");
                in_proc_sql = eqi(toks[i + 1].text, "sql");
                in_delete_header = eqi(toks[i + 1].text, "delete");
            } else if (eqi(t.text, "data")) {
                data_header = true;
                in_proc_datasets = false;
                in_proc_sql = false;
            } else if (eqi(t.text, "run") or eqi(t.text, "quit")) {
                in_proc_datasets = false;
                in_proc_sql = false;
            }
            if (in_proc_datasets and eqi(t.text, "delete")) in_datasets_delete = true;
            if (in_proc_sql and eqi(t.text, "drop") and i + 1 < toks.len and toks[i + 1].tag == .name and eqi(toks[i + 1].text, "table"))
                in_sql_drop_table = true;
        }
        if (data_header) continue; // all DATA targets, including secondary outputs
        const is_delete_target = in_delete_header or in_datasets_delete or in_sql_drop_table;
        // At step time, deleting/dropping a member never needs to parse it (so
        // damaged files can be deleted). During `.preload`, valid plain members
        // named in a later DELETE/DROP must still be loaded so earlier prefix
        // lists (`set o.p:;`) and dictionary views see them — while damaged or
        // encrypted delete-only targets fail silently below.
        if (phase != .preload and is_delete_target) continue;
        const two = splitTwoLevel(librefs, t.text) orelse continue;
        // OUT= naming the sort input is a destination, not a second read.
        if (sort_target) |name| {
            if (i >= 2 and eqi(toks[i - 2].text, "out") and toks[i - 1].tag == .eq and eqi(t.text, name)) continue;
        }
        const opts = optionTokensAt(toks, i);
        // Never parse credentials or open encrypted data speculatively. A
        // later bad key must not put earlier steps into syntax-check mode.
        if (phase == .preload) {
            for (opts) |opt| {
                if (opt.tag == .name and (eqi(opt.text, "encryptkey") or eqi(opt.text, "encrypt"))) continue :members;
            }
        }
        var enc = try sas.io.parseEncryptionOptions(opts, diags, null);
        defer enc.intent.deinit();
        if (enc.intent.blocked) continue;
        var cred_ptr: ?*const sas.sas7bdat.Credential = null;
        if (enc.intent.credential) |*c| cred_ptr = c;
        const no_plaintext = enc.saw_key or enc.saw_encrypt;
        if (lib.find(t.text) != null) {
            if (lib.encryptedMember(t.text)) |stored| {
                if (cred_ptr == null or !std.mem.eql(u8, &sas.exec.Library.keyTag(cred_ptr.?), &stored.tag))
                    try invalidEncryptionKey(diags, t);
            }
            continue; // already loaded / created
        }
        if (damaged.contains(t.text)) continue; // already reported — no re-read, no re-report

        // A libref pointed straight at a dataset FILE (not a directory): every
        // member name maps to that one file. Read the file itself by extension.
        if (sas.io.endsWithIgnoreCase(two.lr.dir, ".sas7bdat") or sas.io.endsWithIgnoreCase(two.lr.dir, ".xpt")) {
            if (no_plaintext and !sas.io.endsWithIgnoreCase(two.lr.dir, ".sas7bdat")) {
                try diags.report(.err, t.line, "ENCRYPT= / ENCRYPTKEY= is only supported for SAS7BDAT members; {s} is not a SAS7BDAT file", .{two.lr.dir});
                continue;
            }
            const is_s7 = sas.io.endsWithIgnoreCase(two.lr.dir, ".sas7bdat");
            const bk = backingAllocator();
            const file_bytes_opt = if (!is_s7) (Io.Dir.cwd().readFileAlloc(io, two.lr.dir, bk, max_file) catch null) else null;
            defer if (file_bytes_opt) |fb| bk.free(fb);
            if (!is_s7 and file_bytes_opt == null) continue;
            const ds_oa = try bk.create(std.heap.ArenaAllocator);
            ds_oa.* = std.heap.ArenaAllocator.init(bk);
            var adopted = false;
            defer if (!adopted) {
                ds_oa.deinit();
                bk.destroy(ds_oa);
            };
            const bytes = if (file_bytes_opt) |fb| fb else (Io.Dir.cwd().readFileAlloc(io, two.lr.dir, ds_oa.allocator(), max_file) catch continue);
            const parse_alloc = ds_oa.allocator();
            {
                const held = sas.io.stampedMemberName(two.lr.dir, bytes);
                const name_ok = eqi(two.ds, held) or
                    (two.ds.len > 8 and held.len == 8 and eqi(two.ds[0..8], held));
                if (name_ok) {
                    const algorithm = sas.sas7bdat.detectEncryption(bytes) catch .none;
                    const encrypted_input = algorithm != .none;
                    if (phase == .preload and encrypted_input) continue;
                    const ds_name = try parse_alloc.dupe(u8, t.text);
                    if (sas.io.readByExtWithOptions(parse_alloc, two.lr.dir, bytes, ds_name, cred_ptr)) |maybe| {
                        if (maybe) |ds| {
                            ds.adoptOwnedArena(ds_oa, bk);
                            if (!encrypted_input) {
                                var lscratch = std.heap.ArenaAllocator.init(bk);
                                defer lscratch.deinit();
                                const la = lscratch.allocator();
                                const dot = std.mem.lastIndexOfScalar(u8, two.lr.dir, '.') orelse two.lr.dir.len;
                                const lpath = try std.fmt.allocPrint(la, "{s}{s}", .{ two.lr.dir[0..dot], sas.io.label_ext });
                                if (Io.Dir.cwd().readFileAlloc(io, lpath, la, max_file)) |lb| {
                                    try sas.io.applyLabelSidecar(la, ds, lb);
                                } else |_| {}
                            }
                            const prev_count = lib.sets.items.len;
                            ds.read_only_loaded = true;
                            try lib.putInput(t.text, ds);
                            adopted = true;
                            // Step-loaded inputs must not displace an existing implicit _LAST_ slot.
                            if (phase != .preload and prev_count > 0 and lib.sets.items.len > prev_count) {
                                const loaded = lib.sets.pop().?;
                                const nm_added = lib.names.pop().?;
                                try lib.sets.insert(lib.arena, 0, loaded);
                                try lib.names.insert(lib.arena, 0, nm_added);
                                lib.index.clearRetainingCapacity();
                            }
                            if (encrypted_input) if (cred_ptr) |c| try lib.setEncryptedMember(t.text, .{ .tag = sas.exec.Library.keyTag(c), .algorithm = algorithm });
                            try loaded_ro.append(a, ds);
                        }
                    } else |e| {
                        if (e == error.OutOfMemory) return error.OutOfMemory;
                        if (is_delete_target) continue;
                        switch (e) {
                        error.KeyRequired, error.WrongKey => try invalidEncryptionKey(diags, t),
                        error.PasswordRequired => {
                            sas.diag.markGap(); // valid SAS member, password-protected mode unimplemented
                            try diags.report(.err, t.line, "cannot load {s}: READ/WRITE/ALTER password-protected encrypted members are not supported", .{two.lr.dir});
                        },
                        error.UnsupportedEncryption => {
                            sas.diag.markGap(); // valid/unknown variant, unimplemented
                            try diags.report(.err, t.line, "cannot load {s}: this encryption variant is not supported", .{two.lr.dir});
                        },
                        error.Unsupported => {
                            if (sas.io.endsWithIgnoreCase(two.lr.dir, ".sas7bdat")) {
                                sas.diag.markGap(); // valid SAS feature (layout/endian/etc.) we do not support
                                try diags.report(.err, t.line, "cannot load {s}: the file uses an unsupported SAS7BDAT feature", .{two.lr.dir});
                            } else {
                                try diags.report(.err, t.line, "cannot load {s}: the file exists but is damaged or truncated", .{two.lr.dir});
                            }
                            try damaged.put(try a.dupe(u8, t.text), {});
                        },
                        else => {
                            try diags.report(.err, t.line, "cannot load {s} ({t}): the file exists but is damaged or truncated", .{ two.lr.dir, e });
                            try damaged.put(try a.dupe(u8, t.text), {});
                        },
                        }
                    }
                }
            }
            continue;
        }

        // Directory libref: discover the member file by name, auto-picking the
        // engine from its extension (`dir/member.csv|.xpt|.sas7bdat`). Encryption
        // options restrict the search to SAS7BDAT: no plaintext fallback.
        if (sas.dsfns.isSuppressed(two.lr.dir, two.ds)) continue;
        for (sas.io.member_exts) |ext| {
            if (no_plaintext and !sas.io.endsWithIgnoreCase(ext, ".sas7bdat")) continue;
            var pbuf: [1024]u8 = undefined;
            const path = std.fmt.bufPrint(&pbuf, "{s}/{s}{s}", .{ two.lr.dir, two.ds, ext }) catch
                try std.fmt.allocPrint(a, "{s}/{s}{s}", .{ two.lr.dir, two.ds, ext });
            // Plaintext .sas7bdat slices char cells zero-copy out of `bytes`, so
            // keep `bytes` inside the dataset's owned arena; .xpt/.csv copy all
            // strings, so free their raw file buffers immediately while still
            // parsing directly into `ds_oa` (zero leak into `session_a`, GH#123).
            const is_s7 = sas.io.endsWithIgnoreCase(ext, ".sas7bdat");
            const bk = backingAllocator();
            if (is_s7) {
                Io.Dir.cwd().access(io, path, .{}) catch continue;
            }
            const file_bytes_opt = if (!is_s7) (Io.Dir.cwd().readFileAlloc(io, path, bk, max_file) catch continue) else null;
            defer if (file_bytes_opt) |fb| bk.free(fb);
            const ds_oa = try bk.create(std.heap.ArenaAllocator);
            ds_oa.* = std.heap.ArenaAllocator.init(bk);
            var adopted = false;
            defer if (!adopted) {
                ds_oa.deinit();
                bk.destroy(ds_oa);
            };
            const bytes = if (file_bytes_opt) |fb| fb else (Io.Dir.cwd().readFileAlloc(io, path, ds_oa.allocator(), max_file) catch continue);
            const parse_alloc = ds_oa.allocator();
            const algorithm = sas.sas7bdat.detectEncryption(bytes) catch .none;
            const encrypted_input = algorithm != .none;
            if (phase == .preload and encrypted_input) break;
            const ds_name = try parse_alloc.dupe(u8, t.text);
            if (sas.io.readByExtWithOptions(parse_alloc, path, bytes, ds_name, cred_ptr)) |maybe| {
                if (maybe) |ds| {
                    ds.adoptOwnedArena(ds_oa, bk);
                    if (!encrypted_input) {
                        var lscratch = std.heap.ArenaAllocator.init(bk);
                        defer lscratch.deinit();
                        const la = lscratch.allocator();
                        const lpath = try std.fmt.allocPrint(la, "{s}/{s}{s}", .{ two.lr.dir, two.ds, sas.io.label_ext });
                        if (Io.Dir.cwd().readFileAlloc(io, lpath, la, max_file)) |lb| {
                            try sas.io.applyLabelSidecar(la, ds, lb);
                        } else |_| {}
                    }
                    const prev_count = lib.sets.items.len;
                    ds.read_only_loaded = true;
                    try lib.putInput(t.text, ds); // GH#15: loading a readonly INPUT is a legal read
                    adopted = true;
                    // Step-loaded inputs must not displace an existing implicit _LAST_ slot.
                    if (phase != .preload and prev_count > 0 and lib.sets.items.len > prev_count) {
                        const loaded = lib.sets.pop().?;
                        const nm_added = lib.names.pop().?;
                        try lib.sets.insert(lib.arena, 0, loaded);
                        try lib.names.insert(lib.arena, 0, nm_added);
                        lib.index.clearRetainingCapacity();
                    }
                    if (encrypted_input) if (cred_ptr) |c| try lib.setEncryptedMember(t.text, .{ .tag = sas.exec.Library.keyTag(c), .algorithm = algorithm });
                    try loaded_ro.append(a, ds); // read-only input — not re-written unless replaced
                    break;
                }
            } else |e| {
                if (e == error.OutOfMemory) return error.OutOfMemory;
                if (is_delete_target) break;
                switch (e) {
                error.KeyRequired, error.WrongKey => {
                    try invalidEncryptionKey(diags, t);
                    break;
                },
                error.PasswordRequired => {
                    sas.diag.markGap(); // valid SAS member, password-protected mode unimplemented
                    try diags.report(.err, t.line, "cannot load {s}: READ/WRITE/ALTER password-protected encrypted members are not supported", .{path});
                    break;
                },
                error.UnsupportedEncryption => {
                    sas.diag.markGap(); // valid/unknown variant, unimplemented
                    try diags.report(.err, t.line, "cannot load {s}: this encryption variant is not supported", .{path});
                    break;
                },
                error.Unsupported => {
                    if (sas.io.endsWithIgnoreCase(path, ".sas7bdat")) {
                        sas.diag.markGap(); // valid SAS feature (layout/endian/etc.) we do not support
                        try diags.report(.err, t.line, "cannot load {s}: the file uses an unsupported SAS7BDAT feature", .{path});
                    } else {
                        try diags.report(.err, t.line, "cannot load {s}: the file exists but is damaged or truncated", .{path});
                    }
                    try damaged.put(try a.dupe(u8, t.text), {});
                    break;
                },
                else => {
                    try diags.report(.err, t.line, "cannot load {s} ({t}): the file exists but is damaged or truncated", .{ path, e });
                    try damaged.put(try a.dupe(u8, t.text), {});
                    break;
                },
                }
            }
        }
    }
}

/// Write every dataset in a writable libref: an XPORT libref → `.xpt`; a directory
/// libref → native `.sas7bdat` (AUTHORITATIVE on reload — preserves variable
/// type/length, E-sas7write-hookup) PLUS a `.csv` sidecar (diff-friendly / legacy;
/// ignored on reload when the `.sas7bdat` is present). `.labels` sidecar as before.
/// Whether `ds` should be written back to disk. A read-only-loaded input that was
/// never replaced (same object pointer as when loaded) and never changed in place
/// (`read_only_loaded` still set) is NOT persisted — writing it back dirties the
/// input dir and a generated `.sas7bdat` would shadow an edited `.csv` on the next
/// read. A step that re-creates the name via `lib.put` installs a NEW object, so
/// it's absent from `loaded_ro` → persisted (E-sas7write-noreadback). A step that
/// mutates the loaded object IN PLACE (PROC SQL INSERT/UPDATE/DELETE/ALTER,
/// in-place SORT, APPEND, DATASETS MODIFY/CHANGE) clears `read_only_loaded` →
/// persisted (BUG-sqldisklibwriteback).
fn shouldPersist(ds: *sas.dataset.Dataset, loaded_ro: []const *sas.dataset.Dataset) bool {
    if (!ds.read_only_loaded) return true;
    return std.mem.indexOfScalar(*sas.dataset.Dataset, loaded_ro, ds) == null;
}

fn writeLibOutputs(a: std.mem.Allocator, io: Io, lib: *sas.exec.Library, librefs: []const Libref, loaded_ro: []const *sas.dataset.Dataset) !void {
    const Written = struct { dir: []const u8, member: []const u8 };
    var written: std.ArrayList(Written) = .empty;
    for (lib.names.items, 0..) |nm, i| {
        const two = splitTwoLevel(librefs, nm) orelse continue;
        if (two.lr.readonly) continue;
        // A dataset only READ from a directory libname is not persisted —
        // writing it back is stray churn that shadows an edited source
        // (E-sas7write-noreadback). Mutating PROCs clear read_only_loaded.
        if (!shouldPersist(lib.sets.items[i], loaded_ro)) continue;
        var intent = try lib.takeOutputIntent(nm);
        defer {
            if (intent) |*in| in.deinit();
        }
        if (intent) |in| if (in.blocked) continue;
        if (lib.sets.items[i].write_blocked) continue;
        if (lib.encryptedMember(nm)) |member| {
            if (intent == null or intent.?.algorithm != member.algorithm) {
                failLoud("Cannot save {s} without its original encryption settings.", .{nm});
                continue;
            }
        }
        var intent_ptr: ?*const sas.io.EncryptionIntent = null;
        if (intent) |*in| intent_ptr = in;
        if (try writeMemberWithIntent(a, io, two.lr, two.ds, lib.sets.items[i], intent_ptr)) {
            try written.append(a, .{ .dir = two.lr.dir, .member = two.ds });
        }
    }
    // Unlink old files from PROC DATASETS CHANGE only after the renamed target
    // was verified written to the same directory AND the old name was not itself
    // written back to disk (prevents data loss on abort, write error, or rebind,
    // while still unlinking stale pre-CHANGE files if a 0-col recreation failed).
    for (lib.pending_unlinks.items) |u| {
        if (!u.unlink_old) continue;
        const target_written = for (written.items) |w| {
            if (sas.dsfns.dirsEqual(w.dir, u.dir) and eqi(w.member, u.target_member)) break true;
        } else false;
        const old_written = for (written.items) |w| {
            if (sas.dsfns.dirsEqual(w.dir, u.dir) and eqi(w.member, u.old_member)) break true;
        } else false;
        if (!target_written or old_written) continue;
        _ = sas.io.deleteMemberFiles(a, u.dir, u.old_member, false);
        sas.dsfns.unsuppressDiskDir(u.dir, u.old_member);
    }
    lib.pending_unlinks.clearRetainingCapacity();
}

/// Write ONE member through a libref binding. Shared by end-of-run
/// writeLibOutputs and the eager PROC COPY path (GAP-proccopy), which must
/// write through the binding CURRENT at copy time — the end-of-run pass only
/// sees the libref's FINAL binding.
fn writeMember(a: std.mem.Allocator, io: Io, lr: Libref, ds_name: []const u8, ds: *sas.dataset.Dataset) sas.diag.Error!void {
    _ = try writeMemberWithIntent(a, io, lr, ds_name, ds, null);
}

fn replaceEncryptedMember(io: Io, path: []const u8, bytes: []const u8) !void {
    if (bytes.len == 0) return error.EmptyMember;
    var file = try Io.Dir.cwd().createFileAtomic(io, path, .{ .replace = true });
    defer file.deinit(io);
    try file.file.writeStreamingAll(io, bytes);
    try file.replace(io);
}

/// Returns `true` only when the target member was verified written to disk.
fn writeMemberWithIntent(a: std.mem.Allocator, io: Io, lr: Libref, ds_name: []const u8, ds: *sas.dataset.Dataset, intent: ?*const sas.io.EncryptionIntent) sas.diag.Error!bool {
    if (ds.write_blocked) return false;
    const encrypted = if (intent) |in| in.algorithm != .none else false;
    // A native companion may contain a unique index. Replacing the data
    // alone would leave the index pointing at the old observations.
    if (encrypted and try sas.io.hasIndex(a, lr.dir, ds_name)) {
        failLoud("Cannot replace indexed encrypted member {s}: SAS7BNDX updates are not supported.", .{ds_name});
        return false;
    }
    if (encrypted) {
        const in = intent.?;
        if (in.blocked or in.credential == null) {
            failLoud("SAS7BDAT encryption for {s}/{s} is blocked: no file was written", .{ lr.dir, ds_name });
            return false;
        }
        if (sas.io.endsWithIgnoreCase(lr.dir, ".xpt") or sas.io.endsWithIgnoreCase(lr.dir, ".sas7bdat")) {
            failLoud("ENCRYPT= is only supported for directory .sas7bdat members; {s} was not written", .{lr.dir});
            return false;
        }
    }
    // `libname o xport "f.xpt"` writes the member out as XPORT v5 to that file
    // (CLIN-xptwrite). ONE member per .xpt (multi-member append unsupported —
    // F7(a)): before overwriting an existing file, compare the member stamped
    // in it and REFUSE LOUDLY (D-002) when it differs — the old behavior
    // silently destroyed the first dataset with a clean exit code. Re-writing
    // the SAME member (or its ≤8-char stamp prefix) is a legal replace.
    if (sas.io.endsWithIgnoreCase(lr.dir, ".xpt")) {
        if (Io.Dir.cwd().readFileAlloc(io, lr.dir, a, max_file)) |old| {
            if (sas.io.xptStampedMember(old)) |held| {
                const same = eqi(held, ds_name) or
                    (ds_name.len > 8 and held.len == 8 and eqi(ds_name[0..8], held));
                if (!same) {
                    failLoud("XPORT: {s} already holds member {s} — one member per transport file is supported; use a separate .xpt path per member (member {s} NOT written, {s} preserved)", .{ lr.dir, held, ds_name, held });
                    return false;
                }
            }
        } else |_| {}
        // the XPT member header carries the dataset name (≤8): stamp the BARE
        // member name, not a two-level `libref.member` (truncates to `libref.m`
        // — Pinnacle 21 keys the define.xml match on it).
        var named = ds.*;
        named.name = ds_name;
        const bytes = sas.io.writeXport(a, &named) catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            error.NotXport => { // reader-side tag; the writer can't hit it, but fail loud if it ever does
                failLoud("XPORT write of {s} failed", .{ds_name});
                return false;
            },
        };
        // A real XPT-export macro makes the target dir via `X mkdir` — a no-op
        // global here — so create the parent ourselves.
        //
        // BUG-libnamedircreate GH#118b DECISION: left unconditional, NOT gated
        // on DLCREATEDIR. XPORT's "library" is one transport FILE, not a SAS
        // library directory — `syncInvalidRef` (above, keyed off the same
        // `.xpt` suffix test) never marks an XPORT libref invalid, so this
        // branch is never reached for one the DATA-step/PROC-COPY guards would
        // have refused. Gating it here would instead regress every real
        // XPT-export macro that stages its target dir via `X mkdir` (X is
        // genuinely inert under opensas, D-022) and does not also set
        // DLCREATEDIR — because real SAS's `X mkdir` DOES create the directory,
        // such programs never needed the option. Reconciling the two inside
        // this one branch is exactly the unsolvable half of the ticket's
        // design tangle; scoping DLCREATEDIR to the BASE/V9 directory-member
        // write below (where the reported bug actually lives) sidesteps it.
        if (std.fs.path.dirname(lr.dir)) |parent| Io.Dir.cwd().createDirPath(io, parent) catch {};
        Io.Dir.cwd().writeFile(io, .{ .sub_path = lr.dir, .data = bytes }) catch |err| {
            failLoud("Could not write XPORT member {s} ({t}).", .{ lr.dir, err });
            return false;
        };
        return true;
    }
    // A `.sas7bdat` libref is a read-only source (no member path): skip.
    if (sas.io.endsWithIgnoreCase(lr.dir, ".sas7bdat")) return false;
    // Don't shadow an `.xpt` source we read from (BUG-csvshadow): the loader
    // prefers binaries, so writing next to a `dir/member.xpt` would stop
    // exercising the XPORT reader on the next run.
    const xpt = try std.fmt.allocPrint(a, "{s}/{s}.xpt", .{ lr.dir, ds_name });
    if (Io.Dir.cwd().access(io, xpt, .{})) |_| return false else |_| {}

    // BUG-libnamedircreate GH#118b: this used to run unconditionally — a
    // typo'd directory LIBNAME was silently vivified at write time, rc 0. Any
    // member reaching here already passed Library.put's `invalidOut` guard
    // (or PROC COPY's own repeat of it), so the directory either already
    // existed or `syncInvalidRef` created it under `options dlcreatedir;` at
    // the LIBNAME statement itself — this stays a safe, idempotent backstop,
    // never the FIRST thing to create a missing directory.
    Io.Dir.cwd().createDirPath(io, lr.dir) catch {};
    if (encrypted) {
        if (ds.columns.items.len == 0) {
            failLoud("SAS7BDAT encryption: {s}/{s}.sas7bdat NOT written — a 0-variable data set has no native representation", .{ lr.dir, ds_name });
            return false;
        }
        const in = intent.?;
        var wopts: sas.sas7bdat.WriteOptions = .{ .encryption = in.algorithm };
        if (in.credential) |*c| wopts.credential = c;
        const s7bytes = sas.io.writeSas7bdatWithOptions(a, ds, wopts) catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            error.KeyRequired, error.WrongKey, error.UnsupportedEncryption, error.PasswordRequired, error.Unsupported, error.NotSas7bdat, error.Damaged => {
                failLoud("SAS7BDAT encryption for {s}/{s} failed — no encrypted or plaintext file was written", .{ lr.dir, ds_name });
                return false;
            },
        };
        const s7 = try std.fmt.allocPrint(a, "{s}/{s}.sas7bdat", .{ lr.dir, ds_name });
        replaceEncryptedMember(io, s7, s7bytes) catch |err| {
            failLoud("Could not write encrypted member {s} ({t}).", .{ s7, err });
            return false;
        };
        // Only remove old sidecars after the encrypted replacement succeeds.
        // Try both even if the first removal fails.
        for ([_][]const u8{ ".csv", sas.io.label_ext }) |ext| {
            const path = try std.fmt.allocPrint(a, "{s}/{s}{s}", .{ lr.dir, ds_name, ext });
            Io.Dir.cwd().deleteFile(io, path) catch |err| switch (err) {
                error.FileNotFound => {},
                else => failLoud("Encrypted member written but could not remove plaintext sidecar {s} ({t}).", .{ path, err }),
            };
        }
        return true;
    }
    // E-sas7write-hookup: persist a directory-LIBNAME member as native
    // `.sas7bdat` — the AUTHORITATIVE reload format (io.member_exts prefers it),
    // so variable type/length survive a TARGET reload that CSV re-guessed
    // (META-fidelity: all-digit char '007' stays Char, not re-typed Num). The
    // `.csv` is still written as a diff-friendly / legacy sidecar (the program
    // fixtures structural-diff it, and it stays human-readable); it is ignored
    // on reload whenever the `.sas7bdat` is present.
    const s7bytes = sas.io.writeSas7bdat(a, ds) catch |e| switch (e) {
        error.OutOfMemory => return error.OutOfMemory,
        // GAP-xport0colskip: a 0-variable dataset has NO writable .sas7bdat
        // shape — read() itself refuses ncol==0 (a file we'd reject on
        // reload) and no real-file 0-column layout evidence exists.
        //
        // SEV-zerocolrefusal re-litigated the severity and KEPT exit 2. The
        // Macro Language Ref citation (SYSDATASTEPPHASE ex. 2, printed p. 246
        // /pdf 261: "NOTE: The data set WORK.NULL has 1 observations and 0
        // variables.") does NOT conflict, because it is about a WORK set and
        // that exact program already exits 0 here with a correct 1-obs/0-var
        // descriptor — verified by probe. Exit 2 fires only for the strictly
        // LARGER program that also demands a native library write, which p.246
        // never does and no volume describes. D-009 then settles it: the writer
        // returns error.Unsupported, which IS the "UNSUPPORTED feature" gap
        // class, and a gap is 2. Downgrading on "but real SAS exits 0" would
        // make rc=2 unreachable — every gap is by construction valid SAS that
        // real SAS runs clean, so that cannot be the test.
        //
        // The message must NOT promise the CSV rescues it: probed, a 0-column
        // `.csv` was two bytes ("\n\n") and reloaded as ONE PHANTOM `VAR1`
        // column with 0 observations, so the member does not survive the run at
        // all. Claiming otherwise is the silent-wrong-output class house rules
        // put first — which is also why exit 0 + WARNING is wrong here: it would
        // wave a pipeline past real data destruction. BUG-csvzerocolphantom then
        // stopped that file existing: writeCsv REFUSES ncol==0 (CSV cannot
        // encode it — see io.writeCsvImpl) and returns an empty body, which the
        // `text.len > 0` guard below skips exactly as `s7bytes` is skipped here.
        error.Unsupported => blk: {
            failLoud("SAS7BDAT: {s}/{s}.sas7bdat NOT written — a 0-variable data set has no native representation, and CSV cannot encode one either (an empty header row reads back as a phantom column), so NO file is written and this member does NOT survive the run", .{ lr.dir, ds_name });
            break :blk "";
        },
        error.NotSas7bdat, error.Damaged => blk: { // reader-side tags; fail loud if the writer ever raises one
            failLoud("SAS7BDAT write of {s}/{s} failed", .{ lr.dir, ds_name });
            break :blk "";
        },
        error.KeyRequired, error.WrongKey, error.UnsupportedEncryption, error.PasswordRequired => {
            failLoud("SAS7BDAT write of {s}/{s} failed — no unencrypted copy was created", .{ lr.dir, ds_name });
            return false;
        },
    };
    var wrote_s7 = false;
    if (s7bytes.len > 0) {
        const s7 = try std.fmt.allocPrint(a, "{s}/{s}.sas7bdat", .{ lr.dir, ds_name });
        Io.Dir.cwd().writeFile(io, .{ .sub_path = s7, .data = s7bytes }) catch |err| {
            failLoud("Could not write member {s} ({t}).", .{ s7, err });
            return false;
        };
        wrote_s7 = true;
    }
    const path = try std.fmt.allocPrint(a, "{s}/{s}.csv", .{ lr.dir, ds_name });
    const text = try sas.io.writeCsv(a, ds);
    // BUG-csvzerocolphantom: an empty body means the writer REFUSED (0 variables
    // — CSV has no encoding for it; it reported the gap itself). Skip the write
    // rather than leave a file that reloads as a lie, same shape as `s7bytes`.
    if (text.len > 0) {
        Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = text }) catch |err| {
            failLoud("Could not write member {s} ({t}).", .{ path, err });
            return false;
        };
    }
    // variable labels go in a SEPARATE `.labels` sidecar (the sas7bdat writer
    // carries type/length but not labels/formats yet) — unchanged behavior
    // (BUG-labelspersist); no file is written when nothing is labeled.
    if (try sas.io.labelSidecar(a, ds)) |meta| {
        const lpath = try std.fmt.allocPrint(a, "{s}/{s}{s}", .{ lr.dir, ds_name, sas.io.label_ext });
        Io.Dir.cwd().writeFile(io, .{ .sub_path = lpath, .data = meta }) catch |err| {
            failLoud("Could not write member sidecar {s} ({t}).", .{ lpath, err });
            return false;
        };
    }
    return wrote_s7;
}

/// Indices where a step begins: a `data`/`proc` name token at the very start or
/// right after a `;`, and not the target of an assignment (`data = 1;`).
fn stepStarts(a: std.mem.Allocator, toks: []const Token) ![]usize {
    var list: std.ArrayList(usize) = .empty;
    for (toks, 0..) |t, i| {
        if (t.tag != .name) continue;
        if (!eqi(t.text, "data") and !eqi(t.text, "proc")) continue;
        const at_boundary = i == 0 or toks[i - 1].tag == .semicolon;
        const is_assign = i + 1 < toks.len and toks[i + 1].tag == .eq;
        if (at_boundary and !is_assign) try list.append(a, i);
    }
    return list.toOwnedSlice(a);
}

const Seg = struct { start: usize, end: usize, global: bool, bad: bool = false, endsas: bool = false, hoisted: bool = false };

/// Split the token stream into top-level segments — DATA/PROC steps and global
/// statements (TITLE/FOOTNOTE/OPTIONS/FILENAME/ODS/X) — in order. A step runs to
/// its `run;`/`quit;` (or the next step); a global statement to its `;`. Global
/// keywords that occur *inside* a step (before its run/quit) stay part of it.
/// BUG-opencodestmtswallow: an unrecognized open-code statement no longer falls
/// off the end of the chain silently (a typo'd `titl 'x';` / `libnam raw 'p';`
/// or an unimplemented `endsas;` vanished at exit 0). Three classes, mirroring
/// the OPTIONS fix (BUG-optionsstmtswallow):
///   (a) implemented statements — the two arms below, unchanged;
///   (b) an explicit INERT allowlist (parser.isInertGlobalKw) — real SAS
///       top-level statements a batch interpreter cannot observe, skipped to
///       their `;` (the D-014 lesson: erroring on THOSE kills every real
///       program);
///   (c) anything else — every such statement becomes a `bad` seg that
///       runExpanded reports LOUD in source position (steps before it ran; the
///       .err errhalt-skips the rest, like SAS batch). BUG-opencodeinvalid: this
///       holds for a program with no step at all too — a whole program of
///       DATA-step statements (`put 'a';`, `x = 1;`) used to run as an
///       anonymous `data _null_` step or vanish at exit 0, where SAS 9.4 logs
///       "ERROR 180-322: Statement is not valid or it is used out of proper
///       order." for each statement.
fn isNameByte(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '_';
}

/// Split RAW source into chunks at top-level `run;`/`quit;` step boundaries that lie
/// outside %macro/%do blocks and quoted strings, so the CLI can expand+execute one
/// chunk at a time and feed CALL SYMPUT vars forward (BUG-runtimemacroscope).
/// Everything up to and including a step's terminating `;` is one chunk; trailing
/// text is the final chunk.
fn rawSegments(a: std.mem.Allocator, src: []const u8) ![][]const u8 {
    var list: std.ArrayList([]const u8) = .empty;
    var start: usize = 0;
    var i: usize = 0;
    var mdepth: usize = 0; // %macro..%mend
    var ddepth: usize = 0; // %do..%end
    while (i < src.len) {
        const c = src[i];
        if (c == '/' and i + 1 < src.len and src[i + 1] == '*') { // /* … */ comment
            i += 2;
            while (i + 1 < src.len and !(src[i] == '*' and src[i + 1] == '/')) i += 1;
            i = @min(i + 2, src.len);
            continue;
        }
        if (c == '"' or c == '\'') {
            const q = c;
            i += 1;
            while (i < src.len and src[i] != q) i += 1;
            if (i < src.len) i += 1;
            continue;
        }
        if (c == '%' and i + 1 < src.len and (std.ascii.isAlphabetic(src[i + 1]) or src[i + 1] == '_')) {
            var w = i + 1;
            while (w < src.len and isNameByte(src[w])) w += 1;
            const word = src[i + 1 .. w];
            if (eqi(word, "macro")) {
                mdepth += 1;
            } else if (eqi(word, "mend")) {
                if (mdepth > 0) mdepth -= 1;
            } else if (eqi(word, "do")) {
                ddepth += 1;
            } else if (eqi(word, "end")) {
                if (ddepth > 0) ddepth -= 1;
            }
            i = w;
            continue;
        }
        if (mdepth == 0 and ddepth == 0 and (std.ascii.isAlphabetic(c) or c == '_')) {
            var stmt_start = true; // is this word the start of a statement?
            var pb: usize = i;
            while (pb > 0) {
                pb -= 1;
                const pc = src[pb];
                if (pc == ' ' or pc == '\t' or pc == '\n' or pc == '\r') continue;
                stmt_start = (pc == ';');
                break;
            }
            var w = i;
            while (w < src.len and isNameByte(src[w])) w += 1;
            if (stmt_start and (eqi(src[i..w], "run") or eqi(src[i..w], "quit"))) {
                var e = w;
                while (e < src.len and src[e] != ';') e += 1;
                if (e < src.len) e += 1;
                try list.append(a, src[start..e]);
                start = e;
                i = e;
                continue;
            }
            i = w;
            continue;
        }
        i += 1;
    }
    if (start < src.len) try list.append(a, src[start..]);
    if (list.items.len == 0) try list.append(a, src);
    return list.items;
}

/// Every unrecognized open-code statement becomes a loud `bad` seg, also in a
/// slice that holds no real segment (BUG-opencodeinvalid).
fn segments(a: std.mem.Allocator, toks: []const Token, diags: *sas.diag.Diagnostics) ![]Seg {
    var list: std.ArrayList(Seg) = .empty;
    var unknown: std.ArrayList(usize) = .empty; // unrecognized open-code statement starts
    // D-022 (GH#83 part 2): inert-skipped statements whose form IS observable
    // in batch (DM's FILE/OUT log redirection) — spans collected during the
    // scan, noted at the end (see there).
    var inert: std.ArrayList(Seg) = .empty;
    var i: usize = 0;
    while (i < toks.len) {
        const boundary = i == 0 or toks[i - 1].tag == .semicolon;
        if (!boundary or toks[i].tag != .name) {
            i += 1;
            continue;
        }
        const t = toks[i];
        const is_assign = i + 1 < toks.len and toks[i + 1].tag == .eq;
        if ((eqi(t.text, "data") or eqi(t.text, "proc")) and !is_assign) {
            const end = stepEnd(toks, i);
            // F3 (GAP-globalstmtswallow): a TITLE/FOOTNOTE/OPTIONS placed INSIDE
            // a DATA/PROC step is honored by SAS for that step's output (a common
            // TFL idiom). opensas folded them into the step where the proc/data
            // parser silently skips them. Hoist each as its own global segment
            // BEFORE the step so the shared Titles/options state is set before the
            // step renders. The tokens also stay in the step, where they remain
            // harmlessly skipped (the parser's isMidStepSkippable skip).
            // FILENAME/ODS hoist identically (BUG-filenamemidstep): SAS global
            // statements take effect when ENCOUNTERED (step-compile time), i.e.
            // before the step executes — so a hoisted `filename f 'new';`
            // re-binds f before `file f;` runs, exactly SAS's observable order.
            // EXCEPT PROC SQL:
            // it produces MULTIPLE listings interleaved with its own statements
            // and self-stamps titles/footnotes per-SELECT in source order
            // (GAP-titleinsql). Hoisting its mid-step titles to the front would
            // collapse that ordering (a title meant for the 2nd SELECT would hit
            // the 1st), so SQL keeps handling its own.
            const is_sql = eqi(t.text, "proc") and i + 1 < toks.len and eqi(toks[i + 1].text, "sql");
            var k = if (is_sql) end else i + 1;
            var step_end = end;
            var endsas_at: ?usize = null;
            while (k < end) {
                const kb = toks[k - 1].tag == .semicolon and toks[k].tag == .name;
                // BUG-endsasmidstep: ENDSAS is an ordinary step boundary
                // wherever it lands (Language Reference: Concepts p.10/p.487). Mid-step: the step
                // keeps the statements BEFORE it (they run and print), then
                // the session ends NORMALLY — nothing after ENDSAS is even
                // read, same as the open-code arm below. The `=` guard keeps
                // `endsas = 5;` a plain assignment. (PROC SQL self-parses;
                // endsas inside it stays its own concern, like its titles.)
                if (kb and eqi(toks[k].text, "endsas") and (k + 1 >= end or toks[k + 1].tag != .eq)) {
                    step_end = k;
                    endsas_at = k;
                    break;
                }
                if (kb and sas.parser.isHoistedGlobalKw(toks[k].text)) {
                    var j = k;
                    while (j < end and toks[j].tag != .semicolon) j += 1;
                    const gend = if (j < end) j + 1 else j;
                    // .hoisted: the tokens ALSO stay in the step, so the step's
                    // bindStepVars discharges their unresolved-& warnings — the
                    // global-seg discharge skips these or they warn twice.
                    try list.append(a, .{ .start = k, .end = gend, .global = true, .hoisted = true });
                    k = gend;
                } else k += 1;
            }
            try list.append(a, .{ .start = i, .end = step_end, .global = false });
            if (endsas_at) |m| {
                var j = m;
                while (j < toks.len and toks[j].tag != .semicolon) j += 1;
                const eend = if (j < toks.len) j + 1 else j;
                try list.append(a, .{ .start = m, .end = eend, .global = false, .endsas = true });
                break; // ENDSAS: nothing after it is read
            }
            i = end;
        } else if (!is_assign and (sas.parser.isGlobalKw(t.text) or isXStmt(toks, i))) {
            var j = i;
            while (j < toks.len and toks[j].tag != .semicolon) j += 1;
            const end = if (j < toks.len) j + 1 else j;
            try list.append(a, .{ .start = i, .end = end, .global = true });
            i = end;
        } else if (!is_assign and sas.parser.isInertGlobalKw(t.text)) {
            var j = i;
            while (j < toks.len and toks[j].tag != .semicolon) j += 1;
            const end = if (j < toks.len) j + 1 else j;
            try inert.append(a, .{ .start = i, .end = end, .global = true });
            i = end;
        } else if (!is_assign and eqi(t.text, "endsas")) {
            // BUG-endsasexit: ENDSAS is an ordinary step boundary that ends
            // the session NORMALLY (Language Reference: Concepts p.10, p.487) — not an error. Steps
            // before it ran; it stops the scan here, so nothing after it is
            // even read (real ENDSAS semantics; the mid-program case). A
            // trailing `endsas;` is a production idiom and must exit 0.
            var j = i;
            while (j < toks.len and toks[j].tag != .semicolon) j += 1;
            const eend = if (j < toks.len) j + 1 else j;
            try list.append(a, .{ .start = i, .end = eend, .global = false, .endsas = true });
            break;
        } else {
            // SAS 9.4 reports each statement (ERROR 180-322 per statement).
            try unknown.append(a, i);
            i += 1;
        }
    }
    for (unknown.items) |u| {
        var j = u;
        while (j < toks.len and toks[j].tag != .semicolon) j += 1;
        const uend = if (j < toks.len) j + 1 else j;
        var at = list.items.len;
        for (list.items, 0..) |s, k| {
            if (s.start > u) {
                at = k;
                break;
            }
        }
        try list.insert(a, at, .{ .start = u, .end = uend, .global = false, .bad = true });
    }
    // D-022 (BUG-xstmtopencodesplit, GH#83 part 2): the inert skip stays silent
    // for everything a batch run cannot observe — but DM's FILE/OUT log
    // redirection IS observable (a downstream log check reads a file nobody
    // wrote), so it NOTEs, exactly like the mid-step parser arm; the SAME
    // emitter, and the SAME whole-word predicate (`dm 'log;clear;output;clear'`
    // stays silent). Emitted here, once per statement.
    for (inert.items) |s| try sas.parser.noteUnexecuted(diags, toks[s.start..s.end]);
    return list.items;
}

/// `X <command>;` — the only global whose keyword is a common variable name, so
/// require a command WORD after it (an `x =` / bare `x` is a DATA-step
/// reference). The command may be a quoted string OR bare words (`x mkdir
/// "/tmp/d";` — SAS quotes the command optionally) — the SAME recognizer
/// parser.zig's mid-step x/dm arm runs (BUG-xstmtopencodesplit, GH#83: when the
/// two disagreed, the bare-name form was accepted silently mid-step yet errored
/// "not valid in open code" between steps).
fn isXStmt(toks: []const Token, i: usize) bool {
    return eqi(toks[i].text, "x") and i + 1 < toks.len and
        (toks[i + 1].tag == .string or toks[i + 1].tag == .name);
}

/// End of the DATA/PROC step starting at `from`: the index past its `run;`/`quit;`,
/// else the next step's start, else end-of-tokens.
fn stepEnd(toks: []const Token, from: usize) usize {
    var i = from + 1;
    while (i < toks.len) : (i += 1) {
        if (toks[i - 1].tag != .semicolon or toks[i].tag != .name) continue;
        const w = toks[i].text;
        if ((eqi(w, "run") or eqi(w, "quit")) and i + 1 < toks.len and toks[i + 1].tag == .semicolon)
            return i + 2; // past `run;` / `quit;`
        if (eqi(w, "data") or eqi(w, "proc")) return i; // next step, no run/quit seen
    }
    return toks.len;
}

/// Accumulated TITLE/FOOTNOTE state. Lives in sql.zig (as `sas.sql.Titles`) so
/// PROC SQL — which stamps its own SELECT listings — shares ONE instance with this
/// top-level handler (GAP-titleinsql). The numbered-line/cancel semantics and the
/// stamp order (titles atop a listing, footnotes below) live on the type there.
const Globals = sas.sql.Titles;
var ods_listing: sas.proc.OdsListing = .{};
var ods_capture: sas.proc.ods.Capture = .{};
var native_graphics_session: ?*sas.proc.native_graphics.Session = null;

/// A top-level global statement. TITLE/FOOTNOTE update the persistent state
/// (emitted later by the listing procs); OPTIONS applies runtime settings,
/// including macro log tracing; FILENAME/ODS/X have their own handling below.
/// `session` (GAP-macrooptfamily): the run's macro session, so the OPTIONS chain
/// can re-apply the macro-facility options whose VALUE it validates — the macro
/// layer already applied them at scan time, macro-variable values included
/// (applyOptionsStmt; BUG-mcompilenotevarlate), so this chain is the VALIDATOR
/// and a backstop for a hoisted statement the scan hook can miss, never the
/// first point at which a ch.20 setting takes effect.
fn handleGlobal(a: std.mem.Allocator, g: *Globals, diags: *sas.diag.Diagnostics, session: *sas.macro.Session, toks: []const Token) !void {
    if (try g.set(a, diags, toks)) return; // TITLE/FOOTNOTE — consumed into the shared state
    const kw = toks[0].text;
    // `X <command>;` in open code — NOT executed (settled, D-022), but no longer
    // SILENT about it: the SAME NOTE the mid-step parser arm emits (GH#83 part
    // 2). The statement used to fall through every chain below to a quiet no-op.
    if (eqi(kw, "x")) return sas.parser.noteUnexecuted(diags, toks);
    // OPTIONS: every token must be a KNOWN option (BUG-optionsstmtswallow).
    // Twelve names were recognized and EVERY other token fell off the chain
    // with no final `else` — `options obbs=2;` (a typo for obs=2) then read
    // EVERY row at exit 0, and `options obs=2k;` silently became obs=2 (the `k`
    // lexes as a separate token and vanished). Three classes below:
    //   (a) RESULT-CHANGING options — honoured here (Language Reference: Concepts citation per arm),
    //       or LOUD as unsupported when honouring lives in the exec layer;
    //   (b) an explicit INERT allowlist (isInertOption) — display/session
    //       cosmetics a batch interpreter genuinely cannot observe. The D-014
    //       lesson: erroring on THOSE kills every real program, so they stay
    //       accepted — but ENUMERATED, so the chain has a real final `else`;
    //   everything else is a typo or an unfiled gap → LOUD, naming it.
    if (startsWithI(kw, "options")) {
        var i: usize = 1;
        while (i < toks.len and toks[i].tag != .semicolon) {
            const t = toks[i];
            if (t.tag != .name) {
                try diags.report(.err, t.line, "unexpected token {s} in the OPTIONS statement", .{t.text});
                return;
            }
            // `options nofmterr;` / `options fmterr;` toggles the unknown-format
            // error (BUG-unknownfmtsilent).
            if (eqi(t.text, "nofmterr")) {
                sas.format.setNoFmtErr(true);
                i += 1;
            } else if (eqi(t.text, "fmterr")) {
                sas.format.setNoFmtErr(false);
                i += 1;
            } else if (eqi(t.text, "nonotes")) {
                // `options nonotes;` — suppress log NOTEs (production clinical runs
                // rely on it); `notes` re-enables (F7: was accepted but inert).
                diags.suppress_notes = true;
                i += 1;
            } else if (eqi(t.text, "notes")) {
                diags.suppress_notes = false;
                i += 1;
            } else if (eqi(t.text, "nosyntaxcheck")) {
                // GH#3 ISS-steperrhalt: `options nosyntaxcheck;` opts OUT of the
                // post-step-error stop-all for the rest of the run — later
                // independent steps execute (the NON-batch half of Language
                // Reference: Concepts pp.170/177-178, which is what the issue's
                // SAS Studio reporter saw). The DEFAULT stays the batch stop-all
                // (BUG-errhalt, CLIN-failloud, D-024): clinical runs keep failing
                // loud unless the program asks out, and the run still exits 1.
                diags.syntax_check = false;
                i += 1;
            } else if (eqi(t.text, "syntaxcheck")) {
                diags.syntax_check = true; // re-arm the stop-all (the default)
                i += 1;
            } else if (eqi(t.text, "dlcreatedir")) {
                // GH#118a BUG-libnamedircreate: was rejected as unrecognized.
                // Honoured, not accepted-and-ignored (D-002 carve-out would be
                // the same failure the reporter already got told we would not
                // do): a LIBNAME executed AFTER this takes effect lets opensas
                // create the missing directory LEVELS it names, same as real
                // SAS; the read side (`syncInvalidRef`, main.zig) is the
                // consumer. Default NODLCREATEDIR.
                sas.io.global_dlcreatedir = true;
                i += 1;
            } else if (eqi(t.text, "nodlcreatedir")) {
                sas.io.global_dlcreatedir = false;
                i += 1;
            } else if (eqi(t.text, "yearcutoff")) {
                // `options yearcutoff=<n>;` — wire the shared YEARCUTOFF span
                // (BUG-yearcutoffstmt: parsed then DROPPED → 2-digit years kept
                // the default span = silent wrong dates). Fail LOUD on garbage.
                const v = if (i + 2 < toks.len and toks[i + 1].tag == .eq and toks[i + 2].tag == .number)
                    std.fmt.parseInt(i64, toks[i + 2].text, 10) catch null
                else
                    null;
                if (v) |n| {
                    sas.format.setYearCutoff(n);
                    i += 3;
                } else {
                    try diags.report(.err, t.line, "Invalid value for the YEARCUTOFF option.", .{});
                    return;
                }
            } else if (eqi(t.text, "obs") or eqi(t.text, "firstobs")) {
                // `options obs=N|MAX|MIN;` / `options firstobs=N|MAX|MIN;` — the
                // GLOBAL default last/first obs for every subsequent input read
                // until reset (`obs=max` restores all-obs; Language Reference: Concepts p.247 +
                // p.517 Table 21.5; BUG-globalobs). Values honour the K/M/G
                // suffix (io.parseObsValue): `obs=2k` is 2048, never 2.
                // FIRSTOBS=0 is not a valid observation number → LOUD, like
                // garbage (BUG-optionsstmtswallow).
                const is_obs = eqi(t.text, "obs");
                const pv = if (i + 2 < toks.len and toks[i + 1].tag == .eq) sas.io.parseObsValue(toks, i + 2) else null;
                if (pv != null and (is_obs or pv.?.val > 0)) {
                    if (is_obs) sas.io.global_obs = pv.?.val else sas.io.global_firstobs = pv.?.val;
                    i += 2 + pv.?.consumed;
                } else {
                    try diags.report(.err, t.line, "Invalid value for the {s} option.", .{if (is_obs) "OBS" else "FIRSTOBS"});
                    return;
                }
            } else if (eqi(t.text, "lrecl")) {
                // `options lrecl=N;` — the default record length of external
                // files (INFILE truncates longer records; FILE wraps PUT
                // lines). An INFILE/FILE/FILENAME LRECL= still wins.
                const v = if (i + 2 < toks.len and toks[i + 1].tag == .eq and toks[i + 2].tag == .number)
                    std.fmt.parseInt(usize, toks[i + 2].text, 10) catch null
                else
                    null;
                if (v != null and v.? >= 1 and v.? <= sas.io.default_lrecl) {
                    sas.io.global_lrecl = v.?;
                    i += 3;
                } else {
                    try diags.report(.err, t.line, "Option value for SAS option LRECL must be between 1 and 32767.", .{});
                    return;
                }
            } else if (eqi(t.text, "missing")) {
                // `options missing='X';` / `missing=X` — display char for a PLAIN missing
                // numeric (Language Reference: Concepts p.209/234; BUG-optmissing: parsed then DROPPED
                // → `.` printed regardless = silent wrong listing). Real SAS
                // accepts the unquoted scalar form too (`missing=N`), verified
                // before GAP-opt-unknown-sweep. `missing=''` / `missing='.'`
                // resets to the default `.`. Special missings (.A–.Z/._) keep
                // their letter. Fail LOUD on garbage, like YEARCUTOFF above.
                if (i + 2 < toks.len and toks[i + 1].tag == .eq and
                    (toks[i + 2].tag == .string or toks[i + 2].tag == .name or toks[i + 2].tag == .number))
                {
                    const s = toks[i + 2].text;
                    sas.io.global_missing = if (s.len == 0 or (s.len == 1 and s[0] == '.')) '.' else s[0];
                    i += 3;
                } else {
                    try diags.report(.err, t.line, "Invalid value for the MISSING option.", .{});
                    return;
                }
            } else if (eqi(t.text, "sysparm")) {
                // `options sysparm="text";` — the macro system option (Macro
                // Reference printed pp.486-487, "Valid in: ... OPTIONS
                // statement"): ONE session value that the SYSPARM() function
                // and the &SYSPARM automatic both read (GAP-sysparm-opt). A
                // quoted string or bare word/number; `sysparm="";` resets to
                // empty. Fail LOUD on garbage, like OBS=/MISSING= above.
                if (i + 2 < toks.len and toks[i + 1].tag == .eq and
                    (toks[i + 2].tag == .string or toks[i + 2].tag == .name or toks[i + 2].tag == .number))
                {
                    sas.functions.sysparm_text = toks[i + 2].text;
                    i += 3;
                } else {
                    try diags.report(.err, t.line, "Invalid value for the SYSPARM option.", .{});
                    return;
                }
            } else if (eqi(t.text, "linesize") or eqi(t.text, "pagesize") or eqi(t.text, "ls") or eqi(t.text, "ps")) {
                // `options linesize=N pagesize=N;` (GAP-listingwidth) — captured
                // and validated. PUT wraps at LINESIZE (exec.putLineSize); some
                // listings read it, none paginate to PAGESIZE. Fail LOUD on
                // garbage like OBS=.
                const is_ls = eqi(t.text, "linesize") or eqi(t.text, "ls");
                const v: ?usize = if (i + 2 < toks.len and toks[i + 1].tag == .eq) switch (toks[i + 2].tag) {
                    .number => std.fmt.parseInt(usize, toks[i + 2].text, 10) catch null,
                    // SAS 9.4 System Options: Reference, LINESIZE=/PAGESIZE=.
                    .name => if (eqi(toks[i + 2].text, "max")) (if (is_ls) 256 else 32767) else if (eqi(toks[i + 2].text, "min")) (if (is_ls) 64 else 15) else null,
                    else => null,
                } else null;
                // SAS 9.4 ranges: LINESIZE 64-256, PAGESIZE 15-32767; a value
                // outside is an error and the option keeps its setting.
                const lo: usize = if (is_ls) 64 else 15;
                const hi: usize = if (is_ls) 256 else 32767;
                if (v) |n| if (n >= lo and n <= hi) {
                    if (is_ls) sas.io.global_linesize = n else sas.io.global_pagesize = n;
                    i += 3;
                    continue;
                };
                try diags.report(.err, t.line, "Invalid value for the {s} option.", .{if (is_ls) "LINESIZE" else "PAGESIZE"});
                return;
            } else if (eqi(t.text, "errors")) {
                // `options errors=N;` (Language Reference: Concepts p.207):
                // limits repeated data-error diagnostics, not data values or
                // listing content. opensas does not cap repeated diagnostics yet,
                // so accept the documented numeric option as inert rather than
                // misclassifying it as a typo.
                const v: ?usize = if (i + 2 < toks.len and toks[i + 1].tag == .eq and toks[i + 2].tag == .number)
                    std.fmt.parseInt(usize, toks[i + 2].text, 10) catch null
                else
                    null;
                if (v != null) {
                    i += 3;
                } else {
                    try diags.report(.err, t.line, "Invalid value for the ERRORS option.", .{});
                    return;
                }
            } else if (eqi(t.text, "dkricond") or eqi(t.text, "dkrocond")) {
                // Language Reference: Concepts pp.184-185: severity when DROP=/KEEP=/RENAME= names a
                // variable missing from an input (DKRICOND=, default ERROR) vs
                // output (DKROCOND=, default WARN) dataset. HONOURED in
                // io.reportUnreferenced.
                if (i + 2 < toks.len and toks[i + 1].tag == .eq and toks[i + 2].tag == .name) {
                    const v = toks[i + 2].text;
                    const lvl: ?sas.io.CondLevel = if (eqi(v, "error"))
                        .err
                    else if (eqi(v, "warn") or eqi(v, "warning"))
                        .warn
                    else if (eqi(v, "nowarn") or eqi(v, "nowarning"))
                        .nowarn
                    else
                        null;
                    if (lvl) |l| {
                        if (eqi(t.text, "dkricond")) sas.io.global_dkricond = l else sas.io.global_dkrocond = l;
                        i += 3;
                        continue;
                    }
                }
                try diags.report(.err, t.line, "Invalid value for the {s} option.", .{if (eqi(t.text, "dkricond")) "DKRICOND" else "DKROCOND"});
                return;
            } else if (eqi(t.text, "vnferr")) {
                // VNFERR is the documented default: an unresolved variable name
                // is an error, which is already opensas's behavior.
                i += 1;
            } else if (eqi(t.text, "novnferr")) {
                // NOVNFERR downgrades variable-not-found conditions; silently
                // accepting it would keep ERROR behavior under a safety-relevant
                // option, so D-018 classifies it as a documented gap.
                sas.diag.markGap();
                try diags.report(.err, t.line, "system option NOVNFERR is not supported", .{});
                return;
            } else if (eqi(t.text, "sortseq")) {
                // SORTSEQ= system option: the DEFAULT collation for PROC SORT
                // (Language Reference: Concepts p.533 — BY honours the linguistic collation of
                // SORTSEQ=LINGUISTIC-sorted data; proc.zig BUG-sortseq).
                // HONOURED: runSort seeds from io.global_sortseq_linguistic.
                //
                // BUG-sortseqbaresuperset — DECLINED, and the volume refutes the
                // premise rather than leaving it open. The ticket says bare
                // `options sortseq=linguistic;` running clean is a silent
                // superset of the p.2415 Restrictions line ("The
                // SORTSEQ=LINGUISTIC option is available only on the PROC SORT
                // SORTSEQ= option and is not available for the system option
                // SORTSEQ"). THAT LINE IS STALE, contradicted TWICE inside its
                // own chapter and TWICE more in another volume:
                //   * Procedures Guide printed p.2403 (`=== pdf 2452 ===`),
                //     "Linguistic Sorting of Data Sets and ICU": "Starting in
                //     the third maintenance release of SAS 9.4, you can specify
                //     linguistic collation using the SORTSEQ= option in the SQL
                //     procedure AND BY SPECIFYING THE SORTSEQ=LINGUISTIC SYSTEM
                //     OPTION." — a DATED feature statement, i.e. the restriction
                //     describes the pre-M3 state; and its Note: "Only PROC SORT
                //     and PROC SQL are affected when the SORTSEQ=LINGUISTIC
                //     system option is specified."
                //   * SQL Procedure User's Guide printed p.261 (`=== pdf 276 ===`),
                //     PROC SQL SORTSEQ=: "If LINGUISTIC is specified for the
                //     SORTSEQ system option, then PROC SQL honors the setting",
                //     its CAUTION naming "the SORTSEQ=LINGUISTIC system option",
                //     and a See pointing at "SORTSEQ= System Option: UNIX,
                //     Windows, and z/OS" in the NLS guide.
                // So honouring it is CONFORMANT, not a superset, and the rc-0
                // arm below stays. (rc_sortseq_linguistic_bare.sas pins that it
                // really collates, which is the half a rc pin cannot state.)
                if (i + 2 < toks.len and toks[i + 1].tag == .eq and toks[i + 2].tag == .name) {
                    const v = toks[i + 2].text;
                    if (eqi(v, "linguistic") and !(i + 3 < toks.len and toks[i + 3].tag == .lparen)) {
                        sas.io.global_sortseq_linguistic = true;
                        i += 3;
                        continue;
                    }
                    if (eqi(v, "ascii")) {
                        sas.io.global_sortseq_linguistic = false;
                        i += 3;
                        continue;
                    }
                    // GAP-gapsexitingone §5d SPLIT: EBCDIC, the collating-
                    // sequence-options and the SAS-provided translation tables
                    // (isUnimplSortseq) are documented values real SAS runs: a
                    // gap, rc 2, same message. Anything else is a typo'd VALUE
                    // → rc 1, the OPTIONS-statement wording.
                    // LINGUISTIC(<collating-options>) is on the GAP arm, and
                    // BUG-rcsplitmembership F2 MOVED IT TO rc 1 IN ERROR — that
                    // half is reverted here, the rest of F2/F3/F4/F5 stands.
                    // F2 cited the p.2415 Restrictions line, which the header
                    // comment above now shows is stale (refuted four times, once
                    // by a DATED "starting in the third maintenance release"
                    // sentence). With the exclusion gone, nothing says the
                    // system option rejects the modifier form, and D-018's
                    // asymmetry decides an undecided value: a wrong rc 2 costs
                    // one spurious "file an opensas issue", a wrong rc 1 tells a
                    // user their valid SAS is broken. So it goes back to the gap
                    // arm — we honour bare LINGUISTIC but implement none of the
                    // collating-options, and silently ignoring them would change
                    // sort order without saying so (D-002).
                    if (isUnimplSortseq(v) or (eqi(v, "linguistic") and i + 3 < toks.len and toks[i + 3].tag == .lparen)) {
                        sas.diag.markGap();
                        try diags.report(.err, t.line, "system option SORTSEQ={s} is not supported", .{v});
                    } else {
                        try diags.report(.err, t.line, "Invalid value for the SORTSEQ option.", .{});
                    }
                    return;
                }
                try diags.report(.err, t.line, "Invalid value for the SORTSEQ option.", .{});
                return;
            } else if (eqi(t.text, "nobyline") or eqi(t.text, "byline")) {
                // NOBYLINE suppresses the BY line atop each BY group's listing.
                // HONOURED at the two BY-line stampers (main.zig printByLine,
                // proc.zig appendByLine). BYLINE is the default.
                sas.io.global_nobyline = eqi(t.text, "nobyline");
                i += 1;
            } else if (eqi(t.text, "mergenoby")) {
                // Language Reference: Concepts p.574: controls whether SAS ISSUES A MESSAGE when MERGE
                // runs without BY. NOWARN is exactly opensas's behavior (a no-BY
                // 1:1 merge proceeds silently — made row-correct by
                // BUG-mergenobymissing) → inert. WARN/ERROR change the log /
                // step flow from inside the merge driver (exec.zig) → LOUD, and
                // an invalid value is LOUD too: a silent no-op defeats the
                // entire purpose of a guard-rail option (GAP-mergenoby).
                if (i + 2 < toks.len and toks[i + 1].tag == .eq and toks[i + 2].tag == .name) {
                    const v = toks[i + 2].text;
                    if (eqi(v, "nowarn") or eqi(v, "nowarning")) {
                        i += 3;
                        continue;
                    }
                    if (eqi(v, "warn") or eqi(v, "warning") or eqi(v, "error")) {
                        // GAP-gapsexitingone §5d: the guard matches EXACTLY the
                        // documented-but-unimplemented values; a typo'd value
                        // falls to "Invalid value" below and stays rc 1.
                        sas.diag.markGap();
                        try diags.report(.err, t.line, "system option MERGENOBY={s} is not supported", .{v});
                        return;
                    }
                }
                try diags.report(.err, t.line, "Invalid value for the MERGENOBY option.", .{});
                return;
            } else if (eqi(t.text, "varinitchk")) {
                // Language Reference: Concepts p.488: VARINITCHK=ERROR STOPS the DATA step on an
                // uninitialized variable. NOTE is the SAS default and opensas's
                // exact behavior (the uninit NOTE, GH#75) → inert. WARN/ERROR/
                // ABEND upgrade that NOTE — the emitter is exec.zig's
                // noteUninitVars (a one-line upgrade once that file is free) —
                // so until then they fail LOUD rather than no-op a requested
                // safety check.
                if (i + 2 < toks.len and toks[i + 1].tag == .eq and toks[i + 2].tag == .name) {
                    const v = toks[i + 2].text;
                    if (eqi(v, "note")) {
                        i += 3;
                        continue;
                    }
                    if (eqi(v, "warn") or eqi(v, "warning") or eqi(v, "error") or eqi(v, "abend")) {
                        // GAP-gapsexitingone §5d: same shape as MERGENOBY — the
                        // guard IS the documented unimplemented set (NOTE is
                        // honoured above; garbage → "Invalid value", rc 1).
                        sas.diag.markGap();
                        try diags.report(.err, t.line, "system option VARINITCHK={s} is not supported", .{v});
                        return;
                    }
                }
                try diags.report(.err, t.line, "Invalid value for the VARINITCHK option.", .{});
                return;
            } else if (eqi(t.text, "noreplace")) {
                // Language Reference: Concepts p.178 names REPLACE/NOREPLACE. NOREPLACE must REFUSE to
                // overwrite an existing dataset — the check belongs to the
                // output drivers (exec.zig). Silently accepting it would
                // overwrite exactly what the user asked to protect → LOUD.
                // (REPLACE, the SAS default and opensas's behavior, is inert.)
                // GAP-gapsexitingone §5d: the keyword itself is the documented
                // option (a typo like `noreplac` lands on "not recognized" at
                // rc 1), so the refusal is a gap → rc 2.
                sas.diag.markGap();
                try diags.report(.err, t.line, "system option NOREPLACE is not supported", .{});
                return;
            } else if (eqi(t.text, "locale")) {
                // Existing formats and collation implement the en_US baseline.
                // Other locales must not silently retain US separators/dates.
                if (i + 2 < toks.len and toks[i + 1].tag == .eq and
                    (toks[i + 2].tag == .name or toks[i + 2].tag == .string))
                {
                    const v = toks[i + 2].text;
                    if (eqi(v, "en_US")) {
                        i += 3;
                        continue;
                    }
                    sas.diag.markGap();
                    try diags.report(.err, t.line, "system option LOCALE={s} is not supported", .{v});
                    return;
                }
                try diags.report(.err, t.line, "Invalid value for the LOCALE option.", .{});
                return;
            } else if (eqi(t.text, "validmemname")) {
                // SAS 9.4 Concepts, printed p.33: COMPAT is an alias for
                // COMPATIBLE, the ordinary member-name mode used here.
                // EXTEND requires additional member-name semantics; do not
                // silently accept it as an ordinary identifier mode.
                if (i + 2 < toks.len and toks[i + 1].tag == .eq and toks[i + 2].tag == .name) {
                    const v = toks[i + 2].text;
                    if (eqi(v, "compatible") or eqi(v, "compat")) {
                        i += 3;
                        continue;
                    }
                    if (eqi(v, "extend")) {
                        sas.diag.markGap();
                        try diags.report(.err, t.line, "system option VALIDMEMNAME=EXTEND is not supported", .{});
                        return;
                    }
                }
                try diags.report(.err, t.line, "Invalid value for the VALIDMEMNAME option.", .{});
                return;
            } else if (eqi(t.text, "validvarname")) {
                // VALIDVARNAME=V6 has one safety-relevant tooth opensas can
                // honour locally: a created variable name may not exceed 8
                // bytes. Other modes keep the V7-era 32-byte/superset handling
                // this interpreter already had; the VALUE is still validated so
                // `validvarname=v8` (a typo) dies.
                if (i + 2 < toks.len and toks[i + 1].tag == .eq and toks[i + 2].tag == .name) {
                    const v = toks[i + 2].text;
                    if (eqi(v, "v6")) {
                        sas.pdv.setValidVarName(.v6);
                    } else if (eqi(v, "v7") or eqi(v, "upcase") or eqi(v, "any")) {
                        sas.pdv.setValidVarName(.v7);
                        if (eqi(v, "any")) sas.pdv.setRequestedAny();
                    } else {
                        try diags.report(.err, t.line, "Invalid value for the VALIDVARNAME option.", .{});
                        return;
                    }
                    i += 3;
                    continue;
                }
                try diags.report(.err, t.line, "Invalid value for the VALIDVARNAME option.", .{});
                return;
            } else if (eqi(t.text, "mprint") or eqi(t.text, "nomprint") or
                eqi(t.text, "symbolgen") or eqi(t.text, "nosymbolgen") or
                eqi(t.text, "mlogic") or eqi(t.text, "nomlogic"))
            {
                // Applied by macro.zig when the scanner reads OPTIONS, before
                // it expands the next macro call. These are observable log modes.
                i += 1;
            } else if (eqi(t.text, "mautosource") or eqi(t.text, "nomautosource")) {
                // GAP-macrooptfamily — HONOURED. MAUTOSOURCE (Macro Ref ch.20
                // p.453, the SAS default) gates the autocall search: an
                // undefined macro invocation searches the SASAUTOS= directories
                // only with it on; NOMAUTOSOURCE suspends the search without
                // clearing the list. The scanner applies the statement when READ
                // (macro.zig applyOptionsStmt, so a macro invoked later in the
                // same chunk resolves); this flush-time re-apply covers a
                // hoisted statement the scan hook can miss, and is idempotent.
                sas.macro.setMautosource(eqi(t.text, "mautosource"));
                i += 1;
            } else if (eqi(t.text, "mreplace") or eqi(t.text, "nomreplace")) {
                // GAP-macrooptfamily — HONOURED. MREPLACE (ch.20 p.478, the SAS
                // default) is opensas's existing redefine-allows behavior;
                // NOMREPLACE makes a REdefinition ERROR in SAS's own wording and
                // keeps the original definition (macro.zig handleMacro; oracle
                // probe: the second %macro errors, a following
                // invocation runs the FIRST body, execution continues). Same
                // read-time + flush-time pair as MAUTOSOURCE.
                session.setMreplace(eqi(t.text, "mreplace"));
                i += 1;
            } else if (eqi(t.text, "mcompilenote")) {
                // GAP-macrooptfamily — HONOURed where honest. MCOMPILENOTE=
                // NONE|NOAUTOCALL|ALL (ch.20 p.454, default NONE): a NOTE at
                // macro compile completion; NOAUTOCALL skips autocall-loaded
                // macros, ALL includes them (macro.zig emits the doc's own
                // example line; real SAS's "<n> instructions <m> bytes." second
                // line is ponytail'd — no honest number for a tree-walker). A
                // value outside the doc's three (e.g. AUTOCALL, not on the 9.4
                // syntax line) is a typo'd VALUE → rc 1, not a gap (D-018: the
                // doc enumerates these values in one place).
                if (i + 2 < toks.len and toks[i + 1].tag == .eq and toks[i + 2].tag == .name) {
                    const v = toks[i + 2].text;
                    if (eqi(v, "none")) {
                        session.setMcompileNote(.none);
                    } else if (eqi(v, "noautocall")) {
                        session.setMcompileNote(.noautocall);
                    } else if (eqi(v, "all")) {
                        session.setMcompileNote(.all);
                    } else {
                        try diags.report(.err, t.line, "Invalid value for the MCOMPILENOTE option.", .{});
                        return;
                    }
                    i += 3;
                } else {
                    try diags.report(.err, t.line, "Invalid value for the MCOMPILENOTE option.", .{});
                    return;
                }
            } else if (eqi(t.text, "sasautos")) {
                // GAP-macrooptfamily — HONOURED, the sharpest arm. SASAUTOS=
                // spec | (spec, spec, …) (ch.20 p.482) REPLACES the autocall
                // directory list the engine (macro.zig tryAutocall) searches in
                // order — until now only --sasautos/$SASAUTOS could reach it. A
                // spec is a quoted host path or a fileref. Keep bare fileref
                // names for lookup at autocall search time, including after a
                // later FILENAME rebind. This arm is the value AUTHORITY:
                // it sees `&ref` values resolved, fails LOUD on a value-less or
                // malformed form (a typo'd VALUE stays rc 1 — D-018), and gaps a
                // list longer than the engine's 8 slots (an opensas ceiling, not
                // a SAS one — D-009, the FILENAME fileref precedent).
                var specs: [sas.macro.max_autocall_dirs]sas.macro.AutocallSpec = undefined;
                var n: usize = 0;
                var malformed = false;
                if (i + 2 < toks.len and toks[i + 1].tag == .eq) {
                    var j = i + 2;
                    if (toks[j].tag == .lparen) {
                        j += 1;
                        while (j < toks.len and toks[j].tag != .rparen) : (j += 1) {
                            if (toks[j].tag == .comma) continue;
                            if (toks[j].tag != .string and toks[j].tag != .name) {
                                malformed = true;
                                break;
                            }
                            if (n < specs.len) specs[n] = .{ .text = toks[j].text, .is_fileref = toks[j].tag == .name };
                            n += 1;
                        }
                        if (j < toks.len and toks[j].tag == .rparen) j += 1 else malformed = true;
                    } else if (toks[j].tag == .string or toks[j].tag == .name) {
                        specs[0] = .{ .text = toks[j].text, .is_fileref = toks[j].tag == .name };
                        n = 1;
                        j += 1;
                    } else malformed = true;
                    if (!malformed and n > 0) i = j;
                } else malformed = true;
                if (malformed or n == 0) {
                    try diags.report(.err, t.line, "Invalid value for the SASAUTOS option.", .{});
                    return;
                }
                if (n > specs.len) {
                    // our ceiling, valid SAS refused by opensas → gap, rc 2
                    sas.diag.markGap();
                    try diags.report(.err, t.line, "too many SASAUTOS locations (max {d})", .{specs.len});
                    return;
                }
                sas.macro.setAutocallSpecs(specs[0..n]);
            } else if (eqi(t.text, "macro") or eqi(t.text, "nomacro") or
                eqi(t.text, "blotkeywords") or eqi(t.text, "noblotkeywords"))
            {
                // GAP-macrooptfamily. MACRO|NOMACRO (ch.20 p.449) and
                // BLOTKEYWORDS|NOBLOTKEYWORDS (p.444) are the only ch.20 options
                // whose Valid-in line EXCLUDES the OPTIONS statement
                // (configuration file / SAS invocation only) — and real SAS
                // matches that: an OPTIONS use draws `WARNING 11-12: SAS option
                // MACRO is valid only at startup of the SAS System or startup of
                // a SAS process. The SAS option is ignored.` (BLOTKEYWORDS draws
                // the same shape, WARNING 30-12) and the run continues with the
                // macro facility still on. opensas
                // honours that exact shape: warn, ignore, keep expanding. NOT a
                // D-018 rc-2 gap — real SAS ignores the runtime form too, so
                // there is no unimplemented behavior to gap.
                try diags.warn(t.line, "SAS option {s} is valid only at startup of the SAS System or startup of a SAS process. The SAS option is ignored.", .{t.text});
                i += 1;
            } else if (eqi(t.text, "mcompile")) {
                // MCOMPILE (ch.20 p.453) is the SAS default and opensas's
                // behavior (new macro definitions allowed) → inert. Its other
                // half NOMCOMPILE is a gap arm below.
                i += 1;
            } else if (eqi(t.text, "nomcompile") or
                eqi(t.text, "mcoverage") or eqi(t.text, "nomcoverage") or
                eqi(t.text, "mexecnote") or eqi(t.text, "nomexecnote") or
                eqi(t.text, "mfile") or eqi(t.text, "nomfile") or
                eqi(t.text, "mlogicnest") or eqi(t.text, "nomlogicnest") or
                eqi(t.text, "mprintnest") or eqi(t.text, "nomprintnest") or
                eqi(t.text, "cmdmac") or eqi(t.text, "nocmdmac") or
                eqi(t.text, "implmac") or eqi(t.text, "noimplmac") or
                eqi(t.text, "mautocomploc") or eqi(t.text, "nomautocomploc") or
                eqi(t.text, "mautolocdisplay") or eqi(t.text, "nomautolocdisplay") or
                eqi(t.text, "mautolocindes") or eqi(t.text, "nomautolocindes"))
            {
                // GAP-macrooptfamily §5: documented Macro-facility TOGGLES
                // ("Valid in: … OPTIONS statement", ch.20) opensas cannot
                // honour. Accepted + rc-2 gap + RECOVERABLE (the run continues),
                // never rc 1 "not recognized" + errhalt-skip — that pair was the
                // MED run-killer this ticket files.
                try gapMacroOption(diags, t.line, t.text);
                i += 1;
            } else if (eqi(t.text, "mcoverageloc") or eqi(t.text, "mexecsize") or
                eqi(t.text, "msymtabmax") or eqi(t.text, "mvarsize"))
            {
                // §5, value form: MCOVERAGELOC=fileref|file-specification
                // (p.459), MEXECSIZE=n|nK|nM|nG|nT|hexX|MIN|MAX (p.461),
                // MSYMTABMAX=/MVARSIZE= n|nK|nM|nG|MAX (p.479/480). Same
                // recoverable gap class; the VALUE is consumed so the rest of
                // the statement still applies, and a value-less form is a
                // typo'd VALUE (rc 1), not a gap.
                if (i + 1 < toks.len and toks[i + 1].tag == .eq and i + 2 < toks.len and
                    (toks[i + 2].tag == .number or toks[i + 2].tag == .name or toks[i + 2].tag == .string))
                {
                    try gapMacroOption(diags, t.line, t.text);
                    i += 1 + skipOptionValue(toks, i + 1, t.text);
                } else {
                    try diags.report(.err, t.line, "Invalid value for the {s} option.", .{t.text});
                    return;
                }
            } else if (eqi(t.text, "sqlgeneration")) {
                // STAT-FREQ-020: SQLGENERATION= controls in-database SQL
                // generation for DBMS tables only (S154 ch.47 "In-Database
                // Computation": "controlled by the SQLGENERATION option, which
                // you can specify in either a LIBNAME statement or an OPTIONS
                // statement"). opensas has no DBMS engine — every LIBNAME
                // DBMS engine is rejected at the statement — so every table a
                // procedure reads is a SAS data set, where the option has no
                // effect in SAS either: INERT, results equivalent. The value
                // grammar is validated (sqlgenerationValue); what it accepts
                // and rejects was read off a SAS 9.4M9 run.
                switch (sqlgenerationValue(toks, i + 1)) {
                    .ok => |n| i += 1 + n,
                    .missing => {
                        try diags.report(.err, t.line, "Expect an equal sign and value to follow SAS option SQLGENERATION.", .{});
                        return;
                    },
                    .invalid => |r| {
                        try diags.report(.err, t.line, "Invalid option value {s} for SAS option SQLGENERATION.", .{try sqlgenerationEcho(a, toks, r.start, r.end)});
                        return;
                    },
                    .unverified => {
                        sas.diag.markGap();
                        try diags.report(.err, t.line, "SQLGENERATION= value form is not supported (only name, quoted and parenthesised values were verified)", .{});
                        return;
                    },
                }
            } else if (eqi(t.text, "cardimage") or eqi(t.text, "errorabend")) {
                // GH#65 ISS-nocardimage: real SAS 9.4 system options whose ON
                // half changes results — CARDIMAGE processes source and data
                // lines as 80-byte card images (long DATALINES records are cut),
                // ERRORABEND turns an ERROR into an abend. opensas implements
                // neither, so the truth is "unimplemented" (rc 2), not the
                // catch-all's "not recognized" (rc 1, a typo's verdict). The
                // default halves NOCARDIMAGE/NOERRORABEND are inert below.
                sas.diag.markGap();
                try diags.report(.err, t.line, "system option {s} is not implemented (only the default NO{s} behaviour is supported)", .{ t.text, t.text });
                return;
            } else if (isInertOption(t.text)) {
                // STAT-CONTENTS-001: CENTER/NOCENTER stay inert elsewhere; the
                // CONTENTS Position listing reads the flag and gaps under CENTER.
                if (eqi(t.text, "center")) sas.io.global_center = true else if (eqi(t.text, "nocenter")) sas.io.global_center = false;
                i += 1;
                i += skipOptionValue(toks, i, t.text);
            } else {
                // Neither honoured nor a known-inert option: a typo (`obbs=2`)
                // or a real option nobody filed → LOUD, naming it (D-002).
                try diags.report(.err, t.line, "system option {s} is not recognized", .{t.text});
                return;
            }
        }
    }
    // ods/x: accepted, no-op
    if (startsWithI(kw, "filename")) {
        // `filename REF "path";` — register the fileref so a later INFILE/FILE
        // can name it (GAP-filenameref: FILENAME was inert → the bare fileref
        // hit the parser's quoted-path requirement and errored). A device keyword
        // other than DISK (e.g. PIPE) fails LOUD — no PIPE engine. Forms with no
        // path (`filename ref;`, `filename ref clear;`) stay accepted-inert.
        if (toks.len >= 2 and toks[1].tag == .name) {
            var j: usize = 2;
            var device: ?[]const u8 = null;
            if (j < toks.len and toks[j].tag == .name) {
                device = toks[j].text;
                j += 1;
            }
            if (device) |kind| if (eqi(kind, "temp")) {
                try registerTemporaryFilename(a, diags, toks[1].line, toks[1].text);
                try applyFilenameOptions(diags, toks, j);
                return;
            };
            if (device) |kind| if (eqi(kind, "clear")) {
                if (j < toks.len and toks[j].tag != .semicolon and toks[j].tag != .eof) return diags.fail(error.ParseError, toks[1].line, "FILENAME CLEAR takes no further options", .{});
                clearFileref(toks[1].text);
                return;
            };
            // BUG-filenameconcatnoop: the FILENAME CONCATENATION form
            // `filename ref ('a.txt' 'b.txt');` (Language Reference: Concepts Table 21.5 p.517:
            // "FILENAME statement with concatenation, wildcard, or piping")
            // was silently accepted and registered NOTHING — the later INFILE
            // then errored "expected an infile path" exactly as if the REF
            // were undefined, pointing the user at the wrong statement. No
            // concat engine exists, so fail LOUD at the FILENAME statement,
            // like the sibling `pipe` device on the same Table 21.5 row.
            if (j < toks.len and toks[j].tag == .lparen) {
                // GAP-gapsexitingone §5d: the guard is the lparen itself — the
                // documented concatenation form, valid SAS → gap, rc 2.
                sas.diag.markGap();
                return diags.fail(error.ParseError, toks[1].line, "FILENAME concatenation (a parenthesised list of files) is not supported", .{});
            }
            if (j < toks.len and toks[j].tag == .string) {
                if (device) |d| if (!eqi(d, "disk")) {
                    // GAP-gapsexitingone §5d SPLIT: a DOCUMENTED device keyword
                    // (the FILENAME syntax diagram's closed list — PIPE, FTP,
                    // SOCKET, …) is valid SAS we lack an engine for → gap, rc 2,
                    // same message. Anything else is a typo'd device word →
                    // rc 1, "not recognized" (the OPTIONS-statement wording).
                    if (isDocFilenameDevice(d)) {
                        sas.diag.markGap();
                        return diags.fail(error.ParseError, toks[1].line, "FILENAME device {s} is not supported (DISK only)", .{d});
                    }
                    return diags.fail(error.ParseError, toks[1].line, "FILENAME device {s} is not recognized (DISK only)", .{d});
                };
                try registerFileref(diags, toks[1].line, toks[1].text, toks[j].text);
                // GAP-filenameopt: trailing name=value options after the path
                // were parsed and silently IGNORED (the audit probe) — a typo'd
                // `lrelc=100` vanished. Enumerate (SAS 9.4 FILENAME statement,
                // DISK device) and end in a real else:
                //   LRECL=<n>      — the record length: PUT wraps there when the
                //     fileref is a FILE destination, INFILE truncates longer
                //     records to it (resolveFilerefs passes it to both).
                //   TERMSTR=CRLF|CR|LF|NL — INERT: the reader splits on \n and
                //     trims \r (io.zig readLines), so every terminator variant
                //     reads byte-identically.
                //   RECFM=V — INERT: variable-length records are the only record
                //     form the reader has. RECFM=<fixed-length F/N…> would need
                //     a padded-record reader → LOUD, never a silent line-split.
                //   anything else (ENCODING=, a typo, …) → LOUD, naming it.
                try applyFilenameOptions(diags, toks, j + 1);
            }
        }
    }
    // ponytail: opensas renders to ONE output stream (the listing), so ODS
    // destination open/close (`ods listing/html/pdf/rtf/csv/excel/html5 [close]`,
    // `ods _all_ close`) and the results/graphics/escapechar toggles are
    // accepted-as-listing no-ops — output correctly stays on stdout, and a
    // `ods pdf; … ods pdf close;` wrap around a PROC must still run and print.
    // OUTPUT is an independent typed destination. Listing selection and tracing
    // are driven from named objects in each implemented procedure.
    if (eqi(kw, "ods") and toks.len >= 2 and toks[1].tag == .name) {
        const sub = toks[1].text;
        if (native_graphics_session) |graphics| try graphics.configure(toks);
        if (try ods_listing.parse(a, diags, toks)) return;
        if (eqi(sub, "output")) {
            return ods_capture.parse(a, diags, toks);
        }
    }
}

// ── FILENAME fileref registry (GAP-filenameref) ─────────────────────────────
// Session-wide, like the global OBS=/MISSING= state: paths are token slices
// (program-lifetime), so no allocation. ponytail: fixed 64 slots — a program
// declaring more filerefs errors loud rather than silently dropping one.
const Fileref = struct { name: []const u8, path: []const u8, lrecl: ?[]const u8 = null };
const max_filerefs = 64;
var filerefs: [max_filerefs]Fileref = undefined;
var fileref_count: usize = 0;

fn registerFileref(diags: *sas.diag.Diagnostics, line: usize, name: []const u8, path: []const u8) sas.diag.Error!void {
    for (filerefs[0..fileref_count]) |*f| if (eqi(f.name, name)) { // re-declaration re-binds
        if (!std.mem.eql(u8, f.path, path)) releaseTemporaryFilename(f.path);
        f.path = path;
        f.lrecl = null;
        return;
    };
    if (fileref_count == max_filerefs) {
        // GAP-gapsexitingone §5d: the 64-slot ceiling is OURS — SAS 9.4 has no
        // fileref limit, so a program tripping it is valid SAS refused by an
        // opensas limitation → gap, rc 2 (D-009).
        sas.diag.markGap();
        return diags.fail(error.ParseError, line, "too many FILENAME filerefs (max {d})", .{max_filerefs});
    }
    filerefs[fileref_count] = .{ .name = name, .path = path };
    fileref_count += 1;
}

// Owned TEMP paths are unique, portable, and live only for this interpretation.
var temporary_filenames: std.ArrayList([]const u8) = .empty;
fn releaseTemporaryFilename(path: []const u8) void {
    const iov = std.Io.Threaded.global_single_threaded.io();
    for (temporary_filenames.items, 0..) |owned, index| if (std.mem.eql(u8, owned, path)) {
        Io.Dir.cwd().deleteFile(iov, path) catch {};
        _ = temporary_filenames.swapRemove(index);
        return;
    };
}
fn clearFileref(name: []const u8) void {
    var i: usize = 0;
    while (i < fileref_count) {
        if (eqi(name, "_all_") or eqi(filerefs[i].name, name)) {
            releaseTemporaryFilename(filerefs[i].path);
            fileref_count -= 1;
            filerefs[i] = filerefs[fileref_count];
        } else i += 1;
    }
}
fn cleanupTemporaryFilenames() void {
    while (temporary_filenames.items.len > 0) {
        const path = temporary_filenames.items[temporary_filenames.items.len - 1];
        releaseTemporaryFilename(path);
    }
    temporary_filenames = .empty;
}
// FILENAME TEMP filerefs bound when the macro layer READ their statement,
// before the statement runs: `filename t temp; %let p=%sysfunc(pathname(t));`
// resolves at read time, and the statement's later execution must keep that
// same file rather than create a second one.
var read_time_temps: std.ArrayList([]const u8) = .empty;
var temp_alloc: std.mem.Allocator = undefined; // the run arena (set by interpret)

/// Read-time FILENAME TEMP (macro.zig applyFilenameStmt): create the
/// temporary file and bind the fileref now. Silent — a failure leaves the
/// name unbound and the statement's execution reports it.
fn registerTemporaryFilenameReadTime(name: []const u8) void {
    for (read_time_temps.items) |n| if (eqi(n, name) and findFileref(name) != null) return; // bound, not yet executed
    const path = createTemporaryFile(temp_alloc) catch return;
    clearFileref(name);
    temporary_filenames.append(temp_alloc, path) catch return;
    registerFilerefReadTime(name, path);
    read_time_temps.append(temp_alloc, name) catch {};
}

/// A fresh empty temporary file; its arena-owned path.
fn createTemporaryFile(a: std.mem.Allocator) ![]const u8 {
    const iov = std.Io.Threaded.global_single_threaded.io();
    var dir = try Io.Dir.cwd().createDirPathOpen(iov, ".zig-cache/filename-temp", .{});
    defer dir.close(iov);
    var nonce: [16]u8 = undefined;
    iov.random(&nonce);
    const hex = std.fmt.bytesToHex(nonce, .lower);
    const file = try dir.createFile(iov, &hex, .{ .exclusive = true });
    file.close(iov);
    return std.fmt.allocPrint(a, ".zig-cache/filename-temp/{s}", .{hex});
}

fn registerTemporaryFilename(a: std.mem.Allocator, d: *sas.diag.Diagnostics, line: usize, name: []const u8) sas.diag.Error!void {
    // Already bound when the macro layer read this statement: keep that file.
    for (read_time_temps.items, 0..) |n, i| if (eqi(n, name)) {
        _ = read_time_temps.swapRemove(i);
        if (findFileref(name) != null) return;
        break;
    };
    const iov = std.Io.Threaded.global_single_threaded.io();
    var dir = Io.Dir.cwd().createDirPathOpen(iov, ".zig-cache/filename-temp", .{}) catch return d.fail(error.ExecError, line, "FILENAME TEMP: cannot create work storage", .{});
    defer dir.close(iov);
    var nonce: [16]u8 = undefined;
    iov.random(&nonce);
    const hex = std.fmt.bytesToHex(nonce, .lower);
    const file = dir.createFile(iov, &hex, .{ .exclusive = true }) catch return d.fail(error.ExecError, line, "FILENAME TEMP: cannot create temporary file", .{});
    file.close(iov);
    const path = try std.fmt.allocPrint(a, ".zig-cache/filename-temp/{s}", .{hex});
    errdefer Io.Dir.cwd().deleteFile(iov, path) catch {};
    clearFileref(name);
    try temporary_filenames.append(a, path);
    try registerFileref(d, line, name, path);
}

fn findFileref(name: []const u8) ?[]const u8 {
    for (filerefs[0..fileref_count]) |f| if (eqi(f.name, name)) return f.path;
    return null;
}

fn registerFilerefReadTime(name: []const u8, path: []const u8) void {
    for (filerefs[0..fileref_count]) |*f| if (eqi(f.name, name)) {
        if (!std.mem.eql(u8, f.path, path)) {
            releaseTemporaryFilename(f.path);
            f.lrecl = null;
        }
        f.path = path;
        return;
    };
    if (fileref_count == max_filerefs) return; // handleGlobal reports the real error later
    filerefs[fileref_count] = .{ .name = name, .path = path };
    fileref_count += 1;
}

/// GAP-macrooptfamily §5 report: a documented Macro-facility system option
/// (Macro Ref ch.20, "Valid in: … OPTIONS statement") opensas cannot honour.
/// markGap → rc 2 ("file an opensas issue", D-009); macroErr makes it
/// RECOVERABLE — real SAS runs these options clean, so errhalt-skipping the
/// rest of the run would change the program's result while pointing the user
/// at their own SAS. That rc-1-plus-errhalt pair was the MED run-killer this
/// ticket files; the caller keeps consuming the statement so any remaining
/// options still apply.
fn gapMacroOption(diags: *sas.diag.Diagnostics, line: usize, name: []const u8) !void {
    sas.diag.markGap();
    var buf: [32]u8 = undefined; // option names are short; stack upper-case
    const uname = if (name.len <= buf.len) blk: {
        for (name, 0..) |c, k| buf[k] = std.ascii.toUpper(c);
        break :blk buf[0..name.len];
    } else name;
    try diags.macroErr(line, "system option {s} is not supported", .{uname});
}

const SqlGenValue = union(enum) { ok: usize, missing, invalid: struct { start: usize, end: usize }, unverified };

/// STAT-FREQ-020: the `= value` of SQLGENERATION, `j` pointing just past the
/// option name. `.ok` carries the token count consumed (the `=` included);
/// `.invalid` the value's token range [start, end).
/// Observed on SAS 9.4M9 (OPTIONS statement): NONE,
/// DBMS, `''` (reset to the default), `(NONE DBMS='TERADATA')`,
/// `(DBMS EXCLUDEDB='ORACLE' EXCLUDEPROC="teradata='freq'")` are accepted;
/// `bogus`, `'bogus'`, `(bogus)`, `(dbms foo='x')` are each
/// `ERROR 14-12: Invalid option value <VALUE> for SAS option SQLGENERATION.`;
/// no value is `ERROR 26-12: Expect an equal sign and value`. A value of any
/// other token class (a number, …) was not observed: `.unverified` — the
/// caller gaps it rather than guess a class (D-018).
fn sqlgenerationValue(toks: []const Token, j: usize) SqlGenValue {
    if (j >= toks.len or toks[j].tag != .eq or j + 1 >= toks.len or toks[j + 1].tag == .semicolon) return .missing;
    const v = toks[j + 1];
    const one: SqlGenValue = .{ .invalid = .{ .start = j + 1, .end = j + 2 } };
    switch (v.tag) {
        .name => return if (eqi(v.text, "none") or eqi(v.text, "dbms")) .{ .ok = 2 } else one,
        .string => {
            const s = std.mem.trim(u8, v.text, " ");
            return if (s.len == 0 or eqi(s, "none") or eqi(s, "dbms")) .{ .ok = 2 } else one;
        },
        .lparen => {
            var close = j + 2;
            while (close < toks.len and toks[close].tag != .rparen and toks[close].tag != .semicolon) close += 1;
            if (close >= toks.len or toks[close].tag != .rparen) return .unverified;
            const bad: SqlGenValue = .{ .invalid = .{ .start = j + 1, .end = close + 1 } };
            var k = j + 2;
            if (k >= close or toks[k].tag != .name or !(eqi(toks[k].text, "none") or eqi(toks[k].text, "dbms"))) return bad;
            k += 1;
            while (k < close) {
                if (k + 2 < close and toks[k].tag == .name and toks[k + 1].tag == .eq and toks[k + 2].tag == .string and
                    (eqi(toks[k].text, "dbms") or eqi(toks[k].text, "excludedb") or eqi(toks[k].text, "excludeproc")))
                {
                    k += 3;
                } else return bad;
            }
            return .{ .ok = close + 1 - j };
        },
        else => return .unverified,
    }
}

/// The value as SAS echoes it in ERROR 14-12: upper-cased, a lone quoted
/// value unquoted (`'bogus'` → BOGUS), a group re-spaced (`(DBMS FOO='X')`).
fn sqlgenerationEcho(a: std.mem.Allocator, toks: []const Token, start: usize, end: usize) ![]const u8 {
    var buf: std.ArrayList(u8) = .empty;
    if (end - start == 1) {
        try buf.appendSlice(a, toks[start].text);
    } else for (toks[start..end], start..) |tk, k| {
        const glue = k == start or toks[k - 1].tag == .lparen or toks[k - 1].tag == .eq or tk.tag == .rparen or tk.tag == .eq;
        if (!glue) try buf.append(a, ' ');
        switch (tk.tag) {
            .lparen => try buf.append(a, '('),
            .rparen => try buf.append(a, ')'),
            .eq => try buf.append(a, '='),
            .string => {
                try buf.append(a, '\'');
                try buf.appendSlice(a, tk.text);
                try buf.append(a, '\'');
            },
            else => try buf.appendSlice(a, tk.text),
        }
    }
    for (buf.items) |*c| c.* = std.ascii.toUpper(c.*);
    return buf.items;
}

/// The D-014 INERT allowlist for the OPTIONS statement (BUG-optionsstmtswallow):
/// display/pagination/log cosmetics and session tuning that a batch
/// interpreter with no windowing environment genuinely cannot observe. An
/// option belongs here ONLY when accepting it silently can never change data
/// or listing content — anything that can is honoured in handleGlobal's
/// OPTIONS chain or fails loud there. (MINOPERATOR/MINDELIMITER look inert
/// here only because the macro layer already applied them at scan time —
/// BUG-minoperatoropt; the statement text passes through to us.)
fn isInertOption(name: []const u8) bool {
    const list = [_][]const u8{
        // listing cosmetics (opensas listings are unpaginated plain text)
        "date",         "nodate",      "number",     "nonumber",   "center",
        "nocenter",     "pageno",      "papersize",  "orientation",
        "topmargin",    "bottommargin", "leftmargin", "rightmargin",
        "formchar",     "formdlim",
        // label display is OPT-IN per proc (PROC PRINT LABEL/SPLIT=), never a
        // system default — LABEL/NOLABEL toggle a default nothing reads here
        "label",        "nolabel",
        // log cosmetics
        "source",       "nosource",    "source2",    "nosource2",   "echo",
        "noecho",       "msglevel",    "stimer",     "nostimer",    "fullstimer",
        "nofullstimer",
        // Remaining macro toggles (the `in` gate is applied by macro.zig;
        // MPRINT/SYMBOLGEN/MLOGIC have observable log behavior above).
        "mrecall",      "nomrecall",   "merror",     "nomerror",
        "serror",       "noserror",    "quotelenmax", "noquotelenmax",
        "minoperator",  "nominoperator", "mindelimiter", "mstored",  "nomstored",
        "sasmstore",
        // case translation (opensas names are case-insensitive throughout)
        "caps",         "nocaps",
        // session/storage tuning: no observable effect on values or listings
        "compress",     "reuse",       "bufsize",    "bufno",       "blksize",
        "sortsize",     "memsize",     "realmemsize", "sumsize",    "cpucount",
        "threads",      "nothreads",   "s",          "s2",          "spool",
        "nospool",      "dtreset",     "nodtreset",  "noerrorabend", "replace",
        // GH#65: NOCARDIMAGE is the SAS 9.4 default and what opensas does —
        // DATALINES records are never cut or padded to 80-byte card images
        // (fixture options_nocardimage). CARDIMAGE itself is a loud gap above.
        "nocardimage",
        // format search order: there are no format catalogs — PROC FORMAT
        // registers into the single global table (format.zig), nothing to search
        "fmtsearch",
    };
    for (list) |o| if (eqi(name, o)) return true;
    return false;
}

/// Tokens past the optional `= value` of an inert OPTIONS entry, `i` pointing
/// just past the option NAME: 0 when no `=` follows, else the eq plus the
/// value — a scalar (number/string/name, optionally signed) or a balanced (…)
/// group (`fmtsearch=(lib work)`). A dangling `=` consumes nothing; the main
/// loop's non-name guard then errors on it.
fn skipOptionValue(toks: []const Token, i: usize, option_name: []const u8) usize {
    if (i >= toks.len or toks[i].tag != .eq) return 0;
    var j = i + 1;
    if (j < toks.len and toks[j].tag == .lparen) {
        var depth: usize = 0;
        while (j < toks.len) : (j += 1) {
            if (toks[j].tag == .lparen) {
                depth += 1;
            } else if (toks[j].tag == .rparen) {
                depth -= 1;
                if (depth == 0) {
                    j += 1;
                    break;
                }
            }
        }
        return j - i;
    }
    if (j + 1 < toks.len and (toks[j].tag == .minus or toks[j].tag == .plus) and toks[j + 1].tag == .number) {
        if (j + 2 < toks.len and toks[j + 2].tag == .name and isOptionNumericSuffix(option_name, toks[j + 2].text)) return 4;
        return 3;
    }
    if (j < toks.len and toks[j].tag == .number) {
        // A suffix lexes as a separate name: size (`bufsize=64k`) or page
        // dimension (`leftmargin=0.5in`, BUG-marginunit-suffix).
        if (j + 1 < toks.len and toks[j + 1].tag == .name and isOptionNumericSuffix(option_name, toks[j + 1].text)) return 3;
        return 2;
    }
    if (j < toks.len and (toks[j].tag == .string or toks[j].tag == .name)) return 2;
    return 0;
}

fn isOptionNumericSuffix(option_name: []const u8, text: []const u8) bool {
    if (text.len == 1 and std.mem.indexOfScalar(u8, "kmgKMg", text[0]) != null) return true;
    if (!isMarginOption(option_name)) return false;
    inline for (.{ "in", "cm" }) |unit| {
        if (eqi(text, unit)) return true;
    }
    return false;
}

fn isMarginOption(name: []const u8) bool {
    inline for (.{ "topmargin", "bottommargin", "leftmargin", "rightmargin" }) |margin| {
        if (eqi(name, margin)) return true;
    }
    return false;
}

/// The trailing `name=value` options of a FILENAME statement (DISK or TEMP),
/// from toks[k0] on, for the fileref toks[1] (already registered). Reports
/// an unsupported or garbage option and returns.
fn applyFilenameOptions(diags: *sas.diag.Diagnostics, toks: []const Token, k0: usize) !void {
    var k = k0;
    while (k < toks.len and toks[k].tag != .semicolon) {
        const t = toks[k];
        if (t.tag == .name and k + 2 < toks.len and toks[k + 1].tag == .eq) {
            const v = toks[k + 2];
            if (eqi(t.text, "lrecl") and v.tag == .number) {
                for (filerefs[0..fileref_count]) |*f| if (eqi(f.name, toks[1].text)) {
                    f.lrecl = v.text;
                };
                k += 3;
            } else if (eqi(t.text, "termstr") and v.tag == .name and
                (eqi(v.text, "crlf") or eqi(v.text, "cr") or eqi(v.text, "lf") or eqi(v.text, "nl")))
            {
                k += 3; // INERT: the line reader observes neither (see the FILENAME arm)
            } else if (eqi(t.text, "recfm") and v.tag == .name and eqi(v.text, "v")) {
                k += 3; // INERT: the line reader observes neither (see the FILENAME arm)
            } else if (eqi(t.text, "recfm")) {
                // report+return (the OPTIONS-arm style in this same
                // function): captured .err, later steps errhalt-skip.
                // GAP-gapsexitingone §5d SPLIT: a documented record
                // form (F/N/P/VB/VS/VBS/U/D — V is the inert arm
                // above) is valid SAS → gap, rc 2, same message;
                // garbage is a typo'd value → rc 1.
                if (isDocRecfm(v.text)) {
                    sas.diag.markGap();
                    try diags.report(.err, t.line, "FILENAME RECFM={s} is not supported (the reader is variable-length records only)", .{v.text});
                } else {
                    try diags.report(.err, t.line, "Invalid value for the RECFM= FILENAME option.", .{});
                }
                return;
            } else {
                try diags.report(.err, t.line, "FILENAME option {s} is not supported", .{t.text});
                return;
            }
        } else {
            try diags.report(.err, t.line, "unexpected token {s} in the FILENAME statement", .{t.text});
            return;
        }
    }
}

/// Rewrite `infile REF;` / `file REF;` naming a registered fileref into the
/// quoted path the parser requires (parser.zig owns the INFILE/FILE grammar and
/// only takes a .string — resolving here as a token patch keeps the parser
/// untouched). No registered filerefs (the common case) or no match → the
/// original slice, no copy.
fn resolveFilerefs(a: std.mem.Allocator, body: []const Token) ![]const Token {
    if (fileref_count == 0) return body;
    var patched: std.ArrayList(Token) = .empty;
    var done: usize = 0; // body tokens already copied into `patched`
    for (body, 0..) |t, i| {
        if (t.tag != .name or !(eqi(t.text, "infile") or eqi(t.text, "file"))) continue;
        if (i + 1 >= body.len or body[i + 1].tag != .name) continue;
        const ref = for (filerefs[0..fileref_count]) |f| {
            if (eqi(f.name, body[i + 1].text)) break f;
        } else continue;
        const line = body[i + 1].line;
        try patched.appendSlice(a, body[done .. i + 1]);
        try patched.append(a, .{ .tag = .string, .text = ref.path, .line = line });
        // The FILENAME LRECL= rides along as a FILE/INFILE option, ahead of
        // the statement's own options so an explicit LRECL= there wins.
        if (ref.lrecl) |n| try patched.appendSlice(a, &.{
            .{ .tag = .name, .text = "lrecl", .line = line },
            .{ .tag = .eq, .text = "=", .line = line },
            .{ .tag = .number, .text = n, .line = line },
        });
        done = i + 2;
    }
    if (done == 0) return body;
    try patched.appendSlice(a, body[done..]);
    return patched.items;
}

fn startsWithI(text: []const u8, prefix: []const u8) bool {
    return text.len >= prefix.len and eqi(text[0..prefix.len], prefix);
}

/// Read a DATA-statement output dataset name at `*pos`, consuming a two-level
/// `libref.member` when present (`DATA TOKEEP.TOKDM;` — DSOPT-out). Advances `pos`
/// past the name (and the `.member`). The full `libref.member` string is the
/// dataset name, so writeLibOutputs routes it to the libref like SET reads do.
fn dataName(a: std.mem.Allocator, toks: []const Token, pos: *usize) sas.diag.Error![]const u8 {
    var name = toks[pos.*].text;
    pos.* += 1;
    if (pos.* + 1 < toks.len and toks[pos.*].tag == .dot and toks[pos.* + 1].tag == .name) {
        name = try std.fmt.allocPrint(a, "{s}.{s}", .{ name, toks[pos.* + 1].text });
        pos.* += 2;
    }
    return name;
}

fn runStep(a: std.mem.Allocator, out: *std.ArrayList(u8), lib: *sas.exec.Library, diags: *sas.diag.Diagnostics, toks: []const Token, g: *Globals, io: ?Io, librefs: []const Libref, reg_session: *?sas.reg.Session, glm_session: *?sas.glm.Session) sas.diag.Error!void {
    if (eqi(toks[0].text, "data")) {
        // header: `data [name] ;`  — a name, else an anonymous output dataset.
        var pos: usize = 1;
        var name: []const u8 = "";
        if (pos < toks.len and toks[pos].tag == .name) {
            name = try dataName(a, toks, &pos); // handles a two-level `libref.member`
        } else {
            // `data;` — SAS 9.4 names the data set DATA1, DATA2, ... (DATAn)
            name = try lib.nextDataN();
        }
        // dataset options on the primary: `data out(keep=x rename=(a=b)); …` — the
        // option tokens (between the parens) are applied to the result after the
        // step runs (DSOPT); io.zig owns the parse+apply, main just carves them out.
        const opt_toks = if (pos < toks.len and toks[pos].tag == .lparen) skipParens(toks, &pos) else &[_]Token{};
        // `data a b …;` declares several output datasets (SAS 9.4 Language Reference: Concepts, DATA
        // statement): the implicit bottom-of-step output — and a bare
        // `output;` — writes the current observation to EVERY named dataset,
        // and ALL are created even when zero observations are written
        // (BUG-multioutput; silently dropping the extras was data loss).
        // Collect the extras WITH their per-dataset options; runData registers
        // them up front and the executor fans the writes out (DSMULTI). Extra
        // names may be two-level (`data a.b c.d;`), so consume the `.member`
        // before any options.
        var extras: std.ArrayList(DataOut) = .empty;
        while (pos < toks.len and toks[pos].tag == .name) {
            const xname = try dataName(a, toks, &pos);
            const xopts = if (pos < toks.len and toks[pos].tag == .lparen) skipParens(toks, &pos) else &[_]Token{};
            try extras.append(a, .{ .name = xname, .opt_toks = xopts });
        }
        if (pos >= toks.len or toks[pos].tag != .semicolon) {
            failLoud("DATA step options are not supported", .{});
            return;
        }
        // Reject invalid output options before running the body or replacing
        // any member, including when the bad option is on a secondary output.
        var primary = DataOut{ .name = name, .opt_toks = opt_toks };
        defer primary.intent.deinit();
        defer for (extras.items) |*x| x.intent.deinit();
        try primary.prepare(diags, librefs, io != null);
        for (extras.items) |*x| try x.prepare(diags, librefs, io != null);
        if (diags.hasStepErrors()) return;
        try runData(a, out, lib, diags, toks[pos + 1 ..], &primary, io, extras.items, g);
    } else {
        try runProc(a, out, lib, diags, toks, g, reg_session, glm_session);
    }
}

/// A primary or secondary DATA target. Validate all encryption requests
/// before executing any user statements.
const DataOut = struct {
    name: []const u8,
    opt_toks: []const Token,
    intent: sas.io.EncryptionIntent = .{},

    fn prepare(self: *DataOut, diags: *sas.diag.Diagnostics, librefs: []const Libref, has_io: bool) !void {
        if (self.opt_toks.len == 0) return;
        self.intent = (try sas.io.parseEncryptionOptions(self.opt_toks, diags, self.name)).intent;
        if (self.intent.blocked or self.intent.algorithm == .none) return;
        // WORK lives only in memory. There is no SAS7BDAT writer there to
        // honour an encryption request, even for an explicit WORK.name.
        const two = splitTwoLevel(librefs, self.name);
        if (!has_io or two == null or eqi(two.?.lr.name, "work") or sas.io.endsWithIgnoreCase(two.?.lr.dir, ".xpt") or sas.io.endsWithIgnoreCase(two.?.lr.dir, ".sas7bdat")) {
            sas.diag.markGap();
            try diags.report(.err, self.opt_toks[0].line, "ENCRYPT= requires a directory libref. Cannot encrypt {s}.", .{self.name});
        }
    }
};

/// Register one DATA-step output — UNLESS the step was stopped by an error and a
/// member of that name already exists. Language Reference: Concepts printed p.175 (Example Code 8.6; pdf
/// index 192, offset +17, the page's own footer re-verified here):
///
///   WARNING: Data set WORK.TEST was not replaced because this step was stopped.
///
/// A NEW name is still created: that same example's following `proc print
/// data=test` reports "NOTE: No variables in data set WORK.TEST" and NOT "does
/// not exist", so the stopped step left a member behind (BUG-emptycols parity —
/// exec's gates already `seedSchema` the compile-time columns). The two halves
/// are why "skip lib.put on a bad step" is too blunt.
///
/// GAP-errgatereplaces: this ONE place covers all 18 AUDIT-errhaltclass sites
/// that stop a step WITHOUT erroring — exec.zig's two compile-time gates (:720,
/// :770) and every `report`-and-continue that hands back a spent `.once` driver.
/// They all return normally, so `lib.put` used to fire for every one of them and
/// a live permanent member was replaced by the stopped step's empty output. The
/// gates deliberately keep RETURNING rather than erroring: an error out of
/// `ex.run` propagates past `interpret`'s `writeLibOutputs` call, which would
/// throw away every EARLIER step's disk output too.
/// Returns true when the member was registered (false: withheld, the survivor stays).
fn commitOut(a: std.mem.Allocator, lib: *sas.exec.Library, diags: *sas.diag.Diagnostics, name: []const u8, ds: *sas.dataset.Dataset, stopped: bool) sas.diag.Error!bool {
    if (stopped and memberExists(lib, name)) {
        const qual = if (std.mem.indexOfScalar(u8, name, '.') != null)
            name
        else
            try std.fmt.allocPrint(a, "work.{s}", .{name});
        try diags.warn(0, "Data set {s} was not replaced because this step was stopped", .{try std.ascii.allocUpperString(a, qual)});
        return false;
    }
    try lib.put(name, ds);
    return true;
}

/// Is there already a data set of this name — in the Library, or on disk under a
/// bound libref? The disk half is not optional: `loadLibInputs` deliberately does
/// NOT preload a `data <libref.x>` OUTPUT target, so a member written by an
/// EARLIER RUN is invisible to `lib.find` — and that is exactly the case where
/// replacing it destroys real data. Reuses BUG-existdisk's probe rather than a
/// second one.
fn memberExists(lib: *sas.exec.Library, name: []const u8) bool {
    return lib.find(name) != null or sas.functions.memberOnDisk(name);
}

/// Parse a DATA-step body and execute it into a fresh dataset, capturing its
/// `put` log into `out`. A non-`_null_` result is registered for later `set`.
/// Every `extras` output is created up front and handed to the executor, which
/// fans bare/implicit `output` writes out to them; all of them (and the primary)
/// are REGISTERED at the end through `commitOut`, so the "was not replaced" rule
/// governs every output of the step, not just the first.
fn runData(a: std.mem.Allocator, out: *std.ArrayList(u8), lib: *sas.exec.Library, diags: *sas.diag.Diagnostics, body_in: []const Token, primary: *const DataOut, io: ?Io, extras: []const DataOut, g: ?*const Globals) sas.diag.Error!void {
    const name = primary.name;
    // GAP-liststmt: a statement-initial `list;` (echo the current input record
    // to the log) fell through to the assignment parse → the MISLEADING
    // "expected '=' in assignment". Fail LOUD with the real story instead.
    // ponytail: statement-initial only — `if x then list;` still hits the old
    // parse error until LIST is actually implemented (parser.zig owns that).
    for (body_in, 0..) |t, i| {
        const boundary = i == 0 or body_in[i - 1].tag == .semicolon;
        if (boundary and t.tag == .name and eqi(t.text, "list") and
            i + 1 < body_in.len and body_in[i + 1].tag == .semicolon) {
            // GAP-gapsexitingone §5d: LIST is a documented DATA-step statement;
            // the guard is the keyword itself → gap, rc 2.
            sas.diag.markGap();
            return diags.fail(error.ParseError, t.line, "The LIST statement is not supported (it echoes the current input record to the log)", .{});
        }
    }
    // Step-scoped scratch arena (GH#123): AST, PDV, Evaluator state, Executor
    // internals (hash objects, line buffers, etc.) are freed as soon as this
    // DATA step finishes. Persisted outputs (ds, xds, print_out, diags, macro
    // vars, CALL EXECUTE fragments) stay in the session arena `a`.
    var step_arena_state = std.heap.ArenaAllocator.init(backingAllocator());
    defer step_arena_state.deinit();
    defer sas.io.resetStepCaches();
    const sa = step_arena_state.allocator();

    const body = try resolveFilerefs(sa, body_in); // GAP-filenameref
    var p = sas.parser.Parser.init(sa, try withEof(sa, body), diags);
    const program = try p.parseProgram();

    var pdv = sas.pdv.Pdv.init(sa);
    var ev: sas.eval.Evaluator = .{ .arena = sa, .pdv = &pdv, .diags = diags, .call_fn = &sas.functions.dispatch };
    var ex = sas.exec.Executor.init(sa, &pdv, diags, &ev, lib);
    ex.io = io;
    if (g) |gl| { // GAP-printlayout: FILE PRINT pages open with the titles
        var tb: std.ArrayList(u8) = .empty;
        try gl.emitTitles(sa, &tb);
        ex.print_titles = tb.items;
    }
    // The `length` statement fixes SAS variable order; parse it from the tokens
    // (its AST node is inert) so the executor can pre-seed the PDV in that order.
    ex.declared = try lengthVars(sa, body, diags);

    const ds = try lib.createDataset(name);
    var ds_committed = false;
    defer if (!ds_committed) ds.deinit();
    // Build the extra outputs up front so `output m2;` writes into the SAME
    // dataset object the registration below (and runStep's option-application)
    // will see. They are REGISTERED after the step, with the primary, so a
    // stopped step cannot replace a live `data x lib.keeper;` member either
    // (GAP-errgatereplaces — patching only the primary leaves the sibling
    // output destroying data).
    const xds = try sa.alloc(*sas.dataset.Dataset, extras.len);
    const xds_committed = try sa.alloc(bool, extras.len);
    @memset(xds_committed, false);
    var xds_init: usize = 0;
    defer for (xds[0..xds_init], xds_committed[0..xds_init]) |xd, committed| if (!committed) xd.deinit();
    for (extras, 0..) |x, i| {
        xds[i] = try lib.createDataset(x.name);
        xds_init = i + 1;
    }
    ex.extra_outs = xds;
    diags.beginPut(&ex.log);
    errdefer {
        diags.endPut() catch {};
        out.appendSlice(a, ex.print_out.items) catch {};
    }
    try ex.run(program, ds);
    try diags.endPut();

    try out.appendSlice(a, ex.print_out.items);
    // This step's own errors: main skips a step once any prior one errored.
    // MODIFY is EXEMPT — it edits the master IN PLACE, so there is no "replace"
    // for Language Reference: Concepts' warning to be about, and its re-emitted master is the edit.
    // Withholding it would DISCARD the successfully-applied transactions, the
    // silent row loss BUG-modifybynomatch (§4 of audit-errhaltclass) exists to
    // prevent — that site reports `.err` and continues on purpose.
    const stopped = diags.hasStepErrors() and ex.modify_names == null;
    // CONTENTS CRDATE: MODIFY rewrites the master in place, so it keeps the
    // creation date and only MODATE moves.
    if (ex.modify_names) |m| if (m.len > 0) if (lib.find(m[0])) |master| {
        if (std.ascii.eqlIgnoreCase(m[0], name)) ds.crdate = master.crdate;
        for (extras, xds) |x, xd| if (std.ascii.eqlIgnoreCase(m[0], x.name)) {
            xd.crdate = master.crdate;
        };
    };
    // BUG-dropoptfalsewarn: hand the step's FULL PDV name set to the
    // output-option "never been referenced" check — the same set the
    // STATEMENT path validates against (exec.assertReferenced). Without it
    // `data b(drop=e); set a end=e;` false-warned: the finalized output
    // schema no longer carries the executor-dropped end= temp.
    var refs: std.ArrayList([]const u8) = .empty;
    for (pdv.vars.items) |v| try refs.append(sa, v.name);
    // Apply all DATA options to the staged results before publishing any of
    // them. An error on a secondary output must not replace the primary.
    const mark = diags.count();
    try applyDataOutput(a, &ex, primary, ds, refs.items, stopped);
    for (extras, xds) |*x, xd| try applyDataOutput(a, &ex, x, xd, refs.items, stopped);
    if (diags.errSince(mark)) return;

    for (extras, xds, 0..) |*x, xd, i| {
        if (try commitOut(a, lib, diags, x.name, xd, stopped)) {
            xds_committed[i] = true;
            try recordEncryptedOutput(lib, x.name, &x.intent);
        }
    }
    if (!eqi(name, "_null_") and try commitOut(a, lib, diags, name, ds, stopped)) {
        ds_committed = true;
        try recordEncryptedOutput(lib, name, &primary.intent);
    }
}

fn applyDataOutput(a: std.mem.Allocator, ex: *sas.exec.Executor, output: *const DataOut, ds: *sas.dataset.Dataset, refs: []const []const u8, stopped: bool) sas.diag.Error!void {
    if (output.opt_toks.len == 0 or eqi(output.name, "_null_")) return;
    // A stopped step still applies KEEP/DROP/RENAME to a new output, never
    // to the existing member that commitOut will preserve (GATEFIX-1).
    if (stopped and memberExists(ex.lib, output.name)) return;
    const opts = if (ex.modifyFrozenMaster(ds) != null) try stripMasterOptions(a, output.opt_toks) else output.opt_toks;
    const apply_toks = try sas.io.stripEncryptionOptions(a, opts);
    try sas.io.applyDatasetOptionsRefs(a, ds, apply_toks, ex.diags, false, refs);
}

/// `opt_toks` with every clause that would EDIT THE STORED MASTER removed —
/// KEEP=, DROP=, RENAME= (the descriptor: BUG-modifydsoptdescriptor) and WHERE=
/// (the rows: BUG-modifydsoptwhere). Everything else is copied verbatim. Used
/// ONLY for a MODIFY master.
///
/// WHY WHERE= BELONGS HERE, measured and then cited. `data d(where=(x>15));
/// modify d;` PERMANENTLY DELETED every non-matching observation from the
/// stored data set — verified through four independent read paths and then in a
/// SEPARATE PROCESS re-reading the .sas7bdat, so it was the physical file and
/// not a session copy. The reference gives MODIFY no output to filter: printed
/// p.240 (`=== pdf 251 ===`, offset +11) — "Replaces, deletes, and appends
/// observations in an existing SAS data set IN PLACE but does not create an
/// additional copy" — and all four Syntax Forms hang `<(data-set-options)>` off
/// the MODIFY statement, while the DATA statement gets only the bare
/// Restriction "This data set must also appear in the DATA statement". The
/// Notes make the placement explicit for the one option whose misplacement they
/// bother to call out: specify it "in the MODIFY statement, AND NOT IN THE DATA
/// STATEMENT". So a DATA-statement WHERE= on the master has nothing to subset,
/// and deleting rows for it is destruction the program never asked for.
///
/// SILENT, not an ERROR, for internal consistency rather than by taste: the
/// three descriptor options on this exact spelling are already silently
/// ineffective (p.253's "it is not necessary to put NWSTOCK in a DROP
/// statement"), and WHERE= is the same shape — an option on the DATA statement
/// of a MODIFY step that would edit the stored master. Whether real SAS warns
/// here is NOT in the volumes; what is settled is that it must not destroy.
///
/// The call is still MADE with the stripped list rather than skipped, so
/// `data d(bogusopt=1); modify d;` keeps failing loud on the unknown option
/// (D-002) — skipping outright would have traded one silent bug for another.
///
/// The clause boundaries mirror `io.zig`'s own option walk exactly — a name
/// list runs until the next `name =` key (with `a1-a3` ranges consumed whole),
/// and RENAME=/WHERE= carry a balanced paren group, skipped as a GROUP for the
/// reason io.zig gives at its own where-arm: a `name =` INSIDE the predicate
/// (`where=(drop=1)`) must never be mistaken for an option key.
fn stripMasterOptions(a: std.mem.Allocator, opt_toks: []const Token) ![]const Token {
    var kept: std.ArrayList(Token) = .empty;
    var i: usize = 0;
    while (i < opt_toks.len) {
        if (!(opt_toks[i].tag == .name and i + 1 < opt_toks.len and opt_toks[i + 1].tag == .eq)) {
            try kept.append(a, opt_toks[i]);
            i += 1;
            continue;
        }
        const key = opt_toks[i].text;
        if (eqi(key, "keep") or eqi(key, "drop")) {
            i += 2; // past `key =`, then the name list (io.collectNames' rule)
            while (i < opt_toks.len and opt_toks[i].tag == .name) {
                if (i + 1 < opt_toks.len and opt_toks[i + 1].tag == .eq) break; // next option key
                i += if (i + 2 < opt_toks.len and opt_toks[i + 1].tag == .minus and opt_toks[i + 2].tag == .name) 3 else 1;
            }
        } else if (eqi(key, "rename")) {
            i += 2;
            if (i < opt_toks.len and opt_toks[i].tag == .lparen) _ = skipParens(opt_toks, &i);
        } else if (eqi(key, "where")) {
            i += 2; // skip `where =` and the whole balanced group
            if (i < opt_toks.len and opt_toks[i].tag == .lparen) _ = skipParens(opt_toks, &i);
        } else {
            try kept.append(a, opt_toks[i]); // any other key: its value copies on later turns
            i += 1;
        }
    }
    return kept.items;
}

/// Collect the variables of every `length` (and `attrib … length=`) statement in
/// the body, in declaration order, tagging each char (`$`) vs numeric — so the
/// executor can build the PDV (and thus the output columns) in SAS variable order,
/// carrying the declared char width. Groups share one type:
/// `length a b c $ 10  x 8;` → a,b,c char; x numeric.
fn lengthVars(a: std.mem.Allocator, body: []const Token, diags: *sas.diag.Diagnostics) ![]sas.exec.DeclVar {
    var list: std.ArrayList(sas.exec.DeclVar) = .empty;
    // GH#73: variables whose length is already established by a PRIOR statement
    // (an assignment `x = …`) — a later char LENGTH on such a var is IGNORED by
    // SAS (first length wins) and warns; drop it from the pre-seed list so the
    // first assignment's length stands instead of the late one truncating.
    var seen: std.ArrayList([]const u8) = .empty;
    // GH#70: true once a SET/MERGE/UPDATE/MODIFY has brought input columns in —
    // a char LENGTH declared AFTER that meets an already-numeric source var and is
    // the fatal conflict; a LENGTH declared BEFORE is schema-pinning (lenient).
    var saw_input = false;
    // BUG-varorder: true once a var-declaring statement (RETAIN/FORMAT/INFORMAT/
    // INPUT/assignment/sum) has passed — SAS establishes a variable at the first
    // statement that mentions it, so a LENGTH/ATTRIB after one seeds its vars
    // AFTER those statements' vars (`.late`), not unconditionally first.
    // ponytail: DO-index/ARRAY-member vs LENGTH order left unhandled (rare).
    var saw_declaring = false;
    var i: usize = 0;
    while (i < body.len) {
        const boundary = i == 0 or body[i - 1].tag == .semicolon;
        // record an assignment target as an established (already-referenced) var
        if (boundary and body[i].tag == .name and i + 1 < body.len and body[i + 1].tag == .eq) {
            try seen.append(a, body[i].text);
            saw_declaring = true; // BUG-varorder: an assignment establishes its target
        }
        // a sum statement `v + expr;` establishes v at its position too
        if (boundary and body[i].tag == .name and i + 1 < body.len and body[i + 1].tag == .plus)
            saw_declaring = true;
        // RETAIN/FORMAT/INFORMAT/INPUT establish the vars they name (a special
        // name LIST like _numeric_ names no new variable — it expands later).
        if (boundary and body[i].tag == .name and (eqi(body[i].text, "retain") or
            eqi(body[i].text, "format") or eqi(body[i].text, "informat") or eqi(body[i].text, "input")))
        {
            const is_input = eqi(body[i].text, "input");
            var j = i + 1;
            while (j < body.len and body[j].tag != .semicolon) : (j += 1)
                if (body[j].tag == .name and !isSpecialListName(body[j].text)) {
                    saw_declaring = true;
                    // BUG-lengthaftersetinput: an INPUT variable is ESTABLISHED at
                    // its informat width, so a later char LENGTH/ATTRIB naming it
                    // is ignored + warns (Language Reference: Concepts p.49 note 1) — the GH#73 guard
                    // below consults this same list. ponytail: informat names
                    // (`date9.` in `input d date9.;`) land here too; they only
                    // false-fire if a later char LENGTH re-declares that exact
                    // name — and then the p.49 warning is still the right call.
                    if (is_input) try seen.append(a, body[j].text);
                };
        }
        if (boundary and body[i].tag == .name and (eqi(body[i].text, "set") or
            eqi(body[i].text, "merge") or eqi(body[i].text, "update") or eqi(body[i].text, "modify")))
            saw_input = true;
        // `Length = expr;` is an assignment to a variable NAMED Length (the
        // parser's statement-position `IDENT =` rule), not a LENGTH statement:
        // scanning it as one never consumed the `=` and spun forever.
        const kw_is_target = i + 1 < body.len and body[i + 1].tag == .eq;
        if (boundary and !kw_is_target and body[i].tag == .name and eqi(body[i].text, "length")) {
            i += 1; // past `length`
            const stmt_start = list.items.len; // BUG-varorder: this statement's vars
            const late = saw_declaring;
            while (i < body.len and body[i].tag != .semicolon) {
                const group_at = i;
                const group_start = list.items.len;
                while (i < body.len and body[i].tag == .name) {
                    const first = body[i].text;
                    i += 1;
                    // numbered range `x1-x3` (GH#32): expand, else this loop spins
                    // forever on the unconsumed `-`. Shared expander (zero-pad safe).
                    if (i + 1 < body.len and body[i].tag == .minus and body[i + 1].tag == .name) {
                        var names: std.ArrayList([]const u8) = .empty;
                        try sas.parser.expandRange(a, &names, first, body[i + 1].text);
                        i += 2;
                        for (names.items) |nm| try list.append(a, .{ .name = nm, .type = .num });
                    // BUG-speciallistphantom (GH#79): `_ALL_`/`_NUMERIC_`/
                    // `_CHARACTER_` are variable name LISTS (Statements Ref
                    // printed p.24), never a variable of their own — seeding
                    // one minted a phantom column named after the keyword.
                    // Nothing is lost: the vars the list names are established
                    // (a length on them is first-length-wins, GH#73) or not
                    // yet born, so there is nothing to seed either way.
                    } else if (!isSpecialListName(first)) try list.append(a, .{ .name = first, .type = .num });
                }
                const is_char = i < body.len and body[i].tag == .dollar;
                if (is_char) i += 1;
                var declared_len: usize = 0;
                if (i < body.len and body[i].tag == .number) {
                    declared_len = std.fmt.parseInt(usize, std.mem.trimEnd(u8, body[i].text, "."), 10) catch 0; // `length v $ 20;` → 20
                    i += 1;
                }
                if (is_char) {
                    for (list.items[group_start..]) |*dv| {
                        dv.type = .char;
                        dv.len = declared_len; // BUG-contentsmeta: carry the declared width to the column
                        dv.after_input = saw_input; // GH#70: char LENGTH after a SET = fatal conflict
                    }
                    // GH#73: a char LENGTH after the var's length was already set
                    // by a prior statement is IGNORED (keep first length) + warns.
                    var k = group_start;
                    while (k < list.items.len) {
                        if (seenHas(seen.items, list.items[k].name)) {
                            try diags.warn(0, "Length of character variable {s} has already been set. Use the LENGTH statement as the very first statement in the DATA STEP.", .{list.items[k].name});
                            _ = list.orderedRemove(k);
                        } else k += 1;
                    }
                    // BUG-lengthaftersetinput: a char LENGTH after a SET/MERGE —
                    // split into an early type sentinel + a late length copy.
                    try splitAfterSet(a, &list, group_start, saw_input);
                } else {
                    for (list.items[group_start..]) |*dv| dv.len = declared_len; // numeric byte-length → truncate-on-store (GH#46)
                }
                // A token no LENGTH group can start with: leave it to the
                // parser, which reports it; never spin on it here.
                if (i == group_at) break;
            }
            for (list.items[stmt_start..]) |*dv| {
                dv.late = late; // BUG-varorder
                dv.after_set = saw_input; // STAT-PDVORDER-001
            }
            continue;
        }
        // `attrib v1 v2 label='…' length=[$]n format=f …;` — the length= option must
        // seed the PDV var's type/length exactly like a LENGTH statement, so a char
        // var declared only via ATTRIB (ISS-attriblength: e.g. an `if 0;` shell
        // dataset) is Char n, not Char 1, and its assignments don't truncate to 1.
        if (boundary and !kw_is_target and body[i].tag == .name and eqi(body[i].text, "attrib")) {
            i += 1; // past `attrib`
            const stmt_start = list.items.len; // BUG-varorder
            const late = saw_declaring;
            while (i < body.len and body[i].tag != .semicolon) {
                // A variable-name group: names whose next token is NOT `=` (an
                // option name is always followed by `=`).
                const group_start = list.items.len;
                var group_named: usize = 0;
                while (i < body.len and body[i].tag == .name and
                    !(i + 1 < body.len and body[i + 1].tag == .eq)) : (i += 1)
                {
                    group_named += 1;
                    // BUG-speciallistphantom (GH#79): `_ALL_`/`_NUMERIC_`/
                    // `_CHARACTER_` are variable name LISTS — ATTRIB's own p.34
                    // "any form that SAS allows" delegates to the p.24 enumeration
                    // — never a variable of their own. Seeding one minted a phantom
                    // column named after the keyword; the group's FORMAT=/INFORMAT=/
                    // LABEL= still reaches the listed vars via exec's expansion.
                    if (!isSpecialListName(body[i].text)) try list.append(a, .{ .name = body[i].text, .type = .num });
                }
                if (group_named == 0) break; // no group name → stop (malformed)
                // The group's options (name `=` value …), applying length=.
                // ISS-attriblabeltype: only a var-creating option (LENGTH=/FORMAT=/
                // INFORMAT=, Language Reference: Concepts p.51) may seed type. A label-only group cannot even
                // create the var — dropping it lets a later `retain X ''` establish
                // CHARACTER (Language Reference: Concepts p.509-510) instead of this default-numeric seed
                // pre-empting it and corrupting the char assignment to missing.
                var creates = false;
                var group_has_len = false; // an explicit length= settles type/width (wins)
                while (i + 1 < body.len and body[i].tag == .name and body[i + 1].tag == .eq) {
                    const opt = body[i].text;
                    i += 2; // past the option name and `=`
                    if (eqi(opt, "length")) {
                        creates = true;
                        group_has_len = true;
                        const is_char = i < body.len and body[i].tag == .dollar;
                        if (is_char) i += 1;
                        var declared_len: usize = 0;
                        if (i < body.len and body[i].tag == .number) {
                            declared_len = std.fmt.parseInt(usize, std.mem.trimEnd(u8, body[i].text, "."), 10) catch 0;
                            i += 1;
                        }
                        while (i < body.len and body[i].tag == .dot) i += 1; // `$200.` trailing dot(s)
                        if (is_char) {
                            for (list.items[group_start..]) |*dv| {
                                dv.type = .char;
                                dv.len = declared_len;
                            }
                        } else {
                            for (list.items[group_start..]) |*dv| dv.len = declared_len; // numeric byte-length → truncate-on-store (GH#46)
                        }
                    } else if (eqi(opt, "label")) {
                        if (i < body.len and body[i].tag == .string) i += 1; // consume the label text
                    } else {
                        creates = true; // format=/informat= create the var
                        // BUG-attribfmttype: a `$` (character) spec with NO explicit
                        // length= types the group CHAR at the spec WIDTH (Language Reference: Concepts p.50
                        // Ex 4.1: `attrib Flavor format=$10.` → Char 10) — else the
                        // default-numeric seed here pre-empts declareStmt's char
                        // guess and a char assignment rots to missing.
                        if (!group_has_len) {
                            if (attribSpecCharWidth(body, i)) |w| {
                                for (list.items[group_start..]) |*dv| {
                                    dv.type = .char;
                                    dv.len = w;
                                }
                            }
                        }
                        i = skipFormatValue(body, i); // format=/informat= spec
                    }
                }
                if (!creates) {
                    list.shrinkRetainingCapacity(group_start); // label-only → don't seed type
                } else if (group_has_len) {
                    // BUG-lengthaftersetinput: the same p.49 note-1 guard the
                    // LENGTH branch runs — a char var already established by a
                    // prior assignment/INPUT keeps its first length; the ATTRIB
                    // length= is IGNORED + warns. (Only an explicit length= is a
                    // length re-specification — a format=$w. ATTACHES to an
                    // existing var silently, BUG-attribfmttype's pinned design.)
                    var k = group_start;
                    while (k < list.items.len) {
                        const dv = list.items[k];
                        if (dv.type == .char and dv.len > 0 and seenHas(seen.items, dv.name)) {
                            try diags.warn(0, "Length of character variable {s} has already been set. Use the LENGTH statement as the very first statement in the DATA STEP.", .{dv.name});
                            _ = list.orderedRemove(k);
                        } else k += 1;
                    }
                    try splitAfterSet(a, &list, group_start, saw_input);
                }
            }
            for (list.items[stmt_start..]) |*dv| {
                dv.late = late; // BUG-varorder
                dv.after_set = saw_input; // STAT-PDVORDER-001
            }
            continue;
        }
        i += 1;
    }
    // A SET/MERGE step keeps the old pre-pass order for every declared var:
    // seedColumnsOf's GH#69/#70 type-conflict checks (and the lenient schema-pin)
    // need the LENGTH declaration in the PDV before the input columns are seeded.
    // BUG-lengthaftersetinput: EXCEPT the late copies splitAfterSet appended for
    // a char length declared AFTER the SET (char, after_input, len>0) — those
    // seed AFTER the source columns so exec's first-wins length guard sees the
    // carried source length, keeps it, and warns (Language Reference: Concepts p.49 note 1) instead of
    // truncating. The zero-len sentinels stay early (type check + PDV order).
    if (saw_input) for (list.items) |*dv| {
        dv.late = dv.type == .char and dv.len > 0 and dv.after_input;
    };
    // STAT-PDVORDER-001: exec's declare walk seeds a decl at its LENGTH
    // statement's position (exec.planWalkDecls narrows a decl before the first
    // SET to the pre-input prefix).
    for (list.items) |*dv| dv.walk_pos = true;
    return list.items;
}

/// BUG-lengthaftersetinput (QA tick356 F3, Language Reference: Concepts p.49 note 1): a CHAR length
/// declared AFTER a SET/MERGE/UPDATE/MODIFY must not truncate the length the
/// source already established — but this scan cannot know whether the source
/// carries the var, so each surviving decl in `start..` splits in two:
///   - the decl itself becomes a zero-len TYPE sentinel, still seeded EARLY —
///     the GH#70 fatal type check's declaredOf hit, the lenient schema-pin and
///     the pre-pass PDV position (output column order) are all unchanged, and a
///     var the source does NOT carry is still defined here;
///   - a late copy carrying the declared length, seeded AFTER the source
///     columns, where seedDeclVar's first-wins guard sees the carried length:
///     keeps it, warns, ignores the new one. For a NEW var the guard's len>0
///     test fails and the copy applies the declared length exactly as before.
/// The final `saw_input` pass in lengthVars routes the len>0 copies late.
fn splitAfterSet(a: std.mem.Allocator, list: *std.ArrayList(sas.exec.DeclVar), start: usize, saw_input: bool) !void {
    if (!saw_input) return;
    const end = list.items.len;
    var k = start;
    while (k < end) : (k += 1) {
        const dv = list.items[k];
        if (dv.type != .char or dv.len == 0) continue;
        try list.append(a, .{ .name = dv.name, .type = .char, .len = dv.len, .after_input = true });
        list.items[k].len = 0; // sentinel: type + PDV position only
    }
}

/// Width of a CHARACTER format/informat spec at `start` (`$` + name?/width) —
/// BUG-attribfmttype — or null when the spec is numeric (no leading `$`). Width
/// comes from the width number (`$10.` → 10) or the name's trailing digits
/// (`$char12.` → 12); no digits → 0 (no declared width, seedDeclVar keeps the
/// default). Mirrors skipFormatValue's token shape.
fn attribSpecCharWidth(body: []const Token, start: usize) ?usize {
    var i = start;
    if (i >= body.len or body[i].tag != .dollar) return null;
    i += 1;
    var width: usize = 0;
    if (i < body.len and body[i].tag == .name) {
        var d = body[i].text.len;
        while (d > 0 and std.ascii.isDigit(body[i].text[d - 1])) d -= 1;
        width = std.fmt.parseInt(usize, body[i].text[d..], 10) catch 0;
        i += 1;
    }
    if (i < body.len and body[i].tag == .number) {
        var d: usize = 0;
        while (d < body[i].text.len and std.ascii.isDigit(body[i].text[d])) d += 1;
        width = std.fmt.parseInt(usize, body[i].text[0..d], 10) catch 0;
    }
    return width;
}

/// `_numeric_`/`_character_`/`_all_` in a RETAIN/FORMAT list name no NEW variable
/// (they expand against the PDV later) — BUG-varorder's declaring-stmt scan.
fn isSpecialListName(name: []const u8) bool {
    return eqi(name, "_numeric_") or eqi(name, "_character_") or eqi(name, "_all_");
}

/// Case-insensitive membership test for GH#73's already-referenced-var list.
fn seenHas(names: []const []const u8, name: []const u8) bool {
    for (names) |n| if (eqi(n, name)) return true;
    return false;
}

/// Skip a FORMAT/INFORMAT value in an ATTRIB token scan: `[$]name[w][.[d]]` or
/// `[$]w.[d]`. Mirrors parser.tryFormatSpec so the scan stays aligned with the
/// next option or the next variable group. Always advances past the value.
fn skipFormatValue(body: []const Token, start: usize) usize {
    var i = start;
    if (i < body.len and body[i].tag == .dollar) i += 1;
    if (i < body.len and body[i].tag == .name) i += 1; // named format (best12, date9, …)
    if (i < body.len and body[i].tag == .number) i += 1; // width
    while (i < body.len and body[i].tag == .dot) i += 1;
    if (i < body.len and body[i].tag == .number) i += 1; // decimals
    if (i == start and i < body.len) i += 1; // safety: never stall on an odd value token
    return i;
}

/// The dataset a `proc sort` mutates IN PLACE: its `data=` name when there is no
/// distinct `out=` (out absent, or out= naming the same dataset). null when OUT=
/// names a different dataset (a copy, guarded by Library.put) or DATA= is omitted
/// (last-created dataset; ponytail: never a readonly disk input, not worth tracking).
fn sortInPlaceTarget(toks: []const Token) ?[]const u8 {
    var data_name: ?[]const u8 = null;
    var out_name: ?[]const u8 = null;
    var i: usize = 2; // past `proc sort`
    while (i < toks.len and toks[i].tag != .semicolon) : (i += 1) {
        if (i + 2 < toks.len and toks[i].tag == .name and toks[i + 1].tag == .eq and toks[i + 2].tag == .name) {
            if (eqi(toks[i].text, "data")) data_name = toks[i + 2].text else if (eqi(toks[i].text, "out")) out_name = toks[i + 2].text;
        }
    }
    const d = data_name orelse return null;
    if (out_name) |o| if (!eqi(o, d)) return null;
    return d;
}

/// Dispatch a `proc <name> …; … run;` step by name. Each proc hand-parses its
/// own tokens (parser.zig is A2's) — SORT lives in proc.zig; PRINT is below.
fn runProc(session_a: std.mem.Allocator, listing_out: *std.ArrayList(u8), lib: *sas.exec.Library, diags: *sas.diag.Diagnostics, raw_toks: []const Token, g: *Globals, reg_session: *?sas.reg.Session, glm_session: *?sas.glm.Session) sas.diag.Error!void {
    if (raw_toks.len < 2 or raw_toks[1].tag != .name) {
        failLoud("PROC name missing or unrecognized", .{});
        return;
    }
    const proc = raw_toks[1].text;
    // Step-scoped scratch arena for non-session PROCs (GH#123): working hash
    // tables, filtered copies, and intermediate buffers are freed immediately
    // when the PROC finishes. Session-retaining PROCs keep `a`.
    const retains_session = eqi(proc, "format") or eqi(proc, "reg") or eqi(proc, "glm") or
        eqi(proc, "anova") or eqi(proc, "plan") or eqi(proc, "catmod");
    // REG and GLM keep a dataset pointer in their session spec across
    // continuation statements. The other retained-session PROCs keep only
    // tokens/state, so they do not need old datasets held to run end.
    if (eqi(proc, "reg") or eqi(proc, "glm")) lib.holdRetiredDatasets();
    var proc_arena_state: ?std.heap.ArenaAllocator = if (retains_session)
        null
    else
        std.heap.ArenaAllocator.init(backingAllocator());
    defer if (proc_arena_state) |*ps| ps.deinit();
    const pa = if (proc_arena_state) |*ps| ps.allocator() else session_a;
    const a = pa;

    // BUG-meansvarrange: numbered range lists (`var v1-v3`) expand to their
    // members once, here, for every Base procedure's list statements.
    defer ods_listing.endProc();
    const toks = try sas.parser.expandProcNumberedRanges(pa, diags, proc, raw_toks);
    // STAT-NAMERANGE-001: `data=d(keep=a--b)` (every procedure) and the Base
    // procedures' VAR/BY/CLASS... lists (`proc print; var a--b;`) used to take
    // only the endpoints silently — loud gap until resolved. The STAT
    // procedures resolve their lists in stat/variable_lists.zig.
    const base_lists = for ([_][]const u8{ "print", "means", "summary", "sort", "transpose", "tabulate", "report", "compare", "rank", "standard", "export", "append", "datasets", "contents", "delete" }) |b| {
        if (eqi(proc, b)) break true;
    } else false;
    const resolved: []const []const u8 = if (eqi(proc, "print")) &.{ "var", "id" } else if (eqi(proc, "means") or eqi(proc, "summary")) &.{ "var", "class", "id" } else if (eqi(proc, "rank")) &.{"var"} else &.{};
    try sas.parser.nameRangeGuard(toks, diags, !base_lists, resolved);
    var discard: std.ArrayList(u8) = .empty;
    // STAT-CALIS-003: CALIS tests its tables itself (calis_groups.zig) and
    // fails loud on any selection it cannot honour.
    const routed = eqi(proc, "univariate") or eqi(proc, "corr") or eqi(proc, "ttest") or eqi(proc, "npar1way") or eqi(proc, "mixed") or eqi(proc, "contents") or eqi(proc, "genmod") or eqi(proc, "calis") or eqi(proc, "freq");
    // STAT-CONTENTS-001: DATASETS' CONTENTS statement produces the same ODS
    // tables but does not route them — a filtered listing would drop it silently.
    if (eqi(proc, "datasets") and ods_listing.open and ods_listing.filtered() and ods_listing.overall != .none and ods_listing.destination != .none and procHasStmt(toks, "contents"))
        return @as(sas.diag.Error!void, sas.proc.failGap(diags, 0, "ODS SELECT/EXCLUDE routing of the PROC DATASETS CONTENTS statement is not implemented", .{}));
    if (ods_listing.trace != null and !routed and !eqi(proc, "lifetest") and ods_listing.accepts(proc))
        return @as(sas.diag.Error!void, sas.proc.failGap(diags, 0, "ODS TRACE: object metadata is not implemented for PROC {s}", .{proc}));
    // STAT-ODSSEL-001: a procedure that does not route its listing objects
    // cannot honour an ODS SELECT/EXCLUDE list of object names: its listing
    // is held back and, when it printed anything, the step fails loudly
    // instead of listing nothing (SELECT) or everything (EXCLUDE). The Base
    // reporting procedures below produce only Print, Summary, Report, Table
    // and SQL_Results, none of them a selectable name, so dropping (SELECT)
    // or keeping (EXCLUDE) their whole listing is what SAS 9.4 does (verified,
    // STAT-ODSSEL-001 runs: PRINT, MEANS, REPORT, TABULATE, SQL).
    const whole_listing = for ([_][]const u8{ "print", "means", "summary", "report", "tabulate", "sql" }) |b| {
        if (eqi(proc, b)) break true;
    } else false;
    // CANDISC, HPCANDISC, DISCRIM and ACECLUS test each table against the
    // list themselves; their EXCLUDE listings are SAS-verified fixtures, their
    // SELECT listings are not (they used to print nothing), so SELECT stays loud.
    const self_excluding = for ([_][]const u8{ "candisc", "hpcandisc", "discrim", "aceclus" }) |b| {
        if (eqi(proc, b)) break true;
    } else false;
    const selecting = ods_listing.overall == .select or ods_listing.destination == .select;
    const unrouted_named = !routed and !whole_listing and ods_listing.open and ods_listing.named() and !(self_excluding and !selecting) and
        // A list of graph names only leaves the tables as before: SELECT
        // drops them, EXCLUDE keeps them (graphs route in graphics_svg.zig).
        !ods_listing.onlyGraphs();
    const visible = if (routed) ods_listing.open else !unrouted_named and ods_listing.accepts(proc);
    var proc_out: std.ArrayList(u8) = .empty;
    var proc_out_seed: usize = 0;
    if (visible and proc_arena_state != null) {
        proc_out_seed = @min(listing_out.items.len, 2);
        if (proc_out_seed > 0) try proc_out.appendSlice(pa, listing_out.items[listing_out.items.len - proc_out_seed ..]);
    }
    const out = if (visible) (if (proc_arena_state != null) &proc_out else listing_out) else &discard;
    var proc_out_flushed = false;
    errdefer |e| if (e != error.OutOfMemory and !proc_out_flushed and visible and proc_arena_state != null and proc_out.items.len > proc_out_seed) {
        listing_out.appendSlice(session_a, proc_out.items[proc_out_seed..]) catch {};
    };
    const graph_sink = if (native_graphics_session) |graphics| graphics.sink() else null;
    const pcx: sas.proc.ProcCtx = .{ .resolve_fileref = &findFileref, .arena = pa, .lib = lib, .diags = diags, .capture = &ods_capture, .listing = &ods_listing, .listing_titles = if (eqi(proc, "freq") or eqi(proc, "contents")) g else null, .univariate_plot_sink = graph_sink, .graphics = if (graph_sink != null) native_graphics_session else null, .graph_title = g.titles[0], .page_titles = g };
    if (native_graphics_session) |graphics| graphics.begin();
    // TITLE/FOOTNOTE print with the report procs (a listing), not with SORT or
    // TRANSPOSE (which produce a dataset, no page). Titles atop, footnotes below.
    // SUMMARY inverts MEANS: it lists (and so prints titles) only when PRINT is
    // given (BUG-summarydefaultprint).
    // NOPRINT leaves no page: real SAS 9.4 writes nothing to the listing for
    // `title 'T'; proc univariate noprint; ...` or `proc means noprint; ...`,
    // with or without an OUTPUT data set or ODS graphs.
    const listing = eqi(proc, "print") or (eqi(proc, "means") and !procHasKw(toks, "noprint")) or
        eqi(proc, "report") or eqi(proc, "tabulate") or (eqi(proc, "compare") and !procHasKw(toks, "noprint")) or
        (eqi(proc, "univariate") and !procHasKw(toks, "noprint")) or eqi(proc, "contents") or (eqi(proc, "reg") and !procHasKw(toks, "noprint")) or (eqi(proc, "corr") and !procHasKw(toks, "noprint")) or
        (eqi(proc, "summary") and procHasKw(toks, "print"));
    // BUG-byvaltitle: a TITLE/FOOTNOTE carrying #BYVAL/#BYVAR is re-resolved
    // per BY group, so PROC PRINT then owns its title/footnote emission
    // (substituted per group in printTable); otherwise titles stamp once here.
    const print_bysubst = eqi(proc, "print") and g.hasBySubst();
    const titles_start = out.items.len;
    // MEANS/SUMMARY place their TITLE lines themselves, centred under
    // CENTER (GAP-meanslisting).
    const own_titles = eqi(proc, "means") or eqi(proc, "summary");
    if (listing and !print_bysubst and !own_titles) try g.emitTitles(pa, out);
    const titles_end = out.items.len;

    if (eqi(proc, "sort")) {
        // GH#15: PROC SORT with no OUT= (or OUT= the source) sorts the source
        // IN PLACE — it mutates the dataset directly, never through Library.put,
        // so guard the read-only libref here. OUT= to a distinct member routes
        // through put and is caught there.
        if (sortInPlaceTarget(toks)) |src| if (lib.readonlyOut(src)) return @as(sas.diag.Error!void, lib.failReadonly(src));
        try sas.proc.runSort(pcx, toks);
    } else if (eqi(proc, "print")) {
        try printProc(a, out, lib, diags, toks, if (print_bysubst) g else null, if (listing and !print_bysubst) g else null);
    } else if (eqi(proc, "means") or eqi(proc, "summary")) {
        try sas.proc.runMeans(pcx, out, toks);
    } else if (eqi(proc, "ttest")) {
        var body: std.ArrayList(u8) = .empty;
        try sas.ttest.runTtest(pcx, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "plm")) {
        var body: std.ArrayList(u8) = .empty;
        try sas.plm.run(pcx, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "npar1way")) {
        var body: std.ArrayList(u8) = .empty;
        try sas.npar1way.run(pcx, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "glimmix")) {
        try sas.glimmix.run(pcx, toks);
    } else if (eqi(proc, "phreg")) {
        var body: std.ArrayList(u8) = .empty;
        try sas.phreg.run(pcx, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "mixed")) {
        var body: std.ArrayList(u8) = .empty;
        try sas.mixed.run(pcx, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "stdize")) {
        var body: std.ArrayList(u8) = .empty;
        var stdize_context = pcx;
        stdize_context.listing_titles = g; // titles repeat before every BY group
        try sas.stdize.run(stdize_context, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "distance")) {
        var body: std.ArrayList(u8) = .empty;
        try sas.distance.run(pcx, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "corresp")) {
        var body: std.ArrayList(u8) = .empty;
        var corresp_context = pcx;
        corresp_context.listing_titles = g; // titles repeat before every BY group
        try sas.corresp.run(corresp_context, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "orthoreg")) {
        // Titles and BY lines are emitted per BY group by the procedure.
        var orthoreg_context = pcx;
        orthoreg_context.listing_titles = g;
        var body: std.ArrayList(u8) = .empty;
        try sas.orthoreg.run(orthoreg_context, &body, toks);
        try out.appendSlice(a, body.items);
    } else if (eqi(proc, "lattice")) {
        // Titles and BY lines are emitted per BY group by the procedure.
        var lattice_context = pcx;
        lattice_context.listing_titles = g;
        var body: std.ArrayList(u8) = .empty;
        try sas.lattice.run(lattice_context, &body, toks);
        try out.appendSlice(a, body.items);
    } else if (eqi(proc, "kde")) {
        var body: std.ArrayList(u8) = .empty;
        const result = sas.kde.run(pcx, &body, toks); // tables printed before a run-time error stay
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
        try result;
    } else if (eqi(proc, "inbreed")) {
        var body: std.ArrayList(u8) = .empty;
        try sas.inbreed.run(pcx, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "cancorr")) {
        var body: std.ArrayList(u8) = .empty;
        var cancorr_context = pcx;
        cancorr_context.listing_titles = g; // titles repeat before every page
        try sas.cancorr.run(cancorr_context, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "candisc")) {
        // Titles and BY lines are emitted per listing page by the procedure.
        var candisc_context = pcx;
        candisc_context.listing_titles = g;
        var body: std.ArrayList(u8) = .empty;
        try sas.candisc.run(candisc_context, &body, toks);
        try out.appendSlice(a, body.items);
    } else if (eqi(proc, "cluster")) {
        // Titles and BY lines are emitted per BY group by the procedure.
        var cluster_context = pcx;
        cluster_context.listing_titles = g;
        var body: std.ArrayList(u8) = .empty;
        try sas.cluster.run(cluster_context, &body, toks);
        try out.appendSlice(a, body.items);
    } else if (eqi(proc, "prinqual")) {
        var body: std.ArrayList(u8) = .empty;
        try sas.prinqual.run(pcx, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "krige2d")) {
        var body: std.ArrayList(u8) = .empty;
        var krige2d_context = pcx;
        krige2d_context.listing_titles = g; // titles repeat before every page
        try sas.krige2d.run(krige2d_context, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "rmstreg")) {
        // Writes straight to `out`: SAS keeps BY pages printed before a step ERROR.
        var rmstreg_context = pcx;
        rmstreg_context.listing_titles = g;
        const rmstreg_start = out.items.len;
        try sas.rmstreg.run(rmstreg_context, out, toks);
        if (out.items.len > rmstreg_start) try g.emitFootnotes(a, out);
    } else if (eqi(proc, "surveyphreg")) {
        var body: std.ArrayList(u8) = .empty;
        try sas.surveyphreg.run(pcx, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "seqtest")) {
        var body: std.ArrayList(u8) = .empty;
        try sas.seqtest.run(pcx, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "hpprincomp")) {
        // Titles and BY lines are emitted per page by the procedure.
        var hpprincomp_context = pcx;
        hpprincomp_context.listing_titles = g;
        // Writes straight to `out`: SAS keeps the tables printed before an
        // all-observations-missing ERROR.
        try sas.hpprincomp.run(hpprincomp_context, out, toks);
    } else if (eqi(proc, "hpreg")) {
        var body: std.ArrayList(u8) = .empty;
        try sas.hpreg.run(pcx, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "robustreg")) {
        // Titles and BY lines are emitted per page by the procedure.
        var robustreg_context = pcx;
        robustreg_context.listing_titles = g;
        const robustreg_start = out.items.len;
        try sas.robustreg.run(robustreg_context, out, toks);
        if (out.items.len > robustreg_start) try g.emitFootnotes(a, out);
    } else if (eqi(proc, "icphreg")) {
        var body: std.ArrayList(u8) = .empty;
        try sas.icphreg.run(pcx, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "nlmixed")) {
        var body: std.ArrayList(u8) = .empty;
        try sas.nlmixed.run(pcx, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "catmod")) {
        var body: std.ArrayList(u8) = .empty;
        try sas.catmod.runStep(pcx, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "fastclus")) {
        var body: std.ArrayList(u8) = .empty;
        try sas.fastclus.run(pcx, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "varclus")) {
        var body: std.ArrayList(u8) = .empty;
        try sas.varclus.run(pcx, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "hplogistic")) {
        // Titles, BY lines and footnotes are emitted by the procedure.
        var hplogistic_context = pcx;
        hplogistic_context.listing_titles = g;
        var body: std.ArrayList(u8) = .empty;
        try sas.hplogistic.run(hplogistic_context, &body, toks);
        try out.appendSlice(a, body.items);
    } else if (eqi(proc, "causaltrt")) {
        var body: std.ArrayList(u8) = .empty;
        // SAS prints the Model Information table before a data error.
        sas.causaltrt.run(pcx, &body, toks) catch |err| {
            if (body.items.len > 0) {
                try g.emitTitles(a, out);
                try out.appendSlice(a, body.items);
            }
            return @as(sas.diag.Error!void, err);
        };
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "causalgraph")) {
        // Titles are emitted per page by the procedure.
        var causalgraph_context = pcx;
        causalgraph_context.listing_titles = g;
        var body: std.ArrayList(u8) = .empty;
        // SAS prints the DirectedCycles tables before a cycle error
        // (STAT-CAUSALGRAPH-009): `keep` keeps that partial listing.
        var causalgraph_keep = false;
        sas.causalgraph.runKeeping(causalgraph_context, &body, toks, &causalgraph_keep) catch |e| {
            if (causalgraph_keep) try out.appendSlice(a, body.items);
            return @as(sas.diag.Error!void, e);
        };
        try out.appendSlice(a, body.items);
    } else if (eqi(proc, "psmatch")) {
        // Titles and BY lines are emitted per page by the procedure.
        var psmatch_context = pcx;
        psmatch_context.listing_titles = g;
        var body: std.ArrayList(u8) = .empty;
        try sas.psmatch.run(psmatch_context, &body, toks);
        try out.appendSlice(a, body.items);
    } else if (eqi(proc, "hpmixed")) {
        var body: std.ArrayList(u8) = .empty;
        try sas.hpmixed.run(pcx, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "stepdisc")) {
        // Titles and BY lines are emitted per listing page by the procedure.
        var stepdisc_context = pcx;
        stepdisc_context.listing_titles = g;
        var body: std.ArrayList(u8) = .empty;
        try sas.stepdisc.run(stepdisc_context, &body, toks);
        try out.appendSlice(a, body.items);
    } else if (eqi(proc, "tree")) {
        var body: std.ArrayList(u8) = .empty;
        try sas.tree.run(pcx, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "plan")) {
        var body: std.ArrayList(u8) = .empty;
        try sas.plan.run(pcx, &body, toks);
        if (body.items.len > 0) {
            // STAT-PLAN-002 (verified SAS 9.4): every plan page repeats the
            // titles after the page's leading blank line.
            var tl: std.ArrayList(u8) = .empty;
            try g.emitTitles(a, &tl);
            if (tl.items.len > 0) {
                const page = "\nThe PLAN Procedure\n";
                const with = try std.mem.concat(a, u8, &.{ "\n", tl.items, page });
                body.items = try std.mem.replaceOwned(u8, a, body.items, page, with);
            }
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "glmpower")) {
        var body: std.ArrayList(u8) = .empty;
        try sas.glmpower.run(pcx, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "loess")) {
        var body: std.ArrayList(u8) = .empty;
        var lcx = pcx; // every LOESS table is its own page: titles repeat
        lcx.listing_titles = g;
        try sas.loess.run(lcx, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "aceclus")) {
        var aceclus_context = pcx; // titles and BY lines are emitted per BY group
        aceclus_context.listing_titles = g;
        var body: std.ArrayList(u8) = .empty;
        try sas.aceclus.run(aceclus_context, &body, toks);
        if (body.items.len > 0) {
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "mds")) {
        // Titles and BY lines are emitted per page by the procedure.
        var mds_context = pcx;
        mds_context.listing_titles = g;
        var body: std.ArrayList(u8) = .empty;
        try sas.mds.run(mds_context, &body, toks);
        try out.appendSlice(a, body.items);
    } else if (eqi(proc, "iclifetest")) {
        var body: std.ArrayList(u8) = .empty;
        try sas.iclifetest.run(pcx, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "seqdesign")) {
        var body: std.ArrayList(u8) = .empty;
        try sas.seqdesign.run(pcx, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "variogram")) {
        var body: std.ArrayList(u8) = .empty;
        var variogram_context = pcx;
        variogram_context.listing_titles = g; // titles repeat before every page
        try sas.variogram.run(variogram_context, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "quantselect")) {
        var body: std.ArrayList(u8) = .empty;
        defer if (body.items.len > 0) {
            g.emitTitles(a, out) catch {};
            out.appendSlice(a, body.items) catch {};
            g.emitFootnotes(a, out) catch {};
        };
        try sas.quantselect.run(pcx, &body, toks);
    } else if (eqi(proc, "sim2d")) {
        var body: std.ArrayList(u8) = .empty;
        var sim2d_context = pcx;
        sim2d_context.listing_titles = g; // titles repeat before every page
        try sas.sim2d.run(sim2d_context, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "gam")) {
        var body: std.ArrayList(u8) = .empty;
        try sas.gam.run(pcx, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "pls")) {
        var body: std.ArrayList(u8) = .empty;
        try sas.pls.run(pcx, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "transreg")) {
        var body: std.ArrayList(u8) = .empty;
        var transreg_context = pcx;
        transreg_context.listing_titles = g; // titles repeat before every BY group
        try sas.transreg.run(transreg_context, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "irt")) {
        var body: std.ArrayList(u8) = .empty;
        try sas.irt.run(pcx, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "calis")) {
        var body: std.ArrayList(u8) = .empty;
        var calis_context = pcx;
        calis_context.listing_titles = g; // titles repeat before every page
        try sas.calis.run(calis_context, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "hpquantselect")) {
        var body: std.ArrayList(u8) = .empty;
        defer if (body.items.len > 0) {
            g.emitTitles(a, out) catch {};
            out.appendSlice(a, body.items) catch {};
            g.emitFootnotes(a, out) catch {};
        };
        var hpquantselect_context = pcx;
        hpquantselect_context.listing_titles = g; // titles repeat before the BY page
        try sas.hpquantselect.run(hpquantselect_context, &body, toks);
    } else if (eqi(proc, "spp")) {
        var body: std.ArrayList(u8) = .empty;
        try sas.spp.run(pcx, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "hppls")) {
        // Titles and BY lines are emitted per page by the procedure, which
        // writes straight to `out`: SAS keeps the HP header tables printed
        // before a BY-order or no-valid-observations ERROR.
        var hppls_context = pcx;
        hppls_context.listing_titles = g;
        try sas.hppls.run(hppls_context, out, toks);
    } else if (eqi(proc, "hpcandisc")) {
        // Titles and BY lines are emitted per listing page by the procedure.
        var hpcandisc_context = pcx;
        hpcandisc_context.listing_titles = g;
        var body: std.ArrayList(u8) = .empty;
        // An empty input prints its Performance / Data Access tables before
        // the error (SAS 9.4), so the body is kept on error too.
        sas.hpcandisc.run(hpcandisc_context, &body, toks) catch |e| {
            try out.appendSlice(a, body.items);
            return @as(sas.diag.Error!void, e);
        };
        try out.appendSlice(a, body.items);
    } else if (eqi(proc, "gampl")) {
        var body: std.ArrayList(u8) = .empty;
        try sas.gampl.run(pcx, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "lifetest")) {
        var body: std.ArrayList(u8) = .empty;
        var lifetest_context = pcx;
        lifetest_context.listing_titles = g; // titles repeat on every page
        try sas.lifetest.run(lifetest_context, &body, toks);
        if (body.items.len > 0) {
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "bglimm")) {
        var body: std.ArrayList(u8) = .empty;
        try sas.bglimm.run(pcx, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "mcmc")) {
        var body: std.ArrayList(u8) = .empty;
        try sas.mcmc.run(pcx, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "bchoice")) {
        var body: std.ArrayList(u8) = .empty;
        try sas.bchoice.run(pcx, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "hpfmm")) {
        var body: std.ArrayList(u8) = .empty;
        try sas.hpfmm.run(pcx, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "hpsplit")) {
        var body: std.ArrayList(u8) = .empty;
        try sas.hpsplit.run(pcx, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "adaptivereg")) {
        var body: std.ArrayList(u8) = .empty;
        try sas.adaptivereg.run(pcx, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "quantlife")) {
        var body: std.ArrayList(u8) = .empty;
        try sas.quantlife.run(pcx, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "fmm")) {
        // Deferred: BY groups listed before a group that stops the step keep
        // their output (STAT-FMM-001, SAS probe X2).
        var body: std.ArrayList(u8) = .empty;
        defer if (body.items.len > 0) {
            g.emitTitles(a, out) catch {};
            out.appendSlice(a, body.items) catch {};
            g.emitFootnotes(a, out) catch {};
        };
        try sas.fmm.run(pcx, &body, toks);
    } else if (eqi(proc, "causalmed")) {
        var body: std.ArrayList(u8) = .empty;
        try sas.causalmed.run(pcx, &body, toks);
        if (body.items.len > 0) {
            // STAT-CAUSALMED-003 (SAS 9.4 probe): every page repeats the
            // titles after the page's leading blank line.
            var tl: std.ArrayList(u8) = .empty;
            try g.emitTitles(a, &tl);
            const with = if (tl.items.len > 0) try std.mem.concat(a, u8, &.{ "\n", tl.items }) else "";
            body.items = try std.mem.replaceOwned(u8, a, body.items, sas.causalmed.page_mark, with);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "boxplot")) {
        var body: std.ArrayList(u8) = .empty;
        try sas.boxplot.run(pcx, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "surveyselect")) {
        var body: std.ArrayList(u8) = .empty;
        try sas.surveyselect.run(pcx, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "simnormal") or eqi(proc, "simnorm")) {
        var body: std.ArrayList(u8) = .empty;
        try sas.simnormal.run(pcx, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "surveyimpute")) {
        var body: std.ArrayList(u8) = .empty;
        try sas.surveyimpute.run(pcx, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "discrim")) {
        // Titles and BY lines are emitted per listing page by the procedure.
        var discrim_context = pcx;
        discrim_context.listing_titles = g;
        var body: std.ArrayList(u8) = .empty;
        try sas.discrim.run(discrim_context, &body, toks);
        try out.appendSlice(a, body.items);
    } else if (eqi(proc, "hpnlmod")) {
        // Titles are emitted per BY page (and centered under CENTER) by the procedure.
        var hpnlmod_context = pcx;
        hpnlmod_context.listing_titles = g;
        var body: std.ArrayList(u8) = .empty;
        try sas.hpnlmod.run(hpnlmod_context, &body, toks);
        if (body.items.len > 0) {
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "hplmixed")) {
        var body: std.ArrayList(u8) = .empty;
        try sas.hplmixed.run(pcx, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "hpgenselect")) {
        var body: std.ArrayList(u8) = .empty;
        try sas.hpgenselect.run(pcx, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "tpspline")) {
        // Titles and BY lines are emitted per page by the procedure.
        var tpspline_context = pcx;
        tpspline_context.listing_titles = g;
        var body: std.ArrayList(u8) = .empty;
        try sas.tpspline.run(tpspline_context, &body, toks);
        try out.appendSlice(a, body.items);
    } else if (eqi(proc, "modeclus")) {
        // Titles and BY lines are emitted per page by the procedure.
        var modeclus_context = pcx;
        modeclus_context.listing_titles = g;
        var body: std.ArrayList(u8) = .empty;
        try sas.modeclus.run(modeclus_context, &body, toks);
        try out.appendSlice(a, body.items);
    } else if (eqi(proc, "rsreg")) {
        // Writes straight to `out`: SAS keeps pages printed before a step ERROR.
        var rsreg_context = pcx;
        rsreg_context.listing_titles = g;
        const rsreg_start = out.items.len;
        try sas.rsreg.run(rsreg_context, out, toks);
        if (out.items.len > rsreg_start) try g.emitFootnotes(a, out);
    } else if (eqi(proc, "score")) {
        var body: std.ArrayList(u8) = .empty;
        try sas.score.run(pcx, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "nested")) {
        // Titles and BY lines are emitted per BY group by the procedure.
        var nested_context = pcx;
        nested_context.listing_titles = g;
        var body: std.ArrayList(u8) = .empty;
        try sas.nested.run(nested_context, &body, toks);
        try out.appendSlice(a, body.items);
    } else if (eqi(proc, "factor")) {
        var body: std.ArrayList(u8) = .empty;
        var factor_context = pcx;
        factor_context.listing_titles = g; // titles repeat before every page (STAT-SCORE-006)
        try sas.factor.run(factor_context, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "surveylogistic")) {
        var body: std.ArrayList(u8) = .empty;
        var survey_context = pcx;
        survey_context.listing_titles = g; // titles repeat before every BY group
        try sas.surveylogistic.run(survey_context, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "gee")) {
        var body: std.ArrayList(u8) = .empty;
        var gee_context = pcx;
        gee_context.listing_titles = g; // titles repeat before every BY group
        // SAS prints Model Information before a data ERROR (no valid
        // observations, unequal frequencies): flush what was rendered.
        sas.gee.run(gee_context, &body, toks) catch |err| {
            if (body.items.len > 0) {
                try g.emitTitles(a, out);
                try out.appendSlice(a, body.items);
            }
            return @as(sas.diag.Error!void, err);
        };
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "nlin")) {
        var body: std.ArrayList(u8) = .empty;
        try sas.nlin.run(pcx, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "princomp")) {
        var body: std.ArrayList(u8) = .empty;
        try sas.princomp.run(pcx, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "surveyfreq")) {
        var body: std.ArrayList(u8) = .empty;
        var surveyfreq_context = pcx;
        surveyfreq_context.listing_titles = g; // titles repeat before every BY group
        try sas.surveyfreq.run(surveyfreq_context, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "glmselect")) {
        var body: std.ArrayList(u8) = .empty;
        sas.glmselect.run(pcx, &body, toks) catch |e| {
            // STAT-COMMON-023: SAS prints Model Information before some EFFECT errors.
            if (body.items.len > 0) try out.appendSlice(a, body.items);
            return @as(sas.diag.Error!void, e);
        };
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "quantreg")) {
        var body: std.ArrayList(u8) = .empty;
        try sas.quantreg.run(pcx, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "varcomp")) {
        // Titles and BY lines are emitted per BY group by the procedure.
        var varcomp_context = pcx;
        varcomp_context.listing_titles = g;
        var body: std.ArrayList(u8) = .empty;
        try sas.varcomp.run(varcomp_context, &body, toks);
        try out.appendSlice(a, body.items);
    } else if (eqi(proc, "lifereg")) {
        var body: std.ArrayList(u8) = .empty;
        try sas.lifereg.run(pcx, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "multtest")) {
        var body: std.ArrayList(u8) = .empty;
        try sas.multtest.run(pcx, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "mianalyze")) {
        var body: std.ArrayList(u8) = .empty;
        try sas.mianalyze.run(pcx, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "stdrate")) {
        var body: std.ArrayList(u8) = .empty;
        var stdrate_context = pcx;
        stdrate_context.listing_titles = g; // titles repeat before every page
        sas.stdrate.run(stdrate_context, &body, toks) catch |err| {
            // The BY groups listed before a failing group stay printed
            // (STAT-STDRATE-001, SAS 9.4 reference run: unmatched REFDATA= group);
            // a loud gap prints no partial listing.
            if (body.items.len > 0 and !sas.diag.stepGapHit()) {
                try g.emitTitles(a, out);
                try out.appendSlice(a, body.items);
            }
            return @as(sas.diag.Error!void, err);
        };
        if (body.items.len > 0) {
            // FOOTNOTE lines are placed at each page bottom by sas.stdrate.
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
        }
    } else if (eqi(proc, "surveymeans")) {
        var body: std.ArrayList(u8) = .empty;
        var survey_context = pcx;
        survey_context.listing_titles = g; // titles repeat before every BY group
        try sas.surveymeans.run(survey_context, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "surveyreg")) {
        var body: std.ArrayList(u8) = .empty;
        var survey_context = pcx;
        survey_context.listing_titles = g; // titles repeat before every BY group
        try sas.surveyreg.run(survey_context, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "power")) {
        var body: std.ArrayList(u8) = .empty;
        try sas.power.run(pcx, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "logistic")) {
        var body: std.ArrayList(u8) = .empty;
        try sas.logistic.run(pcx, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "genmod")) {
        var body: std.ArrayList(u8) = .empty;
        sas.genmod.run(pcx, &body, toks) catch |e| {
            // STAT-COMMON-024: SAS prints the listing before EFFECTPLOT errors.
            if (body.items.len > 0) {
                try g.emitTitles(a, out);
                try out.appendSlice(a, body.items);
                try g.emitFootnotes(a, out);
            }
            return @as(sas.diag.Error!void, e);
        };
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "probit")) {
        var body: std.ArrayList(u8) = .empty;
        try sas.probit.run(pcx, &body, toks);
        if (body.items.len > 0) {
            try g.emitTitles(a, out);
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "corr")) {
        try sas.corr.run(pcx, out, toks);
    } else if (eqi(proc, "sgscatter")) {
        var scatter_context = pcx;
        scatter_context.graphics = native_graphics_session;
        try sas.sgscatter.run(scatter_context, toks);
    } else if (eqi(proc, "glmmod")) {
        var glmmod_context = pcx;
        glmmod_context.listing_titles = g;
        var body: std.ArrayList(u8) = .empty;
        try sas.glmmod.run(glmmod_context, &body, toks);
        if (body.items.len > 0) {
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "mi")) {
        var mi_context = pcx; mi_context.listing_titles = g; try sas.mi.run(mi_context, out, toks);
    } else if (eqi(proc, "anova")) {
        var anova_context = pcx; anova_context.listing_titles = g; try sas.anova.runStep(anova_context, out, toks);
    } else if (eqi(proc, "glm")) {
        var glm_context = pcx;
        if (@hasField(sas.proc.ProcCtx, "listing_titles")) glm_context.listing_titles = g;
        const spec = try sas.glm.parse(glm_context, toks);
        try sas.glm.execute(glm_context, out, spec);
        var closes = false;
        for (toks, 0..) |token, i| if ((i == 0 or toks[i-1].tag == .semicolon) and token.tag == .name and eqi(token.text,"quit")) { closes = true; };
        if (!closes and try sas.glm.canContinue(glm_context, spec)) glm_session.* = .{ .spec = spec };
        if (!procHasKw(toks, "noprint")) try g.emitFootnotes(a, out);
    } else if (eqi(proc, "reg")) {
        const spec = try sas.reg.parse(pcx, toks);
        try sas.reg.execute(pcx, out, spec);
        var closes = false;
        for(toks,0..) |tok,i| if((i==0 or toks[i-1].tag==.semicolon) and tok.tag==.name and eqi(tok.text,"quit")) { closes=true; };
        if (spec.by.len == 0 and !closes) reg_session.* = .{ .spec = spec };
    } else if (eqi(proc, "freq")) {
        // FREQ owns PROC versus TABLES NOPRINT semantics. Stamp only an
        // actual listing, without mistaking option values or variable names.
        // FREQ emits the title stack per visible group, including BY substitution.
        var body: std.ArrayList(u8) = .empty;
        try sas.proc.runFreq(pcx, &body, toks);
        if (body.items.len > 0) {
            try out.appendSlice(a, body.items);
            try g.emitFootnotes(a, out);
        }
    } else if (eqi(proc, "transpose")) {
        try sas.proc.runTranspose(pcx, toks);
    } else if (eqi(proc, "sql")) {
        try sas.sql.run(pa, out, lib, diags, g, toks);
    } else if (eqi(proc, "report")) {
        try sas.proc.runReport(pcx, out, toks);
    } else if (eqi(proc, "tabulate")) {
        try sas.proc.runTabulate(pcx, out, toks);
    } else if (eqi(proc, "univariate")) {
        try sas.proc.runUnivariate(pcx, out, toks);
    } else if (eqi(proc, "rank")) {
        try sas.proc.runRank(pcx, out, toks);
    } else if (eqi(proc, "standard")) {
        try sas.proc.runStandard(pcx, toks);
    } else if (eqi(proc, "contents")) {
        try sas.proc.runContents(pcx, out, toks);
    } else if (eqi(proc, "format")) {
        try sas.proc.runFormat(pcx, toks);
    } else if (eqi(proc, "datasets")) {
        try sas.proc.runDatasets(pcx, out, toks);
    } else if (eqi(proc, "delete")) {
        try sas.proc.runDelete(pcx, toks);
    } else if (eqi(proc, "compare")) {
        try sas.proc.runCompare(pcx, out, toks);
    } else if (eqi(proc, "export")) {
        try sas.proc.runExport(pcx, toks);
    } else if (eqi(proc, "import")) {
        try sas.proc.runImport(pcx, toks);
    } else if (eqi(proc, "append")) {
        try sas.proc.runAppend(pcx, toks);
    } else if (eqi(proc, "printto")) {
        // PROC PRINTTO redirects the log/output destinations — irrelevant under
        // this harness (the runner captures stdout/stderr). A KNOWN, NAMED no-op
        // (both `printto log=...;` and bare `printto;`); the else below keeps
        // fail-loud INTACT for genuinely-unsupported PROCs (D-002 / GH#67).
        // ponytail: accepted-as-listing — opensas has one output stream, so a
        // redirection correctly leaves output on stdout.
    } else {
        failLoud("PROC {s} is not supported", .{proc});
    }

    if (native_graphics_session) |graphics| try graphics.flush();
    try sas.listing_center.disclose(diags, proc, out.items.len > titles_end); // STAT-CENTER-001
    // A graph drawn in this step whose ODS OUTPUT data set has no producer:
    // SAS creates the data set, so the not-created warning would hide a
    // missing result (GAP-graphodsoutput).
    const unproduced: ?[]const u8 = if (native_graphics_session) |graphics| ods_capture.unpublished(graphics.drawn.items) else null;
    try ods_capture.finish(lib, diags);
    if (unproduced) |name| return @as(sas.diag.Error!void, sas.proc.failGap(diags, 0, "ODS OUTPUT {s}= for PROC {s} is not implemented; SAS creates this graph data set", .{ name, try std.ascii.allocUpperString(a, proc) }));
    if (unrouted_named and discard.items.len > titles_end)
        return @as(sas.diag.Error!void, sas.proc.failGap(diags, 0, "ODS SELECT/EXCLUDE of individual output objects is not implemented for PROC {s}; its listing was not printed", .{proc}));
    if (ods_listing.filtered() and out.items.len == titles_end) {
        out.shrinkRetainingCapacity(titles_start);
    } else if (listing and !print_bysubst) try g.emitFootnotes(pa, out);
    if (visible and proc_arena_state != null) {
        if (proc_out.items.len > proc_out_seed) {
            try listing_out.appendSlice(session_a, proc_out.items[proc_out_seed..]);
        }
        proc_out_flushed = true;
    }
}

const PrintOpts = struct {
    noobs: bool = false,
    label: bool = false, // `proc print label;` (or a LABEL statement, or SPLIT=) → header shows labels
    split: ?u8 = null, // `split='c'` → break header labels on c into multiple header lines
    vars: ?[]const []const u8 = null, // `var a b;` column select (in order)
    sums: ?[]const []const u8 = null, // `sum x;` totals
    by: ?[]const []const u8 = null, // `by g;` — section the listing per BY group
    id: ?[]const []const u8 = null, // `id v;` — v replaces the `Obs` column as the leftmost row identifier (F1)
    sumby: ?[]const u8 = null, // `sumby b;` — subtotals only for BY level b and the levels before it
    pageby: ?[]const u8 = null, // `pageby b;` — a new page when BY level b (or an earlier one) changes
    sumlabel: bool = false, // `sumlabel` — subtotal lines show the BY variable's label
    sumlabel_text: ?[]const u8 = null, // `sumlabel='t'` — subtotal lines show t
    grand_label: ?[]const u8 = null, // `grandtotal_label='t'` — the grand total line shows t
    // titles/footnotes re-emitted at a PAGEBY/NOBYLINE page break (BY listing
    // without per-group #BYVAL titles; null in that mode or with no Globals)
    page_g: ?*const Globals = null,
    // per-print label overrides from a `label v="text";` statement (parallel arrays).
    lbl_names: ?[]const []const u8 = null,
    lbl_texts: ?[]const []const u8 = null,
    // per-print format overrides from a `format v fmt.;` statement (parallel arrays).
    fmt_names: ?[]const []const u8 = null,
    fmt_specs: ?[]const []const u8 = null,
    // STAT-PRINT-001: per-dataset-column decimal count for unformatted numeric
    // columns (index = column index); null entry = per-cell BEST12. (old path).
    auto_dec: ?[]const ?u8 = null,
    // STAT-PRINT-001: per-dataset-column field width of a column whose values
    // are all below 0.01 (0 = no limit): a cell wider than it drops its
    // leading zero, as SAS's w.d does (`.001200`, `-.002` beside `0.001`).
    auto_w: ?[]const usize = null,
    // STAT-PRINT-001: SAS name-split header pieces per dataset column (index =
    // column index); null entry = the header is not auto-split.
    hdr_pieces: ?[]?[]const []const u8 = null,
    // STAT-PRINT-001: the Obs heading is stacked one letter per line.
    obs_vertical: bool = false,

    // BUG-leadingblanks: per dataset column, the leading blanks every
    // nonblank character value of the listing shares; they are not printed.
    lead_strip: ?[]const usize = null,

    // GAP-printlayout (sas_print_layout only): per dataset column, the width
    // of the value block (widest value or total) and of the shortest value;
    // the same two for the Obs column.
    blk_w: ?[]usize = null,
    min_w: ?[]const usize = null,
    obs_blk: usize = 1,
    obs_min: usize = 1,

    /// The rendered text of cell `v` in dataset column `cj`: the column's
    /// format, else its column-wide decimal format, else BEST12.
    fn cellFor(self: PrintOpts, a: std.mem.Allocator, v: sas.Value, cols: []const Column, cj: usize) ![]const u8 {
        const fmt = self.fmtFor(cols[cj]);
        if (v == .str) if (self.lead_strip) |ls| if (ls[cj] > 0) {
            const t = try fmtCell(a, v, fmt);
            return if (t.len >= ls[cj]) t[ls[cj]..] else "";
        };
        if (fmt == null) if (self.auto_dec) |ad| if (ad[cj]) |d| switch (v) {
            // GAP-missingalign: in a column printed with decimals the missing
            // value sits under the decimal point (SAS 9.4: x =
            // 1.5, ., 2.25 lists as `1.50`, ` .  `, `2.25`).
            .num => |x| if (std.math.isNan(x) and d > 0) {
                const m = try fmtValue(a, v);
                const t = try a.alloc(u8, m.len + d);
                @memcpy(t[0..m.len], m);
                @memset(t[m.len..], ' ');
                return t;
            } else if (!std.math.isNan(x)) {
                const spec = try std.fmt.allocPrint(a, "32.{d}", .{d});
                const t = std.mem.trimStart(u8, try sas.format.apply(a, v, spec), " ");
                const lim = if (self.auto_w) |aw| aw[cj] else 0;
                if (lim == 0 or t.len <= lim) return t;
                const neg = t.len > 0 and t[0] == '-';
                const body = t[@intFromBool(neg)..];
                if (!std.mem.startsWith(u8, body, "0.")) return t;
                return if (neg) try std.fmt.allocPrint(a, "-{s}", .{body[1..]}) else body[1..];
            },
            .str => {},
        };
        return fmtCell(a, v, fmt);
    }

    /// The header text for column `c`: the per-print override, else the column's
    /// stored label, else the name — only when label mode is on (F-printlabel).
    fn header(self: PrintOpts, c: Column) []const u8 {
        if (!self.label) return c.name;
        if (self.lbl_names) |names| for (names, self.lbl_texts.?) |n, t|
            if (eqi(n, c.name)) return t;
        return c.label orelse c.name;
    }

    /// The label of BY column `c` on a subtotal line: SUMLABEL='t' gives t,
    /// bare SUMLABEL the variable's label (per-print LABEL statement first),
    /// otherwise the variable name — label mode does not change it.
    fn sumLabelOf(self: PrintOpts, c: Column) []const u8 {
        if (self.sumlabel_text) |t| return t;
        if (!self.sumlabel) return c.name;
        if (self.lbl_names) |names| for (names, self.lbl_texts.?) |n, t|
            if (eqi(n, c.name)) return t;
        return c.label orelse c.name;
    }

    fn formatMatches(name: []const u8, c: Column) bool {
        return eqi(name, c.name) or eqi(name, "_all_") or
            (c.type == .num and eqi(name, "_numeric_")) or
            (c.type == .char and eqi(name, "_character_"));
    }

    /// A later FORMAT assignment overrides an earlier one for the same column.
    fn fmtFor(self: PrintOpts, c: Column) ?[]const u8 {
        var i = (self.fmt_names orelse return c.format).len;
        while (i > 0) {
            i -= 1;
            if (formatMatches(self.fmt_names.?[i], c)) return self.fmt_specs.?[i];
        }
        return c.format;
    }
};

const Just = enum { left, right };
// Blank columns between fields. ponytail: a module-level var so the
// STAT-PRINT-001 fit step can narrow it for one flat listing (printTable
// restores it); single-threaded interpreter.
var gutter: usize = 3;

/// GAP-printlayout: the SAS 9.4 LISTING layout of PROC PRINT (SAS 9.4 runs on
/// invented data). Production always uses the opensas layout below; only
/// unit tests turn this on, until the corpus goldens are re-derived from SAS.
///   - 4 blanks between columns (narrowed, as before, only to fit LINESIZE);
///   - each BY group is laid out on its own (widths and decimals per group);
///   - a column is as wide as its header or its widest value (totals
///     included); the values form a block, numbers right-aligned and
///     character values left-aligned in it, centered in the column (an odd
///     blank goes left of numbers, right of characters);
///   - a header narrower than the column is centered the same way, unless the
///     values are ragged (the shortest is at most half the widest, `4` beside
///     `123`) or the numeric column has a format: then it lines up with the
///     values' edge (right for numbers, left for characters);
///   - a BY subtotal label starts where the values of its column start.
/// ponytail: label splitting at blanks (`Long X label` over `Long X`/`label`)
/// and WIDTH= are not modelled; one probed character case (header `ce` over
/// `ab`/`abcd`) centers where this rule puts it left.
var sas_print_layout: bool = false;

/// PROC PRINT: `proc print [data=NAME] [noobs]; [var a b;] [sum x;] run;`.
/// ponytail: only these options/statements; anything else on the line is skipped.
/// `g`: titles resolved per BY group (#BYVAL); `page_g`: the titles runProc
/// already stamped, repeated at a PAGEBY/NOBYLINE page break.
fn printProc(a: std.mem.Allocator, out: *std.ArrayList(u8), lib: *sas.exec.Library, diags: *sas.diag.Diagnostics, toks: []const Token, g: ?*const Globals, page_g: ?*const Globals) !void {
    var target: ?[]const u8 = null;
    var opts: PrintOpts = .{};
    var vlist: std.ArrayList([]const u8) = .empty;
    var slist: std.ArrayList([]const u8) = .empty;
    var blist: std.ArrayList([]const u8) = .empty;
    var ilist: std.ArrayList([]const u8) = .empty;

    // PROC statement options, up to its `;`
    var i: usize = 2;
    while (i < toks.len and toks[i].tag != .semicolon) {
        if (toks[i].tag == .name and eqi(toks[i].text, "data") and i + 2 < toks.len and toks[i + 1].tag == .eq) {
            target = toks[i + 2].text;
            i += 3;
            // Skip a dataset-option group `data=d(obs=3 where=…)`: procInput
            // re-scans it, and the header loop must not read `obs`/`where` inside
            // the parens as PROC PRINT options (they'd trip the F4 fail-loud).
            if (i < toks.len and toks[i].tag == .lparen) _ = skipParens(toks, &i);
            continue;
        }
        if (toks[i].tag == .name and eqi(toks[i].text, "noobs")) {
            opts.noobs = true;
            i += 1;
            continue;
        }
        if (toks[i].tag == .name and eqi(toks[i].text, "label")) {
            opts.label = true; // header shows labels
            i += 1;
            continue;
        }
        // `split='c'`: c breaks each column header label into multiple header
        // lines (GAP-printsplit). Must be exactly one character. SAS: SPLIT=
        // IMPLIES label mode (tick274 F5) — the ubiquitous `split='/'` idiom
        // never writes `label`, and headers must come from labels.
        if (toks[i].tag == .name and eqi(toks[i].text, "split") and i + 2 < toks.len and toks[i + 1].tag == .eq and toks[i + 2].tag == .string) {
            const s = toks[i + 2].text;
            if (s.len != 1) {
                failLoud("PROC PRINT SPLIT= must be a single character", .{});
                return;
            }
            opts.split = s[0];
            opts.label = true;
            i += 3;
            continue;
        }
        // NOBYLINE is a system option, not a PROC PRINT option: SAS 9.4
        // rejects `proc print nobyline;` (ERROR 22-322 / 202-322) and does not
        // run the step.
        if (toks[i].tag == .name and eqi(toks[i].text, "nobyline")) {
            userErr(diags, "Syntax error, expecting one of the following: ;, (, BLANKLINE, CONTENTS, DATA, DOUBLE, GRANDTOTAL_LABEL, GRANDTOT_LABEL, GRAND_LABEL, GTOTAL_LABEL, GTOT_LABEL, HEADING, LABEL, N, NOOBS, NOSUMLABEL, OBS, ROUND, ROWS, SPLIT, STYLE, SUMLABEL, UNIFORM, WIDTH.", .{});
            userErr(diags, "The option or parameter is not recognized and will be ignored.", .{});
            return;
        }
        // `sumlabel` / `sumlabel='t'` / `grandtotal_label='t'`: the texts of
        // the BY subtotal and grand total lines (see printTable's BY branch).
        if (toks[i].tag == .name and eqi(toks[i].text, "sumlabel")) {
            if (i + 2 < toks.len and toks[i + 1].tag == .eq and toks[i + 2].tag == .string) {
                opts.sumlabel_text = toks[i + 2].text;
                i += 3;
            } else {
                opts.sumlabel = true;
                i += 1;
            }
            continue;
        }
        if (toks[i].tag == .name and eqi(toks[i].text, "grandtotal_label") and i + 2 < toks.len and toks[i + 1].tag == .eq and toks[i + 2].tag == .string) {
            opts.grand_label = toks[i + 2].text;
            i += 3;
            continue;
        }
        // F4 (D-002): an unrecognized PROC PRINT option is a typo or a real-but-
        // unsupported option (DOUBLE/N/OBS='…'/WIDTH=…). Silently swallowing it
        // hid the same typo class as F3 → fail loud, don't no-op. ponytail:
        // DOUBLE/N/OBS= are real SAS options; wire one up here when a program needs it.
        if (toks[i].tag == .name) {
            failLoud("PROC PRINT option {s} is not supported", .{toks[i].text});
            return;
        }
        i += 1;
    }
    // sub-statements until `run`
    var lnames: std.ArrayList([]const u8) = .empty;
    var ltexts: std.ArrayList([]const u8) = .empty;
    var fnames: std.ArrayList([]const u8) = .empty;
    var fspecs: std.ArrayList([]const u8) = .empty;
    while (i < toks.len) : (i += 1) {
        if (toks[i].tag != .name) continue;
        if (eqi(toks[i].text, "run")) break;
        // `where <expr>;` is evaluated by procInput below; skip its tokens here
        // so a var/sum/id/by/label/format-named COLUMN inside the predicate isn't
        // mistaken for a sub-statement (BUG-printwherekw, qa-findings-tick142).
        if (eqi(toks[i].text, "where")) {
            while (i < toks.len and toks[i].tag != .semicolon) i += 1;
            continue;
        }
        if (eqi(toks[i].text, "var")) {
            try collectNames(a, toks, &i, &vlist);
            continue;
        }
        if (eqi(toks[i].text, "sum")) {
            try collectNames(a, toks, &i, &slist);
            continue;
        }
        if (eqi(toks[i].text, "id")) {
            try collectNames(a, toks, &i, &ilist);
            continue;
        }
        if (eqi(toks[i].text, "by")) {
            // shared PROC BY scanner (PROCBY-printfreq; 2363dc7 family) —
            // DESCENDING/NOTSORTED accepted via parser.scanByList since
            // GAP-procbydescending; decoded at the printTable BY block.
            try sas.proc.parseProcBy(a, diags, toks, &i, &blist);
            continue;
        }
        // `label v="text" w='...';` — per-print label overrides; also turns label
        // mode ON (SAS applies the labels a PROC PRINT LABEL statement defines).
        if (eqi(toks[i].text, "label")) {
            i += 1;
            while (i + 2 < toks.len and toks[i].tag == .name and toks[i + 1].tag == .eq and toks[i + 2].tag == .string) {
                try lnames.append(a, toks[i].text);
                try ltexts.append(a, toks[i + 2].text);
                i += 3;
            }
            opts.label = true;
            continue;
        }
        // `format v1 v2 fmt1 v3 fmt2 …;` — per-print format overrides; a format
        // applies to every var named since the previous one (SAS shape, mirrors
        // parser.parseFormatList). A var never given a format, or any other
        // token shape, fails loud (D-002) — never silently skipped
        // (BUG-printfmtstmt).
        if (eqi(toks[i].text, "format")) {
            var pending: std.ArrayList([]const u8) = .empty; // vars awaiting a format
            i += 1;
            while (i < toks.len and toks[i].tag != .semicolon) {
                if (try fmtSpecToks(a, toks, &i)) |spec| {
                    for (pending.items) |vn| {
                        try fnames.append(a, vn);
                        try fspecs.append(a, spec);
                    }
                    pending.clearRetainingCapacity();
                } else if (toks[i].tag == .name) {
                    try pending.append(a, toks[i].text);
                    i += 1;
                } else {
                    failLoud("unexpected token in FORMAT statement", .{});
                    return;
                }
            }
            if (pending.items.len > 0) {
                failLoud("FORMAT statement: no format specified for variable {s}", .{pending.items[pending.items.len - 1]});
                return;
            }
            continue;
        }
        // Global statements are legal mid-PROC. Skip exactly what the top
        // level HANDLES there (D-014, parser.isMidStepSkippable): a hoisted
        // TITLE/FOOTNOTE/OPTIONS/FILENAME/ODS was already EXECUTED by the
        // driver (main.segments hoists it to a global segment BEFORE this
        // step — BUG-filenamemidstep), and an inert statement (GOPTIONS/DM/
        // SASFILE/PAGE/…) is unobservable — skipping either is honest
        // (GAP-globalpredicatemismatch: this used to be isGlobalKw, which
        // ALSO skipped ODS/LIBNAME/FILENAME when they were never hoisted —
        // a silent no-op — while erroring on the inert set top level
        // accepts, asserting the same statement is both harmless and fatal).
        // LIBNAME is skipped too: it EXECUTED in the up-front parseLibnames
        // pre-pass (BUG-libnamemidstepboth — it both ran and errored).
        // Unknown statements hit the fail-loud below.
        // BUG-printprintglobalargs: skip the WHOLE statement to its `;` — a
        // global stmt may carry name-token args (`title j=c "x"`, `options
        // nodate`), and those args would otherwise fall to the fail-loud below.
        if (sas.parser.isMidStepSkippable(toks[i].text)) {
            while (i < toks.len and toks[i].tag != .semicolon) i += 1;
            continue;
        }
        // `sumby b;` / `pageby b;` — exactly one BY variable name each.
        if (eqi(toks[i].text, "sumby") or eqi(toks[i].text, "pageby")) {
            const kw = toks[i].text;
            if (!(i + 2 < toks.len and toks[i + 1].tag == .name and toks[i + 2].tag == .semicolon)) {
                userErr(diags, "PROC PRINT {s} statement requires exactly one BY variable.", .{kw});
                return;
            }
            if (eqi(kw, "sumby")) opts.sumby = toks[i + 1].text else opts.pageby = toks[i + 1].text;
            i += 2;
            continue;
        }
        // BUG-printsubstmtsilent: anything else is a typo (`vae x;`) — fail
        // loud naming it, matching the PROC-line options behavior.
        failLoud("PROC PRINT statement {s} is not supported", .{toks[i].text});
        return;
    }
    if (vlist.items.len > 0) opts.vars = vlist.items;
    if (slist.items.len > 0) opts.sums = slist.items;
    if (blist.items.len > 0) opts.by = blist.items;
    if (ilist.items.len > 0) opts.id = ilist.items;
    if (lnames.items.len > 0) {
        opts.lbl_names = lnames.items;
        opts.lbl_texts = ltexts.items;
    }
    if (fnames.items.len > 0) {
        opts.fmt_names = fnames.items;
        opts.fmt_specs = fspecs.items;
    }
    // SUMBY/PAGEBY name a BY variable (SAS 9.4 compile-time ERRORs, no output).
    const by_names: []const []const u8 = if (opts.by) |bys| (try sas.proc.decodeProcBy(a, bys)).names else &.{};
    if (opts.sumby != null or opts.pageby != null) {
        if (opts.by == null) return userErr(diags, "PAGEBY or SUMBY statement used but no BY statement present.", .{});
        for ([_]?[]const u8{ opts.sumby, opts.pageby }) |nm| if (nm) |n| {
            for (by_names) |bn| {
                if (eqi(bn, n)) break;
            } else return userErr(diags, "PAGEBY or SUMBY variable not found in the BY list.", .{});
        };
    }
    // ponytail: without BY, SAS truncates the GRANDTOTAL_LABEL= text to the
    // Obs values' width and drops it under NOOBS; that layout is not modelled.
    if (opts.grand_label != null and opts.by == null) {
        sas.diag.markGap();
        return userErr(diags, "PROC PRINT GRANDTOTAL_LABEL= without a BY statement is not supported by opensas.", .{});
    }

    const ds = if (target) |n| lib.find(n) else sas.proc.lastDataset(lib);
    if (ds == null) {
        if (diags.hasStepErrors()) return;
        // DEC-abortrcvsD009: rc 1. Both arms are the user's error in real-SAS
        // terms — a named set that is not there ("File WORK.X.DATA does not
        // exist", exec.zig's rc-1 twin) or `proc print;` with no _LAST_ ("No
        // data set open to look up variables"). PROC PRINT itself is supported,
        // so nothing here is an opensas gap; and if an EARLIER step hit a real
        // gap, its rc 2 already outranks this (diag.exitCode).
        userErr(diags, "PROC PRINT with no dataset", .{});
        return;
    }
    // GAP-varcolonprefix: expand `pfx:` entries now that the dataset is known
    // (PDV order — see expandVarList). Serves var/id/sum alike; BY is not a
    // variable-list statement here (scanByList owns its wire form).
    const pcols = ds.?.columns.items;
    if (opts.vars) |vs| opts.vars = try expandVarList(a, pcols, vs, diags) orelse return;
    if (opts.sums) |ss| for (ss) |n| if (n.len > 0 and n[0] == 3) {
        // STAT-NAMERANGE-001: a SUM-statement range is not SAS-verified.
        sas.diag.markGap();
        return userErr(diags, "PROC PRINT SUM with a name range list is not supported by opensas.", .{});
    };
    if (opts.sums) |ss| opts.sums = try expandVarList(a, pcols, ss, diags) orelse return;
    if (opts.id) |ids| opts.id = try expandVarList(a, pcols, ids, diags) orelse return;
    // ponytail: when every BY variable leads the ID statement in BY order SAS
    // uses a special layout (no BY lines, the ID values printed once per
    // group, BY values on the subtotal lines); not modelled, so loud.
    if (opts.id) |ids| if (by_names.len > 0 and ids.len >= by_names.len) {
        for (by_names, 0..) |bn, k| {
            if (!eqi(bn, ids[k])) break;
        } else {
            sas.diag.markGap();
            return userErr(diags, "PROC PRINT with the BY variables leading the ID statement (BY-group ID layout) is not supported by opensas.", .{});
        }
    };
    // NOTE-fmtnumoncharcoerce: the PROC-step FORMAT statement gets the same
    // compile-time type check as the DATA step's (exec.declareStmt) — a
    // numeric format on a char column (or a `$` on numeric) silently coerced
    // the cell to '.' at render (exit 0). Fail BEFORE any output is produced.
    for (fnames.items, fspecs.items) |vn, fspec| for (pcols) |col| {
        if (!PrintOpts.formatMatches(vn, col)) continue;
        if (fspec.len == 0) continue; // `format v;` disassociates — no type to conflict
        const col_char = col.type == .char;
        if (col_char == sas.format.specIsChar(fspec)) continue;
        // DEC-abortrcvsD009: rc 1, matching the THREE sites already emitting this
        // byte-identical message at rc 1 (exec.zig:1515/1517 declareStmt,
        // proc.zig:2394). It is SAS's own ERROR text for a program whose FORMAT
        // statement contradicts the column's type — the user's SAS is wrong.
        if (col_char)
            userErr(diags, "The numeric format {s} cannot be used with character variable {s}.", .{ fspec, col.name })
        else
            userErr(diags, "The character format {s} cannot be used with numeric variable {s}.", .{ fspec, col.name });
        return;
    };
    // Honour a `where <expr>;` statement or `data=NAME(where=…)` option (BUG-procwhere).
    // srcobs carries each surviving row's physical SOURCE obs number so the Obs
    // column doesn't renumber 1..n over the subset (BUG-printobsnum).
    // BUG-byvaltitle: with a BY statement and a #BYVAL/#BYVAR title/footnote,
    // printTable re-resolves the lines per BY group; otherwise PRINT stamps
    // them exactly where runProc would (atop the listing / below the table).
    const per_group = g != null and opts.by != null;
    const pin = try sas.proc.procInputObs(a, ds.?, toks, diags);
    // A data set with no observations prints nothing, not even titles or the
    // column header (real SAS 9.4 M9: `NOTE: No observations in data set
    // WORK.E.`, empty listing, with and without NOOBS). printTable still
    // resolves the VAR/ID/SUM lists first so a misspelled name stays an ERROR.
    const empty = pin.ds.rowCount() == 0;
    opts.page_g = page_g;
    if (g != null and !per_group and !empty) try g.?.emitTitles(a, out);
    try printTable(a, out, pin.ds, pin.srcobs, opts, diags, if (per_group) g.? else null);
    if (g != null and !per_group and !empty) try g.?.emitFootnotes(a, out);
}

/// Collect the `.name` tokens of a `var`/`sum`/`id` list, leaving `i` on its
/// `;`. A name directly followed by `:` is kept as one "pfx:" entry — the
/// DROP/KEEP parseNameList model (GAP-dropcolon) — for expandVarList
/// (GAP-varcolonprefix); a bare colon never survives token-skipping into a name.
fn collectNames(a: std.mem.Allocator, toks: []const Token, i: *usize, list: *std.ArrayList([]const u8)) !void {
    i.* += 1; // skip the keyword
    while (i.* < toks.len and toks[i.*].tag != .semicolon) : (i.* += 1) {
        if (toks[i.*].tag != .name) continue;
        // STAT-NAMERANGE-001: `var a--b;` / `a-numeric-b` — a marker
        // (`\x03first\x00last\x00kind`) expandVarList resolves in data set order.
        if (sas.parser.nameRangeAt(toks, i.*)) |r| {
            try list.append(a, try std.fmt.allocPrint(a, "\x03{s}\x00{s}\x00{s}", .{ toks[i.*].text, toks[i.* + r.len - 1].text, r.kind }));
            i.* += r.len - 1;
            continue;
        }
        if (i.* + 1 < toks.len and toks[i.* + 1].tag == .colon) {
            try list.append(a, try std.fmt.allocPrint(a, "{s}:", .{toks[i.*].text}));
            i.* += 1; // consume the colon
        } else try list.append(a, toks[i.*].text);
    }
}

/// GAP-varcolonprefix: expand any "pfx:" entries (collectNames' wire form) in
/// a var/id/sum list against the dataset's columns, case-insensitively, in PDV
/// order — Language Reference: Concepts printed p.62: a variable list refers to its variables "in the
/// same order that SAS uses to keep track of the variables", and p.69's own
/// Example 7 puts a variable list in PROC PRINT's VAR statement (the prefix
/// form is defined beside it). PROC PRINT's VAR entry (procedures guide
/// printed pp.1784-1785) restricts nothing: `VAR variable(s)`. One expansion
/// point, so printTable's resolution/dedup/totals see only plain names. A
/// prefix matching NO column is a typo'd prefix — the SAME loud rc-1
/// "Variable X not found." as an unknown name (Table 4.5 settles only the
/// matching rule; GAP-ofcolonprefix's empty-match arm is the precedent, and
/// both sites now agree). Returns null with the diag already reported.
fn expandVarList(a: std.mem.Allocator, cols: []const Column, names: []const []const u8, diags: *sas.diag.Diagnostics) !?[]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    for (names) |n| {
        if (n.len > 0 and n[0] == 3) {
            // STAT-NAMERANGE-001 (SAS 9.4 PROC PRINT): data set order; an
            // unknown end is `Variable Q not found.`, a reversed range
            // `Starting variable after ending variable in data set.`
            var parts = std.mem.splitScalar(u8, n[1..], 0);
            const first = parts.next() orelse "";
            const last = parts.next() orelse "";
            const kind = parts.next() orelse "all";
            const lo = for (cols, 0..) |c, k| {
                if (eqi(c.name, first)) break k;
            } else {
                varNotFound(a, diags, first);
                return null;
            };
            const hi = for (cols, 0..) |c, k| {
                if (eqi(c.name, last)) break k;
            } else {
                varNotFound(a, diags, last);
                return null;
            };
            if (hi < lo) {
                userErr(diags, "Starting variable after ending variable in data set.", .{});
                return null;
            }
            for (cols[lo .. hi + 1]) |c| {
                const num = c.type == .num;
                if (eqi(kind, "all") or (eqi(kind, "numeric") and num) or (eqi(kind, "character") and !num))
                    try out.append(a, c.name);
            }
            continue;
        }
        if (n.len > 0 and n[n.len - 1] == ':') {
            var matched = false;
            for (cols) |c| {
                if (std.ascii.startsWithIgnoreCase(c.name, n[0 .. n.len - 1])) {
                    try out.append(a, c.name);
                    matched = true;
                }
            }
            if (!matched) {
                varNotFound(a, diags, n);
                return null;
            }
        } else try out.append(a, n);
    }
    return out.items;
}

/// If the tokens at `*i` spell a format spec (`[$]name[w][.[d]]` or `[$]w.[d]`),
/// consume them, return the reconstructed spec string, and advance `*i`;
/// otherwise consume nothing and return null. Token-stream mirror of
/// parser.tryFormatSpec (specs tokenize unevenly — `8.2` is one number,
/// `comma10.2` is name+".2", `date9.` is name+dot — so stitch the pieces back).
fn fmtSpecToks(a: std.mem.Allocator, toks: []const Token, i: *usize) !?[]const u8 {
    var j = i.*;
    var buf: std.ArrayList(u8) = .empty;
    if (j < toks.len and toks[j].tag == .dollar) {
        try buf.append(a, '$');
        j += 1;
    }
    if (j < toks.len and toks[j].tag == .name) {
        // a name belongs to a format only when a dot / dotted-number follows it
        // (a plain name is the next variable, not a format).
        const nx = if (j + 1 < toks.len) toks[j + 1] else toks[j]; // no eof guarantee in a step slice
        const name_is_fmt = nx.tag == .dot or (nx.tag == .number and nx.text.len > 0 and nx.text[0] == '.');
        if (buf.items.len > 0 or name_is_fmt) {
            try buf.appendSlice(a, toks[j].text);
            j += 1;
        } else if (buf.items.len == 0) return null; // bare name → not a format
    }
    if (j < toks.len and toks[j].tag == .number) {
        try buf.appendSlice(a, toks[j].text);
        j += 1;
    }
    if (j < toks.len and toks[j].tag == .dot) {
        try buf.append(a, '.');
        j += 1;
    }
    if (buf.items.len == 0) return null;
    i.* = j;
    return buf.items;
}

/// Aligned listing: an optional `Obs` column then the selected variables, char
/// left-justified, numeric right-justified, `gutter` blanks between, a blank
/// line under the header, and an `====`/total footer per summed column.
fn printTable(a: std.mem.Allocator, out: *std.ArrayList(u8), ds: *sas.dataset.Dataset, srcobs: ?[]const usize, opts_in: PrintOpts, diags: *sas.diag.Diagnostics, titles: ?*const Globals) !void {
    var opts = opts_in; // mutable: `id` suppresses the Obs column below
    const saved_gutter = gutter;
    defer gutter = saved_gutter;
    if (sas_print_layout) gutter = 4;
    const cols = ds.columns.items;
    const nrows = ds.rowCount();
    std.debug.assert(srcobs == null or srcobs.?.len == nrows); // one source number per surviving row

    // selected column indices. F1: `id` variables render leftmost and REPLACE the
    // Obs column; then the `var` list (in its order), else every column. F3
    // (D-002): a var naming no column is a typo that would silently drop data →
    // fail loud and stop the step (SAS: "Variable X not found.").
    var sel: std.ArrayList(usize) = .empty;
    const by_names: []const []const u8 = if (opts.by) |bys| (try sas.proc.decodeProcBy(a, bys)).names else &.{};
    const n_id: usize = if (opts.id) |ids| ids.len else 0; // sel[0..n_id] are the ID columns
    if (opts.id) |ids| {
        opts.noobs = true; // ID takes the place of Obs
        for (ids) |vn| {
            const j = resolveCol(cols, vn) orelse return varNotFound(a, diags, vn);
            try sel.append(a, j);
        }
    }
    if (opts.vars) |vs| {
        for (vs) |vn| {
            const j = resolveCol(cols, vn) orelse return varNotFound(a, diags, vn);
            // tick274 F4: SAS KEEPS a repeated column — an ID∩VAR overlap prints
            // the variable twice (ID statement doc), and a duplicated VAR entry
            // too (VAR is positional, no dedup). Only the no-VAR branch below
            // dedups (ID var must not reappear among "all remaining columns").
            try sel.append(a, j);
        }
    } else for (cols, 0..) |c, j| {
        // Without VAR, SAS lists every variable except the ID and BY ones
        // (the BY values are on the BY line).
        if (!containsIdx(sel.items, j) and !nameIn(by_names, c.name)) try sel.append(a, j);
    }
    // SUMBY without SUM subtotals every numeric printed variable except the
    // ID and BY variables (procedures guide, SUMBY "What Variables Are Summed?").
    if (opts.sums == null and opts.sumby != null) {
        var auto: std.ArrayList([]const u8) = .empty;
        for (sel.items) |cj| {
            const c = cols[cj];
            if (c.type != .num or nameIn(by_names, c.name)) continue;
            if (opts.id) |ids| if (nameIn(ids, c.name)) continue;
            if (!nameIn(auto.items, c.name)) try auto.append(a, c.name);
        }
        opts.sums = auto.items;
    }
    // BUG-printsumnotinvar: a SUM var not already displayed (VAR/ID) is auto-
    // ADDED by SAS, appended after the VAR columns — else its column and grand
    // total silently vanish (blank total lines, rc 0).
    if (opts.sums) |ss| for (ss) |sn| {
        const j = resolveCol(cols, sn) orelse return varNotFound(a, diags, sn);
        if (!containsIdx(sel.items, j)) try sel.append(a, j);
    };
    const sidx = sel.items;
    if (nrows == 0) {
        const member = try std.ascii.allocUpperString(a, ds.name);
        const lib: []const u8 = if (std.mem.indexOfScalar(u8, member, '.') == null) "WORK." else "";
        try diags.report(.note, 0, "No observations in data set {s}{s}.", .{ lib, member });
        return;
    }
    opts.auto_dec = try printAutoDecimals(a, ds, sidx, opts);
    opts.auto_w = try printAutoWidths(a, ds, opts.auto_dec.?);
    opts.lead_strip = try printLeadStrip(a, ds, sidx, opts, 0, nrows);

    // column widths = max(header, every rendered cell); plus the Obs width.
    var colw = try a.alloc(usize, sidx.len);
    for (sidx, 0..) |cj, k| colw[k] = if (autoSplitsHeader(cols[cj], opts)) 0 else headerWidth(cols[cj], opts); // label width when label mode is on
    var w_obs: usize = "Obs".len;
    var w_obs_v: usize = 1; // widest Obs number alone
    const vw = try a.alloc(usize, sidx.len); // widest value alone (STAT-PRINT-001 rule 3)
    @memset(vw, 1);
    var r: usize = 0;
    while (r < nrows) : (r += 1) {
        if (!opts.noobs) w_obs_v = @max(w_obs_v, (try std.fmt.allocPrint(a, "{d}", .{obsNum(srcobs, r)})).len);
        const rv = ds.row(r);
        for (sidx, 0..) |cj, k| vw[k] = @max(vw[k], (try opts.cellFor(a, rv[cj], cols, cj)).len);
    }
    w_obs = @max(w_obs, w_obs_v);
    for (colw, vw) |*cw, v| cw.* = @max(cw.*, v);

    const hp = try printNameSplits(a, cols, sidx, colw, opts);
    opts.hdr_pieces = hp;

    // per-column totals for the `sum` list, widened to fit the rendered total.
    var totals = try a.alloc(?f64, sidx.len);
    for (totals) |*t| t.* = null;
    if (opts.sums) |ss| for (sidx, 0..) |cj, k| {
        for (ss) |sn| if (eqi(cols[cj].name, sn)) {
            // F2 (D-002): summing a character column produced a bogus `0`/`====`;
            // SAS rejects it. Report a user ERROR (rc=1) instead of a fake total.
            if (cols[cj].type == .char) {
                try diags.report(.err, 0, "Variable {s} in list does not match type prescribed for this list.", .{std.ascii.allocUpperString(a, cols[cj].name) catch cols[cj].name});
                return;
            }
            var acc: f64 = 0;
            r = 0;
            while (r < nrows) : (r += 1) switch (ds.row(r)[cj]) {
                .num => |x| if (std.math.isFinite(x)) { // skip missing (NaN) and ±inf
                    acc += x;
                },
                .str => {},
            };
            totals[k] = acc;
            vw[k] = @max(vw[k], (try opts.cellFor(a, .{ .num = acc }, cols, cj)).len);
            colw[k] = @max(colw[k], vw[k]);
            break;
        };
    };

    // With BY: one section per contiguous BY group — a BY-line header, the
    // group's own column header + rows, and (with SUM) a per-group subtotal —
    // then a grand total. Without BY: one flat section (the original layout).
    if (opts.by) |bys| {
        // GAP-procbydescending: parseProcBy emits scanByList's wire encoding —
        // decode once for clean names, per-key directions and NOTSORTED.
        const pb = try sas.proc.decodeProcBy(a, bys);
        // BUG-byvarnotfound: BY resolution had no not-found branch — a typo'd
        // BY var was silently dropped (flat listing, empty BY line, rc 0).
        // Same loud "Variable X not found." as the VAR/SUM/ID resolvers (F3).
        var bcols: std.ArrayList(usize) = .empty;
        for (pb.names) |bn| try bcols.append(a, resolveCol(cols, bn) orelse return varNotFound(a, diags, bn));
        // BUG-printbyunsorted: BY demands sorted data. A backward step between
        // groups (which any repeated non-adjacent key forces) errors like SAS
        // instead of emitting duplicate sections — per key under BY DESCENDING
        // (GAP-procbydescending); BY NOTSORTED drops the check.
        var g0: usize = 0;
        var prev_g: usize = 0;
        var gfirst = true;
        while (g0 < nrows) {
            if (!gfirst and !pb.notsorted) if (byRowOrderViolation(ds, g0, prev_g, bcols.items, pb.desc)) |k| {
                // DEC-abortrcvsD009: rc 1, matching the SIX proc.zig sites that
                // emit this byte-identical message at rc 1 (1411/4013/5501/6174/
                // 6363/8010). Probed pre-fix: the same one-line log gave rc 2 from
                // `proc print; by x;` and rc 1 from `proc means; by x;`.
                userErr(diags, "Data set {s} is not sorted in {s} sequence.", .{ ds.name, if (pb.desc[k]) "descending" else "ascending" });
                return;
            };
            gfirst = false;
            prev_g = g0;
            g0 += 1;
            while (g0 < nrows and byRowsEqual(ds, prev_g, g0, bcols.items)) g0 += 1;
        }
        // BUG-byvaltitle: #BYVAL/#BYVAR substitution context, in BY order —
        // #BYVAR prefers the label, #BYVAL takes the group's formatted value
        // (filled per group below; same render as the BY line).
        var byvars: ?[]Globals.ByVar = null;
        if (titles) |g| {
            const bvs = try a.alloc(Globals.ByVar, bcols.items.len);
            for (bcols.items, 0..) |bj, k| bvs[k] = .{
                .name = cols[bj].name,
                .label = cols[bj].label orelse cols[bj].name,
                .value = "",
            };
            byvars = bvs;
            if (nrows == 0) { // no group to resolve against: stamp literally, as before
                try g.emitTitles(a, out);
                try g.emitFootnotes(a, out);
            }
        }
        // BY subtotals (procedures guide, SUM and SUMBY statements; SAS 9.4
        // listings): when a BY group ends, every BY level whose value changes
        // there — the innermost level, and each outer level up to the first one
        // that changes — gets a subtotal line, innermost first, labelled with
        // that BY variable, but only levels at or before SUMBY's and only when
        // the level's group holds more than one observation. A `-` rule
        // precedes the subtotal lines; after the last group a `=` rule and the
        // grand total follow. Pass 1 computes the lines (they widen columns).
        const nb = bcols.items.len;
        const sum_lvl: usize = if (opts.sumby) |sb| (for (pb.names, 0..) |bn, k| {
            if (eqi(bn, sb)) break k;
        } else nb - 1) else nb - 1;
        const page_lvl: ?usize = if (opts.pageby) |pg| (for (pb.names, 0..) |bn, k| {
            if (eqi(bn, pg)) break k;
        } else null) else null;
        const has_sum = for (totals) |t| {
            if (t != null) break true;
        } else false;
        // The label column: Obs, else the first printed column not summed
        // (the first ID column under ID); none when every column is summed.
        const label_k: ?usize = if (!opts.noobs) null else for (totals, 0..) |t, k| {
            if (t == null) break k;
        } else null;
        const has_label = !opts.noobs or label_k != null;
        const SumLine = struct { label: []const u8, tot: []const ?f64 };
        var group_lines: std.ArrayList([]const SumLine) = .empty;
        var group_brk: std.ArrayList(usize) = .empty; // level changing after each group (0 at the end)
        {
            const lvl_start = try a.alloc(usize, nb);
            @memset(lvl_start, 0);
            var s0: usize = 0;
            while (s0 < nrows) {
                var e0 = s0 + 1;
                while (e0 < nrows and byRowsEqual(ds, s0, e0, bcols.items)) e0 += 1;
                const brk: usize = if (e0 == nrows) 0 else for (0..nb) |k| {
                    if (!byRowsEqual(ds, s0, e0, bcols.items[k .. k + 1])) break k;
                } else nb - 1;
                var lines: std.ArrayList(SumLine) = .empty;
                if (has_sum) {
                    var j = nb;
                    while (j > brk) {
                        j -= 1;
                        if (j > sum_lvl or e0 - lvl_start[j] < 2) continue;
                        const t = try rangeTotals(a, ds, cols, sidx, opts.sums.?, lvl_start[j], e0);
                        for (t, 0..) |v, k| if (v) |x| {
                            colw[k] = @max(colw[k], (try opts.cellFor(a, .{ .num = x }, cols, sidx[k])).len);
                        };
                        try lines.append(a, .{ .label = opts.sumLabelOf(cols[bcols.items[j]]), .tot = t });
                    }
                }
                for (lvl_start[brk..]) |*ls| ls.* = e0;
                try group_lines.append(a, lines.items);
                try group_brk.append(a, brk);
                s0 = e0;
            }
        }
        // The label column widens to the longest label it may show.
        if (has_sum and has_label) {
            var lw: usize = if (opts.grand_label) |gl| gl.len else 0;
            for (bcols.items[0 .. sum_lvl + 1]) |bj| lw = @max(lw, opts.sumLabelOf(cols[bj]).len);
            if (label_k) |lk| colw[lk] = @max(colw[lk], lw) else w_obs = @max(w_obs, lw);
        }
        const sum_place: SumPlace = .{ .label_k = label_k, .n_id = n_id };

        var start: usize = 0;
        var gi: usize = 0;
        while (start < nrows) : (gi += 1) {
            var end = start + 1;
            while (end < nrows and byRowsEqual(ds, start, end, bcols.items)) end += 1;
            // PAGEBY b: a new page when level b or an earlier one changed;
            // `options nobyline;`: every BY group starts a new page
            // (procedures guide, PAGEBY Interaction). A page repeats the
            // titles/footnotes.
            const page_after = end < nrows and
                ((page_lvl != null and group_brk.items[gi] <= page_lvl.?) or sas.io.global_nobyline);
            const new_page = gi > 0 and
                ((page_lvl != null and group_brk.items[gi - 1] <= page_lvl.?) or sas.io.global_nobyline);
            if (gi > 0) {
                if (new_page) if (opts.page_g) |pg| try pg.emitFootnotes(a, out);
                try out.append(a, '\n'); // blank line between groups / before the new page
                if (new_page) if (opts.page_g) |pg| try pg.emitTitles(a, out);
            }
            // #BYVAL/#BYVAR resolve in the titles of a page, with the values of
            // the page's first BY group; BY groups share a page unless a new
            // one starts (SAS 9.4: with BYLINE `Group: #byval(g)` prints once,
            // as `Group: A`, above both groups).
            if (byvars) |bvs| if (gi == 0 or new_page) {
                for (bcols.items, 0..) |bj, k| bvs[k].value = try fmtCell(a, ds.row(start)[bj], opts.fmtFor(cols[bj]));
                try titles.?.emitTitlesBy(a, out, bvs);
            };
            const lines = group_lines.items[gi];
            const grand = end == nrows and has_sum;
            // GAP-printlayout: SAS lays each BY group out on its own.
            var gcolw = colw;
            var gw_obs = w_obs;
            if (sas_print_layout) {
                var tl: std.ArrayList([]const ?f64) = .empty;
                var lw: usize = 0;
                for (lines) |ln| {
                    try tl.append(a, ln.tot);
                    lw = @max(lw, ln.label.len);
                }
                if (grand) {
                    try tl.append(a, totals);
                    if (opts.grand_label) |gl| lw = @max(lw, gl.len);
                }
                gcolw = try printSasSection(a, ds, srcobs, sidx, &opts, start, end, tl.items, if (has_label) lw else 0, label_k, &gw_obs);
            }
            try printByLine(a, out, ds, start, cols, bcols.items, opts);
            try printHeader(a, out, cols, sidx, gcolw, gw_obs, opts);
            // BUG-leadingblanks: the shared leading blanks are per BY group
            // (column widths stay those of the whole table).
            opts.lead_strip = try printLeadStrip(a, ds, sidx, opts, start, end);
            var rr = start;
            while (rr < end) : (rr += 1) try printDataRow(a, out, ds, rr, srcobs, cols, sidx, gcolw, gw_obs, opts);
            if (lines.len > 0) {
                try printSumRule(a, out, '-', true, totals, sidx, gcolw, gw_obs, opts, sum_place);
                for (lines) |ln| try printSumLine(a, out, ln.label, ln.tot, cols, sidx, gcolw, gw_obs, opts, sum_place);
            }
            if (grand) { // grand total across all groups
                try printSumRule(a, out, '=', opts.grand_label != null, totals, sidx, gcolw, gw_obs, opts, sum_place);
                try printSumLine(a, out, opts.grand_label orelse "", totals, cols, sidx, gcolw, gw_obs, opts, sum_place);
            }
            // Footnotes close each page; SAS 9.4 does not resolve #BYVAL/#BYVAR
            // in them (`End of #byval(g)` prints as written).
            if (byvars != null and (end == nrows or page_after)) try titles.?.emitFootnotes(a, out);
            start = end;
        }
        return;
    }

    // STAT-PRINT-001 rule 3 (SAS 9.4 probes, scratchpad stat/p5stack, and the
    // SASHELP-001 BEI/BASEBALL references): a flat name-headed listing that
    // fits LINESIZE with 1-blank gaps stays on one panel, the gap narrowed only
    // as needed; otherwise, when stacking needs fewer panels, every
    // heading (Obs included; even `All` over `0.00`, SASHELP-005 JUNKMAIL) is
    // stacked one letter per line at the value width (SASHELP-005 LEUTRAIN:
    // `x1`.. over 8-wide values stay horizontal), and only then does
    // the listing split into panels. ponytail: BY, ID, LABEL and SPLIT=
    // listings keep the old 3-blank panel layout (unprobed).
    if (sas_print_layout) {
        try printBlocks(a, ds, srcobs, sidx, &opts, 0, nrows);
        try printWidenTotals(a, &opts, cols, sidx, totals, colw);
    }
    const ls = sas.io.global_linesize;
    if (opts.id == null and !opts.label and opts.split == null and ls > 0 and sidx.len > 0) {
        var g: usize = gutter;
        while (g >= 1) : (g -= 1) {
            var total: usize = if (opts.noobs) 0 else w_obs + g;
            for (colw) |cw| total += cw;
            total += (sidx.len - 1) * g;
            if (total <= ls) break;
        }
        gutter = @max(g, 1); // panels too are packed with 1-blank gaps (LEUTRAIN)
        // Stack only when it saves panels: the REG OUTEST listing of
        // STAT-COMMON-004 (BEST32. columns, 2 panels either way) stays horizontal.
        const gains = g == 0 and printPanelCount(vw, ls, if (opts.noobs) 0 else w_obs_v + 1) <
            printPanelCount(colw, ls, if (opts.noobs) 0 else w_obs + 1);
        if (gains) {
            for (sidx, 0..) |cj, k| {
                const name = cols[cj].name;
                const letters = try a.alloc([]const u8, name.len);
                for (letters, 0..) |*l, i| l.* = name[i .. i + 1];
                hp[cj] = letters;
                colw[k] = vw[k];
            }
            if (!opts.noobs) {
                opts.obs_vertical = true;
                w_obs = w_obs_v;
            }
        }
    }

    // LISTING divides wide flat reports into contiguous column panels. Keep
    // explicit ID layout on its existing path until repeated-ID panels exist.
    const ends = if (opts.id == null)
        try printPanelEnds(a, colw, sas.io.global_linesize, if (opts.noobs) 0 else w_obs + gutter)
    else
        try a.dupe(usize, &.{sidx.len});
    var first_column: usize = 0;
    for (ends, 0..) |end_column, panel| {
        if (panel > 0) try out.append(a, '\n');
        const columns = sidx[first_column..end_column];
        const widths = colw[first_column..end_column];
        try printHeader(a, out, cols, columns, widths, w_obs, opts);
        r = 0;
        while (r < nrows) : (r += 1) try printDataRow(a, out, ds, r, srcobs, cols, columns, widths, w_obs, opts);
        if (opts.sums != null and nrows > 0)
            try printTotalsRow(a, out, totals[first_column..end_column], cols, columns, widths, w_obs, opts);
        first_column = end_column;
    }
}

/// STAT-PRINT-001: an unformatted numeric name wider than its values breaks
/// at its lower-to-upper case changes (printHeader) instead of widening.
/// `colw` holds the value widths of auto-split columns and is widened to the
/// pieces.
fn printNameSplits(a: std.mem.Allocator, cols: []const Column, sidx: []const usize, colw: []usize, opts: PrintOpts) ![]?[]const []const u8 {
    const hp = try a.alloc(?[]const []const u8, cols.len);
    @memset(hp, null);
    for (sidx, 0..) |cj, k| if (autoSplitsHeader(cols[cj], opts)) {
        const name = cols[cj].name;
        if (colw[k] >= name.len) {
            colw[k] = @max(colw[k], headerWidth(cols[cj], opts));
            continue;
        }
        var list: std.ArrayList([]const u8) = .empty;
        try appendSasNamePieces(a, &list, name, 0, name.len, colw[k]);
        for (list.items) |p| colw[k] = @max(colw[k], p.len);
        hp[cj] = list.items;
    };
    return hp;
}

/// GAP-printlayout: the value blocks of rows start..end (see PrintOpts.blk_w).
fn printBlocks(a: std.mem.Allocator, ds: *sas.dataset.Dataset, srcobs: ?[]const usize, sidx: []const usize, opts: *PrintOpts, start: usize, end: usize) !void {
    const cols = ds.columns.items;
    const none = std.math.maxInt(usize);
    const blk = try a.alloc(usize, cols.len);
    @memset(blk, 0);
    const mn = try a.alloc(usize, cols.len);
    @memset(mn, none);
    var ob: usize = 1;
    var om: usize = none;
    for (start..end) |r| {
        const on = (try std.fmt.allocPrint(a, "{d}", .{obsNum(srcobs, r)})).len;
        ob = @max(ob, on);
        om = @min(om, on);
        const rv = ds.row(r);
        for (sidx) |cj| {
            const len = (try opts.cellFor(a, rv[cj], cols, cj)).len;
            blk[cj] = @max(blk[cj], len);
            if (len > 0) mn[cj] = @min(mn[cj], len); // a blank value is not a short one
        }
    }
    for (mn, blk) |*m, b| if (m.* == none) {
        m.* = b;
    };
    opts.blk_w = blk;
    opts.min_w = mn;
    opts.obs_blk = ob;
    opts.obs_min = if (om == none) ob else om;
}

/// GAP-printlayout: widen the value blocks (and `colw`) by a total line.
fn printWidenTotals(a: std.mem.Allocator, opts: *PrintOpts, cols: []const Column, sidx: []const usize, tot: []const ?f64, colw: []usize) !void {
    for (sidx, 0..) |cj, k| if (tot[k]) |x| {
        const len = (try opts.cellFor(a, .{ .num = x }, cols, cj)).len;
        opts.blk_w.?[cj] = @max(opts.blk_w.?[cj], len);
        colw[k] = @max(colw[k], len);
    };
}

/// GAP-printlayout: lay out one BY group (rows start..end) on its own —
/// decimals, leading blanks, widths and value blocks — widened by the total
/// lines it prints and by the subtotal label `lw` wide (in the Obs column,
/// else printed column `label_k`). Returns the column widths; `w_obs` gets
/// the Obs width.
fn printSasSection(a: std.mem.Allocator, ds: *sas.dataset.Dataset, srcobs: ?[]const usize, sidx: []const usize, opts: *PrintOpts, start: usize, end: usize, tots: []const []const ?f64, lw: usize, label_k: ?usize, w_obs: *usize) ![]usize {
    const cols = ds.columns.items;
    opts.auto_dec = try printAutoDecimalsIn(a, ds, sidx, opts.*, start, end);
    opts.auto_w = try printAutoWidthsIn(a, ds, opts.auto_dec.?, start, end);
    opts.lead_strip = try printLeadStrip(a, ds, sidx, opts.*, start, end);
    try printBlocks(a, ds, srcobs, sidx, opts, start, end);
    const colw = try a.alloc(usize, sidx.len);
    for (sidx, 0..) |cj, k| colw[k] = @max(opts.blk_w.?[cj], if (autoSplitsHeader(cols[cj], opts.*)) 0 else headerWidth(cols[cj], opts.*));
    for (tots) |t| try printWidenTotals(a, opts, cols, sidx, t, colw);
    w_obs.* = @max("Obs".len, opts.obs_blk);
    if (lw > 0) {
        if (label_k) |lk| colw[lk] = @max(colw[lk], lw) else if (!opts.noobs) {
            w_obs.* = @max(w_obs.*, lw);
        }
    }
    opts.hdr_pieces = try printNameSplits(a, cols, sidx, colw, opts.*);
    return colw;
}

/// GAP-printlayout: a column's kind for the SAS layout.
const SasCol = struct {
    num: bool,
    edge: bool, // header lines up with the values' edge regardless of raggedness
    blk: usize,
    mn: usize,

    fn of(opts: PrintOpts, c: Column, cj: usize) SasCol {
        return .{
            .num = c.type == .num,
            .edge = c.type == .num and opts.fmtFor(c) != null,
            .blk = opts.blk_w.?[cj],
            .mn = opts.min_w.?[cj],
        };
    }
    fn obs(opts: PrintOpts) SasCol {
        return .{ .num = true, .edge = false, .blk = opts.obs_blk, .mn = opts.obs_min };
    }
    /// Blanks before the value block in a column `w` wide.
    fn lead(sc: SasCol, w: usize) usize {
        const d = w -| sc.blk;
        return if (sc.num) (d + 1) / 2 else d / 2;
    }
    /// Blanks before a value `len` wide (right-aligned in the block when numeric).
    fn valueLead(sc: SasCol, w: usize, len: usize) usize {
        const l = sc.lead(w) + if (sc.num) sc.blk -| len else 0;
        return @min(l, w -| len);
    }
    /// Blanks before a subtotal label: it starts where the block starts.
    fn labelLead(sc: SasCol, w: usize, len: usize) usize {
        return @min(sc.lead(w), w -| len);
    }
    /// Blanks before header text `h` wide.
    fn headLead(sc: SasCol, w: usize, h: usize) usize {
        if (h >= w) return 0;
        if (!sc.edge and 2 * sc.mn > sc.blk) return if (sc.num) (w - h + 1) / 2 else (w - h) / 2;
        if (sc.num) return @min(w - h, (sc.lead(w) + sc.blk) -| h);
        return @min(sc.lead(w), w - h);
    }
};

/// GAP-printlayout: `text` after `lead` blanks in a field `w` wide, after
/// the gutter unless it is the line's first field.
fn sasField(a: std.mem.Allocator, line: *std.ArrayList(u8), text: []const u8, w: usize, lead: usize, first: bool) !void {
    if (!first) try pad(a, line, gutter);
    try pad(a, line, lead);
    try line.appendSlice(a, text);
    try pad(a, line, w -| (lead + text.len));
}

test "GAP-printlayout SAS 9.4 header and value placement" {
    // (values, header) -> header lead, from SAS 9.4 listings on invented data
    const num4_123: SasCol = .{ .num = true, .edge = false, .blk = 3, .mn = 1 };
    try std.testing.expectEqual(@as(usize, 2), num4_123.headLead(3, 1)); // `a` over 4/123
    const num12_345: SasCol = .{ .num = true, .edge = false, .blk = 3, .mn = 2 };
    try std.testing.expectEqual(@as(usize, 1), num12_345.headLead(3, 1));
    const dec: SasCol = .{ .num = true, .edge = false, .blk = 6, .mn = 4 }; // 2.50 .. 100.00
    try std.testing.expectEqual(@as(usize, 3), dec.headLead(6, 1));
    const big: SasCol = .{ .num = true, .edge = false, .blk = 6, .mn = 2 }; // 12 / 123456
    try std.testing.expectEqual(@as(usize, 2), big.headLead(6, 4));
    const fmt: SasCol = .{ .num = true, .edge = true, .blk = 8, .mn = 8 }; // format 8.2
    try std.testing.expectEqual(@as(usize, 7), fmt.headLead(8, 1));
    const chr: SasCol = .{ .num = false, .edge = false, .blk = 5, .mn = 3 }; // abc / abcde
    try std.testing.expectEqual(@as(usize, 2), chr.headLead(5, 1));
    const ragged: SasCol = .{ .num = false, .edge = false, .blk = 7, .mn = 3 }; // abcdefg / abc
    try std.testing.expectEqual(@as(usize, 0), ragged.headLead(7, 2));
    // a block narrower than its header: numbers lean right, characters left
    const one: SasCol = .{ .num = true, .edge = false, .blk = 1, .mn = 1 };
    try std.testing.expectEqual(@as(usize, 1), one.valueLead(3, 1)); // Obs 1 under `Obs`
    try std.testing.expectEqual(@as(usize, 3), one.valueLead(6, 1));
    const two: SasCol = .{ .num = false, .edge = false, .blk = 1, .mn = 1 };
    try std.testing.expectEqual(@as(usize, 0), two.valueLead(2, 1)); // `y` under `ff`
    try std.testing.expectEqual(@as(usize, 1), two.valueLead(3, 1)); // `A` under `grp`
}

/// STAT-PRINT-001: SAS PROC PRINT gives an unformatted numeric column ONE
/// fixed-decimal format so the decimals line up (`69.0`, `375.50`, `0.00000`).
/// Derived from SAS 9.4 listings (STAT-SCORE-001/-DISTANCE-001/-PRINQUAL-001
/// oracles) and SAS runs on invented data: per value take its BEST12. text;
/// I = widest integer part (sign excluded), D = most decimals; then
/// d = min(D, cap) with cap = max(6 - I, 2) (`123456789012.00` beside
/// `0.000123`); when the largest |value| M is below 0.1 the cap is 6, below
/// 0.01 it is 9 (`0.012346` for 0.012345678, `.009261697`, `.000123457`).
/// A nonzero |value| below both 10^-cap and 1E-6 (`5E-7` beside 0.5, `1E-9`,
/// `1.5E-8`) adds nothing to D and prints in the column format (`0.0`,
/// `-0.00`), while `-1E-7` beside 0.001 (cap 9) does count (`-.0000001`).
/// ponytail: the caps and the 1E-6 bound (SAS's BEST12. E-notation switch)
/// are fitted to batched SAS 9.4 probes on invented data; ignoring is only
/// observed in columns of cap 5/6 (a cap-9 column keeps BEST12., see below).
/// A column holding a large E-notation value (`1.2346E14`, `2.5E12`) or only ignored values
/// keeps the old per-cell BEST12. path: SAS's overflow width is not modelled.
fn printAutoDecimals(a: std.mem.Allocator, ds: *sas.dataset.Dataset, sidx: []const usize, opts: PrintOpts) ![]const ?u8 {
    return printAutoDecimalsIn(a, ds, sidx, opts, 0, ds.rowCount());
}

/// printAutoDecimals over rows start..end (GAP-printlayout: one BY group).
fn printAutoDecimalsIn(a: std.mem.Allocator, ds: *sas.dataset.Dataset, sidx: []const usize, opts: PrintOpts, start: usize, end: usize) ![]const ?u8 {
    const cols = ds.columns.items;
    const out = try a.alloc(?u8, cols.len);
    @memset(out, null);
    col: for (sidx) |cj| {
        if (cols[cj].type != .num or opts.fmtFor(cols[cj]) != null or out[cj] != null) continue;
        var int_w: usize = 1;
        var max_abs: f64 = 0;
        for (start..end) |r| switch (ds.row(r)[cj]) {
            .num => |x| if (!std.math.isNan(x)) {
                max_abs = @max(max_abs, @abs(x));
                if (@abs(x) < 1) continue;
                const t = std.mem.trimStart(u8, try sas.format.bestNum(a, x), "-");
                if (std.mem.indexOfAny(u8, t, "Ee") != null) continue :col;
                const dot = std.mem.indexOfScalar(u8, t, '.') orelse t.len;
                int_w = @max(int_w, @max(dot, 1));
            },
            .str => {},
        };
        const cap: usize = if (max_abs > 0 and max_abs < 0.01) 9 else if (max_abs > 0 and max_abs < 0.1) 6 else @max(6 -| int_w, 2);
        var dec: usize = 0;
        var counted = false;
        for (start..end) |r| switch (ds.row(r)[cj]) {
            .num => |x| if (!std.math.isNan(x)) {
                if (printIgnoredValue(x, cap)) {
                    // ponytail: SAS 9.4 prints `1.0001E-12` (BEST10.) beside
                    // 1E-7 at 9 decimals; that cell rule is not modelled, so
                    // a column below 0.01 with such a value keeps BEST12.
                    if (cap == 9) continue :col;
                    continue;
                }
                counted = true;
                const t = std.mem.trimStart(u8, try sas.format.bestNum(a, x), "-");
                if (std.mem.indexOfAny(u8, t, "Ee")) |e| {
                    // a small value in E notation (`1.2345678E-4`): its fixed
                    // decimals are the mantissa's plus the exponent's
                    const ex = std.fmt.parseInt(i32, t[e + 1 ..], 10) catch continue :col;
                    if (ex >= 0) continue :col;
                    const m = t[0..e];
                    const md = if (std.mem.indexOfScalar(u8, m, '.')) |p| m.len - p - 1 else 0;
                    dec = @max(dec, md + @as(usize, @intCast(-ex)));
                    continue;
                }
                const dot = std.mem.indexOfScalar(u8, t, '.') orelse t.len;
                if (dot < t.len) dec = @max(dec, t.len - dot - 1);
            },
            .str => {},
        };
        if (!counted) continue;
        out[cj] = @intCast(@min(dec, cap));
    }
    return out;
}

/// STAT-PRINT-001: a nonzero |x| below both 10^-cap and 1E-6 takes no part in
/// the column's decimal count (see printAutoDecimals).
fn printIgnoredValue(x: f64, cap: usize) bool {
    return x != 0 and @abs(x) < 1e-6 and @abs(x) < std.math.pow(f64, 10, -@as(f64, @floatFromInt(cap)));
}

/// STAT-PRINT-001: SAS 9.4 prints the leading zero of a column whose largest
/// counted |value| M is below 0.1 only when M >= 0.01 (`0.010`/`0.002` but
/// `.0099`/`.0010`); the field is sign + [0] + 1 + d wide and a cell that does
/// not fit loses its leading zero (`-.002` above `0.001`). Fitted to batched
/// SAS 9.4 probes on invented data; 0 = no limit (the cell prints whole).
/// BUG-leadingblanks: PROC PRINT does not print the leading blanks that ALL
/// nonblank values of a character column share. SAS 9.4: a $10
/// column holding '       2' and '      10' lists as ` 2` and `10` under a
/// left-aligned heading, and a single '       2' as `2`; a column holding
/// '   lead' and 'x' keeps the three blanks (nothing is shared). A blank
/// value shares nothing, the count is taken per BY group, and a column
/// printed with a $CHARw. format keeps every blank. opensas printed every
/// leading blank.
/// ponytail: other explicit character formats ($w., $UPCASE, user formats)
/// are treated like the default; only $CHAR was run against SAS.
fn printLeadStrip(a: std.mem.Allocator, ds: *sas.dataset.Dataset, sidx: []const usize, opts: PrintOpts, start: usize, end: usize) ![]const usize {
    const cols = ds.columns.items;
    const out = try a.alloc(usize, cols.len);
    @memset(out, 0);
    for (sidx) |cj| {
        if (cols[cj].type != .char) continue;
        if (opts.fmtFor(cols[cj])) |f| if (std.ascii.startsWithIgnoreCase(f, "$char")) continue;
        var shared: ?usize = null;
        var r: usize = start;
        while (r < end) : (r += 1) {
            const v = ds.row(r)[cj];
            if (v != .str) continue;
            const t = try fmtCell(a, v, opts.fmtFor(cols[cj]));
            const lead = t.len - std.mem.trimStart(u8, t, " ").len;
            if (lead == t.len) continue; // a blank value shares nothing
            shared = @min(shared orelse lead, lead);
            if (shared.? == 0) break;
        }
        out[cj] = shared orelse 0;
    }
    return out;
}

fn printAutoWidths(a: std.mem.Allocator, ds: *sas.dataset.Dataset, auto_dec: []const ?u8) ![]const usize {
    return printAutoWidthsIn(a, ds, auto_dec, 0, ds.rowCount());
}

fn printAutoWidthsIn(a: std.mem.Allocator, ds: *sas.dataset.Dataset, auto_dec: []const ?u8, start: usize, end: usize) ![]const usize {
    const out = try a.alloc(usize, auto_dec.len);
    @memset(out, 0);
    for (auto_dec, 0..) |ad, cj| if (ad) |d| {
        var max_abs: f64 = 0;
        var neg = false;
        for (start..end) |r| switch (ds.row(r)[cj]) {
            .num => |x| if (!std.math.isNan(x)) {
                max_abs = @max(max_abs, @abs(x));
                neg = neg or x < 0;
            },
            .str => {},
        };
        if (max_abs > 0 and max_abs < 0.01) out[cj] = @as(usize, @intFromBool(neg)) + 1 + d;
    };
    return out;
}

test "STAT-PRINT-001 column-wide decimals follow the SAS listing rule" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var ds = sas.dataset.Dataset.init(a, "t");
    // invented values; expected decimals from a SAS 9.4 run (dev4 probe)
    const cases = [_]struct { v: [2]f64, d: u8 }{
        .{ .v = .{ 0.3333333333, 2 }, .d = 5 },
        .{ .v = .{ 123.456789, 1 }, .d = 3 },
        .{ .v = .{ 12345.6789, 0.5 }, .d = 2 },
        .{ .v = .{ 10000000000.5, 1 }, .d = 0 },
        .{ .v = .{ 1234567.891, 1 }, .d = 2 },
        .{ .v = .{ -0.123456789, 1 }, .d = 5 },
        .{ .v = .{ 1, 2.5 }, .d = 1 },
        .{ .v = .{ 42, 0.000123 }, .d = 4 },
        .{ .v = .{ -11.125, 2.25 }, .d = 3 },
        .{ .v = .{ 123456789012, 0.000123 }, .d = 2 },
    };
    for (cases, 0..) |c, k| {
        _ = c;
        _ = try ds.addColumn(try std.fmt.allocPrint(a, "c{d}", .{k}), .num);
    }
    for (0..2) |r| {
        const row = try a.alloc(sas.Value, cases.len);
        for (cases, 0..) |c, k| row[k] = .{ .num = c.v[r] };
        try ds.appendRow(row);
    }
    var sidx: [cases.len]usize = undefined;
    for (&sidx, 0..) |*x, k| x.* = k;
    const got = try printAutoDecimals(a, &ds, &sidx, .{});
    for (cases, 0..) |c, k| try std.testing.expectEqual(@as(?u8, c.d), got[k]);
    const opts: PrintOpts = .{ .auto_dec = got };
    try std.testing.expectEqualStrings("10000000001", try opts.cellFor(a, .{ .num = 10000000000.5 }, ds.columns.items, 3));
    try std.testing.expectEqualStrings("0.33333", try opts.cellFor(a, .{ .num = 0.3333333333 }, ds.columns.items, 0));
    try std.testing.expectEqualStrings("2.00000", try opts.cellFor(a, .{ .num = 2 }, ds.columns.items, 0));
    try std.testing.expectEqualStrings("123456789012.00", try opts.cellFor(a, .{ .num = 123456789012 }, ds.columns.items, 9));
    // fallback columns: all values below 0.1, or an E-notation value
    var lo = sas.dataset.Dataset.init(a, "lo");
    _ = try lo.addColumn("p", .num);
    _ = try lo.addColumn("q", .num);
    try lo.appendRow(&.{ .{ .num = 0.009261697 }, .{ .num = 1.0001e-12 } });
    try lo.appendRow(&.{ .{ .num = 0.0001 }, .{ .num = 1 } });
    const fb = try printAutoDecimals(a, &lo, &.{ 0, 1 }, .{});
    // SAS 9.4 probes: a column below 0.01 caps at 9 decimals (`.009261697`);
    // 1.0001E-12 beside 1 is ignored and prints in the column's 0 decimals.
    try std.testing.expectEqual(@as(?u8, 9), fb[0]);
    try std.testing.expectEqual(@as(?u8, 0), fb[1]);
    const lopts: PrintOpts = .{ .auto_dec = fb, .auto_w = try printAutoWidths(a, &lo, fb) };
    try std.testing.expectEqualStrings(".009261697", try lopts.cellFor(a, .{ .num = 0.009261697 }, lo.columns.items, 0));
    try std.testing.expectEqualStrings(".000100000", try lopts.cellFor(a, .{ .num = 0.0001 }, lo.columns.items, 0));
    try std.testing.expectEqualStrings("0", try lopts.cellFor(a, .{ .num = 1.0001e-12 }, lo.columns.items, 1));
}

test "STAT-PRINT-001 small-value columns follow the SAS 9.4 probes" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var ds = sas.dataset.Dataset.init(a, "t");
    // invented values; each expected text printed by SAS 9.4 PROC PRINT
    const cases = [_]struct { v: [2]f64, t: [2][]const u8 }{
        .{ .v = .{ -0.002, 0.001 }, .t = .{ "-.002", "0.001" } },
        .{ .v = .{ 0.01, 0.002 }, .t = .{ "0.010", "0.002" } },
        .{ .v = .{ 0.0099, 0.001 }, .t = .{ ".0099", ".0010" } },
        .{ .v = .{ 0.012345678, 0.05 }, .t = .{ "0.012346", "0.050000" } },
        .{ .v = .{ 0.000001234, 0.00005 }, .t = .{ ".000001234", ".000050000" } },
        .{ .v = .{ -1e-7, 0.001 }, .t = .{ "-.0000001", "0.0010000" } },
        .{ .v = .{ 5e-7, 0.5 }, .t = .{ "0.0", "0.5" } },
        .{ .v = .{ 0.05, -3e-8 }, .t = .{ "0.05", "-0.00" } },
        .{ .v = .{ 1.5e-8, 0.01 }, .t = .{ "0.00", "0.01" } },
        .{ .v = .{ 0.00012345678, 0.0001 }, .t = .{ ".000123457", ".000100000" } },
        .{ .v = .{ 0.5, 0.3333333 }, .t = .{ "0.50000", "0.33333" } },
    };
    for (cases, 0..) |_, k| _ = try ds.addColumn(try std.fmt.allocPrint(a, "c{d}", .{k}), .num);
    for (0..2) |r| {
        const row = try a.alloc(sas.Value, cases.len);
        for (cases, 0..) |c, k| row[k] = .{ .num = c.v[r] };
        try ds.appendRow(row);
    }
    var sidx: [cases.len]usize = undefined;
    for (&sidx, 0..) |*x, k| x.* = k;
    const dec = try printAutoDecimals(a, &ds, &sidx, .{});
    const opts: PrintOpts = .{ .auto_dec = dec, .auto_w = try printAutoWidths(a, &ds, dec) };
    for (cases, 0..) |c, k| for (0..2) |r|
        try std.testing.expectEqualStrings(c.t[r], try opts.cellFor(a, .{ .num = c.v[r] }, ds.columns.items, k));
}

/// Balance contiguous panels at the minimum number needed for LINESIZE.
/// No cell is removed or reformatted; a single oversized column stays intact.
/// SAS Procedures Guide, PRINT, printed pp.1798–1800; COMMON004 exercises
/// mixed character identifiers and explicitly wide numeric formats.
fn printPanelEnds(a: std.mem.Allocator, widths: []const usize, line_size: usize, leading: usize) ![]usize {
    if (line_size == 0 or widths.len == 0) return a.dupe(usize, &.{widths.len});
    var lower: usize = leading;
    for (widths) |width| lower = @max(lower, leading + width);
    var upper = @max(line_size, lower);
    const wanted = printPanelCount(widths, line_size, leading);
    if (wanted == 1) return a.dupe(usize, &.{widths.len});
    // Minimize the widest panel while preserving column order and panel count.
    // This avoids a nearly full first panel followed by a very sparse last one.
    if (lower <= line_size) while (lower < upper) {
        const middle = lower + (upper - lower) / 2;
        if (printPanelCount(widths, middle, leading) <= wanted) upper = middle else lower = middle + 1;
    };
    const limit = if (lower > line_size) line_size else lower;
    var ends: std.ArrayList(usize) = .empty;
    var used: usize = 0;
    for (widths, 0..) |width, j| {
        const additional = width + (if (used == 0) @as(usize, 0) else gutter);
        if (used > 0 and leading + used + additional > limit) {
            try ends.append(a, j);
            used = width;
        } else used += additional;
    }
    try ends.append(a, widths.len);
    return ends.items;
}

fn printPanelCount(widths: []const usize, limit: usize, leading: usize) usize {
    var count: usize = 1;
    var used: usize = 0;
    for (widths) |width| {
        const additional = width + (if (used == 0) @as(usize, 0) else gutter);
        if (used > 0 and leading + used + additional > limit) {
            count += 1;
            used = width;
        } else used += additional;
    }
    return count;
}

const Column = sas.dataset.Column;

// SAS automatically breaks mixed-case variable names at capitals when a
// formatted column is narrower than its name (SUGI24 p312-24, mixed-case
// names; STAT-TTEST-004 supplies a current SAS 9.4 oracle). Labels and explicit
// SPLIT= retain their own rules. Never split a numeric cell or an unbroken word.
fn capitalHeaderBreak(text: []const u8, i: usize) bool {
    return i > 0 and i < text.len and std.ascii.isLower(text[i - 1]) and std.ascii.isUpper(text[i]);
}
fn capitalHeaderWordWidth(text: []const u8) usize {
    var start: usize = 0;
    var width: usize = 0;
    for (1..text.len + 1) |i| if (i == text.len or capitalHeaderBreak(text, i)) {
        width = @max(width, i - start);
        start = i;
    };
    return width;
}
fn capitalHeaderRows(text: []const u8, width: usize) usize {
    var rows: usize = 1;
    var start: usize = 0;
    var used: usize = 0;
    for (1..text.len + 1) |i| if (i == text.len or capitalHeaderBreak(text, i)) {
        const word = i - start;
        if (used > 0 and used + word > width) { rows += 1; used = word; } else used += word;
        start = i;
    };
    return rows;
}
fn appendCapitalHeader(a: std.mem.Allocator, pieces: *std.ArrayList([]const u8), text: []const u8, width: usize) !void {
    if (text.len <= width or text.len == 0) { try pieces.append(a, text); return; }
    // Balance the minimum number of header lines without inserting/deleting
    // name characters. This keeps a short prefix above a compound suffix.
    const wanted = capitalHeaderRows(text, width);
    var lo = capitalHeaderWordWidth(text);
    var hi = @max(width, lo);
    while (lo < hi) {
        const mid = lo + (hi - lo) / 2;
        if (capitalHeaderRows(text, mid) <= wanted) hi = mid else lo = mid + 1;
    }
    var start: usize = 0;
    var previous: usize = 0;
    for (1..text.len + 1) |i| if (i == text.len or capitalHeaderBreak(text, i)) {
        if (i - start > lo and previous > start) { try pieces.append(a, text[start..previous]); start = previous; }
        previous = i;
    };
    try pieces.append(a, text[start..]);
}

/// STAT-PRINT-001: SAS 9.4 PROC PRINT splits an unformatted column's NAME
/// (numeric or character) when its values are narrower than the name. The
/// rule below reproduces 47 of 47 names probed in real SAS 9.4 runs on invented
/// data plus the SASHELP/SCORE/DISTANCE references: `CigsPerDay` → `Cigs`/
/// `PerDay`, `MomEdLevel` → `Mom`/`Ed`/`Level`, `AaaBbbCccDdd` → `Aaa`/`Bbb`/
/// `CccDdd`, `x_SumWgt` → `x_`/`Sum`/`Wgt`, `Big_Value_Name` → `Big_Value_`/
/// `Name`, `_oracle_by` → `_oracle_`/`by`; `AbCd`, `abc_def`, `ab_cdefgh`,
/// `AGE_WGT`, `HTTPServer` stay whole.
fn autoSplitsHeader(c: Column, opts: PrintOpts) bool {
    if (opts.label or opts.split != null or opts.fmtFor(c) != null) return false;
    return c.name.len > 4 and sasNameBreak(c.name, 0, c.name.len) != null;
}

fn hasCaseBreak(t: []const u8) bool {
    for (1..t.len) |i| if (std.ascii.isLower(t[i - 1]) and std.ascii.isUpper(t[i])) return true;
    return false;
}

/// Break inside `t[lo..hi]` nearest its middle. Names with a lower-to-upper
/// case change break there (ties: leftmost) and after an underscore whose left
/// piece is 1-2 characters (`x_SumWgt`). Names without one break only after an
/// underscore, only when 9+ characters long, with a left piece of 4+ that is
/// not only underscores (ties: rightmost; `mean_of_means` → `mean_of_`/`means`,
/// `max_of_max` → `max_`/`of_max`; `mean_sq`, `n_rows`, `ab_cdefgh` stay whole).
/// ponytail: the length thresholds are fitted to SAS 9.4 probes, not documented.
fn sasNameBreak(t: []const u8, lo: usize, hi: usize) ?usize {
    const cased = hasCaseBreak(t);
    if (!cased and (lo != 0 or hi != t.len or t.len < 9)) return null; // underscore names split once
    var best: ?usize = null;
    var best_d: usize = 0;
    var i = lo + 1;
    while (i < hi) : (i += 1) {
        const left = i - lo;
        const us = t[i - 1] == '_' and t[i] != '_' and std.mem.trim(u8, t[lo..i], "_").len > 0;
        const ok = if (cased)
            (std.ascii.isLower(t[i - 1]) and std.ascii.isUpper(t[i])) or (us and left <= 2)
        else
            us and left >= 4;
        if (!ok) continue;
        const d = if (2 * i > lo + hi) 2 * i - (lo + hi) else (lo + hi) - 2 * i;
        if (best == null or d < best_d or (!cased and d == best_d)) {
            best = i;
            best_d = d;
        }
    }
    return best;
}

/// Split `t[lo..hi]` at its middle break; the lower part is split again when
/// longer than 8, the upper part when at least as long as both the line below
/// it and the values (`vw`, widest rendered cell: `LogVoteRate` over 8-wide
/// values stays `LogVote`/`Rate`, `MomWtGain` over `12345` is `Mom`/`Wt`/`Gain`).
/// ponytail: whether `vw` also guards the lower part is unprobed.
fn appendSasNamePieces(a: std.mem.Allocator, out: *std.ArrayList([]const u8), t: []const u8, lo: usize, hi: usize, vw: usize) !void {
    const k = sasNameBreak(t, lo, hi) orelse return out.append(a, t[lo..hi]);
    var lower: std.ArrayList([]const u8) = .empty;
    if (hi - k > 8) try appendSasNamePieces(a, &lower, t, k, hi, vw) else try lower.append(a, t[k..hi]);
    if (k - lo >= @max(lower.items[0].len, vw)) try appendSasNamePieces(a, out, t, lo, k, vw) else try out.append(a, t[lo..k]);
    try out.appendSlice(a, lower.items);
}

test "STAT-PRINT-001 name splits follow the SAS 9.4 probes" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const cases = [_][2][]const u8{
        .{ "CigsPerDay", "Cigs/PerDay" },           .{ "MomEdLevel", "Mom/Ed/Level" },        .{ "MomWtGain", "Mom/Wt/Gain" },
        .{ "AbcDefGhi", "Abc/DefGhi" },             .{ "AbcdEfGhij", "Abcd/EfGhij" },         .{ "PerDay", "Per/Day" },
        .{ "AaaBbbCccDdd", "Aaa/Bbb/CccDdd" },      .{ "AaBbCcDdEe", "AaBb/CcDdEe" },         .{ "AaaaBbbbCccc", "Aaaa/BbbbCccc" },
        .{ "AaaaaBbCc", "Aaaaa/BbCc" },             .{ "AaBbCcccc", "AaBb/Ccccc" },           .{ "AbCdeFghIjk", "AbCde/FghIjk" },
        .{ "RootMeanSquareTime", "Root/Mean/Square/Time" }, .{ "MeanSquareTime", "Mean/Square/Time" }, .{ "dNearestStation", "d/Nearest/Station" },
        .{ "LongMixedName", "Long/Mixed/Name" },    .{ "AbcdefghijklMn", "Abcdefghijkl/Mn" }, .{ "x_SumWgt", "x_/Sum/Wgt" },
        .{ "Big_Value_Name", "Big_Value_/Name" },   .{ "_oracle_by", "_oracle_/by" },         .{ "aa_bbb_cccc", "aa_bbb_/cccc" },
        .{ "abcd_efghij", "abcd_/efghij" },         .{ "abcdefgh_ij", "abcdefgh_/ij" },       .{ "First_Name", "First_/Name" },
        .{ "CharLongName", "Char/LongName" },       .{ "LastNameX", "Last/NameX" },           .{ "abc_def", "abc_def" },
        .{ "ab_cdefgh", "ab_cdefgh" },              .{ "AGE_WGT", "AGE_WGT" },                .{ "HTTPServer", "HTTPServer" },
        .{ "mean_of_means", "mean_of_/means" },     .{ "max_of_max", "max_/of_max" },         .{ "mean_sq", "mean_sq" },
        .{ "n_rows", "n_rows" },                    .{ "x_Mean", "x_Mean" },                  .{ "oracle_by", "oracle_/by" },
    };
    for (cases) |cs| {
        var list: std.ArrayList([]const u8) = .empty;
        try appendSasNamePieces(a, &list, cs[0], 0, cs[0].len, 1);
        const got = try std.mem.join(a, "/", list.items);
        try std.testing.expectEqualStrings(cs[1], got);
    }
    // value width guards the upper part (SASHELP.VOTE1980 and a SAS probe)
    const vcases = [_]struct { n: []const u8, vw: usize, want: []const u8 }{
        .{ .n = "LogVoteRate", .vw = 8, .want = "LogVote/Rate" },
        .{ .n = "MomWtGain", .vw = 5, .want = "Mom/Wt/Gain" },
        .{ .n = "AaaBbbCccDdd", .vw = 3, .want = "Aaa/Bbb/CccDdd" },
        .{ .n = "dNearestStation", .vw = 7, .want = "d/Nearest/Station" },
    };
    for (vcases) |cs| {
        var list: std.ArrayList([]const u8) = .empty;
        try appendSasNamePieces(a, &list, cs.n, 0, cs.n.len, cs.vw);
        try std.testing.expectEqualStrings(cs.want, try std.mem.join(a, "/", list.items));
    }
}

test "STAT-PRINT-001 which names split at all" {
    const yes = [_][]const u8{ "RunTime", "RestPulse", "SalesQ1Total", "Big_Value_Name", "_oracle_by" };
    const no = [_][]const u8{ "aB", "AbCd", "a_bc", "HTTPServer", "ABC_DEF", "AGE_WGT", "abc_def", "Oxygen", "TOTAL", "n_val", "mx_v", "x_Max" };
    for (yes) |n| try std.testing.expect(autoSplitsHeader(.{ .name = n, .type = .num }, .{}));
    for (no) |n| try std.testing.expect(!autoSplitsHeader(.{ .name = n, .type = .num }, .{}));
    try std.testing.expect(autoSplitsHeader(.{ .name = "FirstName", .type = .char }, .{}));
    try std.testing.expect(!autoSplitsHeader(.{ .name = "RunTime", .type = .num }, .{ .label = true }));
}

/// Header contribution excludes only automatic capital breaks that fit the
/// actual format width. Cell and total widths may still widen the column.
fn headerWidth(c: Column, opts: PrintOpts) usize {
    const h = opts.header(c);
    if (opts.split) |sc| {
        var w: usize = 0;
        var it = std.mem.splitScalar(u8, h, sc);
        while (it.next()) |part| w = @max(w, part.len);
        return w;
    }
    if (!opts.label) if (opts.fmtFor(c)) |fmt| {
        const width = sas.format.parseSpec(fmt).w;
        if (width > 0 and h.len > width) return @max(width, capitalHeaderWordWidth(h));
    };
    return h.len;
}

/// The column-name header block, then a blank line under it. Under SPLIT= the
/// block is one row per header piece: labels break on the split char (the char
/// is consumed), labels without it sit on the bottom row.
fn printHeader(a: std.mem.Allocator, out: *std.ArrayList(u8), cols: []const Column, sidx: []const usize, colw: []const usize, w_obs: usize, opts: PrintOpts) !void {
    // per-column header pieces; one block row per max piece count
    var pieces = try a.alloc([]const []const u8, sidx.len);
    var rows: usize = 1;
    for (sidx, 0..) |cj, k| {
        var list: std.ArrayList([]const u8) = .empty;
        if (opts.split) |sc| {
            var it = std.mem.splitScalar(u8, opts.header(cols[cj]), sc);
            while (it.next()) |p| try list.append(a, p);
        } else if (if (opts.hdr_pieces) |hp| hp[cj] != null else false) {
            try list.appendSlice(a, opts.hdr_pieces.?[cj].?);
        } else if (!opts.label) {
            try appendCapitalHeader(a, &list, opts.header(cols[cj]), colw[k]);
        } else try list.append(a, opts.header(cols[cj]));
        pieces[k] = list.items;
        rows = @max(rows, list.items.len);
    }
    if (opts.obs_vertical) rows = @max(rows, 3);
    var r: usize = 0;
    while (r < rows) : (r += 1) {
        var line: std.ArrayList(u8) = .empty;
        const obs_txt: []const u8 = if (opts.obs_vertical)
            (if (r >= rows - 3) "Obs"[r - (rows - 3) ..][0..1] else "")
        else if (r == rows - 1) "Obs" else "";
        if (!opts.noobs) {
            if (sas_print_layout) {
                try sasField(a, &line, obs_txt, w_obs, SasCol.obs(opts).headLead(w_obs, obs_txt.len), true);
            } else try cell(a, &line, obs_txt, w_obs, .right, true);
        }
        for (sidx, 0..) |cj, k| {
            const j: Just = if (cols[cj].type == .char) .left else .right;
            const pk = pieces[k];
            // this column's piece on row r (bottom-aligned), "" above it
            const txt = if (r >= rows - pk.len) pk[r - (rows - pk.len)] else "";
            if (sas_print_layout) {
                try sasField(a, &line, txt, colw[k], SasCol.of(opts, cols[cj], cj).headLead(colw[k], txt.len), opts.noobs and k == 0);
            } else try cell(a, &line, txt, colw[k], j, opts.noobs and k == 0);
        }
        try flushLine(a, out, &line);
    }
    try out.append(a, '\n');
}

/// The Obs-column value for printed row `r`: the row's physical source
/// observation number when the input was subset (BUG-printobsnum), else `r`+1.
fn obsNum(srcobs: ?[]const usize, r: usize) usize {
    return if (srcobs) |l| l[r] else r + 1;
}

/// One data row: `Obs` (the source obs number) then the selected cells.
fn printDataRow(a: std.mem.Allocator, out: *std.ArrayList(u8), ds: *sas.dataset.Dataset, r: usize, srcobs: ?[]const usize, cols: []const Column, sidx: []const usize, colw: []const usize, w_obs: usize, opts: PrintOpts) !void {
    var line: std.ArrayList(u8) = .empty;
    const rv = ds.row(r);
    if (!opts.noobs) {
        const on = try std.fmt.allocPrint(a, "{d}", .{obsNum(srcobs, r)});
        if (sas_print_layout) {
            try sasField(a, &line, on, w_obs, SasCol.obs(opts).valueLead(w_obs, on.len), true);
        } else try cell(a, &line, on, w_obs, .right, true);
    }
    for (sidx, 0..) |cj, k| {
        const j: Just = if (cols[cj].type == .char) .left else .right;
        const txt = try opts.cellFor(a, rv[cj], cols, cj);
        if (sas_print_layout) {
            try sasField(a, &line, txt, colw[k], SasCol.of(opts, cols[cj], cj).valueLead(colw[k], txt.len), opts.noobs and k == 0);
        } else try cell(a, &line, txt, colw[k], j, opts.noobs and k == 0);
    }
    try flushLine(a, out, &line);
}

/// The `====` underline then the totals row, for the summed columns.
fn printTotalsRow(a: std.mem.Allocator, out: *std.ArrayList(u8), totals: []const ?f64, cols: []const Column, sidx: []const usize, colw: []const usize, w_obs: usize, opts: PrintOpts) !void {
    var line: std.ArrayList(u8) = .empty;
    if (!opts.noobs) try pad(a, &line, w_obs);
    for (sidx, 0..) |_, k| {
        if (!(opts.noobs and k == 0)) try pad(a, &line, gutter);
        if (totals[k] != null) try repeat(a, &line, '=', colw[k]) else try pad(a, &line, colw[k]);
    }
    try flushLine(a, out, &line);
    line.clearRetainingCapacity();
    if (!opts.noobs) try pad(a, &line, w_obs);
    for (sidx, 0..) |cj, k| {
        if (!(opts.noobs and k == 0)) try pad(a, &line, gutter);
        if (totals[k]) |tot| {
            const txt = try opts.cellFor(a, .{ .num = tot }, cols, cj);
            if (sas_print_layout) {
                try sasField(a, &line, txt, colw[k], SasCol.of(opts, cols[cj], cj).valueLead(colw[k], txt.len), true);
            } else try cellText(a, &line, txt, colw[k], .right);
        } else try pad(a, &line, colw[k]);
    }
    try flushLine(a, out, &line);
}

/// Where a BY subtotal block puts its label: the Obs column (label_k null
/// with Obs shown) or printed column label_k; the first n_id columns are ID.
const SumPlace = struct { label_k: ?usize, n_id: usize };

/// A rule line under a BY subtotal block: `ch` under every summed column;
/// with `mark_label`, also under the label column (Obs or label_k) and, for
/// the `-` rule, under every ID column.
fn printSumRule(a: std.mem.Allocator, out: *std.ArrayList(u8), ch: u8, mark_label: bool, totals: []const ?f64, sidx: []const usize, colw: []const usize, w_obs: usize, opts: PrintOpts, place: SumPlace) !void {
    var line: std.ArrayList(u8) = .empty;
    if (!opts.noobs) {
        if (mark_label) try repeat(a, &line, ch, w_obs) else try pad(a, &line, w_obs);
    }
    for (sidx, 0..) |_, k| {
        if (!(opts.noobs and k == 0)) try pad(a, &line, gutter);
        const is_label = if (place.label_k) |lk| lk == k else false;
        const marked = totals[k] != null or (mark_label and (is_label or (ch == '-' and k < place.n_id)));
        if (marked) try repeat(a, &line, ch, colw[k]) else try pad(a, &line, colw[k]);
    }
    try flushLine(a, out, &line);
}

/// One BY subtotal / grand total line: `label` in the label column (Obs and
/// numeric columns right-justified, character columns left), then the totals.
fn printSumLine(a: std.mem.Allocator, out: *std.ArrayList(u8), label: []const u8, tot: []const ?f64, cols: []const Column, sidx: []const usize, colw: []const usize, w_obs: usize, opts: PrintOpts, place: SumPlace) !void {
    var line: std.ArrayList(u8) = .empty;
    if (!opts.noobs) {
        if (sas_print_layout) {
            try sasField(a, &line, label, w_obs, SasCol.obs(opts).labelLead(w_obs, label.len), true);
        } else try cellText(a, &line, label, w_obs, .right);
    }
    for (sidx, 0..) |cj, k| {
        if (!(opts.noobs and k == 0)) try pad(a, &line, gutter);
        if (tot[k]) |v| {
            const txt = try opts.cellFor(a, .{ .num = v }, cols, cj);
            if (sas_print_layout) {
                try sasField(a, &line, txt, colw[k], SasCol.of(opts, cols[cj], cj).valueLead(colw[k], txt.len), true);
            } else try cellText(a, &line, txt, colw[k], .right);
        } else if (if (place.label_k) |lk| lk == k else false) {
            if (sas_print_layout) {
                try sasField(a, &line, label, colw[k], SasCol.of(opts, cols[cj], cj).labelLead(colw[k], label.len), true);
            } else try cellText(a, &line, label, colw[k], if (cols[cj].type == .char) .left else .right);
        } else try pad(a, &line, colw[k]);
    }
    try flushLine(a, out, &line);
}

/// The BY-group section header: `var=value …` from `row`, then a blank line.
fn printByLine(a: std.mem.Allocator, out: *std.ArrayList(u8), ds: *sas.dataset.Dataset, row: usize, cols: []const Column, bcols: []const usize, opts: PrintOpts) !void {
    if (sas.io.global_nobyline) return; // `options nobyline;` (BUG-optionsstmtswallow)
    var line: std.ArrayList(u8) = .empty;
    for (bcols, 0..) |bj, k| {
        if (k > 0) try line.append(a, ' ');
        // The BY line names a variable by its label (LABEL statement first),
        // as SUMLABEL does (procedures guide, PRINT Example 6).
        try line.appendSlice(a, (PrintOpts{ .sumlabel = true, .lbl_names = opts.lbl_names, .lbl_texts = opts.lbl_texts }).sumLabelOf(cols[bj]));
        try line.append(a, '=');
        try line.appendSlice(a, try fmtCell(a, ds.row(row)[bj], opts.fmtFor(cols[bj])));
    }
    try flushLine(a, out, &line);
    try out.append(a, '\n');
}

/// Do rows `i` and `j` share every BY-column value? (char blank-padded).
fn byRowsEqual(ds: *sas.dataset.Dataset, i: usize, j: usize, bcols: []const usize) bool {
    for (bcols) |bj| {
        const va = ds.row(i)[bj];
        const vb = ds.row(j)[bj];
        const eq = switch (va) {
            .num => |x| vb == .num and (vb.num == x or (std.math.isNan(x) and std.math.isNan(vb.num))),
            .str => |s| vb == .str and std.mem.eql(u8, std.mem.trimEnd(u8, s, " "), std.mem.trimEnd(u8, vb.str, " ")),
        };
        if (!eq) return false;
    }
    return true;
}

/// BUG-sortseq-byverify: the print-side BY verify's character arm under
/// `options sortseq=linguistic;` — the SAME ASCII case-fold as proc.zig's
/// cmpStrLing (the collation the sort used), over the trimmed strings this
/// twin already compares. Allocation-free: fold per byte, pad with ' ' like
/// cmpStr so a prefix orders below its extension.
fn cmpStrLingTrim(a: []const u8, b: []const u8) std.math.Order {
    const n = @max(a.len, b.len);
    var i: usize = 0;
    while (i < n) : (i += 1) {
        const ca = std.ascii.toLower(if (i < a.len) a[i] else ' ');
        const cb = std.ascii.toLower(if (i < b.len) b[i] else ' ');
        if (ca != cb) return std.math.order(ca, cb);
    }
    return .eq;
}

/// The BY-key index where row `i`'s key steps BACKWARD from row `j`'s in the
/// BY-specified order — ascending per key, inverted under BY DESCENDING
/// (GAP-procbydescending; proc.byOrderViolation's twin, so PRINT and the
/// proc.zig PROCs apply the same rule) — else null. Equal keys continue.
/// (Storage order: missing lowest, char trimmed, binary.)
///
/// BUG-sortseq-byverify: when PROC SORT records SORTSEQ=LINGUISTIC (or, for
/// unknown/manual order, the system option is currently LINGUISTIC) the character
/// arm compares with the collation the sort used (Language Reference:
/// Concepts printed p.533 Note: "The BY statement honors the linguistic
/// collation of sorted data when you use the SORT procedure with the
/// SORTSEQ=LINGUISTIC option."), not the byte order that reads a
/// linguistically sorted dataset (apple Banana Zebra) as "not sorted in
/// ascending sequence" and — via BUG-errhalt — kills every later step of a
/// valid program. Grouping (byRowsEqual) stays byte-exact: two distinct-case
/// groups (A vs a) stay separate sections; the fold is the ORDER check only.
fn byRowOrderViolation(ds: *sas.dataset.Dataset, i: usize, j: usize, bcols: []const usize, descs: []const bool) ?usize {
    const ling = ds.sortseq_linguistic orelse sas.io.global_sortseq_linguistic;
    for (bcols, 0..) |bj, k| {
        const desc = k < descs.len and descs[k];
        const va = ds.row(i)[bj];
        const vb = ds.row(j)[bj];
        switch (va) {
            .num => |x| {
                const y = vb.num;
                const lt = if (std.math.isNan(x)) !std.math.isNan(y) else (!std.math.isNan(y) and x < y); // missing lowest
                const gt = if (std.math.isNan(y)) !std.math.isNan(x) else (!std.math.isNan(x) and x > y);
                if (lt) return if (desc) null else k;
                if (gt) return if (desc) k else null;
            },
            .str => |s| {
                const sa = std.mem.trimEnd(u8, s, " ");
                const sb = std.mem.trimEnd(u8, vb.str, " ");
                const ord = if (ling) // BUG-sortseq-byverify
                    cmpStrLingTrim(sa, sb)
                else
                    std.mem.order(u8, sa, sb);
                switch (ord) {
                    .lt => return if (desc) null else k,
                    .gt => return if (desc) k else null,
                    .eq => {},
                }
            },
        }
    }
    return null;
}

/// Per-column totals of the summed columns over rows `[start, end)`.
fn rangeTotals(a: std.mem.Allocator, ds: *sas.dataset.Dataset, cols: []const Column, sidx: []const usize, sums: []const []const u8, start: usize, end: usize) ![]?f64 {
    const t = try a.alloc(?f64, sidx.len);
    for (t) |*x| x.* = null;
    for (sidx, 0..) |cj, k| for (sums) |sn| if (eqi(cols[cj].name, sn)) {
        var acc: f64 = 0;
        var r = start;
        while (r < end) : (r += 1) switch (ds.row(r)[cj]) {
            .num => |x| if (std.math.isFinite(x)) {
                acc += x;
            },
            .str => {},
        };
        t[k] = acc;
        break;
    };
    return t;
}

fn cell(a: std.mem.Allocator, line: *std.ArrayList(u8), text: []const u8, width: usize, j: Just, first: bool) !void {
    if (!first) try pad(a, line, gutter);
    try cellText(a, line, text, width, j);
}

fn cellText(a: std.mem.Allocator, line: *std.ArrayList(u8), text: []const u8, width: usize, j: Just) !void {
    const p = width -| text.len;
    if (j == .right) {
        try pad(a, line, p);
        try line.appendSlice(a, text);
    } else {
        try line.appendSlice(a, text);
        try pad(a, line, p);
    }
}

fn pad(a: std.mem.Allocator, line: *std.ArrayList(u8), n: usize) !void {
    for (0..n) |_| try line.append(a, ' ');
}

fn repeat(a: std.mem.Allocator, line: *std.ArrayList(u8), ch: u8, n: usize) !void {
    for (0..n) |_| try line.append(a, ch);
}

/// Append `line` with trailing blanks trimmed (a left-justified last column
/// would otherwise pad to the right edge) and a newline.
fn flushLine(a: std.mem.Allocator, out: *std.ArrayList(u8), line: *std.ArrayList(u8)) !void {
    try out.appendSlice(a, std.mem.trimEnd(u8, line.items, " "));
    try out.append(a, '\n');
}

/// Render a cell: apply the column's `format` (F1) when it has one, else the
/// compact default.
fn fmtCell(a: std.mem.Allocator, v: sas.Value, fmt: ?[]const u8) ![]const u8 {
    if (fmt) |spec| {
        const text = try sas.format.apply(a, v, spec);
        // PROC PRINT sizes a width-less BEST. column to the values, not to
        // BEST12.'s 12 columns (SAS 9.4: `format x best.;` of 1234.5678
        // prints a 9-wide column, `best12.` a 12-wide one), so the padding
        // a PUT statement writes is dropped here (BUG-bestwidthless).
        const sp = sas.format.parseSpec(spec);
        if (!sp.is_char and sp.w == 0 and std.ascii.eqlIgnoreCase(sp.name, "best"))
            return std.mem.trimStart(u8, text, " ");
        return text;
    }
    return fmtValue(a, v);
}

/// A value as SAS renders it: character verbatim, numeric through the ONE shared
/// BEST12. renderer (`format.bestNum`) — the same path `put` and `||` use — so a
/// computed value like `0.1+0.2` prints `0.3`, not the raw f64. (BUG-bestfmt: the
/// old per-callsite `{d}` here leaked full f64 precision into PROC PRINT.)
fn fmtValue(a: std.mem.Allocator, v: sas.Value) ![]const u8 {
    return switch (v) {
        .str => |s| s,
        // bestNum writes a missing as the MISSING= char or its special letter.
        .num => |x| try sas.format.bestNum(a, x),
    };
}

/// Ensure a token slice ends in `.eof` so the parser can peek past the end.
fn withEof(a: std.mem.Allocator, toks: []const Token) ![]Token {
    if (toks.len > 0 and toks[toks.len - 1].tag == .eof) return @constCast(toks);
    const out = try a.alloc(Token, toks.len + 1);
    @memcpy(out[0..toks.len], toks);
    out[toks.len] = .{ .tag = .eof };
    return out;
}

/// A bare keyword on the PROC statement (a name before the first `;`).
fn procHasKw(toks: []const Token, kw: []const u8) bool {
    for (toks[2..]) |tk| {
        if (tk.tag == .semicolon) break;
        if (tk.tag == .name and eqi(tk.text, kw)) return true;
    }
    return false;
}

/// Whether a step contains a statement led by `kw` (the word after a `;`).
fn procHasStmt(toks: []const Token, kw: []const u8) bool {
    for (toks[0 .. toks.len -| 1], 0..) |tk, k| {
        if (tk.tag == .semicolon and toks[k + 1].tag == .name and eqi(toks[k + 1].text, kw)) return true;
    }
    return false;
}

fn eqi(x: []const u8, y: []const u8) bool {
    return std.ascii.eqlIgnoreCase(x, y);
}

/// GAP-gapsexitingone §5d — the closed documented sets behind the LIBNAME/
/// FILENAME/SORTSEQ catch-all splits: membership = documented valid SAS 9.4
/// opensas does not implement → the gap arm (rc 2); anything else = typo →
/// rc 1. Kept deliberately short: an exotic-but-valid name degrades to rc 1,
/// never a false rc 2.
fn isDocLibEngine(eng: []const u8) bool {
    // Base-product engines the Statements Ref names (the parseLibnames comment
    // cites p.221 for the stubs). SAS/ACCESS engines (ORACLE, …) are absent on
    // purpose — an unlicensed real SAS rejects those too, so they stay on the
    // rc-1 "cannot be found" arm.
    // BUG-rcsplitmembership F5: the VERSIONED base engines were missing. QA
    // flagged them as an open question because the Statements Ref's LIBNAME
    // section is a "has moved to SAS Global Statements" stub with no
    // engine-name value list — true, but the Procedures Guide settles it in two
    // places. (1) A worked LIBNAME statement uses V8 as the engine-name:
    // "libname MyLib v8 'source-library-pathname' shortfileext;" — printed
    // p.1577 (`=== pdf 1626 ===`), PROC MIGRATE, migrating a short-extension
    // library. (2) Overview: MIGRATE Procedure, printed p.1566 (`=== pdf 1615
    // ===`): "The migration must occur within the same engine family. For
    // example, V6, V7, or V8 can migrate to V9, but V6TAPE must migrate to
    // V9TAPE." — six engine names, of which V9 is already honoured as the BASE
    // alias, leaving the five below. Real SAS 9.4 FINDS all of them; opensas
    // implements only the V9/BASE on-disk format, so they are gaps (rc 2), not
    // "cannot be found" (rc 1).
    const list = [_][]const u8{ "json", "xml", "xmlv2", "xml92", "spde", "cvp", "jmp", "webdav", "v6", "v7", "v8", "v6tape", "v9tape" };
    for (list) |x| if (eqi(eng, x)) return true;
    return false;
}

fn isDocFilenameDevice(d: []const u8) bool {
    // BUG-rcsplitmembership F3 — RE-DERIVED IN FULL from the two enumerations
    // in the Statements reference, which the first cut of this list did
    // not read to the end (twelve documented names were missing, so real SAS
    // programs got rc 1 "fix your SAS"):
    //   (a) the `device-type` dictionary entries, printed pp.87-90 (FILE
    //       statement, `=== pdf 98-101 ===`) and printed pp.124-127 (INFILE
    //       statement, `=== pdf 135-138 ===`): ACTIVEMQ CATALOG CLIPBOARD DISK
    //       DUMMY FTP GTERM HADOOP JMS PIPE PLOTTER PRINTER SFTP SOCKET TAPE
    //       TERMINAL UPRINTER URL WEBDAV.
    //   (b) the FILENAME access-method sections, printed pp.108-111
    //       (`=== pdf 119-122 ===`): AZURE CATALOG CLIPBOARD DATAURL EMAIL
    //       (SMTP) FILESRVC FTP HADOOP S3 SFTP SOCKET URL WEBDAV ZIP.
    // DISK is honoured at the call site, so it is absent here on purpose.
    // TEMP and DDE appear in NEITHER enumeration — in fact in none of the eight
    // extracted volumes — but they are kept: they are real device types
    // documented in SAS Global Statements / the host companions (this volume's
    // FILENAME section is a "has moved to SAS Global Statements" stub, and both
    // device-type lists close with "Values in addition to the ones listed here
    // might be available in some operating environments").  Keeping a
    // possibly-real name on the gap arm costs a spurious "file an opensas
    // issue"; dropping it would cost a real SAS program a bogus rc 1, which is
    // the failure this ticket exists to remove.  D-018: rc-1 removals are made only
    // where the doc EXCLUDES the value outright (checked for maintenance release, D-015).
    const list = [_][]const u8{
        "activemq", "catalog", "clipboard", "dummy",    "ftp",      "gterm", "hadoop",
        "jms",      "pipe",    "plotter",   "printer",  "sftp",     "socket", "tape",
        "terminal", "uprinter", "url",      "webdav",   "azure",    "dataurl", "email",
        "filesrvc", "s3",      "zip",       "temp",     "dde",
    };
    for (list) |x| if (eqi(d, x)) return true;
    return false;
}

fn isDocRecfm(v: []const u8) bool {
    // Documented record forms (V is honoured, inert, at the call site).
    const list = [_][]const u8{ "f", "n", "p", "vb", "vs", "vbs", "u", "d" };
    for (list) |x| if (eqi(v, x)) return true;
    return false;
}

fn isUnimplSortseq(v: []const u8) bool {
    // BUG-rcsplitmembership F4 — RE-DERIVED IN FULL from the one sentence that
    // enumerates them, Base SAS 9.4 Procedures Guide printed p.2410
    // (`=== pdf 2459 ===`), SORTSEQ=collating-sequence: "specifies one of the
    // PROC SORT statement collating-sequence-options (ASCII, DANISH, EBCDIC,
    // FINNISH, NORWEGIAN, REVERSE, SWEDISH) or a translation table … Translation
    // tables provided by SAS are: ASCII, DANISH, EBCDIC, FINNISH, ITALIAN,
    // NORWEGIAN, POLISH, REVERSE, SPANISH, and SWEDISH."  The union of the two
    // lists is the ten below; the previous enumeration held five of them, so
    // ITALIAN/POLISH/SPANISH/REVERSE were called typos (rc 1) though real SAS
    // runs them.  ASCII is the tenth and is deliberately NOT here: it is
    // opensas's actual collation, honoured at the call site (rc 0) — a
    // supported value, not a gap.  LINGUISTIC is likewise absent on purpose:
    // p.2415 excludes it from the SYSTEM option outright (F2), so it belongs on
    // the rc-1 typo arm, not here.
    const list = [_][]const u8{ "ebcdic", "danish", "finnish", "norwegian", "swedish", "italian", "polish", "spanish", "reverse" };
    for (list) |x| if (eqi(v, x)) return true;
    return false;
}

/// Index of the column named `name` (case-insensitive), or null. Used by PROC
/// PRINT var/id/sum resolution so a typo fails loud (F3) instead of dropping data.
fn resolveCol(cols: []const Column, name: []const u8) ?usize {
    for (cols, 0..) |c, j| if (eqi(c.name, name)) return j;
    return null;
}

/// Is `name` (case-insensitively) one of `names`?
fn nameIn(names: []const []const u8, name: []const u8) bool {
    for (names) |n| if (eqi(n, name)) return true;
    return false;
}

fn containsIdx(list: []const usize, x: usize) bool {
    for (list) |v| if (v == x) return true;
    return false;
}

/// F3 helper: report a user ERROR (rc=1 — "fix your SAS", not an opensas gap) for
/// a PROC PRINT var/id naming no column. `ERROR: Variable X not found.` (SAS
/// uppercases the name). Returns void so callers `return varNotFound(...)`.
fn varNotFound(a: std.mem.Allocator, diags: *sas.diag.Diagnostics, name: []const u8) void {
    userErr(diags, "Variable {s} not found.", .{std.ascii.allocUpperString(a, name) catch name});
}

/// `pos` sits on a `(`; return the tokens inside the balanced parens and leave
/// `pos` just past the matching `)`.
fn skipParens(toks: []const Token, pos: *usize) []const Token {
    const start = pos.* + 1;
    var depth: usize = 0;
    while (pos.* < toks.len) : (pos.* += 1) {
        if (toks[pos.*].tag == .lparen) depth += 1;
        if (toks[pos.*].tag == .rparen) {
            depth -= 1;
            if (depth == 0) {
                pos.* += 1;
                return toks[start .. pos.* - 1];
            }
        }
    }
    return toks[start..pos.*];
}

// ── tests ──────────────────────────────────────────────────────────────────

/// DEC-abortrcvsD009: the exit code a CLI run WOULD produce. Tests pin the RC,
/// not just the message — asserting the message alone passes with the wrong rc,
/// which is the entire bug class here. In-process and captured; nothing is
/// spawned (D-003). Call `resetRcSignals` first: the signals are process-globals
/// shared across tests.
/// BUG-wasmignoresabortrc: this is now a thin alias for the REAL `processExitCode`
/// rather than a third open-coding of the same expression — a copy that omitted
/// the ABORT override is exactly what shipped on the wasm surface, and a test
/// helper that re-derives the answer cannot catch that.
fn testRc(diags: *const sas.diag.Diagnostics) u8 {
    return processExitCode(diags);
}

fn resetRcSignals() void {
    g_failed = false;
    g_test_last_err = "";
    sas.format.g_fmt_error = false;
    sas.exec.g_abort_rc = null; // D-009 ABORT override; interpret clears it too
    sas.pdv.setValidVarName(.v7);
    sas.diag.resetGap(); // (interpret resets this too; explicit so testRc is honest before a run)
}

/// GAP-gapsexitingone §5d: run `src` with fresh rc signals; return the D-009 rc
/// the CLI would produce and the rendered log via `log`. Lets an rc pin sit on
/// one line per case, so the typo arm and the gap arm of a split are BOTH
/// asserted instead of the message standing in for the rc (audit §6/I1).
fn rcOf(a: std.mem.Allocator, out: *std.ArrayList(u8), src: []const u8, log: *[]const u8) !u8 {
    resetRcSignals();
    out.clearRetainingCapacity();
    var d = sas.diag.Diagnostics.init(a);
    interpret(a, out, &d, src, null) catch |e| {
        // Same contract as runFile: a propagated lex/parse/exec error already
        // recorded a located diagnostic (diags.fail) — the rc below reads the
        // recorded signals. Only an UNRECORDED error (OOM) is worth throwing.
        // (Whether fail's error propagates at all depends on the statement
        // landing in interleaveStep's swallowed flush vs the trailing
        // remainder — the CLI catches either way, so the pin must too.)
        if (!d.hasErrors()) return e;
    };
    log.* = try d.render();
    return testRc(&d);
}

/// Same as `rcOf`, but with a filesystem for LIBNAME round-trip tests.
fn rcOfIo(a: std.mem.Allocator, out: *std.ArrayList(u8), src: []const u8, log: *[]const u8, io_: Io) !u8 {
    resetRcSignals();
    out.clearRetainingCapacity();
    var d = sas.diag.Diagnostics.init(a);
    interpret(a, out, &d, src, io_) catch |e| {
        if (!d.hasErrors()) return e;
    };
    log.* = try d.render();
    return testRc(&d);
}

test "GAP-mprint-loglines: macro trace options emit plain lines through NONOTES and honor NO toggles" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var out: std.ArrayList(u8) = .empty;
    var log: []const u8 = "";
    const src =
        "options nonotes mprint symbolgen mlogic;\n" ++
        "%let name=alpha;\n" ++
        "%macro inner(x); %let y=&x; put \"inner=&y\"; %mend;\n" ++
        "%macro outer(x); data _null_; %inner(&x) run; %mend;\n" ++
        "%outer(&name)\n" ++
        "options nomprint nosymbolgen nomlogic;\n" ++
        "%outer(beta)\n";
    try std.testing.expectEqual(@as(u8, 0), try rcOf(a, &out, src, &log));
    try std.testing.expectEqualStrings("", out.items); // PUT goes to the log
    try std.testing.expectEqualStrings(
        "MLOGIC(OUTER):  Beginning execution.\n" ++
            "SYMBOLGEN:  Macro variable NAME resolves to alpha\n" ++
            "MLOGIC(OUTER):  Parameter X has value alpha\n" ++
            "MPRINT(OUTER):   data _null_;\n" ++
            "MLOGIC(INNER):  Beginning execution.\n" ++
            "SYMBOLGEN:  Macro variable X resolves to alpha\n" ++
            "MLOGIC(INNER):  Parameter X has value alpha\n" ++
            "MLOGIC(INNER):  %LET (variable name is Y)\n" ++
            "SYMBOLGEN:  Macro variable X resolves to alpha\n" ++
            "SYMBOLGEN:  Macro variable Y resolves to alpha\n" ++
            "MPRINT(INNER):   put \"inner=alpha\";\n" ++
            "MLOGIC(INNER):  Ending execution.\n" ++
            "MPRINT(OUTER):   run;\n" ++
            "inner=alpha\n" ++
            "MLOGIC(OUTER):  Ending execution.\n" ++
            "inner=beta\n",
        log,
    );
    try std.testing.expectEqual(@as(u8, 0), try rcOf(a, &out,
        "options mprint nonotes;\n" ++
            "%macro m; data _null_; /* comment; inside */ put 'left;right'; run; %mend;\n" ++
            "%m\n", &log));
    try std.testing.expectEqualStrings("", out.items);
    try std.testing.expectEqualStrings(
        "MPRINT(M):   data _null_;\n" ++
            "MPRINT(M):   put 'left;right';\n" ++
            "MPRINT(M):   run;\n" ++
            "left;right\n",
        log,
    );
    try std.testing.expectEqual(@as(u8, 0), try rcOf(a, &out,
        "options nonotes mlogic;\n" ++
            "%macro choose(x); data _null_; %if &x > 0 %then put \"yes\"; %else put \"no\"; run; %mend;\n" ++
            "%choose(1) %choose(0)\n", &log));
    try std.testing.expect(std.mem.indexOf(u8, log, "\nyes.\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, log, "\nno.\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, log, "MLOGIC(CHOOSE):  %IF condition &x > 0 is TRUE\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, log, "MLOGIC(CHOOSE):  %IF condition &x > 0 is FALSE\n") != null);
}

test "BUG-mprintfragmenddrop: MPRINT flushes a pending fragment at macro end" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var out: std.ArrayList(u8) = .empty;
    var log: []const u8 = "";
    const src =
        "options mprint nonotes;\n" ++
        "data src; x=1; run;\n" ++
        "%macro a; data t; set %mend;\n" ++
        "%macro b; src; run; %mend;\n" ++
        "%a %b\n";
    try std.testing.expectEqual(@as(u8, 0), try rcOf(a, &out, src, &log));
    try std.testing.expectEqualStrings(
        "MPRINT(A):   data t;\n" ++
            "MPRINT(A):   set\n" ++
            "MPRINT(B):   src;\n" ++
            "MPRINT(B):   run;\n",
        log,
    );
}

test "BUG-mprintfragnestedmend: nested macro flushes its MPRINT fragment before MLOGIC end" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var out: std.ArrayList(u8) = .empty;
    var log: []const u8 = "";
    const src =
        "options nonotes mprint mlogic;\n" ++
        "%macro inner; put %mend;\n" ++
        "%macro outer; data _null_; %inner \"hi\"; run; %mend;\n" ++
        "%outer\n";
    try std.testing.expectEqual(@as(u8, 0), try rcOf(a, &out, src, &log));
    try std.testing.expectEqualStrings("", out.items);
    try std.testing.expectEqualStrings(
        "MLOGIC(OUTER):  Beginning execution.\n" ++
            "MPRINT(OUTER):   data _null_;\n" ++
            "MLOGIC(INNER):  Beginning execution.\n" ++
            "MPRINT(INNER):   put\n" ++
            "MLOGIC(INNER):  Ending execution.\n" ++
            "MPRINT(OUTER):   \"hi\";\n" ++
            "MPRINT(OUTER):   run;\n" ++
            "hi\n" ++
            "MLOGIC(OUTER):  Ending execution.\n",
        log,
    );
}

// BUG-mprintfragownerwrong — MPRINT attributes each line to the macro that
// GENERATED the text, not to whichever macro happens to be returning when the
// pending fragment is flushed. Every expectation below is a byte-for-byte copy of
// a real SAS 9.4 log; the probe name is on each test.
// These pin the OWNER only; see `mprintBoundary` in macro.zig for the break-column
// divergence that stays accepted.

test "BUG-mprintfragownerwrong: a text-less callee does not steal the caller's fragment" {
    // oracle probe `mnoop`: %noop generates nothing, so `set` stays OUTER's.
    // Was: MPRINT(NOOP):   set
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var out: std.ArrayList(u8) = .empty;
    var log: []const u8 = "";
    const src =
        "options mprint nonotes;\n" ++
        "data src; x=1; run;\n" ++
        "%macro noop; %mend;\n" ++
        "%macro outer; data t; set %noop src; run; %mend;\n" ++
        "%outer\n";
    try std.testing.expectEqual(@as(u8, 0), try rcOf(a, &out, src, &log));
    try std.testing.expectEqualStrings(
        "MPRINT(OUTER):   data t;\n" ++
            "MPRINT(OUTER):   set\n" ++
            "MPRINT(OUTER):   src;\n" ++
            "MPRINT(OUTER):   run;\n",
        log,
    );
}

test "BUG-mprintfragownerwrong: a %let-only silent macro does not steal the fragment" {
    // oracle probe `mlet`: a macro that executes macro language but emits no text
    // is the same shape as %noop. Was: MPRINT(SILENT):   set
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var out: std.ArrayList(u8) = .empty;
    var log: []const u8 = "";
    const src =
        "options mprint nonotes;\n" ++
        "data src; x=1; run;\n" ++
        "%macro silent; %let q=1; %mend;\n" ++
        "%macro outer; data t; set %silent src; run; %mend;\n" ++
        "%outer\n";
    try std.testing.expectEqual(@as(u8, 0), try rcOf(a, &out, src, &log));
    try std.testing.expectEqualStrings(
        "MPRINT(OUTER):   data t;\n" ++
            "MPRINT(OUTER):   set\n" ++
            "MPRINT(OUTER):   src;\n" ++
            "MPRINT(OUTER):   run;\n",
        log,
    );
}

test "BUG-mprintfragownerwrong: a statement split across a callee splits its MPRINT line" {
    // oracle probe `mordlogic` — THE discriminating shape: the callee DOES emit
    // text, so entry must flush the caller's half under the caller before the
    // callee's own line. Was one merged line: MPRINT(INNER):   set  src;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var out: std.ArrayList(u8) = .empty;
    var log: []const u8 = "";
    const src =
        "options nonotes mprint mlogic;\n" ++
        "data src; x=1; run;\n" ++
        "%macro inner; src; %mend;\n" ++
        "%macro outer; data t; set %inner run; %mend;\n" ++
        "%outer\n";
    try std.testing.expectEqual(@as(u8, 0), try rcOf(a, &out, src, &log));
    try std.testing.expectEqualStrings(
        "MLOGIC(OUTER):  Beginning execution.\n" ++
            "MPRINT(OUTER):   data t;\n" ++
            "MPRINT(OUTER):   set\n" ++
            "MLOGIC(INNER):  Beginning execution.\n" ++
            "MPRINT(INNER):   src;\n" ++
            "MLOGIC(INNER):  Ending execution.\n" ++
            "MPRINT(OUTER):   run;\n" ++
            "MLOGIC(OUTER):  Ending execution.\n",
        log,
    );
}

test "BUG-mprintfragownerwrong: a macro boundary inside a literal does not sever it" {
    // oracle probe `mquote`: real SAS never splits a string across a boundary
    // (`MPRINT(Q1):   put` / `MPRINT(Q1):   "x  y";`). opensas keeps the literal
    // whole on ONE line — the break column differs, the literal does not. Was
    // worse than either: `MPRINT(NOOP):   put "x` then a reset mprint_quote
    // mis-terminated the rest, joining `y"; run;` into a single bogus line.
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var out: std.ArrayList(u8) = .empty;
    var log: []const u8 = "";
    const src =
        "options nonotes mprint;\n" ++
        "%macro noop; %mend;\n" ++
        "%macro q1; data _null_; put \"x %noop y\"; run; %mend;\n" ++
        "%q1\n";
    try std.testing.expectEqual(@as(u8, 0), try rcOf(a, &out, src, &log));
    try std.testing.expectEqualStrings("", out.items);
    try std.testing.expectEqualStrings(
        "MPRINT(Q1):   data _null_;\n" ++
            "MPRINT(Q1):   put \"x  y\";\n" ++
            "MPRINT(Q1):   run;\n" ++
            "x  y\n",
        log,
    );
}

/// `expectRun` for what PUT writes to the log (stderr) with nothing else said.
fn expectPutLog(src: []const u8, want: []const u8) !void {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var diags = sas.diag.Diagnostics.init(a);
    var out: std.ArrayList(u8) = .empty;
    try interpret(a, &out, &diags, src, null);
    try std.testing.expectEqualStrings("", out.items);
    try std.testing.expectEqualStrings(want, try diags.render());
}

/// `expectRun` for a program that writes both a listing (stdout) and PUT lines
/// (the log, stderr).
fn expectListingLog(src: []const u8, want_listing: []const u8, want_log: []const u8) !void {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var diags = sas.diag.Diagnostics.init(a);
    var out: std.ArrayList(u8) = .empty;
    try interpret(a, &out, &diags, src, null);
    try std.testing.expectEqualStrings(want_listing, out.items);
    try std.testing.expectEqualStrings(want_log, try diags.render());
}

test "GH#79: PUT writes to the log in step with its messages; FILE PRINT writes the listing" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var diags = sas.diag.Diagnostics.init(a);
    var out: std.ArrayList(u8) = .empty;
    try interpret(a, &out, &diags, "data _null_;\n" ++
        "  put 'one';\n" ++
        "  x=input('z', 8.);\n" ++
        "  file print;\n" ++
        "  put 'listed';\n" ++
        "  putlog 'two';\n" ++
        "  file log;\n" ++
        "  put 'three';\n" ++
        "run;\n", null);
    try std.testing.expectEqualStrings("listed\n", out.items);
    const log = try diags.render();
    const one = std.mem.indexOf(u8, log, "one\n") orelse return error.TestUnexpectedResult;
    const note = std.mem.indexOf(u8, log, "INPUT") orelse return error.TestUnexpectedResult;
    const two = std.mem.indexOf(u8, log, "two\nthree\n") orelse return error.TestUnexpectedResult;
    try std.testing.expect(one < note and note < two);
    try std.testing.expect(std.mem.indexOf(u8, log, "listed") == null);
}

test "GH#79: a held PUT line ends when the next PUT writes somewhere else" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var diags = sas.diag.Diagnostics.init(a);
    var out: std.ArrayList(u8) = .empty;
    try interpret(a, &out, &diags, "data _null_; put 'hello world'; file print; put @3 'x' @; file log; put 'y'; run;\n" ++
        "data _null_; file print; put 'next'; run;\n", null);
    try std.testing.expectEqualStrings("  x\nnext\n", out.items);
    try std.testing.expectEqualStrings("hello world\ny\n", try diags.render());
}

test "GH#79: FILE takes effect when it runs, so PUT before it goes to the log" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var diags = sas.diag.Diagnostics.init(a);
    var out: std.ArrayList(u8) = .empty;
    try interpret(a, &out, &diags, "data _null_; put 'before'; file print; put 'after'; run;\n", null);
    try std.testing.expectEqualStrings("after\n", out.items);
    try std.testing.expectEqualStrings("before\n", try diags.render());
}

fn expectRun(src: []const u8, want: []const u8) !void {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var diags = sas.diag.Diagnostics.init(a);
    var out: std.ArrayList(u8) = .empty;
    try interpret(a, &out, &diags, src, null); // io-free: no LIBNAME/CSV in these
    try std.testing.expectEqualStrings(want, out.items);
}

test "GAP-printlayout: the SAS layout reproduces SAS 9.4 PROC PRINT listings" {
    // Every line below is the SAS 9.4 listing of the same program on these
    // invented data (blank lines between steps follow the opensas listing).
    sas_print_layout = true;
    defer sas_print_layout = false;
    try expectRun(
        \\data a; input name $ grp $ x y; datalines;
        \\Al A 1 2.5
        \\Bo A 22 3
        \\Cy B 333 4.25
        \\Di B 4 100
        \\;
        \\proc print data=a; by grp; run;
        \\data s5; input g $ abc val; datalines;
        \\A 100 1
        \\A 200 2
        \\B 300 3
        \\B 400 4
        \\;
        \\proc print data=s5 noobs; by g; var val abc; sum abc; run;
        \\data c; length aa $8 b $8; input aa b x; datalines;
        \\x yyy 4
        \\abcde abc 123
        \\;
        \\proc print data=c; sum x; run;
        \\
    ,
        \\grp=A
        \\
        \\Obs    name     x     y
        \\
        \\ 1      Al      1    2.5
        \\ 2      Bo     22    3.0
        \\
        \\grp=B
        \\
        \\Obs    name      x       y
        \\
        \\ 3      Cy     333      4.25
        \\ 4      Di       4    100.00
        \\g=A
        \\
        \\val    abc
        \\
        \\ 1     100
        \\ 2     200
        \\---    ---
        \\ g     300
        \\
        \\g=B
        \\
        \\val     abc
        \\
        \\ 3      300
        \\ 4      400
        \\---    ----
        \\ g      700
        \\       ====
        \\       1000
        \\Obs    aa        b       x
        \\
        \\ 1     x        yyy      4
        \\ 2     abcde    abc    123
        \\                       ===
        \\                       127
        \\
    );
}

test "BUG-putfilemore: interpret() resets global OPTIONS between runs in one process" {
    // run 1 sets MISSING= and LINESIZE=; run 2 (no OPTIONS) must see the defaults.
    try expectRun("options missing='*' linesize=64;\ndata _null_; file print; x=.; put x; run;\n", "*\n");
    try std.testing.expectEqual(@as(usize, 64), sas.io.global_linesize);
    try expectRun("data _null_; file print; x=.; put x; run;\n", ".\n");
    try std.testing.expectEqual(@as(usize, 0), sas.io.global_linesize);
}

test "PROC PRINT with BY emits per-group sections, subtotals, and a grand total (BUG-printbysubtotal)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var diags = sas.diag.Diagnostics.init(a);
    var out: std.ArrayList(u8) = .empty;
    // pre-sorted by g: A={10,20} (sum 30), B={5} (sum 5); grand total 35
    try interpret(a, &out, &diags,
        "data d;\n  input g $ x;\n  datalines;\nA 10\nA 20\nB 5\n;\nrun;\n" ++
            "proc print data=d; by g; sum x; run;\n", null);
    const s = out.items;

    const ia = std.mem.indexOf(u8, s, "g=A") orelse return error.NoGroupA;
    const ib = std.mem.indexOf(u8, s, "g=B") orelse return error.NoGroupB;
    try std.testing.expect(ia < ib); // BY-line section headers, in group order
    try std.testing.expect(std.mem.indexOf(u8, s, "==") != null); // subtotal underline
    // group A subtotal 30 appears before the g=B section; grand total 35 at the end
    const pos_sub = std.mem.indexOf(u8, s, "30") orelse return error.NoSubtotalA;
    try std.testing.expect(pos_sub < ib);
    const pos_grand = std.mem.lastIndexOf(u8, s, "35") orelse return error.NoGrandTotal;
    try std.testing.expect(pos_grand > ib); // grand total follows the last group
}

test "BUG-sqlerrorswallow: PROC SQL select of a non-existent column fails loud (not silent no-op)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const mk = "data class; input name $ age; datalines;\nAlice 13\nBob 14\n;\nrun;\n";

    // A bare bad column returns error.ParseError from sql.zig WITHOUT a diag; the
    // interleaveStep catch used to swallow it → empty output, exit 0. Now surfaced.
    var out: std.ArrayList(u8) = .empty;
    var d1 = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &d1, mk ++ "proc sql; select nosuchcol from class; quit;\n", null);
    try std.testing.expect(d1.hasErrors());

    // A valid select stays clean — the fix must not fail-loud on good SQL.
    out.clearRetainingCapacity();
    var d2 = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &d2, mk ++ "proc sql; select name, age from class where age > 13; quit;\n", null);
    try std.testing.expect(!d2.hasErrors());
    try std.testing.expect(std.mem.indexOf(u8, out.items, "Bob") != null);
}

test "BUG-badaritywrongtype: wrong arity aborts the DATA step; a %sysfunc bad call stays macro-scoped" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    // DATA step: the reproducer shape — `x=abs(1,2)` then two PUTs. Real SAS
    // rejects the call at COMPILE time (oracle: "ERROR 72-185: The
    // ABS function call has too many arguments.", step never runs). opensas
    // checks at runtime dispatch, so the settled shape is the BUG-arrayoorerror
    // one: ERROR on the FIRST bad call, step output withheld (the aborting
    // step's buffer is dropped, as for every step error), later steps skipped.
    var out: std.ArrayList(u8) = .empty;
    var d1 = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &d1,
        "data _null_; length a $5; put 'before'; x=abs(1,2); put 'reached1'; a=upcase('abc','x'); put 'reached2'; run;\n" ++
            "data _null_; put 'skipped'; run;\n", null);
    try std.testing.expect(d1.hasErrors());
    try std.testing.expect(std.mem.indexOf(u8, (try d1.render()), "reached") == null); // step stopped at the call
    try std.testing.expect(std.mem.indexOf(u8, (try d1.render()), "skipped") == null); // BUG-errhalt: post-error step skipped

    // %SYSFUNC boundary: the SAME abort must not poison later steps — oracle
    // (SAS 9.4 reference): `%put x=%sysfunc(abs(1,2));` then a DATA step → the
    // step RAN ("stepran y=1"), rc 2. The hard step error dispatch recorded is
    // downgraded to recoverable at the boundary, so the syntax-check gate stays
    // open.
    out.clearRetainingCapacity();
    var d2 = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &d2,
        "%put x=%sysfunc(abs(1,2));\n" ++
            "data _null_; y=1; put 'stepran' y=; run;\n", null);
    try std.testing.expect(d2.hasErrors()); // loud in the log, exit-code weight kept
    try std.testing.expect(!d2.hasStepErrors()); // recoverable: not a step error
    try std.testing.expect(std.mem.indexOf(u8, (try d2.render()), "stepran") != null); // later step ran
}

test "PROC PRINT BY on unsorted data fails loud like SAS (BUG-printbyunsorted)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const mk = "data d; input g $ x; datalines;\n";

    // repeated non-adjacent group (A B A) → SAS "not sorted in ascending sequence"
    // DEC-abortrcvsD009: rc **1**, not 2 — the user's data is unsorted, PROC PRINT
    // is not missing a feature. Pinned as an rc so it cannot regress to a gap the
    // way it originally shipped (probed pre-fix: this exact log line gave rc 2 from
    // PRINT and rc 1 from the six proc.zig sites emitting the identical message).
    resetRcSignals();
    var out: std.ArrayList(u8) = .empty;
    var d1 = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &d1, mk ++ "A 1\nB 2\nA 3\n;\nrun;\nproc print data=d; by g; run;\n", null);
    try std.testing.expect(std.mem.indexOf(u8, try d1.render(), "not sorted in ascending sequence") != null);
    try std.testing.expect(!g_failed); // NOT the gap signal
    try std.testing.expectEqual(@as(u8, 1), testRc(&d1));

    // plain descending step (B then A) → same loud error, no listing
    resetRcSignals();
    out.clearRetainingCapacity();
    var d2 = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &d2, mk ++ "B 1\nA 2\n;\nrun;\nproc print data=d; by g; run;\n", null);
    try std.testing.expectEqual(@as(u8, 1), testRc(&d2));
    try std.testing.expect(std.mem.indexOf(u8, out.items, "Obs") == null); // step stopped before printing

    // correctly sorted BY stays clean (no regression)
    resetRcSignals();
    out.clearRetainingCapacity();
    var d3 = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &d3, mk ++ "A 1\nA 2\nB 3\n;\nrun;\nproc print data=d; by g; run;\n", null);
    try std.testing.expectEqual(@as(u8, 0), testRc(&d3));
    try std.testing.expect(std.mem.indexOf(u8, out.items, "g=A") != null);
    try std.testing.expect(std.mem.indexOf(u8, out.items, "g=B") != null);
}

test "DEC-abortrcvsD009: a user error exits 1 and a gap exits 2 — the SAME log line must not carry two rcs" {
    // D-009: rc 1 = "fix your SAS", rc 2 = "file an opensas issue". main.failLoud
    // sets `g_failed`, which is the GAP signal, and it was doing double duty for
    // both classes — so five user errors in this file exited 2. Every case below
    // pins the RC, not the message: asserting the message alone passes with the
    // wrong rc, which is exactly how these shipped.
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var out: std.ArrayList(u8) = .empty;

    // (1) THE STRONGEST CASE — byte-identical message, two exit codes. The PROC
    // FORMAT type clash is SAS's own ERROR text and exec.zig's DATA-step twin
    // (declareStmt) already emits it at rc 1. Both surfaces are pinned on the
    // same wording so neither can drift.
    const clash = "The numeric format 8.2 cannot be used with character variable c.";
    resetRcSignals();
    var d1 = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &d1, "data d; length c $3; c='ab'; run;\nproc print data=d; format c 8.2; run;\n", null);
    try std.testing.expect(std.mem.indexOf(u8, try d1.render(), clash) != null);
    try std.testing.expectEqual(@as(u8, 1), testRc(&d1));

    resetRcSignals();
    out.clearRetainingCapacity();
    var d2 = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &d2, "data d; length c $3; c='ab'; format c 8.2; run;\n", null);
    try std.testing.expect(std.mem.indexOf(u8, try d2.render(), clash) != null); // same words…
    try std.testing.expectEqual(@as(u8, 1), testRc(&d2)); // …and now the same rc

    // (2) The user named a data set that is not there. exec.zig's `File {s} does
    // not exist` (a DATA step `set`) is the same condition at rc 1.
    resetRcSignals();
    out.clearRetainingCapacity();
    var d3 = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &d3, "proc print data=nosuchds; run;\n", null);
    try std.testing.expectEqual(@as(u8, 1), testRc(&d3));
    try std.testing.expect(!g_failed); // NOT the gap signal

    // (3)/(4) PROC COPY is implemented — a missing IN= or an unbound OUT= libref
    // is the program's error, not a missing feature. (The third converted COPY
    // site, `select`ing an absent member, sits behind the `io` requirement and is
    // probe- + mutation-verified against the real binary instead.)
    resetRcSignals();
    out.clearRetainingCapacity();
    var d4 = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &d4, "data x; v=1; run;\nproc copy out=work; select x; run;\n", null);
    try std.testing.expectEqual(@as(u8, 1), testRc(&d4));

    resetRcSignals();
    out.clearRetainingCapacity();
    var d5 = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &d5, "data x; v=1; run;\nproc copy in=work out=nolib; select x; run;\n", null);
    try std.testing.expectEqual(@as(u8, 1), testRc(&d5));

    // GAP CONTROLS — these must STAY 2. If a later sweep demotes them, rc 2 stops
    // being reachable and the calling agent is told to fix SAS that is already fine.
    resetRcSignals();
    out.clearRetainingCapacity();
    var d6 = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &d6, "data d; x=1; run;\nproc frobnicate data=d; run;\n", null);
    try std.testing.expectEqual(@as(u8, 2), testRc(&d6));

    resetRcSignals();
    out.clearRetainingCapacity();
    var d7 = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &d7, "data d; x=1; run;\nproc print data=d double; run;\n", null);
    try std.testing.expectEqual(@as(u8, 2), testRc(&d7)); // unsupported PRINT option: a real gap

    // CLEAN CONTROL — nothing above leaked a sticky global into a good run.
    resetRcSignals();
    out.clearRetainingCapacity();
    var d8 = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &d8, "data d; length c $3; c='ab'; run;\nproc print data=d; format c $3.; run;\n", null);
    try std.testing.expectEqual(@as(u8, 0), testRc(&d8));
    resetRcSignals();
}

test "GAP-gapsexitingone §5d: main.zig's gaps exit 2 — and every split's typo arm provably stays 1" {
    // The OTHER D-009 direction in this file: these sites reported through
    // `diags` (rc 1, "fix your SAS") for constructs that are valid SAS 9.4 —
    // and a gap is rc 2 ("file an opensas issue") even though real SAS exits 0
    // (D-009). Every case pins the RC, not the message: the message alone
    // passed with the wrong rc for years (audit §6/I1). Each SPLIT pins BOTH
    // arms — documented operand at 2, typo at 1 — so the gap arm can never be
    // re-tagged wholesale and eat a typo again. The CONFLATED catch-alls
    // (audit §5d LEFT rows) are pinned at 1 so a future wholesale re-tag reds.
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    // the honoured SORTSEQ arms below set module state; restore it like the
    // BUG-optionsstmtswallow test does, so nothing leaks into a later test.
    defer sas.io.global_sortseq_linguistic = false;
    const a = arena.allocator();
    var out: std.ArrayList(u8) = .empty;
    var log: []const u8 = "";

    // ── FIXED: the guard matches exactly one documented valid-SAS construct ──
    // OPTIONS arms (BUG-optionsstmtswallow's own comment calls these "LOUD gap")
    try std.testing.expectEqual(@as(u8, 2), try rcOf(a, &out, "options noreplace;\n", &log));
    try std.testing.expectEqual(@as(u8, 2), try rcOf(a, &out, "options mergenoby=warn;\n", &log));
    try std.testing.expectEqual(@as(u8, 2), try rcOf(a, &out, "options mergenoby=error;\n", &log));
    try std.testing.expectEqual(@as(u8, 2), try rcOf(a, &out, "options varinitchk=error;\n", &log));
    try std.testing.expectEqual(@as(u8, 2), try rcOf(a, &out, "options varinitchk=abend;\n", &log));
    try std.testing.expectEqual(@as(u8, 2), try rcOf(a, &out, "options novnferr;\n", &log));
    try std.testing.expect(std.mem.indexOf(u8, log, "system option NOVNFERR is not supported") != null);
    // FILENAME concatenation, ODS OUTPUT/SELECT/EXCLUDE/TRACE, DATA-step LIST
    try std.testing.expectEqual(@as(u8, 2), try rcOf(a, &out, "filename both ('fa.txt' 'fb.txt');\n", &log));
    try std.testing.expectEqual(@as(u8, 2), try rcOf(a, &out, "ods output Summary=s;\n", &log));
    try std.testing.expectEqual(@as(u8, 2), try rcOf(a, &out, "ods select MyTable;\n", &log));
    try std.testing.expectEqual(@as(u8, 2), try rcOf(a, &out, "ods exclude MyTable;\n", &log));
    try std.testing.expectEqual(@as(u8, 2), try rcOf(a, &out, "ods trace on / excluded;\n", &log));
    try std.testing.expectEqual(@as(u8, 2), try rcOf(a, &out, "data a; input x; list; datalines;\n1\n;\nrun;\n", &log));
    try std.testing.expect(std.mem.indexOf(u8, log, "The LIST statement is not supported") != null); // message unchanged

    // the 64-fileref ceiling is OURS — SAS 9.4 has no fileref limit
    var many: []const u8 = "";
    for (0..65) |i| many = try std.fmt.allocPrint(a, "{s}filename f{d} \"x{d}.txt\";\n", .{ many, i, i });
    try std.testing.expectEqual(@as(u8, 2), try rcOf(a, &out, many, &log));
    try std.testing.expect(std.mem.indexOf(u8, log, "too many FILENAME filerefs") != null);

    // ── SPLIT: documented operand → 2, typo → 1, on the SAME guard ──
    // SORTSEQ (Procedures Guide p.2410): the collating-sequence-options and the
    // SAS-provided translation tables. BUG-rcsplitmembership F4 — the whole
    // sentence, not the five that came to mind; each of the four that used to
    // sit on the typo arm is pinned by name so a partial list reds again.
    try std.testing.expectEqual(@as(u8, 2), try rcOf(a, &out, "options sortseq=danish;\n", &log));
    try std.testing.expect(std.mem.indexOf(u8, log, "SORTSEQ=danish is not supported") != null); // message unchanged
    try std.testing.expectEqual(@as(u8, 2), try rcOf(a, &out, "options sortseq=ebcdic;\n", &log));
    for ([_][]const u8{ "italian", "polish", "spanish", "reverse", "finnish", "norwegian", "swedish" }) |v| {
        const src = try std.fmt.allocPrint(a, "options sortseq={s};\n", .{v});
        try std.testing.expectEqual(@as(u8, 2), try rcOf(a, &out, src, &log));
    }
    // ASCII is the tenth name in that sentence and is HONOURED, not a gap —
    // it is opensas's own collation, so it must stay rc 0.
    try std.testing.expectEqual(@as(u8, 0), try rcOf(a, &out, "options sortseq=ascii;\ndata _null_; x=1; run;\n", &log));
    // BUG-sortseqbaresuperset: LINGUISTIC is a VALID system-option value
    // (Procedures Guide p.2403 — "starting in the third maintenance release of
    // SAS 9.4 … by specifying the SORTSEQ=LINGUISTIC system option"; SQL
    // Procedure p.261), so the bare form is honoured at rc 0 and the modifier
    // form is a GAP at rc 2 — NOT the rc 1 that BUG-rcsplitmembership F2 gave
    // it on the strength of the stale p.2415 restriction.
    try std.testing.expectEqual(@as(u8, 0), try rcOf(a, &out, "options sortseq=linguistic;\ndata _null_; x=1; run;\n", &log));
    try std.testing.expectEqual(@as(u8, 2), try rcOf(a, &out, "options sortseq=linguistic(collation=pinyin);\n", &log));
    try std.testing.expect(std.mem.indexOf(u8, log, "system option SORTSEQ=linguistic is not supported") != null);
    try std.testing.expectEqual(@as(u8, 1), try rcOf(a, &out, "options sortseq=bogus;\n", &log));
    try std.testing.expect(std.mem.indexOf(u8, log, "Invalid value for the SORTSEQ option.") != null);

    // FILENAME device (the FILE/INFILE device-type dictionary + the FILENAME
    // access-method sections). BUG-rcsplitmembership F3 — the twelve that were
    // missing are pinned by name.
    try std.testing.expectEqual(@as(u8, 2), try rcOf(a, &out, "filename cmd pipe \"echo hi\";\n", &log));
    try std.testing.expect(std.mem.indexOf(u8, log, "FILENAME device pipe is not supported") != null); // unchanged
    try std.testing.expectEqual(@as(u8, 2), try rcOf(a, &out, "filename f ftp \"x\";\n", &log));
    for ([_][]const u8{ "hadoop", "sftp", "zip", "clipboard", "dataurl", "s3", "azure", "filesrvc", "dummy", "plotter", "activemq", "jms" }) |d| {
        const src = try std.fmt.allocPrint(a, "filename f {s} \"x\";\n", .{d});
        try std.testing.expectEqual(@as(u8, 2), try rcOf(a, &out, src, &log));
    }
    try std.testing.expectEqual(@as(u8, 1), try rcOf(a, &out, "filename f bogusdev \"x\";\n", &log));
    try std.testing.expect(std.mem.indexOf(u8, log, "FILENAME device bogusdev is not recognized") != null);

    // FILENAME RECFM (F/N/P/VB/VS/VBS/U/D documented; V honoured, inert)
    try std.testing.expectEqual(@as(u8, 2), try rcOf(a, &out, "filename f \"x.txt\" recfm=f;\n", &log));
    try std.testing.expect(std.mem.indexOf(u8, log, "RECFM=f is not supported") != null); // unchanged
    try std.testing.expectEqual(@as(u8, 1), try rcOf(a, &out, "filename f \"x.txt\" recfm=bogus;\n", &log));
    try std.testing.expect(std.mem.indexOf(u8, log, "Invalid value for the RECFM= FILENAME option.") != null);
    try std.testing.expectEqual(@as(u8, 0), try rcOf(a, &out, "filename f \"x.txt\" recfm=v;\ndata _null_; x=1; run;\n", &log)); // honoured arm stays clean

    // LIBNAME engine (base-product documented set; SAS/ACCESS degrades to rc 1)
    try std.testing.expectEqual(@as(u8, 2), try rcOf(a, &out, "libname t json \"nowhere\";\n", &log));
    try std.testing.expect(std.mem.indexOf(u8, log, "LIBNAME engine json is not supported (BASE/V9/XPORT only)") != null);
    try std.testing.expectEqual(@as(u8, 2), try rcOf(a, &out, "libname t xml \"nowhere\";\n", &log));
    try std.testing.expectEqual(@as(u8, 2), try rcOf(a, &out, "libname t spde \"nowhere\";\n", &log));
    // BUG-rcsplitmembership F5: the versioned base engines (Procedures Guide
    // p.1566 / p.1577). Real SAS finds them; opensas has only the V9 format.
    for ([_][]const u8{ "v6", "v7", "v8", "v6tape", "v9tape" }) |e| {
        const src = try std.fmt.allocPrint(a, "libname t {s} \"nowhere\";\n", .{e});
        try std.testing.expectEqual(@as(u8, 2), try rcOf(a, &out, src, &log));
    }
    // V9/BASE stay HONOURED (V9 is the documented BASE alias, p.1032), and a
    // SAS/ACCESS engine still degrades to rc 1 — neither may drift into the gap arm.
    try std.testing.expectEqual(@as(u8, 1), try rcOf(a, &out, "libname t oracle \"nowhere\";\n", &log));
    try std.testing.expect(std.mem.indexOf(u8, log, "The oracle engine cannot be found.") != null);
    try std.testing.expectEqual(@as(u8, 1), try rcOf(a, &out, "libname t boguseng \"nowhere\";\n", &log));
    try std.testing.expect(std.mem.indexOf(u8, log, "The boguseng engine cannot be found.") != null);

    // ── controls: the typo arms that were ALWAYS rc 1 must not move ──
    try std.testing.expectEqual(@as(u8, 1), try rcOf(a, &out, "options mergenoby=zzz;\n", &log));
    try std.testing.expectEqual(@as(u8, 1), try rcOf(a, &out, "options varinitchk=zzz;\n", &log));
    // the CONFLATED catch-alls stay 1 (NEEDS-JUDGEMENT, §5d LEFT rows)
    try std.testing.expectEqual(@as(u8, 1), try rcOf(a, &out, "options bogusopt=1;\n", &log));
    try std.testing.expectEqual(@as(u8, 1), try rcOf(a, &out, "libname x \"p\" bogusopt=1;\n", &log));
    try std.testing.expectEqual(@as(u8, 1), try rcOf(a, &out, "filename f \"x.txt\" lrelc=100;\n", &log));
    // clean control — no sticky gap leaked into a good run
    try std.testing.expectEqual(@as(u8, 0), try rcOf(a, &out, "data _null_; x=1; put x; run;\n", &log));
    resetRcSignals();
}

test "BUG-fmterrorneverreset: format.zig's run-scoped globals must NOT leak into the next interpret()" {
    // The CLI runs one program per process, so process exit hid this. `wasm.zig`
    // runs many programs per load and calls this same `interpret`, so the leak is
    // reachable there and only there. NOTHING below calls `resetRcSignals()`
    // between the two runs of a pair — the point is that `interpret` itself must
    // clear the flag. (The test above does reset between cases, which is exactly
    // why its "CLEAN CONTROL" could not see this.)
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var out: std.ArrayList(u8) = .empty;
    const unknown_fmt = "data _null_; x=1; put x nosuchfmt8.; run;\n";
    const clean = "data _null_; y=2; put y 8.; run;\n";

    // (1) g_fmt_error — the reported half. Program 1 is genuinely wrong (rc 1)…
    resetRcSignals();
    var d1 = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &d1, unknown_fmt, null);
    try std.testing.expect(sas.format.formatErrored());
    try std.testing.expectEqual(@as(u8, 1), testRc(&d1));

    // …and program 2 is clean, so it must exit 0. PRE-FIX IT EXITED 1: a correct
    // program reported as failing for a format it never mentioned.
    out.clearRetainingCapacity();
    var d2 = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &d2, clean, null);
    try std.testing.expect(!sas.format.formatErrored());
    try std.testing.expectEqual(@as(u8, 0), testRc(&d2));

    // (2) g_nofmterr — the same leak, opposite sign, and the WORSE direction:
    // program 1's `OPTIONS NOFMTERR` must not silence program 2. A false negative
    // on invalid SAS is silent wrong output, the house's worst failure class.
    resetRcSignals();
    out.clearRetainingCapacity();
    var d3 = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &d3, "options nofmterr;\n" ++ unknown_fmt, null);
    try std.testing.expectEqual(@as(u8, 0), testRc(&d3)); // suppressed WITHIN the run: by design
    try std.testing.expect(std.mem.trim(u8, (try d3.render()), " \n").len > 0); // still renders the fallback

    out.clearRetainingCapacity();
    var d4 = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &d4, unknown_fmt, null);
    try std.testing.expectEqual(@as(u8, 1), testRc(&d4)); // pre-fix: 0, error swallowed

    // (3) `g_failed`, the SAME shape found by the sweep this ticket asked for:
    // `gap` is `g_failed or gapHit()` and only the second half was reset here, so
    // one unsupported PROC made every later program exit 2 ("file an opensas
    // issue") for code that has no gap in it. wasm.zig was papering over it with
    // its own copy of the reset; that copy is now gone.
    resetRcSignals();
    out.clearRetainingCapacity();
    var d5 = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &d5, "data d; x=1; run;\nproc frobnicate data=d; run;\n", null);
    try std.testing.expectEqual(@as(u8, 2), testRc(&d5)); // a real gap, unchanged

    out.clearRetainingCapacity();
    var d6 = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &d6, clean, null);
    try std.testing.expect(!g_failed);
    try std.testing.expectEqual(@as(u8, 0), testRc(&d6)); // pre-fix: 2
    resetRcSignals();
}

test "BUG-wasmignoresabortrc / D-009: ABORT overrides normal error classification in the shared exit-code function" {
    // `wasm.run` re-derived the rc from the two D-009 signals and `diag.exitCode`,
    // which silently dropped the ABORT line that sits ABOVE them in `main` — so
    // `abort return 3` exited 3 on the CLI and returned 1 in the browser. Both
    // surfaces now call `processExitCode`, and `testRc` is an alias for it, so
    // every case below pins the code wasm.run returns as well as the CLI's.
    //
    // COVERAGE, stated plainly: the CLI end of this is pinned end-to-end by
    // tests/corpus/abort_rc.sas (`expect-rc: 3`) and by the cases here. wasm.run's
    // one-line CALL has NO automated protection — `zig build wasm` only COMPILES
    // the wasm target (nothing executes it), and no fixture runner
    // can. Deduplicating was the point: the untested line is now a call, not a
    // re-implementation, so it can no longer drift on its own.
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var out: std.ArrayList(u8) = .empty;
    const mk = "data a; x=1; ";

    // THE SHARPEST CASE FIRST — ABORT reports an ERROR diagnostic, which would
    // ordinarily give rc 1. Its explicit rc 3 overrides that under D-009. This is the
    // assertion that names why: `hasErrors()` and the rc deliberately disagree.
    resetRcSignals();
    var d1 = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &d1, mk ++ "abort return 3; run;\n", null);
    try std.testing.expect(d1.hasErrors()); // …which on its own would be rc 1
    try std.testing.expectEqual(@as(u8, 3), testRc(&d1)); // wasm pre-fix: 1

    // ABEND n, the other named form; and bare ABEND is abnormal so it is never 0.
    resetRcSignals();
    out.clearRetainingCapacity();
    var d2 = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &d2, mk ++ "abort abend 4; run;\n", null);
    try std.testing.expectEqual(@as(u8, 4), testRc(&d2));

    resetRcSignals();
    out.clearRetainingCapacity();
    var d3 = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &d3, mk ++ "abort abend; run;\n", null);
    try std.testing.expectEqual(@as(u8, 1), testRc(&d3));

    // The override is an OVERRIDE, not a maximum: `abort return 0` exits 0 even
    // though the run recorded an ERROR. D-009 says the user-supplied rc becomes
    // the exit code, full stop — pinned so nobody "fixes" it into a max().
    resetRcSignals();
    out.clearRetainingCapacity();
    var d4 = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &d4, mk ++ "abort return 0; run;\n", null);
    try std.testing.expect(d4.hasErrors());
    try std.testing.expectEqual(@as(u8, 0), testRc(&d4));

    // …and it beats a GAP too, which is the ordering `main` has always had (the
    // abort line sits above `gap or user_err`, not inside `diag.exitCode`).
    // The gap must come FIRST: ABORT reports an ERROR, which puts the run into
    // syntax-check mode (BUG-errhalt) and skips every later step — a probe with
    // the PROC after the ABORT looks like it passes and proves nothing. (My first
    // version of this case did exactly that and this assertion caught it.)
    resetRcSignals();
    out.clearRetainingCapacity();
    var d5 = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &d5, mk ++ "run;\nproc frobnicate data=a; run;\ndata b; abort return 7; run;\n", null);
    try std.testing.expect(g_failed); // a real gap was hit…
    try std.testing.expectEqual(@as(u8, 7), testRc(&d5)); // …and the ABORT still wins

    // CONTROLS. Plain `abort;` names no rc, so normal classification applies; the
    // NEXT program in a wasm session must not inherit the last one's abort code.
    resetRcSignals();
    out.clearRetainingCapacity();
    var d6 = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &d6, mk ++ "abort; run;\n", null);
    try std.testing.expectEqual(@as(u8, 0), testRc(&d6));

    out.clearRetainingCapacity();
    var d7 = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &d7, mk ++ "abort return 9; run;\n", null);
    try std.testing.expectEqual(@as(u8, 9), testRc(&d7));
    out.clearRetainingCapacity();
    var d8 = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &d8, "data b; y=2; run;\n", null); // no resetRcSignals: interpret's job
    try std.testing.expectEqual(@as(u8, 0), testRc(&d8));
    resetRcSignals();
}

test "PROC PRINT unknown sub-statement fails loud; global TITLE mid-proc is exempt (BUG-printsubstmtsilent)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const mk = "data d; x=1; run;\n";
    var out: std.ArrayList(u8) = .empty;

    // a typo'd sub-statement names itself in a loud error (was: silently ignored)
    g_failed = false;
    g_test_last_err = "";
    var d1 = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &d1, mk ++ "proc print data=d; vae x; run;\n", null);
    try std.testing.expect(g_failed);
    try std.testing.expect(std.mem.indexOf(u8, g_test_last_err, "vae") != null);

    // SUMBY/PAGEBY need a BY statement naming their variable (SAS 9.4 ERRORs)
    for ([_][]const u8{
        "proc print data=d; sumby x; run;\n",
        "proc print data=d; by x; pageby y; run;\n",
    }, [_][]const u8{
        "PAGEBY or SUMBY statement used but no BY statement present.",
        "PAGEBY or SUMBY variable not found in the BY list.",
    }) |prog, want| {
        out.clearRetainingCapacity();
        var d2 = sas.diag.Diagnostics.init(a);
        try interpret(a, &out, &d2, try std.mem.concat(a, u8, &.{ mk, prog }), null);
        try std.testing.expect(d2.hasErrors());
        var seen = false;
        for (d2.list.items) |dg| seen = seen or std.mem.eql(u8, dg.message, want);
        try std.testing.expect(seen);
        try std.testing.expect(std.mem.indexOf(u8, out.items, "Obs") == null); // no listing
    }

    // global statements are legal mid-PROC: title between proc and var runs clean
    g_failed = false;
    out.clearRetainingCapacity();
    var d3 = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &d3, mk ++ "proc print data=d; title \"hi\"; var x; run;\n", null);
    try std.testing.expect(!g_failed and !d3.hasErrors());
    try std.testing.expect(std.mem.indexOf(u8, out.items, "Obs") != null); // listing printed
}

test "BUG-printsumby: unmodelled PROC PRINT subtotal layouts are loud gaps" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const mk = "data d; g=1; x=1; output; x=2; output; run;\n";
    for ([_][]const u8{
        "proc print data=d; by g; id g; sum x; run;\n",
        "proc print data=d grandtotal_label='All'; sum x; run;\n",
    }) |prog| {
        var out: std.ArrayList(u8) = .empty;
        var d = sas.diag.Diagnostics.init(a);
        try interpret(a, &out, &d, try std.mem.concat(a, u8, &.{ mk, prog }), null);
        try std.testing.expect(d.hasErrors());
        var seen = false;
        for (d.list.items) |dg| seen = seen or std.mem.indexOf(u8, dg.message, "not supported by opensas") != null;
        try std.testing.expect(seen);
        try std.testing.expect(std.mem.indexOf(u8, out.items, "Obs") == null);
    }
}

test "BUG-libnamemidstepboth + BUG-filenamemidstep: mid-PROC globals EXECUTE (pre-pass/hoist); unsupported ODS OUTPUT stays loud" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const mk = "data d; x=1; run;\n";
    var out: std.ArrayList(u8) = .empty;

    // F4 repro: a mid-PROC libname EXECUTED in the up-front parseLibnames
    // pre-pass and then ALSO errored in the statement loop (exit 2, listing
    // lost). D-014: the pre-pass handled it → the loop skips it.
    g_failed = false;
    var d1 = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &d1, mk ++ "proc print data=d noobs; libname zzzq \"nowhere\"; var x; run;\n", null);
    try std.testing.expect(!g_failed and !d1.hasErrors());
    try std.testing.expect(std.mem.indexOf(u8, out.items, "1") != null); // listing printed

    // BUG-filenamemidstep: FILENAME mid-PROC is now HOISTED by main.segments
    // and EXECUTED before the step (SAS: a global statement takes effect when
    // encountered — during step compilation, before the step runs). Accepted,
    // listing renders, and the binding is REAL: a later step reads through it.
    g_failed = false;
    out.clearRetainingCapacity();
    var d2 = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &d2, mk ++
        "proc print data=d noobs; filename zzzq \"tests/corpus/filename_infile.dat\"; var x; run;\n" ++
        "data _null_; infile zzzq; input w $; put \"READ-VIA-MIDPROC-FILEREF: \" w; run;\n", null);
    try std.testing.expect(!g_failed and !d2.hasErrors());
    try std.testing.expect(std.mem.indexOf(u8, (try d2.render()), "READ-VIA-MIDPROC-FILEREF:") != null);

    // ODS destination mid-PROC: hoisted and accepted as a listing no-op
    // (batch renders to ONE output stream), same as top level — no longer
    // FATAL (the over-strict arm D-014 was written against).
    g_failed = false;
    out.clearRetainingCapacity();
    var d3 = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &d3, mk ++ "proc print data=d noobs; ods listing; var x; run;\n", null);
    try std.testing.expect(!g_failed and !d3.hasErrors());
    try std.testing.expect(std.mem.indexOf(u8, out.items, "1") != null); // listing printed

    // Malformed ODS OUTPUT mid-PROC stays LOUD — via the hoisted global segment's
    // handleGlobal arm, captured diags (D-003).
    var d4 = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &d4, mk ++ "proc print data=d noobs; ods output zzzq; run;\n", null);
    try std.testing.expect(d4.hasErrors());
    try std.testing.expect(std.mem.indexOf(u8, try d4.render(), "ODS OUTPUT: expected table=dataset") != null);
}

test "GAP-printby-low-tick274: ID∩VAR/dup VAR keep both columns; SPLIT= implies LABEL; NOBYLINE honored; N/DOUBLE/ROUND/WIDTH= stay loud" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const mk = "data d; input g subj x; label x = 'Long*Label'; datalines;\n1 101 10\n2 102 20\n;\nrun;\n";
    var out: std.ArrayList(u8) = .empty;

    // ID∩VAR overlap: SAS prints the variable TWICE (ID statement doc).
    var d1 = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &d1, mk ++ "proc print data=d noobs; id subj; var subj x; run;\n", null);
    try std.testing.expect(!d1.hasErrors());
    try std.testing.expect(std.mem.indexOf(u8, out.items, "subj   subj") != null); // two subj columns

    // duplicated VAR entry: also kept (VAR is positional, no dedup).
    out.clearRetainingCapacity();
    var d2 = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &d2, mk ++ "proc print data=d noobs; var x x g; run;\n", null);
    try std.testing.expect(!d2.hasErrors());
    try std.testing.expect(std.mem.indexOf(u8, out.items, " x    x   g") != null); // two x columns

    // SPLIT= without LABEL: SAS puts PRINT in label mode — the header is the
    // label, split on '*', not the variable name.
    out.clearRetainingCapacity();
    var d3 = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &d3, mk ++ "proc print data=d split='*' noobs; var x; run;\n", null);
    try std.testing.expect(!d3.hasErrors());
    try std.testing.expect(std.mem.indexOf(u8, out.items, "Long\n") != null); // label header, split
    try std.testing.expect(std.mem.indexOf(u8, out.items, "Label") != null);

    // NOBYLINE is not a PROC PRINT option: SAS 9.4 reports a syntax error and
    // prints nothing (GAP-printlayout).
    out.clearRetainingCapacity();
    var d4 = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &d4, mk ++ "proc print data=d noobs nobyline; by g; run;\n", null);
    try std.testing.expect(d4.hasErrors());
    try std.testing.expect(std.mem.indexOf(u8, out.items, "101") == null);

    // N / DOUBLE / ROUND / WIDTH= stay D-002 loud, naming the option.
    inline for (.{ "n", "double", "round", "width=full" }) |opt| {
        g_failed = false;
        g_test_last_err = "";
        out.clearRetainingCapacity();
        var dl = sas.diag.Diagnostics.init(a);
        try interpret(a, &out, &dl, mk ++ "proc print data=d " ++ opt ++ "; run;\n", null);
        try std.testing.expect(g_failed);
        try std.testing.expect(std.mem.indexOf(u8, g_test_last_err, "PROC PRINT option") != null);
    }
}

test "data _null_ with assignment, functions and put" {
    try expectPutLog(
        "data _null_; \n  s = sum(1,2,3);\n  put \"s=\" s;\nrun;\n",
        "s=6\n",
    );
}

test "GH#73 lengthVars: char LENGTH after first reference is dropped + warns; before is kept" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    // late LENGTHs (after the assignment) are IGNORED (dropped) and warn
    {
        var diags = sas.diag.Diagnostics.init(a);
        const body = try sas.lexer.tokenize(a, "x = \"hello\"; length x $20; y = \"world\"; length y $2;", &diags);
        const declared = try lengthVars(a, body, &diags);
        try std.testing.expectEqual(@as(usize, 0), declared.len);
        var warns: usize = 0;
        for (diags.list.items) |d| if (d.severity == .warning) {
            warns += 1;
        };
        try std.testing.expectEqual(@as(usize, 2), warns);
    }
    // a LENGTH that precedes the first reference is honored (kept, no warning)
    {
        var diags = sas.diag.Diagnostics.init(a);
        const body = try sas.lexer.tokenize(a, "length x $20; x = \"hi\";", &diags);
        const declared = try lengthVars(a, body, &diags);
        try std.testing.expectEqual(@as(usize, 1), declared.len);
        try std.testing.expectEqualStrings("x", declared[0].name);
        try std.testing.expectEqual(@as(usize, 20), declared[0].len);
        try std.testing.expectEqual(@as(usize, 0), diags.count());
    }
}

test "BUG-speciallistphantom: _ALL_/_NUMERIC_/_CHARACTER_ in LENGTH/ATTRIB seed no phantom var (GH#79)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    // LENGTH: the special-list names seed nothing; a real name in the same
    // statement still seeds. (Statements Ref printed p.24 — they are variable
    // name LISTS, never variables of their own.)
    {
        var diags = sas.diag.Diagnostics.init(a);
        const body = try sas.lexer.tokenize(a, "length _all_ 8 _numeric_ 4; length v $ 3;", &diags);
        const declared = try lengthVars(a, body, &diags);
        try std.testing.expectEqual(@as(usize, 1), declared.len);
        try std.testing.expectEqualStrings("v", declared[0].name);
    }
    // ATTRIB: an all-special group seeds nothing (its options still parse —
    // the format reaches the listed vars exec-side); a mixed group seeds only
    // its real names.
    {
        var diags = sas.diag.Diagnostics.init(a);
        const body = try sas.lexer.tokenize(a, "attrib _all_ format=best8.; attrib _character_ s format=$8.;", &diags);
        const declared = try lengthVars(a, body, &diags);
        try std.testing.expectEqual(@as(usize, 1), declared.len);
        try std.testing.expectEqualStrings("s", declared[0].name);
    }
    // end-to-end, the two failure halves of GH#79: NO phantom column AND the
    // attribute reaches the listed variables (8.2 renders 1 → 1.00).
    try expectRun(
        "data c; p = 1; q = 2; format _all_ 8.2; run;\nproc print data=c noobs; run;\n",
        "       p          q\n\n    1.00       2.00\n",
    );
    // …and the reporter's second symptom: the phantom no longer pre-empts a
    // later character assignment, so the misleading "defined as both
    // character and numeric" conflict cannot fire off a special list — the
    // char var simply takes its value.
    try expectRun(
        "data c2; attrib _character_ format=$8.; a = \"x\"; run;\nproc print data=c2 noobs; run;\n",
        "a\n\nx\n",
    );
    // the type guard survives expansion: a numeric format over `_all_` lands
    // on a CHARACTER member and is LOUD (rc 1, reported ONCE) — SAS errors
    // that attach whichever way the variable is named.
    {
        var diags = sas.diag.Diagnostics.init(a);
        var out: std.ArrayList(u8) = .empty;
        try interpret(a, &out, &diags, "data m; a = \"x\"; b = 1; format _all_ best8.; run;", null);
        try std.testing.expect(diags.hasErrors());
        var hits: usize = 0;
        for (diags.list.items) |d| {
            if (std.mem.indexOf(u8, d.message, "The numeric format best8. cannot be used with character variable a.") != null) hits += 1;
        }
        try std.testing.expectEqual(@as(usize, 1), hits);
    }
}

test "BUG-lengthaftersetinput: char LENGTH/ATTRIB after SET or INPUT keeps the first length + warns (Language Reference: Concepts p.49 n.1)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const p49 = "Length of character variable";

    // scan shape after SET: an early zero-len type sentinel (GH#70's fatal type
    // check + PDV position) + a LATE copy carrying the declared length — and NO
    // scan-time warning (a NEW var after SET is legal, so the warn must wait for
    // the PDV-side first-wins guard).
    {
        var diags = sas.diag.Diagnostics.init(a);
        const body = try sas.lexer.tokenize(a, "set src; length s $3;", &diags);
        const declared = try lengthVars(a, body, &diags);
        try std.testing.expectEqual(@as(usize, 2), declared.len);
        try std.testing.expectEqual(@as(usize, 0), declared[0].len); // sentinel
        try std.testing.expect(!declared[0].late); // sentinel seeds EARLY
        try std.testing.expect(declared[0].after_input); // GH#70 type check intact
        try std.testing.expectEqual(@as(usize, 3), declared[1].len); // copy
        try std.testing.expect(declared[1].late); // copy seeds AFTER the columns
        try std.testing.expectEqual(@as(usize, 0), diags.count());
    }
    // scan shape after INPUT: dropped at scan by the SAME GH#73 seen-guard the
    // assignment path uses, with the one p.49 warning.
    {
        var diags = sas.diag.Diagnostics.init(a);
        const body = try sas.lexer.tokenize(a, "input s $10.; length s $3;", &diags);
        const declared = try lengthVars(a, body, &diags);
        try std.testing.expectEqual(@as(usize, 0), declared.len);
        try std.testing.expect(std.mem.indexOf(u8, try diags.render(), p49) != null);
    }
    // end-to-end (captured diags; no spawned process): all three establishment
    // paths agree — established var keeps its first length, p.49 warning arms,
    // the wrong "Multiple lengths" text is GONE, a NEW var after SET/INPUT is
    // still declared at its length with no warning.
    {
        var diags = sas.diag.Diagnostics.init(a);
        var out: std.ArrayList(u8) = .empty;
        try interpret(a, &out, &diags,
            "data a; length s $10; s='abcdefghij'; run;\n" ++
                "data b; set a; length s $3; put \"set=[\" s \"]\"; run;\n" ++
                "data b2; set a; attrib s length=$3; put \"setat=[\" s \"]\"; run;\n" ++
                "data c; input s $10.; length s $3; put \"inp=[\" s \"]\"; datalines;\nabcdefghij\n;\nrun;\n" ++
                "data d; s='abcdefghij'; length s $3; put \"asn=[\" s \"]\"; run;\n" ++
                "data e; set a; length newv $3; newv='xyz'; put \"new=[\" newv \"]\"; run;\n", null);
        // expected strings carry the BUG-putlistsep blank a list value owes a
        // following literal (`s "]"` → `… ]`) — the test's intent is lengths.
        try std.testing.expectEqualStrings(
            "WARNING: Length of character variable s has already been set. Use the LENGTH statement as the very first statement in the DATA STEP.\nset=[abcdefghij ]\n" ++
                "WARNING: Length of character variable s has already been set. Use the LENGTH statement as the very first statement in the DATA STEP.\nsetat=[abcdefghij ]\n" ++
                "WARNING: Length of character variable s has already been set. Use the LENGTH statement as the very first statement in the DATA STEP.\ninp=[abcdefghij ]\n" ++
                "WARNING: Length of character variable s has already been set. Use the LENGTH statement as the very first statement in the DATA STEP.\nasn=[abcdefghij ]\n" ++
                "new=[xyz ]\n",
            try diags.render(),
        );
        const log = try diags.render();
        try std.testing.expect(std.mem.indexOf(u8, log, "Multiple lengths") == null); // wrong message gone
        var warns: usize = 0;
        for (diags.list.items) |d| {
            if (d.severity != .warning) continue;
            warns += 1;
            try std.testing.expect(std.mem.indexOf(u8, d.message, p49) != null); // every warning is the p.49 one
        }
        try std.testing.expectEqual(@as(usize, 4), warns); // set, set-attrib, input, assignment — NOT newv
    }
    // GH#70 guard-rail: the split must NOT defuse the fatal char-LENGTH-after-SET
    // on a NUMERIC source var (the sentinel keeps the type check in place).
    {
        var diags = sas.diag.Diagnostics.init(a);
        var out: std.ArrayList(u8) = .empty;
        try interpret(a, &out, &diags, "data n; t=5; run;\ndata h; set n; length t $24; run;\n", null);
        try std.testing.expect(diags.hasErrors());
        try std.testing.expect(std.mem.indexOf(u8, try diags.render(), "Character length cannot be used with numeric variable t.") != null);
    }
}

test "QL-D2: prx/dsfns/hashing globals reset per run — stale handles die, not dangle" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var diags = sas.diag.Diagnostics.init(a);
    var out: std.ArrayList(u8) = .empty;
    // Run 1: register handle 1 in all three module-global tables.
    try interpret(a, &out, &diags,
        "data x; v=42; run;\n" ++
            "data _null_; p=prxparse('/abc/'); d=open('work.x'); h=hashing_init('MD5'); put p= d= h=; run;", null);
    try std.testing.expect(std.mem.indexOf(u8, (try diags.render()), "p=1 d=1 h=1") != null); // handles live in run 1
    // Run 2 (same process): every stale handle-1 must be dead. Without the
    // per-run reset, prxmatch=1 (stale pattern matches), fetch=0 (reads run 1's
    // freed Library), hashing_term=hex digest.
    out.clearRetainingCapacity();
    try interpret(a, &out, &diags,
        "data _null_; m=prxmatch(1,'abc'); f=fetch(1); t=hashing_term(1); put m= f= t=; run;", null);
    try std.testing.expect(std.mem.indexOf(u8, (try diags.render()), "m=0 f=-1 t=.") != null);
}

test "BUG-likepercentname: an unresolved %word stays text; as a statement it is invalid" {
    // Full pipeline (expand, lex, run). In a string the text is data; on its own
    // it is SAS 9.4's ERROR 180-322, never a lexer error.
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var diags = sas.diag.Diagnostics.init(a);
    var out: std.ArrayList(u8) = .empty;
    try interpret(a, &out, &diags, "data _null_; x=\"a%undefmac(1)b\"; put x; run; %undefmac; data _null_; put \"after\"; run;", null);
    try std.testing.expect(std.mem.indexOf(u8, try diags.render(), "\na%undefmac(1)b\n") != null); // then syntax-check mode
    try std.testing.expect(std.mem.indexOf(u8, try diags.render(), "used out of proper order: %undefmac (open code)") != null);
}

test "BUG-errhalt: a DATA-step ERROR poisons downstream steps (syntax-check mode)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var diags = sas.diag.Diagnostics.init(a);
    var out: std.ArrayList(u8) = .empty;
    // "before" prints; the unsorted SET-BY errors; "after" must NOT print —
    // real SAS batch enters syntax-check mode after a step error, so a
    // truncated intermediate can't flow into later (clinical) outputs
    // (a real MH run wrote a plausible 310-obs TARGET.MH, golden 227).
    try interpret(a, &out, &diags,
        "data a; input k; datalines;\n1\n3\n;\nrun;\n" ++
            "data b; input k; datalines;\n2\n1\n;\nrun;\n" ++
            "data _null_; put \"before\"; run;\n" ++
            "data m; set a b; by k; run;\n" ++
            "data _null_; put \"after\"; run;\n", null);
    try std.testing.expect(diags.hasErrors()); // captured diagnostic (D-003)
    try std.testing.expect(std.mem.indexOf(u8, (try diags.render()), "before") != null); // pre-error ran
    try std.testing.expect(std.mem.indexOf(u8, (try diags.render()), "after") == null); // post-error skipped
}

/// Count whole `NOTE:` lines matching the doc's step-halt wording (trailing
/// period included) in a rendered log. GH#3's parity assertions need a COUNT,
/// not just a presence: 2 = failing step + one skipped step (default), 1 =
/// failing step alone (NOSYNTAXCHECK, later steps really ran).
fn countStepHaltNotes(log: []const u8) usize {
    const note = "NOTE: " ++ step_halt_note;
    var n: usize = 0;
    var it = std.mem.splitScalar(u8, log, '\n');
    while (it.next()) |line| if (std.mem.eql(u8, line, note)) {
        n += 1;
    };
    return n;
}

test "GH#3 ISS-steperrhalt: the FAILING step ends with the doc's step-halt NOTE; the default stop-all is unchanged" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var diags = sas.diag.Diagnostics.init(a);
    var out: std.ArrayList(u8) = .empty;
    // Same shape as the BUG-errhalt pin above: the SET-BY step errors, "after"
    // must stay skipped — this program sets NO option, so the default (batch
    // stop-all, syntax_check ON) is what runs.
    try interpret(a, &out, &diags,
        "data a; input k; datalines;\n1\n3\n;\nrun;\n" ++
            "data b; input k; datalines;\n2\n1\n;\nrun;\n" ++
            "data m; set a b; by k; run;\n" ++
            "data _null_; put \"after\"; run;\n", null);
    try std.testing.expect(diags.hasErrors()); // captured diagnostic (D-003)
    try std.testing.expect(std.mem.indexOf(u8, (try diags.render()), "after") == null); // default: later steps skipped

    // Parity: the failing step (`data m`) now ends itself with the SAME NOTE the
    // skipped step gets — exactly two, in the doc's wording, trailing period
    // included (Language Reference: Concepts Ch.8 Examples 8.2/8.4/8.8). Before
    // the fix the log carried only the skipped step's NOTE.
    try std.testing.expectEqual(@as(usize, 2), countStepHaltNotes(try diags.render()));
}

test "GH#3 ISS-steperrhalt: OPTIONS NOSYNTAXCHECK lets later independent steps run — loudly (rc 1), in either position" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // The issue's repro shape: a step errors on an input that does not exist,
    // then TWO independent DATA steps and a PROC PRINT. Under the default they
    // are all skipped; with `options nosyntaxcheck;` they all run.
    const src =
        "data src; input x; datalines;\n1\n2\n;\nrun;\n" ++
        "data gone; set no_such_ds; run;\n" ++
        "data _null_; put \"independent-one\"; run;\n" ++
        "proc print data=src; run;\n" ++
        "data _null_; put \"independent-two\"; run;\n";

    { // control: the DEFAULT still stops everything after the failing step
        var diags2 = sas.diag.Diagnostics.init(a);
        var out2: std.ArrayList(u8) = .empty;
        resetRcSignals();
        try interpret(a, &out2, &diags2, src, null);
        try std.testing.expect(diags2.hasErrors());
        try std.testing.expectEqual(@as(u8, 1), testRc(&diags2));
        try std.testing.expect(std.mem.indexOf(u8, (try diags2.render()), "independent-one") == null);
        try std.testing.expect(std.mem.indexOf(u8, (try diags2.render()), "independent-two") == null);
        // failing step + three skipped steps
        try std.testing.expectEqual(@as(usize, 4), countStepHaltNotes(try diags2.render()));
    }

    { // option BEFORE the failing step: the later steps run, and STILL fail loud
        var diags2 = sas.diag.Diagnostics.init(a);
        var out2: std.ArrayList(u8) = .empty;
        resetRcSignals();
        try interpret(a, &out2, &diags2, "options nosyntaxcheck;\n" ++ src, null);
        try std.testing.expect(diags2.hasErrors()); // the failing step's ERROR stands
        try std.testing.expectEqual(@as(u8, 1), testRc(&diags2)); // rc 1 — never silent
        try std.testing.expect(std.mem.indexOf(u8, (try diags2.render()), "independent-one") != null);
        try std.testing.expect(std.mem.indexOf(u8, (try diags2.render()), "independent-two") != null);
        try std.testing.expect(std.mem.indexOf(u8, out2.items, "Obs") != null); // the PRINT really printed
        // exactly ONE step-halt NOTE — the failing step's own (parity); the
        // independent steps RAN, so none of them was skipped into a NOTE
        try std.testing.expectEqual(@as(usize, 1), countStepHaltNotes(try diags2.render()));
    }

    { // option AFTER the failing step: global statements still apply while the
        // default mode is skipping, so the toggle takes effect mid-program
        var diags2 = sas.diag.Diagnostics.init(a);
        var out2: std.ArrayList(u8) = .empty;
        resetRcSignals();
        try interpret(a, &out2, &diags2,
            "data src; input x; datalines;\n1\n;\nrun;\n" ++
                "data gone; set no_such_ds; run;\n" ++
                "options nosyntaxcheck;\n" ++
                "data _null_; put \"late-independent\"; run;\n", null);
        try std.testing.expect(diags2.hasErrors());
        try std.testing.expect(std.mem.indexOf(u8, (try diags2.render()), "late-independent") != null);
        try std.testing.expectEqual(@as(usize, 1), countStepHaltNotes(try diags2.render()));
    }

    { // `options syntaxcheck;` re-arms the default mid-program
        var diags2 = sas.diag.Diagnostics.init(a);
        var out2: std.ArrayList(u8) = .empty;
        resetRcSignals();
        try interpret(a, &out2, &diags2,
            "options nosyntaxcheck;\n" ++
                "data src; input x; datalines;\n1\n;\nrun;\n" ++
                "options syntaxcheck;\n" ++
                "data gone; set no_such_ds; run;\n" ++
                "data _null_; put \"rearmed-stops\"; run;\n", null);
        try std.testing.expect(diags2.hasErrors());
        try std.testing.expect(std.mem.indexOf(u8, (try diags2.render()), "rearmed-stops") == null); // stop-all is back
    }
}

test "BUG-sortseq-byverify: PRINT's BY verify honors SORTSEQ=LINGUISTIC — the sort-then-BY-print repro runs (was: valid program killed at rc 1)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    defer sas.io.global_sortseq_linguistic = false; // run global — restore like the sql sortseq tests
    var diags = sas.diag.Diagnostics.init(a);
    var out: std.ArrayList(u8) = .empty;
    // The issue's repro shape: sort linguistically (yielding A a b B c), then
    // BY-print. The byte verifier read that order as "not sorted in ascending
    // sequence" at rc 1 and BUG-errhalt skipped every later step.
    try interpret(a, &out, &diags,
        "options sortseq=linguistic;\n" ++
            "data cls; input grp $ x; datalines;\nb 2\nB 3\nc 4\nA 1\na 5\n;\nrun;\n" ++
            "proc sort data=cls out=s; by grp; run;\n" ++
            "proc print data=s; by grp; run;\n" ++
            "data _null_; put \"later-step-ran\"; run;\n", null);
    try std.testing.expect(!diags.hasErrors()); // the valid program is NOT rejected
    try std.testing.expectEqual(@as(u8, 0), testRc(&diags));
    // the print really ran, in linguistic order (byte order would be A B a b c)
    const A = std.mem.indexOf(u8, out.items, "grp=A").?;
    const al = std.mem.indexOf(u8, out.items, "grp=a").?;
    const b = std.mem.indexOf(u8, out.items, "grp=b").?;
    const B = std.mem.indexOf(u8, out.items, "grp=B").?;
    const c = std.mem.indexOf(u8, out.items, "grp=c").?;
    try std.testing.expect(A < al and al < b and b < B and B < c);
    try std.testing.expect(std.mem.indexOf(u8, (try diags.render()), "later-step-ran") != null); // no errhalt poison
}

test "GAP-errgatereplaces: a stopped step does not REPLACE an existing member, still CREATES a new one, and MODIFY is exempt" {
    // Language Reference: Concepts printed p.175, Example Code 8.6: "WARNING: Data set WORK.TEST was not
    // replaced because this step was stopped." The three cases below are the whole
    // rule; the SURVIVOR'S CONTENT is pinned on disk by tests/programs/errgate_*,
    // which is what an ERROR-only assertion would miss. Captured diagnostics (D-003).
    const src_head = "data k; input id v; datalines;\n1 10\n2 20\n3 30\n;\nrun;\n";
    const warning = "was not replaced because this step was stopped";

    { // (a) REPLACE of an existing member — withheld, and said so.
        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena.deinit();
        const a = arena.allocator();
        var diags = sas.diag.Diagnostics.init(a);
        var out: std.ArrayList(u8) = .empty;
        try interpret(a, &out, &diags, src_head ++ "data k; length z 8; goto nowhere; run;\n", null);
        const log = try diags.render();
        try std.testing.expect(diags.hasErrors());
        try std.testing.expect(std.mem.indexOf(u8, log, "WARNING: Data set WORK.K " ++ warning) != null);
    }
    { // (b) a NEW name — created (0 obs, compile-time columns), so NO warning.
        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena.deinit();
        const a = arena.allocator();
        var diags = sas.diag.Diagnostics.init(a);
        var out: std.ArrayList(u8) = .empty;
        try interpret(a, &out, &diags, src_head ++ "data fresh; length z 8; goto nowhere; run;\n", null);
        try std.testing.expect(diags.hasErrors()); // the gate still fires
        try std.testing.expect(std.mem.indexOf(u8, try diags.render(), warning) == null);
    }
    { // (c) MODIFY edits IN PLACE — there is no replace, and withholding its
        // re-emitted master would DISCARD the transactions that did apply
        // (BUG-modifybynomatch reports .err and continues on purpose).
        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena.deinit();
        const a = arena.allocator();
        var diags = sas.diag.Diagnostics.init(a);
        var out: std.ArrayList(u8) = .empty;
        try interpret(a, &out, &diags, src_head ++
            "data t; input id v; datalines;\n1 99\n9 90\n;\nrun;\n" ++
            "data k; modify k t; by id; run;\n", null);
        try std.testing.expect(diags.hasErrors()); // the no-match ERROR
        try std.testing.expect(std.mem.indexOf(u8, try diags.render(), warning) == null);
    }
}

test "GH#17 ISS-macrolinemap: macro-expansion error is marked (expanded Lnn); plain error keeps its bare source line" {
    // (a) A multi-line %do body whose expansion errors: the reported line is in
    // post-expansion coordinates, so it MUST render `(expanded Lnn)` — never a bare
    // `(Lnn)` a line-map harness would blame on an innocent source/macro file.
    {
        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena.deinit();
        const a = arena.allocator();
        var diags = sas.diag.Diagnostics.init(a);
        var out: std.ArrayList(u8) = .empty;
        try interpret(a, &out, &diags,
            "%macro g;\n" ++
                "  data _null_;\n" ++
                "    %do i = 1 %to 3;\n" ++
                "      x = ;\n" ++
                "    %end;\n" ++
                "  run;\n" ++
                "%mend;\n" ++
                "%g\n", null);
        const log = try diags.render();
        try std.testing.expect(diags.hasErrors()); // captured (D-003), no spawn
        try std.testing.expect(std.mem.indexOf(u8, log, "expanded L") != null);
    }
    // (b) The SAME error with no macro at all: expansion is a no-op, so the position
    // is a real source line and must stay UNMARKED (regression guard for non-macro).
    {
        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena.deinit();
        const a = arena.allocator();
        var diags = sas.diag.Diagnostics.init(a);
        var out: std.ArrayList(u8) = .empty;
        try interpret(a, &out, &diags, "data _null_;\n  x = ;\nrun;\n", null);
        const log = try diags.render();
        try std.testing.expect(diags.hasErrors());
        try std.testing.expect(std.mem.indexOf(u8, log, "expanded") == null); // no marker
        try std.testing.expect(std.mem.indexOf(u8, log, "(L2)") != null); // real source line 2
    }
}

test "NOTE-globalstmtunresolved: TITLE/FOOTNOTE/OPTIONS discharge the unresolved-&name warning; the false-positive controls stay silent" {
    // 85087c38 made %PUT warn (Macro Language Reference printed p.152); TITLE,
    // FOOTNOTE and OPTIONS still swallowed the same warning because main.zig
    // routes global segments around bindStepVars (the step discharge). Global
    // statements are warnable for the same reason %PUT is: late binding
    // provably cannot apply — no prior step exists in the chunk. The discharge
    // is main.zig's call over the segment's tokens, through macro.zig's
    // warnUnresolvedIn and the SAME g_unresolved gate as the step path, so the
    // four controls that must stay silent there stay silent here too.
    // NO CORPUS FIXTURE: the WARNING rides stderr and both suites diff stdout
    // (tests/corpus_runner.zig) — captured diagnostics (D-003), no spawn.
    const H = struct {
        fn log(src: []const u8) !struct { n: usize, errs: bool } {
            var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
            defer arena.deinit();
            const a = arena.allocator();
            var diags = sas.diag.Diagnostics.init(a);
            var out: std.ArrayList(u8) = .empty;
            try interpret(a, &out, &diags, src, null);
            const r = try diags.render();
            return .{ .n = std.mem.count(u8, r, "Apparent symbolic reference"), .errs = diags.hasErrors() };
        }
    };

    // THE TICKET — TITLE and FOOTNOTE each warn once, at the statement.
    {
        const r = try H.log("title \"study &zzz\";\nfootnote2 \"page &zzz\";\n");
        try std.testing.expectEqual(2, r.n);
        try std.testing.expect(!r.errs); // a warning never becomes an error
    }
    // OPTIONS: an unresolved ref warns FIRST (SAS's word scanner runs ahead of
    // the statement), then the executor's own complaint stands as before. The
    // scan-time verbatim copy that made OPTIONS swallow the reference is gone,
    // so a RESOLVABLE ref now resolves (SAS runs `options &v;` clean).
    {
        const r = try H.log("options nodate &zzz;\n");
        try std.testing.expectEqual(1, r.n);
        try std.testing.expect(r.errs); // the `&` is still not an option word
    }
    {
        const r = try H.log("%let v=nodate;\noptions &v;\ndata _null_; put \"ok\"; run;\n");
        try std.testing.expectEqual(0, r.n);
        try std.testing.expect(!r.errs);
    }
    // THE FOUR FALSE-POSITIVE CONTROLS. Post-lex these are indistinguishable
    // from a real reference; the g_unresolved gate is what discriminates, and
    // it holds here exactly as on the step/%PUT paths (macro.zig's tests cite
    // printed p.21 / p.38 / p.106 for the first three).
    //   * `a & b`      — a bare ampersand is not a trigger (blank after &);
    //   * 'AT&T'       — single quotes: never resolved, never recorded;
    //   * "%nrstr(&x)" — masked at scan time, so never recorded;
    //   * &SYS*        — warned EAGERLY by resolveAmpRun, never recorded, so
    //                    the discharge must not say it a SECOND time.
    {
        const r = try H.log("title \"a & b\";\ntitle2 'AT&T';\ntitle3 \"%nrstr(&x)\";\n%let known=ok;\ntitle4 \"&known\";\ndata _null_; put \"ok\"; run;\n");
        try std.testing.expectEqual(0, r.n);
        try std.testing.expect(!r.errs);
    }
    {
        const r = try H.log("footnote \"&sysnosuchauto\";\n");
        try std.testing.expectEqual(1, r.n); // exactly once — the eager warning
    }
    // A HOISTED mid-step TITLE also warns exactly once: its tokens remain in
    // the step, where bindStepVars already discharges them — the global-seg
    // discharge skips hoisted segments or the warning would sound twice.
    {
        const r = try H.log("data _null_;\ntitle \"mid &zzz\";\nput \"ok\";\nrun;\n");
        try std.testing.expectEqual(1, r.n);
    }
    // LATE BINDING still rescues a title that follows its CALL SYMPUT step:
    // the second chunk expands after the first ran, so `&t` resolves and is
    // never recorded. Warning here would be the D-004 false positive.
    {
        const r = try H.log("data _null_; call symput(\"t\",\"hi\"); run;\ntitle \"&t\";\n");
        try std.testing.expectEqual(0, r.n);
        try std.testing.expect(!r.errs);
    }
}

test "NOTE-chunkrelativelineno: diagnostics after the first top-level run; report the ABSOLUTE source line" {
    // QA tick312 F3: rawSegments chunks the program at top-level run;/quit; and
    // each chunk tokenized from line 1, so a typo on source line 9 reported L3.
    // With no macro transformation the number must be the true source line,
    // unmarked. (Captured diagnostics, D-003 — no aborting process.)
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var diags = sas.diag.Diagnostics.init(a);
    var out: std.ArrayList(u8) = .empty;
    try interpret(a, &out, &diags,
        "data d;\n" ++ // 1
            "  x=1;\n" ++ // 2
            "run;\n" ++ // 3
            "\n" ++ // 4
            "proc print data=d noobs;\n" ++ // 5
            "run;\n" ++ // 6
            "\n" ++ // 7
            "zzzq 5;\n", // 8 <- the typo
        null);
    const log = try diags.render();
    try std.testing.expect(diags.hasErrors());
    try std.testing.expect(std.mem.indexOf(u8, log, "expanded") == null); // no macro, no marker
    try std.testing.expect(std.mem.indexOf(u8, log, "ERROR(L8): Statement is not valid or it is used out of proper order: zzzq") != null); // absolute, not L6/L1
    try std.testing.expect(std.mem.indexOf(u8, out.items, "1") != null); // the pre-error PRINT still ran
}

test "BUG-macrointerleave: intra-body CALL SYMPUT feeds the SAME body's later %do" {
    // The data step's symput must EXECUTE at its run; before the %do expands, so
    // &n resolves to 3 (whole-body-first expansion saw it unset → printed nothing).
    try expectPutLog(
        "%macro t; data _null_; call symput(\"n\",\"3\"); run;" ++
            " data _null_; %do i=1 %to &n; put \"I=&i\"; %end; run; %mend; %t",
        "I=1\nI=2\nI=3\n",
    );
    // The metadata-driven shell-macro shape: a later step's %do generates columns
    // from the count a prior step's symput set → the output dataset has >0 vars.
    try expectPutLog(
        "%macro t; data _null_; call symput(\"k\",\"2\"); run;" ++
            " data want; %do i=1 %to &k; x&i=&i; %end; run; %mend; %t" ++
            " data _null_; set want; put \"row \" x1= x2=; run;",
        "row x1=1 x2=2\n",
    );
}

test "BUG-yearcutoffflushorder: a same-chunk OPTIONS YEARCUTOFF= windows the SAME step's date literals (flush before tokenize)" {
    defer sas.format.setYearCutoff(1940); // run-scoped global: restore the SAS default for later tests
    // The probe: within ONE step the '…'d LITERAL and the exec-time INFORMAT
    // read must agree. Before the fix the literal was lexed during this blob's
    // tokenize — before the segment loop dispatched the OPTIONS statement — so
    // it windowed under the PRIOR default span (49 → 1949) while the informat
    // (running later) saw 1950 (49 → 2049): one step, two windows. Real SAS
    // windows both under 1950 (lrcon pp.141-142: YEARCUTOFF governs how the
    // data step reads two-digit years, whichever surface reads them).
    try expectPutLog(
        "options yearcutoff=1950;\n" ++
            "data _null_; \n" ++
            "  a='26oct49'd;\n" ++
            "  b=input('01jan49', date9.);\n" ++
            "  y=year(a); z=year(b);\n" ++
            "  put y= z=;\n" ++
            "run;\n",
        "y=2049 z=2049\n",
    );

    // Control: with NO option in play the default span is untouched — the same
    // literal still reads 1949 (1940-2039), so the fix moved only what the
    // option itself moves.
    try expectPutLog(
        "data _null_; \n  y=year('26oct49'd);\n  put y=;\nrun;\n",
        "y=1949\n",
    );

    // Hoisted mid-step OPTIONS: the statement takes effect for its step's
    // compile, so the step's literal windows under its own option too.
    try expectPutLog(
        "data _null_; \n  options yearcutoff=1950;\n  y=year('26oct49'd);\n  put y=;\nrun;\n",
        "y=2049\n",
    );

    // Control for the pre-pass's read-only contract: a NON-numeric value must
    // NOT pre-apply and must NOT be swallowed by the pre-pass's skip —
    // handleGlobal stays the authority that fails LOUD on it (captured
    // reporter, D-003 — never a real aborting run), exactly ONCE (a stray
    // second report would mean the pre-pass started diagnosing), rc 1. The
    // step after the bad option is skipped (the global ERROR arms BUG-errhalt
    // syntax-check — D-024 semantics unchanged by this fix).
    {
        var arena2 = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena2.deinit();
        const a2 = arena2.allocator();
        var diags2 = sas.diag.Diagnostics.init(a2);
        var out2: std.ArrayList(u8) = .empty;
        try interpret(a2, &out2, &diags2,
            "options yearcutoff=banana;\n" ++
                "data _null_; \n  y=1;\n  put y=;\nrun;\n", null);
        try std.testing.expect(diags2.hasErrors());
        const log2 = try diags2.render();
        try std.testing.expectEqual(@as(usize, 1), std.mem.count(u8, log2, "Invalid value for the YEARCUTOFF option."));
        try std.testing.expect(std.mem.indexOf(u8, (try diags2.render()), "y=1") == null); // errhalt skipped it
        try std.testing.expectEqual(@as(u8, 1), testRc(&diags2));
    }
}

test "GH#10 ISS-versionflag: the build-time version is injected and printable" {
    // build.zig wires the options module into THIS module: `-Dversion=` (CI
    // release builds), else `git describe --tags --always`, else "dev". The
    // CLI prints it verbatim as `opensas <version>` on stdout, exit 0 — so it
    // must be non-empty and single-line printable (a stray newline would
    // corrupt the line a bug reporter pastes).
    try std.testing.expect(build_options.version.len > 0);
    for (build_options.version) |c|
        try std.testing.expect(c >= 0x20 and c < 0x7f); // printable ASCII, no control chars
}

test "CALL SYMPUT var resolves in a later step's string literal (BUG-symput)" {
    // step 1 sets &a at run time; step 2's "&a" — unknown to the up-front macro
    // pass — must bind to it before step 2 compiles.
    try expectPutLog(
        "data _null_; \n  call symput(\"a\", \"hello\");\nrun;\n" ++
            "data _null_; \n  x = \"&a\";\n  put x=;\nrun;\n",
        "x=hello\n",
    );
    // symputx numeric value + trailing-dot delimiter inside a string
    try expectPutLog(
        "data _null_; \n  call symputx(\"n\", 42);\nrun;\n" ++
            "data _null_; \n  put \"n is &n.!\";\nrun;\n",
        "n is 42!\n",
    );
}

test "CALL SYMPUT var resolves BARE (unquoted) in a later step's expression (BUG-symputbare)" {
    // `&cnt` outside quotes: the lexer split it into `&` + name, so binding must
    // splice the re-lexed value back in — `n = &cnt + 1` → 7 + 1.
    try expectPutLog(
        "data _null_; \n  call symput(\"cnt\", \"7\");\nrun;\n" ++
            "data _null_; \n  n = &cnt + 1;\n  put n=;\nrun;\n",
        "n=8\n",
    );
    // bare &var in a comparison and a product
    try expectPutLog(
        "data _null_; \n  call symputx(\"m\", 3);\nrun;\n" ++
            "data _null_; \n  if &m > 2 then put \"big\";\n  y = &m * 10;\n  put y=;\nrun;\n",
        "big\ny=30\n",
    );
}

test "global statements: OPTIONS/TITLE/FOOTNOTE/FILENAME/ODS/X accepted, no DATA-step output (G-global)" {
    // TITLE/FOOTNOTE are settings, not statements that print here: a DATA step
    // emits only its own log (titles show atop a *proc* — see G-global-apply).
    try expectPutLog(
        "options nodate;\ntitle \"Rpt\";\nfootnote \"cf\";\ndata _null_;\n  put \"body\";\nrun;\n",
        "body\n",
    );
    // filename / ods / x accepted with no output, between and around a step
    try expectPutLog(
        "filename f \"/tmp/x\";\nods listing;\nx \"echo hi\";\ndata _null_;\n  put \"ok\";\nrun;\nods listing close;\n",
        "NOTE(L3): X statement not executed: opensas does not run OS commands, so anything the command would have created does not exist\n" ++
        "ok\n",
    );
    // a numbered title between two steps is inert until a proc consumes it
    try expectPutLog(
        "data _null_;\n  put \"a\";\nrun;\ntitle2 \"Mid\";\ndata _null_;\n  put \"b\";\nrun;\n",
        "a\nb\n",
    );
}

test "ODS destination wrappers preserve output and unsupported object or trace options fail loud" {
    // Group A: the `ods pdf; … ods pdf close;` wrap (and every other
    // destination/toggle form) runs and still prints the listing — no error.
    try expectRun(
        "data c; input x; datalines;\n1\n;\nrun;\n" ++
            "ods pdf file=\"x.pdf\";\nproc print data=c noobs; run;\nods pdf close;\n" ++
            "ods listing close;\nods listing;\nods html; ods html close;\nods html5;\n" ++
            "ods rtf; ods rtf close;\nods csv; ods excel; ods _all_ close;\n" ++
            "ods results; ods noresults;\nods graphics on; ods graphics off;\nods escapechar='^';\n" ++
            "proc printto; run;\nproc printto log=\"x.log\" print=\"x.lst\"; run;\n" ++
            "proc print data=c noobs; run;\n",
        "x\n\n1\nx\n\n1\n",
    );
    // Group B: captured diagnostics (D-003 — no spawned abort), each naming
    // its own sub-statement.
    inline for (.{
        .{ "ods select MyTable;\n", "ODS: unsupported selection object" },
        .{ "ods exclude MyTable;\n", "ODS: unsupported selection object" },
        .{ "ods output Summary=s;\n", "ODS OUTPUT: unsupported table" },
        .{ "ods trace on / excluded;\n", "ODS TRACE: unsupported option" },
    }) |case| {
        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena.deinit();
        const a = arena.allocator();
        var diags = sas.diag.Diagnostics.init(a);
        var out: std.ArrayList(u8) = .empty;
        try interpret(a, &out, &diags, case[0] ++ "data _null_; x=1; run;\n", null);
        try std.testing.expect(diags.hasErrors());
        try std.testing.expect(std.mem.indexOf(u8, try diags.render(), case[1]) != null);
    }
}

test "BUG-optmissing: OPTIONS MISSING= char prints for a PLAIN missing numeric (PRINT + PUT)" {
    defer sas.io.global_missing = '.'; // module state — restore for later tests
    // core: a missing numeric prints the set char in PROC PRINT and list-PUT;
    // special missings keep their letter; `missing='.'` resets to the default.
    try expectListingLog(
        "options missing='X';\n" ++
            "data a; input id v w; datalines;\n1 . .A\n2 5 3\n;\nrun;\n" ++
            "proc print data=a; run;\n" ++
            "data _null_; x = .; y = ._; put x; put y; run;\n" ++
            "options missing='.';\n" ++
            "proc print data=a; run;\n",
        "Obs   id   v   w\n\n" ++
            "  1    1   X   A\n" ++
            "  2    2   5   3\n" ++
            "Obs   id   v   w\n\n" ++
            "  1    1   .   A\n" ++
            "  2    2   5   3\n",
        "X\n_\n",
    );
    // garbage fails LOUD (captured diagnostic, D-003 — no spawned abort)
    {
        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena.deinit();
        const a = arena.allocator();
        var diags = sas.diag.Diagnostics.init(a);
        var out: std.ArrayList(u8) = .empty;
        try interpret(a, &out, &diags, "options missing=;\ndata _null_; x=1; run;\n", null);
        try std.testing.expect(diags.hasErrors());
        try std.testing.expect(std.mem.indexOf(u8, try diags.render(), "Invalid value for the MISSING option.") != null);
    }
}

test "BUG-inputnosourcefabricates: INPUT with no INFILE and no DATALINES is a loud ERROR, not one fabricated all-missing obs" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var diags = sas.diag.Diagnostics.init(a);
    var out: std.ArrayList(u8) = .empty;
    try interpret(a, &out, &diags, "data d; input x y; run;\nproc print data=d; run;\n", null);
    try std.testing.expect(diags.hasErrors());
    try std.testing.expect(std.mem.indexOf(u8, try diags.render(), "No DATALINES or INFILE statement.") != null);
    // no fabricated observation reaches stdout (the PROC never prints a . . row)
    try std.testing.expect(std.mem.indexOf(u8, out.items, "Obs") == null);
    // a declared-but-EMPTY source (0-line datalines) stays quiet: 0 obs, no error
    var arena2 = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena2.deinit();
    const a2 = arena2.allocator();
    var diags2 = sas.diag.Diagnostics.init(a2);
    var out2: std.ArrayList(u8) = .empty;
    try interpret(a2, &out2, &diags2, "data e; input x; datalines;\n;\nrun;\n", null);
    try std.testing.expect(!diags2.hasErrors());
}

test "GAP-filenameref: FILENAME fileref resolves for INFILE and FILE; PIPE fails loud" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io_ = std.Io.Threaded.global_single_threaded.io();
    const path = "/tmp/opensas_gap_filenameref.txt";
    defer Io.Dir.cwd().deleteFile(io_, path) catch {};
    var diags = sas.diag.Diagnostics.init(a);
    var out: std.ArrayList(u8) = .empty;
    // `file REF;` writes through the fileref, `infile REF;` reads it back.
    try interpret(a, &out, &diags,
        "filename piomf \"/tmp/opensas_gap_filenameref.txt\";\n" ++
            "data _null_; file piomf; put \"via fileref\"; run;\n" ++
            // STAT-INPUT-001: TRUNCOVER — real SAS 9.4 reads this 11-byte record
            // with `$20.` under default FLOWOVER as LOST CARD (0 observations).
            "data back; infile piomf truncover; input line $20.; run;\n" ++
            "proc print data=back; run;\n", io_);
    try std.testing.expect(!diags.hasErrors());
    try std.testing.expect(std.mem.indexOf(u8, out.items, "via fileref") != null);
    // a re-declaration re-binds the fileref (no duplicate-slot leak)
    try std.testing.expectEqualStrings(path, findFileref("piomf").?);
    // PIPE device: no engine → fail LOUD at the FILENAME statement
    {
        var arena2 = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena2.deinit();
        const a2 = arena2.allocator();
        var diags2 = sas.diag.Diagnostics.init(a2);
        var out2: std.ArrayList(u8) = .empty;
        try interpret(a2, &out2, &diags2, "filename piomcmd pipe \"echo hi\";\ndata _null_; x=1; run;\n", null);
        try std.testing.expect(diags2.hasErrors());
        try std.testing.expect(std.mem.indexOf(u8, try diags2.render(), "FILENAME device pipe is not supported") != null);
    }
}

test "BUG-sasautosfilerefreadlate: OPTIONS SASAUTOS=fileref feeds same-chunk autocall" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var diags = sas.diag.Diagnostics.init(a);
    var out: std.ArrayList(u8) = .empty;
    // Macro Language Reference ch.20 p.482 permits a fileref in SASAUTOS=.
    // The FILENAME statement is a preceding global segment, so the read-time
    // OPTIONS scan must resolve AF before this same-chunk invocation searches.
    try interpret(a, &out, &diags,
        "filename af \"tests/autocall\";\n" ++
            "options sasautos=af mautosource;\n" ++
            "%greet(x)\n",
        null);
    try std.testing.expect(!diags.hasErrors());
    try std.testing.expectEqualStrings("Hello x\n", try diags.render());
}

test "BUG-filenameconcatnoop: FILENAME concatenation form fails loud AT the FILENAME statement" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var diags = sas.diag.Diagnostics.init(a);
    var out: std.ArrayList(u8) = .empty;
    // Language Reference: Concepts Table 21.5 (p.517): "FILENAME statement with concatenation" — was a
    // silent no-op; the INFILE then mis-errored as if the REF were undefined.
    try interpret(a, &out, &diags, "filename both ('fa.txt' 'fb.txt');\ndata _null_; infile both; input k $ v; run;\n", null);
    try std.testing.expect(diags.hasErrors());
    const r = try diags.render();
    try std.testing.expect(std.mem.indexOf(u8, r, "FILENAME concatenation") != null);
    // the error names the FILENAME statement (line 1), not the INFILE (line 2)
    try std.testing.expect(std.mem.indexOf(u8, r, "(L1)") != null);
    // a plain single-path FILENAME still registers and reads (control)
    var arena2 = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena2.deinit();
    const a2 = arena2.allocator();
    var diags2 = sas.diag.Diagnostics.init(a2);
    var out2: std.ArrayList(u8) = .empty;
    try interpret(a2, &out2, &diags2, "filename ok 'f4control.txt';\ndata _null_; put \"CONTROL OK\"; run;\n", null);
    try std.testing.expect(!diags2.hasErrors());
    try std.testing.expectEqualStrings("f4control.txt", findFileref("ok").?);
}

test "GAP-liststmt: DATA-step LIST fails LOUD with a clear message (not the misleading assignment error)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var diags = sas.diag.Diagnostics.init(a);
    var out: std.ArrayList(u8) = .empty;
    try interpret(a, &out, &diags, "data a; input x; list; datalines;\n1\n;\nrun;\n", null);
    try std.testing.expect(diags.hasErrors()); // captured (D-003), no spawn
    const log = try diags.render();
    try std.testing.expect(std.mem.indexOf(u8, log, "The LIST statement is not supported") != null);
    try std.testing.expect(std.mem.indexOf(u8, log, "expected '=' in assignment") == null); // the old misdirection is gone
    // a variable NAMED list (`list = 5;`) is not the statement — still parses
    try expectPutLog("data _null_; list = 5; put list; run;\n", "5\n");
}

test "GAP-listingwidth: LINESIZE=/PAGESIZE= captured (inert), garbage fails loud" {
    defer {
        sas.io.global_linesize = 0;
        sas.io.global_pagesize = 0;
    }
    try expectRun(
        "options linesize=64 pagesize=15;\ndata a; x=1; run;\nproc print data=a; run;\n",
        "Obs   x\n\n  1   1\n",
    );
    try std.testing.expectEqual(@as(usize, 64), sas.io.global_linesize);
    try std.testing.expectEqual(@as(usize, 15), sas.io.global_pagesize);
    try expectPutLog("options nodate nonumber linesize=120 pagesize=max nostimer nofullstimer;\ndata _null_; put 'ready'; run;\n", "ready\n");
    try std.testing.expectEqual(@as(usize, 120), sas.io.global_linesize);
    try std.testing.expectEqual(@as(usize, 32767), sas.io.global_pagesize);
    try expectPutLog("options ps=MiN;\ndata _null_; put 'ready'; run;\n", "ready\n");
    try std.testing.expectEqual(@as(usize, 15), sas.io.global_pagesize);
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var diags = sas.diag.Diagnostics.init(a);
    var out: std.ArrayList(u8) = .empty;
    try interpret(a, &out, &diags, "options pagesize=abc;\n", null);
    try std.testing.expect(diags.hasErrors());
    try std.testing.expect(std.mem.indexOf(u8, try diags.render(), "Invalid value for the PAGESIZE option.") != null);
}

test "BUG-marginunitmmpt: OPTIONS margin units accept IN/CM but reject MM/PT" {
    try expectPutLog(
        "options leftmargin=0.5in rightmargin=1cm topmargin=2IN bottommargin=3CM;\n" ++
            "data _null_; put \"ok\"; run;\n",
        "ok\n",
    );

    const Case = struct { src: []const u8, msg: []const u8 };
    const cases = [_]Case{
        .{ .src = "options topmargin=5mm;\n", .msg = "system option mm is not recognized" },
        .{ .src = "options bottommargin=12pt;\n", .msg = "system option pt is not recognized" },
    };
    for (cases) |c| {
        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena.deinit();
        const a = arena.allocator();
        var diags = sas.diag.Diagnostics.init(a);
        var out: std.ArrayList(u8) = .empty;
        try interpret(a, &out, &diags, c.src, null);
        try std.testing.expect(diags.hasErrors());
        const rendered = try diags.render();
        if (std.mem.indexOf(u8, rendered, c.msg) == null) {
            std.debug.print("for {s}: wanted '{s}' in:\n{s}", .{ c.src, c.msg, rendered });
            return error.TestUnexpectedResult;
        }
    }
}

test "BUG-optionsstmtswallow: OPTIONS fails LOUD on typos/unsupported; the inert allowlist + honoured set stay accepted" {
    defer { // restore the module state the honoured arms set
        sas.io.global_obs = std.math.maxInt(usize);
        sas.io.global_firstobs = 1;
        sas.io.global_dkricond = .err;
        sas.io.global_dkrocond = .warn;
        sas.io.global_nobyline = false;
        sas.io.global_sortseq_linguistic = false;
        sas.io.global_missing = '.';
    }
    // ── positive control (the D-014 anti-regression assertion): a realistic
    //    inert bundle + every HONOURED arm parses clean and the program runs.
    try expectRun(
        "options nodate nonumber center pageno=1 msglevel=i compress=yes reuse=no\n" ++
            "  validvarname=v6 fmtsearch=(work sashelp) mprint symbolgen minoperator\n" ++
            "  mindelimiter=',' bufsize=64k sortsize=16m threads stimer source notes\n" ++
            "  nolabel byline replace mergenoby=nowarn varinitchk=note dkricond=warn\n" ++
            "  sortseq=ascii obs=max firstobs=1 errors=1 vnferr;\n" ++
            "data d; x=1; run;\nproc print data=d noobs; run;\n",
        "x\n\n1\n",
    );
    try std.testing.expectEqual(sas.io.CondLevel.warn, sas.io.global_dkricond);
    try expectPutLog("options missing=N; data _null_; x=.; put x; run;\n", "N\n");
    // honoured: the K suffix is a magnitude, not a token to drop — obs=2k = 2048
    try expectPutLog("options obs=2k; data d; x=1; run;\n", "");
    try std.testing.expectEqual(@as(usize, 2048), sas.io.global_obs);

    // GAP-sysparm-opt: ONE session value — the OPTIONS statement writes it,
    // the SYSPARM() function reads it, and a &SYSPARM reference in a LATER
    // step (the chunk after the first `run;`) reads it live. Default "".
    try expectPutLog(
        "options sysparm=\"PROBE123\"; data _null_; sp=sysparm(); put \"FUNCTION=[\" sp \"]\"; run;\n" ++
            "data _null_; mv = \"&sysparm\"; put \"MACRO=[\" mv \"]\"; run;\n",
        "FUNCTION=[PROBE123 ]\nMACRO=[PROBE123 ]\n",
    );
    try expectPutLog("data _null_; sp=sysparm(); put \"DEFAULT=[\" sp \"]\"; run;\n", "DEFAULT=[  ]\n"); // a blank value is one blank, then the list blank (GAP-putlistblank)

    const Case = struct { src: []const u8, msg: []const u8 };
    const cases = [_]Case{
        // a typo on a READ LIMIT — read EVERYTHING before this fix
        .{ .src = "options obbs=2;\n", .msg = "system option obbs is not recognized" },
        .{ .src = "options zzzznotanoption=5;\n", .msg = "system option zzzznotanoption is not recognized" },
        // host-specific Windows X-command policy toggles are not valid here
        .{ .src = "options xwait;\n", .msg = "system option xwait is not recognized" },
        .{ .src = "options noxwait;\n", .msg = "system option noxwait is not recognized" },
        .{ .src = "options xsync;\n", .msg = "system option xsync is not recognized" },
        .{ .src = "options noxsync;\n", .msg = "system option noxsync is not recognized" },
        // result-changing but honoured only in the exec layer → LOUD gap
        .{ .src = "options varinitchk=error;\n", .msg = "system option VARINITCHK=error is not supported" },
        .{ .src = "options mergenoby=warn;\n", .msg = "system option MERGENOBY=warn is not supported" },
        .{ .src = "options noreplace;\n", .msg = "system option NOREPLACE is not supported" },
        .{ .src = "options novnferr;\n", .msg = "system option NOVNFERR is not supported" },
        .{ .src = "options sortseq=danish;\n", .msg = "system option SORTSEQ=danish is not supported" },
        // invalid VALUES on known options
        .{ .src = "options errors=abc;\n", .msg = "Invalid value for the ERRORS option." },
        .{ .src = "options firstobs=0;\n", .msg = "Invalid value for the FIRSTOBS option." },
        .{ .src = "options mergenoby=zzz;\n", .msg = "Invalid value for the MERGENOBY option." },
        .{ .src = "options varinitchk=zzz;\n", .msg = "Invalid value for the VARINITCHK option." },
        .{ .src = "options locale=fr_FR;\n", .msg = "system option LOCALE=fr_FR is not supported" },
        .{ .src = "options locale;\n", .msg = "Invalid value for the LOCALE option." },
        .{ .src = "options validmemname=invalid;\n", .msg = "Invalid value for the VALIDMEMNAME option." },
        .{ .src = "options validmemname=extend;\n", .msg = "system option VALIDMEMNAME=EXTEND is not supported" },
        .{ .src = "options validmemname;\n", .msg = "Invalid value for the VALIDMEMNAME option." },
        .{ .src = "options validvarname=v8;\n", .msg = "Invalid value for the VALIDVARNAME option." },
        .{ .src = "options dkricond=zzz;\n", .msg = "Invalid value for the DKRICOND option." },
    };
    for (cases) |c| {
        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena.deinit();
        const a = arena.allocator();
        var diags = sas.diag.Diagnostics.init(a);
        var out: std.ArrayList(u8) = .empty;
        try interpret(a, &out, &diags, c.src, null);
        try std.testing.expect(diags.hasErrors());
        const rendered = try diags.render();
        if (std.mem.indexOf(u8, rendered, c.msg) == null) {
            std.debug.print("for {s}: wanted '{s}' in:\n{s}", .{ c.src, c.msg, rendered });
            return error.TestUnexpectedResult;
        }
    }
}

test "BUG-opencodestmtswallow: unknown open-code statements fail LOUD naming the statement; the inert allowlist + anonymous fallback stay accepted" {
    // ── positive control (the D-014 anti-regression assertion): the full
    //    inert allowlist interleaved with real steps and globals runs clean.
    //    The `;` inside the DM string must not end the skip early.
    try expectRun(
        "dm 'log;clear';\ngoptions reset=all;\nsasfile work.d load;\ncatname pcats (work);\n" ++
            "options nodate;\ntitle 't';\ndata d; x=1; run;\nrun;\nquit;\nproc print data=d noobs; run;\n",
        "t\nx\n\n1\n",
    );
    // ── BUG-opencodeinvalid: a program with no step is not run as an
    //    anonymous `data _null_` step — each DATA-step statement is an ERROR
    //    (SAS 9.4 ERROR 180-322), and nothing executes.
    try expectRun("x=5; put x=;\n", "");

    const Case = struct { src: []const u8, msg: []const u8 };
    const cases = [_]Case{
        // a typo'd global that used to vanish — the listing was built on the
        // setting that never took effect, at exit 0
        .{ .src = "titl 'Study 06';\ndata d; x=1; run;\n", .msg = "out of proper order: titl (open code)" },
        .{ .src = "data d; x=1; run;\nlibnam raw '/data';\n", .msg = "out of proper order: libnam (open code)" },
        .{ .src = "data d; x=1; run;\nzzzq 5;\n", .msg = "out of proper order: zzzq (open code)" },
        // an open-code assignment between steps is not a statement either
        .{ .src = "data d; x=1; run;\ny = 2;\n", .msg = "out of proper order: y (open code)" },
        // BUG-opencodeinvalid: no step at all, or only macro statements after
        // it — used to run or vanish at exit 0
        .{ .src = "cc=0;\n%put next;\n", .msg = "out of proper order: cc (open code)" },
        .{ .src = "put 'a';\n", .msg = "out of proper order: put (open code)" },
        .{ .src = "options nodate;\nretain z 1;\n", .msg = "out of proper order: retain (open code)" },
        .{ .src = "%let v=1;\nlength a $5;\n", .msg = "out of proper order: length (open code)" },
        .{ .src = "if x then y=1;\n", .msg = "out of proper order: if (open code)" },
        // every statement is reported, not only the first
        .{ .src = "x = 1;\nput 'a';\n", .msg = "out of proper order: put (open code)" },
    };
    // ── ENDSAS: an ordinary step boundary that ends the session NORMALLY
    //    (Language Reference: Concepts p.10, p.487; BUG-endsasexit). Everything before it ran and
    //    printed; nothing after it is read; exit 0 (no diags errors).
    const endsas_cases = [_]struct { src: []const u8, want: []const u8 }{
        // the F4 repro: a trailing endsas; on a complete correct run
        .{ .src = "data d; x=1; run;\nproc print data=d noobs; run;\nendsas;\n", .want = "x\n\n1\n" },
        // mid-program: steps before it printed; later steps never run
        .{ .src = "data d; x=1; run;\nproc print data=d noobs; run;\nendsas;\ndata e; y=2; run;\nproc print data=e noobs; run;\n", .want = "x\n\n1\n" },
        // endsas FIRST: nothing runs at all, still exit 0
        .{ .src = "endsas;\ndata d; x=1; run;\n", .want = "" },
    };
    for (endsas_cases) |c| {
        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena.deinit();
        const a = arena.allocator();
        var diags = sas.diag.Diagnostics.init(a);
        var out: std.ArrayList(u8) = .empty;
        try interpret(a, &out, &diags, c.src, null);
        try std.testing.expect(!diags.hasErrors()); // NORMAL termination — exit 0
        try std.testing.expectEqualStrings(c.want, out.items);
    }
    // ── ENDSAS mid-STEP (BUG-endsasmidstep, QA tick322 F5): the same ordinary
    //    step boundary INSIDE a step — the step runs with the statements
    //    before it (the listing prints), the session ends, nothing after is
    //    read, exit 0. Pre-fix the PROC loop's fail-loud ate it: listing lost
    //    AND the post-endsas steps ran (the error went to g_failed, so
    //    errhalt never engaged). Assert BOTH no-diags and no-g_failed.
    const mid_cases = [_]struct { src: []const u8, want: []const u8 }{
        // the F5 repro: endsas inside a PROC PRINT step
        .{ .src = "data d; x=1; run;\nproc print data=d noobs;\nendsas;\nrun;\ndata e; y=2; run;\nproc print data=e noobs; run;\n", .want = "x\n\n1\n" },
        // mid-DATA-step: the step's statements before endsas run (d is
        // written), then the session ends — nothing prints, exit 0
        .{ .src = "data d; x=1;\nendsas;\nrun;\nproc print data=d noobs; run;\n", .want = "" },
        // positive control: `endsas = 5;` is a plain ASSIGNMENT (the `=`
        // guard) — the session does NOT end, the print after it runs
        .{ .src = "data d; endsas = 5; run;\nproc print data=d noobs; run;\n", .want = "endsas\n\n     5\n" },
    };
    for (mid_cases) |c| {
        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena.deinit();
        const a = arena.allocator();
        var diags = sas.diag.Diagnostics.init(a);
        var out: std.ArrayList(u8) = .empty;
        g_failed = false;
        try interpret(a, &out, &diags, c.src, null);
        try std.testing.expect(!diags.hasErrors() and !g_failed); // NORMAL termination — exit 0
        try std.testing.expectEqualStrings(c.want, out.items);
    }
    // an ERROR before endsas still exits nonzero — endsas is not an eraser
    {
        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena.deinit();
        const a = arena.allocator();
        var diags = sas.diag.Diagnostics.init(a);
        var out: std.ArrayList(u8) = .empty;
        try interpret(a, &out, &diags, "data d; x=1; run;\nzzzq 5;\nendsas;\nproc print data=d noobs; run;\n", null);
        try std.testing.expect(diags.hasErrors());
        try std.testing.expectEqualStrings("", out.items); // errhalt + endsas: nothing after zzzq ran
    }
    for (cases) |c| {
        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena.deinit();
        const a = arena.allocator();
        var diags = sas.diag.Diagnostics.init(a);
        var out: std.ArrayList(u8) = .empty;
        try interpret(a, &out, &diags, c.src, null);
        try std.testing.expect(diags.hasErrors());
        const rendered = try diags.render();
        if (std.mem.indexOf(u8, rendered, c.msg) == null) {
            std.debug.print("for {s}: wanted '{s}' in:\n{s}", .{ c.src, c.msg, rendered });
            return error.TestUnexpectedResult;
        }
    }
    // ── in-position semantics (SAS batch): steps BEFORE the bad statement ran;
    //    the error errhalt-skips every LATER step (BUG-errhalt).
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var diags = sas.diag.Diagnostics.init(a);
    var out: std.ArrayList(u8) = .empty;
    try interpret(a, &out, &diags, "data d; x=1; run;\nproc print data=d noobs; run;\nzzzq 5;\nproc print data=d noobs; run;\n", null);
    try std.testing.expect(diags.hasErrors());
    try std.testing.expectEqualStrings("x\n\n1\n", out.items); // printed once, not twice
}

test "BUG-missingstmtwrongclass: open-code MISSING is a NAMED rc-2 gap (was rc-1 'not valid in open code'); `missing =` stays the generic error" {
    // The MISSING statement declares special missing values (Language Reference: Concepts printed
    // p.519, a worked example shown TWICE) — VALID SAS real SAS runs clean, so
    // refusing it is OUR gap: rc 2 (D-009), with a message naming
    // MISSING, identical to parser.zig's DATA-step arm (D-009 consistency rule).
    {
        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena.deinit();
        const a = arena.allocator();
        resetRcSignals();
        var diags = sas.diag.Diagnostics.init(a);
        var out: std.ArrayList(u8) = .empty;
        try interpret(a, &out, &diags, "data d; x=1; run;\nmissing A;\n", null);
        try std.testing.expect(diags.hasErrors());
        const rendered = try diags.render();
        try std.testing.expect(std.mem.indexOf(u8, rendered, "the MISSING statement (special missing values) is not supported") != null);
        try std.testing.expect(std.mem.indexOf(u8, rendered, "not valid in open code") == null); // the OLD misclass is gone
        try std.testing.expectEqual(@as(u8, 2), testRc(&diags));
    }
    // `missing = 5;` in open code is not the statement — keeps the generic
    // open-code error at rc 1 (the `=` guard).
    {
        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena.deinit();
        const a = arena.allocator();
        resetRcSignals();
        var diags = sas.diag.Diagnostics.init(a);
        var out: std.ArrayList(u8) = .empty;
        try interpret(a, &out, &diags, "data d; x=1; run;\nmissing = 5;\n", null);
        try std.testing.expect(diags.hasErrors());
        try std.testing.expect(std.mem.indexOf(u8, try diags.render(), "out of proper order: missing (open code)") != null);
        try std.testing.expectEqual(@as(u8, 1), testRc(&diags));
    }
}

test "BUG-xstmtopencodesplit: open-code X (quoted AND bare-name) and open-code DM redirection NOTE (D-022); windowing DM stays silent (GH#83)" {
    const noteCount = struct {
        fn f(diags: *const sas.diag.Diagnostics, needle: []const u8) usize {
            var n: usize = 0;
            for (diags.list.items) |d| {
                if (d.severity == .note and std.mem.indexOf(u8, d.message, needle) != null) n += 1;
            }
            return n;
        }
    }.f;

    // Open-code X in BOTH spellings notes and does not errhalt. The bare-name
    // form (`x mkdir "…";`) is the split itself: mid-step it sailed through,
    // in open code it used to ERROR "not valid in open code" rc 1 — one
    // recognizer now (parser.zig's x/dm arm and main.zig's isXStmt agree).
    {
        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena.deinit();
        const a = arena.allocator();
        var diags = sas.diag.Diagnostics.init(a);
        var out: std.ArrayList(u8) = .empty;
        try interpret(a, &out, &diags, "data t; a=1; run;\n" ++
            "x \"mkdir /tmp/gh83_quoted_never\";\n" ++
            "x mkdir \"/tmp/gh83_bare_never\";\n" ++
            "proc print data=t noobs; run;\n", null);
        try std.testing.expect(!diags.hasErrors()); // NOTEs, never an ERROR — rc stays 0
        try std.testing.expectEqualStrings("a\n\n1\n", out.items); // the steps AROUND the X statements ran
        try std.testing.expectEqual(@as(usize, 2), noteCount(&diags, "X statement not executed"));
    }
    // Open-code DM log-redirection notes — dm_statement.sas's last-line case,
    // unreachable from the parser-only fix (the inert skip is main.zig's).
    {
        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena.deinit();
        const a = arena.allocator();
        var diags = sas.diag.Diagnostics.init(a);
        var out: std.ArrayList(u8) = .empty;
        try interpret(a, &out, &diags, "data t; a=1; run;\ndm log \"file '/tmp/gh83_never_written.log' replace;\";\nproc print data=t noobs; run;\n", null);
        try std.testing.expect(!diags.hasErrors());
        try std.testing.expectEqual(@as(usize, 1), noteCount(&diags, "DM statement not executed"));
    }
    // …but a file holding ONLY that line falls back to the anonymous
    // `data _null_` run, whose parser arm notes the very same statement — the
    // segmenter must NOT note it a second time.
    {
        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena.deinit();
        const a = arena.allocator();
        var diags = sas.diag.Diagnostics.init(a);
        var out: std.ArrayList(u8) = .empty;
        try interpret(a, &out, &diags, "dm log \"file '/tmp/gh83_never_written.log' replace;\";\n", null);
        try std.testing.expect(!diags.hasErrors());
        try std.testing.expectEqual(@as(usize, 1), noteCount(&diags, "DM statement not executed"));
    }
    // NEGATIVE CONTROL, and the load-bearing one: the open-code windowing
    // idiom stays SILENT — the DM predicate matches WHOLE WORDS, so the
    // "out" inside "output;clear" must not fire it (the commonest DM idiom
    // in the corpus would note for nothing).
    {
        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena.deinit();
        const a = arena.allocator();
        var diags = sas.diag.Diagnostics.init(a);
        var out: std.ArrayList(u8) = .empty;
        try interpret(a, &out, &diags, "data t; a=1; run;\ndm 'log;clear;output;clear';\nproc print data=t noobs; run;\n", null);
        try std.testing.expect(!diags.hasErrors());
        try std.testing.expectEqual(@as(usize, 0), diags.count());
        try std.testing.expectEqualStrings("a\n\n1\n", out.items);
    }
}

test "TITLE/FOOTNOTE print atop/below a proc listing and persist across procs (G-global-apply)" {
    // title atop the PRINT table, footnote below; both persist to the 2nd proc.
    try expectRun(
        \\data d;
        \\  input x;
        \\  datalines;
        \\1
        \\2
        \\;
        \\run;
        \\title "Rpt";
        \\footnote "cf";
        \\proc print data=d noobs; run;
        \\proc print data=d noobs; run;
    ,
        "Rpt\nx\n\n1\n2\ncf\nRpt\nx\n\n1\n2\ncf\n",
    );
    // `title;` clears every line, so a later proc has no title
    try expectRun(
        \\data d;
        \\  input x;
        \\  datalines;
        \\1
        \\;
        \\run;
        \\title "Gone";
        \\title;
        \\proc print data=d noobs; run;
    ,
        "x\n\n1\n",
    );
}

test "PROC PRINT FORMAT special lists override stored formats and respect assignment order" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var out: std.ArrayList(u8) = .empty;
    var d = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &d, "data d; label='case'; x=0.98771303566856; y=2.125; format x y 5.1; run;\n" ++
        "proc print data=d noobs; format _numeric_ best32. y 5.2; run;\n", null);
    try std.testing.expect(!d.hasErrors());
    try std.testing.expect(std.mem.indexOf(u8, out.items, "case") != null);
    try std.testing.expect(std.mem.indexOf(u8, out.items, "0.98771303566856") != null);
    try std.testing.expect(std.mem.indexOf(u8, out.items, "2.13") != null);
}

test "put with a format, and a format statement applied by PROC PRINT (F1)" {
    // put statement with trailing format specs
    try expectPutLog(
        "data _null_; \n  x = 3.14159;\n  put x 8.2;\nrun;\n",
        "    3.14\n",
    );
    // `format` statement → the display format PROC PRINT renders
    try expectRun(
        \\data have;
        \\  input x;
        \\  format x comma8.2;
        \\  datalines;
        \\1234.5
        \\;
        \\run;
        \\proc print data=have;
        \\run;
        \\
    ,
        "Obs          x\n\n  1   1,234.50\n",
    );
}

test "retain + input + datalines drives the loop" {
    try expectPutLog(
        "data _null_; \n  retain t 0;\n  input x;\n  t = t + x;\n  put \"t=\" t;\n  datalines;\n1\n2\n3\n;\nrun;\n",
        "t=1\nt=3\nt=6\n",
    );
}

test "two steps: set reads the first step's dataset, then proc print" {
    try expectPutLog(
        \\data nums;
        \\  input v;
        \\  datalines;
        \\5
        \\7
        \\;
        \\run;
        \\data _null_; 
        \\  set nums;
        \\  put "v=" v;
        \\run;
        \\
    ,
        "v=5\nv=7\n",
    );
}

test "stepStarts ignores a `data`-named assignment target" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var diags = sas.diag.Diagnostics.init(a);
    const toks = try sas.lexer.tokenize(a, "data _null_; data = 1; run;", &diags);
    const starts = try stepStarts(a, toks);
    try std.testing.expectEqual(@as(usize, 1), starts.len); // only the leading `data`
}

test "unsupported PROC/CALL fails loud (CLIN-failloud)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var out: std.ArrayList(u8) = .empty;

    // an unsupported PROC sets the fail flag → main exits non-zero. The fail-loud
    // message is captured (not stderr) in a test build (TEST-quietnoise).
    g_failed = false;
    g_test_last_err = "";
    var d1 = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &d1, "proc bogus data=x; run;", null);
    try std.testing.expect(g_failed);
    try std.testing.expect(std.mem.indexOf(u8, g_test_last_err, "bogus") != null);

    // an unsupported CALL routine reports an ERROR diagnostic (hasErrors → exit)
    out.clearRetainingCapacity();
    var d2 = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &d2, "data _null_;\n  call bogusroutine(1);\nrun;\n", null);
    try std.testing.expect(d2.hasErrors());

    // a supported program stays clean — no false failure
    g_failed = false;
    out.clearRetainingCapacity();
    var d3 = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &d3, "data _null_;\n  x = 1;\n  put x=;\nrun;\n", null);
    try std.testing.expect(!g_failed and !d3.hasErrors());
}

test "GAP-procprint: bad var / char SUM are user ERRORs (rc=1); unknown option is a gap (rc=2); ID replaces Obs" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var out: std.ArrayList(u8) = .empty;

    // F3: a `var` naming no column is a typo that would silently drop a clinical
    // column → user ERROR via the captured reporter (rc=1), no output printed.
    var d1 = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &d1, "data d; id=1; x=2; output; run;\nproc print data=d; var id nosuchvar x; run;\n", null);
    try std.testing.expect(d1.hasErrors());
    try std.testing.expect(std.mem.indexOf(u8, try d1.render(), "NOSUCHVAR not found") != null);
    try std.testing.expectEqualStrings("", out.items); // step stopped before printing

    // F2: summing a character column is a type error (was a bogus 0/==== total).
    out.clearRetainingCapacity();
    var d2 = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &d2, "data d; c=\"AB\"; output; run;\nproc print data=d; var c; sum c; run;\n", null);
    try std.testing.expect(d2.hasErrors());
    try std.testing.expect(std.mem.indexOf(u8, try d2.render(), "does not match type prescribed") != null);

    // F4: an unrecognized PROC PRINT option is no longer swallowed — fail loud as
    // an opensas gap (rc=2, captured in g_test_last_err in a test build).
    g_failed = false;
    g_test_last_err = "";
    out.clearRetainingCapacity();
    var d3 = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &d3, "data d; x=1; output; run;\nproc print data=d frobnicate; var x; run;\n", null);
    try std.testing.expect(g_failed);
    try std.testing.expect(std.mem.indexOf(u8, g_test_last_err, "frobnicate") != null);

    // F1: `id` suppresses the Obs column (id var leftmost); clean run, no output loss.
    g_failed = false;
    out.clearRetainingCapacity();
    var d4 = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &d4, "data d; input s $ v; datalines;\nX 5\n;\nrun;\nproc print data=d; id s; var v; run;\n", null);
    try std.testing.expect(!g_failed and !d4.hasErrors());
    try std.testing.expect(std.mem.indexOf(u8, out.items, "Obs") == null); // Obs replaced by id
}

test "PROCBY-printfreq: PRINT BY DESCENDING honored (unsorted-per-spec loud) / FREQ BY sections; plain PRINT BY sections" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const mk = "data d; do g = 1 to 2; x = g; output; end; run;\n";

    // plain BY baseline: sectioned listing, no errors (no regression)
    {
        var out: std.ArrayList(u8) = .empty;
        var d = sas.diag.Diagnostics.init(a);
        try interpret(a, &out, &d, mk ++ "proc print data=d; by g; run;", null);
        try std.testing.expect(!d.hasErrors());
        try std.testing.expect(std.mem.indexOf(u8, out.items, "g=1") != null);
        try std.testing.expect(std.mem.indexOf(u8, out.items, "g=2") != null);
    }
    // PRINT BY DESCENDING on DESCENDING-sorted data → sections, largest first
    // (GAP-procbydescending — was: loud "plain ascending BY only").
    {
        var out: std.ArrayList(u8) = .empty;
        var d = sas.diag.Diagnostics.init(a);
        try interpret(a, &out, &d, mk ++ "proc sort data=d out=dd; by descending g; run;\nproc print data=dd; by descending g; run;", null);
        try std.testing.expect(!d.hasErrors());
        const p2 = std.mem.indexOf(u8, out.items, "g=2").?;
        const p1 = std.mem.indexOf(u8, out.items, "g=1").?;
        try std.testing.expect(p2 < p1);
    }
    // PRINT BY DESCENDING on ASCENDING data → loud ERROR naming the direction
    // (the sortedness guard flips per key; the printTable guard reports through
    // `diags` at rc 1 — DEC-abortrcvsD009 — the BUG-printbyunsorted contract).
    {
        resetRcSignals();
        var out: std.ArrayList(u8) = .empty;
        var d = sas.diag.Diagnostics.init(a);
        try interpret(a, &out, &d, mk ++ "proc print data=d; by descending g; run;", null);
        try std.testing.expect(std.mem.indexOf(u8, try d.render(), "not sorted in descending sequence") != null);
        try std.testing.expectEqual(@as(u8, 1), testRc(&d));
        try std.testing.expect(std.mem.indexOf(u8, out.items, "Obs") == null);
    }
    // FREQ BY produces separate tables, including missing groups (NOTE-freqallmissnone).
    {
        var out: std.ArrayList(u8) = .empty;
        var d = sas.diag.Diagnostics.init(a);
        try interpret(a, &out, &d, mk ++ "proc freq data=d; by g; tables x; run;", null);
        try std.testing.expect(!d.hasErrors());
        try std.testing.expect(std.mem.indexOf(u8, out.items, "g=1") != null);
        try std.testing.expect(std.mem.indexOf(u8, out.items, "g=2") != null);
    }
}

test "BUG-byvarnotfound: PRINT BY on an unknown variable fails loud; valid BY unchanged" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const mk = "data d; do g = 1 to 2; x = g; output; end; run;\n";

    // `by nosuch;` → captured ERROR "Variable NOSUCH not found.", no listing
    // (was: flat section, empty BY line, rc 0 — the lost-BY-line class).
    {
        var out: std.ArrayList(u8) = .empty;
        var d = sas.diag.Diagnostics.init(a);
        try interpret(a, &out, &d, mk ++ "proc print data=d; by nosuch; run;", null);
        try std.testing.expect(d.hasErrors());
        try std.testing.expect(std.mem.indexOf(u8, try d.render(), "NOSUCH not found") != null);
        try std.testing.expect(std.mem.indexOf(u8, out.items, "Obs") == null);
    }
    // partially valid `by g nosuch;` → fails loud on NOSUCH, not silently by g alone
    {
        var out: std.ArrayList(u8) = .empty;
        var d = sas.diag.Diagnostics.init(a);
        try interpret(a, &out, &d, mk ++ "proc print data=d; by g nosuch; run;", null);
        try std.testing.expect(d.hasErrors());
        try std.testing.expect(std.mem.indexOf(u8, try d.render(), "NOSUCH not found") != null);
        try std.testing.expect(std.mem.indexOf(u8, out.items, "Obs") == null);
    }
    // valid BY still sections (no regression from the new branch)
    {
        var out: std.ArrayList(u8) = .empty;
        var d = sas.diag.Diagnostics.init(a);
        try interpret(a, &out, &d, mk ++ "proc print data=d; by g; run;", null);
        try std.testing.expect(!d.hasErrors());
        try std.testing.expect(std.mem.indexOf(u8, out.items, "g=1") != null);
        try std.testing.expect(std.mem.indexOf(u8, out.items, "g=2") != null);
    }
}

test "GH#15 ISS-readonlyguard: output access to ACCESS=READONLY libref fails loud; reads pass" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const ro = "libname src \"/tmp/opensas_gh15_nodir\" access=readonly;\n";
    const RO = "read-only library";

    // (1) DATA SRC.NEW — CREATING a member in a read-only libref → captured ERROR
    // (was: silent exit 0). The data-step write routes through Library.put.
    {
        var out: std.ArrayList(u8) = .empty;
        var d = sas.diag.Diagnostics.init(a);
        try interpret(a, &out, &d, ro ++ "data src.new; x = 1; run;", null);
        try std.testing.expect(d.hasErrors());
        try std.testing.expect(std.mem.indexOf(u8, try d.render(), RO) != null);
    }
    // (2) PROC SORT DATA=SRC.EC (no OUT=) — IN-PLACE mutation of a read-only member
    // → captured ERROR (was: silent in-memory sort, exit 0). This path never hits
    // Library.put, so it is guarded at the PROC SORT dispatch.
    {
        var out: std.ArrayList(u8) = .empty;
        var d = sas.diag.Diagnostics.init(a);
        try interpret(a, &out, &d, ro ++ "proc sort data=src.ec; by x; run;", null);
        try std.testing.expect(d.hasErrors());
        try std.testing.expect(std.mem.indexOf(u8, try d.render(), RO) != null);
    }
    // (3) READ access is untouched: a SET of a read-only member emits NO read-only
    // ERROR (the member simply isn't loaded here, so a warn/skip at most).
    {
        var out: std.ArrayList(u8) = .empty;
        var d = sas.diag.Diagnostics.init(a);
        try interpret(a, &out, &d, ro ++ "data work.x; set src.ec; run;", null);
        try std.testing.expect(std.mem.indexOf(u8, try d.render(), RO) == null);
    }
    // (4) PROC SORT ... OUT=WORK.s reading a read-only source writes to WORK, not
    // the source → NO read-only ERROR (only in-place / output-to-readonly aborts).
    {
        var out: std.ArrayList(u8) = .empty;
        var d = sas.diag.Diagnostics.init(a);
        try interpret(a, &out, &d, ro ++ "proc sort data=src.ec out=work.s; by x; run;", null);
        try std.testing.expect(std.mem.indexOf(u8, try d.render(), RO) == null);
    }
}

test "BUG-libnamedircreate (GH#118a): OPTIONS DLCREATEDIR/NODLCREATEDIR are recognized system options" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // (was: "ERROR: system option dlcreatedir is not recognized", rc 1 — the
    // reject site this ticket's part (a) is about.)
    for ([_][]const u8{ "dlcreatedir", "nodlcreatedir" }) |opt| {
        var out: std.ArrayList(u8) = .empty;
        var d = sas.diag.Diagnostics.init(a);
        const src = try std.fmt.allocPrint(a, "options {s}; data _null_; put 'ok'; run; %put SYSERR=&syserr;", .{opt});
        try interpret(a, &out, &d, src, null);
        try std.testing.expect(!d.hasErrors());
        try std.testing.expect(!diagHas(&d, "is not recognized"));
        try std.testing.expect(std.mem.indexOf(u8, try d.render(), "SYSERR=0") != null); // %PUT logs, never to `out`
    }
}

test "BUG-libnamedircreate (GH#118b, the serious half): a directory LIBNAME whose target is missing is REFUSED, not silently created; DLCREATEDIR makes it work" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io_ = std.testing.io;

    // WITHOUT dlcreatedir (the default): real SAS 9.4M9 (measured on ODA) —
    // `NOTE: Library X does not exist.` at the LIBNAME, then the write ERRORS
    // with the SAME wording, now ERROR (&syserr=1012) — never the pre-existing
    // "Libref X is not assigned." (sql.zig), which is for a libref the program
    // never assigned at all; here the LIBNAME DID execute. The directory must
    // NEVER be auto-vivified — that was the actual bug: a typo'd libref path
    // ran clean at rc 0 and the path silently appeared on disk.
    {
        var dir = std.testing.tmpDir(.{});
        defer dir.cleanup();
        const root = try dir.dir.realPathFileAlloc(io_, ".", a);
        const target = try std.fmt.allocPrint(a, "{s}/sub", .{root});
        var out: std.ArrayList(u8) = .empty;
        var d = sas.diag.Diagnostics.init(a);
        const src = try std.fmt.allocPrint(a, "libname x \"{s}\"; data x.t; v=1; run; %put SYSERR=&syserr;", .{target});
        try interpret(a, &out, &d, src, io_);
        const log = try d.render();
        try std.testing.expect(std.mem.indexOf(u8, log, "NOTE: Library X does not exist.") != null);
        try std.testing.expect(std.mem.indexOf(u8, log, "ERROR: Library X does not exist.") != null);
        try std.testing.expectEqual(@as(u8, 1), processExitCode(&d)); // user error, not an opensas gap
        try std.testing.expect(std.mem.indexOf(u8, log, "SYSERR=1012") != null); // %PUT logs, never to `out`
        try std.testing.expectError(error.FileNotFound, dir.dir.access(io_, "sub", .{}));
    }

    // WITH `options dlcreatedir;`: real SAS creates the missing levels right
    // there (`NOTE: Library X was created.`) and the write goes through clean.
    {
        var dir = std.testing.tmpDir(.{});
        defer dir.cleanup();
        const root = try dir.dir.realPathFileAlloc(io_, ".", a);
        const target = try std.fmt.allocPrint(a, "{s}/sub", .{root});
        var out: std.ArrayList(u8) = .empty;
        var d = sas.diag.Diagnostics.init(a);
        const src = try std.fmt.allocPrint(a, "options dlcreatedir; libname x \"{s}\"; data x.t; v=1; run; %put SYSERR=&syserr;", .{target});
        try interpret(a, &out, &d, src, io_);
        try std.testing.expect(!d.hasErrors());
        try std.testing.expect(diagHas(&d, "Library X was created."));
        try std.testing.expect(!diagHas(&d, "does not exist"));
        try std.testing.expect(std.mem.indexOf(u8, try d.render(), "SYSERR=0") != null); // %PUT logs, never to `out`
        try dir.dir.access(io_, "sub", .{}); // the directory now exists
    }
}

test "BUG-libnamexmkdir: an inert X statement stands the missing-directory check down, so `x \"mkdir d\"; libname d \"d\";` still writes" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io_ = std.testing.io;

    // GH#118b made a missing directory refuse every write. Right for a typo —
    // but it also broke the one pattern that DID work before: `X "mkdir d"` to
    // stage the directory. D-022 makes X inert, so the directory never
    // appears, and dcreate() is unsupported, leaving a program no way at all
    // to create one. Once we have declined an OS command we cannot tell "typo"
    // from "we refused to make this", so the check stands down for the rest of
    // the run and the write path creates it, as it did before GH#118.
    {
        var dir = std.testing.tmpDir(.{});
        defer dir.cleanup();
        const root = try dir.dir.realPathFileAlloc(io_, ".", a);
        const target = try std.fmt.allocPrint(a, "{s}/sub", .{root});
        var out: std.ArrayList(u8) = .empty;
        var d = sas.diag.Diagnostics.init(a);
        const src = try std.fmt.allocPrint(a, "x \"mkdir sub\"; libname x \"{s}\"; data x.t; v=1; run; %put SYSERR=&syserr;", .{target});
        try interpret(a, &out, &d, src, io_);
        const log = try d.render();
        // The X NOTE still fires: the user is told the command did not run.
        try std.testing.expect(std.mem.indexOf(u8, log, "X statement not executed") != null);
        // But the libref is not condemned and the write goes through. Match the
        // LIBRARY line specifically: the X NOTE itself ends "...does not exist",
        // so a bare substring check here would always trip.
        try std.testing.expect(!diagHas(&d, "Library X does not exist."));
        try std.testing.expectEqual(@as(u8, 0), processExitCode(&d));
        try std.testing.expect(std.mem.indexOf(u8, log, "SYSERR=0") != null);
        try dir.dir.access(io_, "sub/t.sas7bdat", .{});
    }

    // Same program WITHOUT the X statement: the GH#118b check must still bite,
    // because that is the typo case it exists for.
    {
        var dir = std.testing.tmpDir(.{});
        defer dir.cleanup();
        const root = try dir.dir.realPathFileAlloc(io_, ".", a);
        const target = try std.fmt.allocPrint(a, "{s}/sub", .{root});
        var out: std.ArrayList(u8) = .empty;
        var d = sas.diag.Diagnostics.init(a);
        const src = try std.fmt.allocPrint(a, "libname x \"{s}\"; data x.t; v=1; run;", .{target});
        try interpret(a, &out, &d, src, io_);
        try std.testing.expect(diagHas(&d, "Library X does not exist."));
        try std.testing.expectEqual(@as(u8, 1), processExitCode(&d));
        try std.testing.expectError(error.FileNotFound, dir.dir.access(io_, "sub", .{}));
    }
}

test "writeLibOutputs skips read-only-loaded inputs, persists created datasets (E-sas7write-noreadback)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    // `src.nums` was loaded read-only; `target.sorted` was created this run.
    const loaded = try a.create(sas.dataset.Dataset);
    loaded.* = sas.dataset.Dataset.init(a, "src.nums");
    loaded.read_only_loaded = true;
    const created = try a.create(sas.dataset.Dataset);
    created.* = sas.dataset.Dataset.init(a, "target.sorted");
    loaded.read_only_loaded = true; // as loadLibInputs stamps it
    const loaded_ro = [_]*sas.dataset.Dataset{loaded};

    try std.testing.expect(!shouldPersist(loaded, &loaded_ro)); // read-only input → not re-written
    try std.testing.expect(shouldPersist(created, &loaded_ro)); // created → persisted

    // A `data src.nums; …;` re-creates the name as a NEW object → persisted again.
    const replaced = try a.create(sas.dataset.Dataset);
    replaced.* = sas.dataset.Dataset.init(a, "src.nums");
    try std.testing.expect(shouldPersist(replaced, &loaded_ro));

    // Changed IN PLACE (PROC SQL DML keeps the pointer, clears the flag) →
    // persisted (BUG-sqldisklibwriteback).
    loaded.read_only_loaded = false;
    try std.testing.expect(shouldPersist(loaded, &loaded_ro));
}

test "GAP-xport0colskip: a 0-variable dataset refuses BOTH writes LOUDLY (no phantom CSV); 1-column control still writes" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io_ = std.Io.Threaded.global_single_threaded.io();
    const lr = Libref{ .name = "o", .dir = "/tmp/opensas_0col", .readonly = false };

    // 0 columns: real SAS CREATES the set with a bare NOTE (Macro Language Ref,
    // SYSDATASTEPPHASE ex. 2, printed p. 246/pdf 261 — "NOTE: The data set
    // WORK.NULL has 1 observations and 0 variables."), so the set lives; only
    // the native write refuses, and it must be LOUD (a silent skip is the no-op
    // house rules forbid; cf3fecc6 sibling = ERROR). SEV-zerocolrefusal kept
    // exit 2: p.246 is a WORK set and that program already exits 0 here, so the
    // citation and this refusal are about different layers (see writeMember).
    // 1 observation, 0 variables — the documented shape exactly.
    const empty = try a.create(sas.dataset.Dataset);
    empty.* = sas.dataset.Dataset.init(a, "o.empty");
    try empty.appendRow(&.{});
    // A leftover from an earlier run would make the two absence assertions below
    // pass or fail for the wrong reason — start from a known-clean directory.
    Io.Dir.cwd().deleteFile(io_, "/tmp/opensas_0col/empty.sas7bdat") catch {};
    Io.Dir.cwd().deleteFile(io_, "/tmp/opensas_0col/empty.csv") catch {};
    g_failed = false;
    g_test_last_err = "";
    try writeMember(a, io_, lr, "empty", empty);
    try std.testing.expect(g_failed); // → exit 2 (D-009 gap), never exit 0
    try std.testing.expect(std.mem.indexOf(u8, g_test_last_err, "0-variable") != null);
    try std.testing.expectError(error.FileNotFound, Io.Dir.cwd().access(io_, "/tmp/opensas_0col/empty.sas7bdat", .{}));

    // BUG-csvzerocolphantom: NEITHER file may exist. The CSV used to be written
    // as two bytes ("\n\n") that reloaded as one phantom VAR1 column with 0
    // observations — the observation lost AND a variable fabricated. CSV has no
    // encoding for 0 variables (io.writeCsvImpl explains both grounds), so the
    // writer refuses and the sidecar is no longer created; that reload lie is
    // pinned directly on the two bytes by io.zig's BUG-csvzerocolphantom test,
    // so it stays proven rather than merely asserted here.
    try std.testing.expectError(error.FileNotFound, Io.Dir.cwd().access(io_, "/tmp/opensas_0col/empty.csv", .{}));
    try std.testing.expect(std.mem.indexOf(u8, g_test_last_err, "does NOT survive") != null);

    // Control: a normal 1-column member must NOT move — writes, no fail-loud.
    const ctrl = try a.create(sas.dataset.Dataset);
    ctrl.* = sas.dataset.Dataset.init(a, "o.ctrl");
    _ = try ctrl.addColumn("x", .num);
    try ctrl.appendRow(&.{.{ .num = 1 }});
    g_failed = false;
    try writeMember(a, io_, lr, "ctrl", ctrl);
    try std.testing.expect(!g_failed);
    const s7 = try Io.Dir.cwd().readFileAlloc(io_, "/tmp/opensas_0col/ctrl.sas7bdat", a, max_file);
    const back = try sas.io.readSas7bdat(a, s7, "o.ctrl"); // and it reads back
    try std.testing.expectEqual(@as(usize, 1), back.columns.items.len);
    g_failed = false; // leave the global clean for later tests
}

test "BUG-iostreamclobber: stdout writer is STREAMING, never positional" {
    // Positional mode pwrites at a tracked offset starting at 0 — under
    // `sas prog > log 2>&1` that collides with stderr's own offset-0 start and
    // silently clobbers output. Streaming writes at the shared OS position.
    var buf: [64]u8 = undefined;
    const w = stdoutWriter(std.testing.io, &buf);
    try std.testing.expect(w.mode == .streaming);
}

fn diagHas(d: *const sas.diag.Diagnostics, needle: []const u8) bool {
    for (d.list.items) |it| if (std.mem.indexOf(u8, it.message, needle) != null) return true;
    return false;
}

fn diagCount(d: *const sas.diag.Diagnostics, needle: []const u8) usize {
    var n: usize = 0;
    for (d.list.items) |it| {
        if (std.mem.indexOf(u8, it.message, needle) != null) n += 1;
    }
    return n;
}

test "FILE libref serves only the file's own member name + applies sibling .labels (BUG-filelibrefmember)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io_ = std.Io.Threaded.global_single_threaded.io();

    // A .sas7bdat + .labels sidecar, and an XPT whose STAMPED member name
    // ("flm") deliberately differs from the filename stem ("opensas_flm").
    var ds = sas.dataset.Dataset.init(a, "flm");
    _ = try ds.addColumn("usubjid", .char);
    _ = try ds.addColumn("age", .num);
    try ds.appendRow(&.{ .{ .str = "S1" }, .{ .num = 34 } });
    ds.setLabel("usubjid", "Unique Subject");
    ds.setFormat("age", "3.");
    const s7 = "/tmp/flm_ae.sas7bdat";
    const s7l = "/tmp/flm_ae.labels";
    const xp = "/tmp/opensas_flm.xpt";
    defer Io.Dir.cwd().deleteFile(io_, s7) catch {};
    defer Io.Dir.cwd().deleteFile(io_, s7l) catch {};
    defer Io.Dir.cwd().deleteFile(io_, xp) catch {};
    try Io.Dir.cwd().writeFile(io_, .{ .sub_path = s7, .data = try sas.io.writeSas7bdat(a, &ds) });
    try Io.Dir.cwd().writeFile(io_, .{ .sub_path = s7l, .data = (try sas.io.labelSidecar(a, &ds)).? });
    try Io.Dir.cwd().writeFile(io_, .{ .sub_path = xp, .data = try sas.io.writeXport(a, &ds) });

    // 1) correct member name reads — and the sibling .labels sidecar (label +
    //    format) survives a FILE-libref read, as on the directory path (F9).
    var out: std.ArrayList(u8) = .empty;
    var d1 = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &d1,
        "libname f \"/tmp/flm_ae.sas7bdat\";\n" ++
            "data back; set f.flm_ae; run;\n" ++
            "data _null_; dsid=open(\"back\");\n" ++
            "  l=varlabel(dsid,1); fm=varfmt(dsid,2);\n" ++
            "  put \"LBL=\" l; put \"FMT=\" fm; rc=close(dsid); run;\n", io_);
    try std.testing.expect(!d1.hasErrors());
    try std.testing.expect(std.mem.indexOf(u8, (try d1.render()), "LBL=Unique Subject") != null); // label survived
    try std.testing.expect(std.mem.indexOf(u8, (try d1.render()), "FMT=3.") != null); // format survived

    // 2) F6: a typo'd member name is NOT served the one file — the load is
    //    refused, so SET fails loud like any absent member (captured diag).
    out.clearRetainingCapacity();
    var d2 = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &d2,
        "libname f \"/tmp/flm_ae.sas7bdat\";\ndata nope; set f.zzz_nonexistent; run;\n", io_);
    try std.testing.expect(d2.hasErrors());
    try std.testing.expect(diagHas(&d2, "File f.zzz_nonexistent does not exist"));

    // 3) XPT: the STAMPED member name governs — `x.flm` reads even though the
    //    stem is "opensas_flm", and `x.opensas_flm` is refused.
    out.clearRetainingCapacity();
    var d3 = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &d3,
        "libname x \"/tmp/opensas_flm.xpt\";\ndata back; set x.flm; run;\n", io_);
    try std.testing.expect(!d3.hasErrors());
    out.clearRetainingCapacity();
    var d4 = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &d4,
        "libname x \"/tmp/opensas_flm.xpt\";\ndata nope; set x.opensas_flm; run;\n", io_);
    try std.testing.expect(diagHas(&d4, "does not exist"));
}

test "F7(a): a second member into one XPORT libref fails loud and the first member survives" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io_ = std.Io.Threaded.global_single_threaded.io();
    const xp = "/tmp/f7a_multi.xpt";
    defer Io.Dir.cwd().deleteFile(io_, xp) catch {};

    // The silent-wrong repro: two members through one .xpt libref used to exit
    // 0 with ONLY the second on disk. Now the second is refused LOUDLY
    // (captured, never a real aborting process) and member ONE is preserved.
    var out: std.ArrayList(u8) = .empty;
    var d = sas.diag.Diagnostics.init(a);
    g_failed = false;
    g_test_last_err = "";
    try interpret(a, &out, &d,
        "libname o xport \"/tmp/f7a_multi.xpt\";\n" ++
            "data o.one; x=1; run;\n" ++
            "data o.two; y=2; run;\n", io_);
    try std.testing.expect(g_failed);
    try std.testing.expect(std.mem.indexOf(u8, g_test_last_err, "already holds member one") != null);
    try std.testing.expect(std.mem.indexOf(u8, g_test_last_err, "member two NOT written") != null);

    // the file on disk still holds member one, intact
    const bytes = try Io.Dir.cwd().readFileAlloc(io_, xp, a, max_file);
    try std.testing.expectEqualStrings("one", sas.io.xptStampedMember(bytes).?);
    const back = try sas.io.readXport(a, bytes, "one");
    try std.testing.expectEqual(@as(usize, 1), back.columns.items.len); // x, not y
    try std.testing.expectEqualStrings("x", back.columns.items[0].name);
    try std.testing.expectEqual(@as(usize, 1), back.rows.items.len);

    // re-writing the SAME member to the same path stays a legal replace
    out.clearRetainingCapacity();
    var d2 = sas.diag.Diagnostics.init(a);
    g_failed = false;
    g_test_last_err = "";
    try interpret(a, &out, &d2,
        "libname o xport \"/tmp/f7a_multi.xpt\";\ndata o.one; x=99; run;\n", io_);
    try std.testing.expect(!g_failed);
    try std.testing.expect(!d2.hasErrors());
}

test "GAP-libnameopt + GAP-filenameopt: LIBNAME/FILENAME option lists end in a real else (captured diags)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    // ── the audit probes: an unknown option ran CLEAN at exit 0 ──
    // `libname x "p" bogusopt=1;` → one captured ERROR naming the option, and
    // the later step errhalt-skips (the error trips syntax-check mode).
    {
        var out: std.ArrayList(u8) = .empty;
        var d = sas.diag.Diagnostics.init(a);
        try interpret(a, &out, &d, "libname zzzq \"nowhere\" bogusopt=1;\ndata _null_; put \"LOST\"; run;\n", null);
        try std.testing.expect(d.hasErrors());
        try std.testing.expect(std.mem.indexOf(u8, try d.render(), "LIBNAME option bogusopt is not supported") != null);
        try std.testing.expect(std.mem.indexOf(u8, (try d.render()), "LOST") == null);
    }
    // the audit's typo risk: `acces=readonly` must die NAMED — never silently
    // leave the lib unprotected (the old word-scan even matched the value,
    // hiding the typo while binding read-write).
    {
        var out: std.ArrayList(u8) = .empty;
        var d = sas.diag.Diagnostics.init(a);
        try interpret(a, &out, &d, "libname zzzq \"nowhere\" acces=readonly;\n", null);
        try std.testing.expect(d.hasErrors());
        try std.testing.expect(std.mem.indexOf(u8, try d.render(), "LIBNAME option acces is not supported") != null);
    }
    // an invalid ACCESS= value → captured ERROR (SAS wording class, like OPTIONS)
    {
        var out: std.ArrayList(u8) = .empty;
        var d = sas.diag.Diagnostics.init(a);
        try interpret(a, &out, &d, "libname zzzq \"nowhere\" access=bogus;\n", null);
        try std.testing.expect(d.hasErrors());
        try std.testing.expect(std.mem.indexOf(u8, try d.render(), "Invalid value for the ACCESS= LIBNAME option.") != null);
    }
    // positive: ACCESS=TEMP + the inert COMPRESS=/REUSE= storage pair parse and
    // bind; ACCESS=READONLY still marks the libref readonly (GH#15 machinery).
    {
        var out: std.ArrayList(u8) = .empty;
        var d = sas.diag.Diagnostics.init(a);
        try interpret(a, &out, &d, "libname zzzq \"nowhere\" access=temp compress=yes reuse=no;\nlibname ro \"nowhere\" access=readonly compress=char;\ndata _null_; put \"OK\"; run;\n", null);
        try std.testing.expect(!d.hasErrors());
        try std.testing.expect(std.mem.indexOf(u8, (try d.render()), "OK") != null);
    }
    // FILENAME: a typo'd trailing option ran clean (audit probe) → now named
    {
        var out: std.ArrayList(u8) = .empty;
        var d = sas.diag.Diagnostics.init(a);
        try interpret(a, &out, &d, "filename zzzf \"nowhere.txt\" lrelc=100;\n", null);
        try std.testing.expect(d.hasErrors());
        try std.testing.expect(std.mem.indexOf(u8, try d.render(), "FILENAME option lrelc is not supported") != null);
    }
    // FILENAME RECFM=<fixed-length> → loud (the reader is variable-length only)
    {
        var out: std.ArrayList(u8) = .empty;
        var d = sas.diag.Diagnostics.init(a);
        try interpret(a, &out, &d, "filename zzzf \"nowhere.txt\" recfm=f;\n", null);
        try std.testing.expect(d.hasErrors());
        try std.testing.expect(std.mem.indexOf(u8, try d.render(), "RECFM=f") != null);
    }
    // positive: the inert pile (LRECL=/TERMSTR=/RECFM=V) registers the fileref,
    // and the no-path forms (`clear`, bare) stay accepted-inert.
    {
        var out: std.ArrayList(u8) = .empty;
        var d = sas.diag.Diagnostics.init(a);
        try interpret(a, &out, &d, "filename zzzf \"nowhere.txt\" lrecl=32767 termstr=crlf recfm=v;\nfilename zzzf clear;\nfilename zzzg;\ndata _null_; put \"OK2\"; run;\n", null);
        try std.testing.expect(!d.hasErrors());
        try std.testing.expect(std.mem.indexOf(u8, (try d.render()), "OK2") != null);
    }
}

test "GAP-ebnfrcwrongclass: documented-but-unimplemented LIBNAME options (INENCODING=/OUTENCODING=/CVPMULTIPLIER=) are NAMED rc-2 gaps; typos and plain cvp= stay rc 1" {
    // The catch-all's message already NAMED the option but exited rc 1 — "your
    // SAS is broken" — for options real SAS runs clean. The documented set is
    // OUR gap: rc 2 (D-009), message byte-identical (proc.zig's
    // isFreqTablesGapOption split shape). Citations in isDocLibnameGapOpt.
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    // Each documented option: one captured ERROR naming it, at rc 2.
    for ([_][]const u8{ "outencoding=\"utf-8\"", "inencoding=wlatin1", "cvpmultiplier=2.5" }) |opt| {
        resetRcSignals();
        var out: std.ArrayList(u8) = .empty;
        var d = sas.diag.Diagnostics.init(a);
        const src = try std.fmt.allocPrint(a, "libname zzzq \"nowhere\" {s};\n", .{opt});
        try interpret(a, &out, &d, src, null);
        try std.testing.expect(d.hasErrors());
        const rendered = try d.render();
        try std.testing.expect(std.mem.indexOf(u8, rendered, "LIBNAME option ") != null);
        try std.testing.expect(std.mem.indexOf(u8, rendered, " is not supported") != null);
        try std.testing.expectEqual(@as(u8, 2), testRc(&d));
    }
    // A typo (`bogusopt`, `acces`) keeps the rc-1 typo class — never a false
    // rc 2 — and plain `cvp=` stays rc 1 too: the docs document the CVP
    // ENGINE (Statements Ref printed p.221, already rc 2 in the engine arm),
    // but no `CVP=` LIBNAME OPTION exists in them (the tick431 row's premise).
    for ([_][]const u8{ "bogusopt=1", "acces=readonly", "cvp=yes" }) |opt| {
        resetRcSignals();
        var out: std.ArrayList(u8) = .empty;
        var d = sas.diag.Diagnostics.init(a);
        const src = try std.fmt.allocPrint(a, "libname zzzq \"nowhere\" {s};\n", .{opt});
        try interpret(a, &out, &d, src, null);
        try std.testing.expect(d.hasErrors());
        try std.testing.expect(std.mem.indexOf(u8, try d.render(), " is not supported") != null);
        try std.testing.expectEqual(@as(u8, 1), testRc(&d));
    }
}

test "GAP-macrooptfamily: documented-but-absent macro options are rc-2 gaps that do NOT errhalt; typos/values/startup-only keep their classes" {
    // D-018/D-009: a ch.20 option "Valid in: … OPTIONS statement" that opensas
    // cannot honour is a NAMED rc-2 gap — and RECOVERABLE, because real SAS
    // runs it clean: errhalt-skipping the rest of the run was the MED
    // run-killer. The whole family, one statement, so every name is covered by
    // the same walk; a later step still RUNS (its stdout is the proof), and a
    // trailing OBS= in the same statement still applies.
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    resetRcSignals();
    var out: std.ArrayList(u8) = .empty;
    var d = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &d,
        \\options nomcompile mcoverage nomcoverage mcoverageloc=covlib mexecnote nomexecnote
        \\        mexecsize=64k mfile nomfile mlogicnest nomlogicnest mprintnest nomprintnest
        \\        msymtabmax=2m mvarsize=1m cmdmac nocmdmac implmac noimplmac
        \\        mautocomploc nomautocomploc mautolocdisplay nomautolocdisplay
        \\        mautolocindes nomautolocindes obs=1;
        \\data _null_; put "STILL-RUNNING"; run;
    , null);
    const rendered = try d.render();
    for ([_][]const u8{ "NOMCOMPILE", "MCOVERAGE", "MCOVERAGELOC", "MEXECNOTE", "MEXECSIZE", "MFILE", "MLOGICNEST", "MPRINTNEST", "MSYMTABMAX", "MVARSIZE", "CMDMAC", "IMPLMAC", "MAUTOCOMPLOC", "MAUTOLOCDISPLAY", "MAUTOLOCINDES" }) |name| {
        const want = try std.fmt.allocPrint(a, "system option {s} is not supported", .{name});
        try std.testing.expect(std.mem.indexOf(u8, rendered, want) != null);
    }
    try std.testing.expect(!d.hasStepErrors()); // recoverable — no syntax-check halt
    try std.testing.expect(std.mem.indexOf(u8, (try d.render()), "STILL-RUNNING") != null);
    try std.testing.expectEqual(@as(u8, 2), testRc(&d));

    // MACRO/NOMACRO/BLOTKEYWORDS: Valid-in EXCLUDES the OPTIONS statement and
    // real SAS warns + ignores — warn, keep the
    // macro facility on, rc 0.
    resetRcSignals();
    out.clearRetainingCapacity();
    var d2 = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &d2,
        \\options nomacro blotkeywords;
        \\%macro m; %mend m;
        \\data _null_; put "MACRO-STILL-ON"; run;
    , null);
    try std.testing.expect(!d2.hasErrors());
    try std.testing.expect(std.mem.indexOf(u8, try d2.render(), "is valid only at startup") != null);
    try std.testing.expect(std.mem.indexOf(u8, (try d2.render()), "MACRO-STILL-ON") != null);
    try std.testing.expectEqual(@as(u8, 0), testRc(&d2));

    // A value off the doc's MCOMPILENOTE= syntax line (AUTOCALL is NOT on the
    // 9.4 line — D-018: the doc enumerates it in one place) and a value-less
    // SASAUTOS are typo'd VALUES → rc 1.
    for ([_][]const u8{ "options mcompilenote=autocall;", "options sasautos=;" }) |src| {
        resetRcSignals();
        var d3 = sas.diag.Diagnostics.init(a);
        try interpret(a, &out, &d3, src, null);
        try std.testing.expect(d3.hasErrors());
        try std.testing.expect(std.mem.indexOf(u8, try d3.render(), "Invalid value") != null);
        try std.testing.expectEqual(@as(u8, 1), testRc(&d3));
    }

    // A genuine typo (`mautocomp`, one letter short of MAUTOCOMPLOC) keeps the
    // rc-1 "not recognized" class — the catch-all arm is still a catch-all.
    resetRcSignals();
    var d4 = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &d4, "options mautocomp;\n", null);
    try std.testing.expect(std.mem.indexOf(u8, try d4.render(), "not recognized") != null);
    try std.testing.expectEqual(@as(u8, 1), testRc(&d4));
}

test "NOTE-libnameengine: an unknown LIBNAME engine fails loud (SAS: 'engine cannot be found'); BASE/V9/XPORT bind" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    // ── the audit probe: `libname t boguseng "x";` ran CLEAN at exit 0 ──
    // → one captured ERROR in SAS's own wording, later steps errhalt-skip.
    {
        var out: std.ArrayList(u8) = .empty;
        var d = sas.diag.Diagnostics.init(a);
        try interpret(a, &out, &d, "libname t boguseng \"nowhere\";\ndata _null_; put \"LOST\"; run;\n", null);
        try std.testing.expect(d.hasErrors());
        try std.testing.expect(std.mem.indexOf(u8, try d.render(), "The boguseng engine cannot be found.") != null);
        try std.testing.expect(std.mem.indexOf(u8, (try d.render()), "LOST") == null);
    }
    // a doc-named but UNIMPLEMENTED engine (JSON — Statements Ref p.221 stub)
    // rejects AT THE STATEMENT too: there is no later loud point (engine slot
    // is advisory; format is extension-sniffed), so deferral = silent swallow.
    // GAP-gapsexitingone §5d re-classed it: real SAS 9.4 HAS the JSON engine,
    // so the refusal is a gap — named "not supported" and rc 2 (pinned in the
    // §5d test below), not SAS's rc-1 "cannot be found".
    {
        var out: std.ArrayList(u8) = .empty;
        var d = sas.diag.Diagnostics.init(a);
        try interpret(a, &out, &d, "libname t json \"nowhere\";\n", null);
        try std.testing.expect(d.hasErrors());
        try std.testing.expect(std.mem.indexOf(u8, try d.render(), "LIBNAME engine json is not supported (BASE/V9/XPORT only)") != null);
    }
    // positive: the engines for the formats opensas implements bind clean —
    // BASE, its documented alias V9 (Procedures Guide p.1032), XPORT (p.531),
    // any case; and engine-less forms are untouched.
    {
        var out: std.ArrayList(u8) = .empty;
        var d = sas.diag.Diagnostics.init(a);
        try interpret(a, &out, &d, "libname a BASE \"nowhere\";\nlibname b v9 \"nowhere\";\nlibname c Xport \"nowhere.xpt\";\nlibname e \"nowhere\";\ndata _null_; put \"OK\"; run;\n", null);
        try std.testing.expect(!d.hasErrors());
        try std.testing.expect(std.mem.indexOf(u8, (try d.render()), "OK") != null);
    }
}

test "NOTE-truncreadmsg: a truncated sas7bdat/xpt member reports 'damaged or truncated' — never 'does not exist'" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io_ = std.Io.Threaded.global_single_threaded.io();

    // Build truncated members from real fixture bytes (hermetic), in /tmp like
    // the F7/FLM tests, deleted on exit.
    const s7 = try Io.Dir.cwd().readFileAlloc(io_, "tests/corpus/includes/dslabel/d.sas7bdat", a, max_file);
    const s7p = "/tmp/opensas_lb_trunc.sas7bdat";
    defer Io.Dir.cwd().deleteFile(io_, s7p) catch {};
    try std.testing.expect(sas.io.writeFileRaw(s7p, s7[0..200]));
    const xp = try Io.Dir.cwd().readFileAlloc(io_, "tests/corpus/includes/pc_ae.xpt", a, max_file);
    const xpp = "/tmp/opensas_lb_trunc.xpt";
    defer Io.Dir.cwd().deleteFile(io_, xpp) catch {};
    try std.testing.expect(sas.io.writeFileRaw(xpp, xp[0..400]));

    // 1) FILE-libref, truncated sas7bdat: ONE truthful ERROR naming the real
    //    cause; the misleading "does not exist" never prints; the referencing
    //    step errhalt-skips (captured diags — no real aborting process).
    {
        var out: std.ArrayList(u8) = .empty;
        var d = sas.diag.Diagnostics.init(a);
        try interpret(a, &out, &d,
            "libname f \"/tmp/opensas_lb_trunc.sas7bdat\";\ndata d; set f.opensas_lb_trunc; put \"RAN\"; run;\n", io_);
        try std.testing.expect(d.hasErrors());
        try std.testing.expect(diagHas(&d, "the file exists but is damaged or truncated"));
        try std.testing.expect(!diagHas(&d, "does not exist"));
        try std.testing.expect(std.mem.indexOf(u8, out.items, "RAN") == null);
        // reported ONCE although the loader runs an up-front AND a per-chunk pass
        const r = try d.render();
        const first = std.mem.indexOf(u8, r, "damaged or truncated").?;
        try std.testing.expect(std.mem.indexOf(u8, r[first + 1 ..], "damaged or truncated") == null);
    }
    // 2) FILE-libref, truncated xpt: same truthful shape.
    {
        var out: std.ArrayList(u8) = .empty;
        var d = sas.diag.Diagnostics.init(a);
        try interpret(a, &out, &d,
            "libname x \"/tmp/opensas_lb_trunc.xpt\";\ndata d; set x.opensas_lb_trunc; run;\n", io_);
        try std.testing.expect(d.hasErrors());
        try std.testing.expect(diagHas(&d, "the file exists but is damaged or truncated"));
        try std.testing.expect(!diagHas(&d, "does not exist"));
    }
    // 3) DIR-libref: a damaged .sas7bdat must NOT silently fall through to a
    //    stale .csv sidecar of the same member (D-002) — loud, csv never read.
    {
        const dp = "/tmp/opensas_lb_dd.sas7bdat";
        defer Io.Dir.cwd().deleteFile(io_, dp) catch {};
        try std.testing.expect(sas.io.writeFileRaw(dp, s7[0..200]));
        const cp = "/tmp/opensas_lb_dd.csv";
        defer Io.Dir.cwd().deleteFile(io_, cp) catch {};
        try std.testing.expect(sas.io.writeFileRaw(cp, "x\nSENTINEL_CSV_ROW\n"));
        var out: std.ArrayList(u8) = .empty;
        var d = sas.diag.Diagnostics.init(a);
        try interpret(a, &out, &d,
            "libname t \"/tmp\";\ndata d; set t.opensas_lb_dd; run;\nproc print data=d noobs; run;\n", io_);
        try std.testing.expect(d.hasErrors());
        try std.testing.expect(diagHas(&d, "the file exists but is damaged or truncated"));
        try std.testing.expect(std.mem.indexOf(u8, out.items, "SENTINEL_CSV_ROW") == null);
    }
    // 4) control: a genuinely MISSING member still says "does not exist" —
    //    that message is truthful there and must not move.
    {
        var out: std.ArrayList(u8) = .empty;
        var d = sas.diag.Diagnostics.init(a);
        try interpret(a, &out, &d,
            "libname t \"/tmp\";\ndata d; set t.opensas_lb_absent; run;\n", io_);
        try std.testing.expect(d.hasErrors());
        try std.testing.expect(diagHas(&d, "does not exist"));
        try std.testing.expect(!diagHas(&d, "damaged or truncated"));
    }
}

fn encryptedRun(a: std.mem.Allocator, prefix: []const u8, source: []const u8, rc: u8) ![]const u8 {
    resetRcSignals();
    defer resetRcSignals();
    var d = sas.diag.Diagnostics.init(a);
    var out: std.ArrayList(u8) = .empty;
    try interpret(a, &out, &d, try std.mem.concat(a, u8, &.{ prefix, source }), std.testing.io);
    const log = try d.render();
    try std.testing.expectEqual(rc, processExitCode(&d));
    try std.testing.expect(std.mem.indexOf(u8, log, "DemoKey42") == null);
    if (rc != 0) try std.testing.expectEqual(@as(usize, 0), out.items.len);
    return log;
}

test "AES sort: preserve the original mode and require a fresh key after sorting" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io_ = std.testing.io;
    var dir = std.testing.tmpDir(.{});
    defer dir.cleanup();
    const path = try dir.dir.realPathFileAlloc(io_, ".", a);
    const prefix = try std.fmt.allocPrint(a, "libname o '{s}'; ", .{path});
    const read = "data _null_; set o.m(encryptkey='DemoKey42'); put 'ROW ' v=; run;";
    inline for (.{ .aes, .aes2 }) |mode| {
        const create = "data o.m(encrypt=" ++ @tagName(mode) ++ " encryptkey='DemoKey42'); v=2; output; v=1; output; run;";
        _ = try encryptedRun(a, prefix, create, 0);
        const before = try dir.dir.readFileAlloc(io_, "m.sas7bdat", a, max_file);
        _ = try encryptedRun(a, prefix, "proc sort data=o.m(encryptkey='DemoKey42') out=o.copy; by v; run;", 0);
        try std.testing.expectEqualSlices(u8, before, try dir.dir.readFileAlloc(io_, "m.sas7bdat", a, max_file));
        try dir.dir.access(io_, "copy.csv", .{});
        _ = try encryptedRun(a, prefix, "proc sort data=o.m(encryptkey='DemoKey42'); by v; run;", 0);
        try std.testing.expectEqual(@as(sas.sas7bdat.Encryption, mode), try sas.sas7bdat.detectEncryption(try dir.dir.readFileAlloc(io_, "m.sas7bdat", a, max_file)));
        const log = try encryptedRun(a, prefix, read, 0);
        try std.testing.expect(std.mem.indexOf(u8, log, "ROW v=1").? < std.mem.indexOf(u8, log, "ROW v=2").?);
        _ = try encryptedRun(a, prefix, "data _null_; set o.m; run;", 1);
        const same = try encryptedRun(a, prefix, create ++ "proc sort data=o.m(encryptkey='DemoKey42') out=o.m; by v; run; data _null_; set o.m; run;", 1);
        try std.testing.expect(std.mem.indexOf(u8, same, "Invalid ENCRYPTKEY") != null);
        try std.testing.expectEqual(@as(sas.sas7bdat.Encryption, mode), try sas.sas7bdat.detectEncryption(try dir.dir.readFileAlloc(io_, "m.sas7bdat", a, max_file)));
        try std.testing.expectError(error.FileNotFound, dir.dir.access(io_, "m.csv", .{}));
    }
}

test "AES failed writes: keep the original file byte for byte and never emit sidecars" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io_ = std.testing.io;
    var dir = std.testing.tmpDir(.{});
    defer dir.cleanup();
    const path = try dir.dir.realPathFileAlloc(io_, ".", a);
    const prefix = try std.fmt.allocPrint(a, "libname o '{s}'; ", .{path});
    const read = "data _null_; set o.m(encryptkey='DemoKey42'); run;";
    _ = try encryptedRun(a, prefix, "data o.m(encrypt=aes2 encryptkey='DemoKey42'); v=99; run;", 0);
    const before = try dir.dir.readFileAlloc(io_, "m.sas7bdat", a, max_file);
    const Case = struct { source: []const u8, rc: u8, message: []const u8 };
    for ([_]Case{
        .{ .source = "proc sort data=o.m(encryptkey='DemoKey42'); by v absent; run;", .rc = 1, .message = "BY variable absent" },
        .{ .source = "data o.m(encrypt=aes encryptkey='DemoKey42' notreal=yes); v=44; run;", .rc = 1, .message = "Unrecognized dataset option" },
        .{ .source = "data o.m o.bad(notreal=yes); v=44; run;", .rc = 1, .message = "Unrecognized dataset option" },
        .{ .source = "proc sort data=o.m(encryptkey='DemoKey42' keep=v absent); by v; run;", .rc = 1, .message = "never been referenced" },
        .{ .source = "proc sort data=o.m(encryptkey='DemoKey42' keep v); by v; run;", .rc = 1, .message = "Missing '='" },
        .{ .source = "data o.m; modify o.m(encryptkey='DemoKey42'); v=44; replace; run;", .rc = 2, .message = "MODIFY of encrypted" },
        .{ .source = "proc sql; delete from o.m(encryptkey='DemoKey42') where v=0; quit;", .rc = 2, .message = "of encrypted member" },
        .{ .source = "proc sql; update o.m(encryptkey='DemoKey42') set v=44; quit;", .rc = 2, .message = "of encrypted member" },
        .{ .source = "proc sql; insert into o.m(encryptkey='DemoKey42') values(44); quit;", .rc = 2, .message = "of encrypted member" },
        .{ .source = "proc sql; alter table o.m(encryptkey='DemoKey42') add x num; quit;", .rc = 2, .message = "of encrypted member" },
        .{ .source = read ++ "proc datasets lib=o nolist; modify m; label v='test'; quit;", .rc = 2, .message = "MODIFY of encrypted" },
        .{ .source = read ++ "proc datasets lib=o nolist; change m=n; quit;", .rc = 2, .message = "CHANGE involving" },
        .{ .source = "data o.tmp; v=3; run; proc datasets lib=o nolist; append base=m data=tmp; quit;", .rc = 2, .message = "appending to encrypted" },
        .{ .source = read ++ "data o.tmp; v=3; run; proc datasets lib=o nolist; append base=tmp data=m; quit;", .rc = 2, .message = "APPEND from encrypted" },
    }) |case| {
        const log = try encryptedRun(a, prefix, case.source, case.rc);
        try std.testing.expect(std.mem.indexOf(u8, log, case.message) != null);
        try std.testing.expectEqualSlices(u8, before, try dir.dir.readFileAlloc(io_, "m.sas7bdat", a, max_file));
        for ([_][]const u8{ "m.csv", "m.labels", "bad.sas7bdat", "n.sas7bdat" }) |file|
            try std.testing.expectError(error.FileNotFound, dir.dir.access(io_, file, .{}));
    }
    const log = try encryptedRun(a, prefix, read ++ "data _null_; id=open('o.m'); put id=; run;", 0);
    try std.testing.expect(std.mem.indexOf(u8, log, "id=0") != null);
    const typed = try encryptedRun(a, prefix, read ++ "data _null_; id=open('o.m(type=data)'); put id=; run;", 0);
    try std.testing.expect(std.mem.indexOf(u8, typed, "id=0") != null);
    try dir.dir.writeFile(io_, .{ .sub_path = "m.sas7bndx", .data = "fixture" });
    _ = try encryptedRun(a, prefix, "proc sort data=o.m(encryptkey='DemoKey42'); by v; run;", 2);
    try std.testing.expectEqualSlices(u8, before, try dir.dir.readFileAlloc(io_, "m.sas7bdat", a, max_file));
    try std.testing.expectEqualStrings("fixture", try dir.dir.readFileAlloc(io_, "m.sas7bndx", a, max_file));
    const implicit = try encryptedRun(a, prefix, read ++ "proc print; run;", 1);
    try std.testing.expect(std.mem.indexOf(u8, implicit, "ENCRYPTKEY required") != null);
}

test "AES cached reads: implicit metadata and SET prefixes cannot reuse a key" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var dir = std.testing.tmpDir(.{});
    defer dir.cleanup();
    const path = try dir.dir.realPathFileAlloc(std.testing.io, ".", a);
    const prefix = try std.fmt.allocPrint(a, "libname o '{s}'; ", .{path});
    _ = try encryptedRun(a, prefix, "data o.private1(encrypt=aes2 encryptkey='DemoKey42'); label v='HiddenLabel'; v=99; run;", 0);
    const read = "data _null_; set o.private1(encryptkey='DemoKey42'); run; ";
    for ([_][]const u8{
        "proc contents data=o._all_; run;",
        "proc datasets lib=o nolist; contents data=private1; quit;",
        "data _null_; set o.private:; put 'LEAK' v=; run;",
    }) |step| {
        const log = try encryptedRun(a, prefix, try std.mem.concat(a, u8, &.{ read, step }), 1);
        try std.testing.expect(std.mem.indexOf(u8, log, "ENCRYPTKEY required") != null);
        try std.testing.expect(std.mem.indexOf(u8, log, "LEAK") == null);
    }
    const dict = try encryptedRun(a, prefix, read ++
        "data visible; label v='PublicLabel'; v=1; run;" ++
        "data _null_; set sashelp.vcolumn; put label=; run;" ++
        "proc sql; create table names as select memname,nobs,nvar from dictionary.tables; quit;" ++
        "data _null_; set names; put memname= nobs= nvar=; run;", 0);
    try std.testing.expect(std.mem.indexOf(u8, dict, "PublicLabel") != null);
    try std.testing.expect(std.mem.indexOf(u8, dict, "memname=VISIBLE nobs=1 nvar=1") != null);
    try std.testing.expect(std.mem.indexOf(u8, dict, "HiddenLabel") == null);
    // VTABLE still lists files found in the directory, just as it did
    // before the keyed read. The cached row and column counts stay hidden.
    try std.testing.expect(std.mem.indexOf(u8, dict, "memname=PRIVATE1 nobs=. nvar=.") != null);
}

test "AES options: reject memory-only output and unsupported DELETE options before execution" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_][]const u8{ "data m", "data work.m", "data other m" }) |header| {
        const log = try encryptedRun(a, header, "(encrypt=aes encryptkey='DemoKey42'); put 'EXECUTED'; run;", 2);
        try std.testing.expect(std.mem.indexOf(u8, log, "requires a directory libref") != null);
        try std.testing.expect(std.mem.indexOf(u8, log, "EXECUTED") == null);
    }
    const log = try encryptedRun(a, "", "options nosyntaxcheck; data t; v=33; run; proc sql; delete from t(encryptkey='DemoKey42') where v=0; quit; data _null_; set t; put v=; run;", 2);
    try std.testing.expect(std.mem.indexOf(u8, log, "v=33") != null);
}

test "AES output: reject a key without encryption before creating any member" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io_ = std.testing.io;
    var dir = std.testing.tmpDir(.{});
    defer dir.cleanup();
    const path = try dir.dir.realPathFileAlloc(io_, ".", a);
    for ([_][]const u8{
        "o.c(encryptkey='DemoKey42')",
        "ok o.c(encrypt=no encryptkey='DemoKey42')",
        "o.c(encryptkey 'DemoKey42')",
        "o.c(keep=x encryptkey 'DemoKey42')",
        "o.c(encrypt aes)",
    }, [_][]const u8{
        "Missing ENCRYPT option on member O.C.DATA.",
        "Invalid ENCRYPT option value on member O.C.DATA when used in conjunction with the ENCRYPTKEY option.",
        "Missing '=' for option ENCRYPTKEY.",
        "Missing '=' for option ENCRYPTKEY.",
        "Missing '=' for option ENCRYPT.",
    }) |target, message| {
        var d = sas.diag.Diagnostics.init(a);
        var out: std.ArrayList(u8) = .empty;
        const source = try std.fmt.allocPrint(a, "libname o '{s}'; data {s}; x=1; put 'EXECUTED'; run; %put STATUS=&syserr;", .{ path, target });
        try interpret(a, &out, &d, source, io_);
        try std.testing.expectEqual(@as(u8, 1), processExitCode(&d));
        try std.testing.expectEqual(@as(usize, 1), diagCount(&d, message));
        const log = try d.render();
        try std.testing.expect(std.mem.indexOf(u8, log, "STATUS=1012") != null);
        try std.testing.expect(std.mem.indexOf(u8, log, "EXECUTED") == null);
        try std.testing.expect(std.mem.indexOf(u8, log, "DemoKey42") == null);
        for ([_][]const u8{ "c.sas7bdat", "c.csv", "c.labels" }) |file|
            try std.testing.expectError(error.FileNotFound, dir.dir.access(io_, file, .{}));
    }
}

test "AES output: encrypted replacement removes only the member's old sidecars" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io_ = std.testing.io;
    var dir = std.testing.tmpDir(.{});
    defer dir.cleanup();
    const path = try dir.dir.realPathFileAlloc(io_, ".", a);
    const libname = try std.fmt.allocPrint(a, "libname o '{s}'; ", .{path});
    var out: std.ArrayList(u8) = .empty;
    var d = sas.diag.Diagnostics.init(a);
    const plain = "data o.m o.other; label v='weight in kg'; v=70; run;";
    try interpret(a, &out, &d, try std.mem.concat(a, u8, &.{ libname, plain }), io_);
    try std.testing.expect(!d.hasErrors());
    try dir.dir.access(io_, "m.csv", .{});
    try dir.dir.access(io_, "m.labels", .{});
    const rewrite =
        "data o.m(encrypt=aes2 encryptkey='DemoKey42'); v=99; run;\n" ++
        "data _null_; set o.m(encryptkey='DemoKey42'); put 'READ ' v=; run;";
    try interpret(a, &out, &d, try std.mem.concat(a, u8, &.{ libname, rewrite }), io_);
    try std.testing.expectEqual(@as(u8, 0), processExitCode(&d));
    try std.testing.expect(sas.io.isEncryptedSas7bdat(try dir.dir.readFileAlloc(io_, "m.sas7bdat", a, max_file)));
    try std.testing.expectError(error.FileNotFound, dir.dir.access(io_, "m.csv", .{}));
    try std.testing.expectError(error.FileNotFound, dir.dir.access(io_, "m.labels", .{}));
    try dir.dir.access(io_, "other.csv", .{});
    try dir.dir.access(io_, "other.labels", .{});

    // SAS 9.4 M9 also rejects missing and wrong keys in the creating run.
    const bad_reads =
        "options nosyntaxcheck;\n" ++
        "data _null_; set o.m(encryptkey='WrongKey1'); put 'BAD ' v=; run;\n" ++
        "data _null_; set o.m; put 'BAD ' v=; run;";
    var checks = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &checks, try std.mem.concat(a, u8, &.{ libname, rewrite, bad_reads }), io_);
    const log = try checks.render();
    try std.testing.expect(std.mem.indexOf(u8, log, "READ v=99") != null);
    try std.testing.expect(std.mem.indexOf(u8, log, "BAD v=") == null);
    try std.testing.expectEqual(@as(usize, 2), diagCount(&checks, "Invalid ENCRYPTKEY value for O.M.DATA."));
    try std.testing.expectEqual(@as(u8, 1), processExitCode(&checks));
}

test "AES CLI: encrypted read/write, single key diagnostics, cache guard, stale-CSV refusal" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io_ = std.Io.Threaded.global_single_threaded.io();
    const reg_path = "/tmp/opensas_aes_reg.sas7bdat";
    const stale_path = "/tmp/opensas_aes_stale.sas7bdat";
    const stale_csv = "/tmp/opensas_aes_stale.csv";
    const enc_path = "/tmp/opensas_enc_out.sas7bdat";
    const enc_csv = "/tmp/opensas_enc_out.csv";
    const enc_labels = "/tmp/opensas_enc_out.labels";
    const yes_path = "/tmp/opensas_yes.sas7bdat";
    const unknown_path = "/tmp/opensas_aes_unknown.sas7bdat";
    const pw_path = "/tmp/opensas_aes_pw.sas7bdat";
    const proc_path = "/tmp/opensas_proc_sorted.sas7bdat";
    inline for (.{ reg_path, stale_path, stale_csv, enc_path, enc_csv, enc_labels, yes_path, unknown_path, pw_path, proc_path }) |path| {
        Io.Dir.cwd().deleteFile(io_, path) catch {};
    }
    defer {
        inline for (.{ reg_path, stale_path, stale_csv, enc_path, enc_csv, enc_labels, yes_path, unknown_path, pw_path, proc_path }) |path| {
            Io.Dir.cwd().deleteFile(io_, path) catch {};
        }
    }

    // A public-key AES fixture generated by this code (no vendor bytes).
    const ed = try a.create(sas.dataset.Dataset);
    ed.* = sas.dataset.Dataset.init(a, "opensas_aes_reg");
    _ = try ed.addColumn("x", .num);
    _ = try ed.addColumn("y", .char);
    ed.setLen("y", 8);
    var row = [_]sas.Value{ .{ .num = 7 }, .{ .str = "alpha" } };
    try ed.appendRow(&row);
    ed.crdate = 2113284372.75;
    ed.modate = 2113284372.75;
    var cred = try sas.sas7bdat.Credential.init("DemoKey42");
    defer cred.deinit();
    const aes_bytes = try sas.sas7bdat.writeWithOptions(a, ed, .{ .encryption = .aes, .credential = &cred });
    try std.testing.expect(sas.io.isEncryptedSas7bdat(aes_bytes));
    try std.testing.expect(sas.io.writeFileRaw(reg_path, aes_bytes));

    // 1) Correct key: the file-libref read produces the rows.
    {
        var out: std.ArrayList(u8) = .empty;
        var d = sas.diag.Diagnostics.init(a);
        try interpret(a, &out, &d,
            "libname e \"/tmp/opensas_aes_reg.sas7bdat\";\n" ++
            "data dd; set e.opensas_aes_reg(encryptkey=\"DemoKey42\"); run;\n" ++
            "proc print data=dd noobs; run;\n", io_);
        try std.testing.expect(!d.hasErrors());
        try std.testing.expect(std.mem.indexOf(u8, out.items, "alpha") != null);
        try std.testing.expectEqual(@as(u8, 0), processExitCode(&d));
    }

    // 2) Both attempts run under NOSYNTAXCHECK. Only the failing step stops.
    {
        var out: std.ArrayList(u8) = .empty;
        var d = sas.diag.Diagnostics.init(a);
        try interpret(a, &out, &d,
            "options nosyntaxcheck; libname e \"/tmp/opensas_aes_reg.sas7bdat\";\n" ++
            "data d1; set e.opensas_aes_reg; run;\n" ++
            "data d2; set e.opensas_aes_reg(encryptkey=\"WrongKey1\"); run;\n" ++
            "data _null_; set e.opensas_aes_reg(encryptkey='DemoKey42'); put 'RECOVERED ' x=; run;\n", io_);
        try std.testing.expectEqual(@as(usize, 2), diagCount(&d, "Invalid ENCRYPTKEY value for E.OPENSAS_AES_REG.DATA."));
        try std.testing.expect(!diagHas(&d, "does not exist"));
        try std.testing.expect(std.mem.indexOf(u8, try d.render(), "RECOVERED x=7") != null);
        try std.testing.expectEqual(@as(u8, 1), processExitCode(&d));
    }

    // 3) A later bad read cannot suppress earlier rows or reuse the cached data.
    for ([_][]const u8{ "", "(encryptkey='WrongKey1')" }) |opts| {
        const message = "Invalid ENCRYPTKEY value for E.OPENSAS_AES_REG.DATA.";
        var out: std.ArrayList(u8) = .empty;
        var d = sas.diag.Diagnostics.init(a);
        const src = try std.fmt.allocPrint(a,
            "libname e '/tmp';\n" ++
            "data _null_; set e.opensas_aes_reg(encryptkey='DemoKey42'); put 'FIRST ' x=; run; %put FIRST_RC=&syserr;\n" ++
            "data _null_; set e.opensas_aes_reg{s}; put 'SECOND ' x=; run; %put SECOND_RC=&syserr;\n", .{opts});
        try interpret(a, &out, &d, src, io_);
        try std.testing.expectEqual(@as(u8, 1), processExitCode(&d));
        try std.testing.expectEqual(@as(usize, 1), diagCount(&d, message));
        const log = try d.render();
        const first = std.mem.indexOf(u8, log, "FIRST x=7") orelse return error.TestUnexpectedResult;
        const failure = std.mem.indexOf(u8, log, message) orelse return error.TestUnexpectedResult;
        try std.testing.expect(first < failure);
        try std.testing.expect(std.mem.indexOf(u8, log, "FIRST_RC=0") != null);
        try std.testing.expect(std.mem.indexOf(u8, log, "SECOND_RC=1012") != null);
        try std.testing.expect(std.mem.indexOf(u8, log, "SECOND x=") == null);
        try std.testing.expect(std.mem.indexOf(u8, log, "WrongKey1") == null);
        try std.testing.expect(!diagHas(&d, "does not exist"));
    }

    // 4) An encrypted .sas7bdat plus a same-name stale CSV: no key must fail on
    //    the sas7bdat, never fall through to the CSV.
    {
        try std.testing.expect(sas.io.writeFileRaw(stale_path, aes_bytes));
        try std.testing.expect(sas.io.writeFileRaw(stale_csv, "x,y\n999,SENTINEL_STALE_CSV\n"));
        var out: std.ArrayList(u8) = .empty;
        var d = sas.diag.Diagnostics.init(a);
        try interpret(a, &out, &d,
            "libname t \"/tmp\";\n" ++
            "data d; set t.opensas_aes_stale; run;\n" ++
            "proc print data=d noobs; run;\n", io_);
        try std.testing.expect(d.hasErrors());
        try std.testing.expectEqual(@as(usize, 1), diagCount(&d, "Invalid ENCRYPTKEY value for T.OPENSAS_AES_STALE.DATA."));
        try std.testing.expect(std.mem.indexOf(u8, out.items, "SENTINEL_STALE_CSV") == null);
        try std.testing.expect(!diagHas(&d, "does not exist"));
        try std.testing.expectEqual(@as(u8, 1), processExitCode(&d));
    }

    // 5) DATA-step output ENCRYPT= writes only the encrypted sas7bdat — no
    //    plaintext CSV/labels sidecars.
    {
        var out: std.ArrayList(u8) = .empty;
        var d = sas.diag.Diagnostics.init(a);
        try interpret(a, &out, &d,
            "libname out \"/tmp\";\n" ++
            "data out.opensas_enc_out(encrypt=aes encryptkey=\"DemoKey42\");\n" ++
            "  x = 1; y = \"alpha\"; output;\n" ++
            "run;\n", io_);
        try std.testing.expect(!d.hasErrors());
        const enc_bytes = try Io.Dir.cwd().readFileAlloc(io_, enc_path, a, max_file);
        try std.testing.expect(sas.io.isEncryptedSas7bdat(enc_bytes));
        try std.testing.expectError(error.FileNotFound, Io.Dir.cwd().readFileAlloc(io_, enc_csv, a, max_file));
        try std.testing.expectError(error.FileNotFound, Io.Dir.cwd().readFileAlloc(io_, enc_labels, a, max_file));
        try std.testing.expectEqual(@as(u8, 0), processExitCode(&d));
    }

    // 6) ENCRYPT=YES is valid SAS we do not implement: D-009 gap (exit 2),
    //    and no target (nor plaintext fallback) is written.
    {
        var out: std.ArrayList(u8) = .empty;
        var d = sas.diag.Diagnostics.init(a);
        try interpret(a, &out, &d,
            "libname out \"/tmp\";\n" ++
            "data out.opensas_yes(encrypt=yes encryptkey=\"DemoKey42\");\n" ++
            "  x = 1; output;\n" ++
            "run;\n", io_);
        try std.testing.expect(d.hasErrors());
        try std.testing.expect(diagHas(&d, "ENCRYPT=YES"));
        try std.testing.expectEqual(@as(u8, 2), processExitCode(&d));
        try std.testing.expectError(error.FileNotFound, Io.Dir.cwd().readFileAlloc(io_, yes_path, a, max_file));
    }

    // 7) An unknown encryption marker is an unsupported variant (gap 2), not
    //    a wrong key or plaintext.
    {
        var unknown = try a.dupe(u8, aes_bytes);
        @memcpy(unknown[0x140..0x148], "AESX    ");
        try std.testing.expect(sas.io.writeFileRaw(unknown_path, unknown));
        var out: std.ArrayList(u8) = .empty;
        var d = sas.diag.Diagnostics.init(a);
        try interpret(a, &out, &d,
            "libname e \"/tmp/opensas_aes_unknown.sas7bdat\";\n" ++
            "data d; set e.opensas_aes_unknown(encryptkey=\"DemoKey42\"); run;\n", io_);
        try std.testing.expect(d.hasErrors());
        try std.testing.expect(diagHas(&d, "this encryption variant is not supported"));
        try std.testing.expect(!diagHas(&d, "Invalid ENCRYPTKEY value"));
        try std.testing.expectEqual(@as(u8, 2), processExitCode(&d));
    }

    // 8) A non-default password check block is the unimplemented password mode
    //    (gap 2), not a wrong key.
    {
        var pwb = try a.dupe(u8, aes_bytes);
        pwb[0x128] ^= 0xFF;
        try std.testing.expect(sas.io.writeFileRaw(pw_path, pwb));
        var out: std.ArrayList(u8) = .empty;
        var d = sas.diag.Diagnostics.init(a);
        try interpret(a, &out, &d,
            "libname e \"/tmp/opensas_aes_pw.sas7bdat\";\n" ++
            "data d; set e.opensas_aes_pw(encryptkey=\"DemoKey42\"); run;\n", io_);
        try std.testing.expect(d.hasErrors());
        try std.testing.expect(diagHas(&d, "password-protected encrypted members are not supported"));
        try std.testing.expectEqual(@as(u8, 2), processExitCode(&d));
    }

    // 9) ENCRYPT= on a procedure output is a valid SAS feature we do not yet
    //    implement: gap 2, blocked target, never plaintext.
    {
        var out: std.ArrayList(u8) = .empty;
        var d = sas.diag.Diagnostics.init(a);
        try interpret(a, &out, &d,
            "libname out \"/tmp\";\n" ++
            "data src; x = 1; output; run;\n" ++
            "proc sort data=src out=out.opensas_proc_sorted(encrypt=aes encryptkey=\"DemoKey42\"); by x; run;\n", io_);
        try std.testing.expect(d.hasErrors());
        try std.testing.expect(diagHas(&d, "only supported on a DATA statement's output data set"));
        try std.testing.expectEqual(@as(u8, 2), processExitCode(&d));
        try std.testing.expectError(error.FileNotFound, Io.Dir.cwd().readFileAlloc(io_, proc_path, a, max_file));
    }
}

test "BUG-dropoptfalsewarn: output dataset-option drop=/keep=/rename= of a referenced end=/in= temp draws no false 'never been referenced'; a typo still warns" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const mk = "data a; input x; datalines;\n1\n2\n;\nrun;\n";
    // The ticket's exact case: `e` IS referenced (`if e then`) — the
    // STATEMENT path (`drop e;`) already stayed silent by validating against
    // the PDV (exec.assertReferenced); the OPTION path validated against the
    // FINALIZED schema, which the executor had already stripped of the end=
    // temp. Now both spellings reach the same PDV answer (D-009's
    // consistency rule) — pinned for all THREE lists the message names, plus the
    // in= temp and the statement form so they cannot drift apart again.
    {
        var diags = sas.diag.Diagnostics.init(a);
        var out: std.ArrayList(u8) = .empty;
        try interpret(a, &out, &diags, mk ++
            "data b(drop=e); set a end=e; if e then put \"LAST\"; run;\n" ++
            "data b2(keep=x e); set a end=e; run;\n" ++
            "data b3(rename=(e=last)); set a end=e; run;\n" ++
            "data b4(drop=f); set a(in=f) end=e; if f then put \"F\"; run;\n" ++
            "data b5; set a end=e; drop e; if e then put \"LAST5\"; run;\n", null);
        // STAT-KEEPDROP-001 (SAS 9.4 runs): an OUTPUT option naming the end=/
        // in= temp DOES warn — the temp is not in the output descriptor
        // (`data q14(drop=e); set src end=e;` warns `e`, likewise keep=, rename=
        // and drop= of an in= flag); only the STATEMENT `drop e;` (b5) is silent.
        try std.testing.expect(diagHas(&diags, "The variable e in the DROP, KEEP, or RENAME list has never been referenced"));
        try std.testing.expect(diagHas(&diags, "The variable f in the DROP, KEEP, or RENAME list has never been referenced"));
        try std.testing.expect(std.mem.indexOf(u8, (try diags.render()), "LAST") != null); // e really drove the step
        try std.testing.expect(!diags.hasStepErrors());
    }
    // A genuinely never-referenced name must STILL warn — the warning exists
    // to catch a typo'd DROP/KEEP/RENAME name; silencing it is worse than
    // the bug. All three option lists, WARNING (DKROCOND default), step runs.
    {
        var diags = sas.diag.Diagnostics.init(a);
        var out: std.ArrayList(u8) = .empty;
        try interpret(a, &out, &diags, mk ++
            "data c(drop=typo); set a end=e; run;\n" ++
            "data c2(keep=x typo); set a; run;\n" ++
            "data c3(rename=(typo=t2)); set a; run;\n", null);
        try std.testing.expect(diagHas(&diags, "The variable typo in the DROP, KEEP, or RENAME list has never been referenced")); // as written (SAS 9.4)
        try std.testing.expect(!diags.hasStepErrors());
    }
}

test "FEAT-odsoutput seven tables through global hoisting and typed datasets" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var out: std.ArrayList(u8) = .empty;
    var log: []const u8 = "";
    const source = "options obs=max firstobs=1;\n" ++
        "data d; input b x y; datalines;\n1 1 3\n1 2 5\n1 4 4\n2 3 1\n2 5 2\n2 7 9\n;\n" ++
        "proc corr data=d; ods output PearsonCorr=pc SimpleStats=ss; by b; var x y; run;\n" ++
        "ods output OneWayFreqs=ow CrossTabFreqs=ct; proc freq data=d; by b; tables x x*y; run;\n" ++
        "ods output Moments=mo Quantiles=qu BasicMeasures=bm; proc univariate data=d; by b; var x y; run;\n" ++
        "data _null_; set pc; if b=1 and Variable='x' then put 'ODS_CORR=' y 16.12; run;\n" ++
        "data _null_; set ss; if b=1 and Variable='x' then put 'ODS_MEAN=' Mean 16.12; run;\n" ++
        "data _null_; set ow; if b=1 and x=2 then put 'ODS_CUM=' CumFrequency 1.; run;\n" ++
        "data _null_; set ct; if b=1 and _TYPE_='00' then put 'ODS_TOTAL=' Frequency 1.; run;\n" ++
        "data _null_; set mo; if b=1 and VarName='x' and Label1='Mean' then put 'ODS_MOMENT=' nValue1 16.12; run;\n" ++
        "data _null_; set qu; if b=1 and VarName='x' and Quantile='50% Median' then put 'ODS_MEDIAN=' Estimate; run;\n" ++
        "data _null_; set bm; if b=1 and VarName='x' and LocMeasure='Median' then put 'ODS_BASIC=' LocValue; run;\n";
    try std.testing.expectEqual(@as(u8, 0), try rcOf(a, &out, source, &log));
    for ([_][]const u8{ "0.327326835354", "2.333333333333", "ODS_CUM=2", "ODS_TOTAL=3", "ODS_MEDIAN=2", "ODS_BASIC=2" }) |needle| {
        try std.testing.expect(std.mem.indexOf(u8, log, needle) != null);
    }
}

test "FEAT-odsoutput missing objects warn empty noprint close and session reset" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var out: std.ArrayList(u8) = .empty;
    var log: []const u8 = "";
    const data = "data d; x=1; output; run;\n";
    for ([_][]const u8{
        "ods output Moments=m; proc univariate data=d noprint; var x; run;",
        "ods output Moments=m; proc univariate data=d(where=(x>99)); var x; run;",
        "ods output Moments=m; proc print data=d; run;",
        "ods output Moments=m; proc corr data=d; var x; run;",
    }) |source| {
        try std.testing.expectEqual(@as(u8, 0), try rcOf(a, &out, try std.fmt.allocPrint(a, "{s}{s}", .{ data, source }), &log));
        try std.testing.expect(std.mem.indexOf(u8, log, "Output 'Moments' was not created") != null);
    }
    try std.testing.expectEqual(@as(u8, 0), try rcOf(a, &out, data ++ "ods output Moments=m; ods output close; proc print data=d; run;", &log));
    try std.testing.expect(std.mem.indexOf(u8, log, "was not created") == null);
    try std.testing.expectEqual(@as(u8, 0), try rcOf(a, &out, "ods output Moments=m;", &log));
    try std.testing.expectEqual(@as(u8, 0), try rcOf(a, &out, data ++ "proc print data=d; run;", &log));
    try std.testing.expect(std.mem.indexOf(u8, log, "was not created") == null);
}

test "native UNIVARIATE SVGs and ODS data use M9 step tie and quantile coordinates" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io_ = std.testing.io;
    var dir = std.testing.tmpDir(.{});
    defer dir.cleanup();
    const path = try dir.dir.realPathFileAlloc(io_, ".", a);
    var d = sas.diag.Diagnostics.init(a);
    var out: std.ArrayList(u8) = .empty;
    const source =
        "data d; input x @@; datalines;\n-2 -1 -1 0 .5 .5 1 3\n;run;\n" ++
        "ods graphics on; ods output PPPlot=p QQPlot=q; proc univariate data=d noprint; var x; cdfplot/vscale=proportion; ppplot/normal(mu=0 sigma=1); qqplot/gamma(alpha=2 sigma=1); run;\n" ++
        "proc sql; select count(*) as rows from p;quit;proc print data=p noobs;run;\n" ++
        "ods graphics off;proc univariate data=d noprint;var x; qqplot/normal;run;\n" ++
        "ods graphics on;proc univariate data=d noprint;var x;probplot / normal(mu=0 sigma=1) rotate;run;\n";
    try interpretNative(a, &out, &d, source, io_, path);
    try std.testing.expect(!d.hasErrors());
    const cdf = try dir.dir.readFileAlloc(io_, "opensas-0001-cdf.svg", a, .limited(1 << 20));
    try std.testing.expectEqual(@as(usize, 6), std.mem.count(u8, cdf, " V"));
    try std.testing.expect(std.mem.indexOf(u8, cdf, "class=\"fitted\"") == null);
    const pp = try dir.dir.readFileAlloc(io_, "opensas-0002-pp.svg", a, .limited(1 << 20));
    try std.testing.expectEqual(@as(usize, 6), std.mem.count(u8, pp, "<circle "));
    try std.testing.expect(std.mem.indexOf(u8, pp, "data-y=\"0.375\" data-observed=\"-1\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, pp, "class=\"reference\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, out.items, "0.15866") != null);
    const qq = try dir.dir.readFileAlloc(io_, "opensas-0003-qq.svg", a, .limited(1 << 20));
    try std.testing.expectEqual(@as(usize, 8), std.mem.count(u8, qq, "<circle "));
    try std.testing.expect(std.mem.indexOf(u8, qq, "Gamma quantile") != null);
    try std.testing.expect(std.mem.indexOf(u8, qq, "class=\"reference\"") == null);
    const probability = try dir.dir.readFileAlloc(io_, "opensas-0004-probability.svg", a, .limited(1 << 20));
    try std.testing.expect(std.mem.indexOf(u8, probability, "Normal percentile") != null);
    try std.testing.expect(std.mem.indexOf(u8, probability, "rotate(-90)") != null);
    try std.testing.expectError(error.FileNotFound, dir.dir.access(io_, "opensas-0004-qq.svg", .{}));
}

test "native plots use listing GPATH grouped CLASS panels escaped labels and preserve existing files" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io_ = std.testing.io;
    var dir = std.testing.tmpDir(.{});
    defer dir.cleanup();
    const path = try dir.dir.realPathFileAlloc(io_, ".", a);
    const program = try std.fmt.allocPrint(a, "data sample; input site $ x; label x='A < B & C'; datalines;\nA 1\nA 2\nA 5\nB 3\nB 4\nB 7\n;run;\n" ++
        "ods listing gpath='{s}'; ods graphics on; proc univariate data=sample noprint; class site;var x;qqplot/normal(mu=est sigma=est);run;ods graphics off;", .{path});
    var d = sas.diag.Diagnostics.init(a);
    var out: std.ArrayList(u8) = .empty;
    try dir.dir.writeFile(io_, .{ .sub_path = "opensas-0001-qq.svg", .data = "existing" });
    try interpretNative(a, &out, &d, program, io_, null);
    try std.testing.expect(!d.hasErrors());
    const svg = try dir.dir.readFileAlloc(io_, "opensas-0002-qq.svg", a, .limited(1 << 20));
    try std.testing.expectEqual(@as(usize, 2), std.mem.count(u8, svg, "class=\"panel\""));
    try std.testing.expectEqual(@as(usize, 6), std.mem.count(u8, svg, "<circle "));
    try std.testing.expectEqual(@as(usize, 2), std.mem.count(u8, svg, "class=\"reference\""));
    try std.testing.expect(std.mem.indexOf(u8, svg, "site = A") != null);
    try std.testing.expect(std.mem.indexOf(u8, svg, "site = B") != null);
    try std.testing.expect(std.mem.indexOf(u8, svg, "A &lt; B &amp; C") != null);
    try std.testing.expectEqualStrings("existing", try dir.dir.readFileAlloc(io_, "opensas-0001-qq.svg", a, .limited(64)));
}

test "native histogram counts fit panels insets and suppression follow the public procedure" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io_ = std.testing.io;
    var dir = std.testing.tmpDir(.{});
    defer dir.cleanup();
    const path = try dir.dir.realPathFileAlloc(io_, ".", a);
    var d = sas.diag.Diagnostics.init(a);
    var out: std.ArrayList(u8) = .empty;
    const source = "data d;input x @@;datalines;\n0.12 0.23 0.31 0.48 0.52 0.76 0.87 1.03 1.29 1.36 1.70 2.28 2.74 3.52 4.85 6.21\n;run;\n" ++
        "title 'Breaking Strength';ods graphics on;proc univariate data=d noprint;var x;histogram x / endpoints=0 to 8 by 2 barlabel=count normal(fill noprint) outhistogram=bins;inset n mean='Average' / position=nw;" ++
        "cdf x / normal odstitle=title;inset normal(mu sigma) /format=6.2;" ++
        "histogram x / noplot;run;proc print data=bins noobs;run;" ++
        "ods graphics off;proc univariate data=d noprint;histogram x /outhistogram=still;run;proc print data=still;run;";
    try interpretNative(a, &out, &d, source, io_, path);
    try std.testing.expect(!d.hasErrors());
    const hist = try dir.dir.readFileAlloc(io_, "opensas-0001-histogram.svg", a, .limited(1 << 20));
    try std.testing.expectEqual(@as(usize, 4), std.mem.count(u8, hist, "class=\"bar\""));
    try std.testing.expect(std.mem.indexOf(u8, hist, "data-count=\"11\" data-height=\"68.75\"") != null);
    try std.testing.expectEqual(@as(usize, 4), std.mem.count(u8, hist, "class=\"bar-label\""));
    try std.testing.expect(std.mem.indexOf(u8, hist, ">Average</text>") != null);
    try std.testing.expect(std.mem.indexOf(u8, hist, ">1.766875</text>") != null);
    try std.testing.expect(std.mem.indexOf(u8, hist, "class=\"density-fill\"") != null);
    const cdf = try dir.dir.readFileAlloc(io_, "opensas-0002-cdf.svg", a, .limited(1 << 20));
    try std.testing.expect(std.mem.indexOf(u8, cdf, "Breaking Strength") != null);
    try std.testing.expect(std.mem.indexOf(u8, cdf, ">1.77</text>") != null);
    try std.testing.expect(std.mem.indexOf(u8, cdf, ">1.76</text>") != null);
    try std.testing.expectError(error.FileNotFound, dir.dir.access(io_, "opensas-0003-histogram.svg", .{}));
}

test "interpretEmbedded retains histogram SVG without a filesystem" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var d = sas.diag.Diagnostics.init(a);
    var out: std.ArrayList(u8) = .empty;
    var svgs: std.ArrayList(sas.proc.native_graphics.Graphic) = .empty;
    const source =
        \\data d; input x @@; datalines;
        \\1 2 2 3 5
        \\; run;
        \\ods graphics on;
        \\proc univariate data=d noprint; var x; histogram x; run;
    ;
    try interpretEmbedded(a, &out, &d, source, &svgs);
    try std.testing.expect(!d.hasErrors());
    try std.testing.expectEqual(@as(usize, 1), svgs.items.len);
    try std.testing.expectEqualStrings("histogram", svgs.items[0].kind);
    try std.testing.expect(std.mem.indexOf(u8, svgs.items[0].bytes, "<svg") != null);
    try std.testing.expect(std.mem.indexOf(u8, svgs.items[0].bytes, "data-kind=\"histogram\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, try d.render(), "SVG graphic retained (histogram)") != null);
}

test "interpretEmbedded keeps the plots drawn before a step that stops the run" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var d = sas.diag.Diagnostics.init(a);
    var out: std.ArrayList(u8) = .empty;
    var svgs: std.ArrayList(sas.proc.native_graphics.Graphic) = .empty;
    const source =
        \\data d; input x @@; datalines;
        \\1 2 2 3 5
        \\; run;
        \\ods graphics on;
        \\proc univariate data=d noprint; var x; histogram x; run;
        \\proc sort data=d; bogus x; run;
    ;
    interpretEmbedded(a, &out, &d, source, &svgs) catch {};
    try std.testing.expect(d.hasErrors());
    try std.testing.expectEqual(@as(usize, 1), svgs.items.len);
    try std.testing.expectEqualStrings("histogram", svgs.items[0].kind);
}

test "D-035 a missing default graph keeps the listing and later steps, exit 2" {
    const data =
        \\data d; do i = 1 to 24; g = ifc(i < 13, 'a', 'b'); x = mod(i*7, 11) + i/10;
        \\y = mod(i*5, 13) + i/7; z = mod(i*3, 17) + x/3; w = i + mod(i, 4); t = i; output; end; run;
        \\
    ;
    const after =
        \\
        \\proc print data=d(obs=1); var w; run;
    ;
    for ([_][]const u8{
        "proc reg data=d; model y=x; run; quit;",
        "proc glm data=d; class g; model y=g; run; quit;",
        "proc ttest data=d; class g; var y; run;",
        "proc pls data=d; model y=x z w; run;",
    }) |step| {
        var listings: [2][]const u8 = undefined;
        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena.deinit();
        const a = arena.allocator();
        for ([_][]const u8{ "ods graphics off;\n", "ods graphics on;\n" }, 0..) |ods, i| {
            var d = sas.diag.Diagnostics.init(a);
            var out: std.ArrayList(u8) = .empty;
            var svgs: std.ArrayList(sas.proc.native_graphics.Graphic) = .empty;
            try interpretEmbedded(a, &out, &d, try std.mem.concat(a, u8, &.{ ods, data, step, after }), &svgs);
            listings[i] = out.items;
            errdefer std.debug.print("{s}\n{s}\n", .{ step, d.render() catch "" });
            try std.testing.expect(!d.hasErrors());
            try std.testing.expectEqual(@as(u8, if (i == 0) 0 else 2), processExitCode(&d));
        }
        errdefer std.debug.print("{s}\n", .{step});
        try std.testing.expectEqualStrings(listings[0], listings[1]);
    }
    sas.diag.resetGap();
}

test "GAP-defaultgraphs steps for which SAS draws no default graph exit 0 under ODS GRAPHICS ON" {
    const data =
        \\data d; do i = 1 to 48; g = mod(i, 2); h = mod(int(i/2), 3); k = mod(int(i/6), 2);
        \\x = mod(i*7, 11) + i/10; y = mod(i*5, 13) + i/7; z = mod(i*3, 17) + x/3; w = i + mod(i, 4);
        \\c = mod(i*3, 5); output; end; run;
        \\proc corr data=d noprint outp=pc; var y x z; run;
        \\proc corr data=d noprint cov outp=pv(type=cov); var y x z; run;
        \\proc reg data=d noprint outsscp=ps; model y=x z; run; quit;
        \\
    ;
    const after =
        \\
        \\proc print data=d(obs=1); var w; run;
    ;
    // One step per procedure checks default graph handling.
    const quiet = [_][]const u8{
        "proc hpreg data=d; model y=x z; run;",
        "options linesize=160;\nproc glmselect data=d; model y=x / selection=none; run;",
        "proc glmselect data=d; effect s=spline(x); model y=s / selection=none; run;",
        "proc factor data=d; var x y z w; run;",
        "proc gampl data=d seed=1; model y=param(x z); run;",
        "proc hpgenselect data=d; model c=x z / dist=poisson; run;",
        "proc reg data=pc; model y=x z; run; quit;",
        "proc reg data=pv; model y=x z; run; quit;",
        "proc reg data=ps; model y=x z; run; quit;",
        "proc glm data=d; class g h k; model y=g h k; run; quit;",
    };
    // NLMIXED and HPQUANTSELECT have no complete fit yet: their steps that end
    // in a SAS user error must stay rc 1, which a graph warning would turn into 2.
    const user_error = [_][]const u8{
        "data m; set d; if i = 3 then h = .; run;\nproc nlmixed data=m; eta=b0+b1*x+u; model y~normal(eta,s2); random u~normal(0,v) subject=h; run;",
        "data m; set d; y = .; run;\nproc hpquantselect data=m; model y=x; run;",
    };
    // Shapes next to those where SAS draws: the warning (rc 2) stays.
    const drawn = [_][]const u8{
        "proc reg data=d; model y=x z; run; quit;",
        "proc glm data=d; class g h k; model y=g h; run; quit;",
        "proc glm data=d; class g h k; model y=g h k; means g; run; quit;",
        "proc glm data=d; class g h k; model y=g h k; lsmeans g; run; quit;",
    };
    // A graph asked for by name stays an error.
    const named = [_][]const u8{
        "proc factor data=d plots=scree; var x y z w; run;",
        "proc glmselect data=d plots=all; model y=x z w; run;",
        "proc gampl data=d plots seed=1; model y=param(x z); run;",
        "proc glm data=d plots=all; class g h k; model y=g h k; run; quit;",
        "proc reg data=pc plots=residualbypredicted; model y=x z; run; quit;",
    };
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_][]const []const u8{ &quiet, &drawn, &named, &user_error }, 0..) |steps, group| for (steps) |step| {
        var listings: [2][]const u8 = undefined;
        for ([_][]const u8{ "ods graphics off;\n", "ods graphics on;\n" }, 0..) |ods, i| {
            if (group == 2 and i == 0) continue;
            var d = sas.diag.Diagnostics.init(a);
            var out: std.ArrayList(u8) = .empty;
            var svgs: std.ArrayList(sas.proc.native_graphics.Graphic) = .empty;
            try interpretEmbedded(a, &out, &d, try std.mem.concat(a, u8, &.{ ods, data, step, after }), &svgs);
            listings[i] = out.items;
            errdefer std.debug.print("{s}\n{s}\n", .{ step, d.render() catch "" });
            try std.testing.expectEqual(group >= 2, d.hasErrors());
            const code: u8 = if (group == 3) 1 else if (group == 2 or (group == 1 and i == 1)) 2 else 0;
            try std.testing.expectEqual(code, processExitCode(&d));
        }
        errdefer std.debug.print("{s}\n", .{step});
        if (group != 2) try std.testing.expectEqualStrings(listings[0], listings[1]);
    };
    sas.diag.resetGap();
}

test "GAP-regplotsglobal PROC REG PLOTS global options and the MAXPOINTS= cutoff" {
    const data =
        \\ods graphics on;
        \\data d; do i = 1 to 24; x = mod(i*7, 11) + i/10; z = mod(i*3, 17) + x/3;
        \\y = mod(i*5, 13) + i/7; output; end; run;
        \\
    ;
    // Check default graphs, warnings and failures for each option combination.
    const Case = struct { header: []const u8, model: []const u8 = "y=x", code: u8, log: []const u8 = "" };
    const most = "Most ODS graphics with more than 10 points have been suppressed. Use the PLOTS(MAXPOINTS= ) option in the PROC REG statement to change or override the cutoff.";
    const missing = "default ODS graphics are not implemented";
    const drawn = "graphical output is not implemented";
    const cases = [_]Case{
        // Nothing left to draw.
        .{ .header = "plots(only maxpoints=10)=residualbypredicted", .code = 0, .log = most },
        .{ .header = "plots(label modellabel unpack useall stats=(aic default) only maxpoints=10)", .code = 0, .log = most },
        .{ .header = "plots(maxpoints=10 25)=residualbypredicted", .model = "y=x z", .code = 0, .log = "ODS graphics with more than 10 points" },
        .{ .header = "plots(only)", .code = 0 },
        .{ .header = "plots(maxpoints=10)=none", .code = 0 },
        .{ .header = "plots(maxpoints=10)=residualbypredicted noprint", .code = 0, .log = "ODS Graphics are not produced when you specify the NOPRINT option" },
        // SAS still draws the residual and fit heat maps (D-035).
        .{ .header = "plots(maxpoints=10)=residualbypredicted", .code = 2, .log = most },
        .{ .header = "plots(maxpoints=10)=(residualbypredicted predictions(x=x))", .code = 2, .log = missing },
        .{ .header = "plots(maxpoints=23)", .code = 2, .log = missing },
        // Within the cutoff the requested plot is drawn by SAS: a gap.
        .{ .header = "plots(maxpoints=24)=residualbypredicted", .code = 2, .log = drawn },
        .{ .header = "plots(maxpoints=none)=residualbypredicted", .code = 2, .log = drawn },
        .{ .header = "plots(only)=residualbypredicted", .code = 2, .log = drawn },
        .{ .header = "plots(maxpoints=10)=diagnostics", .code = 2, .log = "this PLOTS request is not implemented" },
        // User errors.
        .{ .header = "plots(maxpoints=0)=residualbypredicted", .code = 1, .log = "less than the minimum allowed value of 1" },
        .{ .header = "plots(bogus)=residualbypredicted", .code = 1, .log = "syntax error" },
        .{ .header = "plots(stats=bogus)", .code = 1, .log = "syntax error" },
        .{ .header = "plots(maxpoints=10)=predictions(x=nosuch)", .code = 1, .log = "Variable NOSUCH not found." },
    };
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for (cases) |c| {
        var d = sas.diag.Diagnostics.init(a);
        var out: std.ArrayList(u8) = .empty;
        var svgs: std.ArrayList(sas.proc.native_graphics.Graphic) = .empty;
        const step = try std.fmt.allocPrint(a, "proc reg data=d {s}; model {s}; run; quit;", .{ c.header, c.model });
        try interpretEmbedded(a, &out, &d, try std.mem.concat(a, u8, &.{ data, step }), &svgs);
        const log = try d.render();
        errdefer std.debug.print("{s}\n{s}\n", .{ step, log });
        try std.testing.expectEqual(c.code, processExitCode(&d));
        try std.testing.expect(std.mem.indexOf(u8, log, c.log) != null);
        const printed = c.code == 0 and std.mem.indexOf(u8, c.header, "noprint") == null;
        if (printed or std.mem.eql(u8, c.log, most) or std.mem.eql(u8, c.log, missing))
            try std.testing.expect(std.mem.indexOf(u8, out.items, "Parameter Estimates") != null);
        try std.testing.expectEqual(@as(usize, 0), svgs.items.len);
    }
    sas.diag.resetGap();
}

test "GAP-defaultgraphaudit procedures report the default graphs SAS draws, and only those" {
    const data =
        \\data d; do i = 1 to 48; g = mod(i, 2); h = mod(int(i/2), 3); k = mod(int(i/6), 2);
        \\x = mod(i*7, 11) + i/10; v = mod(i*3, 17) + i/9; u = mod(i*11, 19) + i/8;
        \\y = 2 + x/2 + mod(i*5, 13)/3 + g; q = mod(i*5, 7); c = ifc(g = 0, 'a', 'b'); output; end; run;
        \\data m; set d; if i = 3 then y = .; run;
        \\
    ;
    const after =
        \\
        \\proc print data=d(obs=1); var x; run;
    ;
    // Check which model shapes produce default graphs.
    const drawn = [_][]const u8{
        "proc surveyreg data=d; model y=x; run;",
        "proc surveyreg data=d; class g; model y=g x; run;",
        "proc surveymeans data=d; var y; run;",
        "proc loess data=d; model q=v / smooth=0.6; run;",
        "proc robustreg data=d; model y=x; run;",
        "proc quantreg data=d algorithm=simplex ci=none; model y=x; run;",
        "proc transreg data=m; model identity(y)=identity(x) class(c / zero=none); run;",
        "proc mixed data=d; class g h; model y=g|h; slice g*h / sliceby=h diff; run;",
        "proc glm data=d; model y=x v; run; quit;",
        "proc glm data=d; class g h; model y=g; run; quit;",
        "proc glm data=d; class g h; model y=g h; means g; run; quit;",
        "proc glm data=d; class g; model y=g x; run; quit;",
        "data t; input count f; n = 5; datalines;\n0 213\n1 128\n2 37\n3 18\n4 3\n5 1\n;\nrun;\nproc fmm data=t noitprint; model count/n = / k=2; freq f; run;",
    };
    const quiet = [_][]const u8{
        "proc surveyreg data=d; model y=x v; run;",
        "proc surveyreg data=d; class g; model y=g; run;",
        "proc surveymeans data=d; class g; var g; run;",
        "proc mixed data=d; class g h; model y=g|h; slice g*h / sliceby=h; run;",
        "proc hpmixed data=d nofit; class g h; model y=g; random h; run;",
        "proc genmod data=d; class g; model y=x g; run;",
        "proc transreg data=m; model identity(y)=class(c / zero=none); run;",
        "proc rsreg data=d; model y=x v; run;",
        "proc glm data=d; model y=x v u; run; quit;",
        "proc glm data=d; class g; model y=g x v; run; quit;",
        "proc glm data=d; class g h; model y=g h x v; run; quit;",
        "proc glm data=d; class g; model y x v=g / nouni; repeated t 3; run; quit;",
        "proc anova data=d; class g; model y=g / nouni; run; quit;",
        "data t; input count f; n = 5; datalines;\n0 213\n1 128\n2 37\n3 18\n4 3\n5 1\n;\nrun;\nproc fmm data=t noitprint; model count/n = / k=1; freq f; run;",
    };
    // HPLMIXED has no complete fit yet; its step is a gap either way, and SAS
    // draws no graph, so nothing about graphs is reported.
    const incomplete = [_][]const u8{
        "data r; do s = 1 to 6; do t = 1 to 4; y = s + t*(1 + mod(s, 3)) + mod(s*t, 5)/3; output; end; end; run;\nproc hplmixed data=r; class s; model y=t; random intercept t / subject=s type=un; performance nthreads=1; run;",
    };
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_][]const []const u8{ &quiet, &drawn, &incomplete }, 0..) |steps, group| for (steps) |step| {
        var listings: [2][]const u8 = undefined;
        for ([_][]const u8{ "ods graphics off;\n", "ods graphics on;\n" }, 0..) |ods, i| {
            var d = sas.diag.Diagnostics.init(a);
            var out: std.ArrayList(u8) = .empty;
            var svgs: std.ArrayList(sas.proc.native_graphics.Graphic) = .empty;
            try interpretEmbedded(a, &out, &d, try std.mem.concat(a, u8, &.{ ods, data, step, after }), &svgs);
            listings[i] = out.items;
            errdefer std.debug.print("{s}\n{s}\n", .{ step, d.render() catch "" });
            try std.testing.expectEqual(group == 2, d.hasErrors());
            try std.testing.expectEqual(@as(u8, if (group == 2 or (group == 1 and i == 1)) 2 else 0), processExitCode(&d));
            if (group != 1) try std.testing.expect(std.mem.indexOf(u8, try d.render(), "under ODS GRAPHICS") == null);
        }
        errdefer std.debug.print("{s}\n", .{step});
        // Natively drawn graphs may add listing notes; a quiet step may not.
        if (group != 1) try std.testing.expectEqualStrings(listings[0], listings[1]);
    };
    // PSMATCH warns about unmatched units on these rows (rc 1 by itself).
    const matched =
        \\data pt; do id = 1 to 100; gender = mod(id, 2); age = 30 + mod(id*7, 45) + sin(id)/3;
        \\bmi = 20 + mod(id, 12) + cos(id*2)/5; drug = (mod(id*13, 7) + (age > 50) > 4); output; end; run;
        \\proc psmatch data=pt region=cs; class drug gender; psmodel drug(treated='1')=gender age bmi;
        \\match method=greedy distance=lps; assess lps var=(age); run;
    ;
    for ([_][]const u8{ "ods graphics off;\n", "ods graphics on;\n" }, [_]u8{ 1, 2 }) |ods, code| {
        var d = sas.diag.Diagnostics.init(a);
        var out: std.ArrayList(u8) = .empty;
        var svgs: std.ArrayList(sas.proc.native_graphics.Graphic) = .empty;
        try interpretEmbedded(a, &out, &d, try std.mem.concat(a, u8, &.{ ods, matched }), &svgs);
        errdefer std.debug.print("{s}\n", .{d.render() catch ""});
        try std.testing.expectEqual(code, processExitCode(&d));
    }
    sas.diag.resetGap();
}

test "comparative histogram aligns class bars and renders a kernel grid" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io_ = std.testing.io;
    var dir = std.testing.tmpDir(.{});
    defer dir.cleanup();
    const path = try dir.dir.realPathFileAlloc(io_, ".", a);
    var d = sas.diag.Diagnostics.init(a);
    var out: std.ArrayList(u8) = .empty;
    const source = "data d;input g x @@;datalines;\n0 1 0 2 0 3 0 4 1 5 1 6 1 7 1 8\n;run;ods graphics on;proc univariate data=d noprint;class g;var x;histogram x /kernel(c=.6) vscale=count;inset n mean std /pos=ne;run;";
    try interpretNative(a, &out, &d, source, io_, path);
    try std.testing.expect(!d.hasErrors());
    const hist = try dir.dir.readFileAlloc(io_, "opensas-0001-histogram.svg", a, .limited(1 << 20));
    try std.testing.expectEqual(@as(usize, 2), std.mem.count(u8, hist, "class=\"panel\""));
    try std.testing.expectEqual(@as(usize, 2), std.mem.count(u8, hist, "class=\"kernel\""));
    try std.testing.expect(std.mem.indexOf(u8, hist, "g = 1") != null);
    try std.testing.expectEqual(@as(usize, 2), std.mem.count(u8, hist, "data-pos=\"ne\""));
    try std.testing.expect(std.mem.indexOf(u8, hist, ">Count</text>") != null);
}

test "CORR native geometry reproduces M9 ellipses and matrix cells" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io_ = std.testing.io;
    var dir = std.testing.tmpDir(.{});
    defer dir.cleanup();
    const path = try dir.dir.realPathFileAlloc(io_, ".", a);
    var d = sas.diag.Diagnostics.init(a);
    var out: std.ArrayList(u8) = .empty;
    const source = "data d;input x y z @@;datalines;\n1 8 4 2 6 1 2 6 5 3 2 2 4 5 6 5 3 2 6 1 5 8 4 8 9 1 3\n;run;ods graphics on;" ++
        "proc corr data=d plots=(scatter(ellipse=confidence alpha=.1) scatter(ellipse=prediction alpha=.1));var x;with y;run;" ++
        "proc corr data=d plots=matrix(nvar=2 nwith=1);var x z; with y z;run;" ++
        "proc corr data=d plots=matrix(hist);var x y z;run;";
    try interpretNative(a, &out, &d, source, io_, path);
    try std.testing.expect(!d.hasErrors());
    const ci = try dir.dir.readFileAlloc(io_, "opensas-0001-scatter.svg", a, .limited(1 << 20));
    const pred = try dir.dir.readFileAlloc(io_, "opensas-0002-scatter.svg", a, .limited(1 << 20));
    // F(2,7) gives first transformed vertices (502.77,320.76) and
    // (859.29,470.96). The prediction contour is clipped by the frame.
    try std.testing.expect(std.mem.indexOf(u8, ci, "data-factor=\"0.82728687011844") != null);
    try std.testing.expect(std.mem.indexOf(u8, ci, "M502.77 320.76") != null);
    try std.testing.expect(std.mem.indexOf(u8, pred, "M859.29 470.96") != null);
    try std.testing.expectEqual(@as(usize, 9), std.mem.count(u8, ci, "class=\"point\""));
    try std.testing.expectEqual(@as(usize, 2), std.mem.count(u8, ci, "data-x=\"2\" data-y=\"6\""));
    const rect = try dir.dir.readFileAlloc(io_, "opensas-0003-matrix.svg", a, .limited(1 << 20));
    try std.testing.expectEqual(@as(usize, 2), std.mem.count(u8, rect, "class=\"panel\""));
    try std.testing.expectEqual(@as(usize, 18), std.mem.count(u8, rect, "class=\"point\""));
    try std.testing.expect(std.mem.indexOf(u8, rect, "data-x-variable=\"z\" data-y-variable=\"y\"") != null);
    const mat = try dir.dir.readFileAlloc(io_, "opensas-0004-matrix.svg", a, .limited(1 << 20));
    try std.testing.expectEqual(@as(usize, 9), std.mem.count(u8, mat, "class=\"panel\""));
    try std.testing.expectEqual(@as(usize, 54), std.mem.count(u8, mat, "class=\"point\""));
    try std.testing.expect(std.mem.count(u8, mat, "class=\"bin\"") >= 3);
}

test "CORR partial residual coordinates and degenerate, missing and suppressed plots" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io_ = std.testing.io;
    var dir = std.testing.tmpDir(.{});
    defer dir.cleanup();
    const path = try dir.dir.realPathFileAlloc(io_, ".", a);
    var d = sas.diag.Diagnostics.init(a);
    var out: std.ArrayList(u8) = .empty;
    const source = "data d;input x y k k2 flat @@;datalines;\n9 10 -1 -2 4 7 6 -1 -2 4 13 0 1 2 4 11 4 1 2 4 . 12 3 6 4 12 . 0 0 4\n;run;ods graphics on;" ++
        "proc corr data=d plots=scatter(ellipse=none);var x y;partial k k2;run;" ++
        "proc corr data=d plots=scatter;var flat;with y;run;" ++
        "proc corr data=d plots(maxpoints=3)=scatter;var x y;run;proc corr data=d plots=none;var x y;run;" ++
        "proc corr data=d;var x y;run;proc corr data=d noprint plots=matrix;var x y;run;" ++
        "ods graphics off;proc corr data=d plots=scatter;var x y;run;";
    try interpretNative(a, &out, &d, source, io_, path);
    try std.testing.expect(!d.hasErrors());
    const partial = try dir.dir.readFileAlloc(io_, "opensas-0001-scatter.svg", a, .limited(1 << 20));
    for ([_][]const u8{ "data-x=\"1\" data-y=\"2\"", "data-x=\"-1\" data-y=\"-2\"", "data-x=\"1\" data-y=\"-2\"", "data-x=\"-1\" data-y=\"2\"", "x residual" }) |part| try std.testing.expect(std.mem.indexOf(u8, partial, part) != null);
    const flat = try dir.dir.readFileAlloc(io_, "opensas-0002-scatter.svg", a, .limited(1 << 20));
    try std.testing.expectEqual(@as(usize, 5), std.mem.count(u8, flat, "class=\"point\""));
    try std.testing.expect(std.mem.indexOf(u8, flat, "class=\"ellipse\"") == null);
    try std.testing.expect(std.mem.indexOf(u8, flat, "class=\"legend\"") == null);
    try std.testing.expectError(error.FileNotFound, dir.dir.access(io_, "opensas-0003-scatter.svg", .{}));
    try std.testing.expectError(error.FileNotFound, dir.dir.access(io_, "opensas-0003-matrix.svg", .{}));
    try std.testing.expect(std.mem.indexOf(u8, try d.render(), "Scatter plots with more than 3 points have been suppressed") != null);
}

test "ODS listing selections expire while NONE persists and captured tables survive exclusion" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var d = sas.diag.Diagnostics.init(a);
    var out: std.ArrayList(u8) = .empty;
    try interpret(a, &out, &d,
        "data sample;input x;datalines;\n1\n3\n5\n;\nrun;\n" ++
        "ods select Moments;proc univariate data=sample;var x;run;\n" ++
        "ods listing exclude Moments;ods output Moments=captured;proc univariate data=sample;var x;run;\n" ++
        "ods select none;proc print data=sample;run;proc print data=sample;run;\n" ++
        "ods select all;proc print data=captured noobs;var Label1;run;\n" ++
        "ods listing close;proc print data=sample;run;ods listing;\n" ++
        "proc univariate data=sample;var x;run;\n", null);
    try std.testing.expect(!d.hasErrors());
    try std.testing.expectEqual(@as(usize, 2), std.mem.count(u8, out.items, "Moments\n"));
    try std.testing.expectEqual(@as(usize, 2), std.mem.count(u8, out.items, "Basic Statistical Measures"));
    try std.testing.expectEqual(@as(usize, 3), std.mem.count(u8, out.items, "The UNIVARIATE Procedure"));
    try std.testing.expect(std.mem.indexOf(u8, out.items, "Label1") != null);
    try std.testing.expect(std.mem.indexOf(u8, out.items, "Obs   x") == null);
}

test "ODS TRACE follows selected CORR object paths independently in each BY group" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var diagnostics = sas.diag.Diagnostics.init(a);
    var out: std.ArrayList(u8) = .empty;
    try interpret(a, &out, &diagnostics,
        "data d;input site $ x y;datalines;\nA 1 3\nA 2 1\nA 5 4\nB 3 2\nB 4 6\nB 7 5\n;\nrun;\n" ++
        "ods trace on;ods select PearsonCorr;proc corr data=d;by site;var x y;run;ods trace off;\n", null);
    try std.testing.expect(!diagnostics.hasErrors());
    const log = try diagnostics.render();
    try std.testing.expectEqual(@as(usize, 2), std.mem.count(u8, log, "Output Added:"));
    for ([_][]const u8{ "Name:       PearsonCorr", "Label:      Pearson Correlations", "Template:   base.corr.StackedMatrix" }) |line|
        try std.testing.expectEqual(@as(usize, 2), std.mem.count(u8, log, line));
    try std.testing.expect(std.mem.indexOf(u8, log, "Path:       Corr.ByGroup1.PearsonCorr") != null);
    try std.testing.expect(std.mem.indexOf(u8, log, "Path:       Corr.ByGroup2.PearsonCorr") != null);
    try std.testing.expect(std.mem.indexOf(u8, out.items, "Simple Statistics") == null);
    try std.testing.expectEqual(@as(usize, 2), std.mem.count(u8, out.items, "Pearson Correlation Coefficients"));
}

test "FREQ graph geometry uses ordered weighted counts, test proportions and null cells" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io_ = std.testing.io;
    var dir = std.testing.tmpDir(.{});
    defer dir.cleanup();
    const path = try dir.dir.realPathFileAlloc(io_, ".", a);
    var d = sas.diag.Diagnostics.init(a);
    var out: std.ArrayList(u8) = .empty;
    const source = "ods graphics on;data gce;input r c w @@;datalines;\n1 1 3 1 2 1 1 3 0 2 1 0 2 2 2 2 3 2\n;run;" ++
        "proc freq data=gce;weight w/zeros;tables r*c/plots(only)=freqplot(twoway=cluster scale=percent);run;" ++
        "data grades;input label $ n @@;datalines;\nC 3 A 1 B 2\n;run;proc freq data=grades order=data;weight n;tables label/plots(only)=cumfreqplot(type=dotplot scale=percent);run;" ++
        "data g;input r n @@;datalines;\n1 2 2 7 3 1\n;run;proc freq data=g;weight n / zeros;tables r/chisq(testp=(.2 .3 .5)) plots(only)=deviationplot;run;" ++
        "ods graphics off;proc freq data=g;weight n;tables r /plots=freqplot;run;";
    try interpretNative(a, &out, &d, source, io_, path);
    try std.testing.expect(!d.hasErrors());
    const cluster = try dir.dir.readFileAlloc(io_, "opensas-0001-freqplot.svg", a, .limited(1 << 20));
    try std.testing.expectEqual(@as(usize, 6), std.mem.count(u8, cluster, "class=\"bar\""));
    try std.testing.expectEqual(@as(usize, 2), std.mem.count(u8, cluster, "data-count=\"0\" data-value=\"0\""));
    try std.testing.expect(std.mem.indexOf(u8, cluster, "data-count=\"3\" data-value=\"37.5\"") != null);
    const cum = try dir.dir.readFileAlloc(io_, "opensas-0002-cumfreqplot.svg", a, .limited(1 << 20));
    try std.testing.expectEqual(@as(usize, 3), std.mem.count(u8, cum, "class=\"dot\""));
    try std.testing.expect(std.mem.indexOf(u8, cum, "cx=\"368.50\" cy=\"320.33\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, cum, "data-count=\"2\" data-value=\"100\"") != null);
    const dev = try dir.dir.readFileAlloc(io_, "opensas-0003-deviationplot.svg", a, .limited(1 << 20));
    try std.testing.expect(std.mem.indexOf(u8, dev, "data-count=\"7\" data-value=\"1.333333") != null);
    try std.testing.expect(std.mem.indexOf(u8, dev, "data-count=\"1\" data-value=\"-0.8\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, dev, "Pr &gt; ChiSq   0.0140") != null);
    try std.testing.expectError(error.FileNotFound, dir.dir.access(io_, "opensas-0004-freqplot.svg", .{}));
}
test "FREQ mosaic and agreement geometry preserve margins and diagonal counts" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io_ = std.testing.io;
    var dir = std.testing.tmpDir(.{});
    defer dir.cleanup();
    const path = try dir.dir.realPathFileAlloc(io_, ".", a);
    var d = sas.diag.Diagnostics.init(a);
    var out: std.ArrayList(u8) = .empty;
    const source = "ods graphics on;data g;input r c n @@;datalines;\n1 1 4 1 2 2 2 1 1 2 2 3\n;run;proc freq data=g;weight n;tables r*c /plots(only)=mosaicplot;tables r*c /agree plots(only)=agreeplot;run;" ++
        "proc freq data=g;weight n;tables r*c /agree plots=none;run;proc freq data=g noprint;weight n;tables r*c /plots=mosaicplot;run;";
    try interpretNative(a, &out, &d, source, io_, path);
    try std.testing.expect(!d.hasErrors());
    const mosaic = try dir.dir.readFileAlloc(io_, "opensas-0001-mosaicplot.svg", a, .limited(1 << 20));
    try std.testing.expectEqual(@as(usize, 4), std.mem.count(u8, mosaic, "class=\"tile\""));
    try std.testing.expect(std.mem.indexOf(u8, mosaic, "data-count=\"4\" data-value=\"0.4\"") != null);
    const agree = try dir.dir.readFileAlloc(io_, "opensas-0002-agreeplot.svg", a, .limited(1 << 20));
    try std.testing.expectEqual(@as(usize, 2), std.mem.count(u8, agree, "class=\"exact\""));
    try std.testing.expect(std.mem.indexOf(u8, agree, "class=\"exact\" x=\"102.00\" y=\"304.00\" width=\"160.00\" height=\"160.00\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, agree, "class=\"exact\" x=\"382.00\" y=\"64.00\" width=\"120.00\" height=\"120.00\"") != null);
    try std.testing.expectError(error.FileNotFound, dir.dir.access(io_, "opensas-0003-agreeplot.svg", .{}));
}

test "FREQ grouped horizontal dots use column facets and row levels in the saved analysis order" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io_ = std.testing.io;
    var dir = std.testing.tmpDir(.{});
    defer dir.cleanup();
    const path = try dir.dir.realPathFileAlloc(io_, ".", a);
    var d = sas.diag.Diagnostics.init(a);
    var out: std.ArrayList(u8) = .empty;
    const source = "ods graphics on;data d;input r $ c $ n @@;datalines;\nBlue West 2 Green West 3 Blue East 5 Green East 1\n;run;" ++
        "proc freq data=d order=data;weight n;tables r*c /plots(only)=freqplot(type=dotplot scale=grouppercent);run;";
    try interpretNative(a, &out, &d, source, io_, path);
    try std.testing.expect(!d.hasErrors());
    const plot = try dir.dir.readFileAlloc(io_, "opensas-0001-freqplot.svg", a, .limited(1 << 20));
    try std.testing.expectEqual(@as(usize, 2), std.mem.count(u8, plot, "class=\"panel\""));
    try std.testing.expect(std.mem.indexOf(u8, plot, ">c = West</text>") != null);
    try std.testing.expect(std.mem.indexOf(u8, plot, "data-count=\"2\" data-value=\"40\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, plot, "data-count=\"5\" data-value=\"83.333333") != null);
}

test "QQPLOT percentile axes use theoretical quantiles, reference units and rotated orientation" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io_ = std.testing.io;
    var dir = std.testing.tmpDir(.{});
    defer dir.cleanup();
    const path = try dir.dir.realPathFileAlloc(io_, ".", a);
    var d = sas.diag.Diagnostics.init(a);
    var out: std.ArrayList(u8) = .empty;
    const source = "data d;input x @@;datalines;\n.8 1 1.8 2.5 4 6 10.5 14\n;run;ods graphics on;proc univariate data=d noprint;var x;" ++
        "qqplot /lognormal(sigma=.5) square pctlaxis(grid label='Population percentile' pctlorder=25 50 75) href=.8 to 1.2 by .2 vref=2 to 6 by 2;" ++
        "qqplot /normal rotate pctlaxis(grid pctlorder=25 50 75);probplot /lognormal(sigma=.5) href=95;run;";
    try interpretNative(a, &out, &d, source, io_, path);
    try std.testing.expect(!d.hasErrors());
    const lognormal = try dir.dir.readFileAlloc(io_, "opensas-0001-qq.svg", a, .limited(1 << 20));
    try std.testing.expectEqual(@as(usize, 3), std.mem.count(u8, lognormal, "class=\"href\""));
    try std.testing.expectEqual(@as(usize, 3), std.mem.count(u8, lognormal, "class=\"vref\""));
    try std.testing.expectEqual(@as(usize, 3), std.mem.count(u8, lognormal, "class=\"percentile-grid\""));
    try std.testing.expect(std.mem.indexOf(u8, lognormal, ">Population percentile</text>") != null);
    // exp(0.5 * Phi^-1(0.25)) and exp(0.5 * Phi^-1(0.5)).
    try std.testing.expect(std.mem.indexOf(u8, lognormal, "data-percent=\"25\" data-quantile=\"0.713734") != null);
    try std.testing.expect(std.mem.indexOf(u8, lognormal, "data-percent=\"50\" data-quantile=\"1\" text-anchor=\"middle\"") != null);
    const normal = try dir.dir.readFileAlloc(io_, "opensas-0002-qq.svg", a, .limited(1 << 20));
    try std.testing.expect(std.mem.indexOf(u8, normal, "data-percent=\"25\" data-quantile=\"-0.674489") != null);
    try std.testing.expect(std.mem.indexOf(u8, normal, "data-percent=\"50\" data-quantile=\"0\" text-anchor=\"start\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, normal, "rotate(90)\">Normal percentile</text>") != null);
    const prob = try dir.dir.readFileAlloc(io_, "opensas-0003-probability.svg", a, .limited(1 << 20));
    try std.testing.expect(std.mem.indexOf(u8, prob, "class=\"href\" data-value=\"95\" data-position=\"2.2760166085") != null);
}

test "ODS graph selection routes qualified M9 paths and keeps QQ point capture independent" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io_ = std.testing.io;
    var dir = std.testing.tmpDir(.{});
    defer dir.cleanup();
    const path = try dir.dir.realPathFileAlloc(io_, ".", a);
    var d = sas.diag.Diagnostics.init(a);
    var out: std.ArrayList(u8) = .empty;
    const src = "data t;input g x y @@;datalines;\n1 1 2 1 2 3 1 3 1 2 2 3 2 3 1 2 1 2\n;run;ods graphics on;ods trace on;" ++
        "ods select Histogram;ods output QQPlot=points;proc univariate data=t noprint;var x;histogram;qqplot;run;ods output close;" ++
        "ods select Corr.ByGroup2.'Scatter Plots'n.ScatterPlot;proc corr data=t plots=(matrix scatter);by g;var x y;run;" ++
        "ods select Freq.ByGroup1.Table2.MosaicPlot;proc freq data=t;by g;tables x /plots=freqplot;tables x*y /plots=mosaicplot;run;" ++
        "ods trace off;ods listing close;proc univariate data=t noprint;var x; histogram;run;ods listing;proc print data=points;run;";
    try interpretNative(a, &out, &d, src, io_, path);
    try std.testing.expect(!d.hasErrors());
    const log = try d.render();
    for ([_][]const u8{ "Univariate.x.Histogram.Histogram", "Corr.ByGroup2.'Scatter Plots'n.ScatterPlot", "Freq.ByGroup1.Table2.MosaicPlot", "Template:   base.univariate.Graphics.Histogram", "Label:      y by x", "Template:   Base.Freq.Graphics.MosaicPlot" }) |part|
        try std.testing.expect(std.mem.indexOf(u8, log, part) != null);
    try std.testing.expectEqual(@as(usize, 3), std.mem.count(u8, log, "Output Added:"));
    try std.testing.expect(std.mem.indexOf(u8, out.items, "Quantile") != null);
    for ([_][]const u8{ "opensas-0001-histogram.svg", "opensas-0002-scatter.svg", "opensas-0003-mosaicplot.svg" }) |file|
        try dir.dir.access(io_, file, .{});
    try std.testing.expectError(error.FileNotFound, dir.dir.access(io_, "opensas-0004-histogram.svg", .{}));
}

test "comparative histograms paginate class cells, align levels and retain total proportions across pages" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io_ = std.testing.io;
    var dir = std.testing.tmpDir(.{});
    defer dir.cleanup();
    const path = try dir.dir.realPathFileAlloc(io_, ".", a);
    var d = sas.diag.Diagnostics.init(a);
    var out: std.ArrayList(u8) = .empty;
    const src = "data t;input machine $ year x @@;datalines;\nA 2002 1 A 2003 2 A 2003 4 B 2002 5 B 2002 9 B 2003 10 C 2002 3 C 2002 5\n;run;" ++
        "ods graphics on;proc univariate data=t noprint;class machine year /keylevel=('A' '2003');var x;histogram /nrows=2 ncols=2 vaxis=0 35 70 100 cprop intertile=1;run;";
    try interpretNative(a, &out, &d, src, io_, path);
    try std.testing.expect(!d.hasErrors());
    const grid = try dir.dir.readFileAlloc(io_, "opensas-0001-histogram.svg", a, .limited(1 << 20));
    try std.testing.expectEqual(@as(usize, 4), std.mem.count(u8, grid, "class=\"panel\""));
    try std.testing.expectEqual(@as(usize, 4), std.mem.count(u8, grid, ">35</text>"));
    try std.testing.expect(std.mem.indexOf(u8, grid, "data-row=\"1\" data-column=\"1\" transform=\"translate(0 0)\"><text class=\"facet\" x=\"88\" y=\"61\">machine = A   year = 2003") != null);
    try std.testing.expect(std.mem.indexOf(u8, grid, "data-row=\"2\" data-column=\"1\" transform=\"translate(0 0)\"><text class=\"facet\" x=\"88\" y=\"281\">machine = B   year = 2003") != null);
    const last_page = try dir.dir.readFileAlloc(io_, "opensas-0002-histogram.svg", a, .limited(1 << 20));
    try std.testing.expectEqual(@as(usize, 1), std.mem.count(u8, last_page, "class=\"panel\""));
    try std.testing.expect(std.mem.indexOf(u8, last_page, "data-row=\"1\" data-column=\"2\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, last_page, "data-proportion=\"0.25\"") != null);
}

test "histogram statistical insets reuse EDF bounds, formatted skewness and labeled reference lines" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io_ = std.testing.io;
    var dir = std.testing.tmpDir(.{});
    defer dir.cleanup();
    const path = try dir.dir.realPathFileAlloc(io_, ".", a);
    var d = sas.diag.Diagnostics.init(a);
    var out: std.ArrayList(u8) = .empty;
    const src = "data t;input x @@;datalines;\n1 2 3 4 5 6 7 8\n;run;ods graphics on;" ++
        "proc univariate data=t noprint;var x;histogram / normal(w=3) href=0 hreflabel='Lower bound' vref=25 vreflabel='Quarter';inset n skewness(5.3) normal(ksdpval) /pos=ne format=6.3 cfill=blank;run;";
    try interpretNative(a, &out, &d, src, io_, path);
    try std.testing.expect(!d.hasErrors());
    const hist = try dir.dir.readFileAlloc(io_, "opensas-0001-histogram.svg", a, .limited(1 << 20));
    for ([_][]const u8{ "class=\"href\" data-value=\"0\"", ">Lower bound</text>", "class=\"vref\" data-value=\"25\"", ">Quarter</text>", ">Skewness</text>", ">0.000</text>", ">Pr &gt; D</text>", ">&gt;0.150</text>" }) |part|
        try std.testing.expect(std.mem.indexOf(u8, hist, part) != null);
    try std.testing.expect(std.mem.indexOf(u8, out.items, "Pr > D >0.150") != null);
}

test "unmatched ODS OUTPUT warns and lets CORR and later steps run" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var d = sas.diag.Diagnostics.init(a);
    var listing: std.ArrayList(u8) = .empty;
    try interpret(a, &listing, &d, "data d;input x y;datalines;\n1 2\n2 1\n3 4\n;\nrun;\n" ++
        "ods output DoesNotExist=bad;proc corr data=d;var x y;run;ods output close;\n" ++
        "data _null_; file print; e=exist('work.bad');put 'CAPTURE_EXISTS=' e;run;\n", null);
    try std.testing.expect(!d.hasErrors());
    try std.testing.expect(std.mem.indexOf(u8, try d.render(), "Output 'DoesNotExist' was not created") != null);
    try std.testing.expect(std.mem.indexOf(u8, listing.items, "Pearson Correlation Coefficients") != null);
    try std.testing.expect(std.mem.indexOf(u8, listing.items, "CAPTURE_EXISTS=0") != null);
}

test "STAT-COMMON-002 VALIDMEMNAME compatible and alias preserve ordinary member access" {
    try expectPutLog("options validmemname=compatible; data work.Mixed; x=42; run; options validmemname=compat; data _null_; set WORK.mixed; put x; run;", "42\n");
}

test "STAT-COMMON-002 en_US locale retains US numeric formatting" {
    try expectPutLog("options locale='en_US'; data _null_; x=1234.5; put x comma10.2; run;", "  1,234.50\n");
}

test "STAT-COMMON-002 prelude option status distinguishes supported values, gaps and malformed input" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var out: std.ArrayList(u8) = .empty;
    var log: []const u8 = "";
    defer resetRcSignals();
    try std.testing.expectEqual(@as(u8, 0), try rcOf(a, &out, "options validmemname=compatible locale=en_US;", &log));
    try std.testing.expectEqualStrings("", log);
    try std.testing.expectEqual(@as(u8, 0), try rcOf(a, &out, "options validmemname=compat locale='en_US';", &log));
    try std.testing.expectEqual(@as(u8, 2), try rcOf(a, &out, "options validmemname=extend;", &log));
    try std.testing.expectEqual(@as(u8, 2), try rcOf(a, &out, "options locale=fr_FR;", &log));
    try std.testing.expectEqual(@as(u8, 1), try rcOf(a, &out, "options validmemname=wrong;", &log));
    try std.testing.expectEqual(@as(u8, 1), try rcOf(a, &out, "options locale=;", &log));
}

test "REG CLI executes ordinary models and ADD DELETE REFIT PRINT RUN continuation" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var d = sas.diag.Diagnostics.init(a);
    var out: std.ArrayList(u8) = .empty;
    try interpret(a,&out,&d,
        "data sample; input x y z; datalines;\n1 2 1\n2 5 0\n3 5 1\n4 8 0\n5 9 1\n;run;" ++
        "proc reg data=sample; var z; model y=x; run; refit; run; add z; print; run; delete z; refit; print; run; quit;" ++
        "data _null_; put 'after-reg'; run;",null);
    try std.testing.expect(!d.hasErrors());
    try std.testing.expectEqual(@as(usize,3),std.mem.count(u8,out.items,"Analysis of Variance"));
    try std.testing.expect(std.mem.indexOf(u8,out.items,"Model: MODEL1.1")!=null);
    try std.testing.expect(std.mem.indexOf(u8,out.items,"Model: MODEL1.2")!=null);
    try std.testing.expect(std.mem.indexOf(u8,(try d.render()),"after-reg")!=null);
}

test "REG CLI RUN QUIT and new DATA step do not leak interactive state" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a=arena.allocator();
    var d=sas.diag.Diagnostics.init(a);
    var out:std.ArrayList(u8)=.empty;
    try interpret(a,&out,&d,"data sample;input x y;datalines;\n1 2\n2 3\n3 5\n;run;proc reg noprint;model y=x;run;quit;data _null_; put 'done';run;",null);
    try std.testing.expect(!d.hasErrors());
    try std.testing.expect(std.mem.indexOf(u8,out.items,"The REG Procedure")==null);
    try std.testing.expect(std.mem.indexOf(u8,(try d.render()),"done")!=null);
}


test "REG graphics warning contributes rc 1 without a step error" {
    var arena=std.heap.ArenaAllocator.init(std.testing.allocator); defer arena.deinit();
    resetRcSignals(); defer resetRcSignals();
    var d=sas.diag.Diagnostics.init(arena.allocator());
    try d.warnStatus(0,"You must enable ODS graphics before requesting plots with the PLOTS option in the PROC REG statement.",.{});
    try std.testing.expect(!d.hasErrors());
    try std.testing.expect(!d.hasStepErrors());
    try std.testing.expectEqual(@as(u8,1),processExitCode(&d));
}

test "REG built-in CLASS is shared by direct procedure and DATA SET input" {
    var arena=std.heap.ArenaAllocator.init(std.testing.allocator); defer arena.deinit(); const a=arena.allocator();
    var d=sas.diag.Diagnostics.init(a); var out:std.ArrayList(u8)=.empty;
    try interpret(a,&out,&d,"proc reg data=sashelp.class;model Weight=Height;run;quit;data copy;set sashelp.class;run;proc reg data=copy;model Weight=Height;run;quit;",null);
    try std.testing.expect(!d.hasErrors());
    try std.testing.expectEqual(@as(usize,2),std.mem.count(u8,out.items,"Number of Observations Used 19"));
    try std.testing.expectEqual(@as(usize,2),std.mem.count(u8,out.items,"7193.24912" )/2);
}

test "STAT-COMMON-004 PRINT panels preserve every column row and observation number" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const saved = sas.io.global_linesize;
    defer sas.io.global_linesize = saved;
    var out: std.ArrayList(u8) = .empty;
    var d = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &d,
        "options linesize=64; data sample; input a b c d; datalines;\n11 22 33 44\n55 66 77 88\n;\nrun; proc print data=sample; format _numeric_ 20.; run;", null);
    try std.testing.expect(!d.hasErrors());
    var actual = std.mem.tokenizeAny(u8, out.items, " \t\r\n");
    var expected = std.mem.tokenizeAny(u8, "Obs a b 1 11 22 2 55 66 Obs c d 1 33 44 2 77 88", " ");
    while (expected.next()) |token| try std.testing.expectEqualStrings(token, actual.next() orelse return error.TestUnexpectedResult);
    try std.testing.expect(actual.next() == null);
    const panels = try printPanelEnds(a, &.{ 7, 6, 9, 8, 32, 32, 32, 32, 32 }, 160, 0);
    try std.testing.expectEqualSlices(usize, &.{ 6, 9 }, panels);
    try std.testing.expectEqualSlices(usize, &.{4}, try printPanelEnds(a, &.{ 20, 20, 20, 20 }, 120, 0));
    try std.testing.expectEqualSlices(usize, &.{ 1, 2 }, try printPanelEnds(a, &.{ 80, 20 }, 40, 0));
}


test "STAT-TTEST-004 PRINT capital headers preserve cells LABEL and explicit SPLIT" {
    const old_linesize = sas.io.global_linesize;
    defer sas.io.global_linesize = old_linesize;
    sas.io.global_linesize = 160;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var ds = sas.dataset.Dataset.init(a, "dates");
    _ = try ds.addColumn("DepartDate", .num);
    _ = try ds.addColumn("ReturnDate", .num);
    ds.setFormat("DepartDate", "mmddyy8.");
    ds.setFormat("ReturnDate", "mmddyy8.");
    try ds.appendRow(&.{ .{ .num = 0 }, .{ .num = 1 } });
    var d = sas.diag.Diagnostics.init(a);
    var out: std.ArrayList(u8) = .empty;
    try printTable(a, &out, &ds, null, .{ .noobs = true }, &d, null);
    var words = std.mem.tokenizeAny(u8, out.items, " \n\r\t");
    for ([_][]const u8{ "Depart", "Return", "Date", "Date", "01/01/60", "01/02/60" }) |word| try std.testing.expectEqualStrings(word, words.next().?);
    try std.testing.expect(words.next() == null);
    ds.setLabel("DepartDate", "DepartureDateLabel");
    out.clearRetainingCapacity();
    try printTable(a, &out, &ds, null, .{ .noobs = true, .label = true }, &d, null);
    try std.testing.expect(std.mem.indexOf(u8, out.items, "DepartureDateLabel") != null);
    try std.testing.expect(std.mem.indexOf(u8, out.items, "ReturnDate") != null);
    ds.setLabel("DepartDate", "Trip*Date");
    out.clearRetainingCapacity();
    try printTable(a, &out, &ds, null, .{ .noobs = true, .label = true, .split = '*' }, &d, null);
    words = std.mem.tokenizeAny(u8, out.items, " \n\r\t");
    for ([_][]const u8{ "Trip", "Date", "ReturnDate", "01/01/60", "01/02/60" }) |word| try std.testing.expectEqualStrings(word, words.next().?);
    try std.testing.expect(words.next() == null);
    try std.testing.expectEqual(@as(usize, 12), headerWidth(.{ .name = "LONGHEADINGX", .type = .num, .format = "8.2" }, .{}));
    try std.testing.expectEqualStrings("", try d.render());
}


test "GLM005 retained RUN ignores late declarations and QUIT closes without replay" {
    try expectPutLog("ods graphics off; data sample; input x y; datalines;\n0 1\n1 2\n2 2\n;\nrun; proc glm data=sample noprint; model y=x; run; absorb absent; weight absent; freq absent; id absent; by absent; run; quit; data _null_; put 'AFTER'; run;", "AFTER\n");
    var arena=std.heap.ArenaAllocator.init(std.testing.allocator); defer arena.deinit();
    const a=arena.allocator(); var out:std.ArrayList(u8)=.empty; var log:[]const u8="";
    defer resetRcSignals();
    const status=try rcOf(a,&out,"ods graphics off; data sample; x=1; y=2; run; proc glm data=sample noprint; model y=; run; model y=x; run;",&log);
    try std.testing.expectEqual(@as(u8,1),status);
    try std.testing.expect(std.mem.indexOf(u8,log,"cannot be redeclared")!=null);
}

test "LOGISTIC018 FILENAME TEMP lifecycle bare INCLUDE and user path preservation" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const iov = std.Io.Threaded.global_single_threaded.io();
    var d = sas.diag.Diagnostics.init(a);
    var out: std.ArrayList(u8) = .empty;
    try interpret(a, &out, &d, "filename scratch temp;\n" ++
        "data _null_; file scratch; put 'data _null_; put 314159; run;'; run;\n" ++
        "%include scratch;\n", iov);
    try std.testing.expect(!d.hasErrors());
    try std.testing.expectEqualStrings("314159\n", (try d.render()));
    const path = findFileref("scratch").?;
    try std.testing.expectError(error.FileNotFound, Io.Dir.cwd().openFile(iov, path, .{}));
    try std.testing.expectEqual(@as(usize, 0), temporary_filenames.items.len);
    var d2 = sas.diag.Diagnostics.init(a);
    var out2: std.ArrayList(u8) = .empty;
    try interpret(a, &out2, &d2,
        "filename scratch temp;\n" ++
        "data _null_; file scratch; put 'data _null_; put 271828; run;'; run;\n" ++
        "%include scratch;\n" ++
        "filename scratch clear;\n", iov);
    try std.testing.expect(!d2.hasErrors());
    try std.testing.expectEqualStrings("271828\n", (try d2.render()));
    try std.testing.expect(findFileref("scratch") == null);
    fileref_count = 0;
    defer {
        cleanupTemporaryFilenames();
        fileref_count = 0;
    }
    try registerTemporaryFilename(a, &d, 0, "owned");
    const old = findFileref("owned").?;
    try registerTemporaryFilename(a, &d, 0, "owned");
    try std.testing.expectError(error.FileNotFound, Io.Dir.cwd().openFile(iov, old, .{}));
    const fresh = findFileref("owned").?;
    const user_path = ".zig-cache/logistic018-user-file.sas";
    defer Io.Dir.cwd().deleteFile(iov, user_path) catch {};
    try std.testing.expect(sas.io.writeFileRaw(user_path, "user contents"));
    try registerFileref(&d, 0, "user", user_path);
    try registerTemporaryFilename(a, &d, 0, "rebound");
    const rebound = findFileref("rebound").?;
    try registerFileref(&d, 0, "rebound", user_path);
    try std.testing.expectError(error.FileNotFound, Io.Dir.cwd().openFile(iov, rebound, .{}));
    try registerTemporaryFilename(a, &d, 0, "readtime");
    const readtime = findFileref("readtime").?;
    registerFilerefReadTime("readtime", user_path);
    try std.testing.expectError(error.FileNotFound, Io.Dir.cwd().openFile(iov, readtime, .{}));
    clearFileref("_all_");
    try std.testing.expectEqual(@as(usize, 0), fileref_count);
    try std.testing.expectError(error.FileNotFound, Io.Dir.cwd().openFile(iov, fresh, .{}));
    try std.testing.expectEqualStrings("user contents", try Io.Dir.cwd().readFileAlloc(iov, user_path, a, .limited(128)));
}

// STAT-FREQ-020 (S154 ch.47 "In-Database Computation", PDF pp. 3162-3163):
// opensas has no SAS/ACCESS engine, so a DBMS libref — the only way a table
// reaches FREQ in-database computation — must be rejected at the LIBNAME
// statement, in the path-less `libname x engine options;` form as well as the
// path form. The path-less form used to be skipped silently.
test "STAT-FREQ-020 path-less DBMS LIBNAME is diagnosed, never silently inert" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var out: std.ArrayList(u8) = .empty;
    var log: []const u8 = "";
    // the ten DBMS the chapter names, by their SAS/ACCESS engine names
    for ([_][]const u8{ "aster", "db2", "greenplm", "hadoop", "hawq", "impala", "netezza", "oracle", "saphana", "teradata" }) |e| {
        const src = try std.fmt.allocPrint(a, "libname td {s} server=h user=u password=p;\n", .{e});
        try std.testing.expectEqual(@as(u8, 1), try rcOf(a, &out, src, &log));
        const msg = try std.fmt.allocPrint(a, "The {s} engine cannot be found.", .{e});
        try std.testing.expect(std.mem.indexOf(u8, log, msg) != null);
    }
    // a documented base engine without a path keeps the gap class
    try std.testing.expectEqual(@as(u8, 2), try rcOf(a, &out, "libname t spde datapath=x;\n", &log));
    try std.testing.expect(std.mem.indexOf(u8, log, "LIBNAME engine spde is not supported (BASE/V9/XPORT only)") != null);
    // controls: the path-less management forms stay clean
    try std.testing.expectEqual(@as(u8, 0), try rcOf(a, &out, "libname t clear;\ndata _null_; run;\n", &log));
    try std.testing.expectEqual(@as(u8, 0), try rcOf(a, &out, "libname t list;\ndata _null_; run;\n", &log));
    try std.testing.expectEqual(@as(u8, 0), try rcOf(a, &out, "libname t;\ndata _null_; run;\n", &log));
}

// GH#65 ISS-nocardimage: NOCARDIMAGE (the SAS 9.4 default) is accepted and the
// run continues; CARDIMAGE and ERRORABEND are real options opensas does not
// implement — rc 2 "not implemented", never rc 1 "not recognized".
test "GH#65 NOCARDIMAGE is inert; CARDIMAGE and ERRORABEND are loud gaps" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var out: std.ArrayList(u8) = .empty;
    var log: []const u8 = "";
    try std.testing.expectEqual(@as(u8, 0), try rcOf(a, &out, "options nocardimage;\ndata _null_; put 'RAN'; run;\n", &log));
    try std.testing.expect(std.mem.indexOf(u8, log, "RAN") != null);
    try std.testing.expectEqual(@as(u8, 0), try rcOf(a, &out, "options NoCardImage noerrorabend nodate;\ndata _null_; put 'RAN'; run;\n", &log));
    try std.testing.expect(std.mem.indexOf(u8, log, "RAN") != null);
    for ([_][]const u8{ "cardimage", "errorabend" }) |opt| {
        const src = try std.fmt.allocPrint(a, "options {s};\ndata _null_; put 'RAN'; run;\n", .{opt});
        try std.testing.expectEqual(@as(u8, 2), try rcOf(a, &out, src, &log));
        const want = try std.fmt.allocPrint(a, "system option {s} is not implemented", .{opt});
        try std.testing.expect(std.mem.indexOf(u8, log, want) != null);
        try std.testing.expect(std.mem.indexOf(u8, log, "not recognized") == null);
    }
}

// STAT-FREQ-020: SQLGENERATION= (OPTIONS and LIBNAME). Accepted forms and the
// two rejection messages are those of a SAS 9.4M9 run; the option
// is inert because no DBMS table can exist in opensas (test above).
test "STAT-FREQ-020 SQLGENERATION option forms, user errors and unverified gaps" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var out: std.ArrayList(u8) = .empty;
    var log: []const u8 = "";
    const ok = [_][]const u8{
        "options sqlgeneration=none;\n",
        "options sqlgeneration=DBMS;\n",
        "options sqlgeneration='';\n",
        "options sqlgeneration=(none dbms='TERADATA');\n",
        "options sqlgeneration=(dbms excludedb='ORACLE' excludeproc=\"teradata='freq'\");\n",
        "options sqlgeneration=none nodate;\n", // the rest of the statement still applies
        "libname bx base \".\" sqlgeneration=dbms;\n",
    };
    for (ok) |s| {
        const src = try std.fmt.allocPrint(a, "{s}data _null_; run;\n", .{s});
        try std.testing.expectEqual(@as(u8, 0), try rcOf(a, &out, src, &log));
    }
    // equivalence: FREQ output is byte-identical with and without the option
    const prog = "data a; input x $ @@; datalines;\np q p r\n;\nproc freq data=a; tables x; run;\n";
    try std.testing.expectEqual(@as(u8, 0), try rcOf(a, &out, prog, &log));
    const plain = try a.dupe(u8, out.items);
    try std.testing.expectEqual(@as(u8, 0), try rcOf(a, &out, "options sqlgeneration=dbms;\n" ++ prog, &log));
    try std.testing.expectEqualStrings(plain, out.items);
    try std.testing.expect(std.mem.indexOf(u8, plain, "Frequency") != null);
    // user errors, SAS wording (ERROR 14-12 / 26-12)
    try std.testing.expectEqual(@as(u8, 1), try rcOf(a, &out, "options sqlgeneration=bogus;\n", &log));
    try std.testing.expect(std.mem.indexOf(u8, log, "Invalid option value BOGUS for SAS option SQLGENERATION.") != null);
    try std.testing.expectEqual(@as(u8, 1), try rcOf(a, &out, "options sqlgeneration;\n", &log));
    try std.testing.expect(std.mem.indexOf(u8, log, "Expect an equal sign and value to follow SAS option SQLGENERATION.") != null);
    try std.testing.expectEqual(@as(u8, 1), try rcOf(a, &out, "options sqlgeneration='bogus';\n", &log));
    try std.testing.expect(std.mem.indexOf(u8, log, "Invalid option value BOGUS for SAS option SQLGENERATION.") != null);
    try std.testing.expectEqual(@as(u8, 1), try rcOf(a, &out, "options sqlgeneration=(bogus);\n", &log));
    try std.testing.expect(std.mem.indexOf(u8, log, "Invalid option value (BOGUS) for SAS option SQLGENERATION.") != null);
    try std.testing.expectEqual(@as(u8, 1), try rcOf(a, &out, "options sqlgeneration=(dbms foo='x');\n", &log));
    try std.testing.expect(std.mem.indexOf(u8, log, "Invalid option value (DBMS FOO='X') for SAS option SQLGENERATION.") != null);
    // LIBNAME: ERROR 23-7 + Error in the LIBNAME statement (SAS wording, rc 1)
    try std.testing.expectEqual(@as(u8, 1), try rcOf(a, &out, "libname bx base \".\" sqlgeneration=bogus;\n", &log));
    try std.testing.expect(std.mem.indexOf(u8, log, "Invalid value for the SQLGENERATION option.") != null);
    try std.testing.expect(std.mem.indexOf(u8, log, "Error in the LIBNAME statement.") != null);
    // value classes never observed on SAS: loud gap, never silently inert
    try std.testing.expectEqual(@as(u8, 2), try rcOf(a, &out, "options sqlgeneration=5;\n", &log));
    try std.testing.expect(std.mem.indexOf(u8, log, "SQLGENERATION= value form is not supported") != null);
    try std.testing.expectEqual(@as(u8, 2), try rcOf(a, &out, "libname bx base \".\" sqlgeneration=5;\n", &log));
    try std.testing.expect(std.mem.indexOf(u8, log, "LIBNAME option SQLGENERATION= value form is not supported") != null);
}

// STAT-FREQ-020 (S154 ch.47 "Computational Resources", PDF pp. 3238-3239):
// SAS degrades on memory exhaustion by dropping the variable with the most
// levels and building the remaining tables. opensas does NOT implement that;
// the guarantee asserted here is the fail-loud one: at EVERY allocation
// failure point of a FREQ run, the run either fails (OutOfMemory propagated or
// an ERROR recorded) or produces the complete, correct listing. Partial
// tables with a clean status would be silent wrong output.
test "STAT-FREQ-020 FREQ under allocation failure never yields a clean partial listing" {
    const src =
        "data a; input x y z @@; datalines;\n" ++
        "1 1 1 1 2 1 2 2 2 3 1 2 2 1 1\n" ++
        ";\n" ++
        "proc freq data=a; tables x*y*z / list sparse; tables x*y / chisq norow nocol; run;\n";
    var ref_arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer ref_arena.deinit();
    var count = std.testing.FailingAllocator.init(ref_arena.allocator(), .{});
    var ref_out: std.ArrayList(u8) = .empty;
    var ref_log: []const u8 = "";
    try std.testing.expectEqual(@as(u8, 0), try rcOf(count.allocator(), &ref_out, src, &ref_log));
    const total = count.allocations;
    try std.testing.expect(total > 0);
    // the listing really holds the multiway table: 3*2*2 = 12 SPARSE rows
    try std.testing.expect(std.mem.indexOf(u8, ref_out.items, "Frequency") != null);
    var idx: usize = 0;
    var loud: usize = 0;
    while (idx < total) : (idx += 1) {
        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena.deinit();
        var fa = std.testing.FailingAllocator.init(arena.allocator(), .{ .fail_index = idx });
        var out: std.ArrayList(u8) = .empty;
        var log: []const u8 = "";
        const rc = rcOf(fa.allocator(), &out, src, &log) catch |e| {
            try std.testing.expectEqual(error.OutOfMemory, e);
            loud += 1;
            continue;
        };
        if (rc != 0) {
            loud += 1;
            continue;
        }
        // clean status ⇒ the run never hit the failure, or recovered fully
        try std.testing.expectEqualStrings(ref_out.items, out.items);
    }
    try std.testing.expect(loud > 0);
}

test "BUG-putfilemore: LINESIZE outside 64-256 and PAGESIZE outside 15-32767 are errors" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    defer {
        sas.io.global_linesize = 0;
        sas.io.global_pagesize = 0;
    }
    sas.io.global_linesize = 0;
    for ([_][]const u8{ "options linesize=63;", "options linesize=257;", "options pagesize=14;", "options ps=32768;" }) |src| {
        var out: std.ArrayList(u8) = .empty;
        var d = sas.diag.Diagnostics.init(a);
        interpret(a, &out, &d, src, null) catch {};
        try std.testing.expect(d.hasErrors());
    }
    try std.testing.expectEqual(@as(usize, 0), sas.io.global_linesize);
    try expectPutLog("options linesize=64;\ndata _null_; put 'ok'; run;\n", "ok\n");
    try expectPutLog("options linesize=256;\ndata _null_; put 'ok'; run;\n", "ok\n");
}

test "BUG-putfilemore: the _ERROR_=1 dump wraps at LINESIZE between items" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    defer sas.io.global_linesize = 0;
    var out: std.ArrayList(u8) = .empty;
    var d = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &d,
        "options linesize=80;\ndata _null_;\n length longname_aaaaaaaa longname_bbbbbbbb longname_cccccccc $20;\n" ++
            " longname_aaaaaaaa='aaaaaaaaaaaaaaaaaaaa'; longname_bbbbbbbb='bbbbbbbbbbbbbbbbbbbb'; longname_cccccccc='cccccccccccccccccccc';\n _error_=1;\nrun;\n", null);
    const log = try d.render();
    try std.testing.expect(std.mem.indexOf(u8, log, "longname_bbbbbbbb=bbbbbbbbbbbbbbbbbbbb\nlongname_cccccccc=cccccccccccccccccccc _ERROR_=1 _N_=1\n") != null);
}

test "BUG-opencodeinvalid: an invalid open-code statement is reported before a later %PUT writes" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var diags = sas.diag.Diagnostics.init(a);
    var out: std.ArrayList(u8) = .empty;
    try interpret(a, &out, &diags, "cc=0;\n%put next;\n", null);
    const r = try diags.render();
    const err_at = std.mem.indexOf(u8, r, "out of proper order: cc (open code)") orelse return error.TestUnexpectedResult;
    const put_at = std.mem.indexOf(u8, r, "next") orelse return error.TestUnexpectedResult;
    try std.testing.expect(err_at < put_at);
    // A %PUT inside an open DATA step still waits for the step boundary.
    try expectPutLog("title 'T';\n%put B;\ndata _null_; x=1; %put mid; put x=; run;\n", "NOTE: B\nNOTE: mid\nx=1\n");
}

test "GH#104: speculative macro expansion cannot report missing user formats" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    defer resetRcSignals();
    var out: std.ArrayList(u8) = .empty;
    var log: []const u8 = "";
    const source =
        \\proc format; value $fruit 'A'='Apple'; value numfruit 1='Pear'; run;
        \\%put LABEL=%sysfunc(putc(A,$fruit.));
        \\%put NUMBER=%sysfunc(putn(1,numfruit.));
    ;
    try std.testing.expectEqual(@as(u8, 0), try rcOf(arena.allocator(), &out, source, &log));
    try std.testing.expect(std.mem.indexOf(u8, log, "LABEL=Apple") != null);
    try std.testing.expect(std.mem.indexOf(u8, log, "NUMBER=Pear") != null);
    try std.testing.expectEqual(@as(u8, 1), try rcOf(arena.allocator(), &out, "%put %sysfunc(putc(A,$unknownfruit.));", &log));
}

test "GH#102: comments after %do preserve branch boundaries and loop headers" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    defer resetRcSignals();
    var out: std.ArrayList(u8) = .empty;
    var log: []const u8 = "";
    const source =
        \\%macro demo;
        \\  %local i; %let i=0;
        \\  %if 1 %then %do /* note */ ; %let i=5; %end; %else %let i=7;
        \\  %put THEN=&i;
        \\  %if 0 %then %do /* skip; */ ; %let i=9; %end;
        \\  %else %do /* one; */ /* two */ ; %let i=2; %end;
        \\  %put ELSE=&i;
        \\  %if 1 %then %do /* loop */ %while(&i<5); %let i=%eval(&i+1); %end;
        \\  %put LOOP=&i;
        \\  %if 1 %then %do;
        \\    %if 1 %then %do /* avoid %end; */ ; %put INNER; %end;
        \\    /* %do; */ %put OUTER;
        \\  %end;
        \\  %if 1 %then %do;
        \\    %* Avoid %end here;
        \\    %* Ignore "quoted ;" and %do here;
        \\    %put TAKEN;
        \\  %end;
        \\  %else %put WRONG;
        \\  %put FINISHED;
        \\%mend;
        \\%demo
    ;
    // The regression printed the right first value AND leaked a stray %END.
    try std.testing.expectEqual(@as(u8, 0), try rcOf(arena.allocator(), &out, source, &log));
    for ([_][]const u8{ "THEN=5", "ELSE=2", "LOOP=5", "INNER", "OUTER", "TAKEN", "FINISHED" }) |line|
        try std.testing.expect(std.mem.indexOf(u8, log, line) != null);
    try std.testing.expect(std.mem.indexOf(u8, log, "WRONG") == null);
    try std.testing.expect(std.mem.indexOf(u8, log, "WARNING:") == null);
}

test "numeric LENGTH before or after SET can widen a short input without a warning" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    defer resetRcSignals();
    var out: std.ArrayList(u8) = .empty;
    var log: []const u8 = "";
    const source =
        \\data short; length x 4; x=1; run;
        \\data wide; length x 8; set short; x=36.6; run;
        \\data _null_; set wide; lx=vlength(x); put lx= x= hex16.; run;
        \\data wider; set short; length x 6; x=36.6; run;
        \\data _null_; set wider; lx=vlength(x); put lx= x= hex16.; run;
    ;
    try std.testing.expectEqual(@as(u8, 0), try rcOf(arena.allocator(), &out, source, &log));
    try std.testing.expect(std.mem.indexOf(u8, log, "lx=8 x=40424CCCCCCCCCCD") != null);
    try std.testing.expect(std.mem.indexOf(u8, log, "lx=6 x=40424CCCCCCC0000") != null);
    try std.testing.expect(std.mem.indexOf(u8, log, "WARNING:") == null);
}

test "SET keeps the first numeric width and warns once on narrowing, identifying BY keys" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    defer resetRcSignals();
    var out: std.ArrayList(u8) = .empty;
    var log: []const u8 = "";
    const source =
        \\data wide; length x 8; x=36.6; run;
        \\data short; length x 4; x=1; run;
        \\data ws; set wide short; run;
        \\data sw; set short wide wide; run;
        \\data _null_; set ws; if _n_=1; lx=vlength(x); put lx= x= hex16.; run;
        \\data _null_; set sw; if _n_=2; lx=vlength(x); put lx= x= hex16.; run;
        \\data keys; k=1.0001; run;
        \\data narrow; length k 3; set keys; by k; run;
    ;
    try std.testing.expectEqual(@as(u8, 0), try rcOf(arena.allocator(), &out, source, &log));
    try std.testing.expect(std.mem.indexOf(u8, log, "lx=8 x=40424CCCCCCCCCCD") != null);
    try std.testing.expect(std.mem.indexOf(u8, log, "lx=4 x=40424CCC00000000") != null);
    try std.testing.expectEqual(@as(usize, 2), std.mem.count(u8, log, "WARNING:"));
    try std.testing.expect(std.mem.indexOf(u8, log, "for the variable x by input data set(s)") != null);
    try std.testing.expect(std.mem.indexOf(u8, log, "for the BY variable k by input data sets") != null);
}

/// One interpreter run (a fresh Library, like a separate process) of `prefix ++
/// body` against the disk; returns the listing and asserts the exit code.
fn diskRun(a: std.mem.Allocator, prefix: []const u8, body: []const u8, want_rc: u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var d = sas.diag.Diagnostics.init(a);
    const src = try std.fmt.allocPrint(a, "{s}{s}", .{ prefix, body });
    try interpret(a, &out, &d, src, std.testing.io);
    try std.testing.expectEqual(want_rc, processExitCode(&d));
    return out.items;
}

test "BUG-sqldisklibwriteback: SQL INSERT/UPDATE/DELETE on a disk-loaded member survive the run" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io_ = std.testing.io;
    var dir = std.testing.tmpDir(.{});
    defer dir.cleanup();
    const path = try dir.dir.realPathFileAlloc(io_, ".", a);
    const prefix = try std.fmt.allocPrint(a, "libname o '{s}'; ", .{path});
    const print = "proc print data=o.t noobs; run;";

    _ = try diskRun(a, prefix, "data o.t; do i=1 to 3; v=i; output; end; run;", 0);
    // Run 2 mutates the LOADED member in place (same object pointer). The
    // in-run listing was always right; the files used to stay untouched, rc 0.
    const in_run = try diskRun(a, prefix, "proc sql; update o.t set v=99; delete from o.t where i=1; insert into o.t values (7,7); quit; " ++ print, 0);
    // Run 3, a fresh library: real SAS 9.4 keeps (2,99) (3,99) (7,7).
    const reread = try diskRun(a, prefix, print, 0);
    try std.testing.expectEqualStrings("i    v\n\n2   99\n3   99\n7    7\n", reread);
    try std.testing.expectEqualStrings(in_run, reread);
    // BOTH files of the member are rewritten, not only the authoritative one.
    try std.testing.expectEqualStrings("i,v\n2,99\n3,99\n7,7\n", try dir.dir.readFileAlloc(io_, "t.csv", a, max_file));

    // One statement per run, so each DML path is proven on its own.
    _ = try diskRun(a, prefix, "proc sql; insert into o.t (v, i) values (8, 8); quit;", 0);
    try std.testing.expectEqualStrings("i,v\n2,99\n3,99\n7,7\n8,8\n", try dir.dir.readFileAlloc(io_, "t.csv", a, max_file));
    _ = try diskRun(a, prefix, "data more; i=9; v=9; run; proc sql; insert into o.t select * from more; quit;", 0);
    try std.testing.expectEqualStrings("i,v\n2,99\n3,99\n7,7\n8,8\n9,9\n", try dir.dir.readFileAlloc(io_, "t.csv", a, max_file));
    _ = try diskRun(a, prefix, "proc sql; update o.t set v=v+1 where i>=8; quit;", 0);
    try std.testing.expectEqualStrings("i,v\n2,99\n3,99\n7,7\n8,9\n9,10\n", try dir.dir.readFileAlloc(io_, "t.csv", a, max_file));
    _ = try diskRun(a, prefix, "proc sql; delete from o.t where v=99; quit;", 0);
    try std.testing.expectEqualStrings("i,v\n7,7\n8,9\n9,10\n", try dir.dir.readFileAlloc(io_, "t.csv", a, max_file));
    try std.testing.expectEqualStrings("i    v\n\n7    7\n8    9\n9   10\n", try diskRun(a, prefix, print, 0));
    // DELETE with no WHERE empties the member on disk too (columns stay).
    _ = try diskRun(a, prefix, "proc sql; delete from o.t; quit;", 0);
    try std.testing.expectEqualStrings("i,v\n", try dir.dir.readFileAlloc(io_, "t.csv", a, max_file));
}

test "BUG-sqldisklibwriteback: ALTER TABLE ADD/DROP column on a disk-loaded member persists" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io_ = std.testing.io;
    var dir = std.testing.tmpDir(.{});
    defer dir.cleanup();
    const path = try dir.dir.realPathFileAlloc(io_, ".", a);
    const prefix = try std.fmt.allocPrint(a, "libname o '{s}'; ", .{path});

    _ = try diskRun(a, prefix, "data o.t; do i=1 to 2; v=i*10; output; end; run;", 0);
    _ = try diskRun(a, prefix, "proc sql; alter table o.t add w num, c char(3); quit;", 0);
    try std.testing.expectEqualStrings("i    v   w   c\n\n1   10   .\n2   20   .\n", try diskRun(a, prefix, "proc print data=o.t noobs; run;", 0));
    _ = try diskRun(a, prefix, "proc sql; alter table o.t drop v, c; quit;", 0);
    try std.testing.expectEqualStrings("i   w\n\n1   .\n2   .\n", try diskRun(a, prefix, "proc print data=o.t noobs; run;", 0));
    try std.testing.expectEqualStrings("i,w\n1,.\n2,.\n", try dir.dir.readFileAlloc(io_, "t.csv", a, max_file));
}

test "BUG-sqldisklibwriteback: a CSV-only member and an XPORT libref are written back too" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io_ = std.testing.io;
    var dir = std.testing.tmpDir(.{});
    defer dir.cleanup();
    const path = try dir.dir.realPathFileAlloc(io_, ".", a);
    const prefix = try std.fmt.allocPrint(a, "libname o '{s}'; libname x xport '{s}/tr.xpt'; ", .{ path, path });

    // A member that exists only as `t.csv` (hand-made input).
    try dir.dir.writeFile(io_, .{ .sub_path = "t.csv", .data = "i,v\n1,1\n2,2\n" });
    _ = try diskRun(a, prefix, "proc sql; update o.t set v=5 where i=2; quit;", 0);
    try std.testing.expectEqualStrings("i,v\n1,1\n2,5\n", try dir.dir.readFileAlloc(io_, "t.csv", a, max_file));
    try std.testing.expectEqualStrings("i   v\n\n1   1\n2   5\n", try diskRun(a, prefix, "proc print data=o.t noobs; run;", 0));

    // One member in a transport file.
    _ = try diskRun(a, prefix, "data x.m; do i=1 to 3; v=i; output; end; run;", 0);
    _ = try diskRun(a, prefix, "proc sql; delete from x.m where i=2; update x.m set v=v*2; quit;", 0);
    try std.testing.expectEqualStrings("i   v\n\n1   2\n3   6\n", try diskRun(a, prefix, "proc print data=x.m noobs; run;", 0));
}

test "BUG-sqldisklibwriteback: SQL that changes nothing does not rewrite a disk-loaded member" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io_ = std.testing.io;
    var dir = std.testing.tmpDir(.{});
    defer dir.cleanup();
    const path = try dir.dir.realPathFileAlloc(io_, ".", a);
    const prefix = try std.fmt.allocPrint(a, "libname o '{s}'; ", .{path});

    _ = try diskRun(a, prefix, "data o.t; do i=1 to 3; v=i; output; end; run; data o.e; i=1; v=1; stop; run;", 0);
    // `c` exists only as a CSV: any write-back would create `c.sas7bdat`.
    try dir.dir.writeFile(io_, .{ .sub_path = "c.csv", .data = "i,v\n1,1\n" });
    // The CSV sidecar is ignored on reload while `t.sas7bdat` exists, so a
    // sentinel in it survives exactly when the member is NOT written back.
    try dir.dir.writeFile(io_, .{ .sub_path = "t.csv", .data = "sentinel\n" });
    const native = try dir.dir.readFileAlloc(io_, "t.sas7bdat", a, max_file);
    const mtime = (try dir.dir.statFile(io_, "t.sas7bdat", .{})).mtime;

    const bodies = [_][]const u8{
        "proc sql; select * from o.t; select * from o.c; quit;", // a read
        "proc sql; update o.t set v=0 where i=1000; update o.c set v=0 where i=1000; quit;", // matches no row
        "proc sql; delete from o.t where i=1000; delete from o.c where i=1000; quit;", // removes no row
        "proc sql; insert into o.t select * from o.e; insert into o.c select * from o.e; quit;", // adds no row
        "proc sql noexec; delete from o.t; delete from o.c; quit;", // syntax check only
        "proc sql; create table w as select t.i, c.v from o.t as t, o.c as c; quit; proc print data=o.t; run;", // read into another table
    };
    for (bodies) |body| {
        _ = try diskRun(a, prefix, body, 0);
        try std.testing.expectEqualStrings("sentinel\n", try dir.dir.readFileAlloc(io_, "t.csv", a, max_file));
        try std.testing.expectEqualSlices(u8, native, try dir.dir.readFileAlloc(io_, "t.sas7bdat", a, max_file));
        try std.testing.expectEqual(mtime, (try dir.dir.statFile(io_, "t.sas7bdat", .{})).mtime);
        try std.testing.expectError(error.FileNotFound, dir.dir.access(io_, "c.sas7bdat", .{}));
        try std.testing.expectEqualStrings("i,v\n1,1\n", try dir.dir.readFileAlloc(io_, "c.csv", a, max_file));
    }
    // An UPDATE whose only matching row is refused changes nothing either
    // (the SET names a column the table does not have: ERROR, rc 1).
    _ = try diskRun(a, prefix, "proc sql; update o.t set nope=1; quit;", 1);
    try std.testing.expectEqualStrings("sentinel\n", try dir.dir.readFileAlloc(io_, "t.csv", a, max_file));
    // ACCESS=READONLY never writes, whatever the step did in memory.
    const ro = try std.fmt.allocPrint(a, "libname o '{s}' access=readonly; ", .{path});
    _ = try diskRun(a, ro, "proc sql; select * from o.t; quit;", 0);
    try std.testing.expectEqualStrings("sentinel\n", try dir.dir.readFileAlloc(io_, "t.csv", a, max_file));
    // Control: one real change in the same shape DOES rewrite both files.
    _ = try diskRun(a, prefix, "proc sql; update o.t set v=0 where i=1; quit;", 0);
    try std.testing.expectEqualStrings("i,v\n1,0\n2,2\n3,3\n", try dir.dir.readFileAlloc(io_, "t.csv", a, max_file));
}

test "BUG-sqldisklibwriteback: DROP TABLE removes a disk member; constraint-refused rows are not persisted" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io_ = std.testing.io;
    var dir = std.testing.tmpDir(.{});
    defer dir.cleanup();
    const path = try dir.dir.realPathFileAlloc(io_, ".", a);
    const prefix = try std.fmt.allocPrint(a, "libname o '{s}'; ", .{path});

    _ = try diskRun(a, prefix, "data o.t; i=1; run; data o.keep; i=2; run;", 0);
    // Dropped after an in-place change in the same step: the end-of-run
    // write-back must not resurrect it.
    _ = try diskRun(a, prefix, "proc sql; insert into o.t values (5); drop table o.t; quit;", 0);
    try std.testing.expectError(error.FileNotFound, dir.dir.access(io_, "t.sas7bdat", .{}));
    try std.testing.expectError(error.FileNotFound, dir.dir.access(io_, "t.csv", .{}));
    try dir.dir.access(io_, "keep.sas7bdat", .{});
    _ = try diskRun(a, prefix, "proc sql; select * from o.t; quit;", 1); // gone for the next run

    // A table constrained in THIS run: the refused row never reaches the disk,
    // the accepted ones do, also when they arrive through ALTER … ADD + UPDATE.
    _ = try diskRun(a, prefix, "proc sql; alter table o.keep add constraint pk primary key (i); insert into o.keep values (2); insert into o.keep values (3); quit;", 1);
    try std.testing.expectEqualStrings("i\n2\n3\n", try dir.dir.readFileAlloc(io_, "keep.csv", a, max_file));
}

test "BUG-sqldisklibwriteback: an in-place PROC SORT of a disk-loaded member persists" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io_ = std.testing.io;
    var dir = std.testing.tmpDir(.{});
    defer dir.cleanup();
    const path = try dir.dir.realPathFileAlloc(io_, ".", a);
    const prefix = try std.fmt.allocPrint(a, "libname o '{s}'; ", .{path});

    _ = try diskRun(a, prefix, "data o.t; do i=1 to 3; v=4-i; output; end; run;", 0);
    _ = try diskRun(a, prefix, "proc sort data=o.t; by v; run;", 0);
    try std.testing.expectEqualStrings("i,v\n3,1\n2,2\n1,3\n", try dir.dir.readFileAlloc(io_, "t.csv", a, max_file));
    try std.testing.expectEqualStrings("i   v\n\n3   1\n2   2\n1   3\n", try diskRun(a, prefix, "proc print data=o.t noobs; run;", 0));
}

test "GH#123 preload skips unreferenced damaged members" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io_ = std.Io.Threaded.global_single_threaded.io();

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io_, .{ .sub_path = "used.csv", .data = "x\n42\n" });
    try tmp.dir.writeFile(io_, .{ .sub_path = "unused.sas7bdat", .data = "not a valid sas7bdat" });
    const dir_path = try tmp.dir.realPathFileAlloc(io_, ".", a);

    const src = try std.fmt.allocPrint(a,
        "libname ld \"{s}\";\n" ++
            "data out; set ld.used; run;\n",
        .{dir_path},
    );
    var out: std.ArrayList(u8) = .empty;
    var d = sas.diag.Diagnostics.init(a);
    try interpret(a, &out, &d, src, io_);
    try std.testing.expect(!d.hasErrors());
    try std.testing.expect(!diagHas(&d, "damaged or truncated"));
}

test "GH#123 step arena frees safely while FORMAT, LABEL, and CALL EXECUTE survive" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    defer resetRcSignals();
    var out: std.ArrayList(u8) = .empty;
    var log: []const u8 = "";
    const src =
        \\data a;
        \\  x = 12.5;
        \\  format x 8.2;
        \\  label x = 'Measured Value';
        \\  call execute('data b; set a; y = x * 2; run;');
        \\run;
        \\proc print data=b noobs label; run;
    ;
    try std.testing.expectEqual(@as(u8, 0), try rcOf(arena.allocator(), &out, src, &log));
    try std.testing.expect(std.mem.indexOf(u8, out.items, "Measured Value") != null);
    try std.testing.expect(std.mem.indexOf(u8, out.items, "12.50") != null);
    try std.testing.expect(std.mem.indexOf(u8, out.items, "25") != null);
}

test "GH#123 data _null_ mod() loop does not leak per-call argv in session arena" {
    var count_state = struct {
        parent: std.mem.Allocator,
        bytes: usize = 0,
        fn allocFn(ctx: *anyopaque, len: usize, alignment: std.mem.Alignment, ret_addr: usize) ?[*]u8 {
            const self: *@This() = @ptrCast(@alignCast(ctx));
            const p = self.parent.rawAlloc(len, alignment, ret_addr) orelse return null;
            self.bytes += len;
            return p;
        }
        fn resizeFn(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, new_len: usize, ret_addr: usize) bool {
            const self: *@This() = @ptrCast(@alignCast(ctx));
            if (!self.parent.rawResize(memory, alignment, new_len, ret_addr)) return false;
            self.bytes = self.bytes + new_len - memory.len;
            return true;
        }
        fn remapFn(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, new_len: usize, ret_addr: usize) ?[*]u8 {
            const self: *@This() = @ptrCast(@alignCast(ctx));
            const p = self.parent.rawRemap(memory, alignment, new_len, ret_addr) orelse return null;
            self.bytes = self.bytes + new_len - memory.len;
            return p;
        }
        fn freeFn(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, ret_addr: usize) void {
            const self: *@This() = @ptrCast(@alignCast(ctx));
            self.parent.rawFree(memory, alignment, ret_addr);
        }
    }{ .parent = std.testing.allocator };
    const counting = std.mem.Allocator{
        .ptr = &count_state,
        .vtable = &.{
            .alloc = @TypeOf(count_state).allocFn,
            .resize = @TypeOf(count_state).resizeFn,
            .remap = @TypeOf(count_state).remapFn,
            .free = @TypeOf(count_state).freeFn,
        },
    };
    var arena = std.heap.ArenaAllocator.init(counting);
    defer arena.deinit();
    var out: std.ArrayList(u8) = .empty;
    var d = sas.diag.Diagnostics.init(arena.allocator());
    try interpret(arena.allocator(), &out, &d, "data _null_; do i = 1 to 100000; x = mod(i, 7); end; run;", null);
    try std.testing.expect(!d.hasErrors());
    // Previously ~14 MB for 100k mod() calls; now bounded well under 256 KB.
    try std.testing.expect(count_state.bytes < 256 * 1024);
}

test "GH#123 overwrite and PROC DELETE free old dataset memory" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    defer resetRcSignals();
    var out: std.ArrayList(u8) = .empty;
    var log: []const u8 = "";
    const src =
        \\data a; do i = 1 to 20000; x = i; y = mod(i, 7); output; end; run;
        \\data a; set a; z = x + y; run;
        \\data a; set a; z = z + 1; run;
        \\proc delete data=a; run;
    ;
    try std.testing.expectEqual(@as(u8, 0), try rcOf(arena.allocator(), &out, src, &log));
}

test "GH#123 PROC SORT OUT= stays intact after source is deleted" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    defer resetRcSignals();
    var out: std.ArrayList(u8) = .empty;
    var log: []const u8 = "";
    const src =
        \\data a;
        \\  input k $ v;
        \\  datalines;
        \\c 3
        \\a 1
        \\b 2
        \\;
        \\run;
        \\proc sort data=a out=b; by k; run;
        \\proc delete data=a; run;
        \\proc print data=b noobs; run;
    ;
    try std.testing.expectEqual(@as(u8, 0), try rcOf(arena.allocator(), &out, src, &log));
    try std.testing.expect(std.mem.indexOf(u8, out.items, "a") != null);
    try std.testing.expect(std.mem.indexOf(u8, out.items, "b") != null);
    try std.testing.expect(std.mem.indexOf(u8, out.items, "c") != null);
}

test "GH#123 PROC SQL mutations, TITLE, constraints, and PROC MEANS survive step cleanup" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    defer resetRcSignals();
    var out: std.ArrayList(u8) = .empty;
    var log: []const u8 = "";
    const src =
        \\proc sql;
        \\  title 'SQL Summary Title';
        \\  create table t (id num not null, grp char(8), val num);
        \\  insert into t values (1, 'A', 10) values (2, 'A', 20) values (3, 'B', 30);
        \\  update t set grp = 'C', val = 50 where id = 3;
        \\  create table agg as select grp, sum(val) as total from t group by grp order by grp;
        \\  drop table t;
        \\quit;
        \\proc means data=agg noprint nway; class grp; var total; output out=m sum=s; run;
        \\proc print data=m noobs; run;
    ;
    try std.testing.expectEqual(@as(u8, 0), try rcOf(arena.allocator(), &out, src, &log));
    try std.testing.expect(std.mem.indexOf(u8, out.items, "SQL Summary Title") != null);
    try std.testing.expect(std.mem.indexOf(u8, out.items, "30") != null);
    try std.testing.expect(std.mem.indexOf(u8, out.items, "50") != null);
}

test "GH#123 PROC APPEND persists a disk-loaded BASE across runs" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    defer resetRcSignals();
    const a = arena.allocator();
    var dir = std.testing.tmpDir(.{});
    defer dir.cleanup();
    const path = try dir.dir.realPathFileAlloc(std.testing.io, ".", a);
    const prefix = try std.fmt.allocPrint(a, "libname o '{s}'; ", .{path});
    var out: std.ArrayList(u8) = .empty;
    var log: []const u8 = "";

    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ prefix,
        "data o.alpha; do i=1 to 5; v=i; output; end; run;" }), &log, std.testing.io));
    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ prefix,
        "data more; do i=6 to 8; v=i; output; end; run;" ++
            "proc append base=o.alpha data=more; run;" }), &log, std.testing.io));
    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ prefix,
        "data _null_; set o.alpha end=e; if e then put 'NOBS=' _n_; run;" }), &log, std.testing.io));
    try std.testing.expect(std.mem.indexOf(u8, log, "NOBS=8") != null);
}

test "GH#123 PROC DATASETS LIB= append modify change persist across runs" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    defer resetRcSignals();
    const a = arena.allocator();
    var dir = std.testing.tmpDir(.{});
    defer dir.cleanup();
    const path = try dir.dir.realPathFileAlloc(std.testing.io, ".", a);
    const prefix = try std.fmt.allocPrint(a, "libname o '{s}'; ", .{path});
    var out: std.ArrayList(u8) = .empty;
    var log: []const u8 = "";

    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ prefix,
        "data o.alpha; label v='orig'; format v 8.2;" ++
            "do i=1 to 3; v=i*1.5; output; end; run;" }), &log, std.testing.io));
    // No literal o.alpha token appears here: the members are reached only via
    // LIB= and the member statements, which must load them before the step.
    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ prefix,
        "data more; do i=4 to 5; v=i*1.5; output; end; run;" ++
            "proc datasets lib=o nolist; contents data=alpha; quit;" ++
            "proc datasets lib=o nolist; append base=alpha data=work.more; quit;" ++
            "proc datasets lib=o nolist; modify alpha; label v='changed'; format v 10.3; quit;" ++
            "proc datasets lib=o nolist; change alpha=beta; quit;" }), &log, std.testing.io));
    try std.testing.expect(std.mem.indexOf(u8, out.items, "Observations") != null);
    // Fresh run: all three mutations must have been written to the renamed member.
    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ prefix,
        "proc contents data=o.beta; run;" ++
            "data _null_; set o.beta end=e; if e then put 'NOBS=' _n_; run;" }), &log, std.testing.io));
    try std.testing.expect(std.mem.indexOf(u8, log, "NOBS=5") != null);
    try std.testing.expect(std.mem.indexOf(u8, out.items, "changed") != null);
}

test "GH#123 PROC DATASETS LIB= DELETE removes a member without parsing it" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    defer resetRcSignals();
    const a = arena.allocator();
    var dir = std.testing.tmpDir(.{});
    defer dir.cleanup();
    try dir.dir.writeFile(std.testing.io, .{ .sub_path = "bad.sas7bdat", .data = "not a SAS data set" });
    const path = try dir.dir.realPathFileAlloc(std.testing.io, ".", a);
    const prefix = try std.fmt.allocPrint(a, "libname o '{s}'; ", .{path});
    var out: std.ArrayList(u8) = .empty;
    var log: []const u8 = "";

    // A DELETE target must be removed by name; the loader must not try to
    // parse a damaged file the step never reads.
    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out,
        try std.mem.concat(a, u8, &.{ prefix, "proc datasets lib=o nolist; delete bad; quit;" }),
        &log, std.testing.io));
    try std.testing.expectError(error.FileNotFound, dir.dir.access(std.testing.io, "bad.sas7bdat", .{}));
}

test "GH#123 PROC DATASETS CHANGE then APPEND or overwrite+DELETE keeps index consistent" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    defer resetRcSignals();
    var out: std.ArrayList(u8) = .empty;
    var log: []const u8 = "";

    // Previously crashed with double-free in Library.deinit because putInput
    // missed the renamed slot and appended the same owned *Dataset twice.
    const src1 =
        \\data a; x=1; output; run;
        \\proc datasets nolist; change a=b; quit;
        \\data more; x=2; output; run;
        \\proc append base=b data=more; run;
        \\data _null_; set b end=e; if e then put 'NOBS=' _n_; run;
    ;
    try std.testing.expectEqual(@as(u8, 0), try rcOf(arena.allocator(), &out, src1, &log));
    try std.testing.expect(std.mem.indexOf(u8, log, "NOBS=2") != null);

    // Overwriting after CHANGE must replace (not duplicate) the slot so DELETE removes it.
    const src2 =
        \\data a; x=1; output; run;
        \\proc datasets nolist; change a=b; quit;
        \\data b; x=99; output; run;
        \\proc delete data=b; run;
        \\proc print data=b noobs; run;
    ;
    try std.testing.expectEqual(@as(u8, 1), try rcOf(arena.allocator(), &out, src2, &log));
    try std.testing.expect(std.mem.indexOf(u8, log, "PROC PRINT with no dataset") != null);
}

test "GH#123 OPEN with TYPE= override keeps backing dataset alive after DELETE" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    defer resetRcSignals();
    var out: std.ArrayList(u8) = .empty;
    var log: []const u8 = "";
    const src =
        \\data a; x=1; s='hello world'; output; run;
        \\data _null_;
        \\  dsid = open('a(type=cov)');
        \\  call symputx('id', dsid);
        \\run;
        \\proc delete data=a; run;
        \\data _null_;
        \\  rc = fetch(&id);
        \\  t = attrc(&id, 'TYPE');
        \\  v = getvarc(&id, 2);
        \\  put 'TYPE=' t 'VAL=' v;
        \\  rc = close(&id);
        \\run;
    ;
    try std.testing.expectEqual(@as(u8, 0), try rcOf(arena.allocator(), &out, src, &log));
    try std.testing.expect(std.mem.indexOf(u8, log, "TYPE=COV VAL=hello world") != null);
}

test "GH#123 ODS OUTPUT FitQuantiles widening format survives failing PROC under NOSYNTAXCHECK" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    defer resetRcSignals();
    var out: std.ArrayList(u8) = .empty;
    var log: []const u8 = "";
    const src =
        \\options nosyntaxcheck;
        \\data d;
        \\  x = 1.25; y = 12.25; output;
        \\  x = 2.25; y = 22.25; output;
        \\  x = 3.25; y = 32.25; output;
        \\run;
        \\ods output FitQuantiles=fq;
        \\proc univariate data=d;
        \\  var x y;
        \\  histogram x y / noplot normal outhistogram=h(badopt=1);
        \\run;
        \\proc means data=d noprint; var x; run;
        \\proc contents data=fq; run;
    ;
    try std.testing.expectEqual(@as(u8, 1), try rcOf(arena.allocator(), &out, src, &log));
    try std.testing.expect(std.mem.indexOf(u8, out.items, "ObsQuantile") != null);
    try std.testing.expect(std.mem.indexOf(u8, out.items, "EstQuantile") != null);
}

test "GH#123 in-place PROC SORT persists sorted order on disk library" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    defer resetRcSignals();
    const a = arena.allocator();
    var dir = std.testing.tmpDir(.{});
    defer dir.cleanup();
    const path = try dir.dir.realPathFileAlloc(std.testing.io, ".", a);
    const prefix = try std.fmt.allocPrint(a, "libname o '{s}'; ", .{path});
    var out: std.ArrayList(u8) = .empty;
    var log: []const u8 = "";

    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ prefix,
        "data o.alpha; v=3; output; v=1; output; v=2; output; run;" }), &log, std.testing.io));
    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ prefix,
        "proc sort data=o.alpha; by v; run;" }), &log, std.testing.io));
    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ prefix,
        "data _null_; set o.alpha; put 'V=' v; run;" }), &log, std.testing.io));
    try std.testing.expect(std.mem.indexOf(u8, log, "V=1\nV=2\nV=3") != null);
}

test "GH#123 damaged delete/drop targets are not parsed before deletion" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    defer resetRcSignals();
    const a = arena.allocator();
    var dir = std.testing.tmpDir(.{});
    defer dir.cleanup();
    const path = try dir.dir.realPathFileAlloc(std.testing.io, ".", a);
    const prefix = try std.fmt.allocPrint(a, "libname o '{s}'; ", .{path});
    var out: std.ArrayList(u8) = .empty;
    var log: []const u8 = "";

    for ([_][]const u8{
        "proc delete data=o.bad; run;",
        "proc sql; drop table o.bad; quit;",
        "proc datasets lib=o nolist; delete o.bad; quit;",
    }) |stmt| {
        try dir.dir.writeFile(std.testing.io, .{ .sub_path = "bad.sas7bdat", .data = "not a SAS data set" });
        try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ prefix, stmt }), &log, std.testing.io));
        try std.testing.expectError(error.FileNotFound, dir.dir.access(std.testing.io, "bad.sas7bdat", .{}));
    }
}

test "GH#123 PROC DATASETS LIB= reports encrypted-member errors for unloaded members" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    defer resetRcSignals();
    const a = arena.allocator();
    var dir = std.testing.tmpDir(.{});
    defer dir.cleanup();
    const path = try dir.dir.realPathFileAlloc(std.testing.io, ".", a);
    const prefix = try std.fmt.allocPrint(a, "libname o '{s}'; ", .{path});
    _ = try encryptedRun(a, prefix, "data o.secret(encrypt=aes encryptkey=mysecret1); x=1; output; run;", 0);

    for ([_]struct { stmt: []const u8, rc: u8, msg: []const u8 }{
        .{ .stmt = "proc datasets lib=o nolist; modify secret; label x='hi'; quit;", .rc = 2, .msg = "MODIFY of encrypted" },
        .{ .stmt = "proc datasets lib=o nolist; change secret=plain; quit;", .rc = 2, .msg = "CHANGE involving an encrypted" },
        .{ .stmt = "proc datasets lib=o nolist; contents data=secret; quit;", .rc = 1, .msg = "ENCRYPTKEY required" },
        .{ .stmt = "data dst; x=0; output; run; proc datasets lib=o nolist; append base=work.dst data=secret; quit;", .rc = 2, .msg = "APPEND from encrypted" },
    }) |case| {
        const log = try encryptedRun(a, prefix, case.stmt, case.rc);
        try std.testing.expect(std.mem.indexOf(u8, log, case.msg) != null);
    }
}

test "GH#123 PROC CONTENTS DATA=lib._ALL_ loads disk members and flags unloaded encrypted ones" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    defer resetRcSignals();
    const a = arena.allocator();
    var dir = std.testing.tmpDir(.{});
    defer dir.cleanup();
    const path = try dir.dir.realPathFileAlloc(std.testing.io, ".", a);
    const prefix = try std.fmt.allocPrint(a, "libname o '{s}'; ", .{path});
    var out: std.ArrayList(u8) = .empty;
    var log: []const u8 = "";

    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ prefix,
        "data o.alpha; x=1; output; run;" }), &log, std.testing.io));
    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ prefix,
        "proc contents data=o._all_; run; data out; set o.alpha; run;" }), &log, std.testing.io));
    try std.testing.expect(std.mem.indexOf(u8, out.items, "o.alpha") != null);

    _ = try encryptedRun(a, prefix, "data o.secret(encrypt=aes encryptkey=mysecret1); x=1; output; run;", 0);
    const enc_log = try encryptedRun(a, prefix, "proc contents data=o._all_; run;", 1);
    try std.testing.expect(std.mem.indexOf(u8, enc_log, "ENCRYPTKEY required") != null);
}

test "GH#123 PROC DATASETS LIB= ignores base=/data= inside parenthesized options" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    defer resetRcSignals();
    const a = arena.allocator();
    var dir = std.testing.tmpDir(.{});
    defer dir.cleanup();
    try dir.dir.writeFile(std.testing.io, .{ .sub_path = "x.sas7bdat", .data = "not a SAS data set" });
    const path = try dir.dir.realPathFileAlloc(std.testing.io, ".", a);
    const prefix = try std.fmt.allocPrint(a, "libname o '{s}'; ", .{path});
    var out: std.ArrayList(u8) = .empty;
    var log: []const u8 = "";

    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ prefix,
        "data o.alpha; x=1; output; run;" }), &log, std.testing.io));
    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ prefix,
        "proc sql; create table more (x num, data num); insert into more values (1, 1) values (2, 3); quit;" ++
            "proc datasets lib=o nolist; append base=alpha data=work.more(where=(data=x)) force; quit;" ++
            "data _null_; set o.alpha end=e; if e then put 'NOBS=' _n_; run;" }), &log, std.testing.io));
    // Must not have tried to load o.x from disk.
    try std.testing.expect(std.mem.indexOf(u8, log, "damaged or truncated") == null);
    try std.testing.expect(std.mem.indexOf(u8, log, "NOBS=2") != null);
}

test "GH#123 loading a CSV disk member does not leak parsed rows into session arena" {
    var arena_buf = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_buf.deinit();
    const tmp_a = arena_buf.allocator();
    var dir = std.testing.tmpDir(.{});
    defer dir.cleanup();
    var csv: std.ArrayList(u8) = .empty;
    try csv.appendSlice(tmp_a, "x,s\n");
    for (0..5000) |i| try csv.print(tmp_a, "{d},payload_string_value_{d:0>6}\n", .{ i, i });
    try dir.dir.writeFile(std.testing.io, .{ .sub_path = "big.csv", .data = csv.items });
    const path = try dir.dir.realPathFileAlloc(std.testing.io, ".", tmp_a);

    var count_state = struct {
        parent: std.mem.Allocator,
        bytes: usize = 0,
        fn allocFn(ctx: *anyopaque, len: usize, alignment: std.mem.Alignment, ret_addr: usize) ?[*]u8 {
            const self: *@This() = @ptrCast(@alignCast(ctx));
            const p = self.parent.rawAlloc(len, alignment, ret_addr) orelse return null;
            self.bytes += len;
            return p;
        }
        fn resizeFn(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, new_len: usize, ret_addr: usize) bool {
            const self: *@This() = @ptrCast(@alignCast(ctx));
            if (!self.parent.rawResize(memory, alignment, new_len, ret_addr)) return false;
            self.bytes = self.bytes + new_len - memory.len;
            return true;
        }
        fn remapFn(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, new_len: usize, ret_addr: usize) ?[*]u8 {
            const self: *@This() = @ptrCast(@alignCast(ctx));
            const p = self.parent.rawRemap(memory, alignment, new_len, ret_addr) orelse return null;
            self.bytes = self.bytes + new_len - memory.len;
            return p;
        }
        fn freeFn(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, ret_addr: usize) void {
            const self: *@This() = @ptrCast(@alignCast(ctx));
            self.parent.rawFree(memory, alignment, ret_addr);
        }
    }{ .parent = std.testing.allocator };
    const counting = std.mem.Allocator{
        .ptr = &count_state,
        .vtable = &.{
            .alloc = @TypeOf(count_state).allocFn,
            .resize = @TypeOf(count_state).resizeFn,
            .remap = @TypeOf(count_state).remapFn,
            .free = @TypeOf(count_state).freeFn,
        },
    };
    var sess = std.heap.ArenaAllocator.init(counting);
    defer sess.deinit();
    var out: std.ArrayList(u8) = .empty;
    var d = sas.diag.Diagnostics.init(sess.allocator());
    const src = try std.fmt.allocPrint(tmp_a,
        "libname o '{s}'; data _null_; set o.big end=e; if e then put 'N=' _n_; run;",
        .{path},
    );
    try interpret(sess.allocator(), &out, &d, src, std.testing.io);
    try std.testing.expect(!d.hasErrors());
    try std.testing.expect(std.mem.indexOf(u8, try d.render(), "N=5000") != null);
    // Parsed rows live in the dataset's owned arena; session_a stays well under 128 KB.
    try std.testing.expect(count_state.bytes < 128 * 1024);
}

test "GH#123 _LAST_ follows SYSLAST rather than disk-load slot order" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    defer resetRcSignals();
    const a = arena.allocator();
    var dir = std.testing.tmpDir(.{});
    defer dir.cleanup();
    const path = try dir.dir.realPathFileAlloc(std.testing.io, ".", a);
    const prefix = try std.fmt.allocPrint(a, "libname o '{s}'; ", .{path});
    var out: std.ArrayList(u8) = .empty;
    var log: []const u8 = "";

    // Run 1: create o.m1 (10, 20) and o.final (99) on disk.
    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ prefix,
        "data o.m1; age=20; output; age=10; output; run;" ++
            "data o.final; age=99; output; run;" }), &log, std.testing.io));

    // Run 2a: bare PROC SORT must sort WORK.W, not o.m1.
    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ prefix,
        "data w; age=3; output; age=1; output; age=2; output; run;" ++
            "proc print data=o.m1(obs=1); run;" ++
            "proc sort; by descending age; run;" ++
            "data _null_; set w; put 'W=' age; run;" }), &log, std.testing.io));
    try std.testing.expect(std.mem.indexOf(u8, log, "W=3\nW=2\nW=1") != null);

    // Confirm o.m1 on disk was NOT reordered (still 20, 10).
    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ prefix,
        "data _null_; set o.m1; put 'M1=' age; run;" }), &log, std.testing.io));
    try std.testing.expect(std.mem.indexOf(u8, log, "M1=20\nM1=10") != null);

    // Run 2b: PROC SORT OUT=o.final (existing on disk) must sort WORK.W, not stale o.final.
    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ prefix,
        "data w; age=3; output; age=1; output; age=2; output; run;" ++
            "proc sort out=o.final; by age; run;" ++
            "data _null_; set o.final; put 'F=' age; run;" }), &log, std.testing.io));
    try std.testing.expect(std.mem.indexOf(u8, log, "F=1\nF=2\nF=3") != null);
}

test "GH#123 dictionary views see disk members referenced in a later step" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    defer resetRcSignals();
    const a = arena.allocator();
    var dir = std.testing.tmpDir(.{});
    defer dir.cleanup();
    const path = try dir.dir.realPathFileAlloc(std.testing.io, ".", a);
    const prefix = try std.fmt.allocPrint(a, "libname o '{s}'; ", .{path});
    var out: std.ArrayList(u8) = .empty;
    var log: []const u8 = "";

    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ prefix,
        "data o.m1; length name $8; name='a'; id=1; v=2; output;" ++
            "name='b'; id=2; v=3; output; name='c'; id=3; v=4; output; run;" }), &log, std.testing.io));
    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ prefix,
        "proc sql noprint;" ++
            "select name into :vars separated by ' ' from dictionary.columns where libname='O' and memname='M1';" ++
            "select nobs into :n trimmed from dictionary.tables where libname='O' and memname='M1';" ++
            "quit;" ++
            "%put vars=[&vars] n=[&n];" ++
            "data x; set o.m1; run;" }), &log, std.testing.io));
    try std.testing.expect(std.mem.indexOf(u8, log, "vars=[name id v] n=[3]") != null);
}

test "GH#123 name ranges and prefix lists see preloaded disk members" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    defer resetRcSignals();
    const a = arena.allocator();
    var dir = std.testing.tmpDir(.{});
    defer dir.cleanup();
    const path = try dir.dir.realPathFileAlloc(std.testing.io, ".", a);
    const prefix = try std.fmt.allocPrint(a, "libname o '{s}'; ", .{path});
    var out: std.ArrayList(u8) = .empty;
    var log: []const u8 = "";

    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ prefix,
        "data o.p1; id=1; a=10; output; run;" ++
            "data o.p2; id=1; b=20; output; run;" ++
            "data o.p3; id=1; c=30; output; run;" }), &log, std.testing.io));
    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ prefix,
        "data m; merge o.p1-o.p3; by id; put 'MERGE ' a= b= c=; run;" ++
            "data s; set o.p: end=e; if e then put 'PFX=' _n_; run;" ++
            "proc means data=o.p2 n noprint; var b; run;" }), &log, std.testing.io));
    try std.testing.expect(std.mem.indexOf(u8, log, "MERGE a=10 b=20 c=30") != null);
    try std.testing.expect(std.mem.indexOf(u8, log, "PFX=3") != null);
}

test "GH#123 declare hash dataset: sees preloaded disk member" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    defer resetRcSignals();
    const a = arena.allocator();
    var dir = std.testing.tmpDir(.{});
    defer dir.cleanup();
    const path = try dir.dir.realPathFileAlloc(std.testing.io, ".", a);
    const prefix = try std.fmt.allocPrint(a, "libname o '{s}'; ", .{path});
    var out: std.ArrayList(u8) = .empty;
    var log: []const u8 = "";

    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ prefix,
        "data o.b; k=1; val=42; output; run;" }), &log, std.testing.io));
    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ prefix,
        "data _null_; if _n_=1 then do; declare hash h(dataset:'o.b'); h.definekey('k'); h.definedata('val'); h.definedone(); end;" ++
            "k=1; val=.; rc=h.find(); put 'HASH rc=' rc 'val=' val; run;" ++
            "proc means data=o.b noprint; var val; run;" }), &log, std.testing.io));
    try std.testing.expect(std.mem.indexOf(u8, log, "HASH rc=0 val=42") != null);
}

test "GH#123 PROC DATASETS CHANGE unlinks old files, allows swap back, and guards readonly/file librefs" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    defer resetRcSignals();
    const a = arena.allocator();
    var dir = std.testing.tmpDir(.{});
    defer dir.cleanup();
    const path = try dir.dir.realPathFileAlloc(std.testing.io, ".", a);
    const prefix = try std.fmt.allocPrint(a, "libname o '{s}'; ", .{path});
    var out: std.ArrayList(u8) = .empty;
    var log: []const u8 = "";

    // Run 1: create o.m1.
    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ prefix,
        "data o.m1; x=1; output; run;" }), &log, std.testing.io));

    // Run 2: rename o.m1 -> o.m1new; old files must be unlinked.
    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ prefix,
        "proc datasets lib=o nolist; change m1=m1new; quit;" ++
            "data _null_; old=exist('o.m1'); new=exist('o.m1new'); put old= new=; run;" }), &log, std.testing.io));
    try std.testing.expect(std.mem.indexOf(u8, log, "old=0 new=1") != null);
    try std.testing.expectError(error.FileNotFound, dir.dir.access(std.testing.io, "m1.sas7bdat", .{}));
    try std.testing.expectError(error.FileNotFound, dir.dir.access(std.testing.io, "m1.csv", .{}));
    dir.dir.access(std.testing.io, "m1new.sas7bdat", .{}) catch unreachable;

    // Run 3: swap back in two CHANGE statements: m1new -> m1 -> m1new.
    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ prefix,
        "proc datasets lib=o nolist; change m1new=m1; change m1=m1new; quit;" }), &log, std.testing.io));
    try std.testing.expectError(error.FileNotFound, dir.dir.access(std.testing.io, "m1.sas7bdat", .{}));
    dir.dir.access(std.testing.io, "m1new.sas7bdat", .{}) catch unreachable;

    // Readonly libref must error.
    const ro_prefix = try std.fmt.allocPrint(a, "libname r '{s}' access=readonly; ", .{path});
    try std.testing.expectEqual(@as(u8, 1), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ ro_prefix,
        "proc datasets lib=r nolist; change m1new=m2; quit;" }), &log, std.testing.io));
    try std.testing.expect(std.mem.indexOf(u8, log, "read-only") != null);

    // Single-file libref must fail loud.
    const f_path = try std.fs.path.join(a, &.{ path, "m1new.sas7bdat" });
    const f_prefix = try std.fmt.allocPrint(a, "libname f '{s}'; ", .{f_path});
    try std.testing.expectEqual(@as(u8, 2), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ f_prefix,
        "proc datasets lib=f nolist; change m1new=m2; quit;" }), &log, std.testing.io));
    try std.testing.expect(std.mem.indexOf(u8, log, "single-file libref") != null);
}

test "GH#123 hold_retired clears when REG/GLM session ends" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var lib = sas.exec.Library.init(a);
    lib.backing = std.testing.allocator;
    defer lib.deinit();

    // Hold retired datasets during a simulated REG session, replace a member,
    // verify it waits in deferred_frees, then release the hold and verify it frees.
    lib.beginStep();
    lib.holdRetiredDatasets();
    const d1 = try lib.createDataset("big");
    _ = try d1.addColumn("x", .num);
    try d1.appendRow(&.{.{ .num = 1 }});
    try lib.put("big", d1);
    const d2 = try lib.createDataset("big");
    _ = try d2.addColumn("x", .num);
    try d2.appendRow(&.{.{ .num = 2 }});
    try lib.put("big", d2);
    lib.endStep();
    try std.testing.expect(lib.hold_retired);
    try std.testing.expectEqual(@as(usize, 1), lib.deferredFreeCount());

    lib.releaseRetiredHold();
    try std.testing.expect(!lib.hold_retired);
    try std.testing.expectEqual(@as(usize, 0), lib.deferredFreeCount());
}

test "GH#123 OPEN disk cache evicts on DELETE and DSNAME preserves libref" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    defer resetRcSignals();
    const a = arena.allocator();
    var dir = std.testing.tmpDir(.{});
    defer dir.cleanup();
    const path = try dir.dir.realPathFileAlloc(std.testing.io, ".", a);
    const prefix = try std.fmt.allocPrint(a, "libname o '{s}'; ", .{path});
    var out: std.ArrayList(u8) = .empty;
    var log: []const u8 = "";

    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ prefix,
        "data o.c; x=7; output; run;" }), &log, std.testing.io));

    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ prefix,
        "%let d=%sysfunc(open(o.c));" ++
            "%put NM=%sysfunc(dsname(&d));" ++
            "%let rc=%sysfunc(close(&d));" ++
            "proc delete data=o.c; run;" ++
            "%let d2=%sysfunc(open(o.c));" ++
            "%put AFTER=&d2;" }), &log, std.testing.io));
    try std.testing.expect(std.mem.indexOf(u8, log, "NM=O.C") != null);
    try std.testing.expect(std.mem.indexOf(u8, log, "AFTER=0") != null);
}

test "GH#123 PROC CONTENTS _ALL_ sorts members and does not label damaged files encrypted" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    defer resetRcSignals();
    const a = arena.allocator();
    var dir = std.testing.tmpDir(.{});
    defer dir.cleanup();
    const path = try dir.dir.realPathFileAlloc(std.testing.io, ".", a);
    const prefix = try std.fmt.allocPrint(a, "libname o '{s}'; ", .{path});
    var out: std.ArrayList(u8) = .empty;
    var log: []const u8 = "";

    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ prefix,
        "data o.zeta; x=1; output; run; data o.alpha; y=2; output; run;" }), &log, std.testing.io));
    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ prefix,
        "proc contents data=o._all_; run;" }), &log, std.testing.io));
    const ia = std.mem.indexOf(u8, out.items, "o.alpha") orelse return error.TestUnexpectedResult;
    const iz = std.mem.indexOf(u8, out.items, "o.zeta") orelse return error.TestUnexpectedResult;
    try std.testing.expect(ia < iz);

    // Damaged file must report damaged/truncated, NOT "ENCRYPTKEY required".
    try dir.dir.writeFile(std.testing.io, .{ .sub_path = "bad.sas7bdat", .data = "not a SAS data set" });
    try std.testing.expectEqual(@as(u8, 1), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ prefix,
        "proc contents data=o._all_; run;" }), &log, std.testing.io));
    try std.testing.expect(std.mem.indexOf(u8, log, "ENCRYPTKEY required") == null);
    try std.testing.expect(std.mem.indexOf(u8, log, "damaged or truncated") != null);
}

test "GH#123 PROC FREQ OUT=o.bad under NOSYNTAXCHECK reports damage once and overwrites" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    defer resetRcSignals();
    const a = arena.allocator();
    var dir = std.testing.tmpDir(.{});
    defer dir.cleanup();
    try dir.dir.writeFile(std.testing.io, .{ .sub_path = "bad.sas7bdat", .data = "not a SAS data set" });
    const path = try dir.dir.realPathFileAlloc(std.testing.io, ".", a);
    const prefix = try std.fmt.allocPrint(a, "libname o '{s}'; ", .{path});
    var out: std.ArrayList(u8) = .empty;
    var log: []const u8 = "";

    try std.testing.expectEqual(@as(u8, 1), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ prefix,
        "options nosyntaxcheck;" ++
            "data d; x=1; output; x=2; output; run;" ++
            "proc freq data=d noprint; tables x / out=o.bad; run;" }), &log, std.testing.io));
    const first = std.mem.indexOf(u8, log, "damaged or truncated") orelse return error.TestUnexpectedResult;
    try std.testing.expect(std.mem.indexOfPos(u8, log, first + 1, "damaged or truncated") == null);
    // Verify the overwritten file is now a valid readable dataset.
    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ prefix,
        "data _null_; set o.bad end=e; if e then put 'ROWS=' _n_; run;" }), &log, std.testing.io));
    try std.testing.expect(std.mem.indexOf(u8, log, "ROWS=2") != null);
}

test "GH#123 ArgBuf overflow handles >16 args in sum(of), nested calls, and translate" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    defer resetRcSignals();
    const a = arena.allocator();
    var out: std.ArrayList(u8) = .empty;
    var log: []const u8 = "";

    const src =
        \\data _null_;
        \\  array a[40] a1-a40;
        \\  array b[20] b1-b20;
        \\  do i=1 to 40; a[i] = i; end;
        \\  do i=1 to 20; b[i] = i * 2; end;
        \\  s1 = sum(of a1-a40);
        \\  s2 = sum(of a1-a20, max(of b1-b20));
        \\  t = translate('abcdefghi', '1','a','2','b','3','c','4','d','5','e','6','f','7','g','8','h','9','i');
        \\  put 'S1=' s1 'S2=' s2 'T=' t;
        \\run;
    ;
    try std.testing.expectEqual(@as(u8, 0), try rcOf(a, &out, src, &log));
    try std.testing.expect(std.mem.indexOf(u8, log, "S1=820") != null);
    try std.testing.expect(std.mem.indexOf(u8, log, "S2=250") != null);
    try std.testing.expect(std.mem.indexOf(u8, log, "T=123456789") != null);
}

test "GH#123 delete and drop targets still preload for prefix lists and dictionary views" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    defer resetRcSignals();
    const a = arena.allocator();
    var dir = std.testing.tmpDir(.{});
    defer dir.cleanup();
    const path = try dir.dir.realPathFileAlloc(std.testing.io, ".", a);
    const prefix = try std.fmt.allocPrint(a, "libname o '{s}'; ", .{path});
    var out: std.ArrayList(u8) = .empty;
    var log: []const u8 = "";

    // Stack-then-delete via prefix list `set o.p:;` followed by `proc delete`.
    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ prefix,
        "data o.p1; k=1; run; data o.p2; k=2; run; data o.p3; k=3; run;" }), &log, std.testing.io));
    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ prefix,
        "data all; set o.p:; run;" ++
            "proc print data=all noobs; run;" ++
            "proc delete data=o.p1 o.p2 o.p3; run;" ++
            "%put NOBS=&sysnobs;" }), &log, std.testing.io));
    try std.testing.expect(std.mem.indexOf(u8, log, "NOBS=3") != null);
    try std.testing.expect(std.mem.indexOf(u8, out.items, "1") != null);
    try std.testing.expect(std.mem.indexOf(u8, out.items, "3") != null);
    try std.testing.expectError(error.FileNotFound, dir.dir.access(std.testing.io, "p1.sas7bdat", .{}));
    try std.testing.expectError(error.FileNotFound, dir.dir.access(std.testing.io, "p2.sas7bdat", .{}));
    try std.testing.expectError(error.FileNotFound, dir.dir.access(std.testing.io, "p3.sas7bdat", .{}));

    // dictionary.tables before SQL DROP TABLE must still see the member.
    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ prefix,
        "data o.d1; k=10; run;" }), &log, std.testing.io));
    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ prefix,
        "proc sql;" ++
            "  select memname from dictionary.tables where libname='O';" ++
            "  drop table o.d1;" ++
            "quit;" }), &log, std.testing.io));
    try std.testing.expect(std.mem.indexOf(u8, out.items, "D1") != null);
    try std.testing.expectError(error.FileNotFound, dir.dir.access(std.testing.io, "d1.sas7bdat", .{}));
}

test "GH#123 collectProcDatasetsLibMembers stops at run/data/proc and does not over-scan" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    defer resetRcSignals();
    const a = arena.allocator();
    var dir = std.testing.tmpDir(.{});
    defer dir.cleanup();
    try dir.dir.writeFile(std.testing.io, .{ .sub_path = "stage.sas7bdat", .data = "not a SAS data set" });
    const path = try dir.dir.realPathFileAlloc(std.testing.io, ".", a);
    const prefix = try std.fmt.allocPrint(a, "libname o '{s}'; ", .{path});
    var out: std.ArrayList(u8) = .empty;
    var log: []const u8 = "";

    // `proc datasets lib=o` ends at `run;`; the following `proc datasets lib=work`
    // MODIFY must not be attributed to `o` (which has a damaged stage.sas7bdat).
    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ prefix,
        "data stage; x=1; run;" ++
            "proc datasets lib=o nolist; delete stage; run;" ++
            "proc datasets lib=work nolist; modify stage; label x='ok'; quit;" ++
            "proc print data=stage label noobs; run;" }), &log, std.testing.io));
    try std.testing.expect(std.mem.indexOf(u8, out.items, "ok") != null);
    try std.testing.expectError(error.FileNotFound, dir.dir.access(std.testing.io, "stage.sas7bdat", .{}));

    // Also verify back-to-back PROC DATASETS without an intervening `run;`.
    var dir2 = std.testing.tmpDir(.{});
    defer dir2.cleanup();
    const path2 = try dir2.dir.realPathFileAlloc(std.testing.io, ".", a);
    const prefix2 = try std.fmt.allocPrint(a, "libname o '{s}'; libname p '{s}'; ", .{ path, path2 });
    try dir.dir.writeFile(std.testing.io, .{ .sub_path = "stage.sas7bdat", .data = "not a SAS data set" });
    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ prefix2,
        "data p.target; x=5; run;" }), &log, std.testing.io));
    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ prefix2,
        "proc datasets lib=o nolist; delete stage;" ++
            "proc datasets lib=p nolist; modify target; label x='from_p'; quit;" ++
            "proc contents data=p.target; run;" }), &log, std.testing.io));
    try std.testing.expect(std.mem.indexOf(u8, out.items, "from_p") != null);
    try std.testing.expectError(error.FileNotFound, dir.dir.access(std.testing.io, "stage.sas7bdat", .{}));
}

test "GH#123 PROC APPEND refuses unloadable on-disk BASE= under NOSYNTAXCHECK without overwriting" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    defer resetRcSignals();
    const a = arena.allocator();
    var dir = std.testing.tmpDir(.{});
    defer dir.cleanup();
    const path = try dir.dir.realPathFileAlloc(std.testing.io, ".", a);
    const prefix = try std.fmt.allocPrint(a, "libname l '{s}'; ", .{path});
    var out: std.ArrayList(u8) = .empty;
    var log: []const u8 = "";

    // Produce a real plain .sas7bdat and a real AES .sas7bdat, then truncate
    // both to 700 bytes (matching the round-3 review probe).
    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ prefix,
        "data l.plain; length s $12; s='orig'; i=1; output; run;" ++
            "data l.enc(encrypt=aes encryptkey='test-key-123'); length s $12; s='secret'; i=1; output; run;" }), &log, std.testing.io));
    const plain_full = try dir.dir.readFileAlloc(std.testing.io, "plain.sas7bdat", a, max_file);
    const enc_full = try dir.dir.readFileAlloc(std.testing.io, "enc.sas7bdat", a, max_file);
    const trunc_plain = plain_full[0..@min(plain_full.len, 700)];
    const trunc_enc = enc_full[0..@min(enc_full.len, 700)];
    try dir.dir.writeFile(std.testing.io, .{ .sub_path = "trunc.sas7bdat", .data = trunc_plain });
    try dir.dir.writeFile(std.testing.io, .{ .sub_path = "enctrunc.sas7bdat", .data = trunc_enc });

    // Neither PROC APPEND nor PROC DATASETS APPEND may overwrite either file.
    try std.testing.expectEqual(@as(u8, 1), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ prefix,
        "options nosyntaxcheck;" ++
            "data new; length s $12; s='appended'; i=1; run;" ++
            "proc append base=l.enctrunc data=new; run;" ++
            "proc append base=l.trunc data=new; run;" ++
            "proc datasets lib=l nolist; append base=trunc data=work.new; quit;" }), &log, std.testing.io));
    try std.testing.expectEqualSlices(u8, trunc_plain, try dir.dir.readFileAlloc(std.testing.io, "trunc.sas7bdat", a, max_file));
    try std.testing.expectEqualSlices(u8, trunc_enc, try dir.dir.readFileAlloc(std.testing.io, "enctrunc.sas7bdat", a, max_file));
    try std.testing.expectError(error.FileNotFound, dir.dir.access(std.testing.io, "trunc.csv", .{}));
    try std.testing.expectError(error.FileNotFound, dir.dir.access(std.testing.io, "enctrunc.csv", .{}));
}

test "GH#123 ATTRC MEMNAME strips libref while DSNAME preserves two-level name" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    defer resetRcSignals();
    const a = arena.allocator();
    var dir = std.testing.tmpDir(.{});
    defer dir.cleanup();
    const path = try dir.dir.realPathFileAlloc(std.testing.io, ".", a);
    const prefix = try std.fmt.allocPrint(a, "libname l '{s}'; ", .{path});
    var out: std.ArrayList(u8) = .empty;
    var log: []const u8 = "";

    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ prefix,
        "data l.x; v=1; output; run;" }), &log, std.testing.io));
    // Open via disk lazy-load (no literal l.x token in source).
    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ prefix,
        "data _null_;" ++
            "  d = open('l.x');" ++
            "  mn = attrc(d, 'MEMNAME');" ++
            "  dn = dsname(d);" ++
            "  rc = close(d);" ++
            "  put 'MN=[' mn '] DN=[' dn ']';" ++
            "run;" }), &log, std.testing.io));
    try std.testing.expect(std.mem.indexOf(u8, log, "MN=[x ]") != null or std.mem.indexOf(u8, log, "MN=[x]") != null);
    try std.testing.expect(std.mem.indexOf(u8, log, "DN=[L.X") != null);
}

test "GH#123 PROC CONTENTS _ALL_ orders uppercase ASCII (A-Z before underscore)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    defer resetRcSignals();
    const a = arena.allocator();
    var dir = std.testing.tmpDir(.{});
    defer dir.cleanup();
    const path = try dir.dir.realPathFileAlloc(std.testing.io, ".", a);
    const prefix = try std.fmt.allocPrint(a, "libname o '{s}'; ", .{path});
    var out: std.ArrayList(u8) = .empty;
    var log: []const u8 = "";

    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ prefix,
        "data o._c; x=1; run; data o.zz; x=1; run; data o.aa; x=1; run; data o.a10; x=1; run; data o.a9; x=1; run; data o.bb; x=1; run;" }), &log, std.testing.io));
    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ prefix,
        "proc contents data=o._all_; run;" }), &log, std.testing.io));
    const i_a10 = std.mem.indexOf(u8, out.items, "o.a10") orelse return error.TestUnexpectedResult;
    const i_a9 = std.mem.indexOf(u8, out.items, "o.a9") orelse return error.TestUnexpectedResult;
    const i_aa = std.mem.indexOf(u8, out.items, "o.aa") orelse return error.TestUnexpectedResult;
    const i_bb = std.mem.indexOf(u8, out.items, "o.bb") orelse return error.TestUnexpectedResult;
    const i_zz = std.mem.indexOf(u8, out.items, "o.zz") orelse return error.TestUnexpectedResult;
    const i_us = std.mem.indexOf(u8, out.items, "o._c") orelse return error.TestUnexpectedResult;
    try std.testing.expect(i_a10 < i_a9 and i_a9 < i_aa and i_aa < i_bb and i_bb < i_zz and i_zz < i_us);
}

test "GH#123 PROC APPEND self-append on disk-loaded member persists cleanly" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    defer resetRcSignals();
    const a = arena.allocator();
    var dir = std.testing.tmpDir(.{});
    defer dir.cleanup();
    const path = try dir.dir.realPathFileAlloc(std.testing.io, ".", a);
    const prefix = try std.fmt.allocPrint(a, "libname o '{s}'; ", .{path});
    var out: std.ArrayList(u8) = .empty;
    var log: []const u8 = "";

    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ prefix,
        "data o.s; length tag $8; do i=1 to 1500; tag='row'; output; end; run;" }), &log, std.testing.io));
    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ prefix,
        "proc append base=o.s data=o.s; run;" }), &log, std.testing.io));
    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ prefix,
        "data _null_; set o.s end=e; if e then put 'NOBS=' _n_ 'TAG=' tag; run;" }), &log, std.testing.io));
    try std.testing.expect(std.mem.indexOf(u8, log, "NOBS=3000 TAG=row") != null);
}

test "GH#123 PROC DATASETS step-only loading respects LIBNAME rebind, DATA overwrite, ENDSAS, NOPRINT, and readonly" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    defer resetRcSignals();
    const a = arena.allocator();
    var d1 = std.testing.tmpDir(.{});
    defer d1.cleanup();
    var d2 = std.testing.tmpDir(.{});
    defer d2.cleanup();
    const p1 = try d1.dir.realPathFileAlloc(std.testing.io, ".", a);
    const p2 = try d2.dir.realPathFileAlloc(std.testing.io, ".", a);
    var out: std.ArrayList(u8) = .empty;
    var log: []const u8 = "";

    // 1. Runtime LIBNAME rebind must modify d2/t (x=2), never overwrite it with d1/t (x=1).
    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.fmt.allocPrint(a,
        "libname o '{s}'; data o.t; x=1; run; libname p '{s}'; data p.t; x=2; run;", .{ p1, p2 }), &log, std.testing.io));
    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.fmt.allocPrint(a,
        "libname o '{s}'; libname o '{s}'; proc datasets lib=o nolist; modify t; label x='from_d2'; quit;", .{ p1, p2 }), &log, std.testing.io));
    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.fmt.allocPrint(a,
        "libname p '{s}'; proc print data=p.t label noobs; run;", .{p2}), &log, std.testing.io));
    try std.testing.expect(std.mem.indexOf(u8, out.items, "from_d2") != null);
    try std.testing.expect(std.mem.indexOf(u8, out.items, "2") != null);
    try std.testing.expect(std.mem.indexOf(u8, out.items, "1") == null);

    // 2. Replacing a damaged file before PROC DATASETS MODIFY and unreachable MODIFY after ENDSAS.
    try d1.dir.writeFile(std.testing.io, .{ .sub_path = "bad.sas7bdat", .data = "not a SAS data set" });
    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.fmt.allocPrint(a,
        "libname o '{s}'; data o.bad; x=9; run; proc datasets lib=o nolist; modify bad; label x='fixed'; quit;", .{p1}), &log, std.testing.io));
    try d1.dir.writeFile(std.testing.io, .{ .sub_path = "bad2.sas7bdat", .data = "not a SAS data set" });
    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.fmt.allocPrint(a,
        "libname o '{s}'; data o.ok; x=1; run; endsas; proc datasets lib=o nolist; modify bad2; label x='never'; quit;", .{p1}), &log, std.testing.io));

    // 3. NOPRINT and CONTENTS OUT= must not parse a damaged file.
    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.fmt.allocPrint(a,
        "libname o '{s}'; proc datasets lib=o noprint; contents data=bad2; quit;", .{p1}), &log, std.testing.io));
    try std.testing.expectEqual(@as(u8, 2), try rcOfIo(a, &out, try std.fmt.allocPrint(a,
        "libname o '{s}'; proc datasets lib=o nolist; contents data=bad2 out=work.m; quit;", .{p1}), &log, std.testing.io));

    // 4. PROC DATASETS MODIFY on a readonly libref must fail loud.
    try std.testing.expectEqual(@as(u8, 1), try rcOfIo(a, &out, try std.fmt.allocPrint(a,
        "libname ro '{s}' access=readonly; proc datasets lib=ro nolist; modify t; label x='no'; quit;", .{p2}), &log, std.testing.io));
}

test "GH#123 adversarial cache eviction, encrypted delete reuse, deferred CHANGE unlink, and in-SQL DROP" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    defer resetRcSignals();
    const a = arena.allocator();
    var dir = std.testing.tmpDir(.{});
    defer dir.cleanup();
    const path = try dir.dir.realPathFileAlloc(std.testing.io, ".", a);
    const prefix = try std.fmt.allocPrint(a, "libname o '{s}'; ", .{path});
    var out: std.ArrayList(u8) = .empty;
    var log: []const u8 = "";

    // 1. In-SQL LIBNAME + DROP TABLE o.bad deletes damaged file cleanly.
    try dir.dir.writeFile(std.testing.io, .{ .sub_path = "bad.sas7bdat", .data = "not a SAS data set" });
    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.fmt.allocPrint(a,
        "proc sql; libname o '{s}'; drop table o.bad; quit;", .{path}), &log, std.testing.io));
    try std.testing.expectError(error.FileNotFound, dir.dir.access(std.testing.io, "bad.sas7bdat", .{}));

    // 2. PROC SQL DROP TABLE on disk-only OPEN()ed member evicts OPEN cache.
    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ prefix,
        "data o.t; x=42; run;" }), &log, std.testing.io));
    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ prefix,
        "data _null_; call symputx('m','o.t'); run;" ++
            "data _null_; d=open(\"&m\"); rc=close(d); run;" ++
            "proc sql; drop table &m; quit;" ++
            "data _null_; e=exist(\"&m\"); d=open(\"&m\"); put e= d=; if d>0 then rc=close(d); run;" }), &log, std.testing.io));
    try std.testing.expect(std.mem.indexOf(u8, log, "e=0 d=0") != null);

    // 3. Deleting an encrypted member clears loaded_encrypted so name can be reused.
    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ prefix,
        "data o.enc(encrypt=aes encryptkey='test-key-123'); x=1; run;" ++
            "proc delete data=o.enc; run;" ++
            "data work.a; x=2; run;" ++
            "proc append base=o.enc data=work.a; run;" }), &log, std.testing.io));

    // 4. PROC DATASETS CHANGE defers disk unlink so an early LexError cannot lose o.a.
    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ prefix,
        "data o.keepme; x=77; run;" }), &log, std.testing.io));
    _ = try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ prefix,
        "proc datasets lib=o nolist; change keepme=renamed; quit;\ndata bad; s='unterminated" }), &log, std.testing.io);
    // keepme.sas7bdat must still exist on disk because writeLibOutputs never ran.
    try dir.dir.access(std.testing.io, "keepme.sas7bdat", .{});

    // 5. PROC CONTENTS OUT=o._all_ must not scan damaged files in o.
    try dir.dir.writeFile(std.testing.io, .{ .sub_path = "bad3.sas7bdat", .data = "not a SAS data set" });
    try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ prefix,
        "data a; x=1; run; proc contents data=a out=o._all_; run;" }), &log, std.testing.io));
}

test "GH#123 Round-4 two-run disk tests: CHANGE + rebind, readers, COPY, _ALL_ _LAST_, and follow-up matrix" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    defer resetRcSignals();
    const a = arena.allocator();
    const io_ = std.testing.io;
    var out: std.ArrayList(u8) = .empty;
    var log: []const u8 = "";

    // Case 1: CHANGE a=b followed by LIBNAME o "alt" rebind must flush b to lib,
    // unlink lib/a, and leave alt/b (88) and alt/a (99) untouched.
    {
        var libd = std.testing.tmpDir(.{});
        defer libd.cleanup();
        var altd = std.testing.tmpDir(.{});
        defer altd.cleanup();
        const lp = try libd.dir.realPathFileAlloc(io_, ".", a);
        const ap = try altd.dir.realPathFileAlloc(io_, ".", a);
        // Seed
        try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.fmt.allocPrint(a,
            "libname o '{s}'; libname p '{s}'; data o.a; do k=3,1,2; output; end; run; data p.b; k=88; run; data p.a; k=99; run;", .{ lp, ap }), &log, io_));
        // Run 1: CHANGE + rebind + alias read after rebind
        try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.fmt.allocPrint(a,
            "libname o '{s}'; libname o2 '{s}/'; libname p '{s}'; proc datasets lib=o nolist; change a=b; quit; libname o '{s}'; proc print data=o2.b noobs; run; proc print data=o.b noobs; run;", .{ lp, lp, ap, ap }), &log, io_));
        try std.testing.expect(std.mem.indexOf(u8, out.items, "3") != null);
        try std.testing.expect(std.mem.indexOf(u8, out.items, "88") != null);
        // Disk state check
        try libd.dir.access(io_, "b.sas7bdat", .{});
        try std.testing.expectError(error.FileNotFound, libd.dir.access(io_, "a.sas7bdat", .{}));
        try altd.dir.access(io_, "b.sas7bdat", .{});
        try altd.dir.access(io_, "a.sas7bdat", .{});
        // Run 2: fresh read from disk
        try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.fmt.allocPrint(a,
            "libname o '{s}'; libname p '{s}'; data _null_; set o.b; put 'OB=' k; run; data _null_; set p.b; put 'PB=' k; run; data _null_; set p.a; put 'PA=' k; run;", .{ lp, ap }), &log, io_));
        try std.testing.expect(std.mem.indexOf(u8, log, "OB=3") != null);
        try std.testing.expect(std.mem.indexOf(u8, log, "OB=1") != null);
        try std.testing.expect(std.mem.indexOf(u8, log, "OB=2") != null);
        try std.testing.expect(std.mem.indexOf(u8, log, "PB=88") != null);
        try std.testing.expect(std.mem.indexOf(u8, log, "PA=99") != null);
        try std.testing.expect(std.mem.indexOf(u8, log, "PB=3") == null);
    }

    // Case 1b: CHANGE a=b followed by LIBNAME o "lib" access=readonly flushes before flipping readonly.
    {
        var libd = std.testing.tmpDir(.{});
        defer libd.cleanup();
        const lp = try libd.dir.realPathFileAlloc(io_, ".", a);
        try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.fmt.allocPrint(a,
            "libname o '{s}'; data o.a; k=42; run;", .{lp}), &log, io_));
        try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.fmt.allocPrint(a,
            "libname o '{s}'; proc datasets lib=o nolist; change a=b; quit; libname o '{s}' access=readonly;", .{ lp, lp }), &log, io_));
        try libd.dir.access(io_, "b.sas7bdat", .{});
        try std.testing.expectError(error.FileNotFound, libd.dir.access(io_, "a.sas7bdat", .{}));
        try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.fmt.allocPrint(a,
            "libname o '{s}'; data _null_; set o.b; put 'RO=' k; run;", .{lp}), &log, io_));
        try std.testing.expect(std.mem.indexOf(u8, log, "RO=42") != null);
    }

    // Case 2a & 2b & 2c: CHANGE a=b + CONTENTS _ALL_ + alias o2.a + OPEN cache + dictionary.tables/members.
    {
        var libd = std.testing.tmpDir(.{});
        defer libd.cleanup();
        const lp = try libd.dir.realPathFileAlloc(io_, ".", a);
        try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.fmt.allocPrint(a,
            "libname o '{s}'; data o.a; do k=3,1,2; output; end; run;", .{lp}), &log, io_));
        // 2a + 2c: EXIST before/after CONTENTS _ALL_, dictionary.tables, dictionary.members
        try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.fmt.allocPrint(a,
            "libname o '{s}'; libname o2 '{s}/';" ++
                "%let d0=%sysfunc(open(o2.a)); %let c0=%sysfunc(close(&d0));" ++
                "proc datasets lib=o nolist; change a=b; quit;" ++
                "data _null_; e=exist('o.a'); e2=exist('o2.a'); d2=open('o2.a'); put 'BEFORE=' e e2 d2; run;" ++
                "proc contents data=o._all_ short; run;" ++
                "data _null_; e=exist('o.a'); put 'AFTER=' e; run;" ++
                "proc sql noprint; select memname into :vt separated by ',' from dictionary.tables where libname='O';" ++
                "select memname into :vm separated by ',' from dictionary.members where libname='O'; quit;" ++
                "%put VT=&vt VM=&vm;", .{ lp, lp }), &log, io_));
        try std.testing.expect(std.mem.indexOf(u8, log, "BEFORE=0 0 0") != null);
        try std.testing.expect(std.mem.indexOf(u8, log, "AFTER=0") != null);
        try std.testing.expect(std.mem.indexOf(u8, log, "VT=B VM=B") != null);
        try libd.dir.access(io_, "b.sas7bdat", .{});
        try std.testing.expectError(error.FileNotFound, libd.dir.access(io_, "a.sas7bdat", .{}));
        // 2b: Alias read o2.a after CHANGE a=b must fail does-not-exist and still leave only b on disk.
        var libd2 = std.testing.tmpDir(.{});
        defer libd2.cleanup();
        const lp2 = try libd2.dir.realPathFileAlloc(io_, ".", a);
        try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.fmt.allocPrint(a,
            "libname o '{s}'; data o.a; do k=3,1,2; output; end; run;", .{lp2}), &log, io_));
        try std.testing.expectEqual(@as(u8, 1), try rcOfIo(a, &out, try std.fmt.allocPrint(a,
            "libname o '{s}'; libname o2 '{s}/'; proc datasets lib=o nolist; change a=b; quit; proc print data=o2.a; run;", .{ lp2, lp2 }), &log, io_));
        try std.testing.expect(std.mem.indexOf(u8, log, "PROC PRINT with no dataset") != null);
        try std.testing.expectEqual(@as(usize, 0), out.items.len);
        try libd2.dir.access(io_, "b.sas7bdat", .{});
        try std.testing.expectError(error.FileNotFound, libd2.dir.access(io_, "a.sas7bdat", .{}));
    }

    // Case 3: CHANGE a=b + PROC COPY in=p out=o; select a; preserves both o.b (3,1,2) and o.a (99).
    {
        var libd = std.testing.tmpDir(.{});
        defer libd.cleanup();
        var altd = std.testing.tmpDir(.{});
        defer altd.cleanup();
        const lp = try libd.dir.realPathFileAlloc(io_, ".", a);
        const ap = try altd.dir.realPathFileAlloc(io_, ".", a);
        try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.fmt.allocPrint(a,
            "libname o '{s}'; libname p '{s}'; data o.a; do k=3,1,2; output; end; run; data p.a; k=99; run;", .{ lp, ap }), &log, io_));
        try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.fmt.allocPrint(a,
            "libname o '{s}'; libname p '{s}'; proc datasets lib=o nolist; change a=b; quit; proc copy in=p out=o; select a; run;", .{ lp, ap }), &log, io_));
        try libd.dir.access(io_, "a.sas7bdat", .{});
        try libd.dir.access(io_, "b.sas7bdat", .{});
        try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.fmt.allocPrint(a,
            "libname o '{s}'; data _null_; set o.a; put 'OA=' k; run; data _null_; set o.b; put 'OB=' k; run;", .{lp}), &log, io_));
        try std.testing.expect(std.mem.indexOf(u8, log, "OA=99") != null);
        try std.testing.expect(std.mem.indexOf(u8, log, "OB=3") != null);
    }

    // Case 4: PROC CONTENTS data=o._all_ short; run; proc sort; by k; run; errors _last_ and leaves o.a unsorted.
    {
        var libd = std.testing.tmpDir(.{});
        defer libd.cleanup();
        const lp = try libd.dir.realPathFileAlloc(io_, ".", a);
        try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.fmt.allocPrint(a,
            "libname o '{s}'; data o.a; do k=3,1,2; output; end; run;", .{lp}), &log, io_));
        try std.testing.expectEqual(@as(u8, 1), try rcOfIo(a, &out, try std.fmt.allocPrint(a,
            "libname o '{s}'; proc contents data=o._all_ short; run; proc sort; by k; run;", .{lp}), &log, io_));
        try std.testing.expect(std.mem.indexOf(u8, log, "File _last_ does not exist") != null);
        try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.fmt.allocPrint(a,
            "libname o '{s}'; data _null_; set o.a; length s $20; retain s ''; s=catx(',',s,k); if _n_=3 then put 'ORD=' s; run;", .{lp}), &log, io_));
        try std.testing.expect(std.mem.indexOf(u8, log, "ORD=3,1,2") != null);
    }

    // Follow-up matrix: chained CHANGE, swap-back, reuse old name, DELETE target, DELETE old, KILL, APPEND, ENDSAS, ABORT.
    {
        var d = std.testing.tmpDir(.{});
        defer d.cleanup();
        const lp = try d.dir.realPathFileAlloc(io_, ".", a);
        const pfx = try std.fmt.allocPrint(a, "libname o '{s}'; ", .{lp});

        // Chained CHANGE a=b; CHANGE b=c;
        try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ pfx, "data o.a; k=11; run;" }), &log, io_));
        try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ pfx, "proc datasets lib=o nolist; change a=b; change b=c; quit;" }), &log, io_));
        try d.dir.access(io_, "c.sas7bdat", .{});
        try std.testing.expectError(error.FileNotFound, d.dir.access(io_, "a.sas7bdat", .{}));
        try std.testing.expectError(error.FileNotFound, d.dir.access(io_, "b.sas7bdat", .{}));
        try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ pfx, "data _null_; set o.c; put 'C=' k; run;" }), &log, io_));
        try std.testing.expect(std.mem.indexOf(u8, log, "C=11") != null);

        // CHANGE c=d; DELETE d; must remove both d and old c from disk!
        try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ pfx, "proc datasets lib=o nolist; change c=d; delete d; quit;" }), &log, io_));
        try std.testing.expectError(error.FileNotFound, d.dir.access(io_, "c.sas7bdat", .{}));
        try std.testing.expectError(error.FileNotFound, d.dir.access(io_, "d.sas7bdat", .{}));

        // CHANGE a=b; CHANGE c=a; (reuse old name via second CHANGE)
        try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ pfx, "data o.a; k=1; run; data o.c; k=3; run;" }), &log, io_));
        try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ pfx, "proc datasets lib=o nolist; change a=b; change c=a; quit;" }), &log, io_));
        try d.dir.access(io_, "a.sas7bdat", .{});
        try d.dir.access(io_, "b.sas7bdat", .{});
        try std.testing.expectError(error.FileNotFound, d.dir.access(io_, "c.sas7bdat", .{}));
        try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ pfx, "data _null_; set o.a; put 'A=' k; run; data _null_; set o.b; put 'B=' k; run;" }), &log, io_));
        try std.testing.expect(std.mem.indexOf(u8, log, "A=3") != null);
        try std.testing.expect(std.mem.indexOf(u8, log, "B=1") != null);

        // CHANGE b=z; DELETE b; (deleting old name must note not-found and keep z on disk)
        try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ pfx, "proc datasets lib=o nolist; change b=z; delete b; quit;" }), &log, io_));
        try std.testing.expect(std.mem.indexOf(u8, log, "was not found") != null);
        try d.dir.access(io_, "z.sas7bdat", .{});
        try std.testing.expectError(error.FileNotFound, d.dir.access(io_, "b.sas7bdat", .{}));

        // CHANGE z=q; PROC APPEND base=o.z data=work.x; keeps both q (1) and new z (55).
        try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ pfx, "proc datasets lib=o nolist; change z=q; quit; data work.x; k=55; run; proc append base=o.z data=work.x; run;" }), &log, io_));
        try d.dir.access(io_, "q.sas7bdat", .{});
        try d.dir.access(io_, "z.sas7bdat", .{});
        try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ pfx, "data _null_; set o.q; put 'Q=' k; run; data _null_; set o.z; put 'Z=' k; run;" }), &log, io_));
        try std.testing.expect(std.mem.indexOf(u8, log, "Q=1") != null);
        try std.testing.expect(std.mem.indexOf(u8, log, "Z=55") != null);

        // CHANGE q=r; KILL; clears everything including suppressed q, and recreating o.q works.
        try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ pfx, "proc datasets lib=o nolist; change q=r; quit; proc datasets lib=o kill nolist; quit; data o.q; k=99; run;" }), &log, io_));
        try d.dir.access(io_, "q.sas7bdat", .{});
        try std.testing.expectError(error.FileNotFound, d.dir.access(io_, "r.sas7bdat", .{}));
        try std.testing.expectError(error.FileNotFound, d.dir.access(io_, "a.sas7bdat", .{}));
        try std.testing.expectError(error.FileNotFound, d.dir.access(io_, "z.sas7bdat", .{}));

        // CHANGE q=w; ENDSAS; persists w and unlinks q; CHANGE w=v; ABORT ABEND 3;
        // still flushes the completed prior CHANGE (v persists with k=99, w unlinked).
        try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ pfx, "proc datasets lib=o nolist; change q=w; quit; endsas;" }), &log, io_));
        try d.dir.access(io_, "w.sas7bdat", .{});
        try std.testing.expectError(error.FileNotFound, d.dir.access(io_, "q.sas7bdat", .{}));

        try std.testing.expectEqual(@as(u8, 3), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ pfx, "proc datasets lib=o nolist; change w=v; quit; data _null_; abort abend 3; run;" }), &log, io_));
        try d.dir.access(io_, "v.sas7bdat", .{});
        try std.testing.expectError(error.FileNotFound, d.dir.access(io_, "w.sas7bdat", .{}));
        try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ pfx, "data _null_; set o.v; put 'V=' k; run;" }), &log, io_));
        try std.testing.expect(std.mem.indexOf(u8, log, "V=99") != null);
    }
}

test "GH#123 OPEN->replace->CLOSE loop sweeps deferred_frees at step end without REG/GLM" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var lib = sas.exec.Library.init(a);
    lib.backing = std.testing.allocator;
    defer lib.deinit();
    sas.dsfns.resetPerRun();
    defer sas.dsfns.resetPerRun();
    sas.dsfns.bind(&lib);

    const init_ds = try lib.createDataset("big");
    _ = try init_ds.addColumn("x", .num);
    try init_ds.appendRow(&.{.{ .num = 0 }});
    try lib.put("big", init_ds);

    // Repeat 25 times: OPEN(big) -> replace big while cursor is open -> CLOSE -> endStep.
    // deferredFreeCount must be 1 while open and 0 right after CLOSE's step ends.
    for (1..26) |iter| {
        const dsid = sas.dsfns.open("big");
        try std.testing.expect(dsid > 0);
        lib.beginStep();
        const next_ds = try lib.createDataset("big");
        _ = try next_ds.addColumn("x", .num);
        try next_ds.appendRow(&.{.{ .num = @floatFromInt(iter) }});
        try lib.put("big", next_ds);
        lib.endStep();
        try std.testing.expectEqual(@as(usize, 1), lib.deferredFreeCount());

        lib.beginStep();
        try std.testing.expectEqual(@as(f64, 0), sas.dsfns.close(dsid));
        lib.endStep();
        try std.testing.expectEqual(@as(usize, 0), lib.deferredFreeCount());
    }
}

test "GH#123 Round-4 auditor edge cases: swap-back, 3-way cycle, dirty rebind, alias DELETE/COPY/APPEND, 0-col, path norm" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    defer resetRcSignals();
    const a = arena.allocator();
    const io_ = std.testing.io;
    var out: std.ArrayList(u8) = .empty;
    var log: []const u8 = "";

    // 1. Swap-back + rename (`CHANGE a=b; CHANGE b=a; CHANGE a=c;`) and 3-way cycle + rename/delete.
    {
        var d = std.testing.tmpDir(.{});
        defer d.cleanup();
        const lp = try d.dir.realPathFileAlloc(io_, ".", a);
        const pfx = try std.fmt.allocPrint(a, "libname o '{s}'; ", .{lp});
        try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ pfx, "data o.a; k=1; run;" }), &log, io_));
        try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ pfx, "proc datasets lib=o nolist; change a=b; change b=a; change a=c; quit;" }), &log, io_));
        try d.dir.access(io_, "c.sas7bdat", .{});
        try std.testing.expectError(error.FileNotFound, d.dir.access(io_, "a.sas7bdat", .{}));
        try std.testing.expectError(error.FileNotFound, d.dir.access(io_, "b.sas7bdat", .{}));

        // 3-way swap + rename (`a->tmp, b->a, tmp->b, b->c`): leaves a (old b=2) and c (old a=1), no b/tmp.
        try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ pfx, "proc datasets lib=o kill nolist; quit; data o.a; k=1; run; data o.b; k=2; run;" }), &log, io_));
        try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ pfx, "proc datasets lib=o nolist; change a=tmp; change b=a; change tmp=b; change b=c; quit;" }), &log, io_));
        try d.dir.access(io_, "a.sas7bdat", .{});
        try d.dir.access(io_, "c.sas7bdat", .{});
        try std.testing.expectError(error.FileNotFound, d.dir.access(io_, "b.sas7bdat", .{}));
        try std.testing.expectError(error.FileNotFound, d.dir.access(io_, "tmp.sas7bdat", .{}));
        try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ pfx, "data _null_; set o.a; put 'A=' k; run; data _null_; set o.c; put 'C=' k; run;" }), &log, io_));
        try std.testing.expect(std.mem.indexOf(u8, log, "A=2") != null);
        try std.testing.expect(std.mem.indexOf(u8, log, "C=1") != null);

        // 3-way swap + DELETE a: leaves only b (old a=1), no a.
        try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ pfx, "proc datasets lib=o kill nolist; quit; data o.a; k=1; run; data o.b; k=2; run;" }), &log, io_));
        try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ pfx, "proc datasets lib=o nolist; change a=tmp; change b=a; change tmp=b; delete a; quit;" }), &log, io_));
        try d.dir.access(io_, "b.sas7bdat", .{});
        try std.testing.expectError(error.FileNotFound, d.dir.access(io_, "a.sas7bdat", .{}));
        try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.mem.concat(a, u8, &.{ pfx, "data _null_; set o.b; put 'B=' k; run;" }), &log, io_));
        try std.testing.expect(std.mem.indexOf(u8, log, "B=1") != null);
    }

    // 2. CHANGE a=b + recreate o.a (k=5) + LIBNAME o 'alt': flushes BOTH b (1) and a (5) to lib, leaves alt/a (99) untouched.
    {
        var libd = std.testing.tmpDir(.{});
        defer libd.cleanup();
        var altd = std.testing.tmpDir(.{});
        defer altd.cleanup();
        const lp = try libd.dir.realPathFileAlloc(io_, ".", a);
        const ap = try altd.dir.realPathFileAlloc(io_, ".", a);
        try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.fmt.allocPrint(a,
            "libname o '{s}'; libname p '{s}'; data o.a; k=1; run; data p.a; k=99; run;", .{ lp, ap }), &log, io_));
        try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.fmt.allocPrint(a,
            "libname o '{s}'; proc datasets lib=o nolist; change a=b; quit; data o.a; k=5; run; libname o '{s}';", .{ lp, ap }), &log, io_));
        try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.fmt.allocPrint(a,
            "libname o '{s}'; libname p '{s}'; data _null_; set o.a; put 'OA=' k; run; data _null_; set o.b; put 'OB=' k; run; data _null_; set p.a; put 'PA=' k; run;", .{ lp, ap }), &log, io_));
        try std.testing.expect(std.mem.indexOf(u8, log, "OA=5") != null);
        try std.testing.expect(std.mem.indexOf(u8, log, "OB=1") != null);
        try std.testing.expect(std.mem.indexOf(u8, log, "PA=99") != null);
    }

    // 3. Alias libref DELETE / DROP TABLE / DELETE pfx: / KILL / APPEND / path normalization (`//`, `/./`).
    {
        var d = std.testing.tmpDir(.{});
        defer d.cleanup();
        const lp = try d.dir.realPathFileAlloc(io_, ".", a);
        // Alias DELETE b after CHANGE a=b removes both b and lib/a without spurious not-found.
        try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.fmt.allocPrint(a,
            "libname o '{s}'; data o.a; k=1; run;", .{lp}), &log, io_));
        try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.fmt.allocPrint(a,
            "libname o '{s}'; libname o2 '{s}/./'; proc datasets lib=o nolist; change a=b; quit; proc datasets lib=o2 nolist; delete b; quit;", .{ lp, lp }), &log, io_));
        try std.testing.expect(std.mem.indexOf(u8, log, "was not found") == null);
        try std.testing.expectError(error.FileNotFound, d.dir.access(io_, "a.sas7bdat", .{}));
        try std.testing.expectError(error.FileNotFound, d.dir.access(io_, "b.sas7bdat", .{}));

        // Alias KILL after CHANGE a=b removes o.b from memory too so nothing is written back.
        try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.fmt.allocPrint(a,
            "libname o '{s}'; data o.a; k=1; run;", .{lp}), &log, io_));
        try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.fmt.allocPrint(a,
            "libname o '{s}'; libname o2 '{s}//'; proc datasets lib=o nolist; change a=b; quit; proc datasets lib=o2 kill nolist; quit;", .{ lp, lp }), &log, io_));
        try std.testing.expectError(error.FileNotFound, d.dir.access(io_, "a.sas7bdat", .{}));
        try std.testing.expectError(error.FileNotFound, d.dir.access(io_, "b.sas7bdat", .{}));

        // Alias APPEND base=o2.b after CHANGE a=b appends to o.b (keeps k=1 and k=55).
        try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.fmt.allocPrint(a,
            "libname o '{s}'; data o.a; k=1; run;", .{lp}), &log, io_));
        try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.fmt.allocPrint(a,
            "libname o '{s}'; libname o2 '{s}//.'; proc datasets lib=o nolist; change a=b; quit; data work.x; k=55; run; proc append base=o2.b data=work.x; run;", .{ lp, lp }), &log, io_));
        try std.testing.expectError(error.FileNotFound, d.dir.access(io_, "a.sas7bdat", .{}));
        try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.fmt.allocPrint(a,
            "libname o '{s}'; data _null_; set o.b end=e; retain s 0; s+k; if e then put 'N=' _n_ 'S=' s; run;", .{lp}), &log, io_));
        try std.testing.expect(std.mem.indexOf(u8, log, "N=2 S=56") != null);
    }

    // 4. PROC COPY in=p out=o; select b; after CHANGE a=b evicts stale o.b and unlinks lib/a.
    {
        var libd = std.testing.tmpDir(.{});
        defer libd.cleanup();
        var altd = std.testing.tmpDir(.{});
        defer altd.cleanup();
        const lp = try libd.dir.realPathFileAlloc(io_, ".", a);
        const ap = try altd.dir.realPathFileAlloc(io_, ".", a);
        try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.fmt.allocPrint(a,
            "libname o '{s}'; libname p '{s}'; data o.a; k=1; run; data p.b; k=88; run;", .{ lp, ap }), &log, io_));
        try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.fmt.allocPrint(a,
            "libname o '{s}'; libname p '{s}'; proc datasets lib=o nolist; change a=b; quit; proc copy in=p out=o; select b; run; data _null_; set o.b; put 'LIVE=' k; run;", .{ lp, ap }), &log, io_));
        try std.testing.expect(std.mem.indexOf(u8, log, "LIVE=88") != null);
        try std.testing.expectError(error.FileNotFound, libd.dir.access(io_, "a.sas7bdat", .{}));
        try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.fmt.allocPrint(a,
            "libname o '{s}'; data _null_; set o.b; put 'DISK=' k; run;", .{lp}), &log, io_));
        try std.testing.expect(std.mem.indexOf(u8, log, "DISK=88") != null);
    }

    // 5. Recreating o.a as a 0-column dataset after CHANGE a=b refuses to write o.a and still unlinks stale lib/a.
    {
        var d = std.testing.tmpDir(.{});
        defer d.cleanup();
        const lp = try d.dir.realPathFileAlloc(io_, ".", a);
        try std.testing.expectEqual(@as(u8, 0), try rcOfIo(a, &out, try std.fmt.allocPrint(a,
            "libname o '{s}'; data o.a; k=1; run;", .{lp}), &log, io_));
        try std.testing.expectEqual(@as(u8, 2), try rcOfIo(a, &out, try std.fmt.allocPrint(a,
            "libname o '{s}'; proc datasets lib=o nolist; change a=b; quit; data o.a; run;", .{lp}), &log, io_));
        try d.dir.access(io_, "b.sas7bdat", .{});
        try std.testing.expectError(error.FileNotFound, d.dir.access(io_, "a.sas7bdat", .{}));
    }
}
