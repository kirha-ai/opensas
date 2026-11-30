/* STAT-LIFETEST-001: FREQ / NOTRUNCATE with fractional values: counts enter as reals (product limit, Greenwood
 * error, restricted mean, rank tests), 12-wide 4-decimal Number Failed/Left/Freq cells, BEST sums in the censoring
 * summary; tied events list the larger frequency first (also for integer FREQ values: unit block
 * `STAT-LIFETEST-001 tied events with FREQ list the larger frequency first`).
 * Source: S154 / Chapter 77 / FREQ Statement (PDF p. 5663).
 * Invented data. Expected output: SAS 9.4 / SAS/STAT 15.4 listing of this exact program
 * (reference run, 2026-11-29), not opensas output.
 */
options nosyntaxcheck obs=max firstobs=1 nodate nonumber nocenter linesize=160 pagesize=max nostimer nofullstimer validvarname=v7 validmemname=compatible locale=en_US;
title; footnote;
ods _all_ close;
ods listing;
ods graphics off;
data d;
input time status sex $ f;
datalines;
1 1 F 0.5
2 0 M 1.5
2 1 F 2.5
4 1 M 1
5 0 F 1.25
1 0 M 2
3 1 . 0.75
4 1 M 1
6 0 F 2
7 1 M 1
3 1 . 1
;
run;
title 'fractional freq';
proc lifetest data=d; time time*status(0); freq f / notruncate; run;
title 'fractional freq strata';
proc lifetest data=d; time time*status(0); freq f / notruncate; strata sex; run;
