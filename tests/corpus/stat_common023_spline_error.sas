/* expect-rc: 1
 * STAT-COMMON-023: spline-effect user errors use the SAS 9.4 messages:
 * negative DEGREE=, RANGEFRACTIONS outside [0,1], too few LISTWITHBOUNDARY
 * knots, a LIST knot outside the data range, repeated natural cubic knots and
 * a character spline variable. Invented data.
 */
options nosyntaxcheck linesize=160;
data sample;
 input x y g $ @@;
 datalines;
1 4 a 2 6 a 3 7 a 4 9 b 5 13 b 6 12 b 7 17 a 8 19 a 9 20 b 10 23 b 11 25 a 12 24 b
;
run;
proc glmselect data=sample; effect sp=spline(x / degree=-1); model y=sp / selection=none; run;
proc glmselect data=sample; effect sp=spline(x / knotmethod=rangefractions(1.5)); model y=sp / selection=none; run;
proc glmselect data=sample; effect sp=spline(x / degree=2 knotmethod=listwithboundary(1 2)); model y=sp / selection=none; run;
proc glmselect data=sample; effect sp=spline(x / degree=1 knotmethod=list(0 6 15)); model y=sp / selection=none; run;
proc glmselect data=sample; effect sp=spline(x / naturalcubic knotmethod=list(3 3 8 10)); model y=sp / selection=none; run;
proc glmselect data=sample; effect sp=spline(g); model y=sp / selection=none; run;
