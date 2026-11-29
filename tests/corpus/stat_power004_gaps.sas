/* STAT-POWER-004: valid SAS 9.4 that opensas does not implement yet.
   Every step must fail visibly and print no listing.
   expect-rc: 2 (each step is a recognized, unimplemented feature) */
options nosyntaxcheck;
proc power; onesamplefreq test=exact nullproportion=0.2 proportion=0.3 ntotal=100 power=.; run;
proc power; onecorr dist=t npartialvars=4 corr=0.45 ntotal=. power=0.85; run;
proc power; multreg model=fixed nfullpredictors=7 ntestpredictors=3 rsquarefull=0.9 rsquarediff=0.1 ntotal=. power=0.9; run;
proc power; multreg noint nfullpredictors=3 ntestpredictors=1 partialcorr=0.3 ntotal=50 power=.; run;
proc power; multreg nfullpredictors=3 nreducedpredictors=2 partialcorr=0.3 ntotal=50 power=.; run;
proc power; multreg nfullpredictors=7 ntestpredictors=1 partialcorr=0.5 ntotal=9 power=.; run;
proc power; onecorr corr=0.3 0.4 ntotal=50 power=.; run;
proc power; onecorr nfrac corr=0.3 ntotal=. power=0.9; run;
