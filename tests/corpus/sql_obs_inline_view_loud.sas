/* BUG-sqlobsinlineview, the in-line view forms that still fail LOUD under the
   OBS=/FIRSTOBS= system options: SAS 9.4M9 hands part of the outer condition
   to the table the view reads, which this build does not reproduce, so each
   is refused (rc 2) instead of printing other rows. SAS results with x=1..5
   and FIRSTOBS=2, for the record:
     L1 a correlated subquery over a view: no rows (the correlation is applied
        to b before FIRSTOBS counts; the view alone would give 2, 3, 4);
     L2 an outer WHERE on a view: 4, 5 (the view alone would give 3, 4, 5);
     L3 a LEFT join to a view with ON: 2 2, 3 3, 4 4, 5 5;
     L4 a FULL join of two views with ON: 2 ., 3 3, 4 4, 5 5, . 6.
   A view with no outer condition on it is exact: see sql_obs_inline_view.
   Invented data (D-011). expect-rc: 2 */
data a; do x=1 to 5; g=mod(x,2); output; end; run;
data b; set a; run;
options firstobs=2;
proc sql; select x from a where exists (select 1 from (select x from b) as v where v.x=a.x+1); quit;
proc sql; select x from (select x from a) where x>=3; quit;
proc sql; select a.x, p.x as y from a left join (select x from b) as p on a.x=p.x; quit;
proc sql; select p.x, q.x as y from (select x from a) as p full join (select x+1 as x from b) as q on p.x=q.x; quit;
options obs=max firstobs=1;
title 'the same queries without the options';
proc sql;
  select x from a where exists (select 1 from (select x from b) as v where v.x=a.x+1);
  select x from (select x from a) where x>=3;
  select a.x, p.x as y from a left join (select x from b) as p on a.x=p.x;
quit;
options obs=max firstobs=1;
