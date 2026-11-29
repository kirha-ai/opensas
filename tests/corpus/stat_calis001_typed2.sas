/* expect-rc: 1
 * STAT-CALIS-001 TYPE= and option edges, each compared with a SAS 9.4 /
 * SAS/STAT 15.4 listing of this invented data (batched reference run
 * 2026-11-29): TYPE=SSCP from a DATA step with and without the N row,
 * Raw Residual Matrix column widths for names of 5 to 9 characters,
 * TYPE=UCOV without MEAN (ERROR), an incomplete COV matrix (ERROR),
 * NOBS=-5 (ERROR), VARDEF=WGT with CORR on TYPE=CORR, a missing MEAN
 * entry (0, NOTE), N = 5 with two exogenous variables (no ECVI).
 * Exact-zero residue as in stat_calis001_options.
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
title 'D1 sscp only';
data ss(type=sscp);
 input _type_ $ _name_ $ Intercept y x;
 datalines;
SSCP Intercept 12 179 78
SSCP y 179 3275 1454
SSCP x 78 1454 650
N . 12 12 12
;
proc calis data=ss; path y <=== x; run;
title 'D2 sscp no N';
data ss2(type=sscp);
 input _type_ $ _name_ $ Intercept y x;
 datalines;
SSCP Intercept 12 179 78
SSCP y 179 3275 1454
SSCP x 78 1454 650
;
proc calis data=ss2; path y <=== x; run;
title 'D3 names 6 7 8';
data ln; set s; abcdef=y; abcdefg=x; abcdefgh=z; keep abcdef abcdefg abcdefgh; run;
proc calis data=ln corr; path abcdef <=== abcdefg abcdefgh; run;
title 'D4 names 9';
data l9; set s; abcdefghi=y; b=x; keep abcdefghi b; run;
proc calis data=l9 corr; path abcdefghi <=== b; run;
title 'D5 names 5';
data l5; set s; abcde=y; b=x; keep abcde b; run;
proc calis data=l5 corr; path abcde <=== b; run;
title 'D7 ucov no mean';
data u(type=ucov);
 input _type_ $ _name_ $ y x;
 datalines;
N    .  12 12
UCOV y  285 122.5
UCOV x  122.5 55.25
;
proc calis data=u; path y <=== x; run;
title 'D9 cov both offdiag missing';
data c(type=cov);
 input _type_ $ _name_ $ y x;
 datalines;
N    .  12 12
MEAN .  15 6.5
COV  y  60 .
COV  x  . 13
;
proc calis data=c; path y <=== x; run;
title 'D12 nobs neg';
proc calis data=s nobs=-5; path y <=== x; run;
title 'D13 corr vardef wgt typecorr';
data r(type=corr);
 input _type_ $ _name_ $ y x;
 datalines;
N    .  12 12
MEAN .  15 6.5
STD  .  7.7459667 3.6055513
CORR y  1 0.8951
CORR x  0.8951 1
;
proc calis data=r vardef=wgt corr; path y <=== x; run;
title 'D15 cov missing mean entry';
data c4(type=cov);
 input _type_ $ _name_ $ y x;
 datalines;
N    .  12 12
MEAN .  15 .
COV  y  60 25
COV  x  25 13
;
proc calis data=c4; path y <=== x; run;
title 'D16 ecvi n5 k2';
data n5; set s; if _n_<=5; run;
proc calis data=n5; path y <=== x z; run;
