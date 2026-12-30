/* BUG-sqlupdateemptyin: an IN subquery that returns no rows is the empty set.
   `x in (empty)` is false and `x not in (empty)` is true for every row, a
   missing x included. Expected values are from a real SAS 9.4 run. */
data a; id=1; f=0; g='x'; output; id=2; f=0; g='y'; output; id=.; f=0; g=' '; output; run;
data none; set a; stop; run;
data b; k=1; v=10; output; k=2; v=20; output; k=3; v=30; output; run;
title 'T1 update, empty IN: no row changes and the next statement runs';
proc sql;
update a set f=1 where id in (select id from none);
update a set f=5 where id=1;
quit;
proc print data=a; run;
title 'T2 select, empty IN: no rows';
proc sql; select * from a where id in (select id from none); quit;
title 'T3 select, empty NOT IN: every row, missing id included';
proc sql; select * from a where id not in (select id from none); quit;
title 'T4 character column, empty NOT IN';
proc sql; select * from a where g not in (select g from none); quit;
title 'T5 delete, empty IN: nothing deleted';
data c; set a; run;
proc sql; delete from c where id in (select id from none); select count(*) as n from c; quit;
title 'T6 delete, empty NOT IN: everything deleted';
proc sql; delete from c where id not in (select id from none); select count(*) as n from c; quit;
title 'T7 update, empty NOT IN: every row';
data c; set a; run;
proc sql; update c set f=7 where id not in (select id from none); select * from c; quit;
title 'T8 correlated IN, empty for some outer rows';
proc sql; select * from a where id in (select k from b where b.k = a.id and b.v > 15); quit;
title 'T9 correlated NOT IN, empty for some outer rows';
proc sql; select * from a where id not in (select k from b where b.k = a.id and b.v > 15); quit;
title 'T10 CASE';
proc sql; select id, case when id in (select id from none) then 'in' else 'out' end as c1,
  case when id not in (select id from none) then 'notin' else 'other' end as c2 from a; quit;
title 'T11 HAVING, empty IN: no groups';
proc sql; select g, count(*) as n from a group by g having count(*) in (select id from none); quit;
title 'T12 HAVING, empty NOT IN: every group';
proc sql; select g, count(*) as n from a group by g having count(*) not in (select id from none); quit;
title 'T13 combined with OR, AND and a prefix NOT';
proc sql;
select * from a where id in (select id from none) or f = 0;
select * from a where not (id in (select id from none)) and id > 1;
select * from a where not id in (select id from none);
select * from a where f+1 in (select id from none) or f*2 not in (select id from none);
quit;
title 'T14 non-empty IN still works';
proc sql; select * from a where id in (select k from b where v > 15); quit;
