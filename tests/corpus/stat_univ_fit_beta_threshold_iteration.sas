/* Beta fits with an estimated threshold (THETA=EST), SAS 9.4 M9 iteration.
   a: scale and second shape supplied, interior estimate.
   b: nothing supplied.
   c: both shapes supplied, scale estimated, interior estimate.
   e: both shapes supplied; the threshold stops on its upper bound (minimum
      - 0.001) and the scale on its lower bound (range + 0.002).
   d: the iteration does not converge: SAS warns and omits only that curve.
   Invented data. */
options nodate nonumber linesize=120 pagesize=max nostimer nofullstimer;
data a;
  input x @@;
  datalines;
12.53955 12.55238 12.55554 12.56982 12.57123 12.57394 12.57855 12.57897 12.58195
;
run;

ods select ParameterEstimates;
proc univariate data=a;
  var x;
  histogram x / beta(theta=est sigma=0.0636 beta=3) noplot;
run;

data b;
  input x @@;
  datalines;
73.02237 3038.945 46211.04 59879.84 116658.1 203868.6 231270.7 328218.0 441413.1
;
run;

ods select ParameterEstimates;
proc univariate data=b;
  var x;
  histogram x / beta(theta=est sigma=est) noplot;
run;

data c;
  input x @@;
  datalines;
0.06958695 0.0746581 0.2061981 0.2560071 0.3315364 0.3666398 0.3742981
;
run;

ods select ParameterEstimates;
proc univariate data=c;
  var x;
  histogram x / beta(theta=est sigma=est alpha=1.1 beta=1.1) noplot;
run;

data e;
  input x @@;
  datalines;
0.002553423 0.002714443 0.003060022 0.003992565 0.005159849 0.006496358
0.007255161 0.008429356 0.008989582
;
run;

ods select ParameterEstimates;
proc univariate data=e;
  var x;
  histogram x / beta(theta=est sigma=est alpha=0.8 beta=1.1) noplot;
run;

data d;
  input x @@;
  datalines;
0.0008721789 0.00087781 0.001105222 0.001232557 0.001450471 0.002035329
0.002265727 0.004345178 0.004560767
;
run;

proc univariate data=d;
  var x;
  histogram x / beta(theta=est sigma=0.005532882 alpha=1.2) noplot;
run;

data _null_;
  file print;
  put 'after the histograms';
run;
