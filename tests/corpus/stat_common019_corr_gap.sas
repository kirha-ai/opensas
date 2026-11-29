/* expect-rc: 1
 * STAT-COMMON-019: a TYPE=CORR member is not dissimilarity input to PROC
 * CLUSTER (p.2489); without a TYPE= data set option the member type decides,
 * so it must fail visibly, never be clustered as coordinates or as distances.
 * STAT-DATASET-004: SAS 9.4 run of this program stops with "ERROR: TYPE=ACE,
 * CORR, COV, EST, FACTOR, SSCP, UCORR, or UCOV data sets must be converted to
 * TYPE=DISTANCE. ..." (a user error, rc 1). Invented correlation matrix.
 */
options nodate nonumber nocenter;
title; footnote;
data c(type=corr);
   input _type_ $ _name_ $ a b c;
   datalines;
CORR a 1.0 0.5 0.2
CORR b 0.5 1.0 0.3
CORR c 0.2 0.3 1.0
;
run;
proc cluster data=c method=single;
   var a b c;
run;
