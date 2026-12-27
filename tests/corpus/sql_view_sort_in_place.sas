/* GAP-viewsandouts: PROC SORT without OUT= on a view. SAS 9.4: "ERROR:
   Cannot sort in place." and "ERROR: Unable to create WORK.V.DATA because
   WORK.V.VIEW already exists." expect-rc: 1 */
data t; input g $ x; datalines;
a 1
b 3
;
run;
proc sql; create view v as select g, x*2 as y from t; quit;
proc sort data=v; by descending y; run;
