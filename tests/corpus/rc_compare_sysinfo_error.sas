/* GH#68: &SYSINFO after a PROC COMPARE that ends in error. SAS 9.4 reads 32768
   (the error bit) after a missing data set, a VAR variable that is not in the
   base data set, or WITH without VAR; "ERROR: No matching variables were found
   in the comparison dataset" still leaves the mask (1024: the VAR variable is
   only in the base). It must never read 0 or keep the previous step's value.
   NOSYNTAXCHECK keeps the later steps running so the values can be printed;
   the errors still make the run exit 1. expect-rc: 1 */
options nosyntaxcheck;
data v1; x=1; y=2; z=3; run;
data v2; x=1; y=5; w=4; run;
proc compare base=v1 compare=v1 noprint; run;
proc compare base=nosuch compare=v1 noprint; run;
%let s_missing_base=&sysinfo;
proc compare base=v1 compare=nosuch noprint; run;
%let s_missing_comp=&sysinfo;
proc compare base=v1 compare=v2 noprint; var nosuch; run;
%let s_var_nosuch=&sysinfo;
proc compare base=v1 compare=v2 noprint; with y; run;
%let s_with_no_var=&sysinfo;
proc compare base=v1 compare=v2 noprint; var z; run;
%let s_no_matching=&sysinfo;
data _null_;
  put "missing_base &s_missing_base";
  put "missing_comp &s_missing_comp";
  put "var_nosuch &s_var_nosuch";
  put "with_no_var &s_with_no_var";
  put "no_matching &s_no_matching";
run;
