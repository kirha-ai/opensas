/* STAT-STEPDISC-001 close-out: a stepwise removal that keeps variables in
 * the model (step 5 removes x2, step 6 lists it as a candidate again).
 * Expected listing from a SAS 9.4 run of this program (2026-11-29). The rows
 * are invented (pseudo-random, generated once and written out literally).
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
title "RM";
data r; input g x1-x4; datalines;
1 -2.39 1.20 -0.39 -0.22
1 -2.75 0.90 -0.02 -1.19
1 -0.96 0.69 0.41 0.30
1 0.70 3.18 -1.31 2.42
1 -0.28 0.50 1.77 0.15
1 -1.38 -0.38 1.25 -0.26
1 -0.93 0.10 2.28 -0.21
1 -1.16 1.96 -1.01 0.59
2 0.16 -1.22 3.21 0.24
2 -2.01 -0.05 2.01 -1.26
2 -2.77 -1.73 3.11 -2.04
2 -3.35 0.10 2.15 -2.06
2 -2.55 0.62 0.91 -1.06
2 -0.87 -0.69 2.84 -0.12
2 1.93 4.05 -0.92 3.33
2 -2.06 2.13 -1.36 0.04
3 0.24 -1.08 -1.20 -0.55
3 1.01 1.10 -3.56 1.08
3 1.28 -0.07 -2.18 0.58
3 -1.17 -2.18 -1.43 -1.71
3 2.09 -0.36 -2.85 1.72
3 -0.37 1.18 -3.11 -0.33
3 0.31 0.77 -3.92 0.27
3 2.56 0.38 -2.25 1.79
;
proc stepdisc data=r; class g; var x1-x4; run;
