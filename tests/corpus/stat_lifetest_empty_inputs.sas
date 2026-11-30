/* STAT-LIFETEST-001: empty inputs: an input data set without observations
 * (with and without STRATA) writes "NOTE: No observations in data set
 * WORK.E." and a WHERE= data set option selecting nothing writes "NOTE: No
 * observations were selected from data set WORK.D.", each followed by "NOTE:
 * The SAS System stopped processing this step because of errors."; no
 * listing, exit status 0. Invented data. Expected output: SAS 9.4 / SAS/STAT
 * 15.4 listing of this exact program (reference run, 2026-11-29): empty.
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
data e;
set d;
stop;
run;
proc lifetest data=e;
time time*status(0);
strata sex;
run;
proc lifetest data=e;
time time*status(0);
run;
proc lifetest data=d(where=(time > 100));
time time*status(0);
strata sex;
run;
