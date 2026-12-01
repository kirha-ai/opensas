/* expect-rc: 1. FEAT-base-stat-graphics: a plot of exact confidence limits
 * without the EXACT statement that computes them stops the step, with the
 * message of SAS 9.4M9 (Statistical Procedures p.135). Invented table. */
options nosyntaxcheck;
data t; input s r c n @@; datalines;
1 1 1 3 1 1 2 1 1 2 1 1 1 2 2 3
2 1 1 2 2 1 2 1 2 2 1 1 2 2 2 2
3 1 1 5 3 1 2 2 3 2 1 1 3 2 2 6
;
ods graphics on;
proc freq data=t; tables s*r*c / relrisk plots(only)=relriskplot(cl=exact column=2) noprint; weight n; exact relrisk; run;
