/* ODS SELECT and EXCLUDE of PROC FREQ output objects by name or path (Base SAS
   Procedures Guide: Statistical Procedures, FREQ, "ODS Table Names" pp.
   248-252). Which blocks survive follows real SAS 9.4 M9 on these programs:
   - a statistics object keeps the "Statistics for Table" header, and the
     summary objects keep "Summary Statistics for";
   - "Sample Size" lines belong to no object: a SELECT list drops them, an
     EXCLUDE list keeps them while a statistics object is still listed;
   - Table2of1.ChiSq addresses stratum 2 of a multiway request, BY groups are
     Freq.ByGroupN, and the selection ends with the step.
   The layout is the opensas listing; invented counts. */
options nodate nonumber;
data t; input a b s n @@; datalines;
1 1 1 5 1 2 1 3 2 1 1 2 2 2 1 6 1 1 2 4 1 2 2 4 2 1 2 3 2 2 2 5
;
title 'select FishersExact'; ods select FishersExact; proc freq data=t; weight n; tables a*b / chisq measures; run;
title 'exclude ChiSq'; ods exclude ChiSq; proc freq data=t; weight n; tables a*b / chisq measures; run;
title 'select Measures'; ods select Measures; proc freq data=t; weight n; tables a*b / chisq measures; run;
title 'select OneWayChiSq'; ods select OneWayChiSq; proc freq data=t; weight n; tables a b / chisq; run;
title 'select CMH'; ods select CMH; proc freq data=t; weight n; tables s*a*b / cmh chisq; run;
title 'select BreslowDayTest'; ods select BreslowDayTest; proc freq data=t; weight n; tables s*a*b / cmh chisq; run;
title 'select Table2of1.ChiSq'; ods select Table2of1.ChiSq; proc freq data=t; weight n; tables s*a*b / cmh chisq; run;
title 'exclude OneWayFreqs'; ods exclude OneWayFreqs; proc freq data=t; weight n; tables a b / chisq; run;
title 'by select ChiSq'; ods select ChiSq; proc freq data=t; weight n; by s; tables a*b / chisq; run;
title 'listing exclude CrossTabFreqs'; ods listing exclude CrossTabFreqs; proc freq data=t; weight n; tables a*b / chisq; run; ods listing exclude none;
title 'select none'; ods select none; proc freq data=t; weight n; tables a*b / chisq; run; ods select all;
title 'select NLevels'; ods select NLevels; proc freq data=t nlevels; weight n; tables a*b; run;
title 'noprint table, select KappaStatistics'; ods select KappaStatistics; proc freq data=t; weight n; tables a*b / agree chisq noprint; run;
title 'exclude every statistics object'; ods exclude ChiSq FishersExact; proc freq data=t; weight n; tables a*b / chisq; run;
title 'select Freq.Table2.CrossTabFreqs'; ods select Freq.Table2.CrossTabFreqs; proc freq data=t; weight n; tables a*b a*s / chisq; run;
title 'select RelativeRisks KappaStatistics'; ods select RelativeRisks KappaStatistics; proc freq data=t; weight n; tables a*b / relrisk agree riskdiff; run;
title 'select RiskDiffCol2'; ods select RiskDiffCol2; proc freq data=t; weight n; tables a*b / riskdiff relrisk; run;
title 'next step is unfiltered'; proc freq data=t; weight n; tables a; run;
