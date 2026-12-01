/* PROC UNIVARIATE option diagnostics under WEIGHT and VARDEF other than DF.
   The log below is the real SAS 9.4 log for these five steps, in order.
   Student's t needs VARDEF=DF: SAS drops that row (steps 2 and 5 keep the
   sign and signed-rank rows) and, with a WEIGHT statement, prints no Tests
   for Location table at all (step 3). opensas used to write one generic
   warning and a Student's t row of missing values. */
options nodate nonumber;
data d; input x w @@; datalines;
1 1 2 2 3 1 4 1 5 3 6 1 7 1 8 2
;
run;
ods select TestsForLocation;
proc univariate data=d robustscale pctldef=3 trimmed=1 loccount ciquantdf normal; var x; weight w; run;
ods select TestsForLocation TrimmedMeans WinsorizedMeans;
proc univariate data=d vardef=n trimmed=1 winsorized=1 cibasic ciquantnormal; var x; run;
ods exclude BasicMeasures Quantiles ExtremeObs;
proc univariate data=d vardef=wdf cibasic mu0=2; var x; weight w; run;
proc univariate data=d noprint pctldef=3 loccount; var x; weight w; output out=o mean=m; run;
ods select TestsForLocation;
proc univariate data=d vardef=wgt; var x; run;
