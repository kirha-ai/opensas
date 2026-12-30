/* BUG-rankranksexisting — PROC RANK with a RANKS name the input already has.
   SAS 9.4 runs: "WARNING: Variable x2 defined twice. It will be replaced.",
   the old variable is left out and the rank column goes last (x1 g x2);
   the same when the name is the VAR variable itself, a BY variable or a
   character variable, with OUT= equal to the input and under OUT=(KEEP=).
   The name is spelled as RANKS wrote it and carries only the rank label.
   opensas wrote two columns of that name (old values and ranks), no warning.
   Controls: no RANKS statement replaces in place, a new RANKS name appends;
   neither warns.
   expect-rc: 1 */
data a; input x1 x2 g; datalines;
3 40 1
1 10 1
2 30 2
5 20 2
;
run;
title 'ranks names an existing variable';
proc rank data=a out=o1; var x1; ranks x2; run;
proc print data=o1; run;
title 'ranks names the VAR variable itself';
proc rank data=a out=o2; var x1; ranks x1; run;
proc print data=o2; run;
title 'ranks names the BY variable';
proc rank data=a out=o3; by g; var x1; ranks g; run;
proc print data=o3; run;
title 'descending within BY, ranks names an existing variable';
proc rank data=a out=o4 descending; by g; var x2; ranks x1; run;
proc print data=o4; run;
title 'out= is the input';
data b; set a; run;
proc rank data=b out=b; var x1; ranks x2; run;
proc print data=b; run;
title 'RANKS spelling wins; old label and format are gone';
data d; set a; label x2='old label'; format x2 8.2; run;
proc rank data=d out=o5; var x1; ranks X2; run;
proc print data=o5; run;
data _null_; set o5(obs=1); length l $40; l=vlabel(X2); put l=; run;
title 'existing character variable becomes the numeric rank';
data c; input x1 c $; datalines;
3 a
1 b
2 c
;
run;
proc rank data=c out=o6; var x1; ranks c; run;
proc print data=o6; run;
title 'keep= on out=';
proc rank data=a out=o7(keep=x2); var x1; ranks x2; run;
proc print data=o7; run;
title 'two ranks names, one existing';
proc rank data=a out=o8; var x2 g; ranks x1 newr; run;
proc print data=o8; run;
title 'control: no RANKS statement';
proc rank data=a out=o9; var x1; run;
proc print data=o9; run;
title 'control: new RANKS name';
proc rank data=a out=o10; var x1; ranks r; run;
proc print data=o10; run;
