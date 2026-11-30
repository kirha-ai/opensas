/* expect-rc: 1
 * STAT-GAM-001: SAS 9.4 / STAT 15.4 (verified 2026-11-28 with these invented
 * rows): a CLASS statement after MODEL is a user error ("CLASS statement must
 * precede the MODEL statement."). SAS then deletes the statement and fits
 * anyway; opensas fails loud instead and stops the step with no output.
 */
options nodate nonumber nocenter;
title; footnote;
data a;
input id y x z f c $ u;
datalines;
1 1.2 1 3 2 a 1
2 2.3 2 1 0 b .
3 . 3 4 1 a 1
4 3.1 4 1 . b 1
5 2.2 . 5 1 a 1
6 4.0 6 9 2.7 b 1
7 3.3 7 . 1 a 1
8 5.1 8 2 1 b 1
9 4.4 9 6 1 a 1
10 6.0 10 5 -1 b 1
11 5.5 11 3 1 a 1
12 6.9 12 8 1 b 1
13 6.1 13 7 1 a 1
14 7.7 14 2 1 b 1
15 7.0 15 6 1 a 1
16 8.4 16 4 1 b 1
;
run;
proc gam data=a; model y = param(x) spline(z); class c; run;
