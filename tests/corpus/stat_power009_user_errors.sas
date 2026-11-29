/* STAT-POWER-009: invalid grouped lists. Each step is an error in SAS 9.4 as
   well (message noted per step, runs of 2026-11-29) and prints no listing.
   expect-rc: 1 (user errors only) */
options nosyntaxcheck;
/* SAS: The NTOTAL and GROUPNS options cannot be used simultaneously. */
proc power; twosamplemeans meandiff=1 stddev=1.2 groupns=(10 20) ntotal=30 power=.; run;
proc power; twosamplemeans meandiff=1 stddev=1.2 ntotal=30 groupns=(10 20) power=.; run;
/* SAS: The GROUPNS and GROUPWEIGHTS options cannot be used simultaneously. */
proc power; twosamplemeans meandiff=1 stddev=1.2 groupns=(10 20) groupweights=(1 2) power=.; run;
/* SAS: The GROUPNS option must contain exactly 2 groups. */
proc power; twosamplemeans meandiff=1 stddev=1.2 groupns=(10 20 30) power=.; run;
/* SAS: The GROUPMEANS option must contain exactly 2 groups. */
proc power; twosamplemeans groupmeans=(1 2 3) stddev=1.2 ntotal=30 power=.; run;
/* SAS: syntax error (a name-list is not a grouped-number-list) */
proc power; twosamplemeans groupmeans=("a" "b") stddev=1.2 ntotal=30 power=.; run;
/* SAS: syntax error (GROUPNS is not a ONESAMPLEMEANS option) */
proc power; onesamplemeans mean=1 stddev=1.2 groupns=(10 20) power=.; run;
