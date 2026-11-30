/* STAT-POWER-014: PAIREDMEANS TEST=RATIO / TEST=DIFF option conflicts are
   SAS user errors (SAS 9.4 runs of 2026-11-29, rc 1, no listing); every
   message below is the SAS log text of the same step.
   expect-rc: 1 */
options nosyntaxcheck;
proc power; pairedmeans test=ratio meanratio=1.2 cv=0.4 npairs=30 power=.; run;
proc power; pairedmeans test=ratio meanratio=1.2 stddev=0.4 corr=0.5 npairs=30 power=.; run;
proc power; pairedmeans meanratio=1.2 cv=0.4 corr=0.5 npairs=30 power=.; run;
proc power; pairedmeans test=diff dist=lognormal meandiff=1 stddev=1 corr=0.5 npairs=30 power=.; run;
proc power; pairedmeans test=ratio meandiff=1.2 cv=0.4 corr=0.5 npairs=30 power=.; run;
proc power; pairedmeans test=ratio meanratio=1.2 cv=0.4 corr=0.5 npairs=30 nulldiff=1 power=.; run;
proc power; pairedmeans test=ratio meanratio=1.2 corr=0.5 npairs=30 power=.; run;
