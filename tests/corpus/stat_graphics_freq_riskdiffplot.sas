/* FEAT-base-stat-graphics: PROC FREQ RISKDIFFPLOT for an h x 2 x 2 table
 * (Statistical Procedures pp.133-136): the risk difference of each stratum
 * with Wald confidence limits. It needs the RISKDIFF option; COLUMN=2, or
 * RISKDIFF(COLUMN=2), plots the column 2 differences. The plotted values,
 * the display range and the title ("Risk Differences with 95% Confidence
 * Limits", no limit type) are those of SAS 9.4M9 (ODS OUTPUT RiskDiffPlot=
 * and the graph dynamics). Invented 3 x 2 x 2 table. */
options nodate nonumber;
ods listing gpath="%sysfunc(pathname(work))";
data t; input s r c n @@; datalines;
1 1 1 3 1 1 2 1 1 2 1 1 1 2 2 3
2 1 1 2 2 1 2 1 2 2 1 1 2 2 2 2
3 1 1 5 3 1 2 2 3 2 1 1 3 2 2 6
;
ods graphics on;
proc freq data=t; tables s*r*c / riskdiff plots(only)=riskdiffplot(stats) noprint; weight n; run;
proc freq data=t; tables s*r*c / riskdiff plots(only)=riskdiffplot(column=2 range=(-1,0.5)) noprint; weight n; run;
proc freq data=t; tables s*r*c / riskdiff(column=2) plots(only)=riskdiffplot noprint; weight n; run;
/* Without RISKDIFF there is nothing to plot. */
proc freq data=t; tables s*r*c / plots(only)=riskdiffplot noprint; weight n; run;
ods graphics off;
