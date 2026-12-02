/* BUG-emptycols: a 0-row dataset must keep its columns (SAS defines the output
   schema at compile time). PROC SORT + BY and a downstream SET..BY run clean on
   the empty dataset instead of erroring, and PROC CONTENTS lists both columns.
   PROC PRINT of a 0-row data set prints nothing (real SAS 9.4 M9: only the log
   NOTE "No observations in data set WORK.E."). */
data e;
  input k v $;
  if 0;
  datalines;
;
run;
proc print data=e; run;
proc sort data=e out=s; by k; run;
data _null_;
  set s;
  by k;
  put "row " k= v=;
run;
proc print data=s; run;
proc contents data=s out=cols(keep=name varnum) noprint; run;
proc sort data=cols; by varnum; run;
proc print data=cols noobs; var name; run;
