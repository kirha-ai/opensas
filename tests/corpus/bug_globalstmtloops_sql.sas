/* BUG-globalstmtloops (D-014), PROC SQL: `options ...;` inside the step
   reported "UNSUPPORTED: PROC SQL: unsupported statement" (rc 2) and the
   option was never applied. PROC SQL is not hoisted out of (it stamps titles
   per SELECT in source order), so a skip would lose the effect: the statement
   RUNS where it stands. SAS 9.4M9, &syserr=0:
     1st SELECT  missing prints "."
     2nd SELECT  after OPTIONS MISSING='*' and a TITLE: "*", titled
     3rd SELECT  after OPTIONS MISSING='.': "." again
   and OPTIONS OBS=2 / FILENAME set inside the step hold after QUIT (the
   PRINT reads two rows; the fileref is usable). */
data d; x=1; output; x=.; output; x=3; output; run;
proc sql;
  select x from d;
  options missing='*';
  title "set inside PROC SQL";
  select x from d;
  options missing='.';
  filename smid temp;
  select count(*) as n from d;
  options obs=2;
quit;
%put syserr=&syserr;
title;
proc print data=d; run;
options obs=max;
data _null_; file smid; put "written through smid"; run;
data _null_; infile smid; input; put _infile_; run;
