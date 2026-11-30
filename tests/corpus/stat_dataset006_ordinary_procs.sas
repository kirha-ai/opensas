/* STAT-DATASET-006: procedures that do not read special data sets (MIXED,
 * LOGISTIC DATA=) analyse TYPE=MIXED and TYPE=LOGISMOD data sets (S154
 * Appendix A, PDF p. 10891) as ordinary observations without a message.
 * Expected tokens: SAS 9.4 listing of this program. Invented data.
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
data bin; input r x; datalines;
0 1
0 2
1 3
0 4
1 5
1 6
0 7
1 8
;
data mx(type=mixed); set train; run;
data lm(type=logismod); set bin; run;
title 'O1 MIXED on TYPE=MIXED'; proc mixed data=mx; class g; model y=x; run;
title 'O2 LOGISTIC DATA= TYPE=LOGISMOD'; proc logistic data=lm; model r(event='1')=x; run;
