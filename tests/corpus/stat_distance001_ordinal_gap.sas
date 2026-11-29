/* expect-rc: 2
 * STAT-DISTANCE-001: ORDINAL variables with a BY statement stay a loud gap.
 * A SAS 9.4 run on invented data showed that later BY groups reuse the
 * first group's rank scores by position instead of ranking their own
 * values; opensas does not emulate that and must fail visibly (D-009),
 * creating no data set.
 */
options nodate nonumber nocenter;
title; footnote;
data s;
input g x;
datalines;
1 3
1 1
1 2
2 5
2 4
;
run;
proc distance data=s method=cityblock out=o;
var ordinal(x);
by g;
run;
proc print data=o; run;
