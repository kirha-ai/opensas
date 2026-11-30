/* STAT-DATASET-006: PROC REG reads TYPE=MIXED and TYPE=LOGISMOD data sets
 * (S154 Appendix A, PDF p. 10891) as ordinary observations, silently, and
 * omits the Number of Observations table as for summary input. Expected
 * tokens: SAS 9.4 listing of this program. Invented data.
 */
options nodate nonumber nocenter linesize=120 pagesize=max;
ods graphics off;
data train;
 input g $ x y;
 datalines;
A 1 2
A 2 3
A 3 3
A 2 1
B 6 7
B 7 9
B 8 7
B 7 6
;
data mx(type=mixed); set train; run;
data lm(type=logismod); set train; run;
title 'R1 REG MIXED'; proc reg data=mx; model y=x; run; quit;
title 'R2 REG LOGISMOD'; proc reg data=lm; model y=x; run; quit;
