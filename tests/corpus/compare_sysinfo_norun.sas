/* GAP-comparemore: &SYSINFO around a PROC COMPARE step that has no RUN
   statement. The next step's DATA / PROC statement ends the comparison, but
   macro text in that statement (and in the rest of the step) is resolved
   before the comparison runs: it reads 0 there, as it does in SAS 9.4. With
   RUN the next step's first statement still sees the comparison's mask, and
   later statements of that step read 0. */
data a; x=1; y=2; run;
data b; x=1; y=3; run;
data c; x=1; y=2; z=1; run;
proc compare base=a compare=b noprint;
data s1_&sysinfo; x=1; run;
proc compare base=a compare=b noprint; run;
data s2_&sysinfo; x=1; run;
proc compare base=a compare=b noprint; run;
data s3_&sysinfo; put "S s3 &sysinfo"; run;
proc compare base=a compare=b noprint; run;
proc compare base=a compare=c noprint;
data s6_&sysinfo; x=1; run;
proc compare base=a compare=b noprint; run;
proc compare base=a compare=c noprint;
data _null_; put "S s7 &sysinfo"; run;
proc compare base=a compare=b noprint; run;
proc compare base=a compare=c noprint;
%let s8=&sysinfo;
run;
%let s8b=&sysinfo;
data _null_; put "S s8 &s8 &s8b"; run;
proc compare base=a compare=b noprint;
data _null_; set a(where=(x ne &sysinfo)); put "S s9 " x=; run;
proc sql noprint; select memname into :dsl separated by ' ' from dictionary.tables where libname='WORK' and memname like 'S%'; quit;
data _null_; put "S tables &dsl"; run;
