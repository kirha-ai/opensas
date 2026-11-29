/* STAT-POWER-006: one-sided TWOSAMPLEMEANS TEST=DIFF (SIDES=1/U/L scalars):
   pooled noncentral t with df N-2 and noncentrality sqrt(N*w1*w2)*diff/sigma.
   Every listing below is the SAS 9.4 listing of the same statements (batched
   run of 2026-11-29, titles removed). */
proc power; twosamplemeans meandiff=2 stddev=3 ntotal=100 power=. sides=1; run;
proc power; twosamplemeans meandiff=2 stddev=3 ntotal=100 power=. sides=u; run;
proc power; twosamplemeans meandiff=2 stddev=3 ntotal=. power=0.9 sides=1; run;
proc power; twosamplemeans groupmeans=(13 14) stddev=1.2 groupweights=(1 2) ntotal=. power=0.9 sides=u nfractional; run;
proc power; twosamplemeans meandiff=2 stddev=3 ntotal=100 power=. sides=1 nulldiff=0.5; run;
