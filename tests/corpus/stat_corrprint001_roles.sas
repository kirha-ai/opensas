/* STAT-CORRPRINT-001: SAS 9.4 PROC CORR listing with FREQ,
 * NOSIMPLE, NOPROB, NOCORR, BY (NOCENTER) and unequal pairwise N. Invented
 * data; expected output is the SAS 9.4 run of this exact program. */
options nodate nonumber nocenter linesize=160 pagesize=max;
title; footnote;
data d; input x y z f w g $; datalines;
1 2 3 2 1 A
3 4 1 1 2 A
5 8 4 3 1 A
2 3 5 1 1 B
4 7 2 2 3 B
6 9 6 1 1 B
;
proc corr data=d; var x y; freq f; run;
proc corr data=d nosimple; var x y z; run;
proc corr data=d noprob; var x y; run;
proc corr data=d nocorr; var x y; run;
proc sort data=d; by g; run;
proc corr data=d; var x y; by g; run;
data m; input x y z; datalines;
1 2 3
2 . 5
3 5 4
4 6 .
5 9 8
6 8 7
;
proc corr data=m; var x y z; run;
