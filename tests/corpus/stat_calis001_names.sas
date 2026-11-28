/* STAT-CALIS-001: long variable names widen the PATH, variance,
 * covariance and Simple Statistics columns, and a FREQ-only one-path model
 * (compared with a SAS 9.4 / SAS/STAT 15.4 listing of the same invented
 * data; gradients print their exact value 0).
 */
options nosyntaxcheck nodate nonumber nocenter linesize=160 pagesize=max;
data s;
 input response x predictorlong w2 f;
 datalines;
4 1 1 3 1
6 2 1 1 2
7 3 2 4 1
9 4 1 1 3
13 5 3 5 1
12 6 2 9 1
17 7 4 2 1
19 8 3 6 2
20 9 5 5 1
23 10 3 3 1
25 11 5 5 1
24 12 4 8 1
;
proc calis data=s; path response <=== x predictorlong w2; run;
proc calis data=s; path x <=== w2; freq f; run;
