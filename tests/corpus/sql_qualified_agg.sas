/* A qualified column names that table's column everywhere in a PROC SQL query:
   inside summary functions, GROUP BY, HAVING, CASE and ORDER BY. */
data tr; input usubjid $ adt aval; datalines;
S1 1 10
S1 2 5
S1 3 8
;
run;
data a; input id v; datalines;
1 3
2 1
3 2
;
run;
data b; input id v; datalines;
1 10
1 30
2 20
3 5
;
run;
proc sql;
  create table o1 as select a.usubjid, a.adt, a.aval, min(b.aval) as nadir
  from tr a left join tr b on a.usubjid=b.usubjid and b.adt<a.adt
  group by a.usubjid, a.adt, a.aval order by a.adt;
  create table o2 as select a.id, max(b.v) as m from a, b where a.id=b.id group by b.id;
  create table o3 as select a.id, a.v, b.v as bv from a, b where a.id=b.id order by b.v;
  create table o4 as select -v as v from a order by a.v;
  create table o5 as select id from a order by abs(v-2.9);
  create table o6 as select v*-1 as v from a order by v+0;
  create table o7 as select a.id, a.v from a, b where a.id=b.id order by b.v*-1;
  create table o8 as select b.v, a.id from a, b where a.id=b.id order by a.v;
  create table o9 as select a.id as k, b.id as j from a full join b on a.id=b.id+2 order by b.id, a.id;
  create table o10 as select a.id, max(b.v) as v, sum(a.v) as s from work.a, work.b where a.id=b.id group by a.id;
  create table o11 as select a.id, max(b.v) as mx from a, b where a.id=b.id group by a.id having max(b.v) > min(a.v)+4 order by a.id;
quit;
data t; input g $ v k; datalines;
x 1 1
x 2 2
y 3 1
y 4 2
;
run;
data u; input k w; datalines;
1 10
2 20
;
run;
data z; input k w2; datalines;
1 100
2 200
;
run;
proc sql;
  create table s1 as select s.g, sum(s.v*2) as d, max(case when s.v>1 then s.v else 0 end) as m from t as s group by s.g;
  create table s2 as select sum(t.v*10) as d, sum(s.v) as e from t as s;
  create table s3 as select s.g, count(*) as n from t s group by s.g having sum(s.v*1)>3;
  create table s4 as select case when s.g='x' then 1 else 2 end as f, sum(s.v) as tot from t s group by s.g;
quit;
proc sql;
  create table th as select a.g, sum(b.w) as sw, sum(c.w2+a.v) as sc, max(case when c.k=1 then b.w else c.w2 end) as cs
     from t a inner join u b on a.k=b.k left join z c on b.k=c.k group by a.g;
  create table sj as select a.g, a.v, b.v as bv, max(b.v) as mx from t a, t b where a.g=b.g and a.k=1 and b.k=2 group by a.g, a.v, b.v;
  create table rm as select a.g, b.v, max(b.v) as mx, a.v*0+max(b.v) as e from t a, t b where a.g=b.g and a.k=1 group by a.g order by a.g, b.v desc;
  create table wk as select a.k, max(b.w) as m from work.t, work.u, t as a, u as b where t.k=u.k and a.k=b.k and t.k=a.k and t.g=a.g and a.v=t.v group by a.k;
  create table wk2 as select t.g, max(u.w) as m from work.t, work.u where t.k=u.k group by t.g order by t.g desc;
  create table cr as select g, v from work.t where exists (select * from work.u where u.k=t.k and u.w=20);
  create table o12 as select -v as v from t as s order by s.v desc;
  create table o13 as select a.v from t a, t b where a.g=b.g and a.k=1 and b.k=2 order by b.v*-1, a.v;
  create table o14 as select a.g, max(b.v) as mx from t a, t b where a.g=b.g group by a.g order by case when a.g='x' then 2 else 1 end, a.g;
quit;
%macro p(d); data _null_; set &d; put "&d " (_all_)(=); run; %mend;
%p(o1) %p(o2) %p(o3) %p(o4) %p(o5) %p(o6) %p(o7) %p(o8) %p(o9) %p(o10) %p(o11)
%p(s1) %p(s2) %p(s3) %p(s4) %p(th) %p(sj) %p(rm) %p(wk) %p(wk2) %p(cr) %p(o12) %p(o13) %p(o14)
