/* STAT-POWER-010: sample size adjustment (S154 physical p.7853). Without
   NFRACTIONAL an input NTOTAL is rounded down to the closest executable design:
   an integer and, for two samples, a multiple of the UNREDUCED weight sum (group
   sizes are multiples of their own weights: (2 6) rounds 20 to 16 and solves to
   88, (2 2) rounds 30 to 28 and solves to 64). An adjusted scalar total prints
   Nominal/Actual Total Sample Size as fixed elements; when NTOTAL varies, or the
   actual totals differ across scenarios, the table has Nominal N Total and
   Actual N Total columns. Every listing below is the SAS 9.4 listing of the
   same statements (batched runs of 2026-11-29, titles removed); the log NOTE
   "The input sample size is adjusted in ..." appears once per adjusted step. */
proc power; twosamplemeans meandiff=1 stddev=1.2 groupweights=(1 2) ntotal=31 power=.; run;
proc power; twosamplemeans meandiff=1 stddev=1.2 ntotal=31 power=.; run;
proc power; twosamplemeans meandiff=1 stddev=1.2 ntotal=30.5 power=.; run;
proc power; onesamplemeans mean=1 stddev=1 ntotal=10.5 power=.; run;
proc power; twosamplemeans meandiff=1 stddev=1.2 ntotal=30 31 32 power=.; run;
proc power; twosamplemeans meandiff=1 stddev=1.2 ntotal=31 33 power=.; run;
proc power; twosamplemeans meandiff=1 stddev=1.2 groupweights=1 | 1 2 3 ntotal=31 power=.; run;
proc power; twosamplemeans meandiff=1 stddev=1.2 groupweights=(2 6) ntotal=20 power=.; run;
proc power; twosamplemeans meandiff=1 stddev=1.2 groupweights=(2 6) ntotal=30 power=.; run;
proc power; onesamplemeans mean=1 stddev=1 ntotal=10 10.5 11.9 power=.; run;
proc power; twosamplemeans meandiff=1 2 stddev=1.2 ntotal=31 power=.; run;
proc power; twosamplemeans meandiff=1 stddev=1.2 groupweights=(1 1) (1 2) ntotal=31 power=.; run;
proc power; twosamplemeans groupmeans=(13 14) stddev=1.2 alpha=0.1 ntotal=5 power=.; run;
proc power; onesamplemeans mean=1 stddev=1 ntotal=2.5 power=.; run;
proc power; twosamplemeans meandiff=0.1 stddev=1.2 ntotal=1001 power=.; run;
proc power; twosamplemeans meandiff=1 stddev=1.2 ntotal=4.5 7 power=.; run;
proc power; twosamplemeans meandiff=1 nulldiff=0.2 stddev=1.2 groupweights=(1 3) ntotal=30 33 power=.; run;
proc power; twosamplemeans meandiff=1 stddev=1.2 groupweights=(2 6) power=0.9 ntotal=.; run;
proc power; twosamplemeans meandiff=1 stddev=1.2 groupweights=(3 6) power=0.9 ntotal=.; run;
proc power; twosamplemeans meandiff=1 stddev=1.2 ntotal=30.5 31 power=.; run;
proc power; twosamplemeans meandiff=1 stddev=1.2 groupweights=1 | 1 2 3 ntotal=30 power=.; run;
proc power; twosamplemeans meandiff=1 stddev=1.2 groupweights=(2 4) ntotal=21 power=.; run;
proc power; twosamplemeans meandiff=1 stddev=1.2 alpha=0.05 0.1 ntotal=31 power=.; run;
proc power; twosamplemeans meandiff=1 stddev=1.2 groupweights=1 | 1 2 ntotal=30 31 power=.; run;
proc power; twosamplemeans meandiff=1 2 stddev=1.2 ntotal=31 32 power=.; run;
proc power; twosamplemeans nfractional meandiff=1 stddev=1.2 groupweights=(2 6) power=0.9 ntotal=.; run;
proc power; twosamplemeans meandiff=1 stddev=1.2 groupweights=(2 6) ntotal=24 power=.; run;
proc power; twosamplemeans meandiff=1 stddev=1.2 groupweights=(1 1) (2 6) ntotal=32 power=.; run;
proc power; onesamplemeans mean=1 stddev=1 ntotal=10.5 11.5 power=.; run;
proc power; twosamplemeans meandiff=1 stddev=1.2 groupweights=1 | 1 3 ntotal=30 32 power=.; run;
proc power; twosamplemeans meandiff=1 stddev=1.2 groupweights=(2 2) power=0.9 ntotal=.; run;
proc power; twosamplemeans meandiff=1 stddev=1.2 groupweights=(2 2) ntotal=30 power=.; run;
proc power; twosamplemeans meandiff=2 stddev=3 power=. ntotal=100 groupweights=(1 2); run;
proc power; twosamplemeans meandiff=100 stddev=1 groupweights=(2 6) power=0.9 ntotal=.; run;
proc power; twosamplemeans meandiff=1 stddev=1.2 groupweights=(2 6) ntotal=9 16 17 power=.; run;
