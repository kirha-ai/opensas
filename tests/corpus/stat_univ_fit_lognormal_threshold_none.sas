/* A lognormal threshold that cannot be estimated omits only that curve:
   SAS 9.4 M9 writes two notes and the program continues. Invented data. */
options nodate nonumber linesize=120 pagesize=max nostimer nofullstimer;
data s;
  input x @@;
  datalines;
512.796 512.941 529.922 530.747 531.437 542.865 575.879 607.714 610.052 690.082 710.299 841.619
;
run;

proc univariate data=s;
  var x;
  histogram x / lognormal(theta=est) noplot;
run;

data _null_;
  file print;
  put 'after the histogram';
run;
