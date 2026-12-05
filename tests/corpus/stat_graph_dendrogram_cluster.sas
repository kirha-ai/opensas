/* expect-rc: 0
 * Default dendrogram of PROC CLUSTER under ODS GRAPHICS ON: six invented
 * points on a line, as a TYPE=DISTANCE data set. SAS 9.4 drew the leaves,
 * lowest first, in the order a b e c f d; METHOD=AVERAGE and WARD name their
 * axes after the height drawn; without ID the leaves are the observation
 * numbers, through BY groups; NOPRINT and PLOTS=NONE draw nothing. */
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
proc cluster data=line method=average; id name; run;
proc cluster data=line method=ward; id name; var a b c d e f; run;
data base(type=distance);
  input a b c;
  datalines;
0 . .
4 0 .
5 1 0
;
data two; set base(in=first) base; grp = ifn(first, 1, 2); run;
data two(type=distance); set two; run;
proc cluster data=two method=single; by grp; var a b c; run;
proc cluster data=base method=single noprint; run;
proc cluster data=base method=single plots=none; run;
