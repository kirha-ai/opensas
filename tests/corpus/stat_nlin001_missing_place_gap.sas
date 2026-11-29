/* expect-rc: 2
   STAT-NLIN-001 boundary: a missing MODEL variable in a position whose
   missing-values NOTE SAS 9.4 has not been checked for (here two places on
   different rows: x missing on one, z on another). The step
   must fail visibly (D-009 gap) and print nothing. Data: invented. */
options nosyntaxcheck obs=max firstobs=1 nodate nonumber nocenter linesize=160 pagesize=max nostimer nofullstimer validvarname=v7 validmemname=compatible locale=en_US;
title; footnote;
data mx;
input x y z @@;
datalines;
1 2.1 1 2 3.9 . . 5.0 3 4 8.1 4 5 9.8 6 3 6.2 7
;
proc nlin data=mx;
parms a=1 b=1;
model y = a*log(x) + b*log(z);
run;
