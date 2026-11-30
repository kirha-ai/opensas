/* expect-rc: 2
 * STAT-VARIOGRAM-001 boundary: two BY groups holding identical copies of
 * SASHELP.THICK (published SAS sample data) with the documented preliminary
 * analysis and ODS Graphics enabled. The BY lines, per-group Number of
 * Observations, Pairs Information and Pairwise Distance Intervals tables are
 * the SAS 9.4 reference listing below; the plots are not drawn
 * (STAT-VARIOGRAM-016), so the step ends with a visible D-009 gap.
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
title 'Spatial Correlation Analysis with PROC VARIOGRAM';
data _oracle_input; set sashelp.thick; do _oracle_by=1 to 2; output; end; run;
proc sort data=_oracle_input; by _oracle_by; run;
ods graphics on;
proc variogram data=_oracle_input plots=pairs(thr=30);
by _oracle_by;
compute novariogram nhc=20;
coordinates xc=East yc=North;
var Thick;
run;
ods graphics off;
