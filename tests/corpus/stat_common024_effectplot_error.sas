/* expect-rc: 1
 * STAT-COMMON-024: EFFECTPLOT user errors (SAS 9.4 messages verified, see
 * src/stat/effectplot_tests.zig). Syntax errors stop the step before any
 * listing; with ODS Graphics on, the X= applicability check runs after the
 * fit, so the listing is printed first ("The X= variable must be a continuous
 * variable used in the model."). Invented data.
 */
options nosyntaxcheck nodate nonumber nocenter linesize=160 pagesize=max;
title;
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
ods graphics on;
proc genmod data=sample; model y=x z / dist=normal; effectplot fit(x=group); run;
proc genmod data=sample; model y=x z / dist=normal; effectplot fit(x=w); run;
proc genmod data=sample; model y=x z / dist=normal; effectplot fit(x=x z); run;
proc genmod data=sample; model y=x z / dist=normal; effectplot bogus(x=x); run;
proc genmod data=sample; model y=x z / dist=normal; effectplot fit(x=x) / bogus; run;
proc genmod data=sample; model y=x z / dist=normal; effectplot fit(x=x) / gridsize=0; run;
proc genmod data=sample; model y=x z / dist=normal; effectplot fit(x=x) / alpha=2; run;
ods graphics off;
