/* STAT-SPP-001: the Getting Started descriptive step of PROC SPP on
 * SASHELP.BEI (S154 ch.114, physical pp.9384-9385, Figures 114.1-114.3),
 * plain and with two identical BY groups. This is the step of
 * tests/STAT15.4-oracle/STAT-SPP-001 documented_feature.sas and
 * statement_by.sas with only PLOTS(EQUATE)=(TRENDS OBSERVATIONS) and ODS
 * GRAPHICS ON omitted (plots: STAT-SPP-014); the expected .txt is the
 * corresponding part of those SAS 9.4 reference listings, unchanged.
 * Hand check: 3604 trees in 500000 square units, intensity 0.007208; 100
 * quadrats, expected 36.04, dispersion index 3288.95/99 = 33.222.
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
title; footnote;
ods graphics off;
proc spp data=sashelp.bei;
process trees = (x, y /area=(0,0,1000,500) Event=Trees);
trend grad = field(x,y, gradient);
trend elev = field(x,y, elevation);
run;
data _oracle_input; set sashelp.bei; do _oracle_by=1 to 2; output; end; run;
proc sort data=_oracle_input; by _oracle_by; run;
proc spp data=_oracle_input;
by _oracle_by;
process trees = (x, y /area=(0,0,1000,500) Event=Trees);
trend grad = field(x,y, gradient);
trend elev = field(x,y, elevation);
run;
