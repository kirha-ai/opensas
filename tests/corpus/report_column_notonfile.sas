/* PROC REPORT: a COLUMN name that is not in the input but is given a data set
   variable usage stops the step with "Variable ... is not on file" (SAS 9.4
   runs), here after DROP= on DATA= removed it. The captured diagnostic is
   pinned by a test in src/proc.zig. Failing step LAST. Invented data.
   expect-rc: 1 */
data items;
  length grp $4;
  input grp $ val status;
  datalines;
A 1 10
B 2 20
;
run;
proc report data=items nowd; column grp val; run;
proc report data=items(drop=status) nowd; column grp status val; define status / display; run;
