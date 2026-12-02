/* BETA(THETA=EST SIGMA=EST): the iteration runs the upper endpoint onto
   the largest observation (the likelihood pole of a second shape below
   one). SAS 9.4 M9 prints no curve, warns and goes on; opensas used to stop
   the step with an error. Invented data. */
options nodate nonumber linesize=120 pagesize=max nostimer nofullstimer;
data s;
  input x @@;
  datalines;
0.04265621 0.1309266 0.152757 0.2234081 0.2453919 0.2799406 0.318889 0.3277142 0.3579388 0.3782319
0.4285214 0.4492504 0.4493069 0.4567565 0.480047 0.4912362 0.5632065 0.6752687 0.7682414 0.7758355
0.8111817 0.830251 0.8528751 0.8875904 0.894082 0.9003682 0.9180097 0.9394558 0.9399832 0.9459869
0.96524
;
run;

ods select ParameterEstimates;
proc univariate data=s;
  var x;
  histogram x / beta(theta=est sigma=est) normal noplot;
run;
