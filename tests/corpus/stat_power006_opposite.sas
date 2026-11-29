/* STAT-POWER-006: one-sided tests whose effect is against the alternative
   (PAIREDMEANS, TWOSAMPLEMEANS and TWOSAMPLEFREQ). SAS 9.4 (2026-11-29 run) prints the power
   and the log WARNING "The effect is in the opposite direction from the
   alternative hypothesis in one of the scenarios in the output table." once
   per step; reversing the pair order (13 10) vs (10 13) reverses the direction.
   expect-rc: 1 */
proc power; pairedmeans meandiff=3 stddev=5 corr=0.4 npairs=30 power=. sides=l; run;
proc power; pairedmeans pairedmeans=(13 10) pairedstddevs=(6 4) corr=0.5 npairs=25 power=. sides=u; run;
proc power; twosamplemeans meandiff=2 stddev=3 ntotal=100 power=. sides=l; run;
proc power; twosamplemeans meandiff=-2 stddev=3 ntotal=100 power=. sides=u; run;
proc power; twosamplefreq test=pchi groupproportions=(0.3 0.5) ntotal=100 power=. sides=l; run;
proc power; twosamplefreq test=pchi groupproportions=(0.5 0.3) ntotal=100 power=. sides=u; run;
proc power; twosamplefreq test=lrchi refproportion=0.3 oddsratio=2 groupns=(40 60) power=. sides=l; run;
