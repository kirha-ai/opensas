/* expect-rc: 2
 * STAT-CAUSALMED-004: a binary outcome with LINK=LOG (risk ratio scale) stays a loud gap.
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
data b; set b; yb = (y > 3); run;
proc causalmed data=b;
  class t m yb;
  mediator m = t;
  model yb = t m / link=log;
run;
