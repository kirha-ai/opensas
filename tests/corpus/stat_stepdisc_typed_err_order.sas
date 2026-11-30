/* expect-rc: 1
 * STAT-STEPDISC-001 close-out 2: an incomplete TYPE=CSSCP input data set is
 * an ERROR with no listing (batched SAS 9.4 run, 2026-11-29, case E7):
 * level 2 without CSSCP rows and level 3 without N: the first level in order is reported.
 * Invented data.
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
data nums; input g y1 y2 @@; datalines;
1 1 2 1 2 3 1 3 3 1 2 1 2 5 4 2 6 6 2 5 5 2 7 4 3 9 1 3 8 2 3 9 3 3 10 2
;
data c1(type=csscp);
  input g _type_ $ _name_ $ y1 y2;
  datalines;
1 CSSCP y1 2 1
1 CSSCP y2 1 2.75
1 MEAN . 2 2.25
1 N . 4 4
2 CSSCP y1 2.75 -0.25
2 CSSCP y2 -0.25 2.75
2 MEAN . 5.75 4.75
2 N . 4 4
3 CSSCP y1 2 0
3 CSSCP y2 0 2
3 MEAN . 9 2
3 N . 4 4
;
data tc3(type=csscp);
  input g _type_ $ _name_ $ y1 y2;
  datalines;
1 N . 4 4
1 MEAN . 2 2.25
1 CSSCP y1 2 1
1 CSSCP y2 1 2.75
2 N . 4 4
2 MEAN . 5.75 4.75
3 MEAN . 9 2
3 CSSCP y1 2 0
3 CSSCP y2 0 2
;
title 'E7'; proc stepdisc data=tc3; class g; var y1 y2; run;
