/* expect-rc: 2
   STAT-NLIN-001 boundary: an exact fit (zero residual sum of squares).
   SAS 9.4 runs this program (2026-11-29); opensas cannot reproduce the
   listing, so the step must fail visibly (D-009 gap) and print nothing.
   Data: the chapter enzyme sample or invented. */
options nosyntaxcheck obs=max firstobs=1 nodate nonumber nocenter linesize=160 pagesize=max nostimer nofullstimer validvarname=v7 validmemname=compatible locale=en_US;
title; footnote;
data ex;
input x y @@;
datalines;
1 2 2 4 3 6
;
proc nlin data=ex;
parms b=1;
model y = b*x;
run;
