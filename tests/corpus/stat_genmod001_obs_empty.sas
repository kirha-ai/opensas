/* STAT-GENMOD-001 close-out: an input emptied by OBS= / FIRSTOBS=.
   SAS 9.4 (SAS/STAT 15.4), batched run 2026-11-29: DATA=NOR(OBS=0),
   DATA=NOR(FIRSTOBS=20) (16 rows; first "WARNING: FIRSTOBS option > number
   of observations in WORK.NOR.") and OPTIONS OBS=0 each log
   "NOTE: No observations in data set WORK.NOR.", print nothing and leave the
   exit status 0. Data: the published Getting Started Normal data. */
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
title 'T1 obs=0';
proc genmod data=nor(obs=0); model y = x / dist=normal; run;
title 'T2 firstobs=20';
proc genmod data=nor(firstobs=20); model y = x / dist=normal; run;
title 'T3 options obs=0';
options obs=0;
proc genmod data=nor; model y = x / dist=normal; run;
options obs=max;
