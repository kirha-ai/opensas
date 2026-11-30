/* expect-rc: 1
   STAT-HPPRINCOMP-001: too few observations and a nonpositive VARDEF=WDF
   divisor. One usable observation: Performance and Data Access tables,
   then "ERROR: There must be at least 2 observations in the data set." and
   the step stops. The same observation with FREQ 3 is analyzed (both
   variables constant, all eigenvalues 0, proportions 0.0000). VARDEF=WDF
   with a sum of weights of 0.7: the information tables, then "ERROR: Sum of
   weights in the input data set must be greater than 1 when VARDEF=WDF is
   specified." Two observations: r = -1, eigenvalues 2 and 0 with the
   positive-definiteness WARNING. Later steps still run.
   Expected listing: SAS 9.4 / SAS/STAT 15.4 output of this program
   (sasrun, 2026-11-29), except "Number of Threads" (SAS: one per host CPU,
   2 there; opensas: its 1 thread, STAT-HP-002). The blank line SAS writes
   before the title of each new page is not kept. Data invented (D-011).
   OPTIONS NOSYNTAXCHECK (D-024) keeps the later steps reachable after the
   step errors, as they ran in the SAS session; it changes no listing. */
options nosyntaxcheck;
options nocenter linesize=160 pagesize=500;
data t;
input x y f w;
datalines;
1 2 3 0.3
2 1 1 0.4
;
title 'D1 one obs';
proc hpprincomp data=t; var x y; where x=1; run;
title 'D2 one obs freq 3';
proc hpprincomp data=t; var x y; freq f; where x=1; run;
title 'D3 wdf';
proc hpprincomp data=t vardef=wdf; var x y; weight w; run;
title 'D4 after';
proc hpprincomp data=t; var x y; run;
