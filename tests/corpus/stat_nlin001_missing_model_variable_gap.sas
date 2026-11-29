/* expect-rc: 2
   STAT-NLIN-001 boundary: a missing value of a MODEL variable other than the dependent
   variable; SAS prints a missing-values NOTE with source positions in the
   listing (not reproduced).
   SAS 9.4 runs this program (2026-11-29); opensas cannot reproduce the
   listing, so the step must fail visibly (D-009 gap) and print nothing.
   Data: the chapter enzyme sample or invented. */
options nosyntaxcheck obs=max firstobs=1 nodate nonumber nocenter linesize=160 pagesize=max nostimer nofullstimer validvarname=v7 validmemname=compatible locale=en_US;
title; footnote;
data mx;
input x y @@;
datalines;
1 2.1 2 3.9 . 5.0 4 8.1 . . 5 9.8
;
proc nlin data=mx;
parms b=1;
model y = b*x;
run;
