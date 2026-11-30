/* STAT-POWER-001 / STAT-POWER-002: invalid PROC POWER requests. Each step is an
   error in SAS 9.4 as well (message noted per step, runs of 2026-11-29) and
   prints no listing.
   expect-rc: 1 (user errors only) */
options nosyntaxcheck;
/* SAS: Group weights must be integers, unless the NFRACTIONAL option is used. */
proc power; twosamplemeans meandiff=1 stddev=1.2 groupweights=(0.5 1.5) power=0.9 ntotal=.; run;
/* SAS: The GROUPMEANS and MEANDIFF options cannot be used simultaneously. */
proc power; twosamplemeans groupmeans=(13 14) meandiff=1 stddev=1.2 ntotal=30 power=.; run;
/* SAS: syntax error, expecting one of ; ANNO ANNOTATE COMPRESS GOUT IMAGEMAP PLOTONLY */
proc power data=sashelp.class; onesamplemeans mean=8 stddev=40 ntotal=150 power=.; run;
/* SAS: No option designated as the result. */
proc power; onesamplemeans mean=8 stddev=40 ntotal=150 power=.8; run;
/* SAS: More than one option designated as the result. */
proc power; onesamplemeans mean=8 stddev=40 ntotal=. power=.; run;
/* SAS: The POWER option is required for TEST=T. */
proc power; onesamplemeans mean=8 stddev=40 ntotal=150; run;
/* SAS: Missing value cannot be supplied for the POWER option when the option is used more than once. */
proc power; onesamplemeans mean=8 stddev=30 ntotal=100 power=. power=.; run;
proc power; onesamplemeans mean=8 stddev=30 ntotal=100 power=. power=.9; run;
/* SAS: The GROUPWEIGHTS / GROUPMEANS option must contain exactly 2 groups. */
proc power; twosamplemeans meandiff=1 groupweights=1 2 stddev=1.2 ntotal=30 power=.; run;
proc power; twosamplemeans groupmeans=13 14 stddev=1.2 ntotal=30 power=.; run;
proc power; twosamplemeans groupmeans=(13 14 15) stddev=1.2 ntotal=30 power=.; run;
/* SAS: The parameter value -1 is less than the minimum allowed value of 0. */
proc power; twosamplemeans meandiff=1 groupweights=(-1 2) stddev=1.2 ntotal=30 power=.; run;
/* SAS: syntax errors for an unknown option and an unknown statement */
proc power; onesamplemeans mean=1 stddev=1 ntotal=10 power=. bogus=3; run;
proc power; bogusstatement mean=1; run;
/* SAS: The GROUPMEANS option must contain exactly 2 groups. (a repeated crossing) */
proc power; twosamplemeans groupmeans=13 | 14 groupmeans=13 | 15 stddev=1.2 ntotal=30 power=.; run;
/* SAS: The two varieties of the GROUPMEANS option cannot be used simultaneously. */
proc power; twosamplemeans groupmeans=(13 14) groupmeans=12 | 15 16 stddev=1.2 ntotal=30 power=.; run;
