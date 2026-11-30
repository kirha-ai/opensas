/* STAT-SURVEYREG-001: NOMCAR (p.10102, p.10130): observations with missing
 * model variables stay in the variance design as the out-of-domain part;
 * Data Summary shows observations read, used and with nonpositive weights,
 * and a Variance Estimation table follows Fit Statistics. Invented data.
 * Expected text: the SAS 9.4 listing of this program.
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
title 'NOMCAR with design';
proc surveyreg data=miss nomcar;
strata st;
cluster cl;
weight w;
model y = x;
run;
title 'NOMCAR without design';
proc surveyreg data=miss nomcar;
model y = x;
run;
