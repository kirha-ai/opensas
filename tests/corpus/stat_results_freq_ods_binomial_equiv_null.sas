/* BINOMIAL(EQUIV VAR=NULL): the equivalence analysis is the same three
   tables as with the sample variance (BinomialEquiv, BinomialEquivTest,
   BinomialEquivLimits; ODS TRACE in real SAS 9.4 M9), with the standard
   error under H0, the larger of the two margins' (0.0866 here, as SAS
   prints). ODS SELECT keeps the two one-sided tests alone. Invented counts. */
options nodate nonumber;
ods graphics off;
data t; input a n @@; datalines;
1 16 2 16
;
title 'var=null'; proc freq data=t; weight n; tables a / binomial(equiv p=.4 margin=.2 var=null); run;
title 'select BinomialEquivTest'; ods select BinomialEquivTest; proc freq data=t; weight n; tables a / binomial(equiv p=.4 margin=.2 var=null); run;
