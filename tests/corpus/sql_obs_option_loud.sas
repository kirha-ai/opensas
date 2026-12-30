/* BUG-sqlobsoption, the forms that fail LOUD: under the OBS=/FIRSTOBS= system
   options SAS 9.4M9 optimizes these queries in ways this build does not
   reproduce, so each is refused (rc 2) instead of printing other rows.
   SAS results with x=1..5 and OBS=2, for the record:
     L1 the filter on a join key is copied to the other table: 3 30, 4 40
        (a alone filtered would give no row);
     L2 the same through ON: 3 30, 4 40;        L3 a LEFT join: 3 ., 4 .;
     L4 the outer WHERE is merged into the in-line view: 3, 4;
     L5 an in-line view in a join: 3 30, 4 40;
     L6 HAVING without GROUP BY is a WHERE: 3, 4;
     L7 NOT ( … OR CASE … ) is rewritten and half of it passed down: 4;
     L8 an outer join of three tables with a single-table condition.
   A step without the options, and one after the reset, still run.
   Invented data (D-011). expect-rc: 2 */
data a; do x=1 to 5; g=mod(x,2); output; end; run;
data b; do x=1 to 5; y=x*10; output; end; run;
data c; do x=1 to 5; z=x*100; output; end; run;
options obs=2;
proc sql; select a.x, b.y from a, b where a.x=b.x and a.x>=3; quit;
proc sql; select a.x, b.y from a inner join b on a.x=b.x and a.x>=3; quit;
proc sql; select a.x, b.y from a left join b on a.x=b.x where a.x>=3; quit;
proc sql; select * from (select x from a) where x>=3; quit;
proc sql; select v.x, b.y from (select x from a where x>=3) as v, b where v.x=b.x; quit;
proc sql; select x from a having x>=3; quit;
proc sql; select x from a where not (x<3 or case when x>3 then 0 else 1 end=1); quit;
proc sql; select a.x, b.y, c.z from a left join b on a.x=b.x, c where c.z>=300; quit;
proc sql;
  options firstobs=2 obs=max;
  select a.x, b.y from a, b where a.x=b.x and b.x in (3,4);
quit;
options obs=max firstobs=1;
title 'the same query without the options';
proc sql; select a.x, b.y from a, b where a.x=b.x and a.x>=3 order by a.x; quit;
