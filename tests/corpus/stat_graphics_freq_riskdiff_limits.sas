/* FEAT-base-stat-graphics: PROC FREQ RISKDIFFPLOT limit types and the common
 * risk difference (Statistical Procedures pp.133-136). CL=AC | HA | MN |
 * NEWCOMBE | EXACT choose the stratum limits; RISKDIFF(CORRECT) corrects the
 * Wald and Newcombe ones. With RISKDIFF(COMMON) the plot adds the common
 * difference: Mantel-Haenszel beside Wald, Agresti-Caffo and Hauck-Anderson
 * limits, summary score beside score limits, Newcombe beside Newcombe, none
 * beside exact limits. Plotted values, display ranges and limit type names
 * are those of SAS 9.4M9 (ODS OUTPUT RiskDiffPlot= and the graph dynamics
 * _ORMIN, _ORMAX, _STRATATEXT, _COMMONTEXT); the unconditional exact limits
 * agree to the 4 decimals the listing prints. Invented 3 x 2 x 2 table. */
options nodate nonumber;
ods listing gpath="%sysfunc(pathname(work))";
data t; input s r c n @@; datalines;
1 1 1 3 1 1 2 1 1 2 1 1 1 2 2 3
2 1 1 2 2 1 2 1 2 2 1 1 2 2 2 2
3 1 1 5 3 1 2 2 3 2 1 1 3 2 2 6
;
ods graphics on;
proc freq data=t; tables s*r*c / riskdiff plots(only)=riskdiffplot(cl=ac) noprint; weight n; run;
proc freq data=t; tables s*r*c / riskdiff plots(only)=riskdiffplot(cl=ha) noprint; weight n; run;
proc freq data=t; tables s*r*c / riskdiff plots(only)=riskdiffplot(cl=mn) noprint; weight n; run;
proc freq data=t; tables s*r*c / riskdiff plots(only)=riskdiffplot(cl=newcombe column=2) noprint; weight n; run;
proc freq data=t; tables s*r*c / riskdiff plots(only)=riskdiffplot(cl=exact column=2) noprint; weight n; exact riskdiff; run;
proc freq data=t; tables s*r*c / riskdiff(correct) plots(only)=riskdiffplot noprint; weight n; run;
proc freq data=t; tables s*r*c / riskdiff(common) plots(only)=riskdiffplot noprint; weight n; run;
proc freq data=t; tables s*r*c / riskdiff(common) plots(only)=riskdiffplot(cl=mn column=2) noprint; weight n; run;
proc freq data=t; tables s*r*c / riskdiff(common correct) plots(only)=riskdiffplot(cl=newcombe) noprint; weight n; run;
proc freq data=t; tables s*r*c / riskdiff(common) alpha=0.1 plots(only)=riskdiffplot(cl=mn) noprint; weight n; run;
proc freq data=t; tables s*r*c / riskdiff(common) plots(only)=riskdiffplot(common=no) noprint; weight n; run;
proc freq data=t; tables s*r*c / riskdiff(common) plots(only)=riskdiffplot(cl=exact) noprint; weight n; exact riskdiff; run;
ods graphics off;
