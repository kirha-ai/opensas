/* S154 physical pp.8593-8595: "The restrictions usually operate even if the
   model is not of full rank." Invented data; w=x+z (and u=x-z) alias the
   design. Real SAS 9.4 listings (2026-11-28, probes C8/A2-A6/P3/P4):
   - applied equations that make [X'WX R'; R 0] nonsingular identify every
     parameter (no rank note, all DF 1; a non-estimable equation such as x=0
     has an identically-zero multiplier listed without SE/t/p);
   - estimable equations (intercept=10, x=z) keep the aliasing (B / 0 rows);
   - equations on aliased parameters only (w=1, u=0) are not applied (DF 0);
   - a redundant later equation is not applied;
   - interactive ADD of an aliased variable (probe D4) refits through the
     same bordered path. */
ods graphics off;
data sample;
input x z y;
w=x+z;
datalines;
-2 -1 6
-1 -2 8
1 2 10
2 1 16
;
data s5;
input x z v y;
w=x+z;
datalines;
-2 -1 1 6
-1 -2 3 8
1 2 2 10
2 1 5 16
3 -1 4 9
;
data s6;
input x z v y;
w=x+z;
u=x-z;
datalines;
-2 -1 1 6
-1 -2 3 8
1 2 2 10
2 1 5 16
3 -1 4 9
0 2 1 7
;
proc reg data=sample; model y=x z w; restrict x=0; run; quit;
proc reg data=s5; model y=x z w; restrict x=0, intercept=10; run; quit;
proc reg data=s5; model y=x z w; restrict intercept=10; run; quit;
proc reg data=s5; model y=x z w; restrict x=z; run; quit;
proc reg data=s5; model y=x z w; restrict x=1; run; quit;
proc reg data=s5; model y=x z w v; restrict x=0, z=0; run; quit;
proc reg data=s6; model y=x z w u v; restrict w=1, u=0; run; quit;
proc reg data=s6; model y=x z w; restrict x=0, 2*x=0; run; quit;
proc reg data=s5; var w; model y=x z; restrict z=0; run; add w; print; run; quit;
