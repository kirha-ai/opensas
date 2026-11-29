/* expect-rc: 2
 * STAT-HPLOGISTIC-001: valid PROC HPLOGISTIC requests outside the verified
 * scope fail visibly with no listing: optimization and output options,
 * SELECTION (STAT-HP-004), OUTPUT, PERFORMANCE, model options, nested
 * effects, events/trials, a three-level response, a chi-square of 10000000
 * or more and an ill-scaled covariate. Invented data. (A character response,
 * an unused CLASS variable and CLASS*continuous interactions are verified
 * against SAS 9.4 by STAT-HPLOGISTIC-003, stat_hplogistic003_*.sas.)
 */
options nosyntaxcheck;
data d;
input y x c $ r $ t f;
datalines;
0 1 a u 2 1
1 2 b v 3 0
0 3 a u 2 2
1 4 b v 3 1
2 5 a u 4 1
;
data two;
set d;
if y < 2;
run;
data huge;
set two;
f = 20000000;
run;
proc hplogistic data=two gconv=1e-10; model y = x; run;
proc hplogistic data=two technique=newrap; model y = x; run;
proc hplogistic data=two itdetails; model y = x; run;
proc hplogistic data=two; model y = x; selection method=forward; run;
proc hplogistic data=two; model y = x; output out=o; run;
proc hplogistic data=two; model y = x; performance nthreads=2; run;
proc hplogistic data=two; model y = x / link=probit; run;
proc hplogistic data=two; class c r; model y = x(c r); run;
proc hplogistic data=two; model y/t = x; run;
proc hplogistic data=d; model y = x; run;
proc hplogistic data=huge; model y = x; freq f; run;
data tiny;
set two;
x = x / 100000;
run;
proc hplogistic data=tiny; model y = x; run;
