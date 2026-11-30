/* expect-rc: 1
   STAT-SEQDESIGN-001: NSTAGES= is required in the DESIGN statement and at
   most 25 stages are allowed (p.8937); METHOD= is required when NSTAGES= is
   greater than one (p.8932). NSTAGES=26 is a user error and prints nothing. */
options nocenter;
title;
proc seqdesign altref=1;
d1: design nstages=26 method=poc;
run;
