/* STAT-LIFETEST-001: several STRATA variables: strata are the combinations of the levels (formatted numeric, unformatted numeric and character variables), ordered variable by variable in statement order while numeric variables are displayed before character ones; numbered stratum headings, one censoring-summary column per variable, numbered rank and covariance tables and the Legend for Strata table; a stratum whose single event has survival 0 has missing quartile limits.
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
input time status grp sex $ site arm $;
format grp Rx.;
datalines;
1 1 1 F 2 B
2 0 1 M 1 A
2 1 1 F 1 B
4 1 1 M 2 A
5 0 1 F 1 A
1 0 0 M 2 B
3 1 0 F 1 A
4 1 0 M 1 B
6 0 0 F 2 B
7 1 0 M 2 A
;
run;
proc lifetest data=d;
time time*status(0);
strata grp sex;
run;
proc lifetest data=d notable;
time time*status(0);
strata arm sex;
run;
proc lifetest data=d notable;
time time*status(0);
strata site sex;
run;
proc lifetest data=d notable;
time time*status(0);
strata sex site;
run;
