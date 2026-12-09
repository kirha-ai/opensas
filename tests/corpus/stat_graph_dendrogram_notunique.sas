/* expect-rc: 1
 * PROC CLUSTER: an ID value that occurs twice, or that is the name of a
 * cluster (CL1, CL2, ...), makes SAS 9.4 warn and leave the dendrogram empty. */
options nodate nonumber nocenter linesize=160 pagesize=max;
title;
ods graphics on;
data base(type=distance);
  length name $4;
  input name $ ant bee cat;
  datalines;
same 0 . .
same 4 0 .
cat 5 1 0
;
proc cluster data=base method=single; id name; run;
