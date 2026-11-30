/* expect-rc: 1
 * STAT-GAMPL-001: an input data set without observations. SAS 9.4 (batched
 * run, 2026-11-28) lists the Performance and Data Access tables, then
 * "ERROR: Invalid or missing data." and stops the step; an input whose
 * every row is dropped (missing response or PARAM() variable) does the
 * same, with or without FREQ (same run). Thread count is
 * opensas's truthful 1 (SAS: 2). Invented data.
 */
options nosyntaxcheck;
title;
data e;
input y x;
stop;
datalines;
1 2
;
run;
proc gampl data=e seed=1;
model y = param(x);
run;
data m;
input y x f;
datalines;
. 1 1
. 2 1
3 . 1
;
run;
proc gampl data=m seed=1;
model y = param(x);
run;
proc gampl data=m seed=1;
model y = param(x);
freq f;
run;
