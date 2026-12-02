/* PROC FREQ: the exact trend and Jonckheere-Terpstra p-values are rows of
   the test tables (SAS 9.4 M9 ODS objects TrendTest and JTTest): the
   asymptotic p-values come under "Asymptotic Test", the exact ones under
   "Exact Test" with POINT and MIDP rows, and the JT statistic is labelled
   "Statistic (JT)". Base SAS Procedures Guide: Statistical Procedures, FREQ,
   EXACT statement pp. 82-89 and ODS Table Names p. 251. Wording, order and
   values are real SAS 9.4 M9 output; column positions are the house layout.
   The tables are routed by ODS SELECT like any other. A 3x3 table has no
   trend test, exact or not. Invented counts. */
options nodate nonumber; ods graphics off;
title;
data t23; input r d n @@; datalines;
1 1 9 1 2 7 1 3 3 2 1 4 2 2 8 2 3 12
;
data u; input a b n @@; datalines;
1 1 5 1 2 3 1 3 2 2 1 2 2 2 6 2 3 4 3 1 1 3 2 3 3 3 7
;
data st; input s r d n @@; datalines;
1 1 1 4 1 1 2 3 1 1 3 1 1 2 1 2 1 2 2 3 1 2 3 5 2 1 1 5 2 1 2 2 2 1 3 2 2 2 1 1 2 2 2 4 2 2 3 6
;
proc freq data=t23; weight n; tables r*d / trend noprint; exact trend; run;
proc freq data=t23; weight n; tables r*d / trend jt noprint; exact trend jt / point midp; run;
proc freq data=u; weight n; tables a*b / trend jt noprint; exact trend jt; run;
proc freq data=st; weight n; tables s*r*d / jt noprint; exact jt; run;
ods select JTTest;
proc freq data=t23; weight n; tables r*d / trend jt; exact trend jt; run;
ods select all;
