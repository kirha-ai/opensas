/* STAT-LIFETEST-001: integer FREQ with tied events of different counts (larger count first) and quartile
 * confidence sets that are empty or start at survival 0 (both limits missing); WEIGHT with FREQ (Number columns
 * hold sums of freq x weight, Freq and Weight columns, censoring summary in FREQ counts); a numeric ID with a
 * user VALUE format (12-wide column, labels left-aligned, unmatched values and `.` right-aligned).
 * Source: S154 / Chapter 77 / FREQ, ID, WEIGHT statements (PDF pp. 5663, 5670).
 * Invented data. Expected output: SAS 9.4 / SAS/STAT 15.4 listing of this exact program
 * (reference run, 2026-11-29), not opensas output.
 */
options nosyntaxcheck obs=max firstobs=1 nodate nonumber nocenter linesize=160 pagesize=max nostimer nofullstimer validvarname=v7 validmemname=compatible locale=en_US;
title; footnote;
ods _all_ close;
ods listing;
ods graphics off;
proc format; value idf 1='one' 2='two' 3='three' 4='four' 5='five' 6='six' 7='seven' 8='eight' 9='nine' 10='ten'; run;
data d;
input time status f n;
datalines;
1 1 0.5 1
2 0 1.5 2
2 1 2.5 3
4 1 1 4
5 0 1.25 5
1 0 2 6
3 1 0.75 7
4 1 1 8
6 0 2 9
7 1 1 10
3 1 1 11
;
run;
title 'integer freq tied events';
proc lifetest data=d; time time*status(0); freq n; run;
title 'weight with freq';
proc lifetest data=d; time time*status(0); weight f; freq n; run;
title 'formatted numeric id';
proc lifetest data=d; time time*status(0); id n; format n idf.; run;
