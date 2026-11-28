/* expect-rc: 2
 * STAT-CAUSALMED-001: a complete, valid PROC CAUSALMED request (DECOMP, BY,
 * CLASS, FREQ, WEIGHT, MEDIATOR, MODEL, COVAR, EVALUATE) parses and selects
 * its observations, then fails visibly (D-009 gap) and prints nothing: model
 * fitting and effect estimation belong to STAT-CAUSALMED-002/-003/-004/-007.
 * Invented data.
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
proc causalmed data=s decomp;
by g;
class t m y / descending;
freq f;
weight w;
mediator m=t;
model y=t|m;
covar c;
evaluate 'Mediator one' m=1 / nodecomp;
run;
