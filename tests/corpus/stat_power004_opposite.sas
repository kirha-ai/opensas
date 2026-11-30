/* STAT-POWER-004: a one-sided ONECORR Fisher z test whose correlation is
   against the alternative. SAS 9.4 (2026-11-29 run) prints the power (<.001),
   the Actual Alpha and the log WARNING "The effect is in the opposite
   direction from the alternative hypothesis in one of the scenarios in the
   output table."
   expect-rc: 1 */
options nodate nonumber nocenter linesize=160 pagesize=max;
proc power; onecorr sides=U corr=0.2 nullcorr=0.4 ntotal=50 power=.; run;
