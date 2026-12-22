/* GAP-reportmore: a COMPUTE block assigns a numeric GROUP/ORDER variable.
   Real SAS 9.4 M9 (SAS Studio) prints these lines (blank lines aside):
   - the cell shows the assigned value, through the column's format (Z5.);
   - the rows keep the order and the repeat blanking of the data values;
   - on a row that repeats the value the variable is MISSING while the block
     runs (m = k gives a period there) and its cell stays blank whatever is
     assigned (k = 5, k = 77);
   - a block of another column may assign it too (k = k * 2, k = x.sum). */
data d;
  input g $ k x y;
  datalines;
a 1 10 1.5
a 2 20 2.5
b 1 30 3.5
b 3 40 4.5
;
options ls=80 nocenter;
title 'R1 order, k + 100';
proc report data=d nowd; column g k x; define g/order; define k/order; define x/display;
  compute k; k = k + 100; endcomp; run;
title 'R2 group, k + 100';
proc report data=d nowd; column g k x; define g/group; define k/group; define x/analysis sum;
  compute k; k = k + 100; endcomp; run;
title 'R3 assigned in the block of x';
proc report data=d nowd; column g k x; define g/order; define k/order; define x/display;
  compute x; k = k * 2; endcomp; run;
title 'R4 IF, k leftmost: the repeat row stays blank';
proc report data=d nowd; column k g x; define k/order; define g/order; define x/display;
  compute k; if k=1 then k = 9; endcomp; run;
title 'R5 format';
proc report data=d nowd; column g k x; define g/order; define k/order format=z5.; define x/display;
  compute k; k = k + 100; endcomp; run;
title 'R6 k leftmost, k + 100';
proc report data=d nowd; column k g x; define k/order; define g/order; define x/display;
  compute k; k = k + 100; endcomp; run;
title 'R7 a constant';
proc report data=d nowd; column k g x; define k/order; define g/order; define x/display;
  compute k; k = 5; endcomp; run;
title 'R8 missing on the repeat row';
proc report data=d nowd; column k g x m; define k/order; define g/order; define x/display; define m/computed;
  compute m; m = k; k = 77; endcomp; run;
title 'R9 one group variable';
proc report data=d nowd; column k x; define k/group; define x/analysis sum;
  compute k; k = k * 10; endcomp; run;
title 'R10 from the statistic';
proc report data=d nowd; column g k x; define g/group; define k/group; define x/analysis sum;
  compute x; k = x.sum; endcomp; run;
