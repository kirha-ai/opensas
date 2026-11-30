/* expect-rc: 1
 * STAT-HPPLS-001: documented invalid input stops PROC HPPLS with the SAS 9.4
 * wording (batched SAS run 2026-11-28, invented data): unknown ID / MODEL
 * variable, missing MODEL, NFAC=0, two MODEL statements, a character
 * predictor without CLASS, BY data out of order, an empty data set, NAMELEN=
 * below 20, a response used as a predictor, and no valid observations. SAS
 * keeps the Performance / Data Access tables printed before the BY-order and
 * no-valid-observation errors; the other errors print nothing.
 * The blank line SAS writes before the title of each new page is not
 * kept (opensas page separation).
 */
options nosyntaxcheck nodate nonumber nocenter linesize=160 pagesize=max;
data d;
input id $ y1 y2 x1 x2 x3 g $ grp;
datalines;
a 1 2 3 4 5 A 1
b 2 1 5 3 2 A 1
c 3 5 2 6 1 B 1
d 4 3 7 1 3 B 1
e . 2 4 4 4 A 2
f 5 . 1 2 9 A 2
g 6 4 . 5 2 B 2
h 2 2 6 3 7 B 2
i 7 6 3 8 1 A 2
j 3 1 8 2 6 B 2
k 5 5 2 7 3 A 2
;
data e; set d; stop; run;
title 'P2 unknown id';
proc hppls data=d nfac=1; model y1 y2 = x1 x2 x3; id nosuch; run;
title 'P3 no model';
proc hppls data=d nfac=1; run;
title 'P4 nfac=0';
proc hppls data=d nfac=0; model y1 = x1 x2; run;
title 'P5 two models';
proc hppls data=d nfac=1; model y1 = x1 x2; model y2 = x1 x3; run;
title 'P6 char predictor';
proc hppls data=d nfac=1; model y1 = x1 id; run;
title 'P7 by not sorted desc';
proc hppls data=d nfac=1; by descending grp; model y1 y2 = x1 x2 x3; run;
title 'P9 empty';
proc hppls data=e nfac=1; model y1 = x1 x2; run;
title 'P11 unknown model var';
proc hppls data=d nfac=1; model y1 = x1 nosuch; run;
title 'P12 namelen noprint';
proc hppls data=d nfac=1 namelen=10 noprint; model y1 = x1 x2; run;
title 'P13 response also predictor';
proc hppls data=d nfac=1; model y1 = y1 x1 x2; run;
title 'P16 all missing';
data m; set d; x1=.; run;
proc hppls data=m nfac=1; model y1 = x1 x2; run;
