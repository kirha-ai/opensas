/* expect-rc: 2
   STAT-GENMOD-003 boundary: NOINT in the Normal model is implemented
   (with a CLASS effect or covariates only), but not together with a WEIGHT
   (or BY, FREQ, OUTPUT, EFFECTPLOT, LINK=LOG) statement, whose Lagrange
   statistic is not verified. The step must fail visibly (D-009 gap) and
   print nothing. Data: invented. */
data t;
input x r n;
datalines;
0.1 1 10
0.2 3 13
0.4 0 10
0.3 5 10
0.6 12 20
0.5 4 15
;
proc genmod data=t;
model x = r n / noint;
weight n;
run;
