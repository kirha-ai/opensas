/* PROC FREQ details settled on real SAS 9.4 M9 (Base SAS Procedures Guide:
   Statistical Procedures, FREQ: BINOMIAL CL= p. 110, CMH BDT p. 119, EXACT
   statement pp. 82-89):
   - BINOMIAL(CL=ALL) lists the Agresti-Coull, Clopper-Pearson, Jeffreys,
     Wald and Wilson limits;
   - BDT next to CMH is CMH(BDT): the Breslow-Day-Tarone test;
   - EXACT RISKDIFF(METHOD=FMSCORE) is METHOD=SCORE (same limits);
   - continuity-correction footnotes: the binomial test names the limits it
     is listed with, CL=WALD(CORRECT) alone has none, an equality test of
     the risk difference names the test, a noninferiority analysis the
     limits and the test, and the Farrington-Manning analysis has none;
   - the sparse-table warning of a one-way table follows the Pearson table,
     with "(Asymptotic)" when that table has the exact p-value;
   - a BY group with negative weights has no statistics, and LIST then
     lists it in the LIST format.
   Values and wording checked against SAS; the column positions are the
   house layout. Invented counts. */
options nodate nonumber; ods graphics off;
title;
data t; input a b s n @@; datalines;
1 1 1 5 1 2 1 3 2 1 1 2 2 2 1 6 1 1 2 4 1 2 2 4 2 1 2 3 2 2 2 5
;
data sp; input x y n @@; datalines;
1 1 3 2 1 2 3 2 1 4 2 4
;
data neg; input g r c w @@; datalines;
1 1 1 4 1 1 2 3 1 2 1 2 1 2 2 6 2 1 1 -1 2 1 2 3 2 2 1 4 2 2 2 5
;
proc freq data=t; weight n; tables a / binomial(cl=all); run;
proc freq data=t; weight n; tables s*a*b / cmh bdt noprint; run;
proc freq data=t; weight n; tables a*b / riskdiff noprint; exact riskdiff(method=fmscore); run;
proc freq data=t; weight n; tables a*b / riskdiff noprint; exact riskdiff(method=score); run;
proc freq data=t; weight n; tables a / binomial(correct); run;
proc freq data=t; weight n; tables a / binomial(correct cl=wilson); run;
proc freq data=t; weight n; tables a / binomial(cl=wald(correct)); run;
proc freq data=t; weight n; tables a / binomial(correct noninf margin=.2); run;
proc freq data=t; weight n; tables a*b / riskdiff(correct equal norisks) noprint; run;
proc freq data=t; weight n; tables a*b / riskdiff(correct equiv margin=.3 norisks) noprint; run;
proc freq data=t; weight n; tables a*b / riskdiff(correct noninf margin=.3 method=fm norisks) noprint; run;
proc freq data=sp; weight n; tables x / chisq(lrchi); exact lrchi; run;
proc freq data=sp; weight n; tables x / chisq(lrchi); exact pchi; run;
proc freq data=neg; by g; weight w; tables r*c / list chisq; run;
