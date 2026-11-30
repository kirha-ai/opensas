/* STAT-CAUSALMED-004: MODEL outcome types (p.2389, Tables 38.3/38.4).
 * Continuous outcome (default NORMAL/IDENTITY, T|M with a covariate, and
 * M T / DIST=NORMAL), count outcome DIST=POISSON (default LOG link, with a
 * covariate). Invented data; expected listing from SAS 9.4
 * (2026-11-29).
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
title;
data a;
  input t m y c x;
  datalines;
0 0 2.1 0 1.2
0 0 3.4 1 0.5
0 1 4.0 0 2.2
0 0 1.7 1 1.9
0 1 5.2 0 0.3
0 0 2.9 1 1.1
0 1 3.8 2 2.5
0 0 2.2 3 0.8
1 1 6.1 2 1.4
1 0 3.3 4 2.0
1 1 5.9 3 0.9
1 1 7.2 1 1.6
1 0 4.1 0 2.8
1 1 6.6 2 0.4
1 0 2.8 1 1.3
1 1 5.5 5 2.1
0 1 3.1 0 1.0
1 0 3.9 2 1.7
0 0 2.6 1 0.6
1 1 6.8 3 2.4
;
proc causalmed data=a;
  class t m;
  mediator m = t;
  model y = t|m;
  covar x;
run;
proc causalmed data=a;
  class t m;
  mediator m = t;
  model y = m t / dist=normal;
run;
proc causalmed data=a;
  class t m;
  mediator m = t;
  model c = t m / dist=poisson;
  covar x;
run;
