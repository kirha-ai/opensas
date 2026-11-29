/* STAT-POWER-001 / STAT-POWER-002: valid SAS 9.4 that opensas does not implement.
   Every step must fail visibly and print no listing (SAS behaviour from the
   runs of 2026-11-29 is noted per group).
   expect-rc: 2 (each step is a recognized, unimplemented feature) */
options nosyntaxcheck;
/* 1: PLOT statement and graph (STAT-POWER-017) */
proc power; onesamplemeans mean=5 10 ntotal=150 stddev=30 50 power=.; plot x=n min=100 max=200; run;
/* 2-5: SAS adjusts the total and prints Nominal/Actual Total Sample Size (STAT-POWER-010) */
proc power; twosamplemeans meandiff=1 stddev=1.2 groupweights=(1 2) ntotal=31 power=.; run;
proc power; twosamplemeans meandiff=1 stddev=1.2 ntotal=31 power=.; run;
proc power; twosamplemeans meandiff=1 stddev=1.2 ntotal=30.5 power=.; run;
proc power; onesamplemeans mean=1 stddev=1 ntotal=10.5 power=.; run;
/* 6-11: degenerate scenarios; SAS prints the row with Error = Invalid input
   (or >.999 for STDDEV=0) and a log WARNING (STAT-POWER-016) */
proc power; onesamplemeans mean=0 stddev=1 ntotal=. power=.9; run;
proc power; onesamplemeans mean=1 stddev=1 ntotal=. power=1; run;
proc power; onesamplemeans mean=1 stddev=1 ntotal=1 power=.; run;
proc power; twosamplemeans meandiff=1 stddev=1 ntotal=2 power=.; run;
proc power; twosamplemeans meandiff=1 groupweights=(0 1) stddev=1.2 ntotal=30 power=.; run;
proc power; onesamplemeans mean=1 stddev=0 ntotal=10 power=.; run;
/* 12: undocumented graph-catalog option accepted by SAS */
proc power gout=work.g; onesamplemeans mean=8 stddev=40 ntotal=150 power=.; run;
