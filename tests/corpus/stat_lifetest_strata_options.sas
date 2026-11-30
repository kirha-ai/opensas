/* STAT-LIFETEST-001: STRATA / ORDER=INTERNAL keeps the unformatted level order of a formatted variable, ORDER=FORMATTED is the default; a repeated FREQ or WEIGHT statement is ignored (the first one wins, no message).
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
input time status grp sex $ n w;
format grp Rx.;
datalines;
1 1 1 F 2 1.5
2 0 1 M 1 2
2 1 1 F 1 1
4 1 1 M 3 0.5
5 0 1 F 1 1
1 0 0 M 2 1
3 1 0 F 1 2
4 1 0 M 1 1
6 0 0 F 2 1
7 1 0 M 1 1
;
run;
title 'ORDER=INTERNAL';
proc lifetest data=d notable;
time time*status(0);
strata grp / order=internal;
run;
title 'ORDER=FORMATTED';
proc lifetest data=d notable;
time time*status(0);
strata grp / order=formatted;
run;
title 'ORDER=INTERNAL, character';
proc lifetest data=d notable;
time time*status(0);
strata sex / order=internal;
run;
title 'FREQ twice';
proc lifetest data=d notable;
time time*status(0);
freq n;
freq w;
strata sex;
run;
title 'WEIGHT twice';
proc lifetest data=d notable;
time time*status(0);
weight w;
weight n;
strata sex;
run;
