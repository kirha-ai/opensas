/* expect-rc: 2 — ODS SELECT of a PROC FREQ object stops with an error when
   the request produces tables that are not identified as ODS objects yet
   (here Barnard's exact test, whose table is not laid out as the SAS object
   is): listing a guess would attribute their text to
   a neighbouring object. An unfiltered step is unaffected. Invented counts. */
options nodate nonumber;
data t; input a b s n @@; datalines;
1 1 1 5 1 2 1 3 2 1 1 2 2 2 1 6 1 1 2 4 1 2 2 4 2 1 2 3 2 2 2 5
;
ods select ChiSq;
proc freq data=t; weight n; tables a*b / chisq; exact barnard; run;
proc freq data=t; weight n; tables a; run;
