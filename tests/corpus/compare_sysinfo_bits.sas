/* GH#68: PROC COMPARE NOPRINT publishes the automatic macro variable &SYSINFO,
   the difference mask clinical validation macros test after the step. Every
   value below is what SAS 9.4 reports for the same program: 1 data set label,
   2 data set type, 4 informat, 8 format, 16 length, 32 label, 64 observation
   only in base, 128 only in compare, 1024 variable only in base, 2048 only in
   compare, 4096 unequal value, 8192 conflicting types. NOPRINT prints nothing. */
%macro rec(k);
  %global s_&k;
  %let s_&k=&sysinfo;
%mend;
%let s_initial=&sysinfo;
data a;
  length y $1;
  x=1; y='a'; output;
  x=2; y='b'; output;
run;
data same; set a; run;
proc compare base=a compare=same noprint; run; %rec(identical)

data dsl; set a; run;
proc datasets lib=work nolist; modify dsl(label='hello'); quit;
proc compare base=a compare=dsl noprint; run; %rec(dslabel)
data dst(type=corr); set a; run;
proc compare base=a compare=dst noprint; run; %rec(dstype)

data inf; set a; informat x 5.; run;
proc compare base=a compare=inf noprint; run; %rec(informat)
data fm1; set a; format x 8.2; run;
proc compare base=a compare=fm1 noprint; run; %rec(format)
data fm2; set a; format x f8.2; run;
proc compare base=fm1 compare=fm2 noprint; run; %rec(format_w_d_vs_f)
data fz1; set a; format x 8.; run;
data fz2; set a; format x 8.0; run;
proc compare base=fz1 compare=fz2 noprint; run; %rec(format_same_w_d)
data fd1; set a; format x date9.; run;
data fd2; set a; format x DATE.; run;
proc compare base=fd1 compare=fd2 noprint; run; %rec(format_width)
data fc1; set a; format y $1.; run;
data fc2; set a; format y $char1.; run;
proc compare base=fc1 compare=fc2 noprint; run; %rec(format_char_name)
data ln; length x 4; set a; run;
proc compare base=a compare=ln noprint; run; %rec(num_length)
data lc; length y $5; set a; run;
proc compare base=a compare=lc noprint; run; %rec(char_length)
data lb1; set a; label x='Lab'; run;
proc compare base=a compare=lb1 noprint; run; %rec(label)
proc compare base=lb1 compare=a noprint; run; %rec(label_base_only)
data lb2; set a; label x='lab'; run;
proc compare base=lb1 compare=lb2 noprint; run; %rec(label_case)

data mo; set a; if _n_=1; run;
proc compare base=a compare=mo noprint; run; %rec(obs_base_only)
proc compare base=mo compare=a noprint; run; %rec(obs_comp_only)
data e0; set a; stop; run;
proc compare base=e0 compare=e0 noprint; run; %rec(empty_both)
proc compare base=a compare=e0 noprint; run; %rec(empty_comp)
proc compare base=e0 compare=a noprint; run; %rec(empty_base)

data vb; set a; z=1; run;
proc compare base=vb compare=a noprint; run; %rec(var_base_only)
proc compare base=a compare=vb noprint; run; %rec(var_comp_only)
data ord; retain y x; set a; run;
proc compare base=a compare=ord noprint; run; %rec(var_order)
data tc; set a(drop=x); x='1'; run;
proc compare base=a compare=tc noprint; run; %rec(type_conflict)

data uv; set a; if _n_=2 then x=5; run;
proc compare base=a compare=uv noprint; run; %rec(unequal_num)
data uc; set a; if _n_=2 then y='z'; run;
proc compare base=a compare=uc noprint; run; %rec(unequal_char)
data m1; x=.; run;
data m2; x=.a; run;
proc compare base=m1 compare=m2 noprint; run; %rec(missing_kinds)
proc compare base=m1 compare=m1 noprint; run; %rec(missing_same)

/* combinations: every applicable bit at once */
data cb;
  set a;
  z=1;
  label x='L';
  format x 8.2;
  if _n_=2 then y='q';
  output;
  if _n_=2 then output;
run;
proc compare base=a compare=cb noprint; run; %rec(combo)
data n1; p=1; output; output; run;
data n2; q=1; run;
proc compare base=n1 compare=n2 noprint; run; %rec(no_common_vars)
data t3; x=1; y=1; output; output; run;
data t4; x='1'; y=1; label x='L'; format x $5.; run;
proc compare base=t3 compare=t4 noprint; run; %rec(conflict_and_obs)
data t5; x=1; output; output; run;
data t6; x='1'; run;
proc compare base=t5 compare=t6 noprint; run; %rec(conflict_only)

/* the printed report and OUT= leave the mask unchanged */
data o1; x=1; output; x=2; output; run;
data o2; x=1; output; x=3; output; x=4; output; run;
proc compare base=o1 compare=o2 noprint out=oo outnoequal outdif; run; %rec(noprint_out)
proc compare base=o1 compare=o1 noprint out=oo4 outnoequal outdif; run; %rec(out_identical)

data _null_;
  put "initial &s_initial";
  put "identical &s_identical";
  put "dslabel &s_dslabel";
  put "dstype &s_dstype";
  put "informat &s_informat";
  put "format &s_format";
  put "format_w_d_vs_f &s_format_w_d_vs_f";
  put "format_same_w_d &s_format_same_w_d";
  put "format_width &s_format_width";
  put "format_char_name &s_format_char_name";
  put "num_length &s_num_length";
  put "char_length &s_char_length";
  put "label &s_label";
  put "label_base_only &s_label_base_only";
  put "label_case &s_label_case";
  put "obs_base_only &s_obs_base_only";
  put "obs_comp_only &s_obs_comp_only";
  put "empty_both &s_empty_both";
  put "empty_comp &s_empty_comp";
  put "empty_base &s_empty_base";
  put "var_base_only &s_var_base_only";
  put "var_comp_only &s_var_comp_only";
  put "var_order &s_var_order";
  put "type_conflict &s_type_conflict";
  put "unequal_num &s_unequal_num";
  put "unequal_char &s_unequal_char";
  put "missing_kinds &s_missing_kinds";
  put "missing_same &s_missing_same";
  put "combo &s_combo";
  put "no_common_vars &s_no_common_vars";
  put "conflict_and_obs &s_conflict_and_obs";
  put "conflict_only &s_conflict_only";
  put "noprint_out &s_noprint_out";
  put "out_identical &s_out_identical";
run;
data _null_;
  set oo nobs=n;
  put "out_rows=" n "dif=" x;
run;
