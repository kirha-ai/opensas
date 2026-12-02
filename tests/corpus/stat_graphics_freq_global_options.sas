/* FEAT-base-stat-graphics: PROC FREQ global plot options, PLOTS(options)=
 * (Statistical Procedures p.134). A global option applies to every plot it
 * is available for unless the plot's own option alters it; plots it is not
 * available for ignore it. Checked against SAS 9.4M9 (ODS OUTPUT ORPlot=,
 * RelRiskPlot=, KappaPlot=, RiskDiffPlot= and ODS TRACE of the same steps):
 *  1. ORDER=DESCENDING COMMON=NO: risk differences 0.571, 0.5, 0.333, odds
 *     ratios 15, 9, 4 and kappas in descending order without a common row;
 *     RELRISKPLOT(ORDER=ASCENDING) keeps 2, 3, 5.
 *  2. COLUMN=2 STATS: column 2 risk differences and relative risks
 *     (-0.5, 0.3333 for stratum 1); the odds ratio plot, which has no
 *     COLUMN=, is unchanged; the statistics are written beside the plots.
 *  3. A global option without ONLY also reaches the default plots.
 *  4. PLOTS(STATS) alone keeps the default plots.
 *  5. ORIENT=, SCALE= and TYPE= reach the one-way plots.
 * Invented counts. */
options nodate nonumber;
ods listing gpath="%sysfunc(pathname(work))";
data t; input s r c n @@; datalines;
1 1 1 3 1 1 2 1 1 2 1 1 1 2 2 3
2 1 1 2 2 1 2 1 2 2 1 1 2 2 2 2
3 1 1 5 3 1 2 2 3 2 1 1 3 2 2 6
;
ods graphics on;
proc freq data=t; weight n; tables s*r*c / relrisk riskdiff cmh agree noprint plots(only order=descending common=no)=(oddsratioplot relriskplot(order=ascending) kappaplot riskdiffplot(common=yes)); run;
proc freq data=t; weight n; tables s*r*c / relrisk riskdiff cmh noprint plots(only column=2 stats)=(riskdiffplot relriskplot oddsratioplot); run;
proc freq data=t; weight n; tables s*r*c / relrisk agree noprint plots(order=descending)=oddsratioplot; run;
proc freq data=t; weight n; tables s*r*c / relrisk noprint plots(stats); run;
proc freq data=t; weight n; tables r / chisq plots(only orient=horizontal scale=percent type=dotplot)=(freqplot cumfreqplot deviationplot); run;
