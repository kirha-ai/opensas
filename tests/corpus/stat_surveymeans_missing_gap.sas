/* expect-rc: 2
 * STAT-SURVEYMEANS-001: a categorical analysis variable without nonmissing
 * values (the numeric case is verified, stat_surveymeans_degenerate; the
 * categorical listing has no reference), so the step must fail visibly
 * (D-009 gap). Invented data.
 */
data visits;
input g $ y;
datalines;
. 11
. 13
. 16
;
proc surveymeans data=visits;
var g y;
run;
