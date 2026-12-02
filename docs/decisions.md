# decisions.md — settled design decisions (ADR-lite, one line each)

Grep this before touching a shared file. Manager appends when a reconcile
settles something; devs may propose but the manager merges. Violating one of
these caused real regressions (see D-001).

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
- D-005 Preserve directory LIBNAME sources. [files: src/main.zig, src/io.zig]
  Do not write native/CSV output beside an existing `member.xpt`.
  `writeLibOutputs` skips datasets still represented by the same object
  recorded in `loaded_ro` (`shouldPersist` checks identity, not contents).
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
  PROC FREQ routes its frequency tables, chi-square, measures, TEST
  statement, binomial, risk, trend, JT, agreement and across-strata objects
  the same way (paths `Freq.TableN`, `Freq.TableMofN`, `Freq.ByGroupG.*`); a
  request with tables that are not identified yet (EXACT statement tables
  other than the chi-square tests, the odds ratio limits and the exact p-values of the trend test, the
  Jonckheere-Terpstra test, the measures of association, the agreement
  tests and the binomial test, which are rows or columns of their test tables) stops with a gap diagnostic
  under a named SELECT/EXCLUDE list or TRACE. The listing order of the FREQ
  statistics is the SAS 9.4 M9 object order (limits and tests of a risk
  difference follow their column's estimates; the common risk difference
  precedes the CMH statistics): keep it when adding a table.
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
  is a separate facility. With ODS Graphics off, PROC UNIVARIATE GOUT= is the
  explicit request for a traditional histogram: the native SVG stands in for
  the device output and the graph is recorded as a GRSEG entry (name, type,
  description) that DICTIONARY.CATALOGS reports. Entry contents, PROC GREPLAY
  and GOPTIONS devices are not modelled; without GOUT= nothing is drawn.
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
  **RESIDUAL, deliberately left (main.zig is another owner's, GH#83 part 2):**
  the NOTE fires at the MID-STEP sites only (`parser.zig` noteUnexecuted, from
  parseProgram's global swallow and parseStmtRaw's x/dm arm). A TRUE OPEN-CODE
  `x "…";` / `dm log "file …";` — i.e. one that follows a completed step — is
  segmented by `main.zig` (`isXStmt` :1142 → handleGlobal, `isInertGlobalKw`
  :1148) and STILL EXITS SILENT. Probed both ways, not assumed (D-021): a
  standalone file with no step falls into the anonymous `data _null_` fallback
  and DOES note, which is why this needs saying. GH#83 part 2 already holds
  main.zig for the open-code-vs-mid-step recognizer split — the open-code NOTE
  belongs in that pass, calling the same emitter. Until then
  `tests/corpus/open_code_stmt_allowlist` is UNCHANGED and correct: it exercises
  the open-code path only.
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
  (2026-11-30, FEAT-base-stat-results; live SAS 9.4 M9 reverses BUG-wdroundtie,
  which rounded the exact stored double: `put(2.675,8.2)` is 2.68, not 2.67),
  in w.d, COMMA, DOLLAR, Z and BEST alike. Rule, measurement and the known
  d > 0 exception (`ponytail:`): comment of format.zig `scaledRoundExact`.
  Check: format.zig test "w.d and BEST round a double just below a decimal tie
  up"; tests/corpus/fmt_round_below_tie.sas.
- D-031 **PROC PRINT OF A DATA SET WITH NO OBSERVATIONS PRINTS NOTHING**
  (2026-11-30, FEAT-base-stat-results; reverses the "tick155 0-obs" habit of
  printing the bare column header). SAS 9.4 M9: no title, no header, with or
  without NOOBS, and `NOTE: No observations in data set WORK.E.` in the log.
  A misspelled VAR/ID/SUM name is still an ERROR. [files: src/main.zig]
  Check: tests/corpus/print_0obs_sum.sas, po_sort_empty.sas,
  supplemental/stat_results_univ_empty_output.sas.
- D-032 **GAMMA(THETA=EST): SAS NEWTON ITERATION, BUT THOM'S VALUE AS DEFAULT
  STARTING SHAPE — KNOWN DIVERGENCE, WARNED ALWAYS** (2026-12-01,
  FEAT-univ-distributions; user decision). M9's default start is not
  identified and its loose stopping tolerance lets the start show in the
  results (rules, measured divergence: univ_gamma_threshold.zig header).
  Every such request, whatever else is supplied, logs "WARNING:
  GAMMA(THETA=EST): the estimates may differ from SAS 9.4."; listing, values
  and rc are unchanged. Do NOT tune the start or a tolerance to one sample;
  keep the warning until the M9 default start and the unconfirmed step rules
  are identified, then replace the `ponytail:` line (univ_distribution_fit.zig).
  Check: tests/corpus/stat_univ_fit_gamma_threshold_iteration.sas.
- D-033 **WEIBULL(THETA=EST) RETURNS THE STATIONARY POINT UPHILL FROM THE SAS
  START, OR THE SAS BOUND, OR NO CURVE — NEVER THE LAST POINT OF A SEARCH**
  (2026-12-01, FEAT-univ-distributions; user ruling: completely wrong results
  must be fixed, small deviations may stay with a warning). M9's path is not
  reproduced (univ_weibull_threshold.zig header); every request logs the "may
  differ from SAS 9.4" warning; no curve = WARNING + NOTE, rc 0. Do NOT pick
  between two maxima by tuning to samples, do NOT print an unconverged point.
  ACCEPTED (user decision 2026-12-01; not open defects, do not reopen without
  a new user decision; replaying the M9 path is not pursued): where M9
  prints an unconverged iterate opensas prints a better fit or no curve, and
  the choice between two local maxima can differ.
  Check: tests/corpus/stat_univ_fit_weibull_threshold_profile.sas.
- D-034 **FREQ EXACT LIMITS DIFFER FROM SAS 9.4: RELRISK WARNS, OR AND COMOR ARE
  ACCEPTED SILENTLY, HUGE COUNTS STAY AN ERROR** (2026-12-01/02,
  FEAT-freq-exact; user decisions; values, listing and rc unchanged).
  (a) EXACT RELRISK with a limit other than the structural 0 or infinity, or
  a NOSCORE structural limit whose event count is positive, logs ONCE PER
  STEP "... relative risk may differ from SAS 9.4." Do NOT silence it by
  tuning a tolerance to one table, do NOT widen it to requests without
  measured differences; remove it only when the M9 search is reproduced
  (tests/corpus/pending/stat_freq_rr_antidiagonal_*). SCORE/SCORE2 and exact
  RISKDIFF limits are the OUTERMOST accepted boundary (manual p. 190); M9
  sometimes stops at an inner one: do not "fix" that by shortening the scan
  (freq_exact_unconditional.zig `ReentryScan`). (b) Exact OR and COMOR limits
  differ by at most 2.2e-7 relative: accepted, do not add a warning. (c) Exact
  requests on counts beyond the supported range keep the ERROR (M9 warns).
  Check: tests/corpus/stat_freq_exact_sas_divergence_warning.sas,
  stat_freq_exact_*_outermost.sas, _relrisk_noscore_structural_warning.sas.
- D-035 **POLYCHORIC: A SEPARATED TABLE PUBLISHES THE VALUE THE ITERATION ENDS
  ON, NO WARNING; FIVE ROUNDING-DRIVEN DIFFERENCES FROM SAS ARE ACCEPTED**
  (2026-12-01, FEAT-corr-advanced, EPIC-base-stat-complete; user rulings).
  PROC CORR POLYCHORIC and PROC FREQ PLCORR share corr_polychoric.zig (its
  header lists the five) and publish the converged iterate
  (`publish_rounded_boundary`). Still loud: a projection that reaches exactly
  +/-1, a step with no finite likelihood, ordinary nonconvergence. Do NOT fit
  the number of nines, a tolerance or a cell probability to any table.
  tests/corpus/pending/ holds only cases that must still be fixed, never an
  accepted difference; a fixed one moves to supplemental/ (user, 2026-12-01).
  Check: supplemental/stat_polychoric_boundary_published.sas,
  stat_freq_plcorr_boundary_published.sas; corr.zig, freq_tests.zig "(D-035)".
- D-036 **BETA(THETA=EST): SAS NEWTON/RIDGE ITERATION FROM THE FOUR-MOMENT START
  — REPRODUCED IN PART, WARNED ALWAYS** (2026-12-01/02,
  FEAT-univ-distributions; user ruling as D-033). All eight THETA=EST masks,
  and a supplied threshold with scale and second shape estimated, go through
  univ_beta_threshold.zig (rules in its header), not the simplex search. M9
  printouts that are not stationary points are reproduced, not improved.
  INFERRED from outcomes, marked in the module: the likelihood-pole rule, the
  restart from the upper threshold bound (`ponytail:`), the 0.003 score bound
  (`small_gain_score`, a stand-in for M9's unknown test). Do NOT tune or move
  a constant for a sample; replace an inferred rule only with measured M9
  behaviour. Every request logs the "may differ from SAS 9.4" warning; no
  curve = M9's WARNING + NOTE, rc 0; an observation on or outside a supplied
  endpoint = M9's ERROR for that curve only.
  Check: tests/corpus/stat_univ_fit_beta_*.sas, stat_univ_fit_endpoint_support.sas.
- D-037 **INTNX/INTCK/INTTEST USE ONE INTERVAL ENGINE BUILT ON UNITS COUNTED
  FROM 01JAN1960** (2026-12-02, BUG-datefnshift), so QTR3, YEAR3 and WEEKDAY3
  align to 1960. Shift index, SAME alignment, fractions, the fuzzed floor, the
  range 01JAN1582..31DEC20000 and the continuous count follow rules measured
  on SAS 9.4 M9, written in the engine's comments (functions.zig "interval
  engine", `Iv`, `ivSameValue`, `intnxValue`, `intckValue`). Do not replace
  one by a reading of the Functions Reference without a real-SAS case.
  Check: functions.zig test "BUG-datefnshift: interval engine ... (D-037)";
  tests/corpus/intnx_shift_same.sas, intnx_boundary_time.sas,
  intnx_range_limits.sas.
- D-038 **POWER WITH A SUPPLIED THRESHOLD AND AN ESTIMATED SCALE RUNS THE D-036
  BETA ITERATION WITH THE SECOND SHAPE HELD AT ONE — WARNED ALWAYS**
  (2026-12-02, FEAT-univ-distributions; user rule as D-033). POWER(THETA=v
  SIGMA=EST [ALPHA=v]) and BETA(THETA=v SIGMA=EST BETA=1) use
  univ_beta_threshold.zig with the D-036 start and bounds and log "WARNING:
  POWER(SIGMA=EST): the estimates may differ from SAS 9.4." (BETA(SIGMA=EST)
  for the beta spelling). Do NOT bring back the range-based scale rule (scale
  = range + min(0.002, excess/10)) for a single sample: it omitted 58 of 211
  M9 fits. PARETO(THETA= SIGMA=v) takes ridge steps, no simplex fallback.
  Check: tests/corpus/stat_univ_fit_power_theta_supplied.sas;
  univ_endpoint_fit.zig tests (testdata/univ_endpoint_power_dev3_cases.txt).
- D-039 **ONE SAS CALENDAR (src/calendar.zig): GREGORIAN, WITHOUT 29 FEBRUARY
  IN 4000, 8000, 12000, 16000 AND 20000** (2026-12-02, BUG-leap4000; measured
  on SAS 9.4 M9). functions.zig, format.zig, io.zig and eval.zig all call
  calendar.zig. Do NOT add another conversion. Kept as SAS has it: YRDIF and
  DATDIF on the ACT bases count plain Gregorian days (4000 is a leap year).
  NOT changed: outside 01JAN1582..31DEC20000 SAS returns missing or asterisks
  and opensas computes; five-digit years in date formats; WEEK(date,'V') for
  31DEC8000; the DATETIME18. year width.
  Check: calendar.zig test; tests/corpus/date_leap4000.sas.
- D-040 **%SYSFUNC TYPES EACH ARGUMENT BY THE FUNCTION'S SIGNATURE: NUMERIC
  ARGUMENTS ARE %SYSEVALF EXPRESSIONS, CHARACTER ARGUMENTS ARE LITERAL**
  (2026-12-02, BUG-sysfuncifc, GAP-sysfuncmore; about 200 SAS 9.4 calls).
  src/sysfunc_args.zig holds the signature table and the evaluator (rules in
  its header); %SYSEVALF shares the evaluator (src/macro.zig). A function NOT
  in the table keeps the old rule plus evaluation (no ERROR): add a row
  rather than widening that default. A %PUT whose resolution raised an ERROR
  still writes its line, and a failed %EVAL resolves to nothing, not 0
  (replaces NOTE-puttevalpartial). Still different: a comma inside a quoted
  string splits the argument list.
  Check: tests/corpus/macro_sysfunc_*.sas, macro_sysevalf_shared.sas.
- D-041 **TIMEVALUE AND SAVINGS USE THE METHOD MEASURED ON SAS 9.4 M9; ONE KNOWN
  RESIDUAL WITH SEVERAL RATE CHANGES IS ACCEPTED** (2026-12-02,
  BUG-datefnshift; coordinator's decision). The Functions Reference gives no
  method; the measured one is in the comment above functions.zig `timeValue`.
  KNOWN RESIDUAL, accepted, no warning: with TWO OR MORE rate changes SAS adds
  a whole period to the next rate's first period at junctions not identified;
  opensas compounds, so the result is higher by at most rate1/N * rate2/N
  relative per junction (the manual's five-rate SAVINGS example: 8665.5059376
  in SAS, 8665.8051623 here). Do not tune a constant to that example; replace
  the floating-point period count only with an arithmetic that reproduces the
  structured probe. Check: tests/corpus/fin_timevalue_rules.sas; "(D-041)" test.
- D-042 **INTERVAL NAMES ARE THE ONES SAS 9.4 M9 TAKES; WEEKU, WEEKW AND QTRV
  ARE NOT AMONG THEM** (2026-12-02, BUG-intervalnames; reverses GAP-weekuw and
  the QTRV part of doc-finder tick139; about 120 candidates run on SAS). The
  table is functions.zig `iv_names`. Add a name only with a SAS run. An
  invalid name is missing with a note and INTTEST 0; the WEEKU/WEEKW FORMATS
  and WEEK(date,'U'/'W') are unaffected. Retail calendars R445/R454/R544
  YR/QTR/MON (`retailName`) follow the D-037 unit rules. NOT done: OBS, DTOBS.
  Check: functions.zig test "BUG-intervalnames: ..."; tests/corpus/
  intnx_interval_names.sas, intnx_weekuw.sas, dt_isoweek_intervals.sas.
- D-043 **UNIVARIATE TRADITIONAL GRAPHS: ANNOTATE= IS NOT DRAWN, AND PROCEDURE
  OUTPUT HAS NO PAGE MODEL** (2026-12-02, FEAT-base-stat-graphics). ANNOTATE=
  is accepted, its data set must exist (rc 1), and it is unused without a
  traditional graph, as in SAS; with one (ODS Graphics off, GOUT=) the step
  is a loud gap (rc 2). Do NOT draw the annotation: no reference for the
  annotate functions is in the tree and no SAS result could be checked.
  PAGE MODEL: procedures write one continuous listing; a line printer plot
  that SAS breaks across pages is a loud gap. Not built: (B) page breaks
  inside the plot code only (silently wrong after other tables); (C) a page
  model for every procedure's listing: a ticket of its own, a product goal.
  Check: tests/corpus/stat_graphics_univ_annotate*.sas, stat_univ_plots_*gap*.sas.
- D-044 **OUTPUT DATA SET ATTRIBUTES AND CHARACTER LENGTHS FOLLOW SAS 9.4 M9
  RUNS, NOT THE STORED VALUES** (2026-12-02, GAP-sysinfometa,
  GAP-charlenunknown). PROC COMPARE reads label, type, format, informat and
  length (&SYSINFO bits), so a producer that drops one makes a comparison
  read lower than SAS. Pinned against SAS PROC CONTENTS OUT= for MEANS/SUMMARY
  OUTPUT, TRANSPOSE, RANK, APPEND, DATASETS MODIFY, the DATA step, ARRAY
  `$[w]` and CONTENTS OUT= itself; a step without OUT= writes WORK.DATAn.
  PROC SQL computed columns: `sqlExprLen` (src/sql.zig) lists the pinned
  shapes; anything else stays unrecorded (COMPARE warns, bit 16). Never guess
  a length from the stored values: a recorded length truncates. Unpinned
  producer shapes stay fail-loud.
  Check: tests/corpus/procout_attrs_*.sas, sql_computed_lengths.sas,
  array_char_lengths.sas, datan_no_out.sas, contents_out_columns.sas.
- D-045 **PROC COMPARE OUT=, BY AND ID ORDER FOLLOW SAS 9.4 M9 RUNS**
  (2026-12-02, GAP-comparemore). OUT= is `_TYPE_`, `_OBS_`, BY, ID, then the
  compared variables; DIF rows alone by default (it used to be BASE rows, a
  silent difference); the option is OUTPERCENT, not OUTPCT. KEPT FAIL-LOUD on
  purpose: unsorted ID input without NOTSORTED, BY NOTSORTED, a BY variable
  missing from the comparison data set, OUT= with a character variable of
  unrecorded length. NOT changed: SAS resets &SYSINFO when the next step is
  read, opensas later; an unsorted BY leaves &SYSINFO 0 in SAS and 32768
  here (never lower). [files: src/proc.zig, src/format.zig]
  Check: tests/corpus/compare_out_layout.sas, compare_by_id_order.sas.
