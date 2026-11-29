/* expect-rc: 2
   STAT-GENMOD-003 boundary: NOINT in the Normal model is implemented only
   with a GLM CLASS main effect. With covariates only, SAS 9.4 prints a
   Lagrange multiplier statistic whose rule is not established (2026-11-29:
   "." for one covariate, 19.48 for two), so the step fails visibly (D-009
   gap) and prints nothing. Data: invented. */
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
run;
