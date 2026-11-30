/* STAT-TRANSREG-001: two identical BY groups, each with one deleted
   observation (missing dependent value), EFFECTS coding.
   Verified against SAS 9.4: a deletion makes the Univariate iteration
   history print; each BY group starts a new page with the BY line. */
options nodate nonumber nocenter linesize=160 pagesize=max;
title 'BY and missing';
data a;
input y x1 $ x2 $;
datalines;
8 a a
7 a a
4 a b
3 a b
5 b a
4 b a
2 b b
1 b b
8 c a
7 c a
5 c b
2 c b
;
data m; set a end=e; output; if e then do; y=.; output; end; run;
data bb; set m m; g = 1 + (_n_ > 13); run;
proc transreg data=bb ss2;
by g;
model identity(y) = class(x1 x2 / effects);
run;
