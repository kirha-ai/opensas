/* STAT-DATASET-004: TYPE=COV and TYPE=CSSCP members written by PROC CORR
 * OUTP= with COV/CSSCP NOCORR and the TYPE= data set option (S154 p.10888).
 * Expected values from a SAS 9.4 run (PROC PRINT of the same members, here
 * written with PUT): NOCORR leaves no _TYPE_='CORR' rows,
 * COV = CSSCP/(n-1) (Definitional Formulas, p.10893), the member types are
 * COV and CSSCP, PROC SORT OUT= keeps the type and DATA step SET does not.
 * Invented data.
 */
options nodate nonumber nocenter linesize=120 pagesize=max;
title;
data sample;
 input x z y;
 datalines;
1 1 4
2 1 6
3 2 7
4 1 9
5 3 13
6 2 12
7 4 17
8 3 19
9 5 20
10 3 23
11 5 25
12 4 24
;
proc corr data=sample outp=c1(type=cov) cov nocorr noprint; var x z y; run;
proc corr data=sample outp=c2(type=csscp) csscp nocorr noprint; var x z y; run;
proc sort data=c2 out=c3; by _type_; run;
data c4; set c2; run;
data c5(type=csscp); set c4; run;
data _null_;
  file print;
  length m $4 ty $8;
  do m = 'c1', 'c2', 'c3', 'c4', 'c5';
    id = open(m); ty = attrc(id, 'TYPE'); n = attrn(id, 'NOBS'); rc = close(id);
    put m $4. ty $8. n 3.;
  end;
run;
data _null_;
  file print;
  set c1 c2;
  put _type_ $8. _name_ $4. (x z y) (12.4);
run;
