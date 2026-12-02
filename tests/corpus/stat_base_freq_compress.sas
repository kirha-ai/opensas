/* PROC FREQ COMPRESS begins the next one-way table on the page of the
   preceding one-way table (Base SAS 9.4 Procedures Guide: Statistical
   Procedures p. 78), so it has no procedure heading of its own. Real SAS 9.4
   prints "The FREQ Procedure" once for the first step and once per BY group
   for the second. opensas used to stop on COMPRESS. */
options nodate nonumber;
data d; input x g h @@; datalines;
1 0 0 2 0 1 3 0 0 4 0 1 5 1 0 6 1 1 7 1 0 8 1 1
;
run;
proc freq data=d compress; tables g h x / nocum; run;
proc freq data=d compress; by g; tables h x; run;
