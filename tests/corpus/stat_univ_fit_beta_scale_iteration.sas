/* Beta curves with a supplied threshold and second shape and an estimated scale:
   interior fits, fits on the lower scale bound, and a sample for which SAS
   9.4 M9 reports that the parameters cannot be estimated. Invented data. */
options nodate nonumber linesize=120 pagesize=max nostimer nofullstimer;
data s1;
  input x @@;
  datalines;
0.00205645 0.007273835 0.009361815 0.01274768 0.01289107 0.01379422 0.01385397 0.01394533 0.01499898
;
run;

ods select ParameterEstimates;
proc univariate data=s1;
  var x;
  histogram x / beta(theta=0.0 sigma=est alpha=1.5 beta=1.03) noplot;
run;

data s2;
  input x @@;
  datalines;
0.002051374 0.002180412 0.002693259 0.002864648 0.002898961 0.003279723 0.003848008
;
run;

ods select ParameterEstimates;
proc univariate data=s2;
  var x;
  histogram x / beta(theta=0.002033408 sigma=est alpha=0.9 beta=1.1) noplot;
run;

data s3;
  input x @@;
  datalines;
3274.45 3292.691 3313.053 3317.223 3337.399 3365.539 3371.555
;
run;

ods select ParameterEstimates;
proc univariate data=s3;
  var x;
  histogram x / beta(theta=3125.0 sigma=est alpha=1.5 beta=1.30013) noplot;
run;

data s4;
  input x @@;
  datalines;
0.001736525 0.003300436 0.004752433 0.006289449 0.007041033
;
run;

ods select ParameterEstimates;
proc univariate data=s4;
  var x;
  histogram x / beta(theta=0.00168348 sigma=est beta=3.2) noplot;
run;

data s5;
  input x @@;
  datalines;
-2.999674 -2.995485 -2.995004 -2.993369 -2.992916
;
run;

ods select ParameterEstimates;
proc univariate data=s5;
  var x;
  histogram x / beta(theta=-3 sigma=est beta=0.5) noplot;
run;

data s6;
  input x @@;
  datalines;
62.49758 124.4642 134.798 165.0839 184.301 228.7802 246.0198
;
run;

ods select ParameterEstimates;
proc univariate data=s6;
  var x;
  histogram x / beta(theta=0 sigma=est beta=3.0) noplot;
run;
