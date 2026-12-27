/* GAP-viewsandouts: a view cannot take the name of a data set. SAS 9.4:
   "ERROR: Unable to create WORK.T.VIEW because WORK.T.DATA already exists."
   and "ERROR: SQL view was not defined due to errors." expect-rc: 1 */
data t; input g $ x; datalines;
a 1
b 3
;
run;
proc sql; create view v as select g, x*2 as y from t; quit;
proc sql; create view t as select * from v; quit;
