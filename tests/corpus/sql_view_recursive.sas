/* GAP-viewsandouts: a view that refers to itself is defined, and reading it
   stops at 50 references. SAS 9.4: "ERROR: The current reference to SQL View
   WORK.V has exceeded PROC SQL's limit of 50 references to a single view in a
   SQL statement. ..." then the "could not be processed" ERROR. The third
   ERROR is opensas's own. expect-rc: 1 */
data t; input g $ x; datalines;
a 1
b 3
;
run;
proc sql; create view v as select g, x*2 as y from t; quit;
proc sql; create view v as select * from v; quit;
proc print data=v; run;
