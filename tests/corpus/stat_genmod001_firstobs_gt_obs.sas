/* STAT-GENMOD-001 close-out: FIRSTOBS= greater than OBS= on DATA=.
   expect-rc: 1
   SAS 9.4 (SAS/STAT 15.4), batched run 2026-11-29: the log gets
   "ERROR: FIRSTOBS option > OBS option - no data to read from file WORK.NOR."
   and "ERROR: No data set open to look up variables."; nothing is printed.
   Data: the published Getting Started Normal data. */
options nodate nonumber nocenter linesize=160 pagesize=max;
title; footnote;
data nor;
input x y;
datalines;
0 5
0 7
0 9
1 7
1 10
1 8
2 11
2 9
3 16
3 13
3 14
4 25
4 24
5 34
5 32
5 30
;
title 'T4 firstobs=3 obs=2';
proc genmod data=nor(firstobs=3 obs=2); model y = x / dist=normal; run;
