/* STAT-POWER-006: PAIREDMEANS / TWOSAMPLEFREQ parts that stay loud gaps
   (rc 2, no listing). SAS 9.4 (2026-11-29 run) tabulates the PAIREDMEANS
   scenario list below as a four-row Index/Mean Diff/Corr table; TWOSAMPLEFREQ
   and PAIREDMEANS TEST=RATIO are not implemented at all.
   expect-rc: 2 */
options nosyntaxcheck;
proc power; pairedmeans meandiff=3 4 stddev=5 corr=0.2 0.6 npairs=30 power=.; run;
proc power; pairedmeans test=ratio meanratio=1.2 cv=0.3 corr=0.4 npairs=30 power=.; run;
proc power; twosamplefreq test=pchi groupproportions=(0.3 0.5) ntotal=100 power=.; run;
