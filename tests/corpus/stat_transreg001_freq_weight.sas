/* STAT-TRANSREG-001: FREQ (truncated, zero and missing frequencies) and
   WEIGHT (zero/negative/missing weights), with a missing dependent value.
   Expected listing from SAS 9.4 runs of these exact steps; invented data. */
options nodate nonumber nocenter linesize=160 pagesize=max;
data a;
input y x1 $ x2 $ f w;
datalines;
8 a a 1 1
7 a a 2 2
4 a b 1 0.5
3 a b 1 1
5 b a 0 1
4 b a 1.5 3
2 b b 1 1
1 b b 1 -1
8 c a . 1
7 c a 3 .
5 c b 1 2
2 c b 2 1
. a b 1 1
;
title 'FREQ'; proc transreg data=a ss2; model identity(y) = class(x1 x2 / effects); freq f; run;
title 'WEIGHT'; proc transreg data=a ss2; model identity(y) = class(x1 x2 / effects); weight w; run;
title 'NOSS2'; proc transreg data=a; model identity(y) = class(x1 x2 / effects); id x1; run;
