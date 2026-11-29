/* STAT-CALIS-001 listing-field forms, each compared with a SAS 9.4 /
 * SAS/STAT 15.4 listing of this invented data (reference run 2026-11-29):
 * NOBS= of 1E6, 1E7 and 1E9 give standard errors below 0.001 (7 decimals
 * from 1E-5: 0.0001016; a 6-digit mantissa below: 7.72385E-6), t values
 * of 1E5 and more without decimals (127878, 1278783) and a Fit Summary
 * value column that widens (3712150196.3339). Exact-zero residue as in
 * stat_calis001_options.
 */
options nosyntaxcheck nodate nonumber nocenter linesize=160 pagesize=max;
data s;
 input y x z f w g;
 datalines;
4 1 1 1 1 1
6 2 1 1 2 1
7 3 2 2 1 1
9 4 1 1 1 1
13 5 3 1 2 1
12 6 2 3 1 1
17 7 4 1 1 2
19 8 3 2 2 2
20 9 5 1 1 2
23 10 3 1 1 2
25 11 5 1 2 2
24 12 4 1 1 2
;
title 'E2 nobs 1e6';
proc calis data=s nobs=1000000; path y <=== x z; run;
title 'E3 nobs 1e9';
proc calis data=s nobs=1000000000; path y <=== x; run;
title 'E5 nobs 1e7';
proc calis data=s nobs=10000000; path y <=== x; run;
