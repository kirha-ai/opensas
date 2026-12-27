/* GAP-sortedbymore: ORDER BY the asserted key over rows that are not in
   that order. Real SAS 9.4 M9: "ERROR: The sort order validation of SQL
   table WORK.E failed.", &SQLRC 24, the table is not created (it used to
   be sorted and created here).
   expect-rc: 1 */
data a; input g $ x; datalines;
b 1
a 2
c 3
a 4
;
proc sort data=a out=s; by g; run;
data e(sortedby=g); set a; run;
proc sql; create table q1 as select * from e order by g; quit;
proc print data=q1; run;
