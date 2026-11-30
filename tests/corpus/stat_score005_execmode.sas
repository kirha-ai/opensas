/* expect-rc: 1
   STAT-SCORE-005: execution-mode requests on PROC SCORE (SAS/STAT 15.4
   ch.109, PDF p.8912 "Computational Resources" documents none). SAS 9.4
   rejects THREADS, NOTHREADS and CPUCOUNT= on the PROC SCORE statement
   (ERROR 22-322 / 202-322, valid options ;, (, DATA, NOSTD, OUT, PREDICT,
   RESIDUAL, SCORE, TYPE) and a PERFORMANCE statement (ERROR 180-322), so each
   step is a visible user error (rc 1), never silently ignored; a following
   valid step still runs (NOSYNTAXCHECK). Verified with one SAS 9.4 run.
   Data: invented. Expected: s1 = x + 2y by hand (5, 11, 17). */
options nosyntaxcheck nocenter nodate nonumber;
title;
data d; input x y @@; datalines;
1 2 3 4 5 6
;
data c; input _type_ $ _name_ $ x y; datalines;
SCORE s1 1 2
;
proc score data=d score=c out=o1 threads; var x y; run;
proc score data=d score=c out=o2 nothreads; var x y; run;
proc score data=d score=c out=o3 cpucount=2; var x y; run;
proc score data=d score=c out=o4; var x y; performance threads; run;
proc score data=d score=c out=o5; var x y; run;
data _null_;
file print;
set o5;
put x 2. y 3. s1 4.;
run;
