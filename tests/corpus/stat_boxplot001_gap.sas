/* expect-rc: 2
 * STAT-BOXPLOT-001: valid PROC BOXPLOT requests outside the implemented
 * default ODS Graphics box plot fail visibly (D-009 gap): here the
 * traditional-graphics box plot drawn when ODS Graphics is off. Invented data.
 */
options nodate nonumber nocenter;
title; footnote;
data a;
  input g y;
  datalines;
1 5
1 3
2 7
;
run;
ods graphics off;
proc boxplot data=a; plot y*g; run;
