/* STAT-DATASET-001: TYPE= on an INPUT data set is the per-step override
 * (S154 p.10880). A procedure outside S154 Table A.1 reads the rows as
 * ordinary data (SAS 9.4 run: PROC MEANS DATA=raw(TYPE=CORR) gives N 6,
 * mean 3.5); OPEN('raw(type=cov)') reports COV through ATTRC while the
 * member itself stays an ordinary set. Invented data.
 */
data raw; input x y @@; datalines;
1 2 2 3 3 5 4 4 5 7 6 6
;
proc means data=raw(type=corr) n mean; var x; run;
data _null_;
  file print;
  d = open('raw(type=cov)'); t = attrc(d, 'TYPE'); n = attrn(d, 'NOBS'); rc = close(d);
  d2 = open('raw'); t2 = coalescec(attrc(d2, 'TYPE'), '(blank)'); rc = close(d2);
  put 'override=' t 'nobs=' n 'member=' t2;
run;
