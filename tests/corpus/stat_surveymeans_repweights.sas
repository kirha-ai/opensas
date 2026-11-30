/* STAT-SURVEYMEANS-001: REPWEIGHTS statement (physical pp.9931-9932).
 * Invented data. Expected listing: SAS 9.4 (SAS/STAT 15.4) output of this
 * exact program (2026-11-29; blank lines at step boundaries dropped).
 * Default VARMETHOD=JACKKNIFE with alpha_r=(R-1)/R and df=R; no WEIGHT uses
 * the average replicate weight; VARMETHOD=BRR alpha_r=1/R; DF= and
 * JKCOEFS= value / list; REPCOEFS=; categorical items with truncated
 * limits; STRATA/CLUSTER/RATE= ignored (log WARNING/NOTE); a missing
 * analysis value (subset replicate means). Variance Estimation names the
 * DATA= member and follows Class Level Information.
 */
options nodate nonumber nocenter linesize=160;
data r;
input y w g $ k r1 r2 r3 r4 s c;
datalines;
11 2 a 1 2 2 0 3 1 1
13 1 b 2 1 0 2 1 1 1
12 1 a 1 0 1 2 1 1 2
16 3 b 2 3 4 3 2 2 3
10 2 a 1 2 3 2 2 2 3
14 1 b 1 1 1 1 0 2 4
15 2 a 2 3 2 2 2 2 5
;
title 'R1 repweights jk weight';
proc surveymeans data=r; var y; weight w; repweights r1-r4; run;
title 'R2 repweights no weight';
proc surveymeans data=r; var y; repweights r1-r4; run;
title 'R3 brr';
proc surveymeans data=r varmethod=brr; var y; weight w; repweights r1-r4; run;
title 'R4 df jkcoefs value';
proc surveymeans data=r; var y; weight w; repweights r1-r4 / df=5 jkcoefs=0.5; run;
title 'R5 jkcoefs list class';
proc surveymeans data=r; var y g k; class k; weight w; repweights r1-r4 / jkcoefs=(0.5 0.25 1 0.75); run;
title 'R6 repweights with strata cluster rate';
proc surveymeans data=r rate=0.1; var y; weight w; strata s; cluster c; repweights r1-r4; run;
data rm; set r; if _n_=3 then y=.; run;
title 'R7 repweights missing analysis';
proc surveymeans data=rm; var y; weight w; repweights r1-r4; run;
title 'R8 varmethod jk explicit repcoefs';
proc surveymeans data=r varmethod=jackknife; var y; weight w; repweights r1 r2 r3 / repcoefs=2; run;
