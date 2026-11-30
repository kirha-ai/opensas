/* expect-rc: 1
 * STAT-HPQUANTSELECT-001: no usable observation (all weights zero; an empty
 * input data set): the pre-fit tables print with Used 0, then the SAS error
 * 'No valid observations ...' (user error, rc 1).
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
title 'P8 all weights zero';
data z; set d; wt=0; run;
proc hpquantselect data=z;
model y=x; weight wt;
run;
title 'P9 empty';
data e; set d; stop; run;
proc hpquantselect data=e;
model y=x;
run;
