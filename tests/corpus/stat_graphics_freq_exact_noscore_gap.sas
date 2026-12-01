/* expect-rc: 2. FEAT-base-stat-graphics gap: EXACT RELRISK(METHOD=NOSCORE)
 * can give an unbounded upper limit. SAS 9.4M9 then draws the relative risk
 * plot on an axis whose extent follows no documented rule, so the plot is
 * refused loudly rather than drawn on a guessed axis. Invented table. */
options nosyntaxcheck;
data t; input s r c n @@; datalines;
1 1 1 3 1 1 2 1 1 2 1 1 1 2 2 3
2 1 1 2 2 1 2 1 2 2 1 1 2 2 2 2
3 1 1 5 3 1 2 2 3 2 1 1 3 2 2 6
;
ods graphics on;
proc freq data=t; tables s*r*c / relrisk plots(only)=relriskplot(cl=exact) noprint; weight n; exact relrisk(method=noscore); run;
