/* expect-rc: 0
 * STAT-GAMPL-001: PROC GAMPL roles and observation selection on a
 * parametric normal model. FREQ truncates 1.7 to 1 and drops 0 and missing,
 * WEIGHT drops 0 and missing, a missing response or PARAM() variable drops
 * the row: Read 12, Used 6, frequencies 13/9. Expected listing: batched SAS
 * 9.4 run of these invented rows (2026-11-28); the second step is the SAS
 * intercept-only listing of the same run, whose clock seed (no SEED=) is
 * replaced by SEED=1. NOPRINT lists nothing (same run). Number of Threads is opensas's truthful 1 (SAS: 2).
 */
title;
data d;
input y x f w c $;
datalines;
1 1 1 1 a
2 2 2 1 b
3 . 1 1 a
. 4 1 1 b
4 5 0 1 a
5 6 1.7 1 b
6 7 1 0 a
7 8 1 2 b
8 9 . 1 a
9 10 1 . b
3 11 3 0.5 a
2 12 1 1 b
;
run;
proc gampl data=d seed=1;
model y = param(x);
freq f;
weight w;
id c;
run;
proc gampl data=d seed=1;
model y = ;
run;
proc gampl data=d seed=1 noprint;
model y = param(x);
run;
