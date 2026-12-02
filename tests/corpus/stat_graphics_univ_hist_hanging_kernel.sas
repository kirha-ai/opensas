/* expect-rc: 1. FEAT-base-stat-graphics: HANGING with KERNEL stops the step
 * with the message of SAS 9.4M9 (a hanging histogram hangs from one fitted
 * distribution, Statistical Procedures p.334). Invented data. */
options nosyntaxcheck;
data d; input x @@; datalines;
1 2 3 4 5 6 7 8
;
ods graphics on;
proc univariate data=d noprint; var x; histogram x / kernel hanging; run;
