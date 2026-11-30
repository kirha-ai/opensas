/* STAT-POWER-012: PROC POWER ONECORR DIST=T (t test for Pearson
   correlation, S154 physical p.7856): two-sided (the MULTREG p1 = 1 exact
   law), one-sided fixed X (noncentral t) and random X (noncentral t averaged
   over the chi-square predictor sum of squares), forward power and inverse
   NTOTAL. Expected words are the SAS 9.4 listings of the batched run of
   2026-11-29 (titles removed). */
options nodate nonumber nocenter linesize=160 pagesize=max;
proc power; onecorr dist=t npartialvars=4 corr=0.45 ntotal=40 power=.; run;
proc power; onecorr dist=t model=fixed corr=0.3 ntotal=60 power=.; run;
proc power; onecorr dist=t model=fixed sides=u corr=0.3 ntotal=60 power=.; run;
proc power; onecorr dist=t sides=1 corr=0.3 ntotal=60 power=.; run;
proc power; onecorr dist=t npartialvars=4 corr=0.45 ntotal=. power=0.85; run;
proc power; onecorr dist=t model=fixed sides=l corr=-0.25 alpha=0.1 ntotal=. power=0.8; run;
