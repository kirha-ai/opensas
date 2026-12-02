/* FEAT-base-stat-graphics: ODS TRACE lists a histogram before the tables of
 * its fitted curves, as SAS 9.4M9 does for the same steps (the graph, then
 * ParameterEstimates, GoodnessOfFit and FitQuantiles; with CLASS the one
 * graph before the tables of every cell). Invented data. */
options nodate nonumber;
ods listing gpath="%sysfunc(pathname(work))";
data d; input g $ x @@; datalines;
a 4.1 a 5.3 a 6.0 a 5.5 a 7.2 a 6.1 a 4.9 a 5.8 a 5.1 a 6.6
b 6.4 b 7.9 b 8.3 b 7.1 b 9.0 b 8.8 b 7.5 b 8.1 b 6.9 b 7.7
a 5.1 b 8.1
;
ods graphics on;
ods trace on;
ods select Histogram ParameterEstimates GoodnessOfFit FitQuantiles;
proc univariate data=d; var x; histogram x / normal; run;
ods select Histogram ParameterEstimates;
proc univariate data=d; class g; var x; histogram x / normal lognormal; run;
