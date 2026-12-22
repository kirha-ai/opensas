/* GAP-sqlupdatemore (SAS 9.4 run): a select item has no implicit alias —
   `x*2 y` is ERROR 22-322 (an alias needs AS). opensas used to evaluate x*2
   and drop `y`, naming the column _COL1. expect-rc: 1 */
data t; input x; datalines;
1
;
run;
proc sql; select x*2 y from t; quit;
