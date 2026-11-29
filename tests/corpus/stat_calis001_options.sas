/* expect-rc: 1
 * STAT-CALIS-001 basic PROC CALIS options, each compared with a SAS 9.4 /
 * SAS/STAT 15.4 listing of this invented data (batched reference run
 * 2026-11-29): NOBS= (N Obs in Dataset / N Obs Used, n = NOBS - 1, also
 * with FREQ and BY), VARDEF=N / WDF / WGT / DF (divisors N, sum of weights
 * - 1, sum of weights; fit multiplier N - 1 for DF/WDF, N for N/WGT),
 * NOPRINT (no listing), COVARIANCE, CORR (correlation analysis with the
 * Raw Residual Matrix page), COV with CORR (SAS WARNING, CORR wins), data
 * set options on DATA= (WHERE=/KEEP=, FIRSTOBS=/OBS=/RENAME=). Where the
 * true gradient is exactly zero SAS prints residue (about 1E-15); the
 * exact 0 is accepted (user decision 2026-11-29). Expected = SAS listing
 * with those tokens set to 0 and without the step-separator blank lines.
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
title 'A1 nobs=30';
proc calis data=s nobs=30; path y <=== x; run;
title 'A2 vardef=n';
proc calis data=s vardef=n; path y <=== x; run;
title 'A3 vardef=wdf weight';
proc calis data=s vardef=wdf; path y <=== x; weight w; run;
title 'A4 vardef=wgt weight';
proc calis data=s vardef=wgt; path y <=== x; weight w; run;
title 'A5 vardef=n freq';
proc calis data=s vardef=n; path y <=== x; freq f; run;
title 'A6 noprint';
proc calis data=s noprint; path y <=== x; run;
title 'A7 cov';
proc calis data=s covariance; path y <=== x z; run;
title 'A8 corr';
proc calis data=s corr; path y <=== x z; run;
title 'A10 dsopt where keep';
proc calis data=s(where=(x>2) keep=y x); path y <=== x; run;
title 'A11 dsopt firstobs obs rename';
proc calis data=s(firstobs=2 obs=11 rename=(z=zz)); path y <=== x zz; run;
title 'A12 nobs vardef=n corr';
proc calis data=s nobs=20 vardef=n corr; path y <=== x; run;
title 'A13 vardef=df explicit';
proc calis data=s vardef=df; path y <=== x; run;
title 'A14 nobs with freq';
proc calis data=s nobs=50; path y <=== x; freq f; run;
title 'A15 vardef=wdf no weight';
proc calis data=s vardef=wdf; path y <=== x; run;
title 'A16 by g nobs';
proc calis data=s nobs=9; path y <=== x; by g; run;
title 'A18 corr cov both';
proc calis data=s corr cov; path y <=== x; run;
