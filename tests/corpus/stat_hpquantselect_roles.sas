/* expect-rc: 2
 * STAT-HPQUANTSELECT-001: PROC HPQUANTSELECT pre-fit tables for BY groups,
 * WEIGHT exclusion (zero, negative, missing), missing response / regressor /
 * CLASS level, ID, NOCLPRINT without CLASS, NOCLPRINT=n, repeated ALPHA= and
 * repeated ID statements. Each step then fails as the D-009 gap for the fit
 * (STAT-HPQUANTSELECT-002), so only the first BY group is listed.
 * Invented data; expected listing verified against a SAS 9.4 run of the same
 * program (2026-11-28); Number of Threads is opensas's truthful 1.
 */
options nosyntaxcheck nodate nonumber nocenter linesize=160 pagesize=max;
data d;
input g y x c $ wt id;
datalines;
1 3 1 a 1 1
1 5 2 b 2 2
1 4 3 a 1 3
1 7 4 b 0 4
1 6 5 a -1 5
1 . 6 b 1 6
1 8 . a 1 7
1 9 8 . 1 8
1 10 9 b . 9
1 11 10 a 1 10
1 12 12 b 1 11
2 2 1 b 1 12
2 4 2 a 1 13
2 5 3 b 2 14
2 6 4 a 1 15
2 9 5 b 1 16
2 8 6 a 1 17
;
title 'P1 by weight missing';
proc hpquantselect data=d;
by g; class c; model y=x c; weight wt; id id;
run;
title 'P2 noclprint noclass noweight';
proc hpquantselect data=d noclprint;
model y=x;
run;
title 'P3 noclprint=2';
proc hpquantselect data=d noclprint=2;
class c; model y=x c;
run;
title 'P11 repeated alpha';
proc hpquantselect data=d alpha=0.1 alpha=0.2;
model y=x / clb;
run;
title 'P12 two id statements char id';
proc hpquantselect data=d;
model y=x; id c; id g;
run;
