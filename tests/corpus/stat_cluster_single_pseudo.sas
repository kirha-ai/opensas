/* expect-rc: 1
 * PROC CLUSTER METHOD=SINGLE on distances ignores PSEUDO with a warning: the
 * history has no pseudo F or t-squared columns (SAS 9.4 run, invented data). */
options nodate nonumber nocenter linesize=160 pagesize=max;
title;
ods graphics off;
data base(type=distance);
  length name $4;
  input name $ ant bee cat;
  datalines;
ant 0 . .
bee 4 0 .
cat 5 1 0
;
proc cluster data=base method=single pseudo; id name; run;
