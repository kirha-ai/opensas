/* STAT-SURVEYREG-001: MISSING makes missing CLASS values levels (character
 * blank level, numeric `.`, sorted first); ORDER=DATA and ORDER=FREQ count
 * only the used observations, and ORDER=FREQ ties follow the formatted
 * order (p.10114, p.10142). Invented data. Expected text: the SAS 9.4
 * listing of this program.
 */
options nodate nonumber nocenter linesize=160 pagesize=500;
ods graphics off;
data mc;
input y x k $;
datalines;
3 1 a
4 2 b
5 3 .
7 1 b
2 2 a
6 4 .
5 1 a
8 3 b
;
title 'MISSING character CLASS';
proc surveyreg data=mc missing; class k; model y = x k / solution; run;
data mn;
input y x k;
datalines;
3 1 1
4 2 2
5 3 .
7 1 2
2 2 1
6 4 .
5 1 1
8 3 2
;
title 'MISSING numeric CLASS';
proc surveyreg data=mn missing; class k; model y = x k / solution; run;
data od2;
input y x k $;
datalines;
3 . c
4 1 b
5 3 a
7 1 c
2 2 b
6 4 a
5 1 a
8 . b
9 2 c
1 3 b
;
title 'ORDER=DATA with excluded observations';
proc surveyreg data=od2 order=data; class k; model y = x k / solution; run;
title 'ORDER=FREQ with excluded observations and a tie';
proc surveyreg data=od2 order=freq; class k; model y = x k / solution; run;
data ft2;
input y x k $;
datalines;
3 1 c
4 1 b
5 3 a
7 1 c
2 2 b
6 4 a
;
title 'ORDER=FREQ, all tied';
proc surveyreg data=ft2 order=freq; class k; model y = x k / solution; run;
