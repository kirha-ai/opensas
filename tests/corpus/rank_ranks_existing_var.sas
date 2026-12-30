/* BUG-rankranksexisting — several RANKS names, some of them VAR variables.
   SAS 9.4 runs. When RANKS name k is a VAR variable SAS leaves out the k-th
   VAR variable, not the named one. That is the plain replacement when the
   two coincide or the RANKS names permute the VAR list (`var x1 x2; ranks x2
   x1;` gives g x2 x1). Otherwise the named variable survives unranked, its
   rank column is refused with "WARNING: Variable x1 already exists on file
   WORK.O3." and the k-th VAR variable is gone (`var x1 x2; ranks g x1;`
   gives x1 g). The SAS result is the reference, quirk included; opensas
   wrote duplicate columns with no warning.
   Last step: the VAR variable listed twice and the second RANKS name taking
   it overflows SAS's variable count: ERROR, no OUT= data set.
   expect-rc: 1 */
data a; input x1 x2 g h; datalines;
3 40 1 9
1 10 1 7
2 30 2 8
5 20 2 6
;
run;
data t; set a(drop=h); run;
title 'swap: var x1 x2; ranks x2 x1';
proc rank data=t out=o1; var x1 x2; ranks x2 x1; run;
proc print data=o1; run;
title 'rotate: var x1 x2 g; ranks g x1 x2';
proc rank data=t out=o2; var x1 x2 g; ranks g x1 x2; run;
proc print data=o2; run;
title 'var x1 x2; ranks g x1';
proc rank data=t out=o3; var x1 x2; ranks g x1; run;
proc print data=o3; run;
title 'var x1 x2; ranks x1 g';
proc rank data=t out=o4; var x1 x2; ranks x1 g; run;
proc print data=o4; run;
title 'var x1 x2; ranks g x2';
proc rank data=t out=o5; var x1 x2; ranks g x2; run;
proc print data=o5; run;
title 'var x1 x2; ranks x2 g';
proc rank data=t out=o6; var x1 x2; ranks x2 g; run;
proc print data=o6; run;
title 'var x1 x2; ranks n x1';
proc rank data=t out=o7; var x1 x2; ranks n x1; run;
proc print data=o7; run;
title 'var x2 x1; ranks g x1';
proc rank data=t out=o8; var x2 x1; ranks g x1; run;
proc print data=o8; run;
title 'var x2 x1; ranks g x2';
proc rank data=t out=o9; var x2 x1; ranks g x2; run;
proc print data=o9; run;
title 'var g x2; ranks x2 x1';
proc rank data=t out=o10; var g x2; ranks x2 x1; run;
proc print data=o10; run;
title 'var x1 x2; ranks x2 x2';
proc rank data=a out=o11; var x1 x2; ranks x2 x2; run;
proc print data=o11; run;
title 'var x1 x2 g; ranks x2 g n';
proc rank data=a out=o12; var x1 x2 g; ranks x2 g n; run;
proc print data=o12; run;
title 'var x1 x2 g h; ranks h x1 g n';
proc rank data=a out=o13; var x1 x2 g h; ranks h x1 g n; run;
proc print data=o13; run;
title 'var h x1; ranks q h';
proc rank data=a out=o14; var h x1; ranks q h; run;
proc print data=o14; run;
title 'var x1 x1; ranks x1 n';
proc rank data=a out=o15; var x1 x1; ranks x1 n; run;
proc print data=o15; run;
options nosyntaxcheck; /* let the probe after the failed step run */
title 'var x1 x1; ranks n x1: too many variables, no o16';
proc rank data=a out=o16; var x1 x1; ranks n x1; run;
data _null_; e = exist('work.o16'); put 'o16 exists=' e; run;
