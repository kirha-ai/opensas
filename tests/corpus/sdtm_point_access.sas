/* Read specific observations directly with POINT=. The point=/nobs= vars are
   temporary — SAS drops them from the output schema (BUG-setpointtemp), even
   when KEEP names them (STAT-KEEPEND-001, SAS 9.4 runs 2026-11-29: PICKED
   has 2 variables; the listing below is the SAS run of this exact program).
   `var i` on PICKED is an ERROR in SAS: stat_keepend001_point_print.sas. */
data src;
  input USUBJID $ AVAL;
  datalines;
01-001 100
01-002 200
01-003 300
01-004 400
;
run;
data picked;
  do i = 1, 4;
    set src point=i nobs=n;
    output;
  end;
  stop;
  keep i USUBJID AVAL;
run;
proc print data=picked; var USUBJID AVAL; run;
