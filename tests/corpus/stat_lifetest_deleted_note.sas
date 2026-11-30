/* STAT-LIFETEST-001: observations dropped for missing time, censoring, weight, frequency (below 1) or strata values
 * give a listing NOTE after the censoring summary naming the roles present ("time or censoring", "time values",
 * singular "1 observation ... was deleted"); FREQ / NOTRUNCATE with integer values keeps the integer layout.
 * Invented data. Expected output: SAS 9.4 / SAS/STAT 15.4 listing of this exact program
 * (reference run, 2026-11-29), not opensas output.
 */
options nosyntaxcheck obs=max firstobs=1 nodate nonumber nocenter linesize=160 pagesize=max nostimer nofullstimer validvarname=v7 validmemname=compatible locale=en_US;
title; footnote;
ods _all_ close;
ods listing;
ods graphics off;
data d; input time status sex $ w f; datalines;
1 1 F 1 1
2 0 M 1 1
. 1 F 1 1
3 1 M . 1
4 1 F 1 0
5 1 M 2 1
2 . F 1 1
6 1 . 1 1
;
run;
title 'STRATA';
proc lifetest data=d; time time*status(0); strata sex; run;
title 'no STRATA';
proc lifetest data=d; time time*status(0); run;
title 'WEIGHT';
proc lifetest data=d; time time*status(0); weight w; run;
title 'WEIGHT and STRATA, NOTABLE';
proc lifetest data=d notable; time time*status(0); weight w; strata sex; run;
title 'no censoring variable';
proc lifetest data=d; time time; run;
title 'FREQ / NOTRUNCATE, integer values';
proc lifetest data=d; time time*status(0); freq f / notruncate; run;
title 'FREQ and STRATA, NOTABLE';
proc lifetest data=d notable; time time*status(0); freq f; strata sex; run;
