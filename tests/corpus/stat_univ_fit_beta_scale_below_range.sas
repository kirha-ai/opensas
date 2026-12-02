/* BETA(THETA=EST SIGMA=value) with a scale that does not exceed the sample
   range: SAS 9.4 M9 writes two NOTEs, omits the curve and continues (no
   WARNING, no ERROR). The range is printed with BEST12. Invented data. */
options nodate nonumber linesize=120 pagesize=max nostimer nofullstimer;
data a;
  input x @@;
  datalines;
1 2 3 4 6 8 10 15
;
run;
proc univariate data=a;
  var x;
  histogram x / beta(theta=est sigma=10) noplot;
  histogram x / beta(theta=est sigma=14 alpha=2 beta=2) noplot;
run;
data b;
  input x @@;
  datalines;
1.123456789 2 3 4.5
;
run;
proc univariate data=b;
  var x;
  histogram x / beta(theta=est sigma=1 beta=2) noplot;
run;
data _null_;
  file print;
  put 'after the histograms';
run;
