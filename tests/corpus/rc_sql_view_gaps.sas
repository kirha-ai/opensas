/* GAP-viewsandouts: what stays a loud gap for views: DESCRIBE VIEW (SAS
   prints the query re-formatted by its own rules). expect-rc: 2 */
data t; input g $ x; datalines;
a 1
b 3
;
run;
proc sql; create view v as select g, x*2 as y from t; quit;
proc sql; describe view v; quit;
