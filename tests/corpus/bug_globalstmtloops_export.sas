/* BUG-globalstmtloops (D-014), PROC EXPORT: a legal mid-step global reached
   the sub-statement fail-loud ("statement option title is not supported",
   rc 1) and the file was never written. SAS 9.4M9: &syserr=0. Each global
   takes effect: OPTIONS OBS=2 already limits this export (two data records,
   as SAS writes) and the later PROC PRINT, TITLE/FOOTNOTE are stamped on that
   PRINT, the FILENAME fileref is usable afterwards. PUTNAMES=NO after the
   globals shows the loop still reads its own sub-statements. */
data d; x=1; output; x=2; output; x=3; output; run;
proc export data=d outfile="tests/corpus/includes/gsl_export.csv" dbms=csv replace;
  title "set inside PROC EXPORT";
  footnote "foot inside PROC EXPORT";
  options obs=2;
  filename emid temp;
  putnames=no;
run;
%put syserr=&syserr;
proc print data=d; run;
options obs=max;
title; footnote;
data _null_; infile "tests/corpus/includes/gsl_export.csv"; input; put _infile_; run;
data _null_; file emid; put "written through emid"; run;
data _null_; infile emid; input; put _infile_; run;
