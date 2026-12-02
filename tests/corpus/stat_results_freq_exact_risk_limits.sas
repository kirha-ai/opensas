/* PROC FREQ: where the exact limits of the EXACT statement are listed
   (SAS 9.4 M9; Base SAS Procedures Guide: Statistical Procedures, FREQ,
   EXACT statement pp. 82-89, "ODS Table Names" pp. 248-252).
   - EXACT RISKDIFF: the exact limits are in the risk table of each column
     (RiskDiffCol1, RiskDiffCol2), in the "Difference" row, with the footnote
     naming the score method. With RISKDIFF(NORISKS) or CL=EXACT they are a
     row of the limits table (PdiffCLs): "Exact (Score)".
   - EXACT OR, EXACT RELRISK: tables of their own (OddsRatioExactCL,
     RelRisk1ExactCL, RelRisk2ExactCL) after the plain odds ratio and
     relative risks; each comes before the limits table and the tests of its
     statistic. With CL=EXACT the limits are a row of the limits table
     instead ("Exact", "Exact (Score)", "Exact (Score2)").
   The RelRisk2ExactCL footnote names the score statistic under
   METHOD=SCORE2 too, as SAS does.
   Order, wording and values are real SAS 9.4 M9 output; the table layout
   is the house layout (SAS prints the exact limits of the risks as two more
   columns of the risk table, and sorts the rows of a limits table by
   name). Invented counts. */
options nodate nonumber;
ods graphics off;
data t; input a b n @@; datalines;
1 1 9 1 2 3 2 1 5 2 2 7
;
title 'Exact limits with the default tables and MEASURES';
proc freq data=t; weight n; tables a*b / measures riskdiff relrisk; exact or relrisk riskdiff; run;
title 'Exact tables before the limits tables';
proc freq data=t; weight n; tables a*b / relrisk(cl=(wald score)) or(cl=(wald score)); exact or relrisk; run;
title 'CL=EXACT: rows of the limits tables';
proc freq data=t; weight n; tables a*b / or(cl=(exact wald)) relrisk(cl=(exact score) column=2); exact or relrisk(column=2); run;
title 'NORISKS: the exact limits are in the limits table';
proc freq data=t; weight n; tables a*b / riskdiff(norisks); exact riskdiff; run;
title 'CL=EXACT for both columns of the risk difference';
proc freq data=t; weight n; tables a*b / riskdiff(cl=(wald exact) column=both); exact riskdiff; run;
title 'Two-sided score method, both columns';
proc freq data=t; weight n; tables a*b / relrisk; exact relrisk(method=score2 column=both); run;
title 'Exact tables before a relative risk test';
proc freq data=t; weight n; tables a*b / relrisk(equal) or(cl=wald); exact or relrisk; run;
title 'ODS SELECT';
ods select RelRisk1ExactCL RiskDiffCol1 PdiffCLs;
proc freq data=t; weight n; tables a*b / riskdiff(cl=exact) relrisk; exact riskdiff relrisk; run;
