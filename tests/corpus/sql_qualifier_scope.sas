/* BUG-sqlbadqualifier: qualifiers SAS 9.4 accepts keep working on a single
   table — the real table name even when the table has an alias, the alias,
   an inline-view alias, and an enclosing query's table inside a subquery.
   (A qualifier naming nothing in scope is an ERROR; that is pinned by the
   "BUG-sqlbadqualifier" test block in src/sql.zig, one program per case.) */
data t; v=1; w=2; output; v=2; w=3; output; run;
data u; v=1; z=9; output; run;
proc sql;
  select t.v from t as a;
  select a.v from t as a;
  select q.v from (select v from t) as q;
  select v from t where v in (select t.v from u);
  select v from t where exists (select * from u where u.v=t.v);
  select t.v, put(w, 5.2) as pw from t order by t.v;
quit;
