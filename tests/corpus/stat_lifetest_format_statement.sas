/* STAT-LIFETEST-001: a procedure FORMAT statement on a character STRATA variable: levels print and order by the formatted values (Female, Male) in the 8-wide strata column.
 * Invented data. Expected output: SAS 9.4 / SAS/STAT 15.4 listing of this exact program
 * (batched reference run, 2026-11-28), not opensas output.
 */
options nosyntaxcheck obs=max firstobs=1 nodate nonumber nocenter linesize=160 pagesize=max nostimer nofullstimer validvarname=v7 validmemname=compatible locale=en_US;
title; footnote;
ods _all_ close;
ods listing;
ods graphics off;
proc format; value $sx 'F'='Female' 'M'='Male'; run;
data h;
input time status sex $;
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
proc lifetest data=h;
time time*status(0);
strata sex;
format sex $sx.;
run;
