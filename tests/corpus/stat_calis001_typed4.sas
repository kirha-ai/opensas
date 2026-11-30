/* expect-rc: 1
 * STAT-CALIS-001 rarer TYPE= shapes and edges, each compared with a SAS
 * 9.4 / SAS/STAT 15.4 listing of this invented data (reference run
 * 2026-11-29): missing diagonals (two missing, data order differing from
 * the model order, TYPE=CORR/UCOV/SSCP: SAS names the first missing one in
 * data order, the second variable when it is the first), incomplete
 * UCOV/SSCP/UCORR/FACTOR matrices (ERRORs), TYPE=UCORR without USTD (1,
 * NOTE; with every corrected diagonal negative: WARNINGs, first page,
 * "All variables are constant."), NOBS=1 with BY (each group: first page,
 * ERROR), one raw record (ERROR), a singular first BY group (step stops),
 * CORR residual matrix in data and VAR order, negative small standardized
 * estimates and t values, negative |t| >= 1E5, a 1E-7 R-square, a BY
 * group without records with NOBS=1. Exact-zero residue as in
 * stat_calis001_options.
 */
options nosyntaxcheck nodate nonumber nocenter linesize=160 pagesize=max;
data s;
 input y x z f w g;
 datalines;
4 1 1 1 1 1
6 2 1 1 2 1
7 3 2 2 1 1
9 4 1 1 1 1
13 5 3 1 2 1
12 6 2 3 1 1
17 7 4 1 1 2
19 8 3 2 2 2
20 9 5 1 1 2
23 10 3 1 1 2
25 11 5 1 2 2
24 12 4 1 1 2
;
title 'G1 two missing diag';
data c1(type=cov);
 input _type_ $ _name_ $ y x z;
 datalines;
N    .  12 12 12
MEAN .  15 6.5 2.8
COV  y  60 25 10
COV  x  25 . 4
COV  z  10 4 .
;
proc calis data=c1; path y <=== x z; run;
title 'G2 missdiag order differs';
data c2(type=cov);
 input _type_ $ _name_ $ x y z;
 datalines;
N    .  12 12 12
MEAN .  6.5 15 2.8
COV  x  13 25 4
COV  y  25 60 10
COV  z  4 10 .
;
proc calis data=c2; path y <=== x z; run;
title 'G3 missdiag order differs first';
data c3(type=cov);
 input _type_ $ _name_ $ x y z;
 datalines;
N    .  12 12 12
MEAN .  6.5 15 2.8
COV  x  . 25 4
COV  y  25 60 10
COV  z  4 10 2
;
proc calis data=c3; path y <=== x z; run;
title 'G4 corr missdiag';
data r1(type=corr);
 input _type_ $ _name_ $ y x;
 datalines;
N    .  12 12
MEAN .  15 6.5
STD  .  7.7459667 3.6055513
CORR y  1 0.8951
CORR x  0.8951 .
;
proc calis data=r1; path y <=== x; run;
title 'G5 ucov missdiag';
data u1(type=ucov);
 input _type_ $ _name_ $ y x;
 datalines;
N    .  12 12
MEAN .  15 6.5
UCOV y  285 122.5
UCOV x  122.5 .
;
proc calis data=u1; path y <=== x; run;
title 'G6 ucov incomplete';
data u2(type=ucov);
 input _type_ $ _name_ $ y x;
 datalines;
N    .  12 12
MEAN .  15 6.5
UCOV y  285 .
UCOV x  . 55.25
;
proc calis data=u2; path y <=== x; run;
title 'G7 sscp incomplete';
data ss(type=sscp);
 input _type_ $ _name_ $ Intercept y x;
 datalines;
SSCP Intercept 12 179 78
SSCP y 179 3275 .
SSCP x 78 . 650
;
proc calis data=ss; path y <=== x; run;
title 'G8 sscp missdiag';
data ss2(type=sscp);
 input _type_ $ _name_ $ Intercept y x;
 datalines;
SSCP Intercept 12 179 78
SSCP y 179 3275 1454
SSCP x 78 1454 .
;
proc calis data=ss2; path y <=== x; run;
title 'G9 ucorr no ustd ok';
data uc(type=ucorr);
 input _type_ $ _name_ $ y x;
 datalines;
N    .  12 12
MEAN .  0.5 0.2
UCORR y  1 0.6
UCORR x  0.6 1
;
proc calis data=uc; path y <=== x; run;
title 'G10 ucorr incomplete';
data uc2(type=ucorr);
 input _type_ $ _name_ $ y x;
 datalines;
N    .  12 12
MEAN .  15 6.5
USTD .  16.881943 7.4330344
UCORR y  1 .
UCORR x  . 1
;
proc calis data=uc2; path y <=== x; run;
title 'G11 factor incomplete';
data fa(type=factor);
 input _type_ $ _name_ $ y x;
 datalines;
N    .  12 12
MEAN .  15 6.5
STD  .  7.7459667 3.6055513
CORR y  1 .
CORR x  . 1
;
proc calis data=fa; path y <=== x; run;
title 'G12 nobs1 by';
proc calis data=s nobs=1; by g; path y <=== x; run;
title 'G13 raw n1';
data n1; set s; if _n_=1; run;
proc calis data=n1; path y <=== x; run;
title 'G14 singular first by';
data sb; set s; if g=1 then z=2*x; run;
proc calis data=sb; by g; path y <=== x z; run;
title 'G15 corr order differs';
proc calis data=s corr; path x <=== y z; run;
title 'G16 corr var order';
proc calis data=s corr; var z y x; path y <=== x z; run;
title 'G19 neg small t';
data nt2; set s; y = 30*w - 0.002*x; run;
proc calis data=nt2; path y <=== x; run;
title 'G20 neg big t';
data nb; set s; y = 30 - 2*x + mod(_n_,3); run;
proc calis data=nb nobs=1000000000; path y <=== x; run;
title 'G22 raw n0 by';
data b0; set s; if g=1 then y=.; run;
proc calis data=b0 nobs=1; by g; path y <=== x; run;
title 'D8 ucorr no ustd';
data uc(type=ucorr);
 input _type_ $ _name_ $ y x;
 datalines;
N    .  12 12
MEAN .  15 6.5
UCORR y  1 0.97618
UCORR x  0.97618 1
;
proc calis data=uc; path y <=== x; run;
