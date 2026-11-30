/* STAT-DATASET-004: a DATA step TYPE=DISTANCE lower-triangular matrix (S154
 * p.10889: CLUSTER ignores the upper triangle and the diagonal) clustered by
 * PROC CLUSTER; cluster history from a SAS 9.4 run. Invented data.
 */
ods graphics off;
options nodate nonumber nocenter linesize=120 pagesize=max;
data d2(type=distance);
  length city $8;
  input city $ a b c;
  datalines;
A 0 . .
B 3 0 .
C 4 5 0
;
proc cluster data=d2 method=average; id city; run;
