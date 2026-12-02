/* UNIVARIATE names the FREQ and WEIGHT variables under Variable: (after the ROUND= line,
   before the CLASS levels) and titles the tables "Weighted ..." under WEIGHT; FREQ alone
   changes no title. Rows are from SAS 9.4M9 listings of these steps. */
options nodate nonumber ls=120 ps=500;
data d; input x y g w f @@; label y='Why'; datalines;
1 2 0 1 1 2 5 0 2 2 3 5 0 1 1 4 9 0 1 1 5 8 1 3 1 6 13 1 1 3 7 12 1 1 1 8 17 1 2 1
;
run;
title 'W1 weight + options';
proc univariate data=d cibasic freq modes nextrval=2 loccount mu0=3 ciquantnormal pctldef=5; var x; weight w; run;
title 'W2 freq only';
proc univariate data=d freq modes nextrval=2 cibasic; var x; freq f; run;
title 'W3 freq weight class';
ods select Moments Quantiles;
proc univariate data=d; class g; var x y; freq f; weight w; run;
data e; input x y g w f @@; label y='Why'; datalines;
1 2 0 1 1 2 5 0 2 2 3 5 0 1 1 4 9 0 1 1 5 8 1 3 1 6 13 1 1 3 7 12 1 1 1 8 17 1 2 1 . 3 1 1 1
;
run;
title 'Q2 round with freq weight class';
ods select Moments MissingValues;
proc univariate data=e round=2; class g; var x y; freq f; weight w; run;
title 'Q3 round only';
ods select Moments;
proc univariate data=e round=2; var x; run;
title 'R1 round class';
ods select Moments;
proc univariate data=e round=2; class g; var x; run;
title 'R2 round by class freq';
ods select Moments;
proc univariate data=e round=2; by g; class f; var x; freq f; run;
title 'W5 trace label';
ods select Moments;
ods trace on;
proc univariate data=d; var x; weight w; run;
ods trace off;
