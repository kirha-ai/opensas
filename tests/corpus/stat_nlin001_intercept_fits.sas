/* STAT-NLIN-001: PROC NLIN a model with an intercept (corrected-total ANOVA) under the
   default METHOD=GAUSS and under METHOD=MARQUARDT HOUGAARD.
   Expected: the listing of this program from a SAS 9.4 (SAS/STAT 15.4) run
   on 2026-11-29, title lines dropped. Data: the chapter's Getting Started
   enzyme sample or invented. */
options nosyntaxcheck obs=max firstobs=1 nodate nonumber nocenter linesize=160 pagesize=max nostimer nofullstimer validvarname=v7 validmemname=compatible locale=en_US;
title; footnote;
data dec;
input x y @@;
datalines;
0 10.2 1 7.9 2 6.1 3 5.2 4 4.4 5 3.8 6 3.7 7 3.3
;
proc nlin data=dec;
parms a=3 b=7 c=0.3;
model y = a + b*exp(-c*x);
run;
proc nlin data=dec method=marquardt hougaard;
parms a=3 b=7 c=0.3;
model y = a + b*exp(-c*x);
run;
