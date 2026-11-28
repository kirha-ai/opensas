/* expect-rc: 1
 * STAT-HPQUANTSELECT-001: invalid declarations are user errors (rc 1) with
 * the SAS 9.4 wording and no listing: a second WEIGHT statement, a character
 * WEIGHT variable, ALPHA= outside (0,1), NAMELEN= outside 20..128, an unknown
 * ID variable.
 * Invented data; expected listing verified against a SAS 9.4 run of the same
 * program (2026-11-28); Number of Threads is opensas's truthful 1.
 */
options nosyntaxcheck nodate nonumber nocenter linesize=160 pagesize=max;
data d;
input g y x c $ wt id;
datalines;
1 3 1 a 1 1
1 5 2 b 2 2
1 4 3 a 1 3
1 7 4 b 0 4
1 6 5 a -1 5
1 . 6 b 1 6
1 8 . a 1 7
1 9 8 . 1 8
1 10 9 b . 9
1 11 10 a 1 10
1 12 12 b 1 11
2 2 1 b 1 12
2 4 2 a 1 13
2 5 3 b 2 14
2 6 4 a 1 15
2 9 5 b 1 16
2 8 6 a 1 17
;
title 'P4 dup weight';
proc hpquantselect data=d;
model y=x; weight wt; weight id;
run;
title 'P5 char weight';
proc hpquantselect data=d;
model y=x; weight c;
run;
title 'P6 alpha bad';
proc hpquantselect data=d alpha=1.5;
model y=x;
run;
title 'P7 namelen 10';
proc hpquantselect data=d namelen=10;
model y=x;
run;
title 'P10 bad id';
proc hpquantselect data=d;
model y=x; id nosuch;
run;
