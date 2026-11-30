/* STAT-SURVEYREG-001: VARMETHOD=TAYLOR, RATE= data set (percent and
 * proportion forms) with STRATA / LIST and CLUSTER, TOTAL= one-observation
 * data set without STRATA, duplicate WEIGHT (first used, WARNING) and
 * accumulating STRATA / CLUSTER statements, formatted STRATA grouping
 * values, TRUNCATE. Invented data. Expected text: the SAS 9.4 listing of
 * this program.
 */
options nodate nonumber nocenter linesize=160;
ods graphics off;
data base;
input st cl w y x g $;
datalines;
1 1 2 3 1 c
1 1 2 5 2 b
1 1 2 4 3 a
1 2 3 4 2 b
1 2 3 7 4 b
1 2 3 5 3 a
2 3 1 9 5 c
2 3 1 6 4 b
2 3 1 8 6 a
2 4 2 9 7 c
2 4 2 8 5 b
2 4 2 12 8 a
;
proc format;
value stf 1-2='all';
run;
title 'VARMETHOD=TAYLOR';
proc surveyreg data=base varmethod=taylor;
strata st;
cluster cl;
weight w;
model y = x;
run;
data rt;
input st _rate_;
datalines;
1 0.1
2 20
;
title 'RATE= data set';
proc surveyreg data=base rate=rt;
strata st / list;
cluster cl;
weight w;
model y = x;
run;
data tt;
_total_ = 40;
run;
title 'TOTAL= data set without STRATA';
proc surveyreg data=base total=tt;
cluster cl;
weight w;
model y = x;
run;
data base3;
set base;
one = 1;
run;
title 'Duplicate WEIGHT, STRATA and CLUSTER statements';
proc surveyreg data=base3;
weight w;
weight x;
strata st;
strata one;
cluster cl;
cluster g;
model y = x;
run;
title 'Formatted STRATA';
proc surveyreg data=base total=10;
format st stf.;
strata st;
cluster cl;
weight w;
model y = x;
run;
title 'TRUNCATE';
proc surveyreg data=base truncate;
strata st;
cluster cl;
model y = x;
run;
