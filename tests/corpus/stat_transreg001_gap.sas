/* expect-rc: 2
   STAT-TRANSREG-001 boundary: SPLINE expansions (STAT-TRANSREG-002) are valid
   SAS that opensas does not compute yet; the step must fail visibly and
   print nothing. Data: invented. */
options nocenter;
title;
data a;
input y x1 $ x2 $;
datalines;
8 a a
7 a a
4 a b
3 a b
5 b a
4 b a
2 b b
1 b b
8 c a
7 c a
5 c b
2 c b
;
proc transreg data=a ss2;
model identity(y) = spline(y / nknots=4);
run;
