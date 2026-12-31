/* FEAT-abortcancel (GH#145) — ABORT CANCEL FILE outside any %INCLUDE file is
   ABORT CANCEL: there is no file to clear, the program ends. Real SAS 9.4 M9
   (server session): `ERROR: Execution terminated by an ABORT CANCEL FILE
   statement at line <n> column 3.`, the listing `_ERROR_=1 _N_=1`, and
   nothing after the step ran. OPTIONS NOSYNTAXCHECK does not keep the
   program going either (real SAS: same log with the option set): it governs
   what runs after a step ERROR (D-024), and this is the program ending.
   expect-rc: 1 */
options nosyntaxcheck;
data _null_;
  put "before";
  abort cancel file 4;
  put "unreached";
run;
%put after_step - must not run;
data _null_; put "after - must not run"; run;
