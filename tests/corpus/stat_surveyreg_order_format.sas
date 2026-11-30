/* STAT-SURVEYREG-001: ORDER= (p.10102) and formatted CLASS levels
 * (attached or FORMAT statement, grouping VALUE formats). Default
 * ORDER=FORMATTED sorts formatted texts; INTERNAL the internal values; DATA
 * the first appearance; FREQ the descending count. Invented data.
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
proc format;
value $gf 'a'='zz' 'b'='yy' 'c'='xx';
value gn 1='lo' 2='hi' 3='hi';
run;
title 'ORDER=DATA';
proc surveyreg data=base order=data;
class g;
model y = x g / solution;
run;
title 'ORDER=FREQ';
proc surveyreg data=base order=freq;
class g;
model y = x g / solution;
run;
title 'FORMAT statement, default ORDER=FORMATTED';
proc surveyreg data=base;
format g $gf.;
class g;
model y = x g / solution;
run;
title 'ORDER=INTERNAL with a format';
proc surveyreg data=base order=internal;
format g $gf.;
class g;
model y = x g / solution;
run;
title 'Numeric CLASS grouped by an attached format';
data base2;
set base;
k = mod(_n_, 3) + 1;
format k gn.;
run;
proc surveyreg data=base2;
class k;
model y = x k / solution;
run;
