/* STAT-SIM2D-004: SIMULATE covariance forms (EXP, SPH, CUB, PEN, SHE, GAU),
   nested models, geometric anisotropy (ANGLE= / RATIO=, one ANGLE= for all
   nestings), MDATA= (equivalent to the explicit n1), SINGULAR=, quadratic
   MEAN, MEAN QDATA= (default names; named variables, first row of two),
   unconditional SHE with a nugget. The expected listing is the SAS 9.4
   reference run of this program; the PUT values are that run's values in
   12.8 (none lies near a rounding boundary: opensas agrees with SAS's
   hex16. dumps to 1.2e-14). Data: invented. */
options nodate nonumber nocenter linesize=160 pagesize=max;
title;
data pts; input x y z @@; datalines;
0.3 0.4 1.2 2.5 0.9 -0.4 1.1 2.2 0.7
;
data md2; input scale range form $ nugget angle ratio smooth; datalines;
2 3 EXP 0.1 30 0.6 .
1 5 SPH 0.1 30 0.6 .
;
data q1; input const cx cy cxx cyy cxy; datalines;
1 0.5 0.2 0.01 0.02 0.03
;
data q2; input a b c; datalines;
1 0.5 0.2
3 9 9
;
proc sim2d data=pts outsim=o;
coordinates xc=x yc=y;
grid x=0 1.5 3 y=0 1.2;
e1: sim var=z numreal=1 seed=123 scale=2 range=3 form=exp;
s1: sim var=z numreal=1 seed=123 scale=2 range=3 form=sph;
c1: sim var=z numreal=1 seed=123 scale=2 range=3 form=cub;
p1: sim var=z numreal=1 seed=123 scale=2 range=3 form=pen;
h1: sim var=z numreal=1 seed=123 scale=2 range=3 form=she;
n1: sim var=z numreal=1 seed=123 scale=(2,1) range=(3,5) form=(exp,sph) nugget=0.1 angle=30 ratio=(0.6,0.6);
n2: sim var=z numreal=1 seed=123 mdata=md2;
a1: sim var=z numreal=1 seed=123 scale=2 range=3 form=gau angle=30 ratio=0.5;
a2: sim var=z numreal=1 seed=123 scale=(2,1) range=(3,5) form=(gau,exp) angle=(30,100) ratio=(0.5,0.8);
q1: sim var=z numreal=1 seed=123 scale=2 range=3 form=gau;
mean 1 + 0.5*x + 0.2*y + 0.01*x*x + 0.02*y*y + 0.03*x*y;
q2: sim var=z numreal=1 seed=123 scale=2 range=3 form=gau;
mean qdata=q1;
q3: sim var=z numreal=1 seed=123 scale=2 range=3 form=gau;
mean qdata=q2 const=a cy=b;
q4: sim var=z numreal=1 seed=123 scale=2 range=3 form=gau;
mean 2 - 0.5*y + 0.3*y*x;
g1: sim var=z numreal=1 seed=123 scale=2 range=3 form=gau singular=1e-4;
u1: sim numreal=1 seed=123 scale=2 range=3 form=she nugget=0.2;
gg: sim var=z numreal=1 seed=123 scale=(2,1) range=(3,5) form=(gau,gau);
sc: sim var=z numreal=1 seed=123 scale=(2,1) range=(3,5) form=(sph,cub);
se: sim var=z numreal=1 seed=123 scale=(2,1) range=(3,5) form=(she,exp) nugget=12.5;
run;
data _null_; set o; file print; put label $3. gxc 4.1 gyc 4.1 svalue 13.8; run;
