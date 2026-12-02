/* expect-rc: 2 — ODS SELECT of a PROC FREQ object stops with an error when
   the request produces tables that are not identified as ODS objects yet
   (here the exact binomial equivalence test, which is listed apart from the
   equivalence tables it belongs to in SAS): listing a guess would attribute their text to
   a neighbouring object. An unfiltered step is unaffected. Invented counts. */
options nodate nonumber;
data t; input a b s n @@; datalines;
1 1 1 5 1 2 1 3 2 1 1 2 2 2 1 6 1 1 2 4 1 2 2 4 2 1 2 3 2 2 2 5
;
ods select OneWayChiSq;
proc freq data=t; weight n; tables a / chisq binomial(equiv margin=.2); exact binomial; run;
proc freq data=t; weight n; tables a; run;
