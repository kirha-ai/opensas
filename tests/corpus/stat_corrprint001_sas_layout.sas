/* STAT-CORRPRINT-001: SAS 9.4 PROC CORR listing layout (variable line,
 * SSCP/CSSCP/Covariance matrices, simple statistics, Pearson table with
 * p-values and N in the title) for the verified shape. Invented data;
 * expected output is the SAS 9.4 run of this exact program. */
options nodate nonumber nocenter linesize=160 pagesize=max;
title; footnote;
data a; input p q r; datalines;
0.011 0.52 -3
0.024 0.31 -1
0.019 0.47 -4
0.033 0.12 2
0.041 0.20 1
;
proc corr data=a cov csscp sscp; var p q r; run;
data h; input ht wtkg8 age; datalines;
1.5 50 20
1.6 61 25
1.7 66 31
1.8 80 28
1.9 79 40
;
proc corr data=h cov; var ht wtkg8 age; run;
data s;
 input x z y;
 datalines;
1 1 4
2 1 6
3 2 7
4 1 9
5 3 13
6 2 12
7 4 17
8 3 19
9 5 20
10 3 23
11 5 25
12 4 24
;
proc corr data=s sscp csscp; var x z y; run;
proc corr data=s; var y x; run;
