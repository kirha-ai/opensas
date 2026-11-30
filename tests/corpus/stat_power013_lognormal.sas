/* STAT-POWER-013: PROC POWER ONESAMPLEMEANS TEST=T DIST=LOGNORMAL (S154
   pp.7887-7888): geometric means and CV, forward power and inverse NTOTAL,
   SIDES=1/2/U, ALPHA=. Expected listings are the SAS 9.4 output of a batched
   run (2026-11-29), invented inputs only.
   expect-rc: 0 */
options nodate nonumber nocenter linesize=160 pagesize=max;
proc power; onesamplemeans dist=lognormal nullmean=10 mean=12 cv=0.5 ntotal=30 power=.; run;
proc power; onesamplemeans dist=lognormal sides=1 nullmean=10 mean=8 cv=0.4 ntotal=20 power=.; run;
proc power; onesamplemeans dist=lognormal nullmean=10 mean=12 cv=0.5 ntotal=. power=0.9; run;
proc power; onesamplemeans dist=lognormal sides=U alpha=0.1 nullmean=5 mean=6 cv=0.8 ntotal=25 power=.; run;
