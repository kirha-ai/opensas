/* ODS SELECT / EXCLUDE name(PERSIST). Tables kept per step, as real SAS 9.4
   lists them for this program (SAS 9.4 Output Delivery System: ODS SELECT):
   step 1-2  select Moments(persist)            -> Moments; Moments
   step 3    after ODS SELECT ALL               -> every table
   step 4-5  exclude Moments(persist) Quantiles -> no Moments, no Quantiles;
                                                   then no Moments only
   step 6-7  select Moments(persist) Quantiles  -> both; then Moments
   step 8-10 select Moments(persist), then a plain ODS SELECT Quantiles
             -> Moments; Moments and Quantiles; Moments
   opensas used to stop on "(persist)". */
options nodate nonumber;
data d; input x y z @@; datalines;
1 2 4 2 5 3 3 5 6 4 9 5 5 8 7 6 13 9 7 12 8 8 17 10
;
run;
title 'steps 1-3';
ods select Moments(persist);
proc univariate data=d; var x; run;
proc univariate data=d; var y; run;
ods select all;
proc univariate data=d; var z; run;
title 'steps 4-5';
ods exclude Moments(persist) Quantiles;
proc univariate data=d; var x; run;
proc univariate data=d; var y; run;
ods exclude none;
title 'steps 6-7';
ods select Moments (persist) Quantiles;
proc univariate data=d; var x; run;
proc univariate data=d; var y; run;
ods select all;
title 'steps 8-10';
ods select Moments(persist);
proc univariate data=d; var x; run;
ods select Quantiles;
proc univariate data=d; var y; run;
proc univariate data=d; var z; run;
ods select all;
