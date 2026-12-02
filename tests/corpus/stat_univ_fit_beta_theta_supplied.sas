/* Beta fits with a supplied threshold, scale and second shape estimated
   (SAS 9.4 M9 iteration with the threshold held; src/stat/univ_beta_threshold.zig header).
   a: nothing else supplied; M9 gives a large second shape (Sigma 1.315983,
      Alpha 1.743593, Beta 90.21214).
   b: first shape supplied, interior estimate (Sigma 0.872067, Beta 2.763621).
   c: the scale stops on its lower bound, range + 0.002 (Sigma 0.002306344,
      Alpha 5.940285, Beta 37.35503).
   d: the iteration does not converge: SAS warns and omits only that curve.
   Invented data. */
options nodate nonumber linesize=120 pagesize=max nostimer nofullstimer;
data a;
  input x @@;
  datalines;
0.2536414342830252 0.2573782719226242 0.25891613957669823 0.2722115759912952 0.2729148626207067
0.2761780236023431 0.28254393138017153 0.2835245166882475 0.3173978201336257
;
run;

ods select ParameterEstimates;
proc univariate data=a;
  var x;
  histogram x / beta(theta=0.25 sigma=est) noplot;
run;

data b;
  input x @@;
  datalines;
0.06379878 0.1999339 0.2538249 0.3112013 0.3476621 0.4366152 0.4440561 0.4498348 0.7495027
;
run;

ods select ParameterEstimates;
proc univariate data=b;
  var x;
  histogram x / beta(theta=0.05694174 sigma=est alpha=1.5) noplot;
run;

data c;
  input x @@;
  datalines;
0.0004201131 0.0004508311 0.0005806445 0.0006553042 0.0007264572
;
run;

ods select ParameterEstimates;
proc univariate data=c;
  var x;
  histogram x / beta(theta=0.00025 sigma=est) noplot;
run;

data d;
  input x @@;
  datalines;
12.5011 12.50244 12.50248 12.50819 12.5103 12.51906 12.54799
;
run;

ods select ParameterEstimates;
proc univariate data=d;
  var x;
  histogram x / beta(theta=12.5 sigma=est) noplot;
run;

data _null_;
  file print;
  put 'step after the omitted curve';
run;
