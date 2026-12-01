/* ODS TRACE ON / LABEL adds the Label Path line and / LISTING writes the
   records into the listing ahead of each table instead of the log. Every
   record below is the one real SAS 9.4 writes for this program (SAS 9.4
   Output Delivery System: ODS TRACE). Label paths: the procedure label, the
   BY line with variable labels and formatted values, the variable, one
   `name = level` segment per CLASS variable, then the table label; CLASS
   levels are also path segments after the variable (Univariate.x.'00'n.a).
   opensas used to stop on both options. */
options nodate nonumber;
data d; input x y g h $ @@; format g z2.; label h='Aitch'; datalines;
1 2 0 a 2 5 0 b 3 5 0 a 4 9 0 b 5 8 1 a 6 13 1 b 7 12 1 a 8 17 1 b
;
run;
proc sort data=d; by g h; run;
ods trace on / label;
ods select Moments;
proc univariate data=d; by g h; var x; run;
ods select Moments;
proc univariate data=d; class g h; var x; run;
ods select PearsonCorr;
proc corr data=d; by g; var x y; run;
ods trace off;
ods trace on / listing label;
ods select Quantiles;
proc univariate data=d; var x y; run;
ods trace off;
ods select Quantiles;
proc univariate data=d; var x; run;
