/* expect-rc: 2
 * STAT-FASTCLUS-001: a relative seed change of 100 or more (here 387.1157,
 * which SAS 9.4 prints as 387.1) or below 0.001 has an unverified column
 * format, so the iteration-history listing is a loud D-009 gap. Invented data.
 */
options nodate nonumber nocenter;
title; footnote;
data h;
  input x y @@;
  datalines;
0 0 0.1 0 0.05 0.3 50 50 51 49 49 52 10 40 12 41 40 10 41 12 30 30 31 29 2 3 3 2 45 47 20 22
;
proc fastclus data=h maxc=3 replace=none maxiter=10 conv=0;
  var x y;
run;
