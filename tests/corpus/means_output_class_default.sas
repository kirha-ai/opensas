options linesize=max;
/* GAP-sysinfometa: PROC MEANS/SUMMARY default OUTPUT with CLASS, NWAY and BY;
   also checks column attributes, AUTONAME/AUTOLABEL, and that step-local
   LABEL statements leave the input data set labels unchanged. */
data a;
  input g $ x;
  label x='X';
  datalines;
b 2
a 1
b 3
a 4
b 7
;
%macro d(n);
data _null_;
  set &n;
  put "&n " _n_ (_all_) (=);
run;
%mend;
/* CLASS and no statistic keyword: the _STAT_ form, five rows per group */
proc means data=a noprint; class g; var x; output out=cls; run;
%d(cls)
proc summary data=a nway order=freq; class g; var x; output out=top; run;
%d(top)
data b; set a; odd = mod(_n_, 2); run;
proc sort data=b; by odd; run;
proc means data=b noprint; by odd; class g; var x; output out=byc; run;
%d(byc)
proc contents data=cls out=c noprint; run;
data _null_; set c; put name= varnum= length= label=; run;
/* AUTONAME endings, with AUTOLABEL */
proc means data=a noprint;
  var x;
  output out=auto p25= p50= median= q3= skew= kurtosis= t= prt= stddev= / autoname autolabel;
run;
%d(auto)
proc contents data=auto out=c noprint; run;
data _null_; set c; put name= label=; run;
/* the LABEL statement names the variables for this step only */
proc means data=a noprint;
  class g; var x;
  label x='New X' g='Group';
  output out=lab mean=m / autolabel;
run;
proc contents data=lab out=c noprint; run;
data _null_; set c; put name= label=; run;
proc contents data=a out=c noprint; run;
data _null_; set c; put name= label=; run;
