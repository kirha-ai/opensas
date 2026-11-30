/* expect-rc: 1
 * STAT-DATASET-006: PROC CORR reads TYPE=QUAD, TYPE=MIXED and TYPE=LOGISMOD
 * data sets (S154 Appendix A, PDF p. 10891) as ordinary data with one WARNING
 * each (SAS 9.4 run). Rows from the SAS 9.4 listing. Invented data.
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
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
data q(type=quad); set train; run;
data mx(type=mixed); set train; run;
data lm(type=logismod); set train; run;
proc corr data=q; var x y; run;
proc corr data=mx; var x y; run;
proc corr data=lm; var x y; run;
