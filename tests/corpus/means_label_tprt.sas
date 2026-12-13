/* expect-rc: 1 (the duplicate-variable WARNINGs, as in SAS)
 * PROC MEANS listing: variable labels (a Label column in the variable table,
 * the label after the name in "Analysis Variable :"), t Value with two
 * decimals and Pr > |t| as PVALUE6.4 whatever MAXDEC= says. OUTPUT with
 * unnamed LCLM= UCLM= MEAN= on one variable keeps the first (two-sided LCLM)
 * as x and warns about the others. Invented data.
 */
options nodate nonumber nocenter linesize=120;
title; footnote;
data a;
  input g $ x y z;
  label x='Weight in kg' y='Height';
  datalines;
a 1.5 10 100
a 2.25 12 101
b 3 13 102
b 4.75 18 103
b 5 20 104
;
proc means data=a n mean t prt maxdec=3;
  var x y z;
run;
proc means data=a;
  var x;
run;
proc means data=a mean t prt;
  class g;
  var x;
run;
proc means data=a noprint;
  var x;
  output out=o lclm= uclm= mean=;
run;
proc print data=o; run;
