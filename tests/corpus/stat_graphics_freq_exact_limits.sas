/* FEAT-base-stat-graphics: exact and mid-p confidence limits in the PROC
 * FREQ odds ratio and relative risk plots (Statistical Procedures
 * pp.135-137). CL=EXACT, or the EXACT plot option, needs the EXACT statement
 * that computes the limits; CL=MIDP does not. No common ratio is drawn beside
 * exact or mid-p limits even with CMH. Titles, plotted limits and display
 * ranges are those of SAS 9.4M9 (ODS OUTPUT ORPlot= / RelRiskPlot= and the
 * graph dynamics): odds ratio limits to 8 digits, the unconditional exact
 * relative risk limits to the 4 decimals the listing prints. Invented
 * 3 x 2 x 2 table. */
options nodate nonumber;
ods listing gpath="%sysfunc(pathname(work))";
data t; input s r c n @@; datalines;
1 1 1 3 1 1 2 1 1 2 1 1 1 2 2 3
2 1 1 2 2 1 2 1 2 2 1 1 2 2 2 2
3 1 1 5 3 1 2 2 3 2 1 1 3 2 2 6
;
ods graphics on;
proc freq data=t; tables s*r*c / relrisk plots(only)=oddsratioplot(cl=exact) noprint; weight n; exact or; run;
proc freq data=t; tables s*r*c / relrisk cmh plots(only)=oddsratioplot(cl=midp) noprint; weight n; run;
proc freq data=t; tables s*r*c / relrisk plots(only)=relriskplot(exact) noprint; weight n; exact relrisk; run;
proc freq data=t; tables s*r*c / relrisk cmh plots(only)=relriskplot(cl=exact column=2) noprint; weight n; exact relrisk(column=2); run;
proc freq data=t; tables s*r*c / relrisk alpha=0.1 plots(only)=oddsratioplot(exact) noprint; weight n; exact or; run;
ods graphics off;
