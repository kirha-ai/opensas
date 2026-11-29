/* STAT-POWER-013: PAIREDFREQ user errors. SAS 9.4 (2026-11-29 batched run)
   rejects METHOD=MIETTINEN with NULLDISCPROPRATIO=1.5 with an ERROR and no
   listing; the other steps are invalid per S154 pp.7780-7784 (NPAIRS is not
   a result option for METHOD=EXACT; CONNOR/MIETTINEN need DIST=NORMAL; one
   effect parameterization).
   expect-rc: 1 */
options nosyntaxcheck;
proc power; pairedfreq dist=normal method=miettinen sides=2 nullratio=1.5 discproportions = 0.15 | 0.45 npairs = 60 power = .; run;
proc power; pairedfreq discproportions = 0.15 | 0.45 npairs = . power = .9; run;
proc power; pairedfreq method=connor discproportions = 0.15 | 0.45 npairs = 40 power = .; run;
proc power; pairedfreq discproportions = 0.15 | 0.45 discpropdiff = 0.3 totalpropdisc = 0.6 npairs = 40 power = .; run;
