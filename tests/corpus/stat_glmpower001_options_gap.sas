/* expect-rc: 2
 * STAT-GLMPOWER-001: documented POWER statement options that take no number
 * list (EFFECTS=, OUTPUTORDER=, MTEST=, METHOD=, NFRACTIONAL, DEPENDENT,
 * MATRIX=) and FORMAT/LABEL statements inside the step are valid SAS
 * (S154 ch.55 Table 55.5): each is a visible D-009 gap (rc 2), never a user
 * error and never silently ignored. Invented data.
 */
options nosyntaxcheck nodate nonumber nocenter linesize=160 pagesize=max;
title; footnote;
data ex;
input V $ E $ Y;
datalines;
1 1 14
1 2 16
1 3 21
2 1 10
2 2 15
2 3 16
;
proc glmpower data=ex; class V E; model Y = V|E; power stddev=5 ntotal=60 power=. effects=(V); run;
proc glmpower data=ex; class V E; model Y = V|E; power stddev=5 ntotal=60 power=. outputorder=syntax; run;
proc glmpower data=ex; class V E; model Y = V|E; power stddev=5 ntotal=60 power=. nfractional; run;
proc glmpower data=ex; class V E; model Y = V|E; power dependent stddev=5 ntotal=60 power=.; run;
proc glmpower data=ex; class V E; model Y = V|E; power mtest=hlt stddev=5 ntotal=60 power=.; run;
proc glmpower data=ex; class V E; model Y = V|E; power method=exact stddev=5 ntotal=60 power=.; run;
proc glmpower data=ex; class V E; model Y = V|E; power matrix("m")=(1 0) stddev=5 ntotal=60 power=.; run;
proc glmpower data=ex; class V E; format V $3.; model Y = V|E; power stddev=5 ntotal=60 power=.; run;
proc glmpower data=ex; class V E; label Y='Height'; model Y = V|E; power stddev=5 ntotal=60 power=.; run;
