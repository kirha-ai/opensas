/* STAT-VARIOGRAM-001: variable roles, defaults and observation rules on
 * invented data, against a SAS 9.4 reference run of this program: default
 * NHCLASSES=10, two VAR variables (per-variable listings), the default VAR
 * list (all numeric non-coordinate variables, "for <var>" titles), missing
 * VAR values excluded per variable (Used 6 of 7, one warning per step), ID,
 * LAGTOLERANCE= (and its reset above LAGD/2), ALPHA=, ROBUST and CL alone
 * and together, empty lag classes, an empty DATA= set (warning, no output),
 * NOPRINT, PLOTS= without ODS Graphics (warning, no threshold rows) and two
 * BY groups. Invented data.
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
ods graphics off;
title 'Q';
data a; input x y z w; datalines;
0 0 1 5
1 0 2 .
0 2 4 7
3 1 . 2
2 2 3 1
5 1 5 5
4 4 6 3
;
proc variogram data=a;
compute novariogram;
coordinates xc=x yc=y;
var z;
run;
proc variogram data=a;
compute novariogram nhc=4;
coordinates xc=x yc=y;
var z w;
run;
proc variogram data=a;
compute lagd=1 maxlag=3 robust cl alpha=0.1;
coordinates xc=x yc=y;
run;
proc variogram data=a;
compute lagd=1 maxlag=3 lagtol=0.25;
coordinates xc=x yc=y;
var z;
id w;
run;
data e; set a; if x>100; run;
proc variogram data=e;
compute novariogram;
coordinates xc=x yc=y;
var z;
run;
proc variogram data=a noprint;
compute novariogram;
coordinates xc=x yc=y;
var z;
run;
proc variogram data=a;
compute lagd=1 maxlag=3 lagtol=0.6;
coordinates xc=x yc=y;
var z;
run;
proc variogram data=a plots=pairs(thr=2);
compute novariogram nhc=4;
coordinates xc=x yc=y;
var z;
run;
proc variogram data=a;
compute lagd=1 maxlag=3 robust;
coordinates xc=x yc=y;
var z;
run;
proc variogram data=a;
compute lagd=1 maxlag=3 cl;
coordinates xc=x yc=y;
var z;
run;
data b; set a; g=1; output; g=2; z=z*2; output; run;
proc sort data=b; by g; run;
proc variogram data=b;
by g;
compute lagd=1 maxlag=2;
coordinates xc=x yc=y;
var z;
run;
