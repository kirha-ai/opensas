/* expect-rc: 1
 * STAT-CALIS-001 TYPE= input data sets, each compared with a SAS 9.4 /
 * SAS/STAT 15.4 listing of this invented data (batched reference run
 * 2026-11-29): TYPE=CORR without STD (STD 1, NOTE) with and without the
 * CORR option, TYPE=COV without N (N = 10000, WARNING) and with NOBS=,
 * without MEAN (means 0, NOTE), half-stored lower/upper triangles, FREQ
 * and WEIGHT ignored, BY groups, TYPE=UCOV (divisor N) and UCORR (USTD),
 * TYPE=SSCP (Intercept row), TYPE=WEIGHT read as raw data (SAS WARNING,
 * then N <= p and the not-positive-definite ERROR after two pages),
 * TYPE=FACTOR (PROC FACTOR OUTSTAT=), TYPE=CORR with the CORR option,
 * NOBS= and VARDEF=N with TYPE=COV, per-variable N (smallest used),
 * TYPE=CORR without MEAN. Exact-zero residue as in stat_calis001_options.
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
title 'B1 corr no std';
data r1(type=corr);
 input _type_ $ _name_ $ y x;
 datalines;
N    .  12 12
MEAN .  15 6.5
CORR y  1 0.8951
CORR x  0.8951 1
;
proc calis data=r1; path y <=== x; run;
title 'B2 corr no std corr option';
proc calis data=r1 corr; path y <=== x; run;
title 'B3 cov no N';
data c1(type=cov);
 input _type_ $ _name_ $ y x;
 datalines;
MEAN .  15 6.5
COV  y  60 25
COV  x  25 13
;
proc calis data=c1; path y <=== x; run;
title 'B4 cov no N nobs=12';
proc calis data=c1 nobs=12; path y <=== x; run;
title 'B5 cov no mean';
data c2(type=cov);
 input _type_ $ _name_ $ y x;
 datalines;
N    .  12 12
COV  y  60 25
COV  x  25 13
;
proc calis data=c2; path y <=== x; run;
title 'B6 cov lower triangle missing';
data c3(type=cov);
 input _type_ $ _name_ $ y x z;
 datalines;
N    .  12 12 12
MEAN .  15 6.5 2.8
COV  y  60 . .
COV  x  25 13 .
COV  z  10 4 2
;
proc calis data=c3; path y <=== x z; run;
title 'B7 cov upper triangle missing';
data c4(type=cov);
 input _type_ $ _name_ $ y x z;
 datalines;
N    .  12 12 12
MEAN .  15 6.5 2.8
COV  y  60 25 10
COV  x  . 13 4
COV  z  . . 2
;
proc calis data=c4; path y <=== x z; run;
title 'B8 cov with freq';
data c5(type=cov);
 input _type_ $ _name_ $ y x f;
 datalines;
N    .  12 12 12
MEAN .  15 6.5 1
COV  y  60 25 0
COV  x  25 13 0
COV  f  0 0 1
;
proc calis data=c5; path y <=== x; freq f; run;
title 'B9 cov with weight';
proc calis data=c5; path y <=== x; weight f; run;
title 'B10 cov with by';
data c6(type=cov);
 input g _type_ $ _name_ $ y x;
 datalines;
1 N    .  12 12
1 MEAN .  15 6.5
1 COV  y  60 25
1 COV  x  25 13
2 N    .  10 10
2 MEAN .  5 3
2 COV  y  40 10
2 COV  x  10 9
;
proc calis data=c6; path y <=== x; by g; run;
title 'B11 ucov';
data u(type=ucov);
 input _type_ $ _name_ $ y x;
 datalines;
N    .  12 12
MEAN .  15 6.5
UCOV y  285 122.5
UCOV x  122.5 55.25
;
proc calis data=u; path y <=== x; run;
title 'B12 ucorr';
data uc(type=ucorr);
 input _type_ $ _name_ $ y x;
 datalines;
N    .  12 12
MEAN .  15 6.5
USTD .  16.881943 7.4330344
UCORR y  1 0.97618
UCORR x  0.97618 1
;
proc calis data=uc; path y <=== x; run;
title 'B13 sscp';
proc corr data=s(keep=y x) sscp outp=ss(type=sscp) noprint; run;
proc calis data=ss; path y <=== x; run;
title 'B14 type=weight data';
data wt(type=weight);
 input _type_ $ _name_ $ y x;
 datalines;
N    .  12 12
WGTCOV y  1 .
WGTCOV x  0.5 1
;
proc calis data=wt; path y <=== x; run;
title 'B15 type=factor';
proc factor data=s(keep=y x z) outstat=fs noprint; run;
proc calis data=fs; path y <=== x; run;
title 'B16 corr with std ucov option cov from corr explicit';
data r2(type=corr);
 input _type_ $ _name_ $ y x;
 datalines;
N    .  12 12
MEAN .  15 6.5
STD  .  7.7459667 3.6055513
CORR y  1 0.8951
CORR x  0.8951 1
;
proc calis data=r2 corr; path y <=== x; run;
title 'B17 cov with nobs override';
data c7(type=cov);
 input _type_ $ _name_ $ y x;
 datalines;
N    .  12 12
MEAN .  15 6.5
COV  y  60 25
COV  x  25 13
;
proc calis data=c7 nobs=40; path y <=== x; run;
title 'B18 cov vardef=n';
proc calis data=c7 vardef=n; path y <=== x; run;
title 'B19 cov N per var differs';
data c8(type=cov);
 input _type_ $ _name_ $ y x;
 datalines;
N    .  12 10
MEAN .  15 6.5
COV  y  60 25
COV  x  25 13
;
proc calis data=c8; path y <=== x; run;
title 'B20 corr no mean';
data r3(type=corr);
 input _type_ $ _name_ $ y x;
 datalines;
N    .  12 12
STD  .  7.7459667 3.6055513
CORR y  1 0.8951
CORR x  0.8951 1
;
proc calis data=r3; path y <=== x; run;
