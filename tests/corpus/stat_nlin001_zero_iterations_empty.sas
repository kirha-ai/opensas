/* expect-rc: 1
   STAT-NLIN-001: PROC NLIN convergence at the starting values (0 iterations: RPC and Object
   missing; one-parameter correlation-matrix title) and an empty input data
   set (log WARNING, no listing).
   Expected: the listing of this program from a SAS 9.4 (SAS/STAT 15.4) run
   on 2026-11-29, title lines dropped. Data: the chapter's Getting Started
   enzyme sample or invented. */
options nosyntaxcheck obs=max firstobs=1 nodate nonumber nocenter linesize=160 pagesize=max nostimer nofullstimer validvarname=v7 validmemname=compatible locale=en_US;
title; footnote;
data z0;
input x y @@;
datalines;
1 1 1 3 2 3 2 5
;
data ex;
input x y @@;
datalines;
1 2 2 4 3 6
;
data empty;
set ex;
stop;
run;
proc nlin data=z0;
parms b=2;
model y = b*x;
run;
proc nlin data=empty;
parms b=1;
model y = b*x;
run;
