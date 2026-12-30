/* BUG-coalescecase (GH#127): PROC SQL COALESCE is type-generic. A character
   COALESCE as a CASE result (either branch, nested, as ELSE), with a literal
   first argument, with three arguments, around a CASE, and in WHERE, ORDER BY,
   GROUP BY, HAVING, an in-line view and CREATE TABLE used to go through the
   numeric DATA-step COALESCE: missing values plus "Invalid numeric data".
   A blank character argument is null, so the next argument is taken.
   Expected values are from a SAS 9.4 run; invented data. */
data a;
  length g $4 ins $10 alt $6 n1 n2 8;
  input g $ ins $ alt $ n1 n2;
  datalines;
A Kaiser Aetna 1 10
A . Cigna . 20
B Humana . 3 .
B . . . .
C Anthem Oscar 5 50
;
run;
title 'p1 then-branch';
proc sql;
  select g, coalesce(ins,'Other') as plain length=10,
         case when g='A' then coalesce(ins,'Other') else 'none' end as in_case length=10
  from a;
title 'p2 else-branch';
  select g, case when g='B' then 'bee' else coalesce(ins,'Other') end as c from a;
title 'p3 both branches, no length';
  select g, case when g='A' then coalesce(ins,alt) else coalesce(alt,ins,'zz') end as c from a;
title 'p4 nested case';
  select g, case when g='A' then case when n1=1 then coalesce(ins,'Other') else coalesce(alt,'no alt') end
                 when g='B' then coalesce(ins,alt,'neither') else 'cee' end as c from a;
title 'p5 literal first';
  select g, case when g='A' then coalesce('lit',ins) else coalesce(' ',ins,'blank') end as c from a;
title 'p6 three args';
  select g, case when g ne 'C' then coalesce(ins,alt,'none3') end as c from a;
title 'p7 case inside coalesce';
  select g, coalesce(case when g='A' then ins else alt end,'fallback') as c,
            coalesce(case when g='A' then ins end, case when g='B' then 'bcase' end, 'last') as d from a;
title 'p8 where';
  select g, ins from a where case when g='A' then coalesce(ins,'Other') else 'none' end = 'Other';
  select g, ins from a where coalesce(ins,'Other') = 'Other';
title 'p9 order by';
  select g, ins, alt from a order by case when g='A' then coalesce(ins,'Other') else coalesce(alt,'zzz') end, n2;
title 'p10 group by';
  select case when g='A' then coalesce(ins,'Other') else 'none' end as k, count(*) as n
  from a group by case when g='A' then coalesce(ins,'Other') else 'none' end;
  select case when g='A' then coalesce(ins,'Other') else 'none' end as k, count(*) as n
  from a group by calculated k;
title 'p11 subquery in from';
  select k, count(*) as n from
    (select case when g='A' then coalesce(ins,'Other') else coalesce(alt,'none') end as k from a)
  group by k;
title 'p12 create table';
  create table t as select g, case when g='A' then coalesce(ins,'Other') else 'none' end as c,
     case when g='B' then 'x' else coalesce(ins,alt,'q') end as d length=12,
     case when g='A' then coalesce(n1,n2,-1) else 0 end as nn,
     case when g='A' then coalesce(n1,0)+1 else coalesce(n2,n1) end as nm
  from a;
  select * from t;
  select name, type, length from dictionary.columns where libname='WORK' and memname='T';
title 'p13 numeric coalesce in case';
  select g, case when g='A' then coalesce(n1,n2) else coalesce(n2,n1,99) end as v,
         case when coalesce(n1,0) > 2 then 'big' else 'small' end as sz,
         case when coalesce(ins,'') = '' then 'noins' else ins end as z
  from a;
title 'p14 simple case with coalesce subject and when values';
  select g, case coalesce(ins,'Other') when 'Other' then 'was missing' when coalesce(alt,'x') then 'eq alt' else coalesce(alt,'no alt') end as c from a;
title 'p15 function on coalesce in case';
  select g, case when g='A' then upcase(coalesce(ins,'Other')) else lowcase(coalesce(ins,'O')) end as c from a;
title 'p16 having';
  select g, count(*) as n from a group by g having case when g='A' then coalesce(max(ins),'Other') else 'none' end ne 'none';
title 'p17 coalesce nested';
  select g, case when g ne 'Z' then coalesce(coalesce(ins,alt),'deep') end as c from a;
quit;
