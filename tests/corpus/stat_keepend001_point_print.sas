/* STAT-KEEPEND-001: a POINT= variable named in KEEP is not written, so a
   later PROC PRINT VAR naming it fails. SAS 9.4 run of this program
   (2026-11-29): PICKED has 2 observations and 2 variables; PROC PRINT stops
   with "ERROR: Variable I not found." and prints nothing. The values read
   through POINT= are compared in sdtm_point_access.sas.
   Invented data.
   expect-rc: 1 */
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
proc print data=picked; var i USUBJID AVAL; run;
