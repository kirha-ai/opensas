/* expect-rc: 1
 * Default PsfAndPsTSqPlot of PROC CLUSTER under ODS GRAPHICS ON with PSEUDO
 * (invented points on a line as TYPE=DISTANCE data). The plotted numbers match
 * the data SAS 9.4 wrote with ODS OUTPUT PsfAndPsTSqPlot: only generations
 * with a pseudo F, drawn before the Dendrogram. METHOD=SINGLE, NOPRINT,
 * PLOTS=NONE and a step without PSEUDO draw none. A history without any pseudo
 * F gets SAS's warning, here in the first BY group only. */
options nodate nonumber nocenter linesize=160 pagesize=max;
title;
ods graphics on;
data line(type=distance);
  length name $1;
  input name $ a b c d e f;
  datalines;
a 0 . . . . .
b 10 0 . . . .
c 30 20 0 . . .
d 100 90 70 0 . .
e 11 1 19 89 0 .
f 33 23 3 67 22 0
;
proc cluster data=line method=average pseudo; id name; run;
data two(type=distance);
  input grp d1 d2 d3;
  datalines;
1 0 . .
1 0 0 .
1 10 10 0
2 0 . .
2 4 0 .
2 5 1 0
;
proc cluster data=two method=average pseudo; by grp; var d1-d3; run;
proc cluster data=line method=single pseudo; id name; run;
proc cluster data=line method=ward pseudo noprint; id name; run;
proc cluster data=line method=ward pseudo plots=none; id name; run;
proc cluster data=line method=centroid; id name; run;
