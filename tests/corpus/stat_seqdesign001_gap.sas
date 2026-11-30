/* expect-rc: 2
   STAT-SEQDESIGN-001 boundary: PROC SEQDESIGN parses and validates the PROC
   SEQDESIGN options (ALTREF=, PLOTS=BOUNDARY(HSCALE=SAMPLESIZE)), the labeled
   DESIGN statement (NSTAGES=4 METHOD=OBF, documented defaults ALPHA=0.05
   BETA=0.1 ALT=TWOSIDED STOP=REJECT) and SAMPLESIZE MODEL=TWOSAMPLEMEAN, but
   the group sequential boundary computation and every listing table are
   owned by STAT-SEQDESIGN-002 onward. The step must fail visibly (D-009 gap)
   and print nothing, never approximate boundaries. This is the chapter's
   Getting Started design (p.8930). */
options nocenter;
title;
proc seqdesign altref=-10 plots=boundary(hscale=samplesize);
TwoSidedOBrienFleming: design nstages=4 method=obf;
samplesize model=twosamplemean(stddev=20);
run;
