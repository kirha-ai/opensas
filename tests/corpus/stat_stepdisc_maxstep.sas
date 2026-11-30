/* STAT-STEPDISC-001 close-out: MAXSTEP= reached as the last variable enters
 * (C1) and on a removal step (C2), and MAXMACRO=0 (C3, a normal listing; SAS
 * still sets &_StdVar). Expected listing from a SAS 9.4 run of this program
 * (2026-11-29), minus the blank line SAS writes before each procedure's first
 * page (opensas convention). Invented data (the C2 rows are those of
 * stat_stepdisc_removal.sas).
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
data nums; input g y1 y2 @@; datalines;
1 1 2 1 2 3 1 3 3 1 2 1 2 5 4 2 6 6 2 5 5 2 7 4 3 9 1 3 8 2 3 9 3 3 10 2
;
title 'C1';
proc stepdisc data=nums maxstep=2; class g; var y1 y2; run;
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
title 'C2';
proc stepdisc data=r maxstep=5; class g; var x1-x4; run;
title 'C3';
proc stepdisc data=nums maxmacro=0; class g; var y1 y2; run;
%put MV4 &_StdVar | &_StdNumBys;
