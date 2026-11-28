/* STAT-SIM2D-001 close-out, each case a SAS 9.4 reference run of the same
   program and data: an omitted MEAN statement (zero mean, bit-identical to
   MEAN 0); NUMREAL=0 (0 realizations listed, empty OUTSIM=); grid points on
   data locations without nugget (the datum is kept, the stream still
   advances, X outer / Y inner); BY DESCENDING and BY NOTSORTED groups with
   the stream continuing across groups (a PUT step separates the two
   listings: consecutive pages are a Base page-layout question). The listings are the reference
   listings; the PUT lines are the reference run's BEST16. values rounded to
   10 decimals (none lies near a rounding boundary).
   Data: invented. */
options nodate nonumber nocenter linesize=160 pagesize=max;
title;
data pts; input g x y z; datalines;
2 0 0 1
2 1 0 2
2 0 1 3
1 0 0 5
1 2 0 7
1 3 1 6
3 1 1 4
3 2 2 2
;
data one; set pts; where g=2; run;
proc sim2d data=one outsim=sc;
coordinates xc=x yc=y;
simulate var=z numreal=2 seed=123 scale=2 range=1 form=gauss;
grid x=0.5,2 y=0.5;
run;
data _null_; set sc; file print; put _iter_ 2. gxc 5.1 gyc 5.1 svalue 15.10; run;
proc sim2d data=one outsim=s0;
coordinates xc=x yc=y;
simulate var=z numreal=0 seed=5 scale=2 range=1 form=gauss;
mean 3;
grid x=0.5,2 y=0.5;
run;
proc sim2d data=one outsim=sd noprint;
coordinates xc=x yc=y;
simulate var=z numreal=2 seed=123 scale=2 range=1 form=gauss;
mean 3;
grid x=0,0.5 y=0,1;
run;
proc sort data=pts out=pd; by descending g; run;
proc sim2d data=pd outsim=se noprint;
coordinates xc=x yc=y;
simulate var=z numreal=1 seed=123 scale=2 range=1 form=gauss;
mean 3;
grid x=0.5 y=0.5;
by descending g;
run;
proc sim2d data=pts outsim=sn noprint;
coordinates xc=x yc=y;
simulate var=z numreal=1 seed=123 scale=2 range=1 form=gauss;
mean 3;
grid x=0.5 y=0.5;
by g notsorted;
run;
data _null_; set s0 sd; file print; put _iter_ 2. gxc 5.1 gyc 5.1 svalue 15.10; run;
data _null_; set se sn; file print; put g 2. _iter_ 2. gxc 5.1 gyc 5.1 svalue 15.10; run;
