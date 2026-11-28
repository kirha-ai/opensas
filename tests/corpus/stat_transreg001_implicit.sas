/* STAT-TRANSREG-001: an IDENTITY independent with CLASS ZERO=NONE (implicit
   intercept model, mean-corrected statistics) and one observation deleted
   for a missing dependent value. Expected listing: SAS 9.4 run of this step
   on the same invented data. */
options nodate nonumber nocenter linesize=160 pagesize=max;
data a;
input y x1 $ x2 $ x;
datalines;
8 a a 1.5
7 a a 2
4 a b 3.1
3 a b 4
5 b a 2.2
4 b a 5
2 b b 6.3
1 b b 1
8 c a 7
7 c a 2.5
5 c b 3.3
2 c b 4.4
. a b 1
;
title 'IDENT'; proc transreg data=a ss2; model identity(y) = identity(x) class(x2 / zero=none); run;
