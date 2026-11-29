/* STAT-CALIS-003: multiple-group syntax against a SAS 9.4 reference run
 * (2026-11-29, invented data): three raw-data groups without labels (Data
 * Records columns, Box-corrected chi-square), GROUP statements with
 * MSTRUCT and no MODEL statement (the implicit model: no `Model 1.`
 * prefix, no Model column), and a global VAR with a group VAR of the same
 * variables, MSTRUCT without VAR= and GROUP NOBS= (N Obs Data / Used).
 * Expected listing = the reference listing; the probe run carried one
 * TITLE per step, whose line and following blank line are removed here
 * (the untitled page form is the Example 33.21 reference listing).
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
title;
data g1; input a b c @@; datalines;
1 2 3 2 4 1 3 3 5 4 6 2 5 5 6 6 8 4 7 6 9 8 9 7
;
data g2; input a b c @@; datalines;
2 1 4 3 5 2 1 2 2 5 4 6 4 7 3 6 6 8 8 5 5
;
data g3; input a b c @@; datalines;
3 3 1 1 4 2 4 2 5 6 7 3 2 5 4 7 8 8 5 3 6 9 6 7 8 9 9
;
proc calis;
var a b c;
group 1 / data=g1;
group 2 / data=g2;
group 3 / data=g3;
model 1 / groups=1 2 3;
mstruct var=a b c;
fitindex noindextype on(only)=[chisq df probchi] chicorrect=eqcovmat;
ods select ModelingInfo MSTRUCTVariables MSTRUCTCovInit Fit;
run;
proc calis;
group 1 / data=g1;
group 2 / data=g2;
mstruct var=a b c;
fitindex noindextype on(only)=[chisq df probchi];
ods select ModelingInfo MSTRUCTVariables MSTRUCTCovInit Fit;
run;
proc calis;
var a b;
group 1 / data=g1 nobs=30;
group 2 / data=g2;
var b a;
model 1 / groups=1,2;
mstruct;
fitindex noindextype on(only)=[chisq df probchi];
ods select ModelingInfo MSTRUCTVariables MSTRUCTCovInit Fit;
run;
