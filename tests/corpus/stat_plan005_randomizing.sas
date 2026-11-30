/* STAT-PLAN-005: Randomizing Designs (p.7587). Crossed designs are
 * randomized by the OUTPUT association type RANDOM (one random reassignment
 * of each named factor's values for the whole design), nested designs by
 * RANDOM selections plus OUTPUT DATA=; the documented technique continues
 * with PROC SORT and PROC TRANSPOSE (implicit ID from a variable named
 * _NAME_). Expected values: SAS 9.4 (SAS/STAT 15.4) runs of these exact
 * statements (end seeds from the SAS log), and Output 93.4.2 of the guide.
 */
options nosyntaxcheck nodate nonumber nocenter linesize=120 pagesize=max;
title;
/* C1: a 4x4 cyclic Latin square, rows, columns and treatments reassigned */
proc plan seed=37430;
   factors Row=4 ordered Col=4 ordered / noprint;
   treatments Tmt=4 cyclic;
   output out=L1 Row random Col random Tmt random;
quit;
proc print data=L1; run;
/* C2: the OUTPUT order does not matter (maps drawn in factor order) */
proc plan seed=37430;
   factors Row=4 ordered Col=4 ordered / noprint;
   treatments Tmt=4 cyclic;
   output out=L2 Tmt random Col random Row random;
quit;
proc print data=L2; run;
/* C3: one map only */
proc plan seed=37430;
   factors Row=3 ordered Col=4 ordered / noprint;
   output out=L3 Col random;
quit;
proc print data=L3; run;
/* D: the map is drawn before a random plan; explicit ORDERED draws nothing */
proc plan seed=12345;
   factors a=3 b=2;
   output out=o4 b random a ordered;
run;
proc print data=o4; run;
/* H: an m-of-n factor maps all n values */
proc plan seed=12345;
   factors a=2 of 5 ordered;
   output out=o5 a random;
run;
proc print data=o5; run;
/* F: with DATA=, the reassigned values replace the input values */
data u; do Unit=1 to 4; x=Unit*10; output; end; run;
proc plan seed=27371;
   factors Unit=4 ordered;
   output data=u out=r6 Unit random;
run;
proc print data=r6; run;
/* G: PROC TRANSPOSE with a _NAME_ variable and no ID statement */
data g; do k=1 to 2; _NAME_='p'||put(k,1.); v=k; output; end; run;
proc transpose data=g out=tg; var v; run;
proc print data=tg; run;
/* Example 93.4, second part: a Latin square from transformation set 2 */
data Unrandomized;
   do Row = 1 to 4;
      do Col = 1 to 4;
         input Tmt @@;
         output;
      end;
   end;
   datalines;
1 2 3 4
2 1 4 3
3 4 1 2
4 3 2 1
;
proc plan seed=37430;
   factors Row = 4;
   output data= Unrandomized out=Randomized1;
run;
   factors Col = 4;
   output data= Randomized1 out=Randomized2;
run;
   factors Tmt = 4;
   output data= Randomized2 out=Randomized3;
run;
proc sort data=Randomized3; by Row Col; run;
proc transpose data= Randomized3 out =tLatinSquare2(drop=_NAME_);
   by Row;
   var Tmt;
run;
proc print data=tLatinSquare2 noobs; run;
/* Example 93.3 (nested randomization, Output 93.3.2): _NAME_ IDs under V7 */
options validvarname=v7;
proc plan seed=33373;
   factors Block=13 Plot=8 / noprint;
   treatments Treatment=8 of 52 cyclic (1 2 3 4 32 43 46 49) 4;
   output out=GCBD;
quit;
proc sort data=GCBD out=GCBD; by Block Plot; run;
proc transpose data= GCBD(rename=(Plot=_NAME_)) out =tGCBD(drop=_NAME_);
   by Block;
   var Treatment;
run;
proc print data=tGCBD noobs; run;
