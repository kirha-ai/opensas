/* The "Fitted ... Distribution for" title carries the variable label in
   parentheses when the variable has one (SAS 9.4 M9). Invented data. */
options nodate nonumber linesize=120 pagesize=max nostimer nofullstimer;
data s;
  input x y @@;
  label x='Gap width (mm)';
  datalines;
1.2 3 2.3 4 3.1 5 4.7 6 6.2 7 8.8 8 10.4 9 15.1 12 3.3 4 5.5 6 7.1 2 9.9 5
;
run;
ods select ParameterEstimates;
proc univariate data=s;
  var x y;
  histogram x y / normal lognormal noplot;
run;
