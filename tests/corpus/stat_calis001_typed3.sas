/* expect-rc: 1
 * STAT-CALIS-001 TYPE= and edge cases, each compared with a SAS 9.4 /
 * SAS/STAT 15.4 listing of this invented data (reference run 2026-11-29):
 * a missing COV diagonal (ERROR naming the variable; a missing first
 * diagonal names the second variable), TYPE=UCORR without MEAN and an
 * incomplete CORR matrix (ERRORs), VARDEF=N/WDF/WGT with TYPE=UCOV, SSCP
 * and UCORR (divisor follows VARDEF=), a TYPE=SSCP N row that differs from
 * the Intercept count, a singular matrix in the last BY group and in
 * TYPE=COV input (two pages, ERROR, step stops), a BY group without usable
 * records (ERROR, next group analysed), NOBS=1 (first page, ERROR) and
 * NOBS=3, NOBS=0 (same ERROR). Exact-zero residue as in stat_calis001_options.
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
title 'F1 missdiag 3 vars z';
data c1(type=cov);
 input _type_ $ _name_ $ y x z;
 datalines;
N    .  12 12 12
MEAN .  15 6.5 2.8
COV  y  60 25 10
COV  x  25 13 4
COV  z  10 4 .
;
proc calis data=c1; path y <=== x z; run;
title 'F2 missdiag 3 vars y';
data c2(type=cov);
 input _type_ $ _name_ $ y x z;
 datalines;
N    .  12 12 12
MEAN .  15 6.5 2.8
COV  y  . 25 10
COV  x  25 13 4
COV  z  10 4 2
;
proc calis data=c2; path y <=== x z; run;
title 'F3 ucorr no mean';
data uc(type=ucorr);
 input _type_ $ _name_ $ y x;
 datalines;
N    .  12 12
USTD .  16.881943 7.4330344
UCORR y  1 0.97618
UCORR x  0.97618 1
;
proc calis data=uc; path y <=== x; run;
title 'F4 corr incomplete';
data r(type=corr);
 input _type_ $ _name_ $ y x;
 datalines;
N    .  12 12
MEAN .  15 6.5
STD  .  7.7459667 3.6055513
CORR y  1 .
CORR x  . 1
;
proc calis data=r; path y <=== x; run;
title 'F5 ucov vardef=n';
data u(type=ucov);
 input _type_ $ _name_ $ y x;
 datalines;
N    .  12 12
MEAN .  15 6.5
UCOV y  285 122.5
UCOV x  122.5 55.25
;
proc calis data=u vardef=n; path y <=== x; run;
title 'F6 sscp vardef=n';
data ss(type=sscp);
 input _type_ $ _name_ $ Intercept y x;
 datalines;
SSCP Intercept 12 179 78
SSCP y 179 3275 1454
SSCP x 78 1454 650
N . 12 12 12
;
proc calis data=ss vardef=n; path y <=== x; run;
title 'F7 sscp N differs';
data ss2(type=sscp);
 input _type_ $ _name_ $ Intercept y x;
 datalines;
SSCP Intercept 12 179 78
SSCP y 179 3275 1454
SSCP x 78 1454 650
N . 20 20 20
;
proc calis data=ss2; path y <=== x; run;
title 'F8 singular in by group';
data sb; set s; if g=2 then z=2*x; run;
proc calis data=sb; by g; path y <=== x z; run;
title 'F9 typed singular';
data cs(type=cov);
 input _type_ $ _name_ $ y x;
 datalines;
N    .  12 12
MEAN .  15 6.5
COV  y  4 2
COV  x  2 1
;
proc calis data=cs; path y <=== x; run;
title 'F10 by group none usable';
data bn; set s; if g=1 then y=.; run;
proc calis data=bn; by g; path y <=== x; run;
title 'F11 nobs 1';
proc calis data=s nobs=1; path y <=== x; run;
title 'F12 nobs 3';
proc calis data=s nobs=3; path y <=== x; run;
title 'F13 sscp vardef=wdf weight';
proc calis data=ss vardef=wdf; path y <=== x; run;
title 'F14 ucorr vardef=wgt';
data uc2(type=ucorr);
 input _type_ $ _name_ $ y x;
 datalines;
N    .  12 12
MEAN .  15 6.5
USTD .  16.881943 7.4330344
UCORR y  1 0.97618
UCORR x  0.97618 1
;
proc calis data=uc2 vardef=wgt; path y <=== x; run;
title 'D11 nobs 0';
proc calis data=s nobs=0; path y <=== x; run;
