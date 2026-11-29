/* STAT-SCORE-006: ROTATE=VARIMAX when only one factor is retained. SAS 9.4
   prints the rotation page with only "NOTE: Rotation not possible with 1
   factor.", scores with the unrotated coefficients, and still writes the
   UNROTATE, TRANSFOR (1) and PATTERN rows to OUTSTAT=. Invented data.
   Expected: token-identical to a SAS 9.4 / SAS/STAT 15.4 run of this
   program (2026-11-29). */
options nodate nonumber nocenter linesize=120 pagesize=max;
data scores;
input a b c;
datalines;
1 2 3
2 1 5
3 4 4
4 3 8
5 6 7
6 5 9
;
proc factor data=scores rotate=varimax score outstat=o1;
title 'one-factor varimax probe';
run;
proc print data=o1; run;
