/* GH#68: &SYSINFO with VAR / WITH and with METHOD= / CRITERION=. With a VAR
   statement SAS 9.4 reports no attribute bits (informat 4, format 8, length 16,
   label 32) and no 2048; 1024 then means a VAR variable is missing from the
   compare data set; the data set label/type bits and the observation bits
   still apply; 8192 is set only for a listed variable. Without METHOD= or
   CRITERION= the comparison is exact. Values are those SAS 9.4 reports. */
%macro rec(k);
  %global s_&k;
  %let s_&k=&sysinfo;
%mend;
data v1; x=1; y=2; z=3; run;
data v2; x=1; y=5; w=4; label y='Y lab'; format x 5.; run;
proc compare base=v1 compare=v2 noprint; run; %rec(novar)
proc compare base=v1 compare=v2 noprint; var x; run; %rec(var_x)
proc compare base=v1 compare=v2 noprint; var y; run; %rec(var_y)
proc compare base=v1 compare=v2 noprint; var x y; run; %rec(var_x_y)
proc compare base=v1 compare=v2 noprint; var x z; run; %rec(var_missing_in_comp)
proc compare base=v1 compare=v2 noprint; var x; with y; run; %rec(with_differs)
proc compare base=v1 compare=v2 noprint; var x; with x; run; %rec(with_same)
proc compare base=v1 compare=v2 noprint; var z; with w; run; %rec(with_renamed)
proc compare base=v1 compare=v2 noprint; var x y; with y; run; %rec(with_shorter)
data v3; length x 4; x=1; y=2; z=3; informat y 5.; run;
proc compare base=v1 compare=v3 noprint; run; %rec(len_informat_novar)
proc compare base=v1 compare=v3 noprint; var x; run; %rec(len_var)
proc compare base=v1 compare=v3 noprint; var y; run; %rec(informat_var)
data v4; x='1'; y=2; z=3; run;
proc compare base=v1 compare=v4 noprint; var y; run; %rec(type_not_listed)
proc compare base=v1 compare=v4 noprint; var x y; run; %rec(type_and_equal)
data n2; q=1; run;
data n4(type=corr); q=1; output; output; run;
proc compare base=n2 compare=n4 noprint; var q; run; %rec(dstype_obs_var)

/* tolerance: one numeric value per data set */
%macro t(k, bx, cx, opts=);
  data _b; x=&bx; run;
  data _c; x=&cx; run;
  proc compare base=_b compare=_c noprint &opts; run;
  %rec(&k)
%mend;
%t(exact_default, 0.1+0.2, 0.3)
%t(exact_same_bits, 1/3*3, 1)
%t(exact_1e9, 1, 1+1e-9)
%t(crit_alone_is_relative, 0.1+0.2, 0.3, opts=criterion=1e-8)
%t(crit_tight, 1, 1+1e-9, opts=criterion=1e-12)
%t(method_exact, 1, 1+1e-9, opts=method=exact)
%t(abs_default_eq, 1, 1.000001, opts=method=absolute)
%t(abs_default_ne, 1, 1.0001, opts=method=absolute)
%t(rel_default_eq, 1, 1.000005, opts=method=relative)
%t(rel_default_ne, 1, 1.00002, opts=method=relative)
%t(pct_default_eq, 1, 1.00000005, opts=method=percent)
%t(pct_default_ne, 1, 1.0000002, opts=method=percent)
%t(rel_mean_ne, 1, 1.0101, opts=criterion=0.01)
%t(rel_mean_eq, 1, 1.01, opts=criterion=0.01)
%t(rel_signs_ne, -1, 1, opts=criterion=1.5)
%t(rel_signs_eq, -1, 1, opts=criterion=2)
%t(rel_zero, 0, 1e-12, opts=criterion=0.01)
%t(pct_base_ne, 4, 5, opts=method=percent criterion=22)
%t(pct_base_eq, 5, 4, opts=method=percent criterion=22)
%t(pct_zero_base, 0, 1e-12, opts=method=percent criterion=1)
%t(pct_both_zero, 0, 0, opts=method=percent criterion=1)
%t(abs_bound, 1, 1.5, opts=method=absolute criterion=0.5)
%t(abs_over, 1, 3, opts=method=absolute criterion=1.9)
%t(abs_missing, ., 0, opts=method=absolute criterion=5)
%t(crit_missing_kinds, ., .a, opts=criterion=0.01)
data _null_;
  put "novar &s_novar";
  put "var_x &s_var_x";
  put "var_y &s_var_y";
  put "var_x_y &s_var_x_y";
  put "var_missing_in_comp &s_var_missing_in_comp";
  put "with_differs &s_with_differs";
  put "with_same &s_with_same";
  put "with_renamed &s_with_renamed";
  put "with_shorter &s_with_shorter";
  put "len_informat_novar &s_len_informat_novar";
  put "len_var &s_len_var";
  put "informat_var &s_informat_var";
  put "type_not_listed &s_type_not_listed";
  put "type_and_equal &s_type_and_equal";
  put "dstype_obs_var &s_dstype_obs_var";
  put "exact_default &s_exact_default";
  put "exact_same_bits &s_exact_same_bits";
  put "exact_1e9 &s_exact_1e9";
  put "crit_alone_is_relative &s_crit_alone_is_relative";
  put "crit_tight &s_crit_tight";
  put "method_exact &s_method_exact";
  put "abs_default_eq &s_abs_default_eq";
  put "abs_default_ne &s_abs_default_ne";
  put "rel_default_eq &s_rel_default_eq";
  put "rel_default_ne &s_rel_default_ne";
  put "pct_default_eq &s_pct_default_eq";
  put "pct_default_ne &s_pct_default_ne";
  put "rel_mean_ne &s_rel_mean_ne";
  put "rel_mean_eq &s_rel_mean_eq";
  put "rel_signs_ne &s_rel_signs_ne";
  put "rel_signs_eq &s_rel_signs_eq";
  put "rel_zero &s_rel_zero";
  put "pct_base_ne &s_pct_base_ne";
  put "pct_base_eq &s_pct_base_eq";
  put "pct_zero_base &s_pct_zero_base";
  put "pct_both_zero &s_pct_both_zero";
  put "abs_bound &s_abs_bound";
  put "abs_over &s_abs_over";
  put "abs_missing &s_abs_missing";
  put "crit_missing_kinds &s_crit_missing_kinds";
run;
