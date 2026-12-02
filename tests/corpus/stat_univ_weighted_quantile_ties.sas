/* FEAT-base-stat-graphics (weighted quantiles): a weighted percentile is the
 * average of two values when the cumulative weight equals the fraction p of
 * the total weight (Statistical Procedures p.332), and SAS 9.4M9 takes
 * "equals" with a tolerance: within min(c W, 1E-6) of p W, W the total weight
 * and c between 1.100E-13 and 1.125E-13. Expected values are those of SAS
 * 9.4M9 for the same steps:
 *  1. weights w*9.19/9, whose sums are not exact: Q1 8.5, median 13, Q3 23.5;
 *  2. two values with weights s and s(1 + d): the median is 1.5 for d up to
 *     2E-13 and 2 from d = 5E-13 when s = 1 or 1000 (a tolerance relative to
 *     the total weight); with s = 1E8 it is 1.5 for d = 2E-14 and 2 for
 *     d = 5E-14 (the 1E-6 limit).
 * Invented data. */
options nodate nonumber linesize=120;
data w; input x w1 @@; wt=w1*9.19/9; datalines;
3 1 5 2 6 1 7 3 8 1 9 2 10 1 11 2 12 3 14 1
15 2 17 1 18 1 21 2 22 1 25 3 26 1 30 1 31 2 38 1
;
proc univariate data=w noprint; var x; weight wt; output out=o1 q1=q1 median=med q3=q3; run;
proc print data=o1 noobs; run;
data t;
 do scale=1, 1000, 1e8;
  do delta=2e-14, 5e-14, 2e-13, 5e-13, 1e-9;
   x=1; w=scale; output;
   x=2; w=scale*(1+delta); output;
  end;
 end;
run;
proc univariate data=t noprint; by scale delta notsorted; var x; weight w; output out=o2 median=med; run;
proc print data=o2 noobs; format scale delta best8.; run;
