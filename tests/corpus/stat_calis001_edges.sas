/* expect-rc: 1
 * STAT-CALIS-001 edge cases, each compared with a SAS 9.4 / SAS/STAT 15.4
 * listing of this invented data (batched reference run 2026-11-29): N = 3
 * and 4 (ECVI and its limits missing), N = 2 (WARNING, two pages, ERROR),
 * a record both incomplete and badly weighted (joins the weight count),
 * VAR order of exogenous variables, a BY variable in the model (ERROR), an
 * exact linear dependence (two pages, ERROR), BY-group omission WARNINGs,
 * a nearly exact dependence (ERROR), CORR with long names and 4
 * variables (Raw Residual Matrix widths, an exact zero covariance printed
 * as 0), NOBS= equal to N, VARDEF=WDF with FREQ and WEIGHT, extra _TYPE_
 * rows, CORR on TYPE=COV, TYPE=CORR without N, VARDEF=N with CORR,
 * NOPRINT on a singular matrix, a fractional NOBS=. Exact-zero residue as
 * in stat_calis001_options.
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
data n3; set s; if _n_ <= 3; run;
data n4; set s; if _n_ <= 4; run;
data n2; set s; if _n_ <= 2; run;
title 'C1 n3';
proc calis data=n3; path y <=== x; run;
title 'C2 n4';
proc calis data=n4; path y <=== x; run;
title 'C3 n2';
proc calis data=n2; path y <=== x; run;
title 'C4 miss and badweight';
data mb; set s; if _n_=2 then do; y=.; w=0; end; if _n_=5 then y=.; if _n_=8 then w=-1; run;
proc calis data=mb; path y <=== x; weight w; run;
title 'C5 var order';
proc calis data=s; var z x y; path y <=== x z; run;
title 'C6 by var in model';
proc calis data=s; by g; path y <=== x g; run;
title 'C7 singular';
data sg; set s; z = 2*x; run;
proc calis data=sg; path y <=== x z; run;
title 'C8 by warnings';
data bw; set s; if _n_=2 then y=.; if _n_=9 then w=0; run;
proc calis data=bw; by g; path y <=== x; weight w; run;
title 'C11 huge t';
data ht; set s; y = 2*x + mod(_n_,2)*0.00001; run;
proc calis data=ht; path y <=== x; run;
title 'C12 corr long names';
data ln; set s; abcd=y; longername10=x; zz=z; keep abcd longername10 zz; run;
proc calis data=ln corr; path abcd <=== longername10 zz; run;
title 'C13 nobs equal';
proc calis data=s nobs=12; path y <=== x; run;
title 'C14 vardef wdf freq weight';
proc calis data=s vardef=wdf; path y <=== x; freq f; weight w; run;
title 'C15 cov extra rows';
data c(type=cov);
 input _type_ $ _name_ $ y x;
 datalines;
N    .  12 12
MEAN .  15 6.5
STD  .  7.7459667 3.6055513
FOO  .  1 2
COV  y  60 25
COV  x  25 13
;
proc calis data=c; path y <=== x; run;
title 'C16 corr option on type cov';
data c2(type=cov);
 input _type_ $ _name_ $ y x;
 datalines;
N    .  12 12
MEAN .  15 6.5
COV  y  60 25
COV  x  25 13
;
proc calis data=c2 corr; path y <=== x; run;
title 'C17 corr no N';
data r(type=corr);
 input _type_ $ _name_ $ y x;
 datalines;
MEAN .  15 6.5
STD  .  7.7459667 3.6055513
CORR y  1 0.8951
CORR x  0.8951 1
;
proc calis data=r; path y <=== x; run;
title 'C18 corr 4 vars short names';
proc calis data=s corr; path y <=== x z w; run;
title 'C19 corr vardef=n';
proc calis data=s corr vardef=n; path y <=== x; run;
title 'C20 noprint singular';
proc calis data=sg noprint; path y <=== x z; run;
title 'C22 nobs fractional';
proc calis data=s nobs=20.7; path y <=== x; run;
