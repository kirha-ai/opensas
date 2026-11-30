/* STAT-LIFETEST-001: MISSING with a numeric STRATA variable: the missing level prints as '.', is ordered first, and noninteger levels print in BEST12. (1.5, 2.25); one stratum has a single event (mean standard error missing); a repeated STRATA statement replaces the earlier one.
 * Invented data. Expected output: SAS 9.4 / SAS/STAT 15.4 listing of this exact program
 * (batched reference run, 2026-11-28), not opensas output.
 */
options nosyntaxcheck obs=max firstobs=1 nodate nonumber nocenter linesize=160 pagesize=max nostimer nofullstimer validvarname=v7 validmemname=compatible locale=en_US;
title; footnote;
ods _all_ close;
ods listing;
ods graphics off;
data m;
input time status x sex $;
datalines;
1 1 . F
2 0 1.5 M
2 1 . F
4 1 1.5 M
5 0 2.25 F
1 0 . M
3 1 1.5 F
4 1 2.25 M
6 1 1.5 F
7 0 2.25 M
0.5 1 . F
;
run;
proc lifetest data=m missing;
time time*status(0);
strata sex;
strata x;
run;
