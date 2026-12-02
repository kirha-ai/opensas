/* FEAT-base-stat-graphics: which graphs PROC FREQ draws (Statistical
 * Procedures pp.127-129, Table 3.23 p.253), each step checked against the
 * ODS TRACE of SAS 9.4M9.
 *  1. PLOTS=ALL, one-way CHISQ: frequency, cumulative frequency, deviation.
 *  2. PLOTS=ALL, two-way AGREE MEASURES: frequency, mosaic, agreement.
 *  3. PLOTS=ALL, 3 x 2 x 2 MEASURES RISKDIFF CMH AGREE: frequency, mosaic and
 *     agreement plot per stratum (9), then RiskDiffPlot, ORPlot, RelRiskPlot
 *     and KappaPlot in that order.
 *  4. No PLOTS=: the plots of the requested analyses without the frequency
 *     and mosaic plots: three agreement plots, KappaPlot, WtKappaPlot.
 *  5. No PLOTS=, MEASURES RISKDIFF CMH: RiskDiffPlot, ORPlot, RelRiskPlot.
 *  6. TABLES NOPRINT suppresses the frequency and mosaic plots with the
 *     table, even under PLOTS=ALL: AGREE leaves 3 agreement plots and the
 *     two kappa plots.
 *  7. PLOTS=FREQPLOT with NOPRINT draws nothing.
 *  8. PLOTS(ONLY)=ALL is PLOTS=ALL.
 * Invented tables. */
options nodate nonumber;
ods listing gpath="%sysfunc(pathname(work))";
data k; input s a b n @@; datalines;
1 1 1 5 1 1 2 2 1 1 3 1 1 2 1 1 1 2 2 4 1 2 3 2 1 3 1 0 1 3 2 1 1 3 3 6
2 1 1 3 2 1 2 3 2 1 3 2 2 2 1 2 2 2 2 3 2 2 3 1 2 3 1 1 2 3 2 2 2 3 3 4
3 1 1 7 3 1 2 1 3 1 3 0 3 2 1 2 3 2 2 5 3 2 3 1 3 3 1 1 3 3 2 1 3 3 3 2
;
data t; input s r c n @@; datalines;
1 1 1 3 1 1 2 1 1 2 1 1 1 2 2 3
2 1 1 2 2 1 2 1 2 2 1 1 2 2 2 2
3 1 1 5 3 1 2 2 3 2 1 1 3 2 2 6
;
ods graphics on;
proc freq data=k; tables a / chisq plots=all; weight n; run;
proc freq data=k; tables a*b / agree measures plots=all; weight n; run;
proc freq data=t; tables s*r*c / measures riskdiff cmh agree plots=all; weight n; run;
proc freq data=k; tables s*a*b / agree noprint; weight n; run;
proc freq data=t; tables s*r*c / measures riskdiff cmh noprint; weight n; run;
proc freq data=k; tables s*a*b / agree plots=all noprint; weight n; run;
proc freq data=k; tables a*b / plots=(freqplot mosaicplot) noprint; weight n; run;
proc freq data=k; tables a / chisq plots(only)=all; weight n; run;
ods graphics off;
