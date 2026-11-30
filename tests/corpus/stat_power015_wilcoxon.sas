/* STAT-POWER-015: TWOSAMPLEWILCOXON parametric VARDIST= forms binned at
   NBINS quantiles and pooled (S154 physical pp.7915-7917; statement
   pp.7842-7847): normal (default/10/4 bins, N total solve), uniform,
   exponential, logistic, Laplace, lognormal, gamma, beta, ordinal vs normal,
   binomial vs Poisson, and SIDES=U/L. Expected listing tokens from a SAS 9.4
   batched run of 2026-11-29 (invented parameters, no data). */
options nodate nonumber nocenter linesize=160 pagesize=max;
ods graphics off;
proc power; twosamplewilcoxon vardist("a")=normal(0,1) vardist("b")=normal(0.5,1) variables="a"|"b" ntotal=100 power=.; run;
proc power; twosamplewilcoxon vardist("a")=normal(0,1) vardist("b")=normal(0.5,1) variables="a"|"b" nbins=10 ntotal=100 power=.; run;
proc power; twosamplewilcoxon vardist("a")=normal(0,1) vardist("b")=normal(0.5,1) variables="a"|"b" nbins=4 ntotal=100 power=.; run;
proc power; twosamplewilcoxon vardist("a")=normal(0,1) vardist("b")=normal(0.5,1) variables="a"|"b" ntotal=. power=0.8; run;
proc power; twosamplewilcoxon vardist("u")=uniform(0,1) vardist("v")=uniform(0.2,1.2) vardist("e1")=exponential(1) vardist("e2")=exponential(2) variables="u"|"v" ntotal=60 power=.; run;
proc power; twosamplewilcoxon vardist("e1")=exponential(1) vardist("e2")=exponential(2) variables="e1"|"e2" nbins=7 ntotal=50 power=.; run;
proc power; twosamplewilcoxon vardist("l1")=logistic(0,1) vardist("l2")=logistic(1,2) variables="l1"|"l2" nbins=5 ntotal=40 power=.; run;
proc power; twosamplewilcoxon vardist("l1")=laplace(0,1) vardist("l2")=laplace(1,2) variables="l1"|"l2" nbins=5 ntotal=40 power=.; run;
proc power; twosamplewilcoxon vardist("l1")=lognormal(0,1) vardist("l2")=lognormal(0.5,1) variables="l1"|"l2" nbins=5 ntotal=40 power=.; run;
proc power; twosamplewilcoxon vardist("g1")=gamma(1.5,2) vardist("g2")=gamma(3,2) variables="g1"|"g2" nbins=5 ntotal=40 power=.; run;
proc power; twosamplewilcoxon vardist("b1")=beta(1,2) vardist("b2")=beta(2,2,0,2) variables="b1"|"b2" nbins=5 ntotal=40 power=.; run;
proc power; twosamplewilcoxon vardist("o1")=ordinal((0 1 2):(.2 .3 .5)) vardist("o2")=ordinal((0 1 2):(.4 .3 .3)) variables="o1"|"o2" sides=U ntotal=100 power=.; run;
proc power; twosamplewilcoxon vardist("o1")=ordinal((0 1 2):(.2 .3 .5)) vardist("o2")=ordinal((0 1 2):(.4 .3 .3)) variables="o1"|"o2" sides=L ntotal=100 power=.; run;
proc power; twosamplewilcoxon vardist("o1")=ordinal((0 1 2):(.2 .3 .5)) vardist("n")=normal(1,1) variables="o1"|"n" nbins=4 ntotal=100 power=.; run;
proc power; twosamplewilcoxon vardist("b")=binomial(.3,3) vardist("p")=poisson(2) variables="b"|"p" nbins=5 ntotal=100 power=.; run;
