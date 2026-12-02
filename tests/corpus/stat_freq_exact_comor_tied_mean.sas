/* EXACT COMOR when the observed sum of the (1,1) cells equals its null mean.
   SAS 9.4 M9 reports the left-sided probability (XPL_COMOR), also for strata
   large enough that the tie cannot be seen in a rounded mean. */
options nodate nonumber linesize=120 pagesize=max nostimer nofullstimer;
data sample;
  input s r c n;
  datalines;
1 1 1 10
1 1 2 10
1 2 1 10
1 2 2 10
2 1 1 10
2 1 2 10
2 2 1 10
2 2 2 10
;
run;
ods output CommonOddsRatioTest=test;
proc freq data=sample;
  weight n;
  tables s*r*c / noprint;
  exact comor;
run;
ods output close;
data test; set test; if name1 ne ''; run;
proc print data=test noobs;
  var name1 nValue1; format nValue1 best32.;
run;
