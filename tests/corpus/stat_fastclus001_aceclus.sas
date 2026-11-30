/* STAT-FASTCLUS-001: PROC FASTCLUS on the PROC ACECLUS canonical variables
 * of SASHELP.IRIS (Fisher 1936, public data): a case where the Sarle p* is 1
 * although two dimensions exceed the p-dimensional cube edge, and relative
 * seed changes below 0.01 (5 decimals). Taken from the STAT-ACECLUS-001
 * documented example without its SGPLOT and PROC FREQ steps; the expected
 * listing is the SAS 9.4 reference output of those pages (blank lines follow
 * the opensas listing convention).
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
title 'Fisher (1936) Iris Data';
proc aceclus data=sashelp.iris out=ace p=.02 outstat=score;
var SepalLength SepalWidth PetalLength PetalWidth ;
run;
proc fastclus data=ace maxc=3 maxiter=10 conv=0 out=clus;
var can:;
run;
