/* STAT-NLIN-001 Missing Values: a missing value of a MODEL variable other
   than the dependent variable (formerly a loud gap). The rows are left out
   and the listing prints the missing-values NOTE at the root `*`.
   Expected: the listing of this program from a SAS 9.4 (SAS/STAT 15.4) run
   on 2026-11-29 (line number less the 36 lines the session wrapper
   prepends, checked against the run's log). Data: invented. */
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
