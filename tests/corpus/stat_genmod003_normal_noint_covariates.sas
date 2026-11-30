/* STAT-GENMOD-003: NOINT in the Normal model with covariates only: the
   Lagrange multiplier statistic for the intercept (observed information,
   "." when not positive). Data: published SAS/STAT Example 51.1 (drug data).
   Every expected table is the SAS 9.4 (SAS/STAT 15.4) listing of these same
   steps, captured 2026-11-29 with real SAS; only the blank line SAS writes at
   each new page is not reproduced. Nothing is regenerated from opensas. */
options nodate nonumber nocenter linesize=160 pagesize=max;
ods graphics off;
data drug;
input drug$ x r n @@;
datalines;
A .1 1 10 A .23 2 12 A .67 1 9
B .2 3 13 B .3 4 15 B .45 5 16 B .78 5 13
C .04 0 10 C .15 0 11 C .56 1 12 C .7 2 12
D .34 5 10 D .6 5 9 D .7 8 10
E .2 12 20 E .34 15 20 E .56 13 15 E .8 17 20
;
data m;
input g $ k x r n @@;
datalines;
a 1 1 2 10 b 2 2 3 12 c 5 1 4 10 d 1 2 6 12 e 2 1 3 10 f 5 2 7 12 g 1 3 8 11 h 2 1 5 10
a 5 3 4 9 b 1 2 6 11 c 2 1 2 10 d 5 2 5 12 e 1 1 3 10 f 2 3 6 12 g 5 2 6 11 h 1 1 4 10
;
data m6; set m; where g in ('a','b','c','d','e','f'); run;
data m7; set m; where g ne 'h'; if g='g' then g2='seventh'; else g2=g; run;
title 'N1 normal noint two';
proc genmod data=drug; model x = r n / noint; run;
title 'Q12 normal noint';
proc genmod data=drug; model x = r / noint; run;
title 'P1'; proc genmod data=drug; model x = n / noint; run;
title 'P2'; proc genmod data=drug; model r = x n / noint; run;
title 'P3'; proc genmod data=drug; model n = x / noint; run;
title 'P4'; proc genmod data=drug; model r = x / noint; run;
