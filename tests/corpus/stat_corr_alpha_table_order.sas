/* PROC CORR lists Cronbach Coefficient Alpha and its deleted-variable table
   right after Simple Statistics, ahead of every correlation table. The trace
   records below are the ones real SAS 9.4 writes for this step, in order.
   opensas used to list the two Cronbach tables after the Hoeffding table. */
options nodate nonumber;
data d; input x y w @@; datalines;
1 2 1 2 5 2 3 5 1 4 9 1 5 8 3 6 13 1 7 12 1 8 17 2
;
run;
ods trace on;
proc corr data=d spearman kendall hoeffding fisher cov alpha nomiss; var x y w; run;
ods trace off;
