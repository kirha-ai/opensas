/* expect-rc: 2
 * STAT-CAUSALMED-004: DIST=NEGBIN stays a loud D-009 gap with no output.
 * Invented data; SAS 9.4 behaviour verified 2026-11-29.
 */
options nodate nonumber nocenter;
title; footnote;
data b;
 input t m y c;
 datalines;
0 0 2.1 0
0 1 4.0 1
1 1 6.1 2
1 0 3.3 4
0 1 3.1 0
1 0 3.9 2
;
proc causalmed data=b;
  class t m;
  mediator m = t;
  model c = t m / dist=negbin;
run;
