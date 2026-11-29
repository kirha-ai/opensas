/* STAT-POWER-001: grouped means and weights, repeated options and option order.
   Shapes beyond the Getting Started program; every listing below is the SAS 9.4
   listing of the same statements (batched runs of 2026-11-29, titles removed).
   Matched (a b) groups tabulate both members; a | b crossing keeps a single
   member fixed; a repeated option extends its scenario list; option order in the
   statement does not change the internal column and row order. */
proc power; twosamplemeans groupmeans=(13 14) stddev=1.2 groupweights=(1 2) ntotal=30 power=.; run;
proc power; twosamplemeans groupmeans=13 | 14 14.5 15 stddev=1.2 ntotal=30 power=.; run;
proc power; twosamplemeans groupmeans=12 13 | 14 15 stddev=1.2 ntotal=30 power=.; run;
proc power; onesamplemeans stddev=30 50 mean=5 10 power=. ntotal=150; run;
proc power; twosamplemeans groupweights=(1 2) (1 3) meandiff=1 2 stddev=1.2 power=0.8 0.9 ntotal=.; run;
proc power; twosamplemeans groupmeans=(13 14) (12.5 14) stddev=1.2 groupweights=1 | 1 3 ntotal=24 48 power=.; run;
proc power; onesamplemeans mean=8 stddev=30 stddev=50 ntotal=150 power=.; run;
proc power; onesamplemeans mean=8 stddev=30 ntotal=100 ntotal=150 power=.; run;
proc power; twosamplemeans groupmeans=(13 14) groupmeans=(13 15) stddev=1.2 ntotal=30 power=.; run;
proc power; twosamplemeans meandiff=1 groupweights=(1 2) groupweights=(1 1) stddev=1.2 ntotal=30 power=.; run;
proc power; onesamplemeans mean=8 stddev=30 ntotal=100 power=. alpha=.05 alpha=.1 sides=2 sides=2; run;
proc power; twosamplemeans groupmeans=(13 14) groupweights=(1 1) (1 2) stddev=1.2 ntotal=30 power=.; run;
proc power; onesamplemeans mean=8 mean=9 stddev=40 ntotal=150 power=.; run;
proc power; onesamplemeans mean=8 stddev=40 ntotal=150 power=.; twosamplemeans meandiff=1 stddev=1.2 ntotal=30 power=.; run;
proc power; onesamplemeans nfrac nfractional mean=8 stddev=40 ntotal=. power=.8; run;
proc power; twosamplemeans groupmeans=(13 14.5) nulldiff=0.5 stddev=1.2 ntotal=30 power=.; run;
proc power; onesamplemeans mean=8 nullmean=0 2 stddev=40 ntotal=150 power=.; run;
proc power; twosamplemeans groupmeans=(13 15) (12 15) nulldiff=0 0.5 stddev=1.2 1.7 groupweights=(1 1) (2 3) alpha=0.05 0.01 power=0.8 0.9 ntotal=.; run;
proc power; twosamplemeans groupmeans=(13, 14) stddev=1.2 ntotal=30 power=.; run;
proc power; twosamplemeans test=diff dist=normal sides=2 nulldiff=0 alpha=0.05 groupmeans=(13 14) stddev=1.2 groupweights=(1 1) ntotal=30 power=.; run;
