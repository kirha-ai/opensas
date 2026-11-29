/* STAT-CALIS-003: multiple-group analysis, SAS/STAT 15.4 Example 33.21
 * (published sample data, Testing Equality of Two Covariance Matrices),
 * first PROC CALIS step: two GROUP statements with DATA=/NOBS=/LABEL=,
 * MODEL 1 / GROUPS=1,2 fitting a saturated MSTRUCT model, FITINDEX
 * NOINDEXTYPE ON(ONLY)=[CHISQ DF PROBCHI] CHICORRECT=EQCOVMAT, ODS SELECT of
 * the four tables. Expected listing = the SAS 9.4 reference listing.
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
title; footnote;
data expert(type=cov);
length _name_ $32 _type_ $8;
infile datalines truncover;
input _type_ $ _name_ $ high medium low;
datalines;
COV high 5.88 . .
COV medium 2.88 7.16 .
COV low 3.12 4.44 8.14
;
data novice(type=cov);
input _type_ $ _name_ $ high medium low;
datalines;
COV high 6.42 . .
COV medium 1.24 8.25 .
COV low 4.26 2.75 7.99
;
proc calis;
group 1 / data=expert nobs=20 label="Expert";
group 2 / data=novice nobs=18 label="Novice";
model 1 / groups=1,2;
mstruct
var=high medium low;
fitindex NoIndexType On(only)=[chisq df probchi]
chicorrect=eqcovmat;
ods select ModelingInfo MSTRUCTVariables MSTRUCTCovInit Fit;
run;
