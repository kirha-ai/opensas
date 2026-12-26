/* GAP-emptyoutputmore: PROC REPORT OUT= writes the report's rows as a data set
   (it was rejected as an unsupported proc option). Values are those of SAS
   9.4M9 runs: one variable per COLUMN item in COLUMN order, then _BREAK_
   ($32, blank on a row that is not a break line); each variable keeps its
   type, length and format (a DEFINE FORMAT= is not carried) and its label is
   the column header (DEFINE header with its split character, else the label,
   else the name); a repeated ORDER value is not blank; a NOPRINT column is
   present; an `item=alias` column has the alias name; an analysis column
   holds its statistic (N of a detail row is 1); an all-analysis report is one
   row of sums; OUT=(data set options) apply. */
data a; input g $ x y; label x='The X'; format y 6.1; datalines;
b 2 5
a 1 4
a 3 6
;
run;
title 'R1'; proc report data=a nowd out=o1; column g x y; run;
proc contents data=o1 varnum; run;
proc print data=o1; run;
title 'R2'; proc report data=a nowd out=o2(keep=g x); column g x y; define g / display; define x / display; run;
proc print data=o2; run;
title 'R3 order'; proc report data=a nowd out=o3; column g x y; define g / order; run;
proc print data=o3; run;
title 'R5'; proc report data=a nowd out=o5; column x y; run;
proc print data=o5; run;
title 'R6 alias'; proc report data=a nowd out=o6; column g x x=x2; define x / display; define x2 / display; run;
proc print data=o6; run;
title 'R4'; proc report data=a nowd out=o4; column x g y; define x / display 'Ex'; define y / display format=8.3 'Why/two'; define g / noprint; run;
proc contents data=o4 varnum; run;
proc print data=o4; run;
title 'R7 stat'; proc report data=a nowd out=o7; column g x y; define x / analysis mean; define y / analysis n 'cnt'; run;
proc print data=o7; run;
title 'R8 where'; proc report data=a(where=(x>1)) nowd out=o8(rename=(x=xx) where=(y>5)); column g x y; run;
proc print data=o8; run;
