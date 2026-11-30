/* expect-rc: 0
 * STAT-VARCLUS-001 acceptance program: the PROC VARCLUS step of the ticket's
 * original on the public SASHELP.IRIS sample, MAXCLUSTERS=2 with OUTSTAT=.
 * Expected listing: SAS 9.4 / SAS/STAT 15.4 output of this step. The
 * original's trailing PROC PRINT is left out: its column spacing belongs to
 * STAT-PRINT-001 (OUTSTAT= rows are checked in stat_varclus001_outstat).
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
title;
proc varclus data=sashelp.iris maxclusters=2 outstat=structure;
var SepalLength SepalWidth PetalLength PetalWidth;
run;
