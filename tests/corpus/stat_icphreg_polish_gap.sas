/* expect-rc: 2
 * STAT-ICPHREG-001: default break points (NINTERVAL=5) that leave baseline
 * hazards on the lower bound 0. SAS reaches the same constrained maximiser,
 * but which of those hazards its polishing fixes (DF 0, "Fixed Parameters")
 * and which stay free at 0.0000 (aliasing an effect through the
 * near-singular Hessian) follows its optimiser path, so each step must fail
 * visibly (D-009 gap) without printing a partial analysis. The third step
 * has a last hazard interval that no lower bound reaches (no finite
 * maximum; SAS prints its optimiser stopping point). HIV2 = published
 * chapter 70 HIV data plus two invented right-censored rows; INV invented.
 */
options nosyntaxcheck nodate nonumber nocenter linesize=160 pagesize=max;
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
class Stage Dose / desc;
model (Left, Right) = Stage Dose;
run;
proc icphreg data=inv;
model (lo, hi) = x / base=pch;
run;
proc icphreg data=hiv;
class Stage Dose / desc;
model (Left, Right) = Stage Dose;
run;
