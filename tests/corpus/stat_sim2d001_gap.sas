/* expect-rc: 2
   STAT-SIM2D-001 boundary: unconditional simulation (no VAR= in the
   SIMULATE statement, p.9316) is valid SAS whose random-stream order is
   not yet verified (STAT-SIM2D-002), so it is a visible D-009 gap with no
   simulated values. Data: invented. */
options nodate nonumber nocenter linesize=160 pagesize=max;
data pts; input x y z; datalines;
0 0 1
1 0 2
;
proc sim2d data=pts outsim=u;
coordinates xc=x yc=y;
simulate numreal=1 seed=5 scale=2 range=1 form=gauss;
mean 0;
grid x=0 y=0;
run;
