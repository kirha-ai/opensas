/* expect-rc: 2
   STAT-COMMON-032 boundary: the shared programming-statement contract runs
   assignments, IF-THEN/ELSE and DO groups, but the documented SELECT/WHEN
   statement is not implemented yet. It must fail visibly (D-009 gap) and
   print no table. Data: invented. */
options nocenter;
title;
data pts;
input x y @@;
datalines;
1 4 2 6 3 7 4 9 5 13
;
proc nlin data=pts;
parms a=0 b=1;
select;
when (x > 2) w = 2;
otherwise w = 1;
end;
model y = a + b*x*w;
run;
