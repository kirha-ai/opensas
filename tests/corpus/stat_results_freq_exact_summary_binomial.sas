/* PROC FREQ: exact results that SAS 9.4 M9 lists inside the tables of the
   asymptotic analysis (Base SAS Procedures Guide: Statistical Procedures,
   FREQ, EXACT statement pp. 82-89, "ODS Table Names" pp. 248-252).
   - EXACT EQOR: Zelen's test joins the Breslow-Day test in "Tests for
     Homogeneity of Odds Ratios" (EqualOddsRatios, in place of
     BreslowDayTest). EXACT COMOR: the Mantel-Haenszel estimate with its
     asymptotic and exact limits (CommonOddsRatioCL) and the exact test
     (CommonOddsRatioTest) follow it in the summary statistics.
   - EXACT BINOMIAL with NONINF, SUP or EQUIV: the exact p-values and the
     exact limits are in the tables of those analyses (BinomialNoninf,
     BinomialSup, BinomialEquivTest, BinomialEquivLimits).
   - EXACT MCNEM with AGREE(MNULLRATIO=): the exact p-value is a column of
     McNemar's test. EXACT WTKAPPA alone on a 2x2 table lists no test.
   Order, wording and values are real SAS 9.4 M9 output; the layout of the
   binomial analyses and of the null ratio is the house layout (SAS prints
   each analysis as one row, and the null ratio as a column). Invented
   counts. */
options nodate nonumber;
ods graphics off;
data t; input a b s n @@; datalines;
1 1 1 5 1 2 1 3 2 1 1 2 2 2 1 6 1 1 2 4 1 2 2 4 2 1 2 3 2 2 2 5
;
title 'COMOR and EQOR without CMH';
proc freq data=t; weight n; tables s*a*b / noprint; exact comor eqor; run;
title 'COMOR alone: the Breslow-Day table stays';
proc freq data=t; weight n; tables s*a*b / cmh noprint; exact comor / midp; run;
title 'EQOR alone';
proc freq data=t; weight n; tables s*a*b / cmh noprint; exact eqor; run;
title 'Exact noninferiority, superiority and equivalence tests';
proc freq data=t; weight n; tables a / binomial(noninf sup equiv margin=.2); exact binomial; run;
title 'Unequal margins, ALPHA=, POINT and MIDP';
proc freq data=t; weight n; tables a / binomial(equiv margin=(-.15,.25) cl=exact) alpha=.1; exact binomial / point midp; run;
title 'McNemar test with a null ratio';
proc freq data=t; weight n; tables a*b / agree(mnullratio=2) noprint; exact mcnem; run;
title 'EXACT WTKAPPA alone on a 2x2 table';
proc freq data=t; weight n; tables a*b / agree noprint; exact wtkappa; run;
title 'ODS SELECT';
ods select CommonOddsRatioCL EqualOddsRatios;
proc freq data=t; weight n; tables s*a*b / cmh; exact comor eqor; run;
ods select BinomialNoninf BinomialEquivTest;
proc freq data=t; weight n; tables a / binomial(noninf sup equiv margin=.2); exact binomial; run;
