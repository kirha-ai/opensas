/* PROC MEANS/SUMMARY CLASS level order (SAS 9.4 runs). Each CLASS variable
   ranks its own levels; the groups sort by those ranks, leftmost first:
   ORDER=INTERNAL (default) by unformatted value, FORMATTED by formatted text,
   DATA by first appearance, FREQ by descending frequency with ties in data
   order. CLASS `/ ORDER= DESCENDING` apply to that statement's variables and
   override the procedure's ORDER=. DESCENDING reverses INTERNAL, FORMATTED
   and DATA and has no effect under FREQ. TYPES and WAYS together request
   the union of their types. The OUTPUT data set follows the same order
   (means_class_order_out.sas).
   Invented data. Expected output: SAS 9.4 listing of this program. */
options nocenter ls=100 ps=max nodate nonumber;
data b;
  input g $ h x k;
  datalines;
c 2 5 1
c 1 3 1
a 1 4 1
a 1 6 2
z 2 2 2
z 2 7 2
z 3 1 2
a 3 8 2
c 3 9 2
q 3 2 2
;
run;
proc format;
  value hf 1='one' 2='two' 3='three';
run;
title 'ORDER=FREQ: per variable, ties in data order';
proc means data=b order=freq n mean;
  class g h;
  var x;
run;
title 'CLASS ORDER=FREQ DESCENDING: DESCENDING has no effect';
proc means data=b descending n mean;
  class g h / order=freq descending;
  var x;
run;
title 'CLASS DESCENDING, CLASS ORDER=DATA, TYPES';
proc means data=b descending n mean;
  class g / descending;
  class h / order=data;
  var x;
  types g h g*h;
run;
title 'CLASS ORDER=DATA DESCENDING; procedure ORDER=FREQ elsewhere';
proc means data=b order=freq n;
  class g / order=data descending;
  class h;
  var x;
run;
title 'ORDER=FORMATTED, ascending and DESCENDING; DESCENDING by value';
proc means data=b n;
  class h / order=formatted;
  format h hf.;
  var x;
run;
proc means data=b n;
  class h / order=formatted descending;
  format h hf.;
  var x;
run;
proc means data=b n;
  class h / descending;
  format h hf.;
  var x;
run;
title 'ORDER=FREQ within BY groups';
proc means data=b n;
  by k;
  class g / order=freq;
  var x;
run;
title 'TYPES and WAYS together';
proc means data=b n mean;
  class g h;
  types h;
  ways 2;
  var x;
run;
data v;
  input h x;
  datalines;
10 1
9 2
100 3
-1 4
. 5
9 6
;
run;
title 'numeric ORDER=FORMATTED compares BEST12. text; MISSING levels';
proc means data=v missing n;
  class h / order=formatted;
  var x;
run;
proc means data=v missing n;
  class h / descending;
  var x;
run;
proc summary data=v missing order=freq print n;
  class h;
  var x;
run;
