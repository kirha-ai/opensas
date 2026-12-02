/* FEAT-base-stat-graphics: with ODS Graphics off, GOUT= saves the traditional
 * CDF, P-P, Q-Q and probability plots as GRSEG catalog entries (Statistical
 * Procedures pp.302, 423). Entry names, ODS TRACE labels and paths, catalog
 * descriptions and the NOTEs are those of SAS 9.4M9 for the same steps
 * (ODS TRACE, PROC CATALOG CONTENTS):
 *  - entries are saved BY group by BY group and variable by variable, the
 *    Q-Q plots first, then the CDF, probability and P-P plots, each kind in
 *    statement order, whatever the order of the statements;
 *  - the default name is UNIVAR with the first free numeric suffix; NAME= is
 *    made a SAS name and numbered when taken, with a NOTE;
 *  - the label is "<kind> Plot n" for the n-th statement of its kind that
 *    plots the variable, or the DESCRIPTION= text;
 *  - the description is "Q-Q plot for x", "Cumulative Distribution Plot for
 *    x", "Probability Plot for x" or "P-P plot for x", and under BY "... for
 *    BY group g=a h=00" with "Plot of x" for the CDF plot and a lower-case
 *    "Probability plot"; a histogram gains the same BY suffix;
 *  - the CLASS cells of one statement are one entry.
 * Invented data. */
options nodate nonumber linesize=150;
ods listing gpath="%sysfunc(pathname(work))";
data d; input g $ x y @@; h=mod(_n_,2); label x='Width (cm)'; format h z2.; datalines;
a 4.1 2 a 5.3 3 a 6.0 5 a 5.5 4 a 7.2 8 a 6.1 6 a 4.9 3 a 5.8 4 a 5.1 2 a 6.6 7
b 6.4 5 b 7.9 9 b 8.3 9 b 7.1 6 b 9.0 12 b 8.8 11 b 7.5 7 b 8.1 8 b 6.9 6 b 7.7 7
;
proc sort data=d out=ds; by g h; run;
ods graphics off;
ods trace on;
proc univariate data=d noprint gout=work.cat2; var x y;
 cdfplot x / name='mycdf' description='my cdf';
 cdfplot x / name='mycdf';
 qqplot x y / name='qq';
 probplot x y;
 ppplot x y / normal;
 cdfplot;
run;
proc univariate data=ds noprint gout=work.cat1; by g h; var x;
 cdfplot x / description='given'; qqplot x; probplot x; ppplot x; cdfplot x;
run;
proc univariate data=ds noprint gout=work.cat3; by g h; var x; histogram x; run;
proc univariate data=d noprint gout=work.cat4; class g; var y;
 qqplot y / name='1 a'; cdfplot y; probplot y / description=''; ppplot y;
run;
ods trace off;
proc sql; select memname, objname, objtype, objdesc from dictionary.catalogs where libname='WORK'; quit;
