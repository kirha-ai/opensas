/* expect-rc: 1
 * STAT-HPLOGISTIC-001: duplicate FREQ, WEIGHT and MODEL statements are user
 * errors with no listing (SAS 9.4 batched run 2026-11-29: "Only one FREQ
 * statement can be specified." and likewise WEIGHT and MODEL). Invented data.
 */
options nosyntaxcheck;
data base;
input y x f w;
datalines;
0 1 1 1
1 2 1 2
0 3 2 1
1 4 1 1
0 5 1 3
1 6 1 1
1 7 3 1
0 8 1 2
;
proc hplogistic data=base; model y = x; freq f; freq w; run;
proc hplogistic data=base; model y = x; weight f; weight w; run;
proc hplogistic data=base; model y = x; model y = f; run;
