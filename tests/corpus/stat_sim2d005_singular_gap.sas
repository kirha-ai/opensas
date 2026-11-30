/* expect-rc: 2
   STAT-SIM2D-005 remainder: a nonpositive SINGULAR= is not SAS-verified
   (the default 1E-8, 1E-6, 0.35, 0.4, 0.5 are, see stat_sim2d005_theory and
   sim2d005_tests.zig), so SINGULAR=0 stays a visible D-009 gap with no
   simulated values.
   Data: invented. */
options nodate nonumber nocenter linesize=160 pagesize=max;
data near; x=0; y=0; z=1; output; x=2.5e-2; z=2; output; run;
proc sim2d data=near outsim=o noprint;
coordinates xc=x yc=y;
simulate var=z numreal=2 seed=5 scale=2 range=30 form=gauss singular=0;
mean 1.2;
grid x=10 y=0 to 1;
run;
