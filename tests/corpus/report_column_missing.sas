/* PROC REPORT: a COLUMN name that is not in the input data set is never
   dropped. With no usage it is a numeric column that prints missing (SAS 9.4
   runs) - also after DATA= data set options removed or renamed the variable.
   It does not keep an all-analysis report from collapsing to one row, and it
   prints missing on group rows and summary lines. `item=alias` is one column.
   Invented data. */
data items;
  length grp $4;
  input grp $ val status;
  datalines;
A 1 10
A 2 20
B 3 30
;
run;
proc report data=items nowd; column grp nosuch val; run;
proc report data=items(drop=status) nowd; column grp status val; run;
proc report data=items(rename=(val=v2)) nowd; column grp val; run;
proc report data=items nowd; column val nosuch status; run;
proc report data=items nowd; column grp nosuch val; define nosuch / 'Lab'; run;
proc report data=items nowd; column grp nosuch val; define grp / group; run;
proc report data=items nowd;
  column grp val nosuch;
  define grp / order;
  break after grp / summarize;
  rbreak after / summarize;
run;
proc report data=items nowd; column grp val=status; run;
