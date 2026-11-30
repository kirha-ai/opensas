/* STAT-GLMPOWER-001: exemplary-data rules verified against SAS/STAT 15.4
 * (expected listing = real SAS output of this program, invented data):
 * observations with a missing CLASS/MODEL/WEIGHT value or a zero, negative or
 * missing weight are omitted (NOTE), repeated profiles pool by weight, N is
 * rounded down to a multiple of the summed weights (Nominal/Actual rows),
 * ORDER=DATA with CONTRAST rows, an empty data set, explicit ALPHA=, the
 * last of two BY statements, an inestimable contrast, zero error DF, and a
 * step without POWER (no output). WARNINGs alone keep rc 0 (D-009).
 */
options nosyntaxcheck nodate nonumber nocenter linesize=160 pagesize=max;
title; footnote;
data ex;
input V $ E $ Y W;
datalines;
1 1 14 1
1 2 16 2
1 3 21 2
2 1 10 1
2 2 15 2
2 3 16 2
;
/* Q1 duplicate cell rows + missing Y row + zero weight + negative weight + missing weight + missing class */
data q1;
input V $ E $ Y W;
datalines;
1 1 14 1
1 1 20 3
1 2 16 2
1 3 21 2
2 1 10 1
2 2 15 2
2 3 16 2
2 3 . 2
2 3 99 0
2 2 99 -1
2 1 99 .
. 1 99 1
;
proc glmpower data=q1;
class V E;
model Y = V|E;
weight W;
power stddev=5 ntotal=60 power=.;
run;
/* Q2 ORDER=DATA and contrast */
data q2;
input V $ E $ Y;
datalines;
2 3 16
2 1 10
2 2 15
1 3 21
1 1 14
1 2 16
;
proc glmpower data=q2 order=data;
class V E;
model Y = V|E;
contrast 'c1' E 1 0 -1;
contrast 'c2' E 1 -1, E 0 1 -1;
power stddev=5 ntotal=60 power=.;
run;
/* Q3 empty data set */
data q3; set ex; stop; run;
proc glmpower data=q3;
class V E;
model Y = V|E;
power stddev=5 ntotal=60 power=.;
run;
/* Q4 ntotal not multiple of total weight 10, alpha */
proc glmpower data=ex;
class V E;
model Y = V|E;
weight W;
power stddev=5 ntotal=57 alpha=0.1 power=.;
run;
/* Q6 two BY statements, last used; numeric class levels 10 vs 2 order */
data q6; input V E Y g h; datalines;
10 1 14 1 1
10 2 16 1 1
2 1 10 1 1
2 2 15 1 1
10 1 14 2 1
10 2 16 2 1
2 1 11 2 1
2 2 15 2 1
;
proc glmpower data=q6;
by g;
by h;
class V E;
model Y = V|E;
contrast 'v' V 1 -1;
power stddev=3 ntotal=40 power=.;
run;
/* Q7 one-way with nonestimable contrast, ntotal too small */
proc glmpower data=ex;
class E;
model Y = E;
contrast 'bad' E 1 0 0;
power stddev=5 ntotal=30 power=.;
run;
proc glmpower data=ex;
class V E;
model Y = V|E;
power stddev=5 ntotal=6 power=.;
run;
proc glmpower data=ex;
class V E;
model Y = V|E;
run;
