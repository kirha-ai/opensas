/* GAP-viewsandouts: a view outlives its table and fails when READ. SAS 9.4:
   "ERROR: File WORK.T.DATA does not exist." and "ERROR: SQL View WORK.V
   could not be processed because at least one of the data sets, or views,
   referenced directly (or indirectly) by it could not be located, or opened
   successfully." opensas matches that exactly: it reports no third ERROR of
   its own, because the per-step input load already failed and the step is
   skipped. Oracle SAS 9.4M9: these two ERRORs and the stop NOTE, nothing
   else. expect-rc: 1 */
data t; input g $ x; datalines;
a 1
b 3
;
run;
proc sql; create view v as select g, x*2 as y from t; quit;
proc datasets lib=work nolist; delete t; quit;
proc print data=v; run;
