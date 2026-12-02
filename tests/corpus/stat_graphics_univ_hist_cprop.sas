/* FEAT-base-stat-graphics: HISTOGRAM CPROP, CPROP=EMPTY and CPROP=color in a
 * comparative histogram (Statistical Procedures p.340). With ODS Graphics
 * all three draw, above each cell, a bar whose length is the cell's share of
 * the nonmissing observations; EMPTY leaves the bars unfilled. Shares are
 * those of SAS 9.4M9 (ODS OUTPUT Histogram= column Cprop): 11/21 and 10/21
 * for CLASS g, 6/21, 5/21, 5/21, 5/21 for CLASS g h. Invented data. */
options nodate nonumber;
ods listing gpath="%sysfunc(pathname(work))";
data d; input g $ h $ x @@; datalines;
a u 4.1 a u 5.3 a u 6.0 a v 5.5 a v 7.2 a v 6.1 a u 4.9 a v 5.8 a u 5.1 a v 6.6
b u 6.4 b u 7.9 b u 8.3 b v 7.1 b v 9.0 b v 8.8 b u 7.5 b v 8.1 b u 6.9
a u 5.1 b v 8.1 a v .
;
ods graphics on;
proc univariate data=d noprint; class g; var x; histogram x / cprop; run;
proc univariate data=d noprint; class g; var x; histogram x / cprop=empty; run;
proc univariate data=d noprint; class g; var x; histogram x / cprop=red; run;
proc univariate data=d noprint; class g h; var x; histogram x / cprop=empty nrows=2 ncols=2; run;
