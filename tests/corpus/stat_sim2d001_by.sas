/* STAT-SIM2D-001: BY groups, a missing VAR= value (WARNING, excluded from
   Observations Used), an ID variable, and the random stream continuing from
   one BY group into the next; OUTSIM= with the BY variable after SVALUE.
   Expected listing = a SAS 9.4 reference run of this program, except that
   the BY line uses opensas's shared centered BY-line layout (SAS under
   NOCENTER prints it flush left; a Base listing difference).
   The PUT lines are the reference run's BEST16. values rounded to 10
   decimals (none lies near a rounding boundary).
   Data: invented. */
options nodate nonumber nocenter linesize=160 pagesize=max;
title;
data pts; input g x y z id $; datalines;
1 0 0 1 a
1 1 0 2 b
1 0 1 3 c
1 1 1 4 d
1 2 2 5 e
2 0 0 5 f
2 2 0 7 g
2 1 1 . h
2 3 1 6 i
;
proc sim2d data=pts outsim=s1;
coordinates xc=x yc=y;
simulate var=z numreal=2 seed=123 scale=2 range=1 form=gauss;
mean 3;
grid x=0.5,2 y=0.5;
by g;
id id;
run;
data _null_; set s1; file print; put g 2. +1 label $4. +1 varname $1. _iter_ 2. gxc 5.1 gyc 5.1 svalue 15.10; run;
