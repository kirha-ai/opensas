/* expect-rc: 1
 * STAT-CALIS-003: GROUP/MODEL scoping errors. SAS 9.4 (reference run
 * 2026-11-29) stops each step with an ERROR and lists nothing:
 * "Group 1. Multiple definitions. Use a distinct number for each group.",
 * "The parameter value 0 is not within the required range of 1 and 9999.",
 * "Group 2 is not fitted by any model." (twice), "PROC CALIS does not
 * support the simultaneous use of the BY statement and the GROUP
 * statement.", "Group 1. You cannot specify the FREQ statement more than
 * once in the group.", "Group 2 is fitted by more than one model." and a
 * syntax ERROR for GROUPS=1-2. The texts are asserted by the unit test
 * "STAT-CALIS-003 GROUP and MODEL scoping errors" (calis_groups.zig).
 * Invented data.
 */
options nosyntaxcheck nodate nonumber nocenter linesize=160 pagesize=max;
data g1; input a b c @@; datalines;
1 2 3 2 4 1 3 3 5 4 6 2 5 5 6 6 8 4 7 6 9 8 9 7
;
data g2; input a b c @@; datalines;
2 1 4 3 5 2 1 2 2 5 4 6 4 7 3 6 6 8 8 5 5
;
proc calis; group 1 / data=g1; group 1 / data=g2; model 1 / groups=1; mstruct var=a b c; run;
proc calis; group 0 / data=g1; model 1 / groups=1; mstruct var=a b c; run;
proc calis; group 1 / data=g1; group 2 / data=g2; model 1 / groups=1,3; mstruct var=a b c; run;
proc calis; group 1 / data=g1; group 2 / data=g2; model 1 / groups=1; mstruct var=a b c; run;
proc calis; by a; group 1 / data=g1; group 2 / data=g2; model 1 / groups=1,2; mstruct var=a b c; run;
proc calis; group 1 / data=g1; freq a; freq b; group 2 / data=g2; model 1 / groups=1,2; mstruct var=a b c; run;
proc calis; group 1 / data=g1; group 2 / data=g2; model 1 / groups=1,2; mstruct var=a b c; model 2 / groups=2; mstruct var=a b c; run;
proc calis; group 1 / data=g1; group 2 / data=g2; model 1 / groups=1-2; mstruct var=a b c; run;
