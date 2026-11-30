/* S154 physical pp.8593-8595 with NOINT. Real SAS 9.4 listings (2026-11-28,
   probes N1/N2/D6/P5): every NOINT fit, raw or restricted, prints
   "NOTE: No intercept in model. R-Square is redefined." after the
   observation counts and before a Weight line; a fully constrained NOINT
   fit (x=1, z=0) has Model DF 0 with missing mean square, F and p.
   Invented data. */
ods graphics off;
data s5;
input x z v y;
datalines;
-2 -1 1 6
-1 -2 3 8
1 2 2 10
2 1 5 16
3 -1 4 9
;
data s6;
input x z v y;
datalines;
-2 -1 1 6
-1 -2 3 8
1 2 2 10
2 1 5 16
3 -1 4 9
0 2 1 7
;
proc reg data=s5; model y=x z / noint; run; quit;
proc reg data=s5; model y=x z / noint; restrict x=1; run; quit;
proc reg data=s5; model y=x z / noint; restrict x=1, z=0; run; quit;
proc reg data=s6; weight v; model y=x z / noint; run; quit;
