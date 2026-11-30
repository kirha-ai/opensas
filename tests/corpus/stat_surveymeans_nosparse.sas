/* STAT-SURVEYMEANS-001: NOSPARSE (physical p.9915) leaves out an analysis
 * variable without nonmissing values; otherwise no effect. Invented data.
 * Expected listing: SAS 9.4 output of this exact program (2026-11-29;
 * blank lines at step boundaries dropped).
 */
options nodate nonumber nocenter linesize=160;
data ns; input y x; datalines;
1 .
2 .
3 .
;
title 'N1 nosparse, all-missing variable';
proc surveymeans data=ns nosparse; var y x; run;
title 'N2 without nosparse';
proc surveymeans data=ns; var y x; run;
data ns2; input y g $; datalines;
1 a
2 b
3 a
;
title 'N3 nosparse with a categorical variable';
proc surveymeans data=ns2 nosparse; var y g; run;
