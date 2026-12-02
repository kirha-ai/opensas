/* UNIVARIATE table order, unweighted and under WEIGHT: Moments, BasicMeasures, Modes,
   BasicIntervals, TestsForLocation, LocationCounts, TestsForNormality, TrimmedMeans,
   WinsorizedMeans, RobustScale, Quantiles, ExtremeObs, ExtremeValues, MissingValues,
   Frequencies. Names and labels are the SAS 9.4M9 ODS TRACE records of this program. */
options nodate nonumber ls=120 ps=500;
data d; input x w @@; datalines;
1 1 2 2 3 1 4 1 5 3 6 1 7 1 8 2 . 1 3 1 9 2
;
run;
ods trace on;
title 'O1';
proc univariate data=d cibasic freq modes nextrval=2 loccount mu0=3 ciquantnormal ciquantdf normal trimmed=1 winsorized=1 robustscale round=1; var x; run;
title 'O2';
proc univariate data=d cibasic freq modes nextrval=2 loccount mu0=3; var x; weight w; run;
ods trace off;
