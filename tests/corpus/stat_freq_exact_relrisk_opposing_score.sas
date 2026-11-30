/* EXACT RELRISK(METHOD=SCORE) when every row-one response opposes every
   row-two response. SAS 9.4 M9 reports the endpoint of its ratio search, so
   the finite limits are pinned to the M9 BEST32 values, not to the roots.
   The column 1 upper limit equals the METHOD=NOSCORE value. */
options nodate nonumber linesize=120 pagesize=max nostimer nofullstimer;
data sample;
  input r c n;
  datalines;
1 1 0
1 2 3
2 1 7
2 2 0
;
run;

ods output RelRisk1ExactCL=rr1 RelRisk2ExactCL=rr2;
proc freq data=sample;
  weight n / zeros;
  tables r*c / relrisk alpha=.05 noprint;
  exact relrisk(method=score column=both);
run;
ods output close;
data limits; set rr1 rr2; if name1 in ('XL_RRC1','XU_RRC1','XL_RRC2'); run;
proc print data=limits noobs;
  var name1 nValue1; format nValue1 best32.;
run;

ods output RelRisk1ExactCL=nr1;
proc freq data=sample;
  weight n / zeros;
  tables r*c / relrisk alpha=.01 noprint;
  exact relrisk(method=noscore);
run;
ods output close;
data nolimits; set nr1; if name1='XU_RRC1'; name1='NOSCORE'; run;
proc print data=nolimits noobs;
  var name1 nValue1; format nValue1 best32.;
run;

ods output RelRisk1ExactCL=sr1;
proc freq data=sample;
  weight n / zeros;
  tables r*c / relrisk alpha=.01 noprint;
  exact relrisk(method=score);
run;
ods output close;
data sclimits; set sr1; if name1='XU_RRC1'; name1='SCORE'; run;
proc print data=sclimits noobs;
  var name1 nValue1; format nValue1 best32.;
run;
