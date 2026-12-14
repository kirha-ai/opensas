/* STAT-PLAN-003: OUTPUT OUT= of plans with PERM and COMB factors (outer PERM
 * over a nested RANDOM factor; PERM 3 of 4 nested in an ORDERED factor; a
 * COMB treatment). Expected rows: SAS 9.4 (SAS/STAT 15.4) runs of these
 * exact statements.
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
title;
proc plan seed=27371; factors a=3 perm b=2 / noprint; output out=o6; run;
proc plan seed=1; factors a=8 ordered b=3 of 4 perm / noprint; output out=d2; run;
proc plan seed=5; factors a=4 ordered b=2 / noprint; treatments t=2 of 4 comb; output out=e1; run;
data _null_; file print; set o6; put 'o6 ' a b; run;
data _null_; file print; set d2; put 'd2 ' a b; run;
data _null_; file print; set e1; put 'e1 ' a b t; run;
