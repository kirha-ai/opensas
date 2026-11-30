/* expect-rc: 1
 * STAT-CALIS-001 close-out: data input and observation rules, each
 * compared with a SAS 9.4 / SAS/STAT 15.4 listing of the same invented
 * data (one batched reference run, 2026-11-29): FREQ with WEIGHT, a
 * fractional FREQ (integer part used, p.1565), FREQ missing / 0 / -2 / 0.5
 * and WEIGHT missing / 0 / -2 omitted (WARNING counts), an empty data set
 * (NOTE only), all records missing (ERROR), duplicate VAR / FREQ / WEIGHT /
 * PATH statements (SAS ERROR texts, no listing), a second BY replacing the
 * first (sort error on the second BY variable), TYPE=COV and TYPE=CORR
 * input (no record counts). Where the true gradient is exactly zero SAS
 * prints residue (-3.944E-31, 4.9982E-17, 4.998199E-17); the exact 0 is
 * accepted (user decision 2026-11-29). Expected = SAS listing with those
 * four tokens set to 0.
 */
options nosyntaxcheck nodate nonumber nocenter linesize=160 pagesize=max;
data s;
 input y x f w;
 datalines;
14 1 1 1
6 2 1 2
17 3 2 1
9 4 1 1
3 5 3 2
22 6 1.5 1
7 7 1 3
19 8 2 2
11 9 1 1
23 10 1 1
5 11 2 2
24 12 1 1
;
data fm; set s; if _n_=3 then f=.; if _n_=5 then f=0; if _n_=7 then f=-2; if _n_=9 then f=0.5; run;
data wm; set s; if _n_=3 then w=.; if _n_=5 then w=0; if _n_=7 then w=-2; run;
data e; set s; stop; run;
data allm; set s; y=.; run;
title 'Q1 freq+weight';
proc calis data=s; path y <=== x; freq f; weight w; run;
title 'Q2 frac freq';
proc calis data=s; path y <=== x; freq f; run;
title 'Q3 bad freq';
proc calis data=fm; path y <=== x; freq f; run;
title 'Q4 bad weight';
proc calis data=wm; path y <=== x; weight w; run;
title 'Q5 empty';
proc calis data=e; path y <=== x; run;
title 'Q6 all missing';
proc calis data=allm; path y <=== x; run;
title 'Q7 dup var';
proc calis data=s; var x y; var y x; path y <=== x; run;
title 'Q8 dup freq';
proc calis data=s; path y <=== x; freq f; freq w; run;
title 'Q9 dup weight';
proc calis data=s; path y <=== x; weight w; weight f; run;
title 'Q10 dup by';
proc calis data=s; path y <=== x; by f; by w; run;
title 'Q11 dup path';
proc calis data=s; path y <=== x; path x <=== y; run;
title 'Q12 typecov';
data c(type=cov);
 input _type_ $ _name_ $ y x;
 datalines;
N    .  12 12
MEAN .  15 6.5
COV  y  60 25
COV  x  25 13
;
proc calis data=c; path y <=== x; run;
title 'Q13 typecorr';
data r(type=corr);
 input _type_ $ _name_ $ y x;
 datalines;
N    .  12 12
MEAN .  15 6.5
STD  .  7.7459667 3.6055513
CORR y  1 0.8951
CORR x  0.8951 1
;
proc calis data=r; path y <=== x; run;
title 'Q14 freq+weight bad';
proc calis data=fm; path y <=== x; freq f; weight w; run;
