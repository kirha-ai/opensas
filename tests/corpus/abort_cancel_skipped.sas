/* FEAT-abortcancel (GH#145, D-009/D-024) — an ABORT CANCEL has no effect when
   its step does not run. The FORMAT error in the PROC PRINT step puts the
   run in syntax-check mode, so the ABORT step is skipped like any later step
   and does not end the program: the %PUT after it still writes its line (the
   .log proves it). The exit code is the earlier error's: 1.
   expect-rc: 1 */
data a; c='ab'; n=1; run;
proc print data=a; format c 8.2; run;
data _null_; abort cancel; run;
%put after_skipped_abort;
