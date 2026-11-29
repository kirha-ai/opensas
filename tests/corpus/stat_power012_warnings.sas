/* STAT-POWER-012: ONESAMPLEFREQ forward scenarios that SAS 9.4 (2026-11-29
   batched run) answers with the power and a log WARNING: an upper one-sided
   exact test whose proportion lies below the null (power <.001), and SIDES=1
   with a zero effect under METHOD=NORMAL (power = alpha).
   expect-rc: 1 */
options nodate nonumber nocenter linesize=160 pagesize=max;
proc power; onesamplefreq test=exact sides=u nullproportion=0.3 proportion=0.2 ntotal=50 power=.; run;
proc power; onesamplefreq test=z method=normal sides=1 nullproportion=0.3 proportion=0.3 ntotal=50 power=.; run;
