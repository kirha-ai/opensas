/* STAT-POWER-011: PROC POWER CUSTOM (DIST=CHISQUARE, F, T, NORMAL) and
   COXREG (Hsieh-Lavori score test): forward power, inverse NTOTAL and
   EVENTSTOTAL, scenario lists in PRIMNC=, NTOTAL=, POWER= or HAZARDRATIO=.
   The first step is the PROC POWER step of S154 Example 96.11 (the
   STAT-POWER-011 reference program) with its macro noncentralities written
   as the six-decimal values the reference listing prints; its expected words
   are the SAS 9.4 reference listing. The other steps and their expected
   words are SAS 9.4 listings from the batched run of 2026-11-29. */
options nodate nonumber nocenter linesize=160 pagesize=max;
proc power; custom dist = chisquare primnc = 0.049506 0.051396 testdf = 1 ntotal = 100 power = .; run;
proc power; custom dist=chisquare primnc=0.23 testdf=2 pncmult=0.5 critmult=1.2 alpha=0.01 ntotal=30 power=.; run;
proc power; custom dist=chisquare primnc=0.04 testdf=1 ntotal=. power=0.9; run;
proc power; custom dist=chisquare primnc=0.04 testdf=1 ntotal=. power=0.8 0.9; run;
proc power; custom dist=chisquare primnc=0.04 testdf=1 ntotal=50 100 power=.; run;
proc power; custom dist=f primnc=0.04 modeldf=5 testdf=2 ntotal=. power=0.9; run;
proc power; custom dist=f primnc=0.04 modeldf=5 testdf=2 ntotal=200 power=.; run;
proc power; custom dist=t primnc=0.2 modeldf=2 ntotal=200 power=.; run;
proc power; custom dist=t primnc=0.2 modeldf=2 sides=1 ntotal=200 power=.; run;
proc power; custom dist=normal primnc=0.2 ntotal=. power=0.9; run;
proc power; custom dist=normal primnc=0.2 ntotal=100 power=.; run;
proc power; coxreg hazardratio=1.4 rsquare=0.15 stddev=1.2 ntotal=80 eventprob=0.8 power=.; run;
proc power; coxreg hazardratio=1.6 rsquare=0.2 stddev=1.1 power=0.9 eventstotal=.; run;
proc power; coxreg hazardratio=1.4 stddev=1.2 ntotal=. eventprob=0.8 power=0.9; run;
proc power; coxreg hazardratio=0.7 sides=1 stddev=1 ntotal=. eventprob=0.5 power=0.8; run;
proc power; coxreg hazardratio=1.4 1.6 rsquare=0.15 stddev=1.2 ntotal=80 eventprob=0.8 power=.; run;
proc power; coxreg hazardratio=1.4 stddev=1.2 eventstotal=50 power=.; run;
