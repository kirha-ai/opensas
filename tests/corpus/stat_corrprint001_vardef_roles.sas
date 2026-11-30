/* STAT-CORRPRINT-001: SAS 9.4 PROC CORR listing with VARDEF=N/WEIGHT,
 * FREQ beside WITH or WEIGHT, COV with NOPROB/NOCORR, NOSIMPLE NOCORR COV,
 * NOPROB NOCORR and WITH NOSIMPLE NOPROB. Invented data; expected output is
 * the SAS 9.4 run of this exact program (comment added afterwards). */
options nodate nonumber nocenter linesize=160 pagesize=max;
title; footnote;
data d; input x y z w f; datalines;
1 2 4 1 1
2 5 3 2 2
3 5 6 1 1
4 9 5 3 2
5 8 7 1 1
6 13 9 2 1
7 12 8 1 2
8 17 10 2 1
;
proc corr data=d vardef=n cov; var x y; run;
proc corr data=d vardef=n cov; var x y; weight w; run;
proc corr data=d vardef=weight cov; var x y; weight w; run;
proc corr data=d; var x y; with z; freq f; run;
proc corr data=d; var x y; freq f; weight w; run;
proc corr data=d cov noprob; var x y; run;
proc corr data=d cov nocorr; var x y; run;
proc corr data=d nosimple nocorr cov; var x y; run;
proc corr data=d noprob nocorr; var x y; run;
proc corr data=d nosimple noprob; var x y; with z; run;
