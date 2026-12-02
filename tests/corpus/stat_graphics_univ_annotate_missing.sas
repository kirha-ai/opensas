/* expect-rc: 1
 * FEAT-base-stat-graphics: an ANNOTATE= data set that does not exist stops
 * the step, with or without a graph (SAS 9.4M9: "ERROR: File
 * WORK.NOSUCH.DATA does not exist." and no output). Invented data. */
options nodate nonumber;
data d; do x=1 to 12; output; end; run;
proc univariate data=d annotate=nosuch; var x; run;
