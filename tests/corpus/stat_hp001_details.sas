/* STAT-HP-001: PERFORMANCE DETAILS (SAS/STAT 15.4 Chapter 21, p.558) in PROC
 * HPREG prints the Procedure Task Timing table after the analysis. Program:
 * tests/STAT15.4-oracle/STAT-HP-001 (invented data), plus the same request
 * with the options in the other order and no thread count. Expected: the
 * SAS 9.4 reference listing; the timing seconds and percents are opensas's
 * own measurements, so the assertions skip them and compare everything else.
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
data sample;
 input x z y group $ weight freq;
 datalines;
1 1 4 A 1 1
2 1 6 A 2 1
3 2 7 A 1 2
4 1 9 A 1 1
5 3 13 A 2 1
6 2 12 A 1 1
7 4 17 B 1 1
8 3 19 B 2 2
9 5 20 B 1 1
10 3 23 B 1 1
11 5 25 B 2 1
12 4 24 B 1 1
;
run;
proc hpreg data=sample; class group; model y=x z group;  performance nthreads=1 details; run;
proc hpreg data=sample; class group; model y=x z group;  performance details; run;
