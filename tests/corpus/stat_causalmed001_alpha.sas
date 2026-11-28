/* expect-rc: 1
 * STAT-CAUSALMED-001: SAS 9.4 (verified 2026-11-28) rejects ALPHA=10 and
 * NAMELEN=19 ("The parameter value 10 is not within the required range of 0
 * and 1."), although p.2374 reads ALPHA= values above 1 as percentages.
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
proc causalmed data=s alpha=10; class t m y; mediator m=t; model y=t|m; run;
