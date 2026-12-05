/* PROC PRINCOMP under ODS GRAPHICS ON draws its default ScreePlot, so the
   steps run clean; PLOTS=NONE, NOPRINT and an ODS EXCLUDE of the graph draw
   nothing. Invented data: x = 1..4 against y = 2,1,4,3 (r = 0.6, eigenvalues
   1.6 and 0.4). */
options nocenter;
title;
data d;
input g x y @@;
datalines;
1 1 2 1 2 1 1 3 4 1 4 3
2 1 2 2 2 1 2 3 4 2 4 3
;
ods graphics on;
proc princomp data=d;
by g;
var x y;
run;
proc princomp data=d plots=none;
var x y;
run;
proc princomp data=d noprint out=scores;
var x y;
run;
ods exclude ScreePlot;
proc princomp data=d;
var x y;
run;
