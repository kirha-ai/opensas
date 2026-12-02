/* expect-rc: 2
 * FEAT-base-stat-graphics: GOUT= with a HISTOGRAM and another plot statement
 * in one step. SAS 9.4M9 names the catalog entries variable by variable, the
 * histograms of a variable before its Q-Q, CDF, probability and P-P plots;
 * this build draws the two kinds apart, so the step stops instead of saving
 * the entries under other names. */
options nodate nonumber;
data d; input x @@; datalines;
1 2 3 4 5 6 7 8
;
ods graphics off;
proc univariate data=d noprint gout=work.cat; var x; qqplot x; histogram x; run;
