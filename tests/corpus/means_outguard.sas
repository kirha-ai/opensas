/* GAP-sysinfometa: PROC MEANS OUTPUT OUT= with a CLASS var and NO explicit
   statistic list writes the _STAT_ form with the class column and one block of
   five rows per _TYPE_ level and class value (expected statistics). It used to
   stop the step as unsupported. */
data d;
  do g = 1 to 2;
    x = g;
    output;
  end;
run;
proc means data=d;
  class g;
  output out=o;
run;
proc print data=o noobs;
run;
