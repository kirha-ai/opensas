/* GAP-sortedbymore: GROUP BY the asserted key over rows that are not in
   that order is the same SAS 9.4 M9 error; no table.
   expect-rc: 1 */
data a; input g $ x; datalines;
b 1
a 2
c 3
a 4
;
proc sort data=a out=s; by g; run;
data e(sortedby=g); set a; run;
proc sql; create table r6 as select g, count(*) as n from e group by g; quit;
