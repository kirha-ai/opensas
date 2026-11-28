/* expect-rc: 1
 * STAT-MCMC-001: documented invalid PROC MCMC input stops the step with the
 * SAS 9.4 messages (verified in a batched SAS run): an unknown PROC option
 * (ERROR 22-322), an unknown MISSING= keyword, NMC=0, a missing MODEL
 * statement, PARMS without PRIOR, a BY variable out of DESCENDING order, an
 * empty input and an input whose every observation has a missing covariate
 * under MISSING=CC. Nothing is listed. Invented data.
 */
options nosyntaxcheck;
data d;
input x y g $;
datalines;
1 2 A
. 3 A
2 . A
3 4 A
4 5 B
5 . B
6 7 B
;
run;
proc mcmc data=d seed=1 bogus=3;
parms b 0;
prior b ~ normal(0,var=100);
model y ~ normal(b*x,var=1);
run;
proc mcmc data=d seed=1 nmc=20 missing=foo;
parms b 0;
prior b ~ normal(0,var=100);
model y ~ normal(b*x,var=1);
run;
proc mcmc data=d seed=1 nmc=0;
parms b 0;
prior b ~ normal(0,var=100);
model y ~ normal(b*x,var=1);
run;
proc mcmc data=d seed=1 nmc=20;
parms b 0;
prior b ~ normal(0,var=100);
run;
proc mcmc data=d seed=1 nmc=20;
parms b 0;
model y ~ normal(b*x,var=1);
run;
proc mcmc data=d seed=1 nbi=10 nmc=20 diag=none stats=none;
by descending g;
parms b 0;
prior b ~ normal(0,var=100);
model y ~ normal(b*x,var=1);
run;
data e;
set d;
stop;
run;
proc mcmc data=e seed=1 nmc=20;
parms b 0;
prior b ~ normal(0,var=100);
model y ~ normal(b*x,var=1);
run;
data m;
x = .; y = 1; output;
x = .; y = 2; output;
run;
proc mcmc data=m seed=1 nmc=20 missing=cc;
parms b 0;
prior b ~ normal(0,var=100);
model y ~ normal(b*x,var=1);
run;
