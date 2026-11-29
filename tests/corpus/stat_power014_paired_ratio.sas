/* STAT-POWER-014: PAIREDMEANS TEST=RATIO (DIST=LOGNORMAL), the paired t on
   log-transformed pairs (S154 physical p.7885): df = NPAIRS-1,
   sigma*^2 = log(CV1^2+1) + log(CV2^2+1) - 2 log(corr CV1 CV2 + 1) and
   effect log(GM2/GM1) - log(NULLRATIO). MEANRATIO= or PAIREDMEANS=
   (geometric means), CV= or PAIREDCVS=, CORR=, NULLRATIO=, NPAIRS=, POWER=,
   SIDES=1/2/U/L, ALPHA=, NFRACTIONAL; a fractional NPAIRS is rounded down.
   Reversing the pair order reverses the direction: (13 10) SIDES=L equals
   (10 13) SIDES=U (0.896); (10 13) SIDES=L is <.001 with the
   opposite-direction WARNING (rc 1). Every listing below is the SAS 9.4
   listing of the same statements (batched runs of 2026-11-29, titles
   removed). Hand check of the first step: sigma*^2 = 2 log 1.16 - 2 log 1.08
   = 0.142918, delta = sqrt(30) log 1.2 / sigma* = 2.6415.
   expect-rc: 1 */
options nosyntaxcheck;
proc power; pairedmeans test=ratio meanratio=1.2 cv=0.4 corr=0.5 npairs=30 power=.; run;
proc power; pairedmeans test=ratio meanratio=1.2 cv=0.4 corr=0.5 npairs=. power=0.9; run;
proc power; pairedmeans test=ratio pairedmeans=(10 13) pairedcvs=(0.3 0.5) corr=0.4 npairs=25 power=.; run;
proc power; pairedmeans test=ratio meanratio=1.2 cv=0.4 corr=0.5 nullratio=1.05 sides=u alpha=0.1 npairs=30 power=.; run;
proc power; pairedmeans test=ratio meanratio=0.8 cv=0.4 corr=0.5 npairs=30 sides=l power=.; run;
proc power; pairedmeans test=ratio dist=lognormal meanratio=1.2 cv=0.4 corr=0.5 npairs=. power=0.8 nfractional; run;
proc power; pairedmeans test=ratio meanratio=1.2 cv=0.4 corr=0.5 npairs=30.5 power=.; run;
proc power; pairedmeans test=ratio meanratio=1.2 cv=0.3 corr=0.4 npairs=30 power=.; run;
proc power; pairedmeans test=ratio pairedmeans=(13 10) pairedcvs=(0.5 0.3) corr=0.4 npairs=25 sides=l power=.; run;
proc power; pairedmeans test=ratio pairedmeans=(10 13) pairedcvs=(0.3 0.5) corr=0.4 npairs=25 sides=u power=.; run;
proc power; pairedmeans test=ratio pairedmeans=(10 13) pairedcvs=(0.3 0.5) corr=0.4 npairs=25 sides=l power=.; run;
proc power; pairedmeans test=ratio meanratio=1.2 cv=0.4 corr=0.5 npairs=. power=0.9 sides=1; run;
proc power; pairedmeans test=ratio meanratio=1.2 cv=0.4 corr=0 npairs=40 power=.; run;
