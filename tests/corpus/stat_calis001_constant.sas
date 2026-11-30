/* expect-rc: 1
 * STAT-CALIS-001 last corners, each compared with a SAS 9.4 / SAS/STAT
 * 15.4 listing of this invented data (reference run 2026-11-29): a
 * missing first diagonal (in data set order) with VAR statements in three
 * orders (SAS still names the second variable in data set order), and
 * constant variables inside BY groups: all constant in the first or last
 * group (raw and TYPE=COV with N = 1: first page, ERROR, next group
 * analysed), one constant variable in the first or last group (two pages,
 * not positive definite ERROR, the step stops), one constant variable
 * without BY. Exact-zero residue as in stat_calis001_options.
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
title 'I1 missdiag first var';
data c1(type=cov);
 input _type_ $ _name_ $ y x z;
 datalines;
N    .  12 12 12
MEAN .  15 6.5 2.8
COV  y  . 25 10
COV  x  25 13 4
COV  z  10 4 2
;
proc calis data=c1; var z x y; path y <=== x z; run;
title 'I2 missdiag first var var order same';
proc calis data=c1; var y x z; path y <=== x z; run;
title 'I3 missdiag first var two missing';
data c2(type=cov);
 input _type_ $ _name_ $ y x z;
 datalines;
N    .  12 12 12
MEAN .  15 6.5 2.8
COV  y  . 25 10
COV  x  25 13 4
COV  z  10 4 .
;
proc calis data=c2; var x z y; path y <=== x z; run;
title 'I4 constant all in first by';
data b1; set s; if g=1 then do; y=5; x=3; end; run;
proc calis data=b1; by g; path y <=== x; run;
title 'I5 constant one in first by';
data b2; set s; if g=1 then x=3; run;
proc calis data=b2; by g; path y <=== x; run;
title 'I6 constant one in last by';
data b3; set s; if g=2 then x=3; run;
proc calis data=b3; by g; path y <=== x; run;
title 'I7 constant all in last by';
data b4; set s; if g=2 then do; y=5; x=3; end; run;
proc calis data=b4; by g; path y <=== x; run;
title 'I8 constant one raw no by';
data b5; set s; x=3; run;
proc calis data=b5; path y <=== x; run;
title 'I9 typed by N1';
data c6(type=cov);
 input g _type_ $ _name_ $ y x;
 datalines;
1 N    .  1 1
1 MEAN .  15 6.5
1 COV  y  60 25
1 COV  x  25 13
2 N    .  10 10
2 MEAN .  5 3
2 COV  y  40 10
2 COV  x  10 9
;
proc calis data=c6; by g; path y <=== x; run;
