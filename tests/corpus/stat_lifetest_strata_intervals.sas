/* STAT-LIFETEST-001: STRATA interval lists: `age(3,6)` (stratum headings `age < 3`, `age = 4.5`, `age >= 6`; labels ` <3`, `  4.5`, `>=6`, the middle interval named by its midpoint, leading spaces dropped in the covariance tables), `age(2.5, 5, 7.5)` and `age(4 to 8 by 4)`; intervals are closed on the left; an exact variance tie 1.094375 prints 1.09438.
 * Invented data. Expected output: SAS 9.4 / SAS/STAT 15.4 listing of this exact program
 * (reference run, 2026-11-29), not opensas output.
 */
options nosyntaxcheck obs=max firstobs=1 nodate nonumber nocenter linesize=160 pagesize=max nostimer nofullstimer validvarname=v7 validmemname=compatible locale=en_US;
title; footnote;
ods _all_ close;
ods listing;
ods graphics off;
data d;
input time status age sex $;
datalines;
1 1 3 F
2 0 6 M
2 1 7 F
4 1 2 M
5 0 9 F
1 0 4 M
3 1 5 F
4 1 8 M
6 0 1 F
7 1 10 M
;
run;
proc lifetest data=d;
time time*status(0);
strata age(3,6);
run;
proc lifetest data=d notable;
time time*status(0);
strata age(2.5, 5, 7.5);
run;
proc lifetest data=d notable;
time time*status(0);
strata age(4 to 8 by 4);
run;
