/* LABEL statement inside PROC UNIVARIATE: the label applies to that step
   only; a blank label removes the stored one; an unknown variable is a
   WARNING and the step goes on (SAS 9.4 M9 listing and log). Invented data. */
options nodate nonumber linesize=120;
data s;
  input x y @@;
  label x='Gap width (mm)';
  datalines;
1.2 3 2.3 4 3.1 5 4.7 6 6.2 7 8.8 8 10.4 9 15.1 12 3.3 4 5.5 6 7.1 2 9.9 5
;
run;

title 'A blank label removes';
proc univariate data=s;
  var x;
  label x=' ';
  histogram x / exponential noplot;
run;

title 'B two pairs, statement after HISTOGRAM';
proc univariate data=s;
  var x y;
  histogram y / normal noplot;
  label y="It's tall" x='Width';
run;

title 'C unknown variable; stored label is back';
proc univariate data=s;
  var x;
  label zz='nothing';
  histogram x / normal noplot;
run;
