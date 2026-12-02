/* FEAT-base-stat-graphics: HISTOGRAM BARFILL= naming a variable that is not a
 * CLASS variable (Statistical Procedures p.330). Each cell of the comparative
 * histogram is colored by the variable's value in the cell's first
 * observation. Values are those of SAS 9.4M9 (ODS OUTPUT Histogram= column
 * BarFill): k gives 1 and 1 for CLASS g and 1, 0, 1, 0 for CLASS g h; the
 * observation number u gives 1 and 11. Invented data. */
options nodate nonumber;
ods listing gpath="%sysfunc(pathname(work))";
data d; input g $ h $ x @@; u=_n_; k=mod(_n_,2); datalines;
a u 4.1 a u 5.3 a u 6.0 a v 5.5 a v 7.2 a v 6.1 a u 4.9 a v 5.8 a u 5.1 a v 6.6
b u 6.4 b u 7.9 b u 8.3 b v 7.1 b v 9.0 b v 8.8 b u 7.5 b v 8.1 b u 6.9
a u 5.1 b v 8.1 a v .
;
ods graphics on;
proc univariate data=d noprint; class g; var x; histogram x / barfill=(k); run;
proc univariate data=d noprint; class g h; var x; histogram x / barfill=(k); run;
proc univariate data=d noprint; class g; var x; histogram x / barfill=(u); run;
