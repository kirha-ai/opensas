/* STAT-POWER-006: PAIREDMEANS TEST=DIFF without CORR= is a SAS user error:
   "ERROR: The CORR option is required for TEST=DIFF." (SAS 9.4 run of
   2026-11-29), no listing.
   expect-rc: 1 */
options nosyntaxcheck;
proc power; pairedmeans meandiff=3 stddev=5 npairs=30 power=.; run;
