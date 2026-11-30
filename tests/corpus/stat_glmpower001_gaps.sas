/* expect-rc: 2
 * STAT-GLMPOWER-001: valid PROC GLMPOWER requests outside the verified scope
 * fail visibly (D-009): the PLOT graph (tables still print, then the gap),
 * non-saturated or continuous models (STAT-GLMPOWER-002/003), solving for
 * NTOTAL=, several POWER statements, MANOVA/REPEATED, DOLIST TO/BY lists,
 * CONTRAST options, ORDER=FREQ and fractional weights.
 */
options nosyntaxcheck nodate nonumber nocenter linesize=160 pagesize=max;
title; footnote;
data ex;
input V $ E $ Y W X;
datalines;
1 1 14 1 1
1 2 16 2 2
1 3 21 2 3
2 1 10 1 4
2 2 15 2 5
2 3 16 2 6
;
proc glmpower data=ex; class V E; model Y = V|E; power stddev=5 ntotal=60 power=.; plot x=n min=30 max=90; run;
proc glmpower data=ex; class V E; model Y = V E; power stddev=5 ntotal=60 power=.; run;
proc glmpower data=ex; class V; model Y = V X; power stddev=5 ntotal=60 power=.; run;
proc glmpower data=ex; class V E; model Y = V|E; power stddev=5 ntotal=. power=0.9; run;
proc glmpower data=ex; class V E; model Y = V|E; power stddev=5 ntotal=60 power=.; power stddev=6 ntotal=60 power=.; run;
proc glmpower data=ex; class V E; model Y W = V|E; manova "M" M=(1 -1); power stddev=5 ntotal=60 power=.; run;
proc glmpower data=ex; class V E; model Y = V|E; power stddev=4 to 6 by 1 ntotal=60 power=.; run;
proc glmpower data=ex; class V E; model Y = V|E; contrast 'c' E 1 0 -1 / singular=0; power stddev=5 ntotal=60 power=.; run;
proc glmpower data=ex order=freq; class V E; model Y = V|E; power stddev=5 ntotal=60 power=.; run;
data fr; set ex; W = W + 0.5; run;
proc glmpower data=fr; class V E; model Y = V|E; weight W; power stddev=5 ntotal=60 power=.; run;
