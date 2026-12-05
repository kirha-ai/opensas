/* expect-rc: 0
 * PROC CLUSTER without an ID statement: OBn is the observation number in the
 * input data set, so it runs on through BY groups and keeps the numbers a
 * WHERE selection left (SAS 9.4 runs of invented data). */
options nodate nonumber nocenter linesize=160 pagesize=max;
title;
ods graphics off;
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
proc cluster data=two(where=(grp=2)) method=single; var a b c; run;
