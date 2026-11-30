/* STAT-POWER-011: a one-sided CUSTOM DIST=NORMAL or COXREG scenario against
   its effect prints the power and the SAS 9.4 WARNING (batched runs of
   2026-11-29, listing and log).
   expect-rc: 1 */
options nodate nonumber nocenter linesize=160 pagesize=max;
proc power; custom dist=normal primnc=-0.2 sides=u ntotal=100 power=.; run;
proc power; coxreg hazardratio=1.4 sides=u stddev=1.2 ntotal=80 eventprob=0.8 power=.; run;
