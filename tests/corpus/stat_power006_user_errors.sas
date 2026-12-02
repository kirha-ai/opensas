/* STAT-POWER-006: PAIREDMEANS TEST=DIFF without CORR= is a SAS user error:
   "ERROR: The CORR option is required for TEST=DIFF." (SAS 9.4 run),
   no listing.
   expect-rc: 1 */
options nosyntaxcheck;
proc power; pairedmeans meandiff=3 stddev=5 npairs=30 power=.; run;
