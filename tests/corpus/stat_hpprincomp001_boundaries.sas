/* expect-rc: 1
   STAT-HPPRINCOMP-001 boundaries: N=0 (information tables, Simple
   Statistics, Correlation Matrix, an Eigenvectors table without columns, no
   Eigenvalues table, no components row), N above the number of variables
   (acts as N=p), a constant variable (WARNINGs "The variable c is constant."
   and "The matrix for eigenvalue decomposition is not positive definite.",
   exact zeros printed "0", zero correlations including the diagonal, zero
   eigenvalue last with the unit eigenvector; no positive-definiteness
   WARNING with N=1), and a FORMAT statement on the BY variable (1.2 and 1.4
   under format 1. form the single group g=1, also in the BY NOTE).
   Expected listing: SAS 9.4 / SAS/STAT 15.4 output of this program
   (sasrun, 2026-11-29), except "Number of Threads": SAS reports one thread
   per host CPU (2 there); opensas computes on one thread and reports 1
   (STAT-HP-002). The blank line SAS writes before the title of each new
   page is not kept (opensas page separation). Data invented (D-011). */
options nocenter linesize=160 pagesize=500;
data t;
input g x y c;
datalines;
1.2 1 2 5
1.2 2 1 5
1.4 3 4 5
1.4 4 3 5
1.4 . 3 5
2 . 5 5
2 . 7 5
;
title 'B1 n0';
proc hpprincomp data=t n=0; var x y; where g<2; run;
title 'B2 n5';
proc hpprincomp data=t n=5; var x y; where g<2; run;
title 'B3 const with missing';
proc hpprincomp data=t; var x c y; where g<2; run;
title 'B4 format by merge';
proc hpprincomp data=t; var x y; by g; format g 1.; where g<2; run;
title 'B5 n0 noprint-free const';
proc hpprincomp data=t n=1; var c x y; where g<2 and x ne .; run;
