/* expect-rc: 1
 * BUG-glmmodunknownvar: a variable that is not in the input data set, named
 * in CLASS, MODEL (dependent or effect), BY, WEIGHT or FREQ, is a visible
 * ERROR naming the variable, never a crash. Message text is the SAS 9.4
 * wording: a name from a variable list is reported in upper case, a name in
 * a MODEL effect in the case it was typed. SAS reports every unknown name of
 * one CLASS list; here the first one stops the step. For CLASS, WEIGHT and
 * FREQ SAS deletes the statement and still writes OUTDESIGN=; here every
 * case stops the step and writes nothing, so a design built without the
 * statement the user asked for can never be mistaken for the requested one.
 * A later valid step still runs. Invented data.
 */
options nosyntaxcheck;
data t; do i=1 to 10; x=i; y1=i*2+mod(i,3); g=mod(i,2); output; end; run;
proc glmmod data=t outdesign=d1 noprint; class nosuch; model y1 = x; run;
proc glmmod data=t outdesign=d2 noprint; model nosuch = x; run;
proc glmmod data=t outdesign=d3 noprint; model y1 = NoSuch; run;
proc glmmod data=t outdesign=d4 noprint; by nosuch; model y1 = x; run;
proc glmmod data=t outdesign=d5 noprint; weight nosuch; model y1 = x; run;
proc glmmod data=t outdesign=d6 noprint; freq nosuch; model y1 = x; run;
proc glmmod data=t outdesign=d7 noprint; class g nosuch other; model y1 = g; run;
proc glmmod data=t outdesign=d8 noprint; model y1 nosuch = x; run;
proc glmmod data=t outdesign=d9 noprint; class g; model y1 = g*nosuch; run;
proc glmmod data=t outdesign=d10 noprint; class NoSuch_Var; model y1 = x; run;
%put d1=%sysfunc(exist(d1)) d2=%sysfunc(exist(d2)) d5=%sysfunc(exist(d5)) d10=%sysfunc(exist(d10));
title 'A valid step after the errors';
proc glmmod data=t outdesign=ok noprint; class g; model y1 = g x; run;
proc print data=ok(obs=3); run;
