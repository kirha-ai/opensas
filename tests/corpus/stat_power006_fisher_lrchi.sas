/* STAT-POWER-006: TWOSAMPLEFREQ TEST=FISHER (Walters normal approximation to
   the continuity-adjusted arcsine test) and TEST=LRCHI (asymptotic normal
   likelihood-ratio statistic), S154 physical pp.7892-7893. N=10 below is the
   Walters validity bound 1/(2 w1 w2 |p1-p2|), where power equals alpha. Every
   listing below is the SAS 9.4 listing of the same statements (batched run of
   2026-11-29, titles removed). */
proc power; twosamplefreq test=fisher groupproportions=(0.3 0.5) ntotal=100 power=.; run;
proc power; twosamplefreq test=fisher groupproportions=(0.3 0.5) ntotal=. power=0.8; run;
proc power; twosamplefreq test=fisher refproportion=0.3 proportiondiff=0.2 groupweights=(1 2) ntotal=99 power=. sides=u; run;
proc power; twosamplefreq test=fisher groupproportions=(0.5 0.3) npergroup=. power=0.9 sides=1; run;
proc power; twosamplefreq test=lrchi groupproportions=(0.3 0.5) ntotal=100 power=.; run;
proc power; twosamplefreq test=lrchi groupproportions=(0.3 0.5) ntotal=. power=0.8; run;
proc power; twosamplefreq test=lrchi groupproportions=(0.5 0.3) ntotal=. power=0.9 sides=1 nfractional; run;
proc power; twosamplefreq test=fisher groupproportions=(0.3 0.5) ntotal=. power=0.8 nfractional; run;
proc power; twosamplefreq test=fisher groupproportions=(0.3 0.5) ntotal=10 power=.; run;
