/* PROC FREQ: the exact p-values of the agreement tests are columns of the
   test tables (SAS 9.4 M9 ODS objects McNemarsTest, SymmetryTest, KappaTest,
   WtKappaTest), under an "Exact" heading: "Pr >= ChiSq" for McNemar's and
   the symmetry test, "Pr >= K" and "Pr >= |K|" for the kappa tests (whose
   estimate is headed "Estimate (K)"), with "Pr = ..." and "Mid p-Value"
   columns under POINT and MIDP. Base SAS Procedures Guide: Statistical
   Procedures, FREQ, EXACT statement pp. 82-89 and AGREE p. 104. Wording,
   order and values are real SAS 9.4 M9 output; column positions are the
   house layout. The tables are routed by ODS SELECT. Invented counts. */
options nodate nonumber; ods graphics off;
title;
data t; input a b s n @@; datalines;
1 1 1 5 1 2 1 3 2 1 1 2 2 2 1 6 1 1 2 4 1 2 2 4 2 1 2 3 2 2 2 5
;
data u; input a b n @@; datalines;
1 1 5 1 2 3 1 3 2 2 1 2 2 2 6 2 3 4 3 1 1 3 2 3 3 3 7
;
proc freq data=t; weight n; tables a*b / agree noprint; exact kappa mcnem; run;
proc freq data=t; weight n; tables a*b / agree noprint; exact mcnem kappa / point midp; run;
proc freq data=u; weight n; tables a*b / agree noprint; exact kappa wtkappa symmetry / point midp; run;
proc freq data=u; weight n; tables a*b / agree noprint; exact agree; run;
proc freq data=t; weight n; tables a*b / agree noprint; exact agree; run;
ods select KappaTest;
proc freq data=u; weight n; tables a*b / agree; exact kappa; run;
ods select all;
