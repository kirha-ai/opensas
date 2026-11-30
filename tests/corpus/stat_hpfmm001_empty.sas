/* expect-rc: 0
 * STAT-HPFMM-001: an input data set without observations is not an error in
 * PROC HPFMM. SAS 9.4 (batched run, 2026-11-28) lists the Performance, Data
 * Access, Model Information and Number of Observations tables, then writes
 * "WARNING: There are no usable observations for this model. This might be
 * caused by support violations of the observations." and stops. The thread
 * count is opensas's truthful 1 (SAS printed its machine's 2). Invented data.
 */
title;
data e;
input y;
stop;
datalines;
1
;
run;
proc hpfmm data=e seed=1;
model y = / k=2;
run;
