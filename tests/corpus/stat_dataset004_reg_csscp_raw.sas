/* expect-rc: 1
 * STAT-DATASET-004: TYPE=CSSCP is read only by CANDISC, DISCRIM and STEPDISC
 * (S154 p.10888). SAS 9.4 run: PROC REG on a TYPE=CSSCP member reads its rows
 * as raw observations (WARNING: The variable _NAME_ or _TYPE_ exists in a
 * data set that is not TYPE=CORR, COV, SSCP, etc.); expected listing from
 * that run. Invented data.
 */
options nodate nonumber nocenter linesize=120 pagesize=max;
ods graphics off;
data c2(type=csscp);
  input _type_ $ _name_ $ x z y;
  datalines;
CSSCP x 143 49 290.5
CSSCP z 49 23.6666666666667 103.833333333333
CSSCP y 290.5 103.833333333333 604.916666666667
MEAN . 6.5 2.83333333333333 14.9166666666667
STD . 3.60555127546399 1.46680440124617 7.41568771203482
N . 12 12 12
;
proc reg data=c2; model y=x z; run; quit;
