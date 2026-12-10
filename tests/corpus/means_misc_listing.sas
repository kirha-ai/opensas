/* PROC MEANS listing details (SAS 9.4 runs):
   - `class g / missing` keeps the missing level of g only; a CLASS variable
     of another statement still drops its missing observations;
   - a name prefix list matching no variable (`var zz:`, `class zz:`) is a
     WARNING and drops out: an emptied VAR list analyzes the default
     variables, an emptied CLASS list groups nothing;
   - a CLASS variable under a named SAS numeric format lists at the format's
     DEFAULT width with the spec's decimals (DATE9. as `31DEC19`, COMMA12.2
     in 6 columns, DATETIME20. in 16); a plain w.d keeps its width.
   Invented data. Expected output: SAS 9.4 listing of this program.
   expect-rc: 1 */
options nocenter ls=100 ps=max nodate nonumber;
data a;
  input g $ h x y d :date9. v;
  dt = d*86400 + 3600;
  format d date9.;
  datalines;
a 1 1 10 01JAN2020 1234.5
a . 2 20 15MAR2021 7
. 2 3 30 01JAN2020 1234567.25
b 2 4 40 31DEC2019 -0.25
b . 5 50 15MAR2021 7
;
run;
title 'CLASS / MISSING applies to its own statement';
proc means data=a n;
  class g / missing;
  class h;
  var x;
run;
proc means data=a n;
  class h;
  class g / missing;
  var x;
run;
title 'prefix lists matching nothing';
proc means data=a n;
  var zz:;
run;
proc means data=a n;
  var x zz:;
run;
proc means data=a n;
  class zz:;
  var x;
run;
title 'CLASS formats';
proc means data=a n mean;
  class d;
  var x;
run;
proc means data=a n; class d; format d date5.; var x; run;
proc means data=a n; class d; format d date11.; var x; run;
proc means data=a n; class d; format d yymmdd10.; var x; run;
proc means data=a n; class d; format d mmddyy8.; var x; run;
proc means data=a n; class d; format d worddate18.; var x; run;
proc means data=a n; class v; format v comma6.2; var x; run;
proc means data=a n; class v; format v comma12.2; var x; run;
proc means data=a n; class v; format v dollar12.2; var x; run;
proc means data=a n; class v; format v 8.2; var x; run;
proc means data=a n; class v; format v 12.3; var x; run;
proc means data=a n; class v; format v percent8.2; var x; run;
proc means data=a n; class v; format v e10.; var x; run;
proc means data=a n; class v; format v 6.; var x; run;
proc means data=a n; class dt; format dt datetime20.; var x; run;
proc means data=a n; class dt; format dt datetime16.; var x; run;
