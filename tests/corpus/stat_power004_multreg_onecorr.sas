/* STAT-POWER-004: PROC POWER MULTREG (Type III F test, MODEL=RANDOM exact
   partial-correlation law and MODEL=FIXED noncentral F) and ONECORR
   DIST=FISHERZ (normal approximation with Actual Alpha), forward power and
   inverse NTOTAL, scenario lists in POWER= or NTOTAL= (Index tables).
   The first three steps are S154 Example 96.5 (the STAT-POWER-004 reference
   program with only its `plot x=n min=50 max=150;` statement removed, ODS
   lines dropped); their expected words are the SAS 9.4 reference listing.
   The other steps and their expected words are SAS 9.4 listings from the
   batched run of 2026-11-29 (titles removed). Fixed elements list supplied
   parameters before defaults in the documented internal order.
   Left out: the same run's `multreg nfullpredictors=7 ntestpredictors=1
   partialcorr=0.5 ntotal=10` (SAS 0.095); the exact value is 0.09449987
   (independent density integration, unit test in src/stat/power_corr.zig),
   so opensas prints 0.094: a rounding-tie difference of SAS residue. */
options nodate nonumber nocenter linesize=160 pagesize=max;
proc power; multreg model = random nfullpredictors = 7 ntestpredictors = 1 partialcorr = 0.35 ntotal = 100 power = .; run;
proc power; onecorr dist=fisherz npvars = 6 corr = 0.35 nullcorr = 0.2 sides = 1 ntotal = 100 power = .; run;
proc power; onecorr dist=fisherz npvars = 6 corr = 0.35 nullcorr = 0.2 sides = 1 ntotal = . power = 0.85 0.95; run;
proc power; multreg nfullpredictors=3 ntestpredictors=2 partialcorr=0.3 ntotal=50 power=.; run;
proc power; multreg model=fixed nfullpredictors=3 ntestpredictors=2 partialcorr=0.3 ntotal=50 power=.; run;
proc power; multreg model=random alpha=0.01 nfullpredictors=7 ntestpredictors=3 partialcorr=0.35 ntotal=. power=0.9; run;
proc power; multreg nfullpredictors=3 ntestpredictors=1 partialcorr=0.3 ntotal=50 100 power=.; run;
proc power; multreg model=fixed nfullpredictors=4 ntestpredictors=2 partialcorr=0.25 ntotal=. power=0.8 0.9; run;
proc power; onecorr dist=fisherz nullcorr=0.15 corr=0.35 ntotal=180 power=.; run;
proc power; onecorr corr=0.35 ntotal=. power=0.9; run;
proc power; onecorr sides=L corr=-0.3 nullcorr=0 alpha=0.1 npvars=2 ntotal=40 60 power=.; run;
proc power; onecorr nullcorr=0.8 corr=0.9 ntotal=12 power=.; run;
proc power; onecorr sides=1 corr=0.1 nullcorr=0.3 ntotal=. power=0.8; run;
