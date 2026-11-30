/* expect-rc: 1
   STAT-NLIN-001 Missing Values: a missing MODEL variable other than the
   dependent variable. SAS evaluates the model on the row, prints "Missing
   values were generated ... (rows) AT 1/(line):(column)" after the iteration
   history, and leaves the row out (Observations Missing). Positions: the root
   operator, or the `(` / `**` that takes the missing variable directly; with
   several, the first operation evaluated.
   Expected: the listing of this program from a SAS 9.4 (SAS/STAT 15.4) run
   on 2026-11-29 (the run's line numbers less the 36 lines its session
   wrapper prepends, checked against the run's log). rc 1: the MAXITER=1 step
   ends with WARNINGs. Data: invented. */
options nosyntaxcheck obs=max firstobs=1 nodate nonumber nocenter linesize=160 pagesize=max nostimer nofullstimer validvarname=v7 validmemname=compatible locale=en_US;
title; footnote;
data mx;
input x y z @@;
datalines;
1 2.1 1 2 3.9 . . 5.0 3 4 8.1 4 . . 5 5 9.8 6 3 6.2 7 6 11.7 8
;
proc nlin data=mx;
parms theta1=10 theta2=1;
model y = theta1*x/(theta2+x);
run;
proc nlin data=mx;
parms b=0.4;
model y = exp(b*x);
run;
proc nlin data=mx;
parms a=0 b=1 c=1;
model y = a + b*x**c;
run;
proc nlin data=mx;
parms a=1 b=1;
model y = a*x + b*z;
run;
proc nlin data=mx;
parms a=1 b=1;
model y = a+b*log(x);
run;
proc nlin data=mx;
parms b=1;
model y = -b*x;
run;
proc nlin data=mx;
parms a=1 b=1;
model y = a*x + b*log(x);
run;
proc nlin data=mx;
parms a=1 b=1;
model y = a*log(x) + x**b;
run;
proc nlin data=mx;
parms b=1 to 2 by 0.5;
model y = b*x;
run;
proc nlin data=mx maxiter=1;
parms theta1=1 theta2=1;
model y = theta1*x/(theta2+x);
run;
data gx;
input g x y @@;
datalines;
1 1 2.1 1 . 3.9 1 3 6.1 1 4 8.2 2 1 1.1 2 2 1.9 2 . 3.1 2 . 4.2 2 5 5.1
;
proc nlin data=gx;
by g;
parms b=1;
model y = b*x;
run;
