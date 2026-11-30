/* expect-rc: 1
   STAT-SEQDESIGN-001: the DESIGN statement is required (p.8927, "The PROC
   SEQDESIGN statement and the DESIGN statement are required"). A step with
   only PROC SEQDESIGN options and a SAMPLESIZE statement is a user error and
   prints nothing. */
options nocenter;
title;
proc seqdesign altref=-10 errspend;
samplesize model=twosamplemean(stddev=20);
run;
