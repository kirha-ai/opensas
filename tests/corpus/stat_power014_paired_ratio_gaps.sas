/* STAT-POWER-014: PAIREDMEANS lognormal parts that stay loud gaps (rc 2,
   no listing). SAS 9.4 (2026-11-29 run) prints the CORR=-0.9 step below as a
   Power "." / Error "Invalid input" row with the WARNING "The magnitude of the
   effect is ill-defined in one of the scenarios in the output table." (the
   correlation is below the lognormal lower bound, S154 physical p.7885);
   TEST=EQUIV_RATIO (Owen's Q) and scenario lists are not implemented.
   expect-rc: 2 */
options nosyntaxcheck;
proc power; pairedmeans test=ratio meanratio=1.2 cv=0.4 corr=-0.9 npairs=30 power=.; run;
proc power; pairedmeans test=equiv_ratio lower=0.8 upper=1.25 meanratio=1 cv=0.3 corr=0.4 npairs=30 power=.; run;
proc power; pairedmeans test=ratio meanratio=1.2 1.3 cv=0.4 corr=0.5 npairs=30 power=.; run;
