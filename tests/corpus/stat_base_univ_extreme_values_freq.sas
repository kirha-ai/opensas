/* The Extreme Values table (NEXTRVAL=) carries Freq columns only when a FREQ
   statement is used or some value of the variable occurs more than once.
   Real SAS 9.4 for this program: x (all values distinct) has Order and Value
   only; u has Freq although its only tie (the value 3) is not among the two
   extremes shown; with FREQ f every BY group has Freq, also g=1 where all
   frequencies are 1. opensas always printed Freq. */
options nodate nonumber;
data d; input x u w @@; datalines;
1 1 1 2 2 2 3 3 1 4 3 1 5 3 3 6 4 1 7 5 1 8 6 2
;
run;
ods select ExtremeValues;
proc univariate data=d nextrval=2; var x u; run;
ods select ExtremeValues;
proc univariate data=d nextrval=2; var x; freq w; run;
data e; input g x f @@; datalines;
1 1 1 1 2 1 1 3 1 2 5 2 2 6 1
;
run;
ods select ExtremeValues;
proc univariate data=e nextrval=2; by g; var x; freq f; run;
