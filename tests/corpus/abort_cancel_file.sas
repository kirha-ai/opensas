/* FEAT-abortcancel (GH#145) — ABORT CANCEL FILE inside a %INCLUDE file clears
   only the rest of that file. Statements Ref, ABORT Statement (printed
   pp.17-18): "causes only the contents of the autoexec file or %INCLUDE file
   to be cleared by the ABORT statement. Other submitted source statements are
   executed after the autoexec file or %INCLUDE file", and "all open macros are
   closed and execution resumes at the next source line of code".

   Real SAS 9.4 M9 (server session), the same include file: the macro's
   second %PUT, the %PUT after the macro call and the later step of the file
   did not run; after the %INCLUDE `%put` gave syserr=6 syscc=6 sysinfo=9,
   KEEPF still held its old observation (x=1, not replaced), OTHER existed
   with the 2 observations written before the ABORT, and a later step reset
   &SYSERR and &SYSINFO to 0 with &SYSCC still 6. The ERROR stays in the log,
   so the exit code is 1 (D-009).
   expect-rc: 1 */
%put before_include;
%include "tests/corpus/includes/abort_cancel_file_inc.sas";
%put after_include syserr=&syserr syscc=&syscc sysinfo=&sysinfo;
proc print data=keepf noobs; run;
proc print data=other noobs; run;
%put end syserr=&syserr syscc=&syscc sysinfo=&sysinfo;
