/* Options that shape only the table of contents or the paging of ODS
   destinations. Real SAS 9.4 prints the same listing words with and without
   NOTABCONTENTS, NOVARCONTENTS, SUMMARYCONTENTS= (PROC UNIVARIATE) and
   CONTENTS= (TABLES); PAGE heads every table with the procedure title, which
   this listing already does. PRINTKWT is accepted like PRINTKWTS and prints
   the kappa coefficient weights (1, 0.5, 0 off the diagonal for three levels).
   opensas used to stop on each of these options. */
options nodate nonumber;
data d; input x g h @@; datalines;
1 0 0 2 0 1 3 0 0 4 0 1 5 1 0 6 1 1 7 1 0 8 1 1
;
run;
data e; input a b n @@; datalines;
1 1 5 1 2 2 1 3 1 2 1 2 2 2 6 2 3 2 3 1 1 3 2 3 3 3 7
;
run;
ods select Moments;
proc univariate data=d notabcontents novarcontents summarycontents='Summary'; class g; var x; run;
proc freq data=d page; tables g g*h / contents='My table' norow nocol; run;
proc freq data=e; weight n; tables a*b / agree printkwt noprint; run;
