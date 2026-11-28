/* STAT-ACECLUS-001: PROC ACECLUS on SASHELP.IRIS (public data, Example 27.1)
 * with P=.02, VAR, OUT= and OUTSTAT=. Expected listing = the SAS 9.4 reference
 * listing of the ACECLUS step (tests/STAT15.4-oracle/STAT-ACECLUS-001,
 * documented_feature; the downstream SGPLOT/FASTCLUS/FREQ steps belong to
 * other procedures). The data set NOTEs (150 x 9, 20 x 6) match the SAS log.
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
title 'Fisher (1936) Iris Data';
proc aceclus data=sashelp.iris out=ace p=.02 outstat=score;
var SepalLength SepalWidth PetalLength PetalWidth ;
run;
