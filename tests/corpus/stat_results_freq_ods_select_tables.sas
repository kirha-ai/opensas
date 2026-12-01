/* ODS SELECT and EXCLUDE of the PROC FREQ tables beyond the basic ones, by
   name or path: binomial tables, TEST statement tables, risk difference
   limits and tests, relative risk and odds ratio limits, SENSPEC, kappa
   details, tests and weights, and the across-strata tables. The blocks that
   survive are the ones real SAS 9.4 M9 keeps for the same fourteen steps
   (Base SAS Procedures Guide: Statistical Procedures, FREQ, "ODS Table
   Names", pp. 248-252): an equivalence analysis is two tables (the estimate
   with its limits, and the two one-sided tests), three for BINOMIAL; under
   RISKDIFF(COLUMN=BOTH) one name selects the table of both columns.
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
title 'select BinomialTest'; ods select BinomialTest; proc freq data=t; weight n; tables a / binomial; run;
title 'select Binomial BinomialCLs'; ods select Binomial BinomialCLs; proc freq data=t; weight n; tables a / binomial(cl=wilson); run;
title 'exclude BinomialEquivTest'; ods exclude BinomialEquivTest; proc freq data=t; weight n; tables a / binomial(equiv margin=.2); run;
title 'select GammaTest TauB'; ods select GammaTest TauB; proc freq data=u; weight n; tables a*b / measures; test gamma kentb; run;
title 'select PdiffCLs PdiffTest'; ods select PdiffCLs PdiffTest; proc freq data=t; weight n; tables a*b / riskdiff(cl=wald equal); run;
title 'exclude RiskDiffCol1 RiskDiffCol2'; ods exclude RiskDiffCol1 RiskDiffCol2; proc freq data=t; weight n; tables a*b / riskdiff(noninf margin=.3) relrisk(cl=wald); run;
title 'select KappaDetails KappaWeights WtKappaTest'; ods select KappaDetails KappaWeights WtKappaTest; proc freq data=u; weight n; tables a*b / agree(kappadetails printkwts nullwtkappa=.1); run;
title 'select CommonPdiff StratumWeights QOR'; ods select CommonPdiff StratumWeights QOR; proc freq data=t; weight n; tables s*a*b / cmh(qor) commonriskdiff(printwts); run;
title 'select OddsRatioCLs SenSpec'; ods select OddsRatioCLs SenSpec; proc freq data=t; weight n; tables a*b / or(cl=score) senspec measures; run;
title 'exclude Measures MantelFleiss GailSimonTest'; ods exclude Measures MantelFleiss GailSimonTest; proc freq data=t; weight n; tables s*a*b / measures cmh(mantelfleiss gailsimon); run;
title 'select PdiffEquivTest RelriskEquiv'; ods select PdiffEquivTest RelriskEquiv; proc freq data=t; weight n; tables a*b / riskdiff(equiv margin=.3) relrisk(equiv margin=.5); run;
title 'select Freq.Table1.PdiffCLs'; ods select Freq.Table1.PdiffCLs; proc freq data=t; weight n; tables a*b / riskdiff(column=both cl=wald); run;
title 'select BinomialNoninf BinomialSup'; ods select BinomialNoninf BinomialSup; proc freq data=t; weight n; tables a / binomial(noninf sup margin=.2); run;
