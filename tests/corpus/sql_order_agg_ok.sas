/* BUG-orderbyagg: the ORDER BY shapes SAS 9.4 ACCEPTS next to a grouped
   aggregate: SELECT alias, CALCULATED alias, position, an expression of the
   alias, a CASE over the alias (bare or CALCULATED), and a MULTI-argument sum/mean (per-row function, not a summary).
   Any summary function inside ORDER BY is an ERROR (see sql_order_agg.sas). */
data d;
  input dept $ x y;
  datalines;
sales 5 1
sales 7 1
hr 1 2
it 2 3
it 3 3
it 4 3
;
run;

proc sql;
  create table a1 as select dept, sum(x) as s from d group by dept order by s;
  create table a2 as select dept, sum(x) as s from d group by dept order by calculated s desc;
  create table a3 as select dept, count(*) as n from d group by dept order by 2, 1;
  create table a4 as select dept, sum(x) as s from d group by dept order by s + 1 desc;
  create table a6 as select dept, sum(x) as s from d group by dept
    order by case when calculated s >= 10 then 0 else 1 end, dept;
  create table a7 as select dept, sum(x) as s from d group by dept
    order by case when s >= 10 then 1 else 0 end, dept;
  create table a5 as select dept, x, y from d order by sum(x, y) desc, x;
quit;

proc print data=a1 noobs; run;
proc print data=a2 noobs; run;
proc print data=a3 noobs; run;
proc print data=a4 noobs; run;
proc print data=a5 noobs; run;
proc print data=a6 noobs; run;
proc print data=a7 noobs; run;
