/* expect-rc: 1
   STAT-HPPRINCOMP-001: step errors and constant variables inside BY groups
   and with omitted observations. A constant variable in a BY group: the
   omission WARNING, the constant and positive-definiteness WARNINGs, then
   one BY NOTE. Too few observations in BY group g=2: WARNING, "ERROR: There
   must be at least 2 observations in the data set.", BY NOTE, no page, and
   g=3 still prints. Without BY (FREQ 1, or after an omitted observation):
   WARNING, the ERROR, the step stops after the Performance and Data Access
   tables. VARDEF=WDF with a sum of weights of 0.7 in BY group g=1: the
   group's information tables, the ERROR, the BY NOTE, then g=3; without BY
   the step stops after the information tables.
   Expected listing: SAS 9.4 / SAS/STAT 15.4 output of this program
   (sasrun, 2026-11-29), except "Number of Threads" (SAS: one per host CPU,
   2 there; opensas: its 1 thread, STAT-HP-002). The blank line SAS writes
   before the title of each new page is not kept. Data invented (D-011). */
options nocenter linesize=160 pagesize=500 nosyntaxcheck;
data t;
input g x y c f w;
datalines;
1 1 2 5 1 0.3
1 2 1 5 1 0.4
1 . 4 5 1 1
1 4 3 5 1 1
2 1 2 7 1 1
2 . 1 7 1 1
3 1 1 5 1 1
3 2 3 5 1 1
3 3 2 5 1 1
;
title 'E1 const in by';
proc hpprincomp data=t; var x y c; by g; where g ne 2; run;
title 'E2 too few in by';
proc hpprincomp data=t; var x y; by g; run;
title 'E3 too few freq 1';
proc hpprincomp data=t; var x y; freq f; where g=2; run;
title 'E4 too few with omitted';
proc hpprincomp data=t; var x y; where g=2; run;
title 'E5 wdf in by';
proc hpprincomp data=t vardef=wdf; var x y; weight w; by g; where g ne 2 and x ne 4; run;
title 'E6 wdf with omitted';
proc hpprincomp data=t vardef=wdf; var x y; weight w; where g=1 and x ne 4; run;
title 'E7 after';
proc hpprincomp data=t n=1; var x y; where g=3; run;
