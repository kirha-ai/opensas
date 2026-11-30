/* STAT-SURVEYMEANS-001: Missing Values of categorical analysis variables
 * (physical pp.9934-9935). Invented data. Expected listing: SAS 9.4 output
 * of this exact program (2026-11-29; blank lines at step boundaries
 * dropped). Without MISSING each categorical variable uses its nonmissing
 * observations and Class Level Information gains a Missing column; with
 * MISSING the missing value is the first level. Proportion limits are
 * truncated to [0, 1]; a limit column of zeros prints a bare 0. Numeric
 * items are listed before categorical ones. Level column width: $8 -> 8,
 * mixed with a numeric CLASS variable -> 12.
 */
options nodate nonumber nocenter linesize=160;
data cm;
input g $ k y s;
datalines;
a 1 3 1
b 2 4 1
. . 5 1
a 1 6 2
b 2 2 2
a . 7 2
b 1 1 2
;
title 'C1 categorical missing';
proc surveymeans data=cm; var g k y; class k; run;
title 'C2 categorical missing MISSING';
proc surveymeans data=cm missing; var g k; class k; run;
title 'C3 categorical missing strata list';
proc surveymeans data=cm; var g; strata s / list; run;
data tp;
input g $ y;
datalines;
a 1
a 2
a 3
a 4
a 5
a 6
b 7
a 8
;
title 'C4 truncated proportion limits';
proc surveymeans data=tp; var g y; run;
