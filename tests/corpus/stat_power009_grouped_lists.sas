/* STAT-POWER-009: grouped-number-lists (S154 physical pp.7850-7852) for the
   implemented two-sample t test: GROUPNS=/GNS= in matched (n1 n2) and crossed
   a | b form (also with a comma inside the group, a repeated option and a DOLIST),
   GROUPMEANS= crossed with a DOLIST. Without NFRACTIONAL each group size is
   rounded down and printed as Nominal/Actual Group 1/2 Sample Size with the log
   NOTE; NFRACTIONAL keeps the fractional size. Every listing below is the SAS 9.4
   listing of the same statements (batched runs of 2026-11-29, titles removed).
   The two-sample powers are also the STAT-POWER-002 noncentral t power with
   N = n1 + n2 and weight n1/N (GROUPNS=(10 20) = weights 1:2 at N=30, 0.547). */
proc power; twosamplemeans meandiff=1 stddev=1.2 groupns=(10 20) power=.; run;
proc power; twosamplemeans meandiff=1 stddev=1.2 groupns=20 25 | 30 40 power=.; run;
proc power; twosamplemeans meandiff=1 stddev=1.2 groupns=(20 50) (25 30) power=.; run;
proc power; twosamplemeans meandiff=1 stddev=1.2 groupns=(10.5 20) power=.; run;
proc power; twosamplemeans groupmeans=10 to 12 by 1 | 13 stddev=2 ntotal=20 power=.; run;
proc power; twosamplemeans nfractional meandiff=1 stddev=1.2 groupns=(10.5 20) power=.; run;
proc power; twosamplemeans meandiff=1 stddev=1.2 gns=(10 20) alpha=0.05 0.1 power=.; run;
proc power; twosamplemeans meandiff=1 stddev=1.2 groupns=(10 20) groupns=(15 15) power=.; run;
proc power; twosamplemeans groupmeans=(13 14) stddev=1.2 groupns=(1.5 3) power=.; run;
proc power; twosamplemeans meandiff=1 stddev=1.2 groupns=(10, 20) power=.; run;
