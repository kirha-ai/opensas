/* GAP-lifetestwide: a character STRATA variable under a built-in format ($w., $CHARw., $UPCASEw.).
 * Column widths (SAS runs): plain $w. is w wide (min the name); $CHAR/$UPCASE take max(8, w), or max(8, length) without a width;
 * the rank table level column is that rounded up to a multiple of 8.
 * Invented data. Expected output: SAS 9.4 / SAS/STAT 15.4 listing of this exact program,
 * not opensas output.
 */
options nosyntaxcheck obs=max firstobs=1 nodate nonumber nocenter linesize=160 pagesize=max nostimer nofullstimer validvarname=v7 validmemname=compatible locale=en_US;
title; footnote;
ods _all_ close;
ods listing;
ods graphics off;
data h12;
length sex $12;
input time status sex $;
datalines;
1 1 f
2 0 m
2 1 f
4 1 m
5 0 f
1 0 m
3 1 f
4 1 m
6 0 f
7 1 m
;
run;
data h3;
length sex $3;
input time status sex $;
datalines;
1 1 f
2 0 m
2 1 f
4 1 m
5 0 f
1 0 m
3 1 f
4 1 m
6 0 f
7 1 m
;
run;
proc lifetest data=h12;
time time*status(0);
strata sex;
format sex $5.;
run;
proc lifetest data=h12;
time time*status(0);
strata sex;
format sex $upcase.;
run;
proc lifetest data=h3;
time time*status(0);
strata sex;
format sex $upcase.;
run;
proc lifetest data=h12;
time time*status(0);
strata sex;
format sex $char5.;
run;
proc lifetest data=h3;
time time*status(0);
strata sex;
format sex $char12.;
run;
proc lifetest data=h12;
time time*status(0);
strata sex;
format sex $upcase9.;
run;
proc lifetest data=h3;
time time*status(0);
strata sex;
format sex $1.;
run;
