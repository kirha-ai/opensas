/* expect-rc: 1
 * STAT-HPLOGISTIC-001: an empty input, an input whose every FREQ value is
 * below 1, and a middle BY group with no usable observation. SAS 9.4
 * (batched run 2026-11-29) lists the two HP tables then
 * "ERROR: Invalid or missing data."; the empty BY group gets no page and the
 * other groups are analyzed. Invented data; expected = that SAS listing with
 * "Number of Threads" 1 for the machine-specific 2 (STAT-HP-002).
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
title; footnote;
data base;
input y x f;
datalines;
0 1 1
1 2 1
0 3 2
1 4 1
0 5 1
1 6 1
1 7 3
0 8 1
;
title "Empty data set";
data e; set base; stop; run;
proc hplogistic data=e; model y = x; run;
title "Empty with FREQ";
data e2; set base; f=0; run;
proc hplogistic data=e2; model y = x; freq f; run;
title "BY group with no usable obs";
data b; set base; k=1; output; k=2; output; k=3; output; run;
data b; set b; if k=2 then y=.; run;
proc sort data=b; by k; run;
proc hplogistic data=b; by k; model y = x; run;
