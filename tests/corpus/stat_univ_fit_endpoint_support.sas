/* expect-rc: 1 */
/* Beta and power function curves with an observation on or outside a
   supplied endpoint: SAS 9.4 M9 writes an ERROR line and two NOTEs, omits
   only that curve and goes on (the normal curve of the last step is fitted).
   Invented data. */
options nodate nonumber linesize=120 pagesize=max nostimer nofullstimer;
data s;
  input x @@;
  datalines;
1 2 3 4 6 8 10 15
;
run;

ods select ParameterEstimates;
proc univariate data=s;
  var x;
  histogram x / beta(theta=0 sigma=10 alpha=2 beta=3) noplot;
  histogram x / beta(theta=1 sigma=20) noplot;
  histogram x / beta(theta=2 sigma=est) noplot;
  histogram x / power(theta=0 sigma=10) noplot;
  histogram x / power(theta=2 sigma=20) noplot;
  histogram x / beta(theta=0 sigma=15) normal noplot;
run;
