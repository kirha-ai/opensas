/* STAT-VARIOGRAM-001: the documented empirical semivariogram steps on the
 * coal seam data with the output data set (OUTV=, STAT-VARIOGRAM-014) and
 * the ODS Graphics plots (STAT-VARIOGRAM-016) omitted; expected output is the
 * SAS 9.4 reference listing of the same steps (CL ROBUST, then the plain
 * classical semivariogram). Data: SASHELP.THICK (published SAS sample data).
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
title 'Spatial Correlation Analysis with PROC VARIOGRAM';
proc variogram data=sashelp.thick;
compute lagd=7 maxlag=10 cl robust;
coordinates xc=East yc=North;
var Thick;
run;
proc variogram data=sashelp.thick;
compute lagd=7 maxlag=10;
coordinates xc=East yc=North;
var Thick;
run;
