/* expect-rc: 1
 * STAT-SURVEYMEANS-001: a negative REPWEIGHTS value without NEGATIVE is an
 * error (physical p.9932: "displays an error message and does not perform
 * the analysis"). Invented data.
 */
data r;
input y r1 r2;
datalines;
11 1 2
13 -1 0
12 2 1
;
proc surveymeans data=r;
var y;
repweights r1 r2;
run;
