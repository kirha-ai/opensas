/* expect-rc: 1
 * STAT-PLAN-004: OUT= data sets of interactive RUN groups and of PERM/COMB
 * treatments with m above the lowest plot factor's m, the randomized
 * complete block design of "Specifying Factor Structures", end seeds, and
 * the user errors of TREATMENTS and interactive OUTPUT: an OUTPUT statement
 * in a group without FACTORS (the data set is still created, empty), a
 * treatment m below one plan's lowest factor (that plan alone is skipped),
 * a second TREATMENTS before any FACTORS (the step stops) and a pending
 * TREATMENTS too small for the next FACTORS. Expected values: SAS 9.4
 * (SAS/STAT 15.4) runs of these exact statements.
 */
options nosyntaxcheck nodate nonumber nocenter linesize=160 pagesize=max;
title;
proc plan seed=5; factors a=4 ordered b=2; treatments u=3 of 4 perm; output out=o9; run;
proc print data=o9; run;
proc plan ordered seed=78390; factors blocks=3 cell=5; treatments t=5 random; output out=rcdb; run;
proc print data=rcdb; run;
proc plan seed=7; factors a=3; output out=o16; run; factors b=2 ordered; treatments t=2 cyclic; output out=o16b; run;
data _null_; run;
proc print data=o16; run;
proc print data=o16b; run;
proc plan seed=27371; factors Drug=4; run; factors Drug=4; treatments T=4; output out=r13; run; quit;
proc print data=r13; run;
proc plan seed=5; factors a=2 ordered b=2; treatments u=3 of 5 comb; output out=o19; run;
proc print data=o19; run;
proc plan seed=27371;
   factors Replicate=3 ordered Drug=4;
run;
   factors Replicate=3 ordered Drug=4;
   treatments Treatment=4;
run;
proc plan seed=12345; factors a=3 b=2; run; factors a=3 b=2; run; factors c=4; run; quit;
proc plan seed=12345; factors a=4; run; factors a=3; treatments t=3 cyclic; run; factors c=4; run; quit;
proc plan seed=12345; factors a=3 b=2; run; output out=o4; run; quit;
title "R07";
proc plan seed=1; factors a=3 ordered; factors b=2 ordered; treatments t=2 cyclic; run;
title;
proc plan seed=1; treatments t=3 cyclic; treatments u=3 cyclic 2; factors a=3 ordered; run;
proc plan seed=1; treatments t=2; factors a=3; run;
