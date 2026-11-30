/* expect-rc: 1
 * STAT-BOXPLOT-001: HISTORY= and BOX= input data sets (S154 ch.32
 * pp.1412-1414). The summary data are the OUTHISTORY= and OUTBOX= data a
 * SAS 9.4 run wrote for `plot y*g` on g y = 1 5, 1 3, 1 4, 2 7, 2 9, 3 1
 * (invented data); SAS draws the box plot from either data set and prints
 * nothing, as here. A missing yS variable gives the verified WARNING (the
 * box plot is still drawn), so the job ends with the warning rc 1.
 */
options nodate nonumber nocenter;
title; footnote;
ods listing gpath="%sysfunc(pathname(work))";
data h;
  input g yL y1 yX yM y3 yH yS yN;
  datalines;
1 3 3 4 4 5 5 1 3
2 7 7 8 8 9 9 1.4142135623730951 2
3 1 1 1 1 1 1 . 1
;
run;
data b;
  length _VAR_ $8 _TYPE_ $8;
  input g _VAR_ $ _TYPE_ $ _VALUE_;
  datalines;
1 y N 3
1 y MIN 3
1 y Q1 3
1 y MEAN 4
1 y MEDIAN 4
1 y Q3 5
1 y MAX 5
1 y STDDEV 1
2 y N 2
2 y MIN 7
2 y Q1 7
2 y MEAN 8
2 y MEDIAN 8
2 y Q3 9
2 y MAX 9
2 y STDDEV 1.4142135623730951
3 y N 1
3 y MIN 1
3 y Q1 1
3 y MEAN 1
3 y MEDIAN 1
3 y Q3 1
3 y MAX 1
3 y STDDEV .
;
run;
data h2; set h; drop yS; run;
ods graphics on;
proc boxplot history=h; plot y*g; run;
proc boxplot box=b; plot y*g; run;
proc boxplot history=h2; plot y*g; run;
ods graphics off;
