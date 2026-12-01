/* expect-rc: 2
 * FEAT-base-stat-graphics: GOUT= saves traditional histograms only. A
 * traditional Q-Q plot would be a second catalog entry that this build does
 * not draw, so the step stops instead of leaving the catalog short. */
options nodate nonumber;
data d; input x @@; datalines;
1 2 3 4 5 6 7 8
;
ods graphics off;
proc univariate data=d noprint gout=work.cat; var x; qqplot x; run;
