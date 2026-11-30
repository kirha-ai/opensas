/* STAT-POWER-013: PAIREDFREQ forward scenarios that SAS 9.4 (2026-11-29
   batched run) answers with the power and a log WARNING: a one-sided test
   against the direction of the effect (reversed pair order with SIDES=U, and
   SIDES=L with ALPHA=0.1), and a zero effect (equal discordant proportions).
   expect-rc: 1 */
options nodate nonumber nocenter linesize=160 pagesize=max;
proc power; pairedfreq discproportions = 0.45 | 0.15 sides=U npairs = 40 power = .; run;
proc power; pairedfreq discproportions = 0.15 | 0.45 sides=L alpha=0.1 npairs = 40 power = .; run;
proc power; pairedfreq dist=exact_cond discproportions = 0.2 | 0.2 sides=U npairs = 30 power = .; run;
