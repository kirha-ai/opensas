/* expect-rc: 1
 * STAT-DATASET-006: CANDISC, STEPDISC and DISCRIM read a TYPE=LOGISMOD data
 * set (S154 Appendix A, PDF p. 10891) as ordinary data with a WARNING (SAS 9.4
 * run). Expected tokens: SAS 9.4 listing of this program. Invented data.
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
data lm(type=logismod); set train; run;
title 'R6 CANDISC LOGISMOD'; proc candisc data=lm; class g; var x y; run;
title 'R8 STEPDISC LOGISMOD'; proc stepdisc data=lm; class g; var x y; run;
title 'R10 DISCRIM LOGISMOD'; proc discrim data=lm; class g; var x y; run;
