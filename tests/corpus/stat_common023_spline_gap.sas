/* expect-rc: 2
 * STAT-COMMON-023: spline-effect forms whose SAS result is not verified fail
 * visibly (D-009 gap) without a partial listing: MULTISCALE with DEGREE=3,
 * KNOTMAX= beyond the maximum with DEGREE=1, PERCENTILELIST(100), a constant
 * spline variable, GLMSELECT spline paths outside SELECTION=NONE, and a step
 * mixing a spline EFFECT with a collection EFFECT. Invented data.
 */
options nosyntaxcheck linesize=160;
data sample;
 input x y @@;
 datalines;
1 4 2 6 3 7 4 9 5 13 6 12 7 17 8 19 9 20 10 23 11 25 12 24
;
run;
proc glmselect data=sample; effect sp=spline(x / knotmethod=multiscale); model y=sp / selection=none; run;
proc glmselect data=sample; effect sp=spline(x / degree=1 knotmax=20); model y=sp / selection=none; run;
proc glmselect data=sample; effect sp=spline(x / degree=1 knotmethod=percentilelist(50 100)); model y=sp / selection=none; run;
proc glmselect data=sample; effect sp=spline(x); model y=sp; run;
proc glmselect data=sample; effect sp=spline(x / details); model y=sp / selection=none; run;
data two; set sample; z=13-x; run;
proc glmselect data=two; effect sp=spline(x); effect both=collection(x z); model y=sp both / selection=none; run;
proc glmselect data=two; effect both=collection(x z); effect sp=spline(x); model y=both sp / selection=none; run;
data flat; x=3; y=1; output; y=2; output; y=4; output; run;
proc glmselect data=flat; effect sp=spline(x / degree=1); model y=sp / selection=none; run;
