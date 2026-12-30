/* GH#123: dataset options on UNIVARIATE OUT= / OUTTABLE= were applied to the
   scratch copy after it had been cloned into the library. */
data d; set sashelp.class; run;
proc univariate data=d noprint;
  var height weight;
  output out=u1(rename=(m1=mean_x) drop=m2 label='My label') mean=m1 m2;
run;
proc contents data=u1; run;
proc print data=u1; run;

proc univariate data=d noprint outtable=u2(keep=_var_ _mean_ _std_); var height weight; run;
proc contents data=u2; run;
