/* GAP-sysinfometa: PROC MEANS OUTPUT / WAYS and / LEVELS, TYPES/WAYS
   statements with OUTPUT OUT=, NWAY under TYPES/WAYS, and DESCENDING with
   the CLASS _STAT_ form. Expected values from SAS 9.4 runs: the column order
   is CLASS variables, ID variables, _WAY_, _TYPE_, _LEVEL_, _FREQ_; _LEVEL_
   counts the groups within each _TYPE_ (per BY group); TYPES/WAYS keep only
   the requested _TYPE_ values and NWAY then has no effect on the data set. */
data d;
  input g $ h $ k x y;
  datalines;
a p 1 1 10
a q 2 2 20
b p 1 3 30
b q 1 4 40
b q 2 5 50
a p 2 6 60
;
proc means data=d noprint;
  class g h;
  id k;
  output out=o1 mean(x)=mx sum(y)=sy / ways levels;
run;
proc print data=o1; run;
proc means data=d noprint;
  class g h;
  output out=o2 mean(x)=mx / levels;
run;
proc print data=o2; run;
proc means data=d noprint;
  class g h;
  output out=o3 mean(x)=mx / ways;
run;
proc print data=o3; run;
proc means data=d noprint nway;
  class g h;
  output out=o4 n(x)=nx / ways levels;
run;
proc print data=o4; run;
proc means data=d noprint descending;
  class g h;
  output out=o5 mean(x)=mx / levels ways;
run;
proc print data=o5; run;
proc sort data=d out=ds; by k; run;
proc means data=ds noprint;
  by k;
  class g;
  output out=o6 mean(x)=mx / levels ways;
run;
proc print data=o6; run;
proc means data=d noprint;
  output out=o7 mean(x)=mx / levels ways;
run;
proc print data=o7; run;
proc means data=d noprint;
  class g h;
  ways 1;
  output out=o8 mean(x)=mx;
run;
proc print data=o8; run;
proc means data=d noprint;
  class g h;
  types () g*h;
  output out=o9 mean(x)=mx / levels ways;
run;
proc print data=o9; run;
proc means data=d noprint descending;
  class g h;
  var x y;
  output out=o10;
run;
proc print data=o10; run;
proc means data=d noprint;
  class g h;
  var x;
  output out=o11 / levels ways;
run;
proc print data=o11; run;
proc means data=d noprint nway;
  class g h;
  types g g*h;
  output out=o12 mean(x)=mx;
run;
proc print data=o12; run;
proc means data=d noprint nway;
  class g h;
  ways 1;
  output out=o13 mean(x)=mx;
run;
proc print data=o13; run;
