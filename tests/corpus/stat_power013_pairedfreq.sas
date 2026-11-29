/* STAT-POWER-013: PROC POWER PAIREDFREQ (conditional McNemar test).
   DIST=EXACT_COND and DIST=NORMAL with METHOD=EXACT (power averaged over the
   number of discordant pairs, Actual Alpha), METHOD=CONNOR and
   METHOD=MIETTINEN (forward power, inverse NPAIRS, NFRACTIONAL); all nine
   effect parameterizations of S154 p.7784 (the documented syntax examples of
   pp.7784-7786), SIDES=1/2/U/L with reversed pair order, ALPHA=,
   NULLDISCPROPRATIO=. Expected listings are the SAS 9.4 output of a batched
   run (2026-11-29), invented inputs only.
   expect-rc: 0 */
options nodate nonumber nocenter linesize=160 pagesize=max;
proc power; pairedfreq dist=exact_cond discproportions = 0.15 | 0.45 npairs = 80 power = .; run;
proc power; pairedfreq dist=exact_cond discpropdiff = 0.3 totalpropdisc = 0.6 npairs = 80 power = .; run;
proc power; pairedfreq dist=exact_cond discpropdiff = 0.3 refproportion = 0.15 npairs = 80 power = .; run;
proc power; pairedfreq dist=exact_cond discpropratio = 3 refproportion = 0.15 npairs = 80 power = .; run;
proc power; pairedfreq dist=exact_cond discpropratio = 3 totalpropdisc = 0.6 npairs = 80 power = .; run;
proc power; pairedfreq dist=exact_cond pairedproportions = 0.6 | 0.8 corr = 0.4 npairs = 45 power = .; run;
proc power; pairedfreq dist=exact_cond proportiondiff = 0.2 refproportion = 0.6 corr = 0.4 npairs = 45 power = .; run;
proc power; pairedfreq dist=exact_cond oddsratio = 2.66667 refproportion = 0.6 corr = 0.4 npairs = 45 power = .; run;
proc power; pairedfreq dist=exact_cond relativerisk = 1.33333 refproportion = 0.6 corr = 0.4 npairs = 45 power = .; run;
proc power; pairedfreq dist=normal method=connor discproportions = 0.15 | 0.45 npairs = . power = .9; run;
proc power; pairedfreq dist=normal method=miettinen discproportions = 0.15 | 0.45 npairs = . power = .9; run;
proc power; pairedfreq dist=normal method=connor discproportions = 0.15 | 0.45 npairs = 40 power = .; run;
proc power; pairedfreq dist=normal method=miettinen discproportions = 0.15 | 0.45 npairs = 40 power = .; run;
proc power; pairedfreq dist=normal discproportions = 0.15 | 0.45 npairs = 40 power = .; run;
proc power; pairedfreq dist=normal method=exact sides=1 discproportions = 0.15 | 0.45 npairs = 40 power = .; run;
proc power; pairedfreq discproportions = 0.45 | 0.15 sides=1 npairs = 40 power = .; run;
proc power; pairedfreq dist=normal method=connor sides=1 discproportions = 0.45 | 0.15 npairs = . power = .8; run;
proc power; pairedfreq dist=exact_cond nullratio=1.5 discproportions = 0.15 | 0.45 npairs = 60 power = .; run;
proc power; pairedfreq dist=normal method=connor sides=U discproportions = 0.1 | 0.2 npairs = . power = .8; run;
proc power; pairedfreq dist=normal method=miettinen sides=1 discproportions = 0.1 | 0.2 npairs = . power = .8; run;
proc power; pairedfreq dist=normal method=connor nfractional discproportions = 0.15 | 0.45 npairs = . power = .9; run;
proc power; pairedfreq dist=normal method=exact discproportions = 0.05 | 0.25 npairs = 25 power = .; run;
