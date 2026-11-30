/* STAT-POWER-009: valid grouped-number-list forms that opensas does not
   implement. SAS 9.4 behaviour from the runs of 2026-11-29 is noted per step;
   each step must fail visibly with no listing.
   expect-rc: 2 (each step is a recognized, unimplemented feature) */
options nosyntaxcheck;
/* SAS solves for N1: rows (N2 30, 0.807, 20) and (N2 40, 0.807, 17) */
proc power; twosamplemeans meandiff=1 stddev=1.2 groupns=. | 30 40 power=0.8; run;
/* SAS solves for N1: 0.807, 20 */
proc power; twosamplemeans meandiff=1 stddev=1.2 groupns=(. 30) power=0.8; run;
/* SAS solves for Mean2: 14.3 */
proc power; twosamplemeans groupmeans=13 | . stddev=1.2 ntotal=30 power=0.8; run;
/* SAS prints Weight2 . with Error = No solution exists */
proc power; twosamplemeans meandiff=1 groupweights=1 | . stddev=1.2 ntotal=30 power=0.8; run;
/* SAS prints Nominal N1 / Actual N1 columns (10.5 -> 10, 0.547; 11, 0.574) */
proc power; twosamplemeans meandiff=1 stddev=1.2 groupns=10.5 11 | 20 power=.; run;
/* SAS prints an Invalid input row ((1 1) with a WARNING on the minimum size;
   (0 20) with a WARNING on a zero group weight): STAT-POWER-016 */
proc power; twosamplemeans meandiff=1 stddev=1.2 groupns=(1 1) power=.; run;
proc power; twosamplemeans meandiff=1 stddev=1.2 groupns=(0 20) power=.; run;
/* SAS: Missing value must be in the same group for each scenario in the GROUPMEANS option.
   (a user error in SAS; opensas reports the missing member as unimplemented) */
proc power; twosamplemeans groupmeans=(13 .) (14 15) stddev=1.2 ntotal=30 power=.; run;
