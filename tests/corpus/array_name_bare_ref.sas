/* BUG-arraynameassign: an array name used without a subscript is not a
   variable. SAS 9.4 (2026-12-02) reports
     ERROR: Illegal reference to the array r.
   for `r = 1;` (also for `x = r;` and `x = r + 1;`, pinned by the parser
   test of the same name) and does not run the step. opensas silently
   created a variable named r and printed `r1=. r2=. r3=.`.
   Functions that take the array itself (DIM) still accept the bare name.
   expect-rc: 1 */
data _null_; array r[3] r1-r3 (1 2 3); n = dim(r); s = sum(of r[*]); put n= s=; run;
data _null_; array r[3] r1-r3; r = 1; put r1= r2= r3=; run;
