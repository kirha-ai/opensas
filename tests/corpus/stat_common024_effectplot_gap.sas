/* expect-rc: 2
 * STAT-COMMON-024: with ODS Graphics on, the FitPlot graph (and its ODS
 * OUTPUT FitPlot= data) is not rendered: after the listing SAS also prints,
 * the step ends in a D-009 gap instead of a silently missing graph. Other
 * plot-types, AT lists that panel, OBS/CLI/ILINK and BY/FREQ/WEIGHT stay gaps.
 * Invented data.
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
proc genmod data=sample; model y=x z / dist=normal; effectplot fit(x=x); run;
proc genmod data=sample; model y=x z / dist=normal; effectplot contour(x=x y=z); run;
proc genmod data=sample; model y=x z / dist=normal; effectplot fit(x=x) / obs; run;
proc genmod data=sample; model y=x z / dist=normal; effectplot fit(x=x) / at(z=1 4); run;
proc genmod data=sample; by group; model y=x z / dist=normal; effectplot fit(x=x); run;
ods graphics off;
