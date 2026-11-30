/* STAT-ACECLUS-001: Missing Values and the default VAR list. SASHELP.IRIS
 * (public data) plus one extra copy of observation 1 with SepalLength
 * missing: the extra observation is omitted (p.1035), so the listing equals
 * the 150-observation SAS reference; without a VAR statement the analysis
 * uses all numeric variables (the four measurements; Species is character).
 * The OUT= row with the missing value gets missing canonical scores.
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
title 'Fisher (1936) Iris Data';
data iris2; set sashelp.iris; output; if _n_ = 1 then do; SepalLength = .; output; end; run;
proc aceclus data=iris2 out=ace p=.02;
run;
data _null_; set ace; file print;
  if missing(SepalLength) then put 'missing row: ' Can1= Can2= Can3= Can4=;
run;
