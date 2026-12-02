/* Three-parameter lognormal fit with an estimated threshold: Base SAS 9.4
   Procedures Guide: Statistical Procedures, Example 4.27 (published data). */
options nodate nonumber linesize=120 pagesize=max nostimer nofullstimer;
data Aircraft;
  input Deviation @@;
  label Deviation = 'Position Deviation';
  datalines;
-.00653 0.00141 -.00702 -.00734 -.00649 -.00601
-.00631 -.00148 -.00731 -.00764 -.00275 -.00497
-.00741 -.00673 -.00573 -.00629 -.00671 -.00246
-.00222 -.00807 -.00621 -.00785 -.00544 -.00511
-.00138 -.00609 0.00038 -.00758 -.00731 -.00455
;
run;

ods select Lognormal.ParameterEstimates Lognormal.GoodnessOfFit;
proc univariate data=Aircraft;
  var Deviation;
  histogram / lognormal(theta=est) noplot;
run;
