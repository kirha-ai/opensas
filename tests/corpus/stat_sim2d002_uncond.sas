/* STAT-SIM2D-002: unconditional and multiple SIMULATE statements, each case
   a SAS 9.4 reference run of this program: no DATA= (unconditional only,
   _LAST_ ignored, no VARNAME column); DATA= with a SIMULATE without VAR=
   and a nugget; every VAR= value missing (WARNING, unconditional); a
   labelled conditional SIMULATE with its MEAN followed by a labelled
   unconditional one (own SEED= stream each, titles " for <label>"); BY
   groups with two SIMULATE statements (each stream continues across the
   groups); duplicate labels with VAR= names of different lengths. The
   listings are the reference listings; the PUT lines are the reference
   run's values in 15.10 (none lies near a rounding boundary); one PUT
   step lists D and F (consecutive PUT pages are a Base layout question).
   Data: invented. */
options nodate nonumber nocenter linesize=160 pagesize=max;
title;
data one; input x y z; datalines;
0 0 1
3 1 2.5
1 4 0.5
;
data three; input x y z; datalines;
0 0 .
3 1 .
;
data four; input g x y z; datalines;
1 0 0 1
1 3 1 2.5
2 1 4 0.5
2 2 2 3
;
data one2; set one; zlongername = z * 2; run;
proc sim2d outsim=a;
simulate numreal=2 seed=4321 scale=2 range=3 form=gauss;
mean 1;
grid x=0 to 2 y=0 1;
run;
data _null_; set a; file print; put label $5. _iter_ 2. gxc 5.1 gyc 5.1 svalue 15.10; run;
proc sim2d data=one outsim=b;
coordinates xc=x yc=y;
simulate numreal=1 seed=4321 scale=2 range=3 form=gauss nugget=0.1;
grid x=0 1 y=0;
run;
data _null_; set b; file print; put label $5. varname $3. _iter_ 2. gxc 5.1 gyc 5.1 svalue 15.10; run;
proc sim2d data=three outsim=c;
coordinates xc=x yc=y;
simulate var=z numreal=1 seed=4321 scale=2 range=3 form=gauss;
mean 1;
grid x=0 1 y=0;
run;
data _null_; set c; file print; put label $5. varname $3. _iter_ 2. gxc 5.1 gyc 5.1 svalue 15.10; run;
proc sim2d data=one outsim=d;
coordinates xc=x yc=y;
first: simulate var=z numreal=2 seed=4321 scale=2 range=3 form=gauss;
mean 1;
longerlabel: sim numreal=1 seed=99 scale=1 range=2 form=gau;
grid x=0 1 y=0 1;
run;
proc sim2d data=four outsim=f noprint;
by g;
coordinates xc=x yc=y;
simulate var=z numreal=1 seed=777 scale=2 range=3 form=gauss;
simulate numreal=1 seed=55 scale=1 range=2 form=gau;
mean 2;
grid x=0 1 y=0;
run;
data _null_; set d f; file print; put g 2. label $12. varname $3. _iter_ 2. gxc 5.1 gyc 5.1 svalue 15.10; run;
proc sim2d data=one2 outsim=j;
coordinates xc=x yc=y;
aa: simulate var=z numreal=1 seed=4321 scale=2 range=3 form=gauss;
aa: simulate var=zlongername numreal=1 seed=4321 scale=2 range=3 form=gauss;
grid x=0 y=0;
run;
data _null_; set j; file print; put label $3. varname $12. _iter_ 2. gxc 5.1 gyc 5.1 svalue 15.10; run;
