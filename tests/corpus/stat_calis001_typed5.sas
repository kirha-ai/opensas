/* expect-rc: 1
 * STAT-CALIS-001 constant variables and last TYPE= edges, each compared
 * with a SAS 9.4 / SAS/STAT 15.4 listing of this invented data (reference
 * run 2026-11-29): a partly negative corrected UCORR and UCOV diagonal
 * (WARNING, row and column set to zero, constant WARNING, two pages, not
 * positive definite ERROR; Std Dev 0), one record in a BY group (ERROR,
 * next group analysed), one record with FREQ 5 and TYPE=COV with N = 1
 * (constant WARNINGs, first page, ERROR), a missing diagonal with a VAR
 * statement, R-squares 0.00238 and 0.000214. Exact-zero residue as in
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
title 'H1 ucorr partly negative';
data uc(type=ucorr);
 input _type_ $ _name_ $ y x;
 datalines;
N    .  12 12
MEAN .  0.5 6.5
UCORR y  1 0.6
UCORR x  0.6 1
;
proc calis data=uc; path y <=== x; run;
title 'H2 raw one record by';
data b1; set s; if g=1 and _n_>1 then y=.; run;
proc calis data=b1; by g; path y <=== x; run;
title 'H3 one record freq';
data f1; set s; if _n_=1; f=5; run;
proc calis data=f1; path y <=== x; freq f; run;
title 'H4 missdiag var';
data c1(type=cov);
 input _type_ $ _name_ $ y x z;
 datalines;
N    .  12 12 12
MEAN .  15 6.5 2.8
COV  y  60 25 10
COV  x  25 13 4
COV  z  10 4 .
;
proc calis data=c1; var z x y; path y <=== x z; run;
title 'H5 rsq small';
data rs; set s; y = 3*w + 0.02*x; run;
proc calis data=rs; path y <=== x; run;
title 'H6 rsq smaller';
data rs2; set s; y = 3*w + 0.006*x; run;
proc calis data=rs2; path y <=== x; run;
title 'H7 ucov negative diag';
data u(type=ucov);
 input _type_ $ _name_ $ y x;
 datalines;
N    .  12 12
MEAN .  15 6.5
UCOV y  100 122.5
UCOV x  122.5 55.25
;
proc calis data=u; path y <=== x; run;
title 'H8 typed N1';
data c2(type=cov);
 input _type_ $ _name_ $ y x;
 datalines;
N    .  1 1
MEAN .  15 6.5
COV  y  60 25
COV  x  25 13
;
proc calis data=c2; path y <=== x; run;
