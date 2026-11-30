/* expect-rc: 1
 * STAT-GLMPOWER-001: invalid PROC GLMPOWER input stops the step with an
 * ERROR and no listing (SAS/STAT 15.4 verified the conditions; texts for
 * CLASS order and DATA= are the SAS ones): CLASS after MODEL, a missing
 * DATA= data set, a BY variable out of order, and an unknown variable.
 */
options nosyntaxcheck nodate nonumber nocenter linesize=160 pagesize=max;
title; footnote;
data ex;
input V $ E $ Y g;
datalines;
1 1 14 2
1 2 16 2
2 1 10 1
2 2 15 1
;
proc glmpower data=ex; model Y = V|E; class V E; power stddev=5 ntotal=60 power=.; run;
proc glmpower data=nosuch; class V E; model Y = V|E; power stddev=5 ntotal=60 power=.; run;
proc glmpower data=ex; by g; class V E; model Y = V|E; power stddev=5 ntotal=60 power=.; run;
proc glmpower data=ex; class V E; model Z = V|E; power stddev=5 ntotal=60 power=.; run;
