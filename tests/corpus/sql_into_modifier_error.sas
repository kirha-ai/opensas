/* ISS-sqlintomod (GH#64): a misplaced INTO modifier is a SYNTAX ERROR, never a
   silently dropped keyword. Real SAS 9.4 (2026-11-30) for
     select id into :a1-:a2 trimmed from sample;
   logs
     ERROR 22-322: Syntax error, expecting one of the following: ',', FROM, NOTRIM.
     ERROR 202-322: The option or parameter is not recognized and will be ignored.
     NOTE: PROC SQL set option NOEXEC and will continue to check the syntax of statements.
   binds neither a1 nor a2, and does not execute the following statement of the
   step (AFTER stays unset). TRIMMED belongs to a single target only; a range
   takes NOTRIM. (The GitHub report expected this form to work; SAS rejects it.)
   The other ten misuse shapes are pinned by the "GH#64 ISS-sqlintomod" test
   block in src/sql.zig, one program per case, because an error puts the rest
   of an opensas run into syntax-check mode.

   Layout: the positive control runs and prints FIRST, so the fixture cannot
   pass merely because INTO stopped working.
   SAS exits 2 by its own convention; opensas 1 - a wrong user program, D-009.
   expect-rc: 1 */
data sample; id=1; output; id=2; output; run;
proc sql noprint;
  select id into :ok1-:ok2 notrim from sample;
quit;
data _null_; put "R ok1=[&ok1] ok2=[&ok2]"; run;
proc sql noprint;
  select id into :a1-:a2 trimmed from sample;
  select count(*) into :after from sample;
quit;
