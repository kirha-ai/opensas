/* STAT-COMMON-023: EFFECT SPLINE bases and knot methods through PROC GLMSELECT
 * SELECTION=NONE (S154 Chapter 20, physical pp.434-443). Expected listing is
 * the real SAS 9.4 output of this program. Invented data.
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
title; footnote;
ods graphics off;
data sample;
 input x z y @@;
 datalines;
1 1 4 2 1 6 3 2 7 4 1 9 5 3 13 6 2 12 7 4 17 8 3 19 9 5 20 10 3 23 11 5 25 12 4 24
;
run;
data withmiss;
 set sample end=last;
 output;
 if last then do; x=13; y=.; output; x=.; y=30; output; end;
run;
proc glmselect data=sample; effect sp=spline(x); model y=sp / selection=none; run;
proc glmselect data=sample; effect sp=spline(x / degree=1 knotmethod=list(3 5.5 9)); model y=sp / selection=none; run;
proc glmselect data=sample; effect tp=spline(x / basis=tpf(noint) degree=2 knotmethod=equal(2)); model y=tp / selection=none; run;
proc glmselect data=sample; effect nc=spline(x / naturalcubic basis=tpf(noint) knotmethod=percentiles(4)); model y=nc / selection=none; run;
proc glmselect data=sample; effect db=spline(x / databoundary degree=2 knotmethod=rangefractions(.25 .5)); model y=db / selection=none; run;
proc glmselect data=sample; effect nc=spline(x / naturalcubic degree=2); model y=nc / selection=none; run;
proc glmselect data=withmiss; effect sp=spline(x / degree=1 knotmethod=equal(1)); model y=sp / selection=none; run;
proc glmselect data=sample; effect sp=spline(x / degree=2 knotmin=-3 knotmax=20 knotmethod=listwithboundary(-2 0 4 8 13 15)); model y=sp / selection=none; run;
