/* STAT-HPPLS-001: PROC HPPLS roles, defaults and observation selection on
 * invented data: missing responses/predictors excluded (p.4931), default
 * NFAC=min(15,p,N) and its NOTE, BY groups with missing values (p.4919),
 * a repeated PROC option (last wins), NFAC= above min(p,N) (extracts
 * min(p,N), Dimensions keeps the request), WHERE, and a single response.
 * Expected listing: SAS 9.4 / STAT 15.4 (batched run 2026-11-28), with the
 * truthful opensas thread count 1.
 * The blank line SAS writes before the title of each new page is not
 * kept (opensas page separation).
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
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
title 'P1 missing values';
proc hppls data=d; model y1 y2 = x1 x2 x3; run;
title 'P8 by grp nfac=1';
proc hppls data=d nfac=1; by grp; model y1 y2 = x1 x2 x3; run;
title 'P10 dup option';
proc hppls data=d nfac=1 nfac=2; model y1 y2 = x1 x2 x3; run;
title 'P14 nfac too big';
proc hppls data=d nfac=5; model y1 y2 = x1 x2 x3; run;
title 'P15 where';
proc hppls data=d nfac=2; where grp=2; model y1 y2 = x1 x2 x3; run;
title 'P17 small values';
data s; do i=1 to 12; x1=i; x2=i*i; x3=sin(i); x4=cos(i); y=x1+0.01*x3+0.001*x4; output; end; run;
proc hppls data=s; model y = x1 x2 x3 x4; run;
