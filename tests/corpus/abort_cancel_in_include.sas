/* FEAT-abortcancel (GH#145) — a plain ABORT CANCEL (no FILE) inside a
   %INCLUDE file ends the whole program, not just the file. Real SAS 9.4 M9
   (server session): after the ABORT neither the rest of the include file nor
   the statements after the %INCLUDE ran. expect-rc: 1 */
%include "tests/corpus/includes/abort_cancel_plain_inc.sas";
%put after_include - must not run;
data _null_; put "after - must not run"; run;
