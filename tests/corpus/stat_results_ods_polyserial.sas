/* ODS OUTPUT PolyserialCorr= carries ContVar, OrdVar, NObs, Corr, StdErr and
   both tests (Base SAS Procedures Guide: Statistical Procedures, CORR, ODS
   Table Names; names, formats and labels from PROC CONTENTS in SAS 9.4 M9).
   Corr and StdErr use D10., the chi-squares 10.4, the p-values PVALUE6.4.
   x against g separates perfectly: SAS reports a zero standard error and a
   missing Wald test. Expected values are real SAS 9.4 M9 output. */
options nodate nonumber linesize=160;
data d;
 input x y z g h w f;
 datalines;
1 2 4 0 0 1 1
2 5 3 0 1 2 1
3 5 6 0 0 1 2
4 9 5 0 1 1 1
5 8 7 1 0 3 1
6 13 9 1 1 1 2
7 12 8 1 0 1 1
8 17 10 1 1 2 1
;
ods output PolyserialCorr=ps;
proc corr data=d polyserial; var x y; with g h; run;
proc print data=ps; run;
proc contents data=ps out=cols(keep=varnum name type length format label) noprint; run;
proc sort data=cols; by varnum; run;
proc print data=cols noobs; var name type length format label; run;
ods output PolyserialCorr=ps2;
proc corr data=d polyserial(ordinal=var) nosimple; var h; with x; run;
proc print data=ps2; run;
