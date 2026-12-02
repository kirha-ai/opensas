/* FEAT-base-stat-graphics: HISTOGRAM CONTENTS='' drops the grouping level of
 * the plot statement from the ODS paths of its graph and of its fitted-curve
 * tables (Statistical Procedures p.340). The paths below are those of SAS
 * 9.4M9 ODS TRACE for the same steps: Univariate.x.Normal.ParameterEstimates
 * without CLASS, Univariate.x.a.Normal.ParameterEstimates with CLASS, and
 * Univariate.x.Histogram.Normal.ParameterEstimates when CONTENTS= names a
 * group. Invented data. */
options nodate nonumber;
ods listing gpath="%sysfunc(pathname(work))";
data d; input g $ x @@; datalines;
a 4.1 a 5.3 a 6.0 a 5.5 a 7.2 a 6.1 a 4.9 a 5.8 a 5.1 a 6.6
b 6.4 b 7.9 b 8.3 b 7.1 b 9.0 b 8.8 b 7.5 b 8.1 b 6.9 b 7.7
a 5.1 b 8.1
;
ods graphics on;
ods trace on;
ods select ParameterEstimates GoodnessOfFit FitQuantiles;
proc univariate data=d; var x; histogram x / normal contents=''; run;
ods select ParameterEstimates;
proc univariate data=d; class g; var x; histogram x / normal lognormal contents=''; run;
ods select ParameterEstimates;
proc univariate data=d; var x; histogram x / normal contents='my group'; run;
