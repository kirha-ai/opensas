/* BUG-meansonesided: LCLM or UCLM requested ALONE is the ONE-SIDED limit
   mean -/+ t(1-alpha, n-1)*SE; both together (or CLM) are the two-sided
   mean -/+ t(1-alpha/2, n-1)*SE. The listing decides by the PROC statement's
   statistics, each OUTPUT statement by its own list. Values were measured on
   SAS 9.4 for x = 2 1 3 4 7 (n=5): lone LCLM 1.2051294, lone UCLM 5.5948706,
   both 0.5414748 / 6.2585252. STDERR, T, PROBT and the limits are missing
   unless VARDEF=DF (the standard deviation itself is still computed). */
data d; input g $ x; datalines;
a 2
a 1
a 3
b 4
b 7
;
run;
proc means data=d lclm; var x; run;
proc means data=d uclm; var x; run;
proc means data=d lclm uclm; var x; run;
proc means data=d clm lclm; var x; run;
proc means data=d lclm alpha=0.1; var x; run;
proc means data=d n mean uclm; class g; var x; run;
proc means data=d lclm; by g; var x; run;
proc means data=d lclm vardef=n; var x; run;
proc means data=d vardef=wdf std stderr t probt lclm uclm; var x; run;
proc means data=d vardef=n std stderr; var x; run;
proc means data=d noprint; var x;
  output out=o1 lclm=lo; output out=o2 uclm=hi; output out=o3 lclm=lo uclm=hi;
run;
proc means data=d noprint clm; var x; output out=o4 lclm=lo; run;
proc means data=d noprint alpha=0.2; var x; output out=o5 lclm=lo; run;
proc means data=d noprint; class g; var x; output out=o6 uclm=hi / autoname; run;
proc means data=d noprint vardef=n; var x; output out=o7 lclm=lo stderr=se std=sd; run;
proc print data=o1 noobs; run;
proc print data=o2 noobs; run;
proc print data=o3 noobs; run;
proc print data=o4 noobs; run;
proc print data=o5 noobs; run;
proc print data=o6 noobs; run;
proc print data=o7 noobs; run;
