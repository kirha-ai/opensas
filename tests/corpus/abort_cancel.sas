/* FEAT-abortcancel (GH#145) — ABORT CANCEL ends the program at its step.
   SAS 9.4 DATA Step Statements: Reference, ABORT Statement (printed pp.16-18):
   CANCEL in batch mode "terminates the entire SAS program" and "writes an
   error message to the SAS log"; n "is placed in the SYSINFO automatic macro
   variable"; and "SAS does not use data sets that were created in the step to
   replace existing data sets with the same name".

   Step 1 is the shape real programs have: a guard that passes. Its ABORT
   CANCEL is not executed, so the step and everything after it run normally
   (the first PROC PRINT is the proof, on stdout).

   Step 3 executes the ABORT in a DO loop after three OUTPUTs. Real SAS 9.4 M9
   (server session, same program) logged
     ERROR: Execution terminated by an ABORT CANCEL statement at line <n> column 17.
     name=abc i=3 _ERROR_=1 _N_=1
     WARNING: Data set WORK.KEEP1 was not replaced because this step was stopped.
     NOTE: The SAS System stopped processing due to receiving a CANCEL request.
   and ran nothing after the step; a second submission then read KEEP1 with
   its old single observation (x=99). Here the .log pins the ERROR line, the
   variable listing and the NOTE, and stdout must hold the first listing only:
   the %PUT, the TITLE, the DATA step and the PROC PRINT after the ABORT never
   run. Exit code 1 is the user ruling in D-009, not the n (7).
   expect-rc: 1 */
%let member=data1;
data _null_;
    if missing(symget('member')) then do;
        put 'ERROR: no data file found';
        abort cancel;
    end;
run;
data keep1; x=99; run;
proc print data=keep1 noobs; run;
data keep1;
  length name $8;
  name='abc';
  do i=1 to 5;
    output;
    if i=3 then abort cancel 7;
  end;
run;
%put AFTER ABORT - must not run;
title 'must not appear';
data _null_;
  put 'AFTER ABORT - must not run';
run;
proc print data=keep1 noobs; run;
