/* PROC FREQ: the exact binomial p-values are rows of the test of H0: p = p0
   (SAS 9.4 M9 ODS object BinomialTest), under "Exact Test": "One-sided
   Pr >=  P", POINT and MIDP rows, "Two-sided = 2 * One-sided"; the estimate
   is then labelled "Proportion (P)". Base SAS Procedures Guide: Statistical
   Procedures, FREQ, EXACT statement pp. 82-89, Binomial Tests pp. 160-162.
   Wording, order and values are real SAS 9.4 M9 output; column positions
   are the house layout. The table is routed by ODS SELECT. Invented counts. */
options nodate nonumber; ods graphics off;
title;
data t; input a b s n @@; datalines;
1 1 1 5 1 2 1 3 2 1 1 2 2 2 1 6 1 1 2 4 1 2 2 4 2 1 2 3 2 2 2 5
;
proc freq data=t; weight n; tables a / binomial; exact binomial; run;
proc freq data=t; weight n; tables a / binomial; exact binomial / point midp; run;
proc freq data=t; weight n; tables a / binomial(level=2 p=.4); exact binomial; run;
proc freq data=t; weight n; tables a / binomial(correct); exact binomial; run;
ods select BinomialTest;
proc freq data=t; weight n; tables a / binomial; exact binomial; run;
ods select all;
