/* STAT-SURVEYMEANS-001: display boundaries and degenerate designs.
 * Invented data. Expected listing: SAS 9.4 output of this exact program
 * (2026-11-29; blank lines at step boundaries dropped). Negative limits
 * below -10 and a negative upper limit (column decimals rule); an analysis
 * variable without nonmissing values (N 0, missing statistics); a single
 * cluster (df 0: missing standard error and limits, no log NOTE).
 */
options nodate nonumber nocenter linesize=160;
data big; input y z u; datalines;
123456 -50 -3
234567 -40 -4
345678 -20 -5
150000 -45 -2
;
title 'D1 big and negative';
proc surveymeans data=big; var z u; run;
data allm; input y z; datalines;
. 1
. 2
. 3
;
title 'D2 all missing';
proc surveymeans data=allm; var y z; run;
title 'D3 one cluster df 0';
data one; input y c; datalines;
1 1
2 1
3 1
;
proc surveymeans data=one; var y; cluster c; run;
