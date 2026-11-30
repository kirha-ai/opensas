/* expect-rc: 2
   STAT-NLIN-001 boundary: a METHOD=MARQUARDT iteration that must increase lambda; SAS steps
   differ from the documented lambda update.
   SAS 9.4 runs this program (2026-11-29); opensas cannot reproduce the
   listing, so the step must fail visibly (D-009 gap) and print nothing.
   Data: the chapter enzyme sample or invented. */
options nosyntaxcheck obs=max firstobs=1 nodate nonumber nocenter linesize=160 pagesize=max nostimer nofullstimer validvarname=v7 validmemname=compatible locale=en_US;
title; footnote;
data dec;
input x y @@;
datalines;
0 10.2 1 7.9 2 6.1 3 5.2 4 4.4 5 3.8 6 3.7 7 3.3
;
proc nlin data=dec method=marquardt;
parms a=0 b=1 c=2;
model y = a + b*exp(-c*x);
run;
