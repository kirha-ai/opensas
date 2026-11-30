/* expect-rc: 2
 * STAT-VARIOGRAM-001 boundary: the documented preliminary analysis
 * (NOVARIOGRAM NHC=20, PLOTS=PAIRS(THR=30)) with ODS Graphics enabled.
 * opensas prints the complete Number of Observations, Pairs Information
 * (threshold rows appear only when the pairs plot is drawn) and Pairwise
 * Distance Intervals tables - the SAS 9.4 reference listing below - but does
 * not draw the plots (STAT-VARIOGRAM-016), so the step ends with a visible
 * D-009 gap. Data: SASHELP.THICK (published SAS sample data).
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
title 'Spatial Correlation Analysis with PROC VARIOGRAM';
ods graphics on;
proc variogram data=sashelp.thick plots=pairs(thr=30);
compute novariogram nhc=20;
coordinates xc=East yc=North;
var Thick;
run;
ods graphics off;
