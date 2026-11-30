/* STAT-DATASET-004: PROC DISTANCE METHOD=EUCLID OUT= is a TYPE=DISTANCE
 * member (S154 p.10889, Table A.2) holding the lower-triangular matrix
 * (default SHAPE=TRIANGLE). Hand mathematics: points (0,0), (3,0), (0,4) give
 * d12=3, d13=4, d23=5 and a zero diagonal; upper triangle missing. CLUSTER
 * reads it as a distance matrix (p.10889). Invented data.
 */
options nodate nonumber nocenter linesize=120 pagesize=max;
data pts;
  input u v;
  datalines;
0 0
3 0
0 4
;
proc distance data=pts out=d method=euclid; var interval(u v); run;
title;
data _null_;
  file print;
  length ty $8;
  id = open('d'); ty = attrc(id, 'TYPE'); n = attrn(id, 'NOBS'); nv = attrn(id, 'NVARS'); rc = close(id);
  put ty $8. n 3. nv 3.;
run;
data _null_;
  file print;
  set d;
  put (Dist1-Dist3) (6.1);
run;
proc cluster data=d method=single noprint outtree=_null_; run;
