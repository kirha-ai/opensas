/* GAP-comparemore: a data set out of BY order ends PROC COMPARE in ERROR, OUT=
   is not replaced and SAS 9.4 reads &SYSINFO 0 (not the 32768 of other
   errors), even when a value had already compared unequal. The base data set is
   checked to its end, the comparison data set as far as it is read.
   NOSYNTAXCHECK keeps the later steps running so the values can be printed;
   the errors still make the run exit 1. expect-rc: 1 */
options nosyntaxcheck;
data u; input x y @@; datalines;
1 10 3 30 2 20
;
data s; input x y @@; datalines;
1 11 2 20 3 30
;
data v; input x y @@; datalines;
3 30 1 10 5 50
;
data w; input x y @@; datalines;
5 50
;
data keep; k=1; run;
proc compare base=u compare=s out=keep outall noprint; by x; run;
%let s_base=&sysinfo;
proc compare base=s compare=u out=keep outall noprint; by x; run;
%let s_comp=&sysinfo;
proc compare base=w compare=v noprint; by x; run;
%let s_comp_passed_over=&sysinfo;
data _null_;
  put "base &s_base";
  put "comp &s_comp";
  put "comp_passed_over &s_comp_passed_over";
run;
data _null_; set keep; put k=; run;
