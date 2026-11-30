/* STAT-ICPHREG-001: PROC ICPHREG default break points ("Choosing Break
 * Points", p.5222) through BASEHAZ=PCH(NINTERVAL=) / PCH(N=). HIV2 is the
 * published chapter 70 Getting Started HIV data plus two invented
 * right-censored rows (lower bounds 20 and 21, so every hazard interval is
 * reached by a lower bound); INV is invented. NINTERVAL=3 on HIV2 exercises
 * the integer-quantile midpoint rule (M=24: breaks 7.25 and 13.5). Expected
 * listing: real SAS 9.4 / SAS/STAT 15.4 output of this program (2026-11-29).
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
title; footnote;
data hiv;
input Left Right Stage Dose CdLow CdHigh;
if (Left=0) then Left=.;
if (Right>=26) then Right=.;
datalines;
0 16 0 0 0 1
15 26 0 0 0 1
12 26 0 0 0 1
17 26 0 0 0 1
13 26 0 0 0 1
0 24 0 0 1 0
6 26 0 1 1 0
0 15 0 1 1 0
14 26 0 1 1 0
12 26 0 1 1 0
13 26 0 1 0 1
12 26 0 1 1 0
12 26 0 1 1 0
0 18 0 1 0 1
0 14 0 1 0 1
0 17 0 1 1 0
0 15 0 1 1 0
3 26 1 0 0 1
4 26 1 0 0 1
1 11 1 0 0 1
13 19 1 0 0 1
0 6 1 0 0 1
0 11 1 1 0 0
6 26 1 1 0 0
0 6 1 1 0 0
2 12 1 1 0 0
1 17 1 1 1 0
0 14 1 1 0 0
0 25 1 1 0 1
2 11 1 1 0 0
0 14 1 1 0 0
;
data hiv2; set hiv end=e; output; if e then do; Left=20; Right=.; Stage=0; Dose=0; output; Left=21; Right=.; Stage=1; Dose=1; output; end; run;
data inv;
input lo hi x;
if lo=0 then lo=.;
datalines;
0 3 0.5
1 4 1.2
2 7 -0.3
0 2 0.8
4 . 0.1
5 9 -1.0
3 6 0.4
6 . -0.6
0 5 1.5
7 . 0.0
2 5 0.9
8 . -1.2
;
proc icphreg data=hiv2;
class Stage / desc;
model (Left, Right) = Stage / basehaz=pch(ninterval=3);
run;
proc icphreg data=inv;
model (lo, hi) = x / basehaz=pch(n=2);
run;
