/* BUG-sqlobsinlineview: the OBS= and FIRSTOBS= system options window the
   tables an in-line view READS, never the view's result. The materialized
   view used to go through the table-read window a second time (one more loss
   per nesting level), rc 0: under FIRSTOBS=3 `select count(*) from (select x
   from a)` gave 1 where SAS gives 3. Every listing below was compared with a
   SAS 9.4M9 run of this file. Invented data (D-011). */
data a; do x=1 to 5; g=mod(x,2); output; end; run;
data b; set a; run;
data d; set a; run;
data e; set a; run;
data f; set a; run;

options firstobs=3;
title 'V01 FIRSTOBS=3: the view returns 3 rows and all 3 are counted';
proc sql;
  select count(*) as n from (select x from a);
  select x from (select x from a);
quit;

options firstobs=2;
title 'V02 FIRSTOBS=2: nesting loses nothing more, whatever the aliases';
proc sql;
  select x from (select x from (select x from a));
  select t.x from (select t.x from (select t.x from a as t) as t) as t;
  select sum(x) as s from (select x from (select x from (select x from a)));
quit;

title 'V03 FIRSTOBS=2: views that multiply rows';
proc sql;
  select count(*) as n from (select x from a) as p, (select x from b) as q;
  select count(*) as n from (select x from a) as p, b;
  select count(*) as n from a, (select x from b) as q;
  select count(*) as n from (select x from a) as p, (select x from b) as q, (select x from a) as r;
  select count(*) as n from (select p.x from (select x from a) as p, (select x from b) as q);
  select p.x, q.x as y from (select x from a) as p cross join (select x from b) as q;
  select p.x, q.x as y from (select x from a) as p natural join (select x from b) as q;
  select x from (select x from a union all select x from b);
  select g, count(*) as n from (select g from a union all select g from b) group by g;
  select max(n) as m from (select g, count(*) as n from (select g from a union all select g from b) group by g);
quit;

title 'V04 FIRSTOBS=2: the view groups, filters, joins or carries its own options';
proc sql;
  select g, n from (select g, count(*) as n from a group by g);
  select * from (select g, count(*) as n from a group by g having count(*)>=2);
  select * from (select x from a where x>=3);
  select * from (select a.x, b.g from a inner join b on a.x=b.x);
  select * from (select x from a(firstobs=1 obs=2));
  select * from (select x from a(obs=4));
  select count(*) as n from (select x from a(firstobs=1)) as p, (select x from b(obs=3)) as q;
quit;

title 'V05 FIRSTOBS=2: the outer query sorts, groups and filters the whole view';
proc sql;
  select x from (select x from a) order by x desc;
  select distinct g from (select g from a);
  select g, sum(x) as s from (select x, g from a) group by g having sum(x) > 5;
  select x from (select x from a) having x = max(x);
  select x, case when x>3 then 1 else 0 end as f from (select x from a)
    where case when x>3 then 1 else 0 end=1;
quit;

title 'V06 FIRSTOBS=2: a view inside a subquery and a set operation';
proc sql;
  select x from a where x in (select x from (select x from b));
  select x from a where x not in (select x from (select x from b where x>3));
  select x from a where exists (select 1 from (select x from b));
  select x from a where x > (select min(x) from (select x from b));
  select x, (select count(*) from (select x from b)) as n from a;
  select x from a union all select x from (select x from b);
  select x from (select x from a) except select x from (select x from b where x>3);
  select x from (select x from a) intersect select x from (select x from b(firstobs=4));
quit;

title 'V07 FIRSTOBS=2: what is stored or changed through a view';
proc sql;
  create table c1 as select x from (select x from a);
  create table t1 like a;
  insert into t1 select * from (select * from a);
  select x into :m1 separated by ' ' from (select x from a);
  delete from d where x in (select x from (select x from b));
  update e set g=9 where x in (select x from (select x from b));
quit;
%put V07 m1=&m1;

options firstobs=1 obs=3;
title 'V08 OBS=3: a view of more than 3 rows is kept whole';
proc sql;
  select x from (select x from a union select x+10 from a);
  select x from (select x from a union all select x from b);
  select x from (select distinct g as x from a);
  select p.x, q.x as y from (select x from a) as p, (select x from b) as q;
  select * from (select a.x, b.g from a, b);
  select count(*) as n from (select a.x, b.g from a, b);
  select x from (select x from (select x from a union all select x from b) union all select x+20 from b);
quit;
proc sql outobs=4;
  select x from (select x from a union all select x from b);
quit;

title 'V09 OBS=3: stored or changed through a row-multiplying view';
proc sql;
  create table c2 as select * from (select x from a union all select x+10 from b);
  create table t2 like a;
  insert into t2 select x, g from (select * from a union all select * from b);
  select x into :m2 separated by ' ' from (select x from a union all select x+10 from b);
  delete from f where x in (select x from (select x from a union all select x+1 from b));
quit;
%put V09 m2=&m2;

options firstobs=2 obs=4;
title 'V10 FIRSTOBS=2 OBS=4 together';
proc sql;
  select * from (select x from a);
  select count(*) as n from (select x from a union all select x from b);
  select * from (select x from (select x from a) union all select x from (select x from b));
  select count(*) as n from (select x from a) as p, (select x from b) as q;
quit;

options obs=max firstobs=1;
title 'V11 after the reset: what the statements above stored';
proc sql;
  select count(*) as n1 from c1;
  select count(*) as n2 from t1;
  select x from d;
  select x, g from e;
  select count(*) as n3 from c2;
  select count(*) as n4 from t2;
  select x from f;
  select count(*) as n from (select x from a) as p, (select x from b) as q;
quit;
options obs=max firstobs=1;
