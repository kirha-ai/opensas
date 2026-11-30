/* expect-rc: 2
 * STAT-MCMC-001: PROC MCMC declarations, basic options, PARMS/PRIOR/MODEL
 * roles, MISSING= selection and BY are checked, but every listing continues
 * with posterior sampling from the SAS random stream (STAT-MCMC-002), which
 * opensas does not reproduce. The step must fail visibly (D-009 gap) with no
 * partial listing and no estimate. Invented data (the reference case of this
 * ticket), then the same model in BY groups.
 */
data sample;
input x y group $ freq weight;
datalines;
43 40 A 1 1
90 84 A 2 1
84 88 A 1 2
87 80 A 1 1
116 110 A 1 1
95 91 A 1 2
86 79 B 1 1
99 101 B 2 1
93 90 B 1 2
92 85 B 1 1
121 115 B 1 1
71 72 B 1 2
;
run;
proc mcmc data=sample seed=271828 nbi=100 nmc=1000 diag=none;
parms mu 90;
prior mu ~ normal(0,var=10000);
model x ~ normal(mu,var=100);
run;
proc mcmc data=sample seed=271828 nbi=100 nmc=1000 diag=none stats=none missing=cc;
by group;
parms mu 90;
prior mu ~ normal(0,var=10000);
model x ~ normal(mu,var=100);
run;
