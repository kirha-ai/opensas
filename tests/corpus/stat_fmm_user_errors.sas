/* expect-rc: 1
 * STAT-FMM-001: documented invalid declarations stop the PROC FMM step with
 * the SAS 9.4 messages (batched SAS run, 2026-11-28): no MODEL statement,
 * NAMELEN= below 20, a character FREQ variable, duplicate FREQ/WEIGHT
 * statements and an empty input data set. Nothing is listed. Invented data.
 */
options nosyntaxcheck;
data a;
input y f w g $;
datalines;
1.2 2 1 A
2.5 1 2 B
3.1 1 1 A
;
run;
data e;
set a;
stop;
run;
proc fmm data=a seed=1;
run;
proc fmm data=a seed=1 namelen=10;
model y = / k=2;
run;
proc fmm data=a seed=1;
model y = / k=2;
freq g;
run;
proc fmm data=a seed=1;
model y = / k=2;
freq f;
freq w;
run;
proc fmm data=e seed=1;
model y = / k=2;
run;
