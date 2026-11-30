/* expect-rc: 1
   STAT-SIM2D-005 (SIM2D Theoretical Development / Computational Details,
   SAS/STAT 15.4 pp.9338-9342). Data: invented. Expected listing = SAS 9.4.
   1. Each VAR= conditions on its own nonmissing observations (n = 4 for a,
      3 for b, p.9341) with one shared grid.
   2. Computational Details: the data-data solve is singular when a pivot is
      below SINGULAR= (default 1E-8) times C_z(0): near pair at h = 2.1E-3
      (pivot/C_z(0) = 9.80E-9) is the singular (Data-Data) ERROR (user error,
      rc 1), h = 2.15E-3 (1.027E-8) simulates. That near-singular solve has
      kappa ~ 3.9E8, so values are printed to 2 decimals only (forward error
      ~ 1E-4 absolute, every SAS value at least 0.002 from a rounding edge).
   3. SINGULAR=1E-6 scales the same way: h = 1.5E-2 (pivot/C_z(0) = 5.0E-7)
      is the ERROR, h = 2.5E-2 (1.39E-6) simulates (kappa ~ 2.9E6, printed to
      3 decimals, every SAS value at least 3E-4 from a rounding edge). */
options nosyntaxcheck nodate nonumber nocenter linesize=160 pagesize=max;
data m; input x y a b; datalines;
0 0 1 3
1 0 2 .
0 1 1.5 2
2 2 1 1
;
proc sim2d data=m outsim=mo;
coordinates xc=x yc=y;
simulate var=a numreal=1 seed=7 scale=2 range=1 form=gauss;
mean 1;
simulate var=b numreal=1 seed=7 scale=2 range=1 form=gauss;
mean 1;
grid x=0.5 y=0.5;
run;
data near; x=0; y=0; z=1; output; x=2.1e-3; z=2; output; run;
proc sim2d data=near outsim=bad noprint;
coordinates xc=x yc=y;
simulate var=z numreal=2 seed=5 scale=2 range=30 form=gauss;
mean 1.2;
grid x=10 y=0 to 1;
run;
data near; x=0; y=0; z=1; output; x=2.15e-3; z=2; output; run;
proc sim2d data=near outsim=ok noprint;
coordinates xc=x yc=y;
simulate var=z numreal=2 seed=5 scale=2 range=30 form=gauss;
mean 1.2;
grid x=10 y=0 to 1;
run;
data near; x=0; y=0; z=1; output; x=1.5e-2; z=2; output; run;
proc sim2d data=near outsim=bad6 noprint;
coordinates xc=x yc=y;
simulate var=z numreal=2 seed=5 scale=2 range=30 form=gauss singular=1e-6;
mean 1.2;
grid x=10 y=0 to 1;
run;
data near; x=0; y=0; z=1; output; x=2.5e-2; z=2; output; run;
proc sim2d data=near outsim=ok6 noprint;
coordinates xc=x yc=y;
simulate var=z numreal=2 seed=5 scale=2 range=30 form=gauss singular=1e-6;
mean 1.2;
grid x=10 y=0 to 1;
run;
/* One PUT step: consecutive FILE PRINT steps add a Base page-break line. */
data _null_; file print; set mo(in=inm) ok ok6(in=in6);
if inm then put "M " label= varname= gxc= gyc= svalue= 12.10;
else if in6 then put "S " _iter_= gxc= gyc= svalue= 7.3;
else put "N " _iter_= gxc= gyc= svalue= 7.2;
run;
