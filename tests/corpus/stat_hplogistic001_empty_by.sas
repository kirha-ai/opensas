/* expect-rc: 1
 * STAT-HPLOGISTIC-001: a first BY group with no usable observation (no page
 * for it; the next group's page repeats the title), an empty input with a
 * BY statement (the two HP tables, no error), NOPRINT on an empty input and
 * on one without usable observations (no listing, "ERROR: Invalid or missing
 * data."), then a normal step. Invented data; expected = SAS 9.4 listing of
 * this program (batched run 2026-11-29) with "Number of Threads" 1 for the
 * machine-specific 2 (STAT-HP-002).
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
data b; set base; k=1; output; k=2; output; run;
data b; set b; if k=1 then y=.; run;
proc sort data=b; by k; run;
title "First BY group empty";
proc hplogistic data=b; by k; model y = x; run;
title "Empty data with BY";
data e; set b; stop; run;
proc hplogistic data=e; by k; model y = x; run;
title "Empty NOPRINT";
proc hplogistic data=e noprint; model y = x; run;
title "No usable NOPRINT";
proc hplogistic data=b noprint; where k=1; model y = x; run;
title "After";
proc hplogistic data=base; model y = x; freq f; run;
