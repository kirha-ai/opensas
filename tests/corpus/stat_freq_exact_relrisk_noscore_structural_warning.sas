/* Rule at src/stat/freq_exact_public.zig `warnRelRiskLimits`: EXACT RELRISK(METHOD=NOSCORE) reports 0 and no upper limit when the
   table with no events in either row is in the ordered tail. SAS 9.4 M9
   prints 3.990213986052E-6 for the lower limit of this invented table and
   no upper limit. The values stay as the manual defines them; the log says
   that they may differ, although no limit was computed. */
options nodate nonumber linesize=120 pagesize=max nostimer nofullstimer;
data sample;
  input r c n;
  datalines;
1 1 1
1 2 12
2 1 1
2 2 12
;
run;
ods output RelRisk1ExactCL=rr1;
proc freq data=sample;
  weight n;
  tables r*c / relrisk alpha=.05 noprint;
  exact relrisk(method=noscore);
run;
ods output close;
data limits; set rr1; if name1 in ('XL_RRC1', 'XU_RRC1'); run;
proc print data=limits noobs;
  var name1 nValue1; format nValue1 best32.;
run;
