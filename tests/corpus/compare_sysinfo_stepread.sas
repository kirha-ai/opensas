/* GAP-comparemore: where &SYSINFO resets. SAS 9.4 reads the PROC COMPARE mask
   up to the end of the next step's first statement and 0 after it, in macro
   statements too. Every line below is what SAS 9.4 writes for this program;
   the data sets _o4096 and _p4096 carry the mask seen by the DATA statement. */
%global midstep inside symputx;
data a; x=1; y=1; run;
data b; x=2; y=1; run;
%macro c; proc compare base=a compare=b noprint; run; %mend;
%c
data _null_ ; v="&sysinfo"; w=symget('sysinfo'); put "S d1 " v= w=; run;
%c
data _o&sysinfo; z=&sysinfo; put "S d3 " z=; run;
%c
data
  _p&sysinfo; z=1; run;
%c
data _null_ /* ; &sysinfo */
  ;
%let k=&sysinfo;
put "S d5 &k"; run;
%c
%let k=&sysinfo;
data _null_; put "S d6 &k &sysinfo"; run;
%c
title "T &sysinfo";
%let global=&sysinfo;
options ls=120;
%let options=&sysinfo;
%c
proc sql; create table s as select &sysinfo as v from a; quit;
data _null_; set s; put "S sql " v=; run;
%c
data;
 v=&sysinfo; put "S bare " v=; run;
%c
%macro m;
data _null_; v=&sysinfo; put "S inmacro " v=; run;
%mend;
%m
%c
data _null_;
%let midstep=&sysinfo;
run;
%c
%let first=&sysinfo;
data _null_; call symputx('symputx', &sysinfo); run;
%c
data _null_; put "S eod &sysinfo";
data _null_; put "S eod2 &sysinfo"; run;
%c
data z; x=1;
proc compare base=a compare=b noprint;
%let inside=&sysinfo;
run;
%let end=&sysinfo;
data _null_; put "S global &global options &options first &first end &end"; run;
data _null_; put "S midstep &midstep inside &inside symputx &symputx"; run;
data _null_; set _o4096; put "S named_o " z=; run;
data _null_; set _p4096; put "S named_p " z=; run;
