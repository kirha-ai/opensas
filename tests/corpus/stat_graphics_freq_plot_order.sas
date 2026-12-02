/* FEAT-base-stat-graphics: PROC FREQ draws its across-strata plots in a fixed
 * order whatever the order of the plot requests. SAS 9.4M9 ODS TRACE for this
 * step: RiskDiffPlot, ORPlot, RelRiskPlot, KappaPlot. Invented counts. */
options nodate nonumber;
ods listing gpath="%sysfunc(pathname(work))";
data t; input s r c n @@; datalines;
1 1 1 3 1 1 2 1 1 2 1 1 1 2 2 3
2 1 1 2 2 1 2 1 2 2 1 1 2 2 2 2
3 1 1 5 3 1 2 2 3 2 1 1 3 2 2 6
;
ods graphics on;
ods trace on;
proc freq data=t; weight n; tables s*r*c / relrisk riskdiff cmh agree noprint plots(only)=(kappaplot oddsratioplot relriskplot riskdiffplot); run;
