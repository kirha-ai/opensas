/* UNIVARIATE with CLASS lists variable by variable, then CLASS level by level, and
   names each level on its own line under the Variable: line (SAS 9.4M9 listing). */
options nodate nonumber ls=120 ps=500;
data d; input x y z g h w c $; label x='The X' ; datalines;
1 2 4 0 0 1 a
2 5 3 0 1 2 b
3 5 6 0 0 1 a
4 9 5 0 1 1 b
5 8 7 1 0 3 a
6 13 9 1 1 1 b
7 12 8 1 0 1 a
8 17 10 1 1 2 b
;
run;
proc format; value gf 0='Zero' 1='One'; run;
ods select Moments;
title 'T1 class g; var x y';
proc univariate data=d; class g; var x y; run;
ods select Moments;
title 'T2 class g h; var x y';
proc univariate data=d; class g h; var x y; run;
ods select Moments;
title 'T3 by g; class h c';
proc univariate data=d; by g; class h c; var x y; format h gf.; run;
ods select Moments;
title 'T5 by g; var x y';
proc univariate data=d; by g; var x y; run;
