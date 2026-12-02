/* Three-parameter gamma fits with an estimated threshold. The first two
   curves start the iteration from a supplied shape, where every step is
   reproduced from SAS 9.4 M9; the second stops early with ALPHADELTA=.
   The last sample does not converge within the iteration limit: SAS
   warns and omits only that curve. Invented data. */
options nodate nonumber linesize=120 pagesize=max nostimer nofullstimer;
data a;
  input x @@;
  datalines;
100.015 100.569 100.66 100.721 101.009 101.05 101.794 101.835 102.153 102.322
102.863 103.077 103.194 103.59 103.889 103.89 104.16 104.773 105.077 105.154
105.323 105.515 105.715 106.282 106.326 106.497 106.739 106.812 107.769 109.58
;
run;

ods select ParameterEstimates;
proc univariate data=a;
  var x;
  histogram x / gamma(theta=est alphainitial=1.8) noplot;
run;

ods select ParameterEstimates;
proc univariate data=a;
  var x;
  histogram x / gamma(theta=est alphainitial=1.8 alphadelta=0.001) noplot;
run;

data b;
  input x @@;
  datalines;
7.12833 7.97576 8.56579 9.01528 9.03223 9.13502 10.9984 11.7056 11.992 12.0014
12.2171 12.9723
;
run;

proc univariate data=b;
  var x;
  histogram x / gamma(theta=est) noplot;
run;

data _null_;
  file print;
  put 'after the histograms';
run;
