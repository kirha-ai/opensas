/* ODS TRACE for the PROC FREQ tables beyond the basic ones: BINOMIAL and its
   limits and tests, the TEST statement tables (an estimate and a test table
   per measure), the risk difference limits and tests listed with their
   column, relative risk and odds ratio limits and tests, SENSPEC, the kappa
   details, tests and weights, and the across-strata tables (common risk
   difference before the CMH statistics, Mantel-Fleiss, Q, I-square,
   Gail-Simon). Names, labels, templates, paths and their order are the
   records SAS 9.4 M9 writes for this program (Base SAS Procedures Guide:
   Statistical Procedures, FREQ, "ODS Table Names", pp. 248-252).
   RISKDIFF(COLUMN=BOTH) repeats PdiffCLs and the test tables under the same
   path; the kappa weights are listed with the first stratum only.
   Invented counts. */
options nodate nonumber;
ods graphics off;
data t; input a b s n @@; datalines;
1 1 1 5 1 2 1 3 2 1 1 2 2 2 1 6 1 1 2 4 1 2 2 4 2 1 2 3 2 2 2 5
;
data u; input a b n @@; datalines;
1 1 5 1 2 3 1 3 2 2 1 2 2 2 6 2 3 4 3 1 1 3 2 3 3 3 7
;
data st3; input s a b n @@; datalines;
1 1 1 10 1 1 2 4 1 1 3 2 1 2 1 3 1 2 2 9 1 2 3 5 1 3 1 1 1 3 2 6 1 3 3 11
2 1 1 8 2 1 2 5 2 1 3 3 2 2 1 4 2 2 2 7 2 2 3 6 2 3 1 2 2 3 2 5 2 3 3 9
;
ods trace on;
title 'T1'; proc freq data=t; weight n; tables a / binomial(level=2 p=.4) chisq; run;
title 'T2'; proc freq data=t; weight n; tables a / binomial(cl=(wilson exact)); run;
title 'T3'; proc freq data=t; weight n; tables a / binomial(noninf sup equiv margin=.2 cl=wilson); run;
title 'T4'; proc freq data=t; weight n; by s; tables a / binomial; run;
title 'T5'; proc freq data=u; weight n; tables a*b / agree measures; test measures agree; run;
title 'T6'; proc freq data=t; weight n; tables a*b / plcorr; test plcorr; run;
title 'T7'; proc freq data=st3; weight n; tables s*a*b / measures agree; test kappa gamma; run;
title 'T8'; proc freq data=t; weight n; tables a*b / riskdiff(equal method=fm cl=mn); run;
title 'T9'; proc freq data=t; weight n; tables a*b / riskdiff(column=both cl=wald equal noninf); run;
title 'T10'; proc freq data=t; weight n; tables a*b / riskdiff(cl=wald) relrisk(cl=wald equal) or(cl=wald) senspec measures; run;
title 'T11'; proc freq data=t; weight n; tables a*b / relrisk(column=2 cl=score noninf sup equiv equal); run;
title 'T12'; proc freq data=t; weight n; tables a*b / riskdiff(equal noninf sup equiv margin=.3 cl=(wald newcombe)); run;
title 'T13'; proc freq data=t; weight n; tables a*b / riskdiff(norisks equal); run;
title 'T14'; proc freq data=u; weight n; tables a*b / agree(kappadetails wtkappadetails printkwts nullkappa=.1 nullwtkappa=.1); run;
title 'T15'; proc freq data=st3; weight n; tables s*a*b / cmh agree(wtkappadetails kappadetails printkwts) ; test kappa wtkappa; run;
title 'T16'; proc freq data=t; weight n; tables s*a*b / cmh(gailsimon mantelfleiss qor i2) commonriskdiff(test printwts) agree riskdiff; run;
title 'T17'; proc freq data=t; weight n; tables s*a*b / commonriskdiff(test printwts cl=(mh newcombe)); run;
title 'T18'; proc freq data=t; weight n; tables s*a*b / cmh(qor i2); run;
title 'T19'; proc freq data=t; weight n; tables a*b / chisq measures cmh trend agree riskdiff relrisk; test kappa gamma; run;
title 'T20'; proc freq data=t; weight n; tables a*b / riskdiff(column=2 cl=wald) measures; run;
title 'T21'; proc freq data=t; weight n; tables a*b / riskdiff(cl=wald noninf margin=.3 method=fm); run;
ods trace off;
