/* STAT-POWER-006: PAIREDMEANS TEST=DIFF, exact paired t (S154 physical
   pp.7799-7808): the one-sample t on the differences, df = NPAIRS-1 and
   sigma_d = sqrt(s1^2 + s2^2 - 2*corr*s1*s2). MEANDIFF= or PAIREDMEANS=,
   STDDEV= or PAIREDSTDDEVS=, CORR=, NPAIRS=, POWER=, SIDES=, NULLDIFF=, ALPHA=,
   NFRACTIONAL; a fractional NPAIRS is rounded down (Nominal/Actual Number of
   Pairs, log NOTE). Every listing below is the SAS 9.4 listing of the same
   statements (batched run of 2026-11-29, titles removed). */
proc power; pairedmeans test=diff meandiff=3 stddev=5 corr=0.4 npairs=30 power=.; run;
proc power; pairedmeans meandiff=3 stddev=5 corr=0.4 npairs=. power=0.9; run;
proc power; pairedmeans pairedmeans=(10 13) pairedstddevs=(4 6) corr=0.5 npairs=25 power=.; run;
proc power; pairedmeans meandiff=3 stddev=5 corr=0.4 npairs=30 power=. sides=u; run;
proc power; pairedmeans meandiff=-3 stddev=5 corr=0.4 npairs=30 power=. sides=1; run;
proc power; pairedmeans meandiff=3 stddev=5 corr=0.4 npairs=. power=0.8 sides=1 nfractional; run;
proc power; pairedmeans meandiff=3 stddev=5 corr=0.4 npairs=30 power=. nulldiff=1 alpha=0.01; run;
proc power; pairedmeans meandiff=3 pairedstddevs=(4 6) corr=0.5 npairs=25 power=.; run;
proc power; pairedmeans pairedmeans=(10 13) stddev=5 corr=0.5 npairs=25 power=.; run;
proc power; pairedmeans meandiff=3 stddev=5 corr=0.4 npairs=30.5 power=.; run;
proc power; pairedmeans meandiff=3 stddev=5 corr=0.4 npairs=. power=0.9 nfractional; run;
