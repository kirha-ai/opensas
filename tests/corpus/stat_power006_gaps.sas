/* STAT-POWER-006: PAIREDMEANS / TWOSAMPLEFREQ parts that stay loud gaps
   (rc 2, no listing). SAS 9.4 (2026-11-29 run) tabulates the PAIREDMEANS
   scenario list below as a four-row Index/Mean Diff/Corr table; TWOSAMPLEFREQ
   TEST=FM and PAIREDMEANS TEST=EQUIV_RATIO are not implemented (TEST=RATIO
   is implemented under STAT-POWER-014: SAS 9.4 prints 0.857 for the former
   step meanratio=1.2 cv=0.3 corr=0.4 npairs=30, asserted in
   stat_power014_paired_ratio).
   expect-rc: 2 */
options nosyntaxcheck;
proc power; pairedmeans meandiff=3 4 stddev=5 corr=0.2 0.6 npairs=30 power=.; run;
proc power; pairedmeans test=equiv_ratio lower=0.8 upper=1.25 meanratio=1 cv=0.3 corr=0.4 npairs=30 power=.; run;
proc power; twosamplefreq test=fm groupproportions=(0.3 0.5) ntotal=100 power=.; run;
