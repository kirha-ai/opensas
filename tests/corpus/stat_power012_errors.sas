/* STAT-POWER-012: ONESAMPLEFREQ user errors. SAS 9.4 (2026-11-29 batched
   run): solving NTOTAL= for TEST=EXACT gives "ERROR: NTOTAL is not available
   as a result option for TEST=EXACT."; omitting POWER= gives "ERROR: No option
   designated as the result." / "The POWER option is required for TEST=EXACT.".
   ONECORR DIST=T with NULLCORR= gives "ERROR: The NULLCORR option is invalid
   for TEST=PEARSON and DIST=T." (second batched run, same day). A null proportion of 1 is outside the documented range 0 < p0 < 1.
   expect-rc: 1 */
options nosyntaxcheck;
proc power; onesamplefreq test=exact nullproportion=0.3 proportion=0.2 ntotal=. power=.8; run;
proc power; onesamplefreq nullproportion=0.3 proportion=0.2 ntotal=40; run;
proc power; onesamplefreq test=z method=normal nullproportion=1 proportion=0.2 ntotal=40 power=.; run;
proc power; onecorr dist=t nullcorr=0.2 corr=0.4 ntotal=60 power=.; run;
