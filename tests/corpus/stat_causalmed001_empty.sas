/* expect-rc: 1
 * STAT-CAUSALMED-001: SAS 9.4 (verified 2026-11-28 with these invented data):
 * when no observation is usable (here WHERE selects none) PROC CAUSALMED
 * prints nothing and issues "ERROR: No valid observations due to invalid or
 * missing values in the outcome, mediator, treatment, explanatory, weight, or
 * frequency variable." (a user error, rc 1).
 */
options nodate nonumber nocenter;
title; footnote;
data s;
input g t m y c f w;
datalines;
1 1 1 1 3 2 1.5
1 0 0 0 4 1.9 0
1 1 . 1 5 1 2
1 0 1 0 . 1 2
1 1 0 1 1 1 1
1 0 1 1 2 1 1
1 1 0 0 2 1 1
1 0 0 1 7 1 1
2 1 0 . 1 1 2
2 0 1 1 2 0.5 2
2 1 1 0 2 . 2
2 0 0 1 2 3 -1
2 1 0 1 2 1 .
2 0 1 0 6 4 0.25
2 1 1 1 3 1 1
2 0 0 0 4 2 1
2 1 0 1 5 1 1
2 0 1 0 1 1 1
;
run;
proc causalmed data=s; where g>5; class t m y; mediator m=t; model y=t|m; covar c; run;
