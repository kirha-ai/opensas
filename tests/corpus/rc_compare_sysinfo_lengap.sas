/* GH#68: fail loud rather than publish a partial &SYSINFO. Bit 16 (a common
   variable differs in length) needs both lengths. opensas records a character
   variable's length only when it is known exactly; Z, read with a `$12.`
   informat here, has none recorded, so a length difference cannot be ruled
   out and the step stops with a visible gap (rc 2) and &SYSINFO = 32768
   instead of reporting 0. Naming the variables in a VAR statement is the
   sound way around: SAS reports no attribute bits there. expect-rc: 2 */
data a; input y $ z $12. x; datalines;
q r 1
;
run;
data b; set a; run;
proc compare base=a compare=b noprint; var y z x; run;
%let s_var=&sysinfo;
proc compare base=a compare=b noprint; run;
%let s_gap=&sysinfo;
data _null_;
  put "with VAR &s_var";
  put "without VAR &s_gap";
run;
