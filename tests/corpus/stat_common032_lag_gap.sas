/* expect-rc: 2
   STAT-COMMON-032 boundary: LAG/LAGn/DIF/DIFn in PROC NLIN programming
   statements. A real SAS 9.4 run (2026-11-29) showed a per-pass queue (the
   first n observations are missing in every iteration and are excluded as
   Observations Missing), a LAG under a false IF that still advances, and a
   "Missing values were generated" NOTE inside the listing with
   statement/line:column positions this interpreter cannot reproduce. Each
   step must fail visibly (D-009 gap) and print no table. Data: invented. */
options nodate nonumber nocenter linesize=160 pagesize=max;
title; footnote;
data nl;
input x y;
datalines;
1 2.1
2 3.9
3 8.2
4 15.8
5 33.0
6 63.5
;
run;
proc nlin data=nl; parms b0=0 b1=1; z=lag(x); model y=b0+b1*z; run;
proc nlin data=nl; parms b0=0 b1=1; z=dif(x); w=x+z; model y=b0+b1*w; run;
proc nlin data=nl; parms b0=0 b1=1; z=lag2(x); model y=b0+b1*z; run;
proc nlin data=nl; parms b0=0 b1=1; if x>2 then z=lag(x); else z=x; model y=b0+b1*z; run;
proc nlin data=nl; parms b0=0 b1=1; z=x; if dif1(x)>0 then z=x+1; model y=b0+b1*z; run;
