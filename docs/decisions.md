# decisions.md — settled design decisions (ADR-lite, one line each)

Grep this before touching a shared file. Manager appends when a reconcile
settles something; devs may propose but the manager merges. Violating one of
these caused real regressions (see D-001).

Only project-wide decisions belong here. A rule that concerns one PROC or one
function is written as a comment next to the code that implements it (module
header or function comment), with its guard and its check.

- D-001 `writeCsv` (io.zig) is SHARED by PROC EXPORT and the libname TARGET
  engine — scope any behavior change to the caller, never the shared writer
  (BUG-csvregress broke 18 programs by editing the writer for one caller).
- D-002 Fail-loud policy: an unsupported statement/PROC/feature errors visibly
  and non-zero; silent no-op is forbidden (clinical: silent success is the
  dangerous failure).
- D-003 Negative tests exercise error paths via the captured diagnostics
  reporter, never a real `process.exit`/abort child (TEST-quietnoise, twice).
- D-004 Macro expansion INTERLEAVES with execution: flush-and-execute at
  `run;`/`quit;` boundaries so CALL SYMPUT feeds later `%do` in the same body
  (BUG-macrointerleave — this took studybench 0/27 → 26/27).
  **ADDENDUM (GH#13 CALL EXECUTE): suppress that interleave flush while expanding
  a CALL EXECUTE argument.** `macro.expandForExecute` deliberately saves and
  nulls `exec_ctx`/`exec_fn` before scanning the argument: macro language
  elements execute immediately, but generated SAS statements must be queued
  until after the DATA step finishes (Macro Language Reference p.123). If the
  D-004 flush stayed live here, a generated `data ...; run;` would execute
  re-entrantly in the middle of the calling step, which is the exact timing GH#13
  forbids.
  **ADDENDUM (GH#129 SQL INTO): PROC SQL statements with an `INTO :mvar` are
  flushed at the next macro trigger in the same step** (`macro.sqlIntoFlush`),
  because SAS runs each PROC SQL statement as it is read. The continuation
  re-opens `proc sql` with the same header and the step's RESET statements, and
  counts as the SAME step for the step-halt NOTE and &SYSERR (`runExpanded`
  `sql_part`). Not active under the CALL EXECUTE suppression above. Check:
  `tests/corpus/sql_into_macro_timing.sas`. An OPTIONS, FILENAME or LIBNAME
  statement in the step is such a flush point too, taken BEFORE the statement
  is read: its read-time arm in `macro.process` scans the statement under
  `sql_nosplit`, so a trigger inside it cannot flush (GAP-sqlglobalstmt).
  Check: `tests/corpus/sql_global_stmt.sas` T1, T4, T6.
- D-005 Preserve directory LIBNAME sources. [files: src/main.zig, src/io.zig]
  Do not write native/CSV output beside an existing `member.xpt`.
  `writeLibOutputs` skips datasets still represented by the same object
  recorded in `loaded_ro` (`shouldPersist` checks identity, not contents).
  A step that changes a loaded member IN PLACE (PROC SQL INSERT/UPDATE/
  DELETE/ALTER, in-place PROC SORT) clears `Dataset.read_only_loaded`, which
  makes `shouldPersist` write it back; a statement that changes nothing
  leaves the flag, so a read-only load is never rewritten
  (BUG-sqldisklibwriteback).
  Directory outputs otherwise use authoritative `.sas7bdat` plus a CSV
  sidecar; `io.member_exts` reload priority is `.sas7bdat`, `.xpt`, `.csv`.
- D-006 Hermetic suites (unit/corpus/programs) live in `zig build`; env-heavy
  acceptance benches (study data, absolute paths, minutes) live in `scripts/`.
  Every bench-found interpreter bug gets distilled into a committed fixture.
- D-007 Bench verdicts gate on OBS COUNT before PROC COMPARE — "No unequal
  values" on 0 common obs is a false pass (BUG-studybench-falsepass).
- D-008 File I/O uses portable `std.fs` (cwd().createFile/openFile), never raw
  `std.posix.openat`/`AT.FDCWD` — Windows target has no posix AT layer
  (BUG: BUILD-windows).
- D-009 Exit-code contract. [files: src/diag.zig, src/main.zig, src/wasm.zig]
  0 = clean run; 1 = user-program error in SAS 9.4 terms; 2 = a detected opensas
  defect or unimplemented feature. A gap outranks a user error if both occur.
  Downstream routing: 1 → check the SAS program; 2 → file an opensas issue.
  Valid SAS that opensas cannot execute stays 2 even when real SAS succeeds.
  Classify the error condition, not confidence in detecting it; fix false
  positives in the detector. The same error condition must have the same rc
  across execution paths.
  Exception: an executed ABORT ABEND/RETURN overrides the normal classification
  with its return code, including 0 (`abort return 3` exits 3). It has no effect
  if its step is skipped: default SYNTAXCHECK can skip it after an earlier step
  error; NOSYNTAXCHECK can make it reachable (D-024).
  ABORT CANCEL (user ruling, 2026-12-31, GH#145): an executed ABORT CANCEL ends
  the run with exit code 1. It is not an override: the ABORT writes an ERROR
  and the normal classification applies (a gap reported before it still
  gives 2). Its `n` goes to `&SYSINFO`, never to the exit code. Nothing after
  the step runs — no step, global statement or macro statement, under
  SYNTAXCHECK and NOSYNTAXCHECK alike (Statements reference, ABORT, batch
  mode: "terminates the entire SAS program"). CANCEL FILE inside a %INCLUDE
  file drops only the rest of that file: the statements after the %INCLUDE
  run, steps included (same reference: "Other submitted source statements are
  executed after the ... %INCLUDE file"), and the exit code is still 1.
  Outside a %INCLUDE file it is CANCEL. Like the other forms it has no effect
  if its step is skipped. Check: tests/corpus/abort_cancel*.sas.
  Check: `diag.exitCode` and `main.processExitCode` tests.
- D-010 The board carries OPEN work only; after a task passes the authoritative
  gate, clear its ID from dependent tasks (unblocking any whose last dependency
  is now satisfied), then remove its line from `jira.md` the same tick. Do not
  retain DONE lines or maintain a separate archive file:
  `git log -p -- jira.md` is the audit trail; snapshot = one tick (AGT-ticklog).
- D-023 **PROTECTED BRANCHES ARE HUMAN-MERGED THROUGH PRS** (team decision
  2026-09-14). Before running the manager, a human creates and checks out a
  non-protected working branch. The manager commits there and may push only that
  current branch; it never switches to, commits on, pushes to, force-updates, or
  merges `main`/`master`, and it never creates or merges a PR. After every
  authoritative green landing, the manager pushes the current working branch. A
  fixed GitHub issue closes only after its green fix commit is successfully
  pushed there, with branch + SHA in the closing comment; a failed push leaves
  the issue and jira task open. When the human stops the manager, it gates and
  pushes any remaining working-branch commits, then reports the branch and tip
  SHA. The human opens the PR, reviews it, waits for PR-triggered CI, and merges
  manually. Releases/tags are also human-controlled.
- D-011 **NO CONFIDENTIAL DATA IN THE TREE** (user decision 2026-08-17, at
  open-sourcing; supersedes the old "repo stays private" ruling). No client
  name, study identifier, subject data or client-derived program logic anywhere
  in the repo — code, comments, fixtures, docs or board. Fixtures use invented
  or published sample data only. When a real program motivates a fix, record
  its SHAPE ("an SDTM AE program does X"), not its source. Historical board
  prose is redacted to neutral placeholders (`sponsor`, `STUDY-01`) rather
  than deleted.
- D-012 PROC SQL DELETE `*` (2026-07-09, #61 REVERSES #41/#53 which were WRONG):
  SAS 9.4 leniently ignores a stray `*` in DELETE and executes it — treat
  `DELETE * FROM t` as `DELETE FROM t` (emit a non-fatal note). Proof: a real
  SDTM LB program golden. The prior fail-loud MSG-sqldeletestar (caa5113) is
  removed. Exception to D-002 fail-loud: real SAS accepts this, so we must too.
- D-013 Chained comparison `x < y < z` = `(x<y) and (y<z)` (2026-07-23, doc-finder
  tick216 + Language Reference: Concepts p.136 Table 6.6 fn.8: "An exception... when two comparison
  operators surround a quantity... x<y<z is evaluated as (x<y) and (y<z)").
  opensas's AND-chaining (parser_expr.zig:236-248 + chained_cmp fixture) is
  CONFORMANT SAS 9.4 — NOT a non-conformant extension. BUG-chainedcmp's premise
  (that SAS is left-assoc `(5>4)>3`=0) was WRONG; the "arbitration" is resolved:
  keep AND-chaining, do not flip to left-assoc. Verified `5>4>3`→1.
- D-014 Skip only handled mid-step globals.
  [files: src/parser.zig, src/main.zig, src/proc.zig]
  PROC and DATA-step loops skip mid-step globals only via
  `parser.isMidStepSkippable` (hoisted + LIBNAME pre-pass + inert; D-022) —
  not `isGlobalKw`, not the hoist predicate alone. Widen skip only when the
  handling path (and any required diagnostic) is updated in the same change;
  never keep a private keyword list. Goal: legal globals must neither hard-error
  nor silently lose their effects. Check: parser.zig D-014 layering test.
  PROC SQL is outside both predicates: `main.segments` does not hoist from it
  and `sql.run` skips nothing. It applies TITLE/FOOTNOTE itself and hands
  OPTIONS/FILENAME/LIBNAME to the driver (`sql.global_stmt` →
  `main.sqlGlobalStmt`, the open-code global path) when the step reaches the
  statement, so recognizing and executing are one arm (GAP-sqlglobalstmt).
  ODS inside PROC SQL stays the loud unsupported statement.

- D-022 **X AND `ODS <destination>` ARE INERT BY DESIGN — AND THE TWO THAT ARE
  OBSERVABLE FROM OUTSIDE THE SESSION CARRY A NOTE, SO D-002 HAS AN EXPLICIT
  CARVE-OUT INSTEAD OF AN IMPLICIT ONE** (2026-08-26, GH#83 part 1
  BUG-xstmtsilentnoop; the entry `jira.md`'s Phase-G holdout audit asked for, so
  these stop reading as debt forever). Two separate rulings, one entry:
  (a) **INERTNESS, SETTLED, NOT DEBT.** `X 'command';` parses and does NOT run
  the OS command, and an `ODS <destination>` statement is accepted as a listing
  no-op for alternate destinations (opensas renders ONE output stream).
  ODS LISTING can be closed and reopened. Overall and LISTING-specific SELECT
  and EXCLUDE lists route implemented, named procedure objects. TRACE ON/OFF
  reports producer-supplied identities and BY paths for CORR and UNIVARIATE.
  The ODS OUTPUT registry in `src/ods.zig` defines which typed datasets a
  procedure can produce. An unmatched output name gives a warning and leaves
  the target dataset uncreated. A documented statistical object that still
  lacks a producer gives a gap diagnostic. The remaining output coverage is
  tracked in FEAT-base-stat-results. The grammar in `docs/sas9.4.ebnf`
  documents the supported ODS forms and marks the X command as parsed and inert.
  Native statistical graphics are a separate file output. The CLI writes SVG
  for supported plot requests when a graphics directory or ODS Graphics is
  explicitly enabled. ODS GRAPHICS OFF suppresses that output. An explicit
  CLI directory takes precedence over LISTING GPATH. Native graphs honor the
  listing selection and emit their own TRACE identities, including BY and table
  paths. Numerical ODS OUTPUT capture stays independent of graph selection.
  Embedded interpreters supply their own plot consumer. Destination rendering
  is a separate facility.
  (b) **BUT INERT MUST NOT MEAN SILENT.** `isInertGlobalKw`'s doc-comment
  justifies the whole set as *"Real SAS global statements a batch interpreter
  cannot observe"*. That justification is TRUE for RUN/QUIT, GOPTIONS, SASFILE,
  PAGE/SKIP and DM's windowing commands (clear, editor, output-window), and it is
  **FALSE for exactly two**, which therefore emit a NOTE:
  **X** — the side effect is on the FILESYSTEM, outside the session
  (`data _null_; x "mkdir /tmp/d"; run;` gave zero output at rc 0 and no
  directory), and **DM with a FILE/OUT command** — log/output redirection, where
  the user's downstream log check reads a file nobody wrote. Silence there is a
  D-002 violation: accepting an inert statement must still preserve its required
  diagnostic, as D-014 requires; skipping it must not hide an unperformed effect.
  **A NOTE, NEVER AN ERROR — this is the load-bearing half.** An ERROR would
  errhalt (BUG-errhalt) and skip EVERY LATER STEP of any program that
  legitimately contains an X statement: one legal statement kills the run, which
  is precisely D-014. The rc must not move. Corollary for anyone widening this:
  note only what is observable — a substring match on "out" would have noted the
  commonest DM idiom in the corpus (`dm 'log;clear;output;clear'`, whose "output"
  is the OUTPUT WINDOW) for nothing, so the predicate matches WHOLE WORDS.
  **Open code (BUG-opencodeinvalid):** there is no anonymous `data _null_`
  fallback any more; a file with no step is segmented like any other. An
  open-code `x "…";` or `dm log "file …";` NOTEs once at rc 0 whether or not a
  step comes before it, and `dm 'log;clear'` stays silent (probed both ways).
  `tests/corpus/open_code_stmt_allowlist` exercises the open-code path.
- D-015 Compatibility target is SAS 9.4; later products are not evidence.
  [files: src/functions.zig, src/main.zig]
  Implement only what applicable SAS 9.4 evidence supports. Viya or other later
  products do not count, and a name that is a format/informat in 9.4 is not
  thereby a function: `WEEKU()`/`WEEKW()` stay loud (9.4 has only the
  `WEEKUw.`/`WEEKWw.` formats). Accepting a name 9.4 rejects is a silent
  superset: a typo or foreign call computes a plausible value where real SAS
  errors. Never tick EBNF/function trackers for such names.
  Conflicting passages: first confirm they cover the same feature and scope
  (e.g. system option vs PROC statement option). Then a passage with a
  maintenance-release marker ("Starting in the third maintenance release",
  `9.4M6`) outranks an unmarked restriction, which may describe an older
  release (SORTSEQ=LINGUISTIC as a system option). Before rejecting on a
  restriction, grep the same chapter for such a marker.
  Cannot tell if a name is in 9.4: do not implement it and do not call it a user
  error. Report a gap (rc 2) and record what was searched and the open question
  at the code site for human ruling (D-018).
  Check: functions.zig test "GAP-weekufn".
- D-021 **A LOUD GUARD PROVES NOTHING UNLESS SOMETHING REACHES IT — AND TWO BUGS CAN
  CONCEAL EACH OTHER** (2026-07-29 tick426, generalised by the manager after the same
  shape appeared FOUR times in one session). The pattern: a guard exists, is correct,
  and is never executed, so the suite is green and the defect it was written for is
  live.
  - `BUG-hashofhashexplicit`: the nested-hash guard lived inside `collectArgs`, which
    two of the three producers never call — and a THIRD producer (the `dataset:` bulk
    load) never reached argument collection at all.
  - `BUG-declaredobjnamevalue`: the fix at the general expression point still left
    `put h;` fabricating a missing, because a PUT item is an `ast.PutItem` and never
    reaches eval.
  - `REVERT-infileendmultirec`: deleting the multi-record clause left the suite FULLY
    GREEN, because every END= fixture reads DATALINES and is caught by the instream
    clause first — half the guard was dead as far as the tests could tell.
  - `BUG-pointredefinesnobs`, the sharpest case: `set a b point=p;` DOES raise a loud
    error at p=4 — but the canonical idiom takes its loop bound from `nobs=`, and the
    under-reported count meant the loop stopped at 3 and **never reached the guard**.
    Result: 3 of 5 observations, exit 0, no diagnostic. **The under-count made the
    guard unreachable and the guard's existence made the under-count look harmless.**
  Practical rules. (1) When you add a guard, name the producers that reach it and
  check EACH — "the other path fails loud" is a claim to verify, not to assume; a
  comment asserting it has been wrong here. (2) **A mutation that fails to redden is a
  FINDING**: it means no test drives that path, so delete the code and see what
  survives before believing the coverage. (3) When two defects are filed on one
  statement, probe them SEPARATELY before fixing either — the compound can be silent
  while each half alone is loud.
- D-020 **THE PAGE-MARKER RULE IS NOT "THE NUMBER BEFORE THE MARKER" — IT IS THE
  VOLUME'S STATED OFFSET** (2026-07-29 tick415, from @coder-f4, after SEVEN
  off-by-one page corrections in one session). The habit everyone learned here is
  "a page FOOTER belongs to the PRECEDING page, so the number just above the
  `=== pdf N ===` marker is the previous page". That is right for seven of the eight
  volumes and **WRONG for the Statistical Procedures volume**, which carries
  its page number in a **RUNNING HEADER**: the number *follows* its marker and
  belongs to *that* page (`=== pdf 411 ===` then `408 ! Chapter 4: The UNIVARIATE
  Procedure`, offset **+3**, so 411-3 = 408 ✓). Its provenance header says both
  facts outright. **So the position heuristic reverses per volume and the only
  check that always works is arithmetic: nearest marker minus THAT VOLUME'S stated
  offset, then confirm against the printed number wherever it sits.** Offsets seen
  so far: Procedures Guide +49, Statements Ref +11, Formats/Informats +13, Macro
  Ref +15, SQL User's Guide +15, statistical +3. Treat a page number quoted by
  another agent — even a verified one — as unverified: two agents re-checked a
  colleague's verified page tonight and both found it off by one.
  **AMENDMENT (tick423, @coder-mo): THE OFFSET ITSELF CAN BE OFF BY ONE, because
  some extractors index PDF pages from ZERO.** Language Reference: Concepts' stated +18 gives pdf 535 for
  printed p.517, but the text sits under `=== pdf 534 ===` — pdf 535's footer reads
  `518 Chapter 21`. The printed number was right and the arithmetic was right; the
  BASE was 0. So the final authority is always **the printed number visible on the
  page you are quoting**, not the marker and not the offset — use the arithmetic to
  FIND the page and the printed number to CONFIRM it. This is the fourth distinct
  species of citation error tonight (wrong page, wrong volume, wrong site, wrong
  vintage — now wrong INDEX BASE) and the second that no amount of footer-versus-
  header care would catch.
- D-019 **REPRODUCE BEFORE YOU DISPATCH — AN ID GREP IS NOT ENOUGH** (2026-07-29
  tick410, after SIX stale board lines in one session, one batch that was 100%
  stale, and two double-dispatches earlier in the week). The existing pre-dispatch
  check was: grep the completed-task history and `git log` for the ticket ID.
  **That check passes cleanly on an already-fixed ticket**, because a fix often
  lands under a DIFFERENT id — the dev finds the real root, names it after that,
  and the originating line is never closed. All five tickets in the tick306 exec
  batch greped clean and all five were already fixed by later landings. So the rule is:
  **for any ticket older than roughly ten landings, RUN ITS REPRO on a
  clean-rebuilt binary before writing the charter.** It costs one build; a wrong
  dispatch costs a 30-60 minute dev slot and, worse, produces a confident dev
  hunting a bug that is not there. Corollary observed the same tick: a stale
  ticket's `[owns:]` line is stale too — BUG-hashattrput named exec.zig and the
  actual fix had to live in parser.zig, so an ownership reservation made from an
  old line can lock the wrong file. Related: `[[verify-backlog-todo-before-dispatch]]`.
- D-018 Distinguish unsupported features from invalid input using evidence.
  [files: src/main.zig, src/format.zig]
  Absence from local manuals alone is not a user error (rc 1). A candidate with
  supporting evidence but unresolved version/platform coverage stays a gap
  (rc 2), with the evidence recorded; established illegal values and typos are
  rc 1 (D-009). Do not gap arbitrary unknown names merely because nothing
  excludes them. Derive closed option lists in full from the applicable
  reference (both missing valids and wrongly admitted ones). Check a
  restriction's maintenance release before using it to reject (D-015).
- D-017 **A STDOUT DIFFERENTIAL MUST CLEAN THE TREE BETWEEN PASSES** (2026-07-29
  tick398, promoted from @coder-ex's tick397j slice note where it would have been
  lost). The differential — run every `tests/**/*.sas` on a baseline binary, then on
  the patched one, diff the two stdout sets — is now the standard proof that a change
  moved nothing it should not have, and several devs run it per landing. It has a
  built-in false positive: **fixtures that WRITE FILES leave residue, so the second
  pass reads the FIRST pass's output and reports a mover that is not one.** @coder-ex's
  1900-file run first showed FOUR (`append_charwidth`, `bug_filenamemidstep`,
  `datasets_delete_disk`, `libname_readarms`); re-run individually with the tree
  cleaned between passes, TRUE MOVERS WERE ZERO. So: clean between passes, and treat
  any mover whose fixture writes a file as unproven until re-run in isolation. The
  failure mode is the dangerous direction — it manufactures phantom regressions, which
  costs a dev its whole budget chasing them, and worse, teaches the next reader that
  the differential cries wolf.
  **AMENDMENT (tick424, QA): A DIFFERENTIAL MUST REPRODUCE THE RUNNER'S WORKING
  DIRECTORY, NOT JUST ITS FILE LIST.** QA's first pass ran each fixture with cwd set
  to the fixture directory; **45 fixtures use repo-root-relative paths** and silently
  took an error path instead of exercising their subject. The comparison stayed
  VALID — both binaries behaved identically — but coverage was quietly weaker over
  those 45, which is the failure mode a clean result cannot show you. Re-run with the
  correct cwd: one mover, already accounted for. Worth keeping about the METHOD: QA
  reached this by forming the WRONG hypothesis first (sibling residue, i.e. D-017
  itself) and testing it — residue explained two of three observations, cwd explained
  all three. A hypothesis that explains MOST of the evidence is the one most likely to
  stop a search early.
  **SECOND AMENDMENT (tick436, QA): ONE PROGRAM PER CASE, OR AN ERRHALT WILL EAT YOUR
  ANSWERS.** QA's first MODIFY-audit run put ten probe cases in one program; an errhalt
  on case C put the run into syntax-check mode and **silently skipped cases D through
  G**, so it had four fewer answers than it believed. Restructured to one program per
  case, each with a fresh library, every result read back by a SEPARATE PROCESS — 33
  cases. The general rule: **a probe harness whose own failure mode is SILENCE will
  report success on work it never did.** That is the same shape as the cwd amendment
  above and as D-021: the dangerous harness bug is not the one that cries wolf, it is
  the one that quietly narrows coverage while the summary still reads clean. Corollary
  for anything that measures stored data: read it back from a separate process, because
  a listing produced by the same run is not evidence about a file.
  **THIRD AMENDMENT (tick438, QA): A HARNESS THAT FILTERS DIAGNOSTICS MANUFACTURES
  "SILENT" FINDINGS, exactly as one that BATCHES cases manufactures missing ones —
  and BOTH present as an ABSENCE.** QA's scope-audit rig summarised stderr with
  `grep -E 'ERROR|UNSUPPORTED'`. Two PROC SQL cases therefore looked SILENT
  (`update a set x = "notanumber"` replacing a real value with missing at rc 0), and
  it was one step from filing two silent-data-destruction findings. The unfiltered
  stream carried `NOTE: Invalid numeric data, 'notanumber'` — both CONFORMANT, since
  invalid numeric data in SAS is a NOTE plus missing at rc 0. **Rule: when a finding's
  evidence is "nothing was reported", check the RAW stream before believing it.** Two
  harness bugs in two consecutive audits, both signalled by absence — which is the
  pattern worth internalising: our diagnostics live on stderr and our comparisons
  mostly read stdout, so absence is the cheapest thing for a harness to fake.
  **FOURTH AMENDMENT (tick444, QA): WHEN AUDITING A RULE, USE THE RULE'S OWN
  PREDICATE — NOT AN APPROXIMATION OF IT.** QA's ambiguous-marker audit grepped
  `expect-rc` and reported two offenders, **one of them in its own prose**; the
  harness's marker is `expect-rc:` WITH THE COLON, so both were false. Re-run with
  the rule's actual predicate: zero. That is the THIRD time in one session that QA's
  own measurement pattern, rather than the code, produced a finding — the other two
  being the cwd and the filtered-stderr amendments above. Taken together they are one
  lesson: **an audit is a program, and its bugs look exactly like results.** Anything
  a sweep reports should be reproducible by the checked thing's own definition, not by
  a grep that resembles it.
  For audit sweeps, **the baseline is the head of the PREVIOUS sweep** — no gap,
  no double coverage — and it must be verified an ancestor with
  `merge-base --is-ancestor` rather than assumed.
- D-016 A TRACKER STATE IS NOT AN ACHIEVEMENT — verify a phase actually MOVED in the
  cycle before claiming it in release notes (2026-07-25, caught by the user):
  the v0.6.0 draft listed "Phase F is complete" as a headline highlight. It is a true
  statement — 468 implemented / 147 truly-infeasible / 0 unticked — but the tracker read
  **468/0/147 at v0.4.0, at v0.5.0 and at v0.6.0**: it had not changed in two releases.
  The manager had *discovered* the completeness mid-cycle (by counting the tracker for
  the first time) and wrote the discovery up as if it were the cycle's work. **Rule: for
  any phase/metric claimed in release notes, diff it against the PREVIOUS TAG
  (`git show v<prev>:<tracker>`) and quote the delta, not the absolute.** Phase G was
  the one that actually moved this cycle: 158/204 -> 185/205. Corollary: a git tag
  annotation cannot be corrected without force-moving a pushed tag, which this project
  does not do — so fix the GitHub release body and state the discrepancy openly.
- D-024 **THE POST-STEP-ERROR STOP-ALL IS BATCH'S DEFAULT AND STAYS THE DEFAULT —
  `OPTIONS SYNTAXCHECK|NOSYNTAXCHECK` IS THE DOC-MANDATED CONTROL, NOT A DEFAULT
  FLIP — AND THE FAILING STEP GETS THE SAME HALT NOTE THE SKIPPED STEPS GET**
  (2026-09-14, GH#3 ISS-steperrhalt, manager ruling on the issue). Language
  Reference: Concepts pp.170/177-178 make error-stop MODE-DEPENDENT: the non-batch
  half (SAS Studio, windowing) stops only the failing step — which is what the
  issue's reporter observed — while the batch half skips every later step. opensas
  MODELS BATCH, so the stop-all remains the DEFAULT (the BUG-errhalt rationale: a
  truncated intermediate must not flow on into a plausible-looking clinical
  dataset — a real MH run wrote 310 wrong obs to TARGET; CLIN-failloud, D-002).
  The option is the documented control, wired exactly like NONOTES/FMTERR in
  handleGlobal (`diags.syntax_check`, default ON): `options nosyntaxcheck;` lets
  later independent steps run for the rest of the run — in either position, since
  global statements still apply while steps are being skipped — and `options
  syntaxcheck;` re-arms mid-program. The option changes WHICH steps run, never
  the exit code: a NOSYNTAXCHECK run with a step error still exits 1.
  **Mechanics worth keeping:** exec.zig's compile gates and commitOut's
  not-replaced rule key on hasStepErrors() believing main already skipped
  anything older ("hasStepErrors() is this step's alone", exec.zig). Letting
  steps run past an error breaks that invariant, so main SPENDS the stale
  step-error class before each later step (diag.zig `spendStepErrors`): the
  diagnostics stay recorded and loud (log + rc unchanged), only the poison is
  spent — otherwise the option would change nothing observable, because the next
  DATA step would halt at compile and its output would be withheld. Verified by
  probe: under NOSYNTAXCHECK the failing step's replace is still withheld
  ("was not replaced because this step was stopped") while a later clean step
  replaces the member, making a later ABORT reachable as required by D-009:
  `abort return 3` after a step error exits 3 under NOSYNTAXCHECK, 1 under the
  default (the rc still requires its step to
  RUN). Parity, same ruling: real SAS ends the FAILING step ITSELF with
  `NOTE: The SAS System stopped processing this step because of errors.`
  (trailing period included, per Examples 8.2/8.4/8.8, LR:Concepts Ch.8) —
  opensas printed that NOTE only for SKIPPED steps; it now prints it for both,
  so a log reader can tell "this step failed" from "this step was never
  attempted". The old bare wording (no period) was unpinned by any golden or
  test — corpus diffs stdout, the NOTE lives on stderr.
- D-025 **A CATALOG METADATA FIELD (`Alignment:` et al.) IS A CLAIM TO VERIFY,
  NOT ORACLE — THE ENTRY'S DETAILS PROSE AND A RUNTIME DIFF ARE THE ONLY
  ORACLES** (2026-09-14, GH#11 ISS-e8601rightalign, a shipped regression from
  the GH#2 width fix). The Formats and Informats entry for E8601DTw.d
  (docs/sas94-formats-informats-ref.txt ~L8038, printed p.200) carries
  `Alignment: Left` in its header block, and the GH#2 fix implemented exactly
  that: w>19 padded on the RIGHT. Real SAS 9.4 (user-provided SAS Studio run,
  reproduced before dispatch per D-019) RIGHT-justifies: `put(x, e8601dt26.)`
  stores `"       2025-01-16T13:53:00"` — 7 LEADING blanks — provable two ways
  inside one log line: `length()` returns the position of the last non-blank,
  so leading padding pins len=26 where trailing padding collapses to 19, and
  `$quote30.` prints the blanks INSIDE the opening quote. The entry's Details
  section says NOTHING about w>19 padding, so the header field was not
  implementing any textual rule — it is wrong for this purpose or does not mean
  PUT-function padding direction at all. **Rule: when a catalog header field
  (Alignment, Category, Restriction, …) points one way and the Details prose or
  a runtime diff points the other, the header field LOSES — implement the
  runtime and record the field as verified-wrong here, so no future reader
  (human or agent) "fixes" it back from the doc.** Concretely, pinned for the
  E8601DT family: w=16 omits the seconds (Details note, p.200 — kept), w≥19
  renders the full 19-column `yyyy-mm-ddThh:mm:ss` body, EVERY padded width
  blank-pads on the LEFT (right-justifies), and the w=17/18 seconds-less rung
  right-justifies too (needs-oracle: 17/18 never probed on real SAS — see the
  renderE8601Dt ponytail comment). The informat side (w=16 slicing) is
  unaffected. Fixture: tests/corpus/gfmt_e8601dt.sas pins len 16/19/20/26 plus
  the `$quote30.` discriminator line. Addendum (2026-10-30, BUG-8601dzalign /
  BUG-b8601dtdefwidth): the E8601DZ probe is now in, and it confirms the rule
  is FAMILY-wide for the ISO 8601 datetime write formats: despite
  E8601DZw.d's `Alignment: Left` header (p.204), real SAS right-justifies both
  offset rungs (`e8601dz26.` stores one leading blank before the 25-column
  `+00:00` body; `e8601dz22.` stores two before the 20-column `Z` body). B8601DT
  is the same theme from the BASIC side: Formats Reference p.152 gives Default
  width 19, and real SAS `put(x,b8601dt.)` stores four leading blanks before
  the 15-column `yyyymmddThhmmss` body. So do not use catalog Alignment metadata
  to left-pad/right-pad any ISO 8601 family member; trust Details prose plus a
  runtime diff, and default widths from the entry's width table unless runtime
  disproves them. Fixtures: tests/corpus/gfmt_e8601dnz.sas pins E8601DZ
  right-justification, and tests/corpus/gfmt_writebatch.sas pins B8601DT's
  width-19 default.
- D-026 **A LEADING-ZERO ALL-DIGIT DELIMITED COLUMN TYPES NUMERIC — LIVE SAS 9.4
  EFI WINS OVER AN UNRECORDED LOCAL CHOICE** (2026-10-19, GH#29
  BUG-importleadingzero, manager-validated repro against live SAS). `readDelimited`
  (io.zig) — the ONE inference loop shared by PROC IMPORT DBMS=CSV, DBMS=DLM, and
  the libname `.csv` engine — used to keep a column character when any value had a
  significant leading zero (`hasLeadingZero`: `007` stays `007`), a deliberate
  "don't renumber zero-padded ids" choice. But live SAS 9.4 EFI types an all-digit
  column with leading zeros NUMERIC (`informat code best32.` in the contents
  output) and reads `0001` as `1`: zero-padded ids ARE renumbered by real IMPORT,
  and the local choice was never recorded here — an unrecorded deviation, so it
  lost. The `hasLeadingZero` disjunct is deleted; the numeric test is now
  `parseF64(f) == null` alone. **Scope boundaries, both live-SAS-true:** a MIXED
  column (`0001`,`12`,`abc`) stays character — `abc` forces it — and an all-digit
  column WITHOUT leading zeros was already numeric and stays. Do not "restore" the
  zeros: a future reader who finds `007` printing as `7` in a golden is looking at
  this decision, not a bug. **Downstream note:** the lenient char-LENGTH-before-SET
  coercion (exec.zig `seedColumnsOf`, the SDTM `length …; set src;` schema-pin
  exception) exists precisely because CSV inference hands numeric-typed columns to
  steps that declare them `$n`; MORE columns now arrive numeric, which is the case
  that leniency was built for — its upgrade-to-strict path (readers carrying real
  types) is unchanged. Pins: io.zig test blocks BUG-csvnumtype / BUG-importdlm /
  BUG-importdelimread; corpus import_leadzero.sas (contents Type=Num + print 1/2)
  with the mixed control import_leadzero_mixed.sas; goldens re-derived under this
  rule: import_dsd, import_dlm, import_newline_hdr (subjid), global_stmt_opts and
  libname_engine (libname-engine `site`). The doc-finder tick223 claim that
  `007` stays character is overturned by this entry.
- D-027 **PROC EXPORT (DBMS=CSV) PRESERVES ATTACHED FORMATS — AND AN OVERTURNED
  ADJUDICATION IS REVERSED EXPLICITLY, NEVER QUIETLY ROUTED AROUND**
  (2026-10-19, GH#25 BUG-exportcsvfmt, reversing the in-tree NOTE-exportformatraw
  verdict the old export_ignores_formats.sas pinned). The old ruling read the
  Procedures Guide EXPORT chapter's generated EFI code (`format <var> best12.;`
  for every numeric) as "EXPORT strips formats". That evidence was
  NON-DISCRIMINATING: both worked examples feed SASHELP.CLASS, whose numerics
  carry NO formats, so the generated lines re-state the source data — they
  never showed a format being removed. Live SAS 9.4 says the opposite, three
  independent ways: a real EFI log for SASHELP.CARS preserves
  `format MSRP dollar8.;` / `format Invoice dollar8.;` (best12. appears only
  beside columns with no format to preserve); runtime corroboration — comma
  separators show up in exported CSVs exactly for COMMA/DOLLAR-formatted
  columns, which BEST12. never emits; and the standard community answer to
  "keep my date format when exporting" is "attach the format", and it works.
  **Rule: the EXPORT CSV path renders every formatted numeric exactly as
  `put var fmt.` would, trims the LEADING width padding (EFI writes the value,
  not the field: dollar10.2 exports `$8,765.40`, not `  $8,765.40`), and routes
  the rendered text through the same DSD quoting a char field gets (a rendered
  `$8,765.40` contains the delimiter). BEST12. is only the DEFAULT for
  numerics with NO format; a missing stays EFI's missing (empty / lettered)
  even under a format — BUG-exportmissing and NOTE-exportspecialmiss keep
  their verdicts. Scoped per D-001 to `writeCsvExport` ONLY: the libname
  TARGET engine's CSV stays format-free; making IT format-aware is a separate
  ruling if ever wanted. Corollary: a golden fixture derived from a doc
  example must state what the example DISCRIMINATES — the old fixture pinned
  "formats ignored" off an example whose input had no formats to ignore, and
  its very NAME then argued for the wrong verdict.** Fixture:
  tests/corpus/export_applies_formats.sas (yymmdd10.→2021-03-15, date9.→
  15MAR2021, dollar10.2→DSD-quoted `$8,765.40`, formatted missing → empty,
  BEST12. controls `wide`/`ratio`; io.zig unit test pins the internal writer
  unchanged).
- D-028 CREATE TABLE: every body item is a column definition unless it starts
  with `constraint <name>`.  [area: sql] [files: src/sql.zig]
  Rule:  SAS 9.4 parses each body item of `CREATE TABLE (…)` not prefixed
         `constraint <name>` as `name datatype [attrs]`. The datatype must sit
         directly after the column name, at paren depth 0; a type word nested in
         a predicate does not count. A missing or misplaced datatype gives
         ERROR 22-322/76-322, no table, step NOEXEC (rc 1 per D-009). Do NOT
         restate this as "reject items that start with a constraint keyword" —
         that spelling is wrong both ways (keywords are legal column names once
         a datatype follows; a typeless `create table t (id);` is the same error).
  Except: `ALTER TABLE … ADD` accepts a bare clause and auto-names it (`_PK0001_`).
  Why:   oracle real SAS 9.4; SQL Procedure User's Guide ch.4 p.143;
         docs/sas9.4.ebnf `col_def` is already positional.
  Check: tests/corpus/sql_bare_table_constraint.sas,
         tests/corpus/sql_bare_check_type_bypass.sas.
- D-029 SAS/STAT procedures live in `src/stat/`, one file per PROC by default;
  complex procedures may use a subdirectory (user decision 2026-11-06).
  Reuse the existing interpreter and PROC dispatch; keep new implementations
  out of `src/proc.zig`. Separate computation from parsing and rendering, and
  extract shared numerical/modeling helpers as needed. Create files as features
  land, not as empty placeholders.
  Why: keep procedures maintainable while sharing algorithms.
- D-030 **DISPLAYED NUMBERS ROUND A VALUE JUST BELOW A DECIMAL TIE UP**
  (FEAT-base-stat-results; SAS 9.4 M9 reverses BUG-wdroundtie, which rounded
  the exact stored double: `put(2.675,8.2)` is 2.68, not 2.67), in w.d, COMMA,
  DOLLAR, Z and BEST alike. Rule, measurement and the known d > 0 exception
  (`ponytail:`): comment of format.zig `scaledRoundExact`.
  Check: format.zig test "w.d and BEST round a double just below a decimal tie
  up"; tests/corpus/fmt_round_below_tie.sas.
- D-031 **PROC PRINT OF A DATA SET WITH NO OBSERVATIONS PRINTS NOTHING**
  (FEAT-base-stat-results; reverses the "tick155 0-obs" habit of printing the
  bare column header). SAS 9.4 M9: no title, no header, with or without NOOBS,
  and `NOTE: No observations in data set WORK.E.` in the log. A misspelled
  VAR/ID/SUM name is still an ERROR. [files: src/main.zig]
  Check: tests/corpus/print_0obs_sum.sas, po_sort_empty.sas,
  supplemental/stat_results_univ_empty_output.sas.
- D-032 **ONE SAS CALENDAR (src/calendar.zig): GREGORIAN, WITHOUT 29 FEBRUARY
  IN 4000, 8000, 12000, 16000 AND 20000** (BUG-leap4000; measured on SAS 9.4
  M9). functions.zig, format.zig, io.zig and eval.zig all call calendar.zig.
  Do NOT add another conversion. Kept as SAS has it: YRDIF and DATDIF on the
  ACT bases count plain Gregorian days (4000 is a leap year).
  Check: calendar.zig test; tests/corpus/date_leap4000.sas.
- D-033 **A RESULT THAT MAY DIFFER FROM SAS 9.4: FIX IT, OR WARN, OR RECORD THE
  ACCEPTED DIFFERENCE NEXT TO ITS CODE** (user rulings). A completely wrong
  result must be fixed. A small deviation may ship when the step logs a
  WARNING ending "the estimates may differ from SAS 9.4."; values, listing and
  rc stay as computed. A difference the user accepted, with or without that
  warning, is recorded in a comment next to its code (what differs, how much,
  the ruling, the "do not tune" guard), never as a program in
  tests/corpus/pending/: that directory holds only cases that must still be
  fixed, and a fixed one moves to supplemental/. Never tune a constant, a
  tolerance or a starting value to one sample to hide a difference or silence
  the warning; replace an inferred rule only with measured SAS behaviour.
- D-034 **AFTER A STEP ERROR THE SKIPPING IS WIDER THAN THE MANUAL'S SYNTAX CHECK
  MODE, ON PURPOSE** (user ruling; extends D-024). Language Reference: Concepts
  ch. 8 (pp. 177-178) lets PROC DATASETS and PROC CONTENTS still run in syntax
  check mode, and says an error inside DATA _NULL_ does not enter the mode, so
  later steps run. opensas skips every later step in both cases, as in D-024:
  a step that fails must not be followed by steps that build on its missing
  output and look like normal results. `options nosyntaxcheck;` is the way to
  keep going. The reference SAS server used for comparisons is not batch mode:
  never use it to settle a difference of this kind.
- D-035 **A MISSING DEFAULT GRAPH KEEPS THE TABLES: WARNING, EXIT CODE 2, LATER
  STEPS RUN; A GRAPH ASKED FOR BY NAME IS STILL AN ERROR** (user ruling; adds to
  D-002 and D-009). [files: src/stat/graphics_svg.zig, src/proc.zig,
  src/diag.zig] A graph SAS draws by default only because ODS Graphics is on,
  and that opensas cannot draw, goes through `proc.missingDefaultGraph`: it
  writes a WARNING, the tables print, the step does not fail and the run ends
  with 2, so the missing graph is never silent. A graph the program asks for by
  name (a `PLOTS=` request, a plot statement) stays `failGap`. The CLI and the
  embedded (wasm) entry point follow the same rule. Procedures do not read the
  state themselves; they ask `cx.graphsOn()` (the program said
  `ods graphics on;`) or `cx.graphsOnOrDestination()` (also when nothing was
  said and `--graphics-dir` or `LISTING GPATH=` was given; REG, TTEST, MIXED,
  LOGISTIC and NPAR1WAY have always done this). Whether to merge the two is not
  ruled yet: `--graphics-dir` by itself names an output directory. Control flow
  that must tell a gap from a user error uses `diag.stepGapHit()`, which does
  not count a missing default graph.

- D-036 **PUT WRAPS AT 132 COLUMNS WHEN NO LINESIZE IS SET** [files: src/exec.zig]
  The batch default, applied to PUT to the log and `FILE PRINT` through
  `Executor.putLineSize`. An explicit `LINESIZE=` (or `MAX`) wins; external files
  wrap at their LRECL. Do not settle this value against SAS Studio, whose
  interactive default is shorter. A program that PUTs longer lines and wants
  them whole says `options linesize=max;`.

- D-037 **STDOUT IS THE LISTING, STDERR IS THE LOG** (GH#79) [files: src/diag.zig,
  src/exec.zig, src/main.zig, tests/corpus_runner.zig] `PUT`, `FILE LOG` and
  `PUTLOG` go to the log (stderr); `FILE PRINT` and PROC output go to the listing
  (stdout). A corpus fixture's `<name>.txt` is checked
  against stdout (absent means stdout must be empty) and `<name>.log` against
  stderr (absent means stderr is not checked).

- D-038 **THE SESSION ENCODING IS UTF-8** (user ruling, 2026-12-31; GH#147)
  [files: src/unicode_case.zig, src/transcode.zig, src/eval.zig, src/functions.zig,
  src/charfns.zig, src/format.zig, src/macro.zig] opensas used to pass bytes through without
  saying which encoding it took them to be. They are UTF-8, as in a SAS 9.4
  session started with `ENCODING=UTF-8`. What follows:
  `&SYSENCODING` is `utf-8` and read-only. UPCASE, LOWCASE, PROPCASE,
  `$UPCASE.` (format and informat), `%UPCASE`, `%LOWCASE` and their Q forms
  change the case of non-ASCII letters; the mappings are the ones SAS 9.4 M9
  applies, measured over every code point, and live with their length rules
  in `src/unicode_case.zig`, the one place for case mapping of VALUES.
  `ENCODING="utf-8"` on INFILE, FILE or FILENAME is a pass-through and any
  other value converts to or from UTF-8 (FEAT-encodingopt). The names and
  byte tables are in `src/transcode.zig`, the one place for transcoding,
  shared with KCVT: on SAS 9.4 M9 LATIN1 is the same table as WLATIN1
  (Windows-1252, 80 is the euro sign), not ISO-8859-1; do not "fix" it. SAS NAMES
  (variables, data sets, formats, macros) are not affected: they stay ASCII
  case-insensitive through `std.ascii`. The case-insensitive modifier `i` of
  FIND, FINDW, FINDC, COUNT, COUNTC, COUNTW, COMPARE, COMPRESS, SCAN, VERIFY,
  COMPLEV, COMPGED and of a PRX pattern folds ASCII letters only in a SAS
  UTF-8 session, so those stay on `std.ascii` too; do not "fix" them. A byte
  that is not valid UTF-8 passes through unchanged (SAS replaces it with
  U+FFFD or drops it). A function that counts or cuts by character is checked
  against SAS one at a time before it changes.
  Check: tests/corpus/session_utf8_case.sas and session_utf8_case_table.sas
  (expected output from SAS 9.4 M9); unicode_case.zig tests "FEAT-sessionutf8".

- D-039 **PROC HTTP: THE NETWORK IS ON BY DEFAULT; `--no-network` TURNS IT OFF
  AND ONLY THE COMMAND LINE CAN** (user ruling, 2026-12-31, GH#138)
  [files: src/main.zig, src/http.zig, src/wasm.zig]
  1. Network access is ON by default, as in SAS 9.4: PROC HTTP runs with no
     extra option.
  2. `opensas --no-network <file.sas>` turns it off. It is a command-line
     option, set by whoever starts opensas (`main.g_no_network`, written in
     `main` and nowhere else). A SAS program cannot turn network access back
     on: no OPTIONS statement, macro or function may change it. Same shape as
     the SAS `-LOCKDOWN` start-up option, under which "the HTTP procedure does
     not execute" (Procedures Guide, HTTP Procedure, Restrictions).
  3. With `--no-network`, PROC HTTP is an ERROR that names the option and the
     run ends with exit code 1, not 2: the feature exists and was switched off
     for this run, so it is not an opensas gap (D-009).
  4. With the network on there is NO limit on the address: any host, `http`
     and `https`, redirects followed. **`--no-network` is the setting for
     running a program that is not trusted.** A program that is run with the
     network on can send whatever it can read to any server.
  5. The first version supports only `URL=`, `METHOD=` GET and POST, `OUT=`
     fileref, `IN=` quoted string, the HEADERS statement, and
     SYS_PROCHTTP_STATUS_CODE / SYS_PROCHTTP_STATUS_PHRASE. Every other PROC
     HTTP option or statement SAS documents is a NAMED gap (ERROR naming it,
     exit code 2): list `http_gap_options` in main.zig. Do not make one of them
     inert, not even the cache options that would be no-ops here.
  Fixed with it, and not to be loosened: the response is received whole before
  OUT= is written (a failed or cut-off download is an ERROR and leaves no
  partial file); the log gets one NOTE per request with method, URL, status
  and bytes, and never a header value or the request body; a credential header
  (Authorization, Cookie) is not sent on when a redirect leaves the host; the
  wasm build has no sockets, so PROC HTTP is an ERROR there (exit code 2).
  Check: main.zig tests "FEAT-prochttp …" (a server on 127.0.0.1; no test uses
  the internet) and corpus fixtures `prochttp_*`.
