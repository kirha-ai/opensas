/* expect-rc: 2
   STAT-GENMOD-004 boundary: crossed CLASS effects (g*y) in the fitted model
   are not implemented. SAS 9.4 fits them (GLM parameterization; the
   interaction prints as y*g), but opensas must fail visibly (D-009 gap) and
   print no table. The other remaining forms (nested/bar effects, the ORDER=
   response option, keyword EVENT=/REF= values, EVENT=/REF= with DESCENDING,
   CLASS effects in the Normal model) are asserted by the STAT-GENMOD-004 Zig
   tests, because steps after the first gap are not executed. Invented data. */
options nocenter linesize=160;
title;
data t;
input y x g $;
datalines;
0 1.2 a
1 2.3 b
0 0.8 c
1 3.1 a
1 2.7 b
0 1.9 c
;
proc genmod data=t;
class g;
model x = g y g*y / dist=normal;
run;
