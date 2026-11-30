/* STAT-LIFETEST-001: STRATA / MISSING makes missing values strata levels exactly as the PROC MISSING option
 * (blank character level first); a missing level of a formatted numeric STRATA variable keeps its right-aligned
 * '.' under NOTABLE. ORDER=DATA on STRATA is a syntax error in SAS (user error, see the unit tests).
 * Invented data. Expected output: SAS 9.4 / SAS/STAT 15.4 listing of this exact program
 * (reference run, 2026-11-29), not opensas output.
 */
options nosyntaxcheck obs=max firstobs=1 nodate nonumber nocenter linesize=160 pagesize=max nostimer nofullstimer validvarname=v7 validmemname=compatible locale=en_US;
title; footnote;
ods _all_ close;
ods listing;
ods graphics off;
proc format; value Rx 1='Drug X' 0='Placebo'; run;
data d;
input time status grp sex $;
format grp Rx.;
datalines;
1 1 0 F
2 0 0 M
2 1 0 F
4 1 0 M
5 0 . F
1 0 1 M
3 1 1 .
4 1 1 M
6 0 1 F
7 1 1 M
3 1 . .
;
run;
title 'STRATA / MISSING';
proc lifetest data=d; time time*status(0); strata sex / missing; run;
title 'formatted missing level';
proc lifetest data=d notable; time time*status(0); strata grp / missing; run;
