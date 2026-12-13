/* PROC REPORT and missing GROUP/ORDER values (SAS 9.4 runs, invented data).
   - Without MISSING an observation whose GROUP or ORDER variable is missing
     (blank character, numeric missing) is left out of the report and of its
     BREAK/RBREAK totals; a missing DISPLAY value is kept.
   - With MISSING the missing value is a level of its own, sorted first. */
data d;
  length grp $4;
  input grp $ val num;
  datalines;
a 1 1
a 2 .
. 3 2
b 1234 5
. 7 .
;
run;
proc report data=d nowd; column grp val; define grp / group; rbreak after / summarize; run;
proc report data=d nowd; column grp num val; define grp / group; define num / group; run;
proc report data=d nowd; column grp num val; define grp / order; define num / order; break after grp / summarize; rbreak after / summarize; run;
proc report data=d nowd; column grp num val; define grp / display; define num / order; run;
proc report data=d nowd; column grp val; define val / display; run;
proc report data=d nowd missing; column grp val; define grp / group; rbreak after / summarize; run;
proc report data=d nowd missing; column grp val; define grp / order; run;
proc report data=d nowd missing; column num val; define num / group; run;
proc report data=d nowd missing; column grp num val; define grp / group; define num / group; run;
