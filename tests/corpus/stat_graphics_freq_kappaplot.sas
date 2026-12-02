/* FEAT-base-stat-graphics: PROC FREQ KAPPAPLOT and WTKAPPAPLOT for an
 * h x r x r table (Statistical Procedures pp.130-131, 135): the kappa of
 * each stratum with its confidence limits and the overall kappa. The plotted
 * values, display ranges, the "Overall" row and the titles are those of
 * SAS 9.4M9 (ODS OUTPUT KappaPlot= / WtKappaPlot= and the graph dynamics).
 * A weighted kappa plot needs more than two levels, so the 2 x 2 strata of
 * the third step give a kappa plot only; its upper limits stop at 1 as in
 * the listing. The kappa plot precedes the weighted kappa plot whatever the
 * order of the requests. Invented tables. */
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
proc freq data=k; tables s*a*b / agree plots(only)=kappaplot noprint; weight n; run;
proc freq data=k; tables s*a*b / agree plots(only)=wtkappaplot(stats) noprint; weight n; run;
proc freq data=t; tables s*r*c / agree plots(only)=(kappaplot wtkappaplot) noprint; weight n; run;
proc freq data=k; tables s*a*b / agree(wt=fc) alpha=0.1 plots(only)=(wtkappaplot(common=no) kappaplot(order=ascending)) noprint; weight n; run;
ods graphics off;
