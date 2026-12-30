/* GAP-rankvarlists — PROC RANK VAR takes every variable-list form.
   SAS 9.4 runs: `_numeric_`, `x:`, `a-numeric-b`, `_all_` and `a--b` over
   numeric variables rank each variable they name, in data set order, and
   combine with plain names (duplicates kept; RANKS counts the EXPANDED
   list). opensas looked each up as one variable ("Variable _NUMERIC_ not
   found.", "Variable X not found."), rc 1.
   A prefix or `_numeric_` matching nothing is a WARNING and drops out; a
   VAR list emptied that way warns "No variables to rank. Output data set
   will be identical to input data set." and copies the input.
   expect-rc: 1 */
data a; input g x1 c $ x2 y z1 gg; datalines;
1 3 a 40 7 2 1
1 1 b 10 5 9 1
2 2 c 30 6 4 2
2 5 d 20 8 1 2
;
run;
data n; set a(drop=c); run;
title '_numeric_';
proc rank data=a out=o1; var _numeric_; run;
proc print data=o1; run;
title '_numeric_ within BY g';
proc rank data=a out=o2; by g; var _numeric_; run;
proc print data=o2; run;
title 'x:';
proc rank data=a out=o3; var x:; run;
proc print data=o3; run;
title 'x: y with three RANKS names';
proc rank data=a out=o4; var x: y; ranks r1 r2 r3; run;
proc print data=o4; run;
title 'duplicate after expansion: x: x1';
proc rank data=a out=o5; var x: x1; ranks r1 r2 r3; run;
proc print data=o5; run;
title 'x1-numeric-y skips the character variable';
proc rank data=a out=o6; var x1-numeric-y; run;
proc print data=o6; run;
title 'x2--gg, all numeric';
proc rank data=a out=o7; var x2--gg; run;
proc print data=o7; run;
title '_all_ on an all-numeric data set';
proc rank data=n out=o8; var _all_; run;
proc print data=o8; run;
title 'numbered range x1-x2 still works';
proc rank data=a out=o9; var x1-x2; run;
proc print data=o9; run;
title 'prefix list in BY';
proc rank data=a out=o10; by g:; var x1; run;
proc print data=o10; run;
title 'q: matches nothing, y still ranked';
proc rank data=a out=o11; var q: y; run;
proc print data=o11; run;
title 'q: alone: nothing to rank, input copied';
proc rank data=a out=o12; var q:; run;
proc print data=o12; run;
title '_numeric_ with no numeric variable';
data ch; c='a'; d='b'; run;
proc rank data=ch out=o13; var _numeric_; run;
proc print data=o13; run;
