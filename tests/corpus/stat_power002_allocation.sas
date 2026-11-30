/* STAT-POWER-002: forward and inverse calculations under unequal allocation and
   NFRACTIONAL, beyond the Getting Started program. Every listing below is the
   SAS 9.4 listing of the same statements (batched runs of 2026-11-29, titles
   removed). Executable totals are multiples of the integer weight sum
   ((2 4) solves to 72, a multiple of 6; see stat_power010_adjustment.sas); NFRACTIONAL reports the unrounded solution, its
   ceiling and the power at the ceiling, and admits fractional weights/totals.
   Small cases (N=8 with weights 1:3, one-sample N=3) are also checked against
   an independent normal/chi integration in src/stat/power_means.zig. Powers
   above 0.999 or below 0.001 print as >.999 and <.001. When the smallest design
   already meets the target, SAS reports its search bound (0.9 error degrees
   of freedom: 1.900000 / 2.900000) rounded up to an executable total. SAS also
   writes a log WARNING for the zero-effect forward scenarios (alpha lists). */
proc power; twosamplemeans nfractional meandiff=1 stddev=1.2 groupweights=(1 2) ntotal=31.5 power=.; run;
proc power; onesamplemeans nfractional mean=8 stddev=40 ntotal=. power=0.8; run;
proc power; twosamplemeans nfractional meandiff=1 stddev=1.2 power=0.9 ntotal=.; run;
proc power; onesamplemeans mean=8 stddev=40 ntotal=. power=0.8; run;
proc power; twosamplemeans meandiff=1 stddev=1.2 groupweights=(2 4) power=0.9 ntotal=.; run;
proc power; twosamplemeans meandiff=1 stddev=1.2 groupweights=(1 2) power=0.9 ntotal=.; run;
proc power; twosamplemeans nfractional meandiff=1 groupweights=(0.5 1.5) stddev=1.2 ntotal=. power=.9; run;
proc power; twosamplemeans nfractional meandiff=1 groupweights=(1 2) stddev=1.2 ntotal=30.5 31 power=.; run;
proc power; onesamplemeans nfractional mean=8 stddev=40 ntotal=. power=0.8 0.9; run;
proc power; twosamplemeans meandiff=2 stddev=1 groupweights=(1 3) ntotal=8 power=.; run;
proc power; onesamplemeans mean=1 stddev=1 ntotal=3 power=.; run;
proc power; onesamplemeans mean=1 stddev=1 ntotal=20 to 40 power=.; run;
proc power; onesamplemeans mean=0 0.01 stddev=1 ntotal=10 alpha=0.0005 0.0012 power=.; run;
proc power; twosamplemeans meandiff=10 stddev=1 ntotal=. power=.9; run;
proc power; twosamplemeans nfractional meandiff=10 stddev=1 ntotal=. power=.9; run;
proc power; onesamplemeans mean=10 stddev=1 ntotal=. power=.9; run;
proc power; onesamplemeans nfractional mean=10 stddev=1 ntotal=. power=.9; run;
proc power; onesamplemeans mean=100 stddev=1 ntotal=. power=.9; run;
proc power; twosamplemeans meandiff=100 stddev=1 groupweights=(1 2) ntotal=. power=.9; run;
proc power; twosamplemeans meandiff=3 4 6 stddev=1 groupweights=(1 4) ntotal=. power=.9; run;
proc power; onesamplemeans mean=0 stddev=1 ntotal=10 alpha=0.0008 0.00099 0.001 power=.; run;
proc power; twosamplemeans meandiff=100 stddev=1 ntotal=. power=.9; run;
proc power; twosamplemeans nfractional meandiff=100 stddev=1 ntotal=. power=.9; run;
proc power; onesamplemeans nfractional mean=100 stddev=1 ntotal=. power=.9; run;
proc power; twosamplemeans nfractional groupmeans=(10 12) stddev=3 groupweights=(1.5 2.5) ntotal=20 40.5 power=.; run;
proc power; onesamplemeans nfractional mean=1 stddev=1 ntotal=10.5 power=.; run;
proc power; twosamplemeans meandiff=1 stddev=1.2 groupweights=1 2 | 1 3 ntotal=. power=.9; run;
proc power; twosamplemeans nfractional meandiff=1 stddev=1.2 groupweights=(1 2) ntotal=. power=.9; run;
