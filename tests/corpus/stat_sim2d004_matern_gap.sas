/* expect-rc: 2
   STAT-SIM2D-004 remainder: simulation with a MATERN structure (FORM=MAT
   with SMOOTH=, or an MDATA= row with FORM MAT) stays a visible D-009 gap
   with no listing and no simulated values: the Matern covariance needs
   K_nu, and a SAS 9.4 run segfaulted on a 6-point conditional Matern case.
   Data: invented. */
options nodate nonumber nocenter linesize=160 pagesize=max;
proc sim2d outsim=u;
simulate numreal=1 seed=5 scale=1 range=2 form=mat smooth=0.5;
grid x=0 1 y=0;
run;
