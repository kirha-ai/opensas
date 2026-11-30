/* expect-rc: 2
 * STAT-QUANTLIFE-001: PROC QUANTLIFE declarations, CLASS/WEIGHT/BY roles and
 * observation selection are accepted, but the censored quantile regression
 * fit (STAT-QUANTLIFE-002) and its resampling standard errors are not
 * implemented; the step must fail visibly (D-009 gap) without printing the
 * preliminary tables alone. Invented data.
 */
data d;
input g $ y c x w k $;
datalines;
A 5 1 1 1 p
A 7 0 2 2.5 q
A 3 1 3 1 p
A 2 1 6 1.5 p
A 10 1 7 1 q
B 4 1 2 1 r
B 6 1 3 1 p
B 8 0 4 2 r
B 5 1 5 1 p
;
run;
proc quantlife data=d seed=7 alpha=0.1 nrep=30;
by g;
class k;
model y*c(0)=x k / quantile=0.5;
weight w;
run;
