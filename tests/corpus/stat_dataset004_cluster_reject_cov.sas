/* expect-rc: 1
 * STAT-DATASET-004: PROC CLUSTER reads only TYPE=DISTANCE special data sets
 * (S154 p.10889, Table A.1). SAS 9.4 run on a TYPE=COV member: the step stops
 * with "ERROR: TYPE=ACE, CORR, COV, EST, FACTOR, SSCP, UCORR, or UCOV data
 * sets must be converted to TYPE=DISTANCE. ..." and the covariance rows are
 * never clustered as coordinates. Invented data.
 */
data c(type=cov);
  input _type_ $ _name_ $ x y;
  datalines;
COV x 2 1
COV y 1 3
MEAN . 0 0
N . 10 10
;
proc cluster data=c method=average; run;
