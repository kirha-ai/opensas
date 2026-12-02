/* WEIBULL(THETA=EST); rule in the src/stat/univ_weibull_threshold.zig header. Invented data.
   a: interior estimate; b: the likelihood still rises at minimum - 0.001,
   so the threshold is that bound; c: supplied shape; d: supplied scale.
   For a-d the printed ParameterEstimates tables are those of SAS 9.4 M9.
   e: the likelihood rises without limit away from the data. SAS 9.4 M9
   prints its 50th iterate (Theta -0.008681, Sigma 0.006559, C 32.23656,
   still moving); opensas warns, omits only that curve and goes on to the
   normal curve of the same statement. */
options nodate nonumber linesize=120 pagesize=max nostimer nofullstimer;
data a;
  input x @@;
  datalines;
5.30421 5.31598 5.66347 5.75425 5.81991 5.83653 6.03041 6.04738 6.11112 6.17877
6.62841 6.77212
;
run;
ods select ParameterEstimates;
proc univariate data=a;
  var x;
  histogram x / weibull(theta=est) noplot;
run;

data b;
  input x @@;
  datalines;
-0.268876 -0.266069 -0.264348 -0.25427 -0.238201 -0.216156 -0.210719 -0.210316 -0.199502 -0.192605
-0.181476 -0.155621
;
run;
ods select ParameterEstimates;
proc univariate data=b;
  var x;
  histogram x / weibull(theta=est) noplot;
run;

data c;
  input x @@;
  datalines;
5.47191 5.51389 5.54717 5.63398 5.64373 5.65016 5.69795 5.7095 5.7207 5.72624
5.72851 5.77282 5.8138 5.86398 6.04628 6.29899 6.32403 6.45539 6.50373 6.7275
;
run;
ods select ParameterEstimates;
proc univariate data=c;
  var x;
  histogram x / weibull(theta=est c=1.5) noplot;
run;

data d;
  input x @@;
  datalines;
-1.59972 -1.32579 -1.25244 -1.20208 -1.19905 -1.18679 -1.00059 -0.942757 -0.928386 -0.862552
-0.612572 -0.438714
;
run;
ods select ParameterEstimates;
proc univariate data=d;
  var x;
  histogram x / weibull(theta=est sigma=1) noplot;
run;

data e;
  input x @@;
  datalines;
-0.00276946 -0.00244497 -0.00231999 -0.00225443 -0.00214774 -0.00206982 -0.00200327 -0.00190428
;
run;
ods select ParameterEstimates;
proc univariate data=e;
  var x;
  histogram x / weibull(theta=est) normal noplot;
run;
