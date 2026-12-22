/* expect-rc: 1
 * GAP-graphodsoutput: ODS OUTPUT data sets of the CLUSTER and VARCLUS graphs. CLUSTER
 * Dendrogram= (the children of each join in history order, then the root; Name and Parent
 * as long as the ID variable, at least 8; observation numbers without ID; the Height label
 * names the method; BY variables first; a repeated NODEID value draws no dendrogram and
 * still creates the data set) and PsfAndPsTSqPlot= (the generations with a pseudo F).
 * VARCLUS Dendrogram= (the clusters that are split in split order, then the final clusters
 * with several variables, then the variables in VAR order; split k names its two clusters
 * Clus2k and Clus2k+1; a variable alone in its cluster hangs from the cluster that was
 * split; a label names the variable). Column names, types, lengths, formats, labels and
 * data set labels from PROC CONTENTS, values at BEST16. Invented data. Expected rows: SAS
 * 9.4 / SAS/STAT 15.4 listing of this exact program (the GPATH= statement only lets a batch
 * SAS session write its images).
 */
title;
options nodate nonumber nocenter linesize=200 pagesize=max;
%macro meta(ds);
proc contents data=&ds out=_c(keep=varnum name type length format formatl formatd label memlabel) noprint; run;
proc sort data=_c; by varnum; run;
proc print data=_c noobs; var memlabel name type length format formatl formatd label; run;
proc print data=&ds; format _numeric_ best16.; run;
%mend;
ods listing gpath="%sysfunc(pathname(work))";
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
ods output Dendrogram=cd1 PsfAndPsTSqPlot=cp1;
proc cluster data=line method=average pseudo; id name; run;
%meta(cd1)
%meta(cp1)
data two(type=distance);
  length who $20;
  input grp who $ d1-d5;
  datalines;
1 north-station 0 . . . .
1 south-station 4 0 . . .
1 east-station 9 6 0 . .
1 west-station 12 11 3 0 .
1 mid-station 5 2 7 8 0
2 north-station 0 . . . .
2 south-station 7 0 . . .
2 east-station 2 9 0 . .
2 west-station 8 1 6 0 .
2 mid-station 13 12 10 14 0
;
ods output Dendrogram=cd2 PsfAndPsTSqPlot=cp2;
proc cluster data=two method=ward pseudo; by grp; id who; var d1-d5; run;
%meta(cd2)
%meta(cp2)
data twelve(type=distance);
  array px[12] _temporary_ (1 4 9 2 14 20 22 31 30 8 40 41);
  array py[12] _temporary_ (2 1 7 9 3 12 5 6 15 18 2 11);
  array d[12] d1-d12;
  do i = 1 to 12;
    do j = 1 to 12; d[j] = sqrt((px[i] - px[j])**2 + (py[i] - py[j])**2); end;
    output;
  end;
  drop i j;
run;
ods output Dendrogram=cd3 PsfAndPsTSqPlot=cp3;
proc cluster data=twelve method=centroid pseudo; var d1-d12; run;
%meta(cd3)
%meta(cp3)
ods output Dendrogram=cd4;
proc cluster data=two(where=(grp=2)) method=single; id who; var d1-d5; run;
%meta(cd4)
data dup(type=distance); set line; if name in ('b', 'e') then name = 'z'; run;
ods output Dendrogram=cd5;
proc cluster data=dup method=average; id name; run;
%meta(cd5)
data v;
  do i = 1 to 40;
    a = mod(i*7, 11) + i/5; b = a + mod(i*3, 5); c = mod(i*5, 13) - i/7; d = c*2 + mod(i, 4);
    e = mod(i*11, 17); f = e - a/3 + mod(i,3); h = mod(i*13, 19) + mod(i, 5); k = mod(i*17, 23) - c;
    g = (i > 20);
    output;
  end;
  label b = 'Second variable with a fairly long label text' k = 'Kay';
run;
ods output Dendrogram=vd1;
proc varclus data=v maxclusters=5; var a b c d e f h k; run;
%meta(vd1)
ods output Dendrogram=vd2;
proc varclus data=v maxclusters=6; var k h f e d c b a; by g; run;
%meta(vd2)
ods output Dendrogram=vd3;
proc varclus data=v maxclusters=7; var a c e f h k d; run;
%meta(vd3)
