/* expect-rc: 1
   STAT-GENMOD-004: RORDER= outside the binary model and a non-binary
   response with DIST=BINOMIAL (SAS/STAT 15.4 ch.51 p.3511 RORDER=,
   pp.3603-3604). Verified with SAS 9.4 (2026-11-29): RORDER= with
   DIST=NORMAL only logs "The RORDER= option is appropriate only for ...
   The option is not used." and the listing is unchanged (expected table:
   the SAS reference listing of the Getting Started Normal/log model on the
   published nor data); a 3-level response with DIST=BINOMIAL is the ERROR
   pair "The response variable y has 3 levels. A binary response must have
   two levels." + "No valid observations ...", no table, rc 1. Invented data
   for the second step. */
options nocenter linesize=160;
title;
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
proc genmod data=nor rorder=data;
model y = x / dist = normal link = log;
run;
data tri;
input y x;
datalines;
0 1.2
1 2.3
2 0.8
1 3.1
0 1.9
2 2.5
;
proc genmod data=tri; model y = x / dist=bin; run;
