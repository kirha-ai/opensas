/* expect-rc: 2
   STAT-SEQDESIGN-001: PLOTS=BOUNDARY(HSCALE=SAMPLESIZE) requires the
   SAMPLESIZE statement (p.8930). SAS 9.4 with ODS GRAPHICS OFF only warns
   that graphics are disabled; its behavior under ODS GRAPHICS ON is not
   verified, so the step is a loud gap and prints nothing. */
options nocenter;
title;
proc seqdesign altref=-10 plots=boundary(hscale=samplesize);
d1: design nstages=4 method=obf;
run;
