/* STAT-SURVEYREG-001: Missing Values (p.10130). Missing or nonpositive
 * WEIGHT, missing STRATA/CLUSTER and missing model variables exclude an
 * observation (log NOTE with the omitted count); MISSING makes missing
 * STRATA/CLUSTER values levels; a missing CLASS value excludes the
 * observation. Invented data. Expected text: the SAS 9.4 listing of this
 * program (blank lines at step boundaries follow the corpus convention).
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
data extra;
input st cl w y x g $;
datalines;
. 1 2 4 2 a
. 5 2 5 3 b
1 . 2 4 2 a
1 1 . 4 2 a
1 1 0 4 2 a
1 1 -1 4 2 a
1 2 2 . 2 a
2 3 2 5 . b
;
data miss;
set base extra;
run;
data missg;
set base;
if _n_ = 5 then g = ' ';
run;
title 'Default exclusions';
proc surveyreg data=miss;
strata st;
cluster cl;
weight w;
model y = x;
run;
title 'MISSING';
proc surveyreg data=miss missing;
strata st;
cluster cl;
weight w;
model y = x;
run;
title 'No design, missing y and x';
proc surveyreg data=miss;
model y = x;
run;
title 'Missing CLASS value';
proc surveyreg data=missg;
class g;
model y = x g / solution;
run;
