/* expect-rc: 2
   STAT-SIM2D-001 / STAT-SIM2D-002 boundary: a BY group whose VAR= values
   are all missing. Without BY, SAS 9.4 simulates it unconditionally with a
   WARNING (implemented, stat_sim2d002_uncond.sas); inside a BY group the
   WARNING / BY-line placement and the type per group are not verified, so
   it is a visible D-009 gap with no simulated values. Data: invented. */
options nodate nonumber nocenter linesize=160 pagesize=max;
data pts; input g x y z; datalines;
1 0 0 1
1 1 0 2
2 0 0 .
2 1 0 .
;
proc sim2d data=pts outsim=u;
by g;
coordinates xc=x yc=y;
simulate var=z numreal=1 seed=5 scale=2 range=1 form=gauss;
mean 0;
grid x=0 y=0;
run;
