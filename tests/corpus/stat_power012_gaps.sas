/* STAT-POWER-012: valid SAS 9.4 ONESAMPLEFREQ forms that opensas does not
   implement yet. Every step must fail visibly and print no listing. The first
   step is the third step of the STAT-POWER-012 reference program (PLOT,
   owned by STAT-POWER-017).
   expect-rc: 2 */
options nosyntaxcheck;
proc power plotonly;
onesamplefreq test=exact sides = 1 alpha = 0.05 nullproportion = 0.3 proportion = 0.2 ntotal = 119 power = .;
plot x=n min=110 max=140 step=1 yopts=(ref=.8) xopts=(ref=119 129);
run;
proc power; onesamplefreq ci=wilson halfwidth=0.1 proportion=0.3 ntotal=70 probwidth=.; run;
proc power; onesamplefreq test=equiv_exact proportion=0.35 equivbounds=(0.2 0.4) ntotal=500 power=.; run;
proc power; onesamplefreq test=exact sides=U proportion=0.15 nullproportion=0.1 margin=-0.02 ntotal=130 power=.; run;
proc power; onesamplefreq test=z method=normal nfrac nullproportion=0.3 proportion=0.2 ntotal=. power=.8; run;
proc power; onesamplefreq test=exact nullproportion=0.3 proportion=0.18 0.2 0.22 ntotal=119 power=.; run;
proc power; onesamplefreq test=exact sides=1 nullproportion=0.3 proportion=0.3 ntotal=50 power=.; run;
