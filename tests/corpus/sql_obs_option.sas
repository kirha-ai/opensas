/* BUG-sqlobsoption: PROC SQL honours the OBS= and FIRSTOBS= system options,
   set in open code or by an OPTIONS statement inside the step. They window
   every table a query READS, after the part of WHERE/ON that SAS passes down
   to the read; tables that are written (CREATE TABLE, INSERT, UPDATE, DELETE
   targets) and the dictionary tables are not windowed. Every listing below
   was compared with a SAS 9.4M9 run of this file. Invented data (D-011). */
data a; do x=1 to 5; g=mod(x,2); output; end; run;
data b; do x=1 to 5; y=x*10; output; end; run;

title 'T01 OPTIONS OBS=2 inside the step limits the next statements';
proc sql;
  select x from a;
  options obs=2;
  select x, g from a;
  select count(*) as n, sum(x) as s from a;
  create table c as select * from a;
  options obs=max;
  select count(*) as nc from c;
  select x from a;
quit;

title 'T02 OPTIONS FIRSTOBS=4, then the window 2..3, inside the step';
proc sql;
  options firstobs=4;
  select x from a;
  options firstobs=2 obs=3;
  select x from a;
  select a.x, b.y from a left join b on a.x=b.x order by a.x;
  options firstobs=1 obs=max;
quit;

title 'T03 open-code OBS=1 reaches the step and the table it creates';
options obs=1;
proc sql;
  select x from a;
  create table d as select * from b;
quit;
options obs=max;
proc sql; select count(*) as nd from d; quit;

options obs=2;
title 'T04 each input of a join is limited before the join';
proc sql;
  select a.x, b.y from a, b where a.x=b.x order by a.x;
  select a.x, b.y from a, b order by a.x, b.y;
quit;

title 'T05 WHERE goes to the read: OBS counts the rows it keeps';
proc sql;
  select x from a where x>=2;
  select x from a where mod(x,2)=1;
  select x from a where x=1 or x=4 or x=5;
  select x from a where x between 3 and 5 and g=1;
  select x from a where not (x<3);
  select count(*) as n from a where x>3;
  select g, count(*) as n from a where x>=2 group by g;
quit;

title 'T06 CASE, CALCULATED, COALESCE and subquery terms stay behind';
proc sql;
  select x from a where case when x>3 then 1 else 0 end = 1;
  select x, x*2 as d from a where calculated d >= 6;
  select x from a where coalesce(x,0)>3;
  select x from a where x > (select min(y)/10 from b where y>20);
  select x from a where x>=3 and case when x>3 then 1 else 0 end=1;
  select x from a where (x>=3 and case when x>3 then 1 else 0 end=1);
  select x, x*2 as d from a where x>=3 and calculated d>6;
  select x from a where x>=3 and (g=1 or case when x>3 then 1 else 0 end=1);
  select x from a where x>=3 or x in (select x from b);
quit;

title 'T07 subqueries and in-line views read through the window too';
proc sql;
  select x from b where x in (select x from a where x>1);
  select * from (select x from a where x>=2);
  select x from a where x>=3 and x in (select x from b where y>=40);
  select x from a where x>=3 and exists (select 1 from b where b.x=a.x);
  select x, (select max(y) from b where b.x=a.x) as my from a;
quit;

title 'T08 set operators: each query expression is limited';
proc sql;
  select x from a union all select x from b;
  select x from a where x>1 intersect select x from b where x>2;
  select x from a where x>3 union all select y from b where y>30;
quit;

title 'T09 joins: a single-table condition goes to that table';
proc sql;
  select a.x, b.y from a, b where a.g=1 and b.y>=40 order by a.x, b.y;
  select a.x, b.y from a, b where a.g=1 and a.x<b.x;
  select a.x, b.y from a, b where a.x=b.x and a.g=1 and b.y>=30;
  select a.x, b.y from a, b where a.x + b.x >= 6;
  select a.x, b.y from a(obs=max) inner join b on a.x=b.x and b.y>=30 order by a.x;
  select p.x as px, q.x as qx from a as p, a as q where p.x<q.x and q.g=1 order by px, qx;
quit;

title 'T10 outer joins: WHERE goes to the preserved side, ON to the other';
proc sql;
  select a.x, b.y from a left join b on a.x=b.x where a.g=1 order by a.x;
  select a.x, b.y from a(obs=max) left join b on a.x=b.x where b.y>=30;
  select a.x, b.y from a(obs=max) left join b on a.x=b.x and b.y>=30 order by a.x;
  select a.x, b.y from a right join b on a.x=b.x where b.y>=30 order by b.y;
  select a.x, b.y from a right join b on a.x=b.x and b.y>=30 order by b.y;
  select a.x, b.y from a full join b on a.x=b.x where a.g=1;
quit;

title 'T11 a data set option overrides the system option of the same name';
proc sql;
  select x from a(obs=4);
  select x from a(firstobs=2);
  select x from a(obs=max);
  select x from a(where=(x>=2)) where g=0;
quit;

title 'T12 INOBS= and OUTOBS= count inside the window';
proc sql inobs=1; select x from a; quit;
proc sql inobs=4; select x from a where x>=2; quit;
proc sql outobs=1; select x from a where x>=3; quit;
options firstobs=2 obs=max;
proc sql inobs=2; select x from a; quit;
options firstobs=1 obs=2;

title 'T13 written tables are not windowed; the rows read for them are';
proc sql;
  update a set g=9 where x>=3;
  delete from b where x in (select x from a where x>=4);
  insert into b select x, g from a;
  insert into b values (7,70) values (8,80) values (9,90);
  options obs=max;
  select * from a;
  select * from b;
quit;

title 'T14 the dictionary tables are not windowed';
options obs=1;
proc sql;
  select count(*) as nt from dictionary.tables
    where libname='WORK' and memname in ('A','C','D');
  select sum(nobs) as rows from dictionary.tables
    where libname='WORK' and memname in ('A','C','D');
quit;

title 'T15 OBS=0 reads nothing; FIRSTOBS= past the end reads nothing';
options obs=0;
proc sql;
  select count(*) as n0 from a;
  create table z as select * from a;
quit;
options obs=max firstobs=10;
proc sql;
  select count(*) as n10 from a;
  select count(*) as nz from z;
quit;
options obs=max firstobs=1;
proc sql; select count(*) as nall from a; quit;
