/* expect-rc: 1
 * STAT-IRT-001: SAS 9.4 / STAT 15.4 (verified 2026-11-28 with these invented
 * rows): a second VAR statement is a user error ("You cannot specify the VAR
 * statement more than once.") and the step stops with no output.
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
proc irt data=d technique=none; var i1; var i2 i3; run;
