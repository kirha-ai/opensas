/* expect-rc: 1
 * STAT-GAMPL-001: documented invalid declarations stop the PROC GAMPL step
 * with the SAS 9.4 messages (batched SAS run, 2026-11-28): BY (GAMPL has no
 * BY statement: ERROR 180-322), duplicate FREQ / WEIGHT / MODEL, ORDER= (not
 * a GAMPL option: ERROR 22-322), character FREQ and WEIGHT variables,
 * ALPHA= and NAMELEN= out of range, and no MODEL statement. Nothing is
 * listed; duplicating both FREQ and WEIGHT logs the WEIGHT message, then
 * the FREQ message. Invented data.
 */
options nosyntaxcheck;
data d;
input y x f w c $;
datalines;
1 1 1 1 a
2 2 2 1 b
3 3 1 2 a
;
run;
proc gampl data=d seed=1;
by c;
model y = param(x);
run;
proc gampl data=d seed=1;
model y = param(x);
freq f; freq w;
run;
proc gampl data=d seed=1;
model y = param(x);
weight f; weight w;
run;
proc gampl data=d seed=1;
model y = param(x);
model x = param(y);
run;
proc gampl data=d order=data;
model y = param(x);
run;
proc gampl data=d seed=1;
model y = param(x);
freq c;
run;
proc gampl data=d seed=1;
model y = param(x);
weight c;
run;
proc gampl data=d alpha=2;
model y = param(x);
run;
proc gampl data=d namelen=10;
model y = param(x);
run;
proc gampl data=d seed=1;
run;
proc gampl data=d seed=1;
model y = param(x);
freq f; freq x; weight f; weight x;
run;
