/* expect-rc: 1
 * STAT-IRT-001: SAS 9.4 / STAT 15.4 (verified 2026-11-28): when every item is
 * missing in every observation the step stops with "No valid observations due
 * either to missing values in the response, frequency, weight or group
 * variable, or to invalid frequency or weight values." and prints nothing.
 */
options nodate nonumber nocenter;
title; footnote;
data d;
input g $ f w i1 i2 i3 i4 c $;
datalines;
A 1 1 0 1 1 1 x
A 2 1 1 0 1 2 y
A 1 0 1 1 0 3 x
A 0 1 0 0 1 1 y
A . 2 1 1 1 2 x
A 2.5 1 0 1 0 3 y
A 1 . 1 0 0 1 x
A 1 1 . . . . y
B 1 1 1 1 1 3 x
B 1 1 0 0 0 1 y
B 1 2 1 0 1 2 x
B 1 1 0 1 . 2 y
B 1 1 1 1 0 3 x
B 1 1 0 0 1 1 y
B 1 1 1 0 0 2 x
;
run;
data m; set d; i1=.; i2=.; i3=.; run;
proc irt data=m; var i1-i3; run;
