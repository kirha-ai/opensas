/* GAP-lifetestwide: STRATA variable names longer than 12 characters without underscores are never split over header lines: the column widens to the name (13, 16 and 25 characters; a numeric one right-aligned in the name width).
 * Invented data. Expected output: SAS 9.4 / SAS/STAT 15.4 listing of this exact program,
 * not opensas output.
 */
options nosyntaxcheck obs=max firstobs=1 nodate nonumber nocenter linesize=160 pagesize=max nostimer nofullstimer validvarname=v7 validmemname=compatible locale=en_US;
title; footnote;
ods _all_ close;
ods listing;
ods graphics off;
data h0;
input time status abcdefghijklm $;
datalines;
1 1 F
2 0 M
2 1 F
4 1 M
5 0 F
1 0 M
3 1 F
4 1 M
6 0 F
7 1 M
;
run;
proc lifetest data=h0;
time time*status(0);
strata abcdefghijklm;
run;
data h1;
input time status abcdefghijklmnop $;
datalines;
1 1 F
2 0 M
2 1 F
4 1 M
5 0 F
1 0 M
3 1 F
4 1 M
6 0 F
7 1 M
;
run;
proc lifetest data=h1;
time time*status(0);
strata abcdefghijklmnop;
run;
data h2;
input time status abcdefghijklmnopqrstuvwxy $;
datalines;
1 1 F
2 0 M
2 1 F
4 1 M
5 0 F
1 0 M
3 1 F
4 1 M
6 0 F
7 1 M
;
run;
proc lifetest data=h2;
time time*status(0);
strata abcdefghijklmnopqrstuvwxy;
run;
data h3;
input time status numericvariablename ;
datalines;
1 1 1
2 0 2
2 1 1
4 1 2
5 0 1
1 0 2
3 1 1
4 1 2
6 0 1
7 1 2
;
run;
proc lifetest data=h3;
time time*status(0);
strata numericvariablename;
run;
