/* STAT-NLIN-001: PROC NLIN BY groups with a missing dependent value in each group
   (Read/Used/Missing per group; NOCENTER BY line).
   Expected: the listing of this program from a SAS 9.4 (SAS/STAT 15.4) run
   on 2026-11-29, title lines dropped. Data: the chapter's Getting Started
   enzyme sample or invented. */
options nosyntaxcheck obs=max firstobs=1 nodate nonumber nocenter linesize=160 pagesize=max nostimer nofullstimer validvarname=v7 validmemname=compatible locale=en_US;
title; footnote;
data grp2;
input g $ x y @@;
datalines;
a 1 2.9 a 2 5.1 a 3 . a 4 7.2 a 5 8.8
b 1 1.1 b 2 . b 3 2.7 b 4 4.2 b 5 4.9
;
proc nlin data=grp2;
by g;
parms b=1 c=1;
model y = b*x**c;
run;
