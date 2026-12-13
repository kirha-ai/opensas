/* STAT-CLUSTER-001: the history prints the ID variable's formatted value
 * (a user format and $UPCASE.); invented 3-point distances.
 */
options nodate nonumber nocenter linesize=120;
title; footnote;
proc format; value $nm 'a'='Alpha' 'b'='Bravo' 'c'='Charlie';
run;
data d1(type=distance);
   length id $3; format id $upcase.;
   input id $ a b c;
   datalines;
a 0 . .
b 1 0 .
c 3 2 0
;
data d2(type=distance);
   length id $3; format id $nm.;
   input id $ a b c;
   datalines;
a 0 . .
b 1 0 .
c 3 2 0
;
proc cluster data=d1 method=average plots=none; id id; var a b c; run;
proc cluster data=d2 method=single plots=none; id id; var a b c; run;
