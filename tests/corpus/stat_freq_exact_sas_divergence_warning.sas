/* Rule at src/stat/freq_exact_public.zig `warnRelRiskLimits`: exact relative risk limits are known to differ from SAS 9.4 and are
   announced in the log, once per step; values, listing and exit status are
   unchanged. Other exact requests stay quiet, including exact odds ratio and
   common odds ratio limits, whose small differences are accepted. */
options nodate nonumber linesize=120 pagesize=max nostimer nofullstimer;
data sample;
  input s r c n;
  datalines;
1 1 1 3
1 1 2 1
1 2 1 1
1 2 2 3
2 1 1 2
2 1 2 2
2 2 1 1
2 2 2 4
;
run;
title 'RELRISK';
proc freq data=sample; where s=1; weight n; tables r*c / relrisk; exact relrisk(column=both); run;
title 'OR by groups';
proc freq data=sample; by s; weight n; tables r*c; exact or; run;
title 'COMOR OR NOSCORE over strata';
proc freq data=sample; weight n; tables s*r*c; exact comor or relrisk(method=noscore); run;
title 'Quiet';
proc freq data=sample; where s=1; weight n; tables r*c / riskdiff; exact fisher pchi riskdiff barnard; run;
proc freq data=sample; weight n; tables s*r*c; exact eqor; run;
proc freq data=sample; where s=1; weight n; tables r / binomial; exact binomial; run;
