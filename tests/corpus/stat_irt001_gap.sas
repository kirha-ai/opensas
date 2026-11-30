/* expect-rc: 2
 * STAT-IRT-001: invented rows of the batched SAS 9.4 / STAT 15.4 probe
 * (2026-11-28). Parse, BY/FREQ/WEIGHT/missing selection and the level checks
 * complete (SAS lists group A: 8 read / 7 used, group B: 7 / 7), then the step
 * fails visibly (D-009 gap) and prints nothing: the marginal-likelihood fit
 * behind every later table belongs to STAT-IRT-002/-007/-008. The Modeling
 * and Item Information layouts are asserted in src/stat/irt_tests.zig.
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
proc irt data=d technique=none; by g; var i1-i4; run;
