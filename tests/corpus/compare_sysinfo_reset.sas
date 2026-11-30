/* GH#68: when &SYSINFO is readable. SAS 9.4: it is 0 before any step; after
   PROC COMPARE it keeps its value across macro statements and global
   statements (TITLE, OPTIONS) and reads 0 after any later DATA or PROC step.
   The validation-macro idioms - %if on &sysinfo directly after the step inside
   a macro, %sysfunc(band(&sysinfo, mask)), and a saved copy tested with BAND
   in a DATA step - work end to end. Values are those SAS 9.4 reports. */
data o1; x=1; output; x=2; output; run;
data o2; x=1; output; x=3; output; x=4; output; run;
%let r_initial=&sysinfo;
proc compare base=o1 compare=o2 noprint; run;
%let r_direct=&sysinfo;
%let r_again=&sysinfo;
title 'x';
%let r_title=&sysinfo;
options nocenter;
%let r_options=&sysinfo;
proc sort data=o1 out=srt; by x; run;
%let r_sort=&sysinfo;
proc compare base=o1 compare=o2 noprint; run;
data _null_; run;
%let r_null=&sysinfo;
proc compare base=o1 compare=o2 noprint; run;
data keep; set o1; run;
%let r_data=&sysinfo;
proc compare base=o1 compare=o2 noprint; run;
proc sql noprint; select count(*) into :n from o1; quit;
%let r_sql=&sysinfo;
proc compare base=o1 compare=o2 noprint; run;
proc compare base=o1 compare=o1 noprint; run;
%let r_recompare=&sysinfo;
title;

%global m_if m_band m_band64 m_eval m_else;
%macro chk;
  proc compare base=o1 compare=o2 noprint; run;
  %if &sysinfo ne 0 %then %let m_if=DIFF; %else %let m_if=SAME;
  proc compare base=o1 compare=o2 noprint; run;
  %let m_band=%sysfunc(band(&sysinfo,4096));
  proc compare base=o1 compare=o2 noprint; run;
  %if %sysfunc(band(&sysinfo,64)) %then %let m_band64=Y; %else %let m_band64=N;
  proc compare base=o1 compare=o2 noprint; run;
  %let m_eval=%eval(&sysinfo > 64);
  proc compare base=o1 compare=o1 noprint; run;
  %if &sysinfo = 0 %then %let m_else=SAME; %else %let m_else=DIFF;
%mend;
%chk
proc compare base=o1 compare=o2 noprint; run;
%let saved=&sysinfo;
data _null_;
  if band(&saved, 4096) then put "saved copy: values differ";
  if band(&saved, 128) then put "saved copy: observation only in compare";
  if band(&saved, 64) then put "saved copy: observation only in base";
  put "r_initial=&r_initial r_direct=&r_direct r_again=&r_again r_title=&r_title r_options=&r_options";
  put "r_sort=&r_sort r_null=&r_null r_data=&r_data r_sql=&r_sql r_recompare=&r_recompare";
  put "m_if=&m_if m_band=&m_band m_band64=&m_band64 m_eval=&m_eval m_else=&m_else";
run;
