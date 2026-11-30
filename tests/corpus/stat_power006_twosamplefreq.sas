/* STAT-POWER-006: TWOSAMPLEFREQ TEST=PCHI (default without a nonzero null),
   asymptotic normal / normal approximation (S154 physical pp.7813-7820,
   7891-7892): GROUPPROPORTIONS=, REFPROPORTION= with PROPORTIONDIFF=/
   ODDSRATIO=/RELATIVERISK=, NTOTAL= (rounded down, NOTE), NPERGROUP=,
   GROUPNS=, GROUPWEIGHTS=, SIDES=, ALPHA=, NULLPROPORTIONDIFF= with explicit
   TEST=PCHI, NFRACTIONAL; forward power and inverse sample size. Every listing
   below is the SAS 9.4 listing of the same statements (batched run of
   2026-11-29, titles removed). */
proc power; twosamplefreq test=pchi groupproportions=(0.3 0.5) ntotal=100 power=.; run;
proc power; twosamplefreq groupproportions=(0.3 0.5) ntotal=. power=0.8; run;
proc power; twosamplefreq test=pchi refproportion=0.3 proportiondiff=0.2 ntotal=100 power=. sides=u; run;
proc power; twosamplefreq test=pchi groupproportions=(0.3 0.5) groupweights=(1 2) ntotal=. power=0.9; run;
proc power; twosamplefreq test=pchi groupproportions=(0.3 0.5) ntotal=. power=0.8 sides=1 nfractional; run;
proc power; twosamplefreq test=pchi refproportion=0.3 oddsratio=2 ntotal=100 power=.; run;
proc power; twosamplefreq test=pchi refproportion=0.3 relativerisk=1.5 ntotal=100 power=. alpha=0.1; run;
proc power; twosamplefreq test=pchi groupproportions=(0.3 0.5) npergroup=50 power=.; run;
proc power; twosamplefreq test=pchi groupproportions=(0.3 0.5) groupns=(40 60) power=.; run;
proc power; twosamplefreq test=pchi groupproportions=(0.3 0.5) ntotal=101 power=.; run;
proc power; twosamplefreq test=pchi groupproportions=(0.3 0.5) ntotal=. power=0.8 nfractional; run;
proc power; twosamplefreq test=pchi groupproportions=(0.3 0.5) nullproportiondiff=0.05 ntotal=100 power=.; run;
proc power; twosamplefreq test=pchi groupproportions=(0.3 0.5) ntotal=100 power=. alpha=0.01 sides=2; run;
proc power; twosamplefreq test=pchi groupproportions=(0.3 0.5) npergroup=. power=0.8; run;
