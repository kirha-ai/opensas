/* STAT-POWER-013: valid PAIREDFREQ SAS 9.4 syntax that opensas does not
   implement yet. Every step must fail visibly and print no listing.
   expect-rc: 2 (each step is a recognized, unimplemented feature) */
options nosyntaxcheck;
/* 1-2: scenario lists (SAS prints an Index table; STAT-POWER-008/009) */
proc power; pairedfreq discproportions = 0.15 0.2 | 0.45 npairs = 80 power = .; run;
proc power; pairedfreq discproportions = 0.15 | 0.45 npairs = 40 80 power = .; run;
/* 3: OUTPUTORDER= */
proc power; pairedfreq outputorder=syntax discproportions = 0.15 | 0.45 npairs = 80 power = .; run;
/* 4: NFRACTIONAL with a supplied NPAIRS (STAT-POWER-010) */
proc power; pairedfreq dist=normal method=connor nfractional discproportions = 0.15 | 0.45 npairs = 40.5 power = .; run;
/* 5: SIDES=1 with a zero effect */
proc power; pairedfreq sides=1 discproportions = 0.2 | 0.2 npairs = 30 power = .; run;
/* 6-8: ONESAMPLEMEANS equivalence (Owen's Q) and CI=T precision; SAS 9.4 prints listings */
proc power; onesamplemeans test=equiv lower=-2 upper=2 mean=0.5 stddev=3 ntotal=40 power=.; run;
proc power; onesamplemeans test=equiv dist=lognormal lower=0.8 upper=1.25 mean=1.05 cv=0.25 ntotal=30 power=.; run;
proc power; onesamplemeans ci=t halfwidth=1 stddev=3 ntotal=40 probwidth=.; run;
