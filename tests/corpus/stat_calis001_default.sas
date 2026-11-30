/* STAT-CALIS-001: PROC CALIS default ML path analysis of a saturated
 * single-endogenous PATH model (the ticket reference case). Expected
 * listing = SAS 9.4 / SAS/STAT 15.4 reference, except the Optimization
 * Start gradients and Max Abs Gradient Element: SAS prints floating-point
 * residue (~1e-15) there, the mathematical value for a saturated model
 * (implied covariance == sample covariance) is exactly 0. Invented data.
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
proc calis data=sample; path y <=== x z; run;
