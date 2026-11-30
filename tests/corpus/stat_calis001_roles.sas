/* expect-rc: 1
 * (rc 1: SAS writes "WARNING: n of m observations in data set WORK.S
 * omitted due to missing values." for the incomplete records; a reference
 * run of that warning exits 1, 2026-11-29.)
 * STAT-CALIS-001: PROC CALIS observation selection and variable roles,
 * each compared with a SAS 9.4 / SAS/STAT 15.4 listing of the same
 * invented data: listwise deletion of missing model values (N Records
 * Read 14 / Used 12), three exogenous variables (data-order variance and
 * covariance rows, alphabetical Variables in the Model), PATH order that
 * differs from data order, FREQ (N Obs = frequency sum, divisor N - 1),
 * WEIGHT (weighted moments, divisor N - 1) and BY groups. Gradients print
 * their exact value 0 where SAS prints rounding residue.
 */
options nosyntaxcheck nodate nonumber nocenter linesize=160 pagesize=max;
data s;
 input y x z group $ weight freq w;
 datalines;
4 1 1 A 1 1 3
6 2 1 A 2 1 1
7 3 2 A 1 2 4
9 4 1 A 1 1 1
13 5 3 A 2 1 5
12 6 2 A 1 1 9
17 7 4 B 1 1 2
19 8 3 B 2 2 6
20 9 5 B 1 1 5
23 10 3 B 1 1 3
25 11 5 B 2 1 5
24 12 4 B 1 1 8
. 13 4 B 1 1 7
26 . 4 B 1 1 7
;
title 'P2 k3';
proc calis data=s; path y <=== x z w; run;
title 'P3 order z x';
proc calis data=s; path y <=== z x; run;
title 'P4 freq';
proc calis data=s; path y <=== x z; freq freq; run;
title 'P5 weight';
proc calis data=s; path y <=== x z; weight weight; run;
title 'P6 by';
proc calis data=s; path y <=== x z; by group; run;
