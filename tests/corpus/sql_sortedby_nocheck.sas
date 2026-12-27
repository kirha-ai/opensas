/* GAP-sortedbymore: PROC SQL over a table whose sort record was only
   asserted (sortedby=g, Validated NO) and whose rows are NOT in that order.
   Real SAS 9.4 M9 (SAS Studio) creates every table below without an error,
   with these rows:
   - an ORDER BY the record already answers is NOT sorted when the select
     list has a computed or constant item (q9, r5, r27) or the WHERE holds a
     subquery (r23): the rows come out as they are, b a c a;
   - more keys than the record (q4), another direction (q3, r18), DISTINCT
     (q7, r13) and sortedby=_null_ (q12) sort as usual; a WHERE that leaves
     rows in order (r9) passes the check.
   The shapes SAS checks and stops on: sql_sortedby_fail_*.sas. */
data a; input g $ x; datalines;
b 1
a 2
c 3
a 4
;
proc sort data=a out=s; by g; run;
data e(sortedby=g); set a; run;
data e3(sortedby=g); set s; run;
data ed(sortedby=descending g); set a; run;
proc sql;
  create table q2 as select * from e order by x;
  create table q3 as select * from e order by g desc;
  create table q4 as select * from e order by g, x;
  create table q7 as select distinct g from e;
  create table q8 as select * from e3 order by g;
  create table q9 as select g, x*2 as y from e order by g;
  create table q12 as select * from e(sortedby=_null_) order by g;
  create table r5 as select *, x*2 as y from e order by g;
  create table r8 as select count(*) as n from e;
  create table r9 as select * from e where g='a' order by g;
  create table r13 as select distinct g from e order by g;
  create table r18 as select * from ed order by g;
  create table r20 as select * from e;
  create table r23 as select * from e where x in (select x from a) order by g;
  create table r27 as select g, x, 1 as one from e order by g;
quit;
proc print data=q3; run;
proc print data=q12; run;
proc print data=r5; run;
proc print data=r23; run;
proc print data=q7; run;
proc print data=q4; run;
proc print data=q9; run;
proc print data=r9; run;
proc print data=r18; run;
proc print data=r20; run;
proc print data=r27; run;
