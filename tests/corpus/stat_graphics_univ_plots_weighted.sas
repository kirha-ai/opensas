/* FEAT-base-stat-graphics: PROC UNIVARIATE PLOTS with a WEIGHT statement and
 * ODS Graphics (Statistical Procedures pp.421-422): a weighted histogram, a
 * box plot of the weighted quantiles and a weighted normal probability plot.
 * Reference values are those of SAS 9.4M9 for the same steps (ODS OUTPUT
 * Plots= columns BinCount, Quantile and Value; graph dynamics _REFINT and
 * _REFSLOPE; template titles):
 *  1. WEIGHT w1: bins 4..36 hold weighted counts 7, 12, 5, 7, 1; the smallest
 *     value is plotted at the normal quantile -2.06864 of
 *     (1 - 3/8) w(1) / ((1 + 1/80) 32).
 *  2. WEIGHT w2, default VARDEF=DF: the reference line has slope
 *     std / sqrt(average weight) = 9.629623934.
 *  3. VARDEF=WDF: the slope is the standard deviation itself.
 *  4. Tied values are one point, at the quantile of the last tied rank with
 *     the weight summed through it (-0.30832 for the three values of 2).
 *  5. BY: the side-by-side box plots use the weighted statistics and are
 *     titled "Weighted Distribution of x by BY Group".
 * Invented data. */
options nodate nonumber;
ods listing gpath="%sysfunc(pathname(work))";
data w; input x w1 w2 @@; g=1+(x>14); datalines;
3 1 0.5  5 2 1.5  6 1 2.25  7 3 0.75  8 1 1  9 2 3.5  10 1 0.25  11 2 1  12 3 2  14 1 0.5
15 2 1.25  17 1 4  18 1 0.5  21 2 1  22 1 2  25 3 0.75  26 1 1.5  30 1 1  31 2 0.5  38 1 2
;
data e; input x w @@; datalines;
1 1 2 5 2 1 2 0.5 3 2 4 1 4 3 5 1 6 2 7 1
;
ods graphics on;
ods select plots;
proc univariate data=w plots; var x; weight w1; run;
ods select plots;
proc univariate data=w plots; var x; weight w2; run;
ods select plots;
proc univariate data=w plots vardef=wdf; var x; weight w2; run;
ods select plots;
proc univariate data=e plots; var x; weight w; run;
ods select ssplots;
proc univariate data=w plots; by g; var x; weight w2; run;
