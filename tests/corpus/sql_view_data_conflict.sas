/* GAP-viewsandouts: a data set cannot take the name of a view. SAS 9.4:
   "ERROR: Unable to create WORK.V.DATA because WORK.V.VIEW already exists."
   (DATA step; CREATE TABLE gives the same line). expect-rc: 1 */
data t; input g $ x; datalines;
a 1
b 3
;
run;
proc sql; create view v as select g, x*2 as y from t; quit;
data v; x=1; run;
