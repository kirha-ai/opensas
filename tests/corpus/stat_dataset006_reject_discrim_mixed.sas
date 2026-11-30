/* expect-rc: 1
 * STAT-DATASET-006: PROC DISCRIM requires _TYPE_ in a TYPE=MIXED input data set
 * (S154 Appendix A, PDF p. 10891); SAS 9.4 run: ERROR: Variable _TYPE_ is not on file WORK.MX.
 * Invented data.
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
data mx(type=mixed); set train; run;
proc discrim data=mx; class g; var x y; run;
