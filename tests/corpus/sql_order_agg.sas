/* BUG-orderbyagg: SAS 9.4 rejects a summary function in ORDER BY with
   "Summary functions are restricted to the SELECT and HAVING clauses only."
   even when the SELECT list holds the same aggregate (measured on SAS 9.4).
   The whole job halts (rc 1); the legal shapes are in sql_order_agg_ok.sas.
   expect-rc: 1 */
data d;
  input dept $;
  datalines;
sales
sales
hr
it
it
it
;
run;

proc sql;
  create table t as select dept, count(*) as n from d group by dept order by count(*);
quit;

data _null_;
  put "not reached";
run;
