/* PROC FREQ: the test tables of the measures of association carry the SAS
   9.4 M9 labels, and an exact test is listed inside them (ODS objects TauB,
   TauBTest, ..., PearsonCorrTest, SpearmanCorrTest): the estimate row names
   the statistic ("Tau-b", "Correlation"; "Tau-b (t)", "Correlation (r)"
   when an exact test follows), the hypothesis is "Test of H0: Tau-b = 0" or
   "Test of H0: Correlation = 0", the correlations are titled "... Coefficient"
   with the score type on a second line, and the exact p-values follow the
   asymptotic ones under "Exact Test" with POINT and MIDP rows. Base SAS
   Procedures Guide: Statistical Procedures, FREQ, TEST statement pp. 191-193,
   EXACT statement pp. 82-89. Wording, order and values are real SAS 9.4 M9
   output; column positions are the house layout. Invented counts. */
options nodate nonumber; ods graphics off;
title;
data u; input a b n @@; datalines;
1 1 5 1 2 3 1 3 2 2 1 2 2 2 6 2 3 4 3 1 1 3 2 3 3 3 7
;
proc freq data=u; weight n; tables a*b / measures noprint; exact kentb / point midp; run;
proc freq data=u; weight n; tables a*b / measures noprint; exact kentb stutc smdcr smdrc pcorr scorr; run;
proc freq data=u; weight n; tables a*b / measures noprint; test gamma stutc smdcr smdrc pcorr scorr; run;
proc freq data=u; weight n; tables a*b / measures scores=rank noprint; test pcorr scorr; run;
proc freq data=u; weight n; tables a*b / measures scores=modridit noprint; test pcorr; run;
proc freq data=u; weight n; tables a*b / measures noprint; test kentb; exact kentb; run;
ods select TauBTest;
proc freq data=u; weight n; tables a*b / measures; exact kentb; run;
ods select all;
