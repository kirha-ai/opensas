/* CHISQ(LRCHISQ) is accepted by real SAS 9.4 as CHISQ(LRCHI): the one-way
   likelihood ratio chi-square test (Statistical Procedures p. 135). SAS
   prints Chi-Square 0.0000, DF 1, Pr > ChiSq 1.0000 for both tests here.
   opensas used to stop with "unknown CHISQ option". */
options nodate nonumber;
data d; input g @@; datalines;
0 0 0 0 1 1 1 1
;
run;
proc freq data=d; tables g / chisq(lrchisq); run;
