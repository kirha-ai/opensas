/* PROC REPORT sequences GROUP and ORDER levels by their FORMATTED value by
   default (SAS 9.4 runs, invented data):
   - a numeric without a format sorts by its right-aligned BEST9. text, so a
     negative value sorts after the positive ones; ORDER=INTERNAL sorts by value;
   - a date9. variable sorts by its date text;
   - values with the same formatted text are ONE level (1.24 and 1.21 with
     format 4.1 are one group, and their analysis values add up);
   - with MISSING, missing levels sort by their text too (. before digits, a
     special missing .A after them). */
data d;
  input num dt :date9. x val;
  format dt date9.;
  datalines;
-5.5 01MAR2020 1.24 1
1 15JAN2021 1.21 2
10 01FEB2020 2.5 4
2 01MAR2020 1.24 8
.A 15JAN2021 3 16
. 01FEB2020 2.5 32
;
run;
proc report data=d nowd; column num val; define num / group; rbreak after / summarize; run;
proc report data=d nowd; column num val; define num / group order=internal; run;
proc report data=d nowd; column num val; define num / order descending; run;
proc report data=d nowd; column dt val; define dt / group; run;
proc report data=d nowd; column x val; define x / group format=4.1; rbreak after / summarize; run;
proc report data=d nowd; column x val; define x / order format=4.1; break after x / summarize; run;
proc report data=d nowd missing; column num val; define num / group; run;
