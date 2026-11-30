/* expect-rc: 2
   STAT-SIM2D-001 boundary: a grid point 6.03e-7 from a datum (no nugget,
   SCALE=2, RANGE=1) has a conditional variance of about 9.995E-13, strictly
   between the SAS-verified edges (9.962E-13 held at the kriging value,
   1.006E-12 varying). Whether SAS holds it is not verified, so it is a
   visible D-009 gap with no simulated values. Data: invented. */
options nodate nonumber nocenter linesize=160 pagesize=max;
data one; input x y z; datalines;
0 0 1
1 0 2
0 1 3
;
proc sim2d data=one outsim=o noprint;
coordinates xc=x yc=y;
simulate var=z numreal=2 seed=123 scale=2 range=1 form=gauss;
mean 3;
grid x=0.000000603 0.5 y=0;
run;
