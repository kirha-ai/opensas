/* FEAT-abortcancel (GH#145) — ABORT CANCEL executed inside a macro, with
   NOLIST. Real SAS 9.4 M9 (server session): the rest of the macro body (a
   %PUT and a second step) and everything after the call are not run; the log
   holds `in step`, the ERROR line, and with NOLIST
     NOTE: ABORT NOLIST suppressed output of variable listing.
   in place of the variable listing. NOLIST "must be the last option"
   (Statements Ref printed p.18). expect-rc: 1 */
%macro m;
  %put in_macro_before;
  data _null_;
    x = 1;
    put "in step";
    abort cancel 5 nolist;
  run;
  %put in_macro_after - must not run;
  data _null_; put "second step in macro - must not run"; run;
%mend;
%m
%put after_macro - must not run;
data _null_; put "after - must not run"; run;
