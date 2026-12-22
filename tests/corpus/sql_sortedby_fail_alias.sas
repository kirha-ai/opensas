/* GAP-sortedbymore: the rows that pass the WHERE are the ones checked (x>1
   leaves a, c, a), and a table alias is named in the SAS 9.4 M9 error:
   "The sort order validation of SQL table WORK.E (alias = T) failed."
   A plain SELECT stops too (SAS prints the rows before the first one out of
   order; here nothing is printed).
   expect-rc: 1 */
data a; input g $ x; datalines;
b 1
a 2
c 3
a 4
;
proc sort data=a out=s; by g; run;
data e(sortedby=g); set a; run;
proc sql; select g, x from e as t where x>1 order by t.g; quit;
