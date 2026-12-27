//! Diagnostics — line-tagged messages collected across lex/parse/exec, plus
//! the shared error set every stage returns. Matches the lexer's Error style:
//! a tiny error set for control flow (callers `try`), while the human-readable
//! detail lives here so the CLI can print a SAS-style log at the end.
//!
//! Arena-backed: the arena owns every message string, so callers may `report`
//! with a transient stack buffer and forget about it.

const std = @import("std");

/// What went wrong, at the type level. Stages return these; the accompanying
/// `Diagnostics` holds the readable text. Mirrors the lexer's error set —
/// grow it as stages land, don't invent per-call error types.
pub const Error = error{
    LexError,
    ParseError,
    ExecError,
    OutOfMemory,
};

/// SAS log levels. `err` maps to SAS "ERROR:", `warn` to "WARNING:",
/// `note` to "NOTE:".
pub const Severity = enum {
    note,
    warning,
    err,

    /// The SAS log prefix for this level.
    pub fn tag(self: Severity) []const u8 {
        return switch (self) {
            .note => "NOTE",
            .warning => "WARNING",
            .err => "ERROR",
        };
    }
};

pub const Diagnostic = struct {
    severity: Severity,
    /// 1-based source line; 0 means "no line" (rendered without a location).
    line: usize,
    /// Arena-owned message text.
    message: []const u8,
    plain: bool = false,
    /// A RECOVERABLE error: loud in the log and counts toward hasErrors()/
    /// exit code, but does NOT trigger step-skipping syntax-check mode
    /// (BUG-errhalt is about STEP errors). Two species: a macro-language
    /// error confined to the failing macro (real SAS: "the macro will stop
    /// executing" — a macro error must not silently kill independent later
    /// steps; that took the study meter 26/27 → 0/27), and an rc-by-design
    /// condition whose method returns a documented return code the caller
    /// inspects (SEV-rcbydesignerr — see Diagnostics.rcErr).
    recoverable: bool = false,
    /// GH#17 ISS-macrolinemap: this `line` is in POST-EXPANSION coordinates of a
    /// macro-generated token stream, NOT a source line — so `render` marks it
    /// `(expanded L86)` and no reader (or a line-map harness) mistakes it
    /// for a line in a source/macro file. Set from `Diagnostics.expansion_space`.
    expanded: bool = false,
};

/// Collects diagnostics into an arena. One per interpreter run.
pub const Diagnostics = struct {
    arena: std.mem.Allocator,
    list: std.ArrayList(Diagnostic),
    /// GH#17 ISS-macrolinemap: true once the run is executing macro-EXPANDED text,
    /// so every `line` recorded is a post-expansion offset, not a source line. main
    /// sets it when `macro.expand` actually transformed the source (a no-op macro
    /// pass keeps it false → plain syntax errors still report their real source line).
    /// Every diagnostic recorded while set is flagged `expanded` so `render` marks it.
    /// ponytail: run-global flag, not a true source→line map — the honest cheap fix
    /// (mark, don't mislead). Upgrade path: thread an offset→source-line map through
    /// macro.zig so the reported line is the ORIGINAL source line; heavy, do it only
    /// if a study actually needs exact macro line numbers, not just "not a lie".
    expansion_space: bool = false,
    /// Set while CALL EXECUTE's queued text runs: its token lines and columns
    /// count from the start of the generated fragment, not the program, so
    /// a NOTE that prints a source place leaves it out (NOTE-fnargnoteposition).
    generated_text: bool = false,
    /// F7: `options nonotes;` suppresses log NOTEs; `options notes;` re-enables.
    /// Set by main's OPTIONS branch — `report` drops `.note` diagnostics while set
    /// (warnings/errors always record). Production clinical runs rely on NONOTES.
    suppress_notes: bool = false,
    /// GH#3 ISS-steperrhalt: `options nosyntaxcheck;` opts OUT of the post-step-
    /// error stop-all for the rest of the run (main's syntax-check gate,
    /// BUG-errhalt); `options syntaxcheck;` re-arms it. Default ON: opensas
    /// models BATCH SAS, whose documented behavior after a step error skips every
    /// later step (Language Reference: Concepts pp.170/177-178 make error-stop
    /// mode-dependent — the reporter's SAS Studio observation is the NON-batch
    /// half), and the stop-all is the project's clinical fail-loud safety
    /// property (CLIN-failloud). Set by main's OPTIONS branch exactly like
    /// suppress_notes; read by main's runExpanded gate (D-024).
    syntax_check: bool = true,
    /// How many entries `takePending` has already handed to the log.
    taken: usize = 0,
    /// The running DATA step's PUT-to-log buffer, and how much of it is already
    /// in `list`. Finished lines move over before anything else is recorded, so
    /// PUT text and messages keep the order they happened in.
    put_log: ?*const std.ArrayList(u8) = null,
    put_done: usize = 0,
    /// Documented warning conditions can require rc 1 without becoming errors
    /// or stopping subsequent steps. Ordinary warnings retain their old status.
    warning_status: bool = false,
    /// D-035: while main runs a step, a missing default graph waits here. SAS
    /// draws nothing in a step it stops for an error, so only a step that ends
    /// without one reports its missing graphs (`endStepGraphs`). Off, the
    /// warning is immediate (a procedure called directly, as tests do).
    defer_graphs: bool = false,
    pending_graphs: std.ArrayList(PendingGraph) = .empty,
    const PendingGraph = struct { line: usize, text: []const u8 };

    /// D-035: a default graph was not drawn. WARNING, and the run exits 2.
    pub fn missingGraph(self: *Diagnostics, line: usize, comptime fmt: []const u8, args: anytype) error{OutOfMemory}!void {
        if (self.defer_graphs) return self.pending_graphs.append(self.arena, .{ .line = line, .text = try std.fmt.allocPrint(self.arena, fmt, args) });
        markMissingGraph();
        try self.warn(line, fmt, args);
    }

    /// End of the step main ran: report its missing graphs, or drop them when
    /// the step `failed` (a user error: exit 1, not 2).
    pub fn endStepGraphs(self: *Diagnostics, failed: bool) error{OutOfMemory}!void {
        self.defer_graphs = false;
        defer self.pending_graphs.clearRetainingCapacity();
        if (failed) return;
        for (self.pending_graphs.items) |graph| {
            markMissingGraph();
            try self.warn(graph.line, "{s}", .{graph.text});
        }
    }

    pub fn init(arena: std.mem.Allocator) Diagnostics {
        return .{ .arena = arena, .list = .empty };
    }

    /// Record a diagnostic; `fmt`/`args` are `std.fmt`-formatted into the arena.
    /// Returns only OutOfMemory — recording a problem is not itself the failure.
    pub fn report(
        self: *Diagnostics,
        severity: Severity,
        line: usize,
        comptime fmt: []const u8,
        args: anytype,
    ) error{OutOfMemory}!void {
        if (severity == .note and self.suppress_notes) return; // F7: OPTIONS NONOTES
        try self.drainPut();
        const message = try std.fmt.allocPrint(self.arena, fmt, args);
        try self.list.append(self.arena, .{
            .severity = severity,
            .line = line,
            .message = message,
            .expanded = self.expansion_space,
        });
    }

    /// Record an error and hand back the matching `Error` so callers can
    /// `return diags.fail(error.ParseError, line, "...", .{})` in one line.
    pub fn fail(
        self: *Diagnostics,
        comptime e: Error,
        line: usize,
        comptime fmt: []const u8,
        args: anytype,
    ) Error {
        self.report(.err, line, fmt, args) catch return error.OutOfMemory;
        return e;
    }

    /// SAS numbers some syntax errors and prints their code before the colon.
    pub fn numberedError(self: *Diagnostics, code: []const u8, message: []const u8) error{OutOfMemory}!void {
        try self.report(.err, 0, "ERROR {s}: {s}", .{ code, message });
        self.list.items[self.list.items.len - 1].plain = true;
    }

    /// Record a macro-scoped ERROR: loud in the log and non-zero exit, but
    /// exempt from syntax-check step-skipping (see Diagnostic.recoverable).
    pub fn macroErr(self: *Diagnostics, line: usize, comptime fmt: []const u8, args: anytype) error{OutOfMemory}!void {
        return self.recoverableErr(line, fmt, args);
    }

    /// Record an rc-by-design ERROR (SEV-rcbydesignerr): a condition whose
    /// method returns a documented return code the caller is expected to
    /// inspect. SAS 9.4 Component Objects: Reference gives every hash method
    /// the same contract — "A return code of zero indicates success; a
    /// nonzero value indicates failure. If you do not supply a return code
    /// variable for the method call and the method fails, then an appropriate
    /// error message is written to the log." (ADD printed p.24, FIND_NEXT
    /// p.53, OUTPUT p.73, REMOVE p.82; offset +11 per the volume's
    /// provenance header.) The log ERROR is SAS's own, so it stays an ERROR
    /// and still fails the exit code — but errhalt-skipping later steps
    /// would make the documented check-the-rc pattern useless (the D-014
    /// shape: legal SAS turned into a step-killer), so it is recoverable.
    pub fn rcErr(self: *Diagnostics, line: usize, comptime fmt: []const u8, args: anytype) error{OutOfMemory}!void {
        return self.recoverableErr(line, fmt, args);
    }

    /// Report an error that leaves the step and subsequent processing active.
    pub fn recoverableErr(self: *Diagnostics, line: usize, comptime fmt: []const u8, args: anytype) error{OutOfMemory}!void {
        try self.drainPut();
        const message = try std.fmt.allocPrint(self.arena, fmt, args);
        try self.list.append(self.arena, .{
            .severity = .err,
            .line = line,
            .message = message,
            .recoverable = true,
            .expanded = self.expansion_space,
        });
    }

    pub fn warnStatus(self: *Diagnostics, line: usize, comptime fmt: []const u8, args: anytype) error{OutOfMemory}!void {
        try self.warn(line, fmt, args);
        self.warning_status = true;
    }

    pub fn warn(self: *Diagnostics, line: usize, comptime fmt: []const u8, args: anytype) error{OutOfMemory}!void {
        return self.report(.warning, line, fmt, args);
    }

    pub fn note(self: *Diagnostics, line: usize, comptime fmt: []const u8, args: anytype) error{OutOfMemory}!void {
        return self.report(.note, line, fmt, args);
    }

    /// Macro tracing is plain log text, not a NOTE; NONOTES does not hide it.
    pub fn plainLine(self: *Diagnostics, line: []const u8) error{OutOfMemory}!void {
        try self.drainPut();
        try self.appendPlain(line);
    }

    fn appendPlain(self: *Diagnostics, line: []const u8) error{OutOfMemory}!void {
        try self.list.append(self.arena, .{
            .severity = .note,
            .line = 0,
            .message = try self.arena.dupe(u8, line),
            .plain = true,
        });
    }

    /// Take `buf` as the log that PUT writes to until `endPut`.
    pub fn beginPut(self: *Diagnostics, buf: *const std.ArrayList(u8)) void {
        self.put_log = buf;
        self.put_done = 0;
    }

    /// The step is over: record what is left, a line without its newline too.
    pub fn endPut(self: *Diagnostics) error{OutOfMemory}!void {
        const buf = self.put_log orelse return;
        defer self.put_log = null;
        try self.drainPut();
        if (buf.items.len > self.put_done) try self.appendPlain(buf.items[self.put_done..]);
    }

    /// Record the PUT lines finished since the last call.
    fn drainPut(self: *Diagnostics) error{OutOfMemory}!void {
        const buf = self.put_log orelse return;
        const nl = std.mem.lastIndexOfScalar(u8, buf.items, '\n') orelse return;
        if (nl < self.put_done) return;
        try self.appendPlain(buf.items[self.put_done..nl]);
        self.put_done = nl + 1;
    }

    pub fn count(self: *const Diagnostics) usize {
        return self.list.items.len;
    }

    /// Any ERROR recorded at or after `from` (a snapshot of `count`)? Decides
    /// MCOMPILENOTE's "with errors" wording (macro.zig's handleMacro): a compile
    /// that recorded its own ERROR — duplicate parameter, rejected %MACRO option
    /// list, %MEND mismatch — still "completed", just not cleanly (ch.20 p.454
    /// shows both wordings). Reads only, so a pure query.
    pub fn errSince(self: *const Diagnostics, from: usize) bool {
        var i = from;
        while (i < self.list.items.len) : (i += 1) {
            if (self.list.items[i].severity == .err) return true;
        }
        return false;
    }

    pub fn hasErrors(self: *const Diagnostics) bool {
        for (self.list.items) |d| {
            if (d.severity == .err) return true;
        }
        return false;
    }

    /// True only for STEP errors — the syntax-check-mode trigger (BUG-errhalt).
    /// Recoverable errors (recoverableErr) still fail the run's exit code via
    /// hasErrors() but do not poison later independent steps.
    pub fn hasStepErrors(self: *const Diagnostics) bool {
        for (self.list.items) |d| {
            if (d.severity == .err and !d.recoverable) return true;
        }
        return false;
    }

    /// GH#3 ISS-steperrhalt: mark every live step error as spent — it keeps its
    /// log line and its hasErrors()/exit-code weight, but it no longer reads as
    /// `hasStepErrors()`. main calls this BEFORE each step it runs under
    /// `options nosyntaxcheck;` (syntax_check == false): there the recorded step
    /// errors belong to EARLIER steps, and every "this step stopped" consumer —
    /// exec.zig's two DATA-step compile gates and commitOut's not-replaced rule —
    /// keys on hasStepErrors() believing main already skipped anything older
    /// ("hasStepErrors() is this step's alone", exec.zig). Leaving them armed
    /// would halt the innocent later step at compile and withhold its output —
    /// i.e. the option would change nothing observable. Spending restores the
    /// per-step invariant instead of special-casing each consumer. A NO-OP under
    /// the default: there the skip gate needs the errors armed to keep skipping.
    pub fn spendStepErrors(self: *Diagnostics) void {
        for (self.list.items) |*d| {
            if (d.severity == .err and !d.recoverable) d.recoverable = true;
        }
    }

    /// Mark the most recently recorded ERROR recoverable — used at the %SYSFUNC
    /// boundary (macro.zig's sysfuncDispatch), where a function's hard step
    /// error (BUG-badaritywrongtype: a wrong-arity call) must not poison later
    /// steps: real SAS logs "ERROR: The function ABS referenced by the %SYSFUNC
    /// or %QSYSFUNC macro function has too many arguments." and STILL executes
    /// the steps after it (oracle: a following `data _null_`
    /// step ran, rc 2). Same recoverable class as macroErr/rcErr, scoped to the
    /// LAST diagnostic so only this call's error is downgraded. Callers must
    /// not invoke it for OutOfMemory (which records no .err to downgrade).
    pub fn recoverLastErr(self: *Diagnostics) void {
        if (self.list.items.len == 0) return;
        const last = &self.list.items[self.list.items.len - 1];
        if (last.severity == .err) last.recoverable = true;
    }

    /// Render every diagnostic as a SAS-style log, one per line, into the arena.
    /// `ERROR(L12): message` when located, `ERROR: message` when line == 0.
    pub fn render(self: *const Diagnostics) error{OutOfMemory}![]const u8 {
        return self.renderFrom(0);
    }

    /// Render the entries no earlier call has returned. A real run writes %PUT
    /// and trace lines straight to the log, so what was recorded before such a
    /// line has to go out first; the end of the run takes the rest.
    pub fn takePending(self: *Diagnostics) error{OutOfMemory}![]const u8 {
        try self.drainPut();
        const text = try self.renderFrom(self.taken);
        self.taken = self.list.items.len;
        return text;
    }

    fn renderFrom(self: *const Diagnostics, from: usize) error{OutOfMemory}![]const u8 {
        var buf: std.ArrayList(u8) = .empty;
        for (self.list.items[from..]) |d| {
            if (d.plain) {
                try buf.print(self.arena, "{s}\n", .{d.message});
            } else if (d.line == 0) {
                try buf.print(self.arena, "{s}: {s}\n", .{ d.severity.tag(), d.message });
            } else if (d.expanded) {
                // GH#17: post-expansion offset, not a source line — say so, so the
                // number is never line-mapped into an innocent source/macro file.
                try buf.print(self.arena, "{s}(expanded L{d}): {s}\n", .{ d.severity.tag(), d.line, d.message });
            } else {
                try buf.print(self.arena, "{s}(L{d}): {s}\n", .{ d.severity.tag(), d.line, d.message });
            }
        }
        return buf.items;
    }
};

test "GAP-sysfuncmore: takePending returns each diagnostic once, in order" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var diags = Diagnostics.init(arena.allocator());
    try std.testing.expectEqualStrings("", try diags.takePending());
    try diags.report(.err, 0, "first", .{});
    try std.testing.expectEqualStrings("ERROR: first\n", try diags.takePending());
    try std.testing.expectEqualStrings("", try diags.takePending());
    try diags.warn(0, "second", .{});
    try std.testing.expectEqualStrings("WARNING: second\n", try diags.takePending());
    try std.testing.expectEqualStrings("ERROR: first\nWARNING: second\n", try diags.render());
}

// ── exit-code contract (D-009 / FLY-exitcodes) ───────────────────────────────
// A calling coding agent routes on the process exit code: 0 = clean; 1 =
// user-program error (their SAS is wrong — parse/exec/data errors → "fix your
// SAS"); 2 = opensas defect or gap (an UNSUPPORTED feature/PROC or an internal
// panic → "file an opensas issue"). A gap OUTRANKS a user error: an opensas
// defect is worth surfacing even when the program also has a bad statement.

/// Process-global "an opensas gap was hit this run" flag. Set by every
/// UNSUPPORTED path — main.failLoud and proc.unsupported — so `exitCode` can tell
/// an opensas defect (2) from the user's own error (1).
var g_gap: bool = false;
var g_missing_graph: bool = false;
pub fn markGap() void {
    g_gap = true;
}
/// D-035: a default graph was not drawn. It counts for the exit code but not
/// for `stepGapHit`, so it never changes what a step does.
pub fn markMissingGraph() void {
    g_missing_graph = true;
}
/// Any gap this run, for the exit code.
pub fn gapHit() bool {
    return g_gap or g_missing_graph;
}
/// A gap that stops or alters a step, for code that must tell a gap from a
/// user error.
pub fn stepGapHit() bool {
    return g_gap;
}
/// Clear the per-run gap flag (main calls it before each interpret; tests use it).
pub fn resetGap() void {
    g_gap = false;
    g_missing_graph = false;
}

/// The D-009 exit code from the two run signals: `gap` (any UNSUPPORTED/defect) →
/// 2, else `user_err` (any ERROR-level diagnostic from the user's program) → 1,
/// else 0. Pure so it is unit-tested without spawning a process (D-003).
pub fn exitCode(gap: bool, user_err: bool) u8 {
    if (gap) return 2;
    if (user_err) return 1;
    return 0;
}

test "D-035 a failed step drops its missing graphs, a finished one reports them" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var diags = Diagnostics.init(arena.allocator());
    resetGap();
    defer resetGap();
    diags.defer_graphs = true;
    try diags.missingGraph(3, "graph {s}", .{"a"});
    try std.testing.expect(!gapHit() and diags.count() == 0);
    try diags.endStepGraphs(true);
    try std.testing.expect(!gapHit() and diags.count() == 0 and !diags.defer_graphs);
    diags.defer_graphs = true;
    try diags.missingGraph(3, "graph {s}", .{"b"});
    try diags.endStepGraphs(false);
    try std.testing.expect(gapHit() and !stepGapHit());
    try std.testing.expectEqualStrings("WARNING(L3): graph b\n", try diags.render());
    resetGap();
    try diags.missingGraph(0, "graph c", .{});
    try std.testing.expect(gapHit() and diags.count() == 2);
}

test "D-009 exit-code contract: 0 clean / 1 user error / 2 opensas gap" {
    try std.testing.expectEqual(@as(u8, 0), exitCode(false, false));
    try std.testing.expectEqual(@as(u8, 1), exitCode(false, true)); // user's SAS is wrong
    try std.testing.expectEqual(@as(u8, 2), exitCode(true, false)); // opensas gap
    try std.testing.expectEqual(@as(u8, 2), exitCode(true, true)); // gap outranks user error
}

test "D-009: classify via the captured reporter, no spawn (D-003)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var diags = Diagnostics.init(arena.allocator());
    resetGap();

    // clean run → 0
    try std.testing.expectEqual(@as(u8, 0), exitCode(gapHit(), diags.hasErrors()));

    // a user-program parse error, reported through the captured diags → 1
    _ = diags.fail(error.ParseError, 3, "expected ';'", .{}) catch {};
    try std.testing.expectEqual(@as(u8, 1), exitCode(gapHit(), diags.hasErrors()));

    // an opensas UNSUPPORTED gap on top → 2 (outranks the user error)
    markGap();
    try std.testing.expectEqual(@as(u8, 2), exitCode(gapHit(), diags.hasErrors()));
    resetGap();
}

test "collect, query, render" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var diags = Diagnostics.init(a);
    try std.testing.expect(!diags.hasErrors());

    try diags.warn(3, "variable {s} is uninitialized", .{"AGE"});
    try diags.report(.err, 12, "unexpected token '{c}'", .{'@'});

    try std.testing.expectEqual(@as(usize, 2), diags.count());
    try std.testing.expect(diags.hasErrors());

    const out = try diags.render();
    try std.testing.expectEqualStrings(
        "WARNING(L3): variable AGE is uninitialized\n" ++
            "ERROR(L12): unexpected token '@'\n",
        out,
    );
}

test "macroErr fails the run but is not a step error" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    var diags = Diagnostics.init(arena.allocator());
    try diags.macroErr(0, "Apparent symbolic reference {s} not resolved.", .{"NB"});
    try std.testing.expect(diags.hasErrors()); // non-zero exit (fail loud)
    try std.testing.expect(!diags.hasStepErrors()); // no syntax-check poison

    // SEV-rcbydesignerr: an rc-by-design condition behaves identically.
    try diags.rcErr(0, "hash add: duplicate key (duplicate:'e')", .{});
    try std.testing.expect(diags.hasErrors());
    try std.testing.expect(!diags.hasStepErrors());

    try diags.report(.err, 5, "step error", .{});
    try std.testing.expect(diags.hasStepErrors());
}

test "fail records the error and returns it" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var diags = Diagnostics.init(a);
    const e = diags.fail(error.ParseError, 0, "missing semicolon", .{});
    try std.testing.expectError(error.ParseError, @as(Error!void, e));
    try std.testing.expect(diags.hasErrors());
    try std.testing.expectEqualStrings("ERROR: missing semicolon\n", try diags.render());
}

test "suppress_notes drops NOTEs but keeps warnings/errors (F7 OPTIONS NONOTES)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var diags = Diagnostics.init(arena.allocator());

    diags.suppress_notes = true; // OPTIONS NONOTES
    try diags.note(1, "variable ZZ is uninitialized", .{});
    try diags.warn(2, "kept warning", .{});
    try diags.report(.err, 3, "kept error", .{});
    try std.testing.expectEqual(@as(usize, 2), diags.count()); // note dropped

    diags.suppress_notes = false; // OPTIONS NOTES re-enables
    try diags.note(4, "now recorded", .{});
    try std.testing.expectEqual(@as(usize, 3), diags.count());
}

test "syntax_check defaults ON; spendStepErrors keeps the error loud, drops the poison (GH#3)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var diags = Diagnostics.init(arena.allocator());

    // The batch stop-all is the DEFAULT — nothing may flip it implicitly.
    try std.testing.expect(diags.syntax_check);

    try diags.report(.err, 5, "step error", .{}); // the failing step's ERROR
    try std.testing.expect(diags.hasErrors());
    try std.testing.expect(diags.hasStepErrors());

    // OPTIONS NOSYNTAXCHECK: main spends the stale error before the next step.
    diags.syntax_check = false;
    diags.spendStepErrors();
    try std.testing.expect(diags.hasErrors()); // still loud, still rc 1
    try std.testing.expectEqual(@as(usize, 1), diags.count()); // nothing dropped
    try std.testing.expect(!diags.hasStepErrors()); // no longer poisons later steps

    // A recoverable error (macro/rc species) is untouched by the spend.
    try diags.macroErr(6, "Apparent symbolic reference {s} not resolved.", .{"NB"});
    diags.spendStepErrors();
    try std.testing.expect(diags.hasErrors());
    try std.testing.expect(!diags.hasStepErrors());

    diags.syntax_check = true; // OPTIONS SYNTAXCHECK re-arms the gate itself
    try std.testing.expect(diags.syntax_check);
}

test "explicit warning status is nonfatal and distinct from ordinary warnings" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var d = Diagnostics.init(arena.allocator());
    try d.warn(1, "ordinary warning", .{});
    try std.testing.expect(!d.warning_status);
    try d.warnStatus(2, "warning with a process condition", .{});
    try std.testing.expect(d.warning_status);
    try std.testing.expect(!d.hasErrors());
    try std.testing.expect(!d.hasStepErrors());
    try std.testing.expectEqual(Severity.warning, d.list.items[1].severity);
    try std.testing.expectEqual(@as(u8, 1), exitCode(false, d.hasErrors() or d.warning_status));
    try std.testing.expectEqual(@as(u8, 2), exitCode(true, d.hasErrors() or d.warning_status));
}
