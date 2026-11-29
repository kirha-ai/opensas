/* STAT-POWER-012: PROC POWER ONESAMPLEFREQ analyses: TEST=EXACT, TEST=Z and
   TEST=ADJZ with METHOD=EXACT (binomial enumeration, lower/upper critical
   values, Actual Alpha) and METHOD=NORMAL (VAREST=NULL|SAMPLE), SIDES=1/2/U/L,
   forward power and inverse NTOTAL, lists in POWER= or NTOTAL= (Index table).
   The first two steps are the STAT-POWER-012 reference program (S154 Example
   96.2) steps 1-2 unchanged; their expected words are the SAS 9.4 reference
   listing. The other steps and their expected words are SAS 9.4 listings from
   the batched run of 2026-11-29 (titles removed). */
options nodate nonumber nocenter linesize=160 pagesize=max;
proc power;
onesamplefreq test=z method=normal sides = 1 alpha = 0.05 nullproportion = 0.3 proportion = 0.2 ntotal = . power = 0.8;
run;
proc power;
onesamplefreq test=adjz method=normal sides = 1 alpha = 0.05 nullproportion = 0.3 proportion = 0.2 ntotal = . power = 0.8;
run;
proc power; onesamplefreq test=exact sides=1 alpha=0.05 nullproportion=0.3 proportion=0.2 ntotal=119 power=.; run;
proc power; onesamplefreq test=exact nullproportion=0.2 proportion=0.3 ntotal=100 power=.; run;
proc power; onesamplefreq test=exact sides=U proportion=0.15 nullproportion=0.1 ntotal=130 power=.; run;
proc power; onesamplefreq test=z method=exact sides=2 nullproportion=0.3 proportion=0.2 ntotal=50 power=.; run;
proc power; onesamplefreq test=adjz method=exact sides=l nullproportion=0.3 proportion=0.2 ntotal=50 power=.; run;
proc power; onesamplefreq test=z method=normal nullproportion=0.8 proportion=0.85 sides=u ntotal=. power=.9; run;
proc power; onesamplefreq test=adjz method=normal nullproportion=0.15 proportion=0.1 sides=l ntotal=. power=.9; run;
proc power; onesamplefreq test=z method=normal sides=2 nullproportion=0.3 proportion=0.2 ntotal=100 power=.; run;
proc power; onesamplefreq test=adjz method=normal sides=2 nullproportion=0.5 proportion=0.6 ntotal=. power=.8; run;
proc power; onesamplefreq test=z varest=sample method=normal sides=2 nullproportion=0.3 proportion=0.2 ntotal=. power=.8; run;
proc power; onesamplefreq test=exact nullproportion=0.3 proportion=0.2 ntotal=20 40 power=.; run;
proc power; onesamplefreq test=adjz method=normal sides=2 nullproportion=0.5 proportion=0.6 ntotal=80 power=.; run;
proc power; onesamplefreq test=z method=normal sides=2 nullproportion=0.3 proportion=0.2 ntotal=. power=.8 .9; run;
proc power; onesamplefreq test=adjz varest=sample method=normal sides=u nullproportion=0.3 proportion=0.4 ntotal=60 power=.; run;
proc power; onesamplefreq test=z method=normal sides=2 alpha=0.2 nullproportion=0.1 proportion=0.09 ntotal=10 power=.; run;
proc power; onesamplefreq test=z method=exact sides=2 nullproportion=0.02 proportion=0.05 ntotal=30 power=.; run;
