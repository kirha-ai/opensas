/* STAT-NLIN-001: the default METHOD=GAUSS on a one-parameter model through
   the origin (formerly a loud gap). Expected: the listing of this program's
   PROC NLIN step from a SAS 9.4 (SAS/STAT 15.4) run on 2026-11-29 (one
   Gauss-Newton step to the least-squares point). Data: invented. */
options nocenter;
title;
data growth;
input x y @@;
datalines;
1 2.1 2 3.9 3 6.2 4 7.8 5 10.1
;
proc nlin data=growth;
parms b=1;
model y = b*x;
run;
