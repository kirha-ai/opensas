/* DISTINCT, UNION, INTERSECT and EXCEPT return rows ascending by every
   column; UNION ALL and OUTER UNION keep arm order; GROUP BY remerge is
   ordered by the group key. */
data t;
  input g $ h x;
  datalines;
b 2 1
a 1 2
c 1 4
d 2 0
;
data u;
  input g $ h x;
  datalines;
z 1 1
a 1 2
b 9 9
;
run;
proc sql;
  title 'distinct';
  select distinct g from t;
  title 'distinct two columns';
  select distinct h, g from t;
  title 'distinct with order by';
  select distinct g from t order by g desc;
  title 'union';
  select g from t union select g from u;
  title 'union all keeps order';
  select g from t union all select g from u;
  title 'except';
  select g from t except select g from u;
  title 'intersect';
  select g, h from t intersect select g, h from u;
  title 'intersect all';
  select h from t intersect all select h from u;
  title 'except all';
  select h from t except all select h from u;
  title 'remerge by group key';
  select g, x, sum(x) as s from t group by g;
  title 'remerge by non-selected key';
  select g, count(*) as n from t group by x;
quit;
data m;
  input g $ h $ x;
  datalines;
b p 1
a q 2
b q 3
a p 4
c p 5
;
run;
/* DESCENDING lists _TYPE_ high to low; class levels stay ascending. */
proc means data=m descending noprint;
  class g h;
  var x;
  output out=o1 sum=s;
run;
proc print data=o1; run;
proc means data=m descendtypes n;
  class g h;
  types g h;
  var x;
run;
