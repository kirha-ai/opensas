/* GATEFIX-1 — a DATA step STOPPED AT COMPILE TIME still creates every NEW
   output member, with 0 observations and the step's FULL compile-time
   variable list, and the DATA-statement KEEP=/DROP=/RENAME= options applied.

   SAS 9.4 run (one batch, 2026-11-30, OPTIONS NOSYNTAXCHECK so every step is
   attempted); each step logs
     "WARNING: The data set WORK.<X> may be incomplete.  When this step was
      stopped there were 0 observations and <N> variables."
   and DICTIONARY.COLUMNS gave the names/order pinned in expected/*.csv:
     c1 fa fb | c2 fa fb y z | c3a, c3b x q | c4 fa | c5 i c l x w | c6 y q
     c7 a b z t | c8 ga k | c9 x y | c10 i c y | c11 y i c z | c12 r f k2

   Why each case exists (the step is stopped at a different gate, or a
   different statement declares the variables):
     c1  LENGTH-declared variables only (the shape that regressed: the LENGTH
         statement is defined in the declare walk, which the early gate skipped,
         so the member had 0 variables and could not be stored at all)
     c2  assignments before AND after the failing statement
     c3  two NEW members: the extra output gets the columns too
     c4  KEEP= option on a new member     c8  RENAME= + DROP= options
     c5  SET columns, then LENGTH, then assignments
     c6  the SET itself fails (KEEP= of an unknown variable): the source
         columns are not defined, the rest of the step still is
     c7  INPUT- and ATTRIB LENGTH=-declared variables
     c9  WHERE with no input data set    c10 LENGTH type conflict after SET
     c11 LEAVE outside a DO loop         c12 RETAIN / FORMAT / KEEP statement
   The last step (c13) re-pins the other half of the rule in the same step: an
   EXISTING member is not replaced and its own DROP= option is NOT applied to
   the survivor (expected/keeper.csv is its original content), while the new
   sibling follows the c2 rule. c13 was not a separate SAS run.
   expect-rc: 1 */

options nosyntaxcheck;
libname t "output";

data src; i=1; c='a'; run;
data t.keeper; k=7; run;

data t.c1; length fa $3 fb 8; goto nowhere; run;
data t.c2; length fa $3 fb 8; y=1; goto nowhere; z=2; run;
data t.c3a t.c3b; x=1; length q 8; goto nowhere; run;
data t.c4(keep=fa); length fa $3 fb 8; goto nowhere; run;
data t.c5; set src; length l 8; x=1; goto nowhere; w=2; run;
data t.c6; set src(keep=nope); y=1; length q $2; run;
data t.c7; input a b $; attrib z length=$5; goto nowhere; t=1;
datalines;
1 x
;
run;
data t.c8(rename=(fa=ga) drop=fb); length fa $3 fb 8; k=1; goto nowhere; run;
data t.c9; x=1; where x>0; y=2; run;
data t.c10; set src; length i $3; y=2; run;
data t.c11; y=1; set src; leave; z=2; run;
data t.c12; retain r 5; format f date9.; label lb='x'; keep r f k2; k2=1; goto nowhere; run;
data t.c13 t.keeper(drop=k); q=1; k=2; goto nowhere; run;
