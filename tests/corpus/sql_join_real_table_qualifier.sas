/* GAP-sqlqualmore / GAP-sqlaliasedtablename (SAS 9.4 runs): in a join a table that
   has an alias still answers to its own name as a qualifier — in the select list,
   WHERE, ON, ORDER BY, `t.*` and a correlated subquery. */
data t; input v w; datalines;
1 10
2 20
;
run;
data u; input v z; datalines;
1 100
2 200
;
run;
proc sql;
  select t.v from t as a, u as b where a.v=b.v;
  select t.v, b.z from t as a, u as b where a.v=b.v;
  select u.z from t as a, u as b where a.v=b.v;
  select t.v from t as a, u where t.v=u.v;
  select a.v from t as a, u as b where t.v=b.v;
  select t.* from t as a, u as b where a.v=b.v;
  select a.v from t as a inner join u as b on t.v=b.v;
  select a.v from t as a where a.v in (select v from u as b where t.v=b.v);
  select a.v from t as a, u as b where a.v=b.v order by t.v desc;
quit;
