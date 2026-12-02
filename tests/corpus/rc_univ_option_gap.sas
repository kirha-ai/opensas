/* GAP-gapsexitingone §5b re-verdict — ANNOTATE= is a documented SAS 9.4 PROC
   UNIVARIATE option (Statistical Procedures, PROC UNIVARIATE Statement
   dictionary, printed pp. 300-306). It is accepted where SAS leaves it
   unused; on a traditional graph (ODS Graphics off, GOUT=) SAS draws the
   annotation and opensas does not — an opensas gap, exit 2. Typo twin:
   rc_univ_option_typo.sas. expect-rc: 2 */
data h;
  input x @@;
  datalines;
1 2 3 4 5 6
;
run;
ods graphics off;
proc univariate data=h annotate=h gout=work.c noprint;
  var x;
  histogram x;
run;
