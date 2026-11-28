/* STAT-LIFETEST-002 / STAT-LIFETEST-001 display rules: BY groups whose times
 * and rank statistics differ in magnitude (each group sets its own decimals),
 * titles repeated before the BY line on every page; times in [10, 100) (4
 * decimals) with character levels longer than the STRATA name (covariance
 * level column as wide as the longest level); a formatted numeric STRATA
 * variable with a 3-character name and times in [1000, 10000) (2 decimals).
 * Invented data. Expected output: SAS 9.4 / SAS/STAT 15.4 listing of this
 * exact program (batched reference run, 2026-11-28), not opensas output.
 */
options nosyntaxcheck obs=max firstobs=1 nodate nonumber nocenter linesize=160 pagesize=max nostimer nofullstimer validvarname=v7 validmemname=compatible locale=en_US;
title; footnote;
ods _all_ close;
ods listing;
ods graphics off;
proc format; value Rx 1='Drug X' 0='Placebo'; run;
data byg; input g time status group $; datalines;
1 1 1 A
1 2 0 A
1 3 1 A
1 4 1 A
1 2 1 B
1 5 1 B
1 6 0 B
1 7 1 B
2 110 1 A
2 230 1 A
2 340 0 A
2 450 1 A
2 120 1 B
2 260 1 B
2 380 1 B
2 590 0 B
;
run;
title 'P1';
proc lifetest data=byg; by g; time time*status(0); strata group; run;
data arm; input time status arm $; datalines;
11 1 Placebo
23 1 Placebo
35 0 Placebo
47 1 Placebo
52 1 Placebo
14 1 Drug
29 1 Drug
38 1 Drug
61 0 Drug
76 1 Drug
;
run;
title 'P2';
proc lifetest data=arm; time time*status(0); strata arm; run;
data trt; input time status trt; format trt Rx.; datalines;
1100 1 1
2300 1 1
3500 0 1
4700 1 1
1400 1 0
2900 1 0
3800 1 0
6100 0 0
;
run;
title 'P3';
proc lifetest data=trt; time time*status(0); strata trt; run;
