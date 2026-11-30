/* STAT-LIFETEST-001: analyses without STRATA: FREQ (15 units, 10-99 Number layout with Freq column), WEIGHT, ID (10 observations), NOTABLE and BY groups; titles repeat on every page.
 * Invented data. Expected output: SAS 9.4 / SAS/STAT 15.4 listing of this exact program
 * (batched reference run, 2026-11-28), not opensas output.
 */
options nosyntaxcheck obs=max firstobs=1 nodate nonumber nocenter linesize=160 pagesize=max nostimer nofullstimer validvarname=v7 validmemname=compatible locale=en_US;
title; footnote;
ods _all_ close;
ods listing;
ods graphics off;
data d; input time status grp sex $ age n w id $ x; datalines;
1 1 1 F 3 2 1.5 a1 1.5
2 0 1 M 6 1 2 a2 2.25
2 1 1 F 7 1 1 a3 .
4 1 1 M 2 3 0.5 a4 1.5
5 0 1 F 9 1 1 a5 2.25
1 0 0 M 4 2 1 b1 .
3 1 0 F 5 1 2 b2 1.5
4 1 0 M 8 1 1 b3 2.25
6 0 0 F 1 2 1 b4 1.5
7 1 0 M 10 1 1 b5 .
;
run;
title 'F1';
proc lifetest data=d; time time*status(0); freq n; run;
title 'F2';
proc lifetest data=d; time time*status(0); weight w; run;
title 'F3';
proc lifetest data=d; time time*status(0); id id; run;
title 'F4';
proc lifetest data=d notable; time time*status(0); run;
title 'F5';
proc sort data=d out=ds; by sex; run;
proc lifetest data=ds; by sex; time time*status(0); run;
