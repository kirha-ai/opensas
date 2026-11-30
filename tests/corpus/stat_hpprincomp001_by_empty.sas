/* expect-rc: 1
   STAT-HPPRINCOMP-001: a BY group without usable observations (g=2, all
   missing) between two usable groups. SAS 9.4 writes the omission WARNING,
   "ERROR: All observations in the data set have missing values, or the sum
   of weights or frequencies is nonpositive.", the BY NOTE for g=2, prints
   no page for that group, and continues with g=3 and the next step.
   Expected listing: SAS 9.4 / SAS/STAT 15.4 output of this program
   (sasrun, 2026-11-29), except "Number of Threads" (SAS: one per host CPU,
   2 there; opensas: its 1 thread, STAT-HP-002). The blank line SAS writes
   before the title of each new page is not kept. Data invented (D-011). */
options nocenter linesize=160 pagesize=500;
data t;
input g x y;
datalines;
1 1 2
1 2 1
1 3 4
1 4 3
2 . 5
2 . 7
3 1 1
3 2 3
3 3 2
3 5 6
;
title 'C1 by empty middle';
proc hpprincomp data=t; var x y; by g; run;
title 'C2 after';
proc hpprincomp data=t n=1; var x y; where g=3; run;
