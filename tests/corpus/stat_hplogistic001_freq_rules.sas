/* STAT-HPLOGISTIC-001: FREQ values missing, 0, -1 and 0.5 on an otherwise
 * valid row leave it read but unused and out of both frequency sums (no
 * truncation NOTE for 0.5). Invented data; expected = SAS 9.4 listing of
 * this program (batched run 2026-11-29) with the one deliberate edit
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
%macro fq(v);
data t; set base end=last; output; if last then do; y=1; x=4.5; f=&v; output; end; run;
title "FREQ value &v";
proc hplogistic data=t; model y = x; freq f; run;
%mend;
%fq(.)
%fq(0)
%fq(-1)
%fq(0.5)
