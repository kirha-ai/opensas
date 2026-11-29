/* STAT-POWER-011: valid SAS 9.4 that opensas does not implement yet, and
   two user errors whose SAS 9.4 text was seen in the 2026-11-29 run.
   Every step must fail visibly and print no listing.
   expect-rc: 2 (recognized, unimplemented features) */
options nosyntaxcheck;
proc power; logistic vardist("x1") = normal(0, 1) testpredictor = "x1" testoddsratio = 1.5 responseprob = 0.2 ntotal = 100 power = .; run;
proc power; custom dist=corr corr=0.3 modeldf=3 testdf=1 ntotal=130 power=.; run;
proc power; custom dist=chisquare primnc=0.1 testdf=1 nfractional ntotal=. power=0.9; run;
proc power; custom dist=chisquare primnc=0.1 testdf=1 ntotal=10.5 power=.; run;
proc power; custom dist=chisquare primnc=0.1 testdf=1 2 ntotal=50 power=.; run;
proc power; coxreg hazardratio=1.4 stddev=1.2 eventprob=0.8 ntotal=80 power=. outputorder=syntax; run;
proc power; custom dist=chisquare primnc=0 testdf=1 ntotal=100 power=.; run;
proc power; custom dist=chisquare primnc=0.1 ntotal=100 power=.; run;
