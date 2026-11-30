/* expect-rc: 1
 * STAT-FMM-001: a BY group in which no observation is usable stops PROC FMM
 * with "ERROR: No valid observations present." after the earlier groups are
 * listed (SAS 9.4 probe X2, 2026-11-29). Expected listing: SAS 9.4 run of
 * this program; Number of Threads is opensas's truthful 1 (SAS: 2).
 * Invented data.
 */
title;
data bx;
input y n @@;
grp = 1;
output;
grp = 2;
y = .;
output;
datalines;
0 4 1 6 3 7 2 2 5 9 1 3 2 5 4 8 0 5 6 7
;
run;
proc sort data=bx;
by grp;
run;
proc fmm data=bx noitprint;
by grp;
model y/n = / k=1;
run;
