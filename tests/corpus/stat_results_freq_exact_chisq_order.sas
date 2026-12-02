/* PROC FREQ: the exact chi-square tables follow the chi-square table and
   come before the measures of association. SAS 9.4 M9 ODS order: ChiSq,
   PearsonChiSq, LRChiSq, MHChiSq, FishersExact, Measures, the test tables of
   the measures, then the risk, trend and agreement tables (Base SAS
   Procedures Guide: Statistical Procedures, FREQ, "ODS Table Names",
   pp. 248-252). With MEASURES in the request the tables are routed by
   ODS SELECT as in SAS. Order and wording are real SAS 9.4 M9 output; column
   positions are the house layout. Invented counts. */
options nodate nonumber;
ods graphics off;
data t; input a b n @@; datalines;
1 1 9 1 2 7 2 1 5 2 2 11
;
data u; input a b n @@; datalines;
1 1 5 1 2 3 1 3 2 2 1 2 2 2 6 2 3 4 3 1 1 3 2 3 3 3 7
;
title 'Exact Pearson test and exact tau-b test';
proc freq data=u; weight n; tables a*b / chisq measures; exact pchi kentb; run;
title 'Fisher test of a 3x3 table and exact Spearman test';
proc freq data=u; weight n; tables a*b / chisq measures; exact fisher scorr; run;
title 'Fisher test of a 2x2 table, exact odds ratio limits, exact kappa';
proc freq data=t; weight n; tables a*b / chisq measures agree; exact fisher or kappa; run;
title 'Exact Pearson test of a 2x2 table: the Fisher test follows it';
proc freq data=t; weight n; tables a*b / chisq measures; exact pchi; run;
title 'All exact chi-square tests with measures, agreement and JT';
proc freq data=u; weight n; tables a*b / measures agree trend jt chisq; exact chisq measures agree jt; run;
title 'ODS SELECT of an exact chi-square table and the measures';
ods select PearsonChiSq Measures TauBTest;
proc freq data=u; weight n; tables a*b / chisq measures; exact pchi kentb; run;
title 'ODS EXCLUDE of the chi-square tables';
ods exclude ChiSq FishersExact;
proc freq data=t; weight n; tables a*b / chisq measures; exact pchi; run;
