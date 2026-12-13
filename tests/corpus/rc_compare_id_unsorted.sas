/* GAP-comparemore: PROC COMPARE steps that end in ERROR part-way.
   An ID merge that met an observation out of ID order pairs the rest one to
   one; the first pair whose ID values differ ends the step ("The ID variable
   values do not match ...") with 32768 added to the bits established up to
   there. OUT= then holds the rows written before the error when it is a new
   data set ("may be incomplete"); an existing data set is not replaced.
   Some but not all BY variables in the comparison data set, or a BY variable
   of conflicting types, ends the step with 16384 added to the variable-level
   bits and an empty OUT= with no variables. Values are those SAS 9.4
   reports. NOSYNTAXCHECK keeps the later steps running; the errors make the
   run exit 1. expect-rc: 1 */
options nosyntaxcheck;
%macro mk(ds, keys);
data &ds; length k 8; do k=&keys; v=k*10; output; end; run;
%mend;
%macro cmp(tag, bk, ck, id=id k);
%mk(_b, &bk) %mk(_c, &ck)
proc datasets lib=work nolist; delete _o; quit;
proc compare base=_b compare=_c out=_o outall noprint; &id; run;
%let s=&sysinfo;
%let e=%sysfunc(exist(_o));
data _null_; put "S &tag &s exists=&e"; run;
data _null_; set _o; put "R &tag " _type_ _obs_ k= v=; run;
%mend;
%cmp(late,   %str(1,3),       %str(2,1))
%cmp(mid,    %str(1,5,2,6,3), %str(1,2,3,5,6))
%cmp(afterx, %str(1,3,2,5),   %str(1,3,2,4))
%cmp(both1,  %str(3,1),       %str(3,2))
/* an existing OUT= is not replaced */
data _o; k=99; v=0; _type_='OLD'; _obs_=0; run;
proc compare base=_b compare=_c out=_o outall noprint; id k; run;
%let s=&sysinfo;
data _null_; put "S kept &s"; run;
data _null_; set _o; put "R kept " _type_ _obs_ k= v=; run;
/* BY variables: some missing from the comparison data set, conflicting types */
data b1(label='one'); input g h x y; datalines;
1 1 1 10
;
data c1(label='two'); input h x y z; datalines;
1 1 11 5
;
proc compare base=b1 compare=c1 out=o2 noprint; by g h; run;
%let s=&sysinfo;
%let e=%sysfunc(exist(o2));
data _null_; put "S partial &s exists=&e"; run;
data b3(label='one'); input g x; datalines;
1 1
;
data c3; input g $ x z; datalines;
1 1 3
;
proc compare base=b3 compare=c3 noprint; by g; run;
%let s=&sysinfo;
data _null_; put "S typeconflict &s"; run;
/* a base data set out of BY order still ends the step when the BY
   variables are missing from the comparison data set (&SYSINFO 0) */
data b6; input g x y; datalines;
2 1 10
1 2 20
;
data c6; input x y; datalines;
1 10
2 20
;
proc compare base=b6 compare=c6 noprint; by g; run;
%let s=&sysinfo;
data _null_; put "S unsortedby &s"; run;
