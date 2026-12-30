/* BUG-rankranksexisting — one name written twice in the RANKS statement.
   SAS 9.4 runs: the first use keeps the name, each later one is left out
   with "WARNING: Variable r defined twice. x2 will be replaced." and that
   VAR variable (x2) takes its ranks in place, losing its format and
   labelled as without a RANKS statement. `ranks g g` with g in the input
   warns for both reasons. opensas wrote every duplicate as its own column.
   Control: one VAR variable listed twice with two RANKS names is fine.
   expect-rc: 1 */
data a; input x1 x2 g; format x2 6.1; label x2='second'; datalines;
3 40 1
1 10 1
2 30 2
5 20 2
;
run;
title 'ranks r r';
proc rank data=a out=o1; var x1 x2; ranks r r; run;
proc print data=o1; run;
data _null_; set o1(obs=1); length l $40; l=vlabel(x2); put l=; run;
title 'ranks r r r';
proc rank data=a out=o2; var x1 x2 g; ranks r r r; run;
proc print data=o2; run;
title 'ranks r s r';
proc rank data=a out=o3; var x1 x2 g; ranks r s r; run;
proc print data=o3; run;
title 'ranks g g, g exists';
proc rank data=a out=o4; var x1 x2; ranks g g; run;
proc print data=o4; run;
title 'control: var x1 x1; ranks r1 r2';
proc rank data=a out=o5; var x1 x1; ranks r1 r2; run;
proc print data=o5; run;
