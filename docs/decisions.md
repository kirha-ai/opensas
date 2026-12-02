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
- D-030 **DISPLAYED NUMBERS ROUND A VALUE JUST BELOW A DECIMAL TIE UP — LIVE SAS
  9.4 M9 REVERSES BUG-wdroundtie** (2026-11-30, FEAT-base-stat-results). The
  old ruling rounded the exact stored double, so `put(2.675,8.2)` gave 2.67.
  Real SAS 9.4 M9 prints 2.68, and rounds all ten "below tie" literals of that
  ticket up, in w.d, COMMA, DOLLAR, Z and BEST alike; a PROC UNIVARIATE
  corrected sum of squares stored one ulp below 46.69674375 prints 46.6967438.
  Rule (format.zig `scaledRoundExact`): with y = |x|·10^d and R the integer
  above the tie, round up when R − (y + 0.5) < (4/3)·2⁻⁵²·R. Measured with
  HEX16. input 0–8 ulps below 94 ties; exact at d = 0 from 0.5 to 1e14.
  Except: for d > 0 SAS scales in floating point with an error this
  exact-arithmetic rule does not reproduce — a double that is not the nearest
  one to the tie and lies 1.3e-16..3.2e-16 (relative) below it can go the
  other way (14 of 8,640 probed; 17 of 3,600 at 14–15 significant digits).
  Check: format.zig test "w.d and BEST round a double just below a decimal tie
  up"; tests/corpus/fmt_round_below_tie.sas.
  [files: src/format.zig]
- D-031 **PROC PRINT OF A DATA SET WITH NO OBSERVATIONS PRINTS NOTHING** (2026-11-30,
  FEAT-base-stat-results; reverses the undocumented "tick155 0-obs" habit of
  printing the bare column header). Real SAS 9.4 M9: empty listing — no title,
  no header, with and without NOOBS — and `NOTE: No observations in data set
  WORK.E.` in the log. A misspelled VAR/ID/SUM name is still an ERROR.
  Check: tests/corpus/print_0obs_sum.sas, tests/corpus/po_sort_empty.sas,
  tests/corpus/supplemental/stat_results_univ_empty_output.sas.
  [files: src/main.zig]
- D-040 **%SYSFUNC TYPES EACH ARGUMENT BY THE FUNCTION'S SIGNATURE: NUMERIC
  ARGUMENTS ARE %SYSEVALF EXPRESSIONS, CHARACTER ARGUMENTS ARE LITERAL**
  (2026-12-02, BUG-sysfuncifc; SAS 9.4 runs of about 200 calls).
  Why: `%sysfunc(ifc(2=2,yes,no))` was `no` at status 0. SAS evaluates a
  NUMERIC argument as an expression (comparisons with character operands,
  AND/OR/NOT, chained comparisons, missing values, date literals, `10x` hex,
  `1d3`), passes a CHARACTER argument through untouched (`length(1+1)` is 3,
  `ifc(1,2=2,no)` is `2=2`, `reverse(010)` is `010`), and treats a CAT-family
  argument as a number when it evaluates to one, text otherwise, silently.
  A numeric argument that is not a number is two ERROR lines ("Argument n to
  function F referenced by the %SYSFUNC or %QSYSFUNC macro function is not a
  number." / "Invalid arguments detected in %SYSCALL, %SYSFUNC, or %QSYSFUNC
  argument list. ...") and the call yields `.`, or nothing for a character
  function; later steps run.
  How: src/sysfunc_args.zig holds the signature table (`signatures`, plus
  functions.unary_math) and the evaluator. A function NOT in the table keeps
  the old rule plus evaluation (number if it evaluates to one, else text, no
  ERROR) — add a row rather than widening that default.
  Arithmetic results are carried as SAS carries them, as BEST32. text: at
  most 16 characters of a non-integer, cut not rounded (`0.1+0.2=0.3` is 1,
  `1/3*3=1` is 0, `1+8e-15=1` is 1).
  %SYSEVALF uses the same evaluator (GAP-sysfuncmore): its result is the
  BEST32. text (`%sysevalf(1/3)` is 0.33333333333333), a lone operand comes
  back as written (`%sysevalf(1e-7)` is 1e-7), INTEGER/CEIL/FLOOR carry the
  1e-12 fuzz, and a character operand outside a comparison is SAS's ERROR
  "A character operand was found ... The condition was: <expr>".
  A %PUT whose own resolution raised an ERROR still writes its line, after
  the ERROR, and a failed %EVAL resolves to nothing, not 0 (SAS:
  `%put A=[%eval(3.5)];` is `A=[]`). This replaces NOTE-puttevalpartial.
  Still different: a comma inside a quoted string splits a %SYSFUNC argument
  list (needs %STR to mask quotes first); unknown functions and unknown
  output formats yield `.`/the raw value where SAS yields nothing.
  Check: sysfunc_args.zig test; macro.zig test "GAP-sysfuncmore: %sysevalf
  shares the %sysfunc evaluator"; tests/corpus/macro_sysfunc_expr_args.sas,
  macro_sysfunc_arg_notnum.sas, macro_sysevalf_shared.sas.
  [files: src/sysfunc_args.zig, src/macro.zig]

- D-032 **GAMMA(THETA=EST) USES THE SAS NEWTON ITERATION WITH THOM'S VALUE AS
  THE DEFAULT STARTING SHAPE — A KNOWN, MEASURED DIVERGENCE** (2026-12-01,
  FEAT-univ-distributions; user decision). SAS 9.4 M9 fits the threshold by
  Newton steps on the profile likelihood in (theta, alpha) from theta =
  minimum − 0.1; plain Newton steps reproduce M9 iterates to ten digits when
  ALPHAINITIAL= supplies the start. Without ALPHAINITIAL= M9 starts from a
  shape 0.2–0.9% above the conditional estimate, a function of the log-mean
  gap that is not identified (not Thom, Greenwood–Durand or the exact
  estimate). opensas starts from Thom's value instead. Because SAS stops at a
  loose tolerance (decrement ≤ 1e-8·|logL|), the different start shows in the
  results. Measured on 190 invented samples against M9 without ALPHAINITIAL=:
  of 143 samples SAS fits, relative difference (largest of theta/range, sigma,
  alpha) < 1e-6 in 24, < 1e-5 in 48 more, < 1e-4 in 41, < 1e-3 in 19, larger
  in 8, and 3 get the warning instead; of 47 samples where SAS warns
  ("Estimate of ALPHA may not be valid.") opensas also warns in 28 and prints
  a fit in 19. Steps from indefinite points and bound-limited steps follow the
  beta-scale rules and are not confirmed for gamma; arbitrary ALPHAINITIAL=
  values far from the estimate can therefore also differ. Do NOT tune the
  start or a tolerance to one sample: identify the M9 default start (probe:
  ALPHADELTA= sweeps expose successive iterates) and replace the `ponytail:`
  line. The previous code (likelihood scan) printed shapes near 1e12 on
  samples where SAS reports a boundary fit.
  Every GAMMA(THETA=EST) request, with or without ALPHAINITIAL= and
  whichever other parameters are supplied, writes one log line
  "WARNING: GAMMA(THETA=EST): the estimates may differ from SAS 9.4."
  (user decision 2026-12-01). The listing, the values and the exit status are
  unchanged; do not remove the warning until the M9 default start and the
  unconfirmed step rules above are identified.
  Check: univ_gamma_threshold.zig test "gamma threshold iteration reproduces
  SAS M9 iterates from a supplied starting shape";
  univ_distribution_fit.zig test "UNIVARIATE estimated thresholds SAS M9
  lognormal gamma Weibull" (the warning);
  tests/corpus/stat_univ_fit_gamma_threshold_iteration.sas.
  [files: src/stat/univ_gamma_threshold.zig, src/stat/univ_distribution_fit.zig]

- D-033 **WEIBULL(THETA=EST) RETURNS THE STATIONARY POINT UPHILL FROM THE SAS
  START, OR THE SAS BOUND, OR NO CURVE — NEVER THE LAST POINT OF A SEARCH**
  (2026-12-01, FEAT-univ-distributions; user ruling: completely wrong results
  must be fixed, small deviations may stay with a warning). Measured facts
  about SAS 9.4 M9 (MAXITER=k prints the k-th iterate, k >= 5): it iterates
  in (theta, log sigma, 1/c) with Newton steps, an identity ridge that is
  halved after a successful step, and a line search; theta starts at
  minimum - |minimum|/2 and is kept <= minimum - 0.001; after 50 iterations it
  prints the current point without a warning. Its starting scale and shape,
  the first ridge and the line-search rule are NOT identified, so the path is
  not reproduced. On 240 invented samples M9's printed point is not a
  stationary point in 63 (typically data far from zero relative to their
  range: theta stays near minimum/2 with shapes of 50-350).
  opensas (univ_weibull_threshold.zig) climbs the profile likelihood from
  theta = minimum - |minimum|/2: first stationary point uphill; the bound
  minimum - 0.001 with conditional scale and shape when the likelihood still
  rises there; no curve (WARNING + NOTE, step continues, rc 0) when it rises
  without limit away from the data (search limit 1e4 sample ranges). Supplied
  SIGMA= or C= use the same rule. Every request also writes
  "WARNING: WEIBULL(THETA=EST): the estimates may differ from SAS 9.4."
  Measured against M9 (relative difference: theta/range, sigma, c):
  no supplied parameter, 239 samples — where M9 is stationary or on the bound
  (176): identical < 1e-6 in 149, < 1e-3 in 21, different in 6 (M9 took the
  other of two local maxima or stopped loosely on a flat likelihood); where
  M9 is unconverged (63): opensas prints a stationary/bound fit in 48 and no
  curve in 15. The previous likelihood scan printed shapes above 1000 or
  thresholds beyond 100 ranges in 41 of the 239 and stopped the step with an
  error in 33. C= supplied, 100 samples: 95 identical, 4 < 1e-3, 1 different.
  SIGMA= supplied, 100 samples: 73 identical, 8 < 1e-3, 19 different (two
  local maxima; in 3 of them the previous scan agreed with M9).
  Do NOT pick between two maxima by tuning to samples and do NOT print an
  unconverged point: identify the M9 start and ridge schedule and replace the
  module (`ponytail:` line there).
  ACCEPTED DIFFERENCES (user decision 2026-12-01): the current behaviour is
  kept, with the existing warning, and replaying the M9 iteration path is not
  pursued. Accepted as they stand: (a) the 63 of 239 no-supplied-parameter
  samples where M9 prints an unconverged iterate — opensas prints a fit in 48
  (relative difference from the M9 printout: median 720%, every one above 1%;
  opensas has the higher likelihood in all 48) and omits the curve in 15;
  (b) the choice between two local maxima, which differs from M9 in 19 of 100
  samples with SIGMA= supplied. These are not open defects; do not reopen
  them without a new user decision.
  Check: univ_weibull_threshold.zig test "Weibull threshold fits match SAS M9
  where its iteration converges"; univ_distribution_fit.zig test "UNIVARIATE
  estimated thresholds SAS M9 lognormal gamma Weibull" (the warning);
  tests/corpus/stat_univ_fit_weibull_threshold_profile.sas.
  [files: src/stat/univ_weibull_threshold.zig, src/stat/univ_distribution_fit.zig]
- D-034 **FREQ EXACT CONFIDENCE LIMITS DIFFER FROM SAS 9.4 IN MEASURED WAYS:
  RELRISK WARNS, OR AND COMOR ARE ACCEPTED SILENTLY, HUGE COUNTS STAY AN
  ERROR** (2026-12-01, FEAT-freq-exact; user decisions). Nothing here changes
  a value, the listing or the exit status.
  (a) EXACT RELRISK, METHOD=SCORE, NOSCORE or SCORE2: a request that reports a
  limit other than the structural 0 or infinity writes, once per PROC FREQ
  step (never per table, stratum or BY group), "PROC FREQ EXACT RELRISK: the
  exact confidence limits for the relative risk may differ from SAS 9.4."
  No narrower condition holds. On 38 ordinary 2x2 tables at alpha=.05 every
  finite SCORE and SCORE2 limit differed from M9 beyond 1e-12: SCORE 128 of
  128 (26 at four decimals, largest relative difference 5.6e-4), SCORE2 134 of
  134 (21 at four decimals). NOSCORE differed in 14 of 57 finite limits (6 at
  four decimals) and in 6 places where M9 prints a value near 4e-6 (or its
  reciprocal) and opensas the structural limit. On fully opposing tables
  (0,n1;n2,0) NOSCORE and SCORE agree with M9 in about 70% of 324 limits and
  SCORE2 in none of the finite ones. Cause: M9 inverts with a bisection that
  stops within 1e-6 in probability and maximises the nuisance parameter with
  an undocumented search that falls back to a 0.001 grid value on parts of
  the range; opensas maximises as the manual defines (pp. 189-194, 205).
  SCORE and SCORE2 report the OUTERMOST boundary of the accepted ratios
  (fixed 2026-12-02), as the manual defines the limits (p. 190). The score
  orderings depend on the ratio, so neither the one-sided nor the two-sided
  p-value is monotone in it, and the boundary nearest the estimate was up to
  37% away from the M9 limit (SCORE, 5 8 / 0 13, alpha=.1, lower: M9 1.5499,
  formerly 2.0216; SCORE2, 0 4 / 2 2: M9 1.6911, formerly 1.4793). NOSCORE
  orders the tables independently of the ratio and is not affected.
  Measured on 90 held-out tables at alpha .01, .05, .1, .2, .3, .5:
  SCORE, 1885 finite limits, differences above 1e-2 relative fell from 80 to
  10 (above 1e-3: 101 to 31); SCORE2, 1884 limits, above 1e-3: 91 to 9.
  What remains above 1e-2: M9 itself stops at an inner boundary although a
  farther accepted ratio exists, so opensas reports the wider, documented
  interval (SCORE 9 limits, largest 0 2 / 2 3, alpha=.5, upper: M9 .9831,
  opensas 1.3195; SCORE2 5 limits, largest 5 6 / 3 0, alpha=.1: M9 1.0898,
  opensas 1.2465). M9 finds its outer boundaries with a second search that
  walks outward from the first root in steps of 1e-6 times 2**k - 1 and
  bisects where the tail set changes or the p-value rises; it reaches most
  gaps but not all. That search is not reproduced: do not "fix" these cases
  by shortening the scan (ReentryScan: a factor of two beyond the first
  boundary, an eighth of the table budget per scan).
  Exact RISKDIFF limits (SCORE and SCORE2) had the same defect and use the
  same scan on the difference itself (reach 0.7): on the same 90 tables at
  alpha .05 and .2, 30 of 1440 limits differed from M9 at four decimals, by
  up to 0.10 (4 3 / 0 2, SCORE2, alpha=.2: M9 -0.1019, formerly 0.0000); 10
  remain, 8 of them wider than M9 for the reason above (largest 0.052) and
  2 that were there before (10 0 / 2 1, SCORE2, alpha=.2: M9 0.0667,
  opensas 0.0000). Exact RISKDIFF carries no warning.
  Check: tests/corpus/stat_freq_exact_relrisk_score_outermost.sas,
  stat_freq_exact_relrisk_score2_outermost.sas and
  stat_freq_exact_riskdiff_outermost.sas.
  NOSCORE limits of 0 or infinity also warn when the event count they
  belong to is positive (2026-12-02; before, a request whose limits were both
  structural was silent). opensas reports them when the table with no events
  in either row is in the ordered tail, as the supremum requires. M9 keeps
  the nuisance risk above about 1e-6 and then sometimes finds a root: on the
  90 held-out tables at six alpha levels it printed a lower limit near 3e-6
  in 127 of 456 such places and an upper limit between 1.0e5 and 4.6e5 in 45
  of 456 (the "6 places" above, measured properly); in the rest it is
  structural too. Which places M9 fills depends on its search path and is
  not reproduced, so the values stay and every such place warns.
  Check: tests/corpus/stat_freq_exact_relrisk_noscore_structural_warning.sas.
  (b) Exact odds ratio limits (EXACT OR, also through EXACT MEASURES) and
  exact common odds ratio limits (EXACT COMOR) also differ from M9 and carry
  NO warning: the user accepts these differences. M9 stops its root search
  short of the root: 31 of 42 single-table limits and 95 of 144 stratified
  limits differed, all between 1e-11 and 2.2e-7 relative, one visible at four
  decimals (234.9964 against 234.9965). opensas returns the root (checked to
  40 digits for 3 1 / 1 3). Do not add a warning for them.
  (c) Exact requests on integer counts beyond the supported range keep
  stopping with an ERROR (EXACT RELRISK, RISKDIFF, BARNARD and the enumerating
  tests above a 32-bit table total), although M9 writes a "not enough memory"
  warning and continues: the user decided the loud stop stays. Exceptions
  already matching M9: noninteger tables warn once per step, EXACT OR warns
  when a margin exceeds 2147483647, EXACT BINOMIAL computes up to 2**53.
  Do NOT silence the RELRISK warning by tuning a tolerance to one table, and
  do NOT widen it to requests without measured differences. Remove it only
  when the M9 search is reproduced on the probe set (three pinned cases wait
  in tests/corpus/pending/stat_freq_rr_antidiagonal_*).
  Check: tests/corpus/stat_freq_exact_sas_divergence_warning.sas (two warning
  steps; quiet OR over BY groups, COMOR, FISHER/PCHI/RISKDIFF/BARNARD, EQOR,
  BINOMIAL).
  [files: src/stat/freq_exact_public.zig, src/stat/freq.zig]

- D-035 **POLYCHORIC FITS: A SEPARATED TABLE PUBLISHES THE VALUE THE ITERATION
  ENDS ON, WITHOUT A WARNING; FIVE ROUNDING-DRIVEN DIFFERENCES FROM SAS ARE
  ACCEPTED** (2026-12-01, FEAT-corr-advanced and EPIC-base-stat-complete; user
  rulings). PROC CORR POLYCHORIC and PROC FREQ PLCORR share one scoring kernel
  (corr_polychoric.zig): SAS 9.4 M9 CONVERGE= sweeps give the same FREQ and
  CORR iterate, standard error and LR chi-square at every iteration on regular
  tables (to 1e-15). They part only where rounding decides a step; the two SAS
  procedures also part from each other there.
  (1) PUBLISHED BOUNDARY VALUE. On a separated table (no concordant or no
  discordant pair of occupied cells) the estimate runs to +/-1 and M9 prints
  1 - 10^-k; k is decided by likelihood comparisons inside their own rounding
  (rotating the input rows of one table changes M9 CORR from 0.99999 to
  0.9999; on 120 invented staircases M9 FREQ and M9 CORR print different k on
  2 and differ by 1e-14..5e-7 on 49 more). Both procedures used to stop with
  "polychoric boundary information is unresolved"; they now publish the
  converged iterate (`publish_rounded_boundary`), no warning, no note. Still
  loud: a projection that reaches exactly +/-1 and a step with no finite
  likelihood (same message), and ordinary nonconvergence (SAS warning text).
  Measured on the 111 fits that used to stop (54 frequency-family points with
  the six reordered tables, the shifted staircase, 56 of 360 invented
  staircases), CONVERGE=1e-6: CORR vs M9 CORR — 90 identical on every field,
  21 differ in Corr only, largest 1.3e-4 (-0.9999 vs -0.99977217215162);
  FREQ vs M9 FREQ — 84 identical in Corr and ASE, 27 differ in Corr only,
  largest 1.3e-4. N, StdErr = 0 and the LR chi-square agree in all 111. The
  same kind of difference exists on tables that never stopped: 1 of the other
  304 staircases prints -0.9999 here and -0.99952794185643 in M9 (3.7e-4,
  both procedures). The largest difference known is 9.9e-4, PROC CORR on one
  4x4 table (-0.999 here and in M9 FREQ, -0.99999 in M9 CORR; corr.zig test
  "CORR publishes the boundary value ...").
  Accepted without a warning, not reproducible short of a bit-for-bit copy of
  the SAS arithmetic:
  (2) SPARSE TABLES, one rare occupied corner (probability near 1e-11, formed
  in M9 by subtracting normal probabilities near 1, so it moves in steps of
  2^-53 and those steps decide M9's step halvings). Ten probe tables, |Corr
  difference| by CONVERGE=: 1e-2 up to 1e-6 (3 of 10 outside 5e-8 on any
  field); 1e-3 within 1e-7; 1e-4 (default) 2 of 10, 2e-6 and 6e-5; 1e-5 6 of
  10, 2e-6..2e-5; 1e-6 8 of 10, 3e-7..2e-5 (median 2e-6); 1e-10 within 8e-8.
  M9's own answers at 1e-6, 1e-8 and 1e-10 differ by up to 3e-6. PROC FREQ on
  the same tables: Value and ASE agree at the 4 listing decimals on 8 of 10 at
  the default, the other two differ in the last digit or in Z.
  (3) NEAR-BOUNDARY FITS (the last step divides by an information pivot near
  0.03): 44 of 360 invented staircases differ in Corr by 5e-8..1.1e-6 (median
  1.3e-7) in CORR, 44 of 360 by up to 8e-7 in FREQ; StdErr and LR agree.
  (4) LR CHI-SQUARE AFTER ONE OR TWO STEPS (CONVERGE=0.99 MAXITER=1,
  CONVERGE=0.3 MAXITER=2) on rare-corner tables: 12 of 130 fits differ in
  LRChiSq by 9e-6..5e-4 with Corr within 4e-8 and StdErr, Wald inside 1e-4
  relative (the rare cell probability of the final state rounds differently).
  (5) SAS PROBBNRM FAILURE NEAR A ZERO THRESHOLD. The DATA step function
  returns missing for |h| below about 1e-13 with r near +/-1, e.g.
  PROBBNRM(0, -2.6, 0.999); the same failure occurs inside M9 CORR and FREQ
  when a margin splits exactly 50/50 and the fit approaches the boundary, and
  M9 then prints 1 - 1e-14 (1 of 360 staircases; 0.99994982 here). The failure
  region and M9's handling are not identified, so it is not emulated.
  Do NOT fit the number of nines, a tolerance or a cell probability to any of
  these tables: (1) to (4) need the SAS rounding of every intermediate value,
  (5) needs the SAS routine.
  DROPPED PROBE POINTS. The first campaign's failing probe programs are not in
  the tree. Points whose data sets are absent were dropped and never measured:
  boundaries reflected-1..3 and double-upper upper-05, -09, -19, -20. Every
  other ticket figure was re-measured on rebuilt grid points and on invented
  tables (60 double-upper, 360 staircases).
  No program for these accepted differences is kept in tests/corpus/pending/:
  that directory holds only cases that must still be fixed, and a fixed one
  moves to tests/corpus/supplemental/ (user ruling 2026-12-01).
  Check (passing): tests/corpus/supplemental/stat_polychoric_boundary_published.sas,
  stat_freq_plcorr_boundary_published.sas; corr.zig tests "CORR publishes the
  boundary value when rounding decides the last projection (D-035)" and "CORR
  four-level staircase reports the iteration cap and then publishes its
  boundary value"; freq_tests.zig test "PLCORR publishes the boundary value
  when rounding decides the last projection (D-035)".
  [files: src/stat/corr_polychoric.zig, src/stat/corr_advanced.zig,
  src/stat/corr.zig, src/stat/freq_tests.zig, src/stat/freq_tests_execute.zig]

- D-036 **BETA(THETA=EST) USES THE SAS NEWTON/RIDGE ITERATION IN (THETA,
  SIGMA, ALPHA, BETA) FROM THE FOUR-MOMENT START — REPRODUCED IN PART, WARNED
  ALWAYS** (2026-12-01, FEAT-univ-distributions; user ruling: completely wrong
  results must be fixed, small deviations may stay with a warning). All eight
  THETA=EST masks (SIGMA=, ALPHA=, BETA= each supplied or estimated) go
  through src/stat/univ_beta_threshold.zig; the simplex search is no longer
  used for beta with an estimated threshold. Measured facts about SAS 9.4 M9
  (rules listed in the module header): the iteration is the one of the beta
  scale fit (Newton on the observed information, ridge ||H||/32 quadrupled
  until positive definite when indefinite or ill-conditioned, half the
  distance to a bound, 50 iterations); start = supplied values, else the
  four-moment shapes and width (range + 0.1 when the width does not exceed
  the range); threshold start = first-moment threshold mean -
  sigma*alpha/(alpha+beta), or the midpoint of (maximum - sigma, minimum)
  when that is outside; bounds theta <= minimum - min(0.001, gap/10), sigma
  >= range + min(0.002, excess/10), shapes >= 0.001. M9 works in the data
  units, so for data far from zero the threshold barely moves and M9 prints
  that unconverged point; opensas reproduces those printouts rather than a
  better likelihood maximum.
  Two rules are inferred from outcomes, not from iterates, and marked in the
  module: (a) a small-gain stop with the upper endpoint on the largest
  observation is a likelihood pole -> no curve (M9: no curve in 88 of 88);
  (b) `ponytail:` when the first-moment threshold is not below the minimum
  and the run from the midpoint ends neither Newton-converged nor on a bound,
  the iteration is repeated from the upper threshold bound (M9 reports that
  bound in 25 of 27 such samples; its own path there is not identified).
  When the four-moment equations have no solution (the shape total or its
  denominator is negative) M9 starts from the same formulas with the
  absolute value of the total: of 102 such M9 fits 54 are reproduced to nine
  digits and 42 within 1e-3 (one differs, five get no curve).
  The same start now also feeds the supplied-threshold scale iteration
  (univ_beta_fit.zig, masks with BETA= supplied), where it had no start or
  the range + 0.1 fallback: on 900 earlier samples of those two masks the
  count went from 500 identical, 30 small, 6 large/gross, 12 no curve and 6
  curves M9 does not print to 533 identical, 11 small, 4 no curve, none else.
  NOT identified: M9's exact stopping point on a bound (differences of
  1e-6..1e-4 in the shapes), and why M9 fails on some samples where this
  iteration converges, or converges on some where it hits the limit.
  Held-out measurement, 640 invented samples over the eight masks, generated
  after the last rule was fixed (relative difference: theta/range, sigma,
  alpha, beta): of 260 M9 fits — identical < 1e-6 in 143, < 1e-3 in 95,
  larger in 6 (five between 0.1% and 0.3% on flat likelihoods; one of 35%
  with nothing supplied, M9 more likely by 0.02 log-likelihood units), no
  curve in 16; of 380 samples M9 does not fit — no curve in 348, a curve in
  32 (all within 25 sample ranges, shapes below 72). The previous code on
  the same samples: identical 18, < 1e-3 66, larger 29 (13 above 100%, 12
  between 10% and 100%), no curve 147; a curve in 94 of the 380, 7 of them
  with an endpoint beyond 100 ranges or a shape above 1000.
  Roughly a tenth of M9's printouts are not stationary points (data far from
  zero); nearly all of those are reproduced. On an earlier held-out set one
  fit differed by 98%: M9 on the threshold bound with the higher likelihood,
  opensas at an interior local maximum.
  Supplied threshold with scale and second shape estimated (ALPHA= supplied
  or not; 2026-12-02): the same iteration with the threshold held, start
  scale = four-moment width when it exceeds the range and the largest
  offset maximum - theta, else max(range, offset) + 0.1; the simplex search
  is no longer used for these two masks; without a four-moment start (fewer
  than four observations) there is no curve, as M9. The simplex gave second shapes of 2-10 where M9 gives 85-105.
  Held-out, 300 invented samples generated after the change: of 77 M9 fits —
  identical < 1e-6 in 61, < 1e-3 in 9, larger in none, no curve in 7; of 223
  samples M9 does not fit — no curve in 209, a curve in 14. The simplex on
  the same samples: identical 2, < 1e-3 34, larger 8, no curve 33; a curve
  in 43 of the 223 (one with a second shape of 1.6e7). Each such request
  writes "WARNING: BETA(SIGMA=EST BETA=EST): the estimates may differ from
  SAS 9.4." Check: univ_endpoint_fit.zig test "beta with supplied threshold,
  scale and second shape estimated, reproduces SAS M9";
  tests/corpus/stat_univ_fit_beta_theta_supplied.sas.
  SIGMA= not above the sample range: two NOTEs ("The beta scale parameter
  (SIGMA) must be greater than <range, BEST12.>." and the not-drawn NOTE), no
  curve, step continues — as M9.
  Beta and power function, an observation on or outside a supplied
  endpoint (2026-12-02): M9's ERROR line ("The smallest value of <var> is
  less than or equal to the threshold parameter (THETA) for the beta fit." /
  "The largest value of <var> is greater than or equal to the upper
  threshold (THETA + SIGMA) for the beta fit."; "power function" for POWER),
  the NOTE naming the limit and the not-drawn NOTE; only that curve is
  omitted, the step goes on, the run ends with a non-zero rc (recoverable
  error). Before, opensas stopped the step with its own text. Check:
  tests/corpus/stat_univ_fit_endpoint_support.sas.
  Hold on a bound (2026-12-02): a threshold or scale resting on its bound
  whose step would point outward stays held and the step is solved again
  without it. Before, such a parameter was released whenever its score
  pointed inward, the joint step pushed it out again, and the iteration
  cycled to the limit (the main cause of M9 fits opensas omitted). Fresh
  held-out batch, 800 invented samples over the eight masks generated after
  the rule was fixed: of 327 M9 fits, no curve in 25 -> 17, identical 191 ->
  195, < 1e-3 107 -> 111, larger 4 -> 4 (same four samples); of 473 samples
  M9 does not fit, a curve in 52 -> 54; no curve with an endpoint beyond 100
  ranges or a shape above 1000 before or after. What separates the extra
  curves from the recovered fits is not identified.
  Score condition on the small-gain stop (2026-12-02, INFERRED): a stop on
  a small gain from an indefinite point is an estimate only when no score
  of an iterated parameter exceeds 0.003 (`small_gain_score`); otherwise the
  iteration goes on (usually to the limit: no curve). Measured: curves
  opensas printed where M9 prints none were small-gain stops in 71 of 83
  cases (three batches); M9 prints exactly the small-gain point only for
  data of the order 1e6 (53 of 53 exact matches), with a largest score of at
  most 0.0023; at small-gain stops M9 does not print, the largest score is
  0.0037 or more (mostly 0.01..25, tiny steps under a ridge of 1e3..1e8).
  0.003 is the middle of that gap, not a documented constant; M9's real
  test is probably a gradient test of unknown form (a pure score stop
  without the gain test agrees best near 0.0013). Batches not used to find
  the rule: 800 samples, eight THETA=EST masks — curves where M9 has none
  45 -> 20, omitted M9 fits 13 -> 13, identical 209 -> 210, larger
  differences unchanged (2); 300 samples, supplied threshold — 14 -> 1,
  nothing else changed. Batch generated after the rule was fixed, 800
  samples over ten masks: 34 -> 15, omitted 13 -> 13, identical 221 -> 223,
  no difference above 1e-3 before or after. On the older 640-sample set the
  35% flat-ridge sample and one other 10-100% difference now get no curve
  (M9 goes on from that point and fits; opensas reaches the limit). The
  power fits of D-038 use the same test (12 -> 8 curves M9 does not print
  on its 460 samples, fits unchanged). Do NOT move the value for a sample;
  replace it only with M9's measured test. Check: univ_endpoint_fit.zig
  test "beta iteration: a small-gain stop with a large score is not an
  estimate (SAS M9 prints no curve)".
  A fitted endpoint that lies on an observation to rounding is the pole: no
  curve with M9's WARNING and NOTE (opensas stopped the step with an error;
  tests/corpus/stat_univ_fit_beta_endpoint_pole.sas, M9 prints no curve).
  Every BETA(THETA=EST) request writes one log line
  "WARNING: BETA(THETA=EST): the estimates may differ from SAS 9.4."
  No curve = M9's own WARNING "One or more parameters for the beta
  distribution cannot be estimated." + NOTE "The beta curve was not drawn
  ...", step continues, rc 0. Do NOT tune a constant to a sample; replace the
  two inferred rules only with measured M9 behaviour.
  Check: univ_endpoint_fit.zig test "beta estimated threshold reproduces SAS
  M9 estimates and dispositions"; univ_beta_threshold.zig test;
  tests/corpus/stat_univ_fit_beta_threshold_iteration.sas.
  [files: src/stat/univ_beta_threshold.zig, src/stat/univ_endpoint_fit.zig,
  src/stat/univ_distribution_fit.zig]
- D-037 **INTNX/INTCK/INTTEST USE ONE INTERVAL ENGINE BUILT ON UNITS COUNTED FROM
  01JAN1960** (2026-12-02, BUG-datefnshift). Rules measured on SAS 9.4 M9 over
  three grids (INTNX, INTCK, fractions/limits); do not replace one by a
  reading of the Functions Reference without a real-SAS case.
  1. Units. An interval is `span` consecutive units numbered from 01JAN1960:
     month (YEAR/SEMIYEAR/QTR/MONTH), half month (SEMIMONTH), ten-day period
     (TENDAY), day (DAY and the WEEK family), working day plus the weekend
     days after it (WEEKDAY), hour/minute/second. QTR3, YEAR3, SEMIYEAR3 and
     WEEKDAY3 are therefore aligned to 1960, not to year 0.
  2. Shift index. Moves the start by shift-1 shift units (months for
     YEAR/SEMIYEAR/QTR, days for WEEK/WEEKV, weeks for YEARV with 52 per year
     of the interval, else the unit). Valid only up to the shift units in the
     interval: MONTH.2, DAY.2, WEEK.8, YEAR.13, QTR.4, HOUR.2, WEEKDAY.2,
     YEARV.53 are invalid names (missing + note; INTTEST 0); MONTH2.2,
     YEAR2.24, WEEKDAY3.2, HOUR24.24, YEARV2.104 are valid. Multiplier or
     shift 0 is invalid, leading zeros are fine, `MONTH2.` is valid.
  3. WEEKDAY is `WEEKDAY<days>W<mult><.shift>`; working days are counted from
     01JAN1960 (day 0 = unit 0); days are 1-7 and not all seven.
  4. SAME advances n*span units, keeps the day offset inside the unit and
     clamps to the unit's last day. Multiplier and shift do not otherwise
     matter (YEAR.3 / MONTH2.2 / YEAR2.13 SAME with n=0 returns the start).
     TENDAY, SEMIMONTH and WEEKDAY follow the same rule (Saturday + 1 WEEKDAY
     = Monday). YEARV keeps the offset from the interval start, clamped.
  5. Fractional start. BEGINNING/MIDDLE/END use floor(start) and return whole
     values. SAME returns the fraction too unless the day was clamped; a
     datetime keeps its time of day through the clamp.
  6. Range. Date and datetime intervals work only in 01JAN1582 (-138061) ..
     31DEC20000 (6589335). BEGINNING needs the target start in range, END the
     next start, MIDDLE and SAME both; otherwise missing with a note. Time
     intervals have no limit in SAS.
  7. INTCK discrete = interval index difference on floor(values).
  8. INTCK continuous = units between the values, minus one when `to` is
     earlier inside its unit than `from` (moved there with the SAME clamp),
     FLOOR-divided by span: a partial interval backward is -1, not 0.
     Fractions take part (day 21929.9999 -> 21931.9 is 1).
  9. INTTEST uses the same parser.
  10. Fuzz. BEGINNING, MIDDLE and END place the start with floor(start +
      1e-12) (intnx('day', -1e-12, 1) is 1, with -1e-11 it is 0); SAME and
      INTCK use the plain floor.
  11. SAME is target unit start + (start - start of its unit), computed in
      floating point. A date whose ROUNDED sum is past the last day of the
      target unit is pulled back to that day and loses its fraction; the
      continuous count borrows when `to` is below that moved value. A
      datetime is pulled back when its day does not exist in the target and
      keeps its time of day; a NEGATIVE datetime is also pulled back when only
      the rounding carried it over, and its time of day is then taken on
      SAS's 1582 origin (within about 1e-6 s of midnight it is 0). A positive
      datetime is not pulled back (measured both ways, reason unknown).
      YEARV measures the fraction from the Monday of the ISO week.
      NOT reproduced: a WEEKDAY value on a weekend day whose sum rounds up
      into the next working day (SAS returns the working day for a date,
      the day after it for a datetime; one start value probed).
  12. Time intervals (HOUR/MINUTE/SECOND, DT or not) are computed in floating
      point and have no range limit; the increment and a continuous count
      are limited to 2**53 (missing beyond). SAME and INTCK on values above
      1e152 are missing (SAS: a number at 1e152, missing at 2e152 and
      1e153); BEGINNING, MIDDLE and END have no limit.
  13. The ends of the date range (measured on 450 values at 01JAN1582 and
      31DEC20000). No ISO year before 1582 or after 20000 has a start, so
      YEARV and the retail calendars return missing where one is needed
      (END, MIDDLE and SAME for any day of ISO year 20000); the ISO year
      1582 starts on 11JAN1582, a week after its first Monday, for INTNX,
      while days are counted into the true ISO years and a continuous count
      measures from the true start. SAME needs the start of the interval the
      start value is in. A continuous count needs the interval of its last
      anniversary to start inside the range and the interval AFTER the one
      `to` is in to start inside it (this replaces "the next anniversary
      inside the range" of rule 8). tests/corpus/intnx_range_limits.sas
      (152 lines identical to SAS).
  Check: functions.zig test "BUG-datefnshift: interval engine follows the SAS
  9.4 M9 rules (D-037)"; tests/corpus/intnx_shift_same.sas (153 lines
  identical to SAS); tests/corpus/intnx_boundary_time.sas (rules 10-12,
  62 lines identical to SAS).
  [files: src/functions.zig `Iv`/`intnxValue`/`intckValue`, src/datefns.zig]

- D-038 **POWER WITH A SUPPLIED THRESHOLD AND AN ESTIMATED SCALE RUNS THE
  D-036 BETA ITERATION WITH THE SECOND SHAPE HELD AT ONE — REPRODUCED IN
  PART, WARNED ALWAYS** (2026-12-02, FEAT-univ-distributions; user rule:
  grossly wrong results are fixed, small deviations carry a warning).
  POWER(THETA=<value> SIGMA=EST [ALPHA=<value>]) and BETA(THETA=<value>
  SIGMA=EST BETA=1 ...) go through univ_beta_threshold.zig with the
  threshold supplied and beta = 1 fixed: four-moment start with the
  absolute-total rule, scale start and lower scale bound as D-036. The
  earlier rule (scale = range + min(0.002, excess/10) always, shape from the
  closed form, an admissibility test on the moment start) was verified only
  on well-behaved samples. Measured against SAS 9.4 M9 on 460 invented
  heavy-tailed samples (160 used to find the rule, 300 generated after it):
  of 211 M9 fits the earlier rule omitted 58 and had 5 with the scale 2-30
  times off; now 209 agree to the printed digits or within 1e-3 and 2 get
  no curve (M9 on the scale bound where this iteration is still moving with
  a constant ridge at iteration 50). Of 249 samples M9 does not fit, the
  earlier rule printed a curve in 56, now in 12. The 85-row oracle file
  src/stat/testdata/univ_endpoint_power_dev3_cases.txt now matches in all
  rows (the one row marked unresolved had no four-moment solution).
  No curve = M9's "WARNING: One or more parameters for the power function
  distribution cannot be estimated." + the not-drawn NOTE, step continues.
  Every such request writes "WARNING: POWER(SIGMA=EST): the estimates may
  differ from SAS 9.4." (BETA(SIGMA=EST) for the beta spelling). A scale on
  its bound is printed without comment, as M9. Do NOT bring back the
  range-based scale rule for a single sample.
  Also here: PARETO(THETA= SIGMA=<value>), shape estimated — the shape
  Newton iteration no longer gives up when the curvature at an iterate is
  non-negative (it takes its ridge steps); the simplex fallback used there
  was accurate to six digits only. On 384 M9 fits (two batches) differences
  of 1e-6 or more went from 11 to 2 (one of 1e-6..1e-5, where M9 is at the
  root and this iteration stops a step early; one shape near zero that
  differs by 2e-6 absolute before and after); none became a no-fit.
  Check: univ_endpoint_fit.zig tests "endpoint fixed-theta power prospective
  oracle ...", "Pareto shape with supplied scale: non-negative curvature at
  the start"; tests/corpus/stat_univ_fit_power_theta_supplied.sas.
  [files: src/stat/univ_endpoint_fit.zig, src/stat/univ_beta_threshold.zig,
  src/stat/univ_distribution_fit.zig]
- D-039 **ONE SAS CALENDAR (src/calendar.zig): GREGORIAN, WITHOUT 29 FEBRUARY IN
  4000, 8000, 12000, 16000 AND 20000** (2026-12-02, BUG-leap4000). Measured on
  SAS 9.4 M9: mdy(2,29,4000) is missing, '01MAR4000'd - '28FEB4000'd is 1,
  31DEC20000 is day 6589335 (Gregorian count 6589340); functions, informats,
  date literals, formats, datetimes and INTNX/INTCK agree. functions.zig,
  format.zig, io.zig and eval.zig each had a copy of the Gregorian conversion;
  all four now call calendar.zig. Do NOT add another conversion.
  Exception kept as SAS has it: YRDIF and DATDIF on the ACT bases count the
  plain Gregorian days and take 4000 as a leap year
  (datdif('01JAN4000'd, '01JAN4001'd, 'act/act') is 366, the dates are 365
  apart); AGE and 30/360 use the SAS calendar dates.
  DATEJUL now returns missing for a day number the year does not have
  (datejul(1900366), datejul(4000366)), as SAS does.
  NOT changed, seen in the same probes: SAS returns missing or asterisks
  outside 01JAN1582..31DEC20000 (year(6589336), mdy(12,31,1581), input of
  '01JAN20001'), opensas computes them; the date formats print a five-digit
  year as asterisks in SAS and as the raw number here; WEEK(date,'V') for
  31DEC8000 is 53 in SAS and 52 here; DATETIME18. prints a two-digit year in
  SAS and a four-digit one here.
  Check: calendar.zig test "SAS calendar: Gregorian, except no 29 February in
  4000, 8000, ..."; tests/corpus/date_leap4000.sas (31 lines identical to SAS).
  [files: src/calendar.zig, src/functions.zig, src/format.zig, src/io.zig,
  src/eval.zig, src/datefns.zig]
- D-041 **TIMEVALUE AND SAVINGS USE THE METHOD MEASURED ON SAS 9.4 M9; ONE KNOWN
  RESIDUAL WITH SEVERAL RATE CHANGES IS ACCEPTED** (2026-12-02, BUG-datefnshift;
  coordinator's decision). The Functions Reference (pp. 1460, 1564) gives no
  method. Measured on about 60,000 SAS values:
  1. Compounding periods are the CALENDAR intervals (BEGINNING alignment); a
     partial period at either end earns simple interest for its share of the
     days of that period. (The old code counted periods back from the base
     date: right only when both dates sit on period starts.)
  2. Rate per period = rate / N, N = interval starts between 1 January of the
     year of the earlier date and the next 1 January (WEEK 52 or 53, WEEKDAY
     260..262, YEAR2 0 or 1 -> missing when 0); DAY is always 365.
  3. A rate change inside a period splits it and the pieces ADD.
  4. A pair with a missing date or rate, or a rate outside -99..120, is
     ignored; the earlier date needs a rate; base = reference returns the
     amount unchecked.
  5. A shift index s acts as s-1 (QTR.2 is QTR, YEAR.7 compounds on 1 June;
     1,700 values); an invalid name stays invalid. A DT prefix on a date
     interval is ignored. CONTINUOUS is exp(sum rate * days / 365).
  6. SAVINGS: ceil(number) deposits, the first on the initial date, the
     others at the starts of the following deposit intervals, each taken to
     the base date as by TIMEVALUE; number <= 0 or a negative amount is
     missing.
  7. SAS counts the whole periods of a rate segment in floating point,
     floor((f0 + m + f1) - f0): when that rounds below m (m = 8, 16, 32, 64
     with some start fractions f0) one whole period is taken as the trailing
     partial period and ADDED to the first period of the next rate instead of
     compounding. Reproduced exactly for ONE rate change (22,500 of 22,500
     probed values) with a one-epsilon guard on the floor.
  KNOWN RESIDUAL, accepted, no warning: with TWO OR MORE rate changes SAS
  takes the positions cumulatively and the same merge happens at other
  junctions; its exact arithmetic was not identified (best formula 19,580 of
  19,680 probed cases). opensas then compounds where SAS adds, so the result
  is HIGHER by at most rate1/N * rate2/N relative per affected junction
  (below 1.4e-4 at 10% and 20% monthly; 1.1e-5, a cent per 1000, at 4% and
  4.25% monthly). The manual's own example shows it:
  SAVINGS("01jan2005"d, "01jan2000"d, 300, 24, "MONTH", "QUARTER",
  "01jan2000"d, 4.00, "01jan2001"d, 4.25, "01jan2002"d, 4.50, "01jan2003"d,
  4.75, "01jan2004"d, 5.00) is 8665.5059376 in SAS and in the manual and
  8665.8051623 here (six of the 24 deposits, those of 01FEB, 01MAY and 01SEP,
  differ by one cross term each). The old code gave the same 8665.8051623.
  Do not tune a constant to that example; replace rule 7 only with an
  arithmetic that reproduces the structured probe.
  Check: functions.zig test "TIMEVALUE/SAVINGS follow the SAS 9.4 M9 method
  (D-041)"; tests/corpus/fin_timevalue_rules.sas (1,156 lines identical to
  SAS).
  [files: src/functions.zig `timeValue`/`savingsValue`, src/datefns.zig]
- D-042 **INTERVAL NAMES ARE THE ONES SAS 9.4 M9 TAKES; WEEKU, WEEKW AND QTRV ARE
  NOT AMONG THEM** (2026-12-02, BUG-intervalnames; reverses GAP-weekuw and the
  QTRV part of doc-finder tick139). Measured with INTNX, INTCK and INTTEST on
  about 120 candidate names:
  - NOT names (missing, "Argument 1 to function INTNX('weeku',...) is
    invalid", INTTEST 0): WEEKU, WEEKW, QTRV (also with DT, a multiplier or a
    shift), MO, WK, TENDAYS, BIWEEKLY, BIMONTHLY, FORTNIGHT, DECADE, CENTURY,
    SECONDLY, MINUTELY, YEARVS, WEEKVS, the single letters. The WEEKU/WEEKW
    FORMATS and WEEK(date,'U'/'W') are unaffected.
  - Names: MONTHS MONTHLY MON; DAYS DAILY; WEEKS WEEKLY; YEARS YEARLY ANNUAL
    ANNUALLY YR; QTRS QUARTERS QUARTERLY QTRLY; SEMIYEARS SEMIANNUAL
    SEMIYEARLY; SEMIMONTHS SEMIMONTHLY SEMIMON; HOURS HOURLY HR; MINUTES MIN;
    SECONDS SEC; WEEKDAYS (also WEEKDAYS17W); each with DT, multiplier and
    shift as its base name. Add a name only with a SAS run.
  - Retail calendars R445YR/QTR/MON, R454..., R544...: the ISO year (as
    YEARV) cut into twelve months of 4-4-5, 4-5-4 or 5-4-4 weeks per quarter,
    week 53 joining the last month; the unit is the retail month, so SAME and
    the shift index (in months: R445YR.5, R445QTR2.3; R445MON.2 is invalid)
    follow the D-037 unit rules. 1,304 of 1,304 probed SAS values identical.
  - INTTEST reads the first word only: inttest('mon th') is 1, INTNX of it
    is missing.
  - NOT done: OBS (SAS treats it like DAY; DTOBS is INTTEST 1 but missing).
  Check: functions.zig test "BUG-intervalnames: ..."; tests/corpus/
  intnx_interval_names.sas (219 lines identical to SAS); intnx_weekuw and
  dt_isoweek_intervals now expect what SAS prints.
  [files: src/functions.zig `iv_names`/`retailName`/`Iv`]
- D-043 **UNIVARIATE TRADITIONAL GRAPHS: ANNOTATE= IS NOT DRAWN, AND PROCEDURE
  OUTPUT HAS NO PAGE MODEL** (2026-12-02, FEAT-base-stat-graphics).
  ANNOTATE=/ANNO= (PROC statement and plot statements) is accepted, the data
  set must exist ("File x does not exist", rc 1, as SAS stops the step), and
  it is unused without a traditional graph: SAS 9.4 M9 does the same with ODS
  Graphics or without a plot statement (manual p.302: "does not apply to ODS
  Graphics output"). With a traditional graph (ODS Graphics off, GOUT=) the
  step is a loud gap (rc 2). Do NOT draw the annotation: it needs an
  interpreter for the SAS/GRAPH annotate functions and coordinate systems,
  whose reference is not in the tree, and the reference SAS server cannot
  render traditional images, so no result could be checked against SAS.
  PAGE MODEL: procedures write one continuous listing. A line printer plot
  that SAS breaks across pages is a loud gap: schematic plots taller than the
  page, a CLASS or WEIGHT panel whose extra lines push it past the page, and
  a page that leaves fewer than seven plot rows (SAS drops the titles with a
  WARNING). Plot heights do follow PAGESIZE, titles, BY line and footnotes.
  Considered and not built: (B) breaking pages inside the plot code only,
  which is right only when the plot starts a page, because after other tables
  the break position depends on lines the plot code cannot know: right for
  some programs, silently wrong for others; (C) a page model in the listing
  writer for every procedure (count lines, insert page breaks, repeat titles,
  footnotes and BY lines), the only variant that can match SAS. C changes the
  listing convention and most expected outputs of the corpus and is a ticket
  of its own; decide it as a product goal, not inside a plot fix.
  Check: tests/corpus/stat_graphics_univ_annotate.sas, _annotate_missing.sas,
  _annotate_gap.sas, stat_univ_plots_pagesize_gaps.sas,
  stat_univ_plots_class_page_gap.sas, stat_univ_plots_gaps.sas.
  [files: src/proc.zig, src/stat/univ_summary_plots.zig,
  src/stat/univ_distribution_plots.zig, src/stat/univ_distribution_statements.zig]
- D-044 **OUTPUT DATA SET ATTRIBUTES AND CHARACTER LENGTHS FOLLOW SAS 9.4 M9
  RUNS, NOT THE STORED VALUES** (2026-12-02, GAP-sysinfometa,
  GAP-charlenunknown). PROC COMPARE reads label, type, format, informat and
  length (&SYSINFO bits 1/2/4/8/16/32), so a producer that drops one makes a
  comparison read lower than SAS. Rules pinned by running each program on
  SAS 9.4 and comparing PROC CONTENTS OUT= line by line:
  MEANS/SUMMARY OUTPUT: BY/CLASS/ID keep all attributes; every statistic takes
  the analysis variable's label; MEAN STD STDERR MIN MAX RANGE SUM LCLM UCLM
  MEDIAN Qn Pn QRANGE MODE also its format and informat, the others not.
  TRANSPOSE: _NAME_/_LABEL_ labels, _LABEL_ $40 or longer, the VAR variables'
  common format, COPY variables after BY and copied observation by observation.
  RANK: copies keep attributes; "Rank for Variable x" / "Values of x Were
  Replaced by Ranks". APPEND to a new BASE= copies label and type.
  PROC DATASETS MODIFY stores `w.d` as `Fw.d` (the DATA step keeps the name
  blank; COMPARE tells them apart). `format x;` leaves no format.
  No OUT= (RANK, STANDARD, TRANSPOSE, `data;`) writes WORK.DATAn; the input is
  never replaced.
  ARRAY `$[w]`: an existing member keeps its length; a created one gets w,
  else the longest existing member length, else 8; members are positioned at
  the ARRAY statement.
  PROC SQL computed columns: sqlExprLen in src/sql.zig lists the pinned
  shapes; anything else stays unrecorded (PROC COMPARE then warns and sets
  bit 16) — never guess a length from the stored values, a recorded length
  truncates. A call on constants alone is folded by SAS
  (`cats('CARDIAC',' DISORDERS')` is $16) and is not modelled.
  NOT changed, seen in the same probes: SAS (VALIDVARNAME=ANY on the reference
  server) names a TRANSPOSE ID column `1.50`, opensas `_1_50`; MEANS OUTPUT
  with CLASS and no statistic, AUTOLABEL, WAYS/LEVELS, IDGROUP, the MEANS
  LABEL statement, RANK FRACTION/NORMAL=, TABULATE/REPORT OUT=, FORMAT
  CNTLOUT= SELECT and CREATE VIEW stay fail-loud; `max(calculated alias)` in
  PROC SQL fails loud.
  CONTENTS OUT= (added later the same day): all 41 SAS variables; rows in name
  order (bytes, a trailing number as a number), whatever VARNUM says; JUST,
  NPOS (8-byte numerics, 4-byte, other numerics, characters), NOBS; SORTED,
  SORTEDBY, CHARSET, NODUPKEY, NODUPREC from the record PROC SORT leaves on the
  member (Dataset.sorted_by), cleared by APPEND and honoured only while the
  rows are still in order. NOT modelled: CRDATE/MODATE are the time of the
  CONTENTS step; a PROC SQL ORDER BY table is SORTED=1 in SAS and blank here;
  COMPRESS, indexes, generations and passwords are constants.
  Check: tests/corpus/contents_out_columns.sas (213 lines identical to SAS).
  Check: tests/corpus/procout_attrs_means.sas, procout_attrs_transpose.sas,
  procout_attrs_rank_append.sas, procout_attrs_datastep.sas,
  sql_computed_lengths.sas, array_char_lengths.sas, datan_no_out.sas (each
  identical to the SAS 9.4 log lines).
  [files: src/proc.zig, src/sql.zig, src/exec.zig, src/io.zig, src/parser.zig,
  src/main.zig]
- D-045 **PROC COMPARE OUT=, BY AND ID ORDER FOLLOW SAS 9.4 M9 RUNS**
  (2026-12-02, GAP-comparemore). OUT=: `_TYPE_` ($8) and `_OBS_` first, then
  BY, ID and the compared variables; types BASE, COMPARE, DIF, PERCENT, DIF
  alone by default (it used to be BASE rows with the two variables last, a
  silent difference for any program reading OUT=). `_OBS_` is the base /
  comparison observation number, and the pair number inside the BY group on
  DIF and PERCENT rows. OUTNOEQUAL writes `.E` for values judged equal. SAS has
  OUTPERCENT, not OUTPCT. A special missing prints its letter under every
  numeric format (format.zig missStr).
  BY sets 256 / 512 (with 64 / 128); conflicting BY types give 24576. ID
  DESCENDING merges descending; ID NOTSORTED pairs one to one and ends in
  SAS's ERROR when the IDs do not line up.
  KEPT FAIL-LOUD on purpose: unsorted ID input without NOTSORTED (SAS warns,
  switches to a matching that is not plain positional when one side is sorted,
  and ends in ERROR in nearly every case measured); BY NOTSORTED; a BY
  variable missing from the comparison data set (SAS pairs oddly); OUT= with a
  character variable whose length is not recorded.
  NOT changed: SAS resets &SYSINFO when the next step is read, opensas later;
  an unsorted BY leaves &SYSINFO 0 in SAS and 32768 here (never lower).
  Check: tests/corpus/compare_out_layout.sas (168 lines) and
  compare_by_id_order.sas (220 lines), identical to the SAS log; proc.zig
  tests "GH#68 PROC COMPARE ...".
  [files: src/proc.zig, src/format.zig]
