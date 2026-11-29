/* expect-rc: 2
 * STAT-CALIS-003: the full multiple-group listing without an ODS SELECT of
 * the four implemented tables (descriptive statistics, optimization history
 * and estimates, STAT-CALIS-011/-017/-029) fails visibly (D-009 gap) and
 * prints nothing. Invented data.
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
data g1; input a b c @@; datalines;
1 2 3 2 4 1 3 3 5 4 6 2 5 5 6 6 8 4 7 6 9 8 9 7
;
data g2; input a b c @@; datalines;
2 1 4 3 5 2 1 2 2 5 4 6 4 7 3 6 6 8 8 5 5
;
proc calis; group 1 / data=g1; group 2 / data=g2; model 1 / groups=1,2; mstruct var=a b c; run;
